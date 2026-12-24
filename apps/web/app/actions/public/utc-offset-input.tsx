import { clientEntry, ref } from 'remix/component'
import type { Handle } from 'remix/component'

export interface UtcOffsetInputProps {
  name?: string
}

function computeOffsetForForm(form: HTMLFormElement | null): string {
  let targetDate = new Date()
  if (form) {
    let dtInput = form.querySelector<HTMLInputElement>('input[type="datetime-local"]')
    if (dtInput && dtInput.value) {
      let parsed = new Date(dtInput.value)
      if (!Number.isNaN(parsed.getTime())) {
        targetDate = parsed
      }
    }
  }
  return String(-targetDate.getTimezoneOffset())
}

export const UtcOffsetInput = clientEntry(
  import.meta.url,
  function UtcOffsetInput(handle: Handle<UtcOffsetInputProps>) {
    return () => {
      let name = handle.props.name ?? 'utc_offset_minutes'
      return (
        <input
          type="hidden"
          name={name}
          data-mms-tz-offset="true"
          mix={[
            ref((node, signal) => {
              let sync = () => {
                node.value = computeOffsetForForm(node.form)
              }
              sync()
              let form = node.form
              if (form) {
                form.addEventListener(
                  'change',
                  (event) => {
                    if (event.target instanceof HTMLInputElement && event.target.type === 'datetime-local') {
                      sync()
                    }
                  },
                  { signal },
                )
              }
            }),
          ]}
        />
      )
    }
  },
)
