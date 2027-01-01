import { CertificateIssueForm } from '../../components/certificate-issue-form.tsx'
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
import { can } from '../../../auth/capabilities.ts'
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
import type { ShipDetailProps, ShipDetailView } from '../types.ts'
import { ShipParticularsSection } from './particulars-section.tsx'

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
      approvedPlans = [],
      surveyAttentionItems = [],
      canManageRetroactiveRequirements = false,
      applicabilityAssessments = [],
      applicabilityDecisions = [],
      classAdmissionAssessments = [],
      classAdmissionRequirements = [],
      classAdmissionDecisions = [],
      finalEntryMsJob = null,
      admissionCertificateTypes = [],
      admissionSurveyCatalog = [],
      shipFlagHistory = null,
      linkedAdmissionJob = null,
      linkedAdmissionReport = null,
      canManageApplicability = false,
      canActivateApplicability = false,
      canConfigureApplicabilityRules = false,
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
    let viewBreadcrumbLabels: Record<Exclude<ShipDetailView, 'status'>, string> = {
      notations: 'Class Notations',
      applicability: 'Regulatory Applicability',
      admission: 'Class Admission',
      retroactive: 'Retroactive Requirements',
      requests: 'Survey Requests',
      approved_plans: 'Approved Plans',
    }
    let currentViewLabel = activeView === 'status' ? null : viewBreadcrumbLabels[activeView]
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
            label: 'Approved Plans',
            href: viewHref('approved_plans'),
            active: activeView === 'approved_plans',
            badge: String(approvedPlans.length),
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
      <Document title={`${ship.name} (IMO ${ship.imo_number}) | ${currentViewLabel ?? 'Vessel Particulars'}`}>
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.ships.index.href()}>Fleet Vessels</a>
            <span aria-hidden="true">/</span>
            {currentViewLabel ? (
              <>
                <a href={shipBaseHref}>{ship.name}</a>
                <span aria-hidden="true">/</span>
                <span aria-current="page">{currentViewLabel}</span>
              </>
            ) : (
              <span aria-current="page">{ship.name}</span>
            )}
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

          {activeView === 'status' ? (
            <>
              {espAdvisories.length > 0 ? (
                <div role="note" mix={espBannerStyle}>
                  <strong>ESP advisories:</strong>{' '}
                  {espAdvisories.map((a) => `${a.code} (${a.coatingCondition ?? a.corrosionLevel ?? 'attention'})`).join(', ')}
                </div>
              ) : null}

              <ShipParticularsSection
                ship={ship}
                additionalTypes={handle.props.additionalTypes ?? []}
                vesselTypesIacs={handle.props.vesselTypesIacs ?? []}
                vesselTypesMms={handle.props.vesselTypesMms ?? []}
                csrf={csrf}
                composedClassString={composedClassString}
                canSetResponsibleOffice={canSetResponsibleOffice}
                canSetClassificationSociety={canSetClassificationSociety}
                officeUnits={officeUnits ?? []}
                societyOptions={societyOptions}
                societyFieldConfigs={societyFieldConfigs}
                particularsAction={particularsAction}
                particularsHidden={particularsHidden}
                triBoolOptions={triBoolOptions}
                undeterminedCount={undeterminedCount}
                canManageApplicability={canManageApplicability}
              />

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
                      {!c.pdf_sha256 &&
                      c.status === 'V' &&
                      c.is_active !== false &&
                      (!(c.extended_date ?? c.expiry_date) || String(c.extended_date ?? c.expiry_date).slice(0, 10) >= new Date().toISOString().slice(0, 10)) &&
                      can(role, 'cert.issue') ? (
                        <CertificateIssueForm
                          action={routes.ships.certificateIssue.href({ id: ship.id, certificateId: c.id })}
                          csrf={csrf}
                          label={c.utn ? 'Issuance incomplete – Retry e-Cert' : 'Issue e-Cert'}
                          returnTo={routes.ships.detail.href({ id: ship.id })}
                        />
                      ) : null}
                      {c.utn && c.pdf_sha256 ? (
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
              canActivateApplicability={canActivateApplicability}
              canConfigureApplicabilityRules={canConfigureApplicabilityRules}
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
              finalEntryMsJob={finalEntryMsJob}
              admissionCertificateTypes={admissionCertificateTypes}
              admissionSurveyCatalog={admissionSurveyCatalog}
              shipFlagHistory={shipFlagHistory}
              linkedAdmissionJob={linkedAdmissionJob}
              linkedAdmissionReport={linkedAdmissionReport}
              interimExpiryDate={certificates.find((c) => c.cert_code === 'CL' && c.validity_type === 'I' && c.is_active)?.expiry_date ?? null}
              classificationSocieties={classificationSocieties ?? []}
              surveyRequests={surveyRequests}
              canManageApplicability={canManageApplicability}
              canActivateApplicability={canActivateApplicability}
              canConfigureApplicabilityRules={canConfigureApplicabilityRules}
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
                {canManageRetroactiveRequirements ? (
                  <form method="post" action={routes.ships.syncRetroactiveRequirements.href({ id: ship.id })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <button type="submit" mix={compactSecondaryButtonStyle}>
                      Re-evaluate Retroactive Requirements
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

          {activeView === 'approved_plans' ? (
            <>
              <DataTableSection
                headingId="ship-approved-plans-heading"
                title="Approved Plans &amp; Drawings"
                count={approvedPlans.length}
                caption="Approved technical drawings and plan appraisal letters for this vessel"
                columns={['Project', 'Document No', 'Title', 'Discipline', 'Revision', 'Determination', 'Approval Letter']}
                emptyMessage="No approved plans or drawings recorded for this vessel."
                defaultOpen={true}
              >
                {approvedPlans.map((ap) => (
                  <tr key={ap.letter_item_id ?? `${ap.document_id}-${ap.revision_id}`} mix={tableTrStyle}>
                    <td mix={tableTdBoldStyle}>
                      {ap.project_id ? (
                        <a href={routes.planApproval.detail.href({ id: ap.project_id })} mix={monoTextStyle}>
                          {ap.project_no}
                        </a>
                      ) : (
                        ap.project_no ?? '—'
                      )}
                    </td>
                    <td mix={tableTdBoldStyle}>
                      <span mix={monoTextStyle}>{ap.document_no}</span>
                    </td>
                    <td mix={tableTdStyle}>{ap.document_title}</td>
                    <td mix={tableTdStyle}>{ap.discipline_label ?? ap.discipline_row_code ?? '—'}</td>
                    <td mix={tableTdStyle}>{ap.revision_label ?? '—'}</td>
                    <td mix={tableTdStyle}>{ap.determination ?? '—'}</td>
                    <td mix={tableTdStyle}>
                      <span mix={monoTextStyle}>{ap.letter_no ?? '—'}</span>
                    </td>
                  </tr>
                ))}
              </DataTableSection>

              <DataTableSection
                headingId="ship-survey-attention-heading"
                title="Survey Attention Handover Items"
                count={surveyAttentionItems.length}
                caption="Plan approval conditions requiring field surveyor verification"
                columns={['Letter', 'Document', 'Verification Scope', 'Status', 'Verified By']}
                emptyMessage="No survey attention handover items for this vessel."
                defaultOpen={true}
              >
                {surveyAttentionItems.map((sa) => (
                  <tr key={sa.id ?? ''} mix={tableTrStyle}>
                    <td mix={tableTdBoldStyle}>
                      <span mix={monoTextStyle}>{sa.letter_no ?? '—'}</span>
                    </td>
                    <td mix={tableTdStyle}>
                      {sa.document_no} Rev {sa.revision_label}
                    </td>
                    <td mix={tableTdStyle}>{sa.verification_scope ?? sa.conditions_text ?? '—'}</td>
                    <td mix={tableTdStyle}>{sa.status ?? '—'}</td>
                    <td mix={tableTdStyle}>{sa.verified_by_name ?? '—'}</td>
                  </tr>
                ))}
              </DataTableSection>
            </>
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
