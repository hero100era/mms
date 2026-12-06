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
