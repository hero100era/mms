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
import { JobInfoAndParticipantsSections } from './info-and-participants.tsx'
import { JobScopeSection } from './scope-section.tsx'
import { JobExecutionAndConclusionSections } from './execution-and-conclusion.tsx'

export type { JobDetailPageProps }

export function JobDetailPage(handle: Handle<JobDetailPageProps>) {
  return () => {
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
      message,
      error,
    } = handle.props

    let stream = getStreamConfig(job.job_type)
    let baseHref = streamDetailHref(job.job_type, job.id)
    let sectionHref = (sec: JobWorkspaceSection) =>
      `${baseHref}?section=${sec}${selectedRevisionNo ? `&rev=${selectedRevisionNo}` : ''}`

    let canAssign =
      (role === 'int_coordinator' || role === 'int_manager') &&
      (job.job_status === 'draft' || job.job_status === 'assigned')
    let canStart =
      job.job_status === 'assigned' &&
      (userId === job.lead_user_id || role === 'int_manager' || role === 'int_coordinator')
    let canSubmitReview =
      (job.job_status === 'assigned' || job.job_status === 'executing') &&
      (userId === job.lead_user_id || role === 'int_manager')
    let canReview = job.job_status === 'pending_review' && userId === job.reviewer_user_id
    let canSetParticipants =
      role === 'int_coordinator' ||
      role === 'int_manager' ||
      role === 'int_compliance' ||
      ((role === 'int_surveyor' || role === 'int_auditor') && userId === job.lead_user_id)
    let sourceRequestHref = job.survey_request_id
      ? role === 'ext_user'
        ? routes.requests.detail.href({ id: job.survey_request_id })
        : routes.triage.detail.href({ id: job.survey_request_id })
      : null

    let report = reportDetail?.report ?? null
    let viewingHistorical = Boolean(report && selectedRevisionNo !== null && selectedRevisionNo !== report.revisionNo)
    let historicalRev =
      viewingHistorical && reportDetail
        ? reportDetail.revisions.find((r) => r.revisionNo === selectedRevisionNo) ?? null
        : null
    let reportContent: JobReportContent | null = reportDetail
      ? viewingHistorical && historicalRev?.contentSnapshot
        ? historicalRev.contentSnapshot
        : reportDetail.content
      : null
    let isReportEditable = Boolean(report && !viewingHistorical && report.status === 'draft')

    let isParticipant = participants.some((p) => p.user_id === userId)
    let hasScopeWriteActor =
      userId === job.lead_user_id ||
      isParticipant ||
      role === 'int_manager' ||
      role === 'int_coordinator'
    let isTerminalJob =
      job.job_status === 'approved' || job.job_status === 'completed' || job.job_status === 'cancelled'
    let canEditDescription =
      job.job_status !== 'cancelled' &&
      job.job_status !== 'rejected' &&
      (role === 'int_manager' ||
        role === 'int_coordinator' ||
        ((role === 'int_surveyor' || role === 'int_auditor') &&
          (userId === job.lead_user_id ||
            userId === job.reviewer_user_id ||
            isParticipant ||
            !job.lead_user_id)))
    let canEditScope =
      stream.hasReportWorkflow &&
      !isTerminalJob &&
      hasScopeWriteActor &&
      (!report || isReportEditable)

    let onboardStampedCount = reportContent
      ? (reportContent.publicFindings ?? reportContent.findings.filter((f) => !f.isPrivate)).filter((f) =>
          Boolean(f.issuedOnboardAt),
        ).length + reportContent.certificateLines.filter((c) => Boolean(c.issuedOnboardAt)).length
      : 0

    let sectionCounts: Partial<Record<JobWorkspaceSection, number>> = {
      ship_info: shipCertificates.length > 0 ? shipCertificates.length : undefined,
      job_info: surveyLines.length > 0 ? surveyLines.length : undefined,
      latest_job_info: latestJobs.length,
      participants: participants.length,
      scope: surveyLines.length,
      prep_docs: sourceRequestVersions.length,
      continuous_survey: continuousSurveyItems.length,
      checklists: reportContent?.checklistEntries.length,
      findings: reportContent?.findings.length,
      surveys: reportContent?.surveyLines.length,
      certificates: reportContent?.certificateLines.length,
      statement: reportContent ? onboardStampedCount : undefined,
      approval: reviews.length + (reportDetail?.revisions.length ?? 0),
      attach_docs: versions.length,
      training_audit: auditEvents.length,
      report_hours: attendanceRecords.length,
      invoices: billingMilestones.length,
    }

    let phaseState = (
      groupKey: 'information' | 'preparation' | 'execution' | 'conclusion' | 'fees',
    ): RailNavGroup['state'] => {
      if (job.job_status === 'cancelled') return 'warn'
      switch (groupKey) {
        case 'information':
          return 'done'
        case 'preparation':
          return job.lead_user_id && job.reviewer_user_id && surveyLines.length > 0 ? 'done' : 'active'
        case 'execution':
          if (!reportDetail) return 'pending'
          return reportDetail.report.status === 'draft' || reportDetail.report.status === 'onboard_approved'
            ? 'active'
            : 'done'
        case 'conclusion':
          if (
            reportDetail?.report.status === 'released' ||
            job.job_status === 'completed' ||
            job.job_status === 'approved'
          ) {
            return 'done'
          }
          if (
            reportDetail?.report.status === 'onboard_approved' ||
            reportDetail?.report.status === 'under_review' ||
            reportDetail?.report.status === 'countersign_pending' ||
            job.job_status === 'pending_review'
          ) {
            return 'active'
          }
          return 'pending'
        case 'fees':
          if (
            billingMilestones.length > 0 &&
            billingMilestones.every((b) => b.billed_status === 'invoiced' || b.billed_status === 'paid')
          ) {
            return 'done'
          }
          return attendanceRecords.length > 0 || billingMilestones.length > 0 ? 'active' : 'pending'
      }
    }

    let navGroups: RailNavGroup[] = stream.menuGroups.map((group) => {
      let items: RailNavItem[] = group.items.map((item) => {
        let locked = Boolean(item.requiresReport && !reportDetail)
        return {
          key: item.key,
          label: item.label,
          href: locked ? sectionHref('scope') : sectionHref(item.key),
          active: activeSection === item.key,
          count: locked ? undefined : sectionCounts[item.key],
          badge: locked ? { label: 'Open Report', tone: 'neutral' } : undefined,
        }
      })
      return {
        key: group.key,
        label: group.label,
        state: phaseState(group.key),
        defaultOpen: true,
        items,
      }
    })

    // Domain classification for Survey Scope: Periodical (fleet.survey_audit) vs Non-Periodical (core.survey_audit_catalog)
    let auditMode = isAuditStream(job.job_type)
    let catalogById = new Map<number, SurveyAuditCatalogRow>()
    for (let cat of surveyCatalog) {
      catalogById.set(cat.id, cat)
    }

    let scopedAuditIdToLine = new Map<string, SurveyLineRow>()
    for (let sl of surveyLines) {
      if (sl.survey_audit_id) scopedAuditIdToLine.set(sl.survey_audit_id, sl)
    }

    let periodicalCandidates = shipSurveyAudits
      .filter((sa) => {
        if (sa.is_active === false) return false
        if (sa.survey_catalog_is_periodical === false) return false
        if (auditMode) return sa.item_kind === 'audit' || sa.item_kind === 'doc'
        return sa.item_kind !== 'audit' && sa.item_kind !== 'doc'
      })
      .map((sa) => ({
        sa,
        window: evaluateSurveyScheduleWindow(sa),
        existingLine: scopedAuditIdToLine.get(sa.id) ?? null,
      }))
      .sort((a, b) => {
        let rank = (tone: string) =>
          tone === 'danger' ? 0 : tone === 'warn' ? 1 : tone === 'info' ? 2 : 3
        let diff = rank(a.window.tone) - rank(b.window.tone)
        if (diff !== 0) return diff
        return (a.sa.due_date ?? '9999-12-31').localeCompare(b.sa.due_date ?? '9999-12-31')
      })

    let scheduledCatalogIds = new Set<number>()
    for (let sa of shipSurveyAudits) {
      if (sa.is_active !== false && sa.survey_catalog_id != null) {
        scheduledCatalogIds.add(sa.survey_catalog_id)
      }
    }

    let unscheduledPeriodicalCatalog = surveyCatalog.filter((cat) => {
      if (!cat.is_periodical) return false
      if (scheduledCatalogIds.has(cat.id)) return false
      if (auditMode) return cat.item_kind === 'audit' || cat.item_kind === 'doc'
      return cat.item_kind === 'survey'
    })

    let nonPeriodicalCatalog = surveyCatalog.filter((cat) => {
      if (cat.is_periodical) return false
      if (auditMode) return cat.item_kind === 'audit' || cat.item_kind === 'doc'
      return cat.item_kind === 'survey'
    })

    let daysBeforeWindow = (rangeFrom: string | null | undefined): number | null => {
      if (!rangeFrom) return null
      let target = Date.parse(rangeFrom.slice(0, 10) + 'T00:00:00Z')
      if (Number.isNaN(target)) return null
      let todayMs = Date.parse(new Date().toISOString().slice(0, 10) + 'T00:00:00Z')
      let diff = Math.ceil((target - todayMs) / 86_400_000)
      return diff > 0 ? diff : null
    }

    let periodicalScopeCount = surveyLines.filter(
      (sl) =>
        Boolean(sl.survey_audit_id) ||
        (sl.survey_catalog_id != null && Boolean(catalogById.get(sl.survey_catalog_id)?.is_periodical)),
    ).length
    let nonPeriodicalScopeCount = surveyLines.length - periodicalScopeCount

    let totalAttendedHours = attendanceRecords.reduce(
      (sum, a) => sum + computeDurationHours(a.attended_from, a.attended_to),
      0,
    )
    let billingByCurrency = new Map<string, number>()
    for (let bm of billingMilestones) {
      let cur = bm.currency || 'USD'
      billingByCurrency.set(cur, (billingByCurrency.get(cur) ?? 0) + Number(bm.amount || 0))
    }

    let leadCandidates = assignableStaff.filter((u) => u.can_lead)
    let reviewerCandidates = assignableStaff.filter((u) => u.can_review)

    let renderLifecycleActionsCard = (returnSection: JobWorkspaceSection) => {
      if (!canAssign && !canStart && !canSubmitReview && !canReview) return null
      return (
        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h2 mix={[sectionTitleStyle]}>Workflow Actions</h2>
            <span mix={[badgeToneStyles[jobStatusTone(job.job_status)]]}>{job.job_status}</span>
          </div>

          {canAssign ? (
            leadCandidates.length > 0 && reviewerCandidates.length > 0 ? (
              <form method="post" action={routes.jobs.assign.href({ id: job.id })} mix={[stackedFormStyle]}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="row_version" value={String(job.row_version)} />
                <input type="hidden" name="return_to" value={sectionHref(returnSection)} />
                <div mix={[formRowStyle]}>
                  <div mix={[fieldStyle]}>
                    <label htmlFor={`act-lead-${returnSection}`} mix={[labelStyle]}>Lead Executor *</label>
                    <StaffPicker
                      id={`act-lead-${returnSection}`}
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
                    <label htmlFor={`act-rev-${returnSection}`} mix={[labelStyle]}>Designated Reviewer *</label>
                    <StaffPicker
                      id={`act-rev-${returnSection}`}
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
                    <label htmlFor={`act-reason-${returnSection}`} mix={[labelStyle]}>Reason *</label>
                    <input
                      id={`act-reason-${returnSection}`}
                      name="reason"
                      type="text"
                      required
                      defaultValue="Triage dispatch assignment"
                      mix={[inputStyle]}
                    />
                  </div>
                  <button type="submit" mix={[primaryLinkButtonStyle]}>Assign Lead &amp; Reviewer</button>
                </div>
              </form>
            ) : (
              <p mix={[mutedTextStyle]}>
                No qualified Lead and Reviewer candidates found for this <code>{job.job_type}</code> job stream.
              </p>
            )
          ) : null}

          {canStart ? (
            <form
              method="post"
              action={routes.jobs.start.href({ id: job.id })}
              mix={[canAssign ? dividerBlockStyle : inlineFormStyle]}
            >
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="row_version" value={String(job.row_version)} />
              <input type="hidden" name="return_to" value={sectionHref(returnSection)} />
              <button type="submit" mix={[primaryLinkButtonStyle]}>Start Execution</button>
            </form>
          ) : null}

          {canSubmitReview ? (
            <form
              method="post"
              action={routes.jobs.submitReview.href({ id: job.id })}
              mix={[canAssign || canStart ? dividerBlockStyle : stackedFormStyle]}
            >
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="row_version" value={String(job.row_version)} />
              <input type="hidden" name="return_to" value={sectionHref('approval')} />
              {job.job_type === 'manual_support' &&
              job.staged_payload &&
              (job.staged_payload as Record<string, unknown>).action_kind === 'class_admission_final_entry' ? (
                <div mix={[formRowStyle]}>
                  <input type="hidden" name="ms_final_entry_payload" value="1" />
                  <input
                    type="hidden"
                    name="assessment_id"
                    value={String((job.staged_payload as Record<string, unknown>).assessment_id ?? '')}
                  />
                  <div mix={[fieldStyle]}>
                    <label htmlFor={`ms-ft-exp-${returnSection}`} mix={[labelStyle]}>Full-Term CL Expiry Date</label>
                    <input
                      id={`ms-ft-exp-${returnSection}`}
                      name="full_term_expiry_date"
                      type="date"
                      defaultValue={String((job.staged_payload as Record<string, unknown>).full_term_expiry_date ?? '')}
                      mix={[inputStyle]}
                    />
                  </div>
                  <div mix={[fieldStyle]}>
                    <label htmlFor={`ms-basis-${returnSection}`} mix={[labelStyle]}>Final Entry Basis</label>
                    <input
                      id={`ms-basis-${returnSection}`}
                      name="decision_basis"
                      type="text"
                      defaultValue={String((job.staged_payload as Record<string, unknown>).decision_basis ?? '')}
                      placeholder="ESP structural review & Form L verification complete"
                      mix={[inputStyle]}
                    />
                  </div>
                  <div mix={[fieldStyle]}>
                    <label mix={[labelStyle]}>
                      <input
                        type="checkbox"
                        name="upgrade_interim_statutory"
                        value="true"
                        defaultChecked={(job.staged_payload as Record<string, unknown>).upgrade_interim_statutory !== false}
                      />{' '}
                      Upgrade active Interim statutory certificates to Full-Term
                    </label>
                  </div>
                </div>
              ) : null}
              <div mix={[formRowStyle]}>
                <div mix={[fieldStyle]}>
                  <label htmlFor={`sub-rev-${returnSection}`} mix={[labelStyle]}>Submission Reason *</label>
                  <input
                    id={`sub-rev-${returnSection}`}
                    name="reason"
                    type="text"
                    required
                    placeholder="Ready for independent technical review"
                    mix={[inputStyle]}
                  />
                </div>
                <button type="submit" mix={[primaryLinkButtonStyle]}>Submit for Technical Review</button>
              </div>
            </form>
          ) : null}

          {canReview ? (
            <form method="post" action={routes.jobs.review.href({ id: job.id })} mix={[stackedFormStyle]}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="row_version" value={String(job.row_version)} />
              <input type="hidden" name="return_to" value={sectionHref('approval')} />
              <div mix={[formRowStyle]}>
                <div mix={[fieldStyle]}>
                  <label htmlFor={`rev-reason-${returnSection}`} mix={[labelStyle]}>Decision Reason *</label>
                  <input
                    id={`rev-reason-${returnSection}`}
                    name="reason"
                    type="text"
                    required
                    placeholder="Verification summary"
                    mix={[inputStyle]}
                  />
                </div>
                <div mix={[fieldStyle]}>
                  <label htmlFor={`rev-notes-${returnSection}`} mix={[labelStyle]}>Reviewer Notes</label>
                  <input
                    id={`rev-notes-${returnSection}`}
                    name="notes"
                    type="text"
                    placeholder="Required for Request Revision"
                    mix={[inputStyle]}
                  />
                </div>
              </div>
              <div mix={[actionGroupStyle]}>
                <button type="submit" name="decision" value="approve" mix={[primaryLinkButtonStyle]}>
                  Approve &amp; Sign Off
                </button>
                <button type="submit" name="decision" value="request_revision" mix={[secondaryLinkButtonStyle]}>
                  Request Revision
                </button>
              </div>
            </form>
          ) : null}
        </section>
      )
    }

    let renderParticipantSetForm = (opts: {
      idPrefix: string
      heading: string
      returnSection: JobWorkspaceSection
      defaultReason: string
      buttonLabel: string
      gridStyle?: typeof formRowStyle | typeof gridStyle
    }) => (
      <form method="post" action={routes.jobs.participantSet.href({ id: job.id })} mix={[dividerBlockStyle]}>
        <input type="hidden" name="_csrf" value={csrf} />
        <input type="hidden" name="return_to" value={sectionHref(opts.returnSection)} />
        <h3 mix={[sectionSubHeadingStyle]}>{opts.heading}</h3>
        <div mix={[opts.gridStyle ?? formRowStyle]}>
          <div mix={[fieldStyle]}>
            <label htmlFor={`${opts.idPrefix}-user`} mix={[labelStyle]}>Staff Member</label>
            <StaffPicker
              id={`${opts.idPrefix}-user`}
              name="user_id"
              required
              placeholder="Search staff member by name, email, or office…"
            />
          </div>
          <div mix={[fieldStyle]}>
            <label htmlFor={`${opts.idPrefix}-role`} mix={[labelStyle]}>Role on Job</label>
            <select id={`${opts.idPrefix}-role`} name="participant_role" mix={[inputStyle]}>
              <option value="participant">Participant (Co-Surveyor)</option>
              <option value="trainee">Trainee (Supervised Practical)</option>
              <option value="monitor">Field Monitor (Activity Monitoring)</option>
            </select>
          </div>
          <div mix={[fieldStyle]}>
            <label htmlFor={`${opts.idPrefix}-reason`} mix={[labelStyle]}>Reason</label>
            <input
              id={`${opts.idPrefix}-reason`}
              name="reason"
              type="text"
              required
              defaultValue={opts.defaultReason}
              mix={[inputStyle]}
            />
          </div>
          {opts.gridStyle !== gridStyle ? (
            <button type="submit" mix={[compactSecondaryButtonStyle]}>{opts.buttonLabel}</button>
          ) : null}
        </div>
        {opts.gridStyle === gridStyle ? (
          <button type="submit" mix={[compactSecondaryButtonStyle]}>{opts.buttonLabel}</button>
        ) : null}
      </form>
    )

    let header = (
      <header mix={[workspaceHeaderStyle]}>
        <div>
          <div mix={[workspaceHeaderTitleRowStyle]}>
            <span mix={[badgeToneStyles.neutral]}>{stream.shortCode}</span>
            <h1 mix={[workspaceTitleStyle]}>{job.description || `${stream.singularLabel} ${job.id.slice(0, 8)}`}</h1>
            <span mix={[badgeToneStyles[jobStatusTone(job.job_status)]]}>{job.job_status}</span>
            {report ? (
              <span mix={[badgeToneStyles[reportStatusTone(report.status)]]}>
                Report Rev {report.revisionNo}: {report.status}
              </span>
            ) : null}
          </div>
          <p mix={[workspaceSubtitleStyle]}>
            {job.ship_name ? (
              <>
                Vessel: <strong>{job.ship_name}</strong>
                {job.ship_imo_number ? ` (IMO ${job.ship_imo_number})` : ''} ·{' '}
              </>
            ) : null}
            Lead: <strong>{job.lead_user_name ?? 'Unassigned'}</strong> · Reviewer:{' '}
            <strong>{job.reviewer_user_name ?? 'Unassigned'}</strong> · Office:{' '}
            <strong>{job.office_unit_name ?? '—'}</strong>
            {job.fee !== null ? ` · Total Fee: $${job.fee}` : ''}
          </p>
        </div>
        {(!report && stream.hasReportWorkflow && role !== 'ext_user' && !canStart) || job.job_type === 'newbuilding' ? (
          <div mix={[actionGroupStyle]}>
            {!report && stream.hasReportWorkflow && role !== 'ext_user' && !canStart ? (
              <form method="post" action={routes.jobReports.open.href({ id: job.id })} mix={[inlineFormStyle]}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="return_to" value={sectionHref('surveys')} />
                <button type="submit" mix={[primaryLinkButtonStyle]}>Open Report Workbench</button>
              </form>
            ) : null}
            {job.job_type === 'newbuilding' ? (
              <a href={streamNewHref('newbuilding', `parent_job_id=${job.id}`)} mix={[secondaryLinkButtonStyle]}>
                + Add Stage Sub-Job
              </a>
            ) : null}
          </div>
        ) : null}
      </header>
    )

    let notice =
      viewingHistorical && report ? (
        <>
          <strong>Viewing historical immutable snapshot: Revision {selectedRevisionNo}</strong>{' '}
          ({historicalRev?.status ?? 'archived'}).{' '}
          <a href={`${baseHref}?section=${activeSection}`}>Return to current Revision {report.revisionNo}</a>.
        </>
      ) : undefined

    // Clean, focused left navigation rail — 2-level workflow menu only
    let rail = <RailGroupedNav title="Workspace Sections" groups={navGroups} />

    let derivedCtx: JobDetailDerivedContext = {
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
    }

    return (
      <TwoColumnWorkspace
        documentTitle={`${stream.shortCode} · ${job.ship_name ?? job.id.slice(0, 8)} · MMS`}
        breadcrumbs={[
          { label: 'Home', href: routes.session.home.href() },
          { label: stream.label, href: streamIndexHref(stream.jobType) },
          { label: job.id.slice(0, 8) },
        ]}
        header={header}
        message={message}
        error={error}
        notice={notice}
        rail={rail}
      >
        {/* ── 1. INFORMATION: SHIP INFO ── */}
        <JobInfoAndParticipantsSections pageProps={handle.props} ctx={derivedCtx} />
        <JobScopeSection pageProps={handle.props} ctx={derivedCtx} />
        <JobExecutionAndConclusionSections pageProps={handle.props} ctx={derivedCtx} />
      </TwoColumnWorkspace>
    )
  }
}
