import { css } from 'remix/component'

export const visuallyHiddenStyle = css({
  position: 'absolute',
  clipPath: 'inset(50%)',
  overflow: 'hidden',
  width: '1px',
  height: '1px',
  margin: '-1px',
  padding: 0,
  border: 0,
  whiteSpace: 'nowrap',
})

export const overviewHeroStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'flex-start',
  flexWrap: 'wrap',
  gap: '1rem',
  paddingBottom: '1rem',
  borderBottom: '1px solid var(--line)',
})

export const overviewTitleGroupStyle = css({
  minInlineSize: 0,
  flex: '1 1 20rem',
})

export const overviewTitleRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: '0.55rem',
  marginBottom: '0.35rem',
})

export const templateCodeBadgeStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  padding: '0.2rem 0.6rem',
  borderRadius: '6px',
  backgroundColor: 'var(--accent-soft)',
  color: 'var(--accent)',
  border: '1px solid var(--accent)',
  fontFamily: 'ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace',
  fontSize: '0.84rem',
  fontWeight: 700,
  letterSpacing: '0.02em',
})

export const overviewHeadingStyle = css({
  margin: 0,
  fontSize: '1.25rem',
  lineHeight: 1.3,
  fontWeight: 700,
  color: 'var(--ink)',
})

export const overviewDescStyle = css({
  margin: '0.25rem 0 0',
  color: 'var(--muted)',
  fontSize: '0.9rem',
})

export const metaChipStripStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.45rem 1.25rem',
  marginTop: '0.7rem',
  fontSize: '0.84rem',
  color: 'var(--muted)',
})

export const versionMetaStripStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.45rem 1.25rem',
  fontSize: '0.84rem',
  color: 'var(--muted)',
})

export const metaChipItemStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.35rem',
})

export const metaChipLabelStyle = css({
  color: 'var(--muted)',
  fontWeight: 600,
})

export const metaChipValueStyle = css({
  color: 'var(--ink)',
  fontWeight: 600,
})

export const statsStripStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(9.5rem, 1fr))',
  gap: '0.75rem',
  marginBlock: '1rem',
})

export const statTileStyle = css({
  padding: '0.7rem 0.9rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

export const statLabelStyle = css({
  fontSize: '0.74rem',
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
  fontWeight: 700,
  color: 'var(--muted)',
})

export const statValueRowStyle = css({
  display: 'flex',
  alignItems: 'baseline',
  gap: '0.45rem',
  marginTop: '0.2rem',
})

export const statNumberStyle = css({
  fontSize: '1.25rem',
  fontWeight: 700,
  fontVariantNumeric: 'tabular-nums',
  color: 'var(--ink)',
  lineHeight: 1.2,
})

export const statSubStyle = css({
  fontSize: '0.78rem',
  color: 'var(--muted)',
})

export const versionBarStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.65rem',
  padding: '0.85rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

export const versionBarTopStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  gap: '0.65rem',
})

export const versionPillRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: '0.45rem',
})

export const versionTabBase = {
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.4rem',
  minBlockSize: '34px',
  padding: '0.3rem 0.75rem',
  borderRadius: '999px',
  fontSize: '0.84rem',
  fontWeight: 600,
  textDecoration: 'none',
  borderWidth: '1px',
  borderStyle: 'solid',
}

export const versionTabStyle = css({
  ...versionTabBase,
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  borderColor: 'var(--line-strong)',
  '&:hover': { backgroundColor: 'var(--row-hover)' },
})

export const versionTabActiveStyle = css({
  ...versionTabBase,
  backgroundColor: 'var(--accent-soft)',
  color: 'var(--accent)',
  borderColor: 'var(--accent)',
  fontWeight: 700,
})

export const versionNoticeBase = {
  display: 'flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: '0.4rem 0.65rem',
  padding: '0.55rem 0.8rem',
  borderRadius: '7px',
  fontSize: '0.84rem',
  borderWidth: '1px',
  borderStyle: 'solid',
}

export const lockedBannerStyle = css({
  ...versionNoticeBase,
  backgroundColor: 'var(--warn-bg)',
  color: 'var(--warn-ink)',
  borderColor: 'var(--warn-line)',
})

export const draftBannerStyle = css({
  ...versionNoticeBase,
  backgroundColor: 'var(--info-bg)',
  color: 'var(--info-ink)',
  borderColor: 'var(--info-line)',
})

