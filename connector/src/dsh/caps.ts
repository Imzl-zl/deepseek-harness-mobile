/**
 * 能力位：由「服务是否存在」决定（契约 §7）。手机据此置灰按钮，不用错误码试探。
 *
 * 两个必须避开的坑（都来自 cordis 的服务解析语义）：
 *
 * - **裸读 `ctx.sessionController` 会抛异常**，不是返回 undefined
 *   （`vendor/cordis/src/reflect.ts:144` 与 `:159-161`），所以能力位一律走 `ctx.get`。
 * - **`inject = [...]` 里写了不存在的服务，插件不会被激活** —— 实测在 profile 里启动时
 *   DSH 会明确报出来：
 *
 *   ```text
 *   dsh: warning: 1 entry did not activate
 *   dsh-mobile-connector: pending (waiting for service: sessionController)
 *   ```
 *
 *   所以它**不是静默降级**（早先版本的注释说它"无异常、无日志"，那是错的，已按实测改正）。
 *   但仍然值得只把**必需**服务写进 `inject`：一行 warning 容易被淹没，
 *   而一个连会话都拿不到的桥接本来也没有存在意义。
 *
 * `ctx.get('拼错的键')` 同样静默返回 undefined（`reflect.ts:237-243`），所以本文件把
 * 服务键集中成常量，供 `index.ts` 的 `inject` 与能力位共用一处定义。
 */
import type { Context } from '@deepseek-ai/cordis'

/**
 * 本插件**必需**的服务键 —— 缺任何一个，桥接都没有存在意义。
 * `index.ts` 的 `inject` 直接用这一份，避免两处各写一遍后拼错。
 *
 * `credentials` 在这里而不是"可选"里：电脑侧**身份种子**就存在凭据 seam 的记录面
 * （`dsh/identity.ts`），拿不到它连握手都构造不出来。它由 `@deepseek-ai/dsh-base` 提供
 * （`packages/bundle/base/cordis.patch.yml:117-118` 注册 `@deepseek-ai/dsh-credentials-local`），
 * 而 base 已经是任何可跑 profile 的前提（`storageDomain` 同理）。
 */
export const REQUIRED_SERVICES = ['sessionController', 'storageDomain', 'credentials'] as const

/**
 * **可选**能力。缺了只是对应功能置灰，不该让插件不加载，所以**不写进 `inject`**。
 *
 * 这份清单还是**服务键的登记处**：`dsh/` 下任何 `ctx.get('<键>')` 都必须在这里出现过，
 * 否则 `tests/layering.test.ts` 的 `service-key-registered` 会红 —— 那条规则盯的是
 * "拼错一个键就是一个永远 false 的能力位，且没有任何报错"。
 */
