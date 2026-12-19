import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { ShipBreakdownSurveyItemRow } from '@mms/pgrst-client'

import { routes } from '../../../../routes.ts'
import {
  actionGroupStyle,
  alertBannerStyle,
  badgeToneStyles,
  compactActionLinkStyle,
  compactDangerButtonStyle,
  compactSecondaryButtonStyle,
  countPillStyle,
  dataTableStyle,
  emptyStateStyle,
  fieldGroupStyle,
  fieldLabelStyle,
  formGridStyle,
  hintTextStyle,
  inputFieldStyle,
  kpiCardStyle,
  kpiGridStyle,
  kpiLabelStyle,
  kpiValueStyle,
  monoTextStyle,
  mutedNoteStyle,
  panelCardStyle,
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
} from '../../../theme.ts'
import type { JobReportContinuousSurveyItem, JobReportFindingLine } from '../types.ts'

const filterBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.65rem',
  alignItems: 'flex-end',
  marginBottom: '1rem',
  padding: '0.75rem 0.9rem',
  borderRadius: '0.65rem',
  border: '1px solid var(--border-subtle)',
  backgroundColor: 'var(--panel-subtle)',
})

const filterFieldStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.25rem',
  minWidth: '9.5rem',
})

const inlineFormStyle = css({
  display: 'inline',
  margin: 0,
})

const editPanelStyle = css({
  marginBottom: '1.15rem',
  padding: '1rem',
  borderRadius: '0.75rem',
  border: '1px solid var(--accent-soft-border, var(--border-strong))',
  backgroundColor: 'var(--panel-subtle)',
})

const compactPrimaryButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  padding: '0.32rem 0.65rem',
  borderRadius: '0.45rem',
  border: '1px solid var(--accent-primary)',
  backgroundColor: 'var(--accent-primary)',
  color: '#ffffff',
  fontSize: '0.8rem',
  fontWeight: 600,
  cursor: 'pointer',
  whiteSpace: 'nowrap',
})

const warningCalloutStyle = css({
  padding: '0.75rem 0.95rem',
  borderRadius: '0.65rem',
  border: '1px solid var(--status-warning-border, #d97706)',
  backgroundColor: 'var(--status-warning-bg, #fffbeb)',
  color: 'var(--status-warning-fg, #92400e)',
  fontSize: '0.86rem',
  marginBottom: '1rem',
})

const kpiSubStyle = css({
  fontSize: '0.78rem',
  color: 'var(--ink-muted)',
  marginTop: '0.25rem',
})

const actionRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.4rem',
  alignItems: 'center',
})

export interface ContinuousSurveyPanelProps {
  csrf: string
  baseHref: string
  shipId: string | null
  reportId: string | null
  isEditable: boolean
  attendanceDate: string | null
  shipHasEspNotation: boolean
  shipHasPmsNotation: boolean
  registerItems: ShipBreakdownSurveyItemRow[]
  stagedItems: JobReportContinuousSurveyItem[]
  jobFindings: JobReportFindingLine[]
  jobDocuments: Array<{ id: string; title: string }>
  schemeFilter: string
  statusFilter: string
  searchQuery: string
  editLineId: string | null
}

type DueBucket = 'overdue' | 'due_90' | 'due_180' | 'postponed' | 'in_cycle'

function parseIsoDateUtc(dateStr: string | null | undefined): number | null {
  if (!dateStr) return null
  let m = /^(\d{4})-(\d{2})-(\d{2})/.exec(dateStr.trim())
  if (!m) return null
  return Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3]))
}

function formatDateCell(value: string | null | undefined): string {
  if (!value) return '—'
  return value.slice(0, 10)
}

function daysBetween(fromMs: number, toMs: number): number {
  return Math.round((toMs - fromMs) / 86_400_000)
}

