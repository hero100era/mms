import { softLoadValue } from '../../lib/load.ts'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../routes.ts'
import { buildCertificatePdfResponse } from '../../certificates/certificate-pdf-http.ts'
import { type AnyRequestContext,
  forbiddenResponse,
  getPgrst,
  render,
  requireAuth, notFoundResponse , requireRole } from '../context.ts'
import { classifyActionError, isJsonOrProblemRequest, mutationProtocolResponse, safeActionError, actionStatusFor } from '../errors.ts'
import { parseUuidOrNull } from '../utils.ts'
import {
  optionalText,
  optionalUuid,
  requireUuid,
  requireBoundedReason,
  requireEnum,
  requireText,
  validateIsoDate,
  validateOptionalIsoDate,
  validatePagination,
  ValidationError,
} from '../validation.ts'
import { loadShipDetail, loadShipDetailViewData, loadShipRegistrationLookups, loadShipsList } from './loaders.ts'
import { ShipDetailPage } from './pages/detail.tsx'
import { ShipsListPage } from './pages/list.tsx'
import { ShipRegisterPage } from './pages/register.tsx'
import { PARTY_ROLE_LABELS } from './presenters.ts'
import { FLEET_MANAGER_ROLE_SET as FLEET_MANAGER_ROLES, SURVEY_REQUEST_ROLE_SET as SURVEY_REQUEST_ROLES } from '../roles.ts'
import type { ShipDetailView, ShipPartyAffiliationInput, ShipRegisterFormValues } from './types.ts'
import {
  createShip,
  setShipClassificationSociety,
  setShipResponsibleOffice,
  type ShipClassificationSocietyField,
} from './mutations.ts'
import { logError } from '../../logger.ts'

const ALLOWED_PARTY_ROLES = new Set(Object.keys(PARTY_ROLE_LABELS))
const CLASSIFICATION_SOCIETY_FIELDS = [
  'classed_by',
  'previous_society',
  'dual_class',
] as const satisfies readonly ShipClassificationSocietyField[]

const NOTATION_OPERATOR_ROLES = new Set([
  'int_surveyor',
  'int_coordinator',
  'int_manager',
  'int_compliance',
])

const SHIP_NOTICE_MESSAGES: Record<string, string> = {
  registered: 'Vessel registered in fleet database.',
  responsible_office_updated: 'Vessel responsible office updated.',
  classification_society_updated: 'Vessel classification society updated.',
  notation_requested: 'Class notation requested and awaiting independent assignment approval.',
  notation_assigned: 'Class notation assigned and active on vessel.',
  notation_suspended: 'Class notation suspended.',
  notation_reinstated: 'Class notation reinstated.',
  notation_withdrawn: 'Class notation withdrawn.',
  notation_cancelled: 'Requested class notation cancelled.',
  notation_amended: 'Class notation parameters amended.',
  notation_converted: 'Class notation converted and superseded.',
  notation_bulk_transferred: 'Transfer of Class notations requested.',
  particulars_updated: 'Vessel statutory particulars updated.',
  applicability_created: 'Regulatory applicability evaluation created.',
  applicability_submitted: 'Applicability assessment submitted for 4-eyes review.',
  applicability_approved: 'Applicability assessment approved by 4-eyes review.',
  applicability_activated: 'Approved applicability activated into survey cycles and schedule.',
  admission_created: 'Class admission / transfer assessment created.',
  admission_submitted: 'Class admission scope submitted for 4-eyes review.',
  admission_approved: 'Class admission scope approved by 4-eyes review',
  admission_req_updated: 'Class admission requirement status updated.',
  admission_pushed: 'Approved class admission scope pushed to survey request.',
  admission_decided: 'Class admission decision recorded.',
}

const SHIP_ERROR_MESSAGES: Record<string, string> = {
  action_failed: 'Unable to complete the requested vessel action.',
}