export const OPTIONAL_SERVICES = [
  'approval',
  'userQuestions',
  'jobs',
  'subagents',
  'settings',
  // 提问面的两个只读依赖（`dsh/questions.ts`）：`agents` 用来把会话 id 换成 live root agent，
  // `sessionProjections` 用来读 `userQuestions` 投影。两者都**不**决定能力位
  // （能力位看 `userQuestions`），缺了只是提问应答回 not-pending。
  'agents',
  'sessionProjections',
  // 模型面（`dsh/models.ts`）：DSH 0.3 起 `modelController` 发目录；
  // `agents` 与 `sessionProjections` 用来读 `modelSelection` 投影。
  // 缺了只是 `session.modelCatalog` 不出现、`session.list` 的行里没有 `model` 字段。
  'modelController',
  // 权限面（`dsh/permissions.ts`）：`permissionPresets` 发预设目录
  // （`@Remote('catalog')`），`commands` 跑 `/permission <档位>` 这条写路径，
  // `agents` 把会话 id 换成写路径要的 live root agent。三者都**不**决定能力位 ——
  // 缺了只是 `permission.catalog` / `permission.switch` 不出现，
  // 手机上那个权限控件照 DSH 的规则隐藏（`permission-presets/src/types.ts:72-73`）。
  'permissionPresets',
  'commands',
  // 投影面（`dsh/projections.ts`）：`sessionController` 的 `@Remote('projections')`
  // 经 `sessionProjections` 服务折叠。缺了只是 `session.projections` 不出现 ——
  // 手机上那些只读面（统计 / 轨迹 / 子智能体 / 交付物 / 权限档）显示空态，
  // 而不是一个必然失败的按钮。
  'sessionProjections',
  // Agent 预设目录（`dsh/agent-presets.ts`）：`agentPresets.remoteExportList()`
  // （`@Remote('list')`）。缺了只是 `agentPresets.list` 不出现 ——
  // 手机 hero 上那枚模式 chip 退回"拿不到目录"，而不是摆一份手抄的四个内置预设。
  // 写路径不需要它：新建会话时带 `agentPreset` 走的是 `session.create`。
  'agentPresets',
  // `@` 候选的两个只读面（`dsh/references.ts`，契约 §5.7）：  // `fileReferences` 是文件 / 目录候选的宿主服务
  // （`packages/context/file-reference/src/index.ts:29-41`），
  // `sessionReferenceResolver` 是会话候选
  // （`packages/context/session-reference/src/index.ts:102-116,283-297`）。
  // 两者都在 `bundle/web-app` 里（`cordis.patch.yml:103-107` 的 `session-reference` 与
  // `file-reference-local`），base 没有 —— 所以这对键**决定 `caps.references`**，
  // 缺任一个手机就不显示 `@` 面板（契约 §7 的能力位模型）。
  'fileReferences',
  'sessionReferenceResolver',
  // 技能目录（`dsh/skills.ts`，契约 §5.7 的 `skill.catalog`）：
  // `session-controller/src/skill-catalog.ts:25,35-36` 的 `sessionSkillCatalog`
  // （`@Remote`，namespace `skills`）。缺了只是 `skill.catalog` 不出现 ——
  // 手机 `/` 菜单里少"技能"一段，而不是一个必然失败的候选。
  'sessionSkillCatalog',
  // 插件面（`dsh/plugins.ts`，契约 §5.7 的 `plugin.list` / `plugin.setEnabled`）：
  // `pluginManager` 是 `packages/boot/plugin-manager/src/index.ts:381` 注册的服务
  // （14 个 `@Remote` 都在那里；`host/plugin-inventory` 那个 `list()` **没有 `@Remote`**，
  // 不是方法面）。缺了只是插件页显示"这台电脑没有插件服务"，
  // 不挂这两个方法（`caps.plugins` 为 false）。
  'pluginManager',
  // 工作区文件面（`dsh/files.ts`，契约 §5.7 的 `file.list` / `file.read`）：
  // `workspaceFiles` 是 `packages/api/workspace-files/src/index.ts:211` 注册的服务
  // （`list` / `read` 的 `@Remote` 在 `:384`、`:253`）；`typert` 是它的
  // `workspaceFileScope` lookup（`:223-230` 注册，注册表形状见
  // `packages/typert/protocol/src/types.ts:782-825`）—— 两个都在才挂，见 `filesAvailable`。
  'workspaceFiles',
  'typert',
  // 图片附件面（`dsh/attachments.ts`，契约 §5.7 的 `attachment.read`）：`attachments` 是
  // `LocalAttachmentStore` 注册的服务（`packages/attachment/attachment-local/src/index.ts:160,190`，
  // 服务键在 `attachment/src/index.ts:79`）。缺了就不挂 `attachment.read`、`caps.attachments` 为 false。
  'attachments',
  // 改动面（`dsh/changes.ts`，契约 §5.7 的 `file.changes`）：`workspaceChanges` 是
  // `packages/deliverables/workspace-changes/src/index.ts:120` 注册的服务
  // （类型 `src/types.ts:79-97`）。它只在 `bundle/web-app` 里挂
  // （`cordis.patch.yml:358-359`），base 没有 —— 所以这个键**决定 `caps.changes`**：
  // 缺了手机就不画改动卡，而不是画一张永远读不到的卡。
  'workspaceChanges',
  // 交互转发的两个宿主缝（`dsh/interaction-client.ts`，契约 §6.2）：`typertGateway` 的
  // `$events` 转发流（`packages/api/gateway/src/stream-protocol.ts:11`）+ `connection` 的
  // in-process owner peer（`packages/client/connection/src/rpc-host.ts:59-60,81`）。
  // **缺任一个就不做手机交互**（不转发、不 claim）—— 它们是"手机能不能答审批/提问"的
  // 前提，但**不进 `inject`**：缺了只是那个面不工作，插件本身照常跑（会话、配对、
  // 订阅都不依赖它们）。
  'typertGateway',
  'connection',
  // Agent Teams（`packages/team/agent-team/src/index.ts:64` 的 `super(ctx, 'agentTeams')`）。
  // 这一轮它只被**只读**消费：任务板是投影 `agentTeam`（`projection.ts:210-211`），
  // 由 DSH 自己注册、我们原样透传，所以这个键**不决定挂哪个方法**，
  // 只决定 `caps.team` —— 老宿主 / 没带 tool bundle 的部署 ⇒ false ⇒
  // 手机上那枚任务板 tab 整枚不出现（不是显示一块永远空着的板）。
  'agentTeams',
  // 会话行 forge 徽标（`dsh/forge.ts`，见 `docs/adr/0416-session-row-forge-badges.md`）：
  // `packages/experimental/client-ui-forge/src/index.ts:176` 的 `super(ctx, 'forgePanel')`，
  // 由可选包 `@deepseek-ai/dsh-experimental-forge-bundle` 提供。缺席时不画徽标，不设独立能力位。
  'forgePanel',
] as const

