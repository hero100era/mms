import { css } from 'remix/component'

const FONT_STACK =
  'system-ui, -apple-system, "Segoe UI", Roboto, Helvetica, Arial, sans-serif'
const MONO_STACK =
  'ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace'

/**
 * Shared MMS page container defining light/dark design tokens (ADR-0025).
 * Colors automatically adapt to OS light/dark preference and Forced Colors Mode.
 */
export const pageShellStyle = css({
  '--surface': '#f2f5f9',
  '--panel': '#ffffff',
  '--panel-subtle': '#f6f8fb',
  '--row-hover': '#eef3f8',
  '--ink': '#102030',
  '--muted': '#4c5c6c',
  '--line': '#d4dde7',
  '--line-strong': '#8fa0b2',
  '--navy': '#0c2340',
  '--navy-deep': '#07172b',
  '--teal': '#0e7c86',
  '--accent': '#0c5da8',
  '--accent-hover': '#094a88',
  '--accent-ink': '#ffffff',
  '--accent-soft': '#e8f1fa',
  '--success-bg': '#dcfce7',
  '--success-ink': '#14532d',
  '--success-line': '#86efac',
  '--warn-bg': '#fef3c7',
  '--warn-ink': '#78350f',
  '--warn-line': '#fcd34d',
  '--info-bg': '#dbeafe',
  '--info-ink': '#1e3a8a',
  '--info-line': '#93c5fd',
  '--danger-bg': '#fee2e2',
  '--danger-ink': '#7f1d1d',
  '--danger-line': '#fca5a5',
  '--neutral-bg': '#e2e8f0',
  '--neutral-ink': '#334155',
  '--neutral-line': '#cbd5e1',
  '--shadow-xs': '0 1px 2px rgba(12, 35, 64, 0.05)',
  '--shadow-sm': '0 2px 6px rgba(12, 35, 64, 0.06), 0 1px 2px rgba(12, 35, 64, 0.04)',
  '--shadow-md': '0 10px 26px -6px rgba(12, 35, 64, 0.14), 0 3px 8px -2px rgba(12, 35, 64, 0.06)',
  '@media (prefers-color-scheme: dark)': {
    '--surface': '#0b1118',
    '--panel': '#121b26',
    '--panel-subtle': '#182331',
    '--row-hover': '#202e3e',
    '--ink': '#e6edf3',
    '--muted': '#9cb0c4',
    '--line': '#273545',
    '--line-strong': '#485b70',
    '--navy': '#0f2947',
    '--navy-deep': '#081728',
    '--teal': '#38b2be',
    '--accent': '#5fa8ff',
    '--accent-hover': '#82bcff',
    '--accent-ink': '#081320',
    '--accent-soft': '#152b44',
    '--success-bg': '#133120',
    '--success-ink': '#86efac',
    '--success-line': '#22543d',
    '--warn-bg': '#36260b',
    '--warn-ink': '#fcd34d',
    '--warn-line': '#6b4710',
    '--info-bg': '#162b4a',
    '--info-ink': '#93c5fd',
    '--info-line': '#284b7e',
    '--danger-bg': '#3b1518',
    '--danger-ink': '#fca5a5',
    '--danger-line': '#7f1d1d',
    '--neutral-bg': '#222d3a',
    '--neutral-ink': '#cbd5e1',
    '--neutral-line': '#3c4c5f',
    '--shadow-xs': '0 1px 2px rgba(0, 0, 0, 0.28)',
    '--shadow-sm': '0 2px 8px rgba(0, 0, 0, 0.34)',
    '--shadow-md': '0 14px 32px -8px rgba(0, 0, 0, 0.52)',
  },
  '@media (forced-colors: active)': {
    '--surface': 'Canvas',
    '--panel': 'Canvas',
    '--panel-subtle': 'Canvas',
    '--row-hover': 'Canvas',
    '--ink': 'CanvasText',
    '--muted': 'GrayText',
    '--line': 'CanvasText',
    '--line-strong': 'CanvasText',
    '--accent': 'Highlight',
    '--accent-hover': 'Highlight',
    '--accent-ink': 'HighlightText',
    '--accent-soft': 'Canvas',
  },
  colorScheme: 'light dark',
  accentColor: 'var(--accent)',
  boxSizing: 'border-box',
  minHeight: '100dvh',
  maxWidth: '108rem',
  marginInline: 'auto',
  padding: '1.5rem clamp(1rem, 2.5vw, 3rem) 3.5rem',
  color: 'var(--ink)',
  fontFamily: FONT_STACK,
  fontSize: '0.95rem',
  lineHeight: 1.55,
  '& *, & *::before, & *::after': { boxSizing: 'border-box' },
  '& :where(a)': { color: 'var(--accent)' },
  '& :where(a, button, input, select, textarea, [tabindex]):focus-visible': {
    outline: '3px solid var(--accent)',
    outlineOffset: '2px',
  },
})

