/// 可靠 UDP（`core/p2p/udp_arq.dart`）的行为测试：两块内存 socket 互联。
///
/// 覆盖规范 §5 的每一条机制：正常收发、丢包（10% / 30%）、乱序、重复、
/// 8 MiB 大行分片重组、背压、半开（60s 无 PONG）、FIN 收尾、非法/篡改包静默丢弃；
/// 末尾再用 [UdpTransport] 跑一遍"打洞 → 整行（带分隔符）→ 关"的端到端。
///
/// **没有一处 sleep 真时钟**：时间全在 [FakeP2pClock] 上推进。
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_mobile/core/p2p/p2p_crypto.dart';
import 'package:dsh_mobile/core/p2p/p2p_packet.dart';
import 'package:dsh_mobile/core/p2p/puncher.dart';
import 'package:dsh_mobile/core/p2p/udp_arq.dart';
import 'package:dsh_mobile/core/p2p/udp_transport.dart';
import 'package:dsh_mobile/core/transport.dart';
import 'package:dsh_mobile/platform/udp_socket_memory.dart';
import 'package:flutter_test/flutter_test.dart';

import 'p2p_test_support.dart';

const int _connId = 0x1a2b3c4d;
const String _hostA = '10.0.0.1';
const String _hostB = '10.0.0.2';
const int _portA = 41001;
const int _portB = 41002;

class _Harness {
  _Harness({
    required this.clock,
    required this.network,
    required this.socketA,
    required this.socketB,
    required this.arqA,
    required this.arqB,
    required this.receivedByA,
    required this.receivedByB,
    required this.closedA,
    required this.closedB,
  });

  final FakeP2pClock clock;
  final MemoryUdpNetwork network;
  final MemoryUdpSocket socketA;
  final MemoryUdpSocket socketB;
  final UdpArq arqA;
  final UdpArq arqB;

  /// A 收到的行（B 发）。
  final List<String> receivedByA;

  /// B 收到的行（A 发）。
  final List<String> receivedByB;
  final List<String?> closedA;
  final List<String?> closedB;
}

Future<_Harness> _harness({
  int seed = 0,
  double dropRate = 0,
  double reorderRate = 0,
  double duplicateRate = 0,
  int? onlyFromLocalPort,
  bool Function(Uint8List bytes)? dropPacket,
}) async {
  final clock = FakeP2pClock();
  final network = MemoryUdpNetwork(
    seed: seed,
    dropRate: dropRate,
    reorderRate: reorderRate,
    duplicateRate: duplicateRate,
    onlyFromLocalPort: onlyFromLocalPort,
    dropPacket: dropPacket,
  );
  final socketA = network.bind(host: _hostA, port: _portA);
  final socketB = network.bind(host: _hostB, port: _portB);
  final keys = await deriveP2pKeys(
    punchKey: Uint8List.fromList(List<int>.generate(32, (index) => index)),
    connId: connIdToBytes(_connId),
  );
  final receivedByA = <String>[];
  final receivedByB = <String>[];
  final closedA = <String?>[];
  final closedB = <String?>[];
  final arqA = UdpArq(
    socket: socketA,
    connId: _connId,
    sendKey: keys.kA2B,
    recvKey: keys.kB2A,
    peerHost: _hostB,
    peerPort: _portB,
    clock: clock,
    onLine: receivedByA.add,
    onClosed: closedA.add,
  );
  final arqB = UdpArq(
    socket: socketB,
    connId: _connId,
    sendKey: keys.kB2A,
    recvKey: keys.kA2B,
    peerHost: _hostA,
    peerPort: _portA,
    clock: clock,
    onLine: receivedByB.add,
    onClosed: closedB.add,
  );
  return _Harness(
    clock: clock,
    network: network,
    socketA: socketA,
    socketB: socketB,
    arqA: arqA,
    arqB: arqB,
    receivedByA: receivedByA,
    receivedByB: receivedByB,
    closedA: closedA,
    closedB: closedB,
  );
}

