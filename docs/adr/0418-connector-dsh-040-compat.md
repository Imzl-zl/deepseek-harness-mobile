# Agent Note: connector 支持窗口扩到 DSH 0.3.0-rc.4+ 与 0.4.0-alpha.1 —— 版本区间、`sessionWorktree` 双键与宿主探针

Status: implemented
Date: 2026-12-25

## Problem

DSH 上游已发布 `0.4.0-alpha.1`（tag `dsh-v0.4.0-alpha.1`），`D:\sudy\github\deepseek-harness` 也更新到该版本。
连接器 `0.1.38` 的 `engines.dsh` 是 `>=0.3.0-rc.1 <0.4.0-0`，0.4.0 宿主在加载前就会按 `engines.dsh` 把插件拒掉
（`packages/boot/app-boot/src/plugin-compatibility.ts:51-60` 的 `semver.satisfies(..., { includePrerelease: true })`）。

同时 0.4.0-alpha.1 的升级指南「工作树选项移出 forge 面板」把 `forgeWorktree` 投影改名为 `sessionWorktree`
（`packages/experimental/worktree/src/session-worktree.ts:94-104`；rc.4/rc.5 的 `client-ui-forge/src/worktree.ts`
已删除），而列表行白名单只放行 `forgeWorktree` —— 0.4.0 上工作树徽标会静默消失。

用户定的支持窗口：**0.3.0-rc.4 之后与 0.4.0 线**（rc.1–rc.3 不再需要）。

## Decision

### 1. 版本区间：`>=0.3.0-rc.4 <0.5.0-0`

- `connector/package.json` 的 `engines.dsh` 与 DSH peer `@deepseek-ai/dsh-typert-protocol` 同步改为
  `>=0.3.0-rc.4 <0.5.0-0`：放行 `0.3.0-rc.4` / `0.3.0-rc.5` / 后续 `0.3.x` / `0.4.0-alpha.1` 等 0.4 预发布与
  `0.4.x`；拦住 `0.2.x`、`0.3.0-rc.3` 及更早的 0.3 预发布与 `0.5.0+`。
- devDependencies 构建基线同步抬到 `0.4.0-alpha.1`（cordis `4.2.2-alpha.3`、schemastery `3.20.2-alpha.3`），
  `pnpm-lock.yaml` 更新；代码在 0.4.0-alpha.1 类型下 `tsc --noEmit` 零错误。
- `connector/tests/manifest-compat.test.ts` 双向钉住新区间：放行清单含 rc.4 / rc.5 / 0.3.x /
  `0.4.0-alpha.1`+ / 0.4.x，拒绝清单含 0.2.x、`0.3.0-rc.3`、0.5.0+，并断言 `engines.dsh` 与 DSH peer range
  都等价于 `>=0.3.0-rc.4 <0.5.0-0`。
- 版本号：connector `0.1.38 → 0.1.39`；App `0.2.28+31 → 0.2.29+32`。

### 2. worktree 投影双键兼容（rc.4/rc.5 `forgeWorktree` + 0.4.0 `sessionWorktree`）

- `connector/src/protocol/session-row.ts` 的 `SESSION_ROW_PROJECTION_KEYS` 由 7 键增至 8 键：保留
  `forgeWorktree`（rc.4/rc.5），新增 `sessionWorktree`（0.4.0+）。两键的 wire 形状一致：
  `{path, branch, from, baseCommit, repositoryRoot}`（`from` 可空），见
  `packages/experimental/worktree/src/session-worktree.ts:57-63` 与 rc.5
  `packages/experimental/client-ui-forge/src/worktree.ts:25-31`。
- `app/lib/wire/rpc/session.dart` 的 `readSessionSummary` 读
  `values?['sessionWorktree'] ?? values?['forgeWorktree']`，Dart 模型与徽标渲染不变；
  `connector/tests/session-row-payload.test.ts` 的「白名单 = 手机侧读点」逐字比对继续成立。
- `forgeChangeRequests` 投影与 `forgePanel.changeRequestStates(signal)` 在 0.4.0-alpha.1 未变
  （`packages/experimental/forge-session/src/projection.ts` 无 diff；`forgePanel` 探针在 0.4.0 上拿到 baseline）。
- 手机行仍显示 worktree 分支徽标：DSH 0.4.0 把工作树信息移出桌面会话行（改由悬浮卡 `worktree-ui.row`），
  手机没有悬浮卡，行尾分支图标是移动端的呈现选择，不改。

### 3. 探针矩阵与真实宿主验证

- `connector/tools/verify-host-compat.mjs` 版本矩阵改为 `0.3.0-rc.4` / `0.3.0-rc.5` / `0.4.0-alpha.1`
  （各带对应 cordis/schemastery 版本），除 `evaluatePluginCompatibility`、`ModelController.catalog()`、
  `SessionStore` + `SessionProjectionRegistry` 快照外，新增从适配层源码抽取的 `WorkspaceController` 与
  `SubagentRuntime` 方法契约校验。
