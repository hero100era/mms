import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { Document } from '../../document.tsx'
import { BrandMark } from '../../components/brand-mark.tsx'
import {
  actionGroupStyle,
  alertBannerStyle,
  fieldGroupStyle,
  fieldLabelStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  inputFieldStyle,
  monoTextStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  successBannerStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'

export type StepUpProps = {
  csrf: string
  returnTo: string
  error?: string
  googleEnabled?: boolean
  entraEnabled?: boolean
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
const oauthSectionStyle = css({ marginBlockStart: '1.5rem', borderTop: '1px solid var(--line)', paddingBlockStart: '1.25rem' })
const subHeadingStyle = css({ margin: '0 0 0.75rem', fontSize: '1.02rem' })
const codeBoxStyle = css({
  padding: '0.75rem 0.9rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  wordBreak: 'break-all',
  marginBlockEnd: '1rem',
})

export function StepUpPage(handle: Handle<StepUpProps>) {
  return () => {
    let { csrf, returnTo, error, googleEnabled, entraEnabled } = handle.props
    return (
      <Document title="Confirm identity | MMS">
        <main mix={pageShellStyle}>
          <div mix={narrowBoxStyle}>
            <header mix={authTopBarStyle}>
              <BrandMark href={routes.session.home.href()} size="md" showSubtitle />
            </header>

            <header mix={heroHeaderStyle}>
              <div>
                <h1 mix={heroTitleStyle}>Security verification</h1>
                <p mix={heroSubtitleStyle}>
                  Recent authentication is required to perform this action. Please confirm your identity.
                </p>
              </div>
            </header>

            {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

            <section mix={panelCardStyle}>
              <form method="post" action={routes.mfa.stepUpSubmit.href()}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="returnTo" value={returnTo} />
                <div mix={fieldGroupStyle}>
                  <label htmlFor="stepup-password" mix={fieldLabelStyle}>
                    Password
                  </label>
                  <input
                    id="stepup-password"
                    type="password"
                    name="password"
                    autoComplete="current-password"
                    required
                    mix={inputFieldStyle}
                  />
                </div>
                <button type="submit" mix={primaryLinkButtonStyle}>
                  Confirm password
                </button>
              </form>

              {entraEnabled || googleEnabled ? (
                <div mix={oauthSectionStyle}>
                  <h2 mix={subHeadingStyle}>Or confirm with linked account</h2>
                  <div mix={actionGroupStyle}>
                    {entraEnabled ? (
                      <form method="post" action={routes.mfa.stepUpOAuth.href({ provider: 'microsoft' })}>
                        <input type="hidden" name="_csrf" value={csrf} />
                        <input type="hidden" name="returnTo" value={returnTo} />
                        <button type="submit" mix={secondaryLinkButtonStyle}>
                          Confirm with Microsoft
                        </button>
                      </form>
                    ) : null}
                    {googleEnabled ? (
                      <form method="post" action={routes.mfa.stepUpOAuth.href({ provider: 'google' })}>
                        <input type="hidden" name="_csrf" value={csrf} />
                        <input type="hidden" name="returnTo" value={returnTo} />
                        <button type="submit" mix={secondaryLinkButtonStyle}>
                          Confirm with Google
                        </button>
                      </form>
                    ) : null}
                  </div>
                </div>
              ) : null}
            </section>
          </div>
        </main>
      </Document>
    )
  }
}

export type MfaProps = {
  csrf: string
  returnTo: string
  error?: string
}

export function MfaPage(handle: Handle<MfaProps>) {
  return () => {
    let { csrf, returnTo, error } = handle.props
    return (
      <Document title="Two-step verification | MMS">
        <main mix={pageShellStyle}>
          <div mix={narrowBoxStyle}>
            <header mix={authTopBarStyle}>
              <BrandMark href={routes.session.home.href()} size="md" showSubtitle />
            </header>

            <header mix={heroHeaderStyle}>
              <div>
                <h1 mix={heroTitleStyle}>Two-step verification</h1>
                <p mix={heroSubtitleStyle}>Enter the six-digit code from your authenticator app.</p>
              </div>
            </header>

            {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

            <section mix={panelCardStyle}>
              <form method="post" action={routes.mfa.submit.href()}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="returnTo" value={returnTo} />
                <div mix={fieldGroupStyle}>
                  <label htmlFor="mfa-code" mix={fieldLabelStyle}>
                    Code
                  </label>
                  <input
                    id="mfa-code"
                    type="text"
                    name="code"
                    inputMode="numeric"
                    autoComplete="one-time-code"
                    autoCorrect="off"
                    autoCapitalize="none"
                    spellCheck={false}
                    pattern="[0-9]{6,8}"
                    maxLength={8}
                    required
                    autoFocus
                    mix={inputFieldStyle}
                  />
                </div>
                <button type="submit" mix={primaryLinkButtonStyle}>
                  Verify
                </button>
              </form>
              {/* Unenrolled users are redirected to /mfa/enrol automatically by challenge(). */}
            </section>
          </div>
        </main>
      </Document>
    )
  }
}

export type MfaEnrolProps = {
  csrf: string
  /** otpauth:// URI, or null when no secret has been generated for this session yet. */
  otpauthUri: string | null
  secretLabel: string | null
  error?: string
  message?: string
}

export function MfaEnrolPage(handle: Handle<MfaEnrolProps>) {
  return () => {
    let { csrf, otpauthUri, secretLabel, error, message } = handle.props
    return (
      <Document title="Set up two-step verification | MMS">
        <main mix={pageShellStyle}>
          <div mix={narrowBoxStyle}>
            <header mix={authTopBarStyle}>
              <BrandMark href={routes.session.home.href()} size="md" showSubtitle />
            </header>

            <header mix={heroHeaderStyle}>
              <div>
                <h1 mix={heroTitleStyle}>Set up two-step verification</h1>
                <p mix={heroSubtitleStyle}>
                  Protect your account with a time-based one-time passcode authenticator app.
                </p>
              </div>
            </header>

            {message ? <p role="status" mix={successBannerStyle}>{message}</p> : null}
            {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

            <section mix={panelCardStyle}>
              {otpauthUri ? (
                <>
                  <p>
                    Add this account to your authenticator app, then confirm with the code it shows.
                  </p>
                  <div mix={codeBoxStyle}>
                    <div>
                      <strong>Manual entry key:</strong> <code mix={monoTextStyle}>{secretLabel}</code>
                    </div>
                    <div>
                      <code mix={monoTextStyle}>{otpauthUri}</code>
                    </div>
                  </div>
                  {secretLabel ? (
                    <form method="post" action={routes.mfa.enrolSubmit.href()}>
                      <input type="hidden" name="_csrf" value={csrf} />
                      <div mix={fieldGroupStyle}>
                        <label htmlFor="mfa-enrol-code" mix={fieldLabelStyle}>
                          Code from the app
                        </label>
                        <input
                          id="mfa-enrol-code"
                          type="text"
                          name="code"
                          inputMode="numeric"
                          autoComplete="one-time-code"
                          autoCorrect="off"
                          autoCapitalize="none"
                          spellCheck={false}
                          pattern="[0-9]{6,8}"
                          maxLength={8}
                          required
                          mix={inputFieldStyle}
                        />
                      </div>
                      <button type="submit" mix={primaryLinkButtonStyle}>
                        Confirm and enable
                      </button>
                    </form>
                  ) : null}
                </>
              ) : (
                <form method="post" action={routes.mfa.enrolSubmit.href()}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <button type="submit" mix={primaryLinkButtonStyle}>
                    Generate a key
                  </button>
                </form>
              )}
            </section>
          </div>
        </main>
      </Document>
    )
  }
}
