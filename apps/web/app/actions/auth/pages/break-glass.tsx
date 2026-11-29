import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { Document } from '../../document.tsx'
import {
  alertBannerStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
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

const narrowBoxStyle = css({ maxWidth: '40rem', marginInline: 'auto' })
const warningAlertStyle = css({
  padding: '0.85rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--warn-line)',
  backgroundColor: 'var(--warn-bg)',
  color: 'var(--warn-ink)',
  marginBottom: '1rem',
})
const fullWidthInputStyle = css({
  width: '100%',
  padding: '0.5rem 0.65rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
})
const hintTextStyle = css({ fontSize: '0.9rem', color: 'var(--muted)' })
const footerTextStyle = css({ marginTop: '1.5rem', color: 'var(--muted)', fontSize: '0.9rem' })

export function BreakGlassPage(handle: Handle<BreakGlassProps>) {
  return () => {
    let { csrf, label, dormant, validUntil, reason, drillOverdue, error } = handle.props
    return (
      <Document title="Break-glass access">
        <main mix={pageShellStyle}>
          <section mix={narrowBoxStyle}>
            <div mix={panelCardStyle}>
              <h1>Break-glass access</h1>
              <p>
                This is the emergency account <strong>{label}</strong>. It holds no authority
                until an activation is recorded, and every activation is reported to IT
                security and HO Compliance.
              </p>
              {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}
              {drillOverdue ? (
                <p role="alert" mix={warningAlertStyle}>
                  This account has not been drilled in over 92 days. The drill is part of the
                  control, not an optional check: activate, do one harmless thing, let the
                  window expire, then record the review.
                </p>
              ) : null}
          {dormant ? (
            <>
              <p>
                Say why this access is needed. The reason is stored with the activation and
                cannot be changed afterwards.
              </p>
              <form method="post" action={routes.breakGlass.activate.href()}>
                <input type="hidden" name="_csrf" value={csrf} />
                <p>
                  <label htmlFor="reason">Reason</label>
                  <br />
                  <textarea
                    id="reason"
                    name="reason"
                    rows={4}
                    required
                    minLength={10}
                    mix={fullWidthInputStyle}
                  />
                </p>
                <p mix={hintTextStyle}>
                  Activation grants <code>int_sysadmin</code> for at most four hours, or
                  fewer if this request is submitted early. Access ends at that moment,
                  whether or not you sign out.
                </p>
                <button type="submit">Activate for up to 4 hours</button>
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
                <p>
                  <label htmlFor="reason">Why are you ending it</label>
                  <br />
                  <input
                    id="reason"
                    name="reason"
                    type="text"
                    required
                    minLength={10}
                    mix={fullWidthInputStyle}
                  />
                </p>
                <button type="submit" mix={primaryLinkButtonStyle}>Deactivate and revoke the window</button>
              </form>
            </>
          )}
          <p mix={footerTextStyle}>
            While activated this account can administer users, roles and reference data.
            It cannot approve business records, and no certificate or report can be signed
            with break-glass authority.
          </p>
            </div>
          </section>
        </main>
      </Document>
    )
  }
}
