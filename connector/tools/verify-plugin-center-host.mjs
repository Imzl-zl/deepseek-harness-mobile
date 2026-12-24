#!/usr/bin/env node
/**
 * 在**隔离 DSH_HOME** 下验证插件中心用到的 rc5 宿主面（不碰日常 profile）。
 *
 * 覆盖：settings.describe → settings.mutate → 重读（agent-loop / subagent /
 * subagent-model-selection-settings）、pluginManager.listBundles 的真实 official /
 * optional 计数，以及 pluginManager.setBundleEnabled 的启停+回读。
 *
 * 用法：node connector/tools/verify-plugin-center-host.mjs
 * 要求本机 PATH 上有 `dsh`（或设 DSH_BIN 指向 dsh 可执行文件）。
 * KEEP_PLUGIN_CENTER_TMP=1 可保留临时 DSH_HOME 供查证。
 */
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { mkdtemp, rm } from 'node:fs/promises'
import net from 'node:net'
import os from 'node:os'
import path from 'node:path'

const KEEP = process.env.KEEP_PLUGIN_CENTER_TMP === '1'
const DSH = process.env.DSH_BIN || 'dsh'
const TIMEOUT_MS = 60_000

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
    const text = output()
    const match = text.match(/dsh web:\s+(http:\/\/127\.0\.0\.1:\d+\/\?token=[A-Za-z0-9_-]+)/u)
    if (match !== null) {
      const url = new URL(match[1])
      assert.equal(Number(url.port), port, 'dsh 必须在指定端口启动')
      return match[1]
    }
    await new Promise((resolve) => setTimeout(resolve, 100))
  }
  throw new Error(`等待 dsh web 地址超时：\n${output()}`)
}

