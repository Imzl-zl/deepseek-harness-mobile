/// 轨迹页的常驻泳道图例。
///
/// 三条泳道的颜色与时间轴共用 [colorOf]，避免图例和实际段颜色漂移。
library;

import 'package:flutter/material.dart';

import '../model/trajectory.dart';
import '../theme/dsh_colors.dart';
import 'trajectory_timeline.dart';

/// 轨迹视觉升级（Phase 3）的常驻图例：模型 / 压缩 / 工具。
class TrajectoryLegend extends StatelessWidget {
  const TrajectoryLegend({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.dshColors;
    return Semantics(
      container: true,
      label: '轨迹图例：模型、压缩、工具',
      child: Padding(
        key: const Key('trajectory-legend'),
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.start,
          children: [
            _LegendItem(
              label: '模型',
              color: colorOf(TrajectoryStepKind.assistant, colors),
            ),
            const SizedBox(width: 16),
            _LegendItem(
              label: '压缩',
              color: colorOf(TrajectoryStepKind.compaction, colors),
            ),
            const SizedBox(width: 16),
            _LegendItem(
              label: '工具',
              color: colorOf(TrajectoryStepKind.tool, colors),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final colors = context.dshColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 11, color: colors.labelCaption)),
      ],
    );
  }
}
