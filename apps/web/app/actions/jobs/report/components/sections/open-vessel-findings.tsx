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

import { formGridStyle, labelStyle, inputStyle, metaTextStyle, subHeadingStyle, findingMetaRowStyle, findingFullRowFieldStyle, findingEditorCardStyle, findingEditorHeaderStyle, findingTextareaStyle, findingFieldBlockStyle, findingStatusMeta, findingActionMeta, isStatutoryOrMajorFinding, periodicalDueOptions, buildFindingsQueryHref } from './shared.ts'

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
