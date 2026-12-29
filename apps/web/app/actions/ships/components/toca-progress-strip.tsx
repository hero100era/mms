import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  ClassAdmissionAssessmentRow,
  ShipApplicabilityAssessmentRow,
  ShipFlagHistoryRow,
} from '@mms/pgrst-client'
import { routes } from '../../../routes.ts'
import { badgeToneStyles, monoTextStyle, mutedNoteStyle } from '../../theme.ts'

const stripWrapStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(160px, 1fr))',
  gap: '8px',
  marginBottom: '14px',
})

const stepCardDoneStyle = css({
  padding: '10px 12px',
  borderRadius: '8px',
  border: '1px solid #10b981',
  backgroundColor: '#ecfdf5',
  fontSize: '12px',
})

const stepCardActiveStyle = css({
  padding: '10px 12px',
  borderRadius: '8px',
  border: '1px solid #3b82f6',
  backgroundColor: '#eff6ff',
  fontSize: '12px',
})

const stepCardPendingStyle = css({
  padding: '10px 12px',
  borderRadius: '8px',
  border: '1px solid var(--border, #e2e8f0)',
  backgroundColor: '#f8fafc',
  fontSize: '12px',
})

const stepTitleStyle = css({
  fontWeight: 600,
  marginBottom: '4px',
})

const metaRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '10px',
  alignItems: 'center',
  marginBottom: '12px',
  fontSize: '12px',
})

const inputsCardStyle = css({
  marginBottom: '14px',
  padding: '0.85rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

const inputsHeaderStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  gap: '0.5rem',
  marginBottom: '0.65rem',
})

const inputsHeadingStyle = css({
  margin: 0,
  fontSize: '0.8rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
  color: 'var(--muted)',
})

const inputsGridStyle = css({
  margin: 0,
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(11rem, 1fr))',
  gap: '0.65rem 1rem',
})

const inputItemStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.15rem',
  minWidth: 0,
})

const inputTermStyle = css({
  margin: 0,
  fontSize: '0.75rem',
  fontWeight: 600,
  color: 'var(--muted)',
})

const inputValStyle = css({
  margin: 0,
  fontSize: '0.86rem',
  fontWeight: 600,
  color: 'var(--ink)',
  wordBreak: 'break-word',
})

function formatSnapshotValue(val: unknown): string | null {
  if (val === null || val === undefined || val === '') return null
  if (typeof val === 'boolean') return val ? 'Yes' : 'No'
  return String(val)
}

function formatStatusSourceLabel(source: string | null | undefined): string {
  if (source === 'losing_society') return 'Losing Society (Form L)'
  if (source === 'owner') return 'Owner Only'
  return source ?? '—'
}

function formatClassStatusLabel(status: string | null | undefined): string {
  if (status === 'active') return 'Active'
  if (status === 'suspended') return 'Suspended'
  if (status === 'withdrawn') return 'Withdrawn'
  return status ?? '—'
}

export interface TocaProgressStripProps {
  shipId: string
  latestApp: ShipApplicabilityAssessmentRow | null
  latestAdm: ClassAdmissionAssessmentRow
  linkedJob?: { id: string; job_no: string | null; job_status: string } | null
  linkedReport?: { id: string; revision_no: number; status: string } | null
  interimExpiryDate?: string | null
  flagHistory?: ShipFlagHistoryRow | null
  ownSocietyCode?: string
}

function daysUntil(isoDate: string | null | undefined): number | null {
  if (!isoDate) return null
  let target = new Date(`${isoDate}T00:00:00Z`).getTime()
  if (Number.isNaN(target)) return null
  let now = new Date()
  let today = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate())
  return Math.round((target - today) / 86400000)
}

function formatEntryRouteBadge(
  latestAdm: ClassAdmissionAssessmentRow,
  ownSocietyCode: string,
): {
  label: string
  tone: keyof typeof badgeToneStyles
} {
  let prev = latestAdm.previous_society
  let done = latestAdm.status === 'final_entered'
  let tone: keyof typeof badgeToneStyles =
    done
      ? 'success'
      : latestAdm.status === 'rejected' || latestAdm.status === 'withdrawn'
        ? 'danger'
        : latestAdm.entry_route === 'flag_change_only'
          ? 'neutral'
          : 'info'

  switch (latestAdm.entry_route) {
    case 'pr1a':
      return { label: `PR1A TOCA (${prev ?? 'IACS'} → ${ownSocietyCode})`, tone }
    case 'pr1a_delivery':
      return { label: `PR1A Delivery TOCA (${prev ?? 'IACS'} → ${ownSocietyCode})`, tone }
    case 'pr1d':
      return { label: `PR1D Class Entry (${prev ? `${prev} → ${ownSocietyCode}` : `Unclassed → ${ownSocietyCode}`})`, tone }
    case 'readmission':
      return { label: `Class Readmission (${prev ?? 'Withdrawn'} → ${ownSocietyCode})`, tone }
    case 'ho_review':
      return { label: `HO Review Admission (${prev ?? 'Unclassed'} → ${ownSocietyCode})`, tone }
    case 'flag_change_only':
      return { label: 'Flag Change Only (No TOCA)', tone }
  }
}

