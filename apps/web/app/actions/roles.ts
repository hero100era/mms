export const FLEET_MANAGER_ROLES = [
  'int_surveyor',
  'int_auditor',
  'int_coordinator',
  'int_manager',
] as const

export const SURVEY_REQUEST_ROLES = [
  'ext_user',
  'int_coordinator',
  'int_manager',
  'int_sysadmin',
] as const

export const TRIAGE_ROLES = ['int_coordinator', 'int_manager'] as const

export const ORG_OFFICE_ROLES = [
  'int_surveyor',
  'int_auditor',
  'int_coordinator',
  'int_manager',
  'int_sysadmin',
] as const

export const FLEET_MANAGER_ROLE_SET: ReadonlySet<string> = new Set(FLEET_MANAGER_ROLES)
export const SURVEY_REQUEST_ROLE_SET: ReadonlySet<string> = new Set(SURVEY_REQUEST_ROLES)
export const ORG_OFFICE_ROLE_SET: ReadonlySet<string> = new Set(ORG_OFFICE_ROLES)

/** Human-readable labels for capability roles (raw codes are technical identifiers only). */
export const ROLE_LABELS: Record<string, string> = {
  int_viewer: 'Viewer',
  int_surveyor: 'Surveyor',
  int_auditor: 'Auditor',
  int_coordinator: 'Coordinator',
  int_manager: 'Manager',
  int_compliance: 'Compliance',
  int_hr: 'Human Resources',
  int_training: 'HO Training',
  int_finance: 'Finance',
  int_sysadmin: 'System Administrator',
  ext_user: 'External Requester',
}

export function roleLabel(role: string): string {
  return ROLE_LABELS[role] ?? role
}
