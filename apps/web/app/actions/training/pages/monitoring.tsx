import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { ActivityMonitoringRecordRow } from '@mms/pgrst-client'
import { StaffPicker } from '../../public/staff-picker.tsx'

import { Document } from '../../document.tsx'
import { TrainingWorkflowNav } from '../../../components/training-workflow-nav.tsx'
import { routes } from '../../../routes.ts'
import {
  alertBannerStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  countPillStyle,
  dataTableStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  mutedNoteStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  successBannerStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'

const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(14rem, 1fr))',
  gap: '0.85rem',
  marginBottom: '1rem',
})

const labelStyle = css({
  display: 'block',
  fontSize: '0.82rem',
  fontWeight: 600,
  marginBottom: '0.25rem',
})

const inputStyle = css({
  width: '100%',
  padding: '0.45rem 0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
})

const inlineFormStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.4rem',
  alignItems: 'center',
})

const compactInputStyle = css({
  padding: '0.3rem 0.5rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.8rem',
  minWidth: '9rem',
})

const btnBase = {
  padding: '0.3rem 0.65rem',
  borderRadius: '6px',
  fontSize: '0.8rem',
  fontWeight: 600,
  cursor: 'pointer',
  borderStyle: 'solid',
  borderWidth: '1px',
}

const approveBtnStyle = css({
  ...btnBase,
  backgroundColor: 'var(--success-bg)',
  color: 'var(--success-ink)',
  borderColor: 'var(--success-line)',
})

const escalateBtnStyle = css({
  ...btnBase,
  backgroundColor: 'var(--danger-bg)',
  color: 'var(--danger-ink)',
  borderColor: 'var(--danger-line)',
})

const fourEyesNoteStyle = css({
  fontSize: '0.8rem',
  color: 'var(--muted)',
  fontStyle: 'italic',
})

export interface MonitoringWorkflowPageProps {
  csrf: string
  role: string
  userId: string
  monitoringRecords: ActivityMonitoringRecordRow[]
  message?: string
  error?: string
}

function defaultNextDueDate(): string {
  let d = new Date()
  d.setFullYear(d.getFullYear() + 2)
  return d.toISOString().slice(0, 10)
}

