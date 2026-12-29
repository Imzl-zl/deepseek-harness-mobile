# 手机和电脑点对点直连（业务数据面可绕开中转）

**目标**：手机 ⇄ 电脑的业务数据尽量在两端之间直走；发现地址 / 建立信令与数据直连是两件事。
局域网或可达 IPv6 可以不经中转；内置打洞先借中转交换加密候选，打通后才绕开中转的数据转发。

| 方案 | 要不要装东西 | 打洞失败时 | 首次配对能否远程 |
|---|---|---|---|
| **Tailscale**（最省事） | 两端各装一个 App | 走 Tailscale 的 DERP 中继（**这时就经过服务器了**） | 能（tailnet 地址是 CGNAT，面板可上报） |
| **公网 IPv6** | 不装 | 没有失败这回事，通就是通 | **不能**（`ws://` 公网面板不收，先在家配对一次） |
| **内置打洞**（`connectionMode: auto` + `enableP2p`） | 不装 | 业务不中断、留在内置中转；连接页显示原因并可重试 | 能（配对码本身走中转） |

> **内置打洞不是“完全不需要服务器”**（规范见 [`../subsystems/p2p-direct.md`](../subsystems/p2p-direct.md)）：
> 中转先连上并承载加密信令；STUN 帮 IPv4 收集公网映射候选，但可用的本地候选（例如 IPv6 GUA）
> 即使 STUN 不通也仍可尝试。打通后只有业务数据面改走 UDP 直连，控制面仍在中转。
> 打不通就**留在中转**，手机连接方式页显示打洞超时等可观测结果并提供手动重试；
> 目前实现不能仅凭超时判断具体是 UDP 防火墙、NAT 映射规则、对端离线还是丢包。
> IPv4 打洞可能在某些 NAT 映射 / 过滤组合下成功；端点相关映射或严格过滤常会失败。
> IPv6 GUA 可避开 NAT，但仍受地址是否可达与防火墙规则影响。Tailscale 提供的 DERP
> 可以当它自己的中继兜底；内置实现目前没有 TURN/UDP 中继第二跳。

## 一、Tailscale

### 1. 两端都装、登同一个账号

- 手机：应用商店装 Tailscale，登录。
- 电脑：装 Tailscale，登录同一个 tailnet。
- 电脑上取自己的 tailnet 地址：

```pwsh
tailscale ip -4        # 形如 100.101.102.103
```

### 2. 让连接器把这个地址报给手机

DSH →「手机」面板 →「通道与地址」→「更多地址」→ 把

```
ws://100.101.102.103:8790
```

加为**上报**（`extra`）。`100.64/10` 属于 CGNAT，电脑侧判据认它，不需要开任何明文开关。

**为什么不自动出现**：默认上报的是**此刻的全部局域网 IPv4**（含 VMware 的 `192.168.x.1`，
判据只看地址段），而 tailnet 的 `100.64/10` 不是 RFC1918，所以不在默认集合里，要你点名一次。
出码前 `GET /api/dsh-mobile/connection` 的 `direct.lanUrls` 就是这张码会带的地址。

### 3. 验证"是不是真的点对点"

这是**唯一能证明没走服务器**的判据，在电脑上跑：

```pwsh
tailscale ping <手机在 tailnet 里的设备名>
```

- `pong from phone (100.x) via 192.168.x.x:41641` → **点对点**，不经服务器
- `pong from phone (100.x) via DERP(hkg)` → 走中继了，**这时经过 Tailscale 的服务器**

想看它为什么没打洞：`tailscale status` 里那一行会带 `direct` 或 `relay "xxx"`。
酒店/公司网络、双 CGNAT、UDP 被封，都会退化成 DERP —— 那不是 bug，是 NAT 的物理限制。

### 4. 配对

正常出码扫码即可：二维码里的 `lan` 数组现在包含这条 tailnet 地址，
**手机在任何网络下都能扫**（`connector/src/pairing.ts:275`）。

### 5. 为什么它算"打洞"

- 数据面是 WireGuard：打洞成功时两端直接收发，**没有任何服务器看到流量**。
- 控制面（谁在哪、密钥）始终走 Tailscale 的协调服务器 —— 它知道你的设备在线的，
  但看不到内容。这一点要说清楚：**"点对点"指数据面，不等于"零服务器依赖"**。

## 二、公网 IPv6（真正零第三方）

