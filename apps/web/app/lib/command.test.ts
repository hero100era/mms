import assert from 'node:assert/strict'
import { describe, it } from 'remix/test'

import { defineCommand } from './command.ts'
import { ValidationError } from '../actions/validation.ts'
import { AuthKey, PgrstKey, type AnyRequestContext } from '../actions/context.ts'

function makeContext(opts: {
  role?: string
  form?: Record<string, string>
  accept?: string
  client?: { rpc: (fn: string, args: unknown) => Promise<unknown> }
}): AnyRequestContext {
  let fd = new FormData()
  for (let [k, v] of Object.entries(opts.form ?? {})) {
    fd.set(k, v)
  }
  let headers = new Headers()
  if (opts.accept) headers.set('accept', opts.accept)
  let request = new Request('http://localhost/test', { method: 'POST', headers })
  let store = new Map<unknown, unknown>()
  store.set(FormData, fd)
  if (opts.client) store.set(PgrstKey, opts.client)
  if (opts.role) {
    store.set(AuthKey, {
      userId: '00000000-0000-0000-0000-000000000001',
      sessionId: '00000000-0000-0000-0000-000000000002',
      userKind: 'internal',
      activeRole: opts.role,
      authMethod: 'pwd',
    })
  }
  return {
    request,
    params: {},
    get(key: unknown) {
      if (key === FormData) return Promise.resolve(fd)
      return store.get(key)
    },
  } as unknown as AnyRequestContext
}

describe('defineCommand (P1-T1)', () => {
  it('throws at definition time if neither or both roles/capability are provided', () => {
    assert.throws(() =>
      defineCommand({
        parse: () => ({}),
        run: async () => null,
        successHref: () => '/ok',
        failureMessage: 'fail',
      }),
    )
    assert.throws(() =>
      defineCommand({
        roles: ['int_manager'],
        capability: 'job.write',
        parse: () => ({}),
        run: async () => null,
        successHref: () => '/ok',
        failureMessage: 'fail',
      }),
    )
  })

  it('denies unauthorized role with 403', async () => {
    let cmd = defineCommand({
      roles: ['int_manager'],
      parse: () => ({}),
      run: async () => ({ id: '1' }),
      successHref: () => '/ok',
      failureMessage: 'Failed',
    })
    let ctx = makeContext({ role: 'int_viewer', client: { rpc: async () => null } })
    await assert.rejects(
      () => cmd(ctx),
      (err: unknown) => err instanceof Response && err.status === 403,
    )
  })

  it('handles ValidationError via HTML redirect and JSON RFC 9457 422', async () => {
    let cmd = defineCommand({
      capability: 'job.write',
      parse: (form) => {
        if (!form.get('name')) throw new ValidationError({ name: 'Name is required' })
        return { name: String(form.get('name')) }
      },
      run: async () => ({ id: 'abc' }),
      successHref: () => '/items',
      failureHref: () => '/items/new',
      failureMessage: 'Failed',
    })

    let htmlRes = await cmd(makeContext({ role: 'int_manager', form: {}, client: { rpc: async () => null } }))
    assert.equal(htmlRes.status, 302)
    assert.equal(htmlRes.headers.get('location'), '/items/new?error=Name%20is%20required')

    let jsonRes = await cmd(
      makeContext({ role: 'int_manager', form: {}, accept: 'application/json', client: { rpc: async () => null } }),
    )
    assert.equal(jsonRes.status, 422)
    assert.match(jsonRes.headers.get('content-type') ?? '', /application\/problem\+json/)
  })

  it('maps RPC SQLSTATE error via mutationProtocolResponse for JSON and redirects for HTML', async () => {
    let conflictErr = Object.assign(new Error('duplicate'), { code: '23505' })
    let cmd = defineCommand({
      roles: ['int_manager'],
      parse: () => ({ ok: true }),
      run: async () => {
        throw conflictErr
      },
      successHref: () => '/items',
      failureMessage: 'Could not save',
    })

    let jsonRes = await cmd(
      makeContext({ role: 'int_manager', accept: 'application/json', client: { rpc: async () => null } }),
    )
    assert.equal(jsonRes.status, 409)

    let htmlRes = await cmd(makeContext({ role: 'int_manager', client: { rpc: async () => null } }))
    assert.equal(htmlRes.status, 302)
    assert.equal(htmlRes.headers.get('location'), '/items?error=Could%20not%20save')
  })

  it('redirects on HTML success, honours safe return_to, ignores unsafe return_to, and returns JSON for API callers', async () => {
    let cmd = defineCommand({
      roles: ['int_manager'],
      parse: () => ({ x: 1 }),
      run: async () => ({ id: 'item-42' }),
      successHref: () => '/default',
      successMessage: 'Saved',
      failureMessage: 'Failed',
    })

    let okSafe = await cmd(
      makeContext({ role: 'int_manager', form: { return_to: '/custom?tab=1' }, client: { rpc: async () => null } }),
    )
    assert.equal(okSafe.status, 302)
    assert.equal(okSafe.headers.get('location'), '/custom?tab=1&message=Saved')

    let okUnsafe = await cmd(
      makeContext({ role: 'int_manager', form: { return_to: 'https://evil.example/x' }, client: { rpc: async () => null } }),
    )
    assert.equal(okUnsafe.status, 302)
    assert.equal(okUnsafe.headers.get('location'), '/default?message=Saved')

    let okJson = await cmd(
      makeContext({ role: 'int_manager', accept: 'application/json', client: { rpc: async () => null } }),
    )
    assert.equal(okJson.status, 200)
    assert.equal(okJson.headers.get('cache-control'), 'no-store')
    assert.deepEqual(await okJson.json(), { id: 'item-42', message: 'Saved' })
  })
})
