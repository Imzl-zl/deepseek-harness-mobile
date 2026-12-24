/**
 * 会话行 forge 徽标（ADR-0416）连接器侧回归：
 *
 * 1. `createForgeStatesPort` 懒订阅 `forgePanel.changeRequestStates(signal)`：
 *    空 URL 不开流、首次有 URL 等首帧 baseline、后续 changed 更新内存并回调 `onChanged`、
 *    `internal/service` 热启停可切走再重连、流异常清空并通知上层且不阻断 `session.list`、
 *    `dispose()` 干净收口（由挂载步骤的 abort / undo 调，不依赖 `ctx.effect`）。
 * 2. `session.list`：白名单放行 `forgeWorktree` / `forgeChangeRequests`，顶层可选
 *    `forgeChangeRequestStates` 只收录当前页未 `dismissed` 的 URL 对应已知状态；
 *    非 forge 会话与全部 dismissed 时不写出该键。
 */
import assert from 'node:assert/strict'
import { test } from 'node:test'

import type { Context } from '@deepseek-ai/cordis'
import type { SessionController } from '@deepseek-ai/dsh-api-session-controller'
import type { SessionSummary } from '@deepseek-ai/dsh-api-session-controller/types'

import {
  createForgeStatesPort,
  type ForgeChangeRequestListState,
  type ForgeChangeRequestStatesFrame,
} from '../src/dsh/forge.js'
import { createSessionsAdapter } from '../src/dsh/sessions.js'
import { createHandlers } from '../src/handlers.js'
import { CAPS } from './support/fixture-handlers.js'
import { createFakeAliases } from './support/fake-aliases.js'

const PR_MERGED: ForgeChangeRequestListState = {
  url: 'https://github.com/org/repo/pull/41',
  number: 41,
  title: 'chore(release): 2.1.0',
  state: 'merged',
  draft: false,
  checksRollup: 'success',
  reviewDecision: 'none',
  mergeability: 'unknown',
}

const PR_OPEN: ForgeChangeRequestListState = {
  url: 'https://github.com/org/repo/pull/42',
  number: 42,
  title: 'feat: forge badges',
  state: 'open',
  draft: false,
  checksRollup: 'pending',
  reviewDecision: 'review-required',
  mergeability: 'mergeable',
}

interface FakeStreamController {
  push(frame: ForgeChangeRequestStatesFrame): void
  fail(error: Error): void
  end(): void
  aborted: boolean
}

function createFakeContext() {
  let forgePanel: unknown = undefined
  const serviceListeners = new Set<(name: string) => void>()
  const warnings: unknown[][] = []

  const ctx = {
    get(key: string) {
      return key === 'forgePanel' ? forgePanel : undefined
    },
    on(event: string, listener: (name: string) => void) {
      if (event === 'internal/service') serviceListeners.add(listener)
      return () => {
        serviceListeners.delete(listener)
      }
    },
    logger: {
      warn(...args: unknown[]) {
        warnings.push(args)
      },
    },
  } as unknown as Context

  return {
    ctx,
    warnings,
    setForgePanel(svc: unknown) {
      forgePanel = svc
      for (const listener of serviceListeners) listener('forgePanel')
    },
  }
}

function createFakeForgePanel() {
  let streamCount = 0
  const controllers: FakeStreamController[] = []
  const service = {
    changeRequestStates(signal: AbortSignal): AsyncIterable<ForgeChangeRequestStatesFrame> {
      streamCount += 1
      const queue: Array<
        | { kind: 'frame'; frame: ForgeChangeRequestStatesFrame }
        | { kind: 'error'; error: Error }
        | { kind: 'end' }
      > = []
      let wake: (() => void) | undefined
      const ctrl: FakeStreamController = {
        aborted: signal.aborted,
        push(frame) {
          queue.push({ kind: 'frame', frame })
          wake?.()
        },
        fail(error) {
          queue.push({ kind: 'error', error })
          wake?.()
        },
        end() {
          queue.push({ kind: 'end' })
          wake?.()
        },
      }
      signal.addEventListener('abort', () => {
        ctrl.aborted = true
        wake?.()
      }, { once: true })
      controllers.push(ctrl)

      return {
        async *[Symbol.asyncIterator]() {
          while (!signal.aborted) {
            if (queue.length === 0) {
              await new Promise<void>((resolve) => {
                wake = resolve
              })
              wake = undefined
              continue
            }
            const item = queue.shift()!
            if (item.kind === 'error') throw item.error
            if (item.kind === 'end') return
            yield item.frame
          }
        },
      }
    },
  }
  return {
    service,
    get streamCount() {
      return streamCount
    },
    latest() {
      return controllers[controllers.length - 1]
    },
  }
}

