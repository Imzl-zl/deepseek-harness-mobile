/**
 * 官方内置插件配置的显式 registry（DSH 0.3.0-rc.5）。
 *
 * ## 为什么是一张手写表，而不是 Schemastery 通用表单
 *
 * DSH 的「Plugins → Official」五张页是官方包各自手写的 React 页，不是可序列化页面
 * （ADR-0009）。手机只把**真正有移动价值、且字段语义明确**的三组先做出来：
 * Agent Loop、Shell、Subagent。每个字段的路径、标签、约束都写在这张表里 —— 不从
 * `settings.describe().schema` 反推（schema 不含「这是官方哪一页、哪些字段上手机」）。
 * 取舍见 `docs/adr/0415-plugin-center-vertical-slice.md`。
 *
 * ## 为什么能挂着不飘
 *
 * 可用性取「namespace 是否出现在 describe 里」：`settings.describe` 只返回 active
 * entry（`packages/settings/settings/src/index.ts:304-343`）。Shell 的 namespace 随平台变
 * （Windows `pwsh-sandbox`，其他 `bash-sandbox`），所以 candidate 列表按顺序取第一个被服务的。
 * `value` / `base` / `user` 全来自同一次 `describe({redactSecrets:true})`：
 * `value` 是有效值、`base` 是部署默认、`user` 有键 = 用户覆盖
 * （`packages/settings/settings/src/types.ts:21-48`）。
 *
 * 写入只走 `settings.mutate`：`set` 改值、`unset` 回继承值（`packages/settings/settings/src/index.ts:370-377`）。
 * 所有 op 的 path 必须命中 registry 的字段 → 这条新读 / 写面**不会变成任意设置写入口**。
 */
import { ProtocolError } from '../protocol/errors.js'
import { SettingsConflictError } from './settings-face.js'
import type { SettingsConfigPort, SettingsConfigView } from './settings.js'

export type BuiltinFieldKind = 'number' | 'boolean' | 'modelRoute' | 'modelRouteList'

/** 一个字段的线上视图（`value` / `defaultValue` 缺席时用 `null`）。 */
export interface BuiltinFieldView {
  key: string
  path: readonly string[]
  kind: BuiltinFieldKind
  label: string
  help: string
  unit?: string
  min?: number
  max?: number
  step?: number
  value: unknown
  defaultValue: unknown
  overridden: boolean
}

export interface BuiltinSectionView {
  id: string
  title: string
  description?: string
  ns: string
  revision: number
  fields: readonly BuiltinFieldView[]
}

export interface BuiltinGroupView {
  id: string
  title: string
  summary: string
  sections: readonly BuiltinSectionView[]
}

export interface BuiltinConfigOp {
  path: readonly string[]
  value?: unknown
  reset?: boolean
}

export interface BuiltinConfigSaveInput {
  groupId: string
  sectionId: string
  ops: readonly BuiltinConfigOp[]
  expectedRevision: number
}

export interface BuiltinConfigsFace {
  list(): readonly BuiltinGroupView[]
  save(input: BuiltinConfigSaveInput): Promise<BuiltinGroupView>
}

interface FieldSpec {
  key: string
  path: readonly string[]
  kind: BuiltinFieldKind
  label: string
  help: string
  unit?: string
  min?: number
  max?: number
  step?: number
}

interface SectionSpec {
  id: string
  title: string
  description?: string
  /** 按顺序取第一个出现在 describe 里的 namespace。 */
  namespaces: readonly string[]
  fields: readonly FieldSpec[]
}

interface GroupSpec {
  id: string
  title: string
  summary: string
  sections: readonly SectionSpec[]
}

/**
 * 首片 registry。文案取自 rc5 的 `ui-settings-*` 中文词典
 * （`packages/client/ui-settings-agent-loop/src/client/locales.ts:28-41`、
 * `ui-settings-shell`、`ui-settings-subagent` 的同一节）。
 */
