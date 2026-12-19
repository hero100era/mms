import type { Handle, RemixNode } from 'remix/component'
import { css } from 'remix/component'

import { Document } from '../document.tsx'
import {
  alertBannerStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  countPillStyle,
  pageShellStyle,
  successBannerStyle,
} from '../theme.ts'

export const workspaceShellStyle = css({
  maxWidth: '94rem',
})

export const workspaceHeaderStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'flex-start',
  flexWrap: 'wrap',
  gap: '1rem',
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line)',
  borderTop: '3px solid var(--accent)',
  borderRadius: '10px',
  padding: '1.1rem 1.35rem',
  marginBottom: '1.25rem',
})

export const workspaceHeaderTitleRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: '0.6rem',
})

export const workspaceTitleStyle = css({
  margin: 0,
  fontSize: '1.45rem',
  lineHeight: 1.25,
  letterSpacing: '-0.015em',
})

export const workspaceSubtitleStyle = css({
  margin: '0.3rem 0 0',
  color: 'var(--muted)',
  fontSize: '0.9rem',
})

export const workspaceGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(19rem, 23.5rem) minmax(0, 1fr)',
  gap: '1.25rem',
  alignItems: 'start',
  '@media (max-width: 960px)': {
    gridTemplateColumns: '1fr',
  },
})

export const leftRailStyle = css({
  position: 'sticky',
  insetBlockStart: '1rem',
  display: 'flex',
  flexDirection: 'column',
  gap: '1rem',
  '@media (max-width: 960px)': {
    position: 'static',
  },
})

export const rightCanvasStyle = css({
  minWidth: 0,
  display: 'flex',
  flexDirection: 'column',
  gap: '1rem',
})

export const railCardStyle = css({
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line)',
  borderRadius: '10px',
  padding: '1rem 1.1rem',
})

export const railCardHighlightStyle = css({
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--accent)',
  borderTop: '3px solid var(--accent)',
  borderRadius: '10px',
  padding: '1rem 1.1rem',
})

export const railCardHeaderStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
  marginBottom: '0.75rem',
})

export const railCardTitleStyle = css({
  margin: 0,
  fontSize: '0.86rem',
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
  color: 'var(--muted)',
  fontWeight: 700,
})

const stepperListStyle = css({
  listStyle: 'none',
  margin: 0,
  padding: 0,
  display: 'flex',
  flexDirection: 'column',
  gap: '0.2rem',
})

const stepItemStyle = css({
  position: 'relative',
  display: 'grid',
  gridTemplateColumns: '1.6rem minmax(0, 1fr)',
  gap: '0.65rem',
  paddingBlock: '0.35rem',
  alignItems: 'start',
})

const stepDotBase = {
  width: '1.5rem',
  height: '1.5rem',
  borderRadius: '999px',
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  fontSize: '0.74rem',
  fontWeight: 700,
  borderWidth: '1.5px',
  borderStyle: 'solid',
  flexShrink: 0,
}

const stepDotStyles = {
  done: css({
    ...stepDotBase,
    backgroundColor: 'var(--success-bg)',
    color: 'var(--success-ink)',
    borderColor: 'var(--success-line)',
  }),
  active: css({
    ...stepDotBase,
    backgroundColor: 'var(--accent)',
    color: 'var(--accent-ink)',
    borderColor: 'var(--accent)',
  }),
  pending: css({
    ...stepDotBase,
    backgroundColor: 'var(--panel-subtle)',
    color: 'var(--muted)',
    borderColor: 'var(--line-strong)',
  }),
  blocked: css({
    ...stepDotBase,
    backgroundColor: 'var(--danger-bg)',
    color: 'var(--danger-ink)',
    borderColor: 'var(--danger-line)',
  }),
  skipped: css({
    ...stepDotBase,
    backgroundColor: 'var(--neutral-bg)',
    color: 'var(--muted)',
    borderColor: 'var(--neutral-line)',
  }),
}

const stepLabelStyle = css({
  fontSize: '0.88rem',
  fontWeight: 600,
  color: 'var(--ink)',
  lineHeight: 1.3,
})

const stepLabelMutedStyle = css({
  fontSize: '0.88rem',
  fontWeight: 500,
  color: 'var(--muted)',
  lineHeight: 1.3,
})

