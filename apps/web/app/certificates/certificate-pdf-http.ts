import { createHash } from 'node:crypto'
import { PgrstError, type PgrstClient } from '@mms/pgrst-client'

import { actionStatusFor, safeActionError } from '../actions/errors.ts'
import { defaultAlerter } from '../audit_trail/alerter.ts'
import { logError } from '../logger.ts'
import { getEcertStorage } from '../storage/config.ts'
import { renderAndSignCertificatePdf } from './certificate-pdf-service.ts'
import type { CertificateRenderContext } from './rml-template-binder.ts'

interface RenderContextRpcResult {
  mode: 'certificate' | 'certificate_line'
  existingSnapshot?: Record<string, unknown> | null
  template?: {
    code: string
    name: string
    version: string
    rmlContent: string | null
    rmlSha256: string | null
    fieldSchema: unknown[]
  } | null
  ship?: Record<string, unknown>
  flag?: Record<string, unknown>
  party?: Record<string, unknown>
  cert?: Record<string, unknown>
  job?: Record<string, unknown>
  form?: Record<string, unknown>
  endorsements?: Array<Record<string, unknown>>
}

function buildRenderContext(
  raw: RenderContextRpcResult,
  origin: string,
  utn: string,
  isDraft: boolean,
): CertificateRenderContext {
  let certObj = (raw.cert ?? {}) as Record<string, unknown>
  let existingSnapshot =
    raw.existingSnapshot && typeof raw.existingSnapshot === 'object'
      ? (raw.existingSnapshot as unknown as CertificateRenderContext)
      : null
  let cleanOrigin = origin.replace(/\/+$/, '')
  let verifyUrl = isDraft ? `${cleanOrigin}/verify` : `${cleanOrigin}/verify/${utn}`

  if (existingSnapshot && !isDraft) {
    return {
      ...existingSnapshot,
      cert: {
        ...existingSnapshot.cert,
        utn,
        status: (certObj.status as string | null) ?? existingSnapshot.cert.status,
        extendedDate: (certObj.extendedDate as string | null) ?? existingSnapshot.cert.extendedDate,
        isDraft: false,
        isWithdrawn: Boolean(certObj.isWithdrawn),
        isSuperseded: Boolean(certObj.isSuperseded),
      },
      verify: { url: verifyUrl },
      endorsements: (raw.endorsements ?? existingSnapshot.endorsements ?? []) as CertificateRenderContext['endorsements'],
    }
  }

  return {
    mode: raw.mode,
    ship: (raw.ship ?? {}) as CertificateRenderContext['ship'],
    flag: (raw.flag ?? {}) as CertificateRenderContext['flag'],
    party: (raw.party ?? {}) as CertificateRenderContext['party'],
    cert: {
      ...(certObj as CertificateRenderContext['cert']),
      utn,
      isDraft,
    },
    job: (raw.job ?? {}) as CertificateRenderContext['job'],
    verify: { url: verifyUrl },
    form: (raw.form ?? {}) as Record<string, unknown>,
    endorsements: (raw.endorsements ?? []) as unknown as CertificateRenderContext['endorsements'],
  }
}

/**
 * CE-1/CE-2/CE-3/EC-1/EC-4: Strictly READ-ONLY GET handler for viewing a certificate PDF.
 * Never allocates a UTN, never PAdES-signs, and never writes to the database.
 * - For issued certificates with a persisted signed original (EC-1), streams the exact stored PDF
 *   after verifying its SHA-256 matches the recorded official digest.
 * - Otherwise renders an unsigned watermarked DRAFT preview or REFERENCE COPY with distinct headers (EC-4).
 */
