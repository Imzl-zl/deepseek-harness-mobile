# Agent Note: 会话图片两端压缩回看与 Android 原生离线 HTML 预览

Status: implemented
Date: 2026-12-17

## Problem

1. 手机只能看到「图片附件 1 个」计数：事件里的 `{type:'image', attachment}` 引用（`packages/attachment/attachment/src/types.ts:11-32`）没有读取面，DSH 发来的图片和用户发过的图片都看不见；
2. 上行只把原图按 3 MiB 通道预算硬拦，3–8 MB 照片在手机上走 Wi-Fi / 中转流量过大，用户要求两端都压缩带宽；
3. DSH 生成的 HTML 代码块和 `.html` 文件在手机上只有源码，没有渲染预览；
4. 连接器与 App 都坚持零新增第三方平台插件（保证三个端线与鸿蒙 fork），不能直接引 `sharp` 或 `webview_flutter` 绕过边界。

## Decision

- **图片回看**：连接器只新增只读 `attachment.read`（按 `caps.attachments` 挂），不自己压缩，把 `thumb`（480px / 256 KiB 上限 / 180 KiB 目标）与 `preview`（1600px / 800 KiB 上限 / 512 KiB 目标）映射到宿主 `readImageRequest`（`packages/attachment/attachment/src/index.ts:277-289`，实现 `packages/attachment/attachment-local/src/request-image.ts:221-253`），宿主 `AttachmentError` 统一抬成 `session/attachment-invalid`；App 在 `AppModel` 上持有内存 LRU `AttachmentImageCache`（按 `attachmentId + profile` 去重，64 项 / 24 MiB，不落盘），消息气泡 / 工具卡显示缩略图，点击进全屏 lightbox 拉 `preview`。
- **上行压缩**：`MainActivity.encodeForTransport` 对 ≤300 KiB 原图直通；更大的图重编码到 ≤1600px、目标 ≤384 KiB、硬上限 1536 KiB（png/webp 走 WebP 保 alpha，其余走 JPEG；质量 82 起每次降 15 到 50，再按 3/4 缩长边至最小 640）。
- **HTML 预览**：Android 用原生平台视图 `dsh-html-view`（`DshHtmlView.kt`）离线沙箱渲染：允许内联 CSS/JS 与 `data:` 资源，禁用网络（`blockNetworkLoads`/`blockNetworkImage` + `shouldInterceptRequest` 拦 `http`/`https`/`file`/`content`），禁用导航与文件访问，JS `alert`/`confirm` 走原生对话框。对话 ` ```html ` / ` ```htm ` 代码块加「预览」按钮；文件页 `.html` / `.htm` 默认预览并可切源码。非 Android 平台返回明确提示，不崩、不改源码态。
- 取舍与代价记录在本篇；连接器与 App 代码入口已回指本篇（`connector/src/dsh/attachments.ts`、`app/lib/model/image_attachment.dart`、`app/lib/data/attachment_images.dart`、`app/lib/ui/image_gallery.dart`、`app/lib/ui/html_preview_page.dart`、`app/lib/platform/html_preview_view.dart`、`DshHtmlView.kt`、`MainActivity.kt`）。

准入门槛（可机械判定）：

1. **宿主语义复用**：`connector/package.json` 不新增 `sharp` 等图像编码依赖；`connector/tests/attachments-face.test.ts` 证明两档映射、引用校验与 `AttachmentError` 码映射走 `ctx.attachments.readImageRequest`。
2. **线上形状固定**：`connector/tests/fixtures/wire-shapes.json` 含 `attachment.read` 样本；App `image_preview_test.dart` 用金样解码校验 `{image: {mediaType, data, bytes, width, height}}`，坏形状 `WireBad` 并计数。
3. **按需加载与压缩**：`AppModel.attachmentImages` 随主机释放；缩略图只请求 `thumb`、lightbox 只请求 `preview`；`connector/unsupported` 显示明确文案。
4. **离线沙箱**：`DshHtmlView.kt` 同时设置 `blockNetworkLoads = true`、`blockNetworkImage = true`、拦截四类 scheme 且 `shouldOverrideUrlLoading` 恒返回 true；Android debug 构建通过 Kotlin 编译。
5. **平台边界**：`htmlPreviewViewSupported` 仅 Android 为 true，非 Android 返回 `null` 并由界面显示「HTML 预览目前仅支持在 Android 上渲染」；`verify-platform-boundary.mjs` 与 `verify-size.mjs` 全绿。

