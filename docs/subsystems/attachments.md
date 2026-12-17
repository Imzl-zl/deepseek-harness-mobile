# 图片附件

现状事实。上行限制的因果取舍见
`.agents/notes/implemented/2026-10-24-attachment-limits-from-dsh.md`；
下行回看与两端压缩的取舍见
`.agents/notes/implemented/2026-12-17-image-and-html-preview.md`。

## 1. 上行：选图与发送

选图（系统相册 / 拍照）→ 原生侧按需压缩 → 挂进输入栏卡片（**卡片内部上方**，硬规则 1；
图片附件显示 28dp 草稿缩略图 `DraftImageThumb`）→ 发送时变成 `session.prompt` 的
`{type:'image', mediaType, data}` part（DSH 的 `PromptContentPart`，
`packages/api/session-controller/src/types.ts:90-98`）。

「上传文件」不在里面：DSH 的文件 part 要 `receiptId`（`types.ts:98`，来自一次
`uploadFile`），那是另一个方法面，本仓未接。用户消息里未渲染成图片的文件附件仍显示
`N 个文件附件（手机上不显示）`；已渲染的图片不计入这句计数。

### 上行压缩（手机侧）

`MainActivity.encodeForTransport`（`app/android/app/src/main/kotlin/io/github/imzlzl/dsh_mobile/MainActivity.kt`）：

| 规则 | 值 | 说明 |
|---|---|---|
| 直通阈值 | `300 KiB` | 不超过原样发送，保留原 MIME |
| 重编码长边 | `1600px` | 超过则等比缩小（`scaleDown`） |
| 重编码目标 | `384 KiB` | 质量从 82 起每次降 15 到 50，再按 3/4 缩长边（最小 640）并重置质量 75 |
| 传输硬上限 | `1536 KiB` | 压完仍超则拒绝（`ImageTooLarge`），不让异常图撞单帧限额 |
| 编码格式 | WebP / JPEG | `image/png` / `image/webp` 用 WebP（API 30+ `WEBP_LOSSY`，更早 `WEBP`，保留 alpha）；其余（jpeg / gif）用 JPEG |

## 2. 两条上限，两个主人

| 规则 | 数从哪来 | 撞上之后 |
|---|---|---|
| **宿主业务上限** | `imageLimits` 投影（`session-controller/src/list.ts:98-105`；值来自 `attachment/src/index.ts:34-46`，**部署可配**） | 选图时前置拦，说清是哪一条（类型 / 张数 / 单图 / 合计） |
| **通道层预算** | 契约 §40 的**单帧 8 MiB** 与"二进制在线上 ≈1.78 倍"（`connector/src/transport/codec.ts:53,77`）⇒ 原始字节预算 3 MiB（单张与合计各一个） | 选图时前置拦 —— 撞上它不是一条错误，而是**整条连接被关掉** |

顺序：**先问宿主、再问管道**。前者说"这台电脑收不下这样的图"，后者说"这条连接塞不下"，
两句话不同，不该混成一句。

投影缺席（老连接器 / 换会话后新包未到）时**宿主那一条不生效**，靠 DSH 自己拒：
拒绝码（`IMAGES_TOO_LARGE` / `TOO_MANY_IMAGES`）在错误消息里，手机原样显示
（`发送失败：…`），**不翻译、不改写成自家文案**。

## 3. 明确不判的两条

`maxImagePixels` / `maxImageDimension` **只有宿主拒、没有前置判据**：
判它们要把字节解码成图（多一次真实解码），而默认部署下永远不是先撞上的那一条
（3 MiB 的通道预算先到）。字段照解析、判据留空 —— 不假装判了。

## 4. 下行：会话里的图片回看

