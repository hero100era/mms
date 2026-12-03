import { createController } from 'remix/router'
import type { PgrstClient } from '@mms/pgrst-client'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { getPgrst, render, requireRole } from '../../context.ts'
import { actionProblemResponse, isJsonOrProblemRequest, safeActionError, actionStatusFor } from '../../errors.ts'
import { optionalUuid, requireBoundedReason, requireUuid } from '../../validation.ts'
import { OrganizationsPage } from '../pages/organizations.tsx'

const ORG_OFFICE_ROLES = [
  'int_surveyor',
  'int_auditor',
  'int_coordinator',
  'int_manager',
  'int_sysadmin',
] as const

const ORG_NOTICE_MESSAGES: Record<string, string> = {
  responsible_office_updated: 'Company responsible office updated.',
}

async function loadOrganizationsData(client: PgrstClient) {
  let [organizations, officeUnits] = await Promise.all([
    client.select('organizations', { status: 'eq.active', order: 'name.asc' }),
    client.select('org_units', {
      unit_type: 'in.(station,regional_office)',
      active: 'eq.true',
      order: 'unit_type.asc,name.asc',
    }),
  ])
  return {
    organizations: organizations ?? [],
    officeUnits: officeUnits ?? [],
  }
}

export default createController(routes.admin.organizations, {
  actions: {
    async index(context) {
      requireRole(context, [...ORG_OFFICE_ROLES])
      let client = getPgrst(context)
      let { organizations, officeUnits } = await loadOrganizationsData(client)
      let url = context.url ?? new URL(context.request.url)
      let notice = url.searchParams.get('notice')
      let message =
        notice && Object.hasOwn(ORG_NOTICE_MESSAGES, notice) ? ORG_NOTICE_MESSAGES[notice] : undefined
      return render(
        context,
        <OrganizationsPage
          csrf={getCsrfToken(context)}
          organizations={organizations}
          officeUnits={officeUnits}
          message={message}
        />,
      )
    },

    async setResponsibleOffice(context) {
      requireRole(context, [...ORG_OFFICE_ROLES])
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
            csrf={getCsrfToken(context)}
            organizations={organizations}
            officeUnits={officeUnits}
            error={safeActionError(error, 'Could not update company responsible office')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
  },
})