export function MonitoringWorkflowPage(handle: Handle<MonitoringWorkflowPageProps>) {
  return () => {
    let { csrf, role, userId, monitoringRecords, message, error } = handle.props
    let canSubmit = ['int_surveyor', 'int_auditor', 'int_manager', 'int_hr', 'int_training', 'int_compliance'].includes(role)
    let canReviewRole = ['int_training', 'int_compliance', 'int_manager', 'int_hr'].includes(role)

    let pendingReview = monitoringRecords.filter((r) => (r.review_status ?? 'submitted') === 'submitted')

    return (
      <Document title="2-Year Activity Monitoring Workflow">
        <div mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a> /{' '}
            <a href={routes.training.index.href()}>Training &amp; Qualifications</a> /{' '}
            <span>Activity Monitoring</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <h1 mix={heroTitleStyle}>Activity Monitoring Workflow (2-Year Cycle &amp; Four-Eyes Review)</h1>
            <p mix={heroSubtitleStyle}>
              Record RO Code Part 2 §3.9.3.1 / IACS PR 7 field &amp; office activity monitoring reports and complete
              independent four-eyes verification before closing each monitoring cycle.
            </p>
          </header>

          <TrainingWorkflowNav active="monitoring" role={role} />

          {message ? <div mix={successBannerStyle}>{message}</div> : null}
          {error ? <div mix={alertBannerStyle}>{error}</div> : null}

          {canSubmit ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>Step 1 — Submit Activity Monitoring Report</h2>
              </div>
              <form method="post" action={routes.training.monitoringCreate.href()}>
                <input type="hidden" name="_csrf" value={csrf} />
                <div mix={formGridStyle}>
                  <div>
                    <label for="mon-user" mix={labelStyle}>Monitored Surveyor / Auditor</label>
                    <StaffPicker
                      id="mon-user"
                      name="monitored_user_id"
                      excludeUserId={userId}
                      required
                      placeholder="Search monitored surveyor by name, email, or office…"
                    />
                  </div>
                  <div>
                    <label for="mon-date" mix={labelStyle}>Monitoring Date</label>
                    <input id="mon-date" name="monitoring_date" type="date" value={new Date().toISOString().slice(0, 10)} required mix={inputStyle} />
                  </div>
                  <div>
                    <label for="mon-kind" mix={labelStyle}>Monitoring Kind</label>
                    <select id="mon-kind" name="monitoring_kind" mix={inputStyle}>
                      <option value="field_survey">Field Survey Witnessing</option>
                      <option value="audit_witness">ISM / ISPS / MLC Audit Witnessing</option>
                      <option value="plan_approval_review">Plan Approval Review</option>
                      <option value="works_inspection">Materials &amp; Works Inspection</option>
                      <option value="office_review">Office / File Review</option>
                    </select>
                  </div>
                  <div>
                    <label for="mon-outcome" mix={labelStyle}>Outcome</label>
                    <select id="mon-outcome" name="outcome" mix={inputStyle}>
                      <option value="satisfactory">Satisfactory</option>
                      <option value="satisfactory_with_observations">Satisfactory with Observations</option>
                      <option value="unsatisfactory">Unsatisfactory (Requires Remedial Action)</option>
                    </select>
                  </div>
                  <div>
                    <label for="mon-next-due" mix={labelStyle}>Next Monitoring Due (2-Year Default)</label>
                    <input id="mon-next-due" name="next_monitoring_due" type="date" value={defaultNextDueDate()} required mix={inputStyle} />
                  </div>
                  <div>
                    <label for="mon-findings" mix={labelStyle}>Findings Summary</label>
                    <input id="mon-findings" name="findings_summary" type="text" required placeholder="Observed survey execution, reporting quality, safety..." mix={inputStyle} />
                  </div>
                  <div>
                    <label for="mon-corrective" mix={labelStyle}>Corrective Action (if any)</label>
                    <input id="mon-corrective" name="corrective_action" type="text" placeholder="Optional follow-up or refresher..." mix={inputStyle} />
                  </div>
                </div>
                <button type="submit" mix={primaryLinkButtonStyle}>Submit Monitoring Report for 4-Eyes Review</button>
              </form>
            </section>
          ) : null}

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Step 2 — Four-Eyes Independent Monitoring Review Queue</h2>
              <span mix={countPillStyle}>{pendingReview.length} awaiting review / {monitoringRecords.length} total</span>
            </div>
            <p mix={mutedNoteStyle}>
              Independent reviewer must be neither the Monitor who conducted the witnessing nor the Monitored surveyor.
            </p>

            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th mix={tableThStyle}>Date &amp; Next Due</th>
                    <th mix={tableThStyle}>Monitored Surveyor</th>
                    <th mix={tableThStyle}>Monitor</th>
                    <th mix={tableThStyle}>Outcome &amp; Findings</th>
                    <th mix={tableThStyle}>4-Eyes Review Status</th>
                    <th mix={tableThStyle}>Independent Review Action</th>
                  </tr>
                </thead>
                <tbody>
                  {monitoringRecords.map((r) => {
                    let revStatus = r.review_status ?? 'submitted'
                    let canReviewThis =
                      revStatus === 'submitted' &&
                      canReviewRole &&
                      r.monitor_user_id !== userId &&
                      r.monitored_user_id !== userId

                    return (
                      <tr key={r.id} mix={tableTrStyle}>
                        <td mix={tableTdStyle}>
                          <div><strong>{r.monitoring_date}</strong></div>
                          <div mix={mutedNoteStyle}>Next: {r.next_monitoring_due}</div>
                        </td>
                        <td mix={tableTdBoldStyle}>{r.monitored_user_name ?? r.monitored_user_id}</td>
                        <td mix={tableTdStyle}>{r.monitor_user_name ?? r.monitor_user_id}</td>
                        <td mix={tableTdStyle}>
                          <div>
                            <span
                              mix={
                                r.outcome === 'unsatisfactory'
                                  ? badgeToneStyles.danger
                                  : r.outcome === 'satisfactory_with_observations'
                                    ? badgeToneStyles.warn
                                    : badgeToneStyles.success
                              }
                            >
                              {r.outcome}
                            </span>{' '}
                            ({r.monitoring_kind})
                          </div>
                          <div mix={mutedNoteStyle}>{r.findings_summary}</div>
                        </td>
                        <td mix={tableTdStyle}>
                          <span
                            mix={
                              revStatus === 'verified'
                                ? badgeToneStyles.success
                                : revStatus === 'remedial_opened'
                                  ? badgeToneStyles.danger
                                  : badgeToneStyles.warn
                            }
                          >
                            {revStatus}
                          </span>
                          {r.reviewed_by_name ? <div mix={mutedNoteStyle}>By {r.reviewed_by_name}</div> : null}
                        </td>
                        <td mix={tableTdStyle}>
                          {revStatus !== 'submitted' ? (
                            <span mix={fourEyesNoteStyle}>{r.review_notes ?? 'Reviewed'}</span>
                          ) : canReviewThis ? (
                            <div>
                              <form method="post" action={routes.training.monitoringReview.href()} mix={inlineFormStyle}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="record_id" value={r.id} />
                                <input type="hidden" name="review_status" value="verified" />
                                <input name="review_notes" type="text" required placeholder="Verification remarks" mix={compactInputStyle} />
                                <button type="submit" mix={approveBtnStyle}>Verify &amp; Close (4-Eyes)</button>
                              </form>
                              <form method="post" action={routes.training.monitoringReview.href()} mix={inlineFormStyle}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="record_id" value={r.id} />
                                <input type="hidden" name="review_status" value="remedial_opened" />
                                <input name="review_notes" type="text" required placeholder="Escalation reason" mix={compactInputStyle} />
                                <button type="submit" mix={escalateBtnStyle}>Flag for Remedial</button>
                              </form>
                            </div>
                          ) : (
                            <span mix={fourEyesNoteStyle}>Requires independent 4-eyes reviewer</span>
                          )}
                        </td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          </section>
        </div>
      </Document>
    )
  }
}
