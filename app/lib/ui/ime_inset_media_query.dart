/// 把原生量到的输入法高度并进根 `MediaQuery.viewInsets`（见 `platform/ime_inset.dart`）。
///
/// 与引擎值取 `max`：引擎正常报的机型上两者相等（只让位一次，不会叠成两倍）；引擎报 0 的
/// 机型（Android 15/16 edge-to-edge，ADR-0417）用原生的那一份。同时按 `MediaQueryData`
/// 自己的定义 `padding = max(0, viewPadding − viewInsets)` 重算 `padding.bottom`
/// （`packages/flutter/lib/src/widgets/media_query.dart:154-159`）—— 否则键盘弹起时
/// `SafeArea` / 底部安全区仍按「键盘不存在」多留一条手势条高度。
///
/// 放在 `MaterialApp.builder` 里、Navigator 之上：`Scaffold`、`AlertDialog`、
/// `showModalBottomSheet` 全部从这一份 `MediaQuery` 读取，让位只算一次。
/// 原生高度由装配点注入（`main.dart` 传 `ImeInset.bottom`），UI 层不直接依赖平台实现。
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

class ImeInsetMediaQuery extends StatelessWidget {
  const ImeInsetMediaQuery({
    super.key,
    required this.nativeBottom,
    required this.child,
  });

  /// 原生量到的输入法高度（dp），装配点传 `ImeInset.bottom`。
  final ValueListenable<double> nativeBottom;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: nativeBottom,
      child: child,
      builder: (context, native, child) {
        final media = MediaQuery.of(context);
        final engineBottom = media.viewInsets.bottom;
        final merged = math.max(engineBottom, native);
        if (merged == engineBottom) return child!;
        return MediaQuery(
          data: media.copyWith(
            viewInsets: media.viewInsets.copyWith(bottom: merged),
            padding: media.padding.copyWith(
              bottom: math.max(0.0, media.viewPadding.bottom - merged),
            ),
          ),
          child: child!,
        );
      },
    );
  }
}
