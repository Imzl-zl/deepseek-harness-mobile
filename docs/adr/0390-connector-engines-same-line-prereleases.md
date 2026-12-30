# Agent Note: `engines.dsh` 的「线」按 minor 算，同线更靠后的 rc 一律放行

Status: archived — superseded by [ADR-0391](0391-dsh-022-rc5-raise.md)
Date: 2026-12-03

> **本文的结论已被取代**：同日晚些时候实测发现 `0.2.2-rc.5` 真的破坏了子代理面
> （`SubagentRuntime.listChildren` 被删、`prompt` 请求去掉 `parentSessionId`/`mode`），
> 连接器因此把下界抬到了 `rc.5`（`>=0.2.2-rc.5 <0.2.3-0`）。
> 本文「同线更靠后的 rc 一律放行」的结论**在相容的 rc 之间仍成立**，但「rc.1 与 rc.5 等价」不成立。
> 现行结论见 `docs/adr/0391-dsh-022-rc5-raise.md`。

## Problem

`connector/package.json` 写 `engines.dsh: ">=0.2.2-rc.1 <0.2.3-0"`，语义本来就是「0.2.2 整条线」：
`0.2.2` 的每个 rc 与正式版都兼容，只挡 `0.2.3` 起。但 `connector/README.md` 的「要求」表仍停在上一版的
`>=0.2.1-rc.5 <0.2.2`（0.2.1 线的写法），安装示例的 tgz 也还指着 `0.1.9`。npm 包页渲染的就是这份 README，
于是用户读到的结论是「只支持 0.2.1」 —— issue #17「更新一下依赖，支持 0.2.2-rc5」就是这么来的。

事实核查（2026-12-03，本机宿主 `dsh --version` = `0.2.2-rc.5`，`desktop` profile 装的是 `0.1.32`）：
`semver.satisfies('0.2.2-rc.5', '>=0.2.2-rc.1 <0.2.3-0', { includePrerelease: true })` = true；
`0.2.2` 正式版 = true；`0.2.3-0` / `0.2.3-rc.1` = false。判定入口是
`packages/boot/app-boot/src/plugin-compatibility.ts:52`，且 `engines.dsh` 存在时 peer 被忽略（`:57-61`）。

## Decision

兼容范围按 **minor 线** claim，不按「某个具体 rc」claim：`engines.dsh` 的下界是**被测的那个精确版本**，
上界是下一条线的 `-0`；同一条线上更靠后的 rc 与正式版都算兼容，不为每个新 rc 重新论证或重发版本。

准入门槛（可机械判定）：

1. `connector/tests/manifest-compat.test.ts`「下界就是被测版本」：`semver.minVersion(engines.dsh)` 必须
   等于 `@deepseek-ai/dsh*` 依赖钉的那个版本；写得更低等于 claim 一个没测过的旧版本。
2. 同文件「上界挡住下一条线」：`patch + 1` 的 `-0` / `-alpha.0` / `-rc.1` 与正式版**全部**被拒。
3. 同文件「同线更靠后的预发布与正式版都放行」：由上界版本的 rc 号派生探针（当前派生出 `0.2.2-rc.5`），
   与线末正式版（`0.2.2`）都必须判兼容。探针先断言自身合法且晚于下界，避免空转。
4. `connector/README.md` 的「要求」表必须与 `package.json` 的 `engines.dsh` 逐字一致 —— 这份 README
   就是 npm 包页正文，它是用户唯一会读到的兼容声明。

## Alternatives considered

