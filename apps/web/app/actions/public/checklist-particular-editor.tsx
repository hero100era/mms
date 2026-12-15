import { clientEntry, css, on } from 'remix/component'
import type { Handle } from 'remix/component'

export interface ChecklistParticularEditorProps {
  action: string
  csrf: string
  particularId: number
  attrTitle: string
  dataType: string
  selectionOptions?: string[]
  initialValue: string
  initialRowVersion: number | null
  unit?: string | null
  minValue?: number | null
  maxValue?: number | null
}

const rowStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.4rem',
  flexWrap: 'wrap',
})

const inputStyle = css({
  maxWidth: '10.5rem',
  padding: '0.22rem 0.45rem',
  borderRadius: '0.35rem',
  border: '1px solid #cbd5e1',
  backgroundColor: '#ffffff',
  color: '#0f172a',
  fontSize: '0.82rem',
})

const outOfRangeInputStyle = css({
  borderColor: '#d97706',
  backgroundColor: '#fffbeb',
})

const statusSavingStyle = css({
  fontSize: '0.74rem',
  color: '#64748b',
  whiteSpace: 'nowrap',
})

const statusSavedStyle = css({
  fontSize: '0.74rem',
  color: '#0f766e',
  fontWeight: 500,
  whiteSpace: 'nowrap',
})

const statusErrorStyle = css({
  fontSize: '0.74rem',
  color: '#b91c1c',
  fontWeight: 500,
})

const warnStyle = css({
  fontSize: '0.74rem',
  color: '#b45309',
  fontWeight: 500,
})

async function extractErrorMessage(res: Response): Promise<string> {
  try {
    let ct = res.headers.get('content-type') ?? ''
    if (ct.includes('json')) {
      let data = (await res.json()) as { detail?: string; title?: string; message?: string }
      return data.detail || data.message || data.title || `Save failed (${res.status})`
    }
    let txt = (await res.text()).trim()
    return txt ? txt.slice(0, 120) : `Save failed (${res.status})`
  } catch {
    return `Save failed (${res.status})`
  }
}

export const ChecklistParticularEditor = clientEntry(
  import.meta.url,
  function ChecklistParticularEditor(handle: Handle<ChecklistParticularEditorProps>) {
    let value = handle.props.initialValue
    let lastSavedValue = value
    let rowVersion = handle.props.initialRowVersion
    let status: 'idle' | 'saving' | 'saved' | 'error' = 'idle'
    let errorMsg = ''
    let inFlight = false
    let queued = false
    let debounceTimer: ReturnType<typeof setTimeout> | null = null

    async function flushSave() {
      if (debounceTimer !== null) {
        clearTimeout(debounceTimer)
        debounceTimer = null
      }
      if (value === lastSavedValue) return
      if (inFlight) {
        queued = true
        return
      }

      inFlight = true
      queued = false
      status = 'saving'
      errorMsg = ''
      handle.update()

      let snapshot = value
      let form = new FormData()
      form.set('_csrf', handle.props.csrf)
      form.set('particular_id', String(handle.props.particularId))
      if (rowVersion != null) {
        form.set('expected_row_version', String(rowVersion))
      }
      form.set('attr_result', snapshot)

      try {
        let res = await fetch(handle.props.action, {
          method: 'POST',
          headers: { Accept: 'application/json' },
          body: form,
        })
        if (!res.ok) {
          status = 'error'
          errorMsg = await extractErrorMessage(res)
        } else {
          let payload = (await res.json()) as { rowVersion?: number | null }
          if (typeof payload.rowVersion === 'number') {
            rowVersion = payload.rowVersion
          } else if (rowVersion != null) {
            rowVersion = rowVersion + 1
          }
          lastSavedValue = snapshot
          status = 'saved'
          errorMsg = ''
        }
      } catch {
        status = 'error'
        errorMsg = 'Network error'
      } finally {
        inFlight = false
        handle.update()
        if (queued) {
          queued = false
          void flushSave()
        }
      }
    }

    function scheduleSave() {
      if (debounceTimer !== null) clearTimeout(debounceTimer)
      debounceTimer = setTimeout(() => {
        debounceTimer = null
        void flushSave()
      }, 600)
    }

    return () => {
      let { attrTitle, dataType, selectionOptions, unit, minValue, maxValue } = handle.props
      let numVal = value !== '' ? Number(value) : NaN
      let outOfRange =
        !Number.isNaN(numVal) &&
        ((minValue != null && numVal < minValue) || (maxValue != null && numVal > maxValue))

      return (
        <div mix={[rowStyle]}>
          {dataType === 'selection' && Array.isArray(selectionOptions) ? (
            <select
              aria-label={attrTitle}
              value={value}
              mix={[
                inputStyle,
                on('change', (event) => {
                  let el = event.currentTarget
                  if (el instanceof HTMLSelectElement) {
                    value = el.value
                    handle.update()
                    void flushSave()
                  }
                }),
              ]}
            >
              <option value="">—</option>
              {selectionOptions.map((opt) => (
                <option key={opt} value={opt} selected={value === opt}>
                  {opt}
                </option>
              ))}
            </select>
          ) : dataType === 'date' ? (
            <input
              type="date"
              aria-label={attrTitle}
              value={value}
              mix={[
                inputStyle,
                on('change', (event) => {
                  let el = event.currentTarget
                  if (el instanceof HTMLInputElement) {
                    value = el.value
                    handle.update()
                    void flushSave()
                  }
                }),
              ]}
            />
          ) : dataType === 'integer' || dataType === 'decimal' ? (
            <input
              type="number"
              step={dataType === 'decimal' ? 'any' : '1'}
              aria-label={attrTitle}
              value={value}
              placeholder={unit ? `Value (${unit})` : 'Enter number'}
              mix={[
                inputStyle,
                ...(outOfRange ? [outOfRangeInputStyle] : []),
                on('input', (event) => {
                  let el = event.currentTarget
                  if (el instanceof HTMLInputElement) {
                    value = el.value
                    handle.update()
                    scheduleSave()
                  }
                }),
                on('blur', () => {
                  void flushSave()
                }),
                on('keydown', (event) => {
                  if (event.key === 'Enter') {
                    event.preventDefault()
                    void flushSave()
                  }
                }),
              ]}
            />
          ) : (
            <input
              type="text"
              aria-label={attrTitle}
              value={value}
              placeholder={unit ? `Value (${unit})` : 'Enter value'}
              mix={[
                inputStyle,
                on('input', (event) => {
                  let el = event.currentTarget
                  if (el instanceof HTMLInputElement) {
                    value = el.value
                    handle.update()
                    scheduleSave()
                  }
                }),
                on('blur', () => {
                  void flushSave()
                }),
                on('keydown', (event) => {
                  if (event.key === 'Enter') {
                    event.preventDefault()
                    void flushSave()
                  }
                }),
              ]}
            />
          )}

          {outOfRange ? <span mix={[warnStyle]}>⚠ Out of range</span> : null}
          {status === 'saving' ? (
            <span mix={[statusSavingStyle]}>Saving…</span>
          ) : status === 'saved' ? (
            <span mix={[statusSavedStyle]}>✓</span>
          ) : status === 'error' ? (
            <span mix={[statusErrorStyle]} title={errorMsg}>⚠ {errorMsg}</span>
          ) : null}
        </div>
      )
    }
  },
)
