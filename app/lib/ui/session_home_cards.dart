/// 会话首页的卡片组件：项目分组折叠白卡、动态时间流卡、会话行、归档卡与空态卡。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../model/chat_item.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import '../theme/dsh_theme.dart';
import '../theme/dsh_type.dart';
import 'session_dot_view.dart';
import 'session_drawer.dart';
import 'session_forge_badges.dart';

/// 项目视图：按工作区分组的可折叠白卡，组头自带 `···` 与 `+` 组内直建。
class SessionProjectGroupCard extends StatelessWidget {
  const SessionProjectGroupCard({
    super.key,
    required this.section,
    required this.expanded,
    required this.onToggleExpanded,
    required this.onTapSession,
    required this.onLongPressSession,
    this.onNewInWorkspace,
    this.onMoreWorkspace,
    this.onRevealMore,
  });

  final DrawerSection section;
  final bool expanded;
  final ValueChanged<bool> onToggleExpanded;
  final ValueChanged<DrawerSession> onTapSession;
  final ValueChanged<DrawerSession> onLongPressSession;
  final VoidCallback? onNewInWorkspace;
  final VoidCallback? onMoreWorkspace;
  final VoidCallback? onRevealMore;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Container(
      decoration: BoxDecoration(
        color: c.layer1,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.borderL1, width: 0.7),
        boxShadow: c.cardShadows,
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: Column(
          children: [
            InkWell(
              onTap: () => onToggleExpanded(!expanded),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 11, 8, 11),
                child: Row(
                  children: [
                    AnimatedRotation(
                      turns: expanded ? 0.0 : -0.25,
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      child: DshIcon(
                        'chevronDown',
                        size: 13,
                        color: c.labelCaption,
                      ),
                    ),
                    const SizedBox(width: 7),
                    DshIcon(
                      expanded ? 'folderOpen' : 'folderClose',
                      size: 16,
                      color: c.accentBlue,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        section.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: c.labelPrimary,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: c.layer2,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '${section.sessions.length + section.hiddenCount}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: c.labelCaption,
                          fontFeatures: DshType.tabularFigures,
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    if (onMoreWorkspace != null)
                      _HeaderActionBtn(
                        icon: 'ellipsis',
                        tooltip: '项目操作',
                        onTap: onMoreWorkspace!,
                      ),
                    if (onNewInWorkspace != null)
                      _HeaderActionBtn(
                        icon: 'plus',
                        tooltip: '在此项目新建会话',
                        color: c.accentBlue,
                        onTap: onNewInWorkspace!,
                      ),
                  ],
                ),
              ),
            ),
            if (expanded && section.sessions.isNotEmpty)
              for (final session in section.sessions) ...[
                Divider(
                  height: 0.5,
                  thickness: 0.5,
                  indent: 36,
                  endIndent: 14,
                  color: c.borderL1,
                ),
                SessionHomeRowTile(
                  session: session,
                  onTap: () => onTapSession(session),
                  onLongPress: () => onLongPressSession(session),
                ),
              ],
            if (expanded && onRevealMore != null) ...[
              Divider(
                height: 0.5,
                thickness: 0.5,
                indent: 36,
                endIndent: 14,
                color: c.borderL1,
              ),
              InkWell(
                onTap: onRevealMore,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  child: Center(
                    child: Text(
                      '展开其余 ${section.hiddenCount} 个会话',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: c.brandInk,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _HeaderActionBtn extends StatelessWidget {
  const _HeaderActionBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color,
  });

  final String icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            width: 34,
            height: 34,
            child: Center(
              child: DshIcon(icon, size: 15, color: color ?? c.labelSecondary),
            ),
          ),
        ),
      ),
    );
  }
}

/// 动态视图：按时间流展示，每行首部状态呼吸点 + 冰蓝工作区微标签。
class SessionFeedListCard extends StatelessWidget {
  const SessionFeedListCard({
    super.key,
    required this.entries,
    required this.onTapSession,
    required this.onLongPressSession,
  });

  final List<({DrawerSession session, String workspaceLabel})> entries;
  final ValueChanged<DrawerSession> onTapSession;
  final ValueChanged<DrawerSession> onLongPressSession;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Container(
      decoration: BoxDecoration(
        color: c.layer1,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.borderL1, width: 0.7),
        boxShadow: c.cardShadows,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < entries.length; i++) ...[
            if (i > 0)
              Divider(
                height: 0.5,
                thickness: 0.5,
                indent: 36,
                endIndent: 14,
                color: c.borderL1,
              ),
            SessionHomeRowTile(
              session: entries[i].session,
              workspaceTag: entries[i].workspaceLabel,
              onTap: () => onTapSession(entries[i].session),
              onLongPress: () => onLongPressSession(entries[i].session),
            ),
          ],
        ],
      ),
    );
  }
}