export const disclosureStyle = css({
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  '&[open] > summary svg': {
    transform: 'rotate(0deg)',
  },
  '&::details-content': {
    overflow: 'clip',
    contain: 'layout',
  },
  '@media (prefers-reduced-motion: no-preference)': {
    '&::details-content': {
      interpolateSize: 'allow-keywords',
      transition: 'block-size 0.22s ease, content-visibility 0.22s allow-discrete',
    },
    '&:not([open])::details-content': {
      blockSize: 0,
    },
  },
})

export const disclosureTopMarginStyle = css({
  marginTop: '1rem',
})

export const disclosureSummaryStyle = css({
  listStyle: 'none',
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  gap: '0.5rem',
  minBlockSize: '40px',
  padding: '0.55rem 0.85rem',
  borderRadius: '8px',
  cursor: 'pointer',
  fontWeight: 600,
  fontSize: '0.88rem',
  color: 'var(--ink)',
  userSelect: 'none',
  '&::-webkit-details-marker': { display: 'none' },
  '&:hover': { backgroundColor: 'var(--row-hover)' },
})

export const disclosureSummaryLeftStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.45rem',
  minInlineSize: 0,
})

export const chevronIconStyle = css({
  flexShrink: 0,
  color: 'var(--muted)',
  transform: 'rotate(-90deg)',
  '@media (prefers-reduced-motion: no-preference)': {
    transition: 'transform 0.18s ease',
  },
})

export const disclosureBodyStyle = css({
  padding: '0.85rem 1rem 1rem',
  borderTop: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
  borderBottomLeftRadius: '8px',
  borderBottomRightRadius: '8px',
})

export const inlineDisclosureStyle = css({
  marginTop: '0.55rem',
  borderRadius: '7px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  '&[open] > summary svg': {
    transform: 'rotate(0deg)',
  },
})

export const inlineDisclosureSummaryStyle = css({
  listStyle: 'none',
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.4rem',
  minBlockSize: '32px',
  padding: '0.28rem 0.65rem',
  borderRadius: '7px',
  cursor: 'pointer',
  fontSize: '0.8rem',
  fontWeight: 600,
  color: 'var(--accent)',
  userSelect: 'none',
  '&::-webkit-details-marker': { display: 'none' },
  '&:hover': { backgroundColor: 'var(--row-hover)' },
})

export const inlineDisclosureBodyStyle = css({
  padding: '0.75rem',
  borderTop: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
  borderBottomLeftRadius: '7px',
  borderBottomRightRadius: '7px',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.75rem',
})

export const sectionCardStyle = css({
  border: '1px solid var(--line)',
  borderRadius: '10px',
  backgroundColor: 'var(--panel)',
  overflow: 'hidden',
})

export const sectionCardHeaderStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'flex-start',
  flexWrap: 'wrap',
  gap: '0.75rem',
  padding: '0.95rem 1.15rem',
  backgroundColor: 'var(--panel-subtle)',
  borderBottom: '1px solid var(--line)',
})

export const sectionTitleLeftStyle = css({
  display: 'flex',
  alignItems: 'flex-start',
  gap: '0.7rem',
  minInlineSize: 0,
  flex: '1 1 20rem',
})

export const sectionNumBadgeStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minInlineSize: '1.85rem',
  blockSize: '1.85rem',
  paddingInline: '0.45rem',
  borderRadius: '999px',
  backgroundColor: 'var(--accent)',
  color: 'var(--accent-ink)',
  fontSize: '0.82rem',
  fontWeight: 700,
  fontVariantNumeric: 'tabular-nums',
  flexShrink: 0,
  marginTop: '0.05rem',
})

export const sectionHeadingTextStyle = css({
  margin: 0,
  fontSize: '1.02rem',
  fontWeight: 700,
  color: 'var(--ink)',
  lineHeight: 1.35,
  display: 'flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: '0.45rem',
})

export const sectionDescTextStyle = css({
  margin: '0.2rem 0 0',
  fontSize: '0.85rem',
  color: 'var(--muted)',
  lineHeight: 1.4,
})

export const sectionScopeBarStyle = css({
  padding: '0.65rem 1.15rem',
  borderBottom: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.45rem',
})

export const sectionCardBodyStyle = css({
  padding: '0.95rem 1.15rem 1.1rem',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.9rem',
})

