import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { Document } from '../../document.tsx'
import { SURVEY_REQUEST_ROLE_SET } from '../../roles.ts'
import {
  actionGroupStyle,
  alertBannerStyle,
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
import { RequestDetailsGrid, RequestDocumentsPanel } from '../components/request-sections.tsx'
import { StatusBadge } from '../components/status-badge.tsx'
import type { SurveyDetailProps } from '../types.ts'

const titleRowStyle = css({ display: 'flex', alignItems: 'center', gap: '0.75rem', flexWrap: 'wrap' })
const notesCalloutClarificationStyle = css({
  padding: '1rem 1.25rem',
  borderRadius: '8px',
  marginBottom: '1.5rem',
  backgroundColor: 'var(--warn-bg)',
  color: 'var(--warn-ink)',
  border: '1px solid var(--warn-line)',
})
const notesCalloutRejectedStyle = css({
  padding: '1rem 1.25rem',
  borderRadius: '8px',
  marginBottom: '1.5rem',
  backgroundColor: 'var(--danger-bg)',
  color: 'var(--danger-ink)',
  border: '1px solid var(--danger-line)',
})
const notesCalloutDefaultStyle = css({
  padding: '1rem 1.25rem',
  borderRadius: '8px',
  marginBottom: '1.5rem',
  backgroundColor: 'var(--success-bg)',
  color: 'var(--success-ink)',
  border: '1px solid var(--success-line)',
})
const notesHeadingStyle = css({ margin: '0 0 0.35rem', fontSize: '1rem' })
const zeroMarginStyle = css({ margin: 0 })
const submitPanelStyle = css({
  padding: '1.25rem 1.5rem',
  border: '1px solid var(--info-line)',
  borderRadius: '10px',
  backgroundColor: 'var(--info-bg)',
  color: 'var(--info-ink)',
  marginBottom: '1.5rem',
})
const submitHeadingStyle = css({ margin: '0 0 0.45rem', fontSize: '1.05rem' })
const submitDescriptionStyle = css({ fontSize: '0.9rem', margin: '0 0 1rem' })
const submitFormRowStyle = css({ display: 'flex', flexWrap: 'wrap', gap: '0.75rem', alignItems: 'center' })
const submitInputStyle = css({
  flex: '1 1 16rem',
  minBlockSize: '38px',
  padding: '0.5rem 0.7rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
})
const auditListStyle = css({ listStyle: 'none', padding: 0, margin: 0 })
const auditItemStyle = css({
  marginBottom: '0.75rem',
  padding: '0.85rem 1rem',
  borderRadius: '8px',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
  borderLeft: '4px solid var(--accent)',
  '&:last-child': { marginBottom: 0 },
})
const auditHeaderStyle = css({ display: 'flex', justifyContent: 'space-between', flexWrap: 'wrap', gap: '0.5rem', fontSize: '0.88rem' })
const auditTimeStyle = css({ color: 'var(--muted)' })
const auditActorStyle = css({ fontSize: '0.82rem', color: 'var(--muted)', marginTop: '0.2rem' })
const auditReasonStyle = css({ marginTop: '0.35rem', fontSize: '0.9rem' })

export function SurveyDetailPage(handle: Handle<SurveyDetailProps>) {
  return () => {
    let { csrf, role, request, versions = [], auditEvents, jobs = [], message, error } = handle.props
    let canEdit =
      SURVEY_REQUEST_ROLE_SET.has(role) &&
      (request.status === 'draft' ||
        request.status === 'clarification_requested' ||
        (request.status === 'submitted' && role === 'ext_user'))
    let canRecall = request.status === 'submitted' && SURVEY_REQUEST_ROLE_SET.has(role)
    let canCancel =
      (request.status === 'draft' ||
        request.status === 'clarification_requested' ||
        request.status === 'submitted') &&
      SURVEY_REQUEST_ROLE_SET.has(role)
    let canDuplicate =
      (request.status === 'rejected' || request.status === 'cancelled') &&
      SURVEY_REQUEST_ROLE_SET.has(role)
    let canSubmit =
      (request.status === 'draft' || request.status === 'clarification_requested') &&
      SURVEY_REQUEST_ROLE_SET.has(role)

    return (
      <Document title={`Survey Request ${request.request_no} | MMS`}>
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.requests.index.href()}>Survey Requests</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">{request.request_no}</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <div mix={titleRowStyle}>
                <h1 mix={heroTitleStyle}>{request.request_no}</h1>
                <StatusBadge status={request.status} />
              </div>
              <p mix={heroSubtitleStyle}>
                {request.ship_id ? (
                  <>
                    Vessel:{' '}
                    <strong>
                      <a href={routes.ships.detail.href({ id: request.ship_id })}>{request.ship_name}</a>
                    </strong>{' '}
                    (<span mix={monoTextStyle}>IMO {request.ship_imo_number}</span>)
                  </>
                ) : (
                  <>
                    Scope: <strong>Company DOC Audit</strong> ({request.org_name})
                  </>
                )}{' '}
                | Attending Office: <strong>{request.station_name}</strong>
              </p>
            </div>
            <div mix={actionGroupStyle}>
              {canEdit ? (
                <a
                  href={routes.requests.edit.href({ id: request.id })}
                  mix={secondaryLinkButtonStyle}
                >
                  {request.status === 'submitted' ? 'Update Logistics' : 'Edit Request'}
                </a>
              ) : null}
              {canDuplicate ? (
                <a
                  href={`${routes.requests.new.href()}?request_kind=${encodeURIComponent(request.request_kind)}${request.ship_id ? `&ship_id=${encodeURIComponent(request.ship_id)}` : ''}`}
                  mix={secondaryLinkButtonStyle}
                >
                  Duplicate as New Draft
                </a>
              ) : null}
              {role.startsWith('int_') ? (
                <a
                  href={routes.triage.detail.href({ id: request.id })}
                  mix={primaryLinkButtonStyle}
                >
                  Open Triage Review &rarr;
                </a>
              ) : null}
              <a href={routes.requests.index.href()} mix={secondaryLinkButtonStyle}>
                &larr; Back to Survey Requests
              </a>
            </div>
          </header>

          {message ? (
            <p role="status" mix={successBannerStyle}>
              {message}
            </p>
          ) : null}
          {error ? (
            <p role="alert" mix={alertBannerStyle}>
              {error}
            </p>
          ) : null}

          {request.triage_notes ? (
            <div
              mix={
                request.status === 'clarification_requested'
                  ? notesCalloutClarificationStyle
                  : request.status === 'rejected'
                  ? notesCalloutRejectedStyle
                  : notesCalloutDefaultStyle
              }
            >
              <h2 mix={notesHeadingStyle}>
                {request.status === 'clarification_requested'
                  ? 'Station Clarification Required'
                  : request.status === 'rejected'
                  ? 'Rejection Justification'
                  : 'Station Triage Notes'}
              </h2>
              <p mix={zeroMarginStyle}>{request.triage_notes}</p>
            </div>
          ) : null}

          <RequestDetailsGrid request={request} />

          {canSubmit ? (
            <section mix={submitPanelStyle}>
              <h2 mix={submitHeadingStyle}>Submit for Station Triage</h2>
              <p mix={submitDescriptionStyle}>
                {request.status === 'clarification_requested'
                  ? 'You have updated information or uploaded requested documents. Submit this request back to the station coordinator.'
                  : 'Submit this draft request to the attending station to initiate formal review and surveyor assignment.'}
              </p>
              <form method="post" action={routes.requests.submit.href({ id: request.id })}>
                <input type="hidden" name="_csrf" value={csrf} />
                <div mix={submitFormRowStyle}>
                  <input
                    type="text"
                    name="reason"
                    aria-label="Submission note or reason"
                    defaultValue={
                      request.status === 'clarification_requested'
                        ? 'Resubmitted with requested clarifications'
                        : 'Submitted for station triage'
                    }
                    placeholder="Submission note / reason..."
                    mix={submitInputStyle}
                  />
                  <button type="submit" mix={primaryLinkButtonStyle}>
                    Submit Request
                  </button>
                </div>
              </form>
            </section>
          ) : null}

          <RequestDocumentsPanel versions={versions} />

          {canRecall || canCancel ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h3 mix={sectionTitleStyle}>Request Lifecycle Actions</h3>
              </div>
              {canRecall ? (
                <form method="post" action={routes.requests.recall.href({ id: request.id })} mix={submitFormRowStyle}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="row_version" value={String(request.row_version ?? 1)} />
                  <input
                    name="reason"
                    type="text"
                    required
                    placeholder="Reason to recall submitted request back to draft"
                    mix={submitInputStyle}
                  />
                  <button type="submit" mix={secondaryLinkButtonStyle}>
                    Recall to Draft
                  </button>
                </form>
              ) : null}
              {canCancel ? (
                <form method="post" action={routes.requests.cancel.href({ id: request.id })} mix={submitFormRowStyle}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="row_version" value={String(request.row_version ?? 1)} />
                  <input
                    name="reason"
                    type="text"
                    required
                    placeholder="Reason to cancel this request"
                    mix={submitInputStyle}
                  />
                  <button type="submit" mix={secondaryLinkButtonStyle}>
                    Cancel Request
                  </button>
                </form>
              ) : null}
            </section>
          ) : null}

          {jobs.length > 0 ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h3 mix={sectionTitleStyle}>Linked Operational Jobs</h3>
                <span mix={countPillStyle}>{jobs.length}</span>
              </div>
              <ul mix={auditListStyle}>
                {jobs.map((job) => (
                  <li key={job.id} mix={auditItemStyle}>
                    <div mix={auditHeaderStyle}>
                      <strong>
                        <a href={routes.jobs.detail.href({ id: job.id })}>
                          {job.job_type.toUpperCase()} — {job.description || job.id.slice(0, 8)}
                        </a>
                      </strong>
                      <span>{job.job_status}</span>
                    </div>
                  </li>
                ))}
              </ul>
            </section>
          ) : null}

          {auditEvents && auditEvents.length > 0 ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>
                  Activity &amp; Audit History <span mix={countPillStyle}>{auditEvents.length}</span>
                </h2>
              </div>
              <ul mix={auditListStyle}>
                {auditEvents.map((evt) => (
                  <li key={evt.id} mix={auditItemStyle}>
                    <div mix={auditHeaderStyle}>
                      <strong mix={monoTextStyle}>{evt.event_type}</strong>
                      <span mix={auditTimeStyle}>{new Date(evt.occurred_at).toLocaleString()}</span>
                    </div>
                    {evt.actor_title ? (
                      <div mix={auditActorStyle}>
                        Actor: {evt.db_role} &bull; Title: {evt.actor_title} (Grade {evt.actor_grade})
                      </div>
                    ) : null}
                    {evt.reason ? (
                      <div mix={auditReasonStyle}>
                        <em>Reason:</em> {evt.reason}
                      </div>
                    ) : null}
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
