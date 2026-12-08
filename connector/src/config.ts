/**
 * 插件配置(Schemastery)。
 *
 * 字段表见 docs/subsystems/connector-and-relay.md §1.1。
 * `.volatile()` 的字段会进手机端的通用表单;`.role('credential-ref')` 表示这里只放凭据引用,本体走 ctx.credentials。
 *
 * 写法照 DSH 的 volatile 配置样例
 * packages/web/web-search-deepseek/src/index.ts:49-76:interface 字段用 `Volatile<T>`,
 * 无 default 的字段带 `| undefined`;有 `.volatile()` 时不写 `Schema<Interface>` 标注。
 *
 * 工程形态与版本策略见 .agents/notes/implemented/2026-10-01-connector-workspace-shape.md
 */
import type { Volatile } from '@deepseek-ai/cordis'
import z from '@deepseek-ai/schemastery'

export interface ConnectorConfig {
  /**
   * **这台电脑愿意用哪几条路**（唯一的连接模式真值）。
   *
   * 加它之前，"要不要直连"与"要不要中转"各有一个开关，而且**一个在配置里
   * （`listenPort: 0`）、一个在运行时（通道启停）** —— 面板上因此存在两套
   * 语义不同却长得一样的开关，用户改了配置看不见效果（运行态被单独停着），
   * 或停掉运行态后重启又自己回来。
   *
   * 现在只有这一格：`auto` = 两条都开；`lan` = 只要局域网（不拨中转）；
   * `relay` = 只要中转（不监听直连）。通道启停不再由界面直接操作。
   *
   * 取舍见 `.agents/notes/proposed/2026-12-08-p2p-direct-and-connection-redesign.md`。
   */
  connectionMode: Volatile<ConnectionMode>
  /**
   * 跨网时要不要在后台试 P2P 打洞（**只在 `connectionMode: 'auto'` 下生效**）。
   *
   * 它的消费者是 `caps.p2p` 与 `p2p.negotiate`：关掉就是"读方真的少了这一档"，
   * 而不是一个只进设置表单的假旋钮（判据见
   * `.agents/notes/implemented/2026-10-29-drop-inert-device-limit.md`）。
   * 局域网直连与中转都不受它影响 —— 那两条是"有没有通"，它只管"要不要多走一条更直的路"。
   */
  enableP2p: Volatile<boolean>
  /** 中转地址(wss)。有默认值（内置中转），面板里可换成自部署的。 */
  relayUrl: Volatile<string>
  /** 仅允许非公网地址的明文联调，默认关闭。 */
  allowInsecureLocal: Volatile<boolean>
  /** 允许公网明文（用户自部署中转、暂无域名/证书）。默认关，由用户显式打开。 */
  allowInsecurePublic: Volatile<boolean>
  /** 连接器令牌的凭据引用;本体走 ctx.credentials,不进配置文件。 */
  relayTokenRef: Volatile<string | undefined>
  /**
   * **直连拓扑**的监听端口(契约 §14.6 的第一跳)。`0` = 不监听(只走中转)。
   *
   * **它现在只回答"开在哪个端口"**，不再兼职"要不要直连"这个开关 ——
   * 那件事由 {@link ConnectorConfig.connectionMode} 决定。`0` 只为旧配置保留读入兼容
   * （见 {@link connectionModeOf}），面板不再写它。
   */
  listenPort: Volatile<number>
  /** 监听地址。默认只在本机;直连要走 tailnet 时显式写那个地址。 */
  listenHost: Volatile<string>
  /** 推送摘要粒度。 */
  pushDigest: Volatile<'rich' | 'doorbell'>
  /** 单帧上限。 */
  frameLimitBytes: Volatile<number>
  /** 超过此体积的对象改走重取,不内联。 */
  refetchThresholdBytes: Volatile<number>
  /** 增量缓冲的帧数上界。 */
  windowFrames: Volatile<number>
  /** 增量缓冲的字节上界。 */
  windowMaxBytes: Volatile<number>
}

