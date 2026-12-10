/**
 * 本地同输入差分 + 短基准：pnpm exec tsx tools/benchmark-session-paths.ts
 * HEAD 原版仅在内存剥离类型、改写 import URL 后加载；不写回源码、不使用网络。
 * Note: 准入与局限见 .agents/notes/implemented/2026-12-10-connector-session-hot-paths.md。
 */
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'
import { performance } from 'node:perf_hooks'
import { fileURLToPath } from 'node:url'
import type { createSessionBuffer, SessionBuffer } from '../src/session-buffer.js'
import type {
  createSessionSubscriptions, SessionFollowSource, SessionOutbound,
} from '../src/session-subscriptions.js'
import type { SessionFrame } from '../src/dsh/sessions.js'

const started = performance.now()
const root = fileURLToPath(new URL('../../', import.meta.url))
const git = (...args: string[]): string => execFileSync('git', args, {
  cwd: root, encoding: 'utf8', timeout: 10_000,
})
const head = git('rev-parse', 'HEAD').trim()
const original = (path: string): string => git('show', `${head}:${path}`)

async function fromText(path: string, source: string): Promise<Record<string, unknown>> {
  const location = new URL(`../../${path}`, import.meta.url)
  const javascript = stripTypeScriptTypes(source, { mode: 'strip' })
    .replace(/(\bfrom\s*['"])(\.[^'"]+)(['"])/g, (_match, before, specifier, after) =>
      `${before}${new URL(specifier.replace(/\.js$/, '.ts'), location).href}${after}`)
  return import(`data:text/javascript;base64,${Buffer.from(javascript).toString('base64')}`)
}

// 共用骨架不能悄悄成为差分的第二个变量（仅忽略工作树的 CRLF）。
assert.equal(
  readFileSync(new URL('../src/subscriptions.ts', import.meta.url), 'utf8').replace(/\r\n/g, '\n'),
  original('connector/src/subscriptions.ts').replace(/\r\n/g, '\n'),
)
// 两版走同一个加载路径，避免 tsx source-map / 模块形式成为微基准的混杂变量。
const paths = ['connector/src/session-buffer.ts', 'connector/src/session-subscriptions.ts'] as const
const loaded = []
for (const readSource of [original, (path: string) => readFileSync(new URL(`../../${path}`, import.meta.url), 'utf8')]) {
  loaded.push({
    buffer: (await fromText(paths[0], readSource(paths[0]))).createSessionBuffer as typeof createSessionBuffer,
    subscriptions: (await fromText(paths[1], readSource(paths[1]))).createSessionSubscriptions as typeof createSessionSubscriptions,
  })
}
const versions = [
  { name: 'HEAD', ...loaded[0]! },
  { name: 'working', ...loaded[1]! },
]
const flush = (): Promise<void> => new Promise((resolve) => setImmediate(resolve))
const budget = (): void => {
  assert.ok(performance.now() - started < 25_000, '本地 probe 超过 25 秒预算')
}
const event = (seq: number) => ({
  type: 'user/message', seq, time: seq,
  data: { text: '会话正文 abcXYZ🙂'.repeat(16) },
})
const opening = (seqs: readonly number[], cursor: number, hasMore = true): SessionFrame => ({
  kind: 'opening', cursor, hasMore, header: { id: 'dsh-1' },
  records: seqs.map((seq) => ({ event: event(seq) })),
} as never)
const live = (attemptId: string, type: string, index = 0): SessionFrame => ({
  kind: 'live', frame: {
    type, attemptId, index, turn: 1, step: 0, time: 1,
    chunk: { text: '实时输出' }, outcome: 'completed',
  },
} as never)
function seed(buffer: SessionBuffer, seqs: readonly number[]): void {
  for (const seq of seqs) buffer.record('s', { seq, body: JSON.stringify(event(seq)) })
}

