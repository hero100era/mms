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
import {
  COMPLIANCE_ROLES,
  loadComplianceData,
  loadPlanDetailData,
  loadTrainingData,
  parseCodeList,
  PLAN_APPROVE_ROLES,
  PLAN_GRANT_ROLES,
  PLAN_PREPARE_ROLES,
  QUAL_SUSPEND_ROLES,
  REMEDIAL_ROLES,
  TRAINING_VERIFY_ROLES,
  trainingPlanActionError,
} from './shared.ts'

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
