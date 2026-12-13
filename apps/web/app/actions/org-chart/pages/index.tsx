import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  OrgChartPersonFocusResult,
  OrgChartStaffSearchResult,
  OrgChartUnitBranchResult,
} from '@mms/pgrst-client'

import { routes } from '../../../routes.ts'
import {
  TwoColumnWorkspace,
  railCardHeaderStyle,
  railCardStyle,
  railCardTitleStyle,
  workspaceHeaderStyle,
  workspaceSubtitleStyle,
  workspaceTitleStyle,
} from '../../components/two-column-workspace.tsx'
import { OrgChartTree } from '../../public/org-chart-tree.tsx'
import {
  actionGroupStyle,
  badgeToneStyles,
  compactActionLinkStyle,
  countPillStyle,
  dataTableStyle,
  emptyStateStyle,
  kpiCardStyle,
  kpiGridStyle,
  kpiLabelStyle,
  kpiValueStyle,
  monoTextStyle,
  mutedNoteStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  subMetaStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'

export interface OrgChartPageProps {
  role: string
  currentUserId: string
  unitBranch: OrgChartUnitBranchResult
  staffSearch: OrgChartStaffSearchResult
  personFocus: OrgChartPersonFocusResult | null
  selectedUnitId: string | null
  anchoredOnMyUnit: boolean
  includeSubtree: boolean
  query: string
  unitQuery: string
  jobFamily: string
  regionCode: string
  viewMode: 'directory' | 'tree'
}

function buildHref(params: Record<string, string | number | null | undefined>): string {
  let sp = new URLSearchParams()
  for (let [k, v] of Object.entries(params)) {
    if (v !== null && v !== undefined && String(v).length > 0) {
      sp.set(k, String(v))
    }
  }
  let qs = sp.toString()
  let base = routes.orgChart.index.href()
  return qs ? `${base}?${qs}` : base
}

export function OrgChartPage(handle: Handle<OrgChartPageProps>) {
  return () => {
    let {
      role,
      currentUserId,
      unitBranch,
      staffSearch,
      personFocus,
      selectedUnitId,
      anchoredOnMyUnit,
      includeSubtree,
      query,
      unitQuery,
      jobFamily,
      regionCode,
      viewMode,
    } = handle.props

    let canAdminUnits = role === 'int_sysadmin' || role === 'int_manager' || role === 'int_coordinator'
    let {
      selected_unit: selectedUnit,
      ancestors,
      children: childUnits,
      matching_units: matchingUnits,
      total_active_units: totalActiveUnits,
    } = unitBranch

    let totalPages = Math.max(1, Math.ceil(staffSearch.total_count / staffSearch.page_size))
    let baseFilterParams = {
      unit_id: selectedUnitId,
      scope: includeSubtree ? null : 'direct',
      q: query || null,
      job_family: jobFamily || null,
      region: regionCode || null,
      root: !selectedUnitId ? '1' : null,
    }

    let header = (
      <header mix={workspaceHeaderStyle}>
        <div>
          <h1 mix={workspaceTitleStyle}>Organization Chart</h1>
          <p mix={workspaceSubtitleStyle}>
            Internal reporting lines and unit explorer across {totalActiveUnits.toLocaleString()} active org units (ADR-0035).
          </p>
        </div>
        <div mix={actionGroupStyle}>
          <a
            href={buildHref({
              ...baseFilterParams,
              user_id: personFocus?.person.user_id ?? null,
              view: 'directory',
            })}
            mix={viewMode === 'directory' ? primaryLinkButtonStyle : secondaryLinkButtonStyle}
          >
            Directory View
          </a>
          <a
            href={buildHref({
              user_id: personFocus?.person.user_id ?? currentUserId,
              unit_id: selectedUnitId,
              view: 'tree',
            })}
            mix={viewMode === 'tree' ? primaryLinkButtonStyle : secondaryLinkButtonStyle}
          >
            Visual Tree
          </a>
          <a
            href={buildHref({ user_id: currentUserId, view: viewMode })}
            mix={secondaryLinkButtonStyle}
          >
            Jump to Me
          </a>
          <a href={buildHref({ root: '1' })} mix={secondaryLinkButtonStyle}>
            Company Root
          </a>
          {canAdminUnits ? (
            <a href={routes.admin.orgUnits.index.href()} mix={secondaryLinkButtonStyle}>
              Manage Org Units
            </a>
          ) : null}
        </div>
      </header>
    )

    let rail = (
      <>
        <section mix={railCardStyle} aria-label="Organization unit explorer">
          <div mix={railCardHeaderStyle}>
            <h2 mix={railCardTitleStyle}>Org Units</h2>
            <span mix={countPillStyle}>{totalActiveUnits.toLocaleString()}</span>
          </div>

          <form method="get" action={routes.orgChart.index.href()} mix={railSearchFormStyle}>
            {selectedUnitId ? <input type="hidden" name="unit_id" value={selectedUnitId} /> : null}
            <input
              type="search"
              name="unit_q"
              defaultValue={unitQuery}
              placeholder="Jump to unit by code or name..."
              aria-label="Filter organization units"
              mix={railSearchInputStyle}
            />
            <button type="submit" mix={railSearchBtnStyle}>Find</button>
          </form>

          {unitQuery ? (
            <div mix={railSectionBlockStyle}>
              <div mix={railSubheadingRowStyle}>
                <span mix={railSubheadingStyle}>Matching Units ({matchingUnits.length})</span>
                <a href={buildHref({ unit_id: selectedUnitId, root: !selectedUnitId ? '1' : null })} mix={clearLinkStyle}>
                  Clear
                </a>
              </div>
              {matchingUnits.length === 0 ? (
                <p mix={mutedNoteStyle}>No units matched "{unitQuery}".</p>
              ) : (
                <ul mix={unitListStyle}>
                  {matchingUnits.map((u) => (
                    <li key={u.id}>
                      <a
                        href={buildHref({ unit_id: u.id })}
                        mix={selectedUnitId === u.id ? unitLinkActiveStyle : unitLinkStyle}
                      >
                        <span mix={unitNameBlockStyle}>
                          <strong>{u.name}</strong>
                          <span mix={unitMetaTextStyle}>
                            <span mix={monoTextStyle}>{u.code}</span> · {u.unit_type}
                          </span>
                        </span>
                        <span mix={countPillStyle}>
                          {u.subtree_staff_count ?? u.direct_staff_count}
                        </span>
                      </a>
                    </li>
                  ))}
                </ul>
              )}
            </div>
          ) : (
            <>
              <div mix={railSectionBlockStyle}>
                <div mix={railSubheadingStyle}>Current Path</div>
                <ul mix={unitListStyle}>
                  <li>
                    <a
                      href={buildHref({ root: '1' })}
                      mix={!selectedUnitId ? unitLinkActiveStyle : unitLinkStyle}
                    >
                      <span>All Organization (Root)</span>
                    </a>
                  </li>
                  {ancestors.map((anc) => (
                    <li key={anc.id}>
                      <a
                        href={buildHref({ unit_id: anc.id })}
                        mix={selectedUnitId === anc.id ? unitLinkActiveStyle : unitLinkStyle}
                      >
                        <span mix={unitNameBlockStyle}>
                          <span>{anc.level > 0 ? '↳ ' : ''}{anc.name}</span>
                          <span mix={unitMetaTextStyle}>
                            <span mix={monoTextStyle}>{anc.code}</span>
                          </span>
                        </span>
                        <span mix={countPillStyle}>{anc.direct_staff_count}</span>
                      </a>
                    </li>
                  ))}
                </ul>
              </div>

              <div mix={railSectionBlockStyle}>
                <div mix={railSubheadingRowStyle}>
                  <span mix={railSubheadingStyle}>
                    {selectedUnit ? `Sub-units of ${selectedUnit.code}` : 'Top-Level Units'}
                  </span>
                  <span mix={countPillStyle}>{childUnits.length}</span>
                </div>
                {childUnits.length === 0 ? (
                  <p mix={mutedNoteStyle}>Leaf unit (no child units).</p>
                ) : (
                  <ul mix={unitListStyle}>
                    {childUnits.map((u) => (
                      <li key={u.id}>
                        <a href={buildHref({ unit_id: u.id })} mix={unitLinkStyle}>
                          <span mix={unitNameBlockStyle}>
                            <strong>{u.name}</strong>
                            <span mix={unitMetaTextStyle}>
                              <span mix={monoTextStyle}>{u.code}</span>
                              {u.child_unit_count > 0 ? ` · ${u.child_unit_count} sub` : ''}
                            </span>
                          </span>
                          <span mix={countPillStyle} title="Total staff in subtree">
                            {u.subtree_staff_count ?? u.direct_staff_count}
                          </span>
                        </a>
                      </li>
                    ))}
                  </ul>
                )}
              </div>
            </>
          )}
        </section>
      </>
    )

    let reportsTotalPages = personFocus
      ? Math.max(1, Math.ceil(personFocus.direct_reports.total_count / personFocus.direct_reports.page_size))
      : 1
    let peersTotalPages = personFocus
      ? Math.max(1, Math.ceil(personFocus.peers.total_count / personFocus.peers.page_size))
      : 1

    return (
      <TwoColumnWorkspace
        documentTitle="Organization Chart | MMS"
        breadcrumbs={[
          { label: 'Home', href: routes.session.home.href() },
          { label: 'Organization Chart' },
        ]}
        header={header}
        rail={rail}
      >
        {/* Global Staff & Unit Search Bar */}
        <section mix={panelCardStyle} aria-label="Search organization directory">
          <form method="get" action={routes.orgChart.index.href()} mix={searchFormStyle}>
            {selectedUnitId ? <input type="hidden" name="unit_id" value={selectedUnitId} /> : <input type="hidden" name="root" value="1" />}
            <input
              type="search"
              name="q"
              defaultValue={query}
              placeholder="Search 8,000+ staff by name, email, job title, or unit code..."
              aria-label="Search staff"
              mix={searchInputStyle}
            />
            {selectedUnitId ? (
              <select name="scope" aria-label="Unit scope" mix={filterSelectStyle}>
                <option value="subtree" selected={includeSubtree}>Include sub-units</option>
                <option value="direct" selected={!includeSubtree}>Direct unit only</option>
              </select>
            ) : null}
            {staffSearch.facets.job_families.length > 0 || jobFamily ? (
              <select name="job_family" aria-label="Job family" mix={filterSelectStyle}>
                <option value="">All job families</option>
                {staffSearch.facets.job_families.map((jf) => (
                  <option key={jf} value={jf} selected={jobFamily === jf}>{jf}</option>
                ))}
              </select>
            ) : null}
            {staffSearch.facets.regions.length > 0 || regionCode ? (
              <select name="region" aria-label="Region" mix={filterSelectStyle}>
                <option value="">All regions</option>
                {staffSearch.facets.regions.map((rg) => (
                  <option key={rg} value={rg} selected={regionCode === rg}>{rg}</option>
                ))}
              </select>
            ) : null}
            <button type="submit" mix={primaryLinkButtonStyle}>Search</button>
            {query || jobFamily || regionCode || !includeSubtree || personFocus ? (
              <a href={buildHref({ root: '1' })} mix={secondaryLinkButtonStyle}>Reset</a>
            ) : null}
          </form>

          {query && !unitQuery && matchingUnits.length > 0 ? (
            <div mix={matchingUnitsStripStyle}>
              <span mix={stripLabelStyle}>Matching units:</span>
              {matchingUnits.slice(0, 8).map((u) => (
                <a key={u.id} href={buildHref({ unit_id: u.id })} mix={compactActionLinkStyle}>
                  {u.name} ({u.code}) · {u.subtree_staff_count ?? u.direct_staff_count}
                </a>
              ))}
            </div>
          ) : null}
        </section>

        {/* Visual 3-Level Tree Mode (Phase 3) */}
        {viewMode === 'tree' ? (
          <section mix={panelCardStyle} aria-labelledby="visual-tree-heading">
            <div mix={sectionHeaderRowStyle}>
              <h2 id="visual-tree-heading" mix={sectionTitleStyle}>
                Interactive Reporting Tree
              </h2>
              <span mix={badgeToneStyles.info}>3-Level Lazy Explorer</span>
            </div>
            <OrgChartTree
              initialFocus={personFocus}
              nodeEndpointBase="/org-chart/node"
              directoryHrefBase={routes.orgChart.index.href()}
            />
          </section>
        ) : (
          <>
            {/* Person Reporting Focus (Phase 2) */}
            {personFocus ? (
              <section mix={panelCardStyle} aria-labelledby="reporting-focus-heading">
                <div mix={sectionHeaderRowStyle}>
                  <h2 id="reporting-focus-heading" mix={sectionTitleStyle}>
                    Reporting Focus
                  </h2>
                  <div mix={actionGroupStyle}>
                    <a
                      href={buildHref({
                        user_id: personFocus.person.user_id,
                        unit_id: selectedUnitId,
                        view: 'tree',
                      })}
                      mix={compactActionLinkStyle}
                    >
                      Open in Visual Tree
                    </a>
                    <a href={buildHref(baseFilterParams)} mix={secondaryLinkButtonStyle}>
                      Close Focus
                    </a>
                  </div>
                </div>

                {personFocus.management_chain.length > 0 ? (
                  <div mix={chainListStyle}>
                    <span mix={stripLabelStyle}>Reports up:</span>
                    {personFocus.management_chain.map((m, idx) => (
                      <span key={m.user_id} mix={chainStepStyle}>
                        {idx > 0 ? <span aria-hidden="true">→</span> : null}
                        <a
                          href={buildHref({ ...baseFilterParams, user_id: m.user_id })}
                          mix={secondaryLinkButtonStyle}
                        >
                          {m.display_name} ({m.job_title ?? 'Staff'})
                        </a>
                      </span>
                    ))}
                  </div>
                ) : null}

                <div mix={focusCardStyle}>
                  <div mix={focusHeaderRowStyle}>
                    <div>
                      <h3 mix={focusNameTitleStyle}>{personFocus.person.display_name}</h3>
                      <p mix={focusSubtitleStyle}>
                        <strong>{personFocus.person.job_title ?? 'No active title'}</strong>
                        {personFocus.person.job_family ? ` · ${personFocus.person.job_family}` : ''}
                        {personFocus.person.unit_id ? (
                          <>
                            {' · '}
                            <a href={buildHref({ unit_id: personFocus.person.unit_id })}>
                              {personFocus.person.unit_name} ({personFocus.person.unit_code})
                            </a>
                          </>
                        ) : null}
                      </p>
                      {personFocus.person.email ? (
                        <p mix={mutedNoteStyle}>{personFocus.person.email}</p>
                      ) : null}
                    </div>
                    <div mix={actionGroupStyle}>
                      <span mix={badgeToneStyles.info}>
                        {personFocus.person.direct_reports_count} direct report(s)
                      </span>
                      <span mix={badgeToneStyles.neutral}>
                        {personFocus.person.subtree_reports_count ?? personFocus.person.direct_reports_count} total in chain
                      </span>
                    </div>
                  </div>
                </div>

                {personFocus.direct_reports.total_count > 0 ? (
                  <div mix={subSectionStyle}>
                    <div mix={sectionHeaderRowStyle}>
                      <h3 mix={subSectionHeadingStyle}>
                        Direct Reports
                        <span mix={countPillStyle}>{personFocus.direct_reports.total_count}</span>
                      </h3>
                      {reportsTotalPages > 1 ? (
                        <div mix={paginationInlineStyle}>
                          {personFocus.direct_reports.page > 1 ? (
                            <a
                              href={buildHref({
                                ...baseFilterParams,
                                user_id: personFocus.person.user_id,
                                reports_page: personFocus.direct_reports.page - 1,
                              })}
                              mix={compactActionLinkStyle}
                            >
                              Prev
                            </a>
                          ) : null}
                          <span mix={mutedNoteStyle}>
                            Page {personFocus.direct_reports.page} of {reportsTotalPages}
                          </span>
                          {personFocus.direct_reports.page < reportsTotalPages ? (
                            <a
                              href={buildHref({
                                ...baseFilterParams,
                                user_id: personFocus.person.user_id,
                                reports_page: personFocus.direct_reports.page + 1,
                              })}
                              mix={compactActionLinkStyle}
                            >
                              Next
                            </a>
                          ) : null}
                        </div>
                      ) : null}
                    </div>
                    <div mix={cardGridStyle}>
                      {personFocus.direct_reports.rows.map((r) => (
                        <div key={r.user_id} mix={personCardStyle}>
                          <a href={buildHref({ ...baseFilterParams, user_id: r.user_id })}>
                            <strong>{r.display_name}</strong>
                          </a>
                          <div mix={cardMetaStyle}>{r.job_title ?? 'Staff'}</div>
                          <div mix={mutedNoteStyle}>{r.unit_name ?? '—'}</div>
                          {r.direct_reports_count > 0 ? (
                            <div mix={cardBadgeRowStyle}>
                              <span mix={badgeToneStyles.info}>{r.direct_reports_count} reports</span>
                            </div>
                          ) : null}
                        </div>
                      ))}
                    </div>
                  </div>
                ) : null}

                {personFocus.peers.total_count > 0 ? (
                  <details mix={peersDetailsStyle}>
                    <summary mix={peersSummaryStyle}>
                      Peers ({personFocus.peers.total_count})
                    </summary>
                    <div mix={subSectionStyle}>
                      <div mix={cardGridStyle}>
                        {personFocus.peers.rows.map((p) => (
                          <div key={p.user_id} mix={personCardStyle}>
                            <a href={buildHref({ ...baseFilterParams, user_id: p.user_id })}>
                              <strong>{p.display_name}</strong>
                            </a>
                            <div mix={cardMetaStyle}>{p.job_title ?? 'Staff'}</div>
                            <div mix={mutedNoteStyle}>{p.unit_name ?? '—'}</div>
                          </div>
                        ))}
                      </div>
                      {peersTotalPages > 1 ? (
                        <div mix={paginationRowStyle}>
                          {personFocus.peers.page > 1 ? (
                            <a
                              href={buildHref({
                                ...baseFilterParams,
                                user_id: personFocus.person.user_id,
                                peers_page: personFocus.peers.page - 1,
                              })}
                              mix={compactActionLinkStyle}
                            >
                              Prev Peers
                            </a>
                          ) : null}
                          <span mix={mutedNoteStyle}>
                            Peers page {personFocus.peers.page} of {peersTotalPages}
                          </span>
                          {personFocus.peers.page < peersTotalPages ? (
                            <a
                              href={buildHref({
                                ...baseFilterParams,
                                user_id: personFocus.person.user_id,
                                peers_page: personFocus.peers.page + 1,
                              })}
                              mix={compactActionLinkStyle}
                            >
                              Next Peers
                            </a>
                          ) : null}
                        </div>
                      ) : null}
                    </div>
                  </details>
                ) : null}
              </section>
            ) : null}

            {/* Selected Unit Summary & KPIs */}
            {selectedUnit ? (
              <section mix={panelCardStyle} aria-labelledby="unit-summary-heading">
                <div mix={sectionHeaderRowStyle}>
                  <div>
                    <h2 id="unit-summary-heading" mix={sectionTitleStyle}>
                      {selectedUnit.name}{' '}
                      <span mix={monoTextStyle}>({selectedUnit.code})</span>
                      {anchoredOnMyUnit ? <span mix={badgeToneStyles.info}>Your Unit</span> : null}
                    </h2>
                    <p mix={mutedNoteStyle}>
                      {ancestors.map((a) => a.name).join(' › ')}
                      {selectedUnit.region_code ? ` · Region: ${selectedUnit.region_code}` : ''}
                    </p>
                  </div>
                  <div mix={actionGroupStyle}>
                    {selectedUnit.parent_id ? (
                      <a href={buildHref({ unit_id: selectedUnit.parent_id })} mix={secondaryLinkButtonStyle}>
                        ↑ Parent Unit
                      </a>
                    ) : (
                      <a href={buildHref({ root: '1' })} mix={secondaryLinkButtonStyle}>
                        All Units
                      </a>
                    )}
                  </div>
                </div>

                <div mix={kpiGridStyle}>
                  <div mix={kpiCardStyle}>
                    <p mix={kpiLabelStyle}>Direct Staff</p>
                    <p mix={kpiValueStyle}>{selectedUnit.direct_staff_count.toLocaleString()}</p>
                  </div>
                  <div mix={kpiCardStyle}>
                    <p mix={kpiLabelStyle}>Total Subtree Staff</p>
                    <p mix={kpiValueStyle}>
                      {(selectedUnit.subtree_staff_count ?? selectedUnit.direct_staff_count).toLocaleString()}
                    </p>
                  </div>
                  <div mix={kpiCardStyle}>
                    <p mix={kpiLabelStyle}>Direct Sub-Units</p>
                    <p mix={kpiValueStyle}>{selectedUnit.child_unit_count.toLocaleString()}</p>
                  </div>
                </div>
              </section>
            ) : null}

            {/* Paginated Staff Directory Table */}
            <section mix={panelCardStyle} aria-labelledby="staff-directory-heading">
              <div mix={sectionHeaderRowStyle}>
                <h2 id="staff-directory-heading" mix={sectionTitleStyle}>
                  Staff Directory
                  <span mix={countPillStyle}>{staffSearch.total_count.toLocaleString()}</span>
                </h2>
                <span mix={mutedNoteStyle}>
                  {selectedUnit
                    ? includeSubtree
                      ? `Showing ${selectedUnit.code} and sub-units`
                      : `Showing ${selectedUnit.code} direct staff only`
                    : 'Organization-wide directory'}
                </span>
              </div>

              {staffSearch.rows.length === 0 ? (
                <div mix={emptyStateStyle}>
                  No staff matched the current filter. Try widening the unit scope or clearing search filters.
                </div>
              ) : (
                <>
                  <div tabIndex={0} role="region" aria-labelledby="staff-directory-heading" mix={tableRegionStyle}>
                    <table mix={dataTableStyle}>
                      <thead mix={tableHeadStyle}>
                        <tr>
                          <th mix={tableThStyle}>Employee</th>
                          <th mix={tableThStyle}>Title &amp; Family</th>
                          <th mix={tableThStyle}>Org Unit</th>
                          <th mix={tableThStyle}>Line Manager</th>
                          <th mix={tableThStyle}>Reports</th>
                          <th mix={tableThStyle}>Action</th>
                        </tr>
                      </thead>
                      <tbody>
                        {staffSearch.rows.map((n) => (
                          <tr key={n.user_id} mix={tableTrStyle}>
                            <td mix={tableTdBoldStyle}>
                              <a href={buildHref({ ...baseFilterParams, user_id: n.user_id })}>
                                {n.display_name}
                              </a>
                              {n.email ? <span mix={subMetaStyle}>{n.email}</span> : null}
                            </td>
                            <td mix={tableTdStyle}>
                              {n.job_title ?? 'No active title'}
                              {n.job_family ? <span mix={subMetaStyle}>{n.job_family}</span> : null}
                            </td>
                            <td mix={tableTdStyle}>
                              {n.unit_id ? (
                                <a href={buildHref({ unit_id: n.unit_id })}>
                                  {n.unit_name}
                                </a>
                              ) : (
                                'Unassigned'
                              )}
                              {n.unit_code ? (
                                <span mix={[subMetaStyle, monoTextStyle]}>{n.unit_code}</span>
                              ) : null}
                            </td>
                            <td mix={tableTdStyle}>
                              {n.line_manager_id && n.manager_name ? (
                                <a href={buildHref({ ...baseFilterParams, user_id: n.line_manager_id })}>
                                  {n.manager_name}
                                </a>
                              ) : (
                                <span mix={mutedNoteStyle}>—</span>
                              )}
                            </td>
                            <td mix={tableTdStyle}>
                              {n.direct_reports_count > 0 ? (
                                <span mix={badgeToneStyles.info}>{n.direct_reports_count}</span>
                              ) : (
                                <span mix={mutedNoteStyle}>0</span>
                              )}
                            </td>
                            <td mix={tableTdStyle}>
                              <a
                                href={buildHref({
                                  user_id: n.user_id,
                                  unit_id: selectedUnitId,
                                  view: 'tree',
                                })}
                                mix={compactActionLinkStyle}
                              >
                                Tree
                              </a>
                            </td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>

                  {totalPages > 1 ? (
                    <nav aria-label="Directory pagination" mix={paginationRowStyle}>
                      <div>
                        {staffSearch.page > 1 ? (
                          <a
                            href={buildHref({ ...baseFilterParams, page: staffSearch.page - 1 })}
                            mix={secondaryLinkButtonStyle}
                          >
                            ← Previous
                          </a>
                        ) : null}
                      </div>
                      <span mix={mutedNoteStyle}>
                        Page {staffSearch.page} of {totalPages} ({staffSearch.total_count.toLocaleString()} staff)
                      </span>
                      <div>
                        {staffSearch.page < totalPages ? (
                          <a
                            href={buildHref({ ...baseFilterParams, page: staffSearch.page + 1 })}
                            mix={secondaryLinkButtonStyle}
                          >
                            Next →
                          </a>
                        ) : null}
                      </div>
                    </nav>
                  ) : null}
                </>
              )}
            </section>
          </>
        )}
      </TwoColumnWorkspace>
    )
  }
}

const railSearchFormStyle = css({
  display: 'flex',
  gap: '0.4rem',
  marginBottom: '0.85rem',
})

const railSearchInputStyle = css({
  flex: '1 1 auto',
  minWidth: 0,
  minBlockSize: '34px',
  padding: '0.3rem 0.55rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  fontSize: '0.84rem',
})

const railSearchBtnStyle = css({
  minBlockSize: '34px',
  padding: '0.3rem 0.65rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  fontWeight: 600,
  fontSize: '0.82rem',
  cursor: 'pointer',
  '&:hover': { backgroundColor: 'var(--row-hover)' },
})

const railSectionBlockStyle = css({
  marginTop: '0.75rem',
  paddingTop: '0.75rem',
  borderTop: '1px solid var(--line)',
})

const railSubheadingRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.4rem',
  marginBottom: '0.45rem',
})

const railSubheadingStyle = css({
  fontSize: '0.75rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
  color: 'var(--muted)',
  display: 'block',
  marginBottom: '0.35rem',
})

const clearLinkStyle = css({
  fontSize: '0.78rem',
  textDecoration: 'none',
  fontWeight: 600,
  '&:hover': { textDecoration: 'underline' },
})

const unitListStyle = css({
  listStyle: 'none',
  padding: 0,
  margin: 0,
  display: 'flex',
  flexDirection: 'column',
  gap: '0.2rem',
})

const unitLinkBase = {
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
  padding: '0.45rem 0.6rem',
  borderRadius: '7px',
  textDecoration: 'none',
  fontSize: '0.84rem',
  borderLeftWidth: '3px',
  borderLeftStyle: 'solid',
}

const unitLinkStyle = css({
  ...unitLinkBase,
  color: 'var(--ink)',
  borderLeftColor: 'transparent',
  '&:hover': { backgroundColor: 'var(--row-hover)' },
})

const unitLinkActiveStyle = css({
  ...unitLinkBase,
  color: 'var(--accent)',
  fontWeight: 700,
  borderLeftColor: 'var(--accent)',
  backgroundColor: 'var(--accent-soft)',
})

const unitNameBlockStyle = css({
  display: 'flex',
  flexDirection: 'column',
  minWidth: 0,
})

const unitMetaTextStyle = css({
  fontSize: '0.74rem',
  color: 'var(--muted)',
  fontWeight: 400,
})

const searchFormStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.6rem',
  alignItems: 'center',
})

