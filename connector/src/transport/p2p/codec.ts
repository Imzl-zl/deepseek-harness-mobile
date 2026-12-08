/**
 * P2P 的字节层：包头、内层帧头、密钥派生、AEAD 封/解、打洞包。
 *
 * 规范在 `docs/subsystems/p2p-direct.md` §3；**每一个字节都由
 * `protocol/p2p-vectors.json` 钉住**（`connector/tests/p2p-vectors.test.ts` 复现同一批）。
 * 手机侧有一份等价实现（`app/lib/core/p2p/p2p_packet.dart` + `p2p_crypto.dart`），
 * 两侧算出的十六进制必须逐字节相同 —— 不一致时不要"以能跑通为准"，先对齐向量。
 *
 * 这里只用 `node:crypto`，不碰 socket：封/解包与派生都是纯函数，所以跨端向量测试
 * 不需要网络。
 */
import { createCipheriv, createDecipheriv, createHmac, hkdfSync, randomBytes, timingSafeEqual } from 'node:crypto'

export const P2P_MAGIC = 0x4450
export const P2P_VERSION = 1
export const HEADER_BYTES = 12
export const INNER_BYTES = 17
export const TAG_BYTES = 16
export const MAX_PACKET_BYTES = 1200
export const FRAGMENT_PAYLOAD = 1140
export const RECV_WINDOW = 256
export const CHALLENGE_BYTES = 8

/** 报文类型（规范 §3.1）。 */
export const FLAGS = {
  PUNCH: 0x01,
  PUNCH_ACK: 0x02,
  DATA: 0x10,
  ACK: 0x11,
  PING: 0x12,
  PONG: 0x13,
  FIN: 0x14,
} as const

/** 分片位置（规范 §3.2）。 */
export const FRAG = { SINGLE: 0, FIRST: 1, MIDDLE: 2, LAST: 3 } as const

export interface P2pHeader {
  flags: number
  ver: number
  /** 4 字节会话标识（大写不改写：一律小写十六进制，报文里就是这 4 个字节）。 */
  connId: string
  pktSeq: number
}

export interface P2pInner {
  streamSeq: number
  ackSeq: number
  sackMask: number
  recvWin: number
  fragFlag: number
  payloadLen: number
}

export interface P2pKeys {
  kPunch: Buffer
  /** 发起方（手机）→ 应答方（电脑）。 */
  kA2B: Buffer
  /** 应答方（电脑）→ 发起方（手机）。 */
  kB2A: Buffer
}

/** `connId` 只认 4 字节：一个 32 位整数，报文字段就 4 个字节。 */
export function connIdBytes(connId: string | number): Buffer {
  const hex = typeof connId === 'number' ? connId.toString(16).padStart(8, '0') : connId
  if (!/^[0-9a-fA-F]{8}$/.test(hex)) throw new Error(`connId 必须是 4 字节十六进制（收到 ${String(connId)}）`)
  return Buffer.from(hex, 'hex')
}

const INFO = {
  kPunch: 'dsh-mobile/p2p/v1/punch',
  kA2B: 'dsh-mobile/p2p/v1/a2b',
  kB2A: 'dsh-mobile/p2p/v1/b2a',
} as const

/**
 * `punchKey`（32 字节）→ 三把密钥，`salt = connId`。
 *
 * 三把密钥与业务层 E2EE 密钥**完全隔离**（不同 ikm、不同 salt、不同 info），
 * 所以 P2P 通道被破了也拿不到业务密钥，反之亦然。
 */
export function deriveP2pKeys(punchKey: Buffer, connId: string | number): P2pKeys {
  if (punchKey.length !== 32) throw new Error(`punchKey 必须是 32 字节（收到 ${punchKey.length}）`)
  const salt = connIdBytes(connId)
  const derive = (info: string): Buffer =>
    Buffer.from(hkdfSync('sha256', punchKey, salt, Buffer.from(info, 'utf8'), 32))
  return { kPunch: derive(INFO.kPunch), kA2B: derive(INFO.kA2B), kB2A: derive(INFO.kB2A) }
}

