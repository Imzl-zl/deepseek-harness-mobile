# Agent Note: 基于现有中转的纯代码 UDP P2P 打洞直连 + 连接配置与界面统一收口

Status: proposed（**P2P 部分 0 行代码**；阶段 1 已落地，见 `implemented/2026-12-08-connection-mode-is-the-only-switch.md`）

> 进度（2026-12-08）：
> - **阶段 1 电脑侧 ✅**：`connectionMode` 单一开关、面板双页、运行时启停撤出、通道只读。connector tsc/build 通过，**956/956** 测试绿。
> - **阶段 1 手机侧 ✅**：设置页去掉重复连接入口与端点管理卡（1334 → 871 行）、「连接方式」页补页顶当前连接块成为唯一入口、尺寸预算 1350 → 900；`flutter test` **2027/2027**。
> - **阶段 1 余项 ✅**：配对页探到第一条可用路即自动择优（策略内、局域网优先），三块折成确认卡下方一行摘要「通过 局域网直连 配对 · 切换路径 ⌄」，一条都没通/策略冲突才展开。
> - **阶段 2 ✅**：`relay/src/stun.ts`（RFC 5389 子集，应答恒 32/44 字节、按来源 IP 令牌桶）、`stunPort` + `RELAY_STUN_PORT`、compose `3478/udp`、12 条单测（含 RFC 5769 字节向量）。**服务器侧已上线**（容器 healthy、`:::3478` 在听）；**外部打不进 = 华为云安全组未放行 UDP 3478**（本机对照实验：同一发法对 `stun.miwifi.com` 有应答、对 `115.175.66.247` 无）。取舍见 `implemented/2026-12-08-relay-builtin-stun.md`。
> - **阶段 3 ✅（两侧）**：`docs/subsystems/p2p-direct.md` 线级规范；`protocol/p2p-vectors.json` **42 项**跨端向量（`node:crypto` 机生成）；电脑侧 `connector/src/transport/p2p/*`、手机侧 `app/lib/core/p2p/*` + `platform/udp_socket_{io,memory}.dart`，两端各自复现同一批字节。取舍见 `implemented/2026-12-08-p2p-udp-kernel.md`。
> - **阶段 4 ✅（代码齐）**：电脑侧 `enableP2p` + `caps.p2p` + `p2p.negotiate`（方法面 57，金样已收）+ 协商器 + 连上后仍应答 PUNCH + `transportKind` 只读可观测性（设备行显示「已连接 · P2P · 前台」）+ 面板勾选；手机侧 `wire/rpc/p2p.dart` + `p2pAvailable` + `EndpointTransport.adopt` + `data/p2p_coordinator.dart` + 五条触发判据 + 连接卡「P2P 直连」。**剩下的只有真机验收**（同 WiFi / 4G↔家宽 / 禁 UDP / 换网四场景）与华为云安全组放行 `UDP 3478`。
> - 范围修正：`enableP2p` / `stunServers` **不随阶段 1 落**（它们此刻没有任何消费者，一个只进手机端通用表单的 `.volatile()` 字段就是假旋钮，见 `implemented/2026-10-29-drop-inert-device-limit.md`）。它们随阶段 2 / 4 各自有读取方时再加。

> 说明：本方案落地后将部分取代 `.agents/notes/rejected/2026-11-10-no-frp-tunnel.md` 的 Alternatives #3（当时按"重造一套中继 + 从零写全套 ICE"估算，未利用现有 `relay/` 兼做信令与兜底），并取代 `.agents/notes/implemented/2026-11-13-connection-route-model.md` 与 `2026-11-17-pairing-route-choice-on-phone.md` 中关于桌面双开关与配对页默认展开三卡的界面安排。旧篇待实际落地时再按契约标注取代并移入 `archived/`，当前不改旧篇。

---

## Problem

当前连接体系同时存在两个叠加痛点：

