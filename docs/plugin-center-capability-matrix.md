# 插件中心 capability matrix（目标宿主 DSH 0.3.0-rc.5）

调查日期：2026-12-24。目标宿主：本机已安装的 DeepSeek Harness **0.3.0-rc.5**
（`D:\soft\DeepSeek Harness\resources\app.asar` 的 `@deepseek-ai/dsh` 版本，`dsh --version` 同）。
证据取自该 asar 解出的 rc5 `src/`（与仓库源码同路径）与**隔离 `DSH_HOME`** 下真实
`dsh --profile web --no-open --port 3099` 的运行输出。
参考检出 `D:\sudy\github\deepseek-harness` 为 0.4.0-alpha.1，只用于理解后续方向，**不是本表的可用前提**。

## 1. 内置插件配置（DSH「Plugins → Official」的五个原生页）

| 配置面 | rc5 的 namespace 与字段（源码） | rc5 运行实测（隔离 profile） | 本片 connector | 本片 App |
|---|---|---|---|---:|
| **Agent Loop** | `agent-loop` · `maxParallelToolCalls`：`packages/core/agent-loop/src/index.ts:175-178`（step 1 / min 1 / `.volatile()`） | `value=base={maxParallelToolCalls:10}`，revision 0 | `plugin.builtinConfigs` → 1 个 section，字段可写 | 统一详情页：数值、默认值、覆盖标记、重置 |
| **Shell** | Windows：`pwsh-sandbox`；POSIX：`bash-sandbox` · `timeoutMs` / `maxOutputBytes`：`packages/shell/pwsh-local/src/index.ts:127-132`、`packages/shell/bash-local/src/index.ts:101-106` | `pwsh-sandbox`: timeoutMs 120000 / maxOutputBytes 64000（另有 maxTimeoutMs 600000 等不呈现） | 同上；按实际被服务的 namespace 选条目 | 同上（两字段） |
| **Subagent** | `subagent` · `maxDepth` 默认 1 min 0 与 `maxActiveSubagents` 默认 8 min 1：`packages/subagent/subagent/src/index.ts:199-200`。`subagent-model-selection-settings` · `enabled` / `allowedModels` / `defaultModel`：`packages/subagent/tool-subagent/src/model-selection-settings.ts:35-38,73` | `subagent: {maxDepth:1,maxActiveSubagents:8}`；模型选择 `{enabled:false,allowedModels:[]}`（defaultModel 缺省） | 同上，两个 section 各有 revision，分别写入 | 统一详情页：层级、容量、默认模型（含"同父级"）、模型授权、开关 |
| **Web search & fetch** | `web`（`searchProvider` / `fetchProvider`，`packages/web/web/src/index.ts:111-112`）、`web-deepseek-api`（`count` 默认 10、`searchBilling` / `fetchBilling`，`packages/web/web-deepseek-api/src/index.ts:92-100`）、`web-search-deepseek` | describe 里三者都在：`web.fetchProvider=http`；`web-deepseek-api.count=10`；`web-search-deepseek.maxUses=5`，`apiKey` secret set=false | 未注册（下一片） | 未做 |
| **CUA（自动电脑操作）** | `ui-cua`（`@deepseek-ai/dsh-cua`）：`enabled` 默认 true、`blockSystemInput` 默认 true、`blockPreview` / `blockAnimations` 默认 false：`packages/computer-use/cua/src/index.ts:637-640`；Windows / macOS 才挂（`web-app` 的 `disabled: !!js process.platform !== 'darwin' && process.platform !== 'win32'`） | Windows 实测 `{enabled:true,blockSystemInput:true,blockPreview:false,blockAnimations:false}` | 未注册（下一片） | 未做 |

说明：`settings.describe` 只返回**被服务的 active entry**（`packages/settings/settings/src/index.ts:304-343`），
所以「该 namespace 出现在 describe 里」就是本片 registry 的可用判据；不按 App 版本猜。
`settings.mutate` 的 `unset` 会把字段还原为继承值（`packages/settings/settings/src/index.ts:370-377`），
「重置为默认」走的就是它。

## 2. 官方可选 / 实验 bundle（rc5 的 `listBundles` 实际返回 29 条）

- `pluginManager.listBundles()`（`packages/boot/plugin-manager/src/index.ts:525-529`）返回宿主
  `BundleInfo`（`packages/boot/plugin-manager/src/types.ts:75-121`）：`official`、`optional`、
  `installed`、`enabled`、`availability`、`meta`、`removable`、`rows[]` 等。