export const breadcrumbNavStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.5rem 0.9rem',
  marginBottom: '1rem',
  fontSize: '0.875rem',
  color: 'var(--muted)',
  '& a': {
    color: 'var(--accent)',
    textDecoration: 'none',
    fontWeight: 500,
    paddingBlock: '0.2rem',
  },
  '& a:hover': { textDecoration: 'underline' },
})

export const heroHeaderStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'flex-start',
  flexWrap: 'wrap',
  gap: '1rem',
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line)',
  borderTop: '3px solid var(--accent)',
  borderRadius: '14px',
  padding: '1.4rem 1.6rem',
  marginBottom: '1.5rem',
  boxShadow: 'var(--shadow-sm)',
})

export const heroTitleStyle = css({
  margin: 0,
  fontSize: 'clamp(1.4rem, 1.15rem + 0.9vw, 1.75rem)',
  lineHeight: 1.2,
  letterSpacing: '-0.02em',
  textWrap: 'balance',
})

export const heroSubtitleStyle = css({
  margin: '0.35rem 0 0',
  color: 'var(--muted)',
  fontSize: '0.95rem',
  maxWidth: '64ch',
  textWrap: 'pretty',
})

export const actionGroupStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.65rem',
  alignItems: 'center',
})

export const primaryLinkButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minBlockSize: '38px',
  backgroundColor: 'var(--accent)',
  color: 'var(--accent-ink)',
  border: '1px solid transparent',
  textDecoration: 'none',
  padding: '0.5rem 1.05rem',
  borderRadius: '8px',
  fontFamily: 'inherit',
  fontWeight: 600,
  fontSize: '0.9rem',
  whiteSpace: 'nowrap',
  cursor: 'pointer',
  boxShadow: 'var(--shadow-xs)',
  transition: 'background-color 120ms ease, box-shadow 120ms ease, transform 80ms ease',
  '&:hover:not(:disabled)': {
    backgroundColor: 'var(--accent-hover)',
    boxShadow: 'var(--shadow-sm)',
  },
  '&:active:not(:disabled)': { transform: 'translateY(1px)' },
})

export const secondaryLinkButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minBlockSize: '38px',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  border: '1px solid var(--line-strong)',
  textDecoration: 'none',
  padding: '0.5rem 1rem',
  borderRadius: '8px',
  fontFamily: 'inherit',
  fontWeight: 600,
  fontSize: '0.9rem',
  whiteSpace: 'nowrap',
  cursor: 'pointer',
  boxShadow: 'var(--shadow-xs)',
  transition: 'background-color 120ms ease, border-color 120ms ease, transform 80ms ease',
  '&:hover:not(:disabled)': {
    backgroundColor: 'var(--row-hover)',
    borderColor: 'var(--accent)',
  },
  '&:active:not(:disabled)': { transform: 'translateY(1px)' },
})

export const panelCardStyle = css({
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line)',
  borderRadius: '12px',
  padding: '1.35rem 1.5rem',
  marginBottom: '1.5rem',
  boxShadow: 'var(--shadow-xs)',
})

export const navCardGridStyle = css({
  listStyle: 'none',
  margin: 0,
  padding: 0,
  display: 'grid',
  gap: '0.85rem',
  gridTemplateColumns: 'repeat(auto-fit, minmax(240px, 1fr))',
})

export const navCardStyle = css({
  padding: '1rem 1.1rem',
  borderRadius: '10px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.3rem',
  transition: 'border-color 140ms ease, background-color 140ms ease, box-shadow 140ms ease, transform 120ms ease',
  '&:hover': {
    borderColor: 'var(--accent)',
    backgroundColor: 'var(--panel)',
    boxShadow: 'var(--shadow-sm)',
    transform: 'translateY(-1px)',
  },
})

