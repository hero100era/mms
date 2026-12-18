import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  CertificateDocumentOutcomeRow,
  CertificateTypeRow,
  ExternalAdminCertificateRow,
  FlagAuthorizationEvaluationRow,
  FlagAuthorizationPreviewResult,
  FlagCaseAuthorizationRow,
  FlagCertMatrixRow,
  FlagConventionApplicabilityRow,
  FlagPlanMatrixRow,
  FlagRow,
  FlagSurveyMatrixRow,
  MaritimeConventionRow,
  PlanApprovalTypeRow,
  RoDelegationInstrumentRow,
  ShipRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'

import { AdminShell } from '../../components/admin-shell.tsx'
import {
  alertBannerStyle,
  dataTableStyle,
  emptyStateStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  monoTextStyle,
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
} from '../../../theme.ts'
import { routes } from '../../../../routes.ts'

export type FlagDelegationAdminTab =
  | 'matrix'
  | 'case-auth'
  | 'external-certs'
  | 'preview'
  | 'conventions'

export type MatrixGridTab = 'certificates' | 'surveys' | 'plans'

export interface FlagDelegationsAdminPageProps {
  csrf: string
  role: string
  activeTab: FlagDelegationAdminTab
  activeGrid: MatrixGridTab
  message?: string
  error?: string
  flags: FlagRow[]
  conventions: MaritimeConventionRow[]
  certTypes: CertificateTypeRow[]
  outcomes: CertificateDocumentOutcomeRow[]
  surveyCatalog: SurveyAuditCatalogRow[]
  planTypes: PlanApprovalTypeRow[]
  ships: ShipRow[]
  applicabilities: FlagConventionApplicabilityRow[]
  instruments: RoDelegationInstrumentRow[]
  selectedFlag: string
  selectedInstrument: RoDelegationInstrumentRow | null
  certMatrices: FlagCertMatrixRow[]
  surveyMatrices: FlagSurveyMatrixRow[]
  planMatrices: FlagPlanMatrixRow[]
  caseAuthorizations: FlagCaseAuthorizationRow[]
  externalAdminCerts: ExternalAdminCertificateRow[]
  evaluations: FlagAuthorizationEvaluationRow[]
  previewScope: 'certificate' | 'survey' | 'plan'
  previewShipId: string
  previewCertCode: string
  previewOperation: string
  previewSurveyId: number | null
  previewPlanCode: string
  previewResult: FlagAuthorizationPreviewResult | null
}

const SURVEY_COLUMNS = [
  { code: 'I', label: 'Initial (I)' },
  { code: 'A', label: 'Annual (A)' },
  { code: 'In', label: 'Interm. (In)' },
  { code: 'P', label: 'Period. (P)' },
  { code: 'R', label: 'Renewal (R)' },
  { code: 'Ad', label: 'Addit. (Ad)' },
  { code: 'It', label: 'Interim (It)' },
] as const

const PLAN_CATEGORIES = [
  { code: 'stability', label: 'Stability' },
  { code: 'fire_safety', label: 'Fire Safety' },
  { code: 'lsa', label: 'LSA' },
  { code: 'pollution', label: 'Pollution' },
  { code: 'security', label: 'Security' },
  { code: 'cargo', label: 'Cargo' },
  { code: 'structural', label: 'Structural' },
  { code: 'energy_efficiency', label: 'Energy Efficiency' },
  { code: 'other', label: 'Other / National' },
] as const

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

const matrixWrapperStyle = css({
  minWidth: 0,
  width: '100%',
})

const matrixPanelStyle = css({
  minWidth: 0,
  overflow: 'hidden',
})

const matrixTableRegionStyle = css({
  overflowX: 'auto',
  maxWidth: '100%',
  width: '100%',
  border: '1px solid var(--line)',
  borderRadius: '8px',
  backgroundColor: 'var(--panel)',
})

const matrixTableStyle = css({
  width: '100%',
  borderCollapse: 'separate',
  borderSpacing: 0,
  textAlign: 'left',
  fontSize: '0.8rem',
  fontVariantNumeric: 'tabular-nums',
})

const matrixThStyle = css({
  padding: '0.45rem 0.35rem',
  fontSize: '0.72rem',
  textTransform: 'uppercase',
  letterSpacing: '0.02em',
  color: 'var(--muted)',
  fontWeight: 700,
  borderBottom: '1px solid var(--line)',
  whiteSpace: 'normal',
  lineHeight: 1.2,
})

