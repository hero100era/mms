import { css, type Handle } from 'remix/component'

export interface DegradedBannerProps {
  message?: string
}

const degradedBannerStyle = css({
  marginBottom: '1rem',
  padding: '0.75rem 1rem',
  borderRadius: '0.5rem',
  border: '1px solid #f59e0b',
  backgroundColor: '#fffbeb',
  color: '#92400e',
  fontSize: '0.875rem',
})

export function DegradedBanner(handle: Handle<DegradedBannerProps>) {
  return () => {
    let { message } = handle.props
    if (!message) return null
    return (
      <div role="status" mix={[degradedBannerStyle]}>
        {message}
      </div>
    )
  }
}
