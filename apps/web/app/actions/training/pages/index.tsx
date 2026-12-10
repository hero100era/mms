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
  UserDirectoryRow,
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
  gridTemplateColumns: 'repeat(auto-fit, minmax(16rem, 1fr))',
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
  records: StaffTrainingRecordRow[]
  practicalLogs: PracticalTrainingLogRow[]
  monitoringRecords: ActivityMonitoringRecordRow[]
  staffDirectory: UserDirectoryRow[]
  trainingPlans?: QualTrainingPlanRow[]
  courseEnrollments?: QualCourseEnrollmentRow[]
  remedialCases?: QualRemedialCaseRow[]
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
      records,
      practicalLogs,
      monitoringRecords,
      staffDirectory,
      trainingPlans = [],
      courseEnrollments = [],
      remedialCases = [],
      message,
      error,
    } = handle.props
    let canVerify = role === 'int_hr' || role === 'int_training' || role === 'int_compliance' || role === 'int_manager'
    let canManageCourses = role === 'int_hr' || role === 'int_training' || role === 'int_compliance'
    let canPreparePlan = role === 'int_training' || role === 'int_manager' || role === 'int_compliance' || role === 'int_hr'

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
              <h1 mix={heroTitleStyle}>Qualifications &amp; Theoretical Training</h1>
              <p mix={heroSubtitleStyle}>
                Track your active RO Code qualifications, log theoretical and regulatory refresher courses, and verify team training records.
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
                  {trainingPlans.filter((p) => (p.status === 'pending_approval' || p.status === 'draft') && p.prepared_by !== userId && p.user_id !== userId).length} actionable / {trainingPlans.filter((p) => p.status === 'pending_approval').length} pending
                </div>
                {trainingPlans.filter((p) => p.status === 'pending_approval').slice(0, 3).map((p) => (
                  <div key={p.id} mix={metaStyle}>
                    <a href={routes.training.planDetail.href({ planId: p.id })}>{p.title} ({p.staff_name ?? 'Trainee'})</a>
                  </div>
                ))}
              </div>
              <div mix={walletCardStyle}>
                <strong>Monitoring Awaiting 4-Eyes Review</strong>
                <div mix={metaStyle}>
                  {monitoringRecords.filter((m) => (m.review_status ?? 'submitted') === 'submitted' && m.monitor_user_id !== userId && m.monitored_user_id !== userId).length} actionable
                </div>
                <div mix={metaStyle}>
                  <a href={routes.training.monitoringIndex.href()}>Open 2-Year Monitoring Queue &rarr;</a>
                </div>
              </div>
              <div mix={walletCardStyle}>
                <strong>Reinstatements Awaiting 4-Eyes Approval</strong>
                <div mix={metaStyle}>
                  {remedialCases.filter((rc) => rc.status === 'reinstatement_proposed' && rc.reinstatement_proposed_by !== userId && rc.user_id !== userId).length} actionable
                </div>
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
              <h2 mix={sectionTitleStyle}>Log Theoretical / Refresher Training</h2>
            </div>
            <form method="post" action={routes.training.submit.href()}>
              <input type="hidden" name="_csrf" value={csrf} />
              <div mix={formGridStyle}>
                {canVerify && staffDirectory.length > 0 ? (
                  <div>
                    <label htmlFor="trn-user" mix={labelStyle}>Staff Member (Defaults to Self)</label>
                    <select id="trn-user" name="user_id" mix={inputStyle}>
                      <option value="">Myself</option>
                      {staffDirectory.map((u) => (
                        <option key={u.id} value={u.id}>
                          {u.display_name} ({u.email})
                        </option>
                      ))}
                    </select>
                  </div>
                ) : null}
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
              <h2 id="training-records-heading" mix={sectionTitleStyle}>
                Theoretical Training Records <span mix={countPillStyle}>{records.length}</span>
              </h2>
            </div>
            {records.length === 0 ? (
              <p mix={mutedNoteStyle}>No theoretical training records logged yet.</p>
            ) : (
              <div tabIndex={0} role="region" aria-labelledby="training-records-heading" mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <caption mix={tableCaptionStyle}>Staff theoretical and refresher training records</caption>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th scope="col" mix={tableThStyle}>Staff</th>
                      <th scope="col" mix={tableThStyle}>Course</th>
                      <th scope="col" mix={tableThStyle}>Provider &amp; Score</th>
                      <th scope="col" mix={tableThStyle}>Completed / Valid Until</th>
                      <th scope="col" mix={tableThStyle}>Status &amp; Verification</th>
                    </tr>
                  </thead>
                  <tbody>
                    {records.map((r) => {
                      let tone =
                        r.status === 'verified'
                          ? badgeToneStyles.success
                          : r.status === 'rejected'
                            ? badgeToneStyles.danger
                            : badgeToneStyles.warn
                      let showVerifyControls = canVerify && r.status === 'submitted' && r.user_id !== userId
                      return (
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
                          <td mix={tableTdStyle}>
                            {r.completed_on} &rarr; {r.valid_until ?? 'Open'}
                          </td>
                          <td mix={tableTdStyle}>
                            <div><span mix={tone}>{r.status}</span></div>
                            {r.verified_by_name ? (
                              <div mix={metaStyle}>By {r.verified_by_name}: {r.verify_reason}</div>
                            ) : null}
                            {showVerifyControls ? (
                              <form method="post" action={routes.training.verify.href()} mix={inlineFormStyle}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="id" value={r.id} />
                                <input name="reason" type="text" required placeholder="Verification reason" mix={compactInputStyle} />
                                <button type="submit" name="decision" value="verified" mix={verifyBtnStyle}>Verify</button>
                                <button type="submit" name="decision" value="rejected" mix={rejectBtnStyle}>Reject</button>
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
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                Supervised Practical Training Logbook <span mix={countPillStyle}>{practicalLogs.length}</span>
              </h2>
            </div>
            {practicalLogs.length === 0 ? (
              <p mix={mutedNoteStyle}>No supervised practical training entries recorded yet. Log practical training directly from any Survey Job page.</p>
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
                    {practicalLogs.map((pl) => {
                      let canSignOff =
                        !pl.signed_off_at &&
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
                            {pl.signed_off_at ? (
                              <span mix={badgeToneStyles.success}>
                                Signed by {pl.signed_off_by_name ?? pl.mentor_name ?? 'Mentor'}
                              </span>
                            ) : canSignOff ? (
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

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                Witnessed Activity Monitoring <span mix={countPillStyle}>{monitoringRecords.length}</span>
              </h2>
            </div>
            {monitoringRecords.length === 0 ? (
              <p mix={mutedNoteStyle}>No witnessed activity monitoring records on file.</p>
            ) : (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Date</th>
                      <th mix={tableThStyle}>Monitored Staff</th>
                      <th mix={tableThStyle}>Kind</th>
                      <th mix={tableThStyle}>Outcome</th>
                      <th mix={tableThStyle}>Next Due</th>
                      <th mix={tableThStyle}>Monitor &amp; Summary</th>
                    </tr>
                  </thead>
                  <tbody>
                    {monitoringRecords.map((mr) => (
                      <tr key={mr.id} mix={tableTrStyle}>
                        <td mix={tableTdStyle}>{mr.monitoring_date.slice(0, 10)}</td>
                        <td mix={tableTdBoldStyle}>{mr.monitored_user_name ?? 'Staff'}</td>
                        <td mix={tableTdStyle}>{mr.monitoring_kind}</td>
                        <td mix={tableTdStyle}>
                          <span mix={mr.outcome === 'unsatisfactory' ? badgeToneStyles.danger : badgeToneStyles.success}>
                            {mr.outcome}
                          </span>
                        </td>
                        <td mix={tableTdStyle}>{mr.next_monitoring_due.slice(0, 10)}</td>
                        <td mix={tableTdStyle}>
                          {mr.monitor_user_name ?? 'Monitor'}: {mr.findings_summary}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                Training Plans (RO Code Appendix 2) <span mix={countPillStyle}>{trainingPlans.length}</span>
              </h2>
              {canPreparePlan ? (
                <a href={routes.training.planNew.href()} mix={secondaryLinkButtonStyle}>+ New Training Plan</a>
              ) : null}
            </div>
            {trainingPlans.length > 0 ? (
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
                    {trainingPlans.map((tp) => (
                      <tr key={tp.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>{tp.title} ({tp.plan_kind})</td>
                        <td mix={tableTdStyle}>{tp.staff_name ?? tp.user_id.slice(0, 8)}</td>
                        <td mix={tableTdStyle}>{tp.completed_module_count} / {tp.module_count}</td>
                        <td mix={tableTdStyle}>{tp.granted_count} / {tp.target_count}</td>
                        <td mix={tableTdStyle}>
                          <span mix={tp.status === 'completed' ? badgeToneStyles.success : badgeToneStyles.info}>{tp.status}</span>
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
              <p mix={mutedNoteStyle}>No training plans assigned yet.</p>
            )}
          </section>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                Mandatory Course Enrollments <span mix={countPillStyle}>{courseEnrollments.length}</span>
              </h2>
            </div>
            {courseEnrollments.length === 0 ? (
              <p mix={mutedNoteStyle}>No mandatory course enrollments assigned.</p>
            ) : (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Staff</th>
                      <th mix={tableThStyle}>Course</th>
                      <th mix={tableThStyle}>Reason / Module</th>
                      <th mix={tableThStyle}>Due Date</th>
                      <th mix={tableThStyle}>3-Mo Grace Until</th>
                      <th mix={tableThStyle}>Status</th>
                    </tr>
                  </thead>
                  <tbody>
                    {courseEnrollments.map((ce) => (
                      <tr key={ce.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>{ce.staff_name ?? 'Staff'}</td>
                        <td mix={tableTdStyle}>{ce.course_code} — {ce.course_title}</td>
                        <td mix={tableTdStyle}>{ce.enrollment_reason}{ce.module_code ? ` (${ce.module_code})` : ''}</td>
                        <td mix={tableTdStyle}>{ce.due_date ?? '—'}</td>
                        <td mix={tableTdStyle}>{ce.grace_until ?? '—'}</td>
                        <td mix={tableTdStyle}>
                          <span mix={ce.status === 'completed' ? badgeToneStyles.success : ce.status === 'overdue' ? badgeToneStyles.danger : badgeToneStyles.warn}>
                            {ce.status}
                          </span>
                        </td>
                      </tr>
                    ))}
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
