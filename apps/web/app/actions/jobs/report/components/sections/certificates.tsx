import { CertificateIssueForm } from '../../../../components/certificate-issue-form.tsx'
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

import { formGridStyle, stackedFormStyle, inlineFormStyle, labelStyle, inputStyle, metaTextStyle, addSectionFormStyle, subHeadingStyle, findingMetaRowStyle, findingFullRowFieldStyle, findingEditorCardStyle, findingEditorHeaderStyle } from './shared.ts'
import { certificateActionMeta, certificateValidityLabel, certificateInternalCategoryLabel, vesselCertificateExpiryMeta, formatEndorsementSlotLabel, addThreeMonthsIso, computeAvailableEndorsementSlots, endorsementProgressSummary, resolveAutoEndorsementSlot, hasAmendExpiryAdvanceSurvey } from './certificate-helpers.ts'
import { CertificateTemplateFieldsSection } from './certificate-template-fields.tsx'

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
                            {!cl.pdfSha256 && (isLocked || isPosted) && cl.lineStatus === 'active' ? (
                              <CertificateIssueForm
                                action={routes.jobReports.certificateIssue.href({ reportId, lineId: cl.id })}
                                csrf={csrf}
                                label={cl.utn ? 'Issuance incomplete – Retry e-Cert' : 'Issue e-Cert'}
                                returnTo={returnTo || `${routes.jobReports.detail.href({ reportId })}?tab=certificates`}
                              />
                            ) : null}
                            {cl.utn && cl.pdfSha256 ? (<>{' · '}<a href={routes.verify.lookup.href({ utn: cl.utn })} target="_blank" rel="noreferrer">{cl.utn}</a></>) : null}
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
                <input type="hidden" name="expected_row_version" value={String(editingCert.rowVersion ?? 1)} />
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