1. **连接配置经过多轮补丁后出现多处重复、语义打架和主次倒挂**：
   - **桌面面板（`connector/client.js`）**：
     - 「连接」卡的 `listenPort` + `☑ 停用直连`（改持久配置、需点保存，`client.js:1016-1042`）与「通道与地址」卡的 `直连监听 [启动/停止]` / `中转拨号 [启动/停止]` + `全部启动/全部停止`（运行时临时启停、重启恢复，`client.js:1706-1741`）**两套开关控制同一条通道**。
     - 弹框打开首屏堆满底层运维项（`本机标识`、中转配置、用 `wss://` 时仍占两行的 `允许公网明文` 提示、`上报给手机的地址` 自动/手动/隐藏/折叠四套列表），真正高频的 **「配对新手机」二维码被挤到最底部**（`client.js:2048`）。
   - **手机端（`app/lib/ui/`）**：
     - 设置页同时有 **4 处** 连接入口/展示：页顶 `ConnectionSummaryBlock`（点它进连接方式页、`settings_page.dart:136-147`）、通用组里重复的 `连接方式` 行（进同一页、`:265-270`）、中段整块 `可用地址` 管理卡片（拖拽排序 + 点行设首选 + 点 `⋯` 才立即连接/删除 + `已删除端点` 回收站、`:349-365,1109-1290`）、底部重复的 `连接状态` 行（`:382-387`）。
     - 同一份「可用地址」在 `connection_mode_page.dart` 点一下是**立即连接**，在 `settings_page.dart` 点一下却是**设为首选（不连）**，心智分裂。
     - 配对页（`pairing_routes_panel.dart`）把"码里承诺了什么 / 实测详情 / 手选一条"三张诊断卡默认全展开，普通用户每次扫码都要做一道选择题。
2. **跨网场景全部流量经由中转服务器**：
   - 手机切 4G/5G 或在外网时，所有业务数据（对话流、文件预览、大 diff、图片附件）都必须经过华为云中转服务器（`115.175.66.247`，2 核 2G，`/opt/dsh-mobile/relay` 跑 `relay + caddy`），增加服务器带宽压力、小水管/海外自建中转延迟偏高。
   - 现有 `docs/cookbook/direct-p2p.md` 只给 Tailscale（需两端另装 App、国内控制面/DERP 不稳）和公网 IPv6（需手动在路由器开入站防火墙、前缀重拨失效），均无法做到开箱即用的跨网直连。

---

## Decision

**两件事同一套模型一次收口**：
1. **以「统一三档连接模式 + 折叠高级项」重写桌面与手机的连接配置面，消除全部重复入口与冲突开关**；
2. **在现有 `relay/` 基础上增加纯 Node + 纯 Dart 的双栈 UDP P2P 打洞直连**（复用已有 `relay/` 做 E2EE 通道内信令与失败兜底，仅在 `relay/` 内置 ~100 行轻量 UDP STUN，**零原生 C++ 依赖、零新增容器、包体积几乎零增长**）。

### 核心流转模型（三层全自动）

```text
手机发起连接
  ├─ 第 1 层：局域网直连（ws://LAN:8790）
  │    └─ 同一 WiFi 下毫秒级直通，不碰中转
  ├─ 第 2 层：中转秒连（wss://relay）→ ~200ms 先进入可用状态（零冷启动等待）
  │    └─ 策略=auto 且电脑允许 P2P 时，在已有 E2EE 通道内发 p2p.negotiate：
  │         双端绑定 UDP socket → STUN 拿 IPv4 公网映射 + 采集本地 IPv6 GUA/LAN →
  │         交换候选与临时 32B 打洞密钥 → 双端同时发 HMAC 认证 UDP 打洞包（总预算 ≤3s）
  │         ├─ 成功 → 启 AEAD 加密可靠 UDP 传输 → 无感切换 ChannelTransport + 水位增量续接
  │         │         → 关闭中转数据通道（中转流量归零；电脑保留极轻控制面）
  │         └─ 失败（双对称 NAT / 企业网封 UDP）→ 静默留在中转，零中断，如实记原因
  └─ 网络切换（WiFi ↔ 5G）或 UDP 半开断线
       └─ 立刻回落局域网/中转重连，连上后按同样流程后台重升 P2P
```

### 准入门槛（可机械判定）

1. **连接配置单一真值**：
   - 电脑侧只有一个持久化模式字段 `connectionMode: 'auto' | 'lan' | 'relay'` + `enableP2p: boolean`（旧 `listenPort: 0` 迁移映射到 `'relay'`）；桌面面板**不存在**与配置独立的运行时通道启停按钮。
   - 手机设置页**只有 1 个连接入口**（页顶连接状态卡片 → 唯一「连接管理」页），`settings_page.dart` 中不再有重复的 `连接方式` 行、端点拖拽排序、`preferEndpoint` 与 `hiddenEndpointIds` 回收站界面。
