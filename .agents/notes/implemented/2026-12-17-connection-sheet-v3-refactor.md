# Agent Note: 连接操作弹框与浮层壳按 Crisp Ocean Craft v3 重构

Status: implemented

## Problem

全端 UI 重构 v3（`.agents/notes/implemented/2026-12-16-ui-redesign-v3-ocean-craft.md`）落地后，顶栏连接状态点弹出的连接面板与底部 sheet 仍是旧的 `ListTile` 列表：圆角 / 玻璃底 / 分组与 v3 其它弹框不一致，状态块、普通动作与破坏性动作（重新配对、断开）视觉权重相同，用户看不清当前连接状态与各动作后果。

## Decision

- `app/lib/ui/dsh_popover.dart` 的锚定浮层壳改成 22dp 圆角轻玻璃面板（`BackdropFilter` sigma 18、细边与柔光投影、内层透明 `Material`），保留 `popoverPanelKey` 与既有锚点定位语义。
- `app/lib/ui/connection_actions_sheet.dart` 用状态横幅（`_ConnectionStatusBanner`）+ 分组卡片（`_ActionGroupCard` / `_ActionRow`）替换旧列表行：每行带语义图标徽章、标题 / 后果副标题与右侧 pill 徽标；「重新配对」用琥珀色警示、「断开连接」用危险色；底部 sheet 形态同样套玻璃壳与拖拽条。
- 动作回调、文案与锚点形态测试口径不变，仅新增「扫码更新直连」行（见 `.agents/notes/implemented/2026-12-17-same-host-rescan-direct.md`）。
- 代码入口回指：`app/lib/ui/connection_actions_sheet.dart` 文件头与 `app/lib/ui/dsh_popover.dart`。

准入门槛（可机械判定）：

1. `app/test/connection_actions_sheet_test.dart`、`app/test/dsh_popover_test.dart` 与相关会话 / 输入栏测试全绿；动作行的语义按钮名称仍等于标题。
2. 浮层壳使用 `BackdropFilter` 与 22dp 圆角，并保留 `popoverPanelKey`；底部 sheet 形态与锚定浮层共用同一份动作内容。
3. `dart analyze` 零问题，`verify-size.mjs` 与 `verify-platform-boundary.mjs` 全绿；改动仅限视觉壳与列表结构，不改连接状态机与回调时序。

## Alternatives considered

1. **保留旧 `ListTile` 结构，仅替换颜色 token**
   - 最强的理由：改动最小、回归风险最低，快速消除色差。
   - 为何被否：旧形态的层级与触感（平铺列表、无分组、危险行不突出）仍与 v3 其它弹框割裂，用户一眼仍看出是旧弹框。
2. **把连接操作改成独立全屏页**
   - 最强的理由：三组信息可以完整展开，视觉最宽松。
   - 为何被否：连接重连 / 切回上一台 / 断开是顶栏锚点处的瞬时动作，全屏页多一次进出导航，也破坏 `dsh_popover` 已确立的「点哪长哪」跟手语义。
3. **每种动作组拆成一个独立二级 sheet**
   - 最强的理由：避免列表过长，每组视觉更聚焦。
   - 为何被否：用户当前的核心诉求是在同一处看清"当前状态 + 可选动作后果"；拆层会让「添加电脑 / 重新配对 / 扫码更新直连」的后果对比重新分散。

## Consequences

- 收益：连接面板与 v3 其它弹框视觉一致；当前连接状态、保留配对动作与清凭据 / 断开等危险动作权重分明；锚定浮层与底部 sheet 内容仍只有一份。
- 代价：浮层多了一层 `BackdropFilter` 模糊与边框 / 阴影绘制，低端机连续开关会有额外光栅化开销（面板面积小，实测可接受）；自定义行组件比 `ListTile` 多维护几段样式代码，后续改文案需同步测试断言。
