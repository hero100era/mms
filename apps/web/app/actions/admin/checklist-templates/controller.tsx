import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { parseIntOrNull } from '../../utils.ts'
import { getPgrst, render, requireRole } from '../../context.ts'
import { safeActionError } from '../../errors.ts'
import { optionalText, requireText, ValidationError } from '../../validation.ts'
import {
  ChecklistTemplatesAdminPage,
  type ChecklistPreviewItem,
  type ChecklistTemplateVersionSummary,
  type ChecklistTemplateSectionItem,
} from './pages/index.tsx'

const CHECKLIST_TEMPLATE_ADMIN_ROLES = ['int_manager', 'int_compliance', 'int_sysadmin'] as const


function parseNumOrNull(raw: FormDataEntryValue | null): number | null {
  if (typeof raw !== 'string') return null
  let trimmed = raw.trim()
  if (!trimmed) return null
  let n = Number(trimmed)
  if (!Number.isFinite(n)) throw new ValidationError({ value: `Invalid number: ${trimmed}` })
  return n
}

function adminRedirect(params: { template?: string | null; version?: string | null; message?: string; error?: string }) {
  let qs = new URLSearchParams()
  if (params.template) qs.set('template', params.template)
  if (params.version) qs.set('version', params.version)
  if (params.message) qs.set('message', params.message)
  if (params.error) qs.set('error', params.error)
  let suffix = qs.toString() ? `?${qs.toString()}` : ''
  return redirect(`${routes.admin.checklistTemplates.index.href()}${suffix}`, 303)
}

