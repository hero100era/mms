import { createController } from 'remix/router'
import type { OrgChartNodeRow } from '@mms/pgrst-client'

import { routes } from '../../routes.ts'
import { forbiddenResponse, getPgrst, render, requireAuth } from '../context.ts'
import { parseUuidOrNull } from '../utils.ts'
import { OrgChartPage } from './pages/index.tsx'

export default createController(routes.orgChart, {
  actions: {
    async index(context) {
      let auth = requireAuth(context)
      if (auth.kind === 'external' || auth.activeRole === 'ext_user') {
        return forbiddenResponse(context, 'Organization chart is restricted to internal staff')
      }

      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)
      let selectedUnitId = parseUuidOrNull(url.searchParams.get('unit_id'))
      let selectedUserId = parseUuidOrNull(url.searchParams.get('user_id'))
      let query = (url.searchParams.get('q') ?? '').trim()

      let [units, allNodes] = await Promise.all([
        client.select('org_unit_hierarchy', { active: 'eq.true', order: 'path.asc,code.asc' }),
        client.select('org_chart_nodes', { order: 'display_name.asc', limit: '500' }),
      ])

      let nodeById = new Map<string, OrgChartNodeRow>()
      for (let n of allNodes || []) {
        nodeById.set(n.user_id, n)
      }

      let selectedUser = selectedUserId ? nodeById.get(selectedUserId) ?? null : null
      let managementChain: OrgChartNodeRow[] = []
      if (selectedUser) {
        let visited = new Set<string>([selectedUser.user_id])
        let curMgrId = selectedUser.line_manager_id
        while (curMgrId && !visited.has(curMgrId) && managementChain.length < 15) {
          visited.add(curMgrId)
          let mgr = nodeById.get(curMgrId)
          if (!mgr) break
          managementChain.unshift(mgr)
          curMgrId = mgr.line_manager_id
        }
      }

      let directReports = selectedUser
        ? (allNodes || []).filter((n) => n.line_manager_id === selectedUser!.user_id)
        : []
      let peers =
        selectedUser && selectedUser.line_manager_id
          ? (allNodes || []).filter(
              (n) =>
                n.line_manager_id === selectedUser!.line_manager_id &&
                n.user_id !== selectedUser!.user_id,
            )
          : []

      let qLower = query.toLowerCase()
      let filteredNodes = (allNodes || []).filter((n) => {
        if (selectedUnitId && n.unit_id !== selectedUnitId) return false
        if (qLower) {
          let haystack = [n.display_name, n.email, n.job_title, n.unit_name, n.unit_code]
            .filter(Boolean)
            .join(' ')
            .toLowerCase()
          if (!haystack.includes(qLower)) return false
        }
        return true
      })

      return render(
        context,
        <OrgChartPage
          role={auth.activeRole}
          units={units || []}
          nodes={filteredNodes}
          selectedUnitId={selectedUnitId}
          selectedUser={selectedUser}
          managementChain={managementChain}
          peers={peers}
          directReports={directReports}
          query={query}
        />,
      )
    },
  },
})
