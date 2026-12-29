/// 配对页**把"这张码有哪几条路"摆出来**（2026-11-04）。
///
/// 两件事必须让用户在拨号之前就看见：
/// - 电脑侧出码时没登记上中转 → 这张码**只能在同一 WiFi 下用**；
/// - 两条路都在 → 走哪两条、先试哪条、现在正在试哪条。
///
/// 判据是"用户看得见"：`Key('pairing-lan-only')` 与 `Key('pairing-stage')` 都真的在树上。
/// 2026-12-08 起这些细节**折在一行摘要后面**：有路可选时默认只有那一行
/// （`pairing_progress_test.dart` 钉），一条都没通时自动展开 —— 下面几条正是
/// 那个"没通"的分支，所以它们仍然直接看得见。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_mobile/core/pairing_client.dart';
import 'package:dsh_mobile/core/pairing_flow.dart';
import 'package:dsh_mobile/core/transport.dart';
import 'package:dsh_mobile/model/route_policy.dart';
import 'package:dsh_mobile/theme/dsh_theme.dart';
import 'package:dsh_mobile/ui/pairing_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

String _payload({List<String> lan = const [], bool lanOnly = false}) =>
    jsonEncode({
      'v': 2,
      'relay': 'wss://relay.example/ws/connector',
      'pcId': 'conn-1',
      'pcPubEd': 'aa' * 32,
      'pcPubDh': 'bb' * 32,
      'offerId': 'abL3sSH5gLJpTBBsqPUzJg',
      'code': 'zyXWvUTSrqPONMLKjihgfe',
      if (lan.isNotEmpty) 'lan': lan,
      if (lanOnly) 'lanOnly': true,
    });

Widget _page({
  required HttpSender send,
  required PairingTransportFactory transportFor,
  RoutePolicy prefer = RoutePolicy.auto,
}) => MaterialApp(
  theme: DshTheme.dark(),
  home: PairingPage(
    onPaired: (_) async {},
    send: send,
    transportFor: transportFor,
    prefer: prefer,
    // 局域网明文要放行，否则码里的 `lan` 会在解析时被丢掉（那是地址边界的正常行为）。
    allowInsecureLocal: true,
  ),
);

/// 一条拨不通的传输（局域网那条腿死掉时的形状）。
class _DeadTransport implements ChannelTransport {
  @override
  Future<Stream<TransportEvent>> connect() async =>
      throw const TransportException('建连失败：拨不通');

  @override
  bool send(String line) => false;

  @override
  Future<void> close() async {}
}

void main() {
  test('默认手机名用稳定安装码后缀区分安装，显式名称优先', () {
    expect(
      pairingDeviceName(deviceCode: 'AAAAAAAAAAAAAAAAaa1111'),
      '我的手机 · AAAAAA',
    );
    expect(
      pairingDeviceName(deviceCode: 'BBBBBBBBBBBBBBBBbb2222'),
      '我的手机 · BBBBBB',
    );
    expect(
      pairingDeviceName(override: '客厅手机', deviceCode: 'AAAAAAAAAAAAAAAAaa1111'),
      '客厅手机',
    );
    expect(pairingDeviceName(), '我的手机');
  });

  testWidgets('降级码：扫完就显式说"只能在同一 Wi-Fi 下使用"，不用等失败才猜', (tester) async {
    await tester.pumpWidget(
      _page(
        send: (HttpCall call) async =>
            throw const SocketException('Software caused connection abort'),
        transportFor: (_) => _DeadTransport(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
      _payload(lan: ['ws://192.168.1.5:8790'], lanOnly: true),
    );
    await tester.tap(find.text('连接电脑'));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pairing-lan-only')), findsOneWidget);
    // 一条都没通：摘要行说"没有可用的路径"，详情**不用点就展开**（那才是原因）。
    expect(find.text('没有可用的路径'), findsOneWidget);
    expect(find.byKey(const Key('pairing-route-picker')), findsOneWidget);
    expect(
      find.textContaining('只能在同一 Wi-Fi 下使用'),
      findsWidgets,
      reason: '降级标要显示在二维码旁边/输入框下方，不是只进日志',
    );
    // 局域网那条也拨不通时，原因必须说"同一 WiFi"，而不是"重新出码"。
    expect(find.textContaining('只能在同一 WiFi 下使用'), findsWidgets);
    // 这张码里没有中转：行要说"不含"，**不能**说成"中转连不上"（那是另一件事）。
    expect(find.textContaining('此码不含中转'), findsOneWidget);
  });

  testWidgets('两条路都在：摆出两条路，并在下方分别检测', (tester) async {
    final gate = Completer<HttpResult>();
    await tester.pumpWidget(
      _page(
        send: (HttpCall call) => gate.future,
        transportFor: (_) => _DeadTransport(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
      _payload(lan: ['ws://192.168.1.5:8790']),
    );
    await tester.tap(find.text('连接电脑'));
    for (var i = 0; i < 8; i += 1) {
      await tester.pump();
    }

    expect(
      find.textContaining('这张码有两条路：局域网直连（1 个地址） · 中转（已登记）。'),
      findsOneWidget,
    );
    expect(find.textContaining('两条都通时，在下面选这次走哪条'), findsOneWidget);
    // 局域网已失败就立刻给原因，中转仍在探；不能把已完成的结果扣住。
    expect(find.byKey(const Key('pairing-route-lan')), findsOneWidget);
    expect(find.byKey(const Key('pairing-route-relay')), findsOneWidget);
    // 局域网**仍是一行**（只多一个地址总数）：电脑报几条就在标题里说几条，
    // 不为每条地址开一行 —— 那会把这块面板变成日志。
    expect(find.text('局域网直连（1 个地址）'), findsOneWidget);
    expect(find.text('检测中…'), findsOneWidget);
    expect(find.textContaining('局域网不通'), findsOneWidget);

    gate.complete(
      const HttpResult(status: 409, body: '{"error":"pairing-unavailable"}'),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('两条路都没通'), findsOneWidget);
    expect(find.textContaining('重新出码'), findsOneWidget);
  });

  testWidgets('只用直连：中转那行说"按设置未尝试"，且不换票', (tester) async {
    await tester.pumpWidget(
      _page(
        prefer: RoutePolicy.directOnly,
        // 一旦换票就红：这条策略的用户不该因为一次配对去碰中转。
        send: (HttpCall call) async =>
            throw StateError('只用直连时不该换票：${call.url}'),
        transportFor: (_) => _DeadTransport(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
      _payload(lan: ['ws://192.168.1.5:8790']),
    );
    await tester.tap(find.text('连接电脑'));
    await tester.pumpAndSettle();

    expect(find.textContaining('按「只用直连」没有尝试'), findsOneWidget);
    expect(find.textContaining('这条路没通'), findsOneWidget);
  });

  testWidgets('只用中转 + 只含局域网的码：说清是设置冲突，不是网络不通', (tester) async {
    await tester.pumpWidget(
      _page(
        prefer: RoutePolicy.relayOnly,
        send: (HttpCall call) async =>
            throw StateError('这张码不含中转，不该换票：${call.url}'),
        transportFor: (_) => _DeadTransport(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
      _payload(lan: ['ws://192.168.1.5:8790'], lanOnly: true),
    );
    await tester.tap(find.text('连接电脑'));
    await tester.pumpAndSettle();

    expect(find.textContaining('只含局域网直连，而你的设置是「只用中转」'), findsOneWidget);
    expect(find.textContaining('按「只用中转」没有尝试'), findsOneWidget);
  });
}
