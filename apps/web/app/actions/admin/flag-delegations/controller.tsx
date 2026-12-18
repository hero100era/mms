import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { parseIntOrNull } from '../../utils.ts'
import { getPgrst, render, requireRole } from '../../context.ts'
import { isJsonOrProblemRequest, mutationProtocolResponse, safeActionError } from '../../errors.ts'
import { optionalText, requireText, ValidationError } from '../../validation.ts'
import {
  FlagDelegationsAdminPage,
  type FlagDelegationAdminTab,
  type MatrixGridTab,
} from './pages/index.tsx'

const FLAG_DELEGATION_ADMIN_ROLES = ['int_compliance', 'int_manager', 'int_sysadmin'] as const

function parseTab(raw: string | null): FlagDelegationAdminTab {
  if (
    raw === 'case-auth' ||
    raw === 'external-certs' ||
    raw === 'preview' ||
    raw === 'conventions'
  ) {
    return raw
  }
  return 'matrix'
}

function parseGrid(raw: string | null): MatrixGridTab {
  if (raw === 'surveys' || raw === 'plans') return raw
  return 'certificates'
}

function redirectTab(
  tab: FlagDelegationAdminTab,
  params: { message?: string; error?: string; flag?: string; instrument_id?: string; grid?: MatrixGridTab },
): Response {
  let qs = new URLSearchParams({ tab })
  if (params.grid) qs.set('grid', params.grid)
  if (params.flag) qs.set('flag', params.flag)
  if (params.instrument_id) qs.set('instrument_id', params.instrument_id)
  if (params.message) qs.set('message', params.message)
  if (params.error) qs.set('error', params.error)
  return redirect(`${routes.admin.flagDelegations.index.href()}?${qs.toString()}`, 303)
}

function parseOptionalNumber(raw: FormDataEntryValue | null): number | null {
  if (typeof raw !== 'string') return null
  let trimmed = raw.trim()
  if (!trimmed) return null
  let n = Number(trimmed)
  return Number.isFinite(n) ? n : null
}

async function handleMutation(
  context: Parameters<typeof getPgrst>[0],
  tab: FlagDelegationAdminTab,
  successMessage: string,
  fn: () => Promise<unknown>,
  nav?: { flag?: string; instrument_id?: string; grid?: MatrixGridTab },
): Promise<Response> {
  try {
    let data = await fn()
    if (isJsonOrProblemRequest(context.request)) {
      return Response.json(
        { id: data, message: successMessage },
        { status: 200, headers: { 'Cache-Control': 'no-store' } },
      )
    }
    return redirectTab(tab, { message: successMessage, ...nav })
  } catch (err) {
    let protocol = mutationProtocolResponse(context, err)
    if (protocol) return protocol
    let msg =
      err instanceof ValidationError
        ? err.message
        : safeActionError(err, 'Unable to complete flag delegation action.')
    return redirectTab(tab, { error: msg, ...nav })
  }
}

