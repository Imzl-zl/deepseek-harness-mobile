/**
 * 内置极简 STUN（RFC 5389 的 `Binding Request` 子集），纯 `node:dgram`。
 *
 * ## 为什么中转要自己答 STUN
 *
 * 手机与电脑跨网直连要先知道**自己**在公网上的 `IP:port`（NAT 映射），而拿映射
 * 只有一条路：向一个公网上的第三方发一个包，让它把"它看到的来源地址"回给你。
 * 我们已经有一台 24 小时在线的公网服务器（就是这台中转），所以不必依赖公共
 * STUN 服务 —— 那类服务的可达性、响应速度与隐私都不由我们掌握。
 *
 * 这里只做**够用**的那一档：应答 `Binding Request`、给 `XOR-MAPPED-ADDRESS`。
 * 不做 `Binding Indication`、不做认证（`MESSAGE-INTEGRITY`）、不做 `CHANGE-REQUEST`、
 * 不做 TURN 分配 —— 打洞只需要"我在外面看起来是什么样"这一个答案。
 *
 * ## 三件事决定它能不能放在公网上裸着
 *
 * 1. **放大倍数**：最小请求 20 字节，IPv4 应答 32 字节、IPv6 应答 44 字节 ——
 *    对伪造来源的反射放大最多 2.2 倍（对比 DNS/NTP 那类几十到几百倍）。
 *    再加上下面的限流，拿它做反射攻击不划算。
 * 2. **按来源地址限流**：令牌桶复用 [`createRateLimiter`]（与 HTTP 面同一个实现，
 *    不再造第二种限流）。键是来源 IP，因为 UDP 上没有身份可认 —— 这是"按 IP 限"
 *    唯一正当的场合（见 `rate-limit.ts` 里那条"按谁限"的说明）。
 * 3. **只回合法请求**：魔数不对、类型不是 `Binding Request`、声明长度与实到字节
 *    不符、超过 512 字节的包**一律静默丢弃**。UDP 上没有"拒绝"这种动作，
 *    回一个错误包本身就是被利用的机会。
 *
 * ## 双栈只用一条 socket
 *
 * `createSocket({ type: 'udp6', ipv6Only: false })` 在同一个端口上同时收 IPv4 与 IPv6。
 * 代价是 IPv4 对端在 Node 里呈现为 `::ffff:a.b.c.d`，所以应答之前**必须**
 * 先归一化（[normalizeSource]）：对端拿到一个 `::ffff:` 地址是没法拨回来的，
 * 而"拿到了映射却拨不回来"正是最难查的那种失败。
 *
 * Note: 为什么不另起 coturn、端口优先级与限流参数怎么来的 ——
 * 见 `.agents/notes/implemented/2026-12-08-relay-builtin-stun.md`。
 */
import { createSocket, type Socket } from 'node:dgram'

import type { ChannelLogger } from './logger.ts'
import { createRateLimiter, type RateLimiter } from './rate-limit.ts'

/** 请求/应答头共 20 字节（类型 2 + 长度 2 + 魔数 4 + 事务 id 12）。 */
const HEADER_BYTES = 20

/** 魔数（RFC 5389 §6）。不是这个值的包一律丢弃 —— 它同时把旧 RFC 3489 挡在外面。 */
const MAGIC_COOKIE = 0x2112a442

const TYPE_BINDING_REQUEST = 0x0001
const TYPE_BINDING_SUCCESS = 0x0101
const ATTR_XOR_MAPPED_ADDRESS = 0x0020

const FAMILY_IPV4 = 0x01
const FAMILY_IPV6 = 0x02

/**
 * 超过这个长度的包直接丢：合法请求只有 20 字节（加几个属性也远到不了这里），
 * 而"愿意解析任意长度"就是给别人一个 CPU 消耗面。
 */
const MAX_REQUEST_BYTES = 512

/** 一次请求的解析结果：只要事务 id（应答必须原样回显它）。 */
export interface BindingRequest {
  transactionId: Buffer
}

/**
 * 从一条 UDP 报文里认出 `Binding Request`。**认不出就返回 `null`**（调用方静默丢弃）。
 *
 * 校验顺序是"先便宜后贵"：长度 → 类型 → 魔数 → 声明长度。全部是常数时间比较，
 * 没有解析循环 —— 这条路径在公网上会被随机包打到，任何"先解完再说"的写法都更贵。
 */
