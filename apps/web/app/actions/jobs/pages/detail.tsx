import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  AttendanceRecordRow,
  AuditEventRow,
  BillingMilestoneRow,
  CertificateTypeRow,
  DocumentVersionRow,
  JobAssignableStaffRow,
  JobParticipantRow,
  JobReviewRow,
  JobRow,
  QualificationRow,
  ReportAmendmentReasonRow,
  ReportTemplateRow,
  ShipBreakdownSurveyItemRow,
  ShipCertificateRow,
  ShipFindingCommentRow,
  ShipRow,
  SurveyAuditCatalogRow,
  SurveyLineRow,
  UserDirectoryRow,
} from '@mms/pgrst-client'

import { routes } from '../../../routes.ts'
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
  WorkflowStepper,
  railCardHeaderStyle,
  railCardHighlightStyle,
  railCardStyle,
  railCardTitleStyle,
  workspaceHeaderStyle,
  workspaceHeaderTitleRowStyle,
  workspaceSubtitleStyle,
  workspaceTitleStyle,
  type RailNavGroup,
  type RailNavItem,
  type WorkflowStep,
} from '../../components/two-column-workspace.tsx'
import { RequestDetailsGrid, RequestDocumentsPanel } from '../../requests/components/request-sections.tsx'
import type { DocumentVersionItem, SurveyRequestItem } from '../../requests/types.ts'
import type { JobReportContent, JobReportDetailPayload } from '../report/types.ts'
import {
  CertificatesPanel,
  ChecklistsPanel,
  FindingsPanel,
  OnboardStatementPanel,
  ReportCompletenessRailCard,
  reportStatusTone,
  ReportWorkflowActionCard,
  ReviewHistoryPanel,
  SurveyLinesPanel,
} from '../report/components/report-sections.tsx'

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
const metaListStyle = css({
  margin: 0,
  display: 'grid',
  gridTemplateColumns: 'max-content 1fr',
  columnGap: '0.75rem',
  rowGap: '0.35rem',
  fontSize: '0.84rem',
})
const metaTermStyle = css({ margin: 0, color: 'var(--muted)', fontWeight: 600 })
const metaValStyle = css({ margin: 0, color: 'var(--ink)', wordBreak: 'break-word' })
const fullWidthButtonStyle = css({ width: '100%' })
const inlineFormStyle = css({ display: 'inline-flex', alignItems: 'center' })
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

