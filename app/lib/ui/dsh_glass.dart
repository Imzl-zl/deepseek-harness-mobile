/// 轻液态玻璃固定外壳；正文、代码块、列表行不得使用。
///
/// `BackdropFilter` 的代价随采样面积增长且每帧重算，只供顶栏、输入卡、接管卡、
/// Sheet 这类小面积固定表面使用。透明度为 0 时仅保留实色子项与高光描边，不挂模糊层。
/// 壁纸本身保持清晰。
///
/// Note: 玻璃限域与取舍见
/// `.agents/notes/implemented/2026-12-13-mobile-ui-foundation-phase1.md`。
library;

import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../model/appearance.dart';
import '../theme/dsh_colors.dart';

/// iOS 26 Liquid Glass 折射胶囊表面（用于悬浮底栏与顶栏浮动操作胶囊）。
///
/// 严格按 WWDC25 *Meet Liquid Glass* 的多层光学结构组合：
/// 1. 外部柔和弥散阴影，让控件真正悬浮在滚动内容上方；
/// 2. 适度 `BackdropFilter`（默认 `sigma: 11`）+ 低不透明度玻璃主体，保留下方内容透出；
/// 3. 斜向镜面高光描边（左上与右下折角亮边），而非死板的四边纯色细框。
class DshLiquidGlass extends StatelessWidget {
  const DshLiquidGlass({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(999)),
    this.sigma = 11,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final double sigma;

  @override
  Widget build(BuildContext context) {
    final c = context.dshColors;
    final dark = c.brightness == Brightness.dark;
    final bodyGradient = dark
        ? LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              c.layer2.withValues(alpha: 0.54),
              c.bgBase.withValues(alpha: 0.44),
              c.layer1.withValues(alpha: 0.56),
            ],
          )
        : LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              c.onAccent.withValues(alpha: 0.62),
              c.onAccent.withValues(alpha: 0.44),
              c.onAccent.withValues(alpha: 0.56),
            ],
          );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: dark
                ? Colors.black.withValues(alpha: 0.46)
                : c.labelPrimary.withValues(alpha: 0.11),
            blurRadius: 24,
            spreadRadius: -2,
            offset: const Offset(0, 8),
          ),
          BoxShadow(
            color: dark
                ? Colors.black.withValues(alpha: 0.24)
                : c.labelPrimary.withValues(alpha: 0.05),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          child: CustomPaint(
            foregroundPainter: _SpecularRimPainter(
              borderRadius: borderRadius,
              dark: dark,
              highlight: c.onAccent,
              edge: c.labelPrimary,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: borderRadius,
                gradient: bodyGradient,
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _SpecularRimPainter extends CustomPainter {
  const _SpecularRimPainter({
    required this.borderRadius,
    required this.dark,
    required this.highlight,
    required this.edge,
  });

  final BorderRadius borderRadius;
  final bool dark;
  final Color highlight;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = borderRadius.toRRect(rect).deflate(0.5);

    // 外圈中性细边（保证浅色白底上轮廓清晰不隐身）。
    final basePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75
      ..color = dark
          ? highlight.withValues(alpha: 0.12)
          : edge.withValues(alpha: 0.08);
    canvas.drawRRect(rrect, basePaint);

    // 斜向镜面高光环（左上主高光 + 右下二次折反射）。
    final specular = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.28, 0.52, 0.76, 1.0],
        colors: dark
            ? [
                highlight.withValues(alpha: 0.36),
                highlight.withValues(alpha: 0.10),
                highlight.withValues(alpha: 0.04),
                highlight.withValues(alpha: 0.12),
                highlight.withValues(alpha: 0.28),
              ]
            : [
                highlight.withValues(alpha: 0.95),
                highlight.withValues(alpha: 0.35),
                edge.withValues(alpha: 0.05),
                highlight.withValues(alpha: 0.45),
                highlight.withValues(alpha: 0.90),
              ],
      ).createShader(rect);
    canvas.drawRRect(rrect, specular);
  }

  @override
  bool shouldRepaint(covariant _SpecularRimPainter old) =>
      old.borderRadius != borderRadius ||
      old.dark != dark ||
      old.highlight != highlight ||
      old.edge != edge;
}

class DshGlass extends StatelessWidget {
  const DshGlass({
    super.key,
    required this.child,
    this.sigma = kGlassBlurSigma,
    this.borderRadius,
    this.highlight = false,
    this.alwaysBlur = false,
  });

  /// 轻液态玻璃固定外壳：支持顶栏、悬浮输入卡、底栏导航、接管卡与 Sheet。
  /// 当 [alwaysBlur] 为 true 时在默认不透明状态下也启用轻模糊与半透磨砂底，
  /// 用于顶栏与贴边底栏；常规外壳随壁纸透明度自适应启用模糊。
  const DshGlass.lightweight({
    super.key,
    required this.child,
    this.borderRadius,
    this.alwaysBlur = false,
    this.highlight = true,
    this.sigma = 14,
  });

  final Widget child;
  final double sigma;
  final BorderRadius? borderRadius;
  final bool highlight;
  final bool alwaysBlur;

  @override
  Widget build(BuildContext context) {
    final colors = context.dshColors;
    final useBlur = alwaysBlur || colors.bgBase.a < 1;
    final content = useBlur
        ? BackdropFilter(
            filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
            child: child,
          )
        : child;
    final radius = borderRadius;
    final clipped = radius == null
        ? ClipRect(child: content)
        : ClipRRect(borderRadius: radius, child: content);
    if (!highlight) return clipped;

    final outlineRadius = radius ?? BorderRadius.zero;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        clipped,
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: outlineRadius,
                border: Border.all(
                  color: colors.brightness == Brightness.dark
                      ? colors.borderL2
                      : colors.borderL1,
                  width: 0.5,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
