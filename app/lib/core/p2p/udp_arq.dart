/// 可靠 UDP（ARQ）：把"会丢、会乱序、会重复"的数据报变成**有序的整行**。
///
/// 规范在 `docs/subsystems/p2p-direct.md` §5。它的存在理由只有一个：
/// 业务层要的是"行"，而 UDP 什么保证都没有。
///
/// ## 机制表（每条都对应下面的一段代码）
///
/// | 机制 | 规则 |
/// |---|---|
/// | 累计确认 | 收到 `n` 且 `n == nextExpected` ⇒ 前进，直到遇到空洞 |
/// | 选择确认 | `sackMask` 报"空洞之后已经收到的那些"（32 位） |
/// | 重传 | RTO 初始 200ms，按 srtt 平滑，指数退避上限 3s |
/// | 快速重传 | 同一片连续 3 次重复 `ackSeq` ⇒ 立刻重发（不等 RTO） |
/// | 背压 | 接收窗口满时 `send()` 返回 `false`，上层排队（**不静默丢**） |
/// | 接收窗口 | 256 片（约 285 KB 在途） |
/// | 保活 | 每 20s 一个 PING，连续 3 次无 PONG（60s）判断开 |
/// | 关闭 | `FIN` ⇒ 回 `FIN` 并关；任一方向收到 `FIN` 即不再发业务帧 |
///
/// ## 两件容易被写错的事
///
/// 1. **分片是"行"的分片，不是"包"的分片**：重组完成才把整行交给上层，
///    行里不带 `\n`（分隔符仍归 `frame.dart` 的 `LineSplitter`）。
/// 2. **时间可注入**：[P2pClock] 让单测精确构造丢包、乱序、重复与半开，
///    不必 `sleep`。所有定时器都从它来，没有第二处 `Timer`。
///
/// 本文件是**纯 Dart**：socket 只认 [UdpSocketPort]。
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'p2p_clock.dart';
import 'p2p_crypto.dart';
import 'p2p_packet.dart';
import 'udp_socket_port.dart';

/// 一个分片（收/发共用；发送侧多带四个与重传有关的字段）。
class _Fragment {
  _Fragment({
    required this.streamSeq,
    required this.fragFlag,
    required this.payload,
  });

  final int streamSeq;
  final int fragFlag;
  final Uint8List payload;

  /// 已发次数（0 = 还没发过）。
  int attempts = 0;

  /// 本片当前的重传超时。
  int rtoMs = 200;

  /// 第一次发出的时刻（只用于 RTT 采样）。
  int firstSentAtMs = 0;

  /// 最近一次发出的时刻。
  int lastSentAtMs = 0;

  /// 下一次该重传的时刻。
  int nextSendAtMs = 0;
}

/// 可靠 UDP 会话。
///
/// 一行一个 [/send]，一个 ARQ 一条 socket 一个 `connId`（规范 §8：不做多路复用）。
class UdpArq {
  UdpArq({
    required UdpSocketPort socket,
    required int connId,
    required Uint8List sendKey,
    required Uint8List recvKey,
    required String peerHost,
    required int peerPort,
    required P2pClock clock,
    required void Function(String line) onLine,
    required void Function(String? reason) onClosed,
    this.window = recvWindow,
    this.pingInterval = const Duration(seconds: 20),
  }) : _socket = socket,
       _connId = connId,
       _sendKey = sendKey,
       _recvKey = recvKey,
       _peerHost = peerHost,
       _peerPort = peerPort,
       _clock = clock,
       _onLine = onLine,
       _onClosed = onClosed {
    _peerWindow = window;
    _socket.onMessage(handleDatagram);
    // 立刻发一个 PING：它同时是"这条通道真的活着"的第一个证据，
    // 也让"连续 3 次无 PONG = 60s"这条判据从连接建立那一刻就开始计时。
    unawaited(_enqueueTask(_startKeepalive));
  }

  /// 接收窗口（片）。
  final int window;

  /// 保活间隔。
  final Duration pingInterval;

