/// 把 P2P 内核（打洞 + ARQ）适配成 [ChannelTransport]（规范 §6、§7）。
///
/// 打通之后 [ChannelTransport] 的语义不变：`connect()` 一个单订阅流、`send(line)`、`close()`。
/// 所以 `sync_client` 的状态机一行不用改 —— 水位续接靠它本来就在做的 `sync.hello`。
///
/// ## 分隔符的归属
///
/// ARQ 交出的是**完整的一行**（不含 `\n`，见 `udp_arq.dart`）。而 [ChannelTransport]
/// 的消费者是 `frame.dart` 的 `LineSplitter`，它按 `\n` 切分 —— 所以这里把分隔符
/// **加回去**（引用 [frameDelimiter]，不写死字面量）。分隔符的 owner 仍然只有编解码层。
///
/// ## 连上之后仍然应答 PUNCH（对称 NAT 的收敛）
///
/// 两端各自"收到自己的 challenge 的 PUNCH_ACK"就算成功，但成功有先后。对称 NAT
/// 的那一侧要靠对方的包才学得到真实地址，于是可能出现：**我先成功、收了摊，
/// 你还在打洞** —— 你的 PUNCH 再也换不到 ACK，你判超时留在中转，而我已经切到 UDP，
/// 两边各走一条腿（消息全丢）。
///
/// 所以 socket 的长期主人（这一层）在 ARQ 之上留了一层极薄的过滤器：认出合法
/// PUNCH（HMAC 过）就回 PUNCH_ACK，其余全部交给 ARQ。它同时顺手维持了 NAT 映射。
/// 这**不是**第二套打洞逻辑：学习地址仍然是打洞器的事，这里只做"回声"。
///
/// 本文件是**纯 Dart**：socket 只认 [UdpSocketPort]。
library;

import 'dart:async';
import 'dart:typed_data';

import '../frame.dart' show frameDelimiter;
import '../transport.dart';
import 'p2p_clock.dart';
import 'p2p_crypto.dart';
import 'p2p_packet.dart';
import 'puncher.dart';
import 'udp_arq.dart';
import 'udp_socket_port.dart';

/// 一条 P2P 通道：`connect()` 里做"派生密钥 → 打洞 → 建 ARQ"三步。
class UdpTransport implements ChannelTransport {
  UdpTransport({
    required UdpSocketPort socket,
    required int connId,
    required Uint8List punchKey,
    required P2pRole role,
    required List<P2pCandidate> candidates,
    P2pClock clock = const SystemP2pClock(),
    Duration punchBudget = const Duration(milliseconds: punchBudgetMs),
    Duration punchInterval = const Duration(milliseconds: punchIntervalMs),
    Duration pingInterval = const Duration(seconds: 20),

    /// **已经打通的结果**（协调层先打洞、成功后才换腿时用）。
    ///
    /// 为什么不总是让 `connect()` 去打：换腿要保证"打不通就零中断"。先打洞、
    /// 再把它交给连接层，失败时旧的腿还在；反过来（先换腿再打洞）就有最长 3 秒
    /// 的空窗，而用户什么都没做错。
    P2pPunchResult? alreadyPunched,
  }) : _socket = socket,
       _connId = connId,
       _punchKey = punchKey,
       _role = role,
       _candidates = candidates,
       _clock = clock,
       _punchBudget = punchBudget,
       _punchInterval = punchInterval,
       _pingInterval = pingInterval,
       _alreadyPunched = alreadyPunched;

  final UdpSocketPort _socket;
  final int _connId;
  final Uint8List _punchKey;
  final P2pRole _role;
  final List<P2pCandidate> _candidates;
  final P2pClock _clock;
  final Duration _punchBudget;
  final Duration _punchInterval;
  final Duration _pingInterval;
  final P2pPunchResult? _alreadyPunched;

  UdpArq? _arq;
  StreamController<TransportEvent>? _controller;
  P2pKeys? _keys;
  int _punchAckSeq = 0;