/** 通道对外公布的能力位。 */
export interface Caps {
  /** 会话流与历史。必需服务缺失时插件不会加载，所以这里通常为 true。 */
  sessions: boolean
  /** 增量缓冲与幂等表落盘；缺它保证不了 I7 / I8。 */
  storage: boolean
  /**
   * 审批接管（`approval` 服务在不在）。
   *
   * **它不决定任何方法挂不挂**：审批是**事件**（gateway 的 waterfall），根本没有方法面。
   * 留着是因为它是这种部署上**唯一**能看见"审批这只存在没存在"的地方（`/api/dsh-mobile/status`
   * 与 `repo.info` 都照报），而 `interaction.respond` 现在按 **`approval` 或 `userQuestions`
   * 至少一个在** 挂（`index.ts` 的判据）—— 用户报"审批卡答不掉"时，这个位与 `questions`
   * 一起就能指出缺的是哪半边。删掉它只会让那种现场少一个可读的事实。
   * 取舍见 `.agents/notes/implemented/2026-11-12-doc-drift-three.md`。
   */
  approval: boolean
  /** 提问（含计划审查）。 */
  questions: boolean
  /** 后台任务列表与停止。 */
  jobs: boolean
  /** 子代理树。 */
  subagents: boolean
  /**
   * `@` 候选（文件 / 目录 + 跨会话引用）。
   *
   * **两个面都在才算**：手机那边是一张面板（拼音节流查一次），
   * 只有一个面时面板要么只列文件、要么只列会话 —— 那是两条不同的能力，
   * 不该让用户猜"为什么少一半"。所以本字段是**与**，判据见 {@link referencesAvailable}。
   */
  references: boolean
  /**
   * 插件清单与启停（`pluginManager` 服务在不在）。
   *
   * 本仓只透传清单与行级启停；**安装 / 卸载 / 升级不在能力位里** ——
   * 那是同一台电脑上另一类动作，不靠一个 bool 张冠李戴。
   */
  plugins: boolean
  /**
   * 官方内置插件配置（`plugin.builtinConfigs` / `plugin.saveBuiltinConfig`）。
   *
   * 判据是 `pluginManager` **与** `settings` 都在：配置读写走 settings 面，
   * 插件身份走 pluginManager。两者缺一不挂方法、手机不画「内置插件配置」段。
   */
  pluginConfigs: boolean
  /**
   * 图片附件读取面（`attachment.read`）：宿主 `attachments` 服务在不在。
   * 手机据此决定要不要请求会话里的图片附件预览。
   */
  attachments?: boolean
  /**
   * 工作区文件面（目录清单 + 文本分页读）。
   *
   * 只覆盖"看文件"这一屏：**`readBytes` 与 `changes` 不在里面**（前者撞单帧预算、
   * 后者是另一条订阅面，见 `dsh/files.ts` 的文件头）。
   */
  files: boolean
  /**
   * 改动面（`file.changes`）：这一轮改了哪些文件、各增删多少行。
   *
   * **数据仍然是桌面的记录**（宿主 `workspaceChanges`），手机只是画成一张卡。
   * 缺了不画卡片（老连接器 / 没装 workspace-changes 的部署）。
   */
  changes: boolean
  /** 设置读写面。 */
  settings: boolean
  /** 凭据面（手机侧只有设置页的密钥写面）。**必需服务**，所以通常为 true。 */
  credentials: boolean
  /**
   * 局域网直连可拨（配了 `listenPort` 且监听面真的起来了）。
   *
   * 它**不是**"能不能连"——中转一直都在。它是"直连这条路存在吗"：
   * 手机上据此决定要不要显示"同一网络"这一项，而不是让用户点一个
   * 必然拨不通的地址。
   */
  direct: boolean
  /**
   * 智能体团队（Agent Teams）的任务板。判据 = `agentTeams` 服务在不在。
   *
   * **它只决定手机那枚 tab 出不出现**，不决定任何方法：这一轮是只读版，
   * 数据走投影 `agentTeam`（`connector/src/dsh/projections.ts` 原样透传，不挑键）。
   * 老宿主 ⇒ false ⇒ 整枚 tab 不出现 —— 而不是摆一块永远空着的板
   * （"服务不在"与"Team 没开"是两件事，后者由投影的 `enabled` 表达）。
   */
  team: boolean
  /**
   * 技能目录（`skill.catalog`）：`sessionSkillCatalog` 服务在不在。
   *
   * 判据是**服务在不在**，不是"这个会话有没有技能"（后者的答案就是空数组）。
   * 与 `files` / `changes` 同一个套路：**一处定义、两处用**（`readCaps` 与
   * `index.ts` 的挂载判据），两处各写一遍必然漂成"说有能力、方法却不在表里"。
   *
   * **可选**：这一版之后连接器总会给这个键，而老连接器不会有 —— 手机侧缺失
   * 一律按"没有技能段"处理（`app/lib/data/app_model.dart` 的 `skillsAvailable`），
   * 所以类型上留可选，测试桩不必为了编译而补一个假能力位。
   */
  skills?: boolean
  /**
   * 跨网 P2P 打洞（`p2p.negotiate`）：`connectionMode === 'auto'` 且没被 `enableP2p` 关掉。
   *
   * **判据不是"服务在不在"**，而是这台电脑的配置（`config.ts` 的 `p2pAvailable`）——
   * P2P 是我们自己的一条传输，不是宿主能力。手机据此决定要不要发起 `p2p.negotiate`：
   * 老连接器没有这个键（缺省 = 没有），于是照旧全部经中转。
   */
  p2p?: boolean
}