export const sectionListStackStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '1.1rem',
})

export const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(12.5rem, 1fr))',
  gap: '0.8rem',
  marginBottom: '0.9rem',
  alignItems: 'end',
})

export const previewFormGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(14rem, 1.8fr) minmax(9rem, 0.9fr) auto',
  gap: '0.75rem',
  alignItems: 'end',
  '@media (max-width: 720px)': {
    gridTemplateColumns: '1fr',
  },
})

export const stackedFormStyle = css({ display: 'flex', flexDirection: 'column', gap: '0.7rem' })

export const inlineFormStyle = css({
  display: 'inline-flex',
  gap: '0.45rem',
  flexWrap: 'wrap',
  alignItems: 'center',
})

export const builderRowGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(8.5rem, 1fr))',
  gap: '0.55rem',
  alignItems: 'end',
})

export const builderBoxStyle = css({
  padding: '0.65rem 0.75rem',
  borderRadius: '7px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

export const builderBoxTitleStyle = css({
  fontSize: '0.76rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
  color: 'var(--muted)',
  marginBottom: '0.45rem',
})

export const labelStyle = css({
  display: 'block',
  fontSize: '0.8rem',
  fontWeight: 600,
  color: 'var(--ink)',
  marginBottom: '0.25rem',
})

export const compactLabelStyle = css({
  display: 'block',
  fontSize: '0.74rem',
  fontWeight: 600,
  color: 'var(--muted)',
  marginBottom: '0.2rem',
})

export const inputStyle = css({
  width: '100%',
  minBlockSize: '38px',
  padding: '0.42rem 0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontFamily: 'inherit',
  fontSize: '0.88rem',
  lineHeight: 1.4,
  '@media (pointer: coarse)': {
    minBlockSize: '44px',
  },
})

export const compactInputStyle = css({
  width: '100%',
  minBlockSize: '34px',
  padding: '0.32rem 0.55rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontFamily: 'inherit',
  fontSize: '0.82rem',
  lineHeight: 1.35,
  '@media (pointer: coarse)': {
    minBlockSize: '40px',
  },
})

export const metaTextStyle = css({ fontSize: '0.84rem', color: 'var(--muted)' })

export const previewSummaryTextStyle = css({
  margin: '0.85rem 0 0.55rem',
  fontSize: '0.84rem',
  color: 'var(--muted)',
})

export const sectionTitleBodyStyle = css({ minInlineSize: 0 })

export const itemCellContentStyle = css({
  fontWeight: 500,
  color: 'var(--ink)',
  lineHeight: 1.45,
})

export const itemDescriptionStyle = css({
  marginTop: '0.22rem',
  fontSize: '0.82rem',
  color: 'var(--muted)',
  lineHeight: 1.4,
})

export const itemMetaGroupStyle = css({
  marginTop: '0.45rem',
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.35rem',
})

export const itemMetaGroupLabelStyle = css({
  fontSize: '0.74rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.03em',
  color: 'var(--muted)',
  marginInlineEnd: '0.15rem',
})

export const pillRemoveFormStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  marginInlineStart: '0.15rem',
})

export const pillRemoveButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minInlineSize: '20px',
  minBlockSize: '20px',
  padding: '0 0.2rem',
  border: 'none',
  borderRadius: '999px',
  backgroundColor: 'transparent',
  color: 'inherit',
  fontFamily: 'inherit',
  fontSize: '0.95rem',
  fontWeight: 700,
  lineHeight: 1,
  cursor: 'pointer',
  opacity: 0.78,
  '&:hover': {
    opacity: 1,
    backgroundColor: 'var(--row-hover)',
  },
})

export const itemIdentityCellStyle = css({
  padding: '0.7rem 0.85rem',
  verticalAlign: 'top',
  borderBottom: '1px solid var(--line)',
  fontWeight: 600,
  whiteSpace: 'nowrap',
})

export const itemIdentityStackStyle = css({
  display: 'inline-flex',
  flexDirection: 'column',
  alignItems: 'flex-start',
  gap: '0.25rem',
})

export const itemNumberTextStyle = css({
  fontFamily: 'ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace',
  fontSize: '0.82rem',
  color: 'var(--muted)',
})

export const itemCodePillStyle = css({
  display: 'inline-block',
  padding: '0.12rem 0.45rem',
  borderRadius: '5px',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
  fontFamily: 'ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace',
  fontSize: '0.78rem',
  fontWeight: 600,
  color: 'var(--ink)',
})