2. **零原生依赖与跨端边界**：
   - `connector/package.json` 不新增任何 C++/N-API 原生依赖（只用 Node 内置 `node:dgram` / `node:crypto`）；
   - `app/pubspec.yaml` 不引入 `flutter_webrtc` 等原生音视频重包；P2P 协议/STUN/ARQ 纯逻辑全部落在 `app/lib/core/p2p/`，仅薄 socket 封装落在 `app/lib/platform/udp_socket_io.dart`，`node app/tools/verify-platform-boundary.mjs` 必须全绿；
   - `node app/tools/verify-size.mjs` 必须全绿（`settings_page.dart` 行数预算同步向下收紧；新增 P2P 逻辑按职责拆分独立文件，不往 `app_model.dart` / `sync_client_impl.dart` 堆代码）。
3. **跨端协议向量与向后兼容**：
   - `protocol/p2p-vectors.json` 与 `protocol/verify-p2p-vectors.mjs` 钉住 STUN 编解码、打洞 HMAC、UDP AEAD 封包/解包、ARQ 帧头编解码；`connector/tests/` 与 `app/test/` 跑同一批向量且断言数一致；
   - 新旧混跑兼容：老 `relay`（无 STUN 端口）、老 `connector`（无 `caps.p2p`）、老 `app`（不发 `p2p.negotiate`）均可照常走局域网 + 中转，不报错不回退失败。
4. **安全不变量**：
   - 任何未经 AEAD 认证的入站 UDP 包在进入 ARQ 状态机前必须静默丢弃（防公网扫描与伪造注入）；
   - `p2p.negotiate` 只在已完成 Ed25519+X25519 握手的 E2EE 业务通道内发送，中转服务器看不到候选地址与打洞密钥。
5. **可观测性真值**：
   - 电脑端设备列表与手机端连接卡片/管理页展示的实际链路标签（`局域网直连` / `P2P 直连` / `中转`）必须来自当前活连接的真实 transport 类型，不得按配置猜测；P2P 失败时如实记录可诊断原因。

---

## Alternatives considered

1. **直接复用或嵌入 CrossDesk 的 C++ MiniRTC（`libnice` + `usrsctp` + `openssl3`）+ 自建 Coturn**
   - 最强的理由：成熟 ICE/TURN 协议栈，NAT 穿透率高，且自带完整 DTLS/SCTP 与视频能力。
   - 为何被否：① **许可证冲突**：CrossDesk 为 `GPL-3.0-only`、MiniRTC 为 `LGPL-3.0-only`，不可直接并入 MIT 的 `connector/`；② **供应链与构建爆炸**：电脑侧 `connector` 会从 200 KB 纯 JS 通用 npm 包退化成 5 个 OS×CPU 架构原生二进制包（须处理 Electron Node ABI 与杀软误报），手机侧要在 Android NDK / iOS / 鸿蒙三端维护 Xmake+C++ 编译链；③ **运维翻倍**：现有华为云只有 2 核 2G 且已有 `relay/` 做兜底，另起 Coturn + 开放上千 UDP 端口完全多余。

2. **引入标准 WebRTC DataChannel（电脑 `werift` + 手机 `flutter_webrtc`）**
   - 最强的理由：协议完全标准，省去手写可靠 UDP 层，ICE 细节覆盖全。
   - 为何被否：`flutter_webrtc` 绑定完整 Google `libwebrtc`（含整套音视频编解码器），会让现有 27.5 MiB 的单 ABI APK 直接暴涨 15–25 MiB，且不利于后续鸿蒙移植；而我们只需要搬运 JSON 帧与图片，不需要音视频引擎。

3. **冷启动先做 P2P 打洞，打不通再连中转**
   - 最强的理由：打通时连首次握手的几 KB 都不经过中转。
   - 为何被否：跨网 P2P 本就必须先经中转信令交换候选；如果把 2–3 秒的 STUN + 打洞等待挡在进入会话之前，遇到双对称 NAT 或封 UDP 网络时，用户每次打开 App 都要干等 3 秒才开始连中转，体感明显变差。「先经中转 ~200ms 秒进 → 后台 1–3s 无感升 P2P」把延迟藏在后台，失败时零感知。

4. **把 P2P 信令做成 `relay/` 的独立 HTTP/WS 路由（类似 CrossDesk 信令服务）**
   - 最强的理由：不需要先建数据通道就能直接换候选。
   - 为何被否：① 会把明文候选地址、连接拓扑暴露给中转层，增加 `relay/` 的状态机、鉴权与限流面；② 老版本自建中转必须强制升级才能用 P2P。走已有 E2EE 通道的 `p2p.negotiate` 既零信任（中转盲转发）、又天然兼容所有现有 `relay/` 部署。

