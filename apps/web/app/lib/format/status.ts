// Single shared status-to-tone mapping module (P1-T4).

export type StatusTone = 'ok' | 'warn' | 'danger' | 'info' | 'muted'

const OK_STATUSES = new Set([
  'active',
  'AUTHORIZED',
  'admin_issued',
  'party',
  'territorial_extension',
  'approved',
  'completed',
  'closed',
  'valid',
])

const WARN_STATUSES = new Set([
  'pending_review',
  'APPROVAL_REQUIRED',
  'submitted_to_admin',
  'pending',
  'suspended_by_class',
  'expiring',
  'in_progress',
])

const DANGER_STATUSES = new Set([
  'suspended',
  'NOT_AUTHORIZED',
  'revoked',
  'non_party',
  'denounced',
  'expired',
  'rejected',
  'failed',
])

const INFO_STATUSES = new Set(['requested'])

/**
 * Map a domain status code to a semantic badge tone.
 * Note: for ship class notations where `suspended` renders as `warn`, pass `{ suspendedAsWarn: true }`.
 */
export function statusTone(
  status: string | null | undefined,
  opts?: { suspendedAsWarn?: boolean },
): StatusTone {
  if (!status) return 'muted'
  if (opts?.suspendedAsWarn && status === 'suspended') return 'warn'
  if (OK_STATUSES.has(status)) return 'ok'
  if (INFO_STATUSES.has(status)) return 'info'
  if (WARN_STATUSES.has(status)) return 'warn'
  if (DANGER_STATUSES.has(status)) return 'danger'
  return 'muted'
}
