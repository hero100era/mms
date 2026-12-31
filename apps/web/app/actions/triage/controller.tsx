import { softLoadValue } from '../../lib/load.ts'
import { createController } from 'remix/router'
import type { JobAssignableStaffRow, PgrstClient } from '@mms/pgrst-client'
import type { AppContext } from '../../router.ts'
import { routes } from '../../routes.ts'
import { buildPaginationState, parsePaginationParams } from '../../lib/pagination.ts'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'
import { getPgrst, render, requireAuth, requireRole, forbiddenResponse, notFoundResponse } from '../context.ts'
import { TriageDetailPage } from '../requests/pages/triage-detail.tsx'
import { TriageQueuePage } from '../requests/pages/triage-queue.tsx'
import { parseUuidOrNull } from '../utils.ts'
import { actionStatusFor, mutationProtocolResponse, safeActionError } from '../errors.ts'
import {
  optionalText,
  requireBoundedReason,
  requireUuid,
} from '../validation.ts'
import { loadSurveyDetail } from '../requests/loaders.ts'
import { TRIAGE_ROLES } from '../roles.ts'

async function loadAssignableStaffByJob(
  context: Parameters<typeof getPgrst>[0],
  client: PgrstClient,
  role: string,
  jobs: Array<{ id: string; job_status: string }> | undefined,
): Promise<Record<string, JobAssignableStaffRow[]>> {
  if (!jobs || jobs.length === 0 || !(TRIAGE_ROLES as readonly string[]).includes(role)) {
    return {}
  }
  let degradedLabels: string[] = []
  let entries = await Promise.all(
    jobs.map(async (job) => {
      if (job.job_status !== 'draft' && job.job_status !== 'assigned') {
        return [job.id, [] as JobAssignableStaffRow[]] as const
      }
      let staff = await softLoadValue(context, 'job_assignable_staff', () => client.rpc('job_assignable_staff', { p_job_id: job.id }), [], degradedLabels)
      return [job.id, Array.isArray(staff) ? staff : []] as const
    }),
  )
  return Object.fromEntries(entries)
}

async function runTriageMutation(
  context: AppContext,
  fn: (id: string, form: FormData, client: PgrstClient) => Promise<void>,
): Promise<Response> {
  let auth = requireRole(context, TRIAGE_ROLES)
  let id = parseUuidOrNull(context.params.id)
  if (!id) throw notFoundResponse(context)
  let client = getPgrst(context)
  let form = (await context.get(FormData)) as FormData

  try {
    await fn(id, form, client)
    return redirect(routes.triage.detail.href({ id }))
  } catch (error: unknown) {
    let protocolResponse = mutationProtocolResponse(context, error, {
      privilegeResponse: () => forbiddenResponse(context, 'Insufficient triage authority'),
      notFoundResponse: () => new Response('Not Found', { status: 404 }),
    })
    if (protocolResponse) return protocolResponse
    let errMsg = safeActionError(error, 'Triage action failed')
    let detail = await loadSurveyDetail(client, id, { includeStations: true, includeAudit: true })
    if (detail) {
      let assignableStaffByJob = await loadAssignableStaffByJob(context, client, auth.activeRole, detail.jobs)
      return render(
        context,
        <TriageDetailPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          request={detail.request}
          versions={detail.versions}
          stations={detail.stations}
          auditEvents={detail.auditEvents}
          jobs={detail.jobs ?? []}
          assignableStaffByJob={assignableStaffByJob}
          error={errMsg}
        />,
        { status: actionStatusFor(error) },
      )
    }
    return new Response(errMsg, { status: actionStatusFor(error) })
  }
}

export default createController(routes.triage, {
  actions: {
    async queue(context) {
      let auth = requireAuth(context)
      if (auth.kind === 'external' || auth.activeRole === 'ext_user') {
        return forbiddenResponse(context, 'Triage queue is restricted to internal staff')
      }

      let client = getPgrst(context)
      let url: URL = context.url ?? new URL(context.request.url)
      let statusFilter = url.searchParams.get('status') || 'all'
      let allowedFilters = ['all', 'submitted', 'clarification_requested', 'accepted', 'rejected']
      if (!allowedFilters.includes(statusFilter)) {
        statusFilter = 'all'
      }

      let { page, pageSize, limit, offset } = parsePaginationParams(url.searchParams)
      let queryOpts: Record<string, string> = {
        order: 'created_at.desc,id.desc',
        limit: String(limit),
        offset: String(offset),
      }
      if (statusFilter !== 'all') {
        queryOpts.status = `eq.${statusFilter}`
      }

      let { items: requests, total } = await client.selectWithCount('survey_requests', queryOpts)
      let pagination = buildPaginationState(total, page, pageSize)

      return render(
        context,
        <TriageQueuePage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          requests={requests}
          currentFilter={statusFilter}
          pagination={pagination}
        />,
      )
    },
    async detail(context) {
      let auth = requireAuth(context)
      if (auth.kind === 'external' || auth.activeRole === 'ext_user') {
        return forbiddenResponse(context, 'Triage is restricted to internal staff')
      }

      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let client = getPgrst(context)

      let detail = await loadSurveyDetail(client, id, { includeStations: true, includeAudit: true })
      if (!detail) {
        return notFoundResponse(context, 'Survey request not found')
      }
      let assignableStaffByJob = await loadAssignableStaffByJob(context, client, auth.activeRole, detail.jobs)

      return render(
        context,
        <TriageDetailPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          request={detail.request}
          versions={detail.versions}
          stations={detail.stations}
          auditEvents={detail.auditEvents}
          jobs={detail.jobs ?? []}
          assignableStaffByJob={assignableStaffByJob}
        />,
      )
    },
    async accept(context) {
      return runTriageMutation(context, async (id, form, client) => {
        let reason = requireBoundedReason(form, 'reason', 5)
        let notes = optionalText(form, 'triage_notes')
        await client.rpc('survey_request_accept', {
          p_id: id,
          p_reason: reason,
          p_triage_notes: notes || undefined,
        })
      })
    },
    async clarify(context) {
      return runTriageMutation(context, async (id, form, client) => {
        let reason = requireBoundedReason(form, 'reason', 5)
        let notes = optionalText(form, 'notes')
        await client.rpc('survey_request_request_clarification', {
          p_id: id,
          p_reason: reason,
          p_notes: notes || undefined,
        })
      })
    },
    async reject(context) {
      return runTriageMutation(context, async (id, form, client) => {
        let reason = requireBoundedReason(form, 'reason', 5)
        let notes = optionalText(form, 'notes')
        await client.rpc('survey_request_reject', {
          p_id: id,
          p_reason: reason,
          p_notes: notes || undefined,
        })
      })
    },
    async transfer(context) {
      return runTriageMutation(context, async (id, form, client) => {
        let newOfficeUnitId = requireUuid(form, 'new_office_unit_id')
        let reason = requireBoundedReason(form, 'reason', 5)
        await client.rpc('survey_request_transfer', {
          p_id: id,
          p_new_office_unit_id: newOfficeUnitId,
          p_reason: reason,
        })
      })
    },
  },
})
