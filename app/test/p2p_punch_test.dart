/// 同时打洞（`core/p2p/puncher.dart`）的行为测试（规范 §4）。
///
/// 四个要防住的形态：
///
/// 1. **只有内网候选 + 只有外网映射**：两端候选集完全不对称时也要连通（家宽 NAT 的常态）；
/// 2. **对称 NAT 换端口**：对方的 PUNCH 从**候选之外**的地址来，必须学会真实来源并回执；
/// 3. **HMAC 不对的包**：公网 UDP 会被随机扫描打到 —— 不许给它们回声；
/// 4. **失败分类**：没有候选 = `stun_failed`，候选全不可达 = `timeout`（超时不抛给用户，
///    由协调层记原因后静默留在中转）。
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_mobile/core/p2p/p2p_crypto.dart';
import 'package:dsh_mobile/core/p2p/p2p_packet.dart';
import 'package:dsh_mobile/core/p2p/puncher.dart';
import 'package:dsh_mobile/core/p2p/udp_transport.dart';
import 'package:dsh_mobile/platform/udp_socket_memory.dart';
import 'package:flutter_test/flutter_test.dart';

import 'p2p_test_support.dart';

const int _connId = 0x0a0b0c0d;

Uint8List _punchKey() =>
    Uint8List.fromList(List<int>.generate(32, (index) => 0x40 + index));

/// 起一段打洞，把结果/异常收进两个可变槽（测试里用 [runUntil] 等它落定）。
({P2pPunchResult? Function() result, Object? Function() error}) _start(
  Future<P2pPunchResult> future,
) {
  P2pPunchResult? value;
  Object? failure;
  unawaited(
    future.then(
      (result) => value = result,
      onError: (Object error) {
        failure = error;
      },
    ),
  );
  return (result: () => value, error: () => failure);
}

