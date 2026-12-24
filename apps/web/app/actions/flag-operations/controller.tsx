import { runMutation } from '../../lib/command.ts'
import { parseEnumParam } from '../../lib/parse/tab.ts'
import { softLoadValue } from '../../lib/load.ts'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../routes.ts'
import { parseIntOrNull } from '../utils.ts'
import { getPgrst, render, requireRole } from '../context.ts'
import { isJsonOrProblemRequest, mutationProtocolResponse, safeActionError } from '../errors.ts'
import { optionalText, requireText, ValidationError } from '../validation.ts'
import { FlagOperationsPage, type FlagOperationsTab } from './pages/index.tsx'

const FLAG_OPERATIONS_ROLES = ['int_compliance', 'int_manager', 'int_sysadmin'] as const

const FLAG_OPS_TABS: readonly FlagOperationsTab[] = ['case-auth', 'external-certs']

function redirectTab(
  tab: FlagOperationsTab,
  params: { message?: string; error?: string; flag?: string },
): Response {
  let qs = new URLSearchParams({ tab })
  if (params.flag) qs.set('flag', params.flag)
  if (params.message) qs.set('message', params.message)
  if (params.error) qs.set('error', params.error)
  return redirect(`${routes.flagOperations.index.href()}?${qs.toString()}`, 303)
}

const runFlagOpsMutation = (
  context: Parameters<typeof getPgrst>[0],
  tab: FlagOperationsTab,
  successMessage: string,
  fn: () => Promise<unknown>,
  nav?: { flag?: string },
) =>
  runMutation({
    context,
    successMessage,
    failureMessage: 'Unable to complete flag operations action.',
    fn,
    redirectOnSuccess: () => redirectTab(tab, { message: successMessage, ...nav }),
    redirectOnError: (error) => redirectTab(tab, { error, ...nav }),
  })

