import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { Document } from '../../document.tsx'
import {
  alertBannerStyle,
  breadcrumbNavStyle,
  compactActionLinkStyle,
  dataTableStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  mutedNoteStyle,
  pageShellStyle,
  panelCardStyle,
  sectionTitleStyle,
  successBannerStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'
import { StatusBadge } from '../components/status-badge.tsx'
import type { TriageDetailProps } from '../types.ts'

const titleRowStyle = css({ display: 'flex', alignItems: 'center', gap: '0.75rem', flexWrap: 'wrap' })
const stationLabelStyle = css({ fontSize: '0.88rem', color: 'var(--muted)' })
const stationValueStyle = css({ fontSize: '1.05rem', color: 'var(--ink)' })
const readOnlyNoticeStyle = css({
  padding: '0.85rem 1rem',
  backgroundColor: 'var(--warn-bg)',
  color: 'var(--warn-ink)',
  border: '1px solid var(--warn-line)',
  borderRadius: '8px',
  marginBottom: '1.5rem',
})
const detailsGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(20rem, 1fr))',
  gap: '1.25rem',
  marginBottom: '1.5rem',
})
const detailsCardStyle = css({
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line)',
  padding: '1.15rem 1.35rem',
  borderRadius: '10px',
})
const cardHeadingStyle = css({ margin: '0 0 0.75rem', borderBottom: '1px solid var(--line)', paddingBottom: '0.45rem' })
const cardParagraphStyle = css({ margin: '0 0 0.45rem', fontSize: '0.92rem' })
const marginBottomHalfRem = css({ marginBottom: '0.5rem' })
const tagsContainerStyle = css({ display: 'flex', flexWrap: 'wrap', gap: '0.35rem', marginTop: '0.35rem' })
const tagBadgeStyle = css({
  padding: '0.2rem 0.55rem',
  backgroundColor: 'var(--success-bg)',
  color: 'var(--success-ink)',
  border: '1px solid var(--success-line)',
  borderRadius: '6px',
  fontSize: '0.8rem',
  fontWeight: 600,
})
const scopeParagraphStyle = css({ margin: '0.5rem 0 0.4rem', fontSize: '0.92rem' })
const agentInfoStyle = css({ marginTop: '0.5rem', fontSize: '0.85rem', color: 'var(--muted)' })
const decisionSectionStyle = css({
  border: '2px solid var(--accent)',
  borderRadius: '10px',
  padding: '1.5rem',
  backgroundColor: 'var(--panel)',
  marginBottom: '1.5rem',
})
const decisionHeadingStyle = css({ margin: '0 0 0.75rem', color: 'var(--accent)' })
const decisionDescriptionStyle = css({ color: 'var(--muted)', marginBottom: '1.25rem' })
const decisionGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(18rem, 1fr))',
  gap: '1.25rem',
})
const decisionCardBase = {
  padding: '1rem 1.1rem',
  borderRadius: '8px',
  borderStyle: 'solid',
  borderWidth: '1px',
}
const acceptCardStyle = css({ ...decisionCardBase, borderColor: 'var(--success-line)', backgroundColor: 'var(--panel-subtle)' })
const acceptHeadingStyle = css({ margin: '0 0 0.5rem', color: 'var(--success-ink)' })
const clarifyCardStyle = css({ ...decisionCardBase, borderColor: 'var(--warn-line)', backgroundColor: 'var(--panel-subtle)' })
const clarifyHeadingStyle = css({ margin: '0 0 0.5rem', color: 'var(--warn-ink)' })
const transferCardStyle = css({ ...decisionCardBase, borderColor: 'var(--info-line)', backgroundColor: 'var(--panel-subtle)' })
const transferHeadingStyle = css({ margin: '0 0 0.5rem', color: 'var(--info-ink)' })
const rejectCardStyle = css({ ...decisionCardBase, borderColor: 'var(--danger-line)', backgroundColor: 'var(--panel-subtle)' })
const rejectHeadingStyle = css({ margin: '0 0 0.5rem', color: 'var(--danger-ink)' })
const formFieldGroupStyle = css({ marginBottom: '0.75rem' })
const fieldLabelBoldStyle = css({ display: 'block', fontSize: '0.85rem', fontWeight: 600, marginBottom: '0.25rem' })
const fieldLabelStyle = css({ display: 'block', fontSize: '0.85rem', marginBottom: '0.25rem', color: 'var(--muted)' })
const textInputStyle = css({
  width: '100%',
  padding: '0.45rem 0.65rem',
  border: '1px solid var(--line-strong)',
  borderRadius: '6px',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
})
const actionBtnBase = {
  padding: '0.5rem 1rem',
  border: '1px solid transparent',
  borderRadius: '6px',
  fontWeight: 600,
  cursor: 'pointer',
}
const acceptButtonStyle = css({ ...actionBtnBase, backgroundColor: 'var(--success-bg)', color: 'var(--success-ink)', borderColor: 'var(--success-line)' })
const clarifyButtonStyle = css({ ...actionBtnBase, backgroundColor: 'var(--warn-bg)', color: 'var(--warn-ink)', borderColor: 'var(--warn-line)' })
const transferButtonStyle = css({ ...actionBtnBase, backgroundColor: 'var(--info-bg)', color: 'var(--info-ink)', borderColor: 'var(--info-line)' })
const rejectButtonStyle = css({ ...actionBtnBase, backgroundColor: 'var(--danger-bg)', color: 'var(--danger-ink)', borderColor: 'var(--danger-line)' })
const statusBoxStyle = css({
  padding: '1rem 1.25rem',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
  borderRadius: '8px',
  marginBottom: '1.5rem',
})
const triageNotesMarginStyle = css({ margin: '0.5rem 0 0' })
const auditDescriptionStyle = css({ color: 'var(--muted)', fontSize: '0.9rem' })
const actorIdSubStyle = css({ fontSize: '0.75rem', color: 'var(--muted)' })
const dashMutedStyle = css({ color: 'var(--muted)' })
const auditDetailCellStyle = css({ padding: '0.6rem 0.75rem', fontSize: '0.8rem', color: 'var(--muted)' })

