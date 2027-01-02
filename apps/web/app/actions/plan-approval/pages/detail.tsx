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
import { StaffPicker } from '../../public/staff-picker.tsx'
import { DocumentUploadWidget } from '../../public/document-upload-widget.tsx'
import { routes } from '../../../routes.ts'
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

export type PlanApprovalTab = 'overview' | 'disciplines' | 'documents' | 'review' | 'letters' | 'handover'

export interface PaUploadedFileRow extends DocumentVersionRow {
  doc_type: string
  doc_title: string
}

export interface PlanApprovalDetailProps {
  role: string
  csrfToken: string
  tab: PlanApprovalTab
  project: PaProjectsRow
  parties: PaProjectPartiesRow[]
  contracts: PaConstructionContractsRow[]
  vessels: PaProjectVesselsRow[]
  projectDisciplines: PaProjectDisciplinesRow[]
  documents: PaDocumentsRow[]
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

const tabNavStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.5rem',
  marginBottom: '1rem',
  borderBottom: '1px solid var(--line)',
  paddingBottom: '0.5rem',
})

const tabLinkStyle = css({
  padding: '0.45rem 0.9rem',
  borderRadius: '7px',
  textDecoration: 'none',
  fontWeight: 600,
  fontSize: '0.9rem',
  color: 'var(--ink)',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
})

const activeTabLinkStyle = css({
  padding: '0.45rem 0.9rem',
  borderRadius: '7px',
  textDecoration: 'none',
  fontWeight: 600,
  fontSize: '0.9rem',
  color: 'var(--panel)',
  border: '1px solid var(--ink)',
  backgroundColor: 'var(--ink)',
})

const inlineFormStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.55rem',
  alignItems: 'center',
  marginBottom: '1rem',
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
  gap: '1.25rem',
})

const pillBaseStyle = css({
  display: 'inline-block',
  padding: '0.15rem 0.55rem',
  borderRadius: '999px',
  fontSize: '0.78rem',
  fontWeight: 600,
  textTransform: 'uppercase',
})

const secondaryBtnStyle = css({
  minBlockSize: '30px',
  padding: '0.25rem 0.65rem',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  border: '1px solid var(--line-strong)',
  borderRadius: '6px',
  fontWeight: 600,
  fontSize: '0.8rem',
  cursor: 'pointer',
})

const disabledBtnStyle = css({
  minBlockSize: '36px',
  padding: '0.4rem 0.9rem',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--muted)',
  border: '1px solid var(--line)',
  borderRadius: '6px',
  fontWeight: 600,
  fontSize: '0.86rem',
  cursor: 'not-allowed',
  opacity: 0.7,
})

const mutedHintStyle = css({
  fontSize: '0.8rem',
  color: 'var(--muted)',
})

const artifactLineStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.35rem',
  marginBottom: '0.2rem',
})

