import assert from 'node:assert/strict'
import { describe, it, beforeEach } from 'remix/test'
import { PgrstError, type PgrstClient } from '@mms/pgrst-client'

import { defaultAlerter, MemoryAlertSink } from '../audit_trail/alerter.ts'
import { resetStorageForTest } from '../storage/config.ts'
import { getStorage } from '../storage/config.ts'
import {
  buildCertificatePdfResponse,
  cleanupUncommittedIssuedPdf,
  issueCertificatePdfResponse,
  reconcileOrphanedCertificatePdfs,
} from './certificate-pdf-http.ts'

const SAMPLE_RML = `<?xml version="1.0" encoding="utf-8"?>
<document filename="cert.pdf">
  <template pageSize="(595, 842)">
    <pageTemplate id="main"><frame id="body" x1="36" y1="36" width="523" height="770"/></pageTemplate>
  </template>
  <story>
    <para>Certificate {{cert.certificateNo}} — UTN {{cert.utn}}</para>
  </story>
</document>`

describe('e-Certificate HTTP issuance & read-only GET (EC-1, EC-3, EC-4, EC-5, EC-6, EC-8)', () => {
  beforeEach(() => {
    resetStorageForTest()
    process.env.MMS_CERT_SIGN_DEV_SELF_SIGNED = '1'
  })

  it('GET buildCertificatePdfResponse is strictly read-only and never calls allocate/record RPCs', async () => {
    let calledRpcs: string[] = []
    let fakeClient = {
      async rpc(name: string) {
        calledRpcs.push(name)
        if (name === 'certificate_render_context') {
          return {
            mode: 'certificate',
            existingSnapshot: null,
            template: { code: 'TPL-SC', name: 'SC', version: '1.0', rmlContent: SAMPLE_RML, rmlSha256: null, fieldSchema: [] },
            ship: { name: 'MV TEST', imoNumber: '9123456' },
            cert: { certificateNo: '1001', certCode: 'SC', isDraft: false, pdfSha256: null, utn: null },
            form: {},
            endorsements: [],
          }
        }
        throw new Error(`Unexpected RPC call during GET: ${name}`)
      },
    } as unknown as PgrstClient

    let res = await buildCertificatePdfResponse(fakeClient, 'https://mms.test', { certificateId: '11111111-1111-4111-8111-111111111111' })
    assert.equal(res.status, 200)
    assert.deepEqual(calledRpcs, ['certificate_render_context'])
    assert.equal(res.headers.get('X-Certificate-Signature-Level'), 'unsigned')
    assert.equal(res.headers.get('X-Certificate-Original'), null)
    assert.ok(res.headers.get('X-Certificate-Copy-SHA256'))
    assert.equal(res.headers.get('X-Certificate-SHA256'), null)
  })

  it('POST issueCertificatePdfResponse persists signed original and subsequent GET streams exact verified bytes (EC-1)', async () => {
    let storedRecord: Record<string, unknown> | null = null
    let recordedShipId: unknown = undefined

    let fakeClient = {
      async rpc(name: string, args: Record<string, unknown>) {
        if (name === 'certificate_allocate_utn') {
          recordedShipId = args.p_ship_id
          return { utn: 'MMS-2026-ABCDEF0123456789', alreadyIssued: storedRecord !== null }
        }
        if (name === 'certificate_render_context') {
          return {
            mode: 'certificate',
            existingSnapshot: storedRecord ? storedRecord.p_data_snapshot : null,
            template: { code: 'TPL-SC', name: 'SC', version: '1.0', rmlContent: SAMPLE_RML, rmlSha256: null, fieldSchema: [] },
            ship: { name: 'MV TEST', imoNumber: '9123456' },
            cert: {
              certificateNo: '1001',
              certCode: 'SC',
              status: 'V',
              isDraft: false,
              utn: storedRecord ? storedRecord.p_utn : null,
              pdfSha256: storedRecord ? storedRecord.p_pdf_sha256 : null,
              signatureLevel: storedRecord ? storedRecord.p_signature_level : null,
              issuedPdfStorageKey: storedRecord ? storedRecord.p_issued_pdf_storage_key : null,
            },
            form: {},
            endorsements: [],
          }
        }
        if (name === 'certificate_record_issued_pdf') {
          if (storedRecord) {
            throw new PgrstError(400, { code: '22023', message: 'certificate_already_issued: write-once' })
          }
          storedRecord = args
          return {
            utn: args.p_utn,
            pdfSha256: args.p_pdf_sha256,
            signatureLevel: args.p_signature_level,
            issuedPdfStorageKey: args.p_issued_pdf_storage_key,
          }
        }
        throw new Error(`Unexpected RPC: ${name}`)
      },
    } as unknown as PgrstClient

    let shipId = '22222222-2222-4222-8222-222222222222'
    let certId = '11111111-1111-4111-8111-111111111111'

    let issueRes = await issueCertificatePdfResponse(fakeClient, 'https://mms.test', { certificateId: certId, shipId })
    assert.equal(issueRes.status, 200)
    assert.equal(recordedShipId, shipId)
    assert.equal(issueRes.headers.get('X-Certificate-Original'), 'true')
    let issuedBytes = new Uint8Array(await issueRes.arrayBuffer())
    let issuedSha = issueRes.headers.get('X-Certificate-SHA256')
    assert.ok(issuedSha && issuedSha.length === 64)
    assert.ok(storedRecord && typeof (storedRecord as Record<string, unknown>).p_issued_pdf_storage_key === 'string')

    // Subsequent GET streams the exact stored signed original bytes!
    let getRes = await buildCertificatePdfResponse(fakeClient, 'https://mms.test', { certificateId: certId })
    assert.equal(getRes.status, 200)
    assert.equal(getRes.headers.get('X-Certificate-Original'), 'true')
    assert.equal(getRes.headers.get('X-Certificate-SHA256'), issuedSha)
    let fetchedBytes = new Uint8Array(await getRes.arrayBuffer())
    assert.deepEqual(fetchedBytes, issuedBytes)

    // Second POST returns 409 Conflict
    let secondRes = await issueCertificatePdfResponse(fakeClient, 'https://mms.test', { certificateId: certId, shipId })
    assert.equal(secondRes.status, 409)
  })

  it('POST maps concurrent record certificate_already_issued race to 409 (EC-6) and sanitizes allocate errors (EC-5)', async () => {
    let raceClient = {
      async rpc(name: string) {
        if (name === 'certificate_allocate_utn') {
          return { utn: 'MMS-2026-0011223344556677', alreadyIssued: false }
        }
        if (name === 'certificate_render_context') {
          return {
            mode: 'certificate',
            template: { code: 'TPL-SC', name: 'SC', version: '1.0', rmlContent: SAMPLE_RML, rmlSha256: null, fieldSchema: [] },
            cert: { certificateNo: '1002', certCode: 'SC', status: 'V', isDraft: false },
            form: {},
            endorsements: [],
          }
        }
        if (name === 'certificate_record_issued_pdf') {
          throw new PgrstError(400, { code: '22023', message: 'certificate_already_issued: issuance snapshot and digest are write-once' })
        }
        throw new Error(`Unexpected RPC: ${name}`)
      },
    } as unknown as PgrstClient

    let raceRes = await issueCertificatePdfResponse(raceClient, 'https://mms.test', { certificateId: '11111111-1111-4111-8111-111111111111' })
    assert.equal(raceRes.status, 409)

    let errClient = {
      async rpc() {
        throw new PgrstError(500, { code: '42883', message: 'INTERNAL_RAW_SQL_DETAIL_SHOULD_NOT_LEAK' })
      },
    } as unknown as PgrstClient
    let errRes = await issueCertificatePdfResponse(errClient, 'https://mms.test', { certificateId: '11111111-1111-4111-8111-111111111111' })
    assert.equal(errRes.status, 500)
    let errText = await errRes.text()
    assert.ok(!errText.includes('INTERNAL_RAW_SQL_DETAIL_SHOULD_NOT_LEAK'))
  })

  it('F-15: deletes orphaned PDF object when DB recording fails and preserves winner object on 409 race', async () => {
    let storage = getStorage()
    let writtenKeys: string[] = []
    let removedKeys: string[] = []
    let origSet = storage.set.bind(storage)
    let origRemove = storage.remove.bind(storage)
    storage.set = async (key: string, file: File) => {
      writtenKeys.push(key)
      return origSet(key, file)
    }
    storage.remove = async (key: string) => {
      removedKeys.push(key)
      return origRemove(key)
    }

    try {
      // 1. DB recording fails (500) -> uploaded object is cleaned up
      let dbFailClient = {
        async rpc(name: string) {
          if (name === 'certificate_allocate_utn') return { utn: 'MMS-2026-ORPHAN-FAIL-01', alreadyIssued: false }
          if (name === 'certificate_render_context') {
            return {
              mode: 'certificate',
              template: { code: 'TPL-SC', name: 'SC', version: '1.0', rmlContent: SAMPLE_RML, rmlSha256: null, fieldSchema: [] },
              cert: { certificateNo: '2001', certCode: 'SC', status: 'V', isDraft: false, issuedPdfStorageKey: null },
              form: {},
              endorsements: [],
            }
          }
          if (name === 'certificate_record_issued_pdf') {
            throw new PgrstError(500, { code: '08006', message: 'connection_failure' })
          }
          throw new Error(`Unexpected RPC: ${name}`)
        },
      } as unknown as PgrstClient

      let failRes = await issueCertificatePdfResponse(dbFailClient, 'https://mms.test', {
        certificateId: '22222222-2222-4222-8222-222222222222',
      })
      assert.equal(failRes.status, 503)
      assert.equal(writtenKeys.length, 1)
      let failKey = writtenKeys[0]!
      assert.deepEqual(removedKeys, [failKey])
      assert.equal(await storage.has(failKey), false)

      // 2. Concurrent race loser (409) -> loser's object is deleted while winner's committed object stays intact
      let winnerKey = 'ecerts/MMS-2026-ORPHAN-RACE-01/winner-committed-sha.pdf'
      await origSet(winnerKey, new File([new Uint8Array([37, 80, 68, 70])], 'winner.pdf', { type: 'application/pdf' }))
      let raceClient = {
        async rpc(name: string) {
          if (name === 'certificate_allocate_utn') return { utn: 'MMS-2026-ORPHAN-RACE-01', alreadyIssued: false }
          if (name === 'certificate_render_context') {
            return {
              mode: 'certificate',
              template: { code: 'TPL-SC', name: 'SC', version: '1.0', rmlContent: SAMPLE_RML, rmlSha256: null, fieldSchema: [] },
              cert: { certificateNo: '2002', certCode: 'SC', status: 'V', isDraft: false, issuedPdfStorageKey: winnerKey },
              form: {},
              endorsements: [],
            }
          }
          if (name === 'certificate_record_issued_pdf') {
            throw new PgrstError(400, { code: '22023', message: 'certificate_already_issued: write-once' })
          }
          throw new Error(`Unexpected RPC: ${name}`)
        },
      } as unknown as PgrstClient

      let raceRes = await issueCertificatePdfResponse(raceClient, 'https://mms.test', {
        certificateId: '33333333-3333-4333-8333-333333333333',
      })
      assert.equal(raceRes.status, 409)
      let loserKey = writtenKeys[1]!
      assert.notEqual(loserKey, winnerKey)
      assert.equal(await storage.has(loserKey), false, 'race loser orphan must be removed')
      assert.equal(await storage.has(winnerKey), true, 'committed winner PDF must never be removed')

      // 3. Committed object guard: if DB already committed THIS exact storageKey, cleanup skips deletion
      let lastWritten: string | null = null
      let committedGuardClient = {
        async rpc(name: string) {
          if (name === 'certificate_allocate_utn') return { utn: 'MMS-2026-COMMITTED-01', alreadyIssued: false }
          if (name === 'certificate_render_context') {
            return {
              mode: 'certificate',
              template: { code: 'TPL-SC', name: 'SC', version: '1.0', rmlContent: SAMPLE_RML, rmlSha256: null, fieldSchema: [] },
              cert: {
                certificateNo: '2003',
                certCode: 'SC',
                status: 'V',
                isDraft: false,
                issuedPdfStorageKey: lastWritten,
              },
              form: {},
              endorsements: [],
            }
          }
          if (name === 'certificate_record_issued_pdf') {
            lastWritten = writtenKeys[writtenKeys.length - 1] ?? null
            throw new PgrstError(500, { code: '57014', message: 'post_commit_timeout' })
          }
          throw new Error(`Unexpected RPC: ${name}`)
        },
      } as unknown as PgrstClient

      let guardRes = await issueCertificatePdfResponse(committedGuardClient, 'https://mms.test', {
        certificateId: '44444444-4444-4444-8444-444444444444',
      })
      assert.ok(guardRes.status >= 500)
      assert.ok(lastWritten)
      assert.equal(await storage.has(lastWritten), true, 'cleanup must never delete a committed storageKey')
    } finally {
      storage.set = origSet
      storage.remove = origRemove
    }
  })

  it('F-15: handles inline cleanup failure gracefully and reconciles leftover orphans without touching committed keys', async () => {
    let storage = getStorage()
    let writtenKey: string | null = null
    let origSet = storage.set.bind(storage)
    let origRemove = storage.remove.bind(storage)
    storage.set = async (key: string, file: File) => {
      writtenKey = key
      return origSet(key, file)
    }
    storage.remove = async () => {
      throw new Error('transient storage delete error')
    }

    try {
      let dbFailClient = {
        async rpc(name: string) {
          if (name === 'certificate_allocate_utn') return { utn: 'MMS-2026-CLEANUP-ERR-01', alreadyIssued: false }
          if (name === 'certificate_render_context') {
            return {
              mode: 'certificate',
              template: { code: 'TPL-SC', name: 'SC', version: '1.0', rmlContent: SAMPLE_RML, rmlSha256: null, fieldSchema: [] },
              cert: { certificateNo: '2004', certCode: 'SC', status: 'V', isDraft: false, issuedPdfStorageKey: null },
              form: {},
              endorsements: [],
            }
          }
          if (name === 'certificate_record_issued_pdf') {
            throw new PgrstError(500, { code: '42883', message: 'rpc_error' })
          }
          throw new Error(`Unexpected RPC: ${name}`)
        },
      } as unknown as PgrstClient

      // Cleanup failure must not mask the 500 response
      let res = await issueCertificatePdfResponse(dbFailClient, 'https://mms.test', {
        certificateId: '55555555-5555-4555-8555-555555555555',
      })
      assert.equal(res.status, 500)
      assert.ok(writtenKey)
      assert.equal(await storage.has(writtenKey), true, 'orphan remains when inline cleanup fails')
    } finally {
      storage.set = origSet
      storage.remove = origRemove
    }

    // Reconciliation removes the unreferenced orphan, skips committed keys, and ignores non-ecerts keys
    let committedKey = 'ecerts/MMS-2026-VALID/committed.pdf'
    await storage.set(committedKey, new File([new Uint8Array([1, 2, 3])], 'ok.pdf', { type: 'application/pdf' }))
    let reconcileResult = await reconcileOrphanedCertificatePdfs(
      storage,
      [writtenKey!, committedKey, 'uploads/unrelated.pdf'],
      new Set([committedKey]),
    )
    assert.equal(reconcileResult.scanned, 2)
    assert.deepEqual(reconcileResult.deleted, [writtenKey!])
    assert.deepEqual(reconcileResult.skippedCommitted, [committedKey])
    assert.deepEqual(reconcileResult.failed, [])
    assert.equal(await storage.has(writtenKey!), false)
    assert.equal(await storage.has(committedKey), true)
  })

  it('F-15: fails closed and preserves PDF when DB verification fails after a post-commit timeout', async () => {
    let storage = getStorage()
    let writtenKeys: string[] = []
    let removedKeys: string[] = []
    let origSet = storage.set.bind(storage)
    let origRemove = storage.remove.bind(storage)
    storage.set = async (key: string, file: File) => {
      writtenKeys.push(key)
      return origSet(key, file)
    }
    storage.remove = async (key: string) => {
      removedKeys.push(key)
      return origRemove(key)
    }

    try {
      let renderContextCalls = 0
      let timeoutAfterCommitClient = {
        async rpc(name: string) {
          if (name === 'certificate_allocate_utn') {
            return { utn: 'MMS-2026-VERIFY-FAIL-01', alreadyIssued: false }
          }
          if (name === 'certificate_render_context') {
            renderContextCalls += 1
            if (renderContextCalls === 1) {
              return {
                mode: 'certificate',
                template: { code: 'TPL-SC', name: 'SC', version: '1.0', rmlContent: SAMPLE_RML, rmlSha256: null, fieldSchema: [] },
                cert: { certificateNo: '2005', certCode: 'SC', status: 'V', isDraft: false, issuedPdfStorageKey: null },
                form: {},
                endorsements: [],
              }
            }
            // Cleanup verification query times out after DB committed the issuance
            throw new PgrstError(503, { code: '08006', message: 'verification_query_timeout' })
          }
          if (name === 'certificate_record_issued_pdf') {
            // Simulate a post-commit network/timeout error where DB committed but client saw error
            throw new PgrstError(500, { code: '57014', message: 'post_commit_timeout' })
          }
          throw new Error(`Unexpected RPC: ${name}`)
        },
      } as unknown as PgrstClient

      let res = await issueCertificatePdfResponse(timeoutAfterCommitClient, 'https://mms.test', {
        certificateId: '66666666-6666-4666-8666-666666666666',
      })
      assert.ok(res.status >= 500)
      assert.equal(writtenKeys.length, 1)
      let key = writtenKeys[0]!
      assert.deepEqual(removedKeys, [], 'cleanup must NEVER call storage.remove when DB verification fails')
      assert.equal(await storage.has(key), true, 'committed PDF must remain intact in storage for reconciliation')

      // Direct unit check on cleanupUncommittedIssuedPdf return reason
      let directOutcome = await cleanupUncommittedIssuedPdf(
        timeoutAfterCommitClient,
        { certificateId: '66666666-6666-4666-8666-666666666666' },
        'MMS-2026-VERIFY-FAIL-01',
        key,
      )
      assert.deepEqual(directOutcome, { deleted: false, reason: 'verify_failed' })
      assert.equal(await storage.has(key), true)
    } finally {
      storage.set = origSet
      storage.remove = origRemove
    }
  })

  it('EC-14: emits CRITICAL ECERT_DIGEST_MISMATCH alert and sets X-Certificate-Original-Unavailable when stored PDF digest mismatches', async () => {
    let storage = getStorage()
    let sink = new MemoryAlertSink()
    defaultAlerter.addSink(sink)

    let storageKey = 'ecerts/MMS-2026-TAMPER-01/expected.pdf'
    await storage.set(storageKey, new File([new Uint8Array([0x25, 0x50, 0x44, 0x46, 0x00])], 'tampered.pdf', { type: 'application/pdf' }))

    let client = {
      async rpc(name: string) {
        if (name === 'certificate_render_context') {
          return {
            mode: 'certificate',
            existingSnapshot: {
              mode: 'certificate',
              ship: { name: 'MV TAMPER', imo: '9000001' },
              flag: {},
              party: {},
              cert: { utn: 'MMS-2026-TAMPER-01', certificateNo: '3001', certCode: 'SC', status: 'V', isDraft: false },
              job: {},
              verify: { url: 'https://mms.test/verify/MMS-2026-TAMPER-01' },
              form: {},
              endorsements: [],
            },
            template: { code: 'TPL-SC', name: 'SC', version: '1.0', rmlContent: SAMPLE_RML, rmlSha256: null, fieldSchema: [] },
            cert: {
              utn: 'MMS-2026-TAMPER-01',
              certificateNo: '3001',
              certCode: 'SC',
              status: 'V',
              isDraft: false,
              pdfSha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
              issuedPdfStorageKey: storageKey,
            },
            form: {},
            endorsements: [],
          }
        }
        throw new Error(`Unexpected RPC: ${name}`)
      },
    } as unknown as PgrstClient

    let res = await buildCertificatePdfResponse(client, 'https://mms.test', {
      certificateId: '77777777-7777-4777-8777-777777777777',
    })
    assert.equal(res.status, 200)
    assert.equal(res.headers.get('X-Certificate-Original'), null)
    assert.equal(res.headers.get('X-Certificate-Original-Unavailable'), 'digest_mismatch')
    assert.equal(res.headers.get('X-Certificate-Signature-Level'), 'unsigned')

    let alerts = sink.findByType('ECERT_DIGEST_MISMATCH')
    assert.equal(alerts.length, 1, 'must emit CRITICAL ECERT_DIGEST_MISMATCH security alert')
    assert.equal(alerts[0]!.severity, 'CRITICAL')
    assert.equal(alerts[0]!.details?.utn, 'MMS-2026-TAMPER-01')
  })

  it('EC-11: failed issuance after UTN allocation can be retried and succeeds reusing the allocated UTN', async () => {
    let recordAttempts = 0
    let recordedUtn: string | null = null
    let recordedKey: string | null = null
    let client = {
      async rpc(name: string, args: Record<string, unknown>) {
        if (name === 'certificate_allocate_utn') {
          return { utn: 'MMS-2026-RETRY-01', alreadyIssued: false }
        }
        if (name === 'certificate_render_context') {
          return {
            mode: 'certificate_line',
            template: { code: 'TPL-SC', name: 'SC', version: '1.0', rmlContent: SAMPLE_RML, rmlSha256: null, fieldSchema: [] },
            cert: {
              utn: 'MMS-2026-RETRY-01',
              certificateNo: '3002',
              certCode: 'SC',
              status: 'V',
              isDraft: false,
              pdfSha256: null,
              issuedPdfStorageKey: recordedKey,
            },
            form: {},
            endorsements: [],
          }
        }
        if (name === 'certificate_record_issued_pdf') {
          recordAttempts += 1
          if (recordAttempts === 1) {
            throw new PgrstError(500, { code: '57014', message: 'transient_db_timeout' })
          }
          recordedUtn = String(args.p_utn)
          recordedKey = String(args.p_issued_pdf_storage_key)
          return { ok: true }
        }
        throw new Error(`Unexpected RPC: ${name}`)
      },
    } as unknown as PgrstClient

    let target = { certificateLineId: '88888888-8888-4888-8888-888888888888' }
    let firstRes = await issueCertificatePdfResponse(client, 'https://mms.test', target)
    assert.ok(firstRes.status >= 500, 'first attempt fails when DB snapshot recording errors')
    assert.equal(recordedUtn, null)

    let retryRes = await issueCertificatePdfResponse(client, 'https://mms.test', target)
    assert.equal(retryRes.status, 200, 'retry succeeds once transient DB failure clears')
    assert.equal(retryRes.headers.get('X-Certificate-UTN'), 'MMS-2026-RETRY-01')
    assert.equal(retryRes.headers.get('X-Certificate-Original'), 'true')
    assert.equal(recordedUtn, 'MMS-2026-RETRY-01')
    assert.ok(recordedKey && (await getStorage().has(recordedKey)))
  })
})