- rc5 实测：**29 条 = 21 条 `official` + 8 条非 official 的 base 组合**。21 条里有
  **19 条 `official && optional`**（`OPTIONAL_BUNDLES`，`packages/util/official-bundles/src/bundles.ts:67`），
  另有 **2 条 on-demand**（`dsh-subagent-claude-code` / `dsh-subagent-codex`，`:90`，availability=`missing`）。
- DSH 自己给实验 bundle 打 badge 的集合在 `packages/util/official-bundles/src/plugin-manager.ts:75-95`；
  主列表 / More 的分流在 `packages/client/ui-plugin-manager/src/client/PluginManagerPage.tsx:1677-1686`。
- 本片只把 **`official && optional` 的 19 条**放进「官方实验与可选」组，并接 `pluginManager.setBundleEnabled`
  （`packages/boot/plugin-manager/src/index.ts:1025-1031`）。**on-demand 2 条、官方 connector bundle、升级、市场不进入本片**。
- 运行实测（隔离 profile）：`setBundleEnabled('…dsh-experimental-session-titles-bundle', true)` →
  `{changed:true, application:'applied'}`，重读 `enabled:true`、rows 1；关回后 `enabled:false`。
- 同一隔离 profile 实测 `pluginManager/listPlugins` **239 行**，其中 **2 行**不在任何 bundle 的
  `rows[].entryId` 里（`include` 与 `@deepseek-ai/dsh-host-directory-picker-native`，均已启用）——
  App 把它们放在「其他已安装包」段末尾的「未归属任何包的插件行」，不另开顶级段。

## 3. Connector / App 覆盖前后

| 面 | 本片之前 | 本片之后 |
|---|---|---|
| 列表 | `plugin.list` / `plugin.listBundles`（只带 name/version/installed/enabled/removable/readOnlyReason/rows） | `listBundles` 增 `official` / `optional` / `meta` / `description`（仍原样过线，不翻译） |
| 启停 | 只有行级 `plugin.setEnabled` | 增 `plugin.setBundleEnabled`（按包名，回读真值）—— 供官方可选组与已安装包用 |
| 官方内置配置 | 无 | 新增 `plugin.builtinConfigs` / `plugin.saveBuiltinConfig`；`caps.pluginConfigs` 能力位 |
| 安装 / 卸载 / 进度 | `plugin.install` / `installStatus` / `cancelInstall` / `remove`（已有） | 原样保留；入口仍只在页顶安装 + 包详情卸载 |
| 页面 | 单一「按包分组的卡片 + 行级开关」 | 「已安装」信息架构：内置插件配置 / 官方实验与可选 / 其他已安装包；统一详情页 |
| 插件市场 / 发现 | 无 | **仍无**（见 §4） |
| 第三方任意插件页 | 不做（ADR-0009） | **仍不做**；只保留清单/状态/启停/安装日志。声明式 `volatile` 通用表单至今只有设计结论、仓库尚无实现，本片不新增（也不拿它冒充已完成能力） |

新增能力位 `caps.pluginConfigs` 的判据是 **`pluginManager` 与 `settings` 两个服务都在**
（`connector/src/dsh/caps.ts` 的 `pluginConfigsAvailable`），一处定义、装配与 `repo.info` 同读。

## 4. 明确的非目标

1. **插件市场 / 发现 / 推荐**：宿主 `listBundles` 的 on-demand 目录是离线 metadata，但安装后
   的「更新」链路（`updateBundle` / `listVersions`）本片没接，`inspect` 前置、构建脚本批准也没有手机入口。
   没有真实可用的安装/更新闭环就不放市场入口或死按钮 —— **留到下一片**。
2. **on-demand 官方 bundle 安装**（Claude Code / Codex 子智能体）：可见性依赖 `availability:'missing'`，
   本片不展示、不安装；`plugin.install` 仍只走页顶手动 spec。
3. **Web Search / Fetch 与 CUA 的原生页面**：rc5 确有 namespace 与字段（见 §1），本片只登记能力矩阵，
   不画半成品页面。
4. **第三方插件任意页面 / slot 的通用渲染**：不随本片改变（ADR-0009）；官方内置配置靠**显式 registry**，
   不从 Schemastery schema 反推字段。
5. **升级、`approvedBuilds` 交互、安装源切换、版本豁免**：不在本片。
6. **0.4.0-alpha.1 的任何 API**：不是当前可用前提；`connector/package.json` 的 peer 范围保持
   `>=0.3.0-rc.1 <0.4.0-0`，不改。
