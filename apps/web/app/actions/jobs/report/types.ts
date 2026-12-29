import type { JobStatus, JobType, ReportStatus } from '@mms/pgrst-client'

export interface JobReportRecord {
  id: string
  jobId: string
  revisionNo: number
  workflowTypeCode: string
  workflowTypeName: string
  countersignPolicy: string
  reviewPolicy: string
  releaseActionCode: string
  submitDeadlineDays: number | null
  requiresOnboardApproval?: boolean
  status: ReportStatus
  supersedesReportId: string | null
  amendmentReasonCode: string | null
  amendmentReasonText: string | null
  preparedBy: string
  preparedByName: string | null
  onboardApprovedBy?: string | null
  onboardApprovedByName?: string | null
  onboardApprovedAt?: string | null
  onboardContentHash?: string | null
  hasOnboardSnapshot?: boolean
  submittedAt: string | null
  countersignRequired: boolean
  countersignedBy: string | null
  countersignedByName: string | null
  countersignedAt: string | null
  reviewedBy: string | null
  reviewedByName: string | null
  reviewedAt: string | null
  releasedBy: string | null
  releasedByName: string | null
  releasedAt: string | null
  contentHash: string | null
  reportDocumentId: string | null
  draftDocumentId: string | null
  lastAttendanceDate: string | null
  rowVersion: number
  createdAt: string
  updatedAt: string
}

export interface JobReportJobSummary {
  id: string
  jobType: JobType
  jobStatus: JobStatus
  shipId: string | null
  shipName: string | null
  shipImoNumber: string | null
  shipHasEspNotation?: boolean
  shipHasPmsNotation?: boolean
  leadUserId: string | null
  leadUserName: string | null
  reviewerUserId: string | null
  reviewerUserName: string | null
  location: string | null
  description: string | null
  rowVersion: number
}

export interface JobReportSurveyLine {
  id: string
  surveyAuditId: string | null
  surveyCatalogId: number | null
  description: string | null
  executionStatus: string | null
  dueDate: string | null
  postponementDate: string | null
  windowFrom: string | null
  windowTo: string | null
  completedDate?: string | null
  advanceMode?: string | null
  creditPeriodical: boolean
  isAdvanceSurvey?: boolean
  amendedAnniversaryDate?: string | null
  advanceReason?: string | null
  dispensationI14g?: boolean
  initialized?: boolean
  postedReportId?: string | null
  onboardLockedAt?: string | null
  rowVersion?: number
}

export interface JobChecklistHeader {
  id: string
  surveyLineId: string
  templateVersionId: string | null
  templateCode: string | null
  templateVersionNumber: number | null
  targetFlagCode: string | null
  applicabilitySnapshot?: Record<string, unknown>
  generatedAt: string
}

export interface JobReportChecklistParticular {
  id?: number
  attrKey: string
  attrTitle: string
  dataType?: string
  unit: string | null
  selectionOptions?: string[] | null
  minValue?: number | null
  maxValue?: number | null
  isRequired?: boolean
  attrResult: string | null
  rowVersion?: number
}

export interface JobReportChecklistEvidence {
  id: string
  documentId: string
  title: string | null
  caption: string | null
  uploadedAt: string
}

export interface JobReportChecklistEntry {
  id: number
  surveyLineId: string
  jobChecklistId?: string | null
  itemId: number | null
  isAdHoc?: boolean
  itemCode: string | null
  itemContent: string | null
  regReference?: string | null
  sectionCode: string | null
  sectionNumber?: string | null
  sectionTitle: string | null
  isMandatory?: boolean
  completionStage?: 'before_approval' | 'after_approval'
  isApplicable?: boolean
  applicableReason?: string | null
  shipBreakdownNodeId: string | null
  breakdownNodeCode: string | null
  breakdownNodeName: string | null
  result: string | null
  remark?: string | null
  notApplicableReason?: string | null
  findingLineId?: string | null
  completedBy?: string | null
  completedByName?: string | null
  completedAt?: string | null
  carriedFromJobId?: string | null
  carriedFromJobNumber?: string | null
  carriedFromLocation?: string | null
  carriedFromOfficeName?: string | null
  sourceTemplateCode?: string | null
  scopeOrigin?: 'primary' | 'inherited' | null
  rowVersion?: number
  metadata: Record<string, unknown>
  particulars: JobReportChecklistParticular[]
  evidence?: JobReportChecklistEvidence[]
  evidenceCount?: number
}

export interface JobReportFindingLine {
  id: string
  findingCommentId: string | null
  findingType: string | null
  isPrivate: boolean
  status: string | null
  severity: string | null
  dueDate: string | null
  postponedDueDate: string | null
  subject: string | null
  body: string | null
  riskMitigation?: string | null
  regulatoryReference: string | null
  shipBreakdownNodeId: string | null
  breakdownNodeCode?: string | null
  breakdownNodeName?: string | null
  flagConcurrenceDocId?: string | null
  flagConcurrenceDocTitle?: string | null
  issuedOnboardAt: string | null
  onboardLockedAt?: string | null
  postedReportId?: string | null
  rowVersion?: number
}

export interface JobReportCertificateLine {
  id: string
  certificateNo: number
  refCertificateId: string | null
  actionCode: string
  certCode: string
  validityType: string
  category: string
  internalCategory?: string | null
  description: string | null
  issueDate?: string | null
  expiryDate: string | null
  extendedDate: string | null
  endorsementKind?: string | null
  anniversaryIndex?: number | null
  surveyAuditId?: string | null
  issuedOnboardAt: string | null
  onboardLockedAt?: string | null
  postedReportId?: string | null
  lineStatus?: 'active' | 'superseded' | 'withdrawn'
  supersedesLineId?: string | null
  supersededReason?: string | null
  issuingSocietyCode?: string | null
  flagCodeAtIssuance?: string | null
  certificateTemplateCode?: string | null
  documentOutcomeCode?: string | null
  formData?: Record<string, unknown> | null
  utn?: string | null
  placeOfIssue?: string | null
  pdfSha256?: string | null
  signedAt?: string | null
  signerSubject?: string | null
  signatureLevel?: string | null
  rowVersion?: number
}