test('createForgeStatesPort：空 URL 不开流；首次有 URL 才启动并等待 baseline，changed 触发回调并支持 dispose', async () => {
  const fake = createFakeContext()
  const panel = createFakeForgePanel()
  fake.setForgePanel(panel.service)
  let changedCalls = 0

  const port = createForgeStatesPort(fake.ctx, {
    onChanged: () => {
      changedCalls += 1
    },
  })

  assert.deepEqual(await port.statesFor([]), {})
  assert.equal(panel.streamCount, 0, '空 URL 不应启动 forgePanel 流')

  const pending = port.statesFor([PR_MERGED.url, 'https://github.com/org/repo/pull/999'])
  assert.equal(panel.streamCount, 1)
  panel.latest()!.push({ type: 'baseline', states: [PR_MERGED, PR_OPEN] })

  const first = await pending
  assert.deepEqual(first, { [PR_MERGED.url]: PR_MERGED })
  assert.equal(changedCalls, 0, '首帧 baseline 不应触发 changed 通知')

  // 后续 changed 帧更新内存并通知上层刷新
  const updated: ForgeChangeRequestListState = { ...PR_OPEN, state: 'merged' }
  panel.latest()!.push({ type: 'changed', states: [updated] })
  await new Promise((resolve) => setTimeout(resolve, 10))

  assert.equal(changedCalls, 1)
  assert.deepEqual(await port.statesFor([PR_OPEN.url]), { [PR_OPEN.url]: updated })
  assert.equal(panel.streamCount, 1, '已启动的长流应复用，不每次重开')

  await port.dispose()
  assert.equal(panel.latest()!.aborted, true, 'dispose 必须中止底层流')
  await port.dispose()
})

test('createForgeStatesPort：forgePanel 热卸载清空并中止流，重装后下次请求可重新连上', async () => {
  const fake = createFakeContext()
  const panel = createFakeForgePanel()
  fake.setForgePanel(panel.service)
  let changedCalls = 0
  const port = createForgeStatesPort(fake.ctx, {
    onChanged: () => {
      changedCalls += 1
    },
  })

  const pending = port.statesFor([PR_MERGED.url])
  panel.latest()!.push({ type: 'baseline', states: [PR_MERGED] })
  assert.deepEqual(await pending, { [PR_MERGED.url]: PR_MERGED })

  // 热停用 forge bundle
  const firstStream = panel.latest()!
  fake.setForgePanel(undefined)
  assert.equal(firstStream.aborted, true)
  assert.equal(changedCalls, 1, '热停用 forgePanel 必须通知手机刷新列表')
  assert.deepEqual(await port.statesFor([PR_MERGED.url]), {})

  // 重新启用 forge bundle
  fake.setForgePanel(panel.service)
  assert.equal(changedCalls, 2, '热启用 forgePanel 必须通知手机刷新列表')
  const pendingAgain = port.statesFor([PR_OPEN.url])
  assert.equal(panel.streamCount, 2)
  panel.latest()!.push({ type: 'baseline', states: [PR_OPEN] })
  assert.deepEqual(await pendingAgain, { [PR_OPEN.url]: PR_OPEN })

  await port.dispose()
})

test('createForgeStatesPort：同步抛错与运行期异常退出都清空旧缓存并可重连，不阻断 session.list', async () => {
  const fake = createFakeContext()
  const panel = createFakeForgePanel()
  let throwSync = true
  fake.setForgePanel({
    changeRequestStates(signal: AbortSignal) {
      if (throwSync) throw new Error('sync boom')
      return panel.service.changeRequestStates(signal)
    },
  })
  let changedCalls = 0
  const port = createForgeStatesPort(fake.ctx, {
    onChanged: () => {
      changedCalls += 1
    },
  })

  // 1) 同步抛错：不锁死 active，记日志并返回空
  assert.deepEqual(await port.statesFor([PR_MERGED.url]), {})
  assert.equal(fake.warnings.length, 1, '同步失败必须留声')

  // 2) 下次请求应能重连成功拿到 baseline
  throwSync = false
  const connected = port.statesFor([PR_MERGED.url])
  panel.latest()!.push({ type: 'baseline', states: [PR_MERGED] })
  assert.deepEqual(await connected, { [PR_MERGED.url]: PR_MERGED })

  // 3) 运行期异常退出后清空旧缓存，重连前不再返回过期状态
  panel.latest()!.fail(new Error('storage broken'))
  await new Promise((resolve) => setTimeout(resolve, 10))
  assert.equal(changedCalls, 1, '流异常退出必须通知上层刷新，否则手机会一直保留旧徽标')
  throwSync = true
  assert.deepEqual(await port.statesFor([PR_MERGED.url]), {})
  assert.ok(fake.warnings.length >= 2)

  await port.dispose()
})

