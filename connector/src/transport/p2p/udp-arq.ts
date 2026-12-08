/**
 * 可靠 UDP（ARQ）：把"会丢、会乱序、会重复的数据报"变成"按序、完整、有背压的行流"。
 * 规范在 `docs/subsystems/p2p-direct.md` §5。
 *
 * ## 为什么自己写而不塞一个库
 *
 * 我们搬的是 JSON 行（最大 8 MiB 的单帧），不是文件流：需要的机制只有"分片 + 累计确认 +
 * 选择确认 + 重传 + 保活"，五样。引一个通用可靠 UDP 库会同时带进拥塞控制、多路复用、
 * 连接迁移等一整套我们**不用**的语义，以及它自己的兼容承诺。这里 300 多行、每一条行为
 * 都有单测（丢包 / 乱序 / 重复 / 背压 / 半开）。
 *
 * ## 两条硬约束
 *
 * 1. **`pktSeq` 每次发送都要取新值**：它是 AEAD nonce 的中间 4 字节（`codec.ts` 的
 *    `nonceOf`）。**重传必须重新封包**，不能把旧密文再发一遍 —— 那正是 nonce 重用。
 * 2. **时钟与定时器必须可注入**：丢包、乱序、超时、半开这些场景在真时钟下只能"睡一会儿
 *    再看"，那类测试又慢又脆。所有时间判断都走 `clock.now()` / `clock.schedule()`。
 */
import type { P2pLogger, P2pPeer, UdpSocketPort } from './udp-socket.js'
import {
  FRAG,
  FRAGMENT_PAYLOAD,
  FLAGS,
  RECV_WINDOW,
  decodeHeader,
  openPacket,
  sealPacket,
  type P2pInner,
} from './codec.js'

export interface ArqClock {
  now(): number
  /** 定时器。返回取消函数。 */
  schedule(ms: number, run: () => void): () => void
}

export const RTO_INITIAL_MS = 200
export const RTO_MAX_MS = 3000
export const KEEPALIVE_MS = 20_000
export const HALF_OPEN_MISSES = 3
/** 收到几个重复的 `ackSeq` 就快速重传（不等超时）。 */
export const FAST_RETRANSMIT_DUP_ACKS = 3

/**
 * 待发队列的硬上限。
 *
 * **必须大于单帧上限（8 MiB）**：否则一条合法的大行永远进不了队列，
 * 表现是"大附件/大 diff 发不出去，而小消息一直正常"。9 MiB = 8 MiB 帧 + 余量。
 *
 * 它挡的不是"网络慢"，而是"上游忘了看 `send()` 的返回值"：到了这里说明调用方
 * 连续塞了超过 9 MiB 还没被背压挡住，此时**如实拒绝**比无声吃进内存好。
 */
export const MAX_PENDING_BYTES = 9 * 1024 * 1024

const defaultClock: ArqClock = {
  now: () => Date.now(),
  schedule: (ms, run) => {
    const handle = setTimeout(run, ms)
    return () => clearTimeout(handle)
  },
}

export interface UdpArqOptions {
  socket: UdpSocketPort
  connId: string
  /** 本端发送用的密钥（发起方是 `kA2B`，应答方是 `kB2A`）。 */
  sendKey: Buffer
  /** 本端接收用的密钥（与 `sendKey` 相对）。 */
  recvKey: Buffer
  /** 锁定的对端地址（打洞的产物）。 */
  peer: P2pPeer
  clock?: ArqClock
  log?: P2pLogger
  recvWindow?: number
  keepaliveMs?: number
  rtoInitialMs?: number
  rtoMaxMs?: number
}

interface PendingFrame {
  streamSeq: number
  payload: Buffer
  fragFlag: number
  sentAt: number
  attempts: number
  rto: number
}

/**
 * 一条可靠 UDP 通道。
 *
 * 双向对称：同一份代码在手机与电脑上跑，只有 `sendKey` / `recvKey` 互换
 * （方向由"谁发起 negotiate"决定，见规范 §3.3）。
 */
export class UdpArq {
  private readonly socket: UdpSocketPort
  private readonly connId: string
  private readonly sendKey: Buffer
  private readonly recvKey: Buffer
  private readonly clock: ArqClock
  private readonly log?: P2pLogger
  private readonly peer: P2pPeer
  private readonly recvWindow: number
  private readonly keepaliveMs: number
  private readonly rtoInitialMs: number
  private readonly rtoMaxMs: number