  final UdpSocketPort _socket;
  final int _connId;
  final Uint8List _sendKey;
  final Uint8List _recvKey;
  final String _peerHost;
  final int _peerPort;
  final P2pClock _clock;
  final void Function(String line) _onLine;
  final void Function(String? reason) _onClosed;

  final Queue<_Fragment> _sendQueue = Queue<_Fragment>();

  /// 已发未确认（按 streamSeq 升序，重传从最早的一片开始）。
  final Map<int, _Fragment> _unacked = <int, _Fragment>{};

  /// 窗口内但还没轮到的分片（乱序缓存）。
  final Map<int, _Fragment> _pending = <int, _Fragment>{};

  Future<void> _chain = Future<void>.value();
  P2pTimer? _retransmitTimer;
  P2pTimer? _pingTimer;
  BytesBuilder? _reassembly;

  int _pktSeq = 0;
  int _nextSeq = 0;
  int _recvNext = 0;
  int _peerWindow = recvWindow;
  int _lastAckSeq = 0;
  int _dupAckCount = 0;
  int _pingsOutstanding = 0;
  int _dropped = 0;
  double? _srttMs;
  double _rttvarMs = 0;
  int _rtoMs = 200;
  bool _closed = false;
  bool _closedNotified = false;
  String? _closeReason;

  /// 静默丢掉的包数（认证失败 / 重复 / 窗口外 / 重组链断裂）。**只用于诊断**。
  int get droppedPackets => _dropped;

  /// 是否已关闭。
  bool get isClosed => _closed;

  /// 关闭原因（本端主动关时为 `null`）。
  String? get closeReason => _closeReason;

  /// 已发未确认的分片数（窗口占用量）。
  int get inFlightFragments => _unacked.length;

  /// 还没轮到发的分片数。
  int get queuedFragments => _sendQueue.length;

  /// 发一行。**行里不要带 `\n`**（带了会被去掉：分隔符归编解码层）。
  ///
  /// 返回 `false` = "现在发不出去"（窗口满或已关闭）：调用方据此排队，
  /// **不要**当成"丢了一行"。整行会被切成 ≤[fragmentPayload] 的片，
  /// 超出窗口的部分留在本端队列里按确认逐步放出 —— 所以一条 8 MiB 的大行
  /// 也发得出去（背压只在窗口满时出现，不会把一行截断）。
  bool send(String line) {
    if (_closed) return false;
    if (_peerWindow <= 0 || _unacked.length >= _peerWindow) return false;
    _sendQueue.addAll(_fragment(_businessBytes(line)));
    unawaited(_enqueueTask(_pump));
    return true;
  }

  /// 关：发 `FIN` 并停掉所有定时器。**幂等**。
  Future<void> close() async {
    if (_closed) return;
    await _enqueueTask(() async {
      if (_closed) return;
      await _sendControl(P2pFlags.fin);
      _close(null);
    });
    _socket.onMessage(null);
  }

  // -------------------------------------------------------------------------
  // 入站
  // -------------------------------------------------------------------------

  /// 喂一个入站数据报。
  ///
  /// 构造函数会把它装到 socket 上；但 `UdpTransport` 要在同一张 socket 上**先**看
  /// 一眼打洞包（连上之后仍要应答合法 PUNCH，见 `udp_transport.dart`），所以这一层
  /// 必须是公开方法而不是私有闭包。
  void handleDatagram(Uint8List bytes, String host, int port) {
    if (_closed) return;
    unawaited(_enqueueTask(() => _consume(bytes)));
  }

  Future<void> _consume(Uint8List bytes) async {
    if (_closed) return;
    final P2pOpenedPacket packet;
    try {
      packet = await openP2pPacket(
        bytes: bytes,
        connId: _connId,
        key: _recvKey,
      );
    } on P2pDecryptException {
      // 公网 UDP 上会有人乱打：认证不过的包静默丢弃，不做回声。
      _dropped += 1;
      return;
    }
    // 对端通告的接收窗口（背压的唯一输入）。控制包也带它。
    _peerWindow = packet.inner.recvWin;
    _applyAck(packet.inner);
    switch (packet.header.flags) {
      case P2pFlags.data:
        await _onData(packet.inner, packet.payload);
      case P2pFlags.ack:
        break;
      case P2pFlags.ping:
        await _sendControl(P2pFlags.pong);
      case P2pFlags.pong:
        _pingsOutstanding = 0;
      case P2pFlags.fin:
        await _onFin();
      default:
        // 认证过的未知类型：不是能理解的控制包，记一笔后忽略。
        _dropped += 1;
    }
    if (!_closed) await _pump();
  }

