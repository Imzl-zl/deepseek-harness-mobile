#!/usr/bin/env node
/**
 * 声明区间内各真实宿主版本的兼容探针。
 *
 * 用法：node connector/tools/verify-host-compat.mjs
 * 前置：先在 connector/ 执行 pnpm build，确保本次要发的 lib/index.js 已产出。
 * 此脚本不改 connector/node_modules、package.json、lockfile 或 ~/.dsh；NPM 包、缓存均
 * 安装到仓库内新建的随机隔离目录，默认在结束时删除。设 KEEP_HOST_COMPAT_TMP=1 可留证据。
 *
 * 覆盖：每版实际 dsh-app-boot.evaluatePluginCompatibility(本产物 manifest)、实际 Cordis
 * Context 上的模型目录 API（0.4 ModelController.catalog）、
 * 真实 SessionStore / SessionProjectionRegistry 快照，以及 SessionController /
 * WorkspaceController / SubagentRuntime 的方法契约、JobController 与
 * workspace-files 包上 `list` / `read` 的 DSH 0.4 签名（`(scope, location, ...)`，
 * 类型声明从真实包读取 —— 0.4 正是这里签名变了，只验方法存在会漏过去）。
 * 这是包边界/服务调用 probe，不启动完整 DSH profile，也不声称覆盖真实 Gateway/RPC 端到端。
 */
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdtemp, mkdir, readFile, rm, writeFile } from 'node:fs/promises'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const connectorRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const workspaceRoot = path.dirname(connectorRoot)
const versions = [
  { dsh: '0.4.0-rc.1', cordis: '4.3.0', schemastery: '3.21.0' },
  { dsh: '0.4.0-rc.2', cordis: '4.3.0', schemastery: '3.21.0' },
]
const connectorManifest = JSON.parse(await readFile(path.join(connectorRoot, 'package.json'), 'utf8'))
const artifactPath = path.join(connectorRoot, 'lib', 'index.js')
const connectorArtifact = await import(pathToFileURL(artifactPath).href)
assert.equal(connectorArtifact.name, connectorManifest.name, 'built artifact package name must match manifest')
assert.equal(typeof connectorArtifact.apply, 'function', 'built connector artifact must expose its Cordis plugin entry')

