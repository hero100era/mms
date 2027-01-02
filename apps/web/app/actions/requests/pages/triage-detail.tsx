import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { JobAssignableStaffRow } from '@mms/pgrst-client'

import { TRIAGE_ROLES } from '../../roles.ts'
import { streamDetailHref } from '../../../jobs/streams.ts'
import {
  badgeToneStyles,
  countPillStyle,
  dataTableStyle,
  mutedNoteStyle,
  panelCardStyle,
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
  TwoColumnWorkspace,
  WorkflowStepper,
  railCardHeaderStyle,
  railCardHighlightStyle,
  railCardStyle,
  railCardTitleStyle,
  workspaceHeaderStyle,
  workspaceHeaderTitleRowStyle,
  workspaceSubtitleStyle,
  workspaceTitleStyle,
  type WorkflowStep,
} from '../../components/two-column-workspace.tsx'
import { routes } from '../../../routes.ts'
import { StaffPicker } from '../../public/staff-picker.tsx'
import { assignableStaffToPickerOption } from '../../staff/lookup.ts'
import { RequestDetailsGrid, RequestDocumentsPanel } from '../components/request-sections.tsx'
import { StatusBadge } from '../components/status-badge.tsx'
import type { TriageDetailProps } from '../types.ts'

const stationLabelStyle = css({ fontSize: '0.84rem', color: 'var(--muted)' })
const stationValueStyle = css({ fontSize: '1rem', color: 'var(--ink)' })
const readOnlyNoticeStyle = css({
  padding: '0.8rem 1rem',
  backgroundColor: 'var(--warn-bg)',
  color: 'var(--warn-ink)',
  border: '1px solid var(--warn-line)',
  borderRadius: '8px',
  fontSize: '0.86rem',
})
const decisionStackStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.85rem',
})
const decisionCardBase = {
  padding: '0.85rem 0.95rem',
  borderRadius: '8px',
  borderStyle: 'solid',
  borderWidth: '1px',
}
const acceptCardStyle = css({ ...decisionCardBase, borderColor: 'var(--success-line)', backgroundColor: 'var(--panel-subtle)' })
const acceptHeadingStyle = css({ margin: '0 0 0.45rem', color: 'var(--success-ink)', fontSize: '0.92rem' })
const clarifyCardStyle = css({ ...decisionCardBase, borderColor: 'var(--warn-line)', backgroundColor: 'var(--panel-subtle)' })
const clarifyHeadingStyle = css({ margin: '0 0 0.45rem', color: 'var(--warn-ink)', fontSize: '0.92rem' })
const transferCardStyle = css({ ...decisionCardBase, borderColor: 'var(--info-line)', backgroundColor: 'var(--panel-subtle)' })
const transferHeadingStyle = css({ margin: '0 0 0.45rem', color: 'var(--info-ink)', fontSize: '0.92rem' })
const rejectCardStyle = css({ ...decisionCardBase, borderColor: 'var(--danger-line)', backgroundColor: 'var(--panel-subtle)' })
const rejectHeadingStyle = css({ margin: '0 0 0.45rem', color: 'var(--danger-ink)', fontSize: '0.92rem' })
const formFieldGroupStyle = css({ marginBottom: '0.55rem' })
const fieldLabelBoldStyle = css({ display: 'block', fontSize: '0.8rem', fontWeight: 600, marginBottom: '0.2rem' })
const fieldLabelStyle = css({ display: 'block', fontSize: '0.8rem', marginBottom: '0.2rem', color: 'var(--muted)' })
const textInputStyle = css({
  width: '100%',
  padding: '0.4rem 0.6rem',
  border: '1px solid var(--line-strong)',
  borderRadius: '6px',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.86rem',
})
const actionBtnBase = {
  width: '100%',
  padding: '0.45rem 0.85rem',
  border: '1px solid transparent',
  borderRadius: '6px',
  fontWeight: 600,
  fontSize: '0.86rem',
  cursor: 'pointer',
}
const acceptButtonStyle = css({ ...actionBtnBase, backgroundColor: 'var(--success-bg)', color: 'var(--success-ink)', borderColor: 'var(--success-line)' })
const clarifyButtonStyle = css({ ...actionBtnBase, backgroundColor: 'var(--warn-bg)', color: 'var(--warn-ink)', borderColor: 'var(--warn-line)' })
const transferButtonStyle = css({ ...actionBtnBase, backgroundColor: 'var(--info-bg)', color: 'var(--info-ink)', borderColor: 'var(--info-line)' })
const rejectButtonStyle = css({ ...actionBtnBase, backgroundColor: 'var(--danger-bg)', color: 'var(--danger-ink)', borderColor: 'var(--danger-line)' })
const triageNotesMarginStyle = css({ margin: '0.5rem 0 0', fontSize: '0.86rem' })
const auditDescriptionStyle = css({ color: 'var(--muted)', fontSize: '0.88rem', marginTop: 0 })
const actorIdSubStyle = css({ fontSize: '0.75rem', color: 'var(--muted)' })
const dashMutedStyle = css({ color: 'var(--muted)' })
const auditDetailCellStyle = css({ padding: '0.6rem 0.75rem', fontSize: '0.8rem', color: 'var(--muted)' })
const jobCardStyle = css({
  padding: '1rem 1.1rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  marginBottom: '0.9rem',
})
const jobHeaderRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem',
  flexWrap: 'wrap',
  marginBottom: '0.5rem',
})
const jobMetaRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '1rem',
  fontSize: '0.88rem',
  color: 'var(--muted)',
  marginBottom: '0.75rem',
})
const assignFormGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(14rem, 1fr))',
  gap: '0.75rem',
  alignItems: 'end',
  marginTop: '0.5rem',
})

