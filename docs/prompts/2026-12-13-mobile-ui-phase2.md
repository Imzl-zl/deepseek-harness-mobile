# 新会话提示词：手机与平板 UI 重构 Phase 2 续做（2026-12-13）

把下面 `===` 之间的内容整段粘给新会话（工作目录 `D:\sudy\myproject\dsh-mobile`）。

===

接手 `dsh-mobile` 的「手机与平板 UI 重构」，从 **Phase 2** 继续。Phase 0（文档基线）与 Phase 1（主题对比度 / 三档字号 / 轻玻璃固定外壳 / ≥44dp 触控）已落地并全绿，**不要重做、不要回退**。

## 第一步：按顺序读真值源（读完再动手）

1. `AGENTS.md`、`tools.md`、`memory.md`（`memory.md` 的「下一步」写着我上次停在哪）、`.agents/notes/AGENTS.md`、`docs/AGENTS.md`、`mock/proto/AGENTS.md`
2. **唯一执行计划**：`docs/cookbook/mobile-tablet-ui-redesign.md`（只看 Phase 2 → Phase 5；§1 技术栈红线、§2 尺寸棘轮、§3 规格也必读）
3. 决策笔记：`.agents/notes/archived/2026-12-12-mobile-tablet-ui-redesign.md`（总方案，Phase 5 才转正）、`docs/adr/0404-mobile-ui-foundation-phase1.md`（Phase 1 已生效的取舍）
4. 基线：`docs/design-and-tech-plan.md`（§5.1/§5.5/§6/§7.2/§7.4/§7.8）、`docs/subsystems/adaptive-layout.md`、`docs/subsystems/type-scale.md`、`docs/subsystems/appearance-wallpaper.md`、`app/tools/verify-size.mjs`

## 当前状态（已核实，可直接信）

- 分支 `main`，HEAD `4e265bc`，**Phase 0 + Phase 1 全部未提交**（41 个文件改动 + 4 个新增）。
- Phase 1 已落：深色表面链 `#141517/#1A1B1E/#1E2024/#24262B/#282B31`、深色 `labelCaption #B6BBC1`、`labelTertiary #B0B5BB`；浅色 `sidebar #F4F5F7`、`labelCaption #646B76`、`labelTertiary #626873`；三档字号 15 / 13.5 / 12 + `tabularFigures`；新增 `glassSurface` token（透明度只降画布与固定外壳，`layer*`/`bubble`/`codeBlock` 保持不透明）；`DshGlass.lightweight` 只用于顶栏 / 输入卡 / 接管卡 / Sheet；顶栏与输入区命中区 ≥44dp（视觉尺寸不变、模型 62% 上限不变）。
- 上次门禁结果：format 447 文件 0 变更、analyze 无问题、`flutter test` **2100 通过**、platform-boundary **1051**、size（15 文件 / 4 类）、rpc-single-caller、`verify-icons`、`verify-proto` **57**、`verify-authz` **18** 全绿；`git diff --check` 干净。
- 工作树里另有**用户既有改动**（我未修改、不要回退）：`README.md`、`docs/README.md`、`docs/AGENTS.md`（含用户自己加的一行）、`memory.md`（部分）、以及用户删除的 3 篇 `docs/cookbook/next-session-*.md`。提交前先列清单与用户确认归属。

## 硬红线（偏航即返工）