5. **保留现有桌面双开关与手机设置页的端点排序/回收站，仅在上面加一个 P2P 开关**
   - 最强的理由：改动面最小，不用迁移旧界面和旧测试。
   - 为何被否：现有配置面已经因为"能力开关 vs 持久配置""设置页端点表 vs 连接方式页地址表"多处打架让用户反复困惑；再叠一层 P2P 开关只会多出一组新的冲突状态（例如"关了中转但开了 P2P"）。必须先收口成单一模型再接 P2P。

---

## Consequences

- **收益**：
  - 桌面与手机的连接设置从多处重叠收窄为单一清晰的「自动 / 仅局域网 / 仅中转」模型，首屏直达扫码与设备状态，大幅降低认知与维护负担；
  - 跨网常态流量（尤其大文件预览、diff、图片上传）在打洞成功后直接手机 ⇄ 电脑直传，华为云中转只承担极轻的控制面、信令与兜底，2 核 2G 服务器可支撑数倍并发；
  - IPv6 双端同时发包穿透有状态防火墙，无需用户手动配置路由器规则，显著提升国内家宽 ↔ 4G/5G 场景直连成功率；
  - 零 C++ 原生依赖，继续保持 `connector` 纯 JS 通用包和 `app` 轻量 APK 体积。
- **代价与风险**：
  - **自维护轻量可靠 UDP 层（~400 行/端）**：需自己保证分片重组、丢包重传、乱序缓冲、背压与半开检测的正确性；必须用跨端向量 + 模拟丢包/乱序单测 + Node⇄Dart 真实 UDP 回环 e2e 严格兜底，不能靠肉眼验证；
  - **移动网络 NAT 保活与耗电**：UDP NAT 映射空闲 15–60s 即可能失效，需 20s 一次轻量保活包；**只在 App 前台或运行中前台服务保活期间维持 P2P**，退后台正常按既有策略断开（不常驻耗电）；
  - **并非 100% 穿透**：纯 IPv4 且双端均为对称 NAT、或企业防火墙彻底封禁出站 UDP 时，必然停留在中转兜底——界面必须诚实展示当前为「中转」及原因，绝不伪装直连；
  - **华为云部署需配合放行 1 个 UDP 端口**：需在华为云控制台安全组入方向放行 `3478/udp` 以启用自建内置 STUN（未放行前自动降级用国内公共 STUN，如 `stun.miwifi.com:3478` / `stun.qq.com:3478`）；
  - **协议方法表与金样同步更新**：新增 `p2p.negotiate` 方法与 `caps.p2p` 能力位，需同步更新 `wire-shapes.json`、`docs/subsystems/remote-channel.md` 及 `docs/subsystems/p2p-direct.md`。

---

## 详细设计规格

### 1. 连接配置与界面重整细则（阶段 1）

#### 1.1 电脑侧配置模型（`connector/src/config.ts`）

| 字段 | 类型 / 默认值 | 说明 |
|---|---|---|
| `connectionMode` | `'auto' \| 'lan' \| 'relay'`，默认 `'auto'` | **唯一连接模式真值**。`auto`=局域网监听 + 中转拨号；`lan`=仅局域网监听（停中转）；`relay`=仅中转拨号（停监听、关 P2P）。 |
| `enableP2p` | `boolean`，默认 `true` | 仅在 `connectionMode === 'auto'` 时生效；关闭则跨网强制留在中转，不影响局域网直连。 |
| `stunServers` | `string[]`，默认 `[]`（空 = 优先跟随中转主机 `:3478` + 内置公共 STUN 兜底） | 供高级排错自定义 STUN 地址（格式 `host:port`）。 |
| `listenPort` | `number`，默认 `8790`（范围 `1–65535`，保留 `0` 仅作旧配置兼容输入） | 仅决定监听端口号，不再兼职"停用直连开关"。读配置时若 `connectionMode` 未设置且 `listenPort === 0`，兼容映射为 `connectionMode = 'relay'`。 |

- **`connector/src/transport/rebuild.ts`**：`REBUILD_KEYS` 纳入 `connectionMode`（变更时同步调齐 `relay` 与 `direct` 两条通道启停，使运行态与配置态始终一致）。
- **`connector/src/admin/connection-card.ts`**：白名单扩为 `['connectionMode', 'enableP2p', 'relayUrl', 'allowInsecurePublic', 'listenPort', 'stunServers']`；删除界面上独立的运行时启停入口（`/transport` 读面仍保留用于诊断观测，但不再鼓励制造"配置开着、运行时关掉"的漂移态）。
- **`connector/src/presence.ts` & `admin/routes.ts`**：`LiveDeviceRecord` 与 `AdminDeviceRow` 新增只读字段 `transportKind?: 'lan' | 'p2p' | 'relay'`（由接管该设备的连接来源写入：`listener` → `'lan'`、`p2p` → `'p2p'`、`relay-link` → `'relay'`）。

