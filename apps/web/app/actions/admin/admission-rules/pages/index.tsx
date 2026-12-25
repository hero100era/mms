import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  ClassAdmissionStandingRuleConditionRow,
  ClassAdmissionStandingRuleRow,
} from '@mms/pgrst-client'

import { routes } from '../../../../routes.ts'
import {
  alertBannerStyle,
  badgeToneStyles,
  compactDangerButtonStyle,
  compactSecondaryButtonStyle,
  emptyStateStyle,
  fieldLabelStyle,
  formGridStyle,
  inputFieldStyle,
  monoTextStyle,
  mutedNoteStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  sectionTitleStyle,
  successBannerStyle,
} from '../../../theme.ts'
import { AdminShell } from '../../components/admin-shell.tsx'
import { SHIP_CONDITION_OPERATORS, SHIP_CONDITION_TYPE_GROUPS } from '../../condition-types.ts'

export interface AdmissionRulesAdminPageProps {
  role: string
  csrfToken: string
  rules: ClassAdmissionStandingRuleRow[]
  conditions: ClassAdmissionStandingRuleConditionRow[]
  message: string | null
  error: string | null
}

const formRowStyle = css({
  marginTop: '10px',
})

const badgeBaseStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  padding: '2px 8px',
  borderRadius: '999px',
  fontSize: '0.75rem',
  fontWeight: 600,
})

const ruleCardStyle = css({
  border: '1px solid #d9e2ec',
  borderRadius: '8px',
  padding: '14px',
  marginBottom: '12px',
  backgroundColor: '#ffffff',
})

const ruleHeaderStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'flex-start',
  gap: '12px',
  flexWrap: 'wrap',
  marginBottom: '8px',
})

const condBoxStyle = css({
  marginTop: '10px',
  padding: '10px 12px',
  borderRadius: '6px',
  backgroundColor: '#f8fafc',
  border: '1px solid #e2e8f0',
})

const condRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '8px',
  flexWrap: 'wrap',
  padding: '5px 0',
  borderBottom: '1px dashed #e2e8f0',
})

const inlineFormStyle = css({
  display: 'flex',
  gap: '6px',
  alignItems: 'center',
  flexWrap: 'wrap',
})

const compactInputStyle = css({
  padding: '5px 8px',
  border: '1px solid #cbd5e1',
  borderRadius: '5px',
  fontSize: '0.82rem',
  minWidth: '150px',
})

const compactNumInputStyle = css({
  padding: '5px 8px',
  border: '1px solid #cbd5e1',
  borderRadius: '5px',
  fontSize: '0.82rem',
  width: '68px',
})

const detailsPanelStyle = css({
  marginTop: '10px',
})

const detailsSummaryStyle = css({
  cursor: 'pointer',
  fontWeight: 600,
  fontSize: '0.85rem',
  color: '#0f4c81',
  marginBottom: '8px',
})

const badgeGroupStyle = css({
  display: 'flex',
  gap: '6px',
  flexWrap: 'wrap',
  alignItems: 'center',
})

