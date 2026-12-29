# Agent Note: 全端 UI 重构 v3（Crisp Ocean Craft · 3 Tab 壳、统一会话面板与插件弹框升级）

Status: implemented
Date: 2026-12-16

## Problem

在 2026-12-13 上一轮保守补丁式重构（已归档于 `.agents/notes/archived/2026-12-12-mobile-tablet-ui-redesign.md`）后，界面仍残留四个结构性短板：

1. **视觉仍停留在“桌面灰框缩进手机”**：沿用 DSH 桌面中性灰表面与 1px 描边体系，手机浅色屏缺乏品牌识别度与空间层次，框套框、输入框冗余描边和 `panelLeft` 旧图标使首屏显得陈旧拥挤。
2. **手机端一级导航仍压在左抽屉内**：会话列表、多机状态与设置页混在同一抽屉里，用户无法在首页直接按「项目 | 动态」浏览全部会话或快速看到当前主机状态与待审批/运行中筛选，新建会话也没有“先选工作区再建”的清晰路径。
3. **检查面板与 DSH 0.3 语义脱节**：原右侧四页签抽屉把环境、子智能体、后台任务和轨迹切散在不同标签，与 DSH 0.3 已经统一的 `ui-session-panel`（`packages/client/ui-session-panel/src/client/SessionPanel.tsx`：环境 + 活动区）不一致；同时新会话内置预设缺少 DSH 0.3 的 `chat`（`聊天模式`，`packages/preset/agent-preset-registry/src/display.ts:17-23`、`packages/client/ui-agent-preset/src/client/locales.ts:113-123`）。
4. **电脑端插件管理弹框（`connector/client.js`）仍是老旧 1px 边框 `<table>` 表单**：状态、配对与设备列表堆叠成密集表格，观感与新版移动端割裂。

## Decision

在保留上一轮已验证的工程底座（浅/深文字对比度 ≥4.5:1、`≥44×44dp` 触控热区、平板 `LayoutBuilder >= 768` 断点、`stats_line.dart` 单行遥测、`trajectory_legend.dart` 与尺寸棘轮）的前提下，实施全端 **Crisp Ocean Craft（深海极简工程美学）** 重构 v3，覆盖手机 App（`<768dp`）、平板双栏（`≥768dp`）与电脑端 DSH 插件弹框（`connector/client.js`）：

1. **主题体系升级（有意偏离 DSH 桌面色板）**：采用 DeepSeek 深海蓝（浅色 `#3B5BFF` / 深色 `#5C7CFA`）、冰川白画布 `#F6F7FB` / 纯白对话 `#FFFFFF`、黑曜石深色 `#0C0E13` / `#141720` / `#1C202B` 与冰蓝灰行内代码胶囊；`context.dshColors` 仍为唯一颜色真值，普通文字与行内代码对实际不透明表面强制 ≥4.5:1（`app/lib/theme/dsh_colors.dart`、`app/test/theme_mode_test.dart`）。
2. **手机 3 Tab 贴边毛玻璃外壳 + 平板 `296dp` 常驻双栏**：新增 `app/lib/ui/home_shell.dart`、`app_home_host.dart`、`session_home_page.dart`（拆分为 `session_home_header.dart` / `session_home_cards.dart` / `session_home_sheets.dart`）与 `hosts_tab_page.dart`。手机端一级导航采用贴边毛玻璃 3 Tab（`会话` / `电脑` / `设置`），进入对话页自动收起；平板（`≥768dp`）走原生 `LayoutBuilder` 切为常驻 `296dp` 左侧栏 + 圆角浮起主画布。导航真值严格复用 `PairingStore.hosts()` 与 `HostSessions`。
3. **对话页与 DSH 0.3 统一「会话面板」Sheet**：顶栏右侧用清爽 `DshPanelPillButton`（「面板 N」）替代 `panelLeft` 图标，弹出 `app/lib/ui/session_panel_sheet.dart`（整合环境 / 子智能体 / 后台任务 / 任务板 + 右上角执行轨迹直达）；输入卡升级为 `24dp` 柔光悬浮卡、禁用滚动条、去内部冗余描边（高危权限柔红胶囊警示）+ 纯圆深海蓝主键，严守输入区三条硬规则；底栏 `DshStatsLine` 左 `● 主机名` + 右真实 DSH 遥测（无投影整行收起）；满载停靠由 `compact_dock_summary.dart` 收敛；`agent_preset.dart` 补齐 `chat`（`聊天模式`）；`changes_card.dart` 加左深海蓝竖轨；同步升级 `mock/proto/` 浅/深主题 token 与预设字典。
4. **二级全量页与电脑端插件视觉统一**：统一 `dsh_diff.dart`（冰蓝 Hunk 头）、`trajectory_page.dart`（圆角卡片 + 10dp 泳道 + 常驻图例）、`settings_page.dart`（`settings_shortcuts_row.dart` 三联捷径卡）、`usage_page.dart` 与 `plugins_page.dart`；重构 `connector/client.js` 为 `min(640px, 92vw)` 轻玻璃圆角弹框、一体化分段头（`概览 | 连接设置`）、双列 Bento 状态与配对卡（带倒计时进度条）、现代圆角设备卡片列表（替换 `<table>`）、单行精简版本栏与向导式三选一连接模式卡片，严守 `window.__ModuleLoader__.load`、仅 `require('react')`/`require('react-dom')`、仅 `--dsw-alias-*` token、原槽位、`/api/dsh-mobile/*` 与页面内 DOM 确认对话框安全红线。

