# HTML 沙箱预览

现状事实。因果取舍见
`.agents/notes/implemented/2026-12-17-image-and-html-preview.md`。

## 1. 两处入口

| 入口 | 条件 | 行为 |
|---|---|---|
| 对话里的 HTML 代码块 | 围栏语言 `html` / `htm`（大小写与首尾空白不敏感，`isHtmlLanguage`） | 代码块头部语言标签显示 `HTML`，出现「预览」按钮（`HtmlCodePreviewButton`）；点开推入全屏 `HtmlPreviewPage`，传代码内容 |
| 文件页的 HTML 文件 | 路径后缀 `.html` / `.htm`（大小写不敏感，`isHtmlPath`） | `FilePreviewPage` 默认「预览」态：先 `file.read` 分页读完（最多 64 页），在页面内嵌固定高度（约 0.62 屏）的预览区渲染；提供「预览 / 源码」切换，源码态保留行号与「加载更多」 |

非 HTML 代码块、非 HTML 文件不出现预览按钮。两处入口共用同一个预览页面与原生视图。

## 2. 渲染与离线沙箱

原生视图类型 `dsh-html-view`（Android 系统 `WebView`，
`app/android/app/src/main/kotlin/io/github/imzlzl/dsh_mobile/DshHtmlView.kt`）；Flutter 侧装配在
`app/lib/platform/html_preview_view.dart`（`AndroidView`，`StandardMessageCodec` 传
`{html: ...}`；全屏页无竞争手势，不另注册 `gestureRecognizers`）。

`DshHtmlView` 的边界：

- 允许：内联 CSS / JS、`domStorage`、`data:` 图片与字体（让 LLM 生成的交互页面能离线运行）；
- 禁止网络：`blockNetworkLoads = true`、`blockNetworkImage = true`，且 `shouldInterceptRequest`
  对 `http` / `https` / `file` / `content` 一律返回 403 空响应（双保险）；
- 禁止导航：`shouldOverrideUrlLoading` 两个重载均恒返回 `true`；
- 禁止文件与跨源文件访问：`allowFileAccess=false`、`allowContentAccess=false`、
  `allowFileAccessFromFileURLs=false`、`allowUniversalAccessFromFileURLs=false`；
- 载入：`loadDataWithBaseURL("https://dsh-preview.local/", html, "text/html", "UTF-8", null)`；
- JS 对话框：`WebChromeClient` 只承接 `onJsAlert` / `onJsConfirm`（原生 `AlertDialog` 确认 /
  取消并回传 `JsResult`），其余不放宽；
- 页面销毁：`dispose()` 调 `stopLoading()` + `destroy()`。

桌面 DSH 的 HTML 预览是静态净化 iframe（`packages/client/ui-sidebar-documentpreview/src/client/html/basic-document.ts:10-22`），
手机端为保证生成的交互页面可用，采用原生 WebView + 离线网络封锁；两者不是同一实现，边界以本页为准。

## 3. 平台边界

`htmlPreviewViewSupported` 仅 Android 返回 `true`；`buildHtmlPreviewView` 在其它平台返回
`null`。此时全屏预览页与文件页预览区都显示「HTML 预览目前仅支持在 Android 上渲染」，
不崩、不改源码态；文件页仍可切到「源码」查看带行号内容。

平台分支只住在 `lib/platform/html_preview_view.dart`（`verify-platform-boundary` 规则 4），
`ui/` 不直接读 `defaultTargetPlatform`。

## 4. 已知边界

- iOS / 鸿蒙未接入原生 WebView：只有文件页源码态与对话代码块可看。
- 文件页 HTML 读取依赖文本分页，单文件最多读 64 页；超出部分不进入预览（源码仍可「加载更多」）。
- 离线沙箱下外部脚本 / 样式 / 图片 / 导航都被拦；依赖网络的页面只渲染色块与内联内容。
- 无刷新按钮与外链打开入口。
