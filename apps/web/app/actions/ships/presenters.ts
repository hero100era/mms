export const SHIP_STATUS_LABELS: Record<string, string> = {
  in_service: 'In Service',
  laid_up: 'Laid Up',
  under_construction: 'Under Construction',
  decommissioned: 'Decommissioned',
}

export const PARTY_ROLE_LABELS: Record<string, string> = {
  registered_owner: 'Registered Owner',
  bareboat_charterer: 'Bareboat Charterer',
  doc_company: 'DOC Company',
  ism_manager: 'ISM Manager',
  isps_operator: 'ISPS Operator',
  commercial_operator: 'Commercial Operator',
  builder: 'Builder',
  agent: 'Agent',
  mlc_owner: 'MLC Owner',
}

export function formatShipStatus(status: string | null | undefined): string {
  if (!status) return 'Unknown'
  return SHIP_STATUS_LABELS[status] ?? status.replace(/_/g, ' ')
}

export function formatPartyRole(role: string | null | undefined): string {
  if (!role) return '—'
  return PARTY_ROLE_LABELS[role] ?? role.replace(/_/g, ' ')
}

export function formatDate(value: string | null | undefined): string {
  if (!value) return '—'
  let d = new Date(value)
  if (Number.isNaN(d.getTime())) return value
  return d.toISOString().slice(0, 10)
}

export function formatNumber(value: number | string | null | undefined, unit?: string): string {
  if (value === null || value === undefined || value === '') return '—'
  let num = typeof value === 'number' ? value : Number(value)
  let formatted = Number.isNaN(num) ? String(value) : num.toLocaleString()
  return unit ? `${formatted} ${unit}` : formatted
}

export function formatText(value: string | number | null | undefined): string {
  if (value === null || value === undefined || value === '') return '—'
  return String(value)
}

export function formatSociety(code: string | null | undefined, name: string | null | undefined): string {
  if (!code && !name) return '—'
  if (name && code) return `${name} (${code})`
  return name ?? code ?? '—'
}

type ScheduleWindowState = 'overdue' | 'due' | 'in_window' | 'scheduled' | 'inactive'

interface ScheduleWindowEvaluation {
  state: ScheduleWindowState
  label: string
  tone: 'danger' | 'warn' | 'info' | 'neutral'
  requestable: boolean
}

export function evaluateSurveyScheduleWindow(
  sa: {
    schedule_status?: string | null
    schedule_status_name?: string | null
    range_from_date?: string | null
    next_due_date?: string | null
    range_to_date?: string | null
    postponement_date?: string | null
  },
  now: Date = new Date(),
): ScheduleWindowEvaluation {
  let status = (sa.schedule_status ?? '').toUpperCase()
  if (status === 'C' || status === 'X') {
    return {
      state: 'inactive',
      label: sa.schedule_status_name ?? 'Completed',
      tone: 'neutral',
      requestable: false,
    }
  }

  let today = now.toISOString().slice(0, 10)
  let rangeTo = formatIsoDate(sa.range_to_date)
  let nextDue = formatIsoDate(sa.next_due_date)
  let rangeFrom = formatIsoDate(sa.range_from_date)
  let postponed = formatIsoDate(sa.postponement_date)

  let baseCutoff = rangeTo ?? nextDue
  let effectiveCutoff =
    postponed && (!baseCutoff || postponed > baseCutoff) ? postponed : baseCutoff

  if (status === 'O' || (effectiveCutoff && today > effectiveCutoff)) {
    return { state: 'overdue', label: 'Overdue', tone: 'danger', requestable: true }
  }
  if (nextDue && today >= nextDue) {
    return { state: 'due', label: 'Due', tone: 'warn', requestable: true }
  }
  if (rangeFrom && today >= rangeFrom) {
    return { state: 'in_window', label: 'In Window', tone: 'info', requestable: true }
  }
  if (status === 'D') {
    return { state: 'due', label: 'Due', tone: 'warn', requestable: true }
  }

  return {
    state: 'scheduled',
    label: sa.schedule_status_name ?? 'Scheduled',
    tone: 'neutral',
    requestable: false,
  }
}

function formatIsoDate(value: string | null | undefined): string | null {
  if (!value) return null
  let d = new Date(value)
  if (Number.isNaN(d.getTime())) return null
  return d.toISOString().slice(0, 10)
}