const searchInputStyle = css({
  flex: '1 1 18rem',
  minBlockSize: '38px',
  padding: '0.4rem 0.7rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  fontSize: '0.9rem',
})

const filterSelectStyle = css({
  minBlockSize: '38px',
  padding: '0.35rem 0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  fontSize: '0.86rem',
})

const matchingUnitsStripStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.45rem',
  marginTop: '0.85rem',
  paddingTop: '0.75rem',
  borderTop: '1px solid var(--line)',
})

const stripLabelStyle = css({
  fontSize: '0.82rem',
  fontWeight: 600,
  color: 'var(--muted)',
})

const chainListStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.45rem',
  alignItems: 'center',
  marginBottom: '0.9rem',
})

const chainStepStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.45rem',
})

const focusCardStyle = css({
  padding: '1rem 1.2rem',
  borderRadius: '10px',
  border: '2px solid var(--accent)',
  backgroundColor: 'var(--panel-subtle)',
  marginBottom: '1rem',
})

const focusHeaderRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  justifyContent: 'space-between',
  alignItems: 'flex-start',
  gap: '0.75rem',
})

const focusNameTitleStyle = css({
  margin: 0,
  fontSize: '1.2rem',
})

const focusSubtitleStyle = css({
  margin: '0.25rem 0 0.2rem',
  fontSize: '0.92rem',
})

const subSectionStyle = css({
  marginTop: '1rem',
})

const subSectionHeadingStyle = css({
  margin: 0,
  fontSize: '0.98rem',
  display: 'flex',
  alignItems: 'center',
  gap: '0.45rem',
})

const cardGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fill, minmax(14.5rem, 1fr))',
  gap: '0.75rem',
})

const personCardStyle = css({
  padding: '0.8rem 0.95rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

const cardMetaStyle = css({
  fontSize: '0.86rem',
  marginTop: '0.15rem',
})

const cardBadgeRowStyle = css({
  marginTop: '0.4rem',
})

const peersDetailsStyle = css({
  marginTop: '1rem',
  paddingTop: '0.85rem',
  borderTop: '1px solid var(--line)',
})

const peersSummaryStyle = css({
  cursor: 'pointer',
  fontWeight: 700,
  fontSize: '0.95rem',
  color: 'var(--ink)',
})

const paginationInlineStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.5rem',
})

const paginationRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  gap: '0.75rem',
  marginTop: '1rem',
  paddingTop: '0.85rem',
  borderTop: '1px solid var(--line)',
})
