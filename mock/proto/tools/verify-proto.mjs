/* 无头验证:不开 devtools MCP,直接用 CDP 跑一遍关键路径(布局与交互)。
   用法:
     pwsh -File mock/proto/tools/cdp.ps1            # 另开一个终端,拿到端口
     $env:CDP_URL='http://127.0.0.1:9400'; $env:NO_PROXY='127.0.0.1,localhost'
     node mock/proto/tools/verify-proto.mjs
   注意:不要用 9222 —— 本机该端口常被日常 Chrome 占用,探测会返回 404。 */
import { readFileSync } from 'node:fs'
import { setTimeout as sleep } from 'node:timers/promises'

const STYLES = readFileSync(new URL('../styles.css', import.meta.url), 'utf8')
const blurRules = [...STYLES.replace(/\/\*[\s\S]*?\*\//g, '').matchAll(/([^{}]+)\{([^{}]*)\}/g)]
  .flatMap(([, selector, declarations]) => {
    const match = declarations.match(/(?:-webkit-)?backdrop-filter\s*:\s*([^;]+)\s*;/)
    return match ? [{ selector: selector.trim(), value: match[1].trim() }] : []
  })
const CDP = process.env.CDP_URL || 'http://127.0.0.1:9400'
const PAGE = process.env.PAGE_URL || new URL('../index.html', import.meta.url).href

async function target() {
  for (let i = 0; i < 80; i++) {
    try {
      const list = await (await fetch(`${CDP}/json/list`)).json()
      const t = list.find(x => x.type === 'page' && x.webSocketDebuggerUrl)
      if (t) return t
    } catch {}
    await sleep(250)
  }
  throw new Error('no CDP page target on ' + CDP)
}

const t = await target()
const ws = new WebSocket(t.webSocketDebuggerUrl)
await new Promise((res, rej) => { ws.onopen = res; ws.onerror = rej })

let id = 0
const pending = new Map()
ws.onmessage = (e) => {
  const m = JSON.parse(e.data)
  if (m.id && pending.has(m.id)) { pending.get(m.id)(m); pending.delete(m.id) }
}
function send(method, params = {}) {
  const mid = ++id
  ws.send(JSON.stringify({ id: mid, method, params }))
  return new Promise((res) => pending.set(mid, res))
}
async function evalJs(fn, ...args) {
  const r = await send('Runtime.evaluate', {
    expression: `(${fn.toString()})(${args.map(a => JSON.stringify(a)).join(',')})`,
    awaitPromise: true, returnByValue: true,
  })
  if (r.result?.exceptionDetails) throw new Error(JSON.stringify(r.result.exceptionDetails))
  return r.result?.result?.value
}

await send('Page.enable')
await send('Runtime.enable')
await send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 3, mobile: true })
await send('Page.navigate', { url: PAGE })
await sleep(1400)

