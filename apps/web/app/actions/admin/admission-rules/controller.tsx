import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { parseIntOrNull } from '../../utils.ts'
import { getPgrst, render, requireRole } from '../../context.ts'
import { isJsonOrProblemRequest, mutationProtocolResponse, safeActionError } from '../../errors.ts'
import { optionalInteger, optionalText, requireText, ValidationError } from '../../validation.ts'
import { AdmissionRulesAdminPage } from './pages/index.tsx'

const ADMISSION_RULES_ADMIN_ROLES = ['int_compliance', 'int_manager', 'int_sysadmin'] as const

function redirectIndex(params: { message?: string; error?: string }): Response {
  let qs = new URLSearchParams()
  if (params.message) qs.set('message', params.message)
  if (params.error) qs.set('error', params.error)
  let query = qs.toString()
  return redirect(
    query
      ? `${routes.admin.admissionRules.index.href()}?${query}`
      : routes.admin.admissionRules.index.href(),
    303,
  )
}

export const adminAdmissionRulesController = createController(routes.admin.admissionRules, {
  actions: {
    async index(context) {
      let auth = requireRole(context, [...ADMISSION_RULES_ADMIN_ROLES])
      if (auth instanceof Response) return auth
      let pgrst = getPgrst(context)
      let url = new URL(context.request.url)
      let message = url.searchParams.get('message')
      let error = url.searchParams.get('error')

      let [rules, conditions] = await Promise.all([
        pgrst.select('class_admission_standing_rules', {
          order: 'is_active.desc,rule_code.asc',
        }),
        pgrst.select('class_admission_standing_rule_conditions', {
          order: 'standing_rule_id.asc,condition_group.asc,id.asc',
        }),
      ])

      return render(
        context,
        <AdmissionRulesAdminPage
          role={auth.activeRole}
          csrfToken={getCsrfToken(context)}
          rules={rules}
          conditions={conditions}
          message={message}
          error={error}
        />,
      )
    },

    async upsert(context) {
      let auth = requireRole(context, [...ADMISSION_RULES_ADMIN_ROLES])
      if (auth instanceof Response) return auth
      let pgrst = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let ruleCode = requireText(fd, 'rule_code', { maxLength: 60 }).toUpperCase()
        let entryRoute = optionalText(fd, 'entry_route', 30) ?? 'any'
        let statutoryRoute = optionalText(fd, 'statutory_route', 20) ?? 'any'
        let procedureCode = requireText(fd, 'procedure_code', { maxLength: 20 }).toUpperCase()
        let procedureRevision = optionalText(fd, 'procedure_revision', 20) ?? 'Society Policy'
        let clauseReference = requireText(fd, 'clause_reference', { maxLength: 60 })
        let kind = requireText(fd, 'kind', { maxLength: 30 })
        let blocksStage = requireText(fd, 'blocks_stage', { maxLength: 30 })
        let ownerDepartmentType = requireText(fd, 'owner_department_type', { maxLength: 30 })
        let responsibleSociety = requireText(fd, 'responsible_society', { maxLength: 20 })
        let mandatory = String(fd.get('mandatory') ?? 'true') !== 'false'
        let description = requireText(fd, 'description', { maxLength: 1000 })
        let evidenceRequired = optionalText(fd, 'evidence_required', 500)
        let effectiveFrom = optionalText(fd, 'effective_from', 20)
        let effectiveTo = optionalText(fd, 'effective_to', 20)
        let surveyCatalogId = parseIntOrNull(optionalText(fd, 'survey_catalog_id', 20) ?? '')
        let certCode = optionalText(fd, 'cert_code', 10)?.toUpperCase() ?? null
        let reason = requireText(fd, 'reason', { maxLength: 500 })

        let id = await pgrst.rpc('class_admission_standing_rule_upsert', {
          p_rule_code: ruleCode,
          p_entry_route: entryRoute,
          p_statutory_route: statutoryRoute,
          p_procedure_code: procedureCode,
          p_procedure_revision: procedureRevision,
          p_clause_reference: clauseReference,
          p_kind: kind,
          p_blocks_stage: blocksStage,
          p_owner_department_type: ownerDepartmentType,
          p_responsible_society: responsibleSociety,
          p_mandatory: mandatory,
          p_survey_catalog_id: surveyCatalogId,
          p_cert_code: certCode,
          p_description: description,
          p_evidence_required: evidenceRequired,
          p_effective_from: effectiveFrom,
          p_effective_to: effectiveTo,
          p_is_active: true,
          p_reason: reason,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json(
            { id, message: `Saved class admission standing rule ${ruleCode}.` },
            { status: 200, headers: { 'Cache-Control': 'no-store' } },
          )
        }
        return redirectIndex({ message: `Saved class admission standing rule ${ruleCode}.` })
      } catch (err) {
        let protocol = mutationProtocolResponse(context, err)
        if (protocol) return protocol
        let msg = err instanceof ValidationError ? err.message : safeActionError(err, 'Unable to save standing rule.')
        return redirectIndex({ error: msg })
      }
    },

    async toggle(context) {
      let auth = requireRole(context, [...ADMISSION_RULES_ADMIN_ROLES])
      if (auth instanceof Response) return auth
      let pgrst = getPgrst(context)
      try {
        let id = context.params.id
        let fd = (await context.get(FormData)) as FormData
        let isActive = String(fd.get('is_active') ?? 'false') === 'true'
        let reason = requireText(fd, 'reason', { maxLength: 500 })

        await pgrst.rpc('class_admission_standing_rule_toggle', {
          p_id: id,
          p_is_active: isActive,
          p_reason: reason,
        })

        let statusText = isActive ? 'Activated' : 'Deactivated'
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json(
            { id, is_active: isActive, message: `${statusText} standing rule.` },
            { status: 200, headers: { 'Cache-Control': 'no-store' } },
          )
        }
        return redirectIndex({ message: `${statusText} standing rule.` })
      } catch (err) {
        let protocol = mutationProtocolResponse(context, err)
        if (protocol) return protocol
        let msg = err instanceof ValidationError ? err.message : safeActionError(err, 'Unable to update standing rule status.')
        return redirectIndex({ error: msg })
      }
    },

    async addCondition(context) {
      let auth = requireRole(context, [...ADMISSION_RULES_ADMIN_ROLES])
      if (auth instanceof Response) return auth
      let pgrst = getPgrst(context)
      try {
        let standingRuleId = context.params.id
        let fd = (await context.get(FormData)) as FormData
        let conditionType = requireText(fd, 'condition_type', { maxLength: 40 })
        let conditionOperator = optionalText(fd, 'condition_operator', 10) ?? 'eq'
        let conditionValue = requireText(fd, 'condition_value', { maxLength: 200 })
        let conditionGroup = optionalInteger(fd, 'condition_group', { min: 1, max: 99, defaultValue: 1 })
        let reason = requireText(fd, 'reason', { maxLength: 500 })

        let id = await pgrst.rpc('class_admission_standing_rule_condition_create', {
          p_standing_rule_id: standingRuleId,
          p_condition_type: conditionType,
          p_condition_operator: conditionOperator,
          p_condition_value: conditionValue,
          p_condition_group: conditionGroup,
          p_reason: reason,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json(
            { id, message: 'Added ship applicability condition.' },
            { status: 201, headers: { 'Cache-Control': 'no-store' } },
          )
        }
        return redirectIndex({ message: 'Added ship applicability condition.' })
      } catch (err) {
        let protocol = mutationProtocolResponse(context, err)
        if (protocol) return protocol
        let msg = err instanceof ValidationError ? err.message : safeActionError(err, 'Unable to add ship condition.')
        return redirectIndex({ error: msg })
      }
    },

    async deleteCondition(context) {
      let auth = requireRole(context, [...ADMISSION_RULES_ADMIN_ROLES])
      if (auth instanceof Response) return auth
      let pgrst = getPgrst(context)
      try {
        let condId = parseIntOrNull(context.params.condId)
        if (!condId || condId < 1) {
          throw new ValidationError({ condId: 'Invalid condition ID.' })
        }
        let fd = (await context.get(FormData)) as FormData
        let reason = requireText(fd, 'reason', { maxLength: 500 })

        await pgrst.rpc('class_admission_standing_rule_condition_delete', {
          p_id: condId,
          p_reason: reason,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json(
            { id: condId, message: 'Removed ship applicability condition.' },
            { status: 200, headers: { 'Cache-Control': 'no-store' } },
          )
        }
        return redirectIndex({ message: 'Removed ship applicability condition.' })
      } catch (err) {
        let protocol = mutationProtocolResponse(context, err)
        if (protocol) return protocol
        let msg = err instanceof ValidationError ? err.message : safeActionError(err, 'Unable to remove ship condition.')
        return redirectIndex({ error: msg })
      }
    },
  },
})
