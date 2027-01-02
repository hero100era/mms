// R5.1: the MMS application shell & public front page.
//
// Server-rendered landing page (unauthenticated) and dashboard entry point
// (authenticated) showing the signed-in caller, active capability role, and
// role-filtered operational workspaces plus Administration Console entry.
// Follows ADR-0025: styling comes from `css()` mixins only (no inline `style`).
import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import type { SessionAuth } from '../auth/context.ts'
import { routes } from '../routes.ts'
import { adminGroupsForRole, adminModulesForRole } from './admin/nav.ts'
import { BrandMark } from './components/brand-mark.tsx'
import { FrontIcon, type FrontIconName } from './components/front-icons.tsx'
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
  icon: FrontIconName
}

interface NavSection {
  key: string
  title: string
  subtitle: string
  items: NavItem[]
}

const STREAM_WORKSPACE_NAV: readonly NavItem[] = [
  { href: routes.surveys.index.href(), label: 'Surveys', description: 'Classification & statutory vessel surveys and reports', icon: 'compass' },
  { href: routes.audits.index.href(), label: 'Audits', description: 'ISM, ISPS, and MLC shipboard & company audits', icon: 'shield' },
  { href: routes.testing.index.href(), label: 'MC Testing', description: 'Marine component, material, and factory testing', icon: 'wrench' },
  { href: routes.planApproval.index.href(), label: 'Plan Approval (PAC)', description: 'Project-oriented drawing appraisal, comments, and approval letters', icon: 'file-check' },
  { href: routes.newbuildings.index.href(), label: 'Newbuildings', description: 'Shipyard supervision and stage sub-jobs', icon: 'building' },
  { href: routes.msjobs.index.href(), label: 'Manual Support', description: 'Four-eyes controlled register adjustments', icon: 'layers' },
  { href: routes.jobReports.worklist.href(), label: 'Report Worklist', description: 'Open report revisions awaiting draft, countersign, review, or release', icon: 'file-text' },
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
        subtitle: 'Manage your fleet, submit requests, and access issued reports.',
        items: [
          { href: routes.company.index.href(), label: 'My companies & contacts', description: 'Company profile, addresses, and maritime team contacts', icon: 'building' },
          { href: routes.ships.index.href(), label: 'Fleet vessels', description: 'Vessels and particulars in your scope', icon: 'ship' },
          { href: routes.requests.index.href(), label: 'My survey requests', description: 'Track and submit survey requests', icon: 'clipboard' },
          { href: routes.requests.new.href(), label: 'New survey request', description: 'Raise a new request for a vessel', icon: 'plus' },
          { href: routes.planApproval.index.href(), label: 'Plan Approval', description: 'Submit drawings, respond to review comments, and download approval letters', icon: 'file-check' },
          { href: routes.jobReports.clientPortal.href(), label: 'Released survey reports', description: 'Official released survey and audit reports for your fleet', icon: 'file-text' },
          { href: routes.session.profile.href(), label: 'Profile', description: 'Personal contacts, sign-in methods and sessions', icon: 'user' },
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
      icon: 'ship',
    },
    {
      href: routes.requests.index.href(),
      label: 'Survey requests',
      description: role === 'int_viewer' ? 'Read-only view of requests' : 'Requests in your scope',
      icon: 'clipboard',
    },
  ]
  if (TRIAGE_NAV_ROLES.has(role)) {
    operations.push({
      href: routes.triage.queue.href(),
      label: 'Triage queue',
      description: 'Station triage worklist',
      icon: 'inbox',
    })
  }
  if (OPERATIONAL_STREAM_ROLES.has(role)) {
    operations.push({
      href: routes.jobs.index.href(),
      label: 'Operational jobs',
      description: 'Survey, audit, PAC, newbuilding, and support jobs',
      icon: 'briefcase',
    })
  }
  if (role === 'int_compliance' || role === 'int_manager' || role === 'int_sysadmin') {
    operations.push({
      href: routes.flagOperations.index.href(),
      label: 'Flag operations',
      description: 'Vessel case-by-case Flag authorizations and Flag Admin-issued certificate queue',
      icon: 'flag',
    })
  }
  sections.push({
    key: 'operations',
    title: 'Operations & Fleet',
    subtitle: 'Vessel registers, incoming requests, and active operational queues.',
    items: operations,
  })

  // 2. Service Streams
  if (OPERATIONAL_STREAM_ROLES.has(role)) {
    sections.push({
      key: 'streams',
      title: 'Service Streams & Reports',
      subtitle: 'Specialized classification, statutory, testing, and appraisal workspaces.',
      items: [...STREAM_WORKSPACE_NAV],
    })
  }

  // 3. Quick Actions
  let quickActions: NavItem[] = []
  if (SURVEY_REQUEST_ROLE_SET.has(role)) {
    quickActions.push({
      href: routes.requests.new.href(),
      label: 'New survey request',
      description: 'Raise a new survey request in your scope',
      icon: 'plus',
    })
  }
  if (FLEET_MANAGER_ROLE_SET.has(role)) {
    quickActions.push({
      href: routes.ships.new.href(),
      label: 'Register ship',
      description: 'Register a new vessel in the fleet database',
      icon: 'ship',
    })
  }
  if (ORG_OFFICE_ROLE_SET.has(role)) {
    quickActions.push({
      href: routes.admin.organizations.new.href(),
      label: 'Register company',
      description: 'Register a new client or DOC company',
      icon: 'building',
    })
  }
  if (quickActions.length > 0) {
    sections.push({
      key: 'quick-actions',
      title: 'Quick Actions',
      subtitle: 'Start a new operational record directly.',
      items: quickActions,
    })
  }

  // 4. Organization, Competence & Account
  let accountItems: NavItem[] = []
  if (ORG_CHART_ROLES.has(role)) {
    accountItems.push({
      href: routes.orgChart.index.href(),
      label: 'Org chart',
      description: 'Internal staff reporting lines and unit directory',
      icon: 'users',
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
      icon: 'award',
    })
  }
  accountItems.push({
    href: routes.session.profile.href(),
    label: 'Profile',
    description: 'Sign-in methods and sessions',
    icon: 'user',
  })
  sections.push({
    key: 'account',
    title: 'Directory, Training & Account',
    subtitle: 'People directory, competence records, and session security.',
    items: accountItems,
  })

  return sections
}

