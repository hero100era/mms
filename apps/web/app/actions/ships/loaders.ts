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
  let allShips = (await client.select('ships', { order: 'name.asc' })) ?? []

  let typeMap = new Map<string, string>()
  for (let ship of allShips) {
    if (ship.type_iacs) {
      typeMap.set(ship.type_iacs, ship.type_iacs_name ?? ship.type_iacs)
    }
  }
  let availableTypes = Array.from(typeMap.entries())
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([code, name]) => ({ code, name }))

  let query = filters.q.trim().toLowerCase()
  let ships = allShips.filter((ship) => {
    if (filters.status !== 'all' && ship.status !== filters.status) {
      return false
    }
    if (filters.typeIacs !== 'all' && ship.type_iacs !== filters.typeIacs) {
      return false
    }
    if (query.length > 0) {
      let haystack = [
        ship.name,
        ship.imo_number,
        ship.class_number != null ? String(ship.class_number) : '',
        ship.call_sign ?? '',
        ship.mmsi_number ?? '',
        ship.port_of_registry ?? '',
        ship.flag_code ?? '',
        ship.flag_name ?? '',
      ]
        .join(' ')
        .toLowerCase()
      if (!haystack.includes(query)) {
        return false
      }
    }
    return true
  })

  return { ships, availableTypes }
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
