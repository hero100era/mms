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


type ControllerType = ReturnType<typeof createController<typeof routes.training>>
type ActionMap = Parameters<typeof createController<typeof routes.training>>[1]['actions']

export const commandsPartA: Pick<ActionMap, 'remedialOpen' | 'remedialRequirementComplete' | 'remedialProposeReinstatement' | 'remedialReinstate' | 'qualificationSuspend' | 'qualificationReinstate' | 'submit'> = {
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
        let durationHours = optionalNumber(optionalText(form, 'duration_hours'), 'duration_hours') ?? 0
        let examScore = optionalNumber(optionalText(form, 'exam_score'), 'exam_score')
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

}