void main() {
  late P2pKeys keys;

  setUpAll(() async {
    keys = await deriveP2pKeys(
      punchKey: _punchKey(),
      connId: connIdToBytes(_connId),
    );
  });

  test('两端同时打洞（候选彼此可达）：都锁定对方的候选地址', () async {
    final clock = FakeP2pClock();
    final network = MemoryUdpNetwork();
    final socketA = network.bind(host: '10.0.0.1', port: 43001);
    final socketB = network.bind(host: '10.0.0.2', port: 43002);
    final a = _start(
      punchP2p(
        socket: socketA,
        connId: _connId,
        kPunch: keys.kPunch,
        candidates: const <P2pCandidate>[
          P2pCandidate(host: '10.0.0.2', port: 43002),
        ],
        clock: clock,
      ),
    );
    final b = _start(
      punchP2p(
        socket: socketB,
        connId: _connId,
        kPunch: keys.kPunch,
        candidates: const <P2pCandidate>[
          P2pCandidate(host: '10.0.0.1', port: 43001),
        ],
        clock: clock,
      ),
    );
    await runUntil(
      () => a.result() != null && b.result() != null,
      clock,
      stop: () => a.error() != null || b.error() != null,
    );
    expect(a.error(), isNull);
    expect(b.error(), isNull);
    expect(a.result()!.host, '10.0.0.2');
    expect(a.result()!.port, 43002);
    expect(b.result()!.host, '10.0.0.1');
    expect(b.result()!.port, 43001);
  });

  test('一端只有内网候选、一端只有公网映射（srflx）：仍能连通', () async {
    final clock = FakeP2pClock();
    final network = MemoryUdpNetwork();
    // 手机在局域网里，只有一个 host 候选（192.168.1.5:44001）。
    final phone = network.bind(
      host: '192.168.1.5',
      port: 44001,
      publicHost: '198.51.100.7',
      publicPort: 5000,
    );
    // 电脑只有 srflx 候选（203.0.113.9:6000），本地实际绑在 10.0.0.2:44002。
    final pc = network.bind(
      host: '10.0.0.2',
      port: 44002,
      publicHost: '203.0.113.9',
      publicPort: 6000,
    );
    final phonePunch = _start(
      punchP2p(
        socket: phone,
        connId: _connId,
        kPunch: keys.kPunch,
        candidates: const <P2pCandidate>[
          P2pCandidate(
            host: '203.0.113.9',
            port: 6000,
            kind: p2pCandidateSrflx,
          ),
        ],
        clock: clock,
      ),
    );
    final pcPunch = _start(
      punchP2p(
        socket: pc,
        connId: _connId,
        kPunch: keys.kPunch,
        // 电脑只知道手机的 host 候选；它真正看到的来源会是手机的公网映射。
        candidates: const <P2pCandidate>[
          P2pCandidate(host: '192.168.1.5', port: 44001),
        ],
        clock: clock,
      ),
    );
    await runUntil(
      () => phonePunch.result() != null && pcPunch.result() != null,
      clock,
      stop: () => phonePunch.error() != null || pcPunch.error() != null,
    );
    expect(phonePunch.error(), isNull);
    expect(pcPunch.error(), isNull);
    expect(phonePunch.result()!.label, '203.0.113.9:6000');
    expect(
      pcPunch.result()!.label,
      '198.51.100.7:5000',
      reason: '电脑锁定的必须是手机的公网映射（实际来源），不是候选表里的内网地址',
    );
  });

  test('对称 NAT 换端口：PUNCH 从非候选端口来，仍然学会并连通', () async {
    final clock = FakeP2pClock();
    final network = MemoryUdpNetwork();
    // 手机的公网端口被 NAT 换掉了（7100），而电脑知道的是旧映射 7000。
    final phone = network.bind(
      host: '192.168.1.9',
      port: 45001,
      publicHost: '198.51.100.9',
      publicPort: 7100,
    );
    final pc = network.bind(host: '203.0.113.9', port: 45002);
    // 手机侧用完整传输：打洞成功之后，它仍会应答合法 PUNCH（`udp_transport.dart` 的
    // 入站过滤器）。没有这一条，先收工的一端会让晚一步的那一端永远等不到 ACK ——
    // 那正是对称 NAT 下"一边切了 UDP、一边还在中转"的经典半通。
    final phoneTransport = UdpTransport(
      socket: phone,
      connId: _connId,
      punchKey: _punchKey(),
      role: P2pRole.initiator,
      candidates: const <P2pCandidate>[
        P2pCandidate(host: '203.0.113.9', port: 45002),
      ],
      clock: clock,
    );
    var phoneConnected = false;
    final connection = phoneTransport.connect();
    unawaited(
      connection.then((_) {
        phoneConnected = true;
      }),
    );
    final pcPunch = _start(
      punchP2p(
        socket: pc,
        connId: _connId,
        kPunch: keys.kPunch,
        // 这个地址没有任何人绑定：电脑往它发 PUNCH 全是丢包，只能靠"学到的来源"。
        candidates: const <P2pCandidate>[
          P2pCandidate(
            host: '203.0.113.50',
            port: 7000,
            kind: p2pCandidateSrflx,
          ),
        ],
        clock: clock,
      ),
    );
    await runUntil(
      () => phoneConnected && pcPunch.result() != null,
      clock,
      stop: () => pcPunch.error() != null,
    );
    expect(phoneConnected, isTrue, reason: '手机侧先打通');
    expect(pcPunch.error(), isNull, reason: '学到真实来源后，电脑侧也要打通');
    expect(
      pcPunch.result()!.label,
      '198.51.100.9:7100',
      reason: '锁定的地址是"第一次收到对方认证包的来源"，不是候选里的旧映射',
    );
    await phoneTransport.close();
  });

  test('HMAC 不对的 PUNCH：不回声、不学习，超时判失败', () async {
    final clock = FakeP2pClock();
    final network = MemoryUdpNetwork();
    final victim = network.bind(host: '10.0.0.1', port: 46001);
    final attacker = network.bind(host: '10.0.0.3', port: 46003);
    final echoed = <Uint8List>[];
    attacker.onMessage((bytes, host, port) => echoed.add(bytes));

    final punch = _start(
      punchP2p(
        socket: victim,
        connId: _connId,
        kPunch: keys.kPunch,
        candidates: const <P2pCandidate>[
          P2pCandidate(host: '10.0.0.2', port: 46002),
        ],
        clock: clock,
      ),
    );
    await idle(20);
    // 用**另一把** kPunch 造一个看起来合法的 PUNCH（同 connId、同 challenge 结构）。
    final forged = await encodeP2pPunch(
      flags: P2pFlags.punch,
      connId: _connId,
      pktSeq: 0,
      challenge: Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6, 7, 8]),
      tsMs: clock.nowMs(),
      kPunch: keys.kB2A,
    );
    attacker.sendP2p(forged, '10.0.0.1', 46001);
    await idle(20);
    expect(echoed, isEmpty, reason: 'HMAC 不过的包必须静默丢弃：不回 PUNCH_ACK、也不把它当发送目标');

    await runUntil(
      () => punch.result() != null || punch.error() != null,
      clock,
      progress: () => clock.nowMs(),
    );
    expect(punch.result(), isNull);
    expect(punch.error(), isA<P2pPunchException>());
    expect(
      (punch.error()! as P2pPunchException).reason,
      P2pPunchFailure.timeout,
    );
  });

  test('没有候选 ⇒ stun_failed（不是空转 3 秒）', () async {
    final network = MemoryUdpNetwork();
    final socket = network.bind(host: '10.0.0.1', port: 47001);
    await expectLater(
      punchP2p(
        socket: socket,
        connId: _connId,
        kPunch: keys.kPunch,
        candidates: const <P2pCandidate>[],
        clock: FakeP2pClock(),
      ),
      throwsA(
        isA<P2pPunchException>().having(
          (error) => error.reason,
          'reason',
          P2pPunchFailure.stunFailed,
        ),
      ),
    );
  });

  test('候选全不可达 ⇒ timeout（3 秒预算用完）', () async {
    final clock = FakeP2pClock();
    final network = MemoryUdpNetwork();
    final socket = network.bind(host: '10.0.0.1', port: 48001);
    final punch = _start(
      punchP2p(
        socket: socket,
        connId: _connId,
        kPunch: keys.kPunch,
        candidates: const <P2pCandidate>[
          P2pCandidate(host: '203.0.113.77', port: 9999),
        ],
        clock: clock,
      ),
    );
    await runUntil(
      () => punch.error() != null,
      clock,
      progress: () => clock.nowMs(),
    );
    final error = punch.error();
    expect(error, isA<P2pPunchException>());
    expect((error! as P2pPunchException).reason, P2pPunchFailure.timeout);
    expect(
      clock.nowMs() - 1000000,
      greaterThanOrEqualTo(punchBudgetMs),
      reason: '预算用完才判超时',
    );
  });
}
