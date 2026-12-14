import type { RemedialCaseOpenResult, TrainingPlanCreateResult, TrainingPlanDetail } from '@mms/pgrst-client'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../routes.ts'
import { forbiddenResponse, getPgrst, notFoundResponse, render, requireRole } from '../context.ts'
import { actionStatusFor, mutationProtocolResponse, safeActionError } from '../errors.ts'
import { parseUuidOrNull } from '../utils.ts'
import { ensureText, optionalText, validateEnum, validateReason, validateUuid, ValidationError } from '../validation.ts'
import { TrainingPage } from './pages/index.tsx'
import { CompetencyDossierPage } from './pages/dossier.tsx'
import { TrainingPlanNewPage } from './pages/plan-new.tsx'
import { TrainingPlanDetailPage } from './pages/plan-detail.tsx'
import { MonitoringWorkflowPage } from './pages/monitoring.tsx'
import { ComplianceWorkflowPage } from './pages/compliance.tsx'

const INTERNAL_STAFF_ROLES = [
  'int_viewer',
  'int_surveyor',
  'int_auditor',
  'int_coordinator',
  'int_manager',
  'int_compliance',
  'int_hr',
  'int_training',
  'int_finance',
  'int_sysadmin',
] as const

const TRAINING_VERIFY_ROLES = ['int_hr', 'int_training', 'int_compliance', 'int_manager'] as const
const PLAN_PREPARE_ROLES = ['int_training', 'int_manager', 'int_compliance', 'int_hr'] as const
const PLAN_APPROVE_ROLES = ['int_training', 'int_compliance', 'int_manager'] as const
const PLAN_GRANT_ROLES = ['int_training', 'int_compliance', 'int_hr'] as const
const COMPLIANCE_ROLES = ['int_training', 'int_compliance', 'int_manager', 'int_hr'] as const
const REMEDIAL_ROLES = ['int_training', 'int_compliance'] as const
const QUAL_SUSPEND_ROLES = ['int_hr', 'int_compliance'] as const

function parseCodeList(raw: string | null): string[] {
  if (!raw) return []
  return raw
    .split(/[,;\n]+/)
    .map((s) => s.trim().toUpperCase())
    .filter((s) => s.length > 0)
}

async function loadComplianceData(context: Parameters<typeof getPgrst>[0]) {
  let client = getPgrst(context)
  let [remedialCases, staffQualifications, staffDirectory, courses] = await Promise.all([
    client.select('qual_remedial_cases', { order: 'created_at.desc', limit: '100' }).catch(() => []),
    client.select('staff_qualifications', { order: 'created_at.desc', limit: '200' }).catch(() => []),
    client.select('user_directory', { order: 'display_name.asc' }).catch(() => []),
    client.select('training_courses', { active: 'eq.true', order: 'code.asc' }).catch(() => []),
  ])
  return {
    remedialCases: remedialCases || [],
    staffQualifications: staffQualifications || [],
    staffDirectory: staffDirectory || [],
    courses: courses || [],
  }
}

function parseOptionalNumber(raw: string | null, field: string): number | null {
  if (!raw) return null
  let n = Number(raw)
  if (!Number.isFinite(n)) {
    throw new ValidationError({ [field]: `Invalid number for ${field}` })
  }
  return n
}

function trainingPlanActionError(error: unknown, fallback: string): string {
  safeActionError(error, fallback)
  let msg = error instanceof Error ? error.message : String(error ?? '')
  if (msg.includes('trainer_authority_required')) {
    return 'Authorized Trainer authority is required to record T-module exams (HO Training, HO Compliance, or an Authorized Trainer profile).'
  }
  if (msg.includes('tutor_authority_required')) {
    return 'Authorized Tutor, Lead Surveyor, Manager, HO Training, or HO Compliance authority is required to confirm P-modules.'
  }
  if (msg.includes('four_eyes_violation')) {
    return 'Four-eyes separation of duties: you cannot approve, examine, or confirm your own record.'
  }
  if (msg.includes('training_plan_not_approved')) {
    return 'This training plan must be approved under four-eyes control before examinations or sign-offs can be recorded.'
  }
  if (msg.includes('prerequisite_module_incomplete')) {
    let afterColon = msg.split(':').slice(1).join(':')
    let codes = (afterColon.match(/[A-Z0-9_-]+/g) ?? []).slice(0, 8)
    return codes.length > 0
      ? `Complete strict prerequisite module(s) first: ${codes.join(', ')}.`
      : 'Complete strict prerequisite module(s) before recording this examination or sign-off.'
  }
  if (msg.includes('mandatory_courses_incomplete')) {
    return 'The trainee still has incomplete mandatory course enrollment(s) for this module. Log and verify the linked course(s) first.'
  }
  if (msg.includes('exam_score_below_pass_threshold')) {
    return 'Exam score is below this module’s minimum passing score.'
  }
  if (msg.includes('insufficient_practical_logs')) {
    return 'Not enough signed-off practical training logs are linked to this P-module yet.'
  }
  return fallback
}

