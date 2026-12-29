/// 跨网 P2P 的**升级尝试**：中转已经 serving 之后，在后台问一次"能不能直连"。
///
/// 规范 `docs/subsystems/p2p-direct.md` §1（三段流程）、§7（与既有通道的关系）。
/// 资源所有权与失败反馈见 `docs/adr/0421-pairing-ledger-and-p2p-feedback.md`。
///
/// ## 它做什么、不做什么
///
/// | 做 | 不做 |
/// |---|---|
/// | 开一张 UDP socket、收自己的候选、发 `p2p.negotiate`、**打洞**、把打通的通道交出去 | 不换腿（`EndpointTransport.adopt` 是那个人）、不重连（`AppModel` 是那个人）、不重试 |
///
/// **打洞在交出去之前完成**，这一点是硬的：连接层换腿时会先关旧的中转 socket，
/// 若那时才开始打洞，打不通就有最长 3 秒的空窗 —— 而用户什么都没做错。
/// 先打、成了再交，失败时旧腿还在，"静默留在中转"才是真的。
///
/// ## 冷却
///
/// 同一网络环境下**一次只试一次**（失败也记着）：反复打洞只是白发 UDP 包，
/// 而且每次都会绑一张新 socket。换网或用户主动点「重试」才重置 —— 由调用方负责
/// （它才知道"网络变了"这件事）。
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;

import '../core/crypto.dart' show base64UrlNoPad;
import '../core/frame.dart' show randomBytes;
import '../core/p2p/p2p_clock.dart';
import '../core/p2p/p2p_crypto.dart';
import '../core/p2p/p2p_local_candidates.dart';
import '../core/p2p/p2p_packet.dart' show connIdToBytes;
import '../core/p2p/puncher.dart';
import '../core/p2p/stun_client.dart' show P2pHostResolver, queryStun;
import '../core/p2p/udp_socket_port.dart';
import '../core/p2p/udp_transport.dart';
import '../wire/rpc/p2p.dart' show P2pNegotiation;

/// 发一次协商。**装配层把它接成 `negotiateP2p(client, …)`**。
///
/// 为什么这一层不直接收 `SyncClient`：它只需要"发一次协商"，而 `SyncClient` 是
/// 二十多个成员的连接门面 —— 收整张门面等于让单测必须搭一个假连接，而这里要验的
/// 是"被拒绝怎么办 / 没候选怎么办"这些与连接无关的分支。
typedef P2pNegotiateFn =
    Future<P2pNegotiation> Function({
      required String connId,
      required String punchKey,
      required List<P2pCandidate> candidates,
    });

/// 一次升级尝试的结局。
sealed class P2pUpgradeResult {
  const P2pUpgradeResult();
}

/// 打通了：把 [transport] 交给连接层去换腿。
final class P2pUpgraded extends P2pUpgradeResult {
  const P2pUpgraded({required this.transport, required this.peerLabel});

  final UdpTransport transport;

  /// 给人看的一行（"P2P 直连 203.0.113.7:51234"），日志与界面共用。
  final String peerLabel;
}

/// 没打通：如实记原因，**不是错误**（连接照旧走中转）。
final class P2pUpgradeRefused extends P2pUpgradeResult {
  const P2pUpgradeRefused(this.reason);

  /// 线上拒绝码（旧码保持原样）或本端的 `no-candidate` / `socket-failed`；UI 只解释
  /// 代码实际证明的事实，不从旧拒绝码推断 NAT / 防火墙。
  final String reason;
}

/// 依注入的缝做一次升级尝试（全部可替换，所以能纯单测）。
class P2pCoordinator {
  P2pCoordinator({
    required this.negotiate,
    required this.openSocket,
    required this.localAddresses,
    this.resolve,
    this.clock = const SystemP2pClock(),
    this.stunServers = const ['stun.miwifi.com:3478', 'stun.qq.com:3478'],
    this.punchBudget = const Duration(milliseconds: 3000),
    Random? random,
    this.connIdOf,
    this.punchKeyOf,
  }) : _random = random ?? Random.secure();

  /// 会话标识与临时密钥的来源。**默认随机**；单测注入定值，于是"打通"那条路径
  /// （需要让替身拿到同一把 `kPunch`）也能纯单测 —— 与电脑侧向量测试传定值同一个理由。
  final int Function()? connIdOf;
  final Uint8List Function()? punchKeyOf;

  /// 发一次协商（装配层接成 `negotiateP2p(client, …)`）。
  final P2pNegotiateFn negotiate;

  /// 开一张 UDP socket（平台层注入）。
  final Future<UdpSocketPort> Function() openSocket;

  /// 枚举本机地址（平台层注入；判据在 `core/p2p/p2p_local_candidates.dart`）。
  final Future<List<String>> Function() localAddresses;

  /// 域名 → IP（平台层注入）。**缺了就只能用 IP 字面量的 STUN 服务器**。
  final P2pHostResolver? resolve;

  final P2pClock clock;

  /// STUN 服务器：**按顺序试**，内置中转的 `:3478` 由调用方放在最前面。
  final List<String> stunServers;

  final Duration punchBudget;
  final Random _random;