test('session.list：白名单透传 forgeWorktree / forgeChangeRequests，且只为当前页未 dismissed URL 附带状态', async () => {
  const dshSid = (id: string) => id as SessionSummary['sessionId']
  const items: SessionSummary[] = [
    {
      agentAvailable: true,
      sessionId: dshSid('dsh-forge-1'),
      updatedAt: 300,
      running: false,
      blank: false,
      projections: {
        kind: 'sequenced',
        asOfSeq: 5,
        values: {
          title: '工作树会话',
          forgeWorktree: {
            path: '/repo/.worktrees/dsh-1',
            branch: 'dsh-feat-1',
            from: 'origin/main',
            baseCommit: 'abc1234',
            repositoryRoot: '/repo',
          },
          forgeChangeRequests: [
            { url: PR_MERGED.url, origin: 'created', dismissed: false },
            { url: 'https://github.com/org/repo/pull/99', origin: 'referenced', dismissed: true },
          ],
        },
      } as unknown as SessionSummary['projections'],
    },
    {
      agentAvailable: true,
      sessionId: dshSid('dsh-forge-2'),
      updatedAt: 200,
      running: false,
      blank: false,
      projections: {
        kind: 'cached',
        asOfSeq: 3,
        values: {
          title: '第二页 PR 会话',
          forgeChangeRequests: [{ url: PR_OPEN.url, origin: 'tracked', dismissed: false }],
        },
      } as unknown as SessionSummary['projections'],
    },
  ]

  const askedUrls: string[][] = []
  const handlers = createHandlers({
    caps: () => ({ ...CAPS }),
    aliasVersion: () => 1,
    devices: () => [],
    sessions: createSessionsAdapter({
      list: async () => ({ items }),
    } as unknown as SessionController),
    aliases: createFakeAliases({ sidFor: (id) => `sid_${id}` }),
    forge: {
      async statesFor(urls) {
        askedUrls.push([...urls])
        const out: Record<string, ForgeChangeRequestListState> = {}
        for (const url of urls) {
          if (url === PR_MERGED.url) out[url] = PR_MERGED
          if (url === PR_OPEN.url) out[url] = PR_OPEN
        }
        return out
      },
      async dispose() {},
    },
  })

  // 只取第 1 页（limit: 1）：只查 dsh-forge-1 的未 dismissed URL，不泄露第 2 页的 PR_OPEN
  const page1 = (await handlers['session.list']!({ limit: 1 }, {})) as {
    sessions: Array<{ projections?: { values: Record<string, unknown> } }>
    forgeChangeRequestStates?: Record<string, ForgeChangeRequestListState>
  }
  assert.equal(page1.sessions.length, 1)
  assert.deepEqual(askedUrls, [[PR_MERGED.url]])
  assert.deepEqual(page1.sessions[0]?.projections?.values.forgeWorktree, {
    path: '/repo/.worktrees/dsh-1',
    branch: 'dsh-feat-1',
    from: 'origin/main',
    baseCommit: 'abc1234',
    repositoryRoot: '/repo',
  })
  assert.deepEqual(page1.sessions[0]?.projections?.values.forgeChangeRequests, [
    { url: PR_MERGED.url, origin: 'created', dismissed: false },
    { url: 'https://github.com/org/repo/pull/99', origin: 'referenced', dismissed: true },
  ])
  assert.deepEqual(page1.forgeChangeRequestStates, { [PR_MERGED.url]: PR_MERGED })

  // 非 forge 会话：不附带 forgeChangeRequestStates 键
  const plainHandlers = createHandlers({
    caps: () => ({ ...CAPS }),
    aliasVersion: () => 1,
    devices: () => [],
    sessions: createSessionsAdapter({
      list: async () => ({
        items: [{ agentAvailable: false, sessionId: dshSid('dsh-plain'), updatedAt: 100, running: false, blank: false }],
      }),
    } as unknown as SessionController),
    aliases: createFakeAliases({ sidFor: (id) => `sid_${id}` }),
    forge: {
      async statesFor() {
        throw new Error('无绑定会话不应调用 statesFor')
      },
      async dispose() {},
    },
  })
  const plain = (await plainHandlers['session.list']!({}, {})) as Record<string, unknown>
  assert.equal('forgeChangeRequestStates' in plain, false)
})
