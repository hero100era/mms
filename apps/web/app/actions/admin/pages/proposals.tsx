import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { PositionProposalRow } from '@mms/pgrst-client'

import { AdminShell } from '../components/admin-shell.tsx'
import { StaffPicker } from '../../public/staff-picker.tsx'
import {
  alertBannerStyle,
  compactDangerButtonStyle,
  compactSecondaryButtonStyle,
  countPillStyle,
  dataTableStyle,
  fieldGroupStyle,
  fieldLabelStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  mutedNoteStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  successBannerStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'
import { DEFAULT_PAGE_SIZE, type PaginationState } from '../../../lib/pagination.ts'
import { PaginationBar } from '../../components/pagination-bar.tsx'

export type ProposalRow = PositionProposalRow

export type PositionProposalsProps = {
  role?: string
  csrf: string
  canDecide?: boolean
  error?: string
  message?: string
  filters?: {
    kind: 'all' | 'initial' | 'transfer_drift'
    q: string
    readyOnly: boolean
  }
  totalCount?: number
  filteredCount?: number
  pagination?: PaginationState
  proposals: ProposalRow[]
  jobTitles: { code: string; label_en: string }[]
  units: { id: string; code: string; name: string }[]
}

/**
 * Card H-13: the queue of positions the directory suggests and HR has not decided yet.
 * The submitted form fields are prefilled with the guess, so confirming an unmapped
 * proposal means typing a title and a unit; confirming a mapped one means only giving a
 * reason. The sync never writes a position itself.
 */
const decisionStackStyle = css({ display: 'grid', gap: '0.85rem', minInlineSize: '15rem' })
const compactControlStyle = css({
  width: '100%',
  minBlockSize: '32px',
  padding: '0.3rem 0.55rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  fontFamily: 'inherit',
  fontSize: '0.86rem',
})
const compactFieldStyle = css({ display: 'flex', flexDirection: 'column', gap: '0.2rem', marginBlockEnd: '0.45rem' })
const toolbarRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'end',
  gap: '0.75rem',
  marginBlockEnd: '1rem',
  padding: '0.85rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})
const toolbarFieldStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.2rem',
  minInlineSize: '11rem',
})
const toolbarGrowFieldStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.2rem',
  flex: '1 1 15rem',
})
const checkboxLabelStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.4rem',
  minBlockSize: '32px',
  fontSize: '0.86rem',
  color: 'var(--ink)',
  cursor: 'pointer',
})
const checkboxCellStyle = css({
  width: '2.5rem',
  textAlign: 'center',
})
const bulkBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'end',
  gap: '0.75rem',
  marginBlockEnd: '1rem',
  padding: '0.85rem',
  borderRadius: '8px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
})

