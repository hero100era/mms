import assert from 'node:assert/strict'
import { describe, it } from 'remix/test'

import { createRolePool, withRole } from './role-pool.ts'

function withEnv(overrides: Record<string, string | undefined>, fn: () => void): void {
  let previous = new Map<string, string | undefined>()
  for (let [key, value] of Object.entries(overrides)) {
    previous.set(key, process.env[key])
    if (value === undefined) delete process.env[key]
    else process.env[key] = value
  }
  try {
    fn()
  } finally {
    for (let [key, value] of previous) {
      if (value === undefined) delete process.env[key]
      else process.env[key] = value
    }
  }
}

describe('withRole', () => {
  it('swaps only the username, keeping host, port, password and database', () => {
    let url = 'postgresql://postgres:s3cret@127.0.0.1:55432/mms_dev?sslmode=disable'
    let derived = withRole(url, 'audit_sealer')
    let parsed = new URL(derived)
    assert.equal(parsed.username, 'audit_sealer')
    assert.equal(parsed.password, 's3cret')
    assert.equal(parsed.hostname, '127.0.0.1')
    assert.equal(parsed.port, '55432')
    assert.equal(parsed.pathname, '/mms_dev')
    assert.equal(parsed.searchParams.get('sslmode'), 'disable')

    // Empty password uses PGPASSWORD when configured and never falls back to a hardcoded password
    withEnv(
      {
        AUDIT_SEALER_DATABASE_URL: undefined,
        MMS_SEALER_DATABASE_URL: undefined,
        MMS_DEV_ROLE_PASSWORD: undefined,
        PGPASSWORD: 'env-test-pass',
      },
      () => {
        let urlNoPass = 'postgresql://postgres@127.0.0.1:55432/mms_dev?sslmode=disable'
        let derivedFromEnv = withRole(urlNoPass, 'audit_sealer')
        let parsedFromEnv = new URL(derivedFromEnv)
        assert.equal(parsedFromEnv.username, 'audit_sealer')
        assert.equal(parsedFromEnv.password, process.env.NODE_ENV !== 'production' ? 'env-test-pass' : '')
      },
    )
  })

  it('resolves LOCAL_AUTHENTICATOR_PASSWORD and MMS_DEV_ROLE_PASSWORD outside production', () => {
    withEnv(
      {
        PGRST_DB_URI: undefined,
        MIGRATOR_DATABASE_URL: undefined,
        WORKER_DATABASE_URL: undefined,
        MMS_WORKER_DATABASE_URL: undefined,
        NODE_ENV: 'test',
        APP_ENV: 'test',
        LOCAL_AUTHENTICATOR_PASSWORD: 'auth-pass',
        MMS_DEV_ROLE_PASSWORD: 'dev-role-pass',
      },
      () => {
        let urlNoPass = 'postgresql://postgres@127.0.0.1:5432/mms_acceptance'
        assert.equal(new URL(withRole(urlNoPass, 'authenticator')).password, 'auth-pass')
        assert.equal(new URL(withRole(urlNoPass, 'migrator')).password, 'dev-role-pass')
        assert.equal(new URL(withRole(urlNoPass, 'worker')).password, 'dev-role-pass')

        process.env.APP_ENV = 'production'
        assert.equal(new URL(withRole(urlNoPass, 'authenticator')).password, '')
        assert.equal(new URL(withRole(urlNoPass, 'migrator')).password, '')
        assert.equal(new URL(withRole(urlNoPass, 'worker')).password, '')
      },
    )
  })

  it('returns an unparseable URL unchanged rather than hiding a config error', () => {
    assert.equal(withRole('not a url', 'worker'), 'not a url')
  })
})

describe('createRolePool', () => {
  it('resolves the URL once, lazily, and hands out one stable pool', async () => {
    let resolutions = 0
    let pool = createRolePool(() => {
      resolutions++
      return 'postgresql://worker@127.0.0.1:55432/mms_dev'
    }, 3)

    assert.equal(resolutions, 0, 'must not connect/read config at import time')
    let first = pool.get()
    assert.equal(resolutions, 1)
    assert.equal(pool.get(), first, 'pool must be shared across call sites')
    assert.equal(first.options.max, 3)
    assert.equal(first.options.allowExitOnIdle, process.env.NODE_ENV === 'test')

    await pool.close()
    let second = pool.get()
    assert.notEqual(second, first, 'close() must allow a fresh pool')
    assert.equal(resolutions, 2)
    await pool.close()
  })

  it('sets allowExitOnIdle only when NODE_ENV is test', async () => {
    let orig = process.env.NODE_ENV
    try {
      process.env.NODE_ENV = 'production'
      let prodPool = createRolePool(() => 'postgresql://worker@127.0.0.1:55432/mms_dev', 1)
      assert.equal(prodPool.get().options.allowExitOnIdle, false)
      await prodPool.close()

      process.env.NODE_ENV = 'test'
      let testPool = createRolePool(() => 'postgresql://worker@127.0.0.1:55432/mms_dev', 1)
      assert.equal(testPool.get().options.allowExitOnIdle, true)
      await testPool.close()
    } finally {
      if (orig === undefined) delete process.env.NODE_ENV
      else process.env.NODE_ENV = orig
    }
  })
})
