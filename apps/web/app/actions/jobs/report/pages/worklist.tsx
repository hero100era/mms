import type { Handle } from 'remix/component'
import type { JobReportWorklistRow } from '@mms/pgrst-client'

import { Document } from '../../../document.tsx'
import { routes } from '../../../../routes.ts'
import { buildPageHref, type PaginationState } from '../../../../lib/pagination.ts'
import { PaginationBar } from '../../../components/pagination-bar.tsx'
import {
  actionGroupStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  countPillStyle,
  dataTableStyle,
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
} from '../../../theme.ts'

export interface ReportWorklistPageProps {
  scope: string
  rows: JobReportWorklistRow[]
  pagination?: PaginationState
  role: string
}

const SCOPES = [
  { key: 'all', label: 'All Open' },
  { key: 'my_drafts', label: 'My Drafts' },
  { key: 'awaiting_countersign', label: 'Awaiting Countersign' },
  { key: 'awaiting_review', label: 'Awaiting Review' },
  { key: 'awaiting_release', label: 'Awaiting Release' },
  { key: 'overdue', label: 'Overdue Submissions' },
] as const

export function ReportWorklistPage(handle: Handle<ReportWorklistPageProps>) {
  return () => {
    let { scope, rows, pagination } = handle.props
    let totalRows = pagination?.total ?? rows.length
    return (
    <Document title="Survey Report Worklist · MMS">
      <div mix={[pageShellStyle]}>
        <nav mix={[breadcrumbNavStyle]}>
          <a href={routes.jobs.index.href()}>Jobs</a>
          <span>/</span>
          <span>Report Worklist</span>
        </nav>

        <header mix={[heroHeaderStyle]}>
          <div>
            <h1 mix={[heroTitleStyle]}>Survey Report Worklist</h1>
            <p mix={[heroSubtitleStyle]}>
              Track open report revisions across drafting, countersign, technical review, release, and overdue submission deadlines.
            </p>
          </div>
          <div mix={[actionGroupStyle]}>
            <a href={routes.jobs.index.href()} mix={[secondaryLinkButtonStyle]}>
              All Jobs
            </a>
          </div>
        </header>

        <section mix={[panelCardStyle]}>
          <div mix={[actionGroupStyle]}>
            {SCOPES.map((s) => (
              <a
                key={s.key}
                href={buildPageHref(routes.jobReports.worklist.href(), s.key === 'all' ? undefined : { scope: s.key }, 1, pagination?.pageSize)}
                mix={[scope === s.key ? primaryLinkButtonStyle : secondaryLinkButtonStyle]}
              >
                {s.label}
              </a>
            ))}
          </div>
        </section>

        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h2 mix={[sectionTitleStyle]}>Open Revisions</h2>
            <span mix={[countPillStyle]}>{totalRows}</span>
          </div>

          {rows.length === 0 ? (
            <p>No report revisions match this queue.</p>
          ) : (
            <table mix={[dataTableStyle]}>
              <thead>
                <tr>
                  <th>Vessel</th>
                  <th>Workflow</th>
                  <th>Rev</th>
                  <th>Status</th>
                  <th>Preparer</th>
                  <th>Reviewer</th>
                  <th>KPI / Overdue</th>
                  <th>Actions</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={r.job_report_id}>
                    <td>
                      <strong>{r.ship_name ?? '—'}</strong>
                      {r.ship_imo_number ? (
                        <div mix={[monoTextStyle]}>IMO {r.ship_imo_number}</div>
                      ) : null}
                    </td>
                    <td>{r.workflow_type_name}</td>
                    <td mix={[monoTextStyle]}>v{r.revision_no}</td>
                    <td>
                      <span mix={[badgeToneStyles.neutral]}>{r.status}</span>
                    </td>
                    <td>{r.prepared_by_name ?? '—'}</td>
                    <td>{r.reviewer_user_name ?? '—'}</td>
                    <td>
                      {r.is_overdue ? (
                        <span mix={[badgeToneStyles.danger]}>
                          Overdue ({r.days_since_attendance}d / {r.submit_deadline_days}d)
                        </span>
                      ) : r.days_since_attendance !== null ? (
                        <span>
                          {r.days_since_attendance}d
                          {r.submit_deadline_days ? ` / ${r.submit_deadline_days}d` : ''}
                        </span>
                      ) : (
                        '—'
                      )}
                    </td>
                    <td>
                      <a
                        href={routes.jobReports.detail.href({ reportId: r.job_report_id })}
                        mix={[primaryLinkButtonStyle]}
                      >
                        Open Report
                      </a>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
          {pagination ? (
            <PaginationBar
              pagination={pagination}
              basePath={routes.jobReports.worklist.href()}
              query={scope !== 'all' ? { scope } : undefined}
              itemLabel="revisions"
            />
          ) : null}
        </section>
      </div>
    </Document>
    )
  }
}