const NOTATION_DOMAIN_ERRORS: Array<[string, string]> = [
  ['four_eyes_violation', 'Four-eyes separation of duties: you cannot assign a notation that you requested yourself.'],
  ['workflow_conflict', 'This notation was updated by another user. Refresh the page and try again.'],
  ['missing_notation_qualification', 'You do not hold the active surveyor qualification required to approve this notation.'],
  ['notation_incompatible', 'This notation is incompatible with an active or requested notation already on the vessel.'],
  ['notation_missing_prerequisite', 'A required prerequisite notation must be active or requested on the vessel first.'],
  ['notation_duplicate_active', 'This notation is already active, requested, or suspended on the vessel.'],
  ['notation_group_max_exceeded', 'Adding this notation would exceed the maximum allowed notations for its group.'],
  ['notation_ship_type_not_allowed', 'This notation is not applicable to the vessel type.'],
  ['notation_has_dependents', 'Cannot withdraw this notation while another active notation depends on it.'],
  ['notation_param_required', 'A required notation parameter value is missing.'],
  ['notation_param_invalid', 'One or more notation parameter values do not match the allowed type, range, or format.'],
  ['invalid_notation_transition', 'This lifecycle transition is not permitted from the notation current state.'],
  ['invalid_reason_code', 'The selected reason code is not valid for this lifecycle action.'],
  ['notation_not_found', 'Class notation not found or inactive.'],
  ['ship_notation_not_found', 'Ship class notation record not found.'],
]

function mapNotationDomainError(err: unknown, fallbackMessage: string): string {
  if (err instanceof ValidationError) {
    return Object.values(err.fields)[0] ?? err.message
  }
  let raw = typeof (err as { message?: unknown })?.message === 'string'
    ? (err as { message: string }).message
    : ''
  for (let [token, message] of NOTATION_DOMAIN_ERRORS) {
    if (raw.includes(token)) return message
  }
  return safeActionError(err, fallbackMessage)
}

function parseParameterValuesFromForm(formData: FormData): Record<string, string> | null {
  let rawJson = optionalText(formData, 'parameter_values_json', 2000)
  if (rawJson) {
    try {
      let parsed = JSON.parse(rawJson)
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
        let out: Record<string, string> = {}
        for (let [k, v] of Object.entries(parsed)) {
          if (v != null && String(v).trim() !== '') {
            out[k.trim()] = String(v).trim()
          }
        }
        return Object.keys(out).length > 0 ? out : null
      }
    } catch {
      throw new ValidationError({ parameter_values_json: 'Parameter values must be valid JSON object.' })
    }
  }
  let params: Record<string, string> = {}
  for (let [key, value] of formData.entries()) {
    if (key.startsWith('param_') && typeof value === 'string') {
      let paramKey = key.slice('param_'.length).trim()
      let val = value.trim()
      if (paramKey && val) {
        params[paramKey] = val
      }
    }
  }
  return Object.keys(params).length > 0 ? params : null
}

function requirePositiveInt(formData: FormData, field: string, label: string): number {
  let raw = requireText(formData, field, { maxLength: 20 })
  let n = Number(raw)
  if (!Number.isInteger(n) || n <= 0) {
    throw new ValidationError({ [field]: `${label} must be a valid positive integer.` })
  }
  return n
}

function extractRawPartyAffiliations(formData: FormData): ShipPartyAffiliationInput[] {
  let orgEntries = formData.getAll('party_org_id')
  let roleEntries = formData.getAll('party_role')
  let count = Math.max(orgEntries.length, roleEntries.length)
  let raw: ShipPartyAffiliationInput[] = []
  for (let i = 0; i < count; i++) {
    let rawOrg = orgEntries[i]
    let rawRole = roleEntries[i]
    let orgVal = typeof rawOrg === 'string' ? rawOrg.trim() : ''
    let roleVal = typeof rawRole === 'string' ? rawRole.trim() : 'registered_owner'
    raw.push({
      org_id: orgVal.slice(0, 64),
      party_role: (roleVal || 'registered_owner').slice(0, 40),
    })
  }
  return raw
}

