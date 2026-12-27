import { clientEntry, css, on, ref } from 'remix/component'
import type { Handle } from 'remix/component'

export interface InlineSelectOption {
  value: string
  label: string
}

export interface InlineSelectDialogEditorProps {
  dialogId: string
  action: string
  csrf: string
  fieldName: string
  fieldLabel: string
  inputType?: 'select' | 'text' | 'number' | 'date'
  step?: string
  min?: number
  maxLength?: number
  placeholder?: string
  monoDisplay?: boolean
  currentValue?: string | null
  currentDisplayName?: string | null
  emptyOptionLabel?: string
  emptyLabel?: string
  dialogTitle: string
  defaultReason: string
  options?: InlineSelectOption[]
  hiddenFields?: Record<string, string>
}

const inlineRowStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: '0.5rem',
  maxWidth: '100%',
})

const mutedValueStyle = css({
  color: 'var(--muted)',
  fontStyle: 'italic',
})

const monoValueStyle = css({
  fontFamily: 'ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace',
})

const editTriggerStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.25rem',
  padding: '0.1rem 0.25rem',
  border: 'none',
  backgroundColor: 'transparent',
  color: 'var(--accent)',
  fontFamily: 'inherit',
  fontSize: '0.8rem',
  fontWeight: 500,
  whiteSpace: 'nowrap',
  cursor: 'pointer',
  '&:hover': { textDecoration: 'underline' },
})

const dialogStyle = css({
  padding: 0,
  border: '1px solid var(--line)',
  borderRadius: '10px',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  width: 'min(27rem, calc(100vw - 2rem))',
  maxWidth: '100%',
  boxShadow: '0 20px 45px rgba(15, 23, 42, 0.28)',
  margin: 'auto',
  '&:modal': {
    overscrollBehavior: 'contain',
  },
  '&::backdrop': {
    backgroundColor: 'rgba(15, 23, 42, 0.45)',
    overflow: 'hidden',
    overscrollBehavior: 'contain',
  },
})

const dialogBodyStyle = css({
  padding: '1.25rem 1.35rem',
})

const dialogTitleStyle = css({
  margin: '0 0 0.9rem',
  fontSize: '1.08rem',
  fontWeight: 700,
  color: 'var(--ink)',
})

const fieldStackStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.85rem',
})

const fieldLabelStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.35rem',
  fontSize: '0.85rem',
  fontWeight: 600,
  color: 'var(--ink)',
})

const fieldInputStyle = css({
  width: '100%',
  minBlockSize: '38px',
  padding: '0.45rem 0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  fontFamily: 'inherit',
  fontSize: '0.9rem',
})

const dialogActionsStyle = css({
  display: 'flex',
  justifyContent: 'flex-end',
  gap: '0.6rem',
  marginTop: '1.15rem',
})

const cancelButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minBlockSize: '34px',
  padding: '0.4rem 0.85rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  fontFamily: 'inherit',
  fontSize: '0.86rem',
  fontWeight: 600,
  cursor: 'pointer',
  '&:hover': { backgroundColor: 'var(--row-hover)' },
})

const saveButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minBlockSize: '34px',
  padding: '0.4rem 0.95rem',
  borderRadius: '7px',
  border: '1px solid transparent',
  backgroundColor: 'var(--accent)',
  color: 'var(--accent-ink)',
  fontFamily: 'inherit',
  fontSize: '0.86rem',
  fontWeight: 600,
  cursor: 'pointer',
  '&:hover': { backgroundColor: 'var(--accent-hover)' },
})

function isPointerOutsideDialog(event: PointerEvent, dialog: HTMLDialogElement): boolean {
  let rect = dialog.getBoundingClientRect()
  return (
    event.clientX < rect.left ||
    event.clientX > rect.right ||
    event.clientY < rect.top ||
    event.clientY > rect.bottom
  )
}

