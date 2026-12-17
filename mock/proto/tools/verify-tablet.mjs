/* 平板 ≥768px 自适应分栏 + 共享导航树回归（Phase 4.0）：
   判据唯一出处：docs/subsystems/adaptive-layout.md §1–§4。
   覆盖三种视口：768×1024（竖屏平板）、1194×834（横屏平板）、回缩 390×844（手机）。

   用法：
     pwsh -File mock/proto/tools/cdp.ps1 -Port 9400
     $env:CDP_URL='http://127.0.0.1:9400'; $env:NO_PROXY='127.0.0.1,localhost'
     node mock/proto/tools/verify-tablet.mjs */
import { setTimeout as sleep } from 'node:timers/promises'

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
const send = (method, params = {}) => {
  const mid = ++id
  ws.send(JSON.stringify({ id: mid, method, params }))
  return new Promise((res) => pending.set(mid, res))
}
const viewport = (width, height, mobile = false) =>
  send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 2, mobile })

async function evalJs(fn) {
  const r = await send('Runtime.evaluate', {
    expression: `(${fn.toString()})()`,
    awaitPromise: true,
    returnByValue: true,
  })
  if (r.result?.exceptionDetails) {
    throw new Error(r.result.exceptionDetails.exception?.description || JSON.stringify(r.result.exceptionDetails))
  }
  return r.result?.result?.value
}

await send('Page.enable')
await send('Runtime.enable')
await viewport(1194, 834, false)
await send('Page.navigate', { url: PAGE })
await sleep(1400)

const checks = []
const pass = (name, ok, detail = '') => checks.push({ name, pass: !!ok, detail })

/* ---------------------------------------------------------- 1) 1194×834 横屏平板 */
const wide = await evalJs(async () => {
  const sleep = (ms) => new Promise(r => setTimeout(r, ms))
  const q = (s) => document.querySelector(s)
  const qa = (s) => [...document.querySelectorAll(s)]
  const errors = []
  window.addEventListener('error', e => errors.push(e.message))

  const T = window.Takeovers
  while (T.pending) T.dequeue()
  await sleep(200)

  // 写入一段草稿，后续验证切电脑与窄宽旋转不丢草稿
  const input = q('#input')
  input.value = '平板切换与旋转不丢草稿'
  input.dispatchEvent(new Event('input', { bubbles: true }))

  const drawerBox = q('#drawer').getBoundingClientRect()
  const chatBox = q('#pageChat').getBoundingClientRect()
  const chatCss = getComputedStyle(q('#pageChat'))
  const scrollEl = q('#msgs')
  const scrollBox = scrollEl.getBoundingClientRect()
  const scrollContentCenter = scrollBox.left + scrollEl.clientWidth / 2
  const tgrpBox = q('#msgs .tgrp[data-turn="1"]').getBoundingClientRect()
  const composerBox = q('#composerStack').getBoundingClientRect()
  const stats = q('#statsLine')
  const statsSpans = [...stats.querySelectorAll('span')].map(s => s.id)
  const hostRows = qa('#hostList .hrow')

  // 验证电脑列表两列结构（无第三列 + 勾位恒占位且不随切换偏移）
  const ckLeftBefore = hostRows.map(r => Math.round(r.querySelector('.hrow-ck').getBoundingClientRect().left))
  const nameRightBefore = hostRows.map(r => Math.round(r.querySelector('.hrow-name').getBoundingClientRect().right))
  const tagsBelowName = hostRows.every(r =>
    r.querySelector('.hrow-tags').getBoundingClientRect().top >=
    r.querySelector('.hrow-name').getBoundingClientRect().bottom - 1)
  hostRows[1].click()
  await sleep(150)
  const hostAfter = PROTO.activeHostId
  const hostRowsAfter = qa('#hostList .hrow')
  const ckLeftAfter = hostRowsAfter.map(r => Math.round(r.querySelector('.hrow-ck').getBoundingClientRect().left))
  const nameRightAfter = hostRowsAfter.map(r => Math.round(r.querySelector('.hrow-name').getBoundingClientRect().right))
  hostRowsAfter[0].click()
  await sleep(150)

  // 打开右侧工作区检查器，验证平板宽 372px 且切页签不跳宽
  q('[data-act="side-open"]').click()
  await sleep(420)
  const sideW1 = Math.round(q('#pageSide').getBoundingClientRect().width)
  q('.stab[data-panel="subs"]').click()
  await sleep(150)
  const sideW2 = Math.round(q('#pageSide').getBoundingClientRect().width)
  q('.stab[data-panel="trajectory"]').click()
  await sleep(150)
  const sideW3 = Math.round(q('#pageSide').getBoundingClientRect().width)
  q('#sideScrim').click()
  await sleep(420)

  return {
    errors,
    isTablet: q('#app').classList.contains('is-tablet'),
    drawerWidth: Math.round(drawerBox.width),
    drawerLeft: Math.round(drawerBox.left),
    noDuplicateNewBtn: !q('#drawer .newbtn'),
    chatLeft: Math.round(chatBox.left),
    chatRadius: chatCss.borderTopLeftRadius,
    menuHidden: getComputedStyle(q('.appbar [data-act="drawer-open"]')).display === 'none',
    subHidden: getComputedStyle(q('.appbar .appsub')).display === 'none',
    tgrpWidth: Math.round(tgrpBox.width),
    tgrpCentered: Math.abs((tgrpBox.left + tgrpBox.right) / 2 - scrollContentCenter) <= 2,
    composerWidth: Math.round(composerBox.width),
    statsSpans,
    statsText: stats.textContent.trim(),
    statsSingleLine: stats.scrollWidth <= stats.clientWidth + 1 && Math.round(stats.getBoundingClientRect().height) === 34,
    hostCount: hostRows.length,
    hostAfter,
    tagsBelowName,
    ckStable: JSON.stringify(ckLeftBefore) === JSON.stringify(ckLeftAfter),
    nameStable: JSON.stringify(nameRightBefore) === JSON.stringify(nameRightAfter),
    draftAfterHostSwitch: q('#input').value,
    sideWidths: [sideW1, sideW2, sideW3],
  }
})

