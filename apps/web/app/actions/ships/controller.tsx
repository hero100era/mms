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
import type { ShipPartyAffiliationInput, ShipRegisterFormValues } from './types.ts'
import {
  createShip,
  createShipCertificate,
  createShipSurveyAudit,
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
  certificate_added: 'Certificate added to vessel.',
  survey_audit_added: 'Survey & audit schedule item added.',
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
  applicability_submitted: 'Applicability assessment submitted for HO approval.',
  applicability_approved: 'Applicability assessment approved by HO.',
  applicability_activated: 'Approved applicability activated into survey cycles and schedule.',
  admission_created: 'Class admission / transfer assessment created.',
  admission_submitted: 'Class admission scope submitted for HO approval.',
  admission_approved: 'Class admission scope approved by HO.',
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
    lookups,
    officeUnits,
    classificationSocieties,
    notationCatalog,
    notationParameters,
    notationReasons,
  } = await loadShipDetailViewData(client, detail.ship, activeRole)
  return render(
    context,
    <ShipDetailPage
      role={activeRole}
      currentUserId={userId}
      csrf={getCsrfToken(context as any)}
      canSetResponsibleOffice={permissions.canSetResponsibleOffice}
      canSetClassificationSociety={permissions.canSetClassificationSociety}
      canAddCertificate={permissions.canAddCertificate}
      canAddSurveyAudit={permissions.canAddSurveyAudit}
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
      breakdownSummary={detail.breakdownSummary ?? null}
      espAdvisories={detail.espAdvisories ?? []}
      surveyRequests={detail.surveyRequests}
      lookups={lookups}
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

export default createController(routes.ships, {
  actions: {
    async certificatePdf(context) {
      let auth = requireRole(context, [
        'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
        'int_manager', 'int_compliance', 'int_sysadmin', 'ext_user',
      ])
      if (auth instanceof Response) return auth
      let certId = parseUuidOrNull(context.params.certificateId)
      if (!certId) throw notFoundResponse(context)
      let client = getPgrst(context)
      let origin = new URL(context.request.url).origin
      return buildCertificatePdfResponse(client, origin, { certificateId: certId })
    },
    async index(context) {
      let auth = requireAuth(context)
      let client = getPgrst(context)

      let url = context.url ?? new URL(context.request.url)
      let q = (url.searchParams.get('q') ?? '').trim().slice(0, 100)
      let notation = (url.searchParams.get('notation') ?? '').trim().slice(0, 80)
      let rawStatus = url.searchParams.get('status') ?? 'all'
      let status = ALLOWED_STATUS_FILTERS.has(rawStatus) ? rawStatus : 'all'
      let rawType = (url.searchParams.get('type_iacs') ?? 'all').trim()
      let typeIacs = /^[a-z0-9_]{1,20}$/i.test(rawType) ? rawType : 'all'

      let { limit, offset } = validatePagination(
        url.searchParams.get('limit'),
        url.searchParams.get('offset'),
      )
      let filters = { q, notation, status, typeIacs, limit, offset }
      let { ships, availableTypes, suspensionCandidates } = await loadShipsList(client, filters, auth.activeRole)

      if (wantsJsonPayload(context.request)) {
        return Response.json(
          { ships, filters, availableTypes, suspensionCandidates },
          { headers: { 'Cache-Control': 'no-store' } },
        )
      }

      return render(
        context,
        <ShipsListPage
          role={auth.activeRole}
          ships={ships}
          filters={filters}
          availableTypes={availableTypes}
          suspensionCandidates={suspensionCandidates}
        />,
      )
    },

    async new(context) {
      let auth = requireAuth(context)
      if (!FLEET_MANAGER_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized operational staff can register vessels')
      }

      let client = getPgrst(context)
      let lookups = await loadShipRegistrationLookups(client)
      return render(
        context,
        <ShipRegisterPage
          csrf={getCsrfToken(context)}
          lookups={lookups}
        />,
      )
    },

    async create(context) {
      let auth = requireAuth(context)
      if (!FLEET_MANAGER_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized operational staff can register vessels')
      }

      let client = getPgrst(context)
      let values: ShipRegisterFormValues = {}
      try {
        let formData = (await context.get(FormData)) as FormData
        let rawText = (field: string, fallback = '') => {
          let v = formData.get(field)
          return typeof v === 'string' ? v.trim() : fallback
        }
        let optDecimal = (
          field: string,
          label: string,
          options?: { positive?: boolean },
        ): number | null => {
          let raw = rawText(field)
          if (!raw) return null
          let parsed = Number(raw)
          let minOk = options?.positive ? parsed > 0 : parsed >= 0
          if (!Number.isFinite(parsed) || !minOk || parsed > 9_999_999.99) {
            throw new ValidationError({
              [field]: options?.positive
                ? `${label} must be greater than 0.`
                : `${label} must be a valid non-negative number.`,
            })
          }
          return parsed
        }
        let optInt = (
          field: string,
          label: string,
          options: { min: number; max?: number; errorMessage?: string },
        ): number | null => {
          let raw = rawText(field)
          if (!raw) return null
          let parsed = Number(raw)
          let outOfMax = options.max !== undefined && parsed > options.max
          if (!Number.isInteger(parsed) || parsed < options.min || outOfMax) {
            throw new ValidationError({
              [field]: options.errorMessage ?? `${label} must be an integer >= ${options.min}.`,
            })
          }
          return parsed
        }
        let optBoundedText = (field: string, label: string, maxLength: number): string => {
          let raw = rawText(field)
          if (raw.length > maxLength) {
            throw new ValidationError({ [field]: `${label} cannot exceed ${maxLength} characters.` })
          }
          return raw
        }

        let rawParties = extractRawPartyAffiliations(formData)
        values = {
          name: rawText('name'),
          imo_number: rawText('imo_number'),
          previous_names: rawText('previous_names'),
          flag_code: rawText('flag_code', 'PA') || 'PA',
          type_iacs: rawText('type_iacs', 'BC') || 'BC',
          type_mms: rawText('type_mms', 'OC') || 'OC',
          type_other: rawText('type_other'),
          status: rawText('status', 'in_service') || 'in_service',
          administration_type: rawText('administration_type', 'C') || 'C',
          previous_society: rawText('previous_society'),
          dual_class: rawText('dual_class'),
          class_status: rawText('class_status'),
          class_entry_date: rawText('class_entry_date'),
          gross_tonnage: rawText('gross_tonnage'),
          net_tons: rawText('net_tons'),
          national_tons: rawText('national_tons'),
          deadweight: rawText('deadweight'),
          light_ship: rawText('light_ship'),
          ballast_capacity: rawText('ballast_capacity'),
          equipment_number: rawText('equipment_number'),
          length: rawText('length'),
          length_oa: rawText('length_oa'),
          length_bp: rawText('length_bp'),
          moulded_breadth: rawText('moulded_breadth'),
          moulded_depth: rawText('moulded_depth'),
          moulded_draft: rawText('moulded_draft'),
          design_draft: rawText('design_draft'),
          build_year: rawText('build_year'),
          build_date: rawText('build_date'),
          contract_date: rawText('contract_date'),
          keel_laid_date: rawText('keel_laid_date'),
          commissioning_date: rawText('commissioning_date'),
          port_of_registry: rawText('port_of_registry'),
          date_of_registry: rawText('date_of_registry'),
          registry_number: rawText('registry_number'),
          official_number: rawText('official_number'),
          call_sign: rawText('call_sign'),
          signal_letter: rawText('signal_letter'),
          mmsi_number: rawText('mmsi_number'),
          responsible_office_unit_id: rawText('responsible_office_unit_id'),
          parties: rawParties,
        }

        let name = requireText(formData, 'name', { maxLength: 200 })
        let imoNumber = requireText(formData, 'imo_number', { maxLength: 20 })
        if (!/^[0-9]{7}$/.test(imoNumber)) {
          throw new ValidationError({ imo_number: 'IMO number must be exactly 7 digits.' })
        }

        let previousNames = optBoundedText('previous_names', 'Previous names', 500)
        let typeOther = optBoundedText('type_other', 'Other vessel type', 50)
        let portOfRegistry = optBoundedText('port_of_registry', 'Port of registry', 50)
        let registryNumber = optBoundedText('registry_number', 'Registry number', 20)
        let officialNumber = optBoundedText('official_number', 'Official number', 10)
        let callSign = optBoundedText('call_sign', 'Call sign', 10)
        let signalLetter = optBoundedText('signal_letter', 'Signal letter', 10)
        let mmsiNumber = optBoundedText('mmsi_number', 'MMSI number', 10)

        let dateOfRegistry = validateOptionalIsoDate(optionalText(formData, 'date_of_registry', 20), 'date_of_registry')
        let classEntryDate = validateOptionalIsoDate(optionalText(formData, 'class_entry_date', 20), 'class_entry_date')
        let contractDate = validateOptionalIsoDate(optionalText(formData, 'contract_date', 20), 'contract_date')
        let keelLaidDate = validateOptionalIsoDate(optionalText(formData, 'keel_laid_date', 20), 'keel_laid_date')
        let buildDate = validateOptionalIsoDate(optionalText(formData, 'build_date', 20), 'build_date')
        let commissioningDate = validateOptionalIsoDate(
          optionalText(formData, 'commissioning_date', 20),
          'commissioning_date',
        )

        let grossTonnage = optDecimal('gross_tonnage', 'Gross tonnage', { positive: true })
        let netTons = optDecimal('net_tons', 'Net tons')
        let nationalTons = optDecimal('national_tons', 'National tons')
        let deadweight = optInt('deadweight', 'Deadweight', {
          min: 1,
          errorMessage: 'Deadweight must be a positive whole number.',
        })
        let lightShip = optDecimal('light_ship', 'Light ship')
        let ballastCapacity = optDecimal('ballast_capacity', 'Ballast capacity')
        let equipmentNumber = optInt('equipment_number', 'Equipment number', { min: 0 })
        let length = optDecimal('length', 'Length')
        let lengthOa = optDecimal('length_oa', 'Length overall (LOA)')
        let lengthBp = optDecimal('length_bp', 'Length between perpendiculars (LBP)')
        let mouldedBreadth = optDecimal('moulded_breadth', 'Moulded breadth')
        let mouldedDepth = optDecimal('moulded_depth', 'Moulded depth')
        let mouldedDraft = optDecimal('moulded_draft', 'Moulded draft')
        let designDraft = optDecimal('design_draft', 'Design draft')
        let buildYear = optInt('build_year', 'Build year', {
          min: 1900,
          max: 2100,
          errorMessage: 'Build year must be between 1900 and 2100.',
        })

        let responsibleOfficeUnitId = optionalUuid(formData, 'responsible_office_unit_id')
        let parties = validatePartyAffiliations(rawParties)

        let shipId = await createShip(client, {
          imoNumber,
          name,
          previousNames,
          flagCode: values.flag_code!,
          typeIacs: values.type_iacs!,
          typeMms: values.type_mms!,
          typeOther,
          status: values.status!,
          administrationType: values.administration_type!,
          previousSociety: values.previous_society ?? '',
          dualClass: values.dual_class ?? '',
          classStatus: values.class_status ?? '',
          classEntryDate,
          grossTonnage,
          netTons,
          nationalTons,
          deadweight,
          lightShip,
          ballastCapacity,
          equipmentNumber,
          length,
          lengthOa,
          lengthBp,
          mouldedBreadth,
          mouldedDepth,
          mouldedDraft,
          designDraft,
          buildYear,
          buildDate,
          contractDate,
          keelLaidDate,
          commissioningDate,
          portOfRegistry,
          dateOfRegistry,
          registryNumber,
          officialNumber,
          callSign,
          signalLetter,
          mmsiNumber,
          parties,
          responsibleOfficeUnitId,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: shipId }, { status: 201, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id: shipId })}?notice=registered`)
      } catch (err) {
        let protocolResponse = mutationProtocolResponse(context, err, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let kind = classifyActionError(err)
        let status = actionStatusFor(err)
        let rawMsg = typeof (err as { message?: unknown })?.message === 'string'
          ? (err as { message: string }).message
          : ''
        let errMsg =
          err instanceof ValidationError
            ? Object.values(err.fields)[0] ?? err.message
            : rawMsg.includes('duplicate_ship_party')
              ? 'Each organization and role pair may only be added once.'
              : rawMsg.includes('imo_number_already_exists') || kind === 'conflict'
                ? 'A vessel with this IMO number is already registered.'
                : safeActionError(err, 'Unable to register vessel.')
        let lookups = await loadShipRegistrationLookups(client)
        return render(
          context,
          <ShipRegisterPage
            csrf={getCsrfToken(context as any)}
            lookups={lookups}
            error={errMsg}
            values={values}
          />,
          { status },
        )
      }
    },

    async detail(context) {
      let auth = requireAuth(context)

      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let client = getPgrst(context)
      let detail = await loadShipDetail(client, id)
      if (!detail) {
        return notFoundResponse(context, 'Vessel not found')
      }

      if (wantsJsonPayload(context.request)) {
        return Response.json(detail, { headers: { 'Cache-Control': 'no-store' } })
      }

      let {
        permissions,
        lookups,
        officeUnits,
        classificationSocieties,
        notationCatalog,
        notationParameters,
        notationReasons,
      } = await loadShipDetailViewData(client, detail.ship, auth.activeRole)
      let canRequestSurvey = SURVEY_REQUEST_ROLES.has(auth.activeRole)
      let canManageRetroactiveRequirements = ['int_compliance', 'int_manager', 'int_surveyor', 'int_coordinator', 'int_sysadmin'].includes(auth.activeRole)
      let retroactiveRequirements = await client
        .select('ship_retroactive_requirements', {
          ship_id: `eq.${id}`,
          order: 'computed_due_date.asc.nullslast,requirement_code.asc',
        })
        .catch(() => [])
      let canManageApplicability = ['int_surveyor', 'int_coordinator', 'int_manager'].includes(auth.activeRole)
      let canApproveApplicability = ['int_manager', 'int_compliance'].includes(auth.activeRole)
      let canManageAdmission = ['int_surveyor', 'int_coordinator', 'int_manager'].includes(auth.activeRole)
      let canDecideAdmission = ['int_manager', 'int_compliance'].includes(auth.activeRole)
      let [applicabilityAssessments, classAdmissionAssessments] = await Promise.all([
        client
          .select('ship_applicability_assessments', { ship_id: `eq.${id}`, order: 'revision_no.desc' })
          .catch(() => []),
        auth.activeRole === 'ext_user'
          ? Promise.resolve([])
          : client
              .select('class_admission_assessments', { ship_id: `eq.${id}`, order: 'assessment_revision.desc' })
              .catch(() => []),
      ])
      let latestAppId = applicabilityAssessments[0]?.id
      let latestAdmId = classAdmissionAssessments[0]?.id
      let [applicabilityDecisions, classAdmissionRequirements, classAdmissionDecisions] = await Promise.all([
        latestAppId
          ? client
              .select('ship_applicability_decisions', { assessment_id: `eq.${latestAppId}`, order: 'target_code.asc' })
              .catch(() => [])
          : Promise.resolve([]),
        latestAdmId
          ? client
              .select('class_admission_requirements', { assessment_id: `eq.${latestAdmId}`, order: 'blocks_stage.asc,requirement_code.asc' })
              .catch(() => [])
          : Promise.resolve([]),
        latestAdmId
          ? client
              .select('class_admission_decisions', { assessment_id: `eq.${latestAdmId}`, order: 'approved_at.desc' })
              .catch(() => [])
          : Promise.resolve([]),
      ])
      let url = context.url ?? new URL(context.request.url)
      let notice = url.searchParams.get('notice')
      let errorCode = url.searchParams.get('error')
      let message =
        notice && Object.hasOwn(SHIP_NOTICE_MESSAGES, notice) ? SHIP_NOTICE_MESSAGES[notice] : undefined
      let error =
        errorCode && Object.hasOwn(SHIP_ERROR_MESSAGES, errorCode) ? SHIP_ERROR_MESSAGES[errorCode] : undefined

      return render(
        context,
        <ShipDetailPage
          role={auth.activeRole}
          currentUserId={auth.userId}
          csrf={getCsrfToken(context)}
          canSetResponsibleOffice={permissions.canSetResponsibleOffice}
          canSetClassificationSociety={permissions.canSetClassificationSociety}
          canAddCertificate={permissions.canAddCertificate}
          canAddSurveyAudit={permissions.canAddSurveyAudit}
          canRequestSurvey={canRequestSurvey}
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
          retroactiveRequirements={retroactiveRequirements}
          canManageRetroactiveRequirements={canManageRetroactiveRequirements}
          applicabilityAssessments={applicabilityAssessments}
          applicabilityDecisions={applicabilityDecisions}
          classAdmissionAssessments={classAdmissionAssessments}
          classAdmissionRequirements={classAdmissionRequirements}
          classAdmissionDecisions={classAdmissionDecisions}
          canManageApplicability={canManageApplicability}
          canApproveApplicability={canApproveApplicability}
          canManageAdmission={canManageAdmission}
          canDecideAdmission={canDecideAdmission}
          breakdownSummary={detail.breakdownSummary ?? null}
          espAdvisories={detail.espAdvisories ?? []}
          surveyRequests={detail.surveyRequests}
          lookups={lookups}
          officeUnits={officeUnits}
          classificationSocieties={classificationSocieties}
          message={message}
          error={error}
        />,
      )
    },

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

    async addCertificate(context) {
      let auth = requireAuth(context)
      if (!FLEET_MANAGER_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized operational staff can add vessel certificates')
      }

      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let certCode = requireText(formData, 'cert_code', { maxLength: 20 })
        let issueDate = validateIsoDate(requireText(formData, 'issue_date', { maxLength: 20 }), 'issue_date')
        let issuingSocietyCode = optionalText(formData, 'issuing_society_code', 20) ?? 'CCS'
        let status = optionalText(formData, 'status', 10) ?? 'V'
        let validityType = optionalText(formData, 'validity_type', 10) ?? 'F'
        let category = optionalText(formData, 'category', 10) ?? 'IC'
        let internalCategory = optionalText(formData, 'internal_category', 10) ?? 'ST'
        let expiryDate = validateOptionalIsoDate(optionalText(formData, 'expiry_date', 20), 'expiry_date')
        let extendedDate = validateOptionalIsoDate(optionalText(formData, 'extended_date', 20), 'extended_date')
        let description = optionalText(formData, 'description', 500)
        let remarks = optionalText(formData, 'remarks', 1000)

        let certId = await createShipCertificate(client, {
          shipId: id,
          certCode,
          issueDate,
          issuingSocietyCode,
          status,
          validityType,
          category,
          internalCategory,
          expiryDate,
          extendedDate,
          description,
          remarks,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: certId }, { status: 201, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?notice=certificate_added`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to add certificate to vessel.',
        )
      }
    },

    async addSurveyAudit(context) {
      let auth = requireAuth(context)
      if (!FLEET_MANAGER_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(
          context,
          'Only authorized operational staff can add survey & audit schedule items',
        )
      }

      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let lastHeldDate = validateOptionalIsoDate(optionalText(formData, 'last_held_date', 20), 'last_held_date')
        let placeHeld = requireText(formData, 'place_held', { maxLength: 200 })
        let certificateId = optionalUuid(formData, 'certificate_id')
        let rawCatalogId = optionalText(formData, 'survey_catalog_id', 20)
        let surveyCatalogId: number | null = null
        if (rawCatalogId) {
          let parsed = Number(rawCatalogId)
          if (!Number.isInteger(parsed) || parsed <= 0) {
            throw new ValidationError({ survey_catalog_id: 'Invalid survey catalog item' })
          }
          surveyCatalogId = parsed
        }
        let description = optionalText(formData, 'description', 500)
        if (!surveyCatalogId && !description) {
          throw new ValidationError({
            description: 'Select a catalog item or enter a schedule description',
          })
        }
        let scheduleStatus = optionalText(formData, 'schedule_status', 10)
        let annivRaw = optionalText(formData, 'anniversary_index', 4)
        let anniversaryIndex = annivRaw ? Number.parseInt(annivRaw, 10) : null

        let saId = await createShipSurveyAudit(client, {
          shipId: id,
          lastHeldDate,
          placeHeld,
          certificateId,
          surveyCatalogId,
          description,
          scheduleStatus,
          anniversaryIndex: Number.isFinite(anniversaryIndex) ? anniversaryIndex : null,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: saId }, { status: 201, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?notice=survey_audit_added`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to add survey & audit schedule item.',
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
        return redirect(`${routes.ships.detail.href({ id })}?notice=notation_requested#ship-notations-heading`)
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
        return redirect(`${routes.ships.detail.href({ id })}?notice=notation_assigned#ship-notations-heading`)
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
        return redirect(`${routes.ships.detail.href({ id })}?notice=notation_suspended#ship-notations-heading`)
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
        return redirect(`${routes.ships.detail.href({ id })}?notice=notation_reinstated#ship-notations-heading`)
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
        return redirect(`${routes.ships.detail.href({ id })}?notice=notation_withdrawn#ship-notations-heading`)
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
        return redirect(`${routes.ships.detail.href({ id })}?notice=notation_cancelled#ship-notations-heading`)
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
        return redirect(`${routes.ships.detail.href({ id })}?notice=notation_amended#ship-notations-heading`)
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
        return redirect(`${routes.ships.detail.href({ id })}?notice=notation_converted#ship-notations-heading`)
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
        return redirect(`${routes.ships.detail.href({ id })}?notice=notation_bulk_transferred#ship-notations-heading`)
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
        return redirect(`${routes.ships.detail.href({ id })}?notice=rr_synced#ship-retroactive-heading`)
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

    async setRetroactiveRequirementStatus(context) {
      let auth = requireRole(context, ['int_compliance', 'int_manager', 'int_surveyor', 'int_sysadmin'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let shipReqId = requireUuid(formData, 'ship_req_id')
        let status = requireText(formData, 'status')
        if (status !== 'applicable' && status !== 'not_applicable_verified' && status !== 'exempted') {
          throw new ValidationError({ status: 'Invalid retroactive requirement status.' })
        }
        let reason = requireText(formData, 'reason', { minLength: 5 })
        let exemptionDocId = optionalUuid(formData, 'exemption_document_id')
        let updatedId = await client.rpc('ship_retroactive_requirement_set_status', {
          p_ship_req_id: shipReqId,
          p_status: status,
          p_reason: reason,
          p_exemption_document_id: exemptionDocId,
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: updatedId }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?notice=rr_status_updated#ship-retroactive-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to update retroactive requirement status.',
        )
      }
    },

    async updateParticulars(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let expectedRowVersion = Number(requireText(fd, 'expected_row_version'))
        let reason = requireText(fd, 'reason', { minLength: 3 })
        let optNum = (k: string) => {
          let raw = String(fd.get(k) ?? '').trim()
          return raw ? Number(raw) : null
        }
        let optBool = (k: string) => {
          let raw = String(fd.get(k) ?? '').trim()
          return raw === 'true' ? true : raw === 'false' ? false : null
        }
        let deliveryDate = String(fd.get('delivery_date') ?? '').trim() || null
        await client.rpc('ship_update_particulars', {
          p_ship_id: id,
          p_expected_row_version: expectedRowVersion,
          p_reason: reason,
          p_delivery_date: deliveryDate,
          p_gross_tonnage: optNum('gross_tonnage'),
          p_length: optNum('length'),
          p_max_passengers: optNum('max_passengers'),
          p_certified_persons_count: optNum('certified_persons_count'),
          p_propulsion_power_kw: optNum('propulsion_power_kw'),
          p_is_international_voyage: optBool('is_international_voyage'),
          p_is_commercial: optBool('is_commercial'),
          p_has_ballast_water_tanks: optBool('has_ballast_water_tanks'),
        })
        return redirect(`${routes.ships.detail.href({ id })}?notice=particulars_updated#ship-particulars-update-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to update vessel particulars.')
      }
    },

    async applicabilityCreate(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let ctxName = String(fd.get('context') ?? 'registration').trim() || 'registration'
        await client.rpc('ship_applicability_create', { p_ship_id: id, p_context: ctxName })
        return redirect(`${routes.ships.detail.href({ id })}?notice=applicability_created#ship-applicability-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to evaluate applicability.')
      }
    },

    async applicabilitySubmit(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let assessmentId = parseUuidOrNull(context.params.assessmentId)
      if (!id || !assessmentId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let expectedVersion = Number(requireText(fd, 'expected_version'))
        await client.rpc('ship_applicability_submit', { p_assessment_id: assessmentId, p_expected_version: expectedVersion })
        return redirect(`${routes.ships.detail.href({ id })}?notice=applicability_submitted#ship-applicability-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to submit applicability assessment.')
      }
    },

    async applicabilityApprove(context) {
      let auth = requireRole(context, ['int_manager', 'int_compliance'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let assessmentId = parseUuidOrNull(context.params.assessmentId)
      if (!id || !assessmentId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let expectedVersion = Number(requireText(fd, 'expected_version'))
        await client.rpc('ship_applicability_approve', { p_assessment_id: assessmentId, p_expected_version: expectedVersion })
        return redirect(`${routes.ships.detail.href({ id })}?notice=applicability_approved#ship-applicability-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to approve applicability assessment.')
      }
    },

    async applicabilityActivate(context) {
      let auth = requireRole(context, ['int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let assessmentId = parseUuidOrNull(context.params.assessmentId)
      if (!id || !assessmentId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let idempotencyKey = requireText(fd, 'idempotency_key')
        await client.rpc('ship_applicability_activate', { p_assessment_id: assessmentId, p_idempotency_key: idempotencyKey })
        return redirect(`${routes.ships.detail.href({ id })}?notice=applicability_activated#ship-applicability-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to activate applicability.')
      }
    },

    async admissionCreate(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let previousSociety = String(fd.get('previous_society') ?? '').trim() || null
        let previousClassStatus = String(fd.get('previous_class_status') ?? 'active').trim() || 'active'
        let withdrawnDate = String(fd.get('previous_class_withdrawn_date') ?? '').trim() || null
        let alteredSinceWithdrawal = String(fd.get('altered_since_withdrawal') ?? 'false') === 'true'
        let statusSource = String(fd.get('status_source') ?? 'losing_society').trim()
        let hasOverdue = String(fd.get('has_overdue_surveys_or_cocs') ?? 'false') === 'true'
        let proposedFlag = String(fd.get('proposed_flag_code') ?? '').trim().toUpperCase() || null
        let inputs: Record<string, unknown> = {
          previous_society: previousSociety,
          previous_class_status: previousClassStatus,
          altered_since_withdrawal: alteredSinceWithdrawal,
          status_source: statusSource,
          has_overdue_surveys_or_cocs: hasOverdue,
        }
        if (withdrawnDate) inputs.previous_class_withdrawn_date = withdrawnDate
        if (proposedFlag) inputs.proposed_flag_code = proposedFlag
        await client.rpc('class_admission_create', { p_ship_id: id, p_inputs: inputs })
        return redirect(`${routes.ships.detail.href({ id })}?notice=admission_created#ship-admission-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to create class admission assessment.')
      }
    },

    async admissionSubmit(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let assessmentId = parseUuidOrNull(context.params.assessmentId)
      if (!id || !assessmentId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let expectedVersion = Number(requireText(fd, 'expected_version'))
        await client.rpc('class_admission_submit', { p_assessment_id: assessmentId, p_expected_version: expectedVersion })
        return redirect(`${routes.ships.detail.href({ id })}?notice=admission_submitted#ship-admission-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to submit class admission scope.')
      }
    },

    async admissionApproveScope(context) {
      let auth = requireRole(context, ['int_manager', 'int_compliance'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let assessmentId = parseUuidOrNull(context.params.assessmentId)
      if (!id || !assessmentId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let expectedVersion = Number(requireText(fd, 'expected_version'))
        await client.rpc('class_admission_approve_scope', { p_assessment_id: assessmentId, p_expected_version: expectedVersion })
        return redirect(`${routes.ships.detail.href({ id })}?notice=admission_approved#ship-admission-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to approve class admission scope.')
      }
    },

    async admissionUpdateRequirement(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_coordinator', 'int_manager', 'int_compliance'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let requirementId = parseUuidOrNull(context.params.requirementId)
      if (!id || !requirementId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let status = requireText(fd, 'status')
        let reason = requireText(fd, 'reason', { minLength: 3 })
        await client.rpc('class_admission_update_requirement', {
          p_requirement_id: requirementId,
          p_status: status,
          p_reason: reason,
        })
        return redirect(`${routes.ships.detail.href({ id })}?notice=admission_req_updated#ship-admission-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to update admission requirement.')
      }
    },

    async admissionAddToRequest(context) {
      let auth = requireRole(context, ['int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let assessmentId = parseUuidOrNull(context.params.assessmentId)
      if (!id || !assessmentId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let requestId = requireUuid(fd, 'request_id')
        await client.rpc('class_admission_add_to_request', { p_assessment_id: assessmentId, p_request_id: requestId })
        return redirect(`${routes.ships.detail.href({ id })}?notice=admission_pushed#ship-admission-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to push admission scope to survey request.')
      }
    },

    async admissionDecide(context) {
      let auth = requireRole(context, ['int_manager', 'int_compliance'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let assessmentId = parseUuidOrNull(context.params.assessmentId)
      if (!id || !assessmentId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let decision = requireText(fd, 'decision') as 'issue_interim' | 'withdraw_interim' | 'final_entry' | 'reject' | 'defer'
        let expectedVersion = Number(requireText(fd, 'expected_version'))
        let decisionBasis = requireText(fd, 'decision_basis', { minLength: 3 })
        let effectiveDate = new Date().toISOString().slice(0, 10)
        await client.rpc('class_admission_decide', {
          p_assessment_id: assessmentId,
          p_decision: decision,
          p_effective_date: effectiveDate,
          p_decision_basis: decisionBasis,
          p_expected_version: expectedVersion,
        })
        return redirect(`${routes.ships.detail.href({ id })}?notice=admission_decided#ship-admission-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to record class admission decision.')
      }
    },
  },
})
