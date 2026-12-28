/**
 * 已实现的方法（契约 §5.7）。
 *
 * 这里只放**能就地答完**的方法 —— 不需要新 DSH 服务、也没有跨会话副作用的那些。
 * 其余方法当前一律回 `connector/unsupported`（分发器自带这条），手机据此置灰按钮，
 * 不用错误码试探。
 *
 * **能力位与"实现了哪些方法"是两件事**：
 * - `caps` 说的是**服务在不在**（`dsh/caps.ts`，由宿主提供情况决定）；
 * - `methods` 说的是**我们把哪些方法接上了**（本文件这张表）。
 *
 * 手机置灰按钮靠的是后者，所以 `repo.info` 报的是**表的键**，而不是一份手抄的清单 ——
 * 手抄的清单会在下一次加方法时忘掉同步，而症状是"按钮能点但永远转圈"。
 *
 * ## 每个方法只做"映射 + 组合"
 *
 * 权威数据来自 DSH，别名之类**通道自己的概念**在这一层合成，且**逐字段构造给手机的行**：
 * 任何 `spread` 都会让将来 DSH 新增的字段（比如会话 id）悄悄过线，而中继与手机
 * 只该看到 `sid`（§5.1）。
 */
import { WIRE_VERSION } from './protocol/frame.js'
import { ProtocolError } from './protocol/errors.js'

import type { MethodHandler, MethodName } from './protocol/methods.js'
import type { Caps } from './dsh/caps.js'
import type { JobControlPort, JobsPort } from './dsh/jobs.js'
import type { JobSubscriptions } from './job-subscriptions.js'
import type { SessionPager } from './session-page.js'
import type { SessionSubscriptions } from './session-subscriptions.js'
import {
  increasedForkTitle,
  sourceTitleOf,
} from './dsh/sessions.js'
import type { PromptPart, QueueAction, SessionSummaryRow, SessionsPort } from './dsh/sessions.js'
import type { ConnectionIdentity } from './connection-scope.js'
import type { InteractionFace } from './interaction-face.js'
import type { ModelFace } from './dsh/models.js'
import type { EndpointsPort } from './endpoints.js'
import type { ProjectionsPort } from './dsh/projections.js'
import type { ChangesFace } from './dsh/changes.js'
import type { AttachmentsFace } from './dsh/attachments.js'
import type { FilesFace } from './dsh/files.js'
import { installableFromPhone, type PluginInstallFace } from './dsh/plugin-install.js'
import type { PluginsFace } from './dsh/plugins.js'
import type { BuiltinConfigsFace } from './dsh/builtin-configs.js'
import type { TeamFace } from './dsh/team.js'
import type { ReferencesFace } from './dsh/references.js'
import type { SubagentsPort } from './dsh/subagents.js'
import type { WorkspacesPort } from './dsh/workspaces.js'
import type { PermissionFace } from './dsh/permissions.js'
import { type CommandLineRunner } from './dsh/command-line.js'
import type { SkillCatalogPort } from './dsh/skills.js'
import type { AgentPresetsFace } from './dsh/agent-presets.js'
import type { P2pNegotiatorPort } from './transport/p2p/negotiator.js'
import type { P2pCandidate } from './transport/p2p/puncher.js'
import {
  collectForgeChangeRequestUrls,
  type ForgeChangeRequestListState,
  type ForgeStatesPort,
} from './dsh/forge.js'
import {
  SettingsConflictError,
  SettingsScopeError,
  type SettingsFace,
} from './dsh/settings-face.js'

/** 设备清单里的一行。**不含公钥** —— 手机不需要别人的公钥，少发一个字段就少一处泄漏面。 */
export interface DeviceRow {
  id: string
  name: string
  pairedAt: number
  /** 是否已吊销（电脑侧删公钥）。 */
  revoked: boolean
}

/**
 * 手机上的命令面：**宿主注册了什么，手机就能画什么、就能跑什么**。
 *
 * ## 为什么不再有白名单（2026-11-22 改判）
 *
 * 原来的白名单（`/goal`、`/plan`）用三条判据挡住了"手机上呈现不了"的命令
 * （`/export` 的 ZIP、`/feedback` 的会话外记录、`/compact` 没有反向命令、
 * `/permission` 已有窄口）。它的代价是**手机与桌面的命令面永远不一致** ——
 * 而 APP 的定位是复刻桌面（用户 2026-11-21 原话："桌面有的都有"）。
 *
 * 现在：命令表由宿主的 `commands.list(agent)` 决定，`repo.info.commands` 原样过线
 * （`dsh/command-line.ts` 的 `catalog()`），`command.execute` 放行任何注册过的名字。
 * **手机侧没有第二份名单**，所以电脑上装个插件多了一条命令，手机菜单立刻多一行。
 *
 * ## 代价，写在明处
 *
 * 1. **"跑成功但看不见"是可能的**：`/export` 的产物是电脑侧的 ZIP 下载、`/feedback`
 *    的产物在会话之外。手机拿到的是 `{kind:'success', text}`，界面上如实显示那句话，
 *    **不假装文件到了手机上**。产物面（手机端接收文件 / 查看反馈记录）是独立的一单。
 * 2. **崩溃窗口里的重发**：DSH 不按 rpcId 去重（命令每次都铸新的 `commandId`），
 *    真正的保护是连接器的幂等表（`idempotency.ts`：同键合流 + 24 h 内命中缓存，
 *    表落盘在 `dsh_mobile_core.json` 的 `dedupe`）。白名单里"处理器自己是状态机"
 *    那条曾是第二层保险；现在这层保险对 `/compact` 这类**不存在** ——
 *    与桌面 Web 客户端同一个暴露面（它也不去重），这是有意的对齐，不是疏漏。
 *
 * 取舍与被否方案见 `.agents/notes/implemented/2026-11-22-command-surface-parity.md`
 * （它取代 `archived/2026-10-23-slash-command-execution-surface.md`）。
 */

/** `tokenUsage` 的四个分项（键名是 DSH 的原名，`usage-projection.ts:16-21`）。 */
interface TokenBuckets {
  uncachedInputTokens: number
  outputTokens: number
  cacheReadTokens: number
  cacheWriteTokens: number
}

const ZERO_BUCKETS: TokenBuckets = {
  uncachedInputTokens: 0,
  outputTokens: 0,
  cacheReadTokens: 0,
  cacheWriteTokens: 0,
}

/** 别名端口（契约 §5.1）：手机与中继都只见 `sid`，所以两个方向都要。 */
export interface AliasPort {
  /** 会话 → 别名（首次调用会分配并落盘）。 */
  ensure(dshSessionId: string): Promise<string>
  /** 别名 → 会话；不认识的别名返回 `undefined`（调用方据此回 `session/not-found`）。 */
  sessionOf(sid: string): string | undefined
}

export interface HandlerDeps {
  /** 服务存在性决定的能力位。 */
  caps: () => Caps
  /** `repo.info` 要报的「别名→会话元映射版本」（契约 §5.7）。 */
  aliasVersion: () => number
  /**
   * 宿主运行时的 DSH 版本（`repo.info.dshVersion`）。
   *
   * 是一个**取值函数**而不是字符串：装配时宿主可能还没把版本读出来（或者这个部署
   * 根本拿不到，见 `dsh/host-version.ts` 的三条取法），而 `repo.info` 是随时会被问的。
   * 拿不到就**不报这个字段** —— 手机那边说"未读到"。
   */
  dshVersion?: () => string | undefined
  /**
   * 电脑名（`repo.info.hostName`）：`os.hostname()` 的原值。
   *
   * **展示值，不是身份**：手机侧只拿它给人看（可被手机改名覆盖），
   * 从不参与任何判据，也不进握手 transcript —— 名字可改、可伪造、会重名。
   * 身份是 `pcSignPubHex`（配对时钉死），两者别混。
   *
   * 是取值函数而不是字符串：与 [dshVersion] 同一条先例（装配层每次现取），
   * 取不到 / 为空就**不报这个字段**（手机那边不显示名字，而不是一个空名字）。
   *
   * Note: 为什么名字不进握手 transcript —— 见
   * `.agents/notes/implemented/2026-10-30-endpoint-and-ui-state-host-scoping.md`。
   */
  hostName?: () => string
  /** 已配对设备（含已吊销的，便于手机显示"这台已被移除"）。 */
  devices: () => readonly DeviceRow[]
  /**
   * 端点自报（**没有监听面时不给**）。
   *
   * 与 `jobs` 同一条纪律：缺了就干脆不挂 `endpoint.describe`，而不是挂上去再回
   * `connector/unsupported` —— `repo.info` 报的是 handler 表的键，于是
   * "这台没开直连"与"这个方法没实现"在手机侧是同一种表现（按钮置灰），
   * 而电脑侧少一条永远走不到的分支。
   */
  endpoints?: EndpointsPort
  /**
   * 会话投影读取面（**没有 `sessionProjections` 服务时不给**）。
   *
   * 与 `endpoints` 同一条纪律：缺了就干脆不挂 `session.projections`，
   * 而不是挂上去再回 `connector/unsupported` —— `repo.info` 报的是 handler
   * 表的键，于是"这台没有投影服务"与"这个方法没实现"在手机侧是同一种表现
   * （按钮置灰），而电脑侧少一条永远走不到的分支。
   */
  projections?: ProjectionsPort
  /**
   * 权限预设（**三个服务键同时在场才给**：`permissionPresets` / `commands` / `agents`）。
   *
   * 与 `projections` 同一条纪律：缺了就干脆不挂 `permission.catalog` 与
   * `permission.switch`，而不是挂上去再回 `connector/unsupported` ——
   * `repo.info` 报的是 handler 表的键，于是"这台没有权限服务"与"这个方法没实现"
   * 在手机侧是同一种表现（控件隐藏），而电脑侧少一条永远走不到的分支。
   * 为什么是三个键，见 `dsh/permissions.ts` 的文件头。
   */
  permissions?: PermissionFace
  /**
   * 跑一条斜杠命令（`command.execute`，**`commands` 与 `agents` 同时在场才给**）。
   *
   * 与 `permissions` 同一条纪律：缺了就干脆不挂 `command.execute`，而不是挂上去
   * 再回 `connector/unsupported` —— `repo.info` 报的是 handler 表的键，于是
   * "这台电脑没有命令服务"与"这个方法没实现"在手机侧同一种表现（方法不出现）。
   * 执行那段（别名 → 活 agent、超时、`undefined` 的语义）在 `dsh/command-line.ts`，
   * 与 `permission.switch` 共用。
   */
  commandLine?: CommandLineRunner

