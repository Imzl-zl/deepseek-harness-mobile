# 新会话提示词：DSH Mobile 全端 UI 重构 v3（App + 平板 + 电脑端插件）

把下面 `===` 之间的内容整段复制给新会话即可直接开工（工作目录 `D:\sudy\myproject\dsh-mobile`）。

===

接手 `dsh-mobile` 的 **全端 UI 重构 v3（Crisp Ocean Craft · 深海极简工程美学）**，范围覆盖：**手机 App（`<768dp`）+ 平板双栏（`≥768dp`）+ 电脑端 DSH 插件管理弹框（`connector/client.js`）**。视觉方案已与用户审图定稿，直接按计划分阶段实施，每阶段独立过门禁后再推进下一阶段。

## 一、开局必读（读完再动手）

1. 项目规则与协作现状：`AGENTS.md`、`tools.md`、`memory.md`、`.agents/notes/AGENTS.md`、`docs/AGENTS.md`、`mock/proto/AGENTS.md`
2. **本次唯一执行方案**：`docs/cookbook/ui-redesign-v3-plan.md`（必逐节通读）
3. 既有设计真值与边界：`docs/design-and-tech-plan.md`、`docs/settings-porting-notes.md`、`docs/plugin-and-jobs-notes.md`、`docs/subsystems/adaptive-layout.md`、`app/tools/verify-size.mjs`
4. 已审定稿的交互原型参考（只读参考视觉与交互细节，不可照搬假数据）：
   - `C:\Users\zhanglu\.gemini\antigravity\brain\1485af09-799f-4999-a5f7-0535cb2cbca4\scratch\dsh-mobile-v3-original.html`
   - `C:\Users\zhanglu\.gemini\antigravity\brain\1485af09-799f-4999-a5f7-0535cb2cbca4\ui-redesign-v3-original.md`
5. DSH 真实前端只读源码参考：`D:\sudy\github\deepseek-harness\packages\client\`（重点核对 `ui-session-panel`、`ui-agent-preset`、`ui-deliverables`、`ui-workspace`、`ui-theme`）

## 二、当前工作树现状（开工前先 `git status` 核实，切勿误删）

- 分支 `main`，`HEAD 0dae13e`，工作树有未提交改动（约 84 项），主要分三类：
  1. **2026-12-15 connector 三版本适配**（兼容 DSH `0.2.2-rc.5` / `0.3.0-rc.1` / `0.3.0-rc.2`）—— **完整保留，切勿回退**；
  2. **2026-12-13 上一轮旧 UI Phase 0–2 + 原型改动** —— 保留其中有益的工程底座（浅/深对比度测试、`≥44dp` 触控热区、`stats_line.dart`、`trajectory_legend.dart`、平板断点测试基线），视觉表现按 v3 方案全面升级；
  3. 用户既有的文档整理改动 —— 动前先核对，不擅自回退。

## 三、已与用户拍板的核心视觉与交互决策（严格落实）

1. **100% 原创品牌辨识度（Crisp Ocean Craft，绝不撞脸其他产品）**：
   - DeepSeek 深海蓝（浅色 `#3B5BFF` / 深色 `#5C7CFA`）+ 浅色主推冰川画布 `#F6F7FB` / 纯白浮层 `#FFFFFF` + 黑曜石深色 `#0C0E13` / `#141720` / `#1C202B`；
   - 行内代码用**冰蓝灰胶囊**（浅色 `#EEF2FA / #26439E`，深色 `rgba(92,124,250,0.14) / #9DB5FF`）；
   - 彻底告别灰框套灰框、通栏硬底线、社交 IM 彩色圆头像与任何伪造字段。
2. **一级导航与多视图首页**：
   - 手机底栏为**贴边原生毛玻璃 3 Tab（`会话` / `电脑` / `设置`）**，进对话页收起；平板 `≥768dp` 走 `LayoutBuilder` 常驻 `296dp` 左侧栏 + 右侧 `maxWidth: 720` 居中主画布；
   - 会话首页顶栏：`鲸鱼标 + 原生分段 [项目 | 动态] + 搜索 / 筛选 / 实心深海蓝 +`；下方「当前主机状态条」（`● 主机名 · 延迟` + `运行中` / `待审批` 快筛）；
   - **项目视图**：按工作区折叠白卡，组头直接带 `···` 与 **`+` 组内直建**；**动态视图**：极简状态呼吸点 + 低饱和**冰蓝工作区微标签**；全局 `+` 弹选项目新建 Sheet，「筛选」弹分组/排序/归档筛选 Sheet。
