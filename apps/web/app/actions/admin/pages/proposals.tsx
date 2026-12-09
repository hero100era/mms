import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { PositionProposalRow } from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import {
  alertBannerStyle,
  breadcrumbNavStyle,
  compactDangerButtonStyle,
  compactSecondaryButtonStyle,
  countPillStyle,
  dataTableStyle,
  fieldGroupStyle,
  fieldLabelStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  mutedNoteStyle,
  pageShellStyle,
  panelCardStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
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
  staff?: { id: string; display_name: string }[]
}

/**
 * Card H-13: the queue of positions the directory suggests and HR has not decided yet.
 * The submitted form fields are prefilled with the guess, so confirming an unmapped
 * proposal means typing a title and a unit; confirming a mapped one means only giving a
 * reason. The sync never writes a position itself.
 */
const decisionStackStyle = css({ display: 'grid', gap: '0.85rem', minInlineSize: '15rem' })
const compactControlStyle = css({
  width: '100%',
  minBlockSize: '32px',
  padding: '0.3rem 0.55rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  fontFamily: 'inherit',
  fontSize: '0.86rem',
})
const compactFieldStyle = css({ display: 'flex', flexDirection: 'column', gap: '0.2rem', marginBlockEnd: '0.45rem' })

export function PositionProposalsPage(handle: Handle<PositionProposalsProps>) {
  return () => {
    let canDecide = handle.props.canDecide ?? true
    return (
      <Document title="Position proposals | MMS">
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
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                Pending proposals
                <span mix={countPillStyle}>{handle.props.proposals.length}</span>
              </h2>
            </div>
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
                      {canDecide ? <th scope="col" mix={tableThStyle}>Decision</th> : null}
                    </tr>
                  </thead>
                  <tbody>
                    {handle.props.proposals.map((p) => {
                      let titleId = `prop-title-${p.id}`
                      let unitId = `prop-unit-${p.id}`
                      let confirmReasonId = `prop-confirm-reason-${p.id}`
                      let rejectReasonId = `prop-reject-reason-${p.id}`

                      return (
                        <tr key={p.id} mix={tableTrStyle}>
                          <td mix={tableTdStyle}>{p.display_name}</td>
                          <td mix={tableTdStyle}>
                            {p.entra_job_title ?? 'no title'} / {p.entra_department ?? 'no department'} /
                            {' '}
                            {p.entra_office ?? 'no office'}
                          </td>
                          <td mix={tableTdStyle}>
                            {p.job_title_label ?? 'unmapped title'} at {p.unit_name ?? 'unmapped unit'}
                            {p.line_manager_name ? ` (Mgr: ${p.line_manager_name})` : ''}
                          </td>
                          <td mix={tableTdStyle}>
                            {p.source}
                            {p.proposal_kind === 'transfer_drift' ? ' · transfer drift' : ''}
                          </td>
                          {canDecide ? (
                            <td mix={tableTdStyle}>
                              <div mix={decisionStackStyle}>
                                <form method="post" action={routes.admin.proposals.confirm.href()}>
                                  <input type="hidden" name="_csrf" value={handle.props.csrf} />
                                  <input type="hidden" name="id" value={p.id} />
                                  <div mix={compactFieldStyle}>
                                    <label htmlFor={titleId} mix={fieldLabelStyle}>Job title</label>
                                    <select id={titleId} name="job_title_code" required mix={compactControlStyle}>
                                      {handle.props.jobTitles.map((t) => (
                                        <option key={t.code} value={t.code} selected={t.code === p.job_title_code}>
                                          {t.code}
                                        </option>
                                      ))}
                                    </select>
                                  </div>
                                  <div mix={compactFieldStyle}>
                                    <label htmlFor={unitId} mix={fieldLabelStyle}>Unit</label>
                                    <select id={unitId} name="unit_id" required mix={compactControlStyle}>
                                      {handle.props.units.map((u) => (
                                        <option key={u.id} value={u.id} selected={u.code === p.unit_code}>
                                          {u.code} {u.name}
                                        </option>
                                      ))}
                                    </select>
                                  </div>
                                  {handle.props.staff && handle.props.staff.length > 0 ? (
                                    <div mix={compactFieldStyle}>
                                      <label htmlFor={`prop-mgr-${p.id}`} mix={fieldLabelStyle}>Line manager</label>
                                      <select id={`prop-mgr-${p.id}`} name="line_manager_id" mix={compactControlStyle}>
                                        <option value="">— None —</option>
                                        {handle.props.staff
                                          .filter((s) => s.id !== p.user_id)
                                          .map((s) => (
                                            <option key={s.id} value={s.id} selected={s.id === p.line_manager_id}>
                                              {s.display_name}
                                            </option>
                                          ))}
                                      </select>
                                    </div>
                                  ) : null}
                                  <div mix={fieldGroupStyle}>
                                    <label htmlFor={confirmReasonId} mix={fieldLabelStyle}>Reason</label>
                                    <input id={confirmReasonId} name="reason" required mix={compactControlStyle} />
                                  </div>
                                  <button type="submit" mix={compactSecondaryButtonStyle}>Confirm</button>
                                </form>
                                <form method="post" action={routes.admin.proposals.reject.href()}>
                                  <input type="hidden" name="_csrf" value={handle.props.csrf} />
                                  <input type="hidden" name="id" value={p.id} />
                                  <div mix={compactFieldStyle}>
                                    <label htmlFor={rejectReasonId} mix={fieldLabelStyle}>Rejection reason</label>
                                    <input id={rejectReasonId} name="reason" required mix={compactControlStyle} />
                                  </div>
                                  <button type="submit" mix={compactDangerButtonStyle}>Reject</button>
                                </form>
                              </div>
                            </td>
                          ) : null}
                        </tr>
                      )
                    })}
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
