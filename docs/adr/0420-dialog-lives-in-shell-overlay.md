# 手机连接弹框挂到 shell.overlay，概览写明 P2P 状态

Status: implemented
Date: 2026-12-28

## Problem

1. **点「关闭」要等 1–2 秒。** `connector/client.js` 原来把弹框注册在 `main` keyed 槽
   （`packages/client/ui-layout/src/client/index.ts:72`）。DSH 的 `AppFrame` 每次只渲染
   选中的那个 key：`renderSlot('main', {}, { entryKey: panelId ?? 'conversation' })`
   （`packages/client/ui-layout/src/client/AppFrame.tsx:48-53`）。于是选中 `dsh-mobile`
   会把会话整棵卸载，点关闭调 `ctx.layout.selectPanel(null)` 时再把整棵会话重新挂载。
   隔离 DSH 0.4.0-rc.1 web 实例里复制用户当前会话
   （`session-f58db4dc-3c20-4552-9477-f3d4e2f6f25f`，压缩 1.75 MB）实测：`main` 槽内有
   **9853 个 DOM 节点**、`innerText` 10985 字符；旧路径从点击关闭到弹框消失并恢复主面板
   约 **240–300 ms**，且弹框消失与主面板恢复同帧。用户桌面 Electron 里体感约 1–2 秒。
2. **概览看不出有没有 P2P。** `p2pAvailable(mode, enableP2p) =
   mode === 'auto' && (enableP2p ?? true)`（`connector/src/config.ts:148-149`），
   `enableP2p` 的配置默认值也是 `true`（`config.ts:186-188`）。P2P 不是第三条可拨通道：
   手机先连上中转，再经已有 E2EE 通道发 `p2p.negotiate`、打洞，打通后把业务帧换到 UDP；
   打不通就静默留在中转（`docs/subsystems/p2p-direct.md` §1、§7）。连接器在 `auto` 模式
   且没关 `enableP2p` 时 P2P 一直可用，但概览只有「直连监听中 · 中转已连接」和可拨地址，
   用户无法确认 P2P 是否开启，于是以为没有 P2P。

## Decision

1. 弹框改挂 root 级 `shell.overlay` list 槽（`packages/client/ui-layout/src/client/index.ts:104`，
   `AppFrame.tsx:287,334-336` 每帧渲染；定位样式见 `AppFrame.module.css:398-407`）。
   插件模块级布尔 store + `usePanelOpen` 驱动 `ConnectorOverlay`，弹框开合不改变
   layout 的 `main` 选中键，也不卸载会话。弹框内容仍由 `createPortal` 挂 `document.body`
   （与 DSH `Modal` 相同，`packages/client/ui-primitives/src/client/Modal.tsx:95`）。
   这偏离了 [ADR-0408](0408-ui-redesign-v3-ocean-craft.md) 中“保留原槽位”的视觉重构约束，
   0408 的视觉规范继续有效。
2. 侧边栏入口位置不变：仍是 `sidebar.panellist` 列表槽、`order: 5`
   （`packages/client/ui-sidebar/src/client/index.ts:91`）。`EntryIcon` 在 effect 里找到
   自己所在的 `<button>`，仅当它在 `<nav>` 内且不在 `[role="menu"]` 内时，在捕获阶段
   接管点击（`preventDefault` + `stopImmediatePropagation`），只调 `setPanelOpen(true)`；
   否则宿主行默认的 `onClick = ctx.layout.selectPanel(id)`
   （`packages/client/ui-sidebar/src/client/index.ts:83`）会把主面板切走。
3. 同一个 `id` 的 `main` key 保留为**兜底**：从「更多」菜单等仍走标准 `selectPanel`
   的路径仍能打开弹框，代价是那一次仍会重新挂载会话。`main` 里的关闭仍是
   `selectPanel(null)`。
4. 概览状态卡新增一行只读 P2P 状态，判据与电脑侧 `p2pAvailable` 相同：
    `connection` 未读到时不出这行；`enableP2p === false` 时优先说「已关闭（可在『连接设置』开启）」；
    未关闭但 `connectionMode` 为 `lan` / `relay` 时说「仅『自动』模式下生效」；其余（`auto` 且未关）说
   「已启用（自动模式下允许尝试）」。文案明确是配置状态，不是当前链路；真实 P2P 链路仍由在线
   设备行报告。中英文键同步；开关仍只在「连接设置」页。
   不新增 P2P 可拨地址或通道，P2P 仍按 `p2p-direct.md` 由手机在中转之上协商。