export function PositionProposalsPage(handle: Handle<PositionProposalsProps>) {
  return () => {
    let canDecide = handle.props.canDecide ?? true
    let filters = handle.props.filters ?? { kind: 'all', q: '', readyOnly: false }
    let totalCount = handle.props.totalCount ?? handle.props.proposals.length
    let filteredCount = handle.props.filteredCount ?? handle.props.pagination?.total ?? handle.props.proposals.length
    let hasActiveFilters = filters.kind !== 'all' || filters.q.length > 0 || filters.readyOnly
    let readyCount = handle.props.proposals.filter((p) => Boolean(p.job_title_code && p.unit_id)).length

    return (
      <AdminShell
        title="Position proposals | MMS"
        role={handle.props.role ?? 'int_hr'}
        activeKey="proposals"
        breadcrumbs={[{ label: 'Position proposals' }]}
      >
        <header mix={heroHeaderStyle}>
          <div>
            <h1 mix={heroTitleStyle}>Position proposals</h1>
            <p mix={heroSubtitleStyle}>
              Proposed by the directory sync from job title, department and office. Nothing
              here is a position until HR confirms it.
            </p>
          </div>
        </header>

        {handle.props.message ? <p role="status" mix={successBannerStyle}>{handle.props.message}</p> : null}
        {handle.props.error ? <p role="alert" mix={alertBannerStyle}>{handle.props.error}</p> : null}

        <section mix={panelCardStyle}>
          <div mix={sectionHeaderRowStyle}>
            <h2 mix={sectionTitleStyle}>
              Pending proposals
              <span mix={countPillStyle}>
                {hasActiveFilters ? `${filteredCount} / ${totalCount}` : totalCount}
              </span>
            </h2>
          </div>

          <form method="get" action={routes.admin.proposals.index.href()} mix={toolbarRowStyle}>
            {handle.props.pagination && handle.props.pagination.pageSize !== DEFAULT_PAGE_SIZE ? (
              <input type="hidden" name="page_size" value={String(handle.props.pagination.pageSize)} />
            ) : null}
            <div mix={toolbarFieldStyle}>
              <label htmlFor="prop-filter-kind" mix={fieldLabelStyle}>Kind</label>
              <select id="prop-filter-kind" name="kind" mix={compactControlStyle}>
                <option value="all" selected={filters.kind === 'all'}>All kinds</option>
                <option value="initial" selected={filters.kind === 'initial'}>Initial</option>
                <option value="transfer_drift" selected={filters.kind === 'transfer_drift'}>Transfer drift</option>
              </select>
            </div>
            <div mix={toolbarGrowFieldStyle}>
              <label htmlFor="prop-filter-q" mix={fieldLabelStyle}>Search</label>
              <input
                id="prop-filter-q"
                type="search"
                name="q"
                value={filters.q}
                placeholder="Name, email, title, department, unit…"
                mix={compactControlStyle}
              />
            </div>
            <label mix={checkboxLabelStyle}>
              <input type="checkbox" name="ready_only" value="1" checked={filters.readyOnly} />
              Ready to bulk-confirm only
            </label>
            <button type="submit" mix={compactSecondaryButtonStyle}>Filter</button>
            {hasActiveFilters ? (
              <a href={routes.admin.proposals.index.href()} mix={secondaryLinkButtonStyle}>Reset</a>
            ) : null}
          </form>

          {canDecide && readyCount > 0 ? (
            <form
              id="bulk-confirm-form"
              method="post"
              action={routes.admin.proposals.bulkConfirm.href()}
              mix={bulkBarStyle}
            >
              <input type="hidden" name="_csrf" value={handle.props.csrf} />
              <div mix={toolbarGrowFieldStyle}>
                <label htmlFor="bulk-confirm-reason" mix={fieldLabelStyle}>
                  Bulk confirmation audit reason ({readyCount} ready in view)
                </label>
                <input
                  id="bulk-confirm-reason"
                  name="reason"
                  required
                  placeholder="e.g. Monthly Entra HR sync batch approval"
                  mix={compactControlStyle}
                />
              </div>
              <button type="submit" mix={primaryLinkButtonStyle}>
                Bulk confirm selected
              </button>
            </form>
          ) : null}

          {handle.props.proposals.length === 0 ? (
            <p mix={mutedNoteStyle}>
              {hasActiveFilters ? 'No pending proposals match your current filters.' : 'No proposals waiting.'}
            </p>
          ) : (
            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    {canDecide ? <th scope="col" mix={[tableThStyle, checkboxCellStyle]}>Select</th> : null}
                    <th scope="col" mix={tableThStyle}>Person</th>
                    <th scope="col" mix={tableThStyle}>Directory</th>
                    <th scope="col" mix={tableThStyle}>Proposed as</th>
                    <th scope="col" mix={tableThStyle}>Source</th>
                    {canDecide ? <th scope="col" mix={tableThStyle}>Decision</th> : null}
                  </tr>
                </thead>
                <tbody>
                  {handle.props.proposals.map((p) => {
                    let titleId = `prop-title-${p.id}`
                    let unitId = `prop-unit-${p.id}`
                    let confirmReasonId = `prop-confirm-reason-${p.id}`
                    let rejectReasonId = `prop-reject-reason-${p.id}`
                    let isReady = Boolean(p.job_title_code && p.unit_id)

                    return (
                      <tr key={p.id} mix={tableTrStyle}>
                        {canDecide ? (
                          <td mix={[tableTdStyle, checkboxCellStyle]}>
                            {isReady ? (
                              <input
                                type="checkbox"
                                form="bulk-confirm-form"
                                name="proposal_ids"
                                value={p.id}
                                aria-label={`Select proposal for ${p.display_name}`}
                              />
                            ) : (
                              <span title="Map job title and unit individually before confirming">—</span>
                            )}
                          </td>
                        ) : null}
                        <td mix={tableTdStyle}>{p.display_name}</td>
                        <td mix={tableTdStyle}>
                          {p.entra_job_title ?? 'no title'} / {p.entra_department ?? 'no department'} /
                          {' '}
                          {p.entra_office ?? 'no office'}
                        </td>
                        <td mix={tableTdStyle}>
                          {p.job_title_label ?? 'unmapped title'} at {p.unit_name ?? 'unmapped unit'}
                          {p.line_manager_name ? ` (Mgr: ${p.line_manager_name})` : ''}
                        </td>
                        <td mix={tableTdStyle}>
                          {p.source}
                          {p.proposal_kind === 'transfer_drift' ? ' · transfer drift' : ''}
                        </td>
                        {canDecide ? (
                          <td mix={tableTdStyle}>
                            <div mix={decisionStackStyle}>
                              <form method="post" action={routes.admin.proposals.confirm.href()}>
                                <input type="hidden" name="_csrf" value={handle.props.csrf} />
                                <input type="hidden" name="id" value={p.id} />
                                <div mix={compactFieldStyle}>
                                  <label htmlFor={titleId} mix={fieldLabelStyle}>Job title</label>
                                  <select id={titleId} name="job_title_code" required mix={compactControlStyle}>
                                    {handle.props.jobTitles.map((t) => (
                                      <option key={t.code} value={t.code} selected={t.code === p.job_title_code}>
                                        {t.code}
                                      </option>
                                    ))}
                                  </select>
                                </div>
                                <div mix={compactFieldStyle}>
                                  <label htmlFor={unitId} mix={fieldLabelStyle}>Unit</label>
                                  <select id={unitId} name="unit_id" required mix={compactControlStyle}>
                                    {handle.props.units.map((u) => (
                                      <option key={u.id} value={u.id} selected={u.code === p.unit_code}>
                                        {u.code} {u.name}
                                      </option>
                                    ))}
                                  </select>
                                </div>
                                <div mix={compactFieldStyle}>
                                  <label htmlFor={`prop-mgr-${p.id}`} mix={fieldLabelStyle}>Line manager</label>
                                  <StaffPicker
                                    id={`prop-mgr-${p.id}`}
                                    name="line_manager_id"
                                    initialSelected={
                                      p.line_manager_id
                                        ? {
                                            id: p.line_manager_id,
                                            displayName: p.line_manager_name ?? p.line_manager_id.slice(0, 8),
                                          }
                                        : null
                                    }
                                    excludeUserId={p.user_id}
                                    emptyLabel="— None —"
                                    compact
                                    placeholder="Search line manager…"
                                  />
                                </div>
                                <div mix={fieldGroupStyle}>
                                  <label htmlFor={confirmReasonId} mix={fieldLabelStyle}>Reason</label>
                                  <input id={confirmReasonId} name="reason" required mix={compactControlStyle} />
                                </div>
                                <button type="submit" mix={compactSecondaryButtonStyle}>Confirm</button>
                              </form>
                              <form method="post" action={routes.admin.proposals.reject.href()}>
                                <input type="hidden" name="_csrf" value={handle.props.csrf} />
                                <input type="hidden" name="id" value={p.id} />
                                <div mix={compactFieldStyle}>
                                  <label htmlFor={rejectReasonId} mix={fieldLabelStyle}>Rejection reason</label>
                                  <input id={rejectReasonId} name="reason" required mix={compactControlStyle} />
                                </div>
                                <button type="submit" mix={compactDangerButtonStyle}>Reject</button>
                              </form>
                            </div>
                          </td>
                        ) : null}
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          )}
          {handle.props.pagination ? (
            <PaginationBar
              pagination={handle.props.pagination}
              basePath={routes.admin.proposals.index.href()}
              query={{
                kind: filters.kind !== 'all' ? filters.kind : undefined,
                q: filters.q || undefined,
                ready_only: filters.readyOnly ? '1' : undefined,
              }}
              itemLabel="proposals"
            />
          ) : null}
        </section>
      </AdminShell>
    )
  }
}
