import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  CertificateTypeRow,
  ReportAmendmentReasonRow,
  ReportTemplateRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'

import { routes } from '../../../../routes.ts'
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

export function reportStatusTone(status: string): keyof typeof badgeToneStyles {
  if (status === 'released' || status === 'approved') return 'success'
  if (status === 'voided' || status === 'superseded') return 'danger'
  if (status === 'countersign_pending' || status === 'under_review') return 'warn'
  return 'info'
}

export function buildReportWorkflowSteps(detail: JobReportDetailPayload): WorkflowStep[] {
  let { report, job, completeness } = detail
  let status = report.status
  let order = ['draft', 'countersign_pending', 'under_review', 'approved', 'released']
  let idx = order.indexOf(status)
  let isTerminalBad = status === 'voided' || status === 'superseded'

  let stateFor = (stepIdx: number): WorkflowStep['state'] => {
    if (isTerminalBad) return stepIdx === 0 ? 'done' : 'blocked'
    if (idx > stepIdx) return 'done'
    if (idx === stepIdx) return 'active'
    return 'pending'
  }

  let steps: WorkflowStep[] = [
    {
      key: 'draft',
      label: 'Draft & Compile Report',
      detail: `Preparer: ${report.preparedByName ?? 'Lead'} · Rev ${report.revisionNo}`,
      state: stateFor(0),
    },
  ]

  if (completeness.countersignRequired || status === 'countersign_pending') {
    steps.push({
      key: 'countersign',
      label: 'Countersignature',
      detail: status === 'countersign_pending' ? 'Awaiting senior countersign' : 'Required by workflow policy',
      state: stateFor(1),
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
      label: 'Technical Review',
      detail: `Reviewer: ${job.reviewerUserName ?? 'Unassigned'}`,
      state: stateFor(2),
    },
    {
      key: 'approved',
      label: 'Approved for Release',
      detail: 'Reviewer sign-off complete',
      state: stateFor(3),
    },
    {
      key: 'released',
      label: 'Released & Posted',
      detail: report.releasedAt
        ? `Released ${report.releasedAt.slice(0, 10)}`
        : 'Posts lines, findings & certs to register',
      state: status === 'released' ? 'done' : stateFor(4),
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
    if (viewingHistorical || report.status === 'released' || report.status === 'voided') {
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
}

export function ReportWorkflowActionCard(handle: Handle<ReportWorkflowActionCardProps>) {
  return () => {
    let { csrf, userId, role, detail, amendmentReasons, viewingHistorical = false, returnTo } = handle.props
    let { report, job, completeness } = detail
    if (viewingHistorical) return null

    let isEditable = report.status === 'draft'
    let isReviewer = userId === job.reviewerUserId
    let isLeadOrManager = userId === job.leadUserId || role === 'int_manager'
    let canSubmit = isEditable && (isLeadOrManager || userId === report.preparedBy)
    let canCountersign = report.status === 'countersign_pending' && userId !== report.preparedBy
    let canReview = report.status === 'under_review' && isReviewer
    let canRelease = report.status === 'approved' && isReviewer
    let canAmend = report.status === 'released' && (isLeadOrManager || isReviewer)
    let canVoid =
      report.status !== 'voided' &&
      report.status !== 'superseded' &&
      (role === 'int_manager' || isReviewer)

    if (!canSubmit && !canCountersign && !canReview && !canRelease && !canAmend && !canVoid) {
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

    let voidReasons = amendmentReasons.filter((r) => r.allows_void)

    return (
      <section mix={[railCardHighlightStyle]}>
        <div mix={[railCardHeaderStyle]}>
          <h2 mix={[railCardTitleStyle]}>Workflow Actions</h2>
          <span mix={[monoTextStyle]}>v{report.rowVersion}</span>
        </div>

        {canSubmit ? (
          <form method="post" action={routes.jobReports.submit.href({ reportId: report.id })} mix={[stackedFormStyle]}>
            <input type="hidden" name="_csrf" value={csrf} />
            <input type="hidden" name="row_version" value={String(report.rowVersion)} />
            {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
            <div>
              <label htmlFor="submit-reason" mix={[labelStyle]}>Submission Reason *</label>
              <input
                id="submit-reason"
                name="reason"
                type="text"
                required
                defaultValue="Report complete and ready for review"
                mix={[inputStyle]}
              />
            </div>
            <button type="submit" mix={[primaryLinkButtonStyle, fullWidthButtonStyle]}>
              {completeness.countersignRequired ? 'Submit for Countersign' : 'Submit for Technical Review'}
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
              <button type="submit" name="decision" value="approve" mix={[primaryLinkButtonStyle]}>
                Approve Report
              </button>
              <button type="submit" name="decision" value="request_revision" mix={[secondaryLinkButtonStyle]}>
                Request Revision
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

        {canVoid ? (
          <details mix={[secondaryActionDividerStyle]}>
            <summary mix={[metaTextStyle]}>Void Report Revision</summary>
            <form method="post" action={routes.jobReports.void.href({ reportId: report.id })} mix={[stackedFormStyle]}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="row_version" value={String(report.rowVersion)} />
              {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
              <div>
                <label htmlFor="void-code" mix={[labelStyle]}>Void Reason</label>
                <select id="void-code" name="reason_code" required mix={[inputStyle]}>
                  {(voidReasons.length > 0 ? voidReasons : amendmentReasons).map((vr) => (
                    <option key={vr.code} value={vr.code}>{vr.name}</option>
                  ))}
                </select>
              </div>
              <div>
                <label htmlFor="void-text" mix={[labelStyle]}>Void Notes</label>
                <input id="void-text" name="reason_text" type="text" placeholder="Justification for voiding" mix={[inputStyle]} />
              </div>
              <button type="submit" mix={[compactDangerButtonStyle]}>
                Void Report
              </button>
            </form>
          </details>
        ) : null}
      </section>
    )
  }
}

export interface SurveyLinesPanelProps {
  csrf: string
  reportId: string
  content: JobReportContent
  isEditable: boolean
  surveyCatalog: SurveyAuditCatalogRow[]
  reportTemplates: ReportTemplateRow[]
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
      surveyCatalog,
      reportTemplates,
      heading = 'Survey / Audit Lines',
      returnTo,
      checklistsReturnTo,
    } = handle.props

    return (
      <section mix={[panelCardStyle]}>
        <div mix={[sectionHeaderRowStyle]}>
          <h2 mix={[sectionTitleStyle]}>{heading}</h2>
          <span mix={[countPillStyle]}>{content.surveyLines.length}</span>
        </div>

        {content.surveyLines.length === 0 ? (
          <div mix={[emptyStateStyle]}>No survey lines recorded on this job yet.</div>
        ) : (
          <div mix={[tableRegionStyle]}>
            <table mix={[dataTableStyle]}>
              <thead mix={[tableHeadStyle]}>
                <tr>
                  <th mix={[tableThStyle]}>Description</th>
                  <th mix={[tableThStyle]}>Status</th>
                  <th mix={[tableThStyle]}>Next Due</th>
                  <th mix={[tableThStyle]}>Window</th>
                  <th mix={[tableThStyle]}>Credit</th>
                  {isEditable ? <th mix={[tableThStyle]}>Actions</th> : null}
                </tr>
              </thead>
              <tbody>
                {content.surveyLines.map((sl) => (
                  <tr key={sl.id} mix={[tableTrStyle]}>
                    <td mix={[tableTdStyle]}><strong>{sl.description ?? '—'}</strong></td>
                    <td mix={[tableTdStyle]}><span mix={[badgeToneStyles.info]}>{sl.executionStatus ?? 'pending'}</span></td>
                    <td mix={[tableTdStyle]}>{sl.nextDueDate ?? '—'}</td>
                    <td mix={[tableTdStyle]}>
                      {sl.rangeFromDate || sl.rangeToDate
                        ? `${sl.rangeFromDate ?? '—'} → ${sl.rangeToDate ?? '—'}`
                        : '—'}
                    </td>
                    <td mix={[tableTdStyle]}>{sl.creditPeriodical ? 'Yes' : 'No'}</td>
                    {isEditable ? (
                      <td mix={[tableTdStyle]}>
                        <div mix={[inlineFormStyle]}>
                          <form method="post" action={routes.jobReports.surveyLineInit.href({ reportId })} mix={[inlineFormStyle]}>
                            <input type="hidden" name="_csrf" value={csrf} />
                            <input type="hidden" name="survey_line_id" value={sl.id} />
                            {checklistsReturnTo ? <input type="hidden" name="return_to" value={checklistsReturnTo} /> : null}
                            {reportTemplates.length > 0 ? (
                              <select name="report_template_code" mix={[compactSelectStyle]}>
                                <option value="">Auto template</option>
                                {reportTemplates
                                  .filter((rt) => rt.status === 'published')
                                  .map((rt) => (
                                    <option key={rt.code} value={rt.code}>{rt.code}</option>
                                  ))}
                              </select>
                            ) : null}
                            <button type="submit" mix={[compactSecondaryButtonStyle]}>Init Checklists</button>
                          </form>
                          <form method="post" action={routes.jobReports.surveyLineRemove.href({ reportId })}>
                            <input type="hidden" name="_csrf" value={csrf} />
                            <input type="hidden" name="survey_line_id" value={sl.id} />
                            {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
                            <button type="submit" mix={[compactDangerButtonStyle]}>Remove</button>
                          </form>
                        </div>
                      </td>
                    ) : null}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}

        {isEditable ? (
          <form method="post" action={routes.jobReports.surveyLineUpsert.href({ reportId })} mix={[addSectionFormStyle]}>
            <input type="hidden" name="_csrf" value={csrf} />
            {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
            <h3 mix={[subHeadingStyle]}>Add Line Item</h3>
            <div mix={[formGridStyle]}>
              <div>
                <label htmlFor="sl-cat" mix={[labelStyle]}>Catalog Item</label>
                <select id="sl-cat" name="survey_catalog_id" mix={[inputStyle]}>
                  <option value="">— Custom / Unlinked —</option>
                  {surveyCatalog.map((c) => (
                    <option key={c.id} value={String(c.id)}>{c.code} — {c.name}</option>
                  ))}
                </select>
              </div>
              <div>
                <label htmlFor="sl-desc" mix={[labelStyle]}>Description *</label>
                <input id="sl-desc" name="description" type="text" required placeholder="Annual Classification Survey" mix={[inputStyle]} />
              </div>
              <div>
                <label htmlFor="sl-status" mix={[labelStyle]}>Execution Status</label>
                <select id="sl-status" name="execution_status" mix={[inputStyle]}>
                  <option value="completed">Completed</option>
                  <option value="partial">Partial</option>
                  <option value="executing">Executing</option>
                  <option value="scheduled">Scheduled</option>
                  <option value="postponed">Postponed</option>
                </select>
              </div>
              <div>
                <label htmlFor="sl-due" mix={[labelStyle]}>Next Due Date</label>
                <input id="sl-due" name="next_due_date" type="date" mix={[inputStyle]} />
              </div>
            </div>
            <button type="submit" mix={[primaryLinkButtonStyle]}>Save Survey Line</button>
          </form>
        ) : null}
      </section>
    )
  }
}

export interface ChecklistsPanelProps {
  csrf: string
  reportId: string
  content: JobReportContent
  isEditable: boolean
  selectedNodeFilter: string | null
  nodeFilterHref: (nodeId: string | null) => string
  heading?: string
  returnTo?: string
}

export function ChecklistsPanel(handle: Handle<ChecklistsPanelProps>) {
  return () => {
    let {
      csrf,
      reportId,
      content,
      isEditable,
      selectedNodeFilter,
      nodeFilterHref,
      heading = 'Checklists & Breakdown Verification',
      returnTo,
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

    let filteredChecklists = selectedNodeFilter
      ? content.checklistEntries.filter((e) => e.shipBreakdownNodeId === selectedNodeFilter)
      : content.checklistEntries

    return (
      <section mix={[panelCardStyle]}>
        <div mix={[sectionHeaderRowStyle]}>
          <h2 mix={[sectionTitleStyle]}>{heading}</h2>
          <span mix={[countPillStyle]}>{filteredChecklists.length}</span>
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

        {isEditable && content.surveyLines.length > 0 && filteredChecklists.length > 0 ? (
          <div mix={[batchBarStyle]}>
            <span mix={[metaTextStyle]}>Quick-fill remaining blank checklist entries in current view:</span>
            <form method="post" action={routes.jobReports.checklistBatch.href({ reportId })} mix={[inlineFormStyle]}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="survey_line_id" value={content.surveyLines[0].id} />
              {selectedNodeFilter ? <input type="hidden" name="ship_breakdown_node_id" value={selectedNodeFilter} /> : null}
              {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
              <input type="hidden" name="result" value="X" />
              <button type="submit" mix={[compactSecondaryButtonStyle]}>
                Mark Unfilled Items Satisfactory (X)
              </button>
            </form>
          </div>
        ) : null}

        {filteredChecklists.length === 0 ? (
          <div mix={[emptyStateStyle]}>
            No checklist entries yet. Use &ldquo;Init Checklists&rdquo; on a Survey Line to generate breakdown-aware items.
          </div>
        ) : (
          <div mix={[tableRegionStyle]}>
            <table mix={[dataTableStyle]}>
              <thead mix={[tableHeadStyle]}>
                <tr>
                  <th mix={[tableThStyle]}>Section</th>
                  <th mix={[tableThStyle]}>Item</th>
                  <th mix={[tableThStyle]}>Breakdown Node</th>
                  <th mix={[tableThStyle]}>Result</th>
                </tr>
              </thead>
              <tbody>
                {filteredChecklists.map((ce) => (
                  <tr key={ce.id} mix={[tableTrStyle]}>
                    <td mix={[tableTdStyle]}>
                      <strong>{ce.sectionCode ?? '—'}</strong>
                      <div mix={[metaTextStyle]}>{ce.sectionTitle ?? ''}</div>
                    </td>
                    <td mix={[tableTdStyle]}>
                      <div><strong>{ce.itemCode ?? `#${ce.itemId ?? ce.id}`}</strong></div>
                      <div>{ce.itemContent ?? '—'}</div>
                    </td>
                    <td mix={[tableTdStyle]}>
                      {ce.breakdownNodeCode || ce.breakdownNodeName ? (
                        <span mix={[badgeToneStyles.info]}>
                          {ce.breakdownNodeCode} {ce.breakdownNodeName}
                        </span>
                      ) : (
                        '—'
                      )}
                    </td>
                    <td mix={[tableTdStyle]}>
                      {isEditable ? (
                        <form method="post" action={routes.jobReports.checklistUpsert.href({ reportId })} mix={[inlineFormStyle]}>
                          <input type="hidden" name="_csrf" value={csrf} />
                          <input type="hidden" name="entry_id" value={String(ce.id)} />
                          <input type="hidden" name="survey_line_id" value={ce.surveyLineId} />
                          {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
                          <select name="result" mix={[compactSelectStyle]}>
                            <option value="">—</option>
                            {['X', 'D', 'R', 'NA', 'NS', 'OS', 'PI', 'N'].map((code) => (
                              <option key={code} value={code} selected={ce.result === code}>{code}</option>
                            ))}
                          </select>
                          <button type="submit" mix={[compactSecondaryButtonStyle]}>Save</button>
                        </form>
                      ) : (
                        <span mix={[badgeToneStyles.neutral]}>{ce.result ?? '—'}</span>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    )
  }
}

export interface FindingsPanelProps {
  csrf: string
  reportId: string
  content: JobReportContent
  isEditable: boolean
  heading?: string
  returnTo?: string
}

export function FindingsPanel(handle: Handle<FindingsPanelProps>) {
  return () => {
    let {
      csrf,
      reportId,
      content,
      isEditable,
      heading = 'Findings, Conditions of Class & Deficiencies',
      returnTo,
    } = handle.props

    return (
      <section mix={[panelCardStyle]}>
        <div mix={[sectionHeaderRowStyle]}>
          <h2 mix={[sectionTitleStyle]}>{heading}</h2>
          <span mix={[countPillStyle]}>{content.findings.length}</span>
        </div>

        {content.findings.length === 0 ? (
          <div mix={[emptyStateStyle]}>No findings raised in this report.</div>
        ) : (
          <div mix={[tableRegionStyle]}>
            <table mix={[dataTableStyle]}>
              <thead mix={[tableHeadStyle]}>
                <tr>
                  <th mix={[tableThStyle]}>Type / Visibility</th>
                  <th mix={[tableThStyle]}>Subject &amp; Details</th>
                  <th mix={[tableThStyle]}>Status</th>
                  <th mix={[tableThStyle]}>Due Date</th>
                  <th mix={[tableThStyle]}>Issued Onboard</th>
                  {isEditable ? <th mix={[tableThStyle]}>Actions</th> : null}
                </tr>
              </thead>
              <tbody>
                {content.findings.map((f) => (
                  <tr key={f.id} mix={[tableTrStyle]}>
                    <td mix={[tableTdStyle]}>
                      <strong>{f.findingType ?? '—'}</strong>
                      {f.isPrivate ? <div><span mix={[badgeToneStyles.warn]}>Internal Only</span></div> : null}
                    </td>
                    <td mix={[tableTdStyle]}>
                      <strong>{f.subject ?? '—'}</strong>
                      {f.body ? <div mix={[metaTextStyle]}>{f.body}</div> : null}
                      {f.regulatoryReference ? <div mix={[monoTextStyle]}>{f.regulatoryReference}</div> : null}
                    </td>
                    <td mix={[tableTdStyle]}><span mix={[badgeToneStyles.info]}>{f.status ?? 'A'}</span></td>
                    <td mix={[tableTdStyle]}>{f.dueDate ?? '—'}</td>
                    <td mix={[tableTdStyle]}>{f.issuedOnboardAt ? f.issuedOnboardAt.slice(0, 10) : '—'}</td>
                    {isEditable ? (
                      <td mix={[tableTdStyle]}>
                        <form method="post" action={routes.jobReports.findingRemove.href({ reportId })}>
                          <input type="hidden" name="_csrf" value={csrf} />
                          <input type="hidden" name="finding_line_id" value={f.id} />
                          {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
                          <button type="submit" mix={[compactDangerButtonStyle]}>Remove</button>
                        </form>
                      </td>
                    ) : null}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}

        {isEditable ? (
          <form method="post" action={routes.jobReports.findingUpsert.href({ reportId })} mix={[addSectionFormStyle]}>
            <input type="hidden" name="_csrf" value={csrf} />
            {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
            <h3 mix={[subHeadingStyle]}>Add Finding / Condition of Class</h3>
            <div mix={[formGridStyle]}>
              <div>
                <label htmlFor="f-type" mix={[labelStyle]}>Finding Type</label>
                <select id="f-type" name="finding_type" mix={[inputStyle]}>
                  <option value="C">C — Class Condition</option>
                  <option value="S">S — Statutory Condition</option>
                  <option value="D">D — Deficiency</option>
                  <option value="N">N — Non-conformity</option>
                  <option value="O">O — Observation</option>
                  <option value="M">M — Memorandum</option>
                  <option value="R">R — Retroactive Requirement</option>
                </select>
              </div>
              <div>
                <label htmlFor="f-subject" mix={[labelStyle]}>Subject *</label>
                <input id="f-subject" name="subject" type="text" required placeholder="Hatch coaming wastage" mix={[inputStyle]} />
              </div>
              <div>
                <label htmlFor="f-due" mix={[labelStyle]}>Due Date</label>
                <input id="f-due" name="due_date" type="date" mix={[inputStyle]} />
              </div>
              <div>
                <label htmlFor="f-priv" mix={[labelStyle]}>Visibility</label>
                <select id="f-priv" name="is_private" mix={[inputStyle]}>
                  <option value="false">Public (Visible to Client on Release)</option>
                  <option value="true">Private (Internal Only)</option>
                </select>
              </div>
              <div>
                <label htmlFor="f-body" mix={[labelStyle]}>Description</label>
                <input id="f-body" name="body" type="text" placeholder="Detailed deficiency narrative" mix={[inputStyle]} />
              </div>
              <div>
                <label htmlFor="f-reg" mix={[labelStyle]}>Rule / Convention Ref</label>
                <input id="f-reg" name="regulatory_reference" type="text" placeholder="SOLAS Ch. II-1 / Reg. 3-2" mix={[inputStyle]} />
              </div>
              <div>
                <label htmlFor="f-onboard" mix={[labelStyle]}>Issued Onboard At</label>
                <input id="f-onboard" name="issued_onboard_at" type="datetime-local" mix={[inputStyle]} />
              </div>
            </div>
            <button type="submit" mix={[primaryLinkButtonStyle]}>Save Finding</button>
          </form>
        ) : null}
      </section>
    )
  }
}

export interface CertificatesPanelProps {
  csrf: string
  reportId: string
  content: JobReportContent
  isEditable: boolean
  certificateTypes: CertificateTypeRow[]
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
      certificateTypes,
      heading = 'Certificate Actions (Posted at Release)',
      returnTo,
    } = handle.props

    return (
      <section mix={[panelCardStyle]}>
        <div mix={[sectionHeaderRowStyle]}>
          <h2 mix={[sectionTitleStyle]}>{heading}</h2>
          <span mix={[countPillStyle]}>{content.certificateLines.length}</span>
        </div>

        {content.certificateLines.length === 0 ? (
          <div mix={[emptyStateStyle]}>No certificate actions staged on this report.</div>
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
                  <th mix={[tableThStyle]}>Issued Onboard</th>
                  {isEditable ? <th mix={[tableThStyle]}>Actions</th> : null}
                </tr>
              </thead>
              <tbody>
                {content.certificateLines.map((cl) => (
                  <tr key={cl.id} mix={[tableTrStyle]}>
                    <td mix={[tableTdStyle, monoTextStyle]}>#{cl.certificateNo}</td>
                    <td mix={[tableTdStyle]}><span mix={[badgeToneStyles.info]}>{cl.actionCode}</span></td>
                    <td mix={[tableTdStyle]}>
                      <strong>{cl.certCode}</strong>
                      {cl.description ? <div mix={[metaTextStyle]}>{cl.description}</div> : null}
                    </td>
                    <td mix={[tableTdStyle]}>{cl.validityType} / {cl.category}</td>
                    <td mix={[tableTdStyle]}>{cl.expiryDate ?? '—'} {cl.extendedDate ? `(Ext: ${cl.extendedDate})` : ''}</td>
                    <td mix={[tableTdStyle]}>{cl.issuedOnboardAt ? cl.issuedOnboardAt.slice(0, 10) : '—'}</td>
                    {isEditable ? (
                      <td mix={[tableTdStyle]}>
                        <form method="post" action={routes.jobReports.certificateRemove.href({ reportId })}>
                          <input type="hidden" name="_csrf" value={csrf} />
                          <input type="hidden" name="certificate_line_id" value={cl.id} />
                          {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
                          <button type="submit" mix={[compactDangerButtonStyle]}>Remove</button>
                        </form>
                      </td>
                    ) : null}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}

        {isEditable ? (
          <form method="post" action={routes.jobReports.certificateUpsert.href({ reportId })} mix={[addSectionFormStyle]}>
            <input type="hidden" name="_csrf" value={csrf} />
            {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
            <h3 mix={[subHeadingStyle]}>Stage Certificate Action</h3>
            <div mix={[formGridStyle]}>
              <div>
                <label htmlFor="c-action" mix={[labelStyle]}>Action *</label>
                <select id="c-action" name="action_code" mix={[inputStyle]}>
                  <option value="I">I — Issue</option>
                  <option value="EN">EN — Endorse</option>
                  <option value="EX">EX — Extend</option>
                  <option value="S">S — Suspend</option>
                  <option value="W">W — Withdraw</option>
                  <option value="RI">RI — Reissue</option>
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
                <select id="c-val" name="validity_type" mix={[inputStyle]}>
                  <option value="F">F — Full Term</option>
                  <option value="S">S — Short Term</option>
                  <option value="I">I — Interim</option>
                  <option value="C">C — Conditional</option>
                </select>
              </div>
              <div>
                <label htmlFor="c-cat" mix={[labelStyle]}>Category</label>
                <select id="c-cat" name="category" mix={[inputStyle]}>
                  <option value="IC">IC — International Certificates</option>
                  <option value="C">C — Conditional</option>
                  <option value="SoC">SoC — Statement of Compliance</option>
                </select>
              </div>
              <div>
                <label htmlFor="c-exp" mix={[labelStyle]}>Expiry Date</label>
                <input id="c-exp" name="expiry_date" type="date" mix={[inputStyle]} />
              </div>
              <div>
                <label htmlFor="c-desc" mix={[labelStyle]}>Description</label>
                <input id="c-desc" name="description" type="text" placeholder="Full-term certificate" mix={[inputStyle]} />
              </div>
              <div>
                <label htmlFor="c-onboard" mix={[labelStyle]}>Issued Onboard At</label>
                <input id="c-onboard" name="issued_onboard_at" type="datetime-local" mix={[inputStyle]} />
              </div>
            </div>
            <button type="submit" mix={[primaryLinkButtonStyle]}>Save Certificate Action</button>
          </form>
        ) : null}
      </section>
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

export interface OnboardStatementPanelProps {
  csrf: string
  reportId: string
  content: JobReportContent
  isEditable: boolean
  attendanceCount: number
  statementHref: string
  heading?: string
  returnTo?: string
}

export function OnboardStatementPanel(handle: Handle<OnboardStatementPanelProps>) {
  return () => {
    let {
      csrf,
      reportId,
      content,
      isEditable,
      attendanceCount,
      statementHref,
      heading = 'Onboard Survey Statement',
      returnTo,
    } = handle.props

    let publicFindings = content.publicFindings ?? content.findings.filter((f) => !f.isPrivate)
    let privateCount = content.findings.length - publicFindings.length
    let onboardFindingsCount = publicFindings.filter((f) => Boolean(f.issuedOnboardAt)).length
    let onboardCertsCount = content.certificateLines.filter((c) => Boolean(c.issuedOnboardAt)).length
    let nowIso = new Date().toISOString()

    return (
      <>
        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <div>
              <h2 mix={[sectionTitleStyle]}>{heading}</h2>
              <p mix={[metaTextStyle]}>
                Issued immediately upon completing onboard survey attendance as the signed onboard baseline (surveys attended, public findings/conditions issued onboard, and certificate actions). Official vessel register posting occurs at Head Office release.
              </p>
            </div>
            <a
              href={statementHref}
              target="_blank"
              rel="noopener noreferrer"
              mix={[primaryLinkButtonStyle]}
            >
              Generate / Print Onboard Statement (HTML)
            </a>
          </div>

          <div mix={[kpiGridStyle]}>
            <div mix={[kpiCardStyle]}>
              <p mix={[kpiLabelStyle]}>Surveys Attended</p>
              <p mix={[kpiValueStyle]}>{content.surveyLines.length}</p>
            </div>
            <div mix={[kpiCardStyle]}>
              <p mix={[kpiLabelStyle]}>Findings Issued Onboard</p>
              <p mix={[kpiValueStyle]}>{onboardFindingsCount} / {publicFindings.length}</p>
            </div>
            <div mix={[kpiCardStyle]}>
              <p mix={[kpiLabelStyle]}>Certificates Issued Onboard</p>
              <p mix={[kpiValueStyle]}>{onboardCertsCount} / {content.certificateLines.length}</p>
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

        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h3 mix={[sectionTitleStyle]}>1. Survey / Audit Actions in Statement</h3>
            <span mix={[countPillStyle]}>{content.surveyLines.length}</span>
          </div>
          {content.surveyLines.length === 0 ? (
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
                  {content.surveyLines.map((sl) => (
                    <tr key={sl.id} mix={[tableTrStyle]}>
                      <td mix={[tableTdStyle]}><strong>{sl.description ?? '—'}</strong></td>
                      <td mix={[tableTdStyle]}><span mix={[badgeToneStyles.info]}>{sl.executionStatus ?? 'pending'}</span></td>
                      <td mix={[tableTdStyle]}>{sl.nextDueDate ?? '—'}</td>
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
            <h3 mix={[sectionTitleStyle]}>2. Public Findings &amp; Conditions Issued Onboard</h3>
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
                    <th mix={[tableThStyle]}>Due Date</th>
                    <th mix={[tableThStyle]}>Onboard Baseline Status</th>
                    {isEditable ? <th mix={[tableThStyle]}>Action</th> : null}
                  </tr>
                </thead>
                <tbody>
                  {publicFindings.map((f) => (
                    <tr key={f.id} mix={[tableTrStyle]}>
                      <td mix={[tableTdStyle, monoTextStyle]}><strong>{f.findingType ?? '—'}</strong></td>
                      <td mix={[tableTdStyle]}>
                        <strong>{f.subject ?? '—'}</strong>
                        {f.body ? <div mix={[metaTextStyle]}>{f.body}</div> : null}
                      </td>
                      <td mix={[tableTdStyle]}>{f.dueDate ?? '—'}</td>
                      <td mix={[tableTdStyle]}>
                        {f.issuedOnboardAt ? (
                          <span mix={[badgeToneStyles.success]}>
                            Issued {f.issuedOnboardAt.slice(0, 16).replace('T', ' ')}
                          </span>
                        ) : (
                          <span mix={[badgeToneStyles.warn]}>Not Yet Stamped Onboard</span>
                        )}
                      </td>
                      {isEditable ? (
                        <td mix={[tableTdStyle]}>
                          <form method="post" action={routes.jobReports.findingUpsert.href({ reportId })}>
                            <input type="hidden" name="_csrf" value={csrf} />
                            <input type="hidden" name="finding_line_id" value={f.id} />
                            {f.findingCommentId ? <input type="hidden" name="finding_comment_id" value={f.findingCommentId} /> : null}
                            <input type="hidden" name="finding_type" value={f.findingType ?? 'C'} />
                            <input type="hidden" name="is_private" value="false" />
                            <input type="hidden" name="status" value={f.status ?? 'A'} />
                            <input type="hidden" name="subject" value={f.subject ?? 'Finding'} />
                            {f.body ? <input type="hidden" name="body" value={f.body} /> : null}
                            {f.dueDate ? <input type="hidden" name="due_date" value={f.dueDate} /> : null}
                            {f.regulatoryReference ? <input type="hidden" name="regulatory_reference" value={f.regulatoryReference} /> : null}
                            {f.shipBreakdownNodeId ? <input type="hidden" name="ship_breakdown_node_id" value={f.shipBreakdownNodeId} /> : null}
                            <input type="hidden" name="issued_onboard_at" value={f.issuedOnboardAt ? '' : nowIso} />
                            {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
                            <button type="submit" mix={[compactSecondaryButtonStyle]}>
                              {f.issuedOnboardAt ? 'Clear Stamp' : 'Stamp Issued Onboard'}
                            </button>
                          </form>
                        </td>
                      ) : null}
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>

        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h3 mix={[sectionTitleStyle]}>3. Certificate Actions Issued / Endorsed Onboard</h3>
            <span mix={[countPillStyle]}>{content.certificateLines.length}</span>
          </div>
          {content.certificateLines.length === 0 ? (
            <div mix={[emptyStateStyle]}>No certificate actions staged.</div>
          ) : (
            <div mix={[tableRegionStyle]}>
              <table mix={[dataTableStyle]}>
                <thead mix={[tableHeadStyle]}>
                  <tr>
                    <th mix={[tableThStyle]}>No.</th>
                    <th mix={[tableThStyle]}>Action</th>
                    <th mix={[tableThStyle]}>Certificate</th>
                    <th mix={[tableThStyle]}>Expiry</th>
                    <th mix={[tableThStyle]}>Onboard Baseline Status</th>
                    {isEditable ? <th mix={[tableThStyle]}>Action</th> : null}
                  </tr>
                </thead>
                <tbody>
                  {content.certificateLines.map((cl) => (
                    <tr key={cl.id} mix={[tableTrStyle]}>
                      <td mix={[tableTdStyle, monoTextStyle]}>#{cl.certificateNo}</td>
                      <td mix={[tableTdStyle]}><span mix={[badgeToneStyles.info]}>{cl.actionCode}</span></td>
                      <td mix={[tableTdStyle]}>
                        <strong>{cl.certCode}</strong>
                        {cl.description ? <div mix={[metaTextStyle]}>{cl.description}</div> : null}
                      </td>
                      <td mix={[tableTdStyle]}>{cl.expiryDate ?? '—'}</td>
                      <td mix={[tableTdStyle]}>
                        {cl.issuedOnboardAt ? (
                          <span mix={[badgeToneStyles.success]}>
                            Issued {cl.issuedOnboardAt.slice(0, 16).replace('T', ' ')}
                          </span>
                        ) : (
                          <span mix={[badgeToneStyles.warn]}>Not Yet Stamped Onboard</span>
                        )}
                      </td>
                      {isEditable ? (
                        <td mix={[tableTdStyle]}>
                          <form method="post" action={routes.jobReports.certificateUpsert.href({ reportId })}>
                            <input type="hidden" name="_csrf" value={csrf} />
                            <input type="hidden" name="certificate_line_id" value={cl.id} />
                            {cl.refCertificateId ? <input type="hidden" name="ref_certificate_id" value={cl.refCertificateId} /> : null}
                            <input type="hidden" name="action_code" value={cl.actionCode} />
                            <input type="hidden" name="cert_code" value={cl.certCode} />
                            <input type="hidden" name="validity_type" value={cl.validityType} />
                            <input type="hidden" name="category" value={cl.category} />
                            {cl.description ? <input type="hidden" name="description" value={cl.description} /> : null}
                            {cl.expiryDate ? <input type="hidden" name="expiry_date" value={cl.expiryDate} /> : null}
                            {cl.extendedDate ? <input type="hidden" name="extended_date" value={cl.extendedDate} /> : null}
                            <input type="hidden" name="issued_onboard_at" value={cl.issuedOnboardAt ? '' : nowIso} />
                            {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
                            <button type="submit" mix={[compactSecondaryButtonStyle]}>
                              {cl.issuedOnboardAt ? 'Clear Stamp' : 'Stamp Issued Onboard'}
                            </button>
                          </form>
                        </td>
                      ) : null}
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