/**
 * 内置中转（这个项目自己的那台）。**是默认值，不是强制**：
 * 面板「连接」卡里随时能换成自部署的地址，换完立刻重建中转通道。
 *
 * 为什么给默认值（2026-11-03）：装插件只写 `dsh.profile.bundles`、不写 config 段，
 * 没有默认值就等于"装完还得去编辑 YAML"。而缺地址时管理面连挂都挂不上（它挂在
 * 最后一步），用户连"在界面里选一条"的机会都没有。
 * 取舍见 `.agents/notes/implemented/2026-11-03-builtin-relay-is-the-default.md`。
 */
export const BUILTIN_RELAY_URL = 'wss://dsh.0t0.me/ws/connector'

/**
 * 生效的中转地址：**空着就是内置中转**。
 *
 * 为什么必须有这一层（2026-11-03 真机踩到）：`relayUrl` 是 `.volatile()` 字段，
 * `Config({})` 这种直接构造会带上 schema 默认值（单测因此是绿的），而 loader 交给
 * `apply()` 的那份 config 在"profile 里没有这一格"时给的是空 —— 于是"装完即用"
 * 在真机上退化成"点启动就报地址解析失败"。兜底写在读取处，schema 默认值只当文档。
 */
export const relayUrlOrDefault = (value: string | undefined): string =>
  value === undefined || value === '' ? BUILTIN_RELAY_URL : value

/**
 * 这台电脑**愿意用哪几条路** —— 唯一的连接模式真值（`docs/subsystems/connector-and-relay.md`）。
 *
 * | 值 | 直连监听 | 中转拨号 | 什么时候用 |
 * |---|---|---|---|
 * | `auto` | 开 | 开 | 默认。同一 WiFi 直连、出门走中转 |
 * | `lan` | 开 | **不拨** | 只想在局域网里用（不想让中转知道这台机器在线） |
 * | `relay` | **不监听** | 开 | 不在可信网络里、或不想开端口 |
 */
export type ConnectionMode = 'auto' | 'lan' | 'relay'

export const DEFAULT_CONNECTION_MODE: ConnectionMode = 'auto'

/**
 * 读配置时**现算**模式。
 *
 * 为什么要有这一层兜底（与 `relayUrlOrDefault` 同一条纪律）：`Volatile` 的 schema 默认值
 * 到不了 loader 交给 `apply()` 的那份 config —— 那一格在"profile 里没写"时给的是空。
 * 直接把空当成非法值会让"装完即用"退化成"起不来"。
 *
 * **旧配置的迁移也在这里**：`connectionMode` 出现之前，"只走中转"写成
 * `listenPort: 0`。那一格现在只表示端口，所以见到 0 而没写模式时，
 * 真值就是 `relay` —— 老用户的意图（不监听）必须原样延续，不能因为
 * 多了一个新字段就突然把端口开到 8790 上。
 */
export function connectionModeOf(
  mode: unknown,
  listenPort: number | undefined,
): ConnectionMode {
  if (mode === 'auto' || mode === 'lan' || mode === 'relay') return mode
  if (listenPort === 0) return 'relay'
  return DEFAULT_CONNECTION_MODE
}

/**
 * 这个模式下**该不该监听直连面**。
 *
 * 两个判据（模式 + 端口）合在一处：`0` 是旧配置的"不监听"写法（见 {@link connectionModeOf}），
 * 而模式是现在的唯一开关。调用方不许各自拼这两个条件。
 */
export const listensDirect = (mode: ConnectionMode, listenPort: number): boolean =>
  mode !== 'relay' && listenPort !== 0

/** 这个模式下**该不该拨中转**。 */
export const dialsRelay = (mode: ConnectionMode): boolean => mode !== 'lan'

/**
 * P2P 打洞这条路在**这台电脑**上存不存在。
 *
 * 判据是**两个条件的与**（模式是 `auto` 且没被关掉），写在唯一一处：
 * `caps.p2p` 与 `p2p.negotiate` 的挂载判据读的是同一个函数 —— 各写一遍必然漂成
 * "repo.info 说有 P2P、方法却不在表里"（那正是手机侧一个点了没反应的按钮）。
 *
 * 为什么 `lan` / `relay` 下都没有：那两档是用户明确说"只要这一条"，
 * 偷偷再开一条第三条路正是要消除的那种混乱（同 `RoutePolicy` 的理由）。
 */
