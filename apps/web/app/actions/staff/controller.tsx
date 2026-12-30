import { createController } from 'remix/router'
import { routes } from '../../routes.ts'
import { getPgrst, requireRole } from '../context.ts'
import { parseUuidOrNull } from '../utils.ts'
import type { StaffPickerOption, StaffPickerUnitOption } from '../public/staff-picker.tsx'
import { orgChartNodeToPickerOption } from './lookup.ts'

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

const ORG_CHART_PICKER_SELECT =
  'user_id,display_name,email,status,job_title_code,job_title,unit_id,unit_code,unit_name'

/**
 * Escapes characters that have syntactic meaning inside PostgREST `or=(...)` filter lists.
 */
function sanitizeSearchTerm(raw: string): string {
  return raw
    .trim()
    .slice(0, 100)
    .replace(/[,()*\\]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
}

function clampLimit(raw: string | null): number {
  let n = Number(raw)
  if (!Number.isFinite(n) || n < 1) return 20
  return Math.min(50, Math.floor(n))
}

export default createController(routes.staff, {
  actions: {
    async search(context) {
      let auth = requireRole(context, INTERNAL_STAFF_ROLES)
      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)

      let q = sanitizeSearchTerm(url.searchParams.get('q') ?? '')
      let unitId = parseUuidOrNull(url.searchParams.get('unit_id'))
      let excludeId = parseUuidOrNull(url.searchParams.get('exclude'))
      let limit = clampLimit(url.searchParams.get('limit'))
      let includeUnits = url.searchParams.get('include_units') === '1'
      let wantsInactive =
        url.searchParams.get('include_inactive') === '1' &&
        (auth.activeRole === 'int_hr' || auth.activeRole === 'int_sysadmin')

      let unitsPromise: Promise<StaffPickerUnitOption[] | undefined> = includeUnits
        ? client
            .select('org_units', {
              select: 'id,code,name,unit_type',
              active: 'eq.true',
              order: 'code.asc',
              limit: '500',
            })
            .then((rows) =>
              rows.map((u) => ({
                id: u.id,
                code: u.code,
                name: u.name,
                unitType: u.unit_type,
              })),
            )
            .catch(() => [])
        : Promise.resolve(undefined)

      let items: StaffPickerOption[] = []
      let hasMore = false

      if (wantsInactive && !unitId) {
        // HR / sysadmin forms (/admin/positions, /admin/assignments) may also target suspended/deactivated internal staff.
        let [allStaff, activeNodes] = await Promise.all([
          client.rpc('staff_directory', {}),
          client.select('org_chart_nodes', {
            select: ORG_CHART_PICKER_SELECT,
            ...(q
              ? {
                  or: `(display_name.ilike.*${q}*,email.ilike.*${q}*,unit_code.ilike.*${q}*,unit_name.ilike.*${q}*,job_title.ilike.*${q}*)`,
                }
              : {}),
            ...(excludeId ? { user_id: `neq.${excludeId}` } : {}),
            order: 'display_name.asc',
            limit: String(limit + 1),
          }),
        ])

        let nodeById = new Map(activeNodes.map((n) => [n.user_id, n]))
        let qLower = q.toLowerCase()
        let merged: StaffPickerOption[] = []

        for (let row of allStaff) {
          if (excludeId && row.id === excludeId) continue
          let node = nodeById.get(row.id)
          if (qLower) {
            let hay = [
              row.display_name,
              row.status,
              node?.email,
              node?.unit_code,
              node?.unit_name,
              node?.job_title,
              node?.job_title_code,
            ]
              .filter(Boolean)
              .join(' ')
              .toLowerCase()
            if (!hay.includes(qLower)) continue
          }
          merged.push(
            node
              ? orgChartNodeToPickerOption(node)
              : {
                  id: row.id,
                  displayName: row.display_name,
                  status: row.status,
                  badge: row.status !== 'active' ? row.status : null,
                  badgeTone: row.status === 'suspended' ? 'warn' : 'neutral',
                },
          )
          if (merged.length > limit) {
            hasMore = true
            break
          }
        }
        items = merged.slice(0, limit)
      } else {
        let queryParams: Record<string, string> = {
          select: ORG_CHART_PICKER_SELECT,
          order: 'display_name.asc',
          limit: String(limit + 1),
        }
        if (q) {
          queryParams.or = `(display_name.ilike.*${q}*,email.ilike.*${q}*,unit_code.ilike.*${q}*,unit_name.ilike.*${q}*,job_title.ilike.*${q}*)`
        }
        if (unitId) {
          queryParams.unit_id = `eq.${unitId}`
        }
        if (excludeId) {
          queryParams.user_id = `neq.${excludeId}`
        }

        let rows = await client.select('org_chart_nodes', queryParams)
        hasMore = rows.length > limit
        items = rows.slice(0, limit).map(orgChartNodeToPickerOption)
      }

      let units = await unitsPromise
      return Response.json(
        {
          items,
          hasMore,
          ...(units !== undefined ? { units } : {}),
        },
        {
          headers: {
            'Cache-Control': 'no-store',
          },
        },
      )
    },
  },
})
