import { softLoadValue, formatDegradedLabels } from '../../../lib/load.ts'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { parseIntOrNull } from '../../utils.ts'
import { getPgrst, render, requireRole } from '../../context.ts'
import { actionStatusFor, isJsonOrProblemRequest, safeActionError } from '../../errors.ts'
import { optionalText, requireText, ValidationError } from '../../validation.ts'
import { BreakdownTemplatesAdminPage } from './pages/index.tsx'

const BREAKDOWN_TEMPLATE_ADMIN_ROLES = ['int_manager', 'int_compliance', 'int_sysadmin'] as const


function parseBool(raw: FormDataEntryValue | null, fallback = false): boolean {
  if (typeof raw !== 'string') return fallback
  return raw === 'true' || raw === '1' || raw === 'on'
}

function adminRedirect(params: { template?: number | null; message?: string; error?: string }) {
  let qs = new URLSearchParams()
  if (params.template) qs.set('template', String(params.template))
  if (params.message) qs.set('message', params.message)
  if (params.error) qs.set('error', params.error)
  let suffix = qs.toString() ? `?${qs.toString()}` : ''
  return redirect(`${routes.admin.breakdownTemplates.index.href()}${suffix}`, 303)
}

export default createController(routes.admin.breakdownTemplates, {
  actions: {
    async index(context) {
      let auth = requireRole(context, BREAKDOWN_TEMPLATE_ADMIN_ROLES)
      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)
      let selectedRaw = url.searchParams.get('template')
      let selectedId = selectedRaw && /^\d+$/.test(selectedRaw) ? Number(selectedRaw) : undefined
      let nodeRaw = url.searchParams.get('node')
      let selectedNodeId = nodeRaw && /^\d+$/.test(nodeRaw) ? Number(nodeRaw) : undefined
      let addChildRaw = url.searchParams.get('add_child_of')
      let addChildParentId = addChildRaw && /^\d+$/.test(addChildRaw) ? Number(addChildRaw) : undefined
      let message = url.searchParams.get('message') ?? undefined
      let error = url.searchParams.get('error') ?? undefined

      let degradedLabels: string[] = []
      let [templates, nodeKinds, spaceTypes, equipmentTypes, vesselTypesMms, surveyCatalog, notations] = await Promise.all([
        softLoadValue(context, 'breakdown_templates', () => client.select('breakdown_templates', { order: 'code.asc,version.desc' }), [], degradedLabels),
        softLoadValue(context, 'breakdown_node_kinds', () => client.select('breakdown_node_kinds', { order: 'sort_order.asc' }), [], degradedLabels),
        softLoadValue(context, 'space_types', () => client.select('space_types', { order: 'sort_order.asc' }), [], degradedLabels),
        softLoadValue(context, 'equipment_types', () => client.select('equipment_types', { order: 'sort_order.asc' }), [], degradedLabels),
        softLoadValue(context, 'vessel_types_mms', () => client.select('vessel_types_mms', { order: 'code.asc' }), [], degradedLabels),
        softLoadValue(context, 'survey_audit_catalog', () => client.select('survey_audit_catalog', { order: 'code.asc' }), [], degradedLabels),
        softLoadValue(context, 'class_notations', () => client.select('class_notations', { order: 'notation_code.asc' }), [], degradedLabels),
      ])

      let selectedTemplate =
        (selectedId ? templates.find((t) => t.id === selectedId) : undefined) ?? templates[0]

      let [nodes, particulars, surveyItems] = selectedTemplate
        ? await Promise.all([
            softLoadValue(context, 'breakdown_template_nodes', () => client
              .select('breakdown_template_nodes', {
                template_id: `eq.${selectedTemplate.id}`,
                order: 'level.asc,sort_order.asc,code.asc',
              }), [], degradedLabels),
            softLoadValue(context, 'breakdown_template_node_particulars', () => client
              .select('breakdown_template_node_particulars', {
                template_id: `eq.${selectedTemplate.id}`,
                order: 'sort_order.asc,attr_key.asc',
              }), [], degradedLabels),
            softLoadValue(context, 'breakdown_template_node_survey_items', () => client
              .select('breakdown_template_node_survey_items', {
                template_id: `eq.${selectedTemplate.id}`,
                order: 'scheme.asc,survey_catalog_code.asc',
              }), [], degradedLabels),
          ])
        : [[], [], []]

      return render(
        context,
        <BreakdownTemplatesAdminPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          templates={templates}
          selectedTemplate={selectedTemplate}
          selectedNodeId={selectedNodeId}
          addChildParentId={addChildParentId}
          nodes={nodes}
          particulars={particulars}
          surveyItems={surveyItems}
          nodeKinds={nodeKinds}
          spaceTypes={spaceTypes}
          equipmentTypes={equipmentTypes}
          vesselTypesMms={vesselTypesMms}
          surveyCatalog={surveyCatalog}
          notations={notations}
          message={message}
          error={error ?? formatDegradedLabels(degradedLabels)}
        />,
      )
    },

    async templateCreate(context) {
      requireRole(context, BREAKDOWN_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      try {
        let code = requireText(form, 'code')
        let name = requireText(form, 'name')
        let version = optionalText(form, 'version') ?? '1.0'
        let description = optionalText(form, 'description')
        let vtRaw = optionalText(form, 'vessel_type_codes')
        let vesselTypes = vtRaw ? vtRaw.split(',').map((s) => s.trim().toUpperCase()).filter(Boolean) : null
        let cloneFrom = parseIntOrNull(form.get('clone_from_template_id'))

        let id = await getPgrst(context).rpc('breakdown_template_create', {
          p_code: code,
          p_name: name,
          p_version: version,
          p_description: description,
          p_vessel_type_codes: vesselTypes,
          p_clone_from_template_id: cloneFrom,
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id }, { status: 201 })
        }
        return adminRedirect({ template: id, message: `Created draft template ${code} v${version}.` })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to create breakdown template.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return adminRedirect({ error: msg })
      }
    },

    async templateUpdate(context) {
      requireRole(context, BREAKDOWN_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let templateId = parseIntOrNull(form.get('template_id'))
      try {
        if (!templateId) throw new ValidationError({ template_id: 'Template ID is required.' })
        let name = requireText(form, 'name')
        let description = optionalText(form, 'description')
        let vtRaw = optionalText(form, 'vessel_type_codes')
        let vesselTypes = vtRaw !== null ? vtRaw.split(',').map((s) => s.trim().toUpperCase()).filter(Boolean) : null
        let expectedRowVersion = parseIntOrNull(form.get('expected_row_version'))

        await getPgrst(context).rpc('breakdown_template_update', {
          p_template_id: templateId,
          p_name: name,
          p_description: description,
          p_vessel_type_codes: vesselTypes,
          p_expected_row_version: expectedRowVersion,
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: templateId }, { status: 200 })
        }
        return adminRedirect({ template: templateId, message: 'Draft template updated.' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to update breakdown template.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return adminRedirect({ template: templateId, error: msg })
      }
    },

    async templateDelete(context) {
      requireRole(context, BREAKDOWN_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let templateId = parseIntOrNull(form.get('template_id'))
      try {
        if (!templateId) throw new ValidationError({ template_id: 'Template ID is required.' })
        await getPgrst(context).rpc('breakdown_template_delete', { p_template_id: templateId })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ deleted: templateId }, { status: 200 })
        }
        return adminRedirect({ message: 'Draft template deleted.' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to delete breakdown template.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return adminRedirect({ template: templateId, error: msg })
      }
    },

    async templatePublish(context) {
      requireRole(context, BREAKDOWN_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let templateId = parseIntOrNull(form.get('template_id'))
      try {
        if (!templateId) throw new ValidationError({ template_id: 'Template ID is required.' })
        let expectedRowVersion = parseIntOrNull(form.get('expected_row_version'))
        await getPgrst(context).rpc('breakdown_template_publish', {
          p_template_id: templateId,
          p_expected_row_version: expectedRowVersion,
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ published: templateId }, { status: 200 })
        }
        return adminRedirect({ template: templateId, message: 'Template published and locked.' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to publish breakdown template.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return adminRedirect({ template: templateId, error: msg })
      }
    },

    async templateRetire(context) {
      requireRole(context, BREAKDOWN_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let templateId = parseIntOrNull(form.get('template_id'))
      try {
        if (!templateId) throw new ValidationError({ template_id: 'Template ID is required.' })
        let expectedRowVersion = parseIntOrNull(form.get('expected_row_version'))
        await getPgrst(context).rpc('breakdown_template_retire', {
          p_template_id: templateId,
          p_expected_row_version: expectedRowVersion,
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ retired: templateId }, { status: 200 })
        }
        return adminRedirect({ template: templateId, message: 'Template retired.' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to retire breakdown template.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return adminRedirect({ template: templateId, error: msg })
      }
    },

    async nodeUpsert(context) {
      requireRole(context, BREAKDOWN_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let templateId = parseIntOrNull(form.get('template_id'))
      try {
        if (!templateId) throw new ValidationError({ template_id: 'Template ID is required.' })
        let code = requireText(form, 'code')
        let name = requireText(form, 'name')
        let nodeId = await getPgrst(context).rpc('breakdown_template_node_upsert', {
          p_template_id: templateId,
          p_code: code,
          p_name: name,
          p_node_kind: optionalText(form, 'node_kind') ?? 'system',
          p_parent_node_id: parseIntOrNull(form.get('parent_node_id')),
          p_node_id: parseIntOrNull(form.get('node_id')),
          p_description: optionalText(form, 'description'),
          p_space_type: optionalText(form, 'space_type'),
          p_equipment_type: optionalText(form, 'equipment_type'),
          p_instance_code_pattern: optionalText(form, 'instance_code_pattern'),
          p_class_notation_id: parseIntOrNull(form.get('class_notation_id')),
          p_sort_order: parseIntOrNull(form.get('sort_order')) ?? 0,
          p_is_instantiable: parseBool(form.get('is_instantiable'), false),
          p_default_quantity: parseIntOrNull(form.get('default_quantity')) ?? 1,
          p_is_mandatory: parseBool(form.get('is_mandatory'), true),
          p_is_leaf: parseBool(form.get('is_leaf'), false),
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: nodeId }, { status: 200 })
        }
        return adminRedirect({ template: templateId, message: `Saved template node ${code}.` })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to save template node.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return adminRedirect({ template: templateId, error: msg })
      }
    },

    async nodeDelete(context) {
      requireRole(context, BREAKDOWN_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let templateId = parseIntOrNull(form.get('template_id'))
      try {
        let nodeId = parseIntOrNull(form.get('template_node_id'))
        if (!nodeId) throw new ValidationError({ template_node_id: 'Template node ID is required.' })
        await getPgrst(context).rpc('breakdown_template_node_delete', { p_template_node_id: nodeId })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ deleted: nodeId }, { status: 200 })
        }
        return adminRedirect({ template: templateId, message: 'Template node deleted.' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to delete template node.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return adminRedirect({ template: templateId, error: msg })
      }
    },

    async particularUpsert(context) {
      requireRole(context, BREAKDOWN_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let templateId = parseIntOrNull(form.get('template_id'))
      try {
        let templateNodeId = parseIntOrNull(form.get('template_node_id'))
        if (!templateNodeId) throw new ValidationError({ template_node_id: 'Template node ID is required.' })
        let attrKey = requireText(form, 'attr_key')
        let attrTitle = requireText(form, 'attr_title')
        let id = await getPgrst(context).rpc('breakdown_template_node_particular_upsert', {
          p_template_node_id: templateNodeId,
          p_attr_key: attrKey,
          p_attr_title: attrTitle,
          p_data_type: optionalText(form, 'data_type') ?? 'text',
          p_default_value: optionalText(form, 'default_value'),
          p_unit: optionalText(form, 'unit'),
          p_is_required: parseBool(form.get('is_required'), false),
          p_is_internal: parseBool(form.get('is_internal'), false),
          p_sort_order: parseIntOrNull(form.get('sort_order')) ?? 0,
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id }, { status: 200 })
        }
        return adminRedirect({ template: templateId, message: `Saved particular ${attrTitle}.` })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to save template particular.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return adminRedirect({ template: templateId, error: msg })
      }
    },

    async particularDelete(context) {
      requireRole(context, BREAKDOWN_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let templateId = parseIntOrNull(form.get('template_id'))
      try {
        let particularId = parseIntOrNull(form.get('particular_id'))
        if (!particularId) throw new ValidationError({ particular_id: 'Particular ID is required.' })
        await getPgrst(context).rpc('breakdown_template_node_particular_delete', { p_particular_id: particularId })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ deleted: particularId }, { status: 200 })
        }
        return adminRedirect({ template: templateId, message: 'Template particular deleted.' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to delete template particular.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return adminRedirect({ template: templateId, error: msg })
      }
    },

    async surveyItemUpsert(context) {
      requireRole(context, BREAKDOWN_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let templateId = parseIntOrNull(form.get('template_id'))
      try {
        let templateNodeId = parseIntOrNull(form.get('template_node_id'))
        let surveyCatalogId = parseIntOrNull(form.get('survey_catalog_id'))
        if (!templateNodeId || !surveyCatalogId) {
          throw new ValidationError({ survey_catalog_id: 'Node and survey catalog are required.' })
        }
        let id = await getPgrst(context).rpc('breakdown_template_node_survey_item_upsert', {
          p_template_node_id: templateNodeId,
          p_survey_catalog_id: surveyCatalogId,
          p_scheme: optionalText(form, 'scheme') ?? 'CMS',
          p_interval_months: parseIntOrNull(form.get('interval_months')) ?? 60,
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id }, { status: 200 })
        }
        return adminRedirect({ template: templateId, message: 'Survey item linked to template node.' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to link survey item.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return adminRedirect({ template: templateId, error: msg })
      }
    },

    async surveyItemDelete(context) {
      requireRole(context, BREAKDOWN_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let templateId = parseIntOrNull(form.get('template_id'))
      try {
        let surveyItemId = parseIntOrNull(form.get('survey_item_id'))
        if (!surveyItemId) throw new ValidationError({ survey_item_id: 'Survey item ID is required.' })
        await getPgrst(context).rpc('breakdown_template_node_survey_item_delete', { p_survey_item_id: surveyItemId })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ deleted: surveyItemId }, { status: 200 })
        }
        return adminRedirect({ template: templateId, message: 'Survey item unlinked.' })
      } catch (err) {
        let msg = safeActionError(err, 'Unable to unlink survey item.')
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ error: msg }, { status: actionStatusFor(err) })
        }
        return adminRedirect({ template: templateId, error: msg })
      }
    },
  },
})