const REGISTRY: readonly GroupSpec[] = [
  {
    id: 'agent-loop',
    title: 'Agent 循环',
    summary: '控制 Agent 派发工具调用的方式。',
    sections: [
      {
        id: 'values',
        title: '并行工具调用',
        namespaces: ['agent-loop'],
        fields: [
          {
            key: 'maxParallelToolCalls',
            path: ['maxParallelToolCalls'],
            kind: 'number',
            label: '并行工具调用数',
            help: '同一步内最多同时运行多少个可并行的调用。',
            min: 1,
            step: 1,
          },
        ],
      },
    ],
  },
  {
    id: 'shell',
    title: '终端',
    summary: '限制每条命令最多能跑多久、最多输出多少内容。',
    sections: [
      {
        id: 'values',
        title: '命令执行',
        namespaces: ['pwsh-sandbox', 'bash-sandbox'],
        fields: [
          {
            key: 'timeoutMs',
            path: ['timeoutMs'],
            kind: 'number',
            label: '命令超时（毫秒）',
            help: '单条命令允许运行多久，超时即终止。',
            unit: '毫秒',
            min: 1,
            step: 1,
          },
          {
            key: 'maxOutputBytes',
            path: ['maxOutputBytes'],
            kind: 'number',
            label: '单流输出上限（字节）',
            help: '超出部分会转存到临时文件，而不是被丢弃。',
            unit: '字节',
            min: 1,
            step: 1,
          },
        ],
      },
    ],
  },
  {
    id: 'subagent',
    title: '子智能体',
    summary: '设置子智能体的递归层级、数量和模型。',
    sections: [
      {
        id: 'limits',
        title: '运行限制',
        namespaces: ['subagent'],
        fields: [
          {
            key: 'maxDepth',
            path: ['maxDepth'],
            kind: 'number',
            label: '最大递归深度',
            help: '限制 Agent 创建子智能体的递归层级。0 = 禁用子智能体。',
            min: 0,
            step: 1,
          },
          {
            key: 'maxActiveSubagents',
            path: ['maxActiveSubagents'],
            kind: 'number',
            label: '子智能体并行数量上限',
            help: '同一主 Agent 下，所有递归层级同时存活的子智能体总数，主 Agent 不计入。达到上限时，新的启动请求会被拒绝。',
            min: 1,
            step: 1,
          },
        ],
      },
      {
        id: 'models',
        title: '模型选择',
        description: '开启后，Agent 可以从下方授权模型中，为每个子智能体选择提供方、模型和推理强度。修改会立即对所有会话生效。',
        namespaces: ['subagent-model-selection-settings'],
        fields: [
          {
            key: 'enabled',
            path: ['enabled'],
            kind: 'boolean',
            label: '允许 Agent 为子智能体选择模型',
            help: '关闭后，子智能体使用配置的默认模型或继承父 Agent 的模型。',
          },
          {
            key: 'defaultModel',
            path: ['defaultModel'],
            kind: 'modelRoute',
            label: '子智能体默认模型',
            help: '父智能体未指定模型时使用此项。',
          },
          {
            key: 'allowedModels',
            path: ['allowedModels'],
            kind: 'modelRouteList',
            label: 'Agent 可选择的模型',
            help: '开启后，Agent 可以从这些授权模型中为每个子智能体选择提供方与模型。',
          },
        ],
      },
    ],
  },
]

function atPath(root: unknown, path: readonly string[]): { present: boolean; value: unknown } {
  let node: unknown = root
  for (const key of path) {
    if (typeof node !== 'object' || node === null || Array.isArray(node)) {
      return { present: false, value: undefined }
    }
    const record = node as Record<string, unknown>
    if (!Object.hasOwn(record, key)) return { present: false, value: undefined }
    node = record[key]
  }
  return { present: true, value: node }
}

function samePath(a: readonly string[], b: readonly string[]): boolean {
  return a.length === b.length && a.every((part, index) => part === b[index])
}

