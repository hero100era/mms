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
  status: ReportStatus
  supersedesReportId: string | null
  amendmentReasonCode: string | null
  amendmentReasonText: string | null
  preparedBy: string
  preparedByName: string | null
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
  nextDueDate: string | null
  postponementDate: string | null
  rangeFromDate: string | null
  rangeToDate: string | null
  creditPeriodical: boolean
}

export interface JobReportChecklistParticular {
  attrKey: string
  attrTitle: string
  unit: string | null
  attrResult: string | null
}

export interface JobReportChecklistEntry {
  id: number
  surveyLineId: string
  itemId: number | null
  itemCode: string | null
  itemContent: string | null
  sectionCode: string | null
  sectionTitle: string | null
  shipBreakdownNodeId: string | null
  breakdownNodeCode: string | null
  breakdownNodeName: string | null
  result: string | null
  metadata: Record<string, unknown>
  particulars: JobReportChecklistParticular[]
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
  regulatoryReference: string | null
  shipBreakdownNodeId: string | null
  issuedOnboardAt: string | null
}

export interface JobReportCertificateLine {
  id: string
  certificateNo: number
  refCertificateId: string | null
  actionCode: string
  certCode: string
  validityType: string
  category: string
  description: string | null
  expiryDate: string | null
  extendedDate: string | null
  issuedOnboardAt: string | null
}

export interface JobReportAttendance {
  id: string
  attendedFrom: string
  attendedTo: string
  attendanceMode: string
  portCode: string | null
  locationDetail: string | null
}

export interface JobReportContent {
  surveyLines: JobReportSurveyLine[]
  checklistEntries: JobReportChecklistEntry[]
  findings: JobReportFindingLine[]
  publicFindings: JobReportFindingLine[]
  certificateLines: JobReportCertificateLine[]
  attendance: JobReportAttendance[]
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
}