function determinationTone(det: string | null | undefined) {
  if (det === 'approved') return badgeToneStyles.success
  if (det === 'approved_with_comments' || det === 'noted' || det === 'for_information') {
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

function formatDocTypeTag(docType: string): string {
  if (docType === 'calculations') return 'Calc'
  if (docType === 'supporting_docs') return 'Support'
  if (docType === 'drawings') return 'Drawing'
  return docType
}

const commentCardStyle = css({
  border: '1px solid var(--line)',
  borderRadius: '8px',
  padding: '0.85rem 1rem',
  marginBottom: '0.75rem',
})

const TABS: Array<{ id: PlanApprovalTab; label: string }> = [
  { id: 'overview', label: 'Overview & Vessels' },
  { id: 'disciplines', label: 'Disciplines' },
  { id: 'documents', label: 'Documents & Submissions' },
  { id: 'review', label: 'Review & Comments' },
  { id: 'letters', label: 'Approval Letters' },
  { id: 'handover', label: 'Survey Handover' },
]

export function PlanApprovalDetailPage(handle: Handle<PlanApprovalDetailProps>) {
  return () => {
    let {
      role,
      csrfToken,
      tab,
      project,
      parties,
      contracts,
      vessels,
      projectDisciplines,
      documents,
      filesByPaDocumentId = {},
      submissions,
      revisions,
      comments,
      commentResponses,
      consultations,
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

    let letterById = new Map<string, PaLettersRow>()
    for (let l of letters) {
      if (l.id) letterById.set(l.id, l)
    }

    let letterItemsByRevisionId = new Map<string, PaLetterItemsRow[]>()
    for (let li of letterItems) {
      if (!li.revision_id) continue
      let bucket = letterItemsByRevisionId.get(li.revision_id)
      if (!bucket) {
        bucket = []
        letterItemsByRevisionId.set(li.revision_id, bucket)
      }
      bucket.push(li)
    }

    let revisionsByDocumentId = new Map<string, PaDocumentRevisionsRow[]>()
    let attachedCoreVersionIds = new Set<string>()
    for (let r of revisions) {
      if (r.core_version_id) attachedCoreVersionIds.add(r.core_version_id)
      if (r.stamped_core_version_id) attachedCoreVersionIds.add(r.stamped_core_version_id)
      if (!r.document_id) continue
      let bucket = revisionsByDocumentId.get(r.document_id)
      if (!bucket) {
        bucket = []
        revisionsByDocumentId.set(r.document_id, bucket)
      }
      bucket.push(r)
    }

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

    let draftSubmissions = submissions
      .filter((s): s is PaSubmissionsRow & { id: string } => s.status === 'draft' && Boolean(s.id))
      .map((s) => ({
        id: s.id,
        label: `#${s.submission_no}${s.transmittal_ref ? ` — ${s.transmittal_ref}` : ''} (draft)`,
      }))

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

          <nav aria-label="Project sections" mix={tabNavStyle}>
            {TABS.map((t) => (
              <a
                key={t.id}
                href={`${baseHref}?tab=${t.id}`}
                mix={tab === t.id ? activeTabLinkStyle : tabLinkStyle}
              >
                {t.label}
              </a>
            ))}
          </nav>

          {tab === 'overview' ? (
            <div mix={sectionStackStyle}>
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
                  <form method="post" action={routes.planApproval.contractCreate.href({ id: projectId })} mix={inlineFormStyle}>
                    <input type="hidden" name="_csrf" value={csrfToken} />
                    <select name="contract_kind" mix={inputStyle}>
                      <option value="original">Original</option>
                      <option value="amendment">Amendment</option>
                      <option value="option_exercise">Option Exercise</option>
                    </select>
                    <input type="text" name="contract_ref" required placeholder="Contract ref" mix={inputStyle} />
                    <input type="date" name="signed_date" required mix={inputStyle} />
                    <input type="text" name="class_rules_edition" required placeholder="Rules edition (e.g. MMS Rules 2026)" mix={inputStyle} />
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
                  <form method="post" action={routes.planApproval.vesselAdd.href({ id: projectId })} mix={inlineFormStyle}>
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

          {tab === 'disciplines' ? (
            <section mix={panelCardStyle}>
              <h2>Project Disciplines</h2>
              {canManage ? (
                <form method="post" action={routes.planApproval.disciplineCreate.href({ id: projectId })} mix={inlineFormStyle}>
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
                                      action={routes.planApproval.disciplineAssign.href({ id: projectId, disciplineId: discId })}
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
                                      action={routes.planApproval.disciplineClose.href({ id: projectId, disciplineId: discId })}
                                      mix={inlineFormStyle}
                                    >
                                      <input type="hidden" name="_csrf" value={csrfToken} />
                                      <input type="hidden" name="row_version" value={String(d.row_version ?? 1)} />
                                      <input type="text" name="reason" required placeholder="Close reason" mix={inputStyle} />
                                      <button type="submit" mix={btnStyle}>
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
          ) : null}

          {tab === 'documents' ? (
            <div mix={sectionStackStyle}>
              <section mix={panelCardStyle}>
                <h2>Registered Drawings &amp; Documents</h2>
                {projectDisciplines.length === 0 ? (
                  <p mix={emptyStateStyle}>
                    Add a discipline on the Disciplines tab before registering drawings or documents.
                  </p>
                ) : (
                  <form method="post" action={routes.planApproval.documentRegister.href({ id: projectId })} mix={inlineFormStyle}>
                    <input type="hidden" name="_csrf" value={csrfToken} />
                    <input type="text" name="document_no" required placeholder="Drawing No (e.g. HULL-001)" mix={inputStyle} />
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
                      + Register Document
                    </button>
                  </form>
                )}

                {documents.length === 0 ? (
                  <p mix={emptyStateStyle}>No documents registered yet.</p>
                ) : (
                  <div mix={tableRegionStyle}>
                    <table mix={dataTableStyle}>
                      <thead mix={tableHeadStyle}>
                        <tr>
                          <th mix={tableThStyle}>Doc No</th>
                          <th mix={tableThStyle}>Title</th>
                          <th mix={tableThStyle}>Discipline</th>
                          <th mix={tableThStyle}>Latest Rev</th>
                          <th mix={tableThStyle}>Determination &amp; Letter</th>
                          <th mix={tableThStyle}>Supporting Files</th>
                          <th mix={tableThStyle}>Status</th>
                        </tr>
                      </thead>
                      <tbody>
                        {documents.map((d) => {
                          let docRevs = d.id ? (revisionsByDocumentId.get(d.id) ?? []) : []
                          let latestRev = docRevs[0] ?? null
                          let latestLetterItem: PaLetterItemsRow | null = null
                          for (let rev of docRevs) {
                            if (!rev.id) continue
                            let items = letterItemsByRevisionId.get(rev.id)
                            if (items && items.length > 0) {
                              latestLetterItem = items[items.length - 1]
                              break
                            }
                          }
                          let latestLetter =
                            latestLetterItem?.letter_id ? letterById.get(latestLetterItem.letter_id) ?? null : null
                          let uploadedFiles = d.id ? (filesByPaDocumentId[d.id] ?? []) : []
                          let supportingFiles = uploadedFiles.filter((v) => !attachedCoreVersionIds.has(v.id))
                          return (
                            <tr key={d.id ?? ''} mix={tableTrStyle}>
                              <td mix={tableTdBoldStyle}>
                                <span mix={monoTextStyle}>{d.document_no}</span>
                              </td>
                              <td mix={tableTdStyle}>{d.title}</td>
                              <td mix={tableTdStyle}>{d.discipline_row_code}</td>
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
                                    ) : latestRev.scan_status ? (
                                      <span mix={[pillBaseStyle, badgeToneStyles.warn]}>{latestRev.scan_status}</span>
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
                                  </div>
                                ) : d.latest_revision_label ? (
                                  <span mix={monoTextStyle}>Rev {d.latest_revision_label}</span>
                                ) : (
                                  '—'
                                )}
                              </td>
                              <td mix={tableTdStyle}>
                                {latestLetterItem ? (
                                  <div mix={artifactLineStyle}>
                                    <span mix={[pillBaseStyle, determinationTone(latestLetterItem.determination)]}>
                                      {formatDetermination(latestLetterItem.determination)}
                                    </span>
                                    {latestLetterItem.letter_no ? (
                                      <span mix={monoTextStyle}>{latestLetterItem.letter_no}</span>
                                    ) : null}
                                    {latestLetter?.pdf_document_id && latestLetter?.pdf_version_id ? (
                                      <a
                                        href={routes.uploads.documentDownload.href({
                                          documentId: latestLetter.pdf_document_id,
                                          versionId: latestLetter.pdf_version_id,
                                        })}
                                        download={`${latestLetter.letter_no ?? 'approval-letter'}.pdf`}
                                        target="_blank"
                                        rel="noopener noreferrer"
                                        mix={compactActionLinkStyle}
                                      >
                                        Letter PDF
                                      </a>
                                    ) : null}
                                  </div>
                                ) : (
                                  '—'
                                )}
                              </td>
                              <td mix={tableTdStyle}>
                                {supportingFiles.length === 0 ? (
                                  '—'
                                ) : (
                                  <>
                                    {supportingFiles.slice(0, 3).map((v) => (
                                      <div key={v.id} mix={artifactLineStyle}>
                                        <span mix={[pillBaseStyle, badgeToneStyles.neutral]}>
                                          {formatDocTypeTag(v.doc_type)}
                                        </span>
                                        <span>{v.file_name}</span>
                                        <span mix={monoTextStyle}>(r{v.revision_no})</span>
                                        {v.scan_status === 'clean' ? (
                                          <a
                                            href={routes.uploads.documentDownload.href({
                                              documentId: v.document_id,
                                              versionId: v.id,
                                            })}
                                            download={v.file_name}
                                            target="_blank"
                                            rel="noopener noreferrer"
                                            mix={compactActionLinkStyle}
                                          >
                                            Download
                                          </a>
                                        ) : (
                                          <span mix={[pillBaseStyle, badgeToneStyles.warn]}>{v.scan_status}</span>
                                        )}
                                      </div>
                                    ))}
                                    {supportingFiles.length > 3 ? (
                                      <span mix={monoTextStyle}>+{supportingFiles.length - 3} more</span>
                                    ) : null}
                                  </>
                                )}
                              </td>
                              <td mix={tableTdStyle}>{d.status}</td>
                            </tr>
                          )
                        })}
                      </tbody>
                    </table>
                  </div>
                )}

              </section>

              {documents.length > 0 &&
              (role === 'ext_user' ||
                role === 'int_surveyor' ||
                role === 'int_coordinator' ||
                role === 'int_manager' ||
                role === 'int_sysadmin') ? (
                <section mix={panelCardStyle}>
                  <h2>Upload &amp; Attach Files</h2>
                  <p mix={mutedHintStyle}>
                    Upload a drawing revision to attach it to a draft transmittal, then submit the transmittal below.
                  </p>
                  <DocumentUploadWidget
                    csrf={csrfToken}
                    entityType="pa_document"
                    entityOptions={documents
                      .filter((d): d is PaDocumentsRow & { id: string } => Boolean(d.id))
                      .map((d) => ({
                        value: d.id,
                        label: `${d.document_no} — ${d.title}`,
                      }))}
                    entitySelectLabel="Registered Document"
                    docTypeOptions={[
                      { value: 'drawings', label: 'Drawing / Plan' },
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
                    heading="Upload Drawing Revision / Stamped Drawing / Supporting File"
                    buttonLabel="Upload & Attach"
                  />
                </section>
              ) : null}

              <section mix={panelCardStyle}>
                <h2>Transmittals / Submissions</h2>
                <form method="post" action={routes.planApproval.submissionCreate.href({ id: projectId })} mix={inlineFormStyle}>
                  <input type="hidden" name="_csrf" value={csrfToken} />
                  <input type="text" name="transmittal_ref" placeholder="Transmittal reference" mix={inputStyle} />
                  <button type="submit" mix={btnStyle}>
                    + New Draft Submission
                  </button>
                </form>

                {submissions.length === 0 ? (
                  <p mix={emptyStateStyle}>No submissions yet.</p>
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
                                    <form method="post" action={routes.planApproval.submissionSubmit.href({ id: projectId, subId: s.id })}>
                                      <input type="hidden" name="_csrf" value={csrfToken} />
                                      <input type="hidden" name="row_version" value={String(s.row_version ?? 1)} />
                                      <button type="submit" mix={btnStyle}>
                                        Submit
                                      </button>
                                    </form>
                                  ) : (
                                    <div mix={artifactLineStyle}>
                                      <button type="button" disabled mix={disabledBtnStyle}>
                                        Submit
                                      </button>
                                      <span mix={mutedHintStyle}>Attach a revision above first</span>
                                    </div>
                                  )
                                ) : null}
                                {s.status === 'submitted' && isInternal && s.id ? (
                                  <form method="post" action={routes.planApproval.submissionAcknowledge.href({ id: projectId, subId: s.id })}>
                                    <input type="hidden" name="_csrf" value={csrfToken} />
                                    <input type="hidden" name="row_version" value={String(s.row_version ?? 1)} />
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
                <h2>Drawing Revisions &amp; Approval Artifacts</h2>
                {revisions.length === 0 ? (
                  <p mix={emptyStateStyle}>
                    No drawing revisions attached to a transmittal yet. Upload a Drawing / Plan above to attach Rev A.
                  </p>
                ) : (
                  <div mix={tableRegionStyle}>
                    <table mix={dataTableStyle}>
                      <thead mix={tableHeadStyle}>
                        <tr>
                          <th mix={tableThStyle}>Drawing</th>
                          <th mix={tableThStyle}>Revision &amp; Transmittal</th>
                          <th mix={tableThStyle}>Original Drawing</th>
                          <th mix={tableThStyle}>Approved / Stamped Drawing</th>
                          <th mix={tableThStyle}>Determination &amp; Approval Letter</th>
                          <th mix={tableThStyle}>Status</th>
                          <th mix={tableThStyle}>Actions</th>
                        </tr>
                      </thead>
                      <tbody>
                        {revisions.map((r) => {
                          let revLetterItems = r.id ? (letterItemsByRevisionId.get(r.id) ?? []) : []
                          return (
                            <tr key={r.id ?? ''} mix={tableTrStyle}>
                              <td mix={tableTdBoldStyle}>
                                <span mix={monoTextStyle}>{r.document_no}</span>
                                {r.document_title ? ` — ${r.document_title}` : ''}
                              </td>
                              <td mix={tableTdStyle}>
                                <div mix={artifactLineStyle}>
                                  <span mix={monoTextStyle}>Rev {r.revision_label}</span>
                                  {r.submission_no != null ? (
                                    <span>
                                      · Transmittal #{r.submission_no} ({r.submission_status})
                                    </span>
                                  ) : null}
                                </div>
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
                                {revLetterItems.length === 0 ? (
                                  '—'
                                ) : (
                                  revLetterItems.map((li) => {
                                    let letter = li.letter_id ? letterById.get(li.letter_id) ?? null : null
                                    return (
                                      <div key={li.id ?? ''} mix={artifactLineStyle}>
                                        <span mix={[pillBaseStyle, determinationTone(li.determination)]}>
                                          {formatDetermination(li.determination)}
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
                                            Download PDF
                                          </a>
                                        ) : null}
                                      </div>
                                    )
                                  })
                                )}
                              </td>
                              <td mix={tableTdStyle}>{r.status}</td>
                              <td mix={tableTdStyle}>
                                {r.submission_status === 'draft' && r.id ? (
                                  <form
                                    method="post"
                                    action={routes.planApproval.revisionDetach.href({ id: projectId, revId: r.id })}
                                  >
                                    <input type="hidden" name="_csrf" value={csrfToken} />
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
              </section>
            </div>
          ) : null}

          {tab === 'review' ? (
            <div mix={sectionStackStyle}>
              <section mix={panelCardStyle}>
                <h2>Technical Review Comments</h2>
                {canReview && revisions.length > 0 ? (
                  <form method="post" action={routes.planApproval.commentCreate.href({ id: projectId })} mix={inlineFormStyle}>
                    <input type="hidden" name="_csrf" value={csrfToken} />
                    <select name="revision_id" required mix={inputStyle}>
                      <option value="">Select revision...</option>
                      {revisions.map((r) => (
                        <option key={r.id ?? ''} value={r.id ?? ''}>
                          {r.document_no} Rev {r.revision_label} ({r.status})
                        </option>
                      ))}
                    </select>
                    <select name="severity" mix={inputStyle}>
                      <option value="non_conformity">Non-Conformity (blocks approval)</option>
                      <option value="observation">Observation</option>
                      <option value="for_information">For Information</option>
                      <option value="survey_attention">Survey Attention</option>
                    </select>
                    <input type="text" name="title" required placeholder="Comment title" mix={inputStyle} />
                    <input type="text" name="body" required placeholder="Technical comment details" mix={inputStyle} />
                    <button type="submit" mix={btnStyle}>
                      + Raise Comment
                    </button>
                  </form>
                ) : null}

                {comments.length === 0 ? (
                  <p mix={emptyStateStyle}>No review comments raised.</p>
                ) : (
                  comments.map((c) => {
                    let responses = commentResponses.filter((r) => r.comment_id === c.id)
                    let severityStyle =
                      c.severity === 'non_conformity'
                        ? badgeToneStyles.danger
                        : c.severity === 'survey_attention'
                          ? badgeToneStyles.warn
                          : badgeToneStyles.neutral
                    return (
                      <article key={c.id ?? ''} mix={commentCardStyle}>
                        <div>
                          <strong>
                            #{c.comment_no} {c.title}
                          </strong>{' '}
                          <span mix={[pillBaseStyle, severityStyle]}>{c.severity}</span> ({c.status})
                        </div>
                        <p>{c.body}</p>
                        {responses.length > 0 ? (
                          <ul>
                            {responses.map((r) => (
                              <li key={r.id ?? ''}>
                                <strong>{r.created_by_name ?? 'User'}</strong>{r.responder_org_name ? ` (${r.responder_org_name})` : ''}: {r.body}
                              </li>
                            ))}
                          </ul>
                        ) : null}
                        {c.status !== 'closed' && c.status !== 'carried_to_survey' && c.status !== 'withdrawn' && c.id ? (
                          <div mix={sectionStackStyle}>
                            <form
                              method="post"
                              action={routes.planApproval.commentRespond.href({ id: projectId, commentId: c.id })}
                              mix={inlineFormStyle}
                            >
                              <input type="hidden" name="_csrf" value={csrfToken} />
                              <input type="text" name="body" required placeholder="Post response..." mix={inputStyle} />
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
                                <select name="status" mix={inputStyle}>
                                  <option value="closed">Close</option>
                                  <option value="carried_to_survey">Carry to Survey</option>
                                  <option value="withdrawn">Withdraw</option>
                                </select>
                                <input
                                  type="text"
                                  name="closure_note"
                                  required
                                  placeholder="Closure note (e.g. verified in Rev B)"
                                  mix={inputStyle}
                                />
                                <button type="submit" mix={btnStyle}>
                                  Close Comment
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

              {isInternal ? (
                <section mix={panelCardStyle}>
                  <h2>Internal Inter-Discipline Consultations</h2>
                  {consultations.length === 0 ? (
                    <p mix={emptyStateStyle}>No internal consultations recorded.</p>
                  ) : (
                    <div mix={tableRegionStyle}>
                      <table mix={dataTableStyle}>
                        <thead mix={tableHeadStyle}>
                          <tr>
                            <th mix={tableThStyle}>Document</th>
                            <th mix={tableThStyle}>Target Discipline</th>
                            <th mix={tableThStyle}>Question</th>
                            <th mix={tableThStyle}>Status</th>
                            <th mix={tableThStyle}>Response</th>
                          </tr>
                        </thead>
                        <tbody>
                          {consultations.map((co) => (
                            <tr key={co.id ?? ''} mix={tableTrStyle}>
                              <td mix={tableTdBoldStyle}>
                                {co.document_no} Rev {co.revision_label}
                              </td>
                              <td mix={tableTdStyle}>{co.target_discipline_row_code}</td>
                              <td mix={tableTdStyle}>{co.question}</td>
                              <td mix={tableTdStyle}>{co.status}</td>
                              <td mix={tableTdStyle}>{co.response_text ?? '—'}</td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                  )}
                </section>
              ) : null}
            </div>
          ) : null}

          {tab === 'letters' ? (
            <section mix={panelCardStyle}>
              <h2>Approval &amp; Examination Letters</h2>
              {canReview && projectDisciplines.length > 0 ? (
                <form method="post" action={routes.planApproval.letterCreate.href({ id: projectId })} mix={inlineFormStyle}>
                  <input type="hidden" name="_csrf" value={csrfToken} />
                  <select name="discipline_id" required mix={inputStyle}>
                    <option value="">Select discipline...</option>
                    {projectDisciplines.map((d) => (
                      <option key={d.id ?? ''} value={d.id ?? ''}>
                        {d.discipline_row_code} — {d.description ?? d.discipline_label}
                      </option>
                    ))}
                  </select>
                  <select name="letter_kind" mix={inputStyle}>
                    <option value="approval">Approval</option>
                    <option value="comment_sheet">Comment Sheet</option>
                    <option value="rejection">Rejection</option>
                    <option value="superseding_approval">Superseding Approval</option>
                  </select>
                  <input type="text" name="title" required placeholder="Letter title" mix={inputStyle} />
                  <button type="submit" mix={btnStyle}>
                    + Draft Letter
                  </button>
                </form>
              ) : null}

              {letters.length === 0 ? (
                <p mix={emptyStateStyle}>No letters drafted or issued yet.</p>
              ) : (
                <div mix={tableRegionStyle}>
                  <table mix={dataTableStyle}>
                    <thead mix={tableHeadStyle}>
                      <tr>
                        <th mix={tableThStyle}>Letter No</th>
                        <th mix={tableThStyle}>Title</th>
                        <th mix={tableThStyle}>Kind</th>
                        <th mix={tableThStyle}>Items</th>
                        <th mix={tableThStyle}>Status</th>
                        <th mix={tableThStyle}>Render</th>
                        <th mix={tableThStyle}>Actions</th>
                      </tr>
                    </thead>
                    <tbody>
                      {letters.map((l) => {
                        let items = letterItems.filter((li) => li.letter_id === l.id)
                        return (
                          <tr key={l.id ?? ''} mix={tableTrStyle}>
                            <td mix={tableTdBoldStyle}>
                              <span mix={monoTextStyle}>{l.letter_no ?? 'DRAFT'}</span>
                            </td>
                            <td mix={tableTdStyle}>{l.title}</td>
                            <td mix={tableTdStyle}>{l.letter_kind}</td>
                            <td mix={tableTdStyle}>
                              {items.length === 0 ? (
                                <span mix={emptyStateStyle}>0 items</span>
                              ) : (
                                <div mix={sectionStackStyle}>
                                  {items.map((li) => (
                                    <div key={li.id ?? ''} mix={artifactLineStyle}>
                                      <span mix={monoTextStyle}>
                                        {li.document_no} Rev {li.revision_label}
                                      </span>
                                      <span mix={[pillBaseStyle, determinationTone(li.determination)]}>
                                        {formatDetermination(li.determination)}
                                      </span>
                                      {li.requires_survey_verification ? (
                                        <span mix={[pillBaseStyle, badgeToneStyles.warn]}>SAV</span>
                                      ) : null}
                                    </div>
                                  ))}
                                </div>
                              )}
                            </td>
                            <td mix={tableTdStyle}>{l.status}</td>
                            <td mix={tableTdStyle}>{l.render_status}</td>
                            <td mix={tableTdStyle}>
                              <div mix={sectionStackStyle}>
                                <div mix={artifactLineStyle}>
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
                                  ) : null}
                                  {l.status === 'draft' && (role === 'int_surveyor' || role === 'int_manager') && l.id ? (
                                    <form
                                      method="post"
                                      action={routes.planApproval.letterIssue.href({ id: projectId, letterId: l.id })}
                                      mix={inlineFormStyle}
                                    >
                                      <input type="hidden" name="_csrf" value={csrfToken} />
                                      <input type="hidden" name="row_version" value={String(l.row_version ?? 1)} />
                                      <input type="text" name="reason" required placeholder="Issuance reason" mix={inputStyle} />
                                      <button type="submit" mix={btnStyle}>
                                        Issue Letter
                                      </button>
                                    </form>
                                  ) : null}
                                </div>
                                {l.status === 'draft' && canReview && revisions.length > 0 && l.id ? (
                                  <form
                                    method="post"
                                    action={routes.planApproval.letterAddItem.href({ id: projectId, letterId: l.id })}
                                    mix={inlineFormStyle}
                                  >
                                    <input type="hidden" name="_csrf" value={csrfToken} />
                                    <select name="revision_id" required mix={inputStyle}>
                                      <option value="">Add drawing revision...</option>
                                      {revisions.map((r) => (
                                        <option key={r.id ?? ''} value={r.id ?? ''}>
                                          {r.document_no} Rev {r.revision_label} ({r.status})
                                        </option>
                                      ))}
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
                                      mix={inputStyle}
                                    />
                                    <label mix={artifactLineStyle}>
                                      <input type="checkbox" name="requires_survey_verification" />
                                      <span>SAV</span>
                                    </label>
                                    <input
                                      type="text"
                                      name="verification_scope"
                                      placeholder="Survey verification scope (if SAV)"
                                      mix={inputStyle}
                                    />
                                    <button type="submit" mix={btnStyle}>
                                      + Add Item
                                    </button>
                                  </form>
                                ) : null}
                              </div>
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

          {tab === 'handover' ? (
            <section mix={panelCardStyle}>
              <h2>Survey Attention &amp; Handover Items</h2>
              {surveyAttention.length === 0 ? (
                <p mix={emptyStateStyle}>No survey attention items generated for this project.</p>
              ) : (
                <div mix={tableRegionStyle}>
                  <table mix={dataTableStyle}>
                    <thead mix={tableHeadStyle}>
                      <tr>
                        <th mix={tableThStyle}>Vessel</th>
                        <th mix={tableThStyle}>Document</th>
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
                                <input type="text" name="verification_note" required placeholder="Verification note" mix={inputStyle} />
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
        </main>
      </Document>
    )
  }
}
