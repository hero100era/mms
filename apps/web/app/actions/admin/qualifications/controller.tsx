import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { forbiddenResponse, getPgrst, render, requireRole } from '../../context.ts'
import { actionStatusFor, mutationProtocolResponse, safeActionError } from '../../errors.ts'
import { parseUuidOrNull } from '../../utils.ts'
import { ensureText, optionalText, validateReason, validateUuid, ValidationError } from '../../validation.ts'
import { AdminQualificationsPage } from './pages/index.tsx'

const QUAL_ADMIN_ROLES = ['int_hr', 'int_compliance'] as const

function parseCodeList(raw: string | null): string[] {
  if (!raw) return []
  return raw
    .split(/[,;\n]+/)
    .map((s) => s.trim().toUpperCase())
    .filter((s) => s.length > 0)
}

function parseOptionalIsoDate(raw: string | null, field: string): string | null {
  if (!raw) return null
  let d = new Date(raw)
  if (Number.isNaN(d.getTime())) {
    throw new ValidationError({ [field]: `Invalid date for ${field}` })
  }
  return d.toISOString()
}

async function loadQualificationsData(context: Parameters<typeof getPgrst>[0]) {
  let client = getPgrst(context)
  let [staffQualifications, flagAuthorizations, catalog, staffDirectory] = await Promise.all([
    client.select('staff_qualifications', { order: 'created_at.desc', limit: '200' }),
    client.select('flag_authorizations', { order: 'flag_code.asc,created_at.desc', limit: '200' }).catch(() => []),
    client.select('qualifications', { active: 'eq.true', order: 'category.asc,code.asc' }),
    client.select('user_directory', { order: 'display_name.asc' }),
  ])
  return {
    staffQualifications: staffQualifications || [],
    flagAuthorizations: flagAuthorizations || [],
    catalog: catalog || [],
    staffDirectory: staffDirectory || [],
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
      let client = getPgrst(context)
      let [data, readiness] = await Promise.all([
        loadQualificationsData(context),
        checkUserId && checkQual
          ? client.rpc('staff_qualification_readiness', {
              p_user_id: checkUserId,
              p_qualification_code: checkQual,
            }).catch(() => null)
          : Promise.resolve(null),
      ])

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
          message={message}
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
  },
})
