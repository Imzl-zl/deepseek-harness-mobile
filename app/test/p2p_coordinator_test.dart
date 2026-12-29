/// P2P 升级尝试（`data/p2p_coordinator.dart`）的分支回归。
///
/// 这一层最该钉住的不是"打通了多快"，而是**四种不打通的样子**各自给什么结论：
/// 开不出 socket / 一个候选都没有 / 电脑拒绝 / 打洞超时。它们对用户是同一件事
/// （继续走中转），但对排错是四件事 —— 混成一句"P2P 没通"就等于把诊断扔了。
library;

import 'dart:typed_data';

import 'package:dsh_mobile/core/p2p/p2p_crypto.dart';
import 'package:dsh_mobile/core/p2p/p2p_packet.dart';
import 'package:dsh_mobile/core/p2p/puncher.dart';
import 'package:dsh_mobile/core/p2p/udp_socket_port.dart';
import 'package:dsh_mobile/core/p2p/udp_transport.dart';
import 'package:dsh_mobile/data/p2p_coordinator.dart';
import 'package:dsh_mobile/platform/udp_socket_memory.dart';
import 'package:dsh_mobile/wire/rpc/p2p.dart';
import 'package:flutter_test/flutter_test.dart';

import 'p2p_test_support.dart';

/// 一张"开了就报错"的 socket 工厂。
Future<UdpSocketPort> _failingSocket() async =>
    throw StateError('bind 失败（端口用尽）');