事件 `content` 的图片块是 `{type:'image', attachment}`，其中引用形状是 DSH 的
`ImageAttachmentRef`（`packages/attachment/attachment/src/types.ts:11-32`）：
`{attachmentId, mediaType, bytes, width, height, name?, originalDimensions?}`。
App 解码为 `ImageAttachmentRef`，进入 `MessageItem.images` / `ToolCallItem.images`
（用户消息、助手消息、工具结果同一套）；无法识别的坏引用不丢块，只是不进 `images`。

### 连接器面（`attachment.read`，契约 §5.7）

- 请求：`{attachment: ImageAttachmentRef, profile?: 'thumb' | 'preview'}`（`profile` 缺省 `preview`）。
- 应答：`{image: {mediaType, data(base64), bytes, width, height}}`。
- 校验：`connector/src/dsh/attachments.ts` 逐字段校验引用与 `profile`；不 spread 宿主新字段。
- 压缩：**复用宿主 `readImageRequest`**（`packages/attachment/attachment/src/index.ts:277-289`，
  实现 `packages/attachment/attachment-local/src/request-image.ts:221-253`），连接器不引
  `sharp`、不重写编码；宿主自带确定性缩放、WebP/JPEG 压缩阶梯与磁盘缓存，小图不放大。

| 档位 | 长边 | 最大字节 | 目标字节 | 用途 |
|---|---|---|---|---|
| `thumb` | 480px | 256 KiB | 180 KiB | 消息气泡 / 工具卡缩略图 |
| `preview` | 1600px | 800 KiB | 512 KiB | 全屏 lightbox |

- 失败：宿主 `AttachmentError` 封闭码（`packages/attachment/attachment/src/error.ts:20-31`）
  统一抬成 `session/attachment-invalid`；未知错误原样重抛。
- 能力位：按 `caps.attachments` 挂（`connector/src/dsh/caps.ts` 的 `attachmentsAvailable`）。

### App 缓存与界面

- `AttachmentImageCache`（`app/lib/data/attachment_images.dart`）：每台电脑一个，随
  `AppModel` 创建 / 释放；按 `attachmentId + profile` 去重并发请求；LRU 最多 64 项 /
  24 MiB 内存，**不落盘**（断开重配后重新拉取）。`connector/unsupported` 显示
  「这台电脑的连接器版本较旧，不支持图片预览」；其余失败显示可点击重试的占位。
- 缩略图：单图按 `singleFit`（长边 240dp、比例夹在 0.25–4、不放大；照 DSH
  `packages/client/ui-attachment/src/MessageImage.tsx:31-48`）；多图 64×64 方块网格
  （工具卡用 `compact` 也按方块）。用户消息靠右、图片在文字上方；助手消息与工具卡靠左，
  图片在正文 / 面板下方。
- 全屏 lightbox：黑底，`PageView` 多图左右切换，`InteractiveViewer` 1–5 倍双指缩放；
  顶部显示名称与 `i / n`，左上关闭。
- 草稿附件：`DraftImageThumb` 28×28；坏 base64 退回占位图标。

## 5. 已知边界

- **选图器的 MIME 过滤是另一句**：系统选择器自己会挡掉不支持的格式，话术与本页的
  `mediaTypes` 判据可能有细微差别；**以宿主的 `mediaTypes` 为准**（它是权威）。
- **换会话的一瞬间**：`imageLimits` 属于会话投影，新包落地前为空 ⇒ 前置拦不生效。
- **压缩在两端**：手机侧由 `MainActivity.encodeForTransport` 在上行按需重编码；电脑侧由
  宿主 `readImageRequest` 按下行档位压缩。手机显示的是宿主压好的 `thumb` / `preview`，
  不是原图字节。
- **老连接器没有 `caps.attachments`**：事件里的图片引用仍可解析，缩略图会请求
  `attachment.read` 得到 `connector/unsupported` 并显示明确提示，不影响文字消息阅读。
- **坏 `name` / `originalDimensions`**：只置空展示信息，保留图片引用；坏
  `attachmentId` / `mediaType` / `bytes` / 宽高才整条不进 `images`。
