const STATUS_LABELS: Record<string, string> = {
  draft: 'Draft',
  submitted: 'Submitted (Pending Triage)',
  accepted: 'Accepted',
  clarification_requested: 'Clarification Requested',
  rejected: 'Rejected',
  cancelled: 'Cancelled',
}

export function getStatusLabel(status: string): string {
  return STATUS_LABELS[status] ?? status
}

export function formatUtcDateTime(value: string | null | undefined): string {
  if (!value) return '—'
  let date = new Date(value)
  if (Number.isNaN(date.getTime())) return value
  return `${date.toISOString().slice(0, 16).replace('T', ' ')} UTC`
}
