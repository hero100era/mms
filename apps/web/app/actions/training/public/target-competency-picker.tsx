import { clientEntry, css, on } from 'remix/component'
import type { Handle } from 'remix/component'
import type {
  QualMatrixCellRule,
  QualMatrixColumn,
  QualMatrixLevel,
  QualMatrixRow,
  QualMatrixSection,
} from '@mms/pgrst-client'

export interface TargetCompetencyPickerProps {
  matrixRows: QualMatrixRow[]
  matrixColumns: QualMatrixColumn[]
  matrixCellRules: QualMatrixCellRule[]
  cancelHref: string
}

interface SelectedTarget {
  key: string
  section: QualMatrixSection
  rowCode: string
  rowLabel: string
  colCode: string
  colLabel: string
  level: QualMatrixLevel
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
    title: 'Classification Ship-Type Surveys',
    rowHeader: 'Vessel Group',
  },
  {
    key: 'class_module',
    section: 'class_module',
    title: 'Classification Specialized Modules',
    rowHeader: 'Module',
  },
  {
    key: 'statutory',
    section: 'statutory',
    title: 'Statutory Convention Surveys',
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

const layoutGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(0, 1.65fr) minmax(19rem, 1fr)',
  gap: '1.15rem',
  alignItems: 'start',
  '@media (max-width: 980px)': {
    gridTemplateColumns: '1fr',
  },
})

const leftColumnStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '1rem',
  minWidth: 0,
})

const rightColumnStyle = css({
  position: 'sticky',
  top: '1rem',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.85rem',
  padding: '1rem 1.05rem',
  borderRadius: '10px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  boxShadow: '0 4px 14px rgba(15, 23, 42, 0.05)',
})

const toolbarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem',
  padding: '0.75rem 0.9rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
})

const levelControlStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.5rem',
  flexWrap: 'wrap',
})

const labelInlineStyle = css({
  fontSize: '0.82rem',
  fontWeight: 700,
  color: 'var(--ink)',
})

const selectStyle = css({
  padding: '0.35rem 0.6rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.84rem',
  fontWeight: 600,
})

const legendRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.65rem',
  alignItems: 'center',
  fontSize: '0.76rem',
  color: 'var(--muted)',
})

const legendItemStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.3rem',
})

const naSwatchStyle = css({
  display: 'inline-block',
  width: '1.05rem',
  height: '0.8rem',
  borderRadius: '3px',
  border: '1px solid #cbd5e1',
  backgroundImage:
    'repeating-linear-gradient(-45deg, #f1f5f9, #f1f5f9 4px, #cbd5e1 4px, #cbd5e1 5px)',
})

const tableCardStyle = css({
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
  overflow: 'hidden',
})

const tableCardHeaderStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  padding: '0.6rem 0.85rem',
  backgroundColor: 'var(--panel-subtle)',
  borderBottom: '1px solid var(--line)',
})

const tableCardTitleStyle = css({
  margin: 0,
  fontSize: '0.88rem',
  fontWeight: 700,
  color: 'var(--ink)',
})

const tableWrapStyle = css({
  overflowX: 'auto',
})

const matrixTableStyle = css({
  width: '100%',
  borderCollapse: 'collapse',
  fontSize: '0.82rem',
})

const thGroupStyle = css({
  background: '#f1f5f9',
  color: '#0f172a',
  fontWeight: 700,
  textAlign: 'center',
  padding: '0.4rem 0.5rem',
  borderBottom: '1px solid var(--line)',
  borderLeft: '1px solid var(--line)',
  fontSize: '0.74rem',
  textTransform: 'uppercase',
  letterSpacing: '0.03em',
})

const thColStyle = css({
  background: '#f8fafc',
  color: '#334155',
  fontWeight: 600,
  textAlign: 'center',
  padding: '0.42rem 0.45rem',
  borderBottom: '1px solid var(--line)',
  borderLeft: '1px solid var(--line)',
  fontSize: '0.75rem',
  whiteSpace: 'nowrap',
})

const thRowHeaderStyle = css({
  background: '#f8fafc',
  color: '#0f172a',
  fontWeight: 700,
  textAlign: 'left',
  padding: '0.42rem 0.65rem',
  borderBottom: '1px solid var(--line)',
  minWidth: '9.5rem',
  fontSize: '0.76rem',
})

const tdRowLabelStyle = css({
  padding: '0.35rem 0.65rem',
  borderBottom: '1px solid var(--line)',
  background: '#ffffff',
  verticalAlign: 'middle',
})

const rowHeaderInnerStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.45rem',
})

const rowLabelTextStyle = css({
  fontWeight: 600,
  color: '#0f172a',
  whiteSpace: 'nowrap',
})

const rowToggleBtnStyle = css({
  padding: '0.12rem 0.4rem',
  borderRadius: '4px',
  border: '1px solid #cbd5e1',
  background: '#f8fafc',
  color: '#475569',
  fontSize: '0.68rem',
  fontWeight: 600,
  cursor: 'pointer',
  '&:hover': {
    background: '#e2e8f0',
    color: '#0f172a',
  },
})

const tdCellStyle = css({
  padding: '0.26rem',
  borderBottom: '1px solid var(--line)',
  borderLeft: '1px solid var(--line)',
  textAlign: 'center',
  verticalAlign: 'middle',
  minWidth: '4.4rem',
})

const tdNaCellStyle = css({
  padding: '0.26rem',
  borderBottom: '1px solid var(--line)',
  borderLeft: '1px solid var(--line)',
  textAlign: 'center',
  verticalAlign: 'middle',
  color: '#94a3b8',
  fontSize: '0.7rem',
  fontWeight: 600,
  backgroundImage:
    'repeating-linear-gradient(-45deg, #f1f5f9, #f1f5f9 5px, #e2e8f0 5px, #e2e8f0 6px)',
})

const cellBtnBase = {
  width: '100%',
  minHeight: '2rem',
  padding: '0.2rem 0.35rem',
  borderRadius: '6px',
  cursor: 'pointer',
  fontSize: '0.78rem',
  fontWeight: 700,
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  transition: 'background-color 120ms ease, border-color 120ms ease',
}

const cellBtnIdleStyle = css({
  ...cellBtnBase,
  border: '1px dashed #cbd5e1',
  backgroundColor: '#ffffff',
  color: '#64748b',
  '&:hover': {
    borderColor: 'var(--accent)',
    backgroundColor: '#eff6ff',
    color: 'var(--accent)',
  },
})

const cellBtnSelectedStyles: Record<QualMatrixLevel, ReturnType<typeof css>> = {
  T: css({
    ...cellBtnBase,
    border: '1px solid #f59e0b',
    backgroundColor: '#fef3c7',
    color: '#92400e',
  }),
  Q: css({
    ...cellBtnBase,
    border: '1px solid #16a34a',
    backgroundColor: '#dcfce7',
    color: '#166534',
  }),
  L: css({
    ...cellBtnBase,
    border: '1px solid #2563eb',
    backgroundColor: '#dbeafe',
    color: '#1e3a8a',
  }),
}

const pillBase = {
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minWidth: '1.45rem',
  padding: '0.08rem 0.36rem',
  borderRadius: '999px',
  fontSize: '0.7rem',
  fontWeight: 700,
}

const levelPillStyles: Record<QualMatrixLevel, ReturnType<typeof css>> = {
  T: css({ ...pillBase, background: '#fef3c7', color: '#92400e', border: '1px solid #f59e0b' }),
  Q: css({ ...pillBase, background: '#dcfce7', color: '#166534', border: '1px solid #22c55e' }),
  L: css({ ...pillBase, background: '#dbeafe', color: '#1e3a8a', border: '1px solid #3b82f6' }),
}

const rightHeaderStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
})

const rightTitleStyle = css({
  margin: 0,
  fontSize: '0.96rem',
  fontWeight: 700,
  color: 'var(--ink)',
  display: 'flex',
  alignItems: 'center',
  gap: '0.45rem',
})

const countBadgeStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  padding: '0.14rem 0.55rem',
  borderRadius: '999px',
  fontSize: '0.75rem',
  fontWeight: 700,
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
  color: 'var(--ink)',
})

const clearBtnStyle = css({
  padding: '0.2rem 0.55rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'transparent',
  color: 'var(--muted)',
  fontSize: '0.76rem',
  fontWeight: 600,
  cursor: 'pointer',
  '&:hover': {
    color: 'var(--danger-ink)',
    borderColor: 'var(--danger-line)',
    backgroundColor: 'var(--danger-bg)',
  },
})

const stackListStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.5rem',
  maxHeight: '26rem',
  overflowY: 'auto',
  paddingRight: '0.15rem',
})

const stackCardStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.55rem',
  padding: '0.55rem 0.7rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

const stackCardInfoStyle = css({
  minWidth: 0,
  display: 'flex',
  flexDirection: 'column',
  gap: '0.15rem',
})

const stackCardTopStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.35rem',
  flexWrap: 'wrap',
  fontSize: '0.82rem',
  fontWeight: 700,
  color: 'var(--ink)',
})

const sectionTagStyle = css({
  display: 'inline-block',
  padding: '0.05rem 0.38rem',
  borderRadius: '4px',
  fontSize: '0.68rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  backgroundColor: '#e2e8f0',
  color: '#334155',
})

const stackCardColStyle = css({
  fontSize: '0.77rem',
  color: 'var(--muted)',
})

const stackCardControlsStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.35rem',
  flexShrink: 0,
})

const itemLevelSelectStyle = css({
  padding: '0.2rem 0.35rem',
  borderRadius: '5px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.76rem',
  fontWeight: 700,
})

const removeBtnStyle = css({
  width: '1.65rem',
  height: '1.65rem',
  borderRadius: '5px',
  border: '1px solid var(--danger-line)',
  backgroundColor: 'var(--danger-bg)',
  color: 'var(--danger-ink)',
  fontSize: '0.9rem',
  fontWeight: 700,
  lineHeight: 1,
  cursor: 'pointer',
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
})

const emptyBoxStyle = css({
  padding: '1.25rem 0.9rem',
  borderRadius: '8px',
  border: '1px dashed var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--muted)',
  fontSize: '0.83rem',
  textAlign: 'center',
})

const fourEyesBoxStyle = css({
  padding: '0.7rem 0.8rem',
  borderRadius: '8px',
  border: '1px solid var(--accent)',
  backgroundColor: 'var(--panel-subtle)',
  fontSize: '0.79rem',
  color: 'var(--ink)',
})

const submitBtnStyle = css({
  width: '100%',
  padding: '0.65rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--accent)',
  backgroundColor: 'var(--accent)',
  color: '#ffffff',
  fontSize: '0.9rem',
  fontWeight: 700,
  cursor: 'pointer',
  textAlign: 'center',
  '&:disabled': {
    opacity: 0.55,
    cursor: 'not-allowed',
  },
})

const cancelLinkStyle = css({
  display: 'block',
  width: '100%',
  padding: '0.5rem 0.85rem',
  borderRadius: '8px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.84rem',
  fontWeight: 600,
  textAlign: 'center',
  textDecoration: 'none',
})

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

function formatColFullLabel(col: QualMatrixColumn): string {
  return col.group_label ? `${col.group_label}: ${col.label}` : col.label
}

function badgeForTarget(item: SelectedTarget): string {
  if (item.section === 'technical') {
    if (AUDITOR_ROW_CODES.has(item.rowCode)) return 'Auditor'
    if (item.rowCode.startsWith('PA_')) return 'Plan Approval'
    return 'Technical'
  }
  if (item.section === 'class') return 'Class'
  if (item.section === 'class_module') return 'Module'
  return 'Statutory'
}

