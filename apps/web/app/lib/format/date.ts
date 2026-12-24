// Single shared date/time formatting and calendar-day arithmetic module (P1-T4).

const ISO_DATE_RE = /^(\d{4})-(\d{2})-(\d{2})/

/**
 * Format an ISO date or timestamp string as `YYYY-MM-DD`, returning `fallback` (default `'—'`)
 * when null, undefined, or empty.
 */
export function formatDate(value: string | null | undefined, fallback = '—'): string {
  if (!value) return fallback
  let trimmed = value.trim()
  if (!trimmed) return fallback
  let match = ISO_DATE_RE.exec(trimmed)
  if (match) return `${match[1]}-${match[2]}-${match[3]}`
  return trimmed.slice(0, 10)
}

/**
 * Format an ISO timestamp string as `YYYY-MM-DD HH:mm UTC` (or in the requested IANA timeZone).
 */
export function formatDateTime(
  value: string | null | undefined,
  opts?: { timeZone?: string; fallback?: string },
): string {
  let fallback = opts?.fallback ?? '—'
  if (!value) return fallback
  let d = new Date(value)
  if (Number.isNaN(d.getTime())) return value

  if (opts?.timeZone) {
    let parts = new Intl.DateTimeFormat('en-CA', {
      timeZone: opts.timeZone,
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
      hour12: false,
    }).formatToParts(d)
    let get = (t: string) => parts.find((p) => p.type === t)?.value ?? ''
    return `${get('year')}-${get('month')}-${get('day')} ${get('hour')}:${get('minute')} ${opts.timeZone}`
  }

  let iso = d.toISOString()
  return `${iso.slice(0, 10)} ${iso.slice(11, 16)} UTC`
}

/**
 * Pure calendar-day difference (`toIsoDate - fromIsoDate`) using UTC midnight
 * without relying on `Date.parse(\`${d}T00:00:00Z\`)`.
 */
function parseValidUtcDateMs(value: string): number {
  let m = ISO_DATE_RE.exec(value.trim())
  if (!m) return Number.NaN
  let year = Number(m[1])
  let month = Number(m[2])
  let day = Number(m[3])
  let ms = Date.UTC(year, month - 1, day)
  let d = new Date(ms)
  if (
    d.getUTCFullYear() !== year ||
    d.getUTCMonth() !== month - 1 ||
    d.getUTCDate() !== day
  ) {
    return Number.NaN
  }
  return ms
}

export function daysBetween(fromIsoDate: string, toIsoDate: string): number {
  let msA = parseValidUtcDateMs(fromIsoDate)
  let msB = parseValidUtcDateMs(toIsoDate)
  if (Number.isNaN(msA) || Number.isNaN(msB)) return Number.NaN
  return Math.round((msB - msA) / 86_400_000)
}
