# Agent Note: 工程技能使用 GitHub Issues、默认 triage 标签与单上下文领域文档

Status: implemented（决策记录路径已由 ADR-0001 部分取代，其余配置继续有效）
Date: 2026-12-21

## Problem

Matt Pocock 工程技能需要仓库明确三件事：issue 存在哪里、五个 triage 角色映射到哪些标签、领域词汇与决策记录按单上下文还是多上下文读取。此前本仓只有 GitHub 远程与 `gh` 登录，没有 `docs/agents/` 配置；现有 GitHub 标签里只有 `wontfix` 命中五个标准 triage 标签，其余四个尚未创建。

## Decision

- Issue tracker 使用 GitHub Issues，统一通过 `gh` 操作；外部 PR 不作为 triage 请求入口。
- Triage 标签保留五个默认名字：`needs-triage`、`needs-info`、`ready-for-agent`、`ready-for-human`、`wontfix`。仓库补建缺失的四个。
- 领域文档按单上下文布局：根目录 `GLOSSARY.md`；决定沿用本仓既有的 `.agents/notes/` 决策库，不新增 `docs/adr/` 第二套入口。当前没有独立团队或独立语言边界需要按 bounded context 拆分；`docs/architecture.md` 里的三个层面仍是同一产品域内的实现分层。
- 消费者规则写入 `docs/agents/issue-tracker.md`、`docs/agents/triage-labels.md`、`docs/agents/domain.md`，入口摘要写入 `CLAUDE.md`。

## Alternatives considered

1. **本地 Markdown issue tracker（`.scratch/`）**
   - 最强的理由：不依赖 GitHub 与 `gh`，工单和代码可一起离线维护。
   - 为何被否：仓库的实际远程与现有协作面都在 GitHub，`gh` 已登录且有管理权限；再建本地工单会形成第二套 issue 入口。
2. **沿用或自建一套 triage 标签名**
   - 最强的理由：可贴合仓库现有标签命名。
   - 为何被否：现有标签没有五个 triage 角色的对应词；采用技能默认名字不需要维护角色到自定义名称的映射。
3. **多上下文领域文档（`GLOSSARY-MAP.md` + 分目录 `GLOSSARY.md`）**
   - 最强的理由：各子系统可以维护自己的词汇与 ADR。
   - 为何被否：当前架构分的是原型、协议与 Flutter 实现层，不是独立拥有的 bounded context；先加根映射会增加一层当前没有消费者的目录。

## Consequences

- GitHub Issues 成为 `to-tickets`、`triage`、`to-spec` 等技能唯一读写入口。
- 仓库现在有完整的五个标准 triage 标签；以后要复用已有标签名时改 `docs/agents/triage-labels.md` 的映射列，不要另起第二份映射。
- 领域词汇尚未创建；技能按约定静默跳过，等真实术语出现时再由领域建模流程按需补。决策记录继续按 `.agents/notes/AGENTS.md` 维护。

## 迁移关系

- [ADR-0001](0001-adopt-numbered-adr-library.md) 将项目决策库迁至 `docs/adr/`，因此本篇中“继续使用 `.agents/notes/`、不新增 `docs/adr/`”的路径条款已被部分取代；GitHub Issues、五个 triage 标签和单上下文领域文档的决定继续有效。
