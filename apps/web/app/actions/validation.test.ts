import { parseOptionalIsoDateTime } from './jobs/report/shared.ts'
import assert from 'node:assert/strict'
import { describe, it } from 'remix/test'

import {
  ensureText,
  optionalInteger,
  validateEmail,
  validateEmailList,
  validateEnum,
  validateFilename,
  validateInteger,
  validateOptionalString,
  validateOptionalUuid,
  validatePagination,
  validateReason,
  validateUuid,
  parseLocalDateTimeWithOffset,
  ValidationError,
} from './validation.ts'

describe('R4.1: Shared validation layer', () => {
  it('validates and canonicalizes canonical UUIDs', () => {
    let raw = '  A0000000-0000-0000-0000-000000000001  '
    assert.equal(validateUuid(raw), 'a0000000-0000-0000-0000-000000000001')
    assert.throws(() => validateUuid('not-a-uuid'), ValidationError)
    assert.throws(() => validateUuid(''), ValidationError)
  })

  it('handles optional UUIDs correctly', () => {
    assert.equal(validateOptionalUuid(null), null)
    assert.equal(validateOptionalUuid('   '), null)
    assert.equal(
      validateOptionalUuid('b0000000-0000-0000-0000-000000000002'),
      'b0000000-0000-0000-0000-000000000002',
    )
    assert.throws(() => validateOptionalUuid('bad'), ValidationError)
  })

  it('normalizes and validates emails', () => {
    assert.equal(validateEmail('  USER@Domain.COM '), 'user@domain.com')
    assert.throws(() => validateEmail('not-an-email'), ValidationError)
    assert.throws(() => validateEmail(''), ValidationError)
  })

  it('parses and validates semicolon- or comma-separated additional email lists', () => {
    assert.deepEqual(validateEmailList(undefined), [])
    assert.deepEqual(validateEmailList('   '), [])
    assert.deepEqual(
      validateEmailList(' Ops@Acme.com ; super@fleet.org, ops@acme.com; '),
      ['ops@acme.com', 'super@fleet.org'],
    )
    assert.deepEqual(
      validateEmailList('a@example.com,b@example.com;c@example.com'),
      ['a@example.com', 'b@example.com', 'c@example.com'],
    )
    assert.throws(() => validateEmailList(';;; , '), ValidationError)
    assert.throws(() => validateEmailList('ok@example.com; not-an-email'), ValidationError)
    assert.throws(() => validateEmailList(new Blob(['a@b.com'])), ValidationError)
    let twentyOne = Array.from({ length: 21 }, (_, i) => `u${i}@example.com`).join('; ')
    assert.throws(() => validateEmailList(twentyOne), ValidationError)
  })

  it('rejects File objects flowing into text fields', () => {
    let mockFile = new Blob(['content'])
    assert.throws(() => ensureText(mockFile, 'test_field'), (err: any) => {
      assert.ok(err instanceof ValidationError)
      assert.match(err.fields.test_field, /must be a text value, not a file/)
      return true
    })
  })

  it('enforces reason length bounds', () => {
    assert.equal(validateReason('Valid reason here'), 'Valid reason here')
    assert.throws(() => validateReason('ab'), ValidationError) // too short
    assert.throws(() => validateReason('   '), ValidationError) // empty after trim
    assert.throws(() => validateReason('x'.repeat(501)), ValidationError) // exceeds 500
  })

  it('validates enums strictly', () => {
    let allowed = ['global', 'unit'] as const
    assert.equal(validateEnum('global', allowed), 'global')
    assert.throws(() => validateEnum('invalid_scope', allowed), ValidationError)
  })

  it('clamps and validates pagination parameters', () => {
    let { limit, offset } = validatePagination('50', '10')
    assert.equal(limit, 50)
    assert.equal(offset, 10)

    let defaults = validatePagination(undefined, undefined)
    assert.equal(defaults.limit, 20)
    assert.equal(defaults.offset, 0)

    // Clamps to maxLimit
    assert.throws(() => validatePagination('150', '0', 100), ValidationError)
    assert.throws(() => validatePagination('-1', '0'), ValidationError)

    let form = new FormData()
    assert.equal(optionalInteger(form, 'count'), null)
    assert.equal(optionalInteger(form, 'count', { defaultValue: 5 }), 5)
    assert.throws(() => validateInteger(new Blob(['x']), 'count'), ValidationError)
  })

  it('validates filenames rejecting path traversal', () => {
    assert.equal(validateFilename('safe-file.pdf'), 'safe-file.pdf')
    assert.throws(() => validateFilename('../evil.txt'), ValidationError)
    assert.throws(() => validateFilename('dir/file.txt'), ValidationError)
    assert.throws(() => validateFilename('dir\\file.txt'), ValidationError)
  })

  it('converts local datetime with UTC+8 (+480) offset to UTC while preserving localDate (P2-T1)', () => {
    let parsed = parseLocalDateTimeWithOffset('2027-02-02T09:00', 480, 'attended_from')
    assert.equal(parsed.isoUtc, '2027-02-02T01:00:00.000Z')
    assert.equal(parsed.localDate, '2027-02-02')
  })
})

describe('§3.4: issued_onboard_at local-time offset preservation', () => {
  it('converts bare local timestamps using utc_offset_minutes and falls back to UTC when omitted', () => {
    // UTC+8 (Singapore/Shanghai) at 23:30 local -> 15:30Z same day
    assert.equal(parseOptionalIsoDateTime('2026-12-25T23:30', 480), '2026-12-25T15:30:00.000Z')
    // UTC-5 (New York) at 21:00 local -> 02:00Z next day
    assert.equal(parseOptionalIsoDateTime('2026-12-25T21:00', -300), '2026-12-26T02:00:00.000Z')
    // Explicit offset in string is preserved
    assert.equal(parseOptionalIsoDateTime('2026-12-25T23:30+08:00', null), '2026-12-25T15:30:00.000Z')
    // Omitted offset falls back cleanly to UTC
    assert.equal(parseOptionalIsoDateTime('2026-12-10T10:00', null), '2026-12-10T10:00:00.000Z')
    assert.equal(parseOptionalIsoDateTime(null, 480), null)
  })
})
