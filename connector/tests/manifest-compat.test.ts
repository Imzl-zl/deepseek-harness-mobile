/**
 * `engines.dsh` 使用标准 SemVer 范围（`>=0.3.0-rc.4 <0.5.0-0`）：
 * 覆盖 0.3.0-rc.4 起的 0.3 线与整条 0.4 线（含 `0.4.0-alpha.1` 等预发布），
 * 同时拦住 0.2.x、`0.3.0-rc.3` 及更早的 0.3 预发布与 0.5.0+。
 * 判据见 `docs/adr/0418-connector-dsh-040-compat.md`（沿革见 ADR-0410）。
 */
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { createRequire } from "node:module"
import { fileURLToPath } from "node:url"
import { test } from "node:test"

const semver = createRequire(import.meta.url)("semver") as {
  satisfies: (version: string, range: string, options: { includePrerelease: boolean }) => boolean
  subset: (subRange: string, superRange: string, options: { includePrerelease: boolean }) => boolean
}

const SUPPORTED_DSH = [
  "0.3.0-rc.4",
  "0.3.0-rc.5",
  "0.3.0",
  "0.3.1",
  "0.4.0-alpha.1",
  "0.4.0-alpha.2",
  "0.4.0-rc.1",
  "0.4.0",
  "0.4.1",
] as const
const REJECTED_DSH = [
  "0.2.2-rc.5",
  "0.2.2",
  "0.3.0-alpha.1",
  "0.3.0-rc.0",
  "0.3.0-rc.3",
  "0.5.0-alpha.1",
  "0.5.0",
  "1.0.0",
] as const

interface Manifest {
  engines?: { dsh?: string }
  peerDependencies?: Record<string, string>
  devDependencies?: Record<string, string>
}

const manifest = JSON.parse(
  readFileSync(fileURLToPath(new URL("../package.json", import.meta.url)), "utf8"),
) as Manifest

const isDshPackage = (name: string): boolean => /^@deepseek-ai\/dsh(?:-|$)/u.test(name)

const dshPeerRanges = (): string[] =>
  Object.entries(manifest.peerDependencies ?? {})
    .filter(([name]) => isDshPackage(name))
    .map(([, version]) => version)

const dshDevVersions = (): string[] =>
  Object.entries(manifest.devDependencies ?? {})
    .filter(([name]) => isDshPackage(name))
    .map(([, version]) => version)

test("所有 DSH devDependencies 使用 0.4.0-alpha.1 构建基线", () => {
  const versions = new Set(dshDevVersions())
  assert.deepEqual([...versions], ["0.4.0-alpha.1"], `DSH devDependencies 基线不统一：${[...versions].join(" / ")}`)
})

test("engines.dsh 与 DSH peer range 使用标准 SemVer 范围（>=0.3.0-rc.4 <0.5.0-0）", () => {
  const range = manifest.engines?.dsh
  assert.ok(range !== undefined && range !== "", "package.json 缺少 engines.dsh")
  const peerRanges = dshPeerRanges()
  assert.equal(peerRanges.length, 1, "应只声明一个 DSH peer range")
  const peerRange = peerRanges[0]
  assert.ok(peerRange !== undefined, "没有找到 DSH peer range")

  for (const version of SUPPORTED_DSH) {
    assert.equal(semver.satisfies(version, range, { includePrerelease: true }), true,
      `engines.dsh 未包含受支持版本 ${version}`)
  }
  for (const version of REJECTED_DSH) {
    assert.equal(semver.satisfies(version, range, { includePrerelease: true }), false,
      `engines.dsh 放行了越界版本 ${version}`)
  }

  const expectedRange = ">=0.3.0-rc.4 <0.5.0-0"
  assert.equal(semver.subset(range, expectedRange, { includePrerelease: true }), true)
  assert.equal(semver.subset(expectedRange, range, { includePrerelease: true }), true)
  assert.equal(semver.subset(peerRange, expectedRange, { includePrerelease: true }), true)
  assert.equal(semver.subset(expectedRange, peerRange, { includePrerelease: true }), true)
})
