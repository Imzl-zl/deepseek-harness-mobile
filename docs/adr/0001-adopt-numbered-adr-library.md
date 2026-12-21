# 采用编号 ADR 作为唯一决策库

Status: implemented
Date: 2026-12-21

## Problem

旧协作体系同时维护四类状态目录下的长篇决策笔记、提示词、审计、施工图和完成报告。状态由目录位置决定，项目级决定没有稳定编号；同一决定还会在 proposed、implemented 与摘要记录之间重复。现行 setup-collaboration-files 与 decision-notes 规范要求单上下文项目的决定住在一个编号 ADR 库中，并由正文表达状态。

## Decision

本仓的项目级决定统一迁入 `docs/adr/`，编号连续、每篇一个 slug 文件，状态与原始日期写在正文。模块若以后出现自己的明确决定边界，再单独建库；当前所有决定都属项目级。

迁移只转换可维护决定。原始 archived 记录是历史，原址逐字冻结且不占新编号；业务代码、测试、CI 和技能安装目录不修改。旧路径只要仍被冻结原文、历史流水或不可改的业务代码引用，就在原址保留仅含新址的跳转。

## Alternatives considered

1. **继续使用 `.agents/notes/` 的四状态目录**
   - 最强的理由：已有 400 多篇记录，继续使用不需要一次性迁移与路径跳转。
   - 为何被否：旧规则把状态放在目录里，已经积累了 proposed/implemented 重叠、施工图与正式决定混放；继续保留会与当前编号 ADR 规范形成两套写入入口。
2. **按 connector、relay、protocol、app 拆多个模块 ADR 库**
   - 最强的理由：各子系统可以独立编号和维护。
   - 为何被否：仓库当前没有按模块授予决策库的指引，也没有独立拥有这些决定边界的团队；把所有主题出现过的模块名当作 bounded context 会把同一产品决定拆成多份。
3. **连同 archived 一起重编号迁移**
   - 最强的理由：所有记录都能得到统一编号。
   - 为何被否：archived 是已经冻结的历史，改写它会让既有证据失去原貌；新 ADR 可以链接冻结原文，而不是重新改写历史。

## Consequences

- `docs/adr/` 成为唯一新的决策写入位置；旧 `.agents/notes/implemented|proposed|rejected` 只能留下跳转与经确认保留的原件。
- 旧状态目录退出写入契约；superseded、partial supersession 和仍待评审的讨论改由正文明确表达。
- 迁移产生大量旧路径跳转，直到外部代码注释和冻结历史不再引用旧位置；这比修改业务代码或改写冻结证据更安全。
- `.agents/notes/archived/` 永久冻结，不分配 ADR 编号，也不作为新 ADR 的取代对象。

## 迁移关系

- 本篇部分取代 [ADR-0414](0414-matt-pocock-agent-skills-setup.md) 中“继续使用 `.agents/notes/`、不新增 `docs/adr/`”的路径条款；该篇的 issue tracker、triage 标签与单上下文决定继续有效。
