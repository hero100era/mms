import { clientEntry, css, on } from 'remix/component'
import type { Handle } from 'remix/component'

import type {
  NonPeriodicalCatalogOption,
  PeriodicalScheduleOption,
  ShipItem,
} from '../types.ts'

export interface ShipSurveySelectorProps {
  ships: ShipItem[]
  initialRequestKind?: 'ship' | 'doc'
  initialShipId?: string
  initialSurveyTypes?: string[]
  periodicalByShip: Record<string, PeriodicalScheduleOption[]>
  nonPeriodicalSurveys: NonPeriodicalCatalogOption[]
  docSurveys: NonPeriodicalCatalogOption[]
}

const formGroupStyle = css({ marginBottom: '1.25rem' })
const fieldLabelStyle = css({
  display: 'block',
  fontWeight: 600,
  marginBottom: '0.35rem',
  color: 'var(--ink)',
})
const selectFieldStyle = css({
  width: '100%',
  padding: '0.5rem 0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.95rem',
})
const surveyTypesContainerStyle = css({
  marginBottom: '1.25rem',
  padding: '1rem',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
  borderRadius: '8px',
})
const sectionHeaderStyle = css({
  display: 'block',
  fontWeight: 600,
  marginBottom: '0.5rem',
  color: 'var(--ink)',
})
const groupTitleStyle = css({
  fontSize: '0.86rem',
  fontWeight: 600,
  color: 'var(--muted)',
  margin: '0.75rem 0 0.45rem',
})
const surveyTypesGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(18rem, 1fr))',
  gap: '0.5rem',
})
const checkboxLabelStyle = css({
  display: 'flex',
  alignItems: 'flex-start',
  gap: '0.5rem',
  padding: '0.45rem 0.55rem',
  borderRadius: '6px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
  fontSize: '0.9rem',
})
const optionBodyStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.15rem',
})
const optionMetaStyle = css({
  fontSize: '0.78rem',
  color: 'var(--muted)',
})
const mutedNoteStyle = css({
  color: 'var(--muted)',
  fontSize: '0.86rem',
  margin: '0.25rem 0 0.5rem',
})
const badgeStyles = {
  danger: css({
    display: 'inline-block',
    marginLeft: '0.4rem',
    padding: '0.1rem 0.4rem',
    borderRadius: '999px',
    fontSize: '0.72rem',
    fontWeight: 600,
    backgroundColor: 'var(--danger-bg)',
    color: 'var(--danger-ink)',
    border: '1px solid var(--danger-line)',
  }),
  warn: css({
    display: 'inline-block',
    marginLeft: '0.4rem',
    padding: '0.1rem 0.4rem',
    borderRadius: '999px',
    fontSize: '0.72rem',
    fontWeight: 600,
    backgroundColor: 'var(--warn-bg)',
    color: 'var(--warn-ink)',
    border: '1px solid var(--warn-line)',
  }),
  info: css({
    display: 'inline-block',
    marginLeft: '0.4rem',
    padding: '0.1rem 0.4rem',
    borderRadius: '999px',
    fontSize: '0.72rem',
    fontWeight: 600,
    backgroundColor: 'var(--info-bg)',
    color: 'var(--info-ink)',
    border: '1px solid var(--info-line)',
  }),
}

const nonPeriodicalDetailsStyle = css({
  marginTop: '0.85rem',
  border: '1px solid var(--line)',
  borderRadius: '8px',
  backgroundColor: 'var(--panel)',
  padding: '0.6rem 0.8rem',
})

const nonPeriodicalSummaryStyle = css({
  cursor: 'pointer',
  fontSize: '0.88rem',
  fontWeight: 600,
  color: 'var(--accent)',
})

const nonPeriodicalBodyStyle = css({
  marginTop: '0.7rem',
})

