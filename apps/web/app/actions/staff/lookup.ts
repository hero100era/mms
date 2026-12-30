import type { JobAssignableStaffRow, OrgChartNodeRow, PgrstClient, UserDirectoryRow } from '@mms/pgrst-client'
import type { StaffPickerOption } from '../public/staff-picker.tsx'

const ORG_CHART_PICKER_SELECT =
  'user_id,display_name,email,status,job_title_code,job_title,unit_id,unit_code,unit_name'

export function orgChartNodeToPickerOption(
  row: Pick<
    OrgChartNodeRow,
    'user_id' | 'display_name' | 'email' | 'status' | 'job_title_code' | 'job_title' | 'unit_code' | 'unit_name'
  >,
): StaffPickerOption {
  return {
    id: row.user_id,
    displayName: row.display_name,
    email: row.email ?? null,
    jobTitle: row.job_title ?? row.job_title_code ?? null,
    unitCode: row.unit_code ?? null,
    unitName: row.unit_name ?? null,
    status: row.status ?? null,
  }
}

export function userDirectoryToPickerOption(row: UserDirectoryRow): StaffPickerOption {
  return {
    id: row.id,
    displayName: row.display_name,
    email: row.email ?? null,
    jobTitle: row.title ?? null,
  }
}

export function assignableStaffToPickerOption(u: JobAssignableStaffRow): StaffPickerOption {
  let tierLabel =
    u.scope_tier === 'station'
      ? 'Station'
      : u.scope_tier === 'region'
        ? 'Region'
        : 'Global'
  let badgeTone: StaffPickerOption['badgeTone'] = u.has_suspended_matrix
    ? 'warn'
    : u.scope_tier === 'station'
      ? 'success'
      : u.scope_tier === 'region'
        ? 'info'
        : 'neutral'

  let detailParts: string[] = []
  if (u.grade !== null && u.grade !== undefined) detailParts.push(`Grade ${u.grade}`)
  if (u.has_countersign_qual) detailParts.push('Countersign')
  else if (u.has_release_qual) detailParts.push('Qualified')
  if (u.flag_codes && u.flag_codes.length > 0) detailParts.push(`Flags: ${u.flag_codes.join('/')}`)
  if (u.matrix_match_status === 'matched') detailParts.push('Matrix OK')
  else if (u.matrix_match_status === 'partial') {
    let matched = u.matrix_matched_cells?.length ?? 0
    let total = matched + (u.matrix_missing_cells?.length ?? 0)
    detailParts.push(`Partial Matrix (${matched}/${total})`)
  } else if (u.matrix_match_status === 'missing') {
    detailParts.push('No Matrix Match')
  }
  if (u.has_suspended_matrix) detailParts.push('[SUSPENDED QUAL]')

  return {
    id: u.id,
    displayName: u.display_name,
    jobTitle: u.job_title_label ?? u.job_title_code ?? null,
    unitCode: u.unit_code ?? null,
    unitName: u.unit_name ?? null,
    badge: u.has_suspended_matrix ? 'Suspended' : tierLabel,
    badgeTone,
    detail: detailParts.length > 0 ? detailParts.join(' · ') : null,
  }
}

/**
 * O(1) lookup for a single pre-selected staff member on SSR without loading the full directory.
 */
export async function resolveStaffPickerOption(
  client: PgrstClient,
  userId: string | null | undefined,
): Promise<StaffPickerOption | null> {
  if (!userId) return null
  try {
    let nodes = await client.select('org_chart_nodes', {
      select: ORG_CHART_PICKER_SELECT,
      user_id: `eq.${userId}`,
      limit: '1',
    })
    if (nodes[0]) {
      return orgChartNodeToPickerOption(nodes[0])
    }
  } catch {
    // Fall back to user_directory below.
  }

  try {
    let rows = await client.select('user_directory', {
      id: `eq.${userId}`,
      limit: '1',
    })
    if (rows[0]) {
      return userDirectoryToPickerOption(rows[0])
    }
  } catch {
    // Return null if not found or inaccessible.
  }

  return null
}

/**
 * Resolves either a requested user ID or a sensible default (first staff member other than `preferExcludeUserId`)
 * using at most 2 rows instead of scanning the entire directory.
 */
export async function resolveDefaultStaffPickerOption(
  client: PgrstClient,
  requestedUserId: string | null | undefined,
  preferExcludeUserId?: string,
): Promise<StaffPickerOption | null> {
  if (requestedUserId) {
    let found = await resolveStaffPickerOption(client, requestedUserId)
    if (found) return found
  }

  try {
    let nodes = await client.select('org_chart_nodes', {
      select: ORG_CHART_PICKER_SELECT,
      order: 'display_name.asc',
      limit: '2',
    })
    let picked =
      (preferExcludeUserId ? nodes.find((n) => n.user_id !== preferExcludeUserId) : undefined) ??
      nodes[0]
    if (picked) {
      return orgChartNodeToPickerOption(picked)
    }
  } catch {
    // Fall back to user_directory below.
  }

  try {
    let rows = await client.select('user_directory', {
      order: 'display_name.asc',
      limit: '2',
    })
    let picked =
      (preferExcludeUserId ? rows.find((r) => r.id !== preferExcludeUserId) : undefined) ?? rows[0]
    return picked ? userDirectoryToPickerOption(picked) : null
  } catch {
    return null
  }
}
