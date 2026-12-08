/// 从"本机地址"里挑出可以写进 `p2p.negotiate` 的 **host 候选**（规范 `p2p-direct.md` §4.1）。
///
/// 为什么要挑而不是全报：
/// - **回环**只在本机内成立，报给对端等于让它往自己身上打；
/// - **链路本地 IPv6**（`fe80::/10`）的作用域是一个网段、且必须带 zone id 才拨得出去；
/// - **公网 IPv4 直接报没有意义**：那正是 `srflx`（STUN 映射）要回答的问题，
///   而家宽的公网 IPv4 通常是路由器地址，不是手机那台机器。
///
/// 这个文件是**纯逻辑**：地址从 `platform/` 枚举来（那里才有 `NetworkInterface`），
/// 判据在这里 —— 于是判据可以在单测里用一串字符串验，不需要真的网卡。
library;

import 'puncher.dart' show P2pCandidate;

/// 把这批地址挑成候选。`port` 是本端 socket 的端口（host 候选用的就是它）。
///
/// 顺序即"先报哪个"：局域网 IPv4 在前（同一 WiFi 最常见），IPv6 GUA 在后
/// （没有 NAT、穿透成功率最高，但只覆盖一部分家宽）。
List<P2pCandidate> selectHostCandidates(
  Iterable<String> addresses, {
  required int port,
}) {
  final seen = <String>{};
  final v4 = <P2pCandidate>[];
  final v6 = <P2pCandidate>[];
  for (final address in addresses) {
    final trimmed = address.trim();
    if (trimmed.isEmpty || !seen.add(trimmed)) continue;
    if (isPrivateV4(trimmed)) {
      v4.add(P2pCandidate(host: trimmed, port: port, family: 4, kind: 'host'));
      continue;
    }
    if (isGlobalV6(trimmed)) {
      v6.add(P2pCandidate(host: trimmed, port: port, family: 6, kind: 'host'));
    }
  }
  return [...v4, ...v6];
}

/// RFC1918（`10/8`、`172.16/12`、`192.168/16`）。
///
/// 与 `connector/src/transport/p2p/p2p-manager.ts` 的 `isPrivateV4` 同一判据 ——
/// 两端要挑出同一种候选，否则一边报了另一边不认，候选列表就对不上。
bool isPrivateV4(String address) {
  final parts = address.split('.');
  if (parts.length != 4) return false;
  final octets = <int>[];
  for (final part in parts) {
    if (part.isEmpty || part.length > 3) return false;
    final value = int.tryParse(part);
    if (value == null || value < 0 || value > 255) return false;
    octets.add(value);
  }
  final a = octets[0];
  final b = octets[1];
  return a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);
}

/// IPv6 全局单播（`2000::/3`），排除回环、链路本地与唯一本地（`fc00::/7`）。
bool isGlobalV6(String address) {
  final lower = address.toLowerCase();
  if (!lower.contains(':')) return false;
  if (lower == '::1' || lower == '::') return false;
  if (lower.startsWith('fe80') ||
      lower.startsWith('fc') ||
      lower.startsWith('fd')) {
    return false;
  }
  final head = lower.split(':').first;
  final value = int.tryParse(head.padLeft(4, '0'), radix: 16);
  if (value == null) {
    // `::1.2.3.4` 这种以 `::` 开头的写法落在这里：不是全局单播。
    return false;
  }
  return value >= 0x2000 && value <= 0x3fff;
}
