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
import type { NonPeriodicalCatalogOption, PeriodicalScheduleOption } from './types.ts'

export interface SurveyDetailResult {
  request: SurveyRequestRow
  documents: DocumentRow[]
  versions: DocumentVersionRow[]
  auditEvents: AuditEventRow[]
  stations: OrgUnitRow[]
}

export async function loadSurveyDetail(
  client: PgrstClient,
  id: string,
  options?: { includeStations?: boolean; includeAudit?: boolean },
): Promise<SurveyDetailResult | null> {
  let requests = await client.select('survey_requests', { id: `eq.${id}` })

  if (requests.length === 0) {
    return null
  }
  let request = requests[0]!

  let docsPromise = client.select('documents', {
    entity_type: 'eq.survey_request',
    entity_id: `eq.${id}`,
  })

  let stationsPromise = options?.includeStations
    ? client.select('org_units', {
        unit_type: 'in.(station,regional_office)',
        active: 'eq.true',
        order: 'unit_type.asc,name.asc',
      })
    : Promise.resolve([])

  let auditEventsPromise =
    options?.includeAudit !== false
      ? client.select('audit_events', {
          subject_id: `eq.${id}`,
          order: 'occurred_at.desc',
        })
      : Promise.resolve([])

  let docs = await docsPromise
  let docIds = docs.map((document) => document.id)

  let versionsPromise =
    docIds.length > 0
      ? client.select('document_versions', {
          document_id: `in.(${docIds.join(',')})`,
          order: 'revision_no.desc',
        })
      : Promise.resolve([])

  let [stations, auditEvents, versions] = await Promise.all([
    stationsPromise,
    auditEventsPromise,
    versionsPromise,
  ])

  return {
    request,
    documents: docs,
    versions,
    auditEvents,
    stations,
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
    if (!sa.next_due_date || (!sa.range_from_date && !sa.range_to_date)) continue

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
      nextDueDate: formatDate(sa.next_due_date),
      rangeFromDate: sa.range_from_date ? formatDate(sa.range_from_date) : null,
      rangeToDate: sa.range_to_date ? formatDate(sa.range_to_date) : null,
      statusLabel: win.label,
      tone: win.tone,
    })
    periodicalByShip[sa.ship_id] = list
  }

  let nonPeriodicalSurveys: NonPeriodicalCatalogOption[] = catalogSurveys
    .filter((item) => item.item_kind === 'survey' && item.is_periodical === false)
    .map((item) => ({
      id: item.id,
      code: item.code,
      name: item.name,
      description: item.description,
    }))

  return { periodicalByShip, nonPeriodicalSurveys }
}

export async function loadSurveyFormLookups(client: PgrstClient) {
  let [ships, orgs, catalogSurveys, docCatalog, shipSurveyAudits] = await Promise.all([
    client.select('ships', { order: 'name.asc' }),
    client.select('organizations', { order: 'name.asc' }),
    client.select('survey_audit_catalog', {
      item_kind: 'eq.survey',
      is_periodical: 'eq.false',
      order: 'name.asc,code.asc',
    }),
    client.select('survey_audit_catalog', {
      item_kind: 'eq.doc',
      order: 'name.asc,code.asc',
    }),
    client.select('ship_survey_audits', {
      is_active: 'eq.true',
      order: 'next_due_date.asc',
    }),
  ])

  let { periodicalByShip, nonPeriodicalSurveys } = buildSurveyTypeOptions(
    shipSurveyAudits,
    catalogSurveys,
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
