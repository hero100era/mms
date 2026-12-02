import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../routes.ts'
import {
  type AnyRequestContext,
  forbiddenResponse,
  getPgrst,
  render,
  requireAuth,
} from '../context.ts'
import {
  actionProblemResponse,
  classifyActionError,
  isJsonOrProblemRequest,
  safeActionError,
} from '../errors.ts'
import { parseUuidOrNull } from '../utils.ts'
import { optionalText, optionalUuid, requireText, ValidationError } from '../validation.ts'
import { loadShipDetail, loadShipOfficeUnits, loadShipRegistrationLookups, loadShipScheduleLookups, loadShipsList } from './loaders.ts'
import { ShipDetailPage } from './pages/detail.tsx'
import { ShipsListPage } from './pages/list.tsx'
import { ShipRegisterPage } from './pages/register.tsx'
import { PARTY_ROLE_LABELS } from './presenters.ts'
import type { ShipPartyAffiliationInput, ShipRegisterFormValues } from './types.ts'

const FLEET_MANAGER_ROLES = new Set([
  'int_surveyor',
  'int_auditor',
  'int_coordinator',
  'int_manager',
])

const ALLOWED_PARTY_ROLES = new Set(Object.keys(PARTY_ROLE_LABELS))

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

const SURVEY_REQUEST_ROLES = new Set([
  'ext_user',
  'int_coordinator',
  'int_manager',
  'int_sysadmin',
])

