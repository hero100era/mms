import type { TrainingPlanCreateResult, TrainingPlanDetail } from '@mms/pgrst-client'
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
  'int_training',
  'int_finance',
  'int_sysadmin',
] as const

const TRAINING_VERIFY_ROLES = ['int_hr', 'int_training', 'int_compliance', 'int_manager'] as const
const COURSE_ADMIN_ROLES = ['int_hr', 'int_training', 'int_compliance'] as const
const PLAN_PREPARE_ROLES = ['int_training', 'int_manager', 'int_compliance', 'int_hr'] as const
const PLAN_GRANT_ROLES = ['int_training', 'int_compliance', 'int_hr'] as const

function parseOptionalNumber(raw: string | null, field: string): number | null {
  if (!raw) return null
  let n = Number(raw)
  if (!Number.isFinite(n)) {
    throw new ValidationError({ [field]: `Invalid number for ${field}` })
  }
  return n
}

async function loadTrainingData(context: Parameters<typeof getPgrst>[0], role: string, requestedPlanId?: string | null) {
  let client = getPgrst(context)
  let canSelectStaff = (TRAINING_VERIFY_ROLES as readonly string[]).includes(role)
  let [
    myQualifications,
    courses,
    records,
    practicalLogs,
    monitoringRecords,
    staffDirectory,
    trainingPlans,
    courseEnrollments,
    matrixRows,
    matrixColumns,
    matrixCellRules,
  ] = await Promise.all([
    client.rpc('my_qualifications'),
    client.select('training_courses', { active: 'eq.true', order: 'training_kind.asc,code.asc' }),
    client.select('staff_training_records', { order: 'completed_on.desc,created_at.desc', limit: '200' }),
    client.select('practical_training_logs', { order: 'activity_date.desc,created_at.desc', limit: '100' }).catch(() => []),
    client.select('activity_monitoring_records', { order: 'monitoring_date.desc,created_at.desc', limit: '100' }).catch(() => []),
    canSelectStaff
      ? client.select('user_directory', { order: 'display_name.asc' }).catch(() => [])
      : Promise.resolve([]),
    client.select('qual_training_plans', { order: 'created_at.desc', limit: '50' }).catch(() => []),
    client.select('qual_course_enrollments', { order: 'created_at.desc', limit: '100' }).catch(() => []),
    client.select('qual_matrix_rows', { active: 'eq.true', order: 'section.asc,sort_order.asc' }).catch(() => []),
    client.select('qual_matrix_columns', { order: 'section.asc,sort_order.asc' }).catch(() => []),
    client.select('qual_matrix_cell_rules', {}).catch(() => []),
  ])
  let plansList = trainingPlans || []
  let activePlanId = requestedPlanId ?? plansList[0]?.id ?? null
  let selectedPlan: TrainingPlanDetail | null = activePlanId
    ? await client.rpc('training_plan_get', { p_plan_id: activePlanId }).catch(() => null)
    : null
  return {
    myQualifications: Array.isArray(myQualifications) ? myQualifications : [],
    courses: courses || [],
    records: records || [],
    practicalLogs: practicalLogs || [],
    monitoringRecords: monitoringRecords || [],
    staffDirectory: staffDirectory || [],
    trainingPlans: plansList,
    courseEnrollments: courseEnrollments || [],
    matrixRows: matrixRows || [],
    matrixColumns: matrixColumns || [],
    matrixCellRules: matrixCellRules || [],
    selectedPlan,
  }
}

