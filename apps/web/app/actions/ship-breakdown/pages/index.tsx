import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { Document } from '../../document.tsx'
import { BreakdownTree, type BreakdownTreeItem } from '../../public/breakdown-tree.tsx'
import { routes } from '../../../routes.ts'
import {
  actionGroupStyle,
  alertBannerStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  countPillStyle,
  dataTableStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  monoTextStyle,
  pageShellStyle,
  panelCardStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'
import type { ShipBreakdownPageProps } from '../types.ts'

const workspaceGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(18rem, 24rem) minmax(0, 1fr)',
  gap: '1rem',
  alignItems: 'start',
  '@media (max-width: 900px)': {
    gridTemplateColumns: '1fr',
  },
})
const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(11rem, 1fr))',
  gap: '0.65rem',
  alignItems: 'end',
  marginBottom: '0.75rem',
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
const btnStyle = css({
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
const secondaryBtnStyle = css({
  minBlockSize: '34px',
  padding: '0.35rem 0.75rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontWeight: 600,
  fontSize: '0.82rem',
  textDecoration: 'none',
  cursor: 'pointer',
})
const dangerBtnStyle = css({
  minBlockSize: '34px',
  padding: '0.35rem 0.75rem',
  borderRadius: '6px',
  border: '1px solid var(--danger)',
  backgroundColor: 'transparent',
  color: 'var(--danger)',
  fontWeight: 600,
  fontSize: '0.82rem',
  cursor: 'pointer',
})
const detailsBlockStyle = css({ marginTop: '1rem' })
const summaryStyle = css({ cursor: 'pointer', fontWeight: 600 })
const dangerSummaryStyle = css({ cursor: 'pointer', fontWeight: 600, color: 'var(--danger)' })
const addNodeFormStyle = css({ marginTop: '0.75rem', display: 'flex', flexDirection: 'column', gap: '0.5rem' })
const formGridSpacedStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(11rem, 1fr))',
  gap: '0.65rem',
  alignItems: 'end',
  marginTop: '0.75rem',
  marginBottom: '0.75rem',
})
const lifecycleStackStyle = css({ marginTop: '1.25rem', display: 'flex', flexDirection: 'column', gap: '0.75rem' })
const upgradeLabelStyle = css({ display: 'block', marginBottom: '0.25rem' })
const upgradeBtnStyle = css({
  minBlockSize: '36px',
  padding: '0.45rem 0.9rem',
  borderRadius: '6px',
  border: '1px solid transparent',
  backgroundColor: 'var(--ink)',
  color: 'var(--panel)',
  fontWeight: 600,
  fontSize: '0.85rem',
  cursor: 'pointer',
  marginTop: '0.5rem',
})
const treeListStyle = css({ listStyle: 'none', margin: 0, padding: 0, display: 'flex', flexDirection: 'column', gap: '0.25rem' })
const treeLinkStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
  padding: '0.4rem 0.6rem',
  borderRadius: '6px',
  textDecoration: 'none',
  color: 'var(--ink)',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  fontSize: '0.88rem',
})
const treeLinkActiveStyle = css({
  borderColor: 'var(--accent)',
  backgroundColor: 'var(--panel)',
  fontWeight: 700,
})
const mutedStyle = css({ color: 'var(--muted)', fontSize: '0.88rem', margin: '0.25rem 0' })

