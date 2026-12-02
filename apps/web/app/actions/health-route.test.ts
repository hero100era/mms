import assert from 'node:assert/strict'
import { describe, it } from 'remix/test'

import { router } from '../router.ts'
import { routes } from '../routes.ts'

describe('Health routes are unauthenticated and uncached', () => {
  it('GET /healthz answers 200 without a session', async () => {
    let res = await router.fetch(new URL(routes.health.href(), 'http://localhost'))
    assert.equal(res.status, 200)
    assert.equal(res.headers.get('cache-control'), 'no-store')
    let body = (await res.json()) as { status: string }
    assert.equal(body.status, 'ok')
  })

  it('GET /readyz answers 200 or 503 without a session, never a redirect', async () => {
    let res = await router.fetch(new URL(routes.ready.href(), 'http://localhost'))
    assert.ok([200, 503].includes(res.status), `unexpected status ${res.status}`)
    assert.equal(res.headers.get('cache-control'), 'no-store')
    let body = (await res.json()) as { status: string; checks: Record<string, string> }
    assert.ok(['ready', 'not_ready'].includes(body.status))
    assert.deepEqual(Object.keys(body.checks).sort(), ['gateway', 'postgrest'])
  })
})
