import { softLoadValue, formatDegradedLabels } from '../../../lib/load.ts'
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

async function loadOrgUnitAdminData(context: Parameters<typeof getPgrst>[0], client: ReturnType<typeof getPgrst>) {
  let degradedLabels: string[] = []
  let [units, aliases] = await Promise.all([
    client.select('org_unit_hierarchy', { order: 'path.asc,code.asc' }),
    softLoadValue(context, 'org_unit_aliases', () => client.select('org_unit_aliases', { order: 'unit_code.asc,source.asc,external_key.asc' }), [], degradedLabels),
  ])
  return { units: units || [], aliases: aliases || [] }
}

function parseBulkUnitsPayload(raw: string): Array<{
  code: string
  name: string
  unit_type: string
  parent_code?: string | null
  region_code?: string | null
  function_code?: string | null
  hris_code?: string | null
}> {
  let trimmed = raw.trim()
  if (!trimmed) return []
  if (trimmed.startsWith('[')) {
    let parsed = JSON.parse(trimmed)
    if (!Array.isArray(parsed)) throw new Error('JSON payload must be an array of org units')
    return parsed
  }
  // CSV format: code,name,unit_type,parent_code,region_code,function_code,hris_code
  let lines = trimmed
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter((l) => l.length > 0 && !l.startsWith('#'))
  let rows = []
  for (let i = 0; i < lines.length; i++) {
    let cols = lines[i]!.split(',').map((c) => c.trim())
    if (i === 0 && cols[0]?.toLowerCase() === 'code' && cols[1]?.toLowerCase() === 'name') {
      continue
    }
    rows.push({
      code: cols[0] ?? '',
      name: cols[1] ?? '',
      unit_type: cols[2] ?? '',
      parent_code: cols[3] || null,
      region_code: cols[4] || null,
      function_code: cols[5] || null,
      hris_code: cols[6] || null,
    })
  }
  return rows
}

export default createController(routes.admin.orgUnits, {
  actions: {
    async index(context) {
      let auth = requireRole(context, ORG_UNIT_ADMIN_ROLES)
      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)
      let notice = url.searchParams.get('notice') ?? undefined
      let { units, aliases } = await loadOrgUnitAdminData(context, client)
      return render(
        context,
        <OrgUnitsPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          units={units}
          aliases={aliases}
          message={notice}
        />,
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

    async aliasUpsert(context) {
      let auth = requireRole(context, ORG_UNIT_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let unitId = requireUuid(form, 'unit_id')
        let source = requireText(form, 'source')
        let externalKey = requireText(form, 'external_key')
        let reason = requireBoundedReason(form, 'reason')
        await client.rpc('org_unit_alias_upsert', {
          p_unit_id: unitId,
          p_source: source,
          p_external_key: externalKey,
          p_reason: reason,
        })
        return redirect(`${routes.admin.orgUnits.index.href()}?notice=${encodeURIComponent('External alias saved.')}`)
      } catch (error) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let { units, aliases } = await loadOrgUnitAdminData(context, client)
        return render(
          context,
          <OrgUnitsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            units={units}
            aliases={aliases}
            error={safeActionError(error, 'Could not save external alias')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async aliasDelete(context) {
      let auth = requireRole(context, ORG_UNIT_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let id = requireUuid(form, 'id')
        let reason = requireBoundedReason(form, 'reason')
        await client.rpc('org_unit_alias_delete', {
          p_id: id,
          p_reason: reason,
        })
        return redirect(`${routes.admin.orgUnits.index.href()}?notice=${encodeURIComponent('External alias removed.')}`)
      } catch (error) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let { units, aliases } = await loadOrgUnitAdminData(context, client)
        return render(
          context,
          <OrgUnitsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            units={units}
            aliases={aliases}
            error={safeActionError(error, 'Could not remove external alias')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async bulkSync(context) {
      let auth = requireRole(context, ['int_sysadmin'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let payloadRaw = requireText(form, 'units_payload')
        let reason = requireBoundedReason(form, 'reason')
        let parsedUnits = parseBulkUnitsPayload(payloadRaw)
        if (parsedUnits.length === 0) {
          throw new Error('Provide at least one org unit row in CSV or JSON format')
        }
        let result = await client.rpc('org_unit_bulk_sync', {
          p_units: parsedUnits,
          p_reason: reason,
        })
        let msg = `HRIS bulk sync complete: ${result.created} created, ${result.updated} updated.`
        return redirect(`${routes.admin.orgUnits.index.href()}?notice=${encodeURIComponent(msg)}`)
      } catch (error) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let { units, aliases } = await loadOrgUnitAdminData(context, client)
        return render(
          context,
          <OrgUnitsPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            units={units}
            aliases={aliases}
            error={safeActionError(error, 'Could not run HRIS bulk org-unit sync')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
  },
})
