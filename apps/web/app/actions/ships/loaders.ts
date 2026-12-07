import type {
  ClassificationSocietyRow,
  OrgUnitRow,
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

import { getCachedCatalog } from '../catalog-cache.ts'
import { FLEET_MANAGER_ROLE_SET } from '../roles.ts'
import type { ShipScheduleLookups, ShipsFilterState } from './types.ts'

export interface ShipSchedulePermissions {
  canSetResponsibleOffice: boolean
  canSetClassificationSociety: boolean
  canAddCertificate: boolean
  canAddSurveyAudit: boolean
}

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
  // R-07: append unique `id.asc` tie-breaker so pagination is deterministic across
  // ships sharing the same name.
  let params: Record<string, string> = {
    order: 'name.asc,id.asc',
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
    getCachedCatalog('vessel_types_iacs', () => client.select('vessel_types_iacs', { order: 'code.asc' })),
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
    getCachedCatalog('certificate_types', () => client.select('certificate_types', { order: 'description.asc,code.asc' })),
    getCachedCatalog('classification_societies', () => client.select('classification_societies', { order: 'name.asc,code.asc' })),
    getCachedCatalog('certificate_statuses', () => client.select('certificate_statuses', { order: 'code.asc' })),
    getCachedCatalog('certificate_validity_types', () => client.select('certificate_validity_types', { order: 'code.asc' })),
    getCachedCatalog('certificate_categories', () => client.select('certificate_categories', { order: 'code.asc' })),
    getCachedCatalog('certificate_internal_categories', () => client.select('certificate_internal_categories', { order: 'code.asc' })),
    getCachedCatalog('survey_audit_catalog:periodical', () => client.select('survey_audit_catalog', {
      item_kind: 'eq.survey',
      is_periodical: 'eq.true',
      has_window_period: 'eq.true',
      order: 'name.asc,code.asc',
    })),
    getCachedCatalog('survey_audit_statuses', () => client.select('survey_audit_statuses', { order: 'code.asc' })),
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

/**
 * Evaluates ship mutation capabilities against the DB authority and unit-scope rules
 * so the detail page only renders forms the caller can actually submit.
 */
export async function loadShipSchedulePermissions(
  client: PgrstClient,
  ship: Pick<ShipRow, 'responsible_office_unit_id'>,
  activeRole: string,
): Promise<ShipSchedulePermissions> {
  if (!FLEET_MANAGER_ROLE_SET.has(activeRole)) {
    return {
      canSetResponsibleOffice: false,
      canSetClassificationSociety: false,
      canAddCertificate: false,
      canAddSurveyAudit: false,
    }
  }

  let targetUnitId = ship.responsible_office_unit_id ?? null
  let [officeAuth, societyAuth, certAuth, surveyAuth, assignments] = await Promise.all([
    client.rpc('explain_authority', {
      p_action_code: 'fleet.ship.responsible_office.set',
      p_unit_id: targetUnitId,
    }),
    client.rpc('explain_authority', {
      p_action_code: 'fleet.ship.classification_society.set',
      p_unit_id: targetUnitId,
    }),
    client.rpc('explain_authority', {
      p_action_code: 'certificate.issue',
      p_unit_id: targetUnitId,
    }),
    client.rpc('explain_authority', {
      p_action_code: 'fleet.survey_audit.create',
      p_unit_id: targetUnitId,
    }),
    targetUnitId === null ? client.rpc('my_assignments', {}) : Promise.resolve(null),
  ])

  let hasScope =
    targetUnitId !== null ||
    Boolean(assignments?.some((a) => a.db_role === activeRole && a.scope_type === 'global'))

  return {
    canSetResponsibleOffice: Boolean(officeAuth[0]?.allowed) && hasScope,
    canSetClassificationSociety: Boolean(societyAuth[0]?.allowed) && hasScope,
    canAddCertificate: Boolean(certAuth[0]?.allowed) && hasScope,
    canAddSurveyAudit: Boolean(surveyAuth[0]?.allowed) && hasScope,
  }
}

export async function loadShipDetailViewData(
  client: PgrstClient,
  ship: Pick<ShipRow, 'responsible_office_unit_id'>,
  activeRole: string,
): Promise<{
  permissions: ShipSchedulePermissions
  lookups?: ShipScheduleLookups
  officeUnits?: OrgUnitRow[]
  classificationSocieties?: ClassificationSocietyRow[]
}> {
  let permissions = await loadShipSchedulePermissions(client, ship, activeRole)
  let needsLookups = permissions.canAddCertificate || permissions.canAddSurveyAudit
  let [lookups, officeUnits, classificationSocieties] = await Promise.all([
    needsLookups ? loadShipScheduleLookups(client) : Promise.resolve(undefined),
    permissions.canSetResponsibleOffice ? loadShipOfficeUnits(client) : Promise.resolve(undefined),
    permissions.canSetClassificationSociety && !needsLookups
      ? getCachedCatalog('classification_societies', () =>
          client.select('classification_societies', { order: 'name.asc,code.asc' }),
        )
      : Promise.resolve(undefined),
  ])
  return {
    permissions,
    lookups,
    officeUnits,
    classificationSocieties: lookups?.classificationSocieties ?? classificationSocieties,
  }
}

export async function loadShipRegistrationLookups(client: PgrstClient) {
  // R-05: global immutable reference catalogs share the TTL single-flight cache;
  // mutable / RLS-scoped datasets (org_units, organizations) are always fetched fresh.
  let [
    flags,
    vesselTypesIacs,
    vesselTypesMms,
    shipStatuses,
    administrationTypes,
    classificationSocieties,
    classStatuses,
    officeUnits,
    organizations,
  ] = await Promise.all([
    getCachedCatalog('flags', () => client.select('flags', { order: 'fullname.asc,code.asc' })),
    getCachedCatalog('vessel_types_iacs', () => client.select('vessel_types_iacs', { order: 'code.asc' })),
    getCachedCatalog('vessel_types_mms', () => client.select('vessel_types_mms', { order: 'code.asc' })),
    getCachedCatalog('ship_statuses', () => client.select('ship_statuses', { order: 'code.asc' })),
    getCachedCatalog('administration_types', () => client.select('administration_types', { order: 'code.asc' })),
    getCachedCatalog('classification_societies', () => client.select('classification_societies', { order: 'name.asc,code.asc' })),
    getCachedCatalog('class_statuses', () => client.select('class_statuses', { order: 'code.asc' })),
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
    officeUnits,
    organizations,
  }
}