  @override
  Future<Stream<TransportEvent>> connect() async {
    if (_controller != null) {
      throw StateError('connect() 只能调一次：一条 P2P 通道一个 connId');
    }
    final keys = await deriveP2pKeys(
      punchKey: _punchKey,
      connId: connIdToBytes(_connId),
    );

    final P2pPunchResult punched;
    final prePunched = _alreadyPunched;
    if (prePunched != null) {
      punched = prePunched;
    } else {
      try {
        punched = await punchP2p(
          socket: _socket,
          connId: _connId,
          kPunch: keys.kPunch,
          candidates: _candidates,
          clock: _clock,
          budget: _punchBudget,
          interval: _punchInterval,
        );
      } on P2pPunchException catch (error) {
        // 打洞失败**不是连接失败**：这里只是把"这条路不通"如实报给连接层，
        // 由它静默留在中转（规范 §1）。socket 本侧关掉，别漏一个句柄。
        await _socket.close();
        throw TransportException(
          'P2P 打洞失败（${error.reason.wire}）：${error.message}',
        );
      } on Object {
        // 任何意外（密钥形状不对等）都要把 socket 收掉再抛：手机上漏一张 UDP
        // socket 就是漏一个端口，下一轮重新打洞会绑不上。
        await _socket.close();
        rethrow;
      }
    }

    final controller = StreamController<TransportEvent>();
    _controller = controller;
    _keys = keys;
    _arq = UdpArq(
      socket: _socket,
      connId: _connId,
      sendKey: keys.sendKey(_role),
      recvKey: keys.receiveKey(_role),
      peerHost: punched.host,
      peerPort: punched.port,
      clock: _clock,
      pingInterval: _pingInterval,
      onLine: (line) {
        if (controller.isClosed) return;
        // 交给 `LineSplitter` 的永远是**带分隔符的原始片**（见文件头）。
        controller.add(TransportMessage('$line$frameDelimiter'));
      },
      onClosed: (reason) => _finish(controller, reason),
    );
    // ARQ 在构造时把自己装上了；这里换成"先看打洞包、再交给 ARQ"的过滤器
    // （原因见文件头：对称 NAT 的那一侧会晚一步收敛）。
    _socket.onMessage(_routeIncoming);
    return controller.stream;
  }

  @override
  bool send(String line) => _arq?.send(line) ?? false;

  @override
  Future<void> close() async {
    final arq = _arq;
    _arq = null;
    await arq?.close();
    await _socket.close();
    final controller = _controller;
    if (controller != null) await _finish(controller, null);
  }

  Future<void> _finish(
    StreamController<TransportEvent> controller,
    String? reason,
  ) async {
    if (controller.isClosed) return;
    controller.add(TransportClosed(reason: reason));
    await controller.close();
  }

  /// 入站过滤：打洞包回 ACK，其余交给 ARQ。
  void _routeIncoming(Uint8List bytes, String host, int port) {
    final arq = _arq;
    if (arq == null) return;
    if (bytes.length == punchPacketBytes) {
      unawaited(_answerPunch(bytes, host, port));
    }
    arq.handleDatagram(bytes, host, port);
  }

  /// 合法 PUNCH ⇒ 回 PUNCH_ACK（回显对方的 challenge，发回**实际来源**）。
  ///
  /// HMAC 不过就什么都不做 —— 与打洞器同一条纪律：不对未认证的包做回声。
  Future<void> _answerPunch(Uint8List bytes, String host, int port) async {
    final keys = _keys;
    if (keys == null) return;
    final verified = await verifyP2pPunch(bytes: bytes, kPunch: keys.kPunch);
    if (verified == null) return;
    if (verified.connId != _connId) return;
    if (verified.flags != P2pFlags.punch) return;
    final reply = await encodeP2pPunch(
      flags: P2pFlags.punchAck,
      connId: _connId,
      pktSeq: _punchAckSeq,
      challenge: verified.challenge,
      tsMs: _clock.nowMs(),
      kPunch: keys.kPunch,
    );
    _punchAckSeq += 1;
    _socket.sendP2p(reply, host, port);
  }
}
