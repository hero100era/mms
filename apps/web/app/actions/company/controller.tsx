import { createController } from 'remix/router'
import type { PgrstClient } from '@mms/pgrst-client'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../routes.ts'
import type { AppContext } from '../../router.ts'
import { forbiddenResponse, getPgrst, render, requireRole } from '../context.ts'
import {
  actionProblemResponse,
  actionStatusFor,
  isJsonOrProblemRequest,
  mutationProtocolResponse,
  safeActionError,
} from '../errors.ts'
import { isStepUpValid } from '../utils.ts'
import {
  requireBoundedReason,
  requireUuid,
  ValidationError,
} from '../validation.ts'
import {
  mapCompanyActionError,
  parseAddressForm,
  parseMemberInviteForm,
  parseMemberUpdateForm,
  parseOrgProfileForm,
  parseTransferAdminForm,
} from '../public/company-form-parsers.ts'
import { CompanyPortalPage } from './pages.tsx'

const NOTICE_MESSAGES: Record<string, string> = {
  profile_updated: 'Company profile updated.',
  address_saved: 'Company address saved.',
  address_removed: 'Company address removed.',
  member_invited: 'External user added and invited to the company.',
  member_updated: 'Company member details updated.',
  member_revoked: 'Company membership revoked.',
  admin_transferred: 'Company org_admin transferred.',
}

async function loadPortalData(client: PgrstClient, requestedOrgId?: string | null) {
  let [myOrganizations, flags] = await Promise.all([
    client.rpc('my_organizations', {}),
    client.select('flags', { order: 'fullname.asc' }),
  ])
  let orgs = myOrganizations ?? []
  let activeMembership =
    (requestedOrgId ? orgs.find((o) => o.org_id === requestedOrgId) : undefined) ?? orgs[0] ?? null

  if (!activeMembership) {
    return {
      myOrganizations: orgs,
      activeMembership: null,
      activeOrg: null,
      addresses: [],
      members: [],
      flags: flags ?? [],
    }
  }

  let [orgRows, addresses, members] = await Promise.all([
    client.select('organizations', { id: `eq.${activeMembership.org_id}` }),
    client.select('organization_addresses', {
      org_id: `eq.${activeMembership.org_id}`,
      is_current: 'eq.true',
      order: 'address_type.asc,is_primary.desc',
    }),
    client.rpc('org_members', { p_org_id: activeMembership.org_id }),
  ])

  return {
    myOrganizations: orgs,
    activeMembership,
    activeOrg: orgRows?.[0] ?? null,
    addresses: addresses ?? [],
    members: members ?? [],
    flags: flags ?? [],
  }
}

function portalRedirect(orgId: string, notice: string) {
  return redirect(
    `${routes.company.index.href()}?org_id=${encodeURIComponent(orgId)}&notice=${encodeURIComponent(notice)}`,
  )
}

function requireStepUpOrRedirect(context: AppContext, orgId?: string) {
  let auth = requireRole(context, ['ext_user'])
  if (isStepUpValid(auth, context)) return null
  if (isJsonOrProblemRequest(context.request)) {
    return Response.json(
      {
        type: 'https://mms.local/problems/step-up-required',
        title: 'Step-Up Authentication Required',
        status: 403,
        detail: 'Recent authentication is required to manage company users or details.',
      },
      { status: 403, headers: { 'Cache-Control': 'no-store' } },
    )
  }
  let target = orgId
    ? `${routes.company.index.href()}?org_id=${encodeURIComponent(orgId)}`
    : routes.company.index.href()
  return redirect(`${routes.mfa.stepUp.href()}?returnTo=${encodeURIComponent(target)}`)
}

