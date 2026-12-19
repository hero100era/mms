import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { parseIntOrNull } from '../../utils.ts'
import { getPgrst, render, requireRole } from '../../context.ts'
import { isJsonOrProblemRequest, mutationProtocolResponse, safeActionError } from '../../errors.ts'
import { optionalText, requireText, ValidationError } from '../../validation.ts'
import { RetroactiveRequirementsAdminPage } from './pages/index.tsx'

const RETROACTIVE_ADMIN_ROLES = ['int_compliance', 'int_manager', 'int_sysadmin'] as const

function redirectIndex(params: { message?: string; error?: string; req_id?: string; preview?: string }): Response {
  let qs = new URLSearchParams()
  if (params.req_id) qs.set('req_id', params.req_id)
  if (params.preview) qs.set('preview', params.preview)
  if (params.message) qs.set('message', params.message)
  if (params.error) qs.set('error', params.error)
  let query = qs.toString()
  return redirect(
    query
      ? `${routes.admin.retroactiveRequirements.index.href()}?${query}`
      : routes.admin.retroactiveRequirements.index.href(),
    303,
  )
}

function parseConditionsText(raw: string | null): Array<{
  condition_type: string
  condition_operator: string
  condition_value: string
  condition_group: number
}> {
  if (!raw || !raw.trim()) return []
  let rows: Array<{
    condition_type: string
    condition_operator: string
    condition_value: string
    condition_group: number
  }> = []
  for (let line of raw.split(/\r?\n/)) {
    let trimmed = line.trim()
    if (!trimmed) continue
    let parts = trimmed.split('|').map((p) => p.trim())
    if (parts.length !== 4) {
      throw new ValidationError({ conditions_text: `Invalid condition line "${trimmed}". Expected format: group|type|operator|value` })
    }
    let grp = Number.parseInt(parts[0], 10)
    if (!Number.isInteger(grp) || grp < 1) {
      throw new ValidationError({ conditions_text: `Invalid condition group "${parts[0]}". Must be an integer >= 1.` })
    }
    rows.push({
      condition_group: grp,
      condition_type: parts[1],
      condition_operator: parts[2] || 'eq',
      condition_value: parts[3],
    })
  }
  return rows
}

function parseCertCodes(raw: string | null): string[] {
  if (!raw || !raw.trim()) return []
  return raw
    .split(',')
    .map((c) => c.trim().toUpperCase())
    .filter((c) => c.length > 0)
}

async function handleMutation(
  context: Parameters<typeof getPgrst>[0],
  successMessage: string,
  fn: () => Promise<{ id?: string; payload?: unknown }>,
  nav?: { req_id?: string },
): Promise<Response> {
  try {
    let res = await fn()
    if (isJsonOrProblemRequest(context.request)) {
      return Response.json(
        { id: res.id, data: res.payload, message: successMessage },
        { status: 200, headers: { 'Cache-Control': 'no-store' } },
      )
    }
    return redirectIndex({ message: successMessage, req_id: res.id ?? nav?.req_id })
  } catch (err) {
    let protocol = mutationProtocolResponse(context, err)
    if (protocol) return protocol
    let msg =
      err instanceof ValidationError
        ? err.message
        : safeActionError(err, 'Unable to complete retroactive requirement action.')
    return redirectIndex({ error: msg, req_id: nav?.req_id })
  }
}