  /// 处理确认（每个包都带，包括业务片）。
  void _applyAck(P2pInner inner) {
    final ackSeq = inner.ackSeq;
    final progressed = ackSeq > _lastAckSeq;
    if (progressed) {
      _lastAckSeq = ackSeq;
      _dupAckCount = 0;
    } else if (ackSeq == _lastAckSeq) {
      _dupAckCount += 1;
    }
    for (final seq in _unacked.keys.toList()) {
      if (seq >= ackSeq) continue;
      final fragment = _unacked.remove(seq);
      if (fragment != null) _sampleRtt(fragment);
    }
    for (var bit = 0; bit < 32; bit += 1) {
      if ((inner.sackMask & (1 << bit)) == 0) continue;
      final fragment = _unacked.remove(ackSeq + 1 + bit);
      if (fragment != null) _sampleRtt(fragment);
    }
    // 快速重传：同一片连续 3 次重复 ackSeq ⇒ 立刻重发。
    //
    // `ackSeq` 就是"第一个没收到的那一片"，而 SACK 位图描述的是 `ackSeq` **之后**
    // 的那些 —— 所以这个空洞天然不被 SACK 覆盖（再查一次只会是一条永不失败的假条件）。
    // 真正要防的是"对端其实已经收到"：那种情况 `_unacked` 里根本没有它。
    if (!progressed && ackSeq == _lastAckSeq && _dupAckCount >= 3) {
      _dupAckCount = 0;
      final missing = _unacked[ackSeq];
      if (missing != null) _fastRetransmit(missing);
    }
  }

  void _sampleRtt(_Fragment fragment) {
    if (fragment.attempts != 1) return; // 重传过的片不采样（Karn 算法）
    final sample = (_clock.nowMs() - fragment.firstSentAtMs).toDouble();
    if (sample < 0) return;
    final srtt = _srttMs;
    if (srtt == null) {
      _srttMs = sample;
      _rttvarMs = sample / 2;
    } else {
      _rttvarMs = 0.75 * _rttvarMs + 0.25 * (sample - srtt).abs();
      _srttMs = 0.875 * srtt + 0.125 * sample;
    }
    final rto = (_srttMs! + 4 * _rttvarMs).round();
    _rtoMs = rto.clamp(200, 3000);
  }

  Future<void> _onData(P2pInner inner, Uint8List payload) async {
    final seq = inner.streamSeq;
    if (seq < _recvNext ||
        seq >= _recvNext + window ||
        _pending.containsKey(seq)) {
      // 已交付过 / 窗口外 / 重复：丢。
      _dropped += 1;
    } else {
      _pending[seq] = _Fragment(
        streamSeq: seq,
        fragFlag: inner.fragFlag,
        payload: payload,
      );
    }
    while (_pending.containsKey(_recvNext)) {
      final fragment = _pending.remove(_recvNext)!;
      _recvNext += 1;
      if (!_consumeFragment(fragment)) {
        // 重组链断了（比如中间片没有首片）：丢掉这一行，但**不阻塞**后面的。
        _dropped += 1;
      }
    }
    await _sendControl(P2pFlags.ack);
  }

  /// 把一个按序分片喂给重组器；返回 `false` 表示这一行废了。
  bool _consumeFragment(_Fragment fragment) {
    switch (fragment.fragFlag) {
      case P2pFrag.single:
        _deliver(fragment.payload);
        return true;
      case P2pFrag.first:
        _reassembly = BytesBuilder(copy: false)..add(fragment.payload);
        return true;
      case P2pFrag.middle:
        final builder = _reassembly;
        if (builder == null) return false;
        builder.add(fragment.payload);
        return true;
      case P2pFrag.last:
        final builder = _reassembly;
        _reassembly = null;
        if (builder == null) return false;
        builder.add(fragment.payload);
        _deliver(builder.takeBytes());
        return true;
      default:
        return false;
    }
  }

