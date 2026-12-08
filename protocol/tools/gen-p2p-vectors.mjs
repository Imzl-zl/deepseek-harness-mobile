/**
 * 生成 P2P UDP 内核的跨端向量（机生成，勿手改）。
 *
 * 跑法：node protocol/tools/gen-p2p-vectors.mjs
 * 产物：protocol/p2p-vectors.json
 * 校验：node protocol/verify-p2p-vectors.mjs（重算并比对，手改会红）
 *
 * 为什么用 node:crypto 生成：HKDF / AES-GCM / HMAC 必须是"独立于我们两侧实现"的
 * 第三方结果，否则向量只是把我们自己的假设抄了两遍。
 * 两侧实现（connector 的 TS、app 的 Dart）都必须复现这里每一个十六进制串。
 */
import { writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

import {
  FLAGS, FRAG, PUNCH_BODY_BYTES, deriveP2pKeys, encodeBindingRequest, encodeHeader, encodeInner,
  encodePunch, sealPacket,
} from './p2p-core.mjs'

const HERE = dirname(fileURLToPath(import.meta.url))
const OUT = join(HERE, '..', 'p2p-vectors.json')

// ---- 固定输入（全部写死，便于两端复现；不用随机数）----
const punchKeyHex = Array.from({ length: 32 }, (_, index) => (0x40 + index) & 0xff)
  .map((byte) => byte.toString(16).padStart(2, '0'))
  .join('')
const connId = '1a2b3c4d'
const challengeHex = 'a1b2c3d4e5f60718'
const tsMs = 1765123456789

const keys = deriveP2pKeys({ punchKeyHex, connId })

// ---- 内层帧头：一条带 SACK 与尾片的样本 ----
const innerFields = { streamSeq: 7, ackSeq: 3, sackMask: 0b0101, recvWin: 250, fragFlag: FRAG.LAST, payloadLen: 12 }

// ---- 包：同一把 a2b 密钥，不同 flags ----
const dataPayload = Buffer.from('{"t":"pong","id":"f1"}\n', 'utf8')
const bigPayload = Buffer.alloc(1140, 0x7a) // 'z' × 1140：单片上限

const packets = [
  {
    id: 'data.single',
    note: '最小的一个业务片（单片、带载荷）',
    flags: FLAGS.DATA,
    pktSeq: 0,
    inner: { streamSeq: 0, ackSeq: 0, sackMask: 0, recvWin: 256, fragFlag: FRAG.SINGLE, payloadLen: dataPayload.length },
    payloadHex: dataPayload.toString('hex'),
  },
  {
    id: 'data.first-fragment',
    note: '大行切片的**首片**：载荷正好 1140 字节（单片上限）',
    flags: FLAGS.DATA,
    pktSeq: 1,
    inner: { streamSeq: 1, ackSeq: 0, sackMask: 0, recvWin: 256, fragFlag: FRAG.FIRST, payloadLen: 1140 },
    payloadHex: bigPayload.toString('hex'),
  },
  {
    id: 'ack',
    note: '只带控制信息（无载荷）：累计确认 + SACK 位图',
    flags: FLAGS.ACK,
    pktSeq: 2,
    // 无载荷 ⇒ `payloadLen` 必须 0（两者不符的包在对端会被丢掉，见 core 的校验）。
    inner: { ...innerFields, payloadLen: 0 },
    payloadHex: '',
  },
  {
    id: 'ping',
    note: '保活包（20s 一次）',
    flags: FLAGS.PING,
    pktSeq: 3,
    inner: { streamSeq: 2, ackSeq: 5, sackMask: 1, recvWin: 255, fragFlag: FRAG.SINGLE, payloadLen: 0 },
    payloadHex: '',
  },
  {
    id: 'fin',
    note: '关闭包',
    flags: FLAGS.FIN,
    pktSeq: 4,
    inner: { streamSeq: 2, ackSeq: 5, sackMask: 1, recvWin: 255, fragFlag: FRAG.SINGLE, payloadLen: 0 },
    payloadHex: '',
  },
].map((entry) => ({
  ...entry,
  payloadHex: entry.payloadHex,
  bytes: sealPacket({
    keyHex: keys.kA2B,
    flags: entry.flags,
    connId,
    pktSeq: entry.pktSeq,
    inner: entry.inner,
    payload: Buffer.from(entry.payloadHex, 'hex'),
  }).toString('hex'),
}))

// ---- 打洞包 ----
const punch = {
  flags: FLAGS.PUNCH,
  connId,
  pktSeq: 0,
  challengeHex,
  tsMs,
}
const punchBytes = encodePunch({ ...punch, kPunchHex: keys.kPunch }).toString('hex')
const punchAckBytes = encodePunch({
  flags: FLAGS.PUNCH_ACK,
  connId,
  pktSeq: 1,
  challengeHex,
  tsMs: tsMs + 12,
  kPunchHex: keys.kPunch,
}).toString('hex')

// ---- STUN：请求 + 真实世界形状的应答（RFC 5769 §2.2 的样例，带 SOFTWARE 在前）----
const stunRequestTxId = 'b7e7a701bc34d686fa87dfae'
const stun = {
  request: {
    transactionId: stunRequestTxId,
    bytes: encodeBindingRequest(stunRequestTxId).toString('hex'),
  },
  responses: [
    {
      id: 'parse.xor-after-software',
      note: 'RFC 5769 §2.2：`SOFTWARE` 在前，`XOR-MAPPED-ADDRESS` 在后 —— 不许假设固定偏移',
      bytes: '0101003c2112a442b7e7a701bc34d686fa87dfae'
        + '8022000b7465737420766563746f7220'
        + '002000080001a147e112a643'
        + '000800142b91f599fd9e90c38c7489f9'
        + '2af9ba53f06be7d7'
        + '80280004c07d4c96',
      expect: { ip: '192.0.2.1', port: 32853 },
    },
    {
      id: 'parse.xor-first',
      note: '只有一个 XOR-MAPPED-ADDRESS（最简应答）',
      bytes: '0101000c2112a442b7e7a701bc34d686fa87dfae'
        + '002000080001a147e112a643',
      expect: { ip: '192.0.2.1', port: 32853 },
    },
    {
      id: 'parse.only-mapped',
      note: '只有 `MAPPED-ADDRESS (0x0001)`：我们不认这个属性，结果是"没拿到映射"',
      bytes: '0101000c2112a442b7e7a701bc34d686fa87dfae'
        + '0001000800018055c0000201',
      expect: null,
    },
    {
      id: 'parse.truncated',
      note: '声明长度超过实到字节：截断包一律当作没应答',
      bytes: '0101003c2112a442b7e7a701bc34d686fa87dfae002000080001a147',
      expect: null,
    },
  ],
}

const vectors = {
  _generated: 'node protocol/tools/gen-p2p-vectors.mjs',
  spec: 'p2p-direct.md §2–§3',
  note: '两侧实现必须复现每一个 hex；断言数须与 verify-p2p-vectors.mjs 的计数一致',
  derivation: { input: { punchKeyHex, connId }, expected: keys },
  header: {
    fields: { flags: FLAGS.DATA, connId, pktSeq: 9 },
    bytes: encodeHeader({ flags: FLAGS.DATA, connId, pktSeq: 9 }).toString('hex'),
  },
  inner: { fields: innerFields, bytes: encodeInner(innerFields).toString('hex') },
  packets,
  punch: {
    request: { ...punch, bytes: punchBytes },
    ack: { flags: FLAGS.PUNCH_ACK, connId, pktSeq: 1, challengeHex, tsMs: tsMs + 12, bytes: punchAckBytes },
    bodyBytes: PUNCH_BODY_BYTES,
  },
  stun,
  tamper: [
    { id: 'tamper.wrong-key', note: '换一把密钥必须解不开（AEAD 认证）', packetId: 'data.single', key: 'kB2A', connId },
    { id: 'tamper.wrong-connid', note: 'connId 不对必须解不开（AAD 绑定会话）', packetId: 'data.single', key: 'kA2B', connId: 'ffffffff' },
    { id: 'tamper.truncated', note: '截断到 tag 之前必须解不开', packetId: 'data.single', key: 'kA2B', connId, trimBytes: 8 },
  ],
}

writeFileSync(OUT, `${JSON.stringify(vectors, null, 2)}\n`)
console.log(`已写出 ${OUT}`)
