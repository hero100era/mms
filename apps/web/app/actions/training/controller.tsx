import { commands } from './commands.tsx'
import { optionalNumber } from '../validation.ts'
import { softLoadValue, formatDegradedLabels } from '../../lib/load.ts'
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
      let degradedLabels: string[] = []
      let [staffDirectory, matrixRows, matrixColumns, matrixCellRules] = await Promise.all([
        softLoadValue(context, 'user_directory', () => client.select('user_directory', { order: 'display_name.asc' }), [], degradedLabels),
        softLoadValue(context, 'qual_matrix_rows', () => client.select('qual_matrix_rows', { active: 'eq.true', order: 'section.asc,sort_order.asc' }), [], degradedLabels),
        softLoadValue(context, 'qual_matrix_columns', () => client.select('qual_matrix_columns', { order: 'section.asc,sort_order.asc' }), [], degradedLabels),
        softLoadValue(context, 'qual_matrix_cell_rules', () => client.select('qual_matrix_cell_rules', {}), [], degradedLabels),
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
      let degradedLabels: string[] = []
      let [monitoringRecords, staffDirectory] = await Promise.all([
        softLoadValue(context, 'activity_monitoring_records', () => client.select('activity_monitoring_records', { order: 'monitoring_date.desc,created_at.desc', limit: '100' }), [], degradedLabels),
        softLoadValue(context, 'user_directory', () => client.select('user_directory', { order: 'display_name.asc' }), [], degradedLabels),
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
        let degradedLabels: string[] = []
      let [monitoringRecords, staffDirectory] = await Promise.all([
          softLoadValue(context, 'activity_monitoring_records', () => client.select('activity_monitoring_records', { order: 'monitoring_date.desc,created_at.desc', limit: '100' }), [], degradedLabels),
          softLoadValue(context, 'user_directory', () => client.select('user_directory', { order: 'display_name.asc' }), [], degradedLabels),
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
          courseEnrollments={data.courseEnrollments}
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
