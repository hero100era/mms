import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  QualMatrixColumn,
  QualMatrixLevel,
  QualMatrixRow,
  QualMatrixSection,
  StaffMatrixGridData,
} from '@mms/pgrst-client'

const gridStackStyle = css({
  display: 'grid',
  gap: '1.25rem',
  marginTop: '0.75rem',
})

const gridTitleStyle = css({
  fontSize: '0.95rem',
  fontWeight: 700,
  color: 'var(--ink)',
  margin: '0 0 0.45rem 0',
})

const matrixTableWrapStyle = css({
  overflowX: 'auto',
  border: '1px solid var(--border)',
  borderRadius: '0.5rem',
  background: 'var(--surface)',
})

const matrixTableStyle = css({
  width: '100%',
  borderCollapse: 'collapse',
  fontSize: '0.84rem',
})

const thGroupStyle = css({
  background: '#f1f5f9',
  color: '#0f172a',
  fontWeight: 700,
  textAlign: 'center',
  padding: '0.45rem 0.6rem',
  borderBottom: '1px solid var(--border)',
  borderLeft: '1px solid var(--border)',
  fontSize: '0.78rem',
  textTransform: 'uppercase',
  letterSpacing: '0.03em',
})

const thColStyle = css({
  background: '#f8fafc',
  color: '#334155',
  fontWeight: 600,
  textAlign: 'center',
  padding: '0.45rem 0.55rem',
  borderBottom: '1px solid var(--border)',
  borderLeft: '1px solid var(--border)',
  fontSize: '0.78rem',
  whiteSpace: 'nowrap',
})

const thRowHeaderStyle = css({
  background: '#f8fafc',
  color: '#0f172a',
  fontWeight: 700,
  textAlign: 'left',
  padding: '0.45rem 0.7rem',
  borderBottom: '1px solid var(--border)',
  minWidth: '10.5rem',
})

const tdRowLabelStyle = css({
  padding: '0.42rem 0.7rem',
  borderBottom: '1px solid var(--border)',
  fontWeight: 600,
  color: '#0f172a',
  background: '#ffffff',
  whiteSpace: 'nowrap',
})

const tdRowDescStyle = css({
  display: 'block',
  fontSize: '0.72rem',
  fontWeight: 400,
  color: 'var(--ink-muted)',
  whiteSpace: 'normal',
})

const tdCellStyle = css({
  padding: '0.32rem 0.45rem',
  borderBottom: '1px solid var(--border)',
  borderLeft: '1px solid var(--border)',
  textAlign: 'center',
  verticalAlign: 'middle',
  minWidth: '5.5rem',
})

const tdNaCellStyle = css({
  padding: '0.32rem 0.45rem',
  borderBottom: '1px solid var(--border)',
  borderLeft: '1px solid var(--border)',
  textAlign: 'center',
  verticalAlign: 'middle',
  color: '#94a3b8',
  fontSize: '0.72rem',
  fontWeight: 600,
  backgroundImage:
    'repeating-linear-gradient(-45deg, #f1f5f9, #f1f5f9 5px, #e2e8f0 5px, #e2e8f0 6px)',
})

const cellSelectStyle = css({
  width: '100%',
  minWidth: '4.2rem',
  padding: '0.24rem 0.32rem',
  borderRadius: '0.35rem',
  border: '1px solid #cbd5e1',
  fontSize: '0.8rem',
  fontWeight: 600,
  textAlign: 'center',
  background: '#ffffff',
  color: '#0f172a',
})

const levelPillBase = {
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minWidth: '1.85rem',
  padding: '0.14rem 0.45rem',
  borderRadius: '999px',
  fontSize: '0.76rem',
  fontWeight: 700,
}

const levelPillStyles: Record<QualMatrixLevel, ReturnType<typeof css>> = {
  T: css({ ...levelPillBase, background: '#fef3c7', color: '#92400e', border: '1px solid #f59e0b' }),
  Q: css({ ...levelPillBase, background: '#dcfce7', color: '#166534', border: '1px solid #22c55e' }),
  L: css({ ...levelPillBase, background: '#dbeafe', color: '#1e3a8a', border: '1px solid #3b82f6' }),
}

