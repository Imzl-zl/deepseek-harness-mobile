/**
 * 浏览器半侧 `client.js` 的冒烟回归。
 *
 * ## 为什么值得单独立一篇
 *
 * `client.js` 是**手写 plain JS**（理由见那个文件的头：DSH 的 client bundle 必须是
 * 闭包工厂格式，而产出它的 tsdown 预设在 DSH 仓库里、本独立工程用不了）。
 * 于是它**没有类型检查、也不进 `pnpm build`** —— 整份文件此前的唯一验证是
 * `node --check`（只证明"能解析"，不证明"渲染得对"）。而 2026-10-15 事故的
 * 确认文案就长在这个文件里。
 *
 * 所以这里用一个**最小的 React 桩**把面板真跑一遍（单遍渲染，不跑 effect），
 * 断言四件只能在运行时发现的事：
 *
 * 1. zh / en 两份字典的**键集合相同** —— 少一个键，界面上就是一段 `undefined`；
 * 2. 源码里没有 `window.confirm`，也没有 `offline` scope 的按钮（事故的两个入口）；
 * 3. 每行的动作按钮与状态词对上新行为（未停用 → 停用+删除；已停用 → 启用+删除）；
 * 4. 点「停用」/「删除」弹出的对话框，**标题与后果句逐字符合预期** ——
 *    事故里确认框写"已吊销记录"而实际删的是离线记录，这类张冠李戴由这里钉住。
 *
 * 桩是**测试自己的**，不是产品代码的形状：产品跑在 DSH 的真 React 里。
 */
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'

// 内置中转的地址在**两个地方各有一份**：`src/config.ts` 的常量与 `client.js` 里手写的那份
// （浏览器半侧不进构建）。这里拿服务端那份当期望值 —— 两份一旦不同步，这条就红。
import { BUILTIN_RELAY_URL } from '../src/config.js'
import { createDevicePublisher } from '../src/device-publish.js'

/** `client.js` 在包根，`exports['./client']` 指向它。 */
const CLIENT_PATH = new URL('../client.js', import.meta.url)

interface Element {
  type: string
  props: Record<string, unknown> & { children?: unknown }
}

/** 把 `h(...)` 的产出拍平成元素数组，顺手收集所有文本。 */
function flatten(node: unknown, out: Element[] = []): Element[] {
  if (Array.isArray(node)) {
    for (const child of node) flatten(child, out)
    return out
  }
  if (typeof node !== 'object' || node === null) return out
  const element = node as Element
  if (typeof element.type === 'string') out.push(element)
  flatten(element.props.children, out)
  return out
}

const textOf = (node: unknown): string => {
  if (typeof node === 'string' || typeof node === 'number') return String(node)
  if (Array.isArray(node)) return node.map(textOf).join('')
  if (typeof node === 'object' && node !== null) return textOf((node as Element).props.children)
  return ''
}

const allText = (tree: unknown): string => flatten(tree).map((element) => textOf(element.props.children)).join('\n')

/** 按可见文字找按钮。 */
const buttonWith = (tree: unknown, label: string): Element | undefined =>
  flatten(tree).find((element) => element.type === 'button' && textOf(element.props.children) === label)

/** 按类型找控件。 */
/**
 * 树里的**勾选框**（设备行的多选框 + 「连接」卡的两个选项）。
 *
 * **只认 `type === 'checkbox'`**：面板上还有文本框与数字框。按"是不是 input"数
 * 会把它们也算成勾选框。
 *
 * **要数"设备行行首的勾选框"就按行取**（`inputsOf(某一行)`），不要数整棵树 ——
 * 2026-10-29 起「连接」卡自己也带两个勾选框（公网明文 / 停用直连）。
 */
const inputsOf = (tree: unknown): Element[] =>
  flatten(tree).filter(
    (element) => element.type === 'input' && (element.props.type ?? 'checkbox') === 'checkbox',
  )

/**
 * 设备卡片列表中的每一行设备卡（已从旧 `<table>` 升级为现代圆角设备卡片）。
 */
const bodyRows = (tree: unknown): Element[] => {
  const rows = flatten(tree).filter((element) => typeof element.props['data-device-row'] === 'string')
  assert.ok(rows.length > 0, '设备列表必须渲染出至少一张设备卡')
  return rows
}

/** 页面内的确认对话框（`role="alertdialog"`）。没开就是 undefined。 */
const dialogOf = (tree: unknown): Element | undefined =>
  flatten(tree).find((element) => element.props['role'] === 'alertdialog')

/** 元素的内联样式。测试里只读 `position` 这一个定位字段。 */
const positionOf = (element: Element): unknown =>
  ((element.props.style ?? {}) as Record<string, unknown>)['position']

/**
 * 最小 React 桩：`createElement` 记树，hooks 用"每次渲染重建下标"的方式实现。
 *
 * 单遍渲染足够 —— 这里不验证协调器，只验证"给定这份 status 与这份 locale，
 * 组件产出什么"。setState 直接写回 hook 槽，于是测试可以"点一下 → 重渲染 → 看结果"。
 * `useEffect` **只在首渲染跑一遍**（对齐生产：deps 稳定所以 effect 只跑一次）。
 * 早先它每遍渲染都跑，于是 `refresh()` 的 `setError('')` 会在断言前把错误清掉 ——
 * 那是桩的保真度问题，不是产品的（生产里写失败后没有 state 变化会触发重拉）。
 *
 * **函数类型的 `type` 当场渲染**（`h(AdminPanel, …)` 这种组合）：真 React 会递归
 * 渲染子组件，桩不渲染就只看到一棵"未展开"的树，断言全部落空。
 */
function makeReact() {
  let hooks: unknown[] = []
  let index = 0
  const createElement = (type: unknown, props: Record<string, unknown> | null, ...children: unknown[]): unknown => {
    const merged = { ...(props ?? {}), ...(children.length === 0 ? {} : { children: children.length === 1 ? children[0] : children }) }
    if (typeof type === 'function') {
      return (type as (p: Record<string, unknown>) => unknown)(merged)
    }
    return { type, props: merged }
  }
  return {
    createElement,
    useState(initial: unknown) {
      const at = index++
      if (!(at in hooks)) hooks[at] = typeof initial === 'function' ? (initial as () => unknown)() : initial
      return [
        hooks[at],
        (next: unknown) => {
          hooks[at] = typeof next === 'function' ? (next as (prev: unknown) => unknown)(hooks[at]) : next
        },
      ]
    },
    useRef(initial: unknown) {
      const at = index++
      if (!(at in hooks)) hooks[at] = { current: initial }
      return hooks[at] as { current: unknown }
    },
    useCallback(fn: unknown) {
      index++
      return fn
    },
    useEffect(fn: () => unknown) {
      // **按 hook 槽判首跑**（对齐生产：deps 稳定所以每个 effect 一辈子只跑
      // 一次）。不能用一个全局 flag —— 外层 ConnectorPanel 的 Esc effect 会先把
      // 它吃掉，里面 AdminPanel 的 refresh 就永远不跑了。桩每遍渲染都跑则会让
      // 异步 `setError('')` 与断言竞态（见文件头）。
      const at = index++
      if (!(at in hooks)) {
        hooks[at] = true
        fn()
      }
    },
    /** 重渲染：hook 槽保留（state 活着），下标归零。 */
    render(component: (props: Record<string, unknown>) => unknown, props: Record<string, unknown>): unknown {
      index = 0
      return component(props)
    },
    /** 换一份 props 重新跑，但**丢掉所有 state**（等价于卸载后重挂）。 */
    fresh(component: (props: Record<string, unknown>) => unknown, props: Record<string, unknown>): unknown {
      hooks = []
      index = 0
      return component(props)
    },
  }
}

/** 等 `refresh()` 那个 async 函数把 status 写进 state。 */
const flush = (): Promise<void> => new Promise((resolve) => setImmediate(resolve))

/** 三行设备：一台在线前台、一台离线未停用、一台已停用。 */
const DEVICES = [
  { id: 'dev-live', name: '我的手机 · aa1111', deviceCode: 'AAAAAAAAAAAAAAAAaa1111', pairedAt: 1760000000000, revoked: false, online: true, foreground: true, lastInteractedAt: 1760000600000 },
  { id: 'dev-idle', name: '我的手机 · bb2222', deviceCode: 'BBBBBBBBBBBBBBBBbb2222', pairedAt: 1750000000000, revoked: false, online: false, foreground: false, replacementPending: true },
  { id: 'dev-gone', name: '旧手机', pairedAt: 1740000000000, revoked: true, online: false, foreground: false },
]

/** 两条传输通道（按"方式"分开关，2026-10-17）。 */
const CHANNELS = [
  { id: 'relay', label: '中转拨号', running: true, detail: 'ws://127.0.0.1:8787/ws/connector' },
  { id: 'direct', label: '直连监听', running: true, detail: '0.0.0.0:8790' },
]

