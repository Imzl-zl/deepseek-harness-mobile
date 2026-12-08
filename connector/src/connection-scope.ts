/** 每连接的订阅、方法面与认证状态。候选配对不能进入普通业务。
 * 决策：.agents/notes/implemented/2026-10-08-pairing-v2-and-device-connections.md。
 */
import type { JobControlPort } from './dsh/jobs.js'
import { resolveSessionAddress, type SessionsPort } from './dsh/sessions.js'
import { createHandlers, type HandlerDeps } from './handlers.js'
import type { PairingEndpoint } from './pairing-endpoint.js'
import type { PairingCandidate } from './pairing.js'
import { createJobSubscriptions } from './job-subscriptions.js'
import { createMethodFace } from './method-face.js'
import { createSessionPager } from './session-page.js'
import { createSessionSubscriptions } from './session-subscriptions.js'
import {
  METRIC,
  outMethodBytesMetric,
  type ChannelLogger,
  type ChannelMetrics,
} from './observability.js'
import type { Idempotency } from './idempotency.js'
import type { SessionBuffer } from './session-buffer.js'
import type { DeviceAppState, TransportKind } from './presence.js'
import type { WireFrame } from './protocol/frame.js'
import { hostStatePayload, type HostStateKey } from './protocol/host-state.js'
import { ProtocolError } from './protocol/errors.js'
import type { ConnectionPort } from './transport/connection.js'

/**
 * 设备瞬时状态的上报面（契约 §6.2 仲裁判定的输入）。
 *
 * 实现是挂载级的 `presence.ts`；这里只持有窄接口，于是"每连接装配"不认识挂载级的状态表。
 */
export interface DevicePresenceSink {
  /**
   * 设备完成鉴权、连接进入服务态。
   *
   * @param holder - 这条连接的令牌：同一台设备换网重连时，旧连接迟到的 `offline`
   *   靠它认出"记录已经不属于我了"（见 `presence.ts` 的 `offline`）。
   */
  online(devId: string, holder?: object, transportKind?: TransportKind): void
  /** 连接离开服务态（令牌不同则视为旧连接迟到，不删记录）。 */
  offline(devId: string, holder?: object): void
  /** 手机声明前后台态（`sync.hello`）。 */
  app(devId: string, state: DeviceAppState): void
  /** 订阅集整体覆盖。 */
  subscriptions(devId: string, sids: readonly string[]): void
  /** 手机在这个会话上答了一次话。 */
  interacted(devId: string, sid: string, at: number): void
}

/**
 * **每连接**才能回答的问题："这条连接是哪台设备"。
 *
 * 由本文件自己构造（`deviceId` 本来就是它的状态），方法面与 `sync.hello` /
 * `interaction.respond` 通过它拿到设备身份与 presence 上报面。
 */
export interface ConnectionIdentity {
  /** 这条连接当前服务的设备；未完成鉴权（或已结束服务）时是 `null`。 */
  deviceId(): string | null
  presence: DevicePresenceSink
}

export interface ConnectionScopeDeps {
  logger: ChannelLogger
  metrics: ChannelMetrics
  handlers: Omit<HandlerDeps, 'jobSubscriptions' | 'sessionSubscriptions' | 'sessionPager'>
  sessions: SessionsPort
  buffer: SessionBuffer
  jobControl: JobControlPort | null
  idempotency: Idempotency | null
  /**
   * 本连接的 presence 上报面（实现是挂载级的 `presence.ts`）。**可缺**：只为
   * "不需要 presence 的装配"留的口子（例如只测方法面的用例）。缺了 `sync.hello`
   * 仍然能答，只是不上报前后台态。
   */
  presence?: DevicePresenceSink
  /**
   * 这条连接走哪条腿（局域网直连 / P2P / 中转）。**由装配层按"这条 socket 从哪来"给定**。
   *
   * 只用于**上报事实**（管理面的设备行要说"此刻这条是 P2P 还是中转"）；
   * 缺了就不报那个字段 —— 不猜、不按配置推（同一台设备换网后会变）。
   */
  transportKind?: TransportKind
  /**
   * 该会话上仍在途的 ask 事件（重连重投，见 `session-subscriptions.ts` 的 `pendingOf`）。
   * **可缺**：只测方法面 / 订阅骨架的用例不需要它；缺了就是"没有要重投的"。
   */
  pendingAsks?: (sid: string) => readonly { seq: number; body: string }[]
  /**
   * 把**活连接的作用域**交给挂载级，返回注销函数（这条连接收口时调）。
   *
   * 存在的理由：所有下行帧原本都由"某条连接自己的订阅/方法面"发出，所以从不需要一份
   * "所有活连接"的册子；而会话运行态（`status` 帧）是**宿主事件驱动、会话级**的，
   * 得由挂载级广播给每一条在服务的连接。**可缺**：只测方法面的装配不需要它。
   */
  registerScope?: (scope: ConnectionScope) => () => void
  /**
   * 一台设备**完成业务鉴权**时通知挂载级（`deviceEstablished` 之后）。
   *
   * 重新配对的收尾靠它：新身份真的连上来才说明新凭据已经在用，那时才能裁掉
   * 被它替换的旧行（见 `index.ts` 的 `pruneReplaced`）。**可缺**：只测方法面的
   * 装配不需要它。
   */
  onDeviceEstablished?: (devId: string) => void
}
export interface PairingScope {
  candidate: PairingCandidate
  endpoint: PairingEndpoint
}
export interface ConnectionScope {
  deviceEstablished(devId: string): void
  pairingEstablished(): void
  servingEnded(): void
  handleFrame(frame: WireFrame): void
  /**
   * 推一条**会话运行态**（`status` 帧，宿主 `api-session/status` 的转发）。
   *
   * 只在**这台设备已完成鉴权**时发（待配对通道与未认证连接一律不发）；
   * 窗口满 / 不在服务态时 `port.send` 自己回 `false`。
   * **不排队、不重试**：运行态是瞬时事实，丢掉一拍不要紧 —— 下一条会补上，
   * 手机侧还有首包 `session.list.running` 当初值。
   */
  sendStatus(sid: string, running: boolean): boolean
  /**
   * 推一条**宿主状态变更提示**（`host` 帧，契约 §5.9）。
   *
   * 与 [sendStatus] 同一条纪律：只在这台设备已完成鉴权时发，窗口满 / 不在服务态时
   * `port.send` 自己回 `false`，**不排队、不重试** —— 提示丢了由"下一次重取"兜
   * （`sync.hello` 的落点、打开会话、回到前台都会重取）。
   *
   * @param keys - 要重取哪些快照（方法名）。
   * @param sid - 会话级 key 的定向依据；宿主级 key 忽略它。
   *
   * Note: 为什么触发点全听宿主事件、为什么不再"跳过发起者" —— 见
   * `.agents/notes/implemented/2026-10-31-host-state-sync.md`。
   */
  sendHostStateChanged(keys: readonly HostStateKey[], sid?: string): boolean
}

