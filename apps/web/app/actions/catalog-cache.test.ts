import assert from 'node:assert/strict'
import { afterEach, describe, it } from 'remix/test'

import { clearCatalogCache, getCachedCatalog } from './catalog-cache.ts'

describe('PERF-04 reference catalog TTL cache', () => {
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
})
