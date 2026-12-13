import { clientEntry, css, on } from 'remix/component'
import type { Handle } from 'remix/component'
import type { OrgChartPersonFocusResult, OrgChartStaffRow } from '@mms/pgrst-client'

export interface OrgChartTreeProps {
  initialFocus: OrgChartPersonFocusResult | null
  nodeEndpointBase: string
  directoryHrefBase: string
}

const treeWrapStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '1rem',
})

const toolbarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.6rem',
  padding: '0.75rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

const toolbarLeftStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.5rem',
})

const filterInputStyle = css({
  minBlockSize: '34px',
  minWidth: '14rem',
  padding: '0.3rem 0.65rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.86rem',
})

const actionBtnStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minBlockSize: '32px',
  padding: '0.3rem 0.7rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.82rem',
  fontWeight: 600,
  textDecoration: 'none',
  cursor: 'pointer',
  '&:hover:not(:disabled)': {
    backgroundColor: 'var(--row-hover)',
  },
  '&:disabled': {
    opacity: 0.55,
    cursor: 'not-allowed',
  },
})

const primaryBtnStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minBlockSize: '32px',
  padding: '0.3rem 0.7rem',
  borderRadius: '6px',
  border: '1px solid var(--accent)',
  backgroundColor: 'var(--accent-soft)',
  color: 'var(--accent)',
  fontSize: '0.82rem',
  fontWeight: 600,
  textDecoration: 'none',
  cursor: 'pointer',
  '&:hover:not(:disabled)': {
    backgroundColor: 'var(--accent)',
    color: 'var(--accent-ink)',
  },
})

const canvasStyle = css({
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  padding: '1.25rem 1rem',
  borderRadius: '10px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
})

const chainStackStyle = css({
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  width: '100%',
})

const ancestorPillBtnStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.45rem',
  padding: '0.45rem 0.85rem',
  borderRadius: '8px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  fontSize: '0.84rem',
  cursor: 'pointer',
  '&:hover': {
    borderColor: 'var(--accent)',
    backgroundColor: 'var(--accent-soft)',
  },
})

const connectorVerticalStyle = css({
  width: '2px',
  height: '20px',
  backgroundColor: 'var(--line-strong)',
})

const focusNodeCardStyle = css({
  width: '100%',
  maxWidth: '28rem',
  padding: '1.05rem 1.25rem',
  borderRadius: '10px',
  border: '2px solid var(--accent)',
  backgroundColor: 'var(--panel-subtle)',
  boxShadow: '0 2px 10px rgba(0, 0, 0, 0.06)',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.35rem',
})

const focusNameStyle = css({
  margin: 0,
  fontSize: '1.15rem',
  fontWeight: 700,
  color: 'var(--ink)',
})

const metaRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.4rem',
  alignItems: 'center',
  marginTop: '0.25rem',
})

const badgeStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  padding: '0.15rem 0.55rem',
  borderRadius: '999px',
  fontSize: '0.76rem',
  fontWeight: 600,
  backgroundColor: 'var(--info-bg)',
  color: 'var(--info-ink)',
  border: '1px solid var(--info-line)',
})

const neutralBadgeStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  padding: '0.15rem 0.55rem',
  borderRadius: '999px',
  fontSize: '0.76rem',
  fontWeight: 600,
  backgroundColor: 'var(--neutral-bg)',
  color: 'var(--neutral-ink)',
  border: '1px solid var(--neutral-line)',
})

const mutedStyle = css({
  margin: 0,
  fontSize: '0.84rem',
  color: 'var(--muted)',
})

const branchBarStyle = css({
  width: 'min(92%, 52rem)',
  height: '2px',
  backgroundColor: 'var(--line-strong)',
})

const reportsGridStyle = css({
  width: '100%',
  marginTop: '0.75rem',
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fill, minmax(14.5rem, 1fr))',
  gap: '0.75rem',
})

const childCardStyle = css({
  padding: '0.8rem 0.9rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  display: 'flex',
  flexDirection: 'column',
  justifyContent: 'space-between',
  gap: '0.5rem',
})

const childHeaderStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.2rem',
})