let bufferChecks = 0
function equalBuffers(buffers: SessionBuffer[], since: readonly number[]): void {
  assert.deepEqual(buffers[1]!.stats, buffers[0]!.stats)
  for (const cursor of since) {
    assert.deepEqual(buffers[1]!.tailFrom('s', cursor), buffers[0]!.tailFrom('s', cursor), `since=${cursor}`)
    bufferChecks += 1
  }
}
function equalAck(buffers: SessionBuffer[], device: string, seq: number): void {
  assert.equal(buffers[1]!.ack('s', device, seq), buffers[0]!.ack('s', device, seq))
}
for (const offset of [0, 2 ** 32, Number.MAX_SAFE_INTEGER - 8]) {
  for (let mask = 0; mask < 256; mask += 1) {
    const paired = ['a', 'b']
    const online = ['a', 'b']
    const buffers = versions.map((version) => version.buffer({
      pairedDevices: () => paired, onlineDevices: () => online,
    }))
    const seqs = Array.from({ length: 8 }, (_, i) => offset + i + 1)
      .filter((_seq, i) => (mask & (1 << i)) !== 0)
    for (const buffer of buffers) {
      seed(buffer, seqs)
      if (seqs.length > 0) seed(buffer, [seqs.at(-1)!, seqs[0]!]) // 重复 / 倒退
    }
    const since = [offset - 1, ...Array.from({ length: 9 }, (_, i) => offset + i)]
      .filter((value) => Number.isSafeInteger(value) && value >= 0)
    equalBuffers(buffers, since)
    equalAck(buffers, 'a', offset + 4) // 在线、未确认的 b 仍保护 0
    equalBuffers(buffers, since)
    equalAck(buffers, 'b', offset + 2)
    equalBuffers(buffers, since)
    paired.pop() // 吊销 b 后，旧 ack 不再占坑
    online.pop()
    equalAck(buffers, 'a', offset + 4)
    equalBuffers(buffers, since)
    equalAck(buffers, 'a', seqs.at(-1) ?? 0)
    equalBuffers(buffers, since)
    for (const buffer of buffers) buffer.forget('s')
    equalBuffers(buffers, since)
    budget()
  }
}
for (const limits of [{ maxFrames: 2 }, { maxBytes: 5 }]) {
  const buffers = versions.map((version) => version.buffer({ pairedDevices: () => ['a'], ...limits }))
  for (const buffer of buffers) {
    buffer.record('s', { seq: 0, body: '' }) // 已创建但为空；水位仍为 0
  }
  equalBuffers(buffers, [0, 1, -1, 0.5, Number.NaN])
  for (const buffer of buffers) {
    for (const seq of [1, 2, 3, 4]) buffer.record('s', { seq, body: '界' })
  }
  equalBuffers(buffers, [0, 1, 3, 4, 5, -1, 0.5, Number.NaN, Infinity])
  equalAck(buffers, 'a', 3)
  equalBuffers(buffers, [0, 2, 3, 4, 5])
  equalAck(buffers, 'a', 4)
  equalBuffers(buffers, [3, 4, 5])
}
// 首尾仍匹配时，中间事件被调用方改坏也必须拒绝；不以首尾检查替代逐条验证。
const damaged = versions.map((version) => {
  const buffer = version.buffer({ pairedDevices: () => ['a'] })
  const events = [1, 2, 3, 4, 5, 6].map((seq) => ({ seq, body: String(seq) }))
  for (const item of events) buffer.record('s', item)
  events[3]!.seq = 4.5
  return buffer
})
equalBuffers(damaged, [0, 1, 2, 3, 4, 5, 6])