function formatCandidateOption(c: JobAssignableStaffRow): string {
  let parts: string[] = []
  if (c.unit_code) parts.push(c.scope_tier === 'station' ? `${c.unit_code} (Station)` : c.scope_tier === 'region' ? `${c.unit_code} (Region)` : c.unit_code)
  if (c.job_title_label) parts.push(c.job_title_label)
  if (c.grade !== null) parts.push(`Grade ${c.grade}`)
  if (c.has_countersign_qual) parts.push('Countersign')
  else if (c.has_release_qual) parts.push('Qualified')
  return parts.length > 0 ? `${c.display_name} — ${parts.join(' · ')}` : c.display_name
}

function requiredQualHint(jobType: string): string {
  if (jobType === 'survey' || jobType === 'newbuilding') return 'survey.report.release / survey.report.countersign'
  if (jobType === 'audit') return 'audit_trail.report.release'
  return 'active operational staff position'
}

function buildTriageSteps(status: string, jobs: Array<{ job_status: string }>): WorkflowStep[] {
  let allAssigned = jobs.length > 0 && jobs.every((j) => j.job_status !== 'draft')
  let isRejected = status === 'rejected' || status === 'cancelled'
  return [
    {
      key: 'submitted',
      label: 'Client Request Received',
      detail: 'Scope & attachments submitted',
      state: status === 'draft' ? 'active' : 'done',
    },
    {
      key: 'decision',
      label: 'Station Triage Decision',
      detail:
        status === 'submitted'
          ? 'Review feasibility & coverage'
          : status === 'clarification_requested'
            ? 'Returned for clarification'
            : `Outcome: ${status}`,
      state:
        status === 'submitted' || status === 'clarification_requested'
          ? 'active'
          : status === 'accepted'
            ? 'done'
            : isRejected
              ? 'blocked'
              : 'pending',
    },
    {
      key: 'dispatch',
      label: 'Jobs Spawned & Assigned',
      detail:
        jobs.length > 0
          ? `${jobs.filter((j) => j.job_status !== 'draft').length}/${jobs.length} jobs assigned`
          : 'Dual Lead & Reviewer assignment',
      state:
        isRejected
          ? 'skipped'
          : allAssigned
            ? 'done'
            : status === 'accepted'
              ? 'active'
              : 'pending',
    },
  ]
}