async function loadTrainingData(context: Parameters<typeof getPgrst>[0], role: string, userId: string) {
  let client = getPgrst(context)
  let canVerify = (TRAINING_VERIFY_ROLES as readonly string[]).includes(role)
  let [
    myQualifications,
    courses,
    pendingVerifications,
    myRecentRecords,
    myPendingCourses,
    pendingPracticalLogs,
    pendingMonitoring,
    activeTrainingPlans,
    pendingRemedialCases,
  ] = await Promise.all([
    client.rpc('my_qualifications'),
    client.select('training_courses', { active: 'eq.true', order: 'training_kind.asc,code.asc' }),
    canVerify
      ? client
          .select('staff_training_records', {
            status: 'eq.submitted',
            user_id: `neq.${userId}`,
            order: 'created_at.asc',
            limit: '50',
          })
          .catch(() => [])
      : Promise.resolve([]),
    client
      .select('staff_training_records', {
        user_id: `eq.${userId}`,
        order: 'completed_on.desc,created_at.desc',
        limit: '10',
      })
      .catch(() => []),
    client
      .select('qual_course_enrollments', {
        user_id: `eq.${userId}`,
        status: 'in.(enrolled,in_progress,overdue)',
        order: 'due_date.asc.nullslast,created_at.desc',
        limit: '25',
      })
      .catch(() => []),
    client
      .select('practical_training_logs', {
        signed_off_at: 'is.null',
        order: 'activity_date.asc,created_at.asc',
        limit: '50',
      })
      .catch(() => []),
    client
      .select('activity_monitoring_records', {
        review_status: 'eq.submitted',
        order: 'monitoring_date.asc,created_at.asc',
        limit: '50',
      })
      .catch(() => []),
    client
      .select('qual_training_plans', {
        status: 'in.(draft,pending_approval,active)',
        order: 'created_at.desc',
        limit: '50',
      })
      .catch(() => []),
    client
      .select('qual_remedial_cases', {
        status: 'eq.reinstatement_proposed',
        order: 'created_at.asc',
        limit: '50',
      })
      .catch(() => []),
  ])
  return {
    myQualifications: Array.isArray(myQualifications) ? myQualifications : [],
    courses: courses || [],
    pendingVerifications: pendingVerifications || [],
    myRecentRecords: myRecentRecords || [],
    myPendingCourses: myPendingCourses || [],
    pendingPracticalLogs: pendingPracticalLogs || [],
    pendingMonitoring: pendingMonitoring || [],
    activeTrainingPlans: activeTrainingPlans || [],
    pendingRemedialCases: pendingRemedialCases || [],
  }
}

async function loadPlanDetailData(
  context: Parameters<typeof getPgrst>[0],
  planId: string,
  callerRole: string,
  callerUserId: string,
) {
  let client = getPgrst(context)
  let [detail, callerDossier, coursesCatalog] = await Promise.all([
    client.rpc<TrainingPlanDetail>('training_plan_get', { p_plan_id: planId }).catch(() => null),
    client.rpc('staff_competency_dossier', { p_user_id: callerUserId }).catch(() => null),
    client.select('training_courses', { active: 'eq.true', order: 'code.asc' }).catch(() => []),
  ])
  if (!detail) return null
  let [practicalLogs, traineeTrainingRecords] = await Promise.all([
    client
      .select('practical_training_logs', {
        trainee_user_id: `eq.${detail.plan.user_id}`,
        order: 'activity_date.desc,created_at.desc',
        limit: '50',
      })
      .catch(() => []),
    client
      .select('staff_training_records', {
        user_id: `eq.${detail.plan.user_id}`,
        order: 'completed_on.desc,created_at.desc',
        limit: '200',
      })
      .catch(() => []),
  ])
  let callerProfile = callerDossier?.profile
  let callerCanExamine =
    callerRole === 'int_training' ||
    callerRole === 'int_compliance' ||
    Boolean(callerProfile?.is_authorized_trainer)
  let callerHasLeadCell = Boolean(
    callerDossier?.matrix?.entries?.some((e) => e.level === 'L' && e.status === 'active'),
  )
  let callerCanTutor =
    callerRole === 'int_training' ||
    callerRole === 'int_compliance' ||
    callerRole === 'int_manager' ||
    Boolean(callerProfile?.is_authorized_tutor) ||
    callerHasLeadCell
  return {
    detail,
    practicalLogs: practicalLogs || [],
    coursesCatalog: coursesCatalog || [],
    traineeTrainingRecords: traineeTrainingRecords || [],
    callerCanExamine,
    callerCanTutor,
  }
}

