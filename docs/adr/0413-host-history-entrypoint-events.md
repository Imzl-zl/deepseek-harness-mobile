# Agent Note: 会话历史入口改用宿主的 `events`（`page` 是废弃别名）

Status: implemented
Date: 2026-12-18

## Problem

连接器读会话历史走 `SessionController.page(...)`（`connector/src/dsh/sessions.ts`）。这个方法在 0.3 线上一直是 `@deprecated`：rc.1 到 rc.4 的注释原文是「Use `events`; this entry point remains for existing Web callers」，实现体也直接转调 `historyController.events(...)`。master 已由 `a0a5d0b15a`（`refactor(api): 统一使用 session/events 读取会话历史`）整段删除，下一个宿主版本发布时 `tsc` 与运行期都会失效。

## Decision

适配层改调 `SessionController.events(request, signal)`，请求与返回不变：仍是 `SessionPageRequest` → `Promise<SessionEventsPage>`，两方法在 rc.4 里共用同一个实现体。端口名 `page` 保留 —— 那是本仓协议里「一页历史」的词（`session-page.ts` 与通道的 `session.page`），不是宿主词汇。

同时把「我们依赖宿主哪些方法」从三处副本收成一处：`connector/tools/verify-host-compat.mjs` 原先手抄 `['list','follow','page','projections','selectModel']`，改为从 `src/dsh/sessions.ts` / `src/dsh/projections.ts` 里抽 `controller.<method>(`，再在每个真实宿主包上逐个断言；版本矩阵补到 `0.3.0-rc.4`。

## Alternatives considered

1. **先留着 `page`，等 rc.5 真发布再改**
   - 最强的理由：rc.4 上这个方法还在、插件正在跑，改动只会落在尚未发布的分支，属于提前动生产代码。
   - 为何被否：`page` 从 rc.1 起就标了 `@deprecated`，master 已删；等到宿主发布才改会把本仓的发版日绑在宿主发版日上，而这次改动的行为差异为零（同一个实现体）。
2. **运行时特性检测：先试 `events`，不存在就回退 `page`**
   - 最强的理由：一个产物同时覆盖新旧宿主，不必赌 rc.5 的时间点。
   - 为何被否：`events` 在 rc.1–rc.4 与 master 上全部存在（`packages/api/session-controller/src/index.ts` 在四个 tag 上是同一个 blob），回退分支永远走不到；它还会把「宿主缺方法」从编译期错误降级成运行期静默降级，与「不新增宿主没有的兜底」冲突。
3. **只把 `engines.dsh` 收紧到 `<=0.3.0-rc.4`**
   - 最强的理由：不动代码，只改版本门禁，风险最小。
   - 为何被否：版本区间是 2026-12-17 那篇笔记定下的策略（`>=0.3.0-rc.1 <0.4.0-0`），为了保住一个已废弃的别名把区间钉死，等于用发版节奏换一行改名。

## Consequences

- 收益：宿主删掉别名时不需要再动适配层；宿主侧只剩 `events` 一个名字，端口层保留本仓的 `page` 词，两层不再用同一个词指两件事；探针的方法集随源码走，宿主再改名会在真实 npm 包上直接失败，而不是等手机端报错。
- 代价：探针用正则抽 `controller.<method>(`，适配层注释里若出现同名模式会产生误报，需要人工看一眼失败信息；`events` 若被 DSH 改语义（不只是改名），这次改动不多提供任何防护，仍需按 `docs/cookbook/release.md` §3 的抬线 playbook 逐条核对。
- 顺带修掉的漂移：`tools.md` 两处仍写 `connector@0.1.36` 的三版精确白名单（并指向已归档笔记）；`manifest-compat.test.ts` 头注释写「最近三个已验证版本」；`verify-host-compat.mjs` 与 `docs/cookbook/release.md` 写「三版」；`docs/subsystems/connector-and-relay.md` 等三处把宿主入口写成 `page()`，并引了错误的 `history.ts` 行号（`:77-112` 实际是子代理地址校验，分页实现在 `:132-167` 的 `paginate`）。
