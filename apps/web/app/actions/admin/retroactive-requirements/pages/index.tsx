import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  CertificateTypeRow,
  FlagRow,
  MaritimeConventionRow,
  PlanApprovalTypeRow,
  RetroactiveRequirementConditionRow,
  RetroactiveRequirementFleetPreviewRow,
  RetroactiveRequirementRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'

import { routes } from '../../../../routes.ts'
import { AdminShell } from '../../components/admin-shell.tsx'
import {
  alertBannerStyle,
  badgeToneStyles,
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

export interface RetroactiveRequirementsAdminPageProps {
  role: string
  csrfToken: string
  requirements: RetroactiveRequirementRow[]
  selectedRequirement: RetroactiveRequirementRow | null
  selectedConditions: RetroactiveRequirementConditionRow[]
  previewRows: RetroactiveRequirementFleetPreviewRow[] | null
  flags: FlagRow[]
  conventions: MaritimeConventionRow[]
  surveyCatalog: SurveyAuditCatalogRow[]
  certificateTypes: CertificateTypeRow[]
  planApprovalTypes: PlanApprovalTypeRow[]
  message: string | null
  error: string | null
}

const formStackStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '1.15rem',
})

const fieldsetCardStyle = css({
  margin: 0,
  padding: '1rem 1.15rem 1.1rem',
  border: '1px solid var(--line)',
  borderRadius: '8px',
  backgroundColor: 'var(--panel-subtle)',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.85rem',
})

const fieldsetLegendStyle = css({
  padding: '0 0.45rem',
  fontSize: '0.78rem',
  fontWeight: 700,
  letterSpacing: '0.04em',
  textTransform: 'uppercase',
  color: 'var(--muted)',
})

const identityRowStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(14rem, 1fr) minmax(20rem, 2.6fr)',
  gap: '0.85rem',
  '@media (max-width: 720px)': {
    gridTemplateColumns: '1fr',
  },
})

const scheduleTopRowStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(12rem, 1fr) minmax(22rem, 2.6fr)',
  gap: '0.85rem',
  '@media (max-width: 720px)': {
    gridTemplateColumns: '1fr',
  },
})

const formGridThreeStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(14rem, 1fr))',
  gap: '0.85rem',
})

const formGridTwoStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(18rem, 1fr))',
  gap: '0.85rem',
})

const monoTextareaStyle = css({
  fontFamily: 'ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace',
  fontSize: '0.86rem',
  lineHeight: 1.5,
})

const dnfHintGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(16rem, 1fr))',
  gap: '0.35rem 1rem',
  marginTop: '0.35rem',
  padding: '0.6rem 0.75rem',
  borderRadius: '6px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
  fontSize: '0.78rem',
  color: 'var(--muted)',
})

const formActionsBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.65rem',
  paddingTop: '0.85rem',
  borderTop: '1px solid var(--line)',
})

const inlineFormStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.5rem',
})

const stackedStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '1rem',
})

function statusTone(status: RetroactiveRequirementRow['status']) {
  switch (status) {
    case 'published':
      return badgeToneStyles.success
    case 'draft':
      return badgeToneStyles.warn
    case 'withdrawn':
      return badgeToneStyles.danger
    default:
      return badgeToneStyles.neutral
  }
}

function formatConditionsText(conditions: RetroactiveRequirementConditionRow[]): string {
  return conditions
    .map((c) => `${c.condition_group}|${c.condition_type}|${c.condition_operator}|${c.condition_value}`)
    .join('\n')
}

