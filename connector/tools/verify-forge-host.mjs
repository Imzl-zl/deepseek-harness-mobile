#!/usr/bin/env node
/**
 * 在**隔离 DSH_HOME** 下验证会话行 forge 徽标（ADR-0416）用到的 rc5 真实宿主面：
 *
 * 1. 把本仓构建产物 `connector/` 与一个最小同进程探针装进隔离 `web` profile；
 * 2. 启用 `@deepseek-ai/dsh-experimental-forge-bundle`（热生效）；
 * 3. 验证 `dsh-mobile-connector` 正常挂载（`/api/dsh-mobile/status` 200）且无崩溃；
 * 4. 验证同进程 Cordis 插件通过 `ctx.get('forgePanel')` 拿到 `ForgePanelController`，
 *    调用 `changeRequestStates(signal)` 首帧返回 `{ type: 'baseline', states: [...] }`。
 * 5. 验证 connector 真正的适配器（`connector/src/dsh/forge.ts` 的 `createForgeStatesPort`）
 *    能在该宿主上下文里走通 `statesFor(...)` → 首帧 baseline → `dispose()` 收口。
 *
 * 用法：node connector/tools/verify-forge-host.mjs
 * 要求本机 PATH 上有 `dsh`（或设 DSH_BIN），且已先跑 `cd connector && pnpm build`。
 */
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises'
import net from 'node:net'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const KEEP = process.env.KEEP_FORGE_HOST_TMP === '1'
const DSH = process.env.DSH_BIN || 'dsh'
const TIMEOUT_MS = 60_000
const HERE = path.dirname(fileURLToPath(import.meta.url))
const CONNECTOR_DIR = path.resolve(HERE, '..')

function freePort() {
  return new Promise((resolve, reject) => {
    const server = net.createServer()
    server.on('error', reject)
    server.listen(0, '127.0.0.1', () => {
      const address = server.address()
      const port = typeof address === 'object' && address !== null ? address.port : 0
      server.close(() => resolve(port))
    })
  })
}

function stopTree(child) {
  if (child === undefined || child.exitCode !== null) return
  if (process.platform === 'win32') {
    spawnSync('taskkill', ['/pid', String(child.pid), '/T', '/F'], { stdio: 'ignore' })
    return
  }
  child.kill('SIGTERM')
}

async function waitForWebUrl(child, output, port) {
  const deadline = Date.now() + TIMEOUT_MS
  while (Date.now() < deadline) {
    if (child.exitCode !== null) {
      throw new Error(`dsh 提前退出（${child.exitCode}）：\n${output()}`)
    }
    const match = output().match(/dsh web:\s+(http:\/\/127\.0\.0\.1:\d+\/\?token=[A-Za-z0-9_-]+)/u)
    if (match !== null) {
      const url = new URL(match[1])
      assert.equal(Number(url.port), port)
      return match[1]
    }
    await new Promise((resolve) => setTimeout(resolve, 100))
  }
  throw new Error(`等待 dsh web 地址超时：\n${output()}`)
}

async function waitForProbe(output, predicate) {
  const deadline = Date.now() + 15_000
  while (Date.now() < deadline) {
    for (const line of output().split('\n')) {
      const idx = line.indexOf('[VERIFY_FORGE]')
      if (idx === -1) continue
      const parsed = JSON.parse(line.slice(idx + '[VERIFY_FORGE]'.length).trim())
      if (predicate(parsed)) return parsed
    }
    await new Promise((resolve) => setTimeout(resolve, 150))
  }
  throw new Error(`等待探针输出超时：\n${output()}`)
}

async function waitForStatus(base, cookie, output) {
  const deadline = Date.now() + 20_000
  let lastStatus = 0
  while (Date.now() < deadline) {
    const res = await fetch(`${base}/api/dsh-mobile/status`, {
      headers: { cookie, origin: base },
    })
    lastStatus = res.status
    if (res.status === 200) return await res.json()
    await new Promise((resolve) => setTimeout(resolve, 200))
  }
  throw new Error(`等待 /api/dsh-mobile/status 200 超时（最后 HTTP ${lastStatus}）：\n${output()}`)
}