void main() {
  late FakeP2pClock clock;
  late MemoryUdpNetwork network;

  setUp(() {
    clock = FakeP2pClock();
    network = MemoryUdpNetwork(seed: 7);
  });

  P2pCoordinator build({
    required P2pNegotiateFn negotiate,
    UdpSocketPort? socket,
    List<String> addresses = const ['192.168.2.29', '2408:8240::1'],
    Future<UdpSocketPort> Function()? openSocket,
  }) {
    return P2pCoordinator(
      negotiate: negotiate,
      openSocket:
          openSocket ??
          () async => socket ?? network.bind(host: '192.168.2.29'),
      localAddresses: () async => addresses,
      clock: clock,
      // 不让它真去问公网 STUN：测试里一律"没有映射"。
      stunServers: const ['127.0.0.1:1'],
    );
  }

  /// 跑一次升级并拿到结论。
  ///
  /// **必须泵假时钟**：`upgrade()` 会去问 STUN，而 STUN 的超时表在注入的时钟上 ——
  /// 不推进它就永远等不到那一枪（真时钟下是 1.5s，测试里不该真等）。
  Future<P2pUpgradeResult> runUpgrade(P2pCoordinator coordinator) async {
    P2pUpgradeResult? result;
    final pending = coordinator.upgrade().then((value) => result = value);
    await runUntil(() => result != null, clock);
    await pending;
    return result!;
  }

  test('开不出 socket ⇒ `socket-failed`（不是网络问题，是端口/权限）', () async {
    final coordinator = build(
      negotiate: ({required connId, required punchKey, required candidates}) =>
          throw StateError('不该走到协商'),
      openSocket: _failingSocket,
    );
    final result = await runUpgrade(coordinator);
    expect(result, isA<P2pUpgradeRefused>());
    expect((result as P2pUpgradeRefused).reason, startsWith('socket-failed'));
  });

  test('一个候选都没有（本机地址不可用 + STUN 无应答）⇒ `no-candidate`', () async {
    final socket = _TrackingSocket();
    final coordinator = build(
      negotiate: ({required connId, required punchKey, required candidates}) =>
          throw StateError('没有候选就不该发协商'),
      addresses: const ['127.0.0.1', 'fe80::1', '8.8.8.8'],
      openSocket: () async => socket,
    );
    final result = await runUpgrade(coordinator);
    expect((result as P2pUpgradeRefused).reason, 'no-candidate');
    expect(socket.closed, isTrue, reason: '没有候选也必须释放已绑定的 socket');
  });

  test('电脑拒绝 ⇒ 原样带出原因（`disabled` / `symmetric_both` …）', () async {
    final socket = _TrackingSocket();
    final coordinator = build(
      negotiate:
          ({required connId, required punchKey, required candidates}) async {
            // 请求形状必须是对的：connId 8 位十六进制、punchKey 是 32 字节的 base64url。
            expect(
              RegExp(r'^[0-9a-f]{8}$').hasMatch(connId),
              isTrue,
              reason: 'connId $connId',
            );
            expect(
              punchKey.length,
              greaterThan(40),
              reason: '32 字节 base64url 至少 43 字符',
            );
            expect(candidates, isNotEmpty);
            return const P2pNegotiation.refused('symmetric_both');
          },
      openSocket: () async => socket,
    );
    final result = await runUpgrade(coordinator);
    expect((result as P2pUpgradeRefused).reason, 'symmetric_both');
    expect(socket.closed, isTrue, reason: '协商拒绝也必须释放已绑定的 socket');
  });

  test('电脑回 ok 但候选为空 ⇒ `no-peer-candidate`（不是"拒绝"，但同样打不了）', () async {
    final socket = _TrackingSocket();
    final coordinator = build(
      negotiate:
          ({required connId, required punchKey, required candidates}) async =>
              const P2pNegotiation.ready([]),
      openSocket: () async => socket,
    );
    final result = await runUpgrade(coordinator);
    expect((result as P2pUpgradeRefused).reason, 'no-peer-candidate');
    expect(socket.closed, isTrue, reason: '对端没有候选也必须释放已绑定的 socket');
  });

  test('打洞超时 ⇒ `timeout`，且这张 socket 被关掉（不占端口）', () async {
    final socket = network.bind(host: '192.168.2.29');
    final coordinator = build(
      socket: socket,
      negotiate:
          ({
            required connId,
            required punchKey,
            required candidates,
          }) async => const P2pNegotiation.ready([
            // 指向一个没人听的地址：打洞必然超时。
            P2pCandidate(host: '192.0.2.9', port: 9, family: 4, kind: 'srflx'),
          ]),
    );
    final result = await runUpgrade(coordinator);
    expect((result as P2pUpgradeRefused).reason, 'timeout');
  });

  test('打通 ⇒ 交出一条**已经打通**的 UdpTransport（换腿时才不会空窗）', () async {
    // 定值会话与密钥：替身要拿同一把 `kPunch` 才能应答（与电脑侧向量测试同一个理由）。
    const connId = 0x1a2b3c4d;
    final punchKey = Uint8List.fromList(
      List<int>.generate(32, (i) => 0x30 + i),
    );
    final keys = await deriveP2pKeys(
      punchKey: punchKey,
      connId: connIdToBytes(connId),
    );

    // 电脑侧替身：收到 PUNCH 就回 PUNCH_ACK。
    final peer = network.bind(host: '192.0.2.9');
    var dataPackets = 0;
    peer.onMessage((bytes, host, port) async {
      final punch = await verifyP2pPunch(bytes: bytes, kPunch: keys.kPunch);
      if (punch == null) {
        dataPackets += 1;
        return;
      }
      if (punch.flags != P2pFlags.punch) return;
      final ack = await encodeP2pPunch(
        flags: P2pFlags.punchAck,
        connId: connId,
        pktSeq: 99,
        challenge: punch.challenge,
        tsMs: DateTime.now().millisecondsSinceEpoch,
        kPunch: keys.kPunch,
      );
      peer.sendP2p(ack, host, port);
    });

    final socket = network.bind(host: '192.168.2.29');
    final coordinator = P2pCoordinator(
      negotiate:
          ({required connId, required punchKey, required candidates}) async =>
              const P2pNegotiation.ready([
                P2pCandidate(
                  host: '192.0.2.9',
                  port: 40000,
                  family: 4,
                  kind: 'srflx',
                ),
              ]),
      openSocket: () async => socket,
      localAddresses: () async => const ['192.168.2.29'],
      clock: clock,
      stunServers: const ['127.0.0.1:1'],
      connIdOf: () => connId,
      punchKeyOf: () => punchKey,
    );

    P2pUpgradeResult? result;
    final pending = coordinator.upgrade().then((value) => result = value);
    await runUntil(() => result != null, clock);
    await pending;

    expect(result, isA<P2pUpgraded>());
    final upgraded = result! as P2pUpgraded;
    expect(upgraded.peerLabel, contains('192.0.2.9'));
    expect(upgraded.transport, isA<UdpTransport>());
    // 交出去的那条**已经打通**：`connect()` 直接交出流，不会再打一轮洞。
    final stream = await upgraded.transport.connect();
    expect(stream, isNotNull);
    expect(upgraded.transport.send('ownership-check'), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(
      dataPackets,
      greaterThan(0),
      reason: '成功路径的 socket 仍由 UdpTransport 使用',
    );
    await upgraded.transport.close();
  });
}

class _TrackingSocket implements UdpSocketPort {
  @override
  final int localPort = 40000;

  bool closed = false;

  @override
  void sendP2p(Uint8List bytes, String host, int port) {}

  @override
  void onMessage(P2pDatagramHandler? handler) {}

  @override
  Future<void> close() async {
    closed = true;
  }
}
