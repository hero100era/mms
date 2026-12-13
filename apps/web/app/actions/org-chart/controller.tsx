import { createController } from 'remix/router'

import { routes } from '../../routes.ts'
import { forbiddenResponse, getPgrst, render, requireAuth } from '../context.ts'
import { parseIntOrNull, parseUuidOrNull } from '../utils.ts'
import { OrgChartPage } from './pages/index.tsx'

const DEFAULT_PAGE_SIZE = 30
const DEFAULT_REPORTS_PAGE_SIZE = 24
const DEFAULT_PEERS_PAGE_SIZE = 16

function parsePositiveInt(raw: string | null, fallback: number): number {
  let n = parseIntOrNull(raw)
  return n && n > 0 ? n : fallback
}

export default createController(routes.orgChart, {
  actions: {
    async index(context) {
      let auth = requireAuth(context)
      if (auth.kind === 'external' || auth.activeRole === 'ext_user') {
        return forbiddenResponse(context, 'Organization chart is restricted to internal staff')
      }

      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)

      let requestedUnitId = parseUuidOrNull(url.searchParams.get('unit_id'))
      let requestedUserId = parseUuidOrNull(url.searchParams.get('user_id'))
      let query = (url.searchParams.get('q') ?? '').trim()
      let unitQuery = (url.searchParams.get('unit_q') ?? '').trim()
      let jobFamily = (url.searchParams.get('job_family') ?? '').trim()
      let regionCode = (url.searchParams.get('region') ?? '').trim()
      let includeSubtree = url.searchParams.get('scope') !== 'direct'
      let explicitRoot = url.searchParams.get('root') === '1'
      let viewMode: 'directory' | 'tree' = url.searchParams.get('view') === 'tree' ? 'tree' : 'directory'
      let page = parsePositiveInt(url.searchParams.get('page'), 1)
      let reportsPage = parsePositiveInt(url.searchParams.get('reports_page'), 1)
      let peersPage = parsePositiveInt(url.searchParams.get('peers_page'), 1)

      // Determine unit query for matching units strip (either rail unit_q or global q)
      let effectiveUnitQuery = unitQuery || (query.length >= 2 ? query : '')

      // Fetch initial unit branch (also returns caller's own unit id for default landing anchor)
      let unitBranch = await client.rpc('org_chart_unit_branch', {
        p_unit_id: requestedUnitId,
        p_unit_query: effectiveUnitQuery || null,
        p_limit: 30,
      })

      // Default landing: anchor on caller's own unit when no explicit filter/root/user is requested
      let effectiveUnitId = requestedUnitId
      let anchoredOnMyUnit = false
      if (
        !requestedUnitId &&
        !requestedUserId &&
        !query &&
        !unitQuery &&
        !jobFamily &&
        !regionCode &&
        !explicitRoot &&
        viewMode === 'directory' &&
        unitBranch.my_unit_id
      ) {
        effectiveUnitId = unitBranch.my_unit_id
        anchoredOnMyUnit = true
        unitBranch = await client.rpc('org_chart_unit_branch', {
          p_unit_id: effectiveUnitId,
          p_unit_query: null,
          p_limit: 30,
        })
      }

      // In Visual Tree mode with no explicit user_id, default to centering on the signed-in user
      let effectiveUserId = requestedUserId ?? (viewMode === 'tree' ? auth.userId : null)

      let [staffSearch, personFocus] = await Promise.all([
        client.rpc('org_chart_search_staff', {
          p_unit_id: effectiveUnitId,
          p_include_subtree: includeSubtree,
          p_q: query || null,
          p_job_family: jobFamily || null,
          p_region_code: regionCode || null,
          p_page: page,
          p_page_size: DEFAULT_PAGE_SIZE,
        }),
        effectiveUserId
          ? client.rpc('org_chart_person_focus', {
              p_user_id: effectiveUserId,
              p_reports_page: reportsPage,
              p_reports_page_size: viewMode === 'tree' ? 60 : DEFAULT_REPORTS_PAGE_SIZE,
              p_peers_page: peersPage,
              p_peers_page_size: DEFAULT_PEERS_PAGE_SIZE,
            })
          : Promise.resolve(null),
      ])

      return render(
        context,
        <OrgChartPage
          role={auth.activeRole}
          currentUserId={auth.userId}
          unitBranch={unitBranch}
          staffSearch={staffSearch}
          personFocus={personFocus}
          selectedUnitId={effectiveUnitId}
          anchoredOnMyUnit={anchoredOnMyUnit}
          includeSubtree={includeSubtree}
          query={query}
          unitQuery={unitQuery}
          jobFamily={jobFamily}
          regionCode={regionCode}
          viewMode={viewMode}
        />,
      )
    },

    async node(context) {
      let auth = requireAuth(context)
      if (auth.kind === 'external' || auth.activeRole === 'ext_user') {
        return Response.json(
          { error: 'Organization chart is restricted to internal staff' },
          { status: 403, headers: { 'Cache-Control': 'no-store' } },
        )
      }

      let userId = parseUuidOrNull(context.params.userId)
      if (!userId) {
        return Response.json(
          { error: 'Invalid user id' },
          { status: 400, headers: { 'Cache-Control': 'no-store' } },
        )
      }

      let client = getPgrst(context)
      let focus = await client.rpc('org_chart_person_focus', {
        p_user_id: userId,
        p_reports_page: 1,
        p_reports_page_size: 60,
        p_peers_page: 1,
        p_peers_page_size: 16,
      })

      if (!focus) {
        return Response.json(
          { error: 'Employee not found' },
          { status: 404, headers: { 'Cache-Control': 'no-store' } },
        )
      }

      return Response.json(focus, {
        status: 200,
        headers: { 'Cache-Control': 'no-store' },
      })
    },
  },
})