export function HomePage(handle: Handle<HomePageProps>) {
  return () => {
    let { auth, csrf } = handle.props
    let sections = sectionsFor(auth)
    let adminModules = auth ? adminModulesForRole(auth.activeRole) : []
    let adminGroups = auth ? adminGroupsForRole(auth.activeRole) : []

    return (
      <Document title="MMS — Marine Management System">
        <main mix={auth ? pageShellStyle : [pageShellStyle, publicShellStyle]}>
          {/* Top navigation bar */}
          <header mix={topBarStyle}>
            <BrandMark href={routes.session.home.href()} size="md" showSubtitle />
            <nav aria-label="Primary" mix={topBarNavStyle}>
              <a href={routes.verify.index.href()} mix={topNavLinkStyle}>
                <FrontIcon name="search" size={16} />
                <span>Verify certificate</span>
              </a>
              {auth ? (
                <>
                  <a href={routes.session.profile.href()} mix={topNavLinkStyle}>
                    <FrontIcon name="user" size={16} />
                    <span>Profile</span>
                  </a>
                  <form method="post" action={routes.session.logout.href()}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <button type="submit" mix={topSignOutButtonStyle}>
                      <FrontIcon name="logout" size={16} />
                      <span>Sign out</span>
                    </button>
                  </form>
                </>
              ) : (
                <a href={routes.session.login.href()} mix={primaryLinkButtonStyle}>
                  Sign in
                </a>
              )}
            </nav>
          </header>

          {auth ? (
            <>
              {/* Authenticated Workspace Hero */}
              <section aria-labelledby="home-title" mix={dashHeroStyle}>
                <div mix={dashHeroMainStyle}>
                  <div mix={dashEyebrowStyle}>Operational Workspace</div>
                  <h1 id="home-title" mix={dashTitleStyle}>Marine Management System</h1>
                  <p mix={dashSubtitleStyle}>
                    Survey and inspection operations for the fleet, with organisation-scoped access.
                  </p>
                </div>

                <dl mix={sessionMetaGridStyle} aria-label="Current session">
                  <div mix={sessionMetaCardStyle}>
                    <dt mix={sessionMetaTermStyle}>Account</dt>
                    <dd mix={sessionMetaValueStyle}>{auth.email ?? auth.userId}</dd>
                  </div>
                  <div mix={sessionMetaCardStyle}>
                    <dt mix={sessionMetaTermStyle}>Active role</dt>
                    <dd mix={sessionMetaRoleRowStyle}>
                      <span mix={badgeToneStyles.info}>{roleLabel(auth.activeRole)}</span>
                      <span mix={[monoTextStyle, monoRoleCodeStyle]}>{auth.activeRole}</span>
                    </dd>
                  </div>
                  <div mix={sessionMetaCardStyle}>
                    <dt mix={sessionMetaTermStyle}>Auth method</dt>
                    <dd mix={sessionMetaValueStyle}>{auth.authMethod}</dd>
                  </div>
                </dl>
              </section>

              {adminModules.length > 0 ? (
                <section aria-labelledby="admin-console-heading" mix={adminCalloutCardStyle}>
                  <div mix={adminCalloutRowStyle}>
                    <div mix={adminCalloutBodyStyle}>
                      <span aria-hidden="true" mix={adminIconBoxStyle}>
                        <FrontIcon name="settings" size={22} />
                      </span>
                      <div mix={minWidthZeroStyle}>
                        <h2 id="admin-console-heading" mix={sectionTitleStyle}>
                          Administration Console
                          <span mix={countPillStyle}>{adminModules.length}</span>
                        </h2>
                        <div mix={adminGroupChipsStyle}>
                          {adminGroups.map((g) => (
                            <span key={g.key} mix={adminGroupChipStyle}>
                              {g.label}
                            </span>
                          ))}
                        </div>
                      </div>
                    </div>
                    <a href={routes.admin.index.href()} mix={primaryLinkButtonStyle}>
                      <span>Open Administration</span>
                      <FrontIcon name="arrow-right" size={16} />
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
                    <div>
                      <h2 id={`nav-heading-${section.key}`} mix={sectionTitleStyle}>
                        {section.title}
                        <span mix={countPillStyle}>{section.items.length}</span>
                      </h2>
                      <p mix={sectionSubtitleStyle}>{section.subtitle}</p>
                    </div>
                  </div>
                  <ul mix={workspaceGridStyle}>
                    {section.items.map((item) => (
                      <li key={item.href} mix={workspaceGridItemStyle}>
                        <a href={item.href} mix={workspaceCardLinkStyle}>
                          <article mix={workspaceCardInnerStyle}>
                            <div mix={workspaceCardTopStyle}>
                              <span aria-hidden="true" mix={workspaceIconBoxStyle}>
                                <FrontIcon name={item.icon} size={18} />
                              </span>
                              <span aria-hidden="true" mix={workspaceArrowStyle}>
                                <FrontIcon name="arrow-right" size={16} />
                              </span>
                            </div>
                            <h3 mix={workspaceCardTitleStyle}>{item.label}</h3>
                            <p mix={workspaceCardDescStyle}>{item.description}</p>
                          </article>
                        </a>
                      </li>
                    ))}
                  </ul>
                </nav>
              ))}
            </>
          ) : (
            <>
              {/* Public Maritime Hero */}
              <section aria-labelledby="home-title" mix={publicHeroStyle}>
                <div mix={publicHeroGridStyle}>
                  <div mix={publicHeroCopyStyle}>
                    <span mix={heroEyebrowPillStyle}>
                      Classification &middot; Statutory &middot; Fleet Operations
                    </span>
                    <h1 id="home-title" mix={publicHeroTitleStyle}>
                      Marine Management System
                    </h1>
                    <p mix={publicHeroSubtitleStyle}>
                      Unified survey, audit, plan approval, and electronic certificate operations
                      for maritime fleets, protected by organisation-scoped access and a sealed
                      audit trail.
                    </p>
                    <div mix={heroCtaRowStyle}>
                      <a href={routes.session.login.href()} mix={heroPrimaryButtonStyle}>
                        <span>Continue to sign in</span>
                        <FrontIcon name="arrow-right" size={17} />
                      </a>
                      <a href={routes.verify.index.href()} mix={heroSecondaryButtonStyle}>
                        <FrontIcon name="search" size={17} />
                        <span>Verify a certificate</span>
                      </a>
                    </div>
                  </div>

                  <aside aria-label="Platform highlights" mix={heroHighlightsCardStyle}>
                    <div mix={highlightItemStyle}>
                      <span aria-hidden="true" mix={highlightIconWrapStyle}>
                        <FrontIcon name="compass" size={18} />
                      </span>
                      <div>
                        <strong mix={highlightTitleStyle}>Survey &amp; Audit Workflows</strong>
                        <p mix={highlightDescStyle}>
                          End-to-end fleet surveys, ISM/ISPS/MLC audits, and factory testing.
                        </p>
                      </div>
                    </div>
                    <div mix={highlightItemStyle}>
                      <span aria-hidden="true" mix={highlightIconWrapStyle}>
                        <FrontIcon name="file-check" size={18} />
                      </span>
                      <div>
                        <strong mix={highlightTitleStyle}>Electronic Certificates</strong>
                        <p mix={highlightDescStyle}>
                          IMO FAL.5/Circ.39/Rev.2 verification with PAdES digital signatures.
                        </p>
                      </div>
                    </div>
                    <div mix={highlightItemStyle}>
                      <span aria-hidden="true" mix={highlightIconWrapStyle}>
                        <FrontIcon name="shield" size={18} />
                      </span>
                      <div>
                        <strong mix={highlightTitleStyle}>Audit-Sealed Security</strong>
                        <p mix={highlightDescStyle}>
                          Role-scoped access, step-up MFA, and tamper-evident activity logs.
                        </p>
                      </div>
                    </div>
                  </aside>
                </div>
              </section>

              {/* Entry Actions */}
              <div mix={entryGridStyle}>
                <section aria-labelledby="signin-heading" mix={[panelCardStyle, entryCardStyle]}>
                  <div mix={entryCardIconRowStyle}>
                    <span aria-hidden="true" mix={entryIconBadgeStyle}>
                      <FrontIcon name="lock" size={20} />
                    </span>
                    <span mix={badgeToneStyles.info}>Organisation &amp; Client Access</span>
                  </div>
                  <h2 id="signin-heading" mix={entryCardTitleStyle}>Sign in</h2>
                  <p mix={entryCardDescStyle}>
                    MMS uses your organisation account or invited client credentials. Continue to
                    the sign-in page to choose a single sign-on provider or enter your password.
                  </p>
                  <div mix={entryCardFooterStyle}>
                    <a href={routes.session.login.href()} mix={primaryLinkButtonStyle}>
                      <span>Continue to sign in</span>
                      <FrontIcon name="arrow-right" size={16} />
                    </a>
                  </div>
                </section>

                <section aria-labelledby="verify-heading" mix={[panelCardStyle, entryCardStyle]}>
                  <div mix={entryCardIconRowStyle}>
                    <span aria-hidden="true" mix={entryIconBadgeTealStyle}>
                      <FrontIcon name="file-check" size={20} />
                    </span>
                    <span mix={badgeToneStyles.success}>Public Service</span>
                  </div>
                  <h2 id="verify-heading" mix={entryCardTitleStyle}>
                    Verify Electronic Certificate
                  </h2>
                  <p mix={entryCardDescStyle}>
                    Port State Control officers, owners, and third parties can validate issued
                    certificates immediately using the Unique Tracking Number (UTN) and IMO number.
                  </p>
                  <div mix={entryCardFooterStyle}>
                    <a href={routes.verify.index.href()} mix={secondaryLinkButtonStyle}>
                      <FrontIcon name="search" size={16} />
                      <span>Open verification lookup</span>
                    </a>
                  </div>
                </section>
              </div>

              {/* Capabilities Bento Row */}
              <section aria-labelledby="capabilities-heading" mix={capabilitiesSectionStyle}>
                <h2 id="capabilities-heading" mix={capabilitiesHeadingStyle}>
                  Built for maritime assurance
                </h2>
                <div mix={capabilitiesGridStyle}>
                  <article mix={capabilityCardStyle}>
                    <span aria-hidden="true" mix={capabilityIconStyle}>
                      <FrontIcon name="ship" size={19} />
                    </span>
                    <h3 mix={capabilityTitleStyle}>Fleet &amp; Survey Control</h3>
                    <p mix={capabilityDescStyle}>
                      Track vessel particulars, classification surveys, statutory endorsements, and
                      station triage queues from one register.
                    </p>
                  </article>
                  <article mix={capabilityCardStyle}>
                    <span aria-hidden="true" mix={capabilityIconStyle}>
                      <FrontIcon name="layers" size={19} />
                    </span>
                    <h3 mix={capabilityTitleStyle}>Plan Approval &amp; Newbuilding</h3>
                    <p mix={capabilityDescStyle}>
                      Manage drawing appraisal rounds, review comments, approval letters, and
                      shipyard supervision milestones.
                    </p>
                  </article>
                  <article mix={capabilityCardStyle}>
                    <span aria-hidden="true" mix={capabilityIconStyle}>
                      <FrontIcon name="clock" size={19} />
                    </span>
                    <h3 mix={capabilityTitleStyle}>Traceable Records</h3>
                    <p mix={capabilityDescStyle}>
                      Every approval, certificate issue, and privileged action is linked to an
                      authenticated session and recorded in the audit trail.
                    </p>
                  </article>
                </div>
              </section>
            </>
          )}

          <footer mix={footerStyle}>
            <p mix={footerNoteStyle}>
              <FrontIcon name="shield" size={15} />
              <span>Access is recorded in the audit trail. Report suspected misuse to IT security.</span>
            </p>
            <div mix={footerLinksStyle}>
              <a href={routes.verify.index.href()} mix={footerLinkStyle}>
                Verify Certificate
              </a>
              {!auth ? (
                <a href={routes.session.login.href()} mix={footerLinkStyle}>
                  Sign in
                </a>
              ) : (
                <a href={routes.session.profile.href()} mix={footerLinkStyle}>
                  Profile
                </a>
              )}
            </div>
          </footer>
        </main>
      </Document>
    )
  }
}

