import { SHIP_CONDITION_OPERATORS, SHIP_CONDITION_TYPE_GROUPS } from '../../condition-types.ts'
import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  ClassNotationCatalogRow,
  EquipmentTypeRow,
  ChecklistTemplateRow,
  ReportWorkflowTypeRow,
  ShipRow,
  SpaceTypeRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'

import { routes } from '../../../../routes.ts'
import { roleLabel } from '../../../roles.ts'
import { AdminQuickNavBar } from '../../components/admin-shell.tsx'
import {
  actionGroupStyle,
  badgeToneStyles,
  compactDangerButtonStyle,
  compactSecondaryButtonStyle,
  countPillStyle,
  dataTableStyle,
  emptyStateStyle,
  monoTextStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../../theme.ts'
import {
  RailSectionNav,
  TwoColumnWorkspace,
  railCardHeaderStyle,
  railCardStyle,
  railCardTitleStyle,
  workspaceHeaderStyle,
  workspaceHeaderTitleRowStyle,
  workspaceSubtitleStyle,
  workspaceTitleStyle,
  type RailNavItem,
} from '../../../components/two-column-workspace.tsx'

import {
  ChevronIcon,
  formatShortDate,
  templateStatusTone,
  type ChecklistConditionSummary,
  type ChecklistPreviewItem,
  type ChecklistTemplateSectionItem,
  type ChecklistTemplateVersionSummary,
  type ChecklistTemplatesAdminPageProps,
} from './shared.tsx'
import {
  activeWorkflowRowStyle,
  anchorLabelTruncateStyle,
  anchorLinkStyle,
  anchorListStyle,
  disclosureBodyStyle,
  disclosureStyle,
  disclosureSummaryLeftStyle,
  disclosureSummaryStyle,
  draftBannerStyle,
  formGridStyle,
  fullWidthButtonStyle,
  inlineFormStyle,
  inputStyle,
  labelStyle,
  lockedBannerStyle,
  metaChipItemStyle,
  metaChipLabelStyle,
  metaChipStripStyle,
  metaChipValueStyle,
  metaTextStyle,
  overviewDescStyle,
  overviewHeadingStyle,
  overviewHeroStyle,
  overviewTitleGroupStyle,
  overviewTitleRowStyle,
  previewFormGridStyle,
  previewSummaryTextStyle,
  previewTableStyle,
  stackedFormStyle,
  statLabelStyle,
  statNumberStyle,
  statSubStyle,
  statTileStyle,
  statValueRowStyle,
  statsStripStyle,
  templateCodeBadgeStyle,
  versionBarStyle,
  versionBarTopStyle,
  versionMetaStripStyle,
  versionPillRowStyle,
  versionTabActiveStyle,
  versionTabStyle,
  disclosureTopMarginStyle,
  itemCodePillStyle,
  mutedRowStyle,
  visuallyHiddenStyle,
  workflowTableStyle,
} from './styles.ts'
import { ChecklistSectionsEditor } from './sections-editor.tsx'

export type {
  ChecklistConditionSummary,
  ChecklistPreviewItem,
  ChecklistTemplateSectionItem,
  ChecklistTemplateVersionSummary,
  ChecklistTemplatesAdminPageProps,
}

export function ChecklistTemplatesAdminPage(handle: Handle<ChecklistTemplatesAdminPageProps>) {
  return () => {
    let {
      csrf,
      currentUserId = null,
      templates,
      selectedTemplateCode,
      templateVersions = [],
      activeVersion = null,
      selectedSections,
      workflowTypes,
      surveyCatalog,
      notations,
      spaceTypes = [],
      equipmentTypes = [],
      ships = [],
      previewShipId = null,
      previewFlagCode = null,
      previewItems = null,
      message,
      error,
    } = handle.props

    let selectedTemplate = templates.find((t) => t.code === selectedTemplateCode) ?? templates[0] ?? null
    let isDraftEditable = activeVersion ? activeVersion.status === 'draft' : true
    let hasDraftVersion = templateVersions.some((v) => v.status === 'draft')
    let isOwnDraftVersion = Boolean(
      activeVersion &&
      activeVersion.status === 'draft' &&
      currentUserId &&
      (activeVersion.createdBy === currentUserId || activeVersion.updatedBy === currentUserId),
    )
    let spaceTypeByCode = new Map(spaceTypes.map((st) => [st.code, st]))
    let equipmentTypeByCode = new Map(equipmentTypes.map((et) => [et.code, et]))
    let notationById = new Map(notations.map((n) => [n.id, n]))
    let previewShip = previewShipId ? ships.find((sh) => sh.id === previewShipId) ?? null : null
    let previewApplicableCount = previewItems ? previewItems.filter((pi) => pi.isApplicable).length : 0
    let previewNaCount = previewItems ? previewItems.length - previewApplicableCount : 0

    let totalItemsCount = selectedSections.reduce((sum, sec) => sum + sec.items.length, 0)
    let mandatoryItemsCount = selectedSections.reduce(
      (sum, sec) => sum + sec.items.filter((it) => it.isMandatory).length,
      0,
    )
    let totalParticularsCount = selectedSections.reduce(
      (sum, sec) => sum + sec.items.reduce((s, it) => s + (it.particulars?.length ?? 0), 0),
      0,
    )
    let totalRulesCount = selectedSections.reduce(
      (sum, sec) =>
        sum +
        (sec.conditions?.length ?? 0) +
        sec.items.reduce((s, it) => s + (it.conditions?.length ?? 0), 0),
      0,
    )

    let templateNavItems: RailNavItem[] = templates.map((t) => ({
      key: t.code,
      label: t.code,
      subtext: t.name,
      href: `${routes.admin.checklistTemplates.index.href()}?template=${encodeURIComponent(t.code)}`,
      active: selectedTemplate?.code === t.code,
      badge: { label: t.status, tone: templateStatusTone(t.status) },
    }))

    let header = (
      <header mix={[workspaceHeaderStyle]}>
        <div>
          <div mix={[workspaceHeaderTitleRowStyle]}>
            <h1 mix={[workspaceTitleStyle]}>Checklist Templates &amp; Workflow Types</h1>
            <span mix={[countPillStyle]}>
              {templates.length} templates · {workflowTypes.length} workflows
            </span>
          </div>
          <p mix={[workspaceSubtitleStyle]}>
            Manage versioned survey checklists, ship applicability rules, typed item particulars, and report approval workflow policies.
          </p>
        </div>
        <div mix={[actionGroupStyle]}>
          <a href="#workflow-types" mix={[secondaryLinkButtonStyle]}>
            Workflow Types
          </a>
          <a href={routes.jobReports.worklist.href()} mix={[secondaryLinkButtonStyle]}>
            Report Worklist
          </a>
          <a href={routes.surveys.index.href()} mix={[secondaryLinkButtonStyle]}>
            Surveys
          </a>
        </div>
      </header>
    )

    let rail = (
      <>
        <RailSectionNav
          title="Checklist Template Directory"
          items={templateNavItems}
          headerRight={<span mix={[countPillStyle]}>{templates.length}</span>}
        />

        {selectedTemplate ? (
          <nav mix={[railCardStyle]} aria-label="On this page">
            <div mix={[railCardHeaderStyle]}>
              <h2 mix={[railCardTitleStyle]}>Template Outline</h2>
              <span mix={[monoTextStyle]}>{selectedTemplate.code}</span>
            </div>
            <ul mix={[anchorListStyle]}>
              <li>
                <a href="#template-overview" mix={[anchorLinkStyle]}>
                  <span mix={[anchorLabelTruncateStyle]}>Overview &amp; Versions</span>
                  {activeVersion ? <span mix={[countPillStyle]}>v{activeVersion.versionNumber}</span> : null}
                </a>
              </li>
              {activeVersion ? (
                <li>
                  <a href="#ship-preview" mix={[anchorLinkStyle]}>
                    <span mix={[anchorLabelTruncateStyle]}>Ship Applicability Preview</span>
                  </a>
                </li>
              ) : null}
              {selectedSections.map((sec) => (
                <li key={sec.id}>
                  <a href={`#section-${sec.id}`} mix={[anchorLinkStyle]}>
                    <span mix={[anchorLabelTruncateStyle]}>
                      {sec.sectionNumber}. {sec.title}
                    </span>
                    <span mix={[countPillStyle]}>{sec.items.length}</span>
                  </a>
                </li>
              ))}
              <li>
                <a href="#workflow-types" mix={[anchorLinkStyle]}>
                  <span mix={[anchorLabelTruncateStyle]}>Report Workflow Types</span>
                  <span mix={[countPillStyle]}>{workflowTypes.length}</span>
                </a>
              </li>
            </ul>
          </nav>
        ) : null}

        <section mix={[railCardStyle]} aria-labelledby="upsert-template-heading">
          <div mix={[railCardHeaderStyle]}>
            <h2 id="upsert-template-heading" mix={[railCardTitleStyle]}>
              Create / Update Template
            </h2>
          </div>
          <details open={templates.length === 0} mix={[disclosureStyle]}>
            <summary mix={[disclosureSummaryStyle]}>
              <span mix={[disclosureSummaryLeftStyle]}>
                <ChevronIcon />
                <span>New or update checklist template</span>
              </span>
            </summary>
            <div mix={[disclosureBodyStyle]}>
              <form
                method="post"
                action={routes.admin.checklistTemplates.templateUpsert.href()}
                aria-labelledby="upsert-template-heading"
                mix={[stackedFormStyle]}
              >
                <input type="hidden" name="_csrf" value={csrf} />
                <div>
                  <label htmlFor="rt-code" mix={[labelStyle]}>Template Code *</label>
                  <input
                    id="rt-code"
                    name="code"
                    type="text"
                    required
                    maxLength={10}
                    autoCorrect="off"
                    autoCapitalize="none"
                    spellCheck={false}
                    placeholder="CLS-AS-02"
                    mix={[inputStyle]}
                  />
                </div>
                <div>
                  <label htmlFor="rt-name" mix={[labelStyle]}>Template Name *</label>
                  <input
                    id="rt-name"
                    name="name"
                    type="text"
                    required
                    placeholder="Annual Class Survey Report"
                    mix={[inputStyle]}
                  />
                </div>
                <div>
                  <label htmlFor="rt-cat" mix={[labelStyle]}>Survey Catalog *</label>
                  <select id="rt-cat" name="survey_catalog_id" required mix={[inputStyle]}>
                    {surveyCatalog.map((c) => (
                      <option key={c.id} value={String(c.id)}>{c.code} — {c.name}</option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="rt-wf" mix={[labelStyle]}>Workflow Type</label>
                  <select id="rt-wf" name="workflow_type_code" mix={[inputStyle]}>
                    <option value="">— Any Workflow —</option>
                    {workflowTypes.map((wf) => (
                      <option key={wf.code} value={wf.code}>{wf.code} — {wf.name}</option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="rt-ver" mix={[labelStyle]}>Version</label>
                  <input id="rt-ver" name="version" type="text" defaultValue="1.0" mix={[inputStyle]} />
                </div>
                <div>
                  <label htmlFor="rt-desc" mix={[labelStyle]}>Description</label>
                  <input id="rt-desc" name="description" type="text" placeholder="Optional notes" mix={[inputStyle]} />
                </div>
                <button type="submit" mix={[primaryLinkButtonStyle, fullWidthButtonStyle]}>Save Template</button>
              </form>
            </div>
          </details>
        </section>
      </>
    )

    return (
      <TwoColumnWorkspace
        documentTitle="Checklist Templates & Workflows · Admin · MMS"
        breadcrumbs={[
          { label: 'Home', href: routes.session.home.href() },
          { label: 'Administration', href: routes.admin.index.href() },
          { label: 'Checklist Templates & Workflows' },
        ]}
        breadcrumbRight={<span mix={[badgeToneStyles.info]}>{roleLabel(handle.props.role)}</span>}
        header={<><AdminQuickNavBar role={handle.props.role} activeKey="checklist-templates" />{header}</>}
        message={message}
        error={error}
        rail={rail}
      >
        {selectedTemplate ? (
          <>
            <section id="template-overview" mix={[panelCardStyle]}>
              <div mix={[overviewHeroStyle]}>
                <div mix={[overviewTitleGroupStyle]}>
                  <div mix={[overviewTitleRowStyle]}>
                    <span mix={[templateCodeBadgeStyle]}>{selectedTemplate.code}</span>
                    <span mix={[badgeToneStyles[templateStatusTone(selectedTemplate.status)]]}>
                      {selectedTemplate.status}
                    </span>
                    <h2 mix={[overviewHeadingStyle]}>{selectedTemplate.name}</h2>
                  </div>
                  {selectedTemplate.description ? (
                    <p mix={[overviewDescStyle]}>{selectedTemplate.description}</p>
                  ) : null}
                  <div mix={[metaChipStripStyle]}>
                    <span mix={[metaChipItemStyle]}>
                      <span mix={[metaChipLabelStyle]}>Template Ver:</span>
                      <span mix={[metaChipValueStyle, monoTextStyle]}>v{selectedTemplate.version}</span>
                    </span>
                    <span mix={[metaChipItemStyle]}>
                      <span mix={[metaChipLabelStyle]}>Workflow:</span>
                      <span mix={[metaChipValueStyle, monoTextStyle]}>
                        {selectedTemplate.workflow_type_code ?? 'any'}
                      </span>
                    </span>
                    {selectedTemplate.survey_catalog_name ? (
                      <span mix={[metaChipItemStyle]}>
                        <span mix={[metaChipLabelStyle]}>Survey Catalog:</span>
                        <span mix={[metaChipValueStyle]}>{selectedTemplate.survey_catalog_name}</span>
                      </span>
                    ) : null}
                  </div>
                </div>

                <div mix={[actionGroupStyle]}>
                  {templateVersions.length === 0 && selectedTemplate.status !== 'published' ? (
                    <form method="post" action={routes.admin.checklistTemplates.templateStatus.href()}>
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="code" value={selectedTemplate.code} />
                      <input type="hidden" name="status" value="published" />
                      <button type="submit" mix={[compactSecondaryButtonStyle]}>Publish</button>
                    </form>
                  ) : null}
                  {selectedTemplate.status !== 'retired' ? (
                    <form method="post" action={routes.admin.checklistTemplates.templateStatus.href()}>
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="code" value={selectedTemplate.code} />
                      <input type="hidden" name="status" value="retired" />
                      <button type="submit" mix={[compactSecondaryButtonStyle]}>Retire</button>
                    </form>
                  ) : null}
                  <form method="post" action={routes.admin.checklistTemplates.templateDelete.href()}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="code" value={selectedTemplate.code} />
                    <button
                      type="submit"
                      aria-label={`Delete template ${selectedTemplate.code}`}
                      mix={[compactDangerButtonStyle]}
                    >
                      Delete
                    </button>
                  </form>
                </div>
              </div>

              <div mix={[statsStripStyle]}>
                <div mix={[statTileStyle]}>
                  <div mix={[statLabelStyle]}>Sections</div>
                  <div mix={[statValueRowStyle]}>
                    <span mix={[statNumberStyle]}>{selectedSections.length}</span>
                    <span mix={[statSubStyle]}>groups</span>
                  </div>
                </div>
                <div mix={[statTileStyle]}>
                  <div mix={[statLabelStyle]}>Checklist Items</div>
                  <div mix={[statValueRowStyle]}>
                    <span mix={[statNumberStyle]}>{totalItemsCount}</span>
                    <span mix={[statSubStyle]}>{mandatoryItemsCount} mandatory</span>
                  </div>
                </div>
                <div mix={[statTileStyle]}>
                  <div mix={[statLabelStyle]}>Particulars</div>
                  <div mix={[statValueRowStyle]}>
                    <span mix={[statNumberStyle]}>{totalParticularsCount}</span>
                    <span mix={[statSubStyle]}>data fields</span>
                  </div>
                </div>
                <div mix={[statTileStyle]}>
                  <div mix={[statLabelStyle]}>Applicability Rules</div>
                  <div mix={[statValueRowStyle]}>
                    <span mix={[statNumberStyle]}>{totalRulesCount}</span>
                    <span mix={[statSubStyle]}>section &amp; item</span>
                  </div>
                </div>
              </div>

              {templateVersions.length > 0 ? (
                <div mix={[versionBarStyle]}>
                  <div mix={[versionBarTopStyle]}>
                    <div mix={[versionPillRowStyle]}>
                      <span mix={[metaChipLabelStyle]}>Versions:</span>
                      {templateVersions.map((v) => {
                        let isActive = activeVersion?.id === v.id
                        return (
                          <a
                            key={v.id}
                            href={`${routes.admin.checklistTemplates.index.href()}?template=${encodeURIComponent(selectedTemplate.code)}&version=${encodeURIComponent(v.id)}`}
                            aria-current={isActive ? 'true' : undefined}
                            mix={[isActive ? versionTabActiveStyle : versionTabStyle]}
                          >
                            <span>v{v.versionNumber}</span>
                            <span mix={[badgeToneStyles[templateStatusTone(v.status)]]}>{v.status}</span>
                          </a>
                        )
                      })}
                    </div>

                    <div mix={[actionGroupStyle]}>
                      {activeVersion && activeVersion.status === 'draft' ? (
                        isOwnDraftVersion ? (
                          <span
                            mix={[badgeToneStyles.warn]}
                            title="Four-eyes control: another authorized manager or compliance reviewer must publish this draft."
                          >
                            Awaiting independent publisher
                          </span>
                        ) : (
                          <form method="post" action={routes.admin.checklistTemplates.versionPublish.href()} mix={[inlineFormStyle]}>
                            <input type="hidden" name="_csrf" value={csrf} />
                            <input type="hidden" name="template_code" value={selectedTemplate.code} />
                            <input type="hidden" name="version_id" value={activeVersion.id} />
                            <button type="submit" mix={[primaryLinkButtonStyle]}>Publish v{activeVersion.versionNumber}</button>
                          </form>
                        )
                      ) : null}
                      {activeVersion && activeVersion.status === 'published' ? (
                        <form method="post" action={routes.admin.checklistTemplates.versionRetire.href()} mix={[inlineFormStyle]}>
                          <input type="hidden" name="_csrf" value={csrf} />
                          <input type="hidden" name="template_code" value={selectedTemplate.code} />
                          <input type="hidden" name="version_id" value={activeVersion.id} />
                          <button type="submit" mix={[compactDangerButtonStyle]}>Retire v{activeVersion.versionNumber}</button>
                        </form>
                      ) : null}
                      {activeVersion && activeVersion.status !== 'draft' && !hasDraftVersion ? (
                        <form method="post" action={routes.admin.checklistTemplates.versionClone.href()} mix={[inlineFormStyle]}>
                          <input type="hidden" name="_csrf" value={csrf} />
                          <input type="hidden" name="template_code" value={selectedTemplate.code} />
                          <input type="hidden" name="source_version_id" value={activeVersion.id} />
                          <button type="submit" mix={[compactSecondaryButtonStyle]}>Clone to New Draft</button>
                        </form>
                      ) : null}
                    </div>
                  </div>

                  {activeVersion ? (
                    <div mix={[versionMetaStripStyle]}>
                      {activeVersion.effectiveFrom ? (
                        <span mix={[metaChipItemStyle]}>
                          <span mix={[metaChipLabelStyle]}>Effective:</span>
                          <span mix={[metaTextStyle, monoTextStyle]}>{formatShortDate(activeVersion.effectiveFrom)}</span>
                        </span>
                      ) : null}
                      {activeVersion.publishedAt ? (
                        <span mix={[metaChipItemStyle]}>
                          <span mix={[metaChipLabelStyle]}>Published:</span>
                          <span mix={[metaTextStyle, monoTextStyle]}>{formatShortDate(activeVersion.publishedAt)}</span>
                        </span>
                      ) : null}
                      {activeVersion.changeSummary ? (
                        <span mix={[metaChipItemStyle]}>
                          <span mix={[metaChipLabelStyle]}>Summary:</span>
                          <span mix={[metaTextStyle]}>{activeVersion.changeSummary}</span>
                        </span>
                      ) : null}
                    </div>
                  ) : null}

                  {activeVersion && !isDraftEditable ? (
                    <div mix={[lockedBannerStyle]} role="note">
                      <strong>Immutable Version</strong>
                      <span>
                        Version v{activeVersion.versionNumber} is {activeVersion.status} and read-only.
                        {hasDraftVersion
                          ? ' Switch to the Draft version pill above to edit sections, items, particulars, or applicability rules.'
                          : ' Use "Clone to New Draft" to create an editable next version.'}
                      </span>
                    </div>
                  ) : activeVersion ? (
                    <div mix={[draftBannerStyle]} role="note">
                      <strong>Draft Editing Active</strong>
                      <span>
                        Editing v{activeVersion.versionNumber}. Changes remain unpublished until you click &ldquo;Publish v{activeVersion.versionNumber}&rdquo;.
                      </span>
                    </div>
                  ) : null}
                </div>
              ) : null}
            </section>

            {activeVersion ? (
              <section id="ship-preview" mix={[panelCardStyle]}>
                <details open={Boolean(previewItems)} mix={[disclosureStyle]}>
                  <summary mix={[disclosureSummaryStyle]}>
                    <span mix={[disclosureSummaryLeftStyle]}>
                      <ChevronIcon />
                      <span>Preview Applicability Against a Ship</span>
                    </span>
                    {previewItems ? (
                      <span mix={[actionGroupStyle]}>
                        <span mix={[badgeToneStyles.success]}>{previewApplicableCount} applicable</span>
                        <span mix={[badgeToneStyles.neutral]}>{previewNaCount} N/A</span>
                      </span>
                    ) : (
                      <span mix={[metaTextStyle]}>Test vessel &amp; flag rules</span>
                    )}
                  </summary>
                  <div mix={[disclosureBodyStyle]}>
                    <form
                      method="get"
                      action={routes.admin.checklistTemplates.index.href()}
                      aria-label="Preview applicability against a ship"
                      mix={[previewFormGridStyle]}
                    >
                      <input type="hidden" name="template" value={selectedTemplate.code} />
                      <input type="hidden" name="version" value={activeVersion.id} />
                      <div>
                        <label htmlFor="preview-ship-id" mix={[labelStyle]}>Vessel *</label>
                        <select
                          id="preview-ship-id"
                          name="preview_ship_id"
                          defaultValue={previewShipId ?? ''}
                          mix={[inputStyle]}
                        >
                          <option value="">— Select a Ship to Preview —</option>
                          {ships.map((sh) => (
                            <option key={sh.id} value={sh.id}>
                              {sh.name} (IMO {sh.imo_number} · {sh.type_iacs} · {sh.flag_code})
                            </option>
                          ))}
                        </select>
                      </div>
                      <div>
                        <label htmlFor="preview-flag-code" mix={[labelStyle]}>Flag Override</label>
                        <input
                          id="preview-flag-code"
                          name="preview_flag_code"
                          type="text"
                          defaultValue={previewFlagCode ?? ''}
                          autoCorrect="off"
                          autoCapitalize="none"
                          spellCheck={false}
                          placeholder="e.g. PA"
                          maxLength={10}
                          mix={[inputStyle]}
                        />
                      </div>
                      <div mix={[actionGroupStyle]}>
                        <button type="submit" mix={[compactSecondaryButtonStyle]}>Preview</button>
                        {previewShipId ? (
                          <a
                            href={`${routes.admin.checklistTemplates.index.href()}?template=${encodeURIComponent(selectedTemplate.code)}&version=${encodeURIComponent(activeVersion.id)}`}
                            mix={[compactSecondaryButtonStyle]}
                          >
                            Clear
                          </a>
                        ) : null}
                      </div>
                    </form>

                    {previewItems ? (
                      previewItems.length === 0 ? (
                        <p mix={[metaTextStyle]}>
                          No checklist items exist in v{activeVersion.versionNumber} yet.
                        </p>
                      ) : (
                        <>
                          {previewShip ? (
                            <p mix={[previewSummaryTextStyle]}>
                              Evaluated v{activeVersion.versionNumber} against <strong>{previewShip.name}</strong> ({previewShip.type_iacs} / {previewShip.type_mms}, flag {previewFlagCode ?? previewShip.flag_code}, GT {previewShip.gross_tonnage ?? '—'}).
                            </p>
                          ) : null}
                          <div tabIndex={0} role="region" aria-label="Ship applicability preview results" mix={[tableRegionStyle]}>
                            <table mix={[dataTableStyle, previewTableStyle]}>
                              <caption mix={[visuallyHiddenStyle]}>
                                Checklist applicability preview for {selectedTemplate.code} v{activeVersion.versionNumber}
                              </caption>
                              <thead mix={[tableHeadStyle]}>
                                <tr>
                                  <th scope="col" mix={[tableThStyle]}>Section</th>
                                  <th scope="col" mix={[tableThStyle]}>Item</th>
                                  <th scope="col" mix={[tableThStyle]}>Status</th>
                                  <th scope="col" mix={[tableThStyle]}>Evaluation Reason</th>
                                </tr>
                              </thead>
                              <tbody>
                                {previewItems.map((pi) => (
                                  <tr key={pi.itemId} mix={pi.isApplicable ? [tableTrStyle] : [tableTrStyle, mutedRowStyle]}>
                                    <th scope="row" mix={[tableTdStyle, monoTextStyle]}>{pi.sectionCode}</th>
                                    <td mix={[tableTdStyle]}>
                                      {pi.itemCode ? <span mix={[itemCodePillStyle]}>{pi.itemCode}</span> : null}{' '}
                                      <span>{pi.itemContent}</span>
                                    </td>
                                    <td mix={[tableTdStyle]}>
                                      <span mix={[pi.isApplicable ? badgeToneStyles.success : badgeToneStyles.neutral]}>
                                        {pi.isApplicable ? 'Applicable' : 'N/A'}
                                      </span>
                                    </td>
                                    <td mix={[tableTdStyle, metaTextStyle]}>{pi.reason ?? (pi.isApplicable ? 'Matches all rules' : '—')}</td>
                                  </tr>
                                ))}
                              </tbody>
                            </table>
                          </div>
                        </>
                      )
                    ) : null}
                  </div>
                </details>
              </section>
            ) : null}

            <ChecklistSectionsEditor
              csrf={csrf}
              selectedTemplate={selectedTemplate}
              activeVersion={activeVersion}
              selectedSections={selectedSections}
              totalItemsCount={totalItemsCount}
              isDraftEditable={isDraftEditable}
              notations={notations}
              spaceTypes={spaceTypes}
              equipmentTypes={equipmentTypes}
              notationById={notationById}
              spaceTypeByCode={spaceTypeByCode}
              equipmentTypeByCode={equipmentTypeByCode}
            />
          </>
        ) : (
          <section mix={[panelCardStyle]}>
            <div mix={[emptyStateStyle]}>No checklist templates defined yet. Create one from the left panel.</div>
          </section>
        )}

        <section id="workflow-types" mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h2 id="workflow-types-heading" mix={[sectionTitleStyle]}>
              Report Workflow Types
              <span mix={[countPillStyle]}>{workflowTypes.length}</span>
            </h2>
          </div>

          <div tabIndex={0} role="region" aria-labelledby="workflow-types-heading" mix={[tableRegionStyle]}>
            <table mix={[dataTableStyle, workflowTableStyle]}>
              <caption mix={[visuallyHiddenStyle]}>
                Configured report workflow types and approval policies
              </caption>
              <thead mix={[tableHeadStyle]}>
                <tr>
                  <th scope="col" mix={[tableThStyle]}>Code</th>
                  <th scope="col" mix={[tableThStyle]}>Name</th>
                  <th scope="col" mix={[tableThStyle]}>Job Type</th>
                  <th scope="col" mix={[tableThStyle]}>Countersign</th>
                  <th scope="col" mix={[tableThStyle]}>Review</th>
                  <th scope="col" mix={[tableThStyle]}>Release Action</th>
                  <th scope="col" mix={[tableThStyle]}>KPI Days</th>
                  <th scope="col" mix={[tableThStyle]}>Actions</th>
                </tr>
              </thead>
              <tbody>
                {workflowTypes.map((wf) => {
                  let isSelectedWorkflow = selectedTemplate?.workflow_type_code === wf.code
                  return (
                    <tr key={wf.code} mix={isSelectedWorkflow ? [tableTrStyle, activeWorkflowRowStyle] : [tableTrStyle]}>
                      <th scope="row" mix={[tableTdStyle, monoTextStyle]}>
                        <span mix={[actionGroupStyle]}>
                          <strong>{wf.code}</strong>
                          {isSelectedWorkflow ? (
                            <span mix={[badgeToneStyles.info]}>Active</span>
                          ) : null}
                        </span>
                      </th>
                      <td mix={[tableTdStyle]}>{wf.name}</td>
                      <td mix={[tableTdStyle]}>
                        <span mix={[badgeToneStyles.neutral]}>{wf.job_type}</span>
                      </td>
                      <td mix={[tableTdStyle]}>
                        <span mix={[badgeToneStyles[wf.countersign_policy === 'always' ? 'warn' : 'neutral']]}>
                          {wf.countersign_policy}
                        </span>
                      </td>
                      <td mix={[tableTdStyle]}>
                        <span mix={[badgeToneStyles[wf.review_policy === 'mandatory' ? 'info' : 'neutral']]}>
                          {wf.review_policy}
                        </span>
                      </td>
                      <td mix={[tableTdStyle, monoTextStyle]}>{wf.release_action_code}</td>
                      <td mix={[tableTdStyle]}>
                        {wf.submit_deadline_days !== null ? (
                          <span mix={[countPillStyle]}>{wf.submit_deadline_days}d</span>
                        ) : (
                          '—'
                        )}
                      </td>
                      <td mix={[tableTdStyle]}>
                        <form method="post" action={routes.admin.checklistTemplates.workflowDelete.href()}>
                          <input type="hidden" name="_csrf" value={csrf} />
                          <input type="hidden" name="code" value={wf.code} />
                          <button
                            type="submit"
                            aria-label={`Delete workflow type ${wf.code}`}
                            mix={[compactDangerButtonStyle]}
                          >
                            Delete
                          </button>
                        </form>
                      </td>
                    </tr>
                  )
                })}
              </tbody>
            </table>
          </div>

          <details mix={[disclosureStyle, disclosureTopMarginStyle]}>
            <summary mix={[disclosureSummaryStyle]}>
              <span mix={[disclosureSummaryLeftStyle]}>
                <ChevronIcon />
                <span>+ Create / Update Workflow Type</span>
              </span>
            </summary>
            <div mix={[disclosureBodyStyle]}>
              <form
                method="post"
                action={routes.admin.checklistTemplates.workflowUpsert.href()}
                aria-label="Create or update workflow type"
              >
                <input type="hidden" name="_csrf" value={csrf} />
                <div mix={[formGridStyle]}>
                  <div>
                    <label htmlFor="wf-code" mix={[labelStyle]}>Code *</label>
                    <input
                      id="wf-code"
                      name="code"
                      type="text"
                      required
                      autoCorrect="off"
                      autoCapitalize="none"
                      spellCheck={false}
                      placeholder="custom_survey"
                      mix={[inputStyle]}
                    />
                  </div>
                  <div>
                    <label htmlFor="wf-name" mix={[labelStyle]}>Name *</label>
                    <input id="wf-name" name="name" type="text" required placeholder="Custom Survey Report" mix={[inputStyle]} />
                  </div>
                  <div>
                    <label htmlFor="wf-jtype" mix={[labelStyle]}>Job Type *</label>
                    <select id="wf-jtype" name="job_type" mix={[inputStyle]}>
                      <option value="survey">survey</option>
                      <option value="audit">audit</option>
                      <option value="mc_testing">mc_testing</option>
                      <option value="newbuilding">newbuilding</option>
                      <option value="pac">pac</option>
                    </select>
                  </div>
                  <div>
                    <label htmlFor="wf-cs" mix={[labelStyle]}>Countersign Policy *</label>
                    <select id="wf-cs" name="countersign_policy" mix={[inputStyle]}>
                      <option value="if_lead_lacks_release">if_lead_lacks_release</option>
                      <option value="always">always</option>
                      <option value="never">never</option>
                    </select>
                  </div>
                  <div>
                    <label htmlFor="wf-rev" mix={[labelStyle]}>Review Policy *</label>
                    <select id="wf-rev" name="review_policy" mix={[inputStyle]}>
                      <option value="mandatory">mandatory</option>
                      <option value="optional">optional</option>
                    </select>
                  </div>
                  <div>
                    <label htmlFor="wf-rel" mix={[labelStyle]}>Release Action Code *</label>
                    <input
                      id="wf-rel"
                      name="release_action_code"
                      type="text"
                      required
                      autoCorrect="off"
                      autoCapitalize="none"
                      spellCheck={false}
                      defaultValue="survey.report.release"
                      mix={[inputStyle]}
                    />
                  </div>
                  <div>
                    <label htmlFor="wf-days" mix={[labelStyle]}>Submit Deadline (Days)</label>
                    <input id="wf-days" name="submit_deadline_days" type="number" min="1" defaultValue="14" mix={[inputStyle]} />
                  </div>
                </div>
                <button type="submit" mix={[primaryLinkButtonStyle]}>Save Workflow Type</button>
              </form>
            </div>
          </details>
        </section>
      </TwoColumnWorkspace>
    )
  }
}
