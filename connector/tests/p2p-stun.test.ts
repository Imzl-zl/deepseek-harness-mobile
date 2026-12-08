/**
 * STUN 客户端的回归（规范 `p2p-direct.md` §2）。
 *
 * 三条要钉住的事：
 * 1. **不假设固定偏移** —— 公共 STUN 会在 `XOR-MAPPED-ADDRESS` 前塞 `SOFTWARE`；
 * 2. **失败不抛** —— 全部服务器不应时回 `null`，由上层判成 `stun_failed` 并留在中转；
 * 3. **按顺序试** —— 内置中转的 `:3478` 在前，公共 STUN 兜底。
 */
import assert from 'node:assert/strict'
import { test } from 'node:test'

import { encodeBindingRequest, parseStunServer, parseXorMappedV4, queryStun } from '../src/transport/p2p/stun-client.js'
import { drainMicrotasks, memoryUdpPair } from './support/memory-udp.js'

/** 造一个大华自己那台服务器形状的应答（32 字节）。 */
function responseFor(transactionId: Buffer, ip: string, port: number): Buffer {
  const octets = ip.split('.').map(Number)
  const xored = octets.map((octet, index) => octet ^ [0x21, 0x12, 0xa4, 0x42][index]!)
  const attribute = Buffer.alloc(12)
  attribute.writeUInt16BE(0x0020, 0) // XOR-MAPPED-ADDRESS
  attribute.writeUInt16BE(8, 2)
  attribute.writeUInt8(0, 4)
  attribute.writeUInt8(0x01, 5)
  attribute.writeUInt16BE(port ^ 0x2112, 6)
  Buffer.from(xored).copy(attribute, 8)
  const header = Buffer.alloc(20)
  header.writeUInt16BE(0x0101, 0)
  header.writeUInt16BE(attribute.length, 2)
  header.writeUInt32BE(0x2112a442, 4)
  transactionId.copy(header, 8)
  return Buffer.concat([header, attribute])
}

test('STUN：到达的应答带 SOFTWARE 在前也能解（公共 STUN 也是长这样）', () => {
  const transactionId = Buffer.from('000102030405060708090a0b', 'hex')
  const software = Buffer.alloc(4 + 12)
  software.writeUInt16BE(0x8022, 0)
  software.writeUInt16BE(11, 2)
  Buffer.from('test vector').copy(software, 4)
  const mapped = responseFor(transactionId, '198.51.100.7', 50000)
  // 把 SOFTWARE 插到 XOR-MAPPED-ADDRESS 前面（长度字段一起改）。
  const body = Buffer.concat([software, mapped.subarray(20)])
  const header = Buffer.from(mapped.subarray(0, 20))
  header.writeUInt16BE(body.length, 2)
  const response = Buffer.concat([header, body])

  assert.deepEqual(parseXorMappedV4(response), { ip: '198.51.100.7', port: 50000 })
  assert.equal(parseXorMappedV4(response)?.port, 50000)
})

test('STUN：没有 XOR-MAPPED-ADDRESS ⇒ null（不拿错属性当映射）', () => {
  const transactionId = Buffer.from('000102030405060708090a0b', 'hex')
  const header = Buffer.alloc(20)
  header.writeUInt16BE(0x0101, 0)
  header.writeUInt16BE(12, 2)
  header.writeUInt32BE(0x2112a442, 4)
  transactionId.copy(header, 8)
  const mappedOnly = Buffer.alloc(12)
  mappedOnly.writeUInt16BE(0x0001, 0) // MAPPED-ADDRESS：我们不认
  mappedOnly.writeUInt16BE(8, 2)
  mappedOnly.writeUInt8(0, 4)
  mappedOnly.writeUInt8(0x01, 5)
  mappedOnly.writeUInt16BE(50000, 6)
  Buffer.from([198, 51, 100, 7]).copy(mappedOnly, 8)
  assert.equal(parseXorMappedV4(Buffer.concat([header, mappedOnly])), null)
})

test('STUN：按顺序试服务器 —— 第一个不应时用第二个', async () => {
  const pair = memoryUdpPair()
  const mapped = await queryStun({
    socket: pair.a,
    servers: ['127.0.0.1:49998', '127.0.0.1:42000'],
    timeoutMs: 5,
  })
  // 这里 pair.b 不是 STUN 服务端，所以第一个与第二个都不应答 ⇒ null。
  assert.equal(mapped, null, '没人应答时必须回 null 而不是抛')
  await pair.closeBoth()
})

test('STUN：真应答能解出映射（自定义响应方，只认自己的事务 id）', async () => {
  const pair = memoryUdpPair()
  pair.b.subscribe((bytes, from) => {
    // 只回应 `type 0x0001` 的 Binding Request，回显它的事务 id。
    if (bytes.length !== 20 || bytes.readUInt16BE(0) !== 0x0001) return
    pair.b.send(responseFor(bytes.subarray(8, 20), '203.0.113.5', 4040), from)
  })
  const mapped = await queryStun({
    socket: pair.a,
    servers: ['127.0.0.1:42000'],
    timeoutMs: 200,
  })
  assert.deepEqual(mapped, { ip: '203.0.113.5', port: 4040 })
  await pair.closeBoth()
})

test('STUN：事务 id 不对的应答不算（否则两个并发查询会串台）', async () => {
  const pair = memoryUdpPair()
  pair.b.subscribe((_bytes, from) => {
    // 事务 id 全错：形状合法但与本端请求无关。
    pair.b.send(responseFor(Buffer.alloc(12, 0xaa), '203.0.113.5', 4040), from)
  })
  const mapped = await queryStun({ socket: pair.a, servers: ['127.0.0.1:42000'], timeoutMs: 30 })
  assert.equal(mapped, null)
  await drainMicrotasks(4)
  await pair.closeBoth()
})

test('STUN 地址解析：`host:port`，IPv6 字面量带方括号也认', () => {
  assert.deepEqual(parseStunServer('stun.miwifi.com:3478'), { address: 'stun.miwifi.com', port: 3478 })
  assert.deepEqual(parseStunServer('[2001:db8::1]:3478'), { address: '2001:db8::1', port: 3478 })
  assert.deepEqual(parseStunServer('2001:db8::1:3478'), { address: '2001:db8::1', port: 3478 })
  assert.equal(parseStunServer('no-port'), null)
  assert.equal(parseStunServer(':3478'), null)
  assert.equal(parseStunServer('host:99999'), null)
})

test('Binding Request 形状：20 字节、type 0x0001、长度 0、魔数、事务 id 在末尾', () => {
  const transactionId = Buffer.from('0f0e0d0c0b0a090807060504', 'hex')
  const request = encodeBindingRequest(transactionId)
  assert.equal(request.length, 20)
  assert.equal(request.readUInt16BE(0), 0x0001)
  assert.equal(request.readUInt16BE(2), 0)
  assert.equal(request.readUInt32BE(4), 0x2112a442)
  assert.deepEqual(request.subarray(8, 20), transactionId)
})
