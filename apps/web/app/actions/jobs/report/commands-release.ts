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


type ControllerType = ReturnType<typeof createController<typeof routes.jobReports>>
type ActionMap = Parameters<typeof createController<typeof routes.jobReports>>[1]['actions']

export const commandsPartB: Pick<ActionMap, 'continuousSurveyBulkStage' | 'continuousSurveyRemove' | 'certificateUpsert' | 'certificateRemove' | 'certificateReplace' | 'certificatePdf' | 'onboardApprove' | 'statementAcknowledge' | 'statementReissue' | 'submit' | 'countersign' | 'review' | 'release' | 'approveAndRelease' | 'amend'> = {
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
          p_expected_row_version: parseOptionalInt(optionalText(form, 'expected_row_version')),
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

}
