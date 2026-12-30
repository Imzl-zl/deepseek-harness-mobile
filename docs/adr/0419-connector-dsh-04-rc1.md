# 连接器 0.1.40 切到 DSH 0.4 RC 线

Status: implemented
Date: 2026-12-28

## Problem

已发布的 `0.1.39`（[ADR 0418](0418-connector-dsh-040-compat.md)）把范围放宽到 `>=0.3.0-rc.4 <0.5.0-0`，并在 0.4.0-alpha.1 上做过包级/宿主探针，但当时没有迁移文件适配器，也没有按 0.4 的任务可见性语义处理任务清单。DSH 0.4 把前台附着任务从可见任务清单中移出，新增 `detached` 生命周期事件，并在 `JobView` 提供 `description`（`packages/jobs/jobs/src/view.ts:74-86`、`packages/jobs/jobs/src/types.ts:271-279`）。若只放宽版本范围，连接器会把 attached 任务错误显示为后台任务，也会错过它转为后台任务时的清单更新。

同一轮升级里，`workspaceFiles` 的 RPC 改为 `(workspaceFileScope, location: { path, hostId? }, ...)`，`location.path` 必须是绝对路径（`packages/api/workspace-files/src/types.ts:14-19`、`scope-auth.ts:47-51`），scope 从 `{sessionId, workspaceRoot}` 变为 `{sessionId, roots: [{ host, rootDir }]}`（`scope-auth.ts:36-41,270-277`）。`0.1.39` 的适配器仍按 `(scope, path, ...)` 调用；手写收窄接口让 `tsc` 看不到签名漂移，单测和探针也只检查方法存在，直到真机才在 `location.path` 上失败。

0.4 还提供流式会话搜索与队列恢复（`packages/api/session-controller/src/index.ts:241-244,368-370`）、多目录工作区编辑（`packages/api/workspace-controller/src/index.ts:141-158`）以及辅助模型目录信息（`packages/api/settings-controller/src/models.ts:70-72`）。这些入口尚无对应的移动端协议与界面，本次保留为未接入能力，不伪装成已对齐。

## Decision

连接器源码版本升至 `0.1.40`，开发依赖使用 DSH `0.4.0-rc.1`、Cordis `4.3.0` 与 Schemastery `3.21.0`；App 版本升至 `0.2.30+33`。当前源码的兼容范围切为 `>=0.4.0-rc.1 <0.5.0-0`，只面向 0.4 RC1 及后续 0.4.x；`0.3.0-rc.4+` 与 `0.4.0-alpha.1` 继续由已发布的不可变版本 `0.1.39` 服务，`0.3.0-rc.1`–`rc.3` 由 `0.1.38` 服务。任务列表过滤无主任务与 `attached` 任务，接收 `detached` 后刷新任务清单，透传宿主 `description` 并在手机任务行显示。

工作区文件面改用 `@deepseek-ai/dsh-api-workspace-files` 的真实 `WorkspaceFiles` 类型收窄（`Pick<WorkspaceFiles, 'list' | 'read'>`），并把该包加进 devDependencies。适配器把手机协议的相对路径按 `scope.roots[0]` 拼成绝对 `location.path`，exec-host 绑定时带上 `hostId`；绝对路径原样下传，回包仍保持相对路径。`list` 的越界围栏交给宿主对 `roots` 判断，`read` 保持 DSH 0.4 的不设工作区围栏语义。封闭错误表（TS `ERROR_TABLE`、Dart `ErrorCode`、契约 §3.1）补齐 0.4 list/read 可达的四个 `workspace-file/*` 码：`outside-workspace`、`not-directory`、`host-not-authorized`、`host-unavailable`。真实宿主探针覆盖 `0.4.0-rc.1`，并从安装包的类型声明断言 `WorkspaceFiles.list/read` 的 `WorkspaceLocation` 签名。

## Alternatives considered

1. **继续留在 0.3 线并只补测 `0.3.0-rc.5`**。最强理由是 0.3 RC5 没有发现本连接器当前调用面上的破坏变化，升级改动更小。未采用的原因是这会继续拒绝用户指出的最新 RC `0.4.0-rc.1`，也无法跟随任务的 attached/detached 新语义。
2. **同一插件同时覆盖 0.3 与 0.4（沿用 0.1.39 的范围）**。最强理由是用户无需为宿主升级换插件，且 0.1.39 已经这样发布。未采用的原因是任务与文件适配需要按 0.4 RC1 的契约实现，继续声明 0.3 会承诺未经本次实测的宿主；0.3 与 0.4 alpha 用户继续留在已发布的 `0.1.39` 即可。
3. **只允许精确版本 `=0.4.0-rc.1`**。最强理由是避免把未经探针实测的后续版本标为兼容。未采用的原因是项目已有按 minor 线声明标准 SemVer 范围的决定，见 [ADR 0410](0410-connector-dsh-03-semver-range.md)。
4. **只修调用点、继续手写收窄接口**。最强理由是改动最小，不必增加一个 devDependency。未采用的原因是这次破坏正是被手写接口加上"只验方法存在"的探针漏掉的；真实类型让 `tsc` 在签名漂移时报错，探针再从真实包的类型声明核对参数形状。