  /**
   * 技能目录（`skill.catalog`，契约 §5.7）。缺了不挂那个方法 ——
   * 手机 `/` 菜单里就没有"技能"一段，而不是一个会回错的候选。
   */
  skills?: SkillCatalogPort
  /**
   * 会话行 forge 变更请求状态（可选，见 `docs/adr/0416-session-row-forge-badges.md`）。
   *
   * 只在 `session.list` 当前页存在未 `dismissed` 的 `forgeChangeRequests` 绑定时查询；
   * 缺席或查不到状态时省略 `forgeChangeRequestStates` 键，不猜状态。
   */
  forge?: ForgeStatesPort
  /**
   * P2P 打洞协商（`p2p.negotiate`，规范 `docs/subsystems/p2p-direct.md`）。
   *
   * 缺了**不挂**那个方法 —— 老电脑 / 模式不是 `auto` / `enableP2p` 关掉时，
   * 手机看到 `repo.info` 里没有它，就从不发起（不会先发一次再收一个"不支持"）。
   */
  p2p?: P2pNegotiatorPort
  /**
   * Agent 预设目录（**`agentPresets` 服务不在时不给**）。
   *
   * 与 `permissions` 同一条纪律：缺了就干脆不挂 `agentPresets.list`，
   * 而不是挂上去再回 `connector/unsupported` —— `repo.info` 报的是 handler 表的键，
   * 于是"这台没有预设服务"与"这个方法没实现"在手机侧同一种表现（chip 说拿不到目录）。
   * **只挂读**：选预设走 `session.create({agentPreset})`，不需要这个方法面。
   */
  agentPresets?: AgentPresetsFace
  /**
   * 会话清单（DSH 权威行，已按活动排序）。
   *
   * 依赖是**必需**的而不是可选的：`sessionController` 是本插件的必需服务
   * （缺了它插件根本不挂载），所以不存在"这个端口不在"的生产形态；
   * 把它写成可选只会多一条永远不会被走到的错误分支。
   */
  /**
   * 会话面（**收窄成这一层真正用到的方法**：`list` 与 `prompt`）。
   *
   * `sessionController` 是本插件的必需服务（缺了它插件根本不挂载），所以不存在"这个端口不在"
   * 的生产形态；把它写成可选只会多一条永远不会被走到的错误分支。
   */
  sessions: Pick<
    SessionsPort,
    'list' | 'prompt' | 'selectModel' | 'create' | 'updateQueue' | 'cancel'
  > &
    /**
     * 分支用的两个宿主方法。**可选**只因为测试替身按需给：
     * 生产装配走 `createSessionsAdapter`，两个都在。缺了回 `connector/unsupported`
     * （"这个连接器版本没有接分支"），**不伪装成别的失败**。
     */
    Partial<Pick<SessionsPort, 'fork' | 'rename'>>
  aliases: AliasPort
  /**
   * 后台任务（可选服务）。
   *
   * **缺了就干脆不挂 `job.*` 方法**，而不是挂上去再回 `connector/unsupported`：
   * `repo.info` 报的是 handler 表的键，于是"本机没有 jobs 服务"这件事
   * 与"这个方法没实现"在手机侧是同一种表现（按钮置灰），而电脑侧少一条永远走不到的分支。
   */
  jobs?: JobsPort
  /**
   * 工作区面（可选服务 `workspaceController`）。
   *
   * **缺了就不挂 `workspace.list`**：手机的会话列表退回不分组 —— 那是如实的降级。
   * 不按 `cwd` 猜分组：`cwd` 与工作区不是一对一（多个工作区可以指向同一个目录），
   * 猜的那份就是第二份真值。
   */
  workspaces?: WorkspacesPort
  /**
   * 任务控制（可选服务 `jobController`，由 `dsh-web-app` 提供，base 里没有）。
   *
   * 与 `jobs` 分开是因为它们是**两个服务**，而"停任务"这件事必须走宿主的人类发起门面
   * （理由见 `dsh/jobs.ts` 的 `JobControlPort`）—— 于是两种能力可以独立缺失：
   * 只装 base 的部署能列任务但停不了，那时 `job.*` 里就只有 `job.list`。
   */
  jobControl?: JobControlPort
  /**
   * 任务输出订阅（同样只在 `jobController` 在的时候才有）。
   *
   * 与 `jobControl` 分开传是因为注册表还需要"怎么出帧"与"窗口满了等谁"——
   * 那两件事属于连接层，装配时才知道（见 `index.ts` 的 `start-transport`）。
   */
  jobSubscriptions?: JobSubscriptions
  /**
   * 会话订阅（`session.subscribe` / `session.unsubscribe`）。
   *
   * 与任务订阅分开是因为两者的"键"与"终止帧"都不同（会话按 `sid`、没有终止帧），
   * 但**机制共用同一个骨架**（背压、承诺兑现、跟连接活）——见 `subscriptions.ts`。
   */
  sessionSubscriptions?: SessionSubscriptions
  /**
   * 会话翻页与单条目补取（`session.page` / `session.refetch`）。
   *
   * 与订阅分开传是因为它的水位**来自订阅面的开启帧缓存**（契约 §5.3 要求 `throughSeq`
   * 必须出自开启帧）——装配时把 `cursorOf` 接到订阅面上（见 `index.ts`）。
   */
  sessionPager?: SessionPager
  /**
   * **每连接**才能回答的两个问题：这条连接是哪台设备、它的 presence 上报面在哪。
   *
   * 由 `connection-scope.ts` 在方法面装配时注入（握手完成前 `deviceId()` 返回 `null`）。
   * 缺了就只是没有 presence 上报 —— 方法面本身照常工作。
   */
  connection?: ConnectionIdentity
  /**
   * 提问 / 计划审查的内核（投影 + `interaction.respond` 的校验与路由）。
   *
   * **可选**：`userQuestions` 服务不在时（`caps.questions === false`）干脆不挂这个方法，
   * 让 `repo.info` 自然也不报它 —— 与 `job.*` 同一个理由（契约 §7 的能力位模型）。
   */
  interaction?: InteractionFace
  /**
   * 模型目录与每会话当前模型（`session.modelCatalog` 与 `session.list` 的 `model` 字段）。
   *
   * **可选**：`sessionController` / `sessionProjections` / `agents` 任一不在时
   * （`caps.models === false`）不挂这个方法，`repo.info` 自然也不报它 ——
   * 与 `job.*`、`interaction.respond` 同一个理由（契约 §7 的能力位模型）。
   */
  models?: ModelFace
  /**
   * 子代理面（可选服务 `subagents`）。
   *
   * 目前只用到**写的一面**：给可继续子会话投递一条人写的消息
   * （`subagent.prompt`）。读的一面走投影（`subagentCatalog`），不需要端口。
   * **缺了就不挂这个方法** —— 与 `job.*` 同一条纪律：`repo.info` 报的是
   * handler 表的键，于是"这台没有子代理服务"与"这个方法没实现"在手机侧同一种表现。
   */
  subagents?: SubagentsPort
  /**
   * `@` 候选的两个只读面（`refs.files` / `refs.sessions`）。
   *
   * **两个面都在才给**（`dsh/caps.ts` 的 `referencesAvailable`）：缺了就不挂这两个方法，
   * `repo.info` 的 `methods` 里自然也没有它们、`caps.references` 为 false ——
   * 手机据此**不显示** `@` 面板，而不是显示一个永远空的候选列表。
   *
   * 候选上限交给宿主（它有 `candidateLimit`），这里不截断；空结果是空数组；
   * 宿主抛错原样过线（分发器把非协议错误归成 `internal`，消息文字保留）。
   */
  references?: ReferencesFace
  /**
   * 插件清单与启停（`plugin.list` / `plugin.setEnabled`，可选服务 `pluginManager`）。
   *
   * **缺了就不挂这两个方法**（`caps.plugins` 同时为 false），手机侧插件页显示
   * "这台电脑没有插件服务"，而不是摆一份空清单冒充"一个插件都没有"。
   * 字段以宿主的 `PluginInfo` 为准、**不翻译**；启停回**回读后的真值**与宿主的
   * `application`（`overridden` 时请求值不是终态）。安装 / 卸载 / 升级 **不做**。
   */
  plugins?: PluginsFace
  /**
   * 官方内置插件配置（`plugin.builtinConfigs` / `plugin.saveBuiltinConfig`）。
   * 只在 `caps.pluginConfigs`（pluginManager + settings）为 true 时给。
   */
  builtinConfigs?: BuiltinConfigsFace
  /**
   * 会话图片附件读取面（`attachment.read`，可选服务 `attachments`）。
   *
   * 手机按事件内容块里的 `ImageAttachmentRef` 按需拉缩略图 / 预览图；压缩与缓存由宿主
   * `readImageRequest` 完成。缺了就不挂这个方法、`caps.attachments` 同时为 false。
   */
  attachments?: AttachmentsFace
  /**
   * 工作区文件面（`file.list` / `file.read`，可选服务 `workspaceFiles` + `typert`）。
   *
   * **只有"看文件"这一屏**：目录清单 + UTF-8 文本按行分页；`readBytes` 与 `changes` 不接
   * （前者撞单帧预算、后者是另一条订阅面，见 `dsh/files.ts` 的文件头）。
   * 缺了就不挂这两个方法、`caps.files` 同时为 false —— 手机侧文件页说"
   * 这台电脑没有文件服务"，而不是摆一个空目录冒充"工作区是空的"。
   */
  files?: FilesFace
  /**
   * 改动面（`file.changes`，可选服务 `workspaceChanges`）。
   *
   * **数据是桌面的记录**：宿主 `workspaceChanges.summary(sessionId, seq)` 里有
   * 这一轮改了哪些文件、各增删多少行、是不是二进制 / 超大（`workspace-changes/src/types.ts:25-76`）。
   * 手机只把它画成一张卡，**不自己从工具调用推改动**（那是桌面已经算好的东西）。
   * 缺了就不挂这个方法、`caps.changes` 同时为 false —— 手机上不出现卡片，
   * 而不是一张永远读不到的卡。
   */
  changes?: ChangesFace
  /**
   * 插件的安装 / 卸载 / 取消 / 看进度（同一份 `pluginManager` 服务）。
   *
   * **发起即返回**：真实安装会跑 pnpm 并远超契约 §10 的 60 s 请求超时，所以
   * `plugin.install` / `plugin.remove` 只回 `{requestId}`，结论靠 `plugin.installStatus` 轮询；
   * `requestId` 就是这两个方法的**幂等键**（与宿主按 requestId 记控制块是同一个 id）。
   * 进度来自宿主的 `plugin-manager/install-state` / `install-log` 事件（**不新开帧**），
   * 只留尾部几行并明说截断（单帧预算，契约 §40）。
   */
  pluginInstall?: PluginInstallFace
  /**
   * 设置面（`settings.describe` / `settings.update`，可选服务 `settings`）。
   *
   * **缺了就不挂这两个方法** —— 与 `job.*` 同一条纪律：`repo.info` 报的是 handler 表的键，
   * 于是"这台没有设置服务"与"这个方法没实现"在手机侧同一种表现。
   * 可读 / 可写的范围由 `dsh/settings-face.ts` 的两张 allowlist 定：
   * 手机只为三行设置而来（默认权限档 / 默认预设 / Session Log），
   * 而写面按 (ns, path) 逐条放行 —— `mutate` 是能写密钥字段的，`settings.update` 不是那条通道。
   */
  settings?: SettingsFace
  /**
   * Agent Teams 的开关（`team.setEnabled`，可选服务 `agentTeams`）。
   *
   * **Team 唯一的写入面**：只改根会话的 `team/mode`
   * （`packages/team/agent-team/src/index.ts:111-118`），不建/改/删任务。
   * 与 Web 同一个动作（`ui-agent-team/src/client/mount.ts:43`），我们经 gateway 转一次 ——
   * 理由（live Agent 与 resume 归谁决定）见 `dsh/team.ts` 的文件头。
   *
   * 挂载判据是 `caps.team` **且** 拿得到 in-process 通道（`createTeamFace` 非 null）：
   * 断掉 `connection` 时宁可不挂这个方法，也不要挂一个必然失败的。
   */
  team?: TeamFace
}

