/**
 * 内置 STUN 的回归（协议规格 RFC 5389，字节向量来自 RFC 5769）。
 *
 * 三层分开测，因为它们的失败方式完全不同：
 *
 * 1. **编解码**用 RFC 5769 的样例字节作断言 —— 预期值来自标准，不来自实现
 *    （拿实现回算自己等于没测：哪天 XOR 规则写反，两边一起错）。
 * 2. **限流**用注入时钟，逐条断言"突发 / 补充 / 按 IP 不按端口"。
 * 3. **socket**只验接线（收包 → 应答 → 回包）与那条最容易搞错的事：
 *    双栈 socket 下 IPv4 对端呈现为 `::ffff:a.b.c.d`，与 `0.0.0.0` 绑定时形态又不同。
 */
import assert from 'node:assert/strict'
import { createSocket } from 'node:dgram'
import { test } from 'node:test'

import {
  createStunResponder,
  encodeBindingSuccess,
  normalizeSource,
  parseBindingRequest,
  resolveStunPort,
  startStun,
} from '../src/stun.ts'

/** RFC 5769 §2.1 的样例事务 id（也是 §2.2 / §2.3 响应里回显的那个）。 */
const RFC_TX_ID = Buffer.from('b7e7a701bc34d686fa87dfae', 'hex')

/** RFC 5769 §2.1 的样例请求（108 字节，带 SOFTWARE / PRIORITY / FINGERPRINT）。 */
const RFC_REQUEST = Buffer.from(
  '000100582112a442b7e7a701bc34d686fa87dfae'
  + '80220010' + '5354554e207465737420636c69656e74'
  + '00240004' + '6e0001ff'
  + '80290008' + '932ff9b151263b36'
  + '00060009' + '6576746a3a68367659202020'
  + '00080014' + '9aeaa70cbfd8cb56781ef2b5b2d3f249c1b571a2'
  + '80280004' + 'e57a3bcf',
  'hex',
)

/** 一条最小 Binding Request（20 字节，无属性）。 */
function bindingRequest(transactionId: Buffer): Buffer {
  const message = Buffer.alloc(20)
  message.writeUInt16BE(0x0001, 0)
  message.writeUInt16BE(0, 2)
  message.writeUInt32BE(0x2112a442, 4)
  transactionId.copy(message, 8)
  return message
}

test('解码：真实 ICE Binding Request（带一堆属性）也认得出，事务 id 原样取出', () => {
  const parsed = parseBindingRequest(RFC_REQUEST)
  assert.notEqual(parsed, null)
  assert.deepEqual(parsed!.transactionId, RFC_TX_ID)
})

test('解码：最小请求（20 字节、无属性）同样认得出', () => {
  const parsed = parseBindingRequest(bindingRequest(RFC_TX_ID))
  assert.deepEqual(parsed?.transactionId, RFC_TX_ID)
})

test('丢弃：类型不是 Binding Request / 魔数不对 / 太短 / 太长 / 声明长度不符', () => {
  const wrongType = bindingRequest(RFC_TX_ID)
  wrongType.writeUInt16BE(0x0003, 0) // Allocate Request：那是 TURN 的事
  assert.equal(parseBindingRequest(wrongType), null)

  const wrongMagic = bindingRequest(RFC_TX_ID)
  wrongMagic.writeUInt32BE(0x2112a443, 4)
  assert.equal(parseBindingRequest(wrongMagic), null, '差一位的魔数也要丢（旧 RFC 3489 同样被挡在外面）')

  assert.equal(parseBindingRequest(Buffer.alloc(19)), null, '短于头长度')

  const tooLong = Buffer.concat([bindingRequest(RFC_TX_ID), Buffer.alloc(600)])
  tooLong.writeUInt16BE(tooLong.length - 20, 2)
  assert.equal(parseBindingRequest(tooLong), null, '超过 512 字节一律丢（不给别人一个 CPU 消耗面）')

  const truncated = bindingRequest(RFC_TX_ID)
  truncated.writeUInt16BE(4, 2) // 声明 4 字节属性，实到 0
  assert.equal(parseBindingRequest(truncated), null, '声明长度对不上 = 截断或被拼接，不猜')
})