const present = (ctx: Context, name: string): boolean => ctx.get(name) !== undefined

/**
 * `@` 候选这一块能不能挂（`refs.files` / `refs.sessions`）。
 *
 * **一处定义、两处用**：`readCaps` 的能力位与 `index.ts` 的挂载判据读的是同一个函数 ——
 * 各写一遍必然漂成"`repo.info` 说有能力、方法却不在表里"（那正是手机侧
 * 一个点了没反应的按钮）。
 *
 * 三个键缺一不可：两个候选服务各自出一个面，而两个面的第一个参数都是**活 agent**
 * （`file-references.ts:38-43`、`session-reference/src/index.ts:282-286`），
 * 会话 id 要经 `agents` 才换得到它（与 `dsh/command-line.ts` 同一条）。
 */
export function referencesAvailable(ctx: Context): boolean {
  return present(ctx, 'fileReferences') && present(ctx, 'sessionReferenceResolver') && present(ctx, 'agents')
}

/**
 * 插件面能不能挂（`plugin.list` / `plugin.setEnabled`）。
 *
 * 与 `referencesAvailable` 同一个套路：**一处定义、两处用**（`readCaps` 的能力位与
 * `index.ts` 的挂载判据）—— 两处各写一遍必然漂成"`repo.info` 说有能力、方法却不在表里"。
 */
export function pluginsAvailable(ctx: Context): boolean {
  return present(ctx, 'pluginManager')
}

/** 官方内置配置的可用判据：同一个 `pluginManager` 加 `settings` 两服务都在。 */
export function pluginConfigsAvailable(ctx: Context): boolean {
  return pluginsAvailable(ctx) && present(ctx, 'settings')
}

