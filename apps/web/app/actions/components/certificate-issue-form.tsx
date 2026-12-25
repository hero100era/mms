import type { Handle } from 'remix/component'
import { css } from 'remix/component'

export interface CertificateIssueFormProps {
  action: string
  csrf: string
  label?: string
  returnTo?: string
}

const detailsStyle = css({
  display: 'inline-block',
  marginLeft: '0.45rem',
})

const summaryStyle = css({
  cursor: 'pointer',
  fontSize: '0.78rem',
  fontWeight: 600,
  color: '#0f4c81',
  listStyle: 'none',
})

const confirmRowStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: '0.35rem',
  marginTop: '0.25rem',
})

const reasonInputStyle = css({
  padding: '0.16rem 0.4rem',
  fontSize: '0.74rem',
  borderRadius: '4px',
  border: '1px solid #cbd5e1',
  minWidth: '10rem',
})

const submitBtnStyle = css({
  padding: '0.18rem 0.5rem',
  fontSize: '0.76rem',
  fontWeight: 600,
  borderRadius: '4px',
  border: '1px solid #0f4c81',
  backgroundColor: '#0f4c81',
  color: '#ffffff',
  cursor: 'pointer',
})

/**
 * EC-3/EC-15: Explicit CSRF-protected POST form with two-step confirmation disclosure
 * for one-time official PAdES e-Certificate issuance (strict CSP: zero inline JS).
 * When `returnTo` is provided, submits in-place (POST -> 303 redirect with flash message)
 * so the page refreshes button state and surfaces errors cleanly without opening a stray tab.
 */
export function CertificateIssueForm(handle: Handle<CertificateIssueFormProps>) {
  return () => {
    let { action, csrf, label = 'Issue e-Cert', returnTo } = handle.props
    return (
      <details mix={[detailsStyle]}>
        <summary mix={[summaryStyle]}>{label}</summary>
        <form
          method="post"
          action={action}
          target={returnTo ? undefined : '_blank'}
          mix={[confirmRowStyle]}
        >
          <input type="hidden" name="_csrf" value={csrf} />
          {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}
          <input
            type="text"
            name="reason"
            maxLength={200}
            placeholder="Issuance remark (optional)"
            aria-label="Issuance remark"
            mix={[reasonInputStyle]}
          />
          <button type="submit" mix={[submitBtnStyle]}>
            Confirm &amp; Sign Official PDF
          </button>
        </form>
      </details>
    )
  }
}
