import 'package:flutter/widgets.dart';

/// 三档语义字号与独立的 Markdown 标题阶梯。系统 × App 倍率只由
/// `MediaQuery.textScaler` 应用，不在这里放大字号或触控目标。
/// Note: 三档基准与缩放取舍见
/// `.agents/notes/implemented/2026-12-13-mobile-ui-foundation-phase1.md`。
class DshType {
  const DshType._();

  static const standard = DshType._();
  static const double code = 12;
  static const List<FontFeature> tabularFigures = [
    FontFeature.tabularFigures(),
  ];

  double get body => 15;
  double get bodyLine => body * 1.64;
  double get secondary => 13.5;
  double get secondaryLine => 20;
  double get caption => 12;

  double get h1 => 21;
  double get h1Line => 30;
  double get h2 => 19;
  double get h2Line => 28;
  double get h3 => 18;
  double get h3Line => 26;
  double get h4 => body;
  double get h4Line => bodyLine;
}

extension DshTypeContext on BuildContext {
  DshType get dshType => DshType.standard;
}
