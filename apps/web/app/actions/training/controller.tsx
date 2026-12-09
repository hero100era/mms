import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../routes.ts'
import { forbiddenResponse, getPgrst, notFoundResponse, render, requireRole } from '../context.ts'
import { actionStatusFor, mutationProtocolResponse, safeActionError } from '../errors.ts'
import { parseUuidOrNull } from '../utils.ts'
import { ensureText, optionalText, validateReason, validateUuid, ValidationError } from '../validation.ts'
import { TrainingPage } from './pages/index.tsx'
import { CompetencyDossierPage } from './pages/dossier.tsx'

const INTERNAL_STAFF_ROLES = [
  'int_viewer',
  'int_surveyor',
  'int_auditor',
  'int_coordinator',
  'int_manager',
  'int_compliance',
  'int_hr',
  'int_finance',
  'int_sysadmin',
] as const

const TRAINING_VERIFY_ROLES = ['int_hr', 'int_compliance', 'int_manager'] as const
const COURSE_ADMIN_ROLES = ['int_hr', 'int_compliance'] as const

function parseOptionalNumber(raw: string | null, field: string): number | null {
  if (!raw) return null
  let n = Number(raw)
  if (!Number.isFinite(n)) {
    throw new ValidationError({ [field]: `Invalid number for ${field}` })
  }
  return n
}

async function loadTrainingData(context: Parameters<typeof getPgrst>[0], role: string) {
  let client = getPgrst(context)
  let canSelectStaff = (TRAINING_VERIFY_ROLES as readonly string[]).includes(role)
  let [myQualifications, courses, records, practicalLogs, monitoringRecords, staffDirectory] = await Promise.all([
    client.rpc('my_qualifications'),
    client.select('training_courses', { active: 'eq.true', order: 'training_kind.asc,code.asc' }),
    client.select('staff_training_records', { order: 'completed_on.desc,created_at.desc', limit: '200' }),
    client.select('practical_training_logs', { order: 'activity_date.desc,created_at.desc', limit: '100' }).catch(() => []),
    client.select('activity_monitoring_records', { order: 'monitoring_date.desc,created_at.desc', limit: '100' }).catch(() => []),
    canSelectStaff
      ? client.select('user_directory', { order: 'display_name.asc' }).catch(() => [])
      : Promise.resolve([]),
  ])
  return {
    myQualifications: Array.isArray(myQualifications) ? myQualifications : [],
    courses: courses || [],
    records: records || [],
    practicalLogs: practicalLogs || [],
    monitoringRecords: monitoringRecords || [],
    staffDirectory: staffDirectory || [],
  }
}

