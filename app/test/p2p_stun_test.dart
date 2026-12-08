/// 极简 STUN 客户端（`core/p2p/stun_client.dart`）的解析与回退测试（规范 §2）。
///
/// 三条判据：
///
/// 1. **不假设固定偏移**：RFC 5769 §2.2 的应答把 `SOFTWARE` 放在
///    `XOR-MAPPED-ADDRESS` 前面 —— 按偏移切会解出垃圾，逐个走属性区才解得对；
/// 2. **只认 `XOR-MAPPED-ADDRESS`**：只有 `MAPPED-ADDRESS` 时等于"没拿到映射"（`null`），
///    而不是"用错属性凑一个地址出来"；
/// 3. **按顺序回退**：第一个服务器无应答就用第二个；全部失败返回 `null`（**不抛**）。
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_mobile/core/p2p/stun_client.dart';
import 'package:dsh_mobile/platform/udp_socket_memory.dart';
import 'package:flutter_test/flutter_test.dart';

import 'p2p_test_support.dart';

const List<int> _cookie = <int>[0x21, 0x12, 0xa4, 0x42];

/// RFC 5769 §2.2 的样例应答：`SOFTWARE` 在前，`XOR-MAPPED-ADDRESS` 在后。
const String _rfc5769WithSoftware =
    '0101003c2112a442b7e7a701bc34d686fa87dfae8022000b7465737420766563746f72'
    '20002000080001a147e112a643000800142b91f599fd9e90c38c7489f92af9ba53f06be7d780280004c07d4c96';

/// 最简应答：只有一个 `XOR-MAPPED-ADDRESS`。
const String _rfc5769Minimal =
    '0101000c2112a442b7e7a701bc34d686fa87dfae002000080001a147e112a643';

/// 只有 `MAPPED-ADDRESS (0x0001)`：我们不认这个属性。
const String _mappedOnly =
    '0101000c2112a442b7e7a701bc34d686fa87dfae0001000800018055c0000201';

/// 声明长度超过实到字节。
const String _truncated =
    '0101003c2112a442b7e7a701bc34d686fa87dfae002000080001a147';

Uint8List _hex(String text) {
  final out = Uint8List(text.length ~/ 2);
  for (var index = 0; index < out.length; index += 1) {
    out[index] = int.parse(text.substring(index * 2, index * 2 + 2), radix: 16);
  }
  return out;
}

/// 造一个"看起来正常"的 Binding Success Response（测试里的假服务器用）。
Uint8List _stunResponse({
  required Uint8List transactionId,
  required String ip,
  required int port,
}) {
  final attribute = Uint8List(12);
  final view = ByteData.sublistView(attribute);
  view.setUint16(0, 0x0020, Endian.big);
  view.setUint16(2, 8, Endian.big);
  view.setUint8(5, 0x01);
  view.setUint16(6, port ^ 0x2112, Endian.big);
  final parts = ip.split('.').map(int.parse).toList();
  for (var index = 0; index < 4; index += 1) {
    view.setUint8(8 + index, parts[index] ^ _cookie[index]);
  }
  final response = Uint8List(20 + attribute.length);
  final head = ByteData.sublistView(response);
  head.setUint16(0, 0x0101, Endian.big);
  head.setUint16(2, attribute.length, Endian.big);
  head.setUint32(4, 0x2112a442, Endian.big);
  response.setRange(8, 20, transactionId);
  response.setRange(20, response.length, attribute);
  return response;
}

