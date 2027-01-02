import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  DocumentVersionRow,
  PaCommentResponsesRow,
  PaCommentsRow,
  PaConstructionContractsRow,
  PaConsultationsRow,
  PaDocumentRevisionsRow,
  PaDocumentsRow,
  PaLetterItemsRow,
  PaLettersRow,
  PaProjectDisciplinesRow,
  PaProjectPartiesRow,
  PaProjectVesselsRow,
  PaProjectsRow,
  PaSubmissionsRow,
  PaSurveyAttentionRow,
} from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import { PaginationBar } from '../../components/pagination-bar.tsx'
import { StaffPicker } from '../../public/staff-picker.tsx'
import type { PaginationState } from '../../../lib/pagination.ts'
import { routes } from '../../../routes.ts'
import {
  buildDrawingWorkflowMap,
  buildLetterReadinessMap,
  filterProjectComments,
  findActiveSubmissions,
  getAllowedProjectStatusTransitions,
  getEligibleRevisionsForDraftLetter,
  isCommentOpen,
  isSiteSurveyorFollowupComment,
  isSodBlockedForLetterIssue,
  normalizeCommentFilter,
  normalizePlanApprovalView,
  type CommentFilterKey,
  type DrawingStatusKey,
  type PlanApprovalTab,
  type PlanApprovalView,
  type WorkflowTone,
} from '../workflow.ts'
import {
  alertBannerStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  compactActionLinkStyle,
  dataTableStyle,
  emptyStateStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  monoTextStyle,
  pageShellStyle,
  panelCardStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'

export type { PlanApprovalTab, PlanApprovalView }

export interface PaUploadedFileRow extends DocumentVersionRow {
  doc_type: string
  doc_title: string
}

export interface PlanApprovalDetailProps {
  role: string
  currentUserId?: string | null
  csrfToken: string
  tab: PlanApprovalTab
  project: PaProjectsRow
  parties: PaProjectPartiesRow[]
  contracts: PaConstructionContractsRow[]
  vessels: PaProjectVesselsRow[]
  projectDisciplines: PaProjectDisciplinesRow[]
  documents: PaDocumentsRow[]
  paginatedDocuments?: PaDocumentsRow[]
  documentsPagination?: PaginationState
  disciplineFilter?: string
  statusFilter?: string
  searchQuery?: string
  commentFilter?: CommentFilterKey
  filesByPaDocumentId?: Record<string, PaUploadedFileRow[]>
  submissions: PaSubmissionsRow[]
  revisions: PaDocumentRevisionsRow[]
  comments: PaCommentsRow[]
  commentResponses: PaCommentResponsesRow[]
  consultations: PaConsultationsRow[]
  letters: PaLettersRow[]
  letterItems: PaLetterItemsRow[]
  surveyAttention: PaSurveyAttentionRow[]
  disciplines: ReadonlyArray<{ code: string; label: string }>
  availableShips: Array<{ id: string; name: string; imo_number: string | null; yard_hull_no: string | null }>
  flashMessage?: string | null
  errorMessage?: string | null
}

const navBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.5rem',
  marginBottom: '1rem',
  borderBottom: '1px solid var(--line)',
  paddingBottom: '0.6rem',
})

const navLinkStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.4rem',
  padding: '0.45rem 0.9rem',
  borderRadius: '7px',
  textDecoration: 'none',
  fontWeight: 600,
  fontSize: '0.9rem',
  color: 'var(--ink)',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
})

const activeNavLinkStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.4rem',
  padding: '0.45rem 0.9rem',
  borderRadius: '7px',
  textDecoration: 'none',
  fontWeight: 600,
  fontSize: '0.9rem',
  color: 'var(--panel)',
  border: '1px solid var(--ink)',
  backgroundColor: 'var(--ink)',
})

const navCountStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minWidth: '20px',
  height: '20px',
  padding: '0 0.4rem',
  borderRadius: '999px',
  fontSize: '0.74rem',
  fontWeight: 700,
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  border: '1px solid var(--line-strong)',
})

const actionStripStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem',
  padding: '0.8rem 1rem',
  borderRadius: '9px',
  border: '1px solid var(--info-line, #bfdbfe)',
  backgroundColor: 'var(--info-bg, #eff6ff)',
  color: 'var(--ink)',
})

const warnStripStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem',
  padding: '0.8rem 1rem',
  borderRadius: '9px',
  border: '1px solid var(--warn-line, #fde68a)',
  backgroundColor: 'var(--warn-bg, #fffbeb)',
  color: 'var(--ink)',
})

const inlineFormStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.55rem',
  alignItems: 'center',
  marginBottom: '0.9rem',
})

const inputStyle = css({
  minBlockSize: '36px',
  padding: '0.4rem 0.6rem',
  border: '1px solid var(--line-strong)',
  borderRadius: '6px',
  fontSize: '0.88rem',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
})

const btnStyle = css({
  minBlockSize: '36px',
  padding: '0.4rem 0.9rem',
  backgroundColor: 'var(--ink)',
  color: 'var(--panel)',
  border: '1px solid transparent',
  borderRadius: '6px',
  fontWeight: 600,
  fontSize: '0.86rem',
  cursor: 'pointer',
  textDecoration: 'none',
  display: 'inline-flex',
  alignItems: 'center',
})

const secondaryBtnStyle = css({
  minBlockSize: '32px',
  padding: '0.28rem 0.7rem',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  border: '1px solid var(--line-strong)',
  borderRadius: '6px',
  fontWeight: 600,
  fontSize: '0.82rem',
  textDecoration: 'none',
  display: 'inline-flex',
  alignItems: 'center',
  cursor: 'pointer',
})

const okBannerStyle = css({
  padding: '0.75rem 1rem',
  borderRadius: '8px',
  backgroundColor: 'var(--ok-bg, #ecfdf5)',
  color: 'var(--ok-ink, #065f46)',
  border: '1px solid var(--ok-line, #a7f3d0)',
  marginBottom: '1rem',
  fontWeight: 500,
})

const sectionStackStyle = css({
  display: 'grid',
  gap: '1.15rem',
})

const pillBaseStyle = css({
  display: 'inline-block',
  padding: '0.15rem 0.55rem',
  borderRadius: '999px',
  fontSize: '0.76rem',
  fontWeight: 600,
  textTransform: 'uppercase',
})

const mutedHintStyle = css({
  fontSize: '0.82rem',
  color: 'var(--muted)',
  margin: '0.2rem 0 0.65rem',
})

const artifactLineStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.35rem',
  marginBottom: '0.2rem',
})

const docLinkStyle = css({
  color: 'var(--ink)',
  fontWeight: 700,
  textDecoration: 'none',
  '&:hover': {
    textDecoration: 'underline',
  },
})

const disabledBtnStyle = css({
  minBlockSize: '34px',
  padding: '0.35rem 0.8rem',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--muted)',
  border: '1px solid var(--line)',
  borderRadius: '6px',
  fontWeight: 600,
  fontSize: '0.84rem',
  cursor: 'not-allowed',
  opacity: 0.7,
})

const registerPanelStyle = css({
  border: '1px solid var(--line-strong)',
  borderLeft: '4px solid var(--ink)',
  borderRadius: '8px',
  padding: '0.85rem 1rem',
  backgroundColor: 'var(--panel)',
  marginBottom: '1rem',
})

const registerPanelHeaderStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'baseline',
  justifyContent: 'space-between',
  gap: '0.5rem',
  marginBottom: '0.6rem',
})

const subPanelTitleStyle = css({
  margin: 0,
  fontSize: '0.96rem',
  fontWeight: 700,
  color: 'var(--ink)',
})

const subPanelCaptionStyle = css({
  fontSize: '0.8rem',
  color: 'var(--muted)',
})

const compactFormStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.55rem',
  alignItems: 'center',
})

const filterToolbarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.55rem',
  alignItems: 'center',
  padding: '0.65rem 0.85rem',
  marginBottom: '0.75rem',
  borderRadius: '7px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

const toolbarLabelStyle = css({
  fontSize: '0.76rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
  color: 'var(--muted)',
  marginRight: '0.2rem',
})

const filterPillBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.45rem',
  marginBottom: '0.9rem',
})

const filterPillStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.35rem',
  padding: '0.3rem 0.7rem',
  borderRadius: '999px',
  fontSize: '0.82rem',
  fontWeight: 600,
  textDecoration: 'none',
  color: 'var(--ink)',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
})

const activeFilterPillStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.35rem',
  padding: '0.3rem 0.7rem',
  borderRadius: '999px',
  fontSize: '0.82rem',
  fontWeight: 600,
  textDecoration: 'none',
  color: 'var(--panel)',
  border: '1px solid var(--ink)',
  backgroundColor: 'var(--ink)',
})

const commentCardStyle = css({
  border: '1px solid var(--line)',
  borderRadius: '8px',
  padding: '0.85rem 1rem',
  marginBottom: '0.75rem',
  backgroundColor: 'var(--panel)',
})

const commentHeaderRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
  marginBottom: '0.35rem',
})

const wideInputStyle = css({
  minBlockSize: '36px',
  padding: '0.4rem 0.6rem',
  border: '1px solid var(--line-strong)',
  borderRadius: '6px',
  fontSize: '0.88rem',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  flex: '1 1 240px',
})

const draftLetterCardStyle = css({
  border: '1px solid var(--line-strong)',
  borderRadius: '9px',
  backgroundColor: 'var(--panel)',
  padding: '1rem 1.15rem',
  display: 'grid',
  gap: '0.9rem',
})

const draftLetterHeaderStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'flex-start',
  justifyContent: 'space-between',
  gap: '0.65rem',
  borderBottom: '1px solid var(--line)',
  paddingBottom: '0.65rem',
})

const letterSubPanelStyle = css({
  border: '1px solid var(--line)',
  borderRadius: '7px',
  padding: '0.75rem 0.9rem',
  backgroundColor: 'var(--panel-subtle)',
  display: 'grid',
  gap: '0.65rem',
})

const fieldGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(210px, 1fr))',
  gap: '0.65rem',
  alignItems: 'end',
})

const fieldStackStyle = css({
  display: 'grid',
  gap: '0.25rem',
})

const fieldLabelStyle = css({
  fontSize: '0.78rem',
  fontWeight: 600,
  color: 'var(--ink)',
})

const savRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.65rem',
  paddingTop: '0.45rem',
  borderTop: '1px dashed var(--line)',
})

const checkboxLabelStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.4rem',
  fontSize: '0.84rem',
  fontWeight: 600,
  color: 'var(--ink)',
  cursor: 'pointer',
})

const releaseFooterStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'end',
  justifyContent: 'space-between',
  gap: '0.75rem',
  paddingTop: '0.75rem',
  borderTop: '1px solid var(--line)',
})

const releaseFormStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'end',
  gap: '0.6rem',
  flex: '1 1 320px',
})

const dangerTextBtnStyle = css({
  minBlockSize: '28px',
  padding: '0.2rem 0.55rem',
  backgroundColor: 'var(--panel)',
  color: 'var(--danger-ink, #991b1b)',
  border: '1px solid var(--danger-line, #fecaca)',
  borderRadius: '5px',
  fontWeight: 600,
  fontSize: '0.78rem',
  cursor: 'pointer',
})

function toneBadge(tone: WorkflowTone) {
  switch (tone) {
    case 'success':
      return badgeToneStyles.success
    case 'info':
      return badgeToneStyles.info
    case 'warn':
      return badgeToneStyles.warn
    case 'danger':
      return badgeToneStyles.danger
    default:
      return badgeToneStyles.neutral
  }
}

function determinationTone(det: string | null | undefined) {
  if (det === 'approved') return badgeToneStyles.success
  if (det === 'approved_with_comments' || det === 'examined_no_objection' || det === 'noted_for_information') {
    return badgeToneStyles.info
  }
  if (det === 'rejected' || det === 'not_approved' || det === 'returned_for_resubmission') {
    return badgeToneStyles.danger
  }
  return badgeToneStyles.warn
}

function formatDetermination(det: string | null | undefined): string {
  if (!det) return '—'
  return det.replace(/_/g, ' ')
}

const STATUS_FILTER_OPTIONS: Array<{ value: '' | DrawingStatusKey; label: string }> = [
  { value: '', label: 'All statuses' },
  { value: 'awaiting_upload', label: 'Awaiting Upload' },
  { value: 'in_draft', label: 'Draft Upload' },
  { value: 'submitted', label: 'Submitted' },
  { value: 'under_review', label: 'Under Review' },
  { value: 'comments_open', label: 'Comments Open' },
  { value: 'ready_for_letter', label: 'Ready for Letter' },
  { value: 'approved', label: 'Approved / Released' },
  { value: 'returned', label: 'Returned / Rejected' },
]