  private readonly outbox = new Map<number, PendingFrame>()
  /** 已分片但还没发出去的片（窗口满时排在这里，确认到达后自动前移）。 */
  private readonly pending: PendingFrame[] = []
  private pendingBytes = 0
  private readonly inbound = new Map<number, { fragFlag: number; payload: Buffer }>()
  private assembling: Buffer[] | null = null

  private nextStreamSeq = 0
  private pktSeq = 0
  private nextExpected = 0
  private peerWindow: number
  private srtt: number | null = null
  private rto: number
  private lastAckSeq = -1
  private lastSackMask = -1
  private dupAcks = 0
  private misses = 0
  private shutdown = false
  private closedReason: string | null = null
  private cancelRetransmit: (() => void) | null = null
  private cancelKeepalive: (() => void) | null = null
  private readonly unsubscribe: () => void
  private lineHandler: ((line: string) => void) | null = null
  private closedHandler: ((reason: string) => void) | null = null

  constructor(options: UdpArqOptions) {
    this.socket = options.socket
    this.connId = options.connId
    this.peer = options.peer
    this.sendKey = options.sendKey
    this.recvKey = options.recvKey
    this.clock = options.clock ?? defaultClock
    this.log = options.log
    this.recvWindow = options.recvWindow ?? RECV_WINDOW
    this.keepaliveMs = options.keepaliveMs ?? KEEPALIVE_MS
    this.rtoInitialMs = options.rtoInitialMs ?? RTO_INITIAL_MS
    this.rtoMaxMs = options.rtoMaxMs ?? RTO_MAX_MS
    this.peerWindow = this.recvWindow
    this.rto = this.rtoInitialMs
    this.unsubscribe = this.socket.subscribe((bytes) => this.handle(bytes))
    this.scheduleKeepalive()
  }

  get closed(): boolean {
    return this.closedReason !== null
  }

  /** 收到一条完整行。只允许一个消费者（与 `ChannelTransport` 同一条纪律）。 */
  onLine(handler: (line: string) => void): void {
    this.lineHandler = handler
  }

  onClosed(handler: (reason: string) => void): void {
    this.closedHandler = handler
  }

  /**
   * 发一行。
   *
   * `false` = **这一行没有交给通道**（待发队列已超过硬上限，或通道已关）——
   * 调用方据此排队重试。`true` = 已接手：**整行一定会发完**（窗口满时它排在内部队列里，
   * 确认到达后自动前移），所以调用方不该再发一遍。
   *
   * 这两句话必须同时成立，否则会出两种事故：把 `true` 当"已上线"（重发同一行）、
   * 或把 `false` 当"丢了"（消息永远发不出去）。
   */
  send(line: string): boolean {
    if (this.closedReason !== null) return false
    const bytes = Buffer.from(line, 'utf8')
    if (bytes.length === 0) return true
    if (this.pendingBytes + bytes.length > MAX_PENDING_BYTES) return false
    const total = Math.ceil(bytes.length / FRAGMENT_PAYLOAD)
    for (let index = 0; index < total; index += 1) {
      const payload = Buffer.from(
        bytes.subarray(index * FRAGMENT_PAYLOAD, Math.min((index + 1) * FRAGMENT_PAYLOAD, bytes.length)),
      )
      const fragFlag = total === 1 ? FRAG.SINGLE : index === 0 ? FRAG.FIRST : index === total - 1 ? FRAG.LAST : FRAG.MIDDLE
      const frame: PendingFrame = {
        streamSeq: this.nextStreamSeq,
        payload,
        fragFlag,
        sentAt: 0,
        attempts: 0,
        rto: this.rto,
      }
      this.nextStreamSeq += 1
      this.pending.push(frame)
      this.pendingBytes += payload.length
    }
    this.pump()
    this.scheduleRetransmit()
    return true
  }

  /** 把待发队列前移到"窗口装得下"为止。每次确认到达后都会再跑一次。 */
  private pump(): void {
    if (this.closedReason !== null) return
    while (this.pending.length > 0 && this.outbox.size < this.peerWindow) {
      const frame = this.pending.shift()!
      this.pendingBytes -= frame.payload.length
      this.outbox.set(frame.streamSeq, frame)
      this.transmit(frame)
    }
  }

  /** 关通道：发一个 FIN（对端收到后会回 FIN 并关），然后本端收尾。 */
  async close(): Promise<void> {
    if (this.closedReason !== null) return
    try {
      this.sendControl(FLAGS.FIN)
    } finally {
      this.shutdownNow('local-close')
    }
  }

  // ---------------------------------------------------------------- 入站