export function TocaProgressStrip(handle: Handle<TocaProgressStripProps>) {
  return () => {
    let {
      shipId,
      latestApp,
      latestAdm,
      linkedJob = null,
      linkedReport = null,
      interimExpiryDate = null,
      flagHistory = null,
      ownSocietyCode = 'RINA',
    } = handle.props

    let appDone = latestApp?.status === 'activated'
    let scopeDone = ['scope_approved', 'interim_issued', 'final_entered'].includes(latestAdm.status)
    let reqDone = Boolean(latestAdm.survey_request_id || linkedJob)
    let interimDone = ['interim_issued', 'final_entered'].includes(latestAdm.status)
    let finalDone = latestAdm.status === 'final_entered'
    let interimDays = daysUntil(interimExpiryDate)

    return (
      <div id="toca-progress-strip">
        <div mix={stripWrapStyle}>
          <div mix={appDone ? stepCardDoneStyle : stepCardActiveStyle}>
            <div mix={stepTitleStyle}>1. Applicability Profile</div>
            <div>
              {latestApp ? `rev ${latestApp.revision_no} (${latestApp.status})` : 'Not assessed yet'}{' '}
              <a href={`${routes.ships.detail.href({ id: shipId })}?view=applicability`}>Open</a>
            </div>
          </div>

          <div mix={scopeDone ? stepCardDoneStyle : stepCardActiveStyle}>
            <div mix={stepTitleStyle}>2. Scope Approval (HO)</div>
            <div>
              <span mix={monoTextStyle}>{latestAdm.status}</span>
            </div>
          </div>

          <div mix={reqDone ? stepCardDoneStyle : scopeDone ? stepCardActiveStyle : stepCardPendingStyle}>
            <div mix={stepTitleStyle}>3. Survey Request &amp; Job</div>
            <div>
              {latestAdm.survey_request_id ? (
                <>
                  <a href={routes.requests.detail.href({ id: latestAdm.survey_request_id })}>Request</a>
                  {linkedJob ? (
                    <>
                      {' · '}
                      <a href={routes.jobs.detail.href({ id: linkedJob.id })}>
                        Job {linkedJob.job_no ?? linkedJob.id.slice(0, 8)} ({linkedJob.job_status})
                      </a>
                    </>
                  ) : null}
                </>
              ) : linkedJob ? (
                <a href={routes.jobs.detail.href({ id: linkedJob.id })}>
                  Direct Job {linkedJob.job_no ?? linkedJob.id.slice(0, 8)} ({linkedJob.job_status})
                </a>
              ) : (
                <span mix={mutedNoteStyle}>Awaiting request</span>
              )}
            </div>
          </div>

          <div mix={interimDone ? stepCardDoneStyle : reqDone ? stepCardActiveStyle : stepCardPendingStyle}>
            <div mix={stepTitleStyle}>4. Report &amp; Interim Class</div>
            <div>
              {linkedReport ? (
                <a href={routes.jobReports.detail.href({ reportId: linkedReport.id })}>
                  Report rev {linkedReport.revision_no} ({linkedReport.status})
                </a>
              ) : (
                <span mix={mutedNoteStyle}>{interimDone ? 'Interim issued' : 'Pending report'}</span>
              )}
            </div>
          </div>

          <div mix={finalDone ? stepCardDoneStyle : interimDone ? stepCardActiveStyle : stepCardPendingStyle}>
            <div mix={stepTitleStyle}>5. Form L &amp; Final Entry</div>
            <div>
              {finalDone
                ? 'Final Class Entered'
                : latestAdm.status_source === 'owner'
                  ? 'Awaiting Form L (Owner status only)'
                  : 'Awaiting full-term blockers'}
            </div>
          </div>
        </div>

        <div mix={metaRowStyle}>
          {latestAdm.request_received_date ? (
            <span mix={mutedNoteStyle}>Received: {latestAdm.request_received_date}</span>
          ) : null}
          {(() => {
            let routeBadge = formatEntryRouteBadge(latestAdm, ownSocietyCode)
            return <span mix={badgeToneStyles[routeBadge.tone]}>{routeBadge.label}</span>
          })()}
          {latestAdm.statutory_route === 'pr12' ? (
            <span mix={badgeToneStyles[finalDone ? 'success' : 'info']}>PR12 Statutory Transfer</span>
          ) : null}
          {latestAdm.statutory_route === 'pr28' ? (
            <span mix={badgeToneStyles[flagHistory ? 'success' : 'warn']}>
              {flagHistory
                ? `Flag changed ${flagHistory.previous_flag_code} → ${flagHistory.new_flag_code} (${flagHistory.effective_date})`
                : `PR28 Flag Change pending (${latestAdm.previous_flag_code ?? '?'} → ${latestAdm.proposed_flag_code ?? '?'})`}
            </span>
          ) : null}
          {interimExpiryDate ? (
            <span mix={badgeToneStyles[interimDays !== null && interimDays <= 30 ? 'danger' : 'warn']}>
              Interim CL expires {interimExpiryDate}
              {interimDays !== null ? ` (${interimDays >= 0 ? `${interimDays}d left` : `${Math.abs(interimDays)}d overdue`})` : ''}
            </span>
          ) : null}
        </div>

        {(() => {
          let snap = latestAdm.input_snapshot ?? {}
          let lsDueDate = formatSnapshotValue(snap.ls_due_date)
          let overdueCocs = formatSnapshotValue(snap.has_overdue_cocs ?? snap.has_overdue_surveys_or_cocs)
          let withdrawnDate = formatSnapshotValue(snap.previous_class_withdrawn_date)
          let altered = formatSnapshotValue(snap.altered_since_withdrawal)
          let procedures = (latestAdm.procedure_manifest ?? [])
            .map((p) => `${p.procedure} ${p.revision}`)
            .join(' · ')

          return (
            <div mix={inputsCardStyle} aria-label="Assessment Inputs">
              <div mix={inputsHeaderStyle}>
                <h3 mix={inputsHeadingStyle}>Assessment Inputs (Rev {latestAdm.assessment_revision})</h3>
                {procedures ? <span mix={monoTextStyle}>{procedures}</span> : null}
              </div>
              <dl mix={inputsGridStyle}>
                <div mix={inputItemStyle}>
                  <dt mix={inputTermStyle}>Losing Society</dt>
                  <dd mix={inputValStyle}>
                    {latestAdm.previous_society ?? 'None / Unclassed'}
                    {latestAdm.previous_society_qscs === true ? ' (QSCS)' : latestAdm.previous_society_qscs === false ? ' (Non-QSCS)' : ''}
                  </dd>
                </div>
                <div mix={inputItemStyle}>
                  <dt mix={inputTermStyle}>Status Source</dt>
                  <dd mix={inputValStyle}>{formatStatusSourceLabel(latestAdm.status_source)}</dd>
                </div>
                <div mix={inputItemStyle}>
                  <dt mix={inputTermStyle}>Previous Class Status</dt>
                  <dd mix={inputValStyle}>{formatClassStatusLabel(latestAdm.previous_class_status)}</dd>
                </div>
                <div mix={inputItemStyle}>
                  <dt mix={inputTermStyle}>Flag (Previous → Proposed)</dt>
                  <dd mix={inputValStyle}>
                    {latestAdm.previous_flag_code ?? '—'} → {latestAdm.proposed_flag_code ?? '—'}
                  </dd>
                </div>
                <div mix={inputItemStyle}>
                  <dt mix={inputTermStyle}>Request Received</dt>
                  <dd mix={inputValStyle}>{latestAdm.request_received_date || '—'}</dd>
                </div>
                {latestAdm.delivery_date ? (
                  <div mix={inputItemStyle}>
                    <dt mix={inputTermStyle}>Delivery Date</dt>
                    <dd mix={inputValStyle}>{latestAdm.delivery_date}</dd>
                  </div>
                ) : null}
                {latestAdm.vessel_age_years !== null ? (
                  <div mix={inputItemStyle}>
                    <dt mix={inputTermStyle}>Vessel Age</dt>
                    <dd mix={inputValStyle}>{latestAdm.vessel_age_years} years</dd>
                  </div>
                ) : null}
                {lsDueDate ? (
                  <div mix={inputItemStyle}>
                    <dt mix={inputTermStyle}>LS Due Date (PR1A)</dt>
                    <dd mix={inputValStyle}>{lsDueDate}</dd>
                  </div>
                ) : null}
                {overdueCocs ? (
                  <div mix={inputItemStyle}>
                    <dt mix={inputTermStyle}>Overdue CoC(s)</dt>
                    <dd mix={inputValStyle}>{overdueCocs}</dd>
                  </div>
                ) : null}
                {withdrawnDate ? (
                  <div mix={inputItemStyle}>
                    <dt mix={inputTermStyle}>Class Withdrawn Date</dt>
                    <dd mix={inputValStyle}>{withdrawnDate}</dd>
                  </div>
                ) : null}
                {altered ? (
                  <div mix={inputItemStyle}>
                    <dt mix={inputTermStyle}>Altered Since Withdrawal</dt>
                    <dd mix={inputValStyle}>{altered}</dd>
                  </div>
                ) : null}
              </dl>
            </div>
          )
        })()}
      </div>
    )
  }
}
