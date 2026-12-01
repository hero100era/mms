import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { Document } from '../../document.tsx'
import {
  actionGroupStyle,
  alertBannerStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  compactDangerButtonStyle,
  countPillStyle,
  fieldGroupStyle,
  fieldLabelStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  inputFieldStyle,
  monoTextStyle,
  mutedNoteStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  successBannerStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'
import type { UserSession } from '../../../auth/service.ts'

export type ChooseRoleProps = { csrf: string; roles: string[]; current: string }

const narrowSectionStyle = css({ maxWidth: '48rem', marginInline: 'auto' })
const sessionListStyle = css({ listStyle: 'none', padding: 0, margin: 0 })
const sessionCardCurrentStyle = css({
  marginBlockEnd: '0.85rem',
  padding: '0.95rem 1.1rem',
  border: '1px solid var(--accent)',
  borderRadius: '8px',
  backgroundColor: 'var(--accent-soft)',
})
const sessionCardOtherStyle = css({
  marginBlockEnd: '0.85rem',
  padding: '0.95rem 1.1rem',
  border: '1px solid var(--line)',
  borderRadius: '8px',
  backgroundColor: 'var(--panel-subtle)',
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: '0.75rem',
})
const sessionHeaderLineStyle = css({ display: 'flex', alignItems: 'center', flexWrap: 'wrap', gap: '0.5rem' })
const currentBadgeStyle = badgeToneStyles.success
const sessionMetaStyle = css({ fontSize: '0.85rem', color: 'var(--muted)', marginBlockStart: '0.25rem' })
const sessionSubMetaStyle = css({ fontSize: '0.8rem', color: 'var(--muted)', marginBlockStart: '0.2rem' })
const marginTop1RemStyle = css({ marginBlockStart: '1rem' })
const identityListStyle = css({ listStyle: 'none', padding: 0, margin: 0, display: 'grid', gap: '0.65rem' })
const identityItemStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: '0.75rem',
  padding: '0.75rem 1rem',
  border: '1px solid var(--line)',
  borderRadius: '8px',
  backgroundColor: 'var(--panel-subtle)',
})
const profileListStyle = css({
  margin: 0,
  display: 'grid',
  gap: '0.5rem',
})
const profileRowStyle = css({ margin: 0 })

export function ChooseRolePage(handle: Handle<ChooseRoleProps>) {
  return () => {
    let { csrf, roles, current } = handle.props
    return (
      <Document title="Choose a role | MMS">
        <main mix={pageShellStyle}>
          <div mix={narrowSectionStyle}>
            <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
              <a href={routes.session.home.href()}>Home</a>
              <span aria-hidden="true">/</span>
              <span aria-current="page">Choose role</span>
            </nav>

            <header mix={heroHeaderStyle}>
              <div>
                <h1 mix={heroTitleStyle}>Choose a role</h1>
                <p mix={heroSubtitleStyle}>Select the capability role to use for this session.</p>
              </div>
            </header>

            <section mix={panelCardStyle}>
              <form method="post" action={routes.session.sessionRole.href()}>
                <input type="hidden" name="_csrf" value={csrf} />
                <div mix={fieldGroupStyle}>
                  <label htmlFor="session-role-select" mix={fieldLabelStyle}>
                    Capability role
                  </label>
                  <select id="session-role-select" name="role" defaultValue={current} mix={inputFieldStyle}>
                    {roles.map((role) => (
                      <option key={role} value={role}>{role}</option>
                    ))}
                  </select>
                </div>
                <button type="submit" mix={primaryLinkButtonStyle}>Continue</button>
              </form>
            </section>
          </div>
        </main>
      </Document>
    )
  }
}

export type ProfileIdentity = {
  id: string
  provider: string
  issuer: string
  email_at_link: string | null
  linked_at: string
}

export type ProfileProps = {
  userId: string
  role: string
  roles: string[]
  csrf: string
  kind?: string
  identities?: ProfileIdentity[]
  sessions?: UserSession[]
  message?: string
  error?: string
}

