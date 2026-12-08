/**
 * 配置样例的回归（`relay.config.example.json`）。
 *
 * 样例配置最常见的坏法是"看起来对、起不来"（缺字段、字段名拼错、值不合规）——
 * 而这类错误只有**真的起一次**才会暴露。所以这条用例把样例文件当配置启动中继，
 * 断言它进入监听并打印出摘要表条数。
 *
 * 为什么值得单独一条：操作者是照着样例改的；样例坏了，他遇到的是"服务起不来"，
 * 而错误信息指向的是他自己的编辑，不是样例。
 */
import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { test } from 'node:test'

import { createDigestAuthenticator } from '../src/digest-auth.ts'
import { startRelay } from '../src/server.ts'
import { parseAuthConfig } from '../src/accounts/config.ts'
import { resolveStunPort } from '../src/stun.ts'

const EXAMPLE = new URL('../relay.config.example.json', import.meta.url)

interface ExampleConfig {
  port: number
  host?: string
  stunPort?: number
  // 摘要表**只放连接器令牌**：设备令牌由电脑侧签发、摘要经 POST /devices 进名册。
  // 样例里若出现 device 条目，中转会在启动时明确拒绝（见 issue-token.test.ts 的用例）。
  tokens: { kind: 'connector'; id: string; hash: string }[]
  rateLimit?: { capacity: number; refillPerSecond: number }
  admin?: { id: string; hash: string }
  quota?: {
    period: 'month' | 'day' | 'none'
    enforce: 'cut' | 'block' | 'off'
    defaultBytes: number
    owners?: Record<string, number>
    persist?: boolean
  }
}

test('样例配置能真的把中继起起来（样例坏了，操作者会遇到"服务起不来"）', async (t) => {
  const raw = await readFile(EXAMPLE, 'utf8')
  const config = JSON.parse(raw) as ExampleConfig

  // 前置：样例里的字段必须是中继真正认识的（拼错字段名不会报错，只会静默失效）。
  assert.equal(typeof config.port, 'number')
  assert.equal(Array.isArray(config.tokens), true)
  assert.equal(config.tokens.length > 0, true, 'tokens 为空时中继会拒绝启动（引导路径要先签发）')
  // `admin` 段是第二个凭据面：摘要必须是 64 位十六进制（`main.ts` 在启动时按同一规则校验）。
  if (config.admin !== undefined) {
    assert.equal(typeof config.admin.id, 'string')
    assert.match(config.admin.hash, /^[0-9a-fA-F]{64}$/, '管理面凭据只放摘要')
  }
  // 额度段：样例里的值必须过 `main.ts` 的启动校验（否则操作者照着改会起不来）。
  if (config.quota !== undefined) {
    assert.ok(['month', 'day', 'none'].includes(config.quota.period))
    assert.ok(['cut', 'block', 'off'].includes(config.quota.enforce))
    assert.equal(Number.isInteger(config.quota.defaultBytes), true)
    for (const bytes of Object.values(config.quota.owners ?? {})) assert.equal(Number.isInteger(bytes), true)
  }
  // STUN 端口：样例写的就是**我们要的那一档**（3478），且过得了启动校验。
  assert.equal(resolveStunPort(config.stunPort, undefined), 3478, '样例的 stunPort 必须能直接启动')

  const authenticate = createDigestAuthenticator(config.tokens)
  const relay = await startRelay({
    // 样例里写的是 8787；用例用 0 避免与本机已有服务撞端口（端口本身不是被测性质）。
    port: 0,
    ...(config.host === undefined ? {} : { host: config.host }),
    authenticate,
    ...(config.rateLimit === undefined ? {} : { rateLimit: config.rateLimit }),
  })
  t.after(() => relay.close())

  assert.equal(relay.port > 0, true, '样例配置能让中继监听')
  assert.equal(authenticate.size, config.tokens.length, '样例里的摘要都被装进表')
})

test('样例 auth 段能通过启动校验（SMTP 密码走 env）', async () => {
  const raw = await readFile(EXAMPLE, 'utf8')
  const config = JSON.parse(raw) as { auth?: unknown }
  assert.ok(config.auth !== undefined, '样例必须带 auth 段，否则账号模式没有可抄的模板')

  process.env['RELAY_SMTP_PASS'] = 'example-pass'
  try {
    const auth = parseAuthConfig(config.auth, { configDir: 'C:/tmp/dsh-relay-example' })
    assert.equal(auth.mode, 'accounts')
    assert.equal(auth.registration.emailDomains[0], 'qq.com')
    assert.equal(auth.registration.maxAccounts, null, '样例默认不限名额（null）')
    assert.equal(auth.limits.defaultMaxConnectors, 2)
    assert.equal(auth.smtp?.host, 'send.ahasend.com')
    assert.equal(auth.smtp?.pass, 'example-pass', 'env: 前缀在解析时被换成了真实值')
  } finally {
    delete process.env['RELAY_SMTP_PASS']
  }
})
