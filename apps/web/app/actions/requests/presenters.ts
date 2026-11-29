export function getStatusBadgeInfo(status: string): { bg: string; label: string; isLight: boolean } {
  let bg = '#6c757d'
  let label = status
  if (status === 'draft') {
    bg = '#ffc107'
    label = 'Draft'
  } else if (status === 'submitted') {
    bg = '#0d6efd'
    label = 'Submitted (Pending Triage)'
  } else if (status === 'accepted') {
    bg = '#198754'
    label = 'Accepted'
  } else if (status === 'clarification_requested') {
    bg = '#fd7e14'
    label = 'Clarification Requested'
  } else if (status === 'rejected') {
    bg = '#dc3545'
    label = 'Rejected'
  }
  return { bg, label, isLight: status === 'draft' }
}