function validatePartyAffiliations(raw: ShipPartyAffiliationInput[]): ShipPartyAffiliationInput[] {
  let parsed: ShipPartyAffiliationInput[] = []
  let seen = new Set<string>()
  for (let item of raw) {
    if (!item.org_id) continue
    let orgUuid = parseUuidOrNull(item.org_id)
    if (!orgUuid) {
      throw new ValidationError({ parties: 'Each selected client organization must be valid.' })
    }
    if (!ALLOWED_PARTY_ROLES.has(item.party_role)) {
      throw new ValidationError({ parties: 'Invalid organization party role.' })
    }
    let key = `${orgUuid}:${item.party_role}`
    if (seen.has(key)) {
      throw new ValidationError({ parties: 'Each organization and role pair may only be added once.' })
    }
    seen.add(key)
    parsed.push({ org_id: orgUuid, party_role: item.party_role })
  }
  return parsed
}

async function handleScheduleMutationError(
  context: AnyRequestContext,
  client: ReturnType<typeof getPgrst>,
  shipId: string,
  activeRole: string,
  userId: string,
  err: unknown,
  fallbackMessage: string,
): Promise<Response> {
  logError('ship_mutation_failed', err, { shipId })
  let protocolResponse = mutationProtocolResponse(context, err, {
    privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
  })
  if (protocolResponse) return protocolResponse
  let status = actionStatusFor(err)
  let errMsg = mapNotationDomainError(err, fallbackMessage)
  let detail = await loadShipDetail(client, shipId)
  if (!detail) {
    return new Response('Not Found', { status: 404, headers: { 'Cache-Control': 'no-store' } })
  }
  let {
    permissions,
    officeUnits,
    classificationSocieties,
    notationCatalog,
    notationParameters,
    notationReasons,
  } = await loadShipDetailViewData(client, detail.ship, activeRole)
  return render(
    context,
    <ShipDetailPage
      activeView="status"
      role={activeRole}
      currentUserId={userId}
      csrf={getCsrfToken(context as unknown as Parameters<typeof getCsrfToken>[0])}
      canSetResponsibleOffice={permissions.canSetResponsibleOffice}
      canSetClassificationSociety={permissions.canSetClassificationSociety}
      canRequestSurvey={SURVEY_REQUEST_ROLES.has(activeRole)}
      canRequestNotation={permissions.canRequestNotation}
      canAssignNotation={permissions.canAssignNotation}
      canSuspendNotation={permissions.canSuspendNotation}
      canReinstateNotation={permissions.canReinstateNotation}
      canWithdrawNotation={permissions.canWithdrawNotation}
      ship={detail.ship}
      composedClassString={detail.composedClassString ?? detail.ship.composed_class_string ?? null}
      parties={detail.parties}
      notations={detail.notations}
      notationAdvisories={detail.notationAdvisories ?? []}
      notationEvents={detail.notationEvents ?? []}
      notationCatalog={notationCatalog}
      notationParameters={notationParameters}
      notationReasons={notationReasons}
      certificates={detail.certificates}
      surveyAudits={detail.surveyAudits}
      findings={detail.findings}
      cmsItems={[]}
      breakdownSummary={detail.breakdownSummary ?? null}
      espAdvisories={detail.espAdvisories ?? []}
      surveyRequests={detail.surveyRequests}
      officeUnits={officeUnits}
      classificationSocieties={classificationSocieties}
      error={errMsg}
    />,
    { status },
  )
}

const ALLOWED_STATUS_FILTERS = new Set([
  'all',
  'in_service',
  'laid_up',
  'under_construction',
  'decommissioned',
])

function wantsJsonPayload(request?: Request | null): boolean {
  if (!request) return false
  let accept = request.headers.get('accept') ?? ''
  return accept.includes('application/json') && !accept.includes('text/html')
}


type ControllerType = ReturnType<typeof createController<typeof routes.ships>>
type ActionMap = Parameters<typeof createController<typeof routes.ships>>[1]['actions']

