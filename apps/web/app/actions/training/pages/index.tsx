import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  ActivityMonitoringRecordRow,
  MyQualificationRow,
  PracticalTrainingLogRow,
  QualCourseEnrollmentRow,
  QualRemedialCaseRow,
  QualTrainingPlanRow,
  StaffTrainingRecordRow,
  TrainingCourseRow,
} from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import { TrainingWorkflowNav } from '../../../components/training-workflow-nav.tsx'
import { routes } from '../../../routes.ts'
import {
  actionGroupStyle,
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
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  successBannerStyle,
  tableCaptionStyle,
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
const labelStyle = css({ display: 'block', fontSize: '0.84rem', fontWeight: 600, marginBottom: '0.25rem' })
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
  fontSize: '0.82rem',
  minWidth: '8.5rem',
})
const compactBtnBase = {
  padding: '0.3rem 0.65rem',
  borderRadius: '6px',
  fontSize: '0.8rem',
  fontWeight: 600,
  cursor: 'pointer',
  borderStyle: 'solid',
  borderWidth: '1px',
}
const verifyBtnStyle = css({ ...compactBtnBase, backgroundColor: 'var(--success-bg)', color: 'var(--success-ink)', borderColor: 'var(--success-line)' })
const rejectBtnStyle = css({ ...compactBtnBase, backgroundColor: 'var(--danger-bg)', color: 'var(--danger-ink)', borderColor: 'var(--danger-line)' })
const walletGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(15rem, 1fr))',
  gap: '0.75rem',
})
const walletCardStyle = css({
  padding: '0.85rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})
const metaStyle = css({ fontSize: '0.82rem', color: 'var(--muted)' })

export interface TrainingPageProps {
  csrf: string
  role: string
  userId: string
  myQualifications: MyQualificationRow[]
  courses: TrainingCourseRow[]
  pendingVerifications: StaffTrainingRecordRow[]
  myRecentRecords: StaffTrainingRecordRow[]
  myPendingCourses: QualCourseEnrollmentRow[]
  pendingPracticalLogs: PracticalTrainingLogRow[]
  pendingMonitoring: ActivityMonitoringRecordRow[]
  activeTrainingPlans: QualTrainingPlanRow[]
  pendingRemedialCases: QualRemedialCaseRow[]
  message?: string
  error?: string
}

export function TrainingPage(handle: Handle<TrainingPageProps>) {
  return () => {
    let {
      csrf,
      role,
      userId,
      myQualifications,
      courses,
      pendingVerifications,
      myRecentRecords,
      myPendingCourses,
      pendingPracticalLogs,
      pendingMonitoring,
      activeTrainingPlans,
      pendingRemedialCases,
      message,
      error,
    } = handle.props
    let canVerify = role === 'int_hr' || role === 'int_training' || role === 'int_compliance' || role === 'int_manager'
    let canManageCourses = role === 'int_hr' || role === 'int_training' || role === 'int_compliance'
    let canPreparePlan = role === 'int_training' || role === 'int_manager' || role === 'int_compliance' || role === 'int_hr'

    let actionablePlans = activeTrainingPlans.filter(
      (p) => (p.status === 'pending_approval' || p.status === 'draft') && p.prepared_by !== userId && p.user_id !== userId,
    )
    let pendingApprovalPlans = activeTrainingPlans.filter((p) => p.status === 'pending_approval')
    let actionableMonitoring = pendingMonitoring.filter(
      (m) => (m.review_status ?? 'submitted') === 'submitted' && m.monitor_user_id !== userId && m.monitored_user_id !== userId,
    )
    let actionableRemedials = pendingRemedialCases.filter(
      (rc) => rc.status === 'reinstatement_proposed' && rc.reinstatement_proposed_by !== userId && rc.user_id !== userId,
    )

    return (
      <Document title="Qualifications & Theoretical Training | MMS">
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">Qualifications &amp; Training</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>Qualifications &amp; Training Action Inbox</h1>
              <p mix={heroSubtitleStyle}>
                Act on pending four-eyes approvals, verifications, and sign-offs, and track your own RO Code qualifications and training.
              </p>
            </div>
            <div mix={actionGroupStyle}>
              <a href={routes.training.dossier.href({ userId })} mix={secondaryLinkButtonStyle}>
                My RO Code Dossier
              </a>
              {canManageCourses ? (
                <a href={routes.admin.qualifications.index.href()} mix={secondaryLinkButtonStyle}>
                  Qualifications Administration &rarr;
                </a>
              ) : null}
            </div>
          </header>

          <TrainingWorkflowNav active="inbox" role={role} />

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Four-Eyes Workflow Action Inbox</h2>
              <div mix={actionGroupStyle}>
                {canPreparePlan ? (
                  <a href={routes.training.planNew.href()} mix={primaryLinkButtonStyle}>+ Prepare New Training Plan</a>
                ) : null}
                <a href={routes.training.monitoringIndex.href()} mix={secondaryLinkButtonStyle}>Activity Monitoring</a>
                {canVerify ? (
                  <a href={routes.training.complianceIndex.href()} mix={secondaryLinkButtonStyle}>Suspensions &amp; Remedial</a>
                ) : null}
              </div>
            </div>
            <div mix={walletGridStyle}>
              <div mix={walletCardStyle}>
                <strong>Plans Awaiting 4-Eyes Approval</strong>
                <div mix={metaStyle}>
                  {actionablePlans.length} actionable / {pendingApprovalPlans.length} pending
                </div>
                {pendingApprovalPlans.slice(0, 3).map((p) => (
                  <div key={p.id} mix={metaStyle}>
                    <a href={routes.training.planDetail.href({ planId: p.id })}>{p.title} ({p.staff_name ?? 'Trainee'})</a>
                  </div>
                ))}
              </div>
              {canVerify ? (
                <div mix={walletCardStyle}>
                  <strong>Courses Awaiting 4-Eyes Verification</strong>
                  <div mix={metaStyle}>{pendingVerifications.length} pending</div>
                  <div mix={metaStyle}>
                    <a href="#pending-verifications-heading">Review Queue &rarr;</a>
                  </div>
                </div>
              ) : null}
              <div mix={walletCardStyle}>
                <strong>Monitoring Awaiting 4-Eyes Review</strong>
                <div mix={metaStyle}>{actionableMonitoring.length} actionable</div>
                <div mix={metaStyle}>
                  <a href={routes.training.monitoringIndex.href()}>Open 2-Year Monitoring Queue &rarr;</a>
                </div>
              </div>
              <div mix={walletCardStyle}>
                <strong>Reinstatements Awaiting 4-Eyes Approval</strong>
                <div mix={metaStyle}>{actionableRemedials.length} actionable</div>
                <div mix={metaStyle}>
                  <a href={routes.training.complianceIndex.href()}>Open Suspensions &amp; Remedial &rarr;</a>
                </div>
              </div>
            </div>
          </section>

          {message ? <p role="status" mix={successBannerStyle}>{message}</p> : null}
          {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                Open Training Plans (Draft, Pending Approval &amp; Active) <span mix={countPillStyle}>{activeTrainingPlans.length}</span>
              </h2>
              {canPreparePlan ? (
                <a href={routes.training.planNew.href()} mix={secondaryLinkButtonStyle}>+ New Training Plan</a>
              ) : null}
            </div>
            {activeTrainingPlans.length > 0 ? (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Plan</th>
                      <th mix={tableThStyle}>Surveyor</th>
                      <th mix={tableThStyle}>Modules</th>
                      <th mix={tableThStyle}>Targets Granted</th>
                      <th mix={tableThStyle}>Status</th>
                      <th mix={tableThStyle}>Workflow</th>
                    </tr>
                  </thead>
                  <tbody>
                    {activeTrainingPlans.map((tp) => (
                      <tr key={tp.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>{tp.title} ({tp.plan_kind})</td>
                        <td mix={tableTdStyle}>{tp.staff_name ?? tp.user_id.slice(0, 8)}</td>
                        <td mix={tableTdStyle}>{tp.completed_module_count} / {tp.module_count}</td>
                        <td mix={tableTdStyle}>{tp.granted_count} / {tp.target_count}</td>
                        <td mix={tableTdStyle}>
                          <span mix={tp.status === 'pending_approval' ? badgeToneStyles.warn : badgeToneStyles.info}>{tp.status}</span>
                        </td>
                        <td mix={tableTdStyle}>
                          <a href={routes.training.planDetail.href({ planId: tp.id })}>Open Workflow &rarr;</a>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            ) : (
              <p mix={mutedNoteStyle}>No open training plans awaiting action.</p>
            )}
          </section>

          {canVerify ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 id="pending-verifications-heading" mix={sectionTitleStyle}>
                  Pending Course Verifications (4-Eyes Queue) <span mix={countPillStyle}>{pendingVerifications.length}</span>
                </h2>
              </div>
              {pendingVerifications.length === 0 ? (
                <p mix={mutedNoteStyle}>No submitted training records awaiting verification.</p>
              ) : (
                <div tabIndex={0} role="region" aria-labelledby="pending-verifications-heading" mix={tableRegionStyle}>
                  <table mix={dataTableStyle}>
                    <caption mix={tableCaptionStyle}>Submitted staff training records awaiting four-eyes verification</caption>
                    <thead mix={tableHeadStyle}>
                      <tr>
                        <th scope="col" mix={tableThStyle}>Staff</th>
                        <th scope="col" mix={tableThStyle}>Course</th>
                        <th scope="col" mix={tableThStyle}>Provider &amp; Evidence</th>
                        <th scope="col" mix={tableThStyle}>Completed</th>
                        <th scope="col" mix={tableThStyle}>4-Eyes Verification</th>
                      </tr>
                    </thead>
                    <tbody>
                      {pendingVerifications.map((r) => (
                        <tr key={r.id} mix={tableTrStyle}>
                          <td mix={tableTdBoldStyle}>{r.user_name ?? r.user_id.slice(0, 8)}</td>
                          <td mix={tableTdStyle}>
                            <strong>{r.course_title}</strong>
                            <div mix={metaStyle}><code>{r.course_code}</code> · {r.training_kind} ({r.duration_hours}h)</div>
                          </td>
                          <td mix={tableTdStyle}>
                            <div>{r.provider_name}</div>
                            <div mix={metaStyle}>
                              {r.exam_score !== null ? `Score: ${r.exam_score}%` : 'No exam score'}
                              {r.certificate_ref ? ` · Ref: ${r.certificate_ref}` : ''}
                            </div>
                          </td>
                          <td mix={tableTdStyle}>{r.completed_on}</td>
                          <td mix={tableTdStyle}>
                            <form method="post" action={routes.training.verify.href()} mix={inlineFormStyle}>
                              <input type="hidden" name="_csrf" value={csrf} />
                              <input type="hidden" name="id" value={r.id} />
                              <input name="reason" type="text" required placeholder="Verification reason" mix={compactInputStyle} />
                              <button type="submit" name="decision" value="verified" mix={verifyBtnStyle}>Verify</button>
                              <button type="submit" name="decision" value="rejected" mix={rejectBtnStyle}>Reject</button>
                            </form>
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
            </section>
          ) : null}

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                Pending Practical Logbook Sign-Offs <span mix={countPillStyle}>{pendingPracticalLogs.length}</span>
              </h2>
            </div>
            {pendingPracticalLogs.length === 0 ? (
              <p mix={mutedNoteStyle}>No unsigned practical training logs awaiting mentor sign-off.</p>
            ) : (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Date</th>
                      <th mix={tableThStyle}>Trainee</th>
                      <th mix={tableThStyle}>Qualification</th>
                      <th mix={tableThStyle}>Job / Role</th>
                      <th mix={tableThStyle}>Rating</th>
                      <th mix={tableThStyle}>Mentor Sign-Off</th>
                    </tr>
                  </thead>
                  <tbody>
                    {pendingPracticalLogs.map((pl) => {
                      let canSignOff =
                        pl.trainee_user_id !== userId &&
                        (pl.mentor_user_id === userId || role === 'int_manager' || role === 'int_hr' || role === 'int_training' || role === 'int_compliance')
                      return (
                        <tr key={pl.id} mix={tableTrStyle}>
                          <td mix={tableTdStyle}>{pl.activity_date.slice(0, 10)}</td>
                          <td mix={tableTdBoldStyle}>{pl.trainee_name ?? 'Staff'}</td>
                          <td mix={tableTdStyle}>{pl.qualification_code} — {pl.qualification_name}</td>
                          <td mix={tableTdStyle}>
                            <a href={routes.jobs.detail.href({ id: pl.job_id })}>{pl.job_description ?? 'Job'}</a>
                            {' · '}
                            {pl.role_performed}
                          </td>
                          <td mix={tableTdStyle}>{pl.competency_rating}</td>
                          <td mix={tableTdStyle}>
                            {canSignOff ? (
                              <form method="post" action={routes.training.practicalSignOff.href()} mix={inlineFormStyle}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="id" value={pl.id} />
                                <select name="competency_rating" defaultValue={pl.competency_rating} mix={compactInputStyle}>
                                  <option value="satisfactory">Satisfactory</option>
                                  <option value="needs_improvement">Needs improvement</option>
                                  <option value="unsatisfactory">Unsatisfactory</option>
                                </select>
                                <input name="remarks" type="text" placeholder="Sign-off remarks" mix={compactInputStyle} />
                                <button type="submit" mix={verifyBtnStyle}>Sign Off</button>
                              </form>
                            ) : (
                              <span mix={badgeToneStyles.warn}>Pending ({pl.mentor_name ?? 'Mentor'})</span>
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

          {myPendingCourses.length > 0 ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>
                  My Pending &amp; Overdue Courses <span mix={countPillStyle}>{myPendingCourses.length}</span>
                </h2>
              </div>
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Course</th>
                      <th mix={tableThStyle}>Reason / Module</th>
                      <th mix={tableThStyle}>Due Date</th>
                      <th mix={tableThStyle}>3-Mo Grace Until</th>
                      <th mix={tableThStyle}>Status</th>
                      <th mix={tableThStyle}>Action</th>
                    </tr>
                  </thead>
                  <tbody>
                    {myPendingCourses.map((ce) => (
                      <tr key={ce.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}><code>{ce.course_code}</code> — {ce.course_title}</td>
                        <td mix={tableTdStyle}>{ce.enrollment_reason}{ce.module_code ? ` (${ce.module_code})` : ''}</td>
                        <td mix={tableTdStyle}>{ce.due_date ?? '—'}</td>
                        <td mix={tableTdStyle}>{ce.grace_until ?? '—'}</td>
                        <td mix={tableTdStyle}>
                          <span mix={ce.status === 'overdue' ? badgeToneStyles.danger : badgeToneStyles.warn}>
                            {ce.status}
                          </span>
                        </td>
                        <td mix={tableTdStyle}>
                          {ce.plan_id ? (
                            <a href={routes.training.planDetail.href({ planId: ce.plan_id })}>Open Plan &rarr;</a>
                          ) : (
                            <a href="#log-my-training-heading">Log Completion &darr;</a>
                          )}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </section>
          ) : null}

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                My Active Qualifications <span mix={countPillStyle}>{myQualifications.length}</span>
              </h2>
            </div>
            {myQualifications.length === 0 ? (
              <p mix={mutedNoteStyle}>No active qualifications currently assigned to your account.</p>
            ) : (
              <div mix={walletGridStyle}>
                {myQualifications.map((q) => (
                  <div key={q.qualification_code} mix={walletCardStyle}>
                    <strong>{q.name}</strong>
                    <div mix={metaStyle}><code>{q.qualification_code}</code></div>
                    <div mix={metaStyle}>
                      Valid: {q.valid_from ? q.valid_from.slice(0, 10) : '—'} &rarr; {q.valid_until ? q.valid_until.slice(0, 10) : 'Open'}
                    </div>
                  </div>
                ))}
              </div>
            )}
          </section>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 id="log-my-training-heading" mix={sectionTitleStyle}>Log My Theoretical / Refresher Training</h2>
            </div>
            <p mix={mutedNoteStyle}>
              Submit your own completed theoretical or refresher course for four-eyes verification. To log courses on behalf of a trainee, open their Training Plan (Step 2A).
            </p>
            <form method="post" action={routes.training.submit.href()}>
              <input type="hidden" name="_csrf" value={csrf} />
              <div mix={formGridStyle}>
                <div>
                  <label htmlFor="trn-course" mix={labelStyle}>Training Course *</label>
                  <select id="trn-course" name="course_id" required mix={inputStyle}>
                    <option value="">— Select Course —</option>
                    {courses.map((c) => (
                      <option key={c.id} value={c.id}>
                        [{c.training_kind}] {c.code} — {c.title} ({c.duration_hours}h)
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="trn-provider" mix={labelStyle}>Training Provider *</label>
                  <input id="trn-provider" name="provider_name" type="text" required placeholder="e.g. MMS Maritime Academy" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="trn-instructor" mix={labelStyle}>Instructor (Optional)</label>
                  <input id="trn-instructor" name="instructor_name" type="text" placeholder="Lead instructor name" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="trn-completed" mix={labelStyle}>Completion Date *</label>
                  <input id="trn-completed" name="completed_on" type="date" required mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="trn-hours" mix={labelStyle}>Hours</label>
                  <input id="trn-hours" name="duration_hours" type="number" step="0.5" min="0" placeholder="24" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="trn-score" mix={labelStyle}>Exam Score (%)</label>
                  <input id="trn-score" name="exam_score" type="number" step="0.1" min="0" max="100" placeholder="88" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="trn-cert" mix={labelStyle}>Certificate Ref (Optional)</label>
                  <input id="trn-cert" name="certificate_ref" type="text" placeholder="CERT-2026-001" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="trn-notes" mix={labelStyle}>Notes (Optional)</label>
                  <input id="trn-notes" name="notes" type="text" placeholder="Assessment notes" mix={inputStyle} />
                </div>
              </div>
              <button type="submit" mix={primaryLinkButtonStyle}>Submit Training Record</button>
            </form>
          </section>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 id="my-training-records-heading" mix={sectionTitleStyle}>
                My Recent Training Submissions <span mix={countPillStyle}>{myRecentRecords.length}</span>
              </h2>
              <a href={routes.training.dossier.href({ userId })} mix={secondaryLinkButtonStyle}>
                Full History in Dossier &rarr;
              </a>
            </div>
            {myRecentRecords.length === 0 ? (
              <p mix={mutedNoteStyle}>You have not logged any theoretical or refresher training records yet.</p>
            ) : (
              <div tabIndex={0} role="region" aria-labelledby="my-training-records-heading" mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <caption mix={tableCaptionStyle}>Your recent theoretical and refresher training submissions</caption>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th scope="col" mix={tableThStyle}>Course</th>
                      <th scope="col" mix={tableThStyle}>Provider &amp; Evidence</th>
                      <th scope="col" mix={tableThStyle}>Completed / Valid Until</th>
                      <th scope="col" mix={tableThStyle}>Status</th>
                    </tr>
                  </thead>
                  <tbody>
                    {myRecentRecords.map((r) => {
                      let tone =
                        r.status === 'verified'
                          ? badgeToneStyles.success
                          : r.status === 'rejected'
                            ? badgeToneStyles.danger
                            : badgeToneStyles.warn
                      return (
                        <tr key={r.id} mix={tableTrStyle}>
                          <td mix={tableTdStyle}>
                            <strong>{r.course_title}</strong>
                            <div mix={metaStyle}><code>{r.course_code}</code> · {r.training_kind} ({r.duration_hours}h)</div>
                          </td>
                          <td mix={tableTdStyle}>
                            <div>{r.provider_name}</div>
                            <div mix={metaStyle}>
                              {r.exam_score !== null ? `Score: ${r.exam_score}%` : 'No exam score'}
                              {r.certificate_ref ? ` · Ref: ${r.certificate_ref}` : ''}
                            </div>
                          </td>
                          <td mix={tableTdStyle}>
                            {r.completed_on} &rarr; {r.valid_until ?? 'Open'}
                          </td>
                          <td mix={tableTdStyle}>
                            <div><span mix={tone}>{r.status}</span></div>
                            {r.verified_by_name ? (
                              <div mix={metaStyle}>By {r.verified_by_name}: {r.verify_reason}</div>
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
        </main>
      </Document>
    )
  }
}