## Alternatives considered

1. **把图片字节直接塞进会话事件 / `session.page`**
   - 最强的理由：一次往返随事件到齐，不需要额外 RPC 和缓存。
   - 为何被否：事件日志已有持久引用且老会话里没有字节；内联 base64 会撑爆单帧 8 MiB 与历史翻页预算，还会让列表 / 恢复快照成倍膨胀。
2. **连接器引 `sharp` 独立完成缩放与编码**
   - 最强的理由：连接器完全掌控输出尺寸与格式，不依赖 DSH 版本。
   - 为何被否：宿主的 `readImageRequest` 已经做确定性缩放、WebP/JPEG 压缩阶梯、磁盘缓存与摘要校验；再写一份就是第二份真值并增加原生依赖，违背「宿主语义优先」。
3. **只让电脑侧压缩，手机上行仍发原图**
   - 最强的理由：保留原图质量，手机端零重编码实现。
   - 为何被否：3–8 MB 照片在 3 MiB 通道预算下经常被拦或占满带宽；手机侧重编码把上行典型压到 ~350 KiB，且宿主仍会对下发展示图压缩，两端各自省各自链路。
4. **App 把图片字节持久化到磁盘缓存**
   - 最强的理由：重进会话或断网时秒开，减少重复 RPC。
   - 为何被否：会话图片源头在电脑侧，落盘带来容量、淘汰、隐私与陈旧缓存问题；每主机 24 MiB 内存 LRU 已在会话回看热路径足够，重连后按需重拉即可。
5. **引入 `webview_flutter` 插件渲染 HTML**
   - 最强的理由：跨平台 API 现成，少写 Kotlin 平台视图。
   - 为何被否：本仓边界禁止新增第三方平台插件（三端与鸿蒙 fork 兼容要求零插件依赖），且插件默认行为不如自控 `WebView` 能同时强制网络/文件沙箱边界。
6. **用纯 Flutter HTML 渲染包或静态净化（照桌面 `basic-document.ts` 禁脚本）**
   - 最强的理由：不依赖平台视图，天然离线、攻击面更小。
   - 为何被否：LLM 生成的 HTML 常带交互脚本 / 样式 / 图表，禁脚本后只剩静态排版；原生 WebView + 脚本开启但网络与文件全禁，可在满足交互预览的同时守住离线沙箱。
7. **WebView 放开外链资源加载**
   - 最强的理由：依赖 CDN 的 HTML 页面能完整显示。
   - 为何被否：模型生成内容不可信，放开网络会把会话内容或本机上下文变成外发请求；预览定位是离线查看，外部资源被拦时仍显示内联内容。

## Consequences

- 收益：
  - 用户上传与 DSH 产出的图片都能在会话里直接看缩略图与全屏预览，交互规则与 DSH `MessageImage` 一致；
  - 两端压缩后带宽明显下降，且宿主已缓存的压缩图可直接复用；
  - 连接器与 App 未新增第三方依赖，平台边界与尺寸预算门禁保持；
  - Android 上 HTML 代码块与工作区 HTML 文件可离线交互预览。
- 代价：
  - HTML 预览目前只在 Android 可用，iOS / 鸿蒙只能看源码；
  - 原生 WebView 沙箱的 Kotlin 行为主要靠 Android 构建与真机验收，Flutter 单测只能覆盖平台分支、入口与页面提示；
  - 每个主机最多缓存 24 MiB 内存图片，断线重连后重新拉取；
  - `preview` 档上限 1600px / 800 KiB，不再是桌面原图级分辨率；超过 300 KiB 的 GIF 上行会转成 JPEG 失去动画；
  - 老连接器没有 `attachment.read` 时图片位置显示明确错误占位，需要升级连接器才能看图。
