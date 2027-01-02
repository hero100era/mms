import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { SURVEY_REQUEST_ROLE_SET } from '../../roles.ts'
import { streamDetailHref } from '../../../jobs/streams.ts'
import {
  actionGroupStyle,
  badgeToneStyles,
  compactSecondaryButtonStyle,
  countPillStyle,
  monoTextStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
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
import { RequestDetailsGrid, RequestDocumentsPanel } from '../components/request-sections.tsx'
import { StatusBadge } from '../components/status-badge.tsx'
import type { SurveyDetailProps } from '../types.ts'

const notesCalloutClarificationStyle = css({
  padding: '1rem 1.25rem',
  borderRadius: '8px',
  backgroundColor: 'var(--warn-bg)',
  color: 'var(--warn-ink)',
  border: '1px solid var(--warn-line)',
})
const notesCalloutRejectedStyle = css({
  padding: '1rem 1.25rem',
  borderRadius: '8px',
  backgroundColor: 'var(--danger-bg)',
  color: 'var(--danger-ink)',
  border: '1px solid var(--danger-line)',
})
const notesCalloutDefaultStyle = css({
  padding: '1rem 1.25rem',
  borderRadius: '8px',
  backgroundColor: 'var(--success-bg)',
  color: 'var(--success-ink)',
  border: '1px solid var(--success-line)',
})
const notesHeadingStyle = css({ margin: '0 0 0.35rem', fontSize: '1rem' })
const zeroMarginStyle = css({ margin: 0 })
const stackedFormStyle = css({ display: 'flex', flexDirection: 'column', gap: '0.6rem' })
const submitDescriptionStyle = css({ fontSize: '0.84rem', color: 'var(--muted)', margin: '0 0 0.75rem' })
const submitInputStyle = css({
  width: '100%',
  minBlockSize: '36px',
  padding: '0.42rem 0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.88rem',
})
const fullWidthButtonStyle = css({ width: '100%' })
const dividerFormStyle = css({
  marginTop: '0.75rem',
  paddingTop: '0.75rem',
  borderTop: '1px solid var(--line)',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.5rem',
})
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

function buildRequestSteps(status: string, jobsCount: number): WorkflowStep[] {
  let isRejected = status === 'rejected' || status === 'cancelled'
  return [
    {
      key: 'draft',
      label: 'Request Prepared',
      detail: status === 'clarification_requested' ? 'Clarification requested by station' : 'Scope & schedule entered',
      state: status === 'draft' || status === 'clarification_requested' ? 'active' : 'done',
    },
    {
      key: 'submitted',
      label: 'Submitted to Station',
      detail: 'Queued for attending office triage',
      state:
        status === 'draft' || status === 'clarification_requested'
          ? 'pending'
          : status === 'submitted'
            ? 'active'
            : 'done',
    },
    {
      key: 'triage',
      label: isRejected ? (status === 'rejected' ? 'Rejected' : 'Cancelled') : 'Station Triage & Dispatch',
      detail:
        status === 'accepted'
          ? `${jobsCount} operational job${jobsCount === 1 ? '' : 's'} spawned`
          : isRejected
            ? `Closed (${status})`
            : 'Awaiting coordinator review',
      state: status === 'accepted' ? 'done' : isRejected ? 'blocked' : 'pending',
    },
  ]
}

export function SurveyDetailPage(handle: Handle<SurveyDetailProps>) {
  return () => {
    let { csrf, role, request, versions = [], auditEvents, jobs = [], classAdmission = null, message, error } = handle.props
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

    let header = (
      <header mix={[workspaceHeaderStyle]}>
        <div>
          <div mix={[workspaceHeaderTitleRowStyle]}>
            <h1 mix={[workspaceTitleStyle]}>{request.request_no}</h1>
            <StatusBadge status={request.status} />
          </div>
          <p mix={[workspaceSubtitleStyle]}>
            {request.ship_id ? (
              <>
                Vessel:{' '}
                <strong>
                  <a href={routes.ships.detail.href({ id: request.ship_id })}>{request.ship_name}</a>
                </strong>{' '}
                (<span mix={[monoTextStyle]}>IMO {request.ship_imo_number}</span>)
              </>
            ) : (
              <>
                Scope: <strong>Company DOC Audit</strong> ({request.org_name})
              </>
            )}{' '}
            · Attending Office: <strong>{request.station_name}</strong>
          </p>
        </div>
        <div mix={[actionGroupStyle]}>
          {canEdit ? (
            <a href={routes.requests.edit.href({ id: request.id })} mix={[secondaryLinkButtonStyle]}>
              {request.status === 'submitted' ? 'Update Logistics' : 'Edit Request'}
            </a>
          ) : null}
          {canDuplicate ? (
            <a
              href={`${routes.requests.new.href()}?request_kind=${encodeURIComponent(request.request_kind)}${request.ship_id ? `&ship_id=${encodeURIComponent(request.ship_id)}` : ''}`}
              mix={[secondaryLinkButtonStyle]}
            >
              Duplicate as New Draft
            </a>
          ) : null}
          {role.startsWith('int_') ? (
            <a href={routes.triage.detail.href({ id: request.id })} mix={[primaryLinkButtonStyle]}>
              Open Triage Review &rarr;
            </a>
          ) : null}
          <a href={routes.requests.index.href()} mix={[secondaryLinkButtonStyle]}>
            &larr; Survey Requests
          </a>
        </div>
      </header>
    )

    let rail = (
      <>
        <WorkflowStepper
          title="Request Lifecycle"
          steps={buildRequestSteps(request.status, jobs.length)}
        />

        {canSubmit || canRecall || canCancel ? (
          <section mix={[canSubmit ? railCardHighlightStyle : railCardStyle]}>
            <div mix={[railCardHeaderStyle]}>
              <h2 mix={[railCardTitleStyle]}>Request Actions</h2>
              <span mix={[monoTextStyle]}>v{request.row_version ?? 1}</span>
            </div>

            {canSubmit ? (
              <>
                <p mix={[submitDescriptionStyle]}>
                  {request.status === 'clarification_requested'
                    ? 'Submit updated details and documents back to the attending station coordinator.'
                    : 'Submit this draft request to the attending station to initiate formal triage.'}
                </p>
                <form method="post" action={routes.requests.submit.href({ id: request.id })} mix={[stackedFormStyle]}>
                  <input type="hidden" name="_csrf" value={csrf} />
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
                    mix={[submitInputStyle]}
                  />
                  <button type="submit" mix={[primaryLinkButtonStyle, fullWidthButtonStyle]}>
                    Submit Request
                  </button>
                </form>
              </>
            ) : null}

            {canRecall ? (
              <form method="post" action={routes.requests.recall.href({ id: request.id })} mix={[canSubmit ? dividerFormStyle : stackedFormStyle]}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="row_version" value={String(request.row_version ?? 1)} />
                <input
                  name="reason"
                  type="text"
                  required
                  placeholder="Reason to recall submitted request back to draft"
                  mix={[submitInputStyle]}
                />
                <button type="submit" mix={[compactSecondaryButtonStyle, fullWidthButtonStyle]}>
                  Recall to Draft
                </button>
              </form>
            ) : null}

            {canCancel ? (
              <form method="post" action={routes.requests.cancel.href({ id: request.id })} mix={[canSubmit || canRecall ? dividerFormStyle : stackedFormStyle]}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="row_version" value={String(request.row_version ?? 1)} />
                <input
                  name="reason"
                  type="text"
                  required
                  placeholder="Reason to cancel this request"
                  mix={[submitInputStyle]}
                />
                <button type="submit" mix={[compactSecondaryButtonStyle, fullWidthButtonStyle]}>
                  Cancel Request
                </button>
              </form>
            ) : null}
          </section>
        ) : null}

        <section mix={[railCardStyle]} aria-label="Request Summary">
          <div mix={[railCardHeaderStyle]}>
            <h2 mix={[railCardTitleStyle]}>Summary</h2>
            <span mix={[badgeToneStyles.neutral]}>{request.request_kind}</span>
          </div>
          <dl mix={[metaListStyle]}>
            <dt mix={[metaTermStyle]}>Request No</dt>
            <dd mix={[metaValStyle, monoTextStyle]}>{request.request_no}</dd>
            <dt mix={[metaTermStyle]}>Station</dt>
            <dd mix={[metaValStyle]}>{request.station_name}</dd>
            <dt mix={[metaTermStyle]}>Company</dt>
            <dd mix={[metaValStyle]}>{request.org_name ?? '—'}</dd>
            <dt mix={[metaTermStyle]}>Jobs</dt>
            <dd mix={[metaValStyle]}>{jobs.length}</dd>
            <dt mix={[metaTermStyle]}>Documents</dt>
            <dd mix={[metaValStyle]}>{versions.length}</dd>
          </dl>
        </section>
      </>
    )

    return (
      <TwoColumnWorkspace
        documentTitle={`Survey Request ${request.request_no} | MMS`}
        breadcrumbs={[
          { label: 'Home', href: routes.session.home.href() },
          { label: 'Survey Requests', href: routes.requests.index.href() },
          { label: request.request_no },
        ]}
        header={header}
        message={message}
        error={error}
        rail={rail}
      >
        {request.triage_notes ? (
          <div
            mix={[
              request.status === 'clarification_requested'
                ? notesCalloutClarificationStyle
                : request.status === 'rejected'
                  ? notesCalloutRejectedStyle
                  : notesCalloutDefaultStyle,
            ]}
          >
            <h2 mix={[notesHeadingStyle]}>
              {request.status === 'clarification_requested'
                ? 'Station Clarification Required'
                : request.status === 'rejected'
                  ? 'Rejection Justification'
                  : 'Station Triage Notes'}
            </h2>
            <p mix={[zeroMarginStyle]}>{request.triage_notes}</p>
          </div>
        ) : null}

        <RequestDetailsGrid request={request} />

        <RequestDocumentsPanel
          versions={versions}
          uploadConfig={
            (role === 'ext_user' ||
              role === 'int_surveyor' ||
              role === 'int_coordinator' ||
              role === 'int_manager' ||
              role === 'int_sysadmin') &&
            request.status !== 'rejected' &&
            request.status !== 'cancelled'
              ? { csrf, entityId: request.id }
              : null
          }
        />

        {classAdmission ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h3 mix={[sectionTitleStyle]}>
                Class Admission &amp; Department Gates ({classAdmission.assessment.entry_route.toUpperCase()} / {classAdmission.assessment.statutory_route.toUpperCase()})
              </h3>
              <span mix={[badgeToneStyles.info]}>{classAdmission.assessment.status}</span>
            </div>
            <p mix={[submitDescriptionStyle]}>
              Auto-scoped from {request.request_no}. HO TOCA (Form L / Flag 3-day notice) and Regional Plan Approval gates block TOCA job report approval until confirmed.
              {request.ship_id ? (
                <>
                  {' '}
                  <a href={`${routes.ships.detail.href({ id: request.ship_id })}?view=admission#ship-admission-heading`}>
                    Manage full workflow on Vessel Profile &rarr;
                  </a>
                </>
              ) : null}
            </p>
            <ul mix={[auditListStyle]}>
              {classAdmission.requirements.map((reqItem) => {
                let deptLabel =
                  reqItem.owner_department_type === 'ho_toca'
                    ? 'HO TOCA'
                    : reqItem.owner_department_type === 'plan_approval_centre'
                      ? 'Plan Approval Centre'
                      : 'Local Office'
                let statusTone =
                  reqItem.status === 'satisfied' || reqItem.status === 'waived'
                    ? badgeToneStyles.success
                    : reqItem.blocks_stage === 'interim'
                      ? badgeToneStyles.warn
                      : badgeToneStyles.neutral
                return (
                  <li key={reqItem.id} mix={[auditItemStyle]}>
                    <div mix={[auditHeaderStyle]}>
                      <span>
                        <strong mix={[monoTextStyle]}>{reqItem.procedure_code} {reqItem.clause_reference}</strong>{' '}
                        <span mix={[badgeToneStyles.info]}>{deptLabel}</span>{' '}
                        <span mix={[badgeToneStyles.neutral]}>blocks: {reqItem.blocks_stage}</span>
                      </span>
                      <span mix={[statusTone]}>{reqItem.status}</span>
                    </div>
                    <div mix={[auditReasonStyle]}>{reqItem.description}</div>
                  </li>
                )
              })}
            </ul>
          </section>
        ) : null}

        {jobs.length > 0 ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h3 mix={[sectionTitleStyle]}>Linked Operational Jobs</h3>
              <span mix={[countPillStyle]}>{jobs.length}</span>
            </div>
            <ul mix={[auditListStyle]}>
              {jobs.map((job) => (
                <li key={job.id} mix={[auditItemStyle]}>
                  <div mix={[auditHeaderStyle]}>
                    <strong>
                      <a href={streamDetailHref(job.job_type, job.id)}>
                        {job.job_type.toUpperCase()} — {job.description || job.id.slice(0, 8)}
                      </a>
                    </strong>
                    <span mix={[badgeToneStyles.info]}>{job.job_status}</span>
                  </div>
                </li>
              ))}
            </ul>
          </section>
        ) : null}

        {auditEvents && auditEvents.length > 0 ? (
          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h2 mix={[sectionTitleStyle]}>
                Activity &amp; Audit History <span mix={[countPillStyle]}>{auditEvents.length}</span>
              </h2>
            </div>
            <ul mix={[auditListStyle]}>
              {auditEvents.map((evt) => (
                <li key={evt.id} mix={[auditItemStyle]}>
                  <div mix={[auditHeaderStyle]}>
                    <strong mix={[monoTextStyle]}>{evt.event_type}</strong>
                    <span mix={[auditTimeStyle]}>{new Date(evt.occurred_at).toLocaleString()}</span>
                  </div>
                  {evt.actor_title ? (
                    <div mix={[auditActorStyle]}>
                      Actor: {evt.db_role} &bull; Title: {evt.actor_title} (Grade {evt.actor_grade})
                    </div>
                  ) : null}
                  {evt.reason ? (
                    <div mix={[auditReasonStyle]}>
                      <em>Reason:</em> {evt.reason}
                    </div>
                  ) : null}
                </li>
              ))}
            </ul>
          </section>
        ) : null}
      </TwoColumnWorkspace>
    )
  }
}