export function encodeHeader(fields: P2pHeader): Buffer {
  const header = Buffer.alloc(HEADER_BYTES)
  header.writeUInt16BE(P2P_MAGIC, 0)
  header.writeUInt8(fields.flags, 2)
  header.writeUInt8(fields.ver, 3)
  connIdBytes(fields.connId).copy(header, 4)
  header.writeUInt32BE(fields.pktSeq, 8)
  return header
}

/** 认不出就返回 `null`（魔数/版本不对的包**静默丢弃**，UDP 上没有"拒绝"）。 */
export function decodeHeader(bytes: Buffer): P2pHeader | null {
  if (bytes.length < HEADER_BYTES) return null
  if (bytes.readUInt16BE(0) !== P2P_MAGIC) return null
  const ver = bytes.readUInt8(3)
  if (ver !== P2P_VERSION) return null
  return {
    flags: bytes.readUInt8(2),
    ver,
    connId: bytes.subarray(4, 8).toString('hex'),
    pktSeq: bytes.readUInt32BE(8),
  }
}

export function encodeInner(fields: P2pInner): Buffer {
  const inner = Buffer.alloc(INNER_BYTES)
  inner.writeUInt32BE(fields.streamSeq, 0)
  inner.writeUInt32BE(fields.ackSeq, 4)
  inner.writeUInt32BE(fields.sackMask, 8)
  inner.writeUInt16BE(fields.recvWin, 12)
  inner.writeUInt8(fields.fragFlag, 14)
  inner.writeUInt16BE(fields.payloadLen, 15)
  return inner
}

export function decodeInner(bytes: Buffer): P2pInner | null {
  if (bytes.length < INNER_BYTES) return null
  return {
    streamSeq: bytes.readUInt32BE(0),
    ackSeq: bytes.readUInt32BE(4),
    sackMask: bytes.readUInt32BE(8),
    recvWin: bytes.readUInt16BE(12),
    fragFlag: bytes.readUInt8(14),
    payloadLen: bytes.readUInt16BE(15),
  }
}

/** nonce = `connId(4) ‖ pktSeq(4) ‖ 0(4)`（规范 §3）。 */
export function nonceOf(connId: string | number, pktSeq: number): Buffer {
  const nonce = Buffer.alloc(12)
  connIdBytes(connId).copy(nonce, 0)
  nonce.writeUInt32BE(pktSeq, 4)
  return nonce
}

export interface SealInput {
  key: Buffer
  header: P2pHeader
  inner: P2pInner
  payload?: Buffer
}

/** 封一个数据/控制包：`头(12) ‖ AEAD(内层+载荷) ‖ tag(16)`，AAD 是整个头。 */
export function sealPacket(input: SealInput): Buffer {
  const header = encodeHeader(input.header)
  const plaintext = Buffer.concat([encodeInner(input.inner), input.payload ?? Buffer.alloc(0)])
  const cipher = createCipheriv('aes-256-gcm', input.key, nonceOf(input.header.connId, input.header.pktSeq))
  cipher.setAAD(header)
  const body = Buffer.concat([cipher.update(plaintext), cipher.final()])
  const packet = Buffer.concat([header, body, cipher.getAuthTag()])
  if (packet.length > MAX_PACKET_BYTES) {
    throw new Error(`包超过 ${MAX_PACKET_BYTES} 字节（${packet.length}）：分片上限是 ${FRAGMENT_PAYLOAD}`)
  }
  return packet
}

export interface OpenedPacket {
  header: P2pHeader
  inner: P2pInner
  payload: Buffer
}

/**
 * 解一个包。**任何不合法都抛**（调用方接着静默丢弃 —— 公网 UDP 上会有人乱打）。
 *
 * `connId` 由调用方给出并与包头比对：这是 AAD 之外的第二道口令，
 * 挡住"另一个会话的包被串到这里"。
 */