/** 「连接」卡的默认真值（与电脑侧 `GET /connection` 同形；令牌**只报"设没设"**）。 */
const CONNECTION_VIEW = {
  capable: true,
  revision: 0,
  value: {
    connectionMode: 'auto',
    enableP2p: true,
    relayUrl: 'ws://127.0.0.1:8787/ws/connector',
    allowInsecurePublic: true,
    listenPort: 8790,
    relayTokenRef: 'relay-connector',
  },
  token: { configured: true, writable: true },
  relay: { running: true, connected: true, public: false },
  direct: { running: true, lanUrls: ['ws://192.168.1.5:8790'] },
}

/** status / transport / connection 三个读面的默认桩。 */
const defaultFetch = (channels: unknown[] = CHANNELS) => async (url: string) =>
  String(url).includes('/connection')
    ? { ok: true, status: 200, json: async () => CONNECTION_VIEW }
    : String(url).includes('/transport')
      ? { ok: true, status: 200, json: async () => ({ channels }) }
      : { ok: true, status: 200, json: async () => ({ version: '0.1.21', connectorId: 'pc-test-connector', relayUrl: 'ws://127.0.0.1:8787/ws/connector', devices: DEVICES }) }

/** 按 `type` 找输入框（`text` / `password` / `number`）。 */
const inputOfType = (tree: unknown, type: string): Element | undefined =>
  flatten(tree).find((element) => element.type === 'input' && element.props.type === type)

/**
 * 「连接」卡的**地址框**。
 *
 * 按占位符认，不按 `type === 'text'` 认：面板上还有"上报地址"那个文本框
 * （占位符是 `ws://<电脑局域网IP>:8790`），混起来会断言错控件。
 */
const addressInput = (tree: unknown): Element | undefined =>
  flatten(tree).find(
    (element) => element.type === 'input'
      && element.props.type === 'text'
      && element.props.placeholder === 'wss://relay.example.com/ws/connector',
  )

/** 等异步动作（保存 → 轮询真值）把 state 写完。 */
const settle = (): Promise<void> => new Promise((resolve) => setTimeout(resolve, 10))

/** 把 `client.js` 装起来，交出「渲染函数」与「它注册的 locale 字典」。 */
function loadClient(fetchImpl?: (url: string, init?: unknown) => unknown) {
  const source = readFileSync(CLIENT_PATH, 'utf8')
  let loaded: { factory: (require: (id: string) => unknown) => { apply: (ctx: unknown) => void } } | null = null
  const window = { __ModuleLoader__: { load: (mod: typeof loaded) => { loaded = mod } } }
  // `client.js` 只在 `askConfirm` 里碰 `document.activeElement`，桩一个就够。
  // **addEventListener 也要桩**：ConnectorPanel 的 Esc 关闭挂在 document 上。
  ;(globalThis as { document?: unknown }).document = {
    activeElement: null,
    addEventListener: () => {},
    removeEventListener: () => {},
  }
  // 首渲染的 effect 会拉 status 与 /transport；这里回一份和 `DEVICES` 一致的。
  //
  // **应答桩统一补 `text()`**：`client.js` 的 `jsonOf` 先读 `text()` 再 `JSON.parse`
  // （这样才能在管理面没挂时把 `not found` 说成人话）。真 `Response` 两个都有；
  // 这里的桩只写了 `json`，所以在这一处补 —— 而不是让产品代码去兼容测试桩的形状。
  const baseFetch = fetchImpl ?? defaultFetch()
  ;(globalThis as { fetch?: unknown }).fetch = async (
    url: string,
    init?: unknown,
  ) => {
    const response = (await baseFetch(url, init)) as {
      text?: unknown
      json?: () => Promise<unknown>
    }
    if (typeof response.text === 'function' || typeof response.json !== 'function') {
      return response
    }
    return {
      ...response,
      text: async () => JSON.stringify(await response.json!()),
    }
  }
  new Function('window', source)(window)
  assert.ok(loaded !== null, 'client.js 必须调用 window.__ModuleLoader__.load')

  const react = makeReact()
  // `react-dom` 是平台基线外部（`client/web/src/platform.ts:9`）；桩的
  // `createPortal` 原样返回节点 —— 测试只验树，不验证挂载点。
  const reactDom = { createPortal: (node: unknown) => node }
  let registered: { zh: Record<string, string>; en: Record<string, string> } | null = null
  const panels: Array<(props: Record<string, unknown>) => unknown> = []
  const registrations: Array<{
    slot: string | null
    def: Record<string, unknown>
    component: (props: Record<string, unknown>) => unknown
  }> = []
  let currentSlot: string | null = null
  let layoutSelects: Array<string | null> = []
  const module = (loaded as unknown as {
    factory: (require: (id: string) => unknown) => {
      apply: (ctx: unknown) => void
    }
  }).factory((id: string) => (id === 'react-dom' ? reactDom : react))
  module.apply({
    effect: (fn: () => unknown) => fn(),
    locale: { register: (_ns: string, dict: { zh: Record<string, string>; en: Record<string, string> }) => { registered = dict } },
    layout: { selectPanel: (id: string | null) => { layoutSelects.push(id) } },
    slots: {
      // `inject(slot, factory)` 的语义是"在这个 slot 上注册"，所以要把 factory 调起来。
      inject: (slot: string, factory: () => unknown) => {
        currentSlot = slot
        try { return factory() } finally { currentSlot = null }
      },
      register: (def: unknown, component: (props: Record<string, unknown>) => unknown) => {
        registrations.push({ slot: currentSlot, def: def as Record<string, unknown>, component })
        panels.push(component)
      },
    },
  })
  assert.ok(registered !== null, '必须注册 locale 字典')
  // 三个注册：侧边栏图标 + main 兜底 + shell.overlay 弹框宿主。顺序即注册顺序。
  assert.equal(panels.length, 3, '必须注册侧边栏条目、main 兜底与 shell.overlay 弹框')
  return {
    react,
    dict: registered as unknown as { zh: Record<string, string>; en: Record<string, string> },
    panel: panels[1] as unknown as (props: Record<string, unknown>) => unknown,
    icon: panels[0] as unknown as (props: Record<string, unknown>) => unknown,
    overlay: panels[2] as unknown as (props: Record<string, unknown>) => unknown,
    registrations,
    layoutSelects,
  }
}

/** 挂载面板：首渲染 → 等 status 落进 state → 再渲染一遍拿到有数据的那棵树。 */
async function mountPanel(extra: Record<string, unknown> = {}, fetchImpl?: (url: string, init?: unknown) => unknown) {
  const loaded = loadClient(fetchImpl)
  const t = translate(loaded.dict.zh)
  const props = { view: 'page', t, ...extra }
  loaded.react.fresh(loaded.panel, props)
  await flush()
  const tree = loaded.react.render(loaded.panel, props)
  return { ...loaded, props, tree, t }
}

/** `t(key, params)` 的最小实现：DSH 的 `Translate`（`ui-slots/src/index.ts:54`）。 */
const translate = (dict: Record<string, string>) => (key: string, params?: Record<string, unknown>): string => {
  const template = dict[key]
  assert.ok(template !== undefined, `locale 里没有键 ${key} —— 界面上会显示 undefined`)
  return template.replace(/\{(\w+)\}/g, (match, name: string) => String(params?.[name] ?? match))
}

/**
 * 切到「连接设置」标签页后重渲染。
 *
 * 2026-12-08 起一级面板分成「概览 / 连接设置」两页：
 * **连接配置的字段只在后一页**（以前它们和扫码、设备表堆在同一列里）。
 * 按**可见文字**点那枚 tab —— 标签页被删掉或改名，这里立刻红。
 */
async function mountSettings(
  extra: Record<string, unknown> = {},
  fetchImpl?: (url: string, init?: unknown) => unknown,
) {
  const mounted = await mountPanel(extra, fetchImpl)
  const tab = buttonWith(mounted.tree, '连接设置')
  assert.ok(tab !== undefined, '一级面板必须有「连接设置」标签页')
  ;(tab.props.onClick as () => void)()
  const tree = mounted.react.render(mounted.panel, mounted.props)
  return { ...mounted, tree }
}

/**
 * 展开「高级网络设置」（通道真值与上报地址都在里面，默认折叠）。
 *
 * 报错要能指出是"没展开"还是"内容错了"：前者是测试写法问题，后者才是回归。
 */
function openAdvanced(mounted: { react: ReturnType<typeof makeReact>; panel: (p: Record<string, unknown>) => unknown; props: Record<string, unknown>; tree: unknown }): unknown {
  const toggle = flatten(mounted.tree).find(
    (element) => element.type === 'button' && /^高级网络设置/.test(textOf(element.props.children)),
  )
  assert.ok(toggle !== undefined, '「连接设置」页必须有「高级网络设置」折叠入口')
  ;(toggle.props.onClick as () => void)()
  return mounted.react.render(mounted.panel, mounted.props)
}