export async function buildCertificatePdfResponse(
  client: PgrstClient,
  origin: string,
  target: { certificateId?: string; certificateLineId?: string },
): Promise<Response> {
  let raw = (await client.rpc('certificate_render_context', {
    p_certificate_id: target.certificateId ?? null,
    p_certificate_line_id: target.certificateLineId ?? null,
  })) as unknown as RenderContextRpcResult

  let certObj = (raw?.cert ?? {}) as Record<string, unknown>
  let existingSnapshot =
    raw?.existingSnapshot && typeof raw.existingSnapshot === 'object'
      ? (raw.existingSnapshot as unknown as CertificateRenderContext)
      : null
  let isIssued = Boolean(existingSnapshot && certObj.pdfSha256)
  let isDraft = Boolean(certObj.isDraft) || !isIssued

  let utn =
    (typeof certObj.utn === 'string' && certObj.utn.trim() ? certObj.utn.trim() : null) ??
    (existingSnapshot?.cert?.utn ? String(existingSnapshot.cert.utn) : null) ??
    'DRAFT-UNISSUED'

  let certNo = String(certObj.certificateNo ?? target.certificateId?.slice(0, 8) ?? 'cert')
  let certCode = String(certObj.certCode ?? 'CERT')

  // EC-1: Stream the stored signed original if available and valid (not withdrawn/superseded)
  let storageKey =
    typeof certObj.issuedPdfStorageKey === 'string' && certObj.issuedPdfStorageKey.trim()
      ? certObj.issuedPdfStorageKey.trim()
      : null
  let officialSha256 =
    typeof certObj.pdfSha256 === 'string' && certObj.pdfSha256.trim() ? certObj.pdfSha256.trim() : null

  let originalUnavailableReason: 'digest_mismatch' | 'storage_error' | null = null
  if (isIssued && storageKey && officialSha256 && !certObj.isWithdrawn && !certObj.isSuperseded) {
    try {
      let storedFile = await getEcertStorage().get(storageKey)
      if (storedFile) {
        let bytes = new Uint8Array(await storedFile.arrayBuffer())
        let actualSha = createHash('sha256').update(bytes).digest('hex')
        if (actualSha === officialSha256) {
          let originalFilename = `${certCode}-${certNo}.pdf`.replace(/[^A-Za-z0-9._-]/g, '_')
          return new Response(bytes, {
            status: 200,
            headers: {
              'Content-Type': 'application/pdf',
              'Content-Disposition': `inline; filename="${originalFilename}"`,
              'X-Certificate-UTN': utn,
              'X-Certificate-SHA256': officialSha256,
              'X-Certificate-Original': 'true',
              'X-Certificate-Signature-Level': String(certObj.signatureLevel ?? 'PAdES-B-B'),
              'Cache-Control': 'no-store',
            },
          })
        }
        originalUnavailableReason = 'digest_mismatch'
        logError('certificate_stored_pdf_digest_mismatch', new Error('Stored PDF digest mismatch'), {
          utn,
          storageKey,
          expectedSha256: officialSha256,
          actualSha256: actualSha,
        })
        await defaultAlerter.emit(
          'ECERT_DIGEST_MISMATCH',
          'CRITICAL',
          'certificate-pdf-http',
          `Stored signed e-Certificate PDF SHA-256 digest mismatch for UTN ${utn}`,
          {
            utn,
            storageKey,
            expectedSha256: officialSha256,
            actualSha256: actualSha,
          },
        )
      } else {
        originalUnavailableReason = 'storage_error'
        logError('certificate_stored_pdf_missing', new Error('Stored signed PDF object not found'), {
          utn,
          storageKey,
        })
      }
    } catch (storageErr) {
      originalUnavailableReason = 'storage_error'
      logError('certificate_stored_pdf_read_failed', storageErr, { utn, storageKey })
    }
  }

  let tpl = raw?.template
  if (!tpl || !tpl.rmlContent) {
    return new Response(
      `No published RML certificate template found for certificate type "${certCode}". Upload and publish a template in Admin -> Certificate Templates.`,
      { status: 422, headers: { 'Content-Type': 'text/plain; charset=utf-8' } },
    )
  }

  let renderCtx = buildRenderContext(raw, origin, utn, isDraft)
  let watermark = isDraft
    ? 'DRAFT — NOT FOR USE'
    : certObj.isWithdrawn
      ? 'WITHDRAWN'
      : certObj.isSuperseded
        ? 'SUPERSEDED'
        : originalUnavailableReason
          ? 'ORIGINAL UNAVAILABLE — VERIFY VIA UTN'
          : 'REFERENCE COPY — VERIFY VIA UTN'

  let rendered = await renderAndSignCertificatePdf(tpl.rmlContent, renderCtx, {
    skipSign: true,
    watermark,
  })

  let filename = `${certCode}-${certNo}${isDraft ? '-DRAFT' : '-COPY'}.pdf`.replace(/[^A-Za-z0-9._-]/g, '_')
  let headers: Record<string, string> = {
    'Content-Type': 'application/pdf',
    'Content-Disposition': `inline; filename="${filename}"`,
    'X-Certificate-UTN': utn,
    'X-Certificate-Copy-SHA256': rendered.pdfSha256,
    'X-Certificate-Signature-Level': 'unsigned',
    'Cache-Control': 'no-store',
  }
  // EC-4: Keep official digest distinct from unsigned reference copy digest
  if (officialSha256) {
    headers['X-Certificate-Official-SHA256'] = officialSha256
  }
  // EC-14: Distinguish digest-mismatch / storage-error fallbacks from normal reference copies
  if (originalUnavailableReason) {
    headers['X-Certificate-Original-Unavailable'] = originalUnavailableReason
  }

  return new Response(new Uint8Array(rendered.pdf), {
    status: 200,
    headers,
  })
}

