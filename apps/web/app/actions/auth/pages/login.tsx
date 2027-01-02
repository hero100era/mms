import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { Document } from '../../document.tsx'
import { BrandMark } from '../../components/brand-mark.tsx'
import { FrontIcon } from '../../components/front-icons.tsx'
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

export function LoginPage(handle: Handle<LoginProps>) {
  return () => {
    let { csrf, entraEnabled, googleEnabled, devEnabled, message, error } = handle.props
    return (
      <Document title="Sign in | MMS">
        <main mix={pageShellStyle}>
          <div mix={authPageContainerStyle}>
            <header mix={authTopBarStyle}>
              <BrandMark href={routes.session.home.href()} size="md" showSubtitle />
              <nav aria-label="Primary" mix={authTopNavStyle}>
                <a href={routes.verify.index.href()} mix={topLinkStyle}>
                  <FrontIcon name="search" size={16} />
                  <span>Verify certificate</span>
                </a>
                <a href={routes.session.home.href()} mix={topLinkStyle}>
                  <FrontIcon name="arrow-left" size={16} />
                  <span>Home</span>
                </a>
              </nav>
            </header>

            <div mix={splitCardStyle}>
              {/* Form column comes first in DOM order for accessibility & mobile keyboard safety */}
              <section aria-labelledby="login-heading" mix={formColumnStyle}>
                <div mix={formHeaderStyle}>
                  <h1 id="login-heading" mix={loginTitleStyle}>MMS Sign In</h1>
                  <p mix={loginSubtitleStyle}>
                    Authenticate with your organisation identity provider or external credentials.
                  </p>
                </div>

                {message ? (
                  <p role="status" mix={[successBannerStyle, bannerWithIconStyle]}>
                    <FrontIcon name="check-circle" size={17} />
                    <span>{message}</span>
                  </p>
                ) : null}
                {error ? (
                  <p role="alert" mix={[alertBannerStyle, bannerWithIconStyle]}>
                    <FrontIcon name="alert-circle" size={17} />
                    <span>{error}</span>
                  </p>
                ) : null}

                <div mix={ssoBlockStyle}>
                  <h2 mix={blockLabelStyle}>Single Sign-On</h2>
                  {entraEnabled || googleEnabled ? (
                    <div mix={ssoButtonStackStyle}>
                      {entraEnabled ? (
                        <a href={routes.auth.start.href()} mix={ssoButtonStyle}>
                          <FrontIcon name="microsoft" size={18} />
                          <span>Sign in with Microsoft</span>
                        </a>
                      ) : null}
                      {googleEnabled ? (
                        <a href={routes.auth.googleStart.href()} mix={ssoButtonStyle}>
                          <FrontIcon name="google" size={18} />
                          <span>Sign in with Google</span>
                        </a>
                      ) : null}
                    </div>
                  ) : (
                    <p mix={mutedNoteStyle}>Microsoft sign-in is not configured in this environment.</p>
                  )}
                </div>

                <div mix={orDividerStyle} role="separator">
                  <span mix={orDividerLineStyle} />
                  <span mix={orDividerTextStyle}>or sign in with email</span>
                  <span mix={orDividerLineStyle} />
                </div>

                <div>
                  <h2 mix={srOnlyStyle}>External account sign-in</h2>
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
                        enterKeyHint="next"
                        placeholder="name@company.com"
                        required
                        mix={inputFieldStyle}
                      />
                    </div>
                    <div mix={fieldGroupStyle}>
                      <div mix={labelRowStyle}>
                        <label htmlFor="login-password" mix={fieldLabelStyle}>
                          Password
                        </label>
                        <a href={routes.session.forgotPassword.href()} mix={forgotLinkStyle}>
                          Forgot password?
                        </a>
                      </div>
                      <input
                        id="login-password"
                        type="password"
                        name="password"
                        autoComplete="current-password"
                        enterKeyHint="done"
                        required
                        mix={inputFieldStyle}
                      />
                    </div>
                    <button type="submit" mix={fullSubmitButtonStyle}>
                      <span>Sign in with password</span>
                      <FrontIcon name="arrow-right" size={16} />
                    </button>
                  </form>
                </div>
              </section>

              {/* Maritime Brand & Assurance Panel */}
              <aside aria-label="Security overview" mix={brandAsideStyle}>
                <div mix={asideTopStyle}>
                  <BrandMark size="md" inverted />
                  <p mix={asideTaglineStyle}>
                    Fleet survey, audit, plan approval, and electronic certificate operations.
                  </p>
                </div>

                <ul mix={asideChecklistStyle}>
                  <li mix={asideCheckItemStyle}>
                    <span aria-hidden="true" mix={asideIconWrapStyle}>
                      <FrontIcon name="lock" size={16} />
                    </span>
                    <div>
                      <strong mix={asideItemTitleStyle}>Organisation-scoped access</strong>
                      <p mix={asideItemDescStyle}>
                        Roles and fleet permissions are resolved strictly on the server.
                      </p>
                    </div>
                  </li>
                  <li mix={asideCheckItemStyle}>
                    <span aria-hidden="true" mix={asideIconWrapStyle}>
                      <FrontIcon name="shield" size={16} />
                    </span>
                    <div>
                      <strong mix={asideItemTitleStyle}>Step-up MFA protection</strong>
                      <p mix={asideItemDescStyle}>
                        Sensitive approvals and administration require fresh verification.
                      </p>
                    </div>
                  </li>
                  <li mix={asideCheckItemStyle}>
                    <span aria-hidden="true" mix={asideIconWrapStyle}>
                      <FrontIcon name="file-check" size={16} />
                    </span>
                    <div>
                      <strong mix={asideItemTitleStyle}>Tamper-evident audit trail</strong>
                      <p mix={asideItemDescStyle}>
                        Every sign-in and operational action is cryptographically sealed.
                      </p>
                    </div>
                  </li>
                </ul>

                <div mix={asideFooterStyle}>
                  <span mix={asideFooterLabelStyle}>Need to check a certificate?</span>
                  <a href={routes.verify.index.href()} mix={asideVerifyLinkStyle}>
                    <span>Open public verification</span>
                    <FrontIcon name="arrow-right" size={15} />
                  </a>
                </div>
              </aside>
            </div>

            {devEnabled ? (
              <section aria-labelledby="dev-signin-heading" mix={devPanelStyle}>
                <div mix={sectionHeaderRowStyle}>
                  <h2 id="dev-signin-heading" mix={sectionTitleStyle}>
                    Development Sign-in
                  </h2>
                  <span mix={badgeToneStyles.info}>Acceptance / Dev</span>
                </div>
                <p mix={hintTextStyle}>
                  Select an approved test persona. Dev login establishes identity only; roles and scopes are resolved through the normal server-side path.
                </p>
                <form method="post" action={routes.session.devLoginSubmit.href()} mix={devFormStyle}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <div mix={devSelectGroupStyle}>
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
                      <span>Browse all personas</span>
                      <FrontIcon name="arrow-right" size={15} />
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
          <header mix={authTopBarStyle}>
            <BrandMark href={routes.session.home.href()} size="md" showSubtitle />
            <a href={routes.session.home.href()} mix={topLinkStyle}>
              <FrontIcon name="arrow-left" size={16} />
              <span>Home</span>
            </a>
          </header>

          <section mix={[panelCardStyle, statusCardStyle]}>
            <span aria-hidden="true" mix={warnIconCircleStyle}>
              <FrontIcon name="lock" size={24} />
            </span>
            <h1 mix={statusTitleStyle}>No access assigned</h1>
            <p mix={statusSubtitleStyle}>
              Your account does not currently hold an active role assignment. Contact HR to assign a position or role.
            </p>
            <div mix={centeredActionsStyle}>
              <a href={routes.session.login.href()} mix={primaryLinkButtonStyle}>
                Return to sign in
              </a>
              <a href={routes.session.home.href()} mix={secondaryLinkButtonStyle}>
                Back to home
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
          <header mix={authTopBarStyle}>
            <BrandMark href={routes.session.home.href()} size="md" showSubtitle />
            <a href={routes.session.login.href()} mix={secondaryLinkButtonStyle}>
              <FrontIcon name="arrow-left" size={16} />
              <span>Regular sign-in</span>
            </a>
          </header>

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
            <span mix={badgeToneStyles.info}>Dev / Acceptance</span>
          </header>

          {error ? (
            <p role="alert" mix={[alertBannerStyle, bannerWithIconStyle]}>
              <FrontIcon name="alert-circle" size={17} />
              <span>{error}</span>
            </p>
          ) : null}

          <section aria-labelledby="personas-heading" mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 id="personas-heading" mix={sectionTitleStyle}>
                Approved Test Personas
                <span mix={countPillStyle}>{personas.length}</span>
              </h2>
            </div>

            <div mix={devGridStyle}>
              {personas.map((persona) => (
                <article key={persona.key} mix={devCardStyle}>
                  <div mix={devCardInfoStyle}>
                    <div mix={devCardHeaderStyle}>
                      <h3 mix={devCardHeadingStyle}>
                        {persona.name} <span mix={devRoleTagStyle}>({persona.role})</span>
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
                </article>
              ))}
            </div>
          </section>
        </main>
      </Document>
    )
  }
}

const authPageContainerStyle = css({
  maxWidth: '58rem',
  marginInline: 'auto',
})

const narrowContainerStyle = css({
  maxWidth: '34rem',
  marginInline: 'auto',
})

const authTopBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem 1.25rem',
  paddingBlockEnd: '1rem',
  marginBlockEnd: '1.35rem',
  borderBlockEnd: '1px solid var(--line)',
  '& a': { gap: '0.4rem' },
})

const authTopNavStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.4rem 0.65rem',
})

const topLinkStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.35rem',
  minBlockSize: '36px',
  padding: '0.35rem 0.7rem',
  borderRadius: '8px',
  textDecoration: 'none',
  fontSize: '0.88rem',
  fontWeight: 600,
  color: 'var(--ink)',
  '&:hover': {
    backgroundColor: 'var(--row-hover)',
    color: 'var(--accent)',
  },
})

const splitCardStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(0, 1.15fr) minmax(0, 0.9fr)',
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line)',
  borderRadius: '18px',
  overflow: 'clip',
  boxShadow: 'var(--shadow-md)',
  '@media (max-width: 820px)': {
    gridTemplateColumns: '1fr',
  },
})

const formColumnStyle = css({
  padding: 'clamp(1.35rem, 1rem + 1.4vw, 2.25rem)',
  minWidth: 0,
})

const formHeaderStyle = css({
  marginBlockEnd: '1.35rem',
})

const loginTitleStyle = css({
  margin: 0,
  fontSize: 'clamp(1.45rem, 1.2rem + 0.8vw, 1.75rem)',
  fontWeight: 800,
  letterSpacing: '-0.02em',
  lineHeight: 1.2,
  textWrap: 'balance',
})

const loginSubtitleStyle = css({
  margin: '0.35rem 0 0',
  color: 'var(--muted)',
  fontSize: '0.92rem',
  textWrap: 'pretty',
})