- **SDK 锁死** Flutter `3.41.9` / Dart `3.11.5`；禁止 `flutter upgrade`；禁止 `flutter_adaptive_scaffold` 或第二套 UI 库。
- **主题/图标单一来源**：只用 `context.dshColors`（`app/lib/theme/dsh_colors.dart`）与 `DshIcon`（`dsh_icons.dart`）；禁裸 hex、禁 `Icons.*`、原型禁新增 unicode 字形当图标。
- **多端边界**：平板断点只用 `LayoutBuilder` 的 `constraints.maxWidth >= 768`；`app/lib/ui/`（除 `ui/adaptive/`）禁 `Platform.*`/`defaultTargetPlatform`；全仓禁 `Platform.isOhos`。
- **数据单真值**：电脑列表读 `PairingStore.hosts()`、切换走既有 `HostSessions`；不造第二份「已配对电脑」或「当前电脑」；RPC 只在 `app/lib/wire/rpc/`（`ui/`、`data/` 禁 `client.call<`）。
- **宿主语义优先**：不新增宿主没有的超时、兜底、自动切电脑、假数据。
- **尺寸棘轮只降不升**：`chat_page.dart`(4450 行 / `ChatPageState` 65 方法)、`dsh_composer.dart`(1900)、`chat_turns.dart`(2050)、`session_drawer.dart`(1650)、`AppModel`(5400 / 180) 已贴近上限。新增组件必须独立新文件；**迁出代码后同步下调 `app/tools/verify-size.mjs` 表值**，从不让它涨。
- **输入区三条硬规则守恒**：附件在卡片内部上方 / 文字独占一行 / 控制行左组（`＋`·权限·模型(可压 62%)·思考程度独立 chip）+ 右侧只发送或停止。
- **选择列表**：`[名称 / 其下标签组] [恒占位勾]`，无第三列。
- **连接恢复**：任意状态 ≤2 步可达「重新配对」。
- 本次不做「另一台电脑远程打开官方 DSH Web」（Phase 6）与 Flutter Web。
- 改 Flutter UI / 手势 / 布局前先 `node app/tools/flutter-api.mjs <符号>` 查本机 SDK 源码并引用 `packages/flutter/lib/src/...:行号`，不猜。
- 真机装包只用 `flutter build apk` + `adb install -r`，**绝不用 `flutter install`**（会卸载并抹掉配对凭据）。

## 本次任务：Phase 2（手册 §4 Phase 2，逐条照做）

1. **顶栏减负**
   - 移除 `chat_page.dart` 里常驻的 `DshSegmented(['对话','轨迹'])`（约 `chat_page.dart:1022-1033`），聊天页不再有顶部分段；轨迹从此只从工作区检查器进入。
   - 顶栏 `_title` 下方加**轻副标**：`电脑名 · 线路/状态`，点击直达切电脑 Sheet。文案必须复用既有口径（`AppModel` 的电脑名 / `model/chat_item.dart` 的 `connectionLabel`），**不新造状态**。
   - 右侧加**显式工作区检查按钮**（现在只有右缘手势，没有按钮；`DshAppBarButton` 支持 `mirrorX`，用镜像的 `panelLeft`，不新增字形）。
   - 子会话维持 `← + 子智能体名切换器`。
   - **保住**「任意连接状态 ≤2 步到重新配对」（现有判据在 `widget_test.dart` / `connection_actions_sheet.dart`）。
2. **单行纯文字统计条** — 新建 `app/lib/ui/stats_line.dart`（目标 150–350 行）
   - 从 `dsh_composer.dart` 迁出 `DshStatsBar`，改成输入卡下方**一行居中纯文字、无边框无底色、不横滑**；手机只显示 速度 · 缓存命中 · 上下文占比，平板显示五项（Phase 4 再接宽度分支）。
   - 点击整行弹出**一个三合一 Sheet**（会话统计 / Token 四桶与缓存命中 / 上下文三段条），复用现有 sheet 内容与投影口径，不新建第二份统计。
   - 迁出后**下调 `verify-size.mjs` 的 `dsh_composer.dart` 表值**（当前 1900）。