#### 1.2 桌面弹框布局（`connector/client.js`）

```text
┌──────────────────────────────────────────────────────────┐
│ 手机连接                                        [关闭]   │
│ ● 就绪 · 局域网 + P2P + 中转 · 1 / 2 台在线               │
│ [ 概览 ]  [ 连接设置 ]                                   │
├──────────────────────────────────────────────────────────┤
│ 【概览 Tab】                                             │
│  ┌─ 扫码连接新手机 ───────────────────────────────────┐  │
│  │ 同一 WiFi 直连，跨网自动 P2P / 中转    [生成二维码] │  │
│  │ (展开二维码 240×240 + 倒计时 + 实际包含路径)        │  │
│  │ 还没装手机 App？[下载最新版]                        │  │
│  └────────────────────────────────────────────────────┘  │
│  ┌─ 已配对设备 (2) ────────────────────── [清空全部] ─┐  │
│  │ ☐ 我的小米   在线 · P2P直连   [停用] [删除]        │  │
│  │ ☐ 备用机     离线             [停用] [删除]        │  │
│  │ [展开已停用 (1)]                                   │  │
│  └────────────────────────────────────────────────────┘  │
│  v0.1.33 · [检查更新]                                    │
├──────────────────────────────────────────────────────────┤
│ 【连接设置 Tab】                           [保存配置]     │
│  连接模式：  (●) 自动（推荐）  ( ) 仅局域网  ( ) 仅中转   │
│              [✓] 跨网优先尝试 P2P 打洞直连（自动模式）    │
│  中转服务器：[ 内置中转 dsh.0t0.me ] [ 自定义 ]          │
│              (仅输入公网 ws:// 时才显示：☐ 允许公网明文) │
│  连接令牌：  [已设置]  [去控制台] [清除]                 │
│              [ 留空 = 不改                             ] │
│              本机标识：pc-xxxx  [复制]                   │
│  ▸ 高级网络设置（直连端口 8790 · STUN · 上报地址管理）   │
└──────────────────────────────────────────────────────────┘
```

#### 1.3 手机端界面收口（`app/lib/ui/`）

1. **`settings_page.dart`**：
   - 页顶保留 1 块 `ConnectionSummaryBlock`（展示电脑名 + 链路徽标 `局域网直连` / `P2P 直连` / `公网中转` + 延迟/回落原因 + 右侧重连图标），点击进入唯一「连接管理」页；
   - **删除**：通用组重复的 `连接方式` 行、整段 `_EndpointCard` / `_HiddenEndpoints` / `_AddEndpointButton`、以及「关于与连接」组重复的 `连接状态` 行（保留版本号、电脑 DSH 版本、设备短码）。
2. **唯一「连接管理」页（重构 `connection_mode_page.dart`）**：
   - **当前连接卡片**：链路徽标 + 对端地址 + RTT；当处于中转态且 `routePolicy == auto` 时，显示最近一次 P2P 探测结论（如 `P2P 未通：双方对称 NAT`）+ `[重试 P2P]` 按钮；
   - **连接模式（三选一）**：`自动（推荐）` / `仅局域网直连` / `仅中转`（映射已有 `RoutePolicy`，兼容旧 `device.route_policy` 键）；
   - **高级 · 自定义地址（默认折叠 `ExpansionTile` / 自定义折叠块）**：列出当前端点（点击直接临时切换）、`+ 手动添加地址`（Tailscale / IPv6 / 反代 `wss://`）、仅允许删除手动添加的地址。
   - **明确砍掉的概念**：不再提供端点拖拽排序、`preferEndpoint`（设首选）与自报端点回收站 UI（底层 `EndpointBook` 仍保持 `dialOrder` 局域网并发竞速与自动收敛）。
3. **配对页（`pairing_page.dart` + `pairing_routes_panel.dart`）**：
   - 扫完二维码后照旧并发探测局域网与中转，按策略自动预选最快通的路径，直接呈现主确认卡「确认并配对」；
   - 将原三张路由诊断卡折叠为确认卡下方的一行可展开摘要（`通过 局域网直连 配对 · 切换路径 ⌄`）；仅当探测全失败、策略冲突或用户主动点击展开时才展示逐路详情与手动切换。

---

