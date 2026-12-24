# Agent Note: 会话行 forge 徽标 —— 列表投影透传、`forgePanel` 状态懒订阅与行内双图标呈现

Status: implemented
Date: 2026-12-24

## Problem

DSH 0.3.0-rc.5 的 `@deepseek-ai/dsh-experimental-forge-bundle` 在桌面侧栏的每个会话行尾
呈现两类状态提示（`packages/experimental/client-ui-forge/src/client/SessionRowForge.tsx:68-83`）：

1. **worktree 分支徽标**：只要会话的 `forgeWorktree` 投影非 `null`
   （`packages/experimental/client-ui-forge/src/client/session-list.ts:53`、
   `packages/experimental/client-ui-forge/src/worktree.ts:69`），画一枚分支图标；
2. **最紧急变更请求（change request）状态徽标**：把 `forgeChangeRequests` 投影里未
   `dismissed` 的绑定关联上 `forgePanel.changeRequestStates(signal)` 流里的生命周期状态，
   按 `blocked → open → draft → unknown → merged → closed` 取最紧急的一条
   （`packages/experimental/client-ui-forge/src/client/session-list.ts:39,54-61`），
   以 6 种生命周期形状画出，并在 `merged`（紫）/ `closed`（红）保留状态色、其余在行内保持弱化色且在
   head 节点标出 CI 检查结果（`packages/experimental/client-ui-forge/src/client/glyphs.tsx:55-94`、
   `packages/experimental/client-ui-forge/src/client/status.ts:61-69`、
   `packages/experimental/client-ui-forge/src/client/Forge.module.css:94-125`）。

dsh-mobile 第一片（ADR-0415）把 forge bundle 接进了插件中心的启停列表，但会话列表行仍无这两类
状态：连接器 `SESSION_ROW_PROJECTION_KEYS` 白名单只有 5 个键，未放行 `forgeWorktree` /
`forgeChangeRequests`，也未接入 `forgePanel` 服务；App 侧既无数据解析，也无会话行渲染位。

## Decision

### 1. 宿主服务核实与过线契约：投影走白名单、已知状态随 `session.list` 附带

- **实测证据（隔离 `DSH_HOME` 跑 rc5 `dsh --profile web`）**：启用
  `@deepseek-ai/dsh-experimental-forge-bundle` 后，Cordis 插件内 `ctx.get('forgePanel')` 可直接拿到
  `ForgePanelController` 实例（`packages/experimental/client-ui-forge/src/index.ts:176,309-313`），
  调用 `forgePanel.changeRequestStates(signal)` 首帧返回 `{ type: 'baseline', states }`，后续变化发出
  `{ type: 'changed', states }`；bundle 启停时宿主触发 `ctx.on('internal/service', 'forgePanel')`。
  `connector/tools/verify-forge-host.mjs` 还让同进程探针直接加载 `connector/src/dsh/forge.ts` 的
  `createForgeStatesPort`，在真实 rc5 宿主上下文里走通 `statesFor(...)` → baseline → `dispose()`。
- **服务登记**：在 `connector/src/dsh/caps.ts` 的 `OPTIONAL_SERVICES` 登记 `'forgePanel'`。不新增
  `Caps` 能力位与新 RPC 方法 —— 会话行徽标是被动展示，老连接器不发字段时手机自然不画，老手机收到新
  可选字段时自然忽略。
- **列表投影白名单**：`connector/src/protocol/session-row.ts` 的 `SESSION_ROW_PROJECTION_KEYS` 增加
  `'forgeWorktree'` 与 `'forgeChangeRequests'`（5 → 7 键）；`app/lib/wire/rpc/session.dart` 同步
  读取 `values?['forgeWorktree']` 与 `values?['forgeChangeRequests']`，继续由
  `connector/tests/session-row-payload.test.ts` 双端逐字守卫。
- **`forgePanel` 懒订阅适配器**：新增 `connector/src/dsh/forge.ts`（`createForgeStatesPort`）：
  - **懒启动**：仅当 `session.list` 当前页存在未 `dismissed` 的 `forgeChangeRequests` 绑定 URL 且
    `ctx.get('forgePanel')` 存在时，才启动一条 `forgePanel.changeRequestStates(signal)` 长流；
    首次启动等待其首帧 `baseline` 到位（不自造人造超时、不猜状态），之后从内存表读取；
  - 后续收到 `{ type: 'changed', states }` 更新内存表并通过既有 `notifyHostState({ keys: ['session.list'] })`
    通知在服务手机刷新列表；
  - 监听 `ctx.on('internal/service', 'forgePanel')` 响应 bundle 热启停；`createForgeStatesPort` 返回
    `dispose()`，由 `start-transport` 的 abort 监听与 `undo()` 调用（**不用 `ctx.effect`**：适配器在
    `run()` 的异步阶段创建，此时再注册 effect 会静默失效，与 `admin/mount.ts:48-61` 同因）；
  - 若流异常退出或意外结束，记录日志、清空旧状态并调用 `onChanged` 通知在服务手机刷新（手机回退
    `unknown`）；没有旧状态时不广播，避免「流坏 → 刷新 → 重开流」循环。**不阻断 `session.list` 应答**，
    绝不从 URL 猜 `merged`。
