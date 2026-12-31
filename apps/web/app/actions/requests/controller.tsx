import { createController } from 'remix/router'
import { routes } from '../../routes.ts'
import { buildPaginationState, parsePaginationParams } from '../../lib/pagination.ts'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'
import { getPgrst, render, requireAuth, requireRole, forbiddenResponse, notFoundResponse } from '../context.ts'
import { SurveyDetailPage } from './pages/detail.tsx'
import { NewSurveyRequestPage } from './pages/form.tsx'
import { SurveyListPage } from './pages/list.tsx'
import { parseUuidOrNull } from '../utils.ts'
import { actionStatusFor, mutationProtocolResponse, safeActionError } from '../errors.ts'
import {
  ensureText,
  optionalText,
  validateEmailList,
  validateOptionalString,
  validateReason,
  requireRowVersion,
  parseUtcDateTime,
  validateUuid,
  ValidationError,
} from '../validation.ts'
import { loadOrgContactPrefills, loadSurveyDetail, loadSurveyFormLookups } from './loaders.ts'
import { SURVEY_REQUEST_ROLES } from '../roles.ts'
import { cancelSurveyRequest, createSurveyRequest, recallSurveyRequest, submitSurveyRequest, updateSurveyRequest } from './mutations.ts'

function parseScheduleDateTime(raw: string): Date {
  return new Date(parseUtcDateTime(raw, 'schedule'))
}

const MAX_SURVEY_TYPES = 20
const MAX_SURVEY_TYPE_CODE_LENGTH = 64

