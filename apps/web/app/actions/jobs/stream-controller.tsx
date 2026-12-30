import { parseOptionalInt } from './report/shared.ts'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'
import type { JobType } from '@mms/pgrst-client'

import type { AppContext } from '../../router.ts'
import { routes } from '../../routes.ts'
import { getPgrst, notFoundResponse, render, requireAuth, requireRole } from '../context.ts'
import { parseUuidOrNull } from '../utils.ts'
import { loadSurveyDetail } from '../requests/loaders.ts'
import {
  getStreamConfig,
  resolveWorkspaceSection,
  streamDetailHref,
  type JobWorkspaceSection,
} from '../../jobs/streams.ts'
import type { JobReportDetailPayload } from './report/types.ts'
import { JobsListPage } from './pages/list.tsx'
import { NewJobPage } from './pages/new.tsx'
import type { LinkedClassAdmissionSummary } from '../requests/types.ts'
import {
  detectTocaCofScopeCodes,
  type JobApplicabilitySummary,
} from './components/toca-cof-summary-card.tsx'
import { JobDetailPage } from './pages/detail.tsx'

import { INTERNAL_JOB_ROLES, JOB_WRITE_ROLES } from '../../auth/capabilities.ts'
import { softLoad, softLoadValue } from '../soft-load.ts'

const REPORT_ONLY_SECTIONS = new Set<JobWorkspaceSection>([
  'checklists',
  'findings',
  'surveys',
  'certificates',
  'statement',
])

/**
 * Shared unified Job + Report 2-column workspace loader used by both `/jobs/:id`
 * and the dedicated stream routes (`/surveys/:id`, `/audits/:id`, `/testing/:id`,
 * `/approvals/:id`, `/newbuildings/:id`, `/msjobs/:id`).
 */