void main() {
  test('正常收发：整行按序到达、双向、行尾换行由编解码层管', () async {
    final h = await _harness();
    expect(h.arqA.send('hello'), isTrue);
    expect(h.arqA.send('world'), isTrue);
    await runUntil(
      () => h.receivedByB.length == 2,
      h.clock,
      progress: () => h.receivedByB.length,
    );
    expect(h.receivedByB, ['hello', 'world']);
    expect(h.receivedByA, isEmpty);

    await runUntil(
      () => h.arqA.inFlightFragments == 0,
      h.clock,
      progress: () => h.arqA.inFlightFragments,
    );
    expect(h.arqA.inFlightFragments, 0, reason: '全部确认后才算发完');

    expect(h.arqB.send('{"t":"back"}\n'), isTrue);
    await runUntil(
      () => h.receivedByA.length == 1,
      h.clock,
      progress: () => h.receivedByA.length,
    );
    expect(h.receivedByA, [
      '{"t":"back"}',
    ], reason: r'ARQ 交出的是不含 \n 的整行（分隔符归 frame.dart）');
  });

  for (final rate in <double>[0.1, 0.3]) {
    test('${(rate * 100).round()}% 丢包：20 行全部按序到达', () async {
      final h = await _harness(seed: 7, dropRate: rate);
      final sent = <String>[
        for (var index = 0; index < 20; index += 1) 'line-$index',
      ];
      for (final line in sent) {
        expect(h.arqA.send(line), isTrue);
      }
      await runUntil(
        () => h.receivedByB.length == sent.length,
        h.clock,
        progress: () => h.receivedByB.length,
      );
      expect(h.receivedByB, sent);
    });
  }

  test('乱序：相邻包交换到达顺序，交付仍然按流序号', () async {
    final h = await _harness(seed: 3, reorderRate: 1);
    final sent = <String>[
      for (var index = 0; index < 10; index += 1) 'reordered-$index',
    ];
    for (final line in sent) {
      expect(h.arqA.send(line), isTrue);
    }
    await runUntil(
      () => h.receivedByB.length == sent.length,
      h.clock,
      progress: () => h.receivedByB.length,
    );
    expect(h.receivedByB, sent);
  });

  test('重复：每个包投递两次，行只交付一次', () async {
    final h = await _harness(seed: 5, duplicateRate: 1);
    final sent = <String>[
      for (var index = 0; index < 10; index += 1) 'dup-$index',
    ];
    for (final line in sent) {
      expect(h.arqA.send(line), isTrue);
    }
    await runUntil(
      () => h.receivedByB.length >= sent.length,
      h.clock,
      progress: () => h.receivedByB.length,
    );
    // 再泵几轮，确认没有迟到的重复被交付。
    await idle(40);
    h.clock.advance(const Duration(milliseconds: 200));
    await idle(40);
    expect(h.receivedByB, sent, reason: '重复包必须按 streamSeq 去重');
    expect(
      h.arqB.droppedPackets,
      greaterThan(0),
      reason: 'B 收到的重复包被丢弃时要留声（诊断用）',
    );
  });

  test('8 MiB 大行：按 1140 字节切片，对端重组回同一行', () async {
    final h = await _harness();
    final chunk = List<String>.filled(1024, 'x').join();
    final buffer = StringBuffer();
    for (var index = 0; index < 8192; index += 1) {
      buffer.write(chunk);
    }
    final big = buffer.toString();
    expect(big.length, 8 * 1024 * 1024);

    expect(h.arqA.send(big), isTrue);
    await runUntil(
      () => h.receivedByB.length == 1,
      h.clock,
      // 进展 = 还没发出去的分片数：它随确认单调下降，是这条长传输唯一稳的指标。
      progress: () => h.arqA.queuedFragments,
      maxSteps: 400000,
    );
    expect(h.receivedByB.single.length, big.length);
    expect(h.receivedByB.single, big);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('背压：窗口满时 send 返回 false，确认回来后恢复', () async {
    // 只允许 A 的包通过：B 的确认全丢 —— 于是 A 的窗口一定会被灌满。
    final h = await _harness(onlyFromLocalPort: _portA);
    for (var index = 0; index < recvWindow; index += 1) {
      expect(h.arqA.send('fill-$index'), isTrue);
    }
    await runUntil(
      () => h.arqA.inFlightFragments >= recvWindow,
      h.clock,
      progress: () => h.arqA.inFlightFragments,
    );
    expect(h.arqA.inFlightFragments, recvWindow);
    expect(h.arqA.send('overflow'), isFalse, reason: '窗口满 = 背压：上层排队，不许静默丢');
    expect(h.arqA.queuedFragments, 0, reason: '被拒绝的那一行不该进队列');

    // 恢复双向：A 的重传会被 B 确认，窗口重新打开。
    h.network.onlyFromLocalPort = null;
    await runUntil(
      () => h.arqA.inFlightFragments == 0,
      h.clock,
      progress: () => h.arqA.inFlightFragments,
    );
    expect(h.arqA.send('overflow'), isTrue);
    await runUntil(
      () => h.receivedByB.length == recvWindow + 1,
      h.clock,
      progress: () => h.receivedByB.length,
    );
    expect(h.receivedByB.last, 'overflow');
    expect(h.receivedByB.take(recvWindow), everyElement(startsWith('fill-')));
  });

  test('半开：连续 3 次 PING 没有 PONG（60s）判断开', () async {
    // B → A 全丢：A 的 PING 能到 B，B 的 PONG 回不来。
    final h = await _harness(onlyFromLocalPort: _portA);
    await idle(20);
    h.clock.advance(const Duration(seconds: 20));
    await idle(20);
    h.clock.advance(const Duration(seconds: 20));
    await idle(20);
    expect(h.arqA.isClosed, isFalse, reason: '40s 时还不到 3 次');
    h.clock.advance(const Duration(seconds: 20));
    await idle(20);
    expect(h.arqA.isClosed, isTrue, reason: '60s：3 次 PING 都没有 PONG');
    expect(h.arqA.closeReason, contains('PING'));
    expect(h.closedA, hasLength(1), reason: '断开只通知一次');
    expect(h.arqA.send('after-half-open'), isFalse);
  });

  test('FIN：一端关，对端回 FIN 并一起关；两边的 send 都变 false', () async {
    final h = await _harness();
    expect(h.arqA.send('bye'), isTrue);
    await runUntil(
      () => h.receivedByB.length == 1,
      h.clock,
      progress: () => h.receivedByB.length,
    );
    await h.arqA.close();
    await idle(40);
    expect(h.arqA.isClosed, isTrue);
    expect(h.arqB.isClosed, isTrue, reason: 'FIN ⇒ 对端回 FIN 并关');
    expect(h.closedA, hasLength(1));
    expect(h.closedB, hasLength(1));
    expect(h.arqB.send('late'), isFalse);
  });

  test('非法/篡改包：静默丢弃、不回声、不断连', () async {
    var capturedFirst = true;
    Uint8List? captured;
    final h = await _harness(
      dropPacket: (bytes) {
        if (capturedFirst) {
          capturedFirst = false;
          captured = Uint8List.fromList(bytes);
        }
        return false;
      },
    );
    // 1) 纯垃圾：连魔数都不对。
    h.socketB.sendP2p(
      Uint8List.fromList(List<int>.filled(60, 0x7)),
      _hostA,
      _portA,
    );
    await idle(20);
    expect(h.receivedByA, isEmpty);
    expect(h.arqA.droppedPackets, greaterThanOrEqualTo(1));
    expect(h.arqA.isClosed, isFalse, reason: '垃圾包不许把连接弄断');

    // 2) 真包改一个字节：AEAD 认证必须挡住。
    expect(h.arqA.send('secret'), isTrue);
    await idle(40);
    final capturedBytes = captured;
    expect(capturedBytes, isNotNull, reason: '要让测试拿到一个真实报文');
    final tampered = Uint8List.fromList(capturedBytes!);
    tampered[tampered.length - 1] ^= 0xff;
    final before = h.arqA.droppedPackets;
    h.socketB.sendP2p(tampered, _hostA, _portA);
    await idle(40);
    expect(h.arqA.droppedPackets, greaterThan(before));
    expect(h.arqA.isClosed, isFalse);
    expect(
      h.receivedByA,
      isNot(contains('secret')),
      reason: '篡改过的包绝不能当成业务行交上去',
    );
  });

  test('UdpTransport：打洞 → 收到带分隔符的整行 → close 收尾', () async {
    final clock = FakeP2pClock();
    final network = MemoryUdpNetwork();
    final socketA = network.bind(host: _hostA, port: 42001);
    final socketB = network.bind(host: _hostB, port: 42002);
    final punchKey = Uint8List.fromList(
      List<int>.generate(32, (index) => index),
    );
    const connId = 0x0a0b0c0d;
    final transportA = UdpTransport(
      socket: socketA,
      connId: connId,
      punchKey: punchKey,
      role: P2pRole.initiator,
      candidates: const <P2pCandidate>[P2pCandidate(host: _hostB, port: 42002)],
      clock: clock,
    );
    final transportB = UdpTransport(
      socket: socketB,
      connId: connId,
      punchKey: punchKey,
      role: P2pRole.responder,
      candidates: const <P2pCandidate>[P2pCandidate(host: _hostA, port: 42001)],
      clock: clock,
    );
    var connectedA = false;
    var connectedB = false;
    final streamA = transportA.connect();
    final streamB = transportB.connect();
    unawaited(
      streamA.then((_) {
        connectedA = true;
      }),
    );
    unawaited(
      streamB.then((_) {
        connectedB = true;
      }),
    );
    await runUntil(() => connectedA && connectedB, clock);
    final incomingB = <TransportEvent>[];
    final subscription = (await streamB).listen(incomingB.add);
    expect(
      transportA.send('{"t":"ping","id":"x"}\n'),
      isTrue,
      reason: '打洞成功后 send 走 ARQ 背压',
    );
    await runUntil(
      () => incomingB.whereType<TransportMessage>().isNotEmpty,
      clock,
      progress: () => incomingB.length,
    );
    expect(
      (incomingB.whereType<TransportMessage>().first).chunk,
      '{"t":"ping","id":"x"}\n',
      reason: '传输层交出的是带分隔符的原始片（拼行仍归 LineSplitter）',
    );
    await transportA.close();
    await idle(40);
    await transportB.close();
    await subscription.cancel();
  });

  test('连上之后仍应答合法 PUNCH（晚一步的一侧才收得到 ACK）', () async {
    final clock = FakeP2pClock();
    final network = MemoryUdpNetwork();
    final socketA = network.bind(host: _hostA, port: 42201);
    final socketB = network.bind(host: _hostB, port: 42202);
    final latecomer = network.bind(host: '10.0.0.3', port: 42203);
    final punchKey = Uint8List.fromList(
      List<int>.generate(32, (index) => index),
    );
    final keys = await deriveP2pKeys(
      punchKey: punchKey,
      connId: connIdToBytes(_connId),
    );
    final transportA = UdpTransport(
      socket: socketA,
      connId: _connId,
      punchKey: punchKey,
      role: P2pRole.initiator,
      candidates: const <P2pCandidate>[P2pCandidate(host: _hostB, port: 42202)],
      clock: clock,
    );
    final transportB = UdpTransport(
      socket: socketB,
      connId: _connId,
      punchKey: punchKey,
      role: P2pRole.responder,
      candidates: const <P2pCandidate>[P2pCandidate(host: _hostA, port: 42201)],
      clock: clock,
    );
    var connected = 0;
    unawaited(
      transportA.connect().then((_) {
        connected += 1;
      }),
    );
    unawaited(
      transportB.connect().then((_) {
        connected += 1;
      }),
    );
    await runUntil(() => connected == 2, clock);

    final acked = <Uint8List>[];
    latecomer.onMessage((bytes, host, port) => acked.add(bytes));
    final challenge = Uint8List.fromList(<int>[9, 8, 7, 6, 5, 4, 3, 2]);
    latecomer.sendP2p(
      await encodeP2pPunch(
        flags: P2pFlags.punch,
        connId: _connId,
        pktSeq: 0,
        challenge: challenge,
        tsMs: clock.nowMs(),
        kPunch: keys.kPunch,
      ),
      _hostA,
      42201,
    );
    await runUntil(() => acked.isNotEmpty, clock);
    final verified = await verifyP2pPunch(
      bytes: acked.single,
      kPunch: keys.kPunch,
    );
    expect(verified, isNotNull);
    expect(verified!.flags, P2pFlags.punchAck);
    expect(verified.challenge, challenge, reason: '回显对方的 challenge');
    await transportA.close();
    await transportB.close();
  });
}