async function subscriptionTrace(version: typeof versions[number], config: {
  seqs: number[]; since?: number; maxFrames?: number; pause?: boolean; abortPaused?: boolean
}) {
  const buffer = version.buffer({ pairedDevices: () => ['a'], maxFrames: config.maxFrames })
  seed(buffer, config.seqs)
  const batches = [
    [opening([1, 2, 3, 4, 5, 6, 7], 7),
      { kind: 'event', event: event(8) }, { kind: 'event', event: event(8) },
      live('A', 'start'), live('A', 'chunk', 1), live('A', 'end', 2), live('B', 'start')],
    [opening([1, 2, 3, 4, 5, 6, 7, 8, 9], 9, false), live('A', 'chunk', 3), live('C', 'start')],
  ] as SessionFrame[][]
  const calls: unknown[] = []
  const aborted: boolean[] = []
  const source: SessionFollowSource = {
    async *follow(request, signal) {
      const frames = batches[calls.length]
      assert.ok(frames !== undefined)
      calls.push(request)
      try {
        for (const frame of frames) {
          if (signal.aborted) return
          yield frame
        }
        await new Promise<void>((resolve) => {
          if (signal.aborted) resolve()
          else signal.addEventListener('abort', () => resolve(), { once: true })
        })
      } finally { aborted.push(signal.aborted) }
    },
  }
  const sent: SessionOutbound[] = []
  const attempts: SessionOutbound[] = []
  const changes: string[][] = []
  let paused: SessionOutbound | undefined
  let didPause = false
  let release: (() => void) | undefined
  const subscriptions = version.subscriptions({
    source, buffer, addressOf: async (sessionId) => ({ kind: 'session', sessionId } as never),
    pendingOf: () => config.abortPaused ? [] : [{ seq: 2, body: '{"pending":true}' }],
    onChange: (sids) => changes.push([...sids]),
    send: (frame) => {
      attempts.push(frame)
      if ((config.pause || config.abortPaused) && !didPause) {
        paused = frame
        didPause = true
        return 'paused'
      }
      if (paused !== undefined) {
        assert.equal(frame, paused, '背压必须重试同一帧对象')
        paused = undefined
      }
      sent.push(frame)
      return 'sent'
    },
    waitWritable: () => config.abortPaused
      ? new Promise<void>((resolve) => { release = resolve }) : Promise.resolve(),
  })
  const replies = [await subscriptions.subscribe({ sid: 's', dshSessionId: 'dsh-1', since: config.since })]
  if (config.abortPaused) {
    subscriptions.stopAll()
    assert.ok(release !== undefined)
    release()
  } else {
    await flush()
    replies.push(await subscriptions.subscribe({ sid: 's', dshSessionId: 'dsh-1' })) // 幂等复用
    subscriptions.unsubscribe('s')
    await flush()
    replies.push(await subscriptions.subscribe({ sid: 's', dshSessionId: 'dsh-1', since: 7 }))
    await flush()
    subscriptions.stopAll()
  }
  await flush()
  return {
    sent, attempts, replies, changes, calls, aborted,
    cursor: subscriptions.cursorOf('s'), active: subscriptions.active, sids: subscriptions.sids(),
    stats: buffer.stats, tail: buffer.tailFrom('s', 7),
  }
}
let subscriptionChecks = 0
for (const config of [
  { seqs: [] }, { seqs: [1, 2, 3, 4, 5], since: 4 },
  { seqs: [1, 3, 4], since: 1 }, { seqs: [1, 2, 3, 4], since: 1, maxFrames: 2 },
  { seqs: [1, 2, 3, 4, 5], since: 4, pause: true }, { seqs: [], abortPaused: true },
]) {
  assert.deepEqual(await subscriptionTrace(versions[1]!, config), await subscriptionTrace(versions[0]!, config))
  subscriptionChecks += 1
}

const median = (values: number[]): number => [...values].sort((a, b) => a - b)[Math.floor(values.length / 2)]!
let checksum = 0
const rows: Record<string, unknown>[] = []
for (const size of [1, 8, 500, 10_000]) {
  const seqs = Array.from({ length: size }, (_, i) => i + 1)
  const buffers = versions.map((version) => {
    const buffer = version.buffer({ pairedDevices: () => ['a'] })
    seed(buffer, seqs)
    return buffer
  })
  for (const mode of ['tail-1', ...(size === 10_000 ? ['tail-500'] : []), 'all']) {
    const count = mode === 'all' ? size : mode === 'tail-500' ? 500 : 1
    const since = size - count
    const iterations = size <= 8 ? 100_000 : size === 500 ? 5_000 : mode === 'all' ? 100 : 300
    const samples: number[][] = [[], []]
    for (const buffer of buffers) {
      for (let i = 0; i < 2_000; i += 1) checksum += buffer.tailFrom('s', since)!.length
    }
    for (let sample = 0; sample < 5; sample += 1) {
      for (const index of sample % 2 === 0 ? [0, 1] : [1, 0]) {
        const begin = performance.now()
        for (let i = 0; i < iterations; i += 1) checksum += buffers[index]!.tailFrom('s', since)!.length
        samples[index]!.push((performance.now() - begin) * 1000 / iterations)
      }
      budget()
    }
    const reads = versions.map((version) => {
      let readCount = 0
      const buffer = version.buffer({ pairedDevices: () => ['a'] })
      for (const seq of seqs) buffer.record('s', { get seq() { readCount += 1; return seq }, body: '' })
      readCount = 0
      assert.equal(buffer.tailFrom('s', since)!.length, count)
      return readCount
    })
    const oldUs = median(samples[0]!)
    const newUs = median(samples[1]!)
    rows.push({ path: 'tailFrom', size, mode, iterations, oldUs, newUs, speedup: oldUs / newUs, seqReads: reads })
  }
}

