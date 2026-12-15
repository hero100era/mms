import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'
import type { JobType } from '@mms/pgrst-client'

import { routes } from '../../routes.ts'
import { forbiddenResponse, getPgrst, notFoundResponse, render, requireRole } from '../context.ts'
import { actionStatusFor, mutationProtocolResponse, safeActionError } from '../errors.ts'
import { parseUuidOrNull, safeReturnTo } from '../utils.ts'
import { ensureText, optionalText, requireRowVersion, validateReason, validateUuid, ValidationError } from '../validation.ts'
import { JobsListPage } from './pages/list.tsx'
import { NewJobPage } from './pages/new.tsx'
import { streamDetailHref } from '../../jobs/streams.ts'
import { renderUnifiedJobDetail } from './stream-controller.tsx'

const INTERNAL_JOB_ROLES = [
  'int_viewer',
  'int_surveyor',
  'int_auditor',
  'int_coordinator',
  'int_manager',
  'int_compliance',
  'int_training',
  'int_finance',
  'int_sysadmin',
] as const

const JOB_WRITE_ROLES = ['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager'] as const
const JOB_ASSIGN_ROLES = ['int_coordinator', 'int_manager'] as const
const VALID_JOB_TYPES = new Set<JobType>(['survey', 'audit', 'mc_testing', 'newbuilding', 'pac', 'manual_support'])

function parseDateTime(raw: string): string {
  let trimmed = raw.trim()
  let d = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?$/.test(trimmed)
    ? new Date(`${trimmed}Z`)
    : new Date(trimmed)
  if (Number.isNaN(d.getTime())) {
    throw new ValidationError({ date: 'Invalid date/time format' })
  }
  return d.toISOString()
}