3. **对话页、新会话 Hero 与统一会话面板**：
   - **新会话 Hero**：保留「鲸鱼 + 探索未至之境 + 预览版」与工作区 + **模式**胶囊（严格用 DSH 真实文案：`标准模式` / `聊天模式` / `PTC 模式` / `极简模式` / `创造模式`）；
   - **对话顶栏**：左对齐轻玻璃（`←` + 标题 + `● 主机 · 工作区` 轻副标 + 右侧清爽 **`面板 N`** 胶囊，撤掉丑陋的 `panelLeft` 图标）；
   - **对话流**：无框步骤披露 + 冰蓝行内代码 + **左深海蓝竖轨「变更审查 / 交付物」卡** + 极简单行轮尾；
   - **悬浮输入卡**：`24dp` 大圆角柔光白卡、无滚动条、去内部按钮冗余描边（仅高危权限柔红胶囊警示）+ 纯圆深海蓝发送/停止钮；严守输入区三条硬规则；
   - **底栏状态条（100% 真实 DSH 数据）**：左 **`● 主机名`**（点按切电脑/线路），右真实遥测 **`tok/s · 缓存 % · ◯ 上下文 %`**（无投影整行收起不摆假 0；点按弹三合一详情 Sheet）；
   - **统一「会话面板」Sheet（1:1 对齐 DSH 0.3 `ui-session-panel`）**：整合 **环境（目录 / 分支 / 本地变更 `+N -M`）+ 子智能体 + 后台任务**，右上角直达执行轨迹。
4. **全量设置、用量、插件与文件 Diff / 轨迹视觉统一**：
   - 设置页保留全部移动端与宿主真实项：顶部「当前连接」单一入口 + **用量统计 / 插件管理 / 已归档**三联捷径卡 + 移动端外观（主题 / 背景壁纸 / 表面透明度 / 4 档界面字号 / 繁忙时发送 / 通知保活）+ DSH 宿主同步设置（默认权限含风险门 / 默认模式 / 工作步骤展示 / 性能与用量 / 模型目录 / Session Log）+ 双版本与设备短码；
   - 独立用量页（累计总量 / 7·30·90 天窗口 / 输入·缓存·输出 / 每日柱图 / 按项目分布）与独立插件页（按组合包分组 / 安装与卸载二次确认 / 组件级启停）全面统一到 Crisp Ocean Craft 卡片规范。
5. **电脑端 DSH 插件 UI 重构（`connector/client.js`）**：
   - 严格保持 `window.__ModuleLoader__.load` 闭包格式、仅 `require('react')` / `require('react-dom')`、**只用 `--dsw-alias-*` CSS token**、`sidebar.panellist` (`order: 5`) + `main` 弹框槽不变、后端 `/api/dsh-mobile/*` 与安全红线（DOM 确认框、禁用 `window.confirm`、按状态清跳过在线设备）100% 守恒；
   - 视觉升级为 `640px` 圆角轻玻璃弹框 + 一体化分段头（`概览 | 连接设置`）+ 双列 Bento 状态与配对卡（大圆角二维码 + 倒计时条 + 可拨地址清单）+ 现代设备卡片列表（替换旧 `<table>`）+ 精简底栏版本行 + 向导式三选一连接模式卡片。

## 四、铁律与验证门禁（偏航即返工）

- **SDK 锁死** Flutter `3.41.9` / Dart `3.11.5`；只用 `context.dshColors` 与 `DshIcon`，禁裸 hex、禁 `Icons.*`、原型禁 unicode 字形当图标。
- **改源码只用编辑工具**，不用 shell 字符串替换；改 Flutter UI/手势/布局前先用 `node app/tools/flutter-api.mjs <符号>` 查本机 SDK 源码。
- **尺寸预算棘轮只降不升**：新 UI 一律建独立单责小文件（150–350 行），迁出旧代码后同步下调 `app/tools/verify-size.mjs` 表值。
- **每阶段（Phase 0 → Phase 6）必须全绿后再进下一阶段**：
  ```powershell
  # App 门禁
  cd app
  dart format --output=none --set-exit-if-changed lib test integration_test
  dart analyze --fatal-infos lib test integration_test
  flutter test --no-pub --timeout 60s
  cd ..
  node app/tools/verify-platform-boundary.mjs
  node app/tools/verify-size.mjs
  node app/tools/verify-rpc-single-caller.mjs
  # 原型门禁（变动 mock/proto/ 时）
  node mock/proto/tools/verify-icons.cjs
  node mock/proto/tools/verify-tool-paths.mjs
  # Connector 门禁（Phase 5 变动 connector/client.js 时）
  cd connector
  pnpm exec tsc --noEmit
  pnpm build
  pnpm test
  ```
- **真机装包纪律**：用 `flutter build apk` + `adb install -r`，**绝不用 `flutter install`**（会卸载清掉配对凭据）。
- **每阶段汇报格式**：改动文件 → 新增/更新测试 → 各项门禁实测结果 → 下一步确认。先从 **Phase 0（核对工作树 + 更新设计文档与决策笔记）** 开始。

===