/// 单条会话行（项目视图与动态视图共用）。
class SessionHomeRowTile extends StatelessWidget {
  const SessionHomeRowTile({
    super.key,
    required this.session,
    required this.onTap,
    required this.onLongPress,
    this.workspaceTag,
  });

  final DrawerSession session;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final String? workspaceTag;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final active = session.isActive;
    final tile = InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: active ? BorderRadius.circular(12) : BorderRadius.zero,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: active ? 10 : 14,
          vertical: active ? 9 : 11,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (active) ...[
              Container(
                width: 3,
                height: 36,
                margin: const EdgeInsets.only(top: 1, right: 8),
                decoration: BoxDecoration(
                  color: c.accentBlue,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ],
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: SessionDotView(dot: session.dot),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (session.isPinned) ...[
                        DshIcon('pinFill', size: 11, color: c.accentBlue),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          session.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: active ? c.brandInk : c.labelPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        session.timeLabel,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: c.labelCaption,
                          fontFeatures: DshType.tabularFigures,
                        ),
                      ),
                      if (session.forge != null)
                        SessionForgeBadges(facts: session.forge!), // ADR-0416
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (workspaceTag != null) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: c.inlineCodeBg,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            workspaceTag!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: c.inlineCodeInk,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          session.preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: c.labelTertiary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (!active) {
      return Material(color: Colors.transparent, child: tile);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: Material(
        color: c.layer2.withValues(
          alpha: c.brightness == Brightness.dark ? 0.72 : 0.78,
        ),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: tile,
      ),
    );
  }
}

/// 已归档会话分组卡（仅提供取消归档，遵守宿主不直接打开规则）。
class SessionArchivedGroupCard extends StatelessWidget {
  const SessionArchivedGroupCard({
    super.key,
    required this.rows,
    required this.onUnarchive,
  });

  final List<SessionSummary> rows;
  final Future<void> Function(String sid) onUnarchive;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Container(
      decoration: BoxDecoration(
        color: c.layer1,
        borderRadius: BorderRadius.circular(DshRadius.lg),
        border: Border.all(color: c.borderL2, width: 0.7),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(13, 10, 13, 8),
            child: Row(
              children: [
                DshIcon('archiveOff', size: 15, color: c.labelCaption),
                const SizedBox(width: 7),
                Text(
                  '已归档（${rows.length}）',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: c.labelSecondary,
                  ),
                ),
              ],
            ),
          ),
          for (final row in rows) ...[
            Divider(height: 0.5, thickness: 0.5, color: c.borderL1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      row.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13.5, color: c.labelSecondary),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => unawaited(onUnarchive(row.sid)),
                    child: const Text('取消归档'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 未配对时的引导卡片。
class SessionUnpairedPromptCard extends StatelessWidget {
  const SessionUnpairedPromptCard({super.key, required this.onPair});

  final VoidCallback onPair;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: c.layer1,
        borderRadius: BorderRadius.circular(DshRadius.lg),
        border: Border.all(color: c.borderL2, width: 0.8),
        boxShadow: c.cardShadows,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              DshIcon('fishLogo', size: 24, color: c.accentBlue),
              const SizedBox(width: 8),
              Text(
                '连接你的电脑端 DSH',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: c.labelPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '配对后即可浏览工作区会话、审批工具调用、查看变更 Diff 与实时遥测。',
            style: TextStyle(
              fontSize: 13.5,
              color: c.labelSecondary,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: onPair,
            style: FilledButton.styleFrom(
              backgroundColor: c.accentBlue,
              foregroundColor: c.onAccent,
              minimumSize: const Size(double.infinity, 44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(DshRadius.md),
              ),
            ),
            child: const Text('扫码配对电脑'),
          ),
        ],
      ),
    );
  }
}

/// 空态 / 无筛选命中卡片。
class SessionEmptyStateCard extends StatelessWidget {
  const SessionEmptyStateCard({
    super.key,
    required this.filtered,
    required this.onClearFilter,
    required this.onNewSession,
  });

  final bool filtered;
  final VoidCallback onClearFilter;
  final VoidCallback onNewSession;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: c.layer1,
        borderRadius: BorderRadius.circular(DshRadius.lg),
        border: Border.all(color: c.borderL2, width: 0.7),
      ),
      child: Column(
        children: [
          Text(
            filtered ? '没有匹配的会话' : '还没有会话',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: c.labelPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            filtered ? '调整搜索词或清除筛选条件即可查看全部会话。' : '点击下方按钮选定工作区，开启一个新任务。',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: c.labelTertiary),
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: filtered ? onClearFilter : onNewSession,
            style: FilledButton.styleFrom(
              backgroundColor: c.accentBlue,
              foregroundColor: c.onAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(DshRadius.md),
              ),
            ),
            child: Text(filtered ? '清除筛选' : '新建会话'),
          ),
        ],
      ),
    );
  }
}
