import { formatDate as formatDateCell } from '../../../lib/format/date.ts'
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
import { UtcOffsetInput } from '../../public/utc-offset-input.tsx'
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

import {
  gridStyle,
  formRowStyle,
  stackedFormStyle,
  fieldStyle,
  labelStyle,
  inputStyle,
  preStyle,
  listStyle,
  listItemStyle,
  triageNotesBoxStyle,
  surveyLineRowStyle,
  mutedTextStyle,
  inlineFormStyle,
  sectionSubHeadingStyle,
  dividerBlockStyle,
  notationBoxStyle,
  approvalGridStyle,
  descriptionRowStyle,
  descriptionLabelStyle,
  descriptionValueWrapStyle,
  editableMetaItemStyle,
  formatCandidateOption,
  jobStatusTone,
  computeDurationHours,
  isAuditStream,
  type JobDetailDerivedContext,
  type JobDetailPageProps,
} from './detail-shared.ts'

const scopeTableStyle = css({
  width: '100%',
  tableLayout: 'fixed',
  borderCollapse: 'separate',
  borderSpacing: 0,
  textAlign: 'left',
  fontSize: '0.86rem',
  fontVariantNumeric: 'tabular-nums',
})

const scopeThStyle = css({
  padding: '0.55rem 0.6rem',
  fontSize: '0.74rem',
  textTransform: 'uppercase',
  letterSpacing: '0.03em',
  color: 'var(--muted)',
  fontWeight: 700,
  borderBottom: '1px solid var(--line)',
  whiteSpace: 'normal',
  lineHeight: 1.25,
})

const scopeTdStyle = css({
  padding: '0.6rem 0.6rem',
  verticalAlign: 'top',
  borderBottom: '1px solid var(--line)',
  overflowWrap: 'anywhere',
  '& select, & input[type="date"], & input[type="text"]': {
    maxWidth: '100%',
    minWidth: 0,
    boxSizing: 'border-box',
  },
  '& form': {
    maxWidth: '100%',
  },
})

const scopeTdBoldStyle = css({
  padding: '0.6rem 0.6rem',
  verticalAlign: 'top',
  fontWeight: 600,
  borderBottom: '1px solid var(--line)',
  overflowWrap: 'anywhere',
})

const scopeBadgeRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.35rem',
  marginTop: '0.3rem',
})

const scopeColItemStyle = css({ width: '29%' })
const scopeColScheduleStyle = css({ width: '21%' })
const scopeColStatusStyle = css({ width: '10%' })
const scopeColCreditStyle = css({ width: '16%' })
const scopeColChecklistStyle = css({ width: '15%' })
const scopeColActionStyle = css({ width: '9%' })

const scopeColItemNoActionStyle = css({ width: '32%' })
const scopeColScheduleNoActionStyle = css({ width: '23%' })
const scopeColStatusNoActionStyle = css({ width: '11%' })
const scopeColCreditNoActionStyle = css({ width: '17%' })
const scopeColChecklistNoActionStyle = css({ width: '17%' })

const scheduleActionSelectStyle = css({
  maxWidth: '14rem',
  minWidth: 0,
  width: 'auto',
  boxSizing: 'border-box',
})

