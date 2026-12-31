import type { Handle } from 'remix/component'
import type {
  PositionJobTitleRow,
  PositionUnitRow,
  StaffPositionRow,
} from '@mms/pgrst-client'

import { AdminShell } from '../components/admin-shell.tsx'
import { StaffPicker, type StaffPickerOption } from '../../public/staff-picker.tsx'
import {
  alertBannerStyle,
  badgeToneStyles,
  countPillStyle,
  dataTableStyle,
  fieldGroupStyle,
  fieldLabelStyle,
  formGridStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  inputFieldStyle,
  monoTextStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'
import type { PaginationState } from '../../../lib/pagination.ts'
import { PaginationBar } from '../../components/pagination-bar.tsx'

export type PositionRow = StaffPositionRow
export type UnitOption = PositionUnitRow
export type JobTitleOption = PositionJobTitleRow

export type PositionsProps = {
  role?: string
  csrf: string
  error?: string
  positions: PositionRow[]
  pagination?: PaginationState
  selectedUser?: StaffPickerOption | null
  selectedManager?: StaffPickerOption | null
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
      <AdminShell
        title="Positions | MMS"
        role={handle.props.role ?? 'int_hr'}
        activeKey="positions"
        breadcrumbs={[{ label: 'Positions' }]}
      >

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>Staff positions</h1>
              <p mix={heroSubtitleStyle}>
                Assign organizational titles, job families, and reporting lines for internal staff.
              </p>
            </div>
          </header>

          {handle.props.error ? <p role="alert" mix={alertBannerStyle}>{handle.props.error}</p> : null}

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Assign staff position</h2>
            </div>
            <form method="post" action={routes.admin.positionSet.href()}>
              <input type="hidden" name="_csrf" value={handle.props.csrf} />
              <div mix={formGridStyle}>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="pos-user" mix={fieldLabelStyle}>
                    User
                  </label>
                  <StaffPicker
                    id="pos-user"
                    name="user_id"
                    initialSelected={handle.props.selectedUser ?? null}
                    includeInactive
                    required
                    placeholder="Search internal staff by name, email, or office…"
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="pos-title" mix={fieldLabelStyle}>
                    Job title
                  </label>
                  <select id="pos-title" name="job_title_code" required mix={inputFieldStyle}>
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
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="pos-unit" mix={fieldLabelStyle}>
                    Organizational unit
                  </label>
                  <select id="pos-unit" name="unit_id" required mix={inputFieldStyle}>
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
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="pos-family" mix={fieldLabelStyle}>
                    Family override (optional)
                  </label>
                  <input
                    id="pos-family"
                    name="family_override"
                    placeholder="mts"
                    defaultValue={handle.props.values?.family_override ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="pos-manager" mix={fieldLabelStyle}>
                    Line manager (optional)
                  </label>
                  <StaffPicker
                    id="pos-manager"
                    name="line_manager_id"
                    initialSelected={handle.props.selectedManager ?? null}
                    emptyLabel="None"
                    placeholder="Optional — search line manager…"
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="pos-reason" mix={fieldLabelStyle}>
                    Reason
                  </label>
                  <input
                    id="pos-reason"
                    name="reason"
                    required
                    minLength={5}
                    placeholder="Reason for position assignment"
                    defaultValue={handle.props.values?.reason ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
              </div>
              <button type="submit" mix={primaryLinkButtonStyle}>Set position</button>
            </form>
          </section>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                Current positions
                <span mix={countPillStyle}>{handle.props.pagination?.total ?? handle.props.positions.length}</span>
              </h2>
            </div>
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
                        <td mix={tableTdStyle}>
                          <span mix={[badgeToneStyles.neutral, monoTextStyle]}>{p.job_title_code}</span>
                        </td>
                        <td mix={tableTdStyle}>{p.job_family}</td>
                        <td mix={tableTdStyle}>{u ? `${u.code} — ${u.name}` : p.unit_id}</td>
                        <td mix={tableTdStyle}>{p.valid}</td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
            {handle.props.pagination ? (
              <PaginationBar
                pagination={handle.props.pagination}
                basePath={routes.admin.positions.href()}
                itemLabel="positions"
              />
            ) : null}
          </section>
        </AdminShell>
    )
  }
}
