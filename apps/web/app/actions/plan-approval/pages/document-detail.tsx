import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  PaCommentResponsesRow,
  PaCommentsRow,
  PaDocumentRevisionsRow,
  PaDocumentsRow,
  PaLetterItemsRow,
  PaLettersRow,
  PaProjectsRow,
  PaSubmissionsRow,
} from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import { DocumentUploadWidget } from '../../public/document-upload-widget.tsx'
import { routes } from '../../../routes.ts'
import type { PaUploadedFileRow } from './detail.tsx'
import {
  isCommentOpen,
  isSiteSurveyorFollowupComment,
  type DrawingWorkflowInfo,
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

export interface PlanApprovalDocumentDetailProps {
  role: string
  csrfToken: string
  project: PaProjectsRow
  document: PaDocumentsRow
  workflow: DrawingWorkflowInfo
  revisions: PaDocumentRevisionsRow[]
  uploadedFiles: PaUploadedFileRow[]
  submissions: PaSubmissionsRow[]
  comments: PaCommentsRow[]
  commentResponses: PaCommentResponsesRow[]
  disciplineDraftLetters: PaLettersRow[]
  letterById: Record<string, PaLettersRow>
  letterItemsByRevisionId: Record<string, PaLetterItemsRow[]>
  flashMessage?: string | null
  errorMessage?: string | null
}

const sectionStackStyle = css({
  display: 'grid',
  gap: '1.15rem',
})

const stepperBarStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(150px, 1fr))',
  gap: '0.5rem',
  marginBottom: '1rem',
})

const stepItemStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.45rem',
  padding: '0.55rem 0.75rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
  fontSize: '0.82rem',
  fontWeight: 600,
  color: 'var(--muted)',
})

const stepItemDoneStyle = css({
  borderColor: 'var(--ok-line, #a7f3d0)',
  backgroundColor: 'var(--ok-bg, #ecfdf5)',
  color: 'var(--ok-ink, #065f46)',
})

const stepItemActiveStyle = css({
  borderColor: 'var(--ink)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  boxShadow: '0 0 0 1px var(--ink)',
})

const stepNumStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  width: '20px',
  height: '20px',
  borderRadius: '999px',
  fontSize: '0.72rem',
  fontWeight: 700,
  border: '1px solid currentColor',
  flexShrink: 0,
})

const bannerCardStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem',
  padding: '0.85rem 1rem',
  borderRadius: '9px',
  border: '1px solid var(--warn-line, #fde68a)',
  backgroundColor: 'var(--warn-bg, #fffbeb)',
  color: 'var(--ink)',
})

const infoBannerCardStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem',
  padding: '0.85rem 1rem',
  borderRadius: '9px',
  border: '1px solid var(--info-line, #bfdbfe)',
  backgroundColor: 'var(--info-bg, #eff6ff)',
  color: 'var(--ink)',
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

const pillBaseStyle = css({
  display: 'inline-block',
  padding: '0.15rem 0.55rem',
  borderRadius: '999px',
  fontSize: '0.76rem',
  fontWeight: 600,
  textTransform: 'uppercase',
})

const artifactLineStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.4rem',
})

const mutedHintStyle = css({
  fontSize: '0.82rem',
  color: 'var(--muted)',
  margin: '0.25rem 0 0.65rem',
})

const commentCardStyle = css({
  border: '1px solid var(--line)',
  borderRadius: '8px',
  padding: '0.85rem 1rem',
  marginBottom: '0.75rem',
  backgroundColor: 'var(--panel)',
})

const headerActionsStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.5rem',
})

const sectionHeaderRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
  marginBottom: '0.45rem',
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

const DRAWING_STEPS = [
  { num: 1, label: 'Upload & Submit' },
  { num: 2, label: 'PAC Acknowledge' },
  { num: 3, label: 'Review & Comments' },
  { num: 4, label: 'Stage for Letter' },
  { num: 5, label: 'Approved & Stamped' },
] as const

