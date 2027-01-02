import { createController } from 'remix/router'
import type { PgrstClient } from '@mms/pgrst-client'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { buildPaginationState, DEFAULT_PAGE_SIZE, parsePaginationParams, type PaginationParams } from '../../../lib/pagination.ts'
import type { AppContext } from '../../../router.ts'
import { forbiddenResponse, getPgrst, render, requireRole } from '../../context.ts'
import { ORG_OFFICE_ROLES } from '../../roles.ts'
import {
  actionProblemResponse,
  actionStatusFor,
  classifyActionError,
  isJsonOrProblemRequest,
  mutationProtocolResponse,
  safeActionError,
} from '../../errors.ts'
import {
  optionalText,
  optionalUuid,
  requireBoundedReason,
  requireEnum,
  requireText,
  requireUuid,
  safeFormText,
  ValidationError,
} from '../../validation.ts'
import { OrganizationsPage } from '../pages/organizations.tsx'
import { OrganizationDetailPage } from '../pages/organization-detail.tsx'
import {
  OrganizationRegisterPage,
  type OrganizationRegisterValues,
} from '../pages/organization-register.tsx'
import {
  mapCompanyActionError,
  parseAddressForm,
  parseMemberInviteForm,
  parseMemberUpdateForm,
  parseOrgProfileForm,
  parseTransferAdminForm,
} from '../../public/company-form-parsers.ts'

const ORG_MEMBER_ADMIN_ROLES = ['int_coordinator', 'int_sysadmin'] as const

const ORG_TYPES = ['company', 'other'] as const

const ORG_NOTICE_MESSAGES: Record<string, string> = {
  company_registered: 'Company registered in party directory.',
  responsible_office_updated: 'Company responsible office updated.',
  profile_updated: 'Company profile and contact details updated.',
  address_saved: 'Company address saved.',
  address_removed: 'Company address removed.',
  member_invited: 'External user added and invited to the company.',
  member_updated: 'Company member details updated.',
  member_revoked: 'Company membership revoked.',
  admin_transferred: 'Company org_admin updated.',
}

async function loadOfficeUnits(client: PgrstClient) {
  let officeUnits = await client.select('org_units', {
    unit_type: 'in.(station,regional_office)',
    active: 'eq.true',
    order: 'unit_type.asc,name.asc',
  })
  return officeUnits ?? []
}

async function loadOrganizationsData(
  client: PgrstClient,
  paging: PaginationParams = { page: 1, pageSize: DEFAULT_PAGE_SIZE, limit: DEFAULT_PAGE_SIZE, offset: 0 },
) {
  let [orgsResult, officeUnits] = await Promise.all([
    client.selectWithCount('organizations', {
      status: 'eq.active',
      order: 'name.asc,id.asc',
      limit: String(paging.limit),
      offset: String(paging.offset),
    }),
    loadOfficeUnits(client),
  ])
  return {
    organizations: orgsResult.items,
    pagination: buildPaginationState(orgsResult.total, paging.page, paging.pageSize),
    officeUnits,
  }
}

async function loadOrganizationDetailData(client: PgrstClient, orgId: string) {
  let [orgRows, officeUnits, addresses, members, flags] = await Promise.all([
    client.select('organizations', { id: `eq.${orgId}` }),
    loadOfficeUnits(client),
    client.select('organization_addresses', {
      org_id: `eq.${orgId}`,
      is_current: 'eq.true',
      order: 'address_type.asc,is_primary.desc',
    }),
    client.rpc('org_members', { p_org_id: orgId }),
    client.select('flags', { order: 'fullname.asc' }),
  ])
  return {
    organization: orgRows?.[0] ?? null,
    officeUnits,
    addresses: addresses ?? [],
    members: members ?? [],
    flags: flags ?? [],
  }
}

function detailRedirect(orgId: string, notice: string) {
  return redirect(
    `${routes.admin.organizations.detail.href({ id: orgId })}?notice=${encodeURIComponent(notice)}`,
  )
}