const out = await evalJs(async (blurRules) => {
  const sleep = (ms) => new Promise(r => setTimeout(r, ms))
  const q = (s) => document.querySelector(s)
  const res = { errors: [] }
  window.addEventListener('error', e => res.errors.push(e.message))
  const token = (name) => getComputedStyle(document.documentElement).getPropertyValue(name).trim().toLowerCase()
  const rgb = (hex) => /^#[0-9a-f]{6}$/i.test(hex)
    ? hex.slice(1).match(/../g).map((pair) => parseInt(pair, 16))
    : [NaN, NaN, NaN]
  const luminance = (hex) => {
    const channels = rgb(hex).map((c) => c / 255).map((c) =>
      c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4)
    return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722
  }
  const contrast = (a, b) => {
    const [lighter, darker] = [luminance(a), luminance(b)].sort((x, y) => y - x)
    return Number(((lighter + 0.05) / (darker + 0.05)).toFixed(2))
  }
  const themeSnapshot = () => {
    const colors = {
      bg: token('--bg-base'), sidebar: token('--sidebar'), layer1: token('--layer1'),
      layer2: token('--layer2'), layer3: token('--layer3'), menu: token('--menu'),
      caption: token('--cap'), tertiary: token('--on3'), secondary: token('--on2'), codeBg: token('--code-bg'),
    }
    const surfaces = [colors.bg, colors.sidebar, colors.layer1, colors.layer2, colors.layer3, colors.menu, colors.codeBg]
    return {
      ...colors,
      contrastMinimums: [colors.caption, colors.tertiary, colors.secondary].map((text) =>
        Math.min(...surfaces.map((surface) => contrast(text, surface)))),
      codeContrast: colors.codeBg ? contrast(colors.caption, colors.codeBg) : null,
    }
  }
  res.theme = { dark: themeSnapshot() }
  document.documentElement.dataset.theme = 'light'
  res.theme.light = themeSnapshot()
  delete document.documentElement.dataset.theme

  const glassSurface = (element) => {
    if (!element) return null
    const css = getComputedStyle(element)
    const { backgroundColor, backdropFilter, boxShadow } = css
    // CSSOM 的颜色可能是 rgba(...)，也可能是 color(srgb ... / alpha)。
    const alphaText = backgroundColor.match(/(?:\/|^rgba\([^,]+,[^,]+,[^,]+,)\s*([\d.]+)%?\)$/)
    return {
      alpha: alphaText ? Number(alphaText[1]) / (backgroundColor.endsWith('%)') ? 100 : 1) : 1,
      filter: backdropFilter,
      highlight: boxShadow.includes('inset'),
    }
  }
  res.glass = {
    blurRules,
    bar: glassSurface(q('.appbar')),
    composer: glassSurface(q('.composer')),
    fileActions: glassSurface(q('.file-actions')),
  }
  res.typography = {
    body: getComputedStyle(document.body).fontSize,
    title: getComputedStyle(q('.appbar .ttl')).fontSize,
    model: getComputedStyle(q('#chipModel')).fontSize,
    input: getComputedStyle(q('#input')).fontSize,
    /* 取样点跟 Phase 2 走:统计条从三枚 `.stat` 药丸变成一行纯文字 `.statsline`
       (速度 / 缓存命中 / 上下文占比三项合一)。 */
    metadata: q('.statsline') ? getComputedStyle(q('.statsline')).fontSize : null,
    numeric: q('.statsline') ? getComputedStyle(q('.statsline')).fontVariantNumeric : null,
  }
  const targetSize = (element) => {
    const rect = element.getBoundingClientRect()
    return { width: Math.round(rect.width), height: Math.round(rect.height) }
  }
  const dimensions = (selector) => [...document.querySelectorAll(selector)].map((button) => ({
    label: button.getAttribute('aria-label') || button.dataset.act || button.className,
    ...targetSize(button),
  }))
  const T = window.Takeovers
  while (T.pending) T.dequeue()
  await sleep(400)
  res.touch = {
    topbar: dimensions('.appbar button'),
    inputTools: dimensions('.ctools > button'),
    send: targetSize(q('#send')),
  }

  const rect = (el) => {
    // 探针要能在"目标还不存在"时也**跑完并报红**,而不是半路抛异常(那一轮的断言就全丢了)。
    if (!el) return { top: NaN, left: NaN, right: NaN, h: NaN }
    const b = el.getBoundingClientRect()
    return { top: Math.round(b.top), left: Math.round(b.left), right: Math.round(b.right), h: Math.round(b.height) }
  }

  // 1) 一体化悬浮指令岛顺序：#commandIsland（岛顶附着抽屉 + 接管/输入卡） → #statsLine（底部干净收尾，下面绝不再掉卡片）
  res.order = [...q('.foot').children].map(c => c.id || c.className)
  res.dockBelowComposer = rect(q('.statsline')).top >= rect(q('.command-island')).top + rect(q('.command-island')).h - 2
  res.statsIsLastInFoot = q('.foot').lastElementChild && q('.foot').lastElementChild.id === 'statsLine'
  res.queueInsideIsland = !!q('#commandIsland #queueDock') && !q('.foot > #queueDock')

  // 2) 控制行(手机主流):左边一组 ＋/模型/权限,右边只有发送
  res.tools = [...q('.ctools').children].map(c => c.id || c.className)
  const composer = q('.composer')
  const attachRail = q('#attachRail')
  const input = q('#input')
  const controls = q('.composer-row2')
  res.inputRules = {
    attachmentAboveInside: attachRail.parentElement === composer && attachRail.nextElementSibling === input,
    textOnOwnRow: input.parentElement === composer && input.nextElementSibling === controls &&
      input.getBoundingClientRect().bottom <= controls.getBoundingClientRect().top,
    oneSendControl: controls.children.length === 2 && controls.lastElementChild.id === 'send',
  }
  const sendR = rect(q('#send'))
  const composerR = rect(q('.composer'))
  const toolsR = rect(q('.ctools'))
  res.sendIsOnlyRightControl = q('.ctools').nextElementSibling && q('.ctools').nextElementSibling.id === 'send'
  res.sendRightmost = sendR.right >= composerR.right - 12
  res.modelOnLeft = toolsR.left <= composerR.left + 16
  res.noOverflow = toolsR.right <= sendR.left + 1

  // 3) 抽屉搜索:真输入框 + 过滤
  const si = q('#drawerSearch')
  res.searchIsInput = si && si.tagName === 'INPUT'
  const rowsBefore = [...document.querySelectorAll('.drow-wrap')].filter(w => !w.hidden).length
  si.value = 'bridge'; si.dispatchEvent(new Event('input', { bubbles: true })); await sleep(200)
  const rowsAfter = [...document.querySelectorAll('.drow-wrap')].filter(w => !w.hidden).length
  const secsVisible = [...document.querySelectorAll('.dsec')].filter(s => !s.hidden).length
  si.value = 'zzzz-no-such'; si.dispatchEvent(new Event('input', { bubbles: true })); await sleep(200)
  const emptyShown = !q('#drawerEmpty').hidden
  si.value = ''; si.dispatchEvent(new Event('input', { bubbles: true })); await sleep(200)
  const rowsRestored = [...document.querySelectorAll('.drow-wrap')].filter(w => !w.hidden).length
  res.search = { rowsBefore, rowsAfter, secsVisible, emptyShown, rowsRestored }

  // 4) 权限:图标在位 + 风险门能打开(此前的返回栈 bug)
  res.permIcon = !!q('#chipPerm svg')
  q('#chipPerm').click(); await sleep(450)
  const permSheet = q('.sheet-h') ? q('.sheet-h').textContent.trim() : null
  document.querySelector('[data-perm="danger-full-access"]').click(); await sleep(700)
  res.gate = { permSheet, gateTitle: q('.sheet-h') ? q('.sheet-h').textContent.trim() : null, ack: !!q('[data-gate="ack"]') }
  if (q('.sheet')) { q('.sheet-scrim').click(); await sleep(400) }

  // 5) 顶栏:● 连接状态点 → 先弹「连接操作」sheet(表头含"连接");关掉 sheet 后
  //    走**右缘把手**(上半屏往左划)一步开右抽屉。原侧抽屉断言(过渡/遮罩/面板集合/关闭)一条不少。
  const cs = getComputedStyle(q('#pageSide'))
  q('#statusDot').click(); await sleep(320)
  const connSheet = q('.sheet')
  const connSheetOpen = !!connSheet && !!(q('.sheet-h') && q('.sheet-h').textContent.includes('连接'))
  res.glass.sheet = glassSurface(connSheet)
  const openSideBtn = connSheet ? [...connSheet.querySelectorAll('.sitem')].find(b => b.textContent.includes('打开侧面板')) : null
  // 重新连接与重新配对是这张面板的常用动作（2026-11-13 收窄后一级只剩它们）。
  const reconnectBtn = connSheet ? [...connSheet.querySelectorAll('.sitem')].find(b => b.textContent.includes('重新连接')) : null
  if (q('.sheet-scrim')) { q('.sheet-scrim').click(); await sleep(400) }   // 关掉连接 sheet
  // 5b) 顶栏副标(Phase 2):「电脑名 · 连接状态」,与状态点是**同一个** data-act ——
  //     点它必须打开同一张「连接操作」面板(不是只能看、点不动的假文字)。
  const subBtn = q('.appbar .appsub')
  if (subBtn) { subBtn.click(); await sleep(320) }
  const subSheet = q('.sheet')
  res.subPanel = {
    opened: !!subSheet,
    title: subSheet && q('.sheet-h') ? q('.sheet-h').textContent.trim() : null,
    current: subSheet ? subSheet.textContent.includes('当前连接') : false,
  }
  if (q('.sheet-scrim')) { q('.sheet-scrim').click(); await sleep(400) }
  PROTO.openSideByEdge(); await sleep(60)
  const mid = getComputedStyle(q('#pageSide')).transform
  await sleep(500)
  res.side = {
    connSheetOpen,
    // 连接 sheet 顶部的「当前连接」行(连接方式选择器第 1 步,2026-10-16):
    // 一眼能看"走的哪条",不用进设置。
    connSheetShowsCurrent: connSheet ? connSheet.textContent.includes('当前连接') : false,
    sheetHasOpenSide: !!openSideBtn,
    connSheetHasReconnect: !!reconnectBtn,
    openedByRightEdge: q('#pageSide').classList.contains('is-in'),
    // 右抽屉开着 → 右边那条手势带与"棒棒"整条收起(用户:"侧滑之后棒要消失")。
    edgeHiddenWhileOpen: getComputedStyle(q('#edgeSide')).display === 'none',
    transition: cs.transitionProperty + ' ' + cs.transitionDuration,
    animatedMidway: mid !== 'none' && mid !== '',
    scrimOn: q('#sideScrim').classList.contains('is-on'),
    panels: [...document.querySelectorAll('.stab')].map(s => s.dataset.panel),
    tabsOneLine: [...document.querySelectorAll('.stab')].every(s => Math.round(s.getBoundingClientRect().height) <= 38),
    widthMobile: Math.round(q('#pageSide').getBoundingClientRect().width),
  }
  // Phase 3.0 检查器全屏切换钮 + 轨迹页签壳
  const fullBtn = q('#sideFullBtn')
  if (fullBtn) { fullBtn.click(); await sleep(120) }
  res.side.fullscreenOn = q('#app').classList.contains('side-full') &&
    Math.round(q('#pageSide').getBoundingClientRect().width) === 390
  if (fullBtn) { fullBtn.click(); await sleep(120) }
  res.side.fullscreenOff = !q('#app').classList.contains('side-full') &&
    Math.round(q('#pageSide').getBoundingClientRect().width) <= 302
  const trajTab = q('.stab[data-panel="trajectory"]')
  if (trajTab) { trajTab.click(); await sleep(120) }
  res.side.trajectoryShell = q('#panelTrajectory')?.classList.contains('is-on') &&
    q('#panelTrajectory .traj-lane')?.getBoundingClientRect().height === 10 &&
    document.querySelectorAll('#panelTrajectory .traj-lg').length === 3
  q('#sideScrim').click(); await sleep(450)
  res.side.closedByScrim = !q('#pageSide').classList.contains('is-in')
  res.side.edgeBackAfterClose = getComputedStyle(q('#edgeSide')).display !== 'none'

  // Phase 3.0 一体化悬浮指令岛（岛顶附着抽屉折叠/展开） + Ask 多题独立横滑标签行
  const dsEl = q('#dockSummary')
  const islandDrawerEl = q('#islandDrawer')
  const collapsedByDefault = !!dsEl && !q('#islandTray').hidden && islandDrawerEl.hidden
  // 常态点岛顶状态带可原地展开完整目标 / 任务 / 排队，再点收起
  if (dsEl) { dsEl.click(); await sleep(120) }
  const expandedInIdle = !islandDrawerEl.hidden && !!q('#goalDock .goal-dock')
  if (dsEl) { dsEl.click(); await sleep(120) }

  T.demo.question()
  await sleep(160)
  res.glass.ask = glassSurface(q('.takeover .tk'))
  res.touch.askIcons = dimensions('.takeover .tk-ib:not([disabled])')
  const tabsEl = q('.takeover .tk-tabs')
  const tabsRect = tabsEl ? tabsEl.getBoundingClientRect() : null
  const tabBtns = [...document.querySelectorAll('.takeover .tk-tab')]
  const tkHead = q('.takeover .tk-head')?.getBoundingClientRect()
  const tkFoot = q('.takeover .tk-foot')?.getBoundingClientRect()
  const dsVisibleOnAsk = !!dsEl && !q('#islandTray').hidden && dsEl.getBoundingClientRect().height > 0
  const dsTextOnAsk = dsEl ? dsEl.textContent.replace(/\s+/g, ' ').trim() : ''
  const docksCompactedOnAsk = islandDrawerEl.hidden
  // Ask 展开时同样可点岛顶摘要条临时展开，再点收起
  if (dsEl) { dsEl.click(); await sleep(120) }
  const expandedTemporarily = !islandDrawerEl.hidden
  if (dsEl) { dsEl.click(); await sleep(120) }
  // 多题横滑行:点第 2 题直接跳过去
  if (tabBtns[1]) { tabBtns[1].click(); await sleep(120) }
  const jumpedToQ2 = (q('.takeover .tk-progress')?.textContent || '').trim() === '2 / 3'
  // 收起 Ask:出现恢复提示行，点提示重新展开
  q('.takeover [data-tk="min"]')?.click(); await sleep(120)
  const minHint = q('.takeover .tk-min-hint')
  const restoredAfterMin = !!minHint
  if (minHint) { minHint.click(); await sleep(120) }
  const reopenedByHint = !q('.takeover .tk-min-hint') && !!q('.takeover .tk-tabs')
  res.fullDock = {
    collapsedByDefault,
    expandedInIdle,
    dsVisibleOnAsk,
    dsTextOnAsk,
    docksCompactedOnAsk,
    expandedTemporarily,
    tabsCount: tabBtns.length,
    tabsBelowHead: !!tabsRect && !!tkHead && tabsRect.top >= tkHead.bottom - 1,
    headAndFootInViewport: !!tkHead && !!tkFoot && tkHead.top >= 0 && tkFoot.bottom <= window.innerHeight + 1,
    jumpedToQ2,
    restoredAfterMin,
    reopenedByHint,
  }
  T.dequeue()
  await sleep(120)
  res.fullDock.restoredAfterSubmit = !q('#islandTray').hidden && islandDrawerEl.hidden
  T.enqueue({ kind: 'approval', toolName: 'read' })
  res.glass.approval = glassSurface(q('.takeover .tk'))
  T.dequeue()
  T.demo.plan()
  res.glass.plan = glassSurface(q('.takeover .tk'))
  T.dequeue()

  // 6) 顶栏(Phase 2 新形态):☰ → 标题块(标题 + 副标) → 计数 chip 行 → 状态点 →
  //    工作区检查 → ＋。标题 + 副标整体仍 ≤140px;副标 = 「电脑名 · 连接状态」,
  //    与状态点同一个 data-act;工作区检查复用 `.ib--mirror` 镜像 `panelLeft`,不新增字形。
  //    计数 chip 仍是 DSH 的 header actions band(ConversationSession.tsx:127-129):
  //    只显"图标 + 计数"、全文本退进 aria/title,有才显示。
  const ttl = q('.appbar .ttl')
  const ttlRect = ttl.getBoundingClientRect()
  const appbar = q('.appbar')
  const appbarRect = appbar.getBoundingClientRect()
  const ttlblk = q('.appbar .ttlblk')
  const chipsBox = q('#liveChips')
  const chipRects = [...chipsBox.querySelectorAll('.livechip')]
    .map(b => b.getBoundingClientRect())
  const subEl = q('.appbar .appsub')
  const subRect = subEl ? subEl.getBoundingClientRect() : null
  const subCss = subEl ? getComputedStyle(subEl) : null
  const blockRect = ttlblk ? ttlblk.getBoundingClientRect() : null
  const mirrorEl = q('.appbar .ib--mirror')
  const mirrorIcon = mirrorEl ? mirrorEl.querySelector('svg') : null
  const mirrorTransform = mirrorIcon ? getComputedStyle(mirrorIcon).transform : 'none'
  res.topbar = {
    order: [...appbar.children].map(el => el.id || el.dataset.act || el.className),
    height: Math.round(appbarRect.height),
    titleWidth: Math.round(ttlRect.width),
    titleFontSize: getComputedStyle(ttl).fontSize,
    titleBlockWidth: ttlblk ? Math.round(ttlblk.getBoundingClientRect().width) : null,
    // 顶栏按钮:☰ / 副标 / chip / 状态点 / 工作区检查 / ＋(顺序由 order 那条断言卡)。
    appbarButtons: [...appbar.querySelectorAll('button')].map(b => b.dataset.act || b.className),
    edgeBands: ['#edgeOpen', '#edgeSide'].map(sel => {
      const e = q(sel)
      const r = e.getBoundingClientRect()
      return {
        sel,
        width: Math.round(r.width),
        height: Math.round(r.height),
        left: Math.round(r.left),
        stick: !!e.querySelector('.edge-stick'),
      }
    }),
    chipsHidden: chipsBox.hidden,
    chipsInAppBar: !!q('.appbar #liveChips'),
    /* Phase 2 的标题块是两行(标题 + 副标),chip 不再"与标题同一行":
       判据改成**落在顶栏控制行的纵向中心**;chip 行隐藏时要求它整条不占位。 */
    chipsOnControlRow: chipsBox.hidden
      ? getComputedStyle(chipsBox).display === 'none'
      : chipRects.length > 0 && chipRects.every(r =>
          Math.abs((r.top + r.bottom) / 2 - (appbarRect.top + appbarRect.bottom) / 2) <= 4),
    chipsAfterTitleBlock: ttlblk
      ? chipRects.every(r => r.left >= ttlblk.getBoundingClientRect().right - 1)
      : false,
    chips: [...chipsBox.querySelectorAll('.livechip')].map(b => ({
      text: b.textContent.trim(),
      aria: b.getAttribute('aria-label'),
      spinning: !!b.querySelector('.livechip-dot'),
      opens: b.dataset.act,
    })),
    sub: subEl ? {
      text: subEl.textContent.trim(),
      // 点的是**整块**(标题 + 副标):命中区与 data-act 都在 `.ttlblk` 上。
      opens: ttlblk ? ttlblk.dataset.act : null,
      tapWidth: blockRect ? Math.round(blockRect.width) : 0,
      tapHeight: blockRect ? Math.round(blockRect.height) : 0,
      width: Math.round(subRect.width),
      height: Math.round(subRect.height),
      fontSize: subCss.fontSize,
      inTitleBlock: subEl.parentElement === ttlblk,
    } : null,
    mirror: mirrorEl ? {
      opens: mirrorEl.dataset.act,
      icon: mirrorEl.dataset.icon,
      mirrorClass: mirrorEl.classList.contains('ib--mirror'),
      mirrored: /^matrix\(-1(,|\))/.test(mirrorTransform),
      transform: mirrorTransform,
    } : null,
  }

  // 6a) Phase 2:常驻分段(对话 / 轨迹)整条删除,轨迹页 `.pg` 也一并移除 ——
  //     轨迹在落地端迁到右侧工作区检查器,原型只同步检查器壳(顶栏 data-act="side-open")。
  res.seg = {
    mainSeg: !!q('#mainSeg'),
    chatSeg: !!q('.page--chat .seg'),
    segBtns: [...document.querySelectorAll('.page--chat .seg-btn')].map(b => b.textContent.trim()),
    pages: document.querySelectorAll('#pager .pg').length,
    traceEntries: document.querySelectorAll(
      '[data-act="tj-chip"], [data-act="sheet-traj"], .page--chat .gantt, .page--chat .ledger').length,
  }

  // 6b) 底部统计条(Phase 2):单行**纯文字**,只有三项(速度 / 缓存命中 / 上下文占比);
  //     整行是一个按钮 → 三合一 sheet。不横滑、无底色无边框、整行居中,
  //     行高不超过旧药丸条(含 padding 实测 36px)。轮次步数与 token 总量留给平板档。
  const statsLine = q('.statsline')
  const statsInfo = (() => {
    if (!statsLine) return null
    const range = document.createRange()
    range.selectNodeContents(statsLine)
    // 行数用 Range.getClientRects() 的**不同 top**,不能看 scrollWidth:
    // 换行不产生横向溢出(mock/proto/AGENTS.md「CSS 坑点」)。
    const lineTops = new Set([...range.getClientRects()]
      .filter(r => r.width > 1 && r.height > 1)
      .map(r => Math.round(r.top)))
    const box = statsLine.getBoundingClientRect()
    const footBox = q('.foot').getBoundingClientRect()
    const css = getComputedStyle(statsLine)
    return {
      tag: statsLine.tagName,
      text: statsLine.textContent.replace(/\s+/g, ' ').trim(),
      spans: [...statsLine.querySelectorAll('span')].map(s => ({ id: s.id || null, text: s.textContent.trim() })),
      whiteSpace: css.whiteSpace,
      lineRows: lineTops.size,
      overflowX: css.overflowX,
      scrollWidth: statsLine.scrollWidth,
      clientWidth: statsLine.clientWidth,
      scrollsX: statsLine.scrollWidth > statsLine.clientWidth + 1,
      textAlign: css.textAlign,
      centered: Math.abs((box.left + box.right) / 2 - (footBox.left + footBox.right) / 2) <= 2,
      height: Math.round(box.height),
      fontSize: css.fontSize,
      numeric: css.fontVariantNumeric,
      background: css.backgroundColor,
      borderWidths: [css.borderTopWidth, css.borderRightWidth, css.borderBottomWidth, css.borderLeftWidth],
      opens: statsLine.dataset.act,
    }
  })()
  res.statsline = statsInfo

  // 6c) 三张统计 sheet 合并成一张:会话统计 → Token 用量 → 上下文(meterbar + legend)。
  //     `sheet-usage` / `sheet-context` 两个 data-act 必须消失(不留死入口)。
  if (statsLine) { statsLine.click(); await sleep(340) }
  const statsSheet = q('.sheet')
  res.statsSheet = {
    open: !!statsSheet,
    title: statsSheet && q('.sheet-h') ? q('.sheet-h').textContent.trim() : null,
    sections: [...document.querySelectorAll('.sheet .sheet-sec')].map(s => s.textContent.trim()),
    meterbar: !!q('.sheet .meterbar'),
    meterSegs: document.querySelectorAll('.sheet .meterbar span').length,
    legend: [...document.querySelectorAll('.sheet .legend span')].map(s => s.textContent.trim()),
    kvLabels: [...document.querySelectorAll('.sheet .kv .k')].map(k => k.textContent.trim()),
    deadEntries: ['sheet-usage', 'sheet-context']
      .filter(a => !!document.querySelector(`[data-act="${a}"]`)),
  }
  if (q('.sheet-scrim')) { q('.sheet-scrim').click(); await sleep(400) }

  // 6d) 运行中:setRunning 只替换**速度段**的文本,整行不消失也不空;收口后还原。
  const statInput = q('#input')
  const speedText = () => (q('#statSpeed') ? q('#statSpeed').textContent.trim() : null)
  res.runningStat = { idleSpeed: speedText() }
  if (statInput && q('#send')) {
    statInput.value = '验证:运行指示只替换速度段'
    statInput.dispatchEvent(new Event('input', { bubbles: true }))
    q('#send').click()
    await sleep(250)
    res.runningStat.speed = speedText()
    res.runningStat.cache = q('#statCache') ? q('#statCache').textContent.trim() : null
    res.runningStat.ctx = q('#statCtx') ? q('#statCtx').textContent.trim() : null
    res.runningStat.lineHeight = statsLine ? Math.round(statsLine.getBoundingClientRect().height) : 0
    await sleep(1500)
    res.runningStat.restored = speedText()
  }

  // 7) 代码块工具条(2026-10-16):默认自动换行,点开关才横滚 ——
  //    照 DSH 的 CodeBlock(`CodeBlock.tsx:157` 的 `useState(true)`)。
  const codeBox = q('#sampleCode')
  const wrapBtn = q('#codeWrap')
  if (codeBox && wrapBtn) {
    codeBox.classList.remove('is-nowrap')
    const wrappedDefault = getComputedStyle(codeBox.querySelector('pre')).whiteSpace
    wrapBtn.click(); await sleep(120)
    res.codeBlock = {
      wrappedDefault,
      togglesToNowrap: codeBox.classList.contains('is-nowrap'),
      wrapLabelAfter: wrapBtn.getAttribute('aria-label'),
    }
    wrapBtn.click(); await sleep(120)   // 还原:下次跑时状态不残留
  }

  // 8) 新会话页(blank)的 hero(2026-10-17 定案)。**放在最后**:它会把 `#msgs` 藏起来,
  //    而前面几段要量消息流里的东西。
  //    DSH 的"刚连上落到的第一屏"是**已有会话但它是 blank**
  //    (`ConversationMainPanel.tsx:41-43`),不是空态;手机端落到 blank 会话就显示 hero。
  const heroEl = q('#convHero')
  const hiddenByDefault = heroEl.hidden
  const normalPlaceholder = q('#input').placeholder
  q('[data-act="new-session"]').click()
  await sleep(220)
  const heroRect = heroEl.getBoundingClientRect()
  const composerRect = q('.composer').getBoundingClientRect()
  const hchips = [...heroEl.querySelectorAll('.hchip')].map(c => {
    const r = c.getBoundingClientRect()
    const fish = heroEl.querySelector('.hero-fish svg')
    return {
      label: (c.querySelector('.lbl') || {}).textContent?.trim(),
      height: Math.round(r.height),
      top: Math.round(r.top),
      left: Math.round(r.left),
      opens: c.dataset.act,
      _fish: fish ? fish.getBoundingClientRect().width : 0,
    }
  })
  const fishRect = heroEl.querySelector('.hero-fish svg')
  res.hero = {
    hiddenByDefault,
    visible: !heroEl.hidden,
    // blank 期没有内容区(DSH 的 `DefaultConversationViews.tsx:32` 直接 return null)
    msgsHidden: q('#msgs').hidden,
    placeholder: q('#input').placeholder,
    headline: (heroEl.querySelector('.hero-ttl') || {}).textContent?.trim(),
    badge: (heroEl.querySelector('.hero-badge') || {}).textContent?.trim(),
    fishWidth: fishRect ? Math.round(fishRect.getBoundingClientRect().width) : 0,
    titleFontSize: getComputedStyle(q('.hero-ttl')).fontSize,
    badgeFontFamily: getComputedStyle(q('.hero-badge')).fontFamily,
    chips: hchips.map(({ _fish, ...rest }) => rest),
    // 两枚 chip **同一行**(DSH 的 `.heroWorkspaceRow`,AgentPresetSeat 与它同形)
    chipsSameRow: hchips.length === 2 && Math.abs(hchips[0].top - hchips[1].top) <= 1,
    // hero 在输入卡片**上方** —— 与 DSH 的 composerStack(标题 → chip 行 → 卡片)同一个叠法
    aboveComposer: Math.round(heroRect.bottom) <= Math.round(composerRect.top) + 1,
  }
  // 两枚 chip 各自开一个选择器;选完名字要真的变(点了没反应 = 假入口)
  q('#heroPreset').click(); await sleep(200)
  const presetRows = [...document.querySelectorAll('.sitem[data-act="hero-preset-set"]')]
  res.hero.presetSheetRows = presetRows.map(b => b.querySelector('.m').firstChild.textContent.trim())
  if (presetRows.length > 1) { presetRows[presetRows.length - 1].click(); await sleep(220) }
  res.hero.presetLabelAfter = (q('#heroPresetLabel') || {}).textContent?.trim()
  q('#heroWorkspace').click(); await sleep(200)
  const wsRows = [...document.querySelectorAll('.sitem[data-act="hero-workspace-set"]')]
  res.hero.workspaceSheetRows = wsRows.map(b => b.querySelector('.m').firstChild.textContent.trim())
  if (wsRows.length > 1) { wsRows[wsRows.length - 1].click(); await sleep(220) }
  res.hero.workspaceLabelAfter = (q('#heroWorkspaceLabel') || {}).textContent?.trim()
  // 打开一行**有内容的**会话 = 离开 blank 那一屏(真机同理:hero 让位给消息流)
  const drawerBtn = q('[data-act="drawer-open"]')
  if (drawerBtn) { drawerBtn.click(); await sleep(300) }
  const drow = q('#dlist .drow')
  if (drow) { drow.click(); await sleep(300) }
  res.hero.placeholderAfterOpen = q('#input').placeholder
  res.hero.visibleAfterOpen = !q('#convHero').hidden
  res.hero.normalPlaceholder = normalPlaceholder

  // 9) 顶栏工作区检查按钮(Phase 2)= 右面板入口**本身**,不再只有右缘把手。
  //    点了必须真的开(`#pageSide.is-in`),关掉后回到收起态 —— 假入口在这里挂。
  const mirrorBtn = q('.appbar .ib--mirror')
  if (mirrorBtn) { mirrorBtn.click(); await sleep(500) }
  res.mirrorOpens = { opened: q('#pageSide').classList.contains('is-in') }
  if (q('#sideScrim')) { q('#sideScrim').click(); await sleep(450) }
  res.mirrorOpens.closed = !q('#pageSide').classList.contains('is-in')

  res.layers = PROTO.layers
  return res
}, blurRules)

