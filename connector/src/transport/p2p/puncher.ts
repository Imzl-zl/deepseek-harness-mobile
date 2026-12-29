/**
 * 打洞器：两端**同时**向对方的每个候选发 PUNCH，直到双向确认（规范 `p2p-direct.md` §4）。
 *
 * 为什么必须"同时发"：IPv6 有状态防火墙与多数家宽 NAT 都只放行**先出后进**的包。
 * 如果一端等另一端的包先到，两边的防火墙都不会为对方开孔 —— 这是"两边都自觉没通"
 * 的经典死锁。所以进来的合法 PUNCH 也会让本端立刻回 PUNCH_ACK 并学会真实来源地址。
 *
 * 学到真实来源只在对端 PUNCH **已经被 NAT / 防火墙放进来**时有帮助。
 * 候选只是"往哪打"，真正锁定的地址是"第一次收到对方认证包的来源"；这并不
 * 解决所有对称 / 端点相关映射与过滤，首包被拦时仍然会超时并留在中转。
 */
import type { P2pLogger, P2pPeer, UdpSocketPort } from './udp-socket.js'
import {
  FLAGS,
  encodePunch,
  randomChallenge,
  verifyPunch,
} from './codec.js'

/** 一个候选地址（规范 §4.1）。字段名与 `p2p.negotiate` 的线上形状一致（`ip`）。 */
export interface P2pCandidate {
  family: 4 | 6
  ip: string
  port: number
  /** `host` = 本机枚举；`srflx` = STUN 拿到的公网映射。 */
  kind: 'host' | 'srflx'
}

/** 打洞失败的原因分类。**要能诊断**：用户看到的是"留在中转"，不是"连不上"。 */
export type P2pFailReason = 'timeout' | 'udp_blocked' | 'symmetric_both' | 'stun_failed'

export class P2pPunchError extends Error {
  constructor(readonly reason: P2pFailReason, message: string) {
    super(message)
    this.name = 'P2pPunchError'
  }
}

export interface PunchOptions {
  socket: UdpSocketPort
  connId: string
  kPunch: Buffer
  candidates: readonly P2pCandidate[]
  /** 总预算（规范 §4.2：3000ms）。 */
  budgetMs?: number
  /** 每轮间隔（200ms）。 */
  intervalMs?: number
  /** 定时器缝（单测注入，避免真等）。 */
  schedule?: (ms: number, run: () => void) => () => void
  log?: P2pLogger
}

export const PUNCH_BUDGET_MS = 3000
export const PUNCH_INTERVAL_MS = 200

export interface PunchResult {
  /** 锁定的对端地址：**第一个让我们收到对方认证包的来源**（可能是候选之外的地址）。 */
  peer: P2pPeer
  /** 从第一轮发包到收到 PUNCH_ACK 的时间。 */
  rttMs: number
}

/**
 * 打到通为止；超过预算抛 [P2pPunchError]。
 *
 * 实现上只有"一轮一轮地发"：每 `intervalMs` 向所有候选（加上已学到的地址）各发一个
 * PUNCH，收到 PUNCH_ACK 且 challenge 是自己发出去的那个就算成功。没有"哪个候选更优"的
 * 打分 —— 第一个通的地址就是最好的地址（RTT 已经把它选出来了）。
 */
export function punch(options: PunchOptions): Promise<PunchResult> {
  const intervalMs = options.intervalMs ?? PUNCH_INTERVAL_MS
  const budgetMs = options.budgetMs ?? PUNCH_BUDGET_MS
  const schedule = options.schedule ?? ((ms, run) => {
    const handle = setTimeout(run, ms)
    return () => clearTimeout(handle)
  })
  const challenge = randomChallenge()
  let pktSeq = 0
  /** 学到的对端地址（收到对方的认证包之后才知道）。 */
  let learned: P2pPeer | null = null

  return new Promise<PunchResult>((resolve, reject) => {
    const startedAt = Date.now()
    let unsubscribe = (): void => {}
    let cancelTick = (): void => {}
    let settled = false
    const finish = (): void => {
      settled = true
      cancelTick()
      unsubscribe()
    }

    const targets = (): P2pPeer[] => {
      const seen = new Set<string>()
      const list: P2pPeer[] = []
      for (const candidate of options.candidates) {
        const key = `${candidate.ip}:${candidate.port}`
        if (seen.has(key)) continue
        seen.add(key)
        list.push({ address: candidate.ip, port: candidate.port })
      }
      if (learned !== null) {
        const key = `${learned.address}:${learned.port}`
        if (!seen.has(key)) list.push(learned)
      }
      return list
    }

    /** 发一个 PUNCH（或 ACK）到指定地址。`pktSeq` 每包 +1，不重用。 */
    const sendPunch = (to: P2pPeer, flags: number, challengeBytes: Buffer): void => {
      options.socket.send(
        encodePunch({ flags, connId: options.connId, pktSeq: pktSeq++, challenge: challengeBytes, tsMs: Date.now() }, options.kPunch),
        to,
      )
    }

    unsubscribe = options.socket.subscribe((bytes, from) => {
      const verified = verifyPunch(bytes, options.kPunch)
      if (verified === null) return
      if (verified.connId !== options.connId) return
      if (settled) return
      if (verified.flags === FLAGS.PUNCH) {
        // 学到的地址就是"对方能打到我、我也能打回它"的那个地址。
        learned = { address: from.address, port: from.port }
        sendPunch(from, FLAGS.PUNCH_ACK, verified.challenge)
        return
      }
      if (verified.flags === FLAGS.PUNCH_ACK && verified.challenge.equals(challenge)) {
        finish()
        options.log?.info(`P2P 打洞成功：${from.address}:${from.port}（${Date.now() - startedAt}ms）`)
        resolve({ peer: { address: from.address, port: from.port }, rttMs: Date.now() - startedAt })
      }
    })

    const round = (): void => {
      if (settled) return
      if (Date.now() - startedAt >= budgetMs) {
        finish()
        reject(
          new P2pPunchError(
            'timeout',
            `打洞超时（${budgetMs}ms）：对方候选 ${options.candidates.length} 个，本端 ${learned === null ? '一个对方的认证包都没收到' : `已收到对方的包（${learned.address}:${learned.port}），但没有收到 ACK`}`,
          ),
        )
        return
      }
      for (const target of targets()) sendPunch(target, FLAGS.PUNCH, challenge)
      cancelTick = schedule(intervalMs, round)
    }
    round()
  })
}
