import { statusTone } from '../../../lib/format/status.ts'
import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  CertificateTypeRow,
  ExternalAdminCertificateRow,
  FlagCaseAuthorizationRow,
  FlagRow,
  PlanApprovalTypeRow,
  ShipRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import {
  alertBannerStyle,
  dataTableStyle,
  emptyStateStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  monoTextStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  subMetaStyle,
  successBannerStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'

export type FlagOperationsTab = 'case-auth' | 'external-certs'

export interface FlagOperationsPageProps {
  csrf: string
  activeTab: FlagOperationsTab
  selectedFlag: string
  message?: string
  error?: string
  flags: FlagRow[]
  certTypes: CertificateTypeRow[]
  surveyCatalog: SurveyAuditCatalogRow[]
  planTypes: PlanApprovalTypeRow[]
  ships: ShipRow[]
  caseAuthorizations: FlagCaseAuthorizationRow[]
  externalAdminCerts: ExternalAdminCertificateRow[]
  degradedLabels?: string[]
}

const topBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  justifyContent: 'space-between',
  alignItems: 'center',
  gap: '12px',
  marginBottom: '16px',
})

const tabBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '8px',
  marginBottom: '16px',
})

const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(180px, 1fr))',
  gap: '12px',
  marginBottom: '12px',
})

const fieldStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '4px',
  fontSize: '0.85rem',
})

const inputStyle = css({
  padding: '6px 8px',
  border: '1px solid #cbd5e1',
  borderRadius: '6px',
  fontSize: '0.875rem',
  backgroundColor: '#fff',
})

const inlineFormStyle = css({
  display: 'inline-flex',
  gap: '6px',
  alignItems: 'center',
  flexWrap: 'wrap',
})

const badgeBaseStyle = css({
  display: 'inline-block',
  padding: '2px 8px',
  borderRadius: '999px',
  fontSize: '0.75rem',
  fontWeight: 600,
})

const badgeActiveStyle = css({
  backgroundColor: '#dcfce7',
  color: '#166534',
})

const badgePendingStyle = css({
  backgroundColor: '#fef3c7',
  color: '#92400e',
})

const badgeDraftStyle = css({
  backgroundColor: '#e2e8f0',
  color: '#334155',
})

const badgeDangerStyle = css({
  backgroundColor: '#fee2e2',
  color: '#991b1b',
})

const getStatusBadgeStyle = (status: string) => {
  let tone = statusTone(status)
  if (tone === 'ok') return badgeActiveStyle
  if (tone === 'warn') return badgePendingStyle
  if (tone === 'danger') return badgeDangerStyle
  return badgeDraftStyle
}

function tabHref(tab: FlagOperationsTab, flag?: string): string {
  let qs = new URLSearchParams({ tab })
  if (flag) qs.set('flag', flag)
  return `${routes.flagOperations.index.href()}?${qs.toString()}`
}

