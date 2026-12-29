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



export const TRAINING_VERIFY_ROLES = ['int_hr', 'int_training', 'int_compliance', 'int_manager'] as const
export const PLAN_PREPARE_ROLES = ['int_training', 'int_manager', 'int_compliance', 'int_hr'] as const
export const PLAN_APPROVE_ROLES = ['int_training', 'int_compliance', 'int_manager'] as const
export const PLAN_GRANT_ROLES = ['int_training', 'int_compliance', 'int_hr'] as const
export const COMPLIANCE_ROLES = ['int_training', 'int_compliance', 'int_manager', 'int_hr'] as const
export const REMEDIAL_ROLES = ['int_training', 'int_compliance'] as const
export const QUAL_SUSPEND_ROLES = ['int_hr', 'int_compliance'] as const

export function parseCodeList(raw: string | null): string[] {
  if (!raw) return []
  return raw
    .split(/[,;\n]+/)
    .map((s) => s.trim().toUpperCase())
    .filter((s) => s.length > 0)
}

export async function loadComplianceData(context: Parameters<typeof getPgrst>[0]) {
  let client = getPgrst(context)
  let degradedLabels: string[] = []
  let [remedialCases, staffQualifications, staffDirectory, courses, courseEnrollments] = await Promise.all([
    softLoadValue(context, 'qual_remedial_cases', () => client.select('qual_remedial_cases', { order: 'created_at.desc', limit: '100' }), [], degradedLabels),
    softLoadValue(context, 'staff_qualifications', () => client.select('staff_qualifications', { order: 'created_at.desc', limit: '200' }), [], degradedLabels),
    softLoadValue(context, 'user_directory', () => client.select('user_directory', { order: 'display_name.asc' }), [], degradedLabels),
    softLoadValue(context, 'training_courses', () => client.select('training_courses', { active: 'eq.true', order: 'code.asc' }), [], degradedLabels),
    softLoadValue(context, 'qual_course_enrollments', () => client.select('qual_course_enrollments', { order: 'created_at.desc', limit: '100' }), [], degradedLabels),
  ])
  return {
    remedialCases: remedialCases || [],
    staffQualifications: staffQualifications || [],
    staffDirectory: staffDirectory || [],
    courses: courses || [],
    courseEnrollments: courseEnrollments || [],
  }
}



export function trainingPlanActionError(error: unknown, fallback: string): string {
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

export async function loadTrainingData(context: Parameters<typeof getPgrst>[0], role: string, userId: string) {
  let client = getPgrst(context)
  let degradedLabels: string[] = []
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
          }), [], degradedLabels)
      : Promise.resolve([]),
    softLoadValue(context, 'staff_training_records', () => client
      .select('staff_training_records', {
        user_id: `eq.${userId}`,
        order: 'completed_on.desc,created_at.desc',
        limit: '10',
      }), [], degradedLabels),
    softLoadValue(context, 'qual_course_enrollments', () => client
      .select('qual_course_enrollments', {
        user_id: `eq.${userId}`,
        status: 'in.(enrolled,in_progress,overdue)',
        order: 'due_date.asc.nullslast,created_at.desc',
        limit: '25',
      }), [], degradedLabels),
    softLoadValue(context, 'practical_training_logs', () => client
      .select('practical_training_logs', {
        signed_off_at: 'is.null',
        order: 'activity_date.asc,created_at.asc',
        limit: '50',
      }), [], degradedLabels),
    softLoadValue(context, 'activity_monitoring_records', () => client
      .select('activity_monitoring_records', {
        review_status: 'eq.submitted',
        order: 'monitoring_date.asc,created_at.asc',
        limit: '50',
      }), [], degradedLabels),
    softLoadValue(context, 'qual_training_plans', () => client
      .select('qual_training_plans', {
        status: 'in.(draft,pending_approval,active)',
        order: 'created_at.desc',
        limit: '50',
      }), [], degradedLabels),
    softLoadValue(context, 'qual_remedial_cases', () => client
      .select('qual_remedial_cases', {
        status: 'eq.reinstatement_proposed',
        order: 'created_at.asc',
        limit: '50',
      }), [], degradedLabels),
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

export async function loadPlanDetailData(
  context: Parameters<typeof getPgrst>[0],
  planId: string,
  callerRole: string,
  callerUserId: string,
) {
  let client = getPgrst(context)
  let degradedLabels: string[] = []
  let [detail, callerDossier, coursesCatalog] = await Promise.all([
    client.rpc<TrainingPlanDetail>('training_plan_get', { p_plan_id: planId }),
    softLoadValue(context, 'staff_competency_dossier', () => client.rpc('staff_competency_dossier', { p_user_id: callerUserId }), null, degradedLabels),
    softLoadValue(context, 'training_courses', () => client.select('training_courses', { active: 'eq.true', order: 'code.asc' }), [], degradedLabels),
  ])
  if (!detail) return null
  let [practicalLogs, traineeTrainingRecords] = await Promise.all([
    softLoadValue(context, 'practical_training_logs', () => client
      .select('practical_training_logs', {
        trainee_user_id: `eq.${detail.plan.user_id}`,
        order: 'activity_date.desc,created_at.desc',
        limit: '50',
      }), [], degradedLabels),
    softLoadValue(context, 'staff_training_records', () => client
      .select('staff_training_records', {
        user_id: `eq.${detail.plan.user_id}`,
        order: 'completed_on.desc,created_at.desc',
        limit: '200',
      }), [], degradedLabels),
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
