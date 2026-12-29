import { formatDate as formatDateShort } from '../../../lib/format/date.ts'
import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  QualCourseEnrollmentRow,
  QualRemedialCaseRow,
  StaffQualificationRow,
  TrainingCourseRow,
  UserDirectoryRow,
} from '@mms/pgrst-client'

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
  secondaryLinkButtonStyle,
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

const proposeBtnStyle = css({
  ...btnBase,
  backgroundColor: 'var(--warn-bg)',
  color: 'var(--warn-ink)',
  borderColor: 'var(--warn-line)',
})

const fourEyesNoteStyle = css({
  fontSize: '0.8rem',
  color: 'var(--muted)',
  fontStyle: 'italic',
})

export interface ComplianceWorkflowPageProps {
  csrf: string
  role: string
  userId: string
  remedialCases: QualRemedialCaseRow[]
  staffQualifications: StaffQualificationRow[]
  staffDirectory: UserDirectoryRow[]
  courses: TrainingCourseRow[]
  courseEnrollments?: QualCourseEnrollmentRow[]
  message?: string
  error?: string
}

function caseStatusBadge(status: string) {
  if (status === 'closed_reinstated' || status === 'closed') return badgeToneStyles.success
  if (status === 'reinstatement_proposed') return badgeToneStyles.info
  if (status === 'ready_for_reinstatement') return badgeToneStyles.warn
  return badgeToneStyles.danger
}

function qualStatusBadge(status: string) {
  if (status === 'active') return badgeToneStyles.success
  if (status === 'suspended') return badgeToneStyles.warn
  return badgeToneStyles.danger
}



