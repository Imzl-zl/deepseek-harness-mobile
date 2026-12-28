/**
 * 方法面：信封、封闭方法集与分发（契约 §5.7）。
 *
 * 三条规则在这里被做成代码，而不是留给每个 handler 自己记得：
 *
 * 1. **方法名是封闭集**。不认识的方法回 `connector/unsupported`（能力不存在），
 *    而不是抛错断连 —— 手机端据此置灰按钮，不用错误码试探。
 * 2. **标了幂等键的方法必须带键**。§5.7 的表里 `session.prompt` / `interaction.respond` /
 *    `settings.update` / `credentials.set|unset` 都带键；漏了键的重发会变成**第二条消息**
 *    或**第二次授权**，那正是不变量 I8 要防的。所以在分发前就拦下，别指望 handler 自己查。
 * 3. **结构化错误不关连接**（§9）。分发器**从不抛**：所有失败都变成 `ok:false` 的信封。
 *    连接层的关闭只留给协议级错误（帧不合法、重放、握手未完成）。
 */
import { isErrorCode, ProtocolError, type ErrorCode } from './errors.js'
import { isSnapshotDigest } from './snapshot-digest.js'

/** 契约 §5.7 的方法表。顺序与文档一致，便于对照。 */
/**
 * 契约 §5.7 的方法表。**与契约逐字对应**(顺序也一致,便于对照)。
 *
 * 契约里没有的,这里也不要有:`isMethod` 放行一个契约外的方法,分发器只会回
 * `connector/unsupported`——那会让"这个方法不存在"看起来像"这个方法还没实现",
 * 而手机上多一个必然失败的按钮。所以 2026-10-09 把三个已从契约删掉的名字
 * 一并清了出去:`interaction.list`(待处理集合是投影,没有独立查询)、
 * `devices.revoke`(吊销不是方法,名册写入方本来就是电脑侧)、
 * `push.configure`(推送本期不做,调不通)。
 */
