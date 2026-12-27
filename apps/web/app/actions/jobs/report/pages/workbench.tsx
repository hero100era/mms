import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  JobReportPriorSurveyRow,
  CertificateTemplateRow,
  CertificateTypeRow,
  FlagCertMatrixRow,
  ReportAmendmentReasonRow,
  ShipApplicabilityDecisionRow,
  ChecklistTemplateRow,
  ShipCertificateDataRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'

import { routes } from '../../../../routes.ts'
import { getStreamConfig, streamDetailHref, streamIndexHref } from '../../../../jobs/streams.ts'
import {
  actionGroupStyle,
  badgeToneStyles,
  monoTextStyle,
  secondaryLinkButtonStyle,
} from '../../../theme.ts'
import {
  RailSectionNav,
  TwoColumnWorkspace,
  WorkflowStepper,
  railCardHeaderStyle,
  railCardStyle,
  railCardTitleStyle,
  workspaceHeaderStyle,
  workspaceHeaderTitleRowStyle,
  workspaceSubtitleStyle,
  workspaceTitleStyle,
  type RailNavItem,
} from '../../../components/two-column-workspace.tsx'
import {
  buildReportWorkflowSteps,
  CertificatesPanel,
  ChecklistsPanel,
  FindingsPanel,
  ReportCompletenessRailCard,
  reportStatusTone,
  ReportWorkflowActionCard,
  ReviewHistoryPanel,
  SurveyLinesPanel,
} from '../components/report-sections.tsx'
import type { JobReportContent, JobReportDetailPayload } from '../types.ts'

const metaListStyle = css({
  margin: 0,
  display: 'grid',
  gridTemplateColumns: 'max-content 1fr',
  columnGap: '0.75rem',
  rowGap: '0.35rem',
  fontSize: '0.84rem',
})
const metaTermStyle = css({ margin: 0, color: 'var(--muted)', fontWeight: 600 })
const tocaBannerWarnStyle = css({
  padding: '12px 16px',
  borderRadius: '8px',
  border: '1px solid #f59e0b',
  backgroundColor: '#fffbeb',
  marginBottom: '12px',
  fontSize: '0.88rem',
})
const tocaBannerOkStyle = css({
  padding: '12px 16px',
  borderRadius: '8px',
  border: '1px solid #10b981',
  backgroundColor: '#ecfdf5',
  marginBottom: '12px',
  fontSize: '0.88rem',
})
const tocaBannerListStyle = css({
  margin: '6px 0 0 18px',
  padding: 0,
})
const metaValStyle = css({ margin: 0, color: 'var(--ink)', wordBreak: 'break-word' })

export type ReportWorkbenchTab = 'survey_lines' | 'checklists' | 'findings' | 'certificates' | 'review'

export interface ReportWorkbenchPageProps {
  csrf: string
  userId: string
  role: string
  detail: JobReportDetailPayload
  activeTab: ReportWorkbenchTab
  selectedRevisionNo: number | null
  selectedNodeFilter: string | null
  editCertificateLineId?: string | null
  amendmentReasons: ReportAmendmentReasonRow[]
  surveyCatalog: SurveyAuditCatalogRow[]
  shipFlagCode?: string | null
  certificateTypes: CertificateTypeRow[]
  applicabilityDecisions?: ShipApplicabilityDecisionRow[]
  flagCertMatrices?: FlagCertMatrixRow[]
  certificateTemplates?: CertificateTemplateRow[]
  shipCertificateData?: ShipCertificateDataRow[]
  checklistTemplates: ChecklistTemplateRow[]
  priorSurveys?: JobReportPriorSurveyRow[]
  admissionGateStatus?: {
    hasAdmission: boolean
    assessmentId?: string
    shipId?: string
    status?: string
    entryRoute?: string
    statutoryRoute?: string
    openHoBlockers?: Array<{
      id: string
      requirementCode: string
      ownerDepartmentType: string
      procedureCode: string
      clauseReference: string
      description: string
      status: string
      dueDate: string | null
    }>
    openHoCount?: number
    openSurveyBlockersCount?: number
    interimExpiryDate?: string | null
    flagChangeEffected?: boolean
    willAutoIssueInterim?: boolean
  } | null
  message?: string
  error?: string
}