export async function renderUnifiedJobDetail(
  context: AppContext,
  id: string,
  expectedJobType?: JobType,
): Promise<Response> {
  let auth = requireAuth(context)
  let client = getPgrst(context)

  let url = context.url ?? new URL(context.request.url)
  let requestedSection: JobWorkspaceSection = resolveWorkspaceSection(url.searchParams.get('section'))
  let selectedRevisionNo = parseOptionalInt(url.searchParams.get('rev'))
  let selectedNodeFilter = parseUuidOrNull(url.searchParams.get('node'))
  let showNotApplicableChecklists = url.searchParams.get('show_na') === '1'
  let rawStageFilter = url.searchParams.get('stage')
  let selectedStageFilter: 'all' | 'before_approval' | 'after_approval' =
    rawStageFilter === 'before_approval' || rawStageFilter === 'after_approval' ? rawStageFilter : 'all'
  let editFindingId = parseUuidOrNull(url.searchParams.get('edit_finding'))
  let editContinuousSurveyId = parseUuidOrNull(url.searchParams.get('edit_cs'))
  let csSchemeFilter = url.searchParams.get('cs_scheme') ?? 'all'
  let csStatusFilter = url.searchParams.get('cs_status') ?? 'all'
  let csSearchQuery = url.searchParams.get('cs_q') ?? ''
  let editSurveyLineId = parseUuidOrNull(url.searchParams.get('edit_survey'))
  let extendSurveyLineId = parseUuidOrNull(url.searchParams.get('extend_survey'))
  let editCertificateLineId = parseUuidOrNull(url.searchParams.get('edit_cert'))
  let replaceCertificateLineId = parseUuidOrNull(url.searchParams.get('replace_cert'))
  let vesselCertificateId = parseUuidOrNull(url.searchParams.get('vessel_cert'))
  let rawCertAction = url.searchParams.get('cert_action')
  let vesselCertificateAction: 'EN' | 'S' | 'EX' | 'W' | null =
    rawCertAction === 'EN' || rawCertAction === 'S' || rawCertAction === 'EX' || rawCertAction === 'W'
      ? rawCertAction
      : null
  let vesselFindingId = parseUuidOrNull(url.searchParams.get('vessel_finding'))
  let rawFindingAction = url.searchParams.get('finding_action')
  let vesselFindingAction: 'close' | 'postpone' | 'amend' | null =
    rawFindingAction === 'close' || rawFindingAction === 'postpone' || rawFindingAction === 'amend'
      ? rawFindingAction
      : null
  let message = url.searchParams.get('message') ?? undefined
  let error = url.searchParams.get('error') ?? undefined

  let detail = await client.rpc('job_detail', { p_job_id: id })
  if (!detail) return notFoundResponse(context, 'Job not found')

  // If accessed via a stream-specific URL that doesn't match the job's actual stream,
  // redirect cleanly to the canonical stream URL preserving query params.
  if (expectedJobType && detail.job.job_type !== expectedJobType) {
    let qs = url.search ? url.search.slice(1) : undefined
    return redirect(streamDetailHref(detail.job.job_type, id, qs))
  }

  let hasOpenReport = Boolean(detail.job.current_report_id && auth.kind === 'internal')
  let activeSection: JobWorkspaceSection =
    !hasOpenReport && REPORT_ONLY_SECTIONS.has(requestedSection) ? 'job_info' : requestedSection

  let isInternal = auth.kind === 'internal'
  let shipId = detail.job.ship_id
  let orgId = detail.job.org_id

  // Section-scoped flags: fetch only what the active section (or left-rail counters) needs
  const ASSIGNABLE_STAFF_ROLES = new Set([
    'int_coordinator',
    'int_manager',
    'int_surveyor',
    'int_auditor',
    'int_sysadmin',
  ])
  let canLoadAssignableStaff = isInternal && ASSIGNABLE_STAFF_ROLES.has(auth.activeRole)
  let needAssignableStaff =
    canLoadAssignableStaff &&
    (activeSection === 'job_info' || activeSection === 'participants' || activeSection === 'approval')
  let needQualificationsCatalog = isInternal && activeSection === 'training_audit'
  let needStaffDirectory = isInternal && (activeSection === 'participants' || activeSection === 'training_audit')
  let needShipDetail = Boolean(shipId && (activeSection === 'ship_info' || activeSection === 'certificates'))
  let needShipSurveyAudits = Boolean(
    shipId &&
      (activeSection === 'scope' ||
        activeSection === 'findings' ||
        activeSection === 'surveys' ||
        activeSection === 'certificates'),
  )
  let needOpenShipFindings = Boolean(shipId && activeSection === 'findings')
  let needShipBreakdownNodes = Boolean(shipId && activeSection === 'findings')
  let needSurveyCatalog =
    isInternal &&
    (activeSection === 'job_info' ||
      activeSection === 'scope' ||
      activeSection === 'surveys' ||
      activeSection === 'certificates')
  let needAmendmentReasons = hasOpenReport && activeSection === 'approval'
  let needCertificateCatalogs = hasOpenReport && activeSection === 'certificates'
  let needChecklistTemplates = hasOpenReport && (activeSection === 'scope' || activeSection === 'surveys')

  let degradedLabels: string[] = []
  let [
    assignableStaffRes,
    qualificationsCatalogRes,
    staffDirectoryRes,
    sourceRequestDetail,
    reportDetail,
    shipRows,
    shipCertificates,
    shipSurveyAudits,
    openShipFindings,
    latestJobs,
    continuousSurveyItems,
    shipBreakdownNodes,
    surveyCatalog,
    amendmentReasons,
    certificateTypes,
    checklistTemplates,
    certificateTemplates,
    shipCertificateData,
    certApplicabilityAssessments,
  ] = await Promise.all([
    needAssignableStaff
      ? softLoad(context, 'assignable staff', () => client.rpc('job_assignable_staff', { p_job_id: id }), [])
      : Promise.resolve({ data: [], degraded: false }),
    needQualificationsCatalog
      ? softLoad(context, 'qualifications catalog', () => client.select('qual_matrix_rows', { active: 'eq.true', order: 'section.asc,sort_order.asc' }), [])
      : Promise.resolve({ data: [], degraded: false }),
    needStaffDirectory
      ? softLoad(context, 'staff directory', () => client.select('user_directory', { order: 'display_name.asc' }), [])
      : Promise.resolve({ data: [], degraded: false }),
    detail.job.survey_request_id
      ? softLoadValue(context, 'loadSurveyDetail', () => loadSurveyDetail(client, detail.job.survey_request_id!, {
          includeStations: false,
          includeAudit: false,
        }), null, degradedLabels)
      : Promise.resolve(null),
    hasOpenReport
      ? (softLoadValue(context, 'job_report_detail', () => client
          .rpc('job_report_detail', { p_job_report_id: detail.job.current_report_id! }), null, degradedLabels) as Promise<JobReportDetailPayload | null>)
      : Promise.resolve(null),
    needShipDetail
      ? softLoadValue(context, 'ships', () => client.select('ships', { id: `eq.${shipId}`, limit: '1' }), [], degradedLabels)
      : Promise.resolve([]),
    shipId
      ? softLoadValue(context, 'ship_certificates', () => client
          .select('ship_certificates', {
            ship_id: `eq.${shipId}`,
            is_active: 'eq.true',
            order: 'expiry_date.asc',
          }), [], degradedLabels)
      : Promise.resolve([]),
    needShipSurveyAudits
      ? softLoadValue(context, 'ship_survey_audits', () => client
          .select('ship_survey_audits', {
            ship_id: `eq.${shipId}`,
            is_active: 'eq.true',
            order: 'due_date.asc',
          }), [], degradedLabels)
      : Promise.resolve([]),
    needOpenShipFindings
      ? softLoadValue(context, 'ship_finding_comments', () => client
          .select('ship_finding_comments', {
            ship_id: `eq.${shipId}`,
            is_active: 'eq.true',
            status: 'in.(A,O,P)',
            order: 'due_date.asc',
          }), [], degradedLabels)
      : Promise.resolve([]),
    shipId || orgId
      ? softLoadValue(context, 'jobs', () => client
          .select('jobs', {
            ...(shipId ? { ship_id: `eq.${shipId}` } : { org_id: `eq.${orgId}` }),
            id: `neq.${detail.job.id}`,
            order: 'created_at.desc',
            limit: '5',
          }), [], degradedLabels)
      : Promise.resolve([]),
    shipId
      ? softLoadValue(context, 'ship_breakdown_survey_items', () => client
          .select('ship_breakdown_survey_items', {
            ship_id: `eq.${shipId}`,
            status: 'eq.active',
            order: 'effective_due_date.asc',
          }), [], degradedLabels)
      : Promise.resolve([]),
    needShipBreakdownNodes
      ? softLoadValue(context, 'ship_breakdown_nodes', () => client
          .select('ship_breakdown_nodes', {
            ship_id: `eq.${shipId}`,
            status: 'eq.active',
            order: 'sort_order.asc,code.asc',
          }), [], degradedLabels)
      : Promise.resolve([]),
    needSurveyCatalog
      ? softLoadValue(context, 'survey_audit_catalog', () => client.select('survey_audit_catalog', { order: 'name.asc,code.asc' }), [], degradedLabels)
      : Promise.resolve([]),
    needAmendmentReasons
      ? softLoadValue(context, 'report_amendment_reasons', () => client.select('report_amendment_reasons', { is_active: 'eq.true', order: 'code.asc' }), [], degradedLabels)
      : Promise.resolve([]),
    needCertificateCatalogs
      ? softLoadValue(context, 'certificate_types', () => client.select('certificate_types', { order: 'code.asc' }), [], degradedLabels)
      : Promise.resolve([]),
    needChecklistTemplates
      ? softLoadValue(context, 'checklist_templates', () => client.select('checklist_templates', { is_active: 'eq.true', order: 'code.asc' }), [], degradedLabels)
      : Promise.resolve([]),
    needCertificateCatalogs
      ? softLoadValue(context, 'certificate_templates', () => client
          .select('certificate_templates', { status: 'eq.published', order: 'cert_code.asc,code.asc' }), [], degradedLabels)
      : Promise.resolve([]),
    needCertificateCatalogs && shipId
      ? softLoadValue(context, 'ship_certificate_data', () => client
          .select('ship_certificate_data', { ship_id: `eq.${shipId}`, order: 'cert_code.asc' }), [], degradedLabels)
      : Promise.resolve([]),
    needCertificateCatalogs && shipId
      ? softLoadValue(context, 'ship_applicability_assessments', () => client
          .select('ship_applicability_assessments', { ship_id: `eq.${shipId}`, order: 'revision_no.desc', limit: '1' }), [], degradedLabels)
      : Promise.resolve([]),
  ])

  let certShipFlagCode = shipRows?.[0]?.flag_code ?? null
  let latestCertAssessmentId = certApplicabilityAssessments?.[0]?.id ?? null
  let [applicabilityDecisions, flagCertMatrices] = needCertificateCatalogs
    ? await Promise.all([
        latestCertAssessmentId
          ? softLoadValue(context, 'ship_applicability_decisions', () => client
              .select('ship_applicability_decisions', {
                assessment_id: `eq.${latestCertAssessmentId}`,
                target_kind: 'eq.certificate',
                order: 'target_code.asc',
              }), [], degradedLabels)
          : Promise.resolve([]),
        certShipFlagCode
          ? softLoadValue(context, 'flag_cert_matrices', () => client
              .select('flag_cert_matrices', {
                flag_code: `eq.${certShipFlagCode}`,
                instrument_status: 'eq.active',
                order: 'cert_code.asc',
              }), [], degradedLabels)
          : Promise.resolve([]),
      ])
    : [[], []]

  let assignableStaff = assignableStaffRes.data
  let qualificationsCatalog = qualificationsCatalogRes.data
  let staffDirectory = staffDirectoryRes.data

  // If report fetch failed despite current_report_id, fall back safely to job_info
  if (!reportDetail && REPORT_ONLY_SECTIONS.has(activeSection)) {
    activeSection = 'job_info'
  }

  let tocaCofScopeCodes =
    isInternal && shipId && activeSection === 'job_info'
      ? detectTocaCofScopeCodes(detail.surveyLines || [], surveyCatalog || [])
      : []

  let applicabilitySummary: JobApplicabilitySummary | null = null
  let classAdmission: LinkedClassAdmissionSummary | null =
    tocaCofScopeCodes.length > 0 ? (sourceRequestDetail?.classAdmission ?? null) : null

  if (tocaCofScopeCodes.length > 0 && shipId && auth.kind === 'internal') {
    let [applicabilityAssessments, fallbackAdmissionAssessments] = await Promise.all([
      softLoadValue(context, 'ship_applicability_assessments', () => client
        .select('ship_applicability_assessments', {
          ship_id: `eq.${shipId}`,
          order: 'revision_no.desc',
          limit: '1',
        }), [], degradedLabels),
      classAdmission
        ? Promise.resolve([])
        : softLoadValue(context, 'class_admission_assessments', () => client
            .select('class_admission_assessments', {
              ship_id: `eq.${shipId}`,
              order: 'assessment_revision.desc',
              limit: '1',
            }), [], degradedLabels),
    ])

    let latestApp = applicabilityAssessments?.[0] ?? null
    let fallbackAdm = !classAdmission ? (fallbackAdmissionAssessments?.[0] ?? null) : null

    let [appDecisions, fallbackAdmRequirements] = await Promise.all([
      latestApp
        ? softLoadValue(context, 'ship_applicability_decisions', () => client
            .select('ship_applicability_decisions', {
              assessment_id: `eq.${latestApp.id}`,
              order: 'target_code.asc',
            }), [], degradedLabels)
        : Promise.resolve([]),
      fallbackAdm
        ? softLoadValue(context, 'class_admission_requirements', () => client
            .select('class_admission_requirements', {
              assessment_id: `eq.${fallbackAdm.id}`,
              order: 'owner_department_type.asc,blocks_stage.asc,requirement_code.asc',
            }), [], degradedLabels)
        : Promise.resolve([]),
    ])

    if (latestApp) {
      let counts = { required: 0, conditional: 0, undetermined: 0, notApplicable: 0 }
      for (let row of appDecisions || []) {
        if (row.decision === 'REQUIRED') counts.required += 1
        else if (row.decision === 'CONDITIONAL') counts.conditional += 1
        else if (row.decision === 'UNDETERMINED') counts.undetermined += 1
        else if (row.decision === 'NOT_APPLICABLE') counts.notApplicable += 1
      }
      applicabilitySummary = { assessment: latestApp, counts }
    }

    if (!classAdmission && fallbackAdm) {
      classAdmission = {
        assessment: fallbackAdm,
        requirements: fallbackAdmRequirements || [],
      }
    }
  }

  return render(
    context,
    <JobDetailPage
      csrf={getCsrfToken(context)}
      role={auth.activeRole}
      userId={auth.userId}
      job={detail.job}
      activeSection={activeSection}
      selectedRevisionNo={selectedRevisionNo}
      selectedNodeFilter={selectedNodeFilter}
      showNotApplicableChecklists={showNotApplicableChecklists}
      selectedStageFilter={selectedStageFilter}
      editFindingId={editFindingId}
      editContinuousSurveyId={editContinuousSurveyId}
      csSchemeFilter={csSchemeFilter}
      csStatusFilter={csStatusFilter}
      csSearchQuery={csSearchQuery}
      editSurveyLineId={editSurveyLineId}
      extendSurveyLineId={extendSurveyLineId}
      editCertificateLineId={editCertificateLineId}
      replaceCertificateLineId={replaceCertificateLineId}
      vesselCertificateId={vesselCertificateId}
      vesselCertificateAction={vesselCertificateAction}
      vesselFindingId={vesselFindingId}
      vesselFindingAction={vesselFindingAction}
      shipDetail={shipRows?.[0] ?? null}
      shipCertificates={shipCertificates || []}
      shipSurveyAudits={shipSurveyAudits || []}
      openShipFindings={openShipFindings || []}
      latestJobs={latestJobs || []}
      continuousSurveyItems={continuousSurveyItems || []}
      shipBreakdownNodes={shipBreakdownNodes || []}
      surveyLines={detail.surveyLines || []}
      sourceRequest={sourceRequestDetail?.request ?? null}
      sourceRequestVersions={sourceRequestDetail?.versions ?? []}
      participants={detail.participants || []}
      reviews={detail.reviews || []}
      attendanceRecords={detail.attendanceRecords || []}
      billingMilestones={detail.billingMilestones || []}
      childJobs={detail.childJobs || []}
      versions={detail.versions || []}
      auditEvents={detail.auditEvents || []}
      assignableStaff={Array.isArray(assignableStaff) ? assignableStaff : []}
      qualificationsCatalog={qualificationsCatalog || []}
      staffDirectory={staffDirectory || []}
      reportDetail={reportDetail}
      amendmentReasons={amendmentReasons || []}
      surveyCatalog={surveyCatalog || []}
      certificateTypes={certificateTypes || []}
      applicabilityDecisions={applicabilityDecisions || []}
      flagCertMatrices={flagCertMatrices || []}
      certificateTemplates={certificateTemplates || []}
      shipCertificateData={shipCertificateData || []}
      checklistTemplates={checklistTemplates || []}
      tocaCofScopeCodes={tocaCofScopeCodes}
      applicabilitySummary={applicabilitySummary}
      classAdmission={classAdmission}
      message={message}
      error={error}
    />,
  )
}