await send('Emulation.setDeviceMetricsOverride', { width: 360, height: 640, deviceScaleFactor: 3, mobile: true })
const narrow = await evalJs(() => {
  const rect = (element) => {
    const box = element.getBoundingClientRect()
    return { left: Math.round(box.left), right: Math.round(box.right), width: Math.round(box.width), height: Math.round(box.height) }
  }
  const tools = document.querySelector('.ctools')
  const model = document.querySelector('#chipModel')
  const label = model.querySelector('b')
  // 长型号真实走省略，不只用演示里的短型号经过 62% 门限。
  const previousLabel = label.textContent
  label.textContent = 'long-model-name-abcdefghij-abcdefghij-abcdefghij'
  // 360px 是这一批机型里最窄的一档:顶栏放得下 ☰ / 标题块 / chip / 状态点 / 检查 / ＋
  // 才算"不横溢出",同时副标在小屏上仍要 ≥44 宽(命中区下限,不是只有 390 才够)。
  const appbarEl = document.querySelector('.appbar')
  const subSmall = document.querySelector('.appbar .appsub')
  const result = {
    width: document.documentElement.clientWidth,
    appbar: {
      scrollWidth: appbarEl.scrollWidth,
      clientWidth: appbarEl.clientWidth,
      subWidth: subSmall ? Math.round(subSmall.getBoundingClientRect().width) : 0,
      titleBlock: document.querySelector('.appbar .ttlblk')
        ? Math.round(document.querySelector('.appbar .ttlblk').getBoundingClientRect().width)
        : 0,
    },
    tools: rect(tools),
    send: rect(document.querySelector('#send')),
    composer: rect(document.querySelector('.composer')),
    controlsFit: tools.scrollWidth <= tools.clientWidth,
    model: rect(model),
    labelEllipsized: label.scrollWidth > label.clientWidth && getComputedStyle(label).textOverflow === 'ellipsis',
    icon: rect(document.querySelector('.ctools > .chip--icon')),
  }
  label.textContent = previousLabel
  return result
})
await send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 3, mobile: true })