async function handleScheduleMutationError(
  context: AnyRequestContext,
  client: ReturnType<typeof getPgrst>,
  shipId: string,
  activeRole: string,
  err: unknown,
  fallbackMessage: string,
): Promise<Response> {
  if (isJsonOrProblemRequest(context.request)) {
    return actionProblemResponse(context, err)
  }
  if (classifyActionError(err) === 'privilege') {
    return forbiddenResponse(context, 'Forbidden')
  }
  let status = err instanceof ValidationError ? 400 : 422
  let errMsg =
    err instanceof ValidationError
      ? Object.values(err.fields)[0] ?? err.message
      : safeActionError(err, fallbackMessage)
  let [detail, lookups, officeUnits] = await Promise.all([
    loadShipDetail(client, shipId),
    loadShipScheduleLookups(client),
    loadShipOfficeUnits(client),
  ])
  if (!detail) {
    return new Response('Not Found', { status: 404, headers: { 'Cache-Control': 'no-store' } })
  }
  return render(
    context,
    <ShipDetailPage
      role={activeRole}
      csrf={getCsrfToken(context as any)}
      canManageSchedule={true}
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

      let filters = { q, status, typeIacs }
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
        let rawParties = extractRawPartyAffiliations(formData)
        values = {
          name: optionalText(formData, 'name', 200) ?? '',
          imo_number: optionalText(formData, 'imo_number', 20) ?? '',
          flag_code: optionalText(formData, 'flag_code', 3) ?? 'PA',
          type_iacs: optionalText(formData, 'type_iacs', 2) ?? 'BC',
          type_mms: optionalText(formData, 'type_mms', 2) ?? 'OC',
          status: optionalText(formData, 'status', 20) ?? 'in_service',
          administration_type: optionalText(formData, 'administration_type', 2) ?? 'C',
          classed_by: optionalText(formData, 'classed_by', 20) ?? '',
          class_status: optionalText(formData, 'class_status', 2) ?? '',
          main_class: optionalText(formData, 'main_class', 30) ?? '',
          gross_tonnage: optionalText(formData, 'gross_tonnage', 20) ?? '',
          deadweight: optionalText(formData, 'deadweight', 20) ?? '',
          build_year: optionalText(formData, 'build_year', 10) ?? '',
          port_of_registry: optionalText(formData, 'port_of_registry', 50) ?? '',
          call_sign: optionalText(formData, 'call_sign', 10) ?? '',
          mmsi_number: optionalText(formData, 'mmsi_number', 10) ?? '',
          responsible_mts_unit_id: optionalText(formData, 'responsible_mts_unit_id', 64) ?? '',
          responsible_office_unit_id: optionalText(formData, 'responsible_office_unit_id', 64) ?? '',
          parties: rawParties,
        }

        let name = requireText(formData, 'name', { maxLength: 200 })
        let imoNumber = requireText(formData, 'imo_number', { maxLength: 20 })
        if (!/^[0-9]{7}$/.test(imoNumber)) {
          throw new ValidationError({ imo_number: 'IMO number must be exactly 7 digits.' })
        }

        let grossTonnage: number | null = null
        if (values.gross_tonnage) {
          let parsed = Number(values.gross_tonnage)
          if (!Number.isFinite(parsed) || parsed <= 0) {
            throw new ValidationError({ gross_tonnage: 'Gross tonnage must be greater than 0.' })
          }
          grossTonnage = parsed
        }

        let deadweight: number | null = null
        if (values.deadweight) {
          let parsed = Number(values.deadweight)
          if (!Number.isInteger(parsed) || parsed <= 0) {
            throw new ValidationError({ deadweight: 'Deadweight must be a positive whole number.' })
          }
          deadweight = parsed
        }

        let buildYear: number | null = null
        if (values.build_year) {
          let parsed = Number(values.build_year)
          if (!Number.isInteger(parsed) || parsed < 1900 || parsed > 2100) {
            throw new ValidationError({ build_year: 'Build year must be between 1900 and 2100.' })
          }
          buildYear = parsed
        }

        let responsibleMtsUnitId = optionalUuid(formData, 'responsible_mts_unit_id')
        let responsibleOfficeUnitId = optionalUuid(formData, 'responsible_office_unit_id')
        let parties = validatePartyAffiliations(rawParties)

        let shipId = await client.rpc('ship_create', {
          p_imo_number: imoNumber,
          p_name: name,
          p_flag_code: values.flag_code,
          p_type_iacs: values.type_iacs,
          p_type_mms: values.type_mms,
          p_status: values.status,
          p_administration_type: values.administration_type,
          p_classed_by: values.classed_by || null,
          p_class_status: values.class_status || null,
          p_main_class: values.main_class || null,
          p_gross_tonnage: grossTonnage,
          p_deadweight: deadweight,
          p_build_year: buildYear,
          p_port_of_registry: values.port_of_registry || null,
          p_call_sign: values.call_sign || null,
          p_mmsi_number: values.mmsi_number || null,
          p_responsible_mts_unit_id: responsibleMtsUnitId,
          p_parties: parties,
          p_responsible_office_unit_id: responsibleOfficeUnitId,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: shipId }, { status: 201, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(
          `${routes.ships.detail.href({ id: shipId })}?message=${encodeURIComponent('Vessel registered in fleet database.')}`,
        )
      } catch (err) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, err)
        }
        let kind = classifyActionError(err)
        if (kind === 'privilege') {
          return forbiddenResponse(context, 'Forbidden')
        }
        let status = err instanceof ValidationError ? 400 : kind === 'conflict' ? 409 : 422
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
      if (!id) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, new Error('Vessel not found'), {
            status: 404,
            title: 'Not Found',
            code: 'NOT_FOUND',
            detail: 'Vessel not found',
          })
        }
        return new Response('Not Found', { status: 404, headers: { 'Cache-Control': 'no-store' } })
      }

      let client = getPgrst(context)
      let detail = await loadShipDetail(client, id)
      if (!detail) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, new Error('Vessel not found'), {
            status: 404,
            title: 'Not Found',
            code: 'NOT_FOUND',
            detail: 'Vessel not found',
          })
        }
        return new Response('Not Found', { status: 404, headers: { 'Cache-Control': 'no-store' } })
      }

      if (wantsJsonPayload(context.request)) {
        return Response.json(detail, { headers: { 'Cache-Control': 'no-store' } })
      }

      let canManageSchedule = FLEET_MANAGER_ROLES.has(auth.activeRole)
      let canRequestSurvey = SURVEY_REQUEST_ROLES.has(auth.activeRole)
      let [lookups, officeUnits] = canManageSchedule
        ? await Promise.all([loadShipScheduleLookups(client), loadShipOfficeUnits(client)])
        : [undefined, undefined]
      let url = context.url ?? new URL(context.request.url)
      let message = url.searchParams.get('message') ?? undefined
      let error = url.searchParams.get('error') ?? undefined

      return render(
        context,
        <ShipDetailPage
          role={auth.activeRole}
          csrf={getCsrfToken(context)}
          canManageSchedule={canManageSchedule}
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
      if (!id) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, new Error('Vessel not found'), {
            status: 404,
            title: 'Not Found',
            code: 'NOT_FOUND',
            detail: 'Vessel not found',
          })
        }
        return new Response('Not Found', { status: 404, headers: { 'Cache-Control': 'no-store' } })
      }

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let officeUnitId = optionalUuid(formData, 'responsible_office_unit_id')
        let reason = optionalText(formData, 'reason', 200) || 'Updated vessel responsible office'

        await client.rpc('ship_set_responsible_office', {
          p_ship_id: id,
          p_responsible_office_unit_id: officeUnitId,
          p_reason: reason,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(
          `${routes.ships.detail.href({ id })}?message=${encodeURIComponent('Vessel responsible office updated.')}`,
        )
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

    async addCertificate(context) {
      let auth = requireAuth(context)
      if (!FLEET_MANAGER_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized operational staff can add vessel certificates')
      }

      let id = parseUuidOrNull(context.params.id)
      if (!id) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, new Error('Vessel not found'), {
            status: 404,
            title: 'Not Found',
            code: 'NOT_FOUND',
            detail: 'Vessel not found',
          })
        }
        return new Response('Not Found', { status: 404, headers: { 'Cache-Control': 'no-store' } })
      }

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let certCode = requireText(formData, 'cert_code', { maxLength: 20 })
        let issueDate = requireText(formData, 'issue_date', { maxLength: 20 })
        let issuingSocietyCode = optionalText(formData, 'issuing_society_code', 20) ?? 'CCS'
        let status = optionalText(formData, 'status', 10) ?? 'V'
        let validityType = optionalText(formData, 'validity_type', 10) ?? 'F'
        let category = optionalText(formData, 'category', 10) ?? 'IC'
        let internalCategory = optionalText(formData, 'internal_category', 10) ?? 'ST'
        let expiryDate = optionalText(formData, 'expiry_date', 20)
        let extendedDate = optionalText(formData, 'extended_date', 20)
        let description = optionalText(formData, 'description', 500)
        let remarks = optionalText(formData, 'remarks', 1000)

        let certId = await client.rpc('ship_certificate_create', {
          p_ship_id: id,
          p_cert_code: certCode,
          p_issue_date: issueDate,
          p_issuing_society_code: issuingSocietyCode,
          p_status: status,
          p_validity_type: validityType,
          p_category: category,
          p_internal_category: internalCategory,
          p_expiry_date: expiryDate,
          p_extended_date: extendedDate,
          p_description: description,
          p_remarks: remarks,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: certId }, { status: 201, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(
          `${routes.ships.detail.href({ id })}?message=${encodeURIComponent('Certificate added to vessel.')}`,
        )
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
      if (!id) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, new Error('Vessel not found'), {
            status: 404,
            title: 'Not Found',
            code: 'NOT_FOUND',
            detail: 'Vessel not found',
          })
        }
        return new Response('Not Found', { status: 404, headers: { 'Cache-Control': 'no-store' } })
      }

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let lastHeldDate = requireText(formData, 'last_held_date', { maxLength: 20 })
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
        let nextDueDate = optionalText(formData, 'next_due_date', 20)
        let rangeFromDate = optionalText(formData, 'range_from_date', 20)
        let rangeToDate = optionalText(formData, 'range_to_date', 20)
        let postponementDate = optionalText(formData, 'postponement_date', 20)
        let scheduleStatus = optionalText(formData, 'schedule_status', 10)

        let saId = await client.rpc('ship_survey_audit_create', {
          p_ship_id: id,
          p_last_held_date: lastHeldDate,
          p_place_held: placeHeld,
          p_certificate_id: certificateId,
          p_survey_catalog_id: surveyCatalogId,
          p_description: description,
          p_next_due_date: nextDueDate,
          p_range_from_date: rangeFromDate,
          p_range_to_date: rangeToDate,
          p_postponement_date: postponementDate,
          p_schedule_status: scheduleStatus,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: saId }, { status: 201, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(
          `${routes.ships.detail.href({ id })}?message=${encodeURIComponent('Survey & audit schedule item added.')}`,
        )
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