export function ComplianceWorkflowPage(handle: Handle<ComplianceWorkflowPageProps>) {
  return () => {
    let { csrf, role, userId, remedialCases, staffQualifications, staffDirectory, courses, courseEnrollments = [], message, error } =
      handle.props
    let canManageRemedial = ['int_training', 'int_compliance', 'int_manager', 'int_hr'].includes(role)
    let canDirectSuspend = role === 'int_hr' || role === 'int_compliance'
    let actionableQualifications = staffQualifications.filter((q) => q.status === 'active' || q.status === 'suspended')

    return (
      <Document title="Qualification Suspensions, Remedial & Four-Eyes Reinstatement">
        <div mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a> /{' '}
            <a href={routes.training.index.href()}>Training Operations</a> /{' '}
            <span>Suspensions &amp; Reinstatement</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <h1 mix={heroTitleStyle}>Qualification Suspension, Remedial &amp; Four-Eyes Reinstatement</h1>
            <p mix={heroSubtitleStyle}>
              Immediately suspend affected qualification cells or scope authorizations upon PSC detention,
              unsatisfactory monitoring, or audit findings, track remedial requirements, and complete independent
              four-eyes reinstatement.
            </p>
          </header>

          <TrainingWorkflowNav active="compliance" role={role} />

          {message ? <div mix={successBannerStyle}>{message}</div> : null}
          {error ? <div mix={alertBannerStyle}>{error}</div> : null}

          {canManageRemedial ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>Step 1 — Open Suspension / Remedial Case</h2>
              </div>
              <form method="post" action={routes.training.remedialOpen.href()}>
                <input type="hidden" name="_csrf" value={csrf} />
                <div mix={formGridStyle}>
                  <div>
                    <label for="rem-user" mix={labelStyle}>Surveyor / Auditor</label>
                    <select id="rem-user" name="user_id" required mix={inputStyle}>
                      <option value="">Select staff member...</option>
                      {staffDirectory.map((u) => (
                        <option key={u.id} value={u.id}>{u.display_name}</option>
                      ))}
                    </select>
                  </div>
                  <div>
                    <label for="rem-source" mix={labelStyle}>Trigger Source</label>
                    <select id="rem-source" name="source_type" mix={inputStyle}>
                      <option value="monitoring_unsatisfactory">Unsatisfactory Activity Monitoring</option>
                      <option value="psc_detention">PSC Detention / RO-Related Deficiency</option>
                      <option value="unqualified_survey">Unqualified Survey / Technical Defect</option>
                      <option value="internal_audit">Internal Quality Audit Non-Conformity</option>
                      <option value="flag_feedback">Flag State Administration Feedback</option>
                    </select>
                  </div>
                  <div>
                    <label for="rem-rows" mix={labelStyle}>Affected Matrix Row Codes (comma-separated, blank = all)</label>
                    <input id="rem-rows" name="affected_row_codes" type="text" placeholder="e.g. BULK, SOLAS_SE" mix={inputStyle} />
                  </div>
                  <div>
                    <label for="rem-suspend" mix={labelStyle}>Immediate Suspension Hold?</label>
                    <select id="rem-suspend" name="suspend_immediately" mix={inputStyle}>
                      <option value="true">Yes — Suspend affected matrix cells immediately</option>
                      <option value="false">No — Remediation without suspension</option>
                    </select>
                  </div>
                  <div>
                    <label for="rem-course" mix={labelStyle}>Mandatory Remedial Course (optional)</label>
                    <select id="rem-course" name="remedial_course_code" mix={inputStyle}>
                      <option value="">None / Supervised survey only</option>
                      {courses.map((c) => (
                        <option key={c.id} value={c.code}>{c.code} — {c.title}</option>
                      ))}
                    </select>
                  </div>
                  <div>
                    <label for="rem-probation" mix={labelStyle}>Post-Reinstatement Probation Monitoring (Months)</label>
                    <input id="rem-probation" name="probation_months" type="number" min="1" max="24" value="6" mix={inputStyle} />
                  </div>
                  <div>
                    <label for="rem-reason" mix={labelStyle}>Case Reason / Evidence Reference</label>
                    <input id="rem-reason" name="reason" type="text" required placeholder="Describe non-conformity or detention reference..." mix={inputStyle} />
                  </div>
                </div>
                <button type="submit" mix={primaryLinkButtonStyle}>Open Suspension &amp; Remedial Case</button>
              </form>
            </section>
          ) : null}

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Step 2 &amp; 3 — Remedial Cases &amp; Four-Eyes Reinstatement</h2>
              <span mix={countPillStyle}>{remedialCases.length} case(s)</span>
            </div>
            <p mix={mutedNoteStyle}>
              Once remedial requirements are satisfied, Officer 1 proposes reinstatement (<code>reinstatement_proposed</code>),
              and a second independent Officer 2 approves reinstatement (<code>closed_reinstated</code>), restoring suspended
              matrix cells with shortened probation monitoring.
            </p>

            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th mix={tableThStyle}>Surveyor</th>
                    <th mix={tableThStyle}>Source &amp; Affected Rows</th>
                    <th mix={tableThStyle}>Requirements</th>
                    <th mix={tableThStyle}>Status &amp; 4-Eyes Trail</th>
                    <th mix={tableThStyle}>Reinstatement Action</th>
                  </tr>
                </thead>
                <tbody>
                  {remedialCases.map((rc) => {
                    let isClosed = rc.status === 'closed_reinstated' || rc.status === 'closed' || rc.status === 'closed_revoked'
                    let canPropose =
                      !isClosed &&
                      rc.status !== 'reinstatement_proposed' &&
                      canManageRemedial &&
                      rc.user_id !== userId
                    let canApproveReinstatement =
                      rc.status === 'reinstatement_proposed' &&
                      canManageRemedial &&
                      rc.user_id !== userId &&
                      rc.reinstatement_proposed_by !== userId

                    return (
                      <tr key={rc.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>{rc.staff_name ?? rc.user_id}</td>
                        <td mix={tableTdStyle}>
                          <div><strong>{rc.source_type}</strong></div>
                          <div mix={mutedNoteStyle}>
                            Rows: {rc.affected_row_codes.length > 0 ? rc.affected_row_codes.join(', ') : 'All'} &bull; {rc.reason}
                          </div>
                        </td>
                        <td mix={tableTdStyle}>
                          {rc.completed_requirements} / {rc.total_requirements} completed
                        </td>
                        <td mix={tableTdStyle}>
                          <div>
                            <span mix={caseStatusBadge(rc.status)}>{rc.status}</span>
                          </div>
                          {rc.reinstatement_proposed_by_name ? (
                            <div mix={mutedNoteStyle}>Proposed by: {rc.reinstatement_proposed_by_name}</div>
                          ) : null}
                          {rc.closed_by_name ? (
                            <div mix={mutedNoteStyle}>Approved/Closed by: {rc.closed_by_name}</div>
                          ) : null}
                        </td>
                        <td mix={tableTdStyle}>
                          {isClosed ? (
                            <span mix={fourEyesNoteStyle}>{rc.closure_notes ?? 'Closed'}</span>
                          ) : rc.status === 'reinstatement_proposed' ? (
                            canApproveReinstatement ? (
                              <form method="post" action={routes.training.remedialReinstate.href()} mix={inlineFormStyle}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="case_id" value={rc.id} />
                                <input name="closure_notes" type="text" required placeholder="Independent reinstatement approval" mix={compactInputStyle} />
                                <button type="submit" mix={approveBtnStyle}>Approve Reinstatement (4-Eyes)</button>
                              </form>
                            ) : (
                              <span mix={fourEyesNoteStyle}>
                                Proposed by {rc.reinstatement_proposed_by_name ?? 'officer'} — awaiting independent 4-eyes approver
                              </span>
                            )
                          ) : canPropose ? (
                            <form method="post" action={routes.training.remedialProposeReinstatement.href()} mix={inlineFormStyle}>
                              <input type="hidden" name="_csrf" value={csrf} />
                              <input type="hidden" name="case_id" value={rc.id} />
                              <input name="proposal_notes" type="text" required placeholder="Remedial evidence verified" mix={compactInputStyle} />
                              <button type="submit" mix={proposeBtnStyle}>Propose Reinstatement</button>
                            </form>
                          ) : (
                            <span mix={fourEyesNoteStyle}>In remediation</span>
                          )}
                        </td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          </section>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Direct Qualification Suspensions &amp; Reinstatements</h2>
              <span mix={countPillStyle}>{actionableQualifications.length} active / suspended</span>
            </div>
            <p mix={mutedNoteStyle}>
              Suspend or reinstate individual staff scope qualifications operationally with a mandatory audit reason.
              Permanent revocation and initial qualification registry setup remain under Administration.
            </p>
            {actionableQualifications.length === 0 ? (
              <p mix={mutedNoteStyle}>No active or suspended staff qualifications recorded.</p>
            ) : (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Staff</th>
                      <th mix={tableThStyle}>Qualification</th>
                      <th mix={tableThStyle}>Status</th>
                      <th mix={tableThStyle}>Validity</th>
                      <th mix={tableThStyle}>Operational Action</th>
                    </tr>
                  </thead>
                  <tbody>
                    {actionableQualifications.map((sq) => {
                      let canAct = canDirectSuspend && sq.user_id !== userId
                      return (
                        <tr key={sq.id} mix={tableTrStyle}>
                          <td mix={tableTdBoldStyle}>{sq.user_name ?? sq.user_id.slice(0, 8)}</td>
                          <td mix={tableTdStyle}>
                            <strong>{sq.qualification_name}</strong>
                            <div mix={mutedNoteStyle}>
                              <code>{sq.qualification_code}</code>
                              {sq.flag_codes.length > 0 ? ` · Flags: ${sq.flag_codes.join(', ')}` : ''}
                            </div>
                          </td>
                          <td mix={tableTdStyle}>
                            <span mix={qualStatusBadge(sq.status)}>{sq.status}</span>
                            {sq.suspend_reason ? (
                              <div mix={mutedNoteStyle}>Suspended: {sq.suspend_reason}</div>
                            ) : null}
                          </td>
                          <td mix={tableTdStyle}>
                            {formatDateShort(sq.valid_from)} &rarr; {formatDateShort(sq.valid_until)}
                          </td>
                          <td mix={tableTdStyle}>
                            {canAct ? (
                              sq.status === 'active' ? (
                                <form method="post" action={routes.training.qualificationSuspend.href()} mix={inlineFormStyle}>
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <input type="hidden" name="id" value={sq.id} />
                                  <input name="reason" type="text" required placeholder="Suspend reason" mix={compactInputStyle} />
                                  <button type="submit" mix={proposeBtnStyle}>Suspend</button>
                                </form>
                              ) : (
                                <form method="post" action={routes.training.qualificationReinstate.href()} mix={inlineFormStyle}>
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <input type="hidden" name="id" value={sq.id} />
                                  <input name="reason" type="text" required placeholder="Reinstate reason" mix={compactInputStyle} />
                                  <button type="submit" mix={approveBtnStyle}>Reinstate</button>
                                </form>
                              )
                            ) : (
                              <span mix={fourEyesNoteStyle}>
                                {sq.user_id === userId ? 'Self (SoD)' : 'Compliance / HR authority required'}
                              </span>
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

          {(['int_hr', 'int_training', 'int_compliance'].includes(role)) ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>Mandatory Refresher Enrollment &amp; Compliance Sweep</h2>
                <span mix={countPillStyle}>{courseEnrollments.length} enrollments</span>
              </div>
              <p mix={mutedNoteStyle}>
                Assign mandatory refresher or regulatory update courses (with 3-month grace period), or run the automated compliance sweep to suspend overdue qualifications.
              </p>
              {(role === 'int_training' || role === 'int_compliance') ? (
                <div style="margin-bottom: 1rem;">
                  <form method="post" action={routes.admin.qualifications.complianceSweep.href()}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="return_to" value="compliance" />
                    <button type="submit" mix={primaryLinkButtonStyle}>
                      Run Automated Compliance Sweep (2-Yr Monitoring / 3-Mo Grace)
                    </button>
                  </form>
                </div>
              ) : null}
              <form method="post" action={routes.admin.qualifications.batchEnroll.href()}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="return_to" value="compliance" />
                <div mix={formGridStyle}>
                  <div>
                    <label for="be-course" mix={labelStyle}>Mandatory Course *</label>
                    <select id="be-course" name="course_code" required mix={inputStyle}>
                      <option value="">Select course…</option>
                      {courses.map((c) => (
                        <option key={c.code} value={c.code}>{c.code} — {c.title}</option>
                      ))}
                    </select>
                  </div>
                  <div>
                    <label for="be-reason" mix={labelStyle}>Enrollment Reason *</label>
                    <select id="be-reason" name="enrollment_reason" mix={inputStyle}>
                      <option value="refresher">Mandatory Refresher</option>
                      <option value="regulatory_update">Regulatory Update (IMO/IACS)</option>
                      <option value="remedial">Remedial Requirement</option>
                    </select>
                  </div>
                  <div>
                    <label for="be-rows" mix={labelStyle}>Affected Matrix Row Codes (comma-separated)</label>
                    <input id="be-rows" name="affected_row_codes" type="text" placeholder="e.g. IOPP, SC, SE" mix={inputStyle} />
                  </div>
                  <div>
                    <label for="be-due" mix={labelStyle}>Due Date *</label>
                    <input id="be-due" name="due_date" type="date" required mix={inputStyle} />
                  </div>
                  <div>
                    <label for="be-user" mix={labelStyle}>Specific Surveyor (blank = all active holders)</label>
                    <select id="be-user" name="user_id" mix={inputStyle}>
                      <option value="">All active holders of affected rows</option>
                      {staffDirectory.map((u) => (
                        <option key={u.id} value={u.id}>{u.display_name}</option>
                      ))}
                    </select>
                  </div>
                </div>
                <button type="submit" mix={secondaryLinkButtonStyle}>Assign Mandatory Course Enrollment</button>
              </form>
            </section>
          ) : null}
        </div>
      </Document>
    )
  }
}
