import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  ActivityMonitoringRecordRow,
  MyQualificationRow,
  PracticalTrainingLogRow,
  StaffTrainingRecordRow,
  TrainingCourseRow,
  UserDirectoryRow,
} from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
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
  message?: string
  error?: string
}

export function TrainingPage(handle: Handle<TrainingPageProps>) {
  return () => {
    let { csrf, role, userId, myQualifications, courses, records, practicalLogs, monitoringRecords, staffDirectory, message, error } = handle.props
    let canVerify = role === 'int_hr' || role === 'int_compliance' || role === 'int_manager'
    let canManageCourses = role === 'int_hr' || role === 'int_compliance'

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

          {canManageCourses ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>
                  Training Course Catalog <span mix={countPillStyle}>{courses.length}</span>
                </h2>
              </div>
              <form method="post" action={routes.training.courseUpsert.href()}>
                <input type="hidden" name="_csrf" value={csrf} />
                <div mix={formGridStyle}>
                  <div>
                    <label htmlFor="course-code" mix={labelStyle}>Course Code *</label>
                    <input id="course-code" name="code" type="text" required placeholder="e.g. TRN-IGF-FUEL" mix={inputStyle} />
                  </div>
                  <div>
                    <label htmlFor="course-title" mix={labelStyle}>Course Title *</label>
                    <input id="course-title" name="title" type="text" required placeholder="IGF Code & Dual-Fuel Safety" mix={inputStyle} />
                  </div>
                  <div>
                    <label htmlFor="course-kind" mix={labelStyle}>Training Kind *</label>
                    <select id="course-kind" name="training_kind" required mix={inputStyle}>
                      <option value="theoretical">Theoretical</option>
                      <option value="refresher">Refresher</option>
                      <option value="flag_briefing">Flag Briefing</option>
                      <option value="regulatory_update">Regulatory Update</option>
                    </select>
                  </div>
                  <div>
                    <label htmlFor="course-mode" mix={labelStyle}>Delivery Mode</label>
                    <select id="course-mode" name="delivery_mode" mix={inputStyle}>
                      <option value="classroom">Classroom</option>
                      <option value="elearning">E-Learning</option>
                      <option value="external">External</option>
                      <option value="blended">Blended</option>
                    </select>
                  </div>
                  <div>
                    <label htmlFor="course-hours" mix={labelStyle}>Duration (Hours)</label>
                    <input id="course-hours" name="duration_hours" type="number" step="0.5" min="0" defaultValue="16" mix={inputStyle} />
                  </div>
                  <div>
                    <label htmlFor="course-pass" mix={labelStyle}>Passing Score (%)</label>
                    <input id="course-pass" name="passing_score" type="number" step="1" min="0" max="100" defaultValue="80" mix={inputStyle} />
                  </div>
                  <div>
                    <label htmlFor="course-validity" mix={labelStyle}>Validity (Months)</label>
                    <input id="course-validity" name="validity_months" type="number" min="1" defaultValue="36" mix={inputStyle} />
                  </div>
                  <div>
                    <label htmlFor="course-desc" mix={labelStyle}>Description</label>
                    <input id="course-desc" name="description" type="text" placeholder="Syllabus summary" mix={inputStyle} />
                  </div>
                </div>
                <button type="submit" mix={primaryLinkButtonStyle}>Save Training Course</button>
              </form>
            </section>
          ) : null}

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
                        (pl.mentor_user_id === userId || role === 'int_manager' || role === 'int_hr' || role === 'int_compliance')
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

        </main>
      </Document>
    )
  }
}