function classifyItemDue(
  item: ShipBreakdownSurveyItemRow,
  refMs: number,
): { bucket: DueBucket; label: string; tone: keyof typeof badgeToneStyles } {
  let effectiveMs = parseIsoDateUtc(item.effective_due_date ?? item.next_due_date)
  if (effectiveMs === null) {
    return { bucket: 'in_cycle', label: 'No due date', tone: 'neutral' }
  }
  let delta = daysBetween(refMs, effectiveMs)
  if (delta < 0) {
    return { bucket: 'overdue', label: `Overdue ${Math.abs(delta)}d`, tone: 'danger' }
  }
  if (item.postponed_to) {
    return { bucket: 'postponed', label: `Postponed (${delta}d)`, tone: 'warn' }
  }
  if (delta <= 90) {
    return { bucket: 'due_90', label: `Due in ${delta}d`, tone: 'warn' }
  }
  if (delta <= 180) {
    return { bucket: 'due_180', label: `Due in ${delta}d`, tone: 'info' }
  }
  return { bucket: 'in_cycle', label: 'In Cycle', tone: 'success' }
}

function formatActionLabel(action: JobReportContinuousSurveyItem['action']): string {
  switch (action) {
    case 'credit':
      return 'Credit'
    case 'postpone':
      return 'Postpone'
    case 'defer_with_coc':
      return 'Defer (CoC)'
    case 'not_examined':
      return 'Not Examined'
  }
}

function actionTone(action: JobReportContinuousSurveyItem['action']): keyof typeof badgeToneStyles {
  switch (action) {
    case 'credit':
      return 'success'
    case 'postpone':
      return 'warn'
    case 'defer_with_coc':
      return 'danger'
    case 'not_examined':
      return 'neutral'
  }
}

function formatCreditMethod(method: string | null | undefined): string {
  switch (method) {
    case 'surveyor_open_up':
      return 'Surveyor Open-Up'
    case 'surveyor_external_running':
      return 'External / Running Test'
    case 'ce_confirmatory':
      return 'CE Confirmatory'
    case 'pms_audit':
      return 'PMS Audit (UR Z20)'
    case 'checklist_auto':
      return 'Checklist Auto'
    default:
      return '—'
  }
}

