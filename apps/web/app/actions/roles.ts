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

export const FLEET_MANAGER_ROLE_SET: ReadonlySet<string> = new Set(FLEET_MANAGER_ROLES)
export const SURVEY_REQUEST_ROLE_SET: ReadonlySet<string> = new Set(SURVEY_REQUEST_ROLES)
