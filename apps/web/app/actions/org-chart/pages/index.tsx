import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { OrgChartNodeRow, OrgUnitHierarchyRow } from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import {
  actionGroupStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  countPillStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  monoTextStyle,
  mutedNoteStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'

const layoutStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(16rem, 20rem) 1fr',
  gap: '1.25rem',
  alignItems: 'start',
})
const searchRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.6rem',
  marginBottom: '1rem',
})
const searchInputStyle = css({
  flex: '1 1 16rem',
  minBlockSize: '36px',
  padding: '0.4rem 0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
})
const unitListStyle = css({ listStyle: 'none', padding: 0, margin: 0 })
const unitItemStyle = css({
  padding: '0.4rem 0.55rem',
  borderRadius: '6px',
  marginBottom: '0.25rem',
  fontSize: '0.88rem',
})
const activeUnitItemStyle = css({
  padding: '0.4rem 0.55rem',
  borderRadius: '6px',
  marginBottom: '0.25rem',
  fontSize: '0.88rem',
  backgroundColor: 'var(--info-bg)',
  border: '1px solid var(--info-line)',
})
const cardGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fill, minmax(15rem, 1fr))',
  gap: '0.75rem',
})
const personCardStyle = css({
  padding: '0.85rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})
const focusCardStyle = css({
  padding: '1rem 1.25rem',
  borderRadius: '10px',
  border: '2px solid var(--accent)',
  backgroundColor: 'var(--panel)',
  marginBottom: '1rem',
})
const chainListStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.5rem',
  alignItems: 'center',
  marginBottom: '0.85rem',
})

export interface OrgChartPageProps {
  role: string
  units: OrgUnitHierarchyRow[]
  nodes: OrgChartNodeRow[]
  selectedUnitId: string | null
  selectedUser: OrgChartNodeRow | null
  managementChain: OrgChartNodeRow[]
  peers: OrgChartNodeRow[]
  directReports: OrgChartNodeRow[]
  query: string
}