const minWidthZeroStyle = css({ minWidth: 0 })
const publicShellStyle = css({ maxWidth: '92rem' })

/* --- Top Bar --- */
const topBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.85rem 1.25rem',
  paddingBlockEnd: '1.1rem',
  marginBlockEnd: '1.25rem',
  borderBlockEnd: '1px solid var(--line)',
})

const topBarNavStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.5rem 0.65rem',
})

const topNavLinkStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.4rem',
  minBlockSize: '38px',
  padding: '0.4rem 0.75rem',
  borderRadius: '8px',
  textDecoration: 'none',
  color: 'var(--ink)',
  fontSize: '0.88rem',
  fontWeight: 600,
  transition: 'background-color 120ms ease, color 120ms ease',
  '&:hover': {
    backgroundColor: 'var(--row-hover)',
    color: 'var(--accent)',
  },
})

const topSignOutButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.4rem',
  minBlockSize: '38px',
  padding: '0.4rem 0.85rem',
  borderRadius: '8px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontFamily: 'inherit',
  fontSize: '0.88rem',
  fontWeight: 600,
  cursor: 'pointer',
  transition: 'background-color 120ms ease, border-color 120ms ease',
  '&:hover:not(:disabled)': {
    backgroundColor: 'var(--row-hover)',
    borderColor: 'var(--accent)',
  },
})