### 2. 服务端内置 STUN 设计（阶段 2，`relay/`）

1. **新增 `relay/src/stun.ts`**（零外部依赖，纯 `node:dgram`）：
   - 实现 RFC 5389 最小子集：只响应 `Binding Request (0x0001)` 且校验魔数 `0x2112A442`；
   - 返回 `Binding Success Response (0x0101)`，写入 `XOR-MAPPED-ADDRESS (0x0020)`（同时兼容 IPv4 与 IPv6）；
   - 丢弃非法长度（`<20` 或 `>512` 字节）与非 Binding 请求，内置按源 IP 的轻量令牌桶限流（防 UDP 放大攻击，响应包恒为 32 字节 ≤ 请求或极小固定长度）。
2. **配置与容器**：
   - `relay/src/main.ts` 读取可选配置 `stunPort`（及环境变量 `RELAY_STUN_PORT`，默认 `0` = 未配则不启，生产配置写 `3478`）；
   - `relay/docker-compose.yml` 与华为云 `/opt/dsh-mobile/relay/docker-compose.server.yml` 对 `relay` 容器新增端口映射 `"3478:3478/udp"`（不改 `mem_limit: 256m`）；
   - 华为云控制台安全组放行入方向 `UDP 3478`（未放行前客户端自动回退内置公共 STUN 列表，如 `stun.miwifi.com:3478`、`stun.qq.com:3478`）。

---

### 3. 纯代码 UDP P2P 内核协议与实现（阶段 3）

#### 3.1 模块分层与文件落点

| 端 | 目录 / 文件 | 职责与依赖边界 |
|---|---|---|
| **协议向量** | `protocol/p2p-vectors.json`<br>`protocol/verify-p2p-vectors.mjs` | 跨端黄金向量：STUN 请求/响应字节、PUNCH HMAC 字节、UDP AEAD 封/解包字节、ARQ 帧头与分片重组向量 |
| **文档规范** | `docs/subsystems/p2p-direct.md` | 正式线级规范（落盘后再写进 `docs/`） |
| **电脑侧** | `connector/src/transport/p2p/stun-client.ts`<br>`connector/src/transport/p2p/puncher.ts`<br>`connector/src/transport/p2p/udp-arq.ts`<br>`connector/src/transport/p2p/udp-socket.ts`<br>`connector/src/transport/p2p/p2p-manager.ts` | 纯逻辑只依赖 `UdpSocketPort` 接口；`udp-socket.ts` 薄封装 `node:dgram`；`p2p-manager.ts` 把打通的会话适配为 `DialSocket` 交给 `createConnectionScope` |
| **手机侧** | `app/lib/core/p2p/stun_client.dart`<br>`app/lib/core/p2p/puncher.dart`<br>`app/lib/core/p2p/udp_arq.dart`<br>`app/lib/core/p2p/udp_transport.dart`<br>`app/lib/core/p2p/udp_socket_port.dart`<br>`app/lib/platform/udp_socket_io.dart`<br>`app/lib/platform/udp_socket_memory.dart` | `core/p2p/` 100% 纯 Dart（零 `dart:io`，可纯单测）；`platform/udp_socket_io.dart` 薄封装 `RawDatagramSocket`；`udp_transport.dart` 实现 `ChannelTransport` |

#### 3.2 信令握手（走现有 E2EE RPC，不改 `relay/` WS 路由）

- `repo.info` 能力表新增 `p2p: boolean`（电脑侧 `connectionMode === 'auto' && enableP2p` 时为 `true`）。
- 新增 RPC 方法 `p2p.negotiate`（由手机端在中转 `serving` 后发起，电脑侧在 `connector/src/handlers.ts` 处理）：
  - **请求载荷（手机 → 电脑，已过 E2EE）**：
    ```json
    {
      "v": 1,
      "sessionId": "<8字节hex随机connId>",
      "punchKey": "<32字节base64url临时会话密钥>",
      "natType": "cone | symmetric | unknown",
      "candidates": [
        { "family": 6, "ip": "2409:...", "port": 51234, "kind": "host" },
        { "family": 4, "ip": "112.x.x.x", "port": 43210, "kind": "srflx" },
        { "family": 4, "ip": "192.168.1.5", "port": 51234, "kind": "host" }
      ]
    }
    ```
  - **应答载荷（电脑 → 手机，已过 E2EE）**：
    - 允许打洞：`{ "ok": true, "natType": "...", "candidates": [...] }`（电脑侧同时在同一 UDP socket 上启动向手机候选打洞）
    - 拒绝/不可用：`{ "ok": false, "reason": "disabled | symmetric_both | stun_failed" }`

