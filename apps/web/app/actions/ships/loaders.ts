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
    client.select('ships', params),
    client.select('vessel_types_iacs', { order: 'code.asc' }),
  ])
  let availableTypes = typeRows.map((t) => ({ code: t.code, name: t.name }))
  return { ships, availableTypes }
}

export async function loadShipDetail(
  client: PgrstClient,
  id: string,
): Promise<ShipDetailData | null> {
  return client.rpc('ship_detail', { p_ship_id: id }) as Promise<ShipDetailData | null>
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
    client.select('certificate_types', { order: 'description.asc,code.asc' }),
    client.select('classification_societies', { order: 'name.asc,code.asc' }),
    client.select('certificate_statuses', { order: 'code.asc' }),
    client.select('certificate_validity_types', { order: 'code.asc' }),
    client.select('certificate_categories', { order: 'code.asc' }),
    client.select('certificate_internal_categories', { order: 'code.asc' }),
    client.select('survey_audit_catalog', {
      item_kind: 'eq.survey',
      is_periodical: 'eq.true',
      has_window_period: 'eq.true',
      order: 'name.asc,code.asc',
    }),
    client.select('survey_audit_statuses', { order: 'code.asc' }),
  ])

  return {
    certificateTypes,
    classificationSocieties,
    certificateStatuses,
    certificateValidityTypes,
    certificateCategories,
    certificateInternalCategories,
    surveyAuditCatalog,
    surveyAuditStatuses,
  }
}

export async function loadShipOfficeUnits(client: PgrstClient) {
  return client.select('org_units', {
    unit_type: 'in.(station,regional_office)',
    active: 'eq.true',
    order: 'unit_type.asc,name.asc',
  })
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
    client.select('flags', { order: 'fullname.asc,code.asc' }),
    client.select('vessel_types_iacs', { order: 'code.asc' }),
    client.select('vessel_types_mms', { order: 'code.asc' }),
    client.select('ship_statuses', { order: 'code.asc' }),
    client.select('administration_types', { order: 'code.asc' }),
    client.select('classification_societies', { order: 'name.asc,code.asc' }),
    client.select('class_statuses', { order: 'code.asc' }),
    client.select('org_units', { unit_type: 'eq.mts_centre', active: 'eq.true', order: 'name.asc' }),
    loadShipOfficeUnits(client),
    client.select('organizations', { status: 'eq.active', order: 'name.asc' }),
  ])

  return {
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
  }
}
