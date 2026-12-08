/// `RawDatagramSocket` 的薄封装：`core/p2p/udp_socket_port.dart` 的**唯一** io 实现。
///
/// `dart:io` 只许出现在这里（`node app/tools/verify-platform-boundary.mjs` 会拦
/// `core/` 里的平台 import）。它只做三件事：绑、发、把 `RawSocketEvent.read` 翻成
/// `(bytes, host, port)` 交给上层。**没有重试、没有缓冲、没有地址学习** ——
/// 那些属于 `core/p2p/` 的纯逻辑。
///
/// ## 为什么处理器是"换"而不是"订阅表"
///
/// [RawDatagramSocket] 是**单订阅**流：`listen` 过一次就不能再听。
/// 所以这里只挂**一个**流监听（[_ensureListening]），`onMessage` 只是换掉当前处理器 ——
/// STUN 查询 → 打洞 → ARQ 的交接因此不会因为"重新 listen"炸掉。
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../core/p2p/udp_socket_port.dart';

/// 一张绑好的 UDP socket。
class UdpSocketIo implements UdpSocketPort {
  UdpSocketIo._(this._socket);

  /// 绑一张 socket。`host` 只接受 IP 字面量（`0.0.0.0` / `::` / 具体网卡地址）。
  ///
  /// 默认绑 `0.0.0.0`：STUN 与 srflx 候选都是 IPv4。IPv6 那条腿要双栈时由调用方
  /// 显式传 `'::'` —— 三端（iOS / Android / 鸿蒙）内核对双栈绑定的支持不一致，
  /// 这个选择不该藏在一个默认值里。
  static Future<UdpSocketIo> bind({
    String host = '0.0.0.0',
    int port = 0,
    bool reuseAddress = false,
  }) async {
    final address = InternetAddress.tryParse(host);
    if (address == null) {
      throw ArgumentError.value(host, 'host', '必须是 IP 字面量');
    }
    final socket = await RawDatagramSocket.bind(
      address,
      port,
      reuseAddress: reuseAddress,
    );
    return UdpSocketIo._(socket);
  }

  final RawDatagramSocket _socket;
  P2pDatagramHandler? _handler;
  StreamSubscription<RawSocketEvent>? _subscription;
  Object? _lastError;
  bool _closed = false;

  /// 最近一次 socket 级错误（如 ICMP port unreachable）。
  ///
  /// **不在这里做决定**：UDP 的 socket 级错误通常是路由/接口问题，不是"这一个包"
  /// 的问题。留给上层按需读取，而不是把一次网络抖动升级成断连。
  Object? get lastError => _lastError;

  @override
  int get localPort => _socket.port;

  @override
  void sendP2p(Uint8List bytes, String host, int port) {
    if (_closed) return;
    final address = InternetAddress.tryParse(host);
    if (address == null) {
      // P2P 候选全部来自本机枚举 / STUN / 对端自报，都是 IP 字面量。
      // 走到这里说明上游装配错了 —— 抛出来，别让包无声消失。
      throw ArgumentError.value(host, 'host', 'P2P 目标必须是 IP 字面量');
    }
    _socket.send(bytes, address, port);
  }

  @override
  void onMessage(P2pDatagramHandler? handler) {
    _handler = handler;
    if (handler != null) _ensureListening();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _handler = null;
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
    _socket.close();
  }

  void _ensureListening() {
    if (_subscription != null || _closed) return;
    _subscription = _socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      var datagram = _socket.receive();
      while (datagram != null) {
        final handler = _handler;
        if (handler != null) {
          handler(
            datagram.data,
            normalizePeerAddress(datagram.address.address),
            datagram.port,
          );
        }
        datagram = _socket.receive();
      }
    }, onError: (Object error) => _lastError = error);
  }
}

/// IPv4-mapped IPv6（`::ffff:192.168.1.5`）还原成 IPv4。
///
/// 双栈 socket 下 IPv4 对端全是这个形态。留着 `::ffff:` 前缀的后果很隐蔽：
/// 把地址原样回给对端或写进候选，对端拿到的是**拨不回来**的地址，
/// 症状是"打洞包发出去了、没有任何回应"（电脑侧 `udp-socket.ts` 同一个处理）。
String normalizePeerAddress(String address) {
  final mapped = RegExp(
    r'^::ffff:(\d+\.\d+\.\d+\.\d+)$',
    caseSensitive: false,
  ).firstMatch(address);
  return mapped == null ? address : mapped.group(1)!;
}

/// 枚举本机**非回环、非链路本地**的地址，交给 `core/p2p/p2p_local_candidates.dart`
/// 挑成候选。
///
/// 为什么"枚举"在平台层而"挑"在 core：`NetworkInterface` 是 `dart:io`，
/// 而"哪些地址能写进协商"是**协议判据**（规范 §4.1），必须能在纯单测里用一串
/// 字符串验 —— 判据跑到平台层就等于只能在真机上试。
/// 把域名解析成 IP 字面量（`core/p2p/stun_client.dart` 的 [P2pHostResolver]）。
///
/// 为什么解析只在这一层：`InternetAddress.lookup` 是 `dart:io`，而"STUN 服务器叫什么名字"
/// 是配置里的事 —— 协议层不该知道 DNS。解析失败回 `null`，调用方跳过那条服务器。
Future<String?> resolveUdpHost(String host) async {
  try {
    final addresses = await InternetAddress.lookup(host);
    for (final address in addresses) {
      if (address.type == InternetAddressType.IPv4) return address.address;
    }
    // 没有 IPv4 时退回第一条（IPv6）：STUN 客户端只认 IPv4 的映射，
    // 但"解析成 IPv6 再试"比"直接放弃这个服务器"更接近用户想要的结果。
    return addresses.isEmpty ? null : addresses.first.address;
  } on Object {
    return null;
  }
}

Future<List<String>> localUdpAddresses() async {
  final interfaces = await NetworkInterface.list(
    includeLoopback: false,
    includeLinkLocal: false,
    type: InternetAddressType.any,
  );
  return [
    for (final interface in interfaces)
      for (final address in interface.addresses) address.address,
  ];
}
