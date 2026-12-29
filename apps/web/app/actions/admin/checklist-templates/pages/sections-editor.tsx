import type { Handle } from 'remix/component'
import type {
  ChecklistTemplateRow,
  ClassNotationCatalogRow,
  EquipmentTypeRow,
  SpaceTypeRow,
} from '@mms/pgrst-client'
import { routes } from '../../../../routes.ts'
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
  sectionHeaderRowStyle,
  sectionTitleStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../../theme.ts'
import {
  COMPLETION_STAGE_OPTIONS,
  CONDITION_OPERATORS,
  PARTICULAR_DATA_TYPES,
  SHIP_CONDITION_TYPE_GROUPS,
  ChevronIcon,
  formatParticularText,
  renderConditionPills,
  type ChecklistTemplateSectionItem,
  type ChecklistTemplateVersionSummary,
} from './shared.tsx'
import {
  builderBoxStyle,
  builderBoxTitleStyle,
  builderRowGridStyle,
  compactInputStyle,
  compactLabelStyle,
  disclosureBodyStyle,
  disclosureStyle,
  disclosureSummaryLeftStyle,
  disclosureSummaryStyle,
  disclosureTopMarginStyle,
  formGridStyle,
  inlineDisclosureBodyStyle,
  inlineDisclosureStyle,
  inlineDisclosureSummaryStyle,
  inlineFormStyle,
  inputStyle,
  itemCellContentStyle,
  itemCodePillStyle,
  itemDescriptionStyle,
  itemIdentityCellStyle,
  itemIdentityStackStyle,
  itemMetaGroupLabelStyle,
  itemMetaGroupStyle,
  itemNumberTextStyle,
  itemsTableStyle,
  labelStyle,
  metaTextStyle,
  mutedRowStyle,
  pillRemoveButtonStyle,
  pillRemoveFormStyle,
  sectionCardBodyStyle,
  sectionCardHeaderStyle,
  sectionCardStyle,
  sectionDescTextStyle,
  sectionHeadingTextStyle,
  sectionListStackStyle,
  sectionNumBadgeStyle,
  sectionScopeBarStyle,
  sectionTitleBodyStyle,
  sectionTitleLeftStyle,
  stackedFormStyle,
  visuallyHiddenStyle,
} from './styles.ts'

export interface ChecklistSectionsEditorProps {
  csrf: string
  selectedTemplate: ChecklistTemplateRow
  activeVersion: ChecklistTemplateVersionSummary | null
  selectedSections: ChecklistTemplateSectionItem[]
  totalItemsCount: number
  isDraftEditable: boolean
  notations: ClassNotationCatalogRow[]
  spaceTypes: SpaceTypeRow[]
  equipmentTypes: EquipmentTypeRow[]
  notationById: Map<number, ClassNotationCatalogRow>
  spaceTypeByCode: Map<string, SpaceTypeRow>
  equipmentTypeByCode: Map<string, EquipmentTypeRow>
}

