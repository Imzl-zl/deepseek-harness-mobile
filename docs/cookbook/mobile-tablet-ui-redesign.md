# 手机与平板 UI 重构实施手册

> 本手册是手机与平板端 UI 重构的**唯一执行计划**；因果取舍与被否方案见
> [`.agents/notes/proposed/2026-12-12-mobile-tablet-ui-redesign.md`](../../.agents/notes/proposed/2026-12-12-mobile-tablet-ui-redesign.md)。
> 代码落完并全绿后，将对应决策笔记移入 `.agents/notes/implemented/`，并把被取代的旧笔记移入 `.agents/notes/archived/`。

---

## 1. 技术栈锁死与禁止项（开工前必读，严禁偏航）

| 项目 | 锁定方案（唯一真值） | 明确禁止 |
|---|---|---|
| **框架与 SDK** | Flutter **3.41.9 stable** / Dart **3.11.5**（见根 `tools.md` 版本闸门，为鸿蒙 OHOS fork 留位） | 禁止 `flutter upgrade` 到 3.47+；禁止引入 `flutter_adaptive_scaffold`（已停更） |
| **主题与颜色** | 仅用 `app/lib/theme/dsh_colors.dart`（`context.dshColors`）+ `dsh_theme.dart` + `dsh_type.dart` | 禁止在组件里写裸 hex；禁止引入第二套 UI 库或异色（如通用“AI 紫”） |
| **图标来源** | Flutter 只用 `app/lib/theme/dsh_icons.dart`（`DshIcon`）；原型只用 `window.DshIcons` | 禁止 `Icons.*`（`no-material-icons` 会拦）；禁止新增 unicode 字形当图标 |
| **响应式与平台边界** | 平板分栏仅用 Flutter 原生 `LayoutBuilder` 判 `constraints.maxWidth >= 768` | 禁止在 `app/lib/ui/`（除 `ui/adaptive/`）写 `Platform.*` / `defaultTargetPlatform`；全仓禁 `Platform.isOhos` |
| **数据与协议层** | 只消费 `AppModel` / `PairingStore` / `HostSessions` 现有状态；RPC 调用只住 `app/lib/wire/rpc/` | 禁止在 `ui/` / `data/` 调 `client.call<`；禁止复制第二份“已配对电脑清单”或“当前电脑”状态真值 |
| **宿主语义优先** | 权限、审批、提问跳过语义、子智能体目录与只读判据全部沿用 DSH 原生 | 禁止新增宿主没有的超时、兜底、自动切电脑或假数据 |
| **基线划分** | 会话页 / 输入栏 / 抽屉 / 右侧面板改动**同步 `mock/proto/` 与 `app/`**；轨迹 / 用量 / 插件 / 设置 / 配对只改 `docs/` + `app/` | 禁止把轨迹/用量/配对塞进 `mock/proto/` |
| **本次不做** | 另一台电脑远程打开官方 DSH Web（独立 Phase 6 通道子系统）；Flutter Web 套壳 | 禁止在本次 UI 重构中顺手做 Web 编译或改 `protocol/` / `relay/` |

---

## 2. 尺寸预算棘轮红线（`app/tools/verify-size.mjs`）

以下热点文件与类已经贴近或处于棘轮上限，**长 1 个方法或超 1 格行数门禁立刻红；瘦身了也要同步下调表值**：