// 有断言的判据:探针跑完要**自己说不合格**,否则"跑过了"看起来永远像"没问题"。
// 断言口径与 app/test/{widget,topbar_chips,stats_bar_layout}_test.dart 同源。
const failures = []
let checks = 0
const check = (ok, label) => { checks += 1; if (!ok) failures.push(label) }

check(out.errors.length === 0, `页面无 JS 错误（${out.errors.join(' / ')}）`)
const { dark, light } = out.theme
check([dark.bg, dark.sidebar, dark.layer1, dark.layer2, dark.layer3].join('/') ===
  '#141517/#1a1b1e/#1e2024/#24262b/#282b31', '深色根背景/侧栏/三层表面使用定稿色阶')
check(light.bg === '#ffffff' && light.sidebar === '#f4f5f7' &&
  [light.layer1, light.layer2, light.layer3].every((layer) => layer === '#ffffff'),
  '浅色使用白底/白层与浅灰侧栏')
check(dark.caption === '#b6bbc1' && dark.tertiary === '#b0b5bb' &&
  light.caption === '#646b76' && light.tertiary === '#626873',
  `深 caption/tertiary 与浅 caption/tertiary token（实测 ${dark.caption} / ${dark.tertiary} / ${light.caption} / ${light.tertiary}）`)
