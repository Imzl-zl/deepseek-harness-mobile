/**
 * 会话行 forge 变更请求状态适配（见 `docs/adr/0416-session-row-forge-badges.md`）。
 *
 * 宿主 `forgePanel` 服务（`packages/experimental/client-ui-forge/src/index.ts:176` 的
 * `super(ctx, 'forgePanel')`）通过 `changeRequestStates(signal)`（`:309-313`）流式发布
 * 已列会话绑定的变更请求生命周期状态：首帧 `baseline` 给出本地持久/已知状态，后续
 * `changed` 帧给出轮询或新绑定带来的变化（`packages/experimental/client-ui-forge/src/states.ts:289-324`）。
 *
 * 本模块只做三件事：
 * 1. **懒启动**：只在 `session.list` 当页确实存在未 `dismissed` 的绑定 URL 且宿主挂了
 *    `forgePanel` 时才打开一条共享长流；无 forge 绑定时不触发宿主存储与远端轮询。
 * 2. **热启停 & 清理**：监听 `internal/service` 跟随 forge bundle 启停；调用方通过
 *    `dispose()` 中止流、摘监听并等待收口，不遗留句柄或定时器。**不用 `ctx.effect`**：
 *    本模块在 `start-transport` 的异步 `run()` 里创建，effect 在 fiber 走完加载阶段后
 *    注册会静默失效（与 `admin/mount.ts:48-61` 同一份理由），改由挂载步骤的 abort / undo 调。
 * 3. **不阻断、不猜测**：流失败时记日志、清空订阅并通知上层刷新（手机回退 `unknown`），
 *    让 `session.list` 照常返回。
 */
import type { Context } from '@deepseek-ai/cordis'

/**
 * 宿主 `ForgeChangeRequestListState` 形状
 * （`packages/experimental/client-ui-forge/src/types.ts:194-199`、
 *  `packages/experimental/client-ui-forge/src/states.ts:22-31`）。
 */
export interface ForgeChangeRequestListState {
  readonly url: string
  readonly number: number
  readonly title: string
  readonly state: 'open' | 'merged' | 'closed'
  readonly draft: boolean
  readonly checksRollup: 'none' | 'pending' | 'success' | 'failure'
  readonly reviewDecision: 'none' | 'review-required' | 'approved' | 'changes-requested'
  readonly mergeability: 'mergeable' | 'conflicting' | 'unknown'
}

/**
 * `forgePanel.changeRequestStates(signal)` 帧联合
 * （`packages/experimental/client-ui-forge/src/types.ts:206-208`）。
 */
export type ForgeChangeRequestStatesFrame =
  | { readonly type: 'baseline'; readonly states: readonly ForgeChangeRequestListState[] }
  | { readonly type: 'changed'; readonly states: readonly ForgeChangeRequestListState[] }

interface ForgePanelServiceLike {
  changeRequestStates(signal: AbortSignal): AsyncIterable<ForgeChangeRequestStatesFrame>
}

export interface ForgeStatesPort {
  /**
   * 返回给定 URL 集合里此刻已知的状态表（键为原样 URL，未知者省略）。
   */
  statesFor(
    urls: readonly string[],
  ): Promise<Readonly<Record<string, ForgeChangeRequestListState>>>

  /**
   * 中止共享长流、摘掉 `internal/service` 监听并等待流收口；幂等。
   * 由 `start-transport` 的 abort / undo 调用（理由见文件头）。
   */
  dispose(): Promise<void>
}

export interface ForgeStatesOptions {
  /** 收到后续 `changed` 帧时通知上层（用于广播 `session.list` host 状态变更）。 */
  readonly onChanged?: () => void
}

function forgePanelOf(ctx: Context): ForgePanelServiceLike | undefined {
  const service = ctx.get('forgePanel') as Partial<ForgePanelServiceLike> | undefined
  if (service === undefined || typeof service.changeRequestStates !== 'function') {
    return undefined
  }
  return service as ForgePanelServiceLike
}

/**
 * 从一批会话行的投影值里收集未 `dismissed` 的变更请求绑定 URL（保序去重）。
 *
 * `forgeChangeRequests` 投影的 wire 视图在
 * `packages/experimental/forge-session/src/projection.ts:41-45,131`，客户端过滤规则在
 * `packages/experimental/client-ui-forge/src/client/session-list.ts:54-56`。
 */