export function OrgChartPage(handle: Handle<OrgChartPageProps>) {
  return () => {
    let {
      role,
      units,
      nodes,
      selectedUnitId,
      selectedUser,
      managementChain,
      peers,
      directReports,
      query,
    } = handle.props
    let canAdminUnits = role === 'int_sysadmin' || role === 'int_manager' || role === 'int_coordinator'

    return (
      <Document title="Organization Chart | MMS">
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">Organization Chart</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>Organization Chart</h1>
              <p mix={heroSubtitleStyle}>
                Internal reporting lines and organizational unit directory (ADR-0035).
              </p>
            </div>
            <div mix={actionGroupStyle}>
              {canAdminUnits ? (
                <a href={routes.admin.orgUnits.index.href()} mix={secondaryLinkButtonStyle}>
                  Manage Org Units
                </a>
              ) : null}
            </div>
          </header>

          <form method="get" action={routes.orgChart.index.href()} mix={searchRowStyle}>
            {selectedUnitId ? <input type="hidden" name="unit_id" value={selectedUnitId} /> : null}
            <input
              type="search"
              name="q"
              defaultValue={query}
              placeholder="Search staff by name, title, email, or office..."
              mix={searchInputStyle}
            />
            <button type="submit" mix={primaryLinkButtonStyle}>Search</button>
            {query || selectedUnitId || selectedUser ? (
              <a href={routes.orgChart.index.href()} mix={secondaryLinkButtonStyle}>Reset</a>
            ) : null}
          </form>

          <div mix={layoutStyle}>
            <aside mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>Org Units</h2>
                <span mix={countPillStyle}>{units.length}</span>
              </div>
              <ul mix={unitListStyle}>
                <li mix={!selectedUnitId ? activeUnitItemStyle : unitItemStyle}>
                  <a href={routes.orgChart.index.href()}>All Units</a>
                </li>
                {units.map((u) => (
                  <li key={u.id} mix={selectedUnitId === u.id ? activeUnitItemStyle : unitItemStyle}>
                    <a href={`${routes.orgChart.index.href()}?unit_id=${encodeURIComponent(u.id)}`}>
                      {u.level > 0 ? `${'· '.repeat(Math.min(u.level, 5))}` : ''}
                      <strong>{u.name}</strong> <span mix={monoTextStyle}>({u.code})</span> [{u.direct_staff_count}]
                    </a>
                  </li>
                ))}
              </ul>
            </aside>

            <div>
              {selectedUser ? (
                <section mix={panelCardStyle}>
                  <div mix={sectionHeaderRowStyle}>
                    <h2 mix={sectionTitleStyle}>Reporting Focus</h2>
                  </div>

                  {managementChain.length > 0 ? (
                    <div mix={chainListStyle}>
                      <span>Reports up:</span>
                      {managementChain.map((m) => (
                        <a
                          key={m.user_id}
                          href={`${routes.orgChart.index.href()}?user_id=${encodeURIComponent(m.user_id)}`}
                          mix={secondaryLinkButtonStyle}
                        >
                          {m.display_name} ({m.job_title ?? 'Staff'})
                        </a>
                      ))}
                    </div>
                  ) : null}

                  <div mix={focusCardStyle}>
                    <h3>{selectedUser.display_name}</h3>
                    <p>
                      <strong>{selectedUser.job_title ?? 'No active title'}</strong>
                      {selectedUser.unit_name ? ` · ${selectedUser.unit_name} (${selectedUser.unit_code})` : ''}
                    </p>
                    {selectedUser.email ? <p mix={mutedNoteStyle}>{selectedUser.email}</p> : null}
                    <p>
                      <span mix={badgeToneStyles.info}>{selectedUser.direct_reports_count} direct report(s)</span>
                    </p>
                  </div>

                  {directReports.length > 0 ? (
                    <>
                      <h3>Direct Reports ({directReports.length})</h3>
                      <div mix={cardGridStyle}>
                        {directReports.map((r) => (
                          <div key={r.user_id} mix={personCardStyle}>
                            <a href={`${routes.orgChart.index.href()}?user_id=${encodeURIComponent(r.user_id)}`}>
                              <strong>{r.display_name}</strong>
                            </a>
                            <div>{r.job_title ?? 'Staff'}</div>
                            <div mix={mutedNoteStyle}>{r.unit_name ?? '—'}</div>
                          </div>
                        ))}
                      </div>
                    </>
                  ) : null}

                  {peers.length > 0 ? (
                    <>
                      <h3>Peers ({peers.length})</h3>
                      <div mix={cardGridStyle}>
                        {peers.map((p) => (
                          <div key={p.user_id} mix={personCardStyle}>
                            <a href={`${routes.orgChart.index.href()}?user_id=${encodeURIComponent(p.user_id)}`}>
                              <strong>{p.display_name}</strong>
                            </a>
                            <div>{p.job_title ?? 'Staff'}</div>
                            <div mix={mutedNoteStyle}>{p.unit_name ?? '—'}</div>
                          </div>
                        ))}
                      </div>
                    </>
                  ) : null}
                </section>
              ) : null}

              <section mix={panelCardStyle}>
                <div mix={sectionHeaderRowStyle}>
                  <h2 mix={sectionTitleStyle}>Staff Directory</h2>
                  <span mix={countPillStyle}>{nodes.length}</span>
                </div>
                {nodes.length === 0 ? (
                  <p mix={mutedNoteStyle}>No staff matched the current filter.</p>
                ) : (
                  <div mix={cardGridStyle}>
                    {nodes.map((n) => (
                      <div key={n.user_id} mix={personCardStyle}>
                        <a href={`${routes.orgChart.index.href()}?user_id=${encodeURIComponent(n.user_id)}`}>
                          <strong>{n.display_name}</strong>
                        </a>
                        <div>{n.job_title ?? 'No active title'}</div>
                        <div mix={mutedNoteStyle}>
                          {n.unit_name ? `${n.unit_name} (${n.unit_code})` : 'Unassigned unit'}
                        </div>
                        {n.manager_name ? (
                          <div mix={mutedNoteStyle}>Manager: {n.manager_name}</div>
                        ) : null}
                      </div>
                    ))}
                  </div>
                )}
              </section>
            </div>
          </div>
        </main>
      </Document>
    )
  }
}
