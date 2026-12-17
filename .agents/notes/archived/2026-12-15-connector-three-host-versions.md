# Agent Note: 连接器用精确白名单兼容三条 DSH 宿主版本

Status: archived

> Superseded by `.agents/notes/implemented/2026-12-17-connector-dsh-03-semver-range.md`（连接器聚焦 0.3 线标准 SemVer 范围 `>=0.3.0-rc.1 <0.4.0-0`，移除 `0.2.2-rc.5` 兼容分支）。

## Problem

连接器原先只对着 `0.2.2-rc.5` 编译，并用一条 `0.2.2` 线范围声明兼容性。DSH `0.3.0-rc.1/rc.2`
把模型目录从 `SessionController.modelCatalog()` 移到 `ModelController.catalog()`；如果只放宽
`engines.dsh`，插件虽然能加载，模型目录会因旧方法不存在而静默退化为空。原有 manifest 测试也把
peer 与 dev 依赖合并成“单一版本”，无法表达一个 rc2 构建基线服务三个明确宿主版本。

## Decision

发布一个新的连接器版本，以精确白名单同时支持 `0.2.2-rc.5`、`0.3.0-rc.1`、`0.3.0-rc.2`；
开发类型基线固定在 `0.3.0-rc.2`，模型目录按服务存在情况选择新旧入口，手机协议不变。

准入门槛（可机械判定）：

1. `engines.dsh` 与 DSH peer range 双向等价于三个 `=version` 条目的 OR；rc6、正式版、嵌套
   prerelease 等未列版本必须被拒。
2. 0.3 有 `modelController.catalog()` 时优先调用它；仅在该服务不存在时调用 rc5 的
   `sessionController.modelCatalog()`；新入口失败不回退旧入口。
3. rc5 与 rc2 的模型目录适配测试、宿主事件失效测试、manifest 白名单测试全部通过；
   `pnpm exec tsc --noEmit`、`pnpm build`、`pnpm test` 作为发布门禁。

## Alternatives considered

1. **把范围放宽到一个连续区间**
   - 最强的理由：写法短，未来同一 minor 的 rc 不需要再次改 manifest。
   - 为何被否：`includePrerelease` 会放行未测试的 rc6、正式版和嵌套 prerelease；这次用户明确只要求三个版本，
     连续区间无法机械保证边界。
2. **为 rc5、rc1、rc2 各发一个插件版本**
   - 最强的理由：每个产物都可用单一依赖和单一类型基线，失败面最小。
   - 为何被否：三版本的已确认差异只有模型目录服务迁移，适配层可在运行时按服务存在情况选择；拆成三份会重复维护协议与发布流程。
3. **扩展手机协议传递 `agentAvailable` / `formatStatus`**
   - 最强的理由：手机可以提前展示冷会话迁移状态。
   - 为何被否：手机当前没有迁移动作或消费者；这会扩大 connector/App wire 契约与 fixtures，
     与三版兼容的硬断点无关，故保留现有逐字段过滤。

## Consequences

- 收益：同一个新产物可被三个明确 DSH 版本加载；0.3 模型目录恢复可用，rc5 旧入口保持可用；
  未测试版本仍在加载前被拒绝。
- 收益：依赖锁与 rc2 的 Cordis/Schemastery/Zod 类型树一致，测试不再把 peer 与 dev 基线混为一谈。
- 代价：每次要支持新 rc 或正式版都必须显式增加白名单、真实核对 API 并重新发布；范围不会自动跟随。
- 代价：开发依赖使用 rc2，旧 rc5 的类型差异只能由兼容适配与定向测试覆盖，不能靠单一旧版 tsc 证明三版全部行为。
- 代价：rc2 测试工具链带来 `koffi` 的可选构建脚本；workspace 明确将它与既有 `esbuild` 一样设为不执行，测试不依赖原生构建产物。