1. **把 `devDependencies` / `peerDependencies` 的 `0.2.2-rc.1` 抬到 `0.2.2-rc.5`，让 issue 看起来「被处理了」**
   - 最强的理由：宿主确实已经是 rc.5，依赖清单跟着走最省心，也免得每次被问「你怎么还钉 rc.1」。类型检查贴着最新 rc，能提早看到签名变化。
   - 为何被否：**抬它不会让范围更宽，只会更窄。** 实测（2026-12-03）：把 `package.json` 里的 DSH 依赖改成 `0.2.2-rc.5` 而 `engines.dsh` 不动，
     `manifest-compat.test.ts` 的「下界就是被测版本」当场变红（`AssertionError: engines.dsh 的下界不是被测版本 0.2.2-rc.5`）；
     按这条契约把下界也抬到 rc.5，`engines.dsh` 就成了 `>=0.2.2-rc.5 <0.2.3-0`，
     `0.2.2-rc.1` ~ `0.2.2-rc.4` 的用户被**从「兼容」判成「不兼容」**。用一次收窄去回应「支持一下 rc5」，方向是反的。
   - 为何被否（成本侧）：它确实会影响产物 —— 查过 `connector/lib/index.js`，外部依赖只剩 `@deepseek-ai/schemastery` / `qrcode` / `ws` / `zod`，
     `credentialKey`、`defineDomain`、`domainTable` 都是被内联进产物的（`function credentialKey(...)` 直接出现在产物 L1872），
     所以抬版本会改动产物字节，必须重跑 tsc/build/test。而 npm 上 rc.5 各包**确实存在**（不是没发版，这条我一度怀疑错了）。
     抬线的完整核对（逐条读 `docs/upgrade-guide/<版本>/*`）本轮做了一半：rc.4 的 `workspace-write` 边界与 rc.5 的 `list_agents` 形状变更都查过，
     connector 不受影响（前者它把 `cwd` 从 `ChangesSummaryView` 里剔掉、后者它读投影不读工具结果），但真机 e2e 没人做。
2. **把上界放宽成 `>=0.2.2-rc.1`（无上界）或 `<0.3.0`**
   - 最强的理由：一次声明管很久，宿主往后升多少 rc 都不用管，也不会再有人问「支持 xxx 吗」。
   - 为何被否：这正是 2026-10-31 与 2026-11-05 两篇笔记已经否过的「claim 没测过的线」（`.agents/notes/archived/2026-11-05-connector-engines-upper-bound.md`）。
     issue #17 不构成新证据：它证明的是**文档写错**，不是**范围太窄**。要放开得先有跨 minor 的实测。
3. **只改 README，不加用例**
   - 最强的理由：改一行字就够，用例已经有三条，再加一条是重复。
   - 为何被否：现有两条只钉住「下界 = 被测版本」与「上界挡住下一条线」，**恰好不检查同线内更靠后的 rc**。
     变异校验证实：把范围改成 `<0.2.2-rc.5`（排除 rc.5，正是 issue 担心的情形）或 `<0.2.2`（丢掉正式版），
     原有用例全绿、只有新用例红。也就是说缺的这条断言正是这次问题的形状，不补就会再被问一次。

## Consequences

- 收益：范围与声明一致，issue #17 这类问题有机械答案（`docs/cookbook/release.md` 的版本矩阵 + README 的要求表 + 一条用例），不需要每次口算 semver。
- 收益：宿主在同一条线上追 rc（`rc.1` → `rc.5` → 正式版）不再需要我们用任何动作回应，也不会再出现「README 说不行、实际能装」的矛盾。
- 代价：`lib/` 是 `.gitignore:17` 忽略的构建产物，验「抬版本改没改产物」得本地重跑 `pnpm build` 再比字节，CI 只验构建成功与否，不锁产物指纹。
- 代价：新增用例把 `semver.gt` 与 `parse().prerelease` 一起用上，`tests/manifest-compat.test.ts` 里手写的 `semver` 签名又多两个函数；手写签名可能与真实 API 漂移（与 `.agents/notes/archived/2026-11-05-connector-engines-upper-bound.md` 同一笔旧账）。
- 代价：README 的要求表与 `package.json` 成了两处同一个事实，靠人工同步。真要机械判定就得让 CI 读 README 的表格，收益不抵复杂度，暂时只靠第 4 条门槛写在契约里。
- 代价：npm 包页的 README 要等下次发版才更新，在那之前 npm 上仍显示旧表 —— 因此 issue 回复里直接给出了 GitHub 上的现行值与实测结论。

## 迁移关系

- 相关结论已被 [ADR-0391 0391-dsh-022-rc5-raise](0391-dsh-022-rc5-raise.md) 取代：实测 rc.5 不相容后，“同线更靠后的 rc 一律等价”结论失效。
- 本篇关于“同线未验证版本先放行”的准入原则，已由 [ADR-0422](0422-connector-same-line-unverified-versions.md) 在 DSH 0.4 线上重新采用；0.2 线的旧结论与版本相容性仍由 ADR-0391 取代。
