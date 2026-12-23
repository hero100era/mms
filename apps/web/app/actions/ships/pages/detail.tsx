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
  compactSecondaryButtonStyle,
  countPillStyle,
  dataTableStyle,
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
import { DropdownMenu, type DropdownMenuGroup } from '../../public/dropdown-menu.tsx'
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

const titleRowStyle = css({ display: 'flex', alignItems: 'center', gap: '0.75rem', flexWrap: 'wrap' })
const sectionAccordionPanelStyle = css({
  padding: 0,
  overflow: 'hidden',
})
const sectionAccordionSummaryStyle = css({
  cursor: 'pointer',
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem',
  flexWrap: 'wrap',
  padding: '0.95rem 1.25rem',
  userSelect: 'none',
  listStyle: 'none',
  '&:hover': { backgroundColor: 'var(--row-hover)' },
})
const sectionAccordionHeadingStyle = css({
  margin: 0,
  fontSize: '1.05rem',
  fontWeight: 700,
  color: 'var(--ink)',
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.5rem',
  flexWrap: 'wrap',
})
const sectionAccordionRightStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.75rem',
  marginLeft: 'auto',
})
const sectionAccordionMetaStyle = css({
  fontWeight: 500,
  fontSize: '0.82rem',
  color: 'var(--muted)',
  fontVariantNumeric: 'tabular-nums',
})
const sectionAccordionChevronStyle = css({
  fontSize: '0.78rem',
  color: 'var(--muted)',
})
const sectionAccordionBodyStyle = css({
  padding: '0.75rem 1.25rem 1rem',
  borderTop: '1px solid var(--line)',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.85rem',
})
const propertyGroupStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.3rem',
})
const propertyGroupTitleStyle = css({
  margin: 0,
  paddingBottom: '0.2rem',
  borderBottom: '1px solid var(--line)',
  fontSize: '0.72rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.05em',
  color: 'var(--muted)',
})
const propertyGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(2, minmax(0, 1fr))',
  gap: '0 2rem',
  margin: 0,
  '@media (max-width: 640px)': {
    gridTemplateColumns: '1fr',
  },
})
const propertyCellStyle = css({
  display: 'flex',
  alignItems: 'baseline',
  justifyContent: 'space-between',
  gap: '0.5rem',
  minWidth: 0,
  padding: '0.3rem 0',
  borderBottom: '1px solid var(--line)',
})
const propertyLabelStyle = css({
  fontSize: '0.8rem',
  fontWeight: 600,
  color: 'var(--muted)',
  whiteSpace: 'nowrap',
  flexShrink: 0,
})
const propertyValueStyle = css({
  margin: 0,
  fontSize: '0.84rem',
  color: 'var(--ink)',
  fontVariantNumeric: 'tabular-nums',
  textAlign: 'right',
  wordBreak: 'break-word',
})
const viewBarStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem',
  flexWrap: 'wrap',
  padding: '0.75rem 1rem',
  marginBottom: '1.15rem',
  borderRadius: '10px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})
const espBannerStyle = css({
  padding: '0.75rem 1rem',
  marginBottom: '1.15rem',
  borderRadius: '10px',
  border: '1px solid var(--line)',
  borderLeft: '4px solid var(--warn, #d97706)',
  backgroundColor: 'var(--panel-subtle)',
  fontSize: '0.88rem',
})

