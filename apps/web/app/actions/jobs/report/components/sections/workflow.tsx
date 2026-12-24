import { daysBetween } from '../../../../../lib/format/date.ts'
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
import type { CertificateFieldDef } from '../../../../../certificates/rml-template-binder.ts'

import { routes } from '../../../../../routes.ts'
import { ChecklistItemEditor } from '../../../../public/checklist-item-editor.tsx'
import { ChecklistParticularEditor } from '../../../../public/checklist-particular-editor.tsx'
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
} from '../../../../theme.ts'
import {
  railCardHeaderStyle,
  railCardHighlightStyle,
  railCardStyle,
  railCardTitleStyle,
  type WorkflowStep,
} from '../../../../components/two-column-workspace.tsx'
import type { JobReportContent, JobReportDetailPayload } from '../../types.ts'

import { stackedFormStyle, labelStyle, inputStyle, metaTextStyle, gateWarnListStyle, gateWarnBoxStyle, gateOkBoxStyle, fullWidthButtonStyle } from './shared.ts'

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
