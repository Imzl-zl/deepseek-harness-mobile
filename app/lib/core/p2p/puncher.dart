/// 打洞器：两端**同时**向对方的每个候选发 PUNCH，直到双向确认（规范 §4）。
///
/// 为什么必须"同时发"：IPv6 有状态防火墙与多数家宽 NAT 都只放行**先出后进**的包。
/// 如果一端等另一端的包先到，两边的防火墙都不会为对方开孔 —— 这是"两边都自觉没通"
/// 的经典死锁。所以进来的合法 PUNCH 也会让本端立刻回 PUNCH_ACK 并学会真实来源地址。
///
/// 学到真实来源只在对端 PUNCH **已被 NAT / 防火墙放进来**时有帮助：
/// 候选只是"往哪打"，真正锁定的地址是"第一次收到对方认证包的来源"。
/// 这不能穿透所有对称 / 端点相关映射与过滤规则；拦在第一包的 NAT 不会因为
/// 我们能学习来源地址就被绕过，失败只能留在中转。
///
/// 失败**不是连接失败**：用户看到的是继续留在中转，所以失败用
/// [P2pPunchFailure] 记原因，而不是把异常抛给界面。
///
/// 本文件是**纯 Dart**：socket 只认 [UdpSocketPort]，时间只认 [P2pClock]。
library;

import 'dart:async';
import 'dart:typed_data';

import '../frame.dart' show randomBytes;
import 'p2p_clock.dart';
import 'p2p_crypto.dart';
import 'p2p_packet.dart';
import 'udp_socket_port.dart';

/// 打洞总预算（规范 §1/§4.2：15 轮 × 200ms = 3s）。
const int punchBudgetMs = 3000;

/// 每轮间隔。
const int punchIntervalMs = 200;

/// 候选种类：本机枚举（局域网 IPv4 / IPv6 GUA）。
const String p2pCandidateHost = 'host';

/// 候选种类：STUN 拿到的公网 IPv4 映射。
const String p2pCandidateSrflx = 'srflx';

/// 一个候选地址（规范 §4.1）。
///
/// `family` 是 `4` / `6`；`kind` 取 [p2pCandidateHost] / [p2pCandidateSrflx]。
/// 不收 `prflx`：对端反射地址在收到 PUNCH 时直接学，不需要协商。
class P2pCandidate {
  const P2pCandidate({
    required this.host,
    required this.port,
    this.family = 4,
    this.kind = p2pCandidateHost,
  });

  final String host;
  final int port;
  final int family;
  final String kind;

  /// `host:port`（去重键与日志都用它）。
  String get label => '$host:$port';
}

/// 本端打洞器能观察到的失败原因。
///
/// 打洞器自己能判定的只有两档：[stunFailed]（根本没有可打的候选）与
/// [timeout]（预算用尽）。打洞器不能仅凭收包超时诊断为"UDP 被挡"或"对称 NAT"：
/// 丢包、防火墙与端点相关 NAT 在这一层都可能表现成没有 ACK。其它拒绝码只接受
/// 协商层显式返回的事实，不在这里推断。
enum P2pPunchFailure {
  /// 预算用尽（对方没回、或回来的包没通过认证）。
  timeout('timeout'),

  /// STUN 没拿到映射，且没有可用的本地候选。
  stunFailed('stun_failed'),

  /// 打洞器内部步骤失败；不是超时，也不对网络原因作归因。
  internalFailure('failed');

  const P2pPunchFailure(this.wire);

  /// 线上/日志里的写法；未知或内部失败由上层按保守文案显示。
  final String wire;
}

/// 打洞失败。
class P2pPunchException implements Exception {
  const P2pPunchException(this.reason, this.message);

  final P2pPunchFailure reason;
  final String message;

  @override
  String toString() => 'P2pPunchException(${reason.wire}): $message';
}

/// 打洞成功：锁定的对端地址。
class P2pPunchResult {
  const P2pPunchResult({
    required this.host,
    required this.port,
    required this.rttMs,
  });

  /// 锁定的对端地址：**第一个让我们收到对方认证包的来源**（可能是候选之外的地址）。
  final String host;
  final int port;

  /// 从第一轮发包到确认连通的时间。
  final int rttMs;

  String get label => '$host:$port';
}

/// 打到通为止；超过预算抛 [P2pPunchException]。
///
/// 每 [interval] 向所有候选（加上已学到的地址）各发一个 PUNCH，收到 PUNCH_ACK
/// 且 challenge 是自己发出去的那个就算成功。没有"哪个候选更优"的打分 ——
/// 第一个通的地址就是最好的地址（RTT 已经把它选出来了）。
Future<P2pPunchResult> punchP2p({
  required UdpSocketPort socket,
  required int connId,
  required Uint8List kPunch,
  required List<P2pCandidate> candidates,
  required P2pClock clock,
  Duration interval = const Duration(milliseconds: punchIntervalMs),
  Duration budget = const Duration(milliseconds: punchBudgetMs),
  Uint8List? challenge,
}) {
  return _PunchSession(
    socket: socket,
    connId: connId,
    kPunch: kPunch,
    candidates: candidates,
    clock: clock,
    interval: interval,
    budget: budget,
    challenge: challenge,
  ).run();
}

