import type {
  AuditEventRow,
  DocumentRow,
  DocumentVersionRow,
  OrgUnitRow,
  PgrstClient,
  ShipSurveyAuditRow,
  SurveyAuditCatalogRow,
  SurveyRequestRow,
} from '@mms/pgrst-client'
import { evaluateSurveyScheduleWindow, formatDate } from '../ships/presenters.ts'
import type {
  LinkedClassAdmissionSummary,
  LinkedJobSummary,
  NonPeriodicalCatalogOption,
  OrgContactPrefill,
  PeriodicalScheduleOption,
} from './types.ts'

export interface SurveyDetailResult {
  request: SurveyRequestRow
  documents: DocumentRow[]
  versions: DocumentVersionRow[]
  auditEvents: AuditEventRow[]
  stations: OrgUnitRow[]
  jobs?: LinkedJobSummary[]
  classAdmission?: LinkedClassAdmissionSummary | null
}

export async function loadSurveyDetail(
  client: PgrstClient,
  id: string,
  options?: { includeStations?: boolean; includeAudit?: boolean },
): Promise<SurveyDetailResult | null> {
  return client.rpc('survey_request_detail', {
    p_request_id: id,
    p_include_stations: Boolean(options?.includeStations),
    p_include_audit: options?.includeAudit !== false,
  }) as Promise<SurveyDetailResult | null>
}

export async function loadOrgContactPrefills(
  client: PgrstClient,
  orgId: string | null | undefined,
): Promise<OrgContactPrefill[]> {
  if (!orgId) return []
  try {
    let members = await client.rpc('org_members', { p_org_id: orgId })
    if (!Array.isArray(members)) return []
    return members
      .filter(
        (m) =>
          m.notify_survey_updates ||
          m.maritime_designation === 'port_agent' ||
          m.maritime_designation === 'technical_superintendent' ||
          m.maritime_designation === 'dpa',
      )
      .map((m) => ({
        displayName: m.display_name || '',
        email: m.work_email || m.login_email || '',
        phone: m.work_phone || m.emergency_phone_24h || '',
        designation: m.maritime_designation || 'general',
        notifySurveyUpdates: Boolean(m.notify_survey_updates),
      }))
      .filter((c) => c.displayName.length > 0 || c.email.length > 0)
  } catch {
    return []
  }
}

export function buildSurveyTypeOptions(
  shipSurveyAudits: ShipSurveyAuditRow[],
  catalogSurveys: SurveyAuditCatalogRow[],
  now: Date = new Date(),
): {
  periodicalByShip: Record<string, PeriodicalScheduleOption[]>
  nonPeriodicalSurveys: NonPeriodicalCatalogOption[]
} {
  let periodicalByShip: Record<string, PeriodicalScheduleOption[]> = {}
  let seenByShip = new Map<string, Set<string>>()

  for (let sa of shipSurveyAudits) {
    if (!sa.ship_id || sa.is_active === false) continue
    if (sa.item_kind === 'audit' || sa.item_kind === 'doc') continue
    if (sa.survey_catalog_is_periodical === false) continue
    if (!sa.due_date || (!sa.window_from && !sa.window_to)) continue

    let win = evaluateSurveyScheduleWindow(sa, now)
    if (!win.requestable || win.tone === 'neutral') continue

    let code = (sa.survey_catalog_code ?? sa.description).trim().slice(0, 64)
    if (!code) continue

    let seen = seenByShip.get(sa.ship_id)
    if (!seen) {
      seen = new Set<string>()
      seenByShip.set(sa.ship_id, seen)
    }
    if (seen.has(code)) continue
    seen.add(code)

    let list = periodicalByShip[sa.ship_id] ?? []
    list.push({
      id: sa.id,
      shipId: sa.ship_id,
      code,
      description: sa.description,
      nextDueDate: formatDate(sa.due_date),
      rangeFromDate: sa.window_from ? formatDate(sa.window_from) : null,
      rangeToDate: sa.window_to ? formatDate(sa.window_to) : null,
      statusLabel: win.label,
      tone: win.tone,
    })
    periodicalByShip[sa.ship_id] = list
  }

  let nonPeriodicalSurveys: NonPeriodicalCatalogOption[] = catalogSurveys
    .filter(
      (item) =>
        (item.item_kind === 'survey' && item.is_periodical === false) || item.item_kind === 'audit',
    )
    .map((item) => ({
      id: item.id,
      code: item.code,
      name: item.name,
      description: item.description,
    }))

  return { periodicalByShip, nonPeriodicalSurveys }
}

export async function loadSurveyFormLookups(client: PgrstClient) {
  let [ships, orgs, catalogSurveys, shipAuditCatalog, docCatalog, shipSurveyAudits] = await Promise.all([
    client.select('ships', { order: 'name.asc' }),
    client.select('organizations', { order: 'name.asc' }),
    client.select('survey_audit_catalog', {
      item_kind: 'eq.survey',
      is_periodical: 'eq.false',
      order: 'name.asc,code.asc',
    }),
    client.select('survey_audit_catalog', {
      item_kind: 'eq.audit',
      order: 'name.asc,code.asc',
    }),
    client.select('survey_audit_catalog', {
      item_kind: 'eq.doc',
      order: 'name.asc,code.asc',
    }),
    client.select('ship_survey_audits', {
      is_active: 'eq.true',
      order: 'due_date.asc',
    }),
  ])

  let { periodicalByShip, nonPeriodicalSurveys } = buildSurveyTypeOptions(
    shipSurveyAudits,
    [...catalogSurveys, ...shipAuditCatalog],
  )

  let docSurveys: NonPeriodicalCatalogOption[] = docCatalog.map((item) => ({
    id: item.id,
    code: item.code,
    name: item.name,
    description: item.description,
  }))

  return {
    ships,
    orgs,
    periodicalByShip,
    nonPeriodicalSurveys,
    docSurveys,
  }
}