export function openPacket(key: Buffer, bytes: Buffer, connId: string | number): OpenedPacket {
  const header = decodeHeader(bytes)
  if (header === null) throw new Error('包头魔数或版本不对')
  if (header.connId !== connIdBytes(connId).toString('hex')) throw new Error('connId 不是这次会话的')
  if (bytes.length < HEADER_BYTES + INNER_BYTES + TAG_BYTES) throw new Error('包太短')
  const body = bytes.subarray(HEADER_BYTES, bytes.length - TAG_BYTES)
  const tag = bytes.subarray(bytes.length - TAG_BYTES)
  const decipher = createDecipheriv('aes-256-gcm', key, nonceOf(header.connId, header.pktSeq))
  decipher.setAAD(encodeHeader(header))
  decipher.setAuthTag(tag)
  const plaintext = Buffer.concat([decipher.update(body), decipher.final()])
  const inner = decodeInner(plaintext)
  if (inner === null) throw new Error('内层帧头长度不对')
  const payload = plaintext.subarray(INNER_BYTES)
  if (payload.length !== inner.payloadLen) throw new Error(`payloadLen(${inner.payloadLen}) 与实到载荷(${payload.length}) 不符`)
  return { header, inner, payload }
}

export interface PunchFields {
  flags: number
  connId: string
  pktSeq: number
  challenge: Buffer
  tsMs: number
}

export interface VerifiedPunch extends PunchFields {
  fromHeader: P2pHeader
}

/** 打洞包：`头(12) ‖ challenge(8) ‖ ts(8) ‖ hmac(32)` = 60 字节（规范 §3.1）。 */
export function encodePunch(fields: PunchFields, kPunch: Buffer): Buffer {
  if (fields.challenge.length !== CHALLENGE_BYTES) throw new Error('challenge 必须是 8 字节')
  const header = encodeHeader({ flags: fields.flags, ver: P2P_VERSION, connId: fields.connId, pktSeq: fields.pktSeq })
  const body = Buffer.alloc(CHALLENGE_BYTES + 8)
  fields.challenge.copy(body, 0)
  body.writeBigUInt64BE(BigInt(Math.trunc(fields.tsMs)), CHALLENGE_BYTES)
  const hmac = createHmac('sha256', kPunch).update(Buffer.concat([header, body])).digest()
  return Buffer.concat([header, body, hmac])
}

/** 验打洞包。**HMAC 不对就 `null`** —— 不对任何没认证过的包做回声。 */
export function verifyPunch(bytes: Buffer, kPunch: Buffer): VerifiedPunch | null {
  if (bytes.length !== HEADER_BYTES + CHALLENGE_BYTES + 8 + 32) return null
  const header = decodeHeader(bytes)
  if (header === null) return null
  if (header.flags !== FLAGS.PUNCH && header.flags !== FLAGS.PUNCH_ACK) return null
  const body = bytes.subarray(HEADER_BYTES, HEADER_BYTES + CHALLENGE_BYTES + 8)
  const expected = createHmac('sha256', kPunch)
    .update(Buffer.concat([bytes.subarray(0, HEADER_BYTES), body]))
    .digest()
  const actual = bytes.subarray(HEADER_BYTES + CHALLENGE_BYTES + 8)
  if (actual.length !== expected.length || !timingSafeEqual(expected, actual)) return null
  return {
    flags: header.flags,
    connId: header.connId,
    pktSeq: header.pktSeq,
    challenge: body.subarray(0, CHALLENGE_BYTES),
    tsMs: Number(body.readBigUInt64BE(CHALLENGE_BYTES)),
    fromHeader: header,
  }
}

export function randomChallenge(): Buffer {
  return randomBytes(CHALLENGE_BYTES)
}

/** 4 字节随机 `connId`（手机侧发起 negotiate 时生成，这里给自测与文档用）。 */
export function randomConnId(): string {
  return randomBytes(4).toString('hex')
}
