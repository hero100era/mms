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
import { UtcOffsetInput } from '../../public/utc-offset-input.tsx'
import { AutoSubmitCheckbox } from '../../public/auto-submit-checkbox.tsx'
import { InlineSelectDialogEditor } from '../../public/inline-select-dialog-editor.tsx'
import { DocumentUploadWidget } from '../../public/document-upload-widget.tsx'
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
  compactActionLinkStyle,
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

export function JobExecutionAndConclusionSections(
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
      selectedStageFilter = 'all',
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
      applicabilityDecisions = [],
      flagCertMatrices = [],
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
        {activeSection === 'prep_docs' ? (
          <>
            <RequestDocumentsPanel
              versions={sourceRequestVersions}
              headingId="prep-request-docs-heading"
              emptyMessage="No preparation documents attached to the originating survey request."
            />
            {sourceRequest?.triage_notes ? (
              <section mix={[panelCardStyle]}>
                <h2 mix={[sectionTitleStyle]}>Triage &amp; Dispatch Notes</h2>
                <div mix={[triageNotesBoxStyle]}>{sourceRequest.triage_notes}</div>
              </section>
            ) : null}
          </>
        ) : null}

        {/* ── 2. PREPARATION: CONTINUOUS SURVEY ITEMS ── */}
        {activeSection === 'continuous_survey' ? (
          <ContinuousSurveyPanel
            csrf={csrf}
            baseHref={baseHref}
            shipId={job.ship_id}
            reportId={reportDetail?.report.id ?? null}
            isEditable={isReportEditable}
            attendanceDate={
              reportDetail?.report.lastAttendanceDate ??
              attendanceRecords[attendanceRecords.length - 1]?.attended_to ??
              null
            }
            shipHasEspNotation={Boolean(reportDetail?.job.shipHasEspNotation)}
            shipHasPmsNotation={Boolean(reportDetail?.job.shipHasPmsNotation)}
            registerItems={continuousSurveyItems}
            stagedItems={reportContent?.continuousSurveyItems ?? []}
            jobFindings={reportContent?.findings ?? []}
            jobDocuments={versions
              .filter((v) => v.scan_status === 'clean')
              .map((v) => ({ id: v.document_id, title: v.file_name }))}
            schemeFilter={csSchemeFilter}
            statusFilter={csStatusFilter}
            searchQuery={csSearchQuery}
            editLineId={editContinuousSurveyId}
          />
        ) : null}

        {/* ── 3. EXECUTION: CHECKLISTS ── */}
        {activeSection === 'checklists' && reportDetail && reportContent ? (
          <ChecklistsPanel
            csrf={csrf}
            reportId={reportDetail.report.id}
            content={reportContent}
            isEditable={isReportEditable}
            isOnboardApproved={reportDetail.report.status === 'onboard_approved'}
            selectedNodeFilter={selectedNodeFilter}
            selectedStageFilter={selectedStageFilter}
            showNotApplicable={showNotApplicableChecklists}
            toggleNotApplicableHref={
              `${baseHref}?section=checklists` +
              (selectedNodeFilter ? `&node=${selectedNodeFilter}` : '') +
              (selectedStageFilter !== 'all' ? `&stage=${selectedStageFilter}` : '') +
              (showNotApplicableChecklists ? '' : '&show_na=1')
            }
            nodeFilterHref={(nodeId) =>
              `${baseHref}?section=checklists` +
              (nodeId ? `&node=${nodeId}` : '') +
              (selectedStageFilter !== 'all' ? `&stage=${selectedStageFilter}` : '') +
              (showNotApplicableChecklists ? '&show_na=1' : '')
            }
            stageFilterHref={(stage) =>
              `${baseHref}?section=checklists` +
              (selectedNodeFilter ? `&node=${selectedNodeFilter}` : '') +
              (stage !== 'all' ? `&stage=${stage}` : '') +
              (showNotApplicableChecklists ? '&show_na=1' : '')
            }
            heading={stream.sectionLabels.checklists}
            returnTo={sectionHref('checklists')}
            jobDocuments={versions
              .filter((v) => v.scan_status === 'clean')
              .map((v) => ({ id: v.document_id, title: v.file_name }))}
          />
        ) : null}

        {/* ── 3. EXECUTION: FINDINGS & CONDITIONS ── */}
        {activeSection === 'findings' && reportDetail && reportContent ? (() => {
          let cleanJobDocs = versions
            .filter((v) => v.scan_status === 'clean')
            .map((v) => ({ id: v.document_id, title: v.file_name }))
          let breakdownNodeOptions = shipBreakdownNodes.map((n) => ({
            id: n.id,
            code: n.code,
            name: n.name,
          }))
          return (
            <>
              <FindingsPanel
                csrf={csrf}
                reportId={reportDetail.report.id}
                content={reportContent}
                isEditable={isReportEditable}
                isReportingEditable={reportDetail.report.status === 'draft' || reportDetail.report.status === 'onboard_approved'}
                heading={stream.sectionLabels.findings}
                returnTo={sectionHref('findings')}
                jobDocuments={cleanJobDocs}
                shipBreakdownNodes={breakdownNodeOptions}
                shipSurveyAudits={shipSurveyAudits}
                jobCompletedDate={job.completed_date}
                editFindingId={editFindingId}
              />

              <OpenVesselFindingsPanel
                csrf={csrf}
                reportId={reportDetail.report.id}
                content={reportContent}
                openShipFindings={openShipFindings}
                isEditable={isReportEditable}
                returnTo={sectionHref('findings')}
                jobDocuments={cleanJobDocs}
                shipBreakdownNodes={breakdownNodeOptions}
                shipSurveyAudits={shipSurveyAudits}
                selectedFindingId={vesselFindingId}
                selectedAction={vesselFindingAction}
              />
            </>
          )
        })() : null}

        {/* ── 3. EXECUTION: SURVEYS ── */}
        {activeSection === 'surveys' && reportDetail && reportContent ? (() => {
          let cleanJobDocs = versions
            .filter((v) => v.scan_status === 'clean')
            .map((v) => ({ id: v.document_id, title: v.file_name }))
          return (
            <SurveyLinesPanel
              csrf={csrf}
              reportId={reportDetail.report.id}
              content={reportContent}
              isEditable={isReportEditable}
              role={role}
              surveyCatalog={surveyCatalog}
              checklistTemplates={checklistTemplates}
              shipSurveyAudits={shipSurveyAudits}
              jobDocuments={cleanJobDocs}
              jobCompletedDate={job.completed_date}
              editSurveyLineId={editSurveyLineId}
              extendSurveyLineId={extendSurveyLineId}
              editSurveyHref={(lineId) => `${baseHref}?section=surveys&edit_survey=${lineId}`}
              extendSurveyHref={(lineId) => `${baseHref}?section=surveys&extend_survey=${lineId}`}
              heading={stream.sectionLabels.lines}
              returnTo={sectionHref('surveys')}
              checklistsReturnTo={sectionHref('checklists')}
            />
          )
        })() : null}

        {/* ── 3. EXECUTION: CERTIFICATES ── */}
        {activeSection === 'certificates' && reportDetail && reportContent ? (
          <CertificatesPanel
            csrf={csrf}
            reportId={reportDetail.report.id}
            content={reportContent}
            isEditable={isReportEditable}
            isReportingEditable={reportDetail.report.status === 'draft' || reportDetail.report.status === 'onboard_approved'}
            canReplaceLocked={
              reportDetail.report.status === 'onboard_approved' &&
              userId !== job.reviewer_user_id &&
              (userId === job.lead_user_id || userId === reportDetail.report.preparedBy || role === 'int_manager')
            }
            jobType={job.job_type}
            certificateTypes={certificateTypes}
            applicabilityDecisions={applicabilityDecisions}
            flagCertMatrices={flagCertMatrices}
            certificateTemplates={certificateTemplates}
            shipCertificateData={shipCertificateData}
            shipFlagCode={shipDetail?.flag_code ?? null}
            defaultPlaceOfIssue={
              job.location ||
              [
                attendanceRecords[attendanceRecords.length - 1]?.port_code,
                attendanceRecords[attendanceRecords.length - 1]?.location_detail,
              ]
                .filter(Boolean)
                .join(' — ') ||
              null
            }
            shipCertificates={shipCertificates}
            shipSurveyAudits={shipSurveyAudits}
            surveyCatalog={surveyCatalog}
            editCertificateLineId={editCertificateLineId}
            replaceCertificateLineId={replaceCertificateLineId}
            vesselCertificateId={vesselCertificateId}
            vesselCertificateAction={vesselCertificateAction}
            editCertificateHref={(lineId) => `${baseHref}?section=certificates&edit_cert=${lineId}`}
            replaceCertificateHref={(lineId) => `${baseHref}?section=certificates&replace_cert=${lineId}`}
            vesselCertificateActionHref={(certId, action) =>
              `${baseHref}?section=certificates&vessel_cert=${certId}&cert_action=${action}#vessel-cert-action-form`
            }
            heading={stream.sectionLabels.certificates}
            returnTo={sectionHref('certificates')}
          />
        ) : null}

        {/* ── 3. EXECUTION: ONBOARD STATEMENT ── */}
        {activeSection === 'statement' && reportDetail && reportContent ? (() => {
          let latestAttendance = attendanceRecords[attendanceRecords.length - 1]
          let defaultIssuedPlace =
            job.location ||
            [latestAttendance?.port_code, latestAttendance?.location_detail].filter(Boolean).join(' — ') ||
            null
          let cleanJobDocs = versions
            .filter((v) => v.scan_status === 'clean')
            .map((v) => ({ id: v.document_id, title: v.file_name }))
          return (
            <OnboardStatementPanel
              csrf={csrf}
              reportId={reportDetail.report.id}
              content={reportContent}
              isEditable={isReportEditable}
              attendanceCount={attendanceRecords.length}
              statementHref={`${routes.jobReports.detail.href({ reportId: reportDetail.report.id })}?format=statement${viewingHistorical && selectedRevisionNo ? `&rev=${selectedRevisionNo}` : ''}`}
              heading={stream.sectionLabels.statement}
              returnTo={sectionHref('statement')}
              detail={reportDetail}
              userId={userId}
              role={role}
              defaultIssuedPlace={defaultIssuedPlace}
              jobDocuments={cleanJobDocs}
              attachDocsHref={sectionHref('attach_docs')}
              approvalSectionHref={sectionHref('approval')}
            />
          )
        })() : null}

        {/* ── 4. CONCLUSION: JOB APPROVAL ── */}
        {activeSection === 'approval' ? (
          <>
            {reportDetail ? (
              <>
                <div mix={[approvalGridStyle]}>
                  <ReportWorkflowActionCard
                    csrf={csrf}
                    userId={userId}
                    role={role}
                    detail={reportDetail}
                    amendmentReasons={amendmentReasons}
                    viewingHistorical={viewingHistorical}
                    returnTo={sectionHref('approval')}
                    statementSectionHref={sectionHref('statement')}
                  />
                  <ReportCompletenessRailCard detail={reportDetail} viewingHistorical={viewingHistorical} />
                </div>
                <ReviewHistoryPanel
                  detail={reportDetail}
                  currentHref={`${baseHref}?section=approval`}
                  snapshotHref={(revNo) => `${baseHref}?section=surveys&rev=${revNo}`}
                />
              </>
            ) : (
              <>
                {renderLifecycleActionsCard('approval')}
                <section mix={[panelCardStyle]}>
                  <div mix={[sectionHeaderRowStyle]}>
                    <h2 mix={[sectionTitleStyle]}>Technical Review Rounds</h2>
                    <span mix={[countPillStyle]}>{reviews.length}</span>
                  </div>
                  {reviews.length === 0 ? (
                    <div mix={[emptyStateStyle]}>No technical review rounds recorded yet.</div>
                  ) : (
                    <ul mix={[listStyle]}>
                      {reviews.map((r) => (
                        <li key={r.id} mix={[listItemStyle]}>
                          <strong>Round {r.round_no}: {r.decision}</strong> by {r.reviewer_name ?? r.reviewer_user_id} —{' '}
                          {r.reason}
                          {r.notes ? <div mix={[mutedTextStyle]}>{r.notes}</div> : null}
                        </li>
                      ))}
                    </ul>
                  )}
                </section>
              </>
            )}
          </>
        ) : null}

        {/* ── 4. CONCLUSION: ATTACH DOCUMENTS ── */}
        {activeSection === 'attach_docs' ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h2 mix={[sectionTitleStyle]}>Job Supporting Documents</h2>
              <span mix={[countPillStyle]}>{versions.length}</span>
            </div>
            {versions.length === 0 ? (
              <div mix={[emptyStateStyle]}>No documents attached to this job yet.</div>
            ) : (
              <div tabIndex={0} role="region" aria-label="Job supporting documents" mix={[tableRegionStyle]}>
                <table mix={[dataTableStyle]}>
                  <thead mix={[tableHeadStyle]}>
                    <tr>
                      <th scope="col" mix={[tableThStyle]}>File Name</th>
                      <th scope="col" mix={[tableThStyle]}>Rev</th>
                      <th scope="col" mix={[tableThStyle]}>Type</th>
                      <th scope="col" mix={[tableThStyle]}>Size</th>
                      <th scope="col" mix={[tableThStyle]}>Scan</th>
                      <th scope="col" mix={[tableThStyle]}>Uploaded</th>
                      <th scope="col" mix={[tableThStyle]}>Action</th>
                    </tr>
                  </thead>
                  <tbody>
                    {versions.map((v) => (
                      <tr key={v.id} mix={[tableTrStyle]}>
                        <td mix={[tableTdBoldStyle]}>{v.file_name}</td>
                        <td mix={[tableTdStyle]}>r{v.revision_no}</td>
                        <td mix={[tableTdStyle]}>{v.mime_type}</td>
                        <td mix={[tableTdStyle]}>{(v.byte_size / 1024).toFixed(1)} KB</td>
                        <td mix={[tableTdStyle]}>
                          <span
                            mix={[
                              v.scan_status === 'clean'
                                ? badgeToneStyles.success
                                : v.scan_status === 'infected'
                                  ? badgeToneStyles.danger
                                  : badgeToneStyles.warn,
                            ]}
                          >
                            {v.scan_status}
                          </span>
                        </td>
                        <td mix={[tableTdStyle]}>{formatDateCell(v.created_at)}</td>
                        <td mix={[tableTdStyle]}>
                          {v.scan_status === 'clean' ? (
                            <a
                              href={routes.uploads.documentDownload.href({
                                documentId: v.document_id,
                                versionId: v.id,
                              })}
                              download={v.file_name}
                              target="_blank"
                              rel="noopener noreferrer"
                              mix={[compactActionLinkStyle]}
                            >
                              Download
                            </a>
                          ) : (
                            <span mix={[monoTextStyle]}>Quarantined</span>
                          )}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
            {(role === 'int_surveyor' ||
              role === 'int_coordinator' ||
              role === 'int_manager' ||
              role === 'int_sysadmin') &&
            job.job_status !== 'completed' &&
            job.job_status !== 'cancelled' &&
            job.job_status !== 'rejected' ? (
              <DocumentUploadWidget
                csrf={csrf}
                entityType="survey_job"
                entityId={job.id}
                docTypeOptions={[
                  { value: 'survey_evidence', label: 'Survey Evidence / Photo' },
                  { value: 'supporting_docs', label: 'Supporting Document' },
                  { value: 'drawings', label: 'Drawing / Plan' },
                  { value: 'report_attachment', label: 'Report Attachment' },
                ]}
                defaultDocType="survey_evidence"
                heading="Upload Job Supporting Document"
                buttonLabel="Upload Document"
              />
            ) : null}
          </section>
        ) : null}

        {/* ── 4. CONCLUSION: TRAINING & AUDIT TRAIL ── */}
        {activeSection === 'training_audit' ? (
          <>
            {role !== 'ext_user' ? (
              <section mix={[panelCardStyle]}>
                <div mix={[sectionHeaderRowStyle]}>
                  <h2 mix={[sectionTitleStyle]}>RO Code Practical Training &amp; Witnessed Monitoring</h2>
                </div>

                {participants.length > 0 ? (
                  <div mix={[triageNotesBoxStyle]}>
                    <strong>Current Job Participants:</strong>{' '}
                    {participants
                      .map((p) => {
                        let label = p.display_name ?? p.user_id.slice(0, 8)
                        let tags: string[] = []
                        if (p.is_trainee) tags.push('Trainee')
                        if (p.is_monitor) tags.push('Monitor')
                        return tags.length > 0 ? `${label} (${tags.join('/')})` : label
                      })
                      .join(', ')}
                  </div>
                ) : null}

                {canSetParticipants
                  ? renderParticipantSetForm({
                      idPrefix: 'part',
                      heading: 'Assign Survey Participant, Trainee, or Field Monitor',
                      returnSection: 'training_audit',
                      defaultReason: 'Assigned for RO Code practical training / monitoring',
                      buttonLabel: 'Save Participant',
                      gridStyle,
                    })
                  : null}

                {role === 'int_surveyor' ||
                role === 'int_auditor' ||
                role === 'int_manager' ||
                role === 'int_hr' ||
                role === 'int_compliance' ? (
                  <>
                    <form method="post" action={routes.jobs.practicalLog.href({ id: job.id })} mix={[dividerBlockStyle]}>
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="return_to" value={sectionHref('training_audit')} />
                      <h3 mix={[sectionSubHeadingStyle]}>Log Supervised Practical Training</h3>
                      <div mix={[gridStyle]}>
                        <div>
                          <label htmlFor="pt-trainee" mix={[labelStyle]}>Trainee</label>
                          <StaffPicker
                            id="pt-trainee"
                            name="trainee_user_id"
                            excludeUserId={userId}
                            required
                            placeholder="Search trainee by name, email, or office…"
                          />
                        </div>
                        <div>
                          <label htmlFor="pt-qual" mix={[labelStyle]}>Target Qualification</label>
                          <select id="pt-qual" name="qualification_code" required mix={[inputStyle]}>
                            <option value="">Select qualification…</option>
                            {qualificationsCatalog.map((q) => (
                              <option key={q.code} value={q.code}>
                                {q.code} — {q.label}
                              </option>
                            ))}
                          </select>
                        </div>
                        <div>
                          <label htmlFor="pt-role" mix={[labelStyle]}>Role Performed</label>
                          <select id="pt-role" name="role_performed" mix={[inputStyle]}>
                            <option value="observed">Observed</option>
                            <option value="assisted">Assisted</option>
                            <option value="led_under_supervision">Led under supervision</option>
                          </select>
                        </div>
                        <div>
                          <label htmlFor="pt-rating" mix={[labelStyle]}>Competency Rating</label>
                          <select id="pt-rating" name="competency_rating" mix={[inputStyle]}>
                            <option value="satisfactory">Satisfactory</option>
                            <option value="needs_improvement">Needs improvement</option>
                            <option value="unsatisfactory">Unsatisfactory</option>
                          </select>
                        </div>
                        <div>
                          <label htmlFor="pt-sign" mix={[labelStyle]}>Sign-Off</label>
                          <select id="pt-sign" name="sign_off" mix={[inputStyle]}>
                            <option value="true">Sign off immediately (Mentor)</option>
                            <option value="false">Log pending mentor sign-off</option>
                          </select>
                        </div>
                        <div>
                          <label htmlFor="pt-remarks" mix={[labelStyle]}>Remarks</label>
                          <input
                            id="pt-remarks"
                            name="remarks"
                            type="text"
                            placeholder="Tasks performed & assessment notes"
                            mix={[inputStyle]}
                          />
                        </div>
                      </div>
                      <button type="submit" mix={[compactSecondaryButtonStyle]}>Record Practical Training</button>
                    </form>

                    <form
                      method="post"
                      action={routes.jobs.monitoringRecord.href({ id: job.id })}
                      mix={[dividerBlockStyle]}
                    >
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="return_to" value={sectionHref('training_audit')} />
                      <h3 mix={[sectionSubHeadingStyle]}>Record Witnessed Activity Monitoring</h3>
                      <div mix={[gridStyle]}>
                        <div>
                          <label htmlFor="mon-user" mix={[labelStyle]}>Monitored Staff</label>
                          <StaffPicker
                            id="mon-user"
                            name="monitored_user_id"
                            excludeUserId={userId}
                            initialSelected={
                              job.lead_user_id && job.lead_user_id !== userId
                                ? {
                                    id: job.lead_user_id,
                                    displayName: job.lead_user_name ?? job.lead_user_id.slice(0, 8),
                                  }
                                : null
                            }
                            required
                            placeholder="Search monitored surveyor by name, email, or office…"
                          />
                        </div>
                        <div>
                          <label htmlFor="mon-kind" mix={[labelStyle]}>Monitoring Kind</label>
                          <select id="mon-kind" name="monitoring_kind" mix={[inputStyle]}>
                            <option value="field_survey">Field Survey</option>
                            <option value="audit_witness">Audit Witness</option>
                            <option value="plan_approval_review">Plan Approval Review</option>
                            <option value="works_inspection">Materials &amp; Works Inspection</option>
                            <option value="office_review">Office Review</option>
                          </select>
                        </div>
                        <div>
                          <label htmlFor="mon-outcome" mix={[labelStyle]}>Outcome</label>
                          <select id="mon-outcome" name="outcome" mix={[inputStyle]}>
                            <option value="satisfactory">Satisfactory</option>
                            <option value="satisfactory_with_observations">Satisfactory with observations</option>
                            <option value="unsatisfactory">Unsatisfactory</option>
                          </select>
                        </div>
                        <div>
                          <label htmlFor="mon-due" mix={[labelStyle]}>Next Monitoring Due</label>
                          <input id="mon-due" name="next_monitoring_due" type="date" required mix={[inputStyle]} />
                        </div>
                        <div>
                          <label htmlFor="mon-findings" mix={[labelStyle]}>Findings Summary</label>
                          <input
                            id="mon-findings"
                            name="findings_summary"
                            type="text"
                            required
                            placeholder="Observed compliance & technical findings"
                            mix={[inputStyle]}
                          />
                        </div>
                        <div>
                          <label htmlFor="mon-capa" mix={[labelStyle]}>Corrective Action (Optional)</label>
                          <input
                            id="mon-capa"
                            name="corrective_action"
                            type="text"
                            placeholder="Required follow-up if any"
                            mix={[inputStyle]}
                          />
                        </div>
                      </div>
                      <button type="submit" mix={[compactSecondaryButtonStyle]}>Submit Monitoring Report</button>
                    </form>
                  </>
                ) : null}
              </section>
            ) : null}

            <section mix={[panelCardStyle]}>
              <div mix={[sectionHeaderRowStyle]}>
                <h2 mix={[sectionTitleStyle]}>Audit Trail</h2>
                <span mix={[countPillStyle]}>{auditEvents.length}</span>
              </div>
              {auditEvents.length === 0 ? (
                <div mix={[emptyStateStyle]}>No audit events recorded yet.</div>
              ) : (
                <ul mix={[listStyle]}>
                  {auditEvents.map((e) => (
                    <li key={e.id} mix={[listItemStyle]}>
                      <strong>{e.event_type}</strong> · <span mix={[monoTextStyle]}>{e.occurred_at}</span>{' '}
                      {e.reason ? `— ${e.reason}` : ''}
                    </li>
                  ))}
                </ul>
              )}
            </section>
          </>
        ) : null}

        {/* ── 5. STATEMENT OF FEES: REPORT HOURS ── */}
        {activeSection === 'report_hours' ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h2 mix={[sectionTitleStyle]}>Report Hours &amp; Field Attendance</h2>
              <span mix={[countPillStyle]}>{attendanceRecords.length}</span>
            </div>

            {attendanceRecords.length > 0 ? (
              <div mix={[tableRegionStyle]}>
                <table mix={[dataTableStyle]}>
                  <thead mix={[tableHeadStyle]}>
                    <tr>
                      <th mix={[tableThStyle]}>Mode</th>
                      <th mix={[tableThStyle]}>From</th>
                      <th mix={[tableThStyle]}>To</th>
                      <th mix={[tableThStyle]}>Duration</th>
                      <th mix={[tableThStyle]}>Port / Location</th>
                    </tr>
                  </thead>
                  <tbody>
                    {attendanceRecords.map((a) => {
                      let hrs = computeDurationHours(a.attended_from, a.attended_to)
                      return (
                        <tr key={a.id} mix={[tableTrStyle]}>
                          <td mix={[tableTdBoldStyle]}>{a.attendance_mode}</td>
                          <td mix={[tableTdStyle, monoTextStyle]}>{a.attended_from}</td>
                          <td mix={[tableTdStyle, monoTextStyle]}>{a.attended_to}</td>
                          <td mix={[tableTdStyle]}>{hrs > 0 ? `${hrs} h` : '—'}</td>
                          <td mix={[tableTdStyle]}>
                            {a.port_code ? `${a.port_code} · ` : ''}
                            {a.location_detail ?? '—'}
                          </td>
                        </tr>
                      )
                    })}
                  </tbody>
                </table>
              </div>
            ) : (
              <div mix={[emptyStateStyle]}>No field attendance or report hours logged yet.</div>
            )}

            <form method="post" action={routes.jobs.attendance.href({ id: job.id })} mix={[dividerBlockStyle]}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="return_to" value={sectionHref('report_hours')} />
              <h3 mix={[sectionSubHeadingStyle]}>Log Attendance / Report Hours</h3>
              <div mix={[formRowStyle]}>
                <div mix={[fieldStyle]}>
                  <label htmlFor="att-mode" mix={[labelStyle]}>Mode *</label>
                  <select id="att-mode" name="attendance_mode" required mix={[inputStyle]}>
                    <option value="onboard_afloat">Onboard Afloat</option>
                    <option value="drydock">Drydock</option>
                    <option value="in_water">In-Water</option>
                    <option value="yard_site">Yard Site</option>
                    <option value="factory">Factory</option>
                    <option value="remote">Remote / Office</option>
                  </select>
                </div>
                <div mix={[fieldStyle]}>
                  <label htmlFor="att-from" mix={[labelStyle]}>From *</label>
                  <UtcOffsetInput name="utc_offset_minutes_from" targetInputName="attended_from" />
                  <input id="att-from" name="attended_from" type="datetime-local" required mix={[inputStyle]} />
                </div>
                <div mix={[fieldStyle]}>
                  <label htmlFor="att-to" mix={[labelStyle]}>To *</label>
                  <UtcOffsetInput name="utc_offset_minutes_to" targetInputName="attended_to" />
                  <input id="att-to" name="attended_to" type="datetime-local" required mix={[inputStyle]} />
                </div>
                <div mix={[fieldStyle]}>
                  <label htmlFor="att-loc" mix={[labelStyle]}>Location</label>
                  <input id="att-loc" name="location_detail" type="text" placeholder="Berth / Yard" mix={[inputStyle]} />
                </div>
                <button type="submit" mix={[primaryLinkButtonStyle]}>Log Hours</button>
              </div>
            </form>
          </section>
        ) : null}

        {/* ── 5. STATEMENT OF FEES: INVOICES ── */}
        {activeSection === 'invoices' ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h2 mix={[sectionTitleStyle]}>Invoices &amp; Billing Milestones</h2>
              <span mix={[countPillStyle]}>{billingMilestones.length}</span>
            </div>

            {billingMilestones.length > 0 ? (
              <div mix={[tableRegionStyle]}>
                <table mix={[dataTableStyle]}>
                  <thead mix={[tableHeadStyle]}>
                    <tr>
                      <th mix={[tableThStyle]}>Fee Type</th>
                      <th mix={[tableThStyle]}>Amount</th>
                      <th mix={[tableThStyle]}>Status</th>
                      <th mix={[tableThStyle]}>Description</th>
                    </tr>
                  </thead>
                  <tbody>
                    {billingMilestones.map((bm) => (
                      <tr key={bm.id} mix={[tableTrStyle]}>
                        <td mix={[tableTdBoldStyle]}>{bm.fee_type}</td>
                        <td mix={[tableTdStyle, monoTextStyle]}>
                          {bm.currency} {bm.amount}
                        </td>
                        <td mix={[tableTdStyle]}>
                          <span mix={[badgeToneStyles.info]}>{bm.billed_status}</span>
                        </td>
                        <td mix={[tableTdStyle]}>{bm.description ?? '—'}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            ) : (
              <div mix={[emptyStateStyle]}>No billing milestones or invoices recorded yet.</div>
            )}

            <form method="post" action={routes.jobs.billing.href({ id: job.id })} mix={[dividerBlockStyle]}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="return_to" value={sectionHref('invoices')} />
              <h3 mix={[sectionSubHeadingStyle]}>Add Billing Milestone</h3>
              <div mix={[formRowStyle]}>
                <div mix={[fieldStyle]}>
                  <label htmlFor="bm-type" mix={[labelStyle]}>Fee Type *</label>
                  <select id="bm-type" name="fee_type" required mix={[inputStyle]}>
                    <option value="intake_fee">Intake Fee</option>
                    <option value="attendance_hourly">Attendance Hourly</option>
                    <option value="statutory_certificate_fee">Statutory Certificate Fee</option>
                    <option value="plan_appraisal_fee">Plan Appraisal Fee</option>
                    <option value="manual_support_fee">Manual Support Fee</option>
                    <option value="travel_disbursement">Travel Disbursement</option>
                  </select>
                </div>
                <div mix={[fieldStyle]}>
                  <label htmlFor="bm-amount" mix={[labelStyle]}>Amount *</label>
                  <input id="bm-amount" name="amount" type="number" step="0.01" min="0" required mix={[inputStyle]} />
                </div>
                <div mix={[fieldStyle]}>
                  <label htmlFor="bm-desc" mix={[labelStyle]}>Description</label>
                  <input id="bm-desc" name="description" type="text" placeholder="Milestone note" mix={[inputStyle]} />
                </div>
                <button type="submit" mix={[compactSecondaryButtonStyle]}>Add Billing Milestone</button>
              </div>
            </form>
          </section>
        ) : null}
      </>
    )
  }
}
