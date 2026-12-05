import assert from 'node:assert/strict'
import { describe, it } from 'remix/test'

import { isProductionEnv } from './env.ts'

describe('isProductionEnv', () => {
  it('returns false when neither environment marker is production', () => {
    assert.equal(isProductionEnv({}), false)
    assert.equal(isProductionEnv({ APP_ENV: 'local', NODE_ENV: 'development' }), false)
  })

  it('recognises a production APP_ENV case-insensitively with whitespace', () => {
    assert.equal(isProductionEnv({ APP_ENV: ' production ' }), true)
    assert.equal(isProductionEnv({ APP_ENV: 'PRODUCTION', NODE_ENV: 'test' }), true)
  })

  it('recognises a production NODE_ENV case-insensitively with whitespace', () => {
    assert.equal(isProductionEnv({ NODE_ENV: ' production ' }), true)
    assert.equal(isProductionEnv({ APP_ENV: 'test', NODE_ENV: 'Production' }), true)
  })

  it('does not treat substrings or unknown values as production', () => {
    assert.equal(isProductionEnv({ APP_ENV: 'production-preview' }), false)
    assert.equal(isProductionEnv({ NODE_ENV: 'production-like' }), false)
  })
})
