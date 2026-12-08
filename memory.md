# dsh-mobile 项目状态

> 覆盖快照；正式契约在 `docs/`，因果在 `.agents/notes/`，稳定命令在 `tools.md`。

## 现在（2026-12-08 · 连接收口 + P2P 内核落地，阶段 4 未完）

- **连接模式是唯一开关**（阶段 1，两侧都已落地）：`connectionMode`（`auto` / `lan` / `relay`）
  决定"这台电脑用哪几条路"，`listensDirect()` / `dialsRelay()` 是唯一判据；面板收成
  「概览 / 连接设置」两页，通道启停从面板撤出（`/transport` 只留读面作诊断）。
  手机侧删掉重复连接入口与端点管理卡（`settings_page.dart` 1334 → 871 行），
  「连接方式」页成为全 App 唯一入口。见 `implemented/2026-12-08-connection-mode-is-the-only-switch.md`。
- **配对页自动择优**：扫完码探到第一条可用路（策略内、局域网优先）就自动选定，三张诊断卡
  折成确认卡下方一行「通过 局域网直连 配对 · 切换路径 ⌄」；一条都没通/策略冲突才展开。
  承诺（`PairingOfferRoutes`）与实测（`PairingRoutePicker`）仍是两块。
- **中转内置 STUN 已上线**（`relay/src/stun.ts`，RFC 5389 子集，应答恒 32/44 字节、按来源 IP
  令牌桶）：`115.175.66.247` 上容器 `healthy`、日志有 `STUN 已监听 udp://:::3478`、
  宿主 `ss -lunp` 有 `3478`。**但外部打不进** —— 本机向 `115.175.66.247:3478` 发 Binding
  Request 无应答，而同一发法向 `stun.miwifi.com` 有应答（对照实验），所以缺口是
  **华为云安全组入方向 UDP 3478 未放行**，只能由账号持有人在控制台改。未放行期间
  客户端必须回落公共 STUN（`p2p-direct.md` §2 的硬要求）。见 `implemented/2026-12-08-relay-builtin-stun.md`。
- **纯代码 UDP P2P 内核两侧都已落地**（阶段 3）：线级规范 `docs/subsystems/p2p-direct.md`
  （12B 明文头作 AAD、17B 内层帧头、单片 1140、单包 ≤1200B、`punchKey` → 三把密钥、
  同时打洞、ARQ 确认/重传/保活）；跨端向量 `protocol/p2p-vectors.json` **42 项**由
  `node:crypto` 机生成，`connector/tests/p2p-vectors.test.ts` 与 `app/test/p2p_vectors_test.dart`
  逐字节复现。电脑侧 `connector/src/transport/p2p/*`（6 个模块，`node:dgram` 只在
  `udp-socket.ts`）；手机侧 `app/lib/core/p2p/*`（8 个文件，零 `dart:io`）+ 两种 socket 实现。
  取舍见 `implemented/2026-12-08-p2p-udp-kernel.md`。
- **阶段 4 已落了电脑侧 + 手机侧的"准备段"**：`enableP2p` 配置 + `caps.p2p` + `p2p.negotiate`
  （方法面 57，金样已收）+ 协商器（**先回候选、再后台打洞**，只保留最后一次尝试）
  + `answerPunches`（连上之后仍应答打洞包，否则先通的一端收摊、另一端永远等不到 ACK）；
  手机侧 `wire/rpc/p2p.dart`（`ip`↔`host` 只在 wire 换）+ `RepoInfo.p2pAvailable`
  + `EndpointTransport.adopt()`（换腿缝：P2P 打通后当"下一轮拨号的结果"，复用
  "关旧 → connect → 重新握手 → `sync.hello` 水位续接"）+ `data/p2p_coordinator.dart`
  （开 socket → 收候选 → 协商 → **先打洞** → 交出已打通的 `UdpTransport`）。
  **触发与换腿都接上了**：`AppModel` 在进服务态时按
  `data/p2p_trigger.dart` 的五条判据（serving + 走中转 + `caps.p2p` + 策略 auto +
  本周期没试过）调一次协调器；打通就 `EndpointTransport.adopt` + 一次正常重连
  （关旧、握手、水位续接全走既有语义）。
  **还差最后一截**：面板上的 `enableP2p` 勾选（配置字段与判据都有，只差那一格表单）——
  在那之前关掉 P2P 只能改配置文件。电脑侧的 `transportKind` 已接（管理面设备行显示
  「已连接 · P2P · 前台」），但**真值要等真机打通一次**。

## 本轮验证（都是实跑数字）

- connector：`tsc` 0 错、`build` ok、`pnpm test` **985/985**。
- app：`dart analyze --fatal-infos` 0、`dart format` 0 changed、`flutter test` **2076/2076**。
- 协议：fixtures **454** / loopback **26** / 向量 **49** / P2P 向量 **42**。
- 边界 `verify-platform-boundary` **1047**、尺寸棘轮 PASS、
  `verify-rpc-single-caller` PASS、图标 PASS、工具路径 PASS。

## 未做与已知缺口

- **阶段 4 余项**：手机侧 `p2p.negotiate` 调用与无感切流；`transportKind: 'lan'|'p2p'|'relay'`
  的只读可观测性（`presence.ts` / `admin/routes.ts` / `client.js` 设备行 / 手机连接卡）；
  面板上的「跨网优先尝试 P2P」勾选（配置字段已有、UI 未接）；`wire-shapes.json` 里
  `p2p.negotiate` 的金样。**这四项要在同一个轮次里做**：它们只在真打通过一次之后才有真值可报。
- **真机四场景未验**：同 WiFi 命中局域网 / 4G↔家宽升至 P2P / 防火墙禁 UDP 静默留在中转 /
  中途换网不断流。前面所有 P2P 证据都来自内存 socket 与假时钟，不是真 NAT。
- **STUN 的限流参数是估的**（60 突发 / 30 每秒，按"一户人家一个公网 IP"）：同一出口后面
  很多台设备同时配配对可能撞桶顶，表现与"端口没放行"一样（都是无应答）。
- **ARQ 没有拥塞控制**，只有接收窗口背压（256 片）；半开判定 60s；P2P 只在 App 前台保活。
- 手机侧失败分类只产出 `timeout` / `stun_failed` 两档（`symmetric_both` / `udp_blocked`
  需要两端 NAT 证据，留给协调层，不凭空猜）。

## 下一步

先做阶段 4 余项（手机侧调用 + 切流 + `transportKind` + 面板勾选），再约真机四场景；
在那之前不要对外宣称"跨网直连可用"。同时请账号持有人去华为云控制台放行 `UDP 3478`，
放行后用 `tools.md` 的 §6.9 那条 node 一发法从外网验证（本机实测判据：32 字节、类型 `101`）。
