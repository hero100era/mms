import type { Handle } from 'remix/component'
import type {
  PositionJobTitleRow,
  PositionUnitRow,
  StaffDirectoryRow,
  StaffPositionRow,
} from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import {
  alertBannerStyle,
  breadcrumbNavStyle,
  dataTableStyle,
  heroHeaderStyle,
  heroTitleStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'

export type PositionRow = StaffPositionRow
export type UserRow = StaffDirectoryRow
export type UnitOption = PositionUnitRow
export type JobTitleOption = PositionJobTitleRow

export type PositionsProps = {
  csrf: string
  error?: string
  positions: PositionRow[]
  users: UserRow[]
  units?: UnitOption[]
  jobTitles?: JobTitleOption[]
  values?: {
    user_id?: string
    job_title_code?: string
    unit_id?: string
    family_override?: string
    line_manager_id?: string
    reason?: string
  }
}

export function PositionsPage(handle: Handle<PositionsProps>) {
  return () => {
    let units = handle.props.units ?? []
    let jobTitles = handle.props.jobTitles ?? []
    let unitMap = new Map(units.map((u) => [u.id, u]))

    return (
      <Document title="Positions">
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.admin.proposals.index.href()}>Proposals</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">Positions</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <h1 mix={heroTitleStyle}>Staff positions</h1>
          </header>

          {handle.props.error ? <p role="alert" mix={alertBannerStyle}>{handle.props.error}</p> : null}
          <section mix={panelCardStyle}>
          <form method="post" action={routes.admin.positionSet.href()}>
            <input type="hidden" name="_csrf" value={handle.props.csrf} />
            <p>
              <label>
                User
                <select name="user_id" required>
                  {handle.props.users.map((u) => (
                    <option key={u.id} value={u.id} selected={handle.props.values?.user_id === u.id}>
                      {u.display_name} ({u.status})
                    </option>
                  ))}
                </select>
              </label>
            </p>
            <p>
              <label>
                Job title
                <select name="job_title_code" required>
                  <option value="">Select job title...</option>
                  {jobTitles.map((t) => (
                    <option
                      key={t.code}
                      value={t.code}
                      selected={handle.props.values?.job_title_code === t.code}
                    >
                      {t.label_en ?? t.code} ({t.code}, {t.job_family}, grade {t.grade})
                    </option>
                  ))}
                </select>
              </label>
            </p>
            <p>
              <label>
                Organizational unit
                <select name="unit_id" required>
                  <option value="">Select organizational unit...</option>
                  {units.map((u) => (
                    <option
                      key={u.id}
                      value={u.id}
                      selected={handle.props.values?.unit_id === u.id}
                    >
                      {u.code} — {u.name} ({u.unit_type})
                    </option>
                  ))}
                </select>
              </label>
            </p>
            <p>
              <label>
                Family override (optional)
                <input name="family_override" placeholder="mts" defaultValue={handle.props.values?.family_override ?? ''} />
              </label>
            </p>
            <p>
              <label>
                Line manager (optional)
                <select name="line_manager_id">
                  <option value="">None</option>
                  {handle.props.users.map((u) => (
                    <option key={u.id} value={u.id} selected={handle.props.values?.line_manager_id === u.id}>
                      {u.display_name} ({u.status})
                    </option>
                  ))}
                </select>
              </label>
            </p>
            <p>
              <label>
                Reason
                <input name="reason" required minLength={5} placeholder="Reason for position assignment" defaultValue={handle.props.values?.reason ?? ''} />
              </label>
            </p>
            <button type="submit" mix={primaryLinkButtonStyle}>Set position</button>
          </form>
          </section>
          <section mix={panelCardStyle}>
            <h2>Current positions</h2>
            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th scope="col" mix={tableThStyle}>Person</th>
                    <th scope="col" mix={tableThStyle}>Title</th>
                    <th scope="col" mix={tableThStyle}>Family</th>
                    <th scope="col" mix={tableThStyle}>Unit</th>
                    <th scope="col" mix={tableThStyle}>Valid</th>
                  </tr>
                </thead>
                <tbody>
                  {handle.props.positions.map((p) => {
                    let u = unitMap.get(p.unit_id)
                    return (
                      <tr key={p.id} mix={tableTrStyle}>
                        <td mix={tableTdStyle}>{p.display_name}</td>
                        <td mix={tableTdStyle}>{p.job_title_code}</td>
                        <td mix={tableTdStyle}>{p.job_family}</td>
                        <td mix={tableTdStyle}>{u ? `${u.code} — ${u.name}` : p.unit_id}</td>
                        <td mix={tableTdStyle}>{p.valid}</td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          </section>
        </main>
      </Document>
    )
  }
}