| 热点文件 / 类 | 当前表值 | 重构期硬策略 |
|---|---|---|
| `app/lib/ui/chat_page.dart` / `ChatPageState` | `4250` 行 / `61` 方法 | **只减不增**：平板外壳、满载 Dock 摘要条一律建新文件；`_SubagentRunningLine`（Phase 3）与常驻 `DshSegmented`（Phase 2 已删）都不再回来 |
| `app/lib/ui/dsh_composer.dart` | `1700` 行 | **只减不增**：`DshStatsBar` 已迁去 `ui/stats_line.dart`（Phase 2），统计相关的任何新东西都进那个文件 |
| `app/lib/ui/chat_turns.dart` | `2050` 行 | **迁出瘦身**：过程披露行抽去 `ui/turn_process_disclosure.dart` |
| `app/lib/ui/session_drawer.dart` | `1650` 行 | **复用瘦身**：电脑列表段抽去 `ui/host_nav_section.dart` 供抽屉与平板侧栏共用 |
| `app/lib/ui/takeover.dart` | `1250` 行 | 仅做 Ask 多题标签行与滚动约束小改，不超预算 |
| `app/lib/ui/side_pane.dart` | `900` 行 | 轨迹页签已接入（Phase 2，两段式停止键因此迁去 `ui/side_stop_button.dart`）；若逼近预算，将各面板 body 拆出 |
| `app/lib/data/app_model.dart` / `AppModel` | `5400` 行 / `180` 方法 | 严禁给 `AppModel` 随手加新方法；投影刷新优先复用现有 `_refreshProjectionsOnce` |
| 不在表里的新文件 / 新类 | ≤ `800` 行 / ≤ `30` 方法 | 每个新组件单一职责，保持 150–350 行 |

---

## 3. 定稿界面与交互规格（核对表）

### 3.1 手机（`<768dp`）与平板（`≥768dp`）布局
- **手机顶栏**：`☰ | 会话标题 + 「● 电脑名 · 线路」轻副标(点击直达切电脑 Sheet) | 子智能体运行计数 chip(有才显) | 工作区检查按钮 | ＋`。
  - 进入子会话时切换为：`← | 子智能体名 ⌄(锚定切换器) | 工作区检查按钮`。
  - 砍掉聊天页常驻 `[对话 | 轨迹]` `DshSegmented`。
  - **连接恢复硬判据守恒**：任意连接状态下 ≤2 步可达「重新配对」（例如电脑副标/连接 Sheet 保留「连接方式 / 重连 / 添加电脑 / 重新配对 / 断开」，或点连接态副标进入连接面板并置顶「切换电脑」）。
- **平板分栏（`≥768dp`）**：
  - 左侧常驻 `292dp` 导航列（`c.sidebar`）：头部品牌+搜索+新建 → **电脑列表**（在线点 + 线路延迟 + 勾选态）→ **当前电脑工作区与会话树**（保留原有折叠、watermark=5、拖拽排序）→ 底栏 `文件 / 归档 / 用量 / 设置`。
  - 右侧主区域：带圆角浮起的 `c.bgBase` 纯净画布，对话流内容区 `ConstrainedBox(maxWidth: 720)` 居中；**右侧主画布不再重复摆电脑选择器**。
  - 右侧工作区检查面板：372dp 滑出抽屉（保留全屏钮），四页签：**子智能体 / 轨迹 / 文件 / 任务**（开启 Agent Teams 且非子会话时含任务板）。

### 3.2 主题对比度、字号与轻液态玻璃
- **浅色主题**：`sidebar` `#F4F5F7`、`bgBase` `#FFFFFF`；`labelCaption` 调深至 `#646B76`（白底对比度 >5:1，修复原 `#ADB2B8` 仅 2.13:1）；`labelTertiary` 同步校准 ≥4.5:1。
- **深色主题**：`bgBase` `#141517` → `sidebar` `#1A1B1E` → `layer1` `#1E2024` → `layer2` `#24262B` → `layer3` `#282B31`，配顶部极细高光边。
- **3 档字号基准**（继续乘以现有「系统 × App 四档倍率」`MediaQuery.textScaler`）：正文 `15`（行高 ~1.64）、界面/按钮/披露行 `13.5`、元数据 `12`；所有速度/百分比/计时数字启用 `FontFeature.tabularFigures()`。
- **轻液态玻璃严格限域**：只应用于 **① 悬浮顶栏、② 底部悬浮输入卡、③ Ask 接管卡与底部/右侧弹出 Sheet**；对话正文、代码块、会话列表保持实色，绝不给滚动列表内部子项挂 `BackdropFilter`。
- **触控热区**：顶栏按钮、状态入口、输入区图标、子智能体行尾展开钮可点区域统一 **≥44×44dp**（视觉图标保持轻量）。

### 3.3 输入区、底部满载预算与统计条
- **输入区三条硬规则不可破**：
  1. 附件轨在输入卡片**内部上方**；
  2. 文字输入框**独占一行**；
  3. 控制行左组 `＋ / 权限图标(危险档告警高亮) / 模型 chip(上限左组剩余 62% 自动省略) / 思考程度(独立 chip，有等级才显)`，右组只有发送/停止主键。
