export interface VesselIdentityInput {
  imo_number?: string | null
  builder_name?: string | null
  yard_hull_no?: string | null
  official_number?: string | null
  registry_number?: string | null
  class_number?: number | string | null
  identity_label?: string | null
}

/**
 * Canonical vessel identity display helper (ADR-0046 D-3):
 * IMO <n> -> Yard <builder>/<hull> -> Official/Reg number, always with Class #.
 */
export function formatVesselIdentity(row: VesselIdentityInput): string {
  if (row.identity_label && row.identity_label.trim().length > 0) {
    return row.identity_label.trim()
  }
  let primary: string
  if (row.imo_number && row.imo_number.trim().length > 0) {
    primary = `IMO ${row.imo_number.trim()}`
  } else if (row.yard_hull_no && row.yard_hull_no.trim().length > 0) {
    let builder = row.builder_name?.trim() || 'Unknown Yard'
    primary = `Yard ${builder}/${row.yard_hull_no.trim()}`
  } else if (row.official_number && row.official_number.trim().length > 0) {
    primary = `Official ${row.official_number.trim()}`
  } else if (row.registry_number && row.registry_number.trim().length > 0) {
    primary = `Reg ${row.registry_number.trim()}`
  } else {
    primary = 'Unnumbered'
  }
  if (row.class_number != null && String(row.class_number).trim().length > 0) {
    return `${primary} (Class #${row.class_number})`
  }
  return primary
}