export const navCardLinkStyle = css({
  color: 'var(--accent)',
  fontWeight: 600,
  fontSize: '0.96rem',
  textDecoration: 'none',
  '&:hover': { textDecoration: 'underline' },
})

export const navCardDescriptionStyle = css({
  margin: 0,
  color: 'var(--muted)',
  fontSize: '0.86rem',
  lineHeight: 1.45,
})

export const kpiGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(11rem, 1fr))',
  gap: '0.9rem',
  marginBottom: '1.5rem',
})

export const kpiCardStyle = css({
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line)',
  borderRadius: '10px',
  padding: '0.9rem 1.1rem',
})

export const kpiLabelStyle = css({
  margin: 0,
  fontSize: '0.78rem',
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
  color: 'var(--muted)',
  fontWeight: 600,
})

export const kpiValueStyle = css({
  margin: '0.25rem 0 0',
  fontSize: '1.35rem',
  fontWeight: 700,
  fontVariantNumeric: 'tabular-nums',
  color: 'var(--ink)',
})

export const sectionHeaderRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  gap: '0.5rem',
  marginBottom: '0.9rem',
})

export const sectionTitleStyle = css({
  margin: 0,
  fontSize: '1.1rem',
  fontWeight: 700,
  display: 'flex',
  alignItems: 'center',
  gap: '0.5rem',
})

export const countPillStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  padding: '0.1rem 0.55rem',
  borderRadius: '999px',
  fontSize: '0.78rem',
  fontWeight: 600,
  fontVariantNumeric: 'tabular-nums',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--muted)',
  border: '1px solid var(--line)',
})

export const tableRegionStyle = css({
  overflowX: 'auto',
  maxInlineSize: '100%',
  containerType: 'inline-size',
  border: '1px solid var(--line)',
  borderRadius: '8px',
  backgroundColor: 'var(--panel)',
})

export const dataTableStyle = css({
  width: '100%',
  borderCollapse: 'separate',
  borderSpacing: 0,
  textAlign: 'left',
  fontSize: '0.9rem',
  fontVariantNumeric: 'tabular-nums',
})

export const tableCaptionStyle = css({
  textAlign: 'left',
  padding: '0.6rem 0.9rem',
  fontSize: '0.82rem',
  color: 'var(--muted)',
  backgroundColor: 'var(--panel-subtle)',
  borderBottom: '1px solid var(--line)',
})

export const tableHeadStyle = css({
  position: 'sticky',
  insetBlockStart: 0,
  zIndex: 1,
  backgroundColor: 'var(--panel-subtle)',
})

export const tableThStyle = css({
  padding: '0.65rem 0.85rem',
  fontSize: '0.78rem',
  textTransform: 'uppercase',
  letterSpacing: '0.03em',
  color: 'var(--muted)',
  fontWeight: 700,
  borderBottom: '1px solid var(--line)',
  whiteSpace: 'nowrap',
})

export const tableTrStyle = css({
  '&:hover': { backgroundColor: 'var(--row-hover)' },
  '&:last-child td': { borderBottom: 'none' },
})

export const tableTdStyle = css({
  padding: '0.7rem 0.85rem',
  verticalAlign: 'top',
  borderBottom: '1px solid var(--line)',
})

export const tableTdBoldStyle = css({
  padding: '0.7rem 0.85rem',
  verticalAlign: 'top',
  fontWeight: 600,
  borderBottom: '1px solid var(--line)',
})

export const subMetaStyle = css({
  display: 'block',
  marginTop: '0.15rem',
  fontSize: '0.8rem',
  fontWeight: 400,
  color: 'var(--muted)',
})

export const monoTextStyle = css({
  fontFamily: MONO_STACK,
  fontSize: '0.85em',
})

export const emptyStateStyle = css({
  padding: '2rem 1.25rem',
  border: '1px dashed var(--line-strong)',
  borderRadius: '8px',
  textAlign: 'center',
  color: 'var(--muted)',
  backgroundColor: 'var(--panel-subtle)',
})

export const mutedNoteStyle = css({
  margin: 0,
  color: 'var(--muted)',
  fontStyle: 'italic',
  fontSize: '0.9rem',
})

export const alertBannerStyle = css({
  padding: '0.8rem 1rem',
  borderRadius: '8px',
  marginBottom: '1rem',
  fontWeight: 500,
  border: '1px solid var(--danger-line)',
  backgroundColor: 'var(--danger-bg)',
  color: 'var(--danger-ink)',
})

