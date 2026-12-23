import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  AttendanceRecordRow,
  AuditEventRow,
  BillingMilestoneRow,
  CertificateTemplateRow,
  CertificateTypeRow,
  DocumentVersionRow,
  JobAssignableStaffRow,
  JobParticipantRow,
  JobReviewRow,
  JobRow,
  QualificationRow,
  ReportAmendmentReasonRow,
  ChecklistTemplateRow,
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

import { routes } from '../../../routes.ts'
import { AutoSubmitCheckbox } from '../../public/auto-submit-checkbox.tsx'
import { InlineSelectDialogEditor } from '../../public/inline-select-dialog-editor.tsx'
import {
  getStreamConfig,
  streamDetailHref,
  streamIndexHref,
  streamNewHref,
  type JobWorkspaceSection,
} from '../../../jobs/streams.ts'
import {
  actionGroupStyle,
  badgeToneStyles,
  compactDangerButtonStyle,
  compactSecondaryButtonStyle,
  countPillStyle,
  dataTableStyle,
  emptyStateStyle,
  kpiCardStyle,
  kpiGridStyle,
  kpiLabelStyle,
  kpiValueStyle,
  monoTextStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'
import {
  RailGroupedNav,
  TwoColumnWorkspace,
  workspaceHeaderStyle,
  workspaceHeaderTitleRowStyle,
  workspaceSubtitleStyle,
  workspaceTitleStyle,
  type RailNavGroup,
  type RailNavItem,
} from '../../components/two-column-workspace.tsx'
import { evaluateSurveyScheduleWindow } from '../../ships/presenters.ts'
import { RequestDetailsGrid, RequestDocumentsPanel } from '../../requests/components/request-sections.tsx'
import type {
  DocumentVersionItem,
  LinkedClassAdmissionSummary,
  SurveyRequestItem,
} from '../../requests/types.ts'
import {
  TocaCofSummaryCard,
  type JobApplicabilitySummary,
  type TocaCofScopeCode,
} from '../components/toca-cof-summary-card.tsx'
import type { JobReportContent, JobReportDetailPayload } from '../report/types.ts'
import {
  CertificatesPanel,
  ChecklistsPanel,
  FindingsPanel,
  OpenVesselFindingsPanel,
  OnboardStatementPanel,
  ReportCompletenessRailCard,
  reportStatusTone,
  ReportWorkflowActionCard,
  ReviewHistoryPanel,
  SurveyLineInitForm,
  SurveyLinesPanel,
} from '../report/components/report-sections.tsx'
import { ContinuousSurveyPanel } from '../report/components/continuous-survey-panel.tsx'

export type { JobWorkspaceSection }

const gridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(14rem, 1fr))',
  gap: '0.75rem',
  marginBottom: '1rem',
})
const formRowStyle = css({ display: 'flex', flexWrap: 'wrap', gap: '0.75rem', alignItems: 'end', marginBottom: '1rem' })
const stackedFormStyle = css({ display: 'flex', flexDirection: 'column', gap: '0.65rem' })
const fieldStyle = css({ flex: '1 1 12rem' })
const labelStyle = css({ display: 'block', fontSize: '0.82rem', fontWeight: 600, marginBottom: '0.2rem' })
const inputStyle = css({
  width: '100%',
  padding: '0.42rem 0.62rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.88rem',
})
const preStyle = css({
  padding: '0.85rem',
  borderRadius: '8px',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
  overflowX: 'auto',
  fontSize: '0.85rem',
  margin: 0,
})
const listStyle = css({ listStyle: 'none', padding: 0, margin: 0 })
const listItemStyle = css({
  padding: '0.7rem 0.9rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  marginBottom: '0.6rem',
  '&:last-child': { marginBottom: 0 },
})
const triageNotesBoxStyle = css({
  padding: '0.75rem 0.95rem',
  borderRadius: '8px',
  border: '1px solid var(--info-line)',
  backgroundColor: 'var(--info-bg)',
  color: 'var(--info-ink)',
  marginTop: '0.85rem',
  fontSize: '0.88rem',
})
const surveyLineRowStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'center',
  gap: '0.75rem',
  flexWrap: 'wrap',
})
const mutedTextStyle = css({ fontSize: '0.84rem', color: 'var(--muted)' })
const inlineFormStyle = css({ display: 'inline-flex', alignItems: 'center', gap: '0.4rem', flexWrap: 'wrap' })
const sectionSubHeadingStyle = css({ margin: '1rem 0 0.65rem', fontSize: '0.96rem', fontWeight: 700 })
const dividerBlockStyle = css({ marginTop: '0.85rem', paddingTop: '0.85rem', borderTop: '1px solid var(--line)' })
const notationBoxStyle = css({
  padding: '0.65rem 0.85rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  fontFamily: 'var(--font-mono)',
  fontSize: '0.86rem',
  marginBottom: '1rem',
})
const approvalGridStyle = css({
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
  certificateTemplates?: CertificateTemplateRow[]
  shipCertificateData?: ShipCertificateDataRow[]
  checklistTemplates?: ChecklistTemplateRow[]
  tocaCofScopeCodes?: TocaCofScopeCode[]
  applicabilitySummary?: JobApplicabilitySummary | null
  classAdmission?: LinkedClassAdmissionSummary | null
  message?: string
  error?: string
}

function formatCandidateOption(c: JobAssignableStaffRow): string {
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

function jobStatusTone(status: string): keyof typeof badgeToneStyles {
  if (status === 'completed' || status === 'approved') return 'success'
  if (status === 'cancelled') return 'danger'
  if (status === 'pending_review') return 'info'
  return 'warn'
}

function computeDurationHours(fromIso: string, toIso: string): number {
  let fromMs = Date.parse(fromIso)
  let toMs = Date.parse(toIso)
  if (!Number.isFinite(fromMs) || !Number.isFinite(toMs) || toMs <= fromMs) return 0
  return Math.round(((toMs - fromMs) / 3600000) * 100) / 100
}

function formatDateCell(value: string | null | undefined): string {
  if (!value) return '—'
  return value.length >= 10 ? value.slice(0, 10) : value
}

function isAuditStream(jobType: string): boolean {
  return jobType === 'audit'
}

export function JobDetailPage(handle: Handle<JobDetailPageProps>) {
  return () => {
    let {
      csrf,
      role,
      userId,
      job,
      activeSection = 'job_info',
      selectedRevisionNo = null,
      selectedNodeFilter = null,
      showNotApplicableChecklists = false,
      editFindingId = null,
      editContinuousSurveyId = null,
      csSchemeFilter = 'all',
      csStatusFilter = 'all',
      csSearchQuery = '',
      editSurveyLineId = null,
      extendSurveyLineId = null,
      editCertificateLineId = null,
      replaceCertificateLineId = null,
      vesselCertificateId = null,
      vesselCertificateAction = null,
      vesselFindingId = null,
      vesselFindingAction = null,
      shipDetail = null,
      shipCertificates = [],
      shipSurveyAudits = [],
      openShipFindings = [],
      latestJobs = [],
      continuousSurveyItems = [],
      shipBreakdownNodes = [],
      surveyLines = [],
      sourceRequest = null,
      sourceRequestVersions = [],
      participants,
      reviews,
      attendanceRecords,
      billingMilestones,
      childJobs,
      versions,
      auditEvents,
      assignableStaff,
      qualificationsCatalog = [],
      staffDirectory = [],
      reportDetail = null,
      amendmentReasons = [],
      surveyCatalog = [],
      certificateTypes = [],
      certificateTemplates = [],
      shipCertificateData = [],
      checklistTemplates = [],
      tocaCofScopeCodes = [],
      applicabilitySummary = null,
      classAdmission = null,
      message,
      error,
    } = handle.props

    let stream = getStreamConfig(job.job_type)
    let baseHref = streamDetailHref(job.job_type, job.id)
    let sectionHref = (sec: JobWorkspaceSection) =>
      `${baseHref}?section=${sec}${selectedRevisionNo ? `&rev=${selectedRevisionNo}` : ''}`

    let canAssign =
      (role === 'int_coordinator' || role === 'int_manager') &&
      (job.job_status === 'draft' || job.job_status === 'assigned')
    let canStart =
      job.job_status === 'assigned' &&
      (userId === job.lead_user_id || role === 'int_manager' || role === 'int_coordinator')
    let canSubmitReview =
      (job.job_status === 'assigned' || job.job_status === 'executing') &&
      (userId === job.lead_user_id || role === 'int_manager')
    let canReview = job.job_status === 'pending_review' && userId === job.reviewer_user_id
    let canSetParticipants =
      role === 'int_coordinator' ||
      role === 'int_manager' ||
      role === 'int_compliance' ||
      ((role === 'int_surveyor' || role === 'int_auditor') && userId === job.lead_user_id)
    let sourceRequestHref = job.survey_request_id
      ? role === 'ext_user'
        ? routes.requests.detail.href({ id: job.survey_request_id })
        : routes.triage.detail.href({ id: job.survey_request_id })
      : null

    let report = reportDetail?.report ?? null
    let viewingHistorical = Boolean(report && selectedRevisionNo !== null && selectedRevisionNo !== report.revisionNo)
    let historicalRev =
      viewingHistorical && reportDetail
        ? reportDetail.revisions.find((r) => r.revisionNo === selectedRevisionNo) ?? null
        : null
    let reportContent: JobReportContent | null = reportDetail
      ? viewingHistorical && historicalRev?.contentSnapshot
        ? historicalRev.contentSnapshot
        : reportDetail.content
      : null
    let isReportEditable = Boolean(report && !viewingHistorical && report.status === 'draft')

    let isParticipant = participants.some((p) => p.user_id === userId)
    let hasScopeWriteActor =
      userId === job.lead_user_id ||
      isParticipant ||
      role === 'int_manager' ||
      role === 'int_coordinator'
    let isTerminalJob =
      job.job_status === 'approved' || job.job_status === 'completed' || job.job_status === 'cancelled'
    let canEditDescription =
      job.job_status !== 'cancelled' &&
      job.job_status !== 'rejected' &&
      (role === 'int_manager' ||
        role === 'int_coordinator' ||
        ((role === 'int_surveyor' || role === 'int_auditor') &&
          (userId === job.lead_user_id ||
            userId === job.reviewer_user_id ||
            isParticipant ||
            !job.lead_user_id)))
    let canEditScope =
      stream.hasReportWorkflow &&
      !isTerminalJob &&
      hasScopeWriteActor &&
      (!report || isReportEditable)

    let onboardStampedCount = reportContent
      ? (reportContent.publicFindings ?? reportContent.findings.filter((f) => !f.isPrivate)).filter((f) =>
          Boolean(f.issuedOnboardAt),
        ).length + reportContent.certificateLines.filter((c) => Boolean(c.issuedOnboardAt)).length
      : 0

    let sectionCounts: Partial<Record<JobWorkspaceSection, number>> = {
      ship_info: shipCertificates.length > 0 ? shipCertificates.length : undefined,
      job_info: surveyLines.length > 0 ? surveyLines.length : undefined,
      latest_job_info: latestJobs.length,
      participants: participants.length,
      scope: surveyLines.length,
      prep_docs: sourceRequestVersions.length,
      continuous_survey: continuousSurveyItems.length,
      checklists: reportContent?.checklistEntries.length,
      findings: reportContent?.findings.length,
      surveys: reportContent?.surveyLines.length,
      certificates: reportContent?.certificateLines.length,
      statement: reportContent ? onboardStampedCount : undefined,
      approval: reviews.length + (reportDetail?.revisions.length ?? 0),
      attach_docs: versions.length,
      training_audit: auditEvents.length,
      report_hours: attendanceRecords.length,
      invoices: billingMilestones.length,
    }

    let phaseState = (
      groupKey: 'information' | 'preparation' | 'execution' | 'conclusion' | 'fees',
    ): RailNavGroup['state'] => {
      if (job.job_status === 'cancelled') return 'warn'
      switch (groupKey) {
        case 'information':
          return 'done'
        case 'preparation':
          return job.lead_user_id && job.reviewer_user_id && surveyLines.length > 0 ? 'done' : 'active'
        case 'execution':
          if (!reportDetail) return 'pending'
          return reportDetail.report.status === 'draft' || reportDetail.report.status === 'onboard_approved'
            ? 'active'
            : 'done'
        case 'conclusion':
          if (
            reportDetail?.report.status === 'released' ||
            job.job_status === 'completed' ||
            job.job_status === 'approved'
          ) {
            return 'done'
          }
          if (
            reportDetail?.report.status === 'onboard_approved' ||
            reportDetail?.report.status === 'under_review' ||
            reportDetail?.report.status === 'countersign_pending' ||
            job.job_status === 'pending_review'
          ) {
            return 'active'
          }
          return 'pending'
        case 'fees':
          if (
            billingMilestones.length > 0 &&
            billingMilestones.every((b) => b.billed_status === 'invoiced' || b.billed_status === 'paid')
          ) {
            return 'done'
          }
          return attendanceRecords.length > 0 || billingMilestones.length > 0 ? 'active' : 'pending'
      }
    }

    let navGroups: RailNavGroup[] = stream.menuGroups.map((group) => {
      let items: RailNavItem[] = group.items.map((item) => {
        let locked = Boolean(item.requiresReport && !reportDetail)
        return {
          key: item.key,
          label: item.label,
          href: locked ? sectionHref('scope') : sectionHref(item.key),
          active: activeSection === item.key,
          count: locked ? undefined : sectionCounts[item.key],
          badge: locked ? { label: 'Open Report', tone: 'neutral' } : undefined,
        }
      })
      return {
        key: group.key,
        label: group.label,
        state: phaseState(group.key),
        defaultOpen: true,
        items,
      }
    })

    // Domain classification for Survey Scope: Periodical (fleet.survey_audit) vs Non-Periodical (core.survey_audit_catalog)
    let auditMode = isAuditStream(job.job_type)
    let catalogById = new Map<number, SurveyAuditCatalogRow>()
    for (let cat of surveyCatalog) {
      catalogById.set(cat.id, cat)
    }

    let scopedAuditIdToLine = new Map<string, SurveyLineRow>()
    for (let sl of surveyLines) {
      if (sl.survey_audit_id) scopedAuditIdToLine.set(sl.survey_audit_id, sl)
    }

    let periodicalCandidates = shipSurveyAudits
      .filter((sa) => {
        if (sa.is_active === false) return false
        if (sa.survey_catalog_is_periodical === false) return false
        if (auditMode) return sa.item_kind === 'audit' || sa.item_kind === 'doc'
        return sa.item_kind !== 'audit' && sa.item_kind !== 'doc'
      })
      .map((sa) => ({
        sa,
        window: evaluateSurveyScheduleWindow(sa),
        existingLine: scopedAuditIdToLine.get(sa.id) ?? null,
      }))
      .sort((a, b) => {
        let rank = (tone: string) =>
          tone === 'danger' ? 0 : tone === 'warn' ? 1 : tone === 'info' ? 2 : 3
        let diff = rank(a.window.tone) - rank(b.window.tone)
        if (diff !== 0) return diff
        return (a.sa.due_date ?? '9999-12-31').localeCompare(b.sa.due_date ?? '9999-12-31')
      })

    let scheduledCatalogIds = new Set<number>()
    for (let sa of shipSurveyAudits) {
      if (sa.is_active !== false && sa.survey_catalog_id != null) {
        scheduledCatalogIds.add(sa.survey_catalog_id)
      }
    }

    let unscheduledPeriodicalCatalog = surveyCatalog.filter((cat) => {
      if (!cat.is_periodical) return false
      if (scheduledCatalogIds.has(cat.id)) return false
      if (auditMode) return cat.item_kind === 'audit' || cat.item_kind === 'doc'
      return cat.item_kind === 'survey'
    })

    let nonPeriodicalCatalog = surveyCatalog.filter((cat) => {
      if (cat.is_periodical) return false
      if (auditMode) return cat.item_kind === 'audit' || cat.item_kind === 'doc'
      return cat.item_kind === 'survey'
    })

    let daysBeforeWindow = (rangeFrom: string | null | undefined): number | null => {
      if (!rangeFrom) return null
      let target = Date.parse(rangeFrom.slice(0, 10) + 'T00:00:00Z')
      if (Number.isNaN(target)) return null
      let todayMs = Date.parse(new Date().toISOString().slice(0, 10) + 'T00:00:00Z')
      let diff = Math.ceil((target - todayMs) / 86_400_000)
      return diff > 0 ? diff : null
    }

    let periodicalScopeCount = surveyLines.filter((sl) => Boolean(sl.survey_audit_id)).length
    let nonPeriodicalScopeCount = surveyLines.length - periodicalScopeCount

    let totalAttendedHours = attendanceRecords.reduce(
      (sum, a) => sum + computeDurationHours(a.attended_from, a.attended_to),
      0,
    )
    let billingByCurrency = new Map<string, number>()
    for (let bm of billingMilestones) {
      let cur = bm.currency || 'USD'
      billingByCurrency.set(cur, (billingByCurrency.get(cur) ?? 0) + Number(bm.amount || 0))
    }

    let leadCandidates = assignableStaff.filter((u) => u.can_lead)
    let reviewerCandidates = assignableStaff.filter((u) => u.can_review)

    let renderLifecycleActionsCard = (returnSection: JobWorkspaceSection) => {
      if (!canAssign && !canStart && !canSubmitReview && !canReview) return null
      return (
        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h2 mix={[sectionTitleStyle]}>Workflow Actions</h2>
            <span mix={[badgeToneStyles[jobStatusTone(job.job_status)]]}>{job.job_status}</span>
          </div>

          {canAssign ? (
            leadCandidates.length > 0 && reviewerCandidates.length > 0 ? (
              <form method="post" action={routes.jobs.assign.href({ id: job.id })} mix={[stackedFormStyle]}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="row_version" value={String(job.row_version)} />
                <input type="hidden" name="return_to" value={sectionHref(returnSection)} />
                <div mix={[formRowStyle]}>
                  <div mix={[fieldStyle]}>
                    <label htmlFor={`act-lead-${returnSection}`} mix={[labelStyle]}>Lead Executor *</label>
                    <select id={`act-lead-${returnSection}`} name="lead_user_id" required mix={[inputStyle]}>
                      <option value="">— Select Qualified Lead —</option>
                      {leadCandidates.map((u) => (
                        <option key={u.id} value={u.id} selected={job.lead_user_id === u.id}>
                          {formatCandidateOption(u)}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div mix={[fieldStyle]}>
                    <label htmlFor={`act-rev-${returnSection}`} mix={[labelStyle]}>Designated Reviewer *</label>
                    <select id={`act-rev-${returnSection}`} name="reviewer_user_id" required mix={[inputStyle]}>
                      <option value="">— Select Qualified Reviewer —</option>
                      {reviewerCandidates.map((u) => (
                        <option key={u.id} value={u.id} selected={job.reviewer_user_id === u.id}>
                          {formatCandidateOption(u)}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div mix={[fieldStyle]}>
                    <label htmlFor={`act-reason-${returnSection}`} mix={[labelStyle]}>Reason *</label>
                    <input
                      id={`act-reason-${returnSection}`}
                      name="reason"
                      type="text"
                      required
                      defaultValue="Triage dispatch assignment"
                      mix={[inputStyle]}
                    />
                  </div>
                  <button type="submit" mix={[primaryLinkButtonStyle]}>Assign Lead &amp; Reviewer</button>
                </div>
              </form>
            ) : (
              <p mix={[mutedTextStyle]}>
                No qualified Lead and Reviewer candidates found for this <code>{job.job_type}</code> job stream.
              </p>
            )
          ) : null}

          {canStart ? (
            <form
              method="post"
              action={routes.jobs.start.href({ id: job.id })}
              mix={[canAssign ? dividerBlockStyle : inlineFormStyle]}
            >
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="row_version" value={String(job.row_version)} />
              <input type="hidden" name="return_to" value={sectionHref(returnSection)} />
              <button type="submit" mix={[primaryLinkButtonStyle]}>Start Execution</button>
            </form>
          ) : null}

          {canSubmitReview ? (
            <form
              method="post"
              action={routes.jobs.submitReview.href({ id: job.id })}
              mix={[canAssign || canStart ? dividerBlockStyle : stackedFormStyle]}
            >
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="row_version" value={String(job.row_version)} />
              <input type="hidden" name="return_to" value={sectionHref('approval')} />
              <div mix={[formRowStyle]}>
                <div mix={[fieldStyle]}>
                  <label htmlFor={`sub-rev-${returnSection}`} mix={[labelStyle]}>Submission Reason *</label>
                  <input
                    id={`sub-rev-${returnSection}`}
                    name="reason"
                    type="text"
                    required
                    placeholder="Ready for independent technical review"
                    mix={[inputStyle]}
                  />
                </div>
                <button type="submit" mix={[primaryLinkButtonStyle]}>Submit for Technical Review</button>
              </div>
            </form>
          ) : null}

          {canReview ? (
            <form method="post" action={routes.jobs.review.href({ id: job.id })} mix={[stackedFormStyle]}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="row_version" value={String(job.row_version)} />
              <input type="hidden" name="return_to" value={sectionHref('approval')} />
              <div mix={[formRowStyle]}>
                <div mix={[fieldStyle]}>
                  <label htmlFor={`rev-reason-${returnSection}`} mix={[labelStyle]}>Decision Reason *</label>
                  <input
                    id={`rev-reason-${returnSection}`}
                    name="reason"
                    type="text"
                    required
                    placeholder="Verification summary"
                    mix={[inputStyle]}
                  />
                </div>
                <div mix={[fieldStyle]}>
                  <label htmlFor={`rev-notes-${returnSection}`} mix={[labelStyle]}>Reviewer Notes</label>
                  <input
                    id={`rev-notes-${returnSection}`}
                    name="notes"
                    type="text"
                    placeholder="Required for Request Revision"
                    mix={[inputStyle]}
                  />
                </div>
              </div>
              <div mix={[actionGroupStyle]}>
                <button type="submit" name="decision" value="approve" mix={[primaryLinkButtonStyle]}>
                  Approve &amp; Sign Off
                </button>
                <button type="submit" name="decision" value="request_revision" mix={[secondaryLinkButtonStyle]}>
                  Request Revision
                </button>
              </div>
            </form>
          ) : null}
        </section>
      )
    }

    let renderParticipantSetForm = (opts: {
      idPrefix: string
      heading: string
      returnSection: JobWorkspaceSection
      defaultReason: string
      buttonLabel: string
      gridStyle?: typeof formRowStyle | typeof gridStyle
    }) => (
      <form method="post" action={routes.jobs.participantSet.href({ id: job.id })} mix={[dividerBlockStyle]}>
        <input type="hidden" name="_csrf" value={csrf} />
        <input type="hidden" name="return_to" value={sectionHref(opts.returnSection)} />
        <h3 mix={[sectionSubHeadingStyle]}>{opts.heading}</h3>
        <div mix={[opts.gridStyle ?? formRowStyle]}>
          <div mix={[fieldStyle]}>
            <label htmlFor={`${opts.idPrefix}-user`} mix={[labelStyle]}>Staff Member</label>
            <select id={`${opts.idPrefix}-user`} name="user_id" required mix={[inputStyle]}>
              <option value="">Select staff…</option>
              {staffDirectory.map((u) => (
                <option key={u.id} value={u.id}>{u.display_name}</option>
              ))}
            </select>
          </div>
          <div mix={[fieldStyle]}>
            <label htmlFor={`${opts.idPrefix}-role`} mix={[labelStyle]}>Role on Job</label>
            <select id={`${opts.idPrefix}-role`} name="participant_role" mix={[inputStyle]}>
              <option value="participant">Participant (Co-Surveyor)</option>
              <option value="trainee">Trainee (Supervised Practical)</option>
              <option value="monitor">Field Monitor (Activity Monitoring)</option>
            </select>
          </div>
          <div mix={[fieldStyle]}>
            <label htmlFor={`${opts.idPrefix}-reason`} mix={[labelStyle]}>Reason</label>
            <input
              id={`${opts.idPrefix}-reason`}
              name="reason"
              type="text"
              required
              defaultValue={opts.defaultReason}
              mix={[inputStyle]}
            />
          </div>
          {opts.gridStyle !== gridStyle ? (
            <button type="submit" mix={[compactSecondaryButtonStyle]}>{opts.buttonLabel}</button>
          ) : null}
        </div>
        {opts.gridStyle === gridStyle ? (
          <button type="submit" mix={[compactSecondaryButtonStyle]}>{opts.buttonLabel}</button>
        ) : null}
      </form>
    )

    let header = (
      <header mix={[workspaceHeaderStyle]}>
        <div>
          <div mix={[workspaceHeaderTitleRowStyle]}>
            <span mix={[badgeToneStyles.neutral]}>{stream.shortCode}</span>
            <h1 mix={[workspaceTitleStyle]}>{job.description || `${stream.singularLabel} ${job.id.slice(0, 8)}`}</h1>
            <span mix={[badgeToneStyles[jobStatusTone(job.job_status)]]}>{job.job_status}</span>
            {report ? (
              <span mix={[badgeToneStyles[reportStatusTone(report.status)]]}>
                Report Rev {report.revisionNo}: {report.status}
              </span>
            ) : null}
          </div>
          <p mix={[workspaceSubtitleStyle]}>
            {job.ship_name ? (
              <>
                Vessel: <strong>{job.ship_name}</strong>
                {job.ship_imo_number ? ` (IMO ${job.ship_imo_number})` : ''} ·{' '}
              </>
            ) : null}
            Lead: <strong>{job.lead_user_name ?? 'Unassigned'}</strong> · Reviewer:{' '}
            <strong>{job.reviewer_user_name ?? 'Unassigned'}</strong> · Office:{' '}
            <strong>{job.office_unit_name ?? '—'}</strong>
            {job.fee !== null ? ` · Total Fee: $${job.fee}` : ''}
          </p>
        </div>
        {(!report && stream.hasReportWorkflow && role !== 'ext_user' && !canStart) || job.job_type === 'newbuilding' ? (
          <div mix={[actionGroupStyle]}>
            {!report && stream.hasReportWorkflow && role !== 'ext_user' && !canStart ? (
              <form method="post" action={routes.jobReports.open.href({ id: job.id })} mix={[inlineFormStyle]}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="return_to" value={sectionHref('surveys')} />
                <button type="submit" mix={[primaryLinkButtonStyle]}>Open Report Workbench</button>
              </form>
            ) : null}
            {job.job_type === 'newbuilding' ? (
              <a href={streamNewHref('newbuilding', `parent_job_id=${job.id}`)} mix={[secondaryLinkButtonStyle]}>
                + Add Stage Sub-Job
              </a>
            ) : null}
          </div>
        ) : null}
      </header>
    )

    let notice =
      viewingHistorical && report ? (
        <>
          <strong>Viewing historical immutable snapshot: Revision {selectedRevisionNo}</strong>{' '}
          ({historicalRev?.status ?? 'archived'}).{' '}
          <a href={`${baseHref}?section=${activeSection}`}>Return to current Revision {report.revisionNo}</a>.
        </>
      ) : undefined

    // Clean, focused left navigation rail — 2-level workflow menu only
    let rail = <RailGroupedNav title="Workspace Sections" groups={navGroups} />

    return (
      <TwoColumnWorkspace
        documentTitle={`${stream.shortCode} · ${job.ship_name ?? job.id.slice(0, 8)} · MMS`}
        breadcrumbs={[
          { label: 'Home', href: routes.session.home.href() },
          { label: stream.label, href: streamIndexHref(stream.jobType) },
          { label: job.id.slice(0, 8) },
        ]}
        header={header}
        message={message}
        error={error}
        notice={notice}
        rail={rail}
      >
        {/* ── 1. INFORMATION: SHIP INFO ── */}
        {activeSection === 'ship_info' ? (
          <>
            <section mix={[panelCardStyle]}>
              <div mix={[sectionHeaderRowStyle]}>
                <h2 mix={[sectionTitleStyle]}>Vessel Particulars &amp; Class Status</h2>
                {job.ship_id ? (
                  <div mix={[actionGroupStyle]}>
                    <a href={routes.ships.detail.href({ id: job.ship_id })} mix={[secondaryLinkButtonStyle]}>
                      Open Full Ship Record &rarr;
                    </a>
                    <a href={routes.shipBreakdown.index.href({ id: job.ship_id })} mix={[secondaryLinkButtonStyle]}>
                      Ship Breakdown &rarr;
                    </a>
                  </div>
                ) : null}
              </div>

              {shipDetail ? (
                <>
                  {shipDetail.composed_class_string ? (
                    <div mix={[notationBoxStyle]}>{shipDetail.composed_class_string}</div>
                  ) : null}
                  <div mix={[gridStyle]}>
                    <div><strong>Ship Name:</strong> {shipDetail.name}</div>
                    <div><strong>IMO Number:</strong> <span mix={[monoTextStyle]}>{shipDetail.imo_number}</span></div>
                    <div><strong>Flag:</strong> {shipDetail.flag_name ?? shipDetail.flag_code ?? '—'}</div>
                    <div><strong>Ship Type:</strong> {shipDetail.type_iacs ?? shipDetail.type_mms ?? '—'}</div>
                    <div><strong>Gross Tonnage:</strong> {shipDetail.gross_tonnage ?? '—'}</div>
                    <div><strong>Deadweight:</strong> {shipDetail.deadweight ?? '—'}</div>
                    <div><strong>Build Year:</strong> {shipDetail.build_year ?? '—'}</div>
                    <div><strong>Call Sign:</strong> {shipDetail.call_sign ?? '—'}</div>
                    <div><strong>Port of Registry:</strong> {shipDetail.port_of_registry ?? '—'}</div>
                    <div><strong>Ship Status:</strong> {shipDetail.ship_status_name ?? shipDetail.status}</div>
                    <div><strong>Class Status:</strong> {shipDetail.class_status_name ?? shipDetail.class_status}</div>
                    <div><strong>Classed By:</strong> {shipDetail.classed_by_name ?? '—'}</div>
                    <div><strong>Responsible Office:</strong> {shipDetail.responsible_office_unit_name ?? '—'}</div>
                  </div>
                </>
              ) : (
                <div mix={[emptyStateStyle]}>
                  {job.ship_id
                    ? `Vessel ${job.ship_name ?? job.ship_id} particulars could not be loaded.`
                    : 'This job is not linked to a specific vessel (company / component / office job).'}
                </div>
              )}
            </section>

            <section mix={[panelCardStyle]}>
              <div mix={[sectionHeaderRowStyle]}>
                <h2 mix={[sectionTitleStyle]}>Active Vessel Certificates</h2>
                <span mix={[countPillStyle]}>{shipCertificates.length}</span>
              </div>
              {shipCertificates.length === 0 ? (
                <div mix={[emptyStateStyle]}>No active certificates found on the vessel register.</div>
              ) : (
                <div mix={[tableRegionStyle]}>
                  <table mix={[dataTableStyle]}>
                    <thead mix={[tableHeadStyle]}>
                      <tr>
                        <th mix={[tableThStyle]}>Cert No.</th>
                        <th mix={[tableThStyle]}>Code</th>
                        <th mix={[tableThStyle]}>Description</th>
                        <th mix={[tableThStyle]}>Validity</th>
                        <th mix={[tableThStyle]}>Status</th>
                        <th mix={[tableThStyle]}>Issue Date</th>
                        <th mix={[tableThStyle]}>Expiry / Extended</th>
                      </tr>
                    </thead>
                    <tbody>
                      {shipCertificates.map((c) => (
                        <tr key={c.id} mix={[tableTrStyle]}>
                          <td mix={[tableTdStyle, monoTextStyle]}>{c.certificate_no}</td>
                          <td mix={[tableTdBoldStyle]}>{c.cert_code}</td>
                          <td mix={[tableTdStyle]}>{c.description ?? '—'}</td>
                          <td mix={[tableTdStyle]}>{c.validity_type} / {c.category}</td>
                          <td mix={[tableTdStyle]}>
                            <span mix={[badgeToneStyles.info]}>{c.status_name ?? c.status}</span>
                          </td>
                          <td mix={[tableTdStyle]}>{formatDateCell(c.issue_date)}</td>
                          <td mix={[tableTdStyle]}>
                            {formatDateCell(c.expiry_date)}
                            {c.extended_date ? ` (Ext: ${formatDateCell(c.extended_date)})` : ''}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
            </section>
          </>
        ) : null}

        {/* ── 1. INFORMATION: JOB INFO (DEFAULT) ── */}
        {activeSection === 'job_info' ? (
          <>
            {!reportDetail ? renderLifecycleActionsCard('job_info') : null}

            {job.job_type === 'manual_support' && job.staged_payload ? (
              <section mix={[panelCardStyle]}>
                <div mix={[sectionHeaderRowStyle]}>
                  <h2 mix={[sectionTitleStyle]}>Manual-Support Staged Mutation Diff</h2>
                  <span mix={[badgeToneStyles.warn]}>Deferred Until Reviewer Approval</span>
                </div>
                <pre mix={[preStyle]}>{JSON.stringify(job.staged_payload, null, 2)}</pre>
              </section>
            ) : null}

            {surveyLines.length > 0 || sourceRequest || job.survey_request_id ? (
              <section mix={[panelCardStyle]}>
                <div mix={[sectionHeaderRowStyle]}>
                  <h2 mix={[sectionTitleStyle]}>
                    Requested Scope &amp; Survey Items <span mix={[countPillStyle]}>{surveyLines.length}</span>
                  </h2>
                </div>

                {surveyLines.length > 0 ? (
                  <ul mix={[listStyle]}>
                    {surveyLines.map((sl) => (
                      <li key={sl.id} mix={[listItemStyle]}>
                        <div mix={[surveyLineRowStyle]}>
                          <div>
                            <strong>{sl.description || 'Unnamed survey/audit item'}</strong>{' '}
                            <span mix={[sl.survey_audit_id ? badgeToneStyles.info : badgeToneStyles.neutral]}>
                              {sl.survey_audit_id ? 'Periodical' : 'Non-Periodical'}
                            </span>
                          </div>
                          <span mix={[badgeToneStyles.info]}>{sl.execution_status ?? 'scheduled'}</span>
                        </div>
                        {sl.due_date || sl.window_from || sl.window_to ? (
                          <div mix={[mutedTextStyle]}>
                            {sl.due_date ? `Due: ${sl.due_date}` : ''}
                            {sl.window_from || sl.window_to
                              ? `${sl.due_date ? ' · ' : ''}Window: ${sl.window_from ?? '—'} to ${sl.window_to ?? '—'}`
                              : ''}
                          </div>
                        ) : null}
                      </li>
                    ))}
                  </ul>
                ) : (
                  <p mix={[mutedTextStyle]}>No individual survey line items were transferred to this job.</p>
                )}

                {sourceRequest?.triage_notes ? (
                  <div mix={[triageNotesBoxStyle]}>
                    <strong>Triage Notes:</strong> {sourceRequest.triage_notes}
                  </div>
                ) : null}
              </section>
            ) : null}

            {job.ship_id && tocaCofScopeCodes.length > 0 ? (
              <TocaCofSummaryCard
                shipId={job.ship_id}
                scopeCodes={tocaCofScopeCodes}
                applicabilitySummary={applicabilitySummary}
                classAdmission={classAdmission}
              />
            ) : null}

            {sourceRequest ? (
              <RequestDetailsGrid
                request={sourceRequest}
                scheduleHeading="Originating Request — Port & Schedule"
                scopeHeading="Originating Request — Scope & Contacts"
                descriptionLabel="Client Scope:"
              />
            ) : null}

            <section mix={[panelCardStyle]}>
              <div mix={[sectionHeaderRowStyle]}>
                <h2 mix={[sectionTitleStyle]}>Job Metadata &amp; Assignment</h2>
                <span mix={[badgeToneStyles.info]}>v{job.row_version}</span>
              </div>
              <div mix={[gridStyle]}>
                <div mix={[descriptionRowStyle]}>
                  <strong mix={[descriptionLabelStyle]}>Job Description:</strong>
                  <div mix={[descriptionValueWrapStyle]}>
                    {canEditDescription ? (
                      <InlineSelectDialogEditor
                        dialogId={`job-description-${job.id}`}
                        action={routes.jobs.updateDescription.href({ id: job.id })}
                        csrf={csrf}
                        fieldName="description"
                        fieldLabel="Job Description"
                        inputType="text"
                        maxLength={200}
                        placeholder="Short summary of this job's main purpose (max 200 chars)"
                        currentValue={job.description}
                        currentDisplayName={job.description}
                        emptyLabel="Not set"
                        dialogTitle="Update Job Description"
                        defaultReason="Updated job description"
                        hiddenFields={{
                          row_version: String(job.row_version),
                          return_to: sectionHref('job_info'),
                        }}
                      />
                    ) : (
                      <span>{job.description || '—'}</span>
                    )}
                  </div>
                </div>
                <div><strong>Job Type:</strong> {stream.singularLabel}</div>
                <div><strong>Status:</strong> {job.job_status}</div>
                <div><strong>Lead Executor:</strong> {job.lead_user_name ?? 'Unassigned'}</div>
                <div><strong>Designated Reviewer:</strong> {job.reviewer_user_name ?? 'Unassigned'}</div>
                <div>
                  <strong>Vessel:</strong>{' '}
                  {job.ship_id && job.ship_name ? (
                    <a href={routes.ships.detail.href({ id: job.ship_id })}>
                      {job.ship_name} {job.ship_imo_number ? `(${job.ship_imo_number})` : ''}
                    </a>
                  ) : (
                    '—'
                  )}
                </div>
                <div><strong>Organization:</strong> {job.org_name ?? '—'}</div>
                <div><strong>Responsible Office:</strong> {job.office_unit_name ?? '—'}</div>
                {job.handling_unit_name ? <div><strong>Handling Station:</strong> {job.handling_unit_name}</div> : null}
                <div mix={[editableMetaItemStyle]}>
                  <strong>Location / Port:</strong>
                  {canEditDescription ? (
                    <InlineSelectDialogEditor
                      dialogId={`job-location-${job.id}`}
                      action={routes.jobs.updateDates.href({ id: job.id })}
                      csrf={csrf}
                      fieldName="location"
                      fieldLabel="Location / Port"
                      inputType="text"
                      maxLength={100}
                      placeholder="e.g. Singapore"
                      currentValue={job.location}
                      currentDisplayName={job.location}
                      emptyLabel="Not set"
                      dialogTitle="Update Location / Port"
                      defaultReason="Updated job location"
                      hiddenFields={{
                        row_version: String(job.row_version),
                        return_to: sectionHref('job_info'),
                        commenced_date: job.commenced_date?.slice(0, 10) ?? '',
                        completed_date: job.completed_date?.slice(0, 10) ?? '',
                      }}
                    />
                  ) : (
                    <span>{job.location ?? '—'}</span>
                  )}
                </div>
                <div mix={[editableMetaItemStyle]}>
                  <strong>Start Date:</strong>
                  {canEditDescription ? (
                    <InlineSelectDialogEditor
                      dialogId={`job-commenced-date-${job.id}`}
                      action={routes.jobs.updateDates.href({ id: job.id })}
                      csrf={csrf}
                      fieldName="commenced_date"
                      fieldLabel="Start Date"
                      inputType="date"
                      currentValue={job.commenced_date?.slice(0, 10) ?? null}
                      currentDisplayName={job.commenced_date ? formatDateCell(job.commenced_date) : null}
                      emptyLabel="Not set"
                      dialogTitle="Update Start Date"
                      defaultReason="Updated job start date"
                      hiddenFields={{
                        row_version: String(job.row_version),
                        return_to: sectionHref('job_info'),
                        completed_date: job.completed_date?.slice(0, 10) ?? '',
                        location: job.location ?? '',
                      }}
                    />
                  ) : (
                    <span>{job.commenced_date ? formatDateCell(job.commenced_date) : '—'}</span>
                  )}
                </div>
                <div mix={[editableMetaItemStyle]}>
                  <strong>Completion Date:</strong>
                  {canEditDescription ? (
                    <InlineSelectDialogEditor
                      dialogId={`job-completed-date-${job.id}`}
                      action={routes.jobs.updateDates.href({ id: job.id })}
                      csrf={csrf}
                      fieldName="completed_date"
                      fieldLabel="Completion Date"
                      inputType="date"
                      currentValue={job.completed_date?.slice(0, 10) ?? null}
                      currentDisplayName={job.completed_date ? formatDateCell(job.completed_date) : null}
                      emptyLabel="Not set"
                      dialogTitle="Update Completion Date"
                      defaultReason="Updated job completion date"
                      hiddenFields={{
                        row_version: String(job.row_version),
                        return_to: sectionHref('job_info'),
                        commenced_date: job.commenced_date?.slice(0, 10) ?? '',
                        location: job.location ?? '',
                      }}
                    />
                  ) : (
                    <span>{job.completed_date ? formatDateCell(job.completed_date) : '—'}</span>
                  )}
                </div>
                {sourceRequestHref ? (
                  <div>
                    <strong>Originating Request:</strong>{' '}
                    <a href={sourceRequestHref}>
                      {job.survey_request_no ?? job.survey_request_id?.slice(0, 8)}
                    </a>
                  </div>
                ) : null}
                {job.fee !== null ? <div><strong>Estimated / Total Fee:</strong> ${job.fee}</div> : null}
              </div>
              {participants.length > 0 ? (
                <p mix={[mutedTextStyle]}>
                  <strong>Participants:</strong> {participants.map((p) => p.display_name || p.user_id).join(', ')}
                </p>
              ) : null}
            </section>

            {childJobs.length > 0 ? (
              <section mix={[panelCardStyle]}>
                <div mix={[sectionHeaderRowStyle]}>
                  <h2 mix={[sectionTitleStyle]}>Stage Sub-Jobs</h2>
                  <span mix={[countPillStyle]}>{childJobs.length}</span>
                </div>
                <ul mix={[listStyle]}>
                  {childJobs.map((cj) => (
                    <li key={cj.id} mix={[listItemStyle]}>
                      <a href={streamDetailHref(cj.job_type, cj.id)}>
                        <strong>{cj.job_type.toUpperCase()}</strong> — {cj.description || cj.id.slice(0, 8)} ({cj.job_status})
                      </a>
                    </li>
                  ))}
                </ul>
              </section>
            ) : null}
          </>
        ) : null}

        {/* ── 1. INFORMATION: LATEST JOB INFO ── */}
        {activeSection === 'latest_job_info' ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h2 mix={[sectionTitleStyle]}>Latest Prior Jobs on This Vessel / Company</h2>
              <span mix={[countPillStyle]}>{latestJobs.length}</span>
            </div>
            {latestJobs.length === 0 ? (
              <div mix={[emptyStateStyle]}>No prior jobs found for this vessel or company.</div>
            ) : (
              <div mix={[tableRegionStyle]}>
                <table mix={[dataTableStyle]}>
                  <thead mix={[tableHeadStyle]}>
                    <tr>
                      <th mix={[tableThStyle]}>Job</th>
                      <th mix={[tableThStyle]}>Stream</th>
                      <th mix={[tableThStyle]}>Status</th>
                      <th mix={[tableThStyle]}>Lead / Reviewer</th>
                      <th mix={[tableThStyle]}>Created</th>
                      <th mix={[tableThStyle]}>Links</th>
                    </tr>
                  </thead>
                  <tbody>
                    {latestJobs.map((lj) => (
                      <tr key={lj.id} mix={[tableTrStyle]}>
                        <td mix={[tableTdBoldStyle]}>{lj.description || lj.id.slice(0, 8)}</td>
                        <td mix={[tableTdStyle]}>
                          <span mix={[badgeToneStyles.neutral]}>{lj.job_type}</span>
                        </td>
                        <td mix={[tableTdStyle]}>
                          <span mix={[badgeToneStyles[jobStatusTone(lj.job_status)]]}>{lj.job_status}</span>
                        </td>
                        <td mix={[tableTdStyle]}>
                          {lj.lead_user_name ?? '—'} / {lj.reviewer_user_name ?? '—'}
                        </td>
                        <td mix={[tableTdStyle]}>{formatDateCell(lj.created_at)}</td>
                        <td mix={[tableTdStyle]}>
                          <div mix={[actionGroupStyle]}>
                            <a href={streamDetailHref(lj.job_type, lj.id)} mix={[compactSecondaryButtonStyle]}>
                              Open Job
                            </a>
                            {lj.current_report_id ? (
                              <a
                                href={routes.jobReports.detail.href({ reportId: lj.current_report_id })}
                                mix={[compactSecondaryButtonStyle]}
                              >
                                Report
                              </a>
                            ) : null}
                          </div>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>
        ) : null}

        {/* ── 2. PREPARATION: PARTICIPANTS ── */}
        {activeSection === 'participants' ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h2 mix={[sectionTitleStyle]}>Survey Participants &amp; Team Assignment</h2>
              <span mix={[countPillStyle]}>{participants.length}</span>
            </div>

            <div mix={[gridStyle]}>
              <div><strong>Lead Executor:</strong> {job.lead_user_name ?? 'Unassigned'}</div>
              <div><strong>Designated Reviewer:</strong> {job.reviewer_user_name ?? 'Unassigned'}</div>
              <div><strong>Responsible Office:</strong> {job.office_unit_name ?? '—'}</div>
              <div><strong>Handling Station:</strong> {job.handling_unit_name ?? '—'}</div>
            </div>

            {participants.length > 0 ? (
              <div mix={[tableRegionStyle]}>
                <table mix={[dataTableStyle]}>
                  <thead mix={[tableHeadStyle]}>
                    <tr>
                      <th mix={[tableThStyle]}>Staff Member</th>
                      <th mix={[tableThStyle]}>Role</th>
                      <th mix={[tableThStyle]}>Training / Monitoring</th>
                    </tr>
                  </thead>
                  <tbody>
                    {participants.map((p) => {
                      let staffMatch = staffDirectory.find((u) => u.id === p.user_id)
                      let label = p.display_name ?? staffMatch?.display_name ?? p.user_id.slice(0, 8)
                      return (
                        <tr key={p.id} mix={[tableTrStyle]}>
                          <td mix={[tableTdBoldStyle]}>{label}</td>
                          <td mix={[tableTdStyle]}>{p.is_trainee ? 'Trainee' : p.is_monitor ? 'Monitor' : 'Participant'}</td>
                          <td mix={[tableTdStyle]}>
                            {p.is_trainee ? <span mix={[badgeToneStyles.info]}>Trainee</span> : null}{' '}
                            {p.is_monitor ? <span mix={[badgeToneStyles.warn]}>Monitor</span> : null}
                            {!p.is_trainee && !p.is_monitor ? '—' : null}
                          </td>
                        </tr>
                      )
                    })}
                  </tbody>
                </table>
              </div>
            ) : (
              <div mix={[emptyStateStyle]}>No additional participants assigned beyond Lead and Reviewer.</div>
            )}

            {canAssign && leadCandidates.length > 0 && reviewerCandidates.length > 0 ? (
              <form method="post" action={routes.jobs.assign.href({ id: job.id })} mix={[dividerBlockStyle]}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="row_version" value={String(job.row_version)} />
                <input type="hidden" name="return_to" value={sectionHref('participants')} />
                <h3 mix={[sectionSubHeadingStyle]}>Assign / Update Lead &amp; Reviewer</h3>
                <div mix={[formRowStyle]}>
                  <div mix={[fieldStyle]}>
                    <label htmlFor="p-assign-lead" mix={[labelStyle]}>Lead Executor *</label>
                    <select id="p-assign-lead" name="lead_user_id" required mix={[inputStyle]}>
                      <option value="">— Select Qualified Lead —</option>
                      {leadCandidates.map((u) => (
                        <option key={u.id} value={u.id} selected={job.lead_user_id === u.id}>
                          {formatCandidateOption(u)}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div mix={[fieldStyle]}>
                    <label htmlFor="p-assign-rev" mix={[labelStyle]}>Designated Reviewer *</label>
                    <select id="p-assign-rev" name="reviewer_user_id" required mix={[inputStyle]}>
                      <option value="">— Select Qualified Reviewer —</option>
                      {reviewerCandidates.map((u) => (
                        <option key={u.id} value={u.id} selected={job.reviewer_user_id === u.id}>
                          {formatCandidateOption(u)}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div mix={[fieldStyle]}>
                    <label htmlFor="p-assign-reason" mix={[labelStyle]}>Reason *</label>
                    <input
                      id="p-assign-reason"
                      name="reason"
                      type="text"
                      required
                      defaultValue="Survey team assignment"
                      mix={[inputStyle]}
                    />
                  </div>
                  <button type="submit" mix={[primaryLinkButtonStyle]}>Save Team</button>
                </div>
              </form>
            ) : null}

            {canSetParticipants && staffDirectory.length > 0
              ? renderParticipantSetForm({
                  idPrefix: 'pp',
                  heading: 'Add Survey Participant / Trainee / Field Monitor',
                  returnSection: 'participants',
                  defaultReason: 'Assigned for survey participation',
                  buttonLabel: 'Add Participant',
                })
              : null}
          </section>
        ) : null}

        {/* ── 2. PREPARATION: SURVEY SCOPE (PERIODICAL + NON-PERIODICAL) ── */}
        {activeSection === 'scope' ? (
          <>
            {/* Panel 1: Active Job Survey Scope (survey.survey_line) */}
            <section mix={[panelCardStyle]}>
              <div mix={[sectionHeaderRowStyle]}>
                <div>
                  <h2 mix={[sectionTitleStyle]}>
                    Current Job Survey Scope <span mix={[countPillStyle]}>{surveyLines.length}</span>
                  </h2>
                  <p mix={[mutedTextStyle]}>
                    Manage periodical surveys linked to the vessel&apos;s survey schedule and non-periodical (occasional / damage / repair) surveys in <code>survey.survey_line</code>.
                  </p>
                </div>
                <div mix={[actionGroupStyle]}>
                  {!canEditScope ? <span mix={[badgeToneStyles.warn]}>Scope Locked</span> : null}
                  {!reportDetail && stream.hasReportWorkflow && role !== 'ext_user' ? (
                    <form method="post" action={routes.jobReports.open.href({ id: job.id })} mix={[inlineFormStyle]}>
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="return_to" value={sectionHref('scope')} />
                      <button type="submit" mix={[primaryLinkButtonStyle]}>Open Report Workbench</button>
                    </form>
                  ) : null}
                </div>
              </div>

              <div mix={[kpiGridStyle]}>
                <div mix={[kpiCardStyle]}>
                  <p mix={[kpiLabelStyle]}>Total Scope Lines</p>
                  <p mix={[kpiValueStyle]}>{surveyLines.length}</p>
                </div>
                <div mix={[kpiCardStyle]}>
                  <p mix={[kpiLabelStyle]}>Periodical Surveys</p>
                  <p mix={[kpiValueStyle]}>{periodicalScopeCount}</p>
                </div>
                <div mix={[kpiCardStyle]}>
                  <p mix={[kpiLabelStyle]}>Non-Periodical Surveys</p>
                  <p mix={[kpiValueStyle]}>{nonPeriodicalScopeCount}</p>
                </div>
              </div>

              {surveyLines.length === 0 ? (
                <div mix={[emptyStateStyle]}>
                  No survey lines in scope yet. Add periodical surveys from the vessel schedule or non-periodical surveys from the catalog below.
                </div>
              ) : (
                <div mix={[tableRegionStyle]}>
                  <table mix={[dataTableStyle]}>
                    <thead mix={[tableHeadStyle]}>
                      <tr>
                        <th mix={[tableThStyle]}>Category</th>
                        <th mix={[tableThStyle]}>Survey / Audit Item</th>
                        <th mix={[tableThStyle]}>Schedule / Window</th>
                        <th mix={[tableThStyle]}>Status</th>
                        <th mix={[tableThStyle]}>Credit Periodical</th>
                        <th mix={[tableThStyle]}>Checklists</th>
                        {canEditScope ? <th mix={[tableThStyle]}>Actions</th> : null}
                      </tr>
                    </thead>
                    <tbody>
                      {surveyLines.map((sl) => {
                        let cat = sl.survey_catalog_id ? catalogById.get(sl.survey_catalog_id) : undefined
                        let isPeriodical = Boolean(sl.survey_audit_id)
                        return (
                          <tr key={sl.id} mix={[tableTrStyle]}>
                            <td mix={[tableTdStyle]}>
                              <div mix={[inlineFormStyle]}>
                                <span mix={[isPeriodical ? badgeToneStyles.info : badgeToneStyles.neutral]}>
                                  {isPeriodical ? 'Periodical' : 'Non-Periodical'}
                                </span>
                                {sl.is_advance_survey ? (
                                  <span mix={[badgeToneStyles.warn]}>Advance (Early)</span>
                                ) : null}
                              </div>
                            </td>
                            <td mix={[tableTdBoldStyle]}>
                              {sl.description || cat?.name || 'Unnamed survey item'}
                              {cat ? (
                                <div mix={[mutedTextStyle]}>
                                  <span mix={[monoTextStyle]}>{cat.code}</span>
                                  {cat.certificate_type_code ? ` · Cert: ${cat.certificate_type_code}` : ''}
                                </div>
                              ) : null}
                              {sl.advance_reason ? (
                                <div mix={[mutedTextStyle]}>Advance reason: {sl.advance_reason}</div>
                              ) : null}
                            </td>
                            <td mix={[tableTdStyle]}>
                              {isPeriodical ? (
                                <>
                                  <div>Due: {formatDateCell(sl.due_date)}</div>
                                  {sl.window_from || sl.window_to ? (
                                    <div mix={[mutedTextStyle]}>
                                      {formatDateCell(sl.window_from)} &rarr; {formatDateCell(sl.window_to)}
                                    </div>
                                  ) : null}
                                  {sl.amended_anniversary_date ? (
                                    <div mix={[mutedTextStyle]}>
                                      Amended Anniversary: <strong>{formatDateCell(sl.amended_anniversary_date)}</strong>
                                    </div>
                                  ) : null}
                                  {sl.postponement_date ? (
                                    <div mix={[mutedTextStyle]}>Postponed: {formatDateCell(sl.postponement_date)}</div>
                                  ) : null}
                                  {canEditScope && sl.is_advance_survey && sl.credit_periodical ? (
                                    <form method="post" action={routes.jobs.scopeUpsert.href({ id: job.id })} mix={[inlineFormStyle]}>
                                      <input type="hidden" name="_csrf" value={csrf} />
                                      <input type="hidden" name="survey_line_id" value={sl.id} />
                                      {sl.survey_audit_id ? <input type="hidden" name="survey_audit_id" value={sl.survey_audit_id} /> : null}
                                      {sl.survey_catalog_id ? <input type="hidden" name="survey_catalog_id" value={String(sl.survey_catalog_id)} /> : null}
                                      {sl.description ? <input type="hidden" name="description" value={sl.description} /> : null}
                                      {sl.execution_status ? <input type="hidden" name="execution_status" value={sl.execution_status} /> : null}
                                      {sl.postponement_date ? <input type="hidden" name="postponement_date" value={sl.postponement_date} /> : null}
                                      <input type="hidden" name="credit_periodical" value="true" />
                                      <input type="hidden" name="is_advance_survey" value="true" />
                                      <input
                                        type="date"
                                        name="amended_anniversary_date"
                                        aria-label="Amended Anniversary Date (SOLAS I/14(h))"
                                        defaultValue={sl.amended_anniversary_date?.slice(0, 10) ?? ''}
                                        mix={[inputStyle]}
                                      />
                                      <input type="hidden" name="return_to" value={sectionHref('scope')} />
                                      <button type="submit" mix={[compactSecondaryButtonStyle]}>Save Anniv.</button>
                                    </form>
                                  ) : null}
                                </>
                              ) : (
                                <span mix={[mutedTextStyle]}>Occasional / Ad-hoc</span>
                              )}
                            </td>
                            <td mix={[tableTdStyle]}>
                              <span mix={[sl.execution_status === 'partial' ? badgeToneStyles.warn : badgeToneStyles.info]}>
                                {sl.execution_status ?? 'scheduled'}
                              </span>
                            </td>
                            <td mix={[tableTdStyle]}>
                              {isPeriodical ? (
                                canEditScope && !sl.posted_report_id ? (
                                  <form method="post" action={routes.jobs.scopeUpsert.href({ id: job.id })} mix={[inlineFormStyle]}>
                                    <input type="hidden" name="_csrf" value={csrf} />
                                    <input type="hidden" name="survey_line_id" value={sl.id} />
                                    {sl.survey_audit_id ? <input type="hidden" name="survey_audit_id" value={sl.survey_audit_id} /> : null}
                                    {sl.survey_catalog_id ? <input type="hidden" name="survey_catalog_id" value={String(sl.survey_catalog_id)} /> : null}
                                    {sl.description ? <input type="hidden" name="description" value={sl.description} /> : null}
                                    <input
                                      type="hidden"
                                      name="execution_status"
                                      value={
                                        !sl.credit_periodical && sl.execution_status === 'partial'
                                          ? 'scheduled'
                                          : (sl.execution_status ?? 'scheduled')
                                      }
                                    />
                                    {sl.postponement_date ? <input type="hidden" name="postponement_date" value={sl.postponement_date} /> : null}
                                    {sl.is_advance_survey ? <input type="hidden" name="is_advance_survey" value="true" /> : null}
                                    {sl.amended_anniversary_date ? <input type="hidden" name="amended_anniversary_date" value={sl.amended_anniversary_date} /> : null}
                                    {sl.advance_reason ? <input type="hidden" name="advance_reason" value={sl.advance_reason} /> : null}
                                    <input type="hidden" name="credit_periodical" value="false" />
                                    <input type="hidden" name="return_to" value={sectionHref('scope')} />
                                    <AutoSubmitCheckbox
                                      name="credit_periodical"
                                      value="true"
                                      checked={sl.credit_periodical}
                                      label={
                                        sl.credit_periodical
                                          ? 'Yes'
                                          : sl.execution_status === 'partial'
                                            ? 'No (Part-Held)'
                                            : 'No (Report Only)'
                                      }
                                      ariaLabel={`Credit periodical survey for ${sl.description || cat?.name || 'survey line'}`}
                                      title={
                                        sl.credit_periodical
                                          ? 'Uncheck for Report Only — vessel periodical survey status will remain unchanged'
                                          : 'Check to credit this periodical survey on report release'
                                      }
                                    />
                                  </form>
                                ) : (
                                  <span
                                    mix={[
                                      sl.credit_periodical
                                        ? badgeToneStyles.success
                                        : sl.execution_status === 'partial'
                                          ? badgeToneStyles.warn
                                          : badgeToneStyles.neutral,
                                    ]}
                                  >
                                    {sl.credit_periodical
                                      ? 'Yes'
                                      : sl.execution_status === 'partial'
                                        ? 'No (Part-Held)'
                                        : 'No (Report Only)'}
                                  </span>
                                )
                              ) : (
                                <span mix={[mutedTextStyle]}>N/A</span>
                              )}
                            </td>
                            <td mix={[tableTdStyle]}>
                              {sl.initialized ? (
                                <span mix={[badgeToneStyles.success]}>Initialized</span>
                              ) : reportDetail && isReportEditable ? (
                                <SurveyLineInitForm
                                  csrf={csrf}
                                  reportId={reportDetail.report.id}
                                  surveyLineId={sl.id}
                                  surveyCatalogId={sl.survey_catalog_id}
                                  checklistTemplates={checklistTemplates}
                                  returnTo={sectionHref('checklists')}
                                  errorReturnTo={sectionHref('scope')}
                                />
                              ) : (
                                <span mix={[mutedTextStyle]}>Pending Report</span>
                              )}
                            </td>
                            {canEditScope ? (
                              <td mix={[tableTdStyle]}>
                                <form method="post" action={routes.jobs.scopeRemove.href({ id: job.id })} mix={[inlineFormStyle]}>
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <input type="hidden" name="survey_line_id" value={sl.id} />
                                  <input type="hidden" name="return_to" value={sectionHref('scope')} />
                                  <button type="submit" mix={[compactDangerButtonStyle]}>Remove</button>
                                </form>
                              </td>
                            ) : null}
                          </tr>
                        )
                      })}
                    </tbody>
                  </table>
                </div>
              )}
            </section>

            {/* Panel 2: Periodical Surveys from Vessel Schedule (fleet.survey_audit) */}
            {job.ship_id ? (
              <section mix={[panelCardStyle]}>
                <div mix={[sectionHeaderRowStyle]}>
                  <div>
                    <h2 mix={[sectionTitleStyle]}>
                      Periodical Surveys — Vessel Survey Schedule{' '}
                      <span mix={[countPillStyle]}>{periodicalCandidates.length}</span>
                    </h2>
                    <p mix={[mutedTextStyle]}>
                      Active periodical {auditMode ? 'audits' : 'surveys'} from the vessel&apos;s class &amp; statutory schedule. Overdue and in-window items are listed first. Items not yet in window may be added <strong>in advance</strong> per IMO HSSC Res. A.1207(34) / SOLAS Reg. I/14(h) &amp; IACS UR Z7 either as <em>Advance Commencement (Part-Held)</em> without shifting the cycle or as <em>Advance Completion</em> (which amends the anniversary date or resets a 5-year renewal cycle upon release).
                    </p>
                  </div>
                </div>

                {periodicalCandidates.length === 0 ? (
                  <div mix={[emptyStateStyle]}>
                    No active periodical {auditMode ? 'audits' : 'surveys'} found on this vessel&apos;s schedule.
                  </div>
                ) : (
                  <div mix={[tableRegionStyle]}>
                    <table mix={[dataTableStyle]}>
                      <thead mix={[tableHeadStyle]}>
                        <tr>
                          <th mix={[tableThStyle]}>Survey / Audit</th>
                          <th mix={[tableThStyle]}>Window Status</th>
                          <th mix={[tableThStyle]}>Due Date</th>
                          <th mix={[tableThStyle]}>Window Range</th>
                          <th mix={[tableThStyle]}>Last Held</th>
                          <th mix={[tableThStyle]}>Scope Action</th>
                        </tr>
                      </thead>
                      <tbody>
                        {periodicalCandidates.map(({ sa, window: win, existingLine }) => {
                          let cat = sa.survey_catalog_id ? catalogById.get(sa.survey_catalog_id) : undefined
                          let isAdvanceCandidate = win.state === 'scheduled'
                          let daysEarly = isAdvanceCandidate ? daysBeforeWindow(sa.window_from) : null
                          let defaultAdvanceMode =
                            cat?.survey_audit_type_code === 'R' ? 'partial' : 'advance_complete'
                          return (
                            <tr key={sa.id} mix={[tableTrStyle]}>
                              <td mix={[tableTdBoldStyle]}>
                                {sa.description}
                                {sa.survey_catalog_code ? (
                                  <div mix={[mutedTextStyle]}>
                                    <span mix={[monoTextStyle]}>{sa.survey_catalog_code}</span>
                                    {sa.certificate_type_code ? ` · Cert: ${sa.certificate_type_code}` : ''}
                                  </div>
                                ) : null}
                              </td>
                              <td mix={[tableTdStyle]}>
                                <span mix={[badgeToneStyles[win.tone]]}>{win.label}</span>
                                {isAdvanceCandidate ? (
                                  <div mix={[mutedTextStyle]}>
                                    {daysEarly !== null ? `${daysEarly}d before window` : 'Before window (Advance)'}
                                  </div>
                                ) : null}
                              </td>
                              <td mix={[tableTdStyle]}>
                                {formatDateCell(sa.due_date)}
                                {sa.postponement_date ? (
                                  <div mix={[mutedTextStyle]}>Postponed: {formatDateCell(sa.postponement_date)}</div>
                                ) : null}
                              </td>
                              <td mix={[tableTdStyle]}>
                                {formatDateCell(sa.window_from)} &rarr; {formatDateCell(sa.window_to)}
                              </td>
                              <td mix={[tableTdStyle]}>
                                {formatDateCell(sa.last_held_date)}
                                {sa.place_held ? <div mix={[mutedTextStyle]}>{sa.place_held}</div> : null}
                              </td>
                              <td mix={[tableTdStyle]}>
                                {existingLine ? (
                                  <div mix={[inlineFormStyle]}>
                                    <span mix={[badgeToneStyles.success]}>In Scope</span>
                                    {canEditScope ? (
                                      <form method="post" action={routes.jobs.scopeRemove.href({ id: job.id })} mix={[inlineFormStyle]}>
                                        <input type="hidden" name="_csrf" value={csrf} />
                                        <input type="hidden" name="survey_line_id" value={existingLine.id} />
                                        <input type="hidden" name="return_to" value={sectionHref('scope')} />
                                        <button type="submit" mix={[compactDangerButtonStyle]}>Remove</button>
                                      </form>
                                    ) : null}
                                  </div>
                                ) : canEditScope ? (
                                  <form method="post" action={routes.jobs.scopeUpsert.href({ id: job.id })} mix={[inlineFormStyle]}>
                                    <input type="hidden" name="_csrf" value={csrf} />
                                    <input type="hidden" name="survey_audit_id" value={sa.id} />
                                    {sa.survey_catalog_id ? (
                                      <input type="hidden" name="survey_catalog_id" value={String(sa.survey_catalog_id)} />
                                    ) : null}
                                    <input type="hidden" name="description" value={sa.description} />
                                    {sa.postponement_date ? (
                                      <input type="hidden" name="postponement_date" value={sa.postponement_date} />
                                    ) : null}
                                    {isAdvanceCandidate ? (
                                      <>
                                        <select
                                          name="advance_mode"
                                          aria-label="Advance Survey Mode"
                                          defaultValue={defaultAdvanceMode}
                                          mix={[inputStyle]}
                                        >
                                          <option value="partial">Advance Commencement (Part-Held)</option>
                                          <option value="advance_complete">Advance Completion (Amend Anniv./Cycle)</option>
                                        </select>
                                        <input
                                          type="text"
                                          name="advance_reason"
                                          placeholder="Advance reason (optional)"
                                          mix={[inputStyle]}
                                        />
                                        <input type="hidden" name="return_to" value={sectionHref('scope')} />
                                        <button type="submit" mix={[compactSecondaryButtonStyle]}>+ Add in Advance</button>
                                      </>
                                    ) : (
                                      <>
                                        <input type="hidden" name="execution_status" value="scheduled" />
                                        <input type="hidden" name="credit_periodical" value="true" />
                                        <input type="hidden" name="return_to" value={sectionHref('scope')} />
                                        <button type="submit" mix={[compactSecondaryButtonStyle]}>+ Add to Scope</button>
                                      </>
                                    )}
                                  </form>
                                ) : (
                                  <span mix={[mutedTextStyle]}>Locked</span>
                                )}
                              </td>
                            </tr>
                          )
                        })}
                      </tbody>
                    </table>
                  </div>
                )}
              </section>
            ) : null}

            {/* Panel 2b: Unscheduled Periodical Surveys from Catalog (auto-creates fleet.survey_audit) */}
            {canEditScope && job.ship_id && unscheduledPeriodicalCatalog.length > 0 ? (
              <section mix={[panelCardStyle]}>
                <div mix={[sectionHeaderRowStyle]}>
                  <div>
                    <h2 mix={[sectionTitleStyle]}>
                      Add Unscheduled Periodical Survey (Advance / New Schedule Item){' '}
                      <span mix={[countPillStyle]}>{unscheduledPeriodicalCatalog.length}</span>
                    </h2>
                    <p mix={[mutedTextStyle]}>
                      Add a periodical {auditMode ? 'audit' : 'survey'} from the master catalog that is not yet in this vessel&apos;s active schedule. Adding it automatically registers and links a <code>fleet.survey_audit</code> schedule record so release crediting and HSSC cycle tracking remain intact.
                    </p>
                  </div>
                </div>
                <form method="post" action={routes.jobs.scopeUpsert.href({ id: job.id })}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="return_to" value={sectionHref('scope')} />
                  <div mix={[formRowStyle]}>
                    <div mix={[fieldStyle]}>
                      <label htmlFor="scope-unsched-per-cat" mix={[labelStyle]}>Periodical Catalog Item</label>
                      <select id="scope-unsched-per-cat" name="survey_catalog_id" required mix={[inputStyle]}>
                        <option value="">— Select Periodical Survey —</option>
                        {unscheduledPeriodicalCatalog.map((cat) => (
                          <option key={cat.id} value={String(cat.id)}>
                            {cat.code} — {cat.name}
                          </option>
                        ))}
                      </select>
                    </div>
                    <div mix={[fieldStyle]}>
                      <label htmlFor="scope-unsched-per-mode" mix={[labelStyle]}>Execution / Advance Mode</label>
                      <select id="scope-unsched-per-mode" name="advance_mode" defaultValue="advance_complete" mix={[inputStyle]}>
                        <option value="advance_complete">Advance Completion (Credit &amp; Establish Cycle)</option>
                        <option value="partial">Advance Commencement (Part-Held / No Credit Yet)</option>
                      </select>
                    </div>
                    <div mix={[fieldStyle]}>
                      <label htmlFor="scope-unsched-per-reason" mix={[labelStyle]}>Advance / Owner Request Reason</label>
                      <input
                        id="scope-unsched-per-reason"
                        name="advance_reason"
                        type="text"
                        placeholder="e.g. Owner request — carried out during dry-docking"
                        mix={[inputStyle]}
                      />
                    </div>
                    <button type="submit" mix={[secondaryLinkButtonStyle]}>+ Add Periodical Survey</button>
                  </div>
                </form>
              </section>
            ) : null}

            {/* Panel 3: Non-Periodical / Occasional Surveys (core.survey_audit_catalog where is_periodical = false) */}
            {canEditScope ? (
              <section mix={[panelCardStyle]}>
                <div mix={[sectionHeaderRowStyle]}>
                  <div>
                    <h2 mix={[sectionTitleStyle]}>Add Non-Periodical / Occasional Survey</h2>
                    <p mix={[mutedTextStyle]}>
                      Add occasional, damage, repair, modification, condition-verification, or additional {auditMode ? 'audit' : 'survey'} items not tied to a recurring periodical schedule (<code>credit_periodical = false</code>).
                    </p>
                  </div>
                </div>

                <form method="post" action={routes.jobs.scopeUpsert.href({ id: job.id })}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="credit_periodical" value="false" />
                  <input type="hidden" name="return_to" value={sectionHref('scope')} />
                  <div mix={[formRowStyle]}>
                    <div mix={[fieldStyle]}>
                      <label htmlFor="scope-np-cat" mix={[labelStyle]}>Non-Periodical Catalog Item</label>
                      <select id="scope-np-cat" name="survey_catalog_id" mix={[inputStyle]}>
                        <option value="">— Custom / Ad-hoc Item —</option>
                        {nonPeriodicalCatalog.map((cat) => (
                          <option key={cat.id} value={String(cat.id)}>
                            {cat.code} — {cat.name}
                          </option>
                        ))}
                      </select>
                    </div>
                    <div mix={[fieldStyle]}>
                      <label htmlFor="scope-np-desc" mix={[labelStyle]}>Description (optional if catalog selected)</label>
                      <input
                        id="scope-np-desc"
                        name="description"
                        type="text"
                        placeholder="e.g. Damage Survey — Port Bow Shell Plating"
                        mix={[inputStyle]}
                      />
                    </div>
                    <div mix={[fieldStyle]}>
                      <label htmlFor="scope-np-status" mix={[labelStyle]}>Initial Status</label>
                      <select id="scope-np-status" name="execution_status" mix={[inputStyle]}>
                        <option value="scheduled">Scheduled</option>
                        <option value="executing">Executing</option>
                        <option value="completed">Completed</option>
                        <option value="partial">Partial</option>
                      </select>
                    </div>
                    <button type="submit" mix={[primaryLinkButtonStyle]}>+ Add Non-Periodical Survey</button>
                  </div>
                </form>
              </section>
            ) : null}
          </>
        ) : null}

        {/* ── 2. PREPARATION: PREPARATION DOCUMENTS ── */}
        {activeSection === 'prep_docs' ? (
          <>
            <RequestDocumentsPanel
              versions={sourceRequestVersions}
              headingId="prep-request-docs-heading"
              emptyMessage="No preparation documents attached to the originating survey request."
            />
            {sourceRequest?.triage_notes ? (
              <section mix={[panelCardStyle]}>
                <h2 mix={[sectionTitleStyle]}>Triage &amp; Dispatch Notes</h2>
                <div mix={[triageNotesBoxStyle]}>{sourceRequest.triage_notes}</div>
              </section>
            ) : null}
          </>
        ) : null}

        {/* ── 2. PREPARATION: CONTINUOUS SURVEY ITEMS ── */}
        {activeSection === 'continuous_survey' ? (
          <ContinuousSurveyPanel
            csrf={csrf}
            baseHref={baseHref}
            shipId={job.ship_id}
            reportId={reportDetail?.report.id ?? null}
            isEditable={isReportEditable}
            attendanceDate={
              reportDetail?.report.lastAttendanceDate ??
              attendanceRecords[attendanceRecords.length - 1]?.attended_to ??
              null
            }
            shipHasEspNotation={Boolean(reportDetail?.job.shipHasEspNotation)}
            shipHasPmsNotation={Boolean(reportDetail?.job.shipHasPmsNotation)}
            registerItems={continuousSurveyItems}
            stagedItems={reportContent?.continuousSurveyItems ?? []}
            jobFindings={reportContent?.findings ?? []}
            jobDocuments={versions
              .filter((v) => v.scan_status === 'clean')
              .map((v) => ({ id: v.document_id, title: v.file_name }))}
            schemeFilter={csSchemeFilter}
            statusFilter={csStatusFilter}
            searchQuery={csSearchQuery}
            editLineId={editContinuousSurveyId}
          />
        ) : null}

        {/* ── 3. EXECUTION: CHECKLISTS ── */}
        {activeSection === 'checklists' && reportDetail && reportContent ? (
          <ChecklistsPanel
            csrf={csrf}
            reportId={reportDetail.report.id}
            content={reportContent}
            isEditable={isReportEditable}
            isPostApprovalEditable={reportDetail.report.status === 'onboard_approved' || reportDetail.report.status === 'approved'}
            selectedNodeFilter={selectedNodeFilter}
            showNotApplicable={showNotApplicableChecklists}
            toggleNotApplicableHref={
              `${baseHref}?section=checklists` +
              (selectedNodeFilter ? `&node=${selectedNodeFilter}` : '') +
              (showNotApplicableChecklists ? '' : '&show_na=1')
            }
            nodeFilterHref={(nodeId) =>
              `${baseHref}?section=checklists` +
              (nodeId ? `&node=${nodeId}` : '') +
              (showNotApplicableChecklists ? '&show_na=1' : '')
            }
            heading={stream.sectionLabels.checklists}
            returnTo={sectionHref('checklists')}
            jobDocuments={versions
              .filter((v) => v.scan_status === 'clean')
              .map((v) => ({ id: v.document_id, title: v.file_name }))}
          />
        ) : null}

        {/* ── 3. EXECUTION: FINDINGS & CONDITIONS ── */}
        {activeSection === 'findings' && reportDetail && reportContent ? (() => {
          let cleanJobDocs = versions
            .filter((v) => v.scan_status === 'clean')
            .map((v) => ({ id: v.document_id, title: v.file_name }))
          let breakdownNodeOptions = shipBreakdownNodes.map((n) => ({
            id: n.id,
            code: n.code,
            name: n.name,
          }))
          return (
            <>
              <FindingsPanel
                csrf={csrf}
                reportId={reportDetail.report.id}
                content={reportContent}
                isEditable={isReportEditable}
                isReportingEditable={reportDetail.report.status === 'draft' || reportDetail.report.status === 'onboard_approved'}
                heading={stream.sectionLabels.findings}
                returnTo={sectionHref('findings')}
                jobDocuments={cleanJobDocs}
                shipBreakdownNodes={breakdownNodeOptions}
                shipSurveyAudits={shipSurveyAudits}
                jobCompletedDate={job.completed_date}
                editFindingId={editFindingId}
              />

              <OpenVesselFindingsPanel
                csrf={csrf}
                reportId={reportDetail.report.id}
                content={reportContent}
                openShipFindings={openShipFindings}
                isEditable={isReportEditable}
                returnTo={sectionHref('findings')}
                jobDocuments={cleanJobDocs}
                shipBreakdownNodes={breakdownNodeOptions}
                shipSurveyAudits={shipSurveyAudits}
                selectedFindingId={vesselFindingId}
                selectedAction={vesselFindingAction}
              />
            </>
          )
        })() : null}

        {/* ── 3. EXECUTION: SURVEYS ── */}
        {activeSection === 'surveys' && reportDetail && reportContent ? (() => {
          let cleanJobDocs = versions
            .filter((v) => v.scan_status === 'clean')
            .map((v) => ({ id: v.document_id, title: v.file_name }))
          return (
            <SurveyLinesPanel
              csrf={csrf}
              reportId={reportDetail.report.id}
              content={reportContent}
              isEditable={isReportEditable}
              role={role}
              surveyCatalog={surveyCatalog}
              checklistTemplates={checklistTemplates}
              shipSurveyAudits={shipSurveyAudits}
              jobDocuments={cleanJobDocs}
              jobCompletedDate={job.completed_date}
              editSurveyLineId={editSurveyLineId}
              extendSurveyLineId={extendSurveyLineId}
              editSurveyHref={(lineId) => `${baseHref}?section=surveys&edit_survey=${lineId}`}
              extendSurveyHref={(lineId) => `${baseHref}?section=surveys&extend_survey=${lineId}`}
              heading={stream.sectionLabels.lines}
              returnTo={sectionHref('surveys')}
              checklistsReturnTo={sectionHref('checklists')}
            />
          )
        })() : null}

        {/* ── 3. EXECUTION: CERTIFICATES ── */}
        {activeSection === 'certificates' && reportDetail && reportContent ? (
          <CertificatesPanel
            csrf={csrf}
            reportId={reportDetail.report.id}
            content={reportContent}
            isEditable={isReportEditable}
            isReportingEditable={reportDetail.report.status === 'draft' || reportDetail.report.status === 'onboard_approved'}
            canReplaceLocked={
              reportDetail.report.status === 'onboard_approved' &&
              userId !== job.reviewer_user_id &&
              (userId === job.lead_user_id || userId === reportDetail.report.preparedBy || role === 'int_manager')
            }
            certificateTypes={certificateTypes}
            certificateTemplates={certificateTemplates}
            shipCertificateData={shipCertificateData}
            shipFlagCode={shipDetail?.flag_code ?? null}
            shipCertificates={shipCertificates}
            shipSurveyAudits={shipSurveyAudits}
            surveyCatalog={surveyCatalog}
            editCertificateLineId={editCertificateLineId}
            replaceCertificateLineId={replaceCertificateLineId}
            vesselCertificateId={vesselCertificateId}
            vesselCertificateAction={vesselCertificateAction}
            editCertificateHref={(lineId) => `${baseHref}?section=certificates&edit_cert=${lineId}`}
            replaceCertificateHref={(lineId) => `${baseHref}?section=certificates&replace_cert=${lineId}`}
            vesselCertificateActionHref={(certId, action) =>
              `${baseHref}?section=certificates&vessel_cert=${certId}&cert_action=${action}#vessel-cert-action-form`
            }
            heading={stream.sectionLabels.certificates}
            returnTo={sectionHref('certificates')}
          />
        ) : null}

        {/* ── 3. EXECUTION: ONBOARD STATEMENT ── */}
        {activeSection === 'statement' && reportDetail && reportContent ? (() => {
          let latestAttendance = attendanceRecords[attendanceRecords.length - 1]
          let defaultIssuedPlace =
            [latestAttendance?.port_code, latestAttendance?.location_detail].filter(Boolean).join(' — ') ||
            job.location ||
            null
          let cleanJobDocs = versions
            .filter((v) => v.scan_status === 'clean')
            .map((v) => ({ id: v.document_id, title: v.file_name }))
          return (
            <OnboardStatementPanel
              csrf={csrf}
              reportId={reportDetail.report.id}
              content={reportContent}
              isEditable={isReportEditable}
              attendanceCount={attendanceRecords.length}
              statementHref={`${routes.jobReports.detail.href({ reportId: reportDetail.report.id })}?format=statement${viewingHistorical && selectedRevisionNo ? `&rev=${selectedRevisionNo}` : ''}`}
              heading={stream.sectionLabels.statement}
              returnTo={sectionHref('statement')}
              detail={reportDetail}
              userId={userId}
              role={role}
              defaultIssuedPlace={defaultIssuedPlace}
              jobDocuments={cleanJobDocs}
              attachDocsHref={sectionHref('attach_docs')}
              approvalSectionHref={sectionHref('approval')}
            />
          )
        })() : null}

        {/* ── 4. CONCLUSION: JOB APPROVAL ── */}
        {activeSection === 'approval' ? (
          <>
            {reportDetail ? (
              <>
                <div mix={[approvalGridStyle]}>
                  <ReportWorkflowActionCard
                    csrf={csrf}
                    userId={userId}
                    role={role}
                    detail={reportDetail}
                    amendmentReasons={amendmentReasons}
                    viewingHistorical={viewingHistorical}
                    returnTo={sectionHref('approval')}
                    statementSectionHref={sectionHref('statement')}
                  />
                  <ReportCompletenessRailCard detail={reportDetail} viewingHistorical={viewingHistorical} />
                </div>
                <ReviewHistoryPanel
                  detail={reportDetail}
                  currentHref={`${baseHref}?section=approval`}
                  snapshotHref={(revNo) => `${baseHref}?section=surveys&rev=${revNo}`}
                />
              </>
            ) : (
              <>
                {renderLifecycleActionsCard('approval')}
                <section mix={[panelCardStyle]}>
                  <div mix={[sectionHeaderRowStyle]}>
                    <h2 mix={[sectionTitleStyle]}>Technical Review Rounds</h2>
                    <span mix={[countPillStyle]}>{reviews.length}</span>
                  </div>
                  {reviews.length === 0 ? (
                    <div mix={[emptyStateStyle]}>No technical review rounds recorded yet.</div>
                  ) : (
                    <ul mix={[listStyle]}>
                      {reviews.map((r) => (
                        <li key={r.id} mix={[listItemStyle]}>
                          <strong>Round {r.round_no}: {r.decision}</strong> by {r.reviewer_name ?? r.reviewer_user_id} —{' '}
                          {r.reason}
                          {r.notes ? <div mix={[mutedTextStyle]}>{r.notes}</div> : null}
                        </li>
                      ))}
                    </ul>
                  )}
                </section>
              </>
            )}
          </>
        ) : null}

        {/* ── 4. CONCLUSION: ATTACH DOCUMENTS ── */}
        {activeSection === 'attach_docs' ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h2 mix={[sectionTitleStyle]}>Job Supporting Documents</h2>
              <span mix={[countPillStyle]}>{versions.length}</span>
            </div>
            {versions.length === 0 ? (
              <div mix={[emptyStateStyle]}>No documents attached to this job yet.</div>
            ) : (
              <ul mix={[listStyle]}>
                {versions.map((v) => (
                  <li key={v.id} mix={[listItemStyle]}>
                    <strong>{v.file_name}</strong> · <span mix={[monoTextStyle]}>{v.scan_status}</span>
                  </li>
                ))}
              </ul>
            )}
          </section>
        ) : null}

        {/* ── 4. CONCLUSION: TRAINING & AUDIT TRAIL ── */}
        {activeSection === 'training_audit' ? (
          <>
            {role !== 'ext_user' && staffDirectory.length > 0 ? (
              <section mix={[panelCardStyle]}>
                <div mix={[sectionHeaderRowStyle]}>
                  <h2 mix={[sectionTitleStyle]}>RO Code Practical Training &amp; Witnessed Monitoring</h2>
                </div>

                {participants.length > 0 ? (
                  <div mix={[triageNotesBoxStyle]}>
                    <strong>Current Job Participants:</strong>{' '}
                    {participants
                      .map((p) => {
                        let staffMatch = staffDirectory.find((u) => u.id === p.user_id)
                        let label = staffMatch?.display_name ?? p.user_id.slice(0, 8)
                        let tags: string[] = []
                        if (p.is_trainee) tags.push('Trainee')
                        if (p.is_monitor) tags.push('Monitor')
                        return tags.length > 0 ? `${label} (${tags.join('/')})` : label
                      })
                      .join(', ')}
                  </div>
                ) : null}

                {canSetParticipants
                  ? renderParticipantSetForm({
                      idPrefix: 'part',
                      heading: 'Assign Survey Participant, Trainee, or Field Monitor',
                      returnSection: 'training_audit',
                      defaultReason: 'Assigned for RO Code practical training / monitoring',
                      buttonLabel: 'Save Participant',
                      gridStyle,
                    })
                  : null}

                {role === 'int_surveyor' ||
                role === 'int_auditor' ||
                role === 'int_manager' ||
                role === 'int_hr' ||
                role === 'int_compliance' ? (
                  <>
                    <form method="post" action={routes.jobs.practicalLog.href({ id: job.id })} mix={[dividerBlockStyle]}>
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="return_to" value={sectionHref('training_audit')} />
                      <h3 mix={[sectionSubHeadingStyle]}>Log Supervised Practical Training</h3>
                      <div mix={[gridStyle]}>
                        <div>
                          <label htmlFor="pt-trainee" mix={[labelStyle]}>Trainee</label>
                          <select id="pt-trainee" name="trainee_user_id" required mix={[inputStyle]}>
                            <option value="">Select trainee…</option>
                            {staffDirectory
                              .filter((u) => u.id !== userId)
                              .map((u) => (
                                <option key={u.id} value={u.id}>{u.display_name}</option>
                              ))}
                          </select>
                        </div>
                        <div>
                          <label htmlFor="pt-qual" mix={[labelStyle]}>Target Qualification</label>
                          <select id="pt-qual" name="qualification_code" required mix={[inputStyle]}>
                            <option value="">Select qualification…</option>
                            {qualificationsCatalog.map((q) => (
                              <option key={q.code} value={q.code}>
                                {q.code} — {q.name}
                              </option>
                            ))}
                          </select>
                        </div>
                        <div>
                          <label htmlFor="pt-role" mix={[labelStyle]}>Role Performed</label>
                          <select id="pt-role" name="role_performed" mix={[inputStyle]}>
                            <option value="observed">Observed</option>
                            <option value="assisted">Assisted</option>
                            <option value="led_under_supervision">Led under supervision</option>
                          </select>
                        </div>
                        <div>
                          <label htmlFor="pt-rating" mix={[labelStyle]}>Competency Rating</label>
                          <select id="pt-rating" name="competency_rating" mix={[inputStyle]}>
                            <option value="satisfactory">Satisfactory</option>
                            <option value="needs_improvement">Needs improvement</option>
                            <option value="unsatisfactory">Unsatisfactory</option>
                          </select>
                        </div>
                        <div>
                          <label htmlFor="pt-sign" mix={[labelStyle]}>Sign-Off</label>
                          <select id="pt-sign" name="sign_off" mix={[inputStyle]}>
                            <option value="true">Sign off immediately (Mentor)</option>
                            <option value="false">Log pending mentor sign-off</option>
                          </select>
                        </div>
                        <div>
                          <label htmlFor="pt-remarks" mix={[labelStyle]}>Remarks</label>
                          <input
                            id="pt-remarks"
                            name="remarks"
                            type="text"
                            placeholder="Tasks performed & assessment notes"
                            mix={[inputStyle]}
                          />
                        </div>
                      </div>
                      <button type="submit" mix={[compactSecondaryButtonStyle]}>Record Practical Training</button>
                    </form>

                    <form
                      method="post"
                      action={routes.jobs.monitoringRecord.href({ id: job.id })}
                      mix={[dividerBlockStyle]}
                    >
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="return_to" value={sectionHref('training_audit')} />
                      <h3 mix={[sectionSubHeadingStyle]}>Record Witnessed Activity Monitoring</h3>
                      <div mix={[gridStyle]}>
                        <div>
                          <label htmlFor="mon-user" mix={[labelStyle]}>Monitored Staff</label>
                          <select
                            id="mon-user"
                            name="monitored_user_id"
                            required
                            mix={[inputStyle]}
                            defaultValue={job.lead_user_id ?? ''}
                          >
                            <option value="">Select staff…</option>
                            {staffDirectory
                              .filter((u) => u.id !== userId)
                              .map((u) => (
                                <option key={u.id} value={u.id}>{u.display_name}</option>
                              ))}
                          </select>
                        </div>
                        <div>
                          <label htmlFor="mon-kind" mix={[labelStyle]}>Monitoring Kind</label>
                          <select id="mon-kind" name="monitoring_kind" mix={[inputStyle]}>
                            <option value="field_survey">Field Survey</option>
                            <option value="audit_witness">Audit Witness</option>
                            <option value="plan_approval_review">Plan Approval Review</option>
                            <option value="office_review">Office Review</option>
                          </select>
                        </div>
                        <div>
                          <label htmlFor="mon-outcome" mix={[labelStyle]}>Outcome</label>
                          <select id="mon-outcome" name="outcome" mix={[inputStyle]}>
                            <option value="satisfactory">Satisfactory</option>
                            <option value="satisfactory_with_observations">Satisfactory with observations</option>
                            <option value="unsatisfactory">Unsatisfactory</option>
                          </select>
                        </div>
                        <div>
                          <label htmlFor="mon-due" mix={[labelStyle]}>Next Monitoring Due</label>
                          <input id="mon-due" name="next_monitoring_due" type="date" required mix={[inputStyle]} />
                        </div>
                        <div>
                          <label htmlFor="mon-findings" mix={[labelStyle]}>Findings Summary</label>
                          <input
                            id="mon-findings"
                            name="findings_summary"
                            type="text"
                            required
                            placeholder="Observed compliance & technical findings"
                            mix={[inputStyle]}
                          />
                        </div>
                        <div>
                          <label htmlFor="mon-capa" mix={[labelStyle]}>Corrective Action (Optional)</label>
                          <input
                            id="mon-capa"
                            name="corrective_action"
                            type="text"
                            placeholder="Required follow-up if any"
                            mix={[inputStyle]}
                          />
                        </div>
                      </div>
                      <button type="submit" mix={[compactSecondaryButtonStyle]}>Submit Monitoring Report</button>
                    </form>
                  </>
                ) : null}
              </section>
            ) : null}

            <section mix={[panelCardStyle]}>
              <div mix={[sectionHeaderRowStyle]}>
                <h2 mix={[sectionTitleStyle]}>Audit Trail</h2>
                <span mix={[countPillStyle]}>{auditEvents.length}</span>
              </div>
              {auditEvents.length === 0 ? (
                <div mix={[emptyStateStyle]}>No audit events recorded yet.</div>
              ) : (
                <ul mix={[listStyle]}>
                  {auditEvents.map((e) => (
                    <li key={e.id} mix={[listItemStyle]}>
                      <strong>{e.event_type}</strong> · <span mix={[monoTextStyle]}>{e.occurred_at}</span>{' '}
                      {e.reason ? `— ${e.reason}` : ''}
                    </li>
                  ))}
                </ul>
              )}
            </section>
          </>
        ) : null}

        {/* ── 5. STATEMENT OF FEES: REPORT HOURS ── */}
        {activeSection === 'report_hours' ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h2 mix={[sectionTitleStyle]}>Report Hours &amp; Field Attendance</h2>
              <span mix={[countPillStyle]}>{attendanceRecords.length}</span>
            </div>

            <div mix={[kpiGridStyle]}>
              <div mix={[kpiCardStyle]}>
                <p mix={[kpiLabelStyle]}>Attendance Sessions</p>
                <p mix={[kpiValueStyle]}>{attendanceRecords.length}</p>
              </div>
              <div mix={[kpiCardStyle]}>
                <p mix={[kpiLabelStyle]}>Total Attended Hours</p>
                <p mix={[kpiValueStyle]}>{Math.round(totalAttendedHours * 100) / 100} h</p>
              </div>
            </div>

            {attendanceRecords.length > 0 ? (
              <div mix={[tableRegionStyle]}>
                <table mix={[dataTableStyle]}>
                  <thead mix={[tableHeadStyle]}>
                    <tr>
                      <th mix={[tableThStyle]}>Mode</th>
                      <th mix={[tableThStyle]}>From</th>
                      <th mix={[tableThStyle]}>To</th>
                      <th mix={[tableThStyle]}>Duration</th>
                      <th mix={[tableThStyle]}>Port / Location</th>
                    </tr>
                  </thead>
                  <tbody>
                    {attendanceRecords.map((a) => {
                      let hrs = computeDurationHours(a.attended_from, a.attended_to)
                      return (
                        <tr key={a.id} mix={[tableTrStyle]}>
                          <td mix={[tableTdBoldStyle]}>{a.attendance_mode}</td>
                          <td mix={[tableTdStyle, monoTextStyle]}>{a.attended_from}</td>
                          <td mix={[tableTdStyle, monoTextStyle]}>{a.attended_to}</td>
                          <td mix={[tableTdStyle]}>{hrs > 0 ? `${hrs} h` : '—'}</td>
                          <td mix={[tableTdStyle]}>
                            {a.port_code ? `${a.port_code} · ` : ''}
                            {a.location_detail ?? '—'}
                          </td>
                        </tr>
                      )
                    })}
                  </tbody>
                </table>
              </div>
            ) : (
              <div mix={[emptyStateStyle]}>No field attendance or report hours logged yet.</div>
            )}

            <form method="post" action={routes.jobs.attendance.href({ id: job.id })} mix={[dividerBlockStyle]}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="return_to" value={sectionHref('report_hours')} />
              <h3 mix={[sectionSubHeadingStyle]}>Log Attendance / Report Hours</h3>
              <div mix={[formRowStyle]}>
                <div mix={[fieldStyle]}>
                  <label htmlFor="att-mode" mix={[labelStyle]}>Mode *</label>
                  <select id="att-mode" name="attendance_mode" required mix={[inputStyle]}>
                    <option value="onboard_afloat">Onboard Afloat</option>
                    <option value="drydock">Drydock</option>
                    <option value="in_water">In-Water</option>
                    <option value="yard_site">Yard Site</option>
                    <option value="factory">Factory</option>
                    <option value="remote">Remote / Office</option>
                  </select>
                </div>
                <div mix={[fieldStyle]}>
                  <label htmlFor="att-from" mix={[labelStyle]}>From *</label>
                  <input id="att-from" name="attended_from" type="datetime-local" required mix={[inputStyle]} />
                </div>
                <div mix={[fieldStyle]}>
                  <label htmlFor="att-to" mix={[labelStyle]}>To *</label>
                  <input id="att-to" name="attended_to" type="datetime-local" required mix={[inputStyle]} />
                </div>
                <div mix={[fieldStyle]}>
                  <label htmlFor="att-loc" mix={[labelStyle]}>Location</label>
                  <input id="att-loc" name="location_detail" type="text" placeholder="Berth / Yard" mix={[inputStyle]} />
                </div>
                <button type="submit" mix={[primaryLinkButtonStyle]}>Log Hours</button>
              </div>
            </form>
          </section>
        ) : null}

        {/* ── 5. STATEMENT OF FEES: INVOICES ── */}
        {activeSection === 'invoices' ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h2 mix={[sectionTitleStyle]}>Invoices &amp; Billing Milestones</h2>
              <span mix={[countPillStyle]}>{billingMilestones.length}</span>
            </div>

            <div mix={[kpiGridStyle]}>
              <div mix={[kpiCardStyle]}>
                <p mix={[kpiLabelStyle]}>Billing Milestones</p>
                <p mix={[kpiValueStyle]}>{billingMilestones.length}</p>
              </div>
              <div mix={[kpiCardStyle]}>
                <p mix={[kpiLabelStyle]}>Recorded Totals</p>
                <p mix={[kpiValueStyle]}>
                  {billingByCurrency.size > 0
                    ? Array.from(billingByCurrency.entries())
                        .map(([cur, amt]) => `${cur} ${amt.toFixed(2)}`)
                        .join(' · ')
                    : job.fee !== null
                      ? `$${job.fee}`
                      : '—'}
                </p>
              </div>
            </div>

            {billingMilestones.length > 0 ? (
              <div mix={[tableRegionStyle]}>
                <table mix={[dataTableStyle]}>
                  <thead mix={[tableHeadStyle]}>
                    <tr>
                      <th mix={[tableThStyle]}>Fee Type</th>
                      <th mix={[tableThStyle]}>Amount</th>
                      <th mix={[tableThStyle]}>Status</th>
                      <th mix={[tableThStyle]}>Description</th>
                    </tr>
                  </thead>
                  <tbody>
                    {billingMilestones.map((bm) => (
                      <tr key={bm.id} mix={[tableTrStyle]}>
                        <td mix={[tableTdBoldStyle]}>{bm.fee_type}</td>
                        <td mix={[tableTdStyle, monoTextStyle]}>
                          {bm.currency} {bm.amount}
                        </td>
                        <td mix={[tableTdStyle]}>
                          <span mix={[badgeToneStyles.info]}>{bm.billed_status}</span>
                        </td>
                        <td mix={[tableTdStyle]}>{bm.description ?? '—'}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            ) : (
              <div mix={[emptyStateStyle]}>No billing milestones or invoices recorded yet.</div>
            )}

            <form method="post" action={routes.jobs.billing.href({ id: job.id })} mix={[dividerBlockStyle]}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="return_to" value={sectionHref('invoices')} />
              <h3 mix={[sectionSubHeadingStyle]}>Add Billing Milestone</h3>
              <div mix={[formRowStyle]}>
                <div mix={[fieldStyle]}>
                  <label htmlFor="bm-type" mix={[labelStyle]}>Fee Type *</label>
                  <select id="bm-type" name="fee_type" required mix={[inputStyle]}>
                    <option value="intake_fee">Intake Fee</option>
                    <option value="attendance_hourly">Attendance Hourly</option>
                    <option value="statutory_certificate_fee">Statutory Certificate Fee</option>
                    <option value="plan_appraisal_fee">Plan Appraisal Fee</option>
                    <option value="manual_support_fee">Manual Support Fee</option>
                    <option value="travel_disbursement">Travel Disbursement</option>
                  </select>
                </div>
                <div mix={[fieldStyle]}>
                  <label htmlFor="bm-amount" mix={[labelStyle]}>Amount *</label>
                  <input id="bm-amount" name="amount" type="number" step="0.01" min="0" required mix={[inputStyle]} />
                </div>
                <div mix={[fieldStyle]}>
                  <label htmlFor="bm-desc" mix={[labelStyle]}>Description</label>
                  <input id="bm-desc" name="description" type="text" placeholder="Milestone note" mix={[inputStyle]} />
                </div>
                <button type="submit" mix={[compactSecondaryButtonStyle]}>Add Billing Milestone</button>
              </div>
            </form>
          </section>
        ) : null}
      </TwoColumnWorkspace>
    )
  }
}

let descriptionRowStyle = css({
  gridColumn: '1 / -1',
  display: 'flex',
  alignItems: 'center',
  gap: '8px',
  flexWrap: 'wrap',
  paddingBottom: '8px',
  borderBottom: '1px solid #e2e8f0',
})

let descriptionLabelStyle = css({
  whiteSpace: 'nowrap',
})

let descriptionValueWrapStyle = css({
  flex: '1 1 240px',
  minWidth: 0,
})

let editableMetaItemStyle = css({
  display: 'flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: '0.35rem',
})
