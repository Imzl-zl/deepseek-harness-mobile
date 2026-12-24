/// 会话行 forge 事实模型与纯推导函数（见 `docs/adr/0416-session-row-forge-badges.md`）。
///
/// 规则逐字对齐 DSH 0.3.0-rc.5 / 0.4.0-alpha.1：
/// - worktree 投影：rc.4/rc.5 是 `forgeWorktree`（`client-ui-forge/src/worktree.ts`），
///   0.4.0 起改名 `sessionWorktree`（`packages/experimental/worktree/src/session-worktree.ts`），两者同形
/// - `forgeChangeRequests` 投影：`packages/experimental/forge-session/src/projection.ts:41-45,131`
/// - `toneOf`：`packages/experimental/client-ui-forge/src/client/status.ts:61-69`
/// - `URGENCY` 排序：`packages/experimental/client-ui-forge/src/client/session-list.ts:39,54-61`
/// - `rowChecks`：`packages/experimental/client-ui-forge/src/client/SessionRowForge.tsx:35-38`
library;

/// 变更请求生命周期展示态（对齐 DSH `ChangeRequestTone`）。
enum ForgeChangeRequestTone { blocked, open, draft, unknown, merged, closed }

/// 变更请求 CI 检查汇总（对齐 DSH `ChecksRollup`）。
enum ForgeChecksRollup { none, pending, success, failure }

/// 会话所在工作树信息（对齐 DSH `ForgeSessionWorktree`）。
class ForgeWorktreeInfo {
  const ForgeWorktreeInfo({
    required this.path,
    required this.branch,
    required this.from,
    required this.baseCommit,
    required this.repositoryRoot,
  });

  final String path;
  final String branch;
  final String? from;
  final String baseCommit;
  final String repositoryRoot;
}

/// 会话绑定的单条变更请求记录（对齐 DSH `BindingState`）。
class ForgeChangeRequestBinding {
  const ForgeChangeRequestBinding({
    required this.url,
    required this.origin,
    required this.dismissed,
  });

  final String url;
  final String origin;
  final bool dismissed;
}

/// 变更请求最近一次轮询状态（对齐 DSH `ForgeChangeRequestListState`）。
class ForgeChangeRequestState {
  const ForgeChangeRequestState({
    required this.url,
    required this.number,
    required this.title,
    required this.state,
    required this.draft,
    required this.checksRollup,
    required this.reviewDecision,
    required this.mergeability,
  });

  final String url;
  final int number;
  final String title;
  final String state;
  final bool draft;
  final ForgeChecksRollup checksRollup;
  final String reviewDecision;
  final String mergeability;
}

/// 会话行可见的一条变更请求及其派生 tone。
class SessionForgeChangeRequest {
  const SessionForgeChangeRequest({
    required this.url,
    required this.state,
    required this.tone,
  });

  final String url;
  final ForgeChangeRequestState? state;
  final ForgeChangeRequestTone tone;
}

/// 单条会话行上的 forge 事实（worktree + 按紧急度排序后的可见变更请求）。
class SessionForgeFacts {
  const SessionForgeFacts({
    required this.worktree,
    required this.changeRequests,
  });

  final ForgeWorktreeInfo? worktree;
  final List<SessionForgeChangeRequest> changeRequests;

  SessionForgeChangeRequest? get topChangeRequest =>
      changeRequests.isEmpty ? null : changeRequests.first;

  bool get hasAny => worktree != null || changeRequests.isNotEmpty;
}

/// 按 DSH `status.ts:61-69` 推导变更请求展示态。
ForgeChangeRequestTone toneOf(ForgeChangeRequestState? snapshot) {
  if (snapshot == null) return ForgeChangeRequestTone.unknown;
  if (snapshot.state == 'merged') return ForgeChangeRequestTone.merged;
  if (snapshot.state == 'closed') return ForgeChangeRequestTone.closed;
  if (snapshot.state != 'open') return ForgeChangeRequestTone.unknown;
  if (snapshot.draft) return ForgeChangeRequestTone.draft;
  if (snapshot.checksRollup == ForgeChecksRollup.failure ||
      snapshot.reviewDecision == 'changes-requested' ||
      snapshot.mergeability == 'conflicting') {
    return ForgeChangeRequestTone.blocked;
  }
  return ForgeChangeRequestTone.open;
}

/// 按 DSH `SessionRowForge.tsx:35-38` 推导行内检查圆点状态：终态或未知一律 `none`。
ForgeChecksRollup rowChecksOf(SessionForgeChangeRequest entry) {
  final state = entry.state;
  if (state == null ||
      entry.tone == ForgeChangeRequestTone.unknown ||
      entry.tone == ForgeChangeRequestTone.merged ||
      entry.tone == ForgeChangeRequestTone.closed) {
    return ForgeChecksRollup.none;
  }
  return state.checksRollup;
}

