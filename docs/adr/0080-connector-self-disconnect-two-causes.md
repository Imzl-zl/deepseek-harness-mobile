# 连接器每 30 秒自杀一次:握手超时开得太早 + 半开判据越出了服务态

Status: implemented

- Status: implemented
- Date: 2026-10-07

## Context

补配对链的真机联调时撞上一个**两端日志各自看起来都正常**的故障:

- 手机扫码 → `POST /ws-ticket` → **永远 409 `pairing-unavailable`**;
- 中转侧看到连接器**反复断开**,每 30 秒一轮(那是退避上界),每次断开都打
  `连接器 home-pc 断开:清掉 N 条配对登记`;
- 连接器侧没有任何错误日志(它认为自己只是"重连");
- 握手、AEAD、路由的单测全绿,`connector/tests/relay-keyed-three-party.test.ts` 也全绿。

两个独立的原因叠在一起,都要同时修好才通。

## 两个根因

### 一、握手超时定时器在**会话建好时**就起了,而应答方是等对端上门的

`handshake-driver.ts` 的应答方(电脑侧)在 `createHandshakeDriver` 返回会话的那一刻就
`context.schedule(..., timeoutMs)`,而它的握手**要等对端发 `hello`**。
对端在配对、还没开始握手的那段时间里,定时器照常到期 → 判 `handshake-timeout` → 关连接。

发起方(手机)没这个问题:它一建会话就发 `hello`,所以定时器起得正是时候。
**这一条只影响应答方**——也就是只有电脑侧会自杀。

### 二、半开判据在 `serving` 之外也在跑

契约 §2.2 的原话是"**`serving` 期间**任一方向连续 2 个心跳周期无任何帧 → 视为断开"。
而 `connection.ts` 的 `scheduleTick` 无条件调 `keepalive.tick()`,
于是 `handshake` 期间也在判 —— 而应答方在 `serving` 之前**本来就收不到任何帧**(等 `hello`)。

这一条把周期钉在"2 × 60 s",而一(10 s 超时)先到,所以真机上主要看到的是它;
两条都修掉之后连接才真正稳定。

## Decision

1. **超时从"收到 `hello` 之后"起表**(`armTimeout()`,幂等)。没有在途握手就没有可超时的东西。
2. **半开判据只在 `serving` 期间生效**(`machine.state !== 'serving'` 时直接返回并续期)。
   空闲计时照旧推进,所以进 `serving` 那一刻的计时仍然正确。

两条都写成了**判据本身的一部分**,而不是"加个开关绕过去"。

## Alternatives considered

### 一(超时)的替代:把 `timeoutMs` 调大

**最强的理由**:一行配置就能让真机不再掉线,改动面最小。

**为何被否**:那是把周期从 10 s 挪到别处,问题原样保留 —— 对端永远不发 `hello` 时
我们仍然会在某个时刻关掉一条正常的连接,只是晚一点。而且它掩盖了真正的判断错误:
"没有在途握手"与"握手超时"是两件事,前者不该有自己的计时器。

### 二(半开)的替代:进 `serving` 时 `keepalive` 重置

**最强的理由**:一行 `keepalive.onFrame(now())` 在 `enterServing()` 里,改动更小。

**为何被否**:它只治标 —— 判据仍然在 `handshake` 期间跑,只是那次恰好被重置躲过去了。
真正写错的是"判据的适用区间"(契约白纸黑字限定 `serving`),而**区间错了**就该改区间。
重置的写法还留了个隐患:将来若有人缩短 `serving` 前的某段耗时,这个 bug 会换个面貌回来。

## Consequences

- **收益**:真机上连接器稳定(修前每 30 秒重连一次、持续数小时;修后 100 秒零重连),
  配对链第一次真正走完 —— 手机拿到设备令牌、电脑侧落下设备行、中转名册长到 6 台。
- **代价**:`handshake` 期间不再有任何保活判定,所以"连上但握手帧一直不来"这种情况
  只有握手超时(10 s)兜着,而它现在是**从收到 `hello` 起算**的 ——
  也就是说**对端连 `hello` 都不发时,这条连接可以一直挂着**(没有超时)。
  这是有意的:那条连接上什么都没有,占的是一个 socket 与一点内存,
  而"对端还没开始"与"对端死了"在协议上无从区分(TCP 不会因为对端不发应用层帧而报错)。
  **如实记录**:真要收这个尾,该做的是给"进了 `handshake` 但久久没有 `hello`"设一个
  独立的上限(它现在不存在),而不是把半开判据挪回 `handshake`。

## 一处顺带补上的诊断缺口

`relay/src/server.ts` 的 `ws.on('close')` 原先**丢弃了关闭码与原因**。少了那一行,
"某条连接反复断开"在中转侧**完全没有日志** —— 排查时只看得到"设备换票 409",
而真因(连接器那条长连一直在掉)藏在别处。补上之后第一行日志就给出了答案:
`connector home-pc 断开(code=4000,原因=half-open)`。

**这条值得单独记**:三个根因里有两个是靠它定位的。**"断开"必须留声,而且要带码**。

## 代码入口回指

- `connector/src/protocol/handshake-driver.ts` 的 `armTimeout`(超时从 `hello` 起表)
- `connector/src/transport/connection.ts` 的 `scheduleTick`(半开只在 `serving`)
- `relay/src/server.ts` 的 `ws.on('close')`(断开带码留声)
- 两条各有一个用例钉住:`tests/handshake-driver.test.ts` 的「空闲时不该有握手超时在跑」、
  `tests/connection.test.ts` 的「没握手成功之前不许判半开」
