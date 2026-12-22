import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { Document } from '../../document.tsx'
import { DataTableSection } from './data-table-section.tsx'
import {
  actionGroupStyle,
  alertBannerStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  compactActionLinkStyle,
  countPillStyle,
  dataTableStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  kpiCardStyle,
  kpiGridStyle,
  kpiLabelStyle,
  kpiValueStyle,
  monoTextStyle,
  mutedNoteStyle,
  pageShellStyle,
  compactSecondaryButtonStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  subMetaStyle,
  successBannerStyle,
  tableCaptionStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'
import { InlineSelectDialogEditor } from '../../public/inline-select-dialog-editor.tsx'
import { ResponsibleOfficeEditor } from '../../public/responsible-office-editor.tsx'
import { StatusBadge } from '../../requests/components/status-badge.tsx'
import { ShipStatusBadge } from '../components/ship-status-badge.tsx'
import { ShipNotationsSection } from '../components/ship-notations-section.tsx'
import { ApplicabilityAndAdmissionPanels } from '../components/applicability-and-admission-panels.tsx'
import {
  evaluateSurveyScheduleWindow,
  formatDate,
  formatNumber,
  formatPartyRole,
  formatShipStatus,
  formatSociety,
  formatText,
} from '../presenters.ts'
import type { ShipDetailProps } from '../types.ts'

function buildRequestSurveyHref(
  shipId: string,
  sa: { description: string; survey_catalog_code?: string | null },
): string {
  let params = new URLSearchParams({ ship_id: shipId })
  if (sa.survey_catalog_code) {
    params.set('survey_types', sa.survey_catalog_code)
  }
  if (sa.description) {
    params.set('scope_description', sa.description)
  }
  return `${routes.requests.new.href()}?${params.toString()}`
}

const formDetailsStyle = css({
  marginBottom: '1rem',
  border: '1px solid var(--line)',
  borderRadius: '10px',
  background: 'var(--panel-subtle)',
  padding: '0.75rem 1rem',
})

const formSummaryStyle = css({
  cursor: 'pointer',
  fontWeight: 600,
  fontSize: '0.92rem',
  color: 'var(--ink)',
})

const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(190px, 1fr))',
  gap: '0.75rem',
  marginTop: '0.85rem',
})

const fieldLabelStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.3rem',
  fontSize: '0.82rem',
  fontWeight: 600,
  color: 'var(--ink)',
})

const fieldInputStyle = css({
  padding: '0.45rem 0.6rem',
  border: '1px solid var(--line-strong, var(--line))',
  borderRadius: '7px',
  background: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.88rem',
  fontFamily: 'inherit',
})

const submitRowStyle = css({
  marginTop: '0.85rem',
  display: 'flex',
  justifyContent: 'flex-end',
})

const titleRowStyle = css({ display: 'flex', alignItems: 'center', gap: '0.75rem', flexWrap: 'wrap' })
const particularsGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(21rem, 1fr))',
  gap: '1.15rem',
  marginBottom: '1.5rem',
})
const particularCardStyle = css({
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line)',
  borderRadius: '10px',
  padding: '1.15rem 1.35rem',
})
const cardHeadingStyle = css({
  margin: '0 0 0.85rem',
  fontSize: '1rem',
  fontWeight: 700,
  borderBottom: '1px solid var(--line)',
  paddingBottom: '0.5rem',
})
const dlStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(9.5rem, auto) 1fr',
  gap: '0.45rem 0.9rem',
  margin: 0,
  fontSize: '0.88rem',
  '@media (max-width: 440px)': {
    gridTemplateColumns: '1fr',
    gap: '0.15rem',
  },
})
const dtStyle = css({ fontWeight: 600, color: 'var(--muted)' })
const ddStyle = css({ margin: 0, fontVariantNumeric: 'tabular-nums', wordBreak: 'break-word' })
const breakdownCardStyle = css({
  border: '1px solid var(--line)',
  borderRadius: '8px',
  padding: '1rem 1.15rem',
  marginBottom: '1rem',
  backgroundColor: 'var(--panel-subtle)',
  '&:last-child': { marginBottom: 0 },
})
const breakdownTitleStyle = css({ margin: '0 0 0.35rem', fontSize: '1rem', fontWeight: 700 })
const breakdownDescStyle = css({ margin: '0 0 0.85rem', color: 'var(--muted)', fontSize: '0.9rem' })
const nodeCardStyle = css({
  borderLeft: '3px solid var(--accent)',
  backgroundColor: 'var(--panel)',
  borderTop: '1px solid var(--line)',
  borderRight: '1px solid var(--line)',
  borderBottom: '1px solid var(--line)',
  borderRadius: '0 8px 8px 0',
  padding: '0.85rem 1rem',
  marginBottom: '0.85rem',
  '&:last-child': { marginBottom: 0 },
})
const nodeTitleStyle = css({ fontWeight: 700, marginBottom: '0.2rem', fontSize: '0.95rem' })
const nodeMetaStyle = css({ fontSize: '0.82rem', color: 'var(--muted)', marginBottom: '0.6rem' })