export default createController(routes.requests, {
  actions: {
    async index(context) {
      let auth = requireAuth(context)

      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)
      let { page, pageSize, limit, offset } = parsePaginationParams(url.searchParams)
      let [requestsResult, ships] = await Promise.all([
        client.selectWithCount('survey_requests', {
          order: 'created_at.desc,id.desc',
          limit: String(limit),
          offset: String(offset),
        }),
        client.select('ships', { order: 'name.asc' }),
      ])
      let pagination = buildPaginationState(requestsResult.total, page, pageSize)

      return render(
        context,
        <SurveyListPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          requests={requestsResult.items}
          ships={ships || []}
          pagination={pagination}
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

      let orgContacts = await loadOrgContactPrefills(client, orgs[0]?.id)

      return render(
        context,
        <NewSurveyRequestPage
          csrf={getCsrfToken(context)}
          ships={ships || []}
          orgs={orgs || []}
          orgContacts={orgContacts}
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
      let rawAdditionalEmails: string | null = null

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
        rawAdditionalEmails = optionalText(form, 'additional_emails', 2000)
        rawOrgId = optionalText(form, 'org_id') ?? ''

        let additionalEmails = validateEmailList(rawAdditionalEmails, 'additional_emails')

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

        let newId = await createSurveyRequest(client, {
          shipId,
          orgId,
          portName,
          portCountry,
          portCode,
          estimatedArrival: arrivalDate.toISOString(),
          estimatedDeparture: departureDate.toISOString(),
          surveyTypes,
          scopeDescription,
          agentContact,
          requestKind: rawRequestKind,
          additionalEmails,
        })

        if (
          rawRequestKind === 'ship' &&
          (surveyTypes.includes('OCC-TOCA') || surveyTypes.includes('OCC-COF'))
        ) {
          let tocaInputs: Record<string, unknown> = {}
          let prevSoc = optionalText(form, 'toca_previous_society')
          let prevStatus = optionalText(form, 'toca_previous_class_status')
          let proposedFlag = optionalText(form, 'toca_proposed_flag_code')
          let statusSource = optionalText(form, 'toca_status_source')
          let lsDueDate = optionalText(form, 'toca_ls_due_date')
          let hasOverdueCocs = optionalText(form, 'toca_has_overdue_cocs')
          let altered = optionalText(form, 'toca_altered_since_withdrawal')
          if (prevSoc) tocaInputs.previous_society = prevSoc.toUpperCase()
          if (prevStatus) tocaInputs.previous_class_status = prevStatus
          if (proposedFlag) tocaInputs.proposed_flag_code = proposedFlag.toUpperCase()
          if (statusSource) tocaInputs.status_source = statusSource
          if (lsDueDate) tocaInputs.ls_due_date = lsDueDate
          if (hasOverdueCocs === 'true') tocaInputs.has_overdue_cocs = true
          if (altered === 'true') tocaInputs.altered_since_withdrawal = true
          if (Object.keys(tocaInputs).length > 0) {
            await client.rpc('survey_request_configure_admission', {
              p_request_id: newId,
              p_inputs: tocaInputs,
              p_reason: 'Initial TOCA / Change-of-Flag admission inputs from survey request form',
            })
          }
        }

        if (
          submitAction === 'submit' &&
          rawRequestKind === 'ship' &&
          surveyTypes.includes('OCC-COF')
        ) {
          let proposedFlagCheck = optionalText(form, 'toca_proposed_flag_code')?.toUpperCase() ?? ''
          if (!proposedFlagCheck) {
            throw new ValidationError({ toca_proposed_flag_code: 'Change-of-Flag (OCC-COF) requires a Proposed Flag code different from the vessel current flag.' })
          }
        }

        if (submitAction === 'submit') {
          try {
            await submitSurveyRequest(client, newId, 'Initial submission for station triage')
          } catch (submitError: unknown) {
            let protocolResponse = mutationProtocolResponse(context, submitError)
            if (protocolResponse) return protocolResponse
            return redirect(`${routes.requests.detail.href({ id: newId })}?submitError=1`)
          }
        }

        return redirect(routes.requests.detail.href({ id: newId }))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse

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
              additional_emails: rawAdditionalEmails ?? undefined,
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
      let detail = await loadSurveyDetail(client, id, {
        includeAudit: auth.kind === 'internal',
      })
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
          jobs={detail.jobs ?? []}
          classAdmission={detail.classAdmission ?? null}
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
        await submitSurveyRequest(client, id, reason)
        return redirect(routes.requests.detail.href({ id }))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
          notFoundResponse: () => new Response('Not Found', { status: 404 }),
        })
        if (protocolResponse) return protocolResponse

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
            jobs={detail.jobs ?? []}
            error={safeActionError(error, 'Could not submit survey request')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
    async edit(context) {
      let auth = requireRole(context, SURVEY_REQUEST_ROLES)
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let client = getPgrst(context)
      let [detail, lookups] = await Promise.all([
        loadSurveyDetail(client, id, { includeAudit: false }),
        loadSurveyFormLookups(client),
      ])
      if (!detail) return notFoundResponse(context, 'Survey request not found')
      let req = detail.request
      if (
        req.status !== 'draft' &&
        req.status !== 'clarification_requested' &&
        !(req.status === 'submitted' && auth.activeRole === 'ext_user')
      ) {
        return forbiddenResponse(context, 'This survey request cannot be edited in its current state')
      }

      let orgContacts = await loadOrgContactPrefills(client, req.org_id)
      let toLocalIso = (iso: string) => (iso ? iso.slice(0, 16) : '')

      return render(
        context,
        <NewSurveyRequestPage
          csrf={getCsrfToken(context)}
          mode="edit"
          requestId={req.id}
          requestNo={req.request_no}
          requestStatus={req.status}
          rowVersion={req.row_version}
          ships={lookups.ships || []}
          orgs={lookups.orgs || []}
          orgContacts={orgContacts}
          periodicalByShip={lookups.periodicalByShip}
          nonPeriodicalSurveys={lookups.nonPeriodicalSurveys}
          docSurveys={lookups.docSurveys}
          values={{
            request_kind: req.request_kind,
            ship_id: req.ship_id ?? undefined,
            org_id: req.org_id,
            port_name: req.port_name,
            port_country: req.port_country,
            port_code: req.port_code ?? undefined,
            estimated_arrival: toLocalIso(req.estimated_arrival),
            estimated_departure: toLocalIso(req.estimated_departure),
            scope_description: req.scope_description ?? undefined,
            survey_types: req.survey_types ?? [],
            agent_name: req.agent_contact?.name ?? undefined,
            agent_email: req.agent_contact?.email ?? undefined,
            agent_phone: req.agent_contact?.phone ?? undefined,
            additional_emails: (req.additional_emails ?? []).join('; '),
          }}
        />,
      )
    },
    async update(context) {
      let auth = requireRole(context, SURVEY_REQUEST_ROLES)
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      let detail = await loadSurveyDetail(client, id, { includeAudit: false })
      if (!detail) return notFoundResponse(context, 'Survey request not found')
      let req = detail.request



      let rawPortName = optionalText(form, 'port_name')
      let rawPortCountry = optionalText(form, 'port_country')
      let rawPortCode = optionalText(form, 'port_code')
      let rawEstimatedArrival = optionalText(form, 'estimated_arrival')
      let rawEstimatedDeparture = optionalText(form, 'estimated_departure')
      let rawScopeDescription = optionalText(form, 'scope_description')
      let rawSubmitAction = optionalText(form, 'submit_action')
      let rawSurveyTypes = form
        .getAll('survey_types')
        .map((entry) => ensureText(entry, 'survey_types', { allowEmpty: true }))
        .filter(Boolean)
      let rawAgentName = optionalText(form, 'agent_name')
      let rawAgentEmail = optionalText(form, 'agent_email')
      let rawAgentPhone = optionalText(form, 'agent_phone')
      let rawAdditionalEmails = optionalText(form, 'additional_emails', 2000)
      let rawReason = optionalText(form, 'reason')

      try {
        let expectedRowVersion = requireRowVersion(form)
        let additionalEmails =
          rawAdditionalEmails !== null
            ? validateEmailList(rawAdditionalEmails, 'additional_emails')
            : undefined
        let arrivalIso = rawEstimatedArrival
          ? parseScheduleDateTime(rawEstimatedArrival).toISOString()
          : undefined
        let departureIso = rawEstimatedDeparture
          ? parseScheduleDateTime(rawEstimatedDeparture).toISOString()
          : undefined
        if (arrivalIso && Number.isNaN(Date.parse(arrivalIso))) {
          throw new ValidationError({ estimated_arrival: 'Invalid arrival date' })
        }
        if (departureIso && Number.isNaN(Date.parse(departureIso))) {
          throw new ValidationError({ estimated_departure: 'Invalid departure date' })
        }
        let agentContact =
          rawAgentName !== null || rawAgentEmail !== null || rawAgentPhone !== null
            ? {
                ...(rawAgentName ? { name: rawAgentName } : {}),
                ...(rawAgentEmail ? { email: rawAgentEmail } : {}),
                ...(rawAgentPhone ? { phone: rawAgentPhone } : {}),
              }
            : undefined

        let isSubmitted = req.status === 'submitted'
        await updateSurveyRequest(client, {
          requestId: id,
          expectedRowVersion,
          portName: isSubmitted ? undefined : rawPortName ?? undefined,
          portCountry: isSubmitted ? undefined : rawPortCountry ?? undefined,
          portCode: isSubmitted ? undefined : rawPortCode,
          estimatedArrival: arrivalIso,
          estimatedDeparture: departureIso,
          surveyTypes: isSubmitted ? undefined : rawSurveyTypes.length > 0 ? [...new Set(rawSurveyTypes)] : undefined,
          scopeDescription: isSubmitted ? undefined : rawScopeDescription,
          agentContact,
          additionalEmails,
          reason: rawReason,
        })

        if (rawSubmitAction === 'submit' && !isSubmitted) {
          await submitSurveyRequest(
            client,
            id,
            rawReason || 'Resubmitted after amendment',
          )
        }

        return redirect(routes.requests.detail.href({ id }))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
          notFoundResponse: () => notFoundResponse(context, 'Survey request not found'),
        })
        if (protocolResponse) return protocolResponse

        let lookups = await loadSurveyFormLookups(client)
        let orgContacts = await loadOrgContactPrefills(client, req.org_id)
        return render(
          context,
          <NewSurveyRequestPage
            csrf={getCsrfToken(context)}
            mode="edit"
            requestId={req.id}
            requestNo={req.request_no}
            requestStatus={req.status}
            rowVersion={req.row_version}
            ships={lookups.ships || []}
            orgs={lookups.orgs || []}
            orgContacts={orgContacts}
            periodicalByShip={lookups.periodicalByShip}
            nonPeriodicalSurveys={lookups.nonPeriodicalSurveys}
            docSurveys={lookups.docSurveys}
            values={{
              request_kind: req.request_kind,
              ship_id: req.ship_id ?? undefined,
              org_id: req.org_id,
              port_name: rawPortName ?? req.port_name,
              port_country: rawPortCountry ?? req.port_country,
              port_code: rawPortCode ?? req.port_code ?? undefined,
              estimated_arrival: rawEstimatedArrival ?? req.estimated_arrival.slice(0, 16),
              estimated_departure: rawEstimatedDeparture ?? req.estimated_departure.slice(0, 16),
              survey_types: rawSurveyTypes.length > 0 ? rawSurveyTypes : req.survey_types,
              scope_description: rawScopeDescription ?? req.scope_description ?? undefined,
              agent_name: rawAgentName ?? req.agent_contact?.name ?? undefined,
              agent_email: rawAgentEmail ?? req.agent_contact?.email ?? undefined,
              agent_phone: rawAgentPhone ?? req.agent_contact?.phone ?? undefined,
              additional_emails: rawAdditionalEmails ?? (req.additional_emails ?? []).join('; '),
              reason: rawReason ?? undefined,
            }}
            error={
              error instanceof ValidationError
                ? Object.values(error.fields)[0] ?? error.message
                : safeActionError(error, 'Failed to update survey request')
            }
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
    async recall(context) {
      let auth = requireRole(context, SURVEY_REQUEST_ROLES)
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        let expectedVersion = requireRowVersion(form)
        await recallSurveyRequest(client, id, expectedVersion, reason)
        return redirect(routes.requests.detail.href({ id }))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
          notFoundResponse: () => notFoundResponse(context, 'Survey request not found'),
        })
        if (protocolResponse) return protocolResponse

        let detail = await loadSurveyDetail(client, id, { includeAudit: false })
        if (!detail) return notFoundResponse(context, 'Survey request not found')
        return render(
          context,
          <SurveyDetailPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            request={detail.request}
            versions={detail.versions}
            jobs={detail.jobs ?? []}
            error={safeActionError(error, 'Could not recall survey request')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
    async cancel(context) {
      let auth = requireRole(context, SURVEY_REQUEST_ROLES)
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let reason = validateReason(optionalText(form, 'reason') ?? '')
        let expectedVersion = requireRowVersion(form)
        await cancelSurveyRequest(client, id, expectedVersion, reason)
        return redirect(routes.requests.detail.href({ id }))
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
          notFoundResponse: () => notFoundResponse(context, 'Survey request not found'),
        })
        if (protocolResponse) return protocolResponse

        let detail = await loadSurveyDetail(client, id, { includeAudit: false })
        if (!detail) return notFoundResponse(context, 'Survey request not found')
        return render(
          context,
          <SurveyDetailPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            request={detail.request}
            versions={detail.versions}
            jobs={detail.jobs ?? []}
            error={safeActionError(error, 'Could not cancel survey request')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
  },
})
