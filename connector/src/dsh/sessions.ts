/**
 * 会话适配：把 DSH 的 `SessionController` 映射成通道的会话面（契约 §5、§8）。
 *
 * **只做映射，不重建投影语义** —— 会话流、历史、发送、取消全部取自 DSH 已有服务；
 * 本层不自己折叠事件、不自己维护条目（那是 `src/protocol/` 的职责）。
 *
 * 三处必须照源码走的语义：
 *
 * 1. **修订号就是 DSH 事件自带的 `seq`，插件不分配**（契约 §5.1）。
 *    `SessionWireEvent.seq`：`packages/api/session-controller/src/types.ts:458-460`。
 * 2. **基线切点来自 `follow` 的开启帧 `cursor`**，宿主 `events()` 的 `throughSeq` 用它 ——
 *    这正是契约 §1.3「基线快照用 `events()` 分页构造，**不重开 `follow`**」的落点
 *    （`types.ts:552-561` 的 snapshot 帧；`types.ts:471-474` 的 `throughSeq` 注释
 *    "Inclusive log cut obtained from the corresponding follow opening frame"）。
 * 3. **`assistant-stream` 帧不占会话 `seq`**：它带的是 assistant 流的 `revision` 与 `index`
 *    （`types.ts:507-543`），因此映射成通道的 **`live`** 帧 —— 不推进修订号、不进重放窗口、
 *    恢复时不回带（契约 §3）。
 */
import type { SessionController } from '@deepseek-ai/dsh-api-session-controller'
import type {
  PromptContentPart,
  SessionAddress,
  SessionAssistantStreamFrame,
  SessionFollowFrame,
  SessionHistoryRecord,
  SessionPage,
  SessionPageRequest,
  SessionPromptRequest,
  SessionWireEvent,
  SessionWireHeader,
} from '@deepseek-ai/dsh-api-session-controller/types'

import { pickSessionRowProjectionValues } from '../protocol/session-row.js'

/**
 * DSH 的会话 id 与序号游标都是 branded 类型，定义在 `@deepseek-ai/dsh-session/types` ——
 * 那个包**不是**本插件声明的依赖，直接 import 会变成幽灵依赖。
 * 从已声明依赖的类型里派生，既拿到精确类型又不欠新债。
 */
type DshSessionId = SessionPromptRequest['sessionId']
type SeqCursor = SessionPageRequest['throughSeq']

/** 普通会话的地址（`types.ts:408-415`）。本层对外只说普通 `string`，brand 收在这一行。 */
export function sessionAddress(sessionId: string): SessionAddress {
  return { kind: 'session', sessionId: sessionId as DshSessionId }
}

/**
 * 一个 DSH 会话的**正确**地址：子代理会话带父会话 id，其余是普通地址。
 *
 * 判据来自清单行本身（`origin === 'subagent'` 与 `parentSessionId`），
 * 不猜、也不从"打开它的那个会话"倒推 —— 两个客户端可能从不同入口进来。
 * 清单是唯一出处，所以这里读一次 `list()`：一次会话开启多一个宿主往返，
 * 换掉的是"子会话永远打不开"。
 */
export async function resolveSessionAddress(
  source: { list(signal?: AbortSignal): Promise<readonly SessionSummaryRow[]> },
  sessionId: string,
): Promise<SessionAddress> {
  const rows = await source.list()
  const row = rows.find((item) => item.dshSessionId === sessionId)
  if (row !== undefined && row.subagent && row.parentSessionId !== undefined) {
    return subagentAddress(row.parentSessionId, sessionId)
  }
  return sessionAddress(sessionId)
}

/**
 * 子代理会话的地址；`mode` 由 catalog 决定，未知时用 `'unknown'`。
 *
 * **子代理会话只能用这个地址**：宿主对 `kind: 'session'` 的子会话直接拒绝
 * （`session-controller/src/history.ts:347-352`，错误原文
 * "subagent Sessions require their durable parent address"），
 * 于是会话流与历史翻页一条都拿不到 —— 真机表现是"进子会话一片空白"。
 * `mode: 'unknown'` 会跳过模式校验（`history.ts:375`），所以不用先去读 catalog。
 */
