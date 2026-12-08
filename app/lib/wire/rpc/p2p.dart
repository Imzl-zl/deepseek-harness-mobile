/// **P2P 打洞协商**（`p2p.negotiate`）的唯一入口。
///
/// 线级规范在 `docs/subsystems/p2p-direct.md` §1（三段流程），方法表在
/// `docs/subsystems/remote-channel.md` §5.7。电脑侧的处理在
/// `connector/src/handlers.ts` + `transport/p2p/negotiator.ts`。
///
/// ## 为什么"应答只是候选"
///
/// 打洞是**双向同时**的动作：手机要先知道电脑的候选才知道往哪打。所以这个应答
/// 不代表"打通了"，只代表"电脑愿意试、这是它的地址"。真正的连通由
/// `core/p2p/puncher.dart` 在自己的 socket 上完成；打不通就留在中转（零中断）。
///
/// 也正因为如此，**失败不会晚到**：协商被拒（`ok:false`）当场可读，而"打洞没通"
/// 表现为本端 `punch()` 超时 —— 两者都不该让用户在界面上看到"连接失败"。
///
/// ## 字段名只在这里
///
/// 线上字段是 `ip`，而 `P2pCandidate.host` 是内部名字：转换只发生在本文件
/// （`verify-platform-boundary` 的 `data-no-field-name` 是同一纪律的另一个方向）。
library;

import '../../core/p2p/puncher.dart' show P2pCandidate;
import '../../core/sync_client.dart';
import '../fields.dart';
import '../reading.dart';

export '../fields.dart';
export '../reading.dart';

const String _kNegotiate = 'p2p.negotiate';

/// `p2p.negotiate` 的结果：**要么拿到对方候选，要么被拒绝**。
final class P2pNegotiation {
  const P2pNegotiation.ready(this.candidates) : refusal = null;

  const P2pNegotiation.refused(this.refusal) : candidates = const [];

  /// 电脑侧此刻的候选（`ready` 时非空）。
  final List<P2pCandidate> candidates;

  /// 拒绝原因（`disabled` / `stun_failed` / `udp_blocked` / `timeout` / `symmetric_both`）。
  ///
  /// 它要**如实显示**（"当前走中转：双方对称 NAT"），但**不是错误**：连接照旧可用。
  final String? refusal;

  bool get ok => refusal == null;
}

/// 发起一次协商。
///
/// [punchKey] 是 32 字节的 base64url（**只在 E2EE 通道内过线**，中转看不到）；
/// [connId] 是 4 字节十六进制（8 个字符）。
///
/// 这个方法**没有幂等键**（它就是一次性的握手，重发等于换一个会话），所以不传
/// `requestId` —— 与 `team.setEnabled` 那种"重发会写两次"的写方法不是一类。
Future<P2pNegotiation> negotiateP2p(
  SyncClient client, {
  required String connId,
  required String punchKey,
  required List<P2pCandidate> candidates,
}) async {
  final result = await client.call<Object?>(_kNegotiate, {
    'connId': connId,
    'punchKey': punchKey,
    'candidates': [
      for (final candidate in candidates)
        {
          'family': candidate.family,
          'ip': candidate.host,
          'port': candidate.port,
          'kind': candidate.kind,
        },
    ],
  });
  final reading = readP2pNegotiate(result);
  final value = valueOrReport(reading, _kNegotiate);
  if (value == null) {
    // 形状认不出：**如实抛**而不是假装"打洞没通"—— 后者会让用户以为是他网络的问题。
    throw StateError('p2p.negotiate 的应答形状认不出（见 wire 诊断）');
  }
  return value;
}

/// `p2p.negotiate` 的应答：`{ok:true, candidates[]}` 或 `{ok:false, reason}`。
WireReading<P2pNegotiation> readP2pNegotiate(Object? result) =>
    readObject(_kNegotiate, result, (fields) {
      final ok = fields.requireBool('ok');
      if (!ok) {
        // `reason` 缺席也算认得出：老/坏电脑侧可能只回 `{ok:false}`，
        // 那时界面就只说"没打通"，不编一个具体原因。
        return P2pNegotiation.refused(fields.optionalString('reason'));
      }
      final rows = fields.requireList('candidates');
      final candidates = <P2pCandidate>[];
      for (final row in rows) {
        if (row is! Map) continue;
        final item = WireFields(row.cast<Object?, Object?>(), _kNegotiate);
        final family = item.requireInt('family');
        if (family != 4 && family != 6) continue;
        candidates.add(
          P2pCandidate(
            host: item.requireNonEmptyString('ip'),
            port: item.requireInt('port'),
            family: family,
            kind: item.requireNonEmptyString('kind'),
          ),
        );
      }
      return P2pNegotiation.ready(candidates);
    });
