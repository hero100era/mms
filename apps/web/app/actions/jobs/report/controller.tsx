import { commands } from './commands.ts'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'
import { routes } from '../../../routes.ts'
import { parsePaginationParams, sliceForPage } from '../../../lib/pagination.ts'
import { buildCertificatePdfResponse } from '../../../certificates/certificate-pdf-http.ts'
import { forbiddenResponse, getPgrst, notFoundResponse, render, requireRole } from '../../context.ts'
import { actionStatusFor, isJsonOrProblemRequest, mutationProtocolResponse, safeActionError } from '../../errors.ts'
import { parseUuidOrNull, safeReturnTo } from '../../utils.ts'
import { ensureText, optionalText, parseOptionalUtcDateTime, validateReason, ValidationError } from '../../validation.ts'
import { softLoad, softLoadValue } from '../../soft-load.ts'
import { INTERNAL_JOB_ROLES as INTERNAL_REPORT_ROLES, JOB_WRITE_ROLES as REPORT_WRITE_ROLES } from '../../../auth/capabilities.ts'
import { renderJobReportHtml, renderOnboardStatementHtml } from '../../../jobs/report-renderer.ts'
import { renderOnboardStatementPdf } from '../../../jobs/statement-pdf-renderer.ts'
import type { JobReportDetailPayload } from './types.ts'
import { ReportWorklistPage } from './pages/worklist.tsx'
import { ClientReportsPage } from './pages/client-reports.tsx'
import { ReportWorkbenchPage, type ReportWorkbenchTab } from './pages/workbench.tsx'
import {
  appendQueryParam,
  loadJobIdForReport,
  parseCertificateFormData,
  parseOptionalBoolField,
  parseOptionalInt,
  parseOptionalIsoDateTime,
  reportErrorResponse,
  VALID_SCOPES,
  VALID_TABS,
} from './shared.ts'

export default createController(routes.jobReports, {
  actions: {
    async worklist(context) {
      let auth = requireRole(context, INTERNAL_REPORT_ROLES)
      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)
      let rawScope = url.searchParams.get('scope') ?? 'all'
      let scope = VALID_SCOPES.has(rawScope) ? rawScope : 'all'

      let { page, pageSize } = parsePaginationParams(url.searchParams)
      let rows = await client.rpc('job_report_worklist', { p_scope: scope })
      let paged = sliceForPage(rows || [], page, pageSize)
      return render(
        context,
        <ReportWorklistPage
          scope={scope}
          rows={paged.items}
          pagination={paged.pagination}
          role={auth.activeRole}
        />,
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
        let jobDetail = await client.rpc('job_detail', { p_job_id: rawDetail.job.id })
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
        let jobDetail = await client.rpc('job_detail', { p_job_id: rawDetail.job.id })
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
        admissionGateRes,
        priorSurveysRes,
        shipRowsRes,
        certAssessmentsRes,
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
        softLoad(
          context,
          'class admission gate status',
          () => client.rpc('class_admission_gate_status', { p_job_report_id: reportId }),
          null,
        ),
        softLoad(
          context,
          'prior surveys',
          () => client.select('job_report_prior_surveys', { report_id: `eq.${reportId}`, order: 'cert_code.asc,survey_code.asc' }),
          [],
        ),
        softLoad(
          context,
          'ship detail',
          () => (reportShipId ? client.select('ships', { id: `eq.${reportShipId}`, limit: '1' }) : Promise.resolve([])),
          [],
        ),
        softLoad(
          context,
          'ship applicability assessments',
          () =>
            reportShipId
              ? client.select('ship_applicability_assessments', {
                  ship_id: `eq.${reportShipId}`,
                  order: 'revision_no.desc',
                  limit: '1',
                })
              : Promise.resolve([]),
          [],
        ),
      ])
      let shipFlagCode = shipRowsRes.data?.[0]?.flag_code ?? null
      let latestAssessmentId = certAssessmentsRes.data?.[0]?.id ?? null
      let [applicabilityDecisionsRes, flagCertMatricesRes] = await Promise.all([
        softLoad(
          context,
          'ship applicability decisions',
          () =>
            latestAssessmentId
              ? client.select('ship_applicability_decisions', {
                  assessment_id: `eq.${latestAssessmentId}`,
                  target_kind: 'eq.certificate',
                  order: 'target_code.asc',
                })
              : Promise.resolve([]),
          [],
        ),
        softLoad(
          context,
          'flag certificate matrix',
          () =>
            shipFlagCode
              ? client.select('flag_cert_matrices', {
                  flag_code: `eq.${shipFlagCode}`,
                  instrument_status: 'eq.active',
                  order: 'cert_code.asc',
                })
              : Promise.resolve([]),
          [],
        ),
      ])
      let amendmentReasons = amendmentReasonsRes.data
      let admissionGateStatus = admissionGateRes.data
      let priorSurveys = priorSurveysRes.data
      let surveyCatalog = surveyCatalogRes.data
      let certificateTypes = certificateTypesRes.data
      let checklistTemplates = checklistTemplatesRes.data
      let certificateTemplates = certificateTemplatesRes.data
      let shipCertificateData = shipCertificateDataRes.data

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
          shipFlagCode={shipFlagCode}
          certificateTypes={certificateTypes || []}
          applicabilityDecisions={applicabilityDecisionsRes.data || []}
          flagCertMatrices={flagCertMatricesRes.data || []}
          certificateTemplates={certificateTemplates || []}
          shipCertificateData={shipCertificateData || []}
          checklistTemplates={checklistTemplates || []}
          admissionGateStatus={admissionGateStatus}
          priorSurveys={priorSurveys || []}
          message={message}
          error={error}
        />,
      )
    },

    ...commands,
  },
})