export function subagentAddress(
  parentSessionId: string,
  childSessionId: string,
  mode: 'one-shot' | 'continuable' | 'unknown' = 'unknown',
): SessionAddress {
  return {
    kind: 'subagent',
    parentSessionId: parentSessionId as DshSessionId,
    childSessionId: childSessionId as DshSessionId,
    mode,
  }
}

/**
 * 会话面上抛给上层的帧。三者对应三种**不同的**序号语义，绝不能混：
 * - `opening`：基线切点（`cursor`），恢复的 `asOfSeq` 就是它；
 * - `event`：持久事件，`seq` 是修订号，进窗口、参与去重；
 * - `live`：流式帧，**没有**修订号，不落盘、不回带。
 */
export type SessionFrame =
  | {
      kind: 'opening'
      /** Inclusive log cut：基线水位，也是 `events()` 的 `throughSeq`。 */
      cursor: number
      header: SessionWireHeader
      records: readonly SessionHistoryRecord[]
      hasMore: boolean
    }
  | { kind: 'event'; event: SessionWireEvent }
  | { kind: 'live'; frame: SessionAssistantStreamFrame }

export interface PageRequest {
  address: SessionAddress
  /** 必填：来自 `follow` 开启帧的 `cursor`。 */
  throughSeq: number
  beforeSeq?: number
  maxMessages?: number
}

/**
 * 会话清单里的一行（契约 §5.7 的 `session.list`）。
 *
 * **刻意不带别名**：别名（`sid`）是**通道的概念**，中继只见 `sid`、手机只见 `sid`，
 * 而本层只做 DSH 的映射 —— 分配别名的动作留给方法面（那里同时握着别名表）。
 *
 * 也**刻意没有标题**：`sessionController.list()` 不带标题（`SessionSummary` 只有
 * `sessionId` / `updatedAt` / `running` / `blank` / `origin` / `cwd` 等），
 * 标题在 `session-title` 那一边，而那个服务读的是**活的 `Session` 对象** ——
 * 对"只存在于落盘里的会话"拿不到。详见 `.agents/notes/implemented/2026-10-01-session-list-wiring.md`。
 *
 * **但行自带投影提示**：`SessionSummary.projections`（`types.ts:189`）是
 * `{kind: 'cached' | 'sequenced', asOfSeq, values}`，`values` 里**带着 `title`**
 * （`list.ts:291-312`：活行取 sequenced 快照，冷行读持久缓存，甚至
 * `cachedPredecessorTitle`）—— 这正是 Web 列表标题的来源
 * （`client/sessions/manager.ts:678` 的 `applyListBlock`）。所以标题**不用猜也不用
 * 从首条消息推导**：原样透传这个提示，手机按 `values.title` 取。
 */
export interface SessionSummaryRow {
  /**
   * DSH 的会话 id。**不要发给手机**（中继只见 `sid`）；它只在本进程内用来换别名。
   * 方法面必须逐字段构造给手机的行走，不要 spread 这一行。
   */
  dshSessionId: string
  /** 最近活动时间；清单**已按它排序**（权威自己排的，本层不再排一遍）。 */
  updatedAt: number
  /** 当前是否有轮次在跑。 */
  running: boolean
  /** 还没有任何轮次（新建会话）。 */
  blank: boolean
  /** 子代理的子会话（`origin === 'subagent'`）—— 手机可以选择折叠，本层不替它决定。 */
  subagent: boolean
  /**
   * 子代理会话的父会话 id（DSH 的 `SessionSummary.parentSessionId`）。
   *
   * **它是子会话的准入凭据**：宿主要求子会话用 `subagent` 形式的地址，
   * 而那个地址里必须有父级（`history.ts:355`）。少了它，子会话的会话流与
   * 历史翻页一律被拒 —— 见 [resolveSessionAddress]。
   */
  parentSessionId?: string
  cwd?: string
  /**
   * 这一行的**投影提示**（DSH `SessionSummary.projections` 原样透传）。
   *
   * `values` 里带着 `title` 等全部 wire 投影值 —— Web 的列表标题就从这来
   * （`list.ts:291-312`）。**原样透传，不挑键**：挑一次就是第二份会漂的清单。
   */
  projections?: { kind: string; asOfSeq: number; values: Record<string, unknown> }
}

