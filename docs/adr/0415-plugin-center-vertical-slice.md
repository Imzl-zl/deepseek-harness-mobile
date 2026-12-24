# Agent Note: 插件中心第一竖切 —— 显式官方内置配置 registry、bundle 级启停与「已安装」移动端信息架构

Status: implemented
Date: 2026-12-24

## Problem

DSH 0.3.0-rc.5 的「Plugins」页对移动端真正有增量的是两层：**官方内置插件配置**
（`plugins.item` 槽里由官方 `ui-settings-*` 手写的五张设置页）与**官方可选 bundle**
（`OPTIONAL_BUNDLES` 的 19 条启停/状态）。dsh-mobile 的插件页仍是一张「按包分组的卡片
+ 行级开关」：`listBundles` 丢掉了 `official` / `optional` / `meta`，没有 bundle 级启停，
也没有任何「官方内置配置」入口 —— 用户只看到几十个 base 包，找不到 Agent Loop /
Shell / Subagent 这些第一方设置。

约束是两条既存决定的交点：第三方插件页不能通用渲染（ADR-0009：slot 是 React 活对象，
没有可序列化页面），但官方原生页是**有限、已知、可由第一方枚举**的 —— 应当用明确
registry 做原生页面，而不是从 Schemastery schema 猜表单。同时 rc5 的
`BundleInfo.official` / `optional` / `meta` 已在 `listBundles` 的线上形状里
（`packages/boot/plugin-manager/src/types.ts:75-121`、`:525-529`），只是连接器没透出来。

能力盘点、源码与运行证据见 `docs/plugin-center-capability-matrix.md`。

## Decision

### 1. 官方内置配置：connector 侧一张显式 registry，不按 schema 猜

- 新增 `connector/src/dsh/builtin-configs.ts`。首片登记 **3 组**：`agent-loop`（1 个数值字段）、
  `shell`（Windows 的 `pwsh-sandbox` / 其他平台的 `bash-sandbox`，2 个数值字段）、
  `subagent`（`subagent` 的两项限额 + `subagent-model-selection-settings` 的开关 / 允许列表 / 默认路由）。
- 每条登记写明 namespace（或候选名）、字段路径、显示文案与数值约束；字段值 / 默认值 /
  是否被用户覆盖来自 `settings.describe({redactSecrets:true})` 的 `value` / `base` / `user`
  （`packages/settings/settings/src/types.ts:21-48`），**字段集合不读 `schema`**。
- 可用性：只有被服务的 namespace 才会出现在 describe（`packages/settings/settings/src/index.ts:304-343`），
  registry 按它过滤；`caps.pluginConfigs` = `pluginManager && settings` 两服务都在（`connector/src/dsh/caps.ts`），
  与挂载判据同读一处。
- 新增 RPC：`plugin.builtinConfigs`（读）与 `plugin.saveBuiltinConfig`（写，带 `requestId` 幂等键）。
  写操作是 `settings.mutate` 的 `set` / `unset`（`packages/settings/settings/src/index.ts:370-377`）：
  `unset` 即「重置为默认」，带 `expectedRevision`，冲突回既有 `settings/conflict`。
- 本片只做上述 3 组。Web Search/Fetch、CUA 只登记 capability matrix，**不画半成品页**。

### 2. 官方可选 bundle：透出宿主已有字段 + 只加 `setBundleEnabled`

- `plugin.listBundles` 的行增加 `official` / `optional` / `meta`（title、description 原文，
  手机端按语言挑）/ `description`。不改名、不翻译。
- 新增 `plugin.setBundleEnabled`（写，带 `requestId`）：调 `pluginManager.setBundleEnabled`
  （`packages/boot/plugin-manager/src/index.ts:1025-1031`），成功后**重读 listBundles** 回真值
  （`application` 与 `enabled` 不一致时照实回）。
- 「官方实验与可选」组 = `official && optional`（rc5 实测 19 条）。on-demand 的 2 条
  （availability=`missing`）与 8 条 base 组合不进这个组；第三方已安装包只认 `installed === true`
  且非 official 的行（`availability:'profile'`），不把 base 组合堆进「其他已安装包」。
- 安装 / 卸载 / 进度沿用 `plugin.install` / `installStatus` / `cancelInstall` / `remove` 不动。

### 3. 移动端「已安装」信息架构（实验后的选择）