check(dark.codeBg === '#1b1b1c' && light.codeBg === '#f9fafb',
  `代码块沿用 DSH 主题色（实测 ${dark.codeBg} / ${light.codeBg}）`)
for (const [name, theme] of Object.entries(out.theme)) {
  check(theme.contrastMinimums.every((ratio) => ratio >= 4.5) && theme.codeContrast >= 4.5,
    `${name} caption/tertiary/secondary 对所有 token 表面、菜单与代码块 ≥4.5:1（实测 ${theme.contrastMinimums.join('/')} / ${theme.codeContrast}）`)
}
check(out.typography.body === '15px' && out.typography.input === '15px',
  `正文和输入正文 15px（实测 ${out.typography.body} / ${out.typography.input}）`)
check(out.typography.model === '13.5px', `输入控制字号 13.5px（实测 ${out.typography.model}）`)
check(out.typography.metadata === '12px', `统计元数据 12px（实测 ${out.typography.metadata}）`)
check((out.typography.numeric || '').includes('tabular-nums'), '速度、缓存、上下文百分比使用等宽数字')
const glassSelectors = new Set(['.appbar', '.composer', '.tk:has([data-tk="allow"])', '.tk:has([data-tk="min"])', '.sheet'])
const blurSelectors = out.glass.blurRules.flatMap(({ selector }) => selector.split(',').map(s => s.trim()))
check(blurSelectors.length === glassSelectors.size && blurSelectors.every(s => glassSelectors.has(s)),
  `blur 只挂固定外壳（实测 ${blurSelectors.join(' / ')}）`)
