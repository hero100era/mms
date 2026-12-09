import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  AttendanceRecordRow,
  AuditEventRow,
  BillingMilestoneRow,
  DocumentVersionRow,
  JobAssignableStaffRow,
  JobParticipantRow,
  JobReviewRow,
  JobRow,
  SurveyLineRow,
} from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import {
  actionGroupStyle,
  alertBannerStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  countPillStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  monoTextStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  successBannerStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'
import { RequestDetailsGrid, RequestDocumentsPanel } from '../../requests/components/request-sections.tsx'
import type { DocumentVersionItem, SurveyRequestItem } from '../../requests/types.ts'

const gridStyle = css({ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(14rem, 1fr))', gap: '0.75rem', marginBottom: '1rem' })
const formRowStyle = css({ display: 'flex', flexWrap: 'wrap', gap: '0.75rem', alignItems: 'end', marginBottom: '1rem' })
const fieldStyle = css({ flex: '1 1 12rem' })
const labelStyle = css({ display: 'block', fontSize: '0.85rem', fontWeight: 600, marginBottom: '0.25rem' })
const inputStyle = css({
  width: '100%',
  padding: '0.45rem 0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
})
const preStyle = css({
  padding: '0.85rem',
  borderRadius: '8px',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
  overflowX: 'auto',
  fontSize: '0.85rem',
})
const listStyle = css({ listStyle: 'none', padding: 0, margin: 0 })
const listItemStyle = css({
  padding: '0.7rem 0.9rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  marginBottom: '0.6rem',
})

const triageNotesBoxStyle = css({
  padding: '0.75rem 0.95rem',
  borderRadius: '8px',
  border: '1px solid var(--info-line)',
  backgroundColor: 'var(--info-bg)',
  color: 'var(--info-ink)',
  marginBottom: '1rem',
  fontSize: '0.9rem',
})
const surveyLineRowStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'center',
  gap: '0.75rem',
  flexWrap: 'wrap',
})
const surveyLineMetaStyle = css({ fontSize: '0.84rem', color: 'var(--muted)' })

export interface JobDetailPageProps {
  csrf: string
  role: string
  userId: string
  job: JobRow
  surveyLines?: SurveyLineRow[]
  sourceRequest?: SurveyRequestItem | null
  sourceRequestVersions?: DocumentVersionItem[]
  participants: JobParticipantRow[]
  reviews: JobReviewRow[]
  attendanceRecords: AttendanceRecordRow[]
  billingMilestones: BillingMilestoneRow[]
  childJobs: JobRow[]
  versions: DocumentVersionRow[]
  auditEvents: AuditEventRow[]
  assignableStaff: JobAssignableStaffRow[]
  message?: string
  error?: string
}

function formatCandidateOption(c: JobAssignableStaffRow): string {
  let parts: string[] = []
  if (c.unit_code) parts.push(c.scope_tier === 'station' ? `${c.unit_code} (Station)` : c.scope_tier === 'region' ? `${c.unit_code} (Region)` : c.unit_code)
  if (c.job_title_label) parts.push(c.job_title_label)
  if (c.grade !== null) parts.push(`Grade ${c.grade}`)
  if (c.has_countersign_qual) parts.push('Countersign')
  else if (c.has_release_qual) parts.push('Qualified')
  return parts.length > 0 ? `${c.display_name} — ${parts.join(' · ')}` : c.display_name
}

