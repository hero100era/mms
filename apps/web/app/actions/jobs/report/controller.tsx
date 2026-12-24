import { commands } from './commands.ts'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { buildCertificatePdfResponse } from '../../../certificates/certificate-pdf-http.ts'
import { forbiddenResponse, getPgrst, notFoundResponse, render, requireRole } from '../../context.ts'
import { actionStatusFor, isJsonOrProblemRequest, mutationProtocolResponse, safeActionError } from '../../errors.ts'
import { parseUuidOrNull, safeReturnTo } from '../../utils.ts'
import { ensureText, optionalText, parseOptionalUtcDateTime, validateReason, ValidationError } from '../../validation.ts'
import { formatDegradedBanner, softLoad , softLoadValue } from '../../soft-load.ts'
import { INTERNAL_JOB_ROLES as INTERNAL_REPORT_ROLES, JOB_WRITE_ROLES as REPORT_WRITE_ROLES } from '../../../auth/capabilities.ts'
import { renderJobReportHtml, renderOnboardStatementHtml } from '../../../jobs/report-renderer.ts'
import { renderOnboardStatementPdf } from '../../../jobs/statement-pdf-renderer.ts'
import type { JobReportDetailPayload } from './types.ts'
import { ReportWorklistPage } from './pages/worklist.tsx'
import { ClientReportsPage } from './pages/client-reports.tsx'
import { ReportWorkbenchPage, type ReportWorkbenchTab } from './pages/workbench.tsx'



const VALID_SCOPES = new Set([
  'all',
  'my_drafts',
  'awaiting_countersign',
  'awaiting_review',
  'awaiting_release',
  'overdue',
])

const VALID_TABS = new Set<ReportWorkbenchTab>([
  'survey_lines',
  'checklists',
  'findings',
  'certificates',
  'review',
])

function parseOptionalInt(raw: string | null): number | null {
  if (!raw) return null
  let n = Number.parseInt(raw, 10)
  return Number.isInteger(n) ? n : null
}

function parseOptionalBoolField(form: FormData, name: string): boolean | null {
  let values = form
    .getAll(name)
    .map((v) => (typeof v === 'string' ? v.trim() : ''))
    .filter((v) => v.length > 0)
  if (values.length === 0) return null
  return values.includes('true')
}

function appendQueryParam(path: string, key: 'message' | 'error', value: string): string {
  let url = new URL(path, 'http://localhost')
  url.searchParams.set(key, value)
  return `${url.pathname}${url.search}${url.hash}`
}

function parseOptionalIsoDateTime(raw: string | null): string | null {
  return parseOptionalUtcDateTime(raw, 'date')
}

function reportErrorResponse(context: Parameters<typeof forbiddenResponse>[0], error: unknown, fallback: string) {
  let protocolResponse = mutationProtocolResponse(context, error, {
    privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
    notFoundResponse: () => notFoundResponse(context, 'Report not found'),
  })
  if (protocolResponse) return protocolResponse
  return new Response(safeActionError(error, fallback), {
    status: actionStatusFor(error),
    headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
  })
}

async function loadJobIdForReport(
  client: ReturnType<typeof getPgrst>,
  reportId: string,
): Promise<string | null> {
  let detail = (await client.rpc('job_report_detail', {
    p_job_report_id: reportId,
  })) as JobReportDetailPayload | null
  return detail?.job?.id ?? null
}