for (const name of ['bar', 'composer', 'ask', 'approval', 'sheet']) {
  const surface = out.glass[name]
  check(surface && surface.alpha >= 0.9 && surface.alpha < 1 && surface.filter.includes('blur(') && surface.highlight,
    `${name} 轻玻璃保留高不透明度和高光描边（实测 ${JSON.stringify(surface)}）`)
}
check([out.glass.fileActions, out.glass.plan].every(surface => surface?.alpha === 1 && surface.filter === 'none'),
  '文件底栏与计划卡保持实色、不挂 blur')
const isTarget = ({ width, height }) => width >= 44 && height >= 44
check(out.touch.topbar.length > 0 && out.touch.topbar.every(isTarget),
  `所有顶栏按钮命中区 ≥44×44（实测 ${out.touch.topbar.map(({width, height}) => `${width}×${height}`).join('/')}）`)
check(out.touch.inputTools.length > 0 && out.touch.inputTools.every(isTarget) && isTarget(out.touch.send),
  `输入工具和发送键命中区 ≥44×44（实测 ${[...out.touch.inputTools, out.touch.send].map(({width, height}) => `${width}×${height}`).join('/')}）`)
check(out.touch.askIcons.length >= 2 && out.touch.askIcons.every(isTarget), 'Ask 卡的可用图标控制 ≥44×44')
check(Object.values(out.inputRules).every(Boolean) && out.modelOnLeft && out.sendRightmost && out.noOverflow,
  '附件在卡片内部上方、文字独占行、控制组在左且右侧只有发送')
check(narrow.width === 360 && narrow.tools.right <= narrow.send.left && narrow.send.right <= narrow.composer.right &&
  narrow.model.width <= Math.ceil(narrow.tools.width * 0.62) && narrow.controlsFit && narrow.labelEllipsized &&
  isTarget(narrow.icon) && isTarget(narrow.send),
  `360px 输入控制行不溢出，长模型省略且 ≤左组62%，右侧保留发送（实测 ${JSON.stringify(narrow)}）`)
check(out.topbar.edgeBands.every(({ width, height, left }, i) =>
  width === 32 && height === 192 && left === (i === 0 ? 0 : 390 - width)),
  '既有顶栏 Edge 手势带保持贴边 32×192 的交互热区')
check(out.topbar.titleBlockWidth >= 100 && out.topbar.titleBlockWidth <= 260,
  `标题块释放完整呼吸宽度（实测 标题 ${out.topbar.titleWidth}px / 块 ${out.topbar.titleBlockWidth}px）`)
