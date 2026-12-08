/// 内存 UDP 替身：几张 socket 共用一个 [MemoryUdpNetwork]，带四个网络损坏开关。
///
/// 它存在的理由不是"省一张真 socket"，而是**让丢包/乱序/重复/单向通可以被精确构造**：
/// 真网络里这些场景只能碰运气复现，而 ARQ 的每一条规则（累计确认、SACK、快速重传、
/// 保活判断开、FIN）都依赖它们。开关由注入的 `Random(seed)` 驱动，**同一 seed 同一序列**。
///
/// 地址模型（打洞测试需要）：每张 socket 有一个本地地址与一个**公网映射地址**
/// （默认相同）。发到公网地址的包会落到那张 socket，而收方看到的来源是发送方的
/// **公网地址** —— 这正是 NAT 之后 "我看到的是你的 srflx，不是你的 host" 的形态。
///
/// ## 四个开关（规范 §6 要求的那四个）
///
/// - [dropRate]：丢包率；
/// - [reorderRate]：乱序（相邻两包交换到达顺序）；
/// - [duplicateRate]：重复投递；
/// - [onlyFromLocalPort]：只投递来自这一个本地端口的包（= 只单向通）。
///
/// 另有一个**测试钩子** [dropPacket]：按包内容精确丢某几个包（快速重传用例要
/// "只丢第一片"这种确定性，概率开关做不到）。
library;

import 'dart:math';
import 'dart:typed_data';

import '../core/p2p/udp_socket_port.dart';

/// 内存网络的配置与地址路由。
class MemoryUdpNetwork {
  MemoryUdpNetwork({
    int seed = 0,
    this.dropRate = 0,
    this.reorderRate = 0,
    this.duplicateRate = 0,
    this.onlyFromLocalPort,
    this.dropPacket,
  }) : _random = Random(seed);

  /// 丢包率（0..1，双向）。
  double dropRate;

  /// 乱序概率（0..1）：相邻两包交换到达顺序。
  double reorderRate;

  /// 重复投递概率（0..1）。
  double duplicateRate;

  /// 只投递来自这个本地端口的包；`null` = 双向都通。
  ///
  /// 置成 A 的端口就是"只有 A→B 通，B→A 全丢"。
  int? onlyFromLocalPort;

  /// 精确丢包（返回 `true` 的包不会被投递）。测试钩子。
  bool Function(Uint8List bytes)? dropPacket;

  final Random _random;
  final List<MemoryUdpSocket> _sockets = <MemoryUdpSocket>[];
  int _nextPort = 40000;
  _Datagram? _held;

  /// 绑一张内存 socket。
  ///
  /// [publicHost] / [publicPort] 是"世界看到的我"（NAT 映射）；缺省与本地地址相同。
  MemoryUdpSocket bind({
    String host = '127.0.0.1',
    int? port,
    String? publicHost,
    int? publicPort,
  }) {
    final localPort = port ?? _nextPort++;
    final socket = MemoryUdpSocket._(
      this,
      localHost: host,
      localPort: localPort,
      publicHost: publicHost ?? host,
      publicPort: publicPort ?? localPort,
    );
    _sockets.add(socket);
    return socket;
  }

  void _send(MemoryUdpSocket from, Uint8List bytes, String host, int port) {
    final only = onlyFromLocalPort;
    if (only != null && from.localPort != only) return;
    final gate = dropPacket;
    if (gate != null && gate(bytes)) return;
    final target = _resolve(host, port);
    // 没人绑这个地址：死服务器 / 被防火墙挡掉的目的地。两者都是"静默丢失"。
    if (target == null) return;

    final datagram = _Datagram(
      bytes: Uint8List.fromList(bytes),
      fromHost: from.publicHost,
      fromPort: from.publicPort,
      to: target,
    );
    // 三个开关的随机抽样顺序固定：同一 seed 下的行为才可复现。
    final drop = _random.nextDouble() < dropRate;
    final duplicate = _random.nextDouble() < duplicateRate;
    final hold = _random.nextDouble() < reorderRate;

    if (_held != null) {
      // 先送新的、再送压住的那个 —— 这才是"乱序"，不是"永远压着"。
      final previous = _held!;
      _held = null;
      if (!drop) _deliver(datagram);
      _deliver(previous);
      return;
    }
    if (drop) return;
    if (hold) {
      _held = datagram;
      return;
    }
    _deliver(datagram);
    if (duplicate) _deliver(datagram);
  }

  MemoryUdpSocket? _resolve(String host, int port) {
    for (final socket in _sockets) {
      if (socket._closed) continue;
      if (socket.localHost == host && socket.localPort == port) return socket;
      if (socket.publicHost == host && socket.publicPort == port) return socket;
    }
    return null;
  }

  void _deliver(_Datagram datagram) => datagram.to._receive(
    datagram.bytes,
    datagram.fromHost,
    datagram.fromPort,
  );

  void _remove(MemoryUdpSocket socket) => _sockets.remove(socket);
}

/// 一张内存 socket。
class MemoryUdpSocket implements UdpSocketPort {
  MemoryUdpSocket._(
    this._network, {
    required this.localHost,
    required this.localPort,
    required this.publicHost,
    required this.publicPort,
  });

  final MemoryUdpNetwork _network;

  /// 绑定的地址（候选里的 `host` 候选就用它）。
  final String localHost;

  @override
  final int localPort;

  /// 世界看到的地址（srflx 候选用它做 NAT 模拟）。
  final String publicHost;
  final int publicPort;

  P2pDatagramHandler? _handler;
  bool _closed = false;

  /// `host:port` 标签（日志与断言用）。
  String get label => '$localHost:$localPort';

  @override
  void sendP2p(Uint8List bytes, String host, int port) {
    if (_closed) return;
    _network._send(this, bytes, host, port);
  }

  @override
  void onMessage(P2pDatagramHandler? handler) => _handler = handler;

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _handler = null;
    _network._remove(this);
  }

  void _receive(Uint8List bytes, String host, int port) {
    if (_closed) return;
    final handler = _handler;
    if (handler == null) return;
    handler(bytes, host, port);
  }
}

class _Datagram {
  const _Datagram({
    required this.bytes,
    required this.fromHost,
    required this.fromPort,
    required this.to,
  });

  final Uint8List bytes;
  final String fromHost;
  final int fromPort;
  final MemoryUdpSocket to;
}
