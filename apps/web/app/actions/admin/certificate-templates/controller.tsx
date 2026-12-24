import { softLoadValue, formatDegradedLabels } from '../../../lib/load.ts'
import { createHash } from 'node:crypto'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { getPgrst, render, requireRole } from '../../context.ts'
import { optionalText, requireText } from '../../validation.ts'
import {
  buildSampleRenderContext,
  extractFormFieldsFromRml,
  normalizeFieldSchema,
  validateCertificateTemplateRml,
  type CertificateFieldDef,
} from '../../../certificates/rml-template-binder.ts'
import { renderAndSignCertificatePdf } from '../../../certificates/certificate-pdf-service.ts'
import { CertificateTemplatesPage } from './pages/index.tsx'

const ALLOWED_ROLES = ['int_compliance', 'int_manager', 'int_sysadmin'] as const

function redirectWith(params: { code?: string; message?: string; error?: string; newFlag?: boolean }): Response {
  let qs = new URLSearchParams()
  if (params.code) qs.set('code', params.code)
  if (params.newFlag) qs.set('new', '1')
  if (params.message) qs.set('message', params.message)
  if (params.error) qs.set('error', params.error)
  let suffix = qs.toString() ? `?${qs.toString()}` : ''
  return redirect(`${routes.admin.certificateTemplates.index.href()}${suffix}`)
}

