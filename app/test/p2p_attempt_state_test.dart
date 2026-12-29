/// P2P 的产品级尝试状态：策略切换会触发、失败留在中转、用户可以显式重试。
library;

import 'dart:async';

import 'package:dsh_mobile/core/connection.dart';
import 'package:dsh_mobile/core/endpoint.dart';
import 'package:dsh_mobile/core/job.dart';
import 'package:dsh_mobile/data/app_model.dart';
import 'package:dsh_mobile/model/chat_item.dart' show ConnectionStateView;
import 'package:dsh_mobile/model/route_policy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_sync_client.dart';

class _P2pClient extends FakeSyncClient {
  final StreamController<ConnectionState> states =
      StreamController<ConnectionState>.broadcast();

  bool emitClosedOnReconnect = false;

  @override
  ConnectionState get state => ConnectionState.serving;

  @override
  Stream<ConnectionState> get connection => states.stream;

  @override
  Stream<JobFrame> get jobUpdates => const Stream<JobFrame>.empty();

  @override
  Future<void> start() async {}

  @override
  Future<void> reconnect() async {
    if (emitClosedOnReconnect) states.add(ConnectionState.closed);
  }

  @override
  Future<T> call<T>(
    String method,
    Map<String, Object?> params, {
    String? requestId,
  }) async {
    if (method == 'repo.info') {
      return <String, Object?>{
            'caps': <String, Object?>{'p2p': true},
            'methods': <String>[],
          }
          as T;
    }
    if (method == 'endpoint.describe') {
      return <String, Object?>{
            'endpoints': <Object?>[
              <String, Object?>{'kind': 'relay', 'url': _relay.url},
            ],
          }
          as T;
    }
    throw UnimplementedError(method);
  }

  Future<void> disposeTest() => states.close();
}

