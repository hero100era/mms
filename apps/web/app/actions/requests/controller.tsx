import { createController } from 'remix/router'
import { routes } from '../../routes.ts'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'
import { getPgrst, render, requireAuth, requireRole, forbiddenResponse, notFoundResponse } from '../context.ts'
import { SurveyDetailPage } from './pages/detail.tsx'
import { NewSurveyRequestPage } from './pages/form.tsx'
import { SurveyListPage } from './pages/list.tsx'
import { parseUuidOrNull } from '../utils.ts'
import { actionProblemResponse, actionStatusFor, classifyActionError, isJsonOrProblemRequest, safeActionError } from '../errors.ts'
import {
  ensureText,
  optionalText,
  validateOptionalString,
  validateReason,
  validatePagination,
  validateUuid,
  ValidationError,
} from '../validation.ts'
import { loadSurveyDetail, loadSurveyFormLookups } from './loaders.ts'
import { SURVEY_REQUEST_ROLES } from '../roles.ts'

function parseScheduleDateTime(raw: string): Date {
  // Bare datetime-local strings (YYYY-MM-DDTHH:MM[:SS]) carry no timezone; interpret
  // them consistently as UTC instead of the server process's local timezone.
  let trimmed = raw.trim()
  if (/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?$/.test(trimmed)) {
    return new Date(`${trimmed}Z`)
  }
  return new Date(trimmed)
}

const MAX_SURVEY_TYPES = 20
const MAX_SURVEY_TYPE_CODE_LENGTH = 64

