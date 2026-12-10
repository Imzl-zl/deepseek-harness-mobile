# dsh-mobile 项目状态

> 正式契约在 [docs](<docs/architecture.md>)；因果在决策笔记；稳定命令在 [tools](<tools.md>)。

## 现在（2026-12-10 · App 0.2.27 / Connector 0.1.35 已发布）

- 性能补丁代码提交 `da1fc82659b1e6c118df232499ba295d97096654` 已推 main，[v0.2.27](<https://github.com/Imzl-zl/deepseek-harness-mobile/releases/tag/v0.2.27>) 指向该已验证提交。
- [main CI](<https://github.com/Imzl-zl/deepseek-harness-mobile/actions/runs/48536325105>)、[发行构建](<https://github.com/Imzl-zl/deepseek-harness-mobile/actions/runs/48537877106>)、[npm 发布](<https://github.com/Imzl-zl/deepseek-harness-mobile/actions/runs/48537877590>) 均成功。
- GitHub latest 是 v0.2.27，三 ABI APK 与插件 tgz 齐全；npm latest 为 [dsh-mobile-connector@0.1.35](<https://www.npmjs.com/package/dsh-mobile-connector/v/0.1.35>)，gitHead 与标签代码提交相同。
- APK 应用 ID/签名/大小/SHA-256 已核验；实际 code 为 arm64-v8a 2030、armeabi-v7a 1030、x86_64 4030（SDK ABI 偏移 + Release run30），见 [发行核验数据](<docs/performance/2026-12-10/release-verification.json>)。
- 未新增依赖、基础设施、schema 或用户配置，不减少功能/历史/诊断能力或刷新频率；本次发布不自动部署在线中转，也未重启 DSH 宿主。
- 指定手机先前已原地安装正常优化 release 0.2.26-dev / code29，首次安装与私有数据目录标识保持；这不是 GitHub 新发行的安装记录，本次发布未再次操作手机安装。

## 已落地的热点与正确性

- [EventPersistence](<app/lib/core/event_persistence.dart>) 按既有 64 条 / 200 ms 合并提交；UI/credit 即时处理，按会话分事务、写链串行，失败会话本轮不越过后续批，其他会话继续；关闭/重连排空。
- [存储合并](<app/lib/data/store.dart#L244-L277>) 滚动合并同 itemId 只写最终行，调用/结果字段完整；[同步客户端](<app/lib/core/sync_client_impl.dart>) 旧连接迟到加解密不进入新通道。
- [LiveMessageAssembler](<app/lib/core/live_message.dart#L71-L142>) 复用未变化的双段文本；[瞬时事实](<app/lib/core/recovery.dart#L187-L196>) 写时冻结、读时复用，不新增业务真值。
- [连接器续接](<connector/src/session-buffer.ts#L206-L233>) 只定位缺失后缀，整段连续性验证保持；[anchor](<connector/src/session-subscriptions.ts#L294-L300>) 不重复展开正文。
- [中转额度](<relay/src/accounts/db.ts#L366-L372>) 只读必要列，仍实时查询、无缓存；认证/停用/role、三态和超额判据保持。

## 验证证据

- 新鲜本地 App **2095/2095**、connector **995/995** 并 type/build 通过、relay **196/196** 并 type 通过；Dart format447文件0变化、全量分析0问题。
- 协议 fixtures **454** / loopback **26** / crypto **49** / P2P **42**、平台边界 **1051**、尺寸、RPC单调用、图标、脚本路径、diff-check 通过。
- 核心类仍61方法，文件尺寸预算收紧到2000。两条旧连接在途故障、失败不越过、同批字段合并均先红后绿；真封箱 → 分域SQLite → 关闭/重开完整。
- 桌面五轮中位：独立256消息 990.020 → 23.549ms，工具256事件 952.619 → 19.099ms；事务256→4。
- connector 对原 HEAD 44,595次buffer与15个订阅trace差分一致；10k全展开21.495→10.623ms；尾补1条seq读取10003→2，全重放仍O(N)。
- [去标识化真机原始证据](<docs/performance/2026-12-10/README.md>) 已版本化：native256条旧256事务1209.427→新4事务72.709ms；长思考1128delta13.370→4.824ms；交替1000delta7.283→5.796ms，完整性验证一致。
- 这些仅是热点观测；组间锁屏/前台、GC和调度未严格固定，不是整机/联网业务倍数。UI帧时间与可归因RAM仍未完整实测，已在发行说明明示。

## 清理与边界

- 临时基线 Git 登记/分支/全部文件/空目录及父目录已清理；占用者确认为本轮 ADB 目录句柄，无转发时重启该开发服务后释放，ADB与设备识别已恢复。
- 本轮 [生成证据](<docs/performance/2026-12-10/comparison.json>) 保留在docs；app/build的临时探针、测试APK、下载核验副本与日志已清除。签名密钥/配置内容未变，依赖、Windows插件链接及历史协作备份保留。
- Live文本缓存可能额外保留当前平面串，不宣称绝对RAM下降；诊断全量历史未截断。SessionStore增量排序仍是候选。
- connectionMode仍唯一策略入口；P2P内核/协商/换腿已接线，跨NAT未验证；先前STUN外网无应答尚无新放行证据，本次未改在线服务。

## 下一步

保持手机解锁并恢复真实会话连接后，再验证联网补历史、滚动帧与内存；之后决定长列表等下一批优化。发布不等于在线中转已升级。
