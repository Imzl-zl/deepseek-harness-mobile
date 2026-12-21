# Agent Note: 顶栏减负、电脑切换前置与单行统计行（Phase 2）

Status: implemented
Date: 2026-12-13

## Problem

Phase 2 要治的是三件互相叠加的事，都在真机上量过：

1. **顶栏在收低频成本、却没表达高频事实**：聊天页顶部常驻 `DshSegmented`（对话 / 轨迹），
   46dp 的首屏高度换给一个低频面；而"我现在操作的是哪台电脑"在主屏**没有任何一处说出来**，
   切电脑要走「状态点 → 连接面板 → 切换电脑」三级。右抽屉也只有右缘那条 `4×40` 的非按钮小棒棒
   暗示（可发现性弱）。
2. **统计条横滑，第三项没滑之前看不见**：三枚药丸合计 **632.6dp**，411.4dp 真机的可用宽度只有
   **391.4dp**；横滚"滑得到"但看不见，还与左缘 `min(28%, 64px)` 的抽屉拖出区抢手势。
3. **"长时间无统计"**：`sessionStats` / `tokenUsage` / `contextPressure` 三份投影在宿主侧
   都在 `assistant/message` 上 fold（`session-stats/src/projection.ts:139-159`、
   `token-meter/src/usage-projection.ts:116-142,172-201`），而手机这条通道只有冷读 ——
   原来只在 `turn/end` 重读，一个跑二十分钟的轮次里统计行**一直是空的**。

## Decision

1. **撤掉聊天页常驻分段**：轨迹**只**从工作区检查器进。为此在 Phase 2 就把 `SidePanel.trajectory`
   接进右抽屉（`side_panel_visibility.dart` 的 `hasSession` 判据：没会话 / blank 就没有这一页），
   视觉升级（10dp 泳道 + 图例）仍留给 Phase 3。
2. **标题下加轻副标**：`电脑名 · 状态`，整块 ≥44dp 可点，一步开切电脑 Sheet。
   两段各有唯一真值源：名字用 `AppModel.hostName`（电脑自报，读不到就**只说状态**，不编名字），
   状态词用 `model/chat_item.dart` 的 `connectionLabel`（全仓唯一一套说法）。
3. **右侧补显式工作区检查按钮**：`DshAppBarButton(icon: 'panelLeft', mirrorX: true)` ——
   DSH 的 `ExpandButton` 就是左侧栏图标的镜像（`ui-sidebar-right/src/client/shell/ExpandButton.tsx:13-14`），
   图标集里只有 `panelLeft`，镜像它**不新增字形**。手势仍留着当快捷入口。
4. **连接状态点保留**：「任意连接状态 ≤2 步到重新配对」这条硬判据挂在它身上
   （`widget_test.dart` 的议题 3 用例），不为了顶栏少一枚按钮把它合进副标。
5. **统计条改一行居中纯文字**（新建 `ui/stats_line.dart`）：手机显示 `速度 · 缓存命中 · 上下文占比`，
   「简洁」档再少一项（只留速度 + 缓存命中，照 Web compact 的同一个门）；点整行开**一张三合一
   Sheet**（会话统计 / Token 用量 / 上下文三段条），`dsh_composer.dart` 只留输入控件。
6. **`assistant/message` 落库即重读投影**（当前会话，与 `turn/end` 并存）：宿主侧这三份投影本来
   每步都变，手机这条通道只缺冷读 —— 补读是**补通道**，不是替宿主做决定；合并闸仍是
   `ProjectionCoalescer`（在飞不并发、攒一次）。
7. **尺寸棘轮同步收紧**（迁出就下调）：`chat_page.dart` 4450 → 4250、`dsh_composer.dart` 1900 → 1700、
   `side_pane.dart` 982 → 900（同时把两段式停止键抽去 `ui/side_stop_button.dart`）、
   `ChatPageState` 65 → 61。
8. **原型同步**（`mock/proto/`）：顶栏（标题块 + 检查按钮 + 去常驻分段）、统计行、
   三合一 sheet；轨迹页整段删除 —— 原型只同步检查器壳，不接轨迹内容。

## Alternatives considered

1. **保留「对话 / 轨迹」分段条，只把字号与高度调小**
   - 最强理由：零结构风险 —— 现有断言、原型、持久化的页签状态都不用动。
   - 为何被否：46dp 是结构性成本而不是配色问题，而轨迹是低频面；挪进检查器后首屏干净、
     入口仍然显式（顶栏那枚按钮）。
2. **副标只做展示，切电脑仍走「状态点 → 连接面板 → 切换电脑」**
   - 最强理由：顶栏不多一枚按钮，改动面最小，也不碰任何既有判据。
   - 为何被否：主屏看不出"在操作哪台电脑"正是方案 Problem 2，三级路径就是这次要收掉的东西；
     副标点一下一步到切电脑 Sheet 才是它存在的理由。
