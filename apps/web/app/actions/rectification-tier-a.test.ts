import assert from 'node:assert/strict'
import * as net from 'node:net'
import { describe, it } from 'node:test'

import { clearTokenSignerCaches, signAccessToken } from '../auth/token-signer.ts'
import { renderOnboardStatementHtml } from '../jobs/report-renderer.ts'
import { ClamAvScannerClient } from '../storage/clamav-scanner.ts'
import { isStepUpValid } from './utils.ts'
import { requireRowVersion, validateInteger, ValidationError } from './validation.ts'

describe('Rectification Tier A web/runtime unit tests', () => {
  it('C-02/E-05: validateInteger rejects trailing garbage, floats, and unsafe integers', () => {
    assert.equal(validateInteger('42', 'count'), 42)
    assert.throws(() => validateInteger('42abc', 'count'), ValidationError)
    assert.throws(() => validateInteger('1.5', 'count'), ValidationError)
    assert.throws(() => validateInteger('99999999999999999999', 'count'), ValidationError)
  })

  it('C-02: requireRowVersion requires a positive strict integer in FormData', () => {
    let okForm = new FormData()
    okForm.set('row_version', '3')
    assert.equal(requireRowVersion(okForm), 3)

    let emptyForm = new FormData()
    assert.throws(() => requireRowVersion(emptyForm), ValidationError)

    let badForm = new FormData()
    badForm.set('row_version', '2abc')
    assert.throws(() => requireRowVersion(badForm), ValidationError)

    let zeroForm = new FormData()
    zeroForm.set('row_version', '0')
    assert.throws(() => requireRowVersion(zeroForm), ValidationError)
  })

  it('S-07: token-signer refuses relative MMS_JWT_PRIVATE_KEY_FILE in production', () => {
    let prevAppEnv = process.env.APP_ENV
    let prevInline = process.env.MMS_JWT_PRIVATE_KEY
    let prevFile = process.env.MMS_JWT_PRIVATE_KEY_FILE
    try {
      process.env.APP_ENV = 'production'
      delete process.env.MMS_JWT_PRIVATE_KEY
      process.env.MMS_JWT_PRIVATE_KEY_FILE = 'relative/dev-key.pem'
      clearTokenSignerCaches()
      assert.throws(
        () =>
          signAccessToken({
            userId: '00000000-0000-4000-8000-000000000001',
            role: 'int_viewer',
            sessionId: 'sess-1',
            authMethod: 'entra',
          }),
        /must be an absolute path in production/,
      )
    } finally {
      if (prevAppEnv === undefined) delete process.env.APP_ENV
      else process.env.APP_ENV = prevAppEnv
      if (prevInline === undefined) delete process.env.MMS_JWT_PRIVATE_KEY
      else process.env.MMS_JWT_PRIVATE_KEY = prevInline
      if (prevFile === undefined) delete process.env.MMS_JWT_PRIVATE_KEY_FILE
      else process.env.MMS_JWT_PRIVATE_KEY_FILE = prevFile
      clearTokenSignerCaches()
    }
  })

  it('S-08: isStepUpValid ignores x-test-clock when APP_ENV=production even if NODE_ENV=test', () => {
    let prevAppEnv = process.env.APP_ENV
    let prevNodeEnv = process.env.NODE_ENV
    try {
      process.env.APP_ENV = 'production'
      process.env.NODE_ENV = 'test'
      let stale = new Date(Date.now() - 20 * 60 * 1000).toISOString()
      let req = new Request('https://mms.invalid/test', {
        headers: { 'x-test-clock': stale },
      })
      let valid = isStepUpValid(
        {
          userId: '00000000-0000-4000-8000-000000000001',
          kind: 'internal',
          activeRole: 'int_manager',
          authMethod: 'entra',
          authTime: stale,
          assignableRoles: ['int_manager'],
        },
        { request: req },
      )
      assert.equal(valid, false)
    } finally {
      if (prevAppEnv === undefined) delete process.env.APP_ENV
      else process.env.APP_ENV = prevAppEnv
      if (prevNodeEnv === undefined) delete process.env.NODE_ENV
      else process.env.NODE_ENV = prevNodeEnv
    }
  })

  it('RR-01: renderOnboardStatementHtml only renders items with issuedOnboardAt and does not default status to A', () => {
    let html = renderOnboardStatementHtml({
      report: {
        id: 'rep-1',
        jobId: 'job-1',
        workflowTypeCode: 'SURVEY',
        workflowTypeName: 'Annual Survey',
        revisionNo: 1,
        status: 'draft',
        releasedAt: null,
        amendmentReasonCode: null,
        amendmentReasonText: null,
        preparedByName: 'Lead Surveyor',
      } as any,
      job: {
        id: 'job-1',
        shipName: 'MV TEST ALPHA',
        shipImoNumber: '9000001',
        leadUserName: 'Lead Surveyor',
        reviewerUserName: 'Reviewer',
      } as any,
      revisions: [],
      completeness: { ready: false, issues: [] } as any,
      events: [],
      reviews: [],
      content: {
        surveyLines: [],
        checklistEntries: [],
        attendance: [],
        findings: [
          {
            findingType: 'CC',
            subject: 'Office-only finding',
            body: 'Not issued onboard',
            isPrivate: false,
            status: null,
            dueDate: null,
            issuedOnboardAt: null,
          },
        ],
        publicFindings: [
          {
            findingType: 'CC',
            subject: 'Office-only finding',
            body: 'Not issued onboard',
            isPrivate: false,
            status: null,
            dueDate: null,
            issuedOnboardAt: null,
          },
        ],
        certificateLines: [
          {
            certificateNo: 'CERT-999',
            actionCode: 'I',
            certCode: 'CL',
            description: 'Not issued onboard',
            validityType: 'FT',
            category: 'CL',
            expiryDate: '2030-01-01',
            extendedDate: null,
            issuedOnboardAt: null,
          },
        ],
      } as any,
    })

    assert.ok(!html.includes('Office-only finding'))
    assert.ok(!html.includes('CERT-999'))
    assert.ok(html.includes('No findings or conditions of class issued onboard.'))
    assert.ok(html.includes('No certificate actions issued onboard.'))
  })

  it('SC-01: ClamAvScannerClient.scanStream reports infected when response contains OK followed by FOUND', async () => {
    let server = net.createServer((socket) => {
      socket.on('data', () => {})
      setTimeout(() => {
        socket.end('stream: OK\nstream: Win.Test.EICAR_HDB-1 FOUND\0')
      }, 15)
    })
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', () => resolve()))
    let addr = server.address() as net.AddressInfo
    try {
      let client = new ClamAvScannerClient({ host: '127.0.0.1', port: addr.port, timeoutMs: 2000 })
      let stream = new ReadableStream<Uint8Array>({
        start(controller) {
          controller.enqueue(new TextEncoder().encode('test payload'))
          controller.close()
        },
      })
      let res = await client.scanStream(stream, 'test.pdf')
      assert.equal(res.status, 'infected')
      assert.equal(res.threatName, 'Win.Test.EICAR_HDB-1')
    } finally {
      await new Promise<void>((resolve) => server.close(() => resolve()))
    }
  })
})
