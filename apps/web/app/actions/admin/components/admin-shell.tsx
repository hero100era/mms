import type { Handle, RemixNode } from 'remix/component'
import { css } from 'remix/component'

import { routes } from '../../../routes.ts'
import { Document } from '../../document.tsx'
import { roleLabel } from '../../roles.ts'
import {
  badgeToneStyles,
  breadcrumbNavStyle,
  pageShellStyle,
} from '../../theme.ts'
import {
  adminGroupsForRole,
  type AdminModuleKey,
} from '../nav.ts'

export interface AdminBreadcrumb {
  label: string
  href?: string
}

export interface AdminShellProps {
  title: string
  role: string
  activeKey: AdminModuleKey
  breadcrumbs?: AdminBreadcrumb[]
  children?: RemixNode
}

export function AdminShell(handle: Handle<AdminShellProps>) {
  return () => {
    let { title, role, activeKey, breadcrumbs = [], children } = handle.props
    let groups = adminGroupsForRole(role)
    let isHub = activeKey === 'hub'

    return (
      <Document title={title}>
        <main mix={[pageShellStyle, adminShellContainerStyle]}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            {isHub ? (
              <span aria-current="page">Administration</span>
            ) : (
              <a href={routes.admin.index.href()}>Administration</a>
            )}
            {breadcrumbs.map((crumb, idx) => (
              <span key={`${crumb.label}-${idx}`} mix={crumbSegmentStyle}>
                <span aria-hidden="true">/</span>
                {crumb.href ? (
                  <a href={crumb.href}>{crumb.label}</a>
                ) : (
                  <span aria-current="page">{crumb.label}</span>
                )}
              </span>
            ))}
          </nav>

          <div mix={adminLayoutGridStyle}>
            <aside aria-label="Administration navigation" mix={adminRailStyle}>
              <div mix={adminRailCardStyle}>
                <div mix={adminRailHeaderStyle}>
                  <span mix={adminRailBrandStyle}>Admin Console</span>
                  <span mix={badgeToneStyles.info}>{roleLabel(role)}</span>
                </div>

                <a
                  href={routes.admin.index.href()}
                  aria-current={isHub ? 'page' : undefined}
                  mix={isHub ? railLinkActiveStyle : railLinkStyle}
                >
                  Overview
                </a>

                {groups.map((group) => (
                  <div key={group.key} mix={railGroupStyle}>
                    <div mix={railGroupHeadingStyle}>{group.label}</div>
                    <ul mix={railListStyle}>
                      {group.items.map((item) => {
                        let isActive = item.key === activeKey
                        return (
                          <li key={item.key}>
                            <a
                              href={item.href}
                              aria-current={isActive ? 'page' : undefined}
                              mix={isActive ? railLinkActiveStyle : railLinkStyle}
                            >
                              {item.shortLabel}
                            </a>
                          </li>
                        )
                      })}
                    </ul>
                  </div>
                ))}
              </div>
            </aside>

            <div mix={adminContentStyle}>{children}</div>
          </div>
        </main>
      </Document>
    )
  }
}

export interface AdminQuickNavBarProps {
  role: string
  activeKey: AdminModuleKey
}

/**
 * Compact horizontal admin switcher for full-width two-column admin workspaces
 * (e.g. Checklist Templates) that already reserve the left rail for domain items.
 */
export function AdminQuickNavBar(handle: Handle<AdminQuickNavBarProps>) {
  return () => {
    let { role, activeKey } = handle.props
    let groups = adminGroupsForRole(role)
    let items = groups.flatMap((group) => [...group.items])

    return (
      <nav aria-label="Administration sections" mix={quickNavBarStyle}>
        <a
          href={routes.admin.index.href()}
          aria-current={activeKey === 'hub' ? 'page' : undefined}
          mix={activeKey === 'hub' ? quickNavPillActiveStyle : quickNavPillStyle}
        >
          Admin Overview
        </a>
        {items.map((item) => {
          let isActive = item.key === activeKey
          return (
            <a
              key={item.key}
              href={item.href}
              aria-current={isActive ? 'page' : undefined}
              mix={isActive ? quickNavPillActiveStyle : quickNavPillStyle}
            >
              {item.shortLabel}
            </a>
          )
        })}
      </nav>
    )
  }
}

const adminShellContainerStyle = css({
  maxWidth: '92rem',
})

const crumbSegmentStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.5rem',
})

const adminLayoutGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(14.5rem, 16.5rem) minmax(0, 1fr)',
  gap: '1.25rem',
  alignItems: 'start',
  '@media (max-width: 960px)': {
    gridTemplateColumns: '1fr',
  },
})

const adminRailStyle = css({
  position: 'sticky',
  insetBlockStart: '1rem',
  '@media (max-width: 960px)': {
    position: 'static',
  },
})

const adminRailCardStyle = css({
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line)',
  borderRadius: '10px',
  padding: '0.9rem',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.4rem',
})

const adminRailHeaderStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
  paddingBottom: '0.6rem',
  marginBottom: '0.2rem',
  borderBottom: '1px solid var(--line)',
})

const adminRailBrandStyle = css({
  fontSize: '0.82rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
  color: 'var(--muted)',
})

const railGroupStyle = css({
  marginTop: '0.55rem',
  paddingTop: '0.55rem',
  borderTop: '1px solid var(--line)',
})

const railGroupHeadingStyle = css({
  fontSize: '0.74rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
  color: 'var(--muted)',
  paddingInline: '0.55rem',
  marginBottom: '0.3rem',
})

const railListStyle = css({
  listStyle: 'none',
  margin: 0,
  padding: 0,
  display: 'flex',
  flexDirection: 'column',
  gap: '0.15rem',
})

const railLinkBase = {
  display: 'block',
  padding: '0.45rem 0.65rem',
  borderRadius: '7px',
  textDecoration: 'none',
  fontSize: '0.87rem',
  lineHeight: 1.35,
  borderLeftWidth: '3px',
  borderLeftStyle: 'solid',
}

const railLinkStyle = css({
  ...railLinkBase,
  color: 'var(--ink)',
  fontWeight: 500,
  borderLeftColor: 'transparent',
  '&:hover': {
    backgroundColor: 'var(--row-hover)',
  },
})

const railLinkActiveStyle = css({
  ...railLinkBase,
  color: 'var(--accent)',
  fontWeight: 700,
  borderLeftColor: 'var(--accent)',
  backgroundColor: 'var(--accent-soft)',
})

const adminContentStyle = css({
  minWidth: 0,
})

const quickNavBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.45rem',
  marginBottom: '1rem',
  padding: '0.55rem 0.75rem',
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line)',
  borderRadius: '8px',
})

const quickNavPillBase = {
  display: 'inline-flex',
  alignItems: 'center',
  padding: '0.3rem 0.65rem',
  borderRadius: '6px',
  textDecoration: 'none',
  fontSize: '0.82rem',
  fontWeight: 600,
  borderWidth: '1px',
  borderStyle: 'solid',
}

const quickNavPillStyle = css({
  ...quickNavPillBase,
  color: 'var(--ink)',
  backgroundColor: 'var(--panel-subtle)',
  borderColor: 'var(--line)',
  '&:hover': {
    backgroundColor: 'var(--row-hover)',
  },
})

const quickNavPillActiveStyle = css({
  ...quickNavPillBase,
  color: 'var(--accent)',
  backgroundColor: 'var(--accent-soft)',
  borderColor: 'var(--accent)',
})
