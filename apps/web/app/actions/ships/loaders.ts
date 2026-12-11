import type {
  ClassNotationCatalogRow,
  ClassNotationParameterRow,
  ClassificationSocietyRow,
  NotationStatusReasonRow,
  NotationSuspensionCandidateRow,
  OrgUnitRow,
  PgrstClient,
  ShipBreakdownNodeParticularRow,
  ShipBreakdownNodeRow,
  ShipBreakdownRow,
  ShipCertificateRow,
  ShipClassNotationEventRow,
  ShipClassNotationRow,
  ShipFindingCommentRow,
  ShipPartyRow,
  ShipRow,
  ShipSurveyAuditRow,
  SurveyRequestRow,
} from '@mms/pgrst-client'

import { getCachedCatalog } from '../catalog-cache.ts'
import { FLEET_MANAGER_ROLE_SET } from '../roles.ts'
import type { NotationAdvisory, ShipScheduleLookups, ShipsFilterState } from './types.ts'

const NOTATION_OPERATOR_ROLES = new Set([
  'int_surveyor',
  'int_coordinator',
  'int_manager',
  'int_compliance',
])

export interface ShipSchedulePermissions {
  canSetResponsibleOffice: boolean
  canSetClassificationSociety: boolean
  canAddCertificate: boolean
  canAddSurveyAudit: boolean
  canRequestNotation: boolean
  canAssignNotation: boolean
  canSuspendNotation: boolean
  canReinstateNotation: boolean
  canWithdrawNotation: boolean
}

