import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { JobRow } from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import {
  actionGroupStyle,
  alertBannerStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  countPillStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  successBannerStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'

const filterRowStyle = css({ display: 'flex', flexWrap: 'wrap', gap: '0.5rem', marginBottom: '1rem' })
const tableStyle = css({ width: '100%', borderCollapse: 'collapse', fontSize: '0.92rem' })
const thStyle = css({
  textAlign: 'left',
  padding: '0.65rem 0.75rem',
  borderBottom: '2px solid var(--line-strong)',
  color: 'var(--muted)',
  fontWeight: 600,
})
const tdStyle = css({
  padding: '0.65rem 0.75rem',
  borderBottom: '1px solid var(--line)',
  verticalAlign: 'top',
})
const emptyStyle = css({ color: 'var(--muted)', margin: '0.5rem 0 0' })

const JOB_TYPES = ['all', 'survey', 'audit', 'mc_testing', 'newbuilding', 'pac', 'manual_support'] as const

export interface JobsListProps {
  role: string
  jobs: JobRow[]
  currentType: string
  message?: string
  error?: string
}

export function JobsListPage(handle: Handle<JobsListProps>) {
  return () => {
    let { role, jobs, currentType, message, error } = handle.props
    let canCreate =
      role === 'int_coordinator' ||
      role === 'int_manager' ||
      role === 'int_surveyor' ||
      role === 'int_auditor'

    return (
      <Document title="Operational Jobs | MMS">
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">Operational Jobs</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>Operational Jobs</h1>
              <p mix={heroSubtitleStyle}>
                Multi-stream execution queue across Survey, Audit, MC Testing, Newbuilding, Plan Approval (PAC), and Manual Support.
              </p>
            </div>
            <div mix={actionGroupStyle}>
              {canCreate ? (
                <>
                  <a href={`${routes.jobs.new.href()}?job_type=manual_support`} mix={secondaryLinkButtonStyle}>
                    + New Manual Support
                  </a>
                  <a href={routes.jobs.new.href()} mix={primaryLinkButtonStyle}>
                    + New Job
                  </a>
                </>
              ) : null}
            </div>
          </header>

          {message ? <p role="status" mix={successBannerStyle}>{message}</p> : null}
          {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

          <div mix={filterRowStyle}>
            {JOB_TYPES.map((jt) => (
              <a
                key={jt}
                href={jt === 'all' ? routes.jobs.index.href() : `${routes.jobs.index.href()}?job_type=${jt}`}
                mix={currentType === jt ? primaryLinkButtonStyle : secondaryLinkButtonStyle}
              >
                {jt === 'all' ? 'All Streams' : jt.replace('_', ' ')}
              </a>
            ))}
          </div>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Jobs Queue</h2>
              <span mix={countPillStyle}>{jobs.length}</span>
            </div>

            {jobs.length === 0 ? (
              <p mix={emptyStyle}>No operational jobs found for this stream filter.</p>
            ) : (
              <table mix={tableStyle}>
                <thead>
                  <tr>
                    <th mix={thStyle}>Stream / Description</th>
                    <th mix={thStyle}>Target</th>
                    <th mix={thStyle}>Office / Handling Unit</th>
                    <th mix={thStyle}>Lead / Reviewer</th>
                    <th mix={thStyle}>Status</th>
                  </tr>
                </thead>
                <tbody>
                  {jobs.map((job) => (
                    <tr key={job.id}>
                      <td mix={tdStyle}>
                        <a href={routes.jobs.detail.href({ id: job.id })}>
                          <strong>{job.job_type.toUpperCase()}</strong> — {job.description || job.id.slice(0, 8)}
                        </a>
                        {job.survey_request_no ? <div>Request: {job.survey_request_no}</div> : null}
                      </td>
                      <td mix={tdStyle}>
                        {job.ship_name ? `${job.ship_name} (${job.ship_imo_number ?? ''})` : job.org_name ?? '—'}
                      </td>
                      <td mix={tdStyle}>
                        {job.office_unit_name ?? '—'}
                        {job.handling_unit_name ? <div>Routed: {job.handling_unit_name}</div> : null}
                      </td>
                      <td mix={tdStyle}>
                        <div>Lead: {job.lead_user_name ?? 'Unassigned'}</div>
                        <div>Reviewer: {job.reviewer_user_name ?? 'Unassigned'}</div>
                      </td>
                      <td mix={tdStyle}>
                        <span mix={badgeToneStyles[job.job_status === 'completed' || job.job_status === 'approved' ? 'success' : job.job_status === 'pending_review' ? 'info' : 'warn']}>
                          {job.job_status}
                        </span>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </section>
        </main>
      </Document>
    )
  }
}