export const InlineSelectDialogEditor = clientEntry(
  import.meta.url,
  function InlineSelectDialogEditor(handle: Handle<InlineSelectDialogEditorProps>) {
    let dialogEl: HTMLDialogElement | undefined

    return () => {
      let {
        dialogId,
        action,
        csrf,
        fieldName,
        fieldLabel,
        inputType = 'select',
        step,
        min,
        maxLength,
        placeholder,
        monoDisplay = false,
        currentValue,
        currentDisplayName,
        emptyOptionLabel = '-- None --',
        emptyLabel = '—',
        dialogTitle,
        defaultReason,
        options = [],
        hiddenFields,
      } = handle.props

      let headingId = `${dialogId}-title`

      return (
        <div mix={inlineRowStyle}>
          <span>
            {currentDisplayName ? (
              monoDisplay ? (
                <span mix={monoValueStyle}>{currentDisplayName}</span>
              ) : (
                currentDisplayName
              )
            ) : (
              <span mix={mutedValueStyle}>{emptyLabel}</span>
            )}
          </span>
          <button
            type="button"
            mix={[
              editTriggerStyle,
              on('click', () => {
                dialogEl?.showModal()
                if (dialogEl) {
                  dialogEl.querySelector<HTMLElement>('select, input:not([type="hidden"]), textarea, button')?.focus()
                }
              }),
            ]}
            title={dialogTitle}
            aria-label={`${dialogTitle} — Edit`}
          >
            <svg width="13" height="13" viewBox="0 0 16 16" fill="none" aria-hidden="true">
              <path
                d="M11.8 1.8a1.4 1.4 0 0 1 2 2L5.2 12.4l-2.9.8.8-2.9 8.7-8.5Z"
                stroke="currentColor"
                strokeWidth="1.4"
                strokeLinecap="round"
                strokeLinejoin="round"
              />
            </svg>
            Edit
          </button>

          <dialog
            id={dialogId}
            aria-labelledby={headingId}
            {...({ closedby: 'any' } as Record<string, unknown>)}
            mix={[
              dialogStyle,
              ref((node, signal) => {
                if (!(node instanceof HTMLDialogElement)) return
                dialogEl = node
                if ('closedBy' in HTMLDialogElement.prototype) return

                let pressedOutside = false
                node.addEventListener(
                  'pointerdown',
                  (event) => {
                    pressedOutside = isPointerOutsideDialog(event, node)
                  },
                  { signal },
                )
                node.addEventListener(
                  'pointerup',
                  (event) => {
                    if (pressedOutside && isPointerOutsideDialog(event, node)) {
                      node.close()
                    }
                    pressedOutside = false
                  },
                  { signal },
                )
              }),
            ]}
          >
            <div mix={dialogBodyStyle}>
              <h2 id={headingId} mix={dialogTitleStyle}>
                {dialogTitle}
              </h2>
              <form
                method="post"
                action={action}
                mix={[
                  fieldStackStyle,
                  on('submit', () => {
                    dialogEl?.close()
                  }),
                ]}
              >
                <input type="hidden" name="_csrf" value={csrf} />
                {hiddenFields
                  ? Object.entries(hiddenFields).map(([name, value]) => (
                      <input key={name} type="hidden" name={name} value={value} />
                    ))
                  : null}
                <label mix={fieldLabelStyle}>
                  {fieldLabel}
                  {inputType === 'select' ? (
                    <select name={fieldName} mix={fieldInputStyle}>
                      <option value="">{emptyOptionLabel}</option>
                      {options.map((opt) => (
                        <option
                          key={opt.value}
                          value={opt.value}
                          selected={currentValue === opt.value}
                        >
                          {opt.label}
                        </option>
                      ))}
                    </select>
                  ) : inputType === 'date' ? (
                    <input
                      type="date"
                      name={fieldName}
                      defaultValue={currentValue ?? ''}
                      mix={fieldInputStyle}
                    />
                  ) : inputType === 'number' ? (
                    <input
                      type="number"
                      name={fieldName}
                      defaultValue={currentValue ?? ''}
                      step={step}
                      min={min}
                      placeholder={placeholder}
                      mix={fieldInputStyle}
                    />
                  ) : (
                    <input
                      type="text"
                      name={fieldName}
                      defaultValue={currentValue ?? ''}
                      maxLength={maxLength}
                      placeholder={placeholder}
                      mix={fieldInputStyle}
                    />
                  )}
                </label>
                <label mix={fieldLabelStyle}>
                  Reason
                  <input
                    type="text"
                    name="reason"
                    placeholder="Reason for update"
                    defaultValue={defaultReason}
                    required
                    minLength={5}
                    maxLength={200}
                    mix={fieldInputStyle}
                  />
                </label>
                <div mix={dialogActionsStyle}>
                  <button
                    type="button"
                    mix={[
                      cancelButtonStyle,
                      on('click', () => {
                        dialogEl?.close()
                      }),
                    ]}
                  >
                    Cancel
                  </button>
                  <button type="submit" mix={saveButtonStyle}>
                    Save
                  </button>
                </div>
              </form>
            </div>
          </dialog>
        </div>
      )
    }
  },
)
