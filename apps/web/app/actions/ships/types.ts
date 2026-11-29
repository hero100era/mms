import type {
  CertificateCategoryRow,
  CertificateInternalCategoryRow,
  CertificateStatusRow,
  CertificateTypeRow,
  CertificateValidityTypeRow,
  ClassificationSocietyRow,
  ShipBreakdownNodeParticularRow,
  ShipBreakdownNodeRow,
  ShipBreakdownRow,
  ShipCertificateRow,
  ShipClassNotationRow,
  ShipFindingCommentRow,
  ShipPartyRow,
  ShipRow,
  ShipSurveyAuditRow,
  SurveyAuditCatalogRow,
  SurveyAuditStatusRow,
  SurveyRequestRow,
} from '@mms/pgrst-client'

export interface ShipTypeOption {
  code: string
  name: string
}

export type ShipsFilterState = {
  q: string
  status: string
  typeIacs: string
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
  canManageSchedule: boolean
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
  message?: string
  error?: string
}