/**
 * CE-1/CE-2/CE-3/CE-5/EC-1/EC-5/EC-6/EC-8: Explicit CSRF-protected POST issuance command.
 * Allocates a 64-bit UTN in the DB under row lock (enforcing cert.issue capability, scope,
 * ship consistency, and valid-state gates), PAdES-signs once, persists the signed PDF bytes
 * to object storage, records the write-once snapshot/digest/storage key, and returns the official PDF.
 */
/**
 * F-15: Fail-closed cleanup of a newly uploaded signed PDF when DB snapshot
 * recording fails or loses a concurrent issuance race. Checks the committed
 * certificate record first:
 * - Verification succeeds and key is committed -> skip delete (`committed`).
 * - Verification fails/times out -> fail closed, skip delete (`verify_failed`),
 *   log with full operational context, and leave the object for scheduled
 *   reconciliation so a post-commit timeout can never delete an official PDF.
 * - Verification succeeds and key is NOT committed -> delete orphan (`deleted`).
 */
export async function cleanupUncommittedIssuedPdf(
  client: PgrstClient,
  target: { certificateId?: string | null; certificateLineId?: string | null },
  utn: string,
  storageKey: string,
): Promise<{ deleted: boolean; reason: 'deleted' | 'committed' | 'verify_failed' | 'cleanup_failed' }> {
  try {
    let checkRaw = (await client.rpc('certificate_render_context', {
      p_certificate_id: target.certificateId ?? null,
      p_certificate_line_id: target.certificateLineId ?? null,
    })) as unknown as RenderContextRpcResult
    let committedKey =
      typeof checkRaw?.cert?.issuedPdfStorageKey === 'string' && checkRaw.cert.issuedPdfStorageKey.trim()
        ? checkRaw.cert.issuedPdfStorageKey.trim()
        : null
    if (committedKey === storageKey) {
      logError('certificate_orphan_cleanup_skipped_committed', new Error('storageKey matches committed certificate record'), {
        certificateId: target.certificateId ?? null,
        certificateLineId: target.certificateLineId ?? null,
        utn,
        storageKey,
      })
      return { deleted: false, reason: 'committed' }
    }
  } catch (verifyErr: unknown) {
    // Fail closed: a DB verification error does NOT prove the PDF is uncommitted.
    // Preserve the object in storage and leave it for scheduled reconciliation.
    logError('certificate_orphan_cleanup_verify_failed', verifyErr, {
      certificateId: target.certificateId ?? null,
      certificateLineId: target.certificateLineId ?? null,
      utn,
      storageKey,
      reconciliationRequired: true,
    })
    return { deleted: false, reason: 'verify_failed' }
  }

  try {
    await getEcertStorage().remove(storageKey)
    return { deleted: true, reason: 'deleted' }
  } catch (cleanupErr: unknown) {
    logError('certificate_orphan_pdf_cleanup_failed', cleanupErr, {
      certificateId: target.certificateId ?? null,
      certificateLineId: target.certificateLineId ?? null,
      utn,
      storageKey,
      reconciliationRequired: true,
    })
    return { deleted: false, reason: 'cleanup_failed' }
  }
}

