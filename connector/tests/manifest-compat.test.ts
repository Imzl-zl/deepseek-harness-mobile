/** `engines.dsh` is an exact, tested allowlist, including prerelease builds. */
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { createRequire } from "node:module"
import { fileURLToPath } from "node:url"
import { test } from "node:test"

/** `semver` 不带类型声明；这里只借三个函数，签名按 semver 7 的实际行为写。 */
const semver = createRequire(import.meta.url)("semver") as {
  satisfies: (version: string, range: string, options: { includePrerelease: boolean }) => boolean
  subset: (subRange: string, superRange: string, options: { includePrerelease: boolean }) => boolean
}

const SUPPORTED_DSH = ["0.2.2-rc.5", "0.3.0-rc.1", "0.3.0-rc.2"] as const
const REJECTED_DSH = [
  "0.2.2-rc.4", "0.2.2-rc.6", "0.2.2",
  "0.3.0-rc.0", "0.3.0-rc.1.1", "0.3.0-rc.3", "0.3.0", "0.3.1-0",
] as const

interface Manifest {
  engines?: { dsh?: string }
  peerDependencies?: Record<string, string>
  devDependencies?: Record<string, string>
}

const manifest = JSON.parse(
  readFileSync(fileURLToPath(new URL("../package.json", import.meta.url)), "utf8"),
) as Manifest

/** DSH 兼容性判定认的包名：`@deepseek-ai/dsh` 与 `@deepseek-ai/dsh-*`。 */
const isDshPackage = (name: string): boolean => /^@deepseek-ai\/dsh(?:-|$)/u.test(name)

/** peer 中声明的宿主兼容范围。 */
const dshPeerRanges = (): string[] =>
  Object.entries(manifest.peerDependencies ?? {})
    .filter(([name]) => isDshPackage(name))
    .map(([, version]) => version)

/** devDependencies 单独锁定到实际构建所用 DSH 版本。 */
const dshDevVersions = (): string[] =>
  Object.entries(manifest.devDependencies ?? {})
    .filter(([name]) => isDshPackage(name))
    .map(([, version]) => version)

test("所有 DSH devDependencies 使用 0.3.0-rc.2 构建基线", () => {
  const versions = new Set(dshDevVersions())
  assert.deepEqual([...versions], ["0.3.0-rc.2"], `DSH devDependencies 基线不统一：${[...versions].join(" / ")}`)
})

test("engines.dsh 与 DSH peer ranges 精确声明三版白名单", () => {
  const range = manifest.engines?.dsh
  assert.ok(range !== undefined && range !== "", "package.json 缺少 engines.dsh")
  const peerRanges = dshPeerRanges()
  assert.equal(peerRanges.length, 1, "应只声明一个 DSH peer range")
  const peerRange = peerRanges[0]
  assert.ok(peerRange !== undefined, "没有找到 DSH peer range")

  for (const version of SUPPORTED_DSH) {
    assert.equal(semver.satisfies(version, range, { includePrerelease: true }), true,
      `engines.dsh 未包含支持版本 ${version}`)
  }
  for (const version of REJECTED_DSH) {
    assert.equal(semver.satisfies(version, range, { includePrerelease: true }), false,
      `engines.dsh 放行了未支持版本 ${version}`)
  }

  // 两个方向的集合包含关系证明范围严格等于允许列表，不接受 interval 中的意外版本。
  const exactAllowlist = SUPPORTED_DSH.map((version) => `=${version}`).join(" || ")
  assert.equal(semver.subset(range, exactAllowlist, { includePrerelease: true }), true,
    "engines.dsh 含有白名单外版本")
  assert.equal(semver.subset(exactAllowlist, range, { includePrerelease: true }), true,
    "engines.dsh 漏掉白名单版本")
  assert.equal(semver.subset(peerRange, exactAllowlist, { includePrerelease: true }), true,
    "DSH peer range 含有白名单外版本")
  assert.equal(semver.subset(exactAllowlist, peerRange, { includePrerelease: true }), true,
    "DSH peer range 漏掉白名单版本")
})
