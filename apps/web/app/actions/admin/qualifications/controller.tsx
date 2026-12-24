import { parseCodeList } from '../../training/shared.ts'
import { softLoadValue, formatDegradedLabels } from '../../../lib/load.ts'
import type { QualComplianceSweepResult, RemedialCaseOpenResult, StaffMatrixSaveResult } from '@mms/pgrst-client'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { forbiddenResponse, getPgrst, render, requireRole } from '../../context.ts'
import { actionStatusFor, mutationProtocolResponse, safeActionError } from '../../errors.ts'
import { parseUuidOrNull } from '../../utils.ts'
import { ensureText, optionalText, validateReason, validateUuid, ValidationError } from '../../validation.ts'
import { AdminQualificationsPage } from './pages/index.tsx'

const QUAL_ADMIN_ROLES = ['int_hr', 'int_training', 'int_compliance'] as const
const REMEDIAL_ROLES = ['int_training', 'int_compliance'] as const

function parseOptionalIsoDate(raw: string | null, field: string): string | null {
  if (!raw) return null
  let d = new Date(raw)
  if (Number.isNaN(d.getTime())) {
    throw new ValidationError({ [field]: `Invalid date for ${field}` })
  }
  return d.toISOString()
}

async function loadQualificationsData(context: Parameters<typeof getPgrst>[0], degradedLabels: string[] = []) {
  let client = getPgrst(context)
  let [
    staffQualifications,
    flagAuthorizations,
    catalog,
    staffDirectory,
    remedialCases,
    courseEnrollments,
    trainingCourses,
  ] = await Promise.all([
    client.select('staff_qualifications', { order: 'created_at.desc', limit: '200' }),
    softLoadValue(context, 'flag_authorizations', () => client.select('flag_authorizations', { order: 'flag_code.asc,created_at.desc', limit: '200' }), [], degradedLabels),
    client.select('qualifications', { active: 'eq.true', order: 'category.asc,code.asc' }),
    client.select('user_directory', { order: 'display_name.asc' }),
    softLoadValue(context, 'qual_remedial_cases', () => client.select('qual_remedial_cases', { order: 'created_at.desc', limit: '100' }), [], degradedLabels),
    softLoadValue(context, 'qual_course_enrollments', () => client.select('qual_course_enrollments', { order: 'created_at.desc', limit: '100' }), [], degradedLabels),
    softLoadValue(context, 'training_courses', () => client.select('training_courses', { active: 'eq.true', order: 'training_kind.asc,code.asc' }), [], degradedLabels),
  ])
  return {
    staffQualifications: staffQualifications || [],
    flagAuthorizations: flagAuthorizations || [],
    catalog: catalog || [],
    staffDirectory: staffDirectory || [],
    remedialCases: remedialCases || [],
    courseEnrollments: courseEnrollments || [],
    trainingCourses: trainingCourses || [],
  }
}