export const ECERT_TRASH_PREFIX = 'ecerts-trash/'
export const ECERT_TRASH_RETENTION_DAYS = 30

export interface OrphanPdfReconciliationResult {
  scanned: number
  deleted: string[]
  quarantined: string[]
  skippedCommitted: string[]
  failed: string[]
}

/**
 * F-15 / EC-13: Reconciles orphaned signed e-Certificate PDFs left in object
 * storage after failed DB recordings or failed inline cleanups. Never touches
 * any key present in `committedKeys`.
 *
 * When the storage backend supports `get` and `set`, uncommitted PDFs are
 * soft-deleted by copying them to `ecerts-trash/<YYYY-MM-DD>/<key>` (retained
 * for >= 30 days under storage lifecycle policy) BEFORE removing the active
 * key. If the quarantine copy fails, the active key is preserved (fail closed).
 */
export async function reconcileOrphanedCertificatePdfs(
  storage: {
    get?(key: string): Promise<File | null> | File | null
    set?(key: string, file: File): Promise<void> | void
    remove(key: string): Promise<void> | void
  },
  candidateKeys: Iterable<string>,
  committedKeys: ReadonlySet<string>,
  options?: { nowMs?: number },
): Promise<OrphanPdfReconciliationResult> {
  let result: OrphanPdfReconciliationResult = {
    scanned: 0,
    deleted: [],
    quarantined: [],
    skippedCommitted: [],
    failed: [],
  }
  let dateBucket = new Date(options?.nowMs ?? Date.now()).toISOString().slice(0, 10)
  for (let key of candidateKeys) {
    if (!key.startsWith('ecerts/')) continue
    result.scanned += 1
    if (committedKeys.has(key)) {
      result.skippedCommitted.push(key)
      continue
    }
    try {
      if (typeof storage.get === 'function' && typeof storage.set === 'function') {
        let existing = await storage.get(key)
        if (existing) {
          let trashKey = `${ECERT_TRASH_PREFIX}${dateBucket}/${key}`
          await storage.set(trashKey, existing)
          result.quarantined.push(trashKey)
        }
      }
      await storage.remove(key)
      result.deleted.push(key)
    } catch (err: unknown) {
      result.failed.push(key)
      logError('certificate_orphan_reconciliation_delete_failed', err, { storageKey: key })
    }
  }
  return result
}

