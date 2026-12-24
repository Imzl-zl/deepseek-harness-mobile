/** 官方内置插件配置 registry（`plugin.builtinConfigs` / `plugin.saveBuiltinConfig`）。 */
import assert from 'node:assert/strict'
import { test } from 'node:test'

import { createHandlers } from '../src/handlers.js'
import type { HandlerDeps } from '../src/handlers.js'
import { createBuiltinConfigsFace } from '../src/dsh/builtin-configs.js'
import { pluginConfigsAvailable, readCaps } from '../src/dsh/caps.js'
import { SettingsConflictError } from '../src/dsh/settings-face.js'
import type { SettingsConfigPort, SettingsConfigView } from '../src/dsh/settings.js'
import { createDispatcher, IDEMPOTENT_METHODS } from '../src/protocol/methods.js'

function snap(
  ns: string,
  value: unknown,
  base?: unknown,
  user: unknown = {},
): SettingsConfigView {
  return {
    ns,
    revision: 0,
    value,
    base: base === undefined ? structuredClone(value) : base,
    user,
  }
}

function portOf(rows: SettingsConfigView[]): SettingsConfigPort & {
  calls: { ns: string; ops: readonly unknown[]; revision: number }[]
} {
  const calls: { ns: string; ops: readonly unknown[]; revision: number }[] = []
  return {
    calls,
    describe: () => rows.map((row) => ({ ...row })),
    async mutate(ns, ops, expectedRevision) {
      calls.push({ ns, ops, revision: expectedRevision })
      const row = rows.find((item) => item.ns === ns)
      if (row === undefined) throw new Error('missing ns')
      for (const op of ops) {
        const key = op.path[0] as string
        const user = row.user as Record<string, unknown>
        const value = row.value as Record<string, unknown>
        const base = row.base as Record<string, unknown>
        if (op.op === 'set') {
          value[key] = op.value
          user[key] = op.value
        } else {
          value[key] = base[key]
          delete user[key]
        }
      }
      row.revision += 1
    },
  }
}

function fixtureRows(): SettingsConfigView[] {
  return [
    snap('agent-loop', { maxParallelToolCalls: 10 }),
    snap('pwsh-sandbox', { timeoutMs: 120000, maxOutputBytes: 64000 }),
    snap('subagent', { maxDepth: 1, maxActiveSubagents: 8 }),
    snap('subagent-model-selection-settings', {
      enabled: false,
      allowedModels: [],
    }, { enabled: false, allowedModels: [] }),
  ]
}

test('list：只列被服务的 namespace；shell 在 Windows 选 pwsh-sandbox、缺了退 bash-sandbox', () => {
  const face = createBuiltinConfigsFace(portOf(fixtureRows()))
  const groups = face.list()
  assert.deepEqual(groups.map((g) => g.id), ['agent-loop', 'shell', 'subagent'])
  const shell = groups[1]!
  assert.equal(shell.sections[0]!.ns, 'pwsh-sandbox')
  assert.equal(shell.sections[0]!.fields[0]!.value, 120000)
  assert.equal(shell.sections[0]!.fields[0]!.defaultValue, 120000)
  assert.equal(shell.sections[0]!.fields[0]!.overridden, false)

  const posix = createBuiltinConfigsFace(
    portOf([snap('bash-sandbox', { timeoutMs: 1, maxOutputBytes: 2 })]),
  )
  assert.equal(posix.list()[0]!.sections[0]!.ns, 'bash-sandbox')
})

test('list：覆盖标记看 user 的 presence；缺 subagent 时整组不出现', () => {
  const rows = fixtureRows()
  rows[0] = snap('agent-loop', { maxParallelToolCalls: 3 }, { maxParallelToolCalls: 10 }, { maxParallelToolCalls: 3 })
  const groups = createBuiltinConfigsFace(portOf(rows)).list()
  assert.equal(groups[0]!.sections[0]!.fields[0]!.value, 3)
  assert.equal(groups[0]!.sections[0]!.fields[0]!.defaultValue, 10)
  assert.equal(groups[0]!.sections[0]!.fields[0]!.overridden, true)

  const onlyLoop = createBuiltinConfigsFace(portOf([rows[0]!])).list()
  assert.deepEqual(onlyLoop.map((g) => g.id), ['agent-loop'])
})

