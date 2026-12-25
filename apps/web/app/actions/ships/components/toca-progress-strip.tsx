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

export interface TocaProgressStripProps {
  shipId: string
  latestApp: ShipApplicabilityAssessmentRow | null
  latestAdm: ClassAdmissionAssessmentRow
  linkedJob?: { id: string; job_no: string | null; job_status: string } | null
  linkedReport?: { id: string; revision_no: number; status: string } | null
  interimExpiryDate?: string | null
  flagHistory?: ShipFlagHistoryRow | null
}

function daysUntil(isoDate: string | null | undefined): number | null {
  if (!isoDate) return null
  let target = new Date(`${isoDate}T00:00:00Z`).getTime()
  if (Number.isNaN(target)) return null
  let now = new Date()
  let today = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate())
  return Math.round((target - today) / 86400000)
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
    } = handle.props

    let appDone = latestApp?.status === 'approved' || latestApp?.status === 'activated'
    let scopeDone = ['scope_approved', 'interim_issued', 'final_entered'].includes(latestAdm.status)
    let reqDone = Boolean(latestAdm.survey_request_id)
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
          {interimExpiryDate ? (
            <span mix={badgeToneStyles[interimDays !== null && interimDays <= 30 ? 'danger' : 'warn']}>
              Interim CL expires {interimExpiryDate}
              {interimDays !== null ? ` (${interimDays >= 0 ? `${interimDays}d left` : `${Math.abs(interimDays)}d overdue`})` : ''}
            </span>
          ) : null}
          {latestAdm.statutory_route === 'pr28' ? (
            <span mix={badgeToneStyles[flagHistory ? 'success' : 'warn']}>
              {flagHistory
                ? `Flag changed ${flagHistory.previous_flag_code} → ${flagHistory.new_flag_code} (${flagHistory.effective_date})`
                : `PR28 Flag Change pending (${latestAdm.previous_flag_code ?? '?'} → ${latestAdm.proposed_flag_code ?? '?'})`}
            </span>
          ) : null}
        </div>
      </div>
    )
  }
}
