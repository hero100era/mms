import * as assert from 'remix/assert'
import { describe, it } from 'remix/test'
import { PgrstClient } from '@mms/pgrst-client'

import { loadShipDetail, loadShipsList } from './ships/loaders.ts'
import { loadSurveyDetail } from './requests/loaders.ts'

function failingClient(status = 503): PgrstClient {
  return new PgrstClient({
    baseUrl: 'http://postgrest.test',
    token: 'test-token',
    fetch: async () =>
      new Response(JSON.stringify({ message: 'dependency unavailable' }), {
        status,
        headers: { 'Content-Type': 'application/json' },
      }),
  })
}

function emptyClient(): PgrstClient {
  return new PgrstClient({
    baseUrl: 'http://postgrest.test',
    token: 'test-token',
    fetch: async (input) => {
      let body = String(input).includes('/rpc/ship_detail') ? 'null' : '[]'
      return new Response(body, {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      })
    },
  })
}

describe('read model loader failure semantics', () => {
  it('does not turn a ship list dependency failure into an empty list', async () => {
    await assert.rejects(
      loadShipsList(failingClient(), {
        q: '',
        status: 'all',
        typeIacs: 'all',
        limit: 25,
        offset: 0,
      }),
      /dependency unavailable/,
    )
  })

  it('propagates ship detail dependency failures instead of reporting 404', async () => {
    await assert.rejects(
      loadShipDetail(failingClient(), '00000000-0000-4000-8000-000000000001'),
      /dependency unavailable/,
    )
  })

  it('returns null only when a ship or survey entity is genuinely absent', async () => {
    let shipId = '00000000-0000-4000-8000-000000000001'
    assert.equal(await loadShipDetail(emptyClient(), shipId), null)
    assert.equal(await loadSurveyDetail(emptyClient(), shipId), null)
  })

  it('propagates survey detail dependency failures instead of reporting 404', async () => {
    await assert.rejects(
      loadSurveyDetail(failingClient(), '00000000-0000-4000-8000-000000000001'),
      /dependency unavailable/,
    )
  })
})
