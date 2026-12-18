# dsh-mobile 项目状态

> 正式契约在 [docs](<docs/architecture.md>)；因果在决策笔记；稳定命令在 [tools](<tools.md>)。

## 图片预览 / HTML 预览 / 同机重扫（2026-12-17 · v0.2.28 已发布）

- **会话图片回看与两端压缩**：连接器新增只读 `attachment.read`（方法面 58 / 实现 56，按 `caps.attachments` 挂），复用宿主 `readImageRequest` 压 `thumb`（480px / 256 KiB 上限 / 180 KiB 目标）与 `preview`（1600px / 800 KiB 上限 / 512 KiB 目标）；App 解码 `ImageAttachmentRef` 进 `MessageItem.images` / `ToolCallItem.images`，`AttachmentImageCache` 按 `attachmentId + profile` 去重并做 64 项 / 24 MiB 内存 LRU，消息 / 助手 / 工具卡显示缩略图与全屏 lightbox，草稿附件显示 28dp 缩略图；`MainActivity.encodeForTransport` 上 >300 KiB 图片重编码（≤1600px、目标 384 KiB、硬上限 1536 KiB；png/webp 走 WebP 保透明，其余 JPEG）。
- **HTML 沙箱预览**：Android 原生 `WebView` 平台视图 `dsh-html-view`（`DshHtmlView.kt`）离线沙箱（禁 `http/https/file/content` 请求、禁导航、禁文件访问；允许内联 CSS/JS 与 `data:`）；Markdown ` ```html ` / ` ```htm ` 代码块加「预览」按钮，文件页 `.html` / `.htm` 默认「预览 / 源码」切换；非 Android 明示仅 Android 支持。
- **同机换 WiFi 扫码更新直连**：连接操作面板「扫码更新直连」、连接方式页「扫码更新局域网地址」、电脑 Tab「扫码直连」进同一配对页且不清凭据；`pairingEndpointsForPair` 新直连在前、中转其次，按 URL 去重保留手填地址（换电脑不继承）。
- **连接操作弹框 v3 重构**：`dsh_popover.dart` 22dp 轻玻璃壳 + `connection_actions_sheet.dart` 状态横幅 / 分组动作卡 / 危险色 / 玻璃底部 sheet，保留既有锚点与回调测试口径。
- **文档与笔记**：`docs/subsystems/attachments.md`、`docs/subsystems/html-preview.md`、`files-page.md`、`tool-views.md`、`pairing-v2.md`、`remote-channel.md` §5.7 已同步；决策笔记 3 篇（`2026-12-17-image-and-html-preview.md`、`2026-12-17-same-host-rescan-direct.md`、`2026-12-17-connection-sheet-v3-refactor.md`）。

## 全端 UI 重构 v3 · Crisp Ocean Craft（2026-12-16 · v0.2.28 已发布）

- **全端落地（手机 `<768dp` + 平板 `≥768dp` + 电脑端 `connector/client.js`）**：主题与轻玻璃、手机 3 Tab 壳 / 平板 `296dp` 双栏、首页项目 / 动态双视图、对话页悬浮输入卡 + 统一会话面板 Sheet、二级页卡片规范、电脑端插件弹框圆角轻玻璃均已落地。
- 决策笔记：[2026-12-16-ui-redesign-v3-ocean-craft.md](<.agents/notes/implemented/2026-12-16-ui-redesign-v3-ocean-craft.md>)，旧提案已归档。

## Connector DSH 0.3 线适配（2026-12-18 · Connector 0.1.38 已发布）

- `connector/` 构建基线升至 `0.3.0-rc.3`，`engines.dsh` 与 DSH peer range 为 `>=0.3.0-rc.1 <0.4.0-0`，移除 `0.2.2-rc.5` 兼容分支。
- 适配层的会话历史入口改走 `SessionController.events`（`page` 是废弃别名，DSH master 已删）；会话面探针的方法集改为从适配层源码抽取，宿主机版本矩阵补 `0.3.0-rc.4`。
- 取舍见 [2026-12-17-connector-dsh-03-semver-range.md](<.agents/notes/implemented/2026-12-17-connector-dsh-03-semver-range.md>)。
- 本次改动见 [2026-12-18-host-history-entrypoint-events.md](<.agents/notes/implemented/2026-12-18-host-history-entrypoint-events.md>)。

## 最近线上基线（2026-12-18 · App 0.2.28 / Connector 0.1.38 已发布）

