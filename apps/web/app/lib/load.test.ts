import assert from 'node:assert/strict'
import { describe, it } from 'remix/test'

import {
  getCurrentDegradedBanner,
  getRequestDegradedBanner,
  loadPage,
  runWithDegradedBanner,
  softLoadValue,
} from './load.ts'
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

  it('records softLoadValue degradation per request and exposes it via AsyncLocalStorage', async () => {
    let reqCtx = {
      request: new Request('http://localhost/test-degraded'),
      get: () => undefined,
    } as unknown as AnyRequestContext
    let labels: string[] = []

    assert.equal(getRequestDegradedBanner(reqCtx), undefined)
    let fallback = await softLoadValue(
      reqCtx,
      'recent audits',
      async () => {
        throw new Error('downstream unavailable')
      },
      [] as string[],
      labels,
    )
    assert.deepEqual(fallback, [])
    assert.deepEqual(labels, ['recent audits'])

    let banner = getRequestDegradedBanner(reqCtx)
    assert.ok(banner?.includes('recent audits'))

    let observedInside = runWithDegradedBanner(banner, () => getCurrentDegradedBanner())
    assert.equal(observedInside, banner)
    assert.equal(getCurrentDegradedBanner(), undefined)
  })
})
