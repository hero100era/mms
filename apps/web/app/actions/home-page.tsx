// R5.1: the MMS application shell.
//
// Server-rendered dashboard entry point showing the signed-in caller, their
// active capability role, and role-filtered operational workspaces plus a
// single Administration Console entry point (/admin) for roles with admin access.
// Follows ADR-0025: styling comes from `css()` mixins only (no inline `style`).
import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import type { SessionAuth } from '../auth/context.ts'
import { routes } from '../routes.ts'
import { adminGroupsForRole, adminModulesForRole } from './admin/nav.ts'
import { Document } from './document.tsx'
import {
  FLEET_MANAGER_ROLE_SET,
  ORG_OFFICE_ROLE_SET,
  roleLabel,
  SURVEY_REQUEST_ROLE_SET,
} from './roles.ts'
import {
  badgeToneStyles,
  countPillStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  monoTextStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
} from './theme.ts'

interface HomePageProps {
  auth: SessionAuth | null
  csrf: string
}

interface NavItem {
  href: string
  label: string
  description: string
}

interface NavSection {
  key: string
  title: string
  items: NavItem[]
}

const STREAM_WORKSPACE_NAV: readonly NavItem[] = [
  { href: routes.surveys.index.href(), label: 'Surveys', description: 'Classification & statutory vessel surveys and reports' },
  { href: routes.audits.index.href(), label: 'Audits', description: 'ISM, ISPS, and MLC shipboard & company audits' },
  { href: routes.testing.index.href(), label: 'MC Testing', description: 'Marine component, material, and factory testing' },
  { href: routes.approvals.index.href(), label: 'Plan Approvals (PAC)', description: 'Drawing appraisal and plan approval workflows' },
  { href: routes.newbuildings.index.href(), label: 'Newbuildings', description: 'Shipyard supervision and stage sub-jobs' },
  { href: routes.msjobs.index.href(), label: 'Manual Support', description: 'Four-eyes controlled register adjustments' },
  { href: routes.jobReports.worklist.href(), label: 'Report Worklist', description: 'Open report revisions awaiting draft, countersign, review, or release' },
]

const ORG_CHART_ROLES: ReadonlySet<string> = new Set([
  'int_viewer',
  'int_coordinator',
  'int_manager',
  'int_hr',
  'int_training',
  'int_compliance',
  'int_sysadmin',
])

const TRAINING_WORKSPACE_ROLES: ReadonlySet<string> = new Set([
  'int_viewer',
  'int_manager',
  'int_surveyor',
  'int_auditor',
  'int_hr',
  'int_training',
  'int_compliance',
])

const OPERATIONAL_STREAM_ROLES: ReadonlySet<string> = new Set([
  'int_viewer',
  'int_coordinator',
  'int_manager',
  'int_surveyor',
  'int_auditor',
  'int_hr',
  'int_training',
  'int_compliance',
  'int_sysadmin',
])

const TRIAGE_NAV_ROLES: ReadonlySet<string> = new Set([
  'int_viewer',
  'int_coordinator',
  'int_manager',
  'int_surveyor',
  'int_auditor',
  'int_hr',
  'int_compliance',
  'int_sysadmin',
  'int_finance',
])