export function FlagOperationsPage(handle: Handle<FlagOperationsPageProps>) {
  return () => {
    let {
      csrf,
      activeTab,
      selectedFlag,
      message,
      error,
      flags,
      certTypes,
      surveyCatalog,
      planTypes,
      ships,
      caseAuthorizations,
      externalAdminCerts,
    } = handle.props

    let statutoryCertTypes = certTypes.filter((c) => c.code !== 'CL')

    return (
      <Document title="Flag Operations — Case Authorizations & Admin Queue">
        <main mix={pageShellStyle}>
          <div mix={topBarStyle}>
            <div mix={inlineFormStyle}>
              <a href={routes.session.home.href()} mix={secondaryLinkButtonStyle}>
                ← Dashboard
              </a>
              <a href={routes.admin.flagDelegations.index.href()} mix={secondaryLinkButtonStyle}>
                Flag Authorization Matrix (Admin)
              </a>
            </div>
            <form method="get" action={routes.flagOperations.index.href()} mix={inlineFormStyle}>
              <input type="hidden" name="tab" value={activeTab} />
              <select name="flag" mix={inputStyle} value={selectedFlag}>
                <option value="">All flags</option>
                {flags.map((f) => (
                  <option value={f.code} selected={selectedFlag === f.code}>
                    {f.code} — {f.name}
                  </option>
                ))}
              </select>
              <button type="submit" mix={secondaryLinkButtonStyle}>
                Filter
              </button>
            </form>
          </div>

          <div mix={heroHeaderStyle}>
            <h1 mix={heroTitleStyle}>Flag Operations</h1>
            <p mix={heroSubtitleStyle}>
              Manage per-vessel Case-by-Case Flag authorization letters and track Flag Administration-issued
              certificates generated from survey recommendations.
            </p>
          </div>

          {handle.props.degradedLabels && handle.props.degradedLabels.length > 0 ? (
            <div mix={alertBannerStyle}>
              Some data sources failed to load and are shown as empty: {handle.props.degradedLabels.join(', ')}.
            </div>
          ) : null}
          {message ? <div mix={successBannerStyle}>{message}</div> : null}
          {error ? <div mix={alertBannerStyle}>{error}</div> : null}

          <div mix={tabBarStyle}>
            <a
              href={tabHref('case-auth', selectedFlag)}
              mix={activeTab === 'case-auth' ? primaryLinkButtonStyle : secondaryLinkButtonStyle}
            >
              Case-by-Case ({caseAuthorizations.length})
            </a>
            <a
              href={tabHref('external-certs', selectedFlag)}
              mix={activeTab === 'external-certs' ? primaryLinkButtonStyle : secondaryLinkButtonStyle}
            >
              Admin-Issued Queue ({externalAdminCerts.length})
            </a>
          </div>

          {/* ================================================================ */}
          {/* TAB 1: VESSEL CASE-BY-CASE AUTHORIZATIONS                        */}
          {/* ================================================================ */}
          {activeTab === 'case-auth' ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>Vessel Case-by-Case Flag Authorizations</h2>
              </div>
              <p mix={subMetaStyle}>
                Record and approve vessel-specific Flag Administration authorization letters to clear matrix cells set
                to <strong>Case</strong> (e.g., exemptions, conditional certificates, or case-by-case surveys/plans).
              </p>
              <form method="post" action={routes.flagOperations.caseAuthCreate.href()}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="flag" value={selectedFlag} />
                <div mix={formGridStyle}>
                  <label mix={fieldStyle}>
                    <span>Ship</span>
                    <select name="ship_id" required mix={inputStyle}>
                      <option value="">Select ship</option>
                      {ships.map((s) => (
                        <option value={s.id}>
                          {s.name} ({s.imo_number} · {s.flag_code})
                        </option>
                      ))}
                    </select>
                  </label>
                  <label mix={fieldStyle}>
                    <span>Scope</span>
                    <select name="auth_scope" required mix={inputStyle}>
                      <option value="certificate">Certificate</option>
                      <option value="survey">Survey / Audit</option>
                      <option value="plan">Drawing / Plan Approval</option>
                    </select>
                  </label>
                  <label mix={fieldStyle}>
                    <span>Flag Letter Ref No.</span>
                    <input name="reference_no" required placeholder="FLAG-AUTH-2026-01" mix={inputStyle} />
                  </label>
                  <label mix={fieldStyle}>
                    <span>Certificate Type (if Certificate)</span>
                    <select name="cert_code" mix={inputStyle}>
                      <option value="">—</option>
                      {statutoryCertTypes.map((c) => (
                        <option value={c.code}>
                          {c.code} — {c.description}
                        </option>
                      ))}
                    </select>
                  </label>
                  <label mix={fieldStyle}>
                    <span>Operation (Optional)</span>
                    <select name="operation_code" mix={inputStyle}>
                      <option value="">Any operation</option>
                      <option value="full_term">Full-Term</option>
                      <option value="short_term">Short-Term / Interim</option>
                      <option value="conditional">Conditional</option>
                      <option value="endorse">Endorse</option>
                      <option value="extend">Extend</option>
                      <option value="exemption">Exemption</option>
                    </select>
                  </label>
                  <label mix={fieldStyle}>
                    <span>Survey Item (if Survey)</span>
                    <select name="survey_catalog_id" mix={inputStyle}>
                      <option value="">—</option>
                      {surveyCatalog.map((sc) => (
                        <option value={String(sc.id)}>
                          {sc.code} — {sc.name}
                        </option>
                      ))}
                    </select>
                  </label>
                  <label mix={fieldStyle}>
                    <span>Plan Type (if Plan)</span>
                    <select name="plan_type_code" mix={inputStyle}>
                      <option value="">—</option>
                      {planTypes.map((pt) => (
                        <option value={pt.code}>
                          {pt.code} — {pt.name}
                        </option>
                      ))}
                    </select>
                  </label>
                  <label mix={fieldStyle}>
                    <span>Max Validity (Months)</span>
                    <input name="max_validity_months" type="number" min="1" mix={inputStyle} />
                  </label>
                </div>
                <button type="submit" mix={primaryLinkButtonStyle}>
                  Create Case Authorization Draft
                </button>
              </form>

              {caseAuthorizations.length === 0 ? (
                <div mix={emptyStateStyle}>No case-by-case Flag authorizations recorded yet.</div>
              ) : (
                <div mix={tableRegionStyle}>
                  <table mix={dataTableStyle}>
                    <thead mix={tableHeadStyle}>
                      <tr>
                        <th mix={tableThStyle}>Ship</th>
                        <th mix={tableThStyle}>Scope &amp; Target</th>
                        <th mix={tableThStyle}>Reference</th>
                        <th mix={tableThStyle}>Status</th>
                        <th mix={tableThStyle}>Actions</th>
                      </tr>
                    </thead>
                    <tbody>
                      {caseAuthorizations.map((a) => (
                        <tr mix={tableTrStyle}>
                          <td mix={tableTdBoldStyle}>
                            {a.ship_name} ({a.flag_code})
                          </td>
                          <td mix={tableTdStyle}>
                            <strong>{a.auth_scope}</strong>:{' '}
                            {a.cert_code || a.survey_catalog_code || a.plan_type_code}
                            {a.operation_code ? ` (${a.operation_code})` : ''}
                          </td>
                          <td mix={tableTdStyle}>
                            <span mix={monoTextStyle}>{a.reference_no}</span>
                          </td>
                          <td mix={tableTdStyle}>
                            <span mix={[badgeBaseStyle, getStatusBadgeStyle(a.status)]}>{a.status}</span>
                          </td>
                          <td mix={tableTdStyle}>
                            {a.status === 'draft' ? (
                              <form method="post" action={routes.flagOperations.caseAuthSubmit.href()} mix={inlineFormStyle}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="id" value={a.id} />
                                <input type="hidden" name="flag" value={selectedFlag} />
                                <button type="submit" mix={secondaryLinkButtonStyle}>
                                  Submit
                                </button>
                              </form>
                            ) : null}
                            {a.status === 'pending_review' ? (
                              <form method="post" action={routes.flagOperations.caseAuthApprove.href()} mix={inlineFormStyle}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="id" value={a.id} />
                                <input type="hidden" name="flag" value={selectedFlag} />
                                <button type="submit" mix={primaryLinkButtonStyle}>
                                  Approve
                                </button>
                              </form>
                            ) : null}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
            </section>
          ) : null}

          {/* ================================================================ */}
          {/* TAB 2: ADMIN-ISSUED QUEUE                                        */}
          {/* ================================================================ */}
          {activeTab === 'external-certs' ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>External Flag Administration Certificate Queue</h2>
              </div>
              <p mix={subMetaStyle}>
                Track statutory certificates where the matrix is set to <strong>Admin</strong> (Flag Administration
                issues the final certificate following RO survey recommendation).
              </p>
              {externalAdminCerts.length === 0 ? (
                <div mix={emptyStateStyle}>No Flag Administration-issued certificate follow-ups pending.</div>
              ) : (
                <div mix={tableRegionStyle}>
                  <table mix={dataTableStyle}>
                    <thead mix={tableHeadStyle}>
                      <tr>
                        <th mix={tableThStyle}>Ship</th>
                        <th mix={tableThStyle}>Flag / Cert</th>
                        <th mix={tableThStyle}>Status</th>
                        <th mix={tableThStyle}>Submission / Admin Cert</th>
                        <th mix={tableThStyle}>Action</th>
                      </tr>
                    </thead>
                    <tbody>
                      {externalAdminCerts.map((e) => (
                        <tr mix={tableTrStyle}>
                          <td mix={tableTdBoldStyle}>
                            {e.ship_name} ({e.imo_number})
                          </td>
                          <td mix={tableTdStyle}>
                            {e.flag_code} / <span mix={monoTextStyle}>{e.cert_code}</span>
                          </td>
                          <td mix={tableTdStyle}>
                            <span mix={[badgeBaseStyle, getStatusBadgeStyle(e.status)]}>{e.status}</span>
                          </td>
                          <td mix={tableTdStyle}>
                            {e.submission_reference || '—'} / {e.admin_certificate_no || '—'}
                          </td>
                          <td mix={tableTdStyle}>
                            {e.status === 'pending_submission' ? (
                              <form method="post" action={routes.flagOperations.externalAdminSubmit.href()} mix={inlineFormStyle}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="id" value={e.id} />
                                <input type="hidden" name="flag" value={selectedFlag} />
                                <input name="submission_reference" required placeholder="Sub ref" mix={inputStyle} />
                                <button type="submit" mix={secondaryLinkButtonStyle}>
                                  Mark Submitted
                                </button>
                              </form>
                            ) : null}
                            {e.status === 'submitted_to_admin' ? (
                              <form method="post" action={routes.flagOperations.externalAdminRecord.href()} mix={inlineFormStyle}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="id" value={e.id} />
                                <input type="hidden" name="flag" value={selectedFlag} />
                                <input name="admin_certificate_no" required placeholder="Admin Cert No" mix={inputStyle} />
                                <input name="admin_issue_date" type="date" required mix={inputStyle} />
                                <button type="submit" mix={primaryLinkButtonStyle}>
                                  Record Issued
                                </button>
                              </form>
                            ) : null}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
            </section>
          ) : null}
        </main>
      </Document>
    )
  }
}