export function PlanApprovalDetailPage(handle: Handle<PlanApprovalDetailProps>) {
  return () => {
    let {
      role,
      currentUserId = null,
      csrfToken,
      tab,
      project,
      parties,
      contracts,
      vessels,
      projectDisciplines,
      documents,
      paginatedDocuments,
      documentsPagination,
      disciplineFilter = '',
      statusFilter = '',
      searchQuery = '',
      commentFilter = 'all_open',
      submissions,
      revisions,
      comments,
      commentResponses,
      letters,
      letterItems,
      surveyAttention,
      disciplines,
      availableShips,
      flashMessage,
      errorMessage,
    } = handle.props

    let projectId = project.id ?? ''
    let isInternal = role.startsWith('int_')
    let canManage = role === 'int_coordinator' || role === 'int_manager'
    let canReview = role === 'int_surveyor' || role === 'int_manager' || role === 'int_coordinator'
    let baseHref = routes.planApproval.detail.href({ id: projectId })
    let activeView: PlanApprovalView = normalizePlanApprovalView(tab)

    let drawingWorkflowMap = buildDrawingWorkflowMap({
      documents,
      revisions,
      comments,
      letters,
      letterItems,
    })
    let letterReadinessMap = buildLetterReadinessMap({
      letters,
      letterItems,
      comments,
    })
    let { readyDrafts, awaitingAck } = findActiveSubmissions(submissions)

    let draftLetters = letters.filter((l) => l.status === 'draft')
    let stagedCount = Array.from(drawingWorkflowMap.values()).filter((w) => w.statusKey === 'ready_for_letter').length
    let openCommentsCount = comments.filter(isCommentOpen).length
    let blockingNcCommentsCount = comments.filter((c) => isCommentOpen(c) && c.severity === 'non_conformity').length
    let respondedCommentsCount = comments.filter((c) => c.status === 'responded').length
    let savCommentsCount = comments.filter(isSiteSurveyorFollowupComment).length
    let activeCommentFilter: CommentFilterKey = normalizeCommentFilter(commentFilter)
    let filteredProjectComments = filterProjectComments(comments, activeCommentFilter)
    let pendingSavCount = surveyAttention.filter((s) => s.status === 'pending').length
    let unassignedDiscCount = projectDisciplines.filter(
      (d) => d.status === 'open' && (!d.lead_user_id || !d.reviewer_user_id),
    ).length

    let visibleDocuments = paginatedDocuments ?? documents

    let issuedLetters = letters.filter((l) => l.status !== 'draft')
    let disciplineById = new Map<string, PaProjectDisciplinesRow>()
    for (let pd of projectDisciplines) {
      if (pd.id) disciplineById.set(pd.id, pd)
    }

    let docById = new Map<string, PaDocumentsRow>()
    for (let d of documents) {
      if (d.id) docById.set(d.id, d)
    }
    let revisionById = new Map<string, PaDocumentRevisionsRow>()
    for (let r of revisions) {
      if (r.id) revisionById.set(r.id, r)
    }

    let commentsByRevisionId = new Map<string, PaCommentsRow[]>()
    for (let c of comments) {
      if (!c.revision_id) continue
      let bucket = commentsByRevisionId.get(c.revision_id) ?? []
      bucket.push(c)
      commentsByRevisionId.set(c.revision_id, bucket)
    }

    let navItems: Array<{ id: PlanApprovalView; label: string; count?: number }> = [
      { id: 'drawings', label: 'Drawing Register', count: documents.length },
      { id: 'comments', label: 'Open Comments', count: openCommentsCount || undefined },
      { id: 'letters', label: 'Approval Letters & Release', count: draftLetters.length || undefined },
      { id: 'handover', label: 'Survey Handover (SAV)', count: pendingSavCount || undefined },
      { id: 'setup', label: 'Project Setup & Team', count: canManage && unassignedDiscCount > 0 ? unassignedDiscCount : undefined },
    ]

    return (
      <Document title={`${project.project_no ?? 'Project'} — Plan Approval | MMS`}>
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.planApproval.index.href()}>Plan Approval</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">{project.project_no}</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>
                <span mix={monoTextStyle}>{project.project_no}</span> — {project.title}
              </h1>
              <p mix={heroSubtitleStyle}>
                Kind: {project.project_kind} · PAC: {project.handling_unit_name ?? project.handling_unit_code ?? '—'} ·
                Office: {project.office_unit_name ?? project.office_unit_code ?? '—'} · Status: {project.status}
              </p>
            </div>
          </header>

          {flashMessage ? (
            <p role="status" mix={okBannerStyle}>
              {flashMessage}
            </p>
          ) : null}
          {errorMessage ? (
            <p role="alert" mix={alertBannerStyle}>
              {errorMessage}
            </p>
          ) : null}

          <nav aria-label="Plan approval sections" mix={navBarStyle}>
            {navItems.map((item) => (
              <a
                key={item.id}
                href={`${baseHref}?tab=${item.id}`}
                aria-current={activeView === item.id ? 'page' : undefined}
                mix={activeView === item.id ? activeNavLinkStyle : navLinkStyle}
              >
                <span>{item.label}</span>
                {item.count != null ? <span mix={navCountStyle}>{item.count}</span> : null}
              </a>
            ))}
          </nav>

          {activeView === 'drawings' ? (
            <div mix={sectionStackStyle}>
              {readyDrafts.length > 0 && readyDrafts[0].id ? (
                <section mix={actionStripStyle}>
                  <div>
                    <strong>Draft Transmittal #{readyDrafts[0].submission_no} ready to submit.</strong>{' '}
                    <span>
                      {readyDrafts[0].revision_count ?? 0} drawing revision(s) attached. Submit to send to the Plan Approval Centre for review.
                    </span>
                  </div>
                  <form
                    method="post"
                    action={routes.planApproval.submissionSubmit.href({ id: projectId, subId: readyDrafts[0].id })}
                  >
                    <input type="hidden" name="_csrf" value={csrfToken} />
                    <input type="hidden" name="row_version" value={String(readyDrafts[0].row_version ?? 1)} />
                    <input type="hidden" name="return_to" value={`${baseHref}?tab=drawings`} />
                    <button type="submit" mix={btnStyle}>
                      Submit Transmittal #{readyDrafts[0].submission_no}
                    </button>
                  </form>
                </section>
              ) : null}

              {isInternal && awaitingAck.length > 0 && awaitingAck[0].id ? (
                <section mix={warnStripStyle}>
                  <div>
                    <strong>Client Transmittal #{awaitingAck[0].submission_no} awaiting acknowledgment.</strong>{' '}
                    <span>Acknowledge to open its drawings for technical review and approval letter staging.</span>
                  </div>
                  <form
                    method="post"
                    action={routes.planApproval.submissionAcknowledge.href({ id: projectId, subId: awaitingAck[0].id })}
                  >
                    <input type="hidden" name="_csrf" value={csrfToken} />
                    <input type="hidden" name="row_version" value={String(awaitingAck[0].row_version ?? 1)} />
                    <input type="hidden" name="return_to" value={`${baseHref}?tab=drawings`} />
                    <button type="submit" mix={btnStyle}>
                      Acknowledge Transmittal #{awaitingAck[0].submission_no}
                    </button>
                  </form>
                </section>
              ) : null}

              {canReview && stagedCount > 0 ? (
                <section mix={actionStripStyle}>
                  <div>
                    <strong>
                      {stagedCount} drawing{stagedCount === 1 ? '' : 's'} staged and ready for Approval Letter release.
                    </strong>{' '}
                    <span>Review included drawings and site-surveyor follow-ups, then issue the batch Approval Letter.</span>
                  </div>
                  <a href={`${baseHref}?tab=letters`} mix={btnStyle}>
                    Prepare &amp; Release Letter &rarr;
                  </a>
                </section>
              ) : null}

              <section mix={panelCardStyle}>
                <h2>Drawing Register</h2>
                <p mix={mutedHintStyle}>
                  Click any drawing to open its communication workspace (upload revisions, discuss comments, upload stamped PDFs, and stage for Approval Letter).
                </p>

                {projectDisciplines.length === 0 ? (
                  <p mix={emptyStateStyle}>
                    No disciplines added yet.{' '}
                    <a href={`${baseHref}?tab=setup`}>Add a discipline in Project Setup &amp; Team &rarr;</a> before registering drawings.
                  </p>
                ) : (
                  <div mix={registerPanelStyle}>
                    <div mix={registerPanelHeaderStyle}>
                      <h3 mix={subPanelTitleStyle}>Register New Drawing</h3>
                      <span mix={subPanelCaptionStyle}>Add a new drawing entry to this project register</span>
                    </div>
                    <form
                      method="post"
                      action={routes.planApproval.documentRegister.href({ id: projectId })}
                      mix={compactFormStyle}
                    >
                      <input type="hidden" name="_csrf" value={csrfToken} />
                      <input
                        type="text"
                        name="document_no"
                        required
                        placeholder="Drawing No (e.g. HULL-001)"
                        mix={inputStyle}
                      />
                      <input type="text" name="title" required placeholder="Drawing title" mix={inputStyle} />
                      <select name="primary_discipline_id" required mix={inputStyle}>
                        <option value="">Discipline...</option>
                        {projectDisciplines.map((d) => (
                          <option key={d.id ?? ''} value={d.id ?? ''}>
                            {d.discipline_row_code} — {d.description || d.discipline_label}
                          </option>
                        ))}
                      </select>
                      <button type="submit" mix={btnStyle}>
                        + Register Drawing
                      </button>
                    </form>
                  </div>
                )}

                {documents.length > 0 ? (
                  <form method="get" action={baseHref} mix={filterToolbarStyle}>
                    <input type="hidden" name="tab" value="drawings" />
                    <span mix={toolbarLabelStyle}>Filter &amp; Search</span>
                    <input
                      type="search"
                      name="q"
                      value={searchQuery}
                      placeholder="Search drawing no or title..."
                      mix={inputStyle}
                    />
                    <select name="discipline" value={disciplineFilter} mix={inputStyle}>
                      <option value="">All disciplines</option>
                      {projectDisciplines.map((d) => (
                        <option key={d.id ?? ''} value={d.discipline_row_code ?? ''}>
                          {d.discipline_row_code} — {d.discipline_label}
                        </option>
                      ))}
                    </select>
                    <select name="status" value={statusFilter} mix={inputStyle}>
                      {STATUS_FILTER_OPTIONS.map((opt) => (
                        <option key={opt.value} value={opt.value}>
                          {opt.label}
                        </option>
                      ))}
                    </select>
                    <button type="submit" mix={secondaryBtnStyle}>
                      Apply Filter
                    </button>
                    {searchQuery || disciplineFilter || statusFilter ? (
                      <a href={`${baseHref}?tab=drawings`} mix={secondaryBtnStyle}>
                        Clear
                      </a>
                    ) : null}
                  </form>
                ) : null}

                {visibleDocuments.length === 0 ? (
                  <p mix={emptyStateStyle}>
                    {documents.length === 0
                      ? 'No drawings registered yet. Use the form above to register your first drawing.'
                      : 'No drawings match the current filters.'}
                  </p>
                ) : (
                  <>
                    <div mix={tableRegionStyle}>
                      <table mix={dataTableStyle}>
                        <thead mix={tableHeadStyle}>
                          <tr>
                            <th mix={tableThStyle}>Drawing No &amp; Title</th>
                            <th mix={tableThStyle}>Discipline</th>
                            <th mix={tableThStyle}>Latest Revision &amp; Files</th>
                            <th mix={tableThStyle}>Comments</th>
                            <th mix={tableThStyle}>Workflow Status</th>
                            <th mix={tableThStyle}>Workspace</th>
                          </tr>
                        </thead>
                        <tbody>
                          {visibleDocuments.map((d) => {
                            let docId = d.id ?? ''
                            let wf = docId ? drawingWorkflowMap.get(docId) : undefined
                            let latestRev = wf?.latestRevision ?? null
                            let docHref = docId
                              ? routes.planApproval.documentDetail.href({ id: projectId, docId })
                              : baseHref
                            return (
                              <tr key={docId} mix={tableTrStyle}>
                                <td mix={tableTdBoldStyle}>
                                  <a href={docHref} mix={docLinkStyle}>
                                    <span mix={monoTextStyle}>{d.document_no}</span> — {d.title}
                                  </a>
                                </td>
                                <td mix={tableTdStyle}>{d.discipline_row_code ?? '—'}</td>
                                <td mix={tableTdStyle}>
                                  {latestRev ? (
                                    <div mix={artifactLineStyle}>
                                      <span mix={monoTextStyle}>Rev {latestRev.revision_label}</span>
                                      {latestRev.core_document_id &&
                                      latestRev.core_version_id &&
                                      latestRev.scan_status === 'clean' ? (
                                        <a
                                          href={routes.uploads.documentDownload.href({
                                            documentId: latestRev.core_document_id,
                                            versionId: latestRev.core_version_id,
                                          })}
                                          download={latestRev.file_name ?? undefined}
                                          target="_blank"
                                          rel="noopener noreferrer"
                                          mix={compactActionLinkStyle}
                                        >
                                          Original
                                        </a>
                                      ) : null}
                                      {latestRev.stamped_core_document_id &&
                                      latestRev.stamped_core_version_id &&
                                      latestRev.stamped_scan_status === 'clean' ? (
                                        <a
                                          href={routes.uploads.documentDownload.href({
                                            documentId: latestRev.stamped_core_document_id,
                                            versionId: latestRev.stamped_core_version_id,
                                          })}
                                          download={latestRev.stamped_file_name ?? undefined}
                                          target="_blank"
                                          rel="noopener noreferrer"
                                          mix={compactActionLinkStyle}
                                        >
                                          Stamped
                                        </a>
                                      ) : null}
                                      {wf?.issuedLetter?.pdf_document_id && wf.issuedLetter.pdf_version_id ? (
                                        <a
                                          href={routes.uploads.documentDownload.href({
                                            documentId: wf.issuedLetter.pdf_document_id,
                                            versionId: wf.issuedLetter.pdf_version_id,
                                          })}
                                          download={`${wf.issuedLetter.letter_no ?? 'approval-letter'}.pdf`}
                                          target="_blank"
                                          rel="noopener noreferrer"
                                          mix={compactActionLinkStyle}
                                        >
                                          Letter PDF
                                        </a>
                                      ) : null}
                                    </div>
                                  ) : (
                                    <span mix={mutedHintStyle}>No revision yet</span>
                                  )}
                                </td>
                                <td mix={tableTdStyle}>
                                  {wf && (wf.openCommentsCount > 0 || wf.surveyAttentionCommentsCount > 0) ? (
                                    <div mix={artifactLineStyle}>
                                      {wf.openCommentsCount > 0 ? (
                                        <span
                                          mix={[
                                            pillBaseStyle,
                                            wf.openBlockingNcCount > 0
                                              ? badgeToneStyles.danger
                                              : badgeToneStyles.warn,
                                          ]}
                                        >
                                          {wf.openCommentsCount} open
                                          {wf.openBlockingNcCount > 0 ? ` (${wf.openBlockingNcCount} NC)` : ''}
                                        </span>
                                      ) : null}
                                      {wf.surveyAttentionCommentsCount > 0 ? (
                                        <span mix={[pillBaseStyle, badgeToneStyles.info]}>
                                          {wf.surveyAttentionCommentsCount} SAV
                                        </span>
                                      ) : null}
                                    </div>
                                  ) : (
                                    '—'
                                  )}
                                </td>
                                <td mix={tableTdStyle}>
                                  {wf ? (
                                    <div mix={artifactLineStyle}>
                                      <span mix={[pillBaseStyle, toneBadge(wf.tone)]}>{wf.label}</span>
                                      <span mix={mutedHintStyle}>{wf.detail}</span>
                                    </div>
                                  ) : (
                                    d.status
                                  )}
                                </td>
                                <td mix={tableTdStyle}>
                                  <a href={docHref} mix={secondaryBtnStyle}>
                                    Open &rarr;
                                  </a>
                                </td>
                              </tr>
                            )
                          })}
                        </tbody>
                      </table>
                    </div>

                    {documentsPagination ? (
                      <PaginationBar
                        pagination={documentsPagination}
                        basePath={baseHref}
                        query={{
                          tab: 'drawings',
                          q: searchQuery || undefined,
                          discipline: disciplineFilter || undefined,
                          status: statusFilter || undefined,
                        }}
                        itemLabel="drawings"
                      />
                    ) : null}
                  </>
                )}
              </section>
            </div>
          ) : null}

          {activeView === 'comments' ? (
            <div mix={sectionStackStyle}>
              <section mix={panelCardStyle}>
                <h2>Open Comments &amp; Review Queue</h2>
                <p mix={mutedHintStyle}>
                  Project-wide view of technical review comments across all drawings. Respond or close directly here, or click any drawing to open its full workspace.
                </p>

                <nav aria-label="Filter review comments" mix={filterPillBarStyle}>
                  {[
                    { key: 'all_open' as const, label: 'All Open', count: openCommentsCount },
                    { key: 'blocking_nc' as const, label: 'Blocking NC', count: blockingNcCommentsCount },
                    { key: 'responded' as const, label: 'Client Responded', count: respondedCommentsCount },
                    { key: 'survey_attention' as const, label: 'Site Surveyor (SAV)', count: savCommentsCount },
                    { key: 'all' as const, label: 'All (incl. Closed)', count: comments.length },
                  ].map((pill) => (
                    <a
                      key={pill.key}
                      href={`${baseHref}?tab=comments&cfilter=${pill.key}`}
                      aria-current={activeCommentFilter === pill.key ? 'true' : undefined}
                      mix={activeCommentFilter === pill.key ? activeFilterPillStyle : filterPillStyle}
                    >
                      <span>{pill.label}</span>
                      <span mix={navCountStyle}>{pill.count}</span>
                    </a>
                  ))}
                </nav>

                {filteredProjectComments.length === 0 ? (
                  <p mix={emptyStateStyle}>
                    {activeCommentFilter === 'all_open'
                      ? 'No open review comments across this project.'
                      : 'No comments match the selected filter.'}
                  </p>
                ) : (
                  filteredProjectComments.map((c) => {
                    let rev = c.revision_id ? revisionById.get(c.revision_id) : null
                    let doc = rev?.document_id ? docById.get(rev.document_id) : null
                    let docHref = doc?.id
                      ? routes.planApproval.documentDetail.href({ id: projectId, docId: doc.id })
                      : `${baseHref}?tab=drawings`
                    let responses = commentResponses.filter((r) => r.comment_id === c.id)
                    let severityStyle =
                      c.severity === 'non_conformity'
                        ? badgeToneStyles.danger
                        : c.severity === 'survey_attention'
                          ? badgeToneStyles.warn
                          : badgeToneStyles.neutral
                    let open = isCommentOpen(c)
                    let returnHref = `${baseHref}?tab=comments&cfilter=${activeCommentFilter}`
                    return (
                      <article key={c.id ?? ''} mix={commentCardStyle}>
                        <div mix={commentHeaderRowStyle}>
                          <div mix={artifactLineStyle}>
                            <strong>
                              #{c.comment_no} {c.title}
                            </strong>
                            <span mix={[pillBaseStyle, severityStyle]}>{c.severity}</span>
                            <span mix={mutedHintStyle}>({c.status})</span>
                          </div>
                          <div mix={artifactLineStyle}>
                            {doc ? (
                              <a href={docHref} mix={docLinkStyle}>
                                <span mix={monoTextStyle}>{doc.document_no}</span> — {doc.title}
                              </a>
                            ) : null}
                            {rev ? <span mix={monoTextStyle}>Rev {rev.revision_label}</span> : null}
                            <a href={docHref} mix={secondaryBtnStyle}>
                              Open Drawing &rarr;
                            </a>
                          </div>
                        </div>
                        <p>{c.body}</p>
                        {responses.length > 0 ? (
                          <ul>
                            {responses.map((r) => (
                              <li key={r.id ?? ''}>
                                <strong>{r.created_by_name ?? 'User'}</strong>
                                {r.responder_org_name ? ` (${r.responder_org_name})` : ''}: {r.body}
                              </li>
                            ))}
                          </ul>
                        ) : null}
                        {open && c.id ? (
                          <div mix={sectionStackStyle}>
                            <form
                              method="post"
                              action={routes.planApproval.commentRespond.href({ id: projectId, commentId: c.id })}
                              mix={compactFormStyle}
                            >
                              <input type="hidden" name="_csrf" value={csrfToken} />
                              <input type="hidden" name="return_to" value={returnHref} />
                              <input
                                type="text"
                                name="body"
                                required
                                placeholder="Post technical response..."
                                mix={wideInputStyle}
                              />
                              <button type="submit" mix={btnStyle}>
                                Respond
                              </button>
                            </form>
                            {role === 'int_surveyor' || role === 'int_manager' ? (
                              <form
                                method="post"
                                action={routes.planApproval.commentClose.href({ id: projectId, commentId: c.id })}
                                mix={compactFormStyle}
                              >
                                <input type="hidden" name="_csrf" value={csrfToken} />
                                <input type="hidden" name="row_version" value={String(c.row_version ?? 1)} />
                                <input type="hidden" name="return_to" value={returnHref} />
                                <select name="status" mix={inputStyle}>
                                  <option value="closed">Close (Resolved)</option>
                                  <option value="carried_to_survey">Carry to Site Surveyor (SAV)</option>
                                  <option value="withdrawn">Withdraw</option>
                                </select>
                                <input
                                  type="text"
                                  name="closure_note"
                                  required
                                  placeholder="Closure / handover note (e.g. verified in Rev B)"
                                  mix={wideInputStyle}
                                />
                                <button type="submit" mix={btnStyle}>
                                  Update Status
                                </button>
                              </form>
                            ) : null}
                          </div>
                        ) : null}
                      </article>
                    )
                  })
                )}
              </section>
            </div>
          ) : null}

          {activeView === 'letters' ? (
            <div mix={sectionStackStyle}>
              <section mix={panelCardStyle}>
                <h2>Approval Letters &amp; Drawing Release</h2>
                <p mix={mutedHintStyle}>
                  Build a draft Approval Letter by staging reviewed drawings, reviewing carried site-surveyor follow-up comments (SAV), and then issuing the formal letter to release the drawings and generate the signed PDF.
                </p>

                {canReview && projectDisciplines.length > 0 ? (
                  <div mix={registerPanelStyle}>
                    <div mix={registerPanelHeaderStyle}>
                      <h3 mix={subPanelTitleStyle}>Create New Draft Letter</h3>
                      <span mix={subPanelCaptionStyle}>Start a discipline batch letter to group ready drawings for release</span>
                    </div>
                    <form
                      method="post"
                      action={routes.planApproval.letterCreate.href({ id: projectId })}
                      mix={fieldGridStyle}
                    >
                      <input type="hidden" name="_csrf" value={csrfToken} />
                      <label mix={fieldStackStyle}>
                        <span mix={fieldLabelStyle}>Discipline</span>
                        <select name="discipline_id" required mix={inputStyle}>
                          <option value="">Select discipline...</option>
                          {projectDisciplines.map((d) => (
                            <option key={d.id ?? ''} value={d.id ?? ''}>
                              {d.discipline_row_code} — {d.description || d.discipline_label}
                            </option>
                          ))}
                        </select>
                      </label>
                      <label mix={fieldStackStyle}>
                        <span mix={fieldLabelStyle}>Letter Kind</span>
                        <select name="letter_kind" mix={inputStyle}>
                          <option value="approval">Approval Letter</option>
                          <option value="comment_sheet">Comment Sheet</option>
                          <option value="rejection">Rejection</option>
                          <option value="superseding_approval">Superseding Approval</option>
                        </select>
                      </label>
                      <label mix={fieldStackStyle}>
                        <span mix={fieldLabelStyle}>Letter Title</span>
                        <input
                          type="text"
                          name="title"
                          required
                          placeholder="e.g. Hull Structures Approval — Batch 1"
                          mix={inputStyle}
                        />
                      </label>
                      <div>
                        <button type="submit" mix={btnStyle}>
                          + New Draft Letter
                        </button>
                      </div>
                    </form>
                  </div>
                ) : null}

                {draftLetters.length > 0 ? (
                  <div mix={sectionStackStyle}>
                    <h3>Draft Letters ({draftLetters.length})</h3>
                    {draftLetters.map((l) => {
                      let items = letterItems.filter((li) => li.letter_id === l.id)
                      let readiness = l.id ? letterReadinessMap.get(l.id) : undefined
                      let disc = l.discipline_id ? disciplineById.get(l.discipline_id) : undefined
                      let eligibleRevisions = getEligibleRevisionsForDraftLetter({
                        letter: l,
                        revisions,
                        existingItems: items,
                      })
                      let sodBlocked = isSodBlockedForLetterIssue(l, currentUserId)
                      let followUpComments: PaCommentsRow[] = []
                      for (let li of items) {
                        if (!li.revision_id) continue
                        let rc = commentsByRevisionId.get(li.revision_id) ?? []
                        followUpComments.push(...rc.filter(isSiteSurveyorFollowupComment))
                      }

                      return (
                        <article key={l.id ?? ''} mix={draftLetterCardStyle}>
                          <header mix={draftLetterHeaderStyle}>
                            <div>
                              <div mix={artifactLineStyle}>
                                <span mix={[pillBaseStyle, badgeToneStyles.warn]}>DRAFT</span>
                                <strong>{l.title}</strong>
                              </div>
                              <p mix={mutedHintStyle}>
                                {disc ? `${disc.discipline_row_code} — ${disc.discipline_label}` : 'Discipline'} ·{' '}
                                {(l.letter_kind ?? 'approval').replace(/_/g, ' ')}
                                {l.prepared_by_name ? ` · Prepared by ${l.prepared_by_name}` : ''}
                              </p>
                            </div>
                            {readiness ? (
                              <span
                                mix={[
                                  pillBaseStyle,
                                  readiness.ready
                                    ? badgeToneStyles.success
                                    : readiness.blockingNcCount > 0
                                      ? badgeToneStyles.danger
                                      : badgeToneStyles.warn,
                                ]}
                              >
                                {readiness.reason}
                              </span>
                            ) : null}
                          </header>

                          <div>
                            <h4 mix={subPanelTitleStyle}>1. Included Drawings ({items.length})</h4>
                            {items.length === 0 ? (
                              <p mix={mutedHintStyle}>
                                No drawings staged yet. Add an acknowledged drawing below, or stage one from its Drawing Workspace.
                              </p>
                            ) : (
                              <div mix={tableRegionStyle}>
                                <table mix={dataTableStyle}>
                                  <thead mix={tableHeadStyle}>
                                    <tr>
                                      <th mix={tableThStyle}>Drawing &amp; Revision</th>
                                      <th mix={tableThStyle}>Determination</th>
                                      <th mix={tableThStyle}>Conditions / Remarks</th>
                                      <th mix={tableThStyle}>Site Surveyor (SAV)</th>
                                      {canReview ? <th mix={tableThStyle}>Remove</th> : null}
                                    </tr>
                                  </thead>
                                  <tbody>
                                    {items.map((li) => {
                                      let rev = li.revision_id ? revisionById.get(li.revision_id) : undefined
                                      let docHref = rev?.document_id
                                        ? routes.planApproval.documentDetail.href({
                                            id: projectId,
                                            docId: rev.document_id,
                                          })
                                        : null
                                      return (
                                        <tr key={li.id ?? ''} mix={tableTrStyle}>
                                          <td mix={tableTdBoldStyle}>
                                            {docHref ? (
                                              <a href={docHref} mix={docLinkStyle}>
                                                <span mix={monoTextStyle}>
                                                  {li.document_no} Rev {li.revision_label}
                                                </span>
                                                {li.document_title ? ` — ${li.document_title}` : ''}
                                              </a>
                                            ) : (
                                              <span mix={monoTextStyle}>
                                                {li.document_no} Rev {li.revision_label}
                                              </span>
                                            )}
                                          </td>
                                          <td mix={tableTdStyle}>
                                            <span mix={[pillBaseStyle, determinationTone(li.determination)]}>
                                              {formatDetermination(li.determination)}
                                            </span>
                                          </td>
                                          <td mix={tableTdStyle}>{li.conditions_text ?? '—'}</td>
                                          <td mix={tableTdStyle}>
                                            {li.requires_survey_verification ? (
                                              <div mix={artifactLineStyle}>
                                                <span mix={[pillBaseStyle, badgeToneStyles.warn]}>SAV</span>
                                                <span>{li.verification_scope ?? 'Onboard verification required'}</span>
                                              </div>
                                            ) : (
                                              '—'
                                            )}
                                          </td>
                                          {canReview ? (
                                            <td mix={tableTdStyle}>
                                              {l.id && li.id ? (
                                                <form
                                                  method="post"
                                                  action={routes.planApproval.letterRemoveItem.href({
                                                    id: projectId,
                                                    letterId: l.id,
                                                    itemId: li.id,
                                                  })}
                                                >
                                                  <input type="hidden" name="_csrf" value={csrfToken} />
                                                  <input type="hidden" name="return_to" value={`${baseHref}?tab=letters`} />
                                                  <button type="submit" mix={dangerTextBtnStyle}>
                                                    Remove
                                                  </button>
                                                </form>
                                              ) : null}
                                            </td>
                                          ) : null}
                                        </tr>
                                      )
                                    })}
                                  </tbody>
                                </table>
                              </div>
                            )}
                          </div>

                          {followUpComments.length > 0 ? (
                            <div mix={letterSubPanelStyle}>
                              <h4 mix={subPanelTitleStyle}>
                                Carried Site Surveyor Follow-up Comments ({followUpComments.length})
                              </h4>
                              <div mix={sectionStackStyle}>
                                {followUpComments.map((fc) => (
                                  <div key={fc.id ?? ''} mix={artifactLineStyle}>
                                    <span mix={[pillBaseStyle, badgeToneStyles.info]}>#{fc.comment_no}</span>
                                    <span>{fc.title}</span>
                                  </div>
                                ))}
                              </div>
                            </div>
                          ) : null}

                          {canReview && l.id ? (
                            <div mix={letterSubPanelStyle}>
                              <h4 mix={subPanelTitleStyle}>2. Add Drawing to Draft</h4>
                              {eligibleRevisions.length === 0 ? (
                                <p mix={mutedHintStyle}>
                                  No additional acknowledged drawings in this discipline are available to add.
                                </p>
                              ) : (
                                <form
                                  method="post"
                                  action={routes.planApproval.letterAddItem.href({ id: projectId, letterId: l.id })}
                                  mix={sectionStackStyle}
                                >
                                  <input type="hidden" name="_csrf" value={csrfToken} />
                                  <div mix={fieldGridStyle}>
                                    <label mix={fieldStackStyle}>
                                      <span mix={fieldLabelStyle}>Drawing Revision</span>
                                      <select name="revision_id" required mix={inputStyle}>
                                        <option value="">Select acknowledged drawing...</option>
                                        {eligibleRevisions.map((r) => (
                                          <option key={r.id ?? ''} value={r.id ?? ''}>
                                            {r.document_no} Rev {r.revision_label} ({r.status})
                                          </option>
                                        ))}
                                      </select>
                                    </label>
                                    <label mix={fieldStackStyle}>
                                      <span mix={fieldLabelStyle}>Determination</span>
                                      <select name="determination" mix={inputStyle}>
                                        <option value="approved">Approved</option>
                                        <option value="approved_with_comments">Approved with Comments</option>
                                        <option value="examined_no_objection">Examined (No Objection)</option>
                                        <option value="returned_for_resubmission">Returned for Resubmission</option>
                                        <option value="rejected">Rejected</option>
                                        <option value="noted_for_information">Noted for Information</option>
                                      </select>
                                    </label>
                                    <label mix={fieldStackStyle}>
                                      <span mix={fieldLabelStyle}>Conditions / Remarks (optional)</span>
                                      <input
                                        type="text"
                                        name="conditions_text"
                                        placeholder="Approval remarks or conditions"
                                        mix={inputStyle}
                                      />
                                    </label>
                                  </div>
                                  <div mix={savRowStyle}>
                                    <label mix={checkboxLabelStyle}>
                                      <input type="checkbox" name="requires_survey_verification" />
                                      <span>Require Site Surveyor Verification (SAV)</span>
                                    </label>
                                    <input
                                      type="text"
                                      name="verification_scope"
                                      aria-label="Site surveyor verification scope"
                                      placeholder="Verification scope (saved when SAV is checked)"
                                      mix={wideInputStyle}
                                    />
                                    <button type="submit" mix={secondaryBtnStyle}>
                                      + Add Drawing
                                    </button>
                                  </div>
                                </form>
                              )}
                            </div>
                          ) : null}

                          <footer mix={releaseFooterStyle}>
                            {l.id && (role === 'int_surveyor' || role === 'int_manager') ? (
                              sodBlocked ? (
                                <p mix={mutedHintStyle}>
                                  <strong>4-Eyes Segregation of Duties:</strong> You prepared this approval letter, so a different qualified surveyor or manager must issue and release it.
                                </p>
                              ) : readiness?.ready ? (
                                <form
                                  method="post"
                                  action={routes.planApproval.letterIssue.href({ id: projectId, letterId: l.id })}
                                  mix={releaseFormStyle}
                                >
                                  <input type="hidden" name="_csrf" value={csrfToken} />
                                  <input type="hidden" name="row_version" value={String(l.row_version ?? 1)} />
                                  <label mix={fieldStackStyle}>
                                    <span mix={fieldLabelStyle}>Release / Sign-off Note</span>
                                    <input
                                      type="text"
                                      name="reason"
                                      required
                                      placeholder="e.g. Approved per MMS Rules 2026 under 4-eyes review"
                                      mix={wideInputStyle}
                                    />
                                  </label>
                                  <button type="submit" mix={btnStyle}>
                                    Issue &amp; Release Letter
                                  </button>
                                </form>
                              ) : (
                                <p mix={mutedHintStyle}>
                                  <strong>Cannot release yet:</strong> {readiness?.reason ?? 'Not ready'}
                                </p>
                              )
                            ) : (
                              <p mix={mutedHintStyle}>
                                Only a qualified surveyor or manager can issue and release this draft letter.
                              </p>
                            )}
                          </footer>
                        </article>
                      )
                    })}
                  </div>
                ) : null}

                {issuedLetters.length > 0 ? (
                  <div mix={sectionStackStyle}>
                    <h3>Issued Letters ({issuedLetters.length})</h3>
                    <div mix={tableRegionStyle}>
                      <table mix={dataTableStyle}>
                        <thead mix={tableHeadStyle}>
                          <tr>
                            <th mix={tableThStyle}>Letter No</th>
                            <th mix={tableThStyle}>Title &amp; Kind</th>
                            <th mix={tableThStyle}>Included Drawings</th>
                            <th mix={tableThStyle}>Site Surveyor Follow-ups</th>
                            <th mix={tableThStyle}>Released</th>
                            <th mix={tableThStyle}>Letter PDF</th>
                          </tr>
                        </thead>
                        <tbody>
                          {issuedLetters.map((l) => {
                            let items = letterItems.filter((li) => li.letter_id === l.id)
                            let readiness = l.id ? letterReadinessMap.get(l.id) : undefined
                            let followUpComments: PaCommentsRow[] = []
                            for (let li of items) {
                              if (!li.revision_id) continue
                              let rc = commentsByRevisionId.get(li.revision_id) ?? []
                              followUpComments.push(...rc.filter(isSiteSurveyorFollowupComment))
                            }
                            return (
                              <tr key={l.id ?? ''} mix={tableTrStyle}>
                                <td mix={tableTdBoldStyle}>
                                  <span mix={monoTextStyle}>{l.letter_no ?? 'ISSUED'}</span>
                                </td>
                                <td mix={tableTdStyle}>
                                  <div>
                                    <strong>{l.title}</strong>
                                  </div>
                                  <span mix={mutedHintStyle}>{(l.letter_kind ?? '').replace(/_/g, ' ')}</span>
                                </td>
                                <td mix={tableTdStyle}>
                                  <div mix={sectionStackStyle}>
                                    {items.map((li) => {
                                      let rev = li.revision_id ? revisionById.get(li.revision_id) : undefined
                                      let docHref = rev?.document_id
                                        ? routes.planApproval.documentDetail.href({
                                            id: projectId,
                                            docId: rev.document_id,
                                          })
                                        : null
                                      return (
                                        <div key={li.id ?? ''} mix={artifactLineStyle}>
                                          {docHref ? (
                                            <a href={docHref} mix={docLinkStyle}>
                                              <span mix={monoTextStyle}>
                                                {li.document_no} Rev {li.revision_label}
                                              </span>
                                            </a>
                                          ) : (
                                            <span mix={monoTextStyle}>
                                              {li.document_no} Rev {li.revision_label}
                                            </span>
                                          )}
                                          <span mix={[pillBaseStyle, determinationTone(li.determination)]}>
                                            {formatDetermination(li.determination)}
                                          </span>
                                          {li.requires_survey_verification ? (
                                            <span mix={[pillBaseStyle, badgeToneStyles.warn]}>SAV</span>
                                          ) : null}
                                        </div>
                                      )
                                    })}
                                  </div>
                                </td>
                                <td mix={tableTdStyle}>
                                  {followUpComments.length === 0 && (readiness?.savItemsCount ?? 0) === 0 ? (
                                    '—'
                                  ) : (
                                    <div mix={sectionStackStyle}>
                                      {followUpComments.map((fc) => (
                                        <div key={fc.id ?? ''} mix={artifactLineStyle}>
                                          <span mix={[pillBaseStyle, badgeToneStyles.info]}>#{fc.comment_no}</span>
                                          <span>{fc.title}</span>
                                        </div>
                                      ))}
                                      {(readiness?.savItemsCount ?? 0) > 0 ? (
                                        <span mix={mutedHintStyle}>
                                          {readiness!.savItemsCount} item(s) marked SAV for onboard verification
                                        </span>
                                      ) : null}
                                    </div>
                                  )}
                                </td>
                                <td mix={tableTdStyle}>
                                  <span mix={[pillBaseStyle, badgeToneStyles.success]}>Issued</span>
                                  {l.issued_by_name ? (
                                    <div mix={mutedHintStyle}>by {l.issued_by_name}</div>
                                  ) : null}
                                </td>
                                <td mix={tableTdStyle}>
                                  {l.pdf_document_id && l.pdf_version_id ? (
                                    <a
                                      href={routes.uploads.documentDownload.href({
                                        documentId: l.pdf_document_id,
                                        versionId: l.pdf_version_id,
                                      })}
                                      download={`${l.letter_no ?? 'approval-letter'}.pdf`}
                                      target="_blank"
                                      rel="noopener noreferrer"
                                      mix={compactActionLinkStyle}
                                    >
                                      Download PDF
                                    </a>
                                  ) : (
                                    <span mix={mutedHintStyle}>{l.render_status ?? 'Pending'}</span>
                                  )}
                                </td>
                              </tr>
                            )
                          })}
                        </tbody>
                      </table>
                    </div>
                  </div>
                ) : null}

                {letters.length === 0 ? (
                  <p mix={emptyStateStyle}>
                    No approval letters drafted or issued yet. Open any reviewed drawing and click &ldquo;Stage for Approval Letter&rdquo;, or create a draft letter above.
                  </p>
                ) : null}
              </section>
            </div>
          ) : null}

          {activeView === 'handover' ? (
            <section mix={panelCardStyle}>
              <h2>Survey Handover &amp; Site Surveyor Verification (SAV)</h2>
              <p mix={mutedHintStyle}>
                Conditions flagged for site-surveyor follow-up on released Approval Letters appear here for onboard verification during construction or survey.
              </p>
              {surveyAttention.length === 0 ? (
                <p mix={emptyStateStyle}>No survey attention items generated for this project.</p>
              ) : (
                <div mix={tableRegionStyle}>
                  <table mix={dataTableStyle}>
                    <thead mix={tableHeadStyle}>
                      <tr>
                        <th mix={tableThStyle}>Vessel</th>
                        <th mix={tableThStyle}>Drawing</th>
                        <th mix={tableThStyle}>Letter</th>
                        <th mix={tableThStyle}>Verification Scope</th>
                        <th mix={tableThStyle}>Status</th>
                        <th mix={tableThStyle}>Actions</th>
                      </tr>
                    </thead>
                    <tbody>
                      {surveyAttention.map((s) => (
                        <tr key={s.id ?? ''} mix={tableTrStyle}>
                          <td mix={tableTdBoldStyle}>{s.ship_name}</td>
                          <td mix={tableTdStyle}>
                            {s.document_no} Rev {s.revision_label}
                          </td>
                          <td mix={tableTdStyle}>{s.letter_no}</td>
                          <td mix={tableTdStyle}>{s.verification_scope ?? s.conditions_text ?? '—'}</td>
                          <td mix={tableTdStyle}>{s.status}</td>
                          <td mix={tableTdStyle}>
                            {s.status === 'pending' &&
                            (role === 'int_surveyor' || role === 'int_manager' || role === 'int_compliance') &&
                            s.id ? (
                              <form
                                method="post"
                                action={routes.planApproval.surveyAttentionVerify.href({ id: projectId, savId: s.id })}
                                mix={inlineFormStyle}
                              >
                                <input type="hidden" name="_csrf" value={csrfToken} />
                                <input type="hidden" name="row_version" value={String(s.row_version ?? 1)} />
                                <input
                                  type="text"
                                  name="verification_note"
                                  required
                                  placeholder="Verification note"
                                  mix={inputStyle}
                                />
                                <button type="submit" mix={btnStyle}>
                                  Verify
                                </button>
                              </form>
                            ) : (
                              s.verification_note ?? '—'
                            )}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
            </section>
          ) : null}

          {activeView === 'setup' ? (
            <div mix={sectionStackStyle}>
              <section mix={panelCardStyle}>
                <h2>Project Status &amp; Lifecycle</h2>
                {(() => {
                  let statusTone =
                    project.status === 'open'
                      ? badgeToneStyles.info
                      : project.status === 'closed'
                        ? badgeToneStyles.success
                        : project.status === 'on_hold'
                          ? badgeToneStyles.warn
                          : project.status === 'cancelled'
                            ? badgeToneStyles.danger
                            : badgeToneStyles.neutral
                  let allowedTransitions = getAllowedProjectStatusTransitions(project.status)
                  return (
                    <div mix={sectionStackStyle}>
                      <div mix={artifactLineStyle}>
                        <span>Current status:</span>
                        <span mix={[pillBaseStyle, statusTone]}>{(project.status ?? 'open').replace(/_/g, ' ')}</span>
                        {project.closed_reason ? (
                          <span mix={mutedHintStyle}>Note: {project.closed_reason}</span>
                        ) : null}
                      </div>
                      {canManage ? (
                        allowedTransitions.length > 0 ? (
                          <form
                            method="post"
                            action={routes.planApproval.projectSetStatus.href({ id: projectId })}
                            mix={fieldGridStyle}
                          >
                            <input type="hidden" name="_csrf" value={csrfToken} />
                            <input type="hidden" name="row_version" value={String(project.row_version ?? 1)} />
                            <input type="hidden" name="return_to" value={`${baseHref}?tab=setup`} />
                            <label mix={fieldStackStyle}>
                              <span mix={fieldLabelStyle}>Transition Status To</span>
                              <select name="status" required mix={inputStyle}>
                                <option value="">Select new status...</option>
                                {allowedTransitions.map((opt) => (
                                  <option key={opt.value} value={opt.value}>
                                    {opt.label}
                                  </option>
                                ))}
                              </select>
                            </label>
                            <label mix={fieldStackStyle}>
                              <span mix={fieldLabelStyle}>Reason (min. 3 characters)</span>
                              <input
                                type="text"
                                name="reason"
                                required
                                minLength={3}
                                placeholder="e.g. All approval letters issued / Client requested hold"
                                mix={inputStyle}
                              />
                            </label>
                            <div>
                              <button type="submit" mix={btnStyle}>
                                Update Project Status
                              </button>
                            </div>
                          </form>
                        ) : (
                          <p mix={mutedHintStyle}>
                            This project is in a terminal status ({(project.status ?? '').replace(/_/g, ' ')}) and cannot be transitioned further.
                          </p>
                        )
                      ) : (
                        <p mix={mutedHintStyle}>
                          Only a Plan Approval coordinator or manager can change project status.
                        </p>
                      )}
                    </div>
                  )
                })()}
              </section>

              <section mix={panelCardStyle}>
                <h2>Project Disciplines &amp; Review Team</h2>
                {canManage ? (
                  <form
                    method="post"
                    action={routes.planApproval.disciplineCreate.href({ id: projectId })}
                    mix={inlineFormStyle}
                  >
                    <input type="hidden" name="_csrf" value={csrfToken} />
                    <select name="discipline_row_code" required mix={inputStyle}>
                      <option value="">Select discipline...</option>
                      {disciplines.map((d) => (
                        <option key={d.code} value={d.code}>
                          {d.code} — {d.label}
                        </option>
                      ))}
                    </select>
                    <input type="text" name="description" placeholder="Scope description (optional)" mix={inputStyle} />
                    <button type="submit" mix={btnStyle}>
                      + Add Discipline
                    </button>
                  </form>
                ) : null}
                {projectDisciplines.length === 0 ? (
                  <p mix={emptyStateStyle}>No disciplines added to this project yet.</p>
                ) : (
                  <div mix={tableRegionStyle}>
                    <table mix={dataTableStyle}>
                      <thead mix={tableHeadStyle}>
                        <tr>
                          <th mix={tableThStyle}>Discipline</th>
                          <th mix={tableThStyle}>Description</th>
                          <th mix={tableThStyle}>Lead</th>
                          <th mix={tableThStyle}>Reviewer</th>
                          <th mix={tableThStyle}>Status</th>
                          {canManage ? <th mix={tableThStyle}>Actions</th> : null}
                        </tr>
                      </thead>
                      <tbody>
                        {projectDisciplines.map((d) => {
                          let discId = d.id ?? ''
                          return (
                            <tr key={discId} mix={tableTrStyle}>
                              <td mix={tableTdBoldStyle}>
                                <span mix={monoTextStyle}>{d.discipline_row_code}</span> {d.discipline_label}
                              </td>
                              <td mix={tableTdStyle}>{d.description ?? '—'}</td>
                              <td mix={tableTdStyle}>{d.lead_user_name ?? 'Unassigned'}</td>
                              <td mix={tableTdStyle}>{d.reviewer_user_name ?? '—'}</td>
                              <td mix={tableTdStyle}>{d.status}</td>
                              {canManage ? (
                                <td mix={tableTdStyle}>
                                  {d.status === 'open' && discId ? (
                                    <div mix={sectionStackStyle}>
                                      <form
                                        method="post"
                                        action={routes.planApproval.disciplineAssign.href({
                                          id: projectId,
                                          disciplineId: discId,
                                        })}
                                        mix={inlineFormStyle}
                                      >
                                        <input type="hidden" name="_csrf" value={csrfToken} />
                                        <input type="hidden" name="row_version" value={String(d.row_version ?? 1)} />
                                        <StaffPicker
                                          id={`pa-disc-lead-${discId}`}
                                          name="lead_user_id"
                                          searchUrl={routes.planApproval.disciplineAssignableStaff.href({
                                            id: projectId,
                                            disciplineId: discId,
                                            slot: 'lead',
                                          })}
                                          initialSelected={
                                            d.lead_user_id
                                              ? {
                                                  id: d.lead_user_id,
                                                  displayName: d.lead_user_name ?? d.lead_user_id.slice(0, 8),
                                                }
                                              : null
                                          }
                                          required
                                          compact
                                          placeholder="Search qualified lead…"
                                        />
                                        <StaffPicker
                                          id={`pa-disc-rev-${discId}`}
                                          name="reviewer_user_id"
                                          searchUrl={routes.planApproval.disciplineAssignableStaff.href({
                                            id: projectId,
                                            disciplineId: discId,
                                            slot: 'reviewer',
                                          })}
                                          initialSelected={
                                            d.reviewer_user_id
                                              ? {
                                                  id: d.reviewer_user_id,
                                                  displayName: d.reviewer_user_name ?? d.reviewer_user_id.slice(0, 8),
                                                }
                                              : null
                                          }
                                          required
                                          compact
                                          placeholder="Search qualified reviewer…"
                                        />
                                        <button type="submit" mix={btnStyle}>
                                          Assign Team
                                        </button>
                                      </form>
                                      <form
                                        method="post"
                                        action={routes.planApproval.disciplineClose.href({
                                          id: projectId,
                                          disciplineId: discId,
                                        })}
                                        mix={inlineFormStyle}
                                      >
                                        <input type="hidden" name="_csrf" value={csrfToken} />
                                        <input type="hidden" name="row_version" value={String(d.row_version ?? 1)} />
                                        <input
                                          type="text"
                                          name="reason"
                                          required
                                          placeholder="Close reason"
                                          mix={inputStyle}
                                        />
                                        <button type="submit" mix={secondaryBtnStyle}>
                                          Close
                                        </button>
                                      </form>
                                    </div>
                                  ) : (
                                    d.close_reason ?? 'Closed'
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
              </section>

              <section mix={panelCardStyle}>
                <h2>Transmittals Log</h2>
                <form
                  method="post"
                  action={routes.planApproval.submissionCreate.href({ id: projectId })}
                  mix={inlineFormStyle}
                >
                  <input type="hidden" name="_csrf" value={csrfToken} />
                  <input type="text" name="transmittal_ref" placeholder="Transmittal reference" mix={inputStyle} />
                  <button type="submit" mix={secondaryBtnStyle}>
                    + New Draft Transmittal
                  </button>
                </form>
                {submissions.length === 0 ? (
                  <p mix={emptyStateStyle}>No transmittals created yet.</p>
                ) : (
                  <div mix={tableRegionStyle}>
                    <table mix={dataTableStyle}>
                      <thead mix={tableHeadStyle}>
                        <tr>
                          <th mix={tableThStyle}>No</th>
                          <th mix={tableThStyle}>Ref</th>
                          <th mix={tableThStyle}>Revisions</th>
                          <th mix={tableThStyle}>Status</th>
                          <th mix={tableThStyle}>Actions</th>
                        </tr>
                      </thead>
                      <tbody>
                        {submissions.map((s) => {
                          let revCount = s.revision_count ?? 0
                          return (
                            <tr key={s.id ?? ''} mix={tableTrStyle}>
                              <td mix={tableTdBoldStyle}>#{s.submission_no}</td>
                              <td mix={tableTdStyle}>{s.transmittal_ref ?? '—'}</td>
                              <td mix={tableTdStyle}>{revCount}</td>
                              <td mix={tableTdStyle}>{s.status}</td>
                              <td mix={tableTdStyle}>
                                {s.status === 'draft' && s.id ? (
                                  revCount > 0 ? (
                                    <form
                                      method="post"
                                      action={routes.planApproval.submissionSubmit.href({ id: projectId, subId: s.id })}
                                    >
                                      <input type="hidden" name="_csrf" value={csrfToken} />
                                      <input type="hidden" name="row_version" value={String(s.row_version ?? 1)} />
                                      <input type="hidden" name="return_to" value={`${baseHref}?tab=setup`} />
                                      <button type="submit" mix={btnStyle}>
                                        Submit
                                      </button>
                                    </form>
                                  ) : (
                                    <button type="button" disabled mix={disabledBtnStyle}>
                                      Submit
                                    </button>
                                  )
                                ) : null}
                                {s.status === 'submitted' && isInternal && s.id ? (
                                  <form
                                    method="post"
                                    action={routes.planApproval.submissionAcknowledge.href({
                                      id: projectId,
                                      subId: s.id,
                                    })}
                                  >
                                    <input type="hidden" name="_csrf" value={csrfToken} />
                                    <input type="hidden" name="row_version" value={String(s.row_version ?? 1)} />
                                    <input type="hidden" name="return_to" value={`${baseHref}?tab=setup`} />
                                    <button type="submit" mix={btnStyle}>
                                      Acknowledge
                                    </button>
                                  </form>
                                ) : null}
                              </td>
                            </tr>
                          )
                        })}
                      </tbody>
                    </table>
                  </div>
                )}
              </section>

              <section mix={panelCardStyle}>
                <h2>Project Parties</h2>
                {parties.length === 0 ? (
                  <p mix={emptyStateStyle}>No parties recorded.</p>
                ) : (
                  <div mix={tableRegionStyle}>
                    <table mix={dataTableStyle}>
                      <thead mix={tableHeadStyle}>
                        <tr>
                          <th mix={tableThStyle}>Organization</th>
                          <th mix={tableThStyle}>Role</th>
                        </tr>
                      </thead>
                      <tbody>
                        {parties.map((pt) => (
                          <tr key={pt.id ?? ''} mix={tableTrStyle}>
                            <td mix={tableTdBoldStyle}>{pt.org_name ?? pt.org_id}</td>
                            <td mix={tableTdStyle}>{pt.party_role}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                )}
              </section>

              <section mix={panelCardStyle}>
                <h2>Construction Contracts</h2>
                {isInternal ? (
                  <form
                    method="post"
                    action={routes.planApproval.contractCreate.href({ id: projectId })}
                    mix={inlineFormStyle}
                  >
                    <input type="hidden" name="_csrf" value={csrfToken} />
                    <select name="contract_kind" mix={inputStyle}>
                      <option value="original">Original</option>
                      <option value="amendment">Amendment</option>
                      <option value="option_exercise">Option Exercise</option>
                    </select>
                    <input type="text" name="contract_ref" required placeholder="Contract ref" mix={inputStyle} />
                    <input type="date" name="signed_date" required mix={inputStyle} />
                    <input
                      type="text"
                      name="class_rules_edition"
                      required
                      placeholder="Rules edition (e.g. MMS Rules 2026)"
                      mix={inputStyle}
                    />
                    <button type="submit" mix={btnStyle}>
                      + Add Contract
                    </button>
                  </form>
                ) : null}
                {contracts.length === 0 ? (
                  <p mix={emptyStateStyle}>No construction contracts registered.</p>
                ) : (
                  <div mix={tableRegionStyle}>
                    <table mix={dataTableStyle}>
                      <thead mix={tableHeadStyle}>
                        <tr>
                          <th mix={tableThStyle}>Reference</th>
                          <th mix={tableThStyle}>Kind</th>
                          <th mix={tableThStyle}>Signed Date</th>
                          <th mix={tableThStyle}>Class Rules Edition</th>
                        </tr>
                      </thead>
                      <tbody>
                        {contracts.map((c) => (
                          <tr key={c.id ?? ''} mix={tableTrStyle}>
                            <td mix={tableTdBoldStyle}>{c.contract_ref}</td>
                            <td mix={tableTdStyle}>{c.contract_kind}</td>
                            <td mix={tableTdStyle}>{c.signed_date}</td>
                            <td mix={tableTdStyle}>{c.class_rules_edition}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                )}
              </section>

              <section mix={panelCardStyle}>
                <h2>Sister Vessels &amp; Rule Basis</h2>
                {isInternal ? (
                  <form
                    method="post"
                    action={routes.planApproval.vesselAdd.href({ id: projectId })}
                    mix={inlineFormStyle}
                  >
                    <input type="hidden" name="_csrf" value={csrfToken} />
                    <select name="ship_id" required mix={inputStyle}>
                      <option value="">Select vessel...</option>
                      {availableShips.map((s) => (
                        <option key={s.id} value={s.id}>
                          {s.name} ({s.imo_number ? `IMO ${s.imo_number}` : s.yard_hull_no ?? 'Pre-IMO'})
                        </option>
                      ))}
                    </select>
                    <input type="text" name="rules_edition" required placeholder="Rules edition" mix={inputStyle} />
                    <select name="contract_id" mix={inputStyle}>
                      <option value="">Contract (optional)</option>
                      {contracts.map((c) => (
                        <option key={c.id ?? ''} value={c.id ?? ''}>
                          {c.contract_ref}
                        </option>
                      ))}
                    </select>
                    <select name="contract_basis" mix={inputStyle}>
                      <option value="">Contract basis (optional)</option>
                      <option value="firm">Firm</option>
                      <option value="exercised_option">Exercised Option</option>
                    </select>
                    <button type="submit" mix={btnStyle}>
                      + Add Vessel
                    </button>
                  </form>
                ) : null}
                {vessels.length === 0 ? (
                  <p mix={emptyStateStyle}>No vessels linked to this project yet.</p>
                ) : (
                  <div mix={tableRegionStyle}>
                    <table mix={dataTableStyle}>
                      <thead mix={tableHeadStyle}>
                        <tr>
                          <th mix={tableThStyle}>Vessel</th>
                          <th mix={tableThStyle}>IMO / Hull No</th>
                          <th mix={tableThStyle}>Rules Edition</th>
                          <th mix={tableThStyle}>Basis</th>
                          <th mix={tableThStyle}>Active</th>
                        </tr>
                      </thead>
                      <tbody>
                        {vessels.map((v) => (
                          <tr key={v.id ?? ''} mix={tableTrStyle}>
                            <td mix={tableTdBoldStyle}>
                              {v.ship_id ? (
                                <a href={routes.ships.detail.href({ id: v.ship_id })}>{v.ship_name}</a>
                              ) : (
                                v.ship_name
                              )}
                            </td>
                            <td mix={tableTdStyle}>{v.imo_number ?? v.yard_hull_no ?? '—'}</td>
                            <td mix={tableTdStyle}>{v.rules_edition}</td>
                            <td mix={tableTdStyle}>{v.contract_basis ?? '—'}</td>
                            <td mix={tableTdStyle}>{v.is_active ? 'Yes' : 'Withdrawn'}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                )}
              </section>
            </div>
          ) : null}
        </main>
      </Document>
    )
  }
}