export default createController(routes.flagOperations, {
  actions: {
    async index(context) {
      requireRole(context, FLAG_OPERATIONS_ROLES)
      let url = context.url ?? new URL(context.request.url)
      let activeTab = parseEnumParam(url.searchParams.get('tab'), FLAG_OPS_TABS, 'case-auth')
      let selectedFlag = (url.searchParams.get('flag') || '').trim().toUpperCase()
      let message = url.searchParams.get('message') ?? undefined
      let error = url.searchParams.get('error') ?? undefined

      let client = getPgrst(context)
      let degradedLabels: string[] = []
      let [flags, certTypes, surveyCatalog, planTypes, ships, caseAuthorizations, externalAdminCerts] =
        await Promise.all([
          softLoadValue(context, 'flags', () => client.select('flags', { order: 'code.asc' }), [], degradedLabels),
          softLoadValue(context, 'certificate_types', () => client.select('certificate_types', { order: 'code.asc' }), [], degradedLabels),
          softLoadValue(context, 'survey_audit_catalog', () => client
            .select('survey_audit_catalog', { is_statutory: 'eq.true', order: 'certificate_type_code.asc,code.asc' }), [], degradedLabels),
          softLoadValue(context, 'plan_approval_types', () => client
            .select('plan_approval_types', { order: 'category.asc,certificate_type_code.asc,code.asc' }), [], degradedLabels),
          softLoadValue(context, 'ships', () => client
            .select('ships', {
              ...(selectedFlag ? { flag_code: `eq.${selectedFlag}` } : {}),
              order: 'name.asc',
              limit: '200',
            }), [], degradedLabels),
          softLoadValue(context, 'flag_case_authorizations', () => client
            .select('flag_case_authorizations', {
              ...(selectedFlag ? { flag_code: `eq.${selectedFlag}` } : {}),
              order: 'created_at.desc',
            }), [], degradedLabels),
          softLoadValue(context, 'external_admin_certificates', () => client
            .select('external_admin_certificates', {
              ...(selectedFlag ? { flag_code: `eq.${selectedFlag}` } : {}),
              order: 'created_at.desc',
            }), [], degradedLabels),
        ])

      return render(
        context,
        <FlagOperationsPage
          csrf={getCsrfToken(context)}
          activeTab={activeTab}
          selectedFlag={selectedFlag}
          message={message}
          error={error}
          flags={flags || []}
          certTypes={certTypes || []}
          surveyCatalog={surveyCatalog || []}
          planTypes={planTypes || []}
          ships={ships || []}
          caseAuthorizations={caseAuthorizations || []}
          externalAdminCerts={externalAdminCerts || []}
          degradedLabels={degradedLabels}
        />,
      )
    },

    async caseAuthCreate(context) {
      requireRole(context, FLAG_OPERATIONS_ROLES)
      let form = (await context.get(FormData)) as FormData
      let flag = optionalText(form, 'flag')?.toUpperCase() ?? undefined
      return runFlagOpsMutation(
        context,
        'case-auth',
        'Case-by-case flag authorization draft created.',
        async () => {
          let scope = requireText(form, 'auth_scope') as 'certificate' | 'survey' | 'plan'
          let certCode = optionalText(form, 'cert_code') ?? null
          let surveyCatalogId = parseIntOrNull(optionalText(form, 'survey_catalog_id') ?? null)
          let planTypeCode = optionalText(form, 'plan_type_code') ?? null

          if (scope === 'certificate' && !certCode) {
            throw new ValidationError({ cert_code: 'Select a Certificate Type for certificate scope.' })
          }
          if (scope === 'survey' && surveyCatalogId === null) {
            throw new ValidationError({ survey_catalog_id: 'Select a Survey Catalog item for survey scope.' })
          }
          if (scope === 'plan' && !planTypeCode) {
            throw new ValidationError({ plan_type_code: 'Select a Plan Approval Type for plan scope.' })
          }

          let client = getPgrst(context)
          return client.rpc('flag_case_authorization_create', {
            p_ship_id: requireText(form, 'ship_id'),
            p_auth_scope: scope,
            p_reference_no: requireText(form, 'reference_no'),
            p_cert_code: scope === 'certificate' ? certCode : null,
            p_survey_catalog_id: scope === 'survey' ? surveyCatalogId : null,
            p_plan_type_code: scope === 'plan' ? planTypeCode : null,
            p_operation_code: scope === 'certificate' ? optionalText(form, 'operation_code') ?? null : null,
            p_max_validity_months: parseIntOrNull(optionalText(form, 'max_validity_months') ?? null),
            p_conditions_text: optionalText(form, 'conditions_text') ?? null,
          })
        },
        { flag },
      )
    },

    async caseAuthSubmit(context) {
      requireRole(context, FLAG_OPERATIONS_ROLES)
      let form = (await context.get(FormData)) as FormData
      let flag = optionalText(form, 'flag')?.toUpperCase() ?? undefined
      return runFlagOpsMutation(
        context,
        'case-auth',
        'Case-by-case authorization submitted for approval.',
        async () => {
          let client = getPgrst(context)
          return client.rpc('flag_case_authorization_submit', { p_id: requireText(form, 'id') })
        },
        { flag },
      )
    },

    async caseAuthApprove(context) {
      requireRole(context, FLAG_OPERATIONS_ROLES)
      let form = (await context.get(FormData)) as FormData
      let flag = optionalText(form, 'flag')?.toUpperCase() ?? undefined
      return runFlagOpsMutation(
        context,
        'case-auth',
        'Case-by-case authorization approved and activated.',
        async () => {
          let client = getPgrst(context)
          return client.rpc('flag_case_authorization_approve', { p_id: requireText(form, 'id') })
        },
        { flag },
      )
    },

    async externalAdminSubmit(context) {
      requireRole(context, FLAG_OPERATIONS_ROLES)
      let form = (await context.get(FormData)) as FormData
      let flag = optionalText(form, 'flag')?.toUpperCase() ?? undefined
      return runFlagOpsMutation(
        context,
        'external-certs',
        'Submitted survey recommendation to Flag Administration.',
        async () => {
          let client = getPgrst(context)
          return client.rpc('external_admin_certificate_submit', {
            p_id: requireText(form, 'id'),
            p_submission_reference: requireText(form, 'submission_reference'),
            p_notes: optionalText(form, 'notes') ?? null,
          })
        },
        { flag },
      )
    },

    async externalAdminRecord(context) {
      requireRole(context, FLAG_OPERATIONS_ROLES)
      let form = (await context.get(FormData)) as FormData
      let flag = optionalText(form, 'flag')?.toUpperCase() ?? undefined
      return runFlagOpsMutation(
        context,
        'external-certs',
        'Flag Administration certificate issuance recorded.',
        async () => {
          let client = getPgrst(context)
          return client.rpc('external_admin_certificate_record_issuance', {
            p_id: requireText(form, 'id'),
            p_admin_certificate_no: requireText(form, 'admin_certificate_no'),
            p_admin_issue_date: requireText(form, 'admin_issue_date'),
            p_admin_expiry_date: optionalText(form, 'admin_expiry_date') ?? null,
            p_notes: optionalText(form, 'notes') ?? null,
          })
        },
        { flag },
      )
    },
  },
})