export const successBannerStyle = css({
  padding: '0.8rem 1rem',
  borderRadius: '8px',
  marginBottom: '1rem',
  fontWeight: 500,
  border: '1px solid var(--success-line)',
  backgroundColor: 'var(--success-bg)',
  color: 'var(--success-ink)',
})

const badgeBase = {
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.35rem',
  padding: '0.2rem 0.6rem',
  borderRadius: '999px',
  fontSize: '0.78rem',
  fontWeight: 600,
  whiteSpace: 'nowrap' as const,
  borderWidth: '1px',
  borderStyle: 'solid',
}

export const badgeToneStyles = {
  success: css({
    ...badgeBase,
    backgroundColor: 'var(--success-bg)',
    color: 'var(--success-ink)',
    borderColor: 'var(--success-line)',
  }),
  warn: css({
    ...badgeBase,
    backgroundColor: 'var(--warn-bg)',
    color: 'var(--warn-ink)',
    borderColor: 'var(--warn-line)',
  }),
  info: css({
    ...badgeBase,
    backgroundColor: 'var(--info-bg)',
    color: 'var(--info-ink)',
    borderColor: 'var(--info-line)',
  }),
  danger: css({
    ...badgeBase,
    backgroundColor: 'var(--danger-bg)',
    color: 'var(--danger-ink)',
    borderColor: 'var(--danger-line)',
  }),
  neutral: css({
    ...badgeBase,
    backgroundColor: 'var(--neutral-bg)',
    color: 'var(--neutral-ink)',
    borderColor: 'var(--neutral-line)',
  }),
}

export const compactActionLinkStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  minBlockSize: '28px',
  padding: '0.25rem 0.65rem',
  border: '1px solid var(--accent)',
  color: 'var(--accent)',
  backgroundColor: 'var(--accent-soft)',
  borderRadius: '6px',
  textDecoration: 'none',
  fontSize: '0.84rem',
  fontWeight: 600,
  whiteSpace: 'nowrap',
  '&:hover': {
    backgroundColor: 'var(--accent)',
    color: 'var(--accent-ink)',
  },
})

export const compactSecondaryButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minBlockSize: '32px',
  padding: '0.35rem 0.75rem',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  border: '1px solid var(--line-strong)',
  borderRadius: '6px',
  fontFamily: 'inherit',
  fontSize: '0.84rem',
  fontWeight: 600,
  whiteSpace: 'nowrap',
  cursor: 'pointer',
  '&:hover:not(:disabled)': { backgroundColor: 'var(--row-hover)' },
})

export const compactDangerButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minBlockSize: '32px',
  padding: '0.35rem 0.75rem',
  backgroundColor: 'var(--danger-bg)',
  color: 'var(--danger-ink)',
  border: '1px solid var(--danger-line)',
  borderRadius: '6px',
  fontFamily: 'inherit',
  fontSize: '0.84rem',
  fontWeight: 600,
  whiteSpace: 'nowrap',
  cursor: 'pointer',
  '&:hover:not(:disabled)': { filter: 'brightness(0.95)' },
})

export const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(15rem, 1fr))',
  gap: '1rem',
  marginBlockEnd: '1rem',
})

export const fieldGroupStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.35rem',
  marginBlockEnd: '1rem',
})

export const fieldLabelStyle = css({
  fontSize: '0.88rem',
  fontWeight: 600,
  color: 'var(--ink)',
})

export const inputFieldStyle = css({
  width: '100%',
  minBlockSize: '44px',
  padding: '0.55rem 0.8rem',
  borderRadius: '8px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontFamily: 'inherit',
  fontSize: 'max(1rem, 1em)',
  lineHeight: 1.4,
  transition: 'border-color 120ms ease, box-shadow 120ms ease, background-color 120ms ease',
  '&:hover:not(:focus):not(:disabled):not(:user-invalid)': {
    borderColor: 'var(--accent)',
  },
  '&:focus-visible': {
    borderColor: 'var(--accent)',
    boxShadow: '0 0 0 3px var(--accent-soft)',
    outline: '2px solid transparent',
  },
  '&:user-invalid': {
    borderColor: 'var(--danger-line)',
    backgroundColor: 'var(--danger-bg)',
  },
})

export const hintTextStyle = css({
  margin: 0,
  fontSize: '0.84rem',
  color: 'var(--muted)',
})
