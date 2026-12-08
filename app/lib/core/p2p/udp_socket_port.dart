/// UDP socket 缝（规范 §6）：P2P 内核与平台之间**唯一**的平台相关接缝。
///
/// STUN 客户端、打洞器、ARQ 都只认这个抽象 —— 于是"丢包 / 乱序 / 重复 /
/// 只有单向通"这些场景可以用内存实现在单测里精确构造
/// （`platform/udp_socket_memory.dart`），真实现只有一张
/// （`platform/udp_socket_io.dart`，`RawDatagramSocket` 只在那里）。
///
/// **本文件是纯 Dart**：不许 import `dart:io` 或 `package:flutter/*`
/// （`node app/tools/verify-platform-boundary.mjs` 会拦）。
library;

import 'dart:typed_data';

/// 入站数据报的处理器：`(载荷, 来源 host, 来源 port)`。
typedef P2pDatagramHandler =
    void Function(Uint8List bytes, String host, int port);

/// 一张已绑定的 UDP socket。
abstract interface class UdpSocketPort {
  /// 真正绑上的本地端口（绑 `0` 时由内核分配）。
  int get localPort;

  /// 发一个数据报。**不保证送达**（UDP 本来就是"发了算"）。
  void sendP2p(Uint8List bytes, String host, int port);

  /// 安装入站处理器；传 `null` 摘掉。
  ///
  /// **单处理器**而不是订阅表：同一时刻只有一段逻辑在消费入站包
  /// （STUN 查询 → 打洞 → ARQ），三者的交接是显式的（前一个摘掉、后一个装上）。
  /// 多个订阅者会让"这个包该归谁"变得含糊，而含糊的后果是打洞包被 ARQ 当垃圾丢掉。
  void onMessage(P2pDatagramHandler? handler);

  /// 关 socket。**幂等**。
  Future<void> close();
}
