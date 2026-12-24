import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { describe, it } from 'remix/test'

import { can, CAPABILITY_ROLES, hasCapability, type CapabilityCode } from './capabilities.ts'

function parseSeedCapabilities(sql: string): Map<string, Set<string>> {
  let start = sql.indexOf('insert into iam.capability')
  assert.ok(start !== -1, 'Could not locate insert into iam.capability in 020_iam_reference.sql')
  let end = sql.indexOf(';', start)
  let block = sql.slice(start, end)

  let map = new Map<string, Set<string>>()
  let re = /\(\s*'([^']+)'\s*,\s*'([^']+)'\s*,/g
  let m: RegExpExecArray | null
  while ((m = re.exec(block)) !== null) {
    let code = m[1]!
    let role = m[2]!
    if (!map.has(code)) map.set(code, new Set())
    map.get(code)!.add(role)
  }
  return map
}

describe('capabilities BFF <-> DB parity (P1-T3)', () => {
  it('can() and hasCapability() agree on allowed and disallowed roles', () => {
    assert.equal(can('int_manager', 'job.write'), true)
    assert.equal(hasCapability('int_manager', 'job.write'), true)
    assert.equal(can('int_viewer', 'job.write'), false)
    assert.equal(can(null, 'job.write'), false)
  })

  it('every CAPABILITY_ROLES entry matches db/seed/020_iam_reference.sql verbatim', () => {
    let repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..', '..', '..')
    let seedPath = path.join(repoRoot, 'db', 'seed', '020_iam_reference.sql')
    let seedSql = fs.readFileSync(seedPath, 'utf8')
    let dbCaps = parseSeedCapabilities(seedSql)

    for (let [code, roles] of Object.entries(CAPABILITY_ROLES) as Array<[CapabilityCode, readonly string[]]>) {
      let dbSet = dbCaps.get(code)
      assert.ok(dbSet, `Capability '${code}' is in CAPABILITY_ROLES but missing from db/seed/020_iam_reference.sql`)
      let bffSet = new Set(roles)
      assert.deepEqual(
        [...bffSet].sort(),
        [...dbSet].sort(),
        `Role mismatch for capability '${code}' between BFF CAPABILITY_ROLES and 020_iam_reference.sql`,
      )
    }

    for (let dbCode of dbCaps.keys()) {
      assert.ok(
        dbCode in CAPABILITY_ROLES,
        `Capability '${dbCode}' is seeded in db/seed/020_iam_reference.sql but missing from BFF CAPABILITY_ROLES`,
      )
    }
  })
})
