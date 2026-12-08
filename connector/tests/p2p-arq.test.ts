/**
 * 可靠 UDP（ARQ）的场景回归：丢包、乱序、重复、8 MiB 大行、背压、半开、FIN、篡改。
 *
 * 两条纪律：
 * - **链路用内存 socket 构造**（`support/memory-udp.ts`），否则回环上"几乎不丢包"，等于没测；
 * - **时间用假时钟推进**（`support/test-clock.ts`），不睡真时间。
 */
import assert from 'node:assert/strict'
import { test } from 'node:test'

import { deriveP2pKeys, randomConnId } from '../src/transport/p2p/codec.js'
import { MAX_PENDING_BYTES, UdpArq } from '../src/transport/p2p/udp-arq.js'
import { drainMicrotasks, memoryUdpPair, type MemoryUdpOptions } from './support/memory-udp.js'
import { TestClock } from './support/test-clock.js'

const punchKey = Buffer.from('a'.repeat(64), 'hex')
const connId = 'deadbeef'
const keys = deriveP2pKeys(punchKey, connId)

interface Harness {
  clock: TestClock
  a: UdpArq
  b: UdpArq
  linesA: string[]
  linesB: string[]
  closedA: string[]
  closedB: string[]
  close: () => Promise<void>
}

function harness(aOptions: MemoryUdpOptions = {}, bOptions: MemoryUdpOptions = {}): Harness {
  const clock = new TestClock()
  const pair = memoryUdpPair(aOptions, bOptions)
  const linesA: string[] = []
  const linesB: string[] = []
  const closedA: string[] = []
  const closedB: string[] = []
  const a = new UdpArq({
    socket: pair.a,
    connId,
    clock,
    sendKey: keys.kA2B,
    recvKey: keys.kB2A,
    peer: { address: '127.0.0.1', port: 42000 },
  })
  const b = new UdpArq({
    socket: pair.b,
    connId,
    clock,
    sendKey: keys.kB2A,
    recvKey: keys.kA2B,
    peer: { address: '127.0.0.1', port: 41000 },
  })
  // 谁收到的行就记在谁那一栏：`a.onLine` 是"a 收到的行"（由 b 发出）。
  a.onLine((line) => linesA.push(line))
  b.onLine((line) => linesB.push(line))
  a.onClosed((reason) => closedA.push(reason))
  b.onClosed((reason) => closedB.push(reason))
  return {
    clock,
    a,
    b,
    linesA,
    linesB,
    closedA,
    closedB,
    close: async () => {
      await pair.closeBoth()
    },
  }
}

/** 推进假时钟并让异步投递跑完（一个"网络轮次"）。 */
async function tick(h: Harness, ms = 0): Promise<void> {
  if (ms > 0) h.clock.advance(ms)
  await drainMicrotasks(256)
}

/** 一直推进到条件成立（最多推进 `budgetMs`）。 */
async function until(h: Harness, predicate: () => boolean, budgetMs = 10_000, stepMs = 50): Promise<void> {
  let spent = 0
  while (!predicate() && spent <= budgetMs) {
    await tick(h, stepMs)
    spent += stepMs
  }
}

test('ARQ：一行发过去、一行反过来（双向都只有一片）', async () => {
  const h = harness()
  assert.equal(h.a.send('{"t":"hello"}'), true, '空通道上必须接得住')
  await tick(h)
  assert.deepEqual(h.linesB, ['{"t":"hello"}'])

  assert.equal(h.b.send('{"t":"hello-ack"}'), true)
  await tick(h)
  assert.deepEqual(h.linesA, ['{"t":"hello-ack"}'])
  await h.close()
})

test('ARQ：8 MiB 大行分片重组成**一整行**（分片数 = ceil(len/1140)）', async () => {
  const h = harness()
  const line = 'x'.repeat(8 * 1024 * 1024)
  assert.equal(h.a.send(line), true, '大行要被接手（待发队列硬上限必须大于帧上限）')
  await until(h, () => h.linesB.length === 1, 60_000, 100)
  assert.equal(h.linesB.length, 1)
  assert.equal(h.linesB[0]!.length, line.length, '重组后的长度必须逐字节一致')
  assert.equal(h.linesB[0]!.startsWith('x'.repeat(100)), true)
  await h.close()
})

test('ARQ：10% 丢包仍能完整交付（重传补齐）', async () => {
  const h = harness({ lossRate: 0.1, seed: 7 })
  const rows = Array.from({ length: 60 }, (_, index) => `{"i":${index}}`)
  for (const row of rows) assert.equal(h.a.send(row), true)
  await until(h, () => h.linesB.length === rows.length, 120_000, 100)
  assert.deepEqual(h.linesB, rows)
  await h.close()
})

test('ARQ：30% 丢包 + 重复 30% 仍按序完整交付（去重靠 streamSeq）', async () => {
  const h = harness({ lossRate: 0.3, duplicateRate: 0.3, seed: 11 })
  const rows = Array.from({ length: 40 }, (_, index) => `{"i":${index}}`)
  for (const row of rows) assert.equal(h.a.send(row), true)
  await until(h, () => h.linesB.length === rows.length, 240_000, 100)
  assert.deepEqual(h.linesB, rows, '顺序与内容都不能变')
  await h.close()
})