export const METHODS = [
  'session.create',
  // 在一轮的收口处**分支**出一个新会话（契约 §5.7）。**与 Web 同一个 DSH 方法**：
  // `SessionController.fork({sessionId, atSeq})`（`session-controller/src/index.ts:432-443`，
  // 请求/应答 `types.ts:300-312`）。`atSeq` 缺省 = 宿主取"最近一个已完成轮次前缀"。
  // 标题后缀**不是宿主参数**：宿主 fork 没有 `increaseTitle`，Web 是客户端服务层
  // 读源标题 → fork → `rename` 做的（`client/sessions/service.ts:463-487`），连接器照同一步。
  // **不带幂等键**：宿主 fork 没有键，桌面也每点一次建一个；重复点击由界面在途禁用兜
  // （加一个键等于在指令层发明"同键同子会话"的语义）。
  'session.fork',
  'session.list',
  'session.subscribe',
  'session.unsubscribe',
  'session.page',
  'session.prompt',
  // 给**可继续**子会话投递一条人写的消息。子会话不能用 `session.prompt`：
  // 宿主会拒成 `internal: session "…" is owned by subagent routing`
  // （2026-10-21 真机实测）。DSH 的入口是 `subagents.prompt`
  // （`packages/subagent/subagent/src/index.ts:447` 的 `@Remote('prompt')`）。
  // 父级从清单行取（`parentSessionId`），与 `follow` / `page` 的地址同一个出处。
  'subagent.prompt',
  'session.cancel',
  'session.refetch',
  // 排队项变异：编辑 / 删除 / 插话（Web 排队 dock 的三个行内按钮）。
  // **与 Web 同一个 DSH 方法**：`sessionController.updateQueue`
  // （`@Remote('updateQueue')`，`session-controller/src/index.ts:462-465`）。
  // 队列内容不在这个方法里 —— 它在 `inbox` 投影（随 `session.projections` 到手机）。
  'session.updateQueue',
  // 模型目录：只读。手机据此建选择器，显示的名字与电脑侧同一份真值
  // （DSH 的 `session/modelCatalog`，见 `dsh/models.ts` 的文件头）。
  'session.modelCatalog',
  // 切这个会话的模型。**与 Web 用同一个 DSH 方法**（`session/select-model`），
  // 没有第二套接口 —— 已核实 Web 侧调的就是它
  // （`packages/client/ui-model-selection/src/client/directory.ts:98`）。
  // 语义见 `dsh/sessions.ts` 的 `selectModel` 注释：当前会话立即生效、
  // 以后新建的 agent 默认跟随、**不改别的会话**。
  'session.select-model',
  // 会话投影：**一个方法打开全部只读面**（模型选择 / 权限档 / 子智能体目录 /
  // 交付物 / token 用量 / 统计 / 轨迹 / 待办 / 目标 / 计划 …）。
  // 为什么不是每面一个方法，见 `dsh/projections.ts` 的文件头。
  'session.projections',
  // **跨会话用量汇总**（只读）。DSH 没有这个接口 —— `tokenUsage` 投影是
  // 单会话的（`token-meter/src/usage-projection.ts:56-63` 的 state 是
  // `{totals, last:{turn, step, buckets}}`），所以这一层自己聚合：
  // 遍历 visible 会话读 `tokenUsage` 求和。聚合规则与"为什么不做本地记账 /
  // 为什么不做推送"见 `.agents/notes/proposed/2026-10-19-cross-session-usage-summary.md`。
  // 按 `sessionProjections` 能力位挂（缺了不出现，与 `session.projections` 同）。
  'usage.summary',
  // 权限预设清单（只读）。**与 Web 同一个 DSH 方法**：
  // `permissionPresets.catalog()`（`@Remote('catalog')`，
  // `packages/interaction/permission-presets/src/index.ts:292`）。
  // 预设表是**部署可配**的（`bundle/base/cordis.patch.yml:262-271`），
  // 所以名单只能从电脑侧取，手抄一份就是第二份真值。
  'permission.catalog',
  // 切这个会话的权限预设。写路径是 DSH 的 `/permission <档位>` 斜杠命令
  // （`permission-presets/src/index.ts:255-276`，DSH 注释原话
  // "the one write path a web client uses"），Web 侧经
  // `remote.commands.execute` 调它（`ui-permission-presets/src/client/index.ts:126`）。
  // 当前值不走这个方法读 —— 它在 `permissions` 投影里，随 `session.projections` 到手机。
  'permission.switch',
  // 通用命令门：跑一条**斜杠命令**，名字的合法性由宿主的 `find(agent,name)` 决定
  // （连接器不再有名单，见 `handlers.ts` 上那段注释）。**与 Web 同一个 DSH 方法**：
  // `commands.execute`（`interaction/commands/src/index.ts:360`），Web 侧落到
  // `remote.commands.execute(sessionId, line, [])`
  // （`session-controller/src/client/sessions/session.ts:388`）。
  // 手机侧只有一处分流：命令走这里、普通消息走 `session.prompt`、
  // 子会话恒走 `subagent.prompt`（`app/lib/model/command.dart`）。
  'command.execute',
  // 技能目录（只读，契约 §5.7）：桌面 `/` 菜单的另一半 —— 这一会话可见的技能，
  // 与命令表拼在同一个候选面板里（`ui-skill/src/client/index.ts:171-184`）。
  // **与 Web 同一个 DSH 方法**：`sessionSkillCatalog.list({sessionId}, signal)`
  // （`session-controller/src/skill-catalog.ts:35-36` 的 `@Remote`，namespace `skills`）。
  // 宿主已经滤成"用户可调用"；手机只用来画 `/` 菜单那一列，选中就是插一条
  // `/名字`（技能不是命令：它在 DSH 里是被引用进消息的文本，不是一次 execute）。
  // 按 `caps.skills` 挂（`dsh/caps.ts` 的 `skillsAvailable`）。
  'skill.catalog',
  // `@` 候选的两个只读面（契约 §5.7）。**与 Web 同一对 DSH 方法**：
  // 文件 / 目录 `fileReferences.list(agent, query, signal)`
  // （`packages/context/file-reference/src/index.ts:41-45`），
  // 会话 `sessionReferenceResolver` 的 `@Remote('candidates')`
  // （`packages/context/session-reference/src/index.ts:283-297`）。
  // 两者都**只透传**：候选上限交给宿主（`candidateLimit`），我们不截断、不缓存；
  // 空结果是空数组。手机只把 `mention` 当不透明文本插进输入框。
  // 按 `caps.references` 挂（`dsh/caps.ts` 的 `referencesAvailable`）。
  'refs.files',
  'refs.sessions',
  // 会话图片附件（只读，契约 §5.7）：按 `attachment` 引用向宿主要一份压缩到手机显示档位
  // 的图片（`thumb` = 480px / `preview` = 1600px），宿主 `readImageRequest` 自带缓存与
  // WebP/JPEG 压缩（`packages/attachment/attachment-local/src/request-image.ts:221-253`）。
  // 按 `caps.attachments` 挂（`dsh/caps.ts` 的 `attachmentsAvailable`）。
  'attachment.read',
  // 工作区文件（契约 §5.7）：目录清单 + UTF-8 文本按行分页。
  // **与 Web 同一对 DSH 方法**：`workspaceFiles.list` / `read`
  // （`packages/api/workspace-files/src/index.ts:384,253`），线上都是
  // `(workspaceFileScope, location: {path, hostId?}, ...)`（`types.ts:14-19`）；
  // scope 由宿主自己的 `workspaceFileScope` lookup 按 sessionId 解析（`:223-230`）。
  // **`readBytes` 与 `changes` 不接**：前者原样字节撞单帧预算（契约 §40），
  // 后者是另一条订阅面 —— 见 `dsh/files.ts` 的文件头。
  'file.list',
  'file.read',
  // 改动面（契约 §5.7）：一个 `workspace/changes` 事件宣告的改动记录（这一轮改了哪些文件、
  // 各增删多少行、是不是二进制 / 超大）。**与 Web 同一个 DSH 服务**：
  // `workspaceChanges.summary(sessionId, seq)`（`workspace-changes/src/index.ts:116-120`、
  // 类型 `types.ts:79-97`）；浏览器侧的 `/api/changes.summary` 只是它的 HTTP 适配
  // （`ui-deliverables/src/present-open.ts:131-139`），我们**不代理那条路由**。
  // 坐标是 **`seq`**（`workspace/changes` 事件），路径是记录自带的字段、不是查询键
  // （diff 才按 `seq` + `files` 下标取，见 `types.ts:88-96`）。
  // 按 `caps.changes` 挂（`dsh/caps.ts` 的 `changesAvailable`）。
  'file.changes',
  // 一个改动文件的**逐行比对**（契约 §5.7）。同一个宿主服务：
  // `workspaceChanges.diff(sessionId, seq, index, signal)`（`types.ts:88-96`）。
  // 坐标同样是 **`seq` + 下标**；应答是 `text | binary | oversized` 的判别联合
  // （`types.ts:56-76`）。超长时按桌面的 5000 行裁并明说（`dsh/changes.ts` 的常量）。
  'file.diff',
  // 插件清单与启停（契约 §5.7）：`pluginManager` 的三个 `@Remote` 里只用两个
  // （`listPlugins` / `setPluginEnabled`，`packages/boot/plugin-manager/src/index.ts:439,796`）。
  // 行字段以 `PluginInfo` 为准、不翻译；启停回**回读后的真值**与宿主的 `application`。
  // **安装 / 卸载 / 升级（`installBundle` / `removeBundle` / `updateBundle`）不做**：
  // 它们动 profile 的 `package.json` 与 `pnpm-lock`，失败面手机上修不了。
  'plugin.list',
  // 包清单（只读）：卸载按**包名**走（`removeBundle(name)`），而 `plugin.list` 给的是
  // Loader entry 行 —— 两者不是一回事（一个包可以带多行）。宿主 `listBundles` 在
  // `packages/boot/plugin-manager/src/index.ts:463`。
  'plugin.listBundles',
  'plugin.setEnabled',
  // bundle 级启停（rc5 `setBundleEnabled`）：官方可选 bundle 的开关。
  'plugin.setBundleEnabled',
  // 官方内置插件配置：显式 registry 的读 / 写（ADR-0415）。
  'plugin.builtinConfigs',
  'plugin.saveBuiltinConfig',
  // 安装 / 卸载 / 取消 / 看进度（`packages/boot/plugin-manager/src/index.ts:835,972,982,999`）。
  // **发起即返回 + 轮询**：宿主这两个方法会跑 pnpm 并等它结束，远超 §10 的 60 s 请求超时。
  // `requestId` 就是幂等键（与宿主按 requestId 记控制块同一个 id）。
  // **进度不新开帧**：轮询 `plugin.installStatus`，数据来自宿主的
  // `plugin-manager/install-state` / `install-log` 事件（只留尾部并明说截断）。
  'plugin.install',
  'plugin.installStatus',
  'plugin.cancelInstall',
  'plugin.remove',
  // Agent 预设目录（只读）。**与 Web 同一个 DSH 方法**：
  // `agentPresets.remoteExportList()`（`@Remote('list')`，
  // `packages/preset/agent-preset-registry/src/index.ts:194-198`），
  // 返回 `{presets:[{id, name?, description?, isDefault, broken?}]}`（`types.ts:8-25`）。
  // 手机 hero 上那枚模式 chip 读它 —— 部署可以自己声明预设，所以名单只能从电脑侧取。
  // **只加读不加写**：选预设走 `session.create({agentPreset})`（见 `dsh/agent-presets.ts`）。
  'agentPresets.list',
  'interaction.respond',
  'job.list',
  'job.follow',
  'job.unfollow',
  'job.kill',
  'settings.describe',
  'settings.update',
  'credentials.set',
  'credentials.unset',
  'devices.list',
  // 工作区面：会话列表**按它分组**。Web 的侧栏是 工作区(项目) → 该项目下的会话，
  // 而"会话属于哪个工作区"只存在于 `WorkspaceView.sessionIds`
  // （`packages/api/workspace-controller/src/types.ts:18-30`）——
  // `SessionSummary` 里**没有** workspaceId，所以手机要照 Web 分组只能读这里。
  //
  // 写入面（都是 Web 侧栏本来就有的动作，API 均已核实）：
  // - 同工作区内重排：`insertSessionBefore`（`index.ts:186-188`，DOM insertBefore 语义，
  //   跨工作区会被拒成 `workspace/move-invalid`）；
  // - 置顶 / 取消置顶：`pinSession` / `unpinSession`（`index.ts` 的两个 `@Remote`，
  //   返回 registry 全局的 `{pinnedSessionIds}`）；
  // - 改名 / 删除工作区：`rename` / `delete`（`workspace-controller/src/index.ts:126,166`
  //   → `commands.ts:83-93,145-152`）。**新建工作区仍不做**：手机上要输一个宿主目录路径，
  //   那是电脑上的事（`create` 的 `path` 必须是宿主已存在的目录，
  //   `commands.ts:57-76` 会去 realpath 校验）。
  'workspace.list',
  // 归档 / 取消归档。`stopActivity` 见 `dsh/workspaces.ts` 的注释：不带它时
  // 有活动在跑的会话会被拒（`workspace/session-active`），带上才停活动。
  'workspace.archive',
  'workspace.unarchive',
  'workspace.insertSessionBefore',
  // 工作区在注册表里的**显示顺序**（拖动侧栏项目头）。DSH 的
  // `insertBefore`（`workspace-controller/src/index.ts:176-178` → `commands.ts:159-172`），
  // 请求 `{workspaceId, beforeWorkspaceId?}`，返回**整份**新顺序 `{workspaceIds}`。
  'workspace.insertBefore',
  'workspace.pin',
  'workspace.unpin',
  // 改名 / 删除工作区注册。失败语义原样过线（都在 `ERROR_TABLE` 里）：
  // 空标题 `gateway/bad-request`、认不出的 id `workspace/not-found`。
  // DSH 0.4 的 rename 允许重名（`commands.ts:78-93`），不再发 `workspace/name-conflict`
  // —— 那个码留给旧连接器，仍在 `ERROR_TABLE` 里。
  'workspace.rename',
  'workspace.delete',
  // 端点自报：当前可拨的地址表（中转 + 局域网直连）。只读。
  // 手机据此建"连接方式"列表，并在 IP 变了之后自愈 —— 详见 `endpoints.ts` 的文件头。
  'endpoint.describe',
  // Agent Teams 的**开关**（契约 §5.7）。这是 Team 唯一的写入面：只改根会话的
  // `team/mode`（宿主 `TeamService.setEnabled`，`packages/team/agent-team/src/index.ts:111-118`），
  // 不建/改/删任务 —— 任务由智能体自己在对话里创建。
  // 语义与 Web 一致：Web 在模型菜单里调 `remote.agentTeams.setEnabled(sessionId, enabled)`
  // （`ui-agent-team/src/client/mount.ts:43`）；我们经 gateway 转一次，
  // 让 `agent` 这个 lookup 由宿主自己解析（否则"要不要 resume 一个不在内存里的会话"
  // 就成了我们的决定，见 `dsh/team.ts` 的文件头）。
  'team.setEnabled',
  // P2P 打洞协商（契约 §5.7，规范 `docs/subsystems/p2p-direct.md` §1）。
  //
  // **信令走这条既有 E2EE 通道，不给中转加任何路由**：候选地址与 `punchKey` 只在
  // 密文里过线，中转看不到（它仍只转发与记账）。手机在中转 `serving` 之后发起。
  //
  // 应答是"我方候选"，不是"打通了"：打洞在后台继续，成功后电脑侧自己起一条连接
  // （见 `transport/p2p/negotiator.ts`）。按 `caps.p2p` 挂
  // （`config.ts` 的 `p2pAvailable`：模式 auto 且没被 `enableP2p` 关掉）。
  'p2p.negotiate',
  'sync.hello',
  'repo.info',
] as const