export interface JobDetailPageProps {
  csrf: string
  role: string
  userId: string
  job: JobRow
  activeSection?: JobWorkspaceSection
  selectedRevisionNo?: number | null
  selectedNodeFilter?: string | null
  shipDetail?: ShipRow | null
  shipCertificates?: ShipCertificateRow[]
  openShipFindings?: ShipFindingCommentRow[]
  latestJobs?: JobRow[]
  continuousSurveyItems?: ShipBreakdownSurveyItemRow[]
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
  reportTemplates?: ReportTemplateRow[]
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

function buildStreamWorkflowSteps(
  job: JobRow,
  reportDetail: JobReportDetailPayload | null,
  attendanceCount: number,
): WorkflowStep[] {
  let stream = getStreamConfig(job.job_type)
  let js = job.job_status
  let isCancelled = js === 'cancelled'

  if (!stream.hasReportWorkflow) {
    let stage = js === 'draft' ? 0 : js === 'assigned' ? 1 : js === 'executing' ? 2 : js === 'pending_review' ? 3 : 4
    let st = (i: number): WorkflowStep['state'] =>
      isCancelled ? (i === 0 ? 'done' : 'blocked') : stage > i ? 'done' : stage === i ? 'active' : 'pending'
    return [
      { key: 'draft', label: 'Staged Mutation Created', detail: 'Target register diff captured', state: st(0) },
      {
        key: 'assigned',
        label: 'Dual Assignment',
        detail: job.lead_user_name ? `Lead: ${job.lead_user_name}` : 'Assign lead & reviewer',
        state: st(1),
      },
      { key: 'executing', label: 'Verification', detail: 'Confirm staged payload accuracy', state: st(2) },
      {
        key: 'review',
        label: 'Independent Review',
        detail: `Reviewer: ${job.reviewer_user_name ?? 'Unassigned'}`,
        state: st(3),
      },
      {
        key: 'done',
        label: 'Executed & Closed',
        detail: 'Register updated on approval',
        state: js === 'completed' || js === 'approved' ? 'done' : st(4),
      },
    ]
  }

  let rs = reportDetail?.report.status ?? job.current_report_status ?? null
  let countersignNeeded = reportDetail?.completeness.countersignRequired ?? false

  let assignedDone = js !== 'draft'
  let execDone = rs !== null || js === 'pending_review' || js === 'approved' || js === 'completed'
  let reportDraftDone = rs !== null && rs !== 'draft'
  let csDone = rs === 'under_review' || rs === 'approved' || rs === 'released'
  let revDone = rs === 'approved' || rs === 'released' || js === 'approved' || js === 'completed'
  let relDone = rs === 'released' || js === 'completed'

  let steps: WorkflowStep[] = [
    {
      key: 'assign',
      label: 'Job Dispatch & Assignment',
      detail: job.lead_user_name ? `Lead: ${job.lead_user_name}` : 'Awaiting Lead & Reviewer',
      state: isCancelled ? 'blocked' : assignedDone ? 'done' : 'active',
    },
    {
      key: 'execute',
      label: stream.isFieldStream ? 'Field Attendance & Execution' : 'Technical Execution',
      detail: stream.isFieldStream
        ? `${attendanceCount} attendance record${attendanceCount === 1 ? '' : 's'}`
        : `Status: ${js}`,
      state: isCancelled ? 'blocked' : !assignedDone ? 'pending' : execDone ? 'done' : 'active',
    },
    {
      key: 'report_draft',
      label: 'Report Compilation',
      detail: reportDetail
        ? `${reportDetail.report.workflowTypeName} · Rev ${reportDetail.report.revisionNo}`
        : 'Open report workbench to compile results',
      state: isCancelled ? 'blocked' : !execDone ? 'pending' : reportDraftDone ? 'done' : 'active',
    },
  ]

  if (countersignNeeded || rs === 'countersign_pending') {
    steps.push({
      key: 'countersign',
      label: 'Countersignature',
      detail: rs === 'countersign_pending' ? 'Pending senior countersign' : 'Required by workflow policy',
      state: isCancelled ? 'blocked' : csDone ? 'done' : rs === 'countersign_pending' ? 'active' : 'pending',
    })
  }

  steps.push(
    {
      key: 'review',
      label: 'Technical Review',
      detail: `Reviewer: ${job.reviewer_user_name ?? 'Unassigned'}`,
      state: isCancelled
        ? 'blocked'
        : revDone
          ? 'done'
          : rs === 'under_review' || js === 'pending_review'
            ? 'active'
            : 'pending',
    },
    {
      key: 'release',
      label: 'Approval & Release',
      detail: reportDetail?.report.releasedAt
        ? `Released ${reportDetail.report.releasedAt.slice(0, 10)}`
        : 'Posts findings & certificates to register',
      state: isCancelled ? 'blocked' : relDone ? 'done' : rs === 'approved' ? 'active' : 'pending',
    },
  )

  return steps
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
      shipDetail = null,
      shipCertificates = [],
      openShipFindings = [],
      latestJobs = [],
      continuousSurveyItems = [],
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
      reportTemplates = [],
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
      scope: reportContent ? reportContent.surveyLines.length : surveyLines.length,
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

    let phaseState = (groupKey: 'information' | 'preparation' | 'execution' | 'conclusion' | 'fees'): RailNavGroup['state'] => {
      if (job.job_status === 'cancelled') return 'warn'
      switch (groupKey) {
        case 'information':
          return 'done'
        case 'preparation':
          return job.lead_user_id && job.reviewer_user_id ? 'done' : 'active'
        case 'execution':
          if (!reportDetail) return 'pending'
          return reportDetail.report.status === 'draft' ? 'active' : 'done'
        case 'conclusion':
          if (reportDetail?.report.status === 'released' || job.job_status === 'completed' || job.job_status === 'approved') {
            return 'done'
          }
          if (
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

    let totalAttendedHours = attendanceRecords.reduce(
      (sum, a) => sum + computeDurationHours(a.attended_from, a.attended_to),
      0,
    )
    let billingByCurrency = new Map<string, number>()
    for (let bm of billingMilestones) {
      let cur = bm.currency || 'USD'
      billingByCurrency.set(cur, (billingByCurrency.get(cur) ?? 0) + Number(bm.amount || 0))
    }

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
            Office: <strong>{job.office_unit_name ?? '—'}</strong>
            {job.handling_unit_name ? ` · Routed: ${job.handling_unit_name}` : ''}
            {job.fee !== null ? ` · Total Fee: $${job.fee}` : ''}
          </p>
        </div>
        <div mix={[actionGroupStyle]}>
          {sourceRequestHref ? (
            <a href={sourceRequestHref} mix={[secondaryLinkButtonStyle]}>
              Source Request: {job.survey_request_no ?? job.survey_request_id?.slice(0, 8)}
            </a>
          ) : null}
          {report && stream.supportsOnboardStatement ? (
            <a href={sectionHref('statement')} mix={[secondaryLinkButtonStyle]}>
              Onboard Statement
            </a>
          ) : null}
          {report ? (
            <a
              href={`${routes.jobReports.detail.href({ reportId: report.id })}?format=html${viewingHistorical && selectedRevisionNo ? `&rev=${selectedRevisionNo}` : ''}`}
              target="_blank"
              rel="noopener noreferrer"
              mix={[secondaryLinkButtonStyle]}
            >
              {report.status === 'released' ? 'Official HTML Report' : 'Draft Preview HTML'}
            </a>
          ) : stream.hasReportWorkflow && role !== 'ext_user' ? (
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
          <a href={streamIndexHref(stream.jobType)} mix={[secondaryLinkButtonStyle]}>
            &larr; {stream.label}
          </a>
        </div>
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

    let leadCandidates = assignableStaff.filter((u) => u.can_lead)
    let reviewerCandidates = assignableStaff.filter((u) => u.can_review)

    let rail = (
      <>
        <WorkflowStepper
          title={`${stream.singularLabel} Workflow`}
          steps={buildStreamWorkflowSteps(job, reportDetail, attendanceRecords.length)}
          statusBadge={{
            label: report ? report.status : job.job_status,
            tone: report ? reportStatusTone(report.status) : jobStatusTone(job.job_status),
          }}
        />

        <RailGroupedNav title="Workspace Sections" groups={navGroups} />

        {reportDetail ? (
          <>
            <ReportWorkflowActionCard
              csrf={csrf}
              userId={userId}
              role={role}
              detail={reportDetail}
              amendmentReasons={amendmentReasons}
              viewingHistorical={viewingHistorical}
              returnTo={sectionHref('approval')}
            />
            <ReportCompletenessRailCard detail={reportDetail} viewingHistorical={viewingHistorical} />
          </>
        ) : (
          <section mix={[canAssign || canStart || canSubmitReview || canReview ? railCardHighlightStyle : railCardStyle]}>
            <div mix={[railCardHeaderStyle]}>
              <h2 mix={[railCardTitleStyle]}>Job Actions</h2>
              <span mix={[monoTextStyle]}>v{job.row_version}</span>
            </div>

            {canAssign ? (
              leadCandidates.length > 0 && reviewerCandidates.length > 0 ? (
                <form method="post" action={routes.jobs.assign.href({ id: job.id })} mix={[stackedFormStyle]}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="row_version" value={String(job.row_version)} />
                  <input type="hidden" name="return_to" value={baseHref} />
                  <div>
                    <label htmlFor="assign-lead" mix={[labelStyle]}>Lead Executor *</label>
                    <select id="assign-lead" name="lead_user_id" required mix={[inputStyle]}>
                      <option value="">— Select Qualified Lead —</option>
                      {leadCandidates.map((u) => (
                        <option key={u.id} value={u.id} selected={job.lead_user_id === u.id}>
                          {formatCandidateOption(u)}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div>
                    <label htmlFor="assign-reviewer" mix={[labelStyle]}>Designated Reviewer *</label>
                    <select id="assign-reviewer" name="reviewer_user_id" required mix={[inputStyle]}>
                      <option value="">— Select Qualified Reviewer —</option>
                      {reviewerCandidates.map((u) => (
                        <option key={u.id} value={u.id} selected={job.reviewer_user_id === u.id}>
                          {formatCandidateOption(u)}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div>
                    <label htmlFor="assign-reason" mix={[labelStyle]}>Reason *</label>
                    <input
                      id="assign-reason"
                      name="reason"
                      type="text"
                      required
                      defaultValue="Triage dispatch assignment"
                      mix={[inputStyle]}
                    />
                  </div>
                  <button type="submit" mix={[primaryLinkButtonStyle, fullWidthButtonStyle]}>
                    Assign Lead &amp; Reviewer
                  </button>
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
                mix={[canAssign ? dividerBlockStyle : stackedFormStyle]}
              >
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="row_version" value={String(job.row_version)} />
                <input type="hidden" name="return_to" value={baseHref} />
                <button type="submit" mix={[secondaryLinkButtonStyle, fullWidthButtonStyle]}>
                  Start Execution
                </button>
              </form>
            ) : null}

            {stream.hasReportWorkflow && role !== 'ext_user' && job.job_status !== 'draft' ? (
              <form method="post" action={routes.jobReports.open.href({ id: job.id })} mix={[dividerBlockStyle]}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="return_to" value={sectionHref('surveys')} />
                <button type="submit" mix={[primaryLinkButtonStyle, fullWidthButtonStyle]}>
                  Open Report Workbench
                </button>
              </form>
            ) : null}

            {canSubmitReview ? (
              <form
                method="post"
                action={routes.jobs.submitReview.href({ id: job.id })}
                mix={[dividerBlockStyle, stackedFormStyle]}
              >
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="row_version" value={String(job.row_version)} />
                <input type="hidden" name="return_to" value={baseHref} />
                <div>
                  <label htmlFor="submit-review-reason" mix={[labelStyle]}>Submission Reason *</label>
                  <input
                    id="submit-review-reason"
                    name="reason"
                    type="text"
                    required
                    placeholder="Ready for independent technical review"
                    mix={[inputStyle]}
                  />
                </div>
                <button type="submit" mix={[primaryLinkButtonStyle, fullWidthButtonStyle]}>
                  Submit for Technical Review
                </button>
              </form>
            ) : null}

            {canReview ? (
              <form method="post" action={routes.jobs.review.href({ id: job.id })} mix={[stackedFormStyle]}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="row_version" value={String(job.row_version)} />
                <input type="hidden" name="return_to" value={baseHref} />
                <div>
                  <label htmlFor="review-reason" mix={[labelStyle]}>Decision Reason *</label>
                  <input
                    id="review-reason"
                    name="reason"
                    type="text"
                    required
                    placeholder="Verification summary"
                    mix={[inputStyle]}
                  />
                </div>
                <div>
                  <label htmlFor="review-notes" mix={[labelStyle]}>Reviewer Notes</label>
                  <input
                    id="review-notes"
                    name="notes"
                    type="text"
                    placeholder="Required for Request Revision"
                    mix={[inputStyle]}
                  />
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

            {!canAssign && !canStart && !canSubmitReview && !canReview ? (
              <p mix={[mutedTextStyle]}>
                No direct job action pending for your role in <strong>{job.job_status}</strong> state.
              </p>
            ) : null}
          </section>
        )}

        <section mix={[railCardStyle]} aria-label="Job Key Details">
          <div mix={[railCardHeaderStyle]}>
            <h2 mix={[railCardTitleStyle]}>Key Details</h2>
            <span mix={[monoTextStyle]}>{job.id.slice(0, 8)}</span>
          </div>
          <dl mix={[metaListStyle]}>
            <dt mix={[metaTermStyle]}>Lead</dt>
            <dd mix={[metaValStyle]}>{job.lead_user_name ?? 'Unassigned'}</dd>
            <dt mix={[metaTermStyle]}>Reviewer</dt>
            <dd mix={[metaValStyle]}>{job.reviewer_user_name ?? 'Unassigned'}</dd>
            <dt mix={[metaTermStyle]}>Vessel</dt>
            <dd mix={[metaValStyle]}>
              {job.ship_id && job.ship_name ? (
                <a href={routes.ships.detail.href({ id: job.ship_id })}>
                  {job.ship_name} {job.ship_imo_number ? `(${job.ship_imo_number})` : ''}
                </a>
              ) : (
                '—'
              )}
            </dd>
            <dt mix={[metaTermStyle]}>Company</dt>
            <dd mix={[metaValStyle]}>{job.org_name ?? '—'}</dd>
            {job.location ? (
              <>
                <dt mix={[metaTermStyle]}>Port / Loc</dt>
                <dd mix={[metaValStyle]}>{job.location}</dd>
              </>
            ) : null}
            {report ? (
              <>
                <dt mix={[metaTermStyle]}>Standalone</dt>
                <dd mix={[metaValStyle]}>
                  <a href={routes.jobReports.detail.href({ reportId: report.id })}>
                    Report Rev {report.revisionNo} &rarr;
                  </a>
                </dd>
              </>
            ) : null}
          </dl>
        </section>
      </>
    )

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
                  {sourceRequestHref ? (
                    <a href={sourceRequestHref} mix={[secondaryLinkButtonStyle]}>
                      View Request {job.survey_request_no ?? job.survey_request_id?.slice(0, 8)} &rarr;
                    </a>
                  ) : null}
                </div>

                {surveyLines.length > 0 ? (
                  <ul mix={[listStyle]}>
                    {surveyLines.map((sl) => (
                      <li key={sl.id} mix={[listItemStyle]}>
                        <div mix={[surveyLineRowStyle]}>
                          <strong>{sl.description || 'Unnamed survey/audit item'}</strong>
                          <span mix={[badgeToneStyles.info]}>{sl.execution_status ?? 'pending'}</span>
                        </div>
                        {sl.next_due_date || sl.range_from_date || sl.range_to_date ? (
                          <div mix={[mutedTextStyle]}>
                            {sl.next_due_date ? `Due: ${sl.next_due_date}` : ''}
                            {sl.range_from_date || sl.range_to_date
                              ? `${sl.next_due_date ? ' · ' : ''}Window: ${sl.range_from_date ?? '—'} to ${sl.range_to_date ?? '—'}`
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
                {job.location ? <div><strong>Location / Port:</strong> {job.location}</div> : null}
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

            {(role === 'int_coordinator' || role === 'int_manager' || role === 'int_compliance') &&
            staffDirectory.length > 0 ? (
              <form method="post" action={routes.jobs.participantSet.href({ id: job.id })} mix={[dividerBlockStyle]}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="return_to" value={sectionHref('participants')} />
                <h3 mix={[sectionSubHeadingStyle]}>Add Trainee or Field Monitor</h3>
                <div mix={[formRowStyle]}>
                  <div mix={[fieldStyle]}>
                    <label htmlFor="pp-user" mix={[labelStyle]}>Staff Member</label>
                    <select id="pp-user" name="user_id" required mix={[inputStyle]}>
                      <option value="">Select staff…</option>
                      {staffDirectory.map((u) => (
                        <option key={u.id} value={u.id}>{u.display_name}</option>
                      ))}
                    </select>
                  </div>
                  <div mix={[fieldStyle]}>
                    <label htmlFor="pp-role" mix={[labelStyle]}>Role on Job</label>
                    <select id="pp-role" name="participant_role" mix={[inputStyle]}>
                      <option value="trainee">Trainee (Supervised Practical)</option>
                      <option value="monitor">Field Monitor (Activity Monitoring)</option>
                    </select>
                  </div>
                  <div mix={[fieldStyle]}>
                    <label htmlFor="pp-reason" mix={[labelStyle]}>Reason</label>
                    <input
                      id="pp-reason"
                      name="reason"
                      type="text"
                      required
                      defaultValue="Assigned for supervised survey participation"
                      mix={[inputStyle]}
                    />
                  </div>
                  <button type="submit" mix={[compactSecondaryButtonStyle]}>Add Participant</button>
                </div>
              </form>
            ) : null}
          </section>
        ) : null}

        {/* ── 2. PREPARATION: SURVEY SCOPE ── */}
        {activeSection === 'scope' ? (
          <>
            <section mix={[panelCardStyle]}>
              <div mix={[sectionHeaderRowStyle]}>
                <h2 mix={[sectionTitleStyle]}>Requested Scope Lines</h2>
                <span mix={[countPillStyle]}>{surveyLines.length}</span>
              </div>
              {surveyLines.length > 0 ? (
                <ul mix={[listStyle]}>
                  {surveyLines.map((sl) => (
                    <li key={sl.id} mix={[listItemStyle]}>
                      <div mix={[surveyLineRowStyle]}>
                        <strong>{sl.description || 'Unnamed survey/audit item'}</strong>
                        <span mix={[badgeToneStyles.info]}>{sl.execution_status ?? 'pending'}</span>
                      </div>
                      {sl.next_due_date || sl.range_from_date || sl.range_to_date ? (
                        <div mix={[mutedTextStyle]}>
                          {sl.next_due_date ? `Due: ${sl.next_due_date}` : ''}
                          {sl.range_from_date || sl.range_to_date
                            ? `${sl.next_due_date ? ' · ' : ''}Window: ${sl.range_from_date ?? '—'} to ${sl.range_to_date ?? '—'}`
                            : ''}
                        </div>
                      ) : null}
                    </li>
                  ))}
                </ul>
              ) : (
                <div mix={[emptyStateStyle]}>No requested scope lines were pre-populated from a request.</div>
              )}
            </section>

            {reportDetail && reportContent ? (
              <SurveyLinesPanel
                csrf={csrf}
                reportId={reportDetail.report.id}
                content={reportContent}
                isEditable={isReportEditable}
                surveyCatalog={surveyCatalog}
                reportTemplates={reportTemplates}
                heading={`Report ${stream.sectionLabels.lines} & Checklist Initialization`}
                returnTo={sectionHref('scope')}
                checklistsReturnTo={sectionHref('checklists')}
              />
            ) : stream.hasReportWorkflow && role !== 'ext_user' ? (
              <section mix={[panelCardStyle]}>
                <div mix={[sectionHeaderRowStyle]}>
                  <h2 mix={[sectionTitleStyle]}>Report Workbench Not Yet Opened</h2>
                </div>
                <p mix={[mutedTextStyle]}>
                  Open the Report Workbench to initialize checklists, record findings, stage certificate actions, and
                  issue the Onboard Statement.
                </p>
                <form method="post" action={routes.jobReports.open.href({ id: job.id })}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="return_to" value={sectionHref('surveys')} />
                  <button type="submit" mix={[primaryLinkButtonStyle]}>Open Report Workbench</button>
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
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h2 mix={[sectionTitleStyle]}>Continuous Survey &amp; Breakdown Items (CSM / CSH)</h2>
              <div mix={[actionGroupStyle]}>
                <span mix={[countPillStyle]}>{continuousSurveyItems.length}</span>
                {job.ship_id ? (
                  <a href={routes.shipBreakdown.index.href({ id: job.ship_id })} mix={[secondaryLinkButtonStyle]}>
                    Open Ship Breakdown &rarr;
                  </a>
                ) : null}
              </div>
            </div>
            {continuousSurveyItems.length === 0 ? (
              <div mix={[emptyStateStyle]}>
                No active continuous survey or breakdown survey items registered for this vessel.
              </div>
            ) : (
              <div mix={[tableRegionStyle]}>
                <table mix={[dataTableStyle]}>
                  <thead mix={[tableHeadStyle]}>
                    <tr>
                      <th mix={[tableThStyle]}>Breakdown Node</th>
                      <th mix={[tableThStyle]}>Survey Item</th>
                      <th mix={[tableThStyle]}>Scheme</th>
                      <th mix={[tableThStyle]}>Interval</th>
                      <th mix={[tableThStyle]}>Last Credited</th>
                      <th mix={[tableThStyle]}>Next Due</th>
                      <th mix={[tableThStyle]}>Effective Due</th>
                    </tr>
                  </thead>
                  <tbody>
                    {continuousSurveyItems.map((item) => (
                      <tr key={item.id} mix={[tableTrStyle]}>
                        <td mix={[tableTdBoldStyle]}>
                          <span mix={[monoTextStyle]}>{item.node_code}</span> — {item.node_name}
                        </td>
                        <td mix={[tableTdStyle]}>
                          {item.survey_catalog_code} — {item.survey_catalog_name}
                        </td>
                        <td mix={[tableTdStyle]}>
                          <span mix={[badgeToneStyles.info]}>{item.scheme}</span>
                        </td>
                        <td mix={[tableTdStyle]}>{item.interval_months ? `${item.interval_months}m` : '—'}</td>
                        <td mix={[tableTdStyle]}>{formatDateCell(item.last_credited_date)}</td>
                        <td mix={[tableTdStyle]}>{formatDateCell(item.next_due_date)}</td>
                        <td mix={[tableTdStyle]}>
                          {formatDateCell(item.effective_due_date)}
                          {item.postponed_to ? ` (Postponed: ${formatDateCell(item.postponed_to)})` : ''}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>
        ) : null}

        {/* ── 3. EXECUTION: CHECKLISTS ── */}
        {activeSection === 'checklists' && reportDetail && reportContent ? (
          <ChecklistsPanel
            csrf={csrf}
            reportId={reportDetail.report.id}
            content={reportContent}
            isEditable={isReportEditable}
            selectedNodeFilter={selectedNodeFilter}
            nodeFilterHref={(nodeId) =>
              nodeId ? `${baseHref}?section=checklists&node=${nodeId}` : `${baseHref}?section=checklists`
            }
            heading={stream.sectionLabels.checklists}
            returnTo={sectionHref('checklists')}
          />
        ) : null}

        {/* ── 3. EXECUTION: FINDINGS & CONDITIONS ── */}
        {activeSection === 'findings' && reportDetail && reportContent ? (
          <>
            <FindingsPanel
              csrf={csrf}
              reportId={reportDetail.report.id}
              content={reportContent}
              isEditable={isReportEditable}
              heading={stream.sectionLabels.findings}
              returnTo={sectionHref('findings')}
            />

            {openShipFindings.length > 0 ? (
              <section mix={[panelCardStyle]}>
                <div mix={[sectionHeaderRowStyle]}>
                  <h2 mix={[sectionTitleStyle]}>Existing Open Vessel Findings (Register Reference)</h2>
                  <span mix={[countPillStyle]}>{openShipFindings.length}</span>
                </div>
                <div mix={[tableRegionStyle]}>
                  <table mix={[dataTableStyle]}>
                    <thead mix={[tableHeadStyle]}>
                      <tr>
                        <th mix={[tableThStyle]}>Type</th>
                        <th mix={[tableThStyle]}>Subject</th>
                        <th mix={[tableThStyle]}>Status</th>
                        <th mix={[tableThStyle]}>Issued</th>
                        <th mix={[tableThStyle]}>Due Date</th>
                      </tr>
                    </thead>
                    <tbody>
                      {openShipFindings.map((f) => (
                        <tr key={f.id} mix={[tableTrStyle]}>
                          <td mix={[tableTdStyle]}>
                            <span mix={[badgeToneStyles.warn]}>{f.finding_type_name ?? f.finding_type}</span>
                          </td>
                          <td mix={[tableTdBoldStyle]}>
                            {f.subject}
                            {f.body ? <div mix={[mutedTextStyle]}>{f.body}</div> : null}
                          </td>
                          <td mix={[tableTdStyle]}>{f.status_name ?? f.status}</td>
                          <td mix={[tableTdStyle]}>{formatDateCell(f.date_issued)}</td>
                          <td mix={[tableTdStyle]}>
                            {formatDateCell(f.due_date)}
                            {f.postponed_due_date ? ` (Postponed: ${formatDateCell(f.postponed_due_date)})` : ''}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </section>
            ) : null}
          </>
        ) : null}

        {/* ── 3. EXECUTION: SURVEYS ── */}
        {activeSection === 'surveys' && reportDetail && reportContent ? (
          <SurveyLinesPanel
            csrf={csrf}
            reportId={reportDetail.report.id}
            content={reportContent}
            isEditable={isReportEditable}
            surveyCatalog={surveyCatalog}
            reportTemplates={reportTemplates}
            heading={stream.sectionLabels.lines}
            returnTo={sectionHref('surveys')}
            checklistsReturnTo={sectionHref('checklists')}
          />
        ) : null}

        {/* ── 3. EXECUTION: CERTIFICATES ── */}
        {activeSection === 'certificates' && reportDetail && reportContent ? (
          <CertificatesPanel
            csrf={csrf}
            reportId={reportDetail.report.id}
            content={reportContent}
            isEditable={isReportEditable}
            certificateTypes={certificateTypes}
            heading={stream.sectionLabels.certificates}
            returnTo={sectionHref('certificates')}
          />
        ) : null}

        {/* ── 3. EXECUTION: ONBOARD STATEMENT ── */}
        {activeSection === 'statement' && reportDetail && reportContent ? (
          <OnboardStatementPanel
            csrf={csrf}
            reportId={reportDetail.report.id}
            content={reportContent}
            isEditable={isReportEditable}
            attendanceCount={attendanceRecords.length}
            statementHref={`${routes.jobReports.detail.href({ reportId: reportDetail.report.id })}?format=statement${viewingHistorical && selectedRevisionNo ? `&rev=${selectedRevisionNo}` : ''}`}
            heading={stream.sectionLabels.statement}
            returnTo={sectionHref('statement')}
          />
        ) : null}

        {/* ── 4. CONCLUSION: JOB APPROVAL ── */}
        {activeSection === 'approval' ? (
          <>
            {reportDetail ? (
              <ReviewHistoryPanel
                detail={reportDetail}
                currentHref={`${baseHref}?section=approval`}
                snapshotHref={(revNo) => `${baseHref}?section=surveys&rev=${revNo}`}
              />
            ) : (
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

                {role === 'int_coordinator' || role === 'int_manager' || role === 'int_compliance' ? (
                  <form method="post" action={routes.jobs.participantSet.href({ id: job.id })} mix={[dividerBlockStyle]}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="return_to" value={sectionHref('training_audit')} />
                    <h3 mix={[sectionSubHeadingStyle]}>Assign Trainee or Field Monitor</h3>
                    <div mix={[gridStyle]}>
                      <div>
                        <label htmlFor="part-user" mix={[labelStyle]}>Staff Member</label>
                        <select id="part-user" name="user_id" required mix={[inputStyle]}>
                          <option value="">Select staff…</option>
                          {staffDirectory.map((u) => (
                            <option key={u.id} value={u.id}>{u.display_name}</option>
                          ))}
                        </select>
                      </div>
                      <div>
                        <label htmlFor="part-role" mix={[labelStyle]}>Role on Job</label>
                        <select id="part-role" name="participant_role" mix={[inputStyle]}>
                          <option value="trainee">Trainee (Supervised Practical)</option>
                          <option value="monitor">Field Monitor (Activity Monitoring)</option>
                        </select>
                      </div>
                      <div>
                        <label htmlFor="part-reason" mix={[labelStyle]}>Reason</label>
                        <input
                          id="part-reason"
                          name="reason"
                          type="text"
                          required
                          defaultValue="Assigned for RO Code practical training / monitoring"
                          mix={[inputStyle]}
                        />
                      </div>
                    </div>
                    <button type="submit" mix={[compactSecondaryButtonStyle]}>Save Participant</button>
                  </form>
                ) : null}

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