export function ContinuousSurveyPanel(handle: Handle<ContinuousSurveyPanelProps>) {
  return () => {
    let {
      csrf,
      baseHref,
      shipId,
      reportId,
      isEditable,
      attendanceDate,
      shipHasEspNotation,
      shipHasPmsNotation,
      registerItems,
      stagedItems,
      jobFindings,
      jobDocuments,
      schemeFilter,
      statusFilter,
      searchQuery,
      editLineId,
    } = handle.props
    let todayIso = new Date().toISOString().slice(0, 10)
    let refIso = attendanceDate ? attendanceDate.slice(0, 10) : todayIso
    let refMs = parseIsoDateUtc(refIso) ?? Date.now()
    let oneYearAgoMs = refMs - 365 * 86_400_000

    let stagedByItemId = new Map<string, JobReportContinuousSurveyItem>()
    for (let s of stagedItems) {
      stagedByItemId.set(s.shipBreakdownSurveyItemId, s)
    }

    let overdueCount = 0
    let due90Count = 0
    let creditedLast12m = 0
    let espChsItemsCount = 0
    for (let item of registerItems) {
      let info = classifyItemDue(item, refMs)
      if (info.bucket === 'overdue') overdueCount += 1
      if (info.bucket === 'due_90') due90Count += 1
      if (shipHasEspNotation && item.scheme === 'CHS') espChsItemsCount += 1
      let lastCredMs = parseIsoDateUtc(item.last_credited_date)
      if (lastCredMs !== null && lastCredMs >= oneYearAgoMs && lastCredMs <= refMs) {
        creditedLast12m += 1
      }
    }

    let annualSpreadPct =
      registerItems.length > 0 ? Math.round((creditedLast12m / registerItems.length) * 100) : 0
    let stagedCreditCount = stagedItems.filter((i) => i.action === 'credit').length
    let stagedPostponeCount = stagedItems.filter((i) => i.action === 'postpone').length
    let stagedDeferCount = stagedItems.filter((i) => i.action === 'defer_with_coc').length

    let returnTo = `${baseHref}?section=continuous_survey`
    let editingLine = editLineId ? stagedItems.find((i) => i.id === editLineId) ?? null : null

    let qLower = searchQuery.trim().toLowerCase()
    let filteredRegister = registerItems.filter((item) => {
      if (schemeFilter && schemeFilter !== 'all' && item.scheme !== schemeFilter) return false
      let info = classifyItemDue(item, refMs)
      if (statusFilter === 'overdue' && info.bucket !== 'overdue') return false
      if (statusFilter === 'due_90' && info.bucket !== 'overdue' && info.bucket !== 'due_90') return false
      if (
        statusFilter === 'due_180' &&
        info.bucket !== 'overdue' &&
        info.bucket !== 'due_90' &&
        info.bucket !== 'due_180'
      ) {
        return false
      }
      if (statusFilter === 'postponed' && info.bucket !== 'postponed') return false
      if (statusFilter === 'in_cycle' && info.bucket !== 'in_cycle') return false
      if (qLower) {
        let hay = `${item.node_code} ${item.node_name} ${item.survey_catalog_code} ${item.survey_catalog_name}`.toLowerCase()
        if (!hay.includes(qLower)) return false
      }
      return true
    })

    return (
      <>
        {/* ── KPI & 5-Year Cycle Compliance Strip ── */}
        <div mix={[kpiGridStyle]}>
          <div mix={[kpiCardStyle]}>
            <div mix={[kpiLabelStyle]}>Overdue Items</div>
            <div mix={[kpiValueStyle]}>{overdueCount}</div>
            <div mix={[kpiSubStyle]}>Past effective due date ({refIso})</div>
          </div>
          <div mix={[kpiCardStyle]}>
            <div mix={[kpiLabelStyle]}>Due Within 90 Days</div>
            <div mix={[kpiValueStyle]}>{due90Count}</div>
            <div mix={[kpiSubStyle]}>Upcoming CMS / CSH / Periodic window</div>
          </div>
          <div mix={[kpiCardStyle]}>
            <div mix={[kpiLabelStyle]}>In This Job Scope</div>
            <div mix={[kpiValueStyle]}>{stagedItems.length}</div>
            <div mix={[kpiSubStyle]}>
              {stagedCreditCount} Credit · {stagedPostponeCount} Postpone · {stagedDeferCount} Defer
            </div>
          </div>
          <div mix={[kpiCardStyle]}>
            <div mix={[kpiLabelStyle]}>12-Month Cycle Spread</div>
            <div mix={[kpiValueStyle]}>{annualSpreadPct}%</div>
            <div mix={[kpiSubStyle]}>
              {creditedLast12m}/{registerItems.length} credited (Target ~20%/yr)
            </div>
          </div>
        </div>

        {/* ── ESP / CHS Regulatory Advisory Banner ── */}
        {shipHasEspNotation && espChsItemsCount > 0 ? (
          <div mix={[warningCalloutStyle]}>
            <strong>ESP / CHS Rule Notice (IACS UR Z7 &amp; Z10):</strong> This vessel carries an active{' '}
            <strong>ESP</strong> notation. Continuous Hull Survey (<strong>CHS</strong>) is not permitted for ESP
            vessels ({espChsItemsCount} active CHS item{espChsItemsCount === 1 ? '' : 's'} detected); CHS crediting and
            postponement are blocked and hull items must be handled under Special Survey.
          </div>
        ) : null}

        {!reportId ? (
          <div mix={[alertBannerStyle]}>
            Open a Job Report to stage, credit, postpone, or defer Continuous Survey Items for this attendance.
          </div>
        ) : null}

        {/* ── ZONE 1: ITEMS IN THIS JOB SCOPE ── */}
        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h2 mix={[sectionTitleStyle]}>Items in This Job Scope</h2>
            <div mix={[actionGroupStyle]}>
              <span mix={[countPillStyle]}>{stagedItems.length}</span>
              {reportId && isEditable && overdueCount + due90Count > 0 ? (
                <form
                  method="post"
                  action={routes.jobReports.continuousSurveyBulkStage.href({ reportId })}
                  mix={[inlineFormStyle]}
                >
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="horizon_days" value="90" />
                  <input type="hidden" name="return_to" value={returnTo} />
                  <button type="submit" mix={[compactPrimaryButtonStyle]}>
                    + Stage Overdue &amp; Due ≤ 90d
                  </button>
                </form>
              ) : null}
            </div>
          </div>

          {/* Inline Edit Panel for Selected Staged Row */}
          {reportId && isEditable && editingLine && !editingLine.postedReportId ? (
            <div mix={[editPanelStyle]}>
              <div mix={[sectionHeaderRowStyle]}>
                <h3 mix={[sectionTitleStyle]}>
                  Edit Scope Item: <span mix={[monoTextStyle]}>{editingLine.nodeCode}</span> — {editingLine.nodeName}
                </h3>
                <a href={returnTo} mix={[compactActionLinkStyle]}>
                  Cancel
                </a>
              </div>
              <p mix={[mutedNoteStyle]}>
                {editingLine.surveyCatalogCode} — {editingLine.surveyCatalogName} ({editingLine.scheme},{' '}
                {editingLine.intervalMonths}m) · Effective Due: {formatDateCell(editingLine.effectiveDueDate)}
                {editingLine.postponementCount > 0
                  ? ` · Prior postponements: ${editingLine.postponementCount}`
                  : ''}
              </p>

              <form
                method="post"
                action={routes.jobReports.continuousSurveyUpsert.href({ reportId })}
              >
                <input type="hidden" name="_csrf" value={csrf} />
                <input
                  type="hidden"
                  name="ship_breakdown_survey_item_id"
                  value={editingLine.shipBreakdownSurveyItemId}
                />
                <input type="hidden" name="expected_row_version" value={String(editingLine.rowVersion)} />
                <input type="hidden" name="return_to" value={returnTo} />

                <div mix={[formGridStyle]}>
                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="cs-edit-action">
                      Action
                    </label>
                    <select
                      id="cs-edit-action"
                      name="action"
                      defaultValue={editingLine.action}
                      mix={[inputFieldStyle]}
                    >
                      <option value="credit">Credit Item</option>
                      <option value="postpone" disabled={editingLine.postponementCount >= 1}>
                        Postpone (Max 3 Months)
                      </option>
                      <option value="defer_with_coc">Defer with Condition of Class</option>
                      <option value="not_examined">Not Examined</option>
                    </select>
                  </div>

                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="cs-edit-method">
                      Credit Method (when crediting)
                    </label>
                    <select
                      id="cs-edit-method"
                      name="credit_method"
                      defaultValue={editingLine.creditMethod ?? 'surveyor_open_up'}
                      mix={[inputFieldStyle]}
                    >
                      <option value="surveyor_open_up">Surveyor Open-Up Examination</option>
                      <option value="surveyor_external_running">Surveyor External / Running Test</option>
                      <option value="ce_confirmatory" disabled={!editingLine.ceEligible}>
                        Chief Engineer Confirmatory{editingLine.ceEligible ? '' : ' (Not CE-Eligible)'}
                      </option>
                      <option value="pms_audit" disabled={!shipHasPmsNotation}>
                        PMS Audit Credit{shipHasPmsNotation ? '' : ' (Requires PMS Notation)'}
                      </option>
                    </select>
                  </div>

                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="cs-edit-exam-date">
                      Examination / Confirmatory Date
                    </label>
                    <input
                      id="cs-edit-exam-date"
                      type="date"
                      name="examination_date"
                      defaultValue={formatDateCell(editingLine.examinationDate) === '—' ? refIso : formatDateCell(editingLine.examinationDate)}
                      mix={[inputFieldStyle]}
                    />
                  </div>

                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="cs-edit-ce-date">
                      CE Overhaul Date (CE Confirmatory, ≤ 90d)
                    </label>
                    <input
                      id="cs-edit-ce-date"
                      type="date"
                      name="ce_overhaul_date"
                      defaultValue={editingLine.ceOverhaulDate?.slice(0, 10) ?? ''}
                      mix={[inputFieldStyle]}
                    />
                  </div>

                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="cs-edit-postpone-to">
                      Postpone Until (Max +3m from Due)
                    </label>
                    <input
                      id="cs-edit-postpone-to"
                      type="date"
                      name="postpone_to"
                      defaultValue={editingLine.postponeTo?.slice(0, 10) ?? ''}
                      mix={[inputFieldStyle]}
                    />
                  </div>

                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="cs-edit-postpone-reason">
                      Postponement Justification
                    </label>
                    <input
                      id="cs-edit-postpone-reason"
                      type="text"
                      name="postponement_reason"
                      defaultValue={editingLine.postponementReason ?? ''}
                      placeholder="General exam satisfactory; spares on order..."
                      mix={[inputFieldStyle]}
                    />
                  </div>

                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="cs-edit-finding">
                      Linked Finding / Condition of Class
                    </label>
                    <select
                      id="cs-edit-finding"
                      name="linked_finding_line_id"
                      defaultValue={editingLine.linkedFindingLineId ?? ''}
                      mix={[inputFieldStyle]}
                    >
                      <option value="">— None —</option>
                      {jobFindings.map((f) => (
                        <option key={f.id} value={f.id}>
                          [{f.findingType ?? 'F'}] {f.subject ?? f.id.slice(0, 8)}
                        </option>
                      ))}
                    </select>
                  </div>

                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="cs-edit-doc">
                      Evidence Document (CE Overhaul / Test Log)
                    </label>
                    <select
                      id="cs-edit-doc"
                      name="evidence_document_id"
                      defaultValue={editingLine.evidenceDocumentId ?? ''}
                      mix={[inputFieldStyle]}
                    >
                      <option value="">— None —</option>
                      {jobDocuments.map((d) => (
                        <option key={d.id} value={d.id}>
                          {d.title}
                        </option>
                      ))}
                    </select>
                  </div>

                  <div mix={[fieldGroupStyle]}>
                    <label mix={[fieldLabelStyle]} for="cs-edit-remarks">
                      Surveyor Remarks
                    </label>
                    <input
                      id="cs-edit-remarks"
                      type="text"
                      name="remarks"
                      defaultValue={editingLine.remarks ?? ''}
                      placeholder="Clearances, wear readings, running test result..."
                      mix={[inputFieldStyle]}
                    />
                  </div>
                </div>

                <div mix={[actionGroupStyle]}>
                  <button type="submit" mix={[compactPrimaryButtonStyle]}>
                    Save Decision
                  </button>
                  <a href={returnTo} mix={[compactActionLinkStyle]}>
                    Cancel
                  </a>
                </div>
                <p mix={[hintTextStyle]}>
                  Decisions are staged in this report and applied atomically to the vessel register on report release.
                  CE Confirmatory credits require an attached CE overhaul report and anchor the next 5-year cycle to
                  the CE overhaul date.
                </p>
              </form>
            </div>
          ) : null}

          {stagedItems.length === 0 ? (
            <div mix={[emptyStateStyle]}>
              No Continuous Survey Items are staged in this job yet. Use <strong>+ Stage Overdue &amp; Due ≤ 90d</strong>{' '}
              or add specific items from the vessel register below.
            </div>
          ) : (
            <div mix={[tableRegionStyle]}>
              <table mix={[dataTableStyle]}>
                <thead mix={[tableHeadStyle]}>
                  <tr>
                    <th mix={[tableThStyle]}>Breakdown Node &amp; Item</th>
                    <th mix={[tableThStyle]}>Scheme</th>
                    <th mix={[tableThStyle]}>Decision</th>
                    <th mix={[tableThStyle]}>Method &amp; Dates</th>
                    <th mix={[tableThStyle]}>Evidence / CoC</th>
                    <th mix={[tableThStyle]}>Actions</th>
                  </tr>
                </thead>
                <tbody>
                  {stagedItems.map((line) => (
                    <tr key={line.id} mix={[tableTrStyle]}>
                      <td mix={[tableTdBoldStyle]}>
                        <div>
                          <span mix={[monoTextStyle]}>{line.nodeCode}</span> — {line.nodeName}
                        </div>
                        <div mix={[subMetaStyle]}>
                          {line.surveyCatalogCode} — {line.surveyCatalogName}
                        </div>
                      </td>
                      <td mix={[tableTdStyle]}>
                        <span mix={[badgeToneStyles.info]}>{line.scheme}</span>
                        {line.ceEligible ? (
                          <div mix={[subMetaStyle]}>CE Eligible</div>
                        ) : null}
                      </td>
                      <td mix={[tableTdStyle]}>
                        <span mix={[badgeToneStyles[actionTone(line.action)]]}>
                          {formatActionLabel(line.action)}
                        </span>
                        {line.postedReportId ? (
                          <div mix={[subMetaStyle]}>Posted on release</div>
                        ) : null}
                      </td>
                      <td mix={[tableTdStyle]}>
                        {line.action === 'credit' ? (
                          <>
                            <div>{formatCreditMethod(line.creditMethod)}</div>
                            <div mix={[subMetaStyle]}>
                              Exam: {formatDateCell(line.examinationDate)}
                              {line.ceOverhaulDate ? ` · CE Overhaul: ${formatDateCell(line.ceOverhaulDate)}` : ''}
                            </div>
                          </>
                        ) : line.action === 'postpone' ? (
                          <>
                            <div>Postpone to {formatDateCell(line.postponeTo)}</div>
                            <div mix={[subMetaStyle]}>{line.postponementReason ?? '—'}</div>
                          </>
                        ) : (
                          <div mix={[subMetaStyle]}>{line.remarks ?? '—'}</div>
                        )}
                      </td>
                      <td mix={[tableTdStyle]}>
                        {line.evidenceDocumentTitle ? (
                          <div>Doc: {line.evidenceDocumentTitle}</div>
                        ) : null}
                        {line.linkedFindingSubject ? (
                          <div>CoC: {line.linkedFindingSubject}</div>
                        ) : null}
                        {!line.evidenceDocumentTitle && !line.linkedFindingSubject ? (
                          <span mix={[subMetaStyle]}>—</span>
                        ) : null}
                      </td>
                      <td mix={[tableTdStyle]}>
                        <div mix={[actionRowStyle]}>
                          {reportId && isEditable && !line.postedReportId ? (
                            <>
                              <a
                                href={`${returnTo}&edit_cs=${line.id}`}
                                mix={[compactActionLinkStyle]}
                              >
                                Edit
                              </a>
                              <form
                                method="post"
                                action={routes.jobReports.continuousSurveyRemove.href({ reportId })}
                                mix={[inlineFormStyle]}
                              >
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="line_id" value={line.id} />
                                <input type="hidden" name="return_to" value={returnTo} />
                                <button type="submit" mix={[compactDangerButtonStyle]}>
                                  Remove
                                </button>
                              </form>
                            </>
                          ) : (
                            <span mix={[subMetaStyle]}>—</span>
                          )}
                        </div>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>

        {/* ── ZONE 2: VESSEL CONTINUOUS SURVEY REGISTER ── */}
        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h2 mix={[sectionTitleStyle]}>Vessel Continuous Survey Register (CSM / CSH / Periodic)</h2>
            <div mix={[actionGroupStyle]}>
              <span mix={[countPillStyle]}>
                {filteredRegister.length} / {registerItems.length}
              </span>
              {shipId ? (
                <a href={routes.shipBreakdown.index.href({ id: shipId })} mix={[secondaryLinkButtonStyle]}>
                  Open Ship Breakdown &rarr;
                </a>
              ) : null}
            </div>
          </div>

          <form method="get" action={baseHref} mix={[filterBarStyle]}>
            <input type="hidden" name="section" value="continuous_survey" />
            <div mix={[filterFieldStyle]}>
              <label mix={[fieldLabelStyle]} for="cs-filter-scheme">
                Scheme
              </label>
              <select
                id="cs-filter-scheme"
                name="cs_scheme"
                defaultValue={schemeFilter || 'all'}
                mix={[inputFieldStyle]}
              >
                <option value="all">All Schemes</option>
                <option value="CMS">CMS (Machinery)</option>
                <option value="CHS">CHS (Hull)</option>
                <option value="PERIODIC">PERIODIC</option>
              </select>
            </div>
            <div mix={[filterFieldStyle]}>
              <label mix={[fieldLabelStyle]} for="cs-filter-status">
                Due Status
              </label>
              <select
                id="cs-filter-status"
                name="cs_status"
                defaultValue={statusFilter || 'all'}
                mix={[inputFieldStyle]}
              >
                <option value="all">All Statuses</option>
                <option value="overdue">Overdue Only</option>
                <option value="due_90">Overdue &amp; Due ≤ 90d</option>
                <option value="due_180">Overdue &amp; Due ≤ 180d</option>
                <option value="postponed">Postponed</option>
                <option value="in_cycle">In Cycle</option>
              </select>
            </div>
            <div mix={[filterFieldStyle]}>
              <label mix={[fieldLabelStyle]} for="cs-filter-q">
                Search Node / Item
              </label>
              <input
                id="cs-filter-q"
                type="search"
                name="cs_q"
                defaultValue={searchQuery}
                placeholder="Code or machinery name..."
                mix={[inputFieldStyle]}
              />
            </div>
            <div mix={[actionGroupStyle]}>
              <button type="submit" mix={[compactSecondaryButtonStyle]}>
                Filter
              </button>
              {schemeFilter !== 'all' || statusFilter !== 'all' || searchQuery ? (
                <a href={returnTo} mix={[compactActionLinkStyle]}>
                  Reset
                </a>
              ) : null}
            </div>
          </form>

          {filteredRegister.length === 0 ? (
            <div mix={[emptyStateStyle]}>
              {registerItems.length === 0
                ? 'No active continuous survey or breakdown survey items registered for this vessel.'
                : 'No continuous survey items match the selected filter.'}
            </div>
          ) : (
            <div mix={[tableRegionStyle]}>
              <table mix={[dataTableStyle]}>
                <thead mix={[tableHeadStyle]}>
                  <tr>
                    <th mix={[tableThStyle]}>Breakdown Node</th>
                    <th mix={[tableThStyle]}>Survey Item</th>
                    <th mix={[tableThStyle]}>Scheme</th>
                    <th mix={[tableThStyle]}>Status</th>
                    <th mix={[tableThStyle]}>Last Credited</th>
                    <th mix={[tableThStyle]}>Effective Due</th>
                    <th mix={[tableThStyle]}>Job Scope</th>
                  </tr>
                </thead>
                <tbody>
                  {filteredRegister.map((item) => {
                    let dueInfo = classifyItemDue(item, refMs)
                    let staged = stagedByItemId.get(item.id)
                    let espBlocked = shipHasEspNotation && item.scheme === 'CHS'
                    let ceEligible = Boolean(item.ce_eligible || (item.scheme === 'CMS' && item.equipment_cms_eligible))
                    return (
                      <tr key={item.id} mix={[tableTrStyle]}>
                        <td mix={[tableTdBoldStyle]}>
                          <span mix={[monoTextStyle]}>{item.node_code}</span> — {item.node_name}
                        </td>
                        <td mix={[tableTdStyle]}>
                          <div>
                            {item.survey_catalog_code} — {item.survey_catalog_name}
                          </div>
                          <div mix={[subMetaStyle]}>
                            {item.interval_months}m cycle{ceEligible ? ' · CE Eligible' : ''}
                          </div>
                        </td>
                        <td mix={[tableTdStyle]}>
                          <span mix={[badgeToneStyles.info]}>{item.scheme}</span>
                        </td>
                        <td mix={[tableTdStyle]}>
                          <span mix={[badgeToneStyles[dueInfo.tone]]}>{dueInfo.label}</span>
                        </td>
                        <td mix={[tableTdStyle]}>
                          <div>{formatDateCell(item.last_credited_date)}</div>
                          {item.last_credit_method ? (
                            <div mix={[subMetaStyle]}>{formatCreditMethod(item.last_credit_method)}</div>
                          ) : null}
                        </td>
                        <td mix={[tableTdStyle]}>
                          <div>{formatDateCell(item.effective_due_date)}</div>
                          {item.postponed_to ? (
                            <div mix={[subMetaStyle]}>
                              Next due: {formatDateCell(item.next_due_date)} (Postponed ×{item.postponement_count || 1})
                            </div>
                          ) : null}
                        </td>
                        <td mix={[tableTdStyle]}>
                          {staged ? (
                            <span mix={[badgeToneStyles[actionTone(staged.action)]]}>
                              In Job ({formatActionLabel(staged.action)})
                            </span>
                          ) : espBlocked ? (
                            <span mix={[badgeToneStyles.danger]}>CHS Blocked (ESP)</span>
                          ) : reportId && isEditable ? (
                            <form
                              method="post"
                              action={routes.jobReports.continuousSurveyUpsert.href({ reportId })}
                              mix={[inlineFormStyle]}
                            >
                              <input type="hidden" name="_csrf" value={csrf} />
                              <input type="hidden" name="ship_breakdown_survey_item_id" value={item.id} />
                              <input type="hidden" name="action" value="credit" />
                              <input type="hidden" name="credit_method" value="surveyor_open_up" />
                              <input type="hidden" name="examination_date" value={refIso} />
                              <input type="hidden" name="return_to" value={returnTo} />
                              <button type="submit" mix={[compactSecondaryButtonStyle]}>
                                + Add to Job
                              </button>
                            </form>
                          ) : (
                            <span mix={[subMetaStyle]}>—</span>
                          )}
                        </td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          )}
        </section>
      </>
    )
  }
}
