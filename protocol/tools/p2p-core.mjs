/**
 * P2P UDP 内核的**参考实现**（只用于生成与校验跨端向量）。
 *
 * 跑法：被 `tools/gen-p2p-vectors.mjs` 与 `../verify-p2p-vectors.mjs` 引用。
 * 规范：`docs/subsystems/p2p-direct.md` §2–§3。
 *
 * 这里只许用 `node:crypto` 与纯字节运算 —— 它是"独立于我们两侧实现"的第三方结果，
 * 否则向量只是把我们自己的假设抄了两遍。两侧实现（connector 的 TS、app 的 Dart）
 * 都必须能复现本文件算出的字节。
 */
import { createCipheriv, createDecipheriv, createHmac, hkdfSync, randomBytes } from 'node:crypto'

export const P2P_MAGIC = 0x4450
export const P2P_VERSION = 1
export const HEADER_BYTES = 12
export const INNER_BYTES = 17
export const TAG_BYTES = 16
export const MAX_PACKET_BYTES = 1200
export const FRAGMENT_PAYLOAD = 1140
export const RECV_WINDOW = 256
export const PUNCH_BODY_BYTES = 16
export const MAX_CHALLENGE_BYTES = 8

export const FLAGS = {
  PUNCH: 0x01,
  PUNCH_ACK: 0x02,
  DATA: 0x10,
  ACK: 0x11,
  PING: 0x12,
  PONG: 0x13,
  FIN: 0x14,
}

/** `fragFlag`：单片 / 首片 / 中间片 / 尾片。 */
export const FRAG = { SINGLE: 0, FIRST: 1, MIDDLE: 2, LAST: 3 }

const INFO = {
  kPunch: 'dsh-mobile/p2p/v1/punch',
  kA2B: 'dsh-mobile/p2p/v1/a2b',
  kB2A: 'dsh-mobile/p2p/v1/b2a',
}

/** 4 字节 `connId`（十六进制 8 字符）→ Buffer。 */
function connIdBytes(connId) {
  const hex = typeof connId === 'number' ? connId.toString(16).padStart(8, '0') : String(connId)
  if (!/^[0-9a-fA-F]{8}$/.test(hex)) throw new Error(`connId 必须是 4 字节 hex（收到 ${connId}）`)
  return Buffer.from(hex, 'hex')
}

/** HKDF-SHA256，`salt = connId`：三个密钥互不相同，且都绑这次会话。 */
export function deriveP2pKeys(input) {
  const ikm = Buffer.from(input.punchKeyHex, 'hex')
  if (ikm.length !== 32) throw new Error(`punchKey 必须是 32 字节（收到 ${ikm.length}）`)
  const salt = connIdBytes(input.connId)
  const out = {}
  for (const [name, info] of Object.entries(INFO)) {
    out[name] = Buffer.from(hkdfSync('sha256', ikm, salt, Buffer.from(info, 'utf8'), 32)).toString('hex')
  }
  return out
}

/** 12 字节明文头：`magic | flags | ver | connId | pktSeq`（全大端）。 */
export function encodeHeader(fields) {
  const header = Buffer.alloc(HEADER_BYTES)
  header.writeUInt16BE(P2P_MAGIC, 0)
  header.writeUInt8(fields.flags, 2)
  header.writeUInt8(fields.ver ?? P2P_VERSION, 3)
  connIdBytes(fields.connId).copy(header, 4)
  header.writeUInt32BE(fields.pktSeq, 8)
  return header
}

