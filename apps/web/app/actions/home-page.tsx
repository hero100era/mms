// R5.1: the MMS application shell.
//
// This replaced the Remix starter page (Remix/Shopify/Discord links, AI prompt
// cards, starter copyright). It is a server-rendered dashboard entry point: it
// shows the signed-in caller, their active capability role and the navigation
// their role can actually reach. Unauthenticated visitors get the sign-in entry
// point instead.
//
// ADR-0025 is proposed for the full design system (R5.2). This page already
// follows its rules: styling comes from `css()` mixins only (no inline `style`
// attributes, so the CSP needs no `style-src-attr` exception), headings are
// ordered, and links are real anchors.
import type { Handle, RemixNode } from 'remix/component'
import { css } from 'remix/component'

import type { SessionAuth } from '../auth/context.ts'
import { routes } from '../routes.ts'
import { Document } from './document.tsx'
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

// Human labels for capability roles. Raw role codes are never shown as the
// primary label; they appear only as the technical identifier.
const ROLE_LABELS: Record<string, string> = {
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

// Which navigation entries each capability role may use. This mirrors the
// database's RLS/authority model; it is a presentation aid only and never the
// authorization decision — every target page is enforced server-side.
const STREAM_WORKSPACE_NAV: NavItem[] = [
  { href: routes.surveys.index.href(), label: 'Surveys', description: 'Classification & statutory vessel surveys and reports' },
  { href: routes.audits.index.href(), label: 'Audits', description: 'ISM, ISPS, and MLC shipboard & company audits' },
  { href: routes.testing.index.href(), label: 'MC Testing', description: 'Marine component, material, and factory testing' },
  { href: routes.approvals.index.href(), label: 'Plan Approvals (PAC)', description: 'Drawing appraisal and plan approval workflows' },
  { href: routes.newbuildings.index.href(), label: 'Newbuildings', description: 'Shipyard supervision and stage sub-jobs' },
  { href: routes.msjobs.index.href(), label: 'Manual Support', description: 'Four-eyes controlled register adjustments' },
  { href: routes.jobReports.worklist.href(), label: 'Report Worklist', description: 'Open report revisions awaiting draft, countersign, review, or release' },
]

const ROLE_NAV: Record<string, NavItem[]> = {
  ext_user: [
    { href: routes.company.index.href(), label: 'My companies & contacts', description: 'Company profile, addresses, and maritime team contacts' },
    { href: routes.ships.index.href(), label: 'Fleet vessels', description: 'Vessels and particulars in your scope' },
    { href: routes.requests.index.href(), label: 'My survey requests', description: 'Track and submit survey requests' },
    { href: routes.requests.new.href(), label: 'New survey request', description: 'Raise a new request for a vessel' },
    { href: routes.jobReports.clientPortal.href(), label: 'Released survey reports', description: 'Official released survey and audit reports for your fleet' },
    { href: routes.session.profile.href(), label: 'Profile', description: 'Personal contacts, sign-in methods and sessions' },
  ],
  int_viewer: [
    { href: routes.orgChart.index.href(), label: 'Org chart', description: 'Internal staff reporting lines and unit directory' },
    { href: routes.ships.index.href(), label: 'Fleet vessels', description: 'Read-only vessel register and particulars' },
    { href: routes.requests.index.href(), label: 'Survey requests', description: 'Read-only view of requests' },
    { href: routes.triage.queue.href(), label: 'Triage queue', description: 'Station triage worklist' },
  { href: routes.training.index.href(), label: 'Qualifications & training', description: 'Active qualifications and theoretical/refresher training records' },
    { href: routes.jobs.index.href(), label: 'Operational jobs', description: 'Survey, audit, PAC, newbuilding, and support jobs' },
    ...STREAM_WORKSPACE_NAV,
    { href: routes.session.profile.href(), label: 'Profile', description: 'Sign-in methods and sessions' },
  ],
  int_coordinator: [
    { href: routes.admin.orgUnits.index.href(), label: 'Organization units', description: 'View and administer org units in scope' },
    { href: routes.orgChart.index.href(), label: 'Org chart', description: 'Internal staff reporting lines and unit directory' },
    { href: routes.ships.index.href(), label: 'Fleet vessels', description: 'Vessel register and particulars' },
    { href: routes.ships.new.href(), label: 'Register ship', description: 'Register a new vessel in the fleet database' },
    { href: routes.requests.index.href(), label: 'Survey requests', description: 'Requests in your scope' },
    { href: routes.requests.new.href(), label: 'New survey request', description: 'Create a survey request in your station' },
    { href: routes.triage.queue.href(), label: 'Triage queue', description: 'Station triage worklist' },
    { href: routes.jobs.index.href(), label: 'Operational jobs', description: 'Survey, audit, PAC, newbuilding, and support jobs' },
    ...STREAM_WORKSPACE_NAV,
    { href: routes.admin.externalUsers.index.href(), label: 'External users', description: 'Create and invite external accounts' },
    { href: routes.admin.organizations.index.href(), label: 'Company responsible offices', description: 'Configure responsible offices for DOC companies' },
    { href: routes.admin.organizations.new.href(), label: 'Register company', description: 'Register a new client or DOC company' },
    { href: routes.session.profile.href(), label: 'Profile', description: 'Sign-in methods and sessions' },
  ],
  int_manager: [
    { href: routes.admin.checklistTemplates.index.href(), label: 'Checklist templates & workflows', description: 'Configure checklist templates, versions, and workflow policies' },
    { href: routes.admin.orgUnits.index.href(), label: 'Organization units', description: 'Manage regional org units and stations' },
    { href: routes.orgChart.index.href(), label: 'Org chart', description: 'Internal staff reporting lines and unit directory' },
    { href: routes.ships.index.href(), label: 'Fleet vessels', description: 'Vessel register and particulars' },
    { href: routes.ships.new.href(), label: 'Register ship', description: 'Register a new vessel in the fleet database' },
    { href: routes.requests.index.href(), label: 'Survey requests', description: 'Requests in your scope' },
    { href: routes.requests.new.href(), label: 'New survey request', description: 'Create a survey request in your scope' },
    { href: routes.triage.queue.href(), label: 'Triage queue', description: 'Station triage worklist' },
    { href: routes.jobs.index.href(), label: 'Operational jobs', description: 'Survey, audit, PAC, newbuilding, and support jobs' },
    ...STREAM_WORKSPACE_NAV,
    { href: routes.training.index.href(), label: 'Qualifications & training', description: 'Active qualifications and theoretical/refresher training records' },
    { href: routes.admin.organizations.index.href(), label: 'Company responsible offices', description: 'Configure responsible offices for DOC companies' },
    { href: routes.admin.organizations.new.href(), label: 'Register company', description: 'Register a new client or DOC company' },
    { href: routes.session.profile.href(), label: 'Profile', description: 'Sign-in methods and sessions' },
  ],
  int_surveyor: [
    { href: routes.ships.index.href(), label: 'Fleet vessels', description: 'Vessel register and particulars' },
    { href: routes.ships.new.href(), label: 'Register ship', description: 'Register a new vessel in the fleet database' },
    { href: routes.requests.index.href(), label: 'Survey requests', description: 'Requests in your scope' },
    { href: routes.triage.queue.href(), label: 'Triage queue', description: 'Station triage worklist' },
    { href: routes.jobs.index.href(), label: 'Operational jobs', description: 'Survey, audit, PAC, newbuilding, and support jobs' },
    ...STREAM_WORKSPACE_NAV,
    { href: routes.training.index.href(), label: 'Qualifications & training', description: 'Active qualifications and theoretical/refresher training records' },
    { href: routes.admin.organizations.index.href(), label: 'Company responsible offices', description: 'Configure responsible offices for DOC companies' },
    { href: routes.admin.organizations.new.href(), label: 'Register company', description: 'Register a new client or DOC company' },
    { href: routes.session.profile.href(), label: 'Profile', description: 'Sign-in methods and sessions' },
  ],
  int_auditor: [
    { href: routes.ships.index.href(), label: 'Fleet vessels', description: 'Vessel register and particulars' },
    { href: routes.ships.new.href(), label: 'Register ship', description: 'Register a new vessel in the fleet database' },
    { href: routes.requests.index.href(), label: 'Survey requests', description: 'Requests in your scope' },
    { href: routes.triage.queue.href(), label: 'Triage queue', description: 'Station triage worklist' },
    { href: routes.jobs.index.href(), label: 'Operational jobs', description: 'Survey, audit, PAC, newbuilding, and support jobs' },
    ...STREAM_WORKSPACE_NAV,
    { href: routes.training.index.href(), label: 'Qualifications & training', description: 'Active qualifications and theoretical/refresher training records' },
    { href: routes.admin.organizations.index.href(), label: 'Company responsible offices', description: 'Configure responsible offices for DOC companies' },
    { href: routes.admin.organizations.new.href(), label: 'Register company', description: 'Register a new client or DOC company' },
    { href: routes.session.profile.href(), label: 'Profile', description: 'Sign-in methods and sessions' },
  ],
  int_hr: [
    { href: routes.orgChart.index.href(), label: 'Org chart', description: 'Internal staff reporting lines and unit directory' },
    { href: routes.admin.positions.href(), label: 'Positions', description: 'Staff positions and assignments' },
    { href: routes.admin.proposals.index.href(), label: 'Position proposals', description: 'Review directory-proposed positions' },
    { href: routes.admin.qualifications.index.href(), label: 'Qualifications admin', description: 'Grant, suspend, reinstate, and revoke RO Code qualifications' },
    { href: routes.training.index.href(), label: 'Qualifications & training', description: 'Active qualifications and theoretical/refresher training records' },
    { href: routes.ships.index.href(), label: 'Fleet vessels', description: 'Vessel register and particulars' },
    { href: routes.requests.index.href(), label: 'Survey requests', description: 'Requests in your scope' },
    { href: routes.triage.queue.href(), label: 'Triage queue', description: 'Station triage worklist' },
    { href: routes.jobs.index.href(), label: 'Operational jobs', description: 'Survey, audit, PAC, newbuilding, and support jobs' },
    ...STREAM_WORKSPACE_NAV,
    { href: routes.session.profile.href(), label: 'Profile', description: 'Sign-in methods and sessions' },
  ],
  int_training: [
    { href: routes.orgChart.index.href(), label: 'Org chart', description: 'Internal staff reporting lines and unit directory' },
    { href: routes.admin.qualifications.index.href(), label: 'Qualifications & remedial admin', description: 'Manage qualification matrix, surveyor RO Code profiles, refreshers, and remedial holds' },
    { href: routes.training.index.href(), label: 'Training plans & records', description: 'Prepare onboarding training plans, examine T-modules, confirm P-modules, and verify training' },
    { href: routes.ships.index.href(), label: 'Fleet vessels', description: 'Vessel register and particulars' },
    { href: routes.requests.index.href(), label: 'Survey requests', description: 'Requests in your scope' },
    { href: routes.jobs.index.href(), label: 'Operational jobs', description: 'Survey, audit, PAC, newbuilding, and support jobs' },
    ...STREAM_WORKSPACE_NAV,
    { href: routes.session.profile.href(), label: 'Profile', description: 'Sign-in methods and sessions' },
  ],
  int_compliance: [
    { href: routes.admin.checklistTemplates.index.href(), label: 'Checklist templates & workflows', description: 'Configure checklist templates, versions, and workflow policies' },
    { href: routes.orgChart.index.href(), label: 'Org chart', description: 'Internal staff reporting lines and unit directory' },
    { href: routes.admin.qualifications.index.href(), label: 'Qualifications admin', description: 'Grant, suspend, reinstate, and revoke RO Code qualifications' },
    { href: routes.training.index.href(), label: 'Qualifications & training', description: 'Active qualifications and theoretical/refresher training records' },
    { href: routes.ships.index.href(), label: 'Fleet vessels', description: 'Vessel register and particulars' },
    { href: routes.requests.index.href(), label: 'Survey requests', description: 'Requests in your scope' },
    { href: routes.triage.queue.href(), label: 'Triage queue', description: 'Station triage worklist' },
    { href: routes.jobs.index.href(), label: 'Operational jobs', description: 'Survey, audit, PAC, newbuilding, and support jobs' },
    ...STREAM_WORKSPACE_NAV,
    { href: routes.session.profile.href(), label: 'Profile', description: 'Sign-in methods and sessions' },
  ],
  int_sysadmin: [
    { href: routes.admin.checklistTemplates.index.href(), label: 'Checklist templates & workflows', description: 'Configure checklist templates, versions, and workflow policies' },
    { href: routes.admin.orgUnits.index.href(), label: 'Organization units', description: 'Manage org-unit hierarchy, coverage and routing rules' },
    { href: routes.orgChart.index.href(), label: 'Org chart', description: 'Internal staff reporting lines and unit directory' },
    { href: routes.admin.assignments.href(), label: 'Role assignments', description: 'Grant and revoke capability roles' },
    { href: routes.admin.proposals.index.href(), label: 'Position proposals', description: 'View directory-proposed positions' },
    { href: routes.admin.externalUsers.index.href(), label: 'External users', description: 'Create and invite external accounts' },
    { href: routes.admin.organizations.index.href(), label: 'Company responsible offices', description: 'Configure responsible offices for DOC companies' },
    { href: routes.admin.organizations.new.href(), label: 'Register company', description: 'Register a new client or DOC company' },
    { href: routes.ships.index.href(), label: 'Fleet vessels', description: 'Vessel register and particulars' },
    { href: routes.requests.index.href(), label: 'Survey requests', description: 'All survey requests' },
    { href: routes.requests.new.href(), label: 'New survey request', description: 'Raise a survey request' },
    { href: routes.triage.queue.href(), label: 'Triage queue', description: 'Station triage worklist' },
    { href: routes.jobs.index.href(), label: 'Operational jobs', description: 'Survey, audit, PAC, newbuilding, and support jobs' },
    ...STREAM_WORKSPACE_NAV,
    { href: routes.breakGlass.index.href(), label: 'Break-glass', description: 'Emergency access status' },
    { href: routes.session.profile.href(), label: 'Profile', description: 'Sign-in methods and sessions' },
  ],
}

const DEFAULT_STAFF_NAV: NavItem[] = [
  { href: routes.ships.index.href(), label: 'Fleet vessels', description: 'Vessel register and particulars' },
  { href: routes.requests.index.href(), label: 'Survey requests', description: 'Requests in your scope' },
  { href: routes.triage.queue.href(), label: 'Triage queue', description: 'Station triage worklist' },
  { href: routes.session.profile.href(), label: 'Profile', description: 'Sign-in methods and sessions' },
]

function navFor(auth: SessionAuth | null): NavItem[] {
  if (!auth) return []
  return ROLE_NAV[auth.activeRole] ?? (auth.kind === 'external' ? ROLE_NAV.ext_user! : DEFAULT_STAFF_NAV)
}

export function HomePage(handle: Handle<HomePageProps>) {
  return () => {
    let { auth, csrf } = handle.props
    let nav = navFor(auth)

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
              <form method="post" action={routes.session.logout.href()}>
                <input type="hidden" name="_csrf" value={csrf} />
                <button type="submit" mix={secondaryLinkButtonStyle}>
                  Sign out
                </button>
              </form>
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
                <span mix={badgeToneStyles.info}>
                  {ROLE_LABELS[auth.activeRole] ?? auth.activeRole}
                </span>
              </div>
              <dl mix={definitionListStyle}>
                <dt mix={termStyle}>Account</dt>
                <dd mix={detailStyle}>{auth.email ?? auth.userId}</dd>
                <dt mix={termStyle}>Active role</dt>
                <dd mix={detailStyle}>
                  {ROLE_LABELS[auth.activeRole] ?? auth.activeRole}{' '}
                  <span mix={monoTextStyle}>{auth.activeRole}</span>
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

          {nav.length > 0 ? (
            <nav aria-labelledby="nav-heading" mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 id="nav-heading" mix={sectionTitleStyle}>
                  Available to you
                  <span mix={countPillStyle}>{nav.length}</span>
                </h2>
              </div>
              <ul mix={listStyle}>
                {nav.map((item) => (
                  <li key={item.href} mix={navCardStyle}>
                    <a href={item.href} mix={navLinkStyle}>
                      {item.label}
                    </a>
                    <p mix={navDescriptionStyle}>{item.description}</p>
                  </li>
                ))}
              </ul>
            </nav>
          ) : null}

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
