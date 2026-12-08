/**
 * P2P 的 socket 缝与 `node:dgram` 薄封装（`docs/subsystems/p2p-direct.md` §6）。
 *
 * 上层（STUN 客户端、打洞器、ARQ）**只认 [UdpSocketPort]**：于是"丢包 / 乱序 /
 * 重复 / 只有单向通"这些最难在真机上复现的场景，可以在单测里用内存实现精确构造
 * （`tests/support/memory-udp.ts`），不需要两张真 socket 互相打。
 *
 * `node:dgram` 只出现在这个文件里 —— 与手机侧 `platform/udp_socket_io.dart` 对称。
 */
import { createSocket, type Socket } from 'node:dgram'

/** 一个 UDP 对端地址（STUN 候选、学习到的反射地址、锁定的对端都用这一种形状）。 */
export interface P2pPeer {
  address: string
  port: number
}

/** 收包回调的退订函数。 */
export type Unsubscribe = () => void

export interface UdpSocketPort {
  /** 真正绑上的本地端口（`bind(0)` 时由内核分配）。 */
  readonly localPort: number
  /** 发一个数据报。**不保证送达**，失败只记日志（UDP 本来就是"发了算"）。 */
  send(bytes: Buffer, to: P2pPeer): void
  /** 订阅入站数据报。多个订阅者各自收到一份（STUN / 打洞 / ARQ 各看各的）。 */
  subscribe(handler: (bytes: Buffer, from: P2pPeer) => void): Unsubscribe
  /** 关 socket。幂等。 */
  close(): Promise<void>
}

export interface P2pLogger {
  info(message: string, detail?: unknown): void
  warn(message: string, detail?: unknown): void
}

export interface OpenUdpSocketOptions {
  /** 绑定端口。`0` = 让内核挑（测试与客户端都这么用）。 */
  port?: number
  /** 绑定地址。默认 `::`（双栈：同一张 socket 同时收 IPv4 与 IPv6）。 */
  host?: string
  log?: P2pLogger
}

/**
 * 开一张双栈 UDP socket。
 *
 * **为什么默认绑 `::` 而不是 `0.0.0.0`**：IPv6 那条腿是打洞成功率最高的一条
 * （家宽普遍有 GUA，且 IPv6 只有防火墙没有 NAT），只绑 IPv4 等于主动放弃它。
 * 代价是 IPv4 对端在 `rinfo.address` 里呈现为 `::ffff:a.b.c.d`，上层必须归一化 ——
 * 打洞器与 STUN 客户端都按 `normalizePeerAddress` 处理。
 *
 * **IPv6 不可用时不 fail**：有些环境（老内核、容器关了 v6）绑 `::` 会失败，
 * 那时回落到 `0.0.0.0` 只走 IPv4 —— 打洞仍然可能成功，不该因此整条腿不可用。
 */
export async function openUdpSocket(options: OpenUdpSocketOptions = {}): Promise<UdpSocketPort> {
  const wantHost = options.host ?? '::'
  const handlers = new Set<(bytes: Buffer, from: P2pPeer) => void>()
  let socket: Socket
  try {
    socket = await bindSocket(wantHost, options.port ?? 0)
  } catch (error) {
    if (wantHost.includes(':') && options.host === undefined) {
      options.log?.warn(`IPv6 双栈绑定失败，回落为仅 IPv4：${errorText(error)}`)
      socket = await bindSocket('0.0.0.0', options.port ?? 0)
    } else {
      throw error
    }
  }
  // **双栈 socket 发 IPv4 目标必须用 IPv4-mapped 形式**（`::ffff:a.b.c.d`）。
  // 用纯 `a.b.c.d` 会得到 `EINVAL`：libuv 的 AF_INET6 handle 不收 AF_INET 地址。
  // 症状极具误导性 —— 收包一切正常（内核把对端呈现成 mapped 形式），只有发包静默失败，
  // 看起来就像"对端没回"（2026-12-08 真机联调在打洞上就撞了这个）。
  const sendsMapped = socket.address().family === 'IPv6'
  socket.on('message', (message, info) => {
    const from: P2pPeer = { address: normalizePeerAddress(info.address), port: info.port }
    for (const handler of handlers) handler(message, from)
  })
  socket.on('error', (error) => {
    // 一个已绑定的 UDP socket 出错通常是路由/接口问题，不是"这次发包"的问题：
    // 记下来但不让进程挂掉（挂掉等于把一次网络抖动升级成断连）。
    options.log?.warn(`UDP socket 出错：${errorText(error)}`)
  })
  return {
    localPort: socket.address().port,
    send(bytes, to) {
      socket.send(bytes, to.port, sendHostFor(sendsMapped, to.address), (error) => {
        if (error !== null) options.log?.warn(`UDP 发包失败（${to.address}:${to.port}）：${error.message}`)
      })
    },
    subscribe(handler) {
      handlers.add(handler)
      return () => handlers.delete(handler)
    },
    close: () =>
      new Promise<void>((resolve) => {
        try {
          socket.close(() => resolve())
        } catch {
          // 已经关过：目标达成。
          resolve()
        }
      }),
  }
}

async function bindSocket(host: string, port: number): Promise<Socket> {
  const socket = createSocket({
    type: host.includes(':') ? 'udp6' : 'udp4',
    ...(host.includes(':') ? { ipv6Only: false } : {}),
  })
  await new Promise<void>((resolve, reject) => {
    const onError = (error: Error): void => {
      socket.close()
      reject(error)
    }
    socket.once('error', onError)
    socket.bind(port, host, () => {
      socket.off('error', onError)
      resolve()
    })
  })
  return socket
}

/**
 * IPv4-mapped IPv6（`::ffff:192.168.1.5`）还原成 IPv4。
 *
 * 双栈 socket 下 IPv4 对端全是这个形态。留着 `::ffff:` 前缀的后果很隐蔽：
 * 把地址原样回给对端或写进候选，对端拿到的是**拨不回来**的地址，
 * 症状是"打洞包发出去了、没有任何回应"。
 */
export function normalizePeerAddress(address: string): string {
  const mapped = /^::ffff:(\d+\.\d+\.\d+\.\d+)$/i.exec(address)
  return mapped === null ? address : mapped[1]!
}

/**
 * 发包时该写哪个地址形式。**双栈 socket 上的 IPv4 目标要写成 IPv4-mapped**。
 *
 * 依据：`dgram` 在 `udp6` socket 上把 `192.168.110.30` 直接交给 libuv 会回
 * `EINVAL send EINVAL`（本地最小复现：同一 socket 发 `::ffff:192.168.110.30` 就成功）。
 * 收方向不受影响 —— 内核本来就把 IPv4 对端呈现成 mapped 形式，所以
 * [normalizePeerAddress] 做的是反方向的还原。
 * 因果与本轮其余两处真机缺陷见 `.agents/notes/implemented/2026-12-08-p2p-real-device-findings.md`。
 */
export function sendHostFor(dualStack: boolean, address: string): string {
  if (!dualStack) return address
  return address.includes(':') ? address : `::ffff:${address}`
}

function errorText(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}
