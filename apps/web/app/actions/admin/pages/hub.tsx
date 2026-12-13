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

            <ul mix={cardGridStyle}>
              {group.items.map((item) => (
                <li key={item.key} mix={moduleCardStyle}>
                  <a href={item.href} mix={moduleLinkStyle}>
                    {item.label}
                  </a>
                  <p mix={moduleDescriptionStyle}>{item.description}</p>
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

const cardGridStyle = css({
  listStyle: 'none',
  margin: 0,
  padding: 0,
  display: 'grid',
  gap: '0.85rem',
  gridTemplateColumns: 'repeat(auto-fit, minmax(240px, 1fr))',
})

const moduleCardStyle = css({
  padding: '0.95rem 1.05rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.3rem',
})

const moduleLinkStyle = css({
  color: 'var(--accent)',
  fontWeight: 600,
  fontSize: '0.96rem',
  textDecoration: 'none',
  '&:hover': { textDecoration: 'underline' },
})

const moduleDescriptionStyle = css({
  margin: 0,
  color: 'var(--muted)',
  fontSize: '0.86rem',
  lineHeight: 1.45,
})

const summaryFooterStyle = css({
  margin: '0.25rem 0 0',
  fontSize: '0.84rem',
  color: 'var(--muted)',
})
