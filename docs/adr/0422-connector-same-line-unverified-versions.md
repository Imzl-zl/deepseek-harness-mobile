# 同一 DSH 版本线的未验证版本先放行

Status: implemented
Date: 2026-12-30

## Problem

宿主更新时，连接器如果用精确版本白名单或把未验证版本写进拒绝表，DSH 会在加载连接器之前直接跳过它。
当这次宿主更新没有触碰连接器调用面时，用户仍然会失去手机通道，而且没有机会让真实运行结果暴露问题。

当前 `connector 0.1.40` 的范围 `>=0.4.0-rc.1 <0.5.0-0` 已经会放行 `0.4.0-rc.2`、后续 0.4 正式版和
`0.4.1-alpha.1`。测试与文档却把“0.4 alpha”整体写成拒绝，和实际准入行为不一致。

0.3 与 0.4 仍存在真实的 API 形状差异。0.3 的 `WorkspaceFiles` 接受相对字符串路径，0.4 接受绝对
`WorkspaceLocation`。因此“同线版本先放行”只适用于当前 0.4 线，不能借此把 0.3 旧适配器和 0.4 新适配器合进一个未经验证的运行时分支。

## Decision

1. 保留 `connector/package.json` 的 `engines.dsh` 与 DSH peer range `>=0.4.0-rc.1 <0.5.0-0`。
   `0.4.0-rc.1` 之后的 RC、正式版和同线预发布版本先通过加载前准入，即使它们尚未进入真实宿主探针矩阵。
2. 真实宿主探针用于发现 API 破坏和记录证据，不作为同一 0.4 线版本的加载前拒绝名单。出现运行期错误时保留原始错误，让问题可诊断，不添加静默降级。
3. 跨到 0.5 线仍在加载前拒绝。0.3.0-rc.5 继续使用已发布的 `connector 0.1.39`，0.4 RC 继续使用 `connector 0.1.40`，不在当前包中恢复旧版 `WorkspaceFiles` 分支。
4. manifest 测试把 `0.4.1-alpha.1` 作为“先放行”的回归样本，文档明确区分“已探针验证”和“不会在加载前拦截”。

## Alternatives considered

1. **精确白名单，只放行 `0.3.0-rc.5`、`0.4.0-rc.1`、`0.4.0-rc.2`**。
   - 最强理由：能避免把未经探针验证的版本写成兼容。
   - 未采用：宿主只要发布一个未改变连接器调用面的新 RC，插件就会在加载前消失，用户无法获得运行期证据。

2. **取消上界，放行所有未来宿主版本**。
   - 最强理由：不会因为版本号升级而失去插件。
   - 未采用：0.3 到 0.4 已经出现真实参数和 scope 形状变化，跨 minor 线继续放行会把确定的 API 断点伪装成兼容。

3. **一个 connector 同时恢复 0.3 和 0.4 的运行时适配**。
   - 最强理由：用户无需在两条版本线上选择插件。
   - 未采用：需要按宿主形状分流 `WorkspaceFiles`、模型目录和任务语义，并补三宿主真实探针。当前已有不可变版本线能完成同一目标，继续混合会扩大维护面。

## Consequences

- 0.4 线的新版本不会因为缺少探针记录而在加载前失去手机通道。
- 未验证版本如果真的改变了连接器调用面，问题会在运行期暴露，不能把“先放行”理解成已经完成兼容验证。
- 0.5 仍然是明确的加载边界，跨线兼容需要新的适配和决策记录。
- 旧版宿主继续由不可变 connector 版本服务，当前源码不承担两套 `WorkspaceFiles` 参数形状。
- 本决定部分更新 [ADR-0419](0419-connector-dsh-04-rc1.md) 对“0.4 线只描述 RC 与正式版”的文字口径；其 0.4 文件适配、任务语义和验证要求继续有效。
- 本决定重新采用 [ADR-0390](0390-connector-engines-same-line-prereleases.md) 中“同线未验证版本先放行”的准入原则，但不恢复它关于 0.2 线版本相容的结论。`0.3` 与 `0.4` 的已知 API 断点仍按版本线隔离。

## Code and document entry points

- `connector/package.json`：0.4 线 `engines.dsh` 与 peer range。
- `connector/tests/manifest-compat.test.ts`：同线未验证预发布样本与跨线拒绝样本。
- `docs/cookbook/release.md`：加载前准入、探针验证和版本矩阵说明。
- `docs/subsystems/connector-and-relay.md`：connector 版本线与宿主兼容边界。
- `connector/src/dsh/files.ts`：0.4 `WorkspaceLocation` 适配入口。
- `connector/tools/verify-host-compat.mjs`：当前真实探针矩阵覆盖 `0.4.0-rc.1` / `rc.2`。
