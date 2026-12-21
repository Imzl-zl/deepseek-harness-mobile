# Agent Note: 连接模式是唯一的"走哪条腿"开关，通道启停从面板撤出

Status: implemented
Date: 2026-12-08

## Problem

"要不要直连 / 要不要中转"在这台电脑上有**两套开关，语义不同却长得一样**：

1. **配置层**：`listenPort: 0` 表示"不监听直连"（写在 profile 的 `cordis.patch.yml` 里，面板「连接」卡把它伪装成一个勾选框「停用直连」）；
2. **运行时层**：「通道与地址」卡给每条通道一个【启动/停止】，外加「全部启动 / 全部停止」，调的是 `POST /transport/{id}/{start,stop}`。

后果是四类只有操作者才能撞见的矛盾：

- 改了配置看不见效果 —— 因为运行态正被单独停着；
- 停掉运行态之后重启 DSH，它又照配置自己回来了；
- 「关掉中转」在配置里没有对应项（`listenPort` 只管直连），只能靠运行时停，而运行时不持久；
- 面板首屏五张卡竖排：真正高频的「出配对码」压在最底下，要滚过设备表与版本卡才看得到。

手机上还有同一个病：同一个「可用地址」列表在设置页点行 = **设为首选（不连）**，在「连接方式」页点行 = **立即连接**，两处对同一次点击给出不同行为。

## Decision

**`connectionMode`（`auto` / `lan` / `relay`）是"这台电脑用哪几条路"的唯一真值；面板不再提供任何运行时通道启停。**

准入门槛（可机械判定）：

1. **配置层只有一个开关**：`connector/src/config.ts` 的 `ConnectionMode` 与 `connectionModeOf()` 是唯一判据；`listensDirect()` / `dialsRelay()` 是"模式和端口怎么合起来决定起不起"的唯一一处。
2. **运行时不再能被单独拨动**：`client.js` 里不存在 `/transport/{id}/{start,stop}` 的调用；通道列表只读（`tests/client-panel.test.ts` 的「面板不该再起停通道」反向断言扫描请求日志）。
3. **旧配置意图原样延续**：`connectionMode` 缺席且 `listenPort === 0` ⇒ 读成 `relay`。断言在 `tests/config-default.test.ts` 与 `tests/assembly-wiring.test.ts`（后者验的是「卡片上就显示成仅中转」）。
4. **改模式两条通道都重建**：`REBUILD_KEYS` 的 `relay` 与 `direct` 两行都含 `connectionMode`，由 `tests/transport-rebuild.test.ts` 钉住（只重建一边会留下"模式说不要、但它还在跑"的通道）。
5. **起传输按模式收敛**：`transport/startup.ts` 先读模式，`lan` 根本不调中转（连"缺令牌"那条容忍分支都不进）、`relay` 根本不调监听面 —— `tests/transport-startup.test.ts` 三条断言。
6. **被模式关掉的通道要把原因说出来**：`channels().detail` 给的是「按连接模式「仅局域网」不拨中转」/「按连接模式「仅中转」不监听直连」，不是"未运行"也不是重复一遍地址。
7. **端口 0 只在 `relay` 下合法**：卡片保存时 `connectionMode !== 'relay' && listenPort === 0` ⇒ 400（`tests/admin-connection.test.ts`）；反方向 `relay + 0` 是自洽状态，不报错。

## Alternatives considered

1. **保留运行时启停，只把配置层的「停用直连」删掉**
   - 最强的理由：改动面最小；运行时启停对"临时排查"确实有用（想验证一次"只走中转能不能连"）。
   - 为何被否：运行时不持久这件事本身就是陷阱 —— 用户停掉中转，以为问题解决了，重启 DSH 它又回来；而"我要长期只走中转"这个诉求在配置里根本没有表达方式。把意图收进配置、把运行态变成派生物，才不会有"看起来关着、其实只是这次关着"的状态。

2. **保留两者的映射关系（配置改了自动覆盖运行态）**
   - 最强的理由：能让两套开关"看起来一致"，用户点哪个都行。
   - 为何被否：那要回答"用户先点了 A 再改 B，谁赢"，答案只能是时间戳或优先级——两个真相源加一条仲裁规则，正是本仓一直在清的那类结构。门禁也无法证明它一直对。

3. **只保留配置、把通道注册表整个删掉**
   - 最强的理由：一个概念只留一处，最彻底。
   - 为何被否：`/transport` 读面仍是排错入口（"直连到底跑没跑、为什么没跑"），而且 `tests/admin-face.test.ts` 按注册表生成路由、加第三种方式不改形状这条契约还在用。删的是**写**（启停），留下**读**（真值）。