export function PlanApprovalDocumentDetailPage(handle: Handle<PlanApprovalDocumentDetailProps>) {
  return () => {
    let {
      role,
      csrfToken,
      project,
      document: doc,
      workflow,
      revisions,
      uploadedFiles,
      submissions,
      comments,
      commentResponses,
      disciplineDraftLetters,
      letterById,
      letterItemsByRevisionId,
      flashMessage,
      errorMessage,
    } = handle.props

    let projectId = project.id ?? ''
    let docId = doc.id ?? ''
    let isInternal = role.startsWith('int_')
    let canReview = role === 'int_surveyor' || role === 'int_manager' || role === 'int_coordinator'
    let canUpload =
      role === 'ext_user' ||
      role === 'int_surveyor' ||
      role === 'int_coordinator' ||
      role === 'int_manager' ||
      role === 'int_sysadmin'

    let projectHref = routes.planApproval.detail.href({ id: projectId })
    let selfHref = routes.planApproval.documentDetail.href({ id: projectId, docId })

    let draftSubmissions = submissions
      .filter((s): s is PaSubmissionsRow & { id: string } => s.status === 'draft' && Boolean(s.id))
      .map((s) => ({
        id: s.id,
        label: `#${s.submission_no}${s.transmittal_ref ? ` — ${s.transmittal_ref}` : ''} (draft)`,
      }))

    let attachableStampedRevisions = revisions
      .filter(
        (r): r is PaDocumentRevisionsRow & { id: string; document_id: string } =>
          Boolean(r.id && r.document_id) && r.status !== 'withdrawn' && r.status !== 'superseded',
      )
      .map((r) => ({
        id: r.id,
        documentId: r.document_id,
        label: `Rev ${r.revision_label ?? '?'}${r.submission_no != null ? ` (Transmittal #${r.submission_no})` : ''} — ${r.status ?? ''}${r.stamped_core_version_id ? ' [replace stamped]' : ''}`,
      }))

    let attachedVersionIds = new Set<string>()
    for (let r of revisions) {
      if (r.core_version_id) attachedVersionIds.add(r.core_version_id)
      if (r.stamped_core_version_id) attachedVersionIds.add(r.stamped_core_version_id)
    }
    let supportingFiles = uploadedFiles.filter((v) => !attachedVersionIds.has(v.id))

    let latestRev = workflow.latestRevision
    let latestSubmission = latestRev?.submission_id
      ? (submissions.find((s) => s.id === latestRev.submission_id) ?? null)
      : null

    let revisionById = new Map<string, PaDocumentRevisionsRow>()
    for (let r of revisions) {
      if (r.id) revisionById.set(r.id, r)
    }

    let siteSurveyorComments = comments.filter(isSiteSurveyorFollowupComment)
    let canStageLatestRev = Boolean(
      canReview &&
        latestRev?.id &&
        latestRev.submission_status === 'acknowledged' &&
        !workflow.issuedLetterItem &&
        !workflow.stagedLetterItem,
    )

    return (
      <Document title={`${doc.document_no ?? 'Drawing'} — ${project.project_no ?? 'Plan Approval'} | MMS`}>
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.planApproval.index.href()}>Plan Approval</a>
            <span aria-hidden="true">/</span>
            <a href={projectHref}>{project.project_no}</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">{doc.document_no}</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>
                <span mix={monoTextStyle}>{doc.document_no}</span> — {doc.title}
              </h1>
              <p mix={heroSubtitleStyle}>
                Project: {project.project_no} · Discipline: {doc.discipline_row_code ?? '—'} ·{' '}
                <span mix={[pillBaseStyle, toneBadge(workflow.tone)]}>{workflow.label}</span>{' '}
                <span>{workflow.detail}</span>
              </p>
            </div>
            <div mix={headerActionsStyle}>
              <a href={`${projectHref}?tab=letters`} mix={secondaryBtnStyle}>
                Approval Letters &amp; Release
              </a>
              <a href={projectHref} mix={secondaryBtnStyle}>
                &larr; Drawing Register
              </a>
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

          <nav aria-label="Drawing approval lifecycle" mix={stepperBarStyle}>
            {DRAWING_STEPS.map((st) => {
              let isDone = workflow.stepIndex > st.num || (workflow.stepIndex === 5 && st.num === 5)
              let isActive = workflow.stepIndex === st.num && workflow.stepIndex < 5
              return (
                <div
                  key={st.num}
                  mix={[
                    stepItemStyle,
                    ...(isDone ? [stepItemDoneStyle] : []),
                    ...(isActive ? [stepItemActiveStyle] : []),
                  ]}
                >
                  <span mix={stepNumStyle}>{isDone ? '✓' : st.num}</span>
                  <span>{st.label}</span>
                </div>
              )
            })}
          </nav>

          <div mix={sectionStackStyle}>
            {latestSubmission && latestSubmission.status === 'draft' && latestSubmission.id ? (
              <section mix={infoBannerCardStyle}>
                <div>
                  <strong>
                    In Draft Transmittal #{latestSubmission.submission_no} ({latestSubmission.revision_count ?? 1}{' '}
                    drawing{(latestSubmission.revision_count ?? 1) === 1 ? '' : 's'} attached).
                  </strong>{' '}
                  <span>
                    Upload any remaining drawings to this batch, then submit the transmittal from the Drawing Register when ready.
                  </span>
                </div>
                <a href={`${projectHref}?tab=drawings`} mix={secondaryBtnStyle}>
                  Submit from Drawing Register &rarr;
                </a>
              </section>
            ) : null}

            {isInternal && latestSubmission && latestSubmission.status === 'submitted' && latestSubmission.id ? (
              <section mix={bannerCardStyle}>
                <div>
                  <strong>Transmittal #{latestSubmission.submission_no} submitted by client.</strong>{' '}
                  <span>Acknowledge this transmittal to start technical review and enable approval staging.</span>
                </div>
                <form
                  method="post"
                  action={routes.planApproval.submissionAcknowledge.href({ id: projectId, subId: latestSubmission.id })}
                >
                  <input type="hidden" name="_csrf" value={csrfToken} />
                  <input type="hidden" name="row_version" value={String(latestSubmission.row_version ?? 1)} />
                  <input type="hidden" name="return_to" value={selfHref} />
                  <button type="submit" mix={btnStyle}>
                    Acknowledge Transmittal #{latestSubmission.submission_no}
                  </button>
                </form>
              </section>
            ) : null}

            {canUpload && docId ? (
              <section mix={panelCardStyle}>
                <h2>1. Upload Drawing Revision / Stamped PDF / Supporting File</h2>
                <p mix={mutedHintStyle}>
                  Upload a new drawing revision (auto-attached to your draft transmittal) or, for reviewers, upload a digitally stamped / signed PDF for an existing revision.
                </p>
                <DocumentUploadWidget
                  csrf={csrfToken}
                  entityType="pa_document"
                  entityId={docId}
                  docTypeOptions={[
                    { value: 'drawings', label: 'Drawing / Plan Revision' },
                    ...(canReview
                      ? [{ value: 'approved_drawings', label: 'Approved / Stamped Drawing' }]
                      : []),
                    { value: 'calculations', label: 'Calculation / Spec' },
                    { value: 'supporting_docs', label: 'Supporting Document' },
                  ]}
                  defaultDocType="drawings"
                  hideTitle={true}
                  revisionAttach={{
                    attachUrl: routes.planApproval.revisionAttach.href({ id: projectId }),
                    draftSubmissions,
                  }}
                  stampedAttach={
                    canReview
                      ? {
                          attachUrl: routes.planApproval.revisionAttachStamped.href({ id: projectId }),
                          revisions: attachableStampedRevisions,
                        }
                      : undefined
                  }
                  heading={`Upload for ${doc.document_no ?? 'Drawing'}`}
                  buttonLabel="Upload & Attach"
                />
              </section>
            ) : null}

            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2>2. Technical Communication &amp; Review Comments</h2>
                <div mix={artifactLineStyle}>
                  {workflow.openCommentsCount > 0 ? (
                    <span
                      mix={[
                        pillBaseStyle,
                        workflow.openBlockingNcCount > 0 ? badgeToneStyles.danger : badgeToneStyles.warn,
                      ]}
                    >
                      {workflow.openCommentsCount} open
                      {workflow.openBlockingNcCount > 0 ? ` · ${workflow.openBlockingNcCount} blocking NC` : ''}
                    </span>
                  ) : null}
                  {siteSurveyorComments.length > 0 ? (
                    <span mix={[pillBaseStyle, badgeToneStyles.info]}>
                      {siteSurveyorComments.length} for site surveyor
                    </span>
                  ) : null}
                </div>
              </div>

              {canReview && revisions.length > 0 ? (
                <form
                  method="post"
                  action={routes.planApproval.commentCreate.href({ id: projectId })}
                  mix={inlineFormStyle}
                >
                  <input type="hidden" name="_csrf" value={csrfToken} />
                  <input type="hidden" name="return_to" value={selfHref} />
                  <select name="revision_id" required mix={inputStyle}>
                    {revisions.map((r) => (
                      <option key={r.id ?? ''} value={r.id ?? ''}>
                        Rev {r.revision_label} ({r.status})
                      </option>
                    ))}
                  </select>
                  <select name="severity" mix={inputStyle}>
                    <option value="non_conformity">Non-Conformity (blocks approval)</option>
                    <option value="observation">Observation</option>
                    <option value="for_information">For Information</option>
                    <option value="survey_attention">Survey Attention (site surveyor follow-up)</option>
                  </select>
                  <input type="text" name="title" required placeholder="Comment title" mix={inputStyle} />
                  <input
                    type="text"
                    name="body"
                    required
                    placeholder="Technical comment details"
                    mix={wideInputStyle}
                  />
                  <button type="submit" mix={btnStyle}>
                    + Raise Comment
                  </button>
                </form>
              ) : null}

              {comments.length === 0 ? (
                <p mix={emptyStateStyle}>No technical comments raised on this drawing yet.</p>
              ) : (
                comments.map((c) => {
                  let responses = commentResponses.filter((r) => r.comment_id === c.id)
                  let rev = c.revision_id ? revisionById.get(c.revision_id) : null
                  let severityStyle =
                    c.severity === 'non_conformity'
                      ? badgeToneStyles.danger
                      : c.severity === 'survey_attention'
                        ? badgeToneStyles.warn
                        : badgeToneStyles.neutral
                  let open = isCommentOpen(c)
                  return (
                    <article key={c.id ?? ''} mix={commentCardStyle}>
                      <div mix={artifactLineStyle}>
                        <strong>
                          #{c.comment_no} {c.title}
                        </strong>
                        {rev ? <span mix={monoTextStyle}>Rev {rev.revision_label}</span> : null}
                        <span mix={[pillBaseStyle, severityStyle]}>{c.severity}</span>
                        <span mix={mutedHintStyle}>({c.status})</span>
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
                            mix={inlineFormStyle}
                          >
                            <input type="hidden" name="_csrf" value={csrfToken} />
                            <input type="hidden" name="return_to" value={selfHref} />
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
                              mix={inlineFormStyle}
                            >
                              <input type="hidden" name="_csrf" value={csrfToken} />
                              <input type="hidden" name="row_version" value={String(c.row_version ?? 1)} />
                              <input type="hidden" name="return_to" value={selfHref} />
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

            {canReview ? (
              <section mix={panelCardStyle}>
                <h2>3. Ready for Approval Letter</h2>
                {workflow.issuedLetterItem && workflow.issuedLetter ? (
                  <div mix={artifactLineStyle}>
                    <span mix={[pillBaseStyle, determinationTone(workflow.issuedLetterItem.determination)]}>
                      {(workflow.issuedLetterItem.determination ?? 'approved').replace(/_/g, ' ')}
                    </span>
                    <span>
                      Released on Approval Letter{' '}
                      <strong mix={monoTextStyle}>{workflow.issuedLetter.letter_no ?? 'ISSUED'}</strong>.
                    </span>
                    {workflow.issuedLetter.pdf_document_id && workflow.issuedLetter.pdf_version_id ? (
                      <a
                        href={routes.uploads.documentDownload.href({
                          documentId: workflow.issuedLetter.pdf_document_id,
                          versionId: workflow.issuedLetter.pdf_version_id,
                        })}
                        download={`${workflow.issuedLetter.letter_no ?? 'approval-letter'}.pdf`}
                        target="_blank"
                        rel="noopener noreferrer"
                        mix={compactActionLinkStyle}
                      >
                        Download Letter PDF
                      </a>
                    ) : null}
                  </div>
                ) : workflow.stagedLetterItem && workflow.stagedLetter ? (
                  <div mix={infoBannerCardStyle}>
                    <div>
                      <strong>Staged for Approval Letter:</strong>{' '}
                      <span>
                        Rev {latestRev?.revision_label} is queued in draft letter &ldquo;{workflow.stagedLetter.title}&rdquo; as{' '}
                        <strong>{(workflow.stagedLetterItem.determination ?? 'approved').replace(/_/g, ' ')}</strong>.
                      </span>
                    </div>
                    <a href={`${projectHref}?tab=letters`} mix={btnStyle}>
                      Open Approval Letters &amp; Release &rarr;
                    </a>
                  </div>
                ) : canStageLatestRev && latestRev?.id ? (
                  <>
                    <p mix={mutedHintStyle}>
                      Mark <strong>Rev {latestRev.revision_label}</strong> ready for release by staging it into a draft Approval Letter for discipline{' '}
                      <strong mix={monoTextStyle}>{doc.discipline_row_code}</strong>.
                      {workflow.openBlockingNcCount > 0
                        ? ` Note: ${workflow.openBlockingNcCount} open non-conformity comment(s) must be closed before the letter can be formally issued.`
                        : ' Once staged with other ready drawings, issue the batch Approval Letter on the Approval Letters page.'}
                    </p>
                    <form
                      method="post"
                      action={routes.planApproval.documentStageForLetter.href({ id: projectId, docId })}
                      mix={inlineFormStyle}
                    >
                      <input type="hidden" name="_csrf" value={csrfToken} />
                      <input type="hidden" name="revision_id" value={latestRev.id} />
                      <select name="letter_id" mix={inputStyle}>
                        {disciplineDraftLetters.map((dl) => (
                          <option key={dl.id ?? ''} value={dl.id ?? ''}>
                            Add to draft: {dl.title}
                          </option>
                        ))}
                        <option value="__new__">+ Create new draft Approval Letter ({doc.discipline_row_code})</option>
                      </select>
                      <select name="determination" mix={inputStyle}>
                        <option value="approved">Approved</option>
                        <option value="approved_with_comments">Approved with Comments</option>
                        <option value="examined_no_objection">Examined (No Objection)</option>
                        <option value="returned_for_resubmission">Returned for Resubmission</option>
                        <option value="rejected">Rejected</option>
                        <option value="noted_for_information">Noted for Information</option>
                      </select>
                      <input
                        type="text"
                        name="conditions_text"
                        placeholder="Remarks / conditions (optional)"
                        mix={wideInputStyle}
                      />
                      <label mix={artifactLineStyle}>
                        <input
                          type="checkbox"
                          name="requires_survey_verification"
                          checked={siteSurveyorComments.length > 0}
                        />
                        <span>Site Surveyor Follow-up (SAV)</span>
                      </label>
                      <input
                        type="text"
                        name="verification_scope"
                        placeholder="Site surveyor verification scope (if SAV)"
                        mix={inputStyle}
                      />
                      <button type="submit" mix={btnStyle}>
                        Stage for Approval Letter
                      </button>
                    </form>
                  </>
                ) : (
                  <p mix={emptyStateStyle}>
                    {revisions.length === 0
                      ? 'Upload a drawing revision and acknowledge its transmittal before staging for an Approval Letter.'
                      : 'Acknowledge the submitted transmittal above before staging this drawing for an Approval Letter.'}
                  </p>
                )}
              </section>
            ) : null}

            <section mix={panelCardStyle}>
              <h2>4. Revision History, Stamped Drawings &amp; Supporting Files</h2>
              {revisions.length === 0 ? (
                <p mix={emptyStateStyle}>No drawing revisions uploaded yet.</p>
              ) : (
                <div mix={tableRegionStyle}>
                  <table mix={dataTableStyle}>
                    <thead mix={tableHeadStyle}>
                      <tr>
                        <th mix={tableThStyle}>Revision</th>
                        <th mix={tableThStyle}>Transmittal</th>
                        <th mix={tableThStyle}>Original Drawing</th>
                        <th mix={tableThStyle}>Stamped / Signed Drawing</th>
                        <th mix={tableThStyle}>Approval Letter</th>
                        <th mix={tableThStyle}>Actions</th>
                      </tr>
                    </thead>
                    <tbody>
                      {revisions.map((r) => {
                        let revItems = r.id ? (letterItemsByRevisionId[r.id] ?? []) : []
                        return (
                          <tr key={r.id ?? ''} mix={tableTrStyle}>
                            <td mix={tableTdBoldStyle}>
                              <span mix={monoTextStyle}>Rev {r.revision_label}</span>
                            </td>
                            <td mix={tableTdStyle}>
                              {r.submission_no != null ? `#${r.submission_no} (${r.submission_status})` : '—'}
                            </td>
                            <td mix={tableTdStyle}>
                              <div mix={artifactLineStyle}>
                                <span>{r.file_name ?? '—'}</span>
                                {r.core_document_id && r.core_version_id && r.scan_status === 'clean' ? (
                                  <a
                                    href={routes.uploads.documentDownload.href({
                                      documentId: r.core_document_id,
                                      versionId: r.core_version_id,
                                    })}
                                    download={r.file_name ?? undefined}
                                    target="_blank"
                                    rel="noopener noreferrer"
                                    mix={compactActionLinkStyle}
                                  >
                                    Download
                                  </a>
                                ) : r.scan_status ? (
                                  <span mix={[pillBaseStyle, badgeToneStyles.warn]}>{r.scan_status}</span>
                                ) : null}
                              </div>
                            </td>
                            <td mix={tableTdStyle}>
                              {r.stamped_core_document_id && r.stamped_core_version_id ? (
                                <div mix={artifactLineStyle}>
                                  <span>{r.stamped_file_name ?? 'Stamped PDF'}</span>
                                  {r.stamped_scan_status === 'clean' ? (
                                    <a
                                      href={routes.uploads.documentDownload.href({
                                        documentId: r.stamped_core_document_id,
                                        versionId: r.stamped_core_version_id,
                                      })}
                                      download={r.stamped_file_name ?? undefined}
                                      target="_blank"
                                      rel="noopener noreferrer"
                                      mix={compactActionLinkStyle}
                                    >
                                      Download
                                    </a>
                                  ) : r.stamped_scan_status ? (
                                    <span mix={[pillBaseStyle, badgeToneStyles.warn]}>{r.stamped_scan_status}</span>
                                  ) : null}
                                </div>
                              ) : (
                                '—'
                              )}
                            </td>
                            <td mix={tableTdStyle}>
                              {revItems.length === 0 ? (
                                '—'
                              ) : (
                                revItems.map((li) => {
                                  let letter = li.letter_id ? letterById[li.letter_id] : null
                                  return (
                                    <div key={li.id ?? ''} mix={artifactLineStyle}>
                                      <span mix={[pillBaseStyle, determinationTone(li.determination)]}>
                                        {(li.determination ?? '').replace(/_/g, ' ')}
                                      </span>
                                      {li.letter_no ? <span mix={monoTextStyle}>{li.letter_no}</span> : null}
                                      {letter?.pdf_document_id && letter?.pdf_version_id ? (
                                        <a
                                          href={routes.uploads.documentDownload.href({
                                            documentId: letter.pdf_document_id,
                                            versionId: letter.pdf_version_id,
                                          })}
                                          download={`${letter.letter_no ?? 'approval-letter'}.pdf`}
                                          target="_blank"
                                          rel="noopener noreferrer"
                                          mix={compactActionLinkStyle}
                                        >
                                          Letter PDF
                                        </a>
                                      ) : null}
                                    </div>
                                  )
                                })
                              )}
                            </td>
                            <td mix={tableTdStyle}>
                              {r.submission_status === 'draft' && r.id ? (
                                <form
                                  method="post"
                                  action={routes.planApproval.revisionDetach.href({ id: projectId, revId: r.id })}
                                >
                                  <input type="hidden" name="_csrf" value={csrfToken} />
                                  <input type="hidden" name="return_to" value={selfHref} />
                                  <button type="submit" mix={secondaryBtnStyle}>
                                    Detach
                                  </button>
                                </form>
                              ) : (
                                '—'
                              )}
                            </td>
                          </tr>
                        )
                      })}
                    </tbody>
                  </table>
                </div>
              )}

              {supportingFiles.length > 0 ? (
                <>
                  <h3>Supporting Files &amp; Calculations</h3>
                  <div mix={tableRegionStyle}>
                    <table mix={dataTableStyle}>
                      <thead mix={tableHeadStyle}>
                        <tr>
                          <th mix={tableThStyle}>Type</th>
                          <th mix={tableThStyle}>File Name</th>
                          <th mix={tableThStyle}>Version</th>
                          <th mix={tableThStyle}>Download</th>
                        </tr>
                      </thead>
                      <tbody>
                        {supportingFiles.map((f) => (
                          <tr key={f.id} mix={tableTrStyle}>
                            <td mix={tableTdStyle}>{f.doc_type}</td>
                            <td mix={tableTdBoldStyle}>{f.file_name}</td>
                            <td mix={tableTdStyle}>r{f.revision_no}</td>
                            <td mix={tableTdStyle}>
                              {f.scan_status === 'clean' ? (
                                <a
                                  href={routes.uploads.documentDownload.href({
                                    documentId: f.document_id,
                                    versionId: f.id,
                                  })}
                                  download={f.file_name}
                                  target="_blank"
                                  rel="noopener noreferrer"
                                  mix={compactActionLinkStyle}
                                >
                                  Download
                                </a>
                              ) : (
                                <span mix={[pillBaseStyle, badgeToneStyles.warn]}>{f.scan_status}</span>
                              )}
                            </td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                </>
              ) : null}
            </section>
          </div>
        </main>
      </Document>
    )
  }
}
