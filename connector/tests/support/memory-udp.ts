/**
 * 内存 UDP 对（测试替身）：两张 `UdpSocketPort` 互联，可控丢包 / 重复 / 乱序 / 单向不通。
 *
 * 为什么需要它：UDP 内核的每一条行为（重传、乱序缓存、选择确认、背压、半开）都只在
 * "网络会坏"的时候才现形。两张真 socket 在回环上**几乎不丢包**，于是"写了等于没测"。
 *
 * 两条实现纪律：
 * - **随机性用固定种子的 mulberry32**：同一个种子同一串决策，红了能复现；
 * - **投递走 `queueMicrotask`**：同步投递会在"收包 → 立刻发 ACK → 对端收包 → …"上
 *   形成真递归，8 MiB 大帧（约 7000 片）会直接栈溢出。异步投递同时让"同一轮里的所有
 *   决策"可预测（FIFO）。
 */
import type { P2pPeer, UdpSocketPort, Unsubscribe } from '../../src/transport/p2p/udp-socket.js'

export interface MemoryUdpOptions {
  /** 0–1：这一侧发出的包被判丢的概率。 */
  lossRate?: number
  /** 0–1：这一侧发出的包**再重复一份**的概率。 */
  duplicateRate?: number
  /** 每 N 个包把顺序对调一次（模拟乱序）。`0` = 不乱序。 */
  reorderEvery?: number
  seed?: number
}

/** 固定种子伪随机（mulberry32）：确定性、够快、无依赖。 */
function mulberry32(seed: number): () => number {
  let state = seed >>> 0
  return () => {
    state = (state + 0x6d2b79f5) >>> 0
    let t = state
    t = Math.imul(t ^ (t >>> 15), t | 1)
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61)
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}

export class MemoryUdpSocket implements UdpSocketPort {
  /** 对端 socket（两张互相接线；`null` = 发出去没人接）。 */
  peer: MemoryUdpSocket | null = null

  private handlers = new Set<(bytes: Buffer, from: P2pPeer) => void>()
  private closed = false
  private packetIndex = 0
  private readonly random: () => number
  /** 被扣住的那个包（乱序用）。 */
  private held: { bytes: Buffer; from: P2pPeer } | null = null

  constructor(
    readonly localPort: number,
    private readonly options: MemoryUdpOptions = {},
  ) {
    this.random = mulberry32(options.seed ?? 42)
  }

  send(bytes: Buffer, _to: P2pPeer): void {
    if (this.closed) return
    const target = this.peer
    if (target === null) return
    const lossRate = this.options.lossRate ?? 0
    if (lossRate > 0 && this.random() < lossRate) return
    this.packetIndex += 1
    const duplicateRate = this.options.duplicateRate ?? 0
    const duplicate = duplicateRate > 0 && this.random() < duplicateRate
    const from: P2pPeer = { address: '127.0.0.1', port: this.localPort }
    const reorderEvery = this.options.reorderEvery ?? 0
    if (reorderEvery > 0 && this.packetIndex % reorderEvery === 0) {
      if (this.held === null) {
        this.held = { bytes, from }
      } else {
        const pending = this.held
        this.held = { bytes, from }
        target.deliverLater(pending.bytes, pending.from)
      }
      if (duplicate) target.deliverLater(bytes, from)
      return
    }
    if (this.held !== null) {
      const pending = this.held
      this.held = null
      target.deliverLater(bytes, from)
      target.deliverLater(pending.bytes, pending.from)
      return
    }
    target.deliverLater(bytes, from)
    if (duplicate) target.deliverLater(bytes, from)
  }

  /** 收下一个包（异步投递，见文件头）。 */
  deliverLater(bytes: Buffer, from: P2pPeer): void {
    queueMicrotask(() => {
      if (this.closed) return
      for (const handler of [...this.handlers]) handler(Buffer.from(bytes), from)
    })
  }

  subscribe(handler: (bytes: Buffer, from: P2pPeer) => void): Unsubscribe {
    this.handlers.add(handler)
    return () => this.handlers.delete(handler)
  }

  async close(): Promise<void> {
    this.closed = true
    this.handlers.clear()
  }

  get isClosed(): boolean {
    return this.closed
  }
}

export interface MemoryUdpPair {
  a: MemoryUdpSocket
  b: MemoryUdpSocket
  closeBoth(): Promise<void>
}

/**
 * 造一对互联的内存 socket。
 *
 * `aOptions` 描述 **a → b 这一侧** 的链路质量，`bOptions` 描述 b → a。
 * 两个方向可以不对称（例如"上行 30% 丢包、下行干净"）。
 */
export function memoryUdpPair(aOptions: MemoryUdpOptions = {}, bOptions: MemoryUdpOptions = {}): MemoryUdpPair {
  const a = new MemoryUdpSocket(41000, aOptions)
  const b = new MemoryUdpSocket(42000, bOptions)
  a.peer = b
  b.peer = a
  return {
    a,
    b,
    closeBoth: async () => {
      await a.close()
      await b.close()
    },
  }
}

/** 把已经排队的微任务跑完（异步投递让"一轮收发"落在若干个微任务里）。 */
export async function drainMicrotasks(rounds = 64): Promise<void> {
  for (let index = 0; index < rounds; index += 1) await Promise.resolve()
}