  void _deliver(Uint8List bytes) {
    final String line;
    try {
      line = utf8.decode(bytes);
    } on FormatException {
      // 载荷是认证过的，非 UTF-8 说明对端实现有问题：**响亮地断开**，
      // 而不是把这一行悄悄吞掉（吞掉的表现是"消息偶尔丢一条"）。
      _close('收到非 UTF-8 的业务行');
      return;
    }
    _onLine(line);
  }

  Future<void> _onFin() async {
    await _sendControl(P2pFlags.fin);
    _close(null);
  }

  // -------------------------------------------------------------------------
  // 出站
  // -------------------------------------------------------------------------

  /// 去掉行尾的 `\n` 再切片：分隔符归 `frame.dart`，ARQ 只搬业务字节。
  Uint8List _businessBytes(String line) {
    final body = line.endsWith('\n')
        ? line.substring(0, line.length - 1)
        : line;
    return Uint8List.fromList(utf8.encode(body));
  }

  List<_Fragment> _fragment(Uint8List bytes) {
    final total = bytes.isEmpty
        ? 1
        : (bytes.length + fragmentPayload - 1) ~/ fragmentPayload;
    final fragments = <_Fragment>[];
    for (var index = 0; index < total; index += 1) {
      final start = index * fragmentPayload;
      final end = start + fragmentPayload > bytes.length
          ? bytes.length
          : start + fragmentPayload;
      final int flag;
      if (total == 1) {
        flag = P2pFrag.single;
      } else if (index == 0) {
        flag = P2pFrag.first;
      } else if (index == total - 1) {
        flag = P2pFrag.last;
      } else {
        flag = P2pFrag.middle;
      }
      fragments.add(
        _Fragment(
          streamSeq: _nextSeq,
          fragFlag: flag,
          payload: Uint8List.sublistView(bytes, start, end),
        ),
      );
      _nextSeq += 1;
    }
    return fragments;
  }

  Future<void> _pump() async {
    while (!_closed && _sendQueue.isNotEmpty && _unacked.length < _peerWindow) {
      final fragment = _sendQueue.removeFirst();
      await _transmit(fragment, isRetransmit: false);
      _unacked[fragment.streamSeq] = fragment;
    }
    _scheduleRetransmit();
  }

  Future<void> _transmit(
    _Fragment fragment, {
    required bool isRetransmit,
  }) async {
    final now = _clock.nowMs();
    final packet = await sealP2pPacket(
      header: P2pHeader(flags: P2pFlags.data, connId: _connId, pktSeq: _pktSeq),
      inner: _innerFor(
        streamSeq: fragment.streamSeq,
        fragFlag: fragment.fragFlag,
        payloadLen: fragment.payload.length,
      ),
      payload: fragment.payload,
      key: _sendKey,
    );
    _pktSeq += 1;
    _socket.sendP2p(packet, _peerHost, _peerPort);
    fragment.attempts += 1;
    if (!isRetransmit) {
      fragment.firstSentAtMs = now;
      fragment.rtoMs = _rtoMs;
    }
    fragment.lastSentAtMs = now;
    fragment.nextSendAtMs = now + fragment.rtoMs;
  }

  Future<void> _sendControl(int flags) async {
    final packet = await sealP2pPacket(
      header: P2pHeader(flags: flags, connId: _connId, pktSeq: _pktSeq),
      inner: _innerFor(
        streamSeq: _nextSeq,
        fragFlag: P2pFrag.single,
        payloadLen: 0,
      ),
      payload: Uint8List(0),
      key: _sendKey,
    );
    _pktSeq += 1;
    _socket.sendP2p(packet, _peerHost, _peerPort);
  }