check(out.topbar.titleFontSize === '13.5px', `标题字号 13.5px（实测 ${out.topbar.titleFontSize}）`)
// 两行标题块落在 44dp 命中区里，顶栏**不加高** —— 与落地端 `ChatAppBar.preferredSize = 56`
// 同一个数（两边的顶栏高度必须一致，否则后面的分栏/手势换算会拿错常量）。
check(out.topbar.height === 56, `顶栏高度 56（实测 ${out.topbar.height}px，与 ChatAppBar.preferredSize 同值）`)
// 极简顶栏（4 组锚点）：☰ → 标题块（内嵌状态圆点）→ 计数 chip → 工作区检查 → ＋。
check(out.topbar.order.join('|') === 'drawer-open|statusDot|liveChips|side-open|new-session',
  `顶栏顺序 = ☰ · 标题块(含状态点) · 计数 chip · 工作区检查 · ＋（实测 ${out.topbar.order.join(' · ')}）`)
check(!!out.topbar.sub && out.topbar.sub.text.includes('·') && /已连接|重连中|连接不上/.test(out.topbar.sub.text),
  `顶栏副标是「● 电脑名 · 连接状态」（实测 "${out.topbar.sub && out.topbar.sub.text}"）`)
check(!!out.topbar.sub && out.topbar.sub.tapHeight >= 44 && out.topbar.sub.tapWidth >= 44 &&
  out.topbar.sub.fontSize === '12px' && out.topbar.sub.inTitleBlock,
  `副标命中区 ≥44×44（整块）、视觉字号 12px、在标题块里（实测 ${out.topbar.sub && `${out.topbar.sub.tapWidth}×${out.topbar.sub.tapHeight} / ${out.topbar.sub.fontSize}`}）`)
check(!!out.topbar.sub && out.topbar.sub.opens === 'status-open' && out.subPanel.opened &&
  (out.subPanel.title || '').includes('连接') && out.subPanel.current,
  `点副标（整块）打开「连接操作」面板（仍 ≤2 步到重新配对，实测 ${JSON.stringify(out.subPanel)}）`)
check(!!out.topbar.mirror && out.topbar.mirror.opens === 'side-open' &&
  out.topbar.mirror.icon === 'panelLeft' && out.topbar.mirror.mirrorClass,
  `顶栏有工作区检查按钮（data-act=side-open + panelLeft + .ib--mirror，实测 ${JSON.stringify(out.topbar.mirror)}）`)
check(!!out.topbar.mirror && out.topbar.mirror.mirrored,
  `panelLeft 走 .ib--mirror 镜像，不新增字形（实测 ${out.topbar.mirror && out.topbar.mirror.transform}）`)
check(out.mirrorOpens.opened && out.mirrorOpens.closed,
  `工作区检查按钮一步开右抽屉、关得掉（实测 ${JSON.stringify(out.mirrorOpens)}）`)
check(narrow.appbar.scrollWidth <= narrow.appbar.clientWidth &&
  narrow.appbar.titleBlock >= 44,
  `360px 顶栏不横溢出、标题块仍 ≥44 宽（实测 ${JSON.stringify(narrow.appbar)}）`)
check(out.topbar.chipsInAppBar, '计数 chip 在顶栏里（不是另起一行）')
check(out.topbar.chipsOnControlRow && out.topbar.chipsAfterTitleBlock,
  '计数 chip 在顶栏控制行、位于标题块右侧')
check(out.topbar.chips.every(c => !/个(子智能体|后台任务)/.test(c.text)), 'chip 可见文案只有计数（全文本退进 aria）')
check(out.topbar.chips.every(c => /个(子智能体|后台任务)/.test(c.aria || '')), 'chip 的 aria 带 DSH 的全文本')
// Phase 2:常驻分段(对话 / 轨迹)与轨迹页整段删除 —— 轨迹在落地端迁到右侧工作区检查器,
// 原型只同步检查器壳(顶栏 data-act="side-open"),不再自成一页。
check(!out.seg.mainSeg && !out.seg.chatSeg && !out.seg.segBtns.some(t => /对话|轨迹/.test(t)),
  `不再有常驻分段（实测 ${JSON.stringify(out.seg)}）`)
check(out.seg.pages === 1 && out.seg.traceEntries === 0,
  `轨迹页与它的入口整段移除（#pager 只剩 ${out.seg.pages} 页，轨迹入口 ${out.seg.traceEntries} 个）`)
// Phase 2 统计行:单行纯文字、整行一个按钮;不横滑、居中、无底色无边框;高度不超旧药丸条 36px。
check(!!out.statsline && out.statsline.tag === 'BUTTON' && out.statsline.opens === 'sheet-stats',
  `统计行整行是一个按钮、指向三合一 sheet（实测 ${out.statsline && `${out.statsline.tag} / ${out.statsline.opens}`}）`)
check(!!out.statsline && out.statsline.whiteSpace === 'nowrap' && out.statsline.lineRows === 1,
  `统计行单行（white-space: ${out.statsline && out.statsline.whiteSpace}，行数 ${out.statsline && out.statsline.lineRows}）`)
check(!!out.statsline && !out.statsline.scrollsX && !['auto', 'scroll'].includes(out.statsline.overflowX),
  `统计行不横滑（${out.statsline && out.statsline.scrollWidth} ≤ ${out.statsline && out.statsline.clientWidth} + 1，overflow-x ${out.statsline && out.statsline.overflowX}）`)
check(!!out.statsline && out.statsline.textAlign === 'center' && out.statsline.centered,
  `统计行居中（text-align ${out.statsline && out.statsline.textAlign}，与容器中心偏差 ≤2px）`)
check(!!out.statsline && out.statsline.background === 'rgba(0, 0, 0, 0)' &&
  out.statsline.borderWidths.every(w => w === '0px'),
  `统计行无底色无边框（实测 ${out.statsline && out.statsline.background} / ${out.statsline && out.statsline.borderWidths.join(' ')}）`)
check(!!out.statsline && out.statsline.height === 34,
  `统计行高度 34（实测 ${out.statsline && out.statsline.height}px，与 DshStatsLine.height 同值、不超旧药丸条的 36px）`)
check(!!out.statsline && out.statsline.spans.map(s => s.id).join('|') === 'statSpeed|statCache|statCtx',
  `统计行拆成速度 / 缓存 / 上下文三段（实测 ${out.statsline && out.statsline.spans.map(s => `${s.id}:${s.text}`).join(' / ')}）`)
check(!!out.statsline && !/轮|步/.test(out.statsline.text) && !/tok\s*·/.test(out.statsline.text) &&
  out.statsline.text.split(' · ').length === 3,
  `统计行不含轮次与 token 总量（实测 "${out.statsline && out.statsline.text}"）`)
// Phase 2:三张统计 sheet 合成一张(会话统计 / Token 用量 / 上下文),死入口一并删掉。
check(out.statsSheet.open && out.statsSheet.title === '统计与用量',
  `统计行打开三合一 sheet，标题「统计与用量」（实测 "${out.statsSheet.title}"）`)
check(out.statsSheet.sections.join('|') === '会话统计|Token 用量|上下文',
  `三合一 sheet 三段齐全（实测 ${out.statsSheet.sections.join(' / ')}）`)
