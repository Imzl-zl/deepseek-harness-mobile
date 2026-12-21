# Agent Note: 连接器抬到 `0.2.2-rc.5` 的依赖基线，并接受下界随之收窄

Status: implemented
Date: 2026-12-03

## Problem

`connector` 的 DSH 依赖基线一直钉在 `0.2.2-rc.1`（`package.json` 的 `peerDependencies` /
`devDependencies`，以及 `pnpm-workspace.yaml` 的 `minimumReleaseAgeExclude`）。宿主早已到
`0.2.2-rc.5`（npm `latest` 与 `next` 都指向它），issue #17 因此提出「更新一下依赖，支持 0.2.2-rc5」。

把基线抬到 rc.5 时 `tsc` 立刻报三条错。**类型契约确实变了**，但当时据此得出的两个
「运行时会坏」的结论，事后逐条实测**都不成立**（2026-12-03 复核）：

1. `SubagentRuntime.listChildren` 在 rc.5 的原型上确实是 `undefined`
   （rc.1 的 `lib/index.js:3162` 有方法体），包内只剩自由函数（`list-children.ts:28`）。
   **但 `children()` 这个端口在全仓没有任何调用点** —— 0.1.32 的产物里 `.children(` 0 处。
   它是死代码，抬版本前就跑不到，**不会**在 rc.5 上抛 `TypeError`。
2. rc.5 的 `SubagentPromptRequest` 确实删了 `parentSessionId` 与 `mode`
   （`CONTROL_ID_SCHEMAS['subagent.prompt']` 只剩 `childSessionId` / `delivery`，`control.ts:15-17`）。
   **但多送这两个键不会导致拒绝**：zod 对象默认 `strip`，多余键被静默丢弃，
   用 rc.5 的 schema 对 0.1.32 的载荷 `safeParse` 结果是 `success: true`。

所以真实结论是：**类型契约变了，运行路径没变**。`tsc` 报错说明代码与宿主类型不一致，
不等于现有功能会崩 —— 这两件事当时被我混为一谈了。

**真正让下界必须收窄的是反方向**：rc.1 的 schema 里 `parentSessionId`（`invalid_type`）与
`mode: z.literal('continuable')`（`invalid_value`）都是**必填**。0.1.33 不再发送它们，
在 rc.1~rc.4 上 `safeParse` 会失败 —— 这才是「新代码在旧宿主上不可用」的实际机制。

**这三条都没有写进 rc.2~rc.5 的 41 条升级条目**（`listChildren` / `SubagentRuntime` 在所有
`guide.zh.md` 里 0 命中）。读文档发现不了，`tsc` 能发现类型不一致，但**能不能推出运行时影响，
必须再验一次代码可达性与库的实际行为**（本次是「有没有调用点」+「zod 是 strip 还是 strict」）。

## Decision

把三处基线一起抬到 `0.2.2-rc.5`，并按新形状改代码：

- `peerDependencies` / `devDependencies` / `pnpm-workspace.yaml` 的 DSH 条目 → `0.2.2-rc.5`。
- `engines.dsh` → `">=0.2.2-rc.5 <0.2.3-0"`（契约用例强制「下界 = 被测版本」）。
- 删除 `SubagentsPort.children` 与 `SubagentEntry`：宿主已无对应方法，且该端口**本就没有调用点**
  （直接子级一律读 `subagentCatalog` 投影，`docs/subsystems/subagent-page.md`）。留一个类型上都
  不存在的方法等于留一个假的读口。
- `SubagentDelivery` 去掉 `parentSessionId`；`prompt` 请求只发
  `requestId` / `childSessionId` / `delivery` / `content`。
- 版本号 `0.1.32` → `0.1.33`（发布产物要与旧版区分得开）。

准入门槛（可机械判定）：

1. `pnpm exec tsc --noEmit` 退出码 0 —— 对着 rc.5 的类型编译，破坏性变更会在这里红。
2. `pnpm build` 后 `connector/lib/index.js` 里 `listChildren` 出现次数必须是 **0**；外部 import 只应有
   `@deepseek-ai/schemastery` + Node 内建 + `qrcode` / `ws` / `zod`。
3. `pnpm test` 全绿（本次 944 项）。
4. `connector/tests/manifest-compat.test.ts` 三条：依赖版本单一、`minVersion(engines.dsh)` = 被测版本、
   下一条线的预发布与正式版全被拒。