export function RetroactiveRequirementsAdminPage(handle: Handle<RetroactiveRequirementsAdminPageProps>) {
  return () => {
    let {
      role,
      csrfToken,
      requirements,
      selectedRequirement,
      selectedConditions,
      previewRows,
      flags,
      conventions,
      surveyCatalog,
      certificateTypes,
      planApprovalTypes,
      message,
      error,
    } = handle.props
    let publishedCount = requirements.filter((r) => r.status === 'published').length
    let draftCount = requirements.filter((r) => r.status === 'draft').length
    let totalApplicable = requirements.reduce((acc, r) => acc + (r.applicable_count ?? 0), 0)
    let totalOverdue = requirements.reduce((acc, r) => acc + (r.overdue_count ?? 0), 0)

    let editingDraft = selectedRequirement?.status === 'draft' ? selectedRequirement : null

    return (
      <AdminShell
        title="Retroactive Requirements Catalog"
        role={role}
        activeKey="retroactive-requirements"
      >
        <div mix={[stackedStyle]}>
          {message ? <div mix={[successBannerStyle]}>{message}</div> : null}
          {error ? <div mix={[alertBannerStyle]}>{error}</div> : null}

          <div mix={[kpiGridStyle]}>
            <div mix={[kpiCardStyle]}>
              <span mix={[kpiLabelStyle]}>Published Rules</span>
              <span mix={[kpiValueStyle]}>{publishedCount}</span>
            </div>
            <div mix={[kpiCardStyle]}>
              <span mix={[kpiLabelStyle]}>Draft Rules</span>
              <span mix={[kpiValueStyle]}>{draftCount}</span>
            </div>
            <div mix={[kpiCardStyle]}>
              <span mix={[kpiLabelStyle]}>Applicable Ship Obligations</span>
              <span mix={[kpiValueStyle]}>{totalApplicable}</span>
            </div>
            <div mix={[kpiCardStyle]}>
              <span mix={[kpiLabelStyle]}>Overdue Across Fleet</span>
              <span mix={[kpiValueStyle]}>{totalOverdue}</span>
            </div>
          </div>

          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h2 mix={[sectionTitleStyle]}>Retroactive Requirements</h2>
              <div mix={[inlineFormStyle]}>
                <span mix={[countPillStyle]}>{requirements.length} total</span>
                {selectedRequirement ? (
                  <a href={routes.admin.retroactiveRequirements.index.href()} mix={[secondaryLinkButtonStyle]}>
                    New Draft Rule
                  </a>
                ) : null}
              </div>
            </div>

            {requirements.length === 0 ? (
              <div mix={[emptyStateStyle]}>
                No retroactive requirements authored yet. Create a draft rule below.
              </div>
            ) : (
              <div mix={[tableRegionStyle]}>
                <table mix={[dataTableStyle]}>
                  <thead mix={[tableHeadStyle]}>
                    <tr>
                      <th mix={[tableThStyle]}>Code & Title</th>
                      <th mix={[tableThStyle]}>Authority / Ref</th>
                      <th mix={[tableThStyle]}>Effective / Due Rule</th>
                      <th mix={[tableThStyle]}>Status</th>
                      <th mix={[tableThStyle]}>Fleet Progress</th>
                      <th mix={[tableThStyle]}>Actions</th>
                    </tr>
                  </thead>
                  <tbody>
                    {requirements.map((req) => {
                      let detailHref = `${routes.admin.retroactiveRequirements.index.href()}?req_id=${encodeURIComponent(req.id)}`
                      let previewHref = `${detailHref}&preview=1`
                      return (
                        <tr key={req.id} mix={[tableTrStyle]}>
                          <td mix={[tableTdStyle]}>
                            <div mix={[monoTextStyle]}>{req.code}</div>
                            <div>{req.title}</div>
                          </td>
                          <td mix={[tableTdStyle]}>
                            <div>
                              {req.source_authority.toUpperCase()} · {req.requirement_category}
                              {req.flag_code ? ` (${req.flag_code})` : ''}
                            </div>
                            <div mix={[hintTextStyle]}>{req.regulatory_reference}</div>
                          </td>
                          <td mix={[tableTdStyle]}>
                            <div>{req.effective_date}</div>
                            <div mix={[hintTextStyle]}>
                              {req.due_rule_type}
                              {req.due_survey_catalog_code ? ` (${req.due_survey_catalog_code})` : ''}
                              {req.fixed_due_date ? ` (${req.fixed_due_date})` : ''}
                              {req.not_later_than_date ? ` · NLT ${req.not_later_than_date}` : ''}
                            </div>
                          </td>
                          <td mix={[tableTdStyle]}>
                            <span mix={[statusTone(req.status)]}>{req.status}</span>
                          </td>
                          <td mix={[tableTdStyle]}>
                            <span>
                              {req.closed_count}/{req.applicable_count} closed
                            </span>
                            {req.overdue_count > 0 ? (
                              <div>
                                <span mix={[badgeToneStyles.danger]}>{req.overdue_count} overdue</span>
                              </div>
                            ) : null}
                          </td>
                          <td mix={[tableTdStyle]}>
                            <div mix={[inlineFormStyle]}>
                              <a href={detailHref} mix={[secondaryLinkButtonStyle]}>
                                {req.status === 'draft' ? 'Edit / Governance' : 'Inspect'}
                              </a>
                              <a href={previewHref} mix={[primaryLinkButtonStyle]}>
                                Preview Fleet
                              </a>
                            </div>
                          </td>
                        </tr>
                      )
                    })}
                  </tbody>
                </table>
              </div>
            )}
          </section>

          {selectedRequirement ? (
            <section mix={[panelCardStyle]}>
              <div mix={[sectionHeaderRowStyle]}>
                <h2 mix={[sectionTitleStyle]}>
                  Governance & Rollout — {selectedRequirement.code}
                </h2>
                <span mix={[statusTone(selectedRequirement.status)]}>{selectedRequirement.status}</span>
              </div>

              <div mix={[inlineFormStyle]}>
                {selectedRequirement.status === 'draft' ? (
                  <form method="post" action={routes.admin.retroactiveRequirements.publish.href()} mix={[inlineFormStyle]}>
                    <input type="hidden" name="_csrf" value={csrfToken} />
                    <input type="hidden" name="req_id" value={selectedRequirement.id} />
                    <input
                      type="text"
                      name="reason"
                      required
                      minLength={5}
                      placeholder="Four-eyes approval reason (min 5 chars)"
                      mix={[inputFieldStyle]}
                    />
                    <button type="submit" mix={[primaryLinkButtonStyle]}>
                      Approve & Publish (Four-Eyes)
                    </button>
                  </form>
                ) : null}

                {selectedRequirement.status === 'published' ? (
                  <form method="post" action={routes.admin.retroactiveRequirements.rollout.href()} mix={[inlineFormStyle]}>
                    <input type="hidden" name="_csrf" value={csrfToken} />
                    <input type="hidden" name="req_id" value={selectedRequirement.id} />
                    <button type="submit" mix={[primaryLinkButtonStyle]}>
                      Roll Out to Matching Fleet
                    </button>
                  </form>
                ) : null}

                {selectedRequirement.status === 'draft' || selectedRequirement.status === 'published' ? (
                  <form method="post" action={routes.admin.retroactiveRequirements.withdraw.href()} mix={[inlineFormStyle]}>
                    <input type="hidden" name="_csrf" value={csrfToken} />
                    <input type="hidden" name="req_id" value={selectedRequirement.id} />
                    <select name="status" mix={[inputFieldStyle]}>
                      <option value="withdrawn">Withdraw</option>
                      <option value="superseded">Supersede</option>
                    </select>
                    <input
                      type="text"
                      name="reason"
                      required
                      minLength={5}
                      placeholder="Withdrawal / supersession reason"
                      mix={[inputFieldStyle]}
                    />
                    <button type="submit" mix={[compactDangerButtonStyle]}>
                      Apply
                    </button>
                  </form>
                ) : null}
              </div>

              {previewRows ? (
                <div mix={[tableRegionStyle]}>
                  <h3>Fleet Impact Preview ({previewRows.length} matching active vessels)</h3>
                  {previewRows.length === 0 ? (
                    <div mix={[emptyStateStyle]}>No active vessels currently match these applicability rules.</div>
                  ) : (
                    <table mix={[dataTableStyle]}>
                      <thead mix={[tableHeadStyle]}>
                        <tr>
                          <th mix={[tableThStyle]}>Vessel</th>
                          <th mix={[tableThStyle]}>Flag / Type / GT</th>
                          <th mix={[tableThStyle]}>Keel Laid</th>
                          <th mix={[tableThStyle]}>Computed Due Date</th>
                          <th mix={[tableThStyle]}>Status</th>
                          <th mix={[tableThStyle]}>Match Reason</th>
                        </tr>
                      </thead>
                      <tbody>
                        {previewRows.map((row) => (
                          <tr key={row.ship_id} mix={[tableTrStyle]}>
                            <td mix={[tableTdStyle]}>
                              <a href={routes.ships.detail.href({ id: row.ship_id })}>
                                {row.ship_name} ({row.imo_number})
                              </a>
                            </td>
                            <td mix={[tableTdStyle]}>
                              {row.flag_code} · {row.type_iacs} · {row.gross_tonnage ?? '—'} GT
                            </td>
                            <td mix={[tableTdStyle]}>{row.keel_laid_date ?? '—'}</td>
                            <td mix={[tableTdStyle]}>
                              {row.computed_due_date ?? '—'}
                              {row.due_survey_catalog_code ? ` (${row.due_survey_catalog_code})` : ''}
                            </td>
                            <td mix={[tableTdStyle]}>
                              {row.already_assigned ? (
                                <span mix={[badgeToneStyles.info]}>{row.current_applicability_status ?? 'assigned'}</span>
                              ) : (
                                <span mix={[badgeToneStyles.warn]}>pending rollout</span>
                              )}
                            </td>
                            <td mix={[tableTdStyle]}>{row.match_reason}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  )}
                </div>
              ) : null}
            </section>
          ) : null}

          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h2 mix={[sectionTitleStyle]}>
                {editingDraft ? `Edit Draft Rule: ${editingDraft.code}` : 'Author New Draft Retroactive Requirement'}
              </h2>
            </div>

            <form method="post" action={routes.admin.retroactiveRequirements.save.href()} mix={[formStackStyle]}>
              <input type="hidden" name="_csrf" value={csrfToken} />
              {editingDraft ? <input type="hidden" name="id" value={editingDraft.id} /> : null}

              <fieldset mix={[fieldsetCardStyle]}>
                <legend mix={[fieldsetLegendStyle]}>1. Rule Identity</legend>
                <div mix={[identityRowStyle]}>
                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="rr-code">Code *</label>
                    <input
                      id="rr-code"
                      name="code"
                      type="text"
                      required
                      defaultValue={editingDraft?.code ?? ''}
                      placeholder="IMO-MSC.532(107)-PFOS"
                      mix={[inputFieldStyle]}
                    />
                  </div>
                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="rr-title">Subject *</label>
                    <input
                      id="rr-title"
                      name="title"
                      type="text"
                      required
                      defaultValue={editingDraft?.title ?? ''}
                      placeholder="Prohibition of PFOS fire-extinguishing media"
                      mix={[inputFieldStyle]}
                    />
                  </div>
                </div>
              </fieldset>

              <fieldset mix={[fieldsetCardStyle]}>
                <legend mix={[fieldsetLegendStyle]}>2. Regulatory Basis</legend>
                <div mix={[formGridThreeStyle]}>
                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="rr-authority">Source Authority *</label>
                    <select id="rr-authority" name="source_authority" required mix={[inputFieldStyle]} defaultValue={editingDraft?.source_authority ?? 'imo'}>
                      <option value="imo">IMO Resolution / Convention</option>
                      <option value="iacs">IACS Unified Requirement</option>
                      <option value="flag">Flag Administration Circular</option>
                      <option value="class_rule">Class Rule Amendment</option>
                    </select>
                  </div>
                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="rr-category">Category *</label>
                    <select id="rr-category" name="requirement_category" required mix={[inputFieldStyle]} defaultValue={editingDraft?.requirement_category ?? 'statutory'}>
                      <option value="statutory">Statutory</option>
                      <option value="class">Class</option>
                    </select>
                  </div>
                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="rr-ref">Regulatory Reference *</label>
                    <input
                      id="rr-ref"
                      name="regulatory_reference"
                      type="text"
                      required
                      defaultValue={editingDraft?.regulatory_reference ?? ''}
                      placeholder="SOLAS II-2/10.11, Res. MSC.532(107)"
                      mix={[inputFieldStyle]}
                    />
                  </div>
                </div>
                <div mix={[formGridTwoStyle]}>
                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="rr-conv">Convention (optional)</label>
                    <select id="rr-conv" name="convention_code" mix={[inputFieldStyle]} defaultValue={editingDraft?.convention_code ?? ''}>
                      <option value="">— None (Class / Non-Convention) —</option>
                      {conventions.map((c) => (
                        <option key={c.code} value={c.code}>
                          {c.short_name} ({c.code})
                        </option>
                      ))}
                    </select>
                  </div>
                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="rr-flag">Specific Flag (optional)</label>
                    <select id="rr-flag" name="flag_code" mix={[inputFieldStyle]} defaultValue={editingDraft?.flag_code ?? ''}>
                      <option value="">— All Flags —</option>
                      {flags.map((f) => (
                        <option key={f.code} value={f.code}>
                          {f.name} ({f.code})
                        </option>
                      ))}
                    </select>
                  </div>
                </div>
              </fieldset>

              <fieldset mix={[fieldsetCardStyle]}>
                <legend mix={[fieldsetLegendStyle]}>3. Compliance Schedule &amp; Due-Date Rule</legend>
                <div mix={[scheduleTopRowStyle]}>
                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="rr-eff">Effective Date *</label>
                    <input
                      id="rr-eff"
                      name="effective_date"
                      type="date"
                      required
                      defaultValue={editingDraft?.effective_date ?? ''}
                      mix={[inputFieldStyle]}
                    />
                  </div>
                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="rr-due-rule">Due-Date Rule *</label>
                    <select id="rr-due-rule" name="due_rule_type" required mix={[inputFieldStyle]} defaultValue={editingDraft?.due_rule_type ?? 'first_survey_any_on_or_after'}>
                      <option value="first_survey_any_on_or_after">First Survey of Affected Certs (Annual/Int./Per./Renewal — MSC.1/Circ.1290)</option>
                      <option value="first_intermediate_or_renewal_on_or_after">First Intermediate or Renewal Survey of Affected Certs</option>
                      <option value="first_survey_on_or_after">First Specific Survey On/After Effective Date</option>
                      <option value="next_drydock_on_or_after">Next Dry-Docking On/After Effective Date</option>
                      <option value="fixed_date">Fixed Calendar Date</option>
                      <option value="immediate">Immediate (Effective Date)</option>
                    </select>
                  </div>
                </div>
                <div mix={[formGridThreeStyle]}>
                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="rr-due-survey">Due Survey Catalog (for Specific Survey)</label>
                    <select id="rr-due-survey" name="due_survey_catalog_id" mix={[inputFieldStyle]} defaultValue={editingDraft?.due_survey_catalog_id?.toString() ?? ''}>
                      <option value="">— Auto / Not applicable —</option>
                      {surveyCatalog.map((s) => (
                        <option key={s.id} value={String(s.id)}>
                          {s.code} — {s.name}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="rr-fixed-due">Fixed Due Date (for Fixed Date rule)</label>
                    <input
                      id="rr-fixed-due"
                      name="fixed_due_date"
                      type="date"
                      defaultValue={editingDraft?.fixed_due_date ?? ''}
                      mix={[inputFieldStyle]}
                    />
                  </div>
                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="rr-nlt">Not Later Than (Cap Date)</label>
                    <input
                      id="rr-nlt"
                      name="not_later_than_date"
                      type="date"
                      defaultValue={editingDraft?.not_later_than_date ?? ''}
                      mix={[inputFieldStyle]}
                    />
                  </div>
                </div>
              </fieldset>

              <fieldset mix={[fieldsetCardStyle]}>
                <legend mix={[fieldsetLegendStyle]}>4. Technical Scope &amp; Affected Certificates</legend>
                <div mix={[formGridTwoStyle]}>
                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="rr-plan-type">Plan Approval Type (optional)</label>
                    <select id="rr-plan-type" name="plan_approval_type_code" mix={[inputFieldStyle]} defaultValue={editingDraft?.plan_approval_type_code ?? ''}>
                      <option value="">— Not required —</option>
                      {planApprovalTypes.map((pt) => (
                        <option key={pt.code} value={pt.code}>
                          {pt.code} — {pt.name}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="rr-certs">Affected Certificate Codes (comma-separated)</label>
                    <input
                      id="rr-certs"
                      name="certificate_codes"
                      type="text"
                      defaultValue={editingDraft?.affected_certificate_codes?.join(', ') ?? ''}
                      placeholder={certificateTypes.slice(0, 4).map((c) => c.code).join(', ')}
                      mix={[inputFieldStyle]}
                    />
                  </div>
                </div>
                <div mix={[fieldGroupStyle]}>
                  <label mix={[fieldLabelStyle]} for="rr-desc">Requirement Description *</label>
                  <textarea
                    id="rr-desc"
                    name="description"
                    required
                    rows={3}
                    defaultValue={editingDraft?.description ?? ''}
                    mix={[inputFieldStyle]}
                  />
                </div>
                <div mix={[fieldGroupStyle]}>
                  <label mix={[fieldLabelStyle]} for="rr-guide">Surveyor Verification Guidance</label>
                  <textarea
                    id="rr-guide"
                    name="verification_guidance"
                    rows={2}
                    defaultValue={editingDraft?.verification_guidance ?? ''}
                    mix={[inputFieldStyle]}
                  />
                </div>
              </fieldset>

              <fieldset mix={[fieldsetCardStyle]}>
                <legend mix={[fieldsetLegendStyle]}>5. DNF Applicability Conditions</legend>
                <div mix={[fieldGroupStyle]}>
                  <label mix={[fieldLabelStyle]} for="rr-conds">
                    Conditions (one per line: group|type|operator|value — same group = AND, different groups = OR)
                  </label>
                  <textarea
                    id="rr-conds"
                    name="conditions_text"
                    rows={4}
                    defaultValue={editingDraft ? formatConditionsText(selectedConditions) : ''}
                    placeholder={'1|vessel_type_iacs|eq|BC\n1|gt_gte|eq|500\n1|keel_laid_before|eq|2026-01-01'}
                    mix={[inputFieldStyle, monoTextareaStyle]}
                  />
                  <div mix={[dnfHintGridStyle]}>
                    <div><strong>Operators:</strong> eq, neq, in, not_in</div>
                    <div><strong>Vessel &amp; Flag:</strong> vessel_type_iacs, vessel_type_mms, flag_code</div>
                    <div><strong>Tonnage &amp; Length:</strong> gt_gte, gt_lt, dwt_gte, dwt_lt, length_gte, length_lt, length_oa_gte, length_oa_lt</div>
                    <div><strong>Dates &amp; Age:</strong> keel_laid_*, contract_date_*, build_date_*, ship_age_gte, ship_age_lt</div>
                    <div><strong>Class &amp; Breakdown:</strong> notation_code, certificate_code, space_type, equipment_type</div>
                    <div><strong>Statutory &amp; Ops:</strong> is_international_voyage, is_commercial, is_inland_waterway, max_passengers_gt, max_passengers_lte, certified_persons_gt, has_ballast_water_tanks, is_self_propelled, propulsion_power_kw_gt</div>
                  </div>
                </div>
              </fieldset>

              <div mix={[formActionsBarStyle]}>
                <button type="submit" mix={[primaryLinkButtonStyle]}>
                  {editingDraft ? 'Update Draft Rule' : 'Save Draft Rule'}
                </button>
                {editingDraft ? (
                  <a href={routes.admin.retroactiveRequirements.index.href()} mix={[compactSecondaryButtonStyle]}>
                    Cancel Edit
                  </a>
                ) : null}
              </div>
            </form>
          </section>
        </div>
      </AdminShell>
    )
  }
}
