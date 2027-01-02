import type { Handle } from 'remix/component'
import { css } from 'remix/component'

export type FrontIconName =
  | 'ship'
  | 'clipboard'
  | 'inbox'
  | 'briefcase'
  | 'flag'
  | 'compass'
  | 'shield'
  | 'wrench'
  | 'file-check'
  | 'building'
  | 'file-text'
  | 'plus'
  | 'users'
  | 'award'
  | 'user'
  | 'arrow-right'
  | 'arrow-left'
  | 'lock'
  | 'check-circle'
  | 'alert-circle'
  | 'layers'
  | 'search'
  | 'settings'
  | 'logout'
  | 'clock'
  | 'microsoft'
  | 'google'

export interface FrontIconProps {
  name: FrontIconName
  size?: number
}

const iconSvgStyle = css({
  display: 'block',
  flexShrink: 0,
})

/**
 * Lightweight inline SVG icon library for MMS front pages & shell navigation.
 * All icons are decorative (`aria-hidden="true"`) and inherit `currentColor`.
 */
export function FrontIcon(handle: Handle<FrontIconProps>) {
  return () => {
    let { name, size = 18 } = handle.props

    if (name === 'microsoft') {
      return (
        <svg width={size} height={size} viewBox="0 0 20 20" fill="none" aria-hidden="true" mix={iconSvgStyle}>
          <rect x="2" y="2" width="7.2" height="7.2" rx="1" fill="#f25022" />
          <rect x="10.8" y="2" width="7.2" height="7.2" rx="1" fill="#7fba00" />
          <rect x="2" y="10.8" width="7.2" height="7.2" rx="1" fill="#00a4ef" />
          <rect x="10.8" y="10.8" width="7.2" height="7.2" rx="1" fill="#ffb900" />
        </svg>
      )
    }

    if (name === 'google') {
      return (
        <svg width={size} height={size} viewBox="0 0 20 20" fill="none" aria-hidden="true" mix={iconSvgStyle}>
          <path
            d="M17.8 10.2c0-.58-.05-1.15-.15-1.7H10v3.22h4.37a3.74 3.74 0 01-1.62 2.45v2.04h2.62c1.53-1.41 2.43-3.5 2.43-6.01z"
            fill="#4285F4"
          />
          <path
            d="M10 18c2.2 0 4.04-.73 5.38-1.97l-2.62-2.04c-.73.49-1.66.78-2.76.78-2.12 0-3.92-1.43-4.56-3.36H2.73v2.1A8 8 0 0010 18z"
            fill="#34A853"
          />
          <path
            d="M5.44 11.41A4.8 4.8 0 015.19 10c0-.49.09-.97.25-1.41V6.49H2.73A8 8 0 002 10c0 1.29.31 2.51.73 3.51l2.71-2.1z"
            fill="#FBBC05"
          />
          <path
            d="M10 5.23c1.2 0 2.27.41 3.12 1.22l2.33-2.33C14.03 2.8 12.19 2 10 2a8 8 0 00-7.27 4.49l2.71 2.1C6.08 6.66 7.88 5.23 10 5.23z"
            fill="#EA4335"
          />
        </svg>
      )
    }

    return (
      <svg
        width={size}
        height={size}
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth={1.75}
        strokeLinecap="round"
        strokeLinejoin="round"
        aria-hidden="true"
        mix={iconSvgStyle}
      >
        {renderPath(name)}
      </svg>
    )
  }
}

