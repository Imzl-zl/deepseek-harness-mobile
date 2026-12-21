# dsh-mobile 项目状态

> 正式契约在 [docs](<docs/architecture.md>)；项目决策与因果在 [ADR](<docs/adr/0001-adopt-numbered-adr-library.md>)；稳定命令在 [tools](<tools.md>)。

## 协作文档迁移（2026-12-21）

- 项目决策统一迁入 `docs/adr/`，共 414 篇，编号 `0001`–`0414`；迁移决定见 [ADR-0001](<docs/adr/0001-adopt-numbered-adr-library.md>)。
- 413 篇旧决定按原日期与原路径顺序迁入 ADR；39 篇非决定记录迁到 `memory/archive/2026-12-legacy-notes/`；迁移前 30 篇 `.agents/notes/archived/` 原地冻结。
- 业务代码、测试和冻结原文保持不变；旧路径共留下 283 个仅含新址的跳转，其中 282 个由现存引用触发，另 1 个保留本次 Matt setup 记录的旧地址。迁移未解析的 9 条引用均为迁移前已存在的历史断链，其中 1 条是未合入当前主线的 IME 记录，1 条只在冻结原文中指向旧的 wire 设计稿路径。
- Matt 配置保留在 `docs/agents/issue-tracker.md`、`docs/agents/triage-labels.md`、`docs/agents/domain.md` 与 `CLAUDE.md`；领域文档为单上下文，决策库为 `docs/adr/`。

## 最近产品基线（2026-12-18）

- App `0.2.28` 与 Connector `0.1.38` 已发布；图片预览、HTML 沙箱预览、同机重扫直连、连接操作弹框 v3、全端 UI 重构 v3 与 DSH 0.3 线适配均已在当前基线中。
- 发布、实现细节与 2026-12-17/18 的全量验证证据已归档到 [memory/archive/2026-12.md](<memory/archive/2026-12.md>)。

## 下一步

- 真机验收已安装的 v0.2.28：会话图片缩略图 / 全屏预览、HTML 代码块与文件页预览、换 WiFi 后「扫码更新直连」入口、连接弹框观感；后续问题按新版本跟进。
