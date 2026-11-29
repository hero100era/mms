import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { ExternalUserRow } from '@mms/pgrst-client'

import { Document } from './document.tsx'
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
} from './theme.ts'
import { routes } from '../routes.ts'

export type { ExternalUserRow }

type ExternalUsersProps = {
  users: ExternalUserRow[]
  csrf: string
  error?: string
  values?: {
    email?: string
    display_name?: string
    reason?: string
  }
}

const inlineFormStyle = css({ display: 'inline' })

export function ExternalUsersPage(handle: Handle<ExternalUsersProps>) {
  return () => {
    let { users, csrf, error, values } = handle.props
    return (
      <Document title="External Users">
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">External Users</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <h1 mix={heroTitleStyle}>External User Provisioning</h1>
          </header>

          {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

          <section mix={panelCardStyle}>
            <h2>Invite New External User</h2>
            <form method="post" action={routes.admin.externalUsers.create.href()}>
              <input type="hidden" name="_csrf" value={csrf} />
              <p>
                <label>
                  Email <input type="email" name="email" required defaultValue={values?.email ?? ''} />
                </label>
              </p>
              <p>
                <label>
                  Display Name <input type="text" name="display_name" required defaultValue={values?.display_name ?? ''} />
                </label>
              </p>
              <p>
                <label>
                  Reason <input type="text" name="reason" placeholder="e.g. client onboarding" required defaultValue={values?.reason ?? ''} />
                </label>
              </p>
              <button type="submit" mix={primaryLinkButtonStyle}>Provision &amp; Invite User</button>
            </form>
          </section>

          <section mix={panelCardStyle}>
            <h2>Existing External Users</h2>
            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th scope="col" mix={tableThStyle}>Name</th>
                    <th scope="col" mix={tableThStyle}>Email</th>
                    <th scope="col" mix={tableThStyle}>Status</th>
                    <th scope="col" mix={tableThStyle}>Created</th>
                    <th scope="col" mix={tableThStyle}>Action</th>
                  </tr>
                </thead>
                <tbody>
                  {users.length === 0 ? (
                    <tr>
                      <td colSpan={5} mix={tableTdStyle}>No external users found.</td>
                    </tr>
                  ) : (
                    users.map((u) => (
                      <tr key={u.id} mix={tableTrStyle}>
                        <td mix={tableTdStyle}>{u.display_name}</td>
                        <td mix={tableTdStyle}>{u.email}</td>
                        <td mix={tableTdStyle}>{u.status}</td>
                        <td mix={tableTdStyle}>{new Date(u.created_at).toLocaleDateString()}</td>
                        <td mix={tableTdStyle}>
                          {u.status === 'invited' ? (
                            <form method="post" action={routes.admin.externalUsers.invite.href()} mix={inlineFormStyle}>
                              <input type="hidden" name="_csrf" value={csrf} />
                              <input type="hidden" name="user_id" value={u.id} />
                              <label>
                                Reason:{' '}
                                <input
                                  type="text"
                                  name="reason"
                                  placeholder="Reason for re-inviting"
                                  required
                                  minLength={5}
                                  defaultValue="Token expired, client requested resend"
                                />
                              </label>{' '}
                              <button type="submit">Re-invite</button>
                            </form>
                          ) : null}
                        </td>
                      </tr>
                    ))
                  )}
                </tbody>
              </table>
            </div>
          </section>
        </main>
      </Document>
    )
  }
}
