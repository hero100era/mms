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

import { formGridStyle, stackedFormStyle, labelStyle, inputStyle, metaTextStyle, gateWarnListStyle, gateWarnBoxStyle, gateOkBoxStyle, disclosureStyle, disclosureSummaryStyle, findingTextareaStyle } from './shared.ts'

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

function formatContinuousActionLabel(action: string): string {
  switch (action) {
    case 'credit':
      return 'Credit'
    case 'postpone':
      return 'Postpone'
    case 'defer_with_coc':
      return 'Defer (CoC)'
    case 'not_examined':
      return 'Not Examined'
    default:
      return action
  }
}

function continuousActionTone(action: string): keyof typeof badgeToneStyles {
  switch (action) {
    case 'credit':
      return 'success'
    case 'postpone':
      return 'warn'
    case 'defer_with_coc':
      return 'danger'
    default:
      return 'neutral'
  }
}

function formatCreditMethodLabel(method: string | null | undefined): string {
  switch (method) {
    case 'surveyor_open_up':
      return 'Surveyor Open-Up'
    case 'surveyor_external_running':
      return 'External / Running Test'
    case 'ce_confirmatory':
      return 'CE Confirmatory'
    case 'pms_audit':
      return 'PMS Audit (UR Z20)'
    case 'checklist_auto':
      return 'Checklist Auto'
    default:
      return '—'
  }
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
    let continuousItems = (effectiveContent.continuousSurveyItems ?? []).filter(
      (item) => item.action !== 'not_examined',
    )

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
      : null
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
              <h2 mix={[sectionTitleStyle]}>
                {heading}{' '}
                {activeStatement ? (
                  <span mix={[badgeToneStyles[statementStatusTone(activeStatement.status)]]}>
                    {statementStatusLabel(activeStatement.status)}
                  </span>
                ) : (
                  <span mix={[badgeToneStyles.warn]}>Draft — Not Issued</span>
                )}
              </h2>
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
              {activeStatement && activeStatementHref ? (
                <a
                  href={activeStatementHref}
                  target="_blank"
                  rel="noopener noreferrer"
                  mix={[secondaryLinkButtonStyle]}
                >
                  View HTML
                </a>
              ) : null}
              {isOnboardApproved && approvalSectionHref ? (
                <a href={approvalSectionHref} mix={[secondaryLinkButtonStyle]}>
                  Stage 2: Review &amp; Release →
                </a>
              ) : null}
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

        {continuousItems.length > 0 ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h3 mix={[sectionTitleStyle]}>1B. Continuous Survey Items (CMS / CHS / Periodic)</h3>
              <span mix={[countPillStyle]}>{continuousItems.length}</span>
            </div>
            <div mix={[tableRegionStyle]}>
              <table mix={[dataTableStyle]}>
                <thead mix={[tableHeadStyle]}>
                  <tr>
                    <th mix={[tableThStyle]}>Equipment / Node</th>
                    <th mix={[tableThStyle]}>Scheme</th>
                    <th mix={[tableThStyle]}>Decision</th>
                    <th mix={[tableThStyle]}>Method / Dates</th>
                    <th mix={[tableThStyle]}>Remarks</th>
                  </tr>
                </thead>
                <tbody>
                  {continuousItems.map((item) => (
                    <tr key={item.id} mix={[tableTrStyle]}>
                      <td mix={[tableTdStyle]}>
                        <strong>
                          <span mix={[monoTextStyle]}>{item.nodeCode}</span> — {item.nodeName}
                        </strong>
                        <div mix={[metaTextStyle]}>
                          <span mix={[monoTextStyle]}>{item.surveyCatalogCode}</span> · {item.surveyCatalogName}
                        </div>
                      </td>
                      <td mix={[tableTdStyle]}>
                        <span mix={[badgeToneStyles.info]}>{item.scheme}</span>
                      </td>
                      <td mix={[tableTdStyle]}>
                        <span mix={[badgeToneStyles[continuousActionTone(item.action)]]}>
                          {formatContinuousActionLabel(item.action)}
                        </span>
                      </td>
                      <td mix={[tableTdStyle]}>
                        {item.action === 'credit' ? (
                          <>
                            <div>{formatCreditMethodLabel(item.creditMethod)}</div>
                            <div mix={[metaTextStyle]}>
                              Exam: {item.examinationDate ?? '—'}
                              {item.ceOverhaulDate ? ` · CE Overhaul: ${item.ceOverhaulDate}` : ''}
                            </div>
                          </>
                        ) : item.action === 'postpone' ? (
                          <>
                            <div>Postpone to {item.postponeTo ?? '—'}</div>
                            {item.postponementReason ? (
                              <div mix={[metaTextStyle]}>{item.postponementReason}</div>
                            ) : null}
                          </>
                        ) : item.action === 'defer_with_coc' ? (
                          <div>
                            {item.linkedFindingSubject ? `CoC: ${item.linkedFindingSubject}` : 'Deferred with CoC'}
                          </div>
                        ) : (
                          '—'
                        )}
                      </td>
                      <td mix={[tableTdStyle]}>{item.remarks ?? '—'}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </section>
        ) : null}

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
