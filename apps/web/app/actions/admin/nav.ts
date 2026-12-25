import { routes } from '../../routes.ts'

export type AdminModuleKey =
  | 'hub'
  | 'certificate-templates'
  | 'checklist-templates'
  | 'breakdown-templates'
  | 'class-notations'
  | 'flag-delegations'
  | 'admission-rules'
  | 'applicability-rules'
  | 'retroactive-requirements'
  | 'qualifications'
  | 'training-catalog'
  | 'positions'
  | 'proposals'
  | 'org-units'
  | 'organizations'
  | 'external-users'
  | 'assignments'
  | 'break-glass'

export interface AdminNavItem {
  key: Exclude<AdminModuleKey, 'hub'>
  href: string
  label: string
  shortLabel: string
  description: string
  roles: readonly string[]
}

export interface AdminNavGroup {
  key: string
  label: string
  description: string
  items: readonly AdminNavItem[]
}

/**
 * Single source of truth for all Administration Console modules and their
 * server-enforced role visibility. Mirrors each controller's `requireRole`
 * matrix; authorization is still enforced server-side on every route.
 */
export const ADMIN_NAV_GROUPS: readonly AdminNavGroup[] = [
  {
    key: 'standards',
    label: 'Technical & Survey Standards',
    description: 'Survey checklists, ship breakdown templates, and class notation catalogues.',
    items: [
      {
        key: 'certificate-templates',
        href: routes.admin.certificateTemplates.index.href(),
        label: 'Certificate templates (RML)',
        shortLabel: 'Certificate templates',
        description: 'Upload and version RML certificate templates, configure reusable form fields, preview sample PDFs, and publish.',
        roles: ['int_compliance', 'int_manager', 'int_sysadmin'],
      },
      {
        key: 'checklist-templates',
        href: routes.admin.checklistTemplates.index.href(),
        label: 'Checklist templates & workflows',
        shortLabel: 'Checklist templates',
        description: 'Author checklist templates, versioned questions, conditions, and workflow policies.',
        roles: ['int_manager', 'int_compliance', 'int_sysadmin'],
      },
      {
        key: 'breakdown-templates',
        href: routes.admin.breakdownTemplates.index.href(),
        label: 'Breakdown templates',
        shortLabel: 'Breakdown templates',
        description: 'Manage hierarchical vessel breakdown templates, spaces, and equipment items.',
        roles: ['int_manager', 'int_compliance', 'int_sysadmin'],
      },
      {
        key: 'admission-rules',
        href: routes.admin.admissionRules.index.href(),
        label: 'Class admission standing rules',
        shortLabel: 'Admission rules',
        description: 'Manage additive Society & Flag Administration standing blockers layered on top of IACS PR1A/PR1C/PR1D/PR12/PR28.',
        roles: ['int_compliance', 'int_manager', 'int_sysadmin'],
      },
      {
        key: 'applicability-rules',
        href: routes.admin.applicabilityRules.index.href(),
        label: 'Certificate applicability rules',
        shortLabel: 'Applicability rules',
        description: 'Configure IMO & Class DNF applicability conditions (GT, length, voyage, passengers, ballast, propulsion) per certificate type.',
        roles: ['int_compliance', 'int_manager', 'int_sysadmin'],
      },
      {
        key: 'retroactive-requirements',
        href: routes.admin.retroactiveRequirements.index.href(),
        label: 'Retroactive requirements',
        shortLabel: 'Retroactive reqs',
        description: 'Author IMO, IACS, Flag, and Class retroactive rules, preview affected vessels, and roll out fleet compliance.',
        roles: ['int_compliance', 'int_manager', 'int_sysadmin'],
      },
      {
        key: 'flag-delegations',
        href: routes.admin.flagDelegations.index.href(),
        label: 'Flag delegations & issuance policy',
        shortLabel: 'Flag delegations',
        description: 'Govern each Flag Administration RO Agreement, 3-grid authorization matrix, IMO ratifications, and live authorization preview.',
        roles: ['int_compliance', 'int_manager', 'int_sysadmin'],
      },
      {
        key: 'class-notations',
        href: routes.admin.classNotations.index.href(),
        label: 'Class notations catalogue',
        shortLabel: 'Class notations',
        description: 'Maintain class notations, parameters, survey requirements, and compatibility rules.',
        roles: ['int_manager', 'int_compliance', 'int_sysadmin'],
      },
    ],
  },
  {
    key: 'competence',
    label: 'Competence & Staffing',
    description: 'RO Code qualifications, curriculum catalogue, staff positions, and HR proposals.',
    items: [
      {
        key: 'qualifications',
        href: routes.admin.qualifications.index.href(),
        label: 'Qualifications & matrix',
        shortLabel: 'Qualifications',
        description: 'Manage staff qualification registry, matrix rows, flag delegations, and refresher sweeps.',
        roles: ['int_hr', 'int_training', 'int_compliance'],
      },
      {
        key: 'training-catalog',
        href: routes.admin.trainingCatalog.index.href(),
        label: 'Training curriculum catalog',
        shortLabel: 'Training catalog',
        description: 'Manage RO Code Appendix 2 courses, T/P modules, dependencies, and mappings.',
        roles: ['int_training', 'int_compliance', 'int_hr', 'int_sysadmin'],
      },
      {
        key: 'positions',
        href: routes.admin.positions.href(),
        label: 'Staff positions',
        shortLabel: 'Positions',
        description: 'Assign staff job titles, organizational units, and line managers.',
        roles: ['int_hr'],
      },
      {
        key: 'proposals',
        href: routes.admin.proposals.index.href(),
        label: 'Position proposals',
        shortLabel: 'Proposals',
        description: 'Review and decide directory-proposed staff positions and transfer drift.',
        roles: ['int_hr', 'int_sysadmin'],
      },
    ],
  },
  {
    key: 'organization',
    label: 'Organization & Clients',
    description: 'Regional stations, routing rules, client companies, and external portal accounts.',
    items: [
      {
        key: 'org-units',
        href: routes.admin.orgUnits.index.href(),
        label: 'Organization units',
        shortLabel: 'Org units',
        description: 'Administer regional stations, org-unit hierarchy, coverage, and routing.',
        roles: ['int_sysadmin', 'int_manager', 'int_coordinator'],
      },
      {
        key: 'organizations',
        href: routes.admin.organizations.index.href(),
        label: 'Companies & responsible offices',
        shortLabel: 'Companies',
        description: 'Register client/DOC companies, manage contacts, and assign responsible offices.',
        roles: ['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_sysadmin'],
      },
      {
        key: 'external-users',
        href: routes.admin.externalUsers.index.href(),
        label: 'External users',
        shortLabel: 'External users',
        description: 'Create and invite external client portal accounts.',
        roles: ['int_coordinator', 'int_sysadmin'],
      },
    ],
  },
  {
    key: 'governance',
    label: 'Access & Governance',
    description: 'Capability role grants and emergency break-glass access controls.',
    items: [
      {
        key: 'assignments',
        href: routes.admin.assignments.href(),
        label: 'Role assignments',
        shortLabel: 'Role assignments',
        description: 'Grant and revoke global or unit-scoped capability roles.',
        roles: ['int_sysadmin'],
      },
      {
        key: 'break-glass',
        href: routes.breakGlass.index.href(),
        label: 'Break-glass access',
        shortLabel: 'Break-glass',
        description: 'Inspect and manage emergency break-glass access windows.',
        roles: ['int_sysadmin'],
      },
    ],
  },
] as const

export const ADMIN_HUB_ROLES: readonly string[] = Array.from(
  new Set(ADMIN_NAV_GROUPS.flatMap((group) => group.items.flatMap((item) => item.roles))),
)

export function adminGroupsForRole(role: string): AdminNavGroup[] {
  let result: AdminNavGroup[] = []
  for (let group of ADMIN_NAV_GROUPS) {
    let items = group.items.filter((item) => item.roles.includes(role))
    if (items.length > 0) {
      result.push({ ...group, items })
    }
  }
  return result
}

export function adminModulesForRole(role: string): AdminNavItem[] {
  return adminGroupsForRole(role).flatMap((group) => [...group.items])
}

export function hasAdminAccess(role: string): boolean {
  return adminModulesForRole(role).length > 0
}
