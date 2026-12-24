import { parseEnumParam } from '../../../lib/parse/tab.ts'
import { softLoadValue, formatDegradedLabels } from '../../../lib/load.ts'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { parseIntOrNull } from '../../utils.ts'
import { getPgrst, render, requireRole } from '../../context.ts'
import { actionStatusFor, isJsonOrProblemRequest, mutationProtocolResponse, safeActionError } from '../../errors.ts'
import { optionalText, requireText, ValidationError } from '../../validation.ts'
import { ClassNotationsAdminPage, type ClassNotationAdminTab } from './pages/index.tsx'

const CLASS_NOTATION_ADMIN_ROLES = ['int_manager', 'int_compliance', 'int_sysadmin'] as const

const CLASS_NOTATION_TABS: readonly ClassNotationAdminTab[] = ['notations', 'compatibility', 'rendering']


async function loadAdminCatalogData(context: Parameters<typeof getPgrst>[0]) {
  let client = getPgrst(context)
  let degradedLabels: string[] = []
  let [
    groups,
    renderings,
    notations,
    parameters,
    surveyRequirements,
    compatibilities,
    vesselTypesMms,
    surveyCatalog,
    qualifications,
  ] = await Promise.all([
    softLoadValue(context, 'notation_groups', () => client.select('notation_groups', { order: 'display_order.asc,id.asc' }), [], degradedLabels),
    softLoadValue(context, 'notation_group_renderings', () => client.select('notation_group_renderings', { order: 'display_order.asc,id.asc' }), [], degradedLabels),
    softLoadValue(context, 'class_notations', () => client.select('class_notations', { order: 'group_display_order.asc,display_order.asc,notation_code.asc' }), [], degradedLabels),
    softLoadValue(context, 'class_notation_parameters', () => client.select('class_notation_parameters', { order: 'notation_id.asc,display_order.asc,id.asc' }), [], degradedLabels),
    softLoadValue(context, 'class_notation_survey_requirements', () => client.select('class_notation_survey_requirements', { order: 'notation_id.asc,survey_catalog_code.asc' }), [], degradedLabels),
    softLoadValue(context, 'notation_compatibilities', () => client.select('notation_compatibilities', { order: 'notation_code.asc' }), [], degradedLabels),
    softLoadValue(context, 'vessel_types_mms', () => client.select('vessel_types_mms', { order: 'code.asc' }), [], degradedLabels),
    softLoadValue(context, 'survey_audit_catalog', () => client.select('survey_audit_catalog', { order: 'code.asc' }), [], degradedLabels),
    softLoadValue(context, 'qualifications', () => client.select('qualifications', { order: 'code.asc' }), [], degradedLabels),
  ])
  return {
    groups: groups || [],
    renderings: renderings || [],
    notations: notations || [],
    parameters: parameters || [],
    surveyRequirements: surveyRequirements || [],
    compatibilities: compatibilities || [],
    vesselTypesMms: vesselTypesMms || [],
    surveyCatalog: surveyCatalog || [],
    qualifications: qualifications || [],
    degradedBanner: formatDegradedLabels(degradedLabels),
  }
}

