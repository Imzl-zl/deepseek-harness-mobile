# Agent Note: 纯代码 UDP P2P 内核 —— 自己写可靠 UDP，不引 WebRTC 也不引 coturn

Status: implemented
Date: 2026-12-08

## Problem

跨网时手机与电脑之间的**每一帧**都经华为云中转（`115.175.66.247`，2 核 2G）。
对话流、文件预览、大 diff、图片附件全走那条小水管，而两端明明常常可以直连
（同一 WiFi、IPv6、或 IPv4 打洞成功）。

要让"直连"在真实网络里成立，要解决三件互相独立的事：

1. **知道自己在外面的样子**（NAT 映射）：只能问第三方 → 需要 STUN；
2. **同时打洞**：IPv6 有状态防火墙与多数 NAT 只放行"先出后进"，一端等另一端必然死锁；
3. **在一张会丢包、会乱序、会重复的 UDP 上搬"行"**：业务层要的是完整有序的文本行，
   而 UDP 什么也不保证。

前两件有成熟的通用答案（WEBRTC / ICE），第三件也有（SCTP / KCP / QUIC）。
但每一个现成答案都要求我们接受它的一整套语义与依赖，而我们的需求只有一个：
**把 JSON 行从一头搬到另一头，8 MiB 一帧，两端都是我们自己的代码。**

## Decision

**两端各写一份 ~1000 行的最小内核：STUN 客户端 + 同时打洞 + 分片 ARQ，零原生依赖。**

准入门槛（可机械判定）：

1. **协议先定、字节先钉**：`docs/subsystems/p2p-direct.md` 是线级规范；
   `protocol/p2p-vectors.json` 由 `protocol/tools/gen-p2p-vectors.mjs` 用 **node:crypto**
   机生成，`protocol/verify-p2p-vectors.mjs` 重算比对（**42 项**），两端实现各跑同一批
   （`connector/tests/p2p-vectors.test.ts` 与 `app/test/p2p_vectors_test.dart` 的断言数必须相等）。
2. **包长硬上限 1200 字节**：低于 IPv4/IPv6 的最小路径 MTU 1280，所以**不做路径 MTU 探测**。
   单片业务载荷 1140（12 头 + 17 内层 + 1140 + 16 tag = 1185）。
3. **`pktSeq` 就是 AEAD nonce 的中间 4 字节**（`connId‖pktSeq‖0`）：唯一性由"每次会话新
   `connId` + 每方向一把密钥 + 序号不重用"三者共同保证。**重传必须重新封包** ——
   把旧密文再发一遍就是 nonce 重用，那是 AEAD 的致命用法。
4. **打洞包不加密但认证**：`HMAC-SHA256(kPunch, 头‖challenge‖ts)`，固定 60 字节。
    打洞阶段还没确认对端是那个人（对称 NAT 会换端口），用 AEAD 会在"地址还没验证"时
   先要求 nonce 纪律；HMAC 足够挡伪造，且解析没有歧义。**认证不过的包一律静默丢弃**。
5. **同时发包**：两端各向对方每个候选发 PUNCH，间隔 200ms、总共 3s。
    收到合法 PUNCH 就**学习真实来源地址**并回 ACK（可处理已送达包的来源端口与公布候选不同），
    收到回显自己 challenge 的 ACK 即锁定。IPv6 那条腿**不用 STUN**：家宽的 GUA 是本地就知道的地址。
6. **背压语义只有一句**：`send()` 返回 `false` 只表示"这一行没被接手"（待发队列超过 9 MiB
   硬上限，或通道已关）；`true` 表示"一定会发完"（窗口满时排在内部队列）。
   9 MiB 这个数**必须大于单帧上限 8 MiB**，否则最大的合法帧永远进不了队列。
7. **时间全部可注入**：RTO 200ms→3s 指数退避、快速重传（3 次重复 ACK）、20s 保活、
   60s 半开，都走 `ArqClock`。丢包/乱序/重复/半开用内存 socket + 假时钟在单测里精确构造。

## Alternatives considered

1. **`flutter_webrtc` + `werift`（标准 DataChannel）**
   - 最强的理由：协议标准，ICE / DTLS / SCTP 全都现成，NAT 穿透率最高。
   - 为何被否：`flutter_webrtc` 绑的是完整 Google `libwebrtc`（含整套音视频编解码器），
     会让 27.5 MiB 的单 ABI APK 再涨 15–25 MiB，且鸿蒙移植基本无路；而我们要搬的只有 JSON 行。
     为一个"搬行"的需求引入音视频引擎，代价与收益差三个数量级。

2. **引一个现成的可靠 UDP 库（KCP / QUIC 实现）**
   - 最强的理由：重传、拥塞控制、多路复用都省了自己写，而且经过大规模验证。
   - 为何被否：① 跨端必须是**同一套字节**，而 KCP 的 TS 与 Dart 实现分属两个社区，
     版本与默认参数都不保证一致；② 它们带的拥塞控制 / 多路复用 / 连接迁移语义我们不用，
     不用又不能不接受（参数与状态机会互相影响）；③ 出问题时是"库里的行为"还是"我们的用法"，
     在没有作者支持的情况下几乎无法判定。自写的 300 行 ARQ 至少每一行都有单测钉着。

