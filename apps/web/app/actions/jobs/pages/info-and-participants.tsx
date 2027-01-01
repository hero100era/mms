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
  QualMatrixRow,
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
import { StaffPicker } from '../../public/staff-picker.tsx'
import { assignableStaffToPickerOption } from '../../staff/lookup.ts'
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
  jobStatusTone,
  computeDurationHours,
  isAuditStream,
  type JobDetailDerivedContext,
  type JobDetailPageProps,
} from './detail-shared.ts'

export function JobInfoAndParticipantsSections(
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
    return (
      <>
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
                    <div><strong>Ship Type:</strong> {shipDetail.all_types_iacs && shipDetail.all_types_iacs.length > 1 ? shipDetail.all_types_iacs.join(' / ') : (shipDetail.type_iacs ?? shipDetail.type_mms ?? '—')}</div>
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
            {!reportDetail ? renderLifecycleActionsCard('job_info') : null}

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
                </div>

                {surveyLines.length > 0 ? (
                  <ul mix={[listStyle]}>
                    {surveyLines.map((sl) => (
                      <li key={sl.id} mix={[listItemStyle]}>
                        <div mix={[surveyLineRowStyle]}>
                          <div>
                            <strong>{sl.description || 'Unnamed survey/audit item'}</strong>{' '}
                            <span mix={[sl.survey_audit_id ? badgeToneStyles.info : badgeToneStyles.neutral]}>
                              {sl.survey_audit_id ? 'Periodical' : 'Non-Periodical'}
                            </span>
                          </div>
                          <span mix={[badgeToneStyles.info]}>{sl.execution_status ?? 'scheduled'}</span>
                        </div>
                        {sl.due_date || sl.window_from || sl.window_to ? (
                          <div mix={[mutedTextStyle]}>
                            {sl.due_date ? `Due: ${sl.due_date}` : ''}
                            {sl.window_from || sl.window_to
                              ? `${sl.due_date ? ' · ' : ''}Window: ${sl.window_from ?? '—'} to ${sl.window_to ?? '—'}`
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

            {job.ship_id && tocaCofScopeCodes.length > 0 ? (
              <TocaCofSummaryCard
                shipId={job.ship_id}
                scopeCodes={tocaCofScopeCodes}
                applicabilitySummary={applicabilitySummary}
                classAdmission={classAdmission}
              />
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
                <div mix={[descriptionRowStyle]}>
                  <strong mix={[descriptionLabelStyle]}>Job Description:</strong>
                  <div mix={[descriptionValueWrapStyle]}>
                    {canEditDescription ? (
                      <InlineSelectDialogEditor
                        dialogId={`job-description-${job.id}`}
                        action={routes.jobs.updateDescription.href({ id: job.id })}
                        csrf={csrf}
                        fieldName="description"
                        fieldLabel="Job Description"
                        inputType="text"
                        maxLength={200}
                        placeholder="Short summary of this job's main purpose (max 200 chars)"
                        currentValue={job.description}
                        currentDisplayName={job.description}
                        emptyLabel="Not set"
                        dialogTitle="Update Job Description"
                        defaultReason="Updated job description"
                        hiddenFields={{
                          row_version: String(job.row_version),
                          return_to: sectionHref('job_info'),
                        }}
                      />
                    ) : (
                      <span>{job.description || '—'}</span>
                    )}
                  </div>
                </div>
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
                <div mix={[editableMetaItemStyle]}>
                  <strong>Location / Port:</strong>
                  {canEditDescription ? (
                    <InlineSelectDialogEditor
                      dialogId={`job-location-${job.id}`}
                      action={routes.jobs.updateDates.href({ id: job.id })}
                      csrf={csrf}
                      fieldName="location"
                      fieldLabel="Location / Port"
                      inputType="text"
                      maxLength={100}
                      placeholder="e.g. Singapore"
                      currentValue={job.location}
                      currentDisplayName={job.location}
                      emptyLabel="Not set"
                      dialogTitle="Update Location / Port"
                      defaultReason="Updated job location"
                      hiddenFields={{
                        row_version: String(job.row_version),
                        return_to: sectionHref('job_info'),
                        commenced_date: job.commenced_date?.slice(0, 10) ?? '',
                        completed_date: job.completed_date?.slice(0, 10) ?? '',
                      }}
                    />
                  ) : (
                    <span>{job.location ?? '—'}</span>
                  )}
                </div>
                <div mix={[editableMetaItemStyle]}>
                  <strong>Start Date:</strong>
                  {canEditDescription ? (
                    <InlineSelectDialogEditor
                      dialogId={`job-commenced-date-${job.id}`}
                      action={routes.jobs.updateDates.href({ id: job.id })}
                      csrf={csrf}
                      fieldName="commenced_date"
                      fieldLabel="Start Date"
                      inputType="date"
                      currentValue={job.commenced_date?.slice(0, 10) ?? null}
                      currentDisplayName={job.commenced_date ? formatDateCell(job.commenced_date) : null}
                      emptyLabel="Not set"
                      dialogTitle="Update Start Date"
                      defaultReason="Updated job start date"
                      hiddenFields={{
                        row_version: String(job.row_version),
                        return_to: sectionHref('job_info'),
                        completed_date: job.completed_date?.slice(0, 10) ?? '',
                        location: job.location ?? '',
                      }}
                    />
                  ) : (
                    <span>{job.commenced_date ? formatDateCell(job.commenced_date) : '—'}</span>
                  )}
                </div>
                <div mix={[editableMetaItemStyle]}>
                  <strong>Completion Date:</strong>
                  {canEditDescription ? (
                    <InlineSelectDialogEditor
                      dialogId={`job-completed-date-${job.id}`}
                      action={routes.jobs.updateDates.href({ id: job.id })}
                      csrf={csrf}
                      fieldName="completed_date"
                      fieldLabel="Completion Date"
                      inputType="date"
                      currentValue={job.completed_date?.slice(0, 10) ?? null}
                      currentDisplayName={job.completed_date ? formatDateCell(job.completed_date) : null}
                      emptyLabel="Not set"
                      dialogTitle="Update Completion Date"
                      defaultReason="Updated job completion date"
                      hiddenFields={{
                        row_version: String(job.row_version),
                        return_to: sectionHref('job_info'),
                        commenced_date: job.commenced_date?.slice(0, 10) ?? '',
                        location: job.location ?? '',
                      }}
                    />
                  ) : (
                    <span>{job.completed_date ? formatDateCell(job.completed_date) : '—'}</span>
                  )}
                </div>
                {sourceRequestHref ? (
                  <div>
                    <strong>Originating Request:</strong>{' '}
                    <a href={sourceRequestHref}>
                      {job.survey_request_no ?? job.survey_request_id?.slice(0, 8)}
                    </a>
                  </div>
                ) : null}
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
                      let label = p.display_name ?? p.user_id.slice(0, 8)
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
                    <StaffPicker
                      id="p-assign-lead"
                      name="lead_user_id"
                      options={leadCandidates.map(assignableStaffToPickerOption)}
                      initialSelected={
                        (() => {
                          let found = leadCandidates.find((u) => u.id === job.lead_user_id)
                          return found ? assignableStaffToPickerOption(found) : null
                        })()
                      }
                      required
                      placeholder="Search qualified lead by name, office, or tier…"
                    />
                  </div>
                  <div mix={[fieldStyle]}>
                    <label htmlFor="p-assign-rev" mix={[labelStyle]}>Designated Reviewer *</label>
                    <StaffPicker
                      id="p-assign-rev"
                      name="reviewer_user_id"
                      options={reviewerCandidates.map(assignableStaffToPickerOption)}
                      initialSelected={
                        (() => {
                          let found = reviewerCandidates.find((u) => u.id === job.reviewer_user_id)
                          return found ? assignableStaffToPickerOption(found) : null
                        })()
                      }
                      required
                      placeholder="Search qualified reviewer by name, office, or tier…"
                    />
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

            {canSetParticipants
              ? renderParticipantSetForm({
                  idPrefix: 'pp',
                  heading: 'Add Survey Participant / Trainee / Field Monitor',
                  returnSection: 'participants',
                  defaultReason: 'Assigned for survey participation',
                  buttonLabel: 'Add Participant',
                })
              : null}
          </section>
        ) : null}

      </>
    )
  }
}
