/// 原生 HTML 预览视图装配（Android 系统 WebView 平台视图 `dsh-html-view`）。
///
/// 平台分支只住这里（`verify-platform-boundary` 规则 4）；`ui/` 通过本文件拿 Widget，
/// 不直接碰 `defaultTargetPlatform`。未接入的平台返回 `null`，由界面给出明确说明。
///
/// Note: 为什么不用第三方 `webview_flutter`、离线沙箱边界在哪 —— 见
/// `.agents/notes/implemented/2026-12-17-image-and-html-preview.md`。
library;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart' show StandardMessageCodec;
import 'package:flutter/widgets.dart';

/// 平台视图类型：Android 侧 `MainActivity` 注册的同一个名字。
const String kDshHtmlPreviewViewType = 'dsh-html-view';

/// 当前平台是否接入了原生 HTML 渲染视图。
bool get htmlPreviewViewSupported =>
    defaultTargetPlatform == TargetPlatform.android;

/// 构建离线沙箱 HTML 视图；当前平台没有原生实现时返回 `null`。
Widget? buildHtmlPreviewView({required String html}) {
  if (!htmlPreviewViewSupported) return null;
  return AndroidView(
    viewType: kDshHtmlPreviewViewType,
    creationParams: <String, Object?>{'html': html},
    creationParamsCodec: const StandardMessageCodec(),
    // 全屏预览页无竞争手势：空集合让未被 Flutter 认领的手势全部交给平台视图（滚动/缩放/点击）。
  );
}