check(out.statsSheet.meterbar && out.statsSheet.meterSegs === 3 && out.statsSheet.legend.length === 3,
  `上下文段有 .meterbar 三段条 + legend（实测 ${out.statsSheet.meterSegs} / ${out.statsSheet.legend.length}）`)
check(['模型用时', '缓存命中', '已用 / 上限'].every(k => out.statsSheet.kvLabels.includes(k)),
  `三段 KV 都有（实测 ${out.statsSheet.kvLabels.join(' / ')}）`)
check(out.statsSheet.deadEntries.length === 0,
  `sheet-usage / sheet-context 两个死入口已删（残留 ${out.statsSheet.deadEntries.join(',') || '0'}）`)
check(out.runningStat.speed === '运行中…' && out.runningStat.cache === '缓存命中 96%' &&
  out.runningStat.ctx === '上下文 34%' && out.runningStat.lineHeight > 0,
  `运行中只换速度段、整行不消失（实测 ${JSON.stringify(out.runningStat)}）`)
check(!!out.runningStat.idleSpeed && out.runningStat.restored === out.runningStat.idleSpeed,
  `收口后速度段还原（实测 "${out.runningStat.restored}"）`)
// 连接面板（2026-11-13 收窄）：一级只留当前连接 + 重新连接 + 重新配对，
// 「打开侧面板」删掉（右缘把手一步到，用户原话"我侧滑都打开了"）。
check(out.side.connSheetOpen, '顶栏状态点弹出「连接操作」面板')
check(out.side.connSheetShowsCurrent, '面板顶部有「当前连接」')
check(out.side.connSheetHasReconnect, '面板一级有「重新连接」')
check(out.side.sheetHasOpenSide === false, '面板里不再有「打开侧面板」')

// 新会话页(blank)的 hero。口径与 app/test/conversation_hero_test.dart 同源。
check(out.hero.hiddenByDefault, '默认不显示 hero（演示会话是有内容的，blank 才显示）')
check(out.hero.visible, '按 ⊕ 新建 → 落到 blank 会话 → 显示 hero')
check(out.hero.msgsHidden, 'blank 期没有内容区（DSH DefaultConversationViews.tsx:32 返回 null）')
check(out.hero.placeholder === '描述你想要构建的内容, / 调用指令, @ 文件或对话',
  `占位符是 placeholder.hero 那句（实测 "${out.hero.placeholder}"）`)
check(out.hero.headline === '探索未至之境', `标题逐字照 hero.headline（实测 "${out.hero.headline}"）`)
check(out.hero.badge === '预览版', `徽标逐字照 hero.preview（实测 "${out.hero.badge}"）`)
check(Math.round(out.hero.fishWidth) === 34, `鱼宽 34（DSH EmptyHero.tsx:104-105，实测 ${out.hero.fishWidth}）`)
check(out.hero.titleFontSize === '24px', `标题 24px（触屏重算，实测 ${out.hero.titleFontSize}）`)
check(/mono|SF Mono/i.test(out.hero.badgeFontFamily), `徽标用等宽字体（实测 ${out.hero.badgeFontFamily}）`)
check(out.hero.chips.length === 2, `两枚 chip（工作区 + 模式，实测 ${out.hero.chips.length}）`)
check(out.hero.chips.every(c => c.height >= 44), `chip 高 ≥44（可点下限，实测 ${out.hero.chips.map(c => c.height).join('/')}）`)
check(out.hero.chipsSameRow, '两枚 chip 同一行（AgentPresetSeat 与 workspace 同形）')
check(out.hero.aboveComposer, 'hero 在输入卡片上方（DSH composerStack 的叠法）')
check(out.hero.presetSheetRows.length === 4, `预设选择器列出四档（实测 ${out.hero.presetSheetRows.join('/')}）`)
check(out.hero.presetLabelAfter === '创造模式', `选完预设 chip 的名字真的变（实测 "${out.hero.presetLabelAfter}"）`)
check(out.hero.workspaceLabelAfter === 'deepseek-harness', `选完工作区 chip 的名字真的变（实测 "${out.hero.workspaceLabelAfter}"）`)
check(out.hero.visibleAfterOpen === false, '打开有内容的会话 → 离开 blank 那一屏')
check(out.hero.placeholderAfterOpen === out.hero.normalPlaceholder, '离开 hero 后占位符换回普通那句')

// Phase 3.0 工作区检查器四页签壳 + 全屏切换钮 + 满载 Dock 收敛 + Ask 多题标签行
check(out.side.panels.join('|') === 'subs|trajectory|file|jobs' && out.side.tabsOneLine,
  `工作区检查器四页签按 子智能体/轨迹/文件/任务 单行排列（实测 ${out.side.panels.join('/')} / oneLine=${out.side.tabsOneLine}）`)
check(out.side.widthMobile <= 302 && out.side.widthMobile >= 280,
  `手机检查器默认宽 min(300, 86%) 抽屉态（实测 ${out.side.widthMobile}px）`)
check(out.side.fullscreenOn && out.side.fullscreenOff, '检查器全屏钮可切全屏并缩回抽屉宽')
check(out.side.trajectoryShell, '轨迹页签壳带 10dp 示意泳道与 3 项色块图例')
check(out.statsIsLastInFoot && out.queueInsideIsland,
  '底部一体化：排队消息收进悬浮指令岛顶部，统计行之下再无悬空卡片')
check(out.fullDock.collapsedByDefault && out.fullDock.expandedInIdle,
  '岛顶状态带常态默认收起为极轻一行，点击可原地展开完整目标/任务/排队')
check(out.fullDock.dsVisibleOnAsk && out.fullDock.docksCompactedOnAsk && /目标/.test(out.fullDock.dsTextOnAsk) && /排队消息/.test(out.fullDock.dsTextOnAsk),
  `Ask 展开时岛顶保持单行摘要条（实测 "${out.fullDock.dsTextOnAsk}"）`)
check(out.fullDock.expandedTemporarily, 'Ask 展开时点击岛顶摘要条仍可临时展开操作')
check(out.fullDock.tabsCount === 3 && out.fullDock.tabsBelowHead && out.fullDock.jumpedToQ2,
  `Ask 多题标签在标题下方独立横滑行，点击可跳题（实测 ${out.fullDock.tabsCount} 题 / jump=${out.fullDock.jumpedToQ2}）`)
check(out.fullDock.headAndFootInViewport, '满载态下 Ask 头部与操作栏恒落在视口内')
check(out.fullDock.restoredAfterMin && out.fullDock.reopenedByHint && out.fullDock.restoredAfterSubmit,
  'Ask 收起态保留点击恢复提示，提交后底部保持简洁一体化状态')

console.log(JSON.stringify(out, null, 2))
ws.close()

if (failures.length) {
  console.error(`\nFAIL — ${failures.length} 条不合格:`)
  for (const f of failures) console.error('  ✗ ' + f)
  process.exit(1)
}
console.log(`\nALL CHECKS PASSED — 共 ${checks} 项`)