export function collectForgeChangeRequestUrls(
  rows: readonly { readonly projections?: { readonly values: Record<string, unknown> } }[],
): string[] {
  const seen = new Set<string>()
  const urls: string[] = []
  for (const row of rows) {
    const raw = row.projections?.values.forgeChangeRequests
    if (!Array.isArray(raw)) continue
    for (const item of raw) {
      if (typeof item !== 'object' || item === null) continue
      const binding = item as Record<string, unknown>
      if (binding.dismissed === true) continue
      const url = binding.url
      if (typeof url !== 'string' || url.length === 0 || seen.has(url)) continue
      seen.add(url)
      urls.push(url)
    }
  }
  return urls
}

interface ActiveStream {
  readonly service: ForgePanelServiceLike
  readonly controller: AbortController
  readonly baselineReady: Promise<void>
  readonly done: Promise<void>
}

export function createForgeStatesPort(
  ctx: Context,
  options: ForgeStatesOptions = {},
): ForgeStatesPort {
  const statesByUrl = new Map<string, ForgeChangeRequestListState>()
  let active: ActiveStream | null = null
  let disposed = false

  const stopStream = (): Promise<void> => {
    const current = active
    active = null
    if (current === null) return Promise.resolve()
    current.controller.abort()
    return current.done
  }

  const ensureStream = (service: ForgePanelServiceLike): ActiveStream => {
    if (active !== null && active.service === service) return active
    if (active !== null) void stopStream()

    const controller = new AbortController()
    let resolveBaseline!: () => void
    let baselineSettled = false
    const settleBaseline = (): void => {
      if (baselineSettled) return
      baselineSettled = true
      resolveBaseline()
    }
    const baselineReady = new Promise<void>((resolve) => {
      resolveBaseline = resolve
    })

    let resolveDone!: () => void
    const done = new Promise<void>((resolve) => {
      resolveDone = resolve
    })
    const streamRef: ActiveStream = {
      service,
      controller,
      baselineReady,
      done,
    }
    // 先登记 `active`，再启动流：即使 `changeRequestStates()` 同步抛错，`finally` 也能识别并清空句柄。
    active = streamRef

    void (async () => {
      try {
        for await (const frame of service.changeRequestStates(controller.signal)) {
          if (controller.signal.aborted || active !== streamRef) break
          if (frame.type === 'baseline') {
            statesByUrl.clear()
            for (const item of frame.states) statesByUrl.set(item.url, item)
            settleBaseline()
            continue
          }
          if (frame.type === 'changed') {
            for (const item of frame.states) statesByUrl.set(item.url, item)
            if (frame.states.length > 0) options.onChanged?.()
          }
        }
      } catch (error: unknown) {
        if (!controller.signal.aborted) {
          ctx.logger.warn('forgePanel.changeRequestStates 流异常退出（已清空订阅，下次列表可重连）', error)
        }
      } finally {
        settleBaseline()
        if (active === streamRef) {
          active = null
          const hadStates = statesByUrl.size > 0
          statesByUrl.clear()
          // 流自己异常退出（或意外结束）时把旧徽标清掉并让在服务手机重拉列表；
          // 没有旧状态时不广播，避免"流坏 → 刷新 → 再开流 → 又坏"的循环。
          resolveDone()
          if (hadStates) options.onChanged?.()
        } else {
          resolveDone()
        }
      }
    })()

    return streamRef
  }

  const offService = ctx.on('internal/service', (serviceName: string) => {
    if (serviceName !== 'forgePanel') return
    const current = forgePanelOf(ctx)
    if (current === undefined || (active !== null && active.service !== current)) {
      statesByUrl.clear()
      void stopStream()
      options.onChanged?.()
      return
    }
    if (active === null) {
      options.onChanged?.()
    }
  })

  const dispose = async (): Promise<void> => {
    if (disposed) return
    disposed = true
    offService()
    statesByUrl.clear()
    await stopStream()
  }

  return {
    async statesFor(urls) {
      if (disposed || urls.length === 0) return {}
      const service = forgePanelOf(ctx)
      if (service === undefined) return {}
      const stream = ensureStream(service)
      await stream.baselineReady
      const result: Record<string, ForgeChangeRequestListState> = {}
      for (const url of urls) {
        const state = statesByUrl.get(url)
        if (state !== undefined) result[url] = state
      }
      return result
    },
    dispose,
  }
}
