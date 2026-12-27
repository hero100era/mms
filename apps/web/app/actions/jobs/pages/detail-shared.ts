import type { RemixNode } from 'remix/component'
import { css } from 'remix/component'
import type {
  AttendanceRecordRow,
  AuditEventRow,
  BillingMilestoneRow,
  CertificateTemplateRow,
  CertificateTypeRow,
  DocumentVersionRow,
  FlagCertMatrixRow,
  JobAssignableStaffRow,
  JobParticipantRow,
  JobReviewRow,
  JobRow,
  QualificationRow,
  ReportAmendmentReasonRow,
  ChecklistTemplateRow,
  ShipApplicabilityDecisionRow,
  ShipBreakdownNodeRow,
  ShipBreakdownSurveyItemRow,
  ShipCertificateDataRow,
  ShipCertificateRow,
  ShipFindingCommentRow,
  ShipRow,
  ShipSurveyAuditRow,
  SurveyAuditCatalogRow,
  SurveyLineRow,
  UserDirectoryRow,
} from '@mms/pgrst-client'
import type { JobStreamConfig, JobWorkspaceSection } from '../../../jobs/streams.ts'
import type { evaluateSurveyScheduleWindow } from '../../ships/presenters.ts'
import type { badgeToneStyles } from '../../theme.ts'
import type {
  DocumentVersionItem,
  LinkedClassAdmissionSummary,
  SurveyRequestItem,
} from '../../requests/types.ts'
import type {
  JobApplicabilitySummary,
  TocaCofScopeCode,
} from '../components/toca-cof-summary-card.tsx'
import type {
  JobReportContent,
  JobReportDetailPayload,
} from '../report/types.ts'

export type { JobWorkspaceSection }

export const gridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(14rem, 1fr))',
  gap: '0.75rem',
  marginBottom: '1rem',
})
export const formRowStyle = css({ display: 'flex', flexWrap: 'wrap', gap: '0.75rem', alignItems: 'end', marginBottom: '1rem' })
export const stackedFormStyle = css({ display: 'flex', flexDirection: 'column', gap: '0.65rem' })
export const fieldStyle = css({ flex: '1 1 12rem' })
export const labelStyle = css({ display: 'block', fontSize: '0.82rem', fontWeight: 600, marginBottom: '0.2rem' })
export const inputStyle = css({
  width: '100%',
  padding: '0.42rem 0.62rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.88rem',
})
export const preStyle = css({
  padding: '0.85rem',
  borderRadius: '8px',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
  overflowX: 'auto',
  fontSize: '0.85rem',
  margin: 0,
})
export const listStyle = css({ listStyle: 'none', padding: 0, margin: 0 })
export const listItemStyle = css({
  padding: '0.7rem 0.9rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  marginBottom: '0.6rem',
  '&:last-child': { marginBottom: 0 },
})
export const triageNotesBoxStyle = css({
  padding: '0.75rem 0.95rem',
  borderRadius: '8px',
  border: '1px solid var(--info-line)',
  backgroundColor: 'var(--info-bg)',
  color: 'var(--info-ink)',
  marginTop: '0.85rem',
  fontSize: '0.88rem',
})
export const surveyLineRowStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'center',
  gap: '0.75rem',
  flexWrap: 'wrap',
})
export const mutedTextStyle = css({ fontSize: '0.84rem', color: 'var(--muted)' })
export const inlineFormStyle = css({ display: 'inline-flex', alignItems: 'center', gap: '0.4rem', flexWrap: 'wrap' })
export const sectionSubHeadingStyle = css({ margin: '1rem 0 0.65rem', fontSize: '0.96rem', fontWeight: 700 })
export const dividerBlockStyle = css({ marginTop: '0.85rem', paddingTop: '0.85rem', borderTop: '1px solid var(--line)' })
export const notationBoxStyle = css({
  padding: '0.65rem 0.85rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  fontFamily: 'var(--font-mono)',
  fontSize: '0.86rem',
  marginBottom: '1rem',
})
export const approvalGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(18rem, 1fr))',
  gap: '1rem',
  marginBottom: '1rem',
})

export interface JobDetailPageProps {
  csrf: string
  role: string
  userId: string
  job: JobRow
  activeSection?: JobWorkspaceSection
  selectedRevisionNo?: number | null
  selectedNodeFilter?: string | null
  showNotApplicableChecklists?: boolean
  selectedStageFilter?: 'all' | 'before_approval' | 'after_approval'
  editFindingId?: string | null
  editContinuousSurveyId?: string | null
  csSchemeFilter?: string
  csStatusFilter?: string
  csSearchQuery?: string
  editSurveyLineId?: string | null
  extendSurveyLineId?: string | null
  editCertificateLineId?: string | null
  replaceCertificateLineId?: string | null
  vesselCertificateId?: string | null
  vesselCertificateAction?: 'EN' | 'S' | 'EX' | 'W' | null
  vesselFindingId?: string | null
  vesselFindingAction?: 'close' | 'postpone' | 'amend' | null
  shipDetail?: ShipRow | null
  shipCertificates?: ShipCertificateRow[]
  shipSurveyAudits?: ShipSurveyAuditRow[]
  openShipFindings?: ShipFindingCommentRow[]
  latestJobs?: JobRow[]
  continuousSurveyItems?: ShipBreakdownSurveyItemRow[]
  shipBreakdownNodes?: ShipBreakdownNodeRow[]
  surveyLines?: SurveyLineRow[]
  sourceRequest?: SurveyRequestItem | null
  sourceRequestVersions?: DocumentVersionItem[]
  participants: JobParticipantRow[]
  reviews: JobReviewRow[]
  attendanceRecords: AttendanceRecordRow[]
  billingMilestones: BillingMilestoneRow[]
  childJobs: JobRow[]
  versions: DocumentVersionRow[]
  auditEvents: AuditEventRow[]
  assignableStaff: JobAssignableStaffRow[]
  qualificationsCatalog?: QualificationRow[]
  staffDirectory?: UserDirectoryRow[]
  reportDetail?: JobReportDetailPayload | null
  amendmentReasons?: ReportAmendmentReasonRow[]
  surveyCatalog?: SurveyAuditCatalogRow[]
  certificateTypes?: CertificateTypeRow[]
  applicabilityDecisions?: ShipApplicabilityDecisionRow[]
  flagCertMatrices?: FlagCertMatrixRow[]
  certificateTemplates?: CertificateTemplateRow[]
  shipCertificateData?: ShipCertificateDataRow[]
  checklistTemplates?: ChecklistTemplateRow[]
  tocaCofScopeCodes?: TocaCofScopeCode[]
  applicabilitySummary?: JobApplicabilitySummary | null
  classAdmission?: LinkedClassAdmissionSummary | null
  message?: string
  error?: string
}

