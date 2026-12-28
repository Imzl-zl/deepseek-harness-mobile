/// DSH 0.3 统一「会话面板」底部 Sheet（1:1 对齐 `packages/client/ui-session-panel`）。
///
/// 单张圆角底部 Sheet 整合三段真实宿主数据：
/// ① 环境（工作目录、工作区名、本地变更 `+N -M`，点按直达文件与 Diff 审查）；
/// ② 子智能体（运行状态、计数与只读子会话树）；
/// ③ 后台任务（状态、相对时间、日志展开与两段式停止；开启 Agent Teams 时内嵌任务板）。
/// 右上角提供直达「执行轨迹」入口（进入即按 `viewFocus` 重读投影）。
///
/// Note: 统一会话面板规格见
/// `.agents/notes/implemented/2026-12-16-ui-redesign-v3-ocean-craft.md`。
library;

import 'package:flutter/material.dart';

import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import '../theme/dsh_theme.dart';
import '../theme/dsh_type.dart';
import 'dsh_glass.dart';
import 'dsh_state_dot.dart';
import 'side_pane.dart';
import 'side_stop_button.dart';

/// 弹出统一「会话面板」底部 Sheet。
Future<void> showSessionPanelSheet(
  BuildContext context, {
  required String? workspaceLabel,
  required String? cwd,
  required int changedFileCount,
  required int addedLines,
  required int removedLines,
  required int subagentCount,
  required int runningSubagents,
  required Widget subsBody,
  required List<SideJob> jobs,
  required Set<String> openJobIds,
  required ValueChanged<SideJob> onToggleJob,
  required ValueChanged<SideJob> onStopJob,
  required VoidCallback onOpenFiles,
  VoidCallback? onOpenTrajectory,
  Widget? teamBody,
  int runningTeam = 0,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (inner) => SessionPanelSheet(
      workspaceLabel: workspaceLabel,
      cwd: cwd,
      changedFileCount: changedFileCount,
      addedLines: addedLines,
      removedLines: removedLines,
      subagentCount: subagentCount,
      runningSubagents: runningSubagents,
      subsBody: subsBody,
      jobs: jobs,
      openJobIds: openJobIds,
      onToggleJob: onToggleJob,
      onStopJob: onStopJob,
      onOpenFiles: () {
        Navigator.of(inner).pop();
        onOpenFiles();
      },
      onOpenTrajectory: onOpenTrajectory == null
          ? null
          : () {
              Navigator.of(inner).pop();
              onOpenTrajectory();
            },
      teamBody: teamBody,
      runningTeam: runningTeam,
    ),
  );
}

/// 统一「会话面板」Sheet 本体。
class SessionPanelSheet extends StatefulWidget {
  const SessionPanelSheet({
    super.key,
    required this.workspaceLabel,
    required this.cwd,
    required this.changedFileCount,
    required this.addedLines,
    required this.removedLines,
    required this.subagentCount,
    required this.runningSubagents,
    required this.subsBody,
    required this.jobs,
    required this.openJobIds,
    required this.onToggleJob,
    required this.onStopJob,
    required this.onOpenFiles,
    this.onOpenTrajectory,
    this.teamBody,
    this.runningTeam = 0,
  });

  final String? workspaceLabel;
  final String? cwd;
  final int changedFileCount;
  final int addedLines;
  final int removedLines;
  final int subagentCount;
  final int runningSubagents;
  final Widget subsBody;
  final List<SideJob> jobs;
  final Set<String> openJobIds;
  final ValueChanged<SideJob> onToggleJob;
  final ValueChanged<SideJob> onStopJob;
  final VoidCallback onOpenFiles;
  final VoidCallback? onOpenTrajectory;
  final Widget? teamBody;
  final int runningTeam;

  @override
  State<SessionPanelSheet> createState() => _SessionPanelSheetState();
}

class _SessionPanelSheetState extends State<SessionPanelSheet> {
  final Set<String> _localOpenJobs = <String>{};

