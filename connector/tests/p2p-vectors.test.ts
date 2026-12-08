/**
 * 跨端 P2P 向量（`protocol/p2p-vectors.json`）：**两侧实现各自复现同一批字节**。
 *
 * 参考侧是 `node protocol/verify-p2p-vectors.mjs`（用 `node:crypto` 重算），**42 项断言**。
 * 这里的断言数必须与它相等 —— 数量对不上说明移植时漏了断言
 * （与 `tests/vectors.test.ts` 的 49 那条同一个约定）。
 *
 * 手机侧对应 `app/test/p2p_vectors_test.dart`：同一份 JSON、同一批断言。
 */
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'

import {
  FLAGS,
  decodeHeader,
  decodeInner,
  deriveP2pKeys,
  encodeHeader,
  encodeInner,
  encodePunch,
  openPacket,
  sealPacket,
  verifyPunch,
} from '../src/transport/p2p/codec.js'
import { encodeBindingRequest, parseXorMappedV4 } from '../src/transport/p2p/stun-client.js'

/** 参考侧（`protocol/verify-p2p-vectors.mjs`）的断言数。 */
const REFERENCE_CHECK_COUNT = 42

interface Vectors {
  derivation: { input: { punchKeyHex: string; connId: string }; expected: { kPunch: string; kA2B: string; kB2A: string } }
  header: { fields: { flags: number; connId: string; pktSeq: number }; bytes: string }
  inner: { fields: { streamSeq: number; ackSeq: number; sackMask: number; recvWin: number; fragFlag: number; payloadLen: number }; bytes: string }
  packets: { id: string; flags: number; pktSeq: number; inner: Vectors['inner']['fields']; payloadHex: string; bytes: string }[]
  punch: {
    request: { flags: number; connId: string; pktSeq: number; challengeHex: string; tsMs: number; bytes: string }
    ack: { flags: number; connId: string; pktSeq: number; challengeHex: string; tsMs: number; bytes: string }
  }
  stun: {
    request: { transactionId: string; bytes: string }
    responses: { id: string; bytes: string; expect: { ip: string; port: number } | null }[]
  }
  tamper: { id: string; packetId: string; key: 'kPunch' | 'kA2B' | 'kB2A'; connId: string; trimBytes?: number }[]
}

const vectors = JSON.parse(
  readFileSync(new URL('../../protocol/p2p-vectors.json', import.meta.url), 'utf8'),
) as Vectors

const failures: string[] = []
let checks = 0
function check(ok: boolean, label: string, detail?: string): void {
  checks += 1
  if (!ok) failures.push(detail === undefined ? label : `${label} → ${detail}`)
}

const punchKey = Buffer.from(vectors.derivation.input.punchKeyHex, 'hex')
const connId = vectors.derivation.input.connId