function renderPath(name: Exclude<FrontIconName, 'microsoft' | 'google'>) {
  switch (name) {
    case 'ship':
      return (
        <>
          <path d="M2 21c.6.5 1.2 1 2.5 1 2.5 0 2.5-2 5-2 1.3 0 1.9.5 2.5 1 .6.5 1.2 1 2.5 1 2.5 0 2.5-2 5-2 1.3 0 1.9.5 2.5 1" />
          <path d="M19.38 20A11.6 11.6 0 0 0 21 14l-9-4-9 4c0 2.9.94 5.34 2.81 7.76" />
          <path d="M19 13V7a2 2 0 0 0-2-2H7a2 2 0 0 0-2 2v6" />
          <path d="M12 10v4" />
          <path d="M12 2v3" />
        </>
      )
    case 'clipboard':
      return (
        <>
          <rect x="8" y="2" width="8" height="4" rx="1" />
          <path d="M16 4h2a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h2" />
          <path d="M9 12h6" />
          <path d="M9 16h4" />
        </>
      )
    case 'inbox':
      return (
        <>
          <polyline points="22 12 16 12 14 15 10 15 8 12 2 12" />
          <path d="M5.45 5.11 2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z" />
        </>
      )
    case 'briefcase':
      return (
        <>
          <rect x="2" y="7" width="20" height="14" rx="2" />
          <path d="M16 21V5a2 2 0 0 0-2-2h-4a2 2 0 0 0-2 2v16" />
        </>
      )
    case 'flag':
      return (
        <>
          <path d="M4 15s1-1 4-1 5 2 8 2 4-1 4-1V3s-1 1-4 1-5-2-8-2-4 1-4 1z" />
          <line x1="4" y1="22" x2="4" y2="15" />
        </>
      )
    case 'compass':
      return (
        <>
          <circle cx="12" cy="12" r="10" />
          <polygon points="16.24 7.76 14.12 14.12 7.76 16.24 9.88 9.88 16.24 7.76" />
        </>
      )
    case 'shield':
      return (
        <>
          <path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z" />
          <path d="m9 12 2 2 4-4" />
        </>
      )
    case 'wrench':
      return (
        <path d="M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.77-3.77a6 6 0 0 1-7.94 7.94l-6.91 6.91a2.12 2.12 0 0 1-3-3l6.91-6.91a6 6 0 0 1 7.94-7.94l-3.76 3.76z" />
      )
    case 'file-check':
      return (
        <>
          <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" />
          <polyline points="14 2 14 8 20 8" />
          <path d="m9 15 2 2 4-4" />
        </>
      )
    case 'building':
      return (
        <>
          <rect x="4" y="2" width="16" height="20" rx="2" />
          <path d="M9 22v-4h6v4" />
          <path d="M8 6h.01M16 6h.01M12 6h.01M12 10h.01M16 10h.01M8 10h.01M8 14h.01M12 14h.01M16 14h.01" />
        </>
      )
    case 'file-text':
      return (
        <>
          <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" />
          <polyline points="14 2 14 8 20 8" />
          <line x1="16" y1="13" x2="8" y2="13" />
          <line x1="16" y1="17" x2="8" y2="17" />
        </>
      )
    case 'plus':
      return (
        <>
          <circle cx="12" cy="12" r="10" />
          <line x1="12" y1="8" x2="12" y2="16" />
          <line x1="8" y1="12" x2="16" y2="12" />
        </>
      )
    case 'users':
      return (
        <>
          <path d="M17 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2" />
          <circle cx="9" cy="7" r="4" />
          <path d="M23 21v-2a4 4 0 0 0-3-3.87" />
          <path d="M16 3.13a4 4 0 0 1 0 7.75" />
        </>
      )
    case 'award':
      return (
        <>
          <circle cx="12" cy="8" r="6" />
          <path d="M15.477 12.89 17 22l-5-3-5 3 1.523-9.11" />
        </>
      )
    case 'user':
      return (
        <>
          <path d="M20 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2" />
          <circle cx="12" cy="7" r="4" />
        </>
      )
    case 'arrow-right':
      return (
        <>
          <line x1="5" y1="12" x2="19" y2="12" />
          <polyline points="12 5 19 12 12 19" />
        </>
      )
    case 'arrow-left':
      return (
        <>
          <line x1="19" y1="12" x2="5" y2="12" />
          <polyline points="12 19 5 12 12 5" />
        </>
      )
    case 'lock':
      return (
        <>
          <rect x="3" y="11" width="18" height="11" rx="2" />
          <path d="M7 11V7a5 5 0 0 1 10 0v4" />
        </>
      )
    case 'check-circle':
      return (
        <>
          <path d="M22 11.08V12a10 10 0 1 1-5.93-9.14" />
          <polyline points="22 4 12 14.01 9 11.01" />
        </>
      )
    case 'alert-circle':
      return (
        <>
          <circle cx="12" cy="12" r="10" />
          <line x1="12" y1="8" x2="12" y2="12" />
          <line x1="12" y1="16" x2="12.01" y2="16" />
        </>
      )
    case 'layers':
      return (
        <>
          <polygon points="12 2 2 7 12 12 22 7 12 2" />
          <polyline points="2 17 12 22 22 17" />
          <polyline points="2 12 12 17 22 12" />
        </>
      )
    case 'search':
      return (
        <>
          <circle cx="11" cy="11" r="8" />
          <line x1="21" y1="21" x2="16.65" y2="16.65" />
        </>
      )
    case 'settings':
      return (
        <>
          <circle cx="12" cy="12" r="3" />
          <path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z" />
        </>
      )
    case 'logout':
      return (
        <>
          <path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4" />
          <polyline points="16 17 21 12 16 7" />
          <line x1="21" y1="12" x2="9" y2="12" />
        </>
      )
    case 'clock':
      return (
        <>
          <circle cx="12" cy="12" r="10" />
          <polyline points="12 6 12 12 16 14" />
        </>
      )
  }
}