  private handle(bytes: Buffer): void {
    if (this.closedReason !== null) return
    // **打洞包不是给这一层的**：连上之后这张 socket 上仍会有 PUNCH（对端晚一步打通，
    // 或 NAT 映射刚刷新），由 `p2p-manager` 的应答器处理。这里先认出 flags 再解 AEAD ——
    // 否则每个 PUNCH 都会因"认证不过"被当成坏包记一条日志，把真问题淹掉。
    const header = decodeHeader(bytes)
    if (header === null) return
    if (header.flags === FLAGS.PUNCH || header.flags === FLAGS.PUNCH_ACK) return
    let opened
    try {
      opened = openPacket(this.recvKey, bytes, this.connId)
    } catch (error) {
      // 认证不过 / 形状不对：**静默丢弃**。公网上会有人乱打，不做回声、也不断连。
      this.log?.warn(`ARQ 丢弃一个包：${error instanceof Error ? error.message : String(error)}`)
      return
    }
    this.processAck(opened.inner)
    switch (opened.header.flags) {
      case FLAGS.DATA:
        this.receiveFrame(opened.inner, opened.payload)
        // 每个数据包都立刻回一个 ACK：延迟 ACK 会让"8 MiB 大帧"在跨网链路上多花几个 RTT。
        this.sendControl(FLAGS.ACK)
        return
      case FLAGS.ACK:
        return
      case FLAGS.PING:
        this.misses = 0
        this.sendControl(FLAGS.PONG)
        return
      case FLAGS.PONG:
        this.misses = 0
        return
      case FLAGS.FIN:
        // 对端关：回一个 FIN 让它也知道（它可能也在等），然后本端收尾。
        if (!this.shutdown) {
          try {
            this.sendControl(FLAGS.FIN)
          } catch {
            // 收尾阶段的失败没有意义：本端马上要关。
          }
        }
        this.shutdownNow('peer-fin')
        return
      default:
        return
    }
  }

  private receiveFrame(inner: P2pInner, payload: Buffer): void {
    const seq = inner.streamSeq
    if (seq < this.nextExpected) return // 已交付过（重传/重复）
    if (seq > this.nextExpected + this.recvWindow) return // 窗口之外：丢
    if (!this.inbound.has(seq)) {
      if (this.inbound.size >= this.recvWindow) return // 窗口满：不接（发送方会按 recvWin 退让）
      this.inbound.set(seq, { fragFlag: inner.fragFlag, payload })
    }
    while (this.inbound.has(this.nextExpected)) {
      const frame = this.inbound.get(this.nextExpected)!
      this.inbound.delete(this.nextExpected)
      this.nextExpected += 1
      this.deliver(frame.fragFlag, frame.payload)
    }
  }

  /** 按 `fragFlag` 拼回整行。**拼行规则仍只有一处**：这里只负责还原"一个业务行"。 */
  private deliver(fragFlag: number, payload: Buffer): void {
    if (fragFlag === FRAG.SINGLE) {
      this.emitLine(payload)
      return
    }
    if (fragFlag === FRAG.FIRST) {
      this.assembling = [payload]
      return
    }
    if (this.assembling === null) {
      // 首片没收到就到了中间/尾片：发送方 bug 或窗口错位。**断开而不是静默丢** ——
      // 静默丢会让"流的中间少一段"变成永远查不出来的数据损坏。
      this.shutdownNow('fragment-out-of-order')
      return
    }
    this.assembling.push(payload)
    if (fragFlag === FRAG.LAST) {
      const line = Buffer.concat(this.assembling)
      this.assembling = null
      this.emitLine(line)
    }
  }

  private emitLine(payload: Buffer): void {
    if (this.lineHandler === null) return
    this.lineHandler(payload.toString('utf8'))
  }

  private processAck(inner: P2pInner): void {
    this.peerWindow = Math.max(1, inner.recvWin)
    const ackSeq = inner.ackSeq
    const sack = inner.sackMask >>> 0
    const now = this.clock.now()
    for (const [seq, frame] of [...this.outbox]) {
      const acked = seq < ackSeq || (seq >= ackSeq + 1 && seq <= ackSeq + 32 && ((sack >>> (seq - ackSeq - 1)) & 1) === 1)
      if (!acked) continue
      this.outbox.delete(seq)
      // 只拿"第一次发送就确认了"的样本估 RTT：重传过的样本包含超时，估出来会偏大。
      if (frame.attempts === 1) this.sampleRtt(now - frame.sentAt)
    }
    if (ackSeq === this.lastAckSeq && sack === this.lastSackMask) {
      this.dupAcks += 1
      if (this.dupAcks >= FAST_RETRANSMIT_DUP_ACKS) {
        this.dupAcks = 0
        const first = this.lowestUnacked()
        if (first !== null) this.transmit(first)
      }
    } else {
      this.dupAcks = 0
      this.lastAckSeq = ackSeq
      this.lastSackMask = sack
    }
    // 确认腾出了窗口 ⇒ 待发队列立刻前移（不必等下一次 `send`）。
    this.pump()
    this.scheduleRetransmit()
  }