async function handleDetailMutation(
  context: AppContext,
  allowedRoles: readonly string[],
  run: (form: FormData, client: PgrstClient, orgId: string) => Promise<{
    notice: string
    jsonBody?: Record<string, unknown>
    status?: number
  }>,
) {
  let auth = requireRole(context, [...allowedRoles])
  let orgId = context.params?.id ?? ''
  let client = getPgrst(context)
  try {
    let form = (await context.get(FormData)) as FormData
    let targetOrgId = orgId || requireUuid(form, 'org_id')
    let outcome = await run(form, client, targetOrgId)
    if (isJsonOrProblemRequest(context.request)) {
      return Response.json(outcome.jsonBody ?? { ok: true }, {
        status: outcome.status ?? 200,
        headers: { 'Cache-Control': 'no-store' },
      })
    }
    return detailRedirect(targetOrgId, outcome.notice)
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
        : mapCompanyActionError(error, safeActionError(error, 'Could not update company'))
    let detail = orgId ? await loadOrganizationDetailData(client, orgId) : null
    if (!detail?.organization) {
      let { organizations, officeUnits } = await loadOrganizationsData(client)
      return render(
        context,
        <OrganizationsPage
          role={auth.activeRole}
          csrf={getCsrfToken(context)}
          organizations={organizations}
          officeUnits={officeUnits}
          error={msg}
        />,
        { status: actionStatusFor(error) },
      )
    }
    let canManageMembers = (ORG_MEMBER_ADMIN_ROLES as readonly string[]).includes(auth.activeRole)
    return render(
      context,
      <OrganizationDetailPage
        role={auth.activeRole}
        csrf={getCsrfToken(context)}
        organization={detail.organization}
        officeUnits={detail.officeUnits}
        addresses={detail.addresses}
        members={detail.members}
        flags={detail.flags}
        canManageMembers={canManageMembers}
        canEditCompany={true}
        error={msg}
      />,
      { status: actionStatusFor(error) },
    )
  }
}

