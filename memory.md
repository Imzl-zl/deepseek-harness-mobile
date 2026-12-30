# dsh-mobile 项目状态

> 正式契约在 [docs](<docs/architecture.md>)；项目决策与因果在 [ADR](<docs/adr/0001-adopt-numbered-adr-library.md>)；稳定命令在 [tools](<tools.md>)。

## 协作文档迁移（2026-12-21）

- 项目决策统一迁入 `docs/adr/`，共 414 篇，编号 `0001`–`0414`；迁移决定见 [ADR-0001](<docs/adr/0001-adopt-numbered-adr-library.md>)。
- 413 篇旧决定按原日期与原路径顺序迁入 ADR；39 篇非决定记录迁到 `memory/archive/2026-12-legacy-notes/`；迁移前 30 篇 `.agents/notes/archived/` 原地冻结。
- 业务代码、测试和冻结原文保持不变；旧路径共留下 283 个仅含新址的跳转，其中 282 个由现存引用触发，另 1 个保留本次 Matt setup 记录的旧地址。迁移未解析的 9 条引用均为迁移前已存在的历史断链，其中 1 条是未合入当前主线的 IME 记录，1 条只在冻结原文中指向旧的 wire 设计稿路径。
- Matt 配置保留在 `docs/agents/issue-tracker.md`、`docs/agents/triage-labels.md`、`docs/agents/domain.md` 与 `CLAUDE.md`；领域文档为单上下文，决策库为 `docs/adr/`。

## 最近产品基线（2026-12-28）

- App `0.2.30` 与 Connector `0.1.40` 发布：标签 `v0.2.30` / `connector-v0.1.40`；`main` 同时包含此前已发布的
  `feat/dsh-plugin-center`（`v0.2.29` / `connector-v0.1.39`）历史，功能不丢失。
- 本批包含 DSH 0.4 RC1 的任务可见性与 `description` 透传、工作区文件面的绝对 `WorkspaceLocation` 迁移、
  四个 `workspace-file/*` 错误码与宿主探针/文档；插件中心、forge 徽标、Android 键盘让位随 `0.1.39` 保留。
- 上一基线 `0.2.29` / `0.1.39` 的发布与实现细节归档在 [memory/archive/2026-12.md](<memory/archive/2026-12.md>)。
- 线上中转（华为云，`dsh.0t0.me`）仍为 `3236031`；本批 `relay/` 无代码变更，无需升级。

## 当前能力（2026-12-28）

- 插件中心第一竖切：官方内置配置显式 registry（Agent Loop / Shell / Subagent）、官方可选 bundle 启停、三段「已安装」IA + 统一详情页；见 [ADR-0415](<docs/adr/0415-plugin-center-vertical-slice.md>) 与 [capability matrix](<docs/plugin-center-capability-matrix.md>)。
- 会话行 forge 徽标：白名单 8 键（`forgeWorktree`（rc.4/rc.5）+ `sessionWorktree`（0.4.0+）+ `forgeChangeRequests`）、`connector/src/dsh/forge.ts` 懒订阅 `forgePanel.changeRequestStates` 并在 `session.list` 按当页未 `dismissed` URL 附带 `forgeChangeRequestStates`、App 首页与抽屉行尾渲染 `DshIcon('branch')` 与 6 态 `ChangeRequestGlyph`（带中文无障碍名）；适配器 `dispose()` 由 `start-transport` 的 abort / `undo()` 收口，流异常退出清空并通知刷新；见 [ADR-0416](<docs/adr/0416-session-row-forge-badges.md>) 与 [ADR-0418](<docs/adr/0418-connector-dsh-040-compat.md>)。
- 电脑端「手机」弹框改挂 root 级 `shell.overlay`（`main` 同 id 保留兜底），点关闭不再卸载/重挂会话；概览新增只读 P2P 状态行（`auto` 且未关 / 已关闭 / 仅自动模式生效）；见 [ADR-0420](<docs/adr/0420-dialog-lives-in-shell-overlay.md>)。
- 手机清单区分在线连接与有效配对记录，标出待替换身份，默认设备名用安装码前缀区分；P2P 状态拆成配置 / 尝试 / 换腿 / 当前链路，切到 `auto` 即补判、失败可在不掉中转时手动重试；adopt 换腿必然的 `closed` 不清周期门闩，失败路径释放 UDP socket，连接摘要所有入口共用同一映射；超时诊断不猜 NAT 类型，未把同网换腿测试夸成跨 NAT 验收。见 [ADR-0421](<docs/adr/0421-pairing-ledger-and-p2p-feedback.md>)。
- DSH 版本线：当前 connector `0.1.40` 的 `engines.dsh` 与 DSH peer 为 `>=0.4.0-rc.1 <0.5.0-0`，devDeps 基线
  `0.4.0-rc.1`（Cordis `4.3.0` / Schemastery `3.21.0`）；`verify-host-compat.mjs` 通过真实 `0.4.0-rc.1` / `rc.2`
  包边界（Session/Workspace/Subagent/Job 控制器、模型目录、投影与 `WorkspaceFiles` 绝对 `WorkspaceLocation`
  类型声明）。已发布 `0.1.39` 继续服务 DSH `0.3.0-rc.4+` 与 `0.4.0-alpha.1`（真实宿主探针覆盖 rc.4 / rc.5 /
  0.4.0-alpha.1，仍保留 worktree 双键兼容），见 [ADR-0419](<docs/adr/0419-connector-dsh-04-rc1.md>) 与
  [ADR-0418](<docs/adr/0418-connector-dsh-040-compat.md>)。
