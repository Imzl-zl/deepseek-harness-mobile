/** 真实 SQLite 配额读取对照；只量查询，不代表 HTTP/WS 端到端吞吐。 */
import assert from 'node:assert/strict'
import { performance } from 'node:perf_hooks'

import { createAccountsDb } from '../src/accounts/db.ts'

const BATCH_SIZE = 100_000
const ROUNDS = 7
const startedAt = performance.now()
const db = createAccountsDb(':memory:')

type ReadQuota = (id: string) => number | null | undefined
interface Sample {
  ms: number
  sum: number
  unlimited: number
  missing: number
}

function run(read: ReadQuota, inputs: readonly string[]): Sample {
  let sum = 0
  let unlimited = 0
  let missing = 0
  const started = performance.now()
  for (const id of inputs) {
    const value = read(id)
    if (value === undefined) missing += 1
    else if (value === null) unlimited += 1
    else sum += value
  }
  return { ms: performance.now() - started, sum, unlimited, missing }
}

function median(samples: readonly Sample[]): number {
  const ordered = samples.map((sample) => sample.ms).sort((a, b) => a - b)
  return ordered[Math.floor(ordered.length / 2)]!
}

try {
  const users = Array.from({ length: 64 }, (_, index) => db.createUser({
    email: `quota-${index}@example.test`,
    passwordHash: `scrypt$16384$8$1$${'a'.repeat(22)}$${'b'.repeat(86)}`,
    displayName: `本地基准账号 ${index}`,
    role: 'user',
    emailVerifiedAt: 1,
    maxConnectors: 2,
    quotaBytes: index % 8 === 0 ? null : (index + 1) * 1024,
  }))
  const ids = [...users.map((user) => user.id), 'missing-user']
  const inputs = Array.from({ length: BATCH_SIZE }, (_, index) => ids[index % ids.length]!)
  const legacy: ReadQuota = (id) => db.findById(id)?.quotaBytes
  const narrow: ReadQuota = (id) => db.quotaBytesOf(id)

  // 同一批输入逐个比较，含数值、明确不限和缺失；不以 checksum 代替正确性。
  for (const id of inputs) assert.equal(narrow(id), legacy(id))
  const changed = users[1]!
  const realtimeCases = [1, 65_536, null, 0]
  for (const quotaBytes of realtimeCases) {
    assert.equal(db.setLimits(changed.id, { quotaBytes }), true)
    assert.equal(legacy(changed.id), quotaBytes)
    assert.equal(narrow(changed.id), quotaBytes)
  }
  assert.equal(db.setLimits(changed.id, { quotaBytes: changed.quotaBytes }), true)
  assert.equal(narrow('missing-user'), undefined)

  // 两条路径各预热一整批；随后交替先后顺序，降低排序/热缓存偏差。
  const expected = run(legacy, inputs)
  run(narrow, inputs)
  const legacySamples: Sample[] = []
  const narrowSamples: Sample[] = []
  for (let round = 0; round < ROUNDS; round += 1) {
    if (round % 2 === 0) {
      legacySamples.push(run(legacy, inputs))
      narrowSamples.push(run(narrow, inputs))
    } else {
      narrowSamples.push(run(narrow, inputs))
      legacySamples.push(run(legacy, inputs))
    }
  }
  for (const sample of [...legacySamples, ...narrowSamples]) {
    assert.deepEqual(
      { sum: sample.sum, unlimited: sample.unlimited, missing: sample.missing },
      { sum: expected.sum, unlimited: expected.unlimited, missing: expected.missing },
    )
  }
  const legacyMedian = median(legacySamples)
  const narrowMedian = median(narrowSamples)
  console.log(JSON.stringify({
    benchmark: 'SQLite quota lookup only; not end-to-end',
    node: process.version,
    storage: ':memory:',
    batchSize: BATCH_SIZE,
    rounds: ROUNDS,
    correctness: {
      ok: true,
      compared: inputs.length,
      realtimeCases: realtimeCases.length,
      sum: expected.sum,
      unlimited: expected.unlimited,
      missing: expected.missing,
    },
    legacy: {
      expression: 'findById(id)?.quotaBytes',
      medianMs: Number(legacyMedian.toFixed(3)),
      samplesMs: legacySamples.map((sample) => Number(sample.ms.toFixed(3))),
    },
    narrow: {
      expression: 'quotaBytesOf(id)',
      medianMs: Number(narrowMedian.toFixed(3)),
      samplesMs: narrowSamples.map((sample) => Number(sample.ms.toFixed(3))),
    },
    lookupSpeedup: Number((legacyMedian / narrowMedian).toFixed(3)),
    elapsedMs: Number((performance.now() - startedAt).toFixed(3)),
  }, null, 2))
} finally {
  db.close()
}
