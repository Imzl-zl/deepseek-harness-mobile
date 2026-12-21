# docs 文档标准

## 结构分层

- `architecture.md`:骨干预览,只做总导航,不写具体类型细节。
- `subsystems/`:子系统规范,承载真实类型声明与契约。
- `cookbook/`:操作实操,每步带编号和精确验证命令。
- `postmortem/`:事故复盘,真实踩雷记录、时间线、止血措施。
- `adr/`:项目决策的编号记录,保存取舍、代价、状态与取代关系;不受下面的“只记当下事实”约束。

一事一归宿:上层只放单行链接,细节永远下沉到专属目录。

## 去废话守则

1. 除 `adr/` 外只记当下事实,严禁「以前 / 现在 / 不再 / 改名为」这类变迁叙述。历史属于 git;项目决策的因果与沿革属于 `adr/`,迁移前的冻结证据在 `.agents/notes/archived/`。
2. 严禁人肉手抄生成物:能由源码或 AST 推导的 API 列表、配置清单必须由代码生成,文档只负责圈定插槽。
3. 文档里的代码块必须能真实编译或运行通过。
4. 字数上限与超限处置:**下沉迁移 → 精简浓缩 → 申请提额**,按此顺序,不允许先删约束。

## 本仓 `docs/` 的现状文档