export interface JobReportAttendance {
  id: string
  attendedFrom: string
  attendedTo: string
  attendanceMode: string
  portCode: string | null
  locationDetail: string | null
}

export interface JobReportContinuousSurveyItem {
  id: string
  shipBreakdownSurveyItemId: string
  shipBreakdownNodeId: string
  nodeCode: string
  nodeName: string
  surveyCatalogId: number
  surveyCatalogCode: string
  surveyCatalogName: string
  scheme: 'CMS' | 'CHS' | 'PERIODIC'
  intervalMonths: number
  ceEligible: boolean
  lastCreditedDate: string | null
  nextDueDate: string | null
  effectiveDueDate: string | null
  postponementCount: number
  action: 'credit' | 'postpone' | 'defer_with_coc' | 'not_examined'
  creditMethod: 'surveyor_open_up' | 'surveyor_external_running' | 'ce_confirmatory' | 'pms_audit' | null
  examinationDate: string | null
  ceOverhaulDate: string | null
  postponeTo: string | null
  postponementReason: string | null
  linkedFindingLineId: string | null
  linkedFindingSubject: string | null
  evidenceDocumentId: string | null
  evidenceDocumentTitle: string | null
  remarks: string | null
  postedReportId: string | null
  updatedByName: string | null
  rowVersion: number
}

export interface JobReportRetroactiveRequirement {
  id: string
  requirementCode: string
  subject: string
  sourceAuthority: string
  regulatoryReference: string
  applicabilityStatus: string
  computedDueDate: string | null
  closedAt: string | null
  closedJobId: string | null
}

export interface JobReportMandatoryAdmissionCertificate {
  certCode: string
  certName: string
  requirementId: string | null
  requirementKind: string
  isFlagAdminOnly: boolean
  isWaived: boolean
  tmCarryoverEligible: boolean
  coverageStatus: 'missing' | 'issued' | 'registered' | 'flag_recommendation' | 'waived'
  certificateLineId: string | null
  actionCode: string | null
  validityType: string | null
  issuingSocietyCode: string | null
  expiryDate: string | null
  previousSociety: string | null
  previousFlagCode: string | null
  proposedFlagCode: string | null
}

export interface JobReportContent {
  surveyLines: JobReportSurveyLine[]
  jobChecklists?: JobChecklistHeader[]
  checklistEntries: JobReportChecklistEntry[]
  findings: JobReportFindingLine[]
  publicFindings: JobReportFindingLine[]
  certificateLines: JobReportCertificateLine[]
  attendance: JobReportAttendance[]
  continuousSurveyItems?: JobReportContinuousSurveyItem[]
  retroactiveRequirements?: JobReportRetroactiveRequirement[]
  mandatoryAdmissionCertificates?: JobReportMandatoryAdmissionCertificate[]
}

export type SurveyStatementClassStatus =
  | 'maintained'
  | 'maintained_with_conditions'
  | 'suspended'
  | 'withdrawn'
  | 'not_applicable'

export interface JobSurveyStatement {
  id: string
  jobId: string
  jobReportId: string
  statementNo: string
  sequenceNo: number
  statementKind: 'final_onboard' | 'revised'
  status: 'issued' | 'acknowledged' | 'superseded'
  classStatus: SurveyStatementClassStatus
  issuedPlace: string | null
  issuedAt: string
  issuedBy: string
  issuedByName: string | null
  reason: string
  remarks: string | null
  masterName: string | null
  masterRank: string | null
  masterAcknowledgedAt: string | null
  masterAcknowledgedBy: string | null
  masterAcknowledgedByName: string | null
  signedDocumentId: string | null
  signedDocumentTitle: string | null
  supersedesStatementId: string | null
  supersedesStatementNo: string | null
  supersededAt: string | null
  supersededReason: string | null
  contentHash: string
  contentSnapshot: JobReportContent | null
  rowVersion: number
}

export interface JobReportCompletenessIssue {
  code: string
  count?: number
  docType?: string
  message: string
}

export interface JobReportCompleteness {
  isComplete: boolean
  countersignRequired: boolean
  issues: JobReportCompletenessIssue[]
}

export interface JobReportRevisionSummary {
  id: string
  revisionNo: number
  status: ReportStatus
  amendmentReasonCode: string | null
  amendmentReasonText: string | null
  submittedAt: string | null
  releasedAt: string | null
  contentSnapshot: JobReportContent | null
}

export interface JobReportEventItem {
  id: string
  eventType: string
  fromStatus: string | null
  toStatus: string
  reason: string | null
  notes: string | null
  actorId: string
  actorName: string | null
  occurredAt: string
}

export interface JobReportReviewItem {
  id: string
  roundNo: number
  decision: string
  reason: string
  notes: string | null
  reviewerUserId: string
  reviewerName: string | null
  reviewedAt: string
}

export interface JobReportDetailPayload {
  report: JobReportRecord
  job: JobReportJobSummary
  content: JobReportContent
  completeness: JobReportCompleteness
  revisions: JobReportRevisionSummary[]
  events: JobReportEventItem[]
  reviews: JobReportReviewItem[]
  statements?: JobSurveyStatement[]
}
