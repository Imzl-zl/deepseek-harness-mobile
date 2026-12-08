/// 本机候选的挑选判据（`core/p2p/p2p_local_candidates.dart`）。
///
/// 判据必须在纯 Dart 里可测：`NetworkInterface` 枚举到的地址随机器变，
/// 而"哪些能写进 `p2p.negotiate`"是协议问题（规范 `p2p-direct.md` §4.1）。
/// 与电脑侧 `isPrivateV4` / `isGlobalV6` 必须是同一套判据，否则两端挑出的候选对不上。
library;

import 'package:dsh_mobile/core/p2p/p2p_local_candidates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('局域网 IPv4 全收，回环与公网 IPv4 都不收', () {
    final picked = selectHostCandidates(const [
      '192.168.2.29',
      '10.1.2.3',
      '172.16.5.4',
      '172.32.0.1', // 不在 172.16/12 里
      '127.0.0.1', // 回环
      '8.8.8.8', // 公网：那是 srflx 要回答的事
    ], port: 47900);
    expect(picked.map((c) => c.host), [
      '192.168.2.29',
      '10.1.2.3',
      '172.16.5.4',
    ]);
    expect(picked.every((c) => c.family == 4 && c.kind == 'host'), isTrue);
    expect(picked.every((c) => c.port == 47900), isTrue);
  });

  test('IPv6 只收全局单播：链路本地、唯一本地、回环都排除', () {
    final picked = selectHostCandidates(const [
      '2408:8240:1:2::1', // GUA
      'fe80::1', // 链路本地
      'fc00::1', // 唯一本地
      'fd12:3456::1', // 唯一本地
      '::1', // 回环
    ], port: 47900);
    expect(picked.map((c) => c.host), ['2408:8240:1:2::1']);
    expect(picked.single.family, 6);
  });

  test('IPv4 排在 IPv6 前面（同一 WiFi 最常见的那条先报）', () {
    final picked = selectHostCandidates(const [
      '2408:8240:1:2::1',
      '192.168.2.29',
    ], port: 47900);
    expect(picked.map((c) => c.family), [4, 6]);
  });

  test('重复地址只报一次（多网卡上同一个地址会出现多次）', () {
    final picked = selectHostCandidates(const [
      '192.168.2.29',
      ' 192.168.2.29 ',
    ], port: 47900);
    expect(picked.length, 1);
  });

  test('认不出的字符串一律跳过（不猜、不抛）', () {
    final picked = selectHostCandidates(const [
      '',
      'not-an-ip',
      '1.2.3',
      '1.2.3.256',
      ':::', // 畸形
    ], port: 47900);
    expect(picked, isEmpty);
  });
}
