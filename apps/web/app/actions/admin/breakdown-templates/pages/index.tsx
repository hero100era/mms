import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  BreakdownNodeKindRow,
  BreakdownTemplateNodeParticularRow,
  BreakdownTemplateNodeRow,
  BreakdownTemplateNodeSurveyItemRow,
  BreakdownTemplateRow,
  ClassNotationCatalogRow,
  SpaceTypeRow,
  EquipmentTypeRow,
  SurveyAuditCatalogRow,
  VesselTypeRow,
} from '@mms/pgrst-client'

import { AdminShell } from '../../components/admin-shell.tsx'
import { BreakdownTree, type BreakdownTreeItem } from '../../../public/breakdown-tree.tsx'
import { routes } from '../../../../routes.ts'
import {
  actionGroupStyle,
  alertBannerStyle,
  successBannerStyle,
  badgeToneStyles,
  countPillStyle,
  dataTableStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  monoTextStyle,
  panelCardStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../../theme.ts'

export interface BreakdownTemplatesAdminProps {
  csrf: string
  role: string
  templates: BreakdownTemplateRow[]
  selectedTemplate?: BreakdownTemplateRow
  selectedNodeId?: number
  addChildParentId?: number
  nodes: BreakdownTemplateNodeRow[]
  particulars: BreakdownTemplateNodeParticularRow[]
  surveyItems: BreakdownTemplateNodeSurveyItemRow[]
  nodeKinds: BreakdownNodeKindRow[]
  spaceTypes: SpaceTypeRow[]
  equipmentTypes?: EquipmentTypeRow[]
  vesselTypesMms: VesselTypeRow[]
  surveyCatalog: SurveyAuditCatalogRow[]
  notations: ClassNotationCatalogRow[]
  message?: string
  error?: string
}

const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(11rem, 1fr))',
  gap: '0.7rem',
  alignItems: 'end',
  marginBottom: '0.85rem',
})
const fieldStyle = css({ display: 'flex', flexDirection: 'column', gap: '0.25rem' })
const labelStyle = css({ fontSize: '0.8rem', fontWeight: 600, color: 'var(--muted)' })
const inputStyle = css({
  minBlockSize: '36px',
  padding: '0.4rem 0.6rem',
  border: '1px solid var(--line-strong)',
  borderRadius: '6px',
  fontSize: '0.88rem',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
})
const submitBtnStyle = css({
  minBlockSize: '36px',
  padding: '0.45rem 0.9rem',
  borderRadius: '6px',
  border: '1px solid transparent',
  backgroundColor: 'var(--ink)',
  color: 'var(--panel)',
  fontWeight: 600,
  fontSize: '0.85rem',
  cursor: 'pointer',
})
const dangerBtnStyle = css({
  minBlockSize: '32px',
  padding: '0.3rem 0.65rem',
  borderRadius: '6px',
  border: '1px solid var(--danger)',
  backgroundColor: 'transparent',
  color: 'var(--danger)',
  fontWeight: 600,
  fontSize: '0.8rem',
  cursor: 'pointer',
})
const secondaryBtnStyle = css({
  minBlockSize: '34px',
  padding: '0.35rem 0.75rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontWeight: 600,
  fontSize: '0.82rem',
  cursor: 'pointer',
})
const mutedTextStyle = css({ color: 'var(--muted)', fontSize: '0.88rem', margin: '0.35rem 0' })
const workspaceGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(18rem, 25rem) minmax(0, 1fr)',
  gap: '1rem',
  alignItems: 'start',
  '@media (max-width: 900px)': { gridTemplateColumns: '1fr' },
})
const subPanelStyle = css({
  border: '1px solid var(--line-strong)',
  borderRadius: '8px',
  padding: '0.85rem',
  backgroundColor: 'var(--panel)',
})
const detailsBlockStyle = css({ marginTop: '0.85rem' })
const summaryStyle = css({ cursor: 'pointer', fontWeight: 600, fontSize: '0.88rem' })
const stackedFormStyle = css({ marginTop: '0.65rem', display: 'flex', flexDirection: 'column', gap: '0.5rem' })


