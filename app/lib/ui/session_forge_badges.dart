/// 会话行尾 forge 状态徽标（见 `docs/adr/0416-session-row-forge-badges.md`）。
///
/// 布局与图形语义对齐 DSH 0.3.0-rc.5
/// `packages/experimental/client-ui-forge/src/client/SessionRowForge.tsx:68-83`、
/// `packages/experimental/client-ui-forge/src/client/glyphs.tsx:16-94` 与
/// `packages/experimental/client-ui-forge/src/client/Forge.module.css:94-125`；
/// 无障碍命名借鉴 `D:\sudy\github\orca\mobile\src\home\list-style\SimpleWorkspaceRow.tsx:118-131,219-226`
/// 与 DSH `packages/experimental/client-ui-forge/src/client/locales.ts:110-131`
/// （纯状态提示，不抢夺会话行点击）。
library;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../model/session_forge.dart';
import '../theme/dsh_colors.dart';
import '../theme/dsh_icons.dart';

String _hexColor(Color color) =>
    '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

String _toneLabelOf(ForgeChangeRequestTone tone) => switch (tone) {
  ForgeChangeRequestTone.open => '开放',
  ForgeChangeRequestTone.blocked => '需要处理',
  ForgeChangeRequestTone.draft => '草稿',
  ForgeChangeRequestTone.merged => '已合并',
  ForgeChangeRequestTone.closed => '关闭',
  ForgeChangeRequestTone.unknown => '未知',
};

String _checksLabelOf(ForgeChecksRollup checks) => switch (checks) {
  ForgeChecksRollup.pending => '检查中',
  ForgeChecksRollup.success => '检查通过',
  ForgeChecksRollup.failure => '检查失败',
  ForgeChecksRollup.none => '',
};

/// 变更请求状态无障碍名称（对齐 DSH `packages/experimental/client-ui-forge/src/client/locales.ts:110-131`）。
String changeRequestStateSemantics(SessionForgeChangeRequest entry) {
  final state = _toneLabelOf(entry.tone);
  final checks = rowChecksOf(entry);
  final line = checks == ForgeChecksRollup.none
      ? state
      : '$state · ${_checksLabelOf(checks)}';
  return '变更请求状态：$line';
}

/// 会话行尾 forge 双图标：工作树分支图标（`DshIcon('branch')`）+ 最紧急变更请求状态图标。
class SessionForgeBadges extends StatelessWidget {
  const SessionForgeBadges({super.key, required this.facts});

  final SessionForgeFacts facts;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final top = facts.topChangeRequest;
    if (!facts.hasAny) return const SizedBox.shrink();
    final checks = top == null ? ForgeChecksRollup.none : rowChecksOf(top);
    final glyphColor = top == null
        ? c.labelTertiary
        : switch (top.tone) {
            ForgeChangeRequestTone.merged => c.stateDone,
            ForgeChangeRequestTone.closed => c.stateError,
            _ => c.labelTertiary,
          };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (facts.worktree != null)
          Semantics(
            label: '在自己的工作树中',
            image: true,
            excludeSemantics: true,
            child: Padding(
              padding: const EdgeInsets.only(left: 4),
              child: DshIcon('branch', size: 13, color: c.labelTertiary),
            ),
          ),
        if (top != null)
          Semantics(
            label: changeRequestStateSemantics(top),
            image: true,
            excludeSemantics: true,
            child: Padding(
              padding: const EdgeInsets.only(left: 4),
              child: ChangeRequestGlyph(
                tone: top.tone,
                color: glyphColor,
                size: 14,
                checks: checks,
                checksColor: switch (checks) {
                  ForgeChecksRollup.failure => c.stateError,
                  ForgeChecksRollup.pending => c.stateWarn,
                  ForgeChecksRollup.success => c.stateSuccess,
                  ForgeChecksRollup.none => null,
                },
              ),
            ),
          ),
      ],
    );
  }
}

/// 变更请求 16×16 生命周期矢量图（逐形状忠实自 DSH `packages/experimental/client-ui-forge/src/client/glyphs.tsx:16-94`）。
class ChangeRequestGlyph extends StatelessWidget {
  const ChangeRequestGlyph({
    super.key,
    required this.tone,
    required this.color,
    this.size = 14,
    this.checks = ForgeChecksRollup.none,
    this.checksColor,
  });

  final ForgeChangeRequestTone tone;
  final Color color;
  final double size;
  final ForgeChecksRollup checks;
  final Color? checksColor;

  static const String _branchEnds =
      '<circle cx="4" cy="3.5" r="1.6"/>'
      '<circle cx="4" cy="12.5" r="1.6"/>'
      '<circle cx="12" cy="12.5" r="1.6"/>';

  static const String _towardBase =
      '<path d="M12 10.9V5.5C12 4.4 11.1 3.5 10 3.5H8.2"/>'
      '<path d="M9.6 1.9L8 3.5L9.6 5.1"/>';

  static const String _openShape =
      '$_branchEnds<path d="M4 5.1V10.9"/>$_towardBase';

  static String _shapeOf(ForgeChangeRequestTone tone) => switch (tone) {
    ForgeChangeRequestTone.open || ForgeChangeRequestTone.unknown => _openShape,
    ForgeChangeRequestTone.blocked =>
      '<path d="M2.6 2.1L5.4 4.9M5.4 2.1L2.6 4.9"/>'
          '<circle cx="4" cy="12.5" r="1.6"/>'
          '<circle cx="12" cy="12.5" r="1.6"/>'
          '<path d="M4 5.6V10.9"/>$_towardBase',
    ForgeChangeRequestTone.draft =>
      '$_branchEnds'
          '<path d="M4 5.1V10.9M12 10.4V9.6M12 7.9V7.1M12 5.4V4.6"/>',
    ForgeChangeRequestTone.merged =>
      '<circle cx="4.5" cy="3.5" r="1.6"/>'
          '<circle cx="4.5" cy="12.5" r="1.6"/>'
          '<circle cx="11.5" cy="8" r="1.6"/>'
          '<path d="M4.5 5.1V10.9M4.5 5.1C4.5 7 6.5 8 9.9 8"/>',
    ForgeChangeRequestTone.closed =>
      '$_branchEnds'
          '<path d="M4 5.1V10.9M12 10.9V7.1M10.4 1.9L13.6 5.1M13.6 1.9L10.4 5.1"/>',
  };

  static (double, double) _headOf(ForgeChangeRequestTone tone) =>
      tone == ForgeChangeRequestTone.merged ? (11.5, 8) : (12, 12.5);

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.4);
    final edge = size * scale;
    final stroke = _hexColor(color);
    final (headX, headY) = _headOf(tone);
    final mark = checks != ForgeChecksRollup.none && checksColor != null
        ? '<circle cx="$headX" cy="$headY" r="2.3" stroke="none" fill="${_hexColor(checksColor!)}"/>'
        : '';
    final svg =
        '<svg width="$edge" height="$edge" viewBox="0 0 16 16" fill="none" '
        'stroke="$stroke" stroke-width="1.3" stroke-linecap="round" '
        'stroke-linejoin="round" xmlns="http://www.w3.org/2000/svg">'
        '${_shapeOf(tone)}$mark</svg>';
    return SizedBox(
      width: edge,
      height: edge,
      child: SvgPicture.string(
        svg,
        width: edge,
        height: edge,
        fit: BoxFit.contain,
      ),
    );
  }
}