export function formatCandidateOption(c: JobAssignableStaffRow): string {
  let parts: string[] = []
  if (c.unit_code) {
    parts.push(
      c.scope_tier === 'station'
        ? `${c.unit_code} (Station)`
        : c.scope_tier === 'region'
          ? `${c.unit_code} (Region)`
          : c.unit_code,
    )
  }
  if (c.job_title_label) parts.push(c.job_title_label)
  if (c.grade !== null) parts.push(`Grade ${c.grade}`)
  if (c.has_countersign_qual) parts.push('Countersign')
  else if (c.has_release_qual) parts.push('Qualified')
  if (c.flag_codes && c.flag_codes.length > 0) parts.push(`Flags: ${c.flag_codes.join('/')}`)
  if (c.matrix_match_status === 'matched') parts.push('Matrix OK')
  else if (c.matrix_match_status === 'partial') {
    parts.push(
      `Partial Matrix (${c.matrix_matched_cells?.length ?? 0}/${(c.matrix_matched_cells?.length ?? 0) + (c.matrix_missing_cells?.length ?? 0)})`,
    )
  } else if (c.matrix_match_status === 'missing') {
    parts.push('No Matrix Match')
  }
  if (c.has_suspended_matrix) parts.push('[SUSPENDED QUAL]')
  return parts.length > 0 ? `${c.display_name} — ${parts.join(' · ')}` : c.display_name
}

export function jobStatusTone(status: string): keyof typeof badgeToneStyles {
  if (status === 'completed' || status === 'approved') return 'success'
  if (status === 'cancelled') return 'danger'
  if (status === 'pending_review') return 'info'
  return 'warn'
}

export function computeDurationHours(fromIso: string, toIso: string): number {
  let fromMs = Date.parse(fromIso)
  let toMs = Date.parse(toIso)
  if (!Number.isFinite(fromMs) || !Number.isFinite(toMs) || toMs <= fromMs) return 0
  return Math.round(((toMs - fromMs) / 3600000) * 100) / 100
}



export function isAuditStream(jobType: string): boolean {
  return jobType === 'audit'
}


export const descriptionRowStyle = css({
  gridColumn: '1 / -1',
  display: 'flex',
  alignItems: 'center',
  gap: '8px',
  flexWrap: 'wrap',
  paddingBottom: '8px',
  borderBottom: '1px solid #e2e8f0',
})

export const descriptionLabelStyle = css({
  whiteSpace: 'nowrap',
})

export const descriptionValueWrapStyle = css({
  flex: '1 1 240px',
  minWidth: 0,
})

export const editableMetaItemStyle = css({
  display: 'flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: '0.35rem',
})


export interface JobDetailDerivedContext {
  stream: JobStreamConfig
  baseHref: string
  sectionHref: (sec: JobWorkspaceSection) => string
  canAssign: boolean
  canStart: boolean
  canSubmitReview: boolean
  canReview: boolean
  canSetParticipants: boolean
  sourceRequestHref: string | null
  report: JobReportDetailPayload['report'] | null
  viewingHistorical: boolean
  historicalRev: JobReportDetailPayload['revisions'][number] | null
  reportContent: JobReportContent | null
  isReportEditable: boolean
  canEditDescription: boolean
  canEditScope: boolean
  auditMode: boolean
  catalogById: Map<number, SurveyAuditCatalogRow>
  scopedAuditIdToLine: Map<string, SurveyLineRow>
  periodicalCandidates: Array<{ sa: ShipSurveyAuditRow; window: ReturnType<typeof evaluateSurveyScheduleWindow>; existingLine: SurveyLineRow | null }>
  unscheduledPeriodicalCatalog: SurveyAuditCatalogRow[]
  nonPeriodicalCatalog: SurveyAuditCatalogRow[]
  daysBeforeWindow: (rangeFrom: string | null | undefined) => number | null
  periodicalScopeCount: number
  nonPeriodicalScopeCount: number
  totalAttendedHours: number
  billingByCurrency: Map<string, number>
  leadCandidates: JobAssignableStaffRow[]
  reviewerCandidates: JobAssignableStaffRow[]
  renderLifecycleActionsCard: (returnSection: JobWorkspaceSection) => RemixNode
  renderParticipantSetForm: (opts: {
    idPrefix: string
    heading: string
    returnSection: JobWorkspaceSection
    defaultReason: string
    buttonLabel: string
    gridStyle?: typeof formRowStyle | typeof gridStyle
  }) => RemixNode
}