export function parseBindingRequest(message: Buffer): BindingRequest | null {
  if (message.length < HEADER_BYTES || message.length > MAX_REQUEST_BYTES) return null
  if (message.readUInt16BE(0) !== TYPE_BINDING_REQUEST) return null
  if (message.readUInt32BE(4) !== MAGIC_COOKIE) return null
  // 声明长度**不含** 20 字节头。对不上就是被截断或被拼接的包，不猜。
  if (message.readUInt16BE(2) !== message.length - HEADER_BYTES) return null
  return { transactionId: message.subarray(8, 20) }
}

/** 对端地址归一化后的形态（`family` 已是 STUN 的 0x01 / 0x02）。 */
export interface SourceAddress {
  family: number
  /** IPv4 点分四段；IPv6 是 16 字节（不走文本，避免再解析一次）。 */
  bytes: Buffer
  port: number
}

/**
 * 把 Node 给的 `{ address, port }` 归一化成 STUN 能表达的形态。
 *
 * 两件必须做的事：
 * - **IPv4-mapped IPv6**（`::ffff:192.168.1.5`，双栈 socket 下 IPv4 对端都是这个形态）
 *   要还原成 IPv4：给客户端一个 `::ffff:` 地址它拨不回来；
 * - 认不出的地址返回 `null`（丢弃）。**不猜**：拿不到真实来源就不该应答，
 *   否则客户端会拿到一个假映射，然后在打洞时对着空气发包。
 */
export function normalizeSource(address: string, port: number): SourceAddress | null {
  const v4 = ipv4Bytes(address)
  if (v4 !== null) return { family: FAMILY_IPV4, bytes: v4, port }
  const mapped = /^::ffff:(\d+\.\d+\.\d+\.\d+)$/i.exec(address)
  if (mapped !== null) {
    const bytes = ipv4Bytes(mapped[1]!)
    if (bytes !== null) return { family: FAMILY_IPV4, bytes, port }
  }
  const v6 = ipv6Bytes(address)
  if (v6 !== null) return { family: FAMILY_IPV6, bytes: v6, port }
  return null
}

function ipv4Bytes(text: string): Buffer | null {
  const parts = text.split('.')
  if (parts.length !== 4) return null
  const bytes = Buffer.alloc(4)
  for (let index = 0; index < 4; index += 1) {
    const part = parts[index]!
    if (!/^\d{1,3}$/.test(part)) return null
    const value = Number(part)
    if (value > 255) return null
    bytes[index] = value
  }
  return bytes
}

/**
 * IPv6 文本 → 16 字节。手写而不是找库：这里只需要**回显**一个地址，
 * 而 Node 的 `net` 只给版本号不给字节（`net.isIPv6`）。支持 `::` 压缩与
 * 末尾内嵌 IPv4（`::ffff:1.2.3.4` 已在 [normalizeSource] 里先被还原）。
 */
function ipv6Bytes(text: string): Buffer | null {
  if (!text.includes(':')) return null
  const halves = text.split('::')
  if (halves.length > 2) return null
  const head = halves[0] === '' ? [] : halves[0]!.split(':')
  const tail = halves.length === 2 && halves[1] !== '' ? halves[1]!.split(':') : []
  if (halves.length === 1 && head.length !== 8) return null
  const groups: number[] = []
  for (const group of head) {
    const value = parseHextet(group)
    if (value === null) return null
    groups.push(value)
  }
  // `::` 至少代表一个 0 组：head + tail 不能铺满 8 组。
  if (halves.length === 2) {
    const fill = 8 - head.length - tail.length
    if (fill < 1) return null
    for (let index = 0; index < fill; index += 1) groups.push(0)
  }
  for (const group of tail) {
    // 末尾允许内嵌 IPv4（`::1.2.3.4` 的写法）：占最后两个 16 位组。
    if (group.includes('.')) {
      const bytes = ipv4Bytes(group)
      if (bytes === null || group !== tail[tail.length - 1]) return null
      groups.push(bytes.readUInt16BE(0), bytes.readUInt16BE(2))
      continue
    }
    const value = parseHextet(group)
    if (value === null) return null
    groups.push(value)
  }
  if (groups.length !== 8) return null
  const bytes = Buffer.alloc(16)
  for (let index = 0; index < 8; index += 1) bytes.writeUInt16BE(groups[index]!, index * 2)
  return bytes
}

