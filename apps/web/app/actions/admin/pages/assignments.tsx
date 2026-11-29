import type { Handle } from 'remix/component'
import type { StaffAssignmentRow } from '@mms/pgrst-client'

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
import type { UnitOption, UserRow } from './positions.tsx'

export type AssignmentRow = StaffAssignmentRow

export type AssignmentsProps = {
  csrf: string
  error?: string
  assignments: AssignmentRow[]
  users: UserRow[]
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

export function AssignmentsPage(handle: Handle<AssignmentsProps>) {
  return () => {
    let units = handle.props.units ?? []
    let unitMap = new Map(units.map((u) => [u.id, u]))

    return (
      <Document title="Assignments">
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.admin.proposals.index.href()}>Proposals</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">Role Assignments</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <h1 mix={heroTitleStyle}>Role assignments</h1>
          </header>

          {handle.props.error ? <p role="alert" mix={alertBannerStyle}>{handle.props.error}</p> : null}
          <section mix={panelCardStyle}>
          <form method="post" action={routes.admin.assignmentGrant.href()}>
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
                Role
                <select name="db_role" required>
                  {(handle.props.grantableRoles ?? []).map((r) => (
                    <option key={r.role_name} value={r.role_name} selected={handle.props.values?.db_role === r.role_name}>
                      {r.role_name} — {r.description}
                    </option>
                  ))}
                </select>
              </label>
            </p>
            <p>
              <label>
                Scope type
                <select name="scope_type" required>
                  <option value="global" selected={handle.props.values?.scope_type === 'global'}>global</option>
                  <option value="unit" selected={handle.props.values?.scope_type === 'unit'}>unit</option>
                </select>
              </label>
            </p>
            <p>
              <label>
                Scope unit (required for unit scope)
                <select name="scope_unit_id">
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
              </label>
            </p>
            <p>
              <label>
                Reason
                <input name="reason" required minLength={5} placeholder="Reason for granting role" defaultValue={handle.props.values?.reason ?? ''} />
              </label>
            </p>
            <button type="submit" mix={primaryLinkButtonStyle}>Grant</button>
          </form>
          </section>
          <section mix={panelCardStyle}>
            <h2>Assignments</h2>
            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th scope="col" mix={tableThStyle}>Person</th>
                    <th scope="col" mix={tableThStyle}>Role</th>
                    <th scope="col" mix={tableThStyle}>Scope</th>
                    <th scope="col" mix={tableThStyle}>Source</th>
                    <th scope="col" mix={tableThStyle}>Revoked</th>
                    <th scope="col" mix={tableThStyle} />
                  </tr>
                </thead>
                <tbody>
                  {handle.props.assignments.map((a) => {
                    let u = a.scope_unit_id ? unitMap.get(a.scope_unit_id) : null
                    let scopeLabel =
                      a.scope_type === 'unit'
                        ? `unit: ${u ? `${u.code} (${u.name})` : a.scope_unit_id}`
                        : 'global'

                    return (
                      <tr key={a.id} mix={tableTrStyle}>
                        <td mix={tableTdStyle}>{a.display_name}</td>
                        <td mix={tableTdStyle}>{a.db_role}</td>
                        <td mix={tableTdStyle}>{scopeLabel}</td>
                        <td mix={tableTdStyle}>{a.source}</td>
                        <td mix={tableTdStyle}>{a.revoked_at ?? ''}</td>
                        <td mix={tableTdStyle}>
                          {a.revoked_at ? null : (
                            <form method="post" action={routes.admin.assignmentRevoke.href()}>
                              <input type="hidden" name="_csrf" value={handle.props.csrf} />
                              <input type="hidden" name="id" value={a.id} />
                              <label>
                                Revocation reason:{' '}
                                <input
                                  type="text"
                                  name="reason"
                                  placeholder="Reason for revoking role"
                                  required
                                  minLength={5}
                                />
                              </label>{' '}
                              <button type="submit">Revoke</button>
                            </form>
                          )}
                        </td>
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
