import { commands } from './commands.tsx'
import { softLoadValue } from '../../lib/load.ts'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../routes.ts'
import { buildCertificatePdfResponse, issueCertificatePdfResponse } from '../../certificates/certificate-pdf-http.ts'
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

export const ALLOWED_PARTY_ROLES = new Set(Object.keys(PARTY_ROLE_LABELS))
export const CLASSIFICATION_SOCIETY_FIELDS = [
  'classed_by',
  'previous_society',
  'dual_class',
] as const satisfies readonly ShipClassificationSocietyField[]

export const NOTATION_OPERATOR_ROLES = new Set([
  'int_surveyor',
  'int_coordinator',
  'int_manager',
  'int_compliance',
])

export const SHIP_NOTICE_MESSAGES: Record<string, string> = {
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
  applicability_activated: 'Approved regulatory profile activated; periodic obligations synced from active certificates (unissued certificates remain awaiting issuance).',
  admission_created: 'Class admission / transfer assessment created.',
  admission_submitted: 'Class admission scope submitted for 4-eyes review.',
  admission_approved: 'Class admission scope approved by 4-eyes review',
  admission_req_updated: 'Class admission requirement status updated.',
  admission_req_added: 'Custom class admission blocker added.',
  admission_req_removed: 'Custom class admission blocker removed.',
  admission_pushed: 'Approved class admission scope pushed to survey request.',
  admission_request_created: 'TOCA survey request created from approved class admission scope.',
  admission_final_ms_job_created: 'Final Class Entry Manual Support (MS) job registered.',
  admission_decided: 'Class admission decision recorded.',
}

export const SHIP_ERROR_MESSAGES: Record<string, string> = {
  action_failed: 'Unable to complete the requested vessel action.',
}

export const NOTATION_DOMAIN_ERRORS: Array<[string, string]> = [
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

export function mapNotationDomainError(err: unknown, fallbackMessage: string): string {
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

export function parseParameterValuesFromForm(formData: FormData): Record<string, string> | null {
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

export function requirePositiveInt(formData: FormData, field: string, label: string): number {
  let raw = requireText(formData, field, { maxLength: 20 })
  let n = Number(raw)
  if (!Number.isInteger(n) || n <= 0) {
    throw new ValidationError({ [field]: `${label} must be a valid positive integer.` })
  }
  return n
}

export function extractRawPartyAffiliations(formData: FormData): ShipPartyAffiliationInput[] {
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

export function validatePartyAffiliations(raw: ShipPartyAffiliationInput[]): ShipPartyAffiliationInput[] {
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

export async function handleScheduleMutationError(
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

export const ALLOWED_STATUS_FILTERS = new Set([
  'all',
  'in_service',
  'laid_up',
  'under_construction',
  'decommissioned',
])

export function wantsJsonPayload(request?: Request | null): boolean {
  if (!request) return false
  let accept = request.headers.get('accept') ?? ''
  return accept.includes('application/json') && !accept.includes('text/html')
}
