# Agent Note: 补齐 Phase 3 / Phase 4 手机与平板交互金样（原型先行）

Status: implemented
Date: 2026-12-13

## Problem

本次「手机与平板 UI 重构」在 Phase 0–2 走了“文字定案 → 先改 Flutter → 事后回填 `mock/proto/`”的顺序，且实施手册在 Phase 3（消息流过程披露、满载 Dock 折叠、Ask 多题行、检查器四页签）与 Phase 4（`≥768dp` 平板常驻双栏、共享电脑列表、5 项统计行、`372dp` 检查器）中完全遗漏了原型同步。按 `docs/architecture.md`「基线划分」，这些面恰恰都在 `mock/proto/` 管辖范围内；跳过原型直接硬写 Flutter，高密度布局与响应式手感无法提前肉眼拍板，且会让金样与产品彻底分叉。

## Decision

在进入 Flutter Phase 3 之前，一次性把 Phase 3.0 与 Phase 4.0 的交互金样补全进 `mock/proto/`，并配齐机械守卫与多尺寸双主题截图脚本：

1. **一体化悬浮指令岛（Unified Command Dock）与极简呼吸感重设计**：
   - 彻底推翻旧「五层积木塔」（目标卡 + 任务卡 + 脏阴影输入卡 + 统计字 + 掉在最底下的排队卡），合并为单一圆角 `.command-island`：附属状态（目标 / 任务清单 / 排队消息）收拢进岛顶 34px 轻状态带 `.island-tray`（常态默认折叠，点开原地展开操作），统计行贴近岛底且其下再无悬空卡片；
   - 补齐浅色主题清透漫射阴影（`--el1/--el2/--el3`），消灭浅色白卡下沿用深色 `rgba(0,0,0,0.5)` 产生的碳灰脏雾；输入控制行去掉厚灰底胶囊、发送键采用 44×44 透明热区套 36×36 高反差圆钮（浅色深墨黑 / 深色近白）；
   - 顶栏把独立 44px 连接绿点融入副标前 6px 圆点（`.appsub-dot`），解除 140px 标题硬截断释放阅读宽度，点击标题块仍 ≤2 步可达重新配对；
   - 过程披露条（`.proc-bar`）与轮次尾栏（`.tgrp-head`）去除厚重灰底药丸，改为无框极轻纯文字行与幽灵尾栏；回底钮水平居中不压挡右侧动作；
   - Ask 多题在标题下方拆出可横滑题签行 `.tk-tabs`（点击直跳题，已答走 DSH `check` 图标），最小化态提供 `.tk-min-hint` 恢复提示；
   - 工作区检查器 `#pageSide` 对齐四页签顺序（`子智能体 / 轨迹(壳) / 文件 / 任务`，单行不折行）并补显式全屏切换钮 `#sideFullBtn`；轨迹页签严格只做壳与 10dp 三泳道图例参考，不把轨迹业务数据塞进原型。
2. **平板自适应分栏金样（`@media (min-width: 768px)`）**：
   - 左侧常驻 `268px` 导航栏（删去重复的大蓝条新建按钮，保留顶部清爽 `DSH + 新建图标`；共享 3 台演示电脑列表 `#hostNav` 无死板外框且严守 `[名称/标签组] [恒占位 16px 勾位]` 两列结构；全局自定义 5px 超细滚动条）；
   - 右侧 `18px` 圆角浮起纯画布（消息流与指令岛共同限宽 `740px` 居中，右侧顶栏隐藏 `☰` 与重复电脑副标），右侧检查器宽 `372px`，统计行动态切换为平板 5 项；
   - 支持无侵入 URL 预览参数（`?theme=light|dark`、`?demo=clean|full-dock`、`?panel=subs|trajectory|file|jobs`），浏览器直接打开即可审视全部状态。
3. **验证与出图**：
   - 扩展 `verify-proto.mjs`（78 → 89 项）与 `verify-turns.mjs`（60 → 65 项），新建 `verify-tablet.mjs`（13 项，覆盖 `1194×834` / `768×1024` / 回缩 `390×844`）与统一截图脚本 `shoot-redesign.mjs`（9 张多尺寸双主题截图，落 `mock/proto/shots/redesign/` 不入库）。

## Alternatives considered

1. **跳过原型，按原手册继续直接写 Flutter Phase 3 / Phase 4**
   - 最强理由：省掉约半轮前端 HTML/CSS 编写与脚本维护，更快推进 Dart 落地。
   - 为何被否：实测仅一轮出图就立刻抓出了浅色 Dock 黑底、300px 四页签竖折、平板顶栏控件偏左 3 个纯单测根本看不出来的视觉问题；在浏览器里花几分钟拍板远比在 Flutter 里大改后装真机返工便宜。
2. **另起一套独立设计稿（如单独新建 `mock/redesign/` 或 React 演示页）**
   - 最强理由：不受旧原型 8 个 `verify-*.mjs` 断言束缚，写起来更自由。
   - 为何被否：违反 `docs/architecture.md`「一个面只有一条基线」，会产生第三套真值且无法复用 `verify-authz`（18 项）、`verify-turns`（65 项）、`verify-icons` 等机械门禁。
3. **把完整轨迹账本与真实配对表单也塞进原型以求“一比一全功能”**
   - 最强理由：演示面更全，浏览器里能点出所有功能。
   - 为何被否：违背 `AGENTS.md` 基线划分（轨迹 / 用量 / 设置 / 配对以 `docs/` + `app/` 为真值），只会制造两份漂移的数据模型。

## Consequences

- **收益**：手机与平板重构的 Phase 3 / Phase 4 全部视觉与交互均已有可交互、可截图、可机械回归的单一金样（9 个 CDP 验证脚本共 329+ 项全绿），后续 Flutter 落地直接逐项对拍，不再盲写。
- **代价**：`mock/proto/` 新增两个工具脚本（`verify-tablet.mjs`、`shoot-redesign.mjs`），工具脚本总数从 25 增至 27；后续修改抽屉、检查器或满载 Dock 交互时需同步跑 `verify-tablet.mjs`。
- **被约束的代码入口**：`mock/proto/index.html`、`mock/proto/styles.css`、`mock/proto/app.js`、`mock/proto/interactions.js`、`docs/cookbook/mobile-tablet-ui-redesign.md`。
