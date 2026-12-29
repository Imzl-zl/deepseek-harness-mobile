/**
 * `p2p.negotiate` 的电脑侧：收候选 → 先回自己的候选 → **后台打洞** → 成功后把
 * 这条 UDP 通道当成一条新的入站连接交给连接层。
 *
 * 规范 `docs/subsystems/p2p-direct.md` §1（三段流程）与 §7（与既有通道的关系）。
 *
 * ## 为什么"先回包、后打洞"
 *
 * 打洞是**双向同时**的动作（§4.2）：手机需要电脑的候选才知道往哪打，电脑也需要手机的。
 * 把候选回包压在 3 秒的打洞之后，等于让两端串行等待 —— 而在有状态防火墙下串行等待
 * 必然死锁（谁都不先开口）。所以这个端口只等"候选收集完"，打洞在后台继续。
 *
 * ## 为什么它不认识连接层
 *
 * 打通用的是 `DialSocket`（`connection.ts:114` 的窄形状），由装配层在 `onPunched` 里
 * 自己去 `makeConnection()`。端口只负责"打通"，不负责"装配"。
 *
 * ## 只保留最后一次尝试
 *
 * 手机重连或换网时会连续发两次协商。**旧的那次不再交给连接层**（它打通了也立刻收掉）：
 * 两条同时打洞会互相抢 NAT 映射，而"上一次的 socket"在换网之后本来就是死路。
 */
import type { DialSocket } from '../connection.js'
import { establishP2p, type CandidateWire, type P2pSession } from './p2p-manager.js'
import type { P2pFailReason } from './puncher.js'
import type { P2pLogger, P2pPeer } from './udp-socket.js'

/** `p2p.negotiate` 的请求载荷（**已过 E2EE**，中转看不到）。 */
export interface P2pNegotiateRequest {
  /** 4 字节会话标识（十六进制 8 字符）。 */
  connId: string
  /** 32 字节临时打洞密钥（base64url 解码后）。 */
  punchKey: Buffer
  /** 手机那边的候选。 */
  candidates: CandidateWire[]
}

export interface P2pNegotiateAnswer {
  ok: true
  /** 电脑这边的候选（手机据此开始打洞）。 */
  candidates: CandidateWire[]
}

export interface P2pNegotiateRefusal {
  ok: false
  /** 不能打洞的原因。手机据此**留在中转**并如实显示（不伪装直连）。 */
  reason: P2pFailReason | 'disabled'
}

export interface P2pNegotiatorPort {
  negotiate(request: P2pNegotiateRequest): Promise<P2pNegotiateAnswer | P2pNegotiateRefusal>
}

export interface P2pNegotiatorOptions {
  /** 打通用出来的 socket 交给谁（装配层在这里 `makeConnection().attach(socket)`）。 */
  onPunched: (socket: DialSocket, peer: P2pPeer, close: () => Promise<void>) => void
  log?: P2pLogger
  /** STUN 服务器（默认 `stun.miwifi.com:3478` + `stun.qq.com:3478`）。 */
  stunServers?: readonly string[]
}

export function createP2pNegotiator(options: P2pNegotiatorOptions): P2pNegotiatorPort {
  let generation = 0

  return {
    async negotiate(request) {
      if (!/^[0-9a-f]{8}$/.test(request.connId) || request.punchKey.length !== 32) {
        // 形状不对是**手机侧的 bug**，不是"网络不行"：回 `udp_blocked` 会把排查带偏。
        throw new Error('p2p.negotiate 参数形状不对（connId 要 8 位十六进制、punchKey 要 32 字节）')
      }
      // 兼容既有 wire reason；这里的事实只有“请求方没有提供候选”，不证明 UDP 被拦或电脑无地址。
      if (request.candidates.length === 0) return { ok: false, reason: 'udp_blocked' }

      const mine = ++generation
      let answerSent = false
      return new Promise<P2pNegotiateAnswer | P2pNegotiateRefusal>((resolve) => {
        const session: Promise<P2pSession> = establishP2p({
          peerCandidates: request.candidates,
          connId: request.connId,
          punchKey: request.punchKey,
          // 电脑是**应答方**：它没有发起 negotiate，所以收发密钥与手机相反（规范 §3.3）。
          role: 'responder',
          ...(options.stunServers === undefined ? {} : { stunServers: options.stunServers }),
          ...(options.log === undefined ? {} : { log: options.log }),
          onLocalCandidates: (candidates) => {
            answerSent = true
            resolve({ ok: true, candidates })
          },
        })
        session.then(
          (opened) => {
            if (mine !== generation) {
              // 更晚的一次协商已经开始了：这一条的 socket 是旧会话的死路，直接收掉。
              options.log?.info('P2P 打通了，但它已被更新的协商取代 —— 收掉')
              void opened.close()
              return
            }
            options.log?.info(`P2P 已打通：${opened.peer.address}:${opened.peer.port}（${opened.punchRttMs}ms）`)
            options.onPunched(opened.dialSocket, opened.peer, opened.close)
          },
          (error: unknown) => {
            const reason = (error as { reason?: P2pFailReason }).reason ?? 'timeout'
            options.log?.warn(`P2P 未打通（${reason}）：${error instanceof Error ? error.message : String(error)}`)
            // 候选已经回出去了（手机已经在打洞），它自己会超时并留在中转；
            // 这里只把原因记进日志 —— 不额外发明一条"事后失败"的消息。
            if (!answerSent) resolve({ ok: false, reason })
          },
        )
      })
    },
  }
}