const stepDetailStyle = css({
  fontSize: '0.78rem',
  color: 'var(--muted)',
  marginTop: '0.12rem',
  lineHeight: 1.35,
})

const navListStyle = css({
  listStyle: 'none',
  margin: 0,
  padding: 0,
  display: 'flex',
  flexDirection: 'column',
  gap: '0.25rem',
})

const navLinkBase = {
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
  padding: '0.5rem 0.7rem',
  borderRadius: '7px',
  textDecoration: 'none',
  fontSize: '0.88rem',
  fontWeight: 500,
  borderLeftWidth: '3px',
  borderLeftStyle: 'solid',
}

const navLinkStyle = css({
  ...navLinkBase,
  color: 'var(--ink)',
  borderLeftColor: 'transparent',
  backgroundColor: 'transparent',
  '&:hover': {
    backgroundColor: 'var(--row-hover)',
  },
})

const navLinkActiveStyle = css({
  ...navLinkBase,
  color: 'var(--accent)',
  fontWeight: 700,
  borderLeftColor: 'var(--accent)',
  backgroundColor: 'var(--accent-soft)',
})

const navLabelWrapStyle = css({
  display: 'flex',
  flexDirection: 'column',
  minWidth: 0,
})

const navSubtextStyle = css({
  fontSize: '0.75rem',
  fontWeight: 400,
  color: 'var(--muted)',
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  whiteSpace: 'nowrap',
})

const infoBannerStyle = css({
  padding: '0.8rem 1rem',
  borderRadius: '8px',
  marginBottom: '1rem',
  fontWeight: 500,
  border: '1px solid var(--info-line)',
  backgroundColor: 'var(--info-bg)',
  color: 'var(--info-ink)',
})


const groupDetailsStyle = css({
  borderBottom: '1px solid var(--line)',
  paddingBlock: '0.35rem',
  '&:last-child': { borderBottom: 'none', paddingBottom: 0 },
  '&:first-child': { paddingTop: 0 },
})

const groupSummaryStyle = css({
  listStyle: 'none',
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
  padding: '0.45rem 0.4rem',
  borderRadius: '6px',
  cursor: 'pointer',
  fontSize: '0.84rem',
  fontWeight: 700,
  color: 'var(--ink)',
  userSelect: 'none',
  '&:hover': { backgroundColor: 'var(--row-hover)' },
  '&::-webkit-details-marker': { display: 'none' },
})

const groupTitleLeftStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.45rem',
  minWidth: 0,
})

const groupDotBase = {
  width: '1.15rem',
  height: '1.15rem',
  borderRadius: '999px',
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  fontSize: '0.68rem',
  fontWeight: 700,
  borderWidth: '1.5px',
  borderStyle: 'solid',
  flexShrink: 0,
}

const groupDotStyles = {
  done: css({
    ...groupDotBase,
    backgroundColor: 'var(--success-bg)',
    color: 'var(--success-ink)',
    borderColor: 'var(--success-line)',
  }),
  active: css({
    ...groupDotBase,
    backgroundColor: 'var(--accent)',
    color: 'var(--accent-ink)',
    borderColor: 'var(--accent)',
  }),
  pending: css({
    ...groupDotBase,
    backgroundColor: 'var(--panel-subtle)',
    color: 'var(--muted)',
    borderColor: 'var(--line-strong)',
  }),
  warn: css({
    ...groupDotBase,
    backgroundColor: 'var(--warn-bg)',
    color: 'var(--warn-ink)',
    borderColor: 'var(--warn-line)',
  }),
}

const groupSubListStyle = css({
  listStyle: 'none',
  margin: '0.2rem 0 0.3rem 0.55rem',
  padding: '0 0 0 0.65rem',
  borderLeft: '1.5px solid var(--line)',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.18rem',
})

const subNavLinkBase = {
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.45rem',
  padding: '0.38rem 0.6rem',
  borderRadius: '6px',
  textDecoration: 'none',
  fontSize: '0.84rem',
  fontWeight: 500,
}

const subNavLinkStyle = css({
  ...subNavLinkBase,
  color: 'var(--muted)',
  backgroundColor: 'transparent',
  '&:hover': {
    color: 'var(--ink)',
    backgroundColor: 'var(--row-hover)',
  },
})