int _urgencyOf(ForgeChangeRequestTone tone) => switch (tone) {
  ForgeChangeRequestTone.blocked => 0,
  ForgeChangeRequestTone.open => 1,
  ForgeChangeRequestTone.draft => 2,
  ForgeChangeRequestTone.unknown => 3,
  ForgeChangeRequestTone.merged => 4,
  ForgeChangeRequestTone.closed => 5,
};

/// 组装一条会话的 forge 事实：过滤 `dismissed` 并按紧急度稳定排序；全空返回 `null`。
SessionForgeFacts? sessionForgeFacts({
  required ForgeWorktreeInfo? worktree,
  required List<ForgeChangeRequestBinding> bindings,
  required Map<String, ForgeChangeRequestState> states,
}) {
  final indexed = <(int, SessionForgeChangeRequest)>[];
  var index = 0;
  for (final binding in bindings) {
    if (binding.dismissed) continue;
    final state = states[binding.url];
    indexed.add((
      index,
      SessionForgeChangeRequest(
        url: binding.url,
        state: state,
        tone: toneOf(state),
      ),
    ));
    index += 1;
  }
  indexed.sort((left, right) {
    final byUrgency = _urgencyOf(
      left.$2.tone,
    ).compareTo(_urgencyOf(right.$2.tone));
    return byUrgency != 0 ? byUrgency : left.$1.compareTo(right.$1);
  });
  final changeRequests = List<SessionForgeChangeRequest>.unmodifiable([
    for (final pair in indexed) pair.$2,
  ]);
  if (worktree == null && changeRequests.isEmpty) return null;
  return SessionForgeFacts(worktree: worktree, changeRequests: changeRequests);
}

/// 解析行投影 `values.forgeWorktree`；缺席、`null` 或形状不合返回 `null`。
ForgeWorktreeInfo? parseForgeWorktreeValue(Object? raw) {
  if (raw is! Map) return null;
  final path = raw['path'];
  final branch = raw['branch'];
  final from = raw['from'];
  final baseCommit = raw['baseCommit'];
  final repositoryRoot = raw['repositoryRoot'];
  if (path is! String ||
      path.isEmpty ||
      branch is! String ||
      branch.isEmpty ||
      baseCommit is! String ||
      baseCommit.isEmpty ||
      repositoryRoot is! String ||
      repositoryRoot.isEmpty) {
    return null;
  }
  if (from != null && from is! String) return null;
  return ForgeWorktreeInfo(
    path: path,
    branch: branch,
    from: from as String?,
    baseCommit: baseCommit,
    repositoryRoot: repositoryRoot,
  );
}

/// 解析行投影 `values.forgeChangeRequests`；缺席或非数组返回空表，坏条目跳过。
List<ForgeChangeRequestBinding> parseForgeChangeRequestsValue(Object? raw) {
  if (raw is! List) return const [];
  final out = <ForgeChangeRequestBinding>[];
  for (final item in raw) {
    if (item is! Map) continue;
    final url = item['url'];
    final origin = item['origin'];
    final dismissed = item['dismissed'];
    if (url is! String ||
        url.isEmpty ||
        origin is! String ||
        dismissed is! bool) {
      continue;
    }
    out.add(
      ForgeChangeRequestBinding(url: url, origin: origin, dismissed: dismissed),
    );
  }
  return out;
}

ForgeChecksRollup _parseChecksRollup(Object? raw) => switch (raw) {
  'pending' => ForgeChecksRollup.pending,
  'success' => ForgeChecksRollup.success,
  'failure' => ForgeChecksRollup.failure,
  _ => ForgeChecksRollup.none,
};

const Set<String> _kKnownLifecycleStates = {'open', 'merged', 'closed'};

/// 解析 `session.list` 顶层可选的 `forgeChangeRequestStates` 映射表。
Map<String, ForgeChangeRequestState> parseForgeChangeRequestStatesMap(
  Map<Object?, Object?> raw,
) {
  final out = <String, ForgeChangeRequestState>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    final value = entry.value;
    if (key is! String || key.isEmpty || value is! Map) continue;
    final url = value['url'];
    final number = value['number'];
    final title = value['title'];
    final state = value['state'];
    final draft = value['draft'];
    final reviewDecision = value['reviewDecision'];
    final mergeability = value['mergeability'];
    if (url is! String ||
        url.isEmpty ||
        number is! int ||
        title is! String ||
        state is! String ||
        !_kKnownLifecycleStates.contains(state) ||
        draft is! bool ||
        reviewDecision is! String ||
        mergeability is! String) {
      continue;
    }
    out[key] = ForgeChangeRequestState(
      url: url,
      number: number,
      title: title,
      state: state,
      draft: draft,
      checksRollup: _parseChecksRollup(value['checksRollup']),
      reviewDecision: reviewDecision,
      mergeability: mergeability,
    );
  }
  return out;
}