/* --- Public Hero --- */
const publicHeroStyle = css({
  position: 'relative',
  background: 'linear-gradient(135deg, #07192f 0%, #0d2e54 52%, #0d5268 100%)',
  color: '#f8fafc',
  borderRadius: '18px',
  padding: 'clamp(1.5rem, 1rem + 2.2vw, 2.75rem)',
  marginBlockEnd: '1.5rem',
  border: '1px solid rgba(255, 255, 255, 0.12)',
  boxShadow: 'var(--shadow-md)',
  '@media (prefers-color-scheme: dark)': {
    background: 'linear-gradient(135deg, #0b1c33 0%, #103258 55%, #0f4c5c 100%)',
    borderColor: 'rgba(148, 197, 255, 0.18)',
  },
  '@media (forced-colors: active)': {
    background: 'Canvas',
    color: 'CanvasText',
    borderColor: 'CanvasText',
  },
})

const publicHeroGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(0, 1.35fr) minmax(0, 1fr)',
  gap: '1.75rem 2.25rem',
  alignItems: 'center',
  '@media (max-width: 820px)': {
    gridTemplateColumns: '1fr',
  },
})

const publicHeroCopyStyle = css({
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'flex-start',
  gap: '0.9rem',
  minWidth: 0,
})

const heroEyebrowPillStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  padding: '0.28rem 0.72rem',
  borderRadius: '999px',
  fontSize: '0.75rem',
  fontWeight: 700,
  letterSpacing: '0.05em',
  textTransform: 'uppercase',
  backgroundColor: 'rgba(255, 255, 255, 0.12)',
  border: '1px solid rgba(255, 255, 255, 0.24)',
  color: '#dbeafe',
  '@media (forced-colors: active)': {
    backgroundColor: 'Canvas',
    color: 'CanvasText',
    borderColor: 'CanvasText',
  },
})

