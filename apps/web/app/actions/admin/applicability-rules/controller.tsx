import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { parseIntOrNull } from '../../utils.ts'
import { getPgrst, render, requireRole } from '../../context.ts'
import { isJsonOrProblemRequest, mutationProtocolResponse, safeActionError } from '../../errors.ts'
import { optionalText, requireText, ValidationError } from '../../validation.ts'
import { ApplicabilityRulesAdminPage } from './pages/index.tsx'

const APPLICABILITY_ADMIN_ROLES = ['int_compliance', 'int_manager', 'int_sysadmin'] as const

function redirectIndex(params: { cert?: string | null; message?: string; error?: string }): Response {
  let qs = new URLSearchParams()
  if (params.cert) qs.set('cert', params.cert)
  if (params.message) qs.set('message', params.message)
  if (params.error) qs.set('error', params.error)
  let query = qs.toString()
  return redirect(
    query
      ? `${routes.admin.applicabilityRules.index.href()}?${query}`
      : routes.admin.applicabilityRules.index.href(),
    303,
  )
}

export const adminApplicabilityRulesController = createController(routes.admin.applicabilityRules, {
  actions: {
    async index(context) {
      let auth = requireRole(context, [...APPLICABILITY_ADMIN_ROLES])
      if (auth instanceof Response) return auth
      let pgrst = getPgrst(context)
      let url = new URL(context.request.url)
      let selectedCertCode = url.searchParams.get('cert')?.trim().toUpperCase() || null
      let message = url.searchParams.get('message')
      let error = url.searchParams.get('error')

      let [certificateTypes, rules] = await Promise.all([
        pgrst.select('certificate_types', { order: 'code.asc' }),
        pgrst.select('certificate_type_applicability_conditions', {
          order: 'certificate_type_code.asc,condition_group.asc,id.asc',
        }),
      ])

      return render(
        context,
        <ApplicabilityRulesAdminPage
          role={auth.activeRole}
          csrfToken={getCsrfToken(context)}
          certificateTypes={certificateTypes}
          rules={rules}
          selectedCertCode={selectedCertCode}
          message={message}
          error={error}
        />,
      )
    },

    async create(context) {
      let auth = requireRole(context, [...APPLICABILITY_ADMIN_ROLES])
      if (auth instanceof Response) return auth
      let pgrst = getPgrst(context)
      let certCode: string | null = null
      try {
        let fd = (await context.get(FormData)) as FormData
        certCode = requireText(fd, 'certificate_type_code', { maxLength: 10 }).toUpperCase()
        let conditionType = requireText(fd, 'condition_type', { maxLength: 40 })
        let conditionOperator = requireText(fd, 'condition_operator', { maxLength: 10 }) as 'eq' | 'neq' | 'in' | 'not_in'
        let conditionValue = requireText(fd, 'condition_value', { maxLength: 200 })
        let conditionGroup = parseIntOrNull(String(fd.get('condition_group') ?? '1')) ?? 1
        let clauseReference = optionalText(fd, 'clause_reference', 120)
        let reason = requireText(fd, 'reason', { maxLength: 500 })

        let id = await pgrst.rpc('certificate_applicability_rule_create', {
          p_certificate_type_code: certCode,
          p_condition_type: conditionType,
          p_condition_operator: conditionOperator,
          p_condition_value: conditionValue,
          p_condition_group: conditionGroup,
          p_clause_reference: clauseReference,
          p_reason: reason,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json(
            { id, message: `Added applicability condition for ${certCode}.` },
            { status: 200, headers: { 'Cache-Control': 'no-store' } },
          )
        }
        return redirectIndex({ cert: certCode, message: `Added applicability condition for ${certCode}.` })
      } catch (err) {
        let protocol = mutationProtocolResponse(context, err)
        if (protocol) return protocol
        let msg = err instanceof ValidationError ? err.message : safeActionError(err, 'Unable to create applicability rule.')
        return redirectIndex({ cert: certCode, error: msg })
      }
    },

    async delete(context) {
      let auth = requireRole(context, [...APPLICABILITY_ADMIN_ROLES])
      if (auth instanceof Response) return auth
      let pgrst = getPgrst(context)
      let certFilter: string | null = null
      try {
        let fd = (await context.get(FormData)) as FormData
        let id = parseIntOrNull(String(fd.get('id') ?? ''))
        if (!id) throw new ValidationError({ id: 'Rule ID is required.' })
        certFilter = optionalText(fd, 'cert', 10)?.toUpperCase() ?? null
        let reason = requireText(fd, 'reason', { maxLength: 500 })

        await pgrst.rpc('certificate_applicability_rule_delete', {
          p_id: id,
          p_reason: reason,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json(
            { id, message: `Deleted applicability condition #${id}.` },
            { status: 200, headers: { 'Cache-Control': 'no-store' } },
          )
        }
        return redirectIndex({ cert: certFilter, message: `Deleted applicability condition #${id}.` })
      } catch (err) {
        let protocol = mutationProtocolResponse(context, err)
        if (protocol) return protocol
        let msg = err instanceof ValidationError ? err.message : safeActionError(err, 'Unable to delete applicability rule.')
        return redirectIndex({ cert: certFilter, error: msg })
      }
    },
  },
})