/**
 * 工作区文件面能不能挂（`file.list` / `file.read`）。
 *
 * 两个键缺一不可：`workspaceFiles` 出方法，`typert` 出 scope 解析
 * （`workspaceFileScope` lookup，`api/workspace-files/src/index.ts:223-230`）。
 * `readCaps` 与 `index.ts` 的挂载判据读的是**这一个函数** —— 两处各写一遍必然漂成
 * "`repo.info` 说有能力、方法却不在表里"。
 */
export function filesAvailable(ctx: Context): boolean {
  return present(ctx, 'workspaceFiles') && present(ctx, 'typert')
}

/**
 * 图片附件面能不能挂（`attachment.read`）。一个服务键：`attachments`
 * （`LocalAttachmentStore` 的 `super(ctx, 'attachments')`，`attachment/src/index.ts:79`）。
 */
export function attachmentsAvailable(ctx: Context): boolean {
  return present(ctx, 'attachments')
}

/**
 * 改动面能不能挂（`file.changes`）。
 *
 * 一个服务键：`workspaceChanges`（`workspace-changes/src/index.ts:120`）。
 * 与 `filesAvailable` 同一个套路：**一处定义、两处用**（`readCaps` 与 `index.ts` 的挂载判据）——
 * 两处各写一遍必然漂成"`repo.info` 说有能力、方法却不在表里"。
 */
export function changesAvailable(ctx: Context): boolean {
  return present(ctx, 'workspaceChanges')
}

/**
 * Agent Teams 的写面能不能挂（`team.setEnabled`）。
 *
 * 与 `referencesAvailable` 同一个套路：**一处定义、两处用**（`readCaps` 的能力位与
 * `index.ts` 的挂载判据）—— 两处各写一遍必然漂成"`repo.info` 说有能力、方法却不在表里"。
 *
 * 判据是**服务在不在**（`packages/team/agent-team/src/index.ts:64`），不看这个会话开没开 Team：
 * 后者是投影的 `enabled`，会话级事实。挂载时还要再过一条"拿得到 in-process 通道"
 * （`createTeamFace` 返回 null 就不挂）—— 那是**我们这条通道**的能力，不是宿主的。
 */
export function teamAvailable(ctx: Context): boolean {
  return present(ctx, 'agentTeams')
}

/**
 * 技能目录能不能挂（`skill.catalog`）。
 *
 * 一个服务键：`sessionSkillCatalog`（`session-controller/src/skill-catalog.ts:36`）。
 * 与 `changesAvailable` 同一个套路：**一处定义、两处用**。
 */
export function skillsAvailable(ctx: Context): boolean {
  return present(ctx, 'sessionSkillCatalog')
}

export function readCaps(
  ctx: Context,
  options: { direct: boolean; p2p?: boolean } = { direct: false },
): Caps {
  return {
    sessions: present(ctx, 'sessionController'),
    storage: present(ctx, 'storageDomain'),
    approval: present(ctx, 'approval'),
    questions: present(ctx, 'userQuestions'),
    jobs: present(ctx, 'jobs'),
    subagents: present(ctx, 'subagents'),
    references: referencesAvailable(ctx),
    plugins: pluginsAvailable(ctx),
    pluginConfigs: pluginConfigsAvailable(ctx),
    attachments: attachmentsAvailable(ctx),
    files: filesAvailable(ctx),
    changes: changesAvailable(ctx),
    team: teamAvailable(ctx),
    skills: skillsAvailable(ctx),
    settings: present(ctx, 'settings'),
    credentials: present(ctx, 'credentials'),
    direct: options.direct,
    p2p: options.p2p ?? false,
  }
}

/**
 * 启动时自报健康：列出**必需**服务的缺失情况。
 *
 * 存在的意义是让「插件没激活」这件事在**插件自己的日志里**也留一条 ——
 * DSH 那行 `pending (waiting for service: ...)` 是有的（实测），但它混在启动日志里容易被淹没。
 *
 * @returns 缺失的必需服务键；空数组表示齐备。
 */
export function missingRequiredServices(ctx: Context): readonly string[] {
  return REQUIRED_SERVICES.filter((name) => !present(ctx, name))
}