export function JobScopeSection(
  handle: Handle<{ pageProps: JobDetailPageProps; ctx: JobDetailDerivedContext }>,
) {
  return () => {
    let { pageProps, ctx } = handle.props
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
    } = pageProps
    let {
      stream,
      baseHref,
      sectionHref,
      canAssign,
      canStart,
      canSubmitReview,
      canReview,
      canSetParticipants,
      sourceRequestHref,
      report,
      viewingHistorical,
      historicalRev,
      reportContent,
      isReportEditable,
      canEditDescription,
      canEditScope,
      auditMode,
      catalogById,
      scopedAuditIdToLine,
      periodicalCandidates,
      unscheduledPeriodicalCatalog,
      nonPeriodicalCatalog,
      daysBeforeWindow,
      periodicalScopeCount,
      nonPeriodicalScopeCount,
      totalAttendedHours,
      billingByCurrency,
      leadCandidates,
      reviewerCandidates,
      renderLifecycleActionsCard,
      renderParticipantSetForm,
    } = ctx
    let isTocaOrCofJob = tocaCofScopeCodes.length > 0 || Boolean(classAdmission)
    return (
      <>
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

              {surveyLines.length === 0 ? (
                <div mix={[emptyStateStyle]}>
                  No survey lines in scope yet. Add periodical surveys from the vessel schedule or non-periodical surveys from the catalog below.
                </div>
              ) : (
                <div mix={[tableRegionStyle]}>
                  <table mix={[scopeTableStyle]}>
                    <colgroup>
                      <col mix={[canEditScope ? scopeColItemStyle : scopeColItemNoActionStyle]} />
                      <col mix={[canEditScope ? scopeColScheduleStyle : scopeColScheduleNoActionStyle]} />
                      <col mix={[canEditScope ? scopeColStatusStyle : scopeColStatusNoActionStyle]} />
                      <col mix={[canEditScope ? scopeColCreditStyle : scopeColCreditNoActionStyle]} />
                      <col mix={[canEditScope ? scopeColChecklistStyle : scopeColChecklistNoActionStyle]} />
                      {canEditScope ? <col mix={[scopeColActionStyle]} /> : null}
                    </colgroup>
                    <thead mix={[tableHeadStyle]}>
                      <tr>
                        <th mix={[scopeThStyle]}>Survey / Audit Item</th>
                        <th mix={[scopeThStyle]}>Schedule / Window</th>
                        <th mix={[scopeThStyle]}>Status</th>
                        <th mix={[scopeThStyle]}>Credit Periodical</th>
                        <th mix={[scopeThStyle]}>Checklists</th>
                        {canEditScope ? <th mix={[scopeThStyle]}>Actions</th> : null}
                      </tr>
                    </thead>
                    <tbody>
                      {surveyLines.map((sl) => {
                        let cat = sl.survey_catalog_id ? catalogById.get(sl.survey_catalog_id) : undefined
                        let isLinkedSchedule = Boolean(sl.survey_audit_id)
                        let isPeriodical = isLinkedSchedule || Boolean(cat?.is_periodical)
                        let isOutsideWindow = Boolean(sl.window_from && daysBeforeWindow(sl.window_from) !== null)
                        return (
                          <tr key={sl.id} mix={[tableTrStyle]}>
                            <td mix={[scopeTdBoldStyle]}>
                              {sl.description || cat?.name || 'Unnamed survey item'}
                              {cat ? (
                                <div mix={[mutedTextStyle]}>
                                  <span mix={[monoTextStyle]}>{cat.code}</span>
                                  {cat.certificate_type_code ? ` · Cert: ${cat.certificate_type_code}` : ''}
                                </div>
                              ) : null}
                              <div mix={[scopeBadgeRowStyle]}>
                                <span mix={[isPeriodical ? badgeToneStyles.info : badgeToneStyles.neutral]}>
                                  {isPeriodical ? 'Periodical' : 'Non-Periodical'}
                                </span>
                                {sl.is_advance_survey ? (
                                  <span mix={[badgeToneStyles.warn]}>Advance (Early)</span>
                                ) : null}
                              </div>
                              {sl.advance_reason ? (
                                <div mix={[mutedTextStyle]}>Advance reason: {sl.advance_reason}</div>
                              ) : null}
                            </td>
                            <td mix={[scopeTdStyle]}>
                              {isLinkedSchedule ? (
                                <>
                                  <div>Due: {formatDateCell(sl.due_date)}</div>
                                  {sl.window_from || sl.window_to ? (
                                    <div mix={[mutedTextStyle]}>
                                      {formatDateCell(sl.window_from)} &rarr; {formatDateCell(sl.window_to)}
                                    </div>
                                  ) : null}
                                  {sl.amended_anniversary_date ? (
                                    <div mix={[mutedTextStyle]}>
                                      Amended Anniv.: <strong>{formatDateCell(sl.amended_anniversary_date)}</strong>
                                    </div>
                                  ) : null}
                                  {sl.postponement_date ? (
                                    <div mix={[mutedTextStyle]}>Postponed: {formatDateCell(sl.postponement_date)}</div>
                                  ) : null}
                                  {canEditScope && sl.is_advance_survey && sl.credit_periodical ? (
                                    <form method="post" action={routes.jobs.scopeUpsert.href({ id: job.id })} mix={[inlineFormStyle]}>
                                      <input type="hidden" name="_csrf" value={csrf} />
                                      <input type="hidden" name="survey_line_id" value={sl.id} />
                                      <input type="hidden" name="expected_row_version" value={String(sl.row_version)} />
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
                              ) : isPeriodical ? (
                                <span mix={[mutedTextStyle]}>Not on vessel schedule (Report Only)</span>
                              ) : (
                                <span mix={[mutedTextStyle]}>Occasional / Ad-hoc</span>
                              )}
                            </td>
                            <td mix={[scopeTdStyle]}>
                              <span mix={[sl.execution_status === 'partial' ? badgeToneStyles.warn : badgeToneStyles.info]}>
                                {sl.execution_status ?? 'scheduled'}
                              </span>
                            </td>
                            <td mix={[scopeTdStyle]}>
                              {isPeriodical ? (
                                canEditScope && !sl.posted_report_id ? (
                                  <>
                                    <form method="post" action={routes.jobs.scopeUpsert.href({ id: job.id })} mix={[inlineFormStyle]}>
                                      <input type="hidden" name="_csrf" value={csrf} />
                                      <input type="hidden" name="survey_line_id" value={sl.id} />
                                      <input type="hidden" name="expected_row_version" value={String(sl.row_version)} />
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
                                            ? isOutsideWindow || sl.is_advance_survey
                                              ? 'Yes (Advance)'
                                              : 'Yes'
                                            : sl.execution_status === 'partial'
                                              ? 'No (Part-Held)'
                                              : 'No (Report Only)'
                                        }
                                        ariaLabel={`Credit periodical survey for ${sl.description || cat?.name || 'survey line'}`}
                                        title={
                                          sl.credit_periodical
                                            ? 'Uncheck for Report Only — vessel periodical survey status will remain unchanged'
                                            : 'Check to credit this periodical survey on ship status at report release'
                                        }
                                      />
                                    </form>
                                    {sl.credit_periodical && isOutsideWindow ? (
                                      <div mix={[mutedTextStyle]}>
                                        Outside window &mdash; amends anniv. / cycle (SOLAS I/14(h)).
                                      </div>
                                    ) : null}
                                  </>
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
                                      ? isOutsideWindow || sl.is_advance_survey
                                        ? 'Yes (Advance)'
                                        : 'Yes'
                                      : sl.execution_status === 'partial'
                                        ? 'No (Part-Held)'
                                        : 'No (Report Only)'}
                                  </span>
                                )
                              ) : (
                                <span mix={[mutedTextStyle]}>N/A</span>
                              )}
                            </td>
                            <td mix={[scopeTdStyle]}>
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
                              <td mix={[scopeTdStyle]}>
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
                      Active periodical {auditMode ? 'audits' : 'surveys'} from the vessel&apos;s class &amp; statutory schedule. Overdue and in-window items are listed first. Choose whether to <strong>Credit on Ship Status</strong>, record as <strong>Part-Held (Commence Only)</strong>, or include as <strong>Report Only</strong> (e.g. during TOCA / COF without modifying the vessel schedule). Items before their window may also be credited in advance per IMO HSSC Res. A.1207(34) / SOLAS Reg. I/14(h).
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
                                          aria-label="Schedule Intent"
                                          defaultValue={isTocaOrCofJob ? 'report_only' : defaultAdvanceMode}
                                          mix={[inputStyle, scheduleActionSelectStyle]}
                                        >
                                          <option value="report_only">Report Only (Do Not Credit Schedule)</option>
                                          <option value="partial">Advance Commencement (Part-Held)</option>
                                          <option value="advance_complete">Advance Completion (Amend Anniv./Cycle)</option>
                                        </select>
                                        <input
                                          type="text"
                                          name="advance_reason"
                                          placeholder="Reason (optional)"
                                          mix={[inputStyle]}
                                        />
                                        <input type="hidden" name="return_to" value={sectionHref('scope')} />
                                        <button type="submit" mix={[compactSecondaryButtonStyle]}>+ Add to Scope</button>
                                      </>
                                    ) : (
                                      <>
                                        <input type="hidden" name="is_advance_survey" value="false" />
                                        <select
                                          name="advance_mode"
                                          aria-label="Schedule Intent"
                                          defaultValue={isTocaOrCofJob ? 'report_only' : 'credit'}
                                          mix={[inputStyle, scheduleActionSelectStyle]}
                                        >
                                          <option value="credit">Credit on Ship Status (In Window)</option>
                                          <option value="report_only">Report Only (Do Not Credit Schedule)</option>
                                          <option value="partial">Part-Held (Commence Only)</option>
                                        </select>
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
                      Add Unscheduled Periodical Survey (Report Only / New Schedule Item){' '}
                      <span mix={[countPillStyle]}>{unscheduledPeriodicalCatalog.length}</span>
                    </h2>
                    <p mix={[mutedTextStyle]}>
                      Add a periodical {auditMode ? 'audit' : 'survey'} from the master catalog that is not yet in this vessel&apos;s active schedule. Choose <strong>Report Only</strong> (e.g. TOCA / COF scope) to avoid creating a vessel schedule record, or choose <strong>Credit &amp; Establish Cycle</strong> / <strong>Part-Held</strong> to register and link a <code>fleet.survey_audit</code> record.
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
                      <label htmlFor="scope-unsched-per-mode" mix={[labelStyle]}>Schedule Intent</label>
                      <select
                        id="scope-unsched-per-mode"
                        name="advance_mode"
                        defaultValue={isTocaOrCofJob ? 'report_only' : 'advance_complete'}
                        mix={[inputStyle]}
                      >
                        <option value="report_only">Report Only (Do Not Add to Ship Status)</option>
                        <option value="advance_complete">Credit &amp; Establish Cycle (Advance / Initial)</option>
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

      </>
    )
  }
}