export const p2pAvailable = (mode: ConnectionMode, enableP2p: boolean | undefined): boolean =>
  mode === 'auto' && (enableP2p ?? true)

/**
 * 直连监听面的默认端口：**装完就开着**（2026-11-03 用户要求「局域网的也能启动」）。
 *
 * 为什么默认开：局域网直连是"中转不通时的唯一活路"（同一 WiFi 下不经过任何服务器）。
 * 代价是每台机器都会多一个监听端口 —— 但那条连接要过设备身份的握手，未配对的
 * 对端握不上手，所以它不是"开放的门"，只是"开着的窗"。
 *
 * **"开不开"不在这里判**：那是 `connectionMode`。这里只给端口号。
 */
export const DEFAULT_LISTEN_PORT = 8790
export const DEFAULT_LISTEN_HOST = '0.0.0.0'

export const listenPortOrDefault = (value: number | undefined): number =>
  value === undefined ? DEFAULT_LISTEN_PORT : value

export const listenHostOrDefault = (value: string | undefined): string =>
  value === undefined || value === '' ? DEFAULT_LISTEN_HOST : value

export const Config = z.object({
  connectionMode: z
    .union([z.const('auto'), z.const('lan'), z.const('relay')])
    .default(DEFAULT_CONNECTION_MODE)
    .volatile()
    .description(
      '这台电脑用哪几条路：auto = 局域网直连 + 中转（默认）；' +
        'lan = 只要局域网直连（不拨中转）；relay = 只要中转（不监听直连端口）。',
    ),
  relayUrl: z
    .string()
    .default(BUILTIN_RELAY_URL)
    .volatile()
    .description(
      '中转地址，要带 /ws/connector 路径。默认是内置中转；自部署填自己的域名或公网 IP：' +
        'wss://relay.example.com/ws/connector，或（无证书时）ws://1.2.3.4:8787/ws/connector。',
    ),
  enableP2p: z
    .boolean()
    .default(true)
    .volatile()
    .description(
      '跨网时在后台试 P2P 打洞直连（只在连接模式 auto 下生效）。' +
        '关掉就照旧全部经中转；局域网直连与中转的数据都不受影响。',
    ),
  allowInsecureLocal: z
    .boolean()
    .default(false)
    .volatile()
    .description('允许非公网地址的明文 ws://（局域网直连、组网）。默认关。'),
  allowInsecurePublic: z
    .boolean()
    .default(false)
    .volatile()
    .description('允许公网地址的明文 ws://（自部署中转、暂无域名/证书）。默认关。'),
  relayTokenRef: z
    .string()
    .role('credential-ref')
    .volatile()
    .description('连接器令牌的凭据引用（令牌本体在 DSH 凭据里，不写进配置）。'),
  // 端口范围到 65535；`0` 只为旧配置读入兼容（`connectionModeOf` 把它解释成 `relay`），
  // **面板不再写 0** —— "要不要直连"由 `connectionMode` 一处回答。
  listenPort: z
    .number()
    .step(1)
    .min(0)
    .max(65535)
    .default(DEFAULT_LISTEN_PORT)
    .volatile()
    .description('局域网直连监听端口。默认 8790，手机在同一 WiFi 下会直连它。'),
  listenHost: z.string().default(DEFAULT_LISTEN_HOST).volatile(),
  // **这里不设 `deviceLimit`**：契约规定「设备上限：不设上限」（`docs/subsystems/remote-channel.md:811`），
  // 配对路径上没有"第 N 台拒绝"这个判据；而一个没人读的 `.volatile()` 字段只会进手机端通用表单
  // （假旋钮）。别再加回来：取舍见 `.agents/notes/implemented/2026-10-29-drop-inert-device-limit.md`。
  pushDigest: z.union([z.const('rich'), z.const('doorbell')]).default('rich').volatile(),
  frameLimitBytes: z.number().step(1).min(1).default(8_388_608).volatile(),
  refetchThresholdBytes: z.number().step(1).min(1).default(1_048_576).volatile(),
  windowFrames: z.number().step(1).min(1).default(10_000).volatile(),
  windowMaxBytes: z.number().step(1).min(1).default(16_777_216).volatile(),
})
