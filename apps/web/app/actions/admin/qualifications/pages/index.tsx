import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  FlagAuthorizationRow,
  QualCourseEnrollmentRow,
  QualRemedialCaseRow,
  QualificationRow,
  TrainingCourseRow,
  StaffMatrixPayload,
  StaffQualificationReadiness,
  StaffQualificationRow,
  UserDirectoryRow,
} from '@mms/pgrst-client'

import { AdminShell } from '../../components/admin-shell.tsx'
import { QualificationMatrixGrid } from '../components/matrix-grid.tsx'
import { TrainingWorkflowNav } from '../../../../components/training-workflow-nav.tsx'
import { routes } from '../../../../routes.ts'
import {
  actionGroupStyle,
  alertBannerStyle,
  badgeToneStyles,
  countPillStyle,
  dataTableStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  mutedNoteStyle,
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
} from '../../../theme.ts'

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
  marginBottom: '0.35rem',
})
const compactInputStyle = css({
  padding: '0.3rem 0.5rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.82rem',
  minWidth: '9rem',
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
const warnBtnStyle = css({ ...compactBtnBase, backgroundColor: 'var(--warn-bg)', color: 'var(--warn-ink)', borderColor: 'var(--warn-line)' })
const successBtnStyle = css({ ...compactBtnBase, backgroundColor: 'var(--success-bg)', color: 'var(--success-ink)', borderColor: 'var(--success-line)' })
const dangerBtnStyle = css({ ...compactBtnBase, backgroundColor: 'var(--danger-bg)', color: 'var(--danger-ink)', borderColor: 'var(--danger-line)' })
const scopeMetaStyle = css({ fontSize: '0.8rem', color: 'var(--muted)' })

export interface AdminQualificationsPageProps {
  csrf: string
  role: string
  userId: string
  staffQualifications: StaffQualificationRow[]
  flagAuthorizations: FlagAuthorizationRow[]
  catalog: QualificationRow[]
  staffDirectory: UserDirectoryRow[]
  readiness?: StaffQualificationReadiness
  staffMatrix?: StaffMatrixPayload
  remedialCases?: QualRemedialCaseRow[]
  courseEnrollments?: QualCourseEnrollmentRow[]
  trainingCourses?: TrainingCourseRow[]
  message?: string
  error?: string
}

function formatDateShort(iso: string | null): string {
  if (!iso) return 'Open'
  return iso.slice(0, 10)
}

function isExpiringWithinDays(validUntil: string | null, days: number): boolean {
  if (!validUntil) return false
  let ms = new Date(validUntil).getTime() - Date.now()
  return ms > 0 && ms <= days * 86_400_000
}

export function AdminQualificationsPage(handle: Handle<AdminQualificationsPageProps>) {
  return () => {
    let { csrf, role, userId, staffQualifications, flagAuthorizations, catalog, staffDirectory, readiness, staffMatrix, remedialCases = [], courseEnrollments = [], trainingCourses = [], message, error } = handle.props
    let expiringSoon = staffQualifications.filter(
      (q) => q.is_currently_valid && isExpiringWithinDays(q.valid_until, 60),
    )

    return (
      <AdminShell
        title="Staff Qualifications Administration | MMS"
        role={role}
        activeKey="qualifications"
        breadcrumbs={[{ label: 'Qualifications Administration' }]}
      >

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>Staff Qualifications &amp; Authorizations</h1>
              <p mix={heroSubtitleStyle}>
                RO Code Part 2 §3 &amp; ADR-0030 competence governance — grant, suspend, reinstate, or revoke scope-specific qualifications with four-eyes audit trails.
              </p>
            </div>
            <div mix={actionGroupStyle}>
              <form method="post" action={routes.admin.qualifications.reminders.href()} mix={inlineFormStyle}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="within_days" value="60" />
                <button type="submit" mix={secondaryLinkButtonStyle}>Run 60-Day Expiry Reminders</button>
              </form>
              <a href={routes.training.index.href()} mix={secondaryLinkButtonStyle}>Training &amp; Courses &rarr;</a>
            </div>
          </header>

          <TrainingWorkflowNav active="matrix" role={role} />

          {message ? <p role="status" mix={successBannerStyle}>{message}</p> : null}
          {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

          {expiringSoon.length > 0 ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>
                  Expiring Within 60 Days <span mix={countPillStyle}>{expiringSoon.length}</span>
                </h2>
              </div>
              <p mix={mutedNoteStyle}>
                {expiringSoon.map((q) => `${q.user_name ?? q.user_id} — ${q.qualification_code} (${formatDateShort(q.valid_until)})`).join(' · ')}
              </p>
            </section>
          ) : null}

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Grant Staff Qualification</h2>
            </div>
            <form method="post" action={routes.admin.qualifications.grant.href()}>
              <input type="hidden" name="_csrf" value={csrf} />
              <div mix={formGridStyle}>
                <div>
                  <label htmlFor="grant-user" mix={labelStyle}>Staff Member *</label>
                  <select id="grant-user" name="user_id" required mix={inputStyle}>
                    <option value="">— Select Staff —</option>
                    {staffDirectory
                      .filter((u) => u.id !== userId)
                      .map((u) => (
                        <option key={u.id} value={u.id}>
                          {u.display_name} ({u.email})
                        </option>
                      ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="grant-qual" mix={labelStyle}>Qualification / Scope *</label>
                  <select id="grant-qual" name="qualification_code" required mix={inputStyle}>
                    <option value="">— Select Qualification —</option>
                    {catalog.map((q) => (
                      <option key={q.code} value={q.code}>
                        [{q.category}] {q.name} ({q.code}){q.is_statutory ? ' · Statutory' : ''}
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="grant-valid-from" mix={labelStyle}>Valid From</label>
                  <input id="grant-valid-from" name="valid_from" type="date" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="grant-valid-until" mix={labelStyle}>Valid Until (Optional)</label>
                  <input id="grant-valid-until" name="valid_until" type="date" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="grant-vessel-types" mix={labelStyle}>Vessel Type Codes (Optional)</label>
                  <input id="grant-vessel-types" name="vessel_type_codes" type="text" placeholder="e.g. OIL_TANKER, BULK_CARRIER" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="grant-flags" mix={labelStyle}>Flag Codes (Optional)</label>
                  <input id="grant-flags" name="flag_codes" type="text" placeholder="e.g. PA, LR, MH" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="grant-reason" mix={labelStyle}>Authorization Basis / Reason *</label>
                  <input id="grant-reason" name="reason" type="text" required placeholder="e.g. Theoretical + practical assessment passed" mix={inputStyle} />
                </div>
              </div>
              <div mix={formGridStyle}>
                <div>
                  <label htmlFor="grant-enforce" mix={labelStyle}>Prerequisite Gate</label>
                  <select id="grant-enforce" name="enforce_prerequisites" mix={inputStyle}>
                    <option value="false">Advisory only (standard)</option>
                    <option value="true">Enforce verified courses, practical count &amp; monitoring currency</option>
                  </select>
                </div>
                {role === 'int_compliance' ? (
                  <div>
                    <label htmlFor="grant-override" mix={labelStyle}>Compliance Lateral-Hire Override Reason (Optional)</label>
                    <input id="grant-override" name="override_reason" type="text" placeholder="Audited exemption reason if prerequisites bypassed" mix={inputStyle} />
                  </div>
                ) : null}
              </div>
              <button type="submit" mix={primaryLinkButtonStyle}>Grant Qualification</button>
            </form>
          </section>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 id="staff-quals-heading" mix={sectionTitleStyle}>
                Issued Staff Qualifications <span mix={countPillStyle}>{staffQualifications.length}</span>
              </h2>
            </div>
            {staffQualifications.length === 0 ? (
              <p mix={mutedNoteStyle}>No staff qualifications granted yet.</p>
            ) : (
              <div tabIndex={0} role="region" aria-labelledby="staff-quals-heading" mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <caption mix={tableCaptionStyle}>Staff qualifications and lifecycle controls</caption>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th scope="col" mix={tableThStyle}>Staff</th>
                      <th scope="col" mix={tableThStyle}>Qualification &amp; Scope</th>
                      <th scope="col" mix={tableThStyle}>Status</th>
                      <th scope="col" mix={tableThStyle}>Validity</th>
                      <th scope="col" mix={tableThStyle}>Actions</th>
                    </tr>
                  </thead>
                  <tbody>
                    {staffQualifications.map((sq) => {
                      let tone =
                        sq.status === 'active' && sq.is_currently_valid
                          ? badgeToneStyles.success
                          : sq.status === 'suspended'
                            ? badgeToneStyles.warn
                            : badgeToneStyles.danger
                      let canManageRow = sq.user_id !== userId && sq.status !== 'revoked'
                      return (
                        <tr key={sq.id} mix={tableTrStyle}>
                          <td mix={tableTdBoldStyle}>
                            <div>{sq.user_name ?? sq.user_id.slice(0, 8)}</div>
                            <div mix={scopeMetaStyle}>
                              Granted by {sq.granted_by_name ?? '—'} ·{' '}
                              <a href={routes.training.dossier.href({ userId: sq.user_id })}>RO Code Dossier</a>
                            </div>
                          </td>
                          <td mix={tableTdStyle}>
                            <strong>{sq.qualification_name}</strong>
                            <div mix={scopeMetaStyle}>
                              <code>{sq.qualification_code}</code> · {sq.category}
                              {sq.is_statutory ? ' · Statutory' : ''}
                            </div>
                            {sq.vessel_type_codes.length > 0 ? (
                              <div mix={scopeMetaStyle}>Vessels: {sq.vessel_type_codes.join(', ')}</div>
                            ) : null}
                            {sq.flag_codes.length > 0 ? (
                              <div mix={scopeMetaStyle}>Flags: {sq.flag_codes.join(', ')}</div>
                            ) : null}
                          </td>
                          <td mix={tableTdStyle}>
                            <span mix={tone}>{sq.status}</span>
                            {sq.suspend_reason ? <div mix={scopeMetaStyle}>Suspended: {sq.suspend_reason}</div> : null}
                            {sq.revoke_reason ? <div mix={scopeMetaStyle}>Revoked: {sq.revoke_reason}</div> : null}
                          </td>
                          <td mix={tableTdStyle}>
                            {formatDateShort(sq.valid_from)} &rarr; {formatDateShort(sq.valid_until)}
                          </td>
                          <td mix={tableTdStyle}>
                            {canManageRow ? (
                              <div>
                                {sq.status === 'active' ? (
                                  <form method="post" action={routes.admin.qualifications.suspend.href()} mix={inlineFormStyle}>
                                    <input type="hidden" name="_csrf" value={csrf} />
                                    <input type="hidden" name="id" value={sq.id} />
                                    <input name="reason" type="text" required placeholder="Suspend reason" mix={compactInputStyle} />
                                    <button type="submit" mix={warnBtnStyle}>Suspend</button>
                                  </form>
                                ) : null}
                                {sq.status === 'suspended' ? (
                                  <form method="post" action={routes.admin.qualifications.reinstate.href()} mix={inlineFormStyle}>
                                    <input type="hidden" name="_csrf" value={csrf} />
                                    <input type="hidden" name="id" value={sq.id} />
                                    <input name="reason" type="text" required placeholder="Reinstate reason" mix={compactInputStyle} />
                                    <button type="submit" mix={successBtnStyle}>Reinstate</button>
                                  </form>
                                ) : null}
                                <form method="post" action={routes.admin.qualifications.revoke.href()} mix={inlineFormStyle}>
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <input type="hidden" name="id" value={sq.id} />
                                  <input name="reason" type="text" required placeholder="Revoke reason" mix={compactInputStyle} />
                                  <button type="submit" mix={dangerBtnStyle}>Revoke</button>
                                </form>
                              </div>
                            ) : (
                              <span mix={scopeMetaStyle}>{sq.status === 'revoked' ? 'Closed' : 'Self (SoD)'}</span>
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
              <h2 mix={sectionTitleStyle}>RO Code Prerequisite Readiness Check</h2>
            </div>
            <form method="get" action={routes.admin.qualifications.index.href()}>
              <div mix={formGridStyle}>
                <div>
                  <label htmlFor="check-user" mix={labelStyle}>Staff Member</label>
                  <select id="check-user" name="check_user_id" required mix={inputStyle} defaultValue={readiness?.user_id ?? ''}>
                    <option value="">Select staff member…</option>
                    {staffDirectory.map((u) => (
                      <option key={u.id} value={u.id}>{u.display_name}</option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="check-qual" mix={labelStyle}>Target Qualification</label>
                  <select id="check-qual" name="check_qual" required mix={inputStyle} defaultValue={readiness?.qualification_code ?? ''}>
                    <option value="">Select qualification…</option>
                    {catalog.map((q) => (
                      <option key={q.code} value={q.code}>{q.code} — {q.name}</option>
                    ))}
                  </select>
                </div>
              </div>
              <button type="submit" mix={secondaryLinkButtonStyle}>Evaluate Readiness</button>
            </form>

            {readiness ? (
              <div>
                <p>
                  <strong>{readiness.qualification_code} — {readiness.qualification_name}:</strong>{' '}
                  <span mix={readiness.ready ? badgeToneStyles.success : badgeToneStyles.warn}>
                    {readiness.ready ? 'READY FOR AUTHORIZATION' : 'PREREQUISITES INCOMPLETE'}
                  </span>
                </p>
                <p mix={scopeMetaStyle}>
                  Missing required courses: {readiness.missing_courses_count} ·
                  Signed practical logs: {readiness.signed_practical_count} / {readiness.min_practical_count} ·
                  Monitoring status: {readiness.monitoring_status}
                  {readiness.next_monitoring_due ? ` (next due ${readiness.next_monitoring_due})` : ''}
                </p>
                {readiness.required_courses.length > 0 ? (
                  <ul>
                    {readiness.required_courses.map((c) => (
                      <li key={c.course_id}>
                        <code>{c.code}</code> {c.title}:{' '}
                        <span mix={c.satisfied ? badgeToneStyles.success : badgeToneStyles.danger}>
                          {c.satisfied ? `Verified (${c.completed_on ?? ''})` : 'Missing'}
                        </span>
                      </li>
                    ))}
                  </ul>
                ) : null}
              </div>
            ) : null}
          </section>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                Flag Administration Authorizations <span mix={countPillStyle}>{flagAuthorizations.length}</span>
              </h2>
            </div>
            <form method="post" action={routes.admin.qualifications.flagGrant.href()}>
              <input type="hidden" name="_csrf" value={csrf} />
              <div mix={formGridStyle}>
                <div>
                  <label htmlFor="flag-user" mix={labelStyle}>Staff Member</label>
                  <select id="flag-user" name="user_id" required mix={inputStyle}>
                    <option value="">Select staff member…</option>
                    {staffDirectory.filter((u) => u.id !== userId).map((u) => (
                      <option key={u.id} value={u.id}>{u.display_name}</option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="flag-code" mix={labelStyle}>Flag Code (ISO 2-3 Letter)</label>
                  <input id="flag-code" name="flag_code" type="text" required placeholder="e.g. PA, LR, MH, SG" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="flag-scopes" mix={labelStyle}>Qualification Scopes (Optional CSV)</label>
                  <input id="flag-scopes" name="scope_codes" type="text" placeholder="scope.solas_statutory, scope.marpol_statutory" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="flag-valid-until" mix={labelStyle}>Valid Until (Optional)</label>
                  <input id="flag-valid-until" name="valid_until" type="date" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="flag-reason" mix={labelStyle}>Delegation Reason</label>
                  <input id="flag-reason" name="reason" type="text" required placeholder="Flag administration approval ref" mix={inputStyle} />
                </div>
              </div>
              <button type="submit" mix={primaryLinkButtonStyle}>Grant Flag Authorization</button>
            </form>

            {flagAuthorizations.length > 0 ? (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Staff</th>
                      <th mix={tableThStyle}>Flag</th>
                      <th mix={tableThStyle}>Scopes</th>
                      <th mix={tableThStyle}>Status</th>
                      <th mix={tableThStyle}>Validity</th>
                      <th mix={tableThStyle}>Actions</th>
                    </tr>
                  </thead>
                  <tbody>
                    {flagAuthorizations.map((fa) => (
                      <tr key={fa.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>{fa.user_name ?? fa.user_id.slice(0, 8)}</td>
                        <td mix={tableTdBoldStyle}>{fa.flag_code}</td>
                        <td mix={tableTdStyle}>{fa.scope_codes.length > 0 ? fa.scope_codes.join(', ') : 'All statutory scopes'}</td>
                        <td mix={tableTdStyle}>
                          <span mix={fa.is_currently_active ? badgeToneStyles.success : badgeToneStyles.neutral}>
                            {fa.status}
                          </span>
                        </td>
                        <td mix={tableTdStyle}>{formatDateShort(fa.valid_from)} &rarr; {formatDateShort(fa.valid_until)}</td>
                        <td mix={tableTdStyle}>
                          {fa.user_id !== userId && fa.status !== 'revoked' ? (
                            <form method="post" action={routes.admin.qualifications.flagRevoke.href()} mix={inlineFormStyle}>
                              <input type="hidden" name="_csrf" value={csrf} />
                              <input type="hidden" name="id" value={fa.id} />
                              <input name="reason" type="text" required placeholder="Revoke reason" mix={compactInputStyle} />
                              <button type="submit" mix={dangerBtnStyle}>Revoke</button>
                            </form>
                          ) : (
                            <span mix={scopeMetaStyle}>{fa.status === 'revoked' ? 'Revoked' : 'Self (SoD)'}</span>
                          )}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            ) : null}
          </section>

          <section id="qualification-matrix" mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Surveyor Qualification Matrix (Class / Modules / Statutory)</h2>
              {staffMatrix ? (
                <div mix={actionGroupStyle}>
                  <span mix={countPillStyle}>{staffMatrix.entries.length} active cells</span>
                  <a
                    mix={secondaryLinkButtonStyle}
                    href={routes.training.dossier.href({ userId: staffMatrix.staff.id })}
                  >
                    Printable Dossier
                  </a>
                </div>
              ) : null}
            </div>
            <p mix={mutedNoteStyle}>
              Structured 3-grid surveyor competency matrix (decoupled from Flag Administration delegations). Select a staff member to review or update cell authorizations (T = Trainee, Q = Qualified, L = Lead).
            </p>

            <form method="get" action={routes.admin.qualifications.index.href()} mix={inlineFormStyle}>
              <label mix={labelStyle} htmlFor="matrix-user-select">Surveyor</label>
              <select
                id="matrix-user-select"
                name="matrix_user_id"
                mix={compactInputStyle}
                defaultValue={staffMatrix?.staff.id ?? ''}
              >
                {staffDirectory.map((u) => (
                  <option key={u.id} value={u.id}>
                    {u.display_name}{u.id === userId ? ' (You — SoD read-only)' : ''}
                  </option>
                ))}
              </select>
              <button type="submit" mix={secondaryLinkButtonStyle}>Load Matrix</button>
            </form>

            {staffMatrix ? (
              <form method="post" action={routes.admin.qualifications.saveMatrix.href()}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="user_id" value={staffMatrix.staff.id} />

                <QualificationMatrixGrid
                  matrix={staffMatrix}
                  editable={staffMatrix.staff.id !== userId}
                />

                {staffMatrix.staff.id !== userId ? (
                  <div mix={mt1Style}>
                    <div mix={formGridStyle}>
                      <div>
                        <label mix={labelStyle} htmlFor="matrix-basis-type">Authorization Basis</label>
                        <select id="matrix-basis-type" name="basis_type" mix={inputStyle} defaultValue="training_and_practical">
                          <option value="training_and_practical">Theoretical + Practical Training</option>
                          <option value="grandfathered">Grandfathered / Existing Record</option>
                          <option value="prior_ro_transfer">Prior RO Transfer Verification</option>
                          <option value="compliance_override">Compliance Override</option>
                        </select>
                      </div>
                      <div>
                        <label mix={labelStyle} htmlFor="matrix-evidence-note">Evidence Reference (optional)</label>
                        <input
                          id="matrix-evidence-note"
                          name="evidence_note"
                          type="text"
                          placeholder="e.g. Dossier review, practical log #12-15"
                          mix={inputStyle}
                        />
                      </div>
                      <div>
                        <label mix={labelStyle} htmlFor="matrix-reason">Audit Reason *</label>
                        <input
                          id="matrix-reason"
                          name="reason"
                          type="text"
                          required
                          placeholder="Reason for matrix authorization update"
                          mix={inputStyle}
                        />
                      </div>
                    </div>
                    <button type="submit" mix={primaryLinkButtonStyle}>
                      Save Matrix Changes for {staffMatrix.staff.display_name}
                    </button>
                  </div>
                ) : (
                  <p mix={mutedNoteStyle}>
                    Four-eyes segregation of duties prevents editing your own qualification matrix.
                  </p>
                )}
              </form>
            ) : (
              <p mix={mutedNoteStyle}>Select a staff member to view their qualification matrix.</p>
            )}

            {role === 'int_compliance' ? (
              <details mix={mt125Style}>
                <summary mix={disclosureSummaryStyle}>
                  + Add Extensible Matrix Row (Compliance)
                </summary>
                <form
                  method="post"
                  action={routes.admin.qualifications.upsertMatrixRow.href()}
                  mix={mt075Style}
                >
                  <input type="hidden" name="_csrf" value={csrf} />
                  <div mix={formGridStyle}>
                    <div>
                      <label mix={labelStyle} htmlFor="mrow-section">Grid Section *</label>
                      <select id="mrow-section" name="section" mix={inputStyle} required>
                        <option value="class">Class</option>
                        <option value="class_module">Class Specific Modules</option>
                        <option value="statutory">Statutory</option>
                      </select>
                    </div>
                    <div>
                      <label mix={labelStyle} htmlFor="mrow-code">Row Code *</label>
                      <input id="mrow-code" name="code" type="text" required placeholder="e.g. ISM, ISPS, ESP" mix={inputStyle} />
                    </div>
                    <div>
                      <label mix={labelStyle} htmlFor="mrow-label">Display Label *</label>
                      <input id="mrow-label" name="label" type="text" required placeholder="e.g. ISM Code" mix={inputStyle} />
                    </div>
                    <div>
                      <label mix={labelStyle} htmlFor="mrow-cert">Certificate Code (optional)</label>
                      <input id="mrow-cert" name="certificate_type_code" type="text" placeholder="e.g. SMC, MLC" mix={inputStyle} />
                    </div>
                    <div>
                      <label mix={labelStyle} htmlFor="mrow-desc">Description (optional)</label>
                      <input id="mrow-desc" name="description" type="text" placeholder="Regulatory scope description" mix={inputStyle} />
                    </div>
                    <div>
                      <label mix={labelStyle} htmlFor="mrow-reason">Reason *</label>
                      <input id="mrow-reason" name="reason" type="text" required placeholder="e.g. Add ISM audit scope to matrix" mix={inputStyle} />
                    </div>
                  </div>
                  <button type="submit" mix={secondaryLinkButtonStyle}>Add / Update Matrix Row</button>
                </form>
              </details>
            ) : null}
          </section>


          {/* Phase 5: Surveyor RO Code Entry Profile, Exclusivity & Trainer/Tutor/Monitor Designations */}
          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Surveyor RO Code Profile &amp; Designations</h2>
              <span mix={countPillStyle}>2-Year Monitoring · 3-Month Grace</span>
            </div>
            <p mix={mutedNoteStyle}>
              Record RO Code Part 2 §3.9 exclusivity, entry qualification verification, Trainer / Tutor / Monitor designations, and individual monitoring/grace intervals.
            </p>
            <form method="post" action={routes.admin.qualifications.profileSave.href()}>
              <input type="hidden" name="_csrf" value={csrf} />
              <div mix={formGridStyle}>
                <div>
                  <label mix={labelStyle} htmlFor="prof-user">Surveyor *</label>
                  <select id="prof-user" name="user_id" required mix={inputStyle}>
                    <option value="">Select surveyor…</option>
                    {staffDirectory.map((u) => (
                      <option key={u.id} value={u.id} selected={staffMatrix?.staff.id === u.id}>
                        {u.display_name} ({u.email ?? u.id.slice(0, 8)})
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label mix={labelStyle} htmlFor="prof-excl">Employment Exclusivity</label>
                  <select id="prof-excl" name="is_exclusive" mix={inputStyle}>
                    <option value="true">Exclusive Surveyor (RO Code default)</option>
                    <option value="false">Non-Exclusive (Restricted Scope)</option>
                  </select>
                </div>
                <div>
                  <label mix={labelStyle} htmlFor="prof-acad">Academic / Maritime Qualification</label>
                  <input id="prof-acad" name="academic_qualification" type="text" placeholder="e.g. B.Eng Naval Architecture / Chief Engineer" mix={inputStyle} />
                </div>
                <div>
                  <label mix={labelStyle} htmlFor="prof-yrs">Prior Maritime Years</label>
                  <input id="prof-yrs" name="prior_maritime_years" type="number" step="0.5" min="0" placeholder="e.g. 5" mix={inputStyle} />
                </div>
                <div>
                  <label mix={labelStyle} htmlFor="prof-mon">Monitoring Interval (Months)</label>
                  <input id="prof-mon" name="monitoring_interval_months" type="number" min="6" max="36" value="24" mix={inputStyle} />
                </div>
                <div>
                  <label mix={labelStyle} htmlFor="prof-grace">Grace Period (Months)</label>
                  <input id="prof-grace" name="grace_period_months" type="number" min="1" max="12" value="3" mix={inputStyle} />
                </div>
                <div>
                  <label mix={labelStyle} htmlFor="prof-reason">Reason *</label>
                  <input id="prof-reason" name="reason" type="text" required placeholder="e.g. Onboarding RO Code entry verification" mix={inputStyle} />
                </div>
              </div>
              <div mix={metaWrapRowStyle}>
                <label><input type="checkbox" name="verify_entry" value="true" /> Entry Requirements Verified</label>
                <label><input type="checkbox" name="english_proficiency_verified" value="true" /> English Proficiency Verified (IACS PR 7 §3)</label>
                <label><input type="checkbox" name="is_authorized_trainer" value="true" /> Authorized Trainer (T-Exam)</label>
                <label><input type="checkbox" name="is_authorized_tutor" value="true" /> Authorized Tutor (P-Confirm)</label>
                <label><input type="checkbox" name="is_authorized_monitor" value="true" /> Authorized Activity Monitor</label>
              </div>
              <button type="submit" mix={secondaryLinkButtonStyle}>Save Surveyor RO Code Profile</button>
            </form>
          </section>

          {/* Phase 5: Mandatory Refresher Batch Enrollment & Automated Compliance Sweep */}
          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Mandatory Refresher Enrollment &amp; Compliance Sweep</h2>
              <span mix={countPillStyle}>{courseEnrollments.length} enrollments</span>
            </div>
            <p mix={mutedNoteStyle}>
              Assign mandatory refresher or regulatory update courses (with 3-month grace period), or run the automated compliance sweep to suspend overdue qualifications.
            </p>
            <div mix={toolbarWrapRowStyle}>
              {(role === 'int_training' || role === 'int_compliance') ? (
                <form method="post" action={routes.admin.qualifications.complianceSweep.href()}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <button type="submit" mix={primaryLinkButtonStyle}>
                    Run Automated Compliance Sweep (2-Yr Monitoring / 3-Mo Grace)
                  </button>
                </form>
              ) : null}
            </div>
            <form method="post" action={routes.admin.qualifications.batchEnroll.href()}>
              <input type="hidden" name="_csrf" value={csrf} />
              <div mix={formGridStyle}>
                <div>
                  <label mix={labelStyle} htmlFor="be-course">Mandatory Course *</label>
                  <select id="be-course" name="course_code" required mix={inputStyle}>
                    <option value="">Select course…</option>
                    {trainingCourses.map((c) => (
                      <option key={c.code} value={c.code}>{c.code} — {c.title}</option>
                    ))}
                  </select>
                </div>
                <div>
                  <label mix={labelStyle} htmlFor="be-reason">Enrollment Reason *</label>
                  <select id="be-reason" name="enrollment_reason" mix={inputStyle}>
                    <option value="refresher">Mandatory Refresher</option>
                    <option value="regulatory_update">Regulatory Update (IMO/IACS)</option>
                    <option value="remedial">Remedial Requirement</option>
                  </select>
                </div>
                <div>
                  <label mix={labelStyle} htmlFor="be-rows">Affected Matrix Row Codes (comma-separated)</label>
                  <input id="be-rows" name="affected_row_codes" type="text" placeholder="e.g. IOPP, SC, SE" mix={inputStyle} />
                </div>
                <div>
                  <label mix={labelStyle} htmlFor="be-due">Due Date *</label>
                  <input id="be-due" name="due_date" type="date" required mix={inputStyle} />
                </div>
                <div>
                  <label mix={labelStyle} htmlFor="be-user">Specific Surveyor (blank = all active holders)</label>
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

          {/* Phase 5: Corrective Remedial Cases & Suspension Holds */}
          {(role === 'int_training' || role === 'int_compliance') ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>Corrective Remedial Cases &amp; Qualification Suspensions</h2>
                <span mix={countPillStyle}>{remedialCases.length} cases</span>
              </div>
              <p mix={mutedNoteStyle}>
                HO Training and Compliance can suspend affected qualifications immediately upon identifying an unqualified survey or audit finding, enroll mandatory remedial courses, and gate reinstatement until all conditions are verified (Compliance holds require Compliance sign-off).
              </p>
              <form method="post" action={routes.admin.qualifications.remedialOpen.href()} mix={mb125Style}>
                <input type="hidden" name="_csrf" value={csrf} />
                <div mix={formGridStyle}>
                  <div>
                    <label mix={labelStyle} htmlFor="rem-user">Surveyor *</label>
                    <select id="rem-user" name="user_id" required mix={inputStyle}>
                      <option value="">Select surveyor…</option>
                      {staffDirectory.filter((u) => u.id !== userId).map((u) => (
                        <option key={u.id} value={u.id}>{u.display_name}</option>
                      ))}
                    </select>
                  </div>
                  <div>
                    <label mix={labelStyle} htmlFor="rem-src">Trigger Source *</label>
                    <select id="rem-src" name="source_type" mix={inputStyle}>
                      <option value="unqualified_survey">Unqualified Survey Identified</option>
                      <option value="psc_detention">PSC Detention / Deficiency</option>
                      <option value="internal_audit">Internal Audit Non-Conformity</option>
                      <option value="monitoring_unsatisfactory">Unsatisfactory Activity Monitoring</option>
                      <option value="flag_feedback">Flag Administration Feedback</option>
                    </select>
                  </div>
                  <div>
                    <label mix={labelStyle} htmlFor="rem-rows">Affected Matrix Row Codes *</label>
                    <input id="rem-rows" name="affected_row_codes" type="text" required placeholder="e.g. IOPP, SC" mix={inputStyle} />
                  </div>
                  <div>
                    <label mix={labelStyle} htmlFor="rem-course">Mandatory Remedial Course (optional)</label>
                    <select id="rem-course" name="remedial_course_code" mix={inputStyle}>
                      <option value="">None / Supervised Survey Only</option>
                      {trainingCourses.map((c) => (
                        <option key={c.code} value={c.code}>{c.code} — {c.title}</option>
                      ))}
                    </select>
                  </div>
                  <div>
                    <label mix={labelStyle} htmlFor="rem-desc">Remedial Requirement Description</label>
                    <input id="rem-desc" name="remedial_requirement_desc" type="text" placeholder="e.g. Complete remedial refresher & witnessed survey" mix={inputStyle} />
                  </div>
                  <div>
                    <label mix={labelStyle} htmlFor="rem-reason">Case Reason / Finding *</label>
                    <input id="rem-reason" name="reason" type="text" required placeholder="e.g. Unqualified IOPP deficiency during PSC inspection" mix={inputStyle} />
                  </div>
                </div>
                <button type="submit" mix={primaryLinkButtonStyle}>Open Remedial Case &amp; Suspend Affected Qualifications</button>
              </form>

              {remedialCases.length > 0 ? (
                <div mix={tableRegionStyle}>
                  <table mix={dataTableStyle}>
                    <thead mix={tableHeadStyle}>
                      <tr>
                        <th mix={tableThStyle}>Surveyor</th>
                        <th mix={tableThStyle}>Source &amp; Rows</th>
                        <th mix={tableThStyle}>Opened By</th>
                        <th mix={tableThStyle}>Requirements</th>
                        <th mix={tableThStyle}>Status</th>
                        <th mix={tableThStyle}>Action</th>
                      </tr>
                    </thead>
                    <tbody>
                      {remedialCases.map((rc) => (
                        <tr key={rc.id} mix={tableTrStyle}>
                          <td mix={tableTdBoldStyle}>{rc.staff_name ?? rc.user_id.slice(0, 8)}</td>
                          <td mix={tableTdStyle}>
                            <div>{rc.source_type}</div>
                            <div mix={mutedNoteStyle}>Rows: {rc.affected_row_codes.join(', ') || 'All'}</div>
                          </td>
                          <td mix={tableTdStyle}>{rc.opened_by_name ?? '—'} ({rc.opened_by_role})</td>
                          <td mix={tableTdStyle}>{rc.completed_requirements} / {rc.total_requirements}</td>
                          <td mix={tableTdStyle}>
                            <span mix={rc.status === 'closed_reinstated' ? badgeToneStyles.success : badgeToneStyles.warn}>
                              {rc.status}
                            </span>
                          </td>
                          <td mix={tableTdStyle}>
                            {rc.status === 'ready_for_reinstatement' ? (
                              <form method="post" action={routes.admin.qualifications.remedialReinstate.href()} mix={inlineFormStyle}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="case_id" value={rc.id} />
                                <input type="text" name="closure_notes" required placeholder="Reinstatement notes" mix={compactInputStyle} />
                                <button type="submit" mix={secondaryLinkButtonStyle}>Reinstate</button>
                              </form>
                            ) : (
                              <span mix={mutedNoteStyle}>{rc.reason}</span>
                            )}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              ) : (
                <p mix={mutedNoteStyle}>No remedial cases recorded.</p>
              )}
            </section>
          ) : null}

        </AdminShell>
    )
  }
}

const mt1Style = css({ marginTop: '1rem' })
const mt125Style = css({ marginTop: '1.25rem' })
const mt075Style = css({ marginTop: '0.75rem' })
const mb125Style = css({ marginBottom: '1.25rem' })
const disclosureSummaryStyle = css({ cursor: 'pointer', fontWeight: 600, fontSize: '0.88rem' })
const metaWrapRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '1rem',
  marginBottom: '0.85rem',
  fontSize: '0.85rem',
})
const toolbarWrapRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.75rem',
  alignItems: 'center',
  marginBottom: '1rem',
})
