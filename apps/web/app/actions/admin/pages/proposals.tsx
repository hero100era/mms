import type { Handle } from 'remix/component'
import type { PositionProposalRow } from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import {
  alertBannerStyle,
  breadcrumbNavStyle,
  dataTableStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  mutedNoteStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'

export type ProposalRow = PositionProposalRow

export type PositionProposalsProps = {
  csrf: string
  canDecide?: boolean
  error?: string
  proposals: ProposalRow[]
  jobTitles: { code: string; label_en: string }[]
  units: { id: string; code: string; name: string }[]
}

/**
 * Card H-13: the queue of positions the directory suggests and HR has not decided yet.
 * The submitted form fields are prefilled with the guess, so confirming an unmapped
 * proposal means typing a title and a unit; confirming a mapped one means only giving a
 * reason. The sync never writes a position itself.
 */
export function PositionProposalsPage(handle: Handle<PositionProposalsProps>) {
  return () => {
    let canDecide = handle.props.canDecide ?? true
    return (
      <Document title="Position proposals">
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            {canDecide ? (
              <>
                <span aria-hidden="true">/</span>
                <a href={routes.admin.positions.href()}>Positions</a>
              </>
            ) : (
              <>
                <span aria-hidden="true">/</span>
                <a href={routes.admin.assignments.href()}>Assignments</a>
              </>
            )}
            <span aria-hidden="true">/</span>
            <span aria-current="page">Position Proposals</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>Position proposals</h1>
              <p mix={heroSubtitleStyle}>
                Proposed by the directory sync from job title, department and office. Nothing
                here is a position until HR confirms it.
              </p>
            </div>
          </header>

          {handle.props.error ? <p role="alert" mix={alertBannerStyle}>{handle.props.error}</p> : null}
          <section mix={panelCardStyle}>
            {handle.props.proposals.length === 0 ? (
              <p mix={mutedNoteStyle}>No proposals waiting.</p>
            ) : (
              <div mix={tableRegionStyle}>
                <table mix={dataTableStyle}>
                  <thead mix={tableHeadStyle}>
                    <tr>
                      <th scope="col" mix={tableThStyle}>Person</th>
                      <th scope="col" mix={tableThStyle}>Directory</th>
                      <th scope="col" mix={tableThStyle}>Proposed as</th>
                      <th scope="col" mix={tableThStyle}>Source</th>
                      {canDecide ? <th scope="col" mix={tableThStyle} /> : null}
                    </tr>
                  </thead>
                  <tbody>
                    {handle.props.proposals.map((p) => (
                      <tr key={p.id} mix={tableTrStyle}>
                        <td mix={tableTdStyle}>{p.display_name}</td>
                        <td mix={tableTdStyle}>
                          {p.entra_job_title ?? 'no title'} / {p.entra_department ?? 'no department'} /
                          {' '}
                          {p.entra_office ?? 'no office'}
                        </td>
                        <td mix={tableTdStyle}>
                          {p.job_title_label ?? 'unmapped title'} at {p.unit_name ?? 'unmapped unit'}
                        </td>
                        <td mix={tableTdStyle}>{p.source}</td>
                        {canDecide ? (
                          <td mix={tableTdStyle}>
                            <form method="post" action={routes.admin.proposals.confirm.href()}>
                              <input type="hidden" name="_csrf" value={handle.props.csrf} />
                              <input type="hidden" name="id" value={p.id} />
                              <p>
                                <label>
                                  Job title{' '}
                                  <select name="job_title_code" required>
                                    {handle.props.jobTitles.map((t) => (
                                      <option key={t.code} value={t.code} selected={t.code === p.job_title_code}>
                                        {t.code}
                                      </option>
                                    ))}
                                  </select>
                                </label>
                              </p>
                              <p>
                                <label>
                                  Unit{' '}
                                  <select name="unit_id" required>
                                    {handle.props.units.map((u) => (
                                      <option key={u.id} value={u.id} selected={u.code === p.unit_code}>
                                        {u.code} {u.name}
                                      </option>
                                    ))}
                                  </select>
                                </label>
                              </p>
                              <p>
                                <label>
                                  Reason{' '}
                                  <input name="reason" required />
                                </label>
                              </p>
                              <button type="submit" mix={primaryLinkButtonStyle}>Confirm</button>
                            </form>
                            <form method="post" action={routes.admin.proposals.reject.href()}>
                              <input type="hidden" name="_csrf" value={handle.props.csrf} />
                              <input type="hidden" name="id" value={p.id} />
                              <p>
                                <label>
                                  Reason{' '}
                                  <input name="reason" required />
                                </label>
                              </p>
                              <button type="submit" mix={secondaryLinkButtonStyle}>Reject</button>
                            </form>
                          </td>
                        ) : null}
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>
        </main>
      </Document>
    )
  }
}
