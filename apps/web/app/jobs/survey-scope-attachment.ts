import type { MailAttachment } from './dev-mailbox.ts'

export interface SurveyScopeItem {
  code: string
  name?: string | null
  description?: string | null
}

export interface SurveyScopePayload {
  request_id?: unknown
  request_no?: unknown
  request_kind?: unknown
  is_resubmission?: unknown
  ship_name?: unknown
  ship_imo_number?: unknown
  org_name?: unknown
  station_name?: unknown
  port_name?: unknown
  port_country?: unknown
  port_code?: unknown
  estimated_arrival?: unknown
  estimated_departure?: unknown
  survey_items?: unknown
  scope_description?: unknown
  agent_contact?: unknown
  reason?: unknown
}

function asText(val: unknown): string {
  if (val === null || val === undefined) return ''
  return String(val).trim()
}

/** Sanitizes single-line header/metadata fields by collapsing CR/LF and runs of whitespace. */
export function sanitizeSingleLine(val: unknown): string {
  return asText(val).replace(/[\r\n]+/g, ' ').replace(/\s+/g, ' ').trim()
}

function formatUtc(val: unknown): string {
  let raw = asText(val)
  if (!raw) return '—'
  let date = new Date(raw)
  if (Number.isNaN(date.getTime())) return raw
  return `${date.toISOString().slice(0, 16).replace('T', ' ')} UTC`
}

function sanitizeFileSlug(raw: string): string {
  let cleaned = raw.replace(/[^A-Za-z0-9._-]+/g, '-').replace(/^-+|-+$/g, '')
  return cleaned || 'request'
}

/** Builds a plain-text requested survey scope attachment for submitted request notifications. */
export function buildSurveyScopeAttachment(payload: SurveyScopePayload): MailAttachment {
  let requestNo = sanitizeSingleLine(payload.request_no) || 'SURVEY-REQUEST'
  let requestKind = sanitizeSingleLine(payload.request_kind) === 'doc' ? 'doc' : 'ship'
  let isResubmission = payload.is_resubmission === true
  let shipName = sanitizeSingleLine(payload.ship_name)
  let shipImo = sanitizeSingleLine(payload.ship_imo_number)
  let orgName = sanitizeSingleLine(payload.org_name) || '—'
  let stationName = sanitizeSingleLine(payload.station_name) || '—'
  let portName = sanitizeSingleLine(payload.port_name) || '—'
  let portCountry = sanitizeSingleLine(payload.port_country)
  let portCode = sanitizeSingleLine(payload.port_code)
  let eta = formatUtc(payload.estimated_arrival)
  let etd = formatUtc(payload.estimated_departure)
  let scopeDescription = asText(payload.scope_description)
  let reason = asText(payload.reason) || 'Submitted for station triage'

  let surveyItems: SurveyScopeItem[] = []
  if (Array.isArray(payload.survey_items)) {
    for (let item of payload.survey_items) {
      if (item && typeof item === 'object') {
        let rec = item as Record<string, unknown>
        let code = sanitizeSingleLine(rec.code)
        if (code) {
          surveyItems.push({
            code,
            name: sanitizeSingleLine(rec.name) || null,
            description: sanitizeSingleLine(rec.description) || null,
          })
        }
      }
    }
  }

  let agent =
    payload.agent_contact && typeof payload.agent_contact === 'object'
      ? (payload.agent_contact as Record<string, unknown>)
      : {}
  let agentName = sanitizeSingleLine(agent.name)
  let agentEmail = sanitizeSingleLine(agent.email)
  let agentPhone = sanitizeSingleLine(agent.phone)

  let portLine = portCountry ? `${portName}, ${portCountry}` : portName
  if (portCode) portLine += ` (${portCode})`

  let lines: string[] = [
    'MMS Survey Request — Requested Survey Scope',
    '===========================================',
    '',
    `Request No: ${requestNo}`,
    `Request Type: ${requestKind === 'doc' ? 'Company DOC Audit' : 'Vessel Survey'}`,
    `Status: ${isResubmission ? 'Resubmitted (Clarification Provided)' : 'Submitted'}`,
    `Requesting Organization: ${orgName}`,
    `Attending Station: ${stationName}`,
  ]

  if (requestKind === 'ship') {
    let vesselLabel = shipName || '—'
    if (shipImo) vesselLabel += ` (IMO ${shipImo})`
    lines.push(`Vessel: ${vesselLabel}`)
  }

  lines.push(
    `Port: ${portLine}`,
    `Estimated Arrival (ETA): ${eta}`,
    `Estimated Departure (ETD): ${etd}`,
    '',
    'Requested Survey Scope',
    '----------------------',
  )

  if (surveyItems.length === 0) {
    lines.push('- None specified')
  } else {
    for (let item of surveyItems) {
      let label = item.name ? `${item.name} (${item.code})` : item.code
      if (item.description && item.description !== item.name) {
        label += ` — ${item.description}`
      }
      lines.push(`- ${label}`)
    }
  }

  lines.push(
    '',
    'Scope Description / Special Instructions',
    '----------------------------------------',
    scopeDescription || 'None provided.',
  )

  if (agentName || agentEmail || agentPhone) {
    lines.push(
      '',
      'Local Port Agent Contact',
      '------------------------',
      `Name: ${agentName || '—'}`,
      `Email: ${agentEmail || '—'}`,
      `Phone: ${agentPhone || '—'}`,
    )
  }

  lines.push('', 'Submission Note', '---------------', reason, '')

  return {
    filename: `survey-scope-${sanitizeFileSlug(requestNo)}.txt`,
    contentType: 'text/plain; charset=utf-8',
    content: lines.join('\n'),
  }
}
