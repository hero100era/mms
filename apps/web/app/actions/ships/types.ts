import type {
  AdministrationTypeRow,
  CertificateCategoryRow,
  CertificateInternalCategoryRow,
  CertificateStatusRow,
  CertificateTypeRow,
  CertificateValidityTypeRow,
  ClassStatusRow,
  ClassificationSocietyRow,
  FlagRow,
  OrgUnitRow,
  OrganizationRow,
  ShipBreakdownNodeParticularRow,
  ShipBreakdownNodeRow,
  ShipBreakdownRow,
  ShipCertificateRow,
  ShipClassNotationRow,
  ShipFindingCommentRow,
  ShipPartyRow,
  ShipRow,
  ShipStatusRow,
  ShipSurveyAuditRow,
  SurveyAuditCatalogRow,
  SurveyAuditStatusRow,
  SurveyRequestRow,
  VesselTypeRow,
} from '@mms/pgrst-client'

export interface ShipTypeOption {
  code: string
  name: string
}

export type ShipsFilterState = {
  q: string
  status: string
  typeIacs: string
  limit: number
  offset: number
}

export type ShipsListProps = {
  role: string
  ships: ShipRow[]
  filters: ShipsFilterState
  availableTypes: ShipTypeOption[]
  error?: string
}

export type ShipScheduleLookups = {
  certificateTypes: CertificateTypeRow[]
  classificationSocieties: ClassificationSocietyRow[]
  certificateStatuses: CertificateStatusRow[]
  certificateValidityTypes: CertificateValidityTypeRow[]
  certificateCategories: CertificateCategoryRow[]
  certificateInternalCategories: CertificateInternalCategoryRow[]
  surveyAuditCatalog: SurveyAuditCatalogRow[]
  surveyAuditStatuses: SurveyAuditStatusRow[]
}

export type ShipDetailProps = {
  role: string
  csrf: string
  canSetResponsibleOffice: boolean
  canSetClassificationSociety: boolean
  canAddCertificate: boolean
  canAddSurveyAudit: boolean
  canRequestSurvey: boolean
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
  lookups?: ShipScheduleLookups
  officeUnits?: OrgUnitRow[]
  classificationSocieties?: ClassificationSocietyRow[]
  message?: string
  error?: string
}

export type ShipRegistrationLookups = {
  flags: FlagRow[]
  vesselTypesIacs: VesselTypeRow[]
  vesselTypesMms: VesselTypeRow[]
  shipStatuses: ShipStatusRow[]
  administrationTypes: AdministrationTypeRow[]
  classificationSocieties: ClassificationSocietyRow[]
  classStatuses: ClassStatusRow[]
  officeUnits: OrgUnitRow[]
  organizations: OrganizationRow[]
}

export type ShipPartyAffiliationInput = {
  org_id: string
  party_role: string
}

export type ShipRegisterFormValues = {
  name?: string
  imo_number?: string
  previous_names?: string
  flag_code?: string
  type_iacs?: string
  type_mms?: string
  type_other?: string
  status?: string
  administration_type?: string
  previous_society?: string
  dual_class?: string
  class_status?: string
  class_entry_date?: string
  gross_tonnage?: string
  net_tons?: string
  national_tons?: string
  deadweight?: string
  light_ship?: string
  ballast_capacity?: string
  equipment_number?: string
  length?: string
  length_oa?: string
  length_bp?: string
  moulded_breadth?: string
  moulded_depth?: string
  moulded_draft?: string
  design_draft?: string
  build_year?: string
  build_date?: string
  contract_date?: string
  keel_laid_date?: string
  commissioning_date?: string
  port_of_registry?: string
  date_of_registry?: string
  registry_number?: string
  official_number?: string
  call_sign?: string
  signal_letter?: string
  mmsi_number?: string
  responsible_office_unit_id?: string
  parties?: ShipPartyAffiliationInput[]
}

export type ShipRegisterProps = {
  csrf: string
  lookups: ShipRegistrationLookups
  error?: string
  values?: ShipRegisterFormValues
}