- **`session.list` 附带当页已知状态**：`connector/src/handlers.ts` 在 `session.list` 返回体中新增可选
  顶层字段 `forgeChangeRequestStates?: Record<string, ForgeChangeRequestListState>`，**只收录当前分页
  行里未 `dismissed` 的 URL 所对应的已知状态**；当页没有命中任何状态时不写出该键（对非 forge 用户零字节
  增量，且不泄露分页外会话的 PR 元数据）。

### 2. 手机端模型与 UI 呈现（Crisp Ocean Craft + DshIcons + Orca 无障碍模式）

- **纯 Dart 领域模型**：新增 `app/lib/model/session_forge.dart`，1:1 复现 DSH rc5 的 `toneOf`
  （`packages/experimental/client-ui-forge/src/client/status.ts:61-69`）、`rowChecksOf`
  （`packages/experimental/client-ui-forge/src/client/SessionRowForge.tsx:35-38`）与 `URGENCY` 稳定排序
  （`packages/experimental/client-ui-forge/src/client/session-list.ts:39,54-61`：同紧急度保留绑定原序，
  避免 Dart `List.sort` 不稳定导致行图标抖动）。
  `SessionSummary` 与 `DrawerSession` 各自只增加一个可空组合字段 `forge: SessionForgeFacts?`，守住
  `chat_item.dart` / `main.dart` / `session_drawer.dart` 尺寸棘轮。
- **行内渲染位（首页卡片与抽屉共用）**：新增 `app/lib/ui/session_forge_badges.dart`，在
  `SessionHomeRowTile`（首页项目与动态视图）与 `_SessionRow`（抽屉）的**时间标签之后**渲染：
  - worktree 徽标：使用 `DshIcon('branch', size: 13, color: c.labelTertiary)`（来自 `dsh_icons.dart`，
    不引入第三方图标库或 unicode 字形）；
  - 变更请求状态徽标：用 `flutter_svg` 忠实绘制 DSH
    `packages/experimental/client-ui-forge/src/client/glyphs.tsx:16-94` 的 6 种 16×16 矢量形状及
    head 节点 checks 实心点（与 `DshIcon` 共享 `MediaQuery.textScalerOf` 1.0–1.4× 缩放）；
  - 颜色沿用 Crisp Ocean Craft token：在 `app/lib/theme/dsh_colors.dart` 补 `stateDone`（深色 `#9B7BFF` /
    浅色 `#6D5BD0`，对应 DSH `--dsw-alias-state-done-primary` 紫色）；`merged` 用 `stateDone`、
    `closed` 用 `stateError`，其余状态在行内保持 `labelTertiary`（checks 点用 `stateError` / `stateWarn` /
    `stateSuccess`），避免与行首状态点争抢焦点；
  - **无障碍语义**（借鉴 `D:\sudy\github\orca\mobile\src\home\list-style\SimpleWorkspaceRow.tsx:118-131,219-226`
    与 DSH `packages/experimental/client-ui-forge/src/client/locales.ts:110-131`）：每个徽标使用
    `Semantics(label: ..., image: true, excludeSemantics: true)` 念出「在自己的工作树中」与
    「变更请求状态：{状态}（· {检查结果}）」，图标本身非按钮，不抢夺会话行点击。

### 3. 本片明确不做

- 不做 PR / worktree 悬停卡或详情 sheet（如 `SessionHoverForge`、PR diff、审阅线程、worktree 创建/恢复）。
- 不做独立 `forge.*` RPC 方法面与独立审查页。
- 不做浏览器面板（capability matrix §4.8）。

## Alternatives considered

1. **在 connector 侧直接把 `forgeWorktree` + `forgeChangeRequests` + `changeRequestStates` 折叠成自定义行字段（如 `forge: { worktree, tone, checks }`）**
   - 最强理由：协议载荷更小，Dart 侧少写排序与 `toneOf`。
   - 为何被否：① 把 DSH 客户端层的展示规则（`src/client/status.ts` + `session-list.ts`）搬进连接器，破坏
     「连接器原样搬运宿主事实、展示规则归客户端」的职责边界；② 绕开 `SESSION_ROW_PROJECTION_KEYS`
     白名单守卫；③ 丢失 `worktree.branch` 与 PR `#number` / `title` / `url`，后续做详情 sheet 时还得重改协议。
2. **新增独立 RPC `forge.changeRequestStates` 让 App 拉完 `session.list` 再补拉一次**
   - 最强理由：与 DSH 浏览器 `useSessions` + `useStates` 的双流形态形式对称。
   - 为何被否：需改契约方法表、`METHODS`、金样与 App 并发编排，且每次刷新列表都会先渲染 `unknown` 图标
     再闪变真实状态。本片仅服务会话行，随 `session.list` 按当页 URL 附带已知状态，一次往返原子拿到数据且
     自动参与 `callSnapshot` 内容摘要，零闪烁、零新方法。
