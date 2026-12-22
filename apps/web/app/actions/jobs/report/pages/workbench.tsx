import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  CertificateTemplateRow,
  CertificateTypeRow,
  ReportAmendmentReasonRow,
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
  certificateTypes: CertificateTypeRow[]
  certificateTemplates?: CertificateTemplateRow[]
  shipCertificateData?: ShipCertificateDataRow[]
  checklistTemplates: ChecklistTemplateRow[]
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
      certificateTypes,
      certificateTemplates = [],
      shipCertificateData = [],
      checklistTemplates,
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
            certificateTypes={certificateTypes}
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