export default createController(routes.training, {
  actions: {
    async index(context) {
      let auth = requireRole(context, INTERNAL_STAFF_ROLES)
      let url = context.url ?? new URL(context.request.url)
      let message = url.searchParams.get('message') ?? undefined
      let data = await loadTrainingData(context, auth.activeRole, auth.userId)

      return render(
        context,
        <TrainingPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          userId={auth.userId}
          myQualifications={data.myQualifications}
          courses={data.courses}
          pendingVerifications={data.pendingVerifications}
          myRecentRecords={data.myRecentRecords}
          myPendingCourses={data.myPendingCourses}
          pendingPracticalLogs={data.pendingPracticalLogs}
          pendingMonitoring={data.pendingMonitoring}
          activeTrainingPlans={data.activeTrainingPlans}
          pendingRemedialCases={data.pendingRemedialCases}
          message={message}
        />,
      )
    },

    async planNew(context) {
      let auth = requireRole(context, PLAN_PREPARE_ROLES)
      let client = getPgrst(context)
      let [staffDirectory, matrixRows, matrixColumns, matrixCellRules] = await Promise.all([
        client.select('user_directory', { order: 'display_name.asc' }).catch(() => []),
        client.select('qual_matrix_rows', { active: 'eq.true', order: 'section.asc,sort_order.asc' }).catch(() => []),
        client.select('qual_matrix_columns', { order: 'section.asc,sort_order.asc' }).catch(() => []),
        client.select('qual_matrix_cell_rules', {}).catch(() => []),
      ])
      return render(
        context,
        <TrainingPlanNewPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          staffDirectory={staffDirectory || []}
          matrixRows={matrixRows || []}
          matrixColumns={matrixColumns || []}
          matrixCellRules={matrixCellRules || []}
        />,
      )
    },

    async planDetail(context) {
      let auth = requireRole(context, INTERNAL_STAFF_ROLES)
      let planId = parseUuidOrNull(context.params.planId)
      if (!planId) return notFoundResponse(context, 'Training plan not found')
      let url = context.url ?? new URL(context.request.url)
      let message = url.searchParams.get('message') ?? undefined
      let loaded = await loadPlanDetailData(context, planId, auth.activeRole, auth.userId)
      if (!loaded) return notFoundResponse(context, 'Training plan not found')

      return render(
        context,
        <TrainingPlanDetailPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          userId={auth.userId}
          detail={loaded.detail}
          practicalLogs={loaded.practicalLogs}
          coursesCatalog={loaded.coursesCatalog}
          traineeTrainingRecords={loaded.traineeTrainingRecords}
          callerCanExamine={loaded.callerCanExamine}
          callerCanTutor={loaded.callerCanTutor}
          message={message}
        />,
      )
    },

    async planApprove(context) {
      let auth = requireRole(context, PLAN_APPROVE_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let planId = validateUuid(optionalText(form, 'plan_id') ?? '', 'plan_id')

      try {
        let notes = optionalText(form, 'notes')
        await client.rpc('training_plan_approve', {
          p_plan_id: planId,
          p_notes: notes,
        })
        return redirect(
          `${routes.training.planDetail.href({ planId })}?message=${encodeURIComponent('Training plan approved under four-eyes control and activated.')}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let loaded = await loadPlanDetailData(context, planId, auth.activeRole, auth.userId)
        if (!loaded) return notFoundResponse(context, 'Training plan not found')
        return render(
          context,
          <TrainingPlanDetailPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            detail={loaded.detail}
            practicalLogs={loaded.practicalLogs}
            coursesCatalog={loaded.coursesCatalog}
            traineeTrainingRecords={loaded.traineeTrainingRecords}
            callerCanExamine={loaded.callerCanExamine}
            callerCanTutor={loaded.callerCanTutor}
            error={safeActionError(error, 'Failed to approve training plan')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async planReject(context) {
      let auth = requireRole(context, PLAN_APPROVE_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let planId = validateUuid(optionalText(form, 'plan_id') ?? '', 'plan_id')

      try {
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('training_plan_reject', {
          p_plan_id: planId,
          p_reason: reason,
        })
        return redirect(
          `${routes.training.planDetail.href({ planId })}?message=${encodeURIComponent('Training plan rejected.')}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let loaded = await loadPlanDetailData(context, planId, auth.activeRole, auth.userId)
        if (!loaded) return notFoundResponse(context, 'Training plan not found')
        return render(
          context,
          <TrainingPlanDetailPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            detail={loaded.detail}
            practicalLogs={loaded.practicalLogs}
            coursesCatalog={loaded.coursesCatalog}
            traineeTrainingRecords={loaded.traineeTrainingRecords}
            callerCanExamine={loaded.callerCanExamine}
            callerCanTutor={loaded.callerCanTutor}
            error={safeActionError(error, 'Failed to reject training plan')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async moduleCreditRequest(context) {
      let auth = requireRole(context, PLAN_APPROVE_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let planId = validateUuid(optionalText(form, 'plan_id') ?? '', 'plan_id')

      try {
        let enrollmentId = validateUuid(optionalText(form, 'enrollment_id') ?? '', 'enrollment_id')
        let exemptionReason = validateReason(optionalText(form, 'exemption_reason') ?? '')
        await client.rpc('training_module_credit_request', {
          p_enrollment_id: enrollmentId,
          p_exemption_reason: exemptionReason,
        })
        return redirect(
          `${routes.training.planDetail.href({ planId })}?message=${encodeURIComponent('Prior-RO credit requested; awaiting independent four-eyes approval.')}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let loaded = await loadPlanDetailData(context, planId, auth.activeRole, auth.userId)
        if (!loaded) return notFoundResponse(context, 'Training plan not found')
        return render(
          context,
          <TrainingPlanDetailPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            detail={loaded.detail}
            practicalLogs={loaded.practicalLogs}
            coursesCatalog={loaded.coursesCatalog}
            traineeTrainingRecords={loaded.traineeTrainingRecords}
            callerCanExamine={loaded.callerCanExamine}
            callerCanTutor={loaded.callerCanTutor}
            error={safeActionError(error, 'Failed to request prior-RO credit')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async moduleCreditApprove(context) {
      let auth = requireRole(context, ['int_training', 'int_compliance'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let planId = validateUuid(optionalText(form, 'plan_id') ?? '', 'plan_id')

      try {
        let enrollmentId = validateUuid(optionalText(form, 'enrollment_id') ?? '', 'enrollment_id')
        let approvalNotes = optionalText(form, 'approval_notes')
        await client.rpc('training_module_credit_approve', {
          p_enrollment_id: enrollmentId,
          p_approval_notes: approvalNotes,
        })
        return redirect(
          `${routes.training.planDetail.href({ planId })}?message=${encodeURIComponent('Prior-RO module credit approved under four-eyes control.')}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let loaded = await loadPlanDetailData(context, planId, auth.activeRole, auth.userId)
        if (!loaded) return notFoundResponse(context, 'Training plan not found')
        return render(
          context,
          <TrainingPlanDetailPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            detail={loaded.detail}
            practicalLogs={loaded.practicalLogs}
            coursesCatalog={loaded.coursesCatalog}
            traineeTrainingRecords={loaded.traineeTrainingRecords}
            callerCanExamine={loaded.callerCanExamine}
            callerCanTutor={loaded.callerCanTutor}
            error={safeActionError(error, 'Failed to approve prior-RO credit')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async planRecommendTarget(context) {
      let auth = requireRole(context, PLAN_PREPARE_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let planId = validateUuid(optionalText(form, 'plan_id') ?? '', 'plan_id')

      try {
        let targetId = validateUuid(optionalText(form, 'target_id') ?? '', 'target_id')
        let notes = optionalText(form, 'notes')
        await client.rpc('training_plan_recommend_target', {
          p_target_id: targetId,
          p_notes: notes,
        })
        return redirect(
          `${routes.training.planDetail.href({ planId })}?message=${encodeURIComponent('Qualification target recommended; awaiting independent four-eyes grant.')}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let loaded = await loadPlanDetailData(context, planId, auth.activeRole, auth.userId)
        if (!loaded) return notFoundResponse(context, 'Training plan not found')
        return render(
          context,
          <TrainingPlanDetailPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            detail={loaded.detail}
            practicalLogs={loaded.practicalLogs}
            coursesCatalog={loaded.coursesCatalog}
            traineeTrainingRecords={loaded.traineeTrainingRecords}
            callerCanExamine={loaded.callerCanExamine}
            callerCanTutor={loaded.callerCanTutor}
            error={safeActionError(error, 'Failed to recommend qualification target')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async monitoringIndex(context) {
      let auth = requireRole(context, INTERNAL_STAFF_ROLES)
      let url = context.url ?? new URL(context.request.url)
      let message = url.searchParams.get('message') ?? undefined
      let client = getPgrst(context)
      let [monitoringRecords, staffDirectory] = await Promise.all([
        client.select('activity_monitoring_records', { order: 'monitoring_date.desc,created_at.desc', limit: '100' }).catch(() => []),
        client.select('user_directory', { order: 'display_name.asc' }).catch(() => []),
      ])
      return render(
        context,
        <MonitoringWorkflowPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          userId={auth.userId}
          monitoringRecords={monitoringRecords || []}
          staffDirectory={staffDirectory || []}
          message={message}
        />,
      )
    },

    async monitoringReview(context) {
      let auth = requireRole(context, COMPLIANCE_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let recordId = validateUuid(optionalText(form, 'record_id') ?? '', 'record_id')
        let reviewStatus = ensureText(form.get('review_status'), 'review_status') as 'verified' | 'remedial_opened'
        if (reviewStatus !== 'verified' && reviewStatus !== 'remedial_opened') {
          throw new ValidationError({ review_status: 'Review status must be verified or remedial_opened' })
        }
        let reviewNotes = validateReason(optionalText(form, 'review_notes') ?? '')

        await client.rpc('activity_monitoring_record_review', {
          p_record_id: recordId,
          p_review_status: reviewStatus,
          p_review_notes: reviewNotes,
        })

        return redirect(
          `${routes.training.monitoringIndex.href()}?message=${encodeURIComponent(`Activity monitoring record ${reviewStatus} under four-eyes review.`)}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let [monitoringRecords, staffDirectory] = await Promise.all([
          client.select('activity_monitoring_records', { order: 'monitoring_date.desc,created_at.desc', limit: '100' }).catch(() => []),
          client.select('user_directory', { order: 'display_name.asc' }).catch(() => []),
        ])
        return render(
          context,
          <MonitoringWorkflowPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            monitoringRecords={monitoringRecords || []}
            staffDirectory={staffDirectory || []}
            error={safeActionError(error, 'Failed to review activity monitoring record')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async complianceIndex(context) {
      let auth = requireRole(context, COMPLIANCE_ROLES)
      let url = context.url ?? new URL(context.request.url)
      let message = url.searchParams.get('message') ?? undefined
      let data = await loadComplianceData(context)
      return render(
        context,
        <ComplianceWorkflowPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          userId={auth.userId}
          remedialCases={data.remedialCases}
          staffQualifications={data.staffQualifications}
          staffDirectory={data.staffDirectory}
          courses={data.courses}
          message={message}
        />,
      )
    },

    async remedialOpen(context) {
      let auth = requireRole(context, REMEDIAL_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let targetUserId = validateUuid(optionalText(form, 'user_id') ?? '', 'user_id')
        let sourceType = (optionalText(form, 'source_type') ?? 'unqualified_survey') as
          | 'unqualified_survey'
          | 'psc_detention'
          | 'internal_audit'
          | 'monitoring_unsatisfactory'
          | 'flag_feedback'
        let affectedRows = parseCodeList(optionalText(form, 'affected_row_codes'))
        let suspendImmediately = optionalText(form, 'suspend_immediately') !== 'false'
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        let reqCourseCode = optionalText(form, 'remedial_course_code')?.toUpperCase() || null
        let reqDesc =
          optionalText(form, 'remedial_requirement_desc') ||
          (reqCourseCode ? `Complete mandatory remedial course ${reqCourseCode}` : null)
        let probationMonths = Number(optionalText(form, 'probation_months') ?? '6') || 6

        let requirements = reqDesc
          ? [{ requirement_type: reqCourseCode ? 'course' : 'supervised_survey', course_code: reqCourseCode, description: reqDesc }]
          : []

        let res = await client.rpc<RemedialCaseOpenResult>('remedial_case_open', {
          p_user_id: targetUserId,
          p_source_type: sourceType,
          p_affected_row_codes: affectedRows,
          p_suspend_immediately: suspendImmediately,
          p_reason: reason,
          p_requirements: requirements,
          p_probation_months: probationMonths,
        })

        let msg = `Remedial case opened (${res.suspended_cells} matrix cell(s) suspended, ${res.requirements_count} remedial requirement(s) assigned).`
        return redirect(`${routes.training.complianceIndex.href()}?message=${encodeURIComponent(msg)}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadComplianceData(context)
        return render(
          context,
          <ComplianceWorkflowPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            remedialCases={data.remedialCases}
            staffQualifications={data.staffQualifications}
            staffDirectory={data.staffDirectory}
            courses={data.courses}
            error={safeActionError(error, 'Failed to open remedial case')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async remedialRequirementComplete(context) {
      let auth = requireRole(context, REMEDIAL_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let requirementId = validateUuid(optionalText(form, 'requirement_id') ?? '', 'requirement_id')
        let notes = optionalText(form, 'notes')
        let nextStatus = await client.rpc('remedial_requirement_complete', {
          p_requirement_id: requirementId,
          p_notes: notes,
        })
        return redirect(
          `${routes.training.complianceIndex.href()}?message=${encodeURIComponent(`Remedial requirement completed (case status: ${nextStatus}).`)}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadComplianceData(context)
        return render(
          context,
          <ComplianceWorkflowPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            remedialCases={data.remedialCases}
            staffQualifications={data.staffQualifications}
            staffDirectory={data.staffDirectory}
            courses={data.courses}
            error={safeActionError(error, 'Failed to complete remedial requirement')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async remedialProposeReinstatement(context) {
      let auth = requireRole(context, COMPLIANCE_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let caseId = validateUuid(optionalText(form, 'case_id') ?? '', 'case_id')
        let proposalNotes = validateReason(optionalText(form, 'proposal_notes') ?? '')
        await client.rpc('remedial_case_propose_reinstatement', {
          p_case_id: caseId,
          p_proposal_notes: proposalNotes,
        })
        return redirect(
          `${routes.training.complianceIndex.href()}?message=${encodeURIComponent('Reinstatement proposed; awaiting independent four-eyes approval.')}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadComplianceData(context)
        return render(
          context,
          <ComplianceWorkflowPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            remedialCases={data.remedialCases}
            staffQualifications={data.staffQualifications}
            staffDirectory={data.staffDirectory}
            courses={data.courses}
            error={safeActionError(error, 'Failed to propose reinstatement')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async remedialReinstate(context) {
      let auth = requireRole(context, REMEDIAL_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let caseId = validateUuid(optionalText(form, 'case_id') ?? '', 'case_id')
        let closureNotes = validateReason(optionalText(form, 'closure_notes') ?? '')
        let restored = await client.rpc('remedial_case_reinstate', {
          p_case_id: caseId,
          p_closure_notes: closureNotes,
        })
        return redirect(
          `${routes.training.complianceIndex.href()}?message=${encodeURIComponent(`Remedial case closed & reinstated (${restored} matrix cell(s) restored with 6-month probation).`)}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadComplianceData(context)
        return render(
          context,
          <ComplianceWorkflowPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            remedialCases={data.remedialCases}
            staffQualifications={data.staffQualifications}
            staffDirectory={data.staffDirectory}
            courses={data.courses}
            error={safeActionError(error, 'Failed to reinstate remedial case')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async qualificationSuspend(context) {
      let auth = requireRole(context, QUAL_SUSPEND_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let id = validateUuid(optionalText(form, 'id') ?? '', 'id')
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('staff_qualification_suspend', { p_id: id, p_reason: reason })
        return redirect(`${routes.training.complianceIndex.href()}?message=${encodeURIComponent('Qualification suspended.')}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadComplianceData(context)
        return render(
          context,
          <ComplianceWorkflowPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            remedialCases={data.remedialCases}
            staffQualifications={data.staffQualifications}
            staffDirectory={data.staffDirectory}
            courses={data.courses}
            error={safeActionError(error, 'Failed to suspend qualification')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async qualificationReinstate(context) {
      let auth = requireRole(context, QUAL_SUSPEND_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let id = validateUuid(optionalText(form, 'id') ?? '', 'id')
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('staff_qualification_reinstate', { p_id: id, p_reason: reason })
        return redirect(`${routes.training.complianceIndex.href()}?message=${encodeURIComponent('Qualification reinstated.')}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadComplianceData(context)
        return render(
          context,
          <ComplianceWorkflowPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            remedialCases={data.remedialCases}
            staffQualifications={data.staffQualifications}
            staffDirectory={data.staffDirectory}
            courses={data.courses}
            error={safeActionError(error, 'Failed to reinstate qualification')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async submit(context) {
      let auth = requireRole(context, INTERNAL_STAFF_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let returnPlanId = parseUuidOrNull(optionalText(form, 'plan_id'))

      try {
        let targetUserId = parseUuidOrNull(optionalText(form, 'user_id')) ?? auth.userId
        let courseId = validateUuid(optionalText(form, 'course_id') ?? '', 'course_id')
        let providerName = ensureText(form.get('provider_name'), 'provider_name')
        let instructorName = optionalText(form, 'instructor_name')
        let completedOn = optionalText(form, 'completed_on') ?? new Date().toISOString().slice(0, 10)
        let validUntil = optionalText(form, 'valid_until')
        let durationHours = parseOptionalNumber(optionalText(form, 'duration_hours'), 'duration_hours') ?? 0
        let examScore = parseOptionalNumber(optionalText(form, 'exam_score'), 'exam_score')
        let rawPassed = optionalText(form, 'passed')
        let passed = rawPassed === null ? true : validateEnum(rawPassed, ['true', 'false'] as const, 'passed') === 'true'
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

        if (returnPlanId) {
          return redirect(
            `${routes.training.planDetail.href({ planId: returnPlanId })}?message=${encodeURIComponent('Course completion logged. Verify it below under four-eyes control to unlock the T-module exam.')}`,
          )
        }
        return redirect(`${routes.training.index.href()}?message=${encodeURIComponent('Training record submitted for verification.')}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        if (returnPlanId) {
          let loaded = await loadPlanDetailData(context, returnPlanId, auth.activeRole, auth.userId)
          if (loaded) {
            return render(
              context,
              <TrainingPlanDetailPage
                csrf={getCsrfToken(context)}
                role={auth.activeRole}
                userId={auth.userId}
                detail={loaded.detail}
                practicalLogs={loaded.practicalLogs}
                coursesCatalog={loaded.coursesCatalog}
                traineeTrainingRecords={loaded.traineeTrainingRecords}
                callerCanExamine={loaded.callerCanExamine}
                callerCanTutor={loaded.callerCanTutor}
                error={safeActionError(error, 'Failed to submit training record')}
              />,
              { status: actionStatusFor(error) },
            )
          }
        }
        let data = await loadTrainingData(context, auth.activeRole, auth.userId)
        return render(
          context,
          <TrainingPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            myQualifications={data.myQualifications}
            courses={data.courses}
            pendingVerifications={data.pendingVerifications}
            myRecentRecords={data.myRecentRecords}
            myPendingCourses={data.myPendingCourses}
            pendingPracticalLogs={data.pendingPracticalLogs}
            pendingMonitoring={data.pendingMonitoring}
            activeTrainingPlans={data.activeTrainingPlans}
            pendingRemedialCases={data.pendingRemedialCases}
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
      let returnPlanId = parseUuidOrNull(optionalText(form, 'plan_id'))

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

        if (returnPlanId) {
          let msg =
            decision === 'verified'
              ? 'Course examination verified under four-eyes control; linked T-module status updated.'
              : 'Course completion record rejected.'
          return redirect(`${routes.training.planDetail.href({ planId: returnPlanId })}?message=${encodeURIComponent(msg)}`)
        }
        return redirect(`${routes.training.index.href()}?message=${encodeURIComponent(`Training record ${decision}.`)}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        if (returnPlanId) {
          let loaded = await loadPlanDetailData(context, returnPlanId, auth.activeRole, auth.userId)
          if (loaded) {
            return render(
              context,
              <TrainingPlanDetailPage
                csrf={getCsrfToken(context)}
                role={auth.activeRole}
                userId={auth.userId}
                detail={loaded.detail}
                practicalLogs={loaded.practicalLogs}
                coursesCatalog={loaded.coursesCatalog}
                traineeTrainingRecords={loaded.traineeTrainingRecords}
                callerCanExamine={loaded.callerCanExamine}
                callerCanTutor={loaded.callerCanTutor}
                error={safeActionError(error, 'Failed to verify training record')}
              />,
              { status: actionStatusFor(error) },
            )
          }
        }
        let data = await loadTrainingData(context, auth.activeRole, auth.userId)
        return render(
          context,
          <TrainingPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            myQualifications={data.myQualifications}
            courses={data.courses}
            pendingVerifications={data.pendingVerifications}
            myRecentRecords={data.myRecentRecords}
            myPendingCourses={data.myPendingCourses}
            pendingPracticalLogs={data.pendingPracticalLogs}
            pendingMonitoring={data.pendingMonitoring}
            activeTrainingPlans={data.activeTrainingPlans}
            pendingRemedialCases={data.pendingRemedialCases}
            error={safeActionError(error, 'Failed to verify training record')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async practicalSignOff(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_auditor', 'int_manager', 'int_hr', 'int_training', 'int_compliance'])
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
        let data = await loadTrainingData(context, auth.activeRole, auth.userId)
        return render(
          context,
          <TrainingPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            myQualifications={data.myQualifications}
            courses={data.courses}
            pendingVerifications={data.pendingVerifications}
            myRecentRecords={data.myRecentRecords}
            myPendingCourses={data.myPendingCourses}
            pendingPracticalLogs={data.pendingPracticalLogs}
            pendingMonitoring={data.pendingMonitoring}
            activeTrainingPlans={data.activeTrainingPlans}
            pendingRemedialCases={data.pendingRemedialCases}
            error={safeActionError(error, 'Failed to sign off practical training log')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async monitoringCreate(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_auditor', 'int_manager', 'int_hr', 'int_training', 'int_compliance'])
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
        return redirect(
          `${routes.training.monitoringIndex.href()}?message=${encodeURIComponent('Activity monitoring record submitted for four-eyes review.')}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let [monitoringRecords, staffDirectory] = await Promise.all([
          client.select('activity_monitoring_records', { order: 'monitoring_date.desc,created_at.desc', limit: '100' }).catch(() => []),
          client.select('user_directory', { order: 'display_name.asc' }).catch(() => []),
        ])
        return render(
          context,
          <MonitoringWorkflowPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            monitoringRecords={monitoringRecords || []}
            staffDirectory={staffDirectory || []}
            error={safeActionError(error, 'Failed to record activity monitoring')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async planCreate(context) {
      let auth = requireRole(context, PLAN_PREPARE_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let targetUserId = validateUuid(optionalText(form, 'user_id') ?? '', 'user_id')
        let title = ensureText(form.get('title'), 'title')
        let planKind = (optionalText(form, 'plan_kind') ?? 'onboarding') as 'onboarding' | 'scope_expansion' | 'remedial' | 'prior_ro_transfer'
        let targetCompletionDate = optionalText(form, 'target_completion_date')
        let assignedTutorId = parseUuidOrNull(optionalText(form, 'assigned_tutor_id'))
        let notes = optionalText(form, 'notes')

        const validLevels = new Set(['T', 'Q', 'L'])
        let targetMap = new Map<string, { row_code: string; col_code: string; target_level: 'T' | 'Q' | 'L' }>()

        for (let [key, value] of form.entries()) {
          if (!key.startsWith('cell__') || typeof value !== 'string') continue
          let lvl = value.trim().toUpperCase()
          if (!validLevels.has(lvl)) continue
          let rest = key.slice('cell__'.length)
          let sep = rest.indexOf('__')
          if (sep <= 0) continue
          let rCode = rest.slice(0, sep).toUpperCase()
          let cCode = rest.slice(sep + 2).toUpperCase()
          if (rCode && cCode) {
            targetMap.set(`${rCode}:${cCode}`, {
              row_code: rCode,
              col_code: cCode,
              target_level: lvl as 'T' | 'Q' | 'L',
            })
          }
        }

        let bulkRows = form
          .getAll('bulk_row_codes')
          .filter((v): v is string => typeof v === 'string' && v.trim().length > 0)
          .map((v) => v.trim().toUpperCase())
        if (bulkRows.length > 0) {
          let bulkCols = new Set(
            form
              .getAll('bulk_col_codes')
              .filter((v): v is string => typeof v === 'string' && v.trim().length > 0)
              .map((v) => v.trim().toUpperCase()),
          )
          let rawBulkLevel = (optionalText(form, 'bulk_target_level') ?? optionalText(form, 'target_level') ?? 'Q').toUpperCase()
          let bulkLevel = (validLevels.has(rawBulkLevel) ? rawBulkLevel : 'Q') as 'T' | 'Q' | 'L'

          let [rowsCatalog, colsCatalog, rulesCatalog] = await Promise.all([
            client.select('qual_matrix_rows', { active: 'eq.true' }),
            client.select('qual_matrix_columns', {}),
            client.select('qual_matrix_cell_rules', {}),
          ])
          let rowSectionMap = new Map<string, string>()
          for (let r of rowsCatalog || []) rowSectionMap.set(r.code.toUpperCase(), r.section)

          let colsBySection = new Map<string, string[]>()
          for (let c of colsCatalog || []) {
            let list = colsBySection.get(c.section) ?? []
            list.push(c.code.toUpperCase())
            colsBySection.set(c.section, list)
          }

          let naCells = new Set<string>()
          for (let rule of rulesCatalog || []) {
            if (!rule.is_applicable) {
              naCells.add(`${rule.row_code.toUpperCase()}:${rule.col_code.toUpperCase()}`)
            }
          }

          for (let rCode of bulkRows) {
            let sec = rowSectionMap.get(rCode)
            if (!sec) continue
            let secCols = colsBySection.get(sec) ?? []
            for (let cCode of secCols) {
              if (naCells.has(`${rCode}:${cCode}`)) continue
              if (bulkCols.size > 0 && !bulkCols.has(cCode)) continue
              let key = `${rCode}:${cCode}`
              if (!targetMap.has(key)) {
                targetMap.set(key, { row_code: rCode, col_code: cCode, target_level: bulkLevel })
              }
            }
          }
        }

        if (targetMap.size === 0) {
          let rowCode = optionalText(form, 'row_code')?.toUpperCase()
          let colCode = optionalText(form, 'col_code')?.toUpperCase()
          if (rowCode && colCode) {
            let rawLvl = (optionalText(form, 'target_level') ?? 'Q').toUpperCase()
            let lvl = (validLevels.has(rawLvl) ? rawLvl : 'Q') as 'T' | 'Q' | 'L'
            targetMap.set(`${rowCode}:${colCode}`, { row_code: rowCode, col_code: colCode, target_level: lvl })
          }
        }

        let targets = Array.from(targetMap.values())
        if (targets.length === 0) {
          throw new ValidationError({
            targets: 'Select at least one qualification row or matrix cell to include in the training plan.',
          })
        }

        let res = await client.rpc<TrainingPlanCreateResult>('training_plan_create', {
          p_user_id: targetUserId,
          p_title: title,
          p_plan_kind: planKind,
          p_targets: targets,
          p_target_completion_date: targetCompletionDate,
          p_assigned_tutor_id: assignedTutorId,
          p_notes: notes,
          p_require_approval: true,
        })

        let msg = `Training plan submitted for four-eyes approval (${targets.length} target cell(s), ${res.enrolled_modules} T/P module(s) & ${res.enrolled_courses} course(s) enrolled).`
        return redirect(`${routes.training.planDetail.href({ planId: res.plan_id })}?message=${encodeURIComponent(msg)}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let [staffDirectory, matrixRows, matrixColumns, matrixCellRules] = await Promise.all([
          client.select('user_directory', { order: 'display_name.asc' }).catch(() => []),
          client.select('qual_matrix_rows', { active: 'eq.true', order: 'section.asc,sort_order.asc' }).catch(() => []),
          client.select('qual_matrix_columns', { order: 'section.asc,sort_order.asc' }).catch(() => []),
          client.select('qual_matrix_cell_rules', {}).catch(() => []),
        ])
        return render(
          context,
          <TrainingPlanNewPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            staffDirectory={staffDirectory || []}
            matrixRows={matrixRows || []}
            matrixColumns={matrixColumns || []}
            matrixCellRules={matrixCellRules || []}
            error={safeActionError(error, 'Failed to create training plan')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async moduleExamine(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_auditor', 'int_manager', 'int_training', 'int_compliance'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let planId = validateUuid(optionalText(form, 'plan_id') ?? '', 'plan_id')

      try {
        let enrollmentId = validateUuid(optionalText(form, 'enrollment_id') ?? '', 'enrollment_id')
        let examDate = optionalText(form, 'exam_date') ?? new Date().toISOString().slice(0, 10)
        let examScore = parseOptionalNumber(optionalText(form, 'exam_score'), 'exam_score')
        if (examScore === null) {
          throw new ValidationError({ exam_score: 'exam_score is required' })
        }
        let examMethod = validateEnum(
          optionalText(form, 'exam_method') ?? 'written',
          ['written', 'oral', 'online', 'combined'] as const,
          'exam_method',
        )
        let rawPassed = optionalText(form, 'passed')
        let passed = rawPassed === null ? true : validateEnum(rawPassed, ['true', 'false'] as const, 'passed') === 'true'
        let remarks = optionalText(form, 'remarks')
        let shortTermEvalNotes = optionalText(form, 'short_term_eval_notes')

        let status = await client.rpc('training_module_examine', {
          p_enrollment_id: enrollmentId,
          p_exam_date: examDate,
          p_exam_score: examScore,
          p_exam_method: examMethod,
          p_passed: passed,
          p_remarks: remarks,
          p_short_term_eval_notes: shortTermEvalNotes,
        })

        let msg = `Theoretical module examination recorded (${status}).`
        return redirect(`${routes.training.planDetail.href({ planId })}?message=${encodeURIComponent(msg)}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error)
        if (protocolResponse) return protocolResponse
        let loaded = await loadPlanDetailData(context, planId, auth.activeRole, auth.userId)
        if (!loaded) return notFoundResponse(context, 'Training plan not found')
        return render(
          context,
          <TrainingPlanDetailPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            detail={loaded.detail}
            practicalLogs={loaded.practicalLogs}
            coursesCatalog={loaded.coursesCatalog}
            traineeTrainingRecords={loaded.traineeTrainingRecords}
            callerCanExamine={loaded.callerCanExamine}
            callerCanTutor={loaded.callerCanTutor}
            error={trainingPlanActionError(error, 'Failed to record theoretical module examination')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async moduleTutorConfirm(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_auditor', 'int_manager', 'int_training', 'int_compliance'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let planId = validateUuid(optionalText(form, 'plan_id') ?? '', 'plan_id')

      try {
        let enrollmentId = validateUuid(optionalText(form, 'enrollment_id') ?? '', 'enrollment_id')
        let remarks = optionalText(form, 'remarks')
        let shortTermEvalNotes = optionalText(form, 'short_term_eval_notes')

        let status = await client.rpc('training_module_tutor_confirm', {
          p_enrollment_id: enrollmentId,
          p_remarks: remarks,
          p_short_term_eval_notes: shortTermEvalNotes,
        })

        let msg = `Practical module confirmed by tutor (${status}).`
        return redirect(`${routes.training.planDetail.href({ planId })}?message=${encodeURIComponent(msg)}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error)
        if (protocolResponse) return protocolResponse
        let loaded = await loadPlanDetailData(context, planId, auth.activeRole, auth.userId)
        if (!loaded) return notFoundResponse(context, 'Training plan not found')
        return render(
          context,
          <TrainingPlanDetailPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            detail={loaded.detail}
            practicalLogs={loaded.practicalLogs}
            coursesCatalog={loaded.coursesCatalog}
            traineeTrainingRecords={loaded.traineeTrainingRecords}
            callerCanExamine={loaded.callerCanExamine}
            callerCanTutor={loaded.callerCanTutor}
            error={trainingPlanActionError(error, 'Failed to confirm practical module')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async planGrantTarget(context) {
      let auth = requireRole(context, PLAN_GRANT_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let planId = validateUuid(optionalText(form, 'plan_id') ?? '', 'plan_id')

      try {
        let targetId = validateUuid(optionalText(form, 'target_id') ?? '', 'target_id')
        let reason = validateReason(optionalText(form, 'reason') ?? 'All T and P modules examined and confirmed')

        await client.rpc('training_plan_grant_target', {
          p_target_id: targetId,
          p_reason: reason,
        })

        let msg = 'Target qualification matrix cell granted from completed training plan.'
        return redirect(`${routes.training.planDetail.href({ planId })}?message=${encodeURIComponent(msg)}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let loaded = await loadPlanDetailData(context, planId, auth.activeRole, auth.userId)
        if (!loaded) return notFoundResponse(context, 'Training plan not found')
        return render(
          context,
          <TrainingPlanDetailPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            detail={loaded.detail}
            practicalLogs={loaded.practicalLogs}
            coursesCatalog={loaded.coursesCatalog}
            traineeTrainingRecords={loaded.traineeTrainingRecords}
            callerCanExamine={loaded.callerCanExamine}
            callerCanTutor={loaded.callerCanTutor}
            error={safeActionError(error, 'Failed to grant training plan target qualification')}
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