/**
 * 不参与的取消信号。
 *
 * `SessionController.list` 的签名要求一个 `AbortSignal`，而方法面这一层没有请求级的信号
 * （手机没有"取消这次列表"的方法）。用一个永不中止的信号，比每次现造一个 `AbortController`
 * 再丢掉更直白。
 */
const NEVER_ABORTS = new AbortController().signal

/** 用户消息里的一段内容（文本或内联图片）。**类型留在 `dsh/` 内**，上层只 import 这个名字。 */
export type PromptPart = PromptContentPart

/**
 * 一个排队项变异（DSH `QueueAction` 联合，`session-controller/src/types.ts:167-174`）。
 *
 * `edit` 只收**纯文本**内容（DSH 的 `commands.ts:433-448` 自己会再校验一遍），
 * `remove` 与 `steer` 无参数。
 */
export type QueueAction =
  | { readonly kind: 'edit'; readonly content: readonly PromptPart[] }
  | { readonly kind: 'remove' }
  | { readonly kind: 'steer' }

export interface SessionsPort {
  /**
   * 会话清单（按活动排序）。
   *
   * 取自 `SessionController.list`（`packages/api/session-controller/src/index.ts:251-254`，
   * 注释原文「visible Session rows … ordered by activity」）—— **不要去列落盘目录**：
   * 那会绕过 DSH 的可见性判定，还会把子代理会话混进用户的清单。
   */
  list(signal?: AbortSignal): Promise<readonly SessionSummaryRow[]>
  /** 打开实时流。**调用方持有 signal 的生命周期**；中止即关闭订阅。 */
  follow(
    request: { address: SessionAddress; assistantStream?: true },
    signal: AbortSignal,
  ): AsyncIterable<SessionFrame>
  /**
   * 向后翻页取历史；`throughSeq` 必须是开启帧的 `cursor`。
   *
   * 端口叫 `page` 是本仓的协议词（一页历史），宿主侧落在 `SessionController.events`
   * （`packages/api/session-controller/src/index.ts:362-365`）。
   */
  page(request: PageRequest, signal: AbortSignal): Promise<SessionPage>
  /**
   * 发一句话。`requestId` 是**幂等键**：DSH 把它持久在恰好被接受的那条用户消息上
   * （`types.ts:333-335`），所以断线重发不会产生第二条消息（不变量 I8）。
   *
   * 它只等「进入 inbox」并返回 `{ accepted: true }`（`types.ts:343-346`），**不等模型跑完**。
   */
  prompt(
    sessionId: string,
    requestId: string,
    content: readonly PromptContentPart[],
    mode?: 'queue' | 'steer',
  ): Promise<{ accepted: true }>
  /** 取消当前 turn。注意它**不接受 signal**（`index.ts:457`）。 */
  cancel(sessionId: string): { accepted: true }
  /**
   * 变异一个**仍在排队**的消息（编辑 / 删除 / 插话）。
   *
   * **与 Web 用同一个 DSH 方法**：`SessionController.updateQueue`
   * （`packages/api/session-controller/src/index.ts:462-465` 的 `@Remote('updateQueue')`，
   * 实现 `commands.ts:432-479`）。Web 的排队 dock（`ui-conversation/src/client/queue/
   * QueueDock.tsx` 的三个行内按钮）走的就是它：
   * `{kind:'edit', content}` / `{kind:'remove'}` / `{kind:'steer'}`。
   *
   * 队列本身**不是**这个方法读的 —— 它在 `inbox` 投影里
   * （`{'next-turn': [...], 'next-step': [...]}`，随 `session.projections` 到手机），
   * 与"待处理集合是投影"同一条纪律。
   *
   * `steer` 有前置条件：只在**当前轮次正在跑**时成立，否则 DSH 回
   * `session/steer-unavailable`（`commands.ts:477-479`）—— 那是**信息**不是故障，
   * 手机据此刷新队列。
   */
  updateQueue(request: {
    sessionId: string
    itemId: string
    action: QueueAction
  }): Promise<{ accepted: true }>
  /**
   * 切这个会话的模型。**与 Web 用同一个 DSH 方法**，没有第二套接口 ——
   * 已核实 Web 侧调的就是它
   * （`packages/client/ui-model-selection/src/client/directory.ts:98` 的
   * `sessions.selectModel({sessionId, provider, model, reasoningEffort})`）。
   *
   * 语义（`packages/core/agent-default-model/src/index.ts:82-94` + 其 README）：
   * 1. `agents.selectForNextRequest` 让**当前会话**立即生效
   *    （README 原文 "Session-specific selection takes precedence in the consumer"）；
   * 2. 默认模型服务把选择写进 profile 的 entry，让**以后新建的 agent** 默认用它
   *    （`currentSelection()` 的用途）；没有 configEditor 时这一步是 **no-op**；
   * 3. **不改别的会话** —— 每个会话各保持自己选的。
   *
   * 所以"新会话默认跟随"不是副作用，是 Web 一直有的行为。
   *
   * Note: 注释里不写 `ctx.<服务键>` 字样 —— `tests/layering.test.ts` 的
   * `service-key-registered` 规则按文本扫，会把注释里的键当成未登记的服务键。
   */
  selectModel(request: {
    sessionId: string
    provider: string
    model: string
    reasoningEffort?: string
  }): Promise<{ selected: { provider: string; model: string; reasoningEffort?: string } }>
  /**
   * 新建会话（或显式采用一个给定 id）。
   *
   * **与 Web 用同一个 DSH 方法**：`SessionController.create`
   * （`packages/api/session-controller/src/index.ts:280`，请求形状
   * `{workspaceId?, cwd?, sessionId?, agentPreset?}`，回 `{sessionId, agentPreset?}`）。
   *
   * `workspaceId` / `cwd` **都不传**：手机侧不知道电脑有哪些工作区
   * （那要另接 `workspace-controller`），而不传时 DSH 用它自己的当前工作区 ——
   * 与 Web 上点"新建会话"的行为一致。硬传一个猜的工作区比不传更糟。
   */
  create(request?: {
    workspaceId?: string
    cwd?: string
    sessionId?: string
    agentPreset?: string
  }): Promise<{ sessionId: string; agentPreset?: string }>
  /**
   * 从一段已完成的前缀 fork 出一个新会话。
   *
   * **与 Web 用同一个 DSH 方法**：`SessionController.fork`
   * （`packages/api/session-controller/src/index.ts:432-443`），请求
   * `{sessionId, atSeq?, allowMigration?}`、应答 `{sessionId}`（`types.ts:300-312`）。
   * 省略 `atSeq` 时宿主取"最近一个已完成的轮次前缀"。
   */
  fork(request: {
    sessionId: string
    atSeq?: number
  }): Promise<{ childSessionId: string }>
  /**
   * 改标题。**fork 的标题后缀要用它**：宿主 `fork` 没有 `increaseTitle`
   * （`types.ts:300-307`），后缀是客户端服务层做的（`client/sessions/service.ts:470-485`）。
   *
   * 方法名与请求形状：`@Remote('rename')`（`index.ts:420-423`），`{sessionId, title}` → `{title, seq}`
   * （`types.ts:288-297`）。
   */
  rename(
    sessionId: string,
    title: string,
  ): Promise<{ title: string; seq: number }>
}