export default createController(routes.jobs, {
  actions: {
    async index(context) {
      let auth = requireRole(context, INTERNAL_JOB_ROLES)
      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)
      let rawType = url.searchParams.get('job_type') ?? 'all'
      let currentType = VALID_JOB_TYPES.has(rawType as JobType) ? rawType : 'all'

      let params: Record<string, string> = { order: 'created_at.desc', limit: '100' }
      if (currentType !== 'all') {
        params.job_type = `eq.${currentType}`
      }
      let jobs = await client.select('jobs', params)

      return render(
        context,
        <JobsListPage role={auth.activeRole} jobs={jobs || []} currentType={currentType} />,
      )
    },

    async new(context) {
      requireRole(context, JOB_WRITE_ROLES)
      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)
      let rawType = url.searchParams.get('job_type') ?? 'survey'
      let defaultJobType: JobType = VALID_JOB_TYPES.has(rawType as JobType) ? (rawType as JobType) : 'survey'
      let defaultParentJobId = parseUuidOrNull(url.searchParams.get('parent_job_id')) ?? undefined

      let [ships, orgs, units, parentJobs] = await Promise.all([
        client.select('ships', { order: 'name.asc' }),
        client.select('organizations', { order: 'name.asc' }),
        client.select('org_units', { active: 'eq.true', order: 'name.asc' }),
        client.select('jobs', { job_type: 'eq.newbuilding', order: 'created_at.desc', limit: '50' }),
      ])

      return render(
        context,
        <NewJobPage
          csrf={getCsrfToken(context)}
          defaultJobType={defaultJobType}
          defaultParentJobId={defaultParentJobId}
          ships={ships || []}
          orgs={orgs || []}
          units={units || []}
          parentJobs={parentJobs || []}
        />,
      )
    },

    async create(context) {
      requireRole(context, JOB_WRITE_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rawJobType = ensureText(form.get('job_type'), 'job_type') as JobType
        if (!VALID_JOB_TYPES.has(rawJobType)) {
          throw new ValidationError({ job_type: 'Invalid job_type' })
        }
        let officeUnitId = validateUuid(optionalText(form, 'office_unit_id') ?? '', 'office_unit_id')
        let shipId = parseUuidOrNull(optionalText(form, 'ship_id'))
        let orgId = parseUuidOrNull(optionalText(form, 'org_id'))
        let parentJobId = parseUuidOrNull(optionalText(form, 'parent_job_id'))
        let description = ensureText(form.get('description'), 'description')
        let location = optionalText(form, 'location')
        let reason = validateReason(optionalText(form, 'reason') ?? 'Operational job opened')

        let stagedPayload: Record<string, unknown> | null = null
        if (rawJobType === 'manual_support') {
          let actionKind = optionalText(form, 'ms_action_kind')
          if (!actionKind) {
            throw new ValidationError({ ms_action_kind: 'Select a manual_support action kind' })
          }
          stagedPayload = {
            action_kind: actionKind,
            ...(shipId ? { ship_id: shipId } : {}),
            ...(orgId ? { org_id: orgId } : {}),
            ...(optionalText(form, 'ms_new_status') ? { new_status: optionalText(form, 'ms_new_status') } : {}),
            ...(optionalText(form, 'ms_finding_id') ? { finding_id: optionalText(form, 'ms_finding_id') } : {}),
            ...(optionalText(form, 'ms_subject') ? { subject: optionalText(form, 'ms_subject') } : {}),
          }
        }

        let newJobId = await client.rpc('job_create', {
          p_job_type: rawJobType,
          p_office_unit_id: officeUnitId,
          p_ship_id: shipId,
          p_org_id: orgId,
          p_parent_job_id: parentJobId,
          p_handling_unit_id: null,
          p_description: description,
          p_location: location,
          p_staged_payload: stagedPayload,
          p_reason: reason,
        })

        return redirect(streamDetailHref(rawJobType, newJobId))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse

        let [ships, orgs, units, parentJobs] = await Promise.all([
          client.select('ships', { order: 'name.asc' }),
          client.select('organizations', { order: 'name.asc' }),
          client.select('org_units', { active: 'eq.true', order: 'name.asc' }),
          client.select('jobs', { job_type: 'eq.newbuilding', order: 'created_at.desc', limit: '50' }),
        ])
        return render(
          context,
          <NewJobPage
            csrf={getCsrfToken(context)}
            defaultJobType="survey"
            ships={ships || []}
            orgs={orgs || []}
            units={units || []}
            parentJobs={parentJobs || []}
            error={safeActionError(error, 'Failed to create operational job')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async detail(context) {
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      return renderUnifiedJobDetail(context, id)
    },

    async assign(context) {
      requireRole(context, JOB_ASSIGN_ROLES)
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rowVersion = requireRowVersion(form)
        let leadUserId = validateUuid(optionalText(form, 'lead_user_id') ?? '', 'lead_user_id')
        let reviewerUserId = validateUuid(optionalText(form, 'reviewer_user_id') ?? '', 'reviewer_user_id')
        let participantIds = form
          .getAll('participant_ids')
          .map((v) => parseUuidOrNull(String(v)))
          .filter((v): v is string => Boolean(v))
        let reason = validateReason(optionalText(form, 'reason') ?? 'Assigned lead and reviewer')

        await client.rpc('job_assign', {
          p_job_id: id,
          p_expected_row_version: rowVersion,
          p_lead_user_id: leadUserId,
          p_reviewer_user_id: reviewerUserId,
          p_participant_ids: participantIds,
          p_reason: reason,
        })
        let returnTo = safeReturnTo(optionalText(form, 'return_to'), routes.jobs.detail.href({ id }))
        return redirect(returnTo)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
          notFoundResponse: () => notFoundResponse(context, 'Job not found'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to assign job'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },

    async reassignLead(context) {
      requireRole(context, JOB_ASSIGN_ROLES)
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rowVersion = requireRowVersion(form)
        let newLeadUserId = validateUuid(optionalText(form, 'new_lead_user_id') ?? '', 'new_lead_user_id')
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('job_reassign_lead', {
          p_job_id: id,
          p_expected_row_version: rowVersion,
          p_new_lead_user_id: newLeadUserId,
          p_reason: reason,
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), routes.jobs.detail.href({ id })))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to reassign lead'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },

    async reassignReviewer(context) {
      requireRole(context, JOB_ASSIGN_ROLES)
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rowVersion = requireRowVersion(form)
        let newReviewerUserId = validateUuid(optionalText(form, 'new_reviewer_user_id') ?? '', 'new_reviewer_user_id')
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('job_reassign_reviewer', {
          p_job_id: id,
          p_expected_row_version: rowVersion,
          p_new_reviewer_user_id: newReviewerUserId,
          p_reason: reason,
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), routes.jobs.detail.href({ id })))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to reassign reviewer'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },

    async updateDescription(context) {
      requireRole(context, JOB_WRITE_ROLES)
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rowVersion = requireRowVersion(form)
        let description = optionalText(form, 'description')
        if (description && description.length > 200) {
          throw new ValidationError({ description: 'Job description must be at most 200 characters' })
        }
        let reason = optionalText(form, 'reason') ?? 'Updated job description'
        await client.rpc('job_update_description', {
          p_job_id: id,
          p_expected_row_version: rowVersion,
          p_description: description,
          p_reason: reason,
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), routes.jobs.detail.href({ id })))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
          notFoundResponse: () => notFoundResponse(context, 'Job not found'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to update job description'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },

    async updateDates(context) {
      requireRole(context, JOB_WRITE_ROLES)
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rowVersion = requireRowVersion(form)
        let commencedDate = optionalText(form, 'commenced_date')
        let completedDate = optionalText(form, 'completed_date')
        let location = optionalText(form, 'location')
        if (commencedDate && completedDate && completedDate < commencedDate) {
          throw new ValidationError({ completed_date: 'Completion date cannot precede start date' })
        }
        if (location && location.length > 100) {
          throw new ValidationError({ location: 'Location must be at most 100 characters' })
        }
        let reason = optionalText(form, 'reason') ?? 'Updated job dates'
        await client.rpc('job_update_dates', {
          p_job_id: id,
          p_expected_row_version: rowVersion,
          p_commenced_date: commencedDate,
          p_completed_date: completedDate,
          p_location: location,
          p_reason: reason,
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), routes.jobs.detail.href({ id })))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
          notFoundResponse: () => notFoundResponse(context, 'Job not found'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to update job dates'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },

    async start(context) {
      requireRole(context, JOB_WRITE_ROLES)
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rowVersion = requireRowVersion(form)
        let reason = optionalText(form, 'reason') ?? 'Job execution started'
        await client.rpc('job_start', {
          p_job_id: id,
          p_expected_row_version: rowVersion,
          p_reason: reason,
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), routes.jobs.detail.href({ id })))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to start job'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },

    async submitReview(context) {
      requireRole(context, JOB_WRITE_ROLES)
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rowVersion = requireRowVersion(form)
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('job_submit_for_review', {
          p_job_id: id,
          p_expected_row_version: rowVersion,
          p_reason: reason,
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), routes.jobs.detail.href({ id })))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to submit job for review'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },

    async review(context) {
      requireRole(context, JOB_WRITE_ROLES)
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rowVersion = requireRowVersion(form)
        let decision = ensureText(form.get('decision'), 'decision')
        if (decision !== 'approve' && decision !== 'request_revision') {
          throw new ValidationError({ decision: 'Invalid review decision' })
        }
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        let notes = optionalText(form, 'notes')
        await client.rpc('job_review_submit', {
          p_job_id: id,
          p_expected_row_version: rowVersion,
          p_decision: decision,
          p_reason: reason,
          p_notes: notes,
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), routes.jobs.detail.href({ id })))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to submit technical review'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },

    async attendance(context) {
      requireRole(context, JOB_WRITE_ROLES)
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let mode = ensureText(form.get('attendance_mode'), 'attendance_mode') as
          | 'onboard_afloat'
          | 'drydock'
          | 'in_water'
          | 'yard_site'
          | 'factory'
          | 'remote'
        let attendedFrom = parseDateTime(ensureText(form.get('attended_from'), 'attended_from'))
        let attendedTo = parseDateTime(ensureText(form.get('attended_to'), 'attended_to'))
        await client.rpc('job_attendance_add', {
          p_job_id: id,
          p_attended_from: attendedFrom,
          p_attended_to: attendedTo,
          p_attendance_mode: mode,
          p_port_code: optionalText(form, 'port_code'),
          p_location_detail: optionalText(form, 'location_detail'),
          p_boarding_evidence_doc_id: parseUuidOrNull(optionalText(form, 'boarding_evidence_doc_id')),
          p_notes: optionalText(form, 'notes'),
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), routes.jobs.detail.href({ id })))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to record attendance'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },

    async billing(context) {
      requireRole(context, [...JOB_WRITE_ROLES, 'int_finance'])
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let feeType = ensureText(form.get('fee_type'), 'fee_type') as
          | 'intake_fee'
          | 'attendance_hourly'
          | 'statutory_certificate_fee'
          | 'plan_appraisal_fee'
          | 'manual_support_fee'
          | 'travel_disbursement'
        let amount = Number(ensureText(form.get('amount'), 'amount'))
        if (!Number.isFinite(amount) || amount < 0) {
          throw new ValidationError({ amount: 'Amount must be a non-negative number' })
        }
        await client.rpc('job_billing_milestone_add', {
          p_job_id: id,
          p_fee_type: feeType,
          p_amount: amount,
          p_currency: optionalText(form, 'currency') ?? 'USD',
          p_description: optionalText(form, 'description'),
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), routes.jobs.detail.href({ id })))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to add billing milestone'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },

    async findingPostpone(context) {
      requireRole(context, ['int_surveyor', 'int_auditor', 'int_manager'])
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let newDueDate = ensureText(form.get('new_due_date'), 'new_due_date')
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        let riskMitigation = ensureText(form.get('risk_mitigation'), 'risk_mitigation')
        let flagDocId = parseUuidOrNull(optionalText(form, 'flag_concurrence_doc_id'))
        await client.rpc('finding_comment_postpone', {
          p_finding_id: id,
          p_new_due_date: newDueDate,
          p_reason: reason,
          p_risk_mitigation: riskMitigation,
          p_flag_concurrence_doc_id: flagDocId,
        })
        return new Response(JSON.stringify({ ok: true, id }), {
          status: 200,
          headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
        })
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to postpone finding'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },

    async findingClose(context) {
      requireRole(context, ['int_surveyor', 'int_auditor', 'int_manager'])
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let closingJobId = validateUuid(optionalText(form, 'closing_job_id') ?? '', 'closing_job_id')
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        let evidenceDocId = parseUuidOrNull(optionalText(form, 'evidence_doc_id'))
        await client.rpc('finding_comment_close', {
          p_finding_id: id,
          p_closing_job_id: closingJobId,
          p_reason: reason,
          p_evidence_doc_id: evidenceDocId,
        })
        return new Response(JSON.stringify({ ok: true, id }), {
          status: 200,
          headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
        })
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to close finding'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },

    async participantSet(context) {
      requireRole(context, ['int_coordinator', 'int_manager', 'int_compliance', 'int_surveyor', 'int_auditor'])
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let targetUserId = validateUuid(optionalText(form, 'user_id') ?? '', 'user_id')
        let mode = optionalText(form, 'participant_role') ?? 'trainee'
        let isTrainee = mode === 'trainee'
        let isMonitor = mode === 'monitor'
        let reason = validateReason(optionalText(form, 'reason') ?? 'Participant assigned to job')
        await client.rpc('job_participant_set', {
          p_job_id: id,
          p_user_id: targetUserId,
          p_is_trainee: isTrainee,
          p_is_monitor: isMonitor,
          p_reason: reason,
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), routes.jobs.detail.href({ id })))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to set participant'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },

    async practicalLog(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_hr', 'int_compliance'])
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let traineeUserId = validateUuid(optionalText(form, 'trainee_user_id') ?? '', 'trainee_user_id')
        let mentorUserId = parseUuidOrNull(optionalText(form, 'mentor_user_id')) ?? auth.userId
        let qualCode = ensureText(form.get('qualification_code'), 'qualification_code')
        let activityDate = optionalText(form, 'activity_date') ?? new Date().toISOString().slice(0, 10)
        let rolePerformed = (optionalText(form, 'role_performed') ?? 'assisted') as
          | 'observed'
          | 'assisted'
          | 'led_under_supervision'
        let rating = (optionalText(form, 'competency_rating') ?? 'satisfactory') as
          | 'satisfactory'
          | 'needs_improvement'
          | 'unsatisfactory'
        let remarks = optionalText(form, 'remarks')
        let signOff = optionalText(form, 'sign_off') === 'true'

        await client.rpc('practical_training_log_record', {
          p_job_id: id,
          p_qualification_code: qualCode,
          p_trainee_user_id: traineeUserId,
          p_mentor_user_id: mentorUserId,
          p_activity_date: activityDate,
          p_role_performed: rolePerformed,
          p_competency_rating: rating,
          p_remarks: remarks,
          p_sign_off: signOff,
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), routes.jobs.detail.href({ id })))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to record practical training'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },

    async monitoringRecord(context) {
      requireRole(context, ['int_surveyor', 'int_auditor', 'int_manager', 'int_hr', 'int_compliance'])
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let monitoredUserId = validateUuid(optionalText(form, 'monitored_user_id') ?? '', 'monitored_user_id')
        let monitoringDate = optionalText(form, 'monitoring_date') ?? new Date().toISOString().slice(0, 10)
        let monitoringKind = (optionalText(form, 'monitoring_kind') ?? 'field_survey') as
          | 'field_survey'
          | 'audit_witness'
          | 'plan_approval_review'
          | 'office_review'
        let outcome = (optionalText(form, 'outcome') ?? 'satisfactory') as
          | 'satisfactory'
          | 'satisfactory_with_observations'
          | 'unsatisfactory'
        let nextDue = ensureText(form.get('next_monitoring_due'), 'next_monitoring_due')
        let findingsSummary = validateReason(optionalText(form, 'findings_summary') ?? '', 5)
        let correctiveAction = optionalText(form, 'corrective_action')
        let qualCode = optionalText(form, 'qualification_code')

        await client.rpc('activity_monitoring_record_create', {
          p_monitored_user_id: monitoredUserId,
          p_monitoring_date: monitoringDate,
          p_monitoring_kind: monitoringKind,
          p_outcome: outcome,
          p_next_monitoring_due: nextDue,
          p_findings_summary: findingsSummary,
          p_job_id: id,
          p_qualification_code: qualCode,
          p_corrective_action: correctiveAction,
        })
        return redirect(safeReturnTo(optionalText(form, 'return_to'), routes.jobs.detail.href({ id })))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to record activity monitoring'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },
  
    async scopeUpsert(context) {
      requireRole(context, ['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager'])
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let surveyLineId = parseUuidOrNull(optionalText(form, 'survey_line_id'))
        let surveyAuditId = parseUuidOrNull(optionalText(form, 'survey_audit_id'))
        let rawCatalogId = optionalText(form, 'survey_catalog_id')
        let parsedCatalogId = rawCatalogId ? Number.parseInt(rawCatalogId, 10) : null
        let surveyCatalogId = parsedCatalogId !== null && Number.isInteger(parsedCatalogId) ? parsedCatalogId : null
        let description = optionalText(form, 'description')
        if (!surveyAuditId && !surveyCatalogId && !description) {
          throw new ValidationError({ description: 'Select a survey catalog item or provide a description' })
        }

        let advanceMode = optionalText(form, 'advance_mode')
        let creditValues = form
          .getAll('credit_periodical')
          .map((v) => (typeof v === 'string' ? v.trim() : ''))
          .filter((v) => v.length > 0)
        let rawAdvance = optionalText(form, 'is_advance_survey')
        let executionStatus = optionalText(form, 'execution_status') ?? 'scheduled'
        let creditPeriodical =
          creditValues.length > 0 ? creditValues.includes('true') : Boolean(surveyAuditId)
        let isAdvanceSurvey: boolean | null =
          rawAdvance !== null ? rawAdvance === 'true' : null
        let dbAdvanceMode: string | null = advanceMode

        // Resolve advance survey mode (HSSC Res. A.1207(34) / SOLAS I/14(h) / IACS UR Z7)
        if (advanceMode === 'partial') {
          executionStatus = 'partial'
          creditPeriodical = false
          isAdvanceSurvey = true
          dbAdvanceMode = null
        } else if (advanceMode === 'advance_complete') {
          executionStatus = 'scheduled'
          creditPeriodical = true
          isAdvanceSurvey = true
          dbAdvanceMode = 'keep_expiry_add_surveys'
        } else if (advanceMode === 'keep_expiry_add_surveys' || advanceMode === 'amend_expiry') {
          isAdvanceSurvey = true
        }

        await client.rpc('job_report_survey_line_upsert', {
          p_job_id: id,
          p_survey_line_id: surveyLineId,
          p_survey_audit_id: surveyAuditId,
          p_survey_catalog_id: surveyCatalogId,
          p_description: description,
          p_execution_status: executionStatus,
          p_postponement_date: optionalText(form, 'postponement_date'),
          p_credit_periodical: creditPeriodical,
          p_is_advance_survey: isAdvanceSurvey,
          p_amended_anniversary_date: optionalText(form, 'amended_anniversary_date'),
          p_advance_reason: optionalText(form, 'advance_reason'),
          p_completed_date: optionalText(form, 'completed_date'),
          p_advance_mode: dbAdvanceMode,
        })
        return redirect(
          safeReturnTo(optionalText(form, 'return_to'), `${routes.jobs.detail.href({ id })}?section=scope`),
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
          notFoundResponse: () => notFoundResponse(context, 'Job or survey item not found'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to update survey scope'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },

    async scopeRemove(context) {
      requireRole(context, ['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager'])
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let surveyLineId = parseUuidOrNull(optionalText(form, 'survey_line_id'))
        if (!surveyLineId) throw new ValidationError({ survey_line_id: 'survey_line_id is required' })
        await client.rpc('job_report_survey_line_remove', { p_survey_line_id: surveyLineId })
        return redirect(
          safeReturnTo(optionalText(form, 'return_to'), `${routes.jobs.detail.href({ id })}?section=scope`),
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
          notFoundResponse: () => notFoundResponse(context, 'Survey scope line not found'),
        })
        if (protocolResponse) return protocolResponse
        return new Response(safeActionError(error, 'Failed to remove survey scope line'), {
          status: actionStatusFor(error),
          headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
        })
      }
    },
  },
})