export function ShipDetailPage(handle: Handle<ShipDetailProps>) {
  return () => {
    let {
      activeView,
      role,
      currentUserId,
      csrf,
      canSetResponsibleOffice,
      canSetClassificationSociety,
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
      cmsItems,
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

    let isInternal = role !== 'ext_user'
    let latestApp = applicabilityAssessments[0] ?? null
    let latestAdm = classAdmissionAssessments[0] ?? null
    let undeterminedCount = applicabilityDecisions.filter((d) => d.decision === 'UNDETERMINED').length
    let conditionFindings = findings.filter((f) => f.finding_type !== 'M')
    let memoFindings = findings.filter((f) => f.finding_type === 'M')
    let shipBaseHref = routes.ships.detail.href({ id: ship.id })
    let viewHref = (v: string) => (v === 'status' ? shipBaseHref : `${shipBaseHref}?view=${v}`)
    let viewTitles: Record<string, string> = {
      notations: 'Class Notations',
      applicability: 'Regulatory Applicability Assessment',
      admission: 'Class Admission, Transfer & Readmission (PR1A / PR1D / PR28)',
      retroactive: 'Retroactive Requirements',
      requests: 'Survey Requests',
    }
    let particularsAction = routes.ships.updateParticulars.href({ id: ship.id })
    let particularsHidden = { expected_row_version: String(ship.row_version ?? 1) }
    let triBoolOptions = [
      { value: 'true', label: 'Yes' },
      { value: 'false', label: 'No' },
    ]
    let formatTriBool = (v: boolean | null | undefined) => (v == null ? null : v ? 'Yes' : 'No')
    let formatTriBoolStatic = (v: boolean | null | undefined) => (v == null ? '—' : v ? 'Yes' : 'No')

    let vesselMenuGroups: DropdownMenuGroup[] = [
      {
        label: 'Survey & Attendance',
        items: [
          {
            label: 'Survey Requests',
            href: viewHref('requests'),
            active: activeView === 'requests',
            badge: String(surveyRequests.length),
            badgeTone: 'count',
          },
          ...(latestAdm?.survey_request_id
            ? [
                {
                  label: 'Linked TOCA Request',
                  href: routes.requests.detail.href({ id: latestAdm.survey_request_id }),
                  badge: 'Open',
                  badgeTone: 'info' as const,
                },
              ]
            : canRequestSurvey
              ? [
                  {
                    label: 'Start TOCA / Change of Flag',
                    href: `${routes.requests.new.href()}?ship_id=${encodeURIComponent(ship.id)}&survey_types=OCC-TOCA`,
                  },
                ]
              : []),
        ],
      },
      {
        label: 'Class & Technical',
        items: [
          {
            label: 'Class Notations',
            href: viewHref('notations'),
            active: activeView === 'notations',
            badge: String(notations.length),
            badgeTone: 'count',
          },
          {
            label: breakdownSummary ? 'Open Breakdown Workspace' : 'Initialize Breakdown',
            href: routes.shipBreakdown.index.href({ id: ship.id }),
            title: 'Technical Breakdown',
            badge: breakdownSummary ? String(breakdownSummary.activeNodeCount) : undefined,
            badgeTone: 'count',
          },
        ],
      },
      {
        label: 'Statutory & Compliance',
        items: [
          {
            label: 'Regulatory Applicability',
            href: viewHref('applicability'),
            active: activeView === 'applicability',
            badge:
              undeterminedCount > 0
                ? `${undeterminedCount} open`
                : latestApp
                  ? `Rev ${latestApp.revision_no}`
                  : undefined,
            badgeTone: undeterminedCount > 0 ? 'warn' : 'info',
          },
          {
            label: 'Retroactive Requirements',
            href: viewHref('retroactive'),
            active: activeView === 'retroactive',
            badge: String(retroactiveRequirements.length),
            badgeTone: 'count',
          },
          ...(canManageRetroactiveRequirements
            ? [
                {
                  label: 'Re-evaluate Retroactive Requirements',
                  postAction: routes.ships.syncRetroactiveRequirements.href({ id: ship.id }),
                  csrf,
                },
              ]
            : []),
        ],
      },
      ...(isInternal
        ? [
            {
              label: 'Class Admission (PR1A / PR1D / PR28)',
              items: [
                {
                  label: 'Class Admission / TOCA / COF',
                  href: viewHref('admission'),
                  active: activeView === 'admission',
                  badge: latestAdm ? latestAdm.status : undefined,
                  badgeTone: 'info' as const,
                },
              ],
            },
          ]
        : []),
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
                {composedClassString ? (
                  <>
                    {' '}&bull; Class: <span mix={monoTextStyle}>{composedClassString}</span>
                  </>
                ) : null}
              </p>
            </div>
            <div mix={actionGroupStyle}>
              {canRequestSurvey ? (
                <a href={`${routes.requests.new.href()}?ship_id=${encodeURIComponent(ship.id)}`} mix={primaryLinkButtonStyle}>
                  + Request Survey
                </a>
              ) : null}

              <DropdownMenu
                label="Vessel Menu"
                ariaLabel="Vessel functions menu"
                groups={vesselMenuGroups}
              />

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

          {activeView !== 'status' ? (
            <div mix={viewBarStyle}>
              <strong>{viewTitles[activeView] ?? 'Vessel Section'}</strong>
              <a href={shipBaseHref} mix={secondaryLinkButtonStyle}>
                &larr; Back to Vessel Status
              </a>
            </div>
          ) : null}

          {activeView === 'status' ? (
            <>
              {espAdvisories.length > 0 ? (
                <div role="note" mix={espBannerStyle}>
                  <strong>ESP advisories:</strong>{' '}
                  {espAdvisories.map((a) => `${a.code} (${a.coatingCondition ?? a.corrosionLevel ?? 'attention'})`).join(', ')}
                </div>
              ) : null}

              {/* Vessel Particulars (Top-Level Collapsible Accordion with Multi-Column Property Grid) */}
              <section id="ship-particulars-heading" aria-labelledby="ship-particulars-title" mix={[panelCardStyle, sectionAccordionPanelStyle]}>
                <details open>
                  <summary mix={sectionAccordionSummaryStyle}>
                    <h2 id="ship-particulars-title" mix={sectionAccordionHeadingStyle}>
                      Vessel Particulars
                      {undeterminedCount > 0 ? (
                        <span mix={badgeToneStyles.warn}>{undeterminedCount} undetermined</span>
                      ) : null}
                    </h2>
                    <span mix={sectionAccordionRightStyle}>
                      <span mix={sectionAccordionMetaStyle}>
                        GT {formatNumber(ship.gross_tonnage)} &middot; DWT {formatNumber(ship.deadweight, 't')} &middot; LOA{' '}
                        {formatNumber(ship.length_oa ?? ship.length, 'm')} &middot; Built {formatText(ship.build_year)}
                      </span>
                      <span aria-hidden="true" mix={sectionAccordionChevronStyle}>&#9662;</span>
                    </span>
                  </summary>

                  <div mix={sectionAccordionBodyStyle}>
                    <div mix={propertyGroupStyle}>
                      <h3 mix={propertyGroupTitleStyle}>Identification &amp; Registry</h3>
                      <dl mix={propertyGridStyle}>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>IMO Number</dt>
                          <dd mix={propertyValueStyle}>
                            <span mix={monoTextStyle}>{ship.imo_number}</span>
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Class Number</dt>
                          <dd mix={propertyValueStyle}>{formatText(ship.class_number)}</dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Call Sign</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-call-sign-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="call_sign"
                                fieldLabel="Call Sign"
                                inputType="text"
                                maxLength={10}
                                monoDisplay
                                currentValue={ship.call_sign}
                                currentDisplayName={ship.call_sign}
                                dialogTitle="Update Call Sign"
                                defaultReason="Updated vessel call sign"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              <span mix={monoTextStyle}>{formatText(ship.call_sign)}</span>
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Signal Letter</dt>
                          <dd mix={propertyValueStyle}>
                            <span mix={monoTextStyle}>{formatText(ship.signal_letter)}</span>
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>MMSI Number</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-mmsi-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="mmsi_number"
                                fieldLabel="MMSI Number"
                                inputType="text"
                                maxLength={10}
                                monoDisplay
                                currentValue={ship.mmsi_number}
                                currentDisplayName={ship.mmsi_number}
                                dialogTitle="Update MMSI Number"
                                defaultReason="Updated vessel MMSI number"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              <span mix={monoTextStyle}>{formatText(ship.mmsi_number)}</span>
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Official Number</dt>
                          <dd mix={propertyValueStyle}>
                            <span mix={monoTextStyle}>{formatText(ship.official_number)}</span>
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Port of Registry</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-port-registry-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="port_of_registry"
                                fieldLabel="Port of Registry"
                                inputType="text"
                                maxLength={50}
                                currentValue={ship.port_of_registry}
                                currentDisplayName={ship.port_of_registry}
                                dialogTitle="Update Port of Registry"
                                defaultReason="Updated vessel port of registry"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatText(ship.port_of_registry)
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Registry No. / Date</dt>
                          <dd mix={propertyValueStyle}>
                            {formatText(ship.registry_number)} / {formatDate(ship.date_of_registry)}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Previous Names</dt>
                          <dd mix={propertyValueStyle}>{formatText(ship.previous_names)}</dd>
                        </div>
                      </dl>
                    </div>

                    <div mix={propertyGroupStyle}>
                      <h3 mix={propertyGroupTitleStyle}>Classification &amp; Dates</h3>
                      <dl mix={propertyGridStyle}>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Vessel Type</dt>
                          <dd mix={propertyValueStyle}>
                            {formatText(ship.type_iacs_name ?? ship.type_iacs)} ({ship.type_iacs})
                            {ship.type_mms_name ? ` / MMS: ${ship.type_mms_name}` : ''}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Other Type</dt>
                          <dd mix={propertyValueStyle}>{formatText(ship.type_other)}</dd>
                        </div>
                        {societyFieldConfigs.map((cfg) => {
                          let formatted = formatSociety(cfg.code, cfg.name)
                          return (
                            <div key={cfg.field} mix={propertyCellStyle}>
                              <dt mix={propertyLabelStyle}>{cfg.dtLabel}</dt>
                              <dd mix={propertyValueStyle}>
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
                            </div>
                          )
                        })}
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Class / Ship Status</dt>
                          <dd mix={propertyValueStyle}>
                            {formatText(ship.class_status_name ?? ship.class_status)} /{' '}
                            {formatText(ship.ship_status_name ?? formatShipStatus(ship.status))}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Administration</dt>
                          <dd mix={propertyValueStyle}>{formatText(ship.administration_type_name ?? ship.administration_type)}</dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Responsible Office</dt>
                          <dd mix={propertyValueStyle}>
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
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>MTS Unit</dt>
                          <dd mix={propertyValueStyle}>{formatText(ship.responsible_mts_unit_name)}</dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Build Year / Date</dt>
                          <dd mix={propertyValueStyle}>
                            {formatText(ship.build_year)} ({formatDate(ship.build_date)})
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Keel Laid / Class Entry</dt>
                          <dd mix={propertyValueStyle}>
                            {formatDate(ship.keel_laid_date)} / {formatDate(ship.class_entry_date)}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Contract / Commission</dt>
                          <dd mix={propertyValueStyle}>
                            {formatDate(ship.contract_date)} / {formatDate(ship.commissioning_date)}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Delivery Date</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-delivery-date-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="delivery_date"
                                fieldLabel="Delivery Date"
                                inputType="date"
                                currentValue={ship.delivery_date}
                                currentDisplayName={ship.delivery_date ? formatDate(ship.delivery_date) : null}
                                dialogTitle="Update Delivery Date"
                                defaultReason="Verified delivery date from Builder Certificate"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatDate(ship.delivery_date)
                            )}
                          </dd>
                        </div>
                      </dl>
                    </div>

                    <div mix={propertyGroupStyle}>
                      <h3 mix={propertyGroupTitleStyle}>Tonnage, Dimensions &amp; Capacity</h3>
                      <dl mix={propertyGridStyle}>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Gross Tonnage (GT)</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-gt-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="gross_tonnage"
                                fieldLabel="Gross Tonnage (GT)"
                                inputType="number"
                                step="0.01"
                                min={0}
                                currentValue={ship.gross_tonnage != null ? String(ship.gross_tonnage) : ''}
                                currentDisplayName={ship.gross_tonnage != null ? formatNumber(ship.gross_tonnage) : null}
                                dialogTitle="Update Gross Tonnage"
                                defaultReason="Verified gross tonnage from ITC-69"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatNumber(ship.gross_tonnage)
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Deadweight (DWT)</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-dwt-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="deadweight"
                                fieldLabel="Deadweight (t)"
                                inputType="number"
                                step="1"
                                min={0}
                                currentValue={ship.deadweight != null ? String(ship.deadweight) : ''}
                                currentDisplayName={ship.deadweight != null ? formatNumber(ship.deadweight, 't') : null}
                                dialogTitle="Update Deadweight"
                                defaultReason="Updated vessel deadweight"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatNumber(ship.deadweight, 't')
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Net / National Tons</dt>
                          <dd mix={propertyValueStyle}>
                            {formatNumber(ship.net_tons)} / {formatNumber(ship.national_tons)}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Light Ship / Ballast</dt>
                          <dd mix={propertyValueStyle}>
                            {formatNumber(ship.light_ship, 't')} / {formatNumber(ship.ballast_capacity, 'm³')}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Equipment Number</dt>
                          <dd mix={propertyValueStyle}>{formatNumber(ship.equipment_number)}</dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Rule Length (L)</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-length-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="length"
                                fieldLabel="Rule Length (m)"
                                inputType="number"
                                step="0.01"
                                min={0}
                                currentValue={ship.length != null ? String(ship.length) : ''}
                                currentDisplayName={ship.length != null ? formatNumber(ship.length, 'm') : null}
                                dialogTitle="Update Rule Length"
                                defaultReason="Verified vessel length"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatNumber(ship.length, 'm')
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Length OA / LBP</dt>
                          <dd mix={propertyValueStyle}>
                            {formatNumber(ship.length_oa, 'm')} / {formatNumber(ship.length_bp, 'm')}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Moulded Breadth / Depth</dt>
                          <dd mix={propertyValueStyle}>
                            {formatNumber(ship.moulded_breadth, 'm')} / {formatNumber(ship.moulded_depth, 'm')}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Moulded / Design Draft</dt>
                          <dd mix={propertyValueStyle}>
                            {formatNumber(ship.moulded_draft, 'm')} / {formatNumber(ship.design_draft, 'm')}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Propulsion Power (kW)</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-power-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="propulsion_power_kw"
                                fieldLabel="Propulsion Power (kW)"
                                inputType="number"
                                step="1"
                                min={0}
                                currentValue={ship.propulsion_power_kw != null ? String(ship.propulsion_power_kw) : ''}
                                currentDisplayName={
                                  ship.propulsion_power_kw != null ? formatNumber(ship.propulsion_power_kw, 'kW') : null
                                }
                                dialogTitle="Update Propulsion Power"
                                defaultReason="Updated vessel propulsion power"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatNumber(ship.propulsion_power_kw, 'kW')
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Max Passengers</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-max-pax-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="max_passengers"
                                fieldLabel="Max Passengers"
                                inputType="number"
                                step="1"
                                min={0}
                                currentValue={ship.max_passengers != null ? String(ship.max_passengers) : ''}
                                currentDisplayName={ship.max_passengers != null ? formatNumber(ship.max_passengers) : null}
                                dialogTitle="Update Max Passengers"
                                defaultReason="Updated maximum passenger capacity"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatNumber(ship.max_passengers)
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Certified Persons</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-cert-persons-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="certified_persons_count"
                                fieldLabel="Certified Persons"
                                inputType="number"
                                step="1"
                                min={0}
                                currentValue={ship.certified_persons_count != null ? String(ship.certified_persons_count) : ''}
                                currentDisplayName={
                                  ship.certified_persons_count != null ? formatNumber(ship.certified_persons_count) : null
                                }
                                dialogTitle="Update Certified Persons"
                                defaultReason="Updated certified persons count"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatNumber(ship.certified_persons_count)
                            )}
                          </dd>
                        </div>
                      </dl>
                    </div>

                    <div mix={propertyGroupStyle}>
                      <h3 mix={propertyGroupTitleStyle}>Statutory &amp; Service Particulars</h3>
                      <dl mix={propertyGridStyle}>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>International Voyage</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-intl-voyage-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="is_international_voyage"
                                fieldLabel="International Voyage"
                                currentValue={ship.is_international_voyage == null ? '' : String(ship.is_international_voyage)}
                                currentDisplayName={formatTriBool(ship.is_international_voyage)}
                                emptyOptionLabel="-- Unknown --"
                                dialogTitle="Update International Voyage Flag"
                                defaultReason="Updated international voyage status"
                                options={triBoolOptions}
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatTriBoolStatic(ship.is_international_voyage)
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Commercial Service</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-commercial-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="is_commercial"
                                fieldLabel="Commercial Service"
                                currentValue={ship.is_commercial == null ? '' : String(ship.is_commercial)}
                                currentDisplayName={formatTriBool(ship.is_commercial)}
                                emptyOptionLabel="-- Unknown --"
                                dialogTitle="Update Commercial Service Flag"
                                defaultReason="Updated commercial service status"
                                options={triBoolOptions}
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatTriBoolStatic(ship.is_commercial)
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Inland Waterway</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-inland-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="is_inland_waterway"
                                fieldLabel="Inland Waterway"
                                currentValue={ship.is_inland_waterway == null ? '' : String(ship.is_inland_waterway)}
                                currentDisplayName={formatTriBool(ship.is_inland_waterway)}
                                emptyOptionLabel="-- Unknown --"
                                dialogTitle="Update Inland Waterway Flag"
                                defaultReason="Updated inland waterway status"
                                options={triBoolOptions}
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatTriBoolStatic(ship.is_inland_waterway)
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Ballast Water Tanks</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-bwm-tanks-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="has_ballast_water_tanks"
                                fieldLabel="Ballast Water Tanks"
                                currentValue={ship.has_ballast_water_tanks == null ? '' : String(ship.has_ballast_water_tanks)}
                                currentDisplayName={formatTriBool(ship.has_ballast_water_tanks)}
                                emptyOptionLabel="-- Unknown --"
                                dialogTitle="Update Ballast Water Tanks Flag"
                                defaultReason="Updated ballast water tanks status"
                                options={triBoolOptions}
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatTriBoolStatic(ship.has_ballast_water_tanks)
                            )}
                          </dd>
                        </div>
                      </dl>
                    </div>
                  </div>
                </details>
              </section>

              <DataTableSection
                headingId="ship-parties-heading"
                title="Owner & Affiliated Parties"
                count={parties.length}
                caption="Commercial and statutory party affiliations"
                columns={['Organization', 'Role', 'Status']}
                emptyMessage="No affiliated organizations visible in your scope."
                defaultOpen={true}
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

              {/* Certificates */}
              <DataTableSection
                headingId="ship-certs-heading"
                title="Certificates"
                count={certificates.length}
                caption="Issued statutory and classification certificates"
                columns={['Certificate No.', 'Code', 'Description', 'Issue Date', 'Expiry Date', 'Status', 'e-Certificate']}
                emptyMessage="No certificates issued for this vessel."
                defaultOpen={true}
              >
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
              </DataTableSection>

              {/* Survey & Audit Schedule */}
              <DataTableSection
                headingId="ship-schedule-heading"
                title="Survey & Audit Schedule"
                count={surveyAudits.length}
                caption="Survey and audit periodicity schedule"
                columns={['Description', 'Last Held', 'Place', 'Next Due', 'Window', 'Status', 'Actions']}
                emptyMessage="No scheduled survey or audit items."
                defaultOpen={true}
              >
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
              </DataTableSection>

              {/* Conditions (Non-Memo Findings: Class, Statutory, Deficiencies, Retroactive Requirements) */}
              <DataTableSection
                headingId="ship-conditions-heading"
                title="Conditions"
                count={conditionFindings.length}
                caption="Open and historical class conditions, statutory conditions, and deficiencies"
                columns={['Ref', 'Type', 'Subject', 'Issued', 'Due Date', 'Status']}
                emptyMessage="No conditions recorded."
                defaultOpen={conditionFindings.length > 0}
              >
                {conditionFindings.map((f) => (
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

              {/* Memos (Memoranda) */}
              <DataTableSection
                headingId="ship-memos-heading"
                title="Memos"
                count={memoFindings.length}
                caption="Vessel memoranda and informational notes"
                columns={['Ref', 'Subject', 'Issued', 'Due Date', 'Status']}
                emptyMessage="No memos recorded."
                defaultOpen={memoFindings.length > 0}
              >
                {memoFindings.map((f) => (
                  <tr key={f.id} mix={tableTrStyle}>
                    <td mix={tableTdBoldStyle}>
                      <span mix={monoTextStyle}>{formatText(f.mms_reference)}</span>
                    </td>
                    <td mix={tableTdStyle}>{f.subject}</td>
                    <td mix={tableTdStyle}>{formatDate(f.date_issued)}</td>
                    <td mix={tableTdStyle}>{formatDate(f.due_date)}</td>
                    <td mix={tableTdStyle}>{formatText(f.status_name ?? f.status)}</td>
                  </tr>
                ))}
              </DataTableSection>

              {/* CMS / CHS Items */}
              <DataTableSection
                headingId="ship-cms-heading"
                title="CMS / CHS Items"
                count={cmsItems.length}
                caption="Continuous Machinery Survey (CMS) and Continuous Hull Survey (CHS) items"
                columns={['Code', 'Component', 'Scheme', 'Interval', 'Last Credited', 'Due Date', 'CE Eligible', 'Status']}
                emptyMessage={
                  breakdownSummary
                    ? 'No active CMS / CHS items scheduled in the Technical Breakdown.'
                    : 'No Technical Breakdown initialized — open Vessel Menu → Initialize Breakdown to configure CMS items.'
                }
                defaultOpen={cmsItems.length > 0}
              >
                {cmsItems.map((item) => (
                  <tr key={item.id} mix={tableTrStyle}>
                    <td mix={tableTdBoldStyle}>
                      <span mix={monoTextStyle}>{item.node_code}</span>
                    </td>
                    <td mix={tableTdStyle}>
                      {item.node_name}
                      <span mix={subMetaStyle}>{item.survey_catalog_name}</span>
                    </td>
                    <td mix={tableTdStyle}>
                      <span mix={badgeToneStyles.info}>{item.scheme}</span>
                    </td>
                    <td mix={tableTdStyle}>{item.interval_months}m</td>
                    <td mix={tableTdStyle}>{formatDate(item.last_credited_date)}</td>
                    <td mix={tableTdStyle}>
                      {formatDate(item.effective_due_date)}
                      {item.postponed_to ? (
                        <span mix={subMetaStyle}>Postponed</span>
                      ) : null}
                    </td>
                    <td mix={tableTdStyle}>{item.ce_eligible ? 'Yes' : 'No'}</td>
                    <td mix={tableTdStyle}>{item.status}</td>
                  </tr>
                ))}
              </DataTableSection>
            </>
          ) : null}

          {activeView === 'notations' ? (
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
          ) : null}

          {activeView === 'applicability' ? (
            <ApplicabilityAndAdmissionPanels
              mode="applicability"
              ship={ship}
              csrf={csrf}
              currentUserId={currentUserId}
              applicabilityAssessments={applicabilityAssessments}
              applicabilityDecisions={applicabilityDecisions}
              classAdmissionAssessments={classAdmissionAssessments}
              classAdmissionRequirements={classAdmissionRequirements}
              classAdmissionDecisions={classAdmissionDecisions}
              classificationSocieties={classificationSocieties ?? []}
              surveyRequests={surveyRequests}
              canManageApplicability={canManageApplicability}
              canApproveApplicability={canApproveApplicability}
              canManageAdmission={canManageAdmission}
              canDecideAdmission={canDecideAdmission}
            />
          ) : null}

          {activeView === 'admission' ? (
            <ApplicabilityAndAdmissionPanels
              mode="admission"
              ship={ship}
              csrf={csrf}
              currentUserId={currentUserId}
              applicabilityAssessments={applicabilityAssessments}
              applicabilityDecisions={applicabilityDecisions}
              classAdmissionAssessments={classAdmissionAssessments}
              classAdmissionRequirements={classAdmissionRequirements}
              classAdmissionDecisions={classAdmissionDecisions}
              classificationSocieties={classificationSocieties ?? []}
              surveyRequests={surveyRequests}
              canManageApplicability={canManageApplicability}
              canApproveApplicability={canApproveApplicability}
              canManageAdmission={canManageAdmission}
              canDecideAdmission={canDecideAdmission}
            />
          ) : null}

          {activeView === 'retroactive' ? (
            <section mix={panelCardStyle} aria-labelledby="ship-retroactive-heading">
              <div mix={sectionHeaderRowStyle}>
                <h2 id="ship-retroactive-heading" mix={sectionTitleStyle}>
                  Retroactive Requirements <span mix={countPillStyle}>{retroactiveRequirements.length}</span>
                </h2>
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
                        <th mix={tableThStyle}>Code &amp; Title</th>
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
          ) : null}

          {activeView === 'requests' ? (
            <DataTableSection
              headingId="ship-requests-heading"
              title="Survey Requests"
              count={surveyRequests.length}
              caption="Survey attendance requests submitted for this vessel"
              columns={['Request No', 'Port', 'Station', 'ETA', 'Status']}
              emptyMessage="No survey requests recorded for this vessel."
              defaultOpen={true}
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
          ) : null}
        </main>
      </Document>
    )
  }
}
