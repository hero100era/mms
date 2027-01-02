import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { Document } from '../../document.tsx'
import { BrandMark } from '../../components/brand-mark.tsx'
import { FrontIcon } from '../../components/front-icons.tsx'
import {
  actionGroupStyle,
  alertBannerStyle,
  breadcrumbNavStyle,
  fieldGroupStyle,
  fieldLabelStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  inputFieldStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  successBannerStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'

export type ForgotPasswordProps = {
  csrf: string
  submitted?: boolean
  error?: string
}

const narrowBoxStyle = css({ maxWidth: '34rem', marginInline: 'auto' })
const authTopBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem 1.25rem',
  paddingBlockEnd: '1rem',
  marginBlockEnd: '1.35rem',
  borderBlockEnd: '1px solid var(--line)',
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
  '&:hover': { backgroundColor: 'var(--row-hover)', color: 'var(--accent)' },
})
const oauthSectionStyle = css({ marginBlockStart: '1.5rem', borderTop: '1px solid var(--line)', paddingBlockStart: '1.25rem' })
const subHeadingStyle = css({ margin: '0 0 0.75rem', fontSize: '1.02rem' })

export function ForgotPasswordPage(handle: Handle<ForgotPasswordProps>) {
  return () => {
    let { csrf, submitted, error } = handle.props
    return (
      <Document title="Reset password | MMS">
        <main mix={pageShellStyle}>
          <div mix={narrowBoxStyle}>
            <header mix={authTopBarStyle}>
              <BrandMark href={routes.session.home.href()} size="md" showSubtitle />
              <a href={routes.session.login.href()} mix={topLinkStyle}>
                <FrontIcon name="arrow-left" size={16} />
                <span>Sign in</span>
              </a>
            </header>

            <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
              <a href={routes.session.home.href()}>Home</a>
              <span aria-hidden="true">/</span>
              <a href={routes.session.login.href()}>Sign in</a>
              <span aria-hidden="true">/</span>
              <span aria-current="page">Reset password</span>
            </nav>

            <header mix={heroHeaderStyle}>
              <div>
                <h1 mix={heroTitleStyle}>Reset password</h1>
                <p mix={heroSubtitleStyle}>
                  Request a password reset link for your external MMS account.
                </p>
              </div>
            </header>

            <section mix={panelCardStyle}>
              {submitted ? (
                <div role="status" mix={successBannerStyle}>
                  <p>If an account with that email exists, we have sent instructions to reset your password.</p>
                  <p>
                    <a href={routes.session.login.href()}>Return to sign in</a>
                  </p>
                </div>
              ) : (
                <>
                  <p>Enter the email address associated with your external account and we will send you a reset link.</p>
                  {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}
                  <form method="post" action={routes.session.forgotPasswordSubmit.href()}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <div mix={fieldGroupStyle}>
                      <label htmlFor="forgot-email" mix={fieldLabelStyle}>
                        Email
                      </label>
                      <input
                        id="forgot-email"
                        type="email"
                        name="email"
                        autoComplete="email"
                        autoCorrect="off"
                        autoCapitalize="none"
                        spellCheck={false}
                        required
                        mix={inputFieldStyle}
                      />
                    </div>
                    <div mix={actionGroupStyle}>
                      <button type="submit" mix={primaryLinkButtonStyle}>
                        Send reset link
                      </button>
                      <a href={routes.session.login.href()} mix={secondaryLinkButtonStyle}>
                        Back to sign in
                      </a>
                    </div>
                  </form>
                </>
              )}
            </section>
          </div>
        </main>
      </Document>
    )
  }
}

export type ResetPasswordProps = {
  token: string
  csrf: string
  error?: string
}