export default createController(routes.training, {
  actions: {
    async index(context) {
      let auth = requireRole(context, INTERNAL_STAFF_ROLES)
      let url = context.url ?? new URL(context.request.url)
      let message = url.searchParams.get('message') ?? undefined
      let requestedPlanId = parseUuidOrNull(url.searchParams.get('plan_id'))
      let data = await loadTrainingData(context, auth.activeRole, requestedPlanId)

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
          trainingPlans={data.trainingPlans}
          courseEnrollments={data.courseEnrollments}
          matrixRows={data.matrixRows}
          matrixColumns={data.matrixColumns}
          matrixCellRules={data.matrixCellRules}
          selectedPlan={data.selectedPlan ?? undefined}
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

    async planCreate(context) {
      let auth = requireRole(context, PLAN_PREPARE_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let targetUserId = validateUuid(optionalText(form, 'user_id') ?? '', 'user_id')
        let title = ensureText(form.get('title'), 'title')
        let planKind = (optionalText(form, 'plan_kind') ?? 'onboarding') as 'onboarding' | 'upgrade' | 'remedial'
        let targetCompletionDate = optionalText(form, 'target_completion_date')
        let assignedTutorId = parseUuidOrNull(optionalText(form, 'assigned_tutor_id'))
        let notes = optionalText(form, 'notes')

        const validLevels = new Set(['T', 'Q', 'L'])
        let targetMap = new Map<string, { row_code: string; col_code: string; target_level: 'T' | 'Q' | 'L' }>()

        // 1. Exact cell-by-cell selections from the 3-grid Qualification Matrix (cell__<ROW>__<COL> = T|Q|L)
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

        // 2. Quick bulk row checkboxes (bulk_row_codes + optional bulk_col_codes + bulk_target_level)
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

        // 3. Backward-compatible single-target fallback (row_code + col_code + target_level)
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
        })

        let msg = `Training plan created (${targets.length} target cell(s), ${res.enrolled_modules} T/P module(s) & ${res.enrolled_courses} course(s) auto-enrolled).`
        return redirect(`${routes.training.index.href()}?plan_id=${encodeURIComponent(res.plan_id)}&message=${encodeURIComponent(msg)}`)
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
            trainingPlans={data.trainingPlans}
            courseEnrollments={data.courseEnrollments}
            matrixRows={data.matrixRows}
          matrixColumns={data.matrixColumns}
          matrixCellRules={data.matrixCellRules}
            selectedPlan={data.selectedPlan ?? undefined}
            error={safeActionError(error, 'Failed to create training plan')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async moduleExamine(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_auditor', 'int_manager', 'int_hr', 'int_training', 'int_compliance'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let enrollmentId = validateUuid(optionalText(form, 'enrollment_id') ?? '', 'enrollment_id')
        let planId = parseUuidOrNull(optionalText(form, 'plan_id'))
        let examDate = optionalText(form, 'exam_date') ?? new Date().toISOString().slice(0, 10)
        let examScore = parseOptionalNumber(optionalText(form, 'exam_score'), 'exam_score') ?? 0
        let examMethod = (optionalText(form, 'exam_method') ?? 'written') as 'written' | 'oral' | 'online' | 'combined'
        let passed = optionalText(form, 'passed') !== 'false'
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

        let q = planId ? `plan_id=${encodeURIComponent(planId)}&` : ''
        return redirect(`${routes.training.index.href()}?${q}message=${encodeURIComponent(`Theoretical module examination recorded (${status}).`)}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let planId = parseUuidOrNull(optionalText(form, 'plan_id'))
        let data = await loadTrainingData(context, auth.activeRole, planId)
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
            trainingPlans={data.trainingPlans}
            courseEnrollments={data.courseEnrollments}
            matrixRows={data.matrixRows}
          matrixColumns={data.matrixColumns}
          matrixCellRules={data.matrixCellRules}
            selectedPlan={data.selectedPlan ?? undefined}
            error={safeActionError(error, 'Failed to record theoretical module examination')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async moduleTutorConfirm(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_auditor', 'int_manager', 'int_hr', 'int_training', 'int_compliance'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let enrollmentId = validateUuid(optionalText(form, 'enrollment_id') ?? '', 'enrollment_id')
        let planId = parseUuidOrNull(optionalText(form, 'plan_id'))
        let remarks = optionalText(form, 'remarks')
        let shortTermEvalNotes = optionalText(form, 'short_term_eval_notes')

        let status = await client.rpc('training_module_tutor_confirm', {
          p_enrollment_id: enrollmentId,
          p_remarks: remarks,
          p_short_term_eval_notes: shortTermEvalNotes,
        })

        let q = planId ? `plan_id=${encodeURIComponent(planId)}&` : ''
        return redirect(`${routes.training.index.href()}?${q}message=${encodeURIComponent(`Practical module confirmed by tutor (${status}).`)}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let planId = parseUuidOrNull(optionalText(form, 'plan_id'))
        let data = await loadTrainingData(context, auth.activeRole, planId)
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
            trainingPlans={data.trainingPlans}
            courseEnrollments={data.courseEnrollments}
            matrixRows={data.matrixRows}
          matrixColumns={data.matrixColumns}
          matrixCellRules={data.matrixCellRules}
            selectedPlan={data.selectedPlan ?? undefined}
            error={safeActionError(error, 'Failed to confirm practical module')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async moduleCreditPrior(context) {
      let auth = requireRole(context, ['int_training', 'int_compliance'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let enrollmentId = validateUuid(optionalText(form, 'enrollment_id') ?? '', 'enrollment_id')
        let planId = parseUuidOrNull(optionalText(form, 'plan_id'))
        let exemptionReason = validateReason(optionalText(form, 'exemption_reason') ?? '')

        let status = await client.rpc('training_module_credit_prior_experience', {
          p_enrollment_id: enrollmentId,
          p_exemption_reason: exemptionReason,
        })

        let q = planId ? `plan_id=${encodeURIComponent(planId)}&` : ''
        return redirect(`${routes.training.index.href()}?${q}message=${encodeURIComponent(`Module credited via prior RO experience (${status}).`)}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let planId = parseUuidOrNull(optionalText(form, 'plan_id'))
        let data = await loadTrainingData(context, auth.activeRole, planId)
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
            trainingPlans={data.trainingPlans}
            courseEnrollments={data.courseEnrollments}
            matrixRows={data.matrixRows}
            matrixColumns={data.matrixColumns}
            matrixCellRules={data.matrixCellRules}
            selectedPlan={data.selectedPlan ?? undefined}
            error={safeActionError(error, 'Failed to credit prior RO experience')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async planGrantTarget(context) {
      let auth = requireRole(context, PLAN_GRANT_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let targetId = validateUuid(optionalText(form, 'target_id') ?? '', 'target_id')
        let planId = parseUuidOrNull(optionalText(form, 'plan_id'))
        let reason = validateReason(optionalText(form, 'reason') ?? 'All T and P modules examined and confirmed')

        await client.rpc('training_plan_grant_target', {
          p_target_id: targetId,
          p_reason: reason,
        })

        let q = planId ? `plan_id=${encodeURIComponent(planId)}&` : ''
        return redirect(`${routes.training.index.href()}?${q}message=${encodeURIComponent('Target qualification matrix cell granted from completed training plan.')}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let planId = parseUuidOrNull(optionalText(form, 'plan_id'))
        let data = await loadTrainingData(context, auth.activeRole, planId)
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
            trainingPlans={data.trainingPlans}
            courseEnrollments={data.courseEnrollments}
            matrixRows={data.matrixRows}
          matrixColumns={data.matrixColumns}
          matrixCellRules={data.matrixCellRules}
            selectedPlan={data.selectedPlan ?? undefined}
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