## Alternatives considered

1. **保留 `main` 弹框，关闭时先本地隐藏再 `selectPanel(null)`。**
   最强理由：改动最小，弹框能先消失。为何被否：会话仍要重新挂载，主界面仍会空白/停顿；
   根因（keyed 槽只能有一个 key）没动。
2. **把入口改到侧边栏底部/操作菜单，或只从「更多」菜单进。**
   最强理由：不必拦截宿主行的点击。为何被否：用户明确要求入口在「插件下面、工作区上面」；
   且菜单路径仍走 `selectPanel` → `main`，关闭慢的问题照旧。
3. **请 DSH 宿主在切换 `main` 时保留会话挂载。**
   最强理由：一次解决所有把 `main` 当弹框用的插件。为何被否：需要改宿主
   `AppFrame.tsx:48-53` 的 keyed 渲染，插件无法发版控制；当前标准槽已能实现叠层。
4. **直接由侧边栏条目组件 `createPortal` 渲染弹框，不经 `shell.overlay`。**
   最强理由：少注册一个槽。为何被否：弹框生命周期会绑在侧边栏的挂载/折叠上，且绕开了
   宿主为浮层提供的标准落点。
5. **概览里也画 P2P 开关或「P2P 地址」。**
   最强理由：看起来最直接。为何被否：概览只报状态，开关归「连接设置」；P2P 没有可拨地址
   （候选随会话生灭，`p2p-direct.md` §6 明确不把 `p2p` 写进落盘端点），写出来就是错话。

## Consequences

- 收益：关闭弹框不再重建会话。隔离实例实测 DOM 变更：打开约 **4 ms**，点「关闭」约 **2 ms**，
  Esc 约 **4.9 ms**，点遮罩约 **1.8 ms**；关闭前后 `main` 节点身份不变、9853 个节点不变、
  选中会话与滚动内容保留。Electron 未直接量测，但关闭路径上不再有会话挂载这一项。
- 收益：概览直接回答「P2P 到底开没开」；三种状态各有明确文案，中英文测试钉住。
- 代价：`EntryIcon` 依赖宿主侧边栏行结构（`<nav>` 里的 `<button>`）挂捕获监听。宿主若改 DOM
  结构，监听挂不上，点击会回落到 `main` 兜底：弹框仍能打开，但关闭慢的旧问题会回来，
  同时测试里的注册/源码断言不会发现这类 DOM 结构变化，需要真机/浏览器验证兜底路径。
- 代价：弹框显隐是插件模块状态，与 layout 的当前主面板互相独立；通过「更多」菜单打开的
  `main` 兜底弹框走 `selectPanel(null)`，与叠层路径不是同一份关闭动作。

## 代码入口回指

- `connector/client.js`：`usePanelOpen` / `setPanelOpen`（模块 store）、`EntryIcon` 捕获点击、
  `ConnectorDialog`、`ConnectorPanel`（main 兜底）、`ConnectorOverlay`（shell.overlay）、
  `apply()` 的三处 `ctx.slots.inject`、概览 P2P 状态行。
- `connector/tests/client-panel.test.ts`：三槽注册与顺序、捕获监听源码断言、P2P 配置状态的五种组合。

## 验证

- `node --check connector/client.js` → 通过。
- `cd connector && pnpm exec tsc --noEmit` → 0 错误；`pnpm build` → 成功；`pnpm test` →
  **1019 / 1019**（新增 P2P 配置组合状态测试与 P2P 资源收口回归）。
- 隔离 `DSH_HOME` + 本机安装的 DSH 0.4.0-rc.1 web（`--profile web --port 53701`）加载仓库插件，
  打开用户重会话后实测：9853 个 DOM 节点下，点侧边栏「手机」→ 弹框出现且 `main` 节点与
  9853 个节点不变、选中会话不变；点「关闭」/ Esc / 遮罩 → 弹框 DOM 移除（用 MutationObserver
  与 `setTimeout` 轮询量得约 2–5 ms，rAF 在无头 Chrome 中被节流到约 1 s，不作为耗时口径），
  `main` 节点身份与标记不变；截图确认概览显示「P2P：已启用（自动模式下允许尝试）」—— 这是配置状态，
  不是当前链路已经 P2P。