function parseCertificateFormData(form: FormData): Record<string, unknown> | null {
  let out: Record<string, unknown> = {}
  let hasAny = false
  let rawJson = optionalText(form, 'form_data_json')
  if (rawJson) {
    try {
      let parsed = JSON.parse(rawJson)
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
        Object.assign(out, parsed as Record<string, unknown>)
        hasAny = true
      }
    } catch {
      throw new ValidationError({ form_data_json: 'Certificate form data must be a valid JSON object.' })
    }
  }
  let tableBuckets = new Map<string, Map<number, Record<string, string>>>()
  for (let [k, v] of form.entries()) {
    if (typeof v !== 'string') continue
    if (k.startsWith('form_field__')) {
      let key = k.slice('form_field__'.length).trim()
      if (key) {
        out[key] = v.trim()
        hasAny = true
      }
    } else if (k.startsWith('form_table__')) {
      let parts = k.slice('form_table__'.length).split('__')
      if (parts.length === 3) {
        let [tableKey, rowIdxRaw, colKey] = parts
        let rowIdx = Number.parseInt(rowIdxRaw, 10)
        if (tableKey && colKey && Number.isInteger(rowIdx) && rowIdx >= 0) {
          let rowsMap = tableBuckets.get(tableKey)
          if (!rowsMap) {
            rowsMap = new Map()
            tableBuckets.set(tableKey, rowsMap)
          }
          let rowObj = rowsMap.get(rowIdx)
          if (!rowObj) {
            rowObj = {}
            rowsMap.set(rowIdx, rowObj)
          }
          rowObj[colKey] = v.trim()
          hasAny = true
        }
      }
    }
  }
  for (let [tableKey, rowsMap] of tableBuckets) {
    let rows = [...rowsMap.entries()]
      .sort((a, b) => a[0] - b[0])
      .map(([, row]) => row)
      .filter((row) => Object.values(row).some((val) => val.length > 0))
    out[tableKey] = rows
  }
  return hasAny ? out : null
}

