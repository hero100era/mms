export function formatClassStatusLabel(code: string | null | undefined): string {
  switch (code) {
    case 'maintained':
      return 'Class Maintained'
    case 'maintained_with_conditions':
      return 'Class Maintained Subject to Conditions of Class'
    case 'suspended':
      return 'Class Suspended'
    case 'withdrawn':
      return 'Class Withdrawn'
    case 'not_applicable':
      return 'Not Applicable (Statutory / Non-Class)'
    default:
      return 'Class Maintained'
  }
}

export function formatFindingActionStatus(status: string | null | undefined): string {
  let code = (status ?? 'A').toUpperCase()
  if (code === 'C') return 'Cleared / Closed Onboard'
  if (code === 'P') return 'Postponed'
  return 'Imposed / Open'
}