export function ShipDetailPage(handle: Handle<ShipDetailProps>) {
  return () => {
    let {
      currentUserId,
      csrf,
      canSetResponsibleOffice,
      canSetClassificationSociety,
      canAddCertificate,
      canAddSurveyAudit,
      canRequestSurvey,
      canRequestNotation,
      canAssignNotation,
      canSuspendNotation,
      canReinstateNotation,
      canWithdrawNotation,
      ship,
      composedClassString,
      parties,
      notations,
      notationAdvisories,
      notationEvents,
      notationCatalog,
      notationParameters,
      notationReasons,
      certificates,
      surveyAudits,
      findings,
      retroactiveRequirements = [],
      canManageRetroactiveRequirements = false,
      applicabilityAssessments = [],
      applicabilityDecisions = [],
      classAdmissionAssessments = [],
      classAdmissionRequirements = [],
      classAdmissionDecisions = [],
      canManageApplicability = false,
      canApproveApplicability = false,
      canManageAdmission = false,
      canDecideAdmission = false,
      breakdownSummary,
      espAdvisories,
      surveyRequests,
      lookups,
      officeUnits,
      classificationSocieties,
      message,
      error,
    } = handle.props

    let societyOptions = (classificationSocieties ?? []).map((cs) => ({
      value: cs.code,
      label: `${cs.name} (${cs.code})`,
    }))
    let societyFieldConfigs = [
      {
        field: 'classed_by' as const,
        dtLabel: 'Classed By',
        dialogTitle: 'Update Classed By',
        defaultReason: 'Updated vessel classed by society',
        code: ship.classed_by,
        name: ship.classed_by_name,
      },
      {
        field: 'previous_society' as const,
        dtLabel: 'Previous Classification Society',
        dialogTitle: 'Update Previous Classification Society',
        defaultReason: 'Updated vessel previous classification society',
        code: ship.previous_society,
        name: ship.previous_society_name,
      },
      {
        field: 'dual_class' as const,
        dtLabel: 'Dual Class',
        dialogTitle: 'Update Dual Class',
        defaultReason: 'Updated vessel dual class society',
        code: ship.dual_class,
        name: ship.dual_class_name,
      },
    ]

    return (
      <Document title={`${ship.name} (IMO ${ship.imo_number}) | Vessel Particulars`}>
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.ships.index.href()}>Fleet Vessels</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">{ship.name}</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <div mix={titleRowStyle}>
                <h1 mix={heroTitleStyle}>{ship.name}</h1>
                <ShipStatusBadge status={ship.status} />
              </div>
              <p mix={heroSubtitleStyle}>
                <span mix={monoTextStyle}>IMO {ship.imo_number}</span>
                {ship.class_number != null ? (
                  <>
                    {' '}&bull; <span mix={monoTextStyle}>Class #{ship.class_number}</span>
                  </>
                ) : null}{' '}
                &bull; Flag:{' '}
                <strong>{ship.flag_name ? `${ship.flag_name} (${ship.flag_code})` : ship.flag_code}</strong>
              </p>
            </div>
            <div mix={actionGroupStyle}>
              {canRequestSurvey ? (
                <a href={`${routes.requests.new.href()}?ship_id=${encodeURIComponent(ship.id)}`} mix={primaryLinkButtonStyle}>
                  + Request Survey
                </a>
              ) : null}
              <a href={routes.ships.index.href()} mix={secondaryLinkButtonStyle}>
                &larr; Fleet List
              </a>
            </div>
          </header>

          {message ? (
            <div role="status" mix={successBannerStyle}>
              {message}
            </div>
          ) : null}
          {error ? (
            <div role="alert" mix={alertBannerStyle}>
              {error}
            </div>
          ) : null}

          {/* Key Vessel Metrics */}
          <section aria-label="Key vessel figures" mix={kpiGridStyle}>
            <div mix={kpiCardStyle}>
              <p mix={kpiLabelStyle}>Gross Tonnage</p>
              <p mix={kpiValueStyle}>{formatNumber(ship.gross_tonnage)}</p>
            </div>
            <div mix={kpiCardStyle}>
              <p mix={kpiLabelStyle}>Deadweight</p>
              <p mix={kpiValueStyle}>{formatNumber(ship.deadweight, 't')}</p>
            </div>
            <div mix={kpiCardStyle}>
              <p mix={kpiLabelStyle}>Length Overall</p>
              <p mix={kpiValueStyle}>{formatNumber(ship.length_oa ?? ship.length, 'm')}</p>
            </div>
            <div mix={kpiCardStyle}>
              <p mix={kpiLabelStyle}>Build Year</p>
              <p mix={kpiValueStyle}>{formatText(ship.build_year)}</p>
            </div>
          </section>

          {/* Core Ship Particulars */}
          <section aria-label="Vessel Particulars" mix={particularsGridStyle}>
            <div mix={particularCardStyle}>
              <h2 mix={cardHeadingStyle}>Identification &amp; Registry</h2>
              <dl mix={dlStyle}>
                <dt mix={dtStyle}>IMO Number</dt>
                <dd mix={ddStyle}>
                  <span mix={monoTextStyle}>{ship.imo_number}</span>
                </dd>
                <dt mix={dtStyle}>Class Number</dt>
                <dd mix={ddStyle}>{formatText(ship.class_number)}</dd>
                <dt mix={dtStyle}>Call Sign</dt>
                <dd mix={ddStyle}>
                  <span mix={monoTextStyle}>{formatText(ship.call_sign)}</span>
                </dd>
                <dt mix={dtStyle}>Signal Letter</dt>
                <dd mix={ddStyle}>
                  <span mix={monoTextStyle}>{formatText(ship.signal_letter)}</span>
                </dd>
                <dt mix={dtStyle}>MMSI Number</dt>
                <dd mix={ddStyle}>
                  <span mix={monoTextStyle}>{formatText(ship.mmsi_number)}</span>
                </dd>
                <dt mix={dtStyle}>Official Number</dt>
                <dd mix={ddStyle}>
                  <span mix={monoTextStyle}>{formatText(ship.official_number)}</span>
                </dd>
                <dt mix={dtStyle}>Port of Registry</dt>
                <dd mix={ddStyle}>{formatText(ship.port_of_registry)}</dd>
                <dt mix={dtStyle}>Registry No. / Date</dt>
                <dd mix={ddStyle}>
                  {formatText(ship.registry_number)} / {formatDate(ship.date_of_registry)}
                </dd>
                <dt mix={dtStyle}>Previous Names</dt>
                <dd mix={ddStyle}>{formatText(ship.previous_names)}</dd>
              </dl>
            </div>

            <div mix={particularCardStyle}>
              <h2 mix={cardHeadingStyle}>Classification &amp; Dates</h2>
              <dl mix={dlStyle}>
                <dt mix={dtStyle}>Vessel Type</dt>
                <dd mix={ddStyle}>
                  {formatText(ship.type_iacs_name ?? ship.type_iacs)} ({ship.type_iacs})
                  {ship.type_mms_name ? ` / MMS: ${ship.type_mms_name}` : ''}
                </dd>
                <dt mix={dtStyle}>Other Type</dt>
                <dd mix={ddStyle}>{formatText(ship.type_other)}</dd>
                {societyFieldConfigs.map((cfg) => {
                  let formatted = formatSociety(cfg.code, cfg.name)
                  return (
                    <>
                      <dt key={`${cfg.field}-dt`} mix={dtStyle}>
                        {cfg.dtLabel}
                      </dt>
                      <dd key={`${cfg.field}-dd`} mix={ddStyle}>
                        {canSetClassificationSociety && societyOptions.length > 0 ? (
                          <InlineSelectDialogEditor
                            dialogId={`ship-${cfg.field}-${ship.id}`}
                            action={routes.ships.setClassificationSociety.href({ id: ship.id })}
                            csrf={csrf}
                            fieldName="society_code"
                            fieldLabel={cfg.dtLabel}
                            currentValue={cfg.code}
                            currentDisplayName={cfg.code || cfg.name ? formatted : null}
                            emptyOptionLabel="-- Unassigned --"
                            dialogTitle={cfg.dialogTitle}
                            defaultReason={cfg.defaultReason}
                            options={societyOptions}
                            hiddenFields={{ field: cfg.field }}
                          />
                        ) : (
                          formatted
                        )}
                      </dd>
                    </>
                  )
                })}
                <dt mix={dtStyle}>Class / Ship Status</dt>
                <dd mix={ddStyle}>
                  {formatText(ship.class_status_name ?? ship.class_status)} /{' '}
                  {formatText(ship.ship_status_name ?? formatShipStatus(ship.status))}
                </dd>
                <dt mix={dtStyle}>Administration</dt>
                <dd mix={ddStyle}>{formatText(ship.administration_type_name ?? ship.administration_type)}</dd>
                <dt mix={dtStyle}>Responsible Office</dt>
                <dd mix={ddStyle}>
                  {canSetResponsibleOffice && officeUnits && officeUnits.length > 0 ? (
                    <ResponsibleOfficeEditor
                      dialogId={`ship-office-${ship.id}`}
                      action={routes.ships.setResponsibleOffice.href({ id: ship.id })}
                      csrf={csrf}
                      currentOfficeId={ship.responsible_office_unit_id}
                      currentOfficeName={ship.responsible_office_unit_name}
                      dialogTitle="Update Responsible Office"
                      defaultReason="Updated vessel responsible office"
                      officeUnits={officeUnits.map((unit) => ({
                        id: unit.id,
                        code: unit.code,
                        name: unit.name,
                        unit_type: unit.unit_type,
                      }))}
                    />
                  ) : (
                    formatText(ship.responsible_office_unit_name)
                  )}
                </dd>
                <dt mix={dtStyle}>MTS Unit</dt>
                <dd mix={ddStyle}>{formatText(ship.responsible_mts_unit_name)}</dd>
                <dt mix={dtStyle}>Built / Build Date</dt>
                <dd mix={ddStyle}>
                  {formatText(ship.build_year)} ({formatDate(ship.build_date)})
                </dd>
                <dt mix={dtStyle}>Keel Laid / Class Entry</dt>
                <dd mix={ddStyle}>
                  {formatDate(ship.keel_laid_date)} / {formatDate(ship.class_entry_date)}
                </dd>
                <dt mix={dtStyle}>Contract / Commission</dt>
                <dd mix={ddStyle}>
                  {formatDate(ship.contract_date)} / {formatDate(ship.commissioning_date)}
                </dd>
              </dl>
            </div>

            <div mix={particularCardStyle}>
              <h2 mix={cardHeadingStyle}>Tonnage &amp; Dimensions</h2>
              <dl mix={dlStyle}>
                <dt mix={dtStyle}>Gross Tonnage (GT)</dt>
                <dd mix={ddStyle}>{formatNumber(ship.gross_tonnage)}</dd>
                <dt mix={dtStyle}>Net / National Tons</dt>
                <dd mix={ddStyle}>
                  {formatNumber(ship.net_tons)} / {formatNumber(ship.national_tons)}
                </dd>
                <dt mix={dtStyle}>Deadweight (DWT)</dt>
                <dd mix={ddStyle}>{formatNumber(ship.deadweight, 't')}</dd>
                <dt mix={dtStyle}>Light Ship / Ballast</dt>
                <dd mix={ddStyle}>
                  {formatNumber(ship.light_ship, 't')} / {formatNumber(ship.ballast_capacity, 'm³')}
                </dd>
                <dt mix={dtStyle}>Equipment Number</dt>
                <dd mix={ddStyle}>{formatNumber(ship.equipment_number)}</dd>
                <dt mix={dtStyle}>Length (L / LOA / LBP)</dt>
                <dd mix={ddStyle}>
                  {formatNumber(ship.length, 'm')} / {formatNumber(ship.length_oa, 'm')} /{' '}
                  {formatNumber(ship.length_bp, 'm')}
                </dd>
                <dt mix={dtStyle}>Moulded Breadth / Depth</dt>
                <dd mix={ddStyle}>
                  {formatNumber(ship.moulded_breadth, 'm')} / {formatNumber(ship.moulded_depth, 'm')}
                </dd>
                <dt mix={dtStyle}>Moulded / Design Draft</dt>
                <dd mix={ddStyle}>
                  {formatNumber(ship.moulded_draft, 'm')} / {formatNumber(ship.design_draft, 'm')}
                </dd>
              </dl>
            </div>
          </section>

          {/* Ship Breakdown & Technical Particulars Summary */}
          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                Technical Breakdown{' '}
                {breakdownSummary ? (
                  <span mix={countPillStyle}>{breakdownSummary.activeNodeCount} active</span>
                ) : null}
              </h2>
              <a href={routes.shipBreakdown.index.href({ id: ship.id })} mix={secondaryLinkButtonStyle}>
                {breakdownSummary ? 'Open Breakdown Workspace' : 'Initialize Breakdown'}
              </a>
            </div>
            {!breakdownSummary ? (
              <p mix={mutedNoteStyle}>No ship technical breakdown instantiated yet.</p>
            ) : (
              <div mix={breakdownCardStyle}>
                <p mix={breakdownTitleStyle}>
                  Template:{' '}
                  {breakdownSummary.templateName
                    ? `${breakdownSummary.templateName} (${breakdownSummary.templateCode ?? ''} v${breakdownSummary.templateVersion ?? ''})`
                    : 'Custom Structure'}
                </p>
                <p mix={breakdownDescStyle}>
                  Active nodes: {breakdownSummary.activeNodeCount} &middot; Removed: {breakdownSummary.removedNodeCount} &middot; CMS/CHS items due (180d): {breakdownSummary.dueSurveyItemCount}
                </p>
                {espAdvisories.length > 0 ? (
                  <p mix={mutedNoteStyle}>
                    ESP advisories: {espAdvisories.map((a) => `${a.code} (${a.coatingCondition ?? a.corrosionLevel ?? 'attention'})`).join(', ')}
                  </p>
                ) : null}
              </div>
            )}
          </section>

          <DataTableSection
            headingId="ship-parties-heading"
            title={"Affiliated Parties"}
            count={parties.length}
            caption={"Commercial and statutory party affiliations"}
            columns={["Organization","Role","Status"]}
            emptyMessage={"No affiliated organizations visible in your scope."}
          >
{parties.map((p) => (
                      <tr key={p.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>{p.org_name}</td>
                        <td mix={tableTdStyle}>{formatPartyRole(p.party_role)}</td>
                        <td mix={tableTdStyle}>
                          <span mix={p.is_current ? badgeToneStyles.success : badgeToneStyles.neutral}>
                            <span aria-hidden="true">{p.is_current ? '●' : '○'}</span>
                            {p.is_current ? 'Active' : 'Historical'}
                          </span>
                        </td>
                      </tr>
                    ))}
          </DataTableSection>

          <ShipNotationsSection
            shipId={ship.id}
            csrf={csrf}
            currentUserId={currentUserId}
            composedClassString={composedClassString}
            notations={notations}
            advisories={notationAdvisories}
            events={notationEvents}
            catalog={notationCatalog}
            parameters={notationParameters}
            reasons={notationReasons}
            canRequest={canRequestNotation}
            canAssign={canAssignNotation}
            canSuspend={canSuspendNotation}
            canReinstate={canReinstateNotation}
            canWithdraw={canWithdrawNotation}
          />

          {/* Certificates */}
          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 id="ship-certs-heading" mix={sectionTitleStyle}>
                Certificates <span mix={countPillStyle}>{certificates.length}</span>
              </h2>
            </div>
            {canAddCertificate && lookups ? (
              <details mix={formDetailsStyle}>
                <summary mix={formSummaryStyle}>+ Add Certificate</summary>
                <form method="post" action={routes.ships.addCertificate.href({ id: ship.id })}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <div mix={formGridStyle}>
                    <label mix={fieldLabelStyle}>
                      Certificate Type *
                      <select name="cert_code" required mix={fieldInputStyle}>
                        <option value="">Select certificate type...</option>
                        {lookups.certificateTypes.map((ct) => (
                          <option key={ct.code} value={ct.code}>
                            {ct.code} &mdash; {ct.description}
                          </option>
                        ))}
                      </select>
                    </label>
                    <label mix={fieldLabelStyle}>
                      Issuing Society
                      <select name="issuing_society_code" defaultValue="CCS" mix={fieldInputStyle}>
                        {lookups.classificationSocieties.map((soc) => (
                          <option key={soc.code} value={soc.code}>
                            {soc.code} &mdash; {soc.name}
                          </option>
                        ))}
                      </select>
                    </label>
                    <label mix={fieldLabelStyle}>
                      Status
                      <select name="status" defaultValue="V" mix={fieldInputStyle}>
                        {lookups.certificateStatuses.map((st) => (
                          <option key={st.code} value={st.code}>
                            {st.name}
                          </option>
                        ))}
                      </select>
                    </label>
                    <label mix={fieldLabelStyle}>
                      Validity Type
                      <select name="validity_type" defaultValue="F" mix={fieldInputStyle}>
                        {lookups.certificateValidityTypes.map((vt) => (
                          <option key={vt.code} value={vt.code}>
                            {vt.name}
                          </option>
                        ))}
                      </select>
                    </label>
                    <label mix={fieldLabelStyle}>
                      Category
                      <select name="category" defaultValue="IC" mix={fieldInputStyle}>
                        {lookups.certificateCategories.map((cat) => (
                          <option key={cat.code} value={cat.code}>
                            {cat.name}
                          </option>
                        ))}
                      </select>
                    </label>
                    <label mix={fieldLabelStyle}>
                      Internal Category
                      <select name="internal_category" defaultValue="ST" mix={fieldInputStyle}>
                        {lookups.certificateInternalCategories.map((icat) => (
                          <option key={icat.code} value={icat.code}>
                            {icat.name}
                          </option>
                        ))}
                      </select>
                    </label>
                    <label mix={fieldLabelStyle}>
                      Issue Date *
                      <input type="date" name="issue_date" required mix={fieldInputStyle} />
                    </label>
                    <label mix={fieldLabelStyle}>
                      Expiry Date
                      <input type="date" name="expiry_date" mix={fieldInputStyle} />
                    </label>
                    <label mix={fieldLabelStyle}>
                      Extended Date
                      <input type="date" name="extended_date" mix={fieldInputStyle} />
                    </label>
                    <label mix={fieldLabelStyle}>
                      Description
                      <input type="text" name="description" maxLength={500} placeholder="Optional override description" mix={fieldInputStyle} />
                    </label>
                    <label mix={fieldLabelStyle}>
                      Remarks
                      <input type="text" name="remarks" maxLength={1000} placeholder="Optional remarks" mix={fieldInputStyle} />
                    </label>
                  </div>
                  <div mix={submitRowStyle}>
                    <button type="submit" mix={primaryLinkButtonStyle}>Save Certificate</button>
                  </div>
                </form>
              </details>
            ) : null}
            {certificates.length === 0 ? (
              <p mix={mutedNoteStyle}>No certificates issued for this vessel.</p>
            ) : (
              <div
                tabIndex={0}
                role="region"
                aria-labelledby="ship-certs-heading"
                mix={tableRegionStyle}
              >
                <table mix={dataTableStyle}>
                  <caption mix={tableCaptionStyle}>Issued statutory and classification certificates</caption>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th scope="col" mix={tableThStyle}>Certificate No.</th>
                      <th scope="col" mix={tableThStyle}>Code</th>
                      <th scope="col" mix={tableThStyle}>Description</th>
                      <th scope="col" mix={tableThStyle}>Issue Date</th>
                      <th scope="col" mix={tableThStyle}>Expiry Date</th>
                      <th scope="col" mix={tableThStyle}>Status</th>
                      <th scope="col" mix={tableThStyle}>e-Certificate</th>
                    </tr>
                  </thead>
                  <tbody>
                    {certificates.map((c) => (
                      <tr key={c.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>
                          <span mix={monoTextStyle}>#{c.certificate_no}</span> (v{c.version})
                        </td>
                        <td mix={tableTdStyle}>
                          <span mix={monoTextStyle}>{c.cert_code}</span>
                        </td>
                        <td mix={tableTdStyle}>
                          {formatText(c.description)}
                          {c.class_notation_text ? (
                            <span mix={subMetaStyle}>
                              Notations: <span mix={monoTextStyle}>{c.class_notation_text}</span>
                            </span>
                          ) : null}
                        </td>
                        <td mix={tableTdStyle}>{formatDate(c.issue_date)}</td>
                        <td mix={tableTdStyle}>{formatDate(c.expiry_date)}</td>
                        <td mix={tableTdStyle}>
                          {formatText(c.status_name ?? c.status)}
                          {c.notation_reissue_required ? (
                            <span mix={subMetaStyle}>
                              <span mix={badgeToneStyles.warn}>Reissue Required</span>
                            </span>
                          ) : null}
                        </td>
                        <td mix={tableTdStyle}>
                          <a
                            href={routes.ships.certificatePdf.href({ id: ship.id, certificateId: c.id })}
                            target="_blank"
                            rel="noreferrer"
                          >
                            PDF
                          </a>
                          {c.utn ? (
                            <span mix={subMetaStyle}>
                              <a
                                href={routes.verify.lookup.href({ utn: c.utn })}
                                target="_blank"
                                rel="noreferrer"
                                mix={monoTextStyle}
                              >
                                {c.utn}
                              </a>
                              {c.signature_level && c.signature_level !== 'unsigned' ? ' · PAdES' : ''}
                            </span>
                          ) : null}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>

          {/* Survey & Audit Schedule */}
          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 id="ship-schedule-heading" mix={sectionTitleStyle}>
                Survey &amp; Audit Schedule <span mix={countPillStyle}>{surveyAudits.length}</span>
              </h2>
            </div>
            {canAddSurveyAudit && lookups ? (
              <details mix={formDetailsStyle}>
                <summary mix={formSummaryStyle}>+ Add Survey &amp; Audit Schedule</summary>
                <form method="post" action={routes.ships.addSurveyAudit.href({ id: ship.id })}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <div mix={formGridStyle}>
                    <label mix={fieldLabelStyle}>
                      Survey / Audit Catalog
                      <select name="survey_catalog_id" mix={fieldInputStyle}>
                        <option value="">-- Custom description --</option>
                        {lookups.surveyAuditCatalog.map((item) => (
                          <option key={item.id} value={String(item.id)}>
                            [{item.item_kind}] {item.name} ({item.code})
                          </option>
                        ))}
                      </select>
                    </label>
                    <label mix={fieldLabelStyle}>
                      Linked Certificate
                      <select name="certificate_id" mix={fieldInputStyle}>
                        <option value="">None</option>
                        {certificates.map((c) => (
                          <option key={c.id} value={c.id}>
                            #{c.certificate_no} &mdash; {c.cert_code}
                          </option>
                        ))}
                      </select>
                    </label>
                    <label mix={fieldLabelStyle}>
                      Description
                      <input
                        type="text"
                        name="description"
                        maxLength={500}
                        placeholder="Required if no catalog item selected"
                        mix={fieldInputStyle}
                      />
                    </label>
                    <label mix={fieldLabelStyle}>
                      Last Held Date (blank for newbuilding)
                      <input type="date" name="last_held_date" mix={fieldInputStyle} />
                    </label>
                    <label mix={fieldLabelStyle}>
                      Place Held *
                      <input type="text" name="place_held" required maxLength={200} placeholder="e.g. Singapore" mix={fieldInputStyle} />
                    </label>
                    <label mix={fieldLabelStyle}>
                      Cycle Anniversary #
                      <select name="anniversary_index" mix={fieldInputStyle}>
                        <option value="">Auto (from cycle)</option>
                        <option value="1">1st Anniversary</option>
                        <option value="2">2nd Anniversary</option>
                        <option value="3">3rd Anniversary</option>
                        <option value="4">4th Anniversary</option>
                      </select>
                    </label>
                    <label mix={fieldLabelStyle}>
                      Schedule Status
                      <select name="schedule_status" defaultValue="" mix={fieldInputStyle}>
                        <option value="">Auto / None</option>
                        {lookups.surveyAuditStatuses.map((st) => (
                          <option key={st.code} value={st.code}>
                            {st.name}
                          </option>
                        ))}
                      </select>
                    </label>
                  </div>
                  <div mix={submitRowStyle}>
                    <button type="submit" mix={primaryLinkButtonStyle}>Save Schedule Item</button>
                  </div>
                </form>
              </details>
            ) : null}
            {surveyAudits.length === 0 ? (
              <p mix={mutedNoteStyle}>No scheduled survey or audit items.</p>
            ) : (
              <div
                tabIndex={0}
                role="region"
                aria-labelledby="ship-schedule-heading"
                mix={tableRegionStyle}
              >
                <table mix={dataTableStyle}>
                  <caption mix={tableCaptionStyle}>Survey and audit periodicity schedule</caption>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th scope="col" mix={tableThStyle}>Description</th>
                      <th scope="col" mix={tableThStyle}>Last Held</th>
                      <th scope="col" mix={tableThStyle}>Place</th>
                      <th scope="col" mix={tableThStyle}>Next Due</th>
                      <th scope="col" mix={tableThStyle}>Window</th>
                      <th scope="col" mix={tableThStyle}>Status</th>
                      <th scope="col" mix={tableThStyle}>Actions</th>
                    </tr>
                  </thead>
                  <tbody>
                    {surveyAudits.map((sa) => {
                      let win = evaluateSurveyScheduleWindow(sa)
                      return (
                        <tr key={sa.id} mix={tableTrStyle}>
                          <td mix={tableTdBoldStyle}>{sa.description}</td>
                          <td mix={tableTdStyle}>{formatDate(sa.last_held_date)}</td>
                          <td mix={tableTdStyle}>{sa.place_held}</td>
                          <td mix={tableTdStyle}>{formatDate(sa.due_date)}</td>
                          <td mix={tableTdStyle}>
                            {formatDate(sa.window_from)} &ndash; {formatDate(sa.window_to)}
                          </td>
                          <td mix={tableTdStyle}>
                            <span mix={badgeToneStyles[win.tone]}>{win.label}</span>
                          </td>
                          <td mix={tableTdStyle}>
                            {win.requestable && canRequestSurvey ? (
                              <a
                                href={buildRequestSurveyHref(ship.id, sa)}
                                mix={compactActionLinkStyle}
                              >
                                Request Survey
                              </a>
                            ) : (
                              '—'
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


          <section mix={panelCardStyle} aria-labelledby="ship-retroactive-heading">
            <div mix={css({ display: 'flex', flexWrap: 'wrap', justifyContent: 'space-between', alignItems: 'center', gap: '0.5rem', marginBottom: '0.75rem' })}>
              <h2 id="ship-retroactive-heading" mix={cardHeadingStyle}>
                Retroactive Requirements ({retroactiveRequirements.length})
              </h2>
              {canManageRetroactiveRequirements ? (
                <form method="post" action={routes.ships.syncRetroactiveRequirements.href({ id: ship.id })}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <button type="submit" mix={compactSecondaryButtonStyle}>
                    Re-evaluate RRs
                  </button>
                </form>
              ) : null}
            </div>
            {retroactiveRequirements.length === 0 ? (
              <p mix={css({ color: 'var(--muted)', margin: 0, fontSize: '0.9rem' })}>
                No published retroactive requirements currently apply to this vessel.
              </p>
            ) : (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Code & Title</th>
                      <th mix={tableThStyle}>Authority / Ref</th>
                      <th mix={tableThStyle}>Due Date</th>
                      <th mix={tableThStyle}>Compliance State</th>
                      {canManageRetroactiveRequirements ? <th mix={tableThStyle}>Override / Exemption</th> : null}
                    </tr>
                  </thead>
                  <tbody>
                    {retroactiveRequirements.map((rr) => (
                      <tr key={rr.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>
                          <div mix={monoTextStyle}>{rr.requirement_code}</div>
                          <div>{rr.requirement_title}</div>
                        </td>
                        <td mix={tableTdStyle}>
                          <div>{rr.source_authority.toUpperCase()} · {rr.requirement_category}</div>
                          <div>{rr.regulatory_reference}</div>
                        </td>
                        <td mix={tableTdStyle}>
                          {formatDate(rr.finding_postponed_due_date ?? rr.finding_due_date ?? rr.computed_due_date)}
                          {rr.due_survey_catalog_code ? ` (${rr.due_survey_catalog_code})` : ''}
                        </td>
                        <td mix={tableTdStyle}>
                          <div>{rr.compliance_state}</div>
                          {rr.exclusion_reason ? <div>{rr.exclusion_reason}</div> : null}
                        </td>
                        {canManageRetroactiveRequirements ? (
                          <td mix={tableTdStyle}>
                            <form
                              method="post"
                              action={routes.ships.setRetroactiveRequirementStatus.href({ id: ship.id })}
                              mix={css({ display: 'flex', flexWrap: 'wrap', gap: '0.35rem', alignItems: 'center' })}
                            >
                              <input type="hidden" name="_csrf" value={csrf} />
                              <input type="hidden" name="ship_req_id" value={rr.id} />
                              <select name="status" defaultValue={rr.applicability_status === 'applicable' ? 'not_applicable_verified' : 'applicable'}>
                                <option value="not_applicable_verified">Mark N/A Verified</option>
                                <option value="exempted">Mark Flag Exempted</option>
                                <option value="applicable">Restore Applicable</option>
                              </select>
                              <input type="text" name="reason" required minLength={5} placeholder="Reason (min 5 chars)" />
                              <button type="submit" mix={compactSecondaryButtonStyle}>Apply</button>
                            </form>
                          </td>
                        ) : null}
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>

          <DataTableSection
            headingId="ship-findings-heading"
            title={"Findings & Conditions"}
            count={findings.length}
            caption={"Open and historical conditions or findings"}
            columns={["Ref","Type","Subject","Issued","Due Date","Status"]}
            emptyMessage={"No findings or conditions recorded."}
          >
{findings.map((f) => (
                      <tr key={f.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>
                          <span mix={monoTextStyle}>{formatText(f.mms_reference)}</span>
                        </td>
                        <td mix={tableTdStyle}>{formatText(f.finding_type_name ?? f.finding_type)}</td>
                        <td mix={tableTdStyle}>{f.subject}</td>
                        <td mix={tableTdStyle}>{formatDate(f.date_issued)}</td>
                        <td mix={tableTdStyle}>{formatDate(f.due_date)}</td>
                        <td mix={tableTdStyle}>{formatText(f.status_name ?? f.status)}</td>
                      </tr>
                    ))}
          </DataTableSection>

          <ApplicabilityAndAdmissionPanels
            ship={ship}
            csrf={csrf}
            currentUserId={currentUserId}
            applicabilityAssessments={applicabilityAssessments}
            applicabilityDecisions={applicabilityDecisions}
            classAdmissionAssessments={classAdmissionAssessments}
            classAdmissionRequirements={classAdmissionRequirements}
            classAdmissionDecisions={classAdmissionDecisions}
            classificationSocieties={classificationSocieties ?? lookups?.classificationSocieties ?? []}
            surveyRequests={surveyRequests}
            canManageApplicability={canManageApplicability}
            canApproveApplicability={canApproveApplicability}
            canManageAdmission={canManageAdmission}
            canDecideAdmission={canDecideAdmission}
          />

          <DataTableSection
            headingId="ship-requests-heading"
            title={"Survey Requests"}
            count={surveyRequests.length}
            caption={"Survey attendance requests submitted for this vessel"}
            columns={["Request No","Port","Station","ETA","Status"]}
            emptyMessage={"No survey requests recorded for this vessel."}
          >
{surveyRequests.map((r) => (
                      <tr key={r.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>
                          <a href={routes.requests.detail.href({ id: r.id })} mix={monoTextStyle}>
                            {r.request_no}
                          </a>
                        </td>
                        <td mix={tableTdStyle}>{r.port_name}</td>
                        <td mix={tableTdStyle}>{r.station_name}</td>
                        <td mix={tableTdStyle}>{formatDate(r.estimated_arrival)}</td>
                        <td mix={tableTdStyle}><StatusBadge status={r.status} /></td>
                      </tr>
                    ))}
          </DataTableSection>
        </main>
      </Document>
    )
  }
}