export default createController(routes.admin.checklistTemplates, {
  actions: {
    legacyRedirect(context) {
      let url = context.url ?? new URL(context.request.url)
      let search = url.search || ''
      return redirect(`${routes.admin.checklistTemplates.index.href()}${search}`, 302)
    },

    async index(context) {
      let auth = requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)
      let selectedCode = url.searchParams.get('template')
      let selectedVersionId = url.searchParams.get('version')
      let previewShipId = url.searchParams.get('preview_ship_id')?.trim() || null
      let previewFlagCode = url.searchParams.get('preview_flag_code')?.trim().toUpperCase() || null
      let message = url.searchParams.get('message') ?? undefined
      let error = url.searchParams.get('error') ?? undefined
      let loadErrors: string[] = []

      let [
        templates,
        workflowTypes,
        surveyCatalog,
        notations,
        spaceTypes,
        equipmentTypes,
        ships,
      ] = await Promise.all([
        client.select('checklist_templates', { order: 'code.asc' }).catch((err: unknown) => {
          loadErrors.push(safeActionError(err, 'Failed to load checklist templates'))
          return []
        }),
        client.select('report_workflow_types', { order: 'code.asc' }).catch((err: unknown) => {
          loadErrors.push(safeActionError(err, 'Failed to load workflow types'))
          return []
        }),
        client.select('survey_audit_catalog', { order: 'code.asc' }).catch((err: unknown) => {
          loadErrors.push(safeActionError(err, 'Failed to load survey catalog'))
          return []
        }),
        client.select('class_notations', { order: 'notation_code.asc' }).catch((err: unknown) => {
          loadErrors.push(safeActionError(err, 'Failed to load class notations'))
          return []
        }),
        client.select('space_types', { is_active: 'eq.true', order: 'sort_order.asc,code.asc' }).catch((err: unknown) => {
          loadErrors.push(safeActionError(err, 'Failed to load space types'))
          return []
        }),
        client.select('equipment_types', { is_active: 'eq.true', order: 'sort_order.asc,code.asc' }).catch((err: unknown) => {
          loadErrors.push(safeActionError(err, 'Failed to load equipment types'))
          return []
        }),
        client.select('ships', { limit: '100', order: 'name.asc' }).catch((err: unknown) => {
          loadErrors.push(safeActionError(err, 'Failed to load ships for preview'))
          return []
        }),
      ])

      let normalizedSelectedCode = selectedCode?.trim().toUpperCase() ?? null
      let matchedTemplate = normalizedSelectedCode
        ? templates.find((t) => t.code.toUpperCase() === normalizedSelectedCode) ?? null
        : templates[0] ?? null
      let targetCode = matchedTemplate?.code ?? normalizedSelectedCode ?? null
      let selectedSections: ChecklistTemplateSectionItem[] = []
      let templateVersions: ChecklistTemplateVersionSummary[] = []
      let activeVersion: ChecklistTemplateVersionSummary | null = null
      if (targetCode) {
        try {
          let detail = (await client.rpc('checklist_template_detail', {
            p_code: targetCode,
            p_version_id: selectedVersionId || null,
          })) as {
            versions?: ChecklistTemplateVersionSummary[]
            activeVersion?: Record<string, unknown> | null
            sections?: ChecklistTemplateSectionItem[]
          } | null
          templateVersions = detail?.versions ?? []
          selectedSections = detail?.sections ?? []
          if (detail?.activeVersion && typeof detail.activeVersion.id === 'string') {
            activeVersion =
              templateVersions.find((v) => v.id === detail.activeVersion!.id) ?? {
                id: String(detail.activeVersion.id),
                versionNumber: Number(detail.activeVersion.version_number ?? 1),
                status: String(detail.activeVersion.status ?? 'draft') as ChecklistTemplateVersionSummary['status'],
                effectiveFrom: (detail.activeVersion.effective_from as string | null) ?? null,
                changeSummary: (detail.activeVersion.change_summary as string | null) ?? null,
                createdBy: (detail.activeVersion.created_by as string | null) ?? null,
                updatedBy: (detail.activeVersion.updated_by as string | null) ?? null,
                publishedAt: (detail.activeVersion.published_at as string | null) ?? null,
              }
          }
        } catch (err: unknown) {
          loadErrors.push(safeActionError(err, `Failed to load details for ${targetCode}`))
        }
      }

      let previewItems: ChecklistPreviewItem[] | null = null
      if (activeVersion && previewShipId) {
        try {
          let result = await client.rpc('checklist_template_version_preview_ship', {
            p_version_id: activeVersion.id,
            p_ship_id: previewShipId,
            p_target_flag_code: previewFlagCode,
          })
          previewItems = Array.isArray(result) ? result : []
        } catch (err: unknown) {
          loadErrors.push(safeActionError(err, 'Failed to preview checklist applicability for ship'))
        }
      }

      let combinedError = [error, ...loadErrors].filter(Boolean).join(' · ') || undefined

      return render(
        context,
        <ChecklistTemplatesAdminPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          currentUserId={auth.userId}
          templates={templates}
          selectedTemplateCode={targetCode}
          templateVersions={templateVersions}
          activeVersion={activeVersion}
          selectedSections={selectedSections}
          workflowTypes={workflowTypes}
          surveyCatalog={surveyCatalog}
          notations={notations}
          spaceTypes={spaceTypes}
          equipmentTypes={equipmentTypes}
          ships={ships}
          previewShipId={previewShipId}
          previewFlagCode={previewFlagCode}
          previewItems={previewItems}
          message={message}
          error={combinedError}
        />,
      )
    },

    async templateUpsert(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let code = requireText(form, 'code')
        let name = requireText(form, 'name')
        let surveyCatalogId = parseIntOrNull(form.get('survey_catalog_id'))
        if (!surveyCatalogId) throw new ValidationError({ survey_catalog_id: 'survey_catalog_id is required' })
        let savedCode =
          (await client.rpc('checklist_template_upsert', {
            p_code: code,
            p_survey_catalog_id: surveyCatalogId,
            p_name: name,
            p_version: optionalText(form, 'version') ?? '1.0',
            p_workflow_type_code: optionalText(form, 'workflow_type_code'),
            p_description: optionalText(form, 'description'),
          })) || code.trim().toUpperCase()
        return adminRedirect({ template: savedCode, message: `Saved checklist template ${savedCode}` })
      } catch (err: unknown) {
        return adminRedirect({ error: safeActionError(err, 'Failed to save checklist template') })
      }
    },

    async templateStatus(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let code = requireText(form, 'code')
        let status = requireText(form, 'status')
        await client.rpc('checklist_template_set_status', { p_code: code, p_status: status })
        return adminRedirect({ template: code, message: `Updated ${code} to ${status}` })
      } catch (err: unknown) {
        return adminRedirect({ error: safeActionError(err, 'Failed to update template status') })
      }
    },

    async templateDelete(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let code = requireText(form, 'code')
        await client.rpc('checklist_template_delete', { p_code: code })
        return adminRedirect({ message: `Deleted template ${code}` })
      } catch (err: unknown) {
        return adminRedirect({ error: safeActionError(err, 'Failed to delete template') })
      }
    },

    async versionClone(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'template_code')
      try {
        let sourceVersionId = requireText(form, 'source_version_id')
        let newVersionId = await client.rpc('checklist_template_version_clone', {
          p_source_version_id: sourceVersionId,
          p_change_summary: optionalText(form, 'change_summary'),
        })
        return adminRedirect({ template: templateCode, version: newVersionId, message: 'Cloned template into new draft version' })
      } catch (err: unknown) {
        return adminRedirect({ template: templateCode, error: safeActionError(err, 'Failed to clone template version') })
      }
    },

    async versionPublish(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'template_code')
      let versionId = optionalText(form, 'version_id')
      try {
        let targetVersionId = requireText(form, 'version_id')
        await client.rpc('checklist_template_version_publish', {
          p_version_id: targetVersionId,
          p_effective_from: optionalText(form, 'effective_from'),
          p_change_summary: optionalText(form, 'change_summary'),
        })
        return adminRedirect({ template: templateCode, version: targetVersionId, message: 'Published checklist template version' })
      } catch (err: unknown) {
        let error = safeActionError(err, 'Failed to publish template version')
        if (err instanceof Error && err.message.includes('duplicate_checklist_item_code')) {
          error = 'Cannot publish: active checklist items within this template version must have unique codes.'
        }
        return adminRedirect({ template: templateCode, version: versionId, error })
      }
    },

    async versionRetire(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'template_code')
      let versionId = optionalText(form, 'version_id')
      try {
        let targetVersionId = requireText(form, 'version_id')
        await client.rpc('checklist_template_version_retire', { p_version_id: targetVersionId })
        return adminRedirect({ template: templateCode, version: targetVersionId, message: 'Retired checklist template version' })
      } catch (err: unknown) {
        return adminRedirect({ template: templateCode, version: versionId, error: safeActionError(err, 'Failed to retire template version') })
      }
    },

    async sectionUpsert(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'checklist_template_code')
      let versionId = optionalText(form, 'template_version_id')
      try {
        let rtCode = requireText(form, 'checklist_template_code')
        let code = requireText(form, 'code')
        let sectionNumber = requireText(form, 'section_number')
        let title = requireText(form, 'title')
        await client.rpc('checklist_section_upsert', {
          p_checklist_template_code: rtCode,
          p_code: code,
          p_section_number: sectionNumber,
          p_title: title,
          p_description: optionalText(form, 'description'),
          p_section_id: parseIntOrNull(form.get('section_id')),
          p_template_version_id: versionId,
          p_sort_order: parseIntOrNull(form.get('sort_order')) ?? 0,
          p_default_completion_stage: optionalText(form, 'default_completion_stage') ?? 'before_approval',
        })
        return adminRedirect({ template: rtCode, version: versionId, message: `Saved section ${code}` })
      } catch (err: unknown) {
        return adminRedirect({ template: templateCode, version: versionId, error: safeActionError(err, 'Failed to save section') })
      }
    },

    async particularUpsert(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'template_code')
      let versionId = optionalText(form, 'version_id')
      try {
        let itemId = parseIntOrNull(form.get('checklist_item_id'))
        let attrKey = requireText(form, 'attr_key')
        let attrTitle = requireText(form, 'attr_title')
        if (!itemId) throw new ValidationError({ checklist_item_id: 'checklist_item_id is required' })
        let rawOpts = optionalText(form, 'selection_options')
        let selectionOptions = rawOpts
          ? rawOpts.split(',').map((v) => v.trim()).filter(Boolean)
          : null
        await client.rpc('checklist_item_particular_upsert', {
          p_checklist_item_id: itemId,
          p_attr_key: attrKey,
          p_attr_title: attrTitle,
          p_data_type: optionalText(form, 'data_type') ?? 'text',
          p_unit: optionalText(form, 'unit'),
          p_default_value: optionalText(form, 'default_value'),
          p_selection_options: selectionOptions,
          p_min_value: parseNumOrNull(form.get('min_value')),
          p_max_value: parseNumOrNull(form.get('max_value')),
          p_is_required: optionalText(form, 'is_required') !== 'false',
          p_sort_order: parseIntOrNull(form.get('sort_order')) ?? 10,
          p_particular_id: parseIntOrNull(form.get('particular_id')),
        })
        return adminRedirect({ template: templateCode, version: versionId, message: `Saved particular ${attrKey}` })
      } catch (err: unknown) {
        return adminRedirect({ template: templateCode, version: versionId, error: safeActionError(err, 'Failed to save particular') })
      }
    },

    async particularDelete(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'template_code')
      let versionId = optionalText(form, 'version_id')
      try {
        let particularId = parseIntOrNull(form.get('particular_id'))
        if (!particularId) throw new ValidationError({ particular_id: 'particular_id is required' })
        await client.rpc('checklist_item_particular_delete', { p_particular_id: particularId })
        return adminRedirect({ template: templateCode, version: versionId, message: 'Deleted particular' })
      } catch (err: unknown) {
        return adminRedirect({ template: templateCode, version: versionId, error: safeActionError(err, 'Failed to delete particular') })
      }
    },

    async conditionUpsert(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'template_code')
      let versionId = optionalText(form, 'version_id')
      try {
        let itemId = parseIntOrNull(form.get('checklist_item_id'))
        let condType = requireText(form, 'condition_type')
        let condVal = requireText(form, 'condition_value')
        if (!itemId) throw new ValidationError({ checklist_item_id: 'checklist_item_id is required' })
        await client.rpc('checklist_item_condition_upsert', {
          p_checklist_item_id: itemId,
          p_condition_type: condType,
          p_condition_value: condVal,
          p_condition_operator: optionalText(form, 'condition_operator') ?? 'eq',
          p_condition_group: parseIntOrNull(form.get('condition_group')) ?? 1,
          p_condition_id: parseIntOrNull(form.get('condition_id')),
        })
        return adminRedirect({ template: templateCode, version: versionId, message: `Added applicability rule (${condType})` })
      } catch (err: unknown) {
        return adminRedirect({ template: templateCode, version: versionId, error: safeActionError(err, 'Failed to save applicability rule') })
      }
    },

    async conditionDelete(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'template_code')
      let versionId = optionalText(form, 'version_id')
      try {
        let conditionId = parseIntOrNull(form.get('condition_id'))
        if (!conditionId) throw new ValidationError({ condition_id: 'condition_id is required' })
        await client.rpc('checklist_item_condition_delete', { p_condition_id: conditionId })
        return adminRedirect({ template: templateCode, version: versionId, message: 'Deleted applicability rule' })
      } catch (err: unknown) {
        return adminRedirect({ template: templateCode, version: versionId, error: safeActionError(err, 'Failed to delete applicability rule') })
      }
    },

    async sectionConditionUpsert(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'template_code')
      let versionId = optionalText(form, 'version_id')
      try {
        let sectionId = parseIntOrNull(form.get('section_id'))
        let condType = requireText(form, 'condition_type')
        let condVal = requireText(form, 'condition_value')
        if (!sectionId) throw new ValidationError({ section_id: 'section_id is required' })
        await client.rpc('checklist_section_condition_upsert', {
          p_section_id: sectionId,
          p_condition_type: condType,
          p_condition_value: condVal,
          p_condition_operator: optionalText(form, 'condition_operator') ?? 'eq',
          p_condition_group: parseIntOrNull(form.get('condition_group')) ?? 1,
          p_condition_id: parseIntOrNull(form.get('condition_id')),
        })
        return adminRedirect({ template: templateCode, version: versionId, message: `Added section rule (${condType})` })
      } catch (err: unknown) {
        return adminRedirect({ template: templateCode, version: versionId, error: safeActionError(err, 'Failed to save section rule') })
      }
    },

    async sectionConditionDelete(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'template_code')
      let versionId = optionalText(form, 'version_id')
      try {
        let conditionId = parseIntOrNull(form.get('condition_id'))
        if (!conditionId) throw new ValidationError({ condition_id: 'condition_id is required' })
        await client.rpc('checklist_section_condition_delete', { p_condition_id: conditionId })
        return adminRedirect({ template: templateCode, version: versionId, message: 'Deleted section rule' })
      } catch (err: unknown) {
        return adminRedirect({ template: templateCode, version: versionId, error: safeActionError(err, 'Failed to delete section rule') })
      }
    },

    async sectionDelete(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'template_code')
      let versionId = optionalText(form, 'version_id')
      try {
        let sectionId = parseIntOrNull(form.get('section_id'))
        if (!sectionId) throw new ValidationError({ section_id: 'section_id is required' })
        await client.rpc('checklist_section_delete', { p_section_id: sectionId })
        return adminRedirect({ template: templateCode, version: versionId, message: 'Deleted section' })
      } catch (err: unknown) {
        return adminRedirect({ template: templateCode, version: versionId, error: safeActionError(err, 'Failed to delete section') })
      }
    },

    async itemUpsert(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'template_code')
      let versionId = optionalText(form, 'version_id')
      try {
        let sectionId = parseIntOrNull(form.get('section_id'))
        let itemNumber = parseIntOrNull(form.get('item_number'))
        let content = requireText(form, 'content')
        if (!sectionId || !itemNumber) {
          throw new ValidationError({ item: 'section_id and item_number are required' })
        }
        await client.rpc('checklist_item_upsert', {
          p_section_id: sectionId,
          p_item_number: itemNumber,
          p_content: content,
          p_code: optionalText(form, 'code'),
          p_description: optionalText(form, 'description'),
          p_required_notation_id: parseIntOrNull(form.get('required_notation_id')),
          p_reg_reference: optionalText(form, 'reg_reference'),
          p_is_mandatory: optionalText(form, 'is_mandatory') !== 'false',
          p_sort_order: parseIntOrNull(form.get('sort_order')) ?? itemNumber * 10,
          p_item_id: parseIntOrNull(form.get('item_id')),
          p_completion_stage: optionalText(form, 'completion_stage'),
          p_target_space_type: optionalText(form, 'target_space_type'),
          p_target_equipment_type: optionalText(form, 'target_equipment_type'),
        })
        return adminRedirect({ template: templateCode, version: versionId, message: 'Saved checklist item' })
      } catch (err: unknown) {
        return adminRedirect({ template: templateCode, version: versionId, error: safeActionError(err, 'Failed to save checklist item') })
      }
    },

    async itemDelete(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'template_code')
      let versionId = optionalText(form, 'version_id')
      try {
        let itemId = parseIntOrNull(form.get('item_id'))
        if (!itemId) throw new ValidationError({ item_id: 'item_id is required' })
        await client.rpc('checklist_item_delete', { p_item_id: itemId })
        return adminRedirect({ template: templateCode, version: versionId, message: 'Deleted checklist item' })
      } catch (err: unknown) {
        return adminRedirect({ template: templateCode, version: versionId, error: safeActionError(err, 'Failed to delete checklist item') })
      }
    },

    async workflowUpsert(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let code = requireText(form, 'code')
        let name = requireText(form, 'name')
        let jobType = requireText(form, 'job_type')
        let countersignPolicy = requireText(form, 'countersign_policy')
        let reviewPolicy = requireText(form, 'review_policy')
        let releaseActionCode = requireText(form, 'release_action_code')
        await client.rpc('report_workflow_type_upsert', {
          p_code: code,
          p_name: name,
          p_job_type: jobType,
          p_countersign_policy: countersignPolicy,
          p_review_policy: reviewPolicy,
          p_release_action_code: releaseActionCode,
          p_countersign_action_code: optionalText(form, 'countersign_action_code'),
          p_submit_deadline_days: parseIntOrNull(form.get('submit_deadline_days')),
          p_requires_attendance: optionalText(form, 'requires_attendance') !== 'false',
          p_is_active: optionalText(form, 'is_active') !== 'false',
        })
        return adminRedirect({ message: `Saved workflow type ${code}` })
      } catch (err: unknown) {
        return adminRedirect({ error: safeActionError(err, 'Failed to save workflow type') })
      }
    },

    async workflowDelete(context) {
      requireRole(context, CHECKLIST_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let code = requireText(form, 'code')
        await client.rpc('report_workflow_type_delete', { p_code: code })
        return adminRedirect({ message: `Deleted workflow type ${code}` })
      } catch (err: unknown) {
        return adminRedirect({ error: safeActionError(err, 'Failed to delete workflow type') })
      }
    },
  },
})