test('编码 IPv4：与 RFC 5769 §2.2 的 XOR-MAPPED-ADDRESS 字节逐字节相同', () => {
  const response = encodeBindingSuccess(
    RFC_TX_ID,
    normalizeSource('192.0.2.1', 32853)!,
  )
  assert.equal(response.length, 32, 'IPv4 应答恒为 32 字节（放大倍数的由来）')
  assert.equal(response.readUInt16BE(0), 0x0101, 'Binding Success Response')
  assert.equal(response.readUInt32BE(4), 0x2112a442)
  assert.deepEqual(response.subarray(8, 20), RFC_TX_ID, '事务 id 必须原样回显')
  assert.equal(response.readUInt16BE(2), 12, '声明长度 = 属性长度')
  assert.equal(
    response.subarray(20).toString('hex'),
    '002000080001a147e112a643',
    'RFC 5769 §2.2: XOR-MAPPED-ADDRESS 头 + family/端口 + 异或后的地址',
  )
})

test('编码 IPv6：与 RFC 5769 §2.3 的字节逐字节相同（键是魔数 + 事务 id）', () => {
  const response = encodeBindingSuccess(
    RFC_TX_ID,
    normalizeSource('2001:db8:1234:5678:11:2233:4455:6677', 32853)!,
  )
  assert.equal(response.length, 44)
  assert.equal(response.readUInt16BE(2), 24)
  assert.equal(
    response.subarray(20).toString('hex'),
    '002000140002a1470113a9faa5d3f179bc25f4b5bed2b9d9',
    'RFC 5769 §2.3: family 0x02 与 16 字节异或地址',
  )
})

test('来源地址归一化：IPv4、IPv4-mapped IPv6、IPv6 各归各位，认不出的丢', () => {
  const v4 = normalizeSource('192.0.2.1', 32853)!
  assert.equal(v4.family, 0x01)
  assert.equal(v4.bytes.toString('hex'), 'c0000201')

  // 双栈 socket 下 IPv4 对端就是这个形态（Node 的 `RemoteInfo.address`）：
  // 回一个 `::ffff:` 地址给客户端，它拨不回来。
  const mapped = normalizeSource('::ffff:192.0.2.1', 32853)!
  assert.equal(mapped.family, 0x01, 'IPv4-mapped 要还原成 IPv4，不能当成 IPv6 回出去')
  assert.deepEqual(mapped.bytes, v4.bytes)

  const v6 = normalizeSource('2001:db8::1', 32853)!
  assert.equal(v6.family, 0x02)
  assert.equal(v6.bytes.toString('hex'), '20010db8000000000000000000000001')

  const loopback = normalizeSource('::1', 32853)!
  assert.equal(loopback.bytes.toString('hex'), '00000000000000000000000000000001', '`::` 压缩要补齐 8 组')

  assert.equal(normalizeSource('not-an-ip', 1), null)
  assert.equal(normalizeSource('1.2.3.256', 1), null)
  assert.equal(normalizeSource('1.2.3::4::5', 1), null, '两个 `::` 非法')
})

function responder(patch: { capacity?: number; refillPerSecond?: number } = {}) {
  let clock = 1_000_000
  const respond = createStunResponder({
    capacity: patch.capacity ?? 3,
    refillPerSecond: patch.refillPerSecond ?? 1,
    now: () => clock,
  })
  return { respond, advance: (ms: number) => (clock += ms) }
}

test('限流：按来源 IP（不按端口）算桶，容量内放行、超出静默丢弃', () => {
  const { respond } = responder({ capacity: 3 })
  const source = { address: '203.0.113.9', port: 1000 }
  assert.notEqual(respond(bindingRequest(RFC_TX_ID), source), null)
  assert.notEqual(respond(bindingRequest(RFC_TX_ID), source), null)
  assert.notEqual(respond(bindingRequest(RFC_TX_ID), source), null)
  assert.equal(respond(bindingRequest(RFC_TX_ID), source), null, '第 4 次被拒')
  // 换端口**不换桶**：端口是攻击者随手能改的那一格。
  assert.equal(
    respond(bindingRequest(RFC_TX_ID), { address: '203.0.113.9', port: 1001 }),
    null,
    '同一 IP 换端口仍然在同一个桶里',
  )
  // 另一个 IP 不受影响。
  assert.notEqual(respond(bindingRequest(RFC_TX_ID), { address: '203.0.113.10', port: 1000 }), null)
})

