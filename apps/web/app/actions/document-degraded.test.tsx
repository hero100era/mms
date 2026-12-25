import assert from 'node:assert/strict'
import { renderToString } from 'remix/component/server'
import { describe, it } from 'remix/test'

import { render, type AnyRequestContext } from './context.ts'
import { Document } from './document.tsx'
import { softLoadValue } from '../lib/load.ts'

function makeContext(url: string): AnyRequestContext {
  return {
    request: new Request(url),
    get: () => undefined,
    render: async (node: unknown, init?: ResponseInit) => {
      let html = await renderToString(node as Parameters<typeof renderToString>[0])
      return new Response(html, init)
    },
  } as unknown as AnyRequestContext
}

describe('Document DegradedBanner ALS rendering (§3.1)', () => {
  it('renders DegradedBanner in Document when softLoadValue degrades for the request', async () => {
    let ctx = makeContext('http://localhost/degraded-page')
    let labels: string[] = []
    let fallback = await softLoadValue(
      ctx,
      'recent audits',
      async () => {
        throw new Error('pgrst timeout')
      },
      [] as string[],
      labels,
    )
    assert.deepEqual(fallback, [])
    assert.deepEqual(labels, ['recent audits'])

    let response = await render(
      ctx,
      <Document title="Test Degraded">
        <main>Page content</main>
      </Document>,
    )
    let html = await response.text()
    assert.ok(html.includes('role="status"'), 'DegradedBanner role="status" must render in Document')
    assert.ok(html.includes('recent audits'), 'DegradedBanner must include the degraded label')
  })

  it('omits DegradedBanner in Document when all loads are healthy', async () => {
    let ctx = makeContext('http://localhost/healthy-page')
    let labels: string[] = []
    let value = await softLoadValue(ctx, 'recent audits', async () => ['ok'], [] as string[], labels)
    assert.deepEqual(value, ['ok'])
    assert.deepEqual(labels, [])

    let response = await render(
      ctx,
      <Document title="Test Healthy">
        <main>Page content</main>
      </Document>,
    )
    let html = await response.text()
    assert.equal(html.includes('role="status"'), false, 'DegradedBanner must not render when healthy')
  })
})