class _PunchSession {
  _PunchSession({
    required this.socket,
    required this.connId,
    required this.kPunch,
    required this.candidates,
    required this.clock,
    required this.interval,
    required this.budget,
    required Uint8List? challenge,
  }) : challenge = challenge ?? randomBytes(challengeBytes);

  final UdpSocketPort socket;
  final int connId;
  final Uint8List kPunch;
  final List<P2pCandidate> candidates;
  final P2pClock clock;
  final Duration interval;
  final Duration budget;
  final Uint8List challenge;

  final Completer<P2pPunchResult> _done = Completer<P2pPunchResult>();
  final List<P2pCandidate> _learned = <P2pCandidate>[];
  Future<void> _chain = Future<void>.value();
  P2pTimer? _tick;
  int _pktSeq = 0;
  int _startedAtMs = 0;

  Future<P2pPunchResult> run() async {
    if (candidates.isEmpty) {
      throw const P2pPunchException(
        P2pPunchFailure.stunFailed,
        '没有候选地址：STUN 没拿到映射，本机也没有可枚举的地址',
      );
    }
    _startedAtMs = clock.nowMs();
    socket.onMessage(_onDatagram);
    unawaited(_enqueue(_round));
    try {
      return await _done.future;
    } finally {
      _tick?.cancel();
      socket.onMessage(null);
    }
  }

  void _onDatagram(Uint8List bytes, String host, int port) {
    if (_done.isCompleted) return;
    unawaited(_enqueue(() => _handle(bytes, host, port)));
  }

  Future<void> _handle(Uint8List bytes, String host, int port) async {
    final verified = await verifyP2pPunch(bytes: bytes, kPunch: kPunch);
    // HMAC 不对就当没收到：公网 UDP 会被随机扫描打到，不做回声。
    if (verified == null) return;
    if (verified.connId != connId) return;
    if (verified.flags == P2pFlags.punch) {
      final learned = P2pCandidate(host: host, port: port);
      if (!_learned.any((candidate) => candidate.label == learned.label)) {
        _learned.add(learned);
      }
      await _send(host, port, P2pFlags.punchAck, verified.challenge);
      return;
    }
    if (verified.flags == P2pFlags.punchAck &&
        constantTimeEquals(verified.challenge, challenge)) {
      _succeed(host, port);
    }
  }

  Future<void> _round() async {
    if (_done.isCompleted) return;
    final elapsedMs = clock.nowMs() - _startedAtMs;
    if (elapsedMs >= budget.inMilliseconds) {
      _fail(
        P2pPunchException(
          P2pPunchFailure.timeout,
          '打洞超时（${elapsedMs}ms / 预算 ${budget.inMilliseconds}ms）：'
          '对方候选 ${candidates.length} 个，'
          '${_learned.isEmpty ? '一个对方的认证包都没收到' : '已收到对方的包（${_learned.first.label}），但没有收到 PUNCH_ACK'}',
        ),
      );
      return;
    }
    for (final target in _targets()) {
      await _send(target.host, target.port, P2pFlags.punch, challenge);
    }
    if (_done.isCompleted) return;
    _tick = clock.schedule(interval, () => unawaited(_enqueue(_round)));
  }

  /// 候选 + 学到的地址（去重，保持"候选在前、学到的在后"）。
  List<P2pCandidate> _targets() {
    final seen = <String>{};
    final list = <P2pCandidate>[];
    for (final candidate in <P2pCandidate>[...candidates, ..._learned]) {
      if (seen.add(candidate.label)) list.add(candidate);
    }
    return list;
  }

  Future<void> _send(
    String host,
    int port,
    int flags,
    Uint8List challengeBytes,
  ) async {
    final packet = await encodeP2pPunch(
      flags: flags,
      connId: connId,
      pktSeq: _pktSeq,
      challenge: challengeBytes,
      tsMs: clock.nowMs(),
      kPunch: kPunch,
    );
    _pktSeq += 1;
    socket.sendP2p(packet, host, port);
  }

  void _succeed(String host, int port) {
    if (_done.isCompleted) return;
    _done.complete(
      P2pPunchResult(
        host: host,
        port: port,
        rttMs: clock.nowMs() - _startedAtMs,
      ),
    );
  }

  void _fail(P2pPunchException error) {
    if (_done.isCompleted) return;
    _tick?.cancel();
    _done.completeError(error);
  }

  /// 串行化所有"要 await 的"步骤（HMAC 是异步的）：并发处理会让两条 PUNCH_ACK
  /// 争同一个 [`_done`]，而其中一条会以为"已经成功了"。
  Future<void> _enqueue(Future<void> Function() task) {
    final next = _chain.then((_) => task()).catchError((
      Object error,
      StackTrace stack,
    ) {
      _fail(
        error is P2pPunchException
            ? error
            : P2pPunchException(
                P2pPunchFailure.internalFailure,
                '打洞内部错误：$error',
              ),
      );
    });
    _chain = next;
    return next;
  }
}
