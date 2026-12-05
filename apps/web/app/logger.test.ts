import * as assert from 'remix/assert'
import { describe, it } from 'remix/test'

import { log, logError } from './logger.ts'

describe('structured logger', () => {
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
})
