/// 连接摘要与连接方式文案的唯一 owner。
///
/// 连接 sheet、设置页、电脑 Tab、聊天顶栏和空态都从这里取同一份摘要；
/// P2P 状态边界见 `docs/adr/0421-pairing-ledger-and-p2p-feedback.md`。
/// P2P 的当前链路、尝试、换腿与失败原因也在同一处解释。
library;

import '../core/endpoint.dart';

/// 连接状态在界面上的说法（把 `ConnectionState` 翻成人话）。
String connectionLabel(ConnectionStateView state) => switch (state) {
  ConnectionStateView.idle => '未连接',
  ConnectionStateView.connecting => '连接中…',
  ConnectionStateView.handshaking => '握手中…',
  ConnectionStateView.serving => '已连接',
  ConnectionStateView.backoff => '重连中…',
  ConnectionStateView.closed => '已断开',
  ConnectionStateView.gaveUp => '连接不上',
};

/// 拨号阶段的提示文案（2 s 出阶段、8 s 说"网络很慢"）。
String? connectionHintAt(Duration elapsed) {
  if (elapsed >= const Duration(seconds: 8)) {
    return '网络很慢，仍在尝试…（最长 15 秒）';
  }
  if (elapsed >= const Duration(seconds: 2)) return '正在连接…';
  return null;
}

/// 端点种类在界面上的说法（连接 sheet、设置页共用，**只有这一套**）。
String endpointKindLabel(EndpointKind kind) =>
    kind == EndpointKind.direct ? '直连' : '中转';

/// 一个端点的一行式描述：`直连 · ws://192.168.2.43:8790`。
String endpointLine(Endpoint endpoint) =>
    '${endpointKindLabel(endpoint.kind)} · ${endpoint.url}';

/// 当前连接的**两行式描述**（所有连接入口共用）。
typedef ConnectionSummary = ({String line, String? note});

ConnectionSummary connectionSummary({
  required ConnectionStateView state,
  required Endpoint? active,
  required List<Endpoint> endpoints,
  required EndpointAttempt? Function(Endpoint) attemptOf,
  String? hint,
  bool userDisconnected = false,
  bool onP2p = false,
  bool p2pAttempting = false,
  bool p2pSwitching = false,
  String? p2pFailureReason,
}) {
  if (userDisconnected) {
    return (line: '已断开连接', note: '凭据还在，点「重新连接」随时回来');
  }
  if (onP2p && state == ConnectionStateView.serving) {
    return (line: '当前连接：P2P 直连', note: null);
  }
  if (p2pSwitching) {
    return (line: '正在切换到 P2P 直连', note: '直连打洞已成功，正在重新握手并续接消息。');
  }
  if (state == ConnectionStateView.serving &&
      active?.kind == EndpointKind.relay) {
    if (p2pAttempting) {
      return (
        line: '当前连接：${endpointLine(active!)}',
        note: '正在尝试 P2P 打洞；尝试期间业务仍经中转。',
      );
    }
    if (p2pFailureReason != null) {
      return (
        line: '当前连接：${endpointLine(active!)}',
        note: 'P2P 没打通：${p2pFailureLabel(p2pFailureReason)}。当前仍经中转连接。',
      );
    }
  }
  if (state != ConnectionStateView.serving || active == null) {
    final note = hint ?? _allFailedNote(endpoints, attemptOf);
    return (line: connectionLabel(state), note: note);
  }
  final line = '当前连接：${endpointLine(active)}';
  if (endpoints.isEmpty || endpoints.first.id == active.id) {
    return (line: line, note: null);
  }
  final preferred = endpoints.first;
  final attempt = attemptOf(preferred);
  if (attempt == null || attempt.ok) return (line: line, note: null);
  final reason = attempt.reason?.isNotEmpty == true
      ? '（${attempt.reason}）'
      : '';
  return (
    line: line,
    note: '${endpointKindLabel(preferred.kind)} ${preferred.url} 拨不通$reason',
  );
}

/// 将 P2P 内部失败码翻成操作者能用来判断下一步的说法。
String p2pFailureLabel(String reason) {
  final code = reason.split(RegExp(r'[:：]')).first.trim();
  return switch (code) {
    'stun_failed' => '没有取得公网映射地址',
    // Connector 只有在请求方候选为空时才发这个旧 wire reason；它不证明电脑地址
    // 缺失，也不证明 UDP 被拦截（见 `connector/src/transport/p2p/negotiator.ts`）。
    'udp_blocked' => '请求方没有提供可用的打洞地址',
    // 旧连接器可能仍回这个码，但当前实现没有 NAT 类型分类器，保守说拒绝事实。
    'symmetric_both' => '电脑拒绝了这次 P2P 协商',
    'timeout' => '打洞超时',
    'no-candidate' => '本机没有可用的打洞地址',
    'no-peer-candidate' => '电脑没有返回可用地址',
    'socket-failed' => '本机无法打开 UDP 通道',
    'switch_failed' => '打洞成功，但 P2P 数据通道没有成为当前连接',
    'disabled' => '电脑侧没有开放 P2P',
    _ => 'P2P 协商被拒绝或直连通道未建立',
  };
}

/// 连接状态的**界面视图**，与 `core/connection.dart` 的协议状态分开。
enum ConnectionStateView {
  idle,
  connecting,
  handshaking,
  serving,
  backoff,
  closed,
  gaveUp,
}

String? _allFailedNote(
  List<Endpoint> endpoints,
  EndpointAttempt? Function(Endpoint) attemptOf,
) {
  if (endpoints.isEmpty) return null;
  for (final endpoint in endpoints) {
    if (attemptOf(endpoint)?.ok != false) return null;
  }
  return '${endpoints.length} 个端点都未建立连接';
}
