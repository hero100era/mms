import type {
  AdministrationTypeRow,
  ClassNotationCatalogRow,
  ClassNotationParameterRow,
  ClassStatusRow,
  ClassificationSocietyRow,
  FlagRow,
  NotationStatusReasonRow,
  NotationSuspensionCandidateRow,
  OrgUnitRow,
  OrganizationRow,
  PaShipApprovedDocumentsRow,
  PaSurveyAttentionRow,
  ShipAdditionalTypeRow,
  ShipBreakdownSurveyItemRow,
  ShipCertificateRow,
  ShipClassNotationEventRow,
  ShipClassNotationRow,
  ShipFindingCommentRow,
  ShipRetroactiveRequirementRow,
  ShipApplicabilityAssessmentRow,
  ShipApplicabilityDecisionRow,
  CertificateTypeRow,
  ClassAdmissionAssessmentRow,
  ClassAdmissionRequirementRow,
  ShipFlagHistoryRow,
  ClassAdmissionDecisionRow,
  ShipPartyRow,
  ShipRow,
  ShipStatusRow,
  ShipSurveyAuditRow,
  SurveyAuditCatalogRow,
  SurveyRequestRow,
  VesselTypeRow,
} from '@mms/pgrst-client'

export interface ShipTypeOption {
  code: string
  name: string
}

export interface NotationAdvisory {
  kind: string
  message: string
  groupCode?: string
  recommendedCode?: string
}

export interface ShipBreakdownSummary {
  id: string
  templateId: number | null
  templateCode: string | null
  templateName: string | null
  templateVersion: string | null
  instantiatedAt: string
  instantiatedByName: string | null
  rowVersion: number
  activeNodeCount: number
  removedNodeCount: number
  dueSurveyItemCount: number
}

export interface ShipEspAdvisory {
  kind: string
  nodeId: string
  code: string
  name: string
  assessedDate: string
  coatingCondition: string | null
  coatingType: string | null
  corrosionLevel: string | null
  message: string
}

export type ShipsFilterState = {
  q: string
  notation?: string
  status: string
  typeIacs: string
  limit: number
  offset: number
}

import type { PaginationState } from '../../lib/pagination.ts'

export type ShipsListProps = {
  role: string
  ships: ShipRow[]
  filters: ShipsFilterState
  pagination?: PaginationState
  availableTypes: ShipTypeOption[]
  suspensionCandidates?: NotationSuspensionCandidateRow[]
  error?: string
}

export type ShipDetailView =
  | 'status'
  | 'notations'
  | 'applicability'
  | 'admission'
  | 'retroactive'
  | 'requests'
  | 'approved_plans'

export type ShipDetailProps = {
  activeView: ShipDetailView
  role: string
  currentUserId: string
  csrf: string
  canSetResponsibleOffice: boolean
  canSetClassificationSociety: boolean
  canRequestSurvey: boolean
  canRequestNotation: boolean
  canAssignNotation: boolean
  canSuspendNotation: boolean
  canReinstateNotation: boolean
  canWithdrawNotation: boolean
  ship: ShipRow
  additionalTypes?: ShipAdditionalTypeRow[]
  vesselTypesIacs?: VesselTypeRow[]
  vesselTypesMms?: VesselTypeRow[]
  composedClassString: string | null
  parties: ShipPartyRow[]
  notations: ShipClassNotationRow[]
  notationAdvisories: NotationAdvisory[]
  notationEvents: ShipClassNotationEventRow[]
  notationCatalog?: ClassNotationCatalogRow[]
  notationParameters?: ClassNotationParameterRow[]
  notationReasons?: NotationStatusReasonRow[]
  certificates: ShipCertificateRow[]
  surveyAudits: ShipSurveyAuditRow[]
  findings: ShipFindingCommentRow[]
  cmsItems: ShipBreakdownSurveyItemRow[]
  retroactiveRequirements?: ShipRetroactiveRequirementRow[]
  approvedPlans?: PaShipApprovedDocumentsRow[]
  surveyAttentionItems?: PaSurveyAttentionRow[]
  canManageRetroactiveRequirements?: boolean
  applicabilityAssessments?: ShipApplicabilityAssessmentRow[]
  applicabilityDecisions?: ShipApplicabilityDecisionRow[]
  classAdmissionAssessments?: ClassAdmissionAssessmentRow[]
  classAdmissionRequirements?: ClassAdmissionRequirementRow[]
  classAdmissionDecisions?: ClassAdmissionDecisionRow[]
  finalEntryMsJob?: { id: string; job_status: string; review_status: string | null } | null
  admissionCertificateTypes?: CertificateTypeRow[]
  admissionSurveyCatalog?: SurveyAuditCatalogRow[]
  shipFlagHistory?: ShipFlagHistoryRow | null
  linkedAdmissionJob?: { id: string; job_no: string | null; job_status: string } | null
  linkedAdmissionReport?: { id: string; revision_no: number; status: string } | null
  canManageApplicability?: boolean
  canActivateApplicability?: boolean
  canConfigureApplicabilityRules?: boolean
  canManageAdmission?: boolean
  canDecideAdmission?: boolean
  breakdownSummary: ShipBreakdownSummary | null
  espAdvisories: ShipEspAdvisory[]
  surveyRequests: SurveyRequestRow[]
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
  delivery_date?: string
  propulsion_power_kw?: string
  max_passengers?: string
  certified_persons_count?: string
  is_international_voyage?: string
  is_commercial?: string
  is_inland_waterway?: string
  has_ballast_water_tanks?: string
  is_self_propelled?: string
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
