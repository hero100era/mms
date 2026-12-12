import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { getPgrst, render, requireRole } from '../../context.ts'
import { safeActionError } from '../../errors.ts'
import { optionalText, requireText, ValidationError } from '../../validation.ts'
import {
  ReportTemplatesAdminPage,
  type ReportTemplateSectionItem,
} from './pages/index.tsx'

const REPORT_TEMPLATE_ADMIN_ROLES = ['int_manager', 'int_compliance', 'int_sysadmin'] as const

function parseIntOrNull(raw: FormDataEntryValue | null): number | null {
  if (typeof raw !== 'string') return null
  let trimmed = raw.trim()
  if (!trimmed) return null
  let n = Number.parseInt(trimmed, 10)
  if (!Number.isInteger(n)) throw new ValidationError({ value: `Invalid integer: ${trimmed}` })
  return n
}

function adminRedirect(params: { template?: string | null; message?: string; error?: string }) {
  let qs = new URLSearchParams()
  if (params.template) qs.set('template', params.template)
  if (params.message) qs.set('message', params.message)
  if (params.error) qs.set('error', params.error)
  let suffix = qs.toString() ? `?${qs.toString()}` : ''
  return redirect(`${routes.admin.reportTemplates.index.href()}${suffix}`, 303)
}

export default createController(routes.admin.reportTemplates, {
  actions: {
    async index(context) {
      let auth = requireRole(context, REPORT_TEMPLATE_ADMIN_ROLES)
      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)
      let selectedCode = url.searchParams.get('template')
      let message = url.searchParams.get('message') ?? undefined
      let error = url.searchParams.get('error') ?? undefined

      let [templates, workflowTypes, surveyCatalog, notations] = await Promise.all([
        client.select('report_templates', { order: 'code.asc' }).catch(() => []),
        client.select('report_workflow_types', { order: 'code.asc' }).catch(() => []),
        client.select('survey_audit_catalog', { order: 'code.asc' }).catch(() => []),
        client.select('class_notations', { order: 'notation_code.asc' }).catch(() => []),
      ])

      let targetCode = selectedCode ?? templates[0]?.code ?? null
      let selectedSections: ReportTemplateSectionItem[] = []
      if (targetCode) {
        let detail = (await client
          .rpc('report_template_detail', { p_code: targetCode })
          .catch(() => null)) as { sections?: ReportTemplateSectionItem[] } | null
        selectedSections = detail?.sections ?? []
      }

      return render(
        context,
        <ReportTemplatesAdminPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          templates={templates}
          selectedTemplateCode={targetCode}
          selectedSections={selectedSections}
          workflowTypes={workflowTypes}
          surveyCatalog={surveyCatalog}
          notations={notations}
          message={message}
          error={error}
        />,
      )
    },

    async templateUpsert(context) {
      requireRole(context, REPORT_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let code = requireText(form, 'code')
        let name = requireText(form, 'name')
        let surveyCatalogId = parseIntOrNull(form.get('survey_catalog_id'))
        if (!surveyCatalogId) throw new ValidationError({ survey_catalog_id: 'survey_catalog_id is required' })
        await client.rpc('report_template_upsert', {
          p_code: code,
          p_survey_catalog_id: surveyCatalogId,
          p_name: name,
          p_version: optionalText(form, 'version') ?? '1.0',
          p_workflow_type_code: optionalText(form, 'workflow_type_code'),
          p_description: optionalText(form, 'description'),
          p_file_path_html: optionalText(form, 'file_path_html'),
        })
        return adminRedirect({ template: code, message: `Saved template ${code}` })
      } catch (err: unknown) {
        return adminRedirect({ error: safeActionError(err, 'Failed to save report template') })
      }
    },

    async templateStatus(context) {
      requireRole(context, REPORT_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let code = requireText(form, 'code')
        let status = requireText(form, 'status')
        await client.rpc('report_template_set_status', { p_code: code, p_status: status })
        return adminRedirect({ template: code, message: `Updated ${code} to ${status}` })
      } catch (err: unknown) {
        return adminRedirect({ error: safeActionError(err, 'Failed to update template status') })
      }
    },

    async templateDelete(context) {
      requireRole(context, REPORT_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let code = requireText(form, 'code')
        await client.rpc('report_template_delete', { p_code: code })
        return adminRedirect({ message: `Deleted template ${code}` })
      } catch (err: unknown) {
        return adminRedirect({ error: safeActionError(err, 'Failed to delete template') })
      }
    },

    async sectionUpsert(context) {
      requireRole(context, REPORT_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'report_template_code')
      try {
        let rtCode = requireText(form, 'report_template_code')
        let code = requireText(form, 'code')
        let sectionNumber = requireText(form, 'section_number')
        let title = requireText(form, 'title')
        await client.rpc('checklist_section_upsert', {
          p_report_template_code: rtCode,
          p_code: code,
          p_section_number: sectionNumber,
          p_title: title,
          p_description: optionalText(form, 'description'),
          p_section_id: parseIntOrNull(form.get('section_id')),
        })
        return adminRedirect({ template: rtCode, message: `Saved section ${code}` })
      } catch (err: unknown) {
        return adminRedirect({ template: templateCode, error: safeActionError(err, 'Failed to save section') })
      }
    },

    async sectionDelete(context) {
      requireRole(context, REPORT_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'template_code')
      try {
        let sectionId = parseIntOrNull(form.get('section_id'))
        if (!sectionId) throw new ValidationError({ section_id: 'section_id is required' })
        await client.rpc('checklist_section_delete', { p_section_id: sectionId })
        return adminRedirect({ template: templateCode, message: 'Deleted section' })
      } catch (err: unknown) {
        return adminRedirect({ template: templateCode, error: safeActionError(err, 'Failed to delete section') })
      }
    },

    async itemUpsert(context) {
      requireRole(context, REPORT_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'template_code')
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
          p_breakdown_template_node_id: parseIntOrNull(form.get('breakdown_template_node_id')),
          p_required_notation_id: parseIntOrNull(form.get('required_notation_id')),
          p_reg_reference: optionalText(form, 'reg_reference'),
          p_is_mandatory: optionalText(form, 'is_mandatory') !== 'false',
          p_sort_order: parseIntOrNull(form.get('sort_order')) ?? itemNumber * 10,
          p_item_id: parseIntOrNull(form.get('item_id')),
        })
        return adminRedirect({ template: templateCode, message: 'Saved checklist item' })
      } catch (err: unknown) {
        return adminRedirect({ template: templateCode, error: safeActionError(err, 'Failed to save checklist item') })
      }
    },

    async itemDelete(context) {
      requireRole(context, REPORT_TEMPLATE_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let templateCode = optionalText(form, 'template_code')
      try {
        let itemId = parseIntOrNull(form.get('item_id'))
        if (!itemId) throw new ValidationError({ item_id: 'item_id is required' })
        await client.rpc('checklist_item_delete', { p_item_id: itemId })
        return adminRedirect({ template: templateCode, message: 'Deleted checklist item' })
      } catch (err: unknown) {
        return adminRedirect({ template: templateCode, error: safeActionError(err, 'Failed to delete checklist item') })
      }
    },

    async workflowUpsert(context) {
      requireRole(context, REPORT_TEMPLATE_ADMIN_ROLES)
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
      requireRole(context, REPORT_TEMPLATE_ADMIN_ROLES)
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