#### 3.3 UDP 包格式与加密设计

所有 UDP 数据报采用统一极简头（单包总长严格 ≤ **1200 字节**，安全低于 IPv4/IPv6 最小路径 MTU 1280）：

```text
+------------+------------+------------+-------------------+------------+
| magic (2B) | flags (1B) | ver (1B)   | connId (4B)       | pktSeq(4B) |  ← 12B 明文头（作 AEAD AAD）
+------------+------------+------------+-------------------+------------+
| encrypted payload (变长，≤1172B)                         | tag (16B)  |  ← AEAD 密文 + 16B 标签
+----------------------------------------------------------+------------+
```

- **密钥派生（复用已有 HKDF-SHA256）**：从 `punchKey` 派生双向传输密钥 `kPhone2Pc`、`kPc2Phone` 与打洞认证密钥 `kPunch`（与业务层 E2EE 密钥完全隔离，满足跨端向量测试）。
- **两类报文**：
  1. **打洞探针包（`flags = 0x01 PUNCH` / `0x02 PUNCH_ACK`）**：携带 `connId`、随机 `challenge`、时间戳及 `HMAC-SHA256(kPunch, ...)`。收到任意合法 `PUNCH`（即使来源端口与候选不同，如对称 NAT 新分配端口）立刻学习该真实 `ip:port` 并回复 `PUNCH_ACK`；双方均收到 `PUNCH_ACK` 即确认双向连通并锁定 RTT 最优地址对。
  2. **可靠数据/控制包（`flags = 0x10 DATA` / `0x11 ACK` / `0x12 PING` / `0x13 PONG` / `0x14 FIN`）**：
     - 内部帧头（加密保护）：`streamSeq (4B)` + `ackSeq (4B)` + `sackMask (4B，32 位选择确认位图)` + `recvWin (2B)` + `fragFlag (1B: 单包 / 首片 / 中片 / 尾片)` + `payloadLen (2B)`；
     - 单片有效载荷上限 **1140 字节**，自动将业务层 `\n` 文本行（最大 8 MiB）分片并在对端按序重组后吐给 `LineSplitter`；
     - 动态 RTO（初始 200ms，按 RTT 估算平滑，指数退避上限 3s），快速重传（3 次重复 SACK 立即重发）；
     - 接收窗口满时 `send()` 返回 `false` 对接上层背压；
     - **20s 一次轻量 `PING/PONG`** 保持 NAT 映射存活，连续 3 次超时（60s）或收到 `FIN` 判定断开并触发上层重连。

#### 3.4 中转 → P2P 无感升级与断线回落（阶段 4）

1. **升级触发时机**：手机端进入 `serving` 且当前激活端点为 `relay`、策略为 `RoutePolicy.auto`、且 `caps.p2p == true` 时，延迟 300ms 在后台触发一次 P2P 尝试（避免与刚连上时的首屏快照拉取争抢）。
2. **无缝切流**：
   - 打洞完成拿到双向验证过的 `UdpReliableTransport` 后，手机端通过 `EndpointTransport.upgradeToP2p(transport, peerLabel)` 切换底层通道：
   - 新通道完成正常握手（~1 RTT）→ 自动发 `sync.hello` 带当前已持久化/内存水位 → 从电脑侧现有 `SessionBuffer` 增量拉取切流间隙的 0~N 帧 → 关闭旧中转数据 socket；
   - 切流过程**不清空会话视图、不弹重连 toast、不丢失正在输出的流式回复**（复用 `presence.ts` 已有的 `holder` 令牌防旧连接迟到 `offline` 误清在线态）。
3. **退避与冷却**：同一次网络环境下打洞失败后，本网络周期内不再反复重试（避免白发 UDP 包）；当系统网络变化（WiFi ↔ 移动数据）或用户主动点「重试 P2P」时重置尝试。
4. **切后台行为**：维持现有前后台策略——无前台服务时切后台照常断连，避免手机息屏后 UDP 20s 保活耗电；前台服务（任务运行保活）期间允许保持 P2P 或回落中转。

---

## 分阶段实施计划与验收清单

### 阶段 1：连接配置与界面收口（先治乱）

