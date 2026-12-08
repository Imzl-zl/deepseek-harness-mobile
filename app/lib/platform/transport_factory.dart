/// 端点 → 真实传输的分派点。**`core/` 与 `platform/` 之间唯一的一座桥。**
///
/// 为什么它住在 `platform/`：`core/endpoint.dart` 只定义 [Endpoint] 这个值类型，
/// 而"造出哪个传输"需要 `TicketedWebSocketTransport` 与 `WebSocketTransport`，
/// 两者都在 `platform/`（`core/` 禁 import `platform/`，
/// `verify-platform-boundary.mjs` 的 `core-no-platform-import` 会拦）。
///
/// 于是 `EndpointTransport`（在 `core/`）收一个 `TransportFactory` 函数，
/// 由装配点把本函数注入进去 —— 依赖倒置，`core/` 因此能被纯 Dart 单测驱动。
///
/// ## 第三档：`p2p`
///
/// P2P 会话**没有 `Endpoint` 形态**：它的地址集合（候选）与 `connId` / `punchKey`
/// 来自 `p2p.negotiate` 的一次应答，随会话生灭，没有可持久化的 URL。所以它不进端点书、
/// 也不该给 [EndpointKind] 多一个值（那会让端点解析、落盘与"添加端点"界面多一档
/// "没有地址的端点"）。调用方带着 [P2pDial] 走进**同一个**分派点 ——
/// "谁造传输"的答案仍然只有这一个函数（规范 `p2p-direct.md` §6 的「分派点」一行）。
library;

import 'dart:typed_data';

import '../core/endpoint.dart';
import '../core/p2p/p2p_clock.dart';
import '../core/p2p/p2p_crypto.dart';
import '../core/p2p/puncher.dart';
import '../core/p2p/udp_socket_port.dart';
import '../core/p2p/udp_transport.dart';
import '../core/transport.dart';
import 'ticketed_transport.dart';
import 'websocket_transport.dart';

/// 一次 P2P 打洞会话的拨号参数（`p2p.negotiate` 之后由协调层填）。
///
/// [socket] 已经绑好（`platform/udp_socket_io.dart` 或单测的内存替身）：
/// 打洞与 ARQ 共用**同一张** socket —— 换 socket 就等于换映射，NAT 不认。
class P2pDial {
  const P2pDial({
    required this.socket,
    required this.connId,
    required this.punchKey,
    required this.role,
    required this.candidates,
    this.clock = const SystemP2pClock(),
  });

  final UdpSocketPort socket;

  /// 4 字节会话标识（`p2p.negotiate` 里同一个值）。
  final int connId;

  /// 32 字节临时密钥（只在 E2EE 通道内过线）。
  final Uint8List punchKey;

  /// 发起方 = 手机（A），应答方 = 电脑（B）。
  final P2pRole role;

  /// 对方的候选地址（自己的候选在 `p2p.negotiate` 里发出去）。
  final List<P2pCandidate> candidates;

  /// 时钟缝（单测注入假时钟）。
  final P2pClock clock;
}

/// 造一个端点的传输。
///
/// **分派只有这一处**：加第三种端点（蓝牙 / Tailscale-only / 云中转）
/// 只加一个分支，不碰 `EndpointTransport`，也不碰装配点。
///
/// **建连超时按 kind 分档**：直连是"同一局域网"——要么毫秒级应答，要么就是
/// 死的（手机换了网络 / 电脑改了地址），10s 的超时会让每个死地址都拖满 10 秒
/// （2026-10-17 真机实测：三个拨不通的 IPv6 地址把冷启动拖成 30 秒）。
/// 中转可能在公网，保留 10s。
///
/// P2P 的"超时"不是建连超时而是[打洞预算][punchBudgetMs]（3s）：它是 UDP，
/// 没有拨号握手可等，预算用完就判这条路不通并静默留在中转。
ChannelTransport transportFor(
  Endpoint endpoint, {
  TicketSource? ticket,
  Duration? connectTimeout,
  P2pDial? p2p,
}) {
  if (p2p != null) {
    return UdpTransport(
      socket: p2p.socket,
      connId: p2p.connId,
      punchKey: p2p.punchKey,
      role: p2p.role,
      candidates: p2p.candidates,
      clock: p2p.clock,
    );
  }
  switch (endpoint.kind) {
    case EndpointKind.relay:
      // 中转只认 `/ws/device?ticket=<票>`（拿根路径去连会得到 404，
      // 而中转对 404 只 debug 日志，手机侧看起来像"连不上、无原因"），
      // 所以票是**必需**的 —— 缺了就直接说，不静默降级成拨根路径。
      final source = ticket;
      if (source == null) {
        throw TransportException('中转端点需要票源：${endpoint.url}');
      }
      return TicketedWebSocketTransport(
        endpoint: endpoint.url,
        ticket: source,
        connectTimeout: connectTimeout ?? const Duration(seconds: 10),
      );
    case EndpointKind.direct:
      // 直连面没有票、没有固定路径：鉴权就是握手本身
      // （未配对设备在 `hello` 处被 `protocol/not-paired` 拒）。
      // 地址由连接器 `endpoint.describe` 自报，原样拨。
      return WebSocketTransport(
        WebSocketTransportOptions(
          url: endpoint.url,
          connectTimeout: connectTimeout ?? const Duration(seconds: 3),
        ),
      );
  }
}