async function replay(version: typeof versions[number], buffer: SessionBuffer, frame: SessionFrame, since?: number, capture = false) {
  let finish: () => void = () => {}
  const finished = new Promise<void>((resolve) => { finish = resolve })
  const source: SessionFollowSource = {
    async *follow(_request, signal) {
      try {
        yield frame
        await new Promise<void>((resolve) => {
          if (signal.aborted) resolve()
          else signal.addEventListener('abort', () => resolve(), { once: true })
        })
      } finally { finish() }
    },
  }
  let count = 0
  let bytes = 0
  const frames: SessionOutbound[] = []
  const subscriptions = version.subscriptions({
    source, buffer, addressOf: async (sessionId) => ({ kind: 'session', sessionId } as never),
    send: (out) => {
      count += 1
      bytes += Buffer.byteLength(out.body, 'utf8')
      if (capture) frames.push(out)
      return 'sent'
    },
    waitWritable: () => Promise.resolve(),
  })
  const reply = await subscriptions.subscribe({ sid: 's', dshSessionId: 'dsh-1', since })
  subscriptions.stopAll()
  await finished
  return { reply, count, bytes, frames }
}
for (const size of [1, 8, 500, 10_000]) {
  const seqs = Array.from({ length: size }, (_, i) => i + 1)
  const frame = opening(seqs, size)
  const buffers = versions.map((version) => {
    const buffer = version.buffer({ pairedDevices: () => ['a'] })
    seed(buffer, seqs)
    return buffer
  })
  for (const mode of ['tail-1', ...(size === 10_000 ? ['tail-500'] : []), 'all']) {
    const since = mode === 'all' ? undefined : size - (mode === 'tail-500' ? 500 : 1)
    const expected = mode === 'all' ? size : size - since!
    const results = []
    for (let index = 0; index < versions.length; index += 1) {
      results.push(await replay(versions[index]!, buffers[index]!, frame, since, true))
    }
    assert.deepEqual(results[1], results[0]) // 全部出帧字段 / 正文字节；不计入时间
    assert.equal(results[0]!.count, expected)
    subscriptionChecks += 1
    const iterations = size <= 8 ? 1_000 : mode === 'all' ? size === 500 ? 50 : 5 : 100
    const samples: number[][] = [[], []]
    for (let index = 0; index < versions.length; index += 1) {
      for (let i = 0; i < 10; i += 1) await replay(versions[index]!, buffers[index]!, frame, since)
    }
    for (let sample = 0; sample < 5; sample += 1) {
      for (const index of sample % 2 === 0 ? [0, 1] : [1, 0]) {
        const begin = performance.now()
        for (let i = 0; i < iterations; i += 1) {
          const result = await replay(versions[index]!, buffers[index]!, frame, since)
          checksum += result.count + result.bytes + result.reply.since
        }
        samples[index]!.push((performance.now() - begin) * 1000 / iterations)
      }
      budget()
    }
    const oldUs = median(samples[0]!)
    const newUs = median(samples[1]!)
    rows.push({ path: 'subscribe', size, mode, iterations, oldUs, newUs, speedup: oldUs / newUs })
  }
}
console.log(JSON.stringify({
  baseline: head, node: process.version, samples: 5, unit: 'microseconds/op (median)',
  payloadBytes: Buffer.byteLength(JSON.stringify(event(1))), bufferChecks, subscriptionChecks,
  elapsedSeconds: (performance.now() - started) / 1000, checksum, rows,
  limits: '本地 CPU/内存 probe；不含磁盘/加密/网络/手机，固定输入；小样本受 JIT/GC/调度噪声影响。',
}, null, 2))
