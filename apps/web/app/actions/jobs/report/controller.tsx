import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { buildCertificatePdfResponse } from '../../../certificates/certificate-pdf-http.ts'
import { forbiddenResponse, getPgrst, notFoundResponse, render, requireRole } from '../../context.ts'
import { actionStatusFor, isJsonOrProblemRequest, mutationProtocolResponse, safeActionError } from '../../errors.ts'
import { parseUuidOrNull, safeReturnTo } from '../../utils.ts'
import { ensureText, optionalText, parseOptionalUtcDateTime, validateReason, ValidationError } from '../../validation.ts'
import { formatDegradedBanner, softLoad } from '../../soft-load.ts'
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
        let jobDetail = await client.rpc('job_detail', { p_job_id: rawDetail.job.id }).catch(() => null)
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
        let jobDetail = await client.rpc('job_detail', { p_job_id: rawDetail.job.id }).catch(() => null)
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

    async surveyLineUpsert(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let jobId = await loadJobIdForReport(client, reportId)
        if (!jobId) return notFoundResponse(context, 'Report not found')

        let surveyLineId = parseUuidOrNull(optionalText(form, 'survey_line_id'))
        let surveyAuditId = parseUuidOrNull(optionalText(form, 'survey_audit_id'))
        let surveyCatalogId = parseOptionalInt(optionalText(form, 'survey_catalog_id'))
        let description =
          surveyLineId || surveyAuditId || surveyCatalogId
            ? optionalText(form, 'description')
            : ensureText(form.get('description'), 'description')
        let executionStatus = optionalText(form, 'execution_status') ?? 'completed'
        let postponementDate = optionalText(form, 'postponement_date')
        if (executionStatus === 'postponed' && !postponementDate) {
          throw new ValidationError({
            postponement_date: 'Please specify the Postponed Until date when marking a survey as Postponed.',
          })
        }
        let creditPeriodical = parseOptionalBoolField(form, 'credit_periodical')
        let isAdvanceSurvey = parseOptionalBoolField(form, 'is_advance_survey')
        let dispensationI14g = parseOptionalBoolField(form, 'dispensation_i_14_g')

        await client.rpc('job_report_survey_line_upsert', {
          p_job_id: jobId,
          p_survey_line_id: surveyLineId,
          p_survey_audit_id: surveyAuditId,
          p_survey_catalog_id: surveyCatalogId,
          p_description: description,
          p_execution_status: executionStatus,
          p_postponement_date: executionStatus === 'postponed' ? postponementDate : null,
          p_credit_periodical: surveyLineId ? creditPeriodical : (creditPeriodical ?? true),
          p_completed_date: optionalText(form, 'completed_date'),
          p_advance_mode: optionalText(form, 'advance_mode'),
          p_is_advance_survey: isAdvanceSurvey,
          p_amended_anniversary_date: optionalText(form, 'amended_anniversary_date'),
          p_advance_reason: optionalText(form, 'advance_reason'),
          p_dispensation_i_14_g: dispensationI14g,
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=survey_lines`))
      } catch (error: unknown) {
        let returnTo = safeReturnTo(optionalText(form, 'return_to'), '')
        if (!isJsonOrProblemRequest(context.request) && returnTo) {
          return redirect(appendQueryParam(returnTo, 'error', safeActionError(error, 'Failed to save survey line')), 303)
        }
        return reportErrorResponse(context, error, 'Failed to save survey line')
      }
    },

    async surveyLineReset(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let defaultReturn = `${routes.jobReports.detail.href({ reportId })}?tab=survey_lines`
      let returnTo = safeReturnTo(optionalText(form, 'return_to'), defaultReturn)

      try {
        let surveyLineId = parseUuidOrNull(optionalText(form, 'survey_line_id'))
        if (!surveyLineId) throw new ValidationError({ survey_line_id: 'survey_line_id is required' })
        await client.rpc('job_report_survey_line_reset', { p_survey_line_id: surveyLineId })
        return redirect(
          appendQueryParam(returnTo, 'message', 'Survey operation cancelled and reset to Scheduled.'),
          303,
        )
      } catch (error: unknown) {
        if (!isJsonOrProblemRequest(context.request)) {
          return redirect(
            appendQueryParam(returnTo, 'error', safeActionError(error, 'Failed to cancel survey operation')),
            303,
          )
        }
        return reportErrorResponse(context, error, 'Failed to cancel survey operation')
      }
    },

    async surveyLineRemove(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let surveyLineId = parseUuidOrNull(optionalText(form, 'survey_line_id'))
        if (!surveyLineId) throw new ValidationError({ survey_line_id: 'survey_line_id is required' })
        await client.rpc('job_report_survey_line_remove', { p_survey_line_id: surveyLineId })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=survey_lines`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to remove survey line')
      }
    },

    async surveyLineInit(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let defaultReturn = `${routes.jobReports.detail.href({ reportId })}?tab=checklists`
      let returnTo = safeReturnTo(optionalText(form, 'return_to'), defaultReturn)
      let errorReturnTo = safeReturnTo(optionalText(form, 'error_return_to'), returnTo)

      try {
        let surveyLineId = parseUuidOrNull(optionalText(form, 'survey_line_id'))
        if (!surveyLineId) throw new ValidationError({ survey_line_id: 'survey_line_id is required' })
        let result = await client.rpc('job_survey_line_initialize', {
          p_survey_line_id: surveyLineId,
          p_checklist_template_code: optionalText(form, 'checklist_template_code'),
          p_template_version_id: parseUuidOrNull(optionalText(form, 'template_version_id')),
          p_target_flag_code: optionalText(form, 'target_flag_code'),
        })
        if (!result?.templateCode) {
          return redirect(
            appendQueryParam(
              errorReturnTo,
              'error',
              'No published checklist template matches this survey item. Publish its catalog template in Admin or select a published template from the dropdown.',
            ),
            303,
          )
        }
        return redirect(
          appendQueryParam(
            returnTo,
            'message',
            `Initialized checklist from ${result.templateCode} (${result.entriesCreated} item${result.entriesCreated === 1 ? '' : 's'}).`,
          ),
          303,
        )
      } catch (error: unknown) {
        let msg = error instanceof Error ? error.message : ''
        if (!isJsonOrProblemRequest(context.request) && msg.includes('checklist_template_not_found_or_not_published')) {
          return redirect(
            appendQueryParam(
              errorReturnTo,
              'error',
              'Selected checklist template was not found or has no published version.',
            ),
            303,
          )
        }
        return reportErrorResponse(context, error, 'Failed to initialize checklists')
      }
    },

    async surveyExtensionGrant(context) {
      requireRole(context, ['int_manager', 'int_compliance'])
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let defaultReturn = `${routes.jobReports.detail.href({ reportId })}?tab=survey_lines`
      let returnTo = safeReturnTo(optionalText(form, 'return_to'), defaultReturn)

      try {
        let surveyAuditId = parseUuidOrNull(optionalText(form, 'survey_audit_id'))
        if (!surveyAuditId) throw new ValidationError({ survey_audit_id: 'survey_audit_id is required' })
        let extensionUntil = ensureText(form.get('extension_until'), 'extension_until')
        let extensionBasis = ensureText(form.get('extension_basis'), 'extension_basis')
        let authDocId = parseUuidOrNull(optionalText(form, 'authorisation_document_id'))
        let reason = optionalText(form, 'reason')
        let forceMajeure = parseOptionalBoolField(form, 'force_majeure_override') ?? (extensionBasis === 'force_majeure_class')
        let markPostponed = parseOptionalBoolField(form, 'mark_postponed') ?? true
        let surveyLineId = parseUuidOrNull(optionalText(form, 'survey_line_id'))

        await client.rpc('survey_extension_grant', {
          p_survey_audit_id: surveyAuditId,
          p_extension_until: extensionUntil,
          p_extension_basis: extensionBasis,
          p_authorisation_document_id: authDocId,
          p_reason: reason,
          p_force_majeure_override: forceMajeure,
        })

        if (markPostponed && surveyLineId) {
          let jobId = await loadJobIdForReport(client, reportId)
          if (jobId) {
            await client.rpc('job_report_survey_line_upsert', {
              p_job_id: jobId,
              p_survey_line_id: surveyLineId,
              p_survey_audit_id: surveyAuditId,
              p_execution_status: 'postponed',
              p_postponement_date: extensionUntil,
              p_credit_periodical: false,
            })
          }
        }

        return redirect(
          appendQueryParam(returnTo, 'message', `Survey extension granted until ${extensionUntil}.`),
          303,
        )
      } catch (error: unknown) {
        if (!isJsonOrProblemRequest(context.request)) {
          return redirect(
            appendQueryParam(returnTo, 'error', safeActionError(error, 'Failed to grant survey extension')),
            303,
          )
        }
        return reportErrorResponse(context, error, 'Failed to grant survey extension')
      }
    },

    async checklistUpsert(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let jobId = await loadJobIdForReport(client, reportId)
        if (!jobId) return notFoundResponse(context, 'Report not found')
        let surveyLineId = parseUuidOrNull(optionalText(form, 'survey_line_id'))
        if (!surveyLineId) throw new ValidationError({ survey_line_id: 'survey_line_id is required' })

        let expectedRowVersion = parseOptionalInt(optionalText(form, 'expected_row_version'))
        await client.rpc('job_checklist_entry_upsert', {
          p_job_id: jobId,
          p_survey_line_id: surveyLineId,
          p_entry_id: parseOptionalInt(optionalText(form, 'entry_id')),
          p_item_id: parseOptionalInt(optionalText(form, 'item_id')),
          p_ship_breakdown_node_id: parseUuidOrNull(optionalText(form, 'ship_breakdown_node_id')),
          p_result: optionalText(form, 'result'),
          p_metadata: null,
          p_remark: optionalText(form, 'remark'),
          p_not_applicable_reason: optionalText(form, 'not_applicable_reason'),
          p_finding_line_id: parseUuidOrNull(optionalText(form, 'finding_line_id')),
          p_expected_row_version: expectedRowVersion,
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json(
            { ok: true, rowVersion: expectedRowVersion != null ? expectedRowVersion + 1 : null },
            { headers: { 'Cache-Control': 'no-store' } },
          )
        }
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=checklists`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to save checklist entry')
      }
    },

    async checklistBatch(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let jobId = await loadJobIdForReport(client, reportId)
        if (!jobId) return notFoundResponse(context, 'Report not found')
        let surveyLineId = parseUuidOrNull(optionalText(form, 'survey_line_id'))
        if (!surveyLineId) throw new ValidationError({ survey_line_id: 'survey_line_id is required' })
        let result = ensureText(form.get('result'), 'result')

        await client.rpc('job_checklist_section_batch_result', {
          p_job_id: jobId,
          p_survey_line_id: surveyLineId,
          p_result: result,
          p_section_id: parseOptionalInt(optionalText(form, 'section_id')),
          p_ship_breakdown_node_id: parseUuidOrNull(optionalText(form, 'ship_breakdown_node_id')),
          p_section_code: optionalText(form, 'section_code'),
          p_only_unexamined: optionalText(form, 'only_unexamined') === 'true',
          p_not_applicable_reason: optionalText(form, 'not_applicable_reason'),
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=checklists`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to batch update checklist entries')
      }
    },

    async particularUpdate(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let particularId = parseOptionalInt(optionalText(form, 'particular_id'))
        if (!particularId) throw new ValidationError({ particular_id: 'particular_id is required' })
        let expectedRowVersion = parseOptionalInt(optionalText(form, 'expected_row_version'))
        await client.rpc('job_checklist_particular_update', {
          p_particular_id: particularId,
          p_attr_result: optionalText(form, 'attr_result'),
          p_expected_row_version: expectedRowVersion,
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json(
            { ok: true, rowVersion: expectedRowVersion != null ? expectedRowVersion + 1 : null },
            { headers: { 'Cache-Control': 'no-store' } },
          )
        }
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=checklists`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to update checklist particular')
      }
    },

    async checklistAdHocAdd(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let jobId = await loadJobIdForReport(client, reportId)
        if (!jobId) return notFoundResponse(context, 'Report not found')
        let surveyLineId = parseUuidOrNull(optionalText(form, 'survey_line_id'))
        if (!surveyLineId) throw new ValidationError({ survey_line_id: 'survey_line_id is required' })
        let itemContent = ensureText(form.get('item_content'), 'item_content')
        await client.rpc('job_checklist_add_ad_hoc_entry', {
          p_job_id: jobId,
          p_survey_line_id: surveyLineId,
          p_item_content: itemContent,
          p_reg_reference: optionalText(form, 'reg_reference'),
          p_ship_breakdown_node_id: parseUuidOrNull(optionalText(form, 'ship_breakdown_node_id')),
          p_is_mandatory: optionalText(form, 'is_mandatory') !== 'false',
          p_section_title: optionalText(form, 'section_title') ?? 'Additional / Ad-Hoc Items',
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=checklists`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to add ad-hoc checklist item')
      }
    },

    async checklistCreateFinding(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let entryId = parseOptionalInt(optionalText(form, 'entry_id'))
        if (!entryId) throw new ValidationError({ entry_id: 'entry_id is required' })
        await client.rpc('job_checklist_entry_create_finding', {
          p_entry_id: entryId,
          p_finding_type: optionalText(form, 'finding_type') ?? 'C',
          p_subject: optionalText(form, 'subject'),
          p_body: optionalText(form, 'body'),
          p_due_date: optionalText(form, 'due_date') ?? optionalText(form, 'due_survey_date'),
          p_severity: optionalText(form, 'severity'),
          p_is_private: optionalText(form, 'is_private') === 'true',
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=checklists`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to create finding from checklist item')
      }
    },

    async checklistEvidenceAttach(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let entryId = parseOptionalInt(optionalText(form, 'entry_id'))
        let documentId = parseUuidOrNull(optionalText(form, 'document_id'))
        if (!entryId || !documentId) throw new ValidationError({ document_id: 'entry_id and document_id are required' })
        await client.rpc('job_checklist_evidence_attach', {
          p_entry_id: entryId,
          p_document_id: documentId,
          p_caption: optionalText(form, 'caption'),
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=checklists`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to attach checklist evidence')
      }
    },

    async checklistEvidenceRemove(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let evidenceId = parseUuidOrNull(optionalText(form, 'evidence_id'))
        if (!evidenceId) throw new ValidationError({ evidence_id: 'evidence_id is required' })
        await client.rpc('job_checklist_evidence_remove', { p_evidence_id: evidenceId })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=checklists`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to remove checklist evidence')
      }
    },

    async checklistPostApprovalUpdate(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let entryId = parseOptionalInt(optionalText(form, 'entry_id'))
        let result = ensureText(form.get('result'), 'result')
        if (!entryId) throw new ValidationError({ entry_id: 'entry_id is required' })
        let expectedRowVersion = parseOptionalInt(optionalText(form, 'expected_row_version'))
        await client.rpc('job_checklist_post_approval_update', {
          p_entry_id: entryId,
          p_result: result,
          p_remark: optionalText(form, 'remark'),
          p_not_applicable_reason: optionalText(form, 'not_applicable_reason'),
          p_expected_row_version: expectedRowVersion,
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json(
            { ok: true, rowVersion: expectedRowVersion != null ? expectedRowVersion + 1 : null },
            { headers: { 'Cache-Control': 'no-store' } },
          )
        }
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=checklists`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to update post-approval checklist item')
      }
    },

    async findingUpsert(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let jobId = await loadJobIdForReport(client, reportId)
        if (!jobId) return notFoundResponse(context, 'Report not found')

        await client.rpc('job_report_finding_line_upsert', {
          p_job_id: jobId,
          p_finding_line_id: parseUuidOrNull(optionalText(form, 'finding_line_id')),
          p_finding_comment_id: parseUuidOrNull(optionalText(form, 'finding_comment_id')),
          p_finding_type: optionalText(form, 'finding_type') ?? 'C',
          p_is_private: optionalText(form, 'is_private') === 'true',
          p_due_date: optionalText(form, 'due_date'),
          p_status: optionalText(form, 'status') ?? 'A',
          p_postponed_due_date: optionalText(form, 'postponed_due_date') ?? optionalText(form, 'postponed_survey_date'),
          p_subject: ensureText(form.get('subject'), 'subject'),
          p_body: optionalText(form, 'body'),
          p_regulatory_reference: optionalText(form, 'regulatory_reference'),
          p_severity: optionalText(form, 'severity'),
          p_ship_breakdown_node_id: parseUuidOrNull(optionalText(form, 'ship_breakdown_node_id')),
          p_issued_onboard_at: parseOptionalIsoDateTime(optionalText(form, 'issued_onboard_at')),
          p_flag_concurrence_doc_id: parseUuidOrNull(optionalText(form, 'flag_concurrence_doc_id')),
          p_risk_mitigation: optionalText(form, 'risk_mitigation'),
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=findings`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to save finding')
      }
    },

    async findingRemove(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let findingLineId = parseUuidOrNull(optionalText(form, 'finding_line_id'))
        if (!findingLineId) throw new ValidationError({ finding_line_id: 'finding_line_id is required' })
        await client.rpc('job_report_finding_line_remove', { p_finding_line_id: findingLineId })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=findings`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to remove finding')
      }
    },

    async continuousSurveyUpsert(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let returnTo = safeReturnTo(optionalText(form, 'return_to'), routes.jobReports.detail.href({ reportId }))

      try {
        let jobId = await loadJobIdForReport(client, reportId)
        if (!jobId) return notFoundResponse(context, 'Report not found')
        let sbsiId = parseUuidOrNull(optionalText(form, 'ship_breakdown_survey_item_id'))
        if (!sbsiId) {
          throw new ValidationError({ ship_breakdown_survey_item_id: 'Continuous survey item is required' })
        }
        await client.rpc('job_report_continuous_survey_upsert', {
          p_job_id: jobId,
          p_ship_breakdown_survey_item_id: sbsiId,
          p_action: optionalText(form, 'action') ?? 'credit',
          p_credit_method: optionalText(form, 'credit_method'),
          p_examination_date: optionalText(form, 'examination_date'),
          p_ce_overhaul_date: optionalText(form, 'ce_overhaul_date'),
          p_postpone_to: optionalText(form, 'postpone_to'),
          p_postponement_reason: optionalText(form, 'postponement_reason'),
          p_linked_finding_line_id: parseUuidOrNull(optionalText(form, 'linked_finding_line_id')),
          p_evidence_document_id: parseUuidOrNull(optionalText(form, 'evidence_document_id')),
          p_remarks: optionalText(form, 'remarks'),
          p_expected_row_version: parseOptionalInt(optionalText(form, 'expected_row_version')),
        })
        return redirect(appendQueryParam(returnTo, 'message', 'Continuous survey item saved to job scope.'))
      } catch (error: unknown) {
        if (!isJsonOrProblemRequest(context.request)) {
          return redirect(appendQueryParam(returnTo, 'error', safeActionError(error, 'Failed to save continuous survey item')))
        }
        return reportErrorResponse(context, error, 'Failed to save continuous survey item')
      }
    },

    async continuousSurveyBulkStage(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let returnTo = safeReturnTo(optionalText(form, 'return_to'), routes.jobReports.detail.href({ reportId }))

      try {
        let jobId = await loadJobIdForReport(client, reportId)
        if (!jobId) return notFoundResponse(context, 'Report not found')
        let horizonDays = parseOptionalInt(optionalText(form, 'horizon_days')) ?? 90
        let count = await client.rpc('job_report_continuous_survey_bulk_stage', {
          p_job_id: jobId,
          p_horizon_days: horizonDays,
        })
        let msg = count > 0
          ? `Added ${count} overdue / due-soon continuous survey item(s) to this job.`
          : 'No additional overdue or due-soon continuous survey items to add.'
        return redirect(appendQueryParam(returnTo, 'message', msg))
      } catch (error: unknown) {
        if (!isJsonOrProblemRequest(context.request)) {
          return redirect(appendQueryParam(returnTo, 'error', safeActionError(error, 'Failed to stage due continuous survey items')))
        }
        return reportErrorResponse(context, error, 'Failed to stage due continuous survey items')
      }
    },

    async continuousSurveyRemove(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let returnTo = safeReturnTo(optionalText(form, 'return_to'), routes.jobReports.detail.href({ reportId }))

      try {
        let lineId = parseUuidOrNull(optionalText(form, 'line_id'))
        if (!lineId) throw new ValidationError({ line_id: 'line_id is required' })
        await client.rpc('job_report_continuous_survey_remove', { p_line_id: lineId })
        return redirect(appendQueryParam(returnTo, 'message', 'Continuous survey item removed from job scope.'))
      } catch (error: unknown) {
        if (!isJsonOrProblemRequest(context.request)) {
          return redirect(appendQueryParam(returnTo, 'error', safeActionError(error, 'Failed to remove continuous survey item')))
        }
        return reportErrorResponse(context, error, 'Failed to remove continuous survey item')
      }
    },

    async certificateUpsert(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let jobId = await loadJobIdForReport(client, reportId)
        if (!jobId) return notFoundResponse(context, 'Report not found')

        let actionCode = optionalText(form, 'action_code') ?? 'I'
        let extendedDate = optionalText(form, 'extended_date')
        if (actionCode === 'EX' && !extendedDate) {
          throw new ValidationError({
            extended_date: 'Please specify the Extended Until date when extending a certificate.',
          })
        }

        let endorsementSlot = optionalText(form, 'endorsement_slot')
        let endorsementKind = optionalText(form, 'endorsement_kind')
        let anniversaryIndexRaw = optionalText(form, 'anniversary_index')
        if (endorsementSlot) {
          let [slotKind, slotIdx] = endorsementSlot.split(':')
          endorsementKind = slotKind?.trim() || null
          anniversaryIndexRaw = slotIdx?.trim() || null
        }
        let anniversaryIndex =
          anniversaryIndexRaw && /^[1-4]$/.test(anniversaryIndexRaw)
            ? Number(anniversaryIndexRaw)
            : null

        await client.rpc('job_report_certificate_line_upsert', {
          p_job_id: jobId,
          p_certificate_line_id: parseUuidOrNull(optionalText(form, 'certificate_line_id')),
          p_ref_certificate_id: parseUuidOrNull(optionalText(form, 'ref_certificate_id')),
          p_action_code: actionCode,
          p_cert_code: ensureText(form.get('cert_code'), 'cert_code'),
          p_validity_type: optionalText(form, 'validity_type') ?? 'F',
          p_category: optionalText(form, 'category') ?? 'IC',
          p_internal_category: optionalText(form, 'internal_category') ?? 'CL',
          p_description: optionalText(form, 'description'),
          p_expiry_date: optionalText(form, 'expiry_date'),
          p_extended_date: extendedDate,
          p_issued_onboard_at: parseOptionalIsoDateTime(optionalText(form, 'issued_onboard_at')),
          p_endorsement_kind: endorsementKind,
          p_anniversary_index: anniversaryIndex,
          p_survey_audit_id: parseUuidOrNull(optionalText(form, 'survey_audit_id')),
          p_certificate_template_code: optionalText(form, 'certificate_template_code')?.toUpperCase() ?? null,
          p_form_data: parseCertificateFormData(form),
          p_place_of_issue: optionalText(form, 'place_of_issue'),
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=certificates`))
      } catch (error: unknown) {
        let returnTo = safeReturnTo(optionalText(form, 'return_to'), '')
        if (!isJsonOrProblemRequest(context.request) && returnTo) {
          return redirect(appendQueryParam(returnTo, 'error', safeActionError(error, 'Failed to save certificate action')), 303)
        }
        return reportErrorResponse(context, error, 'Failed to save certificate action')
      }
    },

    async certificateRemove(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let certLineId = parseUuidOrNull(optionalText(form, 'certificate_line_id'))
        if (!certLineId) throw new ValidationError({ certificate_line_id: 'certificate_line_id is required' })
        await client.rpc('job_report_certificate_line_remove', { p_certificate_line_id: certLineId })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=certificates`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to remove certificate action')
      }
    },

    async certificateReplace(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let certLineId = parseUuidOrNull(optionalText(form, 'certificate_line_id'))
        if (!certLineId) throw new ValidationError({ certificate_line_id: 'certificate_line_id is required' })
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('job_certificate_line_withdraw_and_replace', {
          p_certificate_line_id: certLineId,
          p_reason: reason,
          p_action_code: optionalText(form, 'action_code'),
          p_cert_code: optionalText(form, 'cert_code'),
          p_validity_type: optionalText(form, 'validity_type'),
          p_category: optionalText(form, 'category'),
          p_internal_category: optionalText(form, 'internal_category'),
          p_description: optionalText(form, 'description'),
          p_expiry_date: optionalText(form, 'expiry_date'),
          p_extended_date: optionalText(form, 'extended_date'),
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=certificates`))
      } catch (error: unknown) {
        let returnTo = safeReturnTo(optionalText(form, 'return_to'), '')
        if (!isJsonOrProblemRequest(context.request) && returnTo) {
          return redirect(
            appendQueryParam(returnTo, 'error', safeActionError(error, 'Failed to withdraw and replace locked certificate')),
            303,
          )
        }
        return reportErrorResponse(context, error, 'Failed to withdraw and replace locked certificate')
      }
    },

    async certificatePdf(context) {
      requireRole(context, INTERNAL_REPORT_ROLES)
      let lineId = parseUuidOrNull(context.params.lineId)
      if (!lineId) throw notFoundResponse(context)
      let client = getPgrst(context)
      let origin = new URL(context.request.url).origin
      return buildCertificatePdfResponse(client, origin, { certificateLineId: lineId })
    },

    async onboardApprove(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rowVersion = parseOptionalInt(optionalText(form, 'row_version'))
        if (!rowVersion) throw new ValidationError({ row_version: 'Valid row_version is required' })
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('job_report_onboard_approve', {
          p_job_report_id: reportId,
          p_expected_row_version: rowVersion,
          p_reason: reason,
          p_issued_place: optionalText(form, 'issued_place'),
          p_class_status: optionalText(form, 'class_status'),
          p_master_name: optionalText(form, 'master_name'),
          p_master_rank: optionalText(form, 'master_rank'),
          p_remarks: optionalText(form, 'remarks'),
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=review`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to issue onboard survey statement and grant Stage 1 approval')
      }
    },

    async statementAcknowledge(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let statementId = parseUuidOrNull(optionalText(form, 'statement_id'))
        if (!statementId) throw new ValidationError({ statement_id: 'Valid statement_id is required' })
        let masterName = optionalText(form, 'master_name')
        if (!masterName) throw new ValidationError({ master_name: 'Master or representative name is required' })
        let signedDocRaw = optionalText(form, 'signed_document_id')
        let signedDocumentId = signedDocRaw ? parseUuidOrNull(signedDocRaw) : null
        if (signedDocRaw && !signedDocumentId) {
          throw new ValidationError({ signed_document_id: 'Invalid signed_document_id' })
        }
        await client.rpc('job_survey_statement_acknowledge', {
          p_statement_id: statementId,
          p_master_name: masterName,
          p_master_rank: optionalText(form, 'master_rank') ?? 'Master',
          p_signed_document_id: signedDocumentId,
          p_notes: optionalText(form, 'notes'),
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=review`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to record Master acknowledgment for survey statement')
      }
    },

    async statementReissue(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('job_survey_statement_reissue', {
          p_job_report_id: reportId,
          p_reason: reason,
          p_issued_place: optionalText(form, 'issued_place'),
          p_class_status: optionalText(form, 'class_status'),
          p_master_name: optionalText(form, 'master_name'),
          p_master_rank: optionalText(form, 'master_rank'),
          p_remarks: optionalText(form, 'remarks'),
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=review`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to issue revised onboard survey statement')
      }
    },

    async submit(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rowVersion = parseOptionalInt(optionalText(form, 'row_version'))
        if (!rowVersion) throw new ValidationError({ row_version: 'Valid row_version is required' })
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('job_report_submit', {
          p_job_report_id: reportId,
          p_expected_row_version: rowVersion,
          p_reason: reason,
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=review`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to submit report')
      }
    },

    async countersign(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rowVersion = parseOptionalInt(optionalText(form, 'row_version'))
        if (!rowVersion) throw new ValidationError({ row_version: 'Valid row_version is required' })
        let decision = ensureText(form.get('decision'), 'decision')
        await client.rpc('job_report_countersign', {
          p_job_report_id: reportId,
          p_expected_row_version: rowVersion,
          p_decision: decision,
          p_notes: optionalText(form, 'notes'),
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=review`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to countersign report')
      }
    },

    async review(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rowVersion = parseOptionalInt(optionalText(form, 'row_version'))
        if (!rowVersion) throw new ValidationError({ row_version: 'Valid row_version is required' })
        let decision = ensureText(form.get('decision'), 'decision')
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('job_report_review', {
          p_job_report_id: reportId,
          p_expected_row_version: rowVersion,
          p_decision: decision,
          p_reason: reason,
          p_notes: optionalText(form, 'notes'),
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=review`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to review report')
      }
    },

    async release(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rowVersion = parseOptionalInt(optionalText(form, 'row_version'))
        if (!rowVersion) throw new ValidationError({ row_version: 'Valid row_version is required' })
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('job_report_release', {
          p_job_report_id: reportId,
          p_expected_row_version: rowVersion,
          p_reason: reason,
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=review`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to release report')
      }
    },

    async approveAndRelease(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rowVersion = parseOptionalInt(optionalText(form, 'row_version'))
        if (!rowVersion) throw new ValidationError({ row_version: 'Valid row_version is required' })
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('job_report_approve_and_release', {
          p_job_report_id: reportId,
          p_expected_row_version: rowVersion,
          p_reason: reason,
          p_notes: optionalText(form, 'notes'),
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), `${routes.jobReports.detail.href({ reportId })}?tab=review`))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to approve and release report')
      }
    },

    async amend(context) {
      requireRole(context, REPORT_WRITE_ROLES)
      let reportId = parseUuidOrNull(context.params.reportId)
      if (!reportId) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let jobId = await loadJobIdForReport(client, reportId)
        if (!jobId) return notFoundResponse(context, 'Report not found')
        let reasonCode = ensureText(form.get('reason_code'), 'reason_code')
        let newReportId = await client.rpc('job_report_open_amendment', {
          p_job_id: jobId,
          p_reason_code: reasonCode,
          p_reason_text: optionalText(form, 'reason_text'),
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), routes.jobReports.detail.href({ reportId: newReportId })))
      } catch (error: unknown) {
        return reportErrorResponse(context, error, 'Failed to open amendment revision')
      }
    },

  },
})