const publicHeroTitleStyle = css({
  margin: 0,
  fontSize: 'clamp(1.75rem, 1.2rem + 2.2vw, 2.75rem)',
  lineHeight: 1.12,
  letterSpacing: '-0.025em',
  fontWeight: 800,
  color: '#ffffff',
  textWrap: 'balance',
  '@media (forced-colors: active)': {
    color: 'CanvasText',
  },
})

const publicHeroSubtitleStyle = css({
  margin: 0,
  fontSize: 'clamp(0.96rem, 0.9rem + 0.25vw, 1.08rem)',
  lineHeight: 1.6,
  color: 'rgba(226, 232, 240, 0.92)',
  maxWidth: '56ch',
  textWrap: 'pretty',
  '@media (forced-colors: active)': {
    color: 'CanvasText',
  },
})

const heroCtaRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.7rem',
  marginBlockStart: '0.35rem',
})

const heroPrimaryButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: '0.45rem',
  minBlockSize: '44px',
  padding: '0.6rem 1.25rem',
  borderRadius: '9px',
  backgroundColor: '#ffffff',
  color: '#0c2340',
  textDecoration: 'none',
  fontWeight: 700,
  fontSize: '0.94rem',
  border: '1px solid transparent',
  boxShadow: '0 4px 14px rgba(0, 0, 0, 0.18)',
  transition: 'transform 100ms ease, background-color 120ms ease, box-shadow 120ms ease',
  '&:hover': {
    backgroundColor: '#e8f1fa',
    boxShadow: '0 6px 18px rgba(0, 0, 0, 0.24)',
    transform: 'translateY(-1px)',
  },
  '@media (forced-colors: active)': {
    backgroundColor: 'ButtonFace',
    color: 'ButtonText',
    borderColor: 'ButtonBorder',
  },
})

const heroSecondaryButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: '0.45rem',
  minBlockSize: '44px',
  padding: '0.6rem 1.15rem',
  borderRadius: '9px',
  backgroundColor: 'rgba(255, 255, 255, 0.1)',
  color: '#f8fafc',
  textDecoration: 'none',
  fontWeight: 600,
  fontSize: '0.94rem',
  border: '1px solid rgba(255, 255, 255, 0.34)',
  transition: 'background-color 120ms ease, border-color 120ms ease',
  '&:hover': {
    backgroundColor: 'rgba(255, 255, 255, 0.18)',
    borderColor: 'rgba(255, 255, 255, 0.55)',
  },
  '@media (forced-colors: active)': {
    backgroundColor: 'Canvas',
    color: 'LinkText',
    borderColor: 'CanvasText',
  },
})

const heroHighlightsCardStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '1rem',
  padding: '1.25rem 1.35rem',
  borderRadius: '14px',
  backgroundColor: 'rgba(255, 255, 255, 0.08)',
  border: '1px solid rgba(255, 255, 255, 0.16)',
  backdropFilter: 'blur(8px)',
  '@media (forced-colors: active)': {
    backgroundColor: 'Canvas',
    borderColor: 'CanvasText',
  },
})

const highlightItemStyle = css({
  display: 'flex',
  alignItems: 'flex-start',
  gap: '0.85rem',
})

const highlightIconWrapStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  inlineSize: '36px',
  blockSize: '36px',
  borderRadius: '9px',
  flexShrink: 0,
  backgroundColor: 'rgba(255, 255, 255, 0.14)',
  color: '#bae6fd',
  '@media (forced-colors: active)': {
    backgroundColor: 'Canvas',
    color: 'CanvasText',
    border: '1px solid CanvasText',
  },
})

const highlightTitleStyle = css({
  display: 'block',
  fontSize: '0.94rem',
  fontWeight: 700,
  color: '#ffffff',
  '@media (forced-colors: active)': { color: 'CanvasText' },
})

const highlightDescStyle = css({
  margin: '0.18rem 0 0',
  fontSize: '0.84rem',
  lineHeight: 1.45,
  color: 'rgba(226, 232, 240, 0.85)',
  textWrap: 'pretty',
  '@media (forced-colors: active)': { color: 'CanvasText' },
})