/**
 * `prompt` 的等待上限。只防挂死，**不是生成超时** —— DSH 侧它只负责把消息放进 inbox。
 */
const PROMPT_TIMEOUT_MS = 30_000

/**
 * 把一帧 DSH 的 follow 帧映射成通道语义的帧。
 *
 * 未知帧型返回 `undefined` 而不是抛错：`SessionFollowFrame` 是可扩展联合，
 * 遇到不认识的就该跳过，不该让整条订阅流断掉。
 */
function mapFrame(frame: SessionFollowFrame): SessionFrame | undefined {
  switch (frame.type) {
    case 'snapshot':
      return {
        kind: 'opening',
        cursor: frame.cursor,
        header: frame.header,
        records: frame.records,
        hasMore: frame.hasMore,
      }
    case 'event':
      return { kind: 'event', event: frame.event }
    case 'assistant-stream':
      return { kind: 'live', frame: frame.frame }
    default:
      return undefined
  }
}

export function createSessionsAdapter(controller: SessionController): SessionsPort {
  return {
    async list(signal) {
      const value = await controller.list({}, signal ?? NEVER_ABORTS)
      // 逐字段映射，**不 spread**：将来 DSH 在 `SessionSummary` 上加字段时，
      // 它会自动被挡在门外，而不是悄悄跟着这一行发到中继与手机上。
      return value.items.map((item) => ({
        dshSessionId: item.sessionId,
        updatedAt: item.updatedAt,
        running: item.running,
        blank: item.blank,
        subagent: item.origin === 'subagent',
        // **子会话的父级**：`follow` / `page` 的地址要靠它（见 [subagentAddress]）。
        // 只对子会话给：普通会话没有"持久父级"这件事，多发一个字段会让手机
        // 以为它也是某一层的子级。
        ...(item.origin === 'subagent' && item.parentSessionId !== undefined
          ? { parentSessionId: item.parentSessionId }
          : {}),
        ...(item.cwd === undefined ? {} : { cwd: item.cwd }),
        // **投影提示只挑手机读的那几个键**（白名单在 `protocol/session-row.ts`）。
        // 宿主给的是整块 summary —— 本机 94.5% 的包体在这里，其中时间轴两项就 1 MB，
        // 而手机读一行只用五个键；`turnOutline` / `trajectory` 归"打开会话"那条路
        // （`session.projections` 的完整快照），不该搭每次列表重取的便车。
        // 冷行（没打开过的会话）也有投影提示：DSH 为它读持久缓存，见 `list.ts:301-305`。
        ...(item.projections === undefined
          ? {}
          : {
              projections: {
                kind: item.projections.kind,
                asOfSeq: item.projections.asOfSeq,
                values: pickSessionRowProjectionValues(
                  item.projections.values as Record<string, unknown>,
                ),
              },
            }),
      }))
    },

    async *follow(request, signal) {
      // `follow(request, signal): AsyncIterable<SessionFollowFrame>`（`index.ts:480`）。
      const stream = controller.follow(
        {
          address: request.address,
          ...(request.assistantStream === true ? { assistantStream: true as const } : {}),
        },
        signal,
      )
      for await (const frame of stream) {
        const mapped = mapFrame(frame)
        if (mapped !== undefined) yield mapped
      }
    },

    page(request, signal) {
      const pageRequest: SessionPageRequest = {
        address: request.address,
        throughSeq: request.throughSeq as SeqCursor,
        ...(request.beforeSeq === undefined
          ? {}
          : { beforeSeq: request.beforeSeq as SeqCursor }),
        ...(request.maxMessages === undefined ? {} : { maxMessages: request.maxMessages }),
      }
      // 宿主入口是 `events`；`page` 自 0.3.0-rc.1 起就是它的 `@deprecated` 别名，
      // 两者共用同一个实现体 `historyController.events(...)`。
      // Note: 为什么不留别名兼容旧宿主 —— 见 .agents/notes/implemented/2026-12-18-host-history-entrypoint-events.md
      return controller.events(pageRequest, signal)
    },

    prompt(sessionId, requestId, content, mode = 'queue') {
      const promptRequest: SessionPromptRequest = {
        requestId: requestId as SessionPromptRequest['requestId'],
        sessionId: sessionId as DshSessionId,
        mode,
        content,
      }
      return controller.prompt(promptRequest, AbortSignal.timeout(PROMPT_TIMEOUT_MS))
    },

    cancel(sessionId) {
      return controller.cancel({ sessionId: sessionId as DshSessionId })
    },

    updateQueue(request) {
      // 形状在这里收窄成 DSH 要的联合：`kind` 决定其余字段，
      // 而 `itemId` 是 `MessageId`（branded）—— 与 `prompt` 的 `requestId` 同一处 cast。
      return controller.updateQueue({
        sessionId: request.sessionId as DshSessionId,
        itemId: request.itemId as never,
        action: request.action as never,
      })
    },

    async selectModel(request) {
      // 类型收窄在这一处：`sessionId` 是 branded 类型，本层对外只说 string。
      // `reasoningEffort` 缺省时**不进请求体** —— DSH 的 `selectModel` 对缺省
      // 字段走 adapter 默认，塞一个空串会被当成"显式选空"而拒。
      return controller.selectModel({
        sessionId: request.sessionId as DshSessionId,
        provider: request.provider,
        model: request.model,
        ...(request.reasoningEffort === undefined
          ? {}
          : { reasoningEffort: request.reasoningEffort as never }),
      })
    },

    create(request) {
      // 全部字段可选，且**只在给了时才进请求体**：DSH 对缺省字段有自己的
      // 默认（当前工作区 / 默认预设），塞空串会被当成"显式选空"。
      return controller.create({

        ...(request?.workspaceId === undefined
          ? {}
          : { workspaceId: request.workspaceId as never }),
        ...(request?.cwd === undefined ? {} : { cwd: request.cwd }),
        ...(request?.sessionId === undefined
          ? {}
          : { sessionId: request.sessionId as DshSessionId }),
        ...(request?.agentPreset === undefined
          ? {}
          : { agentPreset: request.agentPreset }),
      })
    },

    async fork(request) {
      // `atSeq` 缺省时**不进请求体**：宿主对缺省有自己的语义（取最近一个已完成轮次），
      // 塞一个 0 会被当成"从第 0 条切"。
      const value = await controller.fork({
        sessionId: request.sessionId as DshSessionId,
        ...(request.atSeq === undefined ? {} : { atSeq: request.atSeq }),
      })
      return { childSessionId: String(value.sessionId) }
    },

    rename(sessionId, title) {
      return controller.rename({ sessionId: sessionId as DshSessionId, title })
    },
  }
}

