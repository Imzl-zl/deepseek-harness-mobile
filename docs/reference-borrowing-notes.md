# 开源参考汲取笔记：Orca Mobile / Agents Anywhere / rikkahub

调研日期：2026-12-24。用途：给下一片挑可落地的移动端模式；不是实施决定，落代码前按
`docs/adr/` 先写决策。参考树只读，不复制其代码、React Native、Lucide 图标或配色。

## 1. Orca Mobile

### 最值得借：行内只给状态，完整信息放详情

- 工作区行把 PR 状态图标和编号直接贴在**标题同一行**（`D:\sudy\github\orca\mobile\src\home\list-style\SimpleWorkspaceRow.tsx:219-226`），
  状态色用共享 token，merged 紫 / open 绿 / closed 红 / draft 与 unknown 弱化
  （`D:\sudy\github\orca\mobile\src\worktree\row-presentation\WorktreeMetaGlyphs.tsx:11-14`）。
- 无障碍名把 `Pull request {{state}}` 念出来（`D:\sudy\github\orca\mobile\src\home\list-style\SimpleWorkspaceRow.tsx:118-131`），
  不只靠颜色。图标本身是状态提示，不抢夺行点击。
- 行内只画“有没有”，完整元数据留给 sheet（`D:\sudy\github\orca\mobile\src\worktree\row-presentation\WorktreeMetaGlyphs.tsx:16` 的注释；同文件 `:24-33`
  把 notes / automation / cli / issue / jira / linear / gitLabMR 压成一排 11px 小图形）。
  → dsh-mobile 的会话行（`SessionHomeRowTile`）可以照这个层级加 worktree / change request 徽标。
- 需要滑动手势时只在 trailing 一侧（左侧是系统 Back 的左缘手势，`D:\sudy\github\orca\mobile\src\home\list-style\SimpleWorkspaceRow.tsx:140-142`），
  操作按钮在 `:143-171`。→ 我们的会话行以后加滑动操作也应避开左缘。

### 可以借的信息架构

- 会话 tab 侧栏按 **need you / working / idle** 三组（`D:\sudy\github\orca\docs\site\content\docs\mobile.mdx:113`）。
  dsh-mobile 已有状态点与待处理数，可做“待处理置顶 / 筛选”，不必重排工作区分组。
- 默认视图 + 单会话覆盖：设备默认 `Chat UI`、长按 tab 只切这一个（`D:\sudy\github\orca\docs\site\content\docs\mobile.mdx:25,87`）。
  同类“设备级默认 + 对象级覆盖”适合我们的会话视图偏好。
- 离线队列与草稿：断线时手机排队按序发，重启后草稿/附件/未发消息还在（`mobile.mdx:96`）。
  这是质量基线，不是新页面。

### 现在不能照搬的

- 浏览器 pane 依赖 Orca 自己的 host browser RPC：远程截屏串流（`D:\sudy\github\orca\mobile\src\browser\MobileBrowserPane.tsx:185-224`）、
  Web / Mobile 两种视口（`D:\sudy\github\orca\docs\site\content\docs\mobile.mdx:156-158`、`D:\sudy\github\orca\mobile\src\browser\MobileBrowserPane.tsx:342-352`）在 dsh-mobile 没有对应 RPC；
  DSH rc5 的 `packages/client/ui-sidebar-browser` 是纯 client UI（见 capability matrix §4.8）。
  **不先画半成品浏览器。**

## 2. Agents Anywhere

- 同样是 DSH 的移动端（README 第 24 行明说支持 DeepSeek Harness），可当行为对照。
- 它的 Android 项目会话行是固定 44dp 单行：agent 图标 → 标题 → 状态指示
  （`D:\sudy\github\Agents-Anywhere\android\app\src\main\java\com\agentsanywhere\app\ui\screens\home\HomeProjectSessionRow.kt:40-66`）。
  对照我们的两行会话行（带待处理数 / 子智能体运行数）是“极简密度”的上界；
  能借的是**固定行走高度、状态只在行尾**这一原则，不是把我们的预览行删掉。
- README 第 24 行的事实面（会话、回复请求、文件、终端）与我们重合，但没有新的一手能力。

## 3. rikkahub

- Flutter/Material 3 的成熟样本（README「Features」：message branching、prompt variables、
  多 provider、MCP、QR 配置导入导出，`D:\sudy\github\rikkahub\README.md:42-56`）。
  可借的 UI 级模式是分支消息的轻量标头与设置表单单页；这些不是 DSH 宿主今天能给的事实面，
  只作视觉参考，不映射成新功能。

## 4. 下一片的优先顺序（按证据与成本）

1. **会话行 forge 徽标**：DSH rc5 已有 `forgeWorktree` 与 change request 状态（capability matrix §4.7），
   Orca 的 `SimpleWorkspaceRow` 证明“标题旁小图标 + 无障碍名称”的形态。连接器要补
   `forgePanel.changeRequestStates` 的读口（rc5 的该服务是 `forgePanel`，`dsh-experimental-client-ui-forge`），
   手机只画存在感；不把 PR 详情塞进行内。
2. **待处理优先视图**：只用现有 `pendingCount` / `sessionDotOf`，零新宿主面；Orca 的三组 tab 是参照。
3. **离线草稿 / 排队**：属于发送链路质量，先核对我们已有到哪一步，再谈缺什么。
4. **浏览器面板**：等有宿主侧 browser RPC 再开；当前明确不做。

本文只记参考与排序；每一项开工前还要按项目规则写连续编号 ADR。
