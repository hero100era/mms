// S-4: Single-source capability-to-role matrix for the BFF.
// Mirrors the canonical `iam.capability` table seeded in `db/seed/020_iam_reference.sql`.
// Controllers should import role sets from here (or `actions/roles.ts`) rather than
// repeating ad-hoc role lists across files.

export const CAPABILITY_ROLES = {
  'job.read': [
    'int_surveyor',
    'int_auditor',
    'int_coordinator',
    'int_manager',
    'int_compliance',
    'int_training',
    'int_hr',
    'int_finance',
  ],
  'job.write': ['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager'],
  'job.assign': ['int_coordinator', 'int_manager'],
  'qual.practical.record': [
    'int_surveyor',
    'int_auditor',
    'int_coordinator',
    'int_manager',
    'int_hr',
    'int_training',
    'int_compliance',
  ],
  'qual.practical.sign_off': [
    'int_surveyor',
    'int_auditor',
    'int_manager',
    'int_compliance',
  ],
  'qual.monitoring.create': [
    'int_surveyor',
    'int_auditor',
    'int_manager',
    'int_hr',
    'int_training',
    'int_compliance',
  ],
  'qual.matrix.save': ['int_hr', 'int_training', 'int_compliance'],
  'qual.matrix.override.propose': ['int_hr', 'int_training', 'int_compliance'],
  'qual.matrix.override.approve': ['int_compliance', 'int_manager'],
  'cert.issue': ['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance'],
  'cert.template.publish': ['int_compliance', 'int_manager'],
  'flag.matrix.edit': ['int_compliance', 'int_manager'],
} as const satisfies Record<string, readonly string[]>

export type CapabilityCode = keyof typeof CAPABILITY_ROLES

export const INTERNAL_JOB_ROLES = [
  ...CAPABILITY_ROLES['job.read'],
  'int_viewer',
  'int_sysadmin',
] as const

export const JOB_WRITE_ROLES = CAPABILITY_ROLES['job.write']
export const JOB_ASSIGN_ROLES = CAPABILITY_ROLES['job.assign']
export const CERT_ISSUE_ROLES = CAPABILITY_ROLES['cert.issue']
export const CERT_TEMPLATE_PUBLISH_ROLES = CAPABILITY_ROLES['cert.template.publish']
export const FLAG_MATRIX_EDIT_ROLES = CAPABILITY_ROLES['flag.matrix.edit']

export const INTERNAL_STAFF_ROLES = [
  'int_viewer',
  'int_surveyor',
  'int_auditor',
  'int_coordinator',
  'int_manager',
  'int_compliance',
  'int_hr',
  'int_training',
  'int_finance',
  'int_sysadmin',
] as const

export const QUAL_PRACTICAL_RECORD_ROLES = CAPABILITY_ROLES['qual.practical.record']
export const QUAL_PRACTICAL_SIGN_OFF_ROLES = CAPABILITY_ROLES['qual.practical.sign_off']
export const QUAL_MONITORING_CREATE_ROLES = CAPABILITY_ROLES['qual.monitoring.create']
export const QUAL_MATRIX_SAVE_ROLES = CAPABILITY_ROLES['qual.matrix.save']

export function hasCapability(role: string | undefined | null, capability: CapabilityCode): boolean {
  if (!role) return false
  return (CAPABILITY_ROLES[capability] as readonly string[]).includes(role)
}

export const can = hasCapability
