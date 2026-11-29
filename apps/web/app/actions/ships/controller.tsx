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
import { loadShipDetail, loadShipScheduleLookups, loadShipsList } from './loaders.ts'
import { ShipDetailPage } from './pages/detail.tsx'
import { ShipsListPage } from './pages/list.tsx'

const SCHEDULE_MANAGER_ROLES = new Set([
  'int_surveyor',
  'int_auditor',
  'int_coordinator',
  'int_manager',
])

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
  let [detail, lookups] = await Promise.all([
    loadShipDetail(client, shipId),
    loadShipScheduleLookups(client),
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

      let canManageSchedule = SCHEDULE_MANAGER_ROLES.has(auth.activeRole)
      let canRequestSurvey = SURVEY_REQUEST_ROLES.has(auth.activeRole)
      let lookups = canManageSchedule ? await loadShipScheduleLookups(client) : undefined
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
          message={message}
          error={error}
        />,
      )
    },

    async addCertificate(context) {
      let auth = requireAuth(context)
      if (!SCHEDULE_MANAGER_ROLES.has(auth.activeRole)) {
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
      if (!SCHEDULE_MANAGER_ROLES.has(auth.activeRole)) {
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