export default createController(routes.requests, {
  actions: {
    async index(context) {
      let auth = requireAuth(context)

      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)
      let { limit, offset } = validatePagination(
        url.searchParams.get('limit'),
        url.searchParams.get('offset'),
      )
      let [requests, ships] = await Promise.all([
        client.select('survey_requests', { order: 'created_at.desc', limit: String(limit), offset: String(offset) }),
        client.select('ships', { order: 'name.asc' }),
      ])

      return render(
        context,
        <SurveyListPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          requests={requests || []}
          ships={ships || []}
        />,
      )
    },
    async new(context) {
      requireRole(context, SURVEY_REQUEST_ROLES)

      let client = getPgrst(context)
      let {
        ships,
        orgs,
        periodicalByShip,
        nonPeriodicalSurveys,
        docSurveys,
      } = await loadSurveyFormLookups(client)

      let url = context.url ?? new URL(context.request.url)
      let requestKind: 'ship' | 'doc' | undefined =
        url.searchParams.get('request_kind') === 'doc' ? 'doc' : undefined
      let shipId = parseUuidOrNull(url.searchParams.get('ship_id')) ?? undefined
      let surveyTypes = url.searchParams
        .getAll('survey_types')
        .map((s) => s.trim())
        .filter((s) => s.length > 0 && s.length <= 64)
      let scopeDescription = (url.searchParams.get('scope_description') ?? '').trim().slice(0, 500) || undefined
      let initialValues =
        requestKind || shipId || surveyTypes.length > 0 || scopeDescription
          ? {
              request_kind: requestKind,
              ship_id: shipId,
              survey_types: surveyTypes.length > 0 ? surveyTypes : undefined,
              scope_description: scopeDescription,
            }
          : undefined

      return render(
        context,
        <NewSurveyRequestPage
          csrf={getCsrfToken(context)}
          ships={ships || []}
          orgs={orgs || []}
          periodicalByShip={periodicalByShip}
          nonPeriodicalSurveys={nonPeriodicalSurveys}
          docSurveys={docSurveys}
          values={initialValues}
        />,
      )
    },
    async create(context) {
      requireRole(context, SURVEY_REQUEST_ROLES)

      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      let rawRequestKind: 'ship' | 'doc' = 'ship'
      let rawShipId = ''
      let rawOrgId = ''
      let rawPortName = ''
      let rawPortCountry = 'CN'
      let rawPortCode: string | null = null
      let rawEstimatedArrival: string | null = null
      let rawEstimatedDeparture: string | null = null
      let rawSurveyTypes: string[] = []
      let rawScopeDescription: string | null = null
      let rawAgentName: string | null = null
      let rawAgentEmail: string | null = null
      let rawAgentPhone: string | null = null

      try {
        let formKind = optionalText(form, 'request_kind')
        if (formKind && formKind !== 'ship' && formKind !== 'doc') {
          throw new ValidationError({ request_kind: 'Invalid request type' })
        }
        rawRequestKind = formKind === 'doc' ? 'doc' : 'ship'
        rawShipId = optionalText(form, 'ship_id') ?? ''
        rawPortName = optionalText(form, 'port_name') ?? ''
        rawPortCountry = optionalText(form, 'port_country') || 'CN'
        rawPortCode = optionalText(form, 'port_code')
        rawEstimatedArrival = optionalText(form, 'estimated_arrival')
        rawEstimatedDeparture = optionalText(form, 'estimated_departure')
        rawScopeDescription = optionalText(form, 'scope_description')
        let rawSubmitAction = optionalText(form, 'submit_action')
        rawSurveyTypes = form
          .getAll('survey_types')
          .map((entry) => ensureText(entry, 'survey_types', { allowEmpty: true }))
          .filter(Boolean)
        rawAgentName = optionalText(form, 'agent_name')
        rawAgentEmail = optionalText(form, 'agent_email')
        rawAgentPhone = optionalText(form, 'agent_phone')
        rawOrgId = optionalText(form, 'org_id') ?? ''

        let shipId = rawRequestKind === 'doc' ? null : validateUuid(rawShipId, 'ship_id')
        let portName =
          rawRequestKind === 'doc'
            ? rawPortName || 'Company Office (DOC)'
            : ensureText(rawPortName, 'port_name')
        let portCountry = validateOptionalString(rawPortCountry, 'port_country') || 'CN'
        let portCode = validateOptionalString(rawPortCode, 'port_code')
        let scopeDescription = validateOptionalString(rawScopeDescription, 'scope_description')
        let submitAction = validateOptionalString(rawSubmitAction, 'submit_action')
        // Bounded before it reaches the RPC: the form is a list of checkboxes, so a
        // request with more than MAX_SURVEY_TYPES entries did not come from this page.
        if (rawSurveyTypes.length > MAX_SURVEY_TYPES) {
          throw new ValidationError({
            survey_types: `Select at most ${MAX_SURVEY_TYPES} survey types`,
          })
        }
        let surveyTypes = [...new Set(rawSurveyTypes)]
        if (surveyTypes.length === 0) {
          throw new ValidationError({ survey_types: 'survey_types_required' })
        }
        if (surveyTypes.some((code) => code.length > MAX_SURVEY_TYPE_CODE_LENGTH)) {
          throw new ValidationError({ survey_types: 'survey_types_invalid_code' })
        }

        let lookups = await loadSurveyFormLookups(client)
        if (rawRequestKind === 'doc') {
          // An empty catalogue means the lookup failed or is unseeded. Silently
          // skipping validation there is how an arbitrary code reaches the database.
          let allowedDocCodes = new Set<string>(lookups.docSurveys.map((item) => item.code))
          if (allowedDocCodes.size === 0) {
            throw new ValidationError({ survey_types: 'survey_catalogue_unavailable' })
          }
          let invalidCode = surveyTypes.find((code) => !allowedDocCodes.has(code))
          if (invalidCode) {
            throw new ValidationError({
              survey_types: `DOC audit type "${invalidCode}" is not configured in catalog`,
            })
          }
        } else {
          if (!shipId || !lookups.ships.some((s) => s.id === shipId)) {
            // A vessel outside the caller's scope is an authorization decision, not a
            // malformed form: 403 is what the database used to produce.
            return forbiddenResponse(context, 'Vessel is not in your scope')
          }
          let allowedCodes = new Set<string>([
            ...lookups.nonPeriodicalSurveys.map((item) => item.code),
            ...(lookups.periodicalByShip[shipId] ?? []).map((item) => item.code),
          ])
          if (allowedCodes.size === 0) {
            throw new ValidationError({ survey_types: 'survey_catalogue_unavailable' })
          }
          let invalidCode = surveyTypes.find((code) => !allowedCodes.has(code))
          if (invalidCode) {
            throw new ValidationError({
              survey_types: `Survey type "${invalidCode}" is not eligible for this vessel`,
            })
          }
        }

        let arrivalDate = rawEstimatedArrival
          ? parseScheduleDateTime(rawEstimatedArrival)
          : new Date(Date.now() + 7 * 86400000)
        if (Number.isNaN(arrivalDate.getTime())) {
          throw new ValidationError({ estimated_arrival: 'Estimated arrival must be a valid date/time' })
        }
        let departureDate = rawEstimatedDeparture
          ? parseScheduleDateTime(rawEstimatedDeparture)
          : new Date(Date.now() + 10 * 86400000)
        if (Number.isNaN(departureDate.getTime())) {
          throw new ValidationError({ estimated_departure: 'Estimated departure must be a valid date/time' })
        }
        if (departureDate.getTime() < arrivalDate.getTime()) {
          throw new ValidationError({
            estimated_departure: 'Estimated departure must be on or after estimated arrival',
          })
        }

        let agentContact = {
          name: validateOptionalString(rawAgentName, 'agent_name') || undefined,
          email: validateOptionalString(rawAgentEmail, 'agent_email') || undefined,
          phone: validateOptionalString(rawAgentPhone, 'agent_phone') || undefined,
        }

        // Never default to lookups.orgs[0]: that silently attributes the request to an
        // unrelated company and routes the work to somebody else's station.
        let orgId = rawOrgId ? validateUuid(rawOrgId, 'org_id') : null
        if (!orgId) {
          throw new ValidationError({ org_id: 'Requesting organization is required' })
        }
        if (!lookups.orgs.some((org) => org.id === orgId)) {
          return forbiddenResponse(context, 'Requesting organization is not in your scope')
        }

        let newId = await client.rpc('survey_request_create', {
          p_ship_id: shipId,
          p_org_id: orgId,
          p_office_unit_id: null,
          p_port_name: portName,
          p_port_country: portCountry,
          p_port_code: portCode,
          p_estimated_arrival: arrivalDate.toISOString(),
          p_estimated_departure: departureDate.toISOString(),
          p_survey_types: surveyTypes,
          p_scope_description: scopeDescription,
          p_agent_contact: agentContact,
          p_request_kind: rawRequestKind,
        })

        if (submitAction === 'submit') {
          try {
            await client.rpc('survey_request_submit', {
              p_id: newId,
              p_reason: 'Initial submission for station triage',
            })
          } catch (submitError: any) {
            if (isJsonOrProblemRequest(context.request)) {
              return actionProblemResponse(context, submitError)
            }
            return redirect(`${routes.requests.detail.href({ id: newId })}?submitError=1`)
          }
        }

        return redirect(routes.requests.detail.href({ id: newId }))
      } catch (error: any) {
        if (error instanceof Response) {
          return error
        }
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, error)
        }

        if (classifyActionError(error) === 'privilege') {
          return forbiddenResponse(context, 'Forbidden')
        }

        let {
          ships,
          orgs,
          periodicalByShip,
          nonPeriodicalSurveys,
          docSurveys,
        } = await loadSurveyFormLookups(client)

        return render(
          context,
          <NewSurveyRequestPage
            csrf={getCsrfToken(context)}
            ships={ships || []}
            orgs={orgs || []}
            periodicalByShip={periodicalByShip}
            nonPeriodicalSurveys={nonPeriodicalSurveys}
            docSurveys={docSurveys}
            values={{
              request_kind: rawRequestKind,
              ship_id: rawShipId,
              org_id: rawOrgId,
              port_name: rawPortName,
              port_country: rawPortCountry,
              port_code: rawPortCode ?? undefined,
              estimated_arrival: rawEstimatedArrival ?? '',
              estimated_departure: rawEstimatedDeparture ?? '',
              survey_types: rawSurveyTypes,
              scope_description: rawScopeDescription ?? undefined,
              agent_name: rawAgentName ?? undefined,
              agent_email: rawAgentEmail ?? undefined,
              agent_phone: rawAgentPhone ?? undefined,
            }}
            error={
              error instanceof ValidationError
                ? Object.values(error.fields)[0] ?? error.message
                : safeActionError(error, 'Failed to create survey request')
            }
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
    async detail(context) {
      let auth = requireAuth(context)

      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let client = getPgrst(context)
      let detail = await loadSurveyDetail(client, id, { includeAudit: true })
      if (!detail) {
        return notFoundResponse(context, 'Survey request not found')
      }

      let submitError =
        context.url?.searchParams.get('submitError') === '1'
          ? 'Draft request was saved, but automatic submission failed. Please review and submit it below.'
          : undefined

      return render(
        context,
        <SurveyDetailPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          request={detail.request}
          versions={detail.versions}
          auditEvents={detail.auditEvents}
          error={submitError}
        />,
      )
    },
    async submit(context) {
      let auth = requireRole(context, SURVEY_REQUEST_ROLES)

      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let reason = validateReason(optionalText(form, 'reason') || 'Submitted survey request')
        await client.rpc('survey_request_submit', {
          p_id: id,
          p_reason: reason,
        })
        return redirect(routes.requests.detail.href({ id }))
      } catch (error: any) {
        if (error instanceof Response) {
          return error
        }
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, error)
        }

        let kind = classifyActionError(error)
        if (kind === 'privilege') {
          return forbiddenResponse(context, 'Forbidden')
        }
        if (kind === 'not_found') {
          return new Response('Not Found', { status: 404 })
        }

        let detail = await loadSurveyDetail(client, id, { includeAudit: false })
        if (!detail) {
          return new Response('Not Found', { status: 404 })
        }

        return render(
          context,
          <SurveyDetailPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            request={detail.request}
            versions={detail.versions}
            error={safeActionError(error, 'Could not submit survey request')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
  },
})
