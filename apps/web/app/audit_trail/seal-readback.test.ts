import * as assert from 'node:assert/strict'
import { Pool } from 'pg'
import { describe, it, before, after } from 'remix/test'

import { sealHorizon } from './sealer.ts'
import { MemoryWormStorage, type WormStorage } from './worm-storage.ts'
import { lockSealChain, type SealChainLock } from './seal-chain-lock.ts'

import { withRole } from '../db/role-pool.ts'

const testDbUrl =
  process.env.MMS_TEST_DATABASE_URL ??
  process.env.DATABASE_URL ??
  'postgresql://postgres@127.0.0.1:5432/mms_acceptance'

const sealerDbUrl =
  process.env.AUDIT_SEALER_DATABASE_URL ||
  process.env.MMS_SEALER_DATABASE_URL ||
  withRole(testDbUrl, 'audit_sealer')

/** Writes normally, but hands back a truncated object when read. */
class TruncatingWormStorage implements WormStorage {
  constructor(private readonly inner: MemoryWormStorage) {}

  write(path: string, content: Buffer | Uint8Array | string) {
    return this.inner.write(path, content)
  }
  async read(path: string) {
    let buffer = await this.inner.read(path)
    return buffer ? buffer.subarray(0, Math.max(1, buffer.length - 8)) : null
  }
  exists(path: string) {
    return this.inner.exists(path)
  }
  list(prefix?: string) {
    return this.inner.list(prefix)
  }
}

describe('Sealer refuses to commit a seal whose artifact did not land intact', () => {
  let adminPool: Pool
  let sealerPool: Pool
  let chainLock: SealChainLock

  before(async () => {
    chainLock = await lockSealChain(testDbUrl, 'seal-readback')
    adminPool = new Pool({ connectionString: testDbUrl, max: 3 })
    sealerPool = new Pool({ connectionString: sealerDbUrl, max: 3 })
    await adminPool.query('ALTER TABLE audit_trail.seal DISABLE TRIGGER seal_append_only')
    await adminPool.query(
      'ALTER TABLE audit_trail.seal_verification DISABLE TRIGGER seal_verification_append_only',
    )
    await adminPool.query('DELETE FROM audit_trail.seal')
    await adminPool.query(
      'ALTER TABLE audit_trail.seal_verification ENABLE TRIGGER seal_verification_append_only',
    )
    await adminPool.query('ALTER TABLE audit_trail.seal ENABLE TRIGGER seal_append_only')
  })

  after(async () => {
    await sealerPool.end().catch(() => {})
    await adminPool.end().catch(() => {})
    await chainLock.release()
  })

  it('throws before inserting the seal row when the stored bytes do not match', async () => {
    await adminPool.query(
      `INSERT INTO party.organization (id, name, org_type)
       VALUES ('e1000000-0000-0000-0000-000000000001', 'Readback Org', 'company')
       ON CONFLICT (id) DO NOTHING`,
    )
    await adminPool.query('SELECT txid_current()')

    let storage = new TruncatingWormStorage(new MemoryWormStorage())
    await assert.rejects(
      () => sealHorizon({ pool: sealerPool, wormStorage: storage }),
      /worm_write_digest_mismatch/,
      'a truncated artifact aborts the seal',
    )

    let seals = await adminPool.query<{ n: string }>('SELECT count(*)::text AS n FROM audit_trail.seal')
    assert.equal(seals.rows[0]!.n, '0', 'no immutable seal row may exist for an unverified artifact')
  })
})