export default createController(routes.training, {
  actions: {
    async index(context) {
      let auth = requireRole(context, INTERNAL_STAFF_ROLES)
      let url = context.url ?? new URL(context.request.url)
      let message = url.searchParams.get('message') ?? undefined
      let data = await loadTrainingData(context, auth.activeRole)

      return render(
        context,
        <TrainingPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          userId={auth.userId}
          myQualifications={data.myQualifications}
          courses={data.courses}
          records={data.records}
          practicalLogs={data.practicalLogs}
          monitoringRecords={data.monitoringRecords}
          staffDirectory={data.staffDirectory}
          message={message}
        />,
      )
    },

    async submit(context) {
      let auth = requireRole(context, INTERNAL_STAFF_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let targetUserId = parseUuidOrNull(optionalText(form, 'user_id')) ?? auth.userId
        let courseId = validateUuid(optionalText(form, 'course_id') ?? '', 'course_id')
        let providerName = ensureText(form.get('provider_name'), 'provider_name')
        let instructorName = optionalText(form, 'instructor_name')
        let completedOn = optionalText(form, 'completed_on') ?? new Date().toISOString().slice(0, 10)
        let validUntil = optionalText(form, 'valid_until')
        let durationHours = parseOptionalNumber(optionalText(form, 'duration_hours'), 'duration_hours') ?? 0
        let examScore = parseOptionalNumber(optionalText(form, 'exam_score'), 'exam_score')
        let passed = optionalText(form, 'passed') !== 'false'
        let certificateRef = optionalText(form, 'certificate_ref')
        let notes = optionalText(form, 'notes')

        await client.rpc('staff_training_record_submit', {
          p_user_id: targetUserId,
          p_course_id: courseId,
          p_provider_name: providerName,
          p_instructor_name: instructorName,
          p_completed_on: completedOn,
          p_valid_until: validUntil,
          p_duration_hours: durationHours,
          p_exam_score: examScore,
          p_passed: passed,
          p_certificate_ref: certificateRef,
          p_notes: notes,
        })

        return redirect(`${routes.training.index.href()}?message=${encodeURIComponent('Training record submitted for verification.')}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadTrainingData(context, auth.activeRole)
        return render(
          context,
          <TrainingPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            myQualifications={data.myQualifications}
            courses={data.courses}
            records={data.records}
            practicalLogs={data.practicalLogs}
          monitoringRecords={data.monitoringRecords}
          staffDirectory={data.staffDirectory}
            error={safeActionError(error, 'Failed to submit training record')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async verify(context) {
      let auth = requireRole(context, TRAINING_VERIFY_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let id = validateUuid(optionalText(form, 'id') ?? '', 'id')
        let decision = ensureText(form.get('decision'), 'decision')
        if (decision !== 'verified' && decision !== 'rejected') {
          throw new ValidationError({ decision: 'Decision must be verified or rejected' })
        }
        let reason = validateReason(optionalText(form, 'reason') ?? '')

        await client.rpc('staff_training_record_verify', {
          p_id: id,
          p_decision: decision,
          p_reason: reason,
        })

        return redirect(`${routes.training.index.href()}?message=${encodeURIComponent(`Training record ${decision}.`)}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadTrainingData(context, auth.activeRole)
        return render(
          context,
          <TrainingPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            myQualifications={data.myQualifications}
            courses={data.courses}
            records={data.records}
            practicalLogs={data.practicalLogs}
          monitoringRecords={data.monitoringRecords}
          staffDirectory={data.staffDirectory}
            error={safeActionError(error, 'Failed to verify training record')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async courseUpsert(context) {
      let auth = requireRole(context, COURSE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let code = ensureText(form.get('code'), 'code')
        let title = ensureText(form.get('title'), 'title')
        let trainingKind = ensureText(form.get('training_kind'), 'training_kind')
        let deliveryMode = optionalText(form, 'delivery_mode') ?? 'classroom'
        let durationHours = parseOptionalNumber(optionalText(form, 'duration_hours'), 'duration_hours') ?? 0
        let passingScore = parseOptionalNumber(optionalText(form, 'passing_score'), 'passing_score')
        let validityMonthsRaw = parseOptionalNumber(optionalText(form, 'validity_months'), 'validity_months')
        let validityMonths = validityMonthsRaw !== null ? Math.trunc(validityMonthsRaw) : null
        let description = optionalText(form, 'description')

        await client.rpc('training_course_upsert', {
          p_code: code,
          p_title: title,
          p_training_kind: trainingKind,
          p_delivery_mode: deliveryMode,
          p_duration_hours: durationHours,
          p_passing_score: passingScore,
          p_validity_months: validityMonths,
          p_description: description,
          p_active: true,
        })

        return redirect(`${routes.training.index.href()}?message=${encodeURIComponent(`Training course ${code.toUpperCase()} saved.`)}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadTrainingData(context, auth.activeRole)
        return render(
          context,
          <TrainingPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            myQualifications={data.myQualifications}
            courses={data.courses}
            records={data.records}
            practicalLogs={data.practicalLogs}
          monitoringRecords={data.monitoringRecords}
          staffDirectory={data.staffDirectory}
            error={safeActionError(error, 'Failed to save training course')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async practicalSignOff(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_auditor', 'int_manager', 'int_hr', 'int_compliance'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let id = validateUuid(optionalText(form, 'id') ?? '', 'id')
        let rating = (optionalText(form, 'competency_rating') ?? 'satisfactory') as
          | 'satisfactory'
          | 'needs_improvement'
          | 'unsatisfactory'
        let remarks = optionalText(form, 'remarks')
        await client.rpc('practical_training_log_sign_off', {
          p_id: id,
          p_competency_rating: rating,
          p_remarks: remarks,
        })
        return redirect(`${routes.training.index.href()}?message=${encodeURIComponent('Practical training log signed off.')}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadTrainingData(context, auth.activeRole)
        return render(
          context,
          <TrainingPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            myQualifications={data.myQualifications}
            courses={data.courses}
            records={data.records}
            practicalLogs={data.practicalLogs}
            monitoringRecords={data.monitoringRecords}
            staffDirectory={data.staffDirectory}
            error={safeActionError(error, 'Failed to sign off practical training log')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async monitoringCreate(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_auditor', 'int_manager', 'int_hr', 'int_compliance'])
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
        let jobId = parseUuidOrNull(optionalText(form, 'job_id'))
        let qualCode = optionalText(form, 'qualification_code')

        await client.rpc('activity_monitoring_record_create', {
          p_monitored_user_id: monitoredUserId,
          p_monitoring_date: monitoringDate,
          p_monitoring_kind: monitoringKind,
          p_outcome: outcome,
          p_next_monitoring_due: nextDue,
          p_findings_summary: findingsSummary,
          p_job_id: jobId,
          p_qualification_code: qualCode,
          p_corrective_action: correctiveAction,
        })
        return redirect(`${routes.training.index.href()}?message=${encodeURIComponent('Activity monitoring record submitted.')}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadTrainingData(context, auth.activeRole)
        return render(
          context,
          <TrainingPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            myQualifications={data.myQualifications}
            courses={data.courses}
            records={data.records}
            practicalLogs={data.practicalLogs}
            monitoringRecords={data.monitoringRecords}
            staffDirectory={data.staffDirectory}
            error={safeActionError(error, 'Failed to record activity monitoring')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async dossier(context) {
      requireRole(context, INTERNAL_STAFF_ROLES)
      let targetUserId = parseUuidOrNull(context.params.userId)
      if (!targetUserId) return notFoundResponse(context, 'Staff member not found')
      let client = getPgrst(context)
      try {
        let dossier = await client.rpc('staff_competency_dossier', { p_user_id: targetUserId })
        if (!dossier) return notFoundResponse(context, 'Competency dossier not found')
        return render(context, <CompetencyDossierPage dossier={dossier} />)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        return forbiddenResponse(context, 'Not authorized to view this competency dossier')
      }
    },
  },
})