/* --- Entry Cards (Unauthenticated) --- */
const entryGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 300px), 1fr))',
  gap: '1.15rem',
  marginBlockEnd: '1.5rem',
})

const entryCardStyle = css({
  marginBottom: 0,
  display: 'flex',
  flexDirection: 'column',
  gap: '0.65rem',
  borderTop: '3px solid var(--accent)',
})

const entryCardIconRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.6rem',
  marginBlockEnd: '0.15rem',
})

const entryIconBadgeStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  inlineSize: '40px',
  blockSize: '40px',
  borderRadius: '10px',
  backgroundColor: 'var(--accent-soft)',
  color: 'var(--accent)',
  border: '1px solid var(--info-line)',
})

const entryIconBadgeTealStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  inlineSize: '40px',
  blockSize: '40px',
  borderRadius: '10px',
  backgroundColor: 'var(--success-bg)',
  color: 'var(--success-ink)',
  border: '1px solid var(--success-line)',
})

const entryCardTitleStyle = css({
  margin: 0,
  fontSize: '1.2rem',
  fontWeight: 700,
  letterSpacing: '-0.01em',
  textWrap: 'balance',
})

const entryCardDescStyle = css({
  margin: 0,
  color: 'var(--muted)',
  fontSize: '0.93rem',
  lineHeight: 1.55,
  textWrap: 'pretty',
})

const entryCardFooterStyle = css({
  marginBlockStart: 'auto',
  paddingBlockStart: '0.65rem',
  '& a': { gap: '0.45rem' },
})

/* --- Capabilities Strip --- */
const capabilitiesSectionStyle = css({
  marginBlockEnd: '1.75rem',
})

const capabilitiesHeadingStyle = css({
  margin: '0 0 0.85rem',
  fontSize: '0.82rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.07em',
  color: 'var(--muted)',
})

const capabilitiesGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 240px), 1fr))',
  gap: '0.95rem',
})

const capabilityCardStyle = css({
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line)',
  borderRadius: '12px',
  padding: '1.15rem 1.25rem',
  boxShadow: 'var(--shadow-xs)',
})

const capabilityIconStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  inlineSize: '36px',
  blockSize: '36px',
  borderRadius: '9px',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
  color: 'var(--accent)',
  marginBlockEnd: '0.7rem',
})

const capabilityTitleStyle = css({
  margin: '0 0 0.3rem',
  fontSize: '1rem',
  fontWeight: 700,
})

const capabilityDescStyle = css({
  margin: 0,
  fontSize: '0.87rem',
  lineHeight: 1.5,
  color: 'var(--muted)',
  textWrap: 'pretty',
})

/* --- Authenticated Dashboard Hero --- */
const dashHeroStyle = css({
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line)',
  borderTop: '3px solid var(--accent)',
  borderRadius: '16px',
  padding: '1.45rem 1.65rem',
  marginBlockEnd: '1.35rem',
  boxShadow: 'var(--shadow-sm)',
  display: 'flex',
  flexDirection: 'column',
  gap: '1.15rem',
})

const dashHeroMainStyle = css({
  minWidth: 0,
})

const dashEyebrowStyle = css({
  fontSize: '0.74rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.07em',
  color: 'var(--accent)',
  marginBlockEnd: '0.25rem',
})

const dashTitleStyle = css({
  margin: 0,
  fontSize: 'clamp(1.45rem, 1.15rem + 1.1vw, 1.9rem)',
  lineHeight: 1.18,
  letterSpacing: '-0.02em',
  fontWeight: 800,
  textWrap: 'balance',
})

const dashSubtitleStyle = css({
  margin: '0.3rem 0 0',
  color: 'var(--muted)',
  fontSize: '0.94rem',
  maxWidth: '64ch',
  textWrap: 'pretty',
})

const sessionMetaGridStyle = css({
  margin: 0,
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 200px), 1fr))',
  gap: '0.75rem',
})

const sessionMetaCardStyle = css({
  padding: '0.7rem 0.95rem',
  borderRadius: '10px',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
  minWidth: 0,
})

const sessionMetaTermStyle = css({
  margin: 0,
  fontSize: '0.72rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.05em',
  color: 'var(--muted)',
})

const sessionMetaValueStyle = css({
  margin: '0.2rem 0 0',
  fontSize: '0.9rem',
  fontWeight: 600,
  color: 'var(--ink)',
  overflowWrap: 'anywhere',
})