const subNavLinkActiveStyle = css({
  ...subNavLinkBase,
  color: 'var(--accent)',
  fontWeight: 700,
  backgroundColor: 'var(--accent-soft)',
})

export interface BreadcrumbItem {
  label: string
  href?: string
}

export interface WorkflowStep {
  key: string
  label: string
  detail?: string
  state: 'done' | 'active' | 'pending' | 'blocked' | 'skipped'
}

export interface RailNavItem {
  key: string
  label: string
  href: string
  active?: boolean
  count?: number
  subtext?: string
  badge?: { label: string; tone: keyof typeof badgeToneStyles }
}

export interface WorkflowStepperProps {
  title?: string
  steps: WorkflowStep[]
  statusBadge?: { label: string; tone: keyof typeof badgeToneStyles }
}

export function WorkflowStepper(handle: Handle<WorkflowStepperProps>) {
  return () => {
    let { title = 'Workflow Progress', steps, statusBadge } = handle.props
    return (
      <section mix={[railCardStyle]} aria-label={title}>
        <div mix={[railCardHeaderStyle]}>
          <h2 mix={[railCardTitleStyle]}>{title}</h2>
          {statusBadge ? <span mix={[badgeToneStyles[statusBadge.tone]]}>{statusBadge.label}</span> : null}
        </div>
        <ol mix={[stepperListStyle]}>
          {steps.map((step, idx) => (
            <li key={step.key} mix={[stepItemStyle]}>
              <span mix={[stepDotStyles[step.state]]} aria-hidden="true">
                {step.state === 'done' ? '✓' : step.state === 'blocked' ? '!' : step.state === 'skipped' ? '–' : String(idx + 1)}
              </span>
              <div>
                <div mix={[step.state === 'pending' || step.state === 'skipped' ? stepLabelMutedStyle : stepLabelStyle]}>
                  {step.label}
                </div>
                {step.detail ? <div mix={[stepDetailStyle]}>{step.detail}</div> : null}
              </div>
            </li>
          ))}
        </ol>
      </section>
    )
  }
}

export interface RailSectionNavProps {
  title?: string
  items: RailNavItem[]
  headerRight?: RemixNode
}

export function RailSectionNav(handle: Handle<RailSectionNavProps>) {
  return () => {
    let { title = 'Sections', items, headerRight } = handle.props
    return (
      <nav mix={[railCardStyle]} aria-label={title}>
        <div mix={[railCardHeaderStyle]}>
          <h2 mix={[railCardTitleStyle]}>{title}</h2>
          {headerRight ?? null}
        </div>
        <ul mix={[navListStyle]}>
          {items.map((item) => (
            <li key={item.key}>
              <a
                href={item.href}
                aria-current={item.active ? 'page' : undefined}
                mix={[item.active ? navLinkActiveStyle : navLinkStyle]}
              >
                <span mix={[navLabelWrapStyle]}>
                  <span>{item.label}</span>
                  {item.subtext ? <span mix={[navSubtextStyle]}>{item.subtext}</span> : null}
                </span>
                {item.badge ? (
                  <span mix={[badgeToneStyles[item.badge.tone]]}>{item.badge.label}</span>
                ) : item.count !== undefined ? (
                  <span mix={[countPillStyle]}>{item.count}</span>
                ) : null}
              </a>
            </li>
          ))}
        </ul>
      </nav>
    )
  }
}


export interface RailNavGroup {
  key: string
  label: string
  state: 'done' | 'active' | 'pending' | 'warn'
  defaultOpen?: boolean
  count?: number
  items: RailNavItem[]
}

export interface RailGroupedNavProps {
  title?: string
  groups: RailNavGroup[]
  headerRight?: RemixNode
}

