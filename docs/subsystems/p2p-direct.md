# P2P 直连（纯代码 UDP 双栈打洞）

手机与电脑跨网时，业务帧默认经中转（`wss://`）。这一篇定的是**第二条腿**的线级契约：
两端各自绑一张 UDP socket，用中转里已有的 E2EE 通道交换候选与密钥（`p2p.negotiate`），
同时向对方的候选发打洞包；打通后把业务帧直接搬过去，中转只留控制面。

零原生依赖是其存在的理由：电脑侧只用 `node:dgram` / `node:crypto`，手机侧只用
`RawDatagramSocket` 与 `package:cryptography`；不引 C++、不引 `flutter_webrtc`
（被否方案见 `memory/archive/2026-12-legacy-notes/proposed/2026-12-08-p2p-direct-and-connection-redesign.md`）。

> 本篇只写**现在怎么运转**。当初为什么这么定、否掉了什么、付出了什么代价，
> 见 `docs/adr/0394-p2p-udp-kernel.md`。

## 1. 三段流程

```text
① 取映射        两端各自向 STUN 发 Binding Request，拿到自己的公网 IP:port（srflx）
                同时枚举本地候选：局域网 IPv4（host）与 IPv6 GUA（host）
② 交换 + 打洞   手机在中转的 E2EE 通道内发 p2p.negotiate{connId, punchKey, candidates}
                电脑回自己的候选；两端**同时**向对方每个候选发 PUNCH（0x01）
                收到 PUNCH 的那一端记住**实际来源地址**并回 PUNCH_ACK（0x02）
                两端各收到一次 PUNCH_ACK ⇒ 双向连通，锁定该地址对
③ 搬帧          启 AEAD 可靠 UDP（本文 §3），把业务行搬过去；
                水位续接见 `remote-channel.md` §5（`sync.hello` 带已持久化的 seq）
```

**打洞的总预算是一个数**：`PUNCH_BUDGET_MS = 3000`。超过就判失败，业务不中断并留在中转。
失败记录为超时事实；单靠没有收到认证包不能可靠区分 UDP 被挡、NAT 映射 / 过滤不兼容、
对端掉线或普通丢包，不伪造具体 NAT 诊断。打洞失败**不是连接失败** —— 用户看到的是继续用中转，
连接页可手动再试。旧 wire reason `udp_blocked` 在当前电脑侧只由“请求方候选为空”触发，
不表示电脑没有地址，也不表示 UDP 已被网络拦截；未知旧拒绝码按通用协商失败处理。

## 2. STUN 客户端

只实现"发一个 Binding Request、解 `XOR-MAPPED-ADDRESS`"这一条：

- 请求：20 字节（类型 `0x0001`、长度 0、魔数 `0x2112A442`、12 字节事务 id）。
- 应答：扫描属性区找 `0x0020`，**不假设固定偏移** —— 公共 STUN 会在前面塞
  `SOFTWARE` / `MAPPED-ADDRESS` / `RESPONSE-ORIGIN`（实测 `stun.miwifi.com` 回 68 字节）。
- 只认 IPv4 的 `XOR-MAPPED-ADDRESS`（`family = 0x01`）：我们的 srflx 候选统一走 IPv4，
  IPv6 那边直接用本地 GUA（见 §4.3），不需要 IPv6 的映射。
- 服务器列表：**内置 STUN 优先**（`<relay 主机>:3478`），打不通再依次试公共
  `stun.miwifi.com:3478`、`stun.qq.com:3478`。全部失败 ⇒ `stun_failed`，不抛给用户。
  这一点是硬要求：自建中转的 3478 需要服务器所有人去控制台放行（见
  `docs/cookbook/relay-on-a-server.md` §6.9），未放行时**必须**自动回退，不能报错。

## 3. UDP 包格式

所有数据报单包 ≤ **1200 字节**（低于 IPv4/IPv6 最小路径 MTU 1280）。

```text
+--------- 12B 明文头（整个头作 AEAD 的 AAD）---------+
| magic(2) | flags(1) | ver(1) | connId(4) | pktSeq(4) |  ← 大端
+----------------------------------------------------+
| 密文（内层帧头 + 载荷，见 §3.2）      | tag(16B)     |
+----------------------------------------------------+
```

| 字段 | 值 | 说明 |
|---|---|---|
| `magic` | `0x4450`（ASCII `DP`） | 第一道过滤，不认识就丢 |
| `flags` | 见 §3.1 | 打洞包与数据包共用一个头 |
| `ver` | `1` | 端点升级协议时变；不认识的版本**静默丢弃**（UDP 上没有"拒绝"） |
| `connId` | 4B | 一次打洞会话的随机标识（`p2p.negotiate` 里同一个值） |
| `pktSeq` | 4B | 本方向发包计数器，从 0 起单调递增，**同时是 AEAD nonce 的中间 4 字节** |