export const ShipSurveySelector = clientEntry(
  import.meta.url,
  function ShipSurveySelector(handle: Handle<ShipSurveySelectorProps>) {
    let initial = handle.props
    let selectedKind: 'ship' | 'doc' =
      initial.initialRequestKind === 'doc' || initial.ships.length === 0 ? 'doc' : 'ship'
    let selectedShipId =
      initial.initialShipId || (initial.ships.length === 1 ? initial.ships[0].id : '')

    // Checked codes are component state, not a snapshot of the server props. Reading
    // them from props made a Request Type round-trip (ship -> doc -> ship) rebuild the
    // markup from the initial values and silently discard what the user had ticked.
    let checkedTypes = new Set<string>(initial.initialSurveyTypes ?? [])
    let autoSelectScheduled = initial.initialSurveyTypes === undefined
    let autoSelectedCodes = new Set<string>()

    function syncScheduledSelection(shipId: string): void {
      if (!autoSelectScheduled) return
      for (let code of autoSelectedCodes) checkedTypes.delete(code)
      autoSelectedCodes.clear()
      for (let item of initial.periodicalByShip[shipId] ?? []) {
        checkedTypes.add(item.code)
        autoSelectedCodes.add(item.code)
      }
    }

    syncScheduledSelection(selectedShipId)

    return () => {
      let {
        ships,
        initialShipId,
        initialSurveyTypes,
        periodicalByShip,
        nonPeriodicalSurveys,
        docSurveys,
      } = handle.props
      let scheduledSurveys = selectedShipId ? (periodicalByShip[selectedShipId] ?? []) : []

      return (
        <div>
          {/* Request target type */}
          <div mix={formGroupStyle}>
            <label mix={fieldLabelStyle}>
              Request Type *
            </label>
            <select
              name="request_kind"
              mix={[
                selectFieldStyle,
                on('change', (event) => {
                  let val = (event.currentTarget as HTMLSelectElement).value
                  selectedKind = val === 'doc' ? 'doc' : 'ship'
                  handle.update()
                }),
              ]}
            >
              {ships.length > 0 ? (
                <option value="ship" selected={selectedKind === 'ship'}>
                  Vessel Survey
                </option>
              ) : null}
              <option value="doc" selected={selectedKind === 'doc'}>
                Company DOC Audit (ISM Document of Compliance)
              </option>
            </select>
          </div>

          {selectedKind === 'doc' ? (
            <div mix={surveyTypesContainerStyle}>
              <label mix={sectionHeaderStyle}>
                Requested DOC Audit Types *
              </label>
              <p mix={mutedNoteStyle}>
                Company-level DOC audit requests route directly to the selected company&apos;s responsible office.
              </p>
              {docSurveys.length === 0 ? (
                <p mix={mutedNoteStyle}>No DOC audit types configured in catalog.</p>
              ) : (
                <div mix={surveyTypesGridStyle}>
                  {docSurveys.map((item) => (
                    <label key={item.code} mix={checkboxLabelStyle}>
                      <input
                        type="checkbox"
                        name="survey_types"
                        value={item.code}
                        checked={checkedTypes.has(item.code)}
                        mix={on('change', (event) => {
                          let code = item.code
                          if ((event.currentTarget as HTMLInputElement).checked) checkedTypes.add(code)
                          else checkedTypes.delete(code)
                          handle.update()
                        })}
                      />
                      <span mix={optionBodyStyle}>
                        <span>
                          <strong>{item.name}</strong>
                        </span>
                        <span mix={optionMetaStyle}>
                          Code: {item.code}
                          {item.description ? ` — ${item.description}` : ''}
                        </span>
                      </span>
                    </label>
                  ))}
                </div>
              )}
            </div>
          ) : (
            <div>
              {/* Vessel selection */}
              <div mix={formGroupStyle}>
                <label mix={fieldLabelStyle}>
                  Vessel *
                </label>
                <select
                  name="ship_id"
                  required
                  mix={[
                    selectFieldStyle,
                    on('change', (event) => {
                      selectedShipId = (event.currentTarget as HTMLSelectElement).value
                      syncScheduledSelection(selectedShipId)
                      handle.update()
                    }),
                  ]}
                >
                  <option value="">-- Select Vessel --</option>
                  {ships.map((s) => (
                    <option key={s.id} value={s.id} selected={selectedShipId === s.id}>
                      {s.name} (IMO {s.imo_number}) &mdash; {s.type_iacs_name ?? s.type_iacs}
                    </option>
                  ))}
                </select>
              </div>

              {/* Survey types checkboxes */}
              <div mix={surveyTypesContainerStyle}>
                <label mix={sectionHeaderStyle}>
                  Requested Survey Types *
                </label>

                <div mix={groupTitleStyle}>
                  Scheduled Periodical Surveys (In Window / Due / Overdue)
                </div>
                {!selectedShipId ? (
                  <p mix={mutedNoteStyle}>
                    Select a vessel above to load periodical surveys configured in its Survey &amp; Audit Schedule.
                  </p>
                ) : scheduledSurveys.length === 0 ? (
                  <p mix={mutedNoteStyle}>
                    No periodical surveys with a due date and window period are currently in window, due, or overdue for this vessel.
                  </p>
                ) : (
                  <div mix={surveyTypesGridStyle}>
                    {scheduledSurveys.map((item) => {
                      let windowText =
                        item.rangeFromDate || item.rangeToDate
                          ? `${item.rangeFromDate ?? '—'} – ${item.rangeToDate ?? '—'}`
                          : '—'
                      return (
                        <label key={`${selectedShipId}:${item.id}`} mix={checkboxLabelStyle}>
                          <input
                            type="checkbox"
                            name="survey_types"
                            value={item.code}
                            checked={checkedTypes.has(item.code)}
                            mix={on('change', (event) => {
                              let code = item.code
                              if ((event.currentTarget as HTMLInputElement).checked) checkedTypes.add(code)
                              else checkedTypes.delete(code)
                              handle.update()
                            })}
                          />
                          <span mix={optionBodyStyle}>
                            <span>
                              <strong>{item.description}</strong>
                              <span mix={badgeStyles[item.tone]}>{item.statusLabel}</span>
                            </span>
                            <span mix={optionMetaStyle}>
                              Code: {item.code} &bull; Due: {item.nextDueDate} &bull; Window: {windowText}
                            </span>
                          </span>
                        </label>
                      )
                    })}
                  </div>
                )}

                {(() => {
                  let hasSelectedNonPeriodical = nonPeriodicalSurveys.some((item) =>
                    checkedTypes.has(item.code),
                  )
                  return (
                    <details
                      mix={nonPeriodicalDetailsStyle}
                      open={hasSelectedNonPeriodical ? true : undefined}
                    >
                      <summary mix={nonPeriodicalSummaryStyle}>
                        + Add Non-Periodical Surveys ({nonPeriodicalSurveys.length})
                      </summary>
                      <div mix={nonPeriodicalBodyStyle}>
                        {nonPeriodicalSurveys.length === 0 ? (
                          <p mix={mutedNoteStyle}>No non-periodical surveys configured in catalog.</p>
                        ) : (
                          <div mix={surveyTypesGridStyle}>
                            {nonPeriodicalSurveys.map((item) => (
                              <label key={item.code} mix={checkboxLabelStyle}>
                                <input
                                  type="checkbox"
                                  name="survey_types"
                                  value={item.code}
                                  checked={checkedTypes.has(item.code)}
                                  mix={on('change', (event) => {
                                    let code = item.code
                                    if ((event.currentTarget as HTMLInputElement).checked) checkedTypes.add(code)
                                    else checkedTypes.delete(code)
                                    handle.update()
                                  })}
                                />
                                <span mix={optionBodyStyle}>
                                  <span>
                                    <strong>{item.name}</strong>
                                  </span>
                                  <span mix={optionMetaStyle}>
                                    Code: {item.code}
                                    {item.description ? ` — ${item.description}` : ''}
                                  </span>
                                </span>
                              </label>
                            ))}
                          </div>
                        )}
                      </div>
                    </details>
                  )
                })()}
              </div>
            </div>
          )}
        </div>
      )
    }
  },
)
