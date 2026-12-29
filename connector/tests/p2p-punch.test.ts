/**
 * 打洞的场景回归（规范 `p2p-direct.md` §4）。
 *
 * 覆盖三件真机上最难复现的事：
 * 1. **两端同时发**：谁先谁后都不能卡住（IPv6 有状态防火墙只放行"先出后进"）；
 * 2. **对称 NAT 换端口**：对方的 PUNCH 可能来自候选里没有的地址，学到它才算通；
 * 3. **没认证的包不回声**：公网上会有人乱打，回一个包就是帮人做反射。
 */
import assert from 'node:assert/strict'
import { test } from 'node:test'

import { FLAGS, decodeHeader, deriveP2pKeys, encodePunch, randomChallenge, verifyPunch } from '../src/transport/p2p/codec.js'
import { P2pPunchError, punch, type P2pCandidate } from '../src/transport/p2p/puncher.js'
import { answerPunches, asDialSocket } from '../src/transport/p2p/p2p-manager.js'
import { UdpArq } from '../src/transport/p2p/udp-arq.js'
import { sendHostFor } from '../src/transport/p2p/udp-socket.js'
import { drainMicrotasks, memoryUdpPair } from './support/memory-udp.js'

test('sendHostFor：双栈 socket 上的 IPv4 目标要换成 IPv4-mapped', () => {
  // libuv 的 AF_INET6 handle 不收 AF_INET 地址：直接发 `192.168.110.30` 回 `EINVAL`，
  // 而收方向一切正常 —— 症状是"打洞包像石沉大海"（2026-12-08 真机定位）。
  assert.equal(sendHostFor(true, '192.168.110.30'), '::ffff:192.168.110.30')
  assert.equal(sendHostFor(true, '::1'), '::1', '本来就是 IPv6 的原样发')
  assert.equal(sendHostFor(true, 'fe80::1'), 'fe80::1')
  assert.equal(sendHostFor(false, '192.168.110.30'), '192.168.110.30', '纯 IPv4 socket 不能加前缀')
})

const connId = 'c0ffee01'
const punchKey = Buffer.from('b'.repeat(64), 'hex')
const keys = deriveP2pKeys(punchKey, connId)

test('打洞：两端各有一个对方的候选，同时发 ⇒ 双方都锁定到对端地址', async () => {
  const pair = memoryUdpPair()
  const candidateOf = (port: number): P2pCandidate => ({ family: 4, ip: '127.0.0.1', port, kind: 'host' })
  const [fromA, fromB] = await Promise.all([
    punch({
      socket: pair.a,
      connId,
      kPunch: keys.kPunch,
      candidates: [candidateOf(pair.b.localPort)],
      intervalMs: 5,
      budgetMs: 500,
    }),
    punch({
      socket: pair.b,
      connId,
      kPunch: keys.kPunch,
      candidates: [candidateOf(pair.a.localPort)],
      intervalMs: 5,
      budgetMs: 500,
    }),
  ])
  assert.equal(fromA.peer.port, pair.b.localPort)
  assert.equal(fromB.peer.port, pair.a.localPort)
  assert.ok(fromA.rttMs >= 0 && fromB.rttMs >= 0)
  await pair.closeBoth()
})

test('打洞：对方的包来自**候选之外**的端口（对称 NAT）⇒ 学会真实来源后仍然通', async () => {
  const pair = memoryUdpPair()
  // 把"候选"指向一个没人听的端口：这条打洞腿永远打不到。
  const wrongCandidate: P2pCandidate = { family: 4, ip: '127.0.0.1', port: 49999, kind: 'srflx' }
  // 对端第一枪先打过来（真实来源 = pair.b 自己的端口）。
  const peerChallenge = randomChallenge()
  const punching = punch({
    socket: pair.a,
    connId,
    kPunch: keys.kPunch,
    candidates: [wrongCandidate],
    intervalMs: 5,
    budgetMs: 1000,
  })
  await drainMicrotasks(4)
  pair.b.send(
    encodePunch({ flags: FLAGS.PUNCH, connId, pktSeq: 0, challenge: peerChallenge, tsMs: Date.now() }, keys.kPunch),
    { address: '127.0.0.1', port: pair.a.localPort },
  )
  // 对端现在会收到我们的 PUNCH（打向学到的地址），把它的 challenge 回给我们就通了。
  pair.b.subscribe((bytes, from) => {
    const verified = verifyPunch(bytes, keys.kPunch)
    if (verified === null || verified.flags !== FLAGS.PUNCH) return
    pair.b.send(
      encodePunch({
        flags: FLAGS.PUNCH_ACK,
        connId,
        pktSeq: 1,
        challenge: verified.challenge,
        tsMs: Date.now(),
      }, keys.kPunch),
      from,
    )
  })
  const result = await punching
  assert.equal(result.peer.port, pair.b.localPort, '锁定的必须是**学到的**真实地址，不是候选')
  await pair.closeBoth()
})