function parseHextet(group: string): number | null {
  if (!/^[0-9a-fA-F]{1,4}$/.test(group)) return null
  return parseInt(group, 16)
}

/**
 * 应答字节：`Binding Success Response` + `XOR-MAPPED-ADDRESS`。
 *
 * **长度是固定的**（IPv4 32 字节 / IPv6 44 字节），没有变长属性 —— 这也是它
 * 不会被当作放大器的原因之一：应答大小不由请求内容决定。
 *
 * XOR 规则（RFC 5389 §15.2）：端口与魔数高 16 位异或；IPv4 与魔数异或；
 * IPv6 与「魔数 + 事务 id」（共 16 字节）异或。
 */
export function encodeBindingSuccess(transactionId: Buffer, source: SourceAddress): Buffer {
  const xored = Buffer.from(source.bytes)
  const port = source.port ^ (MAGIC_COOKIE >>> 16)
  if (source.family === FAMILY_IPV4) {
    for (let index = 0; index < 4; index += 1) {
      const mask = (MAGIC_COOKIE >>> (24 - index * 8)) & 0xff
      xored.writeUInt8(xored.readUInt8(index) ^ mask, index)
    }
  } else {
    const key = Buffer.alloc(16)
    key.writeUInt32BE(MAGIC_COOKIE, 0)
    transactionId.copy(key, 4)
    for (let index = 0; index < 16; index += 1) {
      xored.writeUInt8(xored.readUInt8(index) ^ key.readUInt8(index), index)
    }
  }
  const attribute = Buffer.alloc(4 + 4 + xored.length)
  attribute.writeUInt16BE(ATTR_XOR_MAPPED_ADDRESS, 0)
  attribute.writeUInt16BE(4 + xored.length, 2)
  attribute.writeUInt8(0, 4) // 保留位
  attribute.writeUInt8(source.family, 5)
  attribute.writeUInt16BE(port, 6)
  xored.copy(attribute, 8)

  const header = Buffer.alloc(HEADER_BYTES)
  header.writeUInt16BE(TYPE_BINDING_SUCCESS, 0)
  header.writeUInt16BE(attribute.length, 2)
  header.writeUInt32BE(MAGIC_COOKIE, 4)
  transactionId.copy(header, 8)
  return Buffer.concat([header, attribute])
}

export interface StunResponderOptions {
  /** 每个来源地址的突发上限（令牌桶容量）。 */
  capacity?: number
  /** 每个来源地址每秒补多少令牌。 */
  refillPerSecond?: number
  now?: () => number
  log?: ChannelLogger
}

/**
 * 默认限流参数。为什么是这两个数：
 * - 一次打洞（一个设备、一条 socket）只发个位数请求，**60 的突发**给足余量；
 * - **30/秒**的长期速率足以支撑同一公网 IP 后面整户人家（NAT 后所有设备共用一个来源地址）
 *   同时配几台电脑，而对着 32 字节的应答把这个速率打满，也换不到任何有用的带宽。
 */
const DEFAULT_CAPACITY = 60
const DEFAULT_REFILL_PER_SECOND = 30

/** 报文 → 该回什么（`null` = 静默丢弃）。 */
export type StunResponder = (
  message: Buffer,
  source: { address: string; port: number },
) => Buffer | null

/**
 * 组一个**无状态**应答器：解析 + 限流 + 编码，不碰 socket。
 *
 * 单独抽出来是为了让那三件事能被逐条断言（限流的时钟是注入的，所以不需要
 * "睡一会儿再看"）；socket 那一层只负责收包、回包与生命周期。
 */