  /// 试一次。**不抛**：任何失败都变成 [P2pUpgradeRefused]（"没打通"不是错误）。
  ///
  /// 每一步都留一行 `[p2p]` 日志：这条链跑在后台，**没有界面可看**。没有日志时
  /// "没打通"与"根本没跑"在真机上完全分不开（2026-12-08 实测就撞上了这一点：
  /// 设备行一直显示 relay，而两端一条记录都没有）。
  Future<P2pUpgradeResult> upgrade() async {
    final UdpSocketPort socket;
    var socketHandedOff = false;
    try {
      socket = await openSocket();
    } catch (error) {
      debugPrint('[p2p] 开 UDP socket 失败：$error');
      return P2pUpgradeRefused('socket-failed：$error');
    }
    try {
      final hostCandidates = selectHostCandidates(
        await localAddresses(),
        port: socket.localPort,
      );
      final stunCandidates = await collectSrflxCandidates(
        socket: socket,
        servers: stunServers,
        clock: clock,
        resolve: resolve,
      );
      final candidates = [...stunCandidates, ...hostCandidates];
      debugPrint(
        '[p2p] 候选：host=${hostCandidates.length} srflx=${stunCandidates.length}'
        '（${stunCandidates.map((c) => c.label).join(',')}）',
      );
      if (candidates.isEmpty) {
        return const P2pUpgradeRefused('no-candidate');
      }

      final connId = connIdOf?.call() ?? _randomConnId();
      final punchKey = punchKeyOf?.call() ?? randomBytes(32);
      final connIdBytes = connIdToBytes(connId);
      final negotiation = await negotiate(
        // 线上是 8 位十六进制（4 字节）—— 与报文里的 `connId` 同一份字节。
        connId: connIdBytes
            .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
            .join(),
        punchKey: base64UrlNoPad(punchKey),
        candidates: candidates,
      );
      debugPrint(
        '[p2p] negotiate ${negotiation.ok ? 'ok' : 'refused(${negotiation.refusal})'}'
        ' peer=${negotiation.candidates.length}',
      );
      if (!negotiation.ok) {
        return P2pUpgradeRefused(negotiation.refusal ?? 'refused');
      }
      if (negotiation.candidates.isEmpty) {
        return const P2pUpgradeRefused('no-peer-candidate');
      }

      final keys = await deriveP2pKeys(punchKey: punchKey, connId: connIdBytes);
      final punched = await punchP2p(
        socket: socket,
        connId: connId,
        kPunch: keys.kPunch,
        candidates: negotiation.candidates,
        clock: clock,
        budget: punchBudget,
      );
      debugPrint('[p2p] 打洞成功 → ${punched.host}:${punched.port}');
      final transport = UdpTransport(
        socket: socket,
        connId: connId,
        punchKey: punchKey,
        role: P2pRole.initiator,
        candidates: negotiation.candidates,
        clock: clock,
        alreadyPunched: punched,
      );
      // 成功路径把 socket 的所有权交给 UdpTransport；下面的 finally 不得再关它。
      socketHandedOff = true;
      return P2pUpgraded(
        transport: transport,
        peerLabel: '${punched.host}:${punched.port}',
      );
    } on P2pPunchException catch (error) {
      debugPrint('[p2p] 打洞失败：${error.reason.wire}（${error.message}）');
      return P2pUpgradeRefused(error.reason.wire);
    } catch (error) {
      // 形状/密码学/宿主拒绝：**如实带上原文**（它会进日志），但对用户只是一句
      // "这次没打通"。
      debugPrint('[p2p] 升级失败：$error');
      return P2pUpgradeRefused('failed：$error');
    } finally {
      // no-candidate / 协商拒绝 / no-peer-candidate 也是失败路径，不能只靠 catch
      // 清理。成功时所有权已交给 UdpTransport，由它在 close() 收口。
      if (!socketHandedOff) await _closeQuietly(socket);
    }
  }

  Future<void> _closeQuietly(UdpSocketPort socket) async {
    try {
      await socket.close();
    } on Object {
      // 关一张已经坏的 socket 失败没有意义：目标（别再占端口）已经达成。
    }
  }

  /// 4 字节 `connId`（规范 §3：报文里就是 4 个字节）。
  int _randomConnId() => _random.nextInt(0x100000000) & 0xffffffff;
}

/// 用注入的 socket 问 STUN，拿 `srflx` 候选（IPv4）。全失败 ⇒ 空表（**不抛**）。
///
/// 单独抽出来是为了让"先内置、后公共"的回退能被逐条断言 —— 这条回退是硬要求：
/// 自建中转的 `:3478` 要看服务器安全组放没放行（`docs/cookbook/relay-on-a-server.md` §6.9），
/// 未放行时**必须**自动改用公共 STUN，而不是报错。
///
/// [resolve] 由装配层注入（域名 → IP）：`UdpSocketPort` 只收 IP 字面量。
Future<List<P2pCandidate>> collectSrflxCandidates({
  required UdpSocketPort socket,
  required List<String> servers,
  required P2pClock clock,
  P2pHostResolver? resolve,
}) async {
  final mapped = await queryStun(
    socket: socket,
    servers: servers,
    clock: clock,
    resolve: resolve,
  );
  if (mapped == null) return const [];
  return [
    P2pCandidate(host: mapped.ip, port: mapped.port, family: 4, kind: 'srflx'),
  ];
}