test('打洞：候选全不可达 ⇒ 抛 timeout（留在中转，不无限重试）', async () => {
  const pair = memoryUdpPair()
  await assert.rejects(
    punch({
      socket: pair.a,
      connId,
      kPunch: keys.kPunch,
      candidates: [{ family: 4, ip: '127.0.0.1', port: 49999, kind: 'host' }],
      intervalMs: 5,
      budgetMs: 60,
    }),
    (error: unknown) => error instanceof P2pPunchError && error.reason === 'timeout',
  )
  await pair.closeBoth()
})

test('打洞：**连上之后仍应答合法 PUNCH**（先通的一端不能收摊，否则另一端永远等不到 ACK）', async () => {
  const pair = memoryUdpPair()
  const stop = answerPunches({ socket: pair.a, connId, kPunch: keys.kPunch })
  const replies: ReturnType<typeof verifyPunch>[] = []
  pair.b.subscribe((bytes) => replies.push(verifyPunch(bytes, keys.kPunch)))
  const challenge = randomChallenge()
  pair.b.send(
    encodePunch({ flags: FLAGS.PUNCH, connId, pktSeq: 7, challenge, tsMs: Date.now() }, keys.kPunch),
    { address: '127.0.0.1', port: pair.a.localPort },
  )
  await drainMicrotasks(8)
  assert.equal(replies.length, 1, '合法的 PUNCH 必须被应答')
  assert.equal(replies[0]?.flags, FLAGS.PUNCH_ACK)
  assert.equal(replies[0]?.challenge.toString('hex'), challenge.toString('hex'), 'challenge 必须回显')

  // 退订之后不再应答（会话已关，别替别人做反射）。
  stop()
  pair.b.send(
    encodePunch({ flags: FLAGS.PUNCH, connId, pktSeq: 8, challenge, tsMs: Date.now() }, keys.kPunch),
    { address: '127.0.0.1', port: pair.a.localPort },
  )
  await drainMicrotasks(8)
  assert.equal(replies.length, 1, '退订后不再应答')
  await pair.closeBoth()
})

test('成功 P2P 的 DialSocket.close 也收口 UDP socket（不只退订 ARQ）', async () => {
  const pair = memoryUdpPair()
  const sessionKeys = deriveP2pKeys(punchKey, connId)
  const arq = new UdpArq({
    socket: pair.a,
    connId,
    sendKey: sessionKeys.kA2B,
    recvKey: sessionKeys.kB2A,
    peer: { address: '127.0.0.1', port: pair.b.localPort },
    keepaliveMs: 60_000,
  })
  let closeSession = 0
  const dial = asDialSocket(arq, async () => {
    closeSession += 1
    await arq.close()
    await pair.a.close()
  })

  // 连接层只持有 DialSocket；换腿收口必须沿这条窄接口释放完整会话资源。
  dial.close()
  await drainMicrotasks(8)
  assert.equal(closeSession, 1)
  assert.equal(pair.a.isClosed, true)
  await pair.b.close()
})

test('打洞：HMAC 不对的包**不回声**（公网扫描不能被当成对端）', async () => {
  const pair = memoryUdpPair()
  const received: Buffer[] = []
  pair.b.subscribe((bytes) => received.push(bytes))
  const pending = punch({
    socket: pair.a,
    connId,
    kPunch: keys.kPunch,
    candidates: [{ family: 4, ip: '127.0.0.1', port: 49999, kind: 'host' }],
    intervalMs: 5,
    budgetMs: 40,
  })
  await drainMicrotasks(4)
  // 用一个**错的密钥**造包：形状合法、认证不过。
  const forged = encodePunch(
    { flags: FLAGS.PUNCH, connId, pktSeq: 0, challenge: randomChallenge(), tsMs: Date.now() },
    keys.kB2A,
  )
  pair.b.send(forged, { address: '127.0.0.1', port: pair.a.localPort })
  await assert.rejects(pending, (error: unknown) => error instanceof P2pPunchError)
  // 判据是"有没有**回声**"：内存 socket 不做地址过滤（打向 49999 的包也会落到这侧），
  // 所以只看回来的 PUNCH_ACK —— 那才是"替别人做反射"的证据。
  const acks = received.filter((bytes) => decodeHeader(bytes)?.flags === FLAGS.PUNCH_ACK)
  assert.deepEqual(acks, [], '伪造的 PUNCH 不该引出任何 PUNCH_ACK')
  await pair.closeBoth()
})