export type MethodName = (typeof METHODS)[number]

const METHOD_SET: ReadonlySet<string> = new Set(METHODS)

/**
 * 带幂等键的方法（§5.7 的「幂等键」列非空的那几个）。
 *
 * `interaction.respond` 的键是**手机那张卡的 `itemId`**（审批 `i:<approvalId>`、
 * 提问 `t:<callId>`，载荷是答案批次而非标量决策）—— 键由手机侧组装
 * （`app/lib/data/app_model.dart` 的 `respondInteraction`），这里只要求**必须带**一个。
 */
export const IDEMPOTENT_METHODS: ReadonlySet<MethodName> = new Set([
  'session.create',
  'session.prompt',
  // 子会话投递同样是用户指令：重发不该在子会话里落成两条用户消息。
  // 宿主自己也按 `requestId` 去重（持久在被接受的那条消息上），但键仍由这里强制 ——
  // 与 `session.prompt` 同一条两级纪律。
  'subagent.prompt',
  'session.select-model',
  // 排队项变异是用户指令：重发不该把同一项编辑两次 / 删两次。
  // （ steer 的重复由 DSH 自己收束 —— 项一旦离开队列就 `queue-item-not-found`。）
  'session.updateQueue',
  // 切权限是用户指令：重发不该落两条 `command/run` / `command/done`
  // 生命周期事件，也不该把预设应用两遍。
  'permission.switch',
  // 跑一条命令是用户指令：重发不该落两遍 `command/run` / `command/done` 生命周期
  // （那是两张命令卡），也不该把命令的副作用做两遍。
  // 键只覆盖"同键合流 + 24 h 内命中缓存"；崩溃窗口里的重发**只**靠这张幂等表
  // （表落盘在 `dsh_mobile_core.json` 的 `dedupe`）。DSH 自己不按 rpcId 去重，
  // 所以这与桌面 Web 是同一个暴露面 —— 见 `handlers.ts` 命令门注释里的"代价"第 2 条。
  'command.execute',
  'interaction.respond',
  'settings.update',
  'credentials.set',
  'credentials.unset',
  // 启停插件是用户指令：重发不该把同一行的 profile patch 写两遍 / 热重载两轮。
  // 它天然按目标态幂等（同一个 `enabled` 落到同一个终态），键仍由这里强制。
  'plugin.setEnabled',
  // bundle 启停与行级启停同一个口径：按目标态幂等，键仍强制。
  'plugin.setBundleEnabled',
  // 内置配置保存是用户指令（一次 mutate 可能改多个字段）：键强制。
  'plugin.saveBuiltinConfig',
  // Team 开关是用户指令：重发不该落两条 `team/mode`（宿主自己按"当前值是否相同"收束，
  // `agent-team/src/index.ts:116` 只在档位变了才 append；指令层不靠它兜，键仍由这里强制）。
  'team.setEnabled',
  // 安装 / 卸载带键，而且**键就是任务句柄**：同一次操作重发不能起第二遍 pnpm。
  // （取消不带键：重复取消落到同一个终态 `not-running`。）
  'plugin.install',
  'plugin.remove',
  // 归档是用户指令：重发不该落两次（宿主侧幂等，但指令层不靠它兜）。
  'workspace.archive',
  'workspace.unarchive',
  // 重排与置顶同样是用户指令，且**天然按目标态幂等**：重发同一条
  // `insertSessionBefore` / `pin` / `unpin` 落到同一个终态。
  // 仍然要键 —— 与 `workspace.archive` 同一条纪律：指令层不靠宿主幂等兜底。
  'workspace.insertSessionBefore',
  // 工作区排序同理：重发同一条落到同一个终态，但键仍由这里强制。
  'workspace.insertBefore',
  'workspace.pin',
  'workspace.unpin',
  // 改名 / 删除是用户指令：重发不该多落一次。
  // 改名天然按目标态收敛（同一个 title 落到同一个终态，宿主还判"与自己的名字相同
  // 就不落盘"，`commands.ts:80-83`）；删除第二发会得 `workspace/not-found`，
  // 那是**已经删掉了**的意思 —— 有键才能让重发在指令层就收住，不把这条报错弹给用户。
  'workspace.rename',
  'workspace.delete',
])

