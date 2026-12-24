import { commands } from './commands.tsx'
import { optionalNumber } from '../validation.ts'
import { softLoadValue } from '../../lib/load.ts'
import type { RemedialCaseOpenResult, TrainingPlanCreateResult, TrainingPlanDetail } from '@mms/pgrst-client'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../routes.ts'
import { forbiddenResponse, getPgrst, notFoundResponse, render, requireRole } from '../context.ts'
import { actionStatusFor, mutationProtocolResponse, safeActionError } from '../errors.ts'
import { parseUuidOrNull } from '../utils.ts'
import { ensureText, optionalText, requireEnum, validateEnum, validateReason, validateUuid, ValidationError } from '../validation.ts'
import { INTERNAL_STAFF_ROLES, QUAL_MONITORING_CREATE_ROLES, QUAL_PRACTICAL_SIGN_OFF_ROLES } from '../../auth/capabilities.ts'
import { TrainingPage } from './pages/index.tsx'
import { CompetencyDossierPage } from './pages/dossier.tsx'
import { TrainingPlanNewPage } from './pages/plan-new.tsx'
import { TrainingPlanDetailPage } from './pages/plan-detail.tsx'
import { MonitoringWorkflowPage } from './pages/monitoring.tsx'
import { ComplianceWorkflowPage } from './pages/compliance.tsx'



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
    softLoadValue(context, 'qual_remedial_cases', () => client.select('qual_remedial_cases', { order: 'created_at.desc', limit: '100' }), []),
    softLoadValue(context, 'staff_qualifications', () => client.select('staff_qualifications', { order: 'created_at.desc', limit: '200' }), []),
    softLoadValue(context, 'user_directory', () => client.select('user_directory', { order: 'display_name.asc' }), []),
    softLoadValue(context, 'training_courses', () => client.select('training_courses', { active: 'eq.true', order: 'code.asc' }), []),
  ])
  return {
    remedialCases: remedialCases || [],
    staffQualifications: staffQualifications || [],
    staffDirectory: staffDirectory || [],
    courses: courses || [],
  }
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
      ? softLoadValue(context, 'staff_training_records', () => client
          .select('staff_training_records', {
            status: 'eq.submitted',
            user_id: `neq.${userId}`,
            order: 'created_at.asc',
            limit: '50',
          }), [])
      : Promise.resolve([]),
    softLoadValue(context, 'staff_training_records', () => client
      .select('staff_training_records', {
        user_id: `eq.${userId}`,
        order: 'completed_on.desc,created_at.desc',
        limit: '10',
      }), []),
    softLoadValue(context, 'qual_course_enrollments', () => client
      .select('qual_course_enrollments', {
        user_id: `eq.${userId}`,
        status: 'in.(enrolled,in_progress,overdue)',
        order: 'due_date.asc.nullslast,created_at.desc',
        limit: '25',
      }), []),
    softLoadValue(context, 'practical_training_logs', () => client
      .select('practical_training_logs', {
        signed_off_at: 'is.null',
        order: 'activity_date.asc,created_at.asc',
        limit: '50',
      }), []),
    softLoadValue(context, 'activity_monitoring_records', () => client
      .select('activity_monitoring_records', {
        review_status: 'eq.submitted',
        order: 'monitoring_date.asc,created_at.asc',
        limit: '50',
      }), []),
    softLoadValue(context, 'qual_training_plans', () => client
      .select('qual_training_plans', {
        status: 'in.(draft,pending_approval,active)',
        order: 'created_at.desc',
        limit: '50',
      }), []),
    softLoadValue(context, 'qual_remedial_cases', () => client
      .select('qual_remedial_cases', {
        status: 'eq.reinstatement_proposed',
        order: 'created_at.asc',
        limit: '50',
      }), []),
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
    softLoadValue(context, 'training_plan_get', () => client.rpc<TrainingPlanDetail>('training_plan_get', { p_plan_id: planId }), null),
    softLoadValue(context, 'staff_competency_dossier', () => client.rpc('staff_competency_dossier', { p_user_id: callerUserId }), null),
    softLoadValue(context, 'training_courses', () => client.select('training_courses', { active: 'eq.true', order: 'code.asc' }), []),
  ])
  if (!detail) return null
  let [practicalLogs, traineeTrainingRecords] = await Promise.all([
    softLoadValue(context, 'practical_training_logs', () => client
      .select('practical_training_logs', {
        trainee_user_id: `eq.${detail.plan.user_id}`,
        order: 'activity_date.desc,created_at.desc',
        limit: '50',
      }), []),
    softLoadValue(context, 'staff_training_records', () => client
      .select('staff_training_records', {
        user_id: `eq.${detail.plan.user_id}`,
        order: 'completed_on.desc,created_at.desc',
        limit: '200',
      }), []),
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
        softLoadValue(context, 'user_directory', () => client.select('user_directory', { order: 'display_name.asc' }), []),
        softLoadValue(context, 'qual_matrix_rows', () => client.select('qual_matrix_rows', { active: 'eq.true', order: 'section.asc,sort_order.asc' }), []),
        softLoadValue(context, 'qual_matrix_columns', () => client.select('qual_matrix_columns', { order: 'section.asc,sort_order.asc' }), []),
        softLoadValue(context, 'qual_matrix_cell_rules', () => client.select('qual_matrix_cell_rules', {}), []),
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
        softLoadValue(context, 'activity_monitoring_records', () => client.select('activity_monitoring_records', { order: 'monitoring_date.desc,created_at.desc', limit: '100' }), []),
        softLoadValue(context, 'user_directory', () => client.select('user_directory', { order: 'display_name.asc' }), []),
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
          softLoadValue(context, 'activity_monitoring_records', () => client.select('activity_monitoring_records', { order: 'monitoring_date.desc,created_at.desc', limit: '100' }), []),
          softLoadValue(context, 'user_directory', () => client.select('user_directory', { order: 'display_name.asc' }), []),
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

    ...commands,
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