export function ShipBreakdownPage(handle: Handle<ShipBreakdownPageProps>) {
  return () => {
    let {
      csrf,
      ship,
      breakdown,
      canInstantiate,
      canEdit,
      canRemove,
      canRecordCondition,
      publishedTemplates,
      sisterShips,
      allNodes,
      selectedNodeDetail,
      searchQuery,
      searchResults,
      includeRemoved,
      addChildParentId,
      dueItems,
      espAdvisories,
      recentEvents,
      upgradeDiff,
      nodeKinds,
      spaceTypes,
      equipmentTypes = [],
      changeReasons,
      message,
      error,
    } = handle.props

    let baseHref = routes.shipBreakdown.index.href({ id: ship.id })
    let visibleNodes = allNodes.filter((n) => includeRemoved || n.status === 'active')

    return (
      <Document title={`${ship.name} | Technical Breakdown`}>
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.ships.index.href()}>Fleet Vessels</a>
            <span aria-hidden="true">/</span>
            <a href={routes.ships.detail.href({ id: ship.id })}>{ship.name}</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">Technical Breakdown</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>{ship.name} &mdash; Technical Breakdown</h1>
              <p mix={heroSubtitleStyle}>
                IMO {ship.imo_number} &middot; {ship.type_mms_name ?? ship.type_mms}
                {breakdown
                  ? ` · Template ${breakdown.template_code ?? 'Custom'} ${breakdown.template_version ? `v${breakdown.template_version}` : ''}`
                  : ' · Not yet instantiated'}
              </p>
            </div>
            <div mix={actionGroupStyle}>
              <a href={routes.ships.detail.href({ id: ship.id })} mix={secondaryBtnStyle}>
                Back to Vessel Particulars
              </a>
            </div>
          </header>

          {message ? (
            <div role="status" mix={alertBannerStyle}>
              {message}
            </div>
          ) : null}
          {error ? (
            <div role="alert" mix={alertBannerStyle}>
              {error}
            </div>
          ) : null}

          {espAdvisories.length > 0 ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>
                  ESP / Ballast Tank Advisories <span mix={countPillStyle}>{espAdvisories.length}</span>
                </h2>
              </div>
              <ul>
                {espAdvisories.map((adv) => (
                  <li key={adv.nodeId}>
                    <a href={`${baseHref}?node=${adv.nodeId}`}>{adv.code} &mdash; {adv.name}</a>: {adv.message} (assessed {adv.assessedDate})
                  </li>
                ))}
              </ul>
            </section>
          ) : null}

          {/* Empty state: Instantiate from published template or Clone from sister ship */}
          {!breakdown ? (
            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>Initialize Vessel Breakdown Structure</h2>
              </div>
              {!canInstantiate ? (
                <p mix={mutedStyle}>No breakdown structure has been instantiated for this vessel yet.</p>
              ) : (
                <>
                  <h3>Instantiate from Published Template</h3>
                  <form method="post" action={routes.shipBreakdown.instantiate.href({ id: ship.id })} mix={formGridStyle}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <div mix={fieldStyle}>
                      <label for="inst_tpl" mix={labelStyle}>Published Template</label>
                      <select id="inst_tpl" name="template_id" required mix={inputStyle}>
                        {publishedTemplates.map((t) => (
                          <option key={t.id} value={String(t.id)}>
                            {t.code} v{t.version} &mdash; {t.name}
                          </option>
                        ))}
                      </select>
                    </div>
                    <div mix={fieldStyle}>
                      <label for="inst_qty" mix={labelStyle}>Quantities JSON (opt., e.g. {"{\"CH\":7,\"DG\":3}"})</label>
                      <input id="inst_qty" name="quantities_json" placeholder='{"CH":5,"WBT":4,"DG":3}' mix={inputStyle} />
                    </div>
                    <div mix={fieldStyle}>
                      <label for="inst_reason" mix={labelStyle}>Notes</label>
                      <input id="inst_reason" name="reason" placeholder="Initial vessel setup" mix={inputStyle} />
                    </div>
                    <button type="submit" mix={btnStyle}>Instantiate Breakdown</button>
                  </form>

                  {sisterShips.length > 0 ? (
                    <>
                      <h3>Or Clone from Sister Vessel</h3>
                      <form method="post" action={routes.shipBreakdown.clone.href({ id: ship.id })} mix={formGridStyle}>
                        <input type="hidden" name="_csrf" value={csrf} />
                        <div mix={fieldStyle}>
                          <label for="clone_src" mix={labelStyle}>Source Sister Vessel</label>
                          <select id="clone_src" name="source_ship_id" required mix={inputStyle}>
                            {sisterShips.map((s) => (
                              <option key={s.id} value={s.id}>
                                {s.name} (IMO {s.imo_number})
                              </option>
                            ))}
                          </select>
                        </div>
                        <div mix={fieldStyle}>
                          <label for="clone_reason" mix={labelStyle}>Notes</label>
                          <input id="clone_reason" name="reason" placeholder="Sister-ship clone" mix={inputStyle} />
                        </div>
                        <button type="submit" mix={secondaryBtnStyle}>Clone Sister Breakdown</button>
                      </form>
                    </>
                  ) : null}
                </>
              )}
            </section>
          ) : (
            <>
              {/* Search & Filter Bar */}
              <section mix={panelCardStyle}>
                <form method="get" action={baseHref} mix={formGridStyle}>
                  <div mix={fieldStyle}>
                    <label for="bd_q" mix={labelStyle}>Search Nodes or Particulars</label>
                    <input id="bd_q" name="q" value={searchQuery} placeholder="e.g. Main Engine, WBT-01, maker..." mix={inputStyle} />
                  </div>
                  <div mix={fieldStyle}>
                    <label for="bd_rem" mix={labelStyle}>Show Removed Nodes</label>
                    <select id="bd_rem" name="include_removed" mix={inputStyle}>
                      <option value="false" selected={!includeRemoved}>Active only</option>
                      <option value="true" selected={includeRemoved}>Include removed</option>
                    </select>
                  </div>
                  <button type="submit" mix={btnStyle}>Filter</button>
                  {searchQuery ? (
                    <a href={baseHref} mix={secondaryBtnStyle}>Clear</a>
                  ) : null}
                </form>

                {searchResults ? (
                  <div>
                    <p mix={mutedStyle}>Search matches ({searchResults.length}):</p>
                    <ul mix={treeListStyle}>
                      {searchResults.map((hit) => (
                        <li key={hit.id}>
                          <a href={`${baseHref}?node=${hit.id}${includeRemoved ? '&include_removed=true' : ''}`} mix={treeLinkStyle}>
                            <span>
                              <span mix={monoTextStyle}>{hit.code}</span> &mdash; {hit.name}{' '}
                              <span mix={mutedStyle}>({hit.path})</span>
                            </span>
                            <span mix={hit.status === 'active' ? badgeToneStyles.success : badgeToneStyles.neutral}>
                              {hit.status}
                            </span>
                          </a>
                        </li>
                      ))}
                    </ul>
                  </div>
                ) : null}
              </section>

              {/* Two-column Tree + Node Detail Workspace */}
              <div mix={workspaceGridStyle}>
                {/* Left: Hierarchy Tree */}
                <section mix={panelCardStyle}>
                  <div mix={sectionHeaderRowStyle}>
                    <h2 mix={sectionTitleStyle}>
                      Structure <span mix={countPillStyle}>{visibleNodes.length}</span>
                    </h2>
                  </div>
                  <BreakdownTree
                    storageKey={`ship-${ship.id}`}
                    selectedId={selectedNodeDetail?.node.id ?? null}
                    ariaLabel={`${ship.name} technical breakdown tree`}
                    lazyChildrenUrl={`${routes.shipBreakdown.tree.href({ id: ship.id })}?include_removed=${includeRemoved ? 'true' : 'false'}`}
                    items={visibleNodes.map((n): BreakdownTreeItem => {
                      let badges: NonNullable<BreakdownTreeItem['badges']> = []
                      if (n.status === 'removed') {
                        badges.push({ label: 'removed', tone: 'warn' })
                      }
                      if (espAdvisories.some((a) => a.nodeId === n.id)) {
                        badges.push({ label: 'ESP', tone: 'danger', title: 'ESP annual examination advisory' })
                      }
                      let dueCount = dueItems.filter((di) => di.ship_breakdown_node_id === n.id).length
                      if (dueCount > 0) {
                        badges.push({ label: `${dueCount} due`, tone: 'info', title: 'CMS/CHS survey item due' })
                      }
                      return {
                        id: n.id,
                        parentId: n.parent_node_id,
                        code: n.code,
                        name: n.name,
                        kind: n.node_kind,
                        kindLabel: nodeKinds.find((nk) => nk.code === n.node_kind)?.label ?? n.node_kind,
                        status: n.status,
                        href: `${baseHref}?node=${n.id}${includeRemoved ? '&include_removed=true' : ''}`,
                        addChildHref:
                          canEdit && n.status === 'active'
                            ? `${baseHref}?node=${n.id}&add_child_of=${n.id}${includeRemoved ? '&include_removed=true' : ''}`
                            : undefined,
                        sortOrder: n.sort_order,
                        badges,
                      }
                    })}
                  />

                  {canEdit ? (
                    <details mix={detailsBlockStyle} open={Boolean(addChildParentId)}>
                      <summary mix={summaryStyle}>+ Add Breakdown Node</summary>
                      <form method="post" action={routes.shipBreakdown.nodeAdd.href({ id: ship.id })} mix={addNodeFormStyle}>
                        <input type="hidden" name="_csrf" value={csrf} />
                        <label mix={labelStyle}>Parent Node</label>
                        <select name="parent_node_id" mix={inputStyle}>
                          <option value="">— Root —</option>
                          {allNodes.filter((n) => n.status === 'active').map((n) => (
                            <option key={n.id} value={n.id} selected={addChildParentId === n.id}>
                              {'— '.repeat(n.depth)}{n.code} {n.name}
                            </option>
                          ))}
                        </select>
                        <label mix={labelStyle}>Code</label>
                        <input name="code" required placeholder="e.g. BWTS-01" mix={inputStyle} />
                        <label mix={labelStyle}>Name</label>
                        <input name="name" required placeholder="Ballast Water Treatment System" mix={inputStyle} />
                        <label mix={labelStyle}>Node Kind</label>
                        <select name="node_kind" mix={inputStyle}>
                          {nodeKinds.map((nk) => (
                            <option key={nk.code} value={nk.code}>{nk.label}</option>
                          ))}
                        </select>
                        <label mix={labelStyle}>Space Type (optional)</label>
                        <select name="space_type" mix={inputStyle}>
                          <option value="">— None —</option>
                          {spaceTypes.map((st) => (
                            <option key={st.code} value={st.code}>{st.label}</option>
                          ))}
                        </select>
                        <label mix={labelStyle}>Equipment Type (optional)</label>
                        <select name="equipment_type" mix={inputStyle}>
                          <option value="">— None —</option>
                          {equipmentTypes.map((et) => (
                            <option key={et.code} value={et.code}>{et.label}</option>
                          ))}
                        </select>
                        <label mix={labelStyle}>Change Reason</label>
                        <select name="reason_code" mix={inputStyle}>
                          {changeReasons.map((r) => (
                            <option key={r.code} value={r.code} selected={r.code === 'retrofit_addition'}>{r.label}</option>
                          ))}
                        </select>
                        <label mix={labelStyle}>Summary</label>
                        <input name="public_summary" placeholder="Fitted during drydock" mix={inputStyle} />
                        <button type="submit" mix={btnStyle}>Add Node</button>
                      </form>
                    </details>
                  ) : null}
                </section>

                {/* Right: Selected Node Detail */}
                <section mix={panelCardStyle}>
                  {!selectedNodeDetail ? (
                    <p mix={mutedStyle}>Select a node on the left to inspect its technical particulars, CMS/CHS survey status, condition history, and change log.</p>
                  ) : (
                    <>
                      <div mix={sectionHeaderRowStyle}>
                        <div>
                          <p mix={mutedStyle}>{selectedNodeDetail.path}</p>
                          <h2 mix={sectionTitleStyle}>
                            <span mix={monoTextStyle}>{selectedNodeDetail.node.code}</span> &mdash; {selectedNodeDetail.node.name}{' '}
                            <span mix={selectedNodeDetail.node.status === 'active' ? badgeToneStyles.success : badgeToneStyles.warn}>
                              {selectedNodeDetail.node.status}
                            </span>
                          </h2>
                        </div>
                      </div>

                      <p mix={mutedStyle}>
                        Kind: {selectedNodeDetail.node.nodeKindLabel}
                        {selectedNodeDetail.node.spaceTypeLabel ? ` · Space: ${selectedNodeDetail.node.spaceTypeLabel}` : ''}
                        {selectedNodeDetail.node.equipmentTypeLabel ? ` · Equipment: ${selectedNodeDetail.node.equipmentTypeLabel}` : ''}
                        {selectedNodeDetail.node.installedDate ? ` · Installed: ${selectedNodeDetail.node.installedDate}` : ''}
                        {selectedNodeDetail.node.removedDate ? ` · Removed: ${selectedNodeDetail.node.removedDate}` : ''}
                      </p>

                      {selectedNodeDetail.replacesNode ? (
                        <p mix={mutedStyle}>
                          Replaces:{' '}
                          <a href={`${baseHref}?node=${selectedNodeDetail.replacesNode.id}&include_removed=true`}>
                            {selectedNodeDetail.replacesNode.code} &mdash; {selectedNodeDetail.replacesNode.name}
                          </a>
                        </p>
                      ) : null}
                      {selectedNodeDetail.replacedByNode ? (
                        <p mix={mutedStyle}>
                          Replaced by:{' '}
                          <a href={`${baseHref}?node=${selectedNodeDetail.replacedByNode.id}`}>
                            {selectedNodeDetail.replacedByNode.code} &mdash; {selectedNodeDetail.replacedByNode.name}
                          </a>
                        </p>
                      ) : null}

                      {/* Typed Technical Particulars */}
                      <h3>Technical Particulars</h3>
                      {selectedNodeDetail.particulars.length === 0 ? (
                        <p mix={mutedStyle}>No particulars recorded for this node.</p>
                      ) : canEdit && selectedNodeDetail.node.status === 'active' ? (
                        <form
                          method="post"
                          action={routes.shipBreakdown.nodeParticularsSave.href({ id: ship.id, nodeId: selectedNodeDetail.node.id })}
                        >
                          <input type="hidden" name="_csrf" value={csrf} />
                          <input type="hidden" name="expected_row_version" value={String(selectedNodeDetail.node.rowVersion)} />
                          <div mix={formGridStyle}>
                            {selectedNodeDetail.particulars.map((p) => (
                              <div key={p.id} mix={fieldStyle}>
                                <label for={`part_${p.attrKey}`} mix={labelStyle}>
                                  {p.attrTitle}
                                  {p.unit ? ` (${p.unit})` : ''}
                                  {p.isInternal ? ' [Internal]' : ''}
                                </label>
                                <input
                                  id={`part_${p.attrKey}`}
                                  name={`particular_${p.attrKey}`}
                                  value={p.attrValue ?? ''}
                                  placeholder={p.dataType}
                                  mix={inputStyle}
                                />
                              </div>
                            ))}
                          </div>
                          <button type="submit" mix={btnStyle}>Save Particulars</button>
                        </form>
                      ) : (
                        <div mix={tableRegionStyle}>
                          <table mix={dataTableStyle}>
                            <thead mix={tableHeadStyle}>
                              <tr>
                                <th mix={tableThStyle}>Particular</th>
                                <th mix={tableThStyle}>Value</th>
                                <th mix={tableThStyle}>Unit</th>
                              </tr>
                            </thead>
                            <tbody>
                              {selectedNodeDetail.particulars.map((p) => (
                                <tr key={p.id} mix={tableTrStyle}>
                                  <td mix={tableTdBoldStyle}>{p.attrTitle}{p.isInternal ? ' [Internal]' : ''}</td>
                                  <td mix={tableTdStyle}>{p.attrValue ?? '—'}</td>
                                  <td mix={tableTdStyle}>{p.unit ?? '—'}</td>
                                </tr>
                              ))}
                            </tbody>
                          </table>
                        </div>
                      )}

                      {/* Open Findings Linked to Node */}
                      {selectedNodeDetail.openFindings.length > 0 ? (
                        <>
                          <h3>Open Findings ({selectedNodeDetail.openFindings.length})</h3>
                          <ul>
                            {selectedNodeDetail.openFindings.map((f) => (
                              <li key={f.id}>
                                <span mix={monoTextStyle}>{f.mmsReference ?? f.findingType}</span> &mdash; {f.subject} (due {f.dueDate ?? 'n/a'})
                              </li>
                            ))}
                          </ul>
                        </>
                      ) : null}

                      {/* CMS / CHS Survey Items */}
                      {selectedNodeDetail.surveyItems.length > 0 ? (
                        <>
                          <h3>Continuous / Periodic Survey Items</h3>
                          <div mix={tableRegionStyle}>
                            <table mix={dataTableStyle}>
                              <thead mix={tableHeadStyle}>
                                <tr>
                                  <th mix={tableThStyle}>Scheme</th>
                                  <th mix={tableThStyle}>Catalog</th>
                                  <th mix={tableThStyle}>Last Credited</th>
                                  <th mix={tableThStyle}>Next Due</th>
                                  <th mix={tableThStyle}>Status</th>
                                </tr>
                              </thead>
                              <tbody>
                                {selectedNodeDetail.surveyItems.map((si) => (
                                  <tr key={si.id} mix={tableTrStyle}>
                                    <td mix={tableTdBoldStyle}>{si.scheme}</td>
                                    <td mix={tableTdStyle}>{si.survey_catalog_code} &mdash; {si.survey_catalog_name}</td>
                                    <td mix={tableTdStyle}>{si.last_credited_date ?? '—'}</td>
                                    <td mix={tableTdStyle}>{si.effective_due_date ?? '—'}</td>
                                    <td mix={tableTdStyle}>{si.status}</td>
                                  </tr>
                                ))}
                              </tbody>
                            </table>
                          </div>
                        </>
                      ) : null}

                      {/* Phase 5: ESP Condition Assessment History & Form */}
                      {selectedNodeDetail.node.espRelevant || selectedNodeDetail.conditions.length > 0 ? (
                        <>
                          <h3>ESP Coating &amp; Corrosion Condition</h3>
                          {selectedNodeDetail.conditions.length > 0 ? (
                            <div mix={tableRegionStyle}>
                              <table mix={dataTableStyle}>
                                <thead mix={tableHeadStyle}>
                                  <tr>
                                    <th mix={tableThStyle}>Date</th>
                                    <th mix={tableThStyle}>Coating</th>
                                    <th mix={tableThStyle}>Type</th>
                                    <th mix={tableThStyle}>Corrosion</th>
                                    <th mix={tableThStyle}>Wastage %</th>
                                    <th mix={tableThStyle}>Remarks</th>
                                  </tr>
                                </thead>
                                <tbody>
                                  {selectedNodeDetail.conditions.map((c) => (
                                    <tr key={c.id} mix={tableTrStyle}>
                                      <td mix={tableTdBoldStyle}>{c.assessed_date}</td>
                                      <td mix={tableTdStyle}>{c.coating_condition ?? '—'}</td>
                                      <td mix={tableTdStyle}>{c.coating_type ?? '—'}</td>
                                      <td mix={tableTdStyle}>{c.corrosion_level ?? '—'}</td>
                                      <td mix={tableTdStyle}>{c.wastage_pct ?? '—'}</td>
                                      <td mix={tableTdStyle}>{c.remarks ?? '—'}</td>
                                    </tr>
                                  ))}
                                </tbody>
                              </table>
                            </div>
                          ) : null}

                          {canRecordCondition && selectedNodeDetail.node.status === 'active' ? (
                            <form
                              method="post"
                              action={routes.shipBreakdown.conditionRecord.href({ id: ship.id, nodeId: selectedNodeDetail.node.id })}
                              mix={formGridSpacedStyle}
                            >
                              <input type="hidden" name="_csrf" value={csrf} />
                              <div mix={fieldStyle}>
                                <label mix={labelStyle}>Assessed Date</label>
                                <input name="assessed_date" type="date" required mix={inputStyle} />
                              </div>
                              <div mix={fieldStyle}>
                                <label mix={labelStyle}>Coating Condition</label>
                                <select name="coating_condition" mix={inputStyle}>
                                  <option value="good">Good</option>
                                  <option value="fair">Fair</option>
                                  <option value="poor">Poor</option>
                                  <option value="not_coated">Not Coated</option>
                                </select>
                              </div>
                              <div mix={fieldStyle}>
                                <label mix={labelStyle}>Coating Type</label>
                                <select name="coating_type" mix={inputStyle}>
                                  <option value="hard">Hard</option>
                                  <option value="semi_hard">Semi-Hard</option>
                                  <option value="soft">Soft</option>
                                  <option value="none">None</option>
                                </select>
                              </div>
                              <div mix={fieldStyle}>
                                <label mix={labelStyle}>Corrosion Level</label>
                                <select name="corrosion_level" mix={inputStyle}>
                                  <option value="none">None</option>
                                  <option value="slight">Slight</option>
                                  <option value="moderate">Moderate</option>
                                  <option value="substantial">Substantial</option>
                                  <option value="excessive">Excessive</option>
                                </select>
                              </div>
                              <div mix={fieldStyle}>
                                <label mix={labelStyle}>Wastage %</label>
                                <input name="wastage_pct" type="number" step="0.1" min="0" max="100" mix={inputStyle} />
                              </div>
                              <div mix={fieldStyle}>
                                <label mix={labelStyle}>Remarks</label>
                                <input name="remarks" placeholder="Close-up inspection notes" mix={inputStyle} />
                              </div>
                              <button type="submit" mix={btnStyle}>Record Condition</button>
                            </form>
                          ) : null}
                        </>
                      ) : null}

                      {/* Lifecycle Actions: Replace / Remove */}
                      {selectedNodeDetail.node.status === 'active' && (canEdit || canRemove) ? (
                        <div mix={lifecycleStackStyle}>
                          {canEdit ? (
                            <details>
                              <summary mix={summaryStyle}>Replace Equipment / Node (Preserves History &amp; Transfers Open Findings)</summary>
                              <form
                                method="post"
                                action={routes.shipBreakdown.nodeReplace.href({ id: ship.id, nodeId: selectedNodeDetail.node.id })}
                                mix={formGridSpacedStyle}
                              >
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="expected_row_version" value={String(selectedNodeDetail.node.rowVersion)} />
                                <div mix={fieldStyle}>
                                  <label mix={labelStyle}>New Name</label>
                                  <input name="new_name" value={selectedNodeDetail.node.name} required mix={inputStyle} />
                                </div>
                                <div mix={fieldStyle}>
                                  <label mix={labelStyle}>New Code</label>
                                  <input name="new_code" value={selectedNodeDetail.node.code} required mix={inputStyle} />
                                </div>
                                <div mix={fieldStyle}>
                                  <label mix={labelStyle}>Installed Date</label>
                                  <input name="installed_date" type="date" mix={inputStyle} />
                                </div>
                                <div mix={fieldStyle}>
                                  <label mix={labelStyle}>Summary</label>
                                  <input name="public_summary" placeholder="In-kind replacement" mix={inputStyle} />
                                </div>
                                <button type="submit" mix={btnStyle}>Replace Node</button>
                              </form>
                            </details>
                          ) : null}

                          {canRemove ? (
                            <details>
                              <summary mix={dangerSummaryStyle}>Remove / Decommission Node</summary>
                              <form
                                method="post"
                                action={routes.shipBreakdown.nodeRemove.href({ id: ship.id, nodeId: selectedNodeDetail.node.id })}
                                mix={formGridSpacedStyle}
                              >
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="expected_row_version" value={String(selectedNodeDetail.node.rowVersion)} />
                                <div mix={fieldStyle}>
                                  <label mix={labelStyle}>Removed Date</label>
                                  <input name="removed_date" type="date" mix={inputStyle} />
                                </div>
                                <div mix={fieldStyle}>
                                  <label mix={labelStyle}>Reason</label>
                                  <select name="reason_code" mix={inputStyle}>
                                    {changeReasons.map((r) => (
                                      <option key={r.code} value={r.code} selected={r.code === 'decommissioned'}>{r.label}</option>
                                    ))}
                                  </select>
                                </div>
                                <div mix={fieldStyle}>
                                  <label mix={labelStyle}>Summary</label>
                                  <input name="public_summary" placeholder="Decommissioned and removed" mix={inputStyle} />
                                </div>
                                <button type="submit" mix={dangerBtnStyle}>Remove Node</button>
                              </form>
                            </details>
                          ) : null}
                        </div>
                      ) : null}
                    </>
                  )}
                </section>
              </div>

              {/* CMS / CHS Items Due */}
              {dueItems.length > 0 ? (
                <section mix={panelCardStyle}>
                  <div mix={sectionHeaderRowStyle}>
                    <h2 mix={sectionTitleStyle}>
                      CMS / CHS Items Due (180 Days) <span mix={countPillStyle}>{dueItems.length}</span>
                    </h2>
                  </div>
                  <div mix={tableRegionStyle}>
                    <table mix={dataTableStyle}>
                      <thead mix={tableHeadStyle}>
                        <tr>
                          <th mix={tableThStyle}>Node</th>
                          <th mix={tableThStyle}>Scheme</th>
                          <th mix={tableThStyle}>Survey</th>
                          <th mix={tableThStyle}>Last Credited</th>
                          <th mix={tableThStyle}>Due Date</th>
                        </tr>
                      </thead>
                      <tbody>
                        {dueItems.map((si) => (
                          <tr key={si.id} mix={tableTrStyle}>
                            <td mix={tableTdBoldStyle}>
                              <a href={`${baseHref}?node=${si.ship_breakdown_node_id}`}>
                                {si.node_code} &mdash; {si.node_name}
                              </a>
                            </td>
                            <td mix={tableTdStyle}>{si.scheme}</td>
                            <td mix={tableTdStyle}>{si.survey_catalog_code}</td>
                            <td mix={tableTdStyle}>{si.last_credited_date ?? '—'}</td>
                            <td mix={tableTdStyle}>{si.effective_due_date ?? '—'}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                </section>
              ) : null}

              {/* Template Upgrade Preview */}
              {canEdit && upgradeDiff && upgradeDiff.added.length > 0 ? (
                <section mix={panelCardStyle}>
                  <div mix={sectionHeaderRowStyle}>
                    <h2 mix={sectionTitleStyle}>Template Upgrade Available</h2>
                  </div>
                  <form method="post" action={routes.shipBreakdown.templateUpgrade.href({ id: ship.id })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="new_template_id" value={String(upgradeDiff.newTemplateId)} />
                    <input type="hidden" name="expected_row_version" value={String(breakdown.row_version)} />
                    <p mix={mutedStyle}>Select new nodes to add from template #{upgradeDiff.newTemplateId}:</p>
                    {upgradeDiff.added.map((a) => (
                      <label key={a.templateNodeId} mix={upgradeLabelStyle}>
                        <input type="checkbox" name="add_template_node_ids" value={String(a.templateNodeId)} checked={a.isMandatory} />{' '}
                        <span mix={monoTextStyle}>{a.code}</span> &mdash; {a.name} ({a.nodeKind})
                      </label>
                    ))}
                    <button type="submit" mix={upgradeBtnStyle}>Apply Template Upgrade</button>
                  </form>
                </section>
              ) : null}

              {/* Recent Breakdown Event Log */}
              <section mix={panelCardStyle}>
                <div mix={sectionHeaderRowStyle}>
                  <h2 mix={sectionTitleStyle}>
                    Breakdown Change History <span mix={countPillStyle}>{recentEvents.length}</span>
                  </h2>
                </div>
                {recentEvents.length === 0 ? (
                  <p mix={mutedStyle}>No breakdown events recorded yet.</p>
                ) : (
                  <div mix={tableRegionStyle}>
                    <table mix={dataTableStyle}>
                      <thead mix={tableHeadStyle}>
                        <tr>
                          <th mix={tableThStyle}>When</th>
                          <th mix={tableThStyle}>Event</th>
                          <th mix={tableThStyle}>Node</th>
                          <th mix={tableThStyle}>Summary</th>
                          <th mix={tableThStyle}>Recorded By</th>
                        </tr>
                      </thead>
                      <tbody>
                        {recentEvents.map((ev) => (
                          <tr key={ev.id} mix={tableTrStyle}>
                            <td mix={tableTdStyle}>{ev.recorded_at.slice(0, 10)}</td>
                            <td mix={tableTdBoldStyle}>{ev.event_type}</td>
                            <td mix={tableTdStyle}>{ev.node_code ? `${ev.node_code} ${ev.node_name ?? ''}` : '—'}</td>
                            <td mix={tableTdStyle}>{ev.public_summary ?? '—'}</td>
                            <td mix={tableTdStyle}>{ev.recorded_by_name ?? '—'}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                )}
              </section>
            </>
          )}
        </main>
      </Document>
    )
  }
}
