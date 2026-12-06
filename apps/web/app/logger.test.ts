import * as assert from 'remix/assert'
import { after, before, describe, it } from 'remix/test'

import { formatPrettyLog, log, logError } from './logger.ts'

describe('structured logger', () => {
  let prevLogLevel: string | undefined

  before(() => {
    prevLogLevel = process.env.MMS_LOG_LEVEL
    delete process.env.MMS_LOG_LEVEL
  })

  after(() => {
    if (prevLogLevel === undefined) delete process.env.MMS_LOG_LEVEL
    else process.env.MMS_LOG_LEVEL = prevLogLevel
  })

  it('writes JSON-formatted error entries with stable event fields', () => {
    let original = console.error
    let captured = ''
    console.error = (line?: unknown) => {
      captured = String(line ?? '')
    }
    try {
      logError('test_error', new Error('boom'), { requestId: 'req-123' })
      let entry = JSON.parse(captured)
      assert.equal(entry.level, 'error')
      assert.equal(entry.event, 'test_error')
      assert.equal(entry.requestId, 'req-123')
      assert.equal(entry.errorName, 'Error')
      assert.equal(entry.errorMessage, 'boom')
      assert.equal(typeof entry.timestamp, 'string')
    } finally {
      console.error = original
    }
  })

  it('serializes nested error causes, codes, and AggregateError inner errors', () => {
    let original = console.error
    let captured = ''
    console.error = (line?: unknown) => {
      captured = String(line ?? '')
    }
    try {
      let connErr = Object.assign(new Error('connect ECONNREFUSED 127.0.0.1:3001'), {
        code: 'ECONNREFUSED',
        address: '127.0.0.1',
        port: 3001,
      })
      let aggErr = new AggregateError([connErr], 'connect failed')
      let fetchErr = new TypeError('fetch failed', { cause: aggErr })

      logError('unhandled_request_error', fetchErr, { pathname: '/ships' })
      let entry = JSON.parse(captured)
      assert.equal(entry.errorName, 'TypeError')
      assert.equal(entry.errorMessage, 'fetch failed')
      assert.equal(entry.errorCause.name, 'AggregateError')
      assert.equal(entry.errorCause.errors[0].code, 'ECONNREFUSED')
      assert.equal(entry.errorCause.errors[0].address, '127.0.0.1')
      assert.equal(entry.errorCause.errors[0].port, 3001)
    } finally {
      console.error = original
    }
  })

  it('handles circular error causes, BigInt, and circular log fields without throwing', () => {
    let original = console.error
    let captured = ''
    console.error = (line?: unknown) => {
      captured = String(line ?? '')
    }
    try {
      let a = new Error('outer') as Error & { cause?: unknown }
      let b = new Error('inner', { cause: a })
      a.cause = b
      let circularField: Record<string, unknown> = { count: 42n }
      circularField.self = circularField

      logError('circular_test', a, { extra: circularField })
      let entry = JSON.parse(captured)
      assert.equal(entry.errorMessage, 'outer')
      assert.equal(entry.errorCause.message, 'inner')
      assert.match(entry.errorCause.cause, /^\[Circular Error:/)
      assert.equal(entry.extra.count, '42')
      assert.equal(entry.extra.self, '[Circular]')
    } finally {
      console.error = original
    }
  })

  it('writes JSON-formatted warning entries', () => {
    let original = console.warn
    let captured = ''
    console.warn = (line?: unknown) => {
      captured = String(line ?? '')
    }
    try {
      log('warn', 'test_warning', { jobId: 'job-123' })
      let entry = JSON.parse(captured)
      assert.equal(entry.level, 'warn')
      assert.equal(entry.event, 'test_warning')
      assert.equal(entry.jobId, 'job-123')
    } finally {
      console.warn = original
    }
  })

  it('formats readable multi-line output with cause details for dev terminals', () => {
    let formatted = formatPrettyLog({
      timestamp: '2026-12-06T01:17:29.085Z',
      level: 'error',
      event: 'unhandled_request_error',
      method: 'GET',
      pathname: '/ships',
      errorName: 'TypeError',
      errorMessage: 'fetch failed',
      errorStack: 'TypeError: fetch failed',
      errorCause: {
        name: 'Error',
        message: 'connect ECONNREFUSED 127.0.0.1:3001',
        code: 'ECONNREFUSED',
        address: '127.0.0.1',
        port: 3001,
      },
    })
    assert.match(formatted, /^\[01:17:29\] ERROR unhandled_request_error/)
    assert.match(formatted, /pathname=\/ships/)
    assert.match(formatted, /Caused by: Error: connect ECONNREFUSED 127\.0\.0\.1:3001 \(code=ECONNREFUSED target=127\.0\.0\.1:3001\)/)
  })

  it('suppresses output when MMS_LOG_LEVEL=silent in test mode, but never in production', () => {
    let originalInfo = console.info
    let originalNodeEnv = process.env.NODE_ENV
    let lines: string[] = []
    console.info = (line?: unknown) => {
      lines.push(String(line ?? ''))
    }
    try {
      process.env.NODE_ENV = 'test'
      process.env.MMS_LOG_LEVEL = 'silent'
      log('info', 'suppressed_in_test')
      assert.equal(lines.length, 0)

      process.env.NODE_ENV = 'production'
      log('info', 'never_suppressed_in_production')
      assert.equal(lines.length, 1)
    } finally {
      console.info = originalInfo
      if (originalNodeEnv === undefined) delete process.env.NODE_ENV
      else process.env.NODE_ENV = originalNodeEnv
      delete process.env.MMS_LOG_LEVEL
    }
  })
})
