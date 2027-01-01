import { softLoadValue } from '../../lib/load.ts'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'
import type { ShipBreakdownSurveyItemRow } from '@mms/pgrst-client'

import { routes } from '../../routes.ts'
import { parseIntOrNull, parseNumberOrNull } from '../utils.ts'
import { getPgrst, render, requireAuth } from '../context.ts'
import { actionStatusFor, isJsonOrProblemRequest, safeActionError } from '../errors.ts'
import { optionalText, requireText, ValidationError } from '../validation.ts'
import { ShipBreakdownPage } from './pages/index.tsx'
import type {
  BreakdownEspAdvisory,
  BreakdownNodeDetail,
  BreakdownSearchHit,
  BreakdownTemplateDiff,
  BreakdownTreeNode,
} from './types.ts'

const INSTANTIATE_ROLES = new Set(['int_surveyor', 'int_coordinator', 'int_manager'])
const EDIT_ROLES = new Set(['int_surveyor', 'int_coordinator', 'int_manager'])
const REMOVE_ROLES = new Set(['int_manager', 'int_compliance'])
const CONDITION_ROLES = new Set(['int_surveyor', 'int_manager'])



function bdRedirect(shipId: string, params?: { node?: string | null; message?: string; error?: string }) {
  let qs = new URLSearchParams()
  if (params?.node) qs.set('node', params.node)
  if (params?.message) qs.set('message', params.message)
  if (params?.error) qs.set('error', params.error)
  let suffix = qs.toString() ? `?${qs.toString()}` : ''
  return redirect(`${routes.shipBreakdown.index.href({ id: shipId })}${suffix}`, 303)
}

