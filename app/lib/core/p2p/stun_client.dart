/// 极简 STUN 客户端：**只做**"发一个 Binding Request、解 IPv4 的 `XOR-MAPPED-ADDRESS`"。
///
/// 规范在 `docs/subsystems/p2p-direct.md` §2。它是跨网打洞的第一问：两端都坐在 NAT
/// 后面，谁也不知道自己在公网上长什么样，只能问一个公网上的第三方。
///
/// ## 两条必须记住的规矩
///
/// 1. **不假设固定偏移**：属性区要逐个走。公共 STUN 会在 `XOR-MAPPED-ADDRESS`
///    前面塞 `SOFTWARE` / `MAPPED-ADDRESS` / `RESPONSE-ORIGIN`（实测
///    `stun.miwifi.com` 回 68 字节），按"第 28 字节就是地址"切会在公共 STUN 上解出垃圾。
/// 2. **失败不抛**：全部服务器都不应时返回 `null`，由调用方判成 `stun_failed`
///    并留在中转。自建中转的 `:3478` 需要服务器所有人去控制台放行，未放行时
///    **必须**自动回退公共 STUN，而不是报错。
///
/// 本文件是**纯 Dart**：socket 只认 [UdpSocketPort]，定时器只认 [P2pClock]。
library;

import 'dart:async';
import 'dart:typed_data';

import '../frame.dart' show randomBytes;
import 'p2p_clock.dart';
import 'udp_socket_port.dart';

/// STUN 拿到的公网映射。
typedef MappedAddress = ({String ip, int port});

const int _stunMagicCookie = 0x2112a442;
const int _stunBindingRequestType = 0x0001;
const int _stunBindingSuccessType = 0x0101;
const int _stunXorMappedAddressType = 0x0020;
const List<int> _magicCookieBytes = <int>[0x21, 0x12, 0xa4, 0x42];

/// 每个服务器的等待上限（与电脑侧同一个默认值）。
const Duration defaultStunTimeout = Duration(milliseconds: 1500);

/// 20 字节 Binding Request：`type 0x0001`、长度 0、魔数 `0x2112A442`、12 字节事务 id。
Uint8List encodeBindingRequest(Uint8List transactionId) {
  if (transactionId.length != 12) {
    throw ArgumentError.value(
      transactionId.length,
      'transactionId',
      '必须是 12 字节',
    );
  }
  final request = Uint8List(20);
  final view = ByteData.sublistView(request);
  view.setUint16(0, _stunBindingRequestType, Endian.big);
  view.setUint16(2, 0, Endian.big);
  view.setUint32(4, _stunMagicCookie, Endian.big);
  request.setRange(8, 20, transactionId);
  return request;
}

/// 从应答里解出 IPv4 的 `XOR-MAPPED-ADDRESS`；解不出返回 `null`。
///
/// 只认 `family = 0x01`：srflx 候选统一走 IPv4，IPv6 那条腿直接用本地 GUA，
/// 不需要问任何人（规范 §4.3）。
MappedAddress? parseXorMappedV4(Uint8List response) {
  if (response.length < 20) return null;
  final view = ByteData.sublistView(response);
  // 只认 Binding Success Response：一个错误应答（0x0111 等）里也可能有地址属性，
  // 而那不是"我的公网映射"。
  if (view.getUint16(0, Endian.big) != _stunBindingSuccessType) return null;
  if (view.getUint32(4, Endian.big) != _stunMagicCookie) return null;
  final end = 20 + view.getUint16(2, Endian.big);
  if (end > response.length) return null;
  var offset = 20;
  while (offset + 4 <= end) {
    final type = view.getUint16(offset, Endian.big);
    final length = view.getUint16(offset + 2, Endian.big);
    final valueAt = offset + 4;
    if (valueAt + length > end) return null;
    if (type == _stunXorMappedAddressType) {
      if (length != 8) return null;
      if (view.getUint8(valueAt + 1) != 0x01) return null;
      final port = view.getUint16(valueAt + 2, Endian.big) ^ 0x2112;
      final ip = <int>[
        for (var index = 0; index < 4; index += 1)
          view.getUint8(valueAt + 4 + index) ^ _magicCookieBytes[index],
      ].join('.');
      return (ip: ip, port: port);
    }
    // 属性区按 4 字节对齐（RFC 5389 §15）—— `length` 不是 4 的倍数时也要跳满整格。
    offset = valueAt + ((length + 3) ~/ 4) * 4;
  }
  return null;
}