export const TargetCompetencyPicker = clientEntry(
  import.meta.url,
  function TargetCompetencyPicker(handle: Handle<TargetCompetencyPickerProps>) {
    let defaultLevel: QualMatrixLevel = 'Q'
    let selectedMap = new Map<string, SelectedTarget>()

    return () => {
      let { matrixRows, matrixColumns, matrixCellRules, cancelHref } = handle.props

      let ruleMap = new Map<string, { is_applicable: boolean; note: string | null }>()
      for (let rule of matrixCellRules) {
        ruleMap.set(`${rule.row_code}:${rule.col_code}`, {
          is_applicable: rule.is_applicable,
          note: rule.note,
        })
      }

      function toggleCell(row: QualMatrixRow, col: QualMatrixColumn) {
        let key = `${row.code}:${col.code}`
        if (selectedMap.has(key)) {
          selectedMap.delete(key)
        } else {
          selectedMap.set(key, {
            key,
            section: row.section,
            rowCode: row.code,
            rowLabel: row.label,
            colCode: col.code,
            colLabel: formatColFullLabel(col),
            level: defaultLevel,
          })
        }
        handle.update()
      }

      function toggleRow(row: QualMatrixRow, cols: QualMatrixColumn[]) {
        let applicableCols = cols.filter((col) => {
          let rule = ruleMap.get(`${row.code}:${col.code}`)
          return rule ? rule.is_applicable : true
        })
        let allSelected =
          applicableCols.length > 0 &&
          applicableCols.every((col) => selectedMap.has(`${row.code}:${col.code}`))
        if (allSelected) {
          for (let col of applicableCols) {
            selectedMap.delete(`${row.code}:${col.code}`)
          }
        } else {
          for (let col of applicableCols) {
            let key = `${row.code}:${col.code}`
            if (!selectedMap.has(key)) {
              selectedMap.set(key, {
                key,
                section: row.section,
                rowCode: row.code,
                rowLabel: row.label,
                colCode: col.code,
                colLabel: formatColFullLabel(col),
                level: defaultLevel,
              })
            }
          }
        }
        handle.update()
      }

      function setItemLevel(key: string, nextLevel: QualMatrixLevel) {
        let item = selectedMap.get(key)
        if (!item) return
        selectedMap.set(key, { ...item, level: nextLevel })
        handle.update()
      }

      function removeItem(key: string) {
        selectedMap.delete(key)
        handle.update()
      }

      function clearAll() {
        selectedMap.clear()
        handle.update()
      }

      let selectedList = Array.from(selectedMap.values())

      return (
        <div mix={layoutGridStyle}>
          <div mix={leftColumnStyle}>
            <div mix={toolbarStyle}>
              <div mix={levelControlStyle}>
                <label htmlFor="picker-default-level" mix={labelInlineStyle}>
                  Default Target Level:
                </label>
                <select
                  id="picker-default-level"
                  value={defaultLevel}
                  mix={[
                    selectStyle,
                    on('change', (e) => {
                      let val = (e.currentTarget as HTMLSelectElement).value as QualMatrixLevel
                      if (val === 'T' || val === 'Q' || val === 'L') {
                        defaultLevel = val
                        handle.update()
                      }
                    }),
                  ]}
                >
                  <option value="Q">Q — Qualified (Independent)</option>
                  <option value="L">L — Lead / Witness</option>
                  <option value="T">T — Trainee (Supervised)</option>
                </select>
              </div>
              <div mix={legendRowStyle}>
                <span mix={legendItemStyle}>
                  <span mix={levelPillStyles.T}>T</span> Trainee
                </span>
                <span mix={legendItemStyle}>
                  <span mix={levelPillStyles.Q}>Q</span> Qualified
                </span>
                <span mix={legendItemStyle}>
                  <span mix={levelPillStyles.L}>L</span> Lead
                </span>
                <span mix={legendItemStyle}>
                  <span mix={naSwatchStyle} /> N/A
                </span>
              </div>
            </div>

            {SECTION_META.map((sec) => {
              let rows = matrixRows.filter(
                (r) => r.section === sec.section && (!sec.rowFilter || sec.rowFilter(r)),
              )
              let cols = matrixColumns
                .filter((c) => c.section === sec.section)
                .sort((a, b) => a.sort_order - b.sort_order)
              if (rows.length === 0 || cols.length === 0) return null
              let hasGroups = cols.some((c) => Boolean(c.group_label))
              let groups = hasGroups ? buildGroupSpans(cols) : []
              let rowCodeSet = new Set(rows.map((r) => r.code))
              let sectionSelectedCount = selectedList.filter((item) => rowCodeSet.has(item.rowCode)).length

              return (
                <div key={sec.key} mix={tableCardStyle}>
                  <div mix={tableCardHeaderStyle}>
                    <h4 mix={tableCardTitleStyle}>{sec.title}</h4>
                    {sectionSelectedCount > 0 ? (
                      <span mix={countBadgeStyle}>{sectionSelectedCount} selected</span>
                    ) : null}
                  </div>
                  <div mix={tableWrapStyle}>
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
                          {!hasGroups ? <th mix={thRowHeaderStyle}>{sec.rowHeader}</th> : null}
                          {cols.map((col) => (
                            <th key={col.code} mix={thColStyle} title={formatColFullLabel(col)}>
                              {col.label}
                            </th>
                          ))}
                        </tr>
                      </thead>
                      <tbody>
                        {rows.map((row) => {
                          let applicableCols = cols.filter((col) => {
                            let rule = ruleMap.get(`${row.code}:${col.code}`)
                            return rule ? rule.is_applicable : true
                          })
                          let allRowSelected =
                            applicableCols.length > 0 &&
                            applicableCols.every((col) => selectedMap.has(`${row.code}:${col.code}`))

                          return (
                            <tr key={row.code}>
                              <td mix={tdRowLabelStyle} title={row.description ?? row.label}>
                                <div mix={rowHeaderInnerStyle}>
                                  <span mix={rowLabelTextStyle}>{row.label}</span>
                                  <button
                                    type="button"
                                    title={allRowSelected ? `Clear all ${row.label} cells` : `Select all applicable ${row.label} cells`}
                                    mix={[
                                      rowToggleBtnStyle,
                                      on('click', () => {
                                        toggleRow(row, cols)
                                      }),
                                    ]}
                                  >
                                    {allRowSelected ? 'Clear' : 'All'}
                                  </button>
                                </div>
                              </td>
                              {cols.map((col) => {
                                let key = `${row.code}:${col.code}`
                                let rule = ruleMap.get(key)
                                let applicable = rule ? rule.is_applicable : true
                                let picked = selectedMap.get(key)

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

                                return (
                                  <td key={col.code} mix={tdCellStyle}>
                                    <button
                                      type="button"
                                      aria-pressed={Boolean(picked)}
                                      aria-label={`${row.label} — ${formatColFullLabel(col)}`}
                                      title={
                                        picked
                                          ? `Selected (${picked.level}) — click to remove`
                                          : `Click to add ${row.label} (${formatColFullLabel(col)}) as ${defaultLevel}`
                                      }
                                      mix={[
                                        picked ? cellBtnSelectedStyles[picked.level] : cellBtnIdleStyle,
                                        on('click', () => {
                                          toggleCell(row, col)
                                        }),
                                      ]}
                                    >
                                      {picked ? picked.level : '+'}
                                    </button>
                                  </td>
                                )
                              })}
                            </tr>
                          )
                        })}
                      </tbody>
                    </table>
                  </div>
                </div>
              )
            })}
          </div>

          <aside mix={rightColumnStyle} aria-label="Selected target competencies">
            <div mix={rightHeaderStyle}>
              <h3 mix={rightTitleStyle}>
                Selected Competencies
                <span mix={countBadgeStyle}>{selectedList.length}</span>
              </h3>
              {selectedList.length > 0 ? (
                <button
                  type="button"
                  mix={[
                    clearBtnStyle,
                    on('click', () => {
                      clearAll()
                    }),
                  ]}
                >
                  Clear All
                </button>
              ) : null}
            </div>

            {selectedList.length === 0 ? (
              <div mix={emptyBoxStyle}>
                Click any applicable cell (<strong>+</strong>) in the competency tables on the left to stack target
                competencies here.
              </div>
            ) : (
              <div mix={stackListStyle}>
                {selectedList.map((item) => (
                  <div key={item.key} mix={stackCardStyle}>
                    <input type="hidden" name={`cell__${item.rowCode}__${item.colCode}`} value={item.level} />
                    <div mix={stackCardInfoStyle}>
                      <div mix={stackCardTopStyle}>
                        <span mix={sectionTagStyle}>{badgeForTarget(item)}</span>
                        <span>{item.rowLabel}</span>
                      </div>
                      <div mix={stackCardColStyle}>{item.colLabel}</div>
                    </div>
                    <div mix={stackCardControlsStyle}>
                      <select
                        aria-label={`Target level for ${item.rowLabel} ${item.colLabel}`}
                        value={item.level}
                        mix={[
                          itemLevelSelectStyle,
                          on('change', (e) => {
                            let val = (e.currentTarget as HTMLSelectElement).value as QualMatrixLevel
                            if (val === 'T' || val === 'Q' || val === 'L') {
                              setItemLevel(item.key, val)
                            }
                          }),
                        ]}
                      >
                        <option value="T">T</option>
                        <option value="Q">Q</option>
                        <option value="L">L</option>
                      </select>
                      <button
                        type="button"
                        aria-label={`Remove ${item.rowLabel} ${item.colLabel}`}
                        title="Remove"
                        mix={[
                          removeBtnStyle,
                          on('click', () => {
                            removeItem(item.key)
                          }),
                        ]}
                      >
                        ×
                      </button>
                    </div>
                  </div>
                ))}
              </div>
            )}

            <div mix={fourEyesBoxStyle}>
              <strong>Four-Eyes Control:</strong> Submitting creates this plan in <strong>Pending Approval</strong>{' '}
              status. A second authorized officer must approve it before examinations or tutor sign-offs begin.
            </div>

            <button
              type="submit"
              mix={submitBtnStyle}
              disabled={selectedList.length === 0}
            >
              {selectedList.length > 0
                ? `Submit Training Plan (${selectedList.length} ${selectedList.length === 1 ? 'Competency' : 'Competencies'})`
                : 'Select at Least One Competency'}
            </button>

            <a href={cancelHref} mix={cancelLinkStyle}>
              Cancel &amp; Back to Inbox
            </a>
          </aside>
        </div>
      )
    }
  },
)
