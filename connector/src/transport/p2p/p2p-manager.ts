/**
 * P2P 的装配点：候选收集 → 打洞 → ARQ → 适配成连接层要的 [DialSocket]。
 *
 * 规范 `docs/subsystems/p2p-direct.md`；P2P 状态/资源边界见
 * `docs/adr/0421-pairing-ledger-and-p2p-feedback.md`。这一层是**唯一**把三件东西拼起来的地方：
 *
 * ```text
 * openUdpSocket()          一张双栈 UDP socket（STUN 与打洞与 ARQ 共用一张）
 *   ├─ collectLocalCandidates()  局域网 IPv4 + IPv6 GUA（host）+ STUN 映射（srflx）
 *   ├─ punch()                   同时向对方候选发 PUNCH，双向确认后锁定地址
 *   └─ new UdpArq()              可靠层
 *         └─ asDialSocket()      send/onmessage/onclose —— 连接层不认识 UDP
 * ```
 *
 * 共用一张 socket 不是省事，而是**必须**：NAT 的映射是"每张 socket 一个"，
 * 用 STUN 问出来的 srflx 只在"问它那张 socket"上成立。另开一张 socket 打洞，
 * 打出去的是另一个映射，对方永远收不到。
 *
 * 信令（候选怎么交换）不在这一层：阶段 4 的 `p2p.negotiate` 走既有 E2EE 通道
 * （中转看不到候选）。这里只吃"对方的候选"这个入参。
 */
import { networkInterfaces } from 'node:os'

import type { DialSocket } from '../connection.js'
import { FLAGS, encodePunch, deriveP2pKeys, verifyPunch, type P2pKeys } from './codec.js'
import { punch, type P2pCandidate, type PunchResult } from './puncher.js'
import { queryStun, type MappedAddress } from './stun-client.js'
import { UdpArq, type ArqClock } from './udp-arq.js'
import { openUdpSocket, type P2pLogger, type P2pPeer, type UdpSocketPort } from './udp-socket.js'

/**
 * 一个候选的线级形状：**就是** `P2pCandidate`（`p2p.negotiate` 的 `candidates[]`
 * 与内部用的是同一种形状，不再抄一份 —— 规范 §4.1 的字段表只有一个 owner）。
 */
export type CandidateWire = P2pCandidate

/** 默认 STUN 服务器：**内置中转在前**，公共兜底在后（规范 §2）。 */
export function defaultStunServers(relayHost?: string): string[] {
  return [
    ...(relayHost === undefined || relayHost === '' ? [] : [`${relayHost}:3478`]),
    'stun.miwifi.com:3478',
    'stun.qq.com:3478',
  ]
}

/**
 * 收集本机候选。
 *
 * - `host`：**局域网 IPv4**（RFC1918）与 **IPv6 GUA**。回环与链路本地（`fe80::`）排除：
 *   前者只在同一台机器内成立，后者的作用域是一个网段且必须带 zone id，拨不出去。
 * - `srflx`：STUN 问到的公网 IPv4 映射（同一张 socket）。
 *
 * STUN 失败只是**少一个候选**，不是失败：同网与 IPv6 两条腿还在，打洞仍然可能成功。
 */
export async function collectLocalCandidates(options: {
  socket: UdpSocketPort
  stunServers: readonly string[]
  log?: P2pLogger
  now?: () => number
}): Promise<P2pCandidate[]> {
  const candidates: P2pCandidate[] = []
  const seen = new Set<string>()
  const push = (candidate: P2pCandidate): void => {
    const key = `${candidate.family}|${candidate.ip}:${candidate.port}`
    if (seen.has(key)) return
    seen.add(key)
    candidates.push(candidate)
  }
  for (const [name, addresses] of Object.entries(networkInterfaces())) {
    for (const address of addresses ?? []) {
      if (address.internal) continue
      if (address.family === 'IPv4' && isPrivateV4(address.address)) {
        push({ family: 4, ip: address.address, port: options.socket.localPort, kind: 'host' })
        continue
      }
      if (address.family === 'IPv6' && isGlobalV6(address.address)) {
        push({ family: 6, ip: address.address, port: options.socket.localPort, kind: 'host' })
        continue
      }
      options.log?.info(`P2P 跳过网卡地址 ${name} ${address.address}（不是可拨的局域网/公网地址）`)
    }
  }
  const mapped: MappedAddress | null = await queryStun({
    socket: options.socket,
    servers: options.stunServers,
    ...(options.log === undefined ? {} : { log: options.log }),
  })
  if (mapped !== null) push({ family: 4, ip: mapped.ip, port: mapped.port, kind: 'srflx' })
  return candidates
}