/// 把域名解析成 IP 字面量。**由 `platform/` 注入**（`InternetAddress.lookup` 是 `dart:io`）。
///
/// 为什么必须有这一层：[UdpSocketPort.sendP2p] 只收 **IP 字面量**（那层不做 DNS，
/// 见 `udp_socket_io.dart` 的理由）。而 STUN 列表里写的是人记的名字
/// （`stun.miwifi.com:3478`）—— 少了这一步，第一次问 STUN 就抛
/// `P2P 目标必须是 IP 字面量`，整条 P2P 链**在第一步就死**，而日志只会显示
/// "升级失败"（2026-12-08 真机实测的原始症状）。
///
/// 回 `null` = 解析不出来（那条服务器跳过，继续试下一个）。
/// 取舍与真机症状见 `.agents/notes/implemented/2026-12-08-p2p-real-device-findings.md`。
typedef P2pHostResolver = Future<String?> Function(String host);

/// 依次问每个 `host:port`，回第一个解出来的映射；全失败回 `null`（**不抛**）。
///
/// 为什么按顺序而不是并发：并发会让"内置中转明明可用却先用了公共 STUN"变成常态
/// （公共 STUN 通常更近、更快），而我们希望映射来自自己的服务器 ——
/// 少一个第三方知道"谁在什么时候要打洞"。
///
/// [clock] 是定时器缝：单测注入假时钟，于是"第一个服务器无应答、第二个才回"
/// 这条路径不必真等 1.5 秒。
Future<MappedAddress?> queryStun({
  required UdpSocketPort socket,
  required List<String> servers,
  Duration timeout = defaultStunTimeout,
  P2pClock clock = const SystemP2pClock(),
  P2pHostResolver? resolve,
}) async {
  for (final server in servers) {
    final peer = parseStunServer(server);
    if (peer == null) continue;
    final host = isIpLiteral(peer.host)
        ? peer.host
        : await resolve?.call(peer.host);
    if (host == null || !isIpLiteral(host)) continue;
    final mapped = await _queryOne(
      socket: socket,
      clock: clock,
      host: host,
      port: peer.port,
      timeout: timeout,
    );
    if (mapped != null) return mapped;
  }
  return null;
}

/// 是不是 IPv4/IPv6 字面量（`UdpSocketPort.sendP2p` 的准入条件）。
bool isIpLiteral(String host) {
  final v4 = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');
  if (v4.hasMatch(host)) return true;
  // IPv6 至少要有一个 `:`；是否合法由平台层兜底（这里只挡"明显是域名"）。
  return host.contains(':');
}

/// `host:port` → 两半。IPv6 字面量带方括号时去掉方括号（不带时按最后一个 `:` 切）。
({String host, int port})? parseStunServer(String text) {
  final trimmed = text.trim();
  final cut = trimmed.lastIndexOf(':');
  if (cut <= 0) return null;
  final port = int.tryParse(trimmed.substring(cut + 1));
  if (port == null || port <= 0 || port > 65535) return null;
  var host = trimmed.substring(0, cut);
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  if (host.isEmpty) return null;
  return (host: host, port: port);
}

Future<MappedAddress?> _queryOne({
  required UdpSocketPort socket,
  required P2pClock clock,
  required String host,
  required int port,
  required Duration timeout,
}) {
  final completer = Completer<MappedAddress?>();
  final transactionId = randomBytes(12);
  P2pTimer? timer;

  void finish(MappedAddress? value) {
    if (completer.isCompleted) return;
    timer?.cancel();
    socket.onMessage(null);
    completer.complete(value);
  }

  socket.onMessage((bytes, fromHost, fromPort) {
    // 只看"这个服务器发回来的"：别的包（比如上一轮迟到的应答）不参与匹配。
    if (fromPort != port) return;
    if (bytes.length < 20) return;
    if (ByteData.sublistView(bytes).getUint32(4, Endian.big) !=
        _stunMagicCookie) {
      return;
    }
    if (!_bytesEqual(bytes, 8, 20, transactionId)) return;
    finish(parseXorMappedV4(bytes));
  });
  timer = clock.schedule(timeout, () => finish(null));
  socket.sendP2p(encodeBindingRequest(transactionId), host, port);
  return completer.future;
}

bool _bytesEqual(Uint8List bytes, int start, int end, Uint8List other) {
  if (end - start != other.length) return false;
  for (var index = 0; index < other.length; index += 1) {
    if (bytes[start + index] != other[index]) return false;
  }
  return true;
}