- **选择类列表统一结构**：模型、思考程度、权限、切电脑、切子智能体全部为 `[名称 / 其下标签组] [恒占位勾位]`，绝不新增同行第三列。
- **底部统计条（`ui/stats_line.dart`）**：
  - 彻底取消 3 枚横滑药丸，改为输入卡下方**一行居中无底色无边框纯文字**；
  - 手机显示 `56 tok/s · 缓存 89% · ◔ 69%`（360/390/411dp 一屏看全，零横滑，不再和左滑抽屉冲突）；平板显示完整 `17 轮 506 步 · 56 tok/s · 184M tok · 缓存 89% · ◔ 上下文 69%`；
  - 点击整行弹出**三合一详情 Sheet**（速度/TTFT + Token 四桶/缓存命中 + 上下文三段条）；
  - 全零/无投影时仍整行收起不摆假 0；同时核对 `AppModel` 首轮生成与切会话后的投影刷新时机，避免长时间“看似空白”。
- **满载叠加收敛规则**：
  1. 删除聊天页输入栏上方的 `_SubagentRunningLine`（顶栏计数 chip 已承担运行提示）；
  2. 当 Ask / 审批接管卡展开时，`GoalBar` + `QueueDock` 自动合并为**一行可点开的紧凑摘要条**（`目标进行中 · N 条排队消息  展开 ⌄`），用户点开可临时展开操作，接管卡收起或提交后自动恢复完整条；
  3. Ask 多题标签独立成标题下方可横滑行，选项列表独立滚动，头部与「跳过 / 上一题 / 下一题·提交」恒可见；收起后在对话流留恢复提示行。

### 3.4 消息流与轨迹
- **消息流去噪**：`上下文注入` 与普通工具调用默认收进单行可展开的「已完成 N 步过程 · Xs」披露条；审批 / 提问 / 交付物保留独立卡片；轮次尾部收成严格单行（左 `复制 · 分支`，右 `token · 时长`），禁止折行。
- **轨迹时间轴**：泳道高度 `6dp → 10dp`，顶部常驻「模型 / 压缩 / 工具」可视色块图例；保持 390dp 不横滑与过窄段合并规则。

---

## 4. 分阶段实施清单（垂直切片，每阶段独立过门禁）

### Phase 0：文档基线先行（不改 Dart 代码）
1. 修改 `docs/design-and-tech-plan.md`：更新 §5 浅/深色对比与玻璃边界、§6 平板 768dp 分栏、§7.2 顶栏与单行纯文字统计条（**先检查字数，严守 ≤3,000 词上限，细则下沉**）。
2. 新建 `docs/subsystems/adaptive-layout.md`：写清 768dp 断点、共享导航树、工作区检查四页签与满载底部 Dock 折叠规则。
3. 修改 `docs/subsystems/trajectory-page.md`、`type-scale.md`、`turn-groups.md`、`appearance-wallpaper.md`：对齐 10dp 泳道+图例、3 档字号刻度、过程披露/单行尾栏、轻液态玻璃范围。
4. 登记 `docs/AGENTS.md` 现状文档表（注意 `docs/AGENTS.md` ≤1,320 词）。

### Phase 1：主题对比度、字号刻度、轻液态玻璃与触控热区
- **改**：
  - `app/lib/theme/dsh_colors.dart`、`dsh_theme.dart`、`dsh_type.dart`
  - `app/lib/ui/dsh_glass.dart`（补充轻液态玻璃高光描边预设，仅限小面积固定外壳）
  - `app/lib/ui/dsh_app_bar.dart`、`dsh_composer.dart`（所有图标按钮命中区 ≥44×44dp）
- **测**：
  - 新增浅/深色文字对比度计算断言（验证 `labelCaption` / `labelTertiary` / `labelSecondary` 对背景均 ≥4.5:1）
  - 跑 `flutter test test/type_scale_test.dart test/composer_layout_test.dart test/dsh_sheet_test.dart`

