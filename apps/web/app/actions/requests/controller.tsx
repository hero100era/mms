import { createController } from 'remix/router'
import { routes } from '../../routes.ts'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'
import { getPgrst, render, requireAuth, forbiddenResponse } from '../context.ts'
import { NewSurveyRequestPage, SurveyDetailPage, SurveyListPage } from '../survey-pages.tsx'
import { parseUuidOrNull } from '../utils.ts'
import { actionProblemResponse, classifyActionError, isJsonOrProblemRequest, safeActionError } from '../errors.ts'
import {
  ensureText,
  optionalText,
  validateOptionalString,
  validateReason,
  validateUuid,
  ValidationError,
} from '../validation.ts'
import { loadSurveyDetail, loadSurveyFormLookups } from './loaders.ts'

export default createController(routes.requests, {
  actions: {
    async index(context) {
      let auth = requireAuth(context)

      let client = getPgrst(context)
      let [requests, ships] = await Promise.all([
        client.select('survey_requests', { order: 'created_at.desc' }),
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
      let auth = requireAuth(context)

      let client = getPgrst(context)
      let {
        ships,
        stations,
        orgs,
        periodicalByShip,
        nonPeriodicalSurveys,
      } = await loadSurveyFormLookups(client)

      let url = context.url ?? new URL(context.request.url)
      let shipId = parseUuidOrNull(url.searchParams.get('ship_id')) ?? undefined
      let surveyTypes = url.searchParams
        .getAll('survey_types')
        .map((s) => s.trim())
        .filter((s) => s.length > 0 && s.length <= 64)
      let scopeDescription = (url.searchParams.get('scope_description') ?? '').trim().slice(0, 500) || undefined
      let initialValues =
        shipId || surveyTypes.length > 0 || scopeDescription
          ? {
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
          stations={stations || []}
          orgs={orgs || []}
          periodicalByShip={periodicalByShip}
          nonPeriodicalSurveys={nonPeriodicalSurveys}
          values={initialValues}
        />,
      )
    },
    async create(context) {
      let auth = requireAuth(context)

      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      let rawShipId = ''
      let rawOrgId = ''
      let rawOfficeUnitId = ''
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
        rawShipId = optionalText(form, 'ship_id') ?? ''
        rawOfficeUnitId = optionalText(form, 'office_unit_id') ?? ''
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

        let shipId = validateUuid(rawShipId, 'ship_id')
        let officeUnitId = validateUuid(rawOfficeUnitId, 'office_unit_id')
        let portName = ensureText(rawPortName, 'port_name')
        let portCountry = validateOptionalString(rawPortCountry, 'port_country') || 'CN'
        let portCode = validateOptionalString(rawPortCode, 'port_code')
        let scopeDescription = validateOptionalString(rawScopeDescription, 'scope_description')
        let submitAction = validateOptionalString(rawSubmitAction, 'submit_action')
        let surveyTypes = rawSurveyTypes
        if (surveyTypes.length === 0) {
          throw new ValidationError({ survey_types: 'survey_types_required' })
        }

        let lookups = await loadSurveyFormLookups(client)
        if (lookups.ships.some((s) => s.id === shipId)) {
          let allowedCodes = new Set<string>([
            ...lookups.nonPeriodicalSurveys.map((item) => item.code),
            ...(lookups.periodicalByShip[shipId] ?? []).map((item) => item.code),
          ])
          let invalidCode = surveyTypes.find((code) => !allowedCodes.has(code))
          if (invalidCode) {
            throw new ValidationError({
              survey_types: `Survey type "${invalidCode}" is not eligible for this vessel`,
            })
          }
        }

        let arrivalDate = rawEstimatedArrival
          ? new Date(rawEstimatedArrival)
          : new Date(Date.now() + 7 * 86400000)
        if (Number.isNaN(arrivalDate.getTime())) {
          throw new ValidationError({ estimated_arrival: 'Estimated arrival must be a valid date/time' })
        }
        let departureDate = rawEstimatedDeparture
          ? new Date(rawEstimatedDeparture)
          : new Date(Date.now() + 10 * 86400000)
        if (Number.isNaN(departureDate.getTime())) {
          throw new ValidationError({ estimated_departure: 'Estimated departure must be a valid date/time' })
        }

        let agentContact = {
          name: validateOptionalString(rawAgentName, 'agent_name') || undefined,
          email: validateOptionalString(rawAgentEmail, 'agent_email') || undefined,
          phone: validateOptionalString(rawAgentPhone, 'agent_phone') || undefined,
        }

        let orgId = rawOrgId ? validateUuid(rawOrgId, 'org_id') : null
        if (!orgId) {
          let orgs = lookups.orgs
          if (orgs && orgs.length > 0) {
            orgId = orgs[0].id
          }
        }
        if (!orgId) {
          throw new ValidationError({ org_id: 'Requesting organization is required' })
        }

        let newId = await client.rpc('survey_request_create', {
          p_ship_id: shipId,
          p_org_id: orgId,
          p_office_unit_id: officeUnitId,
          p_port_name: portName,
          p_port_country: portCountry,
          p_port_code: portCode,
          p_estimated_arrival: arrivalDate.toISOString(),
          p_estimated_departure: departureDate.toISOString(),
          p_survey_types: surveyTypes,
          p_scope_description: scopeDescription,
          p_agent_contact: agentContact,
        })

        if (submitAction === 'submit') {
          await client.rpc('survey_request_submit', {
            p_id: newId,
            p_reason: 'Initial submission for station triage',
          })
        }

        return redirect(routes.requests.detail.href({ id: newId }))
      } catch (error: any) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, error)
        }

        if (classifyActionError(error) === 'privilege') {
          return forbiddenResponse(context, 'Forbidden')
        }

        let {
          ships,
          stations,
          orgs,
          periodicalByShip,
          nonPeriodicalSurveys,
        } = await loadSurveyFormLookups(client)

        return render(
          context,
          <NewSurveyRequestPage
            csrf={getCsrfToken(context)}
            ships={ships || []}
            stations={stations || []}
            orgs={orgs || []}
            periodicalByShip={periodicalByShip}
            nonPeriodicalSurveys={nonPeriodicalSurveys}
            values={{
              ship_id: rawShipId,
              org_id: rawOrgId,
              office_unit_id: rawOfficeUnitId,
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
          { status: 422 },
        )
      }
    },
    async detail(context) {
      let auth = requireAuth(context)

      let id = parseUuidOrNull(context.params.id)
      if (!id) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, new Error('Survey request not found'), {
            status: 404,
            title: 'Not Found',
            code: 'NOT_FOUND',
            detail: 'Survey request not found',
          })
        }
        return new Response('Not Found', { status: 404 })
      }

      let client = getPgrst(context)
      let detail = await loadSurveyDetail(client, id, { includeAudit: true })
      if (!detail) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, new Error('Survey request not found'), {
            status: 404,
            title: 'Not Found',
            code: 'NOT_FOUND',
            detail: 'Survey request not found',
          })
        }
        return new Response('Not Found', { status: 404 })
      }

      return render(
        context,
        <SurveyDetailPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          request={detail.request}
          documents={detail.documents}
          versions={detail.versions}
          auditEvents={detail.auditEvents}
        />,
      )
    },
    async submit(context) {
      let auth = requireAuth(context)

      let id = parseUuidOrNull(context.params.id)
      if (!id) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, new Error('Survey request not found'), {
            status: 404,
            title: 'Not Found',
            code: 'NOT_FOUND',
            detail: 'Survey request not found',
          })
        }
        return new Response('Not Found', { status: 404 })
      }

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
            documents={detail.documents}
            versions={detail.versions}
            error={safeActionError(error, 'Could not submit survey request')}
          />,
          { status: 422 },
        )
      }
    },
  },
})