const emptyDashStyle = css({
  color: '#94a3b8',
  fontSize: '0.8rem',
})

const practicalTinyStyle = css({
  display: 'block',
  marginTop: '0.15rem',
  fontSize: '0.68rem',
  color: '#475569',
})

const legendRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.85rem',
  alignItems: 'center',
  fontSize: '0.8rem',
  color: 'var(--ink-muted)',
})

const legendItemStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.35rem',
})

const naSwatchStyle = css({
  display: 'inline-block',
  width: '1.25rem',
  height: '0.9rem',
  borderRadius: '0.2rem',
  border: '1px solid #cbd5e1',
  backgroundImage:
    'repeating-linear-gradient(-45deg, #f1f5f9, #f1f5f9 4px, #cbd5e1 4px, #cbd5e1 5px)',
})

export interface QualificationMatrixGridProps {
  matrix: StaffMatrixGridData
  editable?: boolean
  showDescriptions?: boolean
}

const AUDITOR_ROW_CODES = new Set(['ISM', 'ISPS', 'MLC'])

const SECTION_META: Array<{
  key: string
  section: QualMatrixSection
  title: string
  rowHeader: string
  rowFilter?: (row: QualMatrixRow) => boolean
}> = [
  {
    key: 'class',
    section: 'class',
    title: 'Class',
    rowHeader: 'Vessel Group',
  },
  {
    key: 'class_module',
    section: 'class_module',
    title: 'Class Specific Modules',
    rowHeader: 'Module',
  },
  {
    key: 'statutory',
    section: 'statutory',
    title: 'Statutory',
    rowHeader: 'Statutory Code',
  },
  {
    key: 'auditor',
    section: 'technical',
    title: 'Auditor Qualification',
    rowHeader: 'Audit Code',
    rowFilter: (row) => AUDITOR_ROW_CODES.has(row.code),
  },
  {
    key: 'plan_approval',
    section: 'technical',
    title: 'Plan Approval Qualification',
    rowHeader: 'App. 2 Module',
    rowFilter: (row) => row.code.startsWith('PA_'),
  },
  {
    key: 'technical_other',
    section: 'technical',
    title: 'Other Technical Authorizations',
    rowHeader: 'Scope',
    rowFilter: (row) => !AUDITOR_ROW_CODES.has(row.code) && !row.code.startsWith('PA_'),
  },
]

function buildGroupSpans(cols: QualMatrixColumn[]): Array<{ label: string; span: number }> {
  let groups: Array<{ label: string; span: number }> = []
  for (let col of cols) {
    let label = col.group_label ?? ''
    let last = groups[groups.length - 1]
    if (last && last.label === label) {
      last.span += 1
    } else {
      groups.push({ label, span: 1 })
    }
  }
  return groups
}

