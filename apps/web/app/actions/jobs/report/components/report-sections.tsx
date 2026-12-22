import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  CertificateTemplateRow,
  CertificateTypeRow,
  ReportAmendmentReasonRow,
  ChecklistTemplateRow,
  ShipCertificateDataRow,
  ShipCertificateRow,
  ShipFindingCommentRow,
  ShipSurveyAuditRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'
import type { CertificateFieldDef } from '../../../../certificates/rml-template-binder.ts'

import { routes } from '../../../../routes.ts'
import { ChecklistItemEditor } from '../../../public/checklist-item-editor.tsx'
import { ChecklistParticularEditor } from '../../../public/checklist-particular-editor.tsx'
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
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../../theme.ts'
import {
  railCardHeaderStyle,
  railCardHighlightStyle,
  railCardStyle,
  railCardTitleStyle,
  type WorkflowStep,
} from '../../../components/two-column-workspace.tsx'
import type { JobReportContent, JobReportDetailPayload } from '../types.ts'

const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(12rem, 1fr))',
  gap: '0.75rem',
  marginBottom: '0.9rem',
})
const stackedFormStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.65rem',
})
const inlineFormStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.45rem',
  flexWrap: 'wrap',
})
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
const compactSelectStyle = css({
  padding: '0.3rem 0.45rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.84rem',
})
const metaTextStyle = css({ fontSize: '0.84rem', color: 'var(--muted)' })
const addSectionFormStyle = css({
  marginTop: '1.25rem',
  paddingTop: '1rem',
  borderTop: '1px solid var(--line)',
})
const subHeadingStyle = css({
  margin: '0 0 0.75rem',
  fontSize: '0.98rem',
  fontWeight: 700,
})
const filterRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.45rem',
  marginBottom: '0.85rem',
})
const batchBarStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  gap: '0.6rem',
  marginBottom: '0.9rem',
  padding: '0.65rem 0.85rem',
  borderRadius: '8px',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
})
const gateWarnListStyle = css({
  margin: '0.45rem 0 0',
  paddingLeft: '1.15rem',
  fontSize: '0.82rem',
  color: 'var(--warn-ink)',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.3rem',
})
const gateWarnBoxStyle = css({
  backgroundColor: 'var(--warn-bg)',
  border: '1px solid var(--warn-line)',
  color: 'var(--warn-ink)',
  borderRadius: '10px',
  padding: '0.9rem 1rem',
})
const gateOkBoxStyle = css({
  backgroundColor: 'var(--success-bg)',
  border: '1px solid var(--success-line)',
  color: 'var(--success-ink)',
  borderRadius: '10px',
  padding: '0.85rem 1rem',
  fontSize: '0.86rem',
  fontWeight: 600,
})
const secondaryActionDividerStyle = css({
  marginTop: '0.85rem',
  paddingTop: '0.85rem',
  borderTop: '1px solid var(--line)',
})
const fullWidthButtonStyle = css({
  width: '100%',
})
const hashNoteStyle = css({
  marginTop: '0.75rem',
  marginBottom: 0,
  fontSize: '0.82rem',
  color: 'var(--muted)',
  wordBreak: 'break-all',
})
const disclosureStyle = css({
  border: '1px solid var(--line)',
  borderRadius: '10px',
  padding: '0.85rem 1rem',
  backgroundColor: 'var(--panel-subtle)',
  marginTop: '0.85rem',
})
const disclosureSummaryStyle = css({
  cursor: 'pointer',
  fontWeight: 700,
  fontSize: '0.9rem',
  color: 'var(--ink)',
})

export function reportStatusTone(status: string): keyof typeof badgeToneStyles {
  if (status === 'released' || status === 'approved') return 'success'
  if (status === 'superseded') return 'danger'
  if (status === 'countersign_pending' || status === 'under_review') return 'warn'
  return 'info'
}

export function buildReportWorkflowSteps(detail: JobReportDetailPayload): WorkflowStep[] {
  let { report, job, completeness } = detail
  let status = report.status
  let order = ['draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved', 'released']
  let idx = order.indexOf(status)
  let isTerminalBad = status === 'superseded'

  let stateFor = (stepIdx: number): WorkflowStep['state'] => {
    if (isTerminalBad) return stepIdx === 0 ? 'done' : 'blocked'
    if (idx > stepIdx) return 'done'
    if (idx === stepIdx) return 'active'
    return 'pending'
  }

  let steps: WorkflowStep[] = [
    {
      key: 'draft',
      label: 'Draft & Attendance',
      detail: `Preparer: ${report.preparedByName ?? 'Lead'} · Rev ${report.revisionNo}`,
      state: stateFor(0),
    },
    {
      key: 'onboard_approved',
      label: 'Stage 1: Onboard Approval',
      detail: report.onboardApprovedAt
        ? `Locked ${report.onboardApprovedAt.slice(0, 10)} (${report.onboardApprovedByName ?? 'Lead'})`
        : report.requiresOnboardApproval
          ? 'Required before submission'
          : 'Locks survey actions & certificates onboard',
      state: report.onboardApprovedAt
        ? idx > 1
          ? 'done'
          : 'active'
        : idx > 1
          ? 'skipped'
          : stateFor(1),
    },
  ]

  if (completeness.countersignRequired || status === 'countersign_pending') {
    steps.push({
      key: 'countersign',
      label: 'Countersignature',
      detail: status === 'countersign_pending' ? 'Awaiting senior countersign' : 'Required by workflow policy',
      state: stateFor(2),
    })
  } else {
    steps.push({
      key: 'countersign',
      label: 'Countersignature',
      detail: 'Not required for this preparer',
      state: 'skipped',
    })
  }

  steps.push(
    {
      key: 'review',
      label: 'Stage 2: Technical Review',
      detail: `Reviewer: ${job.reviewerUserName ?? 'Unassigned'}`,
      state: stateFor(3),
    },
    {
      key: 'approved',
      label: 'Approved for Release',
      detail: 'Reviewer sign-off complete',
      state: stateFor(4),
    },
    {
      key: 'released',
      label: 'Final Release & Register Post',
      detail: report.releasedAt
        ? `Released ${report.releasedAt.slice(0, 10)}`
        : 'Posts lines, findings & certs to register',
      state: status === 'released' ? 'done' : stateFor(5),
    },
  )

  return steps
}

export interface ReportCompletenessRailCardProps {
  detail: JobReportDetailPayload
  viewingHistorical?: boolean
}

export function ReportCompletenessRailCard(handle: Handle<ReportCompletenessRailCardProps>) {
  return () => {
    let { detail, viewingHistorical = false } = handle.props
    let { report, completeness } = detail
    if (viewingHistorical || report.status === 'released') {
      return null
    }

    if (completeness.isComplete) {
      return (
        <section mix={[gateOkBoxStyle]} aria-label="Completeness Gate">
          ✓ Completeness Gate Passed — Ready for submission &amp; release
        </section>
      )
    }

    return (
      <section mix={[gateWarnBoxStyle]} aria-label="Completeness Gate">
        <strong>
          Completeness Gate ({completeness.issues.length} issue{completeness.issues.length === 1 ? '' : 's'})
        </strong>
        <ul mix={[gateWarnListStyle]}>
          {completeness.issues.map((iss, idx) => (
            <li key={`${iss.code}-${idx}`}>
              <code mix={[monoTextStyle]}>{iss.code}</code> — {iss.message}
            </li>
          ))}
        </ul>
      </section>
    )
  }
}

export interface ReportWorkflowActionCardProps {
  csrf: string
  userId: string
  role: string
  detail: JobReportDetailPayload
  amendmentReasons: ReportAmendmentReasonRow[]
  viewingHistorical?: boolean
  returnTo?: string
  statementSectionHref?: string
}

