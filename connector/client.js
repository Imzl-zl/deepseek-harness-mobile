/**
 * 连接器的**浏览器半侧**：DSH Web GUI 里「手机」入口的管理弹框。
 *
 * ## 为什么是手写的，而不是 TS + 打包
 *
 * DSH 的 client bundle 必须是 `window.__ModuleLoader__.load({id, factory})` 这种
 * **闭包工厂**格式（`client-modules/src/client/manifest.ts:10`），React 从浏览器的
 * 模块表 `require` 进来（不装第二份、不走 CDN、不 UDU 探测）。
 * 产出这种格式的共享 tsdown 预设（`packages/client/tsdown.client.ts`）在 DSH 仓库里，
 * 依赖 lightningcss 与仓库内相对路径 —— 我们是不在 DSH workspace 的独立工程，用不了它。
 *
 * DSH 的插件开发技能因此提供了一条**手写**的第一等路径
 * （`templates/decoration/client.js` 就是手写的），本文本走那条。
 * 代价是这一份没有类型检查，所以它**刻意薄**：所有判断都在电脑侧
 * （`src/admin/routes.ts` 与 `src/admin/device-admin.ts` 有单测），
 * 这里只做「fetch 端点 → 渲染」。
 *
 * ## 入口是哪个 slot（2026-10-17 从插件页卡迁到侧边栏弹框）
 *
 * 用户原话：「我之前不是说不要插件列表这个 UI？要左侧边栏的入口的弹框 UI……
 * 你就在插件下面，工作区上面啊？点击弹框多方便？？还有这个位置别的插件可能
 * 也会占，所以你不能硬编码，要规范，标准啊」。
 *
 * 所以走**标准槽**，一个字节的位置都不硬编码：
 *
 * 1. `sidebar.panellist`（列表槽，`ui-sidebar/src/client/index.ts:91` 声明）——
 *    **order 5**：插件（`ui-plugin-manager` 的 order 0）之下、自动化任务
 *    （`ui-schedule` 的 order 10）之上，而面板列表整体在工作区树上方，
 *    于是正是"插件下面、工作区上面"。别的插件照样往这个槽注册、各自排序。
 * 2. `shell.overlay`（root 级列表槽，`ui-layout/src/client/index.ts:104` 声明，
 *    `AppFrame.tsx:287,334-336` 每帧渲染）—— 真正的**弹框**挂在这里（`createPortal` 挂 body，
 *    点遮罩/Esc 关只关叠层）。它不占 `main`：`main` 是 keyed 槽，选中它会把
 *    会话整棵卸载，关回来要重新挂载 —— 用户会话上万 DOM 节点时点「关闭」会
 *    等 1–2 秒才消失（见 `docs/adr/0420-dialog-lives-in-shell-overlay.md`）。
 *    侧边栏行仍要一个 `main` key 才能注册进标准 `sidebar.panellist`；点击行
 *    由图标上的捕获监听拦下、直接开叠层。`main` 的同一个 key 保留成**兜底**
 *    （万一行那句拦截没命中，或别处直接 `selectPanel('dsh-mobile')`）。
 *
 * 原来的 `plugins.bundle.config`（插件页组合包详情卡）**已撤**：用户明确不要
 * 那个入口，而同一个管理面不该有两个家。
 *
 * ## 为什么 `dsh.client` 不列 `inject`
 *
 * `inject` 的语义是"**我的 bundle 物化前，哪些包的 factory 必须先到位**"
 * （`client-modules/src/client/manifest.ts:47-48`），**不是** cordis 的服务依赖 ——
 * 后者在本文件底部 `exports.inject = ['slots', 'locale', 'layout']`。
 * 本 bundle 只 `require('react')` 与 `require('react-dom')`，而它们在
 * `client/web/src/platform.ts:8-9` 的 `PLATFORM_MODULES` 里，是 shell 共享进冻结
 * 模块表的**基线外部**，白拿。所以一个模块表 inject 都不该列。
 * （第一版列了 `dsh-client-ui-plugin-manager`，理由是"我要往它的 slot 注册"——
 *  **那是服务依赖，不是模块表依赖，猜错了**。）
 *
 * ## 为什么不要 require Harness Client 包
 *
 * `references/practices.md:35` 的原话：它们变来变去、plain-JS 没有类型检查，
 * 而一个抛错的组件会让整个 slot 条目变白（console: `slot entry crashed in '<slot>'`）。
 * 所以控件自己画。**样式只引用 `--dsw-alias-*` token**（同一条 practices 的约定：
 * "Tokens then remain the only shared styling dependency"），
 * token 定义在 `ui-theme/src/styles/design-platform.css`。
 *
 * ## 面板怎么排
 *
 * 按操作者的任务频率自上而下：
 *
 * 1. **状态**（最高频："我的手机连上了吗"）—— 连接态 + 在线台数 + 拨向哪条路；
 *    其下是**传输方式**：每条通道一个开关 + 「全部启动/全部停止」（2026-10-17
 *    用户：「不是有两中方式为啥就一个开关」）。通道列表来自 `GET /transport`，
 *    加新方式自动长一行；
 * 2. **设备**（"管理"）—— 在线的排最前；每行动作是**停用 / 启用**（可逆，一对布尔，
 *    照 DSH `setBundleEnabled(name, enabled)`）+ **删除**（硬，抹掉行）；多选走行首
 *    checkbox 与顶部浮现栏；已停用默认折叠；底部按状态清（只剩"已停用 / 全部"）；
 * 3. **配对新手机**（最低频）—— 出码 + 二维码 + **倒计时**（到期自动清）。
 *
 * 顺序的依据：看一眼状态 > 偶尔管理 > 极少配对。把配对放最上面会让
 * 90% 的访问先看到一张和自己无关的二维码。
 *
 * ## 词汇：界面说「停用 / 启用 / 删除」，底层仍叫 `revokedAt`
 *
 * 照 DSH `locales.ts:199-201` 的 `启用 / 停用 / 删除` 与 `:63` 的状态词
 * `未运行 / 运行中`、`:46` 的 `已停用`。**字段与协议一个都没改名** ——
 * 服务端行的 `revokedAt`、状态里的 `revoked` 布尔都照旧（形状透传原则），
 * 变的只是操作者看到的词。
 *
 * ## 破坏性操作：页面内 DOM 对话框，不用 `window.confirm`
 *
 * 2026-10-15 事故：`chrome-devtools` 的 `evaluate_script` 有个 `dialogAction`
 * 参数**默认 accept**，脚本点到「清掉当前离线（31）」，`window.confirm` 被自动
 * 接受，**31 条设备记录被硬删除**（含用户自己那台 —— 他当时正在排查重连，是离线态）。
 * 原生对话框挡不住自动化，页面内的才挡得住。
 *
 * 对话框的形状照 DSH `confirmUninstall`（`PluginManagerPage.tsx:1367-1390`）：
 * 标题问句 + 一句后果 + 确认键，样式只用 `--dsw-alias-*` token 自己画。
 * **逐动作文案必须对上新行为**：事故里确认框写"已吊销记录"而实际删的是离线记录，
 * 这种张冠李戴不允许再出现 —— 所以每处的后果句都写清"到底会发生什么"。
 *
 * ## 多选为什么是"浮现操作栏"，不是"编辑模式"
 *
 * **有意偏离 DSH 插件管理器范式**：那边是逐行开关 + 逐个确认、**没有多选**
 * （`manager-store.ts:650-681` 只有 `setRowEnabled` 与 `uninstall` 两个行级动作）。
 * 偏离的理由：用户原话"最好就是禁用也可以解禁删除，可以多选删除单个删除"——
 * 真机联调会攒下几十行"配对过、连过一次、再没连过"的记录，挑几台删是真实场景。
 *
 * 而**不选"编辑模式"切换**：多选是**临时动作**（挑完就删、删完就散），
 * 模式切换会改变整个列表的交互语义 —— 进编辑态后每行首当其冲的是勾选框而不是
 * 名称，行级按钮的语义也要跟着收起来，用户为了删两台要先切换再切回。
 * 浮现栏挂在列表顶部、只在有勾选时出现，**不改变行本身**：没勾选时列表与
 * 单行操作一模一样，勾选后多出的只是一个"已选 N 台 / 删除所选 / 取消"。
 *
 * ## 在线的设备：按状态清绝不碰，显式点名可以删
 *
 * 服务端按**形状**判（`device-admin.ts` 不变量 2）：
 * - `scope: 'revoked' | 'all'`（按状态清）**绝不碰在线的** —— 它的人口是隐式的
 *   一整类，2026-10-15 事故的危险正来自隐式人口。跳过的台数由 `skippedOnline`
 *   报回来，所以按状态清的确认句必带"在线的 {s} 台会跳过"。
 * - `devIds`（显式多选 / 单台）**可以删在线的** —— 操作者指着某一行、逐个勾的，
 *   意图无歧义。手机丢了还在线，要立刻弄死它，为此先"让那台手机断开连接"是荒谬的。
 *   所以显式删除的后果句**不提"跳过"**，只说明白"删了会怎样"。
 *
 * ## 失败必须带原因
 *
 * 照 DSH `presentation.ts:63-70` 的 `停用失败：{reason}` / `启用失败：{reason}` /
 * `删除失败：{reason}`。静默的失败会让人以为按钮坏了，比报错更难排查。
 * 提示行放在**面板顶部**：停用失败了，消息却出现在最下面那张配对卡上，用户不会往那儿看。
 */