/**
 * fork 子会话的标题后缀 —— **逐字照 Web 客户端服务层**
 * （`packages/api/session-controller/src/client/sessions/service.ts:132-148`）：
 * 尾部半角 `(N)` / 全角 `（N）` 各加一，没有编号就加 ` (1)`。
 *
 * 宿主 `fork` 本身没有这个参数（`types.ts:300-307`），所以客户端得自己先读标题、
 * fork 之后再调 `rename`（`service.ts:463-487`）。
 */
export function increasedForkTitle(title: string): string {
  const ascii = /^(.*?)\((\d+)\)$/u.exec(title)
  if (ascii?.[1] !== undefined && ascii[2] !== undefined) {
    return `${ascii[1]}(${BigInt(ascii[2]) + 1n})`
  }
  const fullWidth = /^(.*?)（(\d+)）$/u.exec(title)
  if (fullWidth?.[1] !== undefined && fullWidth[2] !== undefined) {
    return `${fullWidth[1]}（${BigInt(fullWidth[2]) + 1n}）`
  }
  return `${title} (1)`
}

/**
 * 拿来加后缀的"源标题"。
 *
 * 与 Web 的 `displayTitleOf` 同一套（`service.ts:119-130`）：持久标题 → 工作目录名 → `undefined`。
 * **不用 DSH 会话 id 兜底**（Web 用）：id 不过线（契约 §5.1），
 * 拿它当标题会把宿主 id 显示在手机上。都取不到时**不改名**（分隔线保持原样）。
 */
export function sourceTitleOf(
  title: unknown,
  cwd: unknown,
): string | undefined {
  if (typeof title === 'string' && title !== '') return title
  if (typeof cwd === 'string' && cwd !== '') {
    const base = cwdBaseName(cwd)
    if (base !== '') return base
  }
  return undefined
}

/** 路径最后一段（`/` 与 `\` 都认）。 */
function cwdBaseName(path: string): string {
  const at = Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'))
  return at === -1 ? path : path.slice(at + 1)
}
