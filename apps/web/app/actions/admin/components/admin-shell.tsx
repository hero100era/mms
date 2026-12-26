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
    let isHub = activeKey === 'hub'

    return (
      <Document title={title}>
        <main mix={[pageShellStyle, adminShellContainerStyle]}>
          <div mix={breadcrumbRowStyle}>
            <nav aria-label="Breadcrumb" mix={[breadcrumbNavStyle, breadcrumbNavInlineStyle]}>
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
            <span mix={[badgeToneStyles.info, roleBadgeStyle]}>{roleLabel(role)}</span>
          </div>

          <AdminQuickNavBar role={role} activeKey={activeKey} />

          <div mix={adminContentStyle}>{children}</div>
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
 * Unified horizontal admin navigation bar shared by AdminShell and full-width
 * two-column admin workspaces (e.g. Checklist Templates).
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
  maxWidth: '94rem',
})

const breadcrumbRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  gap: '0.5rem 1rem',
  marginBottom: '1rem',
})

const breadcrumbNavInlineStyle = css({
  marginBottom: 0,
})

const roleBadgeStyle = css({
  marginLeft: 'auto',
  flexShrink: 0,
})

const crumbSegmentStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.5rem',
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
  borderRadius: '10px',
  boxShadow: 'var(--shadow-xs)',
})

const quickNavPillBase = {
  display: 'inline-flex',
  alignItems: 'center',
  padding: '0.32rem 0.7rem',
  borderRadius: '7px',
  textDecoration: 'none',
  fontSize: '0.82rem',
  fontWeight: 600,
  borderWidth: '1px',
  borderStyle: 'solid',
  transition: 'background-color 120ms ease, border-color 120ms ease, color 120ms ease',
}

const quickNavPillStyle = css({
  ...quickNavPillBase,
  color: 'var(--ink)',
  backgroundColor: 'var(--panel-subtle)',
  borderColor: 'var(--line)',
  '&:hover': {
    backgroundColor: 'var(--row-hover)',
    borderColor: 'var(--accent)',
  },
})

const quickNavPillActiveStyle = css({
  ...quickNavPillBase,
  color: 'var(--accent)',
  backgroundColor: 'var(--accent-soft)',
  borderColor: 'var(--accent)',
})