test('限流：等一会儿按速率补回（封顶在容量），不睡真时钟', () => {
  const { respond, advance } = responder({ capacity: 2, refillPerSecond: 1 })
  const source = { address: '203.0.113.9', port: 1000 }
  respond(bindingRequest(RFC_TX_ID), source)
  respond(bindingRequest(RFC_TX_ID), source)
  assert.equal(respond(bindingRequest(RFC_TX_ID), source), null)
  advance(1_000)
  assert.notEqual(respond(bindingRequest(RFC_TX_ID), source), null, '补回 1 个')
  assert.equal(respond(bindingRequest(RFC_TX_ID), source), null, '只补回 1 个')
  advance(60_000)
  assert.notEqual(respond(bindingRequest(RFC_TX_ID), source), null, '闲置不会攒出超过容量 2 的突发')
  assert.notEqual(respond(bindingRequest(RFC_TX_ID), source), null)
  assert.equal(respond(bindingRequest(RFC_TX_ID), source), null)
})

test('限流：非法包**不消耗**令牌（先辨别再记账）', () => {
  const { respond } = responder({ capacity: 2, refillPerSecond: 0 })
  const source = { address: '203.0.113.9', port: 1000 }
  for (let index = 0; index < 5; index += 1) assert.equal(respond(Buffer.alloc(19), source), null)
  assert.notEqual(respond(bindingRequest(RFC_TX_ID), source), null, '垃圾包不该把正经请求挤掉')
})

async function roundTrip(
  type: 'udp4' | 'udp6',
  host: string,
): Promise<{ response: Buffer; local: { address: string; port: number } }> {
  const server = await startStun({ port: 0 })
  const client = createSocket(type)
  try {
    await new Promise<void>((resolve, reject) => {
      client.once('error', reject)
      client.bind(0, host, () => {
        client.off('error', reject)
        resolve()
      })
    })
    const target = host === '127.0.0.1' ? '127.0.0.1' : '::1'
    const response = await new Promise<Buffer>((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('STUN 没有应答')), 2_000)
      client.once('message', (message) => {
        clearTimeout(timer)
        resolve(message)
      })
      client.setBroadcast(false)
      client.send(bindingRequest(RFC_TX_ID), server.port, target)
    })
    return { response, local: client.address() as { address: string; port: number } }
  } finally {
    client.close()
    await server.close()
  }
}

test('socket：真的收包、真的回包（IPv4 回环）', async () => {
  const { response } = await roundTrip('udp4', '127.0.0.1')
  assert.equal(response.length, 32, 'IPv4 应答 32 字节')
  assert.equal(response.readUInt16BE(0), 0x0101)
  assert.equal(response.readUInt32BE(4), 0x2112a442)
  assert.deepEqual(response.subarray(8, 20), RFC_TX_ID, '事务 id 回显')
  assert.equal(response.readUInt8(25), 0x01, 'family = IPv4')
})

test('socket：IPv6 回环同样应答（同一张 socket，44 字节）', async () => {
  const { response } = await roundTrip('udp6', '::1')
  assert.equal(response.length, 44, 'IPv6 应答 44 字节')
  assert.equal(response.readUInt16BE(0), 0x0101)
  assert.deepEqual(response.subarray(8, 20), RFC_TX_ID)
  assert.equal(response.readUInt8(25), 0x02, 'family = IPv6')
})

test('端口解析：env 优先于配置，都没有 = 0（不启动），非法值抛错', () => {
  assert.equal(resolveStunPort(undefined, undefined), 0)
  assert.equal(resolveStunPort(0, undefined), 0)
  assert.equal(resolveStunPort(3478, undefined), 3478)
  assert.equal(resolveStunPort(3478, '4578'), 4578, '容器里映射哪个端口归环境变量')
  assert.equal(resolveStunPort(3478, ''), 3478, '空环境变量等于没设')
  assert.throws(() => resolveStunPort(70_000, undefined), /不合法/)
  assert.throws(() => resolveStunPort('abc', undefined), /不合法/)
  assert.throws(() => resolveStunPort(1.5, undefined), /不合法/)
})