- **改动范围**：
  - `connector/src/config.ts`、`transport/rebuild.ts`、`transport/startup.ts`、`transport/channels.ts`、`admin/connection-card.ts`、`admin/routes.ts`、`presence.ts`、`index.ts`、`client.js`
  - `app/lib/ui/settings_page.dart`、`connection_mode_page.dart`、`connection_actions_sheet.dart`、`connection_summary_block.dart`、`pairing_page.dart`、`pairing_routes_panel.dart`
  - `app/tools/verify-size.mjs`（随 `settings_page.dart` 瘦身同步收紧行数预算）
  - 对应单测与文档（`docs/subsystems/connector-and-relay.md`、`docs/subsystems/pairing-v2.md`、`docs/settings-porting-notes.md`）
- **验收门禁**：
  - `cd connector && pnpm exec tsc --noEmit && pnpm build && pnpm test` 全绿；`node --check connector/client.js`
  - `cd app && flutter test && dart analyze --fatal-infos lib test integration_test` 全绿
  - `node app/tools/verify-platform-boundary.mjs`、`node app/tools/verify-size.mjs`、`node app/tools/verify-rpc-single-caller.mjs`、`node mock/proto/tools/verify-icons.cjs` 全绿
  - 隔离实例手工走通：桌面双 Tab 切模式、配对扫码、手机设置单入口、无双开关冲突。

### 阶段 2：`relay/` 内置 STUN 与华为云升级

- **改动范围**：
  - `relay/src/stun.ts`、`relay/src/main.ts`、`relay/relay.config.example.json`、`relay/docker-compose.yml`、`relay/tests/stun.test.ts`
  - `docs/cookbook/relay-on-a-server.md`（补充可选 `3478/udp` 放行说明）
- **验收门禁**：
  - `cd relay && pnpm typecheck && node --test` 全绿（含 IPv4/IPv6 Binding、非法包丢弃、源 IP 限流用例）；
  - 华为云 `115.175.66.247` 更新 `/opt/dsh-mobile` 并重建 `relay` 容器，本机实测向 `dsh.0t0.me:3478` 发 STUN Binding 返回真实公网 `IP:port`。

### 阶段 3：纯代码 UDP P2P 内核（协议向量 + 双端实现）

- **改动范围**：
  - `docs/subsystems/p2p-direct.md`（先定契约再写代码）
  - `protocol/p2p-vectors.json`、`protocol/verify-p2p-vectors.mjs`
  - `connector/src/transport/p2p/*`、`connector/tests/p2p-*.test.ts`
  - `app/lib/core/p2p/*`、`app/lib/platform/udp_socket_io.dart`、`app/lib/platform/udp_socket_memory.dart`、`app/test/p2p_*_test.dart`
- **验收门禁**：
  - `node protocol/verify-p2p-vectors.mjs` 全绿，且 `connector` 与 `app` 跑同一批向量断言数一致；
  - 模拟网络受损测试（10% / 30% 随机丢包、乱序、重复包、8 MiB 大帧分片、非法篡改包静默丢弃、60s 半开断线）双端全绿；
  - **Node ⇄ Dart 真实本机 UDP socket 回环 e2e** 通过（双向收发完整业务帧 + 大载荷）；
  - `node app/tools/verify-platform-boundary.mjs` 确认 `app/lib/core/p2p/` 零 `dart:io`。

### 阶段 4：无感切流、可观测性接线与真机验收

- **改动范围**：
  - `connector/src/handlers.ts`（`p2p.negotiate`）、`connector/src/dsh/caps.ts`（`p2p` 能力位）、`connector/src/index.ts`、`connector/tests/wire-shapes.test.ts`
  - `app/lib/wire/rpc/p2p.dart`、`app/lib/core/endpoint_transport.dart`、`app/lib/data/p2p_coordinator.dart`、`app/lib/main.dart`、`app/lib/ui/connection_mode_page.dart`、`app/lib/ui/connection_summary_block.dart`
- **验收门禁**：
  - 全仓 CI 门禁全绿（`protocol` / `relay` / `connector` / `app` 四条线 + `wire-shapes` 双端同步）；
  - 真机 4 场景验收：
    1. 同 WiFi → 命中 `局域网直连`（中转零流量）；
    2. 手机 4G/5G ↔ 家宽电脑（IPv6 与纯 IPv4 各验一次）→ 中转秒连后 3 秒内自动升至 `P2P 直连`，桌面设备行与手机连接卡均显示 `P2P 直连`，华为云 `relay` 日志证实该设备数据通道已关闭、持续对话期间中转数据字节数不再增长；
    3. 防火墙禁 UDP → 3 秒内静默留在 `中转`，聊天流零中断，连接管理页如实显示失败原因；
    4. 对话中途手机切 WiFi ↔ 5G → 自动恢复不断流、无重复/丢失消息。