export function isMethod(value: unknown): value is MethodName {
  return typeof value === 'string' && METHOD_SET.has(value)
}

export function requiresIdempotencyKey(method: MethodName): boolean {
  return IDEMPOTENT_METHODS.has(method)
}

/** 手机 → 电脑的请求信封（封在 `box` 里）。 */
export interface RequestEnvelope {
  method: string
  params?: unknown
  /** 幂等键；哪些方法必须带见 {@link IDEMPOTENT_METHODS}。 */
  requestId?: string
  /**
   * 可选：客户端手里那一包的**内容摘要**（契约 §5.7、`protocol/snapshot-digest.ts`）。
   *
   * 只对只读快照方法有意义（{@link acceptsSnapshotDigest}）；别的带上也合法，
   * 只是不参与比对。**不在这里判"这个方法认不认"**：那要等分发完（方法名是封闭集，
   * 但不认识的方法要回 `connector/unsupported` 而不是 `bad-frame`）。
   */
  digest?: string
}

/** 电脑 → 手机的应答信封。**失败也是一个正常应答**，不是断连理由。 */
export type ResponseEnvelope =
  | { ok: true; result: unknown }
  | { ok: false; code: ErrorCode; message?: string }

/** 解析请求信封。**只解析形状**；方法是否认识留给分发器（那样能回 unsupported 而不是断连）。 */
export function decodeRequest(box: string): RequestEnvelope {
  let parsed: unknown
  try {
    parsed = JSON.parse(box)
  } catch (error) {
    throw new ProtocolError('protocol/bad-frame', `请求载荷不是合法 JSON：${String(error)}`)
  }
  if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) {
    throw new ProtocolError('protocol/bad-frame', '请求载荷必须是 JSON 对象')
  }
  const record = parsed as Record<string, unknown>
  const method = record['method']
  if (typeof method !== 'string' || method === '') {
    throw new ProtocolError('protocol/bad-frame', '请求载荷缺少 method')
  }
  const requestId = record['requestId']
  if (requestId !== undefined && (typeof requestId !== 'string' || requestId === '')) {
    throw new ProtocolError('protocol/bad-frame', 'requestId 必须是非空字符串')
  }
  // 摘要只校验**形状**（43 个 base64url 字符）：认不认它是方法的事，见 `digest` 字段的说明。
  // 形状不对必须吵：被静默忽略的症状是"摘要上线了，一个字节也没省"，且没人会去查。
  const digest = record['digest']
  if (digest !== undefined && !isSnapshotDigest(digest)) {
    throw new ProtocolError('protocol/bad-frame', 'digest 必须是 base64url(sha256) 形状')
  }
  return {
    method,
    ...(requestId === undefined ? {} : { requestId }),
    ...(digest === undefined ? {} : { digest }),
    ...(record['params'] === undefined ? {} : { params: record['params'] }),
  }
}