function sectionsFor(auth: SessionAuth | null): NavSection[] {
  if (!auth) return []

  if (auth.activeRole === 'ext_user' || auth.kind === 'external') {
    return [
      {
        key: 'client',
        title: 'Client Portal',
        items: [
          { href: routes.company.index.href(), label: 'My companies & contacts', description: 'Company profile, addresses, and maritime team contacts' },
          { href: routes.ships.index.href(), label: 'Fleet vessels', description: 'Vessels and particulars in your scope' },
          { href: routes.requests.index.href(), label: 'My survey requests', description: 'Track and submit survey requests' },
          { href: routes.requests.new.href(), label: 'New survey request', description: 'Raise a new request for a vessel' },
          { href: routes.jobReports.clientPortal.href(), label: 'Released survey reports', description: 'Official released survey and audit reports for your fleet' },
          { href: routes.session.profile.href(), label: 'Profile', description: 'Personal contacts, sign-in methods and sessions' },
        ],
      },
    ]
  }

  let role = auth.activeRole
  let sections: NavSection[] = []

  // 1. Core Operations & Fleet
  let operations: NavItem[] = [
    {
      href: routes.ships.index.href(),
      label: 'Fleet vessels',
      description: role === 'int_viewer' ? 'Read-only vessel register and particulars' : 'Vessel register and particulars',
    },
    {
      href: routes.requests.index.href(),
      label: 'Survey requests',
      description: role === 'int_viewer' ? 'Read-only view of requests' : 'Requests in your scope',
    },
  ]
  if (TRIAGE_NAV_ROLES.has(role)) {
    operations.push({
      href: routes.triage.queue.href(),
      label: 'Triage queue',
      description: 'Station triage worklist',
    })
  }
  if (OPERATIONAL_STREAM_ROLES.has(role)) {
    operations.push({
      href: routes.jobs.index.href(),
      label: 'Operational jobs',
      description: 'Survey, audit, PAC, newbuilding, and support jobs',
    })
  }
  if (role === 'int_compliance' || role === 'int_manager' || role === 'int_sysadmin') {
    operations.push({
      href: routes.flagOperations.index.href(),
      label: 'Flag operations',
      description: 'Vessel case-by-case Flag authorizations and Flag Admin-issued certificate queue',
    })
  }
  sections.push({ key: 'operations', title: 'Operations & Fleet', items: operations })

  // 2. Service Streams
  if (OPERATIONAL_STREAM_ROLES.has(role)) {
    sections.push({
      key: 'streams',
      title: 'Service Streams & Reports',
      items: [...STREAM_WORKSPACE_NAV],
    })
  }

  // 3. Quick Actions (preserved operational creation shortcuts)
  let quickActions: NavItem[] = []
  if (SURVEY_REQUEST_ROLE_SET.has(role)) {
    quickActions.push({
      href: routes.requests.new.href(),
      label: 'New survey request',
      description: 'Raise a new survey request in your scope',
    })
  }
  if (FLEET_MANAGER_ROLE_SET.has(role)) {
    quickActions.push({
      href: routes.ships.new.href(),
      label: 'Register ship',
      description: 'Register a new vessel in the fleet database',
    })
  }
  if (ORG_OFFICE_ROLE_SET.has(role)) {
    quickActions.push({
      href: routes.admin.organizations.new.href(),
      label: 'Register company',
      description: 'Register a new client or DOC company',
    })
  }
  if (quickActions.length > 0) {
    sections.push({ key: 'quick-actions', title: 'Quick Actions', items: quickActions })
  }

  // 4. Organization, Competence & Account
  let accountItems: NavItem[] = []
  if (ORG_CHART_ROLES.has(role)) {
    accountItems.push({
      href: routes.orgChart.index.href(),
      label: 'Org chart',
      description: 'Internal staff reporting lines and unit directory',
    })
  }
  if (TRAINING_WORKSPACE_ROLES.has(role)) {
    accountItems.push({
      href: routes.training.index.href(),
      label: role === 'int_training' ? 'Training plans & records' : 'Qualifications & training',
      description:
        role === 'int_training'
          ? 'Prepare onboarding training plans, examine T-modules, confirm P-modules, and verify training'
          : 'Active qualifications and theoretical/refresher training records',
    })
  }
  accountItems.push({
    href: routes.session.profile.href(),
    label: 'Profile',
    description: 'Sign-in methods and sessions',
  })
  sections.push({ key: 'account', title: 'Directory, Training & Account', items: accountItems })

  return sections
}