pass('1194×834: 进入平板态（is-tablet）且无 JS 错误', wide.isTablet && wide.errors.length === 0, wide.errors.join('/'))
pass('1194×834: 左侧常驻 268px 导航栏且无重复大蓝条新建按钮',
  wide.drawerLeft === 0 && wide.drawerWidth === 268 && wide.noDuplicateNewBtn, `${wide.drawerLeft}/${wide.drawerWidth}`)
pass('1194×834: 右侧圆角浮起主画布位于 268px 右侧', wide.chatLeft >= 268 && wide.chatRadius === '18px', `${wide.chatLeft}/${wide.chatRadius}`)
pass('1194×834: 右侧主画布隐藏 ☰ 且不重复显示电脑副标', wide.menuHidden && wide.subHidden)
pass('1194×834: 消息流与输入区限宽 ≤740px 且居中', wide.tgrpWidth <= 740 && wide.composerWidth <= 740 && wide.tgrpCentered, `${wide.tgrpWidth}/${wide.composerWidth}`)
pass('1194×834: 平板统计行显示完整 5 项且单行不横滑',
  wide.statsSpans.join('|') === 'statTurns|statSpeed|statTotal|statCache|statCtx' && wide.statsSingleLine,
  wide.statsText)
pass('1194×834: 共享电脑列表 3 台，标签在第二行、切电脑勾位恒占位不抖',
  wide.hostCount === 3 && wide.hostAfter === 'host-home' && wide.tagsBelowName && wide.ckStable && wide.nameStable)
pass('1194×834: 切电脑不丢输入框草稿', wide.draftAfterHostSwitch === '平板切换与旋转不丢草稿', wide.draftAfterHostSwitch)
pass('1194×834: 右侧检查器宽 372px 且切页签不跳宽',
  wide.sideWidths.every(w => w === 372), wide.sideWidths.join('/'))

/* ---------------------------------------------------------- 2) 768×1024 竖屏平板（临界断点） */
await viewport(768, 1024, false)
await sleep(300)
const portraitTablet = await evalJs(() => {
  const q = (s) => document.querySelector(s)
  return {
    isTablet: q('#app').classList.contains('is-tablet'),
    drawerWidth: Math.round(q('#drawer').getBoundingClientRect().width),
    chatLeft: Math.round(q('#pageChat').getBoundingClientRect().left),
    chatWidth: Math.round(q('#pageChat').getBoundingClientRect().width),
    statsCount: q('#statsLine').querySelectorAll('span').length,
    draft: q('#input').value,
  }
})
pass('768×1024 临界断点: 保持常驻 268px 双栏',
  portraitTablet.isTablet && portraitTablet.drawerWidth === 268 && portraitTablet.chatLeft >= 268 && portraitTablet.chatWidth >= 480,
  JSON.stringify(portraitTablet))
pass('768×1024: 仍为 5 项统计行且草稿不丢',
  portraitTablet.statsCount === 5 && portraitTablet.draft === '平板切换与旋转不丢草稿')

/* ---------------------------------------------------------- 3) 回缩 390×844 手机 */
await viewport(390, 844, true)
await sleep(300)
const backPhone = await evalJs(() => {
  const q = (s) => document.querySelector(s)
  return {
    isTablet: q('#app').classList.contains('is-tablet'),
    drawerRight: Math.round(q('#drawer').getBoundingClientRect().right),
    menuVisible: getComputedStyle(q('.appbar [data-act="drawer-open"]')).display !== 'none',
    subVisible: getComputedStyle(q('.appbar .appsub')).display !== 'none',
    statsSpans: [...q('#statsLine').querySelectorAll('span')].map(s => s.id),
    draft: q('#input').value,
    layers: PROTO.layers,
  }
})
pass('回缩 390×844: 退回手机抽屉态（左栏收回屏外、☰ 与副标恢复）',
  !backPhone.isTablet && backPhone.drawerRight <= 0 && backPhone.menuVisible && backPhone.subVisible,
  JSON.stringify(backPhone))
pass('回缩 390×844: 统计行恢复手机 3 项且保留草稿、无幽灵层',
  backPhone.statsSpans.join('|') === 'statSpeed|statCache|statCtx' &&
  backPhone.draft === '平板切换与旋转不丢草稿' &&
  backPhone.layers.length === 0,
  JSON.stringify(backPhone))

const failed = checks.filter(c => !c.pass)
console.log(JSON.stringify({ checks, failed: failed.length }, null, 2))
console.log(`失败 ${failed.length} 项 / 共 ${checks.length} 项`)
ws.close()
process.exit(failed.length === 0 ? 0 : 1)