/** 只在 RFC1918 里：公网 IPv4 host 候选没有意义（那正是 srflx 要回答的）。 */
export function isPrivateV4(address: string): boolean {
  const parts = address.split('.').map(Number)
  if (parts.length !== 4 || parts.some((part) => !Number.isInteger(part))) return false
  const [a, b] = parts as [number, number, number, number]
  return a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168)
}

/** IPv6 全局单播（`2000::/3`）且不是回环/链路本地。 */
export function isGlobalV6(address: string): boolean {
  const lower = address.toLowerCase()
  if (lower === '::1' || lower.startsWith('fe80') || lower.startsWith('fc') || lower.startsWith('fd')) return false
  const first = parseInt(lower.split(':')[0] ?? '', 16)
  return Number.isInteger(first) && first >= 0x2000 && first <= 0x3fff
}

export interface EstablishP2pOptions {
  /** 对方候选（`p2p.negotiate` 的应答里来的）。 */
  peerCandidates: readonly CandidateWire[]
  /** 本次会话的 4 字节 connId（十六进制 8 字符）。 */
  connId: string
  /** 32 字节临时打洞密钥（只在 E2EE 通道内过线）。 */
  punchKey: Buffer
  /** 本端是发起方（手机）还是应答方（电脑）。决定哪两把密钥收发。 */
  role: 'initiator' | 'responder'
  stunServers?: readonly string[]
  relayHost?: string
  log?: P2pLogger
  clock?: ArqClock
  /** 用一张已有的 socket（测试与"复用已收集候选的那张"）。 */
  socket?: UdpSocketPort
  /** 打洞时长预算与间隔（默认 3000 / 200，见规范 §4.2）。 */
  punchBudgetMs?: number
  /**
   * 候选收集完成、**打洞开始之前**回调一次。
   *
   * `p2p.negotiate` 需要"先把候选回给对端、再在后台打洞"（对端也得知道往哪打），
   * 所以这个回调就是那条时序缝：调用方拿到候选立刻回包，`establishP2p` 继续打洞。
   */
  onLocalCandidates?: (candidates: P2pCandidate[]) => void
}

export interface P2pSession {
  /** 交给 `createConnectionScope` 的 socket。 */
  dialSocket: DialSocket
  /** 锁定的对端地址（可观测性用：桌面设备行要显示 `transportKind`）。 */
  peer: P2pPeer
  /** 本端自己的候选（信令层要先把它交给对端）。 */
  localCandidates: P2pCandidate[]
  punchRttMs: number
  close(): Promise<void>
}

/**
 * 建一条 P2P 通道。
 *
 * 失败（打洞超时 / 对方候选全不可达）**抛 [P2pPunchError]** —— 上层据此留在中转
 * 并记录超时事实；仅凭“没收到 ACK”不能准确区分 NAT 类型、防火墙和 UDP 丢包。
 * 类型保留其它受控拒绝码给协商层使用。这里不重试：同一次网络环境下
 * 反复打洞只是白发 UDP 包（规范 §7）。
 *
 * 顺序上**先打洞、后派生密钥**：派生本身没有副作用，但这样"打洞失败"那条路径上
 * 连一次 HKDF 都不必算（它在这条路径上是唯一的密码学开销）。
 */
