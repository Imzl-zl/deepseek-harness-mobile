# dsh-mobile 项目状态

> 覆盖快照；正式契约在 [docs](<docs/architecture.md>)，因果在决策笔记，稳定命令在 [tools](<tools.md>)。

## 现在（2026-12-10 · 准备发布 App 0.2.27 / Connector 0.1.35，待 main CI）

- 本轮不新增依赖、基础设施、schema 或配置项，不减少功能、历史、诊断能力或刷新频率；未提交、未部署中转；已在指定真机同签名原地安装正常优化 release：0.2.26-dev / code29，首次安装与 CE/de 数据目录标识未变。
- **手机持久化**：[EventPersistence](<app/lib/core/event_persistence.dart>) 按既有 64 条 / 200 ms 合并提交，UI/credit 即时处理；按会话分事务、写链串行。失败会话本轮不确认后续批，其他会话继续；关闭排空，新连接从未前进水位重放。
- **同批字段完整**：[StoreItemPersister](<app/lib/data/store.dart#L244-L277>) 滚动合并同 itemId，工具调用/结果只写最终行；真封箱 → 分域 SQLite → 关闭 → 重开后名字/参数/结果和尾批完整。
- **旧连接收尾**：[同步客户端](<app/lib/core/sync_client_impl.dart>) 的加解密异步完成复核当前密码器；旧消息和旧确认不进入新连接。两条故障注入回归先红后绿。
- **流式复制**：[LiveMessageAssembler](<app/lib/core/live_message.dart#L71-L142>) 复用未变化的思考/正文段，每个显示 delta 仍交付完整双段；[瞬时事实](<app/lib/core/recovery.dart#L187-L196>) 写时冻结、读时复用。
- **连接器**：[续接缓冲](<connector/src/session-buffer.ts#L206-L233>) 按缺失后缀定位，完整连续性验证不变；[订阅展开](<connector/src/session-subscriptions.ts#L294-L300>) 的 anchor 不再序列化正文。
- **中转**：[实时额度读取](<relay/src/accounts/db.ts#L366-L372>) 只查 quota_bytes，不构造完整用户、不缓存；认证/停用/role、null/undefined、overrides 和触顶行为保持。

## 本轮证据

- App：`flutter test --no-pub --timeout 60s` **2095/2095**；全量 Dart 分析无问题；改动文件已格式化。
- connector：类型检查与 build 通过，全量 **995/995**；固定 Node 24.21.0。工程 pin 与加载的 pnpm 不同时使用既有 `--pm-on-fail=ignore`，没有自动下载或改配置。
- relay：类型检查通过，全量 **196/196**，含真实 HTTP / paired WS 即时调额和下一整帧触顶收口。
- 协议：fixtures **454** / loopback **26** / 密码学向量 **49** / P2P 向量 **42** 全绿。
- 平台边界 **1051**、尺寸棘轮、RPC 单调用、脚本路径、diff-check 通过；核心类仍 61 方法，文件预算收紧到 2000。
- 真 SQLite 五轮交替中位：256 独立消息 **990.020 → 23.549 ms**；256 工具调用/结果事件 **952.619 → 19.099 ms**；事务 **256 → 4**，全部重开结果一致。
- connector 同 HEAD 源码差分：**44,595** 次缓冲比较与 **15** 个订阅 trace 一致；10k 全历史展开 **21.495 → 10.623 ms**。尾补 1 条序号读取 **10003 → 2**；全缓冲校验仍 O(N)，不宣称普遍提速。
- Dart 累加器：128 Ki 字符思考后 1000 正文 delta **13.075 → 5.141 ms**，每帧等价；不变思考的新串字符累计 **131,072,000 → 0**。
- quota 100k 次真实内存 SQLite 查询 **220.260 → 100.659 ms**，逐项三态及即时变更一致。
- 上述桌面数据只代表本地路径；[真机汇总](<docs/performance/2026-12-10/comparison.json>) 另已验证 Android arm64 profile：原生 256 条/256 事务 **1209.427 → 72.709 ms**（新 4 事务），长思考续流 **13.370 → 4.824 ms**，交替流 **7.283 → 5.796 ms**。原生每轮读回/重开、流式精确输出均一致。
- 本轮手机后来进入锁屏，真实 UI 帧收集未执行，不提供帧/可归因内存改善结论；本地热点不是联网业务延迟。测完已恢复正常 release，不卸载/清数据/发 App 模型请求；记录见 [真机验证笔记](<.agents/notes/implemented/2026-12-10-real-device-performance-validation.md>)。

## 决策归宿

- [批量持久化、失败隔离与旧连接收尾](<.agents/notes/implemented/2026-12-10-mobile-persistence-batching.md>)。
- [续接与单次序列化](<.agents/notes/implemented/2026-12-10-connector-session-hot-paths.md>)。
- [未变化文本段复用与内存代价](<.agents/notes/implemented/2026-12-10-live-message-snapshot-reuse.md>)。
- [额度窄读、不缓存](<.agents/notes/implemented/2026-12-10-relay-quota-narrow-read.md>)。

## 保留的连接基线与未验证项

- `connectionMode`（auto/lan/relay）仍是唯一连接策略入口；配对自动选择策略允许的可用路由，局域网优先。
- P2P 两端内核、协商、触发、换腿、连接卡与 enableP2p 已接线；复用既有重新握手与水位续接。
- 上轮 2026-12-08 记录已证明同一 WiFi 的局域网直连和强制 relay 后切到 P2P；**跨 NAT 未验**，本轮真机只测本地热点且不改线上，不能作为公网直连证据。
- 上轮内置 STUN 外网无应答，尚无本轮证据确认安全组放行；实际网络结果需账号持有人或外网实测确认。
- ARQ 仍无拥塞控制，只有接收窗口背压；P2P 后台保活与 NAT 场景仍沿用现有边界。
- LiveMessage 缓存可能额外保留当前两段平面串；减少累计复制不等于绝对 RAM 下降。
- 诊断 job/presence 全量历史未截断，避免减少诊断功能。SessionStore 的全表排序仍有候选优化，但乱序/同 seq 等价性与真实收益需单独验证。

## 下一步

当前指定手机已装正常优化 release；下一步先让手机保持解锁并恢复真实会话连接，再测端到端补历史、帧时间和内存，之后决定长列表等下一批。补丁版本已准备，先推 main 并等对应 CI 成功，再走 v0.2.27 标签发布；临时工具待清理，测量证据已保存在 docs/performance/2026-12-10，签名密钥不清理。临时基线分支及文件已清理，空目录仍待释放。
