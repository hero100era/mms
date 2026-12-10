import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import { routes } from '../routes.ts'

export type TrainingWorkflowTab =
  | 'inbox'
  | 'plan-new'
  | 'plan-detail'
  | 'monitoring'
  | 'compliance'
  | 'catalog'
  | 'matrix'

export interface TrainingWorkflowNavProps {
  active: TrainingWorkflowTab
  role: string
}

const navBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.5rem',
  padding: '0.6rem 0.75rem',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
  borderRadius: '0.5rem',
  marginBottom: '1.25rem',
  alignItems: 'center',
})

const navLinkStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.35rem',
  padding: '0.4rem 0.75rem',
  borderRadius: '0.375rem',
  fontSize: '0.84rem',
  fontWeight: 500,
  textDecoration: 'none',
  color: 'var(--ink)',
  border: '1px solid transparent',
  backgroundColor: 'transparent',
})

const navLinkActiveStyle = css({
  backgroundColor: 'var(--panel)',
  borderColor: 'var(--accent)',
  color: 'var(--accent)',
  fontWeight: 600,
})

export function TrainingWorkflowNav(handle: Handle<TrainingWorkflowNavProps>) {
  return () => {
    let { active, role } = handle.props
    let canPlan = role === 'int_training' || role === 'int_compliance' || role === 'int_manager' || role === 'int_hr'
    let canCompliance = role === 'int_training' || role === 'int_compliance' || role === 'int_manager' || role === 'int_hr'
    let canAdmin = role === 'int_training' || role === 'int_compliance' || role === 'int_hr' || role === 'int_sysadmin'

    return (
      <nav aria-label="Training & Qualification Workflows" mix={navBarStyle}>
        <a
          href={routes.training.index.href()}
          mix={active === 'inbox' ? [navLinkStyle, navLinkActiveStyle] : navLinkStyle}
        >
          Action Inbox
        </a>
        {canPlan ? (
          <a
            href={routes.training.planNew.href()}
            mix={active === 'plan-new' ? [navLinkStyle, navLinkActiveStyle] : navLinkStyle}
          >
            New Training Plan
          </a>
        ) : null}
        <a
          href={routes.training.monitoringIndex.href()}
          mix={active === 'monitoring' ? [navLinkStyle, navLinkActiveStyle] : navLinkStyle}
        >
          Activity Monitoring (2-Yr)
        </a>
        {canCompliance ? (
          <a
            href={routes.training.complianceIndex.href()}
            mix={active === 'compliance' ? [navLinkStyle, navLinkActiveStyle] : navLinkStyle}
          >
            Suspensions &amp; Remedial
          </a>
        ) : null}
        {canAdmin ? (
          <a
            href={routes.admin.trainingCatalog.index.href()}
            mix={active === 'catalog' ? [navLinkStyle, navLinkActiveStyle] : navLinkStyle}
          >
            RO Code Curriculum
          </a>
        ) : null}
        {canAdmin ? (
          <a
            href={routes.admin.qualifications.index.href()}
            mix={active === 'matrix' ? [navLinkStyle, navLinkActiveStyle] : navLinkStyle}
          >
            Qualification Matrix
          </a>
        ) : null}
      </nav>
    )
  }
}
