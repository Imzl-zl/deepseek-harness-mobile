/**
 * 极简 STUN 客户端：只做"发一个 Binding Request、解出 IPv4 的 `XOR-MAPPED-ADDRESS`"。
 *
 * 规范在 `docs/subsystems/p2p-direct.md` §2。它是跨网打洞的**第一问**：
 * 手机与电脑都坐在 NAT 后面，谁也不知道自己在公网上是什么样，只能问一个公网上的
 * 第三方。服务端实现在 `relay/src/stun.ts`（同一台中转，`:3478`）。
 *
 * ## 两条必须记住的规矩
 *
 * 1. **不假设固定偏移**：属性区要逐个走。公共 STUN 会在 `XOR-MAPPED-ADDRESS` 前面塞
 *    `SOFTWARE` / `MAPPED-ADDRESS` / `RESPONSE-ORIGIN`（实测 `stun.miwifi.com` 回 68 字节，
 *    而我们自己的服务端只回 32）。按偏移 28 直接切地址会在公共 STUN 上解出垃圾。
 * 2. **失败不抛**：全部服务器都不应时返回 `null`，由调用方判成 `stun_failed` 并留在中转。
 *    自建中转的 `:3478` 需要服务器所有人去控制台放行（`docs/cookbook/relay-on-a-server.md` §6.9），
 *    未放行时**必须**自动回退公共 STUN，而不是报错。
 */
import type { P2pLogger, P2pPeer, UdpSocketPort } from './udp-socket.js'

/** STUN 拿到的公网映射。 */
export interface MappedAddress {
  ip: string
  port: number
}

const MAGIC_COOKIE = 0x2112a442

/** 20 字节 Binding Request（`type 0x0001`、长度 0、魔数、12 字节事务 id）。 */
export function encodeBindingRequest(transactionId: Buffer): Buffer {
  if (transactionId.length !== 12) throw new Error(`事务 id 必须是 12 字节（收到 ${transactionId.length}）`)
  const request = Buffer.alloc(20)
  request.writeUInt16BE(0x0001, 0)
  request.writeUInt16BE(0, 2)
  request.writeUInt32BE(MAGIC_COOKIE, 4)
  transactionId.copy(request, 8)
  return request
}

/**
 * 从应答里解出 IPv4 的 `XOR-MAPPED-ADDRESS`；解不出返回 `null`。
 *
 * 只认 `family = 0x01`：srflx 候选统一走 IPv4。IPv6 那条腿不用 STUN ——
 * 家宽的 GUA 是本地就知道的地址，不需要问任何人。
 */
export function parseXorMappedV4(response: Buffer): MappedAddress | null {
  if (response.length < 20) return null
  if (response.readUInt16BE(0) !== 0x0101) return null
  if (response.readUInt32BE(4) !== MAGIC_COOKIE) return null
  const end = 20 + response.readUInt16BE(2)
  if (end > response.length) return null
  for (let offset = 20; offset + 4 <= end; ) {
    const type = response.readUInt16BE(offset)
    const length = response.readUInt16BE(offset + 2)
    const valueAt = offset + 4
    if (valueAt + length > end) return null
    if (type === 0x0020) {
      if (length !== 8) return null
      if (response.readUInt8(valueAt + 1) !== 0x01) return null
      const port = response.readUInt16BE(valueAt + 2) ^ 0x2112
      const address = [...response.subarray(valueAt + 4, valueAt + 8)]
        .map((byte, index) => byte ^ [0x21, 0x12, 0xa4, 0x42][index]!)
        .join('.')
      return { ip: address, port }
    }
    // 属性区按 4 字节对齐（RFC 5389 §15）。
    offset = valueAt + Math.ceil(length / 4) * 4
  }
  return null
}

/** `host:port` → `{host, port}`。IPv6 字面量不带方括号时按最后一个 `:` 切。 */
export function parseStunServer(text: string): P2pPeer | null {
  const trimmed = text.trim()
  const cut = trimmed.lastIndexOf(':')
  if (cut <= 0) return null
  const port = Number(trimmed.slice(cut + 1))
  if (!Number.isInteger(port) || port <= 0 || port > 65535) return null
  const host = trimmed.slice(0, cut).replace(/^\[/, '').replace(/\]$/, '')
  if (host === '') return null
  return { address: host, port }
}

export interface QueryStunOptions {
  socket: UdpSocketPort
  /** `host:port` 列表，**按顺序试**：内置中转的 `:3478` 在前，公共 STUN 兜底。 */
  servers: readonly string[]
  /** 每个服务器的等待上限。 */
  timeoutMs?: number
  log?: P2pLogger
  /** 定时器缝（单测注入，避免真等）。 */
  schedule?: (ms: number, run: () => void) => () => void
}

const DEFAULT_TIMEOUT_MS = 1500

/**
 * 依次问每个服务器，回第一个解出来的映射；全失败回 `null`（**不抛**）。
 *
 * 为什么按顺序而不是并发：并发会让"内置中转明明可用却先用了公共 STUN"变成常态
 * （公共 STUN 通常更快，因为它更近），而我们希望映射来自自己的服务器 ——
 * 少一个第三方知道"谁在什么时候要打洞"。
 */
export async function queryStun(options: QueryStunOptions): Promise<MappedAddress | null> {
  const timeoutMs = options.timeoutMs ?? DEFAULT_TIMEOUT_MS
  const schedule = options.schedule ?? ((ms, run) => {
    const handle = setTimeout(run, ms)
    return () => clearTimeout(handle)
  })
  for (const server of options.servers) {
    const peer = parseStunServer(server)
    if (peer === null) {
      options.log?.warn(`STUN 地址不合法，跳过：${server}`)
      continue
    }
    const mapped = await queryOne(options.socket, peer, timeoutMs, schedule)
    if (mapped !== null) return mapped
    options.log?.warn(`STUN 无应答：${server}`)
  }
  return null
}

function queryOne(
  socket: UdpSocketPort,
  peer: P2pPeer,
  timeoutMs: number,
  schedule: (ms: number, run: () => void) => () => void,
): Promise<MappedAddress | null> {
  return new Promise<MappedAddress | null>((resolve) => {
    const transactionId = Buffer.alloc(12)
    // 事务 id 只用于匹配自己的应答：进程内随机足够（它不承担任何密码学职责）。
    for (let index = 0; index < 12; index += 1) transactionId[index] = Math.floor(Math.random() * 256)
    let unsubscribe = (): void => {}
    let cancelTimer = (): void => {}
    let settled = false
    const finish = (value: MappedAddress | null): void => {
      if (settled) return
      settled = true
      cancelTimer()
      unsubscribe()
      resolve(value)
    }
    unsubscribe = socket.subscribe((bytes, from) => {
      if (from.port !== peer.port) return
      if (bytes.length < 20) return
      if (bytes.readUInt32BE(4) !== MAGIC_COOKIE) return
      if (!bytes.subarray(8, 20).equals(transactionId)) return
      finish(parseXorMappedV4(bytes))
    })
    cancelTimer = schedule(timeoutMs, () => finish(null))
    socket.send(encodeBindingRequest(transactionId), peer)
  })
}