export function ResetPasswordPage(handle: Handle<ResetPasswordProps>) {
  return () => {
    let { token, csrf, error } = handle.props
    return (
      <Document title="Set new password | MMS">
        <main mix={pageShellStyle}>
          <div mix={narrowBoxStyle}>
            <header mix={authTopBarStyle}>
              <BrandMark href={routes.session.home.href()} size="md" showSubtitle />
              <a href={routes.session.login.href()} mix={topLinkStyle}>
                <FrontIcon name="arrow-left" size={16} />
                <span>Sign in</span>
              </a>
            </header>

            <header mix={heroHeaderStyle}>
              <div>
                <h1 mix={heroTitleStyle}>Set new password</h1>
                <p mix={heroSubtitleStyle}>Please enter your new password (minimum 12 characters).</p>
              </div>
            </header>

            {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

            <section mix={panelCardStyle}>
              <form method="post" action={routes.session.resetPasswordSubmit.href({ token })}>
                <input type="hidden" name="_csrf" value={csrf} />
                <div mix={fieldGroupStyle}>
                  <label htmlFor="reset-password" mix={fieldLabelStyle}>
                    New password
                  </label>
                  <input
                    id="reset-password"
                    type="password"
                    name="password"
                    autoComplete="new-password"
                    minLength={12}
                    required
                    mix={inputFieldStyle}
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="reset-confirm" mix={fieldLabelStyle}>
                    Confirm password
                  </label>
                  <input
                    id="reset-confirm"
                    type="password"
                    name="confirmPassword"
                    autoComplete="new-password"
                    minLength={12}
                    required
                    mix={inputFieldStyle}
                  />
                </div>
                <div mix={actionGroupStyle}>
                  <button type="submit" mix={primaryLinkButtonStyle}>
                    Reset password
                  </button>
                  <a href={routes.session.login.href()} mix={secondaryLinkButtonStyle}>
                    Back to sign in
                  </a>
                </div>
              </form>
            </section>
          </div>
        </main>
      </Document>
    )
  }
}

export type InviteProps = {
  token: string
  csrf: string
  error?: string
}

export function InvitePage(handle: Handle<InviteProps>) {
  return () => {
    let { token, csrf, error } = handle.props
    return (
      <Document title="Accept invitation | MMS">
        <main mix={pageShellStyle}>
          <div mix={narrowBoxStyle}>
            <header mix={authTopBarStyle}>
              <BrandMark href={routes.session.home.href()} size="md" showSubtitle />
            </header>

            <header mix={heroHeaderStyle}>
              <div>
                <h1 mix={heroTitleStyle}>Welcome to MMS</h1>
                <p mix={heroSubtitleStyle}>
                  Please set your password to activate your account (minimum 12 characters).
                </p>
              </div>
            </header>

            {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

            <section mix={panelCardStyle}>
              <form method="post" action={routes.identity.accept.href({ token })}>
                <input type="hidden" name="_csrf" value={csrf} />
                <div mix={fieldGroupStyle}>
                  <label htmlFor="invite-password" mix={fieldLabelStyle}>
                    New password
                  </label>
                  <input
                    id="invite-password"
                    type="password"
                    name="password"
                    autoComplete="new-password"
                    minLength={12}
                    required
                    mix={inputFieldStyle}
                  />
                </div>
                <div mix={fieldGroupStyle}>
                  <label htmlFor="invite-confirm" mix={fieldLabelStyle}>
                    Confirm password
                  </label>
                  <input
                    id="invite-confirm"
                    type="password"
                    name="confirmPassword"
                    autoComplete="new-password"
                    minLength={12}
                    required
                    mix={inputFieldStyle}
                  />
                </div>
                <button type="submit" mix={primaryLinkButtonStyle}>
                  Set password and sign in
                </button>
              </form>

              <div mix={oauthSectionStyle}>
                <h2 mix={subHeadingStyle}>Or activate by linking an account</h2>
                <div mix={actionGroupStyle}>
                  <form method="post" action={routes.identity.linkInvite.href({ token, provider: 'microsoft' })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <button type="submit" mix={secondaryLinkButtonStyle}>
                      Activate with Microsoft
                    </button>
                  </form>
                  <form method="post" action={routes.identity.linkInvite.href({ token, provider: 'google' })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <button type="submit" mix={secondaryLinkButtonStyle}>
                      Activate with Google
                    </button>
                  </form>
                </div>
              </div>
            </section>
          </div>
        </main>
      </Document>
    )
  }
}
