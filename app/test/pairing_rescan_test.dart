/// 换 WiFi 后同机扫码更新直连的回归。
///
/// 守三件事：
/// 1. 同机重扫合并端点表：新码给的直连在前、中转在后，保留手填地址且按 URL 去重；
/// 2. 连接操作面板有独立入口「扫码更新直连」，不触发「重新配对」；
/// 3. 连接方式页有「扫码更新局域网地址」，点击先 pop 再回调。
library;

import 'package:dsh_mobile/core/connection.dart';
import 'package:dsh_mobile/core/endpoint.dart';
import 'package:dsh_mobile/core/job.dart';
import 'package:dsh_mobile/core/pairing.dart';
import 'package:dsh_mobile/core/sync_client.dart';
import 'package:dsh_mobile/data/app_model.dart';
import 'package:dsh_mobile/theme/dsh_theme.dart';
import 'package:dsh_mobile/ui/connection_actions_sheet.dart';
import 'package:dsh_mobile/ui/connection_mode_page.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_test/flutter_test.dart';

import 'fake_sync_client.dart';

const String _host =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

class _IdleClient extends FakeSyncClient {
  @override
  ConnectionState get state => ConnectionState.serving;
  @override
  Stream<ConnectionState> get connection => const Stream.empty();
  @override
  Stream<JobFrame> get jobUpdates => const Stream<JobFrame>.empty();
  @override
  Stream<SessionDelta> sessionUpdates(String sid) => const Stream.empty();
  @override
  Future<void> start() async {}
  @override
  Future<void> reconnect() async {}
  @override
  Future<void> setAppState(AppState state) async {}
  @override
  Future<void> close() async {}
  @override
  Future<void> unsubscribe(String sid) async {}
}

PairingOffer _offer({List<String> lanUrls = const ['ws://192.168.2.8:8790']}) =>
    PairingOffer(
      relayUrl: 'wss://relay.example',
      pcId: 'local',
      pcSignPubHex: _host,
      pcDhPubHex:
          'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      offerId: 'offer-1',
      code: 'code-1',
      lanUrls: lanUrls,
      routes: {'lan', if (lanUrls.isNotEmpty) 'relay'},
    );

void main() {
  group('pairingEndpointsForPair：同机重扫的端点合并', () {
    test('新直连在前、中转其次；同 URL 去重；旧直连与手填地址保留并盖归属', () {
      final offer = _offer();
      final previous = <Endpoint>[
        const Endpoint(
          kind: EndpointKind.direct,
          url: 'ws://192.168.1.5:8790',
          label: '局域网',
          hostId: _host,
        ),
        const Endpoint(
          kind: EndpointKind.relay,
          url: 'wss://relay.example',
          label: '中转',
          hostId: _host,
        ),
        const Endpoint(
          kind: EndpointKind.direct,
          url: 'wss://tailscale.example:8790',
          label: '手动',
          manual: true,
        ),
        const Endpoint(
          kind: EndpointKind.relay,
          url: 'wss://custom.example',
          label: '自定义中转',
          hostId: _host,
        ),
      ];

      final merged = pairingEndpointsForPair(offer, previous: previous);
      expect(merged.map((e) => e.url).toList(), [
        'ws://192.168.2.8:8790',
        'wss://relay.example',
        'ws://192.168.1.5:8790',
        'wss://tailscale.example:8790',
        'wss://custom.example',
      ]);
      expect(merged.first.kind, EndpointKind.direct);
      expect(merged.first.hostId, _host);
      expect(merged[2].hostId, _host, reason: '旧直连归属保持原电脑');
      expect(merged[3].hostId, _host, reason: '旧手填地址没有归属时补上当前电脑公钥，避免成为孤儿端点');
      expect(merged[3].manual, isTrue);
    });

    test('新码没有 lan 时只给中转；旧地址仍保留（不静默清空）', () {
      final merged = pairingEndpointsForPair(
        _offer(lanUrls: const []),
        previous: const [
          Endpoint(
            kind: EndpointKind.direct,
            url: 'ws://192.168.1.5:8790',
            label: '局域网',
            hostId: _host,
          ),
        ],
      );
      expect(merged.map((e) => e.url).toList(), [
        'wss://relay.example',
        'ws://192.168.1.5:8790',
      ]);
    });

    test('换另一台电脑（previous 为空）只种新码的地址', () {
      final merged = pairingEndpointsForPair(_offer());
      expect(merged.map((e) => e.url).toList(), [
        'ws://192.168.2.8:8790',
        'wss://relay.example',
      ]);
    });
  });

  group('连接操作面板：扫码更新直连', () {
    Widget host({required VoidCallback onRePair, VoidCallback? onScanDirect}) =>
        MaterialApp(
          theme: DshTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showConnectionActionsSheet(
                  context,
                  connection: const (line: '当前连接：中转', note: null),
                  onRePair: onRePair,
                  onScanDirect: onScanDirect,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        );

    testWidgets('独立成行，副标题说明保留配对；点击 pop 并只触发扫码回调', (tester) async {
      var scan = 0;
      var rePair = 0;
      await tester.pumpWidget(
        host(onRePair: () => rePair++, onScanDirect: () => scan++),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('扫码更新直连'), findsOneWidget);
      expect(find.text('换 WiFi 后扫同一台电脑的新码，保留当前配对'), findsOneWidget);
      expect(find.text('重新配对（换一台电脑）'), findsOneWidget);

      await tester.tap(find.text('扫码更新直连'));
      await tester.pumpAndSettle();
      expect(scan, 1);
      expect(rePair, 0, reason: '扫码更新直连不是重新配对');
      expect(find.text('扫码更新直连'), findsNothing, reason: 'sheet 已关');
    });

    testWidgets('没给回调时不画这一行', (tester) async {
      await tester.pumpWidget(host(onRePair: () {}));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('扫码更新直连'), findsNothing);
    });
  });

  group('连接方式页：扫码更新局域网地址', () {
    testWidgets('行存在；点击先 pop 路由，再回调', (tester) async {
      final app = AppModel(client: _IdleClient());
      addTearDown(app.dispose);
      var scan = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => openConnectionModePage(
                  context,
                  app,
                  onScanDirect: () => scan++,
                ),
                child: const Text('open-mode'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open-mode'));
      await tester.pumpAndSettle();

      expect(find.byType(ConnectionModePage), findsOneWidget);
      expect(find.text('扫码更新局域网地址'), findsOneWidget);
      expect(find.text('换 WiFi 后扫同一台电脑的新码，保留当前配对直连'), findsOneWidget);

      await tester.tap(find.text('扫码更新局域网地址'));
      await tester.pumpAndSettle();
      expect(scan, 1);
      expect(
        find.byType(ConnectionModePage),
        findsNothing,
        reason: '先 pop 再回调',
      );
    });

    testWidgets('没给回调时这一行不出现', (tester) async {
      final app = AppModel(client: _IdleClient());
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: DshTheme.dark(),
          home: ConnectionModePage(app: app),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('扫码更新局域网地址'), findsNothing);
    });
  });
}
