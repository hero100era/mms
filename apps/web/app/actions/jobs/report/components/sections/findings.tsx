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

import { formGridStyle, labelStyle, inputStyle, metaTextStyle, addSectionFormStyle, subHeadingStyle, findingMetaRowStyle, findingFullRowFieldStyle, findingEditorCardStyle, findingEditorHeaderStyle, findingTextareaStyle, findingFieldBlockStyle, FINDING_TYPE_OPTIONS, findingTypeLabel, findingStatusMeta, findingActionMeta, isStatutoryOrMajorFinding, periodicalDueOptions, buildFindingsQueryHref } from './shared.ts'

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
              {editingFinding.rowVersion != null ? (
                <input type="hidden" name="expected_row_version" value={String(editingFinding.rowVersion)} />
              ) : null}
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
