import { commands } from './commands.ts'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { buildCertificatePdfResponse } from '../../../certificates/certificate-pdf-http.ts'
import { forbiddenResponse, getPgrst, notFoundResponse, render, requireRole } from '../../context.ts'
import { actionStatusFor, isJsonOrProblemRequest, mutationProtocolResponse, safeActionError } from '../../errors.ts'
import { parseUuidOrNull, safeReturnTo } from '../../utils.ts'
import { ensureText, optionalText, parseLocalDateTimeWithOffset, validateReason, ValidationError } from '../../validation.ts'
import { formatDegradedBanner, softLoad , softLoadValue } from '../../soft-load.ts'
import { INTERNAL_JOB_ROLES as INTERNAL_REPORT_ROLES, JOB_WRITE_ROLES as REPORT_WRITE_ROLES } from '../../../auth/capabilities.ts'
import { renderJobReportHtml, renderOnboardStatementHtml } from '../../../jobs/report-renderer.ts'
import { renderOnboardStatementPdf } from '../../../jobs/statement-pdf-renderer.ts'
import type { JobReportDetailPayload } from './types.ts'
import { ReportWorklistPage } from './pages/worklist.tsx'
import { ClientReportsPage } from './pages/client-reports.tsx'
import { ReportWorkbenchPage, type ReportWorkbenchTab } from './pages/workbench.tsx'



export const VALID_SCOPES = new Set([
  'all',
  'my_drafts',
  'awaiting_countersign',
  'awaiting_review',
  'awaiting_release',
  'overdue',
])

export const VALID_TABS = new Set<ReportWorkbenchTab>([
  'survey_lines',
  'checklists',
  'findings',
  'certificates',
  'review',
])

export function parseOptionalInt(raw: string | null): number | null {
  if (!raw) return null
  let n = Number.parseInt(raw, 10)
  return Number.isInteger(n) ? n : null
}

export function parseOptionalBoolField(form: FormData, name: string): boolean | null {
  let values = form
    .getAll(name)
    .map((v) => (typeof v === 'string' ? v.trim() : ''))
    .filter((v) => v.length > 0)
  if (values.length === 0) return null
  return values.includes('true')
}

export function appendQueryParam(path: string, key: 'message' | 'error', value: string): string {
  let url = new URL(path, 'http://localhost')
  url.searchParams.set(key, value)
  return `${url.pathname}${url.search}${url.hash}`
}

export function parseOptionalIsoDateTime(
  raw: string | null,
  utcOffsetMinutes: number | null = null,
  fieldName = 'issued_onboard_at',
): string | null {
  if (!raw || raw.trim() === '') return null
  return parseLocalDateTimeWithOffset(raw, utcOffsetMinutes, fieldName).isoUtc
}

export function reportErrorResponse(context: Parameters<typeof forbiddenResponse>[0], error: unknown, fallback: string) {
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

export async function loadJobIdForReport(
  client: ReturnType<typeof getPgrst>,
  reportId: string,
): Promise<string | null> {
  let detail = (await client.rpc('job_report_detail', {
    p_job_report_id: reportId,
  })) as JobReportDetailPayload | null
  return detail?.job?.id ?? null
}


export function parseCertificateFormData(form: FormData): Record<string, unknown> | null {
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