test('P2P 向量：TS 实现必须复现参考侧（node:crypto）的每一个字节', () => {
  // ---- 1. 密钥派生 ----
  const keys = deriveP2pKeys(punchKey, connId)
  for (const [name, want] of Object.entries(vectors.derivation.expected)) {
    const actual = (keys as unknown as Record<string, Buffer>)[name]!.toString('hex')
    check(actual === want, `derivation.${name}`, `向量 ${want}，实际 ${actual}`)
  }
  check(
    keys.kPunch.toString('hex') !== keys.kA2B.toString('hex')
      && keys.kA2B.toString('hex') !== keys.kB2A.toString('hex')
      && keys.kPunch.toString('hex') !== keys.kB2A.toString('hex'),
    '三把密钥必须互不相同',
  )

  // ---- 2. 包头 ----
  const header = encodeHeader({ flags: vectors.header.fields.flags, ver: 1, connId, pktSeq: vectors.header.fields.pktSeq })
  check(header.toString('hex') === vectors.header.bytes, 'header.bytes', `实际 ${header.toString('hex')}`)
  const decoded = decodeHeader(header)
  check(
    decoded !== null && decoded.pktSeq === vectors.header.fields.pktSeq
      && decoded.connId === connId && decoded.flags === vectors.header.fields.flags,
    'header.解码往返',
  )
  const wrongMagic = Buffer.from(header)
  wrongMagic.writeUInt16BE(0x4451, 0)
  check(decodeHeader(wrongMagic) === null, 'header.魔数不对必须丢')

  // ---- 3. 内层帧头 ----
  const inner = encodeInner(vectors.inner.fields)
  check(inner.toString('hex') === vectors.inner.bytes, 'inner.bytes', `实际 ${inner.toString('hex')}`)
  const decodedInner = decodeInner(inner)
  check(
    decodedInner !== null && decodedInner.streamSeq === vectors.inner.fields.streamSeq
      && decodedInner.sackMask === vectors.inner.fields.sackMask
      && decodedInner.fragFlag === vectors.inner.fields.fragFlag,
    'inner.解码往返',
  )

  // ---- 4. 五种包 ----
  for (const packet of vectors.packets) {
    const bytes = sealPacket({
      key: keys.kA2B,
      header: { flags: packet.flags, ver: 1, connId, pktSeq: packet.pktSeq },
      inner: packet.inner,
      payload: Buffer.from(packet.payloadHex, 'hex'),
    })
    check(bytes.toString('hex') === packet.bytes, `${packet.id}.bytes`, `实际 ${bytes.toString('hex')}`)
    let opened
    try {
      opened = openPacket(keys.kA2B, bytes, connId)
      check(true, `${packet.id}.open`)
    } catch (error) {
      check(false, `${packet.id}.open`, String(error))
      continue
    }
    check(opened.payload.toString('hex') === packet.payloadHex, `${packet.id}.payload`)
    check(
      opened.inner.fragFlag === packet.inner.fragFlag && opened.inner.recvWin === packet.inner.recvWin,
      `${packet.id}.inner`,
    )
  }

  // ---- 5. 打洞包 ----
  const punchBytes = encodePunch({
    flags: FLAGS.PUNCH,
    connId,
    pktSeq: vectors.punch.request.pktSeq,
    challenge: Buffer.from(vectors.punch.request.challengeHex, 'hex'),
    tsMs: vectors.punch.request.tsMs,
  }, keys.kPunch)
  check(punchBytes.toString('hex') === vectors.punch.request.bytes, 'punch.request.bytes', `实际 ${punchBytes.toString('hex')}`)
  const verified = verifyPunch(punchBytes, keys.kPunch)
  check(
    verified !== null && verified.challenge.toString('hex') === vectors.punch.request.challengeHex && verified.flags === FLAGS.PUNCH,
    'punch.verify',
  )
  const ackBytes = encodePunch({
    flags: FLAGS.PUNCH_ACK,
    connId,
    pktSeq: vectors.punch.ack.pktSeq,
    challenge: Buffer.from(vectors.punch.ack.challengeHex, 'hex'),
    tsMs: vectors.punch.ack.tsMs,
  }, keys.kPunch)
  check(ackBytes.toString('hex') === vectors.punch.ack.bytes, 'punch.ack.bytes', `实际 ${ackBytes.toString('hex')}`)
  check(verifyPunch(ackBytes, keys.kPunch)?.flags === FLAGS.PUNCH_ACK, 'punch.ack.verify')
  check(verifyPunch(ackBytes, keys.kB2A) === null, 'punch.别的密钥必须验不过')

  // ---- 6. STUN ----
  const request = encodeBindingRequest(Buffer.from(vectors.stun.request.transactionId, 'hex'))
  check(request.toString('hex') === vectors.stun.request.bytes, 'stun.request.bytes', `实际 ${request.toString('hex')}`)
  for (const response of vectors.stun.responses) {
    const parsed = parseXorMappedV4(Buffer.from(response.bytes, 'hex'))
    const ok = response.expect === null
      ? parsed === null
      : parsed !== null && parsed.ip === response.expect.ip && parsed.port === response.expect.port
    check(ok, `stun.${response.id}`, `期望 ${JSON.stringify(response.expect)}，解出 ${JSON.stringify(parsed)}`)
  }

  // ---- 7. 篡改 ----
  for (const tamperCase of vectors.tamper) {
    const packet = vectors.packets.find((entry) => entry.id === tamperCase.packetId)
    if (packet === undefined) {
      check(false, tamperCase.id, `向量里没有 ${tamperCase.packetId}`)
      continue
    }
    let bytes = Buffer.from(packet.bytes, 'hex')
    if (tamperCase.trimBytes !== undefined) bytes = bytes.subarray(0, bytes.length - tamperCase.trimBytes)
    let threw = false
    try {
      openPacket(keys[tamperCase.key], bytes, tamperCase.connId)
    } catch {
      threw = true
    }
    check(threw, tamperCase.id)
  }

  assert.deepEqual(failures, [], failures.join('\n'))
  assert.equal(
    checks,
    REFERENCE_CHECK_COUNT,
    `断言数必须与 protocol/verify-p2p-vectors.mjs 的 ${REFERENCE_CHECK_COUNT} 一致（实际 ${checks}）`,
  )
})