- Connector `0.1.38`（2026-12-18，仅插件、App 不变）：标签 `connector-v0.1.38`，npm `latest` 已指向它，OIDC 可信发布带 provenance（sigstore `logIndex 4464432706`）；提交 `ab09771`，npm 发布 [50288645735](https://github.com/Imzl-zl/deepseek-harness-mobile/actions/runs/50288645735)、main CI [50288620851](https://github.com/Imzl-zl/deepseek-harness-mobile/actions/runs/50288620851) 全绿。
- [v0.2.28](https://github.com/Imzl-zl/deepseek-harness-mobile/releases/tag/v0.2.28)（Latest）已发布：3 架构 APK + `dsh-mobile-connector-0.1.37.tgz`；npm `dsh-mobile-connector@0.1.37` 已切到 `latest`；来源提交 `41a2a8fe248ec71f305f2831b4591bdb7dcbea47`。
- main CI [50087700686](https://github.com/Imzl-zl/deepseek-harness-mobile/actions/runs/50087700686)、发行构建 [50089323999](https://github.com/Imzl-zl/deepseek-harness-mobile/actions/runs/50089323999)、npm 发布 [50089324158](https://github.com/Imzl-zl/deepseek-harness-mobile/actions/runs/50089324158) 全部成功。
- 上一版 `v0.2.27` / Connector `0.1.35`（DSH 0.2.2 线用户停留在此，见 [cookbook/release.md](docs/cookbook/release.md)）。
- 线上中转（华为云 `hcss-ecs-f669`，`/opt/dsh-mobile`）已同步到 `3236031` 并重建重启 `relay-relay-1`：镜像 `a55743e`，`healthy`，摘要表 67 条 / 账号 70 个；公网 `https://dsh.0t0.me/` 302、`/admin/api/state` 401 正常。

## 验证证据（2026-12-17/18 实测）

- SDK：`Flutter 3.41.9 stable` / `Dart 3.11.5`。
- App：`dart format --output=none --set-exit-if-changed` 471 文件 0 变化、`dart analyze --fatal-infos lib test integration_test` 0 问题、`flutter test` **2156/2156** 全绿。
- 静态守卫：`verify-platform-boundary.mjs` **1155 项**、`verify-size.mjs`（251 文件 / 626 类 / 15+4 预算）、`verify-rpc-single-caller.mjs` 0 越界、`verify-icons.cjs` 100 图标、`verify-tool-paths.mjs` 27 脚本全绿。
- Connector：`tsc --noEmit`、`pnpm build`、`pnpm test` **1000/1000** 全绿（fixtures 454 / 向量 49 / P2P 向量 42 一致）。
- 宿主兼容探针（2026-12-18）：`verify-host-compat.mjs` 在隔离目录装 4 版真实 DSH npm 包（`0.3.0-rc.1`–`rc.4`），`evaluatePluginCompatibility` 逐版接受本产物 manifest、`SessionController` 的 11 个方法逐版存在（`events` 在列），全绿。
- 发布（2026-12-17）：`v0.2.28` Release（Latest）4 个资产已上传（`dsh-mobile-connector-0.1.37.tgz` 228,039 B + arm64/armeabi-v7a/x86_64 三架构 APK）；npm `dsh-mobile-connector@0.1.37` 已为 `latest`；main CI 50087700686、release 50089323999、publish-connector 50089324158 全绿。
- Android：`flutter build apk --debug` 与 `--release` 均成功（含 `DshHtmlView.kt` / `MainActivity.kt` 编译）；本机 release 签名 APK 证书 `CN=dsh-mobile`（SHA-256 `c0a552257833d3d1f0b7ae9da94885e783f7fb361646390d39d8b6172519acdb`），真机 `d61cf622` 用 `adb install -r -d` 原地覆盖成功，`firstInstallTime` 保持 `2026-12-17 09:57:57`（配对凭据保留）。
- 隔离 DSH：`dsh --profile web --no-open` 已重启并加载新连接器（直连 8790 / DSH 3080 / 中转 8787 在听）；web 入口 `http://127.0.0.1:3080/`（一次性 token 见启动日志）。

## 下一步

- 真机验收已装上的 v0.2.28：会话图片缩略图 / 全屏预览与两端压缩、HTML 代码块与文件页预览、换 WiFi 后「扫码更新直连」入口、连接弹框观感；后续问题按新版本继续跟进。
