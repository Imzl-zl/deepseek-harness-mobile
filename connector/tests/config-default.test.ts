import assert from "node:assert/strict"
import { test } from "node:test"

import {
  BUILTIN_RELAY_URL,
  Config,
  DEFAULT_CONNECTION_MODE,
  DEFAULT_LISTEN_HOST,
  DEFAULT_LISTEN_PORT,
  connectionModeOf,
  dialsRelay,
  listensDirect,
  relayUrlOrDefault,
} from "../src/config.js"

test("构造期：schema 默认值是内置中转，但**这只影响 Config({}) 这种直接构造**", () => {
  const built = Config({})
  assert.equal(built.relayUrl.get(), BUILTIN_RELAY_URL)
  // 直连默认就开（2026-11-03 产品方要求"局域网也能直接用"），明文两档仍然默认关。
  assert.equal(built.listenPort.get(), DEFAULT_LISTEN_PORT)
  assert.equal(built.listenHost.get(), DEFAULT_LISTEN_HOST)
  assert.equal(built.allowInsecureLocal.get(), false)
  assert.equal(built.allowInsecurePublic.get(), false)
  // 连接模式默认自动（两条腿都开）。
  assert.equal(built.connectionMode.get(), DEFAULT_CONNECTION_MODE)
})

test("显式写空串：schema 层面仍然是空（不硬填回去）", () => {
  const built = Config({ relayUrl: "" })
  assert.equal(built.relayUrl.get(), "")
})

test("运行时空着也落到内置中转（2026-11-03 真机：schema 默认值到不了 loader 那份 config）", () => {
  // 现场：装完 0.1.12、profile 里没有 config 段 → 面板「连接」卡显示「未配置中转」，
  // 点启动报「中转地址解析失败：」。所以兜底必须在读取处（`relayUrlInUse`）。
  assert.equal(relayUrlOrDefault(undefined), BUILTIN_RELAY_URL)
  assert.equal(relayUrlOrDefault(""), BUILTIN_RELAY_URL)
  assert.equal(relayUrlOrDefault("wss://relay.example.com/ws/connector"), "wss://relay.example.com/ws/connector")
})

// ---- 连接模式（2026-12-08）：唯一真值 + 旧配置迁移 ----

test("connectionModeOf：写着就用写的，空着落 auto（与 relayUrl 同一条读取处兜底）", () => {
  assert.equal(connectionModeOf("auto", 8790), "auto")
  assert.equal(connectionModeOf("lan", 8790), "lan")
  assert.equal(connectionModeOf("relay", 8790), "relay")
  assert.equal(connectionModeOf(undefined, 8790), "auto")
  assert.equal(connectionModeOf(undefined, undefined), "auto")
})

test("connectionModeOf：旧配置 `listenPort: 0` 迁移成 relay（老用户「只走中转」的意图不能丢）", () => {
  // 0 在加模式之前就是"不监听"的写法。多了一个字段之后突然把端口开到 8790，
  // 等于把用户明确关掉的东西自己装回来。
  assert.equal(connectionModeOf(undefined, 0), "relay")
  // 显式写了模式就是显式的：哪怕端口还是 0，也只按模式判（见下一条）。
  assert.equal(connectionModeOf("lan", 0), "lan")
})

test("connectionModeOf：认不出的值不当真值，退回 auto（不猜、也不抛）", () => {
  for (const raw of ["LAN", "", 0, null, true, {}]) {
    assert.equal(connectionModeOf(raw, 8790), "auto", `${String(raw)} 不是模式值`)
  }
})

test("listensDirect / dialsRelay：模式和端口两个判据只在 config.ts 里拼一次", () => {
  assert.equal(listensDirect("auto", 8790), true)
  assert.equal(listensDirect("lan", 8790), true)
  assert.equal(listensDirect("relay", 8790), false, "仅中转时端口配着也不监听")
  assert.equal(listensDirect("auto", 0), false, "旧配置的 0 仍然是不监听")

  assert.equal(dialsRelay("auto"), true)
  assert.equal(dialsRelay("lan"), false, "仅局域网就是不拨中转")
  assert.equal(dialsRelay("relay"), true)
})
