import { clientEntry, css, on } from 'remix/component'
import type { Handle } from 'remix/component'

export interface AutoSubmitCheckboxProps {
  name: string
  value?: string
  checked: boolean
  label: string
  ariaLabel?: string
  title?: string
}

const checkboxLabelStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.4rem',
  fontSize: '0.84rem',
  fontWeight: 500,
  color: '#1e293b',
  cursor: 'pointer',
  userSelect: 'none',
  whiteSpace: 'normal',
  lineHeight: 1.25,
})

const checkboxInputStyle = css({
  width: '1rem',
  height: '1rem',
  flexShrink: 0,
  margin: 0,
  cursor: 'pointer',
  accentColor: '#0f766e',
})

export const AutoSubmitCheckbox = clientEntry(
  import.meta.url,
  function AutoSubmitCheckbox(handle: Handle<AutoSubmitCheckboxProps>) {
    return () => {
      let { name, value = 'true', checked, label, ariaLabel, title } = handle.props
      return (
        <label mix={[checkboxLabelStyle]} title={title}>
          <input
            type="checkbox"
            name={name}
            value={value}
            defaultChecked={checked}
            aria-label={ariaLabel ?? label}
            mix={[
              checkboxInputStyle,
              on('change', (event) => {
                let input = event.currentTarget
                if (input instanceof HTMLInputElement) {
                  input.form?.requestSubmit()
                }
              }),
            ]}
          />
          <span>{label}</span>
        </label>
      )
    }
  },
)