  @override
  void initState() {
    super.initState();
    _localOpenJobs.addAll(widget.openJobIds);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final maxH = MediaQuery.sizeOf(context).height * 0.80;
    final runningJobs = widget.jobs.where((j) => j.state == 'running').length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: DshGlass.lightweight(
        borderRadius: BorderRadius.circular(26),
        child: Container(
          constraints: BoxConstraints(maxHeight: maxH),
          decoration: BoxDecoration(
            color: c.layer1,
            borderRadius: BorderRadius.circular(26),
            boxShadow: c.composerShadows,
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.borderL3,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '会话面板',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                            color: c.labelPrimary,
                          ),
                        ),
                      ),
                      if (widget.onOpenTrajectory != null)
                        _TrajectoryLinkPill(onTap: widget.onOpenTrajectory!),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // ① 环境段（工作目录 + 本地变更）
                        const _PanelSectionHeader(title: '环境'),
                        _EnvironmentCard(
                          workspaceLabel: widget.workspaceLabel,
                          cwd: widget.cwd,
                          changedFileCount: widget.changedFileCount,
                          addedLines: widget.addedLines,
                          removedLines: widget.removedLines,
                          onOpenFiles: widget.onOpenFiles,
                        ),
                        // ② 子智能体段
                        _PanelSectionHeader(
                          title: '子智能体',
                          badge: widget.subagentCount > 0
                              ? (widget.runningSubagents > 0
                                    ? '${widget.runningSubagents} 运行中 · 共 ${widget.subagentCount}'
                                    : '共 ${widget.subagentCount} 项')
                              : null,
                        ),
                        _SectionBox(
                          child: widget.subagentCount == 0
                              ? const _EmptySectionText('当前会话暂无子智能体')
                              : ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxHeight: 220,
                                  ),
                                  child: widget.subsBody,
                                ),
                        ),
                        // ③ 后台任务段
                        _PanelSectionHeader(
                          title: '后台任务',
                          badge: widget.jobs.isNotEmpty
                              ? (runningJobs > 0
                                    ? '$runningJobs 运行中 · 共 ${widget.jobs.length}'
                                    : '共 ${widget.jobs.length} 项')
                              : null,
                        ),
                        _SectionBox(
                          child: widget.jobs.isEmpty
                              ? const _EmptySectionText('当前会话暂无后台任务')
                              : Column(
                                  children: [
                                    for (
                                      var i = 0;
                                      i < widget.jobs.length;
                                      i++
                                    ) ...[
                                      if (i > 0)
                                        Divider(
                                          height: 0.5,
                                          thickness: 0.5,
                                          color: c.borderL1,
                                        ),
                                      _PanelJobRow(
                                        job: widget.jobs[i],
                                        expanded: _localOpenJobs.contains(
                                          widget.jobs[i].id,
                                        ),
                                        onToggle: () {
                                          setState(() {
                                            final id = widget.jobs[i].id;
                                            if (!_localOpenJobs.remove(id)) {
                                              _localOpenJobs.add(id);
                                            }
                                          });
                                          widget.onToggleJob(widget.jobs[i]);
                                        },
                                        onStop: () =>
                                            widget.onStopJob(widget.jobs[i]),
                                      ),
                                    ],
                                  ],
                                ),
                        ),
                        if (widget.teamBody != null) ...[
                          _PanelSectionHeader(
                            title: '任务板',
                            badge: widget.runningTeam > 0
                                ? '${widget.runningTeam} 进行中'
                                : null,
                          ),
                          _SectionBox(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 200),
                              child: widget.teamBody!,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TrajectoryLinkPill extends StatelessWidget {
  const _TrajectoryLinkPill({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Semantics(
      button: true,
      label: '执行轨迹',
      child: Material(
        color: c.brandSoft,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DshIcon('gauge', size: 13, color: c.brandInk),
                const SizedBox(width: 5),
                Text(
                  '执行轨迹',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: c.brandInk,
                  ),
                ),
                const SizedBox(width: 3),
                DshIcon('chevronRight', size: 12, color: c.brandInk),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PanelSectionHeader extends StatelessWidget {
  const _PanelSectionHeader({required this.title, this.badge});

  final String title;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 12, 2, 6),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: c.labelCaption,
            ),
          ),
          const Spacer(),
          if (badge != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
              decoration: BoxDecoration(
                color: c.layer2,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                badge!,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: c.labelSecondary,
                  fontFeatures: DshType.tabularFigures,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SectionBox extends StatelessWidget {
  const _SectionBox({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Container(
      decoration: BoxDecoration(
        color: c.sidebar,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: c.borderL2, width: 0.7),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class _EmptySectionText extends StatelessWidget {
  const _EmptySectionText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
    child: Text(
      text,
      style: TextStyle(fontSize: 13, color: context.dshColors.labelCaption),
    ),
  );
}

class _EnvironmentCard extends StatelessWidget {
  const _EnvironmentCard({
    required this.workspaceLabel,
    required this.cwd,
    required this.changedFileCount,
    required this.addedLines,
    required this.removedLines,
    required this.onOpenFiles,
  });

  final String? workspaceLabel;
  final String? cwd;
  final int changedFileCount;
  final int addedLines;
  final int removedLines;
  final VoidCallback onOpenFiles;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final dirText = cwd?.isNotEmpty == true
        ? cwd!
        : (workspaceLabel?.isNotEmpty == true ? workspaceLabel! : '未指定工作目录');
    return _SectionBox(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                DshIcon('folderOpen', size: 15, color: c.accentBlue),
                const SizedBox(width: 8),
                Text(
                  '工作目录',
                  style: TextStyle(fontSize: 13, color: c.labelSecondary),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    dirText,
                    maxLines: 1,
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    style: DshTheme.mono.copyWith(
                      fontSize: 12,
                      color: c.labelPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 0.5, thickness: 0.5, color: c.borderL1),
          InkWell(
            onTap: onOpenFiles,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(
                children: [
                  DshIcon('deliverDoc', size: 15, color: c.accentBlue),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      changedFileCount > 0
                          ? '本地变更 · $changedFileCount 个文件'
                          : '浏览工作区文件与 Diff',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: c.labelPrimary,
                      ),
                    ),
                  ),
                  if (addedLines > 0) ...[
                    Text(
                      '+$addedLines',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.fileDiffAddMarker,
                        fontFeatures: DshType.tabularFigures,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (removedLines > 0) ...[
                    Text(
                      '-$removedLines',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.fileDiffDelMarker,
                        fontFeatures: DshType.tabularFigures,
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  DshIcon('chevronRight', size: 14, color: c.labelCaption),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PanelJobRow extends StatelessWidget {
  const _PanelJobRow({
    required this.job,
    required this.expanded,
    required this.onToggle,
    required this.onStop,
  });

  final SideJob job;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final dotState = switch (job.state) {
      'running' => DshStateDotState.ongoing,
      'stopping' => DshStateDotState.warning,
      'completed' => DshStateDotState.done,
      'failed' || 'killed' => DshStateDotState.error,
      _ => DshStateDotState.idle,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                DshStateDot(dotState),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        job.displayLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: c.labelPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          job.kind,
                          job.statusText,
                          if (job.durationText.isNotEmpty) job.durationText,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: c.labelCaption,
                          fontFeatures: DshType.tabularFigures,
                        ),
                      ),
                    ],
                  ),
                ),
                if (job.state == 'running')
                  SideStopButton(onConfirm: onStop)
                else if (job.state == 'stopping')
                  Text(
                    '停止中…',
                    style: TextStyle(fontSize: 11.5, color: c.stateWarn),
                  ),
                const SizedBox(width: 4),
                DshIcon(
                  expanded ? 'chevronUp' : 'chevronDown',
                  size: 13,
                  color: c.labelCaption,
                ),
              ],
            ),
          ),
        ),
        if (expanded && job.output.isNotEmpty)
          Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            padding: const EdgeInsets.all(10),
            constraints: const BoxConstraints(maxHeight: 140),
            decoration: BoxDecoration(
              color: c.codeBlock,
              borderRadius: BorderRadius.circular(10),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                job.output,
                style: DshTheme.mono.copyWith(
                  fontSize: 11,
                  color: c.labelSecondary,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