test('save：set 走 mutate 的 set 并回读；unset 是 reset 并回默认值', async () => {
  const port = portOf(fixtureRows())
  const face = createBuiltinConfigsFace(port)
  const saved = await face.save({
    groupId: 'agent-loop',
    sectionId: 'values',
    ops: [{ path: ['maxParallelToolCalls'], value: 3 }],
    expectedRevision: 0,
  })
  assert.deepEqual(port.calls[0], {
    ns: 'agent-loop',
    ops: [{ op: 'set', path: ['maxParallelToolCalls'], value: 3 }],
    revision: 0,
  })
  assert.equal(saved.sections[0]!.fields[0]!.value, 3)
  assert.equal(saved.sections[0]!.fields[0]!.overridden, true)
  assert.equal(saved.sections[0]!.revision, 1)

  const reset = await face.save({
    groupId: 'agent-loop',
    sectionId: 'values',
    ops: [{ path: ['maxParallelToolCalls'], reset: true }],
    expectedRevision: 1,
  })
  assert.deepEqual(port.calls[1]!.ops, [{ op: 'unset', path: ['maxParallelToolCalls'] }])
  assert.equal(reset.sections[0]!.fields[0]!.value, 10)
  assert.equal(reset.sections[0]!.fields[0]!.overridden, false)
})

test('save：只认 registry 的字段 path；未注册 / 空 ops 是 gateway/bad-request', async () => {
  const port = portOf(fixtureRows())
  const face = createBuiltinConfigsFace(port)
  await assert.rejects(
    face.save({
      groupId: 'agent-loop',
      sectionId: 'values',
      ops: [{ path: ['notAField'], value: 1 }],
      expectedRevision: 0,
    }),
    (error: unknown) => (error as { code?: string }).code === 'gateway/bad-request',
  )
  await assert.rejects(
    face.save({ groupId: 'nope', sectionId: 'values', ops: [], expectedRevision: 0 }),
    (error: unknown) => (error as { code?: string }).code === 'gateway/bad-request',
  )
  assert.equal(port.calls.length, 0)
})

test('save：宿主 SETTINGS_CONFLICT 变 SettingsConflictError（handler 再抬成 settings/conflict）', async () => {
  const port: SettingsConfigPort = {
    describe: () => fixtureRows(),
    mutate: async () => {
      throw Object.assign(new Error('stale'), { code: 'SETTINGS_CONFLICT' })
    },
  }
  await assert.rejects(
    createBuiltinConfigsFace(port).save({
      groupId: 'agent-loop',
      sectionId: 'values',
      ops: [{ path: ['maxParallelToolCalls'], value: 3 }],
      expectedRevision: 0,
    }),
    (error: unknown) => error instanceof SettingsConflictError,
  )
})

test('handler：plugin.builtinConfigs 读；plugin.saveBuiltinConfig 带键并回 {group}', async () => {
  const port = portOf(fixtureRows())
  const handlers = createHandlers({
    sessions: { list: async () => [] } as never,
    aliases: { ensure: async () => 'sid_1', sessionOf: () => undefined } as never,
    caps: () => ({}) as never,
    aliasVersion: () => 0,
    devices: () => [],
    builtinConfigs: createBuiltinConfigsFace(port),
  } as unknown as HandlerDeps)
  const list = await handlers['plugin.builtinConfigs']!({}, undefined as never)
  assert.equal((list as { groups: unknown[] }).groups.length, 3)

  assert.equal(IDEMPOTENT_METHODS.has('plugin.saveBuiltinConfig'), true)
  assert.equal(IDEMPOTENT_METHODS.has('plugin.builtinConfigs'), false)
  const reply = await createDispatcher(handlers).dispatch({
    method: 'plugin.saveBuiltinConfig',
    params: {
      groupId: 'agent-loop',
      sectionId: 'values',
      ops: [{ path: ['maxParallelToolCalls'], value: 3 }],
      expectedRevision: 0,
    },
    requestId: 'cfg-1',
  })
  assert.equal(reply.ok, true)
  assert.equal((reply.ok === true ? (reply.result as { group: { id: string } }).group.id : ''), 'agent-loop')
})

test('caps.pluginConfigs：pluginManager 与 settings 都在才 true', () => {
  const both = { get: (key: string) => (key === 'pluginManager' || key === 'settings' ? {} : undefined) } as never
  assert.equal(pluginConfigsAvailable(both), true)
  assert.equal(readCaps(both).pluginConfigs, true)
  const onlyManager = { get: (key: string) => (key === 'pluginManager' ? {} : undefined) } as never
  assert.equal(pluginConfigsAvailable(onlyManager), false)
  assert.equal(readCaps(onlyManager).pluginConfigs, false)
})
