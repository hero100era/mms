import assert from 'node:assert/strict'
import { describe, it } from 'remix/test'
import { createMemoryFileStorage } from 'remix/file-storage/memory'
import type { FileStorage, ListOptions, ListResult } from 'remix/file-storage'

import {
  DEFAULT_ECERT_ORPHAN_GRACE_MS,
  runEcertOrphanReconciliation,
} from './ecert-orphan-reconcile.ts'

describe('F-17: Operational e-Certificate orphan PDF reconciliation worker', () => {
  it('discovers ecerts/ objects, respects retention grace window, protects committed keys, and deletes aged orphans', async () => {
    let backing = createMemoryFileStorage()
    let nowMs = Date.parse('2026-12-25T12:00:00Z')
    let oldMs = nowMs - DEFAULT_ECERT_ORPHAN_GRACE_MS - 60_000
    let recentMs = nowMs - 60_000 // 1 minute old (in-flight)

    let agedOrphanKey = 'ecerts/MMS-2026-ORPHAN-1/aaa.pdf'
    let agedCommittedKey = 'ecerts/MMS-2026-COMMITTED-1/bbb.pdf'
    let recentInFlightKey = 'ecerts/MMS-2026-INFLIGHT-1/ccc.pdf'
    let unrelatedKey = 'uploads/doc-1.pdf'

    await backing.set(agedOrphanKey, new File([new Uint8Array([1, 2])], 'a.pdf', { type: 'application/pdf', lastModified: oldMs }))
    await backing.set(agedCommittedKey, new File([new Uint8Array([3, 4])], 'b.pdf', { type: 'application/pdf', lastModified: oldMs }))
    await backing.set(recentInFlightKey, new File([new Uint8Array([5, 6])], 'c.pdf', { type: 'application/pdf', lastModified: recentMs }))
    await backing.set(unrelatedKey, new File([new Uint8Array([7, 8])], 'd.pdf', { type: 'application/pdf', lastModified: oldMs }))

    let queriedBatches: string[][] = []
    let result = await runEcertOrphanReconciliation({
      storage: backing,
      nowMs,
      minAgeMs: DEFAULT_ECERT_ORPHAN_GRACE_MS,
      queryCommittedKeys: async (keys) => {
        queriedBatches.push([...keys])
        return new Set(keys.filter((k) => k === agedCommittedKey))
      },
    })

    assert.equal(result.scanned, 3)
    assert.deepEqual(result.skippedRecent, [recentInFlightKey])
    assert.deepEqual(result.skippedCommitted, [agedCommittedKey])
    assert.deepEqual(result.deleted, [agedOrphanKey])
    assert.deepEqual(result.failed, [])

    assert.equal(await backing.has(agedOrphanKey), false, 'aged uncommitted orphan must be deleted')
    assert.equal(await backing.has(agedCommittedKey), true, 'committed official PDF must never be deleted')
    assert.equal(await backing.has(recentInFlightKey), true, 'recent in-flight PDF within grace window must be preserved')
    assert.equal(await backing.has(unrelatedKey), true, 'non-ecerts/ objects must never be touched')
    assert.equal(queriedBatches.length, 1)
    assert.deepEqual(queriedBatches[0]!.sort(), [agedCommittedKey, agedOrphanKey].sort())
  })

  it('paginates across multiple storage listing pages and fails closed when DB lookup errors', async () => {
    let nowMs = Date.parse('2026-12-25T12:00:00Z')
    let oldMs = nowMs - 3_600_000
    let removedKeys: string[] = []

    let fakeStorage = {
      async list<T extends ListOptions>(options?: T): Promise<ListResult<T>> {
        if (!options?.cursor) {
          return {
            files: [
              { key: 'ecerts/UTN-1/1.pdf', name: '1.pdf', size: 10, type: 'application/pdf', lastModified: oldMs },
            ],
            cursor: 'page-2',
          } as unknown as ListResult<T>
        }
        return {
          files: [
            { key: 'ecerts/UTN-2/2.pdf', name: '2.pdf', size: 10, type: 'application/pdf', lastModified: oldMs },
          ],
          cursor: undefined,
        } as unknown as ListResult<T>
      },
      async remove(key: string) {
        removedKeys.push(key)
      },
    } as unknown as FileStorage<File>

    // 1. Fail closed on DB error: zero deletions
    await assert.rejects(
      () =>
        runEcertOrphanReconciliation({
          storage: fakeStorage,
          nowMs,
          queryCommittedKeys: async () => {
            throw new Error('database unavailable')
          },
        }),
      /database unavailable/,
    )
    assert.deepEqual(removedKeys, [], 'must not delete any object when DB committed-key query fails')

    // 2. Paginated pass deletes across both pages
    let res = await runEcertOrphanReconciliation({
      storage: fakeStorage,
      nowMs,
      queryCommittedKeys: async () => new Set(['ecerts/UTN-2/2.pdf']),
    })
    assert.equal(res.scanned, 2)
    assert.deepEqual(res.deleted, ['ecerts/UTN-1/1.pdf'])
    assert.deepEqual(res.skippedCommitted, ['ecerts/UTN-2/2.pdf'])
    assert.deepEqual(removedKeys, ['ecerts/UTN-1/1.pdf'])
  })
})