- `connector/tools/verify-plugin-center-host.mjs` 的官方 bundle 计数由写死（29 / 21 / 19）改为下限断言
  （≥28 / ≥20 / ≥18）并在输出里报实际值：0.4.0-alpha.1 退役 `@deepseek-ai/dsh-experimental-ralph-bundle`
  （`packages/util/official-bundles/src/bundles.ts` 移入 `RETIRED_BUNDLES`），实测 28 / 20 / 18；
  目标官方可选 bundle 的启停闭环断言不变。
- 真实宿主 e2e：在隔离 `DSH_HOME` 下分别用 rc.5（本机桌面 CLI）与 npm 安装的
  `@deepseek-ai/dsh@0.4.0-alpha.1` 跑 `verify-forge-host.mjs` 与 `verify-plugin-center-host.mjs`，全部通过。

### 4. 升级指南逐条审计（rc.4 与 0.4.0-alpha.1）

`docs/upgrade-guide/v0.3.0-rc.4/*`（13 条）：

- **命中：`forge-worktree-split`** —— 已按第 2 节兼容 `sessionWorktree`；连接器只用
  `forgePanel.changeRequestStates`（未移动）与投影键，不调用被迁到 `worktreeUi` 的方法。
- 不命中：`agent-factory-start`、`agent-request-finish-event`、`compaction-basic-retain-keys`、
  `compaction-summary-output-room`、`credentials-required-at-startup`、`cua-normalized-coordinates`、
  `cua-system-input-requests`、`session-directory-readers`、`session-persistence-deletion-members`、
  `ssh-connect-timeout`、`subagent-results`、`tool-registry-selector`（连接器不实现 AgentFactory /
  持久化后端 / CUA / 工具注册表，不监听 `agent/request-error`，不读 `compaction-*` 配置，
  `subagent.prompt` 不传 `outputSchema`）。

`docs/upgrade-guide/v0.4.0-alpha.1/*`（11 条）：

- 不命中（已逐条核对调用面）：
  - `cordis-associate-colon`：连接器不引用 `remote.*` / `connection.authentication` / `uiSession.*` 服务键，
    用的 `connection` / `typertGateway` 等普通键不变。
  - `cordis-event-options`：连接器没有布尔第三参的 `ctx.on` / `ctx.once` 调用。
  - `job-registry-detach`：连接器不继承 `JobRegistry`、不对 `JobEvent` 做穷尽 switch；`jobs` 适配层只读事件与列表。
  - `workspace-client-environments`：`workspace/follow` baseline 新增 `environments` / `defaultEnvironmentId`，
    连接器逐字段挑 `items[].workspaceId/title/path/sessionIds/createdAt` 与
    `archivedSessionIds` / `pinnedSessionIds`，多出的字段被忽略；`WorkspaceView.path` 仍在
    （语义改为默认环境主目录，手机只透传）。
  - `workspace-environment` / `workspace-identity-by-id`：存储版本迁移由宿主完成，连接器不读
    workspace/schedule 存储；`workspace/name-conflict` 的错误映射只对 rc.4/rc.5 有意义，留着无害。
  - `auxiliary-models`：连接器不碰标题/时间线/翻译配置；插件中心探针在 0.4.0 上实测 `agent-loop` /
    `subagent` / `subagent-model-selection-settings` 三个 namespace 仍可 `settings.describe` / `mutate`。
  - `pi-ai-1-11-model-catalog`：模型目录原样透传宿主，连接器不内置模型 ID。
  - `new-file-preview-removal`、`agent-carrier`、`subagent-parent-options`、`subagent-results`：连接器不引用
    被移除的导出/字段，`SubagentRuntime.listDescendants` 与 `prompt` 的请求/应答形状不变
    （`packages/subagent/subagent/src/control-types.ts:78-96`）。
- 0.4.0 新增的 `session/resumeQueue` 等方法不在本片接入（手机协议方法面不变，见 ADR-0416 的边界）。

## Alternatives considered

1. **只改 `engines.dsh`，不补 `sessionWorktree`**
   - 最强理由：改动最小，0.4.0 上连接器能加载。
   - 为何被否：0.4.0 上列表行不再有 `forgeWorktree`，工作树分支徽标静默消失，而这是上一片刚交付的能力。
2. **保留 `>=0.3.0-rc.1 <0.5.0-0` 继续覆盖 rc.1–rc.3**
   - 最强理由：老 rc 用户不用停在旧版。
   - 为何被否：用户明确支持窗口从 rc.4 起；rc.1–rc.3 的差异（`page` 别名、旧模型目录）已被 0.1.37/0.1.38 的
     不可变版本覆盖，继续背兼容分支只增加探针矩阵与维护面。
