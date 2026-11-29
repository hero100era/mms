import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { Document } from '../../document.tsx'
import {
  alertBannerStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  successBannerStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'
import { DEV_PERSONAS, type DevPersona } from '../../../auth/dev-personas.ts'

export type LoginProps = {
  csrf: string
  entraEnabled: boolean
  googleEnabled?: boolean
  devEnabled: boolean
  message?: string
  error?: string
}

const mainContainerStyle = css({ maxWidth: '38rem', marginInline: 'auto' })
const devBoxStyle = css({
  marginTop: '1.5rem',
  padding: '1.15rem',
  border: '1px solid var(--line)',
  borderRadius: '10px',
  backgroundColor: 'var(--panel)',
})
const devHeadingStyle = css({ margin: '0 0 0.5rem 0', fontSize: '1.1rem' })
const devDescriptionStyle = css({ margin: '0 0 1rem 0', fontSize: '0.88rem', color: 'var(--muted)' })
const devSelectStyle = css({
  padding: '0.45rem 0.65rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  maxWidth: '100%',
})
const devButtonStyle = primaryLinkButtonStyle
const devBrowseSpanStyle = css({ marginLeft: '1rem', fontSize: '0.88rem' })
const devGridStyle = css({ display: 'grid', gap: '1rem', marginTop: '1.5rem' })
const devCardStyle = css({
  border: '1px solid var(--line)',
  borderRadius: '10px',
  padding: '1rem 1.2rem',
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'center',
  gap: '1rem',
  backgroundColor: 'var(--panel)',
})
const devCardHeadingStyle = css({ margin: '0 0 0.25rem 0' })
const devCardSubStyle = css({ fontSize: '0.85rem', color: 'var(--muted)' })
const devCardScopeStyle = css({ fontSize: '0.85rem', color: 'var(--muted)', marginTop: '0.25rem' })
const devCardNotesStyle = css({ fontSize: '0.82rem', color: 'var(--muted)', fontStyle: 'italic', marginTop: '0.25rem' })
const devCardSubmitStyle = primaryLinkButtonStyle
const returnLinkStyle = css({ marginTop: '2rem' })

export function LoginPage(handle: Handle<LoginProps>) {
  return () => {
    let { csrf, entraEnabled, googleEnabled, devEnabled, message, error } = handle.props
    return (
      <Document title="Sign in">
        <main mix={pageShellStyle}>
          <div mix={mainContainerStyle}>
            <section mix={panelCardStyle}>
              <h1>MMS</h1>
              {message ? <p role="status" mix={successBannerStyle}>{message}</p> : null}
              {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}
              {entraEnabled ? (
                <p>
                  <a href={routes.auth.start.href()}>Sign in with Microsoft</a>
                </p>
              ) : (
                <p>Microsoft sign-in is not configured in this environment.</p>
              )}

              {googleEnabled ? (
                <p>
                  <a href={routes.auth.googleStart.href()}>Sign in with Google</a>
                </p>
              ) : null}

              <form method="post" action={routes.session.loginPassword.href()}>
                <input type="hidden" name="_csrf" value={csrf} />
                <h2>External account sign-in</h2>
                <p>
                  <label>
                    Email <input type="email" name="email" required />
                  </label>
                </p>
                <p>
                  <label>
                    Password <input type="password" name="password" required />
                  </label>
                </p>
                <button type="submit" mix={primaryLinkButtonStyle}>Sign in with password</button>
              </form>

              <p>
                <a href={routes.session.forgotPassword.href()}>Forgot password?</a>
              </p>
            </section>

            {devEnabled ? (
            <div mix={devBoxStyle}>
              <h2 mix={devHeadingStyle}>Development Sign-in</h2>
              <p mix={devDescriptionStyle}>
                Select an approved test persona. Dev login establishes identity only; roles and scopes are resolved through the normal server-side path.
              </p>
              <form method="post" action={routes.session.devLoginSubmit.href()}>
                <input type="hidden" name="_csrf" value={csrf} />
                <p>
                  <label>
                    Test Persona{' '}
                    <select name="personaKey" required mix={devSelectStyle}>
                      {DEV_PERSONAS.map((p) => (
                        <option key={p.key} value={p.key}>
                          {p.name} ({p.role} &mdash; {p.category})
                        </option>
                      ))}
                    </select>
                  </label>
                </p>
                <button
                  type="submit"
                  mix={devButtonStyle}
                >
                  Sign in as Persona
                </button>
                <span mix={devBrowseSpanStyle}>
                  or <a href={routes.session.devLogin.href()}>Browse all personas &rarr;</a>
                </span>
              </form>
            </div>
          ) : null}
          </div>
        </main>
      </Document>
    )
  }
}

export function NoAccessPage() {
  return () => (
    <Document title="No access assigned">
      <main mix={pageShellStyle}>
        <section mix={mainContainerStyle}>
          <div mix={panelCardStyle}>
            <h1>No access assigned</h1>
            <p>Contact HR to assign a position or role.</p>
          </div>
        </section>
      </main>
    </Document>
  )
}

export type DevLoginProps = {
  csrf: string
  personas: DevPersona[]
  returnTo?: string
  error?: string
}

export function DevLoginPage(handle: Handle<DevLoginProps>) {
  return () => {
    let { csrf, personas, returnTo, error } = handle.props
    return (
      <Document title="MMS Dev Persona Login">
        <main mix={pageShellStyle}>
          <h1>R8.6 Acceptance Test Persona Sign-In</h1>
          <p>
            Select a synthetic test persona to establish an acceptance testing session.
            All sessions use normal MMS session handling, PostgREST authorization, and PostgreSQL RLS.
          </p>
          {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

          <div mix={devGridStyle}>
            {personas.map((persona) => (
              <div
                key={persona.key}
                mix={devCardStyle}
              >
                <div>
                  <h3 mix={devCardHeadingStyle}>{persona.name} ({persona.role})</h3>
                  <div mix={devCardSubStyle}>
                    <strong>Category:</strong> {persona.category} | <strong>Email:</strong> {persona.email}
                  </div>
                  <div mix={devCardScopeStyle}>
                    <strong>Scope:</strong> {persona.scope}
                  </div>
                  {persona.notes ? (
                    <div mix={devCardNotesStyle}>
                      {persona.notes}
                    </div>
                  ) : null}
                </div>
                <form method="post" action={routes.session.devLoginSubmit.href()}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="personaKey" value={persona.key} />
                  {returnTo ? <input type="hidden" name="returnTo" value={returnTo} /> : null}
                  <button
                    type="submit"
                    mix={devCardSubmitStyle}
                  >
                    Sign In
                  </button>
                </form>
              </div>
            ))}
          </div>
          <p mix={returnLinkStyle}>
            <a href={routes.session.login.href()}>&larr; Return to regular sign-in</a>
          </p>
        </main>
      </Document>
    )
  }
}