## Consequences

- DSH 0.4 RC1 加载准入、真实 API 包边界（含 `WorkspaceFiles.list/read` 的签名声明）、连接器类型检查与任务行可见性都纳入验证。
- 工作区文件面的路径换算（空路径 / 相对路径 / exec-host / 绝对路径）与八个文件错误码的抬升有单测；四道错误码门禁同步到 40 个码。
- 手机协议仍是相对工作区的路径，0.4 的绝对 `WorkspaceLocation` 只出现在连接器适配层。后续接 `readBytes` / `changes` 时不能绕过 `locationOf` 的 `hostId` 绑定。
- 后续 0.4 RC 与正式版会按范围通过加载准入，仍需在发布或宿主更新时运行真实宿主探针；版本范围本身不证明未来 API 兼容。
- 会话全文搜索、队列恢复、多目录工作区编辑和辅助模型设置仍未接入移动端通道。是否加入取决于对应移动端功能面，而不是宿主提供了 API 就自动增加入口。
- `0.3.0-rc.4+` 与 `0.4.0-alpha.1` 由已发布的 `0.1.39` 服务，本次探针只验证 `0.4.0-rc.1`；0.1.39 的窗口与 0.1.40 的收窄互不矛盾，插件管理按宿主版本选择最高兼容版。

本篇取代 [ADR 0418](0418-connector-dsh-040-compat.md) 对当前连接器版本线的结论（把当前源码窗口收窄到 `>=0.4.0-rc.1 <0.5.0-0`，并补上任务与文件面的 RC1 契约）；0418 继续记录已发布的 `0.1.39`。0418 曾部分取代 [ADR 0410](0410-connector-dsh-03-semver-range.md)，0410 对已发布 0.3 插件版本仍有效。

本篇关于“0.4 线只按已验证 RC 与正式版描述”的口径，已由 [ADR-0422](0422-connector-same-line-unverified-versions.md) 部分取代。同线未验证预发布版本的加载准入改为先放行，文件适配、任务语义和真实探针要求继续有效。

## 验证

- `cd connector && pnpm exec tsc --noEmit && pnpm build && pnpm test` → 类型检查、构建通过；**1017 / 1017** 全过。
- `node connector/tools/verify-host-compat.mjs` → **PASS**（真实 `0.4.0-rc.1` 包边界）：加载准入、
  `SessionController` / `WorkspaceController` / `SubagentRuntime` 方法契约、`ModelController.catalog()`、
  `JobController`、Session/投影快照，以及 `WorkspaceFiles.list/read` 的
  `(workspaceFileScope, location: WorkspaceLocation, ...)` 类型声明断言全部通过。
- App：`dart format` 485 个文件无改动；`dart analyze --fatal-infos lib test integration_test` 无问题；
  `flutter test` **2186 / 2186**；平台边界 **1218** 项、尺寸棘轮、RPC 单调用者、图标、工具路径均通过。
- protocol / relay：fixtures **454**、loopback **26**、向量 **49**、P2P 向量 **42**；relay typecheck 与 **196** 条测试通过。
- 隔离 `DSH_HOME` + `npx @deepseek-ai/dsh@0.4.0-rc.1` 的 web 进程（真实 DSH 0.4 RC1 + 本地插件）与
  Android 真机（已装 App `0.2.28-v7`）局域网直连配对实测：文件页列出工作区根目录，读取根目录
  `README.md`、`docs/说明.txt` 均正确，二进制 `binary.bin` 显示「该格式文件暂时无法预览」；
  服务端 metrics 记录到 `file.list` / `file.read` 调用。`job.list` 调用成功但隔离工作区无任务，
  因此任务行 `description` 与 attached/detached 的真实显示未在真机上触发（由单测与真实宿主探针覆盖）；
  该次真机使用的是旧版本 APK，待发布的 v0.2.30 APK 未在真机安装。四个新文件错误码中真机只触发了
  `workspace-file/not-text`，其余路径由适配器单测覆盖。全程未调用 LLM。
