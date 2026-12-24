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

export const commandsPartB: Pick<ActionMap, 'verify' | 'practicalSignOff' | 'monitoringCreate' | 'planCreate' | 'moduleExamine' | 'moduleTutorConfirm' | 'planGrantTarget'> = {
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
      let auth = requireRole(context, QUAL_PRACTICAL_SIGN_OFF_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let id = validateUuid(optionalText(form, 'id') ?? '', 'id')
        // C-2: Explicit competency_rating is mandatory — never default to 'satisfactory'.
        let rating = requireEnum(form, 'competency_rating', [
          'satisfactory',
          'needs_improvement',
          'unsatisfactory',
        ] as const)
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
      let auth = requireRole(context, QUAL_MONITORING_CREATE_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let monitoredUserId = validateUuid(optionalText(form, 'monitored_user_id') ?? '', 'monitored_user_id')
        let monitoringDate = optionalText(form, 'monitoring_date') ?? new Date().toISOString().slice(0, 10)
        let monitoringKind = requireEnum(form, 'monitoring_kind', [
          'field_survey',
          'audit_witness',
          'plan_approval_review',
          'office_review',
        ] as const)
        // C-2: Explicit outcome is mandatory — never default to 'satisfactory'.
        let outcome = requireEnum(form, 'outcome', [
          'satisfactory',
          'satisfactory_with_observations',
          'unsatisfactory',
        ] as const)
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
        let examScore = optionalNumber(optionalText(form, 'exam_score'), 'exam_score')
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

}