export function HomePage(handle: Handle<HomePageProps>) {
  return () => {
    let { auth, csrf } = handle.props
    let sections = sectionsFor(auth)
    let adminModules = auth ? adminModulesForRole(auth.activeRole) : []
    let adminGroups = auth ? adminGroupsForRole(auth.activeRole) : []

    return (
      <Document title="MMS">
        <main mix={pageShellStyle}>
          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>Marine Management System</h1>
              <p mix={heroSubtitleStyle}>
                Survey and inspection operations for the fleet, with organisation-scoped access.
              </p>
            </div>
            {auth ? (
              <div mix={headerActionsStyle}>
                <form method="post" action={routes.session.logout.href()}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <button type="submit" mix={secondaryLinkButtonStyle}>
                    Sign out
                  </button>
                </form>
              </div>
            ) : (
              <a href={routes.session.login.href()} mix={primaryLinkButtonStyle}>
                Continue to sign in
              </a>
            )}
          </header>

          {auth ? (
            <section aria-labelledby="session-heading" mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 id="session-heading" mix={sectionTitleStyle}>
                  Signed in
                </h2>
                <span mix={badgeToneStyles.info}>{roleLabel(auth.activeRole)}</span>
              </div>
              <dl mix={definitionListStyle}>
                <dt mix={termStyle}>Account</dt>
                <dd mix={detailStyle}>{auth.email ?? auth.userId}</dd>
                <dt mix={termStyle}>Active role</dt>
                <dd mix={detailStyle}>
                  {roleLabel(auth.activeRole)} <span mix={monoTextStyle}>{auth.activeRole}</span>
                </dd>
                <dt mix={termStyle}>Signed in with</dt>
                <dd mix={detailStyle}>{auth.authMethod}</dd>
              </dl>
            </section>
          ) : (
            <section aria-labelledby="signin-heading" mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 id="signin-heading" mix={sectionTitleStyle}>
                  Sign in
                </h2>
              </div>
              <p mix={bodyStyle}>
                MMS uses your organisation account. Continue to the sign-in page to choose a
                provider.
              </p>
              <div mix={actionRowStyle}>
                <a href={routes.session.login.href()} mix={primaryLinkButtonStyle}>
                  Continue to sign in
                </a>
              </div>
            </section>
          )}

          {adminModules.length > 0 ? (
            <section aria-labelledby="admin-console-heading" mix={adminCalloutCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <div>
                  <h2 id="admin-console-heading" mix={sectionTitleStyle}>
                    Administration Console
                    <span mix={countPillStyle}>{adminModules.length}</span>
                  </h2>
                  <p mix={adminCalloutSubtitleStyle}>
                    {adminGroups.map((g) => g.label).join(' · ')}
                  </p>
                </div>
                <a href={routes.admin.index.href()} mix={primaryLinkButtonStyle}>
                  Open Administration
                </a>
              </div>
            </section>
          ) : null}

          {sections.map((section) => (
            <nav
              key={section.key}
              aria-labelledby={`nav-heading-${section.key}`}
              mix={panelCardStyle}
            >
              <div mix={sectionHeaderRowStyle}>
                <h2 id={`nav-heading-${section.key}`} mix={sectionTitleStyle}>
                  {section.title}
                  <span mix={countPillStyle}>{section.items.length}</span>
                </h2>
              </div>
              <ul mix={listStyle}>
                {section.items.map((item) => (
                  <li key={item.href} mix={navCardStyle}>
                    <a href={item.href} mix={navLinkStyle}>
                      {item.label}
                    </a>
                    <p mix={navDescriptionStyle}>{item.description}</p>
                  </li>
                ))}
              </ul>
            </nav>
          ))}

          <footer mix={footerStyle}>
            <p mix={bodyStyle}>
              Access is recorded in the audit trail. Report suspected misuse to IT security.
            </p>
          </footer>
        </main>
      </Document>
    )
  }
}

const headerActionsStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.6rem',
  alignItems: 'center',
})

const adminCalloutCardStyle = css({
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--accent)',
  borderLeft: '4px solid var(--accent)',
  borderRadius: '10px',
  padding: '1.1rem 1.4rem',
  marginBottom: '1.5rem',
})

const adminCalloutSubtitleStyle = css({
  margin: '0.25rem 0 0',
  fontSize: '0.86rem',
  color: 'var(--muted)',
})

const bodyStyle = css({ margin: 0 })
const actionRowStyle = css({ marginBlockStart: '1rem' })
const definitionListStyle = css({
  margin: 0,
  display: 'grid',
  gridTemplateColumns: 'max-content 1fr',
  columnGap: '1.25rem',
  rowGap: '0.4rem',
  '@media (max-width: 480px)': { gridTemplateColumns: '1fr', rowGap: '0.15rem' },
})
const termStyle = css({ margin: 0, color: 'var(--muted)', fontWeight: 500 })
const detailStyle = css({ margin: 0, wordBreak: 'break-word' })

const listStyle = css({
  listStyle: 'none',
  margin: 0,
  padding: 0,
  display: 'grid',
  gap: '0.85rem',
  gridTemplateColumns: 'repeat(auto-fit, minmax(240px, 1fr))',
})

const navCardStyle = css({
  padding: '0.9rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.25rem',
})

const navLinkStyle = css({
  color: 'var(--accent)',
  fontWeight: 600,
  textDecoration: 'none',
  '&:hover': { textDecoration: 'underline' },
})
const navDescriptionStyle = css({ margin: 0, color: 'var(--muted)', fontSize: '0.875rem' })

const footerStyle = css({
  color: 'var(--muted)',
  fontSize: '0.84rem',
  paddingBlockStart: '0.25rem',
})