const bannerWithIconStyle = css({
  display: 'flex',
  alignItems: 'flex-start',
  gap: '0.55rem',
})

const ssoBlockStyle = css({
  marginBlockEnd: '0.25rem',
})

const blockLabelStyle = css({
  margin: '0 0 0.6rem',
  fontSize: '0.78rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.06em',
  color: 'var(--muted)',
})

const ssoButtonStackStyle = css({
  display: 'grid',
  gap: '0.6rem',
})

const ssoButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: '0.6rem',
  inlineSize: '100%',
  minBlockSize: '44px',
  padding: '0.55rem 1rem',
  borderRadius: '9px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  textDecoration: 'none',
  fontWeight: 600,
  fontSize: '0.92rem',
  boxShadow: 'var(--shadow-xs)',
  transition: 'background-color 120ms ease, border-color 120ms ease, box-shadow 120ms ease',
  '&:hover': {
    backgroundColor: 'var(--panel-subtle)',
    borderColor: 'var(--accent)',
    boxShadow: 'var(--shadow-sm)',
  },
})

const orDividerStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.75rem',
  marginBlock: '1.25rem',
})

const orDividerLineStyle = css({
  flex: '1 1 auto',
  blockSize: '1px',
  backgroundColor: 'var(--line)',
})