前提：家宽有 IPv6（光猫拨号一般会下发 `/64`），手机网络也有 IPv6
（移动/电信/联通的 4G/5G 基本都有）。

### 1. 电脑侧改监听地址

面板**不能**改这一项（白名单只有 `relayUrl` / `allowInsecurePublic` / `listenPort`），
得改 profile 的 `cordis.patch.yml`：

```yaml
- id: dsh-mobile-connector
  config:
    listenPort: 8790
    listenHost: "::"        # 双栈：IPv4 与 IPv6 都收（默认 0.0.0.0 只有 IPv4）
```

改完重启 DSH。**先验 IPv4 没坏**：手机连同一 WiFi 仍能直连（`ws://192.168.x.x:8790`）。
若系统关了双栈（`net.ipv6.bindv6only=1`），`::` 会只收 IPv6 —— 那就改成具体的 GUA。

### 2. 取电脑的 IPv6 地址

```pwsh
Get-NetIPAddress -AddressFamily IPv6 |
  Where-Object { $_.IPAddress -notlike 'fe80*' -and $_.IPAddress -ne '::1' } |
  Select-Object IPAddress, InterfaceAlias, PrefixOrigin
```

要的是 `2408:` / `240e:` / `2409:` 开头的 GUA（`Temporary` 的隐私地址会轮换，优先 `Public`）。

### 3. 路由器放行入站

IPv6 没有 NAT，但家用路由器默认有防火墙。在路由器的 IPv6 防火墙里给这台电脑的 GUA
放行 **TCP 8790**（关掉"阻止入站"或加一条允许规则）。各家界面不同，这是**最容易失败的一步**。

### 4. 手机手填那条端点

**不要指望面板上报它**：电脑侧 `extra` 只收 `ws://` + 非公网（`connector/src/admin/advertise.ts`），
而 GUA 是公网地址 —— 那一条是刻意留的，公网明文必须由你在手机上逐次确认。

设置 →「添加端点」→ 直连 →

```
ws://[2408:xxxx:xxxx::1]:8790
```

→ 勾「公网明文」确认。

**验收**：手机断开 WiFi、只留移动数据，浏览器先试

```
http://[2408:xxxx:xxxx::1]:8790/
```

- 几秒内报「连接被重置 / HTTP 错误」→ 端口通了（WS 服务不接受普通 GET）
- 一直转圈到超时 → 防火墙还是挡着

然后回 App 里拨这条端点（或重连一次）。

> 家里有域名 + 证书、又把它解析到这条 IPv6 的话，可以反代 / `tailscale serve` 终结 TLS
> 换成 `wss://` —— 那一档面板可以上报，首次配对也能远程扫。

### 5. 地址会变

家宽 IPv6 前缀在重拨后会变，手机里那条就废了。两个办法：

- 路由器上开 DDNS（很多路由器自带 `dynv6` / `No-IP`），手机填 `ws://[域名]:8790`
  —— 但 `ws://` + 域名会被判成公网，仍要勾确认（而不是按 IP 判）；
- 手动：前缀变了就回手机把那条端点改一次（面板本来就收不了 `ws://` 公网）。

## 两条路都适用的边界

- **首次配对**：Tailscale 能远程扫（`lan` 数组里带的就是 tailnet 地址）；
  IPv6 明文那一档不能 —— 面板不收 `ws://` 公网，所以请先在同一 WiFi 配对一次，
  或先用中转配对一次，再手填 IPv6 端点。
- **明文**：IPv6 那条是 `ws://` + 公网地址 → 手机必须勾一次「公网明文」；
  Tailscale 的 `100.64/10` 属 CGNAT，明文直接放行，不用确认。
  内容仍逐帧 AEAD，暴露的是元数据。想要 TLS 就把反代 / `tailscale serve` 放到监听面前面。
- **直连建连预算是 3 秒**（`app/lib/platform/transport_factory.dart`）。
  IPv6 跨境或 Tailscale 打洞中继切换时偶尔会超，超了自动拨下一条端点。
  所以**保留一条中转当兜底**仍然值得。
- **Tailscale 被墙时的现实**：国内网络下 Tailscale 的控制面（`login.tailscale.com`）
  与 DERP 可能不稳，打洞成功与否取决于网络。这不是本项目能解决的，
  所以它没有替代中转，只是多一条路。