  P2pInner _innerFor({
    required int streamSeq,
    required int fragFlag,
    required int payloadLen,
  }) => P2pInner(
    streamSeq: streamSeq,
    ackSeq: _recvNext,
    sackMask: _sackMask(),
    recvWin: _remainingWindow(),
    fragFlag: fragFlag,
    payloadLen: payloadLen,
  );

  int _sackMask() {
    var mask = 0;
    for (final seq in _pending.keys) {
      final offset = seq - _recvNext - 1;
      if (offset >= 0 && offset < 32) mask |= 1 << offset;
    }
    return mask;
  }

  int _remainingWindow() => (window - _pending.length).clamp(0, 0xffff).toInt();

  // -------------------------------------------------------------------------
  // 定时器
  // -------------------------------------------------------------------------

  void _scheduleRetransmit() {
    _retransmitTimer?.cancel();
    _retransmitTimer = null;
    if (_closed || _unacked.isEmpty) return;
    var earliest = _unacked.values.first.nextSendAtMs;
    for (final fragment in _unacked.values) {
      if (fragment.nextSendAtMs < earliest) earliest = fragment.nextSendAtMs;
    }
    final waitMs = earliest - _clock.nowMs();
    _retransmitTimer = _clock.schedule(
      Duration(milliseconds: waitMs < 0 ? 0 : waitMs),
      () => unawaited(_enqueueTask(_onRetransmitTimer)),
    );
  }

  Future<void> _onRetransmitTimer() async {
    _retransmitTimer = null;
    if (_closed) return;
    final now = _clock.nowMs();
    final due = _unacked.values
        .where((fragment) => fragment.nextSendAtMs <= now)
        .toList();
    for (final fragment in due) {
      // 指数退避，上限 3s（规范 §5）。
      fragment.rtoMs = (fragment.rtoMs * 2).clamp(200, 3000);
      await _transmit(fragment, isRetransmit: true);
    }
    _scheduleRetransmit();
  }

  void _fastRetransmit(_Fragment fragment) {
    unawaited(
      _enqueueTask(() async {
        if (_closed) return;
        await _transmit(fragment, isRetransmit: true);
        _scheduleRetransmit();
      }),
    );
  }

  Future<void> _startKeepalive() async {
    if (_closed) return;
    _pingsOutstanding += 1;
    await _sendControl(P2pFlags.ping);
    _scheduleKeepalive();
  }

  void _scheduleKeepalive() {
    _pingTimer?.cancel();
    if (_closed) return;
    _pingTimer = _clock.schedule(
      pingInterval,
      () => unawaited(_enqueueTask(_onPingTimer)),
    );
  }

  Future<void> _onPingTimer() async {
    _pingTimer = null;
    if (_closed) return;
    if (_pingsOutstanding >= 3) {
      _close('保活超时：连续 3 次 PING 没有 PONG');
      return;
    }
    _pingsOutstanding += 1;
    await _sendControl(P2pFlags.ping);
    _scheduleKeepalive();
  }

  // -------------------------------------------------------------------------
  // 关闭与串行化
  // -------------------------------------------------------------------------

  void _close(String? reason) {
    if (_closed) return;
    _closed = true;
    _closeReason = reason;
    _retransmitTimer?.cancel();
    _retransmitTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _sendQueue.clear();
    _unacked.clear();
    _pending.clear();
    _reassembly = null;
    if (_closedNotified) return;
    _closedNotified = true;
    _onClosed(reason);
  }

  /// 所有"要 await 的"步骤都串到这一条链上：`send()` 是同步的，而封包是异步的，
  /// 两条并发的封包会争同一个 `_pktSeq`（nonce 唯一性就靠它）。
  Future<void> _enqueueTask(Future<void> Function() task) {
    final next = _chain.then((_) => task()).catchError((
      Object error,
      StackTrace stack,
    ) {
      // 内部错误**不吞**：转成一次可诊断的断开（`TransportClosed` 带原因），
      // 而不是让 Future 无声地吊死在那里。
      _close('ARQ 内部错误：$error');
    });
    _chain = next;
    return next;
  }
}