test('locale：zh 与 en 的键集合相同（少一个键界面上就是一段 undefined）', () => {
  const { dict } = loadClient()
  const zh = Object.keys(dict.zh).sort()
  const en = Object.keys(dict.en).sort()
  assert.deepEqual(zh, en, '两份字典必须同步 —— 漏一个键，那半边界面显示 undefined')
  // 空串不是文案：占位键会静默变成"什么都没有"。
  for (const key of zh) {
    assert.notEqual(dict.zh[key], '', `zh.${key} 不能是空串`)
    assert.notEqual(dict.en[key], '', `en.${key} 不能是空串`)
  }
})

test('源码里没有 window.confirm，也没有按离线批量清（事故的两个入口）', () => {
  const source = readFileSync(CLIENT_PATH, 'utf8')
  // **先剥注释再扫**：文件头有大段解释"为什么不用 window.confirm"的注释，
  // 直接按文本扫会把注释里的词当成代码。
  const code = source.replace(/\/\*[\s\S]*?\*\//g, ' ').replace(/\/\/[^\n]*/g, ' ')
  assert.doesNotMatch(code, /window\.confirm/, '破坏性操作必须走页面内对话框（2026-10-15 事故）')
  assert.doesNotMatch(code, /scope:\s*'offline'/, '按当前离线批量硬删已删：它命中"暂时离线但还在用"的设备')
  assert.doesNotMatch(code, /allOffline/, 'revokeAllOffline 端点已删，不许有调用者')
  assert.doesNotMatch(code, /cleanOffline/, '没有"清掉当前离线"这个按钮')
})

test('版本：打开面板就显示本机版本；最新版仍要手动查', async () => {
  let updateCalls = 0
  const base = defaultFetch()
  const fetchImpl = async (url: string, init?: unknown) => {
    if (String(url).includes('/update')) {
      updateCalls += 1
      return {
        ok: true,
        status: 200,
        json: async () => ({
          current: '0.1.21',
          latest: '0.1.21',
          hasUpdate: false,
          url: null,
          checkedAt: 1,
        }),
      }
    }
    return base(url)
  }
  const mounted = await mountPanel({}, fetchImpl)
  assert.equal(updateCalls, 0, '打开面板不该联网查 npm —— 本机版本来自 status')
  const before = allText(mounted.tree)
  assert.match(before, /0\.1\.21/, '卡头必须直接显示本机版本，而不是 —')
  assert.ok(
    before.includes(mounted.t('versionIntro')),
    '没查过更新时要说清"这是本机版本，点一下才查最新版"',
  )

  const check = buttonWith(mounted.tree, mounted.t('versionCheck'))
  assert.ok(check !== undefined, '必须有「检查更新」按钮')
  ;(check.props.onClick as () => void)()
  await settle()
  const after = mounted.react.render(mounted.panel, mounted.props)
  assert.equal(updateCalls, 1, '点一下才发一次 /update')
  assert.ok(allText(after).includes(mounted.t('versionUpToDate')), '查完要把结论留在卡片上')
})

test('面板：每行的动作按钮与状态词对上新行为', async () => {
  const { tree } = await mountPanel()

  const text = allText(tree)
  // 状态词说清"此刻连接"，不是"这台设备在不在跑"（presence 是内存态，重启即空）。
  assert.match(text, /已连接/, '在线的行显示"已连接"')
  assert.match(text, /未连接/, '离线未停用的行显示"未连接"')
  assert.match(text, /已停用/, '停用的行显示"已停用"')
  assert.match(text, /在线连接：1/, '在线连接数单独标注，不称作手机台数')
  assert.match(text, /有效配对记录：2/, '有效设备身份行数明确标成配对记录')
  assert.match(text, /待新身份连接后替换/, '待收尾的旧身份行有可见状态')
  assert.match(text, /我的手机 · aa1111/, '设备名带稳定安装码后缀')
  assert.match(text, /我的手机 · bb2222/, '同名默认手机安装可区分')
  // 列语义：最近答话（只有答过审批/提问才有）与此刻连接（presence）。
  assert.match(text, /最近答话/)
  assert.match(text, /此刻连接/)
  assert.match(text, /还没答过话/, '没答过话要这么说，而不是"从未交互"')
  // 设备短码：同一台手机重扫会得到新行，靠短码认出"手里这台"。
  assert.match(text, /短码 AAAAAA/, '每行带稳定设备码短码')
  assert.match(text, /正常覆盖升级和重配不变/)
  // 已停用默认折叠，有一行展开入口。
  assert.match(text, /已停用记录 1 条 · 展开/)

  // 未停用的行（在线的我那台）：**停用 + 删除**。
  // 「删除」在活跃行上也给（用户原话："连接的都不能删除？我想删除咋办？"）；
  // 点下去是"先停用（拿到终态）再删记录"两步，顺序由 `removeActive` 保证。
  const rows = bodyRows(tree)
  assert.equal(rows.length, 2, '默认只显示未停用的两行')
  const pendingRow = rows.find((row) => row.props['data-device-row'] === 'dev-idle')
  const pendingMarker = flatten(pendingRow).find((element) => element.props['data-replacement-pending'] === 'true')
  assert.ok(pendingMarker !== undefined, '仅待新身份上线收尾的旧行带替换标记')
  const currentRow = rows.find((row) => row.props['data-device-row'] === 'dev-live')
  assert.equal(
    flatten(currentRow).some((element) => element.props['data-replacement-pending'] === 'true'),
    false,
    '当前新身份不带旧行替换标记',
  )
  const liveRow = rows[0] as Element
  assert.equal(buttonWith(liveRow, '停用') !== undefined, true, '未停用的行有「停用」')
  assert.equal(buttonWith(liveRow, '删除') !== undefined, true, '未停用的行也有「删除」')
  assert.equal(buttonWith(liveRow, '启用'), undefined, '未停用的行不该有「启用」')

  // 按状态清只剩两种，且**没有"清掉当前离线"**。
  assert.equal(buttonWith(tree, '清掉已停用记录（1）') !== undefined, true)
  assert.equal(buttonWith(tree, '清空全部记录（3）') !== undefined, true)
  assert.equal(
    flatten(tree).some((element) => element.type === 'button' && /当前离线/.test(textOf(element.props.children))),
    false,
    '没有"清掉当前离线"这个按钮',
  )
  // 行首有勾选框（多选入口）。按**行**数：整棵树还含「连接」卡的两个勾选框。
  assert.equal(bodyRows(tree).flatMap((row) => inputsOf(row)).length, 2, '每行行首一个勾选框')
  // 对话框没开时页面上不该有它。
  assert.equal(buttonWith(tree, '取消'), undefined, '没开确认框时不出现「取消」')
})

test('面板：勾选后出现浮现操作栏，不改变行本身', async () => {
  const { react, panel, props, tree } = await mountPanel()
  assert.equal(buttonWith(tree, '停用所选'), undefined, '没勾选时不出现操作栏')

  // 勾第一行的 checkbox（那台在线的我的手机）。**按行取**，不数整棵树。
  const checkbox = inputsOf(bodyRows(tree)[0] as Element)[0]
  assert.ok(checkbox !== undefined, '每行行首有一个勾选框')
  ;(checkbox.props.onChange as () => void)()

  const after = react.render(panel, props)
  const text = allText(after)
  assert.match(text, /已选 1 条记录/, '浮现栏显示选中的记录数')
  assert.equal(buttonWith(after, '停用所选') !== undefined, true, '浮现栏的动作是「停用所选」，不是删除')
  assert.equal(buttonWith(after, '取消') !== undefined, true, '浮现栏有「取消」')
  // **行本身没变**：还是那两个按钮，没有被勾选框挤掉。
  const rows = bodyRows(after)
  assert.equal(buttonWith(rows[0] as Element, '停用') !== undefined, true, '勾选不改变行级按钮')
  assert.equal(buttonWith(rows[0] as Element, '删除') !== undefined, true, '行级「删除」一直在')
})

test('对话框：停用的后果写明"现在就断开 + 下次重连失败"，确认键是「停用」', async () => {
  const { react, panel, props, tree } = await mountPanel()

  const disable = buttonWith(bodyRows(tree)[0] as Element, '停用')
  assert.ok(disable !== undefined)
  ;(disable.props.onClick as () => void)()

  const shown = react.render(panel, props)
  assert.match(allText(shown), /停用「我的手机 · aa1111」？/, '标题带能区分安装的设备名')
  assert.match(
    allText(shown),
    /那台手机现在就会断开,下次重连也会失败,需要重新配对才能恢复。记录仍会保留。/,
    '后果必须逐字对上新行为：停用是立刻断开的软动作（可解禁、记录仍保留）',
  )
  assert.equal(buttonWith(shown, '停用') !== undefined, true, '确认键是「停用」')
  assert.equal(buttonWith(shown, '取消') !== undefined, true, '有取消')
})

test('对话框：**还在用的那行也能删**（一步里先停用再删除）', async () => {
  const { react, panel, props, tree } = await mountPanel()

  // 用户原话："连接的都不能删除？我想删除咋办？" —— 活跃行必须给删除键。
  const activeRow = bodyRows(tree)[1] as Element
  const removeButton = buttonWith(activeRow, '删除')
  assert.ok(removeButton !== undefined, '活跃行有「删除」')
  ;(removeButton.props.onClick as () => void)()

  const dialog = allText(react.render(panel, props))
  assert.match(dialog, /删除「我的手机 · bb2222」？它现在还在用。/)
  assert.match(
    dialog,
    /会先停用它（立刻下线、拿到终态），再抹掉这条记录。那台手机必须重新扫码配对。/,
    '后果句说清两步：先停用（拿终态）再删记录',
  )
})

test('对话框：已停用的行删除，后果句是"那台手机需要重新配对"', async () => {
  const { react, panel, props, tree } = await mountPanel()

  // 展开「已停用」，那一行也有删除键 —— 按**名字**挑，因为活跃行现在也有删除。
  ;(buttonWith(tree, '已停用记录 1 条 · 展开')?.props.onClick as () => void)()
  const shown = react.render(panel, props)
  const revokedRow = bodyRows(shown).find(
    (row) => textOf(row).includes('旧手机') && buttonWith(row, '删除') !== undefined,
  )
  assert.ok(revokedRow !== undefined, '已停用的行有「删除」')
  ;(buttonWith(revokedRow, '删除')?.props.onClick as () => void)()

  const dialog = allText(react.render(panel, props))
  assert.match(dialog, /删除「旧手机」？/)
  assert.match(dialog, /那台手机需要重新配对。/)
})

// ---- 2026-10-17：侧边栏弹框 + 传输方式分开关 + 配对时间列 ----

test('注册：侧边栏条目 + shell.overlay 弹框 + main 兜底，都走标准槽', async () => {
  const source = readFileSync(CLIENT_PATH, 'utf8')
  const code = source.replace(/\/\*[\s\S]*?\*\//g, ' ').replace(/\/\/[^\n]*/g, ' ')
  assert.match(code, /slots\.inject\('sidebar\.panellist'/, '侧边栏条目走标准列表槽')
  assert.match(code, /slots\.inject\('main'/, 'main 兜底走标准 keyed 槽')
  assert.match(code, /slots\.inject\('shell\.overlay'/, '弹框叠层走 root 级 shell.overlay 槽')
  assert.match(code, /order:\s*5/, 'order 5：插件(0)之下、自动化任务(10)之上')
  // 侧边栏行点击必须在捕获阶段拦下 `selectPanel`：弹框不改主面板，会话不卸载。
  assert.match(code, /addEventListener\('click', onClick, true\)/, '侧边栏行点击在捕获阶段被接管')
  assert.doesNotMatch(code, /plugins\.bundle\.config/, '插件页那张卡已撤（用户明确不要那个入口）')

  const loaded = loadClient()
  assert.deepEqual(
    loaded.registrations.map((row) => row.slot),
    ['sidebar.panellist', 'main', 'shell.overlay'],
    '三个注册槽：侧边栏条目 / main 兜底 / shell.overlay 弹框',
  )
  assert.equal(loaded.registrations[0]?.def['order'], 5, '侧边栏条目 order 5')
  assert.equal(loaded.registrations[2]?.def['id'], 'dsh-mobile.dialog', '叠层宿主用独立 id 注册进 shell.overlay')
})

test('弹框（main 兜底）：role=dialog + 关闭键走 selectPanel(null)（标准"回会话视图"）', async () => {
  const selects: Array<string | null> = []
  const close = () => selects.push(null)
  const { react, panel, props, tree } = await mountPanel({ close })

  const box = flatten(tree).find((element) => element.props['role'] === 'dialog')
  assert.ok(box !== undefined, '主面板渲染成弹框（role=dialog）')
  assert.equal(box?.props['aria-modal'], true)
  assert.equal(buttonWith(tree, '关闭') !== undefined, true, '有关闭键')

  const closeButton = buttonWith(tree, '关闭') as Element
  ;(closeButton.props.onClick as () => void)()
  assert.deepEqual(selects, [null], '关闭 = 调注入的 close（装配层接 selectPanel(null)），不自己造导航')
  // 渲染不炸（桩的 portal 原样返回）。
  assert.ok(allText(react.render(panel, props)).length > 0)
})

// ---- 传输面：**只读**（2026-12-08 起起停由「连接模式」一处决定）----

test('传输方式：每个通道一行状态，行来自 GET /transport（不写死通道 id），且没有启停键', async () => {
  const mounted = await mountSettings()
  const tree = openAdvanced(mounted) as Element
  const text = allText(tree)
  // 两条通道各一行：标签 + 状态 + 详情。**没有按钮** ——
  // 起停由连接模式决定，这里只回答"它到底跑没跑、为什么没跑"。
  assert.match(text, /中转拨号/)
  assert.match(text, /直连监听/)
  for (const label of ['启动', '停止', '全部启动', '全部停止']) {
    assert.equal(buttonWith(tree, label), undefined, `「${label}」不该再出现：运行时启停已收进连接模式`)
  }
})

test('传输方式：电脑侧说停了，那一行说清"是谁关的"（没有「启动」键）', async () => {
  const stopped = [
    { id: 'relay', label: '中转拨号', running: false, detail: '按连接模式「仅局域网」不拨中转' },
    { id: 'direct', label: '直连监听', running: false, detail: '直连已停用（listenPort: 0）' },
  ]
  const mounted = await mountSettings({}, defaultFetch(stopped))
  const tree = openAdvanced(mounted) as Element
  const text = allText(tree)
  assert.match(text, /按连接模式「仅局域网」不拨中转/, '被模式关掉的通道要说模式，不是"未运行"')
  assert.match(text, /直连监听[\s\S]*直连已停用/, '停用的通道说清"是谁关的"，不是"没配"')
  assert.equal(buttonWith(tree, '启动'), undefined, '界面不再提供运行时启停')
})

test('传输方式：高级区不再发任何 /transport 起停请求（只拉读面）', async () => {
  // 反向断言：以前点一下会 POST /transport/{id}/stop。现在既没有那个按钮，
  // 也不该有任何代码路径能发出它 —— 否则界面又有了第二条改运行态的路。
  const seen: string[] = []
  const mounted = await mountSettings({}, async (url: string, init?: unknown) => {
    const method = (init as { method?: string } | undefined)?.method ?? 'GET'
    seen.push(`${method} ${String(url)}`)
    return defaultFetch()(url)
  })
  openAdvanced(mounted)
  const writes = seen.filter((entry) => entry.startsWith('POST') && entry.includes('/transport'))
  assert.deepEqual(writes, [], '面板不该再起停通道')
  assert.ok(seen.some((entry) => entry.includes('GET') && entry.includes('/transport')), '读面照旧')
})

test('传输方式：加第三种方式不改 UI 形状（三个通道渲染三行，仍无按钮）', async () => {
  const three = [...CHANNELS, { id: 'tailscale', label: 'Tailscale', running: false, detail: '未配置' }]
  const mounted = await mountSettings({}, defaultFetch(three))
  const tree = openAdvanced(mounted) as Element
  assert.match(allText(tree), /Tailscale/)
  assert.equal(buttonWith(tree, '启动'), undefined)
  assert.equal(buttonWith(tree, '停止'), undefined)
})

test('传输方式：启动失败带原因显示在面板顶部（端口被占）', async () => {
  // 起停不再由面板发起，但"通道为什么没跑"仍然要能看见 —— 那句话来自
  // 电脑侧的 `detail`（端口被占就写在里面），不是面板自己的文案。
  const mounted = await mountSettings({}, defaultFetch([
    { id: 'relay', label: '中转拨号', running: true, detail: 'ws://127.0.0.1:8787/ws/connector' },
    { id: 'direct', label: '直连监听', running: false, detail: 'listen EADDRINUSE: address already in use 8790' },
  ]))
  const text = allText(openAdvanced(mounted) as Element)
  assert.match(text, /listen EADDRINUSE/, '端口被占要能被看见，且带原话')
})

test('设备卡包含「配对于」绝对时间：同一台手机扫几次码就有几张卡，按配对时间认出一条', async () => {
  const { tree } = await mountPanel()
  const firstRow = bodyRows(tree)[0] as Element
  const pairedNode = flatten(firstRow).find((element) => element.props['data-paired-at'] === 'true')
  const pairedText = textOf(pairedNode)
  assert.match(pairedText, /配对于/, '设备卡含「配对于」标签')
  assert.notEqual(pairedText.replace('配对于', '').trim(), '', '配对于有内容')
  assert.notEqual(pairedText.replace('配对于', '').trim(), '—', '配对于不是占位符')
  assert.match(pairedText, /\d/, '配对于渲染出可读的绝对时间')
})

test('对话框：停用所选（不是删除）—— 多选的动作只会让手机失联、记录仍保留', async () => {
  const { react, panel, props, tree } = await mountPanel()
  // 两行都勾：一台在线、一台离线。**每勾一下都要重渲染、并且重新取那一行的
  // checkbox** —— `onChange` 闭包捕获的是当次渲染的 `selected`，沿用旧树上的控件
  // 会互相覆盖（真 React 在两次事件之间会重渲染；这是桩，得手动补上那两步）。
  let current: unknown = tree
  for (let row = 0; row < 2; row += 1) {
    const checkbox = inputsOf(bodyRows(current)[row] as Element)[0]
    assert.ok(checkbox !== undefined, `第 ${row} 行应有勾选框`)
    ;(checkbox.props.onChange as () => void)()
    current = react.render(panel, props)
  }
  const picked = current
  const disableSelected = buttonWith(picked, '停用所选')
  assert.ok(disableSelected !== undefined)
  ;(disableSelected.props.onClick as () => void)()

  const dialog = allText(react.render(panel, props))
  assert.match(dialog, /停用所选的 2 条记录？/)
  // 与单台停用同一句后果：**现在**就断开、之后失联要重新配对、记录仍保留。
  assert.match(dialog, /那台手机现在就会断开,下次重连也会失败,需要重新配对才能恢复。记录仍会保留。/)
  // 多选的动作仍是**停用**：这条框里不出现"先停用再删除"那句（那是单台删除才有的）。
  assert.doesNotMatch(dialog, /会先停用它/, '多选的动作不是删除')
})

test('对话框：按状态清的后果句必带"那几台手机需要重新配对"，全部还要带跳过数', async () => {
  const { react, panel, props, tree } = await mountPanel()

  const cleanRevoked = buttonWith(tree, '清掉已停用记录（1）')
  assert.ok(cleanRevoked !== undefined)
  ;(cleanRevoked.props.onClick as () => void)()
  let dialog = allText(react.render(panel, props))
  assert.match(dialog, /删除已停用的 1 条记录？/, '标题带记录数量')
  assert.match(dialog, /对应手机需要重新配对。/)

  const clearAll = buttonWith(react.render(panel, props), '清空全部记录（3）')
  assert.ok(clearAll !== undefined)
  ;(clearAll.props.onClick as () => void)()
  dialog = allText(react.render(panel, props))
  assert.match(dialog, /删除全部 3 条记录？/)
  assert.match(dialog, /在线连接 1 条会跳过。对应手机需要重新配对。/)
})

test('两个遮罩都用 fixed：主面板 + **确认对话框**（后者挂 body 后滚动也不会被裁）', async () => {
  const { react, panel, props, tree } = await mountPanel()
  // 2026-10-17 迁到侧边栏弹框后，定位基准从"插件页卡片"换成"主面板"——
  // 主面板是 `main` keyed 槽的根级区域，`createPortal` 挂到 body，
  // 没有带 transform 的祖先，fixed 因此安全且能盖住整页。
  assert.equal(positionOf(tree as Element), 'fixed', '主面板遮罩 fixed：盖住整页')

  const disable = buttonWith(bodyRows(tree)[0] as Element, '停用')
  assert.ok(disable !== undefined)
  ;(disable.props.onClick as () => void)()
  const shown = react.render(panel, props)
  // **确认对话框也是 fixed**：早先它 absolute 于面板自己的 `.wrap`，清单很长时
  // 会钉在内容顶部 —— 用户滚到下面点「停用」，框出现在看不见的地方
  // （"居然弹框在上面都被遮挡了？不是屏幕居中？？"）。
  const positions = flatten(shown).map((element) => positionOf(element))
  assert.ok(positions.includes('fixed'), '确认对话框遮罩 fixed')
  assert.equal(positions.includes('absolute'), false, '不再有 absolute 遮罩')
})

test('失败必须带原因显示在面板顶部（照 DSH `停用失败：{reason}`）', async () => {
  // status 与 /transport 照常成功，**写端点**回 400 + 原话；界面必须把它显示出来，
  // 而不是静默什么都不做。
  const failing = async (url: string) => {
    const path = String(url)
    if (path.endsWith('/api/dsh-mobile/status')) {
      return { ok: true, status: 200, json: async () => ({ relayUrl: 'ws://127.0.0.1:8787/ws/connector', devices: DEVICES }) }
    }
    if (path.endsWith('/api/dsh-mobile/transport')) {
      return { ok: true, status: 200, json: async () => ({ channels: CHANNELS }) }
    }
    return { ok: false, status: 400, json: async () => ({ ok: false, error: '名册上报失败：中转不应答' }) }
  }
  const { react, panel, props, tree } = await mountPanel({}, failing)

  const disable = buttonWith(bodyRows(tree)[0] as Element, '停用')
  assert.ok(disable !== undefined)
  ;(disable.props.onClick as () => void)()
  const shown = react.render(panel, props)
  const dialog = dialogOf(shown)
  assert.ok(dialog !== undefined, '点「停用」应当弹出页面内对话框')
  const confirmButton = buttonWith(dialog, '停用')
  assert.ok(confirmButton !== undefined, '对话框里的确认键是「停用」')
  ;(confirmButton.props.onClick as () => void)()
  // 确认键跑起来是 async，等它落定。
  await flush()

  // **只从一棵树断言**：桩的 `useEffect` 每遍渲染都重跑（生产的 deps 稳定、
  // 只跑一次），多渲染一遍会让 refresh 的 `setError('')` 赶上来了 —— 那是桩的
  // 保真度问题，不是产品的。生产里写失败后没有 state 变化会触发重拉。
  const after = react.render(panel, props)
  assert.match(allText(after), /停用失败：名册上报失败：中转不应答/, '失败要带原因，且要能被看见')
  // 对话框已经关掉：跑起来之后不该还挂着一层遮罩。
  assert.equal(dialogOf(after), undefined, '跑起来就关框')
})

// ---------------------------------------------------------------------------
// 「连接」卡（2026-10-29）
//
// 这一组钉的是**界面侧的三个判据**：令牌值永不下发、保存只发真的变了的键、
// 冲突后回到电脑侧的事实。字段校验与写入语义在 `admin-connection.test.ts`。
// ---------------------------------------------------------------------------

test('连接卡：模式 / 地址 / 令牌 / 直连端口都在，令牌只显示"已设置"', async () => {
  const { tree } = await mountSettings()
  const text = allText(tree)
  assert.match(text, /连接/)
  assert.match(text, /中转/)
  assert.match(text, /已连接/)
  assert.match(text, /地址/)
  assert.match(text, /允许公网明文 ws:\/\//)
  assert.match(text, /令牌/)
  assert.match(text, /已设置/)
  assert.doesNotMatch(text, /凭据引用/)
  assert.match(text, /直连端口/)
  // **连接模式是唯一的"走哪条路"开关**：三档都在，且没有「停用直连」那种第二套开关。
  assert.match(text, /连接模式/)
  for (const label of ['自动（推荐）', '仅局域网', '仅中转']) {
    assert.ok(text.includes(label), `三档模式都要在：缺「${label}」`)
  }
  assert.doesNotMatch(text, /停用直连/, '「停用直连」已删除：那个意图现在由模式表达')
  // 新装本机标识是随机值；中转「添加我的电脑」要填它，面板必须显示出来。
  assert.match(text, /本机标识/)
  assert.match(text, /pc-test-connector/)

  // 地址框预填服务端真值；令牌框是 password 且**空**（值永不过线）。
  assert.equal(addressInput(tree)?.props.value, 'ws://127.0.0.1:8787/ws/connector')
  const token = inputOfType(tree, 'password')
  assert.ok(token !== undefined, '令牌输入框必须存在')
  assert.equal(token.props.value, '', '令牌值永不下发，输入框只能是空的')
  assert.equal(inputOfType(tree, 'number')?.props.value, '8790')
  // 默认档是「自动」，那一档的 radio 要处于选中态。
  const radios = flatten(tree).filter((element) => element.type === 'input' && element.props.type === 'radio')
  assert.equal(radios.length, 3, '三档模式三枚 radio')
  assert.equal(radios.filter((radio) => radio.props.checked === true).length, 1, '恰好一档被选中')
})

test('连接卡：改地址后保存，body 里只有地址那一格（不发默认值、不发令牌）', async () => {
  const calls: Array<{ url: string; method: string; body: unknown }> = []
  const fetchImpl = async (url: string, rawInit?: unknown) => {
    const init = rawInit as { method?: string; body?: string } | undefined
    calls.push({ url: String(url), method: init?.method ?? 'GET', body: init?.body })
    if (String(url).includes('/connection')) {
      if (init?.method === 'POST') {
        const parsed = JSON.parse(String(init.body)) as { relayUrl?: string }
        return {
          ok: true,
          status: 200,
          json: async () => ({
            ok: true,
            applied: ['relayUrl'],
            tokenApplied: 'none',
            view: { ...CONNECTION_VIEW, revision: 1, value: { ...CONNECTION_VIEW.value, relayUrl: parsed.relayUrl } },
          }),
        }
      }
      return { ok: true, status: 200, json: async () => CONNECTION_VIEW }
    }
    return defaultFetch()(url)
  }
  const { react, panel, props, tree } = await mountSettings({}, fetchImpl)
  const address = addressInput(tree)
  assert.ok(address !== undefined)
  ;(address.props.onChange as (event: unknown) => void)({ target: { value: 'wss://relay2.example.com/ws/connector' } })

  const save = buttonWith(react.render(panel, props), '保存')
  assert.ok(save !== undefined)
  ;(save.props.onClick as () => void)()
  await settle()

  const post = calls.find((call) => call.method === 'POST' && call.url.includes('/connection'))
  assert.ok(post !== undefined, '保存必须打 POST /connection')
  const body = JSON.parse(String(post.body)) as Record<string, unknown>
  assert.equal(body['relayUrl'], 'wss://relay2.example.com/ws/connector')
  assert.equal(body['allowInsecurePublic'], undefined, '没改的开关不进 body')
  assert.equal(body['listenPort'], undefined, '没改的端口不进 body')
  assert.equal(body['connectionMode'], undefined, '没改的模式不进 body')
  assert.equal(body['token'], undefined, '令牌留空 = 不改')
  assert.equal(body['revision'], CONNECTION_VIEW.revision, '乐观锁要带上次读到的 revision')
})

test('连接卡：409 冲突时把服务端的最新值填回来，并在卡顶说明原因', async () => {
  const stale = {
    ...CONNECTION_VIEW,
    revision: 7,
    value: { ...CONNECTION_VIEW.value, relayUrl: 'wss://elsewhere.example/ws/connector' },
  }
  const fetchImpl = async (url: string, rawInit?: unknown) => {
    const init = rawInit as { method?: string } | undefined
    if (String(url).includes('/connection')) {
      if (init?.method === 'POST') {
        return {
          ok: false,
          status: 409,
          json: async () => ({
            ok: false,
            conflict: true,
            error: '配置在别处被改过（另开的页面，或直接改了 cordis.patch.yml）',
            view: stale,
          }),
        }
      }
      return { ok: true, status: 200, json: async () => CONNECTION_VIEW }
    }
    return defaultFetch()(url)
  }
  const { react, panel, props, tree } = await mountSettings({}, fetchImpl)
  const address = addressInput(tree)
  assert.ok(address !== undefined)
  ;(address.props.onChange as (event: unknown) => void)({ target: { value: 'wss://relay2.example.com/ws/connector' } })

  const save = buttonWith(react.render(panel, props), '保存')
  assert.ok(save !== undefined)
  ;(save.props.onClick as () => void)()
  await settle()

  const after = react.render(panel, props)
  assert.match(allText(after), /配置在别处被改过/)
  assert.equal(addressInput(after)?.props.value, 'wss://elsewhere.example/ws/connector',
    '冲突后界面回到电脑侧的事实，而不是停在用户那一版')
})

test('端口 0（旧配置）：显示成空框；选「自动」时保存被本层拦住并说清原因', async () => {
  // 0 是加模式之前"不监听"的写法。那一格现在只表示端口，所以摆一个 0 在框里
  // 会让人以为填好了 —— 显示成空，并在保存时拦住。
  const view = { ...CONNECTION_VIEW, value: { ...CONNECTION_VIEW.value, listenPort: 0 } }
  const fetchImpl = async (url: string) => String(url).includes('/connection')
    ? { ok: true, status: 200, json: async () => view }
    : defaultFetch()(url)
  const { react, panel, props, tree } = await mountSettings({}, fetchImpl)
  assert.equal(inputOfType(tree, 'number')?.props.value, '', '0 不显示成 0，而是空框')

  const save = buttonWith(tree, '保存')
  assert.ok(save !== undefined)
  ;(save.props.onClick as () => void)()
  await settle()
  assert.match(allText(react.render(panel, props)), /要填一个直连端口/)
})

test('端口框：模式是「仅中转」时禁用（那一格不生效），换回自动后可用', async () => {
  const view = { ...CONNECTION_VIEW, value: { ...CONNECTION_VIEW.value, connectionMode: 'relay' } }
  const fetchImpl = async (url: string) => String(url).includes('/connection')
    ? { ok: true, status: 200, json: async () => view }
    : defaultFetch()(url)
  const { react, panel, props, tree } = await mountSettings({}, fetchImpl)
  assert.equal(inputOfType(tree, 'number')?.props.disabled, true, '仅中转时端口不生效，因此禁用')

  // 点「自动」那一档 ⇒ 端口框重新可编辑。
  const autoRadio = flatten(tree).find(
    (element) => element.type === 'input' && element.props.type === 'radio' && element.props.value === 'auto',
  )
  assert.ok(autoRadio !== undefined, '「自动」那一档必须在')
  ;(autoRadio.props.onChange as () => void)()
  const after = react.render(panel, props)
  assert.equal(inputOfType(after, 'number')?.props.disabled, false, '自动模式下端口可编辑')
})

test('连接卡：清除令牌走页面内确认，后果句写明"要在服务器重签"，确认后发 op=clear', async () => {
  const calls: unknown[] = []
  const fetchImpl = async (url: string, rawInit?: unknown) => {
    const init = rawInit as { method?: string; body?: string } | undefined
    if (String(url).includes('/connection')) {
      if (init?.method === 'POST') {
        calls.push(JSON.parse(String(init.body)))
        return {
          ok: true,
          status: 200,
          json: async () => ({
            ok: true,
            applied: [],
            tokenApplied: 'clear',
            view: { ...CONNECTION_VIEW, token: { configured: false, writable: true } },
          }),
        }
      }
      return { ok: true, status: 200, json: async () => CONNECTION_VIEW }
    }
    return defaultFetch()(url)
  }
  const { react, panel, props, tree } = await mountSettings({}, fetchImpl)
  const clear = buttonWith(tree, '清除令牌')
  assert.ok(clear !== undefined, '已设置时才有「清除令牌」')
  ;(clear.props.onClick as () => void)()

  const withDialog = react.render(panel, props)
  const dialogText = allText(dialogOf(withDialog))
  assert.match(dialogText, /清除连接器令牌？/)
  assert.match(dialogText, /重新签发令牌/, '后果句必须写清恢复路径')

  const confirm = buttonWith(dialogOf(withDialog), '清除令牌')
  assert.ok(confirm !== undefined)
  ;(confirm.props.onClick as () => void)()
  await settle()
  assert.deepEqual(calls[0], { revision: 0, token: { op: 'clear' } })
})

test('中转没配置过 ⇒ 预选「内置中转」，地址直接显示（不是空输入框）', async () => {
  // 用户在桌面 profile 里从没填过 relayUrl：旧实现把空串当"自定义"，
  // 面板上就只剩一个空输入框 —— 看起来像"内置中转地址没显示"。
  const empty = {
    ...CONNECTION_VIEW,
    value: { ...CONNECTION_VIEW.value, relayUrl: '' },
  }
  const fetchImpl = async (url: string) =>
    String(url).includes('/connection')
      ? { ok: true, status: 200, json: async () => empty }
      : defaultFetch()(url)
  const { tree } = await mountSettings({}, fetchImpl)

  const text = allText(tree)
  assert.match(
    text,
    // **不写死域名**：拿服务端常量当期望值，顺带把"两份副本是否同步"钉住
    // （2026-11-04 换中转时，此前写死域名的那一版直接红了一条）。
    new RegExp(BUILTIN_RELAY_URL.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')),
    '内置中转的地址要直接显示出来，不用用户去点一下才看得到',
  )
  assert.equal(
    addressInput(tree),
    undefined,
    '内置选中时不该有地址输入框（那是「自定义」才有的）',
  )
})

test('版本卡：点「检查更新」查到新版 ⇒ 显示版号与打开按钮', async () => {
  const fetchImpl = async (url: string) =>
    String(url).includes('/update')
      ? {
          ok: true,
          status: 200,
          json: async () => ({
            current: '0.1.8',
            latest: '0.1.9',
            hasUpdate: true,
            url: 'https://www.npmjs.com/package/dsh-mobile-connector/v/0.1.9',
            checkedAt: 1,
          }),
        }
      : defaultFetch()(url)
  const { react, panel, props, tree } = await mountPanel({}, fetchImpl)

  // 还没查：**本机版本已经显示**，说明也写明"点一下才查最新版"。
  const before = allText(tree)
  assert.match(before, /0\.1\.21/)
  assert.match(before, /点「检查更新」/)

  const check = buttonWith(tree, '检查更新')
  assert.ok(check !== undefined, '有「检查更新」')
  ;(check.props.onClick as () => void)()
  await settle()

  const after = react.render(panel, props)
  const text = allText(after)
  assert.match(text, /0\.1\.8/, '查完后显示当前版本')
  assert.match(text, /有新版本 0\.1\.9/)
  assert.equal(buttonWith(after, '打开 npm 页面') !== undefined, true, '有新版时给落地页')
})

test('上报地址：默认只显示主地址；其余在「更多地址」里，点名后才上报', async () => {
  const posts: Array<Record<string, unknown>> = []
  const WLAN = { url: 'ws://192.168.2.52:8790', label: 'WLAN 2' }
  const VMNET = { url: 'ws://192.168.40.1:8790', label: 'VMnet1' }
  const CANDIDATES = [WLAN, VMNET]
  let extra: string[] = []
  const fetchImpl = async (url: string, init?: unknown) => {
    if (!String(url).includes('/advertise')) return defaultFetch()(url)
    const method = (init as { method?: string } | undefined)?.method ?? 'GET'
    if (method === 'POST') {
      const body = JSON.parse(String((init as { body?: string }).body)) as { url: string; kind: string }
      posts.push(body)
      if (body.kind === 'extra') extra = [...extra, body.url]
      if (body.kind === 'clear') extra = extra.filter((entry) => entry !== body.url)
      return { ok: true, status: 200, json: async () => ({ ok: true }) }
    }
    return {
      ok: true,
      status: 200,
      json: async () => ({
        advertised: [
          { url: WLAN.url, label: WLAN.label, source: 'auto' },
          ...extra.map((entry) => ({ url: entry, source: 'extra' })),
        ],
        hidden: [],
        folded: CANDIDATES.filter((candidate) => candidate.url !== WLAN.url && !extra.includes(candidate.url)),
        candidates: CANDIDATES,
      }),
    }
  }
  const mounted = await mountSettings({}, fetchImpl)
  const advanced = openAdvanced(mounted) as Element
  const { react, panel, props } = mounted

  // 默认只画主地址；VMnet1 在折叠区里，不占一上来就看到的列表。
  assert.doesNotMatch(allText(advanced), /VMnet1/, '默认不上报的地址不该一打开就列出来')
  const more = buttonWith(advanced, '更多地址（1）')
  assert.ok(more !== undefined, '有折叠入口，并写明还有几条')
  ;(more.props.onClick as () => void)()
  const opened = react.render(panel, props)
  const row = flatten(opened).find((element) => {
    if (element.type !== 'div') return false
    const text = textOf(element.props.children)
    return text.includes('VMnet1') && !text.includes('WLAN 2')
      && flatten(element.props.children).some((child) => child.type === 'button')
  })
  assert.ok(row !== undefined, '展开后能看到网卡地址')
  const report = buttonWith(row.props.children, '上报')
  assert.ok(report !== undefined, '折叠区的地址给「上报」，不是「删除」')
  ;(report.props.onClick as () => void)()
  await settle()
  assert.deepEqual(posts, [{ url: VMNET.url, kind: 'extra' }])
})

test('上报地址：主地址能「删除」（= 不再上报），删掉的进「已删除」可恢复', async () => {
  const posts: Array<Record<string, unknown>> = []
  const WLAN = { url: 'ws://192.168.2.52:8790', label: 'WLAN 2' }
  const VMNET = { url: 'ws://192.168.40.1:8790', label: 'VMnet1' }
  let hidden: string[] = []
  const fetchImpl = async (url: string, init?: unknown) => {
    if (!String(url).includes('/advertise')) return defaultFetch()(url)
    const method = (init as { method?: string } | undefined)?.method ?? 'GET'
    if (method === 'POST') {
      const body = JSON.parse(String((init as { body?: string }).body)) as { url: string; kind: string }
      posts.push(body)
      if (body.kind === 'hide') hidden = [...hidden, body.url]
      if (body.kind === 'clear') hidden = hidden.filter((entry) => entry !== body.url)
      return { ok: true, status: 200, json: async () => ({ ok: true }) }
    }
    return {
      ok: true,
      status: 200,
      json: async () => ({
        advertised: hidden.includes(WLAN.url) ? [] : [{ url: WLAN.url, label: WLAN.label, source: 'auto' }],
        hidden,
        folded: [VMNET],
        candidates: [WLAN, VMNET],
      }),
    }
  }
  const mounted = await mountSettings({}, fetchImpl)
  const { react, panel, props } = mounted
  const tree = openAdvanced(mounted) as Element

  const row = flatten(tree).find((element) => {
    if (element.type !== 'div') return false
    const text = textOf(element.props.children)
    return text.includes('WLAN 2') && flatten(element.props.children).some((child) => child.type === 'button')
  })
  assert.ok(row !== undefined, '主地址那一行在')
  const remove = buttonWith(row.props.children, '删除')
  assert.ok(remove !== undefined, '主地址有「删除」')
  ;(remove.props.onClick as () => void)()
  await settle()
  assert.deepEqual(posts, [{ url: WLAN.url, kind: 'hide' }])

  const after = react.render(panel, props)
  assert.match(allText(after), /已删除 1 条 · 展开/)
  assert.doesNotMatch(allText(after), /WLAN 2/, '收起时不占列表')
})

test('连接卡：这个部署没有设置服务时只显示一句说明，不给编辑入口', async () => {
  const view = { ...CONNECTION_VIEW, capable: false, revision: undefined, token: { configured: false, writable: false } }
  const fetchImpl = async (url: string) => String(url).includes('/connection')
    ? { ok: true, status: 200, json: async () => view }
    : defaultFetch()(url)
  const { tree } = await mountSettings({}, fetchImpl)
  const text = allText(tree)
  assert.match(text, /这个部署没有设置服务/)
  assert.equal(addressInput(tree), undefined, 'capable=false 不给地址输入框')
  assert.equal(buttonWith(tree, '保存'), undefined, 'capable=false 不给保存键')
})

// ---- 配对卡：只报通道事实，两条都没有时不给点（2026-11-17） ----

test('配对卡：直连与中转都没开 ⇒ 出码按钮禁用，并说明缺哪条', async () => {
  const view = {
    ...CONNECTION_VIEW,
    relay: { running: false, connected: false, public: false },
    direct: { running: false, lanUrls: [] },
  }
  const fetchImpl = async (url: string) => String(url).includes('/connection')
    ? { ok: true, status: 200, json: async () => view }
    : defaultFetch()(url)
  const { tree } = await mountPanel({}, fetchImpl)
  assert.match(allText(tree), /通道：直连未启动 · 中转未连接/)
  assert.equal(
    buttonWith(tree, '出配对码')?.props.disabled,
    true,
    '两条都没有时不该让人先点、再读一句报错',
  )
})

test('配对卡：只有直连在监听 ⇒ 说明中转未连接，出码仍可点', async () => {
  const view = {
    ...CONNECTION_VIEW,
    relay: { running: false, connected: false, public: false },
    direct: { running: true, lanUrls: ['ws://192.168.2.75:8790'] },
  }
  const fetchImpl = async (url: string) => String(url).includes('/connection')
    ? { ok: true, status: 200, json: async () => view }
    : defaultFetch()(url)
  const { tree } = await mountPanel({}, fetchImpl)
  assert.match(allText(tree), /通道：直连监听中 · 中转未连接/)
  // **此刻可拨的地址**（2026-11-24）：面板要让人肉眼核对"出码就是当前网络的地址"。
  assert.match(allText(tree), /此刻可拨：ws:\/\/192\.168\.2\.75:8790/)
  assert.notEqual(buttonWith(tree, '出配对码')?.props.disabled, true)
})

test('配对卡：监听在跑但此刻没有局域网地址 ⇒ 说事实，且不谎称"直连未启动"', async () => {
  // 这就是 2026-11-24 用户看到的那类错话：监听明明开着，面板说"直连未启动"。
  // 服务端此刻会拒（除中转在），所以按钮也禁用 —— 但说的是真原因。
  const view = {
    ...CONNECTION_VIEW,
    relay: { running: false, connected: false, public: false },
    direct: { running: true, lanUrls: [] },
  }
  const fetchImpl = async (url: string) => String(url).includes('/connection')
    ? { ok: true, status: 200, json: async () => view }
    : defaultFetch()(url)
  const { tree } = await mountPanel({}, fetchImpl)
  const text = allText(tree)
  assert.match(text, /没有局域网 IPv4 地址/)
  assert.equal(/直连未启动/.test(text), false, '监听在跑，不许说"未启动"')
  assert.equal(buttonWith(tree, '出配对码')?.props.disabled, true, '没有可拨地址也出不了码')
})

test('P2P 状态行：概览按模式与开关回答"到底有没有开 P2P"', async () => {
  const cases: Array<{ label: string; value: Record<string, unknown>; expected: RegExp }> = [
    { label: '自动且开着', value: { connectionMode: 'auto', enableP2p: true }, expected: /P2P：已启用（自动模式下允许尝试）/ },
    // 配置里没写这个字段 ⇒ 按电脑侧 `!== false` 同一判据读成开着。
    { label: '自动且未配置', value: { connectionMode: 'auto', enableP2p: undefined }, expected: /P2P：已启用（自动模式下允许尝试）/ },
    { label: '自动但关掉', value: { connectionMode: 'auto', enableP2p: false }, expected: /P2P：已关闭（可在「连接设置」开启）/ },
    { label: '仅局域网', value: { connectionMode: 'lan', enableP2p: true }, expected: /P2P：仅「自动」模式下生效/ },
    { label: '仅中转', value: { connectionMode: 'relay', enableP2p: true }, expected: /P2P：仅「自动」模式下生效/ },
    { label: '仅局域网且关掉', value: { connectionMode: 'lan', enableP2p: false }, expected: /P2P：已关闭（可在「连接设置」开启）/ },
    { label: '仅中转且关掉', value: { connectionMode: 'relay', enableP2p: false }, expected: /P2P：已关闭（可在「连接设置」开启）/ },
  ]
  for (const item of cases) {
    const view = { ...CONNECTION_VIEW, value: { ...CONNECTION_VIEW.value, ...item.value } }
    const fetchImpl = async (url: string) => String(url).includes('/connection')
      ? { ok: true, status: 200, json: async () => view }
      : defaultFetch()(url)
    const { tree } = await mountPanel({}, fetchImpl)
    assert.match(allText(tree), item.expected, `P2P 状态行（${item.label}）`)
  }
})



test('连接卡只改直连端口：保存不等待无关中转，也不追加 5.5 秒轮询', { timeout: 60_000 }, async () => {
  let view = { ...CONNECTION_VIEW, relay: { ...CONNECTION_VIEW.relay, connected: false } }
  const posts: Record<string, unknown>[] = []
  const waits: number[] = []
  const originalTimeout = globalThis.setTimeout
  try {
    globalThis.setTimeout = ((callback: (...args: unknown[]) => void, ms?: number, ...args: unknown[]) => {
      if (ms === 500) { waits.push(ms); return originalTimeout(callback, 0, ...args) }
      return originalTimeout(callback, ms, ...args)
    }) as typeof setTimeout
    const mounted = await mountSettings({}, async (url, init) => {
      const request = init as { method?: string; body?: string } | undefined
      if (url.endsWith('/connection')) {
        if (request?.method === 'POST') {
          const body = JSON.parse(request.body ?? '{}') as Record<string, unknown>
          posts.push(body)
          view = { ...view, revision: view.revision + 1, value: { ...view.value, listenPort: Number(body['listenPort']) } }
          return { ok: true, status: 200, json: async () => ({ ok: true, applied: ['listenPort'], tokenApplied: 'none', view }) }
        }
        return { ok: true, status: 200, json: async () => view }
      }
      if (url.endsWith('/transport')) return { ok: true, status: 200, json: async () => ({ channels: CHANNELS }) }
      return { ok: true, status: 200, json: async () => ({ devices: DEVICES }) }
    })
    ;(inputOfType(mounted.tree, 'number')!.props.onChange as (event: unknown) => void)({ target: { value: '8791' } })
    const edited = mounted.react.render(mounted.panel, mounted.props)
    await (buttonWith(edited, '保存')!.props.onClick as () => Promise<void>)()
    assert.deepEqual(Object.keys(posts[0]!).sort(), ['listenPort', 'revision'])
    assert.equal(waits.length, 0, '后端已返回本次直连重建真值，中转重连不能扣住保存')
  } finally {
    globalThis.setTimeout = originalTimeout
  }
})

test('设备删除已确认：无关 connection 读面挂起不扣住设备列表和操作锁', { timeout: 60_000 }, async () => {
  let removed = false
  let release!: (value: unknown) => void
  const held = new Promise<unknown>((resolve) => { release = resolve })
  const remaining = DEVICES.filter((device) => device.id !== 'dev-gone')
  // 设备表在「概览」页（连接配置在另一页），所以这一组留在默认页。
  const mounted = await mountPanel({}, async (url, init) => {
    const request = init as { method?: string } | undefined
    if (url.endsWith('/devices/remove') && request?.method === 'POST') {
      removed = true
      return { ok: true, status: 200, json: async () => ({ ok: true, removed: 1, skippedOnline: 0 }) }
    }
    if (url.endsWith('/connection')) {
      if (removed) return held
      return { ok: true, status: 200, json: async () => CONNECTION_VIEW }
    }
    if (url.endsWith('/transport')) return { ok: true, status: 200, json: async () => ({ channels: CHANNELS }) }
    return { ok: true, status: 200, json: async () => ({ devices: removed ? remaining : DEVICES }) }
  })
  try {
    ;(buttonWith(mounted.tree, '已停用记录 1 条 · 展开')!.props.onClick as () => void)()
    let tree = mounted.react.render(mounted.panel, mounted.props)
    const row = bodyRows(tree).find((item) => allText(item).includes('旧手机'))!
    ;(buttonWith(row, '删除')!.props.onClick as () => void)()
    tree = mounted.react.render(mounted.panel, mounted.props)
    ;(buttonWith(dialogOf(tree)!, '删除')!.props.onClick as () => void)()
    await flush()
    tree = mounted.react.render(mounted.panel, mounted.props)
    assert.equal(removed, true, '真实删除 POST 已成功')
    assert.ok(!allText(tree).includes('旧手机'), '列表必须采用已确认的 status，不等无关 connection')
    // 「操作锁」的判据用**设备行自己的按钮**：保存键现在在「连接设置」页（另一屏），
    // 而这里要验的是"本地动作做完后全局 busy 归零"，行级按钮的 disabled 就是那个事实。
    const deleteButtons = bodyRows(tree)
      .map((row) => buttonWith(row, '删除'))
      .filter((button): button is Element => button !== undefined)
    assert.ok(deleteButtons.length > 0, '删完之后列表里仍有可操作的行')
    assert.equal(deleteButtons[0]?.props.disabled, false, '本地动作完成后解除全局操作锁')
  } finally {
    release({ ok: true, status: 200, json: async () => CONNECTION_VIEW })
    await flush()
  }
})


test('同步状态对操作者可见，失败原文来自发布器且可手动刷新，不再锁删除', { timeout: 60_000 }, async () => {
  const publisher = createDevicePublisher({
    relayUrl: () => 'ws://127.0.0.1:8787', allowInsecureLocal: () => true,
    available: () => false, tokenSource: async () => 'test-token',
    fetchImpl: async () => new Response('test-relay-rejected', { status: 401 }),
  })
  publisher.schedule([])
  const fetchWithState = async (url: string) => url.endsWith('/connection')
    ? { ok: true, status: 200, json: async () => CONNECTION_VIEW }
    : url.endsWith('/transport')
      ? { ok: true, status: 200, json: async () => ({ channels: CHANNELS }) }
      : { ok: true, status: 200, json: async () => ({ devices: DEVICES, rosterSync: publisher.state() }) }
  // 名册状态在**设备卡**里（「概览」页），所以这一组留在默认页。
  const mounted = await mountPanel({}, fetchWithState)
  let tree = mounted.tree
  const caption = flatten(tree).find((element) => element.props['data-roster-state'] === publisher.state().status)
  assert.ok(caption !== undefined, '发布器状态不能只留在API/日志里，必须有用户可见状态区')
  assert.ok(textOf(caption.props.children).includes('中转名册'))
  // 「不再锁删除」的判据用设备行自己的按钮（保存键在另一屏，见上一条）。
  assert.equal(buttonWith(bodyRows(tree)[0] as Element, '删除')!.props.disabled, false)
  await assert.rejects(publisher([]))
  await (buttonWith(tree, '刷新同步状态')!.props.onClick as () => Promise<void>)()
  tree = mounted.react.render(mounted.panel, mounted.props)
  assert.ok(allText(tree).includes(publisher.state().error!), '错误详情从真实发布器状态来，不捏造成功')
  assert.equal(buttonWith(bodyRows(tree)[0] as Element, '删除')!.props.disabled, false, '同步失败也不锁设备操作')
})