type StreamRouteMap =
  | typeof routes.surveys
  | typeof routes.audits
  | typeof routes.testing
  | typeof routes.approvals
  | typeof routes.newbuildings
  | typeof routes.msjobs

export function createStreamController(routeGroup: StreamRouteMap, jobType: JobType) {
  let stream = getStreamConfig(jobType)

  return createController(routeGroup, {
    actions: {
      async index(context) {
        let auth = requireRole(context, INTERNAL_JOB_ROLES)
        let client = getPgrst(context)
        let jobs = await client.select('jobs', {
          job_type: `eq.${jobType}`,
          order: 'created_at.desc',
          limit: '100',
        })
        return render(
          context,
          <JobsListPage
            role={auth.activeRole}
            jobs={jobs || []}
            currentType={jobType}
            stream={stream}
          />,
        )
      },

      async new(context) {
        requireRole(context, JOB_WRITE_ROLES)
        let client = getPgrst(context)
        let url = context.url ?? new URL(context.request.url)
        let defaultParentJobId = parseUuidOrNull(url.searchParams.get('parent_job_id')) ?? undefined

        let [ships, orgs, units, parentJobs] = await Promise.all([
          client.select('ships', { order: 'name.asc' }),
          client.select('organizations', { order: 'name.asc' }),
          client.select('org_units', { active: 'eq.true', order: 'name.asc' }),
          client.select('jobs', { job_type: 'eq.newbuilding', order: 'created_at.desc', limit: '50' }),
        ])

        return render(
          context,
          <NewJobPage
            csrf={getCsrfToken(context)}
            defaultJobType={jobType}
            defaultParentJobId={defaultParentJobId}
            ships={ships || []}
            orgs={orgs || []}
            units={units || []}
            parentJobs={parentJobs || []}
          />,
        )
      },

      async detail(context) {
        let id = parseUuidOrNull(context.params.id)
        if (!id) throw notFoundResponse(context)
        return renderUnifiedJobDetail(context, id, jobType)
      },
    },
  })
}

export const surveysController = createStreamController(routes.surveys, 'survey')
export const auditsController = createStreamController(routes.audits, 'audit')
export const testingController = createStreamController(routes.testing, 'mc_testing')
export const approvalsController = createStreamController(routes.approvals, 'pac')
export const newbuildingsController = createStreamController(routes.newbuildings, 'newbuilding')
export const msjobsController = createStreamController(routes.msjobs, 'manual_support')