window.__ModuleLoader__.load({
  id: 'dsh-mobile-connector',

  factory(require) {
    const React = require('react')
    // `react-dom` 在平台的 PLATFORM_MODULES 里（`client/web/src/platform.ts:9`），
    // 与 react 同级的基线外部 —— 弹框用它挂到 body（主面板是根级区域，
    // 不会被带 transform 的祖先带跑）。
    const ReactDOM = require('react-dom')
    const h = React.createElement
    const { useCallback, useEffect, useRef, useState } = React

    const STATUS = '/api/dsh-mobile/status'
    const PAIR = '/api/dsh-mobile/pair'
    const TRANSPORT = '/api/dsh-mobile/transport'
    const ADVERTISE = '/api/dsh-mobile/advertise'
    const ENABLED = '/api/dsh-mobile/devices/enabled'
    const REMOVE = '/api/dsh-mobile/devices/remove'
    // 「连接」卡（2026-10-29）：中转地址 / 公网明文开关 / 直连端口 / 令牌。
    // 值的写入走 DSH 的 `settings.update`（落当前 profile 的 cordis.patch.yml），
    // 令牌走凭据记录面 —— 判据全在电脑侧（`src/admin/connection-card.ts`）。
    const CONNECTION = '/api/dsh-mobile/connection'
    /** 查更新（只读；电脑侧代查 npm，见 `src/admin/update.ts`）。 */
    const UPDATE = '/api/dsh-mobile/update'
    /**
     * 手机 App 的下载页（GitHub Release 的 latest 永远指向最新一版）。
     *
     * 为什么放在面板里：插件是从 npm 装的，App 不是 —— 用户装完插件、看到「配对新手机」
     * 那一刻手里往往还没有 App。把出口放在同一张卡上，比让人去翻 README 靠谱。
     */
    const APP_RELEASES = 'https://github.com/Imzl-zl/deepseek-harness-mobile/releases/latest'

    /**
     * 读应答体，**失败也要说人话**。
     *
     * 以前各处直接 `await response.json()`：管理面没挂上时 DSH 的共享通道回的是
     * 纯文本 `not found`，`json()` 抛的是 `Unexpected token 'o', "not found" is not
     * valid JSON` —— 用户看到的是**解析器原话**，看不出"接口没挂"（2026-11-01 真机）。
     * 这里统一成 `HTTP <状态>: <正文前 80 字>`，正文不是 JSON 就当错误抛。
     */
    const jsonOf = async (response) => {
      const text = await response.text()
      try {
        return text === '' ? {} : JSON.parse(text)
      } catch {
        throw new Error(`HTTP ${response.status}: ${text.slice(0, 80).trim() || '空应答'}`)
      }
    }

    /**
     * 内置中转（开箱即用的那条）。**电脑侧拨号形状，带 `/ws/connector`**：
     * 连接器自己拼这条路径（`src/transport/relay-link.ts` 的 `base.pathname`），
     * 而手机侧用的是根地址（它自己拼 `/ws-ticket` 与 `/ws/device`）。
     *
     * 写在这里是为了让「连接」卡的中转**是选出来的**：内置那条默认就在，
     * 用户换了自己的之后还能切回来，不用记地址（用户原话：「你这个应该是选择框的吧，
     * 可以选我的，可以自己输入」）。
     */
    const BUILTIN_RELAY_URL = 'wss://dsh.0t0.me/ws/connector'

    /**
     * 从中转拨号地址推导出浏览器控制台地址。
     *
     * 连接器拨的是 `wss://host/ws/connector`，而账号页在中转根上（`/login`）：
     * 只换协议、丢路径，不猜子路径。解析失败 / 空串 → `null`（不渲染链接）。
     * 已登录时 `/login` 会 302 到 `/console`，所以一个链接同时覆盖"注册/登录"与"看用量"。
     *
     * Note: 为什么按 host 推导、为什么链到 /login —— 见
     * `.agents/notes/implemented/2026-11-02-connection-card-opens-relay-console.md`
     */
    const relayConsoleUrlOf = (relayUrl) => {
      try {
        const url = new URL(relayUrl)
        if (url.protocol !== 'wss:' && url.protocol !== 'ws:') return null
        return `${url.protocol === 'wss:' ? 'https:' : 'http:'}//${url.host}/login`
      } catch {
        return null
      }
    }

    /** 侧边栏条目与主面板共用的 id（标准槽用字符串键，不 branded）。 */
    const PANEL_ID = 'dsh-mobile'

    const NS = 'settings.dshMobile'

    /**
     * 弹框叠层的开关（模块级小 store）。
     *
     * **为什么弹框不挂在 `main`**：`main` 是 keyed 槽，DSH 的 `AppFrame` 每次只
     * 渲染一个 key（`packages/client/ui-layout/src/client/AppFrame.tsx:48-53`），
     * 选中主面板会把会话整棵卸载；关回来时重新挂载会话（实测同一会话约 9800
     * 个 DOM 节点，Chrome 里点关闭到弹框消失 239–306 ms，Electron 里用户看到
     * 1–2 秒）。弹框是叠层，不是一页 —— 它挂在每帧都在的 `shell.overlay`，
     * 开关只是这个 store 的一个布尔。取舍与替代方案见
     * `docs/adr/0420-dialog-lives-in-shell-overlay.md`。
     */
    let panelOpen = false
    const panelOpenListeners = new Set()
    const setPanelOpen = (next) => {
      if (panelOpen === next) return
      panelOpen = next
      for (const listener of [...panelOpenListeners]) listener()
    }
    const usePanelOpen = () => {
      const [open, setOpen] = useState(panelOpen)
      useEffect(() => {
        const listener = () => setOpen(panelOpen)
        panelOpenListeners.add(listener)
        setOpen(panelOpen)
        return () => { panelOpenListeners.delete(listener) }
      }, [])
      return open
    }

    const zh = {
      title: '手机连接',
      // 侧边栏入口（`sidebar.panellist`，order 5：插件 0 之下、自动化任务 10 之上）。
      // 走标准列表槽、带 order —— 不硬编码位置，别的插件同样注册进来各自排序。
      entry: '手机',
      // ---- 「连接」卡（2026-10-29）----
      // 2026-12-08 起重排：一级面板收成「概览 / 连接设置」两个标签页，
      // 连接模式是唯一的"要不要走这条腿"的开关（通道启停不再出现在界面上）。
      connectTitle: '连接',
      tabOverview: '概览',
      tabSettings: '连接设置',
      modeTitle: '连接模式',
      modeAuto: '自动（推荐）',
      modeAutoNote: '同一 WiFi 直连；出门走中转',
      // 跨网 P2P（只在「自动」下生效）。
      p2pToggle: '跨网优先尝试 P2P 打洞直连',
      p2pToggleNote: '打不通就静默留在中转；局域网直连与中转本身不受影响',
      modeLan: '仅局域网',
      modeLanNote: '只监听局域网，不拨中转',
      modeRelay: '仅中转',
      modeRelayNote: '只走中转，不监听直连端口',
      advancedShow: '高级网络设置（端口 / 通道 / 上报地址）',
      advancedHide: '收起高级网络设置',
      portRequired: '选「自动」或「仅局域网」时要填一个直连端口',
      versionTitle: '版本',
      versionCheck: '检查更新',
      versionChecking: '查询中…',
      versionNew: '有新版本 {v}',
      versionUpToDate: '已是最新',
      versionIntro: '本机版本；点「检查更新」查 npm 上的最新版',
      versionUnknown: '查不到最新版本：{reason}',
      versionOpen: '打开 npm 页面',
      channelsTitle: '通道与地址',
      devicesTitle: '已配对设备',
      onlineConnections: '在线连接：{n}',
      activePairingRecords: '有效配对记录：{n}',
      replacementPending: '待新身份连接后替换',
      rosterPending: '本地已生效，中转名册正在同步',
      rosterSynced: '最近一次中转名册已同步',
      rosterDeferred: '本地已生效，中转名册待重连后同步',
      rosterError: '本地已生效，中转名册同步失败：{reason}',
      rosterUnknown: '中转名册同步状态未知',
      rosterRefresh: '刷新同步状态',
      legacyPairingShort: '旧配对短码 {code}',
      pairTitle: '配对新手机',
      pairHint: '一次性，5 分钟内有效；出码后列出这张码实际包含的路径。',
      // **只报通道事实，不预测码内容**（2026-11-17）：码里写哪几条路由出码那一刻的
      // 能力决定（直连还要能选出一个可上报的地址），面板在出码前无从知道。
      // 预测写在这里就是第二份判据 —— 上一版"本次二维码：…"正是在这个缝隙里撒了谎。
      pairChannelsBoth: '通道：直连监听中 · 中转已连接',
      pairChannelsLan: '通道：直连监听中 · 中转未连接',
      pairChannelsRelay: '通道：直连未启动 · 中转已连接',
      pairChannelsNone: '通道：直连未启动 · 中转未连接。请先启动其中一项。',
      // 监听在跑、但此刻没有局域网 IPv4（只剩组网 / IPv6）：说"直连未启动"是假话。
      pairChannelsLanNoAddress: '通道：直连监听中，但此刻没有局域网 IPv4 地址',
      pairChannelsLanNoAddressRelay: '通道：直连监听中（此刻没有局域网 IPv4 地址） · 中转已连接',
      pairChannelsUnknown: '正在读取通道状态…',
      // **此刻可拨的地址**：出码就是"当前网络的地址:端口"，面板要让人肉眼核对，
      // 而不是等手机报「连接不上」。判据与出码同源（服务端 `lanUrlsOf`）。
      pairLanAddresses: '此刻可拨：{list}',
      pairNoLanAddress: '直连在跑，但此刻没有局域网 IPv4 地址（可在「上报给手机的地址」里加一条）',
      // 装了插件不等于装了 App：出口就放在"出码"这张卡上。
      noAppHint: '还没装手机 App？',
      downloadApp: '下载最新版',
      // 登记失败 = 这张码只有局域网那条路（契约 §12.1 的 lanOnly），必须写在二维码旁边。
      pairLanOnly: '未登记中转：此码仅含局域网直连，须在同一 WiFi 下扫码。',
      // **正面也要说**：登记成功时用户需要知道跨网络可用，而不是从"没有警告"去猜。
      pairRelayReady: '此码含两条路径：局域网直连；中转（已登记）。',
      pairRelayOnly: '此码仅含中转（已登记）：不在同一 WiFi 时也能配对。',
      // 出码之后中转又断了：登记随连接器断开失效，**不能继续显示"已登记"**。
      pairRelayDropped: '中转已断开：此码的跨网络路径已失效，请重新出码（同一 WiFi 仍可用）。',
      relayLabel: '中转',
      connectorIdLabel: '本机标识（中转「添加我的电脑」时填它）',
      relayConnected: '已连接',
      relayConnecting: '重连中',
      relayStopped: '未运行',
      relayPublic: '公网',
      relayPrivate: '内网',
      addressLabel: '中转',
      addressPlaceholder: 'wss://relay.example.com/ws/connector',
      addressBuiltin: '内置中转',
      addressCustom: '自定义',
      // 文案必须写明"内容仍端到端加密"：明文的代价只是元数据（契约两档判据的同一句话）。
      allowPublicPlain: '允许公网明文 ws://',
      allowPublicPlainInert: '当前地址是 wss://，这项不生效',
      tokenLabel: '令牌',
      tokenSet: '已设置',
      tokenUnset: '未设置',
      tokenPlaceholder: '留空 = 不改',
      tokenClear: '清除令牌',
      tokenOpenConsole: '去注册 / 登录',
      // 后果句必须写清"会发生什么 + 怎么恢复"：删掉后重建中转通道会立刻断开，
      // 而恢复要在服务器上重签令牌（面板里贴回来即可，不用改文件）。
      tokenClearTitle: '清除连接器令牌？',
      tokenClearDescription: '这台电脑会立刻断开中转；恢复要重新签发令牌并填回。',
      listenLabel: '直连端口',
      save: '保存',
      saving: '保存中…',
      reconnecting: '正在重连…',
      settingsUnavailable: '这个部署没有设置服务（settings），无法在这里改配置',
      failedConnection: '保存失败：{reason}',
      failedToken: '令牌没写进去：{reason}（配置已生效）',
      failedClearToken: '清除令牌失败：{reason}',
      // 传输面**只读**：起停由「连接模式」决定，界面不再提供运行时开关
      // （两套开关语义不同却长得一样，是 2026-12-08 之前最难解释的一处）。
      channelRunning: '运行中',
      channelStopped: '未运行',
      // ---- 上报哪些地址（2026-10-18）----
      // 监听面**按设计枚举全部非内部网卡**，默认上报的是**此刻的全部局域网 IPv4**
      // （判据只看地址段，不猜网卡名/MAC）。所以装了 VMware 的机器会把那些
      // `192.168.x.1` 也报出来 —— 手机并行拨、先通先用；确实不想要就点名删除。
      advertiseTitle: '上报给手机的地址',
      // 界面词与设备那一段一致：**删除**（= 不再报给手机；网卡还在，可恢复）。
      advertiseHide: '删除',
      advertiseShow: '恢复',
      advertiseShowHidden: '已删除 {n} 条 · 展开',
      advertiseHideHidden: '收起已删除',
      advertiseMore: '更多地址（{n}）',
      advertiseMoreHide: '收起更多地址',
      advertiseReport: '上报',
      advertiseFoldedHint: '默认不上报；需要时点名上报。',
      advertiseExtra: '手动添加',
      // **占位不写死 IP**：这一栏只收局域网明文直连（`advertise.ts` 的
      // `assertExtraAddress` 只放 `ws://` + 非公网），所以示例只能是"电脑的
      // 局域网地址"这个形状，不能摆一个别人家网段的 IP 当范例。
      advertiseAddPlaceholder: 'ws://<电脑局域网IP>:8790',
      advertiseAdd: '添加',
      failedAdvertise: '改上报地址失败：{reason}',
      close: '关闭',
      pairedAt: '配对于',
      // **重新配对 = 换凭证、替换旧行**（2026-10-17 用户："为啥每次扫都是一个
      // 新设备"）：手机重新扫码时自报旧 pairingId，电脑侧按它替换同一行
      // （换密钥/换令牌，配对于保留首次时刻）。首配（没有旧行）才写新行。
      // 取舍：.agents/notes/implemented/2026-10-17-repair-replaces-device-row.md
      // 连接态（桥接拨通了吗）与设备态（这台在跑吗）是两问，用词因此不同：
      // 前者答"我的手机连上了吗"，后者照 DSH 的状态词（`locales.ts:54,63`）。
      running: '已连接',
      idle: '未连接',
      foreground: '前台',
      background: '后台',
      // 此刻这条链路（只读事实：`presence.ts` 的 live 表按"这条 socket 从哪来"给）。
      linkLan: '局域网',
      linkP2p: 'P2P',
      linkRelay: '中转',
      // 概览卡里的 P2P 状态：P2P 不是可拨地址/通道，只在连上中转后由手机发起
      // （`docs/subsystems/p2p-direct.md` §7）；这一行回答"我到底有没有 P2P"。
      p2pStatusOn: 'P2P：已启用（自动模式下允许尝试）',
      p2pStatusOff: 'P2P：已关闭（可在「连接设置」开启）',
      p2pStatusAutoOnly: 'P2P：仅「自动」模式下生效',
      disabled: '已停用',
      neverSeen: '还没答过话',
      deviceShort: '短码 {code}',
      devicesHint: '设备码对照手机「设置 → 关于与连接」；正常覆盖升级和重配不变。新身份连上后替换旧记录，未关联的历史配对请确认后清理。',
      lastAnswered: '最近答话',
      connectionNow: '此刻连接',
      justNow: '刚刚',
      minutesAgo: '{n} 分钟前',
      hoursAgo: '{n} 小时前',
      daysAgo: '{n} 天前',
      // 界面词：停用 / 启用 / 删除（DSH `locales.ts:199-201`）。
      disable: '停用',
      enable: '启用',
      remove: '删除',
      disableSelected: '停用所选',
      selectedAllDisabled: '选中的设备都已停用；要清理记录请到下面「已停用」里删除',
      selectedCount: '已选 {n} 条记录',
      cancel: '取消',
      cleanRevoked: '清掉已停用记录（{n}）',
      clearAll: '清空全部记录（{n}）',
      showRevoked: '已停用记录 {n} 条 · 展开',
      hideRevoked: '收起已停用',
      pair: '出配对码',
      pairing: '出码中…',
      scanHint: '用手机 App 的「扫一扫」扫它',
      expiresIn: '{t} 后过期',
      expired: '二维码已过期，重新出码',
      noDevices: '还没有设备配对过。',
      loadFailed: '读取失败',
      // ---- 确认对话框：标题问句 + 一句后果 + 确认键（照 DSH `confirmUninstall`）----
      // **后果句逐字对上新行为**：2026-10-15 事故里确认框写"已吊销记录"而实际删的
      // 是离线记录。这里每一处都写清"到底会发生什么"。
      confirmDisableTitle: '停用「{name}」？',
      confirmDisableDescription: '那台手机现在就会断开,下次重连也会失败,需要重新配对才能恢复。记录仍会保留。',
      confirmRemoveTitle: '删除「{name}」？',
      confirmRemoveDescription: '那台手机需要重新配对。',
      // 处理中的设备：**先停用再删除**（一步到位的删除）。顺序不是界面偏好：
      // 停用会立刻收连接、让那台手机拿到终态；先删行会让它永远收不到"你被移除了"。
      confirmRemoveActiveTitle: '删除「{name}」？它现在还在用。',
      confirmRemoveActiveDescription: '会先停用它（立刻下线、拿到终态），再抹掉这条记录。那台手机必须重新扫码配对。',
      // 显式删除**可以删在线的**（见文件头），所以在线那台不是"不会删除"，
      // 而是"它在用，删了就得重新配对"——"跳过"只属于按状态批量。
      confirmDisableSelectedTitle: '停用所选的 {n} 条记录？',
      confirmCleanRevokedTitle: '删除已停用的 {n} 条记录？',
      confirmCleanRevokedDescription: '对应手机需要重新配对。',
      confirmClearAllTitle: '删除全部 {n} 条记录？',
      confirmClearAllDescription: '在线连接 {s} 条会跳过。对应手机需要重新配对。',
      // ---- 失败必须带原因（照 DSH `停用失败：{reason}`）----
      failedDisable: '停用失败：{reason}',
      failedEnable: '启用失败：{reason}',
      failedRemove: '删除失败：{reason}',
      skippedOnline: '已跳过 {n} 条在线连接（正在用的不动）',
    }
    const en = {
      title: 'Mobile link',
      entry: 'Phone',
      // ---- Connection card (2026-10-29) ----
      connectTitle: 'Connection',
      tabOverview: 'Overview',
      tabSettings: 'Connection',
      modeTitle: 'Connection mode',
      modeAuto: 'Automatic (recommended)',
      modeAutoNote: 'Direct on the same Wi-Fi; relay when away',
      p2pToggle: 'Try P2P hole punching across networks',
      p2pToggleNote: 'If it fails it stays on the relay silently; LAN direct and relay are unaffected',
      modeLan: 'LAN only',
      modeLanNote: 'Listen on the LAN only; never dial the relay',
      modeRelay: 'Relay only',
      modeRelayNote: 'Relay only; no direct port is opened',
      advancedShow: 'Advanced network (port / channels / reported addresses)',
      advancedHide: 'Hide advanced network',
      portRequired: 'Enter a direct port for Automatic or LAN only',
      versionTitle: 'Version',
      versionCheck: 'Check for updates',
      versionChecking: 'Checking…',
      versionNew: 'Update available: {v}',
      versionUpToDate: 'Up to date',
      versionIntro: 'Installed version; check for the latest on npm',
      versionUnknown: 'Could not check: {reason}',
      versionOpen: 'Open npm page',
      channelsTitle: 'Channels & addresses',
      devicesTitle: 'Paired devices',
      onlineConnections: 'Online connections: {n}',
      activePairingRecords: 'Active pairing records: {n}',
      replacementPending: 'Waiting for new identity to connect before replacement',
      rosterPending: 'Local change saved; relay roster is syncing',
      rosterSynced: 'The last relay roster update was synced',
      rosterDeferred: 'Local change saved; relay offline, roster sync deferred until reconnect',
      rosterError: 'Local change saved; relay roster sync failed: {reason}',
      rosterUnknown: 'Relay roster sync status unknown',
      rosterRefresh: 'Refresh sync status',
      legacyPairingShort: 'Legacy pairing {code}',
      pairTitle: 'Pair a new phone',
      pairHint: 'Single use, valid for 5 minutes. The paths included are listed after issuing.',
      pairChannelsBoth: 'Channels: direct listener running · relay connected',
      pairChannelsLan: 'Channels: direct listener running · relay not connected',
      pairChannelsRelay: 'Channels: direct listener not running · relay connected',
      pairChannelsNone: 'Channels: direct listener not running · relay not connected. Start one of them first.',
      pairChannelsLanNoAddress: 'Channels: direct listener running, but no LAN IPv4 address right now',
      pairChannelsLanNoAddressRelay: 'Channels: direct listener running (no LAN IPv4 address right now) · relay connected',
      pairLanAddresses: 'Dialable right now: {list}',
      pairNoLanAddress: 'The direct listener is running, but there is no LAN IPv4 address right now (you can add one under "Addresses reported to the phone")',
      pairChannelsUnknown: 'Reading channel state…',
      noAppHint: 'No app installed yet?',
      downloadApp: 'Download the latest build',
      pairLanOnly: 'Not registered with the relay: this code contains LAN direct only and must be scanned on the same Wi-Fi.',
      pairRelayReady: 'This code contains both routes: LAN direct and relay (registered).',
      pairRelayOnly: 'This code contains the relay route only (registered): it also pairs away from this Wi-Fi.',
      pairRelayDropped: 'The relay has disconnected: the cross-network route of this code is no longer valid. Issue a new code (same Wi-Fi still works).',
      relayLabel: 'Relay',
      connectorIdLabel: 'Connector ID (use it when adding this computer on the relay)',
      relayConnected: 'Connected',
      relayConnecting: 'Reconnecting',
      relayStopped: 'Stopped',
      relayPublic: 'public',
      relayPrivate: 'private',
      addressLabel: 'Relay',
      addressPlaceholder: 'wss://relay.example.com/ws/connector',
      addressBuiltin: 'Built-in',
      addressCustom: 'Custom',
      allowPublicPlain: 'Allow plaintext ws:// to a public host',
      allowPublicPlainInert: 'No effect on wss://',
      tokenLabel: 'Token',
      tokenSet: 'Set',
      tokenUnset: 'Not set',
      tokenPlaceholder: 'Leave empty to keep',
      tokenClear: 'Clear token',
      tokenOpenConsole: 'Sign up / sign in',
      tokenClearTitle: 'Clear the connector token?',
      tokenClearDescription: 'This computer will disconnect from the relay; reissue a token and paste it back to recover.',
      listenLabel: 'Direct port',
      save: 'Save',
      saving: 'Saving…',
      reconnecting: 'Reconnecting…',
      settingsUnavailable: 'This deployment has no settings service, so configuration cannot be edited here',
      failedConnection: 'Could not save: {reason}',
      failedToken: 'The token was not stored: {reason} (the rest was saved)',
      failedClearToken: 'Could not clear the token: {reason}',
      // Transport is read-only now: start/stop is decided by the connection mode;
      // the panel no longer offers runtime switches.
      channelRunning: 'running',
      channelStopped: 'stopped',
      advertiseTitle: 'Addresses reported to the phone',
      advertiseHide: 'Delete',
      advertiseShow: 'Restore',
      advertiseShowHidden: '{n} removed · show',
      advertiseHideHidden: 'hide removed',
      advertiseMore: 'More addresses ({n})',
      advertiseMoreHide: 'Hide more addresses',
      advertiseReport: 'Report',
      advertiseFoldedHint: 'Not reported by default; report one explicitly if needed.',
      advertiseExtra: 'added',
      advertiseAddPlaceholder: 'ws://<LAN-IP-of-this-PC>:8790',
      advertiseAdd: 'Add',
      failedAdvertise: 'Could not change reported addresses: {reason}',
      close: 'Close',
      pairedAt: 'Paired',
      running: 'connected',
      idle: 'not connected',
      foreground: 'foreground',
      background: 'background',
      linkLan: 'LAN',
      linkP2p: 'P2P',
      linkRelay: 'relay',
      p2pStatusOn: 'P2P: enabled (attempts allowed in Auto mode)',
      p2pStatusOff: 'P2P: off (enable in Connection settings)',
      p2pStatusAutoOnly: 'P2P: available in Auto mode only',
      disabled: 'disabled',
      neverSeen: 'no answers yet',
      deviceShort: 'code {code}',
      devicesHint: 'Match the device code with Settings → About on the phone. Updates and re-pairing keep it stable; old credentials retire after the new connection. Review unlinked legacy pairings before removal.',
      lastAnswered: 'Last answered',
      connectionNow: 'Connected now',
      justNow: 'just now',
      minutesAgo: '{n}m ago',
      hoursAgo: '{n}h ago',
      daysAgo: '{n}d ago',
      disable: 'Disable',
      enable: 'Enable',
      remove: 'Delete',
      disableSelected: 'Disable selected',
      selectedAllDisabled: 'Every selected device is already disabled. Use "disabled" below to purge records.',
      selectedCount: '{n} records selected',
      cancel: 'Cancel',
      cleanRevoked: 'Delete disabled records ({n})',
      clearAll: 'Delete all records ({n})',
      showRevoked: '{n} disabled records · show',
      hideRevoked: 'hide disabled',
      pair: 'Pair a new phone',
      pairing: 'Issuing…',
      scanHint: 'Scan it with the app',
      expiresIn: 'expires in {t}',
      expired: 'QR expired — issue a new one',
      noDevices: 'No device has paired yet.',
      loadFailed: 'Load failed',
      confirmDisableTitle: 'Disable "{name}"?',
      confirmDisableDescription: 'That phone is disconnected right now, and its next reconnect fails too; it must pair again to come back. The record is kept.',
      confirmRemoveTitle: 'Delete "{name}"?',
      confirmRemoveDescription: 'That phone will need to pair again.',
      confirmRemoveActiveTitle: 'Delete "{name}"? It is still in use.',
      confirmRemoveActiveDescription: 'It is disabled first (drops offline at once, gets a terminal state), then the record is removed. That phone must pair again.',
      confirmDisableSelectedTitle: 'Disable the {n} selected records?',
      confirmCleanRevokedTitle: 'Delete the {n} disabled records?',
      confirmCleanRevokedDescription: 'The corresponding phones must pair again.',
      confirmClearAllTitle: 'Delete all {n} records?',
      confirmClearAllDescription: '{s} online connections will be skipped. The corresponding phones must pair again.',
      failedDisable: 'Could not disable: {reason}',
      failedEnable: 'Could not enable: {reason}',
      failedRemove: 'Could not delete: {reason}',
      skippedOnline: 'Skipped {n} online connection(s) — the one in use is left alone',
    }

    /** 只引用 `--dsw-alias-*`：token 是唯一允许共享的样式依赖（practices.md:35）。
     *  Note: 视觉升级规格见 `.agents/notes/implemented/2026-12-16-ui-redesign-v3-ocean-craft.md`。 */
    const S = {
      wrap: { display: 'flex', flexDirection: 'column', gap: 14, margin: '6px 0 0', position: 'relative' },
      card: {
        border: '1px solid var(--dsw-alias-border-l2)',
        borderRadius: 14,
        background: 'var(--dsw-alias-bg-layer-2)',
        padding: '14px 16px',
      },
      bentoGrid: (narrow) => ({
        display: 'grid',
        gridTemplateColumns: narrow ? '1fr' : '1fr 1fr',
        gap: 12,
      }),
      modeGrid: (narrow) => ({
        display: 'grid',
        gridTemplateColumns: narrow ? '1fr' : 'repeat(3, 1fr)',
        gap: 8,
        marginTop: 8,
      }),
      modeCard: (selected, disabled) => ({
        display: 'flex',
        flexDirection: 'column',
        gap: 4,
        padding: '10px 12px',
        borderRadius: 12,
        cursor: disabled ? 'default' : 'pointer',
        border: selected
          ? '1.5px solid var(--dsw-alias-state-business-primary)'
          : '1px solid var(--dsw-alias-border-l2)',
        background: selected
          ? 'var(--dsw-alias-state-business-tertiary)'
          : 'var(--dsw-alias-bg-layer-1)',
        transition: 'border-color 140ms ease, background 140ms ease',
      }),
      /** 分段选择（两档，替代原生 `<select>`）。 */
      segment: {
        display: 'inline-flex', flex: 'none',
        padding: 3, gap: 2,
        background: 'var(--dsw-alias-bg-layer-1)',
        border: '1px solid var(--dsw-alias-border-l2)',
        borderRadius: 999,
      },
      row: { display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' },
      h3: { margin: '0 0 10px', fontSize: 13.5, fontWeight: 600, color: 'var(--dsw-alias-label-primary)' },
      cardHead: { display: 'flex', alignItems: 'center', gap: 8, margin: '0 0 10px' },
      hero: {
        display: 'flex', flexDirection: 'column', gap: 8,
        padding: '14px 16px', borderRadius: 14,
        background: 'var(--dsw-alias-bg-layer-2)',
        border: '1px solid var(--dsw-alias-border-l2)',
      },
      sep: { width: 1, height: 14, background: 'var(--dsw-alias-border-l2)', flex: 'none' },
      field: { display: 'flex', alignItems: 'center', gap: 10, minHeight: 30, flexWrap: 'wrap' },
      fieldK: { width: 64, flex: 'none', fontSize: 12, color: 'var(--dsw-alias-label-tertiary)' },
      rowLine: {
        display: 'flex', alignItems: 'center', gap: 10,
        padding: '9px 10px', borderRadius: 10, marginTop: 6,
        background: 'var(--dsw-alias-bg-layer-1)',
        border: '1px solid var(--dsw-alias-border-l1)',
      },
      inputFocus: {
        borderColor: 'var(--dsw-alias-state-business-primary)',
        boxShadow: '0 0 0 1.5px var(--dsw-alias-state-business-primary)',
      },
      notice: (color) => ({
        display: 'flex', alignItems: 'flex-start', gap: 8,
        padding: '10px 14px', borderRadius: 12, fontSize: 12.5, lineHeight: 1.55,
        color, border: `1px solid ${color}`, background: 'var(--dsw-alias-bg-layer-1)',
      }),
      devCard: (online) => ({
        display: 'flex', flexDirection: 'column', gap: 8,
        padding: '12px 14px', borderRadius: 12,
        background: 'var(--dsw-alias-bg-layer-1)',
        border: online
          ? '1px solid var(--dsw-alias-state-business-primary)'
          : '1px solid var(--dsw-alias-border-l2)',
      }),
      devList: { display: 'flex', flexDirection: 'column', gap: 8 },
      pill: (color) => ({
        fontSize: 11, lineHeight: 1.4, padding: '2px 8px', borderRadius: 999, fontWeight: 500,
        color, background: 'var(--dsw-alias-bg-layer-1)', border: `1px solid ${color}`,
        whiteSpace: 'nowrap',
      }),
      subhead: { margin: '10px 0 6px', fontSize: 12, fontWeight: 600, color: 'var(--dsw-alias-label-tertiary)' },
      dot: (color) => ({
        width: 8, height: 8, borderRadius: '50%', background: color, flex: 'none',
      }),
      label: { color: 'var(--dsw-alias-label-secondary)', fontSize: 12 },
      value: { color: 'var(--dsw-alias-label-primary)', fontSize: 13 },
      dim: { color: 'var(--dsw-alias-label-caption)' },
      warn: { color: 'var(--dsw-alias-state-warn-label)' },
      err: { color: 'var(--dsw-alias-state-error-primary)' },
      ok: { color: 'var(--dsw-alias-state-success-primary)' },
      input: {
        flex: 1,
        minWidth: 0,
        padding: '7px 10px',
        borderRadius: 10,
        border: '1px solid var(--dsw-alias-border-l2)',
        background: 'var(--dsw-alias-bg-layer-1)',
        color: 'inherit',
        font: 'inherit',
        fontSize: 12.5,
      },
      btn: {
        font: 'inherit', fontSize: 12.5, fontWeight: 500, cursor: 'pointer', borderRadius: 8,
        border: '1px solid var(--dsw-alias-border-l2)',
        background: 'var(--dsw-alias-interactive-bg-hover)',
        color: 'var(--dsw-alias-label-primary)',
        padding: '5px 12px', whiteSpace: 'nowrap',
      },
      btnPrimary: {
        font: 'inherit', fontSize: 12.5, fontWeight: 600, cursor: 'pointer', borderRadius: 9,
        border: '1px solid var(--dsw-alias-state-business-primary)',
        background: 'var(--dsw-alias-state-business-primary)',
        color: 'var(--dsw-alias-label-primary-foreground)',
        padding: '6px 14px', whiteSpace: 'nowrap',
      },
      btnGhost: {
        font: 'inherit', fontSize: 12, fontWeight: 500, cursor: 'pointer', borderRadius: 8,
        border: '1px solid transparent',
        background: 'transparent',
        color: 'var(--dsw-alias-label-secondary)',
        padding: '4px 10px', whiteSpace: 'nowrap',
      },
      btnDanger: {
        font: 'inherit', fontSize: 12, fontWeight: 500, cursor: 'pointer', borderRadius: 8,
        border: '1px solid var(--dsw-alias-state-error-primary)',
        background: 'transparent',
        color: 'var(--dsw-alias-state-error-primary)',
        padding: '4px 10px', whiteSpace: 'nowrap',
      },
      btnDangerSolid: {
        font: 'inherit', fontSize: 12.5, fontWeight: 600, cursor: 'pointer', borderRadius: 8,
        border: '1px solid var(--dsw-alias-state-error-primary)',
        background: 'var(--dsw-alias-state-error-primary)',
        color: 'var(--dsw-alias-label-primary-foreground)',
        padding: '5px 14px', whiteSpace: 'nowrap',
      },
      btnDisabled: { opacity: 0.48, cursor: 'default' },
      segBtn: (active) => ({
        font: 'inherit', fontSize: 12.5, fontWeight: active ? 600 : 500, cursor: 'pointer', border: 'none',
        borderRadius: 999,
        padding: '5px 14px',
        background: active ? 'var(--dsw-alias-interactive-bg-active)' : 'transparent',
        color: active ? 'var(--dsw-alias-label-primary)' : 'var(--dsw-alias-label-secondary)',
      }),
      tabBar: {
        display: 'inline-flex', flex: 'none', alignSelf: 'flex-start',
        padding: 3, gap: 2,
        background: 'var(--dsw-alias-bg-layer-2)',
        border: '1px solid var(--dsw-alias-border-l2)',
        borderRadius: 999,
      },
      bar: {
        display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap',
        margin: '0 0 10px', padding: '8px 12px', borderRadius: 10,
        background: 'var(--dsw-alias-state-business-tertiary)',
        border: '1px solid var(--dsw-alias-border-l2)',
      },
      versionBar: {
        display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap',
        padding: '9px 14px', borderRadius: 12,
        background: 'var(--dsw-alias-bg-layer-2)',
        border: '1px solid var(--dsw-alias-border-l1)',
      },
      qrPanel: (narrow) => ({
        display: 'grid',
        gridTemplateColumns: narrow ? '1fr' : 'auto 1fr',
        gap: 16,
        alignItems: 'center',
        marginTop: 12,
        padding: 14,
        borderRadius: 14,
        background: 'var(--dsw-alias-bg-layer-1)',
        border: '1px solid var(--dsw-alias-border-l2)',
      }),
      countdownTrack: {
        height: 4, borderRadius: 999, overflow: 'hidden',
        background: 'var(--dsw-alias-border-l2)', marginTop: 8,
      },
      mask: {
        position: 'fixed', inset: 0, zIndex: 1000,
        display: 'flex', alignItems: 'center', justifyContent: 'center',
        background: 'var(--dsw-alias-bg-mask-1)',
        backdropFilter: 'blur(6px)',
      },
      dialog: {
        boxSizing: 'border-box', width: 'min(420px, calc(100vw - 48px))',
        background: 'var(--dsw-alias-bg-layer-1)',
        border: '1px solid var(--dsw-alias-border-l2)',
        borderRadius: 16, padding: '18px 20px',
      },
      dialogTitle: {
        margin: '0 0 8px', fontSize: 15, fontWeight: 600,
        color: 'var(--dsw-alias-label-primary)',
      },
      dialogDesc: {
        margin: '0 0 18px', lineHeight: 1.6, fontSize: 12.5,
        color: 'var(--dsw-alias-label-secondary)',
      },
      dialogFooter: { display: 'flex', justifyContent: 'flex-end', gap: 8 },
      fixedMask: {
        position: 'fixed', inset: 0, zIndex: 1000,
        display: 'flex', alignItems: 'center', justifyContent: 'center',
        background: 'var(--dsw-alias-bg-mask-1)',
        backdropFilter: 'blur(8px)',
      },
      fixedBox: {
        boxSizing: 'border-box',
        width: 'min(640px, 92vw)',
        maxHeight: 'calc(100vh - 72px)', overflowY: 'auto',
        background: 'var(--dsw-alias-bg-layer-1)',
        border: '1px solid var(--dsw-alias-border-l2)',
        borderRadius: 18, padding: '16px 20px 20px',
      },
      dialogHead: {
        display: 'flex', alignItems: 'center', justifyContent: 'space-between',
        gap: 12, paddingBottom: 12,
        borderBottom: '1px solid var(--dsw-alias-border-l1)',
        marginBottom: 8,
      },
    }

    const fmtClock = (ms) => (ms ? new Date(ms).toLocaleString() : '—')

    /** 绝对时间（配对时刻）：要认出"哪条是最新那条"，相对时间不够。 */
    const fmtWhen = fmtClock

    /** 相对时间：操作者关心"多久没用了"，不是"哪年哪月"。 */
    function fmtAgo(ms, t) {
      if (!ms) return t('neverSeen')
      const secs = Math.max(0, Math.floor((Date.now() - ms) / 1000))
      if (secs < 60) return t('justNow')
      const mins = Math.floor(secs / 60)
      if (mins < 60) return t('minutesAgo', { n: mins })
      const hours = Math.floor(mins / 60)
      if (hours < 24) return t('hoursAgo', { n: hours })
      return t('daysAgo', { n: Math.floor(hours / 24) })
    }

    /**
     * 此刻这条链路的说法（`presence.transportKind`）。
     *
     * **不认识就回空串**：老连接器不报这一格，行上少一段比编一个"中转"好 ——
     * 后者会把"不知道"画成一个具体事实。
     */
    function linkLabel(kind, t) {
      if (kind === 'lan') return t('linkLan')
      if (kind === 'p2p') return t('linkP2p')
      if (kind === 'relay') return t('linkRelay')
      return ''
    }

    /**
     * 设备那一行"状态"格：`已连接 · P2P · 前台` / `未连接`。
     *
     * 链路那一段**缺席就不占位**（老连接器不报它）—— 空串拼进去会留下两个点。
     */
    function deviceStateLine(device, t) {
      if (!device.online) return t('idle')
      const parts = [
        t('running'),
        linkLabel(device.transportKind, t),
        device.foreground ? t('foreground') : t('background'),
      ]
      return parts.filter((part) => part !== '').join(' · ')
    }

    /** 倒计时 `m:ss`。到期返回 null（调用方据此清掉二维码）。 */
    function fmtCountdown(expiresAt, now) {
      const left = Math.max(0, Math.floor((expiresAt - now) / 1000))
      if (left === 0) return null
      const m = Math.floor(left / 60)
      const s = left % 60
      return m > 0 ? `${m}:${String(s).padStart(2, '0')}` : `0:${String(s).padStart(2, '0')}`
    }

    /** 异常 → 一句话。失败提示里要带它，不许吞成"操作失败"。 */
    const messageOf = (caught) => (caught instanceof Error ? caught.message : String(caught))

    /**
     * 「版本」卡片下面那一句。**四种结论都说实话**：
     * 还没查 / 有新版 / 已是最新 / 查不到（带原话）。
     *
     * `info === null` 只代表**还没点过「检查更新」**，不代表没有版本 —— 本机版本
     * 来自 `GET /status` 的 `version`（读 `package.json`，不联网），由卡头的 pill 显示。
     */
    const versionLine = (t, info) => {
      if (info === null) return t('versionIntro')
      if (typeof info.error === 'string' && info.error !== '') {
        return t('versionUnknown', { reason: info.error })
      }
      if (info.hasUpdate === true && typeof info.latest === 'string') {
        return t('versionNew', { v: info.latest })
      }
      return t('versionUpToDate')
    }

    /**
     * 设定一条"上报地址"的表态（`hide` / `extra` / `clear`）。
     *
     * 与服务端同一条纪律：**跑完重拉真值**，不按本地点击乐观翻转 ——
     * 校验不过（公网地址、`wss://`）时服务端会 400，而乐观翻转会让界面
     * 显示"已藏掉"而手机照样收到它。
     */
    const setAdvertise = async (url, kind, refresh) => {
      try {
        const response = await fetch(ADVERTISE, {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify({ url, kind }),
        })
        const body = await jsonOf(response)
        if (!response.ok) throw new Error(body.error || `HTTP ${response.status}`)
        await refresh()
        return true
      } catch (caught) {
        throw new Error(messageOf(caught))
      }
    }

    /**
     * 服务端真值 → 表单草稿。
     *
     * **模式是唯一的"要不要走这条腿"的开关**：`connectionMode` 直接回填，
     * 认不出的值落 `auto`（与服务端 `connectionModeOf` 同一条兜底）。
     *
     * **`listenPort === 0` 显示成空框**：0 是加模式之前"不监听"的写法，那个意图
     * 现在由模式表达。摆一个 0 在框里会让人以为端口已经填好了。
     */
    const draftOf = (view) => {
      const value = view && view.value ? view.value : {}
      const mode = value.connectionMode === 'lan' || value.connectionMode === 'relay'
        ? value.connectionMode
        : 'auto'
      const port = typeof value.listenPort === 'number' ? value.listenPort : 0
      return {
        connectionMode: mode,
        // **没配置过 ⇒ 开着**（与电脑侧 `!== false` 同一判据）：
        // 摆一个未勾选会让人以为 P2P 被关掉了，而它其实一直在试。
        enableP2p: value.enableP2p !== false,
        // **没配置过 ⇒ 预选内置那条**（"开箱即用"不是一句口号）：
        // 空串会让「中转」落在「自定义」+ 空输入框上，用户看到的是"地址没显示"，
        // 还得自己去点一下「内置中转」。配置里已经有别的值（自部署）时原样回填。
        relayUrl: value.relayUrl || BUILTIN_RELAY_URL,
        allowInsecurePublic: Boolean(value.allowInsecurePublic),
        listenPort: port === 0 ? '' : String(port),
        tokenInput: '',
      }
    }

    /**
     * 三档连接模式（顺序即界面顺序，与 `src/config.ts` 的 `ConnectionMode` 一一对应）。
     *
     * **文案与判据必须同源**：`auto` / `lan` / `relay` 的语义只由电脑侧
     * `connectionModeOf` 与 `dialRelay/listenDirect` 决定，界面这里只负责把
     * 那三条说成一句人话（每条都写"另一条腿会怎样"）。
     */
    const MODE_CHOICES = ['auto', 'lan', 'relay']

    /**
     * 一档模式的名字 + 一句说明。
     *
     * **每个键都在这里以字面量出现**（`t('modeLan')` 这种），不是拼出来的 ——
     * `tests/client-i18n.test.ts` 按 `t('…')` 字面量找调用点，拼字符串的键会被判成
     * "零调用点的废弃键"，而那条门禁拦的正是"文案还在、入口没了"。
     */
    const modeText = (t, mode) => {
      if (mode === 'lan') return { label: t('modeLan'), note: t('modeLanNote') }
      if (mode === 'relay') return { label: t('modeRelay'), note: t('modeRelayNote') }
      return { label: t('modeAuto'), note: t('modeAutoNote') }
    }

    /** 总览条上的模式名。**读电脑侧真值**（`/connection` 的 `value.connectionMode`）。 */
    const modeLabelOf = (t, view) => {
      const mode = view && view.value ? view.value.connectionMode : undefined
      return modeText(t, mode === 'lan' || mode === 'relay' ? mode : 'auto').label
    }

    /**
     * 「连接」卡：这台电脑怎么连中转。
     *
     * 四行 + 一个保存键，**只显示白名单那四格**（地址 / 公网明文 / 令牌 / 直连端口）。
     * 电脑侧的 `describe` 会把该条目 11 个 volatile 字段全给出来，全摆上来只是把
     * "改配置"的爆炸半径变大 —— 理由与判据见 `src/admin/connection-card.ts` 文件头。
     *
     * 纯渲染、无 hook：状态在 `AdminPanel` 里（它同时要驱动通道开关与刷新）。
     */
    function ConnectionCard(props) {
      const t = props.t
      const view = props.view
      const draft = props.draft
      const busy = props.busy
      const error = props.error
      const relayChannel = props.relayChannel

      if (view === null) {
        return h('div', { key: 'conn', style: S.card },
          h('h3', { style: S.h3 }, t('connectTitle')),
          h('p', { style: S.dim }, '…'),
        )
      }
      if (view.capable !== true) {
        return h('div', { key: 'conn', style: S.card },
          h('h3', { style: S.h3 }, t('connectTitle')),
          h('p', { key: 'na', style: { ...S.label, ...S.warn, margin: 0, lineHeight: 1.6 } }, t('settingsUnavailable')),
        )
      }

      const status = view.relay.connected
        ? t('relayConnected')
        : view.relay.running ? t('relayConnecting') : t('relayStopped')
      const dotColor = view.relay.connected
        ? 'var(--dsw-alias-state-success-primary)'
        : view.relay.running ? 'var(--dsw-alias-state-warn-label)' : 'var(--dsw-alias-state-idle-primary)'
      const scope = view.relay.public ? t('relayPublic') : t('relayPrivate')
      const plaintext = draft.relayUrl.startsWith('ws:')
      // 「选中转」那两档：等于内置值 = 内置那一档，其余一律算自定义
      // （空串也算自定义：还没填过，得给他输入框）。
      const usingBuiltinRelay = draft.relayUrl === BUILTIN_RELAY_URL
      const consoleUrl = relayConsoleUrlOf(draft.relayUrl)
      const editable = busy !== ''
      const errorOf = (slot) => (error !== null && error.slot === slot ? error.message : null)
      // 焦点环：`adminPanel` 持有"哪一格有焦点"，这里只按名字套样式
      // （不用 `:focus` 伪类 —— 手写 bundle 没有样式表，inline style 碰不到伪类）。
      const ring = (slot) => (props.focused === slot ? S.inputFocus : null)

      return h('div', { key: 'conn', style: S.card },
        // 卡头：标题 + 保存。保存**留在改它的那一行旁边**，不再沉到卡底
        // （用户改完地址要往上/往下找按钮，是最常见的"改了半天没生效"）。
        h('div', { key: 'hd', style: S.cardHead },
          h('span', { style: { fontSize: 13, fontWeight: 600 } }, t('connectTitle')),
          h('span', { style: { flex: 1 } }),
          h('button', {
            type: 'button',
            style: editable ? { ...S.btn, ...S.btnDisabled } : S.btn,
            disabled: editable,
            onClick: props.onSave,
          }, busy === 'connection' ? t('saving') : t('save')),
          busy === 'connection' ? h('span', { style: S.label }, t('reconnecting')) : null,
        ),

        // 冲突/整卡失败放**卡片顶部**：它不属于任何一格，放到某一格下面会让人以为只影响那一格。
        errorOf('card') === null
          ? null
          : h('p', { role: 'alert', style: { ...S.label, ...S.err, margin: '0 0 8px', lineHeight: 1.6 } }, errorOf('card')),

        // **本机标识**：新装是随机 `pc-…`，中转「添加我的电脑」的 id 必须与它一致；
        // 不显示的话，用户没有别的地方能拿到这个值（旧装可能是 `local`）。
        props.connectorId
          ? h('div', { key: 'cid', style: { ...S.row, margin: '0 0 8px' } },
              h('span', { style: S.label }, t('connectorIdLabel')),
              h('span', { style: { ...S.value, wordBreak: 'break-all' } }, props.connectorId))
          : null,

        // ⓪ **向导式三选一连接模式卡片**（自动 / 仅局域网 / 仅中转）。
        h('div', { key: 'mode', style: { margin: '0 0 12px' } },
          h('div', { style: S.row },
            h('span', { style: { ...S.subhead, margin: 0 } }, t('modeTitle')),
          ),
          h('div', { role: 'radiogroup', 'aria-label': t('modeTitle'), style: S.modeGrid(props.narrow) },
            ...MODE_CHOICES.map((choice) => {
              const text = modeText(t, choice)
              const selected = draft.connectionMode === choice
              return h('label', {
                key: choice,
                style: S.modeCard(selected, editable),
              },
                h('span', { style: { display: 'flex', alignItems: 'center', gap: 6 } },
                  h('input', {
                    type: 'radio',
                    name: 'dsh-mobile-connection-mode',
                    value: choice,
                    checked: selected,
                    disabled: editable,
                    onChange: () => props.onDraft({ connectionMode: choice }),
                  }),
                  h('span', { style: { ...S.value, fontWeight: 600, fontSize: 12.5 } }, text.label),
                ),
                h('span', { style: { ...S.label, fontSize: 11.5, lineHeight: 1.45 } }, text.note),
              )
            }),
          ),
          // **跨网 P2P**：只在「自动」下生效。
          h('label', {
            key: 'p2p',
            style: {
              ...S.rowLine,
              marginTop: 10,
              cursor: editable ? 'default' : 'pointer',
              alignItems: 'flex-start',
              opacity: draft.connectionMode === 'auto' ? 1 : 0.55,
            },
          },
            h('input', {
              type: 'checkbox',
              checked: draft.enableP2p,
              disabled: editable,
              onChange: (event) => props.onDraft({ enableP2p: Boolean(event.target.checked) }),
            }),
            h('span', { style: { display: 'flex', flexDirection: 'column', gap: 2 } },
              h('span', { style: { ...S.value, fontWeight: 500 } }, t('p2pToggle')),
              h('span', { style: { ...S.label, fontSize: 11.5 } }, t('p2pToggleNote')),
            ),
          ),
          errorOf('connectionMode') === null
            ? null
            : h('p', { role: 'alert', style: { ...S.label, ...S.err, margin: '4px 0 0' } }, errorOf('connectionMode')),
        ),

        // ① 中转状态 —— 最高频的一问
        h('div', { style: S.row },
          h('span', { style: S.label }, t('relayLabel')),
          h('span', { style: S.dot(dotColor) }),
          h('span', { style: S.value }, status),
          h('span', { style: S.label }, `· ${scope}`),
        ),
        // 没跑起来时把原因接在下面（缺令牌 / 地址坏 / 端口占）：原因来自通道真值，
        // 不在这里另拼一套说法。
        view.relay.running || !relayChannel
          ? null
          : h('p', { style: { ...S.label, margin: '4px 0 0', lineHeight: 1.6 } }, relayChannel.detail),

        // ② 中转地址：**先选，再（需要时）填**。
        // 内置那条是这个项目自己的中转；「自定义」才出输入框。换回来只要选一下，
        // 不必记得那个域名。
        h('div', { style: { ...S.row, marginTop: 10 } },
          h('span', { style: S.fieldK }, t('addressLabel')),
          // **分段，不用原生 `<select>`**：下拉的弹层是浏览器画的，没法吃 DSH 的
          // token（深色主题下第二项直接看不清），而且多一次点击。
          h('div', { style: S.segment, role: 'group', 'aria-label': t('addressLabel') },
            h('button', {
              type: 'button',
              disabled: editable,
              'aria-pressed': usingBuiltinRelay,
              style: S.segBtn(usingBuiltinRelay),
              onClick: () => props.onDraft({ relayUrl: BUILTIN_RELAY_URL }),
            }, t('addressBuiltin')),
            h('button', {
              type: 'button',
              disabled: editable,
              'aria-pressed': !usingBuiltinRelay,
              style: S.segBtn(!usingBuiltinRelay),
              // 从内置切到自定义时清空：输入框里摆着内置那条，会让人以为改过了。
              onClick: () => props.onDraft({ relayUrl: usingBuiltinRelay ? '' : draft.relayUrl }),
            }, t('addressCustom')),
          ),
          usingBuiltinRelay
            ? h('span', { style: { ...S.value, fontSize: 12, ...S.dim } }, BUILTIN_RELAY_URL)
            : h('input', {
                type: 'text',
                value: draft.relayUrl,
                placeholder: t('addressPlaceholder'),
                disabled: editable,
                onChange: (event) => props.onDraft({ relayUrl: event.target.value }),
                onFocus: () => props.onFocusField('relay'),
                onBlur: () => props.onBlurField(),
                style: { ...S.input, ...ring('relay') },
              }),
        ),
        errorOf('address') === null
          ? null
          : h('p', { role: 'alert', style: { ...S.label, ...S.err, margin: '4px 0 0' } }, errorOf('address')),

        // ③ 公网明文那一档（与手机侧 `net.allow_plaintext_public` 同一判据的电脑侧开关）
        h('label', { style: { ...S.row, marginTop: 6, cursor: plaintext ? 'pointer' : 'default' } },
          h('input', {
            type: 'checkbox',
            checked: draft.allowInsecurePublic,
            disabled: editable || !plaintext,
            onChange: (event) => props.onDraft({ allowInsecurePublic: event.target.checked }),
          }),
          h('span', { style: { ...S.label, flex: 1 } }, t('allowPublicPlain')),
        ),
        plaintext
          ? null
          : h('p', { style: { ...S.label, ...S.dim, margin: '2px 0 0 24px' } }, t('allowPublicPlainInert')),

        // ④ 令牌：**只写不读**。留空=不改；清除是单独的破坏性动作。
        h('div', { style: { ...S.row, marginTop: 10 } },
          h('span', { style: S.fieldK }, t('tokenLabel')),
          h('span', {
            style: S.pill(view.token.configured
              ? 'var(--dsw-alias-state-success-primary)'
              : 'var(--dsw-alias-label-tertiary)'),
          }, view.token.configured ? t('tokenSet') : t('tokenUnset')),
          h('span', { style: { flex: 1 } }),
          consoleUrl === null
            ? null
            : h('a', {
                href: consoleUrl,
                target: '_blank',
                rel: 'noopener noreferrer',
                style: {
                  ...S.btn,
                  textDecoration: 'none',
                  display: 'inline-flex',
                  alignItems: 'center',
                  marginRight: 6,
                },
              }, t('tokenOpenConsole')),
          view.token.configured
            ? h('button', {
                type: 'button',
                style: editable ? { ...S.btnDanger, ...S.btnDisabled } : { ...S.btnDanger, padding: '3px 10px' },
                disabled: editable,
                onClick: props.onClearToken,
              }, t('tokenClear'))
            : null,
        ),
        h('div', { style: { ...S.row, marginTop: 6 } },
          // `type=password` + 空值：浏览器/读屏不会把令牌念出来；`autocomplete` 关掉，
          // 免得密码管理器把这里的"连接器令牌"当成某个网站的登录口令。
          h('input', {
            type: 'password',
            value: draft.tokenInput,
            placeholder: t('tokenPlaceholder'),
            autoComplete: 'new-password',
            disabled: editable,
            onChange: (event) => props.onDraft({ tokenInput: event.target.value }),
            onFocus: () => props.onFocusField('token'),
            onBlur: () => props.onBlurField(),
            style: { ...S.input, ...ring('token') },
          }),
        ),
        errorOf('token') === null
          ? null
          : h('p', { role: 'alert', style: { ...S.label, ...S.err, margin: '4px 0 0' } }, errorOf('token')),

        // ⑤ 直连端口。**没有「停用直连」勾选框了**：那个意图现在由上面那组模式表达，
        // 两处并存正是"改了配置看不见效果"的来源。模式是「仅中转」时这一格不生效，
        // 因而禁用（而不是留个能填却没人读的框）。
        h('div', { style: { ...S.row, marginTop: 10 } },
          h('span', { style: S.fieldK }, t('listenLabel')),
          h('input', {
            type: 'number',
            min: 1,
            max: 65535,
            value: draft.listenPort,
            disabled: editable || draft.connectionMode === 'relay',
            onChange: (event) => props.onDraft({ listenPort: event.target.value }),
            onFocus: () => props.onFocusField('port'),
            onBlur: () => props.onBlurField(),
            style: { ...S.input, maxWidth: 120, flex: 'none', ...ring('port') },
          }),
        ),
        errorOf('port') === null
          ? null
          : h('p', { role: 'alert', style: { ...S.label, ...S.err, margin: '4px 0 0' } }, errorOf('port')),

      )
    }

    /** 管理面板本体（状态 + 启停 + 设备 + 配对）。**只有一个视图** ——
     *  2026-10-17 从插件页卡迁到侧边栏弹框后，'summary' 卡片行那个视图
     *  随入口一起没了，留着就是死代码。 */
    function AdminPanel(props) {
      const t = props.t
      const [status, setStatus] = useState(null)
      const [channels, setChannels] = useState([])
      /**
       * 一级面板的两个标签页：`overview`（默认，看状态 + 扫码 + 设备）与
       * `settings`（改连接配置）。
       *
       * 为什么要分页：以前五张卡竖着堆，操作者一打开先看到的是一堆
       * "改配置"的字段，而他要的多半只是"连一下手机"或"看一眼几台在线"。
       * 分页让两个目的各自一屏，且**不需要滚动就能看到主按钮**。
       */
      const [tab, setTab] = useState('overview')
      /** 高级网络项（端口以外的通道细节 / 上报地址）默认折叠。 */
      const [showAdvanced, setShowAdvanced] = useState(false)
      const [advertise, setAdvertiseView] = useState(null)
      const [advertiseInput, setAdvertiseInput] = useState('')
      // 被"删除"（= 不上报）的地址默认收起：网卡还在，但它们不该占着列表。
      const [showHiddenAddresses, setShowHiddenAddresses] = useState(false)
      // 默认不上报的地址（IPv6 / 组网 / TUN 段）默认收起：默认集合是全部局域网 IPv4，
      // 折叠区只放"不在局域网段里"的那些 —— 列表不该一上来就摆一堆没用的。
      const [showFoldedAddresses, setShowFoldedAddresses] = useState(false)
      /** 哪一格输入框有焦点（手写 bundle 没有样式表，焦点环只能靠 state 套）。 */
      const [focusedField, setFocusedField] = useState('')
      /** 窄窗：侧边栏弹框在窄屏/手机浏览器上会把设备表压扁，这里收起两列。 */
      const [narrow, setNarrow] = useState(false)
      // ---- 「连接」卡 ----
      /** 电脑侧的真值（`GET /connection`）。`null` = 还没读回来。 */
      const [connection, setConnection] = useState(null)
      /** 表单草稿。**与服务端真值分开**：没保存前界面显示用户改的，保存失败时能被服务端值覆盖回去。 */
      const [draft, setDraft] = useState(null)
      /** 卡内的字段级错误：`{ field, message }`（地址/端口/令牌各报各的）。 */
      const [connectionError, setConnectionError] = useState(null)
      const [error, setError] = useState('')
      const [qr, setQr] = useState(null)
      // 「检查更新」：一次只查一次，结论留在卡片上（不弹框）。
      const [updateInfo, setUpdateInfo] = useState(null)
      const [updateBusy, setUpdateBusy] = useState(false)
      const [busy, setBusy] = useState('')
      const [now, setNow] = useState(() => Date.now())
      // **已停用默认收起**：真机联调会攒下几十行停用记录，全展开等于列表永远在长。
      // 用户要看的时候有一行"已停用 N 台 · 展开"。
      const [showRevoked, setShowRevoked] = useState(false)
      // 多选的勾选集。**临时状态**：删完即清，不做"编辑模式"（见文件头）。
      const [selected, setSelected] = useState(() => new Set())
      // 待确认的破坏性动作：{ title, description, confirmLabel, run }。
      // 形状照 DSH `manager-store.ts:286-288,666-671` 的 `pendingConfirm`
      // —— 先存动作再渲染对话框，确认时才真跑。
      const [pending, setPending] = useState(null)
      /** 对话框挂住时记录的"打开前焦点"，关闭后还回去。 */
      const restoreFocus = useRef(null)

      const statusRequest = useRef(0)
      const refreshStatus = useCallback(async () => {
        const request = ++statusRequest.current
        const response = await fetch(STATUS)
        if (!response.ok) throw new Error(`${t('loadFailed')}：HTTP ${response.status}`)
        const body = await response.json()
        // 先发的旧快照迟到，不能把删除后确认过的新清单覆回去。
        if (request === statusRequest.current) {
          setStatus(body)
          setError('')
        }
      }, [t])

      const refresh = useCallback(async () => {
        try {
          // Note: 读面各自提交，设备动作只等 status；见 .agents/notes/implemented/2026-11-24-device-admin-local-commit-and-roster-sync.md。
          await Promise.all([
            refreshStatus(),
            (async () => {
              const response = await fetch(TRANSPORT)
              if (!response.ok) throw new Error(`${t('loadFailed')}：HTTP ${response.status}`)
              const body = await response.json()
              setChannels(Array.isArray(body.channels) ? body.channels : [])
            })(),
            (async () => {
              const response = await fetch(ADVERTISE)
              const body = response.ok ? await response.json() : {}
              setAdvertiseView({
                advertised: Array.isArray(body.advertised) ? body.advertised : [],
                hidden: Array.isArray(body.hidden) ? body.hidden : [],
                folded: Array.isArray(body.folded) ? body.folded : [],
                candidates: Array.isArray(body.candidates) ? body.candidates : [],
              })
            })(),
            (async () => {
              const response = await fetch(CONNECTION)
              if (!response.ok) return
              const body = await response.json()
              setConnection(body)
              // 显示面不能冲掉正在编辑的草稿；冲突由保存回执处理。
              setDraft((current) => (current === null ? draftOf(body) : current))
            })(),
          ])
        } catch (caught) {
          setError(messageOf(caught))
        }
      }, [refreshStatus, t])

      // 首渲染就把状态与通道列表拉回来（面板的唯一数据源）。
      useEffect(() => { refresh() }, [refresh])

      // 窄窗判定：`matchMedia` 不存在（测试桩/非浏览器环境）就当宽窗，
      // 不猜一个宽度 —— 那会让测试里的形状随机器变化。
      useEffect(() => {
        if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') return
        const query = window.matchMedia('(max-width: 720px)')
        setNarrow(query.matches === true)
        const onChange = (event) => setNarrow(event.matches === true)
        query.addEventListener('change', onChange)
        return () => query.removeEventListener('change', onChange)
      }, [])

      // 有二维码时才需要每秒走字（倒计时）；没有就一个定时器都不挂。
      useEffect(() => {
        if (qr === null) return
        const timer = setInterval(() => setNow(Date.now()), 1000)
        return () => clearInterval(timer)
      }, [qr])

      // 到期自动清掉：留着一张扫不上的图比没有图更糟。
      useEffect(() => {
        if (qr !== null && qr.expiresAt <= now) setQr(null)
      }, [qr, now])

      // 这张码**含哪几条路**只看能力（2026-11-17）：没有"这张码给谁用"这一档。
      // 直连看监听在不在跑，中转看控制面 `connected` —— 与出码处同一条判据。
      const relayUp = connection !== null && connection.relay !== undefined && connection.relay.connected === true
      const directRunning = connection !== null && connection.direct !== undefined && connection.direct.running === true
      // **此刻可拨的地址**（服务端现取）：码里写的就是它。直连那条腿"在跑"不等于
      // "有地址"（监听在跑但只剩组网 / IPv6 时出码会拒）—— 面板按同一件事说话。
      const lanUrls = connection !== null && connection.direct !== undefined && Array.isArray(connection.direct.lanUrls)
        ? connection.direct.lanUrls
        : []
      const directUp = directRunning && lanUrls.length > 0
      // 两条都没有：按钮禁用，并把通道状态写在旁边 —— 不让人先点、再读一句
      // 与事实相反的报错（"直连没开"而其实开着，是从前最像 bug 的一处）。
      //
      // `connection === null`（还没读回来 / `/connection` 读失败）时**不扣按钮**：
      // 那一步只是显示面，不能因为显示面缺失就宣称"都没开"—— 出码时服务端按真值回答。
      const capacityKnown = connection !== null
      const anyRoute = directUp || relayUp
      const routeLine = !capacityKnown
        ? t('pairChannelsUnknown')
        : directUp && relayUp
          ? t('pairChannelsBoth')
          : directUp
            ? t('pairChannelsLan')
            : relayUp
              ? (directRunning ? t('pairChannelsLanNoAddressRelay') : t('pairChannelsRelay'))
              : (directRunning ? t('pairChannelsLanNoAddress') : t('pairChannelsNone'))
      // 地址那一行：有就列出来（可核对），在跑但没地址就直说 —— 两种都比"连接不上"好查。
      const lanLine = !capacityKnown
        ? ''
        : lanUrls.length > 0
          ? t('pairLanAddresses', { list: lanUrls.join(' / ') })
          : directRunning
            ? t('pairNoLanAddress')
            : ''
      // P2P 不是可拨的通道/地址：它在连上中转之后由手机发起协商（规范
      // `p2p-direct.md` §7；配置行的独立判据见 `docs/adr/0420-dialog-lives-in-shell-overlay.md`）。概览卡只回答"这台电脑现在有没有开 P2P"，
      // 判据与电脑侧 `p2pAvailable` 同一条：`auto` 且没被关掉。
      const p2pMode = connection !== null && connection.value !== undefined ? connection.value.connectionMode : undefined
      const p2pText = connection === null || connection.value === undefined
        ? ''
        : connection.value.enableP2p === false
          ? t('p2pStatusOff')
          : p2pMode === 'lan' || p2pMode === 'relay'
            ? t('p2pStatusAutoOnly')
            : t('p2pStatusOn')

      const pair = async () => {
        setBusy('pair')
        setQr(null)
        setError('')
        try {
          const response = await fetch(PAIR, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            // **空对象而不是空 body**：内容类型已经声明 JSON，而空 body 会让
            // 上游的 body 解析先报 400（出码整条链路在真机上挂掉，单测看不出来）。
            // 服务端不读它；留着是为了对任何声明过的解析器都成立。
            body: JSON.stringify({}),
          })
          const body = await jsonOf(response)
          if (!response.ok) throw new Error(body.error || `HTTP ${response.status}`)
          if (typeof body.svg !== 'string') throw new Error('电脑侧没有返回二维码')
          // SVG 是 UTF-8 文本，用 encodeURIComponent 转 data URI —— btoa 只吃 Latin1。
          setQr({
            src: `data:image/svg+xml,${encodeURIComponent(body.svg)}`,
            expiresAt: body.expiresAt,
            lanOnly: body.lanOnly === true,
            lanAvailable: body.lanAvailable === true,
          })
          setNow(Date.now())
        } catch (caught) {
          setError(messageOf(caught))
        } finally {
          setBusy('')
        }
      }

      /**
       * 停用 / 启用。**一对布尔端点**（`POST /devices/enabled`，照 DSH
       * `setBundleEnabled(name, enabled)`），不是两个动作。
       *
       * **启用不弹确认**（照 DSH `manager-store.ts:650-661`：`setEnabled` 直接跑，
       * 只有 `uninstall` 走 `pendingConfirm`）—— 启用是可逆的、不破坏任何东西，
       * 给它加一道确认只会训练用户见框就点。停用要弹：它会让那台手机失联。
       */
      /**
       * 失败文案。**收成一张表**而不是把键名当参数传：`client-i18n.test.ts` 要求
       * 每个键都出现在一处 `t('…')` 字面量调用里（变量键会被判成"零调用点的废弃键"）。
       */
      const FAIL_TEXT = {
        disable: (reason) => t('failedDisable', { reason }),
        enable: (reason) => t('failedEnable', { reason }),
      }

      /** 单个端点的原始调用（不碰 busy / error）：批量停用要复用它，别复制一遍请求。 */
      const callEnabled = async (devId, enabled) => {
        const response = await fetch(ENABLED, {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify({ devId, enabled }),
        })
        const body = await jsonOf(response)
        if (!response.ok) throw new Error(body.error || `HTTP ${response.status}`)
      }

      const setEnabled = async (device, enabled, failText = enabled ? FAIL_TEXT.enable : FAIL_TEXT.disable) => {
        setBusy(device.id)
        try {
          await callEnabled(device.id, enabled)
          await refreshStatus()
        } catch (caught) {
          setError(failText(messageOf(caught)))
        } finally {
          setBusy('')
        }
      }

      /** 停用要确认：那台手机**现在**就会断开，下次重连也会失败。 */
      const disableOne = (device) => askConfirm({
        title: t('confirmDisableTitle', { name: device.name }),
        description: t('confirmDisableDescription'),
        confirmLabel: t('disable'),
        run: async () => { await setEnabled(device, false) },
      })

      /** 真删除的统一出口：打 `REMOVE`，把跳过的在线台数报出来，成功后清勾选。 */
      const postRemove = async (payload, busyKey) => {
        setBusy(busyKey)
        try {
          const response = await fetch(REMOVE, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify(payload),
          })
          const body = await jsonOf(response)
          if (!response.ok) throw new Error(body.error || `HTTP ${response.status}`)
          await refreshStatus()
          if (body.skippedOnline > 0) {
            // 跳过了在线的必须说出来：用户按了"删除所选"却发现自己那台还在，
            // 会以为按钮坏了。
            setError(t('skippedOnline', { n: body.skippedOnline }))
          }
          // 勾选是临时状态：删完即清，不留"选了台已经不在的设备"。
          setSelected(new Set())
        } catch (caught) {
          setError(t('failedRemove', { reason: messageOf(caught) }))
        } finally {
          setBusy('')
        }
      }

      /** 打开确认对话框。`spec.run` 在用户点确认键时才跑。 */
      const askConfirm = (spec) => {
        restoreFocus.current = document.activeElement
        setPending(spec)
      }

      const closeConfirm = () => {
        setPending(null)
        const back = restoreFocus.current
        restoreFocus.current = null
        // 焦点还回去：对话框是被键盘/读屏用户打开的，关掉就该回到原处。
        if (back !== null && typeof back.focus === 'function') back.focus()
      }

      /**
       * 查一次更新。**失败也要把原话显示出来** —— 查不到不等于"已是最新"。
       *
       * 结论留在卡片上（不弹框）：这是"看一眼"的事，弹框会挡住下面正在做的事。
       */
      const checkUpdate = async () => {
        setUpdateBusy(true)
        try {
          const response = await fetch(UPDATE)
          const body = await jsonOf(response)
          if (!response.ok) throw new Error(body.error || `HTTP ${response.status}`)
          setUpdateInfo(body)
        } catch (caught) {
          // **本机版本不因查询失败而丢**：它来自 status，不是这次网络请求的产物。
          const localVersion = updateInfo !== null
            ? updateInfo.current
            : (status !== null && typeof status.version === 'string' ? status.version : '—')
          setUpdateInfo({
            current: localVersion,
            latest: null,
            hasUpdate: false,
            url: null,
            error: messageOf(caught),
          })
        } finally {
          setUpdateBusy(false)
        }
      }

      /** 藏掉 / 恢复上报 / 追加一条地址。失败带原因（不静默）。 */
      const runAdvertise = async (url, kind) => {
        setBusy(`advertise:${url}`)
        try {
          await setAdvertise(url, kind, refresh)
          if (kind === 'extra') setAdvertiseInput('')
        } catch (caught) {
          setError(t('failedAdvertise', { reason: messageOf(caught) }))
        } finally {
          setBusy('')
        }
      }

      /**
       * 打一次 `/connection` 的 POST。
       *
       * **回执里的真值先回填、再判成败**：409（配置在别处改过）与 400 都带着
       * 保存之后的真值，界面据此回到"电脑侧的事实"，而不是停在用户那一版草稿上。
       *
       * @returns 200 时为 true；失败时错误已经落到 `connectionError`（字段级）。
       */
      const sendConnection = async (payload) => {
        setBusy('connection')
        setConnectionError(null)
        try {
          const response = await fetch(CONNECTION, {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify(payload),
          })
          const body = await jsonOf(response)
          if (body !== null && typeof body === 'object' && body.view) {
            setConnection(body.view)
            setDraft(draftOf(body.view))
          }
          if (!response.ok) {
            const field = body !== null && typeof body === 'object' && typeof body.field === 'string'
              ? body.field
              : 'body'
            const slot = field === 'relayUrl' ? 'address'
              : field === 'listenPort' ? 'port'
                : field === 'connectionMode' ? 'mode'
                  : field === 'token' ? 'token'
                    : 'card'
            const reason = body !== null && typeof body === 'object' && typeof body.error === 'string'
              ? body.error
              : `HTTP ${response.status}`
            // 令牌那一格的失败**不许**说成"保存失败"：配置那一半确实已经生效了
            // （电脑侧回执里带 `configApplied`），两件事分开报。
            const message = slot !== 'token'
              ? (slot === 'address' || slot === 'port' || slot === 'mode' ? reason : t('failedConnection', { reason }))
              : t(body.configApplied === true ? 'failedToken' : 'failedClearToken', { reason })
            setConnectionError({ slot, message })
            return false
          }
          if (typeof body.relayError === 'string' && body.relayError !== '') setError(body.relayError)
          return true
        } catch (caught) {
          setConnectionError({ slot: 'card', message: t('failedConnection', { reason: messageOf(caught) }) })
          return false
        } finally {
          setBusy('')
        }
      }

      /**
       * 保存「连接」卡。
       *
       * **只发真的变了的键**（模式 / 地址 / 开关 / 端口 / 令牌各一格）。
       *
       * 端口那一格：**模式不是「仅中转」时必须有值**，空着在本层就拦住 ——
       * 发个 0 上去会把"我想开直连"静默变成"继续不监听"（0 是旧配置的写法，
       * 服务端也会拒，但那要等一次往返才看见）。
       */
      const saveConnection = async () => {
        if (connection === null || draft === null) return
        const payload = { revision: connection.revision }
        const before = connection.value || {}
        const modeBefore = before.connectionMode === 'lan' || before.connectionMode === 'relay'
          ? before.connectionMode
          : 'auto'
        if (draft.connectionMode !== modeBefore) payload.connectionMode = draft.connectionMode
        // P2P：只在**真的变了**时发；电脑侧把"没写这一格"读成开着（`!== false`）。
        const p2pBefore = before.enableP2p !== false
        if (draft.enableP2p !== p2pBefore) payload.enableP2p = draft.enableP2p
        if (draft.relayUrl !== (before.relayUrl || '')) payload.relayUrl = draft.relayUrl
        if (draft.allowInsecurePublic !== Boolean(before.allowInsecurePublic)) {
          payload.allowInsecurePublic = draft.allowInsecurePublic
        }
        const rawPort = String(draft.listenPort).trim()
        if (draft.connectionMode !== 'relay' && !/^\d+$/.test(rawPort)) {
          setConnectionError({ slot: 'port', message: t('portRequired') })
          return
        }
        // 空串只在「仅中转」下出现（那时端口不生效），此时不发这一格。
        const port = rawPort === '' ? undefined : Number(rawPort)
        if (port !== undefined && port !== before.listenPort) payload.listenPort = port
        if (draft.tokenInput.trim() !== '') payload.token = { op: 'set', value: draft.tokenInput }

        // 后端回执已包含本次重建后的真值；保存不另等中转握手。
        await sendConnection(payload)
      }

      /** 清除令牌：破坏性，走页面内确认框（后果句在 locale 里）。 */
      const askClearToken = () => {
        if (connection === null) return
        askConfirm({
          title: t('tokenClearTitle'),
          description: t('tokenClearDescription'),
          confirmLabel: t('tokenClear'),
          run: async () => {
            await sendConnection({ revision: connection.revision, token: { op: 'clear' } })
            await refresh()
          },
        })
      }

      const setDraftField = (patch) => setDraft((current) => ({ ...(current || {}), ...patch }))

      // ---- 派生值：全部只由 `status` 算出来，放在动作前面，免得闭包向前引用 ----
      const rosterSync = status && status.rosterSync ? status.rosterSync : null
      const rosterMessages = {
        pending: t('rosterPending'), synced: t('rosterSynced'), deferred: t('rosterDeferred'),
      }
      const rosterMessage = rosterSync === null ? '' : rosterSync.status === 'error'
        ? t('rosterError', { reason: rosterSync.error || t('rosterUnknown') })
        : (rosterMessages[rosterSync.status] || t('rosterUnknown'))
      const devices = status && status.devices ? status.devices : []
      const live = devices.filter((d) => !d.revoked)
      const revoked = devices.filter((d) => d.revoked)
      const deviceById = new Map(devices.map((d) => [d.id, d]))
      const onlineCount = live.filter((d) => d.online).length
      const pairedCount = live.length
      /**
       * 卡头那个版本号：**本机版本优先来自 status**（不联网），查过更新之后用
       * 查询应答里的 `current`（同一份 `package.json`，只是多走了一趟 IPC）。
       * 两个都是空才显示 `—` —— 那才是真的读不到。
       *
       * Note: 为什么本机版本不走 `/update` —— 见
       * `.agents/notes/implemented/2026-11-06-panel-detail-feedback.md`
       */
      const currentVersion = updateInfo !== null
        && typeof updateInfo.current === 'string' && updateInfo.current !== ''
        ? updateInfo.current
        : (status !== null && typeof status.version === 'string' && status.version !== '' ? status.version : '—')

      /** 删除**已停用**的一台（清理）。 */
      const removeOne = (device) => askConfirm({
        title: t('confirmRemoveTitle', { name: device.name }),
        description: t('confirmRemoveDescription'),
        confirmLabel: t('remove'),
        run: async () => { await postRemove({ devIds: [device.id] }, device.id) },
      })

      /**
       * 删除**还在用**的一台 —— **先停用、再删除**，一次点击两步。
       *
       * 为什么不直接删：手机唯一能"知道自己被移除"的通道是换票时的 401 带原因，
       * 而那只在**行还在名册里**时成立（`device-admin.ts` 不变量 2）。先停用一步
       * 让它立刻下线并拿到终态，再抹记录，两条都成立。
       *
       * 为什么界面上要给出这一步：用户原话「连接的都不能删除？那我想删除咋办？」
       * —— 他要的是"我的设备我能删"，而不是"先停用再找地方删"。
       */
      const removeActive = (device) => askConfirm({
        title: t('confirmRemoveActiveTitle', { name: device.name }),
        description: t('confirmRemoveActiveDescription'),
        confirmLabel: t('remove'),
        run: async () => {
          setBusy(device.id)
          try {
            await callEnabled(device.id, false)
            const response = await fetch(REMOVE, {
              method: 'POST',
              headers: { 'content-type': 'application/json' },
              body: JSON.stringify({ devIds: [device.id] }),
            })
            const body = await jsonOf(response)
            if (!response.ok) throw new Error(body.error || `HTTP ${response.status}`)
            await refresh()
            setSelected(new Set())
          } catch (caught) {
            setError(t('failedRemove', { reason: messageOf(caught) }))
          } finally {
            setBusy('')
          }
        },
      })

      /**
       * 停用勾选的几台。**多选的动作是停用，不是删除**。
       *
       * 删除只允许作用在已停用的行上：手机唯一能"知道被移除"的通道是换票 401 带原因，
       * 而硬删会把撤销记录一起抹掉（那台手机只会一直重试）。批量停用因此顺序调用
       * 同一个单台端点 —— 不新开批量接口（服务端每台仍是一次写入 + 一次名册重发）。
       */
      const disableSelected = (ids) => {
        const active = ids
          .map((id) => deviceById.get(id))
          .filter((device) => device !== undefined && !device.revoked)
        if (active.length === 0) {
          setError(t('selectedAllDisabled'))
          return
        }
        askConfirm({
          title: t('confirmDisableSelectedTitle', { n: active.length }),
          description: t('confirmDisableDescription'),
          confirmLabel: t('disable'),
          run: async () => {
            setBusy('selected')
            try {
              for (const device of active) await callEnabled(device.id, false)
              await refreshStatus()
              setSelected(new Set())
            } catch (caught) {
              setError(t('failedDisable', { reason: messageOf(caught) }))
            } finally {
              setBusy('')
            }
          },
        })
      }

      /** 按状态清。只剩 `revoked` / `all` 两种 scope（`offline` 已删，见 routes.ts）。 */
      const cleanRevoked = () => askConfirm({
        title: t('confirmCleanRevokedTitle', { n: revoked.length }),
        description: t('confirmCleanRevokedDescription'),
        confirmLabel: t('remove'),
        run: async () => { await postRemove({ scope: 'revoked' }, 'revoked') },
      })

      const clearAll = () => askConfirm({
        title: t('confirmClearAllTitle', { n: devices.length }),
        description: t('confirmClearAllDescription', { s: onlineCount }),
        confirmLabel: t('remove'),
        run: async () => { await postRemove({ scope: 'all' }, 'all') },
      })

      // **默认只显示未停用的**；已停用折叠成一行，要看了才展开。
      // 否则列表随每次联调无限变长，而用户 99% 的时间不需要看那些行。
      const visible = showRevoked ? devices : live
      const selectedIds = [...selected].filter((id) => deviceById.has(id))
      const countdown = qr === null ? null : fmtCountdown(qr.expiresAt, now)
      const toggle = (id) => {
        const next = new Set(selected)
        if (next.has(id)) next.delete(id)
        else next.add(id)
        setSelected(next)
      }

      // 总览条用的三个事实：中转状态、直连端口、在线数。读不到就说读不到。
      const relayView = connection === null ? null : connection.relay
      const relayHeroColor = relayView === null
        ? 'var(--dsw-alias-state-idle-primary)'
        : relayView.connected
          ? 'var(--dsw-alias-state-success-primary)'
          : relayView.running
            ? 'var(--dsw-alias-state-warn-label)'
            : 'var(--dsw-alias-state-idle-primary)'
      const relayHeroText = relayView === null
        ? '—'
        : relayView.connected
          ? t('relayConnected')
          : relayView.running ? t('relayConnecting') : t('relayStopped')
      /**
       * 概览顶部双列 Bento 区：左「通道状态」卡 + 右「配对新手机」卡，
       * 出码后下方平滑展开双栏大圆角二维码 + 倒计时进度条 + 路由与局域网可拨地址卡。
       */
      const leftPct = qr === null ? 0 : Math.max(0, Math.min(100, ((qr.expiresAt - now) / (5 * 60 * 1000)) * 100))
      const overviewBento = h(
        'div',
        { key: 'bento', style: { display: 'flex', flexDirection: 'column', gap: 10 } },
        h(
          'div',
          { key: 'grid', style: S.bentoGrid(narrow) },
          // 左卡：通道状态
          h('div', { key: 'hero', style: S.hero },
            h('div', { style: { display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8 } },
              h('span', { style: { display: 'inline-flex', alignItems: 'center', gap: 8 } },
                h('span', { style: { ...S.dot(relayHeroColor), width: 10, height: 10 } }),
                h('strong', { style: { ...S.value, fontSize: 14, fontWeight: 600 } }, relayHeroText),
              ),
              h('span', { style: S.pill('var(--dsw-alias-state-business-primary)') }, modeLabelOf(t, connection)),
            ),
            h('div', { style: { display: 'flex', alignItems: 'baseline', gap: 14, flexWrap: 'wrap' } },
              h('span', { style: { fontSize: 18, fontWeight: 700, color: 'var(--dsw-alias-label-primary)', fontVariantNumeric: 'tabular-nums' } },
                t('onlineConnections', { n: onlineCount })),
              h('span', { style: { fontSize: 12, color: 'var(--dsw-alias-label-secondary)', fontVariantNumeric: 'tabular-nums' } },
                t('activePairingRecords', { n: pairedCount })),
            ),
            h('p', { style: { ...S.label, margin: 0, lineHeight: 1.5, ...(anyRoute ? {} : S.warn) } }, routeLine),
            p2pText === ''
              ? null
              : h('p', { key: 'p2p', style: { ...S.label, ...S.dim, margin: 0, fontSize: 11.5, lineHeight: 1.5 } }, p2pText),
            lanLine === ''
              ? null
              : h('p', { style: { ...S.label, ...S.dim, margin: 0, fontSize: 11.5, wordBreak: 'break-all' } }, lanLine),
          ),
          // 右卡：配对新手机
          h('div', { key: 'pair', style: { ...S.card, display: 'flex', flexDirection: 'column', justifyContent: 'space-between', gap: 10 } },
            h('div', null,
              h('div', { style: S.cardHead },
                h('span', { style: { fontSize: 13.5, fontWeight: 600, color: 'var(--dsw-alias-label-primary)' } }, t('pairTitle')),
              ),
              h('p', { style: { ...S.label, margin: 0, lineHeight: 1.5 } }, t('pairHint')),
            ),
            h('div', { style: { display: 'flex', flexDirection: 'column', gap: 8 } },
              h('button', {
                key: 'b', type: 'button',
                style: busy !== '' || (capacityKnown && !anyRoute)
                  ? { ...S.btnPrimary, ...S.btnDisabled, width: '100%' }
                  : { ...S.btnPrimary, width: '100%' },
                disabled: busy !== '' || (capacityKnown && !anyRoute),
                onClick: () => pair(),
              }, busy === 'pair' ? t('pairing') : t('pair')),
              h('div', { key: 'dl', style: { display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8 } },
                h('span', { style: { ...S.label, margin: 0, fontSize: 11.5 } }, t('noAppHint')),
                h('button', {
                  key: 'b', type: 'button',
                  style: S.btnGhost,
                  onClick: () => window.open(APP_RELEASES, '_blank', 'noopener'),
                }, t('downloadApp')),
              ),
            ),
          ),
        ),
        qr === null
          ? null
          : countdown === null
            ? h('div', { key: 'x', style: S.notice('var(--dsw-alias-state-warn-label)') }, t('expired'))
            : h('div', { key: 'q', style: S.qrPanel(narrow) },
                h('img', {
                  alt: '配对二维码',
                  src: qr.src,
                  width: 200,
                  height: 200,
                  style: { display: 'block', background: '#fff', padding: 8, borderRadius: 14 },
                }),
                h('div', { style: { display: 'flex', flexDirection: 'column', gap: 6, minWidth: 0 } },
                  h('strong', { style: { ...S.value, fontSize: 13.5 } }, `${t('scanHint')} · ${t('expiresIn', { t: countdown })}`),
                  h('div', { style: S.countdownTrack },
                    h('div', {
                      style: {
                        width: `${leftPct}%`,
                        height: '100%',
                        background: 'var(--dsw-alias-state-business-primary)',
                        transition: 'width 500ms linear',
                      },
                    }),
                  ),
                  qr.lanOnly === true
                    ? h('p', { key: 'lo', style: { ...S.label, ...S.warn, margin: '4px 0 0', lineHeight: 1.5 } }, t('pairLanOnly'))
                    : connection !== null && connection.relay !== undefined && connection.relay.connected === false
                      ? h('p', { key: 'ld', style: { ...S.label, ...S.warn, margin: '4px 0 0', lineHeight: 1.5 } }, t('pairRelayDropped'))
                      : h('p', { key: 'lr', style: { ...S.label, margin: '4px 0 0', lineHeight: 1.5 } },
                          qr.lanAvailable === true ? t('pairRelayReady') : t('pairRelayOnly')),
                  lanLine === ''
                    ? null
                    : h('p', { key: 'lu', style: { ...S.label, ...S.dim, margin: 0, fontSize: 11.5, wordBreak: 'break-all' } }, lanLine),
                ),
              ),
      )

      return h(
        'div',
        { style: S.wrap },

        // 一体化分段头（概览 | 连接设置）
        h('div', { key: 'tabs', style: S.tabBar, role: 'tablist' },
          h('button', {
            key: 'ov', type: 'button', role: 'tab',
            'aria-selected': tab === 'overview',
            style: S.segBtn(tab === 'overview'),
            onClick: () => setTab('overview'),
          }, t('tabOverview')),
          h('button', {
            key: 'st', type: 'button', role: 'tab',
            'aria-selected': tab === 'settings',
            style: S.segBtn(tab === 'settings'),
            onClick: () => setTab('settings'),
          }, t('tabSettings')),
        ),

        // 失败与提示**放在面板顶部**，不放在某一张卡里
        error !== ''
          ? h('div', {
              key: 'e', role: 'alert',
              style: S.notice('var(--dsw-alias-state-error-primary)'),
            }, error)
          : null,

        // 概览 ①：顶部双列 Bento 状态与配对区
        tab === 'overview' ? overviewBento : null,

        // ① 「连接设置」：向导式连接模式卡片 + 中转地址/令牌/端口
        tab === 'settings'
          ? h(ConnectionCard, {
              key: 'conn-card',
              t,
              narrow,
              view: connection,
              draft: draft || draftOf(connection),
              busy,
              error: connectionError,
              connectorId: status !== null && typeof status.connectorId === 'string' ? status.connectorId : '',
              relayChannel: channels.find((row) => row.id === 'relay') || null,
              onDraft: setDraftField,
              onSave: saveConnection,
              onClearToken: askClearToken,
              focused: focusedField,
              onFocusField: setFocusedField,
              onBlurField: () => setFocusedField(''),
            })
          : null,

        // ② **高级网络设置**（默认折叠）：通道真值 + 上报地址。
        // 通道**只读**：起停由连接模式决定，这里只回答"它到底跑没跑、为什么没跑"。
        tab === 'settings'
          ? h('div', { key: 'adv-toggle', style: { marginTop: 10 } },
              h('button', {
                type: 'button',
                style: S.btn,
                'aria-expanded': showAdvanced,
                onClick: () => setShowAdvanced(!showAdvanced),
              }, showAdvanced ? t('advancedHide') : t('advancedShow')),
            )
          : null,

        // ③ **通道与地址**（只在高级里）：通道真值 + 上报地址合成一张卡。
        //
        // 通道**只读**（2026-12-08）：起停由「连接模式」一处决定。以前这里还有
        // 每条通道一个【启动/停止】加「全部启动/全部停止」，与上面的
        // 「直连端口 + 停用直连」构成两套语义不同却长得一样的开关 ——
        // 改了配置看不见效果、或停掉运行态后重启又自己回来，都出自这里。
        // 现在这块只回答"它到底跑没跑、为什么没跑"（`detail` 就带原因）。
        tab === 'settings' && showAdvanced
          ? h(
              'div',
              { key: 'status', style: S.card },
              h('div', { style: S.cardHead },
                h('span', { style: { fontSize: 13, fontWeight: 600 } }, t('channelsTitle')),
              ),
              h(
                'div',
                { key: 'transport' },
                channels.map((channel) => h(
                  'div',
                  { key: channel.id, style: { ...S.row, marginTop: 6 } },
                  h('span', { style: S.dot(channel.running ? 'var(--dsw-alias-state-success-primary)' : 'var(--dsw-alias-state-idle-primary)') }),
                  h('span', { style: S.value }, channel.label),
                  h('span', { style: { ...S.label, flex: 1 } },
                    `${channel.running ? t('channelRunning') : t('channelStopped')} · ${channel.detail}`),
                )),

            // **上报给手机哪些地址**：监听面按设计枚举全部非内部网卡
            // （`transport/listener.ts:134-138` 明确不按网卡名过滤），
            // 装了 VMware 的机器会因此多报几条手机永远拨不通的地址。
            // 由用户点名藏掉比猜网卡名可靠；反向也能追加一条不在枚举里的
            // （如 Tailscale 的 100.x）。服务端校验见 `admin/advertise.ts`。
            h(
              'div',
              { key: 'advertise', style: { marginTop: 10, paddingTop: 10, borderTop: '1px solid var(--dsw-alias-border-inverted)' } },
              h('div', { style: S.row },
                h('span', { style: S.subhead }, t('advertiseTitle')),
                h('span', { style: { flex: 1 } }),
                // 被删除（= 不上报）的自报地址默认收起 —— 网卡还在，但它们不该占着列表。
                advertise !== null && advertise.hidden.length > 0
                  ? h('button', {
                      type: 'button',
                      style: S.btn,
                      onClick: () => setShowHiddenAddresses(!showHiddenAddresses),
                    }, showHiddenAddresses
                      ? t('advertiseHideHidden')
                      : t('advertiseShowHidden', { n: advertise.hidden.length }))
                  : null,
              ),
              // 会报给手机的地址：**删除 = 不再上报**（自报的那种，网卡还在，
              // 所以删掉的进下面那排「已删除」，可恢复）。
              // 默认会报的（此刻的全部局域网 IPv4）：删除 = 不再上报。
              advertise === null
                ? null
                : advertise.advertised
                    .filter((entry) => entry.source === 'auto')
                    .map((entry) => h('div', { key: `a:${entry.url}`, style: { ...S.row, marginTop: 6 } },
                      h('span', { style: S.dot('var(--dsw-alias-state-success-primary)') }),
                      h('span', { style: S.value }, entry.label || entry.url),
                      h('span', { style: { ...S.label, flex: 1 } }, entry.url),
                      h('button', {
                        type: 'button',
                        style: busy === `advertise:${entry.url}` ? { ...S.btnDanger, ...S.btnDisabled } : S.btnDanger,
                        disabled: busy !== '',
                        onClick: () => runAdvertise(entry.url, 'hide'),
                      }, t('advertiseHide')),
                    )),
              // 手动追加的地址（可能不在网卡枚举里）：删掉 = 真从表态里清掉。
              advertise === null
                ? null
                : advertise.advertised
                    .filter((entry) => entry.source === 'extra')
                    .map((entry) => h('div', { key: `x:${entry.url}`, style: { ...S.row, marginTop: 6 } },
                      h('span', { style: S.dot('var(--dsw-alias-state-success-primary)') }),
                      h('span', { style: S.value }, t('advertiseExtra')),
                      h('span', { style: { ...S.label, flex: 1 } }, entry.url),
                      h('button', {
                        type: 'button',
                        style: busy === `advertise:${entry.url}` ? { ...S.btnDanger, ...S.btnDisabled } : S.btnDanger,
                        disabled: busy !== '',
                        onClick: () => runAdvertise(entry.url, 'clear'),
                      }, t('remove')),
                    )),
              // 被删除（= hide）的：**展开才画**，恢复 = clear。
              advertise === null || !showHiddenAddresses
                ? null
                : advertise.hidden.map((url) => {
                    const candidate = advertise.candidates.find((entry) => entry.url === url)
                    return h('div', { key: `h:${url}`, style: { ...S.row, marginTop: 6 } },
                      h('span', { style: S.dot('var(--dsw-alias-state-idle-primary)') }),
                      h('span', { style: S.value }, (candidate && candidate.label) || url),
                      h('span', { style: { ...S.label, flex: 1 } }, url),
                      h('button', {
                        type: 'button',
                        style: busy === `advertise:${url}` ? { ...S.btn, ...S.btnDisabled } : S.btn,
                        disabled: busy !== '',
                        onClick: () => runAdvertise(url, 'clear'),
                      }, t('advertiseShow')),
                    )
                  }),
              // 更多地址：网卡上有、但默认不上报。折叠着，用户点名「上报」才进 extra。
              advertise !== null && advertise.folded.length > 0
                ? h('div', { key: 'more', style: { marginTop: 8 } },
                    h('button', {
                      type: 'button', style: S.btn,
                      onClick: () => setShowFoldedAddresses(!showFoldedAddresses),
                    }, showFoldedAddresses
                      ? t('advertiseMoreHide')
                      : t('advertiseMore', { n: advertise.folded.length })))
                : null,
              advertise !== null && showFoldedAddresses
                ? h('div', { key: 'folded' },
                    h('p', { style: { ...S.label, margin: '6px 0 0' } }, t('advertiseFoldedHint')),
                    advertise.folded.map((candidate) => h('div', { key: `f:${candidate.url}`, style: { ...S.row, marginTop: 6 } },
                      h('span', { style: S.dot('var(--dsw-alias-state-idle-primary)') }),
                      h('span', { style: S.value }, candidate.label || candidate.url),
                      h('span', { style: { ...S.label, flex: 1 } }, candidate.url),
                      h('button', {
                        type: 'button',
                        style: busy === `advertise:${candidate.url}` ? { ...S.btn, ...S.btnDisabled } : S.btn,
                        disabled: busy !== '',
                        onClick: () => runAdvertise(candidate.url, 'extra'),
                      }, t('advertiseReport')),
                    )))
                : null,
              h('div', { style: { ...S.row, marginTop: 8 } },
                h('input', {
                  type: 'text',
                  value: advertiseInput,
                  placeholder: t('advertiseAddPlaceholder'),
                  onChange: (event) => setAdvertiseInput(event.target.value),
                  style: S.input,
                }),
                h('button', {
                  type: 'button',
                  style: busy === `advertise:${advertiseInput}` ? { ...S.btn, ...S.btnDisabled } : S.btn,
                  disabled: busy !== '' || advertiseInput.trim() === '',
                  onClick: () => runAdvertise(advertiseInput.trim(), 'extra'),
                }, t('advertiseAdd')),
              ),
            ),
          ),
        )
          : null,

        // ② 设备 —— 在线的排最前（服务端已排序）；活跃行可停用(软，立刻断开)/删除，已停用的行可启用(解禁)/删除(清理)
        tab === 'overview'
          ? h(
          'div',
          { key: 'devices', style: S.card },
          // 卡头：标题 + 有效配对记录数 + **清空全部记录**。批量清理属于"这张卡的事"，
          // 放在标题那一行比压在表格下面更容易找到。
          h('div', { key: 'h', style: S.cardHead },
            h('span', { style: { fontSize: 13, fontWeight: 600 } }, t('devicesTitle')),
            h('span', { style: S.pill('var(--dsw-alias-label-tertiary)') }, t('activePairingRecords', { n: pairedCount })),
            h('span', { style: { flex: 1 } }),
            devices.length > 0
              ? h('button', {
                  type: 'button',
                  style: busy === 'all' ? { ...S.btnDanger, ...S.btnDisabled } : S.btnDanger,
                  disabled: busy !== '',
                  onClick: clearAll,
                }, t('clearAll', { n: devices.length }))
              : null,
          ),
          // 多选浮现栏：**只在有勾选时出现**，不改变行本身的交互（见文件头）。
          h('p', { key: 'hint', style: { ...S.label, margin: '0 0 8px' } }, t('devicesHint')),
          rosterSync === null ? null : h('div', { key: 'roster', role: 'status', 'aria-live': 'polite', 'data-roster-state': rosterSync.status, style: { ...S.row, marginBottom: 8 } },
            h('span', { style: rosterSync.status === 'error' ? S.err : S.dim }, rosterMessage),
            h('button', { type: 'button', style: S.btn, disabled: busy !== '', onClick: async () => { try { await refreshStatus() } catch (caught) { setError(messageOf(caught)) } } }, t('rosterRefresh')),
          ),
          selectedIds.length === 0
            ? null
            : h('div', { key: 'sel', style: S.bar },
                h('span', { style: { ...S.label, flex: 'none' } }, t('selectedCount', { n: selectedIds.length })),
                // 多选的动作是**停用**，不是删除：删除只允许作用在已停用的行上
                // （见 `device-admin.ts` 不变量 2）。停用会立刻收连接、手机拿到终态；
                // 想清理记录就到下面的「已停用」里删。
                h('button', {
                  type: 'button',
                  style: busy === 'selected' ? { ...S.btnDanger, ...S.btnDisabled } : S.btnDanger,
                  disabled: busy !== '',
                  onClick: () => disableSelected(selectedIds),
                }, t('disableSelected')),
                h('button', {
                  type: 'button', style: S.btn, disabled: busy !== '',
                  onClick: () => setSelected(new Set()),
                }, t('cancel')),
              ),
          visible.length === 0
            ? h('div', { key: 'z', style: S.notice('var(--dsw-alias-label-tertiary)') }, status === null ? '…' : t('noDevices'))
            : h(
                'div',
                { key: 'devlist', 'data-device-list': 'true', style: S.devList },
                visible.map((device) => {
                  const statusDotColor = device.revoked
                    ? 'var(--dsw-alias-state-idle-primary)'
                    : device.online
                      ? 'var(--dsw-alias-state-success-primary)'
                      : 'var(--dsw-alias-state-idle-primary)'
                  return h('div', {
                    key: device.id,
                    'data-device-row': device.id,
                    style: S.devCard(!device.revoked && device.online),
                  },
                    h('div', { style: { display: 'flex', alignItems: 'center', gap: 10, flexWrap: 'wrap' } },
                      h('input', {
                        type: 'checkbox',
                        'aria-label': device.name,
                        checked: selected.has(device.id),
                        disabled: busy !== '',
                        onChange: () => toggle(device.id),
                      }),
                      h('span', { style: S.dot(statusDotColor) }),
                      h('div', { style: { flex: 1, minWidth: 140 } },
                        h('div', { style: { display: 'flex', alignItems: 'center', gap: 6, flexWrap: 'wrap' } },
                          h('strong', { style: { ...S.value, fontWeight: 600 } }, device.name),
                          h('span', { style: S.pill('var(--dsw-alias-label-tertiary)') },
                            t(device.deviceCode ? 'deviceShort' : 'legacyPairingShort', { code: (device.deviceCode || device.id).slice(0, 6) })),
                          device.revoked
                            ? h('span', { style: S.pill('var(--dsw-alias-label-caption)') }, t('disabled'))
                            : h('span', {
                                style: S.pill(device.online
                                  ? 'var(--dsw-alias-state-success-primary)'
                                  : 'var(--dsw-alias-label-tertiary)'),
                              }, deviceStateLine(device, t)),
                          device.replacementPending === true
                            ? h('span', { style: S.pill('var(--dsw-alias-state-warn-label)'), 'data-replacement-pending': 'true' }, t('replacementPending'))
                            : null,
                        ),
                      ),
                      device.revoked
                        ? h('span', { style: S.row },
                            h('button', {
                              type: 'button',
                              style: busy === device.id ? { ...S.btn, ...S.btnDisabled } : S.btn,
                              disabled: busy !== '',
                              onClick: () => setEnabled(device, true),
                            }, t('enable')),
                            h('button', {
                              type: 'button',
                              style: busy === device.id ? { ...S.btnDanger, ...S.btnDisabled } : S.btnDanger,
                              disabled: busy !== '',
                              onClick: () => removeOne(device),
                            }, t('remove')),
                          )
                        : h('span', { style: S.row },
                            h('button', {
                              type: 'button',
                              style: busy === device.id ? { ...S.btn, ...S.btnDisabled } : S.btn,
                              disabled: busy !== '',
                              onClick: () => disableOne(device),
                            }, t('disable')),
                            h('button', {
                              type: 'button',
                              style: busy === device.id ? { ...S.btnDanger, ...S.btnDisabled } : S.btnDanger,
                              disabled: busy !== '',
                              onClick: () => removeActive(device),
                            }, t('remove')),
                          ),
                    ),
                    h('div', { style: { display: 'flex', alignItems: 'center', gap: 14, flexWrap: 'wrap', paddingLeft: 26, fontSize: 11.5, ...S.dim } },
                      h('span', { 'data-paired-at': 'true' }, `${t('pairedAt')} ${fmtWhen(device.pairedAt, t)}`),
                      h('span', null, `${t('lastAnswered')} ${device.revoked ? '—' : fmtAgo(device.lastInteractedAt, t)}`),
                      h('span', null, `${t('connectionNow')} ${device.revoked ? t('disabled') : deviceStateLine(device, t)}`),
                    ),
                  )
                }),
              ),
          // 已停用折叠行：默认收起，避免列表无限变长。
          revoked.length > 0
            ? h('div', { key: 'rv', style: { marginTop: 8 } },
                h('button', {
                  type: 'button', style: S.btn,
                  onClick: () => setShowRevoked(!showRevoked),
                }, showRevoked ? t('hideRevoked') : t('showRevoked', { n: revoked.length })),
              )
            : null,
          // 按状态清：**只剩 `revoked` 一种**（`all` 已移到卡头）。
          // "按当前离线批量硬删"早已删掉 —— 它的人口专门命中"暂时离线但还在用"的设备，
          // 2026-10-15 事故删掉的正是用户自己那台。
          revoked.length > 0
            ? h('div', { key: 'clean', style: { ...S.row, marginTop: 8 } },
                h('button', {
                  type: 'button',
                  style: busy === 'revoked' ? { ...S.btnDanger, ...S.btnDisabled } : S.btnDanger,
                  disabled: busy !== '',
                  onClick: cleanRevoked,
                }, t('cleanRevoked', { n: revoked.length })),
              )
            : null,
        )
          : null,

        // ③ 底部精简单行版本栏（不再占整张卡片高度）
        tab === 'overview'
          ? h(
              'div',
              { key: 'version', style: S.versionBar },
              h('span', { style: { fontSize: 12.5, fontWeight: 600, color: 'var(--dsw-alias-label-primary)' } }, t('versionTitle')),
              h('span', { style: S.pill('var(--dsw-alias-label-tertiary)') }, currentVersion),
              h('span', { style: { ...S.label, flex: 1, minWidth: 120 } }, versionLine(t, updateInfo)),
              updateInfo !== null && updateInfo.hasUpdate && typeof updateInfo.url === 'string'
                ? h('button', {
                    key: 'open', type: 'button',
                    style: S.btnPrimary,
                    onClick: () => window.open(updateInfo.url, '_blank', 'noopener'),
                  }, t('versionOpen'))
                : null,
              h('button', {
                key: 'check', type: 'button',
                style: updateBusy ? { ...S.btnGhost, ...S.btnDisabled } : S.btnGhost,
                disabled: updateBusy,
                onClick: checkUpdate,
              }, updateBusy ? t('versionChecking') : t('versionCheck')),
            )
          : null,

        // ④ 确认对话框 —— **页面内 DOM**，不用 `window.confirm`（2026-10-15 事故）。
        // 形状照 DSH `confirmUninstall`（`PluginManagerPage.tsx:1367-1390`）：
        // 标题问句 + 一句后果 + 取消/确认。
        pending === null
          ? null
          : ReactDOM.createPortal(
            h('div', { key: 'cf', style: S.mask, onClick: closeConfirm },
              h('div', {
                style: S.dialog, role: 'alertdialog', 'aria-modal': true, 'aria-label': pending.title,
                onClick: (event) => event.stopPropagation(),
              },
                h('h4', { style: S.dialogTitle }, pending.title),
                h('p', { style: S.dialogDesc }, pending.description),
                h('div', { style: S.dialogFooter },
                  h('button', {
                    type: 'button', style: S.btn, onClick: closeConfirm,
                  }, t('cancel')),
                  h('button', {
                    type: 'button',
                    style: busy !== '' ? { ...S.btnDangerSolid, ...S.btnDisabled } : S.btnDangerSolid,
                    disabled: busy !== '',
                    onClick: () => {
                      const run = pending.run
                      // 先关框再跑：跑起来面板会转 busy，框挂着会挡住"已跳过在线"那行提示。
                      closeConfirm()
                      void run()
                    },
                  }, pending.confirmLabel),
                ),
              ),
            ),
            document.body,
          ),
      )
    }

    /**
     * 侧边栏条目图标（`sidebar.panellist` 的 owner 形状：`{size, active}`）。
     *
     * **内联 SVG，不 require 任何 DSH 包**：控件自己画（practices.md:35）。
     * 形状是一部手机 + 信号弧 —— 与"手机连接"这件事对应。
     */
    function EntryIcon(props) {
      const size = props.size || 18
      const color = props.active ? 'var(--dsw-alias-label-primary)' : 'currentColor'
      const ref = useRef(null)
      useEffect(() => {
        const node = ref.current
        if (node === null || typeof node.closest !== 'function') return
        // **只在侧边栏导航行里接管点击**（`<nav>` 里的行按钮）：行本身的
        // React onClick = `ctx.layout.selectPanel(id)`，那会切主面板、卸载会话。
        // 弹框不改页，所以在 button 捕获阶段把这次点击拦下、只开叠层。
        // 「更多」菜单里的同名条目留在菜单里走标准路径（否则菜单不会 onDismiss）。
        const row = node.closest('button')
        if (row === null || row.closest('nav') === null || row.closest('[role="menu"]') !== null) return
        const onClick = (event) => {
          event.preventDefault()
          event.stopImmediatePropagation()
          setPanelOpen(true)
        }
        row.addEventListener('click', onClick, true)
        return () => row.removeEventListener('click', onClick, true)
      }, [])
      return h('svg', {
        ref,
        width: size, height: size, viewBox: '0 0 16 16', fill: 'none',
        'aria-hidden': true, style: { color, flex: 'none' },
      },
        h('rect', {
          x: 4.25, y: 1.25, width: 7.5, height: 13.5, rx: 1.75,
          stroke: 'currentColor', strokeWidth: 1.3,
        }),
        h('path', { d: 'M6.75 12.15h2.5', stroke: 'currentColor', strokeWidth: 1.3, strokeLinecap: 'round' }),
        h('path', {
          d: 'M1.5 5.5a9 9 0 0 1 13 0M3.6 8.1a6 6 0 0 1 8.8 0',
          stroke: 'currentColor', strokeWidth: 1.3, strokeLinecap: 'round',
        }),
      )
    }

    /**
     * 弹框本体：**叠层**，不是页面。
     *
     * 2026-10-17 用户定：入口放侧边栏（插件之下、工作区之上，走标准
     * `sidebar.panellist` 列表槽 + order，不硬编码位置），**点开是弹框** ——
     * 管理手机连接是"看一眼 + 一两个动作"的事，不值得占掉整页。
     *
     * 弹框用 `createPortal` 挂到 `document.body`（与 DSH 自己的 `Modal` 同款），
     * 不会被带 `transform` 的祖先带跑。两个调用方：
     * - `ConnectorOverlay`（`shell.overlay` 槽）—— 正常路径，关闭只关叠层；
     * - `ConnectorPanel`（`main` 槽）—— 兜底：侧边栏/菜单若走了标准
     *   `selectPanel`，仍能打开弹框（代价是那一次会话要重新挂载）。
     */
    function ConnectorDialog(props) {
      const t = props.t
      const close = props.onClose || (() => {})
      // Esc 关：弹框的标准键。挂在面板上（它在挂载期间一直活着）。
      useEffect(() => {
        const onKey = (event) => {
          if (event.key === 'Escape') close()
        }
        document.addEventListener('keydown', onKey)
        return () => document.removeEventListener('keydown', onKey)
      }, [close])

      return ReactDOM.createPortal(
        h('div', {
          key: 'mask', style: S.fixedMask, onClick: close,
        },
          h('div', {
            key: 'box',
            role: 'dialog', 'aria-modal': true, 'aria-label': t('title'),
            style: S.fixedBox,
            onClick: (event) => event.stopPropagation(),
          },
            // 头：图标 + 标题 + 圆形关闭按钮
            h('div', { style: S.dialogHead },
              h('span', { style: { display: 'inline-flex', alignItems: 'center', gap: 8 } },
                h(EntryIcon, { size: 18, active: true }),
                h('strong', { style: { ...S.value, fontSize: 15.5, fontWeight: 600 } }, t('title')),
              ),
              h('button', {
                type: 'button', style: { ...S.btn, borderRadius: 999, padding: '4px 12px' },
                onClick: close,
              }, t('close')),
            ),
            // 体：原有的管理面板（状态 + 启停 + 设备 + 配对）。
            h(AdminPanel, { view: 'page', t }),
          ),
        ),
        document.body,
      )
    }

    /** `main` 兜底入口：别处直接 `selectPanel('dsh-mobile')` 时还能打开弹框。 */
    function ConnectorPanel(props) {
      return h(ConnectorDialog, { t: props.t, onClose: props.close || (() => {}) })
    }

    /**
     * `shell.overlay` 宿主：每帧都在，但只在 `panelOpen` 为真时挂弹框。
     * 打开/关闭都不碰 `main`，会话保持挂载 —— 点关闭就是这一格 store 变 false。
     */
    function ConnectorOverlay(props) {
      const open = usePanelOpen()
      if (!open) return null
      return h(ConnectorDialog, { t: props.t, onClose: () => setPanelOpen(false) })
    }

    return {
      inject: ['slots', 'locale', 'layout'],

      apply(ctx) {
        ctx.effect(() => ctx.locale.register(NS, { zh, en }))
        // `main` 兜底的关闭：标准 API（`selectPanel(null)` = 回会话视图）。
        const closePanel = () => ctx.layout.selectPanel(null)
        /**
         * ① 侧边栏条目 —— 标准列表槽 `sidebar.panellist`，**order 5**：
         * 插件（0）之下、自动化任务（10）之上，正是"插件下面、工作区上面"
         * （面板列表整体在工作区树上方）。别的插件同样往这个槽注册、各自排序，
         * 这里不硬编码任何位置。
         */
        ctx.slots.inject('sidebar.panellist', () =>
          ctx.slots.register(
            {
              name: 'sidebar.panellist',
              id: PANEL_ID,
              order: 5,
              label: () => ctx.locale.bind(NS)('entry'),
              locale: NS,
            },
            EntryIcon,
          ),
        )
        /**
         * ② 主面板 —— 同一个 id，点条目时框架切到它，内容画成弹框。
         * `main` 是 keyed 槽（`ui-layout/src/client/index.ts:72`）。
         * **只是兜底**：正常路径由 ③ 的叠层承担，侧边栏行的点击在 EntryIcon
         * 里被拦下（见 ADR-0420）。
         */
        ctx.slots.inject('main', () =>
          ctx.slots.register(
            {
              name: 'main',
              key: PANEL_ID,
              locale: NS,
              inject: () => ({ close: closePanel }),
            },
            ConnectorPanel,
          ),
        )
        /**
         * ③ 弹框叠层 —— root 级 `shell.overlay` list 槽（`ui-layout/src/client/index.ts:104`，
         * `AppFrame.tsx:287,334-336` 每帧渲染）。不占 `main`，开关不卸载会话；取舍见
         * `docs/adr/0420-dialog-lives-in-shell-overlay.md`。
         */
        ctx.slots.inject('shell.overlay', () =>
          ctx.slots.register(
            {
              name: 'shell.overlay',
              id: `${PANEL_ID}.dialog`,
              locale: NS,
            },
            ConnectorOverlay,
          ),
        )
      },
    }
  },
})