**nonce = `connId(4B) || pktSeq(4B) || 0x00000000(4B)`**。唯一性由"每个方向一把密钥 +
`connId` 每次会话新随机 + `pktSeq` 不重用"三者共同保证（与 `remote-channel.md` §4.2 的
`fc` 同一条纪律：**不用随机 nonce**）。

### 3.1 flags

| 值 | 名 | 载荷（明文，不加密） |
|---|---|---|
| `0x01` | PUNCH | `challenge(8B) ‖ ts(8B) ‖ hmac(32B)` = 48B |
| `0x02` | PUNCH_ACK | `challenge(8B 回显) ‖ ts(8B) ‖ hmac(32B)` = 48B |
| `0x10` | DATA | AEAD 密文 |
| `0x11` | ACK | AEAD 密文（内层无业务字节） |
| `0x12` | PING | AEAD 密文（内层无业务字节） |
| `0x13` | PONG | AEAD 密文 |
| `0x14` | FIN | AEAD 密文 |

打洞包**不加密**但**有认证**：`hmac = HMAC-SHA256(kPunch, 头12B ‖ challenge ‖ ts)`。
理由：打洞阶段还没确认对端就是那个人（来源地址可能来自对称 NAT 的新端口），
用 AEAD 会在"对端地址还没验证"时先要求 nonce 纪律；HMAC 足够挡住伪造注入，
且打洞包只有固定 60 字节（12+48），解析没有歧义。

### 3.2 内层帧头（加密保护，17B）

```text
streamSeq(4) | ackSeq(4) | sackMask(4) | recvWin(2) | fragFlag(1) | payloadLen(2)
```

| 字段 | 说明 |
|---|---|
| `streamSeq` | 本方向**流序号**：每条业务行被切成 N 片，各占一个序号，从 0 起连续 |
| `ackSeq` | 我已连续收到的下一个序号（累计确认） |
| `sackMask` | 选择确认位图：**最低位是 `ackSeq + 1`**，第 i 位 = `ackSeq + 1 + i` 是否已收到（32 位） |
| `recvWin` | 接收窗口剩余（片），发送方据此背压 |
| `fragFlag` | `0` 单片 / `1` 首片 / `2` 中间片 / `3` 尾片 |
| `payloadLen` | 本片业务字节数（`0` 表示这一包只有控制信息，如 ACK / PING） |

**单片载荷上限 `FRAGMENT_PAYLOAD = 1140`**：`12 + 17 + 1140 + 16 = 1185 ≤ 1200`。
大于它的业务行按 1140 切片，接收端按 `fragFlag` 重组，重组完成后**整行**交给
`LineSplitter`（分帧规则仍然只有 `frame.dart` 一个 owner）。

### 3.3 密钥派生

全部从 32 字节 `punchKey`（`p2p.negotiate` 里的明文 base64url，**只在 E2EE 通道内过线**）
经 HKDF-SHA256 派生，`salt = connId` 的 4 字节：

| 密钥 | `info` | 用途 |
|---|---|---|
| `kPunch` | `dsh-mobile/p2p/v1/punch` | 打洞包的 HMAC |
| `kA2B` | `dsh-mobile/p2p/v1/a2b` | 发起方（手机）→ 应答方（电脑） |
| `kB2A` | `dsh-mobile/p2p/v1/b2a` | 应答方（电脑）→ 发起方（手机） |

角色由**谁发 `p2p.negotiate`** 决定（手机 = A），不按"客户端/服务端"分：两端都既发又收。
三个密钥与业务层的 E2EE 密钥**完全隔离**（不是同一把、不共享 salt），
跨端向量在 `protocol/p2p-vectors.json`。

## 4. 打洞（NAT 穿透）

### 4.1 候选

| `kind` | 来源 | 何时用 |
|---|---|---|
| `host` | 本机枚举：局域网 IPv4 + IPv6 GUA | 同网 / IPv6 直达 |
| `srflx` | STUN 拿到的公网 IPv4 映射 | 跨网 IPv4 |

候选带上 `family`（`4` / `6`）。**不收集** `prflx`（对端反射地址在收到 PUNCH 时
直接学，不需要协商，见 §4.2）。

### 4.2 同时发包

两端拿到对方候选后**立刻同时**向所有候选发 PUNCH，间隔 200ms、最多 15 轮
（15 × 200ms = 3s = `PUNCH_BUDGET_MS`）。