## Alternatives considered

1. **只抬 `devDependencies`，`engines.dsh` 保持 `>=0.2.2-rc.1`**
   - 最强的理由：范围更宽，rc.1~rc.4 的用户不至于被踢；用户问的就是「支持 rc5」，不该顺手收窄。
   - 为何被否：`manifest-compat.test.ts` 的「下界就是被测版本」当场红（实测：
     `AssertionError: engines.dsh 的下界不是被测版本 0.2.2-rc.5`）。而且**反方向也有硬证据**：
     rc.1 的 `subagent.prompt` schema 把 `parentSessionId` 与 `mode` 列为必填，0.1.33 不再发送它们，
     在 rc.1~rc.4 上 `safeParse` 直接失败（`invalid_type` / `invalid_value`）。所以下界必须跟着抬，
     否则就是声明一个装上去必坏的范围。
2. **保留 `children()`，改成走 `subagentCatalog` 投影自己拼一份**
   - 最强的理由：端口形状不变，App 侧不用动。
   - 为何被否：`children()` 在生产代码里**没有任何调用点**（全仓 `port.children(` 只在
     `subagents-adapter.test.ts` 出现）；真正喂子代理页的是投影。为一个无调用者的方法造第二份
     直接子级真值，正好撞上「一个事实一个家」。
3. **保持 `0.2.2-rc.1` 基线，只改 README 说明「已支持 rc.5」**
   - 最强的理由：issue 的诉求能被满足，零代码风险，也不用发版。事实上 0.1.32 在 rc.5 上的
     **运行路径本来就是好的**（`children()` 无调用点、多余字段被 zod strip），这条方案比当时的
     判断更有道理。
   - 为何被否：它会让源码继续对着 rc.1 的类型契约写 —— `children()` 这类死代码留着、`prompt`
     继续发送宿主已删的字段。下一个真正调用这些路径的改动会踩上去，而那时更难查。
     但它**不是**「修复了用户正在遇到的崩溃」；本次发版的正当理由是让代码与类型契约对齐。

## Consequences

- 收益：源码与 rc.5 的类型契约重新对齐 —— 死代码（无调用点的 `children()`）删掉、`prompt` 请求
  不再发送宿主已删的字段。宿主升到 rc.5 后子代理投递按新形状工作。
- 代价：**支持窗口收窄**。`0.2.2-rc.1`~`rc.4` 的宿主会判不兼容（静默跳过、记入 `skippedBundles`）
  —— 这是有硬依据的：那些版本要求 `prompt` 必填 `parentSessionId` 与 `mode`，0.1.33 不发送。
  `0.1.32` 仍留在 npm 上给这些宿主用；`docs/cookbook/release.md` 的版本矩阵已加行说明。
  要真正「同时服务 rc.1 与新 rc」只能各发一版，本轮不做。
- 代价：`children()` 端口被删，`SubagentsPort` 少一个方法。若将来需要「直接子级 + 无活动态」，
  正路是投影，不是把方法加回来。
- 代价：升版号意味着**要发版**才能改 npm 上的既有内容。但要说清楚：**0.1.32 在 rc.5 上并没有
  被证实存在运行故障**（见 Problem 的实测），本次发版的收益是契约对齐，不是「修好了一个崩溃」。
- 落地：`connector-v0.1.33`（只改插件，按历史先例走 connector-only 标签）→ `publish-connector`
  run 成功，npm `latest` 已指向 `0.1.33`、provenance 已签（SLSA v1）。**该标签不触发
  `release.yml`**（那只认 `v*`），所以 GitHub Release 里没有 0.1.33 的 tgz ——
  与历史上 connector-only 发版一致，不是漏产物。
  `dist.fileCount` 7、解包 609,454 B；产物里 `listChildren` 0 处。
- 代价：`tsc` 对着 rc.5 类型编译，`@deepseek-ai/dsh-subagent` 的 `SubagentRuntime` 形状改动会
  继续以编译错误的形式暴露；这是期望行为，不是噪音。

## 迁移关系

- 本条取代 [ADR-0390 0390-connector-engines-same-line-prereleases](0390-connector-engines-same-line-prereleases.md)：实测 rc.5 不相容后，“同线更靠后的 rc 一律等价”结论失效。