export function AdmissionRulesAdminPage(handle: Handle<AdmissionRulesAdminPageProps>) {
  return () => {
    let props = handle.props
    let conditionsByRule = new Map<string, ClassAdmissionStandingRuleConditionRow[]>()
    for (let c of props.conditions) {
      let arr = conditionsByRule.get(c.standing_rule_id) ?? []
      arr.push(c)
      conditionsByRule.set(c.standing_rule_id, arr)
    }

    return (
      <AdminShell
        title="Class Admission Standing Rules"
        activeKey="admission-rules"
        role={props.role}
        breadcrumbs={[
          { label: 'Admin', href: routes.admin.index.href() },
          { label: 'Class Admission Standing Rules' },
        ]}
      >
        <p mix={mutedNoteStyle}>
          Layer 3 additive Society &amp; Flag Administration overlay rules evaluated on top of the immutable IACS
          PR1A/PR1C/PR1D/PR12/PR28 baseline. Ship-level applicability uses the unified 31-type condition engine (AND
          within each condition group, OR across groups; missing ship particulars fail-open with a verification warning).
        </p>

        {props.message ? <div mix={successBannerStyle}>{props.message}</div> : null}
        {props.error ? <div mix={alertBannerStyle}>{props.error}</div> : null}

        <section mix={panelCardStyle}>
          <h2 mix={sectionTitleStyle}>Create / Update Standing Overlay Rule</h2>
          <form method="post" action={routes.admin.admissionRules.upsert.href()}>
            <input type="hidden" name="_csrf" value={props.csrfToken} />

            <div mix={formGridStyle}>
              <label mix={fieldLabelStyle}>
                Rule Code
                <input
                  type="text"
                  name="rule_code"
                  required
                  maxLength={60}
                  placeholder="e.g. PA_PRE_ENTRY_10Y"
                  mix={inputFieldStyle}
                />
              </label>
              <label mix={fieldLabelStyle}>
                Entry Route
                <select name="entry_route" mix={inputFieldStyle}>
                  <option value="any">Any Entry Route</option>
                  <option value="pr1a">PR1A (Transfer of Class)</option>
                  <option value="pr1a_delivery">PR1A at Delivery</option>
                  <option value="pr1d">PR1D (Non-QSCS Entry)</option>
                  <option value="readmission">Readmission</option>
                  <option value="flag_change_only">Flag Change Only</option>
                  <option value="ho_review">HO Review</option>
                </select>
              </label>
              <label mix={fieldLabelStyle}>
                Statutory Route
                <select name="statutory_route" mix={inputFieldStyle}>
                  <option value="any">Any Statutory Route</option>
                  <option value="pr12">PR12 (Same Flag)</option>
                  <option value="pr28">PR28 (Change of Flag)</option>
                  <option value="none">None</option>
                </select>
              </label>
              <label mix={fieldLabelStyle}>
                Procedure / Circular
                <input
                  type="text"
                  name="procedure_code"
                  required
                  maxLength={20}
                  placeholder="e.g. PA-MMC / RINA-HQ"
                  mix={inputFieldStyle}
                />
              </label>
              <label mix={fieldLabelStyle}>
                Revision
                <input
                  type="text"
                  name="procedure_revision"
                  maxLength={20}
                  defaultValue="Society Policy"
                  mix={inputFieldStyle}
                />
              </label>
              <label mix={fieldLabelStyle}>
                Clause / Circular Ref
                <input
                  type="text"
                  name="clause_reference"
                  required
                  maxLength={60}
                  placeholder="e.g. MMC-156 §3.2"
                  mix={inputFieldStyle}
                />
              </label>
              <label mix={fieldLabelStyle}>
                Requirement Kind
                <select name="kind" mix={inputFieldStyle}>
                  <option value="flag_notification">Flag Notification</option>
                  <option value="document_review">Document Review</option>
                  <option value="record_review">Record Review</option>
                  <option value="plan_appraisal">Plan Appraisal</option>
                  <option value="class_survey">Class Survey</option>
                  <option value="statutory_survey">Statutory Survey</option>
                  <option value="overdue_clearance">Overdue Clearance</option>
                  <option value="condition_carryover">Condition Carryover</option>
                </select>
              </label>
              <label mix={fieldLabelStyle}>
                Blocks Stage
                <select name="blocks_stage" mix={inputFieldStyle}>
                  <option value="interim">Interim Certificate</option>
                  <option value="full_term">Full-Term Entry</option>
                  <option value="statutory_certificate">Statutory Certificate</option>
                  <option value="none">Informational (None)</option>
                </select>
              </label>
              <label mix={fieldLabelStyle}>
                Owner Department
                <select name="owner_department_type" mix={inputFieldStyle}>
                  <option value="ho_toca">HO TOCA</option>
                  <option value="plan_approval_centre">Plan Approval Centre</option>
                  <option value="local_office">Local Office</option>
                </select>
              </label>
              <label mix={fieldLabelStyle}>
                Responsible Party
                <select name="responsible_society" mix={inputFieldStyle}>
                  <option value="gaining">Gaining Society</option>
                  <option value="flag">Flag Administration</option>
                  <option value="owner">Shipowner</option>
                  <option value="losing">Losing Society</option>
                </select>
              </label>
              <label mix={fieldLabelStyle}>
                Mandatory
                <select name="mandatory" mix={inputFieldStyle}>
                  <option value="true">Yes (Blocking Gate)</option>
                  <option value="false">No (Advisory)</option>
                </select>
              </label>
              <label mix={fieldLabelStyle}>
                Effective From
                <input type="date" name="effective_from" mix={inputFieldStyle} />
              </label>
              <label mix={fieldLabelStyle}>
                Effective To (optional)
                <input type="date" name="effective_to" mix={inputFieldStyle} />
              </label>
            </div>

            <div mix={formRowStyle}>
              <label mix={fieldLabelStyle}>
                Blocker Description
                <textarea
                  name="description"
                  required
                  rows={2}
                  maxLength={1000}
                  placeholder="Describe the additive verification, inspection, or clearance required."
                  mix={inputFieldStyle}
                />
              </label>
            </div>
            <div mix={formGridStyle}>
              <label mix={fieldLabelStyle}>
                Evidence Required (optional)
                <input
                  type="text"
                  name="evidence_required"
                  maxLength={500}
                  placeholder="e.g. Flag Administration written confirmation"
                  mix={inputFieldStyle}
                />
              </label>
              <label mix={fieldLabelStyle}>
                Audit Reason
                <input
                  type="text"
                  name="reason"
                  required
                  maxLength={500}
                  placeholder="e.g. Implement Flag circular MMC-156"
                  mix={inputFieldStyle}
                />
              </label>
            </div>
            <div mix={formRowStyle}>
              <button type="submit" mix={primaryLinkButtonStyle}>Save Standing Rule</button>
            </div>
          </form>
        </section>

        <section mix={panelCardStyle}>
          <h2 mix={sectionTitleStyle}>Configured Standing Rules ({props.rules.length})</h2>
          {props.rules.length === 0 ? (
            <p mix={emptyStateStyle}>
              No standing overlay rules configured yet. Assessments currently run on the mandatory IACS baseline plus any
              case-specific Layer 2 custom blockers.
            </p>
          ) : (
            props.rules.map((rule) => {
              let ruleConds = conditionsByRule.get(rule.id) ?? []
              return (
                <article key={rule.id} mix={ruleCardStyle}>
                  <div mix={ruleHeaderStyle}>
                    <div>
                      <div mix={badgeGroupStyle}>
                        <strong mix={monoTextStyle}>{rule.rule_code}</strong>
                        <span mix={[badgeBaseStyle, rule.is_active ? badgeToneStyles.success : badgeToneStyles.neutral]}>
                          {rule.is_active ? 'Active' : 'Inactive'}
                        </span>
                        <span mix={[badgeBaseStyle, badgeToneStyles.info]}>
                          Route: {rule.entry_route} / {rule.statutory_route}
                        </span>
                        <span mix={[badgeBaseStyle, badgeToneStyles.warn]}>
                          Blocks: {rule.blocks_stage}
                        </span>
                        <span mix={[badgeBaseStyle, badgeToneStyles.neutral]}>
                          Owner: {rule.owner_department_type}
                        </span>
                      </div>
                      <div mix={mutedNoteStyle}>
                        {rule.procedure_code} ({rule.procedure_revision}) {rule.clause_reference} · {rule.kind} ·{' '}
                        Effective {rule.effective_from}{rule.effective_to ? ` → ${rule.effective_to}` : '+'}
                      </div>
                    </div>
                    <form
                      method="post"
                      action={routes.admin.admissionRules.toggle.href({ id: rule.id })}
                      mix={inlineFormStyle}
                    >
                      <input type="hidden" name="_csrf" value={props.csrfToken} />
                      <input type="hidden" name="is_active" value={rule.is_active ? 'false' : 'true'} />
                      <input
                        type="text"
                        name="reason"
                        required
                        maxLength={500}
                        placeholder={rule.is_active ? 'Reason to deactivate' : 'Reason to activate'}
                        mix={compactInputStyle}
                      />
                      <button type="submit" mix={compactSecondaryButtonStyle}>
                        {rule.is_active ? 'Deactivate' : 'Activate'}
                      </button>
                    </form>
                  </div>

                  <div>{rule.description}</div>
                  {rule.evidence_required ? (
                    <div mix={mutedNoteStyle}>Evidence: {rule.evidence_required}</div>
                  ) : null}

                  <div mix={condBoxStyle}>
                    <div mix={mutedNoteStyle}>
                      <strong>Ship Applicability Conditions</strong> (AND within group G#, OR across groups)
                    </div>
                    {ruleConds.length === 0 ? (
                      <div mix={mutedNoteStyle}>
                        No ship-level conditions — applies to all ships matching route ({rule.entry_route} /{' '}
                        {rule.statutory_route}).
                      </div>
                    ) : (
                      ruleConds.map((c) => (
                        <div key={c.id} mix={condRowStyle}>
                          <span mix={monoTextStyle}>
                            G{c.condition_group}: {c.condition_type} {c.condition_operator} {c.condition_value}
                          </span>
                          <form
                            method="post"
                            action={routes.admin.admissionRules.deleteCondition.href({ condId: String(c.id) })}
                            mix={inlineFormStyle}
                          >
                            <input type="hidden" name="_csrf" value={props.csrfToken} />
                            <input
                              type="text"
                              name="reason"
                              required
                              maxLength={500}
                              placeholder="Reason to remove"
                              mix={compactInputStyle}
                            />
                            <button type="submit" mix={compactDangerButtonStyle}>Remove</button>
                          </form>
                        </div>
                      ))
                    )}

                    <details mix={detailsPanelStyle}>
                      <summary mix={detailsSummaryStyle}>+ Add Ship Applicability Condition</summary>
                      <form
                        method="post"
                        action={routes.admin.admissionRules.addCondition.href({ id: rule.id })}
                        mix={inlineFormStyle}
                      >
                        <input type="hidden" name="_csrf" value={props.csrfToken} />
                        <label>
                          Group{' '}
                          <input
                            type="number"
                            name="condition_group"
                            min={1}
                            max={99}
                            defaultValue="1"
                            required
                            mix={compactNumInputStyle}
                          />
                        </label>
                        <select name="condition_type" required mix={inputFieldStyle}>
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
                        <select name="condition_operator" mix={inputFieldStyle}>
                          {SHIP_CONDITION_OPERATORS.map((op) => (
                            <option key={op} value={op}>{op}</option>
                          ))}
                        </select>
                        <input
                          type="text"
                          name="condition_value"
                          required
                          maxLength={200}
                          placeholder="Value (e.g. PA, 10, 500, true)"
                          mix={compactInputStyle}
                        />
                        <input
                          type="text"
                          name="reason"
                          required
                          maxLength={500}
                          placeholder="Audit reason"
                          mix={compactInputStyle}
                        />
                        <button type="submit" mix={primaryLinkButtonStyle}>Add Condition</button>
                      </form>
                    </details>
                  </div>
                </article>
              )
            })
          )}
        </section>
      </AdminShell>
    )
  }
}
