// 插件中心布局实验的 CDP 量测脚本。
// 用法：先起独立 headless Chrome（mock/proto/tools/cdp.ps1 -Port 9411 -KeepOpen），
//   $env:CDP_URL='http://127.0.0.1:9411'; node docs/prototypes/plugin-center/measure.mjs
// 只读：不改仓库文件；把结果打到 stdout。
import { setTimeout as sleep } from 'node:timers/promises'
import { writeFileSync } from 'node:fs'
import { fileURLToPath, pathToFileURL } from 'node:url'
import path from 'node:path'

const HERE = path.dirname(fileURLToPath(import.meta.url))
const PAGE = pathToFileURL(path.join(HERE, 'layout.html')).href
const CDP = process.env.CDP_URL || 'http://127.0.0.1:9411'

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
ws.onmessage = e => { const m = JSON.parse(e.data); if (m.id && pending.has(m.id)) { pending.get(m.id)(m); pending.delete(m.id) } }
const send = (method, params = {}) => new Promise(res => { const mid = ++id; pending.set(mid, res); ws.send(JSON.stringify({ id: mid, method, params })) })
const evalJs = async (fn, ...args) => {
  const r = await send('Runtime.evaluate', { expression: `(${fn.toString()})(${args.map(a => JSON.stringify(a)).join(',')})`, awaitPromise: true, returnByValue: true })
  if (r.result?.exceptionDetails) throw new Error(JSON.stringify(r.result.exceptionDetails))
  return r.result?.result?.value
}
const evaluate = async (expression) => {
  const r = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true })
  if (r.result?.exceptionDetails) throw new Error(JSON.stringify(r.result.exceptionDetails))
  return r.result?.result?.value
}
await send('Page.enable'); await send('Runtime.enable'); await send('Accessibility.enable')

async function setViewport(width, height) {
  await send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 768 })
}
async function nav(q) {
  await send('Page.navigate', { url: PAGE + '?' + q })
  await sleep(350)
}
async function axSummary() {
  const r = await send('Accessibility.getFullAXTree')
  const nodes = r.result?.nodes ?? []
  const keep = nodes.filter(n => ['button', 'switch', 'heading'].includes(n.role?.value))
  const switches = keep.filter(n => n.role?.value === 'switch')
  const buttons = keep.filter(n => n.role?.value === 'button')
  return {
    total: nodes.length,
    buttons: buttons.length,
    switches: switches.length,
    switchSample: switches.slice(0, 2).map(n => ({ name: n.name?.value, checked: (n.properties ?? []).find(p => p.name === 'checked')?.value?.value })),
    buttonNames: buttons.slice(0, 6).map(n => n.name?.value),
  }
}
const rectsFn = () => {
  const r = el => { const b = el.getBoundingClientRect(); return { x: Math.round(b.x), y: Math.round(b.y), w: Math.round(b.width), h: Math.round(b.height) } }
  const switches = [...document.querySelectorAll('[data-kind="switch"]')].map(r)
  const rows = [...document.querySelectorAll('[data-kind="row"]')].map(r)
  const firstSwitch = document.querySelector('[data-kind="switch"]')
  const firstRow = document.querySelector('[data-kind="row"]')
  let hitSwitch = null; let hitRow = null
  if (firstSwitch) { const b = firstSwitch.getBoundingClientRect(); const el = document.elementFromPoint(b.x + b.width / 2, b.y + b.height / 2); hitSwitch = el?.closest('[data-kind]')?.dataset.kind ?? null }
  if (firstRow) { const b = firstRow.getBoundingClientRect(); const el = document.elementFromPoint(b.x + Math.min(b.width - 30, b.width / 2), b.y + b.height / 2); hitRow = el?.closest('[data-kind]')?.dataset.kind ?? null }
  return { switchRects: switches.slice(0, 3), minSwitch: switches.reduce((a, x) => Math.min(a, x.w, x.h), 999), rowMinH: rows.reduce((a, x) => Math.min(a, x.h), 999), hitSwitch, hitRow, scrollHeight: document.documentElement.scrollHeight, scrollWidth: document.documentElement.scrollWidth, clientWidth: document.documentElement.clientWidth }
}
const result = { generatedAt: new Date().toISOString(), viewports: {} }
for (const [name, width, height] of [['phone', 390, 844], ['tablet', 800, 1180]]) {
  await setViewport(width, height)
  const entry = {}

  await nav('row=push&group=collapse&switch=right&enabled=b0')
  entry.collapsedWithEnabled = await evaluate(`(() => ({
    officialRows: document.querySelectorAll('#official-card [data-kind="rowwrap"]').length,
    enabledVisibleTitles: [...document.querySelectorAll('#official-card .rowtitle')].map(e => e.textContent),
    count: document.getElementById('official-count').textContent,
    metrics: (${rectsFn.toString()})(),
  }))()`)
  entry.ax = await axSummary()
  entry.pushAfterClick = await evalJs(() => {
    document.querySelector('#builtin-card [data-kind="row"]').click()
    const visible = !document.getElementById('detail').classList.contains('hidden')
    const title = document.getElementById('dtitle').textContent
    document.getElementById('back').click()
    return { detailVisible: visible, title, backReturns: !document.getElementById('list').classList.contains('hidden') }
  })

  await nav('row=push&group=all&switch=right')
  entry.allRows = await evaluate(`({ officialRows: document.querySelectorAll('#official-card [data-kind="rowwrap"]').length })`)

  await nav('row=expand&group=collapse&switch=right')
  entry.expand = await evaluate(`(() => {
    const before = document.getElementById('builtin-card').getBoundingClientRect().height
    document.querySelector('#builtin-card [data-kind="row"]').click()
    const after = document.getElementById('builtin-card').getBoundingClientRect().height
    return { before, after, grew: after - before, inline: document.querySelector('.inline') !== null, detailVisible: !document.getElementById('detail').classList.contains('hidden'), listStillVisible: !document.getElementById('list').classList.contains('hidden') }
  })()`)

  await nav('row=push&group=collapse&switch=bottom&enabled=b0')
  entry.switchBottom = await evaluate(`({ metrics: (${rectsFn.toString()})(), switchCount: document.querySelectorAll('[data-kind="switch"]').length })`)

  await nav('row=push&group=collapse&switch=right&enabled=b0')
  entry.zoom130 = await evalJs(() => { document.body.style.zoom = '1.3'; return { scrollWidth: document.documentElement.scrollWidth, clientWidth: document.documentElement.clientWidth, overflow: document.documentElement.scrollWidth > document.documentElement.clientWidth } })

  await send('Page.captureScreenshot', { format: 'png' }).then(r => writeFileSync(path.join(HERE, `shot-${name}.png`), Buffer.from(r.result.data, 'base64')))
  result.viewports[name] = entry
}
console.log(JSON.stringify(result, null, 2))
writeFileSync(path.join(HERE, 'measure-results.json'), JSON.stringify(result, null, 2) + '\n')
ws.close()
