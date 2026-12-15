import { clientEntry, css, on } from 'remix/component'
import type { Handle } from 'remix/component'

export interface ChecklistItemEditorProps {
  action: string
  csrf: string
  entryId: number
  surveyLineId?: string
  initialResult: string
  initialRemark: string
  initialRowVersion: number | null
  hasFindingLinked?: boolean
  createFindingAction?: string
  returnTo?: string
  isPostApproval?: boolean
}

const RESULT_CODES = ['X', 'R', 'D', 'NA', 'NS', 'OS', 'PI', 'N'] as const
const RESULT_REQUIRES_REMARK = new Set(['R', 'D', 'PI', 'NA', 'OS'])

const wrapperStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.35rem',
})

const topRowStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.45rem',
  flexWrap: 'wrap',
})

const selectStyle = css({
  padding: '0.28rem 0.45rem',
  borderRadius: '0.35rem',
  border: '1px solid #cbd5e1',
  backgroundColor: '#ffffff',
  color: '#0f172a',
  fontSize: '0.82rem',
  fontWeight: 600,
  cursor: 'pointer',
})

const remarkInputStyle = css({
  width: '100%',
  boxSizing: 'border-box',
  padding: '0.28rem 0.5rem',
  borderRadius: '0.35rem',
  border: '1px solid #cbd5e1',
  backgroundColor: '#ffffff',
  color: '#0f172a',
  fontSize: '0.8rem',
})

const remarkRequiredStyle = css({
  borderColor: '#d97706',
  backgroundColor: '#fffbeb',
})

const statusSavingStyle = css({
  fontSize: '0.75rem',
  color: '#64748b',
  whiteSpace: 'nowrap',
})

const statusSavedStyle = css({
  fontSize: '0.75rem',
  color: '#0f766e',
  fontWeight: 500,
  whiteSpace: 'nowrap',
})

const statusErrorStyle = css({
  fontSize: '0.75rem',
  color: '#b91c1c',
  fontWeight: 500,
})

const badgeWarnStyle = css({
  display: 'inline-block',
  padding: '0.12rem 0.45rem',
  borderRadius: '999px',
  fontSize: '0.72rem',
  fontWeight: 600,
  backgroundColor: '#fef3c7',
  color: '#92400e',
  alignSelf: 'flex-start',
})

const actionButtonStyle = css({
  padding: '0.25rem 0.55rem',
  borderRadius: '0.35rem',
  border: '1px solid #cbd5e1',
  backgroundColor: '#f8fafc',
  color: '#0f172a',
  fontSize: '0.78rem',
  fontWeight: 600,
  cursor: 'pointer',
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

export const ChecklistItemEditor = clientEntry(
  import.meta.url,
  function ChecklistItemEditor(handle: Handle<ChecklistItemEditorProps>) {
    let result = handle.props.initialResult
    let remark = handle.props.initialRemark
    let rowVersion = handle.props.initialRowVersion
    let lastSavedResult = result
    let lastSavedRemark = remark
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
      if (result === lastSavedResult && remark === lastSavedRemark) {
        return
      }
      if (handle.props.isPostApproval && !result) {
        return
      }
      if (inFlight) {
        queued = true
        return
      }

      inFlight = true
      queued = false
      status = 'saving'
      errorMsg = ''
      handle.update()

      let snapshotResult = result
      let snapshotRemark = remark
      let form = new FormData()
      form.set('_csrf', handle.props.csrf)
      form.set('entry_id', String(handle.props.entryId))
      if (handle.props.surveyLineId) {
        form.set('survey_line_id', handle.props.surveyLineId)
      }
      if (rowVersion != null) {
        form.set('expected_row_version', String(rowVersion))
      }
      form.set('result', snapshotResult)
      form.set('remark', snapshotRemark)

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
          lastSavedResult = snapshotResult
          lastSavedRemark = snapshotRemark
          status = 'saved'
          errorMsg = ''
        }
      } catch {
        status = 'error'
        errorMsg = 'Network error while saving'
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
      let { hasFindingLinked, createFindingAction, csrf, entryId, returnTo, isPostApproval } = handle.props
      let needsRemark = Boolean(result && RESULT_REQUIRES_REMARK.has(result) && !remark.trim())
      let needsFinding = !isPostApproval && result === 'D' && !hasFindingLinked

      return (
        <div mix={[wrapperStyle]}>
          <div mix={[topRowStyle]}>
            <select
              aria-label={isPostApproval ? 'Post-approval result' : 'Checklist result'}
              value={result}
              mix={[
                selectStyle,
                on('change', (event) => {
                  let el = event.currentTarget
                  if (el instanceof HTMLSelectElement) {
                    result = el.value
                    handle.update()
                    void flushSave()
                  }
                }),
              ]}
            >
              <option value="">—</option>
              {RESULT_CODES.map((code) => (
                <option key={code} value={code} selected={result === code}>
                  {code}
                </option>
              ))}
            </select>
            {status === 'saving' ? (
              <span mix={[statusSavingStyle]}>Saving…</span>
            ) : status === 'saved' ? (
              <span mix={[statusSavedStyle]}>✓ Saved</span>
            ) : status === 'error' ? (
              <span mix={[statusErrorStyle]} title={errorMsg}>⚠ {errorMsg}</span>
            ) : null}
          </div>

          <input
            type="text"
            aria-label={isPostApproval ? 'Post-approval remark' : 'Remark or N/A reason'}
            value={remark}
            placeholder={
              isPostApproval
                ? 'Post-approval remark'
                : needsRemark
                  ? 'Remark / N/A reason required *'
                  : 'Remark or N/A reason'
            }
            mix={[
              remarkInputStyle,
              ...(needsRemark ? [remarkRequiredStyle] : []),
              on('input', (event) => {
                let el = event.currentTarget
                if (el instanceof HTMLInputElement) {
                  remark = el.value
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

          {hasFindingLinked ? (
            <span mix={[badgeWarnStyle]}>Finding Linked</span>
          ) : needsFinding && createFindingAction ? (
            <form method="post" action={createFindingAction}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="entry_id" value={String(entryId)} />
              {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
              <button type="submit" mix={[actionButtonStyle]}>
                + Raise Finding / Condition
              </button>
            </form>
          ) : null}
        </div>
      )
    }
  },
)
