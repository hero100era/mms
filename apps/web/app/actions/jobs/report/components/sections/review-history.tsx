import { daysBetween } from '../../../../../lib/format/date.ts'
import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  CertificateTemplateRow,
  CertificateTypeRow,
  ReportAmendmentReasonRow,
  ChecklistTemplateRow,
  ShipCertificateDataRow,
  ShipCertificateRow,
  ShipFindingCommentRow,
  ShipSurveyAuditRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'
import type { CertificateFieldDef } from '../../../../../certificates/rml-template-binder.ts'

import { routes } from '../../../../../routes.ts'
import { ChecklistItemEditor } from '../../../../public/checklist-item-editor.tsx'
import { ChecklistParticularEditor } from '../../../../public/checklist-particular-editor.tsx'
import {
  actionGroupStyle,
  badgeToneStyles,
  compactDangerButtonStyle,
  compactSecondaryButtonStyle,
  countPillStyle,
  dataTableStyle,
  emptyStateStyle,
  kpiCardStyle,
  kpiGridStyle,
  kpiLabelStyle,
  kpiValueStyle,
  monoTextStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../../../theme.ts'
import {
  railCardHeaderStyle,
  railCardHighlightStyle,
  railCardStyle,
  railCardTitleStyle,
  type WorkflowStep,
} from '../../../../components/two-column-workspace.tsx'
import type { JobReportContent, JobReportDetailPayload } from '../../types.ts'

import { metaTextStyle, hashNoteStyle, reportStatusTone } from './shared.ts'

export interface ReviewHistoryPanelProps {
  detail: JobReportDetailPayload
  currentHref: string
  snapshotHref: (revNo: number) => string
}

export function ReviewHistoryPanel(handle: Handle<ReviewHistoryPanelProps>) {
  return () => {
    let { detail, currentHref, snapshotHref } = handle.props
    let { report, revisions, reviews, events } = detail

    return (
      <>
        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h2 mix={[sectionTitleStyle]}>Revisions &amp; Snapshots</h2>
            <span mix={[countPillStyle]}>{revisions.length}</span>
          </div>
          <div mix={[tableRegionStyle]}>
            <table mix={[dataTableStyle]}>
              <thead mix={[tableHeadStyle]}>
                <tr>
                  <th mix={[tableThStyle]}>Revision</th>
                  <th mix={[tableThStyle]}>Status</th>
                  <th mix={[tableThStyle]}>Amendment Reason</th>
                  <th mix={[tableThStyle]}>Submitted</th>
                  <th mix={[tableThStyle]}>Released</th>
                  <th mix={[tableThStyle]}>View</th>
                </tr>
              </thead>
              <tbody>
                {revisions.map((rev) => (
                  <tr key={rev.id} mix={[tableTrStyle]}>
                    <td mix={[tableTdStyle, monoTextStyle]}>Rev {rev.revisionNo}</td>
                    <td mix={[tableTdStyle]}>
                      <span mix={[badgeToneStyles[reportStatusTone(rev.status)]]}>{rev.status}</span>
                    </td>
                    <td mix={[tableTdStyle]}>
                      {rev.amendmentReasonCode
                        ? `${rev.amendmentReasonCode}${rev.amendmentReasonText ? ` — ${rev.amendmentReasonText}` : ''}`
                        : 'Initial'}
                    </td>
                    <td mix={[tableTdStyle]}>{rev.submittedAt ? rev.submittedAt.slice(0, 19).replace('T', ' ') : '—'}</td>
                    <td mix={[tableTdStyle]}>{rev.releasedAt ? rev.releasedAt.slice(0, 19).replace('T', ' ') : '—'}</td>
                    <td mix={[tableTdStyle]}>
                      {rev.revisionNo === report.revisionNo ? (
                        <a href={currentHref} mix={[compactSecondaryButtonStyle]}>Current</a>
                      ) : (
                        <a href={snapshotHref(rev.revisionNo)} mix={[compactSecondaryButtonStyle]}>
                          Inspect Snapshot
                        </a>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {report.contentHash ? (
            <p mix={[hashNoteStyle]}>
              Released SHA-256 Content Hash: <code mix={[monoTextStyle]}>{report.contentHash}</code>
            </p>
          ) : null}
        </section>

        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h2 mix={[sectionTitleStyle]}>Technical Reviews</h2>
            <span mix={[countPillStyle]}>{reviews.length}</span>
          </div>
          {reviews.length === 0 ? (
            <div mix={[emptyStateStyle]}>No technical reviews recorded yet.</div>
          ) : (
            <div mix={[tableRegionStyle]}>
              <table mix={[dataTableStyle]}>
                <thead mix={[tableHeadStyle]}>
                  <tr>
                    <th mix={[tableThStyle]}>Round</th>
                    <th mix={[tableThStyle]}>Decision</th>
                    <th mix={[tableThStyle]}>Reviewer</th>
                    <th mix={[tableThStyle]}>Reason / Notes</th>
                    <th mix={[tableThStyle]}>Date</th>
                  </tr>
                </thead>
                <tbody>
                  {reviews.map((rv) => (
                    <tr key={rv.id} mix={[tableTrStyle]}>
                      <td mix={[tableTdStyle, monoTextStyle]}>#{rv.roundNo}</td>
                      <td mix={[tableTdStyle]}><span mix={[badgeToneStyles.info]}>{rv.decision}</span></td>
                      <td mix={[tableTdStyle]}>{rv.reviewerName ?? rv.reviewerUserId}</td>
                      <td mix={[tableTdStyle]}>
                        <strong>{rv.reason}</strong>
                        {rv.notes ? <div mix={[metaTextStyle]}>{rv.notes}</div> : null}
                      </td>
                      <td mix={[tableTdStyle]}>{rv.reviewedAt.slice(0, 19).replace('T', ' ')}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>

        <section mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h2 mix={[sectionTitleStyle]}>Workflow Event Timeline</h2>
            <span mix={[countPillStyle]}>{events.length}</span>
          </div>
          {events.length === 0 ? (
            <div mix={[emptyStateStyle]}>No workflow events recorded yet.</div>
          ) : (
            <div mix={[tableRegionStyle]}>
              <table mix={[dataTableStyle]}>
                <thead mix={[tableHeadStyle]}>
                  <tr>
                    <th mix={[tableThStyle]}>Time</th>
                    <th mix={[tableThStyle]}>Event</th>
                    <th mix={[tableThStyle]}>Transition</th>
                    <th mix={[tableThStyle]}>Actor</th>
                    <th mix={[tableThStyle]}>Reason / Notes</th>
                  </tr>
                </thead>
                <tbody>
                  {events.map((ev) => (
                    <tr key={ev.id} mix={[tableTrStyle]}>
                      <td mix={[tableTdStyle, monoTextStyle]}>{ev.occurredAt.slice(0, 19).replace('T', ' ')}</td>
                      <td mix={[tableTdStyle]}><strong>{ev.eventType}</strong></td>
                      <td mix={[tableTdStyle]}>{ev.fromStatus ?? '∅'} &rarr; {ev.toStatus}</td>
                      <td mix={[tableTdStyle]}>{ev.actorName ?? ev.actorId}</td>
                      <td mix={[tableTdStyle]}>
                        {ev.reason ?? '—'}
                        {ev.notes ? <div mix={[metaTextStyle]}>{ev.notes}</div> : null}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>
      </>
    )
  }
}
