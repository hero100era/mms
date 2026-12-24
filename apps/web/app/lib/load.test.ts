import assert from 'node:assert/strict'
import { describe, it } from 'remix/test'

import { loadPage } from './load.ts'
import type { AnyRequestContext } from '../actions/context.ts'

const stubCtx = {
  request: new Request('http://localhost/test'),
  get: () => undefined,
} as unknown as AnyRequestContext

describe('loadPage (P1-T2)', () => {
  it('resolves all required and optional loaders with no banner when healthy', async () => {
    let result = await loadPage(
      stubCtx,
      { ship: async () => ({ id: 's1' }) },
      { certificates: async () => ['c1', 'c2'], audits: async () => ['a1'] },
      { certificates: [], audits: [] },
    )
    assert.deepEqual(result.data, {
      ship: { id: 's1' },
      certificates: ['c1', 'c2'],
      audits: ['a1'],
    })
    assert.equal(result.degradedBanner, undefined)
  })

  it('falls back and surfaces degradedBanner naming the failed optional key', async () => {
    let result = await loadPage(
      stubCtx,
      { ship: async () => ({ id: 's1' }) },
      {
        certificates: async (): Promise<string[]> => {
          throw new Error('pgrst timeout')
        },
        audits: async () => ['a1'],
      },
      { certificates: [] as string[], audits: [] as string[] },
    )
    assert.deepEqual(result.data.certificates, [])
    assert.deepEqual(result.data.audits, ['a1'])
    assert.ok(result.degradedBanner?.includes('certificates'))
  })

  it('rejects when a required loader fails', async () => {
    await assert.rejects(
      () =>
        loadPage(
          stubCtx,
          {
            ship: async () => {
              throw new Error('primary read failed')
            },
          },
          { certificates: async () => [] },
          { certificates: [] },
        ),
      /primary read failed/,
    )
  })
})
