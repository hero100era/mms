import { SHIP_CONDITION_TYPE_GROUPS, SHIP_CONDITION_TYPE_OPTIONS } from '../../condition-types.ts'
import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  CertificateTypeApplicabilityConditionRow,
  CertificateTypeRow,
} from '@mms/pgrst-client'

import { routes } from '../../../../routes.ts'
import { AdminShell } from '../../components/admin-shell.tsx'
import {
  alertBannerStyle,
  compactDangerButtonStyle,
  compactSecondaryButtonStyle,
  countPillStyle,
  dataTableStyle,
  emptyStateStyle,
  fieldGroupStyle,
  fieldLabelStyle,
  hintTextStyle,
  inputFieldStyle,
  kpiCardStyle,
  kpiGridStyle,
  kpiLabelStyle,
  kpiValueStyle,
  monoTextStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  successBannerStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../../theme.ts'

export interface ApplicabilityRulesAdminPageProps {
  role: string
  csrfToken: string
  certificateTypes: CertificateTypeRow[]
  rules: CertificateTypeApplicabilityConditionRow[]
  selectedCertCode: string | null
  message: string | null
  error: string | null
}

export const CONDITION_TYPE_OPTIONS = SHIP_CONDITION_TYPE_OPTIONS

const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(190px, 1fr))',
  gap: '0.85rem',
  alignItems: 'end',
})

const inlineFormStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.5rem',
  alignItems: 'center',
})

const chipWrapStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.45rem',
  marginTop: '0.65rem',
})

const compactInputStyle = css({
  padding: '0.35rem 0.5rem',
  border: '1px solid #cbd5e1',
  borderRadius: '6px',
  fontSize: '0.82rem',
  minWidth: '140px',
})