export function ChecklistSectionsEditor(handle: Handle<ChecklistSectionsEditorProps>) {
  return () => {
    let {
      csrf,
      selectedTemplate,
      activeVersion,
      selectedSections,
      totalItemsCount,
      isDraftEditable,
      notations,
      spaceTypes,
      equipmentTypes,
      notationById,
      spaceTypeByCode,
      equipmentTypeByCode,
    } = handle.props

    return (
            <section id="checklist-sections" mix={[panelCardStyle]}>
              <div mix={[sectionHeaderRowStyle]}>
                <h2 mix={[sectionTitleStyle]}>
                  Checklist Sections
                  <span mix={[countPillStyle]}>
                    {selectedSections.length} sections · {totalItemsCount} items
                  </span>
                </h2>
              </div>

              {selectedSections.length === 0 ? (
                <div mix={[emptyStateStyle]}>No sections defined on this template version yet.</div>
              ) : (
                <div mix={[sectionListStackStyle]}>
                  {selectedSections.map((sec) => {
                    let versionId = activeVersion ? activeVersion.id : null
                    let sectionTableHeadingId = `sec-heading-${sec.id}`
                    return (
                      <article key={sec.id} id={`section-${sec.id}`} mix={[sectionCardStyle]}>
                        <header mix={[sectionCardHeaderStyle]}>
                          <div mix={[sectionTitleLeftStyle]}>
                            <span mix={[sectionNumBadgeStyle]} aria-hidden="true">{sec.sectionNumber}</span>
                            <div mix={[sectionTitleBodyStyle]}>
                              <h3 id={sectionTableHeadingId} mix={[sectionHeadingTextStyle]}>
                                <span>{sec.title}</span>
                                <span mix={[itemCodePillStyle]}>{sec.code}</span>
                                <span mix={[countPillStyle]}>
                                  {sec.items.length} {sec.items.length === 1 ? 'item' : 'items'}
                                </span>
                                {sec.defaultCompletionStage === 'before_approval' ? (
                                  <span mix={[badgeToneStyles.warn]}>Default: Before Onboard</span>
                                ) : null}
                              </h3>
                              {sec.description ? <p mix={[sectionDescTextStyle]}>{sec.description}</p> : null}
                            </div>
                          </div>

                          {isDraftEditable ? (
                            <div mix={[actionGroupStyle]}>
                              <form method="post" action={routes.admin.checklistTemplates.sectionUpsert.href()} mix={[inlineFormStyle]}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="checklist_template_code" value={selectedTemplate.code} />
                                {versionId ? <input type="hidden" name="template_version_id" value={versionId} /> : null}
                                <input type="hidden" name="section_id" value={String(sec.id)} />
                                <input type="hidden" name="code" value={sec.code} />
                                <input type="hidden" name="section_number" value={sec.sectionNumber} />
                                <input type="hidden" name="title" value={sec.title} />
                                <input type="hidden" name="description" value={sec.description ?? ''} />
                                {sec.sortOrder != null ? <input type="hidden" name="sort_order" value={String(sec.sortOrder)} /> : null}
                                <label htmlFor={`sec-${sec.id}-default-stage`} mix={[visuallyHiddenStyle]}>
                                  Default Completion Stage for section {sec.code}
                                </label>
                                <select
                                  id={`sec-${sec.id}-default-stage`}
                                  name="default_completion_stage"
                                  defaultValue={sec.defaultCompletionStage ?? 'after_approval'}
                                  mix={[compactInputStyle]}
                                >
                                  {COMPLETION_STAGE_OPTIONS.map((opt) => (
                                    <option key={opt.value} value={opt.value}>{opt.label}</option>
                                  ))}
                                </select>
                                <button type="submit" mix={[compactSecondaryButtonStyle]}>Save Default Stage</button>
                              </form>
                              <form method="post" action={routes.admin.checklistTemplates.sectionDelete.href()}>
                              <input type="hidden" name="_csrf" value={csrf} />
                              <input type="hidden" name="template_code" value={selectedTemplate.code} />
                              {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                              <input type="hidden" name="section_id" value={String(sec.id)} />
                              <button
                                type="submit"
                                aria-label={`Delete section ${sec.code} ${sec.title}`}
                                mix={[compactDangerButtonStyle]}
                              >
                                Delete Section
                              </button>
                            </form>
                            </div>
                          ) : null}
                        </header>

                        {(sec.conditions ?? []).length > 0 || isDraftEditable ? (
                          <div mix={[sectionScopeBarStyle]}>
                            {renderConditionPills({
                              conditions: sec.conditions ?? [],
                              label: 'Section Scope',
                              isDraftEditable,
                              deleteAction: routes.admin.checklistTemplates.sectionConditionDelete.href(),
                              csrf,
                              templateCode: selectedTemplate.code,
                              versionId,
                            })}
                            {isDraftEditable ? (
                              <details mix={[inlineDisclosureStyle]}>
                                <summary mix={[inlineDisclosureSummaryStyle]}>
                                  <ChevronIcon />
                                  <span>+ Add section applicability rule</span>
                                </summary>
                                <div mix={[inlineDisclosureBodyStyle]}>
                                  <form
                                    method="post"
                                    action={routes.admin.checklistTemplates.sectionConditionUpsert.href()}
                                    mix={[builderRowGridStyle]}
                                  >
                                    <input type="hidden" name="_csrf" value={csrf} />
                                    <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                    {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                                    <input type="hidden" name="section_id" value={String(sec.id)} />
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-cond-type`} mix={[compactLabelStyle]}>Rule Field</label>
                                      <select id={`sec-${sec.id}-cond-type`} name="condition_type" mix={[compactInputStyle]}>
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
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-cond-op`} mix={[compactLabelStyle]}>Operator</label>
                                      <select id={`sec-${sec.id}-cond-op`} name="condition_operator" mix={[compactInputStyle]}>
                                        {CONDITION_OPERATORS.map((op) => (
                                          <option key={op} value={op}>{op}</option>
                                        ))}
                                      </select>
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-cond-val`} mix={[compactLabelStyle]}>Value *</label>
                                      <input
                                        id={`sec-${sec.id}-cond-val`}
                                        name="condition_value"
                                        type="text"
                                        required
                                        autoCorrect="off"
                                        autoCapitalize="none"
                                        spellCheck={false}
                                        placeholder="e.g. BC or BC,OT"
                                        mix={[compactInputStyle]}
                                      />
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-cond-grp`} mix={[compactLabelStyle]}>OR Group</label>
                                      <input
                                        id={`sec-${sec.id}-cond-grp`}
                                        name="condition_group"
                                        type="number"
                                        min="1"
                                        defaultValue="1"
                                        mix={[compactInputStyle]}
                                      />
                                    </div>
                                    <div>
                                      <button type="submit" mix={[compactSecondaryButtonStyle]}>Add Rule</button>
                                    </div>
                                  </form>
                                </div>
                              </details>
                            ) : null}
                          </div>
                        ) : null}

                        <div mix={[sectionCardBodyStyle]}>
                          {sec.items.length > 0 ? (
                            <div tabIndex={0} role="region" aria-labelledby={sectionTableHeadingId} mix={[tableRegionStyle]}>
                              <table mix={[dataTableStyle, itemsTableStyle]}>
                                <caption mix={[visuallyHiddenStyle]}>
                                  Checklist items in section {sec.sectionNumber}: {sec.title}
                                </caption>
                                <thead mix={[tableHeadStyle]}>
                                  <tr>
                                    <th scope="col" mix={[tableThStyle]}>Item</th>
                                    <th scope="col" mix={[tableThStyle]}>Checklist Content, Particulars &amp; Rules</th>
                                    <th scope="col" mix={[tableThStyle]}>Rule Ref</th>
                                    <th scope="col" mix={[tableThStyle]}>Requirement</th>
                                    {isDraftEditable ? <th scope="col" mix={[tableThStyle]}>Actions</th> : null}
                                  </tr>
                                </thead>
                                <tbody>
                                  {sec.items.map((it) => {
                                    let st = it.targetSpaceType ? spaceTypeByCode.get(it.targetSpaceType) : undefined
                                    let et = it.targetEquipmentType ? equipmentTypeByCode.get(it.targetEquipmentType) : undefined
                                    let reqNot = it.requiredNotationId ? notationById.get(it.requiredNotationId) : undefined
                                    let hasTargets = Boolean(it.targetSpaceType || it.targetEquipmentType || reqNot)
                                    let particulars = it.particulars ?? []
                                    let conditions = it.conditions ?? []

                                    return (
                                      <tr key={it.id} mix={[tableTrStyle]}>
                                        <th scope="row" mix={[itemIdentityCellStyle]}>
                                          <div mix={[itemIdentityStackStyle]}>
                                            <span mix={[itemNumberTextStyle]}>#{it.itemNumber}</span>
                                            {it.code ? <span mix={[itemCodePillStyle]}>{it.code}</span> : null}
                                          </div>
                                        </th>
                                        <td mix={[tableTdStyle]}>
                                          <div mix={[itemCellContentStyle]}>{it.content}</div>
                                          {it.description ? <div mix={[itemDescriptionStyle]}>{it.description}</div> : null}

                                          {hasTargets ? (
                                            <div mix={[itemMetaGroupStyle]}>
                                              <span mix={[itemMetaGroupLabelStyle]}>Scope:</span>
                                              {it.targetSpaceType ? (
                                                <span mix={[badgeToneStyles.info]}>
                                                  Space: {st ? `${st.code} (${st.label})` : it.targetSpaceType}
                                                </span>
                                              ) : null}
                                              {it.targetEquipmentType ? (
                                                <span mix={[badgeToneStyles.info]}>
                                                  Equipment: {et ? `${et.code} (${et.label})` : it.targetEquipmentType}
                                                </span>
                                              ) : null}
                                              {reqNot ? (
                                                <span mix={[badgeToneStyles.neutral]}>
                                                  Notation: {reqNot.notation_code}
                                                </span>
                                              ) : null}
                                            </div>
                                          ) : null}

                                          {particulars.length > 0 ? (
                                            <div mix={[itemMetaGroupStyle]}>
                                              <span mix={[itemMetaGroupLabelStyle]}>Particulars:</span>
                                              {particulars.map((pt) => (
                                                <span key={pt.id} mix={[badgeToneStyles.info]}>
                                                  <span>{formatParticularText(pt)}</span>
                                                  {isDraftEditable ? (
                                                    <form
                                                      method="post"
                                                      action={routes.admin.checklistTemplates.particularDelete.href()}
                                                      mix={[pillRemoveFormStyle]}
                                                    >
                                                      <input type="hidden" name="_csrf" value={csrf} />
                                                      <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                                      {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                                                      <input type="hidden" name="particular_id" value={String(pt.id)} />
                                                      <button
                                                        type="submit"
                                                        aria-label={`Remove particular ${pt.attrTitle}`}
                                                        mix={[pillRemoveButtonStyle]}
                                                      >
                                                        ×
                                                      </button>
                                                    </form>
                                                  ) : null}
                                                </span>
                                              ))}
                                            </div>
                                          ) : null}

                                          {renderConditionPills({
                                            conditions,
                                            label: 'Rules',
                                            prefix: 'Rule ',
                                            isDraftEditable,
                                            deleteAction: routes.admin.checklistTemplates.conditionDelete.href(),
                                            csrf,
                                            templateCode: selectedTemplate.code,
                                            versionId,
                                          })}

                                          {isDraftEditable ? (
                                            <details mix={[inlineDisclosureStyle]}>
                                              <summary mix={[inlineDisclosureSummaryStyle]}>
                                                <ChevronIcon />
                                                <span>Configure rules, particulars &amp; targets</span>
                                              </summary>
                                              <div mix={[inlineDisclosureBodyStyle]}>
                                                <div mix={[builderBoxStyle]}>
                                                  <div mix={[builderBoxTitleStyle]}>Add Applicability Rule</div>
                                                  <form
                                                    method="post"
                                                    action={routes.admin.checklistTemplates.conditionUpsert.href()}
                                                    mix={[builderRowGridStyle]}
                                                  >
                                                    <input type="hidden" name="_csrf" value={csrf} />
                                                    <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                                    {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                                                    <input type="hidden" name="checklist_item_id" value={String(it.id)} />
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-cond-type`} mix={[compactLabelStyle]}>Rule Field</label>
                                                      <select id={`item-${it.id}-cond-type`} name="condition_type" defaultValue="flag_code" mix={[compactInputStyle]}>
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
                                                    </div>
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-cond-op`} mix={[compactLabelStyle]}>Operator</label>
                                                      <select id={`item-${it.id}-cond-op`} name="condition_operator" mix={[compactInputStyle]}>
                                                        {CONDITION_OPERATORS.map((op) => (
                                                          <option key={op} value={op}>{op}</option>
                                                        ))}
                                                      </select>
                                                    </div>
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-cond-val`} mix={[compactLabelStyle]}>Value *</label>
                                                      <input
                                                        id={`item-${it.id}-cond-val`}
                                                        name="condition_value"
                                                        type="text"
                                                        required
                                                        autoCorrect="off"
                                                        autoCapitalize="none"
                                                        spellCheck={false}
                                                        placeholder="e.g. PA or BC"
                                                        mix={[compactInputStyle]}
                                                      />
                                                    </div>
                                                    <div>
                                                      <button type="submit" mix={[compactSecondaryButtonStyle]}>+ Rule</button>
                                                    </div>
                                                  </form>
                                                </div>

                                                <div mix={[builderBoxStyle]}>
                                                  <div mix={[builderBoxTitleStyle]}>Add Particular Field</div>
                                                  <form
                                                    method="post"
                                                    action={routes.admin.checklistTemplates.particularUpsert.href()}
                                                    mix={[builderRowGridStyle]}
                                                  >
                                                    <input type="hidden" name="_csrf" value={csrf} />
                                                    <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                                    {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                                                    <input type="hidden" name="checklist_item_id" value={String(it.id)} />
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-attr-key`} mix={[compactLabelStyle]}>Key *</label>
                                                      <input
                                                        id={`item-${it.id}-attr-key`}
                                                        name="attr_key"
                                                        type="text"
                                                        required
                                                        autoCorrect="off"
                                                        autoCapitalize="none"
                                                        spellCheck={false}
                                                        placeholder="thickness"
                                                        mix={[compactInputStyle]}
                                                      />
                                                    </div>
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-attr-title`} mix={[compactLabelStyle]}>Title *</label>
                                                      <input
                                                        id={`item-${it.id}-attr-title`}
                                                        name="attr_title"
                                                        type="text"
                                                        required
                                                        placeholder="Plate Thickness"
                                                        mix={[compactInputStyle]}
                                                      />
                                                    </div>
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-data-type`} mix={[compactLabelStyle]}>Data Type</label>
                                                      <select id={`item-${it.id}-data-type`} name="data_type" mix={[compactInputStyle]}>
                                                        {PARTICULAR_DATA_TYPES.map((dt) => (
                                                          <option key={dt} value={dt}>{dt}</option>
                                                        ))}
                                                      </select>
                                                    </div>
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-unit`} mix={[compactLabelStyle]}>Unit</label>
                                                      <input
                                                        id={`item-${it.id}-unit`}
                                                        name="unit"
                                                        type="text"
                                                        placeholder="mm"
                                                        mix={[compactInputStyle]}
                                                      />
                                                    </div>
                                                    <div>
                                                      <button type="submit" mix={[compactSecondaryButtonStyle]}>+ Particular</button>
                                                    </div>
                                                  </form>
                                                </div>

                                                <div mix={[builderBoxStyle]}>
                                                  <div mix={[builderBoxTitleStyle]}>Stage &amp; Breakdown Targets</div>
                                                  <form
                                                    method="post"
                                                    action={routes.admin.checklistTemplates.itemUpsert.href()}
                                                    mix={[builderRowGridStyle]}
                                                  >
                                                    <input type="hidden" name="_csrf" value={csrf} />
                                                    <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                                    {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                                                    <input type="hidden" name="section_id" value={String(sec.id)} />
                                                    <input type="hidden" name="item_id" value={String(it.id)} />
                                                    <input type="hidden" name="item_number" value={String(it.itemNumber)} />
                                                    <input type="hidden" name="code" value={it.code ?? ''} />
                                                    <input type="hidden" name="content" value={it.content} />
                                                    <input type="hidden" name="description" value={it.description ?? ''} />
                                                    <input type="hidden" name="required_notation_id" value={it.requiredNotationId ? String(it.requiredNotationId) : ''} />
                                                    <input type="hidden" name="reg_reference" value={it.regReference ?? ''} />
                                                    <input type="hidden" name="is_mandatory" value={it.isMandatory ? 'true' : 'false'} />
                                                    <input type="hidden" name="sort_order" value={String(it.sortOrder)} />
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-stage`} mix={[compactLabelStyle]}>Completion Stage</label>
                                                      <select
                                                        id={`item-${it.id}-stage`}
                                                        name="completion_stage"
                                                        defaultValue={it.completionStage ?? 'after_approval'}
                                                        mix={[compactInputStyle]}
                                                      >
                                                        {COMPLETION_STAGE_OPTIONS.map((opt) => (
                                                          <option key={opt.value} value={opt.value}>{opt.label}</option>
                                                        ))}
                                                      </select>
                                                    </div>
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-space-type`} mix={[compactLabelStyle]}>Target Space Type</label>
                                                      <select
                                                        id={`item-${it.id}-space-type`}
                                                        name="target_space_type"
                                                        defaultValue={it.targetSpaceType ?? ''}
                                                        mix={[compactInputStyle]}
                                                      >
                                                        <option value="">— None —</option>
                                                        {spaceTypes.map((space) => (
                                                          <option key={space.code} value={space.code}>
                                                            {space.code} — {space.label}
                                                          </option>
                                                        ))}
                                                      </select>
                                                    </div>
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-equip-type`} mix={[compactLabelStyle]}>Target Equipment Type</label>
                                                      <select
                                                        id={`item-${it.id}-equip-type`}
                                                        name="target_equipment_type"
                                                        defaultValue={it.targetEquipmentType ?? ''}
                                                        mix={[compactInputStyle]}
                                                      >
                                                        <option value="">— None —</option>
                                                        {equipmentTypes.map((equip) => (
                                                          <option key={equip.code} value={equip.code}>
                                                            {equip.code} — {equip.label}
                                                          </option>
                                                        ))}
                                                      </select>
                                                    </div>
                                                    <div>
                                                      <button type="submit" mix={[compactSecondaryButtonStyle]}>Save Settings</button>
                                                    </div>
                                                  </form>
                                                </div>
                                              </div>
                                            </details>
                                          ) : null}
                                        </td>
                                        <td mix={[tableTdStyle, monoTextStyle]}>
                                          {it.regReference ?? <span mix={[metaTextStyle]}>—</span>}
                                        </td>
                                        <td mix={[tableTdStyle]}>
                                          <div mix={[actionGroupStyle]}>
                                            <span mix={[it.isMandatory ? badgeToneStyles.info : badgeToneStyles.neutral]}>
                                              {it.isMandatory ? 'Mandatory' : 'Optional'}
                                            </span>
                                            {it.completionStage === 'before_approval' ? (
                                              <span mix={[badgeToneStyles.warn]}>Before Onboard</span>
                                            ) : (
                                              <span mix={[badgeToneStyles.neutral]}>Post-Onboard</span>
                                            )}
                                          </div>
                                        </td>
                                        {isDraftEditable ? (
                                          <td mix={[tableTdStyle]}>
                                            <form method="post" action={routes.admin.checklistTemplates.itemDelete.href()}>
                                              <input type="hidden" name="_csrf" value={csrf} />
                                              <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                              {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                                              <input type="hidden" name="item_id" value={String(it.id)} />
                                              <button
                                                type="submit"
                                                aria-label={`Delete item ${it.code ?? it.itemNumber}`}
                                                mix={[compactDangerButtonStyle]}
                                              >
                                                Delete
                                              </button>
                                            </form>
                                          </td>
                                        ) : null}
                                      </tr>
                                    )
                                  })}
                                </tbody>
                              </table>
                            </div>
                          ) : (
                            <p mix={[metaTextStyle]}>No items in this section yet.</p>
                          )}

                          {isDraftEditable ? (
                            <details open={sec.items.length === 0} mix={[disclosureStyle]}>
                              <summary mix={[disclosureSummaryStyle]}>
                                <span mix={[disclosureSummaryLeftStyle]}>
                                  <ChevronIcon />
                                  <span>+ Add Checklist Item to Section {sec.sectionNumber}</span>
                                </span>
                              </summary>
                              <div mix={[disclosureBodyStyle]}>
                                <form
                                  method="post"
                                  action={routes.admin.checklistTemplates.itemUpsert.href()}
                                >
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                  {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                                  <input type="hidden" name="section_id" value={String(sec.id)} />
                                  <div mix={[formGridStyle]}>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-add-num`} mix={[labelStyle]}>Item # *</label>
                                      <input
                                        id={`sec-${sec.id}-add-num`}
                                        name="item_number"
                                        type="number"
                                        min="1"
                                        required
                                        defaultValue={String(sec.items.length + 1)}
                                        mix={[inputStyle]}
                                      />
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-add-code`} mix={[labelStyle]}>Item Code</label>
                                      <input
                                        id={`sec-${sec.id}-add-code`}
                                        name="code"
                                        type="text"
                                        autoCorrect="off"
                                        autoCapitalize="none"
                                        spellCheck={false}
                                        placeholder="HULL-01"
                                        mix={[inputStyle]}
                                      />
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-add-content`} mix={[labelStyle]}>Content *</label>
                                      <input
                                        id={`sec-${sec.id}-add-content`}
                                        name="content"
                                        type="text"
                                        required
                                        placeholder="Inspect hatch covers and coamings"
                                        mix={[inputStyle]}
                                      />
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-add-notation`} mix={[labelStyle]}>Required Notation</label>
                                      <select id={`sec-${sec.id}-add-notation`} name="required_notation_id" mix={[inputStyle]}>
                                        <option value="">— Any Vessel —</option>
                                        {notations.map((n) => (
                                          <option key={n.id} value={String(n.id)}>{n.notation_code}</option>
                                        ))}
                                      </select>
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-add-space`} mix={[labelStyle]}>Target Space Type</label>
                                      <select id={`sec-${sec.id}-add-space`} name="target_space_type" mix={[inputStyle]}>
                                        <option value="">— None —</option>
                                        {spaceTypes.map((st) => (
                                          <option key={st.code} value={st.code}>{st.code} — {st.label}</option>
                                        ))}
                                      </select>
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-add-equip`} mix={[labelStyle]}>Target Equipment Type</label>
                                      <select id={`sec-${sec.id}-add-equip`} name="target_equipment_type" mix={[inputStyle]}>
                                        <option value="">— None —</option>
                                        {equipmentTypes.map((et) => (
                                          <option key={et.code} value={et.code}>{et.code} — {et.label}</option>
                                        ))}
                                      </select>
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-add-ref`} mix={[labelStyle]}>Reg Reference</label>
                                      <input
                                        id={`sec-${sec.id}-add-ref`}
                                        name="reg_reference"
                                        type="text"
                                        placeholder="IACS UR Z7"
                                        mix={[inputStyle]}
                                      />
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-add-stage`} mix={[labelStyle]}>Completion Stage</label>
                                      <select
                                        id={`sec-${sec.id}-add-stage`}
                                        name="completion_stage"
                                        defaultValue={sec.defaultCompletionStage ?? 'after_approval'}
                                        mix={[inputStyle]}
                                      >
                                        {COMPLETION_STAGE_OPTIONS.map((opt) => (
                                          <option key={opt.value} value={opt.value}>{opt.label}</option>
                                        ))}
                                      </select>
                                    </div>
                                  </div>
                                  <button type="submit" mix={[compactSecondaryButtonStyle]}>Add Item</button>
                                </form>
                              </div>
                            </details>
                          ) : null}
                        </div>
                      </article>
                    )
                  })}
                </div>
              )}

              {isDraftEditable ? (
                <details open={selectedSections.length === 0} mix={[disclosureStyle, disclosureTopMarginStyle]}>
                  <summary mix={[disclosureSummaryStyle]}>
                    <span mix={[disclosureSummaryLeftStyle]}>
                      <ChevronIcon />
                      <span>+ Add Section to {selectedTemplate.code}</span>
                    </span>
                  </summary>
                  <div mix={[disclosureBodyStyle]}>
                    <form
                      method="post"
                      action={routes.admin.checklistTemplates.sectionUpsert.href()}
                    >
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="checklist_template_code" value={selectedTemplate.code} />
                      {activeVersion ? <input type="hidden" name="template_version_id" value={activeVersion.id} /> : null}
                      <div mix={[formGridStyle]}>
                        <div>
                          <label htmlFor="sec-code" mix={[labelStyle]}>Section Code *</label>
                          <input
                            id="sec-code"
                            name="code"
                            type="text"
                            required
                            autoCorrect="off"
                            autoCapitalize="none"
                            spellCheck={false}
                            placeholder="HULL"
                            mix={[inputStyle]}
                          />
                        </div>
                        <div>
                          <label htmlFor="sec-num" mix={[labelStyle]}>Section No. *</label>
                          <input id="sec-num" name="section_number" type="text" required placeholder="1" mix={[inputStyle]} />
                        </div>
                        <div>
                          <label htmlFor="sec-title" mix={[labelStyle]}>Section Title *</label>
                          <input id="sec-title" name="title" type="text" required placeholder="Hull Structure & Holds" mix={[inputStyle]} />
                        </div>
                        <div>
                          <label htmlFor="sec-desc" mix={[labelStyle]}>Description</label>
                          <input id="sec-desc" name="description" type="text" mix={[inputStyle]} />
                        </div>
                        <div>
                          <label htmlFor="sec-default-stage" mix={[labelStyle]}>Default Completion Stage</label>
                          <select id="sec-default-stage" name="default_completion_stage" defaultValue="after_approval" mix={[inputStyle]}>
                            {COMPLETION_STAGE_OPTIONS.map((opt) => (
                              <option key={opt.value} value={opt.value}>{opt.label}</option>
                            ))}
                          </select>
                        </div>
                      </div>
                      <button type="submit" mix={[primaryLinkButtonStyle]}>Add Section</button>
                    </form>
                  </div>
                </details>
              ) : null}
            </section>
    )
  }
}