const _relay = Endpoint(
  kind: EndpointKind.relay,
  url: 'wss://relay.example.test',
  hostId: 'pc-key',
);

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  test('当前中转已连接时，手机策略从仅中转切到自动就尝试 P2P', () async {
    final client = _P2pClient();
    var attempts = 0;
    late final AppModel app;
    app = AppModel(
      client: client,
      endpoints: const [_relay],
      onP2pUpgrade: () async {
        attempts += 1;
        app.reportP2p(true);
        return null;
      },
    );
    addTearDown(app.dispose);
    addTearDown(client.disposeTest);
    app.reportActiveEndpoint(_relay);
    await app.start();
    await app.devicePrefs.setRoutePolicy(RoutePolicy.relayOnly);
    await app.refreshRepoInfo();
    expect(attempts, 0, reason: '用户选了只用中转，不能悄悄尝试 P2P');

    await app.setRoutePolicy(RoutePolicy.auto);
    await _flush();
    expect(attempts, 1, reason: '已经在中转上，无须先断开再重连才尝试 P2P');
    expect(app.p2pAttempting, isFalse);
    expect(app.onP2p, isTrue, reason: '传输层确认接上 P2P 后由真实链路状态收口');
  });

  test('打洞失败仍走中转，只有显式重试才再次打洞', () async {
    final client = _P2pClient();
    var attempts = 0;
    final app = AppModel(
      client: client,
      endpoints: const [_relay],
      onP2pUpgrade: () async {
        attempts += 1;
        return 'timeout';
      },
    );
    addTearDown(app.dispose);
    addTearDown(client.disposeTest);
    app.reportActiveEndpoint(_relay);
    await app.start();
    await app.refreshRepoInfo();
    await _flush();

    expect(attempts, 1);
    expect(app.connection, ConnectionStateView.serving);
    expect(app.p2pFailureReason, 'timeout');
    expect(app.canRetryP2p, isTrue);

    app.retryP2p();
    await _flush();
    expect(attempts, 2, reason: '没有新的用户动作时不能后台自旋；显式重试可以再试');
    expect(app.p2pFailureReason, 'timeout');
  });

  test('只在 P2P 换腿期间关闭时保留门闩，避免同网络数据面失败后循环打洞', () async {
    final client = _P2pClient();
    final finishUpgrade = Completer<String?>();
    final app = AppModel(
      client: client,
      endpoints: const [_relay],
      onP2pUpgrade: () => finishUpgrade.future,
    );
    addTearDown(() async {
      app.dispose();
      await client.disposeTest();
    });
    app.reportActiveEndpoint(_relay);
    await app.start();
    await app.refreshRepoInfo();
    await _flush();
    expect(app.p2pAttempting, isTrue);

    client.states.add(ConnectionState.closed);
    await _flush();
    finishUpgrade.complete(null);
    await _flush();
    expect(app.p2pFailureReason, 'switch_failed');
    expect(app.canRetryP2p, isFalse, reason: '连接已关闭时不能在后台起第二个打洞');
  });

  test('adopt 前后的 closed 是预期时序：成功换腿不制造新周期', () async {
    final client = _P2pClient()..emitClosedOnReconnect = true;
    late final AppModel app;
    var attempts = 0;
    app = AppModel(
      client: client,
      endpoints: const [_relay],
      onP2pUpgrade: () async {
        attempts += 1;
        app.markP2pSwitching();
        await client.reconnect();
        await _flush(); // 让 reconnect 的预期 closed 先被 AppModel 消费
        app.reportP2p(true); // 模拟 EndpointTransport.onTransportKind(true)
        return null;
      },
    );
    addTearDown(() async {
      app.dispose();
      await client.disposeTest();
    });
    app.reportActiveEndpoint(_relay);
    await app.start();
    await app.refreshRepoInfo();
    await _flush();
    await _flush();
    await _flush();

    expect(attempts, 1);
    expect(app.onP2p, isTrue);
    expect(app.p2pFailureReason, isNull);
  });

  test('adopt 换腿失败回到中转后不自动循环，手动重试仍有效', () async {
    final client = _P2pClient()..emitClosedOnReconnect = true;
    late final AppModel app;
    var attempts = 0;
    app = AppModel(
      client: client,
      endpoints: const [_relay],
      onP2pUpgrade: () async {
        attempts += 1;
        app.markP2pSwitching();
        await client.reconnect();
        await _flush(); // 预期 closed 不计作新网络周期
        return null; // adopted 数据面没有回报 onP2p，视为换腿失败
      },
    );
    addTearDown(() async {
      app.dispose();
      await client.disposeTest();
    });
    app.reportActiveEndpoint(_relay);
    await app.start();
    await app.refreshRepoInfo();
    await _flush();
    await _flush();
    await _flush();
    expect(app.p2pFailureReason, 'switch_failed');

    client.states.add(ConnectionState.serving); // 回到 relay 的新服务态
    await _flush();
    expect(attempts, 1, reason: '数据面失败不能在同一周期自动再打一轮');
    expect(app.canRetryP2p, isTrue);

    app.retryP2p();
    await _flush();
    expect(attempts, 2, reason: '用户显式重试仍应重置门闩');
  });

  test('P2P 协商中连接经历断开并恢复：旧尝试结算后新周期只补试一次', () async {
    final client = _P2pClient();
    final firstAttempt = Completer<String?>();
    var attempts = 0;
    final app = AppModel(
      client: client,
      endpoints: const [_relay],
      onP2pUpgrade: () {
        attempts += 1;
        return attempts == 1 ? firstAttempt.future : Future.value('timeout');
      },
    );
    addTearDown(() async {
      app.dispose();
      await client.disposeTest();
    });
    app.reportActiveEndpoint(_relay);
    await app.start();
    await app.refreshRepoInfo();
    await _flush();
    expect(attempts, 1);

    client.states.add(ConnectionState.closed);
    await _flush();
    client.states.add(ConnectionState.serving);
    await _flush();
    expect(attempts, 1, reason: '在途 socket 尚未关闭，不并发开第二次打洞');

    firstAttempt.complete('timeout');
    await _flush();
    await _flush();
    expect(attempts, 2, reason: '新 serving 周期补做一次，且只做一次');
    expect(app.p2pFailureReason, 'timeout');
  });
}