export function ApplicabilityRulesAdminPage(handle: Handle<ApplicabilityRulesAdminPageProps>) {
  return () => {
    let {
      role,
      csrfToken,
      certificateTypes,
      rules,
      selectedCertCode,
      message,
      error,
    } = handle.props

    let configuredCodes = new Set(rules.map((r) => r.certificate_type_code))
    let unconfiguredCerts = certificateTypes.filter((ct) => !configuredCodes.has(ct.code))
    let visibleRules = selectedCertCode
      ? rules.filter((r) => r.certificate_type_code === selectedCertCode)
      : rules

    return (
      <AdminShell
        activeKey="applicability-rules"
        role={role}
        title="Certificate Applicability Rules · MMS Admin"
        breadcrumbs={[{ label: 'Certificate applicability rules' }]}
      >
        <p mix={hintTextStyle}>
          Configure DNF regulatory applicability conditions per certificate type. Conditions in the same group are ANDed; distinct groups are ORed.
        </p>
        {message ? <div role="status" mix={successBannerStyle}>{message}</div> : null}
        {error ? <div role="alert" mix={alertBannerStyle}>{error}</div> : null}

        <div mix={kpiGridStyle}>
          <div mix={kpiCardStyle}>
            <span mix={kpiLabelStyle}>Configured Conditions</span>
            <span mix={kpiValueStyle}>{rules.length}</span>
          </div>
          <div mix={kpiCardStyle}>
            <span mix={kpiLabelStyle}>Certificate Types Covered</span>
            <span mix={kpiValueStyle}>{configuredCodes.size} / {certificateTypes.length}</span>
          </div>
          <div mix={kpiCardStyle}>
            <span mix={kpiLabelStyle}>Unconfigured (Optional)</span>
            <span mix={kpiValueStyle}>{unconfiguredCerts.length}</span>
          </div>
        </div>

        <section aria-labelledby="add-rule-heading" mix={panelCardStyle}>
          <div mix={sectionHeaderRowStyle}>
            <h2 id="add-rule-heading" mix={sectionTitleStyle}>Add Applicability Condition</h2>
            <span mix={hintTextStyle}>Missing vessel particulars automatically evaluate to UNDETERMINED</span>
          </div>
          <form method="post" action={routes.admin.applicabilityRules.create.href()}>
            <input type="hidden" name="_csrf" value={csrfToken} />
            <div mix={formGridStyle}>
              <label mix={fieldGroupStyle}>
                <span mix={fieldLabelStyle}>Certificate Type</span>
                <select
                  name="certificate_type_code"
                  required
                  defaultValue={selectedCertCode ?? unconfiguredCerts[0]?.code ?? certificateTypes[0]?.code ?? ''}
                  mix={inputFieldStyle}
                >
                  {certificateTypes.map((ct) => (
                    <option key={ct.code} value={ct.code}>
                      {ct.code} — {ct.description}
                    </option>
                  ))}
                </select>
              </label>

              <label mix={fieldGroupStyle}>
                <span mix={fieldLabelStyle}>Condition Group (OR branch)</span>
                <input type="number" name="condition_group" min={1} defaultValue="1" required mix={inputFieldStyle} />
              </label>

              <label mix={fieldGroupStyle}>
                <span mix={fieldLabelStyle}>Condition Type</span>
                <select name="condition_type" required defaultValue="is_international_voyage" mix={inputFieldStyle}>
                  {SHIP_CONDITION_TYPE_GROUPS.map((grp) => (
                    <optgroup key={grp.group} label={grp.group}>
                      {grp.options.map((opt) => (
                        <option key={opt.value} value={opt.value}>
                          {opt.label} ({opt.example})
                        </option>
                      ))}
                    </optgroup>
                  ))}
                </select>
              </label>

              <label mix={fieldGroupStyle}>
                <span mix={fieldLabelStyle}>Operator</span>
                <select name="condition_operator" required defaultValue="eq" mix={inputFieldStyle}>
                  <option value="eq">eq (=)</option>
                  <option value="neq">neq (!=)</option>
                  <option value="in">in (comma-separated)</option>
                  <option value="not_in">not_in (comma-separated)</option>
                </select>
              </label>

              <label mix={fieldGroupStyle}>
                <span mix={fieldLabelStyle}>Value</span>
                <input type="text" name="condition_value" required placeholder="e.g. true, 400, OT" mix={inputFieldStyle} />
              </label>

              <label mix={fieldGroupStyle}>
                <span mix={fieldLabelStyle}>Clause Reference</span>
                <input type="text" name="clause_reference" maxLength={120} placeholder="e.g. MARPOL Annex VI Reg. 13" mix={inputFieldStyle} />
              </label>

              <label mix={fieldGroupStyle}>
                <span mix={fieldLabelStyle}>Audit Reason</span>
                <input type="text" name="reason" required placeholder="e.g. Add EIAPP propulsion threshold" mix={inputFieldStyle} />
              </label>

              <div>
                <button type="submit" mix={primaryLinkButtonStyle}>Add Condition</button>
              </div>
            </div>
          </form>

          {unconfiguredCerts.length > 0 ? (
            <div>
              <p mix={hintTextStyle}>
                Certificate types without automated rules (currently evaluated as OPTIONAL) — click to filter/configure:
              </p>
              <div mix={chipWrapStyle}>
                {unconfiguredCerts.map((ct) => (
                  <a
                    key={ct.code}
                    href={`${routes.admin.applicabilityRules.index.href()}?cert=${encodeURIComponent(ct.code)}`}
                    mix={secondaryLinkButtonStyle}
                  >
                    <span mix={monoTextStyle}>{ct.code}</span>
                  </a>
                ))}
              </div>
            </div>
          ) : null}
        </section>

        <section aria-labelledby="rules-list-heading" mix={panelCardStyle}>
          <div mix={sectionHeaderRowStyle}>
            <h2 id="rules-list-heading" mix={sectionTitleStyle}>
              Configured Rules {selectedCertCode ? `(${selectedCertCode})` : '(All Certificates)'}
            </h2>
            <div mix={inlineFormStyle}>
              <span mix={countPillStyle}>{visibleRules.length} condition(s)</span>
              <form method="get" action={routes.admin.applicabilityRules.index.href()} mix={inlineFormStyle}>
                <select name="cert" defaultValue={selectedCertCode ?? ''} mix={compactInputStyle} aria-label="Filter by certificate type">
                  <option value="">All certificate types</option>
                  {certificateTypes.map((ct) => (
                    <option key={ct.code} value={ct.code}>
                      {ct.code} — {ct.description}
                    </option>
                  ))}
                </select>
                <button type="submit" mix={compactSecondaryButtonStyle}>Filter</button>
              </form>
              {selectedCertCode ? (
                <a href={routes.admin.applicabilityRules.index.href()} mix={compactSecondaryButtonStyle}>Clear</a>
              ) : null}
            </div>
          </div>

          {visibleRules.length === 0 ? (
            <p mix={emptyStateStyle}>
              {selectedCertCode
                ? `No automated applicability conditions configured for ${selectedCertCode} yet. Use the form above to add one.`
                : 'No applicability conditions configured.'}
            </p>
          ) : (
            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr mix={tableTrStyle}>
                    <th mix={tableThStyle}>Certificate</th>
                    <th mix={tableThStyle}>Group</th>
                    <th mix={tableThStyle}>Condition</th>
                    <th mix={tableThStyle}>Operator</th>
                    <th mix={tableThStyle}>Value</th>
                    <th mix={tableThStyle}>Clause Reference</th>
                    <th mix={tableThStyle}>Action</th>
                  </tr>
                </thead>
                <tbody>
                  {visibleRules.map((rule) => (
                    <tr key={rule.id} mix={tableTrStyle}>
                      <td mix={tableTdStyle}>
                        <span mix={monoTextStyle}>{rule.certificate_type_code}</span>
                        <div><span mix={hintTextStyle}>{rule.certificate_type_name}</span></div>
                      </td>
                      <td mix={tableTdStyle}><span mix={monoTextStyle}>G{rule.condition_group}</span></td>
                      <td mix={tableTdStyle}><span mix={monoTextStyle}>{rule.condition_type}</span></td>
                      <td mix={tableTdStyle}><span mix={monoTextStyle}>{rule.condition_operator}</span></td>
                      <td mix={tableTdStyle}><span mix={monoTextStyle}>{rule.condition_value}</span></td>
                      <td mix={tableTdStyle}>{rule.clause_reference ?? '—'}</td>
                      <td mix={tableTdStyle}>
                        <form method="post" action={routes.admin.applicabilityRules.delete.href()} mix={inlineFormStyle}>
                          <input type="hidden" name="_csrf" value={csrfToken} />
                          <input type="hidden" name="id" value={String(rule.id)} />
                          {selectedCertCode ? <input type="hidden" name="cert" value={selectedCertCode} /> : null}
                          <input
                            type="text"
                            name="reason"
                            required
                            placeholder="Delete reason"
                            aria-label={`Reason for deleting rule ${rule.id}`}
                            mix={compactInputStyle}
                          />
                          <button type="submit" mix={compactDangerButtonStyle}>Delete</button>
                        </form>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>
      </AdminShell>
    )
  }
}