const matrixTdStyle = css({
  padding: '0.4rem 0.35rem',
  verticalAlign: 'middle',
  borderBottom: '1px solid var(--line)',
})

const matrixCertCellStyle = css({
  padding: '0.4rem 0.45rem',
  verticalAlign: 'middle',
  borderBottom: '1px solid var(--line)',
  maxWidth: '165px',
  whiteSpace: 'normal',
})

const compactSelectStyle = css({
  padding: '3px 4px',
  border: '1px solid #cbd5e1',
  borderRadius: '4px',
  fontSize: '0.75rem',
  backgroundColor: '#fff',
  width: '100%',
  minWidth: '68px',
  maxWidth: '108px',
})

const compactOutcomeSelectStyle = css({
  padding: '3px 4px',
  border: '1px solid #cbd5e1',
  borderRadius: '4px',
  fontSize: '0.75rem',
  backgroundColor: '#fff',
  width: '100%',
  minWidth: '105px',
  maxWidth: '132px',
})

const compactNumberStyle = css({
  padding: '3px 4px',
  border: '1px solid #cbd5e1',
  borderRadius: '4px',
  fontSize: '0.75rem',
  backgroundColor: '#fff',
  width: '50px',
})

const legendStyle = css({
  fontSize: '0.78rem',
  color: 'var(--muted)',
  marginBottom: '8px',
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

const badgeNationalStyle = css({
  backgroundColor: '#dbeafe',
  color: '#1e40af',
})

const nationalFormCardStyle = css({
  marginTop: '16px',
  padding: '14px 16px',
  borderRadius: '8px',
  border: '1px dashed #94a3b8',
  backgroundColor: '#f8fafc',
})

const nationalFormTitleStyle = css({
  margin: '0 0 8px 0',
  fontSize: '0.92rem',
  fontWeight: 700,
})

const previewCardStyle = css({
  border: '1px solid #cbd5e1',
  borderRadius: '8px',
  padding: '16px',
  backgroundColor: '#f8fafc',
  marginTop: '12px',
})

const agreementBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  justifyContent: 'space-between',
  alignItems: 'center',
  gap: '12px',
  padding: '12px 14px',
  borderRadius: '8px',
  backgroundColor: '#f8fafc',
  border: '1px solid #e2e8f0',
  marginBottom: '16px',
})

function statusBadgeStyle(status: string) {
  if (status === 'active' || status === 'AUTHORIZED' || status === 'admin_issued' || status === 'party' || status === 'territorial_extension') {
    return badgeActiveStyle
  }
  if (status === 'pending_review' || status === 'APPROVAL_REQUIRED' || status === 'submitted_to_admin') {
    return badgePendingStyle
  }
  if (status === 'suspended' || status === 'NOT_AUTHORIZED' || status === 'revoked' || status === 'non_party' || status === 'denounced') {
    return badgeDangerStyle
  }
  return badgeDraftStyle
}

function tabHref(
  tab: FlagDelegationAdminTab,
  opts?: { flag?: string; instrument_id?: string; grid?: MatrixGridTab },
): string {
  let qs = new URLSearchParams({ tab })
  if (opts?.grid) qs.set('grid', opts.grid)
  if (opts?.flag) qs.set('flag', opts.flag)
  if (opts?.instrument_id) qs.set('instrument_id', opts.instrument_id)
  return `${routes.admin.flagDelegations.index.href()}?${qs.toString()}`
}

