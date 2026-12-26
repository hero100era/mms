import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { routes } from '../../../routes.ts'
import { roleLabel } from '../../roles.ts'
import {
  badgeToneStyles,
  countPillStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  monoTextStyle,
  navCardDescriptionStyle,
  navCardGridStyle,
  navCardLinkStyle,
  navCardStyle,
  panelCardStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
} from '../../theme.ts'
import { AdminShell } from '../components/admin-shell.tsx'
import { adminGroupsForRole, adminModulesForRole } from '../nav.ts'

export interface AdminHubPageProps {
  role: string
  account: string
}

export function AdminHubPage(handle: Handle<AdminHubPageProps>) {
  return () => {
    let { role, account } = handle.props
    let groups = adminGroupsForRole(role)
    let totalModules = adminModulesForRole(role).length

    return (
      <AdminShell title="Administration | MMS" role={role} activeKey="hub">
        <header mix={heroHeaderStyle}>
          <div>
            <h1 mix={heroTitleStyle}>Administration Console</h1>
            <p mix={heroSubtitleStyle}>
              Centralized configuration for survey standards, RO Code competence, organization units, and access control.
            </p>
            <p mix={metaLineStyle}>
              Signed in as <strong>{account}</strong> · Active role:{' '}
              <span mix={badgeToneStyles.info}>{roleLabel(role)}</span>{' '}
              <span mix={monoTextStyle}>{role}</span>
            </p>
          </div>
          <a href={routes.session.home.href()} mix={secondaryLinkButtonStyle}>
            Back to Home
          </a>
        </header>

        {groups.map((group) => (
          <section key={group.key} aria-labelledby={`admin-group-${group.key}`} mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <div>
                <h2 id={`admin-group-${group.key}`} mix={sectionTitleStyle}>
                  {group.label}
                  <span mix={countPillStyle}>{group.items.length}</span>
                </h2>
                <p mix={groupDescriptionStyle}>{group.description}</p>
              </div>
            </div>

            <ul mix={navCardGridStyle}>
              {group.items.map((item) => (
                <li key={item.key} mix={navCardStyle}>
                  <a href={item.href} mix={navCardLinkStyle}>
                    {item.label}
                  </a>
                  <p mix={navCardDescriptionStyle}>{item.description}</p>
                </li>
              ))}
            </ul>
          </section>
        ))}

        <p mix={summaryFooterStyle}>
          Showing {totalModules} administration {totalModules === 1 ? 'module' : 'modules'} authorized for{' '}
          {roleLabel(role)}. Every route enforces server-side role and scope checks.
        </p>
      </AdminShell>
    )
  }
}

const metaLineStyle = css({
  margin: '0.6rem 0 0',
  fontSize: '0.86rem',
  color: 'var(--muted)',
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.4rem',
})

const groupDescriptionStyle = css({
  margin: '0.25rem 0 0',
  fontSize: '0.88rem',
  color: 'var(--muted)',
})

const summaryFooterStyle = css({
  margin: '0.25rem 0 0',
  paddingBlockStart: '0.75rem',
  borderBlockStart: '1px solid var(--line)',
  fontSize: '0.84rem',
  color: 'var(--muted)',
})