export const commandsPartA: Pick<ActionMap, 'setResponsibleOffice' | 'setClassificationSociety' | 'notationRequest' | 'notationAssign' | 'notationSuspend' | 'notationReinstate' | 'notationWithdraw' | 'notationCancel' | 'notationAmend' | 'notationConvert' | 'notationBulkTransfer' | 'syncRetroactiveRequirements'> = {
    async setResponsibleOffice(context) {
      let auth = requireAuth(context)
      if (!FLEET_MANAGER_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized operational staff can update vessel responsible office')
      }

      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let officeUnitId = optionalUuid(formData, 'responsible_office_unit_id')
        let reason = requireBoundedReason(formData, 'reason', 5, 200)

        await setShipResponsibleOffice(client, id, officeUnitId, reason)

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?notice=responsible_office_updated`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to update vessel responsible office.',
        )
      }
    },

    async setClassificationSociety(context) {
      let auth = requireAuth(context)
      if (!FLEET_MANAGER_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized operational staff can update vessel classification societies')
      }

      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let field = requireEnum(formData, 'field', CLASSIFICATION_SOCIETY_FIELDS)
        let societyCode = optionalText(formData, 'society_code', 20)?.toUpperCase() ?? null
        let reason = requireBoundedReason(formData, 'reason', 5, 200)

        await setShipClassificationSociety(client, id, field, societyCode, reason)

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?notice=classification_society_updated`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to update vessel classification society.',
        )
      }
    },

    async notationRequest(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can request class notations')
      }
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let notationId = requirePositiveInt(formData, 'notation_id', 'Class notation')
        let parameterValues = parseParameterValuesFromForm(formData)
        let effectiveDate = validateOptionalIsoDate(optionalText(formData, 'effective_date', 20), 'effective_date')
        let expiryDate = validateOptionalIsoDate(optionalText(formData, 'expiry_date', 20), 'expiry_date')
        let surveyRequestId = optionalUuid(formData, 'survey_request_id')
        let remarks = optionalText(formData, 'remarks', 500)
        let rawDisplayOrder = optionalText(formData, 'display_order', 10)
        let displayOrder = rawDisplayOrder ? Number(rawDisplayOrder) : 0

        let createdId = await client.rpc('ship_notation_request', {
          p_ship_id: id,
          p_notation_id: notationId,
          p_parameter_values: parameterValues,
          p_effective_date: effectiveDate,
          p_expiry_date: expiryDate,
          p_display_order: Number.isInteger(displayOrder) ? displayOrder : 0,
          p_survey_request_id: surveyRequestId,
          p_remarks: remarks,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: createdId }, { status: 201, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_requested#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to request class notation.',
        )
      }
    },

    async notationAssign(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can assign class notations')
      }
      let id = parseUuidOrNull(context.params.id)
      let notationId = parseUuidOrNull(context.params.notationId)
      if (!id || !notationId) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let rowVersion = requirePositiveInt(formData, 'expected_row_version', 'Row version')
        let assignedDate = validateOptionalIsoDate(optionalText(formData, 'assigned_date', 20), 'assigned_date')
        let effectiveDate = validateOptionalIsoDate(optionalText(formData, 'effective_date', 20), 'effective_date')
        let approvalReference = optionalText(formData, 'approval_reference', 100)
        let jobId = optionalUuid(formData, 'job_id')
        let remarks = optionalText(formData, 'remarks', 500)

        await client.rpc('ship_notation_assign', {
          p_ship_class_notation_id: notationId,
          p_expected_row_version: rowVersion,
          p_assigned_date: assignedDate,
          p_effective_date: effectiveDate,
          p_approval_reference: approvalReference,
          p_job_id: jobId,
          p_remarks: remarks,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_assigned#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to assign class notation.',
        )
      }
    },

    async notationSuspend(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can suspend class notations')
      }
      let id = parseUuidOrNull(context.params.id)
      let notationId = parseUuidOrNull(context.params.notationId)
      if (!id || !notationId) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let rowVersion = requirePositiveInt(formData, 'expected_row_version', 'Row version')
        let reasonCode = requireText(formData, 'reason_code', { maxLength: 60 })
        let reasonText = optionalText(formData, 'reason_text', 500)
        let effectiveDate = validateOptionalIsoDate(optionalText(formData, 'effective_date', 20), 'effective_date')
        let findingId = optionalUuid(formData, 'finding_id')
        let internalNote = optionalText(formData, 'internal_note', 500)

        await client.rpc('ship_notation_suspend', {
          p_ship_class_notation_id: notationId,
          p_expected_row_version: rowVersion,
          p_reason_code: reasonCode,
          p_reason_text: reasonText,
          p_effective_date: effectiveDate,
          p_finding_id: findingId,
          p_internal_note: internalNote,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_suspended#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to suspend class notation.',
        )
      }
    },

    async notationReinstate(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can reinstate class notations')
      }
      let id = parseUuidOrNull(context.params.id)
      let notationId = parseUuidOrNull(context.params.notationId)
      if (!id || !notationId) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let rowVersion = requirePositiveInt(formData, 'expected_row_version', 'Row version')
        let reasonCode = requireText(formData, 'reason_code', { maxLength: 60 })
        let reasonText = optionalText(formData, 'reason_text', 500)
        let effectiveDate = validateOptionalIsoDate(optionalText(formData, 'effective_date', 20), 'effective_date')
        let approvalReference = optionalText(formData, 'approval_reference', 100)
        let jobId = optionalUuid(formData, 'job_id')
        let internalNote = optionalText(formData, 'internal_note', 500)

        await client.rpc('ship_notation_reinstate', {
          p_ship_class_notation_id: notationId,
          p_expected_row_version: rowVersion,
          p_reason_code: reasonCode,
          p_reason_text: reasonText,
          p_effective_date: effectiveDate,
          p_approval_reference: approvalReference,
          p_job_id: jobId,
          p_internal_note: internalNote,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_reinstated#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to reinstate class notation.',
        )
      }
    },

    async notationWithdraw(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can withdraw class notations')
      }
      let id = parseUuidOrNull(context.params.id)
      let notationId = parseUuidOrNull(context.params.notationId)
      if (!id || !notationId) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let rowVersion = requirePositiveInt(formData, 'expected_row_version', 'Row version')
        let reasonCode = requireText(formData, 'reason_code', { maxLength: 60 })
        let reasonText = optionalText(formData, 'reason_text', 500)
        let effectiveDate = validateOptionalIsoDate(optionalText(formData, 'effective_date', 20), 'effective_date')
        let internalNote = optionalText(formData, 'internal_note', 500)

        await client.rpc('ship_notation_withdraw', {
          p_ship_class_notation_id: notationId,
          p_expected_row_version: rowVersion,
          p_reason_code: reasonCode,
          p_reason_text: reasonText,
          p_effective_date: effectiveDate,
          p_internal_note: internalNote,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_withdrawn#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to withdraw class notation.',
        )
      }
    },

    async notationCancel(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can cancel requested class notations')
      }
      let id = parseUuidOrNull(context.params.id)
      let notationId = parseUuidOrNull(context.params.notationId)
      if (!id || !notationId) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let rowVersion = requirePositiveInt(formData, 'expected_row_version', 'Row version')
        let reasonCode = requireText(formData, 'reason_code', { maxLength: 60 })
        let reasonText = optionalText(formData, 'reason_text', 500)
        let internalNote = optionalText(formData, 'internal_note', 500)

        await client.rpc('ship_notation_cancel', {
          p_ship_class_notation_id: notationId,
          p_expected_row_version: rowVersion,
          p_reason_code: reasonCode,
          p_reason_text: reasonText,
          p_internal_note: internalNote,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_cancelled#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to cancel requested class notation.',
        )
      }
    },

    async notationAmend(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can amend class notation parameters')
      }
      let id = parseUuidOrNull(context.params.id)
      let notationId = parseUuidOrNull(context.params.notationId)
      if (!id || !notationId) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let rowVersion = requirePositiveInt(formData, 'expected_row_version', 'Row version')
        let parameterValues = parseParameterValuesFromForm(formData) ?? {}
        let reasonCode = requireText(formData, 'reason_code', { maxLength: 60 })
        let reasonText = optionalText(formData, 'reason_text', 500)
        let effectiveDate = validateOptionalIsoDate(optionalText(formData, 'effective_date', 20), 'effective_date')
        let internalNote = optionalText(formData, 'internal_note', 500)

        await client.rpc('ship_notation_amend_parameters', {
          p_ship_class_notation_id: notationId,
          p_expected_row_version: rowVersion,
          p_parameter_values: parameterValues,
          p_reason_code: reasonCode,
          p_reason_text: reasonText,
          p_effective_date: effectiveDate,
          p_internal_note: internalNote,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_amended#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to amend class notation parameters.',
        )
      }
    },

    async notationConvert(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can convert class notations')
      }
      let id = parseUuidOrNull(context.params.id)
      let notationId = parseUuidOrNull(context.params.notationId)
      if (!id || !notationId) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let rowVersion = requirePositiveInt(formData, 'expected_row_version', 'Row version')
        let targetNotationId = requirePositiveInt(formData, 'target_notation_id', 'Target notation')
        let parameterValues = parseParameterValuesFromForm(formData)
        let reasonCode = optionalText(formData, 'reason_code', 60) ?? 'SUPERSEDED_BY_RULE'
        let reasonText = optionalText(formData, 'reason_text', 500)
        let effectiveDate = validateOptionalIsoDate(optionalText(formData, 'effective_date', 20), 'effective_date')
        let approvalReference = optionalText(formData, 'approval_reference', 100)

        let newId = await client.rpc('ship_notation_convert', {
          p_ship_class_notation_id: notationId,
          p_expected_row_version: rowVersion,
          p_target_notation_id: targetNotationId,
          p_parameter_values: parameterValues,
          p_reason_code: reasonCode,
          p_reason_text: reasonText,
          p_effective_date: effectiveDate,
          p_approval_reference: approvalReference,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: newId }, { status: 201, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_converted#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to convert class notation.',
        )
      }
    },

    async notationBulkTransfer(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can execute Transfer of Class bulk notation requests')
      }
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let rawIds = formData.getAll('notation_ids')
        let items: Array<{ notation_id: number; parameter_values?: Record<string, string> | null; display_order?: number; remarks?: string | null }> = []
        let rawItemsJson = optionalText(formData, 'items_json', 8000)
        if (rawItemsJson) {
          let parsed = JSON.parse(rawItemsJson)
          if (!Array.isArray(parsed) || parsed.length === 0) {
            throw new ValidationError({ items_json: 'Select at least one class notation for Transfer of Class.' })
          }
          items = parsed
        } else {
          for (let [idx, rawVal] of rawIds.entries()) {
            let n = Number(String(rawVal).trim())
            if (Number.isInteger(n) && n > 0) {
              items.push({ notation_id: n, display_order: idx + 1 })
            }
          }
        }
        if (items.length === 0) {
          throw new ValidationError({ notation_ids: 'Select at least one class notation for Transfer of Class.' })
        }
        let surveyRequestId = optionalUuid(formData, 'survey_request_id')
        let remarks = optionalText(formData, 'remarks', 500) ?? 'Transfer of Class bulk request'

        let result = await client.rpc('ship_notation_bulk_transfer', {
          p_ship_id: id,
          p_items: items,
          p_survey_request_id: surveyRequestId,
          p_remarks: remarks,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json(result, { status: 201, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_bulk_transferred#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to complete Transfer of Class bulk notation request.',
        )
      }
    },

    async syncRetroactiveRequirements(context) {
      let auth = requireRole(context, ['int_compliance', 'int_manager', 'int_coordinator', 'int_surveyor', 'int_sysadmin'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let summary = await client.rpc('ship_retroactive_requirements_sync', { p_ship_id: id })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json(summary, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=retroactive&notice=rr_synced#ship-retroactive-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to re-evaluate retroactive requirements.',
        )
      }
    },

}
