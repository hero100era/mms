import assert from 'node:assert/strict'
import { describe, it, beforeEach } from 'remix/test'
import { PgrstError, type PgrstClient } from '@mms/pgrst-client'

import { resetStorageForTest } from '../storage/config.ts'
import { buildCertificatePdfResponse, issueCertificatePdfResponse } from './certificate-pdf-http.ts'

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
})
