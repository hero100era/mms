// The read-only tables on the vessel detail page share the same collapsible
// accordion shell: a titled summary with a count pill, an empty state, and a
// keyboard-focusable scroll region with a caption and column headers.
import type { Handle, RemixNode } from 'remix/component'
import { css } from 'remix/component'

import {
  countPillStyle,
  dataTableStyle,
  mutedNoteStyle,
  panelCardStyle,
  tableCaptionStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableThStyle,
} from '../../theme.ts'

const accordionPanelStyle = css({
  padding: 0,
  overflow: 'hidden',
})

const accordionSummaryStyle = css({
  cursor: 'pointer',
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem',
  padding: '0.95rem 1.25rem',
  userSelect: 'none',
  listStyle: 'none',
  '&:hover': { backgroundColor: 'var(--row-hover)' },
})

const accordionHeadingStyle = css({
  margin: 0,
  fontSize: '1.05rem',
  fontWeight: 700,
  color: 'var(--ink)',
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.45rem',
})

const accordionChevronStyle = css({
  fontSize: '0.78rem',
  color: 'var(--muted)',
})

const accordionBodyStyle = css({
  padding: '0.9rem 1.25rem 1.2rem',
  borderTop: '1px solid var(--line)',
})

export interface DataTableSectionProps {
  headingId: string
  title: string
  count: number
  caption: string
  columns: readonly string[]
  emptyMessage: string
  defaultOpen?: boolean
  children?: RemixNode
}

export function DataTableSection(handle: Handle<DataTableSectionProps>) {
  return () => {
    let {
      headingId,
      title,
      count,
      caption,
      columns,
      emptyMessage,
      defaultOpen = true,
      children,
    } = handle.props

    return (
      <section mix={[panelCardStyle, accordionPanelStyle]}>
        <details open={defaultOpen}>
          <summary mix={accordionSummaryStyle}>
            <h2 id={headingId} mix={accordionHeadingStyle}>
              {title} <span mix={countPillStyle}>{count}</span>
            </h2>
            <span aria-hidden="true" mix={accordionChevronStyle}>&#9662;</span>
          </summary>
          <div mix={accordionBodyStyle}>
            {count === 0 ? (
              <p mix={mutedNoteStyle}>{emptyMessage}</p>
            ) : (
              <div tabIndex={0} role="region" aria-labelledby={headingId} mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <caption mix={tableCaptionStyle}>{caption}</caption>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      {columns.map((column) => (
                        <th key={column} scope="col" mix={tableThStyle}>
                          {column}
                        </th>
                      ))}
                    </tr>
                  </thead>
                  <tbody>{children}</tbody>
                </table>
              </div>
            )}
          </div>
        </details>
      </section>
    )
  }
}
