import { PgrstError, type PgrstClient } from '@mms/pgrst-client'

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
 * CE-1/CE-2/CE-3: Strictly READ-ONLY GET handler for viewing a certificate PDF.
 * Never allocates a UTN, never PAdES-signs, and never writes to the database.
 * - Unissued certificates render as watermarked DRAFT previews.
 * - Issued certificates render as unsigned reference copies pointing to UTN verification.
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

  let tpl = raw?.template
  if (!tpl || !tpl.rmlContent) {
    let certCode = String((raw?.cert as Record<string, unknown> | undefined)?.certCode ?? 'unknown')
    return new Response(
      `No published RML certificate template found for certificate type "${certCode}". Upload and publish a template in Admin -> Certificate Templates.`,
      { status: 422, headers: { 'Content-Type': 'text/plain; charset=utf-8' } },
    )
  }

  let certObj = (raw.cert ?? {}) as Record<string, unknown>
  let existingSnapshot =
    raw.existingSnapshot && typeof raw.existingSnapshot === 'object'
      ? (raw.existingSnapshot as unknown as CertificateRenderContext)
      : null
  let isIssued = Boolean(existingSnapshot && certObj.pdfSha256)
  let isDraft = Boolean(certObj.isDraft) || !isIssued

  let utn =
    (typeof certObj.utn === 'string' && certObj.utn.trim() ? certObj.utn.trim() : null) ??
    (existingSnapshot?.cert?.utn ? String(existingSnapshot.cert.utn) : null) ??
    'DRAFT-UNISSUED'

  let renderCtx = buildRenderContext(raw, origin, utn, isDraft)
  let watermark = isDraft
    ? 'DRAFT — NOT FOR USE'
    : certObj.isWithdrawn
      ? 'WITHDRAWN'
      : certObj.isSuperseded
        ? 'SUPERSEDED'
        : 'REFERENCE COPY — VERIFY VIA UTN'

  let rendered = await renderAndSignCertificatePdf(tpl.rmlContent, renderCtx, {
    skipSign: true,
    watermark,
  })

  let certNo = String(certObj.certificateNo ?? target.certificateId?.slice(0, 8) ?? 'cert')
  let certCode = String(certObj.certCode ?? 'CERT')
  let filename = `${certCode}-${certNo}${isDraft ? '-DRAFT' : '-COPY'}.pdf`.replace(/[^A-Za-z0-9._-]/g, '_')

  return new Response(new Uint8Array(rendered.pdf), {
    status: 200,
    headers: {
      'Content-Type': 'application/pdf',
      'Content-Disposition': `inline; filename="${filename}"`,
      'X-Certificate-UTN': utn,
      'X-Certificate-SHA256': String(certObj.pdfSha256 ?? rendered.pdfSha256),
      'X-Certificate-Signature-Level': String(certObj.signatureLevel ?? 'unsigned'),
      'Cache-Control': 'no-store',
    },
  })
}

/**
 * CE-1/CE-2/CE-3/CE-5: Explicit CSRF-protected POST issuance command.
 * Allocates a 64-bit UTN in the DB under row lock (enforcing role, scope, and valid-state gates),
 * PAdES-signs once, persists the write-once snapshot & digest, and returns the official PDF.
 */
export async function issueCertificatePdfResponse(
  client: PgrstClient,
  origin: string,
  target: { certificateId?: string; certificateLineId?: string },
): Promise<Response> {
  let allocation: { utn: string; alreadyIssued: boolean }
  try {
    allocation = await client.rpc('certificate_allocate_utn', {
      p_certificate_id: target.certificateId ?? null,
      p_certificate_line_id: target.certificateLineId ?? null,
    })
  } catch (err: unknown) {
    let status = err instanceof PgrstError && err.status >= 400 && err.status < 500 ? err.status : 400
    let message = err instanceof Error ? err.message : 'Unable to allocate certificate UTN'
    return new Response(message, {
      status,
      headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
    })
  }

  if (allocation.alreadyIssued) {
    return new Response(
      'Certificate has already been issued. Official issuance is write-once; use the PDF view endpoint for a reference copy.',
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
    })
  } catch (err: unknown) {
    let pgCode = err instanceof PgrstError ? err.code : undefined
    let httpStatus = err instanceof PgrstError ? err.status : undefined
    console.error(
      JSON.stringify({
        event: 'certificate_record_issued_pdf_failed',
        certificateId: target.certificateId ?? null,
        certificateLineId: target.certificateLineId ?? null,
        utn,
        code: pgCode ?? null,
        status: httpStatus ?? null,
        message: err instanceof Error ? err.message : String(err),
      }),
    )
    return new Response(
      'Failed to record the official certificate issuance snapshot. The certificate has not been issued.',
      {
        status: 500,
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
      'X-Certificate-Signature-Level': rendered.signatureLevel,
      'Cache-Control': 'no-store',
    },
  })
}
