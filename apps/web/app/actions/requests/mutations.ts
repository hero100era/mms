import type { PgrstClient } from '@mms/pgrst-client'

export interface CreateSurveyRequestInput {
  shipId: string | null
  orgId: string
  portName: string
  portCountry: string
  portCode: string | null
  estimatedArrival: string
  estimatedDeparture: string
  surveyTypes: string[]
  scopeDescription: string | null
  agentContact: Record<string, unknown>
  requestKind: 'ship' | 'doc'
  additionalEmails: string[]
}

export interface UpdateSurveyRequestInput {
  requestId: string
  expectedRowVersion: number
  portName?: string | null
  portCountry?: string | null
  portCode?: string | null
  estimatedArrival?: string | null
  estimatedDeparture?: string | null
  surveyTypes?: string[] | null
  scopeDescription?: string | null
  agentContact?: Record<string, unknown> | null
  additionalEmails?: string[] | null
  officeUnitId?: string | null
  reason?: string | null
}

export function createSurveyRequest(
  client: PgrstClient,
  input: CreateSurveyRequestInput,
): Promise<string> {
  return client.rpc('survey_request_create', {
    p_ship_id: input.shipId,
    p_org_id: input.orgId,
    p_office_unit_id: null,
    p_port_name: input.portName,
    p_port_country: input.portCountry,
    p_port_code: input.portCode,
    p_estimated_arrival: input.estimatedArrival,
    p_estimated_departure: input.estimatedDeparture,
    p_survey_types: input.surveyTypes,
    p_scope_description: input.scopeDescription,
    p_agent_contact: input.agentContact,
    p_request_kind: input.requestKind,
    p_additional_emails: input.additionalEmails,
  })
}

export function updateSurveyRequest(
  client: PgrstClient,
  input: UpdateSurveyRequestInput,
): Promise<string> {
  return client.rpc('survey_request_update', {
    p_id: input.requestId,
    p_expected_row_version: input.expectedRowVersion,
    p_port_name: input.portName ?? null,
    p_port_country: input.portCountry ?? null,
    p_port_code: input.portCode ?? null,
    p_estimated_arrival: input.estimatedArrival ?? null,
    p_estimated_departure: input.estimatedDeparture ?? null,
    p_survey_types: input.surveyTypes ?? null,
    p_scope_description: input.scopeDescription ?? null,
    p_agent_contact: input.agentContact ?? null,
    p_additional_emails: input.additionalEmails ?? null,
    p_office_unit_id: input.officeUnitId ?? null,
    p_reason: input.reason ?? null,
  })
}

export function submitSurveyRequest(
  client: PgrstClient,
  requestId: string,
  reason: string,
): Promise<string> {
  return client.rpc('survey_request_submit', {
    p_id: requestId,
    p_reason: reason,
  })
}

export function recallSurveyRequest(
  client: PgrstClient,
  requestId: string,
  expectedRowVersion: number,
  reason: string,
): Promise<string> {
  return client.rpc('survey_request_recall', {
    p_id: requestId,
    p_expected_row_version: expectedRowVersion,
    p_reason: reason,
  })
}

export function cancelSurveyRequest(
  client: PgrstClient,
  requestId: string,
  expectedRowVersion: number,
  reason: string,
): Promise<string> {
  return client.rpc('survey_request_cancel', {
    p_id: requestId,
    p_expected_row_version: expectedRowVersion,
    p_reason: reason,
  })
}
