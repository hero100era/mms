import assert from 'node:assert/strict'
import { describe, it } from 'remix/test'

import { checkReadiness } from './health.ts'

describe('Health and readiness probes', () => {
  it('is ready only when every dependency answers', async () => {
    let ready = await checkReadiness({
      gateway: async () => 'ok',
      postgrest: async () => 'ok',
    })
    assert.equal(ready.status, 'ready')
    assert.deepEqual(ready.checks, { gateway: 'ok', postgrest: 'ok' })
  })

  it('is not ready when any dependency is unavailable, naming which', async () => {
    let noPostgrest = await checkReadiness({
      gateway: async () => 'ok',
      postgrest: async () => 'unavailable',
    })
    assert.equal(noPostgrest.status, 'not_ready')
    assert.deepEqual(noPostgrest.checks, { gateway: 'ok', postgrest: 'unavailable' })

    let noGateway = await checkReadiness({
      gateway: async () => 'unavailable',
      postgrest: async () => 'ok',
    })
    assert.equal(noGateway.status, 'not_ready')
    assert.deepEqual(noGateway.checks, { gateway: 'unavailable', postgrest: 'ok' })
  })
})