void main() {
  test('RFC 5769 §2.2（SOFTWARE 在前）：解出 192.0.2.1:32853', () {
    final mapped = parseXorMappedV4(_hex(_rfc5769WithSoftware));
    expect(mapped, isNotNull);
    expect(mapped!.ip, '192.0.2.1');
    expect(mapped.port, 32853);
  });

  test('最简应答（XOR-MAPPED-ADDRESS 紧跟头）：同样解得出', () {
    final mapped = parseXorMappedV4(_hex(_rfc5769Minimal));
    expect(mapped, (ip: '192.0.2.1', port: 32853));
  });

  test('只有 MAPPED-ADDRESS：回 null（我们不认那个属性）', () {
    expect(parseXorMappedV4(_hex(_mappedOnly)), isNull);
  });

  test('声明长度超过实到字节：回 null（截断包当没应答）', () {
    expect(parseXorMappedV4(_hex(_truncated)), isNull);
  });

  test('不是 Binding Success Response：回 null（错误应答里的地址不是我的映射）', () {
    final bytes = _hex(_rfc5769Minimal);
    ByteData.sublistView(bytes).setUint16(0, 0x0111, Endian.big);
    expect(parseXorMappedV4(bytes), isNull);
  });

  test('encodeBindingRequest：20 字节、type 0x0001、长度 0、魔数、事务 id 原样', () {
    final txid = Uint8List.fromList(
      List<int>.generate(12, (index) => 0xb0 + index),
    );
    final request = encodeBindingRequest(txid);
    expect(request.length, 20);
    final view = ByteData.sublistView(request);
    expect(view.getUint16(0, Endian.big), 0x0001);
    expect(view.getUint16(2, Endian.big), 0);
    expect(view.getUint32(4, Endian.big), 0x2112a442);
    expect(request.sublist(8, 20), txid);
  });

  test('queryStun：域名服务器要走注入的解析器（socket 层只收 IP 字面量）', () async {
    final clock = FakeP2pClock();
    final network = MemoryUdpNetwork();
    final client = network.bind(host: '192.168.1.5', port: 49003);
    final server = network.bind(host: '198.51.100.9', port: 3478);
    server.onMessage((bytes, host, port) {
      if (bytes.length < 20) return;
      server.sendP2p(
        _stunResponse(
          transactionId: Uint8List.sublistView(bytes, 8, 20),
          ip: '203.0.113.44',
          port: 6100,
        ),
        host,
        port,
      );
    });

    // 名单里写的是**名字**，不解析直接发会命中 `P2P 目标必须是 IP 字面量`
    // （2026-12-08 真机第一发就打在这里，整条 P2P 链在第一步死掉）。
    final asked = <String>[];
    MappedAddress? mapped;
    var done = false;
    unawaited(
      queryStun(
        socket: client,
        servers: const <String>['stun.example.com:3478'],
        timeout: const Duration(milliseconds: 300),
        clock: clock,
        resolve: (host) async {
          asked.add(host);
          return '198.51.100.9';
        },
      ).then((value) {
        mapped = value;
        done = true;
      }),
    );
    await runUntil(() => done, clock);
    expect(asked, ['stun.example.com'], reason: '名字交给解析器，别直接塞给 socket');
    expect(mapped, (ip: '203.0.113.44', port: 6100));
  });

  test('queryStun：解析不出就跳过那个服务器（不抛）', () async {
    final clock = FakeP2pClock();
    final network = MemoryUdpNetwork();
    final client = network.bind(host: '192.168.1.5', port: 49004);
    MappedAddress? mapped = (ip: 'unset', port: 1);
    var done = false;
    unawaited(
      queryStun(
        socket: client,
        servers: const <String>['nope.invalid:3478'],
        timeout: const Duration(milliseconds: 50),
        clock: clock,
        resolve: (host) async => null,
      ).then((value) {
        mapped = value;
        done = true;
      }),
    );
    await runUntil(() => done, clock);
    expect(mapped, isNull);
  });

  test('queryStun：第一个服务器无应答，第二个应答', () async {
    final clock = FakeP2pClock();
    final network = MemoryUdpNetwork();
    final client = network.bind(
      host: '192.168.1.5',
      port: 49001,
      publicHost: '198.51.100.7',
      publicPort: 5000,
    );
    // 203.0.113.1:3478 没有任何 socket 绑定 —— 就是"服务器不通"。
    final server = network.bind(host: '203.0.113.10', port: 3478);
    server.onMessage((bytes, host, port) {
      if (bytes.length < 20) return;
      final transactionId = Uint8List.sublistView(bytes, 8, 20);
      server.sendP2p(
        _stunResponse(
          transactionId: transactionId,
          ip: '198.51.100.7',
          port: 5000,
        ),
        host,
        port,
      );
    });

    MappedAddress? mapped;
    var done = false;
    unawaited(
      queryStun(
        socket: client,
        servers: const <String>['203.0.113.1:3478', '203.0.113.10:3478'],
        timeout: const Duration(milliseconds: 300),
        clock: clock,
      ).then((value) {
        mapped = value;
        done = true;
      }),
    );
    // 第一个服务器：等满超时才换下一个。
    await idle(10);
    expect(done, isFalse);
    clock.advance(const Duration(milliseconds: 300));
    await runUntil(() => done, clock);
    expect(mapped, (ip: '198.51.100.7', port: 5000));
  });

  test('queryStun：全部服务器不通 ⇒ null（不抛）', () async {
    final clock = FakeP2pClock();
    final network = MemoryUdpNetwork();
    final client = network.bind(host: '192.168.1.5', port: 49002);
    MappedAddress? mapped = (ip: 'unset', port: 1);
    var done = false;
    unawaited(
      queryStun(
        socket: client,
        servers: const <String>['203.0.113.1:3478', '不合法'],
        timeout: const Duration(milliseconds: 200),
        clock: clock,
      ).then((value) {
        mapped = value;
        done = true;
      }),
    );
    await idle(10);
    clock.advance(const Duration(milliseconds: 200));
    await runUntil(() => done, clock);
    expect(mapped, isNull);
  });
}
