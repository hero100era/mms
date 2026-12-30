import { formatDate as fmtDate } from '../../../lib/format/date.ts'
import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { StaffCompetencyDossier } from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import { QualificationMatrixGrid } from '../../admin/qualifications/components/matrix-grid.tsx'
import { routes } from '../../../routes.ts'
import {
  actionGroupStyle,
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
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'

const metaGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(14rem, 1fr))',
  gap: '0.85rem',
  marginTop: '0.75rem',
})
const metaLabelStyle = css({ fontSize: '0.78rem', color: 'var(--ink-muted)', textTransform: 'uppercase' })
const metaValueStyle = css({ fontSize: '0.94rem', fontWeight: 600, marginTop: '0.15rem' })

export interface CompetencyDossierPageProps {
  dossier: StaffCompetencyDossier
}



export function CompetencyDossierPage(handle: Handle<CompetencyDossierPageProps>) {
  return () => {
    let { dossier } = handle.props
    let { staff, qualifications, flagAuthorizations, trainingRecords, practicalLogs, monitoringRecords } = dossier

    return (
      <Document title={`RO Code Competency Dossier — ${staff.display_name}`}>
        <main mix={pageShellStyle}>
          <nav mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            {' / '}
            <a href={routes.training.index.href()}>Qualifications &amp; Training</a>
            {' / '}
            <span>Competency Dossier</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>RO Code Surveyor Qualification &amp; Training Dossier</h1>
              <p mix={heroSubtitleStyle}>
                Generated {dossier.generated_at.slice(0, 19).replace('T', ' ')} UTC · IMO RO Code Part 2 §3 / Appendix 1 &amp; IACS PR 7
              </p>
            </div>
            <div mix={actionGroupStyle}>
              <a mix={secondaryLinkButtonStyle} href={routes.training.index.href()}>
                Back to Training
              </a>
            </div>
          </header>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Staff Profile</h2>
            </div>
            <div mix={metaGridStyle}>
              <div>
                <div mix={metaLabelStyle}>Staff Member</div>
                <div mix={metaValueStyle}>{staff.display_name}</div>
              </div>
              <div>
                <div mix={metaLabelStyle}>Email</div>
                <div mix={metaValueStyle}>{staff.email ?? '—'}</div>
              </div>
              <div>
                <div mix={metaLabelStyle}>Position</div>
                <div mix={metaValueStyle}>
                  {staff.job_title ?? 'Unassigned'}
                  {staff.grade != null ? ` (Grade ${staff.grade})` : ''}
                </div>
              </div>
              <div>
                <div mix={metaLabelStyle}>Job Family / Org Unit</div>
                <div mix={metaValueStyle}>
                  {staff.job_family ?? '—'} · {staff.unit_code ? `${staff.unit_code} — ${staff.unit_name ?? ''}` : '—'}
                </div>
              </div>
              {dossier.profile ? (
                <>
                  <div>
                    <div mix={metaLabelStyle}>RO Code Exclusivity &amp; Policy</div>
                    <div mix={metaValueStyle}>
                      {`${dossier.profile.is_exclusive ? 'Exclusive Surveyor' : 'Non-Exclusive'} · Monitoring: ${dossier.profile.monitoring_interval_months}m · Grace: ${dossier.profile.grace_period_months}m`}
                    </div>
                  </div>
                  <div>
                    <div mix={metaLabelStyle}>Designations</div>
                    <div mix={metaValueStyle}>
                      {[
                        dossier.profile.is_authorized_trainer ? 'Trainer' : null,
                        dossier.profile.is_authorized_tutor ? 'Tutor' : null,
                        dossier.profile.is_authorized_monitor ? 'Monitor' : null,
                      ].filter(Boolean).join(', ') || 'Standard Surveyor'}
                    </div>
                  </div>
                </>
              ) : null}
            </div>
          </section>

          {dossier.matrix ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>Surveyor Qualification Matrix (Class / Modules / Statutory)</h2>
                <span mix={countPillStyle}>{dossier.matrix.entries.length} active cells</span>
              </div>
              <QualificationMatrixGrid matrix={dossier.matrix} editable={false} />
            </section>
          ) : null}

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>1. Technical &amp; Statutory Qualifications</h2>
              <span mix={countPillStyle}>{qualifications.length}</span>
            </div>
            {qualifications.length === 0 ? (
              <p mix={mutedNoteStyle}>No qualification records on file.</p>
            ) : (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Code</th>
                      <th mix={tableThStyle}>Qualification</th>
                      <th mix={tableThStyle}>Category</th>
                      <th mix={tableThStyle}>Status</th>
                      <th mix={tableThStyle}>Validity</th>
                      <th mix={tableThStyle}>Vessel / Flag Scope</th>
                      <th mix={tableThStyle}>Granted By</th>
                    </tr>
                  </thead>
                  <tbody>
                    {qualifications.map((q) => (
                      <tr key={q.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>{q.qualification_code}</td>
                        <td mix={tableTdStyle}>{q.qualification_name}</td>
                        <td mix={tableTdStyle}>{q.category}</td>
                        <td mix={tableTdStyle}>
                          <span mix={q.is_currently_active ? badgeToneStyles.success : badgeToneStyles.neutral}>
                            {q.status}
                          </span>
                        </td>
                        <td mix={tableTdStyle}>{fmtDate(q.valid_from)} → {fmtDate(q.valid_until)}</td>
                        <td mix={tableTdStyle}>
                          {q.vessel_type_codes.length > 0 ? `Vessels: ${q.vessel_type_codes.join(', ')}` : 'All vessels'}
                          {' · '}
                          {q.flag_codes.length > 0 ? `Flags: ${q.flag_codes.join(', ')}` : 'All flags'}
                        </td>
                        <td mix={tableTdStyle}>{q.granted_by_name ?? '—'}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>2. Flag Administration Delegations</h2>
              <span mix={countPillStyle}>{flagAuthorizations.length}</span>
            </div>
            {flagAuthorizations.length === 0 ? (
              <p mix={mutedNoteStyle}>No dedicated flag administration authorizations on file.</p>
            ) : (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Flag</th>
                      <th mix={tableThStyle}>Scopes</th>
                      <th mix={tableThStyle}>Status</th>
                      <th mix={tableThStyle}>Validity</th>
                      <th mix={tableThStyle}>Granted By</th>
                      <th mix={tableThStyle}>Reason</th>
                    </tr>
                  </thead>
                  <tbody>
                    {flagAuthorizations.map((f) => (
                      <tr key={f.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>
                          {f.flag_code}
                          {f.authority_kind !== 'flag_state' ? ` (${f.authority_kind === 'notified_body' ? 'EU MED NB' : 'UK MER AB'})` : ''}
                        </td>
                        <td mix={tableTdStyle}>{f.scope_codes.length > 0 ? f.scope_codes.join(', ') : 'All statutory scopes'}</td>
                        <td mix={tableTdStyle}>
                          <span mix={f.is_currently_active ? badgeToneStyles.success : badgeToneStyles.neutral}>
                            {f.status}
                          </span>
                        </td>
                        <td mix={tableTdStyle}>{fmtDate(f.valid_from)} → {fmtDate(f.valid_until)}</td>
                        <td mix={tableTdStyle}>{f.granted_by_name ?? '—'}</td>
                        <td mix={tableTdStyle}>{f.grant_reason}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>3. Theoretical &amp; Refresher Training Records</h2>
              <span mix={countPillStyle}>{trainingRecords.length}</span>
            </div>
            {trainingRecords.length === 0 ? (
              <p mix={mutedNoteStyle}>No theoretical training records on file.</p>
            ) : (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Course</th>
                      <th mix={tableThStyle}>Kind</th>
                      <th mix={tableThStyle}>Provider</th>
                      <th mix={tableThStyle}>Completed</th>
                      <th mix={tableThStyle}>Valid Until</th>
                      <th mix={tableThStyle}>Score</th>
                      <th mix={tableThStyle}>Verification</th>
                    </tr>
                  </thead>
                  <tbody>
                    {trainingRecords.map((tr) => (
                      <tr key={tr.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>{tr.course_code} — {tr.course_title}</td>
                        <td mix={tableTdStyle}>{tr.training_kind}</td>
                        <td mix={tableTdStyle}>{tr.provider_name}</td>
                        <td mix={tableTdStyle}>{fmtDate(tr.completed_on)}</td>
                        <td mix={tableTdStyle}>{fmtDate(tr.valid_until)}</td>
                        <td mix={tableTdStyle}>
                          {tr.exam_score != null ? `${tr.exam_score}%` : '—'} ({tr.passed ? 'Pass' : 'Fail'})
                        </td>
                        <td mix={tableTdStyle}>
                          <span mix={tr.status === 'verified' ? badgeToneStyles.success : badgeToneStyles.neutral}>
                            {tr.status}
                          </span>
                          {tr.verified_by_name ? ` by ${tr.verified_by_name}` : ''}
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
              <h2 mix={sectionTitleStyle}>4. Supervised Practical Training Logbook</h2>
              <span mix={countPillStyle}>{practicalLogs.length}</span>
            </div>
            {practicalLogs.length === 0 ? (
              <p mix={mutedNoteStyle}>No supervised practical training entries on file.</p>
            ) : (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Date</th>
                      <th mix={tableThStyle}>Qualification</th>
                      <th mix={tableThStyle}>Job / Vessel Type</th>
                      <th mix={tableThStyle}>Role</th>
                      <th mix={tableThStyle}>Rating</th>
                      <th mix={tableThStyle}>Mentor Sign-Off</th>
                    </tr>
                  </thead>
                  <tbody>
                    {practicalLogs.map((pl) => (
                      <tr key={pl.id} mix={tableTrStyle}>
                        <td mix={tableTdStyle}>{fmtDate(pl.activity_date)}</td>
                        <td mix={tableTdBoldStyle}>{pl.qualification_code} — {pl.qualification_name}</td>
                        <td mix={tableTdStyle}>
                          {pl.job_description ?? 'Survey Job'}
                          {pl.vessel_type_code ? ` (${pl.vessel_type_code})` : ''}
                        </td>
                        <td mix={tableTdStyle}>{pl.role_performed}</td>
                        <td mix={tableTdStyle}>{pl.competency_rating}</td>
                        <td mix={tableTdStyle}>
                          {pl.signed_off_at
                            ? `Signed by ${pl.signed_off_by_name ?? pl.mentor_name ?? 'Mentor'} on ${fmtDate(pl.signed_off_at)}`
                            : `Pending (${pl.mentor_name ?? 'Mentor'})`}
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
              <h2 mix={sectionTitleStyle}>5. Witnessed Activity Monitoring History</h2>
              <span mix={countPillStyle}>{monitoringRecords.length}</span>
            </div>
            {monitoringRecords.length === 0 ? (
              <p mix={mutedNoteStyle}>No activity monitoring records on file.</p>
            ) : (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Date</th>
                      <th mix={tableThStyle}>Kind</th>
                      <th mix={tableThStyle}>Outcome</th>
                      <th mix={tableThStyle}>Next Due</th>
                      <th mix={tableThStyle}>Monitor</th>
                      <th mix={tableThStyle}>Findings &amp; Corrective Action</th>
                    </tr>
                  </thead>
                  <tbody>
                    {monitoringRecords.map((mr) => (
                      <tr key={mr.id} mix={tableTrStyle}>
                        <td mix={tableTdStyle}>{fmtDate(mr.monitoring_date)}</td>
                        <td mix={tableTdStyle}>{mr.monitoring_kind}</td>
                        <td mix={tableTdStyle}>
                          <span mix={mr.outcome === 'unsatisfactory' ? badgeToneStyles.danger : badgeToneStyles.success}>
                            {mr.outcome}
                          </span>
                        </td>
                        <td mix={tableTdStyle}>{fmtDate(mr.next_monitoring_due)}</td>
                        <td mix={tableTdStyle}>{mr.monitor_name ?? '—'}</td>
                        <td mix={tableTdStyle}>
                          {mr.findings_summary}
                          {mr.corrective_action ? ` — CAPA: ${mr.corrective_action}` : ''}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>

          {dossier.trainingPlans && dossier.trainingPlans.length > 0 ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>6. Onboarding &amp; Upgrade Training Plans</h2>
                <span mix={countPillStyle}>{dossier.trainingPlans.length}</span>
              </div>
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Plan</th>
                      <th mix={tableThStyle}>Kind</th>
                      <th mix={tableThStyle}>Tutor</th>
                      <th mix={tableThStyle}>Target Date</th>
                      <th mix={tableThStyle}>Status</th>
                    </tr>
                  </thead>
                  <tbody>
                    {dossier.trainingPlans.map((tp) => (
                      <tr key={tp.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>
                          <a href={routes.training.planDetail.href({ planId: tp.id })}>{tp.title}</a>
                        </td>
                        <td mix={tableTdStyle}>{tp.plan_kind}</td>
                        <td mix={tableTdStyle}>{tp.assigned_tutor_name ?? '—'}</td>
                        <td mix={tableTdStyle}>{fmtDate(tp.target_completion_date)}</td>
                        <td mix={tableTdStyle}>{tp.status}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </section>
          ) : null}

          {dossier.remedialCases && dossier.remedialCases.length > 0 ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>7. Corrective Remedial Cases &amp; Suspension History</h2>
                <span mix={countPillStyle}>{dossier.remedialCases.length}</span>
              </div>
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Opened</th>
                      <th mix={tableThStyle}>Source &amp; Affected Rows</th>
                      <th mix={tableThStyle}>Authority</th>
                      <th mix={tableThStyle}>Status</th>
                      <th mix={tableThStyle}>Reason</th>
                    </tr>
                  </thead>
                  <tbody>
                    {dossier.remedialCases.map((rc) => (
                      <tr key={rc.id} mix={tableTrStyle}>
                        <td mix={tableTdStyle}>{fmtDate(rc.created_at)}</td>
                        <td mix={tableTdStyle}>{rc.source_type} ({rc.affected_row_codes.join(', ') || 'All'})</td>
                        <td mix={tableTdStyle}>{rc.opened_by_role}</td>
                        <td mix={tableTdStyle}>{rc.status}</td>
                        <td mix={tableTdStyle}>{rc.reason}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </section>
          ) : null}
        </main>
      </Document>
    )
  }
}
