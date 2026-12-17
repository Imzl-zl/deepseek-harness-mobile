# Agent Note: 移动端界面减负、电脑切换前置、满载收敛与平板常驻分栏

Status: archived

> Superseded by `.agents/notes/implemented/2026-12-16-ui-redesign-v3-ocean-craft.md`（保留本篇已验证的对比度、触控热区、平板断点与单行统计工程底座，视觉基调与一级导航/会话面板由 v3 方案接替）。

## Problem

真机长期使用与全元素评审暴露出六个叠加问题，导致用户宁愿使用不便的远程桌面也不愿使用手机端：

1. **外壳过重且入口割裂**：聊天页顶部常驻 `DshSegmented`（`对话 | 轨迹`），挤压首屏；右侧面板只靠 `ui/edge_stick.dart` 的 `4×40` 非按钮小棒暗示，可发现性弱。
2. **多机切换入口过深**：`HostSessions` 池化与 `PairingStore` 分槽已经落地，但用户必须走「顶栏状态点 → 连接操作面板 → 切换电脑」三级路径，主屏看不出此刻在操作哪台电脑。
3. **平板未兑现常驻分栏**：`docs/design-and-tech-plan.md` §6 已写明大屏用永久抽屉，但 `chat_page.dart` 统一走 `Scaffold.drawer`，宽屏只是手机放大版。
4. **触控热区与对比度低于基线**：顶栏按钮/状态点 38×38、计数 chip 高 28dp、输入区图标 34–38dp，低于方案 §1 的 44pt/48dp 要求；浅色 `labelCaption`（`#ADB2B8`）在白底对比度仅 **2.13:1**，`labelTertiary`（`#81858C`）仅 **3.71:1**；轨迹泳道仅 6dp 高且缺少颜色图例。
5. **底部统计条横滑冲突且易“看似消失”**：三枚药丸合计 ~633dp，411dp 真机默认把上下文百分比挤到视口外，且左缘 64dp 与抽屉拖出区冲突；叠加 `session.projections` 在切会话瞬间置空及首轮解码前/全零隐藏，观感像数据丢失。
6. **消息流噪点高、满载易挤爆**：`上下文注入` 与常规工具步逐块撑高画面、轮次尾行折成两行；当 Ask 接管卡 + 目标条 + 排队条 + `_SubagentRunningLine` + 附件 + 输入卡同时出现时，390dp 屏的对话可见区被压到极限。

## Decision

在不另起视觉体系、严格遵守宿主语义与现有七层边界的前提下，对手机与平板 UI 做一次结构化减负与响应式重构：

1. **顶栏与工作区检查收口**：移除聊天页常驻 `DshSegmented`；轨迹并入右侧工作区检查面板（与子智能体 / 文件 / 任务同级），并在顶栏提供显式开关按钮（保留侧滑作为快捷手势）。
2. **电脑切换前置，手机与平板分治**：
   - 手机（`<768dp`）：顶栏标题下方以轻副标常驻显示「电脑名 · 线路/状态」，点击直接弹 `host_picker_sheet`；同时保留连接操作入口，维持「任意状态 ≤2 步到达重新配对」硬判据。
   - 平板（`≥768dp`）：新增 `ui/adaptive_shell.dart`（纯 `LayoutBuilder` 宽度判断），左侧常驻 `292dp` 导航栏承载「电脑列表 → 当前电脑工作区 → 会话」单一导航树（复用 `PairingStore.hosts()` 与 `HostSessions`，不造第二份真值），右侧为 `maxWidth: 720dp` 居中的纯净对话画布，**不在右侧重复放电脑选择器**。
3. **底部统计条去药丸化**：将 `DshStatsBar` 从三枚横滑药丸迁出重构为 `ui/stats_line.dart`——输入卡下方**一行居中无边框纯文字**（手机：`56 tok/s · 缓存 89% · ◔ 69%`；平板：完整 5 项），点击整行弹三合一详情 Sheet；同步核查 `session.projections` 在首轮落库与切会话时的刷新节流。
4. **满载底部预算收敛**：删掉底部与顶栏重复的 `_SubagentRunningLine`；当 Ask / 审批接管卡展开时，将 `GoalBar` + `QueueDock` 自动合并为一行可点开的摘要条（`ui/compact_dock_summary.dart`）；Ask 多题标签拆到标题下方独立横滑行，主体独立滚动、头与动作栏恒可见。
5. **消息流、轨迹与主题提质**：
   - `上下文注入` 与普通工具调用默认收进单行过程披露条（`ui/turn_process_disclosure.dart`），仅审批 / 提问 / 交付物保留独立卡片；轮次尾部收成严格单行。
   - 轨迹泳道由 `6dp → 10dp` 并补「模型 / 压缩 / 工具」色块图例，维持不横滑与过窄段合并规则。
   - 浅色 `labelCaption` 加深至 `#646B76`（≥4.5:1），校准 `labelTertiary` 与深色表面阶梯；字号收敛为 3 档（正文 15 / 界面 13.5 / 元数据 12 + `tabularFigures`）；可点图标热区统一 ≥44×44dp。
   - **轻液态玻璃严格限域**：仅用于悬浮顶栏、底部输入卡、接管卡与弹出 Sheet/右侧检查器；正文、代码块与会话树保持实色高对比。
6. **远程电脑边界**：另一台电脑远程操作复用官方 DSH Web（独立后续子系统），不混入本次 App UI 重构。

准入门槛（可机械判定）：