export function createConnectionScope(
  port: ConnectionPort,
  deps: ConnectionScopeDeps,
  pairing?: PairingScope,
): ConnectionScope {
  const { logger, metrics } = deps
  let deviceId: string | null = null
  let pairingReady = false
  let generation = 0
  /**
   * 本连接在 presence 里的**占位令牌**（每连接一个）。
   *
   * 同一台设备换网重连时新旧两条连接会重叠一小段：新连接把记录接管到自己的令牌上，
   * 旧连接迟到的 `offline(devId, 旧令牌)` 因此不会删掉新连接的服务位。
   */
  const holder = Object.freeze({})
  const jobSubscriptions = deps.jobControl === null ? null : createJobSubscriptions({
    source: deps.jobControl,
    send: (sid, output) => {
      if (port.state !== 'serving') return 'closed'
      return port.send({ v: 1, t: 'job', sid, box: JSON.stringify(output) }) ? 'sent' : 'paused'
    },
    waitWritable: () => port.whenWritable('job'), log: logger,
  })
  const sessionSubscriptions = createSessionSubscriptions({
    source: deps.sessions, buffer: deps.buffer,
    // **子会话的地址要带父会话 id**（判据在清单行里，见 `resolveSessionAddress`）——
    // 少了它，宿主对子会话的 `follow` 直接拒绝，手机进去是一片空白。
    addressOf: (dshSessionId) => resolveSessionAddress(deps.sessions, dshSessionId),
    ...(deps.pendingAsks === undefined ? {} : { pendingOf: deps.pendingAsks }),
    send: (out) => {
      if (port.state !== 'serving') return 'closed'
      const frame = out.t === 'ev'
        ? { v: 1 as const, t: 'ev' as const, sid: out.sid, seq: out.seq, box: out.body }
        : { v: 1 as const, t: 'live' as const, sid: out.sid, stream: out.stream, rev: out.rev, box: out.body }
      // 字节记账**不在这里**：`out_frame.<t>` 由连接层在唯一出帧点 `emit` 记，
      // 否则只有经过本文件的帧才被计量（`status` / `host` / `credit` / 握手帧全漏）。
      // 见 `transport/connection.ts` 的 `onBytesOut` 与 `observability.ts`。
      return port.send(frame) ? 'sent' : 'paused'
    },
    waitWritable: () => port.whenWritable('ev'), log: logger,
    // **订阅变化就上报 presence**：`foreground` 档的 claim 判据是"前台且已订阅该 sid"，
    // 而订阅集只有这一处是权威（`sessionSubscriptions` 自己的 entries）。
    onChange: (sids) => {
      const devId = deviceId
      if (devId !== null) deps.presence?.subscriptions(devId, sids)
    },
  })
  const sessionPager = createSessionPager({ sessions: deps.sessions, cursorOf: (sid) => sessionSubscriptions.cursorOf(sid), log: logger })
  /**
   * 本连接的设备身份窗口。**由这里构造而不是外面传进来**：`deviceId` 本来就是本作用域的
   * 状态（`deviceEstablished` 写、`servingEnded` 清），让外面持有一个 getter 只会多一处
   * 可能与真实状态不一致的副本。
   */
  const identity: ConnectionIdentity | undefined =
    deps.presence === undefined ? undefined : { deviceId: () => deviceId, presence: deps.presence }
  const methodFace = createMethodFace({
    handlers: createHandlers({
      ...deps.handlers, sessionSubscriptions, sessionPager,
      ...(jobSubscriptions === null ? {} : { jobSubscriptions }),
      // 两个**每连接**才答得了的方法面（`sync.hello` 要上报前后台态、
      // `interaction.respond` 要记 lastInteractedAt 并可能收束在途 claim）：
      // 它们需要"这条连接是哪台设备"，而那只有本作用域知道。
      ...(identity === undefined ? {} : { connection: identity }),
    }),
    ...(deps.idempotency === null ? {} : { idempotency: deps.idempotency }),
    onError: (message, detail) => logger.warn(message, detail),
    // 纯观测：按方法记应答字节（哪一份快照贵，先治哪一个）。
    onResponse: (method, bytes) => metrics.increment(outMethodBytesMetric(method), bytes),
  })

  return {
    sendStatus(sid, running) {
      if (deviceId === null) return false
      return port.send({ v: 1, t: 'status', sid, box: JSON.stringify({ running }) })
    },
    sendHostStateChanged(keys, sid) {
      // 两个早退都是**有意义的**，不是防御性写法：
      // ① 未鉴权的连接（待配对通道）不该知道宿主状态；
      // ② 空清单不发（"可能过期了，但没有东西要重取"没有任何消费者）。
      if (deviceId === null) return false
      if (keys.length === 0) return false
      const sent = port.send({
        v: 1,
        t: 'host',
        ...(sid === undefined ? {} : { sid }),
        box: hostStatePayload(keys),
      })
      // 只有**真的发出去了**才计数：满窗 / 不在服务态时这一条没上线，
      // 记成"推过"会让真机排查时把"没推"与"推了没生效"混成一件事。
      if (sent) metrics.increment(METRIC.hostStateNotices)
      return sent
    },
    deviceEstablished(devId) {
      if (pairing !== undefined) throw new Error('配对候选不能激活普通业务身份')
      deviceId = devId
      // 鉴权完成 = 这台设备在线了。**前台态此时仍为 false**（还没收到 `sync.hello`），
      // 于是一个刚连上的设备不会被 `foreground` 档误判成"用户正看着手机"。
      deps.presence?.online(devId, holder, deps.transportKind)
      // 新身份真的连上了：重新配对替换掉的旧行现在才能裁（`index.ts` 的 `pruneReplaced`）。
      deps.onDeviceEstablished?.(devId)
    },
    pairingEstablished() {
      if (pairing === undefined) throw new Error('普通设备连接不能激活配对通道')
      pairingReady = true
    },
    servingEnded() {
      generation += 1
      pairingReady = false
      // 断开 = 这台设备下线。**整条记录作废**（订阅集属于这条连接）——
      // 见 `presence.ts` 的 `offline`。带令牌：同一台设备的新连接已经接管记录时，
      // 这里什么都不做（否则会把新连接的服务位抹掉）。
      if (deviceId !== null) deps.presence?.offline(deviceId, holder)
      deviceId = null
      jobSubscriptions?.stopAll()
      sessionSubscriptions.stopAll()
    },
    handleFrame(frame) {
      if (frame.t === 'ping') {
        port.send({ v: 1, t: 'pong', id: frame.id, box: '' })
        return
      }
      if (frame.t === 'pong' || frame.t === 'credit' || frame.t === 'presence') return
      if (pairing !== undefined) {
        if (!pairingReady || frame.t !== 'pair-commit') {
          throw new ProtocolError('protocol/not-paired', '待配对连接只允许加密授权提交')
        }
        const activeGeneration = generation
        void pairing.endpoint.handle(frame.box, pairing.candidate).then((result) => {
          if (generation !== activeGeneration || !pairingReady) return
          if (!port.send({ v: 1, t: 'pair-result', id: frame.id, box: JSON.stringify(result) })) {
            logger.warn('配对结果未送达，设备应核对授权状态后重试')
          }
        })
        return
      }
      if (deviceId === null) throw new ProtocolError('protocol/not-paired', '设备尚未完成认证')
      if (frame.t === 'persisted') {
        deps.buffer.ack(frame.sid, deviceId, frame.seq)
        return
      }
      if (frame.t === 'req') {
        const activeGeneration = generation
        void methodFace.handle(frame).then((response) => {
          if (response === null || activeGeneration !== generation) return
          if (!port.send(response)) {
            metrics.increment(METRIC.rejectedFrames)
            logger.warn(`应答 ${frame.id} 未送达`)
          }
        })
        return
      }
      metrics.increment(METRIC.rejectedFrames)
      throw new ProtocolError('protocol/bad-frame', `设备不能在本连接发送 ${frame.t}`)
    },
  }
}