- 键盘遮挡修复：Android 15/16 上引擎不报 `MediaQuery.viewInsets`；原生 `dsh/ime` 通道量 `WindowInsetsCompat.Type.ime()`，根部 `ImeInsetMediaQuery`（`nativeBottom` 由 `main.dart` 注入）取 `max(引擎, 原生)` 并重算 `padding.bottom`；同批修底部 sheet（`isScrollControlled` + 键盘让位）、消息/首页/抽屉列表 `onDrag` 收键盘、抽屉列表底部让位、安装插件与编辑排队消息对话框 `scrollable`；见 [ADR-0417](<docs/adr/0417-android-ime-inset-and-keyboard-layout.md>)。真机 v0.2.28-v7（2039）验证：键盘 921px 时输入框 `EditText` 抬到 y=1125–1233（键盘上沿 1479）、输入 `ime-v7-check` 可见、返回收键盘回 y=2004；v6 已验证底部 sheet 末行可滚到 1437。
- 契约方法面 60（`METHODS` 61）、线上金样 52；`caps.pluginConfigs` 为独立能力位。验证：connector **1019**、
  Flutter **2197**、平台边界 1227、尺寸预算 / RPC 单调用者门禁全绿。
- 真实宿主 e2e（隔离 `DSH_HOME` + `npx @deepseek-ai/dsh@0.4.0-rc.1` web + 手机 `0.2.28-v7` 局域网直连）：
  文件页根目录、`README.md`、嵌套中文 `docs/说明.txt` 与二进制 `not-text` 中文提示都正常；
  `job.list` 调用成功但隔离工作区无任务，任务 `description` / attached 显示未在真机触发。
- 未做：插件市场 / 发现、升级、on-demand 安装、Web Search/Fetch 与 CUA 页面、第三方 volatile 通用表单（仓库尚无实现）、
  PR/worktree 悬停卡与详情 sheet、浏览器面板、0.4 的 `session/resumeQueue` 等新方法；输入法逐帧跟手动画
  （原生只在起止帧上报）；待发布的 v0.2.30 APK 未在真机安装，0.4.0-rc.1 上的任务行实机验收仍缺。

## 验证与发布（2026-12-28）

- Connector：`tsc --noEmit`、`pnpm build`、`pnpm test` **1019/1019**；`verify-host-compat.mjs` 真实 `0.4.0-rc.1` / `rc.2`
  包边界 **PASS**。
- App：`dart analyze --fatal-infos lib test integration_test` 无问题，`flutter test --no-pub --timeout 60s`
  **2197/2197**；平台边界 1227、尺寸 / 工具路径门禁全绿。
- protocol/relay：fixtures 454、loopback 26、向量 49、P2P 向量 42；relay typecheck + **196** 测试。
- 发布：`v0.2.30` Release（Latest）资产 4 个：`dsh-mobile-connector-0.1.40.tgz` 234,054 B +
  arm64 29,277,628 B / armeabi-v7a 25,622,572 B / x86_64 31,767,994 B；npm `dsh-mobile-connector@0.1.40`
  已为 `latest`（`engines.dsh >=0.4.0-rc.1 <0.5.0-0`）；main CI [52257275066](https://github.com/Imzl-zl/deepseek-harness-mobile/actions/runs/52257275066)、
  Release [52257285072](https://github.com/Imzl-zl/deepseek-harness-mobile/actions/runs/52257285072)、
  npm 发布 [52257285031](https://github.com/Imzl-zl/deepseek-harness-mobile/actions/runs/52257285031) 成功
  （同提交 `v0.2.30` 触发的重复 publish run 首次因 npm 传播延迟超 30s 失败，重跑 [52257285063](https://github.com/Imzl-zl/deepseek-harness-mobile/actions/runs/52257285063) 成功跳过）。

## 下一步

- 装 v0.2.30 APK 做真机验收（尤其是 `description` 任务行与 0.4.0-rc.1 宿主全链路）；
  v0.2.28-v7 旧包已验证连接器文件页。
- 需要时评估 `session/resumeQueue` 等 0.4 新方法是否进下一片。
