import assert from 'node:assert/strict'
import { afterEach, describe, it } from 'remix/test'

import { clearCatalogCache, getCachedCatalog } from './catalog-cache.ts'

describe('PERF-04 / R-04 reference catalog TTL cache', () => {
  afterEach(() => {
    clearCatalogCache()
  })

  it('caches loader result within TTL and avoids duplicate fetches', async () => {
    let calls = 0
    let load = async () => {
      calls++
      return [{ code: 'BC', name: 'Bulk Carrier' }]
    }

    let first = await getCachedCatalog('vessel_types_iacs', load, 10_000)
    let second = await getCachedCatalog('vessel_types_iacs', load, 10_000)
    assert.equal(calls, 1)
    assert.deepEqual(second, first)
  })

  it('re-fetches after TTL expiry or explicit invalidation', async () => {
    let calls = 0
    let load = async () => {
      calls++
      return calls
    }

    let v1 = await getCachedCatalog('test_key', load, 0)
    let v2 = await getCachedCatalog('test_key', load, 10_000)
    assert.equal(v1, 1)
    assert.equal(v2, 2)

    clearCatalogCache('test_key')
    let v3 = await getCachedCatalog('test_key', load, 10_000)
    assert.equal(v3, 3)
  })

  it('deduplicates 20 concurrent misses into a single loader invocation (single-flight)', async () => {
    let calls = 0
    let release!: () => void
    let gate = new Promise<void>((resolve) => {
      release = resolve
    })

    let load = async () => {
      calls++
      await gate
      return [{ code: 'OIL', name: 'Oil Tanker' }]
    }

    let pending = Array.from({ length: 20 }, () => getCachedCatalog('concurrent_key', load, 10_000))
    release()
    let results = await Promise.all(pending)

    assert.equal(calls, 1)
    for (let res of results) {
      assert.deepEqual(res, [{ code: 'OIL', name: 'Oil Tanker' }])
    }
  })

  it('does not cache loader failures and allows subsequent callers to retry', async () => {
    let calls = 0
    let load = async () => {
      calls++
      if (calls === 1) throw new Error('transient_pgrst_error')
      return 'recovered'
    }

    await assert.rejects(() => getCachedCatalog('flaky_key', load, 10_000), /transient_pgrst_error/)
    let recovered = await getCachedCatalog('flaky_key', load, 10_000)
    assert.equal(calls, 2)
    assert.equal(recovered, 'recovered')
  })

  it('does not allow an in-flight load started before invalidation to repopulate stale data', async () => {
    let releaseStale!: () => void
    let staleGate = new Promise<void>((resolve) => {
      releaseStale = resolve
    })

    let stalePromise = getCachedCatalog(
      'stale_race_key',
      async () => {
        await staleGate
        return 'stale_value'
      },
      10_000,
    )

    clearCatalogCache('stale_race_key')
    releaseStale()
    assert.equal(await stalePromise, 'stale_value')

    let fresh = await getCachedCatalog('stale_race_key', async () => 'fresh_value', 10_000)
    assert.equal(fresh, 'fresh_value')
  })

  it('evicts the least-recently-used entry when bounded capacity is exceeded', async () => {
    let calls: Record<string, number> = { a: 0, b: 0, c: 0 }
    let makeLoader = (k: 'a' | 'b' | 'c') => async () => {
      calls[k]++
      return `${k}:${calls[k]}`
    }

    assert.equal(await getCachedCatalog('a', makeLoader('a'), 10_000, 2), 'a:1')
    assert.equal(await getCachedCatalog('b', makeLoader('b'), 10_000, 2), 'b:1')
    // Touch 'a' so 'b' becomes least-recently-used.
    assert.equal(await getCachedCatalog('a', makeLoader('a'), 10_000, 2), 'a:1')
    // Inserting 'c' should evict 'b', keeping 'a' warm.
    assert.equal(await getCachedCatalog('c', makeLoader('c'), 10_000, 2), 'c:1')

    assert.equal(await getCachedCatalog('a', makeLoader('a'), 10_000, 2), 'a:1')
    assert.equal(await getCachedCatalog('b', makeLoader('b'), 10_000, 2), 'b:2')
    assert.deepEqual(calls, { a: 1, b: 2, c: 1 })
  })
})
