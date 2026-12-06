import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../routes.ts'
import { type AnyRequestContext,
  forbiddenResponse,
  getPgrst,
  render,
  requireAuth, notFoundResponse } from '../context.ts'
import { actionProblemResponse, classifyActionError, isJsonOrProblemRequest, mutationProtocolResponse, safeActionError, actionStatusFor } from '../errors.ts'
import { parseUuidOrNull } from '../utils.ts'
import {
  optionalText,
  optionalUuid,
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

const SHIP_NOTICE_MESSAGES: Record<string, string> = {
  registered: 'Vessel registered in fleet database.',
  responsible_office_updated: 'Vessel responsible office updated.',
  classification_society_updated: 'Vessel classification society updated.',
  certificate_added: 'Certificate added to vessel.',
  survey_audit_added: 'Survey & audit schedule item added.',
}

const SHIP_ERROR_MESSAGES: Record<string, string> = {
  action_failed: 'Unable to complete the requested vessel action.',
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
  err: unknown,
  fallbackMessage: string,
): Promise<Response> {
  logError('ship_mutation_failed', err, { shipId })
  let protocolResponse = mutationProtocolResponse(context, err, {
    privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
  })
  if (protocolResponse) return protocolResponse
  let status = actionStatusFor(err)
  let errMsg =
    err instanceof ValidationError
      ? Object.values(err.fields)[0] ?? err.message
      : safeActionError(err, fallbackMessage)
  let detail = await loadShipDetail(client, shipId)
  if (!detail) {
    return new Response('Not Found', { status: 404, headers: { 'Cache-Control': 'no-store' } })
  }
  let { permissions, lookups, officeUnits, classificationSocieties } = await loadShipDetailViewData(
    client,
    detail.ship,
    activeRole,
  )
  return render(
    context,
    <ShipDetailPage
      role={activeRole}
      csrf={getCsrfToken(context as any)}
      canSetResponsibleOffice={permissions.canSetResponsibleOffice}
      canSetClassificationSociety={permissions.canSetClassificationSociety}
      canAddCertificate={permissions.canAddCertificate}
      canAddSurveyAudit={permissions.canAddSurveyAudit}
      canRequestSurvey={SURVEY_REQUEST_ROLES.has(activeRole)}
      ship={detail.ship}
      parties={detail.parties}
      notations={detail.notations}
      certificates={detail.certificates}
      surveyAudits={detail.surveyAudits}
      findings={detail.findings}
      breakdowns={detail.breakdowns}
      breakdownNodes={detail.breakdownNodes}
      breakdownParticulars={detail.breakdownParticulars}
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
    async index(context) {
      let auth = requireAuth(context)
      let client = getPgrst(context)

      let url = context.url ?? new URL(context.request.url)
      let q = (url.searchParams.get('q') ?? '').trim().slice(0, 100)
      let rawStatus = url.searchParams.get('status') ?? 'all'
      let status = ALLOWED_STATUS_FILTERS.has(rawStatus) ? rawStatus : 'all'
      let rawType = (url.searchParams.get('type_iacs') ?? 'all').trim()
      let typeIacs = /^[a-z0-9_]{1,20}$/i.test(rawType) ? rawType : 'all'

      let { limit, offset } = validatePagination(
        url.searchParams.get('limit'),
        url.searchParams.get('offset'),
      )
      let filters = { q, status, typeIacs, limit, offset }
      let { ships, availableTypes } = await loadShipsList(client, filters)

      if (wantsJsonPayload(context.request)) {
        return Response.json(
          { ships, filters, availableTypes },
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

      let { permissions, lookups, officeUnits, classificationSocieties } = await loadShipDetailViewData(
        client,
        detail.ship,
        auth.activeRole,
      )
      let canRequestSurvey = SURVEY_REQUEST_ROLES.has(auth.activeRole)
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
          csrf={getCsrfToken(context)}
          canSetResponsibleOffice={permissions.canSetResponsibleOffice}
          canSetClassificationSociety={permissions.canSetClassificationSociety}
          canAddCertificate={permissions.canAddCertificate}
          canAddSurveyAudit={permissions.canAddSurveyAudit}
          canRequestSurvey={canRequestSurvey}
          ship={detail.ship}
          parties={detail.parties}
          notations={detail.notations}
          certificates={detail.certificates}
          surveyAudits={detail.surveyAudits}
          findings={detail.findings}
          breakdowns={detail.breakdowns}
          breakdownNodes={detail.breakdownNodes}
          breakdownParticulars={detail.breakdownParticulars}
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
        let lastHeldDate = validateIsoDate(requireText(formData, 'last_held_date', { maxLength: 20 }), 'last_held_date')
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
        let nextDueDate = validateOptionalIsoDate(optionalText(formData, 'next_due_date', 20), 'next_due_date')
        let rangeFromDate = validateOptionalIsoDate(optionalText(formData, 'range_from_date', 20), 'range_from_date')
        let rangeToDate = validateOptionalIsoDate(optionalText(formData, 'range_to_date', 20), 'range_to_date')
        let postponementDate = validateOptionalIsoDate(optionalText(formData, 'postponement_date', 20), 'postponement_date')
        let scheduleStatus = optionalText(formData, 'schedule_status', 10)

        let saId = await createShipSurveyAudit(client, {
          shipId: id,
          lastHeldDate,
          placeHeld,
          certificateId,
          surveyCatalogId,
          description,
          nextDueDate,
          rangeFromDate,
          rangeToDate,
          postponementDate,
          scheduleStatus,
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
          err,
          'Unable to add survey & audit schedule item.',
        )
      }
    },
  },
})
