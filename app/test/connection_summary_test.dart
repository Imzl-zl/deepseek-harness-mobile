/// `connectionSummary` 的回归（连接 sheet 与设置页共用的那一套说法）。
///
/// ## 这一组守什么
///
/// 「换 WiFi / 电脑换 IP 后直连失效、自动回落中转」**必须留痕**：
/// 传输层刻意安静重连（不降权、不弹错），所以如果这里也不说，
/// 用户看着"已连接"永远不知道自己在走保底通道 —— 那是这套 UI 存在的理由。
/// 反过来，**没有证据时不编原因**（没拨过 / 上次是通的 → 不提）。
library;

import 'package:dsh_mobile/core/endpoint.dart';
import 'package:dsh_mobile/model/chat_item.dart';
import 'package:flutter_test/flutter_test.dart';

const _direct = Endpoint(
  kind: EndpointKind.direct,
  url: 'ws://192.168.2.43:8790',
  label: 'Wi-Fi',
);
const _relay = Endpoint(
  kind: EndpointKind.relay,
  url: 'ws://192.168.2.43:8787',
  label: '中转',
);

void main() {
  /// 默认"都没拨过"—— 没有证据就不该有结论。
  ConnectionSummary summary({
    ConnectionStateView state = ConnectionStateView.serving,
    Endpoint? active,
    List<Endpoint> endpoints = const [_direct, _relay],
    Map<String, EndpointAttempt> attempts = const {},
    bool onP2p = false,
    bool p2pAttempting = false,
    bool p2pSwitching = false,
    String? p2pFailureReason,
  }) => connectionSummary(
    state: state,
    active: active,
    endpoints: endpoints,
    attemptOf: (e) => attempts[e.id],
    onP2p: onP2p,
    p2pAttempting: p2pAttempting,
    p2pSwitching: p2pSwitching,
    p2pFailureReason: p2pFailureReason,
  );

  test('走 P2P：说「P2P 直连」，且**不显得没连上**（P2P 没有 Endpoint）', () {
    // P2P 打通后 `activeEndpoint` 是 null —— 少了 `onP2p` 这一格，
    // 界面会把"直连"画成「未连接」，比不显示更糟。
    final result = summary(active: null, onP2p: true);
    expect(result.line, '当前连接：P2P 直连');
    expect(result.note, isNull, reason: '这是我们主动换过来的，没有"为什么没走首选"可解释');
  });

  test('P2P 不再是 P2P（已回落）⇒ 照端点表说', () {
    final result = summary(active: _relay, onP2p: false);
    expect(result.line, '当前连接：中转 · ws://192.168.2.43:8787');
  });

  test('P2P 打洞进行中：说明业务仍在中转，不把“尝试中”说成已直连', () {
    final result = summary(active: _relay, p2pAttempting: true);
    expect(result.line, '当前连接：中转 · ws://192.168.2.43:8787');
    expect(result.note, '正在尝试 P2P 打洞；尝试期间业务仍经中转。');
  });

  test('P2P 打通但换腿重握手中：单独显示切换状态', () {
    final result = summary(
      state: ConnectionStateView.handshaking,
      active: null,
      p2pSwitching: true,
    );
    expect(result.line, '正在切换到 P2P 直连');
    expect(result.note, '直连打洞已成功，正在重新握手并续接消息。');
  });

  test('P2P 失败：说清原因和仍留在中转的事实', () {
    final result = summary(active: _relay, p2pFailureReason: 'udp_blocked');
    expect(result.line, '当前连接：中转 · ws://192.168.2.43:8787');
    expect(result.note, 'P2P 没打通：请求方没有提供可用的打洞地址。当前仍经中转连接。');
  });

  test('旧的或未知拒绝码：只说未建立，不猜 NAT / 防火墙', () {
    expect(p2pFailureLabel('symmetric_both'), '电脑拒绝了这次 P2P 协商');
    expect(p2pFailureLabel('old-refusal-code'), 'P2P 协商被拒绝或直连通道未建立');
  });

  test('kind 与端点行的说法各只有一套', () {
    expect(endpointKindLabel(EndpointKind.direct), '直连');
    expect(endpointKindLabel(EndpointKind.relay), '中转');
    expect(endpointLine(_direct), '直连 · ws://192.168.2.43:8790');
  });

  test('没连上：只给状态，不摆"当前端点"', () {
    // 拨通记录是跨连接保留的，重连中把上一条的赢家说成"当前"会与
    // 顶栏/连接 sheet 的"重连中…"打架。
    final result = summary(state: ConnectionStateView.backoff, active: _direct);
    expect(result.line, '重连中…');
    expect(result.note, isNull);
  });

  test('**每一条端点都拨不通**：诊断跟上（电脑不在线/换了地址的唯一提示）', () {
    // 这是"换 WiFi / 电脑换 IP"在空态与连接 sheet 里的说法。
    final result = summary(
      state: ConnectionStateView.gaveUp,
      active: null,
      attempts: {
        _direct.id: const EndpointAttempt(ok: false, reason: '连接超时'),
        _relay.id: const EndpointAttempt(ok: false, reason: '连接超时'),
      },
    );
    expect(result.line, '连接不上');
    expect(result.note, '2 个端点都未建立连接');
  });

  test('有端点从没拨过：不说"都拨不通"（可能是刚启动还没跑完一轮）', () {
    final result = summary(
      state: ConnectionStateView.backoff,
      active: null,
      attempts: {_direct.id: const EndpointAttempt(ok: false, reason: '连接超时')},
    );
    expect(result.note, isNull, reason: '没拨过的那条让"都拨不通"不成立');
  });

  test('没连上且端点表为空：没有诊断可说', () {
    final result = summary(
      state: ConnectionStateView.gaveUp,
      active: null,
      endpoints: const [],
    );
    expect(result.note, isNull);
  });

  test('当前就走首选：不提"为什么"', () {
    final result = summary(active: _direct);
    expect(result.line, '当前连接：直连 · ws://192.168.2.43:8790');
    expect(result.note, isNull);
  });

  test('**回落中转**：带上直连为什么没走（换 WiFi 后的唯一提示）', () {
    final result = summary(
      active: _relay,
      attempts: {
        _direct.id: const EndpointAttempt(ok: false, reason: '连接超时'),
        _relay.id: const EndpointAttempt(ok: true),
      },
    );
    expect(result.line, '当前连接：中转 · ws://192.168.2.43:8787');
    expect(result.note, '直连 ws://192.168.2.43:8790 拨不通（连接超时）');
  });

  test('回落且失败没带原因：地址照说，不编理由', () {
    final result = summary(
      active: _relay,
      attempts: {_direct.id: const EndpointAttempt(ok: false)},
    );
    expect(result.note, '直连 ws://192.168.2.43:8790 拨不通');
  });

  test('回落但首选从没拨过：不说"拨不通"（没证据）', () {
    final result = summary(active: _relay);
    expect(result.note, isNull);
  });

  test('端点表为空：不崩，只给状态', () {
    final result = summary(endpoints: const [], active: null);
    expect(result.line, '已连接');
    expect(result.note, isNull);
  });
}