| 文档 | 职责 |
|---|---|
| `README.md` | 文档地图：三分钟看懂怎么跑、按任务找文档、连不上时的排查顺序 |
| `design-and-tech-plan.md` | 设计与技术基线(总纲):定位、架构、技术栈、设计 token、逐屏规格、授权与动效规则 |
| `settings-porting-notes.md` | 设置项逐项搬运清单(42 项:搬 / 只读 / 不做 / 必须分叉) |
| `plugin-and-jobs-notes.md` | 插件体系与后台任务的移动端边界(含插件页为何无法通用渲染、Schemastery 过线范围) |
| `standalone-mode-notes.md` | 本机运行模式(不连电脑)调研与设计草案 |
| `subsystems/remote-channel.md` | 远程通道子系统规范:信封、配对与鉴权、端到端加密、修订号与恢复语义、存储边界、推送与前台优化 |
| `subsystems/adaptive-layout.md` | 手机与平板自适应布局:手机 3 Tab 壳、768dp 平板 296dp 常驻分栏、首页双视图、统一会话面板 Sheet 与底部 Dock 收敛 |
| `cookbook/ui-redesign-v3-plan.md` | 全端 UI 重构 v3（Crisp Ocean Craft）执行方案:手机 3 Tab + 平板双栏 + 电脑端插件弹框的视觉规范与 Phase 0–6 切片 |
| `channel-review-notes.md` | 远程通道方案评审:优越性对照、DSH 侧关键事实与行号、协议待补六条、平台侧事实、可复现实测与证据等级 |
| `mobile-surface-roadmap.md` | 移动端界面接线路线图:不变量(手机=Web 的接口透传,不重新设计)、三扇门、全景清单、接线顺序、单方法接线清单、已知陷阱 |
| `subsystems/connector-and-relay.md` | 电脑侧桥接与中转的落地设计:工程配置与版本基线、目录与生命周期、存储 schema、中转接口与限流、里程碑 |
| `subsystems/relay-accounts.md` | 中转账号与准入:注册登录、会话与 CSRF、邮箱验证码与 SMTP、电脑令牌首连绑定、按账号限电脑数与月流量、控制台与管理台 |
| `subsystems/app-channel-client.md` | 手机端通道客户端设计:core 分层与签名、连接/订阅状态机、渲染性能对策、三端平台能力(`lib/platform/`)、UI 接线点、测试策略 |
| `cookbook/channel-bootstrap.md` | 开工实操:从零到真机连通的编号步骤与精确验证命令 |
| `cookbook/relay-on-a-server.md` | 在服务器上用 Docker 跑中转(公网 wss):令牌签发、compose、Caddy、连接器与手机两端验证 |
| `cookbook/direct-p2p.md` | 不经服务器:两条路(Tailscale 打洞 / 公网 IPv6)、如何证实真在点对点、为什么 App 不内置打洞 |
| `cookbook/mobile-tablet-ui-redesign.md` | 手机与平板 UI 重构实施手册:技术栈红线、尺寸棘轮策略、全元素规格、Phase 0–5 切片与验收门禁 |
| `subsystems/app-platform-boundaries.md` | 手机端多端边界:核心零平台分支、平台实现只住 `lib/platform/`、可机械判定的边界规则与校验命令 |
| `subsystems/blank-session-hero.md` | 新会话页(blank 会话的 hero):落到这一屏的条件、结构、三样数据与标签链、写路径、有意偏离、验证 |
| `subsystems/subagent-page.md` | 子智能体页:目录树(直接子级 + 展开才懒加载)、三态、行规格、子会话头部条与切换、一次性/未知的只读状态框、已知差异 |
| `subsystems/agent-team.md` | 共享任务板与开关(Agent Teams):`agentTeam` 投影形状、哪三样是宿主的判断、tab 与开关何时出现、子会话为何是空板、界面规格、`team.setEnabled` 的写法与边界 |
| `subsystems/trajectory-page.md` | 轨迹页:每轮一行、10dp 三泳道与常驻图例、投影数据与详情 sheet |
| `subsystems/input-focus.md` | 输入焦点:输入法只许用户点输入框引起、五个页面级转换点的收口、判据与已知副作用 |
| `subsystems/session-ordering.md` | 会话与项目的顺序:谁拥有(会话=电脑侧、Web=浏览器本地)、拖动反馈规格(插入线/扫到即显示/松手提交最后格)、边界 |
| `subsystems/running-cues.md` | 运行中动效:扫光参数(1.5s/0.3s/steps48/105°)、运行条与活时钟、"在跑吗"的事件流判据、有意不做 |
| `subsystems/type-scale.md` | 字号:两层倍率(系统 × App 四档 0.9/1.0/1.15/1.3)、为什么是等比而不是"只放大内容"、角色表、图标跟随、定高改 minHeight、已知边角 |
| `subsystems/tool-views.md` | 每步视图:bash/read/edit 三张专用卡的数据来源(meta 与状态标记)、渲染规格、其余工具**有意不做**、已知缺口 |
| `subsystems/settings-and-versions.md` | 电脑侧设置:`settings.describe`/`update` 的请求形状、两张 allowlist、手机侧三行与判据 |
| `subsystems/turn-groups.md` | 轮组:边界来自条目自己的轮号、折叠藏过程留结论、什么时候可折、"工作步骤收起时机"两档、与 DSH 的差异与已知边界 |
| `subsystems/usage-page.md` | 用量页:一页五块(总量+构成条 / 四格分项 / 7·30·90 天活动热力图 / 可折叠项目段 / 扁平兜底)、`usage.summary` 的字段与口径去向(总量读列表行提示、按天活动按窗口另拉)、与 rikkahub 形态的两处有意偏离、已知边界 |
| `subsystems/notifications.md` | 通知与后台保活:起服务的三条判据(后台 + 通知权限 + 服务态)、前台服务类型为何是 `remoteMessaging`、三类提醒的触发源与"审批可直接答"、撤销口径、`dsh/notifications` 通道、渠道归属、已知边界 |
| `subsystems/composer-mentions.md` | 输入栏的候选面板(`@` / `/`):四种候选与插入文本、触发判据三条(与宿主 `TEXT_REF_RE` 对齐)、面板形状(浮层/分组/列表行/图标三档)、drill 与面包屑的判据、底部预算给出的高度上限、三态、通道层参数、能力位与已知边界 |
| `subsystems/attachments.md` | 图片附件:上行选图/手机侧压缩、两条上限与两个主人、明确不判的两条、下行 `attachment.read` 回看与缩略图/lightbox | |
| `subsystems/html-preview.md` | HTML 沙箱预览:对话代码块与文件页入口、Android 原生 WebView 离线沙箱边界、未接入平台的明示 |
| `subsystems/files-page.md` | 文件页:工作区目录浏览 + 文本分页预览、路径规则(相对工作区、`scope` 走宿主 lookup)、不接 `readBytes` 与工作区 `changes` 流、三态与已知边界 |
| `subsystems/changes-card.md` | 改动卡:数据来自桌面 `workspace/changes` 记录、条目身份按轮、标题/行/折叠/截断规则、三态、能力位与已知边界 |
| `subsystems/session-fork.md` | 分支:坐标是收口 seq、`session.fork` 的请求/应答、标题后缀规则、别名与列表刷新、失败与重复点击 |
| `subsystems/prose-file-mentions.md` | 正文提及:什么算提及、词汇表来源、唯一命中/惰性、行内代码与围栏规则、点开走 `openFile`、已知边界 |
| `subsystems/connect-landing.md` | 连通落点:宿主没有"当前会话"、四档落点规则(`last_session` → 在跑的 → 最新 → 空白)、"在跑"怎么显示、已知边界 |
| `subsystems/goal-bar.md` | 目标条:`goal` 投影的三态与不画条的三种情况、阶段与动作矩阵、四个动作走 `/goal …` 的命令行、`goal/change` 即重读、与 DSH 的四处有意偏离 |
| `subsystems/ui-state.md` | UI 状态:三类主人(host / 落盘同构 / 设备本地)、`device.*` 与 `host.*` 键方案、迁移与清理、门槛唯一入口、连接瞬间的复合状态 |

## 引用纪律

- 引用 DSH 行为必须给 `packages/...:行号`;行号会漂移,改文档时**顺手核对被引行**是否仍指向该内容。
- 查不到就写「未找到」,禁止以"通常如此"代替证据。
- 四份文档互相引用时用相对路径 + 章节号,不用绝对路径。
- 引用非本仓参考实现(Agents-Anywhere / DSH / rikkahub)时给绝对路径:`仓库根\相对路径:行号`。

## 字数预算

- `design-and-tech-plan.md` ≤3,000 词(当前约 2,990,已到上限;新增内容一律先下沉到专项文档)
- 分析类文档(`*-notes.md`)≤5,500 词
- 本文件 ≤1,320 词
