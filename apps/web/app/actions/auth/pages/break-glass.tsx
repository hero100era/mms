import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { Document } from '../../document.tsx'
import {
  actionGroupStyle,
  alertBannerStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  fieldGroupStyle,
  fieldLabelStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  hintTextStyle,
  inputFieldStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'

export type BreakGlassProps = {
  csrf: string
  label: string
  dormant: boolean
  validUntil?: string | null
  reason?: string | null
  drillOverdue?: boolean
  error?: string
}

const narrowBoxStyle = css({ maxWidth: '42rem', marginInline: 'auto' })
const warningAlertStyle = css({
  padding: '0.85rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--warn-line)',
  backgroundColor: 'var(--warn-bg)',
  color: 'var(--warn-ink)',
  marginBlockEnd: '1rem',
})
const textareaFieldStyle = css({
  width: '100%',
  minBlockSize: '104px',
  padding: '0.6rem 0.75rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  fontFamily: 'inherit',
  fontSize: 'max(1rem, 1em)',
  lineHeight: 1.45,
})
const footerTextStyle = css({ marginBlockStart: '1.25rem', color: 'var(--muted)', fontSize: '0.88rem' })
const actionRowStyle = css({ marginBlockStart: '1rem' })

export function BreakGlassPage(handle: Handle<BreakGlassProps>) {
  return () => {
    let { csrf, label, dormant, validUntil, reason, drillOverdue, error } = handle.props
    return (
      <Document title="Break-glass access | MMS">
        <main mix={pageShellStyle}>
          <div mix={narrowBoxStyle}>
            <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
              <a href={routes.session.home.href()}>Home</a>
              <span aria-hidden="true">/</span>
              <span aria-current="page">Break-Glass Access</span>
            </nav>

            <header mix={heroHeaderStyle}>
              <div>
                <h1 mix={heroTitleStyle}>Break-glass access</h1>
                <p mix={heroSubtitleStyle}>
                  Emergency account <strong>{label}</strong>. Every activation is recorded and reported to IT security and HO Compliance.
                </p>
              </div>
              <div mix={actionGroupStyle}>
                <span mix={dormant ? badgeToneStyles.neutral : badgeToneStyles.warn}>
                  {dormant ? 'Dormant' : 'Active Window'}
                </span>
                <form method="post" action={routes.session.logout.href()}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <button type="submit" mix={secondaryLinkButtonStyle}>
                    Sign out
                  </button>
                </form>
              </div>
            </header>

            {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}
            {drillOverdue ? (
              <p role="alert" mix={warningAlertStyle}>
                This account has not been drilled in over 92 days. The drill is part of the
                control, not an optional check: activate, do one harmless thing, let the
                window expire, then record the review.
              </p>
            ) : null}

            <section mix={panelCardStyle}>
              <div mix={sectionHeaderRowStyle}>
                <h2 mix={sectionTitleStyle}>
                  {dormant ? 'Activate Emergency Window' : 'Active Emergency Window'}
                </h2>
              </div>

              {dormant ? (
                <>
                  <p>
                    Say why this access is needed. The reason is stored with the activation and
                    cannot be changed afterwards.
                  </p>
                  <form method="post" action={routes.breakGlass.activate.href()}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <div mix={fieldGroupStyle}>
                      <label htmlFor="reason" mix={fieldLabelStyle}>
                        Reason
                      </label>
                      <textarea
                        id="reason"
                        name="reason"
                        rows={4}
                        required
                        minLength={10}
                        placeholder="Describe the incident or lockout requiring emergency elevation..."
                        mix={textareaFieldStyle}
                      />
                    </div>
                    <p mix={hintTextStyle}>
                      Activation grants <code>int_sysadmin</code> for at most four hours, or
                      fewer if this request is submitted early. Access ends at that moment,
                      whether or not you sign out.
                    </p>
                    <div mix={actionRowStyle}>
                      <button type="submit" mix={primaryLinkButtonStyle}>
                        Activate for up to 4 hours
                      </button>
                    </div>
                  </form>
                </>
              ) : (
                <>
                  <p>
                    The window is open until <strong>{validUntil ?? 'unknown'}</strong>.
                  </p>
                  {reason ? <p>Reason recorded: {reason}</p> : null}
                  <p>
                    It ends automatically at that moment. Deactivating early is recorded too,
                    so do it as soon as the emergency is over.
                  </p>
                  <form method="post" action={routes.breakGlass.deactivate.href()}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <div mix={fieldGroupStyle}>
                      <label htmlFor="reason" mix={fieldLabelStyle}>
                        Why are you ending it
                      </label>
                      <input
                        id="reason"
                        name="reason"
                        type="text"
                        required
                        minLength={10}
                        mix={inputFieldStyle}
                      />
                    </div>
                    <div mix={actionGroupStyle}>
                      <button type="submit" mix={primaryLinkButtonStyle}>
                        Deactivate and revoke the window
                      </button>
                      <a href={routes.session.home.href()} mix={secondaryLinkButtonStyle}>
                        Go to Home
                      </a>
                    </div>
                  </form>
                </>
              )}

              <p mix={footerTextStyle}>
                While activated this account can administer users, roles and reference data.
                It cannot approve business records, and no certificate or report can be signed
                with break-glass authority.
              </p>
            </section>
          </div>
        </main>
      </Document>
    )
  }
}