export async function establishP2p(options: EstablishP2pOptions): Promise<P2pSession> {
  const ownsSocket = options.socket === undefined
  const socket = options.socket ?? (await openUdpSocket({ ...(options.log === undefined ? {} : { log: options.log }) }))
  try {
    const localCandidates = await collectLocalCandidates({
      socket,
      stunServers: options.stunServers ?? defaultStunServers(options.relayHost),
      ...(options.log === undefined ? {} : { log: options.log }),
    })
    const keys: P2pKeys = deriveP2pKeys(options.punchKey, options.connId)
    options.onLocalCandidates?.(localCandidates)
    const result: PunchResult = await punch({
      socket,
      connId: options.connId,
      kPunch: keys.kPunch,
      candidates: options.peerCandidates,
      ...(options.punchBudgetMs === undefined ? {} : { budgetMs: options.punchBudgetMs }),
      ...(options.log === undefined ? {} : { log: options.log }),
    })
    const arq = new UdpArq({
      socket,
      connId: options.connId,
      sendKey: options.role === 'initiator' ? keys.kA2B : keys.kB2A,
      recvKey: options.role === 'initiator' ? keys.kB2A : keys.kA2B,
      peer: result.peer,
      ...(options.clock === undefined ? {} : { clock: options.clock }),
      ...(options.log === undefined ? {} : { log: options.log }),
    })
    const keepPunch = answerPunches({ socket, connId: options.connId, kPunch: keys.kPunch })
    let closed = false
    const close = async (): Promise<void> => {
      if (closed) return
      closed = true
      keepPunch()
      await arq.close()
      if (ownsSocket) await socket.close()
    }
    return {
      // 连接层只持有 DialSocket；它的 close 也必须收掉 PUNCH 应答器与 UDP socket，
      // 不能只退订 ARQ，否则每次成功换腿都会留下一个端口（ADR-0421 的资源边界）。
      dialSocket: asDialSocket(arq, close),
      peer: result.peer,
      localCandidates,
      punchRttMs: result.rttMs,
      close,
    }
  } catch (error) {
    if (ownsSocket) await socket.close()
    throw error
  }
}

/**
 * ARQ → `DialSocket`。 *
 * 连接层只认 `send(text)` / `onmessage` / `onclose`（见 `connection.ts:114`），
 * 而它期望的 `onmessage.data` 是**含分隔符的一整行**（它自己的 `createLineSplitter`
 * 按 `\n` 切）。所以这里：
 * - 入站：ARQ 交来一条完整行 → 补 `\n` 再交给连接层；
 * - 出站：连接层给的是 `line + '\n'` → **去掉尾分隔符**再进 ARQ（ARQ 的"行"是不带
 *   分隔符的业务字节，分隔符只在编解码层存在一份）。
 *
 * 受控失败（背压）在这里**不丢帧**：`send` 返回 `boolean`，连接层已经在按它的语义排队
 * （`connection.ts` 的 `write` 处理 `false`）。
 */
export function asDialSocket(arq: UdpArq, close?: () => Promise<void>): DialSocket {
  const socket: DialSocket = {
    send: (data) => {
      arq.send(data.endsWith('\n') ? data.slice(0, -1) : data)
    },
    close: () => {
      void (close === undefined ? arq.close() : close())
    },
    onopen: null,
    onmessage: null,
    onclose: null,
    onerror: null,
  }
  arq.onLine((line) => {
    socket.onmessage?.({ data: `${line}\n` })
  })
  arq.onClosed(() => {
    socket.onclose?.({ code: 1000, reason: 'p2p-closed' })
  })
  // 打洞已经完成 ⇒ 这一层"连上"是既成事实。连接层靠这个回调起握手。
  queueMicrotask(() => socket.onopen?.({}))
  return socket
}

/**
 * **连上之后继续应答 PUNCH**（打洞器退休了，但这条 socket 上还会来打洞包）。
 *
 * 为什么不能收摊：两端是**同时**打的，先成功的一端如果立刻不再回 ACK，晚一步的那一端
 * 永远等不到自己的 PUNCH_ACK —— 结局是"一边 UDP 通了、一边还在中转"，而两边界面都显示
 * "已连接"，最难查的那种。手机侧 `udp_transport.dart` 的 `_answerPunch` 是同一条行为。
 *
 * `pktSeq` 在这里是**独立的小计数器**：打洞包不封箱（没有 nonce），与 ARQ 的密文序号
 * 不共享空间，所以不会撞 nonce。
 */
export function answerPunches(input: {
  socket: UdpSocketPort
  connId: string
  kPunch: Buffer
}): () => void {
  let punchSeq = 0
  return input.socket.subscribe((bytes, from) => {
    const verified = verifyPunch(bytes, input.kPunch)
    if (verified === null || verified.connId !== input.connId) return
    if (verified.flags !== FLAGS.PUNCH) return
    input.socket.send(
      encodePunch(
        {
          flags: FLAGS.PUNCH_ACK,
          connId: input.connId,
          pktSeq: punchSeq++,
          challenge: verified.challenge,
          tsMs: Date.now(),
        },
        input.kPunch,
      ),
      from,
    )
  })
}