async function handlePortalMutation(
  context: AppContext,
  run: (form: FormData, client: PgrstClient, orgId: string) => Promise<{
    notice: string
    jsonBody?: Record<string, unknown>
    status?: number
  }>,
) {
  let auth = requireRole(context, ['ext_user'])
  let client = getPgrst(context)
  let orgId = ''
  try {
    let form = (await context.get(FormData)) as FormData
    orgId = requireUuid(form, 'org_id')
    let stepUpRes = requireStepUpOrRedirect(context, orgId)
    if (stepUpRes) return stepUpRes

    let outcome = await run(form, client, orgId)
    if (isJsonOrProblemRequest(context.request)) {
      return Response.json(outcome.jsonBody ?? { ok: true }, {
        status: outcome.status ?? 200,
        headers: { 'Cache-Control': 'no-store' },
      })
    }
    return portalRedirect(orgId, outcome.notice)
  } catch (error) {
    let protocolResponse = mutationProtocolResponse(context, error, {
      privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
    })
    if (protocolResponse) return protocolResponse
    if (isJsonOrProblemRequest(context.request)) {
      return actionProblemResponse(context, error)
    }
    let msg =
      error instanceof ValidationError
        ? Object.values(error.fields)[0] ?? error.message
        : mapCompanyActionError(error, safeActionError(error, 'Could not complete company update'))
    let data = await loadPortalData(client, orgId || null)
    return render(
      context,
      <CompanyPortalPage
        csrf={getCsrfToken(context)}
        myOrganizations={data.myOrganizations}
        activeOrg={data.activeOrg}
        activeMembership={data.activeMembership}
        addresses={data.addresses}
        members={data.members}
        flags={data.flags}
        currentUserId={auth.userId}
        error={msg}
      />,
      { status: actionStatusFor(error) },
    )
  }
}

export default createController(routes.company, {
  actions: {
    async index(context) {
      let auth = requireRole(context, ['ext_user'])
      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)
      let requestedOrgId = url.searchParams.get('org_id')
      let notice = url.searchParams.get('notice')
      let message = notice && Object.hasOwn(NOTICE_MESSAGES, notice) ? NOTICE_MESSAGES[notice] : undefined
      let data = await loadPortalData(client, requestedOrgId)
      return render(
        context,
        <CompanyPortalPage
          csrf={getCsrfToken(context)}
          myOrganizations={data.myOrganizations}
          activeOrg={data.activeOrg}
          activeMembership={data.activeMembership}
          addresses={data.addresses}
          members={data.members}
          flags={data.flags}
          currentUserId={auth.userId}
          message={message}
        />,
      )
    },

    async update(context) {
      return handlePortalMutation(context, async (form, client, orgId) => {
        let parsed = parseOrgProfileForm(form, false)
        await client.rpc('organization_update', {
          p_org_id: orgId,
          ...parsed,
        })
        return { notice: 'profile_updated' }
      })
    },

    async addressUpsert(context) {
      return handlePortalMutation(context, async (form, client, orgId) => {
        let parsed = parseAddressForm(form)
        let id = await client.rpc('organization_address_upsert', {
          p_org_id: orgId,
          ...parsed,
        })
        return { notice: 'address_saved', jsonBody: { id }, status: 201 }
      })
    },

    async addressRemove(context) {
      return handlePortalMutation(context, async (form, client) => {
        let addressId = requireUuid(form, 'address_id')
        let reason = requireBoundedReason(form, 'reason', 3, 200)
        await client.rpc('organization_address_remove', {
          p_address_id: addressId,
          p_reason: reason,
        })
        return { notice: 'address_removed' }
      })
    },

    async memberInvite(context) {
      return handlePortalMutation(context, async (form, client, orgId) => {
        let parsed = parseMemberInviteForm(form, false)
        let membershipId = await client.rpc('org_member_invite', {
          p_org_id: orgId,
          ...parsed,
        })
        return { notice: 'member_invited', jsonBody: { id: membershipId }, status: 201 }
      })
    },

    async memberUpdate(context) {
      return handlePortalMutation(context, async (form, client) => {
        let parsed = parseMemberUpdateForm(form)
        await client.rpc('org_member_update', parsed)
        return { notice: 'member_updated' }
      })
    },

    async memberRevoke(context) {
      return handlePortalMutation(context, async (form, client) => {
        let membershipId = requireUuid(form, 'membership_id')
        let reason = requireBoundedReason(form, 'reason', 3, 200)
        await client.rpc('org_member_revoke', {
          p_membership_id: membershipId,
          p_reason: reason,
        })
        return { notice: 'member_revoked' }
      })
    },

    async transferAdmin(context) {
      return handlePortalMutation(context, async (form, client, orgId) => {
        let parsed = parseTransferAdminForm(form)
        let membershipId = await client.rpc('org_admin_transfer', {
          p_org_id: orgId,
          ...parsed,
        })
        return { notice: 'admin_transferred', jsonBody: { id: membershipId } }
      })
    },
  },
})