async function main() {
  const home = await mkdtemp(path.join(os.tmpdir(), 'dsh-plugin-center-host-'))
  const port = await freePort()
  let output = ''
  const child = spawn(
    DSH,
    ['--profile', 'web', '--no-open', '--port', String(port)],
    {
      env: { ...process.env, DSH_HOME: home },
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
    assert.ok(cookie.length > 0, 'web 入口必须给出会话 cookie')

    let sequence = 0
    async function rpc(method, args) {
      sequence += 1
      const response = await fetch(`${base}/api/${method}`, {
        method: 'POST',
        headers: { 'content-type': 'application/json', cookie, origin: base },
        body: JSON.stringify({
          type: 'client-request',
          rpcId: `plugin-center-probe-${sequence}`,
          method,
          payload: { args },
        }),
      })
      if (!response.ok) throw new Error(`${method} HTTP ${response.status}`)
      const body = await response.json()
      if (body.result?.ok === false) {
        throw new Error(`${method} -> ${JSON.stringify(body.result)}`)
      }
      return body.result.value
    }

    async function describe(ns) {
      const described = await rpc('settings/describe', {})
      const row = described.namespaces.find((item) => item.ns === ns)
      assert.ok(row !== undefined, `settings.describe 必须包含 ${ns}`)
      return row
    }

    const described = await rpc('settings/describe', {})
    assert.ok(described.namespaces.length >= 30, 'settings.describe 应返回完整 namespace 表')

    const agentLoop = await describe('agent-loop')
    assert.equal(agentLoop.value.maxParallelToolCalls, 10)
    const agentSet = await rpc('settings/mutate', {
      ns: 'agent-loop',
      ops: [{ op: 'set', path: ['maxParallelToolCalls'], value: 3 }],
      expectedRevision: agentLoop.revision,
    })
    assert.equal(agentSet.value.maxParallelToolCalls, 3)
    assert.equal(agentSet.user.maxParallelToolCalls, 3)
    const agentReset = await rpc('settings/mutate', {
      ns: 'agent-loop',
      ops: [{ op: 'unset', path: ['maxParallelToolCalls'] }],
      expectedRevision: agentSet.revision,
    })
    assert.equal(agentReset.value.maxParallelToolCalls, 10)
    assert.equal(agentReset.user.maxParallelToolCalls, undefined)

    const subagent = await describe('subagent')
    assert.equal(subagent.value.maxDepth, 1)
    assert.equal(subagent.value.maxActiveSubagents, 8)
    const subagentSet = await rpc('settings/mutate', {
      ns: 'subagent',
      ops: [
        { op: 'set', path: ['maxDepth'], value: 2 },
        { op: 'set', path: ['maxActiveSubagents'], value: 4 },
      ],
      expectedRevision: subagent.revision,
    })
    assert.deepEqual(subagentSet.value, { maxDepth: 2, maxActiveSubagents: 4 })
    const subagentReset = await rpc('settings/mutate', {
      ns: 'subagent',
      ops: [
        { op: 'unset', path: ['maxDepth'] },
        { op: 'unset', path: ['maxActiveSubagents'] },
      ],
      expectedRevision: subagentSet.revision,
    })
    assert.deepEqual(subagentReset.value, { maxDepth: 1, maxActiveSubagents: 8 })

    const modelSettings = await describe('subagent-model-selection-settings')
    assert.equal(modelSettings.value.enabled, false)
    assert.deepEqual(modelSettings.value.allowedModels, [])
    const route = { provider: 'deepseek-official', model: 'deepseek-flash' }
    const modelSet = await rpc('settings/mutate', {
      ns: 'subagent-model-selection-settings',
      ops: [
        { op: 'set', path: ['enabled'], value: true },
        { op: 'set', path: ['allowedModels'], value: [route] },
        { op: 'set', path: ['defaultModel'], value: route },
      ],
      expectedRevision: modelSettings.revision,
    })
    assert.equal(modelSet.value.enabled, true)
    assert.deepEqual(modelSet.value.allowedModels, [route])
    assert.deepEqual(modelSet.value.defaultModel, route)
    const modelReset = await rpc('settings/mutate', {
      ns: 'subagent-model-selection-settings',
      ops: [
        { op: 'unset', path: ['enabled'] },
        { op: 'unset', path: ['allowedModels'] },
        { op: 'unset', path: ['defaultModel'] },
      ],
      expectedRevision: modelSet.revision,
    })
    assert.equal(modelReset.value.enabled, false)
    assert.deepEqual(modelReset.value.allowedModels, [])
    assert.ok(modelReset.value.defaultModel === undefined || modelReset.value.defaultModel === null)

    const bundles = await rpc('pluginManager/listBundles', {})
    // 官方 bundle 表随 DSH 版本增减（0.4.0-alpha.1 退役了 ralph bundle：29 → 28、optional 19 → 18），
    // 这里只断言"确实返回了完整官方表"，具体条目不写死；实质断言是下面那个官方可选 bundle 的启停闭环。
    const officialCount = bundles.filter((item) => item.official === true).length
    const officialOptionalCount = bundles.filter(
      (item) => item.official === true && item.optional === true,
    ).length
    assert.ok(bundles.length >= 28, `listBundles 应返回完整官方表，实际 ${bundles.length}`)
    assert.ok(officialCount >= 20, `official bundle 数应 >= 20，实际 ${officialCount}`)
    assert.ok(officialOptionalCount >= 18, `official optional bundle 数应 >= 18，实际 ${officialOptionalCount}`)

    const bundleName = '@deepseek-ai/dsh-experimental-session-titles-bundle'
    const before = bundles.find((item) => item.name === bundleName)
    assert.ok(before !== undefined)
    assert.equal(before.official, true)
    assert.equal(before.optional, true)
    assert.equal(before.enabled, false)
    const change = await rpc('pluginManager/setBundleEnabled', {
      name: bundleName,
      enabled: true,
    })
    assert.equal(change.application, 'applied')
    const enabledBundles = await rpc('pluginManager/listBundles', {})
    const after = enabledBundles.find((item) => item.name === bundleName)
    assert.equal(after.enabled, true)
    assert.ok(Array.isArray(after.rows) && after.rows.length > 0)
    const disabled = await rpc('pluginManager/setBundleEnabled', {
      name: bundleName,
      enabled: false,
    })
    assert.equal(disabled.application, 'applied')
    const disabledBundles = await rpc('pluginManager/listBundles', {})
    assert.equal(disabledBundles.find((item) => item.name === bundleName).enabled, false)

    console.log(JSON.stringify({
      ok: true,
      dshHome: KEEP ? home : '<isolated temp removed>',
      namespaces: described.namespaces.length,
      agentLoop: { default: 10, wrote: 3, reset: 10 },
      subagent: { default: { maxDepth: 1, maxActiveSubagents: 8 }, wrote: { maxDepth: 2, maxActiveSubagents: 4 } },
      modelSelection: { enabled: true, allowedModels: 1, defaultModel: route },
      bundles: {
        total: bundles.length,
        official: officialCount,
        officialOptional: officialOptionalCount,
        toggled: bundleName,
      },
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
