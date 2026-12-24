import { ForbiddenError, PgrstError, type PgrstClient } from '@mms/pgrst-client'

import {
  generateUtn,
  renderAndSignCertificatePdf,
} from './certificate-pdf-service.ts'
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

/**
 * Shared HTTP handler for generating, PAdES-signing, snapshotting, and streaming
 * a certificate PDF for either a `fleet.certificate` or a `survey.certificate_line`.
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
  let isDraft = Boolean(certObj.isDraft)
  let existingSnapshot =
    raw.existingSnapshot && typeof raw.existingSnapshot === 'object'
      ? (raw.existingSnapshot as unknown as CertificateRenderContext)
      : null

  let utn =
    (typeof certObj.utn === 'string' && certObj.utn.trim() ? certObj.utn.trim() : null) ??
    (existingSnapshot?.cert?.utn ? String(existingSnapshot.cert.utn) : null) ??
    (isDraft ? 'DRAFT-UNISSUED' : generateUtn())

  let cleanOrigin = origin.replace(/\/+$/, '')
  let verifyUrl = isDraft ? `${cleanOrigin}/verify` : `${cleanOrigin}/verify/${utn}`

  // If an immutable issuance snapshot already exists, render from it (updating only
  // endorsements and withdrawal/supersession status so historical vessel particulars never drift).
  let renderCtx: CertificateRenderContext
  if (existingSnapshot && !isDraft) {
    renderCtx = {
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
  } else {
    renderCtx = {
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

  let rendered = await renderAndSignCertificatePdf(tpl.rmlContent, renderCtx, {
    skipSign: isDraft,
  })

  // Record frozen snapshot, UTN, PDF digest, PAdES metadata, and Layer 2 write-back
  // when rendering an official (non-draft) certificate that hasn't been snapshotted yet
  // (or whose endorsement list updated the PDF digest).
  if (!isDraft && (!existingSnapshot || certObj.pdfSha256 !== rendered.pdfSha256)) {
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
      let isPermissionDenied =
        err instanceof ForbiddenError ||
        pgCode === '42501' ||
        pgCode === 'PT403' ||
        httpStatus === 403
      if (existingSnapshot && isPermissionDenied) {
        // Read-only roles viewing an already-issued certificate still receive the rendered PDF.
      } else {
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
            headers: {
              'Content-Type': 'text/plain; charset=utf-8',
              'Cache-Control': 'no-store',
            },
          },
        )
      }
    }
  }

  let certNo = String(certObj.certificateNo ?? target.certificateId?.slice(0, 8) ?? 'cert')
  let certCode = String(certObj.certCode ?? 'CERT')
  let filename = `${certCode}-${certNo}${isDraft ? '-DRAFT' : ''}.pdf`.replace(/[^A-Za-z0-9._-]/g, '_')

  return new Response(new Uint8Array(rendered.pdf), {
    status: 200,
    headers: {
      'Content-Type': 'application/pdf',
      'Content-Disposition': `inline; filename="${filename}"`,
      'X-Certificate-UTN': utn,
      'X-Certificate-SHA256': rendered.pdfSha256,
      'X-Certificate-Signature-Level': rendered.signatureLevel,
      'Cache-Control': 'no-store',
    },
  })
}
