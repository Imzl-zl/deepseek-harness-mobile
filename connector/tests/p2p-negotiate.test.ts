/**
 * `p2p.negotiate` 协商面的形状与拒绝路径（打洞本身在 `p2p-punch.test.ts`）。
 *
 * 这一层最容易出错的不是打洞，而是**拒绝**：形状不对时要能指出"是谁的 bug"，
 * 不可用时要给一个手机能照着显示的原因，而不是让用户对着"连接中…"发呆。
 */
import assert from 'node:assert/strict'
import { test } from 'node:test'

import { createP2pNegotiator } from '../src/transport/p2p/negotiator.js'

const punchKey = Buffer.from('c'.repeat(64), 'hex')

test('协商：请求方候选为空 ⇒ ok:false / udp_blocked（只证明请求方没有候选）', async () => {
  const negotiator = createP2pNegotiator({ onPunched: () => assert.fail('不该打通') })
  const answer = await negotiator.negotiate({ connId: '0a0b0c0d', punchKey, candidates: [] })
  assert.deepEqual(answer, { ok: false, reason: 'udp_blocked' })
})

test('协商：connId 不是 4 字节 ⇒ 抛（手机侧的 bug，不是"网络不行"）', async () => {
  const negotiator = createP2pNegotiator({ onPunched: () => assert.fail('不该打通') })
  await assert.rejects(
    negotiator.negotiate({
      connId: 'not-hex',
      punchKey,
      candidates: [{ family: 4, ip: '1.2.3.4', port: 5000, kind: 'host' }],
    }),
    /connId/,
  )
})

test('协商：punchKey 不是 32 字节 ⇒ 抛（AEAD 密钥形状错了不该走到打洞）', async () => {
  const negotiator = createP2pNegotiator({ onPunched: () => assert.fail('不该打通') })
  await assert.rejects(
    negotiator.negotiate({
      connId: '0a0b0c0d',
      punchKey: Buffer.alloc(16),
      candidates: [{ family: 4, ip: '1.2.3.4', port: 5000, kind: 'host' }],
    }),
    /punchKey/,
  )
})
