import assert from 'node:assert/strict'
import { describe, it } from 'remix/test'
import { RequestContext } from 'remix/router'

import { formatDegradedBanner, softLoad } from './soft-load.ts'
import {
  parseIsoCurrency,
  parseLocalDateTimeWithOffset,
  parseMoneyAmount,
  parseUtcDateTime,
  ValidationError,
} from './validation.ts'

describe('E-2: softLoad degraded state helper', () => {
  it('returns loaded data without degradation on success', async () => {
    let ctx = new RequestContext(new Request('http://localhost/test'))
    let res = await softLoad(ctx, 'survey catalog', async () => ['A', 'B'], [])
    assert.deepEqual(res, { data: ['A', 'B'], degraded: false })
    assert.equal(formatDegradedBanner([res]), undefined)
  })

  it('falls back and reports degraded label on error', async () => {
    let ctx = new RequestContext(new Request('http://localhost/test'))
    let res = await softLoad(
      ctx,
      'certificate types',
      async () => {
        throw new Error('db timeout')
      },
      [] as string[],
    )
    assert.equal(res.degraded, true)
    assert.deepEqual(res.data, [])
    let banner = formatDegradedBanner([res])
    assert.ok(banner?.includes('certificate types'))
  })
})

describe('C-1 / C-7 / M-2: UTC, local attendance offset, and money validation', () => {
  it('parses bare datetime-local strings as UTC', () => {
    assert.equal(parseUtcDateTime('2026-06-15T14:30', 'eta'), '2026-06-15T14:30:00.000Z')
    assert.throws(() => parseUtcDateTime('not-a-date', 'eta'), ValidationError)
  })

  it('preserves surveyor local calendar date when converting with UTC offset (C-1)', () => {
    // 2026-06-15 01:30 at UTC+8 (Shanghai/Singapore) is 2026-06-14T17:30:00Z in UTC,
    // but the surveyor's local completion date MUST remain 2026-06-15!
    let parsed = parseLocalDateTimeWithOffset('2026-06-15T01:30', 480, 'attended_to')
    assert.equal(parsed.localDate, '2026-06-15')
    assert.equal(parsed.isoUtc, '2026-06-14T17:30:00.000Z')
  })

  it('validates exact decimal money amounts and ISO-4217 currencies (C-7)', () => {
    assert.equal(parseMoneyAmount('1250.50'), '1250.50')
    assert.equal(parseMoneyAmount('0'), '0')
    assert.throws(() => parseMoneyAmount('-10.00'), ValidationError)
    assert.throws(() => parseMoneyAmount('12.345'), ValidationError)
    assert.throws(() => parseMoneyAmount('1e5'), ValidationError)

    assert.equal(parseIsoCurrency('sgd'), 'SGD')
    assert.equal(parseIsoCurrency(''), 'USD')
    assert.throws(() => parseIsoCurrency('US'), ValidationError)
    assert.throws(() => parseIsoCurrency('123'), ValidationError)
  })
})
