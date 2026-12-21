# Agent Note: 已验证提交才打补丁标签，资产核验后再设 latest

Status: implemented
Date: 2026-12-10

## Problem

性能热点的局部观测不能替代代码门禁、CI、签名与发行完整性。既有 release 工作流会先上传 tgz 并创建发行，APK 后完成；在这段窗口内曝光 latest 会让用户看到缺包的发行。清理忽略目录也不能顺手删掉签名密钥或有效证据。

## Decision

沿用现有 Actions，不新增工作流/服务：性能补丁为 App0.2.27 / Connector0.1.35，只在当前提交的 main CI 完整成功后打 v0.2.27；资产不齐期间标 prerelease/非latest，三APK与tgz核验通过后才恢复正式latest。

准入证据：

1. 代码提交 da1fc82659b1e6c118df232499ba295d97096654 的 [main CI](<https://github.com/Imzl-zl/deepseek-harness-mobile/actions/runs/48536325105>) 完整成功，新鲜本地全套和独立只读审查也通过；标签不包含未验证代码。
2. [发行](<https://github.com/Imzl-zl/deepseek-harness-mobile/actions/runs/48537877106>) 与 [npm发布](<https://github.com/Imzl-zl/deepseek-harness-mobile/actions/runs/48537877590>) 成功且 sourceSha 相同；npm registry版本/latest/gitHead一致。
3. 三架构APK的应用ID、versionName、实际versionCode、签名、大小与SHA-256分别核验。code为SDK偏移+run30；插件tarball版本/必要入口/无临时或密钥内容核验。记录在 [发行数据](<../performance/2026-12-10/release-verification.json>)。
4. 热点比值和UI/可归因内存/联网未完整实测的范围写入Release notes，不以CI绿替代实际业务证据。
5. 清理只限已确认的生成目录，保留去标识化证据、源码、依赖、签名和历史备份。空基线的error32先定位真实ADB目录句柄，再核对本轮创建/无转发；只重启该开发服务释放目录，不停DSH宿主或未知进程。

## Alternatives considered

1. **一推代码就打标签。** 最强理由：发版最快，工作流本身会构建。为何被否：不能满足维护者“没问题再发”的条件；发布阶段不是全量回归，先用同提交main CI做门禁。
2. **只有tgz时就直接latest。** 最强理由：完全沿用自动发行创建行为，不需手动状态切换。为何被否：用户会拿到缺APK的半套发行；临时控制曝光即可，无需重写工作流。
3. **删整个工作区的忽略文件或强停所有Java/ADB/Harness。** 最强理由：清理容易彻底。为何被否：密钥、依赖与其他活跃任务不是废弃物；只处理已确认范围和真实持有者，原生error32不是猜进程身份的证据。
4. **只信Actions成功，不下载核验。** 最强理由：省下载时间，runner已构建。为何被否：签名或资产内容仍可能不符原安装；核验发行字节与registry是另一个真实边界。

## Consequences

- 收益：v0.2.27与npm0.1.35已正式latest，三APK/tgz齐全；源提交、CI与发行数据可追溯，不增加运行时基础设施或功能边界。
- 收益：临时工作树与本轮生成产物已清理，密钥/配置内容保持，证据有唯一版本化归宿。
- 代价：需要等待CI、发行、下载签名核验；本地gh批量下载曾长期零字节，最终自行成功，没有重写或重复上传发行资产。
- 代价：发行说明必须保留合成热点和真实业务缺口；此发行不自动部署在线中转，也不声称手机已安装新公开版本。
