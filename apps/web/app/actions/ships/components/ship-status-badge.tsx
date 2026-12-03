import type { Handle } from 'remix/component'
import { badgeToneStyles } from '../../theme.ts'
import { formatShipStatus } from '../presenters.ts'

const STATUS_BADGE_MAP: Record<string, { tone: keyof typeof badgeToneStyles; symbol: string }> = {
  in_service: { tone: 'success', symbol: '●' },
  laid_up: { tone: 'warn', symbol: '⏸' },
  under_construction: { tone: 'info', symbol: '◐' },
  decommissioned: { tone: 'neutral', symbol: '○' },
}

export function ShipStatusBadge(handle: Handle<{ status: string | null | undefined }>) {
  return () => {
    let { status } = handle.props
    let mapped = (status ? STATUS_BADGE_MAP[status] : undefined) ?? { tone: 'neutral', symbol: '○' }

    return (
      <span mix={badgeToneStyles[mapped.tone]}>
        <span aria-hidden="true">{mapped.symbol}</span>
        {formatShipStatus(status)}
      </span>
    )
  }
}