3. **投影刷新核对** — `app/lib/data/app_model.dart`：确认切会话与首轮 `assistant/message` 落库时 `session.projections` 会重读（触发点登记表在 `data/host_state.dart`），补一条单测防「长时间无统计」。
4. **同步原型金样** `mock/proto/`（`index.html` / `styles.css` / `app.js` / `interactions.js`）：对齐顶栏（副标 + 检查按钮 + 去掉常驻分段）与单行统计条；**先补断言再改实现**（TDD），保留三条输入硬规则与授权矩阵。不得把轨迹 / 用量 / 设置 / 配对塞进原型。
5. **笔记归档**：把 `.agents/notes/archived/2026-10-17-topbar-single-row-and-stats-scroll.md`、`.agents/notes/archived/2026-10-19-usage-to-drawer-and-wider-edge-drag.md`、`.agents/notes/archived/2026-11-04-floating-dock-over-wallpaper.md` 三篇：**结论不改**，加一行「被 docs/adr/0404-mobile-ui-foundation-phase1.md / 本阶段新笔记取代」后 `git mv` 到 `.agents/notes/archived/`，并 `grep` 全仓更新代码与文档里的回指路径。本阶段自身的取舍另写一篇 `implemented/2026-12-13-*.md`（四格、每条 Alternatives 先写最强理由）。

## 测试要求

- 更新并跑通：`stats_bar_layout_test.dart`、`topbar_chips_test.dart`、`session_projections_test.dart`、`widget_test.dart`。
- 注意：`topbar_chips_test.dart` 目前用 `find.byType(DshSegmented).top` 度量，**会随分段移除而红** —— 改成「不再存在常驻分段」的正向断言，而不是删掉断言。
- 先红后绿：新增行为（副标点击开 Sheet、检查按钮开面板、统计单行不横滑、三合一 Sheet）都要先看到失败。

## 每阶段验收命令（顺序固定，全绿才算完）

```powershell
cd app
dart format --output=none --set-exit-if-changed lib test integration_test
dart analyze --fatal-infos lib test integration_test
flutter test --no-pub --timeout 60s
cd ..
node app/tools/verify-platform-boundary.mjs
node app/tools/verify-size.mjs
node app/tools/verify-rpc-single-caller.mjs
# 涉及原型时：
node mock/proto/tools/verify-icons.cjs
pwsh -File mock/proto/tools/cdp.ps1 -Port 9400
$env:CDP_URL='http://127.0.0.1:9400'; $env:NO_PROXY='127.0.0.1,localhost'
node mock/proto/tools/verify-proto.mjs      # 上一轮 57 项
node mock/proto/tools/verify-authz.mjs      # 18 项必须全绿
```

跑完 headless 一定清理（脚本不会自己关）：

```powershell
Get-CimInstance Win32_Process -Filter "Name='chrome.exe'" |
  Where-Object { $_.CommandLine -match 'proto-cdp' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
Get-ChildItem -Directory $env:TEMP -Filter 'proto-cdp-*' | Remove-Item -Recurse -Force
Get-NetTCPConnection -State Listen -LocalPort 9400   # 无输出 = 已释放
```

## 操作纪律（踩过的坑）

- **改源码只用编辑工具**，不用 shell 字符串替换（历史上两次把文件写成空）；收尾必看 `git status` 全量清单，重点找「空的 / 消失的 / 没见过的新文件」。
- `dart format` 只格式化**本次动过的文件**，不要全仓跑后提交（会把无关文件卷进 diff）。
- 本会话里 Serena 的激活项目会被其他会话抢走、且 Dart 没有可用 LSP —— **优先用文件读写/编辑工具**，不要依赖 Serena 编辑。
- 原型 CSS 手改后确认 `{` 与 `}` 数量相等；`verify-proto` 走独立 headless，不碰日常浏览器；代理存在时带 `NO_PROXY`。
- 提交：Phase 0 + Phase 1 应先作为一批提交（代码 + 笔记同批）；提交前把用户既有改动单独确认，别顺手扫进来。

## 汇报格式

每个 Phase 结束按：改动文件与要点 → 新增/更新的断言 → 门禁逐项结果（含条数）→ 未做与风险，最后再进下一 Phase。全绿之前不要开下一个 Phase。

===
