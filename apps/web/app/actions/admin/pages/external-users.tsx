import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { ExternalUserMembershipRow, ExternalUserRow } from '@mms/pgrst-client'

import { AdminShell } from '../components/admin-shell.tsx'
import {
  alertBannerStyle,
  badgeToneStyles,
  compactSecondaryButtonStyle,
  countPillStyle,
  dataTableStyle,
  fieldGroupStyle,
  fieldLabelStyle,
  formGridStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  inputFieldStyle,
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

export type { ExternalUserRow }

type ExternalUsersProps = {
  role?: string
  users: ExternalUserRow[]
  pagination?: PaginationState
  memberships?: ExternalUserMembershipRow[]
  csrf: string
  error?: string
  values?: {
    email?: string
    display_name?: string
    reason?: string
  }
}

const inlineFormStyle = css({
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

function statusBadgeTone(status: string): keyof typeof badgeToneStyles {
  if (status === 'active') return 'success'
  if (status === 'invited') return 'info'
  if (status === 'suspended') return 'danger'
  return 'neutral'
}

export function ExternalUsersPage(handle: Handle<ExternalUsersProps>) {
  return () => {
    let { users, pagination, memberships = [], csrf, error, values } = handle.props
    let totalUsers = pagination?.total ?? users.length
    return (
      <AdminShell
        title="External Users | MMS"
        role={handle.props.role ?? 'int_sysadmin'}
        activeKey="external-users"
        breadcrumbs={[{ label: 'External Users' }]}
      >

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>External User Provisioning</h1>
              <p mix={heroSubtitleStyle}>
                Provision external client accounts and issue or resend invitation links.
              </p>
            </div>
          </header>

          {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Invite New External User</h2>
            </div>
            <form method="post" action={routes.admin.externalUsers.create.href()}>
              <input type="hidden" name="_csrf" value={csrf} />
              <div mix={formGridStyle}>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="ext-email" mix={fieldLabelStyle}>
                    Email
                  </label>
                  <input
                    id="ext-email"
                    type="email"
                    name="email"
                    autoComplete="email"
                    autoCorrect="off"
                    autoCapitalize="none"
                    spellCheck={false}
                    required
                    defaultValue={values?.email ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="ext-name" mix={fieldLabelStyle}>
                    Display Name
                  </label>
                  <input
                    id="ext-name"
                    type="text"
                    name="display_name"
                    required
                    defaultValue={values?.display_name ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="ext-reason" mix={fieldLabelStyle}>
                    Reason
                  </label>
                  <input
                    id="ext-reason"
                    type="text"
                    name="reason"
                    placeholder="e.g. client onboarding"
                    required
                    defaultValue={values?.reason ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
              </div>
              <button type="submit" mix={primaryLinkButtonStyle}>Provision &amp; Invite User</button>
            </form>
          </section>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>
                Existing External Users
                <span mix={countPillStyle}>{totalUsers}</span>
              </h2>
            </div>
            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th scope="col" mix={tableThStyle}>Name</th>
                    <th scope="col" mix={tableThStyle}>Email</th>
                    <th scope="col" mix={tableThStyle}>Companies</th>
                    <th scope="col" mix={tableThStyle}>Status</th>
                    <th scope="col" mix={tableThStyle}>Created</th>
                    <th scope="col" mix={tableThStyle}>Action</th>
                  </tr>
                </thead>
                <tbody>
                  {users.length === 0 ? (
                    <tr>
                      <td colSpan={6} mix={tableTdStyle}>No external users found.</td>
                    </tr>
                  ) : (
                    users.map((u) => {
                      let reinviteReasonId = `reinvite-reason-${u.id}`
                      let userMems = memberships.filter((m) => m.user_id === u.id)
                      return (
                        <tr key={u.id} mix={tableTrStyle}>
                          <td mix={tableTdStyle}>{u.display_name}</td>
                          <td mix={tableTdStyle}>{u.email}</td>
                          <td mix={tableTdStyle}>
                            {userMems.length === 0 ? (
                              <span>Unassigned</span>
                            ) : (
                              userMems.map((m) => (
                                <div key={m.membership_id}>
                                  <a href={routes.admin.organizations.detail.href({ id: m.org_id })}>
                                    {m.org_name}
                                  </a>{' '}
                                  ({m.member_role})
                                </div>
                              ))
                            )}
                          </td>
                          <td mix={tableTdStyle}>
                            <span mix={badgeToneStyles[statusBadgeTone(u.status)]}>{u.status}</span>
                          </td>
                          <td mix={tableTdStyle}>{new Date(u.created_at).toLocaleDateString()}</td>
                          <td mix={tableTdStyle}>
                            {u.status === 'invited' ? (
                              <form method="post" action={routes.admin.externalUsers.invite.href()} mix={inlineFormStyle}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="user_id" value={u.id} />
                                <label htmlFor={reinviteReasonId} mix={fieldLabelStyle}>
                                  Reason:
                                </label>
                                <input
                                  id={reinviteReasonId}
                                  type="text"
                                  name="reason"
                                  placeholder="Reason for re-inviting"
                                  required
                                  minLength={5}
                                  defaultValue="Token expired, client requested resend"
                                  mix={compactInputStyle}
                                />
                                <button type="submit" mix={compactSecondaryButtonStyle}>Re-invite</button>
                              </form>
                            ) : null}
                          </td>
                        </tr>
                      )
                    })
                  )}
                </tbody>
              </table>
            </div>
            {pagination ? (
              <PaginationBar
                pagination={pagination}
                basePath={routes.admin.externalUsers.index.href()}
                itemLabel="external users"
              />
            ) : null}
          </section>
        </AdminShell>
    )
  }
}