4. **面板六张卡全留，只重排顺序**
   - 最强的理由：零功能损失，一次布局改动就能发版。
   - 为何被否：乱的原因是"一屏里两类目的混在一起"（连手机 / 改配置），不是顺序。顺序调完，改配置时仍要滚过设备表，连手机时仍要滚过一堆字段。分页才是"两个目的各自一屏"。

## Consequences

- 收益：一个旋钮回答"走哪条路"；改完立刻生效且重启后仍成立；"关掉中转"第一次有了持久表达。
- 收益：面板一级收成「概览 / 连接设置」两页 —— 概览第一屏就是扫码 + 设备状态，配置项全部退到第二页；高级项（端口以外的通道细节、上报地址）再折一层。
- 收益：`transport/startup.ts` 的容忍判据少一条歧义（`listenPort: 0` 不再需要被当作"用户明说不监听"，它被读成模式）。
- 代价：**旧面板缓存的代码会在新连接器上 400** —— 它保存时可能发 `{listenPort: 0}`。实际影响为零：面板与连接器同包发布（`client.js` 就在 `connector/` 里），只有本地开发缓存旧页面的情况会撞上，且错误文案已改成"要停中转请把连接模式改成「仅局域网」"。
- 代价：`connectionMode` 让 `REBUILD_KEYS` 里出现一个"改一次动两条通道"的键 —— 改模式必然伴随一次短断连（中转重拨 + 监听面重开）。这是让配置与运行态保持一致的代价，不接受到的办法只有"让它们允许不一致"。
- 代价：手机端设置页的端点管理（拖拽排序 / 设首选 / 已删除回收站）被整段删除，那些能力只留在「连接方式」页的地址表上（点行 = 立即连接）。排序与"设为首选"这两个**没有留在任何界面**：`EndpointBook` 的 `dialOrder` 仍按「记住的 → 同网段 → 用户顺序」自动收敛，用户侧的表达方式只剩"点一下就连"。这一层语义损失是有意的（见下方 Alternatives #1 的同一条理由）。
- 代价：配对页的三张诊断卡（码里承诺了什么 / 实测哪条通 / 手选一条）**本轮未折**，仍默认展开 —— 同一批收口的余项，见 `memory/archive/2026-12-legacy-notes/proposed/2026-12-08-p2p-direct-and-connection-redesign.md` 阶段 1 余项。

## 代码入口回指

- `connector/src/config.ts` —— `ConnectionMode` / `connectionModeOf` / `listensDirect` / `dialsRelay`。
- `connector/src/transport/startup.ts` —— 模式先于一切（`createTransportStarter`）。
- `connector/src/transport/rebuild.ts` —— `REBUILD_KEYS` 两行都含 `connectionMode`。
- `connector/src/transport/channels.ts` —— `MODE_LAN_NO_RELAY` / `MODE_RELAY_NO_DIRECT`。
- `connector/src/admin/connection-card.ts` —— 白名单四格；端口 0 的模式约束。
- `connector/client.js` —— 双页（`tab`）+ 模式 radio + 只读通道列表 + `portRequired`。
- `app/lib/ui/settings_page.dart` —— 页顶那块是**唯一**的连接入口（点它进 `connection_mode_page.dart`）；`连接方式` 行、端点管理卡、「连接状态」行已删（1334 → 871 行）。
- `app/lib/ui/connection_mode_page.dart` —— 页顶 `ConnectionSummaryBlock` + 策略三档 + 地址表（点行 = 立即连接）+ 添加地址；全 App 唯一的连接入口。
- `app/tools/verify-size.mjs` —— `settings_page.dart` 预算 1350 → 900（行数变小必须同步收紧，棘轮两个方向都有牙）。
- `docs/design-and-tech-plan.md` §设置页「落地端实际落了…」—— 三组 + 一块页顶连接块。
- `docs/subsystems/connector-and-relay.md` §1.1 —— 字段表。
- 被本条取消的做法：`2026-10-17` 那轮的"每条通道一个开关"（`channels.ts` 文件头仍保留它作为历史理由），以及 `docs/adr/0366-connection-route-model.md` 里桌面侧"能力开关"那一栏的界面形态。

## 迁移关系

- 本条部分取代 [ADR-0366 0366-connection-route-model](0366-connection-route-model.md)：连接配置与界面收口为单一连接模式。
- 本条部分取代 [ADR-0375 0375-pairing-route-choice-on-phone](0375-pairing-route-choice-on-phone.md)：配对页默认展开三张诊断卡的界面安排被收口。
