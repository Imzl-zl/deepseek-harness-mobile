/* 手机与平板 UI 重构全场景截图脚本（不入库，落 mock/proto/shots/redesign/）。
   覆盖：
     01-phone-dark-chat.png        390×844 深色日常对话（新顶栏 + 过程披露 + 单行轮尾 + 单行统计）
     02-phone-light-chat.png       390×844 浅色日常对话（高对比度表面与文字）
     03-phone-dark-full-dock.png   390×844 满载收敛态（Ask 多题横滑行 + Goal/Queue 合并摘要条）
     04-phone-dark-inspector.png   390×844 工作区检查器四页签壳（子智能体 / 轨迹 / 文件 / 任务）
     05-phone-dark-drawer.png      390×844 手机左抽屉（共享电脑列表段 + 会话树）
     06-tablet-dark-split.png      1194×834 深色平板双栏（292px 左栏 + 720px 居中圆角画布 + 5 项统计）
     07-tablet-light-split.png     1194×834 浅色平板双栏
     08-tablet-dark-inspector.png  1194×834 平板双栏 + 372px 右侧检查器（轨迹页签壳）
     09-tablet-portrait-768.png    768×1024 竖屏平板临界断点

   用法：
     pwsh -File mock/proto/tools/cdp.ps1 -Port 9400
     $env:CDP_URL='http://127.0.0.1:9400'; $env:NO_PROXY='127.0.0.1,localhost'
     node mock/proto/tools/shoot-redesign.mjs */
import { mkdirSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { join } from 'node:path'
import { setTimeout as sleep } from 'node:timers/promises'

const CDP = process.env.CDP_URL || 'http://127.0.0.1:9400'
const BASE_PAGE = process.env.PAGE_URL || new URL('../index.html', import.meta.url).href
const OUT_DIR = fileURLToPath(new URL('../shots/redesign/', import.meta.url))
mkdirSync(OUT_DIR, { recursive: true })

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
const evalJs = async (fn) => {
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

async function snap(file, { width, height, mobile, query, setup }) {
  await send('Emulation.setDeviceMetricsOverride', {
    width,
    height,
    deviceScaleFactor: 2,
    mobile,
  })
  await send('Page.navigate', { url: BASE_PAGE + (query || '') })
  await sleep(1100)
  if (setup) {
    await evalJs(setup)
    await sleep(450)
  }
  const shot = await send('Page.captureScreenshot', { format: 'png' })
  const dest = join(OUT_DIR, file)
  writeFileSync(dest, Buffer.from(shot.result.data, 'base64'))
  console.log('saved', file)
}

await snap('01-phone-dark-chat.png', {
  width: 390, height: 844, mobile: true, query: '?theme=dark&demo=clean',
  setup: () => { const s = document.querySelector('#msgs'); if (s) s.scrollTop = 260 },
})
await snap('02-phone-light-chat.png', {
  width: 390, height: 844, mobile: true, query: '?theme=light&demo=clean',
  setup: () => { const s = document.querySelector('#msgs'); if (s) s.scrollTop = 260 },
})
await snap('03-phone-dark-full-dock.png', {
  width: 390, height: 844, mobile: true, query: '?theme=dark&demo=full-dock',
})
await snap('04-phone-dark-inspector.png', {
  width: 390, height: 844, mobile: true, query: '?theme=dark&demo=clean&panel=subs',
})
await snap('05-phone-dark-drawer.png', {
  width: 390, height: 844, mobile: true, query: '?theme=dark&demo=clean',
  setup: () => { document.querySelector('[data-act="drawer-open"]')?.click() },
})
await snap('06-tablet-dark-split.png', {
  width: 1194, height: 834, mobile: false, query: '?theme=dark&demo=clean',
  setup: () => { const s = document.querySelector('#msgs'); if (s) s.scrollTop = 260 },
})
await snap('07-tablet-light-split.png', {
  width: 1194, height: 834, mobile: false, query: '?theme=light&demo=clean',
  setup: () => { const s = document.querySelector('#msgs'); if (s) s.scrollTop = 260 },
})
await snap('08-tablet-dark-inspector.png', {
  width: 1194, height: 834, mobile: false, query: '?theme=dark&demo=clean&panel=trajectory',
})
await snap('09-tablet-portrait-768.png', {
  width: 768, height: 1024, mobile: false, query: '?theme=dark&demo=clean',
  setup: () => { const s = document.querySelector('#msgs'); if (s) s.scrollTop = 260 },
})

ws.close()
console.log('ALL 9 SCREENSHOTS READY -> mock/proto/shots/redesign/')
