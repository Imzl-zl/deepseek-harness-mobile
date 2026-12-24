/// 输入法高度：**原生 WindowInsets 的那一份**（`dsh/ime` 通道）。
///
/// 2026-12-24 真机（Android 16 / HyperOS，`d61cf622`）：`targetSdk 36` 强制 edge-to-edge 后
/// `adjustResize` 被系统忽略；键盘弹起时窗口 `InsetsSource type=ime` 有 921px（350.86dp），
/// 但引擎没有把 IME inset 报进 `MediaQuery.viewInsets`，输入栏 0px 位移（同机 2026-11-04 的
/// Android 15 记录同因）。原生在 `window.decorView` 上监听 `WindowInsetsCompat.Type.ime()`，
/// 把 dp 值经本通道报来；`ui/ime_inset_media_query.dart` 在根部与引擎值取 `max`，只覆盖
/// `MediaQuery.viewInsets` 一处。
///
/// 判据与取舍见 `docs/adr/0417-android-ime-inset-and-keyboard-layout.md`。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 原生量到的输入法高度（dp，未弹起为 0）。
class ImeInset {
  ImeInset._();

  static const MethodChannel _channel = MethodChannel('dsh/ime');

  /// 当前输入法高度（dp）。
  ///
  /// 是 `ValueNotifier` 而不是普通字段：键盘升降是异步事件，根部 `MediaQuery` 要靠它重建。
  static final ValueNotifier<double> bottom = ValueNotifier<double>(0);

  /// 挂上原生回调。**只在 `main()` 调一次**（`WidgetsFlutterBinding.ensureInitialized()` 之后）。
  static void attach() {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'inset') return null;
      final value = call.arguments;
      if (value is num) bottom.value = value.toDouble();
      return null;
    });
  }
}
