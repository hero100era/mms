import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { PaProjectsRow } from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import { PaginationBar } from '../../components/pagination-bar.tsx'
import type { PaginationState } from '../../../lib/pagination.ts'
import { routes } from '../../../routes.ts'
import type { PaProjectStatusFilter } from '../workflow.ts'
import {
  actionGroupStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  compactActionLinkStyle,
  dataTableStyle,
  emptyStateStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  monoTextStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'

export interface PlanApprovalListProps {
  role: string
  projects: PaProjectsRow[]
  pagination: PaginationState
  statusFilter: PaProjectStatusFilter
  kindFilter: string
  searchQuery?: string
  canCreate: boolean
}

const filterFormStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.75rem',
  alignItems: 'end',
  marginBottom: '1rem',
  padding: '0.75rem 0.9rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

const fieldStackStyle = css({
  display: 'grid',
  gap: '0.25rem',
})

const searchFieldStackStyle = css({
  display: 'grid',
  gap: '0.25rem',
  flex: '1 1 280px',
})

const fieldLabelStyle = css({
  fontSize: '0.78rem',
  fontWeight: 600,
  color: 'var(--ink)',
})

const selectStyle = css({
  minBlockSize: '38px',
  padding: '0.45rem 0.65rem',
  border: '1px solid var(--line-strong)',
  borderRadius: '7px',
  fontSize: '0.92rem',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
})

const filterBtnStyle = css({
  minBlockSize: '38px',
  padding: '0.5rem 1.1rem',
  backgroundColor: 'var(--ink)',
  color: 'var(--panel)',
  border: '1px solid transparent',
  borderRadius: '7px',
  fontWeight: 600,
  fontSize: '0.9rem',
  cursor: 'pointer',
})

const clearLinkStyle = css({
  minBlockSize: '38px',
  padding: '0.45rem 0.9rem',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  border: '1px solid var(--line-strong)',
  borderRadius: '7px',
  fontWeight: 600,
  fontSize: '0.88rem',
  textDecoration: 'none',
  display: 'inline-flex',
  alignItems: 'center',
})

const pillBaseStyle = css({
  display: 'inline-block',
  padding: '0.15rem 0.55rem',
  borderRadius: '999px',
  fontSize: '0.78rem',
  fontWeight: 600,
  textTransform: 'uppercase',
})

function statusBadgeStyle(status: string | null) {
  switch (status) {
    case 'open':
      return badgeToneStyles.info
    case 'closed':
      return badgeToneStyles.success
    case 'on_hold':
      return badgeToneStyles.warn
    case 'cancelled':
      return badgeToneStyles.danger
    default:
      return badgeToneStyles.neutral
  }
}

export function PlanApprovalListPage(handle: Handle<PlanApprovalListProps>) {
  return () => {
    let { projects, pagination, statusFilter, kindFilter, searchQuery = '', canCreate } = handle.props
    let hasNonDefaultFilters = statusFilter !== 'open' || Boolean(kindFilter) || Boolean(searchQuery)

    return (
      <Document title="Plan Approval Projects | MMS">
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">Plan Approval</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>Plan Approval Projects</h1>
              <p mix={heroSubtitleStyle}>
                Drawing submissions, technical review, comment resolution, and formal approval letters across newbuilding, conversion, and TOCA projects.
              </p>
            </div>
            <div mix={actionGroupStyle}>
              {canCreate ? (
                <a href={routes.planApproval.new.href()} mix={primaryLinkButtonStyle}>
                  + New PA Project
                </a>
              ) : null}
            </div>
          </header>

          <section mix={panelCardStyle}>
            <form method="get" action={routes.planApproval.index.href()} mix={filterFormStyle}>
              <label mix={searchFieldStackStyle}>
                <span mix={fieldLabelStyle}>Search</span>
                <input
                  type="search"
                  name="q"
                  value={searchQuery}
                  placeholder="Project no, title, ship name, IMO, class no, hull no..."
                  mix={selectStyle}
                />
              </label>
              <label mix={fieldStackStyle}>
                <span mix={fieldLabelStyle}>Status</span>
                <select name="status" value={statusFilter} mix={selectStyle}>
                  <option value="open">Open</option>
                  <option value="on_hold">On Hold</option>
                  <option value="closed">Closed</option>
                  <option value="cancelled">Cancelled</option>
                  <option value="all">All statuses</option>
                </select>
              </label>
              <label mix={fieldStackStyle}>
                <span mix={fieldLabelStyle}>Kind</span>
                <select name="kind" value={kindFilter} mix={selectStyle}>
                  <option value="">All kinds</option>
                  <option value="newbuilding">Newbuilding</option>
                  <option value="alteration">Alteration / Modification</option>
                  <option value="class_admission">Class Admission (TOCA)</option>
                </select>
              </label>
              <button type="submit" mix={filterBtnStyle}>
                Filter
              </button>
              {hasNonDefaultFilters ? (
                <a href={routes.planApproval.index.href()} mix={clearLinkStyle}>
                  Reset
                </a>
              ) : null}
            </form>

            {projects.length === 0 ? (
              <p mix={emptyStateStyle}>No plan approval projects match the current filters.</p>
            ) : (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th mix={tableThStyle}>Project No</th>
                      <th mix={tableThStyle}>Title</th>
                      <th mix={tableThStyle}>Kind</th>
                      <th mix={tableThStyle}>PAC Unit</th>
                      <th mix={tableThStyle}>Vessels</th>
                      <th mix={tableThStyle}>Status</th>
                      <th mix={tableThStyle}>Actions</th>
                    </tr>
                  </thead>
                  <tbody>
                    {projects.map((p) => (
                      <tr key={p.id ?? ''} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>
                          <span mix={monoTextStyle}>{p.project_no}</span>
                        </td>
                        <td mix={tableTdStyle}>{p.title}</td>
                        <td mix={tableTdStyle}>{p.project_kind}</td>
                        <td mix={tableTdStyle}>{p.handling_unit_name ?? p.handling_unit_code ?? '—'}</td>
                        <td mix={tableTdStyle}>{p.active_vessel_count ?? 0}</td>
                        <td mix={tableTdStyle}>
                          <span mix={[pillBaseStyle, statusBadgeStyle(p.status)]}>{p.status}</span>
                        </td>
                        <td mix={tableTdStyle}>
                          {p.id ? (
                            <a href={routes.planApproval.detail.href({ id: p.id })} mix={compactActionLinkStyle}>
                              Open &rarr;
                            </a>
                          ) : null}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}

            <PaginationBar
              pagination={pagination}
              basePath={routes.planApproval.index.href()}
              query={{
                q: searchQuery || undefined,
                status: statusFilter,
                kind: kindFilter || undefined,
              }}
              itemLabel="projects"
            />
          </section>
        </main>
      </Document>
    )
  }
}
