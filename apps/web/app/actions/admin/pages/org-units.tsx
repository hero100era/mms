import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { OrgUnitAliasRow, OrgUnitHierarchyRow } from '@mms/pgrst-client'

import { AdminShell } from '../components/admin-shell.tsx'
import {
  alertBannerStyle,
  badgeToneStyles,
  compactDangerButtonStyle,
  compactSecondaryButtonStyle,
  countPillStyle,
  dataTableStyle,
  fieldLabelStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  monoTextStyle,
  mutedNoteStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  successBannerStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'

const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(12rem, 1fr))',
  gap: '0.75rem',
  marginBottom: '1rem',
})
const inputStyle = css({
  width: '100%',
  minBlockSize: '36px',
  padding: '0.4rem 0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontFamily: 'inherit',
  fontSize: '0.9rem',
})
const inlineFormStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.45rem',
  alignItems: 'center',
  marginBottom: '0.45rem',
})
const compactInputStyle = css({
  minBlockSize: '30px',
  padding: '0.25rem 0.5rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  fontFamily: 'inherit',
  fontSize: '0.84rem',
})

const UNIT_TYPES = [
  'head_office',
  'regional_office',
  'station',
  'plan_approval_centre',
  'mts_centre',
  'ho_department',
] as const

export interface OrgUnitsPageProps {
  csrf: string
  role: string
  units: OrgUnitHierarchyRow[]
  aliases?: OrgUnitAliasRow[]
  message?: string
  error?: string
}