export function JobDetailPage(handle: Handle<JobDetailPageProps>) {
  return () => {
    let {
      csrf,
      role,
      userId,
      job,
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
      message,
      error,
    } = handle.props

    let canAssign = (role === 'int_coordinator' || role === 'int_manager') && (job.job_status === 'draft' || job.job_status === 'assigned')
    let canStart = job.job_status === 'assigned' && (userId === job.lead_user_id || role === 'int_manager' || role === 'int_coordinator')
    let canSubmitReview = (job.job_status === 'assigned' || job.job_status === 'executing') && (userId === job.lead_user_id || role === 'int_manager')
    let canReview = job.job_status === 'pending_review' && userId === job.reviewer_user_id
    let sourceRequestHref = job.survey_request_id
      ? (role === 'ext_user' ? routes.requests.detail.href({ id: job.survey_request_id }) : routes.triage.detail.href({ id: job.survey_request_id }))
      : null
    let isFieldStream = job.job_type === 'survey' || job.job_type === 'audit' || job.job_type === 'mc_testing' || job.job_type === 'newbuilding'

    return (
      <Document title={`${job.job_type.toUpperCase()} Job | MMS`}>
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.jobs.index.href()}>Operational Jobs</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">{job.id.slice(0, 8)}</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>
                {job.job_type.toUpperCase()} — {job.description || job.id.slice(0, 8)}
              </h1>
              <p mix={heroSubtitleStyle}>
                Status: <strong>{job.job_status}</strong>
                {job.review_status ? ` · Review: ${job.review_status}` : ''} · Office: <strong>{job.office_unit_name ?? '—'}</strong>
                {job.handling_unit_name ? ` · Routed: ${job.handling_unit_name}` : ''}
                {job.fee !== null ? ` · Total Fee: $${job.fee}` : ''}
              </p>
            </div>
            <div mix={actionGroupStyle}>
              {sourceRequestHref ? (
                <a href={sourceRequestHref} mix={secondaryLinkButtonStyle}>
                  Source Request: {job.survey_request_no ?? job.survey_request_id?.slice(0, 8)}
                </a>
              ) : null}
              {job.job_type === 'newbuilding' ? (
                <a href={`${routes.jobs.new.href()}?job_type=newbuilding&parent_job_id=${job.id}`} mix={secondaryLinkButtonStyle}>
                  + Add Stage Sub-Job
                </a>
              ) : null}
              <a href={routes.jobs.index.href()} mix={secondaryLinkButtonStyle}>&larr; All Jobs</a>
            </div>
          </header>

          {message ? <p role="status" mix={successBannerStyle}>{message}</p> : null}
          {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

          {(surveyLines.length > 0 || sourceRequest || job.survey_request_id) ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>
                  Requested Scope &amp; Survey Items <span mix={countPillStyle}>{surveyLines.length}</span>
                </h2>
                {sourceRequestHref ? (
                  <a href={sourceRequestHref} mix={secondaryLinkButtonStyle}>
                    View Request {job.survey_request_no ?? job.survey_request_id?.slice(0, 8)} &rarr;
                  </a>
                ) : null}
              </div>

              {surveyLines.length > 0 ? (
                <ul mix={listStyle}>
                  {surveyLines.map((sl) => (
                    <li key={sl.id} mix={listItemStyle}>
                      <div mix={surveyLineRowStyle}>
                        <strong>{sl.description || 'Unnamed survey/audit item'}</strong>
                        <span mix={badgeToneStyles.info}>{sl.execution_status ?? 'pending'}</span>
                      </div>
                      {(sl.next_due_date || sl.range_from_date || sl.range_to_date) ? (
                        <div mix={surveyLineMetaStyle}>
                          {sl.next_due_date ? `Due: ${sl.next_due_date}` : ''}
                          {(sl.range_from_date || sl.range_to_date)
                            ? `${sl.next_due_date ? ' · ' : ''}Window: ${sl.range_from_date ?? '—'} to ${sl.range_to_date ?? '—'}`
                            : ''}
                        </div>
                      ) : null}
                    </li>
                  ))}
                </ul>
              ) : (
                <p mix={surveyLineMetaStyle}>No individual survey line items were transferred to this job.</p>
              )}

              {sourceRequest?.triage_notes ? (
                <div mix={triageNotesBoxStyle}>
                  <strong>Triage Notes:</strong> {sourceRequest.triage_notes}
                </div>
              ) : null}
            </section>
          ) : null}

          {sourceRequest ? (
            <RequestDetailsGrid
              request={sourceRequest}
              scheduleHeading="Originating Request — Port & Schedule"
              scopeHeading="Originating Request — Scope & Contacts"
              descriptionLabel="Client Scope:"
            />
          ) : null}

          {sourceRequestVersions.length > 0 ? (
            <RequestDocumentsPanel
              versions={sourceRequestVersions}
              headingId="source-request-docs-heading"
              emptyMessage="No documents attached to originating request."
            />
          ) : null}

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Assignment &amp; Scope</h2>
              <span mix={badgeToneStyles.info}>v{job.row_version}</span>
            </div>
            <div mix={gridStyle}>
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
              {job.location ? <div><strong>Location / Port:</strong> {job.location}</div> : null}
            </div>
            {participants.length > 0 ? (
              <p><strong>Participants:</strong> {participants.map((p) => p.display_name || p.user_id).join(', ')}</p>
            ) : null}

            {canAssign ? (
              (() => {
                let leadCandidates = assignableStaff.filter((u) => u.can_lead)
                let reviewerCandidates = assignableStaff.filter((u) => u.can_review)
                if (leadCandidates.length === 0 || reviewerCandidates.length === 0) {
                  return (
                    <p>
                      No qualified Lead and Reviewer candidates found for this <code>{job.job_type}</code> job stream.
                    </p>
                  )
                }
                return (
                  <form method="post" action={routes.jobs.assign.href({ id: job.id })} mix={formRowStyle}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="row_version" value={String(job.row_version)} />
                    <div mix={fieldStyle}>
                      <label htmlFor="assign-lead" mix={labelStyle}>Lead Executor *</label>
                      <select id="assign-lead" name="lead_user_id" required mix={inputStyle}>
                        <option value="">— Select Qualified Lead —</option>
                        {leadCandidates.map((u) => (
                          <option key={u.id} value={u.id} selected={job.lead_user_id === u.id}>
                            {formatCandidateOption(u)}
                          </option>
                        ))}
                      </select>
                    </div>
                    <div mix={fieldStyle}>
                      <label htmlFor="assign-reviewer" mix={labelStyle}>Designated Reviewer *</label>
                      <select id="assign-reviewer" name="reviewer_user_id" required mix={inputStyle}>
                        <option value="">— Select Qualified Reviewer —</option>
                        {reviewerCandidates.map((u) => (
                          <option key={u.id} value={u.id} selected={job.reviewer_user_id === u.id}>
                            {formatCandidateOption(u)}
                          </option>
                        ))}
                      </select>
                    </div>
                    <div mix={fieldStyle}>
                      <label htmlFor="assign-reason" mix={labelStyle}>Reason *</label>
                      <input id="assign-reason" name="reason" type="text" required defaultValue="Triage dispatch assignment" mix={inputStyle} />
                    </div>
                    <button type="submit" mix={primaryLinkButtonStyle}>Assign Lead &amp; Reviewer</button>
                  </form>
                )
              })()
            ) : null}

            {canStart ? (
              <form method="post" action={routes.jobs.start.href({ id: job.id })} mix={formRowStyle}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="row_version" value={String(job.row_version)} />
                <button type="submit" mix={secondaryLinkButtonStyle}>Start Execution</button>
              </form>
            ) : null}

            {canSubmitReview ? (
              <form method="post" action={routes.jobs.submitReview.href({ id: job.id })} mix={formRowStyle}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="row_version" value={String(job.row_version)} />
                <div mix={fieldStyle}>
                  <label htmlFor="submit-review-reason" mix={labelStyle}>Submission Reason *</label>
                  <input id="submit-review-reason" name="reason" type="text" required placeholder="Ready for independent technical review" mix={inputStyle} />
                </div>
                <button type="submit" mix={primaryLinkButtonStyle}>Submit for Technical Review</button>
              </form>
            ) : null}
          </section>

          {job.job_type === 'manual_support' && job.staged_payload ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>Manual-Support Staged Mutation Diff</h2>
                <span mix={badgeToneStyles.warn}>Deferred Until Reviewer Approval</span>
              </div>
              <pre mix={preStyle}>{JSON.stringify(job.staged_payload, null, 2)}</pre>
            </section>
          ) : null}

          {canReview ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>Independent Technical Review</h2>
              </div>
              <form method="post" action={routes.jobs.review.href({ id: job.id })} mix={formRowStyle}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="row_version" value={String(job.row_version)} />
                <div mix={fieldStyle}>
                  <label htmlFor="review-reason" mix={labelStyle}>Decision Reason *</label>
                  <input id="review-reason" name="reason" type="text" required placeholder="Verification summary" mix={inputStyle} />
                </div>
                <div mix={fieldStyle}>
                  <label htmlFor="review-notes" mix={labelStyle}>Reviewer Notes (required for Request Revision)</label>
                  <input id="review-notes" name="notes" type="text" placeholder="Detailed findings or rework notes" mix={inputStyle} />
                </div>
                <button type="submit" name="decision" value="approve" mix={primaryLinkButtonStyle}>
                  Approve &amp; Sign Off
                </button>
                <button type="submit" name="decision" value="request_revision" mix={secondaryLinkButtonStyle}>
                  Request Revision
                </button>
              </form>
            </section>
          ) : null}

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Supporting Documents</h2>
              <span mix={countPillStyle}>{versions.length}</span>
            </div>
            {versions.length === 0 ? (
              <p>No documents attached to this job yet.</p>
            ) : (
              <ul mix={listStyle}>
                {versions.map((v) => (
                  <li key={v.id} mix={listItemStyle}>
                    <strong>{v.file_name}</strong> · <span mix={monoTextStyle}>{v.scan_status}</span>
                  </li>
                ))}
              </ul>
            )}
          </section>

          {reviews.length > 0 ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>Technical Review Rounds</h2>
                <span mix={countPillStyle}>{reviews.length}</span>
              </div>
              <ul mix={listStyle}>
                {reviews.map((r) => (
                  <li key={r.id} mix={listItemStyle}>
                    <strong>Round {r.round_no}: {r.decision}</strong> by {r.reviewer_name ?? r.reviewer_user_id} — {r.reason}
                    {r.notes ? <div>{r.notes}</div> : null}
                  </li>
                ))}
              </ul>
            </section>
          ) : null}

          {isFieldStream ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>Field Attendance Records</h2>
                <span mix={countPillStyle}>{attendanceRecords.length}</span>
              </div>
              {attendanceRecords.length > 0 ? (
                <ul mix={listStyle}>
                  {attendanceRecords.map((a) => (
                    <li key={a.id} mix={listItemStyle}>
                      <strong>{a.attendance_mode}</strong> ({a.attended_from} &rarr; {a.attended_to}) {a.port_code ? `· ${a.port_code}` : ''} {a.location_detail ?? ''}
                    </li>
                  ))}
                </ul>
              ) : null}
              <form method="post" action={routes.jobs.attendance.href({ id: job.id })} mix={formRowStyle}>
                <input type="hidden" name="_csrf" value={csrf} />
                <div mix={fieldStyle}>
                  <label htmlFor="att-mode" mix={labelStyle}>Mode *</label>
                  <select id="att-mode" name="attendance_mode" required mix={inputStyle}>
                    <option value="onboard_afloat">Onboard Afloat</option>
                    <option value="drydock">Drydock</option>
                    <option value="in_water">In-Water</option>
                    <option value="yard_site">Yard Site</option>
                    <option value="factory">Factory</option>
                    <option value="remote">Remote</option>
                  </select>
                </div>
                <div mix={fieldStyle}>
                  <label htmlFor="att-from" mix={labelStyle}>From *</label>
                  <input id="att-from" name="attended_from" type="datetime-local" required mix={inputStyle} />
                </div>
                <div mix={fieldStyle}>
                  <label htmlFor="att-to" mix={labelStyle}>To *</label>
                  <input id="att-to" name="attended_to" type="datetime-local" required mix={inputStyle} />
                </div>
                <div mix={fieldStyle}>
                  <label htmlFor="att-loc" mix={labelStyle}>Location</label>
                  <input id="att-loc" name="location_detail" type="text" placeholder="Berth / Yard" mix={inputStyle} />
                </div>
                <button type="submit" mix={secondaryLinkButtonStyle}>Log Attendance</button>
              </form>
            </section>
          ) : null}

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Billing Milestones</h2>
              <span mix={countPillStyle}>{billingMilestones.length}</span>
            </div>
            {billingMilestones.length > 0 ? (
              <ul mix={listStyle}>
                {billingMilestones.map((bm) => (
                  <li key={bm.id} mix={listItemStyle}>
                    <strong>{bm.fee_type}</strong> — {bm.currency} {bm.amount} ({bm.billed_status}) {bm.description ?? ''}
                  </li>
                ))}
              </ul>
            ) : null}
            <form method="post" action={routes.jobs.billing.href({ id: job.id })} mix={formRowStyle}>
              <input type="hidden" name="_csrf" value={csrf} />
              <div mix={fieldStyle}>
                <label htmlFor="bm-type" mix={labelStyle}>Fee Type *</label>
                <select id="bm-type" name="fee_type" required mix={inputStyle}>
                  <option value="intake_fee">Intake Fee</option>
                  <option value="attendance_hourly">Attendance Hourly</option>
                  <option value="statutory_certificate_fee">Statutory Certificate Fee</option>
                  <option value="plan_appraisal_fee">Plan Appraisal Fee</option>
                  <option value="manual_support_fee">Manual Support Fee</option>
                  <option value="travel_disbursement">Travel Disbursement</option>
                </select>
              </div>
              <div mix={fieldStyle}>
                <label htmlFor="bm-amount" mix={labelStyle}>Amount *</label>
                <input id="bm-amount" name="amount" type="number" step="0.01" min="0" required mix={inputStyle} />
              </div>
              <div mix={fieldStyle}>
                <label htmlFor="bm-desc" mix={labelStyle}>Description</label>
                <input id="bm-desc" name="description" type="text" placeholder="Milestone note" mix={inputStyle} />
              </div>
              <button type="submit" mix={secondaryLinkButtonStyle}>Add Billing Milestone</button>
            </form>
          </section>

          {childJobs.length > 0 ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>Stage Sub-Jobs</h2>
                <span mix={countPillStyle}>{childJobs.length}</span>
              </div>
              <ul mix={listStyle}>
                {childJobs.map((cj) => (
                  <li key={cj.id} mix={listItemStyle}>
                    <a href={routes.jobs.detail.href({ id: cj.id })}>
                      <strong>{cj.job_type.toUpperCase()}</strong> — {cj.description || cj.id.slice(0, 8)} ({cj.job_status})
                    </a>
                  </li>
                ))}
              </ul>
            </section>
          ) : null}

          {auditEvents.length > 0 ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>Audit Trail</h2>
                <span mix={countPillStyle}>{auditEvents.length}</span>
              </div>
              <ul mix={listStyle}>
                {auditEvents.map((e) => (
                  <li key={e.id} mix={listItemStyle}>
                    <strong>{e.event_type}</strong> · {e.occurred_at} {e.reason ? `— ${e.reason}` : ''}
                  </li>
                ))}
              </ul>
            </section>
          ) : null}
        </main>
      </Document>
    )
  }
}