export default createController(routes.admin.qualifications, {
  actions: {
    async index(context) {
      let auth = requireRole(context, QUAL_ADMIN_ROLES)
      let url = context.url ?? new URL(context.request.url)
      let message = url.searchParams.get('message') ?? undefined
      let checkUserId = parseUuidOrNull(url.searchParams.get('check_user_id'))
      let checkQual = url.searchParams.get('check_qual')?.trim() || null
      let requestedMatrixUserId = parseUuidOrNull(url.searchParams.get('matrix_user_id'))
      let client = getPgrst(context)
      let degradedLabels: string[] = []
      let [data, readiness] = await Promise.all([
        loadQualificationsData(context, degradedLabels),
        checkUserId && checkQual
          ? softLoadValue(context, 'staff_qualification_readiness', () => client.rpc('staff_qualification_readiness', {
              p_user_id: checkUserId,
              p_qualification_code: checkQual,
            }), null, degradedLabels)
          : Promise.resolve(null),
      ])

      let defaultMatrixUser =
        data.staffDirectory.find((u) => u.id === requestedMatrixUserId) ??
        data.staffDirectory.find((u) => u.id !== auth.userId) ??
        data.staffDirectory[0] ??
        null
      let staffMatrix = defaultMatrixUser
        ? await client.rpc('staff_matrix_get', { p_user_id: defaultMatrixUser.id })
        : null

      return render(
        context,
        <AdminQualificationsPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          userId={auth.userId}
          staffQualifications={data.staffQualifications}
          flagAuthorizations={data.flagAuthorizations}
          catalog={data.catalog}
          staffDirectory={data.staffDirectory}
          readiness={readiness ?? undefined}
          staffMatrix={staffMatrix ?? undefined}
          remedialCases={data.remedialCases}
          courseEnrollments={data.courseEnrollments}
          trainingCourses={data.trainingCourses}
          message={message}
          error={formatDegradedLabels(degradedLabels)}
        />,
      )
    },

    async grant(context) {
      let auth = requireRole(context, QUAL_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let targetUserId = validateUuid(optionalText(form, 'user_id') ?? '', 'user_id')
        let qualCode = ensureText(form.get('qualification_code'), 'qualification_code')
        let validFrom = parseOptionalIsoDate(optionalText(form, 'valid_from'), 'valid_from')
        let validUntil = parseOptionalIsoDate(optionalText(form, 'valid_until'), 'valid_until')
        let vesselTypes = parseCodeList(optionalText(form, 'vessel_type_codes'))
        let flagCodes = parseCodeList(optionalText(form, 'flag_codes'))
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        let enforcePrerequisites = optionalText(form, 'enforce_prerequisites') === 'true'
        let overrideReason = optionalText(form, 'override_reason')

        await client.rpc('staff_qualification_grant', {
          p_user_id: targetUserId,
          p_qualification_code: qualCode,
          p_valid_from: validFrom ?? new Date().toISOString(),
          p_valid_until: validUntil,
          p_reason: reason,
          p_vessel_type_codes: vesselTypes,
          p_flag_codes: flagCodes,
          p_enforce_prerequisites: enforcePrerequisites,
          p_override_reason: overrideReason,
        })

        return redirect(`${routes.admin.qualifications.index.href()}?message=${encodeURIComponent('Qualification granted.')}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadQualificationsData(context)
        return render(
          context,
          <AdminQualificationsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            staffQualifications={data.staffQualifications}
            flagAuthorizations={data.flagAuthorizations}
            catalog={data.catalog}
            staffDirectory={data.staffDirectory}
            error={safeActionError(error, 'Failed to grant qualification')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async suspend(context) {
      let auth = requireRole(context, QUAL_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let id = validateUuid(optionalText(form, 'id') ?? '', 'id')
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('staff_qualification_suspend', { p_id: id, p_reason: reason })
        return redirect(`${routes.admin.qualifications.index.href()}?message=${encodeURIComponent('Qualification suspended.')}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadQualificationsData(context)
        return render(
          context,
          <AdminQualificationsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            staffQualifications={data.staffQualifications}
            flagAuthorizations={data.flagAuthorizations}
            catalog={data.catalog}
            staffDirectory={data.staffDirectory}
            error={safeActionError(error, 'Failed to suspend qualification')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async reinstate(context) {
      let auth = requireRole(context, QUAL_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let id = validateUuid(optionalText(form, 'id') ?? '', 'id')
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('staff_qualification_reinstate', { p_id: id, p_reason: reason })
        return redirect(`${routes.admin.qualifications.index.href()}?message=${encodeURIComponent('Qualification reinstated.')}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadQualificationsData(context)
        return render(
          context,
          <AdminQualificationsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            staffQualifications={data.staffQualifications}
            flagAuthorizations={data.flagAuthorizations}
            catalog={data.catalog}
            staffDirectory={data.staffDirectory}
            error={safeActionError(error, 'Failed to reinstate qualification')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async revoke(context) {
      let auth = requireRole(context, QUAL_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let id = validateUuid(optionalText(form, 'id') ?? '', 'id')
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('staff_qualification_revoke', { p_id: id, p_reason: reason })
        return redirect(`${routes.admin.qualifications.index.href()}?message=${encodeURIComponent('Qualification revoked.')}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadQualificationsData(context)
        return render(
          context,
          <AdminQualificationsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            staffQualifications={data.staffQualifications}
            flagAuthorizations={data.flagAuthorizations}
            catalog={data.catalog}
            staffDirectory={data.staffDirectory}
            error={safeActionError(error, 'Failed to revoke qualification')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async flagGrant(context) {
      let auth = requireRole(context, QUAL_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let targetUserId = validateUuid(optionalText(form, 'user_id') ?? '', 'user_id')
        let flagCode = ensureText(form.get('flag_code'), 'flag_code').toUpperCase()
        let scopeCodes = parseCodeList(optionalText(form, 'scope_codes')).map((s) => s.toLowerCase())
        let validUntil = parseOptionalIsoDate(optionalText(form, 'valid_until'), 'valid_until')
        let reason = validateReason(optionalText(form, 'reason') ?? '')

        await client.rpc('flag_authorization_grant', {
          p_user_id: targetUserId,
          p_flag_code: flagCode,
          p_scope_codes: scopeCodes,
          p_valid_from: new Date().toISOString(),
          p_valid_until: validUntil,
          p_reason: reason,
        })
        return redirect(`${routes.admin.qualifications.index.href()}?message=${encodeURIComponent(`Flag authorization ${flagCode} granted.`)}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadQualificationsData(context)
        return render(
          context,
          <AdminQualificationsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            staffQualifications={data.staffQualifications}
            flagAuthorizations={data.flagAuthorizations}
            catalog={data.catalog}
            staffDirectory={data.staffDirectory}
            error={safeActionError(error, 'Failed to grant flag authorization')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async flagRevoke(context) {
      let auth = requireRole(context, QUAL_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let id = validateUuid(optionalText(form, 'id') ?? '', 'id')
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        await client.rpc('flag_authorization_revoke', { p_id: id, p_reason: reason })
        return redirect(`${routes.admin.qualifications.index.href()}?message=${encodeURIComponent('Flag authorization revoked.')}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadQualificationsData(context)
        return render(
          context,
          <AdminQualificationsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            staffQualifications={data.staffQualifications}
            flagAuthorizations={data.flagAuthorizations}
            catalog={data.catalog}
            staffDirectory={data.staffDirectory}
            error={safeActionError(error, 'Failed to revoke flag authorization')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async reminders(context) {
      let auth = requireRole(context, QUAL_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let daysRaw = Number(optionalText(form, 'within_days') ?? '60')
        let days = Number.isFinite(daysRaw) ? Math.max(1, Math.min(365, Math.trunc(daysRaw))) : 60
        let res = await client.rpc('qual_expiry_reminder_enqueue', { p_within_days: days })
        let msg = res.enqueued
          ? `Enqueued reminder outbox job for ${res.total_items} expiring/due item(s) within ${res.within_days} days.`
          : `No qualifications, flag delegations, or monitoring records due within ${res.within_days} days.`
        return redirect(`${routes.admin.qualifications.index.href()}?message=${encodeURIComponent(msg)}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadQualificationsData(context)
        return render(
          context,
          <AdminQualificationsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            staffQualifications={data.staffQualifications}
            flagAuthorizations={data.flagAuthorizations}
            catalog={data.catalog}
            staffDirectory={data.staffDirectory}
            error={safeActionError(error, 'Failed to enqueue expiry reminders')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
    async saveMatrix(context) {
      let auth = requireRole(context, QUAL_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let targetUserId = validateUuid(optionalText(form, 'user_id') ?? '', 'user_id')
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        let basisType = optionalText(form, 'basis_type') ?? 'training_and_practical'
        let evidenceNote = optionalText(form, 'evidence_note')

        let current = await client.rpc('staff_matrix_get', { p_user_id: targetUserId })
        let currentMap = new Map<string, string>()
        for (let entry of current.entries) {
          currentMap.set(`${entry.row_code}:${entry.col_code}`, entry.level)
        }

        let changes: Array<{ row_code: string; col_code: string; level: 'T' | 'Q' | 'L' | null }> = []
        for (let [key, value] of form.entries()) {
          if (!key.startsWith('cell__') || typeof value !== 'string') continue
          let rest = key.slice('cell__'.length)
          let sep = rest.indexOf('__')
          if (sep <= 0) continue
          let rowCode = rest.slice(0, sep)
          let colCode = rest.slice(sep + 2)
          let nextLevel = value.trim() === '' ? null : (value.trim() as 'T' | 'Q' | 'L')
          let prevLevel = currentMap.get(`${rowCode}:${colCode}`) ?? null
          if (nextLevel !== prevLevel) {
            changes.push({ row_code: rowCode, col_code: colCode, level: nextLevel })
          }
        }

        if (changes.length === 0) {
          return redirect(
            `${routes.admin.qualifications.index.href()}?matrix_user_id=${encodeURIComponent(targetUserId)}&message=${encodeURIComponent('No qualification matrix changes to save.')}`,
          )
        }

        let res = await client.rpc<StaffMatrixSaveResult>('staff_matrix_save', {
          p_user_id: targetUserId,
          p_changes: changes,
          p_reason: reason,
          p_basis_type: basisType,
          p_evidence_note: evidenceNote,
        })

        let msg = `Qualification matrix saved (${res.updated_count} updated, ${res.revoked_count} cleared).`
        return redirect(
          `${routes.admin.qualifications.index.href()}?matrix_user_id=${encodeURIComponent(targetUserId)}&message=${encodeURIComponent(msg)}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadQualificationsData(context)
        let targetUserId = parseUuidOrNull(optionalText(form, 'user_id'))
        let staffMatrix = targetUserId
          ? await client.rpc('staff_matrix_get', { p_user_id: targetUserId })
          : null
        return render(
          context,
          <AdminQualificationsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            staffQualifications={data.staffQualifications}
            flagAuthorizations={data.flagAuthorizations}
            catalog={data.catalog}
            staffDirectory={data.staffDirectory}
            staffMatrix={staffMatrix ?? undefined}
            error={safeActionError(error, 'Failed to save qualification matrix')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async upsertMatrixRow(context) {
      let auth = requireRole(context, ['int_compliance'] as const)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let code = ensureText(form.get('code'), 'code').toUpperCase()
        let section = ensureText(form.get('section'), 'section') as 'class' | 'class_module' | 'statutory'
        let label = ensureText(form.get('label'), 'label')
        let description = optionalText(form, 'description')
        let certCode = optionalText(form, 'certificate_type_code')?.toUpperCase() || null
        let reason = validateReason(optionalText(form, 'reason') ?? '')

        await client.rpc('qual_matrix_row_upsert', {
          p_code: code,
          p_section: section,
          p_label: label,
          p_description: description,
          p_certificate_type_code: certCode,
          p_reason: reason,
        })

        return redirect(
          `${routes.admin.qualifications.index.href()}?message=${encodeURIComponent(`Matrix row ${code} saved.`)}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadQualificationsData(context)
        return render(
          context,
          <AdminQualificationsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            staffQualifications={data.staffQualifications}
            flagAuthorizations={data.flagAuthorizations}
            catalog={data.catalog}
            staffDirectory={data.staffDirectory}
            remedialCases={data.remedialCases}
            courseEnrollments={data.courseEnrollments}
            trainingCourses={data.trainingCourses}
            error={safeActionError(error, 'Failed to save matrix row')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async profileSave(context) {
      let auth = requireRole(context, QUAL_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let targetUserId = validateUuid(optionalText(form, 'user_id') ?? '', 'user_id')
        let isExclusive = optionalText(form, 'is_exclusive') !== 'false'
        let academic = optionalText(form, 'academic_qualification')
        let priorYearsRaw = optionalText(form, 'prior_maritime_years')
        let priorYears = priorYearsRaw ? Number(priorYearsRaw) : null
        let priorRo = optionalText(form, 'prior_ro_name')
        let verifyEntry = optionalText(form, 'verify_entry') === 'true'
        let isTrainer = optionalText(form, 'is_authorized_trainer') === 'true'
        let isTutor = optionalText(form, 'is_authorized_tutor') === 'true'
        let isMonitor = optionalText(form, 'is_authorized_monitor') === 'true'
        let intervalMonths = Number(optionalText(form, 'monitoring_interval_months') ?? '24') || 24
        let graceMonths = Number(optionalText(form, 'grace_period_months') ?? '3') || 3
        let englishVerified = optionalText(form, 'english_proficiency_verified') === 'true'
        let englishNote = optionalText(form, 'english_proficiency_note')
        let reason = validateReason(optionalText(form, 'reason') ?? 'Updated surveyor RO Code profile')

        await client.rpc('staff_competency_profile_upsert', {
          p_user_id: targetUserId,
          p_is_exclusive: isExclusive,
          p_academic_qualification: academic,
          p_prior_maritime_years: Number.isFinite(priorYears) ? priorYears : null,
          p_prior_ro_name: priorRo,
          p_verify_entry: verifyEntry,
          p_is_authorized_trainer: isTrainer,
          p_is_authorized_tutor: isTutor,
          p_is_authorized_monitor: isMonitor,
          p_monitoring_interval_months: intervalMonths,
          p_grace_period_months: graceMonths,
          p_reason: reason,
          p_english_proficiency_verified: englishVerified,
          p_english_proficiency_note: englishNote,
        })

        return redirect(
          `${routes.admin.qualifications.index.href()}?matrix_user_id=${encodeURIComponent(targetUserId)}&message=${encodeURIComponent('Surveyor RO Code competency profile saved.')}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadQualificationsData(context)
        return render(
          context,
          <AdminQualificationsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            staffQualifications={data.staffQualifications}
            flagAuthorizations={data.flagAuthorizations}
            catalog={data.catalog}
            staffDirectory={data.staffDirectory}
            remedialCases={data.remedialCases}
            courseEnrollments={data.courseEnrollments}
            trainingCourses={data.trainingCourses}
            error={safeActionError(error, 'Failed to save competency profile')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async batchEnroll(context) {
      let auth = requireRole(context, QUAL_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let courseCode = ensureText(form.get('course_code'), 'course_code').toUpperCase()
        let enrollmentReason = (optionalText(form, 'enrollment_reason') ?? 'refresher') as
          | 'refresher'
          | 'regulatory_update'
          | 'remedial'
        let affectedRows = parseCodeList(optionalText(form, 'affected_row_codes'))
        let dueDate = optionalText(form, 'due_date')
        let userIdSingle = parseUuidOrNull(optionalText(form, 'user_id'))

        let count = await client.rpc('course_enrollment_batch_assign', {
          p_course_code: courseCode,
          p_enrollment_reason: enrollmentReason,
          p_affected_row_codes: affectedRows,
          p_due_date: dueDate,
          p_user_ids: userIdSingle ? [userIdSingle] : null,
        })

        return redirect(
          `${routes.admin.qualifications.index.href()}?message=${encodeURIComponent(`Enrolled ${count} surveyor(s) in mandatory ${courseCode} (3-month grace period applied).`)}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadQualificationsData(context)
        return render(
          context,
          <AdminQualificationsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            staffQualifications={data.staffQualifications}
            flagAuthorizations={data.flagAuthorizations}
            catalog={data.catalog}
            staffDirectory={data.staffDirectory}
            remedialCases={data.remedialCases}
            courseEnrollments={data.courseEnrollments}
            trainingCourses={data.trainingCourses}
            error={safeActionError(error, 'Failed to enroll mandatory refresher course')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async complianceSweep(context) {
      let auth = requireRole(context, REMEDIAL_ROLES)
      let client = getPgrst(context)

      try {
        let res = await client.rpc<QualComplianceSweepResult>('qual_compliance_sweep', {})
        let msg = `Compliance sweep complete: ${res.total_suspended_cells} cell(s) suspended (${res.monitoring_suspended_cells} monitoring overdue, ${res.refresher_suspended_cells} refresher overdue; ${res.overdue_enrollments_marked} enrollment(s) marked overdue).`
        return redirect(`${routes.admin.qualifications.index.href()}?message=${encodeURIComponent(msg)}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadQualificationsData(context)
        return render(
          context,
          <AdminQualificationsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            staffQualifications={data.staffQualifications}
            flagAuthorizations={data.flagAuthorizations}
            catalog={data.catalog}
            staffDirectory={data.staffDirectory}
            remedialCases={data.remedialCases}
            courseEnrollments={data.courseEnrollments}
            trainingCourses={data.trainingCourses}
            error={safeActionError(error, 'Failed to run compliance sweep')}
          />,
          { status: actionStatusFor(error) },
        )
      }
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
        let reqDesc = optionalText(form, 'remedial_requirement_desc') || (reqCourseCode ? `Complete mandatory remedial course ${reqCourseCode}` : null)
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
        let dest = optionalText(form, 'return_to') === 'compliance' ? routes.training.complianceIndex.href() : routes.admin.qualifications.index.href()
        return redirect(`${dest}?message=${encodeURIComponent(msg)}`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadQualificationsData(context)
        return render(
          context,
          <AdminQualificationsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            staffQualifications={data.staffQualifications}
            flagAuthorizations={data.flagAuthorizations}
            catalog={data.catalog}
            staffDirectory={data.staffDirectory}
            remedialCases={data.remedialCases}
            courseEnrollments={data.courseEnrollments}
            trainingCourses={data.trainingCourses}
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
        let dest = optionalText(form, 'return_to') === 'compliance' ? routes.training.complianceIndex.href() : routes.admin.qualifications.index.href()
        return redirect(
          `${dest}?message=${encodeURIComponent(`Remedial requirement completed (case status: ${nextStatus}).`)}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadQualificationsData(context)
        return render(
          context,
          <AdminQualificationsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            staffQualifications={data.staffQualifications}
            flagAuthorizations={data.flagAuthorizations}
            catalog={data.catalog}
            staffDirectory={data.staffDirectory}
            remedialCases={data.remedialCases}
            courseEnrollments={data.courseEnrollments}
            trainingCourses={data.trainingCourses}
            error={safeActionError(error, 'Failed to complete remedial requirement')}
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
        let dest = optionalText(form, 'return_to') === 'compliance' ? routes.training.complianceIndex.href() : routes.admin.qualifications.index.href()
        return redirect(
          `${dest}?message=${encodeURIComponent(`Remedial case closed & reinstated (${restored} matrix cell(s) restored with 6-month probation).`)}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadQualificationsData(context)
        return render(
          context,
          <AdminQualificationsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            userId={auth.userId}
            staffQualifications={data.staffQualifications}
            flagAuthorizations={data.flagAuthorizations}
            catalog={data.catalog}
            staffDirectory={data.staffDirectory}
            remedialCases={data.remedialCases}
            courseEnrollments={data.courseEnrollments}
            trainingCourses={data.trainingCourses}
            error={safeActionError(error, 'Failed to reinstate remedial case')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
  },
})