- **IPv6 有状态防火墙需要这一条**：两边都先发，才有一边的出站包在两边防火墙上开出孔。
- 收到任意合法 PUNCH（来源可能与对方公布的候选不同），**立刻学习该真实来源**并回 PUNCH_ACK，
  同时把它作为发送目标（锁定地址对）。这只对已被 NAT / 防火墙放进来的包有效，
  不能解决所有端点相关映射或过滤策略；第一包进不来时仍会超时。
- 收到 PUNCH_ACK 且其 `challenge` 是自己发过的那个 ⇒ 双向连通，打洞结束。
- **打通之后仍要继续应答合法 PUNCH**：两端是同时打的，先成功的那一端若立刻收摊，
  晚一步的那一端永远等不到自己的 PUNCH_ACK —— 结局是"一边 UDP、一边中转"，而两边界面
  都显示"已连接"。应答器与打洞器共用 `kPunch`，收到 `FIN`/关会话才退订。
- **HMAC 不对的包静默丢弃**：公网 UDP 会被随机扫描打到，不做回声。

### 4.3 双栈取舍

IPv6 候选直接用本地 GUA（若网络有 GUA 且防火墙允许），不需要 STUN：
IPv6 不做 NAT，但仍可能被防火墙拦。IPv4 走 srflx；是否可打通取决于两端 NAT 的映射 / 过滤行为与防火墙规则，
不能仅凭地址族保证成功。

## 5. 可靠 UDP（ARQ）

**它的存在理由是"UDP 会丢、会乱序、会重复"**，而业务层要的是"行"。

| 机制 | 规则 |
|---|---|
| 累计确认 | 收到 `n` 且 `n == nextExpected` ⇒ `nextExpected` 前进，直到遇到空洞 |
| 选择确认 | `sackMask` 报"空洞之后已经收到的那些"，让发送方不必等超时 |
| 重传 | RTO 初始 **200ms**，按 `srtt` 平滑，指数退避上限 **3s** |
| 快速重传 | 同一片连续收到 **3 次** 重复的 `ackSeq`（且它没被 SACK 覆盖）⇒ 立刻重发 |
| 背压 | **两端都保证同一句话**：`send()` 返回 `false` = 这一行**没有被接手**（调用方据此排队重试），`true` = 一定会发完。触发阈值是实现选择（电脑侧用待发队列硬上限 9 MiB，手机侧用对端窗口），但语义必须一致 —— 否则要么丢消息、要么重发成两条 |
| 接收窗口 | `RECV_WINDOW = 256` 片（约 285 KB 在途） |
| 保活 | 每 **20s** 一个 PING，对端回 PONG；连续 **3 次**无 PONG（60s）判断开 |
| 关闭 | `FIN` ⇒ 对端回 `FIN` 并关；任一方向收到 `FIN` 即不再发业务帧 |

**重排/去重**：`streamSeq < nextExpected` 且不在窗口内的包直接丢（已交付过的）。
窗口内乱序的先缓存，等空洞填上再按序交付。

## 6. 两端的落点

| 端 | 文件 | 依赖边界 |
|---|---|---|
| 规范 | `docs/subsystems/p2p-direct.md`（本篇） | — |
| 向量 | `protocol/p2p-vectors.json` / `protocol/verify-p2p-vectors.mjs` | 机生成（`protocol/tools/gen-p2p-vectors.mjs` + 参考实现 `protocol/tools/p2p-core.mjs`），两端各自复现 |
| 电脑 | `connector/src/transport/p2p/{codec,stun-client,puncher,udp-arq,udp-socket,p2p-manager}.ts` | `codec` = 字节层（纯函数）；`stun-client` / `puncher` / `udp-arq` 只依赖 `UdpSocketPort`；`node:dgram` 只在 `udp-socket.ts`；`p2p-manager` 是唯一装配点 |
| 手机 | `app/lib/core/p2p/{p2p_packet,p2p_crypto,stun_client,puncher,udp_arq,udp_transport,udp_socket_port,p2p_clock,p2p_local_candidates}.dart` | **零 `dart:io`**（`verify-platform-boundary.mjs` 拦）。`p2p_clock` 是时钟缝：ARQ / 打洞 / STUN 三处都要它，塞进任一单元都会让别的单元反向依赖；`p2p_local_candidates` 是"哪些本机地址能写进协商"的判据（与电脑侧 `isPrivateV4` / `isGlobalV6` 同一套） |
| 手机装配 | `app/lib/data/p2p_coordinator.dart` | **升级尝试**：开 socket → 收候选 → `p2p.negotiate` → **先打洞** → 把打通的 `UdpTransport` 交出去。它不换腿、不重连、不重试（那是 `EndpointTransport.adopt` 与 `AppModel` 的事） |
| 手机 socket | `app/lib/platform/udp_socket_io.dart` / `udp_socket_memory.dart` | `RawDatagramSocket` 与 `NetworkInterface` 只在这里；内存实现给单测 |
| 分派点 | `app/lib/platform/transport_factory.dart` | **只有这一处**：多一个 `P2pDial?` 入参，带着它就造 `UdpTransport`。**不给 `EndpointKind` 加 `p2p` 值**：`kind` 是**落盘**字段（`core/endpoint.dart` 的 `kind.name` + 白名单解析），而 P2P 会话没有可持久化的地址（候选与 `connId` 随会话生灭），加一个值只会制造"没有 URL 的端点" |

