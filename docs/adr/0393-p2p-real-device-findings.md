# 真机把 P2P 的三处缺陷照出来了（发包地址形式 / STUN 域名 / 触发时机）

Status: implemented

- 日期：2026-12-08
- 状态：implemented
- 相关：`docs/subsystems/p2p-direct.md`、`docs/adr/0394-p2p-udp-kernel.md`、`docs/adr/0395-p2p-upgrade-seam.md`

## Problem

P2P 在单测与内存 socket 上全绿（connector 988 / app 2078 / 向量 42），
但第一次上真机时的现象是**彻底静默**：设备行一直显示"中转"，两端一条日志都没有。
分三轮定位，找到三处彼此独立的缺陷，任何一处都足以让"打洞"永远不通：

1. **双栈 `udp6` socket 发纯 IPv4 字面量失败**。`libuv` 的 `AF_INET6` handle 不收
   `AF_INET` 地址，`dgram` 回调 `EINVAL send EINVAL`；而**收方向一切正常**（内核本来
   就把 IPv4 对端呈现成 `::ffff:a.b.c.d`，我们还在 `normalizePeerAddress` 里把它还原）。
   于是"手机发的包电脑收到了、电脑回的包手机一个没收到"，
   打洞器的报错是"一个对方的认证包都没收到"——把方向指反了。
   最小复现：同一 socket 发 `192.168.110.30` → `EINVAL`，发 `::ffff:192.168.110.30` → 成功。
2. **STUN 服务器写的是域名**（`stun.miwifi.com:3478`），而 `UdpSocketPort.sendP2p`
   只收 IP 字面量 —— 第一发就抛 `P2P 目标必须是 IP 字面量`，整条链在**取映射**这步死掉。
3. **触发点看的是一个还没到的能力位**。`AppModel` 只在 `serving` 那一次判
   `shouldTryP2pUpgrade`，而 `caps.p2p` 随 `repo.info` 到达，比 `serving` 晚；
   于是 `_p2pAvailable == false` → 跳过，而此后没有新的状态迁移来重试 ⇒ 永不触发。

外加一条**放大器**：手机侧这条链一行日志都没有。上面三处的症状全都长成
"没打通"，与"根本没跑"无法区分 —— 这也是排查花了三轮的直接原因。

## Decision

- **发包地址形式收口在 socket 缝**：`udp-socket.ts` 在 `send()` 里对双栈 socket 把
  IPv4 目标改写成 `::ffff:` 形式（`sendHostFor`）。理由是**每个发送方都经过这一个入口**
  （打洞器 / ARQ / STUN 客户端），在 puncher 或 ARQ 里各写一遍就是三份真相。
  绑定族从 `socket.address().family` 读，不靠"我们请求了 `::`"猜——回落到 `0.0.0.0` 的分支必须也正确。
- **域名解析做成注入的缝**：`queryStun` 新增可选 `resolve`（`P2pHostResolver`），
  装配层传 `resolveUdpHost`（`InternetAddress.lookup`，只在 `platform/`）。
  协议层因此保持"只认 IP"、可单测；平台层才碰 `dart:io`。
- **触发点加在"能力位到货"处**，而不是把 `serving` 的判定挪后：
  `refreshRepoInfo` 完成时若仍在 `serving` 就再判一次。
  不变式是"能力位到货时判一次"，不是"假定 caps 一定先到"。
- **P2P 这条链必须留 `[p2p]` 日志**（候选数/协商结果/打洞结果/换腿或留下的原因），
  与既有的 `[dial]` / `[pair]` 同一风格：它跑在后台，没有界面可看。

## Alternatives

- 在 puncher/ARQ 各自的 `send` 前做地址改写 —— 三个发送方三份规则，漏一个就是同样的
  静默失败；且 ARQ 的重传路径最容易漏。
- 把 socket 绑到 `0.0.0.0`（纯 IPv4）绕开问题 —— 放弃 IPv6 那条腿，而在 CGNAT 环境下
  IPv6 恰恰是成功率最高的一条（`p2p-direct.md` §1）。
- 在协调器里先 `InternetAddress.lookup` 再调 `queryStun` —— 让 `core/` 依赖 DNS 语义，
  单测就得桩住平台；缝放在解析边界更小。
- 让触发点改成"每个状态回调都判一次" —— 会把"一次网络环境只试一次"变成高频试探，
  正撞上 `AppModel` 里 `_p2pAttempted` 的本意。

## Consequences

**真机实测证据（同一 WiFi，直连监听绑到 `192.168.2.41` 以强制走中转）**：

- 手机：`[dial] relay … 通` → `[p2p] 触发一次升级尝试` → `候选：host=1 srflx=1` →
  `negotiate ok peer=3` → `打洞成功 → 192.168.110.81:<port>` → `换腿`；
- 电脑：设备行 `transportKind` 由 `relay` 变 `p2p`，连续采样稳定；
- 手机连接卡：**「当前连接：P2P 直连」**；
- 中转：数据通道由 P2P 取代（控制面仍在中转上）。

**仍然没验到的**：跨 NAT。这次两端在同一 WiFi，且 STUN 跑在本机中转上，所以手机拿到的
`srflx` 其实是它的局域网地址——这一轮证明的是"协商/打洞/换腿/回落"整条链在真机上跑通，
**不是**"CGNAT 后面也能直连"。跨网要真验，需要第二条独立网络（本机 SIM 无服务）。

**已知风险（未处理）**：`adopt` 之后若 P2P 数据面握手失败，会退回中转 → `closed` 重置
`_p2pAttempted` → 再次打洞，形成约 3.5s 一轮的重试。本次修复后打洞成功、循环消失，
但"数据面坏而打洞成功"的组合仍会复现这个循环，值得下一轮用"同一环境只试一次"的更强判据收掉。

## 第四处：换腿之后的 3.2 秒循环（同日修复）

打到通之后还有第二个坑：**每 3.2 秒再打一轮**。日志是
`打洞成功 → 换腿 → 0.25s 后"当前走中转" → 再打洞`，设备行在 `p2p ↔ offline` 之间跳。

根因不在传输层（`connect()` 确实走了 `adopted=true`，日志可见），而在**触发判据读了份
过期的端点副本**：`shouldTryP2pUpgrade` 只判 `activeEndpoint?.kind == relay`，
而 P2P 没有 `Endpoint` —— 换腿走的是"关旧 → `connect()` → 重连"，不产生新端点，
那份副本还停在旧的中转端点上。于是"已经在 P2P 上"被判成"要走中转"。

修法：把**传输层报的事实**补进判据 —— 新增 `onP2p`（`AppModel._onP2p`，来源是
`EndpointTransport.onP2p`），为真就直接不试。没有选"清掉 `activeEndpoint` 副本"：
那份副本要给界面显示，清掉会让状态条空一下；而"已经在这条腿上了"本来就是判据该显式
表达的一条事实，不是某个副本的副作用。

真机复验：一次 `换腿` 后不再复打，`transportKind` 连续采样稳定 `p2p`；
关 WiFi 8 秒再开回来，手机唤醒后自动回到 `p2p`（期间手机进入 Doze 会暂停重连，
这是 Android 行为，不是我们的逻辑）。
