import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { forbiddenResponse, getPgrst, render, requireRole } from '../../context.ts'
import { actionStatusFor, mutationProtocolResponse, safeActionError } from '../../errors.ts'
import { parseUuidOrNull } from '../../utils.ts'
import { optionalText, requireBoundedReason, requireText, requireUuid } from '../../validation.ts'
import { OrgUnitsPage } from '../pages/org-units.tsx'

const ORG_UNIT_ADMIN_ROLES = ['int_sysadmin', 'int_manager', 'int_coordinator'] as const

export default createController(routes.admin.orgUnits, {
  actions: {
    async index(context) {
      let auth = requireRole(context, ORG_UNIT_ADMIN_ROLES)
      let client = getPgrst(context)
      let units = await client.select('org_unit_hierarchy', { order: 'path.asc,code.asc' })
      return render(
        context,
        <OrgUnitsPage csrf={getCsrfToken(context)} role={auth.activeRole} units={units || []} />,
      )
    },

    async create(context) {
      let auth = requireRole(context, ORG_UNIT_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let code = requireText(form, 'code')
        let name = requireText(form, 'name')
        let unitType = requireText(form, 'unit_type')
        let parentId = parseUuidOrNull(optionalText(form, 'parent_id'))
        let regionCode = optionalText(form, 'region_code')
        let functionCode = optionalText(form, 'function_code')
        let reason = requireBoundedReason(form, 'reason')

        await client.rpc('org_unit_create', {
          p_code: code,
          p_name: name,
          p_unit_type: unitType,
          p_parent_id: parentId,
          p_region_code: regionCode,
          p_function_code: functionCode,
          p_reason: reason,
        })
        return redirect(routes.admin.orgUnits.index.href())
      } catch (error) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let units = await client.select('org_unit_hierarchy', { order: 'path.asc,code.asc' })
        return render(
          context,
          <OrgUnitsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            units={units || []}
            error={safeActionError(error, 'Could not create organization unit')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async update(context) {
      let auth = requireRole(context, ORG_UNIT_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let id = requireUuid(form, 'id')
        let name = requireText(form, 'name')
        let parentId = parseUuidOrNull(optionalText(form, 'parent_id'))
        let regionCode = optionalText(form, 'region_code')
        let functionCode = optionalText(form, 'function_code')
        let reason = requireBoundedReason(form, 'reason')

        await client.rpc('org_unit_update', {
          p_id: id,
          p_name: name,
          p_parent_id: parentId,
          p_region_code: regionCode,
          p_function_code: functionCode,
          p_reason: reason,
        })
        return redirect(routes.admin.orgUnits.index.href())
      } catch (error) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let units = await client.select('org_unit_hierarchy', { order: 'path.asc,code.asc' })
        return render(
          context,
          <OrgUnitsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            units={units || []}
            error={safeActionError(error, 'Could not update organization unit')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async close(context) {
      let auth = requireRole(context, ORG_UNIT_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let id = requireUuid(form, 'id')
        let reason = requireBoundedReason(form, 'reason')
        await client.rpc('org_unit_close', { p_id: id, p_reason: reason })
        return redirect(routes.admin.orgUnits.index.href())
      } catch (error) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let units = await client.select('org_unit_hierarchy', { order: 'path.asc,code.asc' })
        return render(
          context,
          <OrgUnitsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            units={units || []}
            error={safeActionError(error, 'Could not close organization unit')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async coverageSet(context) {
      let auth = requireRole(context, ['int_sysadmin'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let unitId = requireUuid(form, 'unit_id')
        let coveredUnitId = requireUuid(form, 'covered_unit_id')
        let reason = requireBoundedReason(form, 'reason')
        await client.rpc('org_coverage_set', {
          p_unit_id: unitId,
          p_covered_unit_id: coveredUnitId,
          p_reason: reason,
        })
        return redirect(routes.admin.orgUnits.index.href())
      } catch (error) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let units = await client.select('org_unit_hierarchy', { order: 'path.asc,code.asc' })
        return render(
          context,
          <OrgUnitsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            units={units || []}
            error={safeActionError(error, 'Could not set coverage')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async coverageEnd(context) {
      let auth = requireRole(context, ['int_sysadmin'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let id = requireUuid(form, 'id')
        let reason = requireBoundedReason(form, 'reason')
        await client.rpc('org_coverage_end', { p_id: id, p_reason: reason })
        return redirect(routes.admin.orgUnits.index.href())
      } catch (error) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let units = await client.select('org_unit_hierarchy', { order: 'path.asc,code.asc' })
        return render(
          context,
          <OrgUnitsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            units={units || []}
            error={safeActionError(error, 'Could not end coverage')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async routingSet(context) {
      let auth = requireRole(context, ['int_sysadmin'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let workType = requireText(form, 'work_type')
        let regionCode = optionalText(form, 'region_code')
        let handlingUnitId = requireUuid(form, 'handling_unit_id')
        let reason = requireBoundedReason(form, 'reason')
        await client.rpc('routing_rule_set', {
          p_work_type: workType,
          p_region_code: regionCode,
          p_handling_unit_id: handlingUnitId,
          p_reason: reason,
        })
        return redirect(routes.admin.orgUnits.index.href())
      } catch (error) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let units = await client.select('org_unit_hierarchy', { order: 'path.asc,code.asc' })
        return render(
          context,
          <OrgUnitsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            units={units || []}
            error={safeActionError(error, 'Could not save routing rule')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
  },
})