### Phase 2：顶栏减负、电脑切换前置与单行纯文字统计条
- **改**：
  - `app/lib/ui/dsh_app_bar.dart`、`chat_page.dart`：移除常驻 `DshSegmented`；顶栏增加标题下方电脑+线路轻副标点击区与右侧显式工作区检查按钮；确保「任意状态 ≤2 步到重新配对」不退化。
  - **新建** `app/lib/ui/stats_line.dart`：承载单行居中纯文字统计行 + 三合一详情 Sheet，从 `dsh_composer.dart` 迁出 `DshStatsBar` 并下调 `verify-size.mjs` 表值。
  - `app/lib/data/app_model.dart`：核对切会话与首轮 `assistant/message` 落库时的投影刷新时机，补充单测防长时间无统计。
  - **同步金样** `mock/proto/`（`index.html` / `styles.css` / `app.js` / `interactions.js`）：对齐顶栏与单行统计条，跑通原型全部 headless 验证。
- **测**：
  - 更新并跑通 `stats_bar_layout_test.dart`、`topbar_chips_test.dart`、`session_projections_test.dart`、`widget_test.dart`
  - 跑 `node mock/proto/tools/verify-icons.cjs`、headless `verify-proto.mjs`、`verify-authz.mjs`（18 项全绿）
- **笔记归档**：本阶段合入时将 `2026-10-17-topbar-single-row-and-stats-scroll.md`、`2026-10-19-usage-to-drawer-and-wider-edge-drag.md`、`2026-11-04-floating-dock-over-wallpaper.md` 标注取代者并移入 `.agents/notes/archived/`。

### Phase 3：消息流去噪、满载底部预算收敛与轨迹升级
- **原型金样前置（已落 `mock/proto/`，供对照）**：过程披露条（`.proc-bar` 收敛轮内上下文注入与常规工具步）、严格单行轮次尾栏（`.tgrp-head`）、Ask 展开时 `GoalBar + QueueDock` 自动折叠为 `.dock-summary`、Ask 多题独立横滑标签行（`.tk-tabs`）与收起恢复提示（`.tk-min-hint`）、工作区检查器四页签壳（`子智能体 / 轨迹(壳) / 文件 / 任务`）与全屏切换钮；由 `verify-proto.mjs`（87 项）与 `verify-turns.mjs`（65 项）守卫，`shoot-redesign.mjs` 出图。
- **改**：
  - **新建** `app/lib/ui/turn_process_disclosure.dart`：单行过程披露条（收敛 `上下文注入` 与常规工具步），从 `chat_turns.dart` 迁出对应渲染。
  - `app/lib/ui/chat_turns.dart`、`dsh_markdown.dart`：轮次尾部严格单行不折行；正文容器 `ConstrainedBox(maxWidth: 720)` 居中。
  - **新建** `app/lib/ui/compact_dock_summary.dart`：Ask / 审批接管卡展开时合并 `GoalBar` + `QueueDock` 为单行可展开摘要条；从 `chat_page.dart` 移除重复的 `_SubagentRunningLine`。
  - `app/lib/ui/takeover.dart`：Ask 多题标签移到标题下方独立横滑行；确认收起恢复条与键盘态零溢出。
  - `app/lib/ui/trajectory_timeline.dart`、`trajectory_page.dart`、`side_pane.dart`、`side_panel_visibility.dart`：泳道 10dp + 色块图例；轨迹并入 `SidePane` 页签（切到轨迹页签时继续触发 `HostStateTrigger.viewFocus` 重读投影）。
- **测**：
  - 跑 `chat_takeover_wiring_test.dart`（补满载叠加 + `FakeViewPadding` 键盘弹起零溢出回归）、`takeover_test.dart`、`trajectory_test.dart`、`trajectory_semantics_test.dart`、`turn_tail_actions_test.dart`、`ui_state_wiring_test.dart`。
- **笔记归档**：将 `2026-10-25-bottom-budget-and-takeover-card.md` 标注取代者并移入 `.agents/notes/archived/`。

