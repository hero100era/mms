// The read-only tables on the vessel detail page share the same shell: a titled
// panel, a count pill, an empty state, and a keyboard-focusable scroll region with a
// caption and column headers. The rows are the part that differs, so callers pass them
// as children. This keeps the accessibility scaffolding in one reviewed place.
import type { Handle, RemixNode } from 'remix/component'

import {
  countPillStyle,
  dataTableStyle,
  mutedNoteStyle,
  panelCardStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  tableCaptionStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableThStyle,
} from '../../theme.ts'

export interface DataTableSectionProps {
  headingId: string
  title: string
  count: number
  caption: string
  columns: readonly string[]
  emptyMessage: string
  children?: RemixNode
}

export function DataTableSection(handle: Handle<DataTableSectionProps>) {
  return () => {
    let { headingId, title, count, caption, columns, emptyMessage, children } = handle.props

    return (
      <section mix={panelCardStyle}>
        <div mix={sectionHeaderRowStyle}>
          <h2 id={headingId} mix={sectionTitleStyle}>
            {title} <span mix={countPillStyle}>{count}</span>
          </h2>
        </div>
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
      </section>
    )
  }
}