export function createHandlers(deps: HandlerDeps): Partial<Record<MethodName, MethodHandler>> {

  /**
   * 把 `subagentCatalog` 投影里的**子会话 id 换成别名**（契约 §5.1）。
   *
   * ## 为什么必须换
   *
   * catalog 每项的 `id` 是**子会话的 DSH session id**
   *（`packages/subagent/subagent/src/catalog.ts:79` 的 `id: sessionIdSchema`）。
   * 而手机侧的 `sid` 是别名：`session.subscribe` 走 `requireSession`
   *（本文件 `:206`，内部是 `aliases.sessionOf`），**原始 id 会抛
   * `session/not-found`**。
   *
   * 所以不换的话，手机拿到的那一列子智能体**点了打不开** ——
   * 用户 2026-10-19 原话：「子智能体是列表，每一个点击是能进入的」。
   * 同一件事也修掉一个**一直存在**的越线：catalog 的 id 原先原样过线，
   * 而 §5.1 说手机与中继只见 `sid`。
   *
   * ## 为什么在这里换（而不是让手机去解）
   *
   * 别名是**连接器的知识**（`alias.ts` 的分配与持久化）。手机侧拿不到
   * 「DSH id → sid」的表，也不该拿到。投影是**面向手机**的只读面，
   * 凡它携带的会话 id 都该在过线前换好 —— 这一条只在这个方法上成立
   *（其它投影不带会话 id），所以就地做、不造通用机制。
   *
   * 认不出的形状**原样放过**：换不了不是"这个投影坏了"，
   * 而是"这一版没有这个字段"（与 `tokenTotalOf` 同一条纪律：
   * 不预设键名，也不把认不出当错误）。
   */
  async function aliasSubagentCatalog(
    values: unknown,
    aliases: AliasPort,
  ): Promise<unknown> {
    if (typeof values !== 'object' || values === null) return values
    const catalog = (values as Record<string, unknown>)['subagentCatalog']
    if (!Array.isArray(catalog)) return values
    const aliased = await Promise.all(
      catalog.map(async (entry) => {
        if (typeof entry !== 'object' || entry === null) return entry
        const id = (entry as Record<string, unknown>)['id']
        if (typeof id !== 'string' || id === '') return entry
        return { ...(entry as Record<string, unknown>), id: await aliases.ensure(id) }
      }),
    )
    return { ...(values as Record<string, unknown>), subagentCatalog: aliased }
  }

  /**
   * 取一个**形状合法**的 `sid`（契约 §5.7：形状不对是请求不合法，不是数据不存在）。
   *
   * 与 `requireSession` 分开是因为带 `sid` 的方法有两件事要做：先校验形状，再查别名。
   * 订阅类方法还要把 `sid` **原样留着**当订阅键（它是通道的键，不是 DSH 会话 id）。
   */
  const requireSid = (params: unknown): string => {
    const sid = paramOf(params, 'sid')
    if (typeof sid !== 'string' || sid === '') {
      throw new ProtocolError('protocol/bad-frame', 'sid 必填')
    }
    return sid
  }

  /**
   * 把一个 `sid` 反解回 DSH 会话 id（契约 §5.1：手机与中继只见 `sid`）。
   *
   * **别名不认识时不许当"没有数据"处理**：回一个空列表等于对手机撒谎
   * （"这个会话没有任务"），而事实是"我不认识这个会话"。所以回 `session/not-found`
   * ——§3.1 给它的客户端行为就是「从列表移除」，正是这里该发生的事。
   */
  const requireSession = (sid: string): string => {
    const dshSessionId = deps.aliases.sessionOf(sid)
    if (dshSessionId === undefined) {
      throw new ProtocolError('session/not-found', `未知的会话别名：${sid}`)
    }
    return dshSessionId
  }

  /// 一个会话的 token 总量（`tokenUsage` 投影的 wire 值）。
  ///
  /// **wire 值是 `totals` 本身，不是 `{totals, last}`** ——
  /// `llm/token-meter/src/usage-projection.ts:149` 的
  /// `wire: { viewSchema: projectionSchema, view: state => state.totals }`：
  /// 上线的就是那个 4 字段对象（`uncachedInputTokens` / `outputTokens` /
  /// `cacheReadTokens` / `cacheWriteTokens`）。按 `{totals,…}` 读会得到
  /// undefined ⇒ 汇总恒为 0（2026-10-19 真机复现：128 个会话全 0）。
  ///
  /// 两个形状都收（线上直读 + 万一将来改回带信封）：先找 `totals`，
  /// 没有再把自己当 totals。**不预设键名** —— 全部数值字段求和，
  /// 认不出的形状自然得 0。
  const tokenTotalOf = (tokenUsage: unknown): number => {
    if (typeof tokenUsage !== 'object' || tokenUsage === null) return 0
    const direct = tokenUsage as Record<string, unknown>
    const totals = typeof direct.totals === 'object' && direct.totals !== null
      ? (direct.totals as Record<string, unknown>)
      : direct
    let sum = 0
    for (const value of Object.values(totals)) {
      if (typeof value === 'number' && Number.isFinite(value)) sum += value
    }
    return sum
  }

  /// 四个 token 分项（`tokenUsage` 的 wire 值是 `totals` 本身，同上）。
  ///
  /// **键名原样用 DSH 的**（`usage-projection.ts:16-21` 的 `zeroBuckets`）：
  /// 连接器不做"提示词/补全"这类翻译 —— 词属于界面，由手机给。
  /// 认不出的形状给全零（与 `tokenTotalOf` 同一条纪律：不预设键名）。
  const bucketsOf = (tokenUsage: unknown): TokenBuckets => {
    const out: TokenBuckets = { ...ZERO_BUCKETS }
    if (typeof tokenUsage !== 'object' || tokenUsage === null) return out
    const direct = tokenUsage as Record<string, unknown>
    const totals = typeof direct.totals === 'object' && direct.totals !== null
      ? (direct.totals as Record<string, unknown>)
      : direct
    for (const key of Object.keys(out) as (keyof TokenBuckets)[]) {
      const value = totals[key]
      if (typeof value === 'number' && Number.isFinite(value)) out[key] = value
    }
    return out
  }

  /// 电脑侧本地时区的 `YYYY-MM-DD`。
  ///
  /// 热力图回答的是"这台电脑上哪天在干活"，所以日期取**电脑侧**本地时区
  /// （`turn/start.time` 也是那台电脑的时钟）。窗口边界与格子键必须是同一个
  /// 函数算的，否则"窗口内第一天"与"格子上的那天"会差一天。
  const localDateKey = (date: Date): string =>
    `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`

  /// 把 `trajectory` 投影里每一轮的起点折成"按天计数"（热力图的数据面）。
  ///
  /// **覆盖范围受投影上限约束**（`dsh/trajectory.ts:98` 的 `MAX_TURNS = 200`，
  /// 超出保留窗口的轮不在里面）—— 这是如实的上界，写进契约 §5.7 那一行。
  const turnsByDayOf = (
    trajectory: unknown,
  ): Map<string, { turns: number; tokens: number }> => {
    const days = new Map<string, { turns: number; tokens: number }>()
    if (typeof trajectory !== 'object' || trajectory === null) return days
    const turns = (trajectory as { turns?: unknown }).turns
    if (!Array.isArray(turns)) return days
    for (const turn of turns) {
      if (typeof turn !== 'object' || turn === null) continue
      const time = (turn as { startTime?: unknown }).startTime
      if (typeof time !== 'number' || !Number.isFinite(time) || time <= 0) continue
      const tokens = (turn as { tokens?: unknown }).tokens
      const key = localDateKey(new Date(time))
      const acc = days.get(key) ?? { turns: 0, tokens: 0 }
      acc.turns += 1
      // 这一轮的 token 来自 `trajectory.turns[].tokens`（`assistant/message.usage`
      // 的累加，见 `dsh/trajectory.ts` 的 `TrajectoryTurn.tokens`）。
      if (typeof tokens === 'number' && Number.isFinite(tokens) && tokens > 0) {
        acc.tokens += tokens
      }
      days.set(key, acc)
    }
    return days
  }

  /// 列表行的标题（**从投影提示来**，与 `session.list` 给手机的同一个来源）。
  ///
  /// DSH 的 host 侧 `SessionSummary` 没有独立的持久标题字段
  /// （`dsh-api-session-controller` 的 `lib/types/types.d.ts`），标题在
  /// `projections.values.title`（`session-title/src/index.ts:269-281`，
  /// wire view 是 `string | null`）。**不从本地条目推导**：推导出来的标题
  /// 是第二个真值源，必然漂（2026-10-17 真机反馈"选中会话名字就变"）。
  /// 取不到就空串 —— 手机按 DSH 的链退到「未命名」，不在这里兜一个目录名。
  const titleOf = (row: SessionSummaryRow): string => {
    const values = (row.projections as { values?: unknown } | undefined)?.values
    if (typeof values !== 'object' || values === null) return ''
    const title = (values as Record<string, unknown>).title
    return typeof title === 'string' ? title : ''
  }

  /** 取一个非空字符串参数（`jobId` 之类）。 */
  const requireString = (params: unknown, key: string): string => {
    const value = paramOf(params, key)
    if (typeof value !== 'string' || value === '') {
      throw new ProtocolError('protocol/bad-frame', `${key} 必填`)
    }
    return value
  }

  /**
   * 取一个**字符串数组**参数（缺省 = 空数组）。
   *
   * 形状不对回 `gateway/bad-request` 而不是 `protocol/bad-frame`：这一层已经解过帧，
   * 到了这里说明**是我们发的参数**不对（与 `settings.update` 的越界同一条归类）。
   */
  const stringArray = (params: unknown, key: string): string[] => {
    if (params === null || typeof params !== 'object') return []
    const value = (params as Record<string, unknown>)[key]
    if (value === undefined) return []
    if (!Array.isArray(value) || value.some((item) => typeof item !== 'string')) {
      throw new ProtocolError('gateway/bad-request', `${key} 必须是字符串数组`)
    }
    return value as string[]
  }

  /**
   * 取一个可选的非负整数参数（`since` / `beforeSeq` / `maxMessages` / `seq` 这一类）。
   *
   * 负数、小数、非数字一律 `protocol/bad-frame`：它们都是**下标或条数**，
   * 接受一个不合法的值只会让它一路走到 DSH 里再以更难懂的方式失败。
   */
  function optionalCount(params: unknown, key: string): number | undefined {
    const value = paramOf(params, key)
    if (value === undefined) return undefined
    if (typeof value !== 'number' || !Number.isSafeInteger(value) || value < 0) {
      throw new ProtocolError('protocol/bad-frame', `${key} 必须是非负整数`)
    }
    return value
  }

  /** 取 `params.sid`（形状不对留给 `requireSession` 报 `protocol/bad-frame`）。 */
  const sidOf = (params: unknown): unknown => paramOf(params, 'sid')

  /** 取 `params` 里的某个字段（形状不对时返回 `undefined`，由各自的校验报错）。 */
  function paramOf(params: unknown, key: string): unknown {
    return typeof params === 'object' && params !== null
      ? (params as Record<string, unknown>)[key]
      : undefined
  }

  /**
   * 取 `content`：非空数组，每一项是带 `type` 的对象。
   *
   * 只做**形状**校验：具体是文本还是图片、图片能不能被当前模型接受，是 DSH 的判据
   * （它会回 `session/attachment-invalid` 之类；我们的错误码表是封闭的，那些归 `internal`，
   * 但**消息原样透传** —— 用户照样看得到"模型不支持图片输入"）。
   */
  function requireContent(params: unknown): readonly PromptPart[] {
    const value = paramOf(params, 'content')
    if (!Array.isArray(value) || value.length === 0) {
      throw new ProtocolError('protocol/bad-frame', 'content 必须是非空数组')
    }
    for (const part of value) {
      if (typeof part !== 'object' || part === null || typeof (part as { type?: unknown }).type !== 'string') {
        throw new ProtocolError('protocol/bad-frame', 'content 的每一项都必须是带 type 的对象')
      }
    }
    return value as readonly PromptPart[]
  }

  const handlers: Partial<Record<MethodName, MethodHandler>> = {
    'devices.list': () => ({
      devices: deps.devices().map((row) => ({
        devId: row.id,
        name: row.name,
        pairedAt: row.pairedAt,
        revoked: row.revoked,
      })),
    }),

    'session.prompt': async (params, context) => {
      const dshSessionId = requireSession(requireSid(params))
      // **`requestId` 在请求顶层**（不是 `params` 里），方法面把它放进上下文递进来 ——
      // 而且 `IDEMPOTENT_METHODS` 的键强制在**分发之前**就查过了（§5.6），所以这里一定拿得到。
      const requestId = context.requestId
      if (requestId === undefined || requestId === '') {
        throw new ProtocolError('protocol/bad-frame', 'requestId 必填：写操作必须带幂等键')
      }
      const content = requireContent(params)
      const mode = paramOf(params, 'mode')
      if (mode !== undefined && mode !== 'queue' && mode !== 'steer') {
        throw new ProtocolError('protocol/bad-frame', 'mode 必须是 queue 或 steer')
      }
      // **幂等键就是 `requestId`**：方法面按 `IDEMPOTENT_METHODS` 把它包进两阶段管道
      // （先落盘 pending → 执行 → 成功写 done），所以这里只管把参数递下去。
      // DSH 自己也按 `rpcId` 去重（会扫会话事件日志，`commands.ts:602-614`）——
      // 两层叠起来：同一条消息不会因为重发变成两条，也不会因为桥接重启而丢。
      const { accepted } = await deps.sessions.prompt(
        dshSessionId,
        requestId,
        content,
        mode === 'steer' ? 'steer' : 'queue',
      )
      return { accepted }
    },

    // 打断：取消当前轮次但**保留待处理收件箱**。**与 Web 同一个 DSH 方法**
    // （`session-controller/src/index.ts:472` 的 `@Remote('cancel')`）。
    // DSH 的注释原话是"Cancel one active Agent turn without dropping its
    // pending inbox"（`:467-470`）—— 排队中的消息不会被这一次取消丢掉，
    // 所以它安全地当"停止"用。
    // 不带幂等键（契约 §5.7 那一列是空的）：取消本就没有第二次副作用。
    // Note: 排队条 / 插话 / 打断为什么是这三个方法而不是别的形态 ——
    // 见 .agents/notes/implemented/2026-10-17-queue-dock-and-cancel-landed.md
    'session.cancel': async (params) => {
      const dshSessionId = requireSession(requireSid(params))
      return deps.sessions.cancel(dshSessionId)
    },

    // 排队项变异：编辑 / 删除 / 插话。**与 Web 的排队 dock 同一个 DSH 方法**
    // （`sessionController.updateQueue`，`@Remote('updateQueue')`，
    // `packages/api/session-controller/src/index.ts:462-465`；实现 `commands.ts:432-479`）。
    // 队列内容不在这个方法里 —— 它在 `inbox` 投影（随 `session.projections` 到手机），
    // 这里只做"变异某一项"这一个动作，带幂等键（用户指令，重发不该编辑两次）。
    'session.updateQueue': async (params, context) => {
      const dshSessionId = requireSession(requireSid(params))
      const requestId = context.requestId
      if (requestId === undefined || requestId === '') {
        throw new ProtocolError('protocol/bad-frame', 'requestId 必填：写操作必须带幂等键')
      }
      const itemId = requireString(params, 'itemId')
      const action = paramOf(params, 'action')
      if (typeof action !== 'object' || action === null) {
        throw new ProtocolError('protocol/bad-frame', 'action 必须是对象')
      }
      const kind = (action as { kind?: unknown }).kind
      if (kind !== 'edit' && kind !== 'remove' && kind !== 'steer') {
        throw new ProtocolError('protocol/bad-frame', "action.kind 必须是 edit / remove / steer")
      }
      if (kind === 'edit') {
        // 编辑只收纯文本（DSH 的 `commands.ts:433-448` 同一条：非文本块整个拒）。
        const content = (action as { content?: unknown }).content
        if (!Array.isArray(content) || content.length === 0) {
          throw new ProtocolError('protocol/bad-frame', 'edit 的 content 必须是非空数组')
        }
        for (const part of content) {
          if (typeof part !== 'object' || part === null || (part as { type?: unknown }).type !== 'text') {
            throw new ProtocolError('protocol/bad-frame', 'edit 的 content 每一项都必须是 {type:"text"}')
          }
          const text = (part as { text?: unknown }).text
          if (typeof text !== 'string' || text.trim() === '') {
            throw new ProtocolError('protocol/bad-frame', 'edit 的 text 必须含非空白字符')
          }
        }
      }
      return deps.sessions.updateQueue({
        sessionId: dshSessionId,
        itemId,
        action: action as QueueAction,
      })
    },

    // 切模型：**与 Web 同一个 DSH 方法**（见 `dsh/sessions.ts` 的 `selectModel` 注释）。
    // 带幂等键 —— 切模型是用户指令，重发不该切两次。
    // 方法名带连字符，所以是**字符串 key**（`'session.select-model':`）而不是点号。
    'session.select-model': async (params, context) => {
      const sid = requireSid(params)
      const dshSessionId = requireSession(sid)
      const provider = requireString(params, 'provider')
      const model = requireString(params, 'model')
      const effort = paramOf(params, 'reasoningEffort')
      if (effort !== undefined && typeof effort !== 'string') {
        throw new ProtocolError('protocol/bad-frame', 'reasoningEffort 必须是字符串')
      }
      // **这里不发通知**：切模型这件事的真值是宿主落的 `model/selection` 事件，
      // 由挂载级听 `session/event` 后广播（`protocol/host-state.ts` 的
      // `hostStateForSessionEvent`）。从 handler 发只覆盖"手机自己改"，
      // 而 Web 改模型走的是宿主的 `selectModel` —— 那条路不经过这里。
      return deps.sessions.selectModel({
        sessionId: dshSessionId,
        provider,
        model,
        ...(effort === undefined ? {} : { reasoningEffort: effort }),
      })
    },

    // 新建会话。**与 Web 同一个 DSH 方法**（见 `dsh/sessions.ts` 的 `create` 注释）。
    // 带幂等键 —— 点了两次不该建出两个会话。
    // `workspaceId` / `cwd` 都**不透传**：手机不知道电脑有哪些工作区，
    // 而 DSH 对缺省字段有自己的当前工作区（与 Web 点"新建会话"一致）。
    // 硬传一个猜的值比不传更糟。
    // 取舍见 `.agents/notes/implemented/2026-10-15-session-create.md`。
    'session.create': async (params) => {
      // 先收窄成 `string | undefined`，再展开 —— 直接展开 `unknown` 过不了类型。
      const str = (key: string): string | undefined => {
        const value = paramOf(params, key)
        if (value === undefined) return undefined
        if (typeof value !== 'string') {
          throw new ProtocolError('protocol/bad-frame', `${key} 必须是字符串`)
        }
        return value
      }
      const workspaceId = str('workspaceId')
      const cwd = str('cwd')
      const agentPreset = str('agentPreset')
      const created = await deps.sessions.create({
        ...(workspaceId === undefined ? {} : { workspaceId }),
        ...(cwd === undefined ? {} : { cwd }),
        ...(agentPreset === undefined ? {} : { agentPreset }),
      })
      // DSH 回的是 `{sessionId}`（`session-controller/src/commands.ts:149`），
      // 而通道只说别名 `sid`。**原样透传有两个错**（2026-10-17 真机验收抓到：
      // hero 上选工作区后"开新任务失败：新建会话没有回 sid"）：
      // ① 字段名对不上，手机读不到；
      // ② 把 DSH 会话 id 漏过了线 —— 别名表的存在就是让中继与手机只见到 `sid`
      //    （`dsh/sessions.ts:89`），`session.list` 一向如此，只有这条写路径漏了。
      // 建完即分配别名，与 `session.list` 的 `ensure` 同一个表，两边看到同一条。
      const sid = await deps.aliases.ensure(created.sessionId)
      return {
        sid,
        ...(created.agentPreset === undefined ? {} : { agentPreset: created.agentPreset }),
      }
    },

    // 收口处分支。**与 Web 同一条链**（`ui-chat/src/client/apply.ts:299-305` 的 `forkAt`
    // → 客户端服务层 `fork`）：读源标题 → 宿主 `fork` → `rename` 加后缀 → 子会话过别名。
    // 标题读法是 `displayTitleOf` 同一套（持久标题 → cwd 目录名；**不用 DSH id 兜底**，
    // id 不过线）。
    'session.fork': async (params) => {
      const fork = deps.sessions.fork
      const rename = deps.sessions.rename
      if (fork === undefined || rename === undefined) {
        throw new ProtocolError('connector/unsupported', '这个连接器没有接分支')
      }
      const dshSessionId = requireSession(requireSid(params));
      const atSeqRaw = paramOf(params, 'atSeq');
      if (
        atSeqRaw !== undefined &&
        (typeof atSeqRaw !== 'number' ||
          !Number.isSafeInteger(atSeqRaw) ||
          atSeqRaw < 0)
      ) {
        throw new ProtocolError(
          'protocol/bad-frame',
          'atSeq 必须是安全非负整数（某一轮收口的事件序号）',
        )
      }
      const rows = await deps.sessions.list();
      const row = rows.find((item) => item.dshSessionId === dshSessionId);
      const sourceTitle = sourceTitleOf(
        row?.projections?.values['title'],
        row?.cwd,
      );
      const created = await fork({
        sessionId: dshSessionId,
        ...(atSeqRaw === undefined ? {} : { atSeq: atSeqRaw }),
      });
      // rename 失败就如实抛：fork 已经建了（桌面同样不回滚，`service.ts:484`），
      // 但别把"没改成标题"说成"没 fork 成功"。
      if (sourceTitle !== undefined) {
        await rename(
          created.childSessionId,
          increasedForkTitle(sourceTitle),
        );
      }
      return { sid: await deps.aliases.ensure(created.childSessionId) };
    },

    'session.list': async (params) => {
      const rows = await deps.sessions.list()
      // **分页**（2026-11-01）：`{limit, offset}` 都是可选非负整数。
      // 不传 `limit` = **整表**，老手机的行为一个字不变；传了才切。
      //
      // 切在**分配别名之前**：没发出去的行不该在别名表里留下条目 —— 否则每翻一页
      // 都给整表铸一遍别名，分页省下的字节又拿 CPU 还回去，而别名表是有上限的。
      //
      // `hasMore` 数的是"宿主这一份可见清单里还有没有下一段"，**不是** `limit` 的倍数
      // 关系：会话数随时会变，手机据此决定还要不要显示"加载更多"。
      // 顺序归宿主（它按活动排序，`session-controller/src/index.ts:272-282`），
      // 所以 `offset` 是"离最新那一端第几行"—— 这段时间里有新会话进来会整体后移，
      // 手机按 `sid` 去重（同一条不会出现两遍），最坏是少看一行、滑一下就来。
      const limit = optionalCount(params, 'limit')
      const offset = optionalCount(params, 'offset') ?? 0
      const page = limit === undefined ? rows.slice(offset) : rows.slice(offset, offset + limit)
      const hasMore = limit === undefined ? false : offset + limit < rows.length
      // 别名可以**并发**分配：不同会话之间互不影响，同一个会话则由 `ensure` 自己合流
      // （见 `alias.ts` 的说明）。逐字段构造给手机的行，**不 spread** ——
      // `dshSessionId` 绝不能过线（中继与手机只见 `sid`）。
      //
      // **父级也要过同一张别名表**：`parentSessionId` 是 DSH 的会话 id
      // （`dsh/sessions.ts` 的 `SessionSummaryRow.parentSessionId`），
      // 原样发出去就是把 DSH 的 id 漏过线 —— 与 `session.create` 那条同一个错
      // （见本文件 `session.create` 的注释）。根会话没有父级 ⇒ **不给这个键**，
      // 也不为 `undefined` / 空串建别名（前者会塞一行空映射，后者会铸出一个
      // 不存在的父级 —— 手机拿到它会让 `←` 打开一个空会话）。
      const assigned = await Promise.all(
        page.map(async (row) => ({
          row,
          sid: await deps.aliases.ensure(row.dshSessionId),
          parentSid:
            row.parentSessionId === undefined || row.parentSessionId === ''
              ? undefined
              : await deps.aliases.ensure(row.parentSessionId),
        })),
      )
      // 只为当前页未 dismissed 的变更请求绑定 URL 附带已知状态，避免泄露分页外会话数据
      // 并在非 forge 场景保持零字节增量（见 `docs/adr/0416-session-row-forge-badges.md`）。
      const forgeUrls =
        deps.forge === undefined ? [] : collectForgeChangeRequestUrls(page)
      const forgeChangeRequestStates:
        | Readonly<Record<string, ForgeChangeRequestListState>>
        | undefined =
        deps.forge === undefined || forgeUrls.length === 0
          ? undefined
          : await deps.forge.statesFor(forgeUrls)
      return {
        sessions: await Promise.all(
          assigned.map(async ({ row, sid, parentSid }) => ({
            sid,
            updatedAt: row.updatedAt,
            running: row.running,
            blank: row.blank,
            subagent: row.subagent,
            // **父级（别名形式）**：手机侧「子会话头部的父级」与「← 返回父会话」
            // 走的就是它 —— 导航记忆只有一层，往深处走一层就不对了
            // （`.agents/notes/implemented/2026-10-23-subagent-header-parent-from-data.md`）。
            // 根会话（`parentSessionId === undefined`）**不带这个键**：
            // 不给 = 根；给空串会把根读成"父级叫空"的子会话。
            ...(parentSid === undefined ? {} : { parentSessionId: parentSid }),
            // **当前模型从真投影来**，不是占位：`modelSelection` 的 `next ?? lastUsed`
            // （`dsh/models.ts`）。取不到就**不给这个字段** —— 手机显示"未选择"，
            // 而不是猜一个把"看起来连着"当成"连着"。
            ...(deps.models === undefined
              ? {}
              : (() => {
                  const model = deps.models.modelOf(sid)
                  return model === undefined ? {} : { model }
                })()),
            ...(row.cwd === undefined ? {} : { cwd: row.cwd }),
            // **投影提示原样透送**：`projections.values.title` 就是列表标题，
            // Web 的列表行读的是同一个东西（`list.ts:291-312` 的 hints）。
            // 冷行（从没打开过的会话）也有值 —— DSH 为它读持久缓存。
            // 手机据此显示标题；空标题显示「未命名」，不拿目录名兜底
            // （DSH 的 `sessionTitle` 同一条，`ui-workspace/src/client/tree.ts:296`）。
            //
            // **但 `values.subagentCatalog` 里的 id 必须过别名表**：它与
            // `session.projections` 的应答是**同一份投影**，那条路过
            // `aliasSubagentCatalog`（`:843`），这条路原先原样透传 —— 于是子会话
            // 的 **DSH 会话 id 从这里漏到线上**（2026-10-25 由金样夹具抓到：
            // 假目录项的 id 是 `dsh-2`，`connection-methods.test.ts` 的
            // "DSH 会话侧的东西不许过线"当场红）。两处必须是同一份变换 ——
            // 否则"同一件事两个出口"就会有一处先漏。
            ...(row.projections === undefined
              ? {}
              : {
                  projections: {
                    ...row.projections,
                    values: (await aliasSubagentCatalog(
                      row.projections.values,
                      deps.aliases,
                    )) as Record<string, unknown>,
                  },
                }),
          })),
        ),
        ...(forgeChangeRequestStates === undefined ||
        Object.keys(forgeChangeRequestStates).length === 0
          ? {}
          : { forgeChangeRequestStates }),
        hasMore,
      }
    },
  }

  // 模型目录：与 `job.*` / `interaction.respond` 一样按能力位挂（契约 §7）。
  if (deps.models !== undefined) {
    handlers['session.modelCatalog'] = async () => {
      const catalog = await deps.models!.catalog()
      // 目录拿不到就**明说**，不给空数组：空数组会被手机读成"没有可用模型"，
      // 而真实原因可能是某个 provider 的 key 没配。
      if (catalog === undefined) return { available: false }
      return { available: true, catalog }
    }
  }

  // 端点自报：与 `job.*` / `interaction.respond` 一样按能力位挂（契约 §7）。
  // 缺了 `endpoints` 时 `endpoint.describe` 不出现 —— 手机侧看到的是  // "这个方法不存在"，而不是一个回 `unsupported` 的按钮。
  if (deps.endpoints !== undefined) {
    handlers['endpoint.describe'] = () => deps.endpoints!.describe()
  }

  // 子会话**唯一的写入口**：给可继续子会话投递一条人写的消息。
  //
  // 直接对子会话调 `session.prompt` 会被宿主拒成
  // `internal: session "…" is owned by subagent routing`（2026-10-21 真机实测，
  // 手机侧表现成「发送失败：…is owned by subagent routing」）。而手机在子会话里
  // 给的是**正常输入框**（可继续档，`docs/subsystems/subagent-page.md` §5）——
  // 输入框能用、发出去必失败，正是"承诺了但做不到"。DSH 的入口是
  // `SubagentRuntime.prompt`（`packages/subagent/subagent/src/index.ts:447`）。
  //
  // 父级从**清单行**来（`parentSessionId` 只在子会话行上出现），
  // 与 `follow` / `page` 的地址解析同一个出处（`dsh/sessions.ts` 的
  // `resolveSessionAddress`）：两处各推一次父级就是第二份会漂的真值。
  if (deps.subagents !== undefined) {
    handlers['subagent.prompt'] = async (params, context) => {
      const dshChildId = requireSession(requireSid(params))
      const requestId = context.requestId
      if (requestId === undefined || requestId === '') {
        throw new ProtocolError('protocol/bad-frame', 'requestId 必填：写操作必须带幂等键')
      }
      const content = requireContent(params)
      const mode = paramOf(params, 'mode')
      if (mode !== undefined && mode !== 'queue' && mode !== 'steer') {
        throw new ProtocolError('protocol/bad-frame', 'mode 必须是 queue 或 steer')
      }
      const rows = await deps.sessions.list()
      const row = rows.find((item) => item.dshSessionId === dshChildId)
      if (row === undefined || !row.subagent || row.parentSessionId === undefined) {
        // 这个 sid 不是子会话（或清单里查不到父级）：那是客户端用错了方法，
        // 不是宿主故障 —— 让它按 bad-frame 重试/改正，别伪装成连接问题。
        throw new ProtocolError(
          'protocol/bad-frame',
          '这个会话不是子智能体的子会话：投递请走 session.prompt',
        )
      }
      const receipt = await deps.subagents!.deliver({
        childSessionId: dshChildId,
        requestId,
        content,
        delivery: mode === 'steer' ? 'steer' : 'queue',
      })
      return { accepted: true, messageId: receipt.messageId }
    }
  }

  // 会话投影：一个方法打开全部只读面（见 `dsh/projections.ts` 的文件头）。
  // **按能力位挂**：缺 `sessionProjections` 服务时这个方法不出现 ——
  // 与 `job.*` 同一条纪律（手机侧看到"不存在"而不是一个必然失败的按钮）。
  if (deps.projections !== undefined) {
    handlers['session.projections'] = async (params) => {
      const dshSessionId = requireSession(requireSid(params))
      const values = await deps.projections!.of(dshSessionId)
      return aliasSubagentCatalog(values, deps.aliases)
    }

    // **跨会话用量汇总**（方案见
    // `.agents/notes/implemented/2026-11-08-usage-summary-from-list-rows.md`）。
    //
    // ## 数据从哪来（2026-11-08 改）
    //
    // `session.list` 的每一行**已经带着** `projections.values.tokenUsage`
    // （白名单 `protocol/session-row.ts` 的 `SESSION_ROW_PROJECTION_KEYS`）——
    // 那是宿主自己折好的四个桶（`token-meter/src/usage-projection.ts:149` 的
    // `view: state => state.totals`），与列表行、单会话统计条同一个真值。
    // 所以总量 / 分项 / 项目 / 会话**只读一次清单**就够了。
    //
    // 原来这里是"每个会话读一次 `session.projections`"：冷会话要把整份日志
    // 读进来算全部投影，本机 327 个会话 / 539 MB 日志 ⇒ 页面在真机上永远
    // 空着（2026-11-08 用户反馈「用量怎么也不显示」）。逐会话读投影是把清单
    // 已经给过的东西再算一遍：不是更准，只是更慢。
    //
    // 只有**这一行没有 `tokenUsage` 提示**的会话才回落一次精确读（冷行缺
    // 持久缓存 / 该部署没装 token-meter）—— 数值仍来自同一个投影。
    //
    // ## 按天活动要 `days`
    //
    // `trajectory`（每轮的起步时间与 token）**不在列表行白名单里**，逐个读
    // 它就是原来那条慢路径。所以只在请求带 `days` 时读，且只读**窗口内更新
    // 过**的会话；同一会话按投影水位缓存，翻页 / 重进不重读。
    const dayCache = new Map<
      string,
      { watermark: string; days: Map<string, { turns: number; tokens: number }> }
    >()
    /** 缓存的会话数上限：它只是"少读一遍"，不是账本，不该无限长。 */
    const DAY_CACHE_LIMIT = 512
    /**
     * 一次请求最多扫多久（毫秒）。
     *
     * ## 为什么按**时间**而不是按条数
     *
     * 那个常量从前叫 `DAY_SCAN_BATCH = 4`：每次请求只新扫 4 个会话。在本机
     * 实测的规模上这是灾难 —— 2026-11-15 量到 **517 个会话全在 60 天窗口内**
     * （合计 670 MB 日志），于是"扫完"要 **130 个来回**；而每个来回都要重做
     * 一遍 `session.list()` 与整份总量聚合。用户看到的就是"用量页加载半天"，
     * 而只要其中一次投影读失败，整页就变成一句报错。
     *
     * 按时间分批把来回数压成"总工作量 ÷ 每请求预算"（本机约 4 次），并且
     * **不用条数当判据**：同一个数在快机器上太保守、在慢机器上又太激进。
     *
     * Note: 517 个会话 / 670 MB 的实测与"为什么不裁应答、不落盘、不加超时" ——
     * 见 `.agents/notes/implemented/2026-11-15-usage-scan-budget-and-diffstat.md`
     */
    const DAY_SCAN_BUDGET_MS = 1500
    /**
     * 同时在读的会话数（**并发度**，不是"一批到此为止"）。
     *
     * 与从前的 `DAY_SCAN_BATCH` 同值：每个会话都要读一次它的投影，
     * 再大就会在同一瞬间抢宿主的投影服务。
     */
    const DAY_SCAN_CONCURRENCY = 4

    handlers['usage.summary'] = async (params) => {
      const rows = await deps.sessions.list()
      // 别名可以**并发**分配（与 `session.list` 同一条纪律）：不同会话互不影响，
      // 同一个会话由 `ensure` 自己合流。
      const assigned = await Promise.all(
        rows.map(async (row) => ({ row, sid: await deps.aliases.ensure(row.dshSessionId) })),
      )
      // **子智能体会话不计入**：与 `sessionVisible` 同一条规则（`ui-workspace`
      // 的 `tree.ts:245`）—— 子智能体的用量已经含在父会话的账里，
      // 再算一遍就是双计。
      const visible = assigned.filter(({ row }) => !row.subagent)
      // 逐行取总量与四个桶：**清单已经给过的不再读投影**。
      const usages = await Promise.all(
        visible.map(async ({ row }) => {
          const hinted = row.projections?.values?.['tokenUsage']
          if (hinted !== undefined) {
            return { tokens: tokenTotalOf(hinted), buckets: bucketsOf(hinted) }
          }
          // 这一行没有提示：回落一次精确读（数值仍来自同一个投影）。
          const values = (await deps.projections!.of(row.dshSessionId)) as {
            tokenUsage?: unknown
          }
          return {
            tokens: tokenTotalOf(values.tokenUsage),
            buckets: bucketsOf(values.tokenUsage),
          }
        }),
      )
      const grandTotal = usages.reduce((sum, entry) => sum + entry.tokens, 0)
      const totalBuckets = usages.reduce<TokenBuckets>(
        (acc, entry) => ({
          uncachedInputTokens: acc.uncachedInputTokens + entry.buckets.uncachedInputTokens,
          outputTokens: acc.outputTokens + entry.buckets.outputTokens,
          cacheReadTokens: acc.cacheReadTokens + entry.buckets.cacheReadTokens,
          cacheWriteTokens: acc.cacheWriteTokens + entry.buckets.cacheWriteTokens,
        }),
        { ...ZERO_BUCKETS },
      )
      // **按天活动要 `days`**：`trajectory` 不在列表行白名单里，逐会话读它就是
      // 那条慢路径。只读**窗口内更新过**的会话，同一会话按投影水位缓存。
      // 不带 `days` 时响应里没有 `byDay`（老手机按"没报"处理，不画热力图）。
      const days = optionalCount(params, 'days')
      if (days !== undefined && (days < 1 || days > 366)) {
        throw new ProtocolError('protocol/bad-frame', 'days 必须是 1..366 的整数')
      }
      const byDay: { date: string; turns: number; tokens: number }[] = []
      let daysProgress: { scanned: number; total: number } | undefined
      /** 读不出来的会话数（那几天的活动**不计入**）；吞不掉的读失败在这里露出来。 */
      let daysFailed: number | undefined
      if (days !== undefined) {
        const sinceMs = Date.now() - days * 86_400_000
        const sinceDate = localDateKey(new Date(sinceMs))
        // **最近更新的先扫**：活动的"大头"几乎总在最近的会话上，先给最有用的一段。
        const inWindow = visible
          .filter(({ row }) => row.updatedAt >= sinceMs)
          .sort((a, b) => b.row.updatedAt - a.row.updatedAt)
        const watermarkOf = (row: (typeof inWindow)[number]['row']): string =>
          // 水位取清单行给的投影序号（它随会话事件前进）；没有提示的冷行
          // 退回 `updatedAt`。水位没变 ⇒ 这段日志没变 ⇒ 同一份按天表可复用。
          `${row.projections?.asOfSeq ?? ''}@${row.updatedAt}`
        // 先收缓存里的，再按批扫没缓存的。
        const cachedDays = new Map<
          string,
          Map<string, { turns: number; tokens: number }>
        >()
        const stale: typeof inWindow = []
        for (const entry of inWindow) {
          const cached = dayCache.get(entry.row.dshSessionId)
          if (cached !== undefined && cached.watermark === watermarkOf(entry.row)) {
            cachedDays.set(entry.row.dshSessionId, cached.days)
          } else {
            stale.push(entry)
          }
        }
        // **按时间预算分批扫**（见 [DAY_SCAN_BUDGET_MS]）：一次请求尽量多扫几个，
        // 扫不完的下一批接着（`daysProgress` 报进度）。
        const deadline = Date.now() + DAY_SCAN_BUDGET_MS
        /** 已经**试过**的条数（成功与失败都算）：进度按它走，否则追不上 `total`。 */
        let attempted = 0
        const unreadable = new Set<string>()
        while (
          attempted < stale.length &&
          // 至少跑一批：预算再紧也不能 0 进度，否则手机那个补批循环会空转到天亮。
          (attempted === 0 || Date.now() < deadline)
        ) {
          const batch = stale.slice(attempted, attempted + DAY_SCAN_CONCURRENCY)
          // **一个会话读不出来不该把整页打成错误**：从前这里是 `Promise.all`，
          // 只要有一个 `projections.of` 抛（投影侧 30 s 上限 / 会话正在释放），
          // 整个 `usage.summary` 就失败，手机上是一句"拉取用量汇总失败" ——
          // 而用户真正想知道的是"其余 500 个会话用了多少"。
          // 现在失败只让**那个会话**的活动缺席，并如实报进 `daysFailed`。
          const settled = await Promise.allSettled(
            batch.map(async ({ row }) => {
              const values = (await deps.projections!.of(row.dshSessionId)) as {
                trajectory?: unknown
              }
              return { row, days: turnsByDayOf(values.trajectory) }
            }),
          )
          settled.forEach((result, index) => {
            const row = batch[index]!.row
            if (result.status === 'rejected') {
              // 读不出来 ≠ 那几天是 0 轮：它的活动**不进** `byDay`，
              // 数量进 `daysFailed`，页面明说"有 N 个会话读不出来"。
              unreadable.add(row.dshSessionId)
              return
            }
            const computed = result.value.days
            dayCache.set(row.dshSessionId, {
              watermark: watermarkOf(row),
              days: computed,
            })
            cachedDays.set(row.dshSessionId, computed)
          })
          attempted += batch.length
        }
        if (dayCache.size > DAY_CACHE_LIMIT) {
          let excess = dayCache.size - DAY_CACHE_LIMIT
          for (const key of dayCache.keys()) {
            if (excess <= 0) break
            dayCache.delete(key)
            excess -= 1
          }
        }
        daysProgress = {
          scanned: inWindow.length - (stale.length - attempted),
          total: inWindow.length,
        }
        if (unreadable.size > 0) daysFailed = unreadable.size
        // 按天合并：**轮次与 token 都是真值**（token 来自每轮 `assistant/message.usage`
        // 的累加，见 `dsh/trajectory.ts`）。日期升序 —— 热力图画的是连续的一段日历。
        // 窗口外的日期不返回（`trajectory` 保留的 200 轮可能跨出窗口）。
        const dayMap = new Map<string, { turns: number; tokens: number }>()
        for (const sessionDays of cachedDays.values()) {
          for (const [date, acc] of sessionDays) {
            if (date < sinceDate) continue
            const total = dayMap.get(date) ?? { turns: 0, tokens: 0 }
            total.turns += acc.turns
            total.tokens += acc.tokens
            dayMap.set(date, total)
          }
        }
        byDay.push(
          ...[...dayMap.entries()]
            .map(([date, acc]) => ({ date, turns: acc.turns, tokens: acc.tokens }))
            .sort((a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : 0)),
        )
      }
      // **按项目（工作区目录）聚合**：`cwd` 就是 `session.list` 已经在发的那个
      // 字段（`dsh/sessions.ts` 的 `...(item.cwd === undefined ? {} : { cwd })`）。
      // 用户 2026-10-19 原话：「用量你最好也是做成一个页面的……总量，单个项目
      // 使用量是吧」。DSH 没有跨会话汇总接口，所以这一层聚合（见方法头的说明）。
      //
      // **`cwd` 为空的会话单独一档**（`path: ''`）：不猜一个项目归属。
      // 空目录名在手机上显示成「未关联项目」。
      const byProjectMap = new Map<string, { tokens: number; sessions: number }>()
      visible.forEach(({ row }, i) => {
        const path = row.cwd ?? ''
        const acc = byProjectMap.get(path) ?? { tokens: 0, sessions: 0 }
        acc.tokens += usages[i]!.tokens
        acc.sessions += 1
        byProjectMap.set(path, acc)
      })
      const byProject = [...byProjectMap.entries()]
        .map(([path, acc]) => ({ path, tokens: acc.tokens, sessions: acc.sessions }))
        .filter((entry) => entry.tokens > 0)
        .sort((a, b) => b.tokens - a.tokens)
      return {
        sessions: visible.length,
        grandTotalTokens: grandTotal,
        // 四个分项（键名是 DSH 的原名，手机自己给中文标签）。
        totals: totalBuckets,
        // **`byDay` 只在请求带 `days` 时出现**：按天活动要读 `trajectory`，
        // 那是逐个会话的日志读 —— 页面先拿总量，活动另起一次、分批补齐。
        // `daysProgress` 说这一批扫到哪了（`scanned == total` 才算完整）。
        ...(days === undefined
          ? {}
          : {
              byDay,
              daysProgress: daysProgress ?? { scanned: 0, total: 0 },
              // **读不出来的会话数**（缺席 = 0）：那些会话的活动没有计入，
              // 所以这半份账要自己说清楚（与 `daysProgress` 同一条纪律）。
              ...(daysFailed === undefined ? {} : { daysFailed }),
            }),
        byProject,
        // 逐字段构造，**不 spread** —— 且只给手机认识的 `sid`
        // （`dshSessionId` 绝不能过线，契约 §5.1）。
        //
        // **不再截断到 5 条**：2026-10-19 起用量是**独立页面**（`ui/usage_page.dart`），
        // 一页能放很多行；截断会让"更多会话"看不见。排序仍然是
        // "用量大的在前"（手机侧自己决定怎么分组/折叠）。
        bySession: visible
          .map(({ row, sid }, i) => ({
            sid,
            // 标题从列表行的投影提示来（与 `session.list` 同一个来源）；
            // 取不到就空串，手机自己按 DSH 的链退到「未命名」。
            title: titleOf(row),
            // 项目目录（**同一个来源**：`session.list` 的 `cwd`）。
            // 空串 = 这台电脑没给 `cwd`，手机显示成「未关联项目」。
            cwd: row.cwd ?? '',
            tokens: usages[i]!.tokens,
          }))
          // 全零的会话不进榜：一张"0 tok"的行说的是"没数据"，不是"用了 0"。
          .filter((entry) => entry.tokens > 0)
          .sort((a, b) => b.tokens - a.tokens),
      }
    }
  }

  // 工作区面：会话列表**按它分组**（Web 的侧栏就是 工作区 → 会话）。
  // **按能力位挂**：缺 `workspaceController` 时这个方法不出现，手机的列表
  // 退回不分组 —— 如实降级，而不是按 `cwd` 猜一个分组。
  if (deps.workspaces !== undefined) {
    // 这个面的五种返回体都是"一串会话 id"，而**换别名的规则只有一份**：
    // `WorkspaceView.sessionIds` / `archivedSessionIds` / `pinnedSessionIds`
    // 都是 DSH 的 id，手机与中继只见 `sid`（与 `session.list` 同一条纪律）。
    // 同一份载荷里只换一半 = 手机拿到一串它不认识的 id，分组/归档/置顶全对不上。
    const aliased = (ids: readonly string[]) =>
      Promise.all(ids.map((id) => deps.aliases.ensure(id)))

    handlers['workspace.list'] = async () => {
      const snapshot = await deps.workspaces!.list()
      const workspaces = await Promise.all(
        snapshot.workspaces.map(async (row) => ({
          workspaceId: row.workspaceId,
          title: row.title,
          path: row.path,
          // **`createdAt` 必须过线**：手机用"组内最大 updatedAt、没有会话时用它"
          // 来算"最近工作区"（`app/lib/data/app_model.dart` 的 `newSessionWorkspaceId`）。
          // 2026-10-25 之前这里漏了这个键 —— 端口有（`dsh/workspaces.ts:203`）、
          // 手机也在读（`readWorkspaceList`），**只有这一层没写**，于是手机上
          // `createdAt` 恒为空串、"空工作区当最旧"那条分支在生产里永远走不到。
          // 金样（`connector/tests/fixtures/wire-shapes.json`）现在收的就是这一行，
          // 漏写成因与回归网都在那里。
          createdAt: row.createdAt,
          sessionIds: await aliased(row.sessionIds),
        })),
      )
      // 归档集与置顶集各多一列；三列一起换，不留下"半份别名"。
      return {
        workspaces,
        archivedSessionIds: await aliased(snapshot.archivedSessionIds),
        pinnedSessionIds: await aliased(snapshot.pinnedSessionIds),
      }
    }

    // 同工作区内重排（DOM insertBefore 语义）。**不改归属**：跨工作区的移动
    // 会被宿主拒成 `workspace/move-invalid`（`commands.ts:137-149`）。
    // 连接器不吞它、也不改写成"成功"；这个码不在手机的封闭错误表里，
    // 所以手机收到的是 `internal` + **宿主原文**（`protocol/methods.ts:265-275`）。
    handlers['workspace.insertSessionBefore'] = async (params) => {
      const workspaceId = requireString(params, 'workspaceId')
      const dshSessionId = requireSession(requireSid(params))
      // 锚点可选：不给 = 追加到末尾（`types.ts:107-112`）。给了就必须是**能解出
      // DSH id 的别名** —— 认不出就是 `session/not-found`，与其它方法同一条。
      const beforeSessionId =
        paramOf(params, 'beforeSid') === undefined
          ? undefined
          : requireSession(requireString(params, 'beforeSid'))
      const order = await deps.workspaces!.insertSessionBefore(
        workspaceId,
        dshSessionId,
        beforeSessionId,
      )
      return { sessionIds: await aliased(order) }
    }

    // 工作区排序（拖动侧栏的项目头）。与上面那条的区别：那条改**组内会话**顺序，
    // 这条改**工作区自己**的顺序。工作区 id 不是别名（`workspace.list` 也原样给），
    // 所以不过 `aliased` —— 返回的是**整份** `{workspaceIds}`。
    handlers['workspace.insertBefore'] = async (params) => {
      const workspaceId = requireString(params, 'workspaceId')
      const beforeWorkspaceId =
        paramOf(params, 'beforeWorkspaceId') === undefined
          ? undefined
          : requireString(params, 'beforeWorkspaceId')
      return {
        workspaceIds: await deps.workspaces!.insertBefore(
          workspaceId,
          beforeWorkspaceId,
        ),
      }
    }

    handlers['workspace.pin'] = async (params) => ({
      pinnedSessionIds: await aliased(
        await deps.workspaces!.pin(requireSession(requireSid(params))),
      ),
    })

    handlers['workspace.unpin'] = async (params) => ({
      pinnedSessionIds: await aliased(
        await deps.workspaces!.unpin(requireSession(requireSid(params))),
      ),
    })

    // 归档 / 取消归档。**写路径就这两个**，各自带幂等键（`IDEMPOTENT_METHODS`）：
    // 归档是用户指令，重发不该落两次（虽然宿主侧幂等，但指令层不该靠它兜）。
    // 归档运行中的会话会被宿主拒成 `workspace/session-active`（`commands.ts:160-167`）——
    // 那是**信息**不是故障：Web 因此弹"停止并归档"对话，带 `stopActivity` 重试
    // （`ui-workspace/src/client/index.ts:190-208`）。这里照同一条，把开关过线；
    // 那个码在 `ERROR_TABLE` 里，所以它**原样到手机**（`dsh/workspaces.ts` 的
    // `asProtocolError`），不是 `internal`。
    handlers['workspace.archive'] = async (params) => {
      const dshSessionId = requireSession(requireSid(params))
      const stopActivity = paramOf(params, 'stopActivity') === true
      return {
        archivedSessionIds: await aliased(
          await deps.workspaces!.archive(dshSessionId, stopActivity),
        ),
      }
    }

    handlers['workspace.unarchive'] = async (params) => ({
      archivedSessionIds: await aliased(
        await deps.workspaces!.unarchive(requireSession(requireSid(params))),
      ),
    })

    // 改名：`{workspaceId, title}` → 改后的**那一行**。
    //
    // 三条纪律：
    // 1. **不在这里 trim / 判空** —— 宿主先 `trim()` 再判（`commands.ts:84-87`），
    //    空标题报 `gateway/bad-request`（在 `ERROR_TABLE` 里）。这一层再判一次就是
    //    两份规则。DSH 0.4 起 rename 允许重名（`commands.ts:78-93`），
    //    `workspace/name-conflict` 只为旧连接器保留，这里不预判。
    // 2. 工作区 id **不过 `aliased`**：它不是别名，`workspace.list` 也原样给
    //    （与 `workspace.insertBefore` 同一条）。
    // 3. `sessionIds` **要过 `aliased`** —— 这一行里有 id 列表，同一份载荷里
    //    只换一半就是 bug（见 `workspace.list` 的注释）。手机拿到明文 id 会分组错位。
    handlers['workspace.rename'] = async (params) => {
      const row = await deps.workspaces!.rename(
        requireString(params, 'workspaceId'),
        requireString(params, 'title'),
      )
      return {
        workspace: {
          workspaceId: row.workspaceId,
          title: row.title,
          path: row.path,
          createdAt: row.createdAt,
          sessionIds: await aliased(row.sessionIds),
        },
      }
    }

    // 删除工作区注册。**只删注册**：目录与会话都留着（宿主
    // `commands.ts:141` 的原注释）。手机上因此不能写成"删除项目"。
    //
    // 应答 `{deleted: true}` 照宿主（`types.ts:149-151`）；这个 `true` 是
    // 形状的一部分，不是我们判出来的 —— 失败会抛 `workspace/not-found`。
    handlers['workspace.delete'] = async (params) => {
      await deps.workspaces!.delete(requireString(params, 'workspaceId'))
      return { deleted: true }
    }
  }

  // 权限预设：清单与写路径都按能力位挂（`dsh/permissions.ts` 的文件头列了三个服务键）。
  if (deps.permissions !== undefined) {
    const permissions = deps.permissions
    handlers['permission.catalog'] = async () => {
      const catalog = await permissions.catalog()
      // 与 `session.modelCatalog` 同一条纪律：拿不到就**明说**，不给空数组 ——
      // 空数组会被手机读成"没有可用预设"，而真实原因可能是这个部署没配预设表。
      if (catalog === undefined) return { available: false }
      return { available: true, catalog }
    }

    // 切权限。**带幂等键**（`IDEMPOTENT_METHODS`）—— 分发前就拦，所以这里一定拿得到，
    // 不需要再查一遍（与 `session.select-model` 同一个口径）。
    handlers['permission.switch'] = async (params) => {
      const sid = requireSid(params)
      requireSession(sid)
      const preset = requireString(params, 'preset')
      // 边界校验：`preset` 被拼进 `/permission <preset>` 这条命令行。
      // 已核实 DSH 的 `parseCommand` 只把命令名之后的所有内容当 `rawInput`
      // （`interaction/commands/src/index.ts:125-132`），所以换行**变不成第二条命令**；
      // 但空串与首尾空白必须在这里拦掉：空串会让 DSH 回"当前预设是 X"
      // （`permission-presets/src/index.ts:266-268`），那是一次**假的切换成功**。
      if (preset.trim() === '' || preset !== preset.trim()) {
        throw new ProtocolError('protocol/bad-frame', 'preset 必须是非空且不带首尾空白的字符串')
      }
      // 同上：权限档的真值是宿主落的 `permission/preset` 事件
      // （`permission-presets/src/index.ts:416`），挂载级听 `session/event` 后广播，
      // 于是"Web 改的"与"手机改的"走同一条通知。这里不再自己发。
      return permissions.switchTo(sid, preset)
    }
  }

  // 通用命令门：**宿主注册过的命令都放行**（判据见上面那段"手机上的命令面"）。
  // 与 Web 同一个 DSH 方法（`commands.execute`，`interaction/commands/src/index.ts:360`；
  // Web 侧 `session-controller/.../session.ts:388`），执行那段在 `dsh/command-line.ts`。
  if (deps.commandLine !== undefined) {
    const commandLine = deps.commandLine
    // **带幂等键**（`IDEMPOTENT_METHODS`）：分发前就拦，所以这里一定拿得到。
    // 键只保证"同一次重发不跑两遍"（同键合流 / 24 h 内命中缓存）——
    // 这是崩溃窗口里唯一的保护，见文件头的"代价"第 2 条。
    handlers['command.execute'] = async (params) => {
      const sid = requireSid(params)
      requireSession(sid)
      const line = requireString(params, 'line')
      // 手机输入框是单行；换行会让一条命令变成"命令 + 一段 rawInput"，
      // 而 DSH 的 `parseCommand` 只认行首那一条（`index.ts:126` 的正则不跨行）。
      // 与其让它悄悄进 rawInput，不如在这里拦掉。
      if (/[\r\n]/.test(line)) {
        throw new ProtocolError('protocol/bad-frame', 'line 不能包含换行')
      }
      // 名字解析不出（`/etc/passwd 是啥` 这种）也交给宿主：它会回 `undefined`，
      // 手机按 Web 的同一条推导退成普通消息（`machine.ts:170-175`）。
      // 名字解析得出就原样执行 —— 认不认识这个名字是宿主的事（`find(agent,name)`），
      // 不是连接器的事：在这里再判一次就是第二份名单。
      return commandLine.run(sid, line)
    }
  }

  // 技能目录（只读，契约 §5.7）：桌面 `/` 菜单的另一半。
  // **按能力位挂**（`sessionSkillCatalog` 服务在不在）—— 缺了手机菜单里就没有
  // "技能"那一段，而不是一个会回错的候选。
  if (deps.skills !== undefined) {
    const skills = deps.skills
    handlers['skill.catalog'] = async (params) => {
      const sid = requireSid(params)
      // 不认识就 `session/not-found`（与 `session.projections` 同一个判据）。
      requireSession(sid)
      return skills.of(sid)
    }
  }

  /**
   * 解析 `p2p.negotiate` 的候选数组（规范 `p2p-direct.md` §4.1）。
   *
   * 形状不对一律 `gateway/bad-request`：这些字段是**手机侧填给我们的**，不是宿主给的，
   * 所以与 `settings.update` 的越界同一归类（`protocol/bad-frame` 留给"解帧就失败"）。
   * 上限 16 条：候选由两端自己枚举，一条地址一条；更多只可能是伪造或 bug。
   */
  const p2pCandidates = (value: unknown): P2pCandidate[] => {
    if (!Array.isArray(value)) throw new ProtocolError('gateway/bad-request', 'candidates 必须是数组')
    if (value.length > 16) throw new ProtocolError('gateway/bad-request', 'candidates 最多 16 条')
    return value.map((item, index) => {
      if (item === null || typeof item !== 'object') {
        throw new ProtocolError('gateway/bad-request', `candidates[${index}] 必须是对象`)
      }
      const row = item as Record<string, unknown>
      const family = row['family']
      const ip = row['ip']
      const port = row['port']
      const kind = row['kind']
      if (family !== 4 && family !== 6) {
        throw new ProtocolError('gateway/bad-request', `candidates[${index}].family 只能是 4 或 6`)
      }
      if (typeof ip !== 'string' || ip === '') {
        throw new ProtocolError('gateway/bad-request', `candidates[${index}].ip 必填`)
      }
      if (typeof port !== 'number' || !Number.isInteger(port) || port <= 0 || port > 65_535) {
        throw new ProtocolError('gateway/bad-request', `candidates[${index}].port 不合法`)
      }
      if (kind !== 'host' && kind !== 'srflx') {
        throw new ProtocolError('gateway/bad-request', `candidates[${index}].kind 只能是 host / srflx`)
      }
      return { family, ip, port, kind }
    })
  }

  // P2P 打洞协商（契约 §5.7；规范 `docs/subsystems/p2p-direct.md`）。
  //
  // **按能力位挂**（`caps.p2p`，判据是 `config.ts` 的 `p2pAvailable`：模式 auto 且没被
  // `enableP2p` 关掉）：缺了就不挂，手机侧看到 `repo.info` 里没有这个方法 ⇒ 从不发起，
  // 而不是发一次换一个"不支持"。
  //
  // 应答只有"我方候选"：打洞在后台继续，成功后电脑侧自己起一条连接
  // （`transport/p2p/negotiator.ts`）。手机收到候选就开始打洞；它超时了就是留在中转。
  if (deps.p2p !== undefined) {
    const p2p = deps.p2p
    handlers['p2p.negotiate'] = async (params) => {
      const body = params === null || typeof params !== 'object' ? {} : (params as Record<string, unknown>)
      const connId = body['connId']
      if (typeof connId !== 'string' || !/^[0-9a-f]{8}$/.test(connId)) {
        throw new ProtocolError('gateway/bad-request', 'connId 必须是 8 位十六进制')
      }
      const punchKeyB64 = body['punchKey']
      if (typeof punchKeyB64 !== 'string' || punchKeyB64 === '') {
        throw new ProtocolError('gateway/bad-request', 'punchKey 必填（base64url）')
      }
      const punchKey = Buffer.from(punchKeyB64, 'base64url')
      if (punchKey.length !== 32) {
        throw new ProtocolError('gateway/bad-request', 'punchKey 必须是 32 字节')
      }
      const candidates = p2pCandidates(body['candidates'])
      return p2p.negotiate({ connId, punchKey, candidates })
    }
  }

  // 可选服务的方法**按需挂**：表里没有它，`repo.info` 自然也不会报它（契约 §7 的能力位模型）。
  // Agent 预设：只有目录这一个读面（写路径是 `session.create({agentPreset})`）。
  if (deps.agentPresets !== undefined) {
    const presets = deps.agentPresets
    handlers['agentPresets.list'] = async () => {
      const roster = await presets.roster()
      // 与 `permission.catalog` 同一条纪律：拿不到就**明说**，不给空数组 ——
      // 空数组会被手机读成"这个部署一个预设都没有"，而真实原因可能是服务没起来。
      if (roster === undefined) return { available: false }
      return { available: true, roster }
    }
  }

  // 设置面：三行设置（默认权限档 / 默认预设 / Session Log）的读写。
  // 范围由 `dsh/settings-face.ts` 的两张 allowlist 定，越界回 `gateway/bad-request`。
  if (deps.settings !== undefined) {
    const settings = deps.settings

    // 读：手机点名要哪几个 ns。不在可读 allowlist 里的**静默跳过**（问多了不该报错）。
    handlers['settings.describe'] = (params) => {
      const namespaces = stringArray(params, 'namespaces')
      return { sections: settings.describe(namespaces) }
    }

    // 写：**只发新值**（`mutate` 的 `{op:'set'}`），带 `expectedRevision` 乐观锁。
    // 返回改完之后的快照 —— 手机据此刷新那一行，不必自己猜。
    handlers['settings.update'] = async (params) => {
      const ns = requireString(params, 'ns')
      const path = stringArray(params, 'path')
      if (path.length === 0) {
        throw new ProtocolError('gateway/bad-request', 'path 不能是空数组')
      }
      try {
        const section = await settings.update({
          ns,
          path,
          value: (params as Record<string, unknown>).value,
          expectedRevision: (params as Record<string, unknown>).expectedRevision,
        })
        // **这里不发通知**：设置文档变了的真值同样是宿主事件
        // （`settings/document-updated`，`settings/src/index.ts:317,338`），
        // 由挂载级广播 —— 于是 Web 上改设置也一样能让手机跟上。
        return { section: section ?? null }
      } catch (error) {
        if (error instanceof SettingsScopeError) {
          throw new ProtocolError('gateway/bad-request', error.message)
        }
        if (error instanceof SettingsConflictError) {
          throw new ProtocolError('settings/conflict', error.message)
        }
        throw error
      }
    }
  }

  // `@` 的两个候选面（契约 §5.7）。**两个都必须挂**才给 `caps.references`，
  // 判据在 `dsh/caps.ts` 的 `referencesAvailable`（与装配层同一个函数）。
  //
  // `query` 允许空串：用户刚打完一个 `@` 时就是"这个目录下有什么"，
  // 空串不是缺陷。形状不对才是 `protocol/bad-frame` —— 形状校验在**方法面**做，
  // 与 `sid` 同一条纪律。
  if (deps.references !== undefined) {
    const references = deps.references
    /** `{sid, query}`：`query` 必须是字符串（可以是空串），**不做长度/字符裁剪**。 */
    const queryOf = (params: unknown): string => {
      const query = paramOf(params, 'query')
      if (typeof query !== 'string') {
        throw new ProtocolError('protocol/bad-frame', 'query 必须是字符串（可以是空串）')
      }
      return query
    }

    handlers['refs.files'] = async (params) => {
      const sid = requireSid(params)
      return { files: await references.files(sid, queryOf(params)) }
    }

    handlers['refs.sessions'] = async (params) => {
      const sid = requireSid(params)
      return { sessions: await references.sessions(sid, queryOf(params)) }
    }
  }

  // 插件清单与启停（契约 §5.7）。**只有清单与行级启停**：安装 / 卸载 / 升级
  // 动的是 profile 的 `package.json` 与 `pnpm-lock`，失败面手机上既看不见也修不了。
  // 安装 / 卸载 / 取消 / 看进度（契约 §5.7）。**同一份 `pluginManager` 服务**，
  // 但与清单/启停分开挂：安装面还需要宿主的事件订阅（阶段与日志）。
  if (deps.pluginInstall !== undefined) {
    const jobs = deps.pluginInstall
    /** 幂等键即安装句柄：漏了就不许起跑（重发会变成第二次 pnpm）。 */
    const jobIdOf = (context: { requestId?: string }): string => {
      const requestId = context.requestId
      if (requestId === undefined || requestId === '') {
        throw new ProtocolError('protocol/bad-frame', 'requestId 必填：安装/卸载必须带幂等键')
      }
      return requestId
    }

    handlers['plugin.install'] = (params, context) => {
      const spec = requireString(params, 'spec')
      // **只收 registry / git 来源**：本地路径是宿主允许、而手机上不允许的那一档
      // （桌面能看见自己装了什么，一个已配对设备不该能指定"装电脑上某个目录里的包"）。
      // 判据见 `dsh/plugin-install.ts` 的 `installableFromPhone`。
      if (!installableFromPhone(spec)) {
        throw new ProtocolError(
          'gateway/bad-request',
          `手机上只收 registry / git 来源（包名、name@version、git 地址），不收本机路径或带空白的写法：${spec}。` +
            '要在电脑上装本地包，请在电脑上操作',
        )
      }
      return jobs.install(spec, jobIdOf(context))
    }

    handlers['plugin.remove'] = (params, context) =>
      jobs.remove(requireString(params, 'name'), jobIdOf(context))

    // 取消不带幂等键：重复取消落到同一个终态（`not-running`），与宿主的三档状态一致。
    handlers['plugin.cancelInstall'] = (params) => jobs.cancel(requireString(params, 'requestId'))

    // 轮询：**读方法**（与 `session.projections` 同一种节奏，不新开帧）。
    handlers['plugin.installStatus'] = (params) => jobs.status(requireString(params, 'requestId'))
  }

  if (deps.plugins !== undefined) {
    const plugins = deps.plugins
    handlers['plugin.list'] = async () => ({ plugins: await plugins.list() })
    // 包清单（`listBundles`）：卸载按**包名**走，所以手机上要卸载就得先看见包。
    handlers['plugin.listBundles'] = async () => ({ bundles: await plugins.listBundles() })
    // **带幂等键**（`IDEMPOTENT_METHODS`）：启停是用户指令，同一目标态重发落到同一终态。
    handlers['plugin.setEnabled'] = (params) => {
      const id = requireString(params, 'id')
      const enabled = paramOf(params, 'enabled')
      if (typeof enabled !== 'boolean') {
        throw new ProtocolError('protocol/bad-frame', 'enabled 必须是布尔值')
      }
      return plugins.setEnabled(id, enabled)
    }
    // bundle 级启停：官方可选 bundle 的全部价值。回读后的 enabled 才是终态。
    handlers['plugin.setBundleEnabled'] = (params) => {
      const name = requireString(params, 'name')
      const enabled = paramOf(params, 'enabled')
      if (typeof enabled !== 'boolean') {
        throw new ProtocolError('protocol/bad-frame', 'enabled 必须是布尔值')
      }
      return plugins.setBundleEnabled(name, enabled)
    }
  }

  if (deps.builtinConfigs !== undefined) {
    const builtinConfigs = deps.builtinConfigs
    handlers['plugin.builtinConfigs'] = () => ({ groups: builtinConfigs.list() })
    handlers['plugin.saveBuiltinConfig'] = async (params) => {
      const opsRaw = paramOf(params, 'ops')
      if (!Array.isArray(opsRaw)) {
        throw new ProtocolError('protocol/bad-frame', 'ops 必须是数组')
      }
      const ops = opsRaw.map((item) => {
        if (typeof item !== 'object' || item === null) {
          throw new ProtocolError('protocol/bad-frame', 'ops 的每一项必须是对象')
        }
        const record = item as Record<string, unknown>
        const path = record['path']
        if (!Array.isArray(path) || path.some((part) => typeof part !== 'string')) {
          throw new ProtocolError('protocol/bad-frame', 'op.path 必须是字符串数组')
        }
        const reset = record['reset']
        if (reset !== undefined && typeof reset !== 'boolean') {
          throw new ProtocolError('protocol/bad-frame', 'op.reset 必须是布尔值')
        }
        return {
          path: path as string[],
          ...(record['value'] === undefined ? {} : { value: record['value'] }),
          ...(reset === true ? { reset: true } : {}),
        }
      })
      const expectedRevision = paramOf(params, 'expectedRevision')
      if (
        typeof expectedRevision !== 'number' ||
        !Number.isSafeInteger(expectedRevision)
      ) {
        throw new ProtocolError('protocol/bad-frame', 'expectedRevision 必须是整数')
      }
      try {
        const group = await builtinConfigs.save({
          groupId: requireString(params, 'groupId'),
          sectionId: requireString(params, 'sectionId'),
          ops,
          expectedRevision,
        })
        return { group }
      } catch (error) {
        if (error instanceof SettingsConflictError) {
          throw new ProtocolError('settings/conflict', error.message)
        }
        throw error
      }
    }
  }

  // Agent Teams 的开关（契约 §5.7）。**带幂等键**（`IDEMPOTENT_METHODS`）：
  // 重发不该落两条 `team/mode`。只读那块板走投影，不在这里。
  if (deps.team !== undefined) {
    const team = deps.team
    handlers['team.setEnabled'] = async (params) => {
      const sid = requireSid(params)
      requireSession(sid)
      const enabled = paramOf(params, 'enabled')
      // 布尔就是布尔：`'off'` / `1` 在宿主那边会被 schema 拒成
      // `gateway/arguments-invalid`，而那条错误到手机上只剩一句英文 —— 在这里拦住，
      // 报的话是我们自己的（与 `plugin.setEnabled` 同一个口径）。
      if (typeof enabled !== 'boolean') {
        throw new ProtocolError('protocol/bad-frame', 'enabled 必须是布尔值')
      }
      await team.setEnabled(sid, enabled)
      return {}
    }
  }

  // 会话图片附件面（契约 §5.7）：按引用拉压缩后的缩略图 / 预览图。**只读**，不带幂等键。
  if (deps.attachments !== undefined) {
    const attachments = deps.attachments
    handlers['attachment.read'] = async (params) => ({
      image: await attachments.read(
        paramOf(params, 'attachment'),
        paramOf(params, 'profile'),
      ),
    })
  }

  // 工作区文件面（契约 §5.7）：目录清单 + 文本按行分页。**只读**，不带幂等键。
  if (deps.files !== undefined) {
    const files = deps.files
    /**
     * `path` 参数：必须是字符串；**空串或 `.` = 工作区根**。
     *
     * DSH 0.4 的 `workspaceFiles` 要求绝对 `location.path`（`types.ts:14-19`），而手机协议
     * 仍是相对工作区的路径（根是空串）。所以这里把空串归一成 `.` 交给适配层按会话根拼成
     * 绝对路径 / 带 `hostId`（见 `dsh/files.ts` 的 `locationOf`）。其余路径**原样**下传：
     * 绝对路径由宿主认；`list` 的 `..` / 越界由宿主按 `scope.roots` 围栏
     * （`packages/api/workspace-files/src/index.ts:384`），`read` 不设工作区围栏 —— 那是
     * DSH 0.4 的既定语义（`packages/api/workspace-files/README.md` 的 Addressing and paths）。
     */
    const pathOf = (params: unknown): string => {
      const value = paramOf(params, 'path')
      if (typeof value !== 'string') {
        throw new ProtocolError('protocol/bad-frame', 'path 必须是字符串（空串 = 工作区根）')
      }
      return value === '' ? '.' : value
    }

    /** 可选的正整数参数（`offset` / `limit`）；给了就必须是安全正整数。 */
    const optionalPositive = (params: unknown, key: string): number | undefined => {
      const value = paramOf(params, key)
      if (value === undefined) return undefined
      if (typeof value !== 'number' || !Number.isSafeInteger(value) || value < 1) {
        throw new ProtocolError('protocol/bad-frame', `${key} 必须是正整数`)
      }
      return value
    }

    handlers['file.list'] = async (params) => {
      const sid = requireSid(params)
      // `path` 允许空串：空 = 工作区根（这里给成 `.`，适配层按会话根拼绝对路径 ——
      // 见 `dsh/files.ts` 的 `locationOf`）。
      const path = pathOf(params)
      return { listing: await files.list(sid, path) }
    }

    handlers['file.read'] = async (params) => {
      const sid = requireSid(params)
      const path = pathOf(params)
      const offset = optionalPositive(params, 'offset')
      const limit = optionalPositive(params, 'limit')
      return {
        page: await files.read(sid, path, {
          ...(offset === undefined ? {} : { offset }),
          ...(limit === undefined ? {} : { limit }),
        }),
      }
    }
  }

  // 改动面（契约 §5.7）：**只读**，不带幂等键。坐标是 `workspace/changes` 事件的 seq
  // （`file.diff` 再加一个文件下标）。**两者都不是路径**。
  if (deps.changes !== undefined) {
    const changes = deps.changes
    /**
     * 一个非负整数参数（`seq` / `index`）。
     *
     * 形状不对是**请求不合法**（`bad-frame`），不是"没有这条记录"
     * （那是 `{summary:null}` / `{diff:null}` —— 两种结论不能混）。
     */
    const nonNegative = (params: unknown, key: string): number => {
      const value = paramOf(params, key)
      if (typeof value !== 'number' || !Number.isSafeInteger(value) || value < 0) {
        throw new ProtocolError(
          'protocol/bad-frame',
          `${key} 必须是安全非负整数（workspace/changes 的坐标，不是路径）`,
        )
      }
      return value
    }
    handlers['file.changes'] = (params) => {
      const sid = requireSid(params)
      return { summary: changes.summary(sid, nonNegative(params, 'seq')) }
    }
    handlers['file.diff'] = async (params) => {
      const sid = requireSid(params)
      const seq = nonNegative(params, 'seq')
      const index = nonNegative(params, 'index')
      return { diff: await changes.diff(sid, seq, index) }
    }
  }

  if (deps.jobs !== undefined) {
    const jobs = deps.jobs
    handlers['job.list'] = (params) => {
      const dshSessionId = requireSession(requireSid(params))
      return {
        // 适配器给的行**就是**给手机的形状（同一个投影：`protocol/job-output.ts` 的 `JobRowView`），
        // 这里不再抄一遍字段 —— 抄一遍就多一处会漂移的地方。
        jobs: jobs.listOwnedBy(dshSessionId),
      }
    }
  }

  if (deps.jobControl !== undefined) {
    const control = deps.jobControl
    handlers['job.kill'] = (params) => {
      const dshSessionId = requireSession(requireSid(params))
      const jobId = requireString(params, 'jobId')
      // 归属围栏与取消原因都在宿主门面里（见 `dsh/jobs.ts`）；这里只把它的结论转达给手机。
      return { outcome: control.kill(dshSessionId, jobId) }
    }
  }

  if (deps.sessionSubscriptions !== undefined) {
    const subscriptions = deps.sessionSubscriptions
    handlers['session.subscribe'] = async (params) => {
      const sid = requireSid(params)
      const dshSessionId = requireSession(sid)
      const since = paramOf(params, 'since')
      if (since !== undefined && (typeof since !== 'number' || !Number.isSafeInteger(since) || since < 0)) {
        throw new ProtocolError('protocol/bad-frame', 'since 必须是非负整数')
      }
      // 回的是**基线水位**与"还有没有更早的历史"：手机据此重订与决定要不要 `session.page`。
      return subscriptions.subscribe({
        sid,
        dshSessionId,
        ...(since === undefined ? {} : { since }),
      })
    }

    handlers['session.unsubscribe'] = (params) => {
      const sid = requireSid(params)
      requireSession(sid)
      return { stopped: subscriptions.unsubscribe(sid) }
    }

    /**
     * `sync.hello`：恢复握手 + **前后台态声明**（契约 §5.4、§6.2）。
     *
     * 它与 `session.subscribe` 的分工（§5.4 的评估原文）：`subscribe(sid, since)` 是
     * **单会话**增量入口，而 `sync.hello` 做两件它做不到的事 —— ① 一次声明整份订阅集
     * （手机回到前台时要恢复的是"所有会话"，不是一个）；② 上报前后台态。
     *
     * 所以它**不另起一套恢复语义**：每个声明的会话都走同一个
     * `sessionSubscriptions.subscribe`（增量优先、缓冲补发、开启帧水位全在同一处），
     * 本方法只做"批量入口 + 应用态声明"。翻译层就是漂移层，批量入口也不例外。
     *
     * 失败语义与 `session.subscribe` **逐字一致**（一个别名未知就整票失败并回
     * `session/not-found`）：它的客户端动作正是「从列表移除」，对一条过期声明是对的；
     * 而"部分成功"会让同一个操作有两种失败形状，那是漂移的口子。
     */
    handlers['sync.hello'] = async (params) => {
      const app = paramOf(params, 'app')
      if (app !== 'foreground' && app !== 'background') {
        throw new ProtocolError('protocol/bad-frame', 'sync.hello 的 app 必须是 foreground 或 background')
      }
      const raw = paramOf(params, 'sessions')
      if (!Array.isArray(raw)) {
        throw new ProtocolError('protocol/bad-frame', 'sync.hello 的 sessions 必须是数组')
      }
      const declared: { sid: string; since?: number }[] = []
      for (const entry of raw) {
        if (typeof entry !== 'object' || entry === null) {
          throw new ProtocolError('protocol/bad-frame', 'sessions 的每一项必须是对象')
        }
        const record = entry as Record<string, unknown>
        const sid = record['sid']
        if (typeof sid !== 'string' || sid === '') {
          throw new ProtocolError('protocol/bad-frame', 'sessions 的每一项都要带 sid')
        }
        const since = record['since']
        if (since !== undefined && (typeof since !== 'number' || !Number.isSafeInteger(since) || since < 0)) {
          throw new ProtocolError('protocol/bad-frame', 'since 必须是非负整数')
        }
        declared.push({ sid, ...(since === undefined ? {} : { since }) })
      }

      // **前后台态在订阅之前上报**：`foreground` 档的 claim 判据是"前台且已订阅该 sid"，
      // 顺序反了会出现一段"已订阅但仍判不在前台"的窗口（审批被让回桌面）。
      const connection = deps.connection
      const devId = connection?.deviceId() ?? null
      if (connection !== undefined && devId !== null) {
        connection.presence.app(devId, app)
      }

      const sessions: { sid: string; since: number; hasMore: boolean }[] = []
      for (const item of declared) {
        const dshSessionId = requireSession(item.sid)
        const reply = await subscriptions.subscribe({
          sid: item.sid,
          dshSessionId,
          ...(item.since === undefined ? {} : { since: item.since }),
        })
        sessions.push({ sid: item.sid, since: reply.since, hasMore: reply.hasMore })
      }
      return { app, sessions }
    }
  }

  if (deps.interaction !== undefined) {
    const face = deps.interaction
    /**
     * `interaction.respond`：提问 / 计划审查的答案批次，**也收束在途的审批 claim**。
     *
     * 为什么一个方法对两个目的地：契约 §5.7 只定义了这一个应答入口，而
     * §6.3.1 的两条路径在 DSH 侧本来就是同一个形状（答案批次）。分叉点不在方法名上，
     * 而在"这一项是不是一次在途的审批 claim"—— 那个判据只有挂载级的端口知道，
     * 所以它作为 {@link InteractionFaceDeps.settleApproval} 注进内核，
     * 在形状校验之后、路由到 DSH 之前问一次。
     *
     * `lastInteractedAt` 记在**这里**而不是内核里：它需要"哪台设备说的"，
     * 而那是每连接的知识。时间戳由**连接器**盖（不信任手机时钟 ——
     * 这个值只喂仲裁排序的一个并列判据，客户端时钟漂移会让排序随设备漂）。
     */
    handlers['interaction.respond'] = (params) => {
      // 只读 peek，不做校验：形状判据全在内核里（那里才是唯一一处），
      // 这里只为"哪台设备在哪个会话上答了话"取一个键。取不到就不记，不报错。
      const peeked = typeof params === 'object' && params !== null
        ? (params as Record<string, unknown>)['sid']
        : undefined
      const connection = deps.connection
      const devId = connection?.deviceId() ?? null
      if (connection !== undefined && devId !== null && typeof peeked === 'string' && peeked !== '') {
        connection.presence.interacted(devId, peeked, Date.now())
      }
      return face.respond(params)
    }
  }

  if (deps.sessionPager !== undefined) {
    const pager = deps.sessionPager
    handlers['session.page'] = async (params) => {
      const sid = requireSid(params)
      const dshSessionId = requireSession(sid)
      const beforeSeq = optionalCount(params, 'beforeSeq')
      const maxMessages = optionalCount(params, 'maxMessages')
      return pager.page({
        sid,
        dshSessionId,
        ...(beforeSeq === undefined ? {} : { beforeSeq }),
        ...(maxMessages === undefined ? {} : { maxMessages }),
      })
    }

    handlers['session.refetch'] = (params) => {
      const sid = requireSid(params)
      const dshSessionId = requireSession(sid)
      const seq = optionalCount(params, 'seq')
      if (seq === undefined) {
        throw new ProtocolError('protocol/bad-frame', 'seq 必填')
      }
      return pager.refetch({ sid, dshSessionId, seq })
    }
  }

  if (deps.jobSubscriptions !== undefined) {
    const subscriptions = deps.jobSubscriptions
    handlers['job.follow'] = async (params) => {
      const sid = requireSid(params)
      const dshSessionId = requireSession(sid)
      const jobId = requireString(params, 'jobId')
      const from = paramOf(params, 'from')
      if (from !== undefined && (typeof from !== 'number' || !Number.isSafeInteger(from) || from < 0)) {
        // 偏移是**绝对字节下标**：负数或小数说明对端理解错了协议，早点吵比拿它去读盘好。
        throw new ProtocolError('protocol/bad-frame', 'from 必须是非负整数')
      }
      return subscriptions.follow({
        sid,
        dshSessionId,
        jobId,
        ...(from === undefined ? {} : { from }),
      })
    }

    handlers['job.unfollow'] = (params) => {
      const sid = requireSid(params)
      requireSession(sid)
      const jobId = requireString(params, 'jobId')
      return { stopped: subscriptions.unfollow(sid, jobId) }
    }
  }

  // `repo.info` 最后挂：它报的 `methods` 就是这张表的键，所以它必须看得见全部兄弟。
  handlers['repo.info'] = () => ({
    /** 线上协议版本（`v` 字段的取值）。它才是兼容性判据。 */
    protocol: WIRE_VERSION,
    caps: deps.caps(),
    aliasVersion: deps.aliasVersion(),
    // **宿主运行时的 DSH 版本**（见 `dsh/host-version.ts`）：取不到就**不报这个字段**
    // —— 手机那边显示"未读到"，而不是一个看起来合理的假版本号。
    ...(deps.dshVersion === undefined || deps.dshVersion() === undefined
      ? {}
      : { dshVersion: deps.dshVersion() }),
    // **电脑名（纯展示值）**：取不到或为空就不报 —— 手机那边不显示名字，
    // 而不是显示一个空串。见 `HandlerDeps.hostName`。
    ...(deps.hostName === undefined || deps.hostName() === ''
      ? {}
      : { hostName: deps.hostName() }),
    methods: Object.keys(handlers).sort(),
    // **命令表原样过线**（候选菜单用）：手机那张菜单就是宿主的 `commands.list(agent)`，
    // 装个插件多一条命令，手机菜单立刻多一行 —— 手机侧不抄名单。
    // **只在 `command.execute` 真的挂上时才报**：报一个调不通的名字，就是
    // 契约 §5.7 表后那句"多一个必然失败的按钮"。
    //
    // 形状是 `{name, description?}[]`（老连接器只有 `string[]`，手机两种都收）：
    // 说明**从宿主的命令定义读**（`commands.list(agent)` 的 `description`，
    // `interaction/commands/src/types.ts:56-66`），不手抄 —— DSH 改词我们跟着变。
    // 一个活 agent 都没有时是空表（没有 agent 就没有"这个 agent 的有效命令视图"）；
    // 手机侧因此把 `repo.info` 的触发点也挂在 `openSession` 上。
    ...(handlers['command.execute'] === undefined || deps.commandLine === undefined
      ? {}
      : { commands: deps.commandLine.catalog() }),
  })

  return handlers
}