const childNameStyle = css({
  fontWeight: 700,
  fontSize: '0.92rem',
  color: 'var(--ink)',
})

const childActionsStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.4rem',
  paddingTop: '0.35rem',
  borderTop: '1px solid var(--line)',
})

const errorBoxStyle = css({
  padding: '0.75rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--danger-line)',
  backgroundColor: 'var(--danger-bg)',
  color: 'var(--danger-ink)',
  fontSize: '0.88rem',
})

const emptyBoxStyle = css({
  padding: '1.5rem 1rem',
  borderRadius: '8px',
  border: '1px dashed var(--line-strong)',
  textAlign: 'center',
  color: 'var(--muted)',
  fontSize: '0.9rem',
  width: '100%',
})

export const OrgChartTree = clientEntry(
  import.meta.url,
  function OrgChartTree(handle: Handle<OrgChartTreeProps>) {
    let initializedUserId: string | null = null
    let focus: OrgChartPersonFocusResult | null = null
    let loading = false
    let loadError: string | null = null
    let childFilter = ''

    async function loadUser(userId: string) {
      if (loading) return
      loading = true
      loadError = null
      handle.update()
      try {
        let res = await fetch(`${handle.props.nodeEndpointBase}/${encodeURIComponent(userId)}`, {
          headers: { Accept: 'application/json' },
          credentials: 'same-origin',
        })
        if (!res.ok) {
          throw new Error(`Could not load reporting node (HTTP ${res.status})`)
        }
        let data = (await res.json()) as OrgChartPersonFocusResult
        focus = data
        childFilter = ''
        if (typeof window !== 'undefined' && window.history?.replaceState) {
          let nextUrl = new URL(window.location.href)
          nextUrl.searchParams.set('view', 'tree')
          nextUrl.searchParams.set('user_id', userId)
          window.history.replaceState(null, '', nextUrl.toString())
        }
      } catch (err) {
        loadError = err instanceof Error ? err.message : 'Could not load reporting node'
      } finally {
        loading = false
        handle.update()
      }
    }

    return () => {
      let { initialFocus, directoryHrefBase } = handle.props
      let propUserId = initialFocus?.person.user_id ?? null
      if (initializedUserId !== propUserId) {
        initializedUserId = propUserId
        focus = initialFocus
        loadError = null
        childFilter = ''
      }

      if (!focus) {
        return (
          <div mix={emptyBoxStyle}>
            Select any employee from the directory or search bar to inspect their interactive 3-level reporting tree.
          </div>
        )
      }

      let { person, management_chain: chain, direct_reports: directReports } = focus
      let directManager: OrgChartStaffRow | null = chain.length > 0 ? chain[chain.length - 1]! : null
      let q = childFilter.trim().toLowerCase()
      let visibleReports = q
        ? directReports.rows.filter((r) =>
            [r.display_name, r.job_title, r.unit_name, r.unit_code, r.email]
              .filter(Boolean)
              .join(' ')
              .toLowerCase()
              .includes(q),
          )
        : directReports.rows

      return (
        <div mix={treeWrapStyle}>
          <div mix={toolbarStyle}>
            <div mix={toolbarLeftStyle}>
              {directManager ? (
                <button
                  type="button"
                  disabled={loading}
                  mix={[
                    actionBtnStyle,
                    on('click', () => {
                      void loadUser(directManager!.user_id)
                    }),
                  ]}
                >
                  ↑ Up to {directManager.display_name}
                </button>
              ) : null}
              <a
                href={`${directoryHrefBase}?user_id=${encodeURIComponent(person.user_id)}`}
                mix={actionBtnStyle}
              >
                Open in Directory
              </a>
              {person.unit_id ? (
                <a
                  href={`${directoryHrefBase}?unit_id=${encodeURIComponent(person.unit_id)}`}
                  mix={actionBtnStyle}
                >
                  View Unit ({person.unit_code ?? 'Unit'})
                </a>
              ) : null}
            </div>
            {directReports.rows.length > 6 ? (
              <input
                type="search"
                value={childFilter}
                placeholder={`Filter ${directReports.rows.length} direct reports...`}
                aria-label="Filter direct reports"
                mix={[
                  filterInputStyle,
                  on('input', (event) => {
                    childFilter = (event.currentTarget as HTMLInputElement).value
                    handle.update()
                  }),
                ]}
              />
            ) : null}
          </div>

          {loadError ? <div role="alert" mix={errorBoxStyle}>{loadError}</div> : null}

          <div mix={canvasStyle} aria-busy={loading ? 'true' : undefined}>
            {chain.length > 0 ? (
              <div mix={chainStackStyle}>
                {chain.map((mgr) => (
                  <div key={mgr.user_id} mix={chainStackStyle}>
                    <button
                      type="button"
                      disabled={loading}
                      mix={[
                        ancestorPillBtnStyle,
                        on('click', () => {
                          void loadUser(mgr.user_id)
                        }),
                      ]}
                    >
                      <strong>{mgr.display_name}</strong>
                      <span mix={mutedStyle}>
                        {mgr.job_title ?? 'Staff'}
                        {mgr.unit_code ? ` · ${mgr.unit_code}` : ''}
                      </span>
                    </button>
                    <div mix={connectorVerticalStyle} aria-hidden="true" />
                  </div>
                ))}
              </div>
            ) : null}

            <article mix={focusNodeCardStyle} aria-label={`Focused employee ${person.display_name}`}>
              <h3 mix={focusNameStyle}>{person.display_name}</h3>
              <p mix={mutedStyle}>
                <strong>{person.job_title ?? 'No active title'}</strong>
                {person.job_family ? ` · ${person.job_family}` : ''}
              </p>
              <p mix={mutedStyle}>
                {person.unit_name ? `${person.unit_name} (${person.unit_code})` : 'Unassigned unit'}
                {person.email ? ` · ${person.email}` : ''}
              </p>
              <div mix={metaRowStyle}>
                <span mix={badgeStyle}>{person.direct_reports_count} direct</span>
                <span mix={neutralBadgeStyle}>
                  {person.subtree_reports_count ?? person.direct_reports_count} total in chain
                </span>
                {loading ? <span mix={neutralBadgeStyle}>Loading…</span> : null}
              </div>
            </article>

            {directReports.total_count > 0 ? (
              <>
                <div mix={connectorVerticalStyle} aria-hidden="true" />
                <div mix={branchBarStyle} aria-hidden="true" />
                {visibleReports.length === 0 ? (
                  <div mix={emptyBoxStyle}>No direct reports match "{childFilter}".</div>
                ) : (
                  <div mix={reportsGridStyle}>
                    {visibleReports.map((rep) => (
                      <div key={rep.user_id} mix={childCardStyle}>
                        <div mix={childHeaderStyle}>
                          <span mix={childNameStyle}>{rep.display_name}</span>
                          <span mix={mutedStyle}>{rep.job_title ?? 'Staff'}</span>
                          <span mix={mutedStyle}>
                            {rep.unit_name ? `${rep.unit_name} (${rep.unit_code})` : '—'}
                          </span>
                        </div>
                        <div mix={childActionsStyle}>
                          <span mix={rep.direct_reports_count > 0 ? badgeStyle : neutralBadgeStyle}>
                            {rep.direct_reports_count} report{rep.direct_reports_count === 1 ? '' : 's'}
                          </span>
                          <button
                            type="button"
                            disabled={loading}
                            mix={[
                              primaryBtnStyle,
                              on('click', () => {
                                void loadUser(rep.user_id)
                              }),
                            ]}
                          >
                            {rep.direct_reports_count > 0 ? 'Drill down' : 'Focus'}
                          </button>
                        </div>
                      </div>
                    ))}
                  </div>
                )}
                {directReports.total_count > directReports.rows.length ? (
                  <p mix={mutedStyle}>
                    Showing first {directReports.rows.length} of {directReports.total_count} direct reports. Open in Directory for full pagination.
                  </p>
                ) : null}
              </>
            ) : (
              <p mix={mutedStyle}>Individual contributor (no direct reports).</p>
            )}
          </div>
        </div>
      )
    }
  },
)