3. **在 connector 侧把 `sessionWorktree` 重命名/折叠成 `forgeWorktree` 一个键再发给手机**
   - 最强理由：App 侧零改动。
   - 为何被否：与 ADR-0416 否掉的「连接器侧折叠展示规则」同一条纪律 —— 连接器原样搬运宿主投影键，
     客户端按版本兼容读取。

## Consequences

- 收益：connector 0.1.39 在 DSH 0.3.0-rc.4+ 与 0.4.0 线（含 0.4.0-alpha.1）都能通过加载前准入；
  0.4.0 宿主上会话行 worktree 徽标与 forge 变更请求徽标继续可用；宿主探针矩阵与升级指南审计留下可复跑的判据。
- 代价：白名单 7 → 8 键（rc.4/rc.5 行多不出字节，因为那些宿主没有 `sessionWorktree`；0.4.0 行没有
  `forgeWorktree`）；devDependencies 与 lockfile 抬到 0.4.0-alpha.1 的预发布包；
  `verify-host-compat.mjs` 每次跑要装三套隔离宿主包（约 1–2 分钟）。
- 边界：0.4.0-alpha.1 的验证覆盖到「真实宿主挂载 + 管理面 200 + 插件中心 settings/pluginManager 探针 +
  forgePanel 适配器 + 包边界方法契约」；**没有**在 0.4.0 宿主上跑手机端 E2EE 全链路（需配对真机连到
  0.4.0 宿主），真机回归仍是 0.3.0-rc.5 桌面宿主 + v0.2.29 APK。

## 代码入口回指

- `connector/package.json`（版本 0.1.39；`engines.dsh` 与 DSH peer `>=0.3.0-rc.4 <0.5.0-0`；devDeps 0.4.0-alpha.1）
- `connector/src/protocol/session-row.ts`（`SESSION_ROW_PROJECTION_KEYS` 8 键：`forgeWorktree` + `sessionWorktree`）
- `app/lib/wire/rpc/session.dart`、`app/lib/model/session_forge.dart`（`sessionWorktree ?? forgeWorktree`）
- `connector/tests/manifest-compat.test.ts`、`connector/tests/session-row-payload.test.ts`、`app/test/session_forge_test.dart`
- `connector/tools/verify-host-compat.mjs`、`connector/tools/verify-plugin-center-host.mjs`、`connector/tools/verify-forge-host.mjs`

## 验证

- `cd connector && pnpm exec tsc --noEmit` → 0 错误；`pnpm build` → `lib/index.js` 构建成功；
  `pnpm test` → **1012 / 1012**。
- `node connector/tools/verify-host-compat.mjs` → 3 个真实宿主包边界（`0.3.0-rc.4` / `0.3.0-rc.5` /
  `0.4.0-alpha.1`）全部 PASS：`evaluatePluginCompatibility` 接受 `connector/package.json`；
  `SessionController`（cancel/create/events/follow/fork/list/projections/prompt/rename/selectModel/updateQueue）、
  `WorkspaceController`（archiveSession/delete/follow/insertBefore/insertSessionBefore/pinSession/rename/
  unarchiveSession/unpinSession）、`SubagentRuntime`（listDescendants/prompt）方法契约齐备；
  `ModelController.catalog()` 返回真实目录；`SessionStore` + `SessionProjectionRegistry` 快照可读。
- `node connector/tools/verify-forge-host.mjs`（rc.5 与 0.4.0-alpha.1 各一次）→ `connectorStatusHttp: 200`、
  `forgePanelBaseline: { frameType: 'baseline', isArray: true, count: 0 }`、
  `connectorForgeAdapter: { adapter: 'ok' }`。
- `node connector/tools/verify-plugin-center-host.mjs`（rc.5 与 0.4.0-alpha.1 各一次）→
  rc.5 `bundles: 29 / 21 / 19`、0.4.0-alpha.1 `bundles: 28 / 20 / 18`，两者 settings 三组读写与
  官方可选 bundle 启停闭环全部通过。
- `cd app && dart format --output=none --set-exit-if-changed lib test` → 0 改动；
  `dart analyze --fatal-infos lib test` → 无告警；`flutter test --no-pub --timeout 60s` → **2186 / 2186**
  （新增 `sessionWorktree` 解码 1 条）。
- `node app/tools/verify-platform-boundary.mjs` → 1218 项 PASS；`node app/tools/verify-size.mjs` → PASS；
  `node app/tools/verify-rpc-single-caller.mjs` → PASS；`node mock/proto/tools/verify-icons.cjs` → PASS。

## 后续

当前连接器版本线已由 [ADR-0419](0419-connector-dsh-04-rc1.md) 取代（2026-12-28：当前源码 `0.1.40` 收窄为
`>=0.4.0-rc.1 <0.5.0-0`，补 0.4 RC1 的任务与文件面契约；`0.1.39` 的窗口、worktree 双键兼容继续对已发布版本有效）。