export default createController(routes.admin.flagDelegations, {
  actions: {
    async index(context) {
      let auth = requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let url = context.url ?? new URL(context.request.url)
      let activeTab = parseTab(url.searchParams.get('tab'))
      let activeGrid = parseGrid(url.searchParams.get('grid'))
      let message = url.searchParams.get('message') ?? undefined
      let error = url.searchParams.get('error') ?? undefined
      let selectedFlag = (url.searchParams.get('flag') || url.searchParams.get('filter_flag') || '')
        .trim()
        .toUpperCase()
      let requestedInstrumentId = url.searchParams.get('instrument_id')?.trim() || ''

      let previewScope = (url.searchParams.get('preview_scope')?.trim() || 'certificate') as
        | 'certificate'
        | 'survey'
        | 'plan'
      let previewShipId = url.searchParams.get('ship_id')?.trim() || ''
      let previewCertCode = url.searchParams.get('cert_code')?.trim() || ''
      let previewOperation = url.searchParams.get('operation_code')?.trim() || 'full_term'
      let previewSurveyId = parseIntOrNull(url.searchParams.get('survey_catalog_id'))
      let previewPlanCode = url.searchParams.get('plan_type_code')?.trim() || ''

      let client = getPgrst(context)
      let [
        flags,
        conventions,
        certTypes,
        outcomes,
        surveyCatalog,
        planTypes,
        ships,
        instruments,
        caseAuthorizations,
        externalAdminCerts,
        evaluations,
      ] = await Promise.all([
        client.select('flags', { order: 'code.asc' }).catch(() => []),
        client.select('maritime_conventions', { order: 'code.asc' }).catch(() => []),
        client.select('certificate_types', { order: 'code.asc' }).catch(() => []),
        client.select('certificate_document_outcomes', { order: 'code.asc' }).catch(() => []),
        client
          .select('survey_audit_catalog', { is_statutory: 'eq.true', order: 'certificate_type_code.asc,code.asc' })
          .catch(() => []),
        client.select('plan_approval_types', { order: 'category.asc,certificate_type_code.asc,code.asc' }).catch(() => []),
        client.select('ships', { order: 'name.asc', limit: '200' }).catch(() => []),
        client
          .select('ro_delegation_instruments', {
            ...(selectedFlag ? { flag_code: `eq.${selectedFlag}` } : {}),
            order: 'flag_code.asc,version_no.desc,created_at.desc',
          })
          .catch(() => []),
        client.select('flag_case_authorizations', { order: 'created_at.desc' }).catch(() => []),
        client.select('external_admin_certificates', { order: 'created_at.desc' }).catch(() => []),
        client.select('flag_authorization_evaluations', { order: 'evaluated_at.desc', limit: '50' }).catch(() => []),
      ])

      let allInstruments = instruments || []
      let selectedInstrument =
        (requestedInstrumentId ? allInstruments.find((i) => i.id === requestedInstrumentId) : null) ||
        allInstruments.find((i) => i.status === 'draft') ||
        allInstruments.find((i) => i.status === 'active') ||
        allInstruments[0] ||
        null

      let effectiveFlag = selectedFlag || selectedInstrument?.flag_code || ''

      let [certMatrices, surveyMatrices, planMatrices, applicabilities] = await Promise.all([
        selectedInstrument
          ? client
              .select('flag_cert_matrices', {
                instrument_id: `eq.${selectedInstrument.id}`,
                order: 'cert_code.asc',
              })
              .catch(() => [])
          : Promise.resolve([]),
        selectedInstrument
          ? client
              .select('flag_survey_matrices', {
                instrument_id: `eq.${selectedInstrument.id}`,
                order: 'survey_catalog_code.asc',
              })
              .catch(() => [])
          : Promise.resolve([]),
        selectedInstrument
          ? client
              .select('flag_plan_matrices', {
                instrument_id: `eq.${selectedInstrument.id}`,
                order: 'plan_type_code.asc',
              })
              .catch(() => [])
          : Promise.resolve([]),
        client
          .select('flag_convention_applicabilities', {
            ...(effectiveFlag ? { flag_code: `eq.${effectiveFlag}` } : { limit: '250' }),
            order: 'flag_code.asc,convention_code.asc,version_no.desc',
          })
          .catch(() => []),
      ])

      let previewResult = null
      if (previewShipId) {
        try {
          if (previewScope === 'certificate' && previewCertCode) {
            previewResult = await client.rpc('certificate_issuance_route_preview', {
              p_ship_id: previewShipId,
              p_cert_code: previewCertCode,
              p_operation_code: previewOperation,
            })
          } else if (previewScope === 'survey' && previewSurveyId !== null) {
            previewResult = await client.rpc('survey_authorization_preview', {
              p_ship_id: previewShipId,
              p_survey_catalog_id: previewSurveyId,
            })
          } else if (previewScope === 'plan' && previewPlanCode) {
            previewResult = await client.rpc('plan_authorization_preview', {
              p_ship_id: previewShipId,
              p_plan_type_code: previewPlanCode,
            })
          }
        } catch (err) {
          error = safeActionError(err, 'Unable to preview flag authorization.')
        }
      }

      return render(
        context,
        <FlagDelegationsAdminPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          activeTab={activeTab}
          activeGrid={activeGrid}
          message={message}
          error={error}
          flags={flags || []}
          conventions={conventions || []}
          certTypes={certTypes || []}
          outcomes={outcomes || []}
          surveyCatalog={surveyCatalog || []}
          planTypes={planTypes || []}
          ships={ships || []}
          applicabilities={applicabilities || []}
          instruments={allInstruments}
          selectedFlag={effectiveFlag}
          selectedInstrument={selectedInstrument}
          certMatrices={certMatrices || []}
          surveyMatrices={surveyMatrices || []}
          planMatrices={planMatrices || []}
          caseAuthorizations={caseAuthorizations || []}
          externalAdminCerts={externalAdminCerts || []}
          evaluations={evaluations || []}
          previewScope={previewScope}
          previewShipId={previewShipId}
          previewCertCode={previewCertCode}
          previewOperation={previewOperation}
          previewSurveyId={previewSurveyId}
          previewPlanCode={previewPlanCode}
          previewResult={previewResult}
        />,
      )
    },

    async instrumentCreate(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let flagCode = optionalText(form, 'flag_code')?.toUpperCase() ?? undefined
      return handleMutation(
        context,
        'matrix',
        'Flag RO Agreement draft created. Populate the 3 matrices below, then submit for approval.',
        async () => {
          let client = getPgrst(context)
          return client.rpc('ro_delegation_instrument_create', {
            p_flag_code: requireText(form, 'flag_code').toUpperCase(),
            p_instrument_type: optionalText(form, 'instrument_type') ?? 'ro_agreement',
            p_reference_no: requireText(form, 'reference_no'),
            p_title: requireText(form, 'title'),
            p_signed_date: optionalText(form, 'signed_date') ?? null,
            p_contact_name: optionalText(form, 'contact_name') ?? null,
            p_contact_email: optionalText(form, 'contact_email') ?? null,
            p_supersedes_id: optionalText(form, 'supersedes_id') ?? null,
          })
        },
        { flag: flagCode },
      )
    },

    async instrumentSubmit(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let id = optionalText(form, 'id') ?? undefined
      let flag = optionalText(form, 'flag') ?? undefined
      return handleMutation(
        context,
        'matrix',
        'Flag RO Agreement and all 3 matrices submitted for four-eyes approval.',
        async () => {
          let client = getPgrst(context)
          return client.rpc('ro_delegation_instrument_submit', { p_id: requireText(form, 'id') })
        },
        { flag, instrument_id: id },
      )
    },

    async instrumentApprove(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let id = optionalText(form, 'id') ?? undefined
      let flag = optionalText(form, 'flag') ?? undefined
      return handleMutation(
        context,
        'matrix',
        'Flag RO Agreement approved and activated.',
        async () => {
          let client = getPgrst(context)
          return client.rpc('ro_delegation_instrument_approve', { p_id: requireText(form, 'id') })
        },
        { flag, instrument_id: id },
      )
    },

    async instrumentSuspend(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let id = optionalText(form, 'id') ?? undefined
      let flag = optionalText(form, 'flag') ?? undefined
      return handleMutation(
        context,
        'matrix',
        'Flag RO Agreement suspended.',
        async () => {
          let client = getPgrst(context)
          return client.rpc('ro_delegation_instrument_suspend', {
            p_id: requireText(form, 'id'),
            p_reason: requireText(form, 'reason'),
          })
        },
        { flag, instrument_id: id },
      )
    },

    async certMatrixSave(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let instrumentId = requireText(form, 'instrument_id')
      let flag = optionalText(form, 'flag') ?? undefined
      return handleMutation(
        context,
        'matrix',
        'Certificates authorization matrix saved.',
        async () => {
          let certCodes = form.getAll('cert_code').map((v) => String(v).trim()).filter(Boolean)
          if (certCodes.length === 0) {
            throw new ValidationError({ cert_code: 'No certificate rows submitted.' })
          }
          let rows = certCodes.map((code) => ({
            cert_code: code,
            document_outcome_code: String(form.get(`outcome__${code}`) || 'CONVENTION_CERT'),
            full_term_auth: String(form.get(`full_term__${code}`) || 'none'),
            short_term_auth: String(form.get(`short_term__${code}`) || 'none'),
            conditional_auth: String(form.get(`conditional__${code}`) || 'none'),
            endorse_auth: String(form.get(`endorse__${code}`) || 'none'),
            extend_auth: String(form.get(`extend__${code}`) || 'none'),
            exemption_auth: String(form.get(`exemption__${code}`) || 'none'),
            max_validity_months: parseIntOrNull(form.get(`max_validity__${code}`)?.toString() ?? null),
            min_gt: parseOptionalNumber(form.get(`min_gt__${code}`)),
            max_gt: parseOptionalNumber(form.get(`max_gt__${code}`)),
            notes: optionalText(form, `notes__${code}`) ?? null,
          }))
          let client = getPgrst(context)
          return client.rpc('flag_cert_matrix_save_batch', {
            p_instrument_id: instrumentId,
            p_rows: rows,
          })
        },
        { flag, instrument_id: instrumentId, grid: 'certificates' },
      )
    },

    async surveyMatrixSave(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let instrumentId = requireText(form, 'instrument_id')
      let flag = optionalText(form, 'flag') ?? undefined
      return handleMutation(
        context,
        'matrix',
        'Surveys & Audits authorization matrix saved.',
        async () => {
          let ids = form
            .getAll('survey_catalog_id')
            .map((v) => Number(String(v).trim()))
            .filter((n) => Number.isInteger(n) && n > 0)
          if (ids.length === 0) {
            throw new ValidationError({ survey_catalog_id: 'No survey catalog rows submitted.' })
          }
          let rows = ids.map((id) => ({
            survey_catalog_id: id,
            auth_level: String(form.get(`survey_auth__${id}`) || 'none'),
            notes: optionalText(form, `survey_notes__${id}`) ?? null,
          }))
          let client = getPgrst(context)
          return client.rpc('flag_survey_matrix_save_batch', {
            p_instrument_id: instrumentId,
            p_rows: rows,
          })
        },
        { flag, instrument_id: instrumentId, grid: 'surveys' },
      )
    },

    async planMatrixSave(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let instrumentId = requireText(form, 'instrument_id')
      let flag = optionalText(form, 'flag') ?? undefined
      return handleMutation(
        context,
        'matrix',
        'Drawings & Plan Approval matrix saved.',
        async () => {
          let codes = form.getAll('plan_type_code').map((v) => String(v).trim()).filter(Boolean)
          if (codes.length === 0) {
            throw new ValidationError({ plan_type_code: 'No plan approval rows submitted.' })
          }
          let rows = codes.map((code) => ({
            plan_type_code: code,
            auth_level: String(form.get(`plan_auth__${code}`) || 'none'),
            notes: optionalText(form, `plan_notes__${code}`) ?? null,
          }))
          let client = getPgrst(context)
          return client.rpc('flag_plan_matrix_save_batch', {
            p_instrument_id: instrumentId,
            p_rows: rows,
          })
        },
        { flag, instrument_id: instrumentId, grid: 'plans' },
      )
    },

    async nationalCertAdd(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let instrumentId = requireText(form, 'instrument_id')
      let flag = optionalText(form, 'flag') ?? undefined
      return handleMutation(
        context,
        'matrix',
        'Flag-specific national certificate added to matrix.',
        async () => {
          let client = getPgrst(context)
          return client.rpc('flag_national_cert_add', {
            p_instrument_id: instrumentId,
            p_cert_code: requireText(form, 'cert_code').toUpperCase(),
            p_description: requireText(form, 'description'),
            p_endorsement_profile: optionalText(form, 'endorsement_profile') ?? 'none',
            p_document_outcome_code: optionalText(form, 'document_outcome_code') ?? 'NATIONAL_CERT',
            p_full_term_auth: optionalText(form, 'full_term_auth') ?? 'none',
            p_short_term_auth: optionalText(form, 'short_term_auth') ?? 'none',
            p_conditional_auth: optionalText(form, 'conditional_auth') ?? 'none',
            p_endorse_auth: optionalText(form, 'endorse_auth') ?? 'none',
            p_extend_auth: optionalText(form, 'extend_auth') ?? 'none',
            p_exemption_auth: optionalText(form, 'exemption_auth') ?? 'none',
            p_max_validity_months: parseIntOrNull(optionalText(form, 'max_validity_months') ?? null),
            p_notes: optionalText(form, 'notes') ?? null,
          })
        },
        { flag, instrument_id: instrumentId, grid: 'certificates' },
      )
    },

    async nationalSurveyAdd(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let instrumentId = requireText(form, 'instrument_id')
      let flag = optionalText(form, 'flag') ?? undefined
      return handleMutation(
        context,
        'matrix',
        'Flag-specific national survey / audit added to matrix.',
        async () => {
          let client = getPgrst(context)
          return client.rpc('flag_national_survey_add', {
            p_instrument_id: instrumentId,
            p_code: requireText(form, 'code').toUpperCase(),
            p_name: requireText(form, 'name'),
            p_item_kind: optionalText(form, 'item_kind') ?? 'survey',
            p_certificate_type_code: optionalText(form, 'certificate_type_code')?.toUpperCase() ?? null,
            p_survey_audit_type_code: optionalText(form, 'survey_audit_type_code') ?? 'I',
            p_auth_level: optionalText(form, 'auth_level') ?? 'full',
            p_description: optionalText(form, 'description') ?? null,
            p_notes: optionalText(form, 'notes') ?? null,
          })
        },
        { flag, instrument_id: instrumentId, grid: 'surveys' },
      )
    },

    async nationalPlanAdd(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let instrumentId = requireText(form, 'instrument_id')
      let flag = optionalText(form, 'flag') ?? undefined
      return handleMutation(
        context,
        'matrix',
        'Flag-specific national drawing / plan added to matrix.',
        async () => {
          let client = getPgrst(context)
          return client.rpc('flag_national_plan_add', {
            p_instrument_id: instrumentId,
            p_code: requireText(form, 'code').toUpperCase(),
            p_name: requireText(form, 'name'),
            p_category: optionalText(form, 'category') ?? 'other',
            p_certificate_type_code: optionalText(form, 'certificate_type_code')?.toUpperCase() ?? null,
            p_auth_level: optionalText(form, 'auth_level') ?? 'full_approval',
            p_description: optionalText(form, 'description') ?? null,
            p_notes: optionalText(form, 'notes') ?? null,
          })
        },
        { flag, instrument_id: instrumentId, grid: 'plans' },
      )
    },

    async caseAuthCreate(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      return handleMutation(context, 'case-auth', 'Case-by-case flag authorization draft created.', async () => {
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
      })
    },

    async caseAuthSubmit(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      return handleMutation(context, 'case-auth', 'Case-by-case authorization submitted for approval.', async () => {
        let client = getPgrst(context)
        return client.rpc('flag_case_authorization_submit', { p_id: requireText(form, 'id') })
      })
    },

    async caseAuthApprove(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      return handleMutation(context, 'case-auth', 'Case-by-case authorization approved and activated.', async () => {
        let client = getPgrst(context)
        return client.rpc('flag_case_authorization_approve', { p_id: requireText(form, 'id') })
      })
    },

    async conventionCreate(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let flag = optionalText(form, 'flag_code')?.toUpperCase() ?? undefined
      return handleMutation(
        context,
        'conventions',
        'Convention applicability draft created.',
        async () => {
          let client = getPgrst(context)
          return client.rpc('flag_convention_applicability_create', {
            p_flag_code: requireText(form, 'flag_code').toUpperCase(),
            p_convention_code: requireText(form, 'convention_code'),
            p_party_status: requireText(form, 'party_status'),
            p_entry_into_force_date: optionalText(form, 'entry_into_force_date') ?? null,
            p_domestic_legislation_ref: optionalText(form, 'domestic_legislation_ref') ?? null,
            p_notes: optionalText(form, 'notes') ?? null,
          })
        },
        { flag },
      )
    },

    async conventionSubmit(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      return handleMutation(context, 'conventions', 'Convention applicability submitted for four-eyes approval.', async () => {
        let client = getPgrst(context)
        return client.rpc('flag_convention_applicability_submit', { p_id: requireText(form, 'id') })
      })
    },

    async conventionApprove(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      return handleMutation(context, 'conventions', 'Convention applicability approved and activated.', async () => {
        let client = getPgrst(context)
        return client.rpc('flag_convention_applicability_approve', { p_id: requireText(form, 'id') })
      })
    },

    async externalAdminSubmit(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      return handleMutation(context, 'external-certs', 'Submitted survey recommendation to Flag Administration.', async () => {
        let client = getPgrst(context)
        return client.rpc('external_admin_certificate_submit', {
          p_id: requireText(form, 'id'),
          p_submission_reference: requireText(form, 'submission_reference'),
          p_notes: optionalText(form, 'notes') ?? null,
        })
      })
    },

    async externalAdminRecord(context) {
      requireRole(context, FLAG_DELEGATION_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      return handleMutation(context, 'external-certs', 'Flag Administration certificate issuance recorded.', async () => {
        let client = getPgrst(context)
        return client.rpc('external_admin_certificate_record_issuance', {
          p_id: requireText(form, 'id'),
          p_admin_certificate_no: requireText(form, 'admin_certificate_no'),
          p_admin_issue_date: requireText(form, 'admin_issue_date'),
          p_admin_expiry_date: optionalText(form, 'admin_expiry_date') ?? null,
          p_notes: optionalText(form, 'notes') ?? null,
        })
      })
    },
  },
})
