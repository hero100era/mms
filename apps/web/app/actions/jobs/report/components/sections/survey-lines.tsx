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

import { formGridStyle, stackedFormStyle, inlineFormStyle, labelStyle, inputStyle, compactSelectStyle, metaTextStyle, subHeadingStyle, findingMetaRowStyle, findingFullRowFieldStyle, findingEditorCardStyle, findingEditorHeaderStyle, findingFieldBlockStyle } from './shared.ts'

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
              {editingLine.rowVersion != null ? (
                <input type="hidden" name="expected_row_version" value={String(editingLine.rowVersion)} />
              ) : null}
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
              <input type="hidden" name="expected_row_version" value={String(extendingLine.rowVersion)} />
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