export function ReportWorkflowActionCard(handle: Handle<ReportWorkflowActionCardProps>) {
  return () => {
    let { csrf, userId, role, detail, amendmentReasons, viewingHistorical = false, returnTo, statementSectionHref } = handle.props
    let activeStatement = (detail.statements ?? []).find((st) => st.status !== 'superseded') ?? null
    let { report, job, completeness } = detail
    if (viewingHistorical) return null

    let isDraft = report.status === 'draft'
    let isOnboardApproved = report.status === 'onboard_approved'
    let isReviewer = userId === job.reviewerUserId
    let isLeadOrManager = userId === job.leadUserId || role === 'int_manager'
    let isAuthor = isLeadOrManager || userId === report.preparedBy
    let canOnboardApprove = isDraft && isAuthor
    let canSubmit = (isOnboardApproved || (isDraft && !report.requiresOnboardApproval)) && isAuthor
    let canCountersign = report.status === 'countersign_pending' && userId !== report.preparedBy
    let canReview = report.status === 'under_review' && isReviewer
    let canRelease = report.status === 'approved' && isReviewer
    let canAmend = report.status === 'released' && (isLeadOrManager || isReviewer)

    if (!canOnboardApprove && !canSubmit && !canCountersign && !canReview && !canRelease && !canAmend) {
      return (
        <section mix={[railCardStyle]}>
          <div mix={[railCardHeaderStyle]}>
            <h2 mix={[railCardTitleStyle]}>Workflow Action</h2>
            <span mix={[monoTextStyle]}>v{report.rowVersion}</span>
          </div>
          <p mix={[metaTextStyle]}>
            No action pending for your role in <strong>{report.status}</strong> state.
          </p>
        </section>
      )
    }

    return (
      <section mix={[railCardHighlightStyle]}>
        <div mix={[railCardHeaderStyle]}>
          <h2 mix={[railCardTitleStyle]}>Workflow Actions</h2>
          <span mix={[monoTextStyle]}>v{report.rowVersion}</span>
        </div>

        {canOnboardApprove ? (
          statementSectionHref ? (
            <div mix={[stackedFormStyle]}>
              <div mix={[metaTextStyle]}>
                <strong>Stage 1 — Onboard Approval</strong> is completed by issuing the signed Onboard Survey Statement (locks survey actions, active certificates, public findings, and before-approval checklists).
              </div>
              <a href={statementSectionHref} mix={[primaryLinkButtonStyle, fullWidthButtonStyle]}>
                Go to Onboard Statement (Stage 1)
              </a>
            </div>
          ) : (
            <form method="post" action={routes.jobReports.onboardApprove.href({ reportId: report.id })} mix={[stackedFormStyle]}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="row_version" value={String(report.rowVersion)} />
              {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
              <div>
                <label htmlFor="onboard-approve-reason" mix={[labelStyle]}>
                  Stage 1 — Onboard Approval Statement *
                </label>
                <input
                  id="onboard-approve-reason"
                  name="reason"
                  type="text"
                  required
                  defaultValue="Onboard survey completed; certificates and statement issued to Master"
                  mix={[inputStyle]}
                />
                <div mix={[metaTextStyle]}>
                  Locks survey actions, onboard certificates, public findings, and before-approval checklists while keeping post-attendance reporting open.
                </div>
              </div>
              <button type="submit" mix={[primaryLinkButtonStyle, fullWidthButtonStyle]}>
                Stage 1: Issue Onboard Statement &amp; Lock
              </button>
            </form>
          )
        ) : null}

        {isOnboardApproved ? (
          <div mix={[gateOkBoxStyle]}>
            Stage 1 Onboard Approved{report.onboardApprovedAt ? ` on ${report.onboardApprovedAt.slice(0, 10)}` : ''}
            {report.onboardApprovedByName ? ` by ${report.onboardApprovedByName}` : ''}
            {activeStatement ? ` (${activeStatement.statementNo})` : ''}. Survey actions, onboard certificates, and public findings are locked.
            {statementSectionHref ? (
              <>
                {' '}
                <a href={statementSectionHref}>Manage Statement</a>
              </>
            ) : null}
          </div>
        ) : null}

        {canSubmit ? (
          <form method="post" action={routes.jobReports.submit.href({ reportId: report.id })} mix={[stackedFormStyle]}>
            <input type="hidden" name="_csrf" value={csrf} />
            <input type="hidden" name="row_version" value={String(report.rowVersion)} />
            {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
            <div>
              <label htmlFor="submit-reason" mix={[labelStyle]}>
                {isOnboardApproved ? 'Stage 2 — Reporting Submission Reason *' : 'Direct Submission Reason *'}
              </label>
              <input
                id="submit-reason"
                name="reason"
                type="text"
                required
                defaultValue="Report complete and ready for technical review"
                mix={[inputStyle]}
              />
            </div>
            <button
              type="submit"
              mix={[isOnboardApproved ? primaryLinkButtonStyle : secondaryLinkButtonStyle, fullWidthButtonStyle]}
            >
              {completeness.countersignRequired
                ? 'Submit for Countersign'
                : isOnboardApproved
                  ? 'Submit Reporting for Stage 2 Review'
                  : 'Submit Directly for Technical Review'}
            </button>
          </form>
        ) : null}

        {canCountersign ? (
          <form method="post" action={routes.jobReports.countersign.href({ reportId: report.id })} mix={[stackedFormStyle]}>
            <input type="hidden" name="_csrf" value={csrf} />
            <input type="hidden" name="row_version" value={String(report.rowVersion)} />
            {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
            <div>
              <label htmlFor="cs-notes" mix={[labelStyle]}>Countersign Notes</label>
              <input id="cs-notes" name="notes" type="text" placeholder="Verification or return notes" mix={[inputStyle]} />
            </div>
            <div mix={[actionGroupStyle]}>
              <button type="submit" name="decision" value="countersign" mix={[primaryLinkButtonStyle]}>
                Countersign &amp; Forward
              </button>
              <button type="submit" name="decision" value="return" mix={[secondaryLinkButtonStyle]}>
                Return to Draft
              </button>
            </div>
          </form>
        ) : null}

        {canReview ? (
          <form method="post" action={routes.jobReports.review.href({ reportId: report.id })} mix={[stackedFormStyle]}>
            <input type="hidden" name="_csrf" value={csrf} />
            <input type="hidden" name="row_version" value={String(report.rowVersion)} />
            {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
            <div>
              <label htmlFor="rev-reason" mix={[labelStyle]}>Review Reason *</label>
              <input id="rev-reason" name="reason" type="text" required placeholder="Technical review outcome" mix={[inputStyle]} />
            </div>
            <div>
              <label htmlFor="rev-notes" mix={[labelStyle]}>Reviewer Notes</label>
              <input id="rev-notes" name="notes" type="text" placeholder="Required if requesting revision" mix={[inputStyle]} />
            </div>
            <div mix={[actionGroupStyle]}>
              <button
                type="submit"
                formAction={routes.jobReports.approveAndRelease.href({ reportId: report.id })}
                mix={[primaryLinkButtonStyle]}
              >
                Final Approve &amp; Release
              </button>
              <button type="submit" name="decision" value="approve" mix={[secondaryLinkButtonStyle]}>
                Approve Only (Hold Release)
              </button>
              <button type="submit" name="decision" value="request_revision" mix={[secondaryLinkButtonStyle]}>
                {report.onboardApprovedAt ? 'Return Reporting for Revision' : 'Request Revision'}
              </button>
              <button type="submit" name="decision" value="reject" mix={[compactDangerButtonStyle]}>
                Reject
              </button>
            </div>
          </form>
        ) : null}

        {canRelease ? (
          <form method="post" action={routes.jobReports.release.href({ reportId: report.id })} mix={[stackedFormStyle]}>
            <input type="hidden" name="_csrf" value={csrf} />
            <input type="hidden" name="row_version" value={String(report.rowVersion)} />
            {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
            <div>
              <label htmlFor="rel-reason" mix={[labelStyle]}>Release Statement *</label>
              <input
                id="rel-reason"
                name="reason"
                type="text"
                required
                defaultValue="Approved and released to official vessel register"
                mix={[inputStyle]}
              />
            </div>
            <button type="submit" mix={[primaryLinkButtonStyle, fullWidthButtonStyle]}>
              Release &amp; Post to Vessel Register
            </button>
          </form>
        ) : null}

        {canAmend ? (
          <form method="post" action={routes.jobReports.amend.href({ reportId: report.id })} mix={[stackedFormStyle]}>
            <input type="hidden" name="_csrf" value={csrf} />
            {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
            <div>
              <label htmlFor="amend-code" mix={[labelStyle]}>Amendment Reason *</label>
              <select id="amend-code" name="reason_code" required mix={[inputStyle]}>
                {amendmentReasons.map((ar) => (
                  <option key={ar.code} value={ar.code}>{ar.name}</option>
                ))}
              </select>
            </div>
            <div>
              <label htmlFor="amend-text" mix={[labelStyle]}>Amendment Details</label>
              <input id="amend-text" name="reason_text" type="text" placeholder="Describe what is being corrected" mix={[inputStyle]} />
            </div>
            <button type="submit" mix={[primaryLinkButtonStyle, fullWidthButtonStyle]}>
              Open Amendment (Rev {report.revisionNo + 1})
            </button>
          </form>
        ) : null}

      </section>
    )
  }
}

export interface SurveyLineInitFormProps {
  csrf: string
  reportId: string
  surveyLineId: string
  surveyCatalogId: number | null | undefined
  checklistTemplates: ChecklistTemplateRow[]
  returnTo?: string
  errorReturnTo?: string
}

/** Inline checklist initialization form shared by Job Scope and Report Survey Lines views. */
export function SurveyLineInitForm(handle: Handle<SurveyLineInitFormProps>) {
  return () => {
    let {
      csrf,
      reportId,
      surveyLineId,
      surveyCatalogId,
      checklistTemplates,
      returnTo,
      errorReturnTo,
    } = handle.props

    let publishedTemplates = checklistTemplates.filter((t) => t.status === 'published')
    let defaultPublished = surveyCatalogId
      ? publishedTemplates.find((t) => t.survey_catalog_id === surveyCatalogId)
      : undefined
    let matchingNonPublished =
      !defaultPublished && surveyCatalogId
        ? checklistTemplates.find((t) => t.survey_catalog_id === surveyCatalogId)
        : undefined
    let defaultOptionLabel = defaultPublished
      ? `Default (${defaultPublished.code})`
      : matchingNonPublished
        ? `No published default (${matchingNonPublished.code} is ${matchingNonPublished.status})`
        : 'Default checklist (none linked)'

    return (
      <form
        method="post"
        action={routes.jobReports.surveyLineInit.href({ reportId })}
        mix={[inlineFormStyle]}
      >
        <input type="hidden" name="_csrf" value={csrf} />
        <input type="hidden" name="survey_line_id" value={surveyLineId} />
        {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
        {errorReturnTo ? <input type="hidden" name="error_return_to" value={errorReturnTo} /> : null}
        {checklistTemplates.length > 0 ? (
          <select name="checklist_template_code" aria-label="Checklist Template" mix={[compactSelectStyle]}>
            <option value="">{defaultOptionLabel}</option>
            {publishedTemplates.map((t) => (
              <option key={t.code} value={t.code}>{t.code}</option>
            ))}
          </select>
        ) : null}
        <button type="submit" mix={[compactSecondaryButtonStyle]}>Init Checklists</button>
      </form>
    )
  }
}

function surveyExecutionStatusMeta(status: string | null | undefined): {
  label: string
  tone: keyof typeof badgeToneStyles
} {
  switch (status) {
    case 'completed':
      return { label: 'Completed', tone: 'success' }
    case 'partial':
      return { label: 'Part-Held (Commenced)', tone: 'warn' }
    case 'executing':
      return { label: 'Executing', tone: 'info' }
    case 'postponed':
      return { label: 'Postponed', tone: 'warn' }
    default:
      return { label: 'Scheduled', tone: 'neutral' }
  }
}

function extensionBasisLabel(basis: string | null | undefined): string {
  switch (basis) {
    case 'solas_i_14_e':
      return 'SOLAS I/14(e) (max 3m)'
    case 'solas_i_14_f':
      return 'SOLAS I/14(f) (max 1m)'
    case 'class_postponement':
      return 'Class Postponement (MMS Pt.1 Ch.3)'
    case 'iacs_ur_z21':
      return 'IACS UR Z21 (Tailshaft)'
    case 'force_majeure_class':
      return 'Class Force Majeure Bypass'
    default:
      return basis ?? ''
  }
}

function advanceModeLabel(mode: string | null | undefined): string {
  if (mode === 'amend_expiry') return 'Amend Expiry (SOLAS I/14(h)(ii))'
  if (mode === 'keep_expiry_add_surveys') return 'Keep Expiry & Add Surveys (SOLAS I/14(h)(iii))'
  return ''
}

function addMonthsIso(isoDate: string, months: number): string | null {
  let parts = isoDate.slice(0, 10).split('-').map((n) => Number.parseInt(n, 10))
  if (parts.length !== 3 || parts.some((n) => Number.isNaN(n))) return null
  let d = new Date(Date.UTC(parts[0]!, parts[1]! - 1 + months, parts[2]!))
  if (Number.isNaN(d.getTime())) return null
  return d.toISOString().slice(0, 10)
}

function surveyWindowStatusMeta(
  sa: ShipSurveyAuditRow | undefined,
  sl: JobReportContent['surveyLines'][number],
): { label: string; tone: keyof typeof badgeToneStyles } | null {
  let today = new Date().toISOString().slice(0, 10)
  let extUntil = sa?.extension_until?.slice(0, 10) ?? null
  let postDate = sl.postponementDate?.slice(0, 10) ?? sa?.postponement_date?.slice(0, 10) ?? null
  let winFrom = sl.windowFrom?.slice(0, 10) ?? sa?.window_from?.slice(0, 10) ?? null
  let winTo = sl.windowTo?.slice(0, 10) ?? sa?.window_to?.slice(0, 10) ?? null
  let dueDate = sl.dueDate?.slice(0, 10) ?? sa?.due_date?.slice(0, 10) ?? null
  let effectiveEnd = extUntil ?? postDate ?? winTo ?? dueDate
  if (!effectiveEnd && !winFrom) return null
  if (extUntil && today <= extUntil) return { label: 'Extended', tone: 'info' }
  if (effectiveEnd && today > effectiveEnd) return { label: 'Overdue', tone: 'danger' }
  if (winFrom && today < winFrom) return { label: 'Before Window', tone: 'neutral' }
  if (winFrom && today >= winFrom) return { label: 'In Window', tone: 'warn' }
  return { label: 'Scheduled', tone: 'neutral' }
}

const checkboxRowStyle = css({
  display: 'flex',
  alignItems: 'flex-start',
  gap: '0.5rem',
  fontSize: '0.86rem',
  lineHeight: 1.4,
})

const subSectionBoxStyle = css({
  marginTop: '0.75rem',
  marginBottom: '0.75rem',
  padding: '0.75rem 0.9rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
})

export interface SurveyLinesPanelProps {
  csrf: string
  reportId: string
  content: JobReportContent
  isEditable: boolean
  role?: string
  surveyCatalog: SurveyAuditCatalogRow[]
  checklistTemplates: ChecklistTemplateRow[]
  shipSurveyAudits?: ShipSurveyAuditRow[]
  jobDocuments?: Array<{ id: string; title: string }>
  jobCompletedDate?: string | null
  editSurveyLineId?: string | null
  extendSurveyLineId?: string | null
  editSurveyHref?: (lineId: string) => string
  extendSurveyHref?: (lineId: string) => string
  heading?: string
  returnTo?: string
  checklistsReturnTo?: string
}

export function SurveyLinesPanel(handle: Handle<SurveyLinesPanelProps>) {
  return () => {
    let {
      csrf,
      reportId,
      content,
      isEditable,
      role,
      surveyCatalog,
      checklistTemplates,
      shipSurveyAudits = [],
      jobDocuments = [],
      jobCompletedDate = null,
      editSurveyLineId = null,
      extendSurveyLineId = null,
      editSurveyHref,
      extendSurveyHref,
      heading = 'Survey / Audit Lines',
      returnTo,
      checklistsReturnTo,
    } = handle.props

    let catalogById = new Map<number, SurveyAuditCatalogRow>()
    for (let c of surveyCatalog) catalogById.set(c.id, c)

    let auditById = new Map<string, ShipSurveyAuditRow>()
    for (let sa of shipSurveyAudits) auditById.set(sa.id, sa)

    let canGrantExtension = role === 'int_manager' || role === 'int_compliance'

    let effectiveDoneDateFor = (sl: JobReportContent['surveyLines'][number]): string =>
      sl.completedDate?.slice(0, 10) ?? jobCompletedDate?.slice(0, 10) ?? new Date().toISOString().slice(0, 10)

    let editingLine =
      isEditable && editSurveyLineId
        ? content.surveyLines.find(
            (sl) => sl.id === editSurveyLineId && !sl.onboardLockedAt && !sl.postedReportId,
          ) ?? null
        : null
    let editingAudit = editingLine?.surveyAuditId ? auditById.get(editingLine.surveyAuditId) : undefined
    let editingCatalog = editingLine?.surveyCatalogId ? catalogById.get(editingLine.surveyCatalogId) : undefined
    let editingIsPeriodical = Boolean(editingLine?.surveyAuditId || editingCatalog?.is_periodical)
    let editingIsRenewal =
      editingAudit?.obligation_kind === 'renewal' ||
      editingAudit?.obligation_kind === 'audit_renewal' ||
      editingCatalog?.survey_audit_type_code === 'R'
    let editingWindowFrom = editingLine?.windowFrom?.slice(0, 10) ?? editingAudit?.window_from?.slice(0, 10) ?? null
    let editingIsAutoAdvance = Boolean(
      editingLine &&
        editingIsPeriodical &&
        (editingLine.isAdvanceSurvey ||
          (editingWindowFrom && effectiveDoneDateFor(editingLine) < editingWindowFrom)),
    )

    let extendingLine =
      canGrantExtension && extendSurveyLineId
        ? content.surveyLines.find(
            (sl) => sl.id === extendSurveyLineId && Boolean(sl.surveyAuditId) && !sl.onboardLockedAt && !sl.postedReportId,
          ) ?? null
        : null
    let extendingAudit = extendingLine?.surveyAuditId ? auditById.get(extendingLine.surveyAuditId) : undefined
    let extendingCatalog = extendingLine?.surveyCatalogId ? catalogById.get(extendingLine.surveyCatalogId) : undefined
    let defaultExtensionBasis = (() => {
      if (extendingAudit?.obligation_kind === 'tailshaft') return 'iacs_ur_z21'
      if (
        extendingCatalog?.is_statutory &&
        (extendingAudit?.obligation_kind === 'renewal' || extendingAudit?.obligation_kind === 'audit_renewal')
      ) {
        return 'solas_i_14_e'
      }
      return 'class_postponement'
    })()

    let hasActiveCertAction = (sa: ShipSurveyAuditRow | undefined): boolean => {
      if (!sa) return false
      return content.certificateLines.some(
        (cl) =>
          (cl.lineStatus ?? 'active') === 'active' &&
          (cl.actionCode === 'I' || cl.actionCode === 'RI' || cl.actionCode === 'EN') &&
          ((sa.certificate_id && cl.refCertificateId === sa.certificate_id) ||
            (sa.certificate_type_code && cl.certCode === sa.certificate_type_code)),
      )
    }

    return (
      <section mix={[panelCardStyle]}>
        <div mix={[sectionHeaderRowStyle]}>
          <h2 mix={[sectionTitleStyle]}>{heading}</h2>
          <span mix={[countPillStyle]}>{content.surveyLines.length}</span>
        </div>

        {content.surveyLines.length === 0 ? (
          <div mix={[emptyStateStyle]}>
            No survey lines planned in this job&apos;s scope yet. Add survey items in the Scope section.
          </div>
        ) : (
          <div mix={[tableRegionStyle]}>
            <table mix={[dataTableStyle]}>
              <thead mix={[tableHeadStyle]}>
                <tr>
                  <th mix={[tableThStyle]}>Survey / Audit</th>
                  <th mix={[tableThStyle]}>Schedule &amp; Window</th>
                  <th mix={[tableThStyle]}>Execution Status</th>
                  <th mix={[tableThStyle]}>Credit</th>
                  {isEditable || canGrantExtension ? <th mix={[tableThStyle]}>Actions</th> : null}
                </tr>
              </thead>
              <tbody>
                {content.surveyLines.map((sl) => {
                  let cat = sl.surveyCatalogId ? catalogById.get(sl.surveyCatalogId) : undefined
                  let sa = sl.surveyAuditId ? auditById.get(sl.surveyAuditId) : undefined
                  let isPeriodical = Boolean(sl.surveyAuditId || cat?.is_periodical)
                  let isLocked = Boolean(sl.onboardLockedAt || sl.postedReportId)
                  let statusMeta = surveyExecutionStatusMeta(sl.executionStatus)
                  let winMeta = isPeriodical ? surveyWindowStatusMeta(sa, sl) : null
                  let hasStagedOperation = Boolean(
                    (sl.executionStatus && sl.executionStatus !== 'scheduled') ||
                      sl.completedDate ||
                      sl.postponementDate ||
                      sl.advanceMode ||
                      sl.amendedAnniversaryDate ||
                      sl.advanceReason ||
                      sl.dispensationI14g,
                  )
                  let advModeText = advanceModeLabel(sl.advanceMode)

                  // IACS UR Z7 15-month renewal completion clock (Gate 7j)
                  let isRenewal =
                    sa?.obligation_kind === 'renewal' ||
                    sa?.obligation_kind === 'audit_renewal' ||
                    cat?.survey_audit_type_code === 'R'
                  let renewalLimit =
                    isRenewal && sa?.commenced_date ? addMonthsIso(sa.commenced_date, 15) : null
                  let renewalLimitExceeded =
                    Boolean(renewalLimit) &&
                    sl.executionStatus === 'completed' &&
                    sl.creditPeriodical &&
                    effectiveDoneDateFor(sl) > renewalLimit!

                  // Gate 7g: postponed line missing formal extension
                  let missingExtensionApproval =
                    sl.executionStatus === 'postponed' &&
                    Boolean(sa) &&
                    (!sa?.extension_until || !sa?.extension_basis)

                  // Gate 7h: overdue statutory completion requires certificate endorsement/re-issue
                  let effStatutoryLimit =
                    sa?.extension_until?.slice(0, 10) ??
                    sa?.window_to?.slice(0, 10) ??
                    sa?.due_date?.slice(0, 10) ??
                    null
                  let needsOverdueStatutoryCert =
                    Boolean(cat?.is_statutory) &&
                    sl.executionStatus === 'completed' &&
                    sl.creditPeriodical &&
                    Boolean(effStatutoryLimit) &&
                    effectiveDoneDateFor(sl) > effStatutoryLimit! &&
                    !hasActiveCertAction(sa)

                  return (
                    <tr key={sl.id} mix={[tableTrStyle]}>
                      <td mix={[tableTdStyle]}>
                        <strong>{sl.description ?? cat?.name ?? '—'}</strong>
                        <div mix={[findingMetaRowStyle]}>
                          <span mix={[isPeriodical ? badgeToneStyles.info : badgeToneStyles.neutral]}>
                            {isPeriodical ? 'Periodical' : 'Occasional'}
                          </span>
                          {cat?.is_statutory ? <span mix={[badgeToneStyles.warn]}>Statutory</span> : null}
                          {cat?.code ? <span mix={[monoTextStyle]}>{cat.code}</span> : null}
                          {cat?.certificate_type_code || sa?.certificate_type_code ? (
                            <span mix={[metaTextStyle]}>
                              Cert: {cat?.certificate_type_code ?? sa?.certificate_type_code}
                            </span>
                          ) : null}
                        </div>
                        {sl.isAdvanceSurvey ? (
                          <div mix={[findingMetaRowStyle]}>
                            <span mix={[badgeToneStyles.warn]}>Advance (Early)</span>
                            {advModeText ? <span mix={[metaTextStyle]}>{advModeText}</span> : null}
                          </div>
                        ) : null}
                        {sl.amendedAnniversaryDate ? (
                          <div mix={[metaTextStyle]}>
                            Amended Anniv.: <strong>{sl.amendedAnniversaryDate.slice(0, 10)}</strong>
                          </div>
                        ) : null}
                        {sl.advanceReason ? (
                          <div mix={[metaTextStyle]}>Advance reason: {sl.advanceReason}</div>
                        ) : null}
                        {sl.dispensationI14g ? (
                          <div mix={[findingMetaRowStyle]}>
                            <span mix={[badgeToneStyles.info]}>SOLAS I/14(g) Dispensation</span>
                          </div>
                        ) : null}
                      </td>

                      <td mix={[tableTdStyle]}>
                        {isPeriodical ? (
                          <>
                            <div mix={[findingMetaRowStyle]}>
                              <span>Due: <strong>{sl.dueDate?.slice(0, 10) ?? sa?.due_date?.slice(0, 10) ?? '—'}</strong></span>
                              {winMeta ? <span mix={[badgeToneStyles[winMeta.tone]]}>{winMeta.label}</span> : null}
                            </div>
                            {sl.windowFrom || sl.windowTo || sa?.window_from || sa?.window_to ? (
                              <div mix={[metaTextStyle]}>
                                {(sl.windowFrom ?? sa?.window_from)?.slice(0, 10) ?? '—'} &rarr;{' '}
                                {(sl.windowTo ?? sa?.window_to)?.slice(0, 10) ?? '—'}
                              </div>
                            ) : null}
                            {sa?.commenced_date ? (
                              <div mix={[metaTextStyle]}>
                                Commenced: {sa.commenced_date.slice(0, 10)}
                                {renewalLimit ? ` · 15-mo limit: ${renewalLimit}` : ''}
                              </div>
                            ) : null}
                            {renewalLimitExceeded ? (
                              <div mix={[findingMetaRowStyle]}>
                                <span mix={[badgeToneStyles.danger]}>Exceeds 15-mo Renewal Limit (UR Z7)</span>
                              </div>
                            ) : null}
                            {sa?.extension_until ? (
                              <div mix={[metaTextStyle]}>
                                Extended until: <strong>{sa.extension_until.slice(0, 10)}</strong>
                                {sa.extension_basis ? ` (${extensionBasisLabel(sa.extension_basis)})` : ''}
                              </div>
                            ) : sl.postponementDate ? (
                              <div mix={[metaTextStyle]}>Postponed to: {sl.postponementDate.slice(0, 10)}</div>
                            ) : null}
                            {missingExtensionApproval ? (
                              <div mix={[findingMetaRowStyle]}>
                                <span mix={[badgeToneStyles.danger]}>Extension Approval Required (Gate 7g)</span>
                              </div>
                            ) : null}
                            {needsOverdueStatutoryCert ? (
                              <div mix={[findingMetaRowStyle]}>
                                <span mix={[badgeToneStyles.warn]}>Cert Action Required (SOLAS I/14(i))</span>
                              </div>
                            ) : null}
                          </>
                        ) : (
                          <span mix={[metaTextStyle]}>Non-periodical / ad-hoc</span>
                        )}
                      </td>

                      <td mix={[tableTdStyle]}>
                        <span mix={[badgeToneStyles[statusMeta.tone]]}>{statusMeta.label}</span>
                        {sl.completedDate ? (
                          <div mix={[metaTextStyle]}>Done: {sl.completedDate.slice(0, 10)}</div>
                        ) : sl.executionStatus === 'completed' && jobCompletedDate ? (
                          <div mix={[metaTextStyle]}>Job date ({jobCompletedDate.slice(0, 10)})</div>
                        ) : null}
                        {sl.postedReportId ? (
                          <div mix={[findingMetaRowStyle]}>
                            <span mix={[badgeToneStyles.success]}>Posted</span>
                          </div>
                        ) : sl.onboardLockedAt ? (
                          <div mix={[findingMetaRowStyle]}>
                            <span mix={[badgeToneStyles.warn]}>Onboard Locked</span>
                          </div>
                        ) : null}
                      </td>

                      <td mix={[tableTdStyle]}>
                        {isPeriodical ? (
                          <span
                            mix={[
                              sl.creditPeriodical
                                ? badgeToneStyles.success
                                : sl.executionStatus === 'partial'
                                  ? badgeToneStyles.warn
                                  : badgeToneStyles.neutral,
                            ]}
                          >
                            {sl.creditPeriodical
                              ? 'Yes'
                              : sl.executionStatus === 'partial'
                                ? 'No (Part-Held)'
                                : 'No (Report Only)'}
                          </span>
                        ) : (
                          <span mix={[metaTextStyle]}>N/A</span>
                        )}
                      </td>

                      {isEditable || canGrantExtension ? (
                        <td mix={[tableTdStyle]}>
                          {!isLocked ? (
                            <div mix={[inlineFormStyle]}>
                              {isEditable && editSurveyHref ? (
                                <a href={editSurveyHref(sl.id)} mix={[compactSecondaryButtonStyle]}>
                                  Edit
                                </a>
                              ) : null}
                              {isEditable && hasStagedOperation ? (
                                <form method="post" action={routes.jobReports.surveyLineReset.href({ reportId })}>
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <input type="hidden" name="survey_line_id" value={sl.id} />
                                  {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
                                  <button
                                    type="submit"
                                    mix={[compactDangerButtonStyle]}
                                    title="Cancel staged execution operation and reset to Scheduled"
                                  >
                                    Cancel Op
                                  </button>
                                </form>
                              ) : null}
                              {canGrantExtension && sl.surveyAuditId && extendSurveyHref ? (
                                <a href={extendSurveyHref(sl.id)} mix={[compactSecondaryButtonStyle]}>
                                  Extend
                                </a>
                              ) : null}
                            </div>
                          ) : (
                            <span mix={[metaTextStyle]}>Locked</span>
                          )}
                        </td>
                      ) : null}
                    </tr>
                  )
                })}
              </tbody>
            </table>
          </div>
        )}

        {editingLine ? (
          <section mix={[findingEditorCardStyle]} aria-label="Edit Survey Line">
            <div mix={[findingEditorHeaderStyle]}>
              <div>
                <h3 mix={[subHeadingStyle]}>
                  {editingLine.description ?? editingCatalog?.name ?? 'Survey Item'}
                </h3>
                <div mix={[metaTextStyle]}>
                  {editingCatalog?.code ? `${editingCatalog.code} · ` : ''}
                  {editingIsPeriodical ? 'Periodical Survey' : 'Occasional Survey'}
                  {editingLine.dueDate ? ` · Due ${editingLine.dueDate.slice(0, 10)}` : ''}
                  {` · Credit Periodical: ${editingLine.creditPeriodical ? 'Yes' : 'No'}`}
                </div>
              </div>
            </div>
            <form method="post" action={routes.jobReports.surveyLineUpsert.href({ reportId })} mix={[stackedFormStyle]}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="survey_line_id" value={editingLine.id} />
              {editingLine.surveyAuditId ? (
                <input type="hidden" name="survey_audit_id" value={editingLine.surveyAuditId} />
              ) : null}
              {editingLine.surveyCatalogId ? (
                <input type="hidden" name="survey_catalog_id" value={String(editingLine.surveyCatalogId)} />
              ) : null}
              {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}

              <div mix={[formGridStyle]}>
                <div>
                  <label htmlFor="edit-sl-status" mix={[labelStyle]}>Execution Status</label>
                  <select
                    id="edit-sl-status"
                    name="execution_status"
                    defaultValue={editingLine.executionStatus ?? 'scheduled'}
                    mix={[inputStyle]}
                  >
                    <option value="completed">Completed</option>
                    <option value="partial">Part-Held (Commenced)</option>
                    <option value="executing">Executing (In Progress)</option>
                    <option value="scheduled">Scheduled</option>
                    <option value="postponed">Postponed</option>
                  </select>
                </div>
                <div>
                  <label htmlFor="edit-sl-postponed" mix={[labelStyle]}>Postponed Until Date</label>
                  <input
                    id="edit-sl-postponed"
                    name="postponement_date"
                    type="date"
                    defaultValue={
                      editingLine.postponementDate?.slice(0, 10) ??
                      editingAudit?.extension_until?.slice(0, 10) ??
                      ''
                    }
                    mix={[inputStyle]}
                  />
                  <div mix={[metaTextStyle]}>
                    Required when status is Postponed (formal extension approval is required before release).
                  </div>
                </div>
              </div>

              {editingIsAutoAdvance ? (
                <div mix={[subSectionBoxStyle]}>
                  <div mix={[findingMetaRowStyle]}>
                    <span mix={[badgeToneStyles.warn]}>Advance Survey (SOLAS Reg. I/14(h))</span>
                    <span mix={[metaTextStyle]}>
                      Detected before window ({editingWindowFrom ?? 'early'}).
                    </span>
                  </div>
                  <div mix={[formGridStyle]}>
                    <div>
                      <label htmlFor="edit-sl-adv-mode" mix={[labelStyle]}>Advance Mode (SOLAS I/14(h))</label>
                      <select
                        id="edit-sl-adv-mode"
                        name="advance_mode"
                        defaultValue={editingLine.advanceMode ?? ''}
                        mix={[inputStyle]}
                      >
                        <option value="">— Flag / Default Policy —</option>
                        <option value="keep_expiry_add_surveys">Keep Expiry &amp; Add Surveys — I/14(h)(iii)</option>
                        <option value="amend_expiry">Amend Certificate Expiry — I/14(h)(ii)</option>
                      </select>
                    </div>
                    <div>
                      <label htmlFor="edit-sl-anniv" mix={[labelStyle]}>Amended Anniversary Date</label>
                      <input
                        id="edit-sl-anniv"
                        name="amended_anniversary_date"
                        type="date"
                        defaultValue={editingLine.amendedAnniversaryDate?.slice(0, 10) ?? ''}
                        mix={[inputStyle]}
                      />
                      <div mix={[metaTextStyle]}>Must be within 3 months after completion (SOLAS I/14(h)).</div>
                    </div>
                    <div mix={[findingFullRowFieldStyle]}>
                      <label htmlFor="edit-sl-adv-reason" mix={[labelStyle]}>Advance Survey Reason</label>
                      <input
                        id="edit-sl-adv-reason"
                        name="advance_reason"
                        type="text"
                        defaultValue={editingLine.advanceReason ?? ''}
                        placeholder="e.g. Dry-docking alignment or owner request prior to voyage"
                        mix={[inputStyle]}
                      />
                    </div>
                  </div>
                </div>
              ) : null}

              {editingIsRenewal ? (
                <div mix={[findingFieldBlockStyle]}>
                  <input type="hidden" name="dispensation_i_14_g" value="false" />
                  <label mix={[checkboxRowStyle]}>
                    <input
                      type="checkbox"
                      name="dispensation_i_14_g"
                      value="true"
                      defaultChecked={Boolean(editingLine.dispensationI14g)}
                    />
                    <span>
                      <strong>SOLAS Reg. I/14(g) Administration Dispensation</strong> — allows 5-year renewal expiry from completion date instead of existing certificate expiry.
                    </span>
                  </label>
                </div>
              ) : null}

              {editingAudit?.extension_until ? (
                <div mix={[metaTextStyle]}>
                  Approved Extension on Vessel Schedule: <strong>{editingAudit.extension_until.slice(0, 10)}</strong>
                  {editingAudit.extension_basis ? ` (${extensionBasisLabel(editingAudit.extension_basis)})` : ''}.
                </div>
              ) : null}

              <div mix={[actionGroupStyle]}>
                <button type="submit" mix={[primaryLinkButtonStyle]}>Save Changes</button>
                {canGrantExtension && editingLine.surveyAuditId && extendSurveyHref ? (
                  <a href={extendSurveyHref(editingLine.id)} mix={[secondaryLinkButtonStyle]}>
                    Grant Formal Extension
                  </a>
                ) : null}
                {returnTo ? (
                  <a href={returnTo} mix={[secondaryLinkButtonStyle]}>Cancel</a>
                ) : null}
              </div>
            </form>
          </section>
        ) : null}

        {extendingLine && extendingAudit ? (
          <section mix={[findingEditorCardStyle]} aria-label="Grant Survey Extension">
            <div mix={[findingEditorHeaderStyle]}>
              <h3 mix={[subHeadingStyle]}>
                Grant Formal Extension / Postponement — {extendingLine.description ?? extendingAudit.description}
              </h3>
            </div>
            <p mix={[metaTextStyle]}>
              Due: <strong>{extendingAudit.due_date?.slice(0, 10) ?? '—'}</strong>
              {extendingAudit.window_from || extendingAudit.window_to
                ? ` · Window: ${extendingAudit.window_from?.slice(0, 10) ?? '—'} → ${extendingAudit.window_to?.slice(0, 10) ?? '—'}`
                : ''}
              {extendingAudit.obligation_kind ? ` · Obligation: ${extendingAudit.obligation_kind}` : ''}
              {extendingAudit.extension_until ? ` · Current Extension: ${extendingAudit.extension_until.slice(0, 10)}` : ''}
            </p>
            <form method="post" action={routes.jobReports.surveyExtensionGrant.href({ reportId })} mix={[stackedFormStyle]}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="survey_audit_id" value={extendingAudit.id} />
              <input type="hidden" name="survey_line_id" value={extendingLine.id} />
              {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}

              <div mix={[formGridStyle]}>
                <div>
                  <label htmlFor="ext-basis" mix={[labelStyle]}>Regulatory Basis *</label>
                  <select
                    id="ext-basis"
                    name="extension_basis"
                    required
                    defaultValue={defaultExtensionBasis}
                    mix={[inputStyle]}
                  >
                    <option value="class_postponement">Class Postponement — MMS Rules Pt.1 Ch.3 (max 3 months)</option>
                    <option value="solas_i_14_e">SOLAS Reg. I/14(e) — Renewal Extension (max 3 months, Flag Auth required)</option>
                    <option value="solas_i_14_f">SOLAS Reg. I/14(f) — Short Voyage Extension (max 1 month, Flag Auth required)</option>
                    <option value="iacs_ur_z21">IACS UR Z21 — Tailshaft Extension (3m standard / 12m with monitoring evidence)</option>
                    <option value="force_majeure_class">Class Force Majeure Bypass — HO Compliance (evidence &amp; reason required)</option>
                  </select>
                </div>
                <div>
                  <label htmlFor="ext-until" mix={[labelStyle]}>Extension Until Date *</label>
                  <input id="ext-until" name="extension_until" type="date" required mix={[inputStyle]} />
                </div>
                <div>
                  <label htmlFor="ext-doc" mix={[labelStyle]}>Authorisation / Evidence Document</label>
                  <select id="ext-doc" name="authorisation_document_id" mix={[inputStyle]}>
                    <option value="">— None —</option>
                    {jobDocuments.map((doc) => (
                      <option key={doc.id} value={doc.id}>{doc.title}</option>
                    ))}
                  </select>
                  <div mix={[metaTextStyle]}>
                    Required for statutory SOLAS I/14(e)/(f) and Force Majeure; unlocks 12-month IACS UR Z21 tailshaft extension.
                  </div>
                </div>
                <div mix={[findingFullRowFieldStyle]}>
                  <label htmlFor="ext-reason" mix={[labelStyle]}>Justification / Reason</label>
                  <input
                    id="ext-reason"
                    name="reason"
                    type="text"
                    placeholder="Operational justification, Flag Administration reference, or force majeure basis"
                    mix={[inputStyle]}
                  />
                </div>
              </div>

              <div mix={[findingFieldBlockStyle]}>
                <input type="hidden" name="mark_postponed" value="false" />
                <label mix={[checkboxRowStyle]}>
                  <input type="checkbox" name="mark_postponed" value="true" defaultChecked />
                  <span>Also mark this survey line as <strong>Postponed</strong> on this report (non-crediting).</span>
                </label>
              </div>

              <div mix={[actionGroupStyle]}>
                <button type="submit" mix={[primaryLinkButtonStyle]}>Grant Extension</button>
                {returnTo ? (
                  <a href={returnTo} mix={[secondaryLinkButtonStyle]}>Cancel</a>
                ) : null}
              </div>
            </form>
          </section>
        ) : null}
      </section>
    )
  }
}

export interface PreviousChecklistParticular {
  itemId: number
  shipBreakdownNodeId: string | null
  attrKey: string
  attrResult: string
  unit: string | null
  releasedAt: string | null
  jobNumber: string | null
}

export interface ChecklistsPanelProps {
  csrf: string
  reportId: string
  content: JobReportContent
  isEditable: boolean
  isPostApprovalEditable?: boolean
  selectedNodeFilter: string | null
  nodeFilterHref: (nodeId: string | null) => string
  showNotApplicable?: boolean
  toggleNotApplicableHref?: string
  heading?: string
  returnTo?: string
  previousParticulars?: PreviousChecklistParticular[]
  jobDocuments?: Array<{ id: string; title: string; docType?: string | null }>
}

const RESULT_REQUIRES_REMARK = new Set(['R', 'D', 'PI', 'NA', 'OS'])

function resultBadgeTone(code: string | null) {
  if (code === 'X' || code === 'R') return badgeToneStyles.success
  if (code === 'D') return badgeToneStyles.danger
  if (code === 'PI') return badgeToneStyles.warn
  if (code === 'NA' || code === 'NS' || code === 'OS') return badgeToneStyles.info
  return badgeToneStyles.neutral
}

export function ChecklistsPanel(handle: Handle<ChecklistsPanelProps>) {
  return () => {
    let {
      csrf,
      reportId,
      content,
      isEditable,
      isPostApprovalEditable = false,
      selectedNodeFilter,
      nodeFilterHref,
      showNotApplicable = false,
      toggleNotApplicableHref,
      heading = 'Checklists & Breakdown Verification',
      returnTo,
      previousParticulars = [],
      jobDocuments = [],
    } = handle.props

    let nodeOptions = Array.from(
      new Map(
        content.checklistEntries
          .filter((e) => e.shipBreakdownNodeId)
          .map((e) => [
            e.shipBreakdownNodeId as string,
            `${e.breakdownNodeCode ?? ''} ${e.breakdownNodeName ?? ''}`.trim() || (e.shipBreakdownNodeId as string),
          ]),
      ).entries(),
    )

    let nodeScopedChecklists = selectedNodeFilter
      ? content.checklistEntries.filter((e) => e.shipBreakdownNodeId === selectedNodeFilter)
      : content.checklistEntries
    let notApplicableCount = nodeScopedChecklists.filter((e) => e.isApplicable === false).length
    let filteredChecklists = showNotApplicable
      ? nodeScopedChecklists
      : nodeScopedChecklists.filter((e) => e.isApplicable !== false)

    let checklistHeadersByLine = new Map(
      (content.jobChecklists ?? []).map((jc) => [jc.surveyLineId, jc]),
    )

    let prevMap = new Map<string, PreviousChecklistParticular>()
    for (let pp of previousParticulars) {
      prevMap.set(`${pp.itemId}:${pp.shipBreakdownNodeId ?? ''}:${pp.attrKey}`, pp)
    }

    let entriesByLine = new Map<string, typeof filteredChecklists>()
    for (let sl of content.surveyLines) {
      entriesByLine.set(sl.id, [])
    }
    for (let ce of filteredChecklists) {
      let arr = entriesByLine.get(ce.surveyLineId) ?? []
      arr.push(ce)
      entriesByLine.set(ce.surveyLineId, arr)
    }

    let totalApplicable = filteredChecklists.filter((e) => e.isApplicable !== false).length
    let totalExamined = filteredChecklists.filter(
      (e) => e.isApplicable !== false && e.result != null && e.result !== 'N' && e.result !== 'PI',
    ).length
    let totalDeficient = filteredChecklists.filter((e) => e.result === 'D').length

    return (
      <section mix={[panelCardStyle]}>
        <div mix={[sectionHeaderRowStyle]}>
          <h2 mix={[sectionTitleStyle]}>{heading}</h2>
          <div mix={[inlineFormStyle]}>
            <span mix={[countPillStyle]}>{totalExamined} / {totalApplicable} examined</span>
            {totalDeficient > 0 ? <span mix={[badgeToneStyles.danger]}>{totalDeficient} deficient</span> : null}
            {notApplicableCount > 0 && toggleNotApplicableHref ? (
              <a href={toggleNotApplicableHref} mix={[secondaryLinkButtonStyle]}>
                {showNotApplicable ? `Hide N/A (${notApplicableCount})` : `Show N/A (${notApplicableCount})`}
              </a>
            ) : null}
          </div>
        </div>

        {nodeOptions.length > 0 ? (
          <div mix={[filterRowStyle]}>
            <a
              href={nodeFilterHref(null)}
              mix={[!selectedNodeFilter ? primaryLinkButtonStyle : secondaryLinkButtonStyle]}
            >
              All Nodes ({content.checklistEntries.length})
            </a>
            {nodeOptions.map(([nodeId, label]) => (
              <a
                key={nodeId}
                href={nodeFilterHref(nodeId)}
                mix={[selectedNodeFilter === nodeId ? primaryLinkButtonStyle : secondaryLinkButtonStyle]}
              >
                {label}
              </a>
            ))}
          </div>
        ) : null}

        {content.surveyLines.length === 0 && filteredChecklists.length === 0 ? (
          <div mix={[emptyStateStyle]}>
            No survey lines or checklist entries yet. Add a Survey Line in Survey Scope and initialize its checklist.
          </div>
        ) : (
          Array.from(entriesByLine.entries()).map(([lineId, lineEntries]) => {
            let line = content.surveyLines.find((sl) => sl.id === lineId)
            let header = checklistHeadersByLine.get(lineId)
            let lineApplicable = lineEntries.filter((e) => e.isApplicable !== false).length
            let lineExamined = lineEntries.filter(
              (e) => e.isApplicable !== false && e.result != null && e.result !== 'N' && e.result !== 'PI',
            ).length

            return (
              <div key={lineId} style={{ marginTop: '1rem', paddingTop: '0.75rem', borderTop: '1px solid var(--border)' }}>
                <div mix={[sectionHeaderRowStyle]}>
                  <div>
                    <strong>{line?.description ?? 'Survey Line'}</strong>
                    {header?.templateCode ? (
                      <span mix={[badgeToneStyles.info]} style={{ marginLeft: '0.5rem' }}>
                        {header.templateCode} v{header.templateVersionNumber ?? 1}
                      </span>
                    ) : null}
                    {header?.targetFlagCode ? (
                      <span mix={[badgeToneStyles.neutral]} style={{ marginLeft: '0.35rem' }}>
                        Receiving Flag: {header.targetFlagCode}
                      </span>
                    ) : null}
                  </div>
                  <span mix={[metaTextStyle]}>
                    {lineExamined} / {lineApplicable} examined
                  </span>
                </div>

                {isEditable && lineEntries.length > 0 ? (
                  <div mix={[batchBarStyle]}>
                    <span mix={[metaTextStyle]}>Quick-fill remaining unexamined items on this survey line:</span>
                    <form method="post" action={routes.jobReports.checklistBatch.href({ reportId })} mix={[inlineFormStyle]}>
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="survey_line_id" value={lineId} />
                      <input type="hidden" name="only_unexamined" value="true" />
                      {selectedNodeFilter ? <input type="hidden" name="ship_breakdown_node_id" value={selectedNodeFilter} /> : null}
                      {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
                      <input type="hidden" name="result" value="X" />
                      <button type="submit" mix={[compactSecondaryButtonStyle]}>
                        Mark Remaining Satisfactory (X)
                      </button>
                    </form>
                  </div>
                ) : null}

                {lineEntries.length === 0 ? (
                  <div mix={[emptyStateStyle]}>
                    No checklist items on this survey line yet. Initialize from a published template in Survey Scope or add an ad-hoc item below.
                  </div>
                ) : (
                  <div mix={[tableRegionStyle]}>
                    <table mix={[dataTableStyle]}>
                      <thead mix={[tableHeadStyle]}>
                        <tr>
                          <th mix={[tableThStyle]}>Section</th>
                          <th mix={[tableThStyle]}>Item &amp; Particulars</th>
                          <th mix={[tableThStyle]}>Node / Evidence</th>
                          <th mix={[tableThStyle]}>Result &amp; Remarks</th>
                        </tr>
                      </thead>
                      <tbody>
                        {(() => {
                          let hasInheritedEntries = lineEntries.some((entry) => entry.scopeOrigin === 'inherited')
                          return lineEntries.map((ce) => {
                          let applicable = ce.isApplicable !== false

                          return (
                            <tr key={ce.id} mix={[tableTrStyle]} style={applicable ? undefined : { opacity: 0.65 }}>
                              <td mix={[tableTdStyle]}>
                                <strong>{ce.sectionCode ?? '—'}</strong>
                                <div mix={[metaTextStyle]}>{ce.sectionTitle ?? ''}</div>
                                {ce.isAdHoc ? <span mix={[badgeToneStyles.info]}>Ad-Hoc</span> : null}
                                {ce.completionStage === 'after_approval' ? <span mix={[badgeToneStyles.warn]}>After Approval</span> : null}
                                {!applicable ? <span mix={[badgeToneStyles.neutral]}>Not Applicable</span> : null}
                              </td>
                              <td mix={[tableTdStyle]}>
                                <div>
                                  <strong>{ce.itemCode ?? (ce.isAdHoc ? 'AD-HOC' : `#${ce.itemId ?? ce.id}`)}</strong>
                                  {hasInheritedEntries && ce.scopeOrigin === 'inherited' && ce.sourceTemplateCode ? (
                                    <span mix={[badgeToneStyles.neutral]} style={{ marginLeft: '0.4rem' }}>
                                      Inherited · {ce.sourceTemplateCode}
                                    </span>
                                  ) : null}
                                  {hasInheritedEntries && ce.scopeOrigin === 'primary' && !ce.isAdHoc ? (
                                    <span mix={[badgeToneStyles.info]} style={{ marginLeft: '0.4rem' }}>
                                      Add-on
                                    </span>
                                  ) : null}
                                  {ce.regReference ? (
                                    <span mix={[metaTextStyle]} style={{ marginLeft: '0.4rem' }}>[{ce.regReference}]</span>
                                  ) : null}
                                </div>
                                <div>{ce.itemContent ?? '—'}</div>
                                {!applicable && ce.applicableReason ? (
                                  <div mix={[metaTextStyle]}>{ce.applicableReason}</div>
                                ) : null}
                                {ce.completedAt || ce.carriedFromJobId ? (
                                  <div mix={[metaTextStyle]} style={{ marginTop: '0.2rem' }}>
                                    {ce.completedByName ? `Completed by ${ce.completedByName}` : 'Completed'}
                                    {ce.completedAt ? ` on ${String(ce.completedAt).slice(0, 10)}` : ''}
                                    {ce.carriedFromJobId
                                      ? ` · Carried from ${ce.carriedFromJobNumber ?? 'prior job'}${ce.carriedFromLocation ? ` (${ce.carriedFromLocation})` : ''}${ce.carriedFromOfficeName ? ` · ${ce.carriedFromOfficeName}` : ''}`
                                      : ''}
                                  </div>
                                ) : null}

                                {ce.particulars.length > 0 ? (
                                  <div style={{ marginTop: '0.5rem', display: 'flex', flexDirection: 'column', gap: '0.35rem' }}>
                                    {ce.particulars.map((part) => {
                                      let prev = ce.itemId
                                        ? prevMap.get(`${ce.itemId}:${ce.shipBreakdownNodeId ?? ''}:${part.attrKey}`)
                                        : undefined
                                      let numVal = part.attrResult != null && part.attrResult !== '' ? Number(part.attrResult) : NaN
                                      let outOfRange =
                                        !Number.isNaN(numVal) &&
                                        ((part.minValue != null && numVal < part.minValue) ||
                                          (part.maxValue != null && numVal > part.maxValue))

                                      return (
                                        <div key={part.id ?? part.attrKey} style={{ fontSize: '0.82rem' }}>
                                          <div mix={[metaTextStyle]}>
                                            <strong>{part.attrTitle}</strong>
                                            {part.isRequired ? ' *' : ''}
                                            {part.unit ? ` (${part.unit})` : ''}
                                            {prev ? ` · Prev: ${prev.attrResult}${prev.unit ? ` ${prev.unit}` : ''}` : ''}
                                            {outOfRange ? ' · ⚠ Out of normal range' : ''}
                                          </div>
                                          {isEditable && part.id ? (
                                            <ChecklistParticularEditor
                                              action={routes.jobReports.particularUpdate.href({ reportId })}
                                              csrf={csrf}
                                              particularId={part.id}
                                              attrTitle={part.attrTitle}
                                              dataType={part.dataType ?? 'text'}
                                              selectionOptions={Array.isArray(part.selectionOptions) ? part.selectionOptions.map(String) : undefined}
                                              initialValue={part.attrResult ?? ''}
                                              initialRowVersion={part.rowVersion ?? null}
                                              unit={part.unit}
                                              minValue={part.minValue}
                                              maxValue={part.maxValue}
                                            />
                                          ) : (
                                            <span>{part.attrResult ?? '—'}{part.unit ? ` ${part.unit}` : ''}</span>
                                          )}
                                        </div>
                                      )
                                    })}
                                  </div>
                                ) : null}
                              </td>
                              <td mix={[tableTdStyle]}>
                                {ce.breakdownNodeCode || ce.breakdownNodeName ? (
                                  <span mix={[badgeToneStyles.info]}>
                                    {ce.breakdownNodeCode} {ce.breakdownNodeName}
                                  </span>
                                ) : (
                                  <span mix={[metaTextStyle]}>—</span>
                                )}
                                {(ce.evidence ?? []).length > 0 ? (
                                  <div style={{ marginTop: '0.35rem', display: 'flex', flexDirection: 'column', gap: '0.2rem' }}>
                                    {(ce.evidence ?? []).map((ev) => (
                                      <div key={ev.id} mix={[inlineFormStyle]} style={{ fontSize: '0.78rem' }}>
                                        <span mix={[badgeToneStyles.neutral]}>{ev.caption ?? ev.title ?? 'Evidence'}</span>
                                        {isEditable ? (
                                          <form method="post" action={routes.jobReports.checklistEvidenceRemove.href({ reportId })}>
                                            <input type="hidden" name="_csrf" value={csrf} />
                                            <input type="hidden" name="evidence_id" value={ev.id} />
                                            {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
                                            <button type="submit" mix={[compactSecondaryButtonStyle]}>×</button>
                                          </form>
                                        ) : null}
                                      </div>
                                    ))}
                                  </div>
                                ) : null}
                                {isEditable && jobDocuments.length > 0 ? (
                                  <form
                                    method="post"
                                    action={routes.jobReports.checklistEvidenceAttach.href({ reportId })}
                                    mix={[inlineFormStyle]}
                                    style={{ marginTop: '0.35rem' }}
                                  >
                                    <input type="hidden" name="_csrf" value={csrf} />
                                    <input type="hidden" name="entry_id" value={String(ce.id)} />
                                    {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
                                    <select name="document_id" mix={[compactSelectStyle]} style={{ maxWidth: '9rem' }}>
                                      <option value="">+ Attach doc</option>
                                      {jobDocuments.map((doc) => (
                                        <option key={doc.id} value={doc.id}>{doc.title}</option>
                                      ))}
                                    </select>
                                    <button type="submit" mix={[compactSecondaryButtonStyle]}>Link</button>
                                  </form>
                                ) : null}
                              </td>
                              <td mix={[tableTdStyle]}>
                                {isEditable ? (
                                  <ChecklistItemEditor
                                    action={routes.jobReports.checklistUpsert.href({ reportId })}
                                    csrf={csrf}
                                    entryId={ce.id}
                                    surveyLineId={ce.surveyLineId}
                                    initialResult={ce.result ?? ''}
                                    initialRemark={ce.remark ?? ce.notApplicableReason ?? ''}
                                    initialRowVersion={ce.rowVersion ?? null}
                                    hasFindingLinked={Boolean(ce.findingLineId)}
                                    createFindingAction={routes.jobReports.checklistCreateFinding.href({ reportId })}
                                    returnTo={returnTo}
                                  />
                                ) : isPostApprovalEditable && ce.completionStage === 'after_approval' ? (
                                  <ChecklistItemEditor
                                    action={routes.jobReports.checklistPostApprovalUpdate.href({ reportId })}
                                    csrf={csrf}
                                    entryId={ce.id}
                                    initialResult={ce.result ?? ''}
                                    initialRemark={ce.remark ?? ce.notApplicableReason ?? ''}
                                    initialRowVersion={ce.rowVersion ?? null}
                                    isPostApproval
                                  />
                                ) : (
                                  <div>
                                    <span mix={[resultBadgeTone(ce.result)]}>{ce.result ?? '—'}</span>
                                    {ce.remark || ce.notApplicableReason ? (
                                      <div mix={[metaTextStyle]}>{ce.remark ?? ce.notApplicableReason}</div>
                                    ) : null}
                                    {ce.findingLineId ? <span mix={[badgeToneStyles.warn]}>Finding Linked</span> : null}
                                  </div>
                                )}
                              </td>
                            </tr>
                          )
                        })
                        })()}
                      </tbody>
                    </table>
                  </div>
                )}

              </div>
            )
          })
        )}

        {isEditable && content.surveyLines.length > 0 ? (
          <form
            method="post"
            action={routes.jobReports.checklistAdHocAdd.href({ reportId })}
            mix={[addSectionFormStyle]}
          >
            <input type="hidden" name="_csrf" value={csrf} />
            {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
            <h3 mix={[subHeadingStyle]}>Add Ad-Hoc Checklist Item</h3>
            <div mix={[inlineFormStyle]}>
              <select
                name="survey_line_id"
                aria-label="Target survey line"
                required
                mix={[inputStyle]}
                style={{ minWidth: '14rem' }}
              >
                {content.surveyLines.map((sl) => (
                  <option key={sl.id} value={sl.id}>
                    {sl.description ?? `Survey Line ${sl.id.slice(0, 8)}`}
                  </option>
                ))}
              </select>
              <input
                type="text"
                name="item_content"
                required
                placeholder="Add occasional / ad-hoc inspection item…"
                mix={[inputStyle]}
                style={{ flex: 1, minWidth: '14rem' }}
              />
              <input
                type="text"
                name="reg_reference"
                placeholder="Ref. (optional)"
                mix={[inputStyle]}
                style={{ maxWidth: '9rem' }}
              />
              <button type="submit" mix={[compactSecondaryButtonStyle]}>+ Add Ad-Hoc Item</button>
            </div>
          </form>
        ) : null}
      </section>
    )
  }
}

const findingMetaRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.35rem',
  alignItems: 'center',
  marginTop: '0.3rem',
})

const findingFullRowFieldStyle = css({
  gridColumn: '1 / -1',
})

const findingEditorCardStyle = css({
  marginBottom: '1rem',
  padding: '1rem',
  borderRadius: '10px',
  border: '1px solid var(--accent)',
  backgroundColor: 'var(--bg-subtle, #f8fafc)',
})

const findingEditorHeaderStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem',
  flexWrap: 'wrap',
  marginBottom: '0.75rem',
})

const findingTextareaStyle = css({
  width: '100%',
  padding: '0.45rem 0.6rem',
  border: '1px solid var(--line)',
  borderRadius: '6px',
  backgroundColor: 'var(--surface)',
  color: 'var(--ink)',
  font: 'inherit',
  fontSize: '0.88rem',
  resize: 'vertical',
})

const findingFieldBlockStyle = css({
  marginBottom: '0.75rem',
})

const FINDING_TYPE_OPTIONS: Array<{ code: string; label: string }> = [
  { code: 'C', label: 'C — Class Condition' },
  { code: 'S', label: 'S — Statutory Condition' },
  { code: 'D', label: 'D — Deficiency' },
  { code: 'N', label: 'N — Non-conformity' },
  { code: 'O', label: 'O — Observation' },
  { code: 'M', label: 'M — Memorandum' },
  { code: 'R', label: 'R — Retroactive Requirement' },
]

function findingTypeLabel(code: string | null | undefined): string {
  if (!code) return '—'
  return FINDING_TYPE_OPTIONS.find((o) => o.code === code)?.label ?? code
}

function findingStatusMeta(code: string | null | undefined): { label: string; tone: keyof typeof badgeToneStyles } {
  switch (code) {
    case 'C':
      return { label: 'Closed', tone: 'success' }
    case 'P':
      return { label: 'Postponed', tone: 'warn' }
    case 'O':
      return { label: 'Overdue', tone: 'danger' }
    case 'X':
      return { label: 'Voided', tone: 'neutral' }
    default:
      return { label: 'Active', tone: 'info' }
  }
}

function findingActionMeta(
  findingCommentId: string | null | undefined,
  status: string | null | undefined,
): { label: string; tone: keyof typeof badgeToneStyles } {
  if (!findingCommentId) return { label: 'New Finding', tone: 'info' }
  if (status === 'C') return { label: 'Close Existing', tone: 'success' }
  if (status === 'P') return { label: 'Postpone Existing', tone: 'warn' }
  return { label: 'Update Existing', tone: 'neutral' }
}

function isStatutoryOrMajorFinding(findingType: string | null | undefined, severity: string | null | undefined): boolean {
  return (
    findingType === 'S' ||
    findingType === 'SD' ||
    findingType === 'ST' ||
    findingType === 'MN' ||
    severity === 'detainable' ||
    severity === 'major_non_conformity'
  )
}

function periodicalDueOptions(shipSurveyAudits: ShipSurveyAuditRow[]): Array<{ id: string; dueDate: string; label: string }> {
  let out: Array<{ id: string; dueDate: string; label: string }> = []
  for (let sa of shipSurveyAudits) {
    let effDue = sa.postponement_date ?? sa.due_date
    if (!effDue) continue
    let dateStr = effDue.slice(0, 10)
    let title = sa.survey_catalog_name || sa.description || 'Periodical Survey'
    out.push({ id: sa.id, dueDate: dateStr, label: `${title} — Due ${dateStr}` })
  }
  return out
}

function buildFindingsQueryHref(baseHref: string, params: Record<string, string>, hash?: string): string {
  let sep = baseHref.includes('?') ? '&' : '?'
  let qs = Object.entries(params)
    .map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(v)}`)
    .join('&')
  return `${baseHref}${sep}${qs}${hash ? `#${hash}` : ''}`
}

export interface FindingsPanelProps {
  csrf: string
  reportId: string
  content: JobReportContent
  isEditable: boolean
  isReportingEditable?: boolean
  heading?: string
  returnTo?: string
  jobDocuments?: Array<{ id: string; title: string }>
  shipBreakdownNodes?: Array<{ id: string; code: string; name: string }>
  shipSurveyAudits?: ShipSurveyAuditRow[]
  jobCompletedDate?: string | null
  editFindingId?: string | null
}

export function FindingsPanel(handle: Handle<FindingsPanelProps>) {
  return () => {
    let {
      csrf,
      reportId,
      content,
      isEditable,
      isReportingEditable = false,
      heading = 'Findings, Conditions of Class & Deficiencies',
      returnTo,
      jobDocuments = [],
      shipBreakdownNodes = [],
      shipSurveyAudits = [],
      jobCompletedDate = null,
      editFindingId = null,
    } = handle.props
    let canManageAnyFinding = isEditable || isReportingEditable
    let isPostOnboardInternalOnly = !isEditable && isReportingEditable
    let periodicalOptions = periodicalDueOptions(shipSurveyAudits)
    let baseReturnHref = returnTo ?? `${routes.jobReports.detail.href({ reportId })}?tab=findings`

    let editingFinding = editFindingId
      ? content.findings.find(
          (f) => f.id === editFindingId && !f.onboardLockedAt && !f.postedReportId && (isEditable || f.isPrivate),
        ) ?? null
      : null

    let editRequiresFlagDoc = Boolean(
      editingFinding &&
        editingFinding.status === 'P' &&
        editingFinding.findingCommentId &&
        isStatutoryOrMajorFinding(editingFinding.findingType, editingFinding.severity),
    )

    return (
      <section mix={[panelCardStyle]}>
        <div mix={[sectionHeaderRowStyle]}>
          <h2 mix={[sectionTitleStyle]}>{heading}</h2>
          <span mix={[countPillStyle]}>{content.findings.length}</span>
        </div>

        <p mix={[metaTextStyle]}>
          {jobCompletedDate
            ? `Finding issue dates are aligned with this job's Survey Completion Date (${jobCompletedDate.slice(0, 10)}) on report release.`
            : "Finding issue dates are aligned with the job's Survey Completion Date on report release (editable under Job Info)."}
        </p>

        {editingFinding && canManageAnyFinding ? (
          <div id="finding-editor" mix={[findingEditorCardStyle]}>
            <div mix={[findingEditorHeaderStyle]}>
              <h3 mix={[subHeadingStyle]}>Edit Finding: {editingFinding.subject ?? 'Untitled'}</h3>
              <a href={baseReturnHref} mix={[compactSecondaryButtonStyle]}>Cancel</a>
            </div>
            <form method="post" action={routes.jobReports.findingUpsert.href({ reportId })}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="finding_line_id" value={editingFinding.id} />
              {editingFinding.findingCommentId ? (
                <input type="hidden" name="finding_comment_id" value={editingFinding.findingCommentId} />
              ) : null}
              {editingFinding.severity ? (
                <input type="hidden" name="severity" value={editingFinding.severity} />
              ) : null}
              <input type="hidden" name="return_to" value={baseReturnHref} />
              {!isEditable ? <input type="hidden" name="is_private" value="true" /> : null}
              <div mix={[formGridStyle]}>
                <div mix={[findingFullRowFieldStyle]}>
                  <label htmlFor={`edit-subj-${editingFinding.id}`} mix={[labelStyle]}>Subject *</label>
                  <input
                    id={`edit-subj-${editingFinding.id}`}
                    name="subject"
                    type="text"
                    required
                    defaultValue={editingFinding.subject ?? ''}
                    mix={[inputStyle]}
                  />
                </div>
                <div>
                  <label htmlFor={`edit-ft-${editingFinding.id}`} mix={[labelStyle]}>Finding Type</label>
                  <select
                    id={`edit-ft-${editingFinding.id}`}
                    name="finding_type"
                    defaultValue={editingFinding.findingType ?? 'C'}
                    mix={[inputStyle]}
                  >
                    {FINDING_TYPE_OPTIONS.map((opt) => (
                      <option key={opt.code} value={opt.code}>{opt.label}</option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor={`edit-st-${editingFinding.id}`} mix={[labelStyle]}>Status</label>
                  <select
                    id={`edit-st-${editingFinding.id}`}
                    name="status"
                    defaultValue={editingFinding.status ?? 'A'}
                    mix={[inputStyle]}
                  >
                    <option value="A">Active</option>
                    <option value="P">Postponed</option>
                    <option value="C">Closed</option>
                  </select>
                </div>
                {isEditable ? (
                  <div>
                    <label htmlFor={`edit-priv-${editingFinding.id}`} mix={[labelStyle]}>Visibility</label>
                    <select
                      id={`edit-priv-${editingFinding.id}`}
                      name="is_private"
                      defaultValue={editingFinding.isPrivate ? 'true' : 'false'}
                      mix={[inputStyle]}
                    >
                      <option value="false">Public (Visible to Client on Release)</option>
                      <option value="true">Private (Internal Only)</option>
                    </select>
                  </div>
                ) : null}
                <div>
                  <label htmlFor={`edit-reg-${editingFinding.id}`} mix={[labelStyle]}>Rule / Convention Ref</label>
                  <input
                    id={`edit-reg-${editingFinding.id}`}
                    name="regulatory_reference"
                    type="text"
                    defaultValue={editingFinding.regulatoryReference ?? ''}
                    mix={[inputStyle]}
                  />
                </div>
                <div>
                  <label htmlFor={`edit-due-${editingFinding.id}`} mix={[labelStyle]}>Due Date (Specific Date)</label>
                  <input
                    id={`edit-due-${editingFinding.id}`}
                    name="due_date"
                    type="date"
                    defaultValue={editingFinding.dueDate ?? ''}
                    mix={[inputStyle]}
                  />
                </div>
                {periodicalOptions.length > 0 ? (
                  <div>
                    <label htmlFor={`edit-psurvey-${editingFinding.id}`} mix={[labelStyle]}>Or Due at Periodical Survey</label>
                    <select
                      id={`edit-psurvey-${editingFinding.id}`}
                      name="due_survey_date"
                      defaultValue=""
                      mix={[inputStyle]}
                    >
                      <option value="">— Use specific date above —</option>
                      {periodicalOptions.map((opt) => (
                        <option key={opt.id} value={opt.dueDate}>{opt.label}</option>
                      ))}
                    </select>
                  </div>
                ) : null}
                {editingFinding.findingCommentId ? (
                  <>
                    <div>
                      <label htmlFor={`edit-pdue-${editingFinding.id}`} mix={[labelStyle]}>Postponed Due Date (Specific Date)</label>
                      <input
                        id={`edit-pdue-${editingFinding.id}`}
                        name="postponed_due_date"
                        type="date"
                        defaultValue={editingFinding.postponedDueDate ?? ''}
                        mix={[inputStyle]}
                      />
                    </div>
                    {periodicalOptions.length > 0 ? (
                      <div>
                        <label htmlFor={`edit-pp-survey-${editingFinding.id}`} mix={[labelStyle]}>Or Postpone Until Periodical Survey</label>
                        <select
                          id={`edit-pp-survey-${editingFinding.id}`}
                          name="postponed_survey_date"
                          defaultValue=""
                          mix={[inputStyle]}
                        >
                          <option value="">— Use specific date above —</option>
                          {periodicalOptions.map((opt) => (
                            <option key={opt.id} value={opt.dueDate}>{opt.label}</option>
                          ))}
                        </select>
                      </div>
                    ) : null}
                  </>
                ) : null}
                {shipBreakdownNodes.length > 0 ? (
                  <div>
                    <label htmlFor={`edit-node-${editingFinding.id}`} mix={[labelStyle]}>Vessel Location / Node</label>
                    <select
                      id={`edit-node-${editingFinding.id}`}
                      name="ship_breakdown_node_id"
                      defaultValue={editingFinding.shipBreakdownNodeId ?? ''}
                      mix={[inputStyle]}
                    >
                      <option value="">— Unassigned —</option>
                      {shipBreakdownNodes.map((n) => (
                        <option key={n.id} value={n.id}>{n.code} — {n.name}</option>
                      ))}
                    </select>
                  </div>
                ) : null}
                {jobDocuments.length > 0 ? (
                  <div>
                    <label htmlFor={`edit-doc-${editingFinding.id}`} mix={[labelStyle]}>
                      Evidence / Flag Concurrence Doc{editRequiresFlagDoc ? ' *' : ''}
                    </label>
                    <select
                      id={`edit-doc-${editingFinding.id}`}
                      name="flag_concurrence_doc_id"
                      defaultValue={editingFinding.flagConcurrenceDocId ?? ''}
                      required={editRequiresFlagDoc}
                      mix={[inputStyle]}
                    >
                      <option value="">— None —</option>
                      {jobDocuments.map((doc) => (
                        <option key={doc.id} value={doc.id}>{doc.title}</option>
                      ))}
                    </select>
                  </div>
                ) : null}
              </div>
              <div mix={[findingFieldBlockStyle]}>
                <label htmlFor={`edit-body-${editingFinding.id}`} mix={[labelStyle]}>Narrative / Verification Details *</label>
                <textarea
                  id={`edit-body-${editingFinding.id}`}
                  name="body"
                  rows={3}
                  required
                  defaultValue={editingFinding.body ?? ''}
                  mix={[findingTextareaStyle]}
                />
              </div>
              <div mix={[findingFieldBlockStyle]}>
                <label htmlFor={`edit-mit-${editingFinding.id}`} mix={[labelStyle]}>
                  Justification &amp; Interim Risk Mitigation
                </label>
                <textarea
                  id={`edit-mit-${editingFinding.id}`}
                  name="risk_mitigation"
                  rows={2}
                  defaultValue={editingFinding.riskMitigation ?? ''}
                  placeholder="Justify why this condition may be issued or postponed without detention and state any interim operational/technical mitigation."
                  mix={[findingTextareaStyle]}
                />
              </div>
              <div mix={[actionGroupStyle]}>
                <button type="submit" mix={[primaryLinkButtonStyle]}>Save Changes</button>
                <a href={baseReturnHref} mix={[secondaryLinkButtonStyle]}>Cancel</a>
              </div>
            </form>
          </div>
        ) : null}

        {content.findings.length === 0 ? (
          <div mix={[emptyStateStyle]}>No findings or register actions staged in this report yet.</div>
        ) : (
          <div mix={[tableRegionStyle]}>
            <table mix={[dataTableStyle]}>
              <thead mix={[tableHeadStyle]}>
                <tr>
                  <th mix={[tableThStyle]}>Type &amp; Action</th>
                  <th mix={[tableThStyle]}>Subject, Narrative &amp; Reference</th>
                  <th mix={[tableThStyle]}>Status</th>
                  <th mix={[tableThStyle]}>Due / Postponed</th>
                  {canManageAnyFinding ? <th mix={[tableThStyle]}>Actions</th> : null}
                </tr>
              </thead>
              <tbody>
                {content.findings.map((f) => {
                  let stMeta = findingStatusMeta(f.status)
                  let actMeta = findingActionMeta(f.findingCommentId, f.status)
                  let missingBody = !f.body?.trim()
                  let isRowLocked = Boolean(f.onboardLockedAt || f.postedReportId || (!isEditable && !f.isPrivate))

                  return (
                    <tr key={f.id} mix={[tableTrStyle]}>
                      <td mix={[tableTdStyle]}>
                        <strong>{findingTypeLabel(f.findingType)}</strong>
                        <div mix={[findingMetaRowStyle]}>
                          <span mix={[badgeToneStyles[actMeta.tone]]}>{actMeta.label}</span>
                          {f.isPrivate ? <span mix={[badgeToneStyles.warn]}>Internal Only</span> : null}
                          {f.onboardLockedAt ? <span mix={[badgeToneStyles.warn]}>Onboard Locked</span> : null}
                          {f.postedReportId ? <span mix={[badgeToneStyles.neutral]}>Posted</span> : null}
                        </div>
                      </td>
                      <td mix={[tableTdStyle]}>
                        <strong>{f.subject ?? '—'}</strong>
                        {f.body ? <div mix={[metaTextStyle]}>{f.body}</div> : null}
                        {f.riskMitigation ? (
                          <div mix={[metaTextStyle]}>
                            <strong>Justification &amp; Mitigation:</strong> {f.riskMitigation}
                          </div>
                        ) : null}
                        <div mix={[findingMetaRowStyle]}>
                          {missingBody ? <span mix={[badgeToneStyles.danger]}>Missing Narrative (Gate 4)</span> : null}
                          {f.regulatoryReference ? <span mix={[monoTextStyle]}>{f.regulatoryReference}</span> : null}
                          {f.breakdownNodeCode || f.breakdownNodeName ? (
                            <span mix={[badgeToneStyles.neutral]}>
                              Location: {[f.breakdownNodeCode, f.breakdownNodeName].filter(Boolean).join(' — ')}
                            </span>
                          ) : null}
                          {f.flagConcurrenceDocTitle || f.flagConcurrenceDocId ? (
                            <span mix={[badgeToneStyles.info]}>
                              Evidence / Flag Doc: {f.flagConcurrenceDocTitle ?? 'Attached'}
                            </span>
                          ) : null}
                        </div>
                      </td>
                      <td mix={[tableTdStyle]}>
                        <span mix={[badgeToneStyles[stMeta.tone]]}>{stMeta.label}</span>
                      </td>
                      <td mix={[tableTdStyle]}>
                        <div>{f.dueDate ?? '—'}</div>
                        {f.postponedDueDate ? (
                          <div mix={[metaTextStyle]}>Postponed: {f.postponedDueDate}</div>
                        ) : null}
                      </td>
                      {canManageAnyFinding ? (
                        <td mix={[tableTdStyle]}>
                          {isRowLocked ? (
                            <span mix={[metaTextStyle]}>{f.postedReportId ? 'Posted' : 'Locked'}</span>
                          ) : (
                            <div mix={[actionGroupStyle]}>
                              <a
                                href={buildFindingsQueryHref(baseReturnHref, { edit_finding: f.id }, 'finding-editor')}
                                mix={[compactSecondaryButtonStyle]}
                              >
                                Edit
                              </a>
                              <form method="post" action={routes.jobReports.findingRemove.href({ reportId })}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="finding_line_id" value={f.id} />
                                <input type="hidden" name="return_to" value={baseReturnHref} />
                                <button type="submit" mix={[compactDangerButtonStyle]}>Remove</button>
                              </form>
                            </div>
                          )}
                        </td>
                      ) : null}
                    </tr>
                  )
                })}
              </tbody>
            </table>
          </div>
        )}

        {canManageAnyFinding ? (
          <form method="post" action={routes.jobReports.findingUpsert.href({ reportId })} mix={[addSectionFormStyle]}>
            <input type="hidden" name="_csrf" value={csrf} />
            <input type="hidden" name="return_to" value={baseReturnHref} />
            {isPostOnboardInternalOnly ? <input type="hidden" name="is_private" value="true" /> : null}
            <h3 mix={[subHeadingStyle]}>
              {isPostOnboardInternalOnly
                ? 'Add Internal Memorandum / Comment (Post-Onboard Approval)'
                : 'Add Finding, Condition of Class, or Memorandum'}
            </h3>
            {isPostOnboardInternalOnly ? (
              <p mix={[metaTextStyle]}>
                Onboard-approved public findings are locked. You may still record internal-only memoranda or follow-up remarks prior to report submission.
              </p>
            ) : null}
            <div mix={[formGridStyle]}>
              <div mix={[findingFullRowFieldStyle]}>
                <label htmlFor="f-subject" mix={[labelStyle]}>Subject *</label>
                <input
                  id="f-subject"
                  name="subject"
                  type="text"
                  required
                  placeholder="Hatch coaming wastage at Frame 42 — permanent repair required"
                  mix={[inputStyle]}
                />
              </div>
              <div>
                <label htmlFor="f-type" mix={[labelStyle]}>Finding Type</label>
                <select
                  id="f-type"
                  name="finding_type"
                  defaultValue={isPostOnboardInternalOnly ? 'M' : 'C'}
                  mix={[inputStyle]}
                >
                  {FINDING_TYPE_OPTIONS.map((opt) => (
                    <option key={opt.code} value={opt.code}>{opt.label}</option>
                  ))}
                </select>
              </div>
              <div>
                <label htmlFor="f-reg" mix={[labelStyle]}>Rule / Convention Ref</label>
                <input
                  id="f-reg"
                  name="regulatory_reference"
                  type="text"
                  placeholder="SOLAS Ch. II-1 / Reg. 3-2"
                  mix={[inputStyle]}
                />
              </div>
              <div>
                <label htmlFor="f-due" mix={[labelStyle]}>Due Date (Specific Date)</label>
                <input id="f-due" name="due_date" type="date" mix={[inputStyle]} />
              </div>
              {periodicalOptions.length > 0 ? (
                <div>
                  <label htmlFor="f-psurvey" mix={[labelStyle]}>Or Due at Periodical Survey</label>
                  <select id="f-psurvey" name="due_survey_date" defaultValue="" mix={[inputStyle]}>
                    <option value="">— Use specific date above —</option>
                    {periodicalOptions.map((opt) => (
                      <option key={opt.id} value={opt.dueDate}>{opt.label}</option>
                    ))}
                  </select>
                </div>
              ) : null}
              {!isPostOnboardInternalOnly ? (
                <div>
                  <label htmlFor="f-priv" mix={[labelStyle]}>Visibility</label>
                  <select id="f-priv" name="is_private" defaultValue="false" mix={[inputStyle]}>
                    <option value="false">Public (Visible to Client on Release)</option>
                    <option value="true">Private (Internal Only)</option>
                  </select>
                </div>
              ) : null}
              {shipBreakdownNodes.length > 0 ? (
                <div>
                  <label htmlFor="f-node" mix={[labelStyle]}>Vessel Location / Node</label>
                  <select id="f-node" name="ship_breakdown_node_id" defaultValue="" mix={[inputStyle]}>
                    <option value="">— Unassigned —</option>
                    {shipBreakdownNodes.map((n) => (
                      <option key={n.id} value={n.id}>{n.code} — {n.name}</option>
                    ))}
                  </select>
                </div>
              ) : null}
              {jobDocuments.length > 0 ? (
                <div>
                  <label htmlFor="f-doc" mix={[labelStyle]}>Evidence / Flag Concurrence Doc</label>
                  <select id="f-doc" name="flag_concurrence_doc_id" defaultValue="" mix={[inputStyle]}>
                    <option value="">— None —</option>
                    {jobDocuments.map((doc) => (
                      <option key={doc.id} value={doc.id}>{doc.title}</option>
                    ))}
                  </select>
                </div>
              ) : null}
            </div>
            <div mix={[findingFieldBlockStyle]}>
              <label htmlFor="f-body" mix={[labelStyle]}>Description / Deficiency Narrative *</label>
              <textarea
                id="f-body"
                name="body"
                rows={3}
                required
                placeholder="State objective evidence, structural/equipment location, and required corrective action."
                mix={[findingTextareaStyle]}
              />
            </div>
            <div mix={[findingFieldBlockStyle]}>
              <label htmlFor="f-mitigation" mix={[labelStyle]}>
                Justification &amp; Interim Risk Mitigation
              </label>
              <textarea
                id="f-mitigation"
                name="risk_mitigation"
                rows={2}
                placeholder="Justify why this condition may be issued without detention and state any temporary repair, operational restriction, or interim mitigation."
                mix={[findingTextareaStyle]}
              />
            </div>
            <button type="submit" mix={[primaryLinkButtonStyle]}>
              {isPostOnboardInternalOnly ? 'Add Internal Comment' : 'Save Finding'}
            </button>
          </form>
        ) : null}
      </section>
    )
  }
}

export interface OpenVesselFindingsPanelProps {
  csrf: string
  reportId: string
  content: JobReportContent
  openShipFindings: ShipFindingCommentRow[]
  isEditable: boolean
  returnTo?: string
  jobDocuments?: Array<{ id: string; title: string }>
  shipBreakdownNodes?: Array<{ id: string; code: string; name: string }>
  shipSurveyAudits?: ShipSurveyAuditRow[]
  selectedFindingId?: string | null
  selectedAction?: 'close' | 'postpone' | 'amend' | null
}

export function OpenVesselFindingsPanel(handle: Handle<OpenVesselFindingsPanelProps>) {
  return () => {
    let {
      csrf,
      reportId,
      content,
      openShipFindings,
      isEditable,
      returnTo,
      jobDocuments = [],
      shipBreakdownNodes = [],
      shipSurveyAudits = [],
      selectedFindingId = null,
      selectedAction = null,
    } = handle.props

    if (openShipFindings.length === 0) return null

    let todayIso = new Date().toISOString().slice(0, 10)
    let baseReturnHref = returnTo ?? `${routes.jobReports.detail.href({ reportId })}?tab=findings`
    let periodicalOptions = periodicalDueOptions(shipSurveyAudits)
    let stagedByCommentId = new Map<string, JobReportContent['findings'][number]>()
    for (let fl of content.findings) {
      if (fl.findingCommentId) stagedByCommentId.set(fl.findingCommentId, fl)
    }

    let activeFinding =
      isEditable && selectedFindingId && selectedAction
        ? openShipFindings.find((f) => f.id === selectedFindingId && !stagedByCommentId.has(f.id)) ?? null
        : null
    let activeRequiresFlagDoc = activeFinding
      ? isStatutoryOrMajorFinding(activeFinding.finding_type, activeFinding.severity)
      : false

    return (
      <section mix={[panelCardStyle]}>
        <div mix={[sectionHeaderRowStyle]}>
          <h2 mix={[sectionTitleStyle]}>Existing Open Vessel Findings (Register Review &amp; Actions)</h2>
          <span mix={[countPillStyle]}>{openShipFindings.length}</span>
        </div>
        <p mix={[metaTextStyle]}>
          Review every open Condition of Class, Statutory Condition, Deficiency, Non-conformity, and Memorandum on the vessel register. Stage closures, postponements (with Flag Concurrence for statutory/detainable/major NC items), or amendments directly onto this survey report.
        </p>

        {activeFinding && selectedAction ? (
          <div id="vessel-finding-action" mix={[findingEditorCardStyle]}>
            <div mix={[findingEditorHeaderStyle]}>
              <h3 mix={[subHeadingStyle]}>
                {selectedAction === 'close'
                  ? `Stage Closure: ${activeFinding.subject}`
                  : selectedAction === 'postpone'
                    ? `Stage Postponement: ${activeFinding.subject}`
                    : `Stage Amendment: ${activeFinding.subject}`}
              </h3>
              <a href={baseReturnHref} mix={[compactSecondaryButtonStyle]}>Cancel</a>
            </div>

            {selectedAction === 'close' ? (
              <form method="post" action={routes.jobReports.findingUpsert.href({ reportId })}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="finding_comment_id" value={activeFinding.id} />
                <input type="hidden" name="finding_type" value={activeFinding.finding_type} />
                <input type="hidden" name="status" value="C" />
                <input type="hidden" name="is_private" value={activeFinding.is_private ? 'true' : 'false'} />
                <input type="hidden" name="subject" value={activeFinding.subject} />
                {activeFinding.due_date ? (
                  <input type="hidden" name="due_date" value={activeFinding.due_date.slice(0, 10)} />
                ) : null}
                {activeFinding.severity ? <input type="hidden" name="severity" value={activeFinding.severity} /> : null}
                {activeFinding.regulatory_reference ? (
                  <input type="hidden" name="regulatory_reference" value={activeFinding.regulatory_reference} />
                ) : null}
                {activeFinding.ship_breakdown_node_id ? (
                  <input type="hidden" name="ship_breakdown_node_id" value={activeFinding.ship_breakdown_node_id} />
                ) : null}
                <input type="hidden" name="return_to" value={baseReturnHref} />
                <div mix={[formGridStyle]}>
                  {jobDocuments.length > 0 ? (
                    <div>
                      <label htmlFor={`close-doc-${activeFinding.id}`} mix={[labelStyle]}>Verification Evidence Doc</label>
                      <select id={`close-doc-${activeFinding.id}`} name="flag_concurrence_doc_id" defaultValue="" mix={[inputStyle]}>
                        <option value="">— Optional evidence document —</option>
                        {jobDocuments.map((doc) => (
                          <option key={doc.id} value={doc.id}>{doc.title}</option>
                        ))}
                      </select>
                    </div>
                  ) : null}
                </div>
                <div mix={[findingFieldBlockStyle]}>
                  <label htmlFor={`close-body-${activeFinding.id}`} mix={[labelStyle]}>Closure Verification Narrative *</label>
                  <textarea
                    id={`close-body-${activeFinding.id}`}
                    name="body"
                    rows={3}
                    required
                    placeholder="Rectification verified onboard by physical inspection / functional test."
                    mix={[findingTextareaStyle]}
                  />
                </div>
                <div mix={[actionGroupStyle]}>
                  <button type="submit" mix={[primaryLinkButtonStyle]}>Stage Closure</button>
                  <a href={baseReturnHref} mix={[secondaryLinkButtonStyle]}>Cancel</a>
                </div>
              </form>
            ) : selectedAction === 'postpone' ? (
              <form method="post" action={routes.jobReports.findingUpsert.href({ reportId })}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="finding_comment_id" value={activeFinding.id} />
                <input type="hidden" name="finding_type" value={activeFinding.finding_type} />
                <input type="hidden" name="status" value="P" />
                <input type="hidden" name="is_private" value={activeFinding.is_private ? 'true' : 'false'} />
                <input type="hidden" name="subject" value={activeFinding.subject} />
                <input type="hidden" name="body" value={activeFinding.body} />
                {activeFinding.due_date ? (
                  <input type="hidden" name="due_date" value={activeFinding.due_date.slice(0, 10)} />
                ) : null}
                {activeFinding.severity ? <input type="hidden" name="severity" value={activeFinding.severity} /> : null}
                {activeFinding.regulatory_reference ? (
                  <input type="hidden" name="regulatory_reference" value={activeFinding.regulatory_reference} />
                ) : null}
                {activeFinding.ship_breakdown_node_id ? (
                  <input type="hidden" name="ship_breakdown_node_id" value={activeFinding.ship_breakdown_node_id} />
                ) : null}
                <input type="hidden" name="return_to" value={baseReturnHref} />
                <p mix={[metaTextStyle]}>
                  {activeRequiresFlagDoc
                    ? 'Statutory, detainable, or major NC postponement requires a clean Flag Administration Concurrence document (ADR-0029).'
                    : 'Class condition postponement is limited to 6 months beyond the current effective due date.'}
                </p>
                <div mix={[formGridStyle]}>
                  <div>
                    <label htmlFor={`post-due-${activeFinding.id}`} mix={[labelStyle]}>
                      New Postponed Due Date (Specific Date){periodicalOptions.length === 0 ? ' *' : ''}
                    </label>
                    <input
                      id={`post-due-${activeFinding.id}`}
                      name="postponed_due_date"
                      type="date"
                      required={periodicalOptions.length === 0}
                      mix={[inputStyle]}
                    />
                  </div>
                  {periodicalOptions.length > 0 ? (
                    <div>
                      <label htmlFor={`post-psurvey-${activeFinding.id}`} mix={[labelStyle]}>Or Postpone Until Periodical Survey</label>
                      <select
                        id={`post-psurvey-${activeFinding.id}`}
                        name="postponed_survey_date"
                        defaultValue=""
                        mix={[inputStyle]}
                      >
                        <option value="">— Use specific date above —</option>
                        {periodicalOptions.map((opt) => (
                          <option key={opt.id} value={opt.dueDate}>{opt.label}</option>
                        ))}
                      </select>
                    </div>
                  ) : null}
                  <div>
                    <label htmlFor={`post-doc-${activeFinding.id}`} mix={[labelStyle]}>
                      Flag Concurrence Doc{activeRequiresFlagDoc ? ' *' : ''}
                    </label>
                    <select
                      id={`post-doc-${activeFinding.id}`}
                      name="flag_concurrence_doc_id"
                      defaultValue={activeFinding.flag_concurrence_doc_id ?? ''}
                      required={activeRequiresFlagDoc}
                      mix={[inputStyle]}
                    >
                      <option value="">
                        {jobDocuments.length === 0 ? '— Upload clean doc in Documents tab first —' : '— Select clean document —'}
                      </option>
                      {jobDocuments.map((doc) => (
                        <option key={doc.id} value={doc.id}>{doc.title}</option>
                      ))}
                    </select>
                  </div>
                </div>
                <div mix={[findingFieldBlockStyle]}>
                  <label htmlFor={`post-mit-${activeFinding.id}`} mix={[labelStyle]}>Justification &amp; Interim Risk Mitigation *</label>
                  <textarea
                    id={`post-mit-${activeFinding.id}`}
                    name="risk_mitigation"
                    rows={3}
                    required
                    defaultValue={activeFinding.risk_mitigation ?? ''}
                    placeholder="Explain why rectification could not be completed and state interim operational/technical mitigation."
                    mix={[findingTextareaStyle]}
                  />
                </div>
                <div mix={[actionGroupStyle]}>
                  <button type="submit" mix={[primaryLinkButtonStyle]}>Stage Postponement</button>
                  <a href={baseReturnHref} mix={[secondaryLinkButtonStyle]}>Cancel</a>
                </div>
              </form>
            ) : (
              <form method="post" action={routes.jobReports.findingUpsert.href({ reportId })}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="finding_comment_id" value={activeFinding.id} />
                <input type="hidden" name="finding_type" value={activeFinding.finding_type} />
                <input type="hidden" name="status" value={activeFinding.status === 'O' ? 'A' : activeFinding.status} />
                <input type="hidden" name="is_private" value={activeFinding.is_private ? 'true' : 'false'} />
                {activeFinding.severity ? <input type="hidden" name="severity" value={activeFinding.severity} /> : null}
                <input type="hidden" name="return_to" value={baseReturnHref} />
                <div mix={[formGridStyle]}>
                  <div mix={[findingFullRowFieldStyle]}>
                    <label htmlFor={`amd-subj-${activeFinding.id}`} mix={[labelStyle]}>Subject *</label>
                    <input
                      id={`amd-subj-${activeFinding.id}`}
                      name="subject"
                      type="text"
                      required
                      defaultValue={activeFinding.subject}
                      mix={[inputStyle]}
                    />
                  </div>
                  <div>
                    <label htmlFor={`amd-due-${activeFinding.id}`} mix={[labelStyle]}>Due Date (Specific Date)</label>
                    <input
                      id={`amd-due-${activeFinding.id}`}
                      name="due_date"
                      type="date"
                      defaultValue={activeFinding.due_date?.slice(0, 10) ?? ''}
                      mix={[inputStyle]}
                    />
                  </div>
                  {periodicalOptions.length > 0 ? (
                    <div>
                      <label htmlFor={`amd-psurvey-${activeFinding.id}`} mix={[labelStyle]}>Or Due at Periodical Survey</label>
                      <select id={`amd-psurvey-${activeFinding.id}`} name="due_survey_date" defaultValue="" mix={[inputStyle]}>
                        <option value="">— Use specific date above —</option>
                        {periodicalOptions.map((opt) => (
                          <option key={opt.id} value={opt.dueDate}>{opt.label}</option>
                        ))}
                      </select>
                    </div>
                  ) : null}
                  <div>
                    <label htmlFor={`amd-reg-${activeFinding.id}`} mix={[labelStyle]}>Rule / Convention Ref</label>
                    <input
                      id={`amd-reg-${activeFinding.id}`}
                      name="regulatory_reference"
                      type="text"
                      defaultValue={activeFinding.regulatory_reference ?? ''}
                      mix={[inputStyle]}
                    />
                  </div>
                  {shipBreakdownNodes.length > 0 ? (
                    <div>
                      <label htmlFor={`amd-node-${activeFinding.id}`} mix={[labelStyle]}>Vessel Location / Node</label>
                      <select
                        id={`amd-node-${activeFinding.id}`}
                        name="ship_breakdown_node_id"
                        defaultValue={activeFinding.ship_breakdown_node_id ?? ''}
                        mix={[inputStyle]}
                      >
                        <option value="">— Unassigned —</option>
                        {shipBreakdownNodes.map((n) => (
                          <option key={n.id} value={n.id}>{n.code} — {n.name}</option>
                        ))}
                      </select>
                    </div>
                  ) : null}
                </div>
                <div mix={[findingFieldBlockStyle]}>
                  <label htmlFor={`amd-body-${activeFinding.id}`} mix={[labelStyle]}>Updated Narrative *</label>
                  <textarea
                    id={`amd-body-${activeFinding.id}`}
                    name="body"
                    rows={3}
                    required
                    defaultValue={activeFinding.body}
                    mix={[findingTextareaStyle]}
                  />
                </div>
                <div mix={[findingFieldBlockStyle]}>
                  <label htmlFor={`amd-mit-${activeFinding.id}`} mix={[labelStyle]}>
                    Justification &amp; Interim Risk Mitigation
                  </label>
                  <textarea
                    id={`amd-mit-${activeFinding.id}`}
                    name="risk_mitigation"
                    rows={2}
                    defaultValue={activeFinding.risk_mitigation ?? ''}
                    placeholder="Justify why this condition remains open and state any interim operational/technical mitigation."
                    mix={[findingTextareaStyle]}
                  />
                </div>
                <div mix={[actionGroupStyle]}>
                  <button type="submit" mix={[primaryLinkButtonStyle]}>Stage Amendment</button>
                  <a href={baseReturnHref} mix={[secondaryLinkButtonStyle]}>Cancel</a>
                </div>
              </form>
            )}
          </div>
        ) : null}

        <div mix={[tableRegionStyle]}>
          <table mix={[dataTableStyle]}>
            <thead mix={[tableHeadStyle]}>
              <tr>
                <th mix={[tableThStyle]}>Type</th>
                <th mix={[tableThStyle]}>Subject, Narrative &amp; Reference</th>
                <th mix={[tableThStyle]}>Status</th>
                <th mix={[tableThStyle]}>Issued / Due Date</th>
                <th mix={[tableThStyle]}>Survey Action</th>
              </tr>
            </thead>
            <tbody>
              {openShipFindings.map((f) => {
                let effectiveDue = f.postponed_due_date ?? f.due_date
                let isOverdue = f.status === 'O' || (effectiveDue != null && effectiveDue < todayIso)
                let stMeta = findingStatusMeta(isOverdue ? 'O' : f.status)
                let staged = stagedByCommentId.get(f.id)

                return (
                  <tr key={f.id} mix={[tableTrStyle]}>
                    <td mix={[tableTdStyle]}>
                      <span mix={[badgeToneStyles.warn]}>{f.finding_type_name ?? f.finding_type}</span>
                      {f.is_private ? (
                        <div mix={[findingMetaRowStyle]}>
                          <span mix={[badgeToneStyles.neutral]}>Internal</span>
                        </div>
                      ) : null}
                      {f.mms_reference ? <div mix={[monoTextStyle]}>{f.mms_reference}</div> : null}
                    </td>
                    <td mix={[tableTdStyle]}>
                      <strong>{f.subject}</strong>
                      {f.body ? <div mix={[metaTextStyle]}>{f.body}</div> : null}
                      {f.risk_mitigation ? (
                        <div mix={[metaTextStyle]}>
                          <strong>Justification &amp; Mitigation:</strong> {f.risk_mitigation}
                        </div>
                      ) : null}
                      <div mix={[findingMetaRowStyle]}>
                        {f.regulatory_reference ? <span mix={[monoTextStyle]}>{f.regulatory_reference}</span> : null}
                        {f.ship_breakdown_node_path ? (
                          <span mix={[badgeToneStyles.neutral]}>{f.ship_breakdown_node_path}</span>
                        ) : null}
                      </div>
                    </td>
                    <td mix={[tableTdStyle]}>
                      <span mix={[badgeToneStyles[stMeta.tone]]}>{isOverdue ? 'Overdue' : f.status_name ?? stMeta.label}</span>
                    </td>
                    <td mix={[tableTdStyle]}>
                      <div mix={[metaTextStyle]}>Issued: {f.date_issued?.slice(0, 10) ?? '—'}</div>
                      <div>Due: {f.due_date?.slice(0, 10) ?? '—'}</div>
                      {f.postponed_due_date ? (
                        <div mix={[metaTextStyle]}>Postponed: {f.postponed_due_date.slice(0, 10)}</div>
                      ) : null}
                    </td>
                    <td mix={[tableTdStyle]}>
                      {staged ? (
                        <div>
                          <span mix={[badgeToneStyles[findingActionMeta(staged.findingCommentId, staged.status).tone]]}>
                            {staged.status === 'C'
                              ? 'Staged: Close on Release'
                              : staged.status === 'P'
                                ? `Staged: Postpone → ${staged.postponedDueDate ?? 'TBD'}`
                                : 'Staged: Update on Release'}
                          </span>
                          <div mix={[metaTextStyle]}>Edit or remove in the Staged Findings table above.</div>
                        </div>
                      ) : isEditable ? (
                        <div mix={[actionGroupStyle]}>
                          <a
                            href={buildFindingsQueryHref(
                              baseReturnHref,
                              { vessel_finding: f.id, finding_action: 'close' },
                              'vessel-finding-action',
                            )}
                            mix={[compactSecondaryButtonStyle]}
                          >
                            Stage Close
                          </a>
                          <a
                            href={buildFindingsQueryHref(
                              baseReturnHref,
                              { vessel_finding: f.id, finding_action: 'postpone' },
                              'vessel-finding-action',
                            )}
                            mix={[compactSecondaryButtonStyle]}
                          >
                            Stage Postpone
                          </a>
                          <a
                            href={buildFindingsQueryHref(
                              baseReturnHref,
                              { vessel_finding: f.id, finding_action: 'amend' },
                              'vessel-finding-action',
                            )}
                            mix={[compactSecondaryButtonStyle]}
                          >
                            Stage Amend
                          </a>
                        </div>
                      ) : (
                        <span mix={[metaTextStyle]}>Read-only</span>
                      )}
                    </td>
                  </tr>
                )
              })}
            </tbody>
          </table>
        </div>
      </section>
    )
  }
}

function certificateActionMeta(code: string | null | undefined): {
  label: string
  tone: keyof typeof badgeToneStyles
} {
  switch (code) {
    case 'I':
      return { label: 'Issued', tone: 'success' }
    case 'RI':
      return { label: 'Reissued', tone: 'info' }
    case 'EN':
      return { label: 'Endorsed', tone: 'success' }
    case 'S':
      return { label: 'Statement for Endorsement', tone: 'info' }
    case 'EX':
      return { label: 'Extended', tone: 'warn' }
    case 'W':
      return { label: 'Withdrawn', tone: 'danger' }
    default:
      return { label: code ?? '—', tone: 'neutral' }
  }
}

function certificateValidityLabel(code: string | null | undefined): string {
  switch (code) {
    case 'F':
      return 'Full Term'
    case 'S':
      return 'Short Term'
    case 'I':
      return 'Interim'
    case 'C':
      return 'Conditional'
    default:
      return code ?? '—'
  }
}

function certificateInternalCategoryLabel(code: string | null | undefined): string {
  switch (code) {
    case 'CL':
      return 'Classification'
    case 'ST':
      return 'Statutory'
    case 'SI':
      return 'Statement for Issue'
    case 'DoC':
      return 'Document of Compliance'
    case 'SoC':
      return 'Statement of Compliance'
    case 'OT':
      return 'Other'
    default:
      return code ?? ''
  }
}

function vesselCertificateExpiryMeta(cert: ShipCertificateRow): {
  label: string
  tone: keyof typeof badgeToneStyles
} | null {
  let today = new Date().toISOString().slice(0, 10)
  let ext = cert.extended_date?.slice(0, 10) ?? null
  let exp = cert.expiry_date?.slice(0, 10) ?? null
  let eff = ext ?? exp
  if (!eff) return null
  if (today > eff) return { label: 'Expired', tone: 'danger' }
  if (ext && (!exp || ext > exp)) return { label: 'Extended', tone: 'info' }
  let daysLeft = Math.ceil((Date.parse(`${eff}T00:00:00Z`) - Date.parse(`${today}T00:00:00Z`)) / 86400000)
  if (daysLeft <= 90) return { label: `Expiring (${daysLeft}d)`, tone: 'warn' }
  return { label: 'Valid', tone: 'success' }
}

interface EndorsementSlotOption {
  value: string
  label: string
  kind: string
  anniversaryIndex: number | null
}

function formatEndorsementSlotLabel(
  kind: string | null | undefined,
  anniversaryIndex: number | null | undefined,
): string | null {
  if (!kind) return null
  let k = kind.toLowerCase()
  if (k === 'annual') return anniversaryIndex ? `Y${anniversaryIndex} · Annual` : 'Annual'
  if (k === 'intermediate') return anniversaryIndex ? `Y${anniversaryIndex} · Intermediate` : 'Intermediate'
  if (k === 'periodical') return anniversaryIndex ? `Y${anniversaryIndex} · Periodical` : 'Periodical'
  if (k === 'bottom') return 'Bottom / Dry-Dock'
  if (k === 'extension') return 'Extension (PR1C / SOLAS)'
  if (k === 'statement') return 'Statement for Endorsement'
  return kind
}

function addThreeMonthsIso(dateStr: string | null | undefined): string | undefined {
  if (!dateStr) return undefined
  let m = /^(\d{4})-(\d{2})-(\d{2})/.exec(dateStr)
  if (!m) return undefined
  let dt = new Date(Date.UTC(Number(m[1]), Number(m[2]) - 1 + 3, Number(m[3])))
  if (Number.isNaN(dt.getTime())) return undefined
  return dt.toISOString().slice(0, 10)
}

function computeAvailableEndorsementSlots(
  cert: ShipCertificateRow,
  stagedLines: JobReportContent['certificateLines'],
  excludeLineId?: string | null,
): EndorsementSlotOption[] {
  let profile = cert.endorsement_profile ?? 'none'
  if (cert.validity_type !== 'F' || profile === 'none') return []

  type Entry = { kind: string; idx: number | null }
  let existing: Entry[] = []
  for (let ce of cert.endorsements ?? []) {
    existing.push({ kind: ce.endorsementKind, idx: ce.anniversaryIndex })
  }
  for (let cl of stagedLines) {
    if (cl.id === excludeLineId) continue
    if (cl.refCertificateId !== cert.id || cl.actionCode !== 'EN' || cl.postedReportId) continue
    if (cl.lineStatus && cl.lineStatus !== 'active') continue
    if (cl.endorsementKind) {
      existing.push({ kind: cl.endorsementKind, idx: cl.anniversaryIndex ?? null })
    }
  }

  let takenYears = new Set<number>()
  let hasIntermediate = false
  let hasPeriodical = false
  let y2IsAnnual = false
  let y3IsAnnual = false
  for (let e of existing) {
    if ((e.kind === 'annual' || e.kind === 'intermediate' || e.kind === 'periodical') && e.idx) {
      takenYears.add(e.idx)
    }
    if (e.kind === 'intermediate') hasIntermediate = true
    if (e.kind === 'periodical') hasPeriodical = true
    if (e.kind === 'annual' && e.idx === 2) y2IsAnnual = true
    if (e.kind === 'annual' && e.idx === 3) y3IsAnnual = true
  }

  let options: EndorsementSlotOption[] = []
  if (profile === 'intermediate_1') {
    if (!hasIntermediate) {
      options.push({
        value: 'intermediate:',
        label: 'Intermediate Verification (2nd–3rd Anniversary Window)',
        kind: 'intermediate',
        anniversaryIndex: null,
      })
    }
    return options
  }

  for (let yr of [1, 2, 3, 4]) {
    if (takenYears.has(yr)) continue
    if (profile === 'annual_4') {
      options.push({ value: `annual:${yr}`, label: `Year ${yr} — Annual Survey`, kind: 'annual', anniversaryIndex: yr })
    } else if (profile === 'periodical_4') {
      options.push({ value: `periodical:${yr}`, label: `Year ${yr} — Periodical Survey`, kind: 'periodical', anniversaryIndex: yr })
    } else if (profile === 'annual_3_intermediate_1') {
      let blockAnnual = (yr === 3 && y2IsAnnual) || (yr === 2 && y3IsAnnual)
      if (!blockAnnual) {
        options.push({ value: `annual:${yr}`, label: `Year ${yr} — Annual Survey`, kind: 'annual', anniversaryIndex: yr })
      }
      if ((yr === 2 || yr === 3) && !hasIntermediate) {
        options.push({
          value: `intermediate:${yr}`,
          label: `Year ${yr} — Intermediate Survey`,
          kind: 'intermediate',
          anniversaryIndex: yr,
        })
      }
    } else if (profile === 'annual_3_periodical_1') {
      let blockAnnual = (yr === 3 && y2IsAnnual) || (yr === 2 && y3IsAnnual)
      if (!blockAnnual) {
        options.push({ value: `annual:${yr}`, label: `Year ${yr} — Annual Survey`, kind: 'annual', anniversaryIndex: yr })
      }
      if ((yr === 2 || yr === 3) && !hasPeriodical) {
        options.push({
          value: `periodical:${yr}`,
          label: `Year ${yr} — Periodical Survey`,
          kind: 'periodical',
          anniversaryIndex: yr,
        })
      }
    }
  }

  if (profile === 'annual_3_intermediate_1' && (cert.cert_code === 'CL' || cert.cert_code === 'SC')) {
    options.push({ value: 'bottom:', label: 'Bottom / Dry-Docking Endorsement', kind: 'bottom', anniversaryIndex: null })
  }
  return options
}

function endorsementProgressSummary(
  cert: ShipCertificateRow,
): { chips: Array<{ label: string; filled: boolean; tone: 'success' | 'neutral' | 'info' }> } | null {
  let profile = cert.endorsement_profile ?? 'none'
  if (cert.validity_type !== 'F' || profile === 'none') return null

  let byYear = new Map<number, string>()
  let hasInt = false
  let hasExt = false
  for (let ce of cert.endorsements ?? []) {
    if (ce.endorsementKind === 'extension') hasExt = true
    if (ce.endorsementKind === 'intermediate') hasInt = true
    if (ce.anniversaryIndex && (ce.endorsementKind === 'annual' || ce.endorsementKind === 'intermediate' || ce.endorsementKind === 'periodical')) {
      byYear.set(ce.anniversaryIndex, ce.endorsementKind)
    }
  }

  let chips: Array<{ label: string; filled: boolean; tone: 'success' | 'neutral' | 'info' }> = []
  if (profile === 'intermediate_1') {
    chips.push({ label: hasInt ? 'Int ✓' : 'Int ○', filled: hasInt, tone: hasInt ? 'success' : 'neutral' })
  } else {
    for (let yr of [1, 2, 3, 4]) {
      let k = byYear.get(yr)
      if (k === 'intermediate') chips.push({ label: `Y${yr} Int ✓`, filled: true, tone: 'success' })
      else if (k === 'periodical') chips.push({ label: `Y${yr} Per ✓`, filled: true, tone: 'success' })
      else if (k === 'annual') chips.push({ label: `Y${yr} Ann ✓`, filled: true, tone: 'success' })
      else chips.push({ label: `Y${yr} ○`, filled: false, tone: 'neutral' })
    }
  }
  if (hasExt) {
    chips.push({ label: 'Ext', filled: true, tone: 'info' })
  }
  return { chips }
}

function mapObligationToEndorsementKind(obligationKind: string | null | undefined): string | null {
  if (!obligationKind) return null
  let k = obligationKind.toLowerCase()
  if (k === 'annual') return 'annual'
  if (k === 'intermediate' || k === 'audit_intermediate') return 'intermediate'
  if (k === 'periodical') return 'periodical'
  return null
}

function mapCatalogToEndorsementKind(cat: SurveyAuditCatalogRow): string | null {
  let t = cat.survey_audit_type_code
  if (t === 'A') return 'annual'
  if (t === 'In') return 'intermediate'
  if (t === 'P') return 'periodical'
  if (cat.code === 'CL-DS' || cat.code === 'CL-UWILD' || cat.code === 'SC-DS' || cat.code === 'SC-UWILD') {
    return 'bottom'
  }
  return null
}

function inferTargetAnniversaryYear(
  expiryDateIso: string | null | undefined,
  refDateIso?: string | null,
): number | null {
  if (!expiryDateIso) return null
  let m = /^(\d{4})-(\d{2})-(\d{2})/.exec(expiryDateIso)
  if (!m) return null
  let expYear = Number(m[1])
  let expMonth = Number(m[2])
  let expDay = Number(m[3])
  let refStr = refDateIso?.slice(0, 10) ?? new Date().toISOString().slice(0, 10)
  let refMs = Date.parse(`${refStr}T00:00:00Z`)
  if (Number.isNaN(refMs)) return null

  let bestYr: number | null = null
  let bestDiff = Number.POSITIVE_INFINITY
  for (let yr of [1, 2, 3, 4]) {
    let annivYear = expYear - (5 - yr)
    let daysInMonth = new Date(Date.UTC(annivYear, expMonth, 0)).getUTCDate()
    let clampedDay = Math.min(expDay, daysInMonth)
    let annivMs = Date.UTC(annivYear, expMonth - 1, clampedDay)
    let diff = Math.abs(refMs - annivMs)
    if (diff < bestDiff) {
      bestDiff = diff
      bestYr = yr
    }
  }
  return bestYr
}

function resolveAutoEndorsementSlot(
  cert: ShipCertificateRow,
  openSlots: EndorsementSlotOption[],
  surveyLines: JobReportContent['surveyLines'],
  shipSurveyAudits: ShipSurveyAuditRow[],
  surveyCatalog: SurveyAuditCatalogRow[],
): { autoSlot: EndorsementSlotOption | null; reason: string | null } {
  if (openSlots.length === 0) return { autoSlot: null, reason: null }
  if (openSlots.length === 1) {
    return { autoSlot: openSlots[0]!, reason: 'Only remaining open slot' }
  }

  let saById = new Map<string, ShipSurveyAuditRow>()
  for (let sa of shipSurveyAudits) saById.set(sa.id, sa)

  let catById = new Map<number, SurveyAuditCatalogRow>()
  for (let cat of surveyCatalog) catById.set(cat.id, cat)

  let targetYear = inferTargetAnniversaryYear(cert.expiry_date)

  let pickByKindAndYear = (kind: string, explicitYear: number | null | undefined): EndorsementSlotOption | undefined => {
    if (explicitYear != null) {
      let exact = openSlots.find((s) => s.kind === kind && s.anniversaryIndex === explicitYear)
      if (exact) return exact
    }
    if (targetYear != null) {
      let byExpiry = openSlots.find((s) => s.kind === kind && s.anniversaryIndex === targetYear)
      if (byExpiry) return byExpiry
    }
    return openSlots.find((s) => s.kind === kind)
  }

  let collectMatches = (requireCrediting: boolean): EndorsementSlotOption[] => {
    let candidates: EndorsementSlotOption[] = []
    for (let sl of surveyLines) {
      if (requireCrediting && sl.creditPeriodical === false) continue
      let sa = sl.surveyAuditId ? saById.get(sl.surveyAuditId) : undefined
      if (sa) {
        let matchesCert =
          (sa.certificate_id && sa.certificate_id === cert.id) ||
          (!sa.certificate_id && sa.certificate_type_code === cert.cert_code) ||
          sa.certificate_type_code === cert.cert_code
        if (!matchesCert) continue
        let kind = mapObligationToEndorsementKind(sa.obligation_kind)
        if (!kind) continue
        let picked = pickByKindAndYear(kind, sa.cycle_anniversary_index)
        if (picked && !candidates.some((c) => c.value === picked.value)) {
          candidates.push(picked)
        }
        continue
      }

      let cat = sl.surveyCatalogId != null ? catById.get(sl.surveyCatalogId) : undefined
      if (cat && cat.certificate_type_code === cert.cert_code) {
        let kind = mapCatalogToEndorsementKind(cat)
        if (!kind) continue
        let picked = pickByKindAndYear(kind, null)
        if (picked && !candidates.some((c) => c.value === picked.value)) {
          candidates.push(picked)
        }
      }
    }
    return candidates
  }

  let matchedCandidates = collectMatches(true)
  if (matchedCandidates.length === 0) {
    matchedCandidates = collectMatches(false)
  }
  if (matchedCandidates.length === 1) {
    return { autoSlot: matchedCandidates[0]!, reason: 'Auto-selected from job survey scope' }
  }

  let numbered = openSlots.filter((s) => s.anniversaryIndex !== null)
  if (targetYear != null && numbered.length > 0) {
    let targetYearSlots = numbered.filter((s) => s.anniversaryIndex === targetYear)
    if (targetYearSlots.length === 1) {
      return { autoSlot: targetYearSlots[0]!, reason: 'Auto-selected from certificate expiry cycle' }
    }
    if (targetYearSlots.length > 1) {
      return {
        autoSlot: targetYearSlots[0]!,
        reason: 'Suggested from certificate expiry cycle (override if Intermediate/Periodical)',
      }
    }
  }

  if (numbered.length > 0) {
    let minYear = Math.min(...numbered.map((s) => s.anniversaryIndex!))
    let earliestYearSlots = numbered.filter((s) => s.anniversaryIndex === minYear)
    if (earliestYearSlots.length > 0) {
      return { autoSlot: earliestYearSlots[0]!, reason: 'Next open anniversary slot' }
    }
  }

  return { autoSlot: openSlots[0]!, reason: null }
}

function hasAmendExpiryAdvanceSurvey(
  cert: ShipCertificateRow,
  surveyLines: JobReportContent['surveyLines'],
  shipSurveyAudits: ShipSurveyAuditRow[],
): boolean {
  let saById = new Map<string, ShipSurveyAuditRow>()
  for (let sa of shipSurveyAudits) saById.set(sa.id, sa)
  return surveyLines.some((sl) => {
    if (sl.advanceMode !== 'amend_expiry' || sl.creditPeriodical === false || !sl.surveyAuditId) return false
    let sa = saById.get(sl.surveyAuditId)
    if (!sa) return false
    return (
      (sa.certificate_id && sa.certificate_id === cert.id) ||
      sa.certificate_type_code === cert.cert_code
    )
  })
}

const certTemplateFieldsCardStyle = css({
  marginTop: '0.75rem',
  marginBottom: '0.75rem',
  padding: '0.85rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

const certTemplateFieldsHeaderStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
  marginBottom: '0.65rem',
})

const certTemplateSectionHeadingStyle = css({
  margin: '0.75rem 0 0.45rem',
  fontSize: '0.8rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.03em',
  color: 'var(--muted)',
})

function parseTemplateFieldSchema(raw: unknown): CertificateFieldDef[] {
  if (!Array.isArray(raw)) return []
  let fields: CertificateFieldDef[] = []
  for (let item of raw) {
    if (!item || typeof item !== 'object') continue
    let rec = item as Record<string, unknown>
    let key = typeof rec.key === 'string' ? rec.key.trim() : ''
    if (!key) continue
    let rawType = typeof rec.type === 'string' ? rec.type.trim().toLowerCase() : 'text'
    let type: CertificateFieldDef['type'] =
      rawType === 'date' ||
      rawType === 'number' ||
      rawType === 'textarea' ||
      rawType === 'checkbox' ||
      rawType === 'select' ||
      rawType === 'table'
        ? rawType
        : 'text'
    let options = Array.isArray(rec.options)
      ? rec.options.map((o) => String(o ?? '').trim()).filter(Boolean)
      : undefined
    let columns = Array.isArray(rec.columns)
      ? rec.columns
          .filter((c): c is Record<string, unknown> => Boolean(c && typeof c === 'object'))
          .map((colRec) => {
            let colKey = typeof colRec.key === 'string' ? colRec.key.trim() : ''
            let rawColType = typeof colRec.type === 'string' ? colRec.type.trim().toLowerCase() : 'text'
            let colType: 'text' | 'number' | 'date' | 'select' =
              rawColType === 'number' || rawColType === 'date' || rawColType === 'select'
                ? rawColType
                : 'text'
            let colOptions = Array.isArray(colRec.options)
              ? colRec.options.map((o) => String(o ?? '').trim()).filter(Boolean)
              : undefined
            return {
              key: colKey,
              label: typeof colRec.label === 'string' && colRec.label.trim() ? colRec.label.trim() : colKey,
              type: colType,
              ...(colOptions && colOptions.length > 0 ? { options: colOptions } : {}),
            }
          })
          .filter((c) => c.key.length > 0)
      : undefined
    fields.push({
      key,
      label: typeof rec.label === 'string' && rec.label.trim() ? rec.label.trim() : key,
      type,
      section: typeof rec.section === 'string' && rec.section.trim() ? rec.section.trim() : undefined,
      required: Boolean(rec.required),
      defaultValue: typeof rec.defaultValue === 'string' ? rec.defaultValue : undefined,
      ...(options && options.length > 0 ? { options } : {}),
      ...(columns && columns.length > 0 ? { columns } : {}),
    })
  }
  return fields
}

function resolveBestCertificateTemplate(
  templates: CertificateTemplateRow[],
  certCode: string,
  flagCode?: string | null,
  validityType?: string | null,
  preferredCode?: string | null,
): CertificateTemplateRow | null {
  if (preferredCode) {
    let exact = templates.find((t) => t.code === preferredCode)
    if (exact) return exact
  }
  let candidates = templates.filter((t) => t.cert_code === certCode)
  if (candidates.length === 0) return null
  let normFlag = flagCode?.trim().toUpperCase() || null
  let normVal = validityType?.trim().toUpperCase() || null
  let best: CertificateTemplateRow | null = null
  let bestScore = -1
  for (let t of candidates) {
    let tFlag = t.flag_code?.trim().toUpperCase() || null
    let tVal = t.validity_type?.trim().toUpperCase() || null
    if (tFlag && normFlag && tFlag !== normFlag) continue
    if (tVal && normVal && tVal !== normVal) continue
    let score = (tFlag && normFlag && tFlag === normFlag ? 4 : 0) + (tVal && normVal && tVal === normVal ? 2 : 0)
    if (score > bestScore) {
      bestScore = score
      best = t
    }
  }
  return best ?? candidates[0] ?? null
}

function formatFormFieldStringValue(val: unknown): string {
  if (val === null || val === undefined) return ''
  if (typeof val === 'boolean') return val ? 'Yes' : 'No'
  return String(val)
}

interface CertificateTemplateFieldsSectionProps {
  idPrefix: string
  certCode: string
  validityType?: string | null
  flagCode?: string | null
  selectedTemplateCode?: string | null
  placeOfIssue?: string | null
  currentFormData?: Record<string, unknown> | null
  savedProfileData?: Record<string, unknown> | null
  templates: CertificateTemplateRow[]
}

function CertificateTemplateFieldsSection(handle: Handle<CertificateTemplateFieldsSectionProps>) {
  return () => {
    let {
      idPrefix,
      certCode,
      validityType = null,
      flagCode = null,
      selectedTemplateCode = null,
      placeOfIssue = null,
      currentFormData = null,
      savedProfileData = null,
      templates,
    } = handle.props

    let matchingTemplates = templates.filter((t) => t.cert_code === certCode)
    let otherTemplates = templates.filter((t) => t.cert_code !== certCode)
    let resolvedTemplate = resolveBestCertificateTemplate(
      templates,
      certCode,
      flagCode,
      validityType,
      selectedTemplateCode,
    )
    let fields = resolvedTemplate ? parseTemplateFieldSchema(resolvedTemplate.field_schema) : []
    let hasCurrentData = Boolean(currentFormData && Object.keys(currentFormData).length > 0)
    let hasSavedProfile = Boolean(savedProfileData && Object.keys(savedProfileData).length > 0)
    let isPrefilledFromProfile = !hasCurrentData && hasSavedProfile && fields.length > 0

    // Group fields by optional section while preserving order
    let sectionOrder: string[] = []
    let fieldsBySection = new Map<string, CertificateFieldDef[]>()
    for (let f of fields) {
      let sec = f.section ?? ''
      if (!fieldsBySection.has(sec)) {
        sectionOrder.push(sec)
        fieldsBySection.set(sec, [])
      }
      fieldsBySection.get(sec)!.push(f)
    }

    return (
      <div mix={[certTemplateFieldsCardStyle]}>
        <div mix={[certTemplateFieldsHeaderStyle]}>
          <div>
            <strong>RML Certificate Template &amp; Form Data</strong>
            {resolvedTemplate ? (
              <span mix={[metaTextStyle]}>
                {' · '}
                {resolvedTemplate.code} ({resolvedTemplate.version})
              </span>
            ) : null}
          </div>
          {isPrefilledFromProfile ? (
            <span mix={[badgeToneStyles.info]}>Pre-filled from ship certificate profile</span>
          ) : null}
        </div>

        <div mix={[formGridStyle]}>
          <div>
            <label htmlFor={`${idPrefix}-tpl`} mix={[labelStyle]}>Certificate Template</label>
            <select
              id={`${idPrefix}-tpl`}
              name="certificate_template_code"
              defaultValue={selectedTemplateCode ?? resolvedTemplate?.code ?? ''}
              mix={[inputStyle]}
            >
              <option value="">Auto-resolve best published template</option>
              {matchingTemplates.map((t) => (
                <option key={t.code} value={t.code}>
                  {t.code} ({t.version}) — {t.name}
                  {t.flag_code ? ` [${t.flag_code}]` : ''}
                </option>
              ))}
              {otherTemplates.length > 0 ? (
                <optgroup label="Other Published Templates">
                  {otherTemplates.map((t) => (
                    <option key={t.code} value={t.code}>
                      {t.code} ({t.version}) — {t.name}
                      {t.cert_code ? ` (${t.cert_code})` : ''}
                    </option>
                  ))}
                </optgroup>
              ) : null}
            </select>
          </div>
          <div>
            <label htmlFor={`${idPrefix}-place`} mix={[labelStyle]}>Place of Issue</label>
            <input
              id={`${idPrefix}-place`}
              name="place_of_issue"
              type="text"
              defaultValue={placeOfIssue ?? ''}
              placeholder="e.g. Singapore"
              mix={[inputStyle]}
            />
          </div>
        </div>

        {fields.length > 0 ? (
          <>
            {sectionOrder.map((secName) => {
              let secFields = fieldsBySection.get(secName) ?? []
              return (
                <div key={secName || '_default'}>
                  {secName ? <div mix={[certTemplateSectionHeadingStyle]}>{secName}</div> : null}
                  <div mix={[formGridStyle]}>
                    {secFields.map((field) => {
                      let rawVal =
                        currentFormData && Object.prototype.hasOwnProperty.call(currentFormData, field.key)
                          ? currentFormData[field.key]
                          : savedProfileData && Object.prototype.hasOwnProperty.call(savedProfileData, field.key)
                            ? savedProfileData[field.key]
                            : field.defaultValue ?? ''
                      let strVal = formatFormFieldStringValue(rawVal)
                      let inputId = `${idPrefix}-ff-${field.key}`
                      let inputName = `form_field__${field.key}`

                      if (field.type === 'textarea') {
                        return (
                          <div key={field.key} mix={[findingFullRowFieldStyle]}>
                            <label htmlFor={inputId} mix={[labelStyle]}>
                              {field.label}
                              {field.required ? ' *' : ''}
                            </label>
                            <textarea
                              id={inputId}
                              name={inputName}
                              rows={3}
                              required={Boolean(field.required)}
                              defaultValue={strVal}
                              mix={[inputStyle]}
                            />
                          </div>
                        )
                      }

                      if (field.type === 'checkbox') {
                        let normBool =
                          strVal === 'true' || strVal.toLowerCase() === 'yes'
                            ? 'Yes'
                            : strVal === 'false' || strVal.toLowerCase() === 'no'
                              ? 'No'
                              : ''
                        return (
                          <div key={field.key}>
                            <label htmlFor={inputId} mix={[labelStyle]}>
                              {field.label}
                              {field.required ? ' *' : ''}
                            </label>
                            <select
                              id={inputId}
                              name={inputName}
                              required={Boolean(field.required)}
                              defaultValue={normBool}
                              mix={[inputStyle]}
                            >
                              <option value="">— Select —</option>
                              <option value="Yes">Yes</option>
                              <option value="No">No</option>
                            </select>
                          </div>
                        )
                      }

                      if (field.type === 'select') {
                        let opts = field.options ?? []
                        let hasSelectedInOpts = strVal !== '' && opts.includes(strVal)
                        return (
                          <div key={field.key}>
                            <label htmlFor={inputId} mix={[labelStyle]}>
                              {field.label}
                              {field.required ? ' *' : ''}
                            </label>
                            <select
                              id={inputId}
                              name={inputName}
                              required={Boolean(field.required)}
                              defaultValue={strVal}
                              mix={[inputStyle]}
                            >
                              <option value="">— Select —</option>
                              {strVal && !hasSelectedInOpts ? (
                                <option value={strVal}>{strVal}</option>
                              ) : null}
                              {opts.map((opt) => (
                                <option key={opt} value={opt}>
                                  {opt}
                                </option>
                              ))}
                            </select>
                          </div>
                        )
                      }

                      if (field.type === 'table') {
                        let cols =
                          field.columns && field.columns.length > 0
                            ? field.columns
                            : [{ key: 'value', label: 'Value', type: 'text' as const }]
                        let existingRows: Record<string, unknown>[] = Array.isArray(rawVal)
                          ? rawVal.filter(
                              (r): r is Record<string, unknown> =>
                                Boolean(r && typeof r === 'object' && !Array.isArray(r)),
                            )
                          : []
                        // Always show existing rows plus 2 blank rows for adding new items (strict-CSP, no inline JS)
                        let displayRows: Record<string, unknown>[] = [...existingRows, {}, {}]
                        return (
                          <div key={field.key} mix={[findingFullRowFieldStyle]}>
                            <label mix={[labelStyle]}>
                              {field.label}
                              {field.required ? ' *' : ''}
                            </label>
                            <div mix={[tableRegionStyle]}>
                              <table mix={[dataTableStyle]}>
                                <thead mix={[tableHeadStyle]}>
                                  <tr>
                                    <th mix={[tableThStyle]}>#</th>
                                    {cols.map((col) => (
                                      <th key={col.key} mix={[tableThStyle]}>
                                        {col.label}
                                      </th>
                                    ))}
                                  </tr>
                                </thead>
                                <tbody>
                                  {displayRows.map((rowObj, rowIdx) => (
                                    <tr key={`${field.key}-${rowIdx}`} mix={[tableTrStyle]}>
                                      <td mix={[tableTdStyle, metaTextStyle]}>{rowIdx + 1}</td>
                                      {cols.map((col) => {
                                        let cellName = `form_table__${field.key}__${rowIdx}__${col.key}`
                                        let cellVal = formatFormFieldStringValue(rowObj[col.key])
                                        return (
                                          <td key={col.key} mix={[tableTdStyle]}>
                                            {col.type === 'select' && col.options && col.options.length > 0 ? (
                                              <select name={cellName} defaultValue={cellVal} mix={[inputStyle]}>
                                                <option value="">—</option>
                                                {cellVal && !col.options.includes(cellVal) ? (
                                                  <option value={cellVal}>{cellVal}</option>
                                                ) : null}
                                                {col.options.map((opt) => (
                                                  <option key={opt} value={opt}>
                                                    {opt}
                                                  </option>
                                                ))}
                                              </select>
                                            ) : col.type === 'date' ? (
                                              <input
                                                name={cellName}
                                                type="date"
                                                defaultValue={cellVal.slice(0, 10)}
                                                mix={[inputStyle]}
                                              />
                                            ) : col.type === 'number' ? (
                                              <input
                                                name={cellName}
                                                type="number"
                                                step="any"
                                                defaultValue={cellVal}
                                                mix={[inputStyle]}
                                              />
                                            ) : (
                                              <input
                                                name={cellName}
                                                type="text"
                                                defaultValue={cellVal}
                                                mix={[inputStyle]}
                                              />
                                            )}
                                          </td>
                                        )
                                      })}
                                    </tr>
                                  ))}
                                </tbody>
                              </table>
                            </div>
                            <div mix={[metaTextStyle]}>
                              Blank rows are ignored on save. Save to add more rows; clear all cells in a row to remove it.
                            </div>
                          </div>
                        )
                      }

                      return (
                        <div key={field.key}>
                          <label htmlFor={inputId} mix={[labelStyle]}>
                            {field.label}
                            {field.required ? ' *' : ''}
                          </label>
                          {field.type === 'date' ? (
                            <input
                              id={inputId}
                              name={inputName}
                              type="date"
                              required={Boolean(field.required)}
                              defaultValue={strVal.slice(0, 10)}
                              mix={[inputStyle]}
                            />
                          ) : field.type === 'number' ? (
                            <input
                              id={inputId}
                              name={inputName}
                              type="number"
                              step="any"
                              required={Boolean(field.required)}
                              defaultValue={strVal}
                              mix={[inputStyle]}
                            />
                          ) : (
                            <input
                              id={inputId}
                              name={inputName}
                              type="text"
                              required={Boolean(field.required)}
                              defaultValue={strVal}
                              mix={[inputStyle]}
                            />
                          )}
                        </div>
                      )
                    })}
                  </div>
                </div>
              )
            })}
          </>
        ) : (
          <div mix={[metaTextStyle]}>
            {resolvedTemplate
              ? 'This template uses only vessel master particulars (Layer 1) and certificate dates — no extra form fields required.'
              : 'No published RML template matches this certificate type yet. Publish one in Admin → Certificate Templates to enable custom form fields.'}
          </div>
        )}
      </div>
    )
  }
}

export interface CertificatesPanelProps {
  csrf: string
  reportId: string
  content: JobReportContent
  isEditable: boolean
  isReportingEditable?: boolean
  canReplaceLocked?: boolean
  certificateTypes: CertificateTypeRow[]
  certificateTemplates?: CertificateTemplateRow[]
  shipCertificateData?: ShipCertificateDataRow[]
  shipFlagCode?: string | null
  shipCertificates?: ShipCertificateRow[]
  shipSurveyAudits?: ShipSurveyAuditRow[]
  surveyCatalog?: SurveyAuditCatalogRow[]
  editCertificateLineId?: string | null
  replaceCertificateLineId?: string | null
  vesselCertificateId?: string | null
  vesselCertificateAction?: 'EN' | 'S' | 'EX' | 'W' | null
  editCertificateHref?: (lineId: string) => string
  replaceCertificateHref?: (lineId: string) => string
  vesselCertificateActionHref?: (certId: string, action: 'EN' | 'S' | 'EX' | 'W') => string
  heading?: string
  returnTo?: string
}

export function CertificatesPanel(handle: Handle<CertificatesPanelProps>) {
  return () => {
    let {
      csrf,
      reportId,
      content,
      isEditable,
      isReportingEditable = false,
      canReplaceLocked = false,
      certificateTypes,
      certificateTemplates = [],
      shipCertificateData = [],
      shipFlagCode = null,
      shipCertificates = [],
      shipSurveyAudits = [],
      surveyCatalog = [],
      editCertificateLineId = null,
      replaceCertificateLineId = null,
      vesselCertificateId = null,
      vesselCertificateAction = null,
      editCertificateHref,
      replaceCertificateHref,
      vesselCertificateActionHref,
      heading = 'Certificates',
      returnTo,
    } = handle.props

    let canAddCert = isEditable || isReportingEditable
    let showActionsCol = canAddCert || canReplaceLocked

    let certTypeMap = new Map<string, string>()
    for (let ct of certificateTypes) certTypeMap.set(ct.code, ct.description)

    let shipCertById = new Map<string, ShipCertificateRow>()
    for (let sc of shipCertificates) shipCertById.set(sc.id, sc)

    let shipCertDataByCode = new Map<string, ShipCertificateDataRow>()
    for (let scd of shipCertificateData) shipCertDataByCode.set(scd.cert_code, scd)

    let activeVesselCerts = shipCertificates.filter((c) => c.is_active)

    // Map active staged report actions by refCertificateId
    let stagedByRefCertId = new Map<string, JobReportContent['certificateLines'][number][]>()
    for (let cl of content.certificateLines) {
      if (!cl.refCertificateId || (cl.lineStatus && cl.lineStatus !== 'active')) continue
      let list = stagedByRefCertId.get(cl.refCertificateId) ?? []
      list.push(cl)
      stagedByRefCertId.set(cl.refCertificateId, list)
    }

    let editingCert =
      canAddCert && editCertificateLineId
        ? content.certificateLines.find(
            (cl) =>
              cl.id === editCertificateLineId &&
              !cl.onboardLockedAt &&
              !cl.postedReportId &&
              (!cl.lineStatus || cl.lineStatus === 'active'),
          ) ?? null
        : null
    let editingRefCert = editingCert?.refCertificateId ? shipCertById.get(editingCert.refCertificateId) : undefined

    let replacingCert =
      canReplaceLocked && replaceCertificateLineId
        ? content.certificateLines.find(
            (cl) =>
              cl.id === replaceCertificateLineId &&
              Boolean(cl.onboardLockedAt) &&
              !cl.postedReportId &&
              (!cl.lineStatus || cl.lineStatus === 'active'),
          ) ?? null
        : null

    let selectedVesselCert =
      canAddCert && vesselCertificateId && vesselCertificateAction
        ? activeVesselCerts.find((c) => c.id === vesselCertificateId) ?? null
        : null

    let vesselActionHeading =
      vesselCertificateAction === 'EN'
        ? 'Stage Certificate Endorsement (EN)'
        : vesselCertificateAction === 'S'
          ? 'Stage Statement for Endorsement (S)'
          : vesselCertificateAction === 'EX'
            ? 'Stage Certificate Extension (EX)'
            : vesselCertificateAction === 'W'
              ? 'Stage Certificate Withdrawal (W)'
              : ''

    let vesselActionSubmitLabel =
      vesselCertificateAction === 'EN'
        ? 'Stage Endorsement'
        : vesselCertificateAction === 'S'
          ? 'Stage Statement'
          : vesselCertificateAction === 'EX'
            ? 'Stage Extension'
            : 'Stage Withdrawal'

    return (
      <>
        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h2 mix={[sectionTitleStyle]}>{heading}</h2>
            <span mix={[countPillStyle]}>{content.certificateLines.length}</span>
          </div>

          {content.certificateLines.length === 0 ? (
            <div mix={[emptyStateStyle]}>
              No certificate actions staged on this report yet. Issue a new/reissued certificate below or act on an active vessel certificate from the register.
            </div>
          ) : (
            <div mix={[tableRegionStyle]}>
              <table mix={[dataTableStyle]}>
                <thead mix={[tableHeadStyle]}>
                  <tr>
                    <th mix={[tableThStyle]}>No.</th>
                    <th mix={[tableThStyle]}>Action</th>
                    <th mix={[tableThStyle]}>Certificate</th>
                    <th mix={[tableThStyle]}>Validity / Category</th>
                    <th mix={[tableThStyle]}>Expiry / Extended</th>
                    <th mix={[tableThStyle]}>Stage</th>
                    {showActionsCol ? <th mix={[tableThStyle]}>Actions</th> : null}
                  </tr>
                </thead>
                <tbody>
                  {content.certificateLines.map((cl) => {
                    let isLocked = Boolean(cl.onboardLockedAt)
                    let isPosted = Boolean(cl.postedReportId)
                    let isSuperseded = Boolean(cl.lineStatus && cl.lineStatus !== 'active')
                    let actMeta = certificateActionMeta(cl.actionCode)
                    let certTypeName = certTypeMap.get(cl.certCode)
                    let refCert = cl.refCertificateId ? shipCertById.get(cl.refCertificateId) : undefined
                    let intCatLabel = certificateInternalCategoryLabel(cl.internalCategory)

                    return (
                      <tr key={cl.id} mix={[tableTrStyle]}>
                        <td mix={[tableTdStyle, monoTextStyle]}>#{cl.certificateNo}</td>
                        <td mix={[tableTdStyle]}>
                          <span mix={[badgeToneStyles[actMeta.tone]]}>{actMeta.label}</span>
                          {cl.endorsementKind ? (
                            <div mix={[findingMetaRowStyle]}>
                              <span mix={[badgeToneStyles.info]}>
                                {formatEndorsementSlotLabel(cl.endorsementKind, cl.anniversaryIndex)}
                              </span>
                            </div>
                          ) : null}
                          {isSuperseded ? (
                            <div mix={[findingMetaRowStyle]}>
                              <span mix={[badgeToneStyles.danger]}>{cl.lineStatus}</span>
                            </div>
                          ) : null}
                        </td>
                        <td mix={[tableTdStyle]}>
                          <strong>{cl.certCode}</strong>
                          {certTypeName ? <span> — {certTypeName}</span> : null}
                          {cl.certificateTemplateCode ? (
                            <div mix={[metaTextStyle]}>Template: {cl.certificateTemplateCode}</div>
                          ) : null}
                          {refCert ? (
                            <div mix={[metaTextStyle]}>Vessel Cert #{refCert.certificate_no}</div>
                          ) : null}
                          {cl.description ? <div mix={[metaTextStyle]}>{cl.description}</div> : null}
                          {cl.supersededReason ? (
                            <div mix={[metaTextStyle]}>Superseded: {cl.supersededReason}</div>
                          ) : null}
                        </td>
                        <td mix={[tableTdStyle]}>
                          <div>{certificateValidityLabel(cl.validityType)}</div>
                          <div mix={[metaTextStyle]}>
                            {cl.category}
                            {intCatLabel ? ` · ${intCatLabel}` : ''}
                          </div>
                        </td>
                        <td mix={[tableTdStyle]}>
                          <div>{cl.expiryDate ? cl.expiryDate.slice(0, 10) : '—'}</div>
                          {cl.extendedDate ? (
                            <div mix={[metaTextStyle]}>Extended: {cl.extendedDate.slice(0, 10)}</div>
                          ) : null}
                        </td>
                        <td mix={[tableTdStyle]}>
                          {isPosted ? (
                            <span mix={[badgeToneStyles.success]}>Posted</span>
                          ) : isLocked ? (
                            <>
                              <span mix={[badgeToneStyles.warn]}>Onboard Locked</span>
                              {cl.issuedOnboardAt ? (
                                <div mix={[metaTextStyle]}>{cl.issuedOnboardAt.slice(0, 10)}</div>
                              ) : null}
                            </>
                          ) : (
                            <span mix={[badgeToneStyles.neutral]}>Draft</span>
                          )}
                          <div mix={[metaTextStyle]}>
                            <a
                              href={routes.jobReports.certificatePdf.href({ reportId, lineId: cl.id })}
                              target="_blank"
                              rel="noreferrer"
                            >
                              {isLocked || isPosted ? 'Certificate PDF' : 'Preview Draft PDF'}
                            </a>
                            {cl.utn ? (
                              <>
                                {' · '}
                                <a
                                  href={routes.verify.lookup.href({ utn: cl.utn })}
                                  target="_blank"
                                  rel="noreferrer"
                                >
                                  {cl.utn}
                                </a>
                              </>
                            ) : null}
                          </div>
                        </td>
                        {showActionsCol ? (
                          <td mix={[tableTdStyle]}>
                            {!isLocked && !isSuperseded && !isPosted && canAddCert ? (
                              <div mix={[inlineFormStyle]}>
                                {editCertificateHref ? (
                                  <a href={editCertificateHref(cl.id)} mix={[compactSecondaryButtonStyle]}>
                                    Edit
                                  </a>
                                ) : null}
                                <form method="post" action={routes.jobReports.certificateRemove.href({ reportId })}>
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <input type="hidden" name="certificate_line_id" value={cl.id} />
                                  {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
                                  <button type="submit" mix={[compactDangerButtonStyle]}>Remove</button>
                                </form>
                              </div>
                            ) : canReplaceLocked && isLocked && !isSuperseded && !isPosted && replaceCertificateHref ? (
                              <a href={replaceCertificateHref(cl.id)} mix={[compactSecondaryButtonStyle]}>
                                Withdraw &amp; Replace
                              </a>
                            ) : (
                              <span mix={[metaTextStyle]}>{isSuperseded ? 'Archived' : 'Locked'}</span>
                            )}
                          </td>
                        ) : null}
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          )}

          {editingCert ? (
            <section mix={[findingEditorCardStyle]} aria-label="Edit Staged Certificate Action">
              <div mix={[findingEditorHeaderStyle]}>
                <div>
                  <h3 mix={[subHeadingStyle]}>
                    Edit Certificate #{editingCert.certificateNo} — {editingCert.certCode}
                    {certTypeMap.get(editingCert.certCode) ? ` (${certTypeMap.get(editingCert.certCode)})` : ''}
                  </h3>
                  <div mix={[metaTextStyle]}>
                    Action: {certificateActionMeta(editingCert.actionCode).label}
                    {editingRefCert ? ` · Linked Vessel Cert #${editingRefCert.certificate_no}` : ''}
                  </div>
                </div>
              </div>
              <form method="post" action={routes.jobReports.certificateUpsert.href({ reportId })} mix={[stackedFormStyle]}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="certificate_line_id" value={editingCert.id} />
                {editingCert.refCertificateId ? (
                  <>
                    <input type="hidden" name="ref_certificate_id" value={editingCert.refCertificateId} />
                    <input type="hidden" name="action_code" value={editingCert.actionCode} />
                    <input type="hidden" name="cert_code" value={editingCert.certCode} />
                    <input type="hidden" name="validity_type" value={editingCert.validityType} />
                    <input type="hidden" name="category" value={editingCert.category} />
                    <input type="hidden" name="internal_category" value={editingCert.internalCategory ?? 'CL'} />
                  </>
                ) : null}
                {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}

                <div mix={[formGridStyle]}>
                  {!editingCert.refCertificateId ? (
                    <>
                      <div>
                        <label htmlFor="edit-c-action" mix={[labelStyle]}>Action *</label>
                        <select id="edit-c-action" name="action_code" defaultValue={editingCert.actionCode} mix={[inputStyle]}>
                          <option value="I">I — Issue New Certificate</option>
                          <option value="RI">RI — Reissue / Renewal Certificate</option>
                        </select>
                      </div>
                      <div>
                        <label htmlFor="edit-c-code" mix={[labelStyle]}>Certificate Type *</label>
                        <select id="edit-c-code" name="cert_code" required defaultValue={editingCert.certCode} mix={[inputStyle]}>
                          {certificateTypes.map((ct) => (
                            <option key={ct.code} value={ct.code}>{ct.code} — {ct.description}</option>
                          ))}
                        </select>
                      </div>
                      <div>
                        <label htmlFor="edit-c-val" mix={[labelStyle]}>Validity Type</label>
                        <select id="edit-c-val" name="validity_type" defaultValue={editingCert.validityType} mix={[inputStyle]}>
                          <option value="F">F — Full Term</option>
                          <option value="S">S — Short Term</option>
                          <option value="I">I — Interim</option>
                          <option value="C">C — Conditional</option>
                        </select>
                      </div>
                      <div>
                        <label htmlFor="edit-c-cat" mix={[labelStyle]}>Category</label>
                        <select id="edit-c-cat" name="category" defaultValue={editingCert.category} mix={[inputStyle]}>
                          <option value="IC">IC — International Certificates</option>
                          <option value="C">C — Conditional</option>
                          <option value="SoC">SoC — Statement of Compliance</option>
                        </select>
                      </div>
                      <div>
                        <label htmlFor="edit-c-int-cat" mix={[labelStyle]}>Internal Category</label>
                        <select
                          id="edit-c-int-cat"
                          name="internal_category"
                          defaultValue={editingCert.internalCategory ?? 'CL'}
                          mix={[inputStyle]}
                        >
                          <option value="CL">CL — Classification</option>
                          <option value="ST">ST — Statutory (Flag Authority)</option>
                          <option value="SI">SI — Statement for Issue</option>
                          <option value="DoC">DoC — Document of Compliance</option>
                          <option value="SoC">SoC — Statement of Compliance</option>
                          <option value="OT">OT — Other</option>
                        </select>
                      </div>
                    </>
                  ) : null}

                  {editingCert.actionCode === 'EN' && editingRefCert ? (() => {
                    let editSlots = computeAvailableEndorsementSlots(editingRefCert, content.certificateLines, editingCert.id)
                    let currentSlotVal = editingCert.endorsementKind
                      ? `${editingCert.endorsementKind}:${editingCert.anniversaryIndex ?? ''}`
                      : ''
                    return editSlots.length > 0 ? (
                      <div>
                        <label htmlFor="edit-c-slot" mix={[labelStyle]}>Endorsement Slot *</label>
                        <select
                          id="edit-c-slot"
                          name="endorsement_slot"
                          required
                          defaultValue={currentSlotVal || editSlots[0]!.value}
                          mix={[inputStyle]}
                        >
                          {editSlots.map((s) => (
                            <option key={s.value} value={s.value}>{s.label}</option>
                          ))}
                        </select>
                      </div>
                    ) : null
                  })() : null}

                  {editingCert.actionCode === 'I' || editingCert.actionCode === 'RI' ? (
                    <div>
                      <label htmlFor="edit-c-exp" mix={[labelStyle]}>Expiry Date</label>
                      <input
                        id="edit-c-exp"
                        name="expiry_date"
                        type="date"
                        defaultValue={editingCert.expiryDate?.slice(0, 10) ?? ''}
                        mix={[inputStyle]}
                      />
                    </div>
                  ) : null}

                  {editingCert.actionCode === 'EX' ? (
                    <div>
                      <label htmlFor="edit-c-ext" mix={[labelStyle]}>Extended Until Date *</label>
                      <input
                        id="edit-c-ext"
                        name="extended_date"
                        type="date"
                        required
                        defaultValue={editingCert.extendedDate?.slice(0, 10) ?? ''}
                        mix={[inputStyle]}
                      />
                    </div>
                  ) : null}

                  <div mix={[findingFullRowFieldStyle]}>
                    <label htmlFor="edit-c-desc" mix={[labelStyle]}>Description / Remarks</label>
                    <input
                      id="edit-c-desc"
                      name="description"
                      type="text"
                      defaultValue={editingCert.description ?? ''}
                      placeholder="Endorsement remarks, issuance notes, or withdrawal reason"
                      mix={[inputStyle]}
                    />
                  </div>
                </div>

                <CertificateTemplateFieldsSection
                  idPrefix="edit-c"
                  certCode={editingCert.certCode}
                  validityType={editingCert.validityType}
                  flagCode={shipFlagCode}
                  selectedTemplateCode={editingCert.certificateTemplateCode ?? null}
                  placeOfIssue={editingCert.placeOfIssue ?? null}
                  currentFormData={editingCert.formData ?? null}
                  savedProfileData={shipCertDataByCode.get(editingCert.certCode)?.form_data ?? null}
                  templates={certificateTemplates}
                />

                <div mix={[actionGroupStyle]}>
                  <button type="submit" mix={[primaryLinkButtonStyle]}>Save Changes</button>
                  {returnTo ? <a href={returnTo} mix={[secondaryLinkButtonStyle]}>Cancel</a> : null}
                </div>
              </form>
            </section>
          ) : null}

          {replacingCert ? (
            <section mix={[findingEditorCardStyle]} aria-label="Withdraw and Replace Locked Certificate">
              <div mix={[findingEditorHeaderStyle]}>
                <div>
                  <h3 mix={[subHeadingStyle]}>
                    Controlled Withdraw &amp; Replace — #{replacingCert.certificateNo} ({replacingCert.certCode})
                  </h3>
                  <div mix={[metaTextStyle]}>
                    RO Code / ADR-0039 R-19: Supersedes the onboard-locked certificate with a full audit trail and creates a linked replacement line.
                  </div>
                </div>
              </div>
              <form method="post" action={routes.jobReports.certificateReplace.href({ reportId })} mix={[stackedFormStyle]}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="certificate_line_id" value={replacingCert.id} />
                {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}

                <div mix={[formGridStyle]}>
                  <div mix={[findingFullRowFieldStyle]}>
                    <label htmlFor="rep-c-reason" mix={[labelStyle]}>Correction / Replacement Reason (RO Audit) *</label>
                    <input
                      id="rep-c-reason"
                      name="reason"
                      type="text"
                      required
                      placeholder="Explain why the onboard-locked certificate is being superseded"
                      mix={[inputStyle]}
                    />
                  </div>
                  <div>
                    <label htmlFor="rep-c-val" mix={[labelStyle]}>Validity Type</label>
                    <select id="rep-c-val" name="validity_type" defaultValue={replacingCert.validityType} mix={[inputStyle]}>
                      <option value="F">F — Full Term</option>
                      <option value="S">S — Short Term</option>
                      <option value="I">I — Interim</option>
                      <option value="C">C — Conditional</option>
                    </select>
                  </div>
                  <div>
                    <label htmlFor="rep-c-cat" mix={[labelStyle]}>Category</label>
                    <select id="rep-c-cat" name="category" defaultValue={replacingCert.category} mix={[inputStyle]}>
                      <option value="IC">IC — International Certificates</option>
                      <option value="C">C — Conditional</option>
                      <option value="SoC">SoC — Statement of Compliance</option>
                    </select>
                  </div>
                  <div>
                    <label htmlFor="rep-c-int-cat" mix={[labelStyle]}>Internal Category</label>
                    <select
                      id="rep-c-int-cat"
                      name="internal_category"
                      defaultValue={replacingCert.internalCategory ?? 'CL'}
                      mix={[inputStyle]}
                    >
                      <option value="CL">CL — Classification</option>
                      <option value="ST">ST — Statutory (Flag Authority)</option>
                      <option value="SI">SI — Statement for Issue</option>
                      <option value="DoC">DoC — Document of Compliance</option>
                      <option value="SoC">SoC — Statement of Compliance</option>
                      <option value="OT">OT — Other</option>
                    </select>
                  </div>
                  <div>
                    <label htmlFor="rep-c-exp" mix={[labelStyle]}>Expiry Date</label>
                    <input
                      id="rep-c-exp"
                      name="expiry_date"
                      type="date"
                      defaultValue={replacingCert.expiryDate?.slice(0, 10) ?? ''}
                      mix={[inputStyle]}
                    />
                  </div>
                  <div>
                    <label htmlFor="rep-c-ext" mix={[labelStyle]}>Extended Date (optional)</label>
                    <input
                      id="rep-c-ext"
                      name="extended_date"
                      type="date"
                      defaultValue={replacingCert.extendedDate?.slice(0, 10) ?? ''}
                      mix={[inputStyle]}
                    />
                  </div>
                  <div mix={[findingFullRowFieldStyle]}>
                    <label htmlFor="rep-c-desc" mix={[labelStyle]}>Description / Remarks</label>
                    <input
                      id="rep-c-desc"
                      name="description"
                      type="text"
                      defaultValue={replacingCert.description ?? ''}
                      mix={[inputStyle]}
                    />
                  </div>
                </div>

                <div mix={[actionGroupStyle]}>
                  <button type="submit" mix={[compactDangerButtonStyle]}>Confirm Withdraw &amp; Replace</button>
                  {returnTo ? <a href={returnTo} mix={[secondaryLinkButtonStyle]}>Cancel</a> : null}
                </div>
              </form>
            </section>
          ) : null}

          {canAddCert ? (
            <form method="post" action={routes.jobReports.certificateUpsert.href({ reportId })} mix={[addSectionFormStyle]}>
              <input type="hidden" name="_csrf" value={csrf} />
              {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
              <h3 mix={[subHeadingStyle]}>Issue / Reissue Certificate</h3>
              <div mix={[formGridStyle]}>
                <div>
                  <label htmlFor="c-action" mix={[labelStyle]}>Action *</label>
                  <select id="c-action" name="action_code" defaultValue="I" mix={[inputStyle]}>
                    <option value="I">I — Issue New Certificate</option>
                    <option value="RI">RI — Reissue / Renewal Certificate</option>
                  </select>
                </div>
                <div>
                  <label htmlFor="c-code" mix={[labelStyle]}>Certificate Type *</label>
                  <select id="c-code" name="cert_code" required mix={[inputStyle]}>
                    {certificateTypes.map((ct) => (
                      <option key={ct.code} value={ct.code}>{ct.code} — {ct.description}</option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="c-val" mix={[labelStyle]}>Validity Type</label>
                  <select id="c-val" name="validity_type" defaultValue="F" mix={[inputStyle]}>
                    <option value="F">F — Full Term</option>
                    <option value="S">S — Short Term</option>
                    <option value="I">I — Interim</option>
                    <option value="C">C — Conditional</option>
                  </select>
                </div>
                <div>
                  <label htmlFor="c-cat" mix={[labelStyle]}>Category</label>
                  <select id="c-cat" name="category" defaultValue="IC" mix={[inputStyle]}>
                    <option value="IC">IC — International Certificates</option>
                    <option value="C">C — Conditional</option>
                    <option value="SoC">SoC — Statement of Compliance</option>
                  </select>
                </div>
                <div>
                  <label htmlFor="c-int-cat" mix={[labelStyle]}>Internal Category</label>
                  <select id="c-int-cat" name="internal_category" defaultValue="CL" mix={[inputStyle]}>
                    <option value="CL">CL — Classification</option>
                    <option value="ST">ST — Statutory (Flag Authority)</option>
                    <option value="SI">SI — Statement for Issue</option>
                    <option value="DoC">DoC — Document of Compliance</option>
                    <option value="SoC">SoC — Statement of Compliance</option>
                    <option value="OT">OT — Other</option>
                  </select>
                </div>
                <div>
                  <label htmlFor="c-exp" mix={[labelStyle]}>Expiry Date</label>
                  <input id="c-exp" name="expiry_date" type="date" mix={[inputStyle]} />
                </div>
                <div>
                  <label htmlFor="c-tpl" mix={[labelStyle]}>Certificate Template</label>
                  <select id="c-tpl" name="certificate_template_code" defaultValue="" mix={[inputStyle]}>
                    <option value="">Auto-resolve by certificate type &amp; flag</option>
                    {certificateTemplates.map((t) => (
                      <option key={t.code} value={t.code}>
                        {t.code} ({t.version}) — {t.name}
                        {t.cert_code ? ` [${t.cert_code}]` : ''}
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="c-place" mix={[labelStyle]}>Place of Issue</label>
                  <input
                    id="c-place"
                    name="place_of_issue"
                    type="text"
                    placeholder="e.g. Singapore"
                    mix={[inputStyle]}
                  />
                </div>
                <div mix={[findingFullRowFieldStyle]}>
                  <label htmlFor="c-desc" mix={[labelStyle]}>Description / Remarks</label>
                  <input
                    id="c-desc"
                    name="description"
                    type="text"
                    placeholder="e.g. Full-term certificate issued following renewal survey"
                    mix={[inputStyle]}
                  />
                </div>
              </div>
              <div mix={[metaTextStyle]}>
                Template-specific fields (dates, freeboards, limits) auto-prefill from the vessel&apos;s saved certificate profile once staged — click <strong>Edit</strong> on the staged line to enter or update them before locking.
              </div>
              <button type="submit" mix={[primaryLinkButtonStyle]}>Stage Certificate</button>
            </form>
          ) : null}
        </section>

        {shipCertificates.length > 0 ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h2 mix={[sectionTitleStyle]}>Active Vessel Certificates (Register)</h2>
              <span mix={[countPillStyle]}>{activeVesselCerts.length}</span>
            </div>

            {activeVesselCerts.length === 0 ? (
              <div mix={[emptyStateStyle]}>No active certificates currently on this vessel&apos;s register.</div>
            ) : (
              <div mix={[tableRegionStyle]}>
                <table mix={[dataTableStyle]}>
                  <thead mix={[tableHeadStyle]}>
                    <tr>
                      <th mix={[tableThStyle]}>No.</th>
                      <th mix={[tableThStyle]}>Certificate</th>
                      <th mix={[tableThStyle]}>Validity / Category</th>
                      <th mix={[tableThStyle]}>Issue / Expiry</th>
                      <th mix={[tableThStyle]}>Endorsements</th>
                      <th mix={[tableThStyle]}>Report Status</th>
                      {canAddCert && vesselCertificateActionHref ? <th mix={[tableThStyle]}>Actions</th> : null}
                    </tr>
                  </thead>
                  <tbody>
                    {activeVesselCerts.map((sc) => {
                      let expMeta = vesselCertificateExpiryMeta(sc)
                      let staged = stagedByRefCertId.get(sc.id) ?? []
                      let certName = certTypeMap.get(sc.cert_code)
                      let intCatLabel = certificateInternalCategoryLabel(sc.internal_category)
                      let endProgress = endorsementProgressSummary(sc)
                      let openSlots = computeAvailableEndorsementSlots(sc, content.certificateLines)
                      let canEndorse = openSlots.length > 0
                      return (
                        <tr key={sc.id} mix={[tableTrStyle]}>
                          <td mix={[tableTdStyle, monoTextStyle]}>#{sc.certificate_no}</td>
                          <td mix={[tableTdStyle]}>
                            <strong>{sc.cert_code}</strong>
                            {certName ? <span> — {certName}</span> : null}
                            {sc.description ? <div mix={[metaTextStyle]}>{sc.description}</div> : null}
                            <div mix={[findingMetaRowStyle]}>
                              <span mix={[metaTextStyle]}>Issued by: {sc.issuing_society_code}</span>
                              {sc.notation_reissue_required ? (
                                <span mix={[badgeToneStyles.warn]}>Notation Reissue Required</span>
                              ) : null}
                            </div>
                          </td>
                          <td mix={[tableTdStyle]}>
                            <div>{certificateValidityLabel(sc.validity_type)}</div>
                            <div mix={[metaTextStyle]}>
                              {sc.category}
                              {intCatLabel ? ` · ${intCatLabel}` : ''}
                            </div>
                          </td>
                          <td mix={[tableTdStyle]}>
                            <div mix={[findingMetaRowStyle]}>
                              <span>{sc.expiry_date ? sc.expiry_date.slice(0, 10) : 'No expiry'}</span>
                              {expMeta ? <span mix={[badgeToneStyles[expMeta.tone]]}>{expMeta.label}</span> : null}
                            </div>
                            <div mix={[metaTextStyle]}>Issued: {sc.issue_date.slice(0, 10)}</div>
                            {sc.extended_date ? (
                              <div mix={[metaTextStyle]}>Extended: {sc.extended_date.slice(0, 10)}</div>
                            ) : null}
                          </td>
                          <td mix={[tableTdStyle]}>
                            {endProgress ? (
                              <div mix={[findingMetaRowStyle]}>
                                {endProgress.chips.map((ch) => (
                                  <span key={ch.label} mix={[badgeToneStyles[ch.tone]]}>{ch.label}</span>
                                ))}
                              </div>
                            ) : (
                              <span mix={[metaTextStyle]}>—</span>
                            )}
                          </td>
                          <td mix={[tableTdStyle]}>
                            {staged.length > 0 ? (
                              <div mix={[findingMetaRowStyle]}>
                                {staged.map((st) => {
                                  let m = certificateActionMeta(st.actionCode)
                                  return (
                                    <span key={st.id} mix={[badgeToneStyles[m.tone]]}>
                                      Staged: {m.label}
                                    </span>
                                  )
                                })}
                              </div>
                            ) : (
                              <span mix={[metaTextStyle]}>No staged action</span>
                            )}
                          </td>
                          {canAddCert && vesselCertificateActionHref ? (
                            <td mix={[tableTdStyle]}>
                              <div mix={[inlineFormStyle]}>
                                {canEndorse ? (
                                  <a href={vesselCertificateActionHref(sc.id, 'EN')} mix={[compactSecondaryButtonStyle]}>
                                    Endorse
                                  </a>
                                ) : null}
                                <a href={vesselCertificateActionHref(sc.id, 'S')} mix={[compactSecondaryButtonStyle]}>
                                  Statement
                                </a>
                                <a href={vesselCertificateActionHref(sc.id, 'EX')} mix={[compactSecondaryButtonStyle]}>
                                  Extend
                                </a>
                                <a href={vesselCertificateActionHref(sc.id, 'W')} mix={[compactDangerButtonStyle]}>
                                  Withdraw
                                </a>
                              </div>
                            </td>
                          ) : null}
                        </tr>
                      )
                    })}
                  </tbody>
                </table>
              </div>
            )}

            {selectedVesselCert && vesselCertificateAction ? (
              <section id="vessel-cert-action-form" mix={[findingEditorCardStyle]} aria-label={vesselActionHeading}>
                <div mix={[findingEditorHeaderStyle]}>
                  <div>
                    <h3 mix={[subHeadingStyle]}>{vesselActionHeading}</h3>
                    <div mix={[metaTextStyle]}>
                      #{selectedVesselCert.certificate_no} · <strong>{selectedVesselCert.cert_code}</strong>
                      {certTypeMap.get(selectedVesselCert.cert_code)
                        ? ` — ${certTypeMap.get(selectedVesselCert.cert_code)}`
                        : ''}
                      {selectedVesselCert.expiry_date
                        ? ` · Current Expiry: ${selectedVesselCert.expiry_date.slice(0, 10)}`
                        : ''}
                    </div>
                  </div>
                </div>
                <form method="post" action={routes.jobReports.certificateUpsert.href({ reportId })} mix={[stackedFormStyle]}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="ref_certificate_id" value={selectedVesselCert.id} />
                  <input type="hidden" name="action_code" value={vesselCertificateAction} />
                  <input type="hidden" name="cert_code" value={selectedVesselCert.cert_code} />
                  <input type="hidden" name="validity_type" value={selectedVesselCert.validity_type} />
                  <input type="hidden" name="category" value={selectedVesselCert.category} />
                  <input type="hidden" name="internal_category" value={selectedVesselCert.internal_category} />
                  {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}

                  {(selectedVesselCert.endorsements ?? []).length > 0 ? (
                    <div mix={[metaTextStyle]}>
                      <strong>Recorded Endorsements:</strong>{' '}
                      {(selectedVesselCert.endorsements ?? [])
                        .map((e) => {
                          let lbl = formatEndorsementSlotLabel(e.endorsementKind, e.anniversaryIndex) ?? e.endorsementKind
                          let loc = e.placeEndorsed ? ` (${e.placeEndorsed})` : ''
                          return `${lbl} on ${e.endorsedDate.slice(0, 10)}${loc}`
                        })
                        .join(' · ')}
                    </div>
                  ) : null}

                  {vesselCertificateAction === 'EX' &&
                  selectedVesselCert.validity_type === 'F' &&
                  (selectedVesselCert.cert_code === 'CL' || selectedVesselCert.internal_category === 'CL') ? (() => {
                    let hasCompletedAnnualScope = content.surveyLines.some(
                      (sl) =>
                        sl.executionStatus === 'completed' &&
                        (sl.description?.toLowerCase().includes('annual') ||
                          sl.description?.toLowerCase().includes('pr1c') ||
                          sl.description?.toLowerCase().includes('extension')),
                    )
                    let maxPr1c = addThreeMonthsIso(selectedVesselCert.expiry_date)
                    return (
                      <div mix={[findingMetaRowStyle]}>
                        <span mix={[badgeToneStyles[hasCompletedAnnualScope ? 'success' : 'warn']]}>
                          {hasCompletedAnnualScope
                            ? 'IACS PR1C: Completed Annual-scope survey present on job'
                            : 'IACS PR1C: Requires completed Annual-scope survey (CL-EXT-A / CL-A) before approval'}
                        </span>
                        {maxPr1c ? <span mix={[metaTextStyle]}>Max 3-month ceiling: {maxPr1c}</span> : null}
                      </div>
                    )
                  })() : null}

                  <div mix={[formGridStyle]}>
                    {vesselCertificateAction === 'EX' ? (() => {
                      let isClassFt =
                        selectedVesselCert.validity_type === 'F' &&
                        (selectedVesselCert.cert_code === 'CL' || selectedVesselCert.internal_category === 'CL')
                      let maxPr1c = isClassFt ? addThreeMonthsIso(selectedVesselCert.expiry_date) : undefined
                      return (
                        <div>
                          <label htmlFor="vc-ext-date" mix={[labelStyle]}>Extended Until Date *</label>
                          <input
                            id="vc-ext-date"
                            name="extended_date"
                            type="date"
                            max={maxPr1c}
                            required
                            mix={[inputStyle]}
                          />
                        </div>
                      )
                    })() : vesselCertificateAction === 'EN' ? (() => {
                      let openSlots = computeAvailableEndorsementSlots(selectedVesselCert, content.certificateLines)
                      let { autoSlot, reason } = resolveAutoEndorsementSlot(
                        selectedVesselCert,
                        openSlots,
                        content.surveyLines,
                        shipSurveyAudits,
                        surveyCatalog,
                      )
                      let showAmendExpiryNote = hasAmendExpiryAdvanceSurvey(
                        selectedVesselCert,
                        content.surveyLines,
                        shipSurveyAudits,
                      )
                      return (
                        <>
                          {openSlots.length > 0 ? (
                            <div>
                              <label htmlFor="vc-slot" mix={[labelStyle]}>Endorsement Slot *</label>
                              <select
                                id="vc-slot"
                                name="endorsement_slot"
                                required
                                defaultValue={autoSlot?.value ?? openSlots[0]!.value}
                                mix={[inputStyle]}
                              >
                                {openSlots.map((s) => (
                                  <option key={s.value} value={s.value}>{s.label}</option>
                                ))}
                              </select>
                              {reason ? (
                                <div mix={[metaTextStyle]}>
                                  {reason} — override if TOCA mid-cycle or bottom survey.
                                </div>
                              ) : null}
                            </div>
                          ) : null}
                          {showAmendExpiryNote ? (
                            <div mix={[findingFullRowFieldStyle]}>
                              <span mix={[badgeToneStyles.info]}>
                                SOLAS I/14(h): Amended expiry date will be auto-calculated on report release
                              </span>
                            </div>
                          ) : null}
                        </>
                      )
                    })() : null}

                    {vesselCertificateAction !== 'W' ? (
                      <div>
                        <label htmlFor="vc-place" mix={[labelStyle]}>Place of Issue / Endorsement</label>
                        <input
                          id="vc-place"
                          name="place_of_issue"
                          type="text"
                          placeholder="e.g. Singapore"
                          mix={[inputStyle]}
                        />
                      </div>
                    ) : null}

                    <div mix={[findingFullRowFieldStyle]}>
                      <label htmlFor="vc-desc" mix={[labelStyle]}>
                        {vesselCertificateAction === 'W'
                          ? 'Withdrawal Reason *'
                          : vesselCertificateAction === 'EX'
                            ? 'Extension Basis / Remarks'
                            : vesselCertificateAction === 'S'
                              ? 'Statement for Endorsement Remarks'
                              : 'Endorsement Remarks'}
                      </label>
                      <input
                        id="vc-desc"
                        name="description"
                        type="text"
                        required={vesselCertificateAction === 'W'}
                        placeholder={
                          vesselCertificateAction === 'W'
                            ? 'e.g. Superseded by full-term reissue or vessel class status change'
                            : vesselCertificateAction === 'EX'
                              ? 'e.g. Extended per SOLAS Reg. I/14(e) with Flag Administration authorisation'
                              : vesselCertificateAction === 'S'
                                ? 'e.g. Original certificate not onboard; Statement for Endorsement issued'
                                : 'e.g. Annual / Intermediate survey endorsed'
                        }
                        mix={[inputStyle]}
                      />
                    </div>
                  </div>

                  <div mix={[actionGroupStyle]}>
                    <button
                      type="submit"
                      mix={[vesselCertificateAction === 'W' ? compactDangerButtonStyle : primaryLinkButtonStyle]}
                    >
                      {vesselActionSubmitLabel}
                    </button>
                    {returnTo ? <a href={returnTo} mix={[secondaryLinkButtonStyle]}>Cancel</a> : null}
                  </div>
                </form>
              </section>
            ) : null}
          </section>
        ) : null}
      </>
    )
  }
}

export interface ReviewHistoryPanelProps {
  detail: JobReportDetailPayload
  currentHref: string
  snapshotHref: (revNo: number) => string
}

export function ReviewHistoryPanel(handle: Handle<ReviewHistoryPanelProps>) {
  return () => {
    let { detail, currentHref, snapshotHref } = handle.props
    let { report, revisions, reviews, events } = detail

    return (
      <>
        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h2 mix={[sectionTitleStyle]}>Revisions &amp; Snapshots</h2>
            <span mix={[countPillStyle]}>{revisions.length}</span>
          </div>
          <div mix={[tableRegionStyle]}>
            <table mix={[dataTableStyle]}>
              <thead mix={[tableHeadStyle]}>
                <tr>
                  <th mix={[tableThStyle]}>Revision</th>
                  <th mix={[tableThStyle]}>Status</th>
                  <th mix={[tableThStyle]}>Amendment Reason</th>
                  <th mix={[tableThStyle]}>Submitted</th>
                  <th mix={[tableThStyle]}>Released</th>
                  <th mix={[tableThStyle]}>View</th>
                </tr>
              </thead>
              <tbody>
                {revisions.map((rev) => (
                  <tr key={rev.id} mix={[tableTrStyle]}>
                    <td mix={[tableTdStyle, monoTextStyle]}>Rev {rev.revisionNo}</td>
                    <td mix={[tableTdStyle]}>
                      <span mix={[badgeToneStyles[reportStatusTone(rev.status)]]}>{rev.status}</span>
                    </td>
                    <td mix={[tableTdStyle]}>
                      {rev.amendmentReasonCode
                        ? `${rev.amendmentReasonCode}${rev.amendmentReasonText ? ` — ${rev.amendmentReasonText}` : ''}`
                        : 'Initial'}
                    </td>
                    <td mix={[tableTdStyle]}>{rev.submittedAt ? rev.submittedAt.slice(0, 19).replace('T', ' ') : '—'}</td>
                    <td mix={[tableTdStyle]}>{rev.releasedAt ? rev.releasedAt.slice(0, 19).replace('T', ' ') : '—'}</td>
                    <td mix={[tableTdStyle]}>
                      {rev.revisionNo === report.revisionNo ? (
                        <a href={currentHref} mix={[compactSecondaryButtonStyle]}>Current</a>
                      ) : (
                        <a href={snapshotHref(rev.revisionNo)} mix={[compactSecondaryButtonStyle]}>
                          Inspect Snapshot
                        </a>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {report.contentHash ? (
            <p mix={[hashNoteStyle]}>
              Released SHA-256 Content Hash: <code mix={[monoTextStyle]}>{report.contentHash}</code>
            </p>
          ) : null}
        </section>

        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h2 mix={[sectionTitleStyle]}>Technical Reviews</h2>
            <span mix={[countPillStyle]}>{reviews.length}</span>
          </div>
          {reviews.length === 0 ? (
            <div mix={[emptyStateStyle]}>No technical reviews recorded yet.</div>
          ) : (
            <div mix={[tableRegionStyle]}>
              <table mix={[dataTableStyle]}>
                <thead mix={[tableHeadStyle]}>
                  <tr>
                    <th mix={[tableThStyle]}>Round</th>
                    <th mix={[tableThStyle]}>Decision</th>
                    <th mix={[tableThStyle]}>Reviewer</th>
                    <th mix={[tableThStyle]}>Reason / Notes</th>
                    <th mix={[tableThStyle]}>Date</th>
                  </tr>
                </thead>
                <tbody>
                  {reviews.map((rv) => (
                    <tr key={rv.id} mix={[tableTrStyle]}>
                      <td mix={[tableTdStyle, monoTextStyle]}>#{rv.roundNo}</td>
                      <td mix={[tableTdStyle]}><span mix={[badgeToneStyles.info]}>{rv.decision}</span></td>
                      <td mix={[tableTdStyle]}>{rv.reviewerName ?? rv.reviewerUserId}</td>
                      <td mix={[tableTdStyle]}>
                        <strong>{rv.reason}</strong>
                        {rv.notes ? <div mix={[metaTextStyle]}>{rv.notes}</div> : null}
                      </td>
                      <td mix={[tableTdStyle]}>{rv.reviewedAt.slice(0, 19).replace('T', ' ')}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>

        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h2 mix={[sectionTitleStyle]}>Workflow Event Timeline</h2>
            <span mix={[countPillStyle]}>{events.length}</span>
          </div>
          {events.length === 0 ? (
            <div mix={[emptyStateStyle]}>No workflow events recorded yet.</div>
          ) : (
            <div mix={[tableRegionStyle]}>
              <table mix={[dataTableStyle]}>
                <thead mix={[tableHeadStyle]}>
                  <tr>
                    <th mix={[tableThStyle]}>Time</th>
                    <th mix={[tableThStyle]}>Event</th>
                    <th mix={[tableThStyle]}>Transition</th>
                    <th mix={[tableThStyle]}>Actor</th>
                    <th mix={[tableThStyle]}>Reason / Notes</th>
                  </tr>
                </thead>
                <tbody>
                  {events.map((ev) => (
                    <tr key={ev.id} mix={[tableTrStyle]}>
                      <td mix={[tableTdStyle, monoTextStyle]}>{ev.occurredAt.slice(0, 19).replace('T', ' ')}</td>
                      <td mix={[tableTdStyle]}><strong>{ev.eventType}</strong></td>
                      <td mix={[tableTdStyle]}>{ev.fromStatus ?? '∅'} &rarr; {ev.toStatus}</td>
                      <td mix={[tableTdStyle]}>{ev.actorName ?? ev.actorId}</td>
                      <td mix={[tableTdStyle]}>
                        {ev.reason ?? '—'}
                        {ev.notes ? <div mix={[metaTextStyle]}>{ev.notes}</div> : null}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>
      </>
    )
  }
}

const CLASS_STATUS_OPTIONS = [
  { value: 'maintained', label: 'Class Maintained' },
  { value: 'maintained_with_conditions', label: 'Class Maintained Subject to Conditions of Class' },
  { value: 'suspended', label: 'Class Suspended' },
  { value: 'withdrawn', label: 'Class Withdrawn' },
  { value: 'not_applicable', label: 'Not Applicable (Statutory / Non-Class)' },
] as const

const MASTER_RANK_OPTIONS = [
  'Master',
  'Chief Engineer',
  'Chief Officer',
  "Owner's Representative",
  'Superintendent',
] as const

function classStatusLabel(code: string | null | undefined): string {
  return CLASS_STATUS_OPTIONS.find((o) => o.value === code)?.label ?? 'Class Maintained'
}

function statementStatusTone(status: string): keyof typeof badgeToneStyles {
  if (status === 'acknowledged') return 'success'
  if (status === 'superseded') return 'neutral'
  return 'info'
}

function statementStatusLabel(status: string): string {
  if (status === 'acknowledged') return 'Master Acknowledged'
  if (status === 'superseded') return 'Superseded'
  return 'Issued Onboard'
}

export interface OnboardStatementPanelProps {
  csrf: string
  reportId: string
  content: JobReportContent
  isEditable: boolean
  attendanceCount: number
  statementHref: string
  heading?: string
  returnTo?: string
  detail?: JobReportDetailPayload
  userId?: string
  role?: string
  defaultIssuedPlace?: string | null
  jobDocuments?: Array<{ id: string; title: string }>
  attachDocsHref?: string
  approvalSectionHref?: string
}

export function OnboardStatementPanel(handle: Handle<OnboardStatementPanelProps>) {
  return () => {
    let {
      csrf,
      reportId,
      content,
      attendanceCount,
      statementHref,
      heading = 'Onboard Survey Statement',
      returnTo,
      detail,
      userId,
      role,
      defaultIssuedPlace,
      jobDocuments = [],
      attachDocsHref,
      approvalSectionHref,
    } = handle.props

    let report = detail?.report ?? null
    let job = detail?.job ?? null
    let completeness = detail?.completeness ?? null
    let statements = detail?.statements ?? []
    let activeStatement = statements.find((st) => st.status !== 'superseded') ?? null

    let effectiveContent: JobReportContent = activeStatement?.contentSnapshot ?? content
    let publicFindings = effectiveContent.publicFindings ?? effectiveContent.findings.filter((f) => !f.isPrivate)
    let privateCount = effectiveContent.findings.length - publicFindings.length
    let activeCerts = effectiveContent.certificateLines.filter((c) => (c.lineStatus ?? 'active') === 'active')
    let retroReqs = effectiveContent.retroactiveRequirements ?? []

    let isDraft = report ? report.status === 'draft' : true
    let isOnboardApproved = report?.status === 'onboard_approved'
    let isLeadOrManager = Boolean(
      (userId && job?.leadUserId && userId === job.leadUserId) || role === 'int_manager',
    )
    let isAuthor = Boolean(isLeadOrManager || (userId && report?.preparedBy && userId === report.preparedBy))
    let canIssueStatement = Boolean(report && isDraft && isAuthor)
    let canAcknowledge = Boolean(
      activeStatement &&
        role &&
        ['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager'].includes(role),
    )
    let canReissue = Boolean(report && isOnboardApproved && isLeadOrManager)

    let hasOpenCoc = publicFindings.some(
      (f) => (f.findingType ?? '').toUpperCase() === 'C' && (f.status ?? 'A').toUpperCase() !== 'C',
    )
    let defaultClassStatus = hasOpenCoc ? 'maintained_with_conditions' : 'maintained'
    let resolvedPlace = defaultIssuedPlace ?? job?.location ?? ''
    let activeStatementHref = activeStatement
      ? `${statementHref}${statementHref.includes('?') ? '&' : '?'}statement=${encodeURIComponent(activeStatement.id)}`
      : statementHref
    let statementPdfHref = statementHref.includes('format=statement')
      ? statementHref.replace('format=statement', 'format=statement_pdf')
      : `${statementHref}${statementHref.includes('?') ? '&' : '?'}format=statement_pdf`
    let activeStatementPdfHref = activeStatement
      ? `${statementPdfHref}${statementPdfHref.includes('?') ? '&' : '?'}statement=${encodeURIComponent(activeStatement.id)}`
      : statementPdfHref

    return (
      <>
        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <div>
              <h2 mix={[sectionTitleStyle]}>{heading}</h2>
              <p mix={[metaTextStyle]}>
                Issuing the Onboard Survey Statement completes <strong>Stage 1 Onboard Approval</strong>: it locks survey actions, active certificates, public findings, and before-approval checklists into an immutable sealed baseline for the Master &amp; Port State Control while keeping Stage 2 post-attendance reporting open.
              </p>
            </div>
            <div mix={[actionGroupStyle]}>
              <a
                href={activeStatementPdfHref}
                target="_blank"
                rel="noopener noreferrer"
                mix={[activeStatement ? primaryLinkButtonStyle : secondaryLinkButtonStyle]}
              >
                {activeStatement ? 'Download Official Statement (PDF)' : 'Preview Draft Statement (PDF)'}
              </a>
              <a
                href={activeStatementHref}
                target="_blank"
                rel="noopener noreferrer"
                mix={[secondaryLinkButtonStyle]}
              >
                {activeStatement ? 'View HTML' : 'Preview Draft Statement (Watermarked)'}
              </a>
              {isOnboardApproved && approvalSectionHref ? (
                <a href={approvalSectionHref} mix={[secondaryLinkButtonStyle]}>
                  Stage 2: Review &amp; Release →
                </a>
              ) : null}
            </div>
          </div>

          <div mix={[kpiGridStyle]}>
            <div mix={[kpiCardStyle]}>
              <p mix={[kpiLabelStyle]}>Statement Status</p>
              <p mix={[kpiValueStyle]}>
                {activeStatement ? (
                  <span mix={[badgeToneStyles[statementStatusTone(activeStatement.status)]]}>
                    {statementStatusLabel(activeStatement.status)}
                  </span>
                ) : (
                  <span mix={[badgeToneStyles.warn]}>Draft — Not Issued</span>
                )}
              </p>
            </div>
            <div mix={[kpiCardStyle]}>
              <p mix={[kpiLabelStyle]}>Surveys Attended</p>
              <p mix={[kpiValueStyle]}>{effectiveContent.surveyLines.length}</p>
            </div>
            <div mix={[kpiCardStyle]}>
              <p mix={[kpiLabelStyle]}>Public Findings / CoCs</p>
              <p mix={[kpiValueStyle]}>{publicFindings.length}</p>
            </div>
            <div mix={[kpiCardStyle]}>
              <p mix={[kpiLabelStyle]}>Active Certificates</p>
              <p mix={[kpiValueStyle]}>{activeCerts.length}</p>
            </div>
            <div mix={[kpiCardStyle]}>
              <p mix={[kpiLabelStyle]}>Attendance Logs</p>
              <p mix={[kpiValueStyle]}>{attendanceCount}</p>
            </div>
          </div>

          {privateCount > 0 ? (
            <p mix={[metaTextStyle]}>
              Note: {privateCount} internal-only private finding{privateCount === 1 ? '' : 's'} will be automatically excluded from the onboard statement handed to the Master.
            </p>
          ) : null}
        </section>

        {/* Stage 1: Issue Onboard Statement & Grant Onboard Approval (Draft) */}
        {canIssueStatement && report ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h3 mix={[sectionTitleStyle]}>Stage 1 — Issue Onboard Survey Statement &amp; Grant Onboard Approval</h3>
              <span mix={[badgeToneStyles.info]}>v{report.rowVersion}</span>
            </div>

            {completeness && !completeness.isComplete && completeness.issues.length > 0 ? (
              <div mix={[gateWarnBoxStyle]}>
                <strong>Stage 1 Readiness Checks Pending ({completeness.issues.length})</strong>
                <ul mix={[gateWarnListStyle]}>
                  {completeness.issues.map((iss, idx) => (
                    <li key={`${iss.code}-${idx}`}>{iss.message}</li>
                  ))}
                </ul>
              </div>
            ) : (
              <div mix={[gateOkBoxStyle]}>
                Stage 1 readiness checks passed. Issuing the statement will automatically stamp and lock all survey lines, active certificate actions, public findings, and before-approval checklists.
              </div>
            )}

            <form
              method="post"
              action={routes.jobReports.onboardApprove.href({ reportId })}
              mix={[stackedFormStyle]}
            >
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="row_version" value={String(report.rowVersion)} />
              {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}

              <div mix={[formGridStyle]}>
                <div>
                  <label htmlFor="stmt-issued-place" mix={[labelStyle]}>
                    Port / Place of Issuance
                  </label>
                  <input
                    id="stmt-issued-place"
                    name="issued_place"
                    type="text"
                    defaultValue={resolvedPlace}
                    placeholder="e.g. CNSHA — Shanghai Waigaoqiao"
                    mix={[inputStyle]}
                  />
                </div>
                <div>
                  <label htmlFor="stmt-class-status" mix={[labelStyle]}>
                    Class Status Declaration *
                  </label>
                  <select
                    id="stmt-class-status"
                    name="class_status"
                    defaultValue={defaultClassStatus}
                    mix={[inputStyle]}
                  >
                    {CLASS_STATUS_OPTIONS.map((opt) => (
                      <option key={opt.value} value={opt.value}>
                        {opt.label}
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="stmt-master-name" mix={[labelStyle]}>
                    Master / Owner&apos;s Rep Name
                  </label>
                  <input
                    id="stmt-master-name"
                    name="master_name"
                    type="text"
                    placeholder="e.g. Capt. Zhang Wei"
                    mix={[inputStyle]}
                  />
                </div>
                <div>
                  <label htmlFor="stmt-master-rank" mix={[labelStyle]}>
                    Recipient Rank
                  </label>
                  <select id="stmt-master-rank" name="master_rank" defaultValue="Master" mix={[inputStyle]}>
                    {MASTER_RANK_OPTIONS.map((r) => (
                      <option key={r} value={r}>
                        {r}
                      </option>
                    ))}
                  </select>
                </div>
              </div>

              <div>
                <label htmlFor="stmt-approve-reason" mix={[labelStyle]}>
                  Onboard Approval &amp; Issuance Statement *
                </label>
                <input
                  id="stmt-approve-reason"
                  name="reason"
                  type="text"
                  required
                  defaultValue="Onboard survey completed; certificates and statement issued to Master"
                  mix={[inputStyle]}
                />
              </div>

              <div>
                <label htmlFor="stmt-remarks" mix={[labelStyle]}>
                  Attending Surveyor Remarks (Printed on Statement)
                </label>
                <textarea
                  id="stmt-remarks"
                  name="remarks"
                  rows={2}
                  placeholder="Optional operational notes or instructions for the Master / Port State Control..."
                  mix={[findingTextareaStyle]}
                />
              </div>

              <div mix={[actionGroupStyle]}>
                <button type="submit" mix={[primaryLinkButtonStyle]}>
                  Issue Onboard Statement &amp; Grant Onboard Approval (Stage 1)
                </button>
              </div>
            </form>
          </section>
        ) : null}

        {/* Active Issued Statement Metadata + Master Acknowledgment + Reissue */}
        {activeStatement ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <div>
                <h3 mix={[sectionTitleStyle]}>
                  Active Statement · <span mix={[monoTextStyle]}>{activeStatement.statementNo}</span>
                </h3>
                <p mix={[metaTextStyle]}>
                  {activeStatement.statementKind === 'revised'
                    ? `Revised Onboard Statement${activeStatement.supersedesStatementNo ? ` (supersedes ${activeStatement.supersedesStatementNo})` : ''}`
                    : 'Final Onboard Statement'}{' '}
                  · {classStatusLabel(activeStatement.classStatus)}
                  {activeStatement.issuedPlace ? ` · ${activeStatement.issuedPlace}` : ''}
                </p>
              </div>
              <span mix={[badgeToneStyles[statementStatusTone(activeStatement.status)]]}>
                {statementStatusLabel(activeStatement.status)}
              </span>
            </div>

            <div mix={[gateOkBoxStyle]}>
              Issued on <strong>{activeStatement.issuedAt.slice(0, 16).replace('T', ' ')} UTC</strong>
              {activeStatement.issuedByName ? ` by ${activeStatement.issuedByName}` : ''} · Onboard Seal:{' '}
              <span mix={[monoTextStyle]}>{activeStatement.contentHash.slice(0, 20)}…</span>
              {activeStatement.masterAcknowledgedAt ? (
                <div>
                  Acknowledged by <strong>{activeStatement.masterName}</strong> ({activeStatement.masterRank ?? 'Master'}) on{' '}
                  {activeStatement.masterAcknowledgedAt.slice(0, 16).replace('T', ' ')} UTC
                  {activeStatement.signedDocumentTitle ? ` · Signed copy: ${activeStatement.signedDocumentTitle}` : ''}
                </div>
              ) : null}
            </div>

            {activeStatement.remarks ? (
              <p mix={[metaTextStyle]}>
                <strong>Surveyor Remarks:</strong> {activeStatement.remarks}
              </p>
            ) : null}

            {canAcknowledge ? (
              <details open={activeStatement.status === 'issued'} mix={[disclosureStyle]}>
                <summary mix={[disclosureSummaryStyle]}>
                  {activeStatement.status === 'acknowledged'
                    ? 'Update Master Acknowledgment & Signed Copy'
                    : 'Record Master Acknowledgment & Attach Signed Copy'}
                </summary>
                <form
                  method="post"
                  action={routes.jobReports.statementAcknowledge.href({ reportId })}
                  mix={[stackedFormStyle]}
                >
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="statement_id" value={activeStatement.id} />
                  {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
                  <div mix={[formGridStyle]}>
                    <div>
                      <label htmlFor="ack-master-name" mix={[labelStyle]}>
                        Master / Owner&apos;s Rep Name *
                      </label>
                      <input
                        id="ack-master-name"
                        name="master_name"
                        type="text"
                        required
                        defaultValue={activeStatement.masterName ?? ''}
                        placeholder="Capt. Zhang Wei"
                        mix={[inputStyle]}
                      />
                    </div>
                    <div>
                      <label htmlFor="ack-master-rank" mix={[labelStyle]}>
                        Rank
                      </label>
                      <select
                        id="ack-master-rank"
                        name="master_rank"
                        defaultValue={activeStatement.masterRank ?? 'Master'}
                        mix={[inputStyle]}
                      >
                        {MASTER_RANK_OPTIONS.map((r) => (
                          <option key={r} value={r}>
                            {r}
                          </option>
                        ))}
                      </select>
                    </div>
                    <div>
                      <label htmlFor="ack-signed-doc" mix={[labelStyle]}>
                        Master-Countersigned PDF (Clean Job Document)
                      </label>
                      <select
                        id="ack-signed-doc"
                        name="signed_document_id"
                        defaultValue={activeStatement.signedDocumentId ?? ''}
                        mix={[inputStyle]}
                      >
                        <option value="">— No signed scan attached yet —</option>
                        {jobDocuments.map((d) => (
                          <option key={d.id} value={d.id}>
                            {d.title}
                          </option>
                        ))}
                      </select>
                      {attachDocsHref ? (
                        <div mix={[metaTextStyle]}>
                          Need to upload the scanned signed copy? <a href={attachDocsHref}>Upload in Attach Documents</a>.
                        </div>
                      ) : null}
                    </div>
                    <div>
                      <label htmlFor="ack-notes" mix={[labelStyle]}>
                        Acknowledgment Notes
                      </label>
                      <input
                        id="ack-notes"
                        name="notes"
                        type="text"
                        placeholder="Signed hard copy received onboard / vessel stamped"
                        mix={[inputStyle]}
                      />
                    </div>
                  </div>
                  <div mix={[actionGroupStyle]}>
                    <button type="submit" mix={[primaryLinkButtonStyle]}>
                      {activeStatement.status === 'acknowledged'
                        ? 'Update Acknowledgment'
                        : 'Record Master Acknowledgment'}
                    </button>
                  </div>
                </form>
              </details>
            ) : null}

            {canReissue ? (
              <details mix={[disclosureStyle]}>
                <summary mix={[disclosureSummaryStyle]}>
                  Issue Revised Onboard Statement (Supersedes {activeStatement.statementNo})
                </summary>
                <p mix={[metaTextStyle]}>
                  Use when an onboard-locked certificate has been withdrawn &amp; replaced or a controlled pre-release correction is required while the report is still in <strong>onboard_approved</strong> status. The prior statement is preserved as superseded.
                </p>
                <form
                  method="post"
                  action={routes.jobReports.statementReissue.href({ reportId })}
                  mix={[stackedFormStyle]}
                >
                  <input type="hidden" name="_csrf" value={csrf} />
                  {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
                  <div mix={[formGridStyle]}>
                    <div>
                      <label htmlFor="reissue-place" mix={[labelStyle]}>
                        Port / Place of Issuance
                      </label>
                      <input
                        id="reissue-place"
                        name="issued_place"
                        type="text"
                        defaultValue={activeStatement.issuedPlace ?? resolvedPlace}
                        mix={[inputStyle]}
                      />
                    </div>
                    <div>
                      <label htmlFor="reissue-class-status" mix={[labelStyle]}>
                        Class Status Declaration
                      </label>
                      <select
                        id="reissue-class-status"
                        name="class_status"
                        defaultValue={activeStatement.classStatus}
                        mix={[inputStyle]}
                      >
                        {CLASS_STATUS_OPTIONS.map((opt) => (
                          <option key={opt.value} value={opt.value}>
                            {opt.label}
                          </option>
                        ))}
                      </select>
                    </div>
                  </div>
                  <div>
                    <label htmlFor="reissue-reason" mix={[labelStyle]}>
                      Reason for Revised Statement *
                    </label>
                    <input
                      id="reissue-reason"
                      name="reason"
                      type="text"
                      required
                      placeholder="e.g. Withdrew and replaced interim certificate expiry date prior to HO submission"
                      mix={[inputStyle]}
                    />
                  </div>
                  <div>
                    <label htmlFor="reissue-remarks" mix={[labelStyle]}>
                      Updated Surveyor Remarks
                    </label>
                    <textarea
                      id="reissue-remarks"
                      name="remarks"
                      rows={2}
                      defaultValue={activeStatement.remarks ?? ''}
                      mix={[findingTextareaStyle]}
                    />
                  </div>
                  <div mix={[actionGroupStyle]}>
                    <button type="submit" mix={[compactSecondaryButtonStyle]}>
                      Issue Revised Statement &amp; Supersede {activeStatement.statementNo}
                    </button>
                  </div>
                </form>
              </details>
            ) : null}
          </section>
        ) : null}

        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h3 mix={[sectionTitleStyle]}>1. Survey / Audit Actions in Statement</h3>
            <span mix={[countPillStyle]}>{effectiveContent.surveyLines.length}</span>
          </div>
          {effectiveContent.surveyLines.length === 0 ? (
            <div mix={[emptyStateStyle]}>No survey lines recorded yet.</div>
          ) : (
            <div mix={[tableRegionStyle]}>
              <table mix={[dataTableStyle]}>
                <thead mix={[tableHeadStyle]}>
                  <tr>
                    <th mix={[tableThStyle]}>Description</th>
                    <th mix={[tableThStyle]}>Status</th>
                    <th mix={[tableThStyle]}>Next Due</th>
                    <th mix={[tableThStyle]}>Periodical Credit</th>
                  </tr>
                </thead>
                <tbody>
                  {effectiveContent.surveyLines.map((sl) => (
                    <tr key={sl.id} mix={[tableTrStyle]}>
                      <td mix={[tableTdStyle]}><strong>{sl.description ?? '—'}</strong></td>
                      <td mix={[tableTdStyle]}><span mix={[badgeToneStyles.info]}>{sl.executionStatus ?? 'pending'}</span></td>
                      <td mix={[tableTdStyle]}>{sl.dueDate ?? '—'}</td>
                      <td mix={[tableTdStyle]}>{sl.creditPeriodical ? 'Credited' : 'Not Credited'}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>

        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h3 mix={[sectionTitleStyle]}>2. Public Findings, Conditions of Class &amp; Deficiencies</h3>
            <span mix={[countPillStyle]}>{publicFindings.length}</span>
          </div>
          {publicFindings.length === 0 ? (
            <div mix={[emptyStateStyle]}>No public findings or conditions of class recorded.</div>
          ) : (
            <div mix={[tableRegionStyle]}>
              <table mix={[dataTableStyle]}>
                <thead mix={[tableHeadStyle]}>
                  <tr>
                    <th mix={[tableThStyle]}>Type</th>
                    <th mix={[tableThStyle]}>Subject</th>
                    <th mix={[tableThStyle]}>Onboard Action</th>
                    <th mix={[tableThStyle]}>Due Date</th>
                    <th mix={[tableThStyle]}>Onboard Baseline Status</th>
                  </tr>
                </thead>
                <tbody>
                  {publicFindings.map((f) => {
                    let isCleared = (f.status ?? 'A').toUpperCase() === 'C'
                    return (
                      <tr key={f.id} mix={[tableTrStyle]}>
                        <td mix={[tableTdStyle, monoTextStyle]}><strong>{f.findingType ?? '—'}</strong></td>
                        <td mix={[tableTdStyle]}>
                          <strong>{f.subject ?? '—'}</strong>
                          {f.body ? <div mix={[metaTextStyle]}>{f.body}</div> : null}
                        </td>
                        <td mix={[tableTdStyle]}>
                          <span mix={[badgeToneStyles[isCleared ? 'success' : 'warn']]}>
                            {isCleared ? 'Cleared Onboard' : 'Imposed / Open'}
                          </span>
                        </td>
                        <td mix={[tableTdStyle]}>{f.postponedDueDate ?? f.dueDate ?? '—'}</td>
                        <td mix={[tableTdStyle]}>
                          {f.issuedOnboardAt ? (
                            <span mix={[badgeToneStyles.success]}>
                              Locked {f.issuedOnboardAt.slice(0, 16).replace('T', ' ')}
                            </span>
                          ) : (
                            <span mix={[badgeToneStyles.neutral]}>Included on Stage 1 Issuance</span>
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

        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h3 mix={[sectionTitleStyle]}>3. Certificate Actions Issued / Endorsed Onboard</h3>
            <span mix={[countPillStyle]}>{activeCerts.length}</span>
          </div>
          {activeCerts.length === 0 ? (
            <div mix={[emptyStateStyle]}>No active certificate actions staged.</div>
          ) : (
            <div mix={[tableRegionStyle]}>
              <table mix={[dataTableStyle]}>
                <thead mix={[tableHeadStyle]}>
                  <tr>
                    <th mix={[tableThStyle]}>No.</th>
                    <th mix={[tableThStyle]}>Action / Endorsement</th>
                    <th mix={[tableThStyle]}>Certificate</th>
                    <th mix={[tableThStyle]}>Expiry</th>
                    <th mix={[tableThStyle]}>Onboard Baseline Status</th>
                  </tr>
                </thead>
                <tbody>
                  {activeCerts.map((cl) => (
                    <tr key={cl.id} mix={[tableTrStyle]}>
                      <td mix={[tableTdStyle, monoTextStyle]}>#{cl.certificateNo}</td>
                      <td mix={[tableTdStyle]}>
                        <span mix={[badgeToneStyles.info]}>{cl.actionCode}</span>
                        {cl.endorsementKind ? <div mix={[metaTextStyle]}>{cl.endorsementKind}</div> : null}
                      </td>
                      <td mix={[tableTdStyle]}>
                        <strong>{cl.certCode}</strong>
                        {cl.description ? <div mix={[metaTextStyle]}>{cl.description}</div> : null}
                      </td>
                      <td mix={[tableTdStyle]}>{cl.expiryDate ?? '—'}</td>
                      <td mix={[tableTdStyle]}>
                        {cl.issuedOnboardAt ? (
                          <span mix={[badgeToneStyles.success]}>
                            Locked {cl.issuedOnboardAt.slice(0, 16).replace('T', ' ')}
                          </span>
                        ) : (
                          <span mix={[badgeToneStyles.neutral]}>Included on Stage 1 Issuance</span>
                        )}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>

        {retroReqs.length > 0 ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h3 mix={[sectionTitleStyle]}>4. Applicable Retroactive Requirements</h3>
              <span mix={[countPillStyle]}>{retroReqs.length}</span>
            </div>
            <div mix={[tableRegionStyle]}>
              <table mix={[dataTableStyle]}>
                <thead mix={[tableHeadStyle]}>
                  <tr>
                    <th mix={[tableThStyle]}>Code</th>
                    <th mix={[tableThStyle]}>Requirement</th>
                    <th mix={[tableThStyle]}>Authority / Reference</th>
                    <th mix={[tableThStyle]}>Status</th>
                    <th mix={[tableThStyle]}>Due Date</th>
                  </tr>
                </thead>
                <tbody>
                  {retroReqs.map((rr) => (
                    <tr key={rr.id} mix={[tableTrStyle]}>
                      <td mix={[tableTdStyle, monoTextStyle]}><strong>{rr.requirementCode}</strong></td>
                      <td mix={[tableTdStyle]}>{rr.subject}</td>
                      <td mix={[tableTdStyle]}>
                        {rr.sourceAuthority} · <span mix={[monoTextStyle]}>{rr.regulatoryReference}</span>
                      </td>
                      <td mix={[tableTdStyle]}>
                        <span mix={[badgeToneStyles[rr.closedAt ? 'success' : 'warn']]}>
                          {rr.closedAt ? `Closed ${rr.closedAt.slice(0, 10)}` : rr.applicabilityStatus}
                        </span>
                      </td>
                      <td mix={[tableTdStyle]}>{rr.computedDueDate ?? '—'}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </section>
        ) : null}

        {statements.length > 0 ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h3 mix={[sectionTitleStyle]}>Statement Issuance History</h3>
              <span mix={[countPillStyle]}>{statements.length}</span>
            </div>
            <div mix={[tableRegionStyle]}>
              <table mix={[dataTableStyle]}>
                <thead mix={[tableHeadStyle]}>
                  <tr>
                    <th mix={[tableThStyle]}>Statement No.</th>
                    <th mix={[tableThStyle]}>Kind</th>
                    <th mix={[tableThStyle]}>Status</th>
                    <th mix={[tableThStyle]}>Class Status</th>
                    <th mix={[tableThStyle]}>Issued</th>
                    <th mix={[tableThStyle]}>Acknowledgment</th>
                    <th mix={[tableThStyle]}>Document</th>
                  </tr>
                </thead>
                <tbody>
                  {statements.map((st) => {
                    let rowHref = `${statementHref}${statementHref.includes('?') ? '&' : '?'}statement=${encodeURIComponent(st.id)}`
                    let rowPdfHref = `${statementPdfHref}${statementPdfHref.includes('?') ? '&' : '?'}statement=${encodeURIComponent(st.id)}`
                    return (
                      <tr key={st.id} mix={[tableTrStyle]}>
                        <td mix={[tableTdStyle, monoTextStyle]}><strong>{st.statementNo}</strong></td>
                        <td mix={[tableTdStyle]}>{st.statementKind === 'revised' ? 'Revised' : 'Final Onboard'}</td>
                        <td mix={[tableTdStyle]}>
                          <span mix={[badgeToneStyles[statementStatusTone(st.status)]]}>
                            {statementStatusLabel(st.status)}
                          </span>
                        </td>
                        <td mix={[tableTdStyle]}>{classStatusLabel(st.classStatus)}</td>
                        <td mix={[tableTdStyle]}>
                          {st.issuedAt.slice(0, 16).replace('T', ' ')}
                          {st.issuedByName ? <div mix={[metaTextStyle]}>{st.issuedByName}</div> : null}
                        </td>
                        <td mix={[tableTdStyle]}>
                          {st.masterAcknowledgedAt ? (
                            <>
                              <strong>{st.masterName}</strong>
                              <div mix={[metaTextStyle]}>
                                {st.masterRank ?? 'Master'} · {st.masterAcknowledgedAt.slice(0, 10)}
                              </div>
                            </>
                          ) : (
                            <span mix={[metaTextStyle]}>Pending</span>
                          )}
                        </td>
                        <td mix={[tableTdStyle]}>
                          <div mix={[actionGroupStyle]}>
                            <a href={rowPdfHref} target="_blank" rel="noopener noreferrer" mix={[compactSecondaryButtonStyle]}>
                              PDF
                            </a>
                            <a href={rowHref} target="_blank" rel="noopener noreferrer" mix={[compactSecondaryButtonStyle]}>
                              HTML
                            </a>
                          </div>
                        </td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          </section>
        ) : null}
      </>
    )
  }
}
