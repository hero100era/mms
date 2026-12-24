import type { Handle } from 'remix/component'
import type {
  CertificateDocumentOutcomeRow,
  CertificateTypeRow,
  FlagCertMatrixRow,
  FlagPlanMatrixRow,
  FlagRow,
  FlagSurveyMatrixRow,
  PlanApprovalTypeRow,
  RoDelegationInstrumentRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'
import { routes } from '../../../../routes.ts'
import {
  emptyStateStyle,
  monoTextStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  subMetaStyle,
  tableHeadStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableTrStyle,
} from '../../../theme.ts'
import {
  PLAN_CATEGORIES,
  SURVEY_COLUMNS,
  agreementBarStyle,
  badgeActiveStyle,
  badgeBaseStyle,
  badgeDangerStyle,
  badgeDraftStyle,
  badgeNationalStyle,
  badgePendingStyle,
  compactNumberStyle,
  compactOutcomeSelectStyle,
  compactSelectStyle,
  fieldStyle,
  formGridStyle,
  getStatusBadgeStyle,
  inlineFormStyle,
  inputStyle,
  legendStyle,
  matrixCertCellStyle,
  matrixPanelStyle,
  matrixTableRegionStyle,
  matrixTableStyle,
  matrixTdStyle,
  matrixThStyle,
  matrixWrapperStyle,
  nationalFormCardStyle,
  nationalFormTitleStyle,
  tabBarStyle,
  tabHref,
  type MatrixGridTab,
} from './shared.ts'

export interface FlagDelegationsMatrixTabProps {
  csrf: string
  activeGrid: MatrixGridTab
  flags: FlagRow[]
  outcomes: CertificateDocumentOutcomeRow[]
  instruments: RoDelegationInstrumentRow[]
  selectedFlag: string
  selectedInstrument: RoDelegationInstrumentRow | null
  isDraft: boolean
  activeFlagCode: string
  flagPartyMap: Map<string, string>
  certMatrices: FlagCertMatrixRow[]
  surveyMatrices: FlagSurveyMatrixRow[]
  planMatrices: FlagPlanMatrixRow[]
  certMatrixMap: Map<string, FlagCertMatrixRow>
  surveyMatrixMap: Map<number, FlagSurveyMatrixRow>
  planMatrixMap: Map<string, FlagPlanMatrixRow>
  statutoryCertTypes: CertificateTypeRow[]
  scopedPlanTypes: PlanApprovalTypeRow[]
  surveyRows: Array<{
    key: string
    label: string
    subtitle: string | null
    isNational: boolean
    items: SurveyAuditCatalogRow[]
  }>
}

export function FlagDelegationsMatrixTab(handle: Handle<FlagDelegationsMatrixTabProps>) {
  return () => {
    let {
      csrf,
      activeGrid,
      flags,
      outcomes,
      instruments,
      selectedFlag,
      selectedInstrument,
      isDraft,
      activeFlagCode,
      flagPartyMap,
      certMatrices,
      surveyMatrices,
      planMatrices,
      certMatrixMap,
      surveyMatrixMap,
      planMatrixMap,
      statutoryCertTypes,
      scopedPlanTypes,
      surveyRows,
    } = handle.props

    return (
          <div mix={matrixWrapperStyle}>
            {/* Flag & Agreement Selector + Create New Draft Agreement */}
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>1. Select Flag &amp; RO Agreement</h2>
                <form method="get" action={routes.admin.flagDelegations.index.href()} mix={inlineFormStyle}>
                  <input type="hidden" name="tab" value="matrix" />
                  <input type="hidden" name="grid" value={activeGrid} />
                  <select name="flag" mix={inputStyle} value={selectedFlag}>
                    <option value="">All flags</option>
                    {flags.map((f) => (
                      <option value={f.code} selected={selectedFlag === f.code}>
                        {f.code} — {f.name}
                      </option>
                    ))}
                  </select>
                  {instruments.length > 0 ? (
                    <select name="instrument_id" mix={inputStyle} value={selectedInstrument?.id || ''}>
                      {instruments.map((inst) => (
                        <option value={inst.id} selected={selectedInstrument?.id === inst.id}>
                          {inst.flag_code} · {inst.reference_no} v{inst.version_no} ({inst.status})
                        </option>
                      ))}
                    </select>
                  ) : null}
                  <button type="submit" mix={secondaryLinkButtonStyle}>
                    Load
                  </button>
                </form>
              </div>

              {selectedInstrument ? (
                <div mix={agreementBarStyle}>
                  <div>
                    <div>
                      <strong>
                        {selectedInstrument.flag_code} — {selectedInstrument.reference_no}
                      </strong>{' '}
                      (v{selectedInstrument.version_no}) · {selectedInstrument.title}{' '}
                      <span mix={[badgeBaseStyle, getStatusBadgeStyle(selectedInstrument.status)]}>
                        {selectedInstrument.status}
                      </span>
                    </div>
                    <div mix={subMetaStyle}>
                      Configured: {selectedInstrument.cert_matrix_count} certificates ·{' '}
                      {selectedInstrument.survey_matrix_count} surveys · {selectedInstrument.plan_matrix_count} plans
                      {selectedInstrument.signed_date ? ` · Signed ${selectedInstrument.signed_date}` : ''}
                    </div>
                  </div>
                  <div mix={inlineFormStyle}>
                    {selectedInstrument.status === 'draft' ? (
                      <form method="post" action={routes.admin.flagDelegations.instrumentSubmit.href()} mix={inlineFormStyle}>
                        <input type="hidden" name="_csrf" value={csrf} />
                        <input type="hidden" name="id" value={selectedInstrument.id} />
                        <input type="hidden" name="flag" value={selectedInstrument.flag_code} />
                        <button type="submit" mix={primaryLinkButtonStyle}>
                          Submit Matrix for Approval
                        </button>
                      </form>
                    ) : null}
                    {selectedInstrument.status === 'pending_review' ? (
                      <form method="post" action={routes.admin.flagDelegations.instrumentApprove.href()} mix={inlineFormStyle}>
                        <input type="hidden" name="_csrf" value={csrf} />
                        <input type="hidden" name="id" value={selectedInstrument.id} />
                        <input type="hidden" name="flag" value={selectedInstrument.flag_code} />
                        <button type="submit" mix={primaryLinkButtonStyle}>
                          Approve &amp; Activate (Four-Eyes)
                        </button>
                      </form>
                    ) : null}
                    {selectedInstrument.status === 'active' ? (
                      <form method="post" action={routes.admin.flagDelegations.instrumentSuspend.href()} mix={inlineFormStyle}>
                        <input type="hidden" name="_csrf" value={csrf} />
                        <input type="hidden" name="id" value={selectedInstrument.id} />
                        <input type="hidden" name="flag" value={selectedInstrument.flag_code} />
                        <input name="reason" placeholder="Suspension reason" required mix={inputStyle} />
                        <button type="submit" mix={secondaryLinkButtonStyle}>
                          Suspend
                        </button>
                      </form>
                    ) : null}
                  </div>
                </div>
              ) : (
                <div mix={emptyStateStyle}>
                  No RO Agreement found for this flag yet. Create a draft RO Agreement below to configure its 3
                  authorization grids.
                </div>
              )}

              <details>
                <summary mix={subMetaStyle}>+ Create New RO Agreement Draft (or Clone Active Revision)</summary>
                <form method="post" action={routes.admin.flagDelegations.instrumentCreate.href()}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <div mix={formGridStyle}>
                    <label mix={fieldStyle}>
                      <span>Flag</span>
                      <select name="flag_code" required mix={inputStyle}>
                        <option value="">Select flag</option>
                        {flags.map((f) => (
                          <option value={f.code} selected={selectedFlag === f.code}>
                            {f.code} — {f.name}
                          </option>
                        ))}
                      </select>
                    </label>
                    <label mix={fieldStyle}>
                      <span>Instrument Type</span>
                      <select name="instrument_type" required mix={inputStyle}>
                        <option value="ro_agreement">RO Agreement</option>
                        <option value="addendum">Addendum</option>
                        <option value="circular">Flag Circular</option>
                        <option value="authorization_letter">Authorization Letter</option>
                      </select>
                    </label>
                    <label mix={fieldStyle}>
                      <span>Reference No.</span>
                      <input name="reference_no" required placeholder="e.g. RO-PA-2026" mix={inputStyle} />
                    </label>
                    <label mix={fieldStyle}>
                      <span>Title</span>
                      <input name="title" required placeholder="RO Delegation Agreement" mix={inputStyle} />
                    </label>
                    <label mix={fieldStyle}>
                      <span>Signed Date</span>
                      <input name="signed_date" type="date" mix={inputStyle} />
                    </label>
                    <label mix={fieldStyle}>
                      <span>Clone Existing Matrix (Optional)</span>
                      <select name="supersedes_id" mix={inputStyle}>
                        <option value="">Start blank</option>
                        {instruments.map((inst) => (
                          <option value={inst.id}>
                            Clone {inst.flag_code} {inst.reference_no} v{inst.version_no} ({inst.status})
                          </option>
                        ))}
                      </select>
                    </label>
                  </div>
                  <button type="submit" mix={primaryLinkButtonStyle}>
                    Create Draft Agreement
                  </button>
                </form>
              </details>
            </section>

            {/* 3-Grid Sub-Tabs */}
            {selectedInstrument ? (
              <section mix={[panelCardStyle, matrixPanelStyle]}>
                <div mix={tabBarStyle}>
                  <a
                    href={tabHref('matrix', {
                      flag: selectedInstrument.flag_code,
                      instrument_id: selectedInstrument.id,
                      grid: 'certificates',
                    })}
                    mix={activeGrid === 'certificates' ? primaryLinkButtonStyle : secondaryLinkButtonStyle}
                  >
                    Grid 1: Certificates ({certMatrices.length})
                  </a>
                  <a
                    href={tabHref('matrix', {
                      flag: selectedInstrument.flag_code,
                      instrument_id: selectedInstrument.id,
                      grid: 'surveys',
                    })}
                    mix={activeGrid === 'surveys' ? primaryLinkButtonStyle : secondaryLinkButtonStyle}
                  >
                    Grid 2: Surveys &amp; Audits ({surveyMatrices.length})
                  </a>
                  <a
                    href={tabHref('matrix', {
                      flag: selectedInstrument.flag_code,
                      instrument_id: selectedInstrument.id,
                      grid: 'plans',
                    })}
                    mix={activeGrid === 'plans' ? primaryLinkButtonStyle : secondaryLinkButtonStyle}
                  >
                    Grid 3: Drawings &amp; Plans ({planMatrices.length})
                  </a>
                </div>

                {!isDraft ? (
                  <p mix={subMetaStyle}>
                    This agreement is <strong>{selectedInstrument.status}</strong> (read-only). To modify authorizations,
                    create a new draft revision cloning this agreement above.
                  </p>
                ) : null}

                {/* GRID 1: CERTIFICATES MATRIX */}
                {activeGrid === 'certificates' ? (
                  <form method="post" action={routes.admin.flagDelegations.certMatrixSave.href()}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="instrument_id" value={selectedInstrument.id} />
                    <input type="hidden" name="flag" value={selectedInstrument.flag_code} />
                    <div mix={sectionHeaderRowStyle}>
                      <h3 mix={sectionTitleStyle}>
                        Certificates Authorization Matrix ({selectedInstrument.flag_code})
                      </h3>
                      {isDraft ? (
                        <button type="submit" mix={primaryLinkButtonStyle}>
                          Save Certificates Matrix
                        </button>
                      ) : null}
                    </div>
                    <div mix={legendStyle}>
                      Legend: <strong>—</strong> None · <strong>Full</strong> RO Delegated · <strong>Case</strong>{' '}
                      Case-by-Case · <strong>Admin</strong> Flag Admin Only (Survey Recommendation)
                    </div>
                    <div mix={matrixTableRegionStyle}>
                      <table mix={matrixTableStyle}>
                        <thead mix={tableHeadStyle}>
                          <tr>
                            <th mix={matrixThStyle}>Cert Type</th>
                            <th mix={matrixThStyle}>Convention</th>
                            <th mix={matrixThStyle}>Doc Issued</th>
                            <th mix={matrixThStyle}>Full-Term</th>
                            <th mix={matrixThStyle}>Short / Int.</th>
                            <th mix={matrixThStyle}>Cond.</th>
                            <th mix={matrixThStyle}>Endorse</th>
                            <th mix={matrixThStyle}>Extend</th>
                            <th mix={matrixThStyle}>Exempt.</th>
                            <th mix={matrixThStyle}>Mos.</th>
                          </tr>
                        </thead>
                        <tbody>
                          {statutoryCertTypes.map((ct) => {
                            let row = certMatrixMap.get(ct.code)
                            let convCode = row?.convention_code || ct.convention_code || null
                            let partyStatus = convCode ? flagPartyMap.get(convCode) || 'unknown' : null
                            let defaultOutcome =
                              row?.document_outcome_code ||
                              (partyStatus === 'non_party' || partyStatus === 'denounced' ? 'SOC' : 'CONVENTION_CERT')

                            return (
                              <tr mix={tableTrStyle}>
                                <td mix={matrixCertCellStyle}>
                                  <input type="hidden" name="cert_code" value={ct.code} />
                                  <strong mix={monoTextStyle}>{ct.code}</strong>{' '}
                                  {ct.flag_code ? (
                                    <span mix={[badgeBaseStyle, badgeNationalStyle]}>National</span>
                                  ) : null}
                                  <div mix={subMetaStyle}>{ct.description}</div>
                                </td>
                                <td mix={matrixTdStyle}>
                                  {convCode ? (
                                    <div>
                                      <div mix={monoTextStyle}>{convCode}</div>
                                      <span mix={[badgeBaseStyle, getStatusBadgeStyle(partyStatus || 'unknown')]}>
                                        {partyStatus === 'territorial_extension' ? 'ext.' : partyStatus}
                                      </span>
                                    </div>
                                  ) : (
                                    <span mix={subMetaStyle}>—</span>
                                  )}
                                </td>
                                <td mix={matrixTdStyle}>
                                  <select
                                    name={`outcome__${ct.code}`}
                                    mix={compactOutcomeSelectStyle}
                                    disabled={!isDraft}
                                  >
                                    {outcomes.map((o) => (
                                      <option value={o.code} selected={defaultOutcome === o.code}>
                                        {o.code}
                                      </option>
                                    ))}
                                  </select>
                                </td>
                                {(
                                  [
                                    ['full_term', row?.full_term_auth || 'none'],
                                    ['short_term', row?.short_term_auth || 'none'],
                                    ['conditional', row?.conditional_auth || 'none'],
                                    ['endorse', row?.endorse_auth || 'none'],
                                    ['extend', row?.extend_auth || 'none'],
                                    ['exemption', row?.exemption_auth || 'none'],
                                  ] as const
                                ).map(([field, val]) => (
                                  <td mix={matrixTdStyle}>
                                    <select
                                      name={`${field}__${ct.code}`}
                                      mix={compactSelectStyle}
                                      disabled={!isDraft}
                                    >
                                      <option value="none" selected={val === 'none'}>
                                        —
                                      </option>
                                      <option value="full" selected={val === 'full'}>
                                        Full
                                      </option>
                                      <option value="case_by_case" selected={val === 'case_by_case'}>
                                        Case
                                      </option>
                                      <option value="admin_only" selected={val === 'admin_only'}>
                                        Admin
                                      </option>
                                    </select>
                                  </td>
                                ))}
                                <td mix={matrixTdStyle}>
                                  <input
                                    name={`max_validity__${ct.code}`}
                                    type="number"
                                    min="1"
                                    max="60"
                                    value={row?.max_validity_months ? String(row.max_validity_months) : ''}
                                    placeholder="60"
                                    disabled={!isDraft}
                                    mix={compactNumberStyle}
                                  />
                                </td>
                              </tr>
                            )
                          })}
                        </tbody>
                      </table>
                    </div>
                  </form>
                ) : null}

                {activeGrid === 'certificates' && isDraft ? (
                  <div mix={nationalFormCardStyle}>
                    <h4 mix={nationalFormTitleStyle}>
                      + Add Flag-Specific National Certificate ({selectedInstrument.flag_code})
                    </h4>
                    <form method="post" action={routes.admin.flagDelegations.nationalCertAdd.href()}>
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="instrument_id" value={selectedInstrument.id} />
                      <input type="hidden" name="flag" value={selectedInstrument.flag_code} />
                      <div mix={formGridStyle}>
                        <label mix={fieldStyle}>
                          <span>Cert Code (max 10)</span>
                          <input
                            name="cert_code"
                            required
                            maxLength={10}
                            placeholder={`e.g. ${selectedInstrument.flag_code}-NSC`}
                            mix={inputStyle}
                          />
                        </label>
                        <label mix={fieldStyle}>
                          <span>Certificate Description</span>
                          <input
                            name="description"
                            required
                            maxLength={100}
                            placeholder="e.g. National Safety Certificate"
                            mix={inputStyle}
                          />
                        </label>
                        <label mix={fieldStyle}>
                          <span>Doc Issued</span>
                          <select name="document_outcome_code" mix={inputStyle}>
                            {outcomes.map((o) => (
                              <option value={o.code} selected={o.code === 'NATIONAL_CERT'}>
                                {o.code} — {o.name}
                              </option>
                            ))}
                          </select>
                        </label>
                        <label mix={fieldStyle}>
                          <span>Full-Term</span>
                          <select name="full_term_auth" mix={inputStyle}>
                            <option value="full" selected>Full</option>
                            <option value="case_by_case">Case</option>
                            <option value="admin_only">Admin</option>
                            <option value="none">—</option>
                          </select>
                        </label>
                        <label mix={fieldStyle}>
                          <span>Short / Int.</span>
                          <select name="short_term_auth" mix={inputStyle}>
                            <option value="full" selected>Full</option>
                            <option value="case_by_case">Case</option>
                            <option value="admin_only">Admin</option>
                            <option value="none">—</option>
                          </select>
                        </label>
                        <label mix={fieldStyle}>
                          <span>Conditional</span>
                          <select name="conditional_auth" mix={inputStyle}>
                            <option value="none" selected>—</option>
                            <option value="full">Full</option>
                            <option value="case_by_case">Case</option>
                            <option value="admin_only">Admin</option>
                          </select>
                        </label>
                        <label mix={fieldStyle}>
                          <span>Endorse</span>
                          <select name="endorse_auth" mix={inputStyle}>
                            <option value="full" selected>Full</option>
                            <option value="case_by_case">Case</option>
                            <option value="admin_only">Admin</option>
                            <option value="none">—</option>
                          </select>
                        </label>
                        <label mix={fieldStyle}>
                          <span>Extend</span>
                          <select name="extend_auth" mix={inputStyle}>
                            <option value="none" selected>—</option>
                            <option value="full">Full</option>
                            <option value="case_by_case">Case</option>
                            <option value="admin_only">Admin</option>
                          </select>
                        </label>
                        <label mix={fieldStyle}>
                          <span>Exemption</span>
                          <select name="exemption_auth" mix={inputStyle}>
                            <option value="none" selected>—</option>
                            <option value="full">Full</option>
                            <option value="case_by_case">Case</option>
                            <option value="admin_only">Admin</option>
                          </select>
                        </label>
                        <label mix={fieldStyle}>
                          <span>Max Validity (Mos.)</span>
                          <input name="max_validity_months" type="number" min="1" max="60" placeholder="60" mix={inputStyle} />
                        </label>
                      </div>
                      <button type="submit" mix={secondaryLinkButtonStyle}>
                        Add National Certificate Row
                      </button>
                    </form>
                  </div>
                ) : null}

                {/* GRID 2: SURVEYS & AUDITS MATRIX */}
                {activeGrid === 'surveys' ? (
                  <form method="post" action={routes.admin.flagDelegations.surveyMatrixSave.href()}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="instrument_id" value={selectedInstrument.id} />
                    <input type="hidden" name="flag" value={selectedInstrument.flag_code} />
                    <div mix={sectionHeaderRowStyle}>
                      <h3 mix={sectionTitleStyle}>
                        Surveys &amp; Audits Authorization Matrix ({selectedInstrument.flag_code})
                      </h3>
                      {isDraft ? (
                        <button type="submit" mix={primaryLinkButtonStyle}>
                          Save Surveys Matrix
                        </button>
                      ) : null}
                    </div>
                    <div mix={legendStyle}>
                      Legend: <strong>—</strong> None · <strong>Full</strong> RO Delegated · <strong>Case</strong>{' '}
                      Case-by-Case Flag Authorization
                    </div>
                    <div mix={matrixTableRegionStyle}>
                      <table mix={matrixTableStyle}>
                        <thead mix={tableHeadStyle}>
                          <tr>
                            <th mix={matrixThStyle}>Cert</th>
                            {SURVEY_COLUMNS.map((col) => (
                              <th mix={matrixThStyle}>{col.label}</th>
                            ))}
                          </tr>
                        </thead>
                        <tbody>
                          {surveyRows.map((sRow) => {
                            let byType = new Map<string, SurveyAuditCatalogRow>()
                            for (let item of sRow.items) {
                              if (item.survey_audit_type_code) {
                                byType.set(item.survey_audit_type_code, item)
                              }
                            }
                            return (
                              <tr mix={tableTrStyle}>
                                <td mix={tableTdBoldStyle}>
                                  <span mix={monoTextStyle}>{sRow.label}</span>{' '}
                                  {sRow.isNational ? (
                                    <span mix={[badgeBaseStyle, badgeNationalStyle]}>National</span>
                                  ) : null}
                                  {sRow.subtitle ? <div mix={subMetaStyle}>{sRow.subtitle}</div> : null}
                                </td>
                                {SURVEY_COLUMNS.map((col) => {
                                  let cat = byType.get(col.code)
                                  if (!cat) {
                                    return (
                                      <td mix={tableTdStyle}>
                                        <span mix={subMetaStyle}>—</span>
                                      </td>
                                    )
                                  }
                                  let val = surveyMatrixMap.get(cat.id)?.auth_level || 'none'
                                  return (
                                    <td mix={tableTdStyle}>
                                      <input type="hidden" name="survey_catalog_id" value={String(cat.id)} />
                                      <div mix={subMetaStyle}>{cat.code}</div>
                                      <select
                                        name={`survey_auth__${cat.id}`}
                                        mix={compactSelectStyle}
                                        disabled={!isDraft}
                                      >
                                        <option value="none" selected={val === 'none'}>
                                          —
                                        </option>
                                        <option value="full" selected={val === 'full'}>
                                          Full
                                        </option>
                                        <option value="case_by_case" selected={val === 'case_by_case'}>
                                          Case
                                        </option>
                                      </select>
                                    </td>
                                  )
                                })}
                              </tr>
                            )
                          })}
                        </tbody>
                      </table>
                    </div>
                  </form>
                ) : null}

                {activeGrid === 'surveys' && isDraft ? (
                  <div mix={nationalFormCardStyle}>
                    <h4 mix={nationalFormTitleStyle}>
                      + Add Flag-Specific National Survey / Audit ({selectedInstrument.flag_code})
                    </h4>
                    <form method="post" action={routes.admin.flagDelegations.nationalSurveyAdd.href()}>
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="instrument_id" value={selectedInstrument.id} />
                      <input type="hidden" name="flag" value={selectedInstrument.flag_code} />
                      <div mix={formGridStyle}>
                        <label mix={fieldStyle}>
                          <span>Survey Code (max 20)</span>
                          <input
                            name="code"
                            required
                            maxLength={20}
                            placeholder={`e.g. ${selectedInstrument.flag_code}-NSC-I`}
                            mix={inputStyle}
                          />
                        </label>
                        <label mix={fieldStyle}>
                          <span>Survey / Audit Name</span>
                          <input
                            name="name"
                            required
                            maxLength={120}
                            placeholder="e.g. National Safety Initial Survey"
                            mix={inputStyle}
                          />
                        </label>
                        <label mix={fieldStyle}>
                          <span>Item Kind</span>
                          <select name="item_kind" mix={inputStyle}>
                            <option value="survey" selected>Survey</option>
                            <option value="audit">Audit</option>
                            <option value="doc">Document Verification</option>
                          </select>
                        </label>
                        <label mix={fieldStyle}>
                          <span>Linked Cert (Optional)</span>
                          <select name="certificate_type_code" mix={inputStyle}>
                            <option value="">—</option>
                            {statutoryCertTypes.map((ct) => (
                              <option value={ct.code}>
                                {ct.code} — {ct.description}
                              </option>
                            ))}
                          </select>
                        </label>
                        <label mix={fieldStyle}>
                          <span>Survey Type</span>
                          <select name="survey_audit_type_code" mix={inputStyle}>
                            {SURVEY_COLUMNS.map((col) => (
                              <option value={col.code}>{col.label}</option>
                            ))}
                          </select>
                        </label>
                        <label mix={fieldStyle}>
                          <span>Authorization</span>
                          <select name="auth_level" mix={inputStyle}>
                            <option value="full" selected>Full</option>
                            <option value="case_by_case">Case-by-Case</option>
                            <option value="none">— (None)</option>
                          </select>
                        </label>
                      </div>
                      <button type="submit" mix={secondaryLinkButtonStyle}>
                        Add National Survey Row
                      </button>
                    </form>
                  </div>
                ) : null}

                {/* GRID 3: DRAWINGS & PLAN APPROVAL MATRIX */}
                {activeGrid === 'plans' ? (
                  <form method="post" action={routes.admin.flagDelegations.planMatrixSave.href()}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="instrument_id" value={selectedInstrument.id} />
                    <input type="hidden" name="flag" value={selectedInstrument.flag_code} />
                    <div mix={sectionHeaderRowStyle}>
                      <h3 mix={sectionTitleStyle}>
                        Drawings &amp; Plan Approval Matrix ({selectedInstrument.flag_code})
                      </h3>
                      {isDraft ? (
                        <button type="submit" mix={primaryLinkButtonStyle}>
                          Save Plans Matrix
                        </button>
                      ) : null}
                    </div>
                    <div mix={matrixTableRegionStyle}>
                      <table mix={matrixTableStyle}>
                        <thead mix={tableHeadStyle}>
                          <tr>
                            <th mix={matrixThStyle}>Category</th>
                            <th mix={matrixThStyle}>Cert</th>
                            <th mix={matrixThStyle}>Drawing / Plan / Manual</th>
                            <th mix={matrixThStyle}>Authorization</th>
                            <th mix={matrixThStyle}>Notes</th>
                          </tr>
                        </thead>
                        <tbody>
                          {scopedPlanTypes.map((pt) => {
                            let row = planMatrixMap.get(pt.code)
                            let val = row?.auth_level || 'none'
                            return (
                              <tr mix={tableTrStyle}>
                                <td mix={tableTdStyle}>{pt.category}</td>
                                <td mix={tableTdBoldStyle}>
                                  <span mix={monoTextStyle}>{pt.certificate_type_code || '—'}</span>
                                </td>
                                <td mix={tableTdStyle}>
                                  <input type="hidden" name="plan_type_code" value={pt.code} />
                                  <strong>{pt.name}</strong>{' '}
                                  <span mix={monoTextStyle}>({pt.code})</span>{' '}
                                  {pt.flag_code ? (
                                    <span mix={[badgeBaseStyle, badgeNationalStyle]}>National</span>
                                  ) : null}
                                  {pt.description ? <div mix={subMetaStyle}>{pt.description}</div> : null}
                                </td>
                                <td mix={tableTdStyle}>
                                  <select
                                    name={`plan_auth__${pt.code}`}
                                    mix={compactSelectStyle}
                                    disabled={!isDraft}
                                  >
                                    <option value="none" selected={val === 'none'}>
                                      None
                                    </option>
                                    <option value="full_approval" selected={val === 'full_approval'}>
                                      Full Approval
                                    </option>
                                    <option value="review_and_recommend" selected={val === 'review_and_recommend'}>
                                      Review &amp; Recommend
                                    </option>
                                    <option value="case_by_case" selected={val === 'case_by_case'}>
                                      Case-by-Case
                                    </option>
                                  </select>
                                </td>
                                <td mix={tableTdStyle}>
                                  <input
                                    name={`plan_notes__${pt.code}`}
                                    value={row?.notes || ''}
                                    placeholder="Optional note"
                                    disabled={!isDraft}
                                    mix={inputStyle}
                                  />
                                </td>
                              </tr>
                            )
                          })}
                        </tbody>
                      </table>
                    </div>
                  </form>
                ) : null}

                {activeGrid === 'plans' && isDraft ? (
                  <div mix={nationalFormCardStyle}>
                    <h4 mix={nationalFormTitleStyle}>
                      + Add Flag-Specific National Drawing / Plan ({selectedInstrument.flag_code})
                    </h4>
                    <form method="post" action={routes.admin.flagDelegations.nationalPlanAdd.href()}>
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="instrument_id" value={selectedInstrument.id} />
                      <input type="hidden" name="flag" value={selectedInstrument.flag_code} />
                      <div mix={formGridStyle}>
                        <label mix={fieldStyle}>
                          <span>Plan Code (max 40)</span>
                          <input
                            name="code"
                            required
                            maxLength={40}
                            placeholder={`e.g. ${selectedInstrument.flag_code}-NAT-STAB`}
                            mix={inputStyle}
                          />
                        </label>
                        <label mix={fieldStyle}>
                          <span>Drawing / Plan / Manual Name</span>
                          <input
                            name="name"
                            required
                            maxLength={200}
                            placeholder="e.g. National Stability Booklet"
                            mix={inputStyle}
                          />
                        </label>
                        <label mix={fieldStyle}>
                          <span>Category</span>
                          <select name="category" mix={inputStyle}>
                            {PLAN_CATEGORIES.map((cat) => (
                              <option value={cat.code} selected={cat.code === 'other'}>
                                {cat.label}
                              </option>
                            ))}
                          </select>
                        </label>
                        <label mix={fieldStyle}>
                          <span>Linked Cert (Optional)</span>
                          <select name="certificate_type_code" mix={inputStyle}>
                            <option value="">—</option>
                            {statutoryCertTypes.map((ct) => (
                              <option value={ct.code}>
                                {ct.code} — {ct.description}
                              </option>
                            ))}
                          </select>
                        </label>
                        <label mix={fieldStyle}>
                          <span>Authorization</span>
                          <select name="auth_level" mix={inputStyle}>
                            <option value="full_approval" selected>Full Approval</option>
                            <option value="review_and_recommend">Review &amp; Recommend</option>
                            <option value="case_by_case">Case-by-Case</option>
                            <option value="none">None</option>
                          </select>
                        </label>
                        <label mix={fieldStyle}>
                          <span>Description (Optional)</span>
                          <input name="description" placeholder="Flag circular / domestic rule ref" mix={inputStyle} />
                        </label>
                      </div>
                      <button type="submit" mix={secondaryLinkButtonStyle}>
                        Add National Plan Row
                      </button>
                    </form>
                  </div>
                ) : null}
              </section>
            ) : null}
          </div>
    )
  }
}