export function OrgUnitsPage(handle: Handle<OrgUnitsPageProps>) {
  return () => {
    let { csrf, role, units, aliases = [], message, error } = handle.props
    let isSysadmin = role === 'int_sysadmin'
    let activeUnits = units.filter((u) => u.active)

    return (
      <AdminShell
        title="Organization Units | MMS"
        role={role}
        activeKey="org-units"
        breadcrumbs={[{ label: 'Organization Units' }]}
      >

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>Organization Units</h1>
              <p mix={heroSubtitleStyle}>
                Manage the MMS organizational hierarchy, delegated regional stations, MTS/PAC coverage, and routing rules (ADR-0018).
              </p>
            </div>
          </header>

          {message ? <p role="status" mix={successBannerStyle}>{message}</p> : null}
          {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                Unit Hierarchy
                <span mix={countPillStyle}>{units.length}</span>
              </h2>
            </div>

            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th scope="col" mix={tableThStyle}>Code &amp; Name</th>
                    <th scope="col" mix={tableThStyle}>Type</th>
                    <th scope="col" mix={tableThStyle}>Path / Region</th>
                    <th scope="col" mix={tableThStyle}>Staff</th>
                    <th scope="col" mix={tableThStyle}>Status</th>
                    <th scope="col" mix={tableThStyle}>Actions</th>
                  </tr>
                </thead>
                <tbody>
                  {units.map((u) => {
                    let indentPrefix = u.level > 0 ? `${'— '.repeat(Math.min(u.level, 5))}` : ''
                    return (
                      <tr key={u.id} mix={tableTrStyle}>
                        <td mix={tableTdStyle}>
                          <span>{indentPrefix}</span>
                          <strong>{u.name}</strong>{' '}
                          <span mix={monoTextStyle}>({u.code})</span>
                        </td>
                        <td mix={tableTdStyle}>{u.unit_type}</td>
                        <td mix={tableTdStyle}>
                          <div mix={monoTextStyle}>{u.full_path}</div>
                          {u.region_code ? <div>Region: {u.region_code}</div> : null}
                          {u.function_code ? <div>Function: {u.function_code}</div> : null}
                        </td>
                        <td mix={tableTdStyle}>{u.direct_staff_count}</td>
                        <td mix={tableTdStyle}>
                          <span mix={badgeToneStyles[u.active ? 'success' : 'neutral']}>
                            {u.active ? 'active' : 'closed'}
                          </span>
                        </td>
                        <td mix={tableTdStyle}>
                          {u.active ? (
                            <>
                              <form method="post" action={routes.admin.orgUnits.update.href()} mix={inlineFormStyle}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="id" value={u.id} />
                                <input type="hidden" name="parent_id" value={u.parent_id ?? ''} />
                                <input type="hidden" name="region_code" value={u.region_code ?? ''} />
                                <input type="hidden" name="function_code" value={u.function_code ?? ''} />
                                <input
                                  name="name"
                                  type="text"
                                  defaultValue={u.name}
                                  required
                                  aria-label={`Rename ${u.code}`}
                                  mix={compactInputStyle}
                                />
                                <input
                                  name="reason"
                                  type="text"
                                  required
                                  placeholder="Update reason"
                                  mix={compactInputStyle}
                                />
                                <button type="submit" mix={compactSecondaryButtonStyle}>Update</button>
                              </form>
                              <form method="post" action={routes.admin.orgUnits.close.href()} mix={inlineFormStyle}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="id" value={u.id} />
                                <input
                                  name="reason"
                                  type="text"
                                  required
                                  placeholder="Close reason"
                                  mix={compactInputStyle}
                                />
                                <button type="submit" mix={compactDangerButtonStyle}>Close Unit</button>
                              </form>
                            </>
                          ) : (
                            <span>Closed</span>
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
              <h2 mix={sectionTitleStyle}>Create Organization Unit</h2>
            </div>
            <form method="post" action={routes.admin.orgUnits.create.href()}>
              <input type="hidden" name="_csrf" value={csrf} />
              <div mix={formGridStyle}>
                <div>
                  <label htmlFor="ou-code" mix={fieldLabelStyle}>Unit Code *</label>
                  <input id="ou-code" name="code" type="text" required placeholder="e.g., XMN" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="ou-name" mix={fieldLabelStyle}>Unit Name *</label>
                  <input id="ou-name" name="name" type="text" required placeholder="e.g., Xiamen Station" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="ou-type" mix={fieldLabelStyle}>Unit Type *</label>
                  <select id="ou-type" name="unit_type" required mix={inputStyle}>
                    {UNIT_TYPES.map((t) => (
                      <option key={t} value={t} selected={t === 'station'}>{t}</option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="ou-parent" mix={fieldLabelStyle}>Parent Unit</label>
                  <select id="ou-parent" name="parent_id" mix={inputStyle}>
                    <option value="">— Root (Head Office) —</option>
                    {activeUnits.map((u) => (
                      <option key={u.id} value={u.id}>
                        {u.code} — {u.name} ({u.unit_type})
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="ou-region" mix={fieldLabelStyle}>Region Code (optional)</label>
                  <input id="ou-region" name="region_code" type="text" placeholder="e.g., CN_EAST" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="ou-func" mix={fieldLabelStyle}>Function Code (ho_department only)</label>
                  <input id="ou-func" name="function_code" type="text" placeholder="e.g., compliance" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="ou-reason" mix={fieldLabelStyle}>Reason *</label>
                  <input id="ou-reason" name="reason" type="text" required placeholder="Why this unit is created" mix={inputStyle} />
                </div>
              </div>
              <button type="submit" mix={primaryLinkButtonStyle}>Create Unit</button>
            </form>
          </section>

          {isSysadmin ? (
            <>
              <section mix={panelCardStyle}>
                <div mix={sectionHeaderRowStyle}>
                  <h2 mix={sectionTitleStyle}>Set Centre Coverage (Sysadmin)</h2>
                </div>
                <form method="post" action={routes.admin.orgUnits.coverageSet.href()}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <div mix={formGridStyle}>
                    <div>
                      <label htmlFor="cov-unit" mix={fieldLabelStyle}>Covering Unit (MTS / PAC) *</label>
                      <select id="cov-unit" name="unit_id" required mix={inputStyle}>
                        {activeUnits.map((u) => (
                          <option key={u.id} value={u.id}>{u.code} — {u.name}</option>
                        ))}
                      </select>
                    </div>
                    <div>
                      <label htmlFor="cov-target" mix={fieldLabelStyle}>Covered Office / Region *</label>
                      <select id="cov-target" name="covered_unit_id" required mix={inputStyle}>
                        {activeUnits.map((u) => (
                          <option key={u.id} value={u.id}>{u.code} — {u.name}</option>
                        ))}
                      </select>
                    </div>
                    <div>
                      <label htmlFor="cov-reason" mix={fieldLabelStyle}>Reason *</label>
                      <input id="cov-reason" name="reason" type="text" required placeholder="Coverage justification" mix={inputStyle} />
                    </div>
                  </div>
                  <button type="submit" mix={compactSecondaryButtonStyle}>Grant Coverage</button>
                </form>
              </section>

              <section mix={panelCardStyle}>
                <div mix={sectionHeaderRowStyle}>
                  <h2 mix={sectionTitleStyle}>Set Routing Rule (Sysadmin)</h2>
                </div>
                <form method="post" action={routes.admin.orgUnits.routingSet.href()}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <div mix={formGridStyle}>
                    <div>
                      <label htmlFor="rr-work" mix={fieldLabelStyle}>Work Type *</label>
                      <input id="rr-work" name="work_type" type="text" required placeholder="e.g., manual_support.job" mix={inputStyle} />
                    </div>
                    <div>
                      <label htmlFor="rr-region" mix={fieldLabelStyle}>Region Code (optional)</label>
                      <input id="rr-region" name="region_code" type="text" placeholder="e.g., CN_EAST" mix={inputStyle} />
                    </div>
                    <div>
                      <label htmlFor="rr-unit" mix={fieldLabelStyle}>Handling Unit *</label>
                      <select id="rr-unit" name="handling_unit_id" required mix={inputStyle}>
                        {activeUnits.map((u) => (
                          <option key={u.id} value={u.id}>{u.code} — {u.name}</option>
                        ))}
                      </select>
                    </div>
                    <div>
                      <label htmlFor="rr-reason" mix={fieldLabelStyle}>Reason *</label>
                      <input id="rr-reason" name="reason" type="text" required placeholder="Routing justification" mix={inputStyle} />
                    </div>
                  </div>
                  <button type="submit" mix={compactSecondaryButtonStyle}>Save Routing Rule</button>
                </form>
              </section>
            </>
          ) : null}

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                External Directory Aliases (Entra / HRIS)
                <span mix={countPillStyle}>{aliases.length}</span>
              </h2>
            </div>
            <p mix={mutedNoteStyle}>
              Map Entra officeLocation, department, custom orgUnitCode extension, or HRIS unit codes deterministically to MMS org units for automated position proposals.
            </p>
            <form method="post" action={routes.admin.orgUnits.aliasUpsert.href()}>
              <input type="hidden" name="_csrf" value={csrf} />
              <div mix={formGridStyle}>
                <div>
                  <label htmlFor="alias-unit" mix={fieldLabelStyle}>Target Org Unit *</label>
                  <select id="alias-unit" name="unit_id" required mix={inputStyle}>
                    {activeUnits.map((u) => (
                      <option key={u.id} value={u.id}>{u.code} — {u.name}</option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="alias-source" mix={fieldLabelStyle}>Directory Source *</label>
                  <select id="alias-source" name="source" required mix={inputStyle}>
                    <option value="entra_extension">Entra Custom Extension (orgUnitCode)</option>
                    <option value="entra_office">Entra officeLocation</option>
                    <option value="entra_department">Entra department</option>
                    <option value="hris_code">HRIS Unit Code</option>
                  </select>
                </div>
                <div>
                  <label htmlFor="alias-key" mix={fieldLabelStyle}>External Key *</label>
                  <input id="alias-key" name="external_key" type="text" required placeholder="e.g., CN-SH-01 or Shanghai Survey" mix={inputStyle} />
                </div>
                <div>
                  <label htmlFor="alias-reason" mix={fieldLabelStyle}>Reason *</label>
                  <input id="alias-reason" name="reason" type="text" required placeholder="Entra / HRIS mapping justification" mix={inputStyle} />
                </div>
              </div>
              <button type="submit" mix={compactSecondaryButtonStyle}>Save External Alias</button>
            </form>

            {aliases.length > 0 ? (
              <div mix={aliasTableWrapStyle}>
                <div mix={tableRegionStyle}>
                  <table mix={dataTableStyle}>
                    <thead mix={tableHeadStyle}>
                      <tr>
                        <th mix={tableThStyle}>Source</th>
                        <th mix={tableThStyle}>External Key</th>
                        <th mix={tableThStyle}>Mapped MMS Unit</th>
                        <th mix={tableThStyle}>Action</th>
                      </tr>
                    </thead>
                    <tbody>
                      {aliases.map((a) => (
                        <tr key={a.id} mix={tableTrStyle}>
                          <td mix={tableTdStyle}><span mix={monoTextStyle}>{a.source}</span></td>
                          <td mix={tableTdStyle}><span mix={monoTextStyle}>{a.external_key}</span></td>
                          <td mix={tableTdStyle}><strong>{a.unit_name}</strong> ({a.unit_code})</td>
                          <td mix={tableTdStyle}>
                            <form method="post" action={routes.admin.orgUnits.aliasDelete.href()} mix={inlineRowFormStyle}>
                              <input type="hidden" name="_csrf" value={csrf} />
                              <input type="hidden" name="id" value={a.id} />
                              <input type="hidden" name="reason" value="Removed obsolete external directory alias" />
                              <button type="submit" mix={compactDangerButtonStyle}>Remove</button>
                            </form>
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </div>
            ) : null}
          </section>

          {isSysadmin ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>HRIS Bulk Org-Unit Sync (Sysadmin)</h2>
              </div>
              <p mix={mutedNoteStyle}>
                Import or update multiple org units from HRIS using CSV (<code>code,name,unit_type,parent_code,region_code,function_code,hris_code</code>) or a JSON array. Parents must precede children.
              </p>
              <form method="post" action={routes.admin.orgUnits.bulkSync.href()}>
                <input type="hidden" name="_csrf" value={csrf} />
                <div mix={bulkFieldWrapStyle}>
                  <label htmlFor="bulk-units-payload" mix={fieldLabelStyle}>Org Units Payload (CSV or JSON) *</label>
                  <textarea
                    id="bulk-units-payload"
                    name="units_payload"
                    rows={5}
                    required
                    placeholder={'code,name,unit_type,parent_code,region_code,function_code,hris_code\nCN_NB,Ningbo Station,station,CN_EAST_RO,CN_EAST,,HRIS-1042'}
                    mix={bulkTextareaStyle}
                  />
                </div>
                <div mix={formGridStyle}>
                  <div>
                    <label htmlFor="bulk-units-reason" mix={fieldLabelStyle}>Audit Reason *</label>
                    <input id="bulk-units-reason" name="reason" type="text" required placeholder="Quarterly HRIS org tree sync" mix={inputStyle} />
                  </div>
                </div>
                <button type="submit" mix={primaryLinkButtonStyle}>Run Bulk Org-Unit Sync</button>
              </form>
            </section>
          ) : null}
        </AdminShell>
    )
  }
}

const aliasTableWrapStyle = css({ marginTop: '1rem' })
const inlineRowFormStyle = css({ display: 'inline-flex', alignItems: 'center', gap: '0.4rem' })
const bulkFieldWrapStyle = css({ display: 'flex', flexDirection: 'column', gap: '0.35rem', marginBlock: '0.75rem' })
const bulkTextareaStyle = css({
  width: '100%',
  padding: '0.6rem 0.75rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  fontFamily: 'ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace',
  fontSize: '0.84rem',
})
