import type {
  PgrstClient,
  ShipBreakdownNodeParticularRow,
  ShipBreakdownNodeRow,
  ShipBreakdownRow,
  ShipCertificateRow,
  ShipClassNotationRow,
  ShipFindingCommentRow,
  ShipPartyRow,
  ShipRow,
  ShipSurveyAuditRow,
  SurveyRequestRow,
} from '@mms/pgrst-client'

import type { ShipsFilterState } from './types.ts'

export interface ShipDetailData {
  ship: ShipRow
  parties: ShipPartyRow[]
  notations: ShipClassNotationRow[]
  certificates: ShipCertificateRow[]
  surveyAudits: ShipSurveyAuditRow[]
  findings: ShipFindingCommentRow[]
  breakdowns: ShipBreakdownRow[]
  breakdownNodes: ShipBreakdownNodeRow[]
  breakdownParticulars: ShipBreakdownNodeParticularRow[]
  surveyRequests: SurveyRequestRow[]
}

export async function loadShipsList(
  client: PgrstClient,
  filters: ShipsFilterState,
): Promise<{ ships: ShipRow[]; availableTypes: Array<{ code: string; name: string }> }> {
  // Filtering belongs in PostgREST: reading every vessel into the web tier to discard
  // most of them makes the page linearly more expensive as the fleet grows, and an
  // unbounded select can exceed the body limit before the browser sees a row.
  let params: Record<string, string> = {
    order: 'name.asc',
    limit: String(filters.limit),
    offset: String(filters.offset),
  }
  if (filters.status !== 'all') params.status = `eq.${filters.status}`
  if (filters.typeIacs !== 'all') params.type_iacs = `eq.${filters.typeIacs}`
  if (filters.q) {
    // PostgREST's `or` takes one predicate expression; strip delimiters, quotes,
    // and wildcards so the user's term cannot alter filter structure or trigger full scans.
    let term = filters.q.replace(/[(),\\."*_%]/g, ' ').trim()
    if (term) {
      params.or = `(name.ilike.*${term}*,imo_number.ilike.*${term}*,call_sign.ilike.*${term}*,mmsi_number.ilike.*${term}*,port_of_registry.ilike.*${term}*)`
    }
  }

  // The type dropdown is reference data, not a summary of the current page. Read the
  // catalogue view instead of deriving it from whichever ships happen to be returned.
  let [ships, typeRows] = await Promise.all([
    client.select('ships', params).catch((err) => {
      console.error('loadShipsList query failed:', err)
      return []
    }),
    client.select('vessel_types_iacs', { order: 'code.asc' }).catch(() => []),
  ])
  let availableTypes = (typeRows ?? []).map((t) => ({ code: t.code, name: t.name }))
  return { ships: ships ?? [], availableTypes }
}

export async function loadShipDetail(
  client: PgrstClient,
  id: string,
): Promise<ShipDetailData | null> {
  let ships: ShipRow[] = []
  try {
    ships = await client.select('ships', { id: `eq.${id}` })
  } catch {
    return null
  }

  if (!ships || ships.length === 0) {
    return null
  }

  let ship = ships[0]!
  let [
    parties,
    notations,
    certificates,
    surveyAudits,
    findings,
    breakdowns,
    breakdownNodes,
    breakdownParticulars,
    surveyRequests,
  ] = await Promise.all([
    client.select('ship_parties', { ship_id: `eq.${id}`, order: 'party_role.asc' }).catch(() => []),
    client
      .select('ship_class_notations', { ship_id: `eq.${id}`, order: 'display_order.asc' })
      .catch(() => []),
    client
      .select('ship_certificates', { ship_id: `eq.${id}`, order: 'expiry_date.asc' })
      .catch(() => []),
    client
      .select('ship_survey_audits', { ship_id: `eq.${id}`, order: 'next_due_date.asc' })
      .catch(() => []),
    client
      .select('ship_finding_comments', { ship_id: `eq.${id}`, order: 'date_issued.desc' })
      .catch(() => []),
    client
      .select('ship_breakdowns', { ship_id: `eq.${id}`, order: 'revision.desc' })
      .catch(() => []),
    client
      .select('ship_breakdown_nodes', { ship_id: `eq.${id}`, order: 'level.asc,sort_order.asc' })
      .catch(() => []),
    client
      .select('ship_breakdown_node_particulars', { ship_id: `eq.${id}`, order: 'sort_order.asc' })
      .catch(() => []),
    client
      .select('survey_requests', { ship_id: `eq.${id}`, order: 'created_at.desc' })
      .catch(() => []),
  ])

  return {
    ship,
    parties: parties ?? [],
    notations: notations ?? [],
    certificates: certificates ?? [],
    surveyAudits: surveyAudits ?? [],
    findings: findings ?? [],
    breakdowns: breakdowns ?? [],
    breakdownNodes: breakdownNodes ?? [],
    breakdownParticulars: breakdownParticulars ?? [],
    surveyRequests: surveyRequests ?? [],
  }
}

export async function loadShipScheduleLookups(client: PgrstClient) {
  let [
    certificateTypes,
    classificationSocieties,
    certificateStatuses,
    certificateValidityTypes,
    certificateCategories,
    certificateInternalCategories,
    surveyAuditCatalog,
    surveyAuditStatuses,
  ] = await Promise.all([
    client.select('certificate_types', { order: 'description.asc,code.asc' }).catch(() => []),
    client.select('classification_societies', { order: 'name.asc,code.asc' }).catch(() => []),
    client.select('certificate_statuses', { order: 'code.asc' }).catch(() => []),
    client.select('certificate_validity_types', { order: 'code.asc' }).catch(() => []),
    client.select('certificate_categories', { order: 'code.asc' }).catch(() => []),
    client.select('certificate_internal_categories', { order: 'code.asc' }).catch(() => []),
    client
      .select('survey_audit_catalog', {
        item_kind: 'eq.survey',
        is_periodical: 'eq.true',
        has_window_period: 'eq.true',
        order: 'name.asc,code.asc',
      })
      .catch(() => []),
    client.select('survey_audit_statuses', { order: 'code.asc' }).catch(() => []),
  ])

  return {
    certificateTypes: certificateTypes ?? [],
    classificationSocieties: classificationSocieties ?? [],
    certificateStatuses: certificateStatuses ?? [],
    certificateValidityTypes: certificateValidityTypes ?? [],
    certificateCategories: certificateCategories ?? [],
    certificateInternalCategories: certificateInternalCategories ?? [],
    surveyAuditCatalog: surveyAuditCatalog ?? [],
    surveyAuditStatuses: surveyAuditStatuses ?? [],
  }
}

export async function loadShipOfficeUnits(client: PgrstClient) {
  let officeUnits = await client
    .select('org_units', {
      unit_type: 'in.(station,regional_office)',
      active: 'eq.true',
      order: 'unit_type.asc,name.asc',
    })
    .catch(() => [])
  return officeUnits ?? []
}

export async function loadShipRegistrationLookups(client: PgrstClient) {
  let [
    flags,
    vesselTypesIacs,
    vesselTypesMms,
    shipStatuses,
    administrationTypes,
    classificationSocieties,
    classStatuses,
    mtsUnits,
    officeUnits,
    organizations,
  ] = await Promise.all([
    client.select('flags', { order: 'fullname.asc,code.asc' }).catch(() => []),
    client.select('vessel_types_iacs', { order: 'code.asc' }).catch(() => []),
    client.select('vessel_types_mms', { order: 'code.asc' }).catch(() => []),
    client.select('ship_statuses', { order: 'code.asc' }).catch(() => []),
    client.select('administration_types', { order: 'code.asc' }).catch(() => []),
    client.select('classification_societies', { order: 'name.asc,code.asc' }).catch(() => []),
    client.select('class_statuses', { order: 'code.asc' }).catch(() => []),
    client
      .select('org_units', { unit_type: 'eq.mts_centre', active: 'eq.true', order: 'name.asc' })
      .catch(() => []),
    loadShipOfficeUnits(client),
    client.select('organizations', { status: 'eq.active', order: 'name.asc' }).catch(() => []),
  ])

  return {
    flags: flags ?? [],
    vesselTypesIacs: vesselTypesIacs ?? [],
    vesselTypesMms: vesselTypesMms ?? [],
    shipStatuses: shipStatuses ?? [],
    administrationTypes: administrationTypes ?? [],
    classificationSocieties: classificationSocieties ?? [],
    classStatuses: classStatuses ?? [],
    mtsUnits: mtsUnits ?? [],
    officeUnits,
    organizations: organizations ?? [],
  }
}
