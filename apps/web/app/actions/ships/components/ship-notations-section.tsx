import { statusTone } from '../../../lib/format/status.ts'
import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  ClassNotationCatalogRow,
  ClassNotationParameterRow,
  NotationStatusReasonRow,
  ShipClassNotationEventRow,
  ShipClassNotationRow,
} from '@mms/pgrst-client'

import { routes } from '../../../routes.ts'
import {
  badgeToneStyles,
  countPillStyle,
  dataTableStyle,
  monoTextStyle,
  mutedNoteStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  subMetaStyle,
  tableCaptionStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'
import { formatDate } from '../presenters.ts'
import type { NotationAdvisory } from '../types.ts'

export interface ShipNotationsSectionProps {
  shipId: string
  csrf: string
  currentUserId: string
  composedClassString: string | null
  notations: ShipClassNotationRow[]
  advisories: NotationAdvisory[]
  events: ShipClassNotationEventRow[]
  catalog?: ClassNotationCatalogRow[]
  parameters?: ClassNotationParameterRow[]
  reasons?: NotationStatusReasonRow[]
  canRequest: boolean
  canAssign: boolean
  canSuspend: boolean
  canReinstate: boolean
  canWithdraw: boolean
}

const classStringBoxStyle = css({
  marginBottom: '1rem',
  padding: '0.85rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--line-strong, var(--line))',
  background: 'var(--panel-subtle)',
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
})

const classStringLabelStyle = css({
  fontSize: '0.78rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
  color: 'var(--muted)',
  marginRight: '0.6rem',
})

const classStringValueStyle = css({
  fontFamily: 'ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace',
  fontSize: '0.96rem',
  fontWeight: 700,
  color: 'var(--ink)',
})

const advisoryBoxStyle = css({
  marginBottom: '1rem',
  padding: '0.75rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--warning-border, #e6b800)',
  background: 'var(--warning-bg, #fffbeb)',
  fontSize: '0.86rem',
})

const advisoryListStyle = css({
  margin: '0.35rem 0 0',
  paddingLeft: '1.2rem',
})

const formDetailsStyle = css({
  marginBottom: '0.85rem',
  border: '1px solid var(--line)',
  borderRadius: '10px',
  background: 'var(--panel-subtle)',
  padding: '0.7rem 0.95rem',
})

const inlineDetailsStyle = css({
  display: 'inline-block',
  marginRight: '0.45rem',
  marginBottom: '0.35rem',
})

const inlineSummaryStyle = css({
  cursor: 'pointer',
  fontSize: '0.8rem',
  fontWeight: 600,
  color: 'var(--accent)',
})

const inlineFormBoxStyle = css({
  marginTop: '0.45rem',
  padding: '0.65rem',
  border: '1px solid var(--line)',
  borderRadius: '8px',
  background: 'var(--panel)',
  minWidth: '240px',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.45rem',
})

const formSummaryStyle = css({
  cursor: 'pointer',
  fontWeight: 600,
  fontSize: '0.9rem',
  color: 'var(--ink)',
})

const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(190px, 1fr))',
  gap: '0.7rem',
  marginTop: '0.75rem',
})

const fieldLabelStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.25rem',
  fontSize: '0.8rem',
  fontWeight: 600,
  color: 'var(--ink)',
})

const fieldInputStyle = css({
  padding: '0.4rem 0.55rem',
  border: '1px solid var(--line-strong, var(--line))',
  borderRadius: '6px',
  background: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.84rem',
  fontFamily: 'inherit',
})

const submitRowStyle = css({
  marginTop: '0.7rem',
  display: 'flex',
  justifyContent: 'flex-end',
  gap: '0.5rem',
})

const checkboxListStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fill, minmax(220px, 1fr))',
  gap: '0.45rem',
  marginTop: '0.65rem',
  maxHeight: '220px',
  overflowY: 'auto',
  padding: '0.5rem',
  border: '1px solid var(--line)',
  borderRadius: '6px',
  background: 'var(--panel)',
})

const checkboxItemStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.45rem',
  fontSize: '0.82rem',
})

const getStatusBadgeStyle = (effectiveStatus: ShipClassNotationRow['effective_status']) => {
  let tone = statusTone(effectiveStatus, { suspendedAsWarn: true })
  if (tone === 'ok') return badgeToneStyles.success
  if (tone === 'info') return badgeToneStyles.info ?? badgeToneStyles.neutral
  if (tone === 'warn') return badgeToneStyles.warn
  return badgeToneStyles.neutral
}

function statusLabel(effectiveStatus: ShipClassNotationRow['effective_status']): string {
  switch (effectiveStatus) {
    case 'suspended_by_class':
      return 'Suspended (Class)'
    case 'requested':
      return 'Requested'
    case 'active':
      return 'Active'
    case 'suspended':
      return 'Suspended'
    case 'withdrawn':
      return 'Withdrawn'
    case 'cancelled':
      return 'Cancelled'
    default:
      return effectiveStatus
  }
}

export function ShipNotationsSection(handle: Handle<ShipNotationsSectionProps>) {
  return () => {
    let {
      shipId,
      csrf,
      currentUserId,
      composedClassString,
      notations,
      advisories,
      events,
      catalog,
      parameters,
      reasons,
      canRequest,
      canAssign,
      canSuspend,
      canReinstate,
      canWithdraw,
    } = handle.props

    let paramsByNotation = new Map<number, ClassNotationParameterRow[]>()
    for (let p of parameters ?? []) {
      let arr = paramsByNotation.get(p.notation_id) ?? []
      arr.push(p)
      paramsByNotation.set(p.notation_id, arr)
    }

    let reasonsByAction = (appliesTo: NotationStatusReasonRow['applies_to']) =>
      (reasons ?? []).filter((r) => r.applies_to === appliesTo)

    let hasAnyAction = canRequest || canAssign || canSuspend || canReinstate || canWithdraw

    return (
      <section mix={panelCardStyle}>
        <div mix={sectionHeaderRowStyle}>
          <h2 id="ship-notations-heading" mix={sectionTitleStyle}>
            Class Notations <span mix={countPillStyle}>{notations.length}</span>
          </h2>
        </div>

        <div mix={classStringBoxStyle}>
          <div>
            <span mix={classStringLabelStyle}>Composed Class String</span>
            <span mix={classStringValueStyle}>
              {composedClassString || '— No active class notations composed —'}
            </span>
          </div>
        </div>

        {advisories.length > 0 ? (
          <div role="status" mix={advisoryBoxStyle}>
            <strong>Class Notation Advisories</strong>
            <ul mix={advisoryListStyle}>
              {advisories.map((adv, idx) => (
                <li key={`${adv.kind}-${idx}`}>{adv.message}</li>
              ))}
            </ul>
          </div>
        ) : null}

        {canRequest && catalog && catalog.length > 0 ? (
          <>
            <details mix={formDetailsStyle}>
              <summary mix={formSummaryStyle}>+ Request Class Notation</summary>
              <form method="post" action={routes.ships.notationRequest.href({ id: shipId })}>
                <input type="hidden" name="_csrf" value={csrf} />
                <div mix={formGridStyle}>
                  <label mix={fieldLabelStyle}>
                    Class Notation *
                    <select name="notation_id" required mix={fieldInputStyle}>
                      <option value="">Select notation...</option>
                      {catalog.map((c) => {
                        let pDefs = paramsByNotation.get(c.id) ?? []
                        let pHint = pDefs.length > 0 ? ` [params: ${pDefs.map((p) => p.param_key).join(', ')}]` : ''
                        return (
                          <option key={c.id} value={String(c.id)}>
                            [{c.group_code}] {c.notation_symbol ?? c.notation_code} — {c.notation_name}
                            {pHint}
                          </option>
                        )
                      })}
                    </select>
                  </label>
                  <label mix={fieldLabelStyle}>
                    Construction Mark (if eligible)
                    <select name="construction_mark" mix={fieldInputStyle}>
                      <option value="">None</option>
                      <option value="✠">✠ — Built under Society survey</option>
                      <option value="✠·">✠· — Built under QSCS survey</option>
                      <option value="●">● — Other assignment procedure</option>
                    </select>
                  </label>
                  <label mix={fieldLabelStyle}>
                    Parameters (JSON object, if parameterized)
                    <input
                      type="text"
                      name="parameter_values_json"
                      placeholder='e.g. {"grade":"B"} or {"temp":"-25"}'
                      mix={fieldInputStyle}
                    />
                  </label>
                  <label mix={fieldLabelStyle}>
                    Effective Date
                    <input type="date" name="effective_date" mix={fieldInputStyle} />
                  </label>
                  <label mix={fieldLabelStyle}>
                    Expiry Date
                    <input type="date" name="expiry_date" mix={fieldInputStyle} />
                  </label>
                  <label mix={fieldLabelStyle}>
                    Remarks
                    <input type="text" name="remarks" maxLength={500} placeholder="Basis / plan review reference" mix={fieldInputStyle} />
                  </label>
                </div>
                <div mix={submitRowStyle}>
                  <button type="submit" mix={primaryLinkButtonStyle}>Submit Notation Request</button>
                </div>
              </form>
            </details>

            <details mix={formDetailsStyle}>
              <summary mix={formSummaryStyle}>Transfer of Class (Bulk Request Notations)</summary>
              <form method="post" action={routes.ships.notationBulkTransfer.href({ id: shipId })}>
                <input type="hidden" name="_csrf" value={csrf} />
                <p mix={mutedNoteStyle}>
                  Select all non-parameterized notations to request together as a Transfer of Class package. Each requested notation will require independent 4-eyes assignment approval.
                </p>
                <div mix={checkboxListStyle}>
                  {catalog
                    .filter((c) => !c.is_parameterized)
                    .map((c) => (
                      <label key={c.id} mix={checkboxItemStyle}>
                        <input type="checkbox" name="notation_ids" value={String(c.id)} />
                        <span>
                          <strong mix={monoTextStyle}>{c.notation_symbol ?? c.notation_code}</strong> ({c.group_code}) — {c.notation_name}
                        </span>
                      </label>
                    ))}
                </div>
                <div mix={formGridStyle}>
                  <label mix={fieldLabelStyle}>
                    Transfer Remarks
                    <input
                      type="text"
                      name="remarks"
                      maxLength={500}
                      defaultValue="Transfer of Class notation package"
                      mix={fieldInputStyle}
                    />
                  </label>
                </div>
                <div mix={submitRowStyle}>
                  <button type="submit" mix={secondaryLinkButtonStyle}>Request Selected Notations</button>
                </div>
              </form>
            </details>
          </>
        ) : null}

        {notations.length === 0 ? (
          <p mix={mutedNoteStyle}>No class notations assigned or requested.</p>
        ) : (
          <div
            tabIndex={0}
            role="region"
            aria-labelledby="ship-notations-heading"
            mix={tableRegionStyle}
          >
            <table mix={dataTableStyle}>
              <caption mix={tableCaptionStyle}>Assigned, requested, suspended, and historical classification notations</caption>
              <thead mix={tableHeadStyle}>
                <tr>
                  <th scope="col" mix={tableThStyle}>Notation</th>
                  <th scope="col" mix={tableThStyle}>Group / Society</th>
                  <th scope="col" mix={tableThStyle}>Status</th>
                  <th scope="col" mix={tableThStyle}>Dates &amp; Approval</th>
                  {hasAnyAction ? <th scope="col" mix={tableThStyle}>Lifecycle Actions</th> : null}
                </tr>
              </thead>
              <tbody>
                {notations.map((n) => {
                  let pDefs = paramsByNotation.get(n.notation_id) ?? []
                  let isSameCreator = Boolean(n.created_by && n.created_by === currentUserId)
                  return (
                    <tr key={n.id} mix={tableTrStyle}>
                      <td mix={tableTdBoldStyle}>
                        <span mix={monoTextStyle}>
                          {n.resolved_notation ?? n.notation_symbol ?? n.notation_code}
                        </span>{' '}
                        &mdash; {n.notation_name}
                        {n.parameter_values && Object.keys(n.parameter_values).length > 0 ? (
                          <span mix={subMetaStyle}>
                            Params: {Object.entries(n.parameter_values).map(([k, v]) => `${k}=${v}`).join(', ')}
                          </span>
                        ) : null}
                      </td>
                      <td mix={tableTdStyle}>
                        {n.group_name}
                      </td>
                      <td mix={tableTdStyle}>
                        <span mix={getStatusBadgeStyle(n.effective_status)}>
                          {statusLabel(n.effective_status)}
                        </span>
                        {n.status === 'requested' && isSameCreator ? (
                          <span mix={subMetaStyle}>Awaiting 4-eyes approver</span>
                        ) : null}
                      </td>
                      <td mix={tableTdStyle}>
                        {n.assigned_date ? `Assigned: ${formatDate(n.assigned_date)}` : `Eff: ${formatDate(n.effective_date)}`}
                        {n.approval_reference ? (
                          <span mix={subMetaStyle}>Ref: {n.approval_reference}</span>
                        ) : null}
                        {n.approved_by_name ? (
                          <span mix={subMetaStyle}>By: {n.approved_by_name}</span>
                        ) : null}
                      </td>
                      {hasAnyAction ? (
                        <td mix={tableTdStyle}>
                          {n.status === 'requested' && canAssign && !isSameCreator ? (
                            <details mix={inlineDetailsStyle}>
                              <summary mix={inlineSummaryStyle}>Assign</summary>
                              <form
                                method="post"
                                action={routes.ships.notationAssign.href({ id: shipId, notationId: n.id })}
                                mix={inlineFormBoxStyle}
                              >
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="expected_row_version" value={String(n.row_version)} />
                                <label mix={fieldLabelStyle}>
                                  Approval Reference
                                  <input type="text" name="approval_reference" maxLength={100} placeholder="e.g. CLS-2026-001" mix={fieldInputStyle} />
                                </label>
                                <label mix={fieldLabelStyle}>
                                  Assigned Date
                                  <input type="date" name="assigned_date" mix={fieldInputStyle} />
                                </label>
                                <button type="submit" mix={primaryLinkButtonStyle}>Confirm Assignment</button>
                              </form>
                            </details>
                          ) : null}

                          {n.status === 'requested' && (canRequest || canWithdraw) ? (
                            <details mix={inlineDetailsStyle}>
                              <summary mix={inlineSummaryStyle}>Cancel</summary>
                              <form
                                method="post"
                                action={routes.ships.notationCancel.href({ id: shipId, notationId: n.id })}
                                mix={inlineFormBoxStyle}
                              >
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="expected_row_version" value={String(n.row_version)} />
                                <label mix={fieldLabelStyle}>
                                  Reason *
                                  <select name="reason_code" required mix={fieldInputStyle}>
                                    {reasonsByAction('cancel').map((r) => (
                                      <option key={r.code} value={r.code}>{r.label}</option>
                                    ))}
                                  </select>
                                </label>
                                <label mix={fieldLabelStyle}>
                                  Details
                                  <input type="text" name="reason_text" maxLength={500} mix={fieldInputStyle} />
                                </label>
                                <button type="submit" mix={secondaryLinkButtonStyle}>Cancel Request</button>
                              </form>
                            </details>
                          ) : null}

                          {n.status === 'active' && canSuspend ? (
                            <details mix={inlineDetailsStyle}>
                              <summary mix={inlineSummaryStyle}>Suspend</summary>
                              <form
                                method="post"
                                action={routes.ships.notationSuspend.href({ id: shipId, notationId: n.id })}
                                mix={inlineFormBoxStyle}
                              >
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="expected_row_version" value={String(n.row_version)} />
                                <label mix={fieldLabelStyle}>
                                  Reason *
                                  <select name="reason_code" required mix={fieldInputStyle}>
                                    {reasonsByAction('suspend').map((r) => (
                                      <option key={r.code} value={r.code}>{r.label}</option>
                                    ))}
                                  </select>
                                </label>
                                <label mix={fieldLabelStyle}>
                                  Details
                                  <input type="text" name="reason_text" maxLength={500} mix={fieldInputStyle} />
                                </label>
                                <label mix={fieldLabelStyle}>
                                  Internal Note (staff only)
                                  <input type="text" name="internal_note" maxLength={500} mix={fieldInputStyle} />
                                </label>
                                <button type="submit" mix={secondaryLinkButtonStyle}>Suspend Notation</button>
                              </form>
                            </details>
                          ) : null}

                          {n.status === 'suspended' && canReinstate ? (
                            <details mix={inlineDetailsStyle}>
                              <summary mix={inlineSummaryStyle}>Reinstate</summary>
                              <form
                                method="post"
                                action={routes.ships.notationReinstate.href({ id: shipId, notationId: n.id })}
                                mix={inlineFormBoxStyle}
                              >
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="expected_row_version" value={String(n.row_version)} />
                                <label mix={fieldLabelStyle}>
                                  Reason *
                                  <select name="reason_code" required mix={fieldInputStyle}>
                                    {reasonsByAction('reinstate').map((r) => (
                                      <option key={r.code} value={r.code}>{r.label}</option>
                                    ))}
                                  </select>
                                </label>
                                <label mix={fieldLabelStyle}>
                                  Approval Reference
                                  <input type="text" name="approval_reference" maxLength={100} mix={fieldInputStyle} />
                                </label>
                                <label mix={fieldLabelStyle}>
                                  Details
                                  <input type="text" name="reason_text" maxLength={500} mix={fieldInputStyle} />
                                </label>
                                <button type="submit" mix={primaryLinkButtonStyle}>Reinstate</button>
                              </form>
                            </details>
                          ) : null}

                          {n.status === 'active' && canAssign && n.is_parameterized ? (
                            <details mix={inlineDetailsStyle}>
                              <summary mix={inlineSummaryStyle}>Amend</summary>
                              <form
                                method="post"
                                action={routes.ships.notationAmend.href({ id: shipId, notationId: n.id })}
                                mix={inlineFormBoxStyle}
                              >
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="expected_row_version" value={String(n.row_version)} />
                                {pDefs.map((pd) => (
                                  <label key={pd.id} mix={fieldLabelStyle}>
                                    {pd.label} {pd.unit ? `(${pd.unit})` : ''}
                                    <input
                                      type="text"
                                      name={`param_${pd.param_key}`}
                                      defaultValue={n.parameter_values?.[pd.param_key] ?? pd.default_value ?? ''}
                                      required={pd.is_required}
                                      mix={fieldInputStyle}
                                    />
                                  </label>
                                ))}
                                <label mix={fieldLabelStyle}>
                                  Reason *
                                  <select name="reason_code" required mix={fieldInputStyle}>
                                    {reasonsByAction('amend').map((r) => (
                                      <option key={r.code} value={r.code}>{r.label}</option>
                                    ))}
                                  </select>
                                </label>
                                <button type="submit" mix={primaryLinkButtonStyle}>Save Parameters</button>
                              </form>
                            </details>
                          ) : null}

                          {n.status === 'active' && canAssign && canWithdraw && catalog && catalog.length > 0 ? (
                            <details mix={inlineDetailsStyle}>
                              <summary mix={inlineSummaryStyle}>Convert</summary>
                              <form
                                method="post"
                                action={routes.ships.notationConvert.href({ id: shipId, notationId: n.id })}
                                mix={inlineFormBoxStyle}
                              >
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="expected_row_version" value={String(n.row_version)} />
                                <label mix={fieldLabelStyle}>
                                  Target Notation *
                                  <select name="target_notation_id" required mix={fieldInputStyle}>
                                    <option value="">Select replacement...</option>
                                    {catalog
                                      .filter((c) => c.id !== n.notation_id)
                                      .map((c) => (
                                        <option key={c.id} value={String(c.id)}>
                                          {c.notation_symbol ?? c.notation_code} — {c.notation_name}
                                        </option>
                                      ))}
                                  </select>
                                </label>
                                <label mix={fieldLabelStyle}>
                                  Reason
                                  <select name="reason_code" mix={fieldInputStyle}>
                                    {reasonsByAction('supersede').map((r) => (
                                      <option key={r.code} value={r.code}>{r.label}</option>
                                    ))}
                                  </select>
                                </label>
                                <button type="submit" mix={secondaryLinkButtonStyle}>Convert</button>
                              </form>
                            </details>
                          ) : null}

                          {(n.status === 'active' || n.status === 'suspended') && canWithdraw ? (
                            <details mix={inlineDetailsStyle}>
                              <summary mix={inlineSummaryStyle}>Withdraw</summary>
                              <form
                                method="post"
                                action={routes.ships.notationWithdraw.href({ id: shipId, notationId: n.id })}
                                mix={inlineFormBoxStyle}
                              >
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="expected_row_version" value={String(n.row_version)} />
                                <label mix={fieldLabelStyle}>
                                  Reason *
                                  <select name="reason_code" required mix={fieldInputStyle}>
                                    {reasonsByAction('withdraw').map((r) => (
                                      <option key={r.code} value={r.code}>{r.label}</option>
                                    ))}
                                  </select>
                                </label>
                                <label mix={fieldLabelStyle}>
                                  Details
                                  <input type="text" name="reason_text" maxLength={500} mix={fieldInputStyle} />
                                </label>
                                <label mix={fieldLabelStyle}>
                                  Internal Note (staff only)
                                  <input type="text" name="internal_note" maxLength={500} mix={fieldInputStyle} />
                                </label>
                                <button type="submit" mix={secondaryLinkButtonStyle}>Withdraw Notation</button>
                              </form>
                            </details>
                          ) : null}
                        </td>
                      ) : null}
                    </tr>
                  )
                })}
              </tbody>
            </table>
          </div>
        )}

        {events.length > 0 ? (
          <details mix={formDetailsStyle}>
            <summary mix={formSummaryStyle}>Notation Lifecycle History ({events.length})</summary>
            <div tabIndex={0} role="region" aria-label="Notation lifecycle history" mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th scope="col" mix={tableThStyle}>Date</th>
                    <th scope="col" mix={tableThStyle}>Notation</th>
                    <th scope="col" mix={tableThStyle}>Event</th>
                    <th scope="col" mix={tableThStyle}>Transition</th>
                    <th scope="col" mix={tableThStyle}>Reason / Reference</th>
                  </tr>
                </thead>
                <tbody>
                  {events.map((ev) => (
                    <tr key={ev.id} mix={tableTrStyle}>
                      <td mix={tableTdStyle}>{formatDate(ev.effective_date)}</td>
                      <td mix={tableTdBoldStyle}>
                        <span mix={monoTextStyle}>{ev.notation_code}</span>
                      </td>
                      <td mix={tableTdStyle}>{ev.event_type}</td>
                      <td mix={tableTdStyle}>
                        {ev.from_status ? `${ev.from_status} → ${ev.to_status}` : ev.to_status}
                      </td>
                      <td mix={tableTdStyle}>
                        {ev.reason_label ?? ev.reason_code ?? '—'}
                        {ev.reason_text ? <span mix={subMetaStyle}>{ev.reason_text}</span> : null}
                        {ev.approval_reference ? <span mix={subMetaStyle}>Ref: {ev.approval_reference}</span> : null}
                        {ev.internal_note ? <span mix={subMetaStyle}>Internal: {ev.internal_note}</span> : null}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </details>
        ) : null}
      </section>
    )
  }
}