export function ReportWorkbenchPage(handle: Handle<ReportWorkbenchPageProps>) {
  return () => {
    let {
      csrf,
      userId,
      role,
      detail,
      activeTab,
      selectedRevisionNo,
      selectedNodeFilter,
      editCertificateLineId = null,
      amendmentReasons,
      surveyCatalog,
      shipFlagCode = null,
      certificateTypes,
      applicabilityDecisions = [],
      flagCertMatrices = [],
      certificateTemplates = [],
      shipCertificateData = [],
      checklistTemplates,
      priorSurveys = [],
      admissionGateStatus = null,
      message,
      error,
    } = handle.props

    let { report, job, revisions } = detail
    let stream = getStreamConfig(job.jobType)
    let viewingHistorical = selectedRevisionNo !== null && selectedRevisionNo !== report.revisionNo
    let historicalRev = viewingHistorical
      ? revisions.find((r) => r.revisionNo === selectedRevisionNo) ?? null
      : null
    let content: JobReportContent =
      viewingHistorical && historicalRev?.contentSnapshot ? historicalRev.contentSnapshot : detail.content

    let isEditable = !viewingHistorical && report.status === 'draft'
    let baseHref = routes.jobReports.detail.href({ reportId: report.id })
    let tabHref = (tab: ReportWorkbenchTab) =>
      `${baseHref}?tab=${tab}${viewingHistorical && selectedRevisionNo ? `&rev=${selectedRevisionNo}` : ''}`
    let jobHref = streamDetailHref(job.jobType, job.id)

    let navItems: RailNavItem[] = [
      {
        key: 'survey_lines',
        label: stream.sectionLabels.lines,
        href: tabHref('survey_lines'),
        active: activeTab === 'survey_lines',
        count: content.surveyLines.length,
      },
      {
        key: 'checklists',
        label: stream.sectionLabels.checklists,
        href: tabHref('checklists'),
        active: activeTab === 'checklists',
        count: content.checklistEntries.length,
      },
      {
        key: 'findings',
        label: stream.sectionLabels.findings,
        href: tabHref('findings'),
        active: activeTab === 'findings',
        count: content.findings.length,
      },
      {
        key: 'certificates',
        label: stream.sectionLabels.certificates,
        href: tabHref('certificates'),
        active: activeTab === 'certificates',
        count: content.certificateLines.length,
      },
      {
        key: 'review',
        label: stream.sectionLabels.reviewHistory,
        href: tabHref('review'),
        active: activeTab === 'review',
        count: revisions.length,
      },
    ]

    let header = (
      <header mix={[workspaceHeaderStyle]}>
        <div>
          <div mix={[workspaceHeaderTitleRowStyle]}>
            <span mix={[badgeToneStyles.neutral]}>{stream.shortCode}</span>
            <h1 mix={[workspaceTitleStyle]}>
              {report.workflowTypeName} — Rev {report.revisionNo}
            </h1>
            <span mix={[badgeToneStyles[reportStatusTone(report.status)]]}>{report.status}</span>
          </div>
          <p mix={[workspaceSubtitleStyle]}>
            Vessel: <strong>{job.shipName ?? '—'}</strong>
            {job.shipImoNumber ? ` (IMO ${job.shipImoNumber})` : ''} · Preparer:{' '}
            <strong>{report.preparedByName ?? '—'}</strong> · Reviewer:{' '}
            <strong>{job.reviewerUserName ?? 'Unassigned'}</strong>
          </p>
        </div>
        <div mix={[actionGroupStyle]}>
          <a
            href={`${baseHref}?format=html${viewingHistorical && selectedRevisionNo ? `&rev=${selectedRevisionNo}` : ''}`}
            target="_blank"
            rel="noopener noreferrer"
            mix={[secondaryLinkButtonStyle]}
          >
            {report.status === 'released' ? 'Official HTML Report' : 'Draft Preview HTML'}
          </a>
          <a href={jobHref} mix={[secondaryLinkButtonStyle]}>
            &larr; {stream.singularLabel} Workspace
          </a>
        </div>
      </header>
    )

    let notice = viewingHistorical ? (
      <>
        <strong>Viewing historical immutable snapshot: Revision {selectedRevisionNo}</strong>{' '}
        ({historicalRev?.status ?? 'archived'}).{' '}
        <a href={`${baseHref}?tab=${activeTab}`}>Return to current Revision {report.revisionNo}</a>.
      </>
    ) : undefined

    let rail = (
      <>
        <WorkflowStepper
          title="Report Workflow"
          steps={buildReportWorkflowSteps(detail)}
          statusBadge={{ label: report.status, tone: reportStatusTone(report.status) }}
        />

        <ReportWorkflowActionCard
          csrf={csrf}
          userId={userId}
          role={role}
          detail={detail}
          amendmentReasons={amendmentReasons}
          viewingHistorical={viewingHistorical}
        />

        <ReportCompletenessRailCard detail={detail} viewingHistorical={viewingHistorical} />

        <RailSectionNav title="Report Sections" items={navItems} />

        <section mix={[railCardStyle]} aria-label="Report Metadata">
          <div mix={[railCardHeaderStyle]}>
            <h2 mix={[railCardTitleStyle]}>Report Context</h2>
            <span mix={[monoTextStyle]}>Rev {report.revisionNo}</span>
          </div>
          <dl mix={[metaListStyle]}>
            <dt mix={[metaTermStyle]}>Stream</dt>
            <dd mix={[metaValStyle]}>{stream.label}</dd>
            <dt mix={[metaTermStyle]}>Workflow</dt>
            <dd mix={[metaValStyle, monoTextStyle]}>{report.workflowTypeCode}</dd>
            <dt mix={[metaTermStyle]}>Job</dt>
            <dd mix={[metaValStyle]}>
              <a href={jobHref}>{job.id.slice(0, 8)}</a>
            </dd>
            <dt mix={[metaTermStyle]}>Lead</dt>
            <dd mix={[metaValStyle]}>{job.leadUserName ?? 'Unassigned'}</dd>
            <dt mix={[metaTermStyle]}>Reviewer</dt>
            <dd mix={[metaValStyle]}>{job.reviewerUserName ?? 'Unassigned'}</dd>
          </dl>
        </section>
      </>
    )

    return (
      <TwoColumnWorkspace
        documentTitle={`Report Rev ${report.revisionNo} · ${job.shipName ?? job.id.slice(0, 8)} · MMS`}
        breadcrumbs={[
          { label: 'Home', href: routes.session.home.href() },
          { label: stream.label, href: streamIndexHref(stream.jobType) },
          { label: `${stream.shortCode} ${job.id.slice(0, 8)}`, href: jobHref },
          { label: `Report Rev ${report.revisionNo}` },
        ]}
        header={header}
        message={message}
        error={error}
        notice={notice}
        rail={rail}
      >
        {admissionGateStatus?.hasAdmission ? (
              <div
                id="report-toca-gate-banner"
                mix={(admissionGateStatus.openHoCount ?? 0) > 0 ? tocaBannerWarnStyle : tocaBannerOkStyle}
              >
                <div>
                  <strong>
                    TOCA / Class Admission ({(admissionGateStatus.entryRoute ?? '').toUpperCase()}
                    {admissionGateStatus.statutoryRoute && admissionGateStatus.statutoryRoute !== 'none'
                      ? ` + ${admissionGateStatus.statutoryRoute.toUpperCase()}`
                      : ''})
                  </strong>{' '}
                  — Status: <span mix={monoTextStyle}>{admissionGateStatus.status}</span>
                  {admissionGateStatus.shipId ? (
                    <>
                      {' · '}
                      <a href={`${routes.ships.detail.href({ id: admissionGateStatus.shipId })}?view=admission`}>
                        Open Admission Command Center
                      </a>
                    </>
                  ) : null}
                </div>
                {(admissionGateStatus.openHoCount ?? 0) > 0 ? (
                  <div>
                    <div>
                      <strong>{admissionGateStatus.openHoCount} mandatory HO TOCA / Plan Approval prerequisite(s)</strong> must be cleared before this report can be approved:
                    </div>
                    <ul mix={tocaBannerListStyle}>
                      {(admissionGateStatus.openHoBlockers ?? []).slice(0, 5).map((b) => (
                        <li key={b.id}>
                          <span mix={monoTextStyle}>[{b.ownerDepartmentType}] {b.procedureCode} {b.clauseReference}</span> — {b.description}
                        </li>
                      ))}
                    </ul>
                  </div>
                ) : (
                  <div>
                    All HO TOCA / Plan Approval prerequisites are clear.
                    {admissionGateStatus.willAutoIssueInterim
                      ? ' Releasing this report will auto-satisfy completed survey blockers and trigger Interim Class (5m) if released by authorized HO/Manager.'
                      : ''}
                    {admissionGateStatus.statutoryRoute === 'pr28' && !admissionGateStatus.flagChangeEffected
                      ? ' Note: Record Change-of-Flag effective date before posting PR28 Full-Term statutory certificates.'
                      : ''}
                    {' '}Record carried-over or onboard-closed losing-society Conditions of Class (CoCs) natively in the Findings tab (type C); active overdue CoCs block report release.
                  </div>
                )}
                <details>
                  <summary>
                    <strong>Transfer Prior Survey Dates (Form G / Form L)</strong> — {priorSurveys.length} recorded
                  </summary>
                  <div>
                    {priorSurveys.length > 0 ? (
                      <table>
                        <thead>
                          <tr>
                            <th>Cert</th>
                            <th>Survey</th>
                            <th>Last Held Date</th>
                            <th>Notes</th>
                            {isEditable ? <th>Action</th> : null}
                          </tr>
                        </thead>
                        <tbody>
                          {priorSurveys.map((ps) => (
                            <tr key={ps.id}>
                              <td><span mix={monoTextStyle}>{ps.cert_code ?? '—'}</span></td>
                              <td><span mix={monoTextStyle}>{ps.survey_code}</span> — {ps.survey_name}</td>
                              <td><span mix={monoTextStyle}>{ps.last_held_date}</span></td>
                              <td>{ps.notes ?? '—'}</td>
                              {isEditable ? (
                                <td>
                                  <form method="post" action={routes.jobReports.priorSurveyDelete.href({ reportId: report.id, priorSurveyId: ps.id })}>
                                    <input type="hidden" name="_csrf" value={csrf} />
                                    <input type="hidden" name="return_to" value={routes.jobReports.detail.href({ reportId: report.id })} />
                                    <button type="submit">Remove</button>
                                  </form>
                                </td>
                              ) : null}
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    ) : null}
                    {isEditable ? (
                      <form method="post" action={routes.jobReports.priorSurveySave.href({ reportId: report.id })}>
                        <input type="hidden" name="_csrf" value={csrf} />
                        <input type="hidden" name="return_to" value={routes.jobReports.detail.href({ reportId: report.id })} />
                        <select name="survey_catalog_id" required>
                          <option value="">Select periodical survey…</option>
                          {surveyCatalog.filter((sc) => sc.is_periodical).map((sc) => (
                            <option key={sc.id} value={String(sc.id)}>
                              {sc.certificate_type_code ? `[${sc.certificate_type_code}] ` : ''}{sc.code} — {sc.name}
                            </option>
                          ))}
                        </select>
                        <input type="date" name="last_held_date" required />
                        <input type="text" name="notes" placeholder="Form G / Form L notes (optional)" />
                        <button type="submit">Save Prior Survey Date</button>
                      </form>
                    ) : null}
                  </div>
                </details>
              </div>
            ) : null}
            {activeTab === 'survey_lines' ? (
          <SurveyLinesPanel
            csrf={csrf}
            reportId={report.id}
            content={content}
            isEditable={isEditable}
            surveyCatalog={surveyCatalog}
            checklistTemplates={checklistTemplates}
            heading={stream.sectionLabels.lines}
          />
        ) : null}

        {activeTab === 'checklists' ? (
          <ChecklistsPanel
            csrf={csrf}
            reportId={report.id}
            content={content}
            isEditable={isEditable}
            isOnboardApproved={report.status === 'onboard_approved'}
            selectedNodeFilter={selectedNodeFilter}
            nodeFilterHref={(nodeId) =>
              nodeId ? `${baseHref}?tab=checklists&node=${nodeId}` : `${baseHref}?tab=checklists`
            }
            heading={stream.sectionLabels.checklists}
          />
        ) : null}

        {activeTab === 'findings' ? (
          <FindingsPanel
            csrf={csrf}
            reportId={report.id}
            content={content}
            isEditable={isEditable}
            heading={stream.sectionLabels.findings}
          />
        ) : null}

        {activeTab === 'certificates' ? (
          <CertificatesPanel
            csrf={csrf}
            reportId={report.id}
            content={content}
            isEditable={isEditable}
            jobType={job.jobType}
            shipFlagCode={shipFlagCode}
            defaultPlaceOfIssue={job.location ?? null}
            surveyCatalog={surveyCatalog}
            certificateTypes={certificateTypes}
            applicabilityDecisions={applicabilityDecisions}
            flagCertMatrices={flagCertMatrices}
            certificateTemplates={certificateTemplates}
            shipCertificateData={shipCertificateData}
            editCertificateLineId={editCertificateLineId}
            editCertificateHref={(lineId) => `${baseHref}?tab=certificates&edit_cert=${lineId}`}
            returnTo={`${baseHref}?tab=certificates`}
            heading={stream.sectionLabels.certificates}
          />
        ) : null}

        {activeTab === 'review' ? (
          <ReviewHistoryPanel
            detail={detail}
            currentHref={`${baseHref}?tab=review`}
            snapshotHref={(revNo) => `${baseHref}?tab=survey_lines&rev=${revNo}`}
          />
        ) : null}
      </TwoColumnWorkspace>
    )
  }
}