export function ProfilePage(handle: Handle<ProfileProps>) {
  return () => {
    let { userId, role, roles, csrf, kind, identities, sessions, message, error } = handle.props
    return (
      <Document title="Profile | MMS">
        <main mix={pageShellStyle}>
          <div mix={narrowSectionStyle}>
            <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
              <a href={routes.session.home.href()}>Home</a>
              <span aria-hidden="true">/</span>
              <span aria-current="page">Profile</span>
            </nav>

            <header mix={heroHeaderStyle}>
              <div>
                <h1 mix={heroTitleStyle}>Profile</h1>
                <p mix={heroSubtitleStyle}>Account identity, active sessions, and linked sign-in methods.</p>
              </div>
              <form method="post" action={routes.session.logout.href()}>
                <input type="hidden" name="_csrf" value={csrf} />
                <button type="submit" mix={secondaryLinkButtonStyle}>Sign out</button>
              </form>
            </header>

            {message ? <p role="status" mix={successBannerStyle}>{message}</p> : null}
            {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>Identity &amp; Role</h2>
                <span mix={badgeToneStyles.info}>{role}</span>
              </div>
              <div mix={profileListStyle}>
                <p mix={profileRowStyle}>
                  <strong>User:</strong> <span mix={monoTextStyle}>{userId}</span>
                </p>
                <p mix={profileRowStyle}>
                  <strong>Active role:</strong> {role}
                </p>
                <p mix={profileRowStyle}>
                  <strong>Assignable roles:</strong> {roles.join(', ') || 'none'}
                </p>
              </div>
            </section>

            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>
                  Active sessions
                  {sessions ? <span mix={countPillStyle}>{sessions.length}</span> : null}
                </h2>
              </div>
              {sessions && sessions.length > 0 ? (
                <ul mix={sessionListStyle}>
                  {sessions.map((s) => (
                    <li
                      key={s.id}
                      mix={s.is_current ? sessionCardCurrentStyle : sessionCardOtherStyle}
                    >
                      <div>
                        <div mix={sessionHeaderLineStyle}>
                          <strong>Role:</strong> {s.active_role} &middot; <strong>Method:</strong> {s.auth_method}
                          {s.is_current ? <span mix={currentBadgeStyle}>Current</span> : null}
                        </div>
                        <div mix={sessionMetaStyle}>
                          IP: {s.client_ip ?? 'unknown'} &middot; UA: {s.user_agent ?? 'unknown'}
                        </div>
                        <div mix={sessionSubMetaStyle}>
                          Last seen: {new Date(s.last_seen_at).toLocaleString()}
                        </div>
                      </div>
                      {!s.is_current ? (
                        <form method="post" action={routes.session.profileSessionRevoke.href()}>
                          <input type="hidden" name="_csrf" value={csrf} />
                          <input type="hidden" name="sessionId" value={s.id} />
                          <button type="submit" mix={compactDangerButtonStyle}>Revoke session</button>
                        </form>
                      ) : null}
                    </li>
                  ))}
                </ul>
              ) : (
                <p mix={mutedNoteStyle}>No active sessions found.</p>
              )}

              {sessions && sessions.length > 1 ? (
                <form method="post" action={routes.session.profileSessionRevokeAll.href()} mix={marginTop1RemStyle}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <button type="submit" mix={secondaryLinkButtonStyle}>Revoke all other sessions</button>
                </form>
              ) : null}
            </section>

            {kind === 'external' ? (
              <section mix={panelCardStyle}>
                <div mix={sectionHeaderRowStyle}>
                  <h2 mix={sectionTitleStyle}>Linked sign-in methods</h2>
                </div>
                {identities && identities.length > 0 ? (
                  <ul mix={identityListStyle}>
                    {identities.map((id) => (
                      <li key={id.id} mix={identityItemStyle}>
                        <span>
                          <strong>{id.provider}</strong> ({id.email_at_link ?? id.issuer})
                        </span>
                        <form method="post" action={routes.identity.unlink.href()}>
                          <input type="hidden" name="_csrf" value={csrf} />
                          <input type="hidden" name="identityId" value={id.id} />
                          <button type="submit" mix={compactDangerButtonStyle}>Unlink</button>
                        </form>
                      </li>
                    ))}
                  </ul>
                ) : (
                  <p mix={mutedNoteStyle}>No linked external accounts.</p>
                )}

                <div mix={[actionGroupStyle, marginTop1RemStyle]}>
                  <form method="post" action={routes.identity.link.href({ provider: 'microsoft' })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <button type="submit" mix={secondaryLinkButtonStyle}>Link Microsoft account</button>
                  </form>
                  <form method="post" action={routes.identity.link.href({ provider: 'google' })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <button type="submit" mix={secondaryLinkButtonStyle}>Link Google account</button>
                  </form>
                </div>
              </section>
            ) : null}
          </div>
        </main>
      </Document>
    )
  }
}
