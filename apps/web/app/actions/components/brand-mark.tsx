import type { Handle } from 'remix/component'
import { css } from 'remix/component'

export interface BrandMarkProps {
  size?: 'sm' | 'md' | 'lg'
  inverted?: boolean
  showSubtitle?: boolean
  href?: string
}

const sizeMap = {
  sm: { box: '30px', svg: 18, title: '0.96rem' },
  md: { box: '36px', svg: 22, title: '1.08rem' },
  lg: { box: '44px', svg: 26, title: '1.25rem' },
} as const

/**
 * Maritime Management System geometric emblem and optional wordmark.
 * Inline SVG keeps CSP strict (zero external image/font requests).
 */
export function BrandMark(handle: Handle<BrandMarkProps>) {
  return () => {
    let { size = 'md', inverted = false, showSubtitle = false, href } = handle.props
    let dims = sizeMap[size]

    let content = (
      <span mix={brandWrapStyle}>
        <span
          aria-hidden="true"
          mix={[
            emblemBoxStyle,
            inverted ? emblemInvertedStyle : emblemDefaultStyle,
            size === 'sm' ? boxSmStyle : size === 'lg' ? boxLgStyle : boxMdStyle,
          ]}
        >
          <svg
            width={dims.svg}
            height={dims.svg}
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            strokeWidth={1.85}
            strokeLinecap="round"
            strokeLinejoin="round"
            mix={svgBlockStyle}
          >
            {/* Stylized compass rose over horizon wave */}
            <circle cx="12" cy="10" r="6.25" />
            <path d="M12 5.25L13.6 9.1L12 10L10.4 9.1Z" fill="currentColor" stroke="none" />
            <path d="M12 14.75L10.4 10.9L12 10L13.6 10.9Z" opacity={0.55} />
            <path d="M4.5 19.25C6.2 17.9 8.1 17.9 9.75 19.25C11.4 20.6 12.6 20.6 14.25 19.25C15.9 17.9 17.8 17.9 19.5 19.25" />
          </svg>
        </span>
        <span mix={wordmarkStackStyle}>
          <span
            mix={[
              wordmarkTitleStyle,
              inverted ? textInvertedStyle : textDefaultStyle,
              size === 'sm' ? titleSmStyle : size === 'lg' ? titleLgStyle : titleMdStyle,
            ]}
          >
            MMS
          </span>
          {showSubtitle ? (
            <span mix={[wordmarkSubStyle, inverted ? subInvertedStyle : subDefaultStyle]}>
              Marine Management System
            </span>
          ) : null}
        </span>
      </span>
    )

    if (href) {
      return (
        <a href={href} mix={brandLinkStyle} aria-label="MMS — Marine Management System home">
          {content}
        </a>
      )
    }

    return content
  }
}

const brandLinkStyle = css({
  textDecoration: 'none',
  display: 'inline-flex',
  alignItems: 'center',
  borderRadius: '8px',
  padding: '0.15rem 0.25rem',
  marginInlineStart: '-0.25rem',
  transition: 'opacity 120ms ease',
  '&:hover': { opacity: 0.88 },
})

const brandWrapStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.65rem',
  minWidth: 0,
})

const emblemBoxStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  borderRadius: '9px',
  flexShrink: 0,
  border: '1px solid transparent',
  '@media (forced-colors: active)': {
    borderColor: 'CanvasText',
    backgroundColor: 'Canvas',
    color: 'CanvasText',
  },
})

const boxSmStyle = css({ inlineSize: '30px', blockSize: '30px', borderRadius: '8px' })
const boxMdStyle = css({ inlineSize: '36px', blockSize: '36px', borderRadius: '10px' })
const boxLgStyle = css({ inlineSize: '44px', blockSize: '44px', borderRadius: '12px' })

const emblemDefaultStyle = css({
  background: 'linear-gradient(135deg, var(--navy) 0%, var(--accent) 100%)',
  color: '#ffffff',
  boxShadow: '0 2px 8px rgba(12, 35, 64, 0.22)',
  '@media (prefers-color-scheme: dark)': {
    background: 'linear-gradient(135deg, #1b4d82 0%, #0e7c86 100%)',
    boxShadow: '0 2px 10px rgba(0, 0, 0, 0.4)',
  },
})

const emblemInvertedStyle = css({
  backgroundColor: 'rgba(255, 255, 255, 0.14)',
  borderColor: 'rgba(255, 255, 255, 0.28)',
  color: '#ffffff',
})

const svgBlockStyle = css({ display: 'block' })

const wordmarkStackStyle = css({
  display: 'flex',
  flexDirection: 'column',
  lineHeight: 1.15,
  minWidth: 0,
})

const wordmarkTitleStyle = css({
  fontWeight: 800,
  letterSpacing: '-0.02em',
})

const titleSmStyle = css({ fontSize: '0.96rem' })
const titleMdStyle = css({ fontSize: '1.08rem' })
const titleLgStyle = css({ fontSize: '1.25rem' })

const wordmarkSubStyle = css({
  fontSize: '0.74rem',
  fontWeight: 500,
  letterSpacing: '0.01em',
  whiteSpace: 'nowrap',
})

const textDefaultStyle = css({ color: 'var(--ink)' })
const textInvertedStyle = css({ color: '#f8fafc' })
const subDefaultStyle = css({ color: 'var(--muted)' })
const subInvertedStyle = css({ color: 'rgba(226, 232, 240, 0.82)' })