export default createController(routes.admin.classNotations, {
  actions: {
    async index(context) {
      let auth = requireRole(context, CLASS_NOTATION_ADMIN_ROLES)
      let url = context.url ?? new URL(context.request.url)
      let activeTab = parseEnumParam(url.searchParams.get('tab'), CLASS_NOTATION_TABS, 'notations')
      let editNotationRaw = url.searchParams.get('edit_notation')
      let editNotationId = editNotationRaw && /^\d+$/.test(editNotationRaw) ? Number(editNotationRaw) : undefined
      let message = url.searchParams.get('message') ?? undefined
      let error = url.searchParams.get('error') ?? undefined
      let data = await loadAdminCatalogData(context)

      return render(
        context,
        <ClassNotationsAdminPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          activeTab={activeTab}
          editNotationId={editNotationId}
          message={message}
          error={error}
          {...data}
        />,
      )
    },

    async notationUpsert(context) {
      let auth = requireRole(context, CLASS_NOTATION_ADMIN_ROLES)
      let client = getPgrst(context)
      try {
        let form = (await context.get(FormData)) as FormData
        let id = parseIntOrNull(form.get('id'))
        let expectedRowVersion = parseIntOrNull(form.get('expected_row_version'))
        let groupId = parseIntOrNull(form.get('group_id'))
        if (!groupId) throw new ValidationError({ group_id: 'Notation group is required.' })
        let notationCode = requireText(form, 'notation_code')
        let notationName = requireText(form, 'notation_name')
        let shipTypeCodes = form
          .getAll('ship_type_codes')
          .filter((v): v is string => typeof v === 'string' && v.trim().length > 0)

        let savedId = await client.rpc('class_notation_upsert', {
          p_id: id,
          p_expected_row_version: expectedRowVersion,
          p_group_id: groupId,
          p_notation_code: notationCode,
          p_notation_symbol: optionalText(form, 'notation_symbol'),
          p_notation_name: notationName,
          p_description: optionalText(form, 'description'),
          p_is_parameterized: form.get('is_parameterized') === 'true',
          p_parameter_template: optionalText(form, 'parameter_template'),
          p_rule_reference: optionalText(form, 'rule_reference'),
          p_requires_design_review: form.get('requires_design_review') === 'true',
          p_requires_assignment_survey: form.get('requires_assignment_survey') === 'true',
          p_required_qualification_code: optionalText(form, 'required_qualification_code'),
          p_is_active: form.get('is_active') === 'true',
          p_display_order: parseIntOrNull(form.get('display_order')) ?? 0,
          p_ship_type_codes: shipTypeCodes,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: savedId }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(
          `${routes.admin.classNotations.index.href()}?tab=notations&edit_notation=${savedId}&message=${encodeURIComponent(`Class notation ${notationCode} saved.`)}`,
        )
      } catch (err) {
        let protocol = mutationProtocolResponse(context, err)
        if (protocol) return protocol
        let data = await loadAdminCatalogData(context)
        return render(
          context,
          <ClassNotationsAdminPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            activeTab="notations"
            error={safeActionError(err, 'Unable to save class notation.')}
            {...data}
          />,
          { status: actionStatusFor(err) },
        )
      }
    },

    async notationDelete(context) {
      let auth = requireRole(context, CLASS_NOTATION_ADMIN_ROLES)
      let client = getPgrst(context)
      try {
        let form = (await context.get(FormData)) as FormData
        let id = parseIntOrNull(form.get('id'))
        if (!id) throw new ValidationError({ id: 'Notation ID is required.' })

        await client.rpc('class_notation_delete', { p_id: id })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ deleted: true, id }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(
          `${routes.admin.classNotations.index.href()}?tab=notations&message=${encodeURIComponent('Class notation deleted.')}`,
        )
      } catch (err) {
        let protocol = mutationProtocolResponse(context, err)
        if (protocol) return protocol
        let data = await loadAdminCatalogData(context)
        return render(
          context,
          <ClassNotationsAdminPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            activeTab="notations"
            error={safeActionError(err, 'Cannot delete class notation because it is referenced by other records.')}
            {...data}
          />,
          { status: actionStatusFor(err) },
        )
      }
    },

    async paramUpsert(context) {
      let auth = requireRole(context, CLASS_NOTATION_ADMIN_ROLES)
      let client = getPgrst(context)
      try {
        let form = (await context.get(FormData)) as FormData
        let notationId = parseIntOrNull(form.get('notation_id'))
        if (!notationId) throw new ValidationError({ notation_id: 'Notation ID is required.' })
        let paramKey = requireText(form, 'param_key')
        let label = requireText(form, 'label')
        let allowedRaw = optionalText(form, 'allowed_values')
        let allowedValues = allowedRaw
          ? allowedRaw.split(',').map((s) => s.trim()).filter(Boolean)
          : null

        await client.rpc('class_notation_parameter_upsert', {
          p_notation_id: notationId,
          p_param_key: paramKey,
          p_label: label,
          p_data_type: optionalText(form, 'data_type') ?? 'text',
          p_unit: optionalText(form, 'unit'),
          p_allowed_values: allowedValues,
          p_default_value: optionalText(form, 'default_value'),
          p_is_required: true,
        })

        return redirect(
          `${routes.admin.classNotations.index.href()}?tab=notations&edit_notation=${notationId}&message=${encodeURIComponent(`Parameter ${paramKey} saved.`)}#notation-editor`,
        )
      } catch (err) {
        let protocol = mutationProtocolResponse(context, err)
        if (protocol) return protocol
        let data = await loadAdminCatalogData(context)
        return render(
          context,
          <ClassNotationsAdminPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            activeTab="notations"
            error={safeActionError(err, 'Unable to save parameter.')}
            {...data}
          />,
          { status: actionStatusFor(err) },
        )
      }
    },

    async paramDelete(context) {
      requireRole(context, CLASS_NOTATION_ADMIN_ROLES)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let parameterId = parseIntOrNull(form.get('parameter_id'))
      let notationId = parseIntOrNull(form.get('notation_id'))
      if (parameterId) {
        await client.rpc('class_notation_parameter_delete', { p_parameter_id: parameterId })
      }
      return redirect(
        `${routes.admin.classNotations.index.href()}?tab=notations${notationId ? `&edit_notation=${notationId}` : ''}&message=${encodeURIComponent('Parameter removed.')}#notation-editor`,
      )
    },

    async surveyReqUpsert(context) {
      requireRole(context, CLASS_NOTATION_ADMIN_ROLES)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let notationId = parseIntOrNull(form.get('notation_id'))
      let surveyCatalogId = parseIntOrNull(form.get('survey_catalog_id'))
      if (!notationId || !surveyCatalogId) {
        throw new ValidationError({ survey_catalog_id: 'Notation and survey catalog item are required.' })
      }
      await client.rpc('class_notation_survey_requirement_upsert', {
        p_notation_id: notationId,
        p_survey_catalog_id: surveyCatalogId,
        p_period_months: parseIntOrNull(form.get('period_months')),
        p_remarks: optionalText(form, 'remarks'),
        p_is_active: true,
      })
      return redirect(
        `${routes.admin.classNotations.index.href()}?tab=notations&edit_notation=${notationId}&message=${encodeURIComponent('Survey requirement linked.')}#notation-editor`,
      )
    },

    async surveyReqDelete(context) {
      requireRole(context, CLASS_NOTATION_ADMIN_ROLES)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let id = parseIntOrNull(form.get('id'))
      let notationId = parseIntOrNull(form.get('notation_id'))
      if (id) {
        await client.rpc('class_notation_survey_requirement_delete', { p_id: id })
      }
      return redirect(
        `${routes.admin.classNotations.index.href()}?tab=notations${notationId ? `&edit_notation=${notationId}` : ''}&message=${encodeURIComponent('Survey requirement removed.')}#notation-editor`,
      )
    },

    async compatUpsert(context) {
      let auth = requireRole(context, CLASS_NOTATION_ADMIN_ROLES)
      let client = getPgrst(context)
      try {
        let form = (await context.get(FormData)) as FormData
        let notationId = parseIntOrNull(form.get('notation_id'))
        let relatedNotationId = parseIntOrNull(form.get('related_notation_id'))
        let compatType = requireText(form, 'compatibility_type') as 'requires' | 'incompatible' | 'recommended'
        if (!notationId || !relatedNotationId) {
          throw new ValidationError({ notation_id: 'Both notations are required.' })
        }
        await client.rpc('notation_compatibility_upsert', {
          p_notation_id: notationId,
          p_related_notation_id: relatedNotationId,
          p_compatibility_type: compatType,
          p_description: optionalText(form, 'description'),
          p_is_active: true,
        })
        return redirect(
          `${routes.admin.classNotations.index.href()}?tab=compatibility&message=${encodeURIComponent('Compatibility rule saved.')}`,
        )
      } catch (err) {
        let protocol = mutationProtocolResponse(context, err)
        if (protocol) return protocol
        let data = await loadAdminCatalogData(context)
        return render(
          context,
          <ClassNotationsAdminPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            activeTab="compatibility"
            error={safeActionError(err, 'Unable to save compatibility rule.')}
            {...data}
          />,
          { status: actionStatusFor(err) },
        )
      }
    },

    async compatDelete(context) {
      requireRole(context, CLASS_NOTATION_ADMIN_ROLES)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let id = parseIntOrNull(form.get('id'))
      if (id) {
        await client.rpc('notation_compatibility_delete', { p_id: id })
      }
      return redirect(
        `${routes.admin.classNotations.index.href()}?tab=compatibility&message=${encodeURIComponent('Compatibility rule deleted.')}`,
      )
    },

    async renderingUpsert(context) {
      requireRole(context, CLASS_NOTATION_ADMIN_ROLES)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let groupId = parseIntOrNull(form.get('group_id'))
      if (!groupId) throw new ValidationError({ group_id: 'Group is required.' })

      let savedId = await client.rpc('notation_group_rendering_upsert', {
        p_group_id: groupId,
        p_separator_before: typeof form.get('separator_before') === 'string' ? String(form.get('separator_before')) : null,
        p_separator_within: typeof form.get('separator_within') === 'string' ? String(form.get('separator_within')) : null,
        p_prefix: optionalText(form, 'prefix'),
        p_suffix: optionalText(form, 'suffix'),
        p_display_order: parseIntOrNull(form.get('display_order')) ?? 1,
        p_is_active: true,
      })

      if (isJsonOrProblemRequest(context.request)) {
        return Response.json({ id: savedId }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
      }
      return redirect(
        `${routes.admin.classNotations.index.href()}?tab=rendering&message=${encodeURIComponent('Group rendering rule saved.')}`,
      )
    },

    async renderingDelete(context) {
      let auth = requireRole(context, CLASS_NOTATION_ADMIN_ROLES)
      let client = getPgrst(context)
      try {
        let form = (await context.get(FormData)) as FormData
        let id = parseIntOrNull(form.get('id'))
        if (!id) throw new ValidationError({ id: 'Rendering rule ID is required.' })

        await client.rpc('notation_group_rendering_delete', { p_id: id })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ deleted: true, id }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(
          `${routes.admin.classNotations.index.href()}?tab=rendering&message=${encodeURIComponent('Group rendering rule deleted.')}`,
        )
      } catch (err) {
        let protocol = mutationProtocolResponse(context, err)
        if (protocol) return protocol
        let data = await loadAdminCatalogData(context)
        return render(
          context,
          <ClassNotationsAdminPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            activeTab="rendering"
            error={safeActionError(err, 'Unable to delete group rendering rule.')}
            {...data}
          />,
          { status: actionStatusFor(err) },
        )
      }
    },
  },
})
