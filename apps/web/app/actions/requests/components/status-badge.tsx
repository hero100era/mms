import type { Handle } from 'remix/component'
import { badgeToneStyles } from '../../theme.ts'
import { getStatusLabel } from '../presenters.ts'

const STATUS_TONE: Record<string, { tone: keyof typeof badgeToneStyles; symbol: string }> = {
  draft: { tone: 'warn', symbol: '○' },
  submitted: { tone: 'info', symbol: '◐' },
  accepted: { tone: 'success', symbol: '●' },
  clarification_requested: { tone: 'warn', symbol: '▲' },
  rejected: { tone: 'danger', symbol: '✕' },
  cancelled: { tone: 'neutral', symbol: '⊘' },
}

export function StatusBadge(handle: Handle<{ status: string }>) {
  return () => {
    let { status } = handle.props
    let label = getStatusLabel(status)
    let mapped = STATUS_TONE[status] ?? { tone: 'neutral', symbol: '○' }

    return (
      <span mix={badgeToneStyles[mapped.tone]}>
        <span aria-hidden="true">{mapped.symbol}</span>
        {label}
      </span>
    )
  }
}
