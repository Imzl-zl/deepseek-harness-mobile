/// 满载停靠紧凑摘要胶囊：当 Ask / 审批接管卡展开时，将 `GoalBar` 与 `QueueDock`
/// 收敛为一行圆角胶囊，点击可临时展开，接管卡收起或提交后自动恢复完整 Dock。
///
/// Note: 满载底部高度预算收敛规则见 `docs/subsystems/adaptive-layout.md` §4。
library;

import 'package:flutter/material.dart';

import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';
import '../theme/dsh_type.dart';
import 'dsh_state_dot.dart';

/// 「N 个子智能体在运行」单行提示条（点击打开子智能体面板）。
class SubagentRunningLine extends StatelessWidget {
  const SubagentRunningLine({
    super.key,
    required this.count,
    required this.onTap,
  });

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 32),
          child: Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: c.accentBlue,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '$count 个子智能体在运行',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 16 / 12,
                    color: c.labelSecondary,
                  ),
                ),
              ),
              DshIcon('chevronRight', size: 12, color: c.labelCaption),
            ],
          ),
        ),
      ),
    );
  }
}

/// 接管卡展开时的单行目标 + 排队摘要条。
class CompactDockSummary extends StatelessWidget {
  const CompactDockSummary({
    super.key,
    required this.hasGoal,
    required this.goalPhaseLabel,
    required this.queueCount,
    required this.expanded,
    required this.onToggle,
  });

  final bool hasGoal;
  final String? goalPhaseLabel;
  final int queueCount;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final parts = <String>[
      if (hasGoal) goalPhaseLabel ?? '目标进行中',
      if (queueCount > 0) '$queueCount 条排队消息',
    ];
    if (parts.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Material(
        color: c.brandSoft,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              children: [
                const DshStateDot(DshStateDotState.ongoing),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    parts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: c.brandInk,
                      fontFeatures: DshType.tabularFigures,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  expanded ? '收起' : '展开',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: c.brandInk,
                  ),
                ),
                const SizedBox(width: 2),
                DshIcon(
                  expanded ? 'chevronUp' : 'chevronDown',
                  size: 12,
                  color: c.brandInk,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