export function RailGroupedNav(handle: Handle<RailGroupedNavProps>) {
  return () => {
    let { title = 'Workflow Navigation', groups, headerRight } = handle.props
    return (
      <nav mix={[railCardStyle]} aria-label={title}>
        <div mix={[railCardHeaderStyle]}>
          <h2 mix={[railCardTitleStyle]}>{title}</h2>
          {headerRight ?? null}
        </div>
        <div>
          {groups.map((group, idx) => {
            let hasActiveChild = group.items.some((it) => it.active)
            let isOpen = group.defaultOpen ?? (hasActiveChild || group.state === 'active')
            return (
              <details key={group.key} open={isOpen} mix={[groupDetailsStyle]}>
                <summary mix={[groupSummaryStyle]}>
                  <span mix={[groupTitleLeftStyle]}>
                    <span mix={[groupDotStyles[group.state]]} aria-hidden="true">
                      {group.state === 'done' ? '✓' : group.state === 'warn' ? '!' : String(idx + 1)}
                    </span>
                    <span>{group.label}</span>
                  </span>
                  {group.count !== undefined ? <span mix={[countPillStyle]}>{group.count}</span> : null}
                </summary>
                <ul mix={[groupSubListStyle]}>
                  {group.items.map((item) => (
                    <li key={item.key}>
                      <a
                        href={item.href}
                        aria-current={item.active ? 'page' : undefined}
                        mix={[item.active ? subNavLinkActiveStyle : subNavLinkStyle]}
                      >
                        <span mix={[navLabelWrapStyle]}>
                          <span>{item.label}</span>
                          {item.subtext ? <span mix={[navSubtextStyle]}>{item.subtext}</span> : null}
                        </span>
                        {item.badge ? (
                          <span mix={[badgeToneStyles[item.badge.tone]]}>{item.badge.label}</span>
                        ) : item.count !== undefined ? (
                          <span mix={[countPillStyle]}>{item.count}</span>
                        ) : null}
                      </a>
                    </li>
                  ))}
                </ul>
              </details>
            )
          })}
        </div>
      </nav>
    )
  }
}

export interface TwoColumnWorkspaceProps {
  documentTitle: string
  breadcrumbs: BreadcrumbItem[]
  breadcrumbRight?: RemixNode
  header: RemixNode
  message?: string
  error?: string
  notice?: RemixNode
  rail: RemixNode
  children: RemixNode
}

const workspaceBreadcrumbRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  gap: '0.5rem 1rem',
  marginBottom: '1rem',
})

const workspaceBreadcrumbInlineStyle = css({
  marginBottom: 0,
})

const workspaceBreadcrumbRightStyle = css({
  marginLeft: 'auto',
  flexShrink: 0,
})

export function TwoColumnWorkspace(handle: Handle<TwoColumnWorkspaceProps>) {
  return () => {
    let { documentTitle, breadcrumbs, breadcrumbRight, header, message, error, notice, rail, children } = handle.props
    return (
      <Document title={documentTitle}>
        <main mix={[pageShellStyle, workspaceShellStyle]}>
          {breadcrumbRight ? (
            <div mix={[workspaceBreadcrumbRowStyle]}>
              <nav aria-label="Breadcrumb" mix={[breadcrumbNavStyle, workspaceBreadcrumbInlineStyle]}>
                {breadcrumbs.map((crumb, idx) => (
                  <span key={`${crumb.label}-${idx}`}>
                    {idx > 0 ? <span aria-hidden="true"> / </span> : null}
                    {crumb.href ? <a href={crumb.href}>{crumb.label}</a> : <span aria-current="page">{crumb.label}</span>}
                  </span>
                ))}
              </nav>
              <div mix={[workspaceBreadcrumbRightStyle]}>{breadcrumbRight}</div>
            </div>
          ) : (
            <nav aria-label="Breadcrumb" mix={[breadcrumbNavStyle]}>
              {breadcrumbs.map((crumb, idx) => (
                <span key={`${crumb.label}-${idx}`}>
                  {idx > 0 ? <span aria-hidden="true"> / </span> : null}
                  {crumb.href ? <a href={crumb.href}>{crumb.label}</a> : <span aria-current="page">{crumb.label}</span>}
                </span>
              ))}
            </nav>
          )}

          {header}

          {message ? <p role="status" mix={[successBannerStyle]}>{message}</p> : null}
          {error ? <p role="alert" mix={[alertBannerStyle]}>{error}</p> : null}
          {notice ? <div mix={[infoBannerStyle]}>{notice}</div> : null}

          <div mix={[workspaceGridStyle]}>
            <aside mix={[leftRailStyle]}>{rail}</aside>
            <div mix={[rightCanvasStyle]}>{children}</div>
          </div>
        </main>
      </Document>
    )
  }
}
