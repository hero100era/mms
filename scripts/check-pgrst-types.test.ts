import assert from 'node:assert/strict'
import { describe, it } from 'node:test'

import {
  isPgTypeCompatibleWithTsType,
  validateCatalog,
  type DbCatalog,
} from './check-pgrst-types.ts'

const EMPTY_VIEWS = `export interface ApiViews {}`

describe('check-pgrst-types RPC type, overload, and default-parameter validation (F-09)', () => {
  it('matches compatible PostgreSQL and TypeScript parameter types and rejects mismatches', () => {
    assert.equal(isPgTypeCompatibleWithTsType('uuid', 'string | null'), true)
    assert.equal(isPgTypeCompatibleWithTsType('integer', 'number | null'), true)
    assert.equal(isPgTypeCompatibleWithTsType('bigint', 'number | string | null'), true)
    assert.equal(isPgTypeCompatibleWithTsType('boolean', 'boolean | null'), true)
    assert.equal(isPgTypeCompatibleWithTsType('text[]', 'string[] | null'), true)
    assert.equal(isPgTypeCompatibleWithTsType('jsonb', 'Record<string, unknown> | null'), true)

    assert.equal(isPgTypeCompatibleWithTsType('boolean', 'string'), false)
    assert.equal(isPgTypeCompatibleWithTsType('integer', 'boolean'), false)
    assert.equal(isPgTypeCompatibleWithTsType('uuid', 'number'), false)
    assert.equal(isPgTypeCompatibleWithTsType('text[]', 'string'), false)
    assert.equal(isPgTypeCompatibleWithTsType('integer[]', 'string[]'), false)
  })

  it('validates all DB overloads rather than passing when only one overload matches', () => {
    let catalog: DbCatalog = {
      views: {},
      rpcs: {
        overloaded_rpc: [
          {
            params: [
              { name: 'p_id', pgType: 'uuid', required: true },
              { name: 'p_flag', pgType: 'boolean', required: false },
            ],
          },
          {
            params: [
              { name: 'p_id', pgType: 'uuid', required: true },
              { name: 'p_mode', pgType: 'text', required: true },
            ],
          },
        ],
      },
    }

    // Missing required parameter p_mode from overload #2 must fail
    let missingSecondOverload = `
      export interface ApiRpcs {
        overloaded_rpc: {
          args: {
            p_id: string
            p_flag?: boolean | null
          }
          result: void
        }
      }
    `
    let res1 = validateCatalog(catalog, EMPTY_VIEWS, missingSecondOverload, {})
    assert.ok(
      res1.errors.some((e) => e.includes('overload #2') && e.includes("missing required DB parameter 'p_mode'")),
      `expected overload #2 error, got: ${res1.errors.join('; ')}`,
    )

    // Type mismatch on overload #1 must fail even if all param names are present
    let wrongType = `
      export interface ApiRpcs {
        overloaded_rpc: {
          args: {
            p_id: string
            p_flag?: string | null
            p_mode?: string | null
          }
          result: void
        }
      }
    `
    let res2 = validateCatalog(catalog, EMPTY_VIEWS, wrongType, {})
    assert.ok(
      res2.errors.some((e) => e.includes("arg 'p_flag'") && e.includes('incompatible type')),
      `expected type mismatch error, got: ${res2.errors.join('; ')}`,
    )
  })

  it('distinguishes reviewed optional DB omissions from unreviewed drift', () => {
    let catalog: DbCatalog = {
      views: {},
      rpcs: {
        my_rpc: [
          {
            params: [
              { name: 'p_id', pgType: 'uuid', required: true },
              { name: 'p_user_id', pgType: 'uuid', required: false },
            ],
          },
        ],
      },
    }
    let rpcsSource = `
      export interface ApiRpcs {
        my_rpc: {
          args: {
            p_id: string
          }
          result: void
        }
      }
    `

    // Unreviewed omission fails
    let unreviewed = validateCatalog(catalog, EMPTY_VIEWS, rpcsSource, {})
    assert.ok(
      unreviewed.errors.some((e) => e.includes("omits optional DB parameter 'p_user_id'")),
      `expected unreviewed omission error, got: ${unreviewed.errors.join('; ')}`,
    )

    // Reviewed omission passes cleanly
    let reviewed = validateCatalog(catalog, EMPTY_VIEWS, rpcsSource, { my_rpc: ['p_user_id'] })
    assert.deepEqual(reviewed.errors, [])
  })

  it('F-18: flags DB api.* RPCs that are missing from TypeScript ApiRpcs (reverse validation)', () => {
    let catalog: DbCatalog = {
      views: {},
      rpcs: {
        documented_rpc: [{ params: [{ name: 'p_id', pgType: 'uuid', required: true }] }],
        undocumented_db_rpc: [{ params: [{ name: 'p_code', pgType: 'text', required: true }] }],
      },
    }
    let rpcsSource = `
      export interface ApiRpcs {
        documented_rpc: {
          args: { p_id: string }
          result: void
        }
      }
    `
    let res = validateCatalog(catalog, EMPTY_VIEWS, rpcsSource, {})
    assert.ok(
      res.errors.some((e) => e.includes('RPC api.undocumented_db_rpc exists in DB but is missing from ApiRpcs')),
      `expected reverse DB->TS RPC error, got: ${res.errors.join('; ')}`,
    )
  })
})