export function decodeHeader(bytes) {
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

/** nonce = `connId(4) ‖ pktSeq(4) ‖ 0(4)`（规范 §3）。 */
export function nonceOf(connId, pktSeq) {
  const nonce = Buffer.alloc(12)
  connIdBytes(connId).copy(nonce, 0)
  nonce.writeUInt32BE(pktSeq, 4)
  return nonce
}

/** 17 字节内层帧头（加密保护）。 */
export function encodeInner(fields) {
  const inner = Buffer.alloc(INNER_BYTES)
  inner.writeUInt32BE(fields.streamSeq, 0)
  inner.writeUInt32BE(fields.ackSeq, 4)
  inner.writeUInt32BE(fields.sackMask, 8)
  inner.writeUInt16BE(fields.recvWin, 12)
  inner.writeUInt8(fields.fragFlag, 14)
  inner.writeUInt16BE(fields.payloadLen, 15)
  return inner
}

export function decodeInner(bytes) {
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

/**
 * 封一个数据/控制包：`头(12) ‖ AEAD(内层+载荷) ‖ tag(16)`，AAD 是整个 12 字节头。
 *
 * 包长上限在这里**硬拦**：超了就抛，而不是悄悄截断（截断的包在对端解不开，
 * 症状会伪装成"网络丢包"）。
 */
export function sealPacket(input) {
  const header = encodeHeader(input)
  const inner = encodeInner(input.inner)
  const plaintext = Buffer.concat([inner, input.payload ?? Buffer.alloc(0)])
  const cipher = createCipheriv('aes-256-gcm', Buffer.from(input.keyHex, 'hex'), nonceOf(input.connId, input.pktSeq))
  cipher.setAAD(header)
  const body = Buffer.concat([cipher.update(plaintext), cipher.final()])
  const packet = Buffer.concat([header, body, cipher.getAuthTag()])
  if (packet.length > MAX_PACKET_BYTES) {
    throw new Error(`包超过 ${MAX_PACKET_BYTES} 字节（${packet.length}）：分片上限是 ${FRAGMENT_PAYLOAD}`)
  }
  return packet
}

export function openPacket(input) {
  const header = decodeHeader(input.bytes)
  if (header === null) throw new Error('包头的魔数或版本不对')
  if (header.connId !== connIdBytes(input.connId).toString('hex')) throw new Error('connId 不是这次会话的')
  const body = input.bytes.subarray(HEADER_BYTES, input.bytes.length - TAG_BYTES)
  const tag = input.bytes.subarray(input.bytes.length - TAG_BYTES)
  const decipher = createDecipheriv('aes-256-gcm', Buffer.from(input.keyHex, 'hex'), nonceOf(header.connId, header.pktSeq))
  decipher.setAAD(encodeHeader(header))
  decipher.setAuthTag(tag)
  const plaintext = Buffer.concat([decipher.update(body), decipher.final()])
  const inner = decodeInner(plaintext)
  if (inner === null) throw new Error('内层帧头长度不对')
  const payload = plaintext.subarray(INNER_BYTES)
  if (payload.length !== inner.payloadLen) throw new Error('payloadLen 与实际载荷长度不符')
  return { header, inner, payload }
}

/** 打洞包：12 字节头 + `challenge(8) ‖ ts(8)` + HMAC(32) = 60 字节。 */
export function encodePunch(input) {
  const header = encodeHeader(input)
  const body = Buffer.alloc(PUNCH_BODY_BYTES)
  Buffer.from(input.challengeHex, 'hex').copy(body, 0, 0, MAX_CHALLENGE_BYTES)
  body.writeBigUInt64BE(BigInt(input.tsMs), 8)
  const hmac = createHmac('sha256', Buffer.from(input.kPunchHex, 'hex')).update(Buffer.concat([header, body])).digest()
  return Buffer.concat([header, body, hmac])
}

/** 校验打洞包；HMAC 不对就返回 `null`（调用方静默丢弃）。 */
export function verifyPunch(input) {
  if (input.bytes.length !== HEADER_BYTES + PUNCH_BODY_BYTES + 32) return null
  const header = decodeHeader(input.bytes)
  if (header === null) return null
  const headerBytes = input.bytes.subarray(0, HEADER_BYTES)
  const body = input.bytes.subarray(HEADER_BYTES, HEADER_BYTES + PUNCH_BODY_BYTES)
  const expected = createHmac('sha256', Buffer.from(input.kPunchHex, 'hex')).update(Buffer.concat([headerBytes, body])).digest()
  const actual = input.bytes.subarray(HEADER_BYTES + PUNCH_BODY_BYTES)
  if (!expected.equals(actual)) return null
  return {
    flags: header.flags,
    connId: header.connId,
    pktSeq: header.pktSeq,
    challengeHex: body.subarray(0, MAX_CHALLENGE_BYTES).toString('hex'),
    tsMs: Number(body.readBigUInt64BE(8)),
  }
}

/** 20 字节 Binding Request（规范 §2）。 */
export function encodeBindingRequest(transactionIdHex) {
  const txid = Buffer.from(transactionIdHex, 'hex')
  if (txid.length !== 12) throw new Error(`事务 id 必须是 12 字节（收到 ${txid.length}）`)
  const request = Buffer.alloc(20)
  request.writeUInt16BE(0x0001, 0)
  request.writeUInt16BE(0, 2)
  request.writeUInt32BE(0x2112a442, 4)
  txid.copy(request, 8)
  return request
}

/**
 * 从应答里解出 IPv4 的 `XOR-MAPPED-ADDRESS`。
 *
 * **不假设固定偏移**：属性区要逐个走（公共 STUN 会在前面塞 SOFTWARE 等）。
 * 只认 `family = 0x01`：srflx 候选统一走 IPv4，IPv6 直接用本地 GUA。
 */
export function parseXorMappedV4(response) {
  if (response.length < 20) return null
  if (response.readUInt16BE(0) !== 0x0101) return null
  if (response.readUInt32BE(4) !== 0x2112a442) return null
  const end = 20 + response.readUInt16BE(2)
  if (end > response.length) return null
  for (let offset = 20; offset + 4 <= end; ) {
    const type = response.readUInt16BE(offset)
    const length = response.readUInt16BE(offset + 2)
    const valueAt = offset + 4
    if (valueAt + length > end) return null
    if (type === 0x0020) {
      if (length !== 8) return null
      const family = response.readUInt8(valueAt + 1)
      if (family !== 0x01) return null
      const port = response.readUInt16BE(valueAt + 2) ^ 0x2112
      const address = [...response.subarray(valueAt + 4, valueAt + 8)]
        .map((byte, index) => byte ^ [0x21, 0x12, 0xa4, 0x42][index])
        .join('.')
      return { ip: address, port }
    }
    // 属性区按 4 字节对齐（RFC 5389 §15）。
    offset = valueAt + Math.ceil(length / 4) * 4
  }
  return null
}

/** 测试/向量用：一条 8 字节 challenge。 */
export function randomChallenge() {
  return randomBytes(MAX_CHALLENGE_BYTES).toString('hex')
}