async function main() {
  const home = await mkdtemp(path.join(os.tmpdir(), 'dsh-forge-host-'))
  const probeDir = path.join(home, 'probe-forge')
  await mkdir(probeDir, { recursive: true })
  await writeFile(path.join(probeDir, 'package.json'), JSON.stringify({
    name: 'verify-forge-probe',
    version: '0.0.1',
    type: 'module',
    main: './index.mjs',
    exports: {
      '.': './index.mjs',
      './cordis.patch.yml': './cordis.patch.yml',
      './package.json': './package.json',
    },
    dsh: { bundle: { patch: './cordis.patch.yml' } },
  }))
  await writeFile(
    path.join(probeDir, 'cordis.patch.yml'),
    "- insert:\n    - id: verify-forge-probe\n      name: 'verify-forge-probe'\n      config: {}\n",
  )
  await writeFile(path.join(probeDir, 'index.mjs'), [
    "export const name = 'verify-forge-probe'",
    'export function apply(ctx) {',
    "  const log = (v) => process.stderr.write('[VERIFY_FORGE] ' + JSON.stringify(v) + '\\n')",
    '  const run = async (trigger) => {',
    "    const svc = ctx.get('forgePanel')",
    "    if (svc === undefined || typeof svc.changeRequestStates !== 'function') return",
    '    const ac = new AbortController()',
    '    try {',
    '      const iter = svc.changeRequestStates(ac.signal)',
    '      const first = await iter[Symbol.asyncIterator]().next()',
    '      log({ trigger, frameType: first.value?.type, isArray: Array.isArray(first.value?.states), count: first.value?.states?.length ?? -1 })',
    '    } finally {',
    '      ac.abort()',
    '    }',
    '    // connector 真正的适配器（TS 源码由宿主的 Node 类型剥离直接加载）：走 statesFor → baseline → dispose',
    '    try {',
    '      const mod = await import(process.env.VERIFY_FORGE_ADAPTER_URL)',
    '      const port = mod.createForgeStatesPort(ctx, { onChanged: () => log({ trigger, adapterChanged: true }) })',
    "      const states = await port.statesFor(['https://example.invalid/verify-forge/pull/1'])",
    '      await port.dispose()',
    "      log({ trigger, adapter: 'ok', statesIsObject: typeof states === 'object' && states !== null, stateCount: Object.keys(states).length })",
    '    } catch (error) {',
    "      log({ trigger, adapter: 'error', message: String(error?.stack ?? error) })",
    '    }',
    '  }',
    "  ctx.on('internal/service', (svcName) => { if (svcName === 'forgePanel') void run('internal/service') })",
    '}',
  ].join('\n'))

  const env = {
    ...process.env,
    DSH_HOME: home,
    VERIFY_FORGE_ADAPTER_URL: pathToFileURL(path.join(CONNECTOR_DIR, 'src', 'dsh', 'forge.ts')).href,
  }
  for (const target of [CONNECTOR_DIR, probeDir]) {
    const res = spawnSync(DSH, ['plugin', '--profile', 'web', 'add', target], {
      env,
      encoding: 'utf8',
      shell: process.platform === 'win32',
      windowsHide: true,
    })
    if (res.status !== 0) {
      throw new Error(`dsh plugin add ${target} 失败（${res.status}）：${res.stdout}\n${res.stderr}`)
    }
  }

  const port = await freePort()
  let output = ''
  const child = spawn(
    DSH,
    ['--profile', 'web', '--no-open', '--port', String(port)],
    {
      env,
      stdio: ['ignore', 'pipe', 'pipe'],
      shell: process.platform === 'win32',
      windowsHide: true,
    },
  )
  child.stdout.on('data', (chunk) => { output += String(chunk) })
  child.stderr.on('data', (chunk) => { output += String(chunk) })

  try {
    const url = await waitForWebUrl(child, () => output, port)
    const base = `http://127.0.0.1:${port}`
    const auth = await fetch(url, { redirect: 'manual' })
    const rawCookies = typeof auth.headers.getSetCookie === 'function'
      ? auth.headers.getSetCookie()
      : [auth.headers.get('set-cookie')].filter(Boolean)
    const cookie = rawCookies.map((value) => value.split(';')[0]).join('; ')
    assert.ok(cookie.length > 0)

    let seq = 0
    async function rpc(method, args) {
      seq += 1
      const response = await fetch(`${base}/api/${method}`, {
        method: 'POST',
        headers: { 'content-type': 'application/json', cookie, origin: base },
        body: JSON.stringify({
          type: 'client-request',
          rpcId: `forge-probe-${seq}`,
          method,
          payload: { args },
        }),
      })
      assert.equal(response.ok, true, `${method} HTTP ${response.status}`)
      const body = await response.json()
      assert.equal(body.result?.ok, true, `${method} -> ${JSON.stringify(body.result)}`)
      return body.result.value
    }

    // 1) 确认 connector 已完成异步挂载且管理面状态可读
    const status = await waitForStatus(base, cookie, () => output)
    assert.equal(status.caps?.sessions, true)

    // 2) 热启用官方 forge bundle
    const enabled = await rpc('pluginManager/setBundleEnabled', {
      name: '@deepseek-ai/dsh-experimental-forge-bundle',
      enabled: true,
    })
    assert.equal(enabled.application, 'applied')

    // 3) 验证同进程插件拿到 forgePanel 服务并读到 baseline 帧
    const probe = await waitForProbe(() => output, (entry) => entry.frameType === 'baseline')
    assert.equal(probe.isArray, true)
    // 3b) 验证 connector 自己的 forge 适配器在真实 rc5 宿主上下文里走通（不是探针自己调服务）
    const adapter = await waitForProbe(() => output, (entry) => entry.adapter !== undefined)
    assert.equal(adapter.adapter, 'ok', `connector forge 适配器在真实宿主里失败：${adapter.message ?? ''}`)
    assert.equal(adapter.statesIsObject, true)

    // 4) 确认 connector 在 forge 启用后仍然健康可读
    const statusAfter = await fetch(`${base}/api/dsh-mobile/status`, {
      headers: { cookie, origin: base },
    })
    assert.equal(statusAfter.status, 200)

    console.log(JSON.stringify({
      ok: true,
      dshHome: KEEP ? home : '<isolated temp removed>',
      connectorStatusHttp: statusAfter.status,
      forgeBundle: enabled.target,
      forgePanelBaseline: probe,
      connectorForgeAdapter: adapter,
    }, null, 2))
  } finally {
    stopTree(child)
    await new Promise((resolve) => setTimeout(resolve, 300))
    if (!KEEP) {
      await rm(home, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 })
    }
  }
}

await main()
