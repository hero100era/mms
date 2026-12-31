import assert from 'node:assert/strict'
import { afterEach, describe, it } from 'remix/test'

import { clearCatalogCache } from '../catalog-cache.ts'
import { loadShipRegistrationLookups, loadShipsList } from './loaders.ts'

describe('R-05 & R-07 ship loaders', () => {
  afterEach(() => {
    clearCatalogCache()
  })

  it('orders ship list deterministically by name.asc,id.asc (R-07)', async () => {
    let calls: Array<{ table: string; params: Record<string, string> }> = []
    let mockClient: any = {
      select: async (table: string, params: Record<string, string>) => {
        calls.push({ table, params })
        if (table === 'vessel_types_iacs') return [{ code: 'BC', name: 'Bulk Carrier' }]
        return []
      },
      selectWithCount: async (table: string, params: Record<string, string>) => {
        calls.push({ table, params })
        return { items: [], total: 0 }
      },
    }

    await loadShipsList(mockClient, {
      status: 'all',
      typeIacs: 'all',
      q: '',
      limit: 25,
      offset: 50,
    })

    let shipsCall = calls.find((c) => c.table === 'ships')
    assert.ok(shipsCall)
    assert.equal(shipsCall.params.order, 'name.asc,id.asc')
    assert.equal(shipsCall.params.limit, '25')
    assert.equal(shipsCall.params.offset, '50')
  })

  it('caches the 7 global reference catalogs in loadShipRegistrationLookups while keeping org_units and organizations fresh (R-05)', async () => {
    let counts = new Map<string, number>()
    let mockClient: any = {
      select: async (table: string) => {
        counts.set(table, (counts.get(table) ?? 0) + 1)
        return []
      },
    }

    await loadShipRegistrationLookups(mockClient)
    await loadShipRegistrationLookups(mockClient)

    const cachedTables = [
      'flags',
      'vessel_types_iacs',
      'vessel_types_mms',
      'ship_statuses',
      'administration_types',
      'classification_societies',
      'class_statuses',
    ]
    for (let table of cachedTables) {
      assert.equal(counts.get(table), 1, `expected ${table} to be cached`)
    }
    assert.equal(counts.get('org_units'), 2, 'org_units must remain uncached')
    assert.equal(counts.get('organizations'), 2, 'organizations must remain uncached')
  })
})