export default createController(routes.admin.retroactiveRequirements, {
  actions: {
    async index(context) {
      let auth = requireRole(context, [...RETROACTIVE_ADMIN_ROLES])
      if (auth instanceof Response) return auth

      let pgrst = getPgrst(context)
      let url = new URL(context.request.url)
      let reqId = url.searchParams.get('req_id')
      let wantPreview = url.searchParams.get('preview') === '1'
      let message = url.searchParams.get('message')
      let error = url.searchParams.get('error')

      let [requirements, flags, conventions, surveyCatalog, certificateTypes, planApprovalTypes] =
        await Promise.all([
          pgrst.select('retroactive_requirements', { order: 'effective_date.desc,code.asc' }),
          pgrst.select('flags', { order: 'name.asc' }),
          pgrst.select('maritime_conventions', { order: 'code.asc' }),
          pgrst.select('survey_audit_catalog', { order: 'code.asc' }),
          pgrst.select('certificate_types', { order: 'code.asc' }),
          pgrst.select('plan_approval_types', { order: 'code.asc' }),
        ])

      let selectedRequirement = reqId
        ? (requirements.find((r) => r.id === reqId) ?? null)
        : null

      let selectedConditions = selectedRequirement
        ? await pgrst.select('retroactive_requirement_conditions', {
            retroactive_requirement_id: `eq.${selectedRequirement.id}`,
            order: 'condition_group.asc,id.asc',
          })
        : []

      let previewRows =
        selectedRequirement && wantPreview
          ? await pgrst.rpc('retroactive_requirement_preview_fleet', {
              p_req_id: selectedRequirement.id,
            })
          : null

      return render(
        context,
        <RetroactiveRequirementsAdminPage
          role={auth.activeRole}
          csrfToken={getCsrfToken(context)}
          requirements={requirements}
          selectedRequirement={selectedRequirement}
          selectedConditions={selectedConditions}
          previewRows={previewRows}
          flags={flags}
          conventions={conventions}
          surveyCatalog={surveyCatalog}
          certificateTypes={certificateTypes}
          planApprovalTypes={planApprovalTypes}
          message={message}
          error={error}
        />,
        { headers: { 'Cache-Control': 'no-store' } },
      )
    },

    async save(context) {
      let auth = requireRole(context, [...RETROACTIVE_ADMIN_ROLES])
      if (auth instanceof Response) return auth
      let pgrst = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let existingId = optionalText(form, 'id')

      return handleMutation(
        context,
        existingId ? 'Updated draft retroactive requirement.' : 'Created draft retroactive requirement.',
        async () => {
          let code = requireText(form, 'code')
          let title = requireText(form, 'title')
          let description = requireText(form, 'description')
          let regulatoryReference = requireText(form, 'regulatory_reference')
          let sourceAuthority = requireText(form, 'source_authority')
          let requirementCategory = requireText(form, 'requirement_category')
          let effectiveDate = requireText(form, 'effective_date')
          let dueRuleType = requireText(form, 'due_rule_type')
          let planApprovalTypeCode = optionalText(form, 'plan_approval_type_code')
          let conditions = parseConditionsText(optionalText(form, 'conditions_text', 8000))
          let certCodes = parseCertCodes(optionalText(form, 'certificate_codes'))

          let id = await pgrst.rpc('retroactive_requirement_save', {
            p_id: existingId || null,
            p_code: code,
            p_title: title,
            p_description: description,
            p_verification_guidance: optionalText(form, 'verification_guidance', 4000) || null,
            p_source_authority: sourceAuthority,
            p_requirement_category: requirementCategory,
            p_convention_code: optionalText(form, 'convention_code') || null,
            p_flag_code: optionalText(form, 'flag_code') || null,
            p_regulatory_reference: regulatoryReference,
            p_effective_date: effectiveDate,
            p_due_rule_type: dueRuleType,
            p_due_survey_catalog_id: parseIntOrNull(optionalText(form, 'due_survey_catalog_id')),
            p_fixed_due_date: optionalText(form, 'fixed_due_date') || null,
            p_not_later_than_date: optionalText(form, 'not_later_than_date') || null,
            p_requires_plan_approval: Boolean(planApprovalTypeCode),
            p_plan_approval_type_code: planApprovalTypeCode || null,
            p_certificate_codes: certCodes,
            p_conditions: conditions,
          })
          return { id }
        },
        { req_id: existingId || undefined },
      )
    },

    async publish(context) {
      let auth = requireRole(context, [...RETROACTIVE_ADMIN_ROLES])
      if (auth instanceof Response) return auth
      let pgrst = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let reqId = optionalText(form, 'req_id') ?? ''

      return handleMutation(
        context,
        'Retroactive requirement approved and published.',
        async () => {
          let id = requireText(form, 'req_id')
          let reason = requireText(form, 'reason', { minLength: 5 })
          await pgrst.rpc('retroactive_requirement_publish', { p_req_id: id, p_reason: reason })
          return { id }
        },
        { req_id: reqId || undefined },
      )
    },

    async withdraw(context) {
      let auth = requireRole(context, [...RETROACTIVE_ADMIN_ROLES])
      if (auth instanceof Response) return auth
      let pgrst = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let reqId = optionalText(form, 'req_id') ?? ''

      return handleMutation(
        context,
        'Retroactive requirement status updated.',
        async () => {
          let id = requireText(form, 'req_id')
          let status = requireText(form, 'status')
          if (status !== 'withdrawn' && status !== 'superseded') {
            throw new ValidationError({ status: 'Status must be withdrawn or superseded.' })
          }
          let reason = requireText(form, 'reason', { minLength: 5 })
          await pgrst.rpc('retroactive_requirement_withdraw', {
            p_req_id: id,
            p_status: status,
            p_reason: reason,
          })
          return { id }
        },
        { req_id: reqId || undefined },
      )
    },

    async rollout(context) {
      let auth = requireRole(context, [...RETROACTIVE_ADMIN_ROLES])
      if (auth instanceof Response) return auth
      let pgrst = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let reqId = optionalText(form, 'req_id') ?? ''

      return handleMutation(
        context,
        'Rolled out retroactive requirement to matching fleet.',
        async () => {
          let id = requireText(form, 'req_id')
          let summary = await pgrst.rpc('retroactive_requirement_rollout', { p_req_id: id })
          return { id, payload: summary }
        },
        { req_id: reqId || undefined },
      )
    },
  },
})