`app/lib/ui/plugins_page.dart` 重排为三段：**内置插件配置 → 官方实验与可选 → 其他已安装包**。
列表只做扫描与进入：每行主体是独立可点的按钮（进入统一详情），右侧开关是另一个
≥44dp 的独立按钮 —— 行点击与开关不共用命中区。行内不再铺开所有插件行。
`plugin.list` 里未被任何 bundle 的 `rows[].entryId` 认领的孤儿行（rc5 隔离 profile 实测
2 条：`include` 与 `@deepseek-ai/dsh-host-directory-picker-native`）并入「其他已安装包」段
末尾的「未归属任何包的插件行」，不另开第四个顶级段。

详情页统一骨架（`app/lib/ui/plugin_detail_page.dart` + 两个内容片）：
顶部安全区 — 返回 + 标题 + 至多两个动作 → 说明区 → 分组字段 → 底部保存 / 重置。
`plugin_builtin_detail_page.dart` 按 registry 的字段类型渲染；`plugin_bundle_detail_page.dart`
承载包信息、bundle 开关、行级开关（沿用 `PluginRow.canToggle` 与 `readOnlyHint`）与卸载。

**原型量测**（`docs/prototypes/plugin-center/`，真实 rc5 的 19 条 optional + 3 个内置配置；
手机 390×844 / 平板 800×1180；`Accessibility.getFullAXTree` + `getBoundingClientRect` +
`elementFromPoint` + 130% 字号）：

- 开关命中区 **52×44**（最小 44），行主体最小高 **60**；开关中心 `elementFromPoint` 命中
  `switch`、行主体中心命中 `row`；AX 树里两个 role 分开，switch 有 name 与 `checked`。
- **行主体选 push 详情**：push 后详情可见、标题正确、返回恢复列表；同行内展开一个数值字段
  就让卡片从 184→279.39（+95.39px），真实 Subagent 有 2 个 section、6 个字段，行内展开会打断
  列表扫描且没有放保存条的位置。→ **选 push 详情**。
- **开关放行尾（右）**：与行主体 44×44 命中区不重叠（`elementFromPoint` 证据），
  放行下方会多出一行 44px 且同一行出现两个可点区域；→ **选右侧**。
- **官方组默认折叠、已启用项固定露出**：折叠 + 预置启用 b0 时只显示 1 行（「开发者工具」）
  与「已启用 1 / 19」，展开显示 19 行；不折叠时 19 行直接铺满。→ **选折叠，已启用永远可见
  + 「展开全部 19 个」**（与 DSH 主列表/More 同精神，见 `PluginManagerPage.tsx:1677-1686`）。
- 130% 字号无横向溢出（390/390、800/800）。

### 4. 不做的（本片明确边界）

- **插件市场 / 发现 / 推荐**：connector 能拿到离线 on-demand 目录，但升级（`updateBundle` /
  `listVersions`）、`inspect` 前置、构建脚本批准都没有移动端端到端链路 —— **留到下一片**，
  不放死按钮、假数据或「还没做」入口。
- on-demand 安装、升级、`approvedBuilds`、版本豁免、安装源切换。
- 第三方插件任意页面 / slot 渲染（ADR-0009 仍然有效）。
- 会话列表的 forge / worktree 状态徽标：forge bundle 可在本片里启停，但
  `connector/src/protocol/session-row.ts:36-47` 的投影白名单不含 `forgeWorktree` /
  `forgeChangeRequests`，App 没有渲染位；明细见 `docs/plugin-center-capability-matrix.md` §4.7。
  **此条已被 [ADR-0416](0416-session-row-forge-badges.md) 部分取代**（2026-12-24：白名单扩到 7 键、
  接入 `forgePanel` 懒订阅并在首页与抽屉行尾渲染徽标）；本片其余边界不变。
- Orca Mobile 的浏览器面板（远程截屏 browser pane）：不随本片移植；DSH rc5 的
  `packages/client/ui-sidebar-browser` 是纯客户端 UI 插件，connector 没有可用 RPC；明细见
  `docs/plugin-center-capability-matrix.md` §4.8。
- 不把连接器 peer 范围改成 0.4；`>=0.3.0-rc.1 <0.4.0-0` 原样。
  **此条已被 [ADR-0418](0418-connector-dsh-040-compat.md) 取代**（2026-12-25：connector 0.1.39 起区间为
  `>=0.3.0-rc.4 <0.5.0-0`，纳入 0.4.0 线）。

