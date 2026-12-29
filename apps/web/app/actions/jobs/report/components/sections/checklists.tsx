import { daysBetween } from '../../../../../lib/format/date.ts'
import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  CertificateTemplateRow,
  CertificateTypeRow,
  ReportAmendmentReasonRow,
  ChecklistTemplateRow,
  ShipCertificateDataRow,
  ShipCertificateRow,
  ShipFindingCommentRow,
  ShipSurveyAuditRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'
import type { CertificateFieldDef } from '../../../../../certificates/rml-template-binder.ts'

import { routes } from '../../../../../routes.ts'
import { ChecklistItemEditor } from '../../../../public/checklist-item-editor.tsx'
import { ChecklistParticularEditor } from '../../../../public/checklist-particular-editor.tsx'
import {
  actionGroupStyle,
  badgeToneStyles,
  compactDangerButtonStyle,
  compactSecondaryButtonStyle,
  countPillStyle,
  dataTableStyle,
  emptyStateStyle,
  kpiCardStyle,
  kpiGridStyle,
  kpiLabelStyle,
  kpiValueStyle,
  monoTextStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../../../theme.ts'
import {
  railCardHeaderStyle,
  railCardHighlightStyle,
  railCardStyle,
  railCardTitleStyle,
  type WorkflowStep,
} from '../../../../components/two-column-workspace.tsx'
import type { JobReportContent, JobReportDetailPayload } from '../../types.ts'

import { inlineFormStyle, inputStyle, compactSelectStyle, metaTextStyle, addSectionFormStyle, subHeadingStyle, filterRowStyle, batchBarStyle } from './shared.ts'

export interface PreviousChecklistParticular {
  itemId: number
  shipBreakdownNodeId: string | null
  attrKey: string
  attrResult: string
  unit: string | null
  releasedAt: string | null
  jobNumber: string | null
}

export interface ChecklistsPanelProps {
  csrf: string
  reportId: string
  content: JobReportContent
  isEditable: boolean
  isOnboardApproved?: boolean
  selectedNodeFilter: string | null
  nodeFilterHref: (nodeId: string | null) => string
  selectedStageFilter?: 'all' | 'before_approval' | 'after_approval'
  stageFilterHref?: (stage: 'all' | 'before_approval' | 'after_approval') => string
  showNotApplicable?: boolean
  toggleNotApplicableHref?: string
  heading?: string
  returnTo?: string
  previousParticulars?: PreviousChecklistParticular[]
  jobDocuments?: Array<{ id: string; title: string; docType?: string | null }>
}

const RESULT_REQUIRES_REMARK = new Set(['R', 'D', 'PI', 'NA', 'OS'])

const priorityBannerStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  gap: '0.6rem',
  marginBottom: '0.85rem',
  padding: '0.65rem 0.9rem',
  borderRadius: '8px',
  backgroundColor: 'var(--warn-bg)',
  border: '1px solid var(--warn-line)',
  borderLeft: '4px solid var(--warn-ink)',
  color: 'var(--warn-ink)',
  fontSize: '0.88rem',
})

const beforeOnboardPendingRowStyle = css({
  backgroundColor: 'color-mix(in srgb, var(--warn-bg) 42%, var(--panel))',
  '& > td:first-child': {
    borderLeft: '4px solid var(--warn-ink)',
  },
})

const beforeOnboardDoneRowStyle = css({
  backgroundColor: 'color-mix(in srgb, var(--success-bg) 25%, var(--panel))',
  '& > td:first-child': {
    borderLeft: '4px solid var(--success-ink)',
  },
})

const beforeOnboardLockedRowStyle = css({
  '& > td:first-child': {
    borderLeft: '4px solid var(--line-strong)',
  },
})

const postOnboardRowStyle = css({
  '& > td:first-child': {
    borderLeft: '4px solid transparent',
  },
})

const stageBadgeRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.3rem',
  marginTop: '0.3rem',
})

function resultBadgeTone(code: string | null) {
  if (code === 'X' || code === 'R') return badgeToneStyles.success
  if (code === 'D') return badgeToneStyles.danger
  if (code === 'PI') return badgeToneStyles.warn
  if (code === 'NA' || code === 'NS' || code === 'OS') return badgeToneStyles.info
  return badgeToneStyles.neutral
}

