# 2026-12-10 移动端性能热点观测

## 范围

设备型号 `23113RKC6C`，Android 16；Flutter 3.41.9 / Dart 3.11.5 / Android arm64 profile。基线提交为 `e8a72436c3090ddc86c747b3d7ad8c0dce7cc1a8`。两版使用相同临时入口、相同 manifest 和 lock 内容；本目录保留通过完整性校验的机器输出，不包含设备唯一 ID、用户聊天、密钥、VM 地址或 token。

- 每条路径 3 次预热、5 次采样，保留全部原始微秒样本和中位数。
- SQLite 用独立临时数据库，256 条合成独立消息、232996 payload bytes。每轮提交以及关闭重开后逐条核对身份、序号、载荷和水位；用户数据库不作探针输入。
- SQLite 计时包含真实 `StoreItemPersister.persist` 内部查询与原生事务，不包含输入生成、建库、外部校验读取、关闭/重开、网络或客户端 200 ms 批处理等待。
- 流式计时为真实 `LiveMessageAssembler` 的 JSON 解码、追加、每个增量的完整双段快照与消费校验；逐帧 oracle 精确比较不计时。
- 组间时段、锁屏/前台、GC 与系统调度未严格固定。比值是本次热点观测，不能解释为整机、真实会话或稳定统计保证。

## 数据

[汇总](<comparison.json>) 包含全部比值、原始样本引用边界与安装保数据断言。存储对照还保留两个版本相同批大小的结果，以区分批大小收益与适配器本身收益。

| 路径 | 基线中位 ms | 优化中位 ms | 观测比 |
|---|---:|---:|---:|
| 256 条原生提交：1 条/事务 → 64 条/事务 | 1209.427 | 72.709 | 16.63 |
| 长思考后续流：1128 个增量 | 13.370 | 4.824 | 2.77 |
| 交替思考/正文：1000 个增量 | 7.283 | 5.796 | 1.26 |

原始机器记录：

- 模式检查：[基线](<baseline-health-fixed.json>) / [优化](<optimized-health.json>)。
- SQLite：[基线逐条](<baseline-sqlite-1.json>) / [基线批量](<baseline-sqlite-64.json>) / [优化逐条](<optimized-sqlite-1.json>) / [优化批量](<optimized-sqlite-64.json>)。
- 长思考续流：[基线](<baseline-live-reasoning.json>) / [优化](<optimized-live-reasoning.json>)。
- 交替续流：[基线](<baseline-live-alternating.json>) / [优化](<optimized-live-alternating.json>)。

## 未验证边界

界面采集没有满足“解锁且 DSH 在前台”的前置条件，因此没有帧时间或可归因常驻 RAM 结论。更新前 App 已显示端点不可达；本次没有改变宿主/中转、重新配对或发起测试模型请求，不是联网聊天端到端测试。

观测后已恢复同签名正常 release，未卸载/清数据，首次安装和私有数据目录标识保持。该安装不等于公开发版；[v0.2.27 发行](<https://github.com/Imzl-zl/deepseek-harness-mobile/releases/tag/v0.2.27>) 的字节、版本与签名核验结果另见 [发行记录](<release-verification.json>)。