export default createController(routes.admin.organizations, {
  actions: {
    async index(context) {
      let auth = requireRole(context, [...ORG_OFFICE_ROLES])
      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)
      let paging = parsePaginationParams(url.searchParams)
      let { organizations, pagination, officeUnits } = await loadOrganizationsData(client, paging)
      let notice = url.searchParams.get('notice')
      let message =
        notice && Object.hasOwn(ORG_NOTICE_MESSAGES, notice) ? ORG_NOTICE_MESSAGES[notice] : undefined
      return render(
        context,
        <OrganizationsPage
          role={auth.activeRole}
          csrf={getCsrfToken(context)}
          organizations={organizations}
          pagination={pagination}
          officeUnits={officeUnits}
          message={message}
        />,
      )
    },

    async new(context) {
      let auth = requireRole(context, [...ORG_OFFICE_ROLES])
      let client = getPgrst(context)
      let officeUnits = await loadOfficeUnits(client)
      return render(
        context,
        <OrganizationRegisterPage
          role={auth.activeRole}
          csrf={getCsrfToken(context)}
          officeUnits={officeUnits}
        />,
      )
    },

    async create(context) {
      let auth = requireRole(context, [...ORG_OFFICE_ROLES])
      let client = getPgrst(context)
      let values: OrganizationRegisterValues = {}
      try {
        let form = (await context.get(FormData)) as FormData
        values = {
          name: safeFormText(form, 'name'),
          org_type: safeFormText(form, 'org_type') || 'company',
          responsible_office_unit_id: safeFormText(form, 'responsible_office_unit_id'),
          reason: safeFormText(form, 'reason'),
        }

        let name = requireText(form, 'name', { minLength: 1, maxLength: 200 })
        let orgType = requireEnum(form, 'org_type', ORG_TYPES)
        let responsibleOfficeUnitId = optionalUuid(form, 'responsible_office_unit_id')
        let reason = optionalText(form, 'reason', 200) ?? 'Registered company'

        let orgId = await client.rpc('organization_create', {
          p_name: name,
          p_org_type: orgType,
          p_responsible_office_unit_id: responsibleOfficeUnitId,
          p_reason: reason,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: orgId }, { status: 201, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.admin.organizations.index.href()}?notice=company_registered`)
      } catch (error) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let kind = classifyActionError(error)
        let status = actionStatusFor(error)
        let rawMsg = typeof (error as { message?: unknown })?.message === 'string'
          ? (error as { message: string }).message
          : ''
        let errMsg =
          error instanceof ValidationError
            ? Object.values(error.fields)[0] ?? error.message
            : rawMsg.includes('organization_already_exists') || kind === 'conflict'
              ? 'An active company with this name is already registered.'
              : safeActionError(error, 'Could not register company')
        let officeUnits = await loadOfficeUnits(client)
        return render(
          context,
          <OrganizationRegisterPage
            role={auth.activeRole}
            csrf={getCsrfToken(context as unknown as Parameters<typeof getCsrfToken>[0])}
            officeUnits={officeUnits}
            values={values}
            error={errMsg}
          />,
          { status },
        )
      }
    },

    async setResponsibleOffice(context) {
      let auth = requireRole(context, [...ORG_OFFICE_ROLES])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let orgId = requireUuid(form, 'org_id')
        let officeUnitId = optionalUuid(form, 'responsible_office_unit_id')
        let reason = requireBoundedReason(form, 'reason', 5, 200)

        await client.rpc('organization_set_responsible_office', {
          p_org_id: orgId,
          p_responsible_office_unit_id: officeUnitId,
          p_reason: reason,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.admin.organizations.index.href()}?notice=responsible_office_updated`)
      } catch (error) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, error)
        }
        let { organizations, officeUnits } = await loadOrganizationsData(client)
        return render(
          context,
          <OrganizationsPage
            role={auth.activeRole}
            csrf={getCsrfToken(context)}
            organizations={organizations}
            officeUnits={officeUnits}
            error={safeActionError(
              error,
              mapCompanyActionError(error, 'Could not update company responsible office'),
            )}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async detail(context) {
      let auth = requireRole(context, [...ORG_OFFICE_ROLES])
      let orgId = context.params?.id ?? ''
      let client = getPgrst(context)
      try {
        let data = await loadOrganizationDetailData(client, orgId)
        if (!data.organization) {
          return new Response('Company not found', { status: 404, headers: { 'Cache-Control': 'no-store' } })
        }
        let url = context.url ?? new URL(context.request.url)
        let notice = url.searchParams.get('notice')
        let message =
          notice && Object.hasOwn(ORG_NOTICE_MESSAGES, notice) ? ORG_NOTICE_MESSAGES[notice] : undefined
        let canManageMembers = (ORG_MEMBER_ADMIN_ROLES as readonly string[]).includes(auth.activeRole)
        return render(
          context,
          <OrganizationDetailPage
            csrf={getCsrfToken(context)}
            organization={data.organization}
            officeUnits={data.officeUnits}
            addresses={data.addresses}
            members={data.members}
            flags={data.flags}
            canManageMembers={canManageMembers}
            canEditCompany={true}
            message={message}
          />,
        )
      } catch (error) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        throw error
      }
    },

    async update(context) {
      return handleDetailMutation(context, ORG_OFFICE_ROLES, async (form, client, orgId) => {
        let parsed = parseOrgProfileForm(form, true)
        await client.rpc('organization_update', {
          p_org_id: orgId,
          ...parsed,
        })
        return { notice: 'profile_updated' }
      })
    },

    async addressUpsert(context) {
      return handleDetailMutation(context, ORG_OFFICE_ROLES, async (form, client, orgId) => {
        let parsed = parseAddressForm(form)
        let id = await client.rpc('organization_address_upsert', {
          p_org_id: orgId,
          ...parsed,
        })
        return { notice: 'address_saved', jsonBody: { id }, status: 201 }
      })
    },

    async addressRemove(context) {
      return handleDetailMutation(context, ORG_OFFICE_ROLES, async (form, client) => {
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
      return handleDetailMutation(context, ORG_MEMBER_ADMIN_ROLES, async (form, client, orgId) => {
        let parsed = parseMemberInviteForm(form, true)
        let membershipId = await client.rpc('org_member_invite', {
          p_org_id: orgId,
          ...parsed,
        })
        return { notice: 'member_invited', jsonBody: { id: membershipId }, status: 201 }
      })
    },

    async memberUpdate(context) {
      return handleDetailMutation(context, ORG_MEMBER_ADMIN_ROLES, async (form, client) => {
        let parsed = parseMemberUpdateForm(form)
        await client.rpc('org_member_update', parsed)
        return { notice: 'member_updated' }
      })
    },

    async memberRevoke(context) {
      return handleDetailMutation(context, ORG_MEMBER_ADMIN_ROLES, async (form, client) => {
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
      return handleDetailMutation(context, ORG_MEMBER_ADMIN_ROLES, async (form, client, orgId) => {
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