  private sampleRtt(sample: number): void {
    if (sample <= 0) return
    this.srtt = this.srtt === null ? sample : this.srtt * 0.875 + sample * 0.125
    // RTO = max(初始, 2×srtt)，封顶；下限不低于初始值（避免把链路估得过分乐观）。
    this.rto = Math.min(this.rtoMaxMs, Math.max(this.rtoInitialMs, Math.round(this.srtt * 2)))
  }

  // ---------------------------------------------------------------- 出站

  private transmit(frame: PendingFrame): void {
    frame.sentAt = this.clock.now()
    frame.attempts += 1
    this.sendToPeer(FLAGS.DATA, {
      streamSeq: frame.streamSeq,
      ackSeq: this.nextExpected,
      sackMask: this.sackMask(),
      recvWin: this.freeWindow(),
      fragFlag: frame.fragFlag,
      payloadLen: frame.payload.length,
    }, frame.payload)
  }

  private sendControl(flags: number): void {
    this.sendToPeer(flags, {
      streamSeq: this.nextStreamSeq,
      ackSeq: this.nextExpected,
      sackMask: this.sackMask(),
      recvWin: this.freeWindow(),
      fragFlag: FRAG.SINGLE,
      payloadLen: 0,
    })
  }

  private sendToPeer(flags: number, inner: P2pInner, payload?: Buffer): void {
    const packet = sealPacket({
      key: this.sendKey,
      header: { flags, ver: 1, connId: this.connId, pktSeq: this.pktSeq },
      inner,
      ...(payload === undefined ? {} : { payload }),
    })
    this.pktSeq += 1
    this.socket.send(packet, this.peer)
  }

  private sackMask(): number {
    let mask = 0
    for (let index = 0; index < 32; index += 1) {
      if (this.inbound.has(this.nextExpected + 1 + index)) mask |= 1 << index
    }
    return mask >>> 0
  }

  private freeWindow(): number {
    return Math.max(0, this.recvWindow - this.inbound.size)
  }

  private lowestUnacked(): PendingFrame | null {
    let lowest: PendingFrame | null = null
    for (const frame of this.outbox.values()) {
      if (lowest === null || frame.streamSeq < lowest.streamSeq) lowest = frame
    }
    return lowest
  }

  // ---------------------------------------------------------------- 定时器

  private scheduleRetransmit(): void {
    if (this.closedReason !== null) return
    this.cancelRetransmit?.()
    this.cancelRetransmit = null
    let earliest: number | null = null
    for (const frame of this.outbox.values()) {
      const deadline = frame.sentAt + frame.rto
      if (earliest === null || deadline < earliest) earliest = deadline
    }
    if (earliest === null) return
    const delay = Math.max(0, earliest - this.clock.now())
    this.cancelRetransmit = this.clock.schedule(delay, () => {
      this.cancelRetransmit = null
      if (this.closedReason !== null) return
      const now = this.clock.now()
      for (const frame of this.outbox.values()) {
        if (now - frame.sentAt < frame.rto) continue
        // 重传：**重新封包**（新 pktSeq ⇒ 新 nonce），旧密文绝不重发。
        frame.rto = Math.min(this.rtoMaxMs, frame.rto * 2)
        this.transmit(frame)
      }
      this.scheduleRetransmit()
    })
  }

  private scheduleKeepalive(): void {
    if (this.closedReason !== null) return
    this.cancelKeepalive = this.clock.schedule(this.keepaliveMs, () => {
      if (this.closedReason !== null) return
      // 先记账再判断：第 3 个周期（= 60s）就该断，而不是"第 3 次未回再等一轮"（那是 80s）。
      this.misses += 1
      if (this.misses >= HALF_OPEN_MISSES) {
        this.shutdownNow('half-open')
        return
      }
      try {
        this.sendControl(FLAGS.PING)
      } catch (error) {
        this.log?.warn(`保活发包失败：${error instanceof Error ? error.message : String(error)}`)
      }
      this.scheduleKeepalive()
    })
  }

  private shutdownNow(reason: string): void {
    if (this.closedReason !== null) return
    this.shutdown = true
    this.closedReason = reason
    this.cancelRetransmit?.()
    this.cancelRetransmit = null
    this.cancelKeepalive?.()
    this.cancelKeepalive = null
    this.unsubscribe()
    this.closedHandler?.(reason)
  }
}