1. **尺寸棘轮只降不升**：新增组件一律独立成小文件，`node app/tools/verify-size.mjs` 全绿，且 `chat_page.dart`、`dsh_composer.dart`、`chat_turns.dart` 均不突破现有上限（并随迁出下调表值）。
2. **多端边界零违规**：`node app/tools/verify-platform-boundary.mjs` 与 `node app/tools/verify-rpc-single-caller.mjs` 全绿，平板适配只用 `LayoutBuilder` 宽度判断，零 `Platform.*` / `Icons.*` 违例。
3. **无溢出与对比度达标**：360×640 / 390×844 / 411×915 手机满载叠加 + 键盘弹起（`FakeViewPadding`）及 768×1024 / 1194×834 平板分栏均 `tester.takeException() == null`；浅/深色 `labelCaption` 与正文对底色对比度单测均 ≥4.5:1。
4. **硬规则守恒**：输入区三条硬规则（内部附件轨 / 文字独占一行 / 左组 `＋·权限·模型·独立思考等级` + 右组仅发送）、选择列表两列结构（`[名称/标签组] [恒占位勾]`）、授权矩阵 18 项（`verify-authz.mjs`）全部保持通过。
5. **全量门禁全绿**：`dart format --set-exit-if-changed`、`dart analyze --fatal-infos`、`flutter test`、`verify-icons.cjs`、`verify-proto.mjs` 全部通过。

## Alternatives considered

1. **全 App 全面改用液态玻璃（包含消息气泡、工具卡、侧栏列表）**
   - 最强的理由：视觉辨识度高、迎合近期流行趋势，整体材质感最强。
   - 为何被否：半透明模糊叠加滚动正文与代码块会破坏文字对比稳定性，且 `BackdropFilter` 的 GPU 代价与面积成正比，在长列表每帧重绘会直接拖垮 60/120fps 流畅度（`app/lib/ui/dsh_glass.dart` 已有实测约束）。只给固定悬浮外壳用轻玻璃可兼得通透与可读。
2. **在手机对话页顶部常驻一张独立的「当前电脑卡片」**
   - 最强的理由：电脑名称、在线状态与线路延迟最醒目，点击区域最大，几乎零学习成本。
   - 为何被否：在 390×844 手机屏上，独立电脑卡再叠加顶栏、Ask 接管卡、目标条、排队条、输入卡与键盘时，会把对话流压缩到几乎不可读；改为标题下方轻副标点击区，不额外占高即可实现同等可见性与一键切换。
3. **保留聊天页常驻 `[对话 | 轨迹]` 分段条与底部 3 枚横滑统计药丸，仅微调配色与字号**
   - 最强的理由：改动面最小，无需调整现有测试断言与 `mock/proto/` 结构。
   - 为何被否：实测三枚药丸缩字号后仍超 560dp，无法消除 411dp 手机上的横向遮挡和与左缘 64dp 抽屉手势的冲突；常驻低频轨迹分段条也持续吃掉 ~46dp 首屏高度，属于结构性负担而非配色问题。
4. **引入第三方自适应脚手架包（如 `flutter_adaptive_scaffold`）或第二套 UI 组件库实现平板分栏**
   - 最强的理由：减少手写响应式外壳代码，自带断点与导航轨道组件。
   - 为何被否：`flutter_adaptive_scaffold` 已于 2025-05 停更并标记 discontinued（`docs/subsystems/app-platform-boundaries.md` §3.2），且引入第二套组件库会引入冗余依赖、破坏 DSH token 单一真值与鸿蒙 3.41 线兼容；用原生 `LayoutBuilder` 写独立 `adaptive_shell.dart` 只需百余行且三端同构。
5. **在本次重构中顺手把 App 编译成桌面网页版替代远程电脑**
   - 最强的理由：Flutter Web 一份代码顺带多出一个浏览器入口。
   - 为何被否：桌面端已有完整成熟的官方 DSH Web，在电脑上用一套移动端 UI 反而增加学习成本且缺桌面原生面板；另一台电脑远程应直接打开主机完整官方 DSH Web，归入独立通道子系统，不拖慢本次手机/平板重构。

## Consequences

- 收益：
  - 手机首屏释放顶部 ~46dp 高度，电脑切换从 3 步缩短为 1 步，底部统计不再横滑、不再与左滑抽屉打架；
  - 平板首次真正兑现常驻双栏与限宽阅读画布；
  - 浅/深色对比度、触控热区、消息阅读节奏、轨迹可读性与满载防溢出全部一次收口；
  - 借新增小文件把 `chat_page.dart`、`dsh_composer.dart`、`chat_turns.dart` 三个超标热点同步瘦身。
- 代价：
  - 需先修订 `docs/design-and-tech-plan.md` 与 4 份专项文档，并同步更新 `mock/proto/` 金样及一批既有布局断言（`stats_bar_layout_test.dart`、`topbar_chips_test.dart`、`composer_layout_test.dart`、`widget_test.dart`）；
  - 聊天页移除常驻轨迹分段后，看轨迹从“点顶部 tab”变为“点顶栏右面板按钮 → 轨迹”，多一跳（换取日常对话首屏干净）；
  - 悬浮顶栏与输入卡引入常驻轻模糊，需在真机实测验证滚动帧率并在性能异常时允许降级为高不透明度纯色。
- **落地时将被取代的旧决策笔记**（代码合入对应 Phase 时，旧篇结论不改，标注被本篇取代后移入 `.agents/notes/archived/`）：
  - `2026-10-17-topbar-single-row-and-stats-scroll.md`（统计条单行横滚方案被单行纯文字取代）
  - `2026-10-19-usage-to-drawer-and-wider-edge-drag.md`（左缘 64px 避让统计条横滑的前提消失）
  - `2026-10-25-bottom-budget-and-takeover-card.md`（扩展为含满载 Dock 折叠规则的新预算）
  - `2026-11-04-floating-dock-over-wallpaper.md`（统计条药丸形态更新为纯文字行）