3. **每次 `session.list` 临时开一条 `forgePanel.changeRequestStates` 流、读首帧即 abort**
   - 最强理由：无常驻订阅，无需管理 `internal/service` 热启停。
   - 为何被否：`ChangeRequestStates` 在最后一个 reader 断开时会立即 `stopRun()` 关闭存储并掐掉刚发起的
     远端轮询（`packages/experimental/client-ui-forge/src/states.ts:322`），导致尚未入缓存的 PR 永远停在
     `unknown`、且每次刷列表反复开关存储域。
     懒启动长流既避免无 forge 场景的后台轮询，又能持续收敛远端状态并通过 `host` 通知推给手机。

## Consequences

- 收益：手机首页与抽屉的会话行现与 DSH rc5 桌面一致地呈现 worktree 分支与最紧急变更请求状态（含紫色
  `merged`、红色 `closed` 与 CI 检查点），并具备完整屏幕阅读器文案；零新增 RPC 方法，完全兼容老连接器与
  老 App；PR 状态变化经既有 `session.list` host 通知刷新。
- 代价：`SESSION_ROW_PROJECTION_KEYS` 由 5 键增至 7 键，带 forge 投影的会话行体积略有增加（非 forge
  会话零增量）；`connector/tests/fixtures/wire-shapes.json` 的 `session.list` 金样同步更新；`dsh_colors.dart`
  增加 `stateDone` 状态色 token；当 `forgePanel` 首次懒启动时，第一次 `session.list` 需等待宿主读取本地
  `forge_panel_change_requests` 存储发出首帧 `baseline`（实测为毫秒级本地读盘）。
- 边界：只有已启用 `@deepseek-ai/dsh-experimental-forge-bundle` 的宿主会产出投影与状态；未启用或冷会话
  无缓存 summary 时不显示徽标（与 DSH 桌面 `packages/experimental/client-ui-forge/src/states.ts:300-302` 行为一致）。
  0.4.0-alpha.1 起 `forgeWorktree` 投影改名 `sessionWorktree`（同形），白名单扩到 8 键并双读，见
  [ADR-0418](0418-connector-dsh-040-compat.md)。

## 代码入口回指

- `connector/src/dsh/caps.ts`（`OPTIONAL_SERVICES` 登记 `'forgePanel'`）
- `connector/src/protocol/session-row.ts`（`SESSION_ROW_PROJECTION_KEYS` 增 `'forgeWorktree'` / `'forgeChangeRequests'`）
- `connector/src/dsh/forge.ts`（`createForgeStatesPort` 懒订阅 `forgePanel.changeRequestStates`）
- `connector/src/handlers.ts`（`session.list` 按当页 URL 附带 `forgeChangeRequestStates`）
- `connector/src/index.ts`（挂载 `forge` 适配器并接入 `notifyHostState`；abort / `undo()` 调 `dispose()`）
- `app/lib/model/session_forge.dart`（`toneOf` / `rowChecksOf` / 稳定 `URGENCY` 排序 / 解析器）
- `app/lib/wire/rpc/session.dart`（解码 `forgeWorktree` / `forgeChangeRequests` / `forgeChangeRequestStates`）
- `app/lib/theme/dsh_colors.dart`（`stateDone` 紫色 token）
- `app/lib/ui/session_forge_badges.dart`（`SessionForgeBadges` + `ChangeRequestGlyph` + 无障碍语义）
- `app/lib/ui/session_home_cards.dart`、`app/lib/ui/session_drawer.dart`、`app/lib/main.dart`（行尾接入）

## 验证

- `cd connector && pnpm exec tsc --noEmit` → 0 错误；`pnpm build` → `lib/index.js` 构建成功；
  `pnpm test` → **1012 / 1012** 全过（`tests/forge.test.ts` 覆盖懒订阅、热启停、异常退出清空并通知、
  `dispose()` 收口与 `session.list` 透传）。
- `node connector/tools/verify-forge-host.mjs`（隔离 `DSH_HOME`，rc5 `dsh --profile web`）→
  `connectorStatusHttp: 200`、探针 `forgePanelBaseline: { frameType: 'baseline', isArray: true, count: 0 }`、
  `connectorForgeAdapter: { adapter: 'ok', statesIsObject: true, stateCount: 0 }`。
- `cd app && flutter test --no-pub --timeout 60s` → **2185 / 2185** 全过（含 `test/session_forge_test.dart`
  的模型排序、解析、首页/抽屉徽标与无障碍语义用例）；`dart analyze --fatal-infos lib test` 无告警。
- `node app/tools/verify-platform-boundary.mjs` → 1218 项 PASS；`node app/tools/verify-size.mjs` → PASS；
  `node app/tools/verify-rpc-single-caller.mjs`、`node mock/proto/tools/verify-icons.cjs` → PASS。
- 真机（`d61cf622`）未单独构造带 forge 投影的会话做截图验收：本片的行内徽标与语义由 widget 测试与
  金样覆盖，真实宿主侧由上面的 rc5 探针覆盖；完整视觉验收留待带真实 forge 绑定的会话。