export default createController(routes.admin.certificateTemplates, {
  actions: {
    async index(context) {
      let auth = requireRole(context, ALLOWED_ROLES)
      let client = getPgrst(context)
      let url = new URL(context.request.url)
      let selectedCode = url.searchParams.get('code')?.trim().toUpperCase() || null
      let isNew = url.searchParams.get('new') === '1'
      let statusFilter = url.searchParams.get('status')?.trim() || ''
      let message = url.searchParams.get('message')
      let error = url.searchParams.get('error')

      let degradedLabels: string[] = []
      let [templates, certTypes, flags, validityTypes, documentOutcomes] = await Promise.all([
        client.select('certificate_templates', { order: 'status.asc,cert_code.asc,code.asc' }),
        client.select('certificate_types', { order: 'code.asc' }),
        client.select('flags', { order: 'code.asc' }),
        client.select('certificate_validity_types', { order: 'code.asc' }),
        softLoadValue(context, 'certificate_document_outcomes', () => client.select('certificate_document_outcomes', { order: 'code.asc' }), [], degradedLabels),
      ])

      let selected = isNew
        ? null
        : (selectedCode ? templates.find((t: any) => t.code === selectedCode) : null) ?? templates[0] ?? null

      return render(
        context,
        <CertificateTemplatesPage
          role={auth.activeRole}
          csrf={getCsrfToken(context)}
          templates={templates}
          selected={selected}
          isNew={isNew}
          statusFilter={statusFilter}
          certTypes={certTypes}
          flags={flags}
          validityTypes={validityTypes}
          documentOutcomes={documentOutcomes}
          message={message}
          error={error ?? formatDegradedLabels(degradedLabels)}
        />,
      )
    },

    async upsert(context) {
      requireRole(context, ALLOWED_ROLES)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData

      let code = ''
      try {
        code = requireText(form, 'code', { maxLength: 32 }).toUpperCase()
        let name = requireText(form, 'name', { maxLength: 100 })
        let version = optionalText(form, 'version', 20) || '1.0'
        let certCode = requireText(form, 'cert_code', { maxLength: 32 }).toUpperCase()
        let flagCode = optionalText(form, 'flag_code', 3)?.toUpperCase() ?? null
        let validityType = optionalText(form, 'validity_type', 2)?.toUpperCase() ?? null
        let documentOutcomeCode = optionalText(form, 'document_outcome_code', 40) ?? null
        let description = optionalText(form, 'description', 500) ?? null
        let expectedRowVersionRaw = optionalText(form, 'expected_row_version')
        let expectedRowVersion = expectedRowVersionRaw ? Number(expectedRowVersionRaw) : null

        // Uploaded .rml file takes precedence over textarea if provided and non-empty
        let rmlContent = String(form.get('rml_content') ?? '')
        let uploaded = form.get('rml_file')
        if (uploaded && typeof uploaded === 'object' && 'text' in uploaded && 'size' in uploaded) {
          let file = uploaded as File
          if (file.size > 0) {
            if (file.size > 2 * 1024 * 1024) {
              return redirectWith({ code, error: 'Uploaded RML file exceeds 2 MB limit.' })
            }
            rmlContent = await file.text()
          }
        }

        // Parse optional admin-edited field_schema JSON
        let manualSchema: CertificateFieldDef[] = []
        let schemaJsonRaw = String(form.get('field_schema_json') ?? '').trim()
        if (schemaJsonRaw) {
          try {
            let parsed = JSON.parse(schemaJsonRaw)
            manualSchema = normalizeFieldSchema(parsed)
          } catch {
            return redirectWith({ code, error: 'Field Schema must be valid JSON array.' })
          }
        }

        // Validate RML if provided and auto-discover {{form.*}} fields
        let finalSchema = manualSchema
        let rmlSha256: string | null = null
        let warnings: string[] = []
        if (rmlContent.trim()) {
          let validation = await validateCertificateTemplateRml(rmlContent, manualSchema)
          if (!validation.valid) {
            return redirectWith({
              code,
              error: validation.errors.join(' '),
            })
          }
          warnings = validation.warnings
          finalSchema = extractFormFieldsFromRml(rmlContent, manualSchema)
          rmlSha256 = createHash('sha256').update(rmlContent, 'utf8').digest('hex')
        }

        let savedCode = await client.rpc('certificate_template_upsert', {
          p_code: code,
          p_name: name,
          p_version: version,
          p_cert_code: certCode,
          p_flag_code: flagCode,
          p_validity_type: validityType,
          p_document_outcome_code: documentOutcomeCode,
          p_description: description,
          p_rml_content: rmlContent.trim() ? rmlContent : null,
          p_rml_sha256: rmlSha256,
          p_field_schema: finalSchema,
          p_expected_row_version: Number.isFinite(expectedRowVersion) ? expectedRowVersion : null,
        })

        let msg = `Saved draft template ${savedCode} (${finalSchema.length} reusable form field${finalSchema.length === 1 ? '' : 's'}).`
        if (warnings.length > 0) {
          msg += ` Warning: ${warnings[0]}`
        }
        return redirectWith({ code: savedCode, message: msg })
      } catch (err) {
        return redirectWith({
          code: code || undefined,
          newFlag: !code,
          error: (err instanceof Error ? err.message : String(err)),
        })
      }
    },

    async publish(context) {
      requireRole(context, ALLOWED_ROLES)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let code = ''
      try {
        code = requireText(form, 'code', { maxLength: 32 }).toUpperCase()
        let rows = await client.select('certificate_templates', { code: `eq.${code}` })
        let tpl = rows[0]
        if (!tpl) {
          return redirectWith({ error: `Template ${code} not found.` })
        }
        let validation = await validateCertificateTemplateRml(
          tpl.rml_content ?? '',
          normalizeFieldSchema(tpl.field_schema),
        )
        if (!validation.valid) {
          return redirectWith({
            code,
            error: `Cannot publish — ${validation.errors.join(' ')}`,
          })
        }
        await client.rpc('certificate_template_publish', { p_code: code })
        return redirectWith({ code, message: `Published template ${code}. It is now active for certificate issuance.` })
      } catch (err) {
        return redirectWith({ code: code || undefined, error: (err instanceof Error ? err.message : String(err)) })
      }
    },

    async retire(context) {
      requireRole(context, ALLOWED_ROLES)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let code = ''
      try {
        code = requireText(form, 'code', { maxLength: 32 }).toUpperCase()
        await client.rpc('certificate_template_retire', { p_code: code })
        return redirectWith({ code, message: `Retired template ${code}.` })
      } catch (err) {
        return redirectWith({ code: code || undefined, error: (err instanceof Error ? err.message : String(err)) })
      }
    },

    async clone(context) {
      requireRole(context, ALLOWED_ROLES)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let sourceCode = ''
      try {
        sourceCode = requireText(form, 'source_code', { maxLength: 32 }).toUpperCase()
        let newCode = requireText(form, 'new_code', { maxLength: 32 }).toUpperCase()
        let newVersion = optionalText(form, 'new_version', 20) ?? null
        let created = await client.rpc('certificate_template_clone', {
          p_source_code: sourceCode,
          p_new_code: newCode,
          p_new_version: newVersion,
        })
        return redirectWith({ code: created, message: `Cloned ${sourceCode} into new draft revision ${created}.` })
      } catch (err) {
        return redirectWith({ code: sourceCode || undefined, error: (err instanceof Error ? err.message : String(err)) })
      }
    },

    async preview(context) {
      requireRole(context, ALLOWED_ROLES)
      let client = getPgrst(context)
      let code = String(context.params.code ?? '').trim().toUpperCase()
      if (!code) return new Response('Missing template code', { status: 400 })

      let rows = await client.select('certificate_templates', { code: `eq.${code}` })
      let tpl = rows[0]
      if (!tpl || !tpl.rml_content) {
        return new Response('Certificate template or RML content not found', { status: 404 })
      }

      let origin = new URL(context.request.url).origin
      let schema = normalizeFieldSchema(tpl.field_schema)
      let sampleCtx = buildSampleRenderContext(tpl.cert_code ?? 'CL', schema, origin)
      let rendered = await renderAndSignCertificatePdf(tpl.rml_content, sampleCtx, {
        watermark: 'PREVIEW — SAMPLE ONLY',
        skipSign: true,
      })

      return new Response(new Uint8Array(rendered.pdf), {
        status: 200,
        headers: {
          'Content-Type': 'application/pdf',
          'Content-Disposition': `inline; filename="preview-${code}.pdf"`,
          'Cache-Control': 'no-store',
        },
      })
    },
  },
})
