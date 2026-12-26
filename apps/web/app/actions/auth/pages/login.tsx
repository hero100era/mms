import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { Document } from '../../document.tsx'
import {
  actionGroupStyle,
  alertBannerStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  countPillStyle,
  fieldGroupStyle,
  fieldLabelStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  hintTextStyle,
  inputFieldStyle,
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
import { DEV_PERSONAS, type DevPersona } from '../../../auth/dev-personas.ts'

export type LoginProps = {
  csrf: string
  entraEnabled: boolean
  googleEnabled?: boolean
  devEnabled: boolean
  message?: string
  error?: string
}

const narrowContainerStyle = css({ maxWidth: '42rem', marginInline: 'auto' })
const sectionDividerStyle = css({
  marginBlockStart: '1.5rem',
  paddingBlockStart: '1.25rem',
  borderTop: '1px solid var(--line)',
})
const subHeadingStyle = css({ margin: '0 0 0.75rem', fontSize: '1.05rem', color: 'var(--ink)' })
const oauthRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.65rem',
  marginBlockEnd: '0.5rem',
})
const devGridStyle = css({
  display: 'grid',
  gap: '0.85rem',
})
const devCardStyle = css({
  border: '1px solid var(--line)',
  borderRadius: '10px',
  padding: '1rem 1.25rem',
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'center',
  gap: '1rem',
  backgroundColor: 'var(--panel-subtle)',
  transition: 'border-color 140ms ease, background-color 140ms ease, box-shadow 140ms ease',
  '&:hover': {
    borderColor: 'var(--accent)',
    backgroundColor: 'var(--panel)',
    boxShadow: 'var(--shadow-sm)',
  },
  '@media (max-width: 640px)': {
    flexDirection: 'column',
    alignItems: 'stretch',
  },
})
const devCardInfoStyle = css({ display: 'flex', flexDirection: 'column', gap: '0.3rem', minWidth: 0 })
const devCardHeaderStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.5rem',
})
const devCardHeadingStyle = css({ margin: 0, fontSize: '1.02rem' })
const devCardMetaStyle = css({ fontSize: '0.86rem', color: 'var(--muted)', wordBreak: 'break-word' })
const devCardNotesStyle = css({ fontSize: '0.83rem', color: 'var(--muted)', fontStyle: 'italic' })
const footerActionStyle = css({ marginBlockStart: '1.25rem' })