7. **会话列表的 worktree / 变更请求状态徽标**：rc5 的 forge bundle 在会话行尾有两类图标 ——
   `packages/experimental/client-ui-forge/src/client/SessionRowForge.tsx:68-72` 的 worktree
   分支图形（条件 `values.forgeWorktree !== null`，
   `packages/experimental/client-ui-forge/src/client/session-list.ts:53`），以及
   `packages/experimental/client-ui-forge/src/client/SessionRowForge.tsx:73-83` 的最紧急变更请求状态图形（排序见
   `packages/experimental/client-ui-forge/src/client/session-list.ts:39,54-61`）。截图里的紫色三节点
   图形是 `merged` 的变更请求形状（`packages/experimental/client-ui-forge/src/client/glyphs.tsx:55-61`）。dsh-mobile 的列表投影
   白名单只有 5 个键（`connector/src/protocol/session-row.ts:36-47`），不含 `forgeWorktree` /
   `forgeChangeRequests`，App 也没有渲染位 → **本片只把 forge bundle 放进「官方实验与可选」
   组可启停，未接会话列表状态**。生命周期 state 不在 summary 里，来自
   `forgePanel.changeRequestStates(signal)` 流（`packages/experimental/client-ui-forge/src/index.ts:309-313`）——
   下一片若接，除了白名单与 Dart 解析，还得接这条服务流，不能从 URL 猜 merged。
8. **浏览器（Orca Mobile 的 `MobileBrowserPane`）**：那是 Orca 自己 host browser RPC 的远程
   截屏面板（`D:\sudy\github\orca\mobile\src\browser\MobileBrowserPane.tsx:185-224`），
   dsh-mobile 没有对应的浏览器 RPC。rc5 的 DSH 自带 `packages/client/ui-sidebar-browser`
   （Electron `<webview>` / Web iframe 的 client UI，
   `packages/client/ui-sidebar-browser/README.zh.md:12`），但它是纯客户端插件，host 侧
   `packages/client/ui-sidebar-browser/src/index.ts:1-4` 只有空 `apply()`，connector 也没有接
   → **本片只借鉴了列表 / 详情结构和分段控件，没有做浏览器面板**；App 现有的只有
   `docs/subsystems/html-preview.md` 的离线
   HTML 预览，不是浏览器。

## 5. 运行证据（2026-12-24，本机隔离 `DSH_HOME`）

- `dsh --version` → `0.3.0-rc.5`；`dsh --profile web --no-open --port 3099` 启动成功。
- `POST /api/settings/describe`（带 `?token=` 换来的 cookie）→ 33 个 namespace；上表值均为原样摘录。
- `POST /api/pluginManager/listBundles` → 29 条（21 official / 19 optional / 2 on-demand）。
- 写回闭环（同一隔离 profile，HTTP 调 `settings/mutate`）：
  - `agent-loop.maxParallelToolCalls` 10 → **3**（rev 0→1，`user.maxParallelToolCalls=3`）→ `unset` → **10**（rev 2，`user={}`）。
  - `subagent`：`{1,8}` → `{2,4}`（rev 1）→ `unset` → 回 `{1,8}`（rev 2）。
  - `subagent-model-selection-settings`：`enabled` false→true、`allowedModels` 加一条
    `{provider:'deepseek-official',model:'deepseek-flash'}`、`defaultModel` 同路由 → 重读一致 → `unset` 回默认。
  - `pluginManager/setBundleEnabled`：`dsh-experimental-session-titles-bundle` false→true（`application:'applied'`，
    重读 `enabled:true`、rows 1）→ false。
- 布局实验：`docs/prototypes/plugin-center/measure-results.json`（手机 390 与平板 800）。

## 6. 复现入口

一条命令复核（隔离 `DSH_HOME`、不碰日常 profile；脚本自起自停 `dsh --profile web`）：

```powershell
node connector/tools/verify-plugin-center-host.mjs
```

2026-12-24 实跑：33 namespaces；agent-loop 10 → 3 → 10；subagent `{1,8}` → `{2,4}` → `{1,8}`；
模型选择启用/授权/默认路由写入并 unset 回默认；29 bundles = 21 official / 19 official+optional；
session-titles bundle false → true（rows>0）→ false。

```powershell
$env:DSH_HOME = "$env:TEMP\dsh-rc5-probe"
dsh --profile web --no-open --port 3099
# 另一个终端：读 settings/describe、pluginManager/listBundles，或 settings/mutate 写回
node docs/prototypes/plugin-center/measure.mjs   # 先按脚本头部用法起 headless Chrome（cdp.ps1 -Port 9411）
```

引用纪律：本文 `packages/...:行号` 取 rc5 安装包内的同一路径源码（0.3.0-rc.5），
不是 0.4.0-alpha.1 的参考检出；没有查到的写「未找到」。