export interface DispatchContext {
  requestId?: string
  /** 会话别名（帧头带来的，不在信封里）。 */
  sid?: string
}

export type MethodHandler = (
  params: unknown,
  context: DispatchContext,
) => Promise<unknown> | unknown

export interface Dispatcher {
  /** **从不抛**：所有失败都变成 `ok:false` 的信封。 */
  dispatch(request: RequestEnvelope, context?: DispatchContext): Promise<ResponseEnvelope>
  /** 已经实现了哪些方法（能力位与自检用）。 */
  readonly implemented: readonly MethodName[]
}

/**
 * @param handlers - 已实现的方法。表里没有的会回 `connector/unsupported`。
 */
export function createDispatcher(
  handlers: Partial<Record<MethodName, MethodHandler>>,
): Dispatcher {
  const implemented = METHODS.filter((method) => handlers[method] !== undefined)

  return {
    implemented,

    async dispatch(request, context = {}) {
      if (!isMethod(request.method)) {
        // 不认识的方法 = 能力不存在，**不是**协议错误。回结构化错误，连接留着。
        return {
          ok: false,
          code: 'connector/unsupported',
          message: `未知方法：${request.method}`,
        }
      }

      // 幂等键必须在分发前强制：漏键的重发会变成第二条消息 / 第二次授权（I8）。
      if (requiresIdempotencyKey(request.method) && request.requestId === undefined) {
        return {
          ok: false,
          code: 'protocol/bad-frame',
          message: `${request.method} 必须带 requestId（幂等键）`,
        }
      }

      const handler = handlers[request.method]
      if (handler === undefined) {
        return {
          ok: false,
          code: 'connector/unsupported',
          message: `${request.method} 尚未实现`,
        }
      }

      try {
        return {
          ok: true,
          result: await handler(request.params, {
            ...(request.requestId === undefined ? {} : { requestId: request.requestId }),
            ...context,
          }),
        }
      } catch (error) {
        // 结构化错误不关连接（§9）。协议错误保留它自己的码，其余归 internal。
        const code: ErrorCode = error instanceof ProtocolError && isErrorCode(error.code)
          ? error.code
          : 'internal'
        return {
          ok: false,
          code,
          message: error instanceof Error ? error.message : String(error),
        }
      }
    },
  }
}