export function QualificationMatrixGrid(handle: Handle<QualificationMatrixGridProps>) {
  return () => {
    let { matrix, editable = false, showDescriptions = false } = handle.props

    let ruleMap = new Map<string, { is_applicable: boolean; note: string | null }>()
    for (let r of matrix.cellRules) {
      ruleMap.set(`${r.row_code}:${r.col_code}`, { is_applicable: r.is_applicable, note: r.note })
    }

    let entryMap = new Map<string, { level: QualMatrixLevel; basis_type: string; valid_until: string | null }>()
    for (let e of matrix.entries) {
      entryMap.set(`${e.row_code}:${e.col_code}`, {
        level: e.level,
        basis_type: e.basis_type,
        valid_until: e.valid_until,
      })
    }

    let practicalMap = new Map<string, number>()
    for (let pc of matrix.practicalCounts ?? []) {
      let key = `${pc.row_code}:${pc.col_code ?? '*'}`
      practicalMap.set(key, (practicalMap.get(key) ?? 0) + pc.signed_off_count)
    }

    return (
      <div mix={gridStackStyle}>
        <div mix={legendRowStyle}>
          <span mix={legendItemStyle}>
            <span mix={levelPillStyles.T}>T</span> Trainee (Under Supervision)
          </span>
          <span mix={legendItemStyle}>
            <span mix={levelPillStyles.Q}>Q</span> Qualified
          </span>
          <span mix={legendItemStyle}>
            <span mix={levelPillStyles.L}>L</span> Lead / Authorized to Witness
          </span>
          <span mix={legendItemStyle}>
            <span mix={naSwatchStyle} /> N/A (Not Applicable under IMO HSSC)
          </span>
        </div>

        {SECTION_META.map((sec) => {
          let rows: QualMatrixRow[] = matrix.rows.filter(
            (r) => r.section === sec.section && (!sec.rowFilter || sec.rowFilter(r)),
          )
          let cols: QualMatrixColumn[] = matrix.columns.filter((c) => c.section === sec.section)
          if (rows.length === 0 || cols.length === 0) return null
          let hasGroups = cols.some((c) => Boolean(c.group_label))
          let groups = hasGroups ? buildGroupSpans(cols) : []

          return (
            <div key={sec.key}>
              <h3 mix={gridTitleStyle}>{sec.title}</h3>
              <div mix={matrixTableWrapStyle}>
                <table mix={matrixTableStyle}>
                  <thead>
                    {hasGroups ? (
                      <tr>
                        <th mix={thRowHeaderStyle} rowSpan={2}>
                          {sec.rowHeader}
                        </th>
                        {groups.map((g, idx) => (
                          <th key={`${g.label}-${idx}`} mix={thGroupStyle} colSpan={g.span}>
                            {g.label}
                          </th>
                        ))}
                      </tr>
                    ) : null}
                    <tr>
                      {!hasGroups ? (
                        <th mix={thRowHeaderStyle}>{sec.rowHeader}</th>
                      ) : null}
                      {cols.map((col) => (
                        <th key={col.code} mix={thColStyle}>
                          {col.label}
                        </th>
                      ))}
                    </tr>
                  </thead>
                  <tbody>
                    {rows.map((row) => (
                      <tr key={row.code}>
                        <td mix={tdRowLabelStyle}>
                          {row.label}
                          {showDescriptions && row.description ? (
                            <span mix={tdRowDescStyle}>{row.description}</span>
                          ) : null}
                        </td>
                        {cols.map((col) => {
                          let key = `${row.code}:${col.code}`
                          let rule = ruleMap.get(key)
                          let applicable = rule ? rule.is_applicable : true
                          let entry = entryMap.get(key)
                          let practicalCount =
                            (practicalMap.get(key) ?? 0) + (practicalMap.get(`${row.code}:*`) ?? 0)

                          if (!applicable) {
                            return (
                              <td
                                key={col.code}
                                mix={tdNaCellStyle}
                                title={rule?.note ?? 'Not applicable under IMO HSSC'}
                              >
                                N/A
                              </td>
                            )
                          }

                          if (editable) {
                            return (
                              <td key={col.code} mix={tdCellStyle} title={rule?.note ?? undefined}>
                                <select
                                  mix={cellSelectStyle}
                                  name={`cell__${row.code}__${col.code}`}
                                  aria-label={`${row.label} ${col.label}`}
                                  defaultValue={entry?.level ?? ''}
                                >
                                  <option value="">—</option>
                                  <option value="T">T</option>
                                  <option value="Q">Q</option>
                                  <option value="L">L</option>
                                </select>
                                {practicalCount > 0 ? (
                                  <span mix={practicalTinyStyle} title="Signed-off practical logs">
                                    {practicalCount} prac
                                  </span>
                                ) : null}
                              </td>
                            )
                          }

                          return (
                            <td key={col.code} mix={tdCellStyle} title={rule?.note ?? undefined}>
                              {entry ? (
                                <span mix={levelPillStyles[entry.level]}>{entry.level}</span>
                              ) : (
                                <span mix={emptyDashStyle}>—</span>
                              )}
                            </td>
                          )
                        })}
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </div>
          )
        })}
      </div>
    )
  }
}