export async function issueCertificatePdfResponse(
  client: PgrstClient,
  origin: string,
  target: { certificateId?: string; certificateLineId?: string; shipId?: string },
): Promise<Response> {
  let allocation: { utn: string; alreadyIssued: boolean }
  try {
    allocation = await client.rpc('certificate_allocate_utn', {
      p_certificate_id: target.certificateId ?? null,
      p_certificate_line_id: target.certificateLineId ?? null,
      p_ship_id: target.shipId ?? null,
    })
  } catch (err: unknown) {
    // EC-5: Never return raw DB error strings to the client; classify via actionStatusFor / safeActionError
    let status = actionStatusFor(err)
    let message = safeActionError(err, 'Unable to allocate certificate UTN for issuance.')
    return new Response(message, {
      status,
      headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
    })
  }

  if (allocation.alreadyIssued) {
    return new Response(
      'Certificate has already been issued. Official issuance is write-once; use the PDF view endpoint to retrieve the issued certificate.',
      { status: 409, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' } },
    )
  }

  let raw = (await client.rpc('certificate_render_context', {
    p_certificate_id: target.certificateId ?? null,
    p_certificate_line_id: target.certificateLineId ?? null,
  })) as unknown as RenderContextRpcResult

  let tpl = raw?.template
  if (!tpl || !tpl.rmlContent) {
    let certCode = String((raw?.cert as Record<string, unknown> | undefined)?.certCode ?? 'unknown')
    return new Response(
      `No published RML certificate template found for certificate type "${certCode}".`,
      { status: 422, headers: { 'Content-Type': 'text/plain; charset=utf-8' } },
    )
  }

  let certObj = (raw.cert ?? {}) as Record<string, unknown>
  let utn = allocation.utn
  let renderCtx = buildRenderContext(raw, origin, utn, false)

  let rendered = await renderAndSignCertificatePdf(tpl.rmlContent, renderCtx, {
    skipSign: false,
  })

  // EC-1: Persist the signed original PDF bytes to storage before recording the write-once DB snapshot
  let storageKey = `ecerts/${utn}/${rendered.pdfSha256}.pdf`
  try {
    let pdfBytes = new Uint8Array(rendered.pdf)
    let file = new File([pdfBytes], `${utn}.pdf`, { type: 'application/pdf' })
    await getEcertStorage().set(storageKey, file)
  } catch (storageErr: unknown) {
    logError('certificate_signed_pdf_store_failed', storageErr, {
      certificateId: target.certificateId ?? null,
      certificateLineId: target.certificateLineId ?? null,
      utn,
      storageKey,
    })
    return new Response(
      'Failed to persist the signed official PDF to document storage. The certificate has not been issued.',
      {
        status: 500,
        headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
      },
    )
  }

  try {
    await client.rpc('certificate_record_issued_pdf', {
      p_certificate_id: target.certificateId ?? null,
      p_certificate_line_id: target.certificateLineId ?? null,
      p_template_code: tpl.code,
      p_utn: utn,
      p_data_snapshot: renderCtx as unknown as Record<string, unknown>,
      p_form_data: renderCtx.form,
      p_pdf_sha256: rendered.pdfSha256,
      p_signed_at: rendered.signedAt,
      p_signer_subject: rendered.signerSubject,
      p_signature_level: rendered.signatureLevel,
      p_place_of_issue: renderCtx.cert.placeOfIssue ?? null,
      p_issued_pdf_storage_key: storageKey,
    })
  } catch (err: unknown) {
    let msg = err instanceof Error ? err.message : String(err)
    // F-15: Best-effort cleanup of uncommitted PDF object (never deletes a committed object)
    await cleanupUncommittedIssuedPdf(client, target, utn, storageKey)

    // EC-6: Concurrent issuance race loser gets HTTP 409 Conflict instead of misleading 500
    if (msg.includes('certificate_already_issued')) {
      return new Response(
        'Certificate has already been issued by a concurrent request. Use the PDF view endpoint to retrieve the issued certificate.',
        {
          status: 409,
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        },
      )
    }
    let pgCode = err instanceof PgrstError ? err.code : undefined
    let httpStatus = err instanceof PgrstError ? err.status : undefined
    logError('certificate_record_issued_pdf_failed', err, {
      certificateId: target.certificateId ?? null,
      certificateLineId: target.certificateLineId ?? null,
      utn,
      storageKey,
      code: pgCode ?? null,
      status: httpStatus ?? null,
    })
    return new Response(
      safeActionError(err, 'Failed to record the official certificate issuance snapshot. The certificate has not been issued.'),
      {
        status: actionStatusFor(err),
        headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
      },
    )
  }

  let certNo = String(certObj.certificateNo ?? target.certificateId?.slice(0, 8) ?? 'cert')
  let certCode = String(certObj.certCode ?? 'CERT')
  let filename = `${certCode}-${certNo}.pdf`.replace(/[^A-Za-z0-9._-]/g, '_')

  return new Response(new Uint8Array(rendered.pdf), {
    status: 200,
    headers: {
      'Content-Type': 'application/pdf',
      'Content-Disposition': `attachment; filename="${filename}"`,
      'X-Certificate-UTN': utn,
      'X-Certificate-SHA256': rendered.pdfSha256,
      'X-Certificate-Original': 'true',
      'X-Certificate-Signature-Level': rendered.signatureLevel,
      'Cache-Control': 'no-store',
    },
  })
}