export function createStunResponder(options: StunResponderOptions = {}): StunResponder {
  const limiter: RateLimiter = createRateLimiter({
    capacity: options.capacity ?? DEFAULT_CAPACITY,
    refillPerSecond: options.refillPerSecond ?? DEFAULT_REFILL_PER_SECOND,
    ...(options.now === undefined ? {} : { now: options.now }),
    ...(options.log === undefined ? {} : { log: options.log }),
  })
  return (message, source) => {
    const request = parseBindingRequest(message)
    if (request === null) return null
    const normalized = normalizeSource(source.address, source.port)
    if (normalized === null) {
      options.log?.debug(`STUN：来源地址认不出（${source.address}），丢弃`)
      return null
    }
    // 限流键是**来源 IP，不带端口**：端口由攻击者随便换，按端口限等于没限。
    const decision = limiter.take(normalized.bytes.toString('hex'))
    if (!decision.allowed) {
      options.log?.debug(
        `STUN：${source.address} 被限流${decision.retryAfterMs === null ? '' : `（约 ${decision.retryAfterMs}ms 后可再试）`}`,
      )
      return null
    }
    return encodeBindingSuccess(request.transactionId, normalized)
  }
}

export interface StunServerOptions extends StunResponderOptions {
  /** `0` = 不启动（由调用方决定，见 `resolveStunPort`）。 */
  port: number
  /** 绑定地址。默认 `::`（双栈）；只想要 IPv4 时写 `0.0.0.0`。 */
  host?: string
}

export interface StunServer {
  readonly port: number
  close(): Promise<void>
}

/**
 * 起一个 STUN 应答 socket。
 *
 * `error` 事件必须接住：端口被占时 `bind` 只把这个错误交给它，没人听就是
 * 一个静默的半死服务（HTTP 那边同理，见 `server.ts`）。这里把它转成
 * promise 的 reject，让 `main.ts` 的启动失败走同一条"大声退出"的路。
 */
export async function startStun(options: StunServerOptions): Promise<StunServer> {
  const host = options.host ?? '::'
  const socket: Socket = createSocket({
    type: host.includes(':') ? 'udp6' : 'udp4',
    // 双栈：同一个端口同时收 IPv4 与 IPv6。IPv4 对端会呈现成 `::ffff:a.b.c.d`，
    // 由 `normalizeSource` 还原。
    ...(host.includes(':') ? { ipv6Only: false } : {}),
  })
  const respond = createStunResponder(options)
  socket.on('message', (message, info) => {
    const reply = respond(message, { address: info.address, port: info.port })
    if (reply === null) return
    // 回包失败（对端已消失、接口抖动）不该让进程退出：UDP 本来就是"发了算"。
    socket.send(reply, info.port, info.address, (error) => {
      if (error !== null) options.log?.debug(`STUN：回包失败（${info.address}:${info.port}）${error.message}`)
    })
  })
  await new Promise<void>((resolve, reject) => {
    const onError = (error: Error): void => reject(error)
    socket.once('error', onError)
    socket.bind(options.port, host, () => {
      socket.off('error', onError)
      resolve()
    })
  })
  const bound = socket.address().port
  options.log?.info(`STUN 已监听 udp://${host}:${bound}（只答 Binding Request）`)
  return {
    port: bound,
    close: () =>
      new Promise<void>((resolve) => {
        try {
          socket.close(() => resolve())
        } catch {
          // 已经关了：`close()` 对未监听/已关闭的 socket 抛错，这里等价于目标达成。
          resolve()
        }
      }),
  }
}

/**
 * 解析"要不要开 STUN、开在哪个端口"。
 *
 * 顺序是**环境变量优先**：容器编排里 `RELAY_STUN_PORT` 决定映射哪个端口
 * （compose 的 `3478:3478/udp` 必须与它一致），而配置文件是可拍照的部署产物 ——
 * 同一份 config 在开发机与服务器上可能想要不同的答案。两者都没有 ⇒ `0`（不启）。
 *
 * 非法值**抛错**而不是当作 0：一个"配了但没起"的 STUN 会伪装成"服务器不支持打洞"，
 * 客户端于是悄悄回退公共 STUN —— 那是本仓最不愿意见到的那类静默降级。
 */
export function resolveStunPort(
  configPort: unknown,
  envPort: string | undefined,
): number {
  const raw = envPort !== undefined && envPort !== '' ? envPort : configPort
  if (raw === undefined || raw === null || raw === '') return 0
  const value = typeof raw === 'number' ? raw : Number(raw)
  if (!Number.isInteger(value) || value < 0 || value > 65535) {
    throw new Error(`STUN 端口不合法：${String(raw)}（要 1–65535，或 0 / 不写 = 不启动）`)
  }
  return value
}