## Alternatives considered

1. **从 `settings.describe` 的 Schemastery schema 生成通用内置配置页**
   - 最强理由：一次覆盖所有 namespace，字段和说明自带。
   - 为何被否：这正是 ADR-0009 已否掉的「按 schema 猜」；schema 不含「这是官方哪个产品页、
     哪几个字段该上手机、哪些是秘密 / 只读」的语义，改版时也会无声变样。官方页的字段子集与
     文案必须显式登记，才叫 registry。
2. **行内展开配置（accordion）代替 push 详情**
   - 最强理由：少一跳，返回成本为零。
   - 为何被否：原型里一个数值字段就 +95.39px；Subagent 有 2 段 6 个字段，行内展开会把
     列表扫成表单，且保存条没有位置。push 详情给统一骨架和稳定的返回语义。
3. **「官方实验与可选」常驻展开 / 全折叠（不保留已启用）**
   - 最强理由：常驻展开不用点；全折叠更短。
   - 为何被否：19 条常驻展开把内置配置与第三方包挤到两屏外；全折叠会把已启用项藏掉
     （用户看不到自己开过什么）。实验量测后选「折叠 + 已启用固定露出」。
4. **把 bundle 级启停继续留给电脑端**（沿用 ADR-0205 的「不做」）
   - 最强理由：少一个会连带多行的写操作。
   - 为何被否：官方可选 bundle 的全部价值就是「开关它」；没有 bundle 级启停，官方组只能是
     只读状态表。宿主 `setBundleEnabled` 是真接口、会回读，本片只在官方可选 + 已安装包上开，
     不扩散到 base 组合。
5. **做插件市场（把 on-demand 目录摆出来）**
   - 最强理由：`listBundles` 已经把 Claude Code / Codex 的 metadata 给了。
   - 为何被否：没有升级与构建批准链路；「能看到但装不上/更新的市场」是假入口。留到下一片。

## Consequences

- 收益：官方内置配置第一次在手机可改（Agent Loop / Shell / Subagent），改的是 rc5 真宿主；
  官方可选 bundle 有真实启停与状态；「已安装」页从包清单变成任务导向的三段信息架构；
  bundle 级启停回读真值，不会再出现"点了没变"。
- 代价：connector 多 3 个方法与 1 个能力位，方法表 / 契约 §5.7 / 金样 / caps 字面量测试要同步
  （契约表 `method-name-table` 57→60；`METHODS` 总数 `methods.test.ts` 58→61；线上金样 49→52）；
  `listBundles` 行多 4 个键，旧连接器没有的新字段手机按缺省处理；
  `pluginConfigs` 位与 `plugins` 位是两件事（老连接器只认 `plugins` 时 App 不画内置配置段）。
- 代价：registry 的 3 组文案是连接器手写的；DSH 0.3.x 若改这些官方页的字段语义，需要跟着改
  registry 与测试（不能靠 schema 自动跟）。`subagent` 的模型目录仍走 App 既有
  `session.modelCatalog`，本片不新增模型目录接口。
- 明确未做：Web Search/Fetch、CUA、市场、on-demand 安装、升级。

## 代码入口回指

- `connector/src/dsh/builtin-configs.ts`（registry + 读 / 写面）
- `connector/src/dsh/plugins.ts`（`listBundles` 增字段、`setBundleEnabled`）
- `connector/src/dsh/caps.ts`（`pluginConfigsAvailable`）
- `connector/src/handlers.ts`（`plugin.builtinConfigs` / `plugin.saveBuiltinConfig` / `plugin.setBundleEnabled`）
- `connector/tools/verify-plugin-center-host.mjs`（隔离 rc5 真实宿主证据）
- `app/lib/data/plugin_center.dart`、`app/lib/model/builtin_config.dart`
- `app/lib/ui/plugins_page.dart`、`app/lib/ui/plugin_detail_page.dart`、
  `app/lib/ui/plugin_builtin_detail_page.dart`、`app/lib/ui/plugin_builtin_fields.dart`、
  `app/lib/ui/plugin_model_picker.dart`、`app/lib/ui/plugin_center_widgets.dart`、
  `app/lib/ui/plugin_bundle_detail_page.dart`
- 有关联的旧决定：本片**部分取代** ADR-0205「bundle 级启停不做」与 ADR-0204 的未做清单
  （bundle 级启停已接）；ADR-0009 的「不做第三方任意页」保持不变。
