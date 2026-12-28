# Agent Note: 连接器切到 DSH 0.3 线标准 SemVer 范围（`>=0.3.0-rc.1 <0.4.0-0`）

Status: implemented
Date: 2026-12-17

## Problem

连接器先前使用精确白名单（`=0.2.2-rc.5 || =0.3.0-rc.1 || =0.3.0-rc.2`，见已归档笔记 `.agents/notes/archived/2026-12-15-connector-three-host-versions.md`）。当 DSH 发布小迭代 `0.3.0-rc.3` 时，连接器依赖的全部宿主接口并无破坏性变更，但 `dsh-app-boot` 在加载前按 `engines.dsh` 直接拒绝挂载，导致每次小 rc 都要为了改一行版本标签重新发版；同时为了兼容已过时的 `0.2.2-rc.5`，适配层还要维持旧的 `sessionController.modelCatalog()` 分支。

## Decision

连接器不再跨大版本维持 `0.2.2-rc.5` 兼容分支，聚焦最近三个经过实测的 0.3 线版本（`0.3.0-rc.1` / `0.3.0-rc.2` / `0.3.0-rc.3`），并将 `engines.dsh` 与 `@deepseek-ai/dsh-typert-protocol` peer range 改为 DSH 官方文档推荐的标准 0.3 线 SemVer 区间 `>=0.3.0-rc.1 <0.4.0-0`（开发构建基线升至 `0.3.0-rc.3`）；移除 `0.2.2-rc.5` 的 `sessionController.modelCatalog()` 兼容分支，模型目录统一走 `modelController.catalog()`。

准入门槛（可机械判定）：

1. **区间边界可证**：`connector/tests/manifest-compat.test.ts` 双向证明 `engines.dsh` 与 DSH peer range 严格等价于 `>=0.3.0-rc.1 <0.4.0-0`——放行 `0.3.0-rc.1` / `rc.2` / `rc.3` / 后续 `0.3.x`，拒绝 `0.2.2-rc.5`、`0.3.0-rc.0` 与 `0.4.0-alpha.1`+（用 `<0.4.0-0` 防止 `includePrerelease: true` 误放 `0.4.0-alpha.1`）。
2. **三版真实宿主探针全绿**：`node connector/tools/verify-host-compat.mjs` 对 `0.3.0-rc.1` / `0.3.0-rc.2` / `0.3.0-rc.3` 三版真实 npm 包的 `evaluatePluginCompatibility`、`ModelController.catalog()`、`SessionStore` 与 `SessionProjectionRegistry` 全部通过。
3. **净删除旧分支**：`connector/src/dsh/models.ts` 与 `caps.ts` 删除 `0.2.2-rc.5` 专属 fallback；`pnpm exec tsc --noEmit`、`pnpm build`、`pnpm test` 全部通过。

## Alternatives considered

1. **继续用 `=version || =version` 精确白名单（只把 `0.2.2-rc.5` 换成 `0.3.0-rc.3`）**
   - 最强的理由：机械杜绝任何未经实测的未来小版本加载，零意外风险。
   - 为何被否：DSH 在 0.3 线内每出一个新 rc 或补丁都会把完全兼容的插件拦在门外，逼迫用户手动豁免或维护者高频空发版；DSH 官方发布文档（`docs/user/develop/basic/publish.zh.md:66`）本就推荐按 minor 线声明 SemVer 范围（`>=0.3.0-rc.1 <0.4.0-0`）。
2. **同时继续在主分支保留 `0.2.2-rc.5` 与 `0.3.0-rc.1~rc.3` 跨线兼容**
   - 最强的理由：停留在 `0.2.2-rc.5` 的用户可以直接装最新版插件。
   - 为何被否：`0.2.2` 与 `0.3.0` 之间存在服务搬迁与依赖树分叉，继续跨大版本背历史分支会持续放大源码与测试矩阵复杂度；`0.2.2` 老用户由 npm 上已发布的不可变版本 `0.1.35`（`>=0.2.2-rc.5 <0.2.3-0`）继续服务即可，宿主插件市场会自动为旧版宿主挑选最高兼容版。
3. **把 `engines.dsh` 写成 `>=0.3.0-rc.1` 不设上界**
   - 最强的理由：以后跨到 0.4、1.0 也不用改标签。
   - 为何被否：DSH 0.x 阶段每个 minor（0.2 → 0.3 → 0.4）都会有真实破坏性 API 变更，不设 `<0.4.0-0` 上界会在 0.4 发布后放行不兼容版本导致运行时静默失效或崩溃。

## Consequences

- 收益：
  - 0.3.x 内的小 rc（如未来的 `0.3.0-rc.4`、`0.3.0`、`0.3.1`）只要未破坏宿主接口即可直接挂载，不再因版本标签拦住新版；
  - 删掉 `0.2.2-rc.5` 旧模型目录兼容分支与双轨测试逻辑，代码与测试更干净；
  - `0.4.0-alpha.1`+ 仍会在加载前被 `<0.4.0-0` 准确拦住。
- 代价：
  - 若 DSH 在 0.3.x 线内发生罕见的破坏性改动，旧版插件会先通过版本校验并在运行期靠能力位降级或报错，需要及时跟进适配并收紧下界；
  - 新版插件不再服务 `0.2.2` 线（老用户停留在已发布的 `0.1.35`）。
- **被取代的旧笔记**：`.agents/notes/archived/2026-12-15-connector-three-host-versions.md`（原三版精确白名单与 `0.2.2-rc.5` 兼容分支决定被本篇取代）。
- **部分被取代**：[ADR-0418](0418-connector-dsh-040-compat.md)（2026-12-25：支持窗口改为 `>=0.3.0-rc.4 <0.5.0-0`，纳入 0.4.0 线并去掉 rc.1–rc.3；「engines.dsh 用 SemVer 区间、只看 engines.dsh」的结论继续有效）。
- **当前版本线由 [ADR-0419](0419-connector-dsh-04-rc1.md) 取代**（2026-12-28：0.1.40 聚焦 0.4.0-rc.1+ 线；本篇继续记录已发布的 DSH 0.3 插件版本）。
