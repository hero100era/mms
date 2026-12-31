import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import {
  buildPageHref,
  DEFAULT_PAGE_SIZE,
  getVisiblePages,
  PAGE_SIZE_OPTIONS,
  type PaginationState,
} from '../../lib/pagination.ts'

export type PaginationBarProps = {
  pagination: PaginationState
  basePath: string
  query?: URLSearchParams | Record<string, string | undefined>
  itemLabel?: string
  pageSizeOptions?: readonly number[]
}

const barStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem 1.25rem',
  marginTop: '1rem',
  paddingTop: '0.85rem',
  borderTop: '1px solid var(--line)',
  fontSize: '0.86rem',
  color: 'var(--muted)',
})

const summaryStyle = css({
  margin: 0,
  fontVariantNumeric: 'tabular-nums',
  whiteSpace: 'nowrap',
})

const navGroupStyle = css({
  display: 'inline-flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.3rem',
})

const pageLinkStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minInlineSize: '2rem',
  minBlockSize: '2rem',
  padding: '0.2rem 0.55rem',
  borderRadius: '6px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  textDecoration: 'none',
  fontWeight: 500,
  fontVariantNumeric: 'tabular-nums',
  '&:hover': {
    backgroundColor: 'var(--row-hover)',
    borderColor: 'var(--line-strong)',
  },
})

const pageActiveStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minInlineSize: '2rem',
  minBlockSize: '2rem',
  padding: '0.2rem 0.55rem',
  borderRadius: '6px',
  border: '1px solid var(--accent)',
  backgroundColor: 'var(--accent)',
  color: 'var(--accent-ink)',
  textDecoration: 'none',
  fontWeight: 600,
  fontVariantNumeric: 'tabular-nums',
})

const pageDisabledStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minInlineSize: '2rem',
  minBlockSize: '2rem',
  padding: '0.2rem 0.55rem',
  borderRadius: '6px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--muted)',
  opacity: 0.55,
  cursor: 'not-allowed',
})

const ellipsisStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minInlineSize: '1.5rem',
  color: 'var(--muted)',
})

const sizeGroupStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.35rem',
  whiteSpace: 'nowrap',
})

const sizeLinkStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minInlineSize: '2.1rem',
  minBlockSize: '1.85rem',
  padding: '0.15rem 0.45rem',
  borderRadius: '6px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  textDecoration: 'none',
  fontSize: '0.82rem',
  fontWeight: 500,
  fontVariantNumeric: 'tabular-nums',
  '&:hover': {
    backgroundColor: 'var(--row-hover)',
    borderColor: 'var(--line-strong)',
  },
})

const sizeActiveStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minInlineSize: '2.1rem',
  minBlockSize: '1.85rem',
  padding: '0.15rem 0.45rem',
  borderRadius: '6px',
  border: '1px solid var(--accent)',
  backgroundColor: 'var(--accent-soft)',
  color: 'var(--accent)',
  textDecoration: 'none',
  fontSize: '0.82rem',
  fontWeight: 700,
  fontVariantNumeric: 'tabular-nums',
})

export function PaginationBar(handle: Handle<PaginationBarProps>) {
  return () => {
    let {
      pagination,
      basePath,
      query,
      itemLabel = 'items',
      pageSizeOptions = PAGE_SIZE_OPTIONS,
    } = handle.props

    if (pagination.total === 0 && pagination.page === 1) {
      return null
    }

    let defaultSize = pageSizeOptions[0] ?? DEFAULT_PAGE_SIZE
    let visiblePages = getVisiblePages(pagination.page, pagination.totalPages)
    let showPageControls = pagination.totalPages > 1 || pagination.page > 1

    let summaryText =
      pagination.total === 0
        ? `0 ${itemLabel}`
        : pagination.startItem > 0
          ? `Showing ${pagination.startItem}–${pagination.endItem} of ${pagination.total} ${itemLabel}`
          : `Page ${pagination.page} of ${pagination.totalPages} (${pagination.total} ${itemLabel} total)`

    return (
      <nav aria-label="Pagination" mix={barStyle}>
        <p mix={summaryStyle}>{summaryText}</p>

        {showPageControls ? (
          <div mix={navGroupStyle}>
            {pagination.hasPrev ? (
              <a
                href={buildPageHref(
                  basePath,
                  query,
                  Math.min(pagination.page - 1, pagination.totalPages),
                  pagination.pageSize,
                  defaultSize,
                )}
                rel="prev"
                mix={pageLinkStyle}
              >
                &larr; Prev
              </a>
            ) : (
              <span aria-disabled="true" mix={pageDisabledStyle}>
                &larr; Prev
              </span>
            )}

            {visiblePages.map((entry, idx) =>
              entry === 'ellipsis' ? (
                <span key={`e-${idx}`} aria-hidden="true" mix={ellipsisStyle}>
                  &hellip;
                </span>
              ) : entry === pagination.page ? (
                <span key={entry} aria-current="page" mix={pageActiveStyle}>
                  {entry}
                </span>
              ) : (
                <a
                  key={entry}
                  href={buildPageHref(basePath, query, entry, pagination.pageSize, defaultSize)}
                  mix={pageLinkStyle}
                >
                  {entry}
                </a>
              ),
            )}

            {pagination.hasNext ? (
              <a
                href={buildPageHref(
                  basePath,
                  query,
                  pagination.page + 1,
                  pagination.pageSize,
                  defaultSize,
                )}
                rel="next"
                mix={pageLinkStyle}
              >
                Next &rarr;
              </a>
            ) : (
              <span aria-disabled="true" mix={pageDisabledStyle}>
                Next &rarr;
              </span>
            )}
          </div>
        ) : null}

        <div mix={sizeGroupStyle} role="group" aria-label="Items per page">
          <span>Per page:</span>
          {pageSizeOptions.map((size) => {
            let active = size === pagination.pageSize
            return (
              <a
                key={size}
                href={buildPageHref(basePath, query, 1, size, defaultSize)}
                aria-current={active ? 'true' : undefined}
                mix={active ? sizeActiveStyle : sizeLinkStyle}
              >
                {size}
              </a>
            )
          })}
        </div>
      </nav>
    )
  }
}