export function LoginPage(handle: Handle<LoginProps>) {
  return () => {
    let { csrf, entraEnabled, googleEnabled, devEnabled, message, error } = handle.props
    return (
      <Document title="Sign in | MMS">
        <main mix={pageShellStyle}>
          <div mix={narrowContainerStyle}>
            <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
              <a href={routes.session.home.href()}>Home</a>
              <span aria-hidden="true">/</span>
              <span aria-current="page">Sign in</span>
            </nav>

            <header mix={heroHeaderStyle}>
              <div>
                <h1 mix={heroTitleStyle}>MMS Sign In</h1>
                <p mix={heroSubtitleStyle}>
                  Authenticate with your organisation identity provider or external credentials.
                </p>
              </div>
            </header>

            {message ? <p role="status" mix={successBannerStyle}>{message}</p> : null}
            {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

            <section mix={panelCardStyle}>
              <h2 mix={subHeadingStyle}>Single Sign-On</h2>
              {entraEnabled || googleEnabled ? (
                <div mix={oauthRowStyle}>
                  {entraEnabled ? (
                    <a href={routes.auth.start.href()} mix={primaryLinkButtonStyle}>
                      Sign in with Microsoft
                    </a>
                  ) : null}
                  {googleEnabled ? (
                    <a href={routes.auth.googleStart.href()} mix={secondaryLinkButtonStyle}>
                      Sign in with Google
                    </a>
                  ) : null}
                </div>
              ) : (
                <p mix={mutedNoteStyle}>Microsoft sign-in is not configured in this environment.</p>
              )}

              <div mix={sectionDividerStyle}>
                <h2 mix={subHeadingStyle}>External account sign-in</h2>
                <form method="post" action={routes.session.loginPassword.href()}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <div mix={fieldGroupStyle}>
                    <label htmlFor="login-email" mix={fieldLabelStyle}>
                      Email
                    </label>
                    <input
                      id="login-email"
                      type="email"
                      name="email"
                      autoComplete="username"
                      autoCorrect="off"
                      autoCapitalize="none"
                      spellCheck={false}
                      required
                      mix={inputFieldStyle}
                    />
                  </div>
                  <div mix={fieldGroupStyle}>
                    <label htmlFor="login-password" mix={fieldLabelStyle}>
                      Password
                    </label>
                    <input
                      id="login-password"
                      type="password"
                      name="password"
                      autoComplete="current-password"
                      required
                      mix={inputFieldStyle}
                    />
                  </div>
                  <div mix={actionGroupStyle}>
                    <button type="submit" mix={primaryLinkButtonStyle}>
                      Sign in with password
                    </button>
                    <a href={routes.session.forgotPassword.href()} mix={secondaryLinkButtonStyle}>
                      Forgot password?
                    </a>
                  </div>
                </form>
              </div>
            </section>

            {devEnabled ? (
              <section aria-labelledby="dev-signin-heading" mix={panelCardStyle}>
                <div mix={sectionHeaderRowStyle}>
                  <h2 id="dev-signin-heading" mix={sectionTitleStyle}>
                    Development Sign-in
                  </h2>
                  <span mix={badgeToneStyles.info}>Acceptance / Dev</span>
                </div>
                <p mix={hintTextStyle}>
                  Select an approved test persona. Dev login establishes identity only; roles and scopes are resolved through the normal server-side path.
                </p>
                <form method="post" action={routes.session.devLoginSubmit.href()} mix={footerActionStyle}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <div mix={fieldGroupStyle}>
                    <label htmlFor="dev-persona-select" mix={fieldLabelStyle}>
                      Test Persona
                    </label>
                    <select id="dev-persona-select" name="personaKey" required mix={inputFieldStyle}>
                      {DEV_PERSONAS.map((p) => (
                        <option key={p.key} value={p.key}>
                          {p.name} ({p.role} &mdash; {p.category})
                        </option>
                      ))}
                    </select>
                  </div>
                  <div mix={actionGroupStyle}>
                    <button type="submit" mix={primaryLinkButtonStyle}>
                      Sign in as Persona
                    </button>
                    <a href={routes.session.devLogin.href()} mix={secondaryLinkButtonStyle}>
                      Browse all personas &rarr;
                    </a>
                  </div>
                </form>
              </section>
            ) : null}
          </div>
        </main>
      </Document>
    )
  }
}

export function NoAccessPage() {
  return () => (
    <Document title="No access assigned | MMS">
      <main mix={pageShellStyle}>
        <div mix={narrowContainerStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">No Access</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>No access assigned</h1>
              <p mix={heroSubtitleStyle}>Your account does not currently hold an active role assignment.</p>
            </div>
          </header>

          <section mix={panelCardStyle}>
            <p>Contact HR to assign a position or role.</p>
            <div mix={actionGroupStyle}>
              <a href={routes.session.login.href()} mix={secondaryLinkButtonStyle}>
                Return to sign in
              </a>
            </div>
          </section>
        </div>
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

function personaBadgeTone(persona: DevPersona): keyof typeof badgeToneStyles {
  if (persona.key === 'breakglass.test') return 'warn'
  if (persona.key === 'surveyor.expired') return 'danger'
  if (persona.kind === 'external') return 'neutral'
  return 'info'
}

export function DevLoginPage(handle: Handle<DevLoginProps>) {
  return () => {
    let { csrf, personas, returnTo, error } = handle.props
    return (
      <Document title="MMS Dev Persona Login">
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.session.login.href()}>Sign in</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">Dev Personas</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>R8.6 Acceptance Test Persona Sign-In</h1>
              <p mix={heroSubtitleStyle}>
                Select a synthetic test persona to establish an acceptance testing session.
                All sessions use normal MMS session handling, PostgREST authorization, and PostgreSQL RLS.
              </p>
            </div>
            <a href={routes.session.login.href()} mix={secondaryLinkButtonStyle}>
              &larr; Regular sign-in
            </a>
          </header>

          {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

          <section aria-labelledby="personas-heading" mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 id="personas-heading" mix={sectionTitleStyle}>
                Approved Test Personas
                <span mix={countPillStyle}>{personas.length}</span>
              </h2>
            </div>

            <div mix={devGridStyle}>
              {personas.map((persona) => (
                <div key={persona.key} mix={devCardStyle}>
                  <div mix={devCardInfoStyle}>
                    <div mix={devCardHeaderStyle}>
                      <h3 mix={devCardHeadingStyle}>
                        {persona.name} ({persona.role})
                      </h3>
                      <span mix={badgeToneStyles[personaBadgeTone(persona)]}>
                        {persona.category}
                      </span>
                    </div>
                    <div mix={devCardMetaStyle}>
                      <strong>Email:</strong> {persona.email} &middot; <strong>Scope:</strong> {persona.scope}
                    </div>
                    {persona.notes ? (
                      <div mix={devCardNotesStyle}>{persona.notes}</div>
                    ) : null}
                  </div>
                  <form method="post" action={routes.session.devLoginSubmit.href()}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="personaKey" value={persona.key} />
                    {returnTo ? <input type="hidden" name="returnTo" value={returnTo} /> : null}
                    <button type="submit" mix={primaryLinkButtonStyle}>
                      Sign In
                    </button>
                  </form>
                </div>
              ))}
            </div>
          </section>
        </main>
      </Document>
    )
  }
}