function fieldView(spec: FieldSpec, descriptor: SettingsConfigView): BuiltinFieldView {
  const value = atPath(descriptor.value, spec.path)
  const base = atPath(descriptor.base, spec.path)
  return {
    key: spec.key,
    path: spec.path,
    kind: spec.kind,
    label: spec.label,
    help: spec.help,
    ...(spec.unit === undefined ? {} : { unit: spec.unit }),
    ...(spec.min === undefined ? {} : { min: spec.min }),
    ...(spec.max === undefined ? {} : { max: spec.max }),
    ...(spec.step === undefined ? {} : { step: spec.step }),
    value: value.present ? value.value : null,
    defaultValue: base.present ? base.value : null,
    overridden: atPath(descriptor.user, spec.path).present,
  }
}

export function createBuiltinConfigsFace(port: SettingsConfigPort): BuiltinConfigsFace {
  const servedGroups = (): readonly BuiltinGroupView[] => {
    const descriptors = new Map(port.describe().map((row) => [row.ns, row]))
    const groups: BuiltinGroupView[] = []
    for (const group of REGISTRY) {
      const sections: BuiltinSectionView[] = []
      for (const section of group.sections) {
        const descriptor = section.namespaces
          .map((ns) => descriptors.get(ns))
          .find((row): row is SettingsConfigView => row !== undefined)
        if (descriptor === undefined) continue
        sections.push({
          id: section.id,
          title: section.title,
          ...(section.description === undefined ? {} : { description: section.description }),
          ns: descriptor.ns,
          revision: descriptor.revision,
          fields: section.fields.map((spec) => fieldView(spec, descriptor)),
        })
      }
      if (sections.length > 0) {
        groups.push({ id: group.id, title: group.title, summary: group.summary, sections })
      }
    }
    return groups
  }

  const oneGroup = (groupId: string): BuiltinGroupView => {
    const group = servedGroups().find((item) => item.id === groupId)
    if (group === undefined) {
      throw new ProtocolError('gateway/bad-request', `这个官方内置配置当前不由电脑侧提供：${groupId}`)
    }
    return group
  }

  return {
    list: () => servedGroups(),

    async save(input) {
      const spec = REGISTRY.find((item) => item.id === input.groupId)
      if (spec === undefined) {
        throw new ProtocolError('gateway/bad-request', `未知的内置配置组：${input.groupId}`)
      }
      const section = spec.sections.find((item) => item.id === input.sectionId)
      if (section === undefined) {
        throw new ProtocolError('gateway/bad-request', `未知的内置配置段：${input.groupId}.${input.sectionId}`)
      }
      const descriptor = port.describe().find((row) => section.namespaces.includes(row.ns))
      if (descriptor === undefined) {
        throw new ProtocolError('gateway/bad-request', `这个官方内置配置当前不由电脑侧提供：${input.groupId}`)
      }
      if (input.ops.length === 0) {
        throw new ProtocolError('gateway/bad-request', 'ops 不能为空')
      }
      const ops = input.ops.map((op) => {
        const field = section.fields.find((item) => samePath(item.path, op.path))
        if (field === undefined) {
          throw new ProtocolError('gateway/bad-request', `不是这个配置段的字段：${op.path.join('.')}`)
        }
        if (op.reset === true) {
          if (op.value !== undefined) {
            throw new ProtocolError('gateway/bad-request', 'reset 与 value 只能给一个')
          }
          return { op: 'unset' as const, path: [...op.path] }
        }
        if (op.value === undefined) {
          throw new ProtocolError('gateway/bad-request', '字段写入必须带 value 或 reset')
        }
        return { op: 'set' as const, path: [...op.path], value: op.value }
      })
      try {
        await port.mutate(descriptor.ns, ops, input.expectedRevision)
      } catch (error) {
        if (typeof error === 'object' && error !== null && (error as { code?: unknown }).code === 'SETTINGS_CONFLICT') {
          throw new SettingsConflictError()
        }
        throw error
      }
      return oneGroup(input.groupId)
    },
  }
}
