import assert from 'node:assert/strict'
import { describe, it } from 'remix/test'

import { daysBetween, formatDate, formatDateTime } from './date.ts'
import { statusTone } from './status.ts'

describe('lib/format/date (P1-T4)', () => {
  it('formatDate normalises ISO dates/timestamps and returns fallback for empty values', () => {
    assert.equal(formatDate('2026-12-23T14:30:00Z'), '2026-12-23')
    assert.equal(formatDate('2026-12-23'), '2026-12-23')
    assert.equal(formatDate(null), '—')
    assert.equal(formatDate(undefined), '—')
    assert.equal(formatDate('', '-'), '-')
  })

  it('formatDateTime formats UTC and named timeZones', () => {
    assert.equal(formatDateTime('2026-12-23T08:05:00Z'), '2026-12-23 08:05 UTC')
    assert.equal(formatDateTime('2026-12-23T08:05:00Z', { timeZone: 'Asia/Singapore' }), '2026-12-23 16:05 Asia/Singapore')
    assert.equal(formatDateTime(null), '—')
  })

  it('daysBetween computes pure calendar day deltas across leap years', () => {
    assert.equal(daysBetween('2026-12-01', '2026-12-10'), 9)
    assert.equal(daysBetween('2026-12-10', '2026-12-01'), -9)
    assert.equal(daysBetween('2024-02-28', '2024-03-01'), 2)
    assert.equal(daysBetween('2026-02-28', '2026-03-01'), 1)
    assert.equal(daysBetween('2026-12-31', '2027-01-01'), 1)
    assert.ok(Number.isNaN(daysBetween('2026-02-31', '2026-03-01')))
    assert.ok(Number.isNaN(daysBetween('2026-13-01', '2026-12-01')))
    assert.ok(Number.isNaN(daysBetween('not-a-date', '2026-03-01')))
  })
})

describe('lib/format/status (P1-T4)', () => {
  it('matches flag-delegations, flag-operations, and ship-notations status mappings', () => {
    assert.equal(statusTone('active'), 'ok')
    assert.equal(statusTone('AUTHORIZED'), 'ok')
    assert.equal(statusTone('party'), 'ok')
    assert.equal(statusTone('pending_review'), 'warn')
    assert.equal(statusTone('APPROVAL_REQUIRED'), 'warn')
    assert.equal(statusTone('suspended'), 'danger')
    assert.equal(statusTone('suspended', { suspendedAsWarn: true }), 'warn')
    assert.equal(statusTone('suspended_by_class'), 'warn')
    assert.equal(statusTone('requested'), 'info')
    assert.equal(statusTone('draft'), 'muted')
    assert.equal(statusTone(null), 'muted')
  })
})