3. **不做分片，把单帧限制在 1140 字节内**
   - 最强的理由：实现最简单，ARQ 只需要"重传整包"，没有重组与窗口。
   - 为何被否：业务层单帧上限是 8 MiB（`frameLimitBytes`），一张图片附件、一段大 diff
     都超了；限制成 1140 会让现有通道语义在这一条腿上突然不同 —— 而 `ChannelTransport`
     的契约是"行"，不是"小行"。

4. **让中转顺带做 TURN（对称 NAT 的兜底）**
   - 最强的理由：对称 NAT 打洞永远打不通，TURN 是唯一真解，而我们已经有一台服务器。
   - 为何被否：**兜底已经存在** —— 打不通就留在中转的数据通道，零中断。
     TURN 只是把"经中转"换一种协议再实现一遍，多一份分配状态机、多一段端口与带宽预算，
      而 2 核 2G 的机器上并不便宜。

5. **把 P2P 信令做成 `relay/` 的新 HTTP/WS 路由**
   - 最强的理由：不用先建数据通道就能换候选，冷启动更快。
   - 为何被否：会把明文候选地址与拓扑暴露给中转层（中转只该转发与记账），
     而且老的中转部署必须升级才能用 P2P。走既有 E2EE 通道的 `p2p.negotiate` 零信任、天然兼容。

## Consequences

- 收益：跨网常态流量可以绕开中转（打通后中转只剩控制面），2 核 2G 能撑更多并发；
  IPv6 双端同时发包穿有状态防火墙，IPv4 打洞靠学习真实来源穿对称 NAT。
- 收益：零原生依赖 —— 电脑侧仍是一个纯 JS 通用 npm 包（`node:dgram` / `node:crypto`），
  手机侧仍是轻量 APK（只多一个 `RawDatagramSocket` 薄封装）。
- 代价：**自己维护 ~1000 行/端**的协议代码。压住它的手段是三条：跨端字节向量（42 项）、
  内存 socket 上的丢包/乱序/重复/半开场景测试、"非法包一律静默丢弃"的用例。
  这些都不是真机试出来的。
- 代价：**没有拥塞控制**。只有接收窗口背压（256 片）。业务是 JSON 行不是大文件流，
  真到满窗的表现是"发送方排队"；但一条 8 MiB 的帧在慢链路上会把 RTT 打满，
  用户看到的是"这一条消息慢"，而不是"整个连接卡住"。
- 代价：**20s 保活与 60s 半开**是移动网络 NAT 的经验值，不是测量值。NAT 映射 15–60s
  失效是常见区间，取 20s 有保守余量；半开 60s 意味着"拔网线后最多 60s 才判定断开"，
  在那之前上层看到的仍是"连着但没数据"。前端有 `sync_client` 自己的心跳与退避，
  两层判据并存是刻意的（UDP 这层只看"对端还在不在"）。
- 代价：**退后台不保活**（按既有前后台策略断开）。P2P 只在 App 前台维持；
  后台通知走已有的推送通道，不走这条腿。
- 代价：**打洞失败不重试**（同一次网络环境内）。反复打洞只是白发 UDP 包；
  换网或用户点「重试 P2P」才重置。界面记录打洞器能观察到的 `timeout` / `stun_failed`，
  或协商层明确返回的拒绝原因；不从超时伪造 NAT / 防火墙结论，界面显示"当前是 中转"，不伪装直连。

## 代码入口回指

- `docs/subsystems/p2p-direct.md` —— 线级规范（包格式、派生、打洞、ARQ）。
- `protocol/tools/p2p-core.mjs` + `protocol/tools/gen-p2p-vectors.mjs` + `protocol/verify-p2p-vectors.mjs` —— 参考实现与向量。
- `connector/src/transport/p2p/codec.ts` —— 字节层（包头 / 内层 / 派生 / 封解 / 打洞包）。
- `connector/src/transport/p2p/udp-arq.ts` —— 可靠层；`MAX_PENDING_BYTES` 的上限说明在那里。
- `connector/src/transport/p2p/puncher.ts` —— 同时打洞与"学习真实来源"。
- `connector/src/transport/p2p/udp-socket.ts` —— 唯一的 `node:dgram`。
- `connector/src/transport/p2p/p2p-manager.ts` —— 唯一装配点（`asDialSocket` 把 ARQ 适配成连接层的 `DialSocket`）。
- 手机侧对应 `app/lib/core/p2p/*` 与 `app/lib/platform/udp_socket_io.dart`。
- 总方案：`memory/archive/2026-12-legacy-notes/proposed/2026-12-08-p2p-direct-and-connection-redesign.md` 阶段 3。

## 事实边界补记

关于“学习真实来源地址”与 NAT 可达范围，以及失败原因能否只凭超时准确归因，见
[ADR-0421](0421-pairing-ledger-and-p2p-feedback.md)。本篇保留当时的设计结论；
后续实现与产品文案不得把该结论扩写成“所有对称 NAT 都能穿透”或“超时等于某类 NAT”。

## 迁移关系

- 本条只重估了 [ADR-0350 不提供 frp](0350-no-frp-tunnel.md) 中 Alternative #3 的成本判断；frp 方案仍被拒绝。