### Phase 4：平板 `≥768dp` 常驻分栏与共享导航树
- **原型金样前置（已落 `mock/proto/`，供对照）**：`@media (min-width: 768px)` 常驻 `292px` 左栏（共享 `#hostNav` 演示电脑列表两列结构 + 会话树）+ 圆角浮起主画布（内容限宽 `720px` 居中，右侧不重复摆 `☰` 与电脑副标）+ 平板 5 项统计行 + `372px` 工作区检查器；由 `verify-tablet.mjs`（13 项，覆盖 `1194×834` / `768×1024` / 回缩 `390×844`）守卫，`shoot-redesign.mjs` 出图。
- **改**：
  - **新建** `app/lib/ui/adaptive_shell.dart`：`LayoutBuilder` 按 `width >= 768` 在「手机 `Scaffold.drawer`」与「平板常驻左侧 292dp 栏 + 圆角浮起主画布」间切换，旋转不丢会话与草稿；所有切页/切面板继续调用 `dismissInputFocus()`。
  - **新建** `app/lib/ui/host_nav_section.dart`：共享「电脑列表」段，同时服务手机左抽屉顶部与平板左侧栏顶部，直接消费 `PairingStore.hosts()` 与现有 `_switchTo`。
  - `app/lib/ui/session_drawer.dart`、`chat_page.dart`、`main.dart`：接入 `AdaptiveShell` 与 `HostNavSection`，同步收紧 `app/tools/verify-size.mjs` 文件/类预算表。
- **测**：
  - 新增 `app/test/tablet_layout_test.dart`（覆盖 `390×844`、`768×1024`、`1194×834` 分栏、切电脑、右侧 372dp 检查器滑出、旋转保持状态）
  - 跑 `screen_fit_test.dart`、`input_focus_test.dart`

### Phase 5：全量门禁、决策笔记转正与真机验收
1. **必跑机械门禁**（顺序严格为 **format → analyze → test → 边界/尺寸/原型脚本**）：
   ```powershell
   cd app
   dart format --output=none --set-exit-if-changed lib test integration_test
   dart analyze --fatal-infos lib test integration_test
   flutter test
   cd ..
   node app/tools/verify-platform-boundary.mjs
   node app/tools/verify-size.mjs
   node app/tools/verify-rpc-single-caller.mjs
   node mock/proto/tools/verify-icons.cjs
   node mock/proto/tools/verify-tool-paths.mjs
   ```
   以及 headless Chrome 跑 `verify-proto.mjs` / `verify-authz.mjs` / `verify-turns.mjs` / `verify-tablet.mjs` / `verify-drawer.mjs` / `verify-subs.mjs` / `verify-picker.mjs` / `verify-settings.mjs` / `verify-tasks.mjs`（命令见 `tools.md`）。
2. **决策笔记转正**：将 `.agents/notes/proposed/2026-12-12-mobile-tablet-ui-redesign.md` 更新 `Status: implemented` 后移入 `.agents/notes/implemented/`，并在关键代码入口（`adaptive_shell.dart`、`stats_line.dart`、`compact_dock_summary.dart`、`dsh_app_bar.dart`）留一行 `// Note:` 回指注释。
3. **真机原地装包与验收**（严守 `tools.md` 防误卸纪律：用 `flutter build apk` + `adb install -r`，**绝不用 `flutter install`**，验证 `firstInstallTime` 不变以保住配对凭据）：
   - 浅色 / 深色双主题对比度与滚动帧率（检查玻璃顶栏/输入卡在真机是否掉帧）；
   - 手机 411dp：顶栏切电脑、单行统计一屏看全、Ask + 目标 + 队列 + 附件 + 键盘零 `BOTTOM OVERFLOWED`；
   - 子智能体树展开 → 进子会话 → 一次性只读态 → 返回父会话；
   - 横屏/平板分栏：切电脑、切会话、滑出右侧轨迹/子智能体/文件检查器不跳宽、不误弹键盘。
4. **收尾更新**：更新根 `README.md` 新截图与 `memory.md` 快照。

---

## 5. 独立后续线（Phase 6，不阻塞本次重构）

- **另一台电脑通过网页远程操作主机**：新建 `docs/subsystems/remote-web-access.md` 专项设计，走「一次性绑定 + 端到端加密隧道 + B 电脑本机回环入口打开 A 电脑完整官方 DSH Web」，复用现有连接器/中转加密通道，不重造第二套桌面网页 UI。