export function BreakdownTemplatesAdminPage(handle: Handle<BreakdownTemplatesAdminProps>) {
  return () => {
    let {
      csrf,
      templates,
      selectedTemplate,
      selectedNodeId,
      addChildParentId,
      nodes,
      particulars,
      surveyItems,
      nodeKinds,
      spaceTypes,
      equipmentTypes = [],
      vesselTypesMms,
      surveyCatalog,
      notations,
      message,
      error,
    } = handle.props

    let isDraft = selectedTemplate?.status === 'draft'
    let particularsByNode = new Map<number, BreakdownTemplateNodeParticularRow[]>()
    for (let p of particulars) {
      let arr = particularsByNode.get(p.template_node_id) ?? []
      arr.push(p)
      particularsByNode.set(p.template_node_id, arr)
    }
    let surveyItemsByNode = new Map<number, BreakdownTemplateNodeSurveyItemRow[]>()
    for (let si of surveyItems) {
      let arr = surveyItemsByNode.get(si.template_node_id) ?? []
      arr.push(si)
      surveyItemsByNode.set(si.template_node_id, arr)
    }

    return (
      <AdminShell
        title="Breakdown Templates | MMS Admin"
        role={handle.props.role}
        activeKey="breakdown-templates"
        breadcrumbs={[{ label: 'Breakdown Templates' }]}
      >

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>Ship Breakdown Templates</h1>
              <p mix={heroSubtitleStyle}>
                Author draft SFI-style vessel breakdown templates, define typed particulars and CMS/CHS survey items, and publish immutable versions for fleet instantiation.
              </p>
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

          {/* Create Draft Template */}
          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Create Draft Template</h2>
            </div>
            <form method="post" action={routes.admin.breakdownTemplates.templateCreate.href()} mix={formGridStyle}>
              <input type="hidden" name="_csrf" value={csrf} />
              <div mix={fieldStyle}>
                <label for="tpl_code" mix={labelStyle}>Template Code</label>
                <input id="tpl_code" name="code" required placeholder="e.g. BC-STD" mix={inputStyle} />
              </div>
              <div mix={fieldStyle}>
                <label for="tpl_version" mix={labelStyle}>Version</label>
                <input id="tpl_version" name="version" required value="1.0" mix={inputStyle} />
              </div>
              <div mix={fieldStyle}>
                <label for="tpl_name" mix={labelStyle}>Name</label>
                <input id="tpl_name" name="name" required placeholder="Bulk Carrier Standard" mix={inputStyle} />
              </div>
              <div mix={fieldStyle}>
                <label for="tpl_vt" mix={labelStyle}>Vessel Types (comma-sep)</label>
                <input id="tpl_vt" name="vessel_type_codes" placeholder="BC, OT" list="vt-list" mix={inputStyle} />
                <datalist id="vt-list">
                  {vesselTypesMms.map((vt) => (
                    <option key={vt.code} value={vt.code}>{vt.name}</option>
                  ))}
                </datalist>
              </div>
              <div mix={fieldStyle}>
                <label for="tpl_clone" mix={labelStyle}>Clone From (optional)</label>
                <select id="tpl_clone" name="clone_from_template_id" mix={inputStyle}>
                  <option value="">— Blank draft —</option>
                  {templates.map((t) => (
                    <option key={t.id} value={String(t.id)}>
                      {t.code} v{t.version} ({t.status})
                    </option>
                  ))}
                </select>
              </div>
              <div mix={fieldStyle}>
                <label for="tpl_desc" mix={labelStyle}>Description</label>
                <input id="tpl_desc" name="description" placeholder="Optional notes" mix={inputStyle} />
              </div>
              <button type="submit" mix={submitBtnStyle}>Create Draft</button>
            </form>
          </section>

          {/* Templates List */}
          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                Templates <span mix={countPillStyle}>{templates.length}</span>
              </h2>
            </div>
            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th mix={tableThStyle}>Code &amp; Version</th>
                    <th mix={tableThStyle}>Name</th>
                    <th mix={tableThStyle}>Vessel Types</th>
                    <th mix={tableThStyle}>Status</th>
                    <th mix={tableThStyle}>Nodes</th>
                    <th mix={tableThStyle}>Ships Using</th>
                    <th mix={tableThStyle}>Actions</th>
                  </tr>
                </thead>
                <tbody>
                  {templates.map((t) => {
                    let badge =
                      t.status === 'published'
                        ? badgeToneStyles.success
                        : t.status === 'retired'
                          ? badgeToneStyles.neutral
                          : badgeToneStyles.warn
                    return (
                      <tr key={t.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>
                          <a href={`${routes.admin.breakdownTemplates.index.href()}?template=${t.id}`} mix={monoTextStyle}>
                            {t.code} v{t.version}
                          </a>
                        </td>
                        <td mix={tableTdStyle}>{t.name}</td>
                        <td mix={tableTdStyle}>
                          {t.vessel_type_codes.length > 0 ? t.vessel_type_codes.join(', ') : 'All'}
                        </td>
                        <td mix={tableTdStyle}>
                          <span mix={badge}>{t.status}</span>
                        </td>
                        <td mix={tableTdStyle}>{t.node_count}</td>
                        <td mix={tableTdStyle}>{t.in_use_ship_count}</td>
                        <td mix={tableTdStyle}>
                          <div mix={actionGroupStyle}>
                            <a href={`${routes.admin.breakdownTemplates.index.href()}?template=${t.id}`} mix={secondaryBtnStyle}>
                              {t.status === 'draft' ? 'Edit' : 'Inspect'}
                            </a>
                            {t.status === 'draft' ? (
                              <form method="post" action={routes.admin.breakdownTemplates.templatePublish.href()}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="template_id" value={String(t.id)} />
                                <input type="hidden" name="expected_row_version" value={String(t.row_version)} />
                                <button type="submit" mix={submitBtnStyle}>Publish</button>
                              </form>
                            ) : null}
                            {t.status === 'published' ? (
                              <form method="post" action={routes.admin.breakdownTemplates.templateRetire.href()}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="template_id" value={String(t.id)} />
                                <input type="hidden" name="expected_row_version" value={String(t.row_version)} />
                                <button type="submit" mix={secondaryBtnStyle}>Retire</button>
                              </form>
                            ) : null}
                            {t.can_delete ? (
                              <form method="post" action={routes.admin.breakdownTemplates.templateDelete.href()}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="template_id" value={String(t.id)} />
                                <button type="submit" mix={dangerBtnStyle}>Delete</button>
                              </form>
                            ) : null}
                          </div>
                        </td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          </section>

          {/* Selected Template Editor / Inspector */}
          {selectedTemplate ? (() => {
            let tplHref = `${routes.admin.breakdownTemplates.index.href()}?template=${selectedTemplate.id}`
            let selectedNode =
              (selectedNodeId ? nodes.find((n) => n.id === selectedNodeId) : undefined) ?? nodes[0]
            let notationById = new Map(notations.map((cn) => [cn.id, cn.notation_code]))
            let treeItems: BreakdownTreeItem[] = nodes.map((n) => {
              let badges: NonNullable<BreakdownTreeItem['badges']> = []
              if (n.is_instantiable) {
                badges.push({ label: `×${n.default_quantity}`, tone: 'info', title: n.instance_code_pattern || `${n.code}-{n}` })
              }
              if (!n.is_mandatory) {
                badges.push({ label: 'opt', tone: 'neutral', title: 'Optional node' })
              }
              if (n.class_notation_id && notationById.has(n.class_notation_id)) {
                badges.push({ label: notationById.get(n.class_notation_id)!, tone: 'success', title: 'Notation-gated' })
              }
              return {
                id: String(n.id),
                parentId: n.parent_node_id ? String(n.parent_node_id) : null,
                code: n.code,
                name: n.name,
                kind: n.node_kind,
                kindLabel: n.node_kind_label,
                href: `${tplHref}&node=${n.id}`,
                addChildHref: isDraft ? `${tplHref}&node=${n.id}&add_child_of=${n.id}` : undefined,
                sortOrder: n.sort_order,
                badges,
              }
            })
            let selParts = selectedNode ? (particularsByNode.get(selectedNode.id) ?? []) : []
            let selSis = selectedNode ? (surveyItemsByNode.get(selectedNode.id) ?? []) : []

            return (
              <section mix={panelCardStyle}>
                <div mix={sectionHeaderRowStyle}>
                  <h2 mix={sectionTitleStyle}>
                    <span mix={monoTextStyle}>{selectedTemplate.code} v{selectedTemplate.version}</span> &mdash; {selectedTemplate.name}{' '}
                    <span mix={selectedTemplate.status === 'published' ? badgeToneStyles.success : badgeToneStyles.warn}>
                      {selectedTemplate.status}
                    </span>
                  </h2>
                </div>

                {!isDraft ? (
                  <p mix={mutedTextStyle}>
                    This template is {selectedTemplate.status} and immutable. Clone it into a new draft version above to make structural changes.
                  </p>
                ) : null}

                <div mix={workspaceGridStyle}>
                  {/* Left Pane: Collapsible Template Tree */}
                  <div mix={subPanelStyle}>
                    <div mix={sectionHeaderRowStyle}>
                      <h3 mix={sectionTitleStyle}>
                        Template Tree <span mix={countPillStyle}>{nodes.length}</span>
                      </h3>
                    </div>

                    <BreakdownTree
                      storageKey={`tpl-${selectedTemplate.id}`}
                      selectedId={selectedNode ? String(selectedNode.id) : null}
                      ariaLabel={`${selectedTemplate.code} template node hierarchy`}
                      emptyMessage="No nodes in this template yet."
                      items={treeItems}
                    />

                    {isDraft ? (
                      <details mix={detailsBlockStyle} open={Boolean(addChildParentId) || nodes.length === 0}>
                        <summary mix={summaryStyle}>+ Add Template Node</summary>
                        <form method="post" action={routes.admin.breakdownTemplates.nodeUpsert.href()} mix={stackedFormStyle}>
                          <input type="hidden" name="_csrf" value={csrf} />
                          <input type="hidden" name="template_id" value={String(selectedTemplate.id)} />
                          <label for="n_parent" mix={labelStyle}>Parent Node</label>
                          <select id="n_parent" name="parent_node_id" mix={inputStyle}>
                            <option value="">— Root Group —</option>
                            {nodes.map((n) => (
                              <option key={n.id} value={String(n.id)} selected={addChildParentId === n.id}>
                                {'— '.repeat(n.level)}{n.code} {n.name}
                              </option>
                            ))}
                          </select>
                          <label for="n_code" mix={labelStyle}>Code</label>
                          <input id="n_code" name="code" required placeholder="e.g. ME, CH, WBT" mix={inputStyle} />
                          <label for="n_name" mix={labelStyle}>Name</label>
                          <input id="n_name" name="name" required placeholder="Main Propulsion Engine" mix={inputStyle} />
                          <label for="n_kind" mix={labelStyle}>Node Kind</label>
                          <select id="n_kind" name="node_kind" mix={inputStyle}>
                            {nodeKinds.map((nk) => (
                              <option key={nk.code} value={nk.code}>{nk.label}</option>
                            ))}
                          </select>
                          <label for="n_space" mix={labelStyle}>Space Type</label>
                          <select id="n_space" name="space_type" mix={inputStyle}>
                            <option value="">— None —</option>
                            {spaceTypes.map((st) => (
                              <option key={st.code} value={st.code}>{st.label}</option>
                            ))}
                          </select>
                          <label for="n_equip" mix={labelStyle}>Equipment Type</label>
                          <select id="n_equip" name="equipment_type" mix={inputStyle}>
                            <option value="">— None —</option>
                            {equipmentTypes.map((et) => (
                              <option key={et.code} value={et.code}>{et.label}</option>
                            ))}
                          </select>
                          <label for="n_pattern" mix={labelStyle}>Instance Pattern</label>
                          <input id="n_pattern" name="instance_code_pattern" placeholder="CH-{n}" mix={inputStyle} />
                          <label for="n_qty" mix={labelStyle}>Default Qty</label>
                          <input id="n_qty" name="default_quantity" type="number" min="1" max="50" value="1" mix={inputStyle} />
                          <label for="n_inst" mix={labelStyle}>Instantiable?</label>
                          <select id="n_inst" name="is_instantiable" mix={inputStyle}>
                            <option value="false">No (single)</option>
                            <option value="true">Yes (expandable)</option>
                          </select>
                          <label for="n_not" mix={labelStyle}>Class Notation (opt.)</label>
                          <select id="n_not" name="class_notation_id" mix={inputStyle}>
                            <option value="">— None —</option>
                            {notations.map((cn) => (
                              <option key={cn.id} value={String(cn.id)}>{cn.notation_code}</option>
                            ))}
                          </select>
                          <button type="submit" mix={submitBtnStyle}>Add Node</button>
                        </form>
                      </details>
                    ) : null}
                  </div>

                  {/* Right Pane: Selected Template Node Inspector */}
                  <div mix={subPanelStyle}>
                    {!selectedNode ? (
                      <p mix={mutedTextStyle}>Select a node in the template tree to inspect or configure its particulars and CMS/CHS survey items.</p>
                    ) : (
                      <>
                        <div mix={sectionHeaderRowStyle}>
                          <div>
                            <h3 mix={sectionTitleStyle}>
                              <span mix={monoTextStyle}>{selectedNode.code}</span> &mdash; {selectedNode.name}
                            </h3>
                            <p mix={mutedTextStyle}>
                              {selectedNode.node_kind_label}
                              {selectedNode.space_type_label ? ` · ${selectedNode.space_type_label}` : ''}
                              {selectedNode.equipment_type_label ? ` · ${selectedNode.equipment_type_label}` : ''}
                              {selectedNode.is_instantiable
                                ? ` · Expandable ×${selectedNode.default_quantity} (${selectedNode.instance_code_pattern || `${selectedNode.code}-{n}`})`
                                : ' · Single instance'}
                              {selectedNode.is_mandatory ? ' · Mandatory' : ' · Optional'}
                            </p>
                          </div>
                          {isDraft ? (
                            <form method="post" action={routes.admin.breakdownTemplates.nodeDelete.href()}>
                              <input type="hidden" name="_csrf" value={csrf} />
                              <input type="hidden" name="template_id" value={String(selectedTemplate.id)} />
                              <input type="hidden" name="template_node_id" value={String(selectedNode.id)} />
                              <button type="submit" mix={dangerBtnStyle}>Delete Node</button>
                            </form>
                          ) : null}
                        </div>

                        {isDraft ? (
                          <details mix={detailsBlockStyle}>
                            <summary mix={summaryStyle}>Edit Node</summary>
                            <form method="post" action={routes.admin.breakdownTemplates.nodeUpsert.href()} mix={stackedFormStyle}>
                              <input type="hidden" name="_csrf" value={csrf} />
                              <input type="hidden" name="template_id" value={String(selectedTemplate.id)} />
                              <input type="hidden" name="node_id" value={String(selectedNode.id)} />
                              <input type="hidden" name="parent_node_id" value={selectedNode.parent_node_id != null ? String(selectedNode.parent_node_id) : ''} />
                              <input type="hidden" name="sort_order" value={String(selectedNode.sort_order)} />
                              <input type="hidden" name="is_mandatory" value={selectedNode.is_mandatory ? 'true' : 'false'} />
                              <input type="hidden" name="is_leaf" value={selectedNode.is_leaf ? 'true' : 'false'} />
                              <label for="en_code" mix={labelStyle}>Code</label>
                              <input id="en_code" name="code" required value={selectedNode.code} mix={inputStyle} />
                              <label for="en_name" mix={labelStyle}>Name</label>
                              <input id="en_name" name="name" required value={selectedNode.name} mix={inputStyle} />
                              <label for="en_kind" mix={labelStyle}>Node Kind</label>
                              <select id="en_kind" name="node_kind" mix={inputStyle}>
                                {nodeKinds.map((nk) => (
                                  <option key={nk.code} value={nk.code} selected={selectedNode.node_kind === nk.code}>{nk.label}</option>
                                ))}
                              </select>
                              <label for="en_space" mix={labelStyle}>Space Type</label>
                              <select id="en_space" name="space_type" mix={inputStyle}>
                                <option value="">— None —</option>
                                {spaceTypes.map((st) => (
                                  <option key={st.code} value={st.code} selected={selectedNode.space_type === st.code}>{st.label}</option>
                                ))}
                              </select>
                              <label for="en_equip" mix={labelStyle}>Equipment Type</label>
                              <select id="en_equip" name="equipment_type" mix={inputStyle}>
                                <option value="">— None —</option>
                                {equipmentTypes.map((et) => (
                                  <option key={et.code} value={et.code} selected={selectedNode.equipment_type === et.code}>{et.label}</option>
                                ))}
                              </select>
                              <label for="en_pattern" mix={labelStyle}>Instance Pattern</label>
                              <input id="en_pattern" name="instance_code_pattern" value={selectedNode.instance_code_pattern ?? ''} mix={inputStyle} />
                              <label for="en_qty" mix={labelStyle}>Default Qty</label>
                              <input id="en_qty" name="default_quantity" type="number" min="1" max="50" value={String(selectedNode.default_quantity)} mix={inputStyle} />
                              <label for="en_inst" mix={labelStyle}>Instantiable?</label>
                              <select id="en_inst" name="is_instantiable" mix={inputStyle}>
                                <option value="false" selected={!selectedNode.is_instantiable}>No (single)</option>
                                <option value="true" selected={selectedNode.is_instantiable}>Yes (expandable)</option>
                              </select>
                              <label for="en_not" mix={labelStyle}>Class Notation (opt.)</label>
                              <select id="en_not" name="class_notation_id" mix={inputStyle}>
                                <option value="">— None —</option>
                                {notations.map((cn) => (
                                  <option key={cn.id} value={String(cn.id)} selected={selectedNode.class_notation_id === cn.id}>{cn.notation_code}</option>
                                ))}
                              </select>
                              <button type="submit" mix={submitBtnStyle}>Save Node Changes</button>
                            </form>
                          </details>
                        ) : null}

                        {/* Node Particulars */}
                        <h4>Particulars ({selParts.length})</h4>
                        {selParts.length === 0 ? (
                          <p mix={mutedTextStyle}>No particulars defined on this template node.</p>
                        ) : (
                          <div mix={tableRegionStyle}>
                            <table mix={dataTableStyle}>
                              <thead mix={tableHeadStyle}>
                                <tr>
                                  <th mix={tableThStyle}>Key</th>
                                  <th mix={tableThStyle}>Title</th>
                                  <th mix={tableThStyle}>Type</th>
                                  <th mix={tableThStyle}>Unit</th>
                                  <th mix={tableThStyle}>Visibility</th>
                                  {isDraft ? <th mix={tableThStyle}>Actions</th> : null}
                                </tr>
                              </thead>
                              <tbody>
                                {selParts.map((p) => (
                                  <tr key={p.id} mix={tableTrStyle}>
                                    <td mix={tableTdBoldStyle}><span mix={monoTextStyle}>{p.attr_key}</span></td>
                                    <td mix={tableTdStyle}>{p.attr_title}</td>
                                    <td mix={tableTdStyle}>{p.data_type}</td>
                                    <td mix={tableTdStyle}>{p.unit ?? '—'}</td>
                                    <td mix={tableTdStyle}>{p.is_internal ? 'Staff only' : 'Owner + Staff'}</td>
                                    {isDraft ? (
                                      <td mix={tableTdStyle}>
                                        <form method="post" action={routes.admin.breakdownTemplates.particularDelete.href()}>
                                          <input type="hidden" name="_csrf" value={csrf} />
                                          <input type="hidden" name="template_id" value={String(selectedTemplate.id)} />
                                          <input type="hidden" name="particular_id" value={String(p.id)} />
                                          <button type="submit" mix={dangerBtnStyle}>Remove</button>
                                        </form>
                                      </td>
                                    ) : null}
                                  </tr>
                                ))}
                              </tbody>
                            </table>
                          </div>
                        )}

                        {isDraft ? (
                          <form method="post" action={routes.admin.breakdownTemplates.particularUpsert.href()} mix={formGridStyle}>
                            <input type="hidden" name="_csrf" value={csrf} />
                            <input type="hidden" name="template_id" value={String(selectedTemplate.id)} />
                            <input type="hidden" name="template_node_id" value={String(selectedNode.id)} />
                            <div mix={fieldStyle}>
                              <label for="p_key" mix={labelStyle}>Attribute Key</label>
                              <input id="p_key" name="attr_key" required placeholder="mcr_kw" mix={inputStyle} />
                            </div>
                            <div mix={fieldStyle}>
                              <label for="p_title" mix={labelStyle}>Title</label>
                              <input id="p_title" name="attr_title" required placeholder="MCR Output" mix={inputStyle} />
                            </div>
                            <div mix={fieldStyle}>
                              <label for="p_type" mix={labelStyle}>Data Type</label>
                              <select id="p_type" name="data_type" mix={inputStyle}>
                                <option value="text">text</option>
                                <option value="integer">integer</option>
                                <option value="decimal">decimal</option>
                                <option value="boolean">boolean</option>
                                <option value="date">date</option>
                                <option value="selection">selection</option>
                              </select>
                            </div>
                            <div mix={fieldStyle}>
                              <label for="p_unit" mix={labelStyle}>Unit</label>
                              <input id="p_unit" name="unit" placeholder="kW, m3" mix={inputStyle} />
                            </div>
                            <div mix={fieldStyle}>
                              <label for="p_int" mix={labelStyle}>Internal Only?</label>
                              <select id="p_int" name="is_internal" mix={inputStyle}>
                                <option value="false">No (visible to owners)</option>
                                <option value="true">Yes (staff only)</option>
                              </select>
                            </div>
                            <button type="submit" mix={submitBtnStyle}>Add Particular</button>
                          </form>
                        ) : null}

                        {/* Node CMS/CHS Survey Items */}
                        <h4>CMS / CHS Survey Items ({selSis.length})</h4>
                        {selSis.length === 0 ? (
                          <p mix={mutedTextStyle}>No survey items linked to this template node.</p>
                        ) : (
                          <div mix={tableRegionStyle}>
                            <table mix={dataTableStyle}>
                              <thead mix={tableHeadStyle}>
                                <tr>
                                  <th mix={tableThStyle}>Scheme</th>
                                  <th mix={tableThStyle}>Survey Code</th>
                                  <th mix={tableThStyle}>Interval</th>
                                  {isDraft ? <th mix={tableThStyle}>Actions</th> : null}
                                </tr>
                              </thead>
                              <tbody>
                                {selSis.map((si) => (
                                  <tr key={si.id} mix={tableTrStyle}>
                                    <td mix={tableTdBoldStyle}>{si.scheme}</td>
                                    <td mix={tableTdStyle}><span mix={monoTextStyle}>{si.survey_catalog_code}</span> &mdash; {si.survey_catalog_name}</td>
                                    <td mix={tableTdStyle}>{si.interval_months} months</td>
                                    {isDraft ? (
                                      <td mix={tableTdStyle}>
                                        <form method="post" action={routes.admin.breakdownTemplates.surveyItemDelete.href()}>
                                          <input type="hidden" name="_csrf" value={csrf} />
                                          <input type="hidden" name="template_id" value={String(selectedTemplate.id)} />
                                          <input type="hidden" name="survey_item_id" value={String(si.id)} />
                                          <button type="submit" mix={dangerBtnStyle}>Remove</button>
                                        </form>
                                      </td>
                                    ) : null}
                                  </tr>
                                ))}
                              </tbody>
                            </table>
                          </div>
                        )}

                        {isDraft ? (
                          <form method="post" action={routes.admin.breakdownTemplates.surveyItemUpsert.href()} mix={formGridStyle}>
                            <input type="hidden" name="_csrf" value={csrf} />
                            <input type="hidden" name="template_id" value={String(selectedTemplate.id)} />
                            <input type="hidden" name="template_node_id" value={String(selectedNode.id)} />
                            <div mix={fieldStyle}>
                              <label for="si_cat" mix={labelStyle}>Survey Catalog</label>
                              <select id="si_cat" name="survey_catalog_id" required mix={inputStyle}>
                                {surveyCatalog.map((c) => (
                                  <option key={c.id} value={String(c.id)}>{c.code} &mdash; {c.name}</option>
                                ))}
                              </select>
                            </div>
                            <div mix={fieldStyle}>
                              <label for="si_scheme" mix={labelStyle}>Scheme</label>
                              <select id="si_scheme" name="scheme" mix={inputStyle}>
                                <option value="CMS">CMS</option>
                                <option value="CHS">CHS</option>
                                <option value="PERIODIC">PERIODIC</option>
                              </select>
                            </div>
                            <div mix={fieldStyle}>
                              <label for="si_int" mix={labelStyle}>Interval (months)</label>
                              <input id="si_int" name="interval_months" type="number" min="1" max="120" value="60" mix={inputStyle} />
                            </div>
                            <button type="submit" mix={submitBtnStyle}>Link Survey Item</button>
                          </form>
                        ) : null}
                      </>
                    )}
                  </div>
                </div>
              </section>
            )
          })() : null}
        </AdminShell>
    )
  }
}
