import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { JobRow } from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import {
  actionGroupStyle,
  alertBannerStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  compactActionLinkStyle,
  countPillStyle,
  dataTableStyle,
  emptyStateStyle,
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
  subMetaStyle,
  successBannerStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'
import { buildPageHref, type PaginationState } from '../../../lib/pagination.ts'
import { PaginationBar } from '../../components/pagination-bar.tsx'
import {
  ALL_JOB_STREAMS,
  getStreamConfig,
  streamDetailHref,
  streamIndexHref,
  streamNewHref,
  type JobStreamConfig,
} from '../../../jobs/streams.ts'

const filterRowStyle = css({ display: 'flex', flexWrap: 'wrap', gap: '0.5rem', marginBottom: '1.15rem' })
const wideShellStyle = css({ maxWidth: '88rem' })
const statusStackStyle = css({ display: 'flex', flexDirection: 'column', gap: '0.3rem', alignItems: 'flex-start' })

export interface JobsListProps {
  role: string
  jobs: JobRow[]
  currentType: string
  stream?: JobStreamConfig
  pagination?: PaginationState
  message?: string
  error?: string
}

export function JobsListPage(handle: Handle<JobsListProps>) {
  return () => {
    let { role, jobs, currentType, stream, pagination, message, error } = handle.props
    let totalJobs = pagination?.total ?? jobs.length
    let basePath = stream ? streamIndexHref(stream.jobType) : routes.jobs.index.href()
    let canCreate =
      role === 'int_coordinator' ||
      role === 'int_manager' ||
      role === 'int_surveyor' ||
      role === 'int_auditor'

    let pageTitle = stream ? `${stream.label} | MMS` : 'Operational Jobs | MMS'
    let heading = stream ? stream.label : 'Operational Jobs'
    let subtitle = stream
      ? stream.description
      : 'Multi-stream execution queue across Survey, Audit, MC Testing, Plan Approval (PAC), Newbuilding, and Manual Support.'

    return (
      <Document title={pageTitle}>
        <main mix={[pageShellStyle, wideShellStyle]}>
          <nav aria-label="Breadcrumb" mix={[breadcrumbNavStyle]}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            {stream ? (
              <>
                <a href={routes.jobs.index.href()}>Operational Jobs</a>
                <span aria-hidden="true">/</span>
                <span aria-current="page">{stream.label}</span>
              </>
            ) : (
              <span aria-current="page">Operational Jobs</span>
            )}
          </nav>

          <header mix={[heroHeaderStyle]}>
            <div>
              <h1 mix={[heroTitleStyle]}>{heading}</h1>
              <p mix={[heroSubtitleStyle]}>{subtitle}</p>
            </div>
            <div mix={[actionGroupStyle]}>
              <a href={routes.jobReports.worklist.href()} mix={[secondaryLinkButtonStyle]}>
                Report Worklist
              </a>
              {canCreate ? (
                stream ? (
                  <a href={streamNewHref(stream.jobType)} mix={[primaryLinkButtonStyle]}>
                    + New {stream.singularLabel}
                  </a>
                ) : (
                  <>
                    <a href={streamNewHref('manual_support')} mix={[secondaryLinkButtonStyle]}>
                      + New Manual Support
                    </a>
                    <a href={routes.jobs.new.href()} mix={[primaryLinkButtonStyle]}>
                      + New Job
                    </a>
                  </>
                )
              ) : null}
            </div>
          </header>

          {message ? <p role="status" mix={[successBannerStyle]}>{message}</p> : null}
          {error ? <p role="alert" mix={[alertBannerStyle]}>{error}</p> : null}

          <nav aria-label="Job Streams" mix={[filterRowStyle]}>
            <a
              href={buildPageHref(routes.jobs.index.href(), undefined, 1, pagination?.pageSize)}
              mix={[!stream && currentType === 'all' ? primaryLinkButtonStyle : secondaryLinkButtonStyle]}
            >
              All Streams
            </a>
            {ALL_JOB_STREAMS.map((s) => (
              <a
                key={s.jobType}
                href={buildPageHref(streamIndexHref(s.jobType), undefined, 1, pagination?.pageSize)}
                mix={[currentType === s.jobType ? primaryLinkButtonStyle : secondaryLinkButtonStyle]}
              >
                {s.label}
              </a>
            ))}
          </nav>

          <section mix={[panelCardStyle]}>
            <div mix={[sectionHeaderRowStyle]}>
              <h2 mix={[sectionTitleStyle]}>{stream ? `${stream.label} Queue` : 'Jobs Queue'}</h2>
              <span mix={[countPillStyle]}>{totalJobs}</span>
            </div>

            {jobs.length === 0 ? (
              <div mix={[emptyStateStyle]}>No operational jobs found for this stream.</div>
            ) : (
              <div mix={[tableRegionStyle]}>
                <table mix={[dataTableStyle]}>
                  <thead mix={[tableHeadStyle]}>
                    <tr>
                      <th mix={[tableThStyle]}>Stream / Description</th>
                      <th mix={[tableThStyle]}>Target</th>
                      <th mix={[tableThStyle]}>Office / Handling Unit</th>
                      <th mix={[tableThStyle]}>Lead / Reviewer</th>
                      <th mix={[tableThStyle]}>Workflow Status</th>
                      <th mix={[tableThStyle]}>Open</th>
                    </tr>
                  </thead>
                  <tbody>
                    {jobs.map((job) => {
                      let rowStream = getStreamConfig(job.job_type)
                      let detailUrl = streamDetailHref(job.job_type, job.id)
                      return (
                        <tr key={job.id} mix={[tableTrStyle]}>
                          <td mix={[tableTdStyle]}>
                            <a href={detailUrl}>
                              <strong>{rowStream.shortCode}</strong> — {job.description || job.id.slice(0, 8)}
                            </a>
                            {job.survey_request_no ? (
                              <span mix={[subMetaStyle]}>Request: {job.survey_request_no}</span>
                            ) : null}
                          </td>
                          <td mix={[tableTdStyle]}>
                            {job.ship_name ? (
                              <>
                                <strong>{job.ship_name}</strong>
                                {job.ship_imo_number ? (
                                  <span mix={[subMetaStyle, monoTextStyle]}>IMO {job.ship_imo_number}</span>
                                ) : null}
                              </>
                            ) : (
                              job.org_name ?? '—'
                            )}
                          </td>
                          <td mix={[tableTdStyle]}>
                            {job.office_unit_name ?? '—'}
                            {job.handling_unit_name ? (
                              <span mix={[subMetaStyle]}>Routed: {job.handling_unit_name}</span>
                            ) : null}
                          </td>
                          <td mix={[tableTdStyle]}>
                            <div>Lead: {job.lead_user_name ?? 'Unassigned'}</div>
                            <span mix={[subMetaStyle]}>Reviewer: {job.reviewer_user_name ?? 'Unassigned'}</span>
                          </td>
                          <td mix={[tableTdStyle]}>
                            <div mix={[statusStackStyle]}>
                              <span
                                mix={[
                                  badgeToneStyles[
                                    job.job_status === 'completed' || job.job_status === 'approved'
                                      ? 'success'
                                      : job.job_status === 'pending_review'
                                        ? 'info'
                                        : 'warn'
                                  ],
                                ]}
                              >
                                {job.job_status}
                              </span>
                              {job.current_report_status ? (
                                <span mix={[badgeToneStyles.neutral]}>
                                  Report Rev {job.current_report_revision ?? 1}: {job.current_report_status}
                                </span>
                              ) : null}
                            </div>
                          </td>
                          <td mix={[tableTdStyle]}>
                            <a href={detailUrl} mix={[compactActionLinkStyle]}>
                              Workspace &rarr;
                            </a>
                          </td>
                        </tr>
                      )
                    })}
                  </tbody>
                </table>
              </div>
            )}
            {pagination ? (
              <PaginationBar
                pagination={pagination}
                basePath={basePath}
                query={!stream && currentType !== 'all' ? { job_type: currentType } : undefined}
                itemLabel="jobs"
              />
            ) : null}
          </section>
        </main>
      </Document>
    )
  }
}
