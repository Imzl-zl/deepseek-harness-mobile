# Agent Note: 配额逐帧读只收窄查询，不缓存账号额度

Status: implemented

## Problem

逐帧计费只需要账号的 `quota_bytes`，却经完整用户查询构造 11 字段记录。直接按连接快照或 TTL 缓存看似能消掉查询，但会把“库里调额后下一次读取立即生效”偷换成延迟生效；管理面的运行时覆盖也不能替代外部同步写库的实时性。

## Decision

保留每次额度查询同步读 SQLite，只把读取范围收窄为一列，并复用完整用户读取的 `numberOrNull` 解析器。

准入门槛：

1. [账号库入口](<../../../relay/src/accounts/db.ts#L273>) 启动时 prepare `SELECT quota_bytes FROM users WHERE id = ?`；[quotaBytesOf](<../../../relay/src/accounts/db.ts#L369-L372>) 返回数值 / `null` 明确不限 / `undefined` 用户缺失，不构造完整用户、不缓存、不新增索引或 schema。
2. [server 的 quota callback](<../../../relay/src/server.ts#L208-L212>) 是唯一被替换的业务读取；认证、账号状态、角色与已知主体检查继续使用完整用户记录。
3. 运行时 overrides 仍先于库值，缺失仍回落到 owner / default 配置；周期、`>=` 触顶、双向合账与“完整转发这一帧后再 cut”均未改变。
4. 先用真实账号库锁定三态读契约，再用现有账号 server 入口保护实时写库、管理员改额度与 paired WS 行为；不 mock 内部模块。

## Alternatives considered

1. 继续使用 `findById(id)?.quotaBytes`
   - 最强的理由：共用现成读取与解析入口，不增加库 API，业务语义已经正确。
   - 为何被否：热路径不消费其余字段，却承担完整行传回与用户对象转换；真实同输入对照证实这一部分有可消除的开销。
2. 按连接保存额度，或加 TTL 缓存
   - 最强的理由：命中后能完全省掉同步 SQLite 查询，理论上节省更多 CPU。
   - 为何被否：会延迟数值 / `null` 变更与缺失状态的可见性；必须保持既有每帧实时读语义，这不是本次优化能支付的行为代价。
3. 在 server 内另 prepare SQL 并解析额度
   - 最强的理由：调用点最短，不必扩展账号库接口。
   - 为何被否：存储细节会穿过库边界，并产生第二份 number / bigint / null 解析规则；现有账号库已经是这份事实的唯一入口。

## Consequences

- 收益：逐帧读取不再取得无关账号字段或构造完整用户；没有新增缓存一致性、失效、定时器或基础设施负担。
- 证据：在 Node v26.14.0、真实 `:memory:` SQLite 上，[独立对照基准](<../../../relay/tools/benchmark-quota.ts>) 对同一批 100,000 输入逐项比较通过，覆盖 12,308 次明确不限、1,538 次缺失及 4 种即时调额。两条路径各预热一批、交替顺序跑 7 轮，中位耗时从 220.260 ms 降到 100.659 ms，查询耗时约降 54.3%，比值 2.188；整次基准 2.954 s。这里只量查询，不能当成端到端 WS 提速。
- 回归证据：[三态账号库测试](<../../../relay/tests/accounts-core.test.ts#L100-L116>) 先因新 API 尚不存在而以 `undefined !== 100` RED，再通过；[真实 HTTP / paired WS 流程](<../../../relay/tests/accounts-server.test.ts#L242-L322>) 覆盖直接写库立刻生效、管理员调低后下一完整帧恰好触顶并以 4003 收口、取消上限后继续转发、缺失配置回落与 overrides 优先级。相关账号 / 计费测试共 25/25，工程与基准严格类型检查均通过。
- 代价：账号库多一个 API 与启动时 prepared statement；每次额度查询仍有一次同步 SQLite 读取和单列结果行分配。本次没有承诺消除查询，也没有改变既有认证或业务额度规则。
