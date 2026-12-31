import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { StaffAssignmentRow } from '@mms/pgrst-client'

import { AdminShell } from '../components/admin-shell.tsx'
import { StaffPicker, type StaffPickerOption } from '../../public/staff-picker.tsx'
import {
  alertBannerStyle,
  badgeToneStyles,
  compactDangerButtonStyle,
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
import type { UnitOption } from './positions.tsx'

export type AssignmentRow = StaffAssignmentRow

export type AssignmentsProps = {
  role?: string
  csrf: string
  error?: string
  assignments: AssignmentRow[]
  pagination?: PaginationState
  selectedUser?: StaffPickerOption | null
  grantableRoles?: { role_name: string; description: string }[]
  units?: UnitOption[]
  values?: {
    user_id?: string
    db_role?: string
    scope_type?: string
    scope_unit_id?: string
    reason?: string
  }
}

const inlineRevokeFormStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.5rem',
})
const compactInputStyle = css({
  minBlockSize: '32px',
  padding: '0.3rem 0.6rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  fontFamily: 'inherit',
  fontSize: '0.86rem',
})

export function AssignmentsPage(handle: Handle<AssignmentsProps>) {
  return () => {
    let units = handle.props.units ?? []
    let unitMap = new Map(units.map((u) => [u.id, u]))

    return (
      <AdminShell
        title="Assignments | MMS"
        role={handle.props.role ?? 'int_sysadmin'}
        activeKey="assignments"
        breadcrumbs={[{ label: 'Assignments' }]}
      >

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>Role assignments</h1>
              <p mix={heroSubtitleStyle}>
                Grant and revoke capability roles with global or organizational unit scope.
              </p>
            </div>
          </header>

          {handle.props.error ? <p role="alert" mix={alertBannerStyle}>{handle.props.error}</p> : null}

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Grant capability role</h2>
            </div>
            <form method="post" action={routes.admin.assignmentGrant.href()}>
              <input type="hidden" name="_csrf" value={handle.props.csrf} />
              <div mix={formGridStyle}>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="assign-user" mix={fieldLabelStyle}>
                    User
                  </label>
                  <StaffPicker
                    id="assign-user"
                    name="user_id"
                    initialSelected={handle.props.selectedUser ?? null}
                    includeInactive
                    required
                    placeholder="Search internal staff by name, email, or office…"
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="assign-role" mix={fieldLabelStyle}>
                    Role
                  </label>
                  <select id="assign-role" name="db_role" required mix={inputFieldStyle}>
                    {(handle.props.grantableRoles ?? []).map((r) => (
                      <option key={r.role_name} value={r.role_name} selected={handle.props.values?.db_role === r.role_name}>
                        {r.role_name} — {r.description}
                      </option>
                    ))}
                  </select>
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="assign-scope-type" mix={fieldLabelStyle}>
                    Scope type
                  </label>
                  <select id="assign-scope-type" name="scope_type" required mix={inputFieldStyle}>
                    <option value="global" selected={handle.props.values?.scope_type === 'global'}>global</option>
                    <option value="unit" selected={handle.props.values?.scope_type === 'unit'}>unit</option>
                  </select>
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="assign-scope-unit" mix={fieldLabelStyle}>
                    Scope unit (required for unit scope)
                  </label>
                  <select id="assign-scope-unit" name="scope_unit_id" mix={inputFieldStyle}>
                    <option value="">(None / Global scope)</option>
                    {units.map((u) => (
                      <option
                        key={u.id}
                        value={u.id}
                        selected={handle.props.values?.scope_unit_id === u.id}
                      >
                        {u.code} — {u.name} ({u.unit_type})
                      </option>
                    ))}
                  </select>
                </div>
              </div>
              <div mix={fieldGroupStyle}>
                <label htmlFor="assign-reason" mix={fieldLabelStyle}>
                  Reason
                </label>
                <input
                  id="assign-reason"
                  name="reason"
                  required
                  minLength={5}
                  placeholder="Reason for granting role"
                  defaultValue={handle.props.values?.reason ?? ''}
                  mix={inputFieldStyle}
                />
              </div>
              <button type="submit" mix={primaryLinkButtonStyle}>Grant</button>
            </form>
          </section>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                Assignments
                <span mix={countPillStyle}>{handle.props.pagination?.total ?? handle.props.assignments.length}</span>
              </h2>
            </div>
            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th scope="col" mix={tableThStyle}>Person</th>
                    <th scope="col" mix={tableThStyle}>Role</th>
                    <th scope="col" mix={tableThStyle}>Scope</th>
                    <th scope="col" mix={tableThStyle}>Source</th>
                    <th scope="col" mix={tableThStyle}>Revoked</th>
                    <th scope="col" mix={tableThStyle}>Action</th>
                  </tr>
                </thead>
                <tbody>
                  {handle.props.assignments.map((a) => {
                    let u = a.scope_unit_id ? unitMap.get(a.scope_unit_id) : null
                    let scopeLabel =
                      a.scope_type === 'unit'
                        ? `unit: ${u ? `${u.code} (${u.name})` : a.scope_unit_id}`
                        : 'global'
                    let revokeInputId = `revoke-reason-${a.id}`

                    return (
                      <tr key={a.id} mix={tableTrStyle}>
                        <td mix={tableTdStyle}>{a.display_name}</td>
                        <td mix={tableTdStyle}>
                          <span mix={[badgeToneStyles.info, monoTextStyle]}>{a.db_role}</span>
                        </td>
                        <td mix={tableTdStyle}>{scopeLabel}</td>
                        <td mix={tableTdStyle}>{a.source}</td>
                        <td mix={tableTdStyle}>{a.revoked_at ?? ''}</td>
                        <td mix={tableTdStyle}>
                          {a.revoked_at ? null : (
                            <form method="post" action={routes.admin.assignmentRevoke.href()} mix={inlineRevokeFormStyle}>
                              <input type="hidden" name="_csrf" value={handle.props.csrf} />
                              <input type="hidden" name="id" value={a.id} />
                              <label htmlFor={revokeInputId} mix={fieldLabelStyle}>
                                Revocation reason:
                              </label>
                              <input
                                id={revokeInputId}
                                type="text"
                                name="reason"
                                placeholder="Reason for revoking role"
                                required
                                minLength={5}
                                mix={compactInputStyle}
                              />
                              <button type="submit" mix={compactDangerButtonStyle}>Revoke</button>
                            </form>
                          )}
                        </td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
            {handle.props.pagination ? (
              <PaginationBar
                pagination={handle.props.pagination}
                basePath={routes.admin.assignments.href()}
                itemLabel="assignments"
              />
            ) : null}
          </section>
        </AdminShell>
    )
  }
}
