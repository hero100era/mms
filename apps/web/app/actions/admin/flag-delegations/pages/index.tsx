import type { Handle } from 'remix/component'
import type {
  FlagCertMatrixRow,
  FlagPlanMatrixRow,
  FlagSurveyMatrixRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'
import { AdminShell } from '../../components/admin-shell.tsx'
import {
  alertBannerStyle,
  dataTableStyle,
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
import {
  badgeBaseStyle,
  fieldStyle,
  formGridStyle,
  getStatusBadgeStyle,
  inlineFormStyle,
  inputStyle,
  previewCardStyle,
  tabBarStyle,
  tabHref,
  type FlagDelegationAdminTab,
  type FlagDelegationsAdminPageProps,
  type MatrixGridTab,
} from './shared.ts'
import { FlagDelegationsMatrixTab } from './matrix-tab.tsx'

export type { FlagDelegationAdminTab, FlagDelegationsAdminPageProps, MatrixGridTab }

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

    // Active IMO / ILO convention status map for the selected flag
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
            Audits, and Drawings &amp; Plan Approval — with single four-eyes approval and automatic convention ratification
            guardrails.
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
            href={tabHref('matrix', { flag: selectedFlag, instrument_id: selectedInstrument?.id, grid: activeGrid })}
            mix={activeTab === 'matrix' ? primaryLinkButtonStyle : secondaryLinkButtonStyle}
          >
            Authorization Matrix ({instruments.length})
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
            Convention Ratifications ({applicabilities.length})
          </a>
        </div>

        {/* ================================================================ */}
        {/* TAB 1: 3-GRID AUTHORIZATION MATRIX                               */}
        {/* ================================================================ */}
        {activeTab === 'matrix' ? (
          <FlagDelegationsMatrixTab
            csrf={csrf}
            activeGrid={activeGrid}
            flags={flags}
            outcomes={outcomes}
            instruments={instruments}
            selectedFlag={selectedFlag}
            selectedInstrument={selectedInstrument}
            isDraft={isDraft}
            activeFlagCode={activeFlagCode}
            flagPartyMap={flagPartyMap}
            certMatrices={certMatrices}
            surveyMatrices={surveyMatrices}
            planMatrices={planMatrices}
            certMatrixMap={certMatrixMap}
            surveyMatrixMap={surveyMatrixMap}
            planMatrixMap={planMatrixMap}
            statutoryCertTypes={statutoryCertTypes}
            scopedPlanTypes={scopedPlanTypes}
            surveyRows={surveyRows}
          />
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
                  <span mix={[badgeBaseStyle, getStatusBadgeStyle(previewResult.decision)]}>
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
                        <span mix={[badgeBaseStyle, getStatusBadgeStyle(ev.decision)]}>{ev.decision}</span>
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
        {/* TAB 5: CONVENTION RATIFICATIONS (BACKGROUND GUARDRAIL)           */}
        {/* ================================================================ */}
        {activeTab === 'conventions' ? (
          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Convention Ratifications (Background Guardrail)</h2>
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
              Pre-seeded from IMO GISIS Status of Treaties and ILO NORMLEX. Used automatically to block Convention
              Certificates on non-party or denounced flags and drive per-protocol HSSC harmonisation.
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
                        <span mix={[badgeBaseStyle, getStatusBadgeStyle(a.party_status)]}>{a.party_status}</span>
                      </td>
                      <td mix={tableTdStyle}>
                        <span mix={[badgeBaseStyle, getStatusBadgeStyle(a.status)]}>{a.status}</span>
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