export interface ShipDetailData {
  ship: ShipRow
  composedClassString?: string | null
  parties: ShipPartyRow[]
  notations: ShipClassNotationRow[]
  notationAdvisories?: NotationAdvisory[]
  notationEvents?: ShipClassNotationEventRow[]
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
  activeRole?: string,
): Promise<{
  ships: ShipRow[]
  availableTypes: Array<{ code: string; name: string }>
  suspensionCandidates: NotationSuspensionCandidateRow[]
}> {
  let params: Record<string, string> = {
    order: 'name.asc,id.asc',
    limit: String(filters.limit),
    offset: String(filters.offset),
  }
  if (filters.status !== 'all') params.status = `eq.${filters.status}`
  if (filters.typeIacs !== 'all') params.type_iacs = `eq.${filters.typeIacs}`
  if (filters.q) {
    let term = filters.q.replace(/[(),\\."*_%]/g, ' ').trim()
    if (term) {
      params.or = `(name.ilike.*${term}*,imo_number.ilike.*${term}*,call_sign.ilike.*${term}*,mmsi_number.ilike.*${term}*,port_of_registry.ilike.*${term}*)`
    }
  }
  if (filters.notation) {
    let notationTerm = filters.notation.replace(/[(),\\."*_%]/g, ' ').trim()
    if (notationTerm) {
      params.composed_class_string = `ilike.*${notationTerm}*`
    }
  }

  let isInternal = Boolean(activeRole?.startsWith('int_'))
  let [ships, typeRows, suspensionCandidates] = await Promise.all([
    client.select('ships', params),
    getCachedCatalog('vessel_types_iacs', () => client.select('vessel_types_iacs', { order: 'code.asc' })),
    isInternal
      ? client.select('notation_suspension_candidates', { order: 'overdue_days.desc', limit: '25' }).catch(() => [] as NotationSuspensionCandidateRow[])
      : Promise.resolve([] as NotationSuspensionCandidateRow[]),
  ])
  let availableTypes = typeRows.map((t) => ({ code: t.code, name: t.name }))
  return { ships, availableTypes, suspensionCandidates }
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

export async function loadShipSchedulePermissions(
  client: PgrstClient,
  ship: Pick<ShipRow, 'responsible_office_unit_id'>,
  activeRole: string,
): Promise<ShipSchedulePermissions> {
  let isFleetManager = FLEET_MANAGER_ROLE_SET.has(activeRole)
  let isNotationOperator = NOTATION_OPERATOR_ROLES.has(activeRole)
  if (!isFleetManager && !isNotationOperator) {
    return {
      canSetResponsibleOffice: false,
      canSetClassificationSociety: false,
      canAddCertificate: false,
      canAddSurveyAudit: false,
      canRequestNotation: false,
      canAssignNotation: false,
      canSuspendNotation: false,
      canReinstateNotation: false,
      canWithdrawNotation: false,
    }
  }

  let targetUnitId = ship.responsible_office_unit_id ?? null
  let [
    officeAuth,
    societyAuth,
    certAuth,
    surveyAuth,
    notReqAuth,
    notAssignAuth,
    notSuspendAuth,
    notReinstateAuth,
    notWithdrawAuth,
    assignments,
  ] = await Promise.all([
    isFleetManager
      ? client.rpc('explain_authority', { p_action_code: 'fleet.ship.responsible_office.set', p_unit_id: targetUnitId })
      : Promise.resolve([]),
    isFleetManager
      ? client.rpc('explain_authority', { p_action_code: 'fleet.ship.classification_society.set', p_unit_id: targetUnitId })
      : Promise.resolve([]),
    isFleetManager
      ? client.rpc('explain_authority', { p_action_code: 'certificate.issue', p_unit_id: targetUnitId })
      : Promise.resolve([]),
    isFleetManager
      ? client.rpc('explain_authority', { p_action_code: 'fleet.survey_audit.create', p_unit_id: targetUnitId })
      : Promise.resolve([]),
    isNotationOperator
      ? client.rpc('explain_authority', { p_action_code: 'fleet.ship.notation.request', p_unit_id: targetUnitId })
      : Promise.resolve([]),
    isNotationOperator
      ? client.rpc('explain_authority', { p_action_code: 'fleet.ship.notation.assign', p_unit_id: targetUnitId })
      : Promise.resolve([]),
    isNotationOperator
      ? client.rpc('explain_authority', { p_action_code: 'fleet.ship.notation.suspend', p_unit_id: targetUnitId })
      : Promise.resolve([]),
    isNotationOperator
      ? client.rpc('explain_authority', { p_action_code: 'fleet.ship.notation.reinstate', p_unit_id: targetUnitId })
      : Promise.resolve([]),
    isNotationOperator
      ? client.rpc('explain_authority', { p_action_code: 'fleet.ship.notation.withdraw', p_unit_id: targetUnitId })
      : Promise.resolve([]),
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
    canRequestNotation: Boolean(notReqAuth[0]?.allowed) && hasScope,
    canAssignNotation: Boolean(notAssignAuth[0]?.allowed) && hasScope,
    canSuspendNotation: Boolean(notSuspendAuth[0]?.allowed) && hasScope,
    canReinstateNotation: Boolean(notReinstateAuth[0]?.allowed) && hasScope,
    canWithdrawNotation: Boolean(notWithdrawAuth[0]?.allowed) && hasScope,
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
  notationCatalog?: ClassNotationCatalogRow[]
  notationParameters?: ClassNotationParameterRow[]
  notationReasons?: NotationStatusReasonRow[]
}> {
  let permissions = await loadShipSchedulePermissions(client, ship, activeRole)
  let needsLookups = permissions.canAddCertificate || permissions.canAddSurveyAudit
  let needsNotationLookups =
    permissions.canRequestNotation ||
    permissions.canAssignNotation ||
    permissions.canSuspendNotation ||
    permissions.canReinstateNotation ||
    permissions.canWithdrawNotation

  let [
    lookups,
    officeUnits,
    classificationSocieties,
    notationCatalog,
    notationParameters,
    notationReasons,
  ] = await Promise.all([
    needsLookups ? loadShipScheduleLookups(client) : Promise.resolve(undefined),
    permissions.canSetResponsibleOffice ? loadShipOfficeUnits(client) : Promise.resolve(undefined),
    permissions.canSetClassificationSociety && !needsLookups
      ? getCachedCatalog('classification_societies', () =>
          client.select('classification_societies', { order: 'name.asc,code.asc' }),
        )
      : Promise.resolve(undefined),
    needsNotationLookups
      ? client.select('class_notations', { is_active: 'eq.true', order: 'group_display_order.asc,display_order.asc,notation_code.asc' })
      : Promise.resolve(undefined),
    needsNotationLookups
      ? client.select('class_notation_parameters', { order: 'notation_id.asc,display_order.asc' })
      : Promise.resolve(undefined),
    needsNotationLookups
      ? client.select('notation_status_reasons', { is_active: 'eq.true', order: 'applies_to.asc,display_order.asc' })
      : Promise.resolve(undefined),
  ])

  return {
    permissions,
    lookups,
    officeUnits,
    classificationSocieties: lookups?.classificationSocieties ?? classificationSocieties,
    notationCatalog,
    notationParameters,
    notationReasons,
  }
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