// 「我们依赖宿主的哪些入口」的唯一出处是适配层源码：这里不手抄方法名，直接从
// `controller.<method>(` 抽出来，再在每个真实宿主包上逐个断言。只扫把 `controller`
// 标成 `SessionController` 的两个文件 —— 其余适配层包的是工作区 / 任务控制器。
const SESSION_CONTROLLER_ADAPTERS = ['src/dsh/sessions.ts', 'src/dsh/projections.ts']
const sessionControllerMethods = new Set()
for (const relative of SESSION_CONTROLLER_ADAPTERS) {
  const source = await readFile(path.join(connectorRoot, relative), 'utf8')
  for (const match of source.matchAll(/\bcontroller\.([A-Za-z][A-Za-z0-9_]*)\(/gu)) {
    sessionControllerMethods.add(match[1])
  }
}
assert.ok(sessionControllerMethods.has('events'), 'adapter must read history through SessionController.events')
const sessionControllerCalls = [...sessionControllerMethods].sort()

// 同样从适配层源码抽工作区与子代理的方法名（不手抄）。
async function methodsCalledOn(relative, receiver) {
  const source = await readFile(path.join(connectorRoot, relative), 'utf8')
  const pattern = new RegExp(`\\b${receiver}\\.([A-Za-z][A-Za-z0-9_]*)\\(`, 'gu')
  return [...new Set([...source.matchAll(pattern)].map((match) => match[1]))].sort()
}
const workspaceControllerCalls = await methodsCalledOn('src/dsh/workspaces.ts', 'controller')
const subagentRuntimeCalls = await methodsCalledOn('src/dsh/subagents.ts', 'subagents')

const scratchRoot = await mkdtemp(path.join(workspaceRoot, '.dsh-host-compat-'))
const npmCache = path.join(scratchRoot, 'npm-cache')
const KEEP = process.env.KEEP_HOST_COMPAT_TMP === '1'

function packageRoot(directory, name) {
  return path.join(directory, 'node_modules', ...name.split('/'))
}

async function importPackage(directory, name) {
  const root = packageRoot(directory, name)
  const metadata = JSON.parse(await readFile(path.join(root, 'package.json'), 'utf8'))
  const entry = metadata.exports?.['.']?.default ?? metadata.main ?? './index.js'
  return import(pathToFileURL(path.resolve(root, entry)).href)
}

function installHost(directory, host) {
  const specs = [
    `@deepseek-ai/dsh-app-boot@${host.dsh}`,
    `@deepseek-ai/dsh-api-session-controller@${host.dsh}`,
    `@deepseek-ai/dsh-api-settings-controller@${host.dsh}`,
    `@deepseek-ai/dsh-api-workspace-controller@${host.dsh}`,
    `@deepseek-ai/dsh-subagent@${host.dsh}`,
    `@deepseek-ai/dsh-api-workspace-files@${host.dsh}`,
    `@deepseek-ai/dsh-api-job-controller@${host.dsh}`,
    `@deepseek-ai/dsh-session@${host.dsh}`,
    `@deepseek-ai/dsh-session-projection@${host.dsh}`,
    `@deepseek-ai/dsh-session-store@${host.dsh}`,
    `@deepseek-ai/dsh-agent-loop-testkit@${host.dsh}`,
    `@deepseek-ai/cordis@${host.cordis}`,
    `@deepseek-ai/schemastery@${host.schemastery}`,
  ]
  const args = [
    'install', '--no-save', '--package-lock=false', '--ignore-scripts',
    '--no-audit', '--no-fund', '--no-progress', ...specs,
  ]
  // `cmd.exe /c` is explicit on Windows so spawnSync's shell:true argument
  // concatenation warning cannot mask unsafe use of caller-controlled values.
  // This command contains only fixed flags and the constant version matrix.
  const result = process.platform === 'win32'
    ? spawnSync(process.env.ComSpec ?? 'cmd.exe', ['/d', '/s', '/c', ['npm.cmd', ...args].join(' ')], {
        cwd: directory,
        stdio: 'inherit',
        env: { ...process.env, npm_config_cache: npmCache },
      })
    : spawnSync('npm', args, {
    cwd: directory,
    stdio: 'inherit',
    env: { ...process.env, npm_config_cache: npmCache },
  })
  if (result.error) throw result.error
  assert.equal(result.status, 0, `npm install failed for DSH ${host.dsh}`)
}

function probeModelServices() {
  const providerId = 'host-compat-probe'
  const modelId = 'catalog-model'
  return {
    listProviders: () => [{ id: providerId, name: 'Host compatibility probe' }],
    listModels: async (id) => {
      assert.equal(id, providerId)
      return [{ id: modelId, name: 'Catalog model' }]
    },
    resolveModelInfo: async (provider, model) => {
      assert.equal(provider, providerId)
      assert.equal(model, modelId)
      return { reasoning: { efforts: [{ id: 'high', name: 'High' }], defaultEffort: 'high' } }
    },
  }
}

async function probeSessionProjection(directory, host) {
  const cordis = await importPackage(directory, '@deepseek-ai/cordis')
  const storePackage = await importPackage(directory, '@deepseek-ai/dsh-session-store')
  const projectionPackage = await importPackage(directory, '@deepseek-ai/dsh-session-projection')
  const sessionTestkit = await importPackage(directory, '@deepseek-ai/dsh-agent-loop-testkit')
  assert.equal(typeof cordis.Context, 'function', 'host Cordis package must export Context')
  assert.ok(storePackage.default, '@deepseek-ai/dsh-session-store must export the SessionStore plugin')
  assert.ok(projectionPackage.default, 'host SessionProjectionRegistry plugin must be exported')
  assert.equal(typeof sessionTestkit.MemorySessionDataService, 'function', 'new SessionStore requires the real test data provider')
  assert.equal(typeof sessionTestkit.createLiveSession, 'function', 'testkit must create a Store-owned live Session')

  const ctx = new cordis.Context()
  await ctx.plugin(sessionTestkit.MemorySessionDataService)
  await ctx.plugin(storePackage.default)
  await ctx.plugin(projectionPackage.default)
  await new Promise((resolve) => setImmediate(resolve))
  const session = await sessionTestkit.createLiveSession(ctx, { id: 'host-compat-probe-session' })
  const snapshot = ctx.sessionProjections.snapshot(session)
  assert.ok(snapshot && typeof snapshot === 'object', `DSH ${host.dsh} must return a projection snapshot`)
  assert.ok(Object.hasOwn(snapshot, 'values'), `DSH ${host.dsh} snapshot must expose values`)
  assert.equal(typeof snapshot.values, 'object', `DSH ${host.dsh} snapshot values must be a map`)
  console.log(`  SessionStore + SessionProjectionRegistry: real Session snapshot (${Object.keys(snapshot.values).length} values)`)
}

async function verifyHost(host) {
  const directory = path.join(scratchRoot, host.dsh)
  await mkdir(directory)
  await writeFile(path.join(directory, 'package.json'), JSON.stringify({ private: true, type: 'module' }) + '\n')
  console.log(`\n[${host.dsh}] installing isolated DSH packages`)
  installHost(directory, host)

  const appBoot = await importPackage(directory, '@deepseek-ai/dsh-app-boot')
  assert.equal(appBoot.getDshRuntimeVersion(), host.dsh, 'app-boot must report its real package version')
  const incompatibility = appBoot.evaluatePluginCompatibility(connectorManifest)
  assert.equal(incompatibility, undefined,
    `DSH ${host.dsh} rejected ${connectorManifest.name}@${connectorManifest.version}: ${JSON.stringify(incompatibility)}`)
  console.log('  evaluatePluginCompatibility: accepted actual connector/package.json manifest')

  const sessionApi = await importPackage(directory, '@deepseek-ai/dsh-api-session-controller')
  const sessionPrototype = sessionApi.SessionController?.prototype
  assert.ok(sessionPrototype, 'host package must export SessionController')
  for (const method of sessionControllerCalls) {
    assert.equal(typeof sessionPrototype[method], 'function', `DSH ${host.dsh} SessionController.${method} must exist`)
  }
  console.log(`  SessionController: ${sessionControllerCalls.join(' / ')} contract present`)

  const workspaceApi = await importPackage(directory, '@deepseek-ai/dsh-api-workspace-controller')
  const workspacePrototype = workspaceApi.WorkspaceController?.prototype
  assert.ok(workspacePrototype, 'host package must export WorkspaceController')
  for (const method of workspaceControllerCalls) {
    assert.equal(typeof workspacePrototype[method], 'function', `DSH ${host.dsh} WorkspaceController.${method} must exist`)
  }
  console.log(`  WorkspaceController: ${workspaceControllerCalls.join(' / ')} contract present`)

  const subagentApi = await importPackage(directory, '@deepseek-ai/dsh-subagent')
  const subagentPrototype = subagentApi.SubagentRuntime?.prototype
  assert.ok(subagentPrototype, 'host package must export SubagentRuntime')
  for (const method of subagentRuntimeCalls) {
    assert.equal(typeof subagentPrototype[method], 'function', `DSH ${host.dsh} SubagentRuntime.${method} must exist`)
  }
  console.log(`  SubagentRuntime: ${subagentRuntimeCalls.join(' / ')} contract present`)

  const { Context } = await importPackage(directory, '@deepseek-ai/cordis')
  const ctx = new Context()
  ctx.provide('llm', probeModelServices())
  ctx.provide('agentDefaultModel', { currentSelection: () => ({ provider: 'default-provider', model: 'default-model' }) })

  assert.equal(sessionPrototype.modelCatalog, undefined, 'model catalog must live on ModelController')
  const settingsApi = await importPackage(directory, '@deepseek-ai/dsh-api-settings-controller')
  assert.equal(typeof settingsApi.ModelController?.prototype.catalog, 'function', 'model catalog lives on ModelController')
  const controller = new settingsApi.ModelController(ctx)
  const catalog = await controller.catalog()
  console.log('  model catalog: called real ModelController.catalog()')
  const serializedCatalog = JSON.stringify(catalog)
  assert.ok(serializedCatalog.includes('host-compat-probe'), 'catalog must retain provider from real API call')
  assert.ok(serializedCatalog.includes('catalog-model'), 'catalog must retain model from real API call')
  console.log('  catalog result: provider/model survived host API projection')

  for (const method of ['follow', 'updateEnvironment', 'checkResources']) {
    assert.equal(typeof workspacePrototype[method], 'function',
      `DSH ${host.dsh} WorkspaceController.${method} must exist`)
  }
  console.log('  workspace environment API: follow / updateEnvironment / checkResources present')

  const jobApi = await importPackage(directory, '@deepseek-ai/dsh-api-job-controller')
  for (const method of ['list', 'follow', 'kill']) {
    assert.equal(typeof jobApi.JobController?.prototype[method], 'function',
      `DSH ${host.dsh} JobController.${method} must exist`)
  }
  console.log('  JobController: list / follow / kill contract present')

  const filesApi = await importPackage(directory, '@deepseek-ai/dsh-api-workspace-files')
  const filesPrototype = filesApi.WorkspaceFiles?.prototype
  assert.ok(filesPrototype, 'host package must export WorkspaceFiles')
  for (const method of ['list', 'read']) {
    assert.equal(typeof filesPrototype[method], 'function', `DSH ${host.dsh} WorkspaceFiles.${method} must exist`)
  }
  // 声明文件来自真实安装包：断言第二参数是 `WorkspaceLocation`，而不是 0.3 的字符串 path。
  const filesTypes = await readFile(
    path.join(packageRoot(directory, '@deepseek-ai/dsh-api-workspace-files'), 'lib', 'types', 'index.d.ts'),
    'utf8',
  )
  for (const method of ['list', 'read']) {
    const signature = new RegExp(
      `\\b${method}\\(workspaceFileScope: WorkspaceFileScope, location: WorkspaceLocation,`,
      'u',
    )
    assert.ok(signature.test(filesTypes),
      `DSH ${host.dsh} WorkspaceFiles.${method} must take (workspaceFileScope, location: WorkspaceLocation, ...)`)
  }
  console.log('  WorkspaceFiles: list / read take (workspaceFileScope, location: WorkspaceLocation, ...)')

  await probeSessionProjection(directory, host)
}

try {
  for (const host of versions) await verifyHost(host)
  console.log(`\nPASS: ${versions.length} real DSH package boundaries verified; connector artifact loaded.`)
  console.log('LIMIT: no full DSH profile/Gateway/RPC boot; model catalog calls exercise the real host controllers on a real Cordis Context, not the connector RPC wiring. SessionController.projections is contract-checked, while the real SessionProjectionRegistry snapshot is exercised directly.')
} finally {
  if (KEEP) console.log(`Temporary host packages retained at ${scratchRoot}`)
  else await rm(scratchRoot, { recursive: true, force: true })
}