const sessionMetaRoleRowStyle = css({
  margin: '0.22rem 0 0',
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.45rem',
})

const monoRoleCodeStyle = css({
  color: 'var(--muted)',
  fontSize: '0.78rem',
})

/* --- Admin Callout --- */
const adminCalloutCardStyle = css({
  backgroundColor: 'var(--accent-soft)',
  border: '1px solid var(--info-line)',
  borderLeft: '4px solid var(--accent)',
  borderRadius: '14px',
  padding: '1.15rem 1.4rem',
  marginBlockEnd: '1.35rem',
  boxShadow: 'var(--shadow-xs)',
  '@media (forced-colors: active)': {
    backgroundColor: 'Canvas',
    borderColor: 'CanvasText',
  },
})

const adminCalloutRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '1rem',
  '& a': { gap: '0.4rem' },
})

const adminCalloutBodyStyle = css({
  display: 'flex',
  alignItems: 'flex-start',
  gap: '0.9rem',
  minWidth: 0,
  flex: '1 1 280px',
})

const adminIconBoxStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  inlineSize: '42px',
  blockSize: '42px',
  borderRadius: '11px',
  flexShrink: 0,
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--info-line)',
  color: 'var(--accent)',
})

const adminGroupChipsStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.4rem',
  marginBlockStart: '0.45rem',
})

const adminGroupChipStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  padding: '0.14rem 0.55rem',
  borderRadius: '6px',
  fontSize: '0.78rem',
  fontWeight: 500,
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line)',
  color: 'var(--muted)',
})

/* --- Workspace Cards (subgrid-aligned, full-card clickable link) --- */
const sectionSubtitleStyle = css({
  margin: '0.2rem 0 0',
  fontSize: '0.86rem',
  color: 'var(--muted)',
  textWrap: 'pretty',
})

const workspaceGridStyle = css({
  listStyle: 'none',
  margin: 0,
  padding: 0,
  display: 'grid',
  gap: '0.85rem',
  gridTemplateColumns: 'repeat(auto-fill, minmax(min(100%, 245px), 1fr))',
})

const workspaceGridItemStyle = css({
  display: 'flex',
  minWidth: 0,
})

const workspaceCardLinkStyle = css({
  display: 'flex',
  flex: '1 1 auto',
  textDecoration: 'none',
  color: 'inherit',
  borderRadius: '12px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  padding: '1.05rem 1.1rem',
  transition: 'border-color 140ms ease, background-color 140ms ease, box-shadow 140ms ease, transform 120ms ease',
  '&:hover': {
    borderColor: 'var(--accent)',
    backgroundColor: 'var(--panel)',
    boxShadow: 'var(--shadow-sm)',
    transform: 'translateY(-1px)',
  },
  '&:hover span:last-child': {
    color: 'var(--accent)',
    transform: 'translateX(2px)',
  },
})

const workspaceCardInnerStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.35rem',
  inlineSize: '100%',
  minWidth: 0,
})

const workspaceCardTopStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  marginBlockEnd: '0.25rem',
})

const workspaceIconBoxStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  inlineSize: '36px',
  blockSize: '36px',
  borderRadius: '9px',
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line)',
  color: 'var(--accent)',
})

const workspaceArrowStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  color: 'var(--muted)',
  transition: 'color 120ms ease, transform 120ms ease',
})

const workspaceCardTitleStyle = css({
  margin: 0,
  fontSize: '0.97rem',
  fontWeight: 700,
  color: 'var(--ink)',
  lineHeight: 1.3,
})

const workspaceCardDescStyle = css({
  margin: 0,
  color: 'var(--muted)',
  fontSize: '0.84rem',
  lineHeight: 1.48,
  textWrap: 'pretty',
})

/* --- Footer --- */
const footerStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.65rem 1.25rem',
  color: 'var(--muted)',
  fontSize: '0.83rem',
  paddingBlockStart: '1rem',
  borderBlockStart: '1px solid var(--line)',
})

const footerNoteStyle = css({
  margin: 0,
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.45rem',
  textWrap: 'pretty',
})

const footerLinksStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.85rem',
})

const footerLinkStyle = css({
  color: 'var(--muted)',
  textDecoration: 'none',
  fontWeight: 500,
  '&:hover': {
    color: 'var(--accent)',
    textDecoration: 'underline',
  },
})