export default createController(routes.jobReports, {
  actions: {
    async worklist(context) {
      let auth = requireRole(context, INTERNAL_REPORT_ROLES)
      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)
      let rawScope = url.searchParams.get('scope') ?? 'all'
      let scope = VALID_SCOPES.has(rawScope) ? rawScope : 'all'

      let rows = await client.rpc('job_report_worklist', { p_scope: scope })
      return render(
        context,
        <ReportWorklistPage scope={scope} rows={rows || []} role={auth.activeRole} />,
      )
    },

    async clientPortal(context) {
      requireRole(context, ['ext_user'])
      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)
      let shipId = parseUuidOrNull(url.searchParams.get('ship_id'))

      let reports = await client.rpc('client_job_reports', { p_ship_id: shipId })
      return render(context, <ClientReportsPage reports={reports || []} />)
    },

    async open(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let jobId = parseUuidOrNull(context.params.id)
      if (!jobId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let workflowTypeCode = optionalText(form, 'workflow_type_code')
        let reason = optionalText(form, 'reason') ?? 'Report opened from job detail'
        let reportId = await client.rpc('job_report_open', {
          p_job_id: jobId,
          p_workflow_type_code: workflowTypeCode,
          p_reason: reason,
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), routes.jobReports.detail.href({ reportId })))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to open job report')
      }
    },

    async detail(context) {
      let auth = requireRole(context, INTERNAL_REPORT_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let client = getPgrst(context)

      let rawDetail = (await client.rpc('job_report_detail', {
        p_job_report_id: reportId,
      })) as JobReportDetailPayload | null
      if (!rawDetail || !rawDetail.report) {
        return notFoundResponse(context, 'Report not found')
      }

      let url = context.url ?? new URL(context.request.url)
      let rawRev = parseOptionalInt(url.searchParams.get('rev'))
      let format = url.searchParams.get('format')

      if (format === 'html') {
        let html = renderJobReportHtml(rawDetail, {
          revisionNo: rawRev,
          audience: 'internal',
        })
        return new Response(html, {
          status: 200,
          headers: {
            'Content-Type': 'text/html; charset=utf-8',
            'Cache-Control': 'no-store',
          },
        })
      }

      if (format === 'statement') {
        let jobDetail = await softLoadValue(context, 'job_detail', () => client.rpc('job_detail', { p_job_id: rawDetail.job.id }), null)
        let statementId = parseUuidOrNull(url.searchParams.get('statement'))
        let html = renderOnboardStatementHtml(rawDetail, jobDetail?.attendanceRecords ?? [], {
          revisionNo: rawRev,
          statementId,
        })
        return new Response(html, {
          status: 200,
          headers: {
            'Content-Type': 'text/html; charset=utf-8',
            'Cache-Control': 'no-store',
          },
        })
      }

      if (format === 'statement_pdf') {
        let jobDetail = await softLoadValue(context, 'job_detail', () => client.rpc('job_detail', { p_job_id: rawDetail.job.id }), null)
        let statementId = parseUuidOrNull(url.searchParams.get('statement'))
        let pdfBuffer = await renderOnboardStatementPdf(rawDetail, jobDetail?.attendanceRecords ?? [], {
          revisionNo: rawRev ?? undefined,
          statementId: statementId ?? undefined,
        })
        let statements = rawDetail.statements ?? []
        let targetStmt = statementId
          ? statements.find((st) => st.id === statementId) ?? null
          : statements.find((st) => st.status !== 'superseded') ?? statements[0] ?? null
        let baseName = (targetStmt?.statementNo ?? `draft-${rawDetail.job.id.slice(0, 8)}`).replace(/[^A-Za-z0-9._-]/g, '_')
        let disposition = url.searchParams.get('download') === '1' ? 'attachment' : 'inline'
        return new Response(new Uint8Array(pdfBuffer), {
          status: 200,
          headers: {
            'Content-Type': 'application/pdf',
            'Content-Disposition': `${disposition}; filename="onboard-statement-${baseName}.pdf"`,
            'Cache-Control': 'no-store',
            'X-Content-Type-Options': 'nosniff',
          },
        })
      }

      let rawTab = (url.searchParams.get('tab') ?? 'survey_lines') as ReportWorkbenchTab
      let activeTab: ReportWorkbenchTab = VALID_TABS.has(rawTab) ? rawTab : 'survey_lines'
      let selectedNodeFilter = parseUuidOrNull(url.searchParams.get('node'))
      let message = url.searchParams.get('message') ?? undefined
      let error = url.searchParams.get('error') ?? undefined

      let reportShipId = rawDetail.job.shipId
      let [
        amendmentReasonsRes,
        surveyCatalogRes,
        certificateTypesRes,
        checklistTemplatesRes,
        certificateTemplatesRes,
        shipCertificateDataRes,
      ] = await Promise.all([
        softLoad(context, 'amendment reasons', () => client.select('report_amendment_reasons', { is_active: 'eq.true', order: 'code.asc' }), []),
        softLoad(context, 'survey catalog', () => client.select('survey_audit_catalog', { order: 'code.asc' }), []),
        softLoad(context, 'certificate types', () => client.select('certificate_types', { order: 'code.asc' }), []),
        softLoad(context, 'checklist templates', () => client.select('checklist_templates', { is_active: 'eq.true', order: 'code.asc' }), []),
        softLoad(context, 'certificate templates', () => client.select('certificate_templates', { status: 'eq.published', order: 'cert_code.asc,code.asc' }), []),
        softLoad(
          context,
          'ship certificate profile',
          () =>
            reportShipId
              ? client.select('ship_certificate_data', { ship_id: `eq.${reportShipId}`, order: 'cert_code.asc' })
              : Promise.resolve([]),
          [],
        ),
      ])
      let amendmentReasons = amendmentReasonsRes.data
      let surveyCatalog = surveyCatalogRes.data
      let certificateTypes = certificateTypesRes.data
      let checklistTemplates = checklistTemplatesRes.data
      let certificateTemplates = certificateTemplatesRes.data
      let shipCertificateData = shipCertificateDataRes.data
      let degradedBanner = formatDegradedBanner([
        amendmentReasonsRes,
        surveyCatalogRes,
        certificateTypesRes,
        checklistTemplatesRes,
        certificateTemplatesRes,
        shipCertificateDataRes,
      ])
      if (!error && degradedBanner) error = degradedBanner

      return render(
        context,
        <ReportWorkbenchPage
          csrf={getCsrfToken(context)}
          userId={auth.userId}
          role={auth.activeRole}
          detail={rawDetail}
          activeTab={activeTab}
          selectedRevisionNo={rawRev}
          selectedNodeFilter={selectedNodeFilter}
          editCertificateLineId={parseUuidOrNull(url.searchParams.get('edit_cert'))}
          amendmentReasons={amendmentReasons || []}
          surveyCatalog={surveyCatalog || []}
          certificateTypes={certificateTypes || []}
          certificateTemplates={certificateTemplates || []}
          shipCertificateData={shipCertificateData || []}
          checklistTemplates={checklistTemplates || []}
          message={message}
          error={error}
        />,
      )
    },

    ...commands,
  },
})