export function TriageDetailPage(handle: Handle<TriageDetailProps>) {
  return () => {
    let { csrf, role, request, versions = [], stations, auditEvents, jobs = [], assignableStaffByJob = {}, message, error } = handle.props
    let canTriage = (TRIAGE_ROLES as readonly string[]).includes(role)
    let isPending = request.status === 'submitted'
    let isReadOnly = !canTriage
    let otherStations = stations.filter((s) => s.id !== request.office_unit_id)

    let header = (
      <header mix={[workspaceHeaderStyle]}>
        <div>
          <div mix={[workspaceHeaderTitleRowStyle]}>
            <h1 mix={[workspaceTitleStyle]}>Triage: {request.request_no}</h1>
            <StatusBadge status={request.status} />
          </div>
          <p mix={[workspaceSubtitleStyle]}>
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
            · Requesting Organization: <strong>{request.org_name}</strong>
          </p>
        </div>
        <div>
          <span mix={[stationLabelStyle]}>Attending Station:</span>{' '}
          <strong mix={[stationValueStyle]}>{request.station_name}</strong>
        </div>
      </header>
    )

    let rail = (
      <>
        <WorkflowStepper
          title="Triage Workflow"
          steps={buildTriageSteps(request.status, jobs)}
        />

        {isReadOnly ? (
          <div mix={[readOnlyNoticeStyle]}>
            <strong>Read-only:</strong> Your role (<code>{role}</code>) cannot execute triage or transfer decisions.
          </div>
        ) : null}

        {canTriage && isPending ? (
          <section mix={[railCardHighlightStyle]}>
            <div mix={[railCardHeaderStyle]}>
              <h2 mix={[railCardTitleStyle]}>Station Triage Decision</h2>
            </div>
            <div mix={[decisionStackStyle]}>
              <div mix={[acceptCardStyle]}>
                <h3 mix={[acceptHeadingStyle]}>Accept Request</h3>
                <form method="post" action={routes.triage.accept.href({ id: request.id })}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <div mix={[formFieldGroupStyle]}>
                    <label mix={[fieldLabelBoldStyle]}>Mandatory Reason *</label>
                    <input type="text" name="reason" required placeholder="e.g. Scope verified, team available" mix={[textInputStyle]} />
                  </div>
                  <div mix={[formFieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]}>Triage Notes (Optional)</label>
                    <textarea name="triage_notes" rows={2} placeholder="Attending team notes..." mix={[textInputStyle]} />
                  </div>
                  <button type="submit" mix={[acceptButtonStyle]}>Accept for Attendance</button>
                </form>
              </div>

              <div mix={[clarifyCardStyle]}>
                <h3 mix={[clarifyHeadingStyle]}>Request Clarification</h3>
                <form method="post" action={routes.triage.clarify.href({ id: request.id })}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <div mix={[formFieldGroupStyle]}>
                    <label mix={[fieldLabelBoldStyle]}>Mandatory Reason *</label>
                    <input type="text" name="reason" required placeholder="e.g. Missing thickness report" mix={[textInputStyle]} />
                  </div>
                  <div mix={[formFieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]}>Details for Client (Optional)</label>
                    <textarea name="notes" rows={2} placeholder="Requirements for resubmission..." mix={[textInputStyle]} />
                  </div>
                  <button type="submit" mix={[clarifyButtonStyle]}>Request Clarification</button>
                </form>
              </div>

              <details mix={[transferCardStyle]}>
                <summary mix={[transferHeadingStyle]}>Transfer Station</summary>
                <form method="post" action={routes.triage.transfer.href({ id: request.id })}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <div mix={[formFieldGroupStyle]}>
                    <label mix={[fieldLabelBoldStyle]}>Target Station *</label>
                    <select name="new_office_unit_id" required mix={[textInputStyle]}>
                      <option value="">-- Select Destination Station --</option>
                      {otherStations.map((st) => (
                        <option key={st.id} value={st.id}>{st.name} ({st.code})</option>
                      ))}
                    </select>
                  </div>
                  <div mix={[formFieldGroupStyle]}>
                    <label mix={[fieldLabelBoldStyle]}>Mandatory Justification *</label>
                    <input type="text" name="reason" required placeholder="e.g. Vessel diverted to Ningbo" mix={[textInputStyle]} />
                  </div>
                  <button type="submit" mix={[transferButtonStyle]}>Transfer Request</button>
                </form>
              </details>

              <details mix={[rejectCardStyle]}>
                <summary mix={[rejectHeadingStyle]}>Reject Request</summary>
                <form method="post" action={routes.triage.reject.href({ id: request.id })}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <div mix={[formFieldGroupStyle]}>
                    <label mix={[fieldLabelBoldStyle]}>Mandatory Reason *</label>
                    <input type="text" name="reason" required placeholder="e.g. Class suspended" mix={[textInputStyle]} />
                  </div>
                  <div mix={[formFieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]}>Rejection Notes (Optional)</label>
                    <textarea name="notes" rows={2} placeholder="Explanation for operator..." mix={[textInputStyle]} />
                  </div>
                  <button type="submit" mix={[rejectButtonStyle]}>Reject Request</button>
                </form>
              </details>
            </div>
          </section>
        ) : !isPending ? (
          <section mix={[railCardStyle]}>
            <div mix={[railCardHeaderStyle]}>
              <h2 mix={[railCardTitleStyle]}>Triage Outcome</h2>
            </div>
            <div>
              <strong>Status:</strong> <code>{request.status}</code>
              {request.triage_notes ? (
                <p mix={[triageNotesMarginStyle]}><strong>Triage Notes:</strong> {request.triage_notes}</p>
              ) : null}
            </div>
          </section>
        ) : null}
      </>
    )

    return (
      <TwoColumnWorkspace
        documentTitle={`Triage ${request.request_no}`}
        breadcrumbs={[
          { label: 'Home', href: routes.session.home.href() },
          { label: 'Triage Queue', href: routes.triage.queue.href() },
          { label: request.request_no },
        ]}
        header={header}
        message={message}
        error={error}
        rail={rail}
      >
        <RequestDetailsGrid
          request={request}
          scheduleHeading="Port Stay & Schedule"
          scopeHeading="Requested Attendance Scope"
          descriptionLabel="Client Scope:"
        />

        <RequestDocumentsPanel
          versions={versions}
          headingId="triage-docs-heading"
          emptyMessage="No documents attached by client."
          uploadConfig={
            (role === 'int_surveyor' ||
              role === 'int_coordinator' ||
              role === 'int_manager' ||
              role === 'int_sysadmin') &&
            request.status !== 'rejected' &&
            request.status !== 'cancelled'
              ? { csrf, entityId: request.id }
              : null
          }
        />

        {jobs.length > 0 ? (
          <section mix={[panelCardStyle]} aria-labelledby="spawned-jobs-heading">
            <div mix={[sectionHeaderRowStyle]}>
              <h2 id="spawned-jobs-heading" mix={[sectionTitleStyle]}>Spawned Operational Jobs &amp; Dual Assignment</h2>
              <span mix={[countPillStyle]}>{jobs.length}</span>
            </div>
            <p mix={[auditDescriptionStyle]}>
              Candidates are filtered by job stream, active staff qualifications (ADR-0030), and four-eyes reviewer eligibility (station staff listed first).
            </p>
            {jobs.map((job) => {
              let candidates = assignableStaffByJob[job.id] ?? []
              let leadCandidates = candidates.filter((c) => c.can_lead)
              let reviewerCandidates = candidates.filter((c) => c.can_review)
              let canDispatch = canTriage && (job.job_status === 'draft' || job.job_status === 'assigned')
              let statusTone =
                job.job_status === 'draft'
                  ? badgeToneStyles.warn
                  : job.job_status === 'assigned' || job.job_status === 'executing'
                    ? badgeToneStyles.info
                    : badgeToneStyles.success
              let jobUrl = streamDetailHref(job.job_type, job.id)

              return (
                <div key={job.id} mix={[jobCardStyle]}>
                  <div mix={[jobHeaderRowStyle]}>
                    <div>
                      <a href={jobUrl}>
                        <strong>{job.job_type.toUpperCase()}</strong> — {job.description || job.id.slice(0, 8)}
                      </a>
                    </div>
                    <div>
                      <span mix={[statusTone]}>
                        {job.job_status === 'draft' ? 'Awaiting Assignment' : job.job_status}
                      </span>{' '}
                      <a href={jobUrl}>Open Workspace &rarr;</a>
                    </div>
                  </div>

                  <div mix={[jobMetaRowStyle]}>
                    <span>
                      <strong>Lead:</strong> {job.lead_user_name ?? 'Unassigned'}
                    </span>
                    <span>
                      <strong>Designated Reviewer:</strong> {job.reviewer_user_name ?? 'Unassigned'}
                    </span>
                  </div>

                  {canDispatch ? (
                    leadCandidates.length > 0 && reviewerCandidates.length > 0 ? (
                      <form method="post" action={routes.jobs.assign.href({ id: job.id })} mix={[assignFormGridStyle]}>
                        <input type="hidden" name="_csrf" value={csrf} />
                        <input type="hidden" name="row_version" value={String(job.row_version)} />
                        <input type="hidden" name="return_to" value={routes.triage.detail.href({ id: request.id })} />
                        <div>
                          <label htmlFor={`lead-${job.id}`} mix={[fieldLabelBoldStyle]}>
                            Lead Executor *
                          </label>
                          <StaffPicker
                            id={`lead-${job.id}`}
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
                        <div>
                          <label htmlFor={`reviewer-${job.id}`} mix={[fieldLabelBoldStyle]}>
                            Designated Reviewer *
                          </label>
                          <StaffPicker
                            id={`reviewer-${job.id}`}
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
                        <div>
                          <label htmlFor={`reason-${job.id}`} mix={[fieldLabelBoldStyle]}>
                            Dispatch Reason *
                          </label>
                          <input
                            id={`reason-${job.id}`}
                            type="text"
                            name="reason"
                            required
                            defaultValue="Triage dual assignment"
                            mix={[textInputStyle]}
                          />
                        </div>
                        <div>
                          <button type="submit" mix={[acceptButtonStyle]}>
                            {job.job_status === 'assigned' ? 'Update Assignment' : 'Assign Lead & Reviewer'}
                          </button>
                        </div>
                      </form>
                    ) : (
                      <p mix={[mutedNoteStyle]}>
                        No qualified Lead and Reviewer pair available for this <code>{job.job_type}</code> job. Required qualification: <code>{requiredQualHint(job.job_type)}</code>.
                      </p>
                    )
                  ) : null}
                </div>
              )
            })}
          </section>
        ) : null}

        <section mix={[panelCardStyle]}>
          <h2 mix={[sectionTitleStyle]}>Reconstructable Operating History (audit_trail.*)</h2>
          <p mix={[auditDescriptionStyle]}>
            Statutory audit trail capturing all lifecycle transitions with actor authority snapshots (job title, grade, unit).
          </p>

          {auditEvents && auditEvents.length > 0 ? (
            <div mix={[tableRegionStyle]}>
              <table mix={[dataTableStyle]}>
                <thead mix={[tableHeadStyle]}>
                  <tr>
                    <th scope="col" mix={[tableThStyle]}>Occurred At</th>
                    <th scope="col" mix={[tableThStyle]}>Event Type</th>
                    <th scope="col" mix={[tableThStyle]}>Actor</th>
                    <th scope="col" mix={[tableThStyle]}>Title &amp; Grade</th>
                    <th scope="col" mix={[tableThStyle]}>Reason</th>
                    <th scope="col" mix={[tableThStyle]}>Detail</th>
                  </tr>
                </thead>
                <tbody>
                  {auditEvents.map((e) => (
                    <tr key={e.id} mix={[tableTrStyle]}>
                      <td mix={[tableTdStyle]}>{new Date(e.occurred_at).toLocaleString()}</td>
                      <td mix={[tableTdBoldStyle]}>
                        <code>{e.event_type}</code>
                      </td>
                      <td mix={[tableTdStyle]}>
                        {e.db_role}
                        {e.actor_id ? <div mix={[actorIdSubStyle]}>{e.actor_id.slice(0, 8)}...</div> : null}
                      </td>
                      <td mix={[tableTdStyle]}>
                        {e.actor_title ? (
                          <span>
                            {e.actor_title} (Grade {e.actor_grade})
                          </span>
                        ) : (
                          <span mix={dashMutedStyle}>&mdash;</span>
                        )}
                      </td>
                      <td mix={[tableTdStyle]}>{e.reason ?? <span mix={dashMutedStyle}>&mdash;</span>}</td>
                      <td mix={[auditDetailCellStyle]}>
                        {e.detail && Object.keys(e.detail).length > 0 ? JSON.stringify(e.detail) : '—'}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          ) : (
            <p mix={[mutedNoteStyle]}>No audit trail records visible for current session scope.</p>
          )}
        </section>
      </TwoColumnWorkspace>
    )
  }
}