export const mutedRowStyle = css({
  opacity: 0.76,
})

export const activeWorkflowRowStyle = css({
  backgroundColor: 'var(--accent-soft)',
})

export const fullWidthButtonStyle = css({ width: '100%' })

export const anchorListStyle = css({
  listStyle: 'none',
  margin: 0,
  padding: 0,
  display: 'flex',
  flexDirection: 'column',
  gap: '0.2rem',
})

export const anchorLinkStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
  padding: '0.4rem 0.6rem',
  borderRadius: '6px',
  textDecoration: 'none',
  fontSize: '0.84rem',
  fontWeight: 500,
  color: 'var(--ink)',
  '&:hover': { backgroundColor: 'var(--row-hover)' },
})

export const anchorLabelTruncateStyle = css({
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  whiteSpace: 'nowrap',
  minInlineSize: 0,
})

export const stackedCardTableMixin = {
  '@container (inline-size < 580px)': {
    '& thead': {
      display: 'none',
    },
    '& tbody, & tr, & th, & td': {
      display: 'block',
      width: '100%',
    },
    '& tr': {
      marginBlockEnd: '0.85rem',
      border: '1px solid var(--line)',
      borderRadius: '8px',
      padding: '0.35rem 0.55rem',
      backgroundColor: 'var(--panel)',
    },
    '& tbody th[scope="row"]': {
      borderBottom: '1px solid var(--line)',
      padding: '0.5rem 0.35rem',
    },
    '& tbody td': {
      borderBottom: '1px solid var(--line)',
      padding: '0.5rem 0.35rem',
    },
    '& tbody td:last-child': {
      borderBottom: 'none',
    },
    '& tbody td::before': {
      display: 'block',
      fontSize: '0.72rem',
      fontWeight: 700,
      textTransform: 'uppercase',
      letterSpacing: '0.03em',
      color: 'var(--muted)',
      marginBottom: '0.18rem',
    },
  },
}

export const previewTableStyle = css({
  ...stackedCardTableMixin,
  '@container (inline-size < 580px)': {
    ...stackedCardTableMixin['@container (inline-size < 580px)'],
    '--label-2': '"Item"',
    '--label-3': '"Status"',
    '--label-4': '"Evaluation Reason"',
    '& tbody td:nth-child(2)::before': { content: 'var(--label-2)' },
    '& tbody td:nth-child(3)::before': { content: 'var(--label-3)' },
    '& tbody td:nth-child(4)::before': { content: 'var(--label-4)' },
  },
})

export const itemsTableStyle = css({
  ...stackedCardTableMixin,
  '@container (inline-size < 580px)': {
    ...stackedCardTableMixin['@container (inline-size < 580px)'],
    '--label-2': '"Checklist Content"',
    '--label-3': '"Rule Ref"',
    '--label-4': '"Requirement"',
    '--label-5': '"Actions"',
    '& tbody td:nth-child(2)::before': { content: 'var(--label-2)' },
    '& tbody td:nth-child(3)::before': { content: 'var(--label-3)' },
    '& tbody td:nth-child(4)::before': { content: 'var(--label-4)' },
    '& tbody td:nth-child(5)::before': { content: 'var(--label-5)' },
  },
})

export const workflowTableStyle = css({
  ...stackedCardTableMixin,
  '@container (inline-size < 580px)': {
    ...stackedCardTableMixin['@container (inline-size < 580px)'],
    '--label-2': '"Name"',
    '--label-3': '"Job Type"',
    '--label-4': '"Countersign"',
    '--label-5': '"Review"',
    '--label-6': '"Release Action"',
    '--label-7': '"KPI Days"',
    '--label-8': '"Actions"',
    '& tbody td:nth-child(2)::before': { content: 'var(--label-2)' },
    '& tbody td:nth-child(3)::before': { content: 'var(--label-3)' },
    '& tbody td:nth-child(4)::before': { content: 'var(--label-4)' },
    '& tbody td:nth-child(5)::before': { content: 'var(--label-5)' },
    '& tbody td:nth-child(6)::before': { content: 'var(--label-6)' },
    '& tbody td:nth-child(7)::before': { content: 'var(--label-7)' },
    '& tbody td:nth-child(8)::before': { content: 'var(--label-8)' },
  },
})