const orDividerTextStyle = css({
  fontSize: '0.8rem',
  fontWeight: 500,
  color: 'var(--muted)',
  whiteSpace: 'nowrap',
})

const srOnlyStyle = css({
  position: 'absolute',
  inlineSize: '1px',
  blockSize: '1px',
  padding: 0,
  margin: '-1px',
  overflow: 'hidden',
  clipPath: 'inset(50%)',
  whiteSpace: 'nowrap',
  border: 0,
})

const labelRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'baseline',
  justifyContent: 'space-between',
  gap: '0.4rem',
})

const forgotLinkStyle = css({
  fontSize: '0.84rem',
  fontWeight: 600,
  color: 'var(--accent)',
  textDecoration: 'none',
  '&:hover': { textDecoration: 'underline' },
})

const fullSubmitButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: '0.45rem',
  inlineSize: '100%',
  minBlockSize: '44px',
  marginBlockStart: '0.25rem',
  padding: '0.6rem 1.1rem',
  borderRadius: '9px',
  border: '1px solid transparent',
  backgroundColor: 'var(--accent)',
  color: 'var(--accent-ink)',
  fontFamily: 'inherit',
  fontWeight: 700,
  fontSize: '0.94rem',
  cursor: 'pointer',
  boxShadow: 'var(--shadow-xs)',
  transition: 'background-color 120ms ease, box-shadow 120ms ease, transform 80ms ease',
  '&:hover:not(:disabled)': {
    backgroundColor: 'var(--accent-hover)',
    boxShadow: 'var(--shadow-sm)',
  },
  '&:active:not(:disabled)': { transform: 'translateY(1px)' },
})

/* --- Brand Aside --- */
const brandAsideStyle = css({
  background: 'linear-gradient(155deg, #07192f 0%, #0d2e54 58%, #0e5266 100%)',
  color: '#f8fafc',
  padding: 'clamp(1.35rem, 1rem + 1.4vw, 2.25rem)',
  display: 'flex',
  flexDirection: 'column',
  justifyContent: 'space-between',
  gap: '1.5rem',
  '@media (forced-colors: active)': {
    background: 'Canvas',
    color: 'CanvasText',
    borderInlineStart: '1px solid CanvasText',
  },
})

const asideTopStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.85rem',
})

const asideTaglineStyle = css({
  margin: 0,
  fontSize: '0.93rem',
  lineHeight: 1.55,
  color: 'rgba(226, 232, 240, 0.9)',
  textWrap: 'pretty',
  '@media (forced-colors: active)': { color: 'CanvasText' },
})

const asideChecklistStyle = css({
  listStyle: 'none',
  margin: 0,
  padding: 0,
  display: 'flex',
  flexDirection: 'column',
  gap: '0.95rem',
})

const asideCheckItemStyle = css({
  display: 'flex',
  alignItems: 'flex-start',
  gap: '0.75rem',
})

const asideIconWrapStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  inlineSize: '32px',
  blockSize: '32px',
  borderRadius: '8px',
  flexShrink: 0,
  backgroundColor: 'rgba(255, 255, 255, 0.12)',
  color: '#bae6fd',
  '@media (forced-colors: active)': {
    backgroundColor: 'Canvas',
    color: 'CanvasText',
    border: '1px solid CanvasText',
  },
})

const asideItemTitleStyle = css({
  display: 'block',
  fontSize: '0.88rem',
  fontWeight: 700,
  color: '#ffffff',
  '@media (forced-colors: active)': { color: 'CanvasText' },
})

const asideItemDescStyle = css({
  margin: '0.15rem 0 0',
  fontSize: '0.81rem',
  lineHeight: 1.42,
  color: 'rgba(226, 232, 240, 0.82)',
  textWrap: 'pretty',
  '@media (forced-colors: active)': { color: 'CanvasText' },
})

const asideFooterStyle = css({
  paddingBlockStart: '1rem',
  borderBlockStart: '1px solid rgba(255, 255, 255, 0.16)',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.25rem',
})

const asideFooterLabelStyle = css({
  fontSize: '0.78rem',
  color: 'rgba(226, 232, 240, 0.78)',
  '@media (forced-colors: active)': { color: 'CanvasText' },
})

const asideVerifyLinkStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.35rem',
  color: '#ffffff',
  fontWeight: 600,
  fontSize: '0.88rem',
  textDecoration: 'none',
  '&:hover': { textDecoration: 'underline' },
  '@media (forced-colors: active)': { color: 'LinkText' },
})

/* --- Dev Panel --- */
const devPanelStyle = css({
  marginBlockStart: '1.35rem',
  backgroundColor: 'var(--panel)',
  border: '1px dashed var(--info-line)',
  borderRadius: '14px',
  padding: '1.25rem 1.5rem',
  boxShadow: 'var(--shadow-xs)',
})

const devFormStyle = css({
  marginBlockStart: '1rem',
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'flex-end',
  gap: '0.85rem',
  '& a': { gap: '0.35rem' },
})

const devSelectGroupStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.35rem',
  flex: '1 1 260px',
  minWidth: 0,
})

/* --- No Access --- */
const statusCardStyle = css({
  textAlign: 'center',
  padding: '2.25rem 1.75rem',
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  gap: '0.75rem',
})

const warnIconCircleStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  inlineSize: '52px',
  blockSize: '52px',
  borderRadius: '999px',
  backgroundColor: 'var(--warn-bg)',
  color: 'var(--warn-ink)',
  border: '1px solid var(--warn-line)',
})

const statusTitleStyle = css({
  margin: 0,
  fontSize: '1.45rem',
  fontWeight: 800,
  letterSpacing: '-0.015em',
})

const statusSubtitleStyle = css({
  margin: 0,
  color: 'var(--muted)',
  maxWidth: '42ch',
  textWrap: 'pretty',
})

const centeredActionsStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  justifyContent: 'center',
  gap: '0.65rem',
  marginBlockStart: '0.6rem',
})

/* --- Dev Personas Page --- */
const devGridStyle = css({
  display: 'grid',
  gap: '0.8rem',
})

const devCardStyle = css({
  border: '1px solid var(--line)',
  borderRadius: '11px',
  padding: '1rem 1.2rem',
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

const devCardInfoStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.3rem',
  minWidth: 0,
})

const devCardHeaderStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.5rem',
})

const devCardHeadingStyle = css({
  margin: 0,
  fontSize: '1.01rem',
  fontWeight: 700,
})

const devRoleTagStyle = css({
  fontWeight: 500,
  color: 'var(--muted)',
  fontSize: '0.9rem',
})

const devCardMetaStyle = css({
  fontSize: '0.85rem',
  color: 'var(--muted)',
  overflowWrap: 'anywhere',
})

const devCardNotesStyle = css({
  fontSize: '0.82rem',
  color: 'var(--muted)',
  fontStyle: 'italic',
})
