import assert from 'node:assert/strict'
import { describe, it } from 'remix/test'

import verifyController, { consumeVerifyToken } from './controller.tsx'
import { ClientIpKey } from '../../middleware/request-context.ts'

describe('/verify per-IP rate limiter (CE-6)', () => {
  it('allows 30 requests per minute per IP, rejects the 31st, and refills after window', () => {
    let ip = '198.51.100.42'
    let t0 = 1_700_000_000_000
    for (let i = 0; i < 30; i++) {
      assert.equal(consumeVerifyToken(ip, t0), true, `request ${i + 1} should pass`)
    }
    assert.equal(consumeVerifyToken(ip, t0), false, '31st request in same ms should be rejected')
    assert.equal(consumeVerifyToken('198.51.100.43', t0), true, 'independent IP should still pass')
    assert.equal(consumeVerifyToken(ip, t0 + 60_000), true, 'bucket should refill after 60s')
  })

  it('returns HTTP 429 with Retry-After header from lookup action once bucket is exhausted', async () => {
    let ip = '198.51.100.99'
    let now = Date.now()
    for (let i = 0; i < 30; i++) {
      assert.equal(consumeVerifyToken(ip, now), true)
    }

    let lookupEntry = verifyController.actions.lookup
    assert.equal(typeof lookupEntry, 'function')
    if (typeof lookupEntry !== 'function') return
    let res = (await lookupEntry({
      request: new Request('http://localhost/verify/MMS-2026-000001'),
      params: { utn: 'MMS-2026-000001' },
      get: (key: unknown) => (key === ClientIpKey ? ip : undefined),
    } as never)) as Response

    assert.equal(res.status, 429)
    assert.equal(res.headers.get('Retry-After'), '60')
    assert.equal(res.headers.get('Cache-Control'), 'no-store')
  })
})