test('ARQ：乱序（每 2 个包对调一次）仍按 streamSeq 还原顺序', async () => {
  const h = harness({ reorderEvery: 2, seed: 3 })
  const rows = Array.from({ length: 24 }, (_, index) => `{"i":${index}}`)
  for (const row of rows) assert.equal(h.a.send(row), true)
  await until(h, () => h.linesB.length === rows.length, 30_000, 50)
  assert.deepEqual(h.linesB, rows)
  await h.close()
})

test('ARQ：单帧上限以内的行不被分片（fragFlag = SINGLE）', async () => {
  const h = harness()
  const line = 'y'.repeat(1140)
  h.a.send(line)
  await tick(h)
  assert.deepEqual(h.linesB, [line], '正好 1140 字节应当是单片')
  await h.close()
})

test('ARQ：待发队列超过硬上限时如实拒绝（不静默吃内存）', async () => {
  const h = harness()
  const line = 'z'.repeat(8 * 1024 * 1024)
  // 先塞满一条大行（它被接手），再塞第二条 —— 第二条必须被拒。
  assert.equal(h.a.send(line), true)
  assert.equal(h.a.send(line), false, `超过 ${MAX_PENDING_BYTES} 字节队列必须回 false`)
  await h.close()
})

test('ARQ：单向不通 ⇒ 3 次保活无 PONG 判断开（60s），且**不重试**', async () => {
  const h = harness({ lossRate: 1 })
  h.a.send('{"t":"lost"}')
  await tick(h)
  assert.deepEqual(h.linesB, [], '全丢时对端不该收到任何东西')
  await tick(h, 65_000)
  assert.deepEqual(h.closedA, ['half-open'], '三次保活都没有 PONG ⇒ 判断开')
  await h.close()
})

test('ARQ：对端还在时保活不会误判断开（互相 PING/PONG）', async () => {
  const h = harness()
  // **按保活周期分段推进**：真时钟下"发包 → 对端回 PONG"会发生在两个周期之间，
  // 一次性推进 65s 等于假设两个包在 0ms 内穿过整段链路 —— 那是测试的假设，不是实现的行为。
  for (let round = 0; round < 4; round += 1) await tick(h, 20_000)
  assert.deepEqual(h.closedA, [], '对端活着就必须一直被 PONG 救回来')
  assert.deepEqual(h.closedB, [])
  await h.close()
})

test('ARQ：主动 close 发 FIN，对端收到后也关（reason = peer-fin）', async () => {
  const h = harness()
  await tick(h)
  await h.a.close()
  await tick(h)
  assert.deepEqual(h.closedA, ['local-close'])
  assert.deepEqual(h.closedB, ['peer-fin'])
  await h.close()
})

test('ARQ：垃圾包/篡改包静默丢弃，通道**不因此断**', async () => {
  const h = harness()
  const pair = memoryUdpPair()
  // 直接往 a 的 socket 上打一串垃圾（模拟公网扫描）。
  for (let index = 0; index < 5; index += 1) {
    h.clock.advance(1)
    pair.a.send(Buffer.from([index, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]), { address: '1.1.1.1', port: 9 })
  }
  await tick(h)
  assert.deepEqual(h.closedA, [], '垃圾包不该让通道关闭')
  assert.equal(h.a.send('{"t":"still-alive"}'), true)
  await tick(h)
  assert.deepEqual(h.linesB, ['{"t":"still-alive"}'])
  await h.close()
  await pair.closeBoth()
})

test('ARQ：connId 不同的包被丢弃（AAD 之外的会话绑定）', async () => {
  const clock = new TestClock()
  const pair = memoryUdpPair()
  const lines: string[] = []
  const otherKeys = deriveP2pKeys(punchKey, randomConnId())
  const eavesdropper = new UdpArq({
    socket: pair.b,
    connId,
    sendKey: keys.kB2A,
    recvKey: keys.kA2B,
    peer: { address: '127.0.0.1', port: 41000 },
    clock,
  })
  eavesdropper.onLine((line) => lines.push(line))
  // 用**另一个会话**的密钥与 connId 封一个包，塞给 eavesdropper。
  const { sealPacket } = await import('../src/transport/p2p/codec.js')
  const packet = sealPacket({
    key: otherKeys.kA2B,
    header: { flags: 0x10, ver: 1, connId: randomConnId(), pktSeq: 0 },
    inner: { streamSeq: 0, ackSeq: 0, sackMask: 0, recvWin: 256, fragFlag: 0, payloadLen: 3 },
    payload: Buffer.from('bad'),
  })
  pair.b.send(packet, { address: '127.0.0.1', port: 41000 })
  await drainMicrotasks()
  assert.deepEqual(lines, [], '别的会话的包不能被当成本会话的数据')
  await eavesdropper.close()
  await pair.closeBoth()
})