export function FlagDelegationsAdminPage(handle: Handle<FlagDelegationsAdminPageProps>) {
  return () => {
    let {
      csrf,
      role,
      activeTab,
      activeGrid,
      message,
      error,
      flags,
      conventions,
      certTypes,
      outcomes,
      surveyCatalog,
      planTypes,
      ships,
      applicabilities,
      instruments,
      selectedFlag,
      selectedInstrument,
      certMatrices,
      surveyMatrices,
      planMatrices,
      caseAuthorizations,
      externalAdminCerts,
      evaluations,
      previewScope,
      previewShipId,
      previewCertCode,
      previewOperation,
      previewSurveyId,
      previewPlanCode,
      previewResult,
    } = handle.props

    let isDraft = selectedInstrument?.status === 'draft'

    // Active IMO convention status map for the selected flag
    let flagPartyMap = new Map<string, string>()
    for (let a of applicabilities) {
      if (a.status === 'active' && (!selectedFlag || a.flag_code === selectedFlag)) {
        if (!flagPartyMap.has(a.convention_code)) {
          flagPartyMap.set(a.convention_code, a.party_status)
        }
      }
    }

    // Lookup maps for the 3 matrices
    let certMatrixMap = new Map<string, FlagCertMatrixRow>(certMatrices.map((m) => [m.cert_code, m]))
    let surveyMatrixMap = new Map<number, FlagSurveyMatrixRow>(
      surveyMatrices.map((m) => [m.survey_catalog_id, m]),
    )
    let planMatrixMap = new Map<string, FlagPlanMatrixRow>(planMatrices.map((m) => [m.plan_type_code, m]))

    let activeFlagCode = selectedInstrument?.flag_code || selectedFlag || ''

    // Scope catalogs to international items (flag_code = null) + this flag's national items
    let statutoryCertTypes = certTypes.filter(
      (c) => c.code !== 'CL' && (!c.flag_code || !activeFlagCode || c.flag_code === activeFlagCode),
    )
    let scopedSurveyCatalog = surveyCatalog.filter(
      (sc) =>
        Boolean(sc.survey_audit_type_code) &&
        (Boolean(sc.certificate_type_code) || Boolean(sc.flag_code)) &&
        (!sc.flag_code || !activeFlagCode || sc.flag_code === activeFlagCode),
    )
    let scopedPlanTypes = planTypes.filter(
      (pt) => !pt.flag_code || !activeFlagCode || pt.flag_code === activeFlagCode,
    )

    // Group statutory survey catalog rows by certificate_type_code; unlinked national surveys get their own row
    let surveyRows: Array<{
      key: string
      label: string
      subtitle: string | null
      isNational: boolean
      items: SurveyAuditCatalogRow[]
    }> = []
    let surveyRowMap = new Map<string, (typeof surveyRows)[number]>()
    for (let sc of scopedSurveyCatalog) {
      let key = sc.certificate_type_code ? `CERT:${sc.certificate_type_code}` : `NAT:${sc.id}`
      let entry = surveyRowMap.get(key)
      if (!entry) {
        entry = {
          key,
          label: sc.certificate_type_code || sc.code,
          subtitle: sc.certificate_type_code ? null : sc.name,
          isNational: Boolean(sc.flag_code),
          items: [],
        }
        surveyRowMap.set(key, entry)
        surveyRows.push(entry)
      }
      if (sc.flag_code) entry.isNational = true
      entry.items.push(sc)
    }

    return (
      <AdminShell title="Flag Delegations & Authorization Matrix" role={role} activeKey="flag-delegations">
        <div mix={heroHeaderStyle}>
          <h1 mix={heroTitleStyle}>Flag Delegations &amp; Authorization Matrix</h1>
          <p mix={heroSubtitleStyle}>
            Manage each Flag Administration&apos;s RO Agreement using 3 authorization grids — Certificates, Surveys &amp;
            Audits, and Drawings &amp; Plan Approval — with single four-eyes approval and automatic IMO ratification
            guardrails.
          </p>
        </div>

        {message ? <div mix={successBannerStyle}>{message}</div> : null}
        {error ? <div mix={alertBannerStyle}>{error}</div> : null}

        <div mix={tabBarStyle}>
          <a
            href={tabHref('matrix', { flag: selectedFlag, instrument_id: selectedInstrument?.id, grid: activeGrid })}
            mix={activeTab === 'matrix' ? primaryLinkButtonStyle : secondaryLinkButtonStyle}
          >
            Authorization Matrix ({instruments.length})
          </a>
          <a
            href={tabHref('case-auth', { flag: selectedFlag })}
            mix={activeTab === 'case-auth' ? primaryLinkButtonStyle : secondaryLinkButtonStyle}
          >
            Case-by-Case ({caseAuthorizations.length})
          </a>
          <a
            href={tabHref('external-certs', { flag: selectedFlag })}
            mix={activeTab === 'external-certs' ? primaryLinkButtonStyle : secondaryLinkButtonStyle}
          >
            Admin-Issued Queue ({externalAdminCerts.length})
          </a>
          <a
            href={tabHref('preview', { flag: selectedFlag })}
            mix={activeTab === 'preview' ? primaryLinkButtonStyle : secondaryLinkButtonStyle}
          >
            Live Preview &amp; Audit
          </a>
          <a
            href={tabHref('conventions', { flag: selectedFlag })}
            mix={activeTab === 'conventions' ? primaryLinkButtonStyle : secondaryLinkButtonStyle}
          >
            IMO Ratifications ({applicabilities.length})
          </a>
        </div>

        {/* ================================================================ */}
        {/* TAB 1: 3-GRID AUTHORIZATION MATRIX                               */}
        {/* ================================================================ */}
        {activeTab === 'matrix' ? (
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
                      <span mix={[badgeBaseStyle, statusBadgeStyle(selectedInstrument.status)]}>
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
                            <th mix={matrixThStyle}>IMO</th>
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
                                      <span mix={[badgeBaseStyle, statusBadgeStyle(partyStatus || 'unknown')]}>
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
        ) : null}

        {/* ================================================================ */}
        {/* TAB 2: VESSEL CASE-BY-CASE AUTHORIZATIONS                        */}
        {/* ================================================================ */}
        {activeTab === 'case-auth' ? (
          <section mix={panelCardStyle}>
            <h2 mix={sectionTitleStyle}>Vessel Case-by-Case Flag Authorizations</h2>
            <form method="post" action={routes.admin.flagDelegations.caseAuthCreate.href()}>
              <input type="hidden" name="_csrf" value={csrf} />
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
                        <span mix={[badgeBaseStyle, statusBadgeStyle(a.status)]}>{a.status}</span>
                      </td>
                      <td mix={tableTdStyle}>
                        {a.status === 'draft' ? (
                          <form method="post" action={routes.admin.flagDelegations.caseAuthSubmit.href()} mix={inlineFormStyle}>
                            <input type="hidden" name="_csrf" value={csrf} />
                            <input type="hidden" name="id" value={a.id} />
                            <button type="submit" mix={secondaryLinkButtonStyle}>
                              Submit
                            </button>
                          </form>
                        ) : null}
                        {a.status === 'pending_review' ? (
                          <form method="post" action={routes.admin.flagDelegations.caseAuthApprove.href()} mix={inlineFormStyle}>
                            <input type="hidden" name="_csrf" value={csrf} />
                            <input type="hidden" name="id" value={a.id} />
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
          </section>
        ) : null}

        {/* ================================================================ */}
        {/* TAB 3: ADMIN-ISSUED QUEUE                                        */}
        {/* ================================================================ */}
        {activeTab === 'external-certs' ? (
          <section mix={panelCardStyle}>
            <h2 mix={sectionTitleStyle}>External Flag Administration Certificate Queue</h2>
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
                        <span mix={[badgeBaseStyle, statusBadgeStyle(e.status)]}>{e.status}</span>
                      </td>
                      <td mix={tableTdStyle}>
                        {e.submission_reference || '—'} / {e.admin_certificate_no || '—'}
                      </td>
                      <td mix={tableTdStyle}>
                        {e.status === 'pending_submission' ? (
                          <form method="post" action={routes.admin.flagDelegations.externalAdminSubmit.href()} mix={inlineFormStyle}>
                            <input type="hidden" name="_csrf" value={csrf} />
                            <input type="hidden" name="id" value={e.id} />
                            <input name="submission_reference" required placeholder="Sub ref" mix={inputStyle} />
                            <button type="submit" mix={secondaryLinkButtonStyle}>
                              Mark Submitted
                            </button>
                          </form>
                        ) : null}
                        {e.status === 'submitted_to_admin' ? (
                          <form method="post" action={routes.admin.flagDelegations.externalAdminRecord.href()} mix={inlineFormStyle}>
                            <input type="hidden" name="_csrf" value={csrf} />
                            <input type="hidden" name="id" value={e.id} />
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
          </section>
        ) : null}

        {/* ================================================================ */}
        {/* TAB 4: LIVE PREVIEW & EVALUATION LEDGER                          */}
        {/* ================================================================ */}
        {activeTab === 'preview' ? (
          <section mix={panelCardStyle}>
            <h2 mix={sectionTitleStyle}>Live Authorization Matrix Preview</h2>
            <form method="get" action={routes.admin.flagDelegations.index.href()}>
              <input type="hidden" name="tab" value="preview" />
              <div mix={formGridStyle}>
                <label mix={fieldStyle}>
                  <span>Check Scope</span>
                  <select name="preview_scope" mix={inputStyle}>
                    <option value="certificate" selected={previewScope === 'certificate'}>
                      Certificate Issuance
                    </option>
                    <option value="survey" selected={previewScope === 'survey'}>
                      Survey / Audit
                    </option>
                    <option value="plan" selected={previewScope === 'plan'}>
                      Drawing / Plan Approval
                    </option>
                  </select>
                </label>
                <label mix={fieldStyle}>
                  <span>Ship</span>
                  <select name="ship_id" required mix={inputStyle}>
                    <option value="">Select ship</option>
                    {ships.map((s) => (
                      <option value={s.id} selected={previewShipId === s.id}>
                        {s.name} ({s.imo_number} · {s.flag_code})
                      </option>
                    ))}
                  </select>
                </label>
                <label mix={fieldStyle}>
                  <span>Certificate Type</span>
                  <select name="cert_code" mix={inputStyle}>
                    <option value="">Select cert</option>
                    {statutoryCertTypes.map((c) => (
                      <option value={c.code} selected={previewCertCode === c.code}>
                        {c.code} — {c.description}
                      </option>
                    ))}
                  </select>
                </label>
                <label mix={fieldStyle}>
                  <span>Operation</span>
                  <select name="operation_code" mix={inputStyle}>
                    <option value="full_term" selected={previewOperation === 'full_term'}>
                      Full-Term
                    </option>
                    <option value="short_term" selected={previewOperation === 'short_term'}>
                      Short-Term / Interim
                    </option>
                    <option value="conditional" selected={previewOperation === 'conditional'}>
                      Conditional
                    </option>
                    <option value="endorse" selected={previewOperation === 'endorse'}>
                      Endorse
                    </option>
                    <option value="extend" selected={previewOperation === 'extend'}>
                      Extend
                    </option>
                    <option value="exemption" selected={previewOperation === 'exemption'}>
                      Exemption
                    </option>
                  </select>
                </label>
                <label mix={fieldStyle}>
                  <span>Survey Catalog (if Survey)</span>
                  <select name="survey_catalog_id" mix={inputStyle}>
                    <option value="">Select survey</option>
                    {surveyCatalog.map((sc) => (
                      <option value={String(sc.id)} selected={previewSurveyId === sc.id}>
                        {sc.code} — {sc.name}
                      </option>
                    ))}
                  </select>
                </label>
                <label mix={fieldStyle}>
                  <span>Plan Type (if Plan)</span>
                  <select name="plan_type_code" mix={inputStyle}>
                    <option value="">Select plan</option>
                    {planTypes.map((pt) => (
                      <option value={pt.code} selected={previewPlanCode === pt.code}>
                        {pt.code} — {pt.name}
                      </option>
                    ))}
                  </select>
                </label>
              </div>
              <button type="submit" mix={primaryLinkButtonStyle}>
                Evaluate Authorization
              </button>
            </form>

            {previewResult ? (
              <div mix={previewCardStyle}>
                <div>
                  <strong>Decision:</strong>{' '}
                  <span mix={[badgeBaseStyle, statusBadgeStyle(previewResult.decision)]}>
                    {previewResult.decision}
                  </span>{' '}
                  {previewResult.document_outcome_code ? (
                    <span mix={monoTextStyle}>{previewResult.document_outcome_code}</span>
                  ) : null}{' '}
                  {previewResult.auth_level ? (
                    <span mix={subMetaStyle}>(level: {previewResult.auth_level})</span>
                  ) : null}
                </div>
                <p>
                  <strong>Reason ({previewResult.reason_code}):</strong> {previewResult.reason_detail}
                </p>
              </div>
            ) : null}

            <h3 mix={sectionTitleStyle}>Recent Immutable Evaluation Ledger</h3>
            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th mix={tableThStyle}>When</th>
                    <th mix={tableThStyle}>Ship / Flag</th>
                    <th mix={tableThStyle}>Scope / Target</th>
                    <th mix={tableThStyle}>Decision</th>
                    <th mix={tableThStyle}>Outcome / Reason</th>
                  </tr>
                </thead>
                <tbody>
                  {evaluations.map((ev) => (
                    <tr mix={tableTrStyle}>
                      <td mix={tableTdStyle}>{ev.evaluated_at}</td>
                      <td mix={tableTdBoldStyle}>
                        {ev.ship_name} ({ev.flag_code})
                      </td>
                      <td mix={tableTdStyle}>
                        {ev.eval_scope}: {ev.cert_code || ev.plan_type_code || ev.survey_catalog_id} ({ev.operation_code})
                      </td>
                      <td mix={tableTdStyle}>
                        <span mix={[badgeBaseStyle, statusBadgeStyle(ev.decision)]}>{ev.decision}</span>
                      </td>
                      <td mix={tableTdStyle}>
                        {ev.document_outcome_code || '—'} · {ev.reason_code}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </section>
        ) : null}

        {/* ================================================================ */}
        {/* TAB 5: IMO CONVENTION RATIFICATIONS (BACKGROUND GUARDRAIL)       */}
        {/* ================================================================ */}
        {activeTab === 'conventions' ? (
          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>IMO Convention Ratifications (Background Guardrail)</h2>
              <form method="get" action={routes.admin.flagDelegations.index.href()} mix={inlineFormStyle}>
                <input type="hidden" name="tab" value="conventions" />
                <select name="flag" mix={inputStyle}>
                  <option value="">All flags (first 250)</option>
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
            <p mix={subMetaStyle}>
              Pre-seeded from IMO GISIS Status of Treaties. Used automatically to block Convention Certificates on
              non-party flags and drive per-protocol HSSC harmonisation.
            </p>

            <details>
              <summary mix={subMetaStyle}>+ Add / Override Convention Applicability</summary>
              <form method="post" action={routes.admin.flagDelegations.conventionCreate.href()}>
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
                    <span>Convention</span>
                    <select name="convention_code" required mix={inputStyle}>
                      <option value="">Select convention</option>
                      {conventions.map((c) => (
                        <option value={c.code}>
                          {c.code} — {c.short_name}
                        </option>
                      ))}
                    </select>
                  </label>
                  <label mix={fieldStyle}>
                    <span>Party Status</span>
                    <select name="party_status" required mix={inputStyle}>
                      <option value="party">Party</option>
                      <option value="non_party">Non-Party</option>
                      <option value="territorial_extension">Territorial Extension</option>
                      <option value="denounced">Denounced</option>
                      <option value="unknown">Unknown</option>
                    </select>
                  </label>
                  <label mix={fieldStyle}>
                    <span>Entry Into Force</span>
                    <input name="entry_into_force_date" type="date" mix={inputStyle} />
                  </label>
                </div>
                <button type="submit" mix={primaryLinkButtonStyle}>
                  Create Convention Draft
                </button>
              </form>
            </details>

            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th mix={tableThStyle}>Flag</th>
                    <th mix={tableThStyle}>Convention</th>
                    <th mix={tableThStyle}>Party Status</th>
                    <th mix={tableThStyle}>Status</th>
                    <th mix={tableThStyle}>Actions</th>
                  </tr>
                </thead>
                <tbody>
                  {applicabilities.map((a) => (
                    <tr mix={tableTrStyle}>
                      <td mix={tableTdBoldStyle}>
                        {a.flag_code} — {a.flag_name}
                      </td>
                      <td mix={tableTdStyle}>
                        <span mix={monoTextStyle}>{a.convention_code}</span> ({a.convention_short_name})
                      </td>
                      <td mix={tableTdStyle}>
                        <span mix={[badgeBaseStyle, statusBadgeStyle(a.party_status)]}>{a.party_status}</span>
                      </td>
                      <td mix={tableTdStyle}>
                        <span mix={[badgeBaseStyle, statusBadgeStyle(a.status)]}>{a.status}</span>
                      </td>
                      <td mix={tableTdStyle}>
                        {a.status === 'draft' ? (
                          <form method="post" action={routes.admin.flagDelegations.conventionSubmit.href()} mix={inlineFormStyle}>
                            <input type="hidden" name="_csrf" value={csrf} />
                            <input type="hidden" name="id" value={a.id} />
                            <button type="submit" mix={secondaryLinkButtonStyle}>
                              Submit
                            </button>
                          </form>
                        ) : null}
                        {a.status === 'pending_review' ? (
                          <form method="post" action={routes.admin.flagDelegations.conventionApprove.href()} mix={inlineFormStyle}>
                            <input type="hidden" name="_csrf" value={csrf} />
                            <input type="hidden" name="id" value={a.id} />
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
          </section>
        ) : null}
      </AdminShell>
    )
  }
}
