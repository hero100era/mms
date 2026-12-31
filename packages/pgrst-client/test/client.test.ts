import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { ForbiddenError, parseContentRangeTotal, PgrstClient, PgrstError, UnauthorizedError } from '../src/index.ts'

describe('PgrstClient', () => {
  it('sends auth and trace headers and encodes the query', async () => {
    let captured: { url?: string; init?: RequestInit } = {}
    let client = new PgrstClient({
      baseUrl: 'http://api.test',
      token: 't',
      requestId: 'r1',
      traceparent: '00-abc-def-01',
      clientIp: '203.0.113.4',
      fetch: (async (url: string | URL | Request, init?: RequestInit) => {
        captured = { url: String(url), init }
        return new Response(JSON.stringify([{ id: '1', code: 'HO', name: 'Head Office', unit_type: 'head_office', active: true }]), { status: 200 })
      }) as typeof fetch,
    })
    let rows = await client.select('org_units', { limit: '1' })
    assert.equal(rows.length, 1)
    assert.equal(rows[0].code, 'HO')
    assert.equal(captured.url, 'http://api.test/org_units?limit=1')
    assert.equal((captured.init?.headers as Record<string, string>).Authorization, 'Bearer t')
    assert.equal((captured.init?.headers as Record<string, string>)['X-Request-Id'], 'r1')
    assert.equal((captured.init?.headers as Record<string, string>).traceparent, '00-abc-def-01')
  })

  it('posts RPC args as JSON and returns typed result', async () => {
    let captured: { url?: string; init?: RequestInit } = {}
    let client = new PgrstClient({
      baseUrl: 'http://api.test/',
      token: 't',
      fetch: (async (url: string | URL | Request, init?: RequestInit) => {
        captured = { url: String(url), init }
        return new Response(JSON.stringify('01a10000-0000-0000-0000-000000000001'), { status: 200 })
      }) as typeof fetch,
    })
    let result = await client.rpc('survey_request_create', {
      p_ship_id: 's1',
      p_org_id: 'o1',
      p_office_unit_id: 'u1',
      p_port_name: 'Shanghai',
      p_estimated_arrival: '2026-12-01T00:00:00Z',
      p_estimated_departure: '2026-12-02T00:00:00Z',
      p_survey_types: ['annual'],
    })
    assert.equal(result, '01a10000-0000-0000-0000-000000000001')
    assert.equal(captured.url, 'http://api.test/rpc/survey_request_create')
    assert.equal(captured.init?.method, 'POST')
    assert.equal(
      captured.init?.body,
      JSON.stringify({
        p_ship_id: 's1',
        p_org_id: 'o1',
        p_office_unit_id: 'u1',
        p_port_name: 'Shanghai',
        p_estimated_arrival: '2026-12-01T00:00:00Z',
        p_estimated_departure: '2026-12-02T00:00:00Z',
        p_survey_types: ['annual'],
      }),
    )
  })

  it('maps 401 and 403 to typed errors', async () => {
    let unauthorized = new PgrstClient({
      baseUrl: 'http://api.test',
      token: 't',
      fetch: (async () => new Response(JSON.stringify({ code: 'PT401', message: 'nope' }), { status: 401 })) as typeof fetch,
    })
    await assert.rejects(() => unauthorized.select('org_units'), UnauthorizedError)

    let forbidden = new PgrstClient({
      baseUrl: 'http://api.test',
      token: 't',
      fetch: (async () => new Response(JSON.stringify({ code: 'PT403', message: 'no' }), { status: 403 })) as typeof fetch,
    })
    await assert.rejects(() => forbidden.select('org_units'), ForbiddenError)
  })

  it('handles non-JSON error bodies gracefully', async () => {
    let errorClient = new PgrstClient({
      baseUrl: 'http://api.test',
      token: 't',
      fetch: (async () => new Response('502 Bad Gateway', { status: 502, statusText: 'Bad Gateway' })) as typeof fetch,
    })
    await assert.rejects(
      () => errorClient.rpc('survey_request_submit', { p_id: 'x' }),
      (err: any) => err instanceof PgrstError && err.status === 502 && err.message === '502 Bad Gateway',
    )
  })

  it('handles 204 No Content and empty responses cleanly', async () => {
    let emptyClient = new PgrstClient({
      baseUrl: 'http://api.test',
      token: 't',
      fetch: (async () => new Response(null, { status: 204 })) as typeof fetch,
    })
    let res204 = await emptyClient.rpc('survey_request_submit', { p_id: 'x' })
    assert.equal(res204, undefined)

    let blankClient = new PgrstClient({
      baseUrl: 'http://api.test',
      token: 't',
      fetch: (async () => new Response('', { status: 200 })) as typeof fetch,
    })
    let resBlank = await blankClient.rpc('survey_request_submit', { p_id: 'x' })
    assert.equal(resBlank, undefined)
  })

  it('propagates AbortSignal properly to fetch', async () => {
    let controller = new AbortController()
    let signalCaptured: AbortSignal | undefined

    let client = new PgrstClient({
      baseUrl: 'http://api.test',
      token: 't',
      fetch: (async (_url: unknown, init?: RequestInit) => {
        signalCaptured = init?.signal ?? undefined
        return new Response(JSON.stringify([]), { status: 200 })
      }) as typeof fetch,
    })

    await client.request('/org_units', { signal: controller.signal })
    assert.ok(signalCaptured instanceof AbortSignal)
    assert.equal(signalCaptured.aborted, false)
    controller.abort(new Error('caller cancelled'))
    assert.equal(signalCaptured.aborted, true)
  })

  it('times out requests when timeoutMs elapses and rejects with abort error', async () => {
    let client = new PgrstClient({
      baseUrl: 'http://api.test',
      token: 't',
      timeoutMs: 50,
      fetch: ((_url: unknown, init?: RequestInit) => {
        return new Promise((_resolve, reject) => {
          if (init?.signal) {
            init.signal.addEventListener('abort', () => {
              reject(init.signal?.reason ?? new Error('Aborted'))
            })
          }
        })
      }) as typeof fetch,
    })

    await assert.rejects(
      () => client.select('org_units'),
      (err: any) => err?.name === 'TimeoutError' || err?.name === 'AbortError' || err?.message?.includes('aborted') || err?.message?.includes('timeout'),
    )
  })

  it('C-7: preserves repeated query parameters via array values or tuple pairs', async () => {
    let urls: string[] = []
    let client = new PgrstClient({
      baseUrl: 'http://api.test',
      token: 't',
      fetch: (async (url: unknown) => {
        urls.push(String(url))
        return new Response('[]', { status: 200 })
      }) as typeof fetch,
    })

    await client.select('ships', {
      created_at: ['gte.2026-01-01', 'lt.2026-02-01'],
      order: 'name.asc',
    })
    await client.select('ships', [
      ['created_at', 'gte.2026-01-01'],
      ['created_at', 'lt.2026-02-01'],
    ])

    assert.equal(
      urls[0],
      'http://api.test/ships?created_at=gte.2026-01-01&created_at=lt.2026-02-01&order=name.asc',
    )
    assert.equal(
      urls[1],
      'http://api.test/ships?created_at=gte.2026-01-01&created_at=lt.2026-02-01',
    )
  })

  it('selectPage returns items, nextCursor, and hasMore for keyset pagination', async () => {
    let urls: string[] = []
    let responses = [
      [{ id: '30' }, { id: '20' }, { id: '10' }],
      [{ id: '10' }],
    ]
    let client = new PgrstClient({
      baseUrl: 'http://api.test',
      token: 't',
      fetch: (async (url: unknown) => {
        urls.push(String(url))
        return new Response(JSON.stringify(responses.shift() ?? []), { status: 200 })
      }) as typeof fetch,
    })

    let page1 = await client.selectPage<{ id: string }>(
      'ships',
      { status: 'eq.active' },
      { cursorColumn: 'id', direction: 'desc', pageSize: 2 },
    )
    assert.deepEqual(page1, {
      items: [{ id: '30' }, { id: '20' }],
      nextCursor: '20',
      hasMore: true,
    })
    assert.equal(urls[0], 'http://api.test/ships?status=eq.active&order=id.desc&limit=3')

    let page2 = await client.selectPage<{ id: string }>(
      'ships',
      { status: 'eq.active' },
      { cursorColumn: 'id', direction: 'desc', cursor: page1.nextCursor, pageSize: 2 },
    )
    assert.deepEqual(page2, {
      items: [{ id: '10' }],
      nextCursor: null,
      hasMore: false,
    })
    assert.equal(urls[1], 'http://api.test/ships?status=eq.active&order=id.desc&id=lt.20&limit=3')
  })

  it('selectPage supports ascending direction and rejects invalid cursorColumn', async () => {
    let urls: string[] = []
    let client = new PgrstClient({
      baseUrl: 'http://api.test',
      token: 't',
      fetch: (async (url: unknown) => {
        urls.push(String(url))
        return new Response('[]', { status: 200 })
      }) as typeof fetch,
    })

    await client.selectPage('ships', { order: 'created_at.desc' }, { cursorColumn: 'name', direction: 'asc', cursor: 'Atlas', pageSize: 10 })
    assert.equal(urls[0], 'http://api.test/ships?order=name.asc%2Cid.asc&name=gt.Atlas&limit=11')

    await assert.rejects(
      () => client.selectPage('ships', {}, { cursorColumn: 'id;drop' }),
      /Invalid cursor column identifier/,
    )
  })

  it('parseContentRangeTotal extracts exact totals and falls back cleanly', () => {
    assert.equal(parseContentRangeTotal('0-19/142', 20), 142)
    assert.equal(parseContentRangeTotal('*/0', 0), 0)
    assert.equal(parseContentRangeTotal('*/55', 0), 55)
    assert.equal(parseContentRangeTotal('0-19/*', 20), 20)
    assert.equal(parseContentRangeTotal(null, 7), 7)
  })

  it('selectWithCount sends Prefer: count=exact and parses Content-Range total', async () => {
    let seenHeaders: Record<string, string> = {}
    let seenUrl = ''
    let client = new PgrstClient({
      baseUrl: 'http://api.test',
      token: 't',
      fetch: (async (url: unknown, init?: RequestInit) => {
        seenUrl = String(url)
        seenHeaders = (init?.headers ?? {}) as Record<string, string>
        return new Response(JSON.stringify([{ id: '1' }, { id: '2' }]), {
          status: 200,
          headers: { 'Content-Range': '0-1/42' },
        })
      }) as typeof fetch,
    })

    let res = await client.selectWithCount<{ id: string }>('ships', {
      order: 'name.asc',
      limit: '2',
      offset: '0',
    })
    assert.equal(seenUrl, 'http://api.test/ships?order=name.asc&limit=2&offset=0')
    assert.equal(seenHeaders['Prefer'], 'count=exact')
    assert.deepEqual(res, { items: [{ id: '1' }, { id: '2' }], total: 42 })
  })

  it('selectWithCount handles 416 Range Not Satisfiable with empty items and exact total', async () => {
    let client = new PgrstClient({
      baseUrl: 'http://api.test',
      token: 't',
      fetch: (async () =>
        new Response('', {
          status: 416,
          headers: { 'Content-Range': '*/15' },
        })) as typeof fetch,
    })

    let res = await client.selectWithCount<{ id: string }>('ships', {
      limit: '20',
      offset: '100',
    })
    assert.deepEqual(res, { items: [], total: 15 })
  })
})
