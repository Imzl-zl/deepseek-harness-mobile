/**
 * 跨端 P2P 向量校验（手改向量会红）。
 *
 * 跑法：node protocol/verify-p2p-vectors.mjs
 *
 * 它从固定输入**用 node:crypto 重算**每个字节并比对：密钥派生、包头、内层帧头、
 * 五种包、打洞包与 HMAC、STUN 请求与应答解析；最后跑三条篡改用例（换密钥、换
 * connId、截断都必须解不开）。
 *
 * 两侧实现（connector 的 TS、app 的 Dart）各自跑同一批向量，断言数必须与本脚本
 * 打印的计数一致 —— 数量对不上说明移植时漏了断言。
 */
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

import {
  decodeHeader, decodeInner, deriveP2pKeys, encodeBindingRequest, encodeHeader, encodeInner,
  encodePunch, parseXorMappedV4, sealPacket, openPacket, verifyPunch,
} from './tools/p2p-core.mjs'

const HERE = dirname(fileURLToPath(import.meta.url))
const vectors = JSON.parse(readFileSync(join(HERE, 'p2p-vectors.json'), 'utf8'))

const failures = []
let checks = 0
function check(ok, label, detail) {
  checks += 1
  if (!ok) failures.push(detail === undefined ? label : `${label} → ${detail}`)
}

// ---- 1. 密钥派生 ----
const keys = deriveP2pKeys(vectors.derivation.input)
for (const [name, want] of Object.entries(vectors.derivation.expected)) {
  check(keys[name] === want, `derivation.${name}`, `向量 ${want}，重算 ${keys[name]}`)
}
check(
  keys.kPunch !== keys.kA2B && keys.kA2B !== keys.kB2A && keys.kPunch !== keys.kB2A,
  '三把密钥必须互不相同（同一把 punchKey 派生，靠 info 分开）',
)

// ---- 2. 包头 ----
const header = encodeHeader(vectors.header.fields)
check(header.toString('hex') === vectors.header.bytes, 'header.bytes', `向量 ${vectors.header.bytes}，重算 ${header.toString('hex')}`)
const decodedHeader = decodeHeader(header)
check(
  decodedHeader !== null && decodedHeader.pktSeq === vectors.header.fields.pktSeq
    && decodedHeader.connId === vectors.header.fields.connId
    && decodedHeader.flags === vectors.header.fields.flags,
  'header.解码往返',
)
const wrongMagic = Buffer.from(header)
wrongMagic.writeUInt16BE(0x4451, 0)
check(decodeHeader(wrongMagic) === null, 'header.魔数不对必须丢')

// ---- 3. 内层帧头 ----
const inner = encodeInner(vectors.inner.fields)
check(inner.toString('hex') === vectors.inner.bytes, 'inner.bytes', `向量 ${vectors.inner.bytes}，重算 ${inner.toString('hex')}`)
const decodedInner = decodeInner(inner)
check(
  decodedInner !== null
    && decodedInner.streamSeq === vectors.inner.fields.streamSeq
    && decodedInner.sackMask === vectors.inner.fields.sackMask
    && decodedInner.fragFlag === vectors.inner.fields.fragFlag,
  'inner.解码往返',
)

// ---- 4. 五种包：封出来的字节 + 解得开 + 载荷与内层一致 ----
for (const packet of vectors.packets) {
  const bytes = sealPacket({
    keyHex: keys.kA2B,
    flags: packet.flags,
    connId: vectors.derivation.input.connId,
    pktSeq: packet.pktSeq,
    inner: packet.inner,
    payload: Buffer.from(packet.payloadHex, 'hex'),
  })
  check(bytes.toString('hex') === packet.bytes, `${packet.id}.bytes`, `向量 ${packet.bytes}，重算 ${bytes.toString('hex')}`)
  let opened
  try {
    opened = openPacket({ keyHex: keys.kA2B, bytes, connId: vectors.derivation.input.connId })
    check(true, `${packet.id}.open`)
  } catch (error) {
    check(false, `${packet.id}.open`, String(error))
    continue
  }
  check(
    opened.payload.toString('hex') === packet.payloadHex,
    `${packet.id}.payload`,
    `向量 ${packet.payloadHex}，解出 ${opened.payload.toString('hex')}`,
  )
  check(
    opened.inner.fragFlag === packet.inner.fragFlag && opened.inner.recvWin === packet.inner.recvWin,
    `${packet.id}.inner`,
  )
}

// ---- 5. 打洞包（明文 + HMAC）----
const punchBytes = encodePunch({ ...vectors.punch.request, kPunchHex: keys.kPunch })
check(punchBytes.toString('hex') === vectors.punch.request.bytes, 'punch.request.bytes', `重算 ${punchBytes.toString('hex')}`)
const verified = verifyPunch({ bytes: punchBytes, kPunchHex: keys.kPunch })
check(
  verified !== null && verified.challengeHex === vectors.punch.request.challengeHex && verified.flags === 0x01,
  'punch.verify',
)
const ackBytes = encodePunch({ ...vectors.punch.ack, kPunchHex: keys.kPunch })
check(ackBytes.toString('hex') === vectors.punch.ack.bytes, 'punch.ack.bytes', `重算 ${ackBytes.toString('hex')}`)
check(verifyPunch({ bytes: ackBytes, kPunchHex: keys.kPunch })?.flags === 0x02, 'punch.ack.verify')
check(verifyPunch({ bytes: ackBytes, kPunchHex: keys.kB2A }) === null, 'punch.别的密钥必须验不过')

// ---- 6. STUN ----
const stunRequest = encodeBindingRequest(vectors.stun.request.transactionId)
check(stunRequest.toString('hex') === vectors.stun.request.bytes, 'stun.request.bytes', `重算 ${stunRequest.toString('hex')}`)
for (const response of vectors.stun.responses) {
  const parsed = parseXorMappedV4(Buffer.from(response.bytes, 'hex'))
  const ok = response.expect === null
    ? parsed === null
    : parsed !== null && parsed.ip === response.expect.ip && parsed.port === response.expect.port
  check(ok, `stun.${response.id}`, `期望 ${JSON.stringify(response.expect)}，解出 ${JSON.stringify(parsed)}`)
}

// ---- 7. 篡改：三条都必须解不开 ----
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
    openPacket({ keyHex: keys[tamperCase.key], bytes, connId: tamperCase.connId })
  } catch {
    threw = true
  }
  check(threw, tamperCase.id, tamperCase.note)
}

if (failures.length > 0) {
  console.error(`FAIL — ${failures.length}/${checks} 项不通过`)
  for (const failure of failures) console.error(`  - ${failure}`)
  process.exit(1)
}
console.log(`ALL CHECKS PASSED — ${checks} 项断言（P2P 向量：密钥派生 + 包头 + 内层 + 五种包 + 打洞 + STUN + 篡改拒绝）`)
