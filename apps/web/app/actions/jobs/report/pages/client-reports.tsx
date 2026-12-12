import type { Handle } from 'remix/component'
import type { ClientJobReportRow } from '@mms/pgrst-client'

import { Document } from '../../../document.tsx'
import { routes } from '../../../../routes.ts'
import {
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
  sectionHeaderRowStyle,
  sectionTitleStyle,
} from '../../../theme.ts'

export interface ClientReportsPageProps {
  reports: ClientJobReportRow[]
}

export function ClientReportsPage(handle: Handle<ClientReportsPageProps>) {
  return () => {
    let { reports } = handle.props
    return (
    <Document title="Released Survey Reports · Client Portal · MMS">
      <div mix={[pageShellStyle]}>
        <nav mix={[breadcrumbNavStyle]}>
          <a href={routes.session.home.href()}>Home</a>
          <span>/</span>
          <span>Released Survey Reports</span>
        </nav>

        <header mix={[heroHeaderStyle]}>
          <div>
            <h1 mix={[heroTitleStyle]}>Released Survey Reports</h1>
            <p mix={[heroSubtitleStyle]}>
              Official released survey and audit reports for vessels registered to your organization. Only officially released revisions and non-private findings are displayed.
            </p>
          </div>
        </header>

        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h2 mix={[sectionTitleStyle]}>Official Released Reports</h2>
            <span mix={[countPillStyle]}>{reports.length}</span>
          </div>

          {reports.length === 0 ? (
            <p>No released survey reports are currently available.</p>
          ) : (
            <table mix={[dataTableStyle]}>
              <thead>
                <tr>
                  <th>Vessel</th>
                  <th>Stream / Workflow</th>
                  <th>Rev</th>
                  <th>Released At</th>
                  <th>Survey Lines</th>
                  <th>Findings</th>
                  <th>Certificates</th>
                </tr>
              </thead>
              <tbody>
                {reports.map((rep) => (
                  <tr key={rep.report_id}>
                    <td>
                      <strong>{rep.ship_name ?? '—'}</strong>
                      {rep.ship_imo_number ? (
                        <div mix={[monoTextStyle]}>IMO {rep.ship_imo_number}</div>
                      ) : null}
                    </td>
                    <td>
                      <div>{rep.job_type}</div>
                      <div mix={[monoTextStyle]}>{rep.workflow_type_code}</div>
                    </td>
                    <td mix={[monoTextStyle]}>v{rep.revision_no}</td>
                    <td>{new Date(rep.released_at).toISOString().slice(0, 16).replace('T', ' ')} UTC</td>
                    <td>
                      <span mix={[badgeToneStyles.neutral]}>{rep.survey_lines.length}</span>
                    </td>
                    <td>
                      <span mix={[rep.public_findings.length > 0 ? badgeToneStyles.warn : badgeToneStyles.success]}>
                        {rep.public_findings.length}
                      </span>
                      {rep.public_findings.length > 0 ? (
                        <div>
                          {rep.public_findings
                            .map((f) => (typeof f.subject === 'string' ? f.subject : null))
                            .filter(Boolean)
                            .join('; ')}
                        </div>
                      ) : null}
                    </td>
                    <td>
                      <span mix={[badgeToneStyles.neutral]}>{rep.certificate_lines.length}</span>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </section>
      </div>
    </Document>
    )
  }
}