3. **把状态点并进副标（顶栏少一枚 44dp），副标点开连接面板 —— 面板首行已经是「切换电脑」**
   - 最强理由：少一枚按钮且所有出口都在，设计基线 §3.1 也给了这个备选；视觉上顶栏只出现一次
     连接状态。
   - 为何被否：那要**两次**点击才真正切过去，与"点击直达切电脑 Sheet"冲突；而「任意状态 ≤2 步
     到重新配对」的现有判据就挂在状态点上（点它 → 面板里点重新配对），合并之后这条路径要么变 3 步
     要么得另立判据 —— 为省一枚按钮改掉一条硬判据不划算。代价是顶栏有 6 个槽位（记在下方）。
4. **统计条继续横滑药丸，只缩字号 / 间距**
   - 最强理由：不动 `stats_bar_layout_test.dart`、不动原型，改动最小。
   - 为何被否：实测缩字号只能省约 47dp（11 → 10px 全做完仍要 566dp），填不平 237dp 的缺口；
     而且横滚与左缘拖出区抢手势这件事不会因为字号变小而消失。
5. **严格照手册排期，把轨迹页签留到 Phase 3 再接**
   - 最强理由：本阶段改动面最小，Phase 3 本来就要重排页签顺序（子智能体 / 轨迹 / 文件 / 任务）。
   - 为何被否：分段条一撤，轨迹就**没有任何入口**（它读的是当前会话的事件流，不存在第二个面），
     用户看到的是"功能消失"而不是"入口挪了"。所以页签现在接进来，视觉升级留到 Phase 3。
6. **`assistant/message` 不补读，继续等 `turn/end`**
   - 最强理由：少一次往返（投影包几十 KB，含轨迹段）。
   - 为何被否：真机上一轮二十分钟里 `turn/end` 一次都不来，统计行整轮空白；而宿主那边这三份
     投影本来就每步都变。合并闸已经保证"在飞不并发"，一步一次不会打出一串往返。

## Consequences

- **收益**：首屏多出 46dp；切电脑从 3 步变 1 步；统计行在 360 / 390 / 411dp 一屏看全、零横滑、
  不再与左手势抢；右抽屉有显式按钮（右缘手势仍然在）；轨迹不再依赖持久化的页签状态；
  统计要等整轮结束才出现的那个"空白期"消失。
- **代价**：
  - 顶栏变成 6 个槽位（☰ / 标题块 / 计数 chip / 状态点 / 工作区检查 / ＋），360dp 上标题块被压到
    约 56dp 宽（两行都走省略号，不溢出）；
  - 统计行命中区 **32dp**（低于 44 的触控基准）—— 这是"不得超过旧药丸条 36px 的底部预算"的直接
    结果，整行可点、宽度撑满，记在这里而不是悄悄放宽预算；
  - `host.session_view` 的**持久化面仍在**（`AppModel.setView` / `UiState.viewOf`），但聊天页不再
    消费它：盘上留着 `trajectory` 也只是个无害旧值（`ui_state_wiring_test.dart` 钉住"页面恒为
    对话"）。Phase 3 决定检查器页签要不要复用它；
  - 原型顶栏的副标点开的是**连接面板**而不是切电脑 Sheet —— 原型没有配对 / 切电脑面
    （`AGENTS.md` 的基线划分），这一处是**有意的基线差异**，已在 HTML 注释里写明；
  - 三合一 sheet 的演示数值与统计行对齐过一轮（缓存命中 96%、上下文 340K/1M），
    原型里不再有两套假数字。
- **被替代的旧笔记**（结论不改，已 `git mv` 到 `archived/`，全仓回指路径同步更新）：
  `.agents/notes/archived/2026-10-17-topbar-single-row-and-stats-scroll.md`（统计条单行横滚 →
  一行纯文字）、`.agents/notes/archived/2026-10-19-usage-to-drawer-and-wider-edge-drag.md`（左缘 64px 避让横滑的
  前提消失）、`.agents/notes/archived/2026-11-04-floating-dock-over-wallpaper.md`（统计条药丸形态 → 纯文字行）。
- 实现与判据：`app/lib/ui/stats_line.dart`、`ui/dsh_app_bar.dart`、`ui/chat_page.dart`、
  `ui/side_pane.dart`、`ui/side_panel_visibility.dart`、`ui/side_stop_button.dart`、
  `data/app_model.dart`；测试 `stats_bar_layout_test.dart`、`topbar_chips_test.dart`、
  `session_projections_test.dart`、`widget_test.dart`、`ui_state_wiring_test.dart`；
  原型 `mock/proto/`（`verify-proto.mjs` 57 → 77 项）。