两端都实现同一个 `UdpSocketPort` 形状（`bind` / `send(bytes, host, port)` /
`onMessage` / `close`），所以 ARQ 与打洞的全部逻辑都能用**内存 socket** 在单测里精确构造
丢包、乱序、重复、半开。

### 三条只在真机上才会露头的事实

- **双栈 socket 发 IPv4 目标要写 `::ffff:a.b.c.d`**：`udp6` handle 直接把 `a.b.c.d`
  交给 libuv 会回 `EINVAL`，而**收方向正常**（内核把 IPv4 对端呈现成 mapped 形式）。
  症状长成"对方的包一个都没收到"，方向被指反。收口在 `udp-socket.ts` 的 `sendHostFor`。
- **STUN 服务器可能写成域名**：`UdpSocketPort.send` 只收 IP 字面量，所以解析是
  装配层的事（手机 `platform/udp_socket_io.dart` 的 `resolveUdpHost`，电脑侧 `node:dgram` 自带）。
  少了这一步，第一次问 STUN 就抛错，整条链在取映射那步死掉。
- **中转的 `:3478` 跑在局域网里时**，对端问它拿到的"公网映射"其实是自己的局域网地址；
  那一档的 `srflx` 与 host 候选等价，跨网才会拿到真正的映射。

## 7. 与既有通道的关系

- **信令走既有 E2EE 通道**（`p2p.negotiate`），不给 `relay/` 加任何新路由：
  中转仍然只转发与记账，看不到候选地址与 `punchKey`。
- 打通之后 `ChannelTransport` 的语义不变（`connect()` 一个流、`send(line)`、`close()`），
  所以 `sync_client` 的状态机一行不用改 —— 水位续接靠它本来就在做的 `sync.hello`。
- **回落优先级不变**：局域网直连 > P2P > 中转。P2P 失败不打断业务，留在中转；
  同一次网络环境内不再后台反复重试。手机连接方式页显示最近失败原因，并提供「重试 P2P」；
  用户重试会重置本网络周期的尝试门闩，不断开当前中转业务连接。
- **换腿的接口形状**：`EndpointTransport.adopt(ChannelTransport)` —— 打通的通道被当成
  "下一轮拨号的结果"，于是复用连接层已有的"关旧 → `connect()` → 重新握手 → `sync.hello`
  带水位续接"语义，**连接状态机不开第二个入口**。打洞在交出之前完成（失败时旧腿还在）。
- **触发时机只有一处**：`data/p2p_trigger.dart` 的 `shouldTryP2pUpgrade` ——
  进服务态 + 此刻是中转 + 电脑报 `caps.p2p` + 策略 `auto` + 这一网络周期没试过，
  五条同时成立才自动试一次；手机策略切到 `auto` 时如果当前已经经中转服务，会立即补判。
  普通 P2P 数据面换腿失败不会清尝试门闩，避免同一网络后台循环；新连接周期或用户点重试才作废。
- 老版本兼容：老 `relay` 没有 STUN（回落公共 STUN）、老 `connector` 没有 `caps.p2p`
  （手机不发 negotiate）、老 `app` 不发 negotiate —— 三种情况都照常走局域网 + 中转。

## 8. 边界（不做的事）

- **不做 TURN 分配**：打不通就留在中转，中转本来就是兜底，不需要第三档。
- **不做拥塞控制**：只有接收窗口背压，没有 AIMD。业务帧是 JSON 行，不是大文件流；
  真到了满窗，表现是"发送方排队"，而不是"越丢越发"。
- **不做多路复用**：一次打洞一条 socket、一个 `connId`。两条腿（局域网 / 中转）本来就各有各的。
- **不做移动端后台保活**：UDP 的 20s 保活只在前台维持；退后台按既有策略断开
  （见 `memory/archive/2026-12-legacy-notes/proposed/2026-12-08-p2p-direct-and-connection-redesign.md` 的代价一节）。
