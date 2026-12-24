# dsh-mobile 项目状态

> 正式契约在 [docs](<docs/architecture.md>)；项目决策与因果在 [ADR](<docs/adr/0001-adopt-numbered-adr-library.md>)；稳定命令在 [tools](<tools.md>)。

## 协作文档迁移（2026-12-21）

- 项目决策统一迁入 `docs/adr/`，共 414 篇，编号 `0001`–`0414`；迁移决定见 [ADR-0001](<docs/adr/0001-adopt-numbered-adr-library.md>)。
- 413 篇旧决定按原日期与原路径顺序迁入 ADR；39 篇非决定记录迁到 `memory/archive/2026-12-legacy-notes/`；迁移前 30 篇 `.agents/notes/archived/` 原地冻结。
- 业务代码、测试和冻结原文保持不变；旧路径共留下 283 个仅含新址的跳转，其中 282 个由现存引用触发，另 1 个保留本次 Matt setup 记录的旧地址。迁移未解析的 9 条引用均为迁移前已存在的历史断链，其中 1 条是未合入当前主线的 IME 记录，1 条只在冻结原文中指向旧的 wire 设计稿路径。
- Matt 配置保留在 `docs/agents/issue-tracker.md`、`docs/agents/triage-labels.md`、`docs/agents/domain.md` 与 `CLAUDE.md`；领域文档为单上下文，决策库为 `docs/adr/`。

## 最近产品基线（2026-12-25）

- App `0.2.29` 与 Connector `0.1.39` 发布：`feat/dsh-plugin-center` 合入 `main`（标签 `v0.2.29` / `connector-v0.1.39`）。
  本批包含插件中心第一竖切、会话行 forge 徽标、Android 键盘让位修复与 DSH 0.3.0-rc.4+/0.4.0 线适配。
- 上一基线 `0.2.28` / `0.1.38` 的发布与实现细节归档在 [memory/archive/2026-12.md](<memory/archive/2026-12.md>)。

## 当前能力（2026-12-25）

- 插件中心第一竖切：官方内置配置显式 registry（Agent Loop / Shell / Subagent）、官方可选 bundle 启停、三段「已安装」IA + 统一详情页；见 [ADR-0415](<docs/adr/0415-plugin-center-vertical-slice.md>) 与 [capability matrix](<docs/plugin-center-capability-matrix.md>)。
- 会话行 forge 徽标：白名单 8 键（`forgeWorktree`（rc.4/rc.5）+ `sessionWorktree`（0.4.0+）+ `forgeChangeRequests`）、`connector/src/dsh/forge.ts` 懒订阅 `forgePanel.changeRequestStates` 并在 `session.list` 按当页未 `dismissed` URL 附带 `forgeChangeRequestStates`、App 首页与抽屉行尾渲染 `DshIcon('branch')` 与 6 态 `ChangeRequestGlyph`（带中文无障碍名）；适配器 `dispose()` 由 `start-transport` 的 abort / `undo()` 收口，流异常退出清空并通知刷新；见 [ADR-0416](<docs/adr/0416-session-row-forge-badges.md>) 与 [ADR-0418](<docs/adr/0418-connector-dsh-040-compat.md>)。
- DSH 版本线：connector `0.1.39` 的 `engines.dsh` 与 DSH peer 为 `>=0.3.0-rc.4 <0.5.0-0`，devDeps 基线 `0.4.0-alpha.1`；`verify-host-compat.mjs` 覆盖 rc.4 / rc.5 / 0.4.0-alpha.1 的准入、Session/Workspace/Subagent 控制器、模型目录与投影；`verify-forge-host.mjs` / `verify-plugin-center-host.mjs` 在 rc.5 与 0.4.0-alpha.1 真实宿主上均通过（0.4.0 的官方 bundle 表 28 / 20 / 18）。
- 键盘遮挡修复：Android 15/16 上引擎不报 `MediaQuery.viewInsets`；原生 `dsh/ime` 通道量 `WindowInsetsCompat.Type.ime()`，根部 `ImeInsetMediaQuery`（`nativeBottom` 由 `main.dart` 注入）取 `max(引擎, 原生)` 并重算 `padding.bottom`；同批修底部 sheet（`isScrollControlled` + 键盘让位）、消息/首页/抽屉列表 `onDrag` 收键盘、抽屉列表底部让位、安装插件与编辑排队消息对话框 `scrollable`；见 [ADR-0417](<docs/adr/0417-android-ime-inset-and-keyboard-layout.md>)。真机 v0.2.28-v7（2039）验证：键盘 921px 时输入框 `EditText` 抬到 y=1125–1233（键盘上沿 1479）、输入 `ime-v7-check` 可见、返回收键盘回 y=2004；v6 已验证底部 sheet 末行可滚到 1437。
- 契约方法面 60（`METHODS` 61）、线上金样 52；`caps.pluginConfigs` 为独立能力位。验证：connector 1012、Flutter 2186、平台边界 1218、尺寸/图标/RPC 单调用者门禁全绿。
- 未做：插件市场 / 发现、升级、on-demand 安装、Web Search/Fetch 与 CUA 页面、第三方 volatile 通用表单（仓库尚无实现）、PR/worktree 悬停卡与详情 sheet、浏览器面板、0.4.0 的 `session/resumeQueue` 等新方法；输入法逐帧跟手动画（原生只在起止帧上报）；0.4.0 宿主上的手机端 E2EE 全链路未跑。

## 下一步

- 真机验收 v0.2.29：会话图片缩略图 / 全屏预览、HTML 代码块与文件页预览、换 WiFi 后「扫码更新直连」入口、连接弹框观感；后续问题按新版本跟进。
- 需要时在 0.4.0 宿主上配一台真机跑 E2EE 全链路，并评估 `session/resumeQueue` 等 0.4.0 新方法是否进下一片。