export function ChecklistsPanel(handle: Handle<ChecklistsPanelProps>) {
  return () => {
    let {
      csrf,
      reportId,
      content,
      isEditable,
      isOnboardApproved = false,
      selectedNodeFilter,
      nodeFilterHref,
      selectedStageFilter = 'all',
      stageFilterHref,
      showNotApplicable = false,
      toggleNotApplicableHref,
      heading = 'Checklists & Breakdown Verification',
      returnTo,
      previousParticulars = [],
      jobDocuments = [],
    } = handle.props

    let nodeOptions = Array.from(
      new Map(
        content.checklistEntries
          .filter((e) => e.shipBreakdownNodeId)
          .map((e) => [
            e.shipBreakdownNodeId as string,
            `${e.breakdownNodeCode ?? ''} ${e.breakdownNodeName ?? ''}`.trim() || (e.shipBreakdownNodeId as string),
          ]),
      ).entries(),
    )

    let nodeScopedChecklists = selectedNodeFilter
      ? content.checklistEntries.filter((e) => e.shipBreakdownNodeId === selectedNodeFilter)
      : content.checklistEntries
    let applicableScoped = nodeScopedChecklists.filter((e) => e.isApplicable !== false)
    let stage1Entries = applicableScoped.filter((e) => e.completionStage === 'before_approval')
    let stage2Entries = applicableScoped.filter((e) => (e.completionStage ?? 'after_approval') === 'after_approval')
    let isExaminedEntry = (e: (typeof applicableScoped)[number]) =>
      e.result != null && e.result !== 'N' && e.result !== 'PI'
    let stage1Examined = stage1Entries.filter(isExaminedEntry).length
    let stage1Remaining = stage1Entries.length - stage1Examined
    let stage2Examined = stage2Entries.filter(isExaminedEntry).length

    let stageScopedChecklists =
      selectedStageFilter === 'all'
        ? nodeScopedChecklists
        : nodeScopedChecklists.filter(
            (e) => (e.completionStage ?? 'after_approval') === selectedStageFilter,
          )
    let notApplicableCount = stageScopedChecklists.filter((e) => e.isApplicable === false).length
    let filteredChecklists = showNotApplicable
      ? stageScopedChecklists
      : stageScopedChecklists.filter((e) => e.isApplicable !== false)

    let checklistHeadersByLine = new Map(
      (content.jobChecklists ?? []).map((jc) => [jc.surveyLineId, jc]),
    )

    let prevMap = new Map<string, PreviousChecklistParticular>()
    for (let pp of previousParticulars) {
      prevMap.set(`${pp.itemId}:${pp.shipBreakdownNodeId ?? ''}:${pp.attrKey}`, pp)
    }

    let entriesByLine = new Map<string, typeof filteredChecklists>()
    for (let sl of content.surveyLines) {
      entriesByLine.set(sl.id, [])
    }
    for (let ce of filteredChecklists) {
      let arr = entriesByLine.get(ce.surveyLineId) ?? []
      arr.push(ce)
      entriesByLine.set(ce.surveyLineId, arr)
    }

    let totalApplicable = filteredChecklists.filter((e) => e.isApplicable !== false).length
    let totalExamined = filteredChecklists.filter(
      (e) => e.isApplicable !== false && e.result != null && e.result !== 'N' && e.result !== 'PI',
    ).length
    let totalDeficient = filteredChecklists.filter((e) => e.result === 'D').length

    return (
      <section mix={[panelCardStyle]}>
        <div mix={[sectionHeaderRowStyle]}>
          <h2 mix={[sectionTitleStyle]}>{heading}</h2>
          <div mix={[inlineFormStyle]}>
            {stage1Entries.length > 0 ? (
              <span mix={[stage1Remaining > 0 ? badgeToneStyles.warn : badgeToneStyles.success]}>
                Before Onboard: {stage1Examined} / {stage1Entries.length}
                {stage1Remaining > 0 ? ` (${stage1Remaining} left)` : ' ✓'}
              </span>
            ) : null}
            {stage2Entries.length > 0 ? (
              <span mix={[stage2Examined === stage2Entries.length ? badgeToneStyles.success : countPillStyle]}>
                Post-Onboard: {stage2Examined} / {stage2Entries.length}
              </span>
            ) : stage1Entries.length === 0 ? (
              <span mix={[countPillStyle]}>
                {totalExamined} / {totalApplicable} examined
              </span>
            ) : null}
            {totalDeficient > 0 ? <span mix={[badgeToneStyles.danger]}>{totalDeficient} deficient</span> : null}
            {notApplicableCount > 0 && toggleNotApplicableHref ? (
              <a href={toggleNotApplicableHref} mix={[secondaryLinkButtonStyle]}>
                {showNotApplicable ? `Hide N/A (${notApplicableCount})` : `Show N/A (${notApplicableCount})`}
              </a>
            ) : null}
          </div>
        </div>

        {!isOnboardApproved && stage1Remaining > 0 ? (
          <div mix={[priorityBannerStyle]} role="status">
            <span>
              <strong>Priority before Onboard Statement:</strong> {stage1Remaining} of {stage1Entries.length}{' '}
              Before-Onboard item{stage1Remaining === 1 ? '' : 's'} still pending examination.
            </span>
            {stageFilterHref ? (
              selectedStageFilter !== 'before_approval' ? (
                <a href={stageFilterHref('before_approval')} mix={[compactSecondaryButtonStyle]}>
                  Focus Before Onboard ({stage1Entries.length})
                </a>
              ) : (
                <a href={stageFilterHref('all')} mix={[compactSecondaryButtonStyle]}>
                  Show All Stages ({applicableScoped.length})
                </a>
              )
            ) : null}
          </div>
        ) : null}

        {stageFilterHref && (stage1Entries.length > 0 || selectedStageFilter !== 'all') ? (
          <div mix={[filterRowStyle]}>
            <a
              href={stageFilterHref('all')}
              mix={[selectedStageFilter === 'all' ? primaryLinkButtonStyle : secondaryLinkButtonStyle]}
            >
              All Stages ({applicableScoped.length})
            </a>
            <a
              href={stageFilterHref('before_approval')}
              mix={[selectedStageFilter === 'before_approval' ? primaryLinkButtonStyle : secondaryLinkButtonStyle]}
            >
              Before Onboard ({stage1Entries.length}{stage1Remaining > 0 ? ` · ${stage1Remaining} left` : ''})
            </a>
            <a
              href={stageFilterHref('after_approval')}
              mix={[selectedStageFilter === 'after_approval' ? primaryLinkButtonStyle : secondaryLinkButtonStyle]}
            >
              Post-Onboard ({stage2Entries.length})
            </a>
          </div>
        ) : null}

        {nodeOptions.length > 0 ? (
          <div mix={[filterRowStyle]}>
            <a
              href={nodeFilterHref(null)}
              mix={[!selectedNodeFilter ? primaryLinkButtonStyle : secondaryLinkButtonStyle]}
            >
              All Nodes ({content.checklistEntries.length})
            </a>
            {nodeOptions.map(([nodeId, label]) => (
              <a
                key={nodeId}
                href={nodeFilterHref(nodeId)}
                mix={[selectedNodeFilter === nodeId ? primaryLinkButtonStyle : secondaryLinkButtonStyle]}
              >
                {label}
              </a>
            ))}
          </div>
        ) : null}

        {content.surveyLines.length === 0 && filteredChecklists.length === 0 ? (
          <div mix={[emptyStateStyle]}>
            No survey lines or checklist entries yet. Add a Survey Line in Survey Scope and initialize its checklist.
          </div>
        ) : (
          Array.from(entriesByLine.entries()).map(([lineId, lineEntries]) => {
            let line = content.surveyLines.find((sl) => sl.id === lineId)
            let header = checklistHeadersByLine.get(lineId)
            let lineApplicable = lineEntries.filter((e) => e.isApplicable !== false).length
            let lineExamined = lineEntries.filter(
              (e) => e.isApplicable !== false && e.result != null && e.result !== 'N' && e.result !== 'PI',
            ).length
            let lineStage1 = lineEntries.filter((e) => e.isApplicable !== false && e.completionStage === 'before_approval')
            let lineStage1Examined = lineStage1.filter(isExaminedEntry).length

            return (
              <div key={lineId} style={{ marginTop: '1rem', paddingTop: '0.75rem', borderTop: '1px solid var(--border)' }}>
                <div mix={[sectionHeaderRowStyle]}>
                  <div>
                    <strong>{line?.description ?? 'Survey Line'}</strong>
                    {header?.templateCode ? (
                      <span mix={[badgeToneStyles.info]} style={{ marginLeft: '0.5rem' }}>
                        {header.templateCode} v{header.templateVersionNumber ?? 1}
                      </span>
                    ) : null}
                    {header?.targetFlagCode ? (
                      <span mix={[badgeToneStyles.neutral]} style={{ marginLeft: '0.35rem' }}>
                        Receiving Flag: {header.targetFlagCode}
                      </span>
                    ) : null}
                  </div>
                  <div mix={[inlineFormStyle]}>
                    {lineStage1.length > 0 ? (
                      <span mix={[lineStage1Examined === lineStage1.length ? badgeToneStyles.success : badgeToneStyles.warn]}>
                        Before Onboard: {lineStage1Examined} / {lineStage1.length}
                      </span>
                    ) : null}
                    <span mix={[metaTextStyle]}>
                      {lineExamined} / {lineApplicable} examined
                    </span>
                  </div>
                </div>

                {isEditable && lineStage1.length > 0 ? (
                  <div mix={[batchBarStyle]}>
                    <span mix={[metaTextStyle]}>Quick-fill remaining unexamined Before-Onboard items on this survey line:</span>
                    <form method="post" action={routes.jobReports.checklistBatch.href({ reportId })} mix={[inlineFormStyle]}>
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="survey_line_id" value={lineId} />
                      <input type="hidden" name="only_unexamined" value="true" />
                      {selectedNodeFilter ? <input type="hidden" name="ship_breakdown_node_id" value={selectedNodeFilter} /> : null}
                      {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
                      <input type="hidden" name="result" value="X" />
                      <button type="submit" mix={[compactSecondaryButtonStyle]}>
                        Mark Remaining Satisfactory (X)
                      </button>
                    </form>
                  </div>
                ) : null}

                {lineEntries.length === 0 ? (
                  <div mix={[emptyStateStyle]}>
                    No checklist items on this survey line yet. Initialize from a published template in Survey Scope or add an ad-hoc item below.
                  </div>
                ) : (
                  <div mix={[tableRegionStyle]}>
                    <table mix={[dataTableStyle]}>
                      <thead mix={[tableHeadStyle]}>
                        <tr>
                          <th mix={[tableThStyle]}>Section</th>
                          <th mix={[tableThStyle]}>Item &amp; Particulars</th>
                          <th mix={[tableThStyle]}>Node / Evidence</th>
                          <th mix={[tableThStyle]}>Result &amp; Remarks</th>
                        </tr>
                      </thead>
                      <tbody>
                        {(() => {
                          let hasInheritedEntries = lineEntries.some((entry) => entry.scopeOrigin === 'inherited')
                          return lineEntries.map((ce) => {
                          let applicable = ce.isApplicable !== false
                          let isBeforeOnboardItem = ce.completionStage === 'before_approval'
                          let isPostOnboardItem = !isBeforeOnboardItem
                          let isDone = applicable && isExaminedEntry(ce)
                          let entryEditable = isEditable || (isOnboardApproved && isPostOnboardItem)
                          let rowStageStyle =
                            isBeforeOnboardItem && applicable
                              ? isOnboardApproved
                                ? beforeOnboardLockedRowStyle
                                : isDone
                                  ? beforeOnboardDoneRowStyle
                                  : beforeOnboardPendingRowStyle
                              : postOnboardRowStyle

                          return (
                            <tr
                              key={ce.id}
                              mix={[tableTrStyle, rowStageStyle]}
                              style={applicable ? undefined : { opacity: 0.65 }}
                            >
                              <td mix={[tableTdStyle]}>
                                <strong>{ce.sectionCode ?? '—'}</strong>
                                <div mix={[metaTextStyle]}>{ce.sectionTitle ?? ''}</div>
                                <div mix={[stageBadgeRowStyle]}>
                                  {isBeforeOnboardItem ? (
                                    isOnboardApproved ? (
                                      <span mix={[badgeToneStyles.neutral]}>Before Onboard · Locked</span>
                                    ) : isDone ? (
                                      <span mix={[badgeToneStyles.success]}>✓ Before Onboard</span>
                                    ) : (
                                      <span mix={[badgeToneStyles.warn]}>★ Before Onboard</span>
                                    )
                                  ) : (
                                    <span mix={[badgeToneStyles.neutral]}>Post-Onboard</span>
                                  )}
                                  {ce.isAdHoc ? <span mix={[badgeToneStyles.info]}>Ad-Hoc</span> : null}
                                  {!applicable ? <span mix={[badgeToneStyles.neutral]}>Not Applicable</span> : null}
                                </div>
                              </td>
                              <td mix={[tableTdStyle]}>
                                <div>
                                  <strong>{ce.itemCode ?? (ce.isAdHoc ? 'AD-HOC' : `#${ce.itemId ?? ce.id}`)}</strong>
                                  {hasInheritedEntries && ce.scopeOrigin === 'inherited' && ce.sourceTemplateCode ? (
                                    <span mix={[badgeToneStyles.neutral]} style={{ marginLeft: '0.4rem' }}>
                                      Inherited · {ce.sourceTemplateCode}
                                    </span>
                                  ) : null}
                                  {hasInheritedEntries && ce.scopeOrigin === 'primary' && !ce.isAdHoc ? (
                                    <span mix={[badgeToneStyles.info]} style={{ marginLeft: '0.4rem' }}>
                                      Add-on
                                    </span>
                                  ) : null}
                                  {ce.regReference ? (
                                    <span mix={[metaTextStyle]} style={{ marginLeft: '0.4rem' }}>[{ce.regReference}]</span>
                                  ) : null}
                                </div>
                                <div>{ce.itemContent ?? '—'}</div>
                                {!applicable && ce.applicableReason ? (
                                  <div mix={[metaTextStyle]}>{ce.applicableReason}</div>
                                ) : null}
                                {ce.completedAt || ce.carriedFromJobId ? (
                                  <div mix={[metaTextStyle]} style={{ marginTop: '0.2rem' }}>
                                    {ce.completedByName ? `Completed by ${ce.completedByName}` : 'Completed'}
                                    {ce.completedAt ? ` on ${String(ce.completedAt).slice(0, 10)}` : ''}
                                    {ce.carriedFromJobId
                                      ? ` · Carried from ${ce.carriedFromJobNumber ?? 'prior job'}${ce.carriedFromLocation ? ` (${ce.carriedFromLocation})` : ''}${ce.carriedFromOfficeName ? ` · ${ce.carriedFromOfficeName}` : ''}`
                                      : ''}
                                  </div>
                                ) : null}

                                {ce.particulars.length > 0 ? (
                                  <div style={{ marginTop: '0.5rem', display: 'flex', flexDirection: 'column', gap: '0.35rem' }}>
                                    {ce.particulars.map((part) => {
                                      let prev = ce.itemId
                                        ? prevMap.get(`${ce.itemId}:${ce.shipBreakdownNodeId ?? ''}:${part.attrKey}`)
                                        : undefined
                                      let numVal = part.attrResult != null && part.attrResult !== '' ? Number(part.attrResult) : NaN
                                      let outOfRange =
                                        !Number.isNaN(numVal) &&
                                        ((part.minValue != null && numVal < part.minValue) ||
                                          (part.maxValue != null && numVal > part.maxValue))

                                      return (
                                        <div key={part.id ?? part.attrKey} style={{ fontSize: '0.82rem' }}>
                                          <div mix={[metaTextStyle]}>
                                            <strong>{part.attrTitle}</strong>
                                            {part.isRequired ? ' *' : ''}
                                            {part.unit ? ` (${part.unit})` : ''}
                                            {prev ? ` · Prev: ${prev.attrResult}${prev.unit ? ` ${prev.unit}` : ''}` : ''}
                                            {outOfRange ? ' · ⚠ Out of normal range' : ''}
                                          </div>
                                          {entryEditable && part.id ? (
                                            <ChecklistParticularEditor
                                              action={routes.jobReports.particularUpdate.href({ reportId })}
                                              csrf={csrf}
                                              particularId={part.id}
                                              attrTitle={part.attrTitle}
                                              dataType={part.dataType ?? 'text'}
                                              selectionOptions={Array.isArray(part.selectionOptions) ? part.selectionOptions.map(String) : undefined}
                                              initialValue={part.attrResult ?? ''}
                                              initialRowVersion={part.rowVersion ?? null}
                                              unit={part.unit}
                                              minValue={part.minValue}
                                              maxValue={part.maxValue}
                                            />
                                          ) : (
                                            <span>{part.attrResult ?? '—'}{part.unit ? ` ${part.unit}` : ''}</span>
                                          )}
                                        </div>
                                      )
                                    })}
                                  </div>
                                ) : null}
                              </td>
                              <td mix={[tableTdStyle]}>
                                {ce.breakdownNodeCode || ce.breakdownNodeName ? (
                                  <span mix={[badgeToneStyles.info]}>
                                    {ce.breakdownNodeCode} {ce.breakdownNodeName}
                                  </span>
                                ) : (
                                  <span mix={[metaTextStyle]}>—</span>
                                )}
                                {(ce.evidence ?? []).length > 0 ? (
                                  <div style={{ marginTop: '0.35rem', display: 'flex', flexDirection: 'column', gap: '0.2rem' }}>
                                    {(ce.evidence ?? []).map((ev) => (
                                      <div key={ev.id} mix={[inlineFormStyle]} style={{ fontSize: '0.78rem' }}>
                                        <span mix={[badgeToneStyles.neutral]}>{ev.caption ?? ev.title ?? 'Evidence'}</span>
                                        {entryEditable ? (
                                          <form method="post" action={routes.jobReports.checklistEvidenceRemove.href({ reportId })}>
                                            <input type="hidden" name="_csrf" value={csrf} />
                                            <input type="hidden" name="evidence_id" value={ev.id} />
                                            {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
                                            <button type="submit" mix={[compactSecondaryButtonStyle]}>×</button>
                                          </form>
                                        ) : null}
                                      </div>
                                    ))}
                                  </div>
                                ) : null}
                                {entryEditable && jobDocuments.length > 0 ? (
                                  <form
                                    method="post"
                                    action={routes.jobReports.checklistEvidenceAttach.href({ reportId })}
                                    mix={[inlineFormStyle]}
                                    style={{ marginTop: '0.35rem' }}
                                  >
                                    <input type="hidden" name="_csrf" value={csrf} />
                                    <input type="hidden" name="entry_id" value={String(ce.id)} />
                                    {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
                                    <select name="document_id" mix={[compactSelectStyle]} style={{ maxWidth: '9rem' }}>
                                      <option value="">+ Attach doc</option>
                                      {jobDocuments.map((doc) => (
                                        <option key={doc.id} value={doc.id}>{doc.title}</option>
                                      ))}
                                    </select>
                                    <button type="submit" mix={[compactSecondaryButtonStyle]}>Link</button>
                                  </form>
                                ) : null}
                              </td>
                              <td mix={[tableTdStyle]}>
                                {entryEditable ? (
                                  <ChecklistItemEditor
                                    action={routes.jobReports.checklistUpsert.href({ reportId })}
                                    csrf={csrf}
                                    entryId={ce.id}
                                    surveyLineId={ce.surveyLineId}
                                    initialResult={ce.result ?? ''}
                                    initialRemark={ce.remark ?? ce.notApplicableReason ?? ''}
                                    initialRowVersion={ce.rowVersion ?? null}
                                    hasFindingLinked={Boolean(ce.findingLineId)}
                                    createFindingAction={routes.jobReports.checklistCreateFinding.href({ reportId })}
                                    returnTo={returnTo}
                                  />
                                ) : (
                                  <div>
                                    <span mix={[resultBadgeTone(ce.result)]}>{ce.result ?? '—'}</span>
                                    {ce.remark || ce.notApplicableReason ? (
                                      <div mix={[metaTextStyle]}>{ce.remark ?? ce.notApplicableReason}</div>
                                    ) : null}
                                    {ce.findingLineId ? <span mix={[badgeToneStyles.warn]}>Finding Linked</span> : null}
                                  </div>
                                )}
                              </td>
                            </tr>
                          )
                        })
                        })()}
                      </tbody>
                    </table>
                  </div>
                )}

              </div>
            )
          })
        )}

        {isEditable && content.surveyLines.length > 0 ? (
          <form
            method="post"
            action={routes.jobReports.checklistAdHocAdd.href({ reportId })}
            mix={[addSectionFormStyle]}
          >
            <input type="hidden" name="_csrf" value={csrf} />
            {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
            <h3 mix={[subHeadingStyle]}>Add Ad-Hoc Checklist Item</h3>
            <div mix={[inlineFormStyle]}>
              <select
                name="survey_line_id"
                aria-label="Target survey line"
                required
                mix={[inputStyle]}
                style={{ minWidth: '14rem' }}
              >
                {content.surveyLines.map((sl) => (
                  <option key={sl.id} value={sl.id}>
                    {sl.description ?? `Survey Line ${sl.id.slice(0, 8)}`}
                  </option>
                ))}
              </select>
              <input
                type="text"
                name="item_content"
                required
                placeholder="Add occasional / ad-hoc inspection item…"
                mix={[inputStyle]}
                style={{ flex: 1, minWidth: '14rem' }}
              />
              <input
                type="text"
                name="reg_reference"
                placeholder="Ref. (optional)"
                mix={[inputStyle]}
                style={{ maxWidth: '9rem' }}
              />
              <button type="submit" mix={[compactSecondaryButtonStyle]}>+ Add Ad-Hoc Item</button>
            </div>
          </form>
        ) : null}
      </section>
    )
  }
}