准入门槛（已验证）：

1. **SDK 与依赖零漂移**：锁定 Flutter `3.41.9` / Dart `3.11.5`，未引入第二套 UI 库；`connector/client.js` 零新增外部依赖，仅 `--dsw-alias-*` token。
2. **静态守卫全绿**：`verify-platform-boundary.mjs`、`verify-size.mjs`、`verify-rpc-single-caller.mjs`、`verify-icons.cjs`、`verify-tool-paths.mjs` 全部通过。
3. **测试与构建全绿**：`dart format --output=none --set-exit-if-changed`、`dart analyze --fatal-infos`、`flutter test`、原型 headless `verify-proto.mjs` + `verify-authz.mjs` 与 `connector` 的 `tsc --noEmit`、`pnpm build`、`pnpm test` 全部通过。
4. **安全与宿主红线守恒**：输入区三条硬规则、选择列表两列结构、授权矩阵 18 项、API 密钥只写不回传、任意状态 ≤2 步到达「重新配对」、插件 DOM 确认框（禁 `window.confirm`）与按状态清跳过在线设备全部保持通过。

## Alternatives considered

1. **继续沿用 12-13 保守补丁方案（仅在 DSH 桌面中性灰皮肤上微调顶栏与抽屉）**
   - 最强的理由：与桌面 Web 配色逐像素一致，既有左抽屉与右侧四页签代码改动最小、风险最低。
   - 为何被否：桌面低对比灰层、重灰边框和左抽屉单入口在手机高反光屏与单手高频操作下依然显旧且路径深，无法解决首页多视图浏览、新建先选项目、统一会话面板对齐 DSH 0.3 以及电脑端插件表格过时的问题。
2. **手机端采用底部悬浮胶囊 Tab 栏，或在对话页常驻底部 Tab 栏**
   - 最强的理由：悬浮胶囊导航在视觉稿上辨识度高，常驻底栏则切 Tab 少一跳。
   - 为何被否：对话页底部已承载接管卡、目标/排队停靠条、悬浮输入卡与遥测状态条，常驻底栏会直接引发键盘态溢出与拇指误触；贴边原生毛玻璃 3 Tab 并在进入对话页自动收起，既保住首屏通透感，又守住底部高度预算。
3. **重写 `connector/client.js` 为 TypeScript + 打包产物，或直接引入 DSH 内部 UI 包**
   - 最强的理由：TS 有编译期类型检查，复用 DSH 内部 UI 包可省去手画样式。
   - 为何被否：DSH 的共享 tsdown 预设依赖仓库内相对路径与 lightningcss，独立插件工程无法复用；直接 require Harness 内部包会随宿主内部重构导致 slot 整项白屏。保持手写 `window.__ModuleLoader__.load` 闭包 + 仅 `--dsw-alias-*` token 是唯一稳定的契约。
4. **手机端继续保留旧的「子智能体 / 轨迹 / 文件 / 任务」四页签右滑抽屉作为主入口**
   - 最强的理由：已有 `side_pane.dart` 与 `side_panel_visibility.dart` 逻辑可原地保留，不需重新组织结构。
   - 为何被否：DSH 0.3 已将运行态环境与活动统一进 `ui-session-panel`（环境 + 子智能体 + 后台任务同屏可见），继续拆成四个独立页签与新版宿主心智脱节；收成单张「会话面板」底部 Sheet + 右上角轨迹直达入口，单手可达且信息一屏扫清（右缘抽屉仍作为文件/轨迹二级承接与手势快捷入口保留）。

## Consequences

- 收益：
  - 手机、平板与电脑端插件拥有统一且具原创品牌辨识度的 Crisp Ocean Craft 视觉系统，同时 100% 保持 DSH 真实能力、术语与安全边界；
  - 手机端一级导航由隐藏抽屉升级为直觉化 3 Tab +「项目 | 动态」双视图，切项目、新建会话与筛选全部缩短到 1–2 步；
  - 对话页更轻盈（冰蓝行内代码、去冗余描边输入卡、清爽 `面板 N` 胶囊、左深海蓝竖轨变更审查卡），并 1:1 对齐 DSH 0.3 统一会话面板；
  - 新 UI 全按单责小文件落地，`chat_page.dart`、`dsh_composer.dart`、`main.dart` 等热点均守住尺寸预算棘轮。
- 代价：
  - 浅/深色 token 主动偏离 DSH 桌面值，后续 DSH 主题演进时不能直接逐值复制，需在 `dsh_colors.dart` 与 `mock/proto/styles.css` 保持对照维护；
  - `connector/client.js` 无 TS 编译检查，视觉演进依赖 `node --check`、`client-i18n.test.ts` 与 `client-panel.test.ts` 守卫。
- **被取代的旧笔记**：
  - `.agents/notes/archived/2026-12-12-mobile-tablet-ui-redesign.md`（原保守补丁式视觉基调与左抽屉单入口方案被本决定取代，其工程底座中的对比度、触控热区、平板断点与单行遥测均已吸收保留）。

## 迁移关系

- 本条中“保留原槽位（`main` 弹框）”的部分由 [ADR-0420](0420-dialog-lives-in-shell-overlay.md) 部分取代：弹框宿主改到 `shell.overlay`，`main` 同 id 保留兜底；视觉规范与其余决定继续有效。