export default createController(routes.shipBreakdown, {
  actions: {
    async index(context) {
      let auth = requireAuth(context)
      let client = getPgrst(context)
      let shipId = context.params.id
      let url = context.url ?? new URL(context.request.url)
      let selectedNodeId = url.searchParams.get('node')
      let searchQuery = (url.searchParams.get('q') ?? '').trim()
      let includeRemoved = url.searchParams.get('include_removed') === 'true'
      let addChildParentId = url.searchParams.get('add_child_of')
      let upgradeToRaw = url.searchParams.get('upgrade_to')
      let upgradeToId = upgradeToRaw && /^\d+$/.test(upgradeToRaw) ? Number(upgradeToRaw) : undefined
      let message = url.searchParams.get('message') ?? undefined
      let error = url.searchParams.get('error') ?? undefined

      // Wave 1: fetch ship + all shipId-scoped breakdown reads and optional search in parallel.
      let degradedLabels: string[] = []
      let [
        ships,
        breakdowns,
        allNodes,
        publishedTemplates,
        nodeKinds,
        spaceTypes,
        equipmentTypes,
        changeReasons,
        recentEvents,
        rootNodesRaw,
        dueItemsRaw,
        shipDetailRaw,
        searchResultsRaw,
      ] = await Promise.all([
        client.select('ships', { id: `eq.${shipId}`, limit: '1' }),
        softLoadValue(context, 'ship_breakdowns', () => client.select('ship_breakdowns', { ship_id: `eq.${shipId}`, limit: '1' }), [], degradedLabels),
        softLoadValue(context, 'ship_breakdown_nodes', () => client.select('ship_breakdown_nodes', { ship_id: `eq.${shipId}`, order: 'depth.asc,sort_order.asc,code.asc' }), [], degradedLabels),
        softLoadValue(context, 'breakdown_templates', () => client.select('breakdown_templates', { status: 'eq.published', is_active: 'eq.true', order: 'code.asc,version.desc' }), [], degradedLabels),
        softLoadValue(context, 'breakdown_node_kinds', () => client.select('breakdown_node_kinds', { order: 'sort_order.asc' }), [], degradedLabels),
        softLoadValue(context, 'space_types', () => client.select('space_types', { order: 'sort_order.asc' }), [], degradedLabels),
        softLoadValue(context, 'equipment_types', () => client.select('equipment_types', { order: 'sort_order.asc' }), [], degradedLabels),
        softLoadValue(context, 'breakdown_change_reasons', () => client.select('breakdown_change_reasons', { order: 'sort_order.asc' }), [], degradedLabels),
        softLoadValue(context, 'ship_breakdown_public_events', () => client.select('ship_breakdown_public_events', { ship_id: `eq.${shipId}`, order: 'recorded_at.desc', limit: '50' }), [], degradedLabels),
        softLoadValue(context, 'ship_breakdown_tree', () => client.rpc('ship_breakdown_tree', { p_ship_id: shipId, p_parent_node_id: null, p_include_removed: includeRemoved }), [], degradedLabels),
        softLoadValue(context, 'ship_breakdown_items_due', () => client.rpc('ship_breakdown_items_due', { p_ship_id: shipId, p_horizon_days: 180 }), [], degradedLabels),
        client.rpc('ship_detail', { p_ship_id: shipId }),
        searchQuery
          ? softLoadValue(context, 'ship_breakdown_search', () => client.rpc('ship_breakdown_search', { p_ship_id: shipId, p_query: searchQuery, p_include_removed: includeRemoved }), [], degradedLabels)
          : Promise.resolve(null),
      ])

      let ship = ships[0]
      if (!ship) {
        return new Response('Ship not found', { status: 404 })
      }

      // Wave 2: dependent reads (sisterShips needs ship.type_mms & !breakdown; node detail needs allNodes; upgrade diff needs breakdown).
      let breakdown = breakdowns[0] ?? null
      let targetNodeId = selectedNodeId ?? allNodes.find((n) => n.status === 'active')?.id ?? null
      let [sisterShipsRaw, selectedNodeDetailRaw, upgradeDiffRaw] = await Promise.all([
        !breakdown
          ? softLoadValue(context, 'ships', () => client.select('ships', { all_types_mms: `ov.{${(ship.all_types_mms && ship.all_types_mms.length > 0 ? ship.all_types_mms : [ship.type_mms]).join(',')}}`, id: `neq.${shipId}`, limit: '50' }), [], degradedLabels)
          : Promise.resolve([]),
        targetNodeId
          ? softLoadValue(context, 'ship_breakdown_node_detail', () => client.rpc('ship_breakdown_node_detail', { p_node_id: targetNodeId }), null, degradedLabels)
          : Promise.resolve(null),
        breakdown && upgradeToId
          ? softLoadValue(context, 'ship_breakdown_template_diff', () => client.rpc('ship_breakdown_template_diff', { p_ship_id: shipId, p_new_template_id: upgradeToId }), null, degradedLabels)
          : Promise.resolve(null),
      ])
      let sisterShips = sisterShipsRaw.filter((s) => s.breakdown_template_id != null)

      let espAdvisories =
        shipDetailRaw && typeof shipDetailRaw === 'object' && Array.isArray((shipDetailRaw as { espAdvisories?: unknown }).espAdvisories)
          ? ((shipDetailRaw as { espAdvisories: BreakdownEspAdvisory[] }).espAdvisories)
          : []

      return render(
        context,
        <ShipBreakdownPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          ship={ship}
          breakdown={breakdown}
          canInstantiate={INSTANTIATE_ROLES.has(auth.activeRole)}
          canEdit={EDIT_ROLES.has(auth.activeRole)}
          canRemove={REMOVE_ROLES.has(auth.activeRole)}
          canRecordCondition={CONDITION_ROLES.has(auth.activeRole)}
          publishedTemplates={publishedTemplates}
          sisterShips={sisterShips}
          rootNodes={(Array.isArray(rootNodesRaw) ? rootNodesRaw : []) as BreakdownTreeNode[]}
          allNodes={allNodes}
          selectedNodeDetail={(selectedNodeDetailRaw ?? null) as BreakdownNodeDetail | null}
          searchQuery={searchQuery}
          searchResults={searchResultsRaw ? (searchResultsRaw as BreakdownSearchHit[]) : null}
          includeRemoved={includeRemoved}
          addChildParentId={addChildParentId}
          dueItems={(Array.isArray(dueItemsRaw) ? dueItemsRaw : []) as ShipBreakdownSurveyItemRow[]}
          espAdvisories={espAdvisories}
          recentEvents={recentEvents}
          upgradeDiff={(upgradeDiffRaw ?? null) as BreakdownTemplateDiff | null}
          nodeKinds={nodeKinds}
          spaceTypes={spaceTypes}
          equipmentTypes={equipmentTypes}
          changeReasons={changeReasons}
          message={message}
          error={error}
        />,
      )
    },

    async tree(context) {
      let auth = requireAuth(context)
      let client = getPgrst(context)
      let shipId = context.params.id
      let url = context.url ?? new URL(context.request.url)
      let parentId = url.searchParams.get('parent') || null
      let includeRemoved = url.searchParams.get('include_removed') === 'true'

      let ships = await client.select('ships', { id: `eq.${shipId}`, limit: '1' })
      if (!ships[0]) {
        return Response.json({ error: 'Ship not found' }, { status: 404 })
      }

      let raw = await client.rpc('ship_breakdown_tree', {
        p_ship_id: shipId,
        p_parent_node_id: parentId,
        p_include_removed: includeRemoved,
      })

      let rows = (Array.isArray(raw) ? raw : []) as BreakdownTreeNode[]
      let baseHref = routes.shipBreakdown.index.href({ id: shipId })
      let canEdit = EDIT_ROLES.has(auth.activeRole)
      let items = rows.map((r) => {
        let badges: Array<{ label: string; tone: 'neutral' | 'warn' | 'danger' | 'info' | 'success'; title?: string }> = []
        if (r.status === 'removed') badges.push({ label: 'removed', tone: 'warn' })
        if (r.openFindingCount > 0) {
          badges.push({ label: `${r.openFindingCount} open`, tone: 'danger', title: 'Open findings' })
        }
        if (r.dueSurveyItemCount > 0) {
          badges.push({ label: `${r.dueSurveyItemCount} due`, tone: 'info', title: 'Due CMS/CHS items' })
        }
        if (r.childCount > 0) {
          badges.push({ label: String(r.childCount), tone: 'neutral', title: 'Child nodes' })
        }
        return {
          id: r.id,
          parentId: r.parentNodeId,
          code: r.code,
          name: r.name,
          kind: r.nodeKind,
          kindLabel: r.nodeKindLabel,
          status: r.status,
          href: `${baseHref}?node=${r.id}${includeRemoved ? '&include_removed=true' : ''}`,
          addChildHref:
            canEdit && r.status === 'active'
              ? `${baseHref}?node=${r.id}&add_child_of=${r.id}${includeRemoved ? '&include_removed=true' : ''}`
              : undefined,
          sortOrder: r.sortOrder,
          hasChildren: r.childCount > 0,
          badges,
        }
      })

      return Response.json({ items }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
    },

    async instantiate(context) {
      requireAuth(context)
      let shipId = context.params.id
      let form = (await context.get(FormData)) as FormData
      try {
        let templateId = parseIntOrNull(form.get('template_id'))
        if (!templateId) throw new ValidationError({ template_id: 'Template is required.' })
        let qtyRaw = optionalText(form, 'quantities_json')
        let quantities: Record<string, number> = {}
        if (qtyRaw) {
          let parsed = JSON.parse(qtyRaw) as Record<string, unknown>
          for (let [k, v] of Object.entries(parsed)) {
            let n = Number(v)
            if (Number.isInteger(n) && n >= 1) quantities[k] = n
          }
        }
        let id = await getPgrst(context).rpc('ship_breakdown_instantiate', {
          p_ship_id: shipId,
          p_template_id: templateId,
          p_quantities: quantities,
          p_reason: optionalText(form, 'reason'),
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id }, { status: 201 })
        }
        return bdRedirect(shipId, { message: 'Ship breakdown instantiated.' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to instantiate ship breakdown.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return bdRedirect(shipId, { error: msg })
      }
    },

    async clone(context) {
      requireAuth(context)
      let shipId = context.params.id
      let form = (await context.get(FormData)) as FormData
      try {
        let sourceShipId = requireText(form, 'source_ship_id')
        let id = await getPgrst(context).rpc('ship_breakdown_clone', {
          p_target_ship_id: shipId,
          p_source_ship_id: sourceShipId,
          p_reason: optionalText(form, 'reason'),
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id }, { status: 201 })
        }
        return bdRedirect(shipId, { message: 'Cloned breakdown from sister vessel.' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to clone sister vessel breakdown.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return bdRedirect(shipId, { error: msg })
      }
    },

    async nodeAdd(context) {
      requireAuth(context)
      let shipId = context.params.id
      let form = (await context.get(FormData)) as FormData
      try {
        let code = requireText(form, 'code')
        let name = requireText(form, 'name')
        let nodeId = await getPgrst(context).rpc('ship_breakdown_node_add', {
          p_ship_id: shipId,
          p_code: code,
          p_name: name,
          p_node_kind: optionalText(form, 'node_kind') ?? 'equipment',
          p_parent_node_id: optionalText(form, 'parent_node_id'),
          p_space_type: optionalText(form, 'space_type'),
          p_equipment_type: optionalText(form, 'equipment_type'),
          p_description: optionalText(form, 'description'),
          p_installed_date: optionalText(form, 'installed_date'),
          p_reason_code: optionalText(form, 'reason_code') ?? 'retrofit_addition',
          p_public_summary: optionalText(form, 'public_summary'),
          p_internal_note: optionalText(form, 'internal_note'),
          p_reference_no: optionalText(form, 'reference_no'),
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: nodeId }, { status: 201 })
        }
        return bdRedirect(shipId, { node: nodeId, message: `Added node ${code}.` })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to add breakdown node.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return bdRedirect(shipId, { error: msg })
      }
    },

    async nodeUpdate(context) {
      requireAuth(context)
      let shipId = context.params.id
      let nodeId = context.params.nodeId
      let form = (await context.get(FormData)) as FormData
      try {
        let name = requireText(form, 'name')
        await getPgrst(context).rpc('ship_breakdown_node_update', {
          p_node_id: nodeId,
          p_name: name,
          p_description: optionalText(form, 'description'),
          p_node_kind: optionalText(form, 'node_kind'),
          p_space_type: optionalText(form, 'space_type'),
          p_equipment_type: optionalText(form, 'equipment_type'),
          p_installed_date: optionalText(form, 'installed_date'),
          p_expected_row_version: parseIntOrNull(form.get('expected_row_version')),
          p_reason_code: optionalText(form, 'reason_code') ?? 'data_correction',
          p_public_summary: optionalText(form, 'public_summary'),
          p_internal_note: optionalText(form, 'internal_note'),
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: nodeId }, { status: 200 })
        }
        return bdRedirect(shipId, { node: nodeId, message: 'Breakdown node updated.' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to update breakdown node.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return bdRedirect(shipId, { node: nodeId, error: msg })
      }
    },

    async nodeMove(context) {
      requireAuth(context)
      let shipId = context.params.id
      let nodeId = context.params.nodeId
      let form = (await context.get(FormData)) as FormData
      try {
        await getPgrst(context).rpc('ship_breakdown_node_move', {
          p_node_id: nodeId,
          p_new_parent_node_id: optionalText(form, 'new_parent_node_id'),
          p_sort_order: parseIntOrNull(form.get('sort_order')),
          p_expected_row_version: parseIntOrNull(form.get('expected_row_version')),
          p_reason_code: optionalText(form, 'reason_code') ?? 'data_correction',
          p_public_summary: optionalText(form, 'public_summary'),
          p_internal_note: optionalText(form, 'internal_note'),
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: nodeId }, { status: 200 })
        }
        return bdRedirect(shipId, { node: nodeId, message: 'Breakdown node moved.' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to move breakdown node.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return bdRedirect(shipId, { node: nodeId, error: msg })
      }
    },

    async nodeParticularsSave(context) {
      requireAuth(context)
      let shipId = context.params.id
      let nodeId = context.params.nodeId
      let form = (await context.get(FormData)) as FormData
      try {
        let particulars: Array<{ attrKey: string; attrValue: string | null }> = []
        for (let [k, v] of form.entries()) {
          if (k.startsWith('particular_') && typeof v === 'string') {
            particulars.push({
              attrKey: k.slice('particular_'.length),
              attrValue: v.trim() === '' ? null : v.trim(),
            })
          }
        }
        await getPgrst(context).rpc('ship_breakdown_node_particulars_save', {
          p_node_id: nodeId,
          p_particulars: particulars,
          p_expected_row_version: parseIntOrNull(form.get('expected_row_version')),
          p_reason_code: optionalText(form, 'reason_code') ?? 'data_correction',
          p_public_summary: optionalText(form, 'public_summary'),
          p_internal_note: optionalText(form, 'internal_note'),
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: nodeId }, { status: 200 })
        }
        return bdRedirect(shipId, { node: nodeId, message: 'Technical particulars saved.' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to save technical particulars.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return bdRedirect(shipId, { node: nodeId, error: msg })
      }
    },

    async nodeRemove(context) {
      requireAuth(context)
      let shipId = context.params.id
      let nodeId = context.params.nodeId
      let form = (await context.get(FormData)) as FormData
      try {
        await getPgrst(context).rpc('ship_breakdown_node_remove', {
          p_node_id: nodeId,
          p_removed_date: optionalText(form, 'removed_date'),
          p_reason_code: optionalText(form, 'reason_code') ?? 'decommissioned',
          p_expected_row_version: parseIntOrNull(form.get('expected_row_version')),
          p_public_summary: optionalText(form, 'public_summary'),
          p_internal_note: optionalText(form, 'internal_note'),
          p_reference_no: optionalText(form, 'reference_no'),
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ removed: nodeId }, { status: 200 })
        }
        return bdRedirect(shipId, { message: 'Breakdown node removed (preserved in history).' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to remove breakdown node.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return bdRedirect(shipId, { node: nodeId, error: msg })
      }
    },

    async nodeReplace(context) {
      requireAuth(context)
      let shipId = context.params.id
      let nodeId = context.params.nodeId
      let form = (await context.get(FormData)) as FormData
      try {
        let newNodeId = await getPgrst(context).rpc('ship_breakdown_node_replace', {
          p_old_node_id: nodeId,
          p_new_name: optionalText(form, 'new_name'),
          p_new_code: optionalText(form, 'new_code'),
          p_installed_date: optionalText(form, 'installed_date'),
          p_expected_row_version: parseIntOrNull(form.get('expected_row_version')),
          p_reason_code: optionalText(form, 'reason_code') ?? 'equipment_replacement',
          p_public_summary: optionalText(form, 'public_summary'),
          p_internal_note: optionalText(form, 'internal_note'),
          p_reference_no: optionalText(form, 'reference_no'),
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: newNodeId }, { status: 201 })
        }
        return bdRedirect(shipId, { node: newNodeId, message: 'Equipment replaced and open findings transferred.' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to replace breakdown node.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return bdRedirect(shipId, { node: nodeId, error: msg })
      }
    },

    async templateUpgrade(context) {
      requireAuth(context)
      let shipId = context.params.id
      let form = (await context.get(FormData)) as FormData
      try {
        let newTemplateId = parseIntOrNull(form.get('new_template_id'))
        if (!newTemplateId) throw new ValidationError({ new_template_id: 'New template is required.' })
        let addIds = form
          .getAll('add_template_node_ids')
          .map((v) => Number(v))
          .filter((n) => Number.isInteger(n))
        await getPgrst(context).rpc('ship_breakdown_apply_template_upgrade', {
          p_ship_id: shipId,
          p_new_template_id: newTemplateId,
          p_add_template_node_ids: addIds,
          p_expected_row_version: parseIntOrNull(form.get('expected_row_version')),
          p_reason: optionalText(form, 'reason'),
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ upgraded: true }, { status: 200 })
        }
        return bdRedirect(shipId, { message: 'Breakdown upgraded to new template version.' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to apply template upgrade.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return bdRedirect(shipId, { error: msg })
      }
    },

    async conditionRecord(context) {
      requireAuth(context)
      let shipId = context.params.id
      let nodeId = context.params.nodeId
      let form = (await context.get(FormData)) as FormData
      try {
        let condId = await getPgrst(context).rpc('ship_breakdown_condition_record', {
          p_node_id: nodeId,
          p_assessed_date: optionalText(form, 'assessed_date'),
          p_coating_condition: optionalText(form, 'coating_condition'),
          p_coating_type: optionalText(form, 'coating_type'),
          p_corrosion_level: optionalText(form, 'corrosion_level'),
          p_wastage_pct: parseNumberOrNull(form.get('wastage_pct')),
          p_remarks: optionalText(form, 'remarks'),
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: condId }, { status: 201 })
        }
        return bdRedirect(shipId, { node: nodeId, message: 'Condition assessment recorded.' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to record condition assessment.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return bdRedirect(shipId, { node: nodeId, error: msg })
      }
    },
  },
})