export function TriageDetailPage(handle: Handle<TriageDetailProps>) {
  return () => {
    let { csrf, role, request, documents, versions = [], stations, auditEvents, message, error } = handle.props
    let canTriage = ['int_coordinator', 'int_manager'].includes(role)
    let isPending = request.status === 'submitted'
    let isReadOnly = !canTriage

    // Other stations for transfer
    let otherStations = stations.filter((s) => s.id !== request.office_unit_id)

    return (
      <Document title={`Triage ${request.request_no}`}>
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.triage.queue.href()}>Triage Queue</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">{request.request_no}</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <div mix={titleRowStyle}>
                <h1 mix={heroTitleStyle}>Triage: {request.request_no}</h1>
                <StatusBadge status={request.status} />
              </div>
              <p mix={heroSubtitleStyle}>
                {request.ship_id ? (
                  <>
                    Vessel:{' '}
                    <strong>
                      <a href={routes.ships.detail.href({ id: request.ship_id })}>{request.ship_name}</a>
                    </strong>{' '}
                    (IMO: {request.ship_imo_number})
                  </>
                ) : (
                  <>
                    Scope: <strong>Company DOC Audit</strong>
                  </>
                )}{' '}
                | Requesting Organization: <strong>{request.org_name}</strong>
              </p>
            </div>
            <div>
              <span mix={stationLabelStyle}>Attending Station:</span>{' '}
              <strong mix={stationValueStyle}>{request.station_name}</strong>
            </div>
          </header>

          {message ? <p role="status" mix={successBannerStyle}>{message}</p> : null}
          {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

          {/* Read-only notification for interns / compliance */}
          {isReadOnly ? (
            <div mix={readOnlyNoticeStyle}>
              <strong>Notice:</strong> Your current capability role (<code>{role}</code>) has read-only access to this queue. Triage and transfer decisions require coordinator or manager authority.
            </div>
          ) : null}

          {/* Request details summary */}
          <section mix={detailsGridStyle}>
            <div mix={detailsCardStyle}>
              <h3 mix={cardHeadingStyle}>Port Stay & Schedule</h3>
              <p mix={cardParagraphStyle}>
                <strong>Port:</strong> {request.port_name}, {request.port_country} {request.port_code ? `(${request.port_code})` : ''}
              </p>
              <p mix={cardParagraphStyle}>
                <strong>Arrival (ETA):</strong> {new Date(request.estimated_arrival).toLocaleString()}
              </p>
              <p mix={cardParagraphStyle}>
                <strong>Departure (ETD):</strong> {new Date(request.estimated_departure).toLocaleString()}
              </p>
              <p mix={cardParagraphStyle}>
                <strong>Current Station:</strong> {request.station_name}
              </p>
            </div>

            <div mix={detailsCardStyle}>
              <h3 mix={cardHeadingStyle}>Requested Attendance Scope</h3>
              <div mix={marginBottomHalfRem}>
                <strong>Survey Types:</strong>
                <div mix={tagsContainerStyle}>
                  {request.survey_types?.length > 0 ? (
                    request.survey_types.map((st) => (
                      <span key={st} mix={tagBadgeStyle}>
                        {st}
                      </span>
                    ))
                  ) : (
                    <span mix={mutedNoteStyle}>None</span>
                  )}
                </div>
              </div>
              {request.scope_description ? (
                <p mix={scopeParagraphStyle}>
                  <strong>Client Scope:</strong> {request.scope_description}
                </p>
              ) : null}
              {request.agent_contact && Object.keys(request.agent_contact).length > 0 ? (
                <div mix={agentInfoStyle}>
                  <strong>Port Agent:</strong> {request.agent_contact.name ?? ''} | {request.agent_contact.email ?? ''} | {request.agent_contact.phone ?? ''}
                </div>
              ) : null}
            </div>
          </section>

          {/* Attached documents */}
          <section mix={panelCardStyle}>
            <h3 mix={sectionTitleStyle}>Attached Documents ({versions.length})</h3>
            {versions.length === 0 ? (
              <p mix={mutedNoteStyle}>No documents attached by client.</p>
            ) : (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th scope="col" mix={tableThStyle}>File Name</th>
                      <th scope="col" mix={tableThStyle}>Revision</th>
                      <th scope="col" mix={tableThStyle}>MIME</th>
                      <th scope="col" mix={tableThStyle}>Size</th>
                      <th scope="col" mix={tableThStyle}>Uploaded</th>
                      <th scope="col" mix={tableThStyle}>Download</th>
                    </tr>
                  </thead>
                  <tbody>
                    {versions.map((v) => (
                      <tr key={v.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>{v.file_name}</td>
                        <td mix={tableTdStyle}>r{v.revision_no}</td>
                        <td mix={tableTdStyle}>{v.mime_type}</td>
                        <td mix={tableTdStyle}>{(v.byte_size / 1024).toFixed(1)} KB</td>
                        <td mix={tableTdStyle}>{new Date(v.created_at).toLocaleDateString()}</td>
                        <td mix={tableTdStyle}>
                          <a
                            href={routes.uploads.documentDownload.href({ documentId: v.document_id, versionId: v.id })}
                            mix={compactActionLinkStyle}
                          >
                            Download
                          </a>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>

          {/* Triage Decision Section (visible for coordinators/managers) */}
          {canTriage && isPending ? (
            <section mix={decisionSectionStyle}>
              <h2 mix={decisionHeadingStyle}>Station Triage Decision</h2>
              <p mix={decisionDescriptionStyle}>
                Review request feasibility against surveyor resources and port coverage. All decisions are regulated business events recorded in the audit trail with your authority snapshot.
              </p>

              <div mix={decisionGridStyle}>
                {/* 1. Accept Request */}
                <div mix={acceptCardStyle}>
                  <h4 mix={acceptHeadingStyle}>✅ Accept Request</h4>
                  <form method="post" action={routes.triage.accept.href({ id: request.id })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <div mix={formFieldGroupStyle}>
                      <label mix={fieldLabelBoldStyle}>
                        Mandatory Reason *
                      </label>
                      <input
                        type="text"
                        name="reason"
                        required
                        placeholder="e.g. Scope verified, surveyor team available"
                        mix={textInputStyle}
                      />
                    </div>
                    <div mix={formFieldGroupStyle}>
                      <label mix={fieldLabelStyle}>
                        Triage Notes (Optional)
                      </label>
                      <textarea
                        name="triage_notes"
                        rows={2}
                        placeholder="Attending team assignment or scheduling notes..."
                        mix={textInputStyle}
                      />
                    </div>
                    <button
                      type="submit"
                      mix={acceptButtonStyle}
                    >
                      Accept for Attendance
                    </button>
                  </form>
                </div>

                {/* 2. Request Clarification */}
                <div mix={clarifyCardStyle}>
                  <h4 mix={clarifyHeadingStyle}>⚠️ Request Clarification</h4>
                  <form method="post" action={routes.triage.clarify.href({ id: request.id })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <div mix={formFieldGroupStyle}>
                      <label mix={fieldLabelBoldStyle}>
                        Mandatory Reason *
                      </label>
                      <input
                        type="text"
                        name="reason"
                        required
                        placeholder="e.g. Missing thickness measurement report"
                        mix={textInputStyle}
                      />
                    </div>
                    <div mix={formFieldGroupStyle}>
                      <label mix={fieldLabelStyle}>
                        Details for Client (Optional)
                      </label>
                      <textarea
                        name="notes"
                        rows={2}
                        placeholder="Specify requirements for resubmission..."
                        mix={textInputStyle}
                      />
                    </div>
                    <button
                      type="submit"
                      mix={clarifyButtonStyle}
                    >
                      Request Clarification
                    </button>
                  </form>
                </div>

                {/* 3. Station Transfer */}
                <div mix={transferCardStyle}>
                  <h4 mix={transferHeadingStyle}>🔄 Transfer Station</h4>
                  <form method="post" action={routes.triage.transfer.href({ id: request.id })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <div mix={formFieldGroupStyle}>
                      <label mix={fieldLabelBoldStyle}>
                        Target Station *
                      </label>
                      <select name="new_office_unit_id" required mix={textInputStyle}>
                        <option value="">-- Select Destination Station --</option>
                        {otherStations.map((st) => (
                          <option key={st.id} value={st.id}>
                            {st.name} ({st.code})
                          </option>
                        ))}
                      </select>
                    </div>
                    <div mix={formFieldGroupStyle}>
                      <label mix={fieldLabelBoldStyle}>
                        Mandatory Justification Reason *
                      </label>
                      <input
                        type="text"
                        name="reason"
                        required
                        placeholder="e.g. Vessel diverted to Ningbo port due to congestion"
                        mix={textInputStyle}
                      />
                    </div>
                    <button
                      type="submit"
                      mix={transferButtonStyle}
                    >
                      Transfer Request
                    </button>
                  </form>
                </div>

                {/* 4. Reject Request */}
                <div mix={rejectCardStyle}>
                  <h4 mix={rejectHeadingStyle}>⛔ Reject Request</h4>
                  <form method="post" action={routes.triage.reject.href({ id: request.id })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <div mix={formFieldGroupStyle}>
                      <label mix={fieldLabelBoldStyle}>
                        Mandatory Reason *
                      </label>
                      <input
                        type="text"
                        name="reason"
                        required
                        placeholder="e.g. Overdue condition of class; class suspended"
                        mix={textInputStyle}
                      />
                    </div>
                    <div mix={formFieldGroupStyle}>
                      <label mix={fieldLabelStyle}>
                        Rejection Notes (Optional)
                      </label>
                      <textarea
                        name="notes"
                        rows={2}
                        placeholder="Explanation for vessel operator..."
                        mix={textInputStyle}
                      />
                    </div>
                    <button
                      type="submit"
                      mix={rejectButtonStyle}
                    >
                      Reject Request
                    </button>
                  </form>
                </div>
              </div>
            </section>
          ) : !isPending ? (
            <div mix={statusBoxStyle}>
              <strong>Status:</strong> This request is currently in <code>{request.status}</code> state.
              {request.triage_notes ? <p mix={triageNotesMarginStyle}><strong>Triage Notes:</strong> {request.triage_notes}</p> : null}
            </div>
          ) : null}

          {/* Reconstructable Operating History (Audit Trail) */}
          <section mix={panelCardStyle}>
            <h2 mix={sectionTitleStyle}>Reconstructable Operating History (audit_trail.*)</h2>
            <p mix={auditDescriptionStyle}>
              Statutory audit trail capturing all lifecycle transitions with actor authority snapshots (job title, grade, unit).
            </p>

            {auditEvents && auditEvents.length > 0 ? (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th scope="col" mix={tableThStyle}>Occurred At</th>
                      <th scope="col" mix={tableThStyle}>Event Type</th>
                      <th scope="col" mix={tableThStyle}>Actor</th>
                      <th scope="col" mix={tableThStyle}>Title &amp; Grade</th>
                      <th scope="col" mix={tableThStyle}>Reason</th>
                      <th scope="col" mix={tableThStyle}>Detail</th>
                    </tr>
                  </thead>
                  <tbody>
                    {auditEvents.map((e) => (
                      <tr key={e.id} mix={tableTrStyle}>
                        <td mix={tableTdStyle}>{new Date(e.occurred_at).toLocaleString()}</td>
                        <td mix={tableTdBoldStyle}>
                          <code>{e.event_type}</code>
                        </td>
                        <td mix={tableTdStyle}>
                          {e.db_role}
                          {e.actor_id ? <div mix={actorIdSubStyle}>{e.actor_id.slice(0, 8)}...</div> : null}
                        </td>
                        <td mix={tableTdStyle}>
                          {e.actor_title ? (
                            <span>
                              {e.actor_title} (Grade {e.actor_grade})
                            </span>
                          ) : (
                            <span mix={dashMutedStyle}>&mdash;</span>
                          )}
                        </td>
                        <td mix={tableTdStyle}>{e.reason ?? <span mix={dashMutedStyle}>&mdash;</span>}</td>
                        <td mix={auditDetailCellStyle}>
                          {e.detail && Object.keys(e.detail).length > 0 ? JSON.stringify(e.detail) : '—'}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            ) : (
              <p mix={mutedNoteStyle}>No audit trail records visible for current session scope.</p>
            )}
          </section>
        </main>
      </Document>
    )
  }
}
