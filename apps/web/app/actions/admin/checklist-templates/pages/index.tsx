import { SHIP_CONDITION_OPERATORS, SHIP_CONDITION_TYPE_GROUPS } from '../../condition-types.ts'
import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  ClassNotationCatalogRow,
  EquipmentTypeRow,
  ChecklistTemplateRow,
  ReportWorkflowTypeRow,
  ShipRow,
  SpaceTypeRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'

import { routes } from '../../../../routes.ts'
import { roleLabel } from '../../../roles.ts'
import { AdminQuickNavBar } from '../../components/admin-shell.tsx'
import {
  actionGroupStyle,
  badgeToneStyles,
  compactDangerButtonStyle,
  compactSecondaryButtonStyle,
  countPillStyle,
  dataTableStyle,
  emptyStateStyle,
  monoTextStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../../theme.ts'
import {
  RailSectionNav,
  TwoColumnWorkspace,
  railCardHeaderStyle,
  railCardStyle,
  railCardTitleStyle,
  workspaceHeaderStyle,
  workspaceHeaderTitleRowStyle,
  workspaceSubtitleStyle,
  workspaceTitleStyle,
  type RailNavItem,
} from '../../../components/two-column-workspace.tsx'

const CONDITION_OPERATORS = SHIP_CONDITION_OPERATORS
const PARTICULAR_DATA_TYPES = ['text', 'decimal', 'integer', 'boolean', 'date', 'selection'] as const

const visuallyHiddenStyle = css({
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

const overviewHeroStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'flex-start',
  flexWrap: 'wrap',
  gap: '1rem',
  paddingBottom: '1rem',
  borderBottom: '1px solid var(--line)',
})

const overviewTitleGroupStyle = css({
  minInlineSize: 0,
  flex: '1 1 20rem',
})

const overviewTitleRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: '0.55rem',
  marginBottom: '0.35rem',
})

const templateCodeBadgeStyle = css({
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

const overviewHeadingStyle = css({
  margin: 0,
  fontSize: '1.25rem',
  lineHeight: 1.3,
  fontWeight: 700,
  color: 'var(--ink)',
})

const overviewDescStyle = css({
  margin: '0.25rem 0 0',
  color: 'var(--muted)',
  fontSize: '0.9rem',
})

const metaChipStripStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.45rem 1.25rem',
  marginTop: '0.7rem',
  fontSize: '0.84rem',
  color: 'var(--muted)',
})

const versionMetaStripStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.45rem 1.25rem',
  fontSize: '0.84rem',
  color: 'var(--muted)',
})

const metaChipItemStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.35rem',
})

const metaChipLabelStyle = css({
  color: 'var(--muted)',
  fontWeight: 600,
})

const metaChipValueStyle = css({
  color: 'var(--ink)',
  fontWeight: 600,
})

const statsStripStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(9.5rem, 1fr))',
  gap: '0.75rem',
  marginBlock: '1rem',
})

const statTileStyle = css({
  padding: '0.7rem 0.9rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

const statLabelStyle = css({
  fontSize: '0.74rem',
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
  fontWeight: 700,
  color: 'var(--muted)',
})

const statValueRowStyle = css({
  display: 'flex',
  alignItems: 'baseline',
  gap: '0.45rem',
  marginTop: '0.2rem',
})

const statNumberStyle = css({
  fontSize: '1.25rem',
  fontWeight: 700,
  fontVariantNumeric: 'tabular-nums',
  color: 'var(--ink)',
  lineHeight: 1.2,
})

const statSubStyle = css({
  fontSize: '0.78rem',
  color: 'var(--muted)',
})

const versionBarStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.65rem',
  padding: '0.85rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

const versionBarTopStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  gap: '0.65rem',
})

const versionPillRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: '0.45rem',
})

const versionTabBase = {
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

const versionTabStyle = css({
  ...versionTabBase,
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  borderColor: 'var(--line-strong)',
  '&:hover': { backgroundColor: 'var(--row-hover)' },
})

const versionTabActiveStyle = css({
  ...versionTabBase,
  backgroundColor: 'var(--accent-soft)',
  color: 'var(--accent)',
  borderColor: 'var(--accent)',
  fontWeight: 700,
})

const versionNoticeBase = {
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

const lockedBannerStyle = css({
  ...versionNoticeBase,
  backgroundColor: 'var(--warn-bg)',
  color: 'var(--warn-ink)',
  borderColor: 'var(--warn-line)',
})

const draftBannerStyle = css({
  ...versionNoticeBase,
  backgroundColor: 'var(--info-bg)',
  color: 'var(--info-ink)',
  borderColor: 'var(--info-line)',
})

const disclosureStyle = css({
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

const disclosureTopMarginStyle = css({
  marginTop: '1rem',
})

const disclosureSummaryStyle = css({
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

const disclosureSummaryLeftStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.45rem',
  minInlineSize: 0,
})

const chevronIconStyle = css({
  flexShrink: 0,
  color: 'var(--muted)',
  transform: 'rotate(-90deg)',
  '@media (prefers-reduced-motion: no-preference)': {
    transition: 'transform 0.18s ease',
  },
})

const disclosureBodyStyle = css({
  padding: '0.85rem 1rem 1rem',
  borderTop: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
  borderBottomLeftRadius: '8px',
  borderBottomRightRadius: '8px',
})

const inlineDisclosureStyle = css({
  marginTop: '0.55rem',
  borderRadius: '7px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  '&[open] > summary svg': {
    transform: 'rotate(0deg)',
  },
})

const inlineDisclosureSummaryStyle = css({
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

const inlineDisclosureBodyStyle = css({
  padding: '0.75rem',
  borderTop: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
  borderBottomLeftRadius: '7px',
  borderBottomRightRadius: '7px',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.75rem',
})

const sectionCardStyle = css({
  border: '1px solid var(--line)',
  borderRadius: '10px',
  backgroundColor: 'var(--panel)',
  overflow: 'hidden',
})

const sectionCardHeaderStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'flex-start',
  flexWrap: 'wrap',
  gap: '0.75rem',
  padding: '0.95rem 1.15rem',
  backgroundColor: 'var(--panel-subtle)',
  borderBottom: '1px solid var(--line)',
})

const sectionTitleLeftStyle = css({
  display: 'flex',
  alignItems: 'flex-start',
  gap: '0.7rem',
  minInlineSize: 0,
  flex: '1 1 20rem',
})

const sectionNumBadgeStyle = css({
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

const sectionHeadingTextStyle = css({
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

const sectionDescTextStyle = css({
  margin: '0.2rem 0 0',
  fontSize: '0.85rem',
  color: 'var(--muted)',
  lineHeight: 1.4,
})

const sectionScopeBarStyle = css({
  padding: '0.65rem 1.15rem',
  borderBottom: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.45rem',
})

const sectionCardBodyStyle = css({
  padding: '0.95rem 1.15rem 1.1rem',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.9rem',
})

const sectionListStackStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '1.1rem',
})

const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(12.5rem, 1fr))',
  gap: '0.8rem',
  marginBottom: '0.9rem',
  alignItems: 'end',
})

const previewFormGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(14rem, 1.8fr) minmax(9rem, 0.9fr) auto',
  gap: '0.75rem',
  alignItems: 'end',
  '@media (max-width: 720px)': {
    gridTemplateColumns: '1fr',
  },
})

const stackedFormStyle = css({ display: 'flex', flexDirection: 'column', gap: '0.7rem' })

const inlineFormStyle = css({
  display: 'inline-flex',
  gap: '0.45rem',
  flexWrap: 'wrap',
  alignItems: 'center',
})

const builderRowGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(8.5rem, 1fr))',
  gap: '0.55rem',
  alignItems: 'end',
})

const builderBoxStyle = css({
  padding: '0.65rem 0.75rem',
  borderRadius: '7px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

const builderBoxTitleStyle = css({
  fontSize: '0.76rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
  color: 'var(--muted)',
  marginBottom: '0.45rem',
})

const labelStyle = css({
  display: 'block',
  fontSize: '0.8rem',
  fontWeight: 600,
  color: 'var(--ink)',
  marginBottom: '0.25rem',
})

const compactLabelStyle = css({
  display: 'block',
  fontSize: '0.74rem',
  fontWeight: 600,
  color: 'var(--muted)',
  marginBottom: '0.2rem',
})

const inputStyle = css({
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

const compactInputStyle = css({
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

const metaTextStyle = css({ fontSize: '0.84rem', color: 'var(--muted)' })

const previewSummaryTextStyle = css({
  margin: '0.85rem 0 0.55rem',
  fontSize: '0.84rem',
  color: 'var(--muted)',
})

const sectionTitleBodyStyle = css({ minInlineSize: 0 })

const itemCellContentStyle = css({
  fontWeight: 500,
  color: 'var(--ink)',
  lineHeight: 1.45,
})

const itemDescriptionStyle = css({
  marginTop: '0.22rem',
  fontSize: '0.82rem',
  color: 'var(--muted)',
  lineHeight: 1.4,
})

const itemMetaGroupStyle = css({
  marginTop: '0.45rem',
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.35rem',
})

const itemMetaGroupLabelStyle = css({
  fontSize: '0.74rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.03em',
  color: 'var(--muted)',
  marginInlineEnd: '0.15rem',
})

const pillRemoveFormStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  marginInlineStart: '0.15rem',
})

const pillRemoveButtonStyle = css({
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

const itemIdentityCellStyle = css({
  padding: '0.7rem 0.85rem',
  verticalAlign: 'top',
  borderBottom: '1px solid var(--line)',
  fontWeight: 600,
  whiteSpace: 'nowrap',
})

const itemIdentityStackStyle = css({
  display: 'inline-flex',
  flexDirection: 'column',
  alignItems: 'flex-start',
  gap: '0.25rem',
})

const itemNumberTextStyle = css({
  fontFamily: 'ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace',
  fontSize: '0.82rem',
  color: 'var(--muted)',
})

const itemCodePillStyle = css({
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

const mutedRowStyle = css({
  opacity: 0.76,
})

const activeWorkflowRowStyle = css({
  backgroundColor: 'var(--accent-soft)',
})

const fullWidthButtonStyle = css({ width: '100%' })

const anchorListStyle = css({
  listStyle: 'none',
  margin: 0,
  padding: 0,
  display: 'flex',
  flexDirection: 'column',
  gap: '0.2rem',
})

const anchorLinkStyle = css({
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

const anchorLabelTruncateStyle = css({
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  whiteSpace: 'nowrap',
  minInlineSize: 0,
})

const stackedCardTableMixin = {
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

const previewTableStyle = css({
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

const itemsTableStyle = css({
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

const workflowTableStyle = css({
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

export interface ChecklistTemplateVersionSummary {
  id: string
  versionNumber: number
  status: 'draft' | 'published' | 'retired'
  effectiveFrom: string | null
  changeSummary: string | null
  createdBy?: string | null
  updatedBy?: string | null
  publishedAt: string | null
}

export interface ChecklistPreviewItem {
  itemId: number
  sectionCode: string
  sectionTitle: string
  itemCode: string | null
  itemContent: string
  isApplicable: boolean
  reason: string | null
}

export interface ChecklistConditionSummary {
  id: number
  conditionType: string
  conditionOperator: string
  conditionValue: string
  conditionGroup: number
}

export interface ChecklistTemplateSectionItem {
  id: number
  code: string
  sectionNumber: string
  title: string
  description: string | null
  conditions?: ChecklistConditionSummary[]
  items: Array<{
    id: number
    itemNumber: number
    code: string | null
    content: string
    description: string | null
    targetSpaceType?: string | null
    targetEquipmentType?: string | null
    requiredNotationId: number | null
    regReference: string | null
    isMandatory: boolean
    completionStage?: 'before_approval' | 'after_approval'
    sortOrder: number
    particulars?: Array<{
      id: number
      attrKey: string
      attrTitle: string
      dataType: string
      unit: string | null
      minValue: number | null
      maxValue: number | null
      isRequired: boolean
    }>
    conditions?: ChecklistConditionSummary[]
  }>
}

export interface ChecklistTemplatesAdminPageProps {
  csrf: string
  role: string
  currentUserId?: string | null
  templates: ChecklistTemplateRow[]
  selectedTemplateCode: string | null
  templateVersions?: ChecklistTemplateVersionSummary[]
  activeVersion?: ChecklistTemplateVersionSummary | null
  selectedSections: ChecklistTemplateSectionItem[]
  workflowTypes: ReportWorkflowTypeRow[]
  surveyCatalog: SurveyAuditCatalogRow[]
  notations: ClassNotationCatalogRow[]
  spaceTypes?: SpaceTypeRow[]
  equipmentTypes?: EquipmentTypeRow[]
  ships?: ShipRow[]
  previewShipId?: string | null
  previewFlagCode?: string | null
  previewItems?: ChecklistPreviewItem[] | null
  message?: string
  error?: string
}

function templateStatusTone(status: string): keyof typeof badgeToneStyles {
  if (status === 'published') return 'success'
  if (status === 'retired') return 'danger'
  return 'warn'
}

function formatShortDate(raw: string | null | undefined): string | null {
  if (!raw) return null
  return raw.slice(0, 10)
}

function ChevronIcon() {
  return () => (
    <svg width="14" height="14" viewBox="0 0 16 16" fill="none" aria-hidden="true" mix={[chevronIconStyle]}>
      <path
        d="M4 6l4 4 4-4"
        stroke="currentColor"
        strokeWidth="1.75"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </svg>
  )
}

function formatParticularText(pt: NonNullable<ChecklistTemplateSectionItem['items'][number]['particulars']>[number]): string {
  let details: string[] = [pt.dataType]
  if (pt.unit) details.push(pt.unit)
  if (pt.minValue !== null || pt.maxValue !== null) {
    details.push(`${pt.minValue ?? '…'}–${pt.maxValue ?? '…'}`)
  }
  if (pt.isRequired) details.push('required')
  return `${pt.attrTitle} (${details.join(', ')})`
}

function renderConditionPills(params: {
  conditions: ChecklistConditionSummary[]
  label: string
  prefix?: string
  isDraftEditable: boolean
  deleteAction: string
  csrf: string
  templateCode: string
  versionId: string | null
}) {
  let { conditions, label, prefix = '', isDraftEditable, deleteAction, csrf, templateCode, versionId } = params
  if (conditions.length === 0) return null
  return (
    <div mix={[itemMetaGroupStyle]}>
      <span mix={[itemMetaGroupLabelStyle]}>{label}:</span>
      {conditions.map((cond) => {
        let ruleText = `${prefix}G${cond.conditionGroup}: ${cond.conditionType} ${cond.conditionOperator} ${cond.conditionValue}`
        return (
          <span key={cond.id} mix={[badgeToneStyles.warn]}>
            <span>{ruleText}</span>
            {isDraftEditable ? (
              <form method="post" action={deleteAction} mix={[pillRemoveFormStyle]}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="template_code" value={templateCode} />
                {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                <input type="hidden" name="condition_id" value={String(cond.id)} />
                <button
                  type="submit"
                  aria-label={`Remove rule ${cond.conditionType} ${cond.conditionOperator} ${cond.conditionValue}`}
                  mix={[pillRemoveButtonStyle]}
                >
                  ×
                </button>
              </form>
            ) : null}
          </span>
        )
      })}
    </div>
  )
}

export function ChecklistTemplatesAdminPage(handle: Handle<ChecklistTemplatesAdminPageProps>) {
  return () => {
    let {
      csrf,
      currentUserId = null,
      templates,
      selectedTemplateCode,
      templateVersions = [],
      activeVersion = null,
      selectedSections,
      workflowTypes,
      surveyCatalog,
      notations,
      spaceTypes = [],
      equipmentTypes = [],
      ships = [],
      previewShipId = null,
      previewFlagCode = null,
      previewItems = null,
      message,
      error,
    } = handle.props

    let selectedTemplate = templates.find((t) => t.code === selectedTemplateCode) ?? templates[0] ?? null
    let isDraftEditable = activeVersion ? activeVersion.status === 'draft' : true
    let hasDraftVersion = templateVersions.some((v) => v.status === 'draft')
    let isOwnDraftVersion = Boolean(
      activeVersion &&
      activeVersion.status === 'draft' &&
      currentUserId &&
      (activeVersion.createdBy === currentUserId || activeVersion.updatedBy === currentUserId),
    )
    let spaceTypeByCode = new Map(spaceTypes.map((st) => [st.code, st]))
    let equipmentTypeByCode = new Map(equipmentTypes.map((et) => [et.code, et]))
    let notationById = new Map(notations.map((n) => [n.id, n]))
    let previewShip = previewShipId ? ships.find((sh) => sh.id === previewShipId) ?? null : null
    let previewApplicableCount = previewItems ? previewItems.filter((pi) => pi.isApplicable).length : 0
    let previewNaCount = previewItems ? previewItems.length - previewApplicableCount : 0

    let totalItemsCount = selectedSections.reduce((sum, sec) => sum + sec.items.length, 0)
    let mandatoryItemsCount = selectedSections.reduce(
      (sum, sec) => sum + sec.items.filter((it) => it.isMandatory).length,
      0,
    )
    let totalParticularsCount = selectedSections.reduce(
      (sum, sec) => sum + sec.items.reduce((s, it) => s + (it.particulars?.length ?? 0), 0),
      0,
    )
    let totalRulesCount = selectedSections.reduce(
      (sum, sec) =>
        sum +
        (sec.conditions?.length ?? 0) +
        sec.items.reduce((s, it) => s + (it.conditions?.length ?? 0), 0),
      0,
    )

    let templateNavItems: RailNavItem[] = templates.map((t) => ({
      key: t.code,
      label: t.code,
      subtext: t.name,
      href: `${routes.admin.checklistTemplates.index.href()}?template=${encodeURIComponent(t.code)}`,
      active: selectedTemplate?.code === t.code,
      badge: { label: t.status, tone: templateStatusTone(t.status) },
    }))

    let header = (
      <header mix={[workspaceHeaderStyle]}>
        <div>
          <div mix={[workspaceHeaderTitleRowStyle]}>
            <h1 mix={[workspaceTitleStyle]}>Checklist Templates &amp; Workflow Types</h1>
            <span mix={[countPillStyle]}>
              {templates.length} templates · {workflowTypes.length} workflows
            </span>
          </div>
          <p mix={[workspaceSubtitleStyle]}>
            Manage versioned survey checklists, ship applicability rules, typed item particulars, and report approval workflow policies.
          </p>
        </div>
        <div mix={[actionGroupStyle]}>
          <a href="#workflow-types" mix={[secondaryLinkButtonStyle]}>
            Workflow Types
          </a>
          <a href={routes.jobReports.worklist.href()} mix={[secondaryLinkButtonStyle]}>
            Report Worklist
          </a>
          <a href={routes.surveys.index.href()} mix={[secondaryLinkButtonStyle]}>
            Surveys
          </a>
        </div>
      </header>
    )

    let rail = (
      <>
        <RailSectionNav
          title="Checklist Template Directory"
          items={templateNavItems}
          headerRight={<span mix={[countPillStyle]}>{templates.length}</span>}
        />

        {selectedTemplate ? (
          <nav mix={[railCardStyle]} aria-label="On this page">
            <div mix={[railCardHeaderStyle]}>
              <h2 mix={[railCardTitleStyle]}>Template Outline</h2>
              <span mix={[monoTextStyle]}>{selectedTemplate.code}</span>
            </div>
            <ul mix={[anchorListStyle]}>
              <li>
                <a href="#template-overview" mix={[anchorLinkStyle]}>
                  <span mix={[anchorLabelTruncateStyle]}>Overview &amp; Versions</span>
                  {activeVersion ? <span mix={[countPillStyle]}>v{activeVersion.versionNumber}</span> : null}
                </a>
              </li>
              {activeVersion ? (
                <li>
                  <a href="#ship-preview" mix={[anchorLinkStyle]}>
                    <span mix={[anchorLabelTruncateStyle]}>Ship Applicability Preview</span>
                  </a>
                </li>
              ) : null}
              {selectedSections.map((sec) => (
                <li key={sec.id}>
                  <a href={`#section-${sec.id}`} mix={[anchorLinkStyle]}>
                    <span mix={[anchorLabelTruncateStyle]}>
                      {sec.sectionNumber}. {sec.title}
                    </span>
                    <span mix={[countPillStyle]}>{sec.items.length}</span>
                  </a>
                </li>
              ))}
              <li>
                <a href="#workflow-types" mix={[anchorLinkStyle]}>
                  <span mix={[anchorLabelTruncateStyle]}>Report Workflow Types</span>
                  <span mix={[countPillStyle]}>{workflowTypes.length}</span>
                </a>
              </li>
            </ul>
          </nav>
        ) : null}

        <section mix={[railCardStyle]} aria-labelledby="upsert-template-heading">
          <div mix={[railCardHeaderStyle]}>
            <h2 id="upsert-template-heading" mix={[railCardTitleStyle]}>
              Create / Update Template
            </h2>
          </div>
          <details open={templates.length === 0} mix={[disclosureStyle]}>
            <summary mix={[disclosureSummaryStyle]}>
              <span mix={[disclosureSummaryLeftStyle]}>
                <ChevronIcon />
                <span>New or update checklist template</span>
              </span>
            </summary>
            <div mix={[disclosureBodyStyle]}>
              <form
                method="post"
                action={routes.admin.checklistTemplates.templateUpsert.href()}
                aria-labelledby="upsert-template-heading"
                mix={[stackedFormStyle]}
              >
                <input type="hidden" name="_csrf" value={csrf} />
                <div>
                  <label htmlFor="rt-code" mix={[labelStyle]}>Template Code *</label>
                  <input
                    id="rt-code"
                    name="code"
                    type="text"
                    required
                    maxLength={10}
                    autoCorrect="off"
                    autoCapitalize="none"
                    spellCheck={false}
                    placeholder="CLS-AS-02"
                    mix={[inputStyle]}
                  />
                </div>
                <div>
                  <label htmlFor="rt-name" mix={[labelStyle]}>Template Name *</label>
                  <input
                    id="rt-name"
                    name="name"
                    type="text"
                    required
                    placeholder="Annual Class Survey Report"
                    mix={[inputStyle]}
                  />
                </div>
                <div>
                  <label htmlFor="rt-cat" mix={[labelStyle]}>Survey Catalog *</label>
                  <select id="rt-cat" name="survey_catalog_id" required mix={[inputStyle]}>
                    {surveyCatalog.map((c) => (
                      <option key={c.id} value={String(c.id)}>{c.code} — {c.name}</option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="rt-wf" mix={[labelStyle]}>Workflow Type</label>
                  <select id="rt-wf" name="workflow_type_code" mix={[inputStyle]}>
                    <option value="">— Any Workflow —</option>
                    {workflowTypes.map((wf) => (
                      <option key={wf.code} value={wf.code}>{wf.code} — {wf.name}</option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="rt-ver" mix={[labelStyle]}>Version</label>
                  <input id="rt-ver" name="version" type="text" defaultValue="1.0" mix={[inputStyle]} />
                </div>
                <div>
                  <label htmlFor="rt-desc" mix={[labelStyle]}>Description</label>
                  <input id="rt-desc" name="description" type="text" placeholder="Optional notes" mix={[inputStyle]} />
                </div>
                <button type="submit" mix={[primaryLinkButtonStyle, fullWidthButtonStyle]}>Save Template</button>
              </form>
            </div>
          </details>
        </section>
      </>
    )

    return (
      <TwoColumnWorkspace
        documentTitle="Checklist Templates & Workflows · Admin · MMS"
        breadcrumbs={[
          { label: 'Home', href: routes.session.home.href() },
          { label: 'Administration', href: routes.admin.index.href() },
          { label: 'Checklist Templates & Workflows' },
        ]}
        breadcrumbRight={<span mix={[badgeToneStyles.info]}>{roleLabel(handle.props.role)}</span>}
        header={<><AdminQuickNavBar role={handle.props.role} activeKey="checklist-templates" />{header}</>}
        message={message}
        error={error}
        rail={rail}
      >
        {selectedTemplate ? (
          <>
            <section id="template-overview" mix={[panelCardStyle]}>
              <div mix={[overviewHeroStyle]}>
                <div mix={[overviewTitleGroupStyle]}>
                  <div mix={[overviewTitleRowStyle]}>
                    <span mix={[templateCodeBadgeStyle]}>{selectedTemplate.code}</span>
                    <span mix={[badgeToneStyles[templateStatusTone(selectedTemplate.status)]]}>
                      {selectedTemplate.status}
                    </span>
                    <h2 mix={[overviewHeadingStyle]}>{selectedTemplate.name}</h2>
                  </div>
                  {selectedTemplate.description ? (
                    <p mix={[overviewDescStyle]}>{selectedTemplate.description}</p>
                  ) : null}
                  <div mix={[metaChipStripStyle]}>
                    <span mix={[metaChipItemStyle]}>
                      <span mix={[metaChipLabelStyle]}>Template Ver:</span>
                      <span mix={[metaChipValueStyle, monoTextStyle]}>v{selectedTemplate.version}</span>
                    </span>
                    <span mix={[metaChipItemStyle]}>
                      <span mix={[metaChipLabelStyle]}>Workflow:</span>
                      <span mix={[metaChipValueStyle, monoTextStyle]}>
                        {selectedTemplate.workflow_type_code ?? 'any'}
                      </span>
                    </span>
                    {selectedTemplate.survey_catalog_name ? (
                      <span mix={[metaChipItemStyle]}>
                        <span mix={[metaChipLabelStyle]}>Survey Catalog:</span>
                        <span mix={[metaChipValueStyle]}>{selectedTemplate.survey_catalog_name}</span>
                      </span>
                    ) : null}
                  </div>
                </div>

                <div mix={[actionGroupStyle]}>
                  {templateVersions.length === 0 && selectedTemplate.status !== 'published' ? (
                    <form method="post" action={routes.admin.checklistTemplates.templateStatus.href()}>
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="code" value={selectedTemplate.code} />
                      <input type="hidden" name="status" value="published" />
                      <button type="submit" mix={[compactSecondaryButtonStyle]}>Publish</button>
                    </form>
                  ) : null}
                  {selectedTemplate.status !== 'retired' ? (
                    <form method="post" action={routes.admin.checklistTemplates.templateStatus.href()}>
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="code" value={selectedTemplate.code} />
                      <input type="hidden" name="status" value="retired" />
                      <button type="submit" mix={[compactSecondaryButtonStyle]}>Retire</button>
                    </form>
                  ) : null}
                  <form method="post" action={routes.admin.checklistTemplates.templateDelete.href()}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="code" value={selectedTemplate.code} />
                    <button
                      type="submit"
                      aria-label={`Delete template ${selectedTemplate.code}`}
                      mix={[compactDangerButtonStyle]}
                    >
                      Delete
                    </button>
                  </form>
                </div>
              </div>

              <div mix={[statsStripStyle]}>
                <div mix={[statTileStyle]}>
                  <div mix={[statLabelStyle]}>Sections</div>
                  <div mix={[statValueRowStyle]}>
                    <span mix={[statNumberStyle]}>{selectedSections.length}</span>
                    <span mix={[statSubStyle]}>groups</span>
                  </div>
                </div>
                <div mix={[statTileStyle]}>
                  <div mix={[statLabelStyle]}>Checklist Items</div>
                  <div mix={[statValueRowStyle]}>
                    <span mix={[statNumberStyle]}>{totalItemsCount}</span>
                    <span mix={[statSubStyle]}>{mandatoryItemsCount} mandatory</span>
                  </div>
                </div>
                <div mix={[statTileStyle]}>
                  <div mix={[statLabelStyle]}>Particulars</div>
                  <div mix={[statValueRowStyle]}>
                    <span mix={[statNumberStyle]}>{totalParticularsCount}</span>
                    <span mix={[statSubStyle]}>data fields</span>
                  </div>
                </div>
                <div mix={[statTileStyle]}>
                  <div mix={[statLabelStyle]}>Applicability Rules</div>
                  <div mix={[statValueRowStyle]}>
                    <span mix={[statNumberStyle]}>{totalRulesCount}</span>
                    <span mix={[statSubStyle]}>section &amp; item</span>
                  </div>
                </div>
              </div>

              {templateVersions.length > 0 ? (
                <div mix={[versionBarStyle]}>
                  <div mix={[versionBarTopStyle]}>
                    <div mix={[versionPillRowStyle]}>
                      <span mix={[metaChipLabelStyle]}>Versions:</span>
                      {templateVersions.map((v) => {
                        let isActive = activeVersion?.id === v.id
                        return (
                          <a
                            key={v.id}
                            href={`${routes.admin.checklistTemplates.index.href()}?template=${encodeURIComponent(selectedTemplate.code)}&version=${encodeURIComponent(v.id)}`}
                            aria-current={isActive ? 'true' : undefined}
                            mix={[isActive ? versionTabActiveStyle : versionTabStyle]}
                          >
                            <span>v{v.versionNumber}</span>
                            <span mix={[badgeToneStyles[templateStatusTone(v.status)]]}>{v.status}</span>
                          </a>
                        )
                      })}
                    </div>

                    <div mix={[actionGroupStyle]}>
                      {activeVersion && activeVersion.status === 'draft' ? (
                        isOwnDraftVersion ? (
                          <span
                            mix={[badgeToneStyles.warn]}
                            title="Four-eyes control: another authorized manager or compliance reviewer must publish this draft."
                          >
                            Awaiting independent publisher
                          </span>
                        ) : (
                          <form method="post" action={routes.admin.checklistTemplates.versionPublish.href()} mix={[inlineFormStyle]}>
                            <input type="hidden" name="_csrf" value={csrf} />
                            <input type="hidden" name="template_code" value={selectedTemplate.code} />
                            <input type="hidden" name="version_id" value={activeVersion.id} />
                            <button type="submit" mix={[primaryLinkButtonStyle]}>Publish v{activeVersion.versionNumber}</button>
                          </form>
                        )
                      ) : null}
                      {activeVersion && activeVersion.status === 'published' ? (
                        <form method="post" action={routes.admin.checklistTemplates.versionRetire.href()} mix={[inlineFormStyle]}>
                          <input type="hidden" name="_csrf" value={csrf} />
                          <input type="hidden" name="template_code" value={selectedTemplate.code} />
                          <input type="hidden" name="version_id" value={activeVersion.id} />
                          <button type="submit" mix={[compactDangerButtonStyle]}>Retire v{activeVersion.versionNumber}</button>
                        </form>
                      ) : null}
                      {activeVersion && activeVersion.status !== 'draft' && !hasDraftVersion ? (
                        <form method="post" action={routes.admin.checklistTemplates.versionClone.href()} mix={[inlineFormStyle]}>
                          <input type="hidden" name="_csrf" value={csrf} />
                          <input type="hidden" name="template_code" value={selectedTemplate.code} />
                          <input type="hidden" name="source_version_id" value={activeVersion.id} />
                          <button type="submit" mix={[compactSecondaryButtonStyle]}>Clone to New Draft</button>
                        </form>
                      ) : null}
                    </div>
                  </div>

                  {activeVersion ? (
                    <div mix={[versionMetaStripStyle]}>
                      {activeVersion.effectiveFrom ? (
                        <span mix={[metaChipItemStyle]}>
                          <span mix={[metaChipLabelStyle]}>Effective:</span>
                          <span mix={[metaTextStyle, monoTextStyle]}>{formatShortDate(activeVersion.effectiveFrom)}</span>
                        </span>
                      ) : null}
                      {activeVersion.publishedAt ? (
                        <span mix={[metaChipItemStyle]}>
                          <span mix={[metaChipLabelStyle]}>Published:</span>
                          <span mix={[metaTextStyle, monoTextStyle]}>{formatShortDate(activeVersion.publishedAt)}</span>
                        </span>
                      ) : null}
                      {activeVersion.changeSummary ? (
                        <span mix={[metaChipItemStyle]}>
                          <span mix={[metaChipLabelStyle]}>Summary:</span>
                          <span mix={[metaTextStyle]}>{activeVersion.changeSummary}</span>
                        </span>
                      ) : null}
                    </div>
                  ) : null}

                  {activeVersion && !isDraftEditable ? (
                    <div mix={[lockedBannerStyle]} role="note">
                      <strong>Immutable Version</strong>
                      <span>
                        Version v{activeVersion.versionNumber} is {activeVersion.status} and read-only.
                        {hasDraftVersion
                          ? ' Switch to the Draft version pill above to edit sections, items, particulars, or applicability rules.'
                          : ' Use "Clone to New Draft" to create an editable next version.'}
                      </span>
                    </div>
                  ) : activeVersion ? (
                    <div mix={[draftBannerStyle]} role="note">
                      <strong>Draft Editing Active</strong>
                      <span>
                        Editing v{activeVersion.versionNumber}. Changes remain unpublished until you click &ldquo;Publish v{activeVersion.versionNumber}&rdquo;.
                      </span>
                    </div>
                  ) : null}
                </div>
              ) : null}
            </section>

            {activeVersion ? (
              <section id="ship-preview" mix={[panelCardStyle]}>
                <details open={Boolean(previewItems)} mix={[disclosureStyle]}>
                  <summary mix={[disclosureSummaryStyle]}>
                    <span mix={[disclosureSummaryLeftStyle]}>
                      <ChevronIcon />
                      <span>Preview Applicability Against a Ship</span>
                    </span>
                    {previewItems ? (
                      <span mix={[actionGroupStyle]}>
                        <span mix={[badgeToneStyles.success]}>{previewApplicableCount} applicable</span>
                        <span mix={[badgeToneStyles.neutral]}>{previewNaCount} N/A</span>
                      </span>
                    ) : (
                      <span mix={[metaTextStyle]}>Test vessel &amp; flag rules</span>
                    )}
                  </summary>
                  <div mix={[disclosureBodyStyle]}>
                    <form
                      method="get"
                      action={routes.admin.checklistTemplates.index.href()}
                      aria-label="Preview applicability against a ship"
                      mix={[previewFormGridStyle]}
                    >
                      <input type="hidden" name="template" value={selectedTemplate.code} />
                      <input type="hidden" name="version" value={activeVersion.id} />
                      <div>
                        <label htmlFor="preview-ship-id" mix={[labelStyle]}>Vessel *</label>
                        <select
                          id="preview-ship-id"
                          name="preview_ship_id"
                          defaultValue={previewShipId ?? ''}
                          mix={[inputStyle]}
                        >
                          <option value="">— Select a Ship to Preview —</option>
                          {ships.map((sh) => (
                            <option key={sh.id} value={sh.id}>
                              {sh.name} (IMO {sh.imo_number} · {sh.type_iacs} · {sh.flag_code})
                            </option>
                          ))}
                        </select>
                      </div>
                      <div>
                        <label htmlFor="preview-flag-code" mix={[labelStyle]}>Flag Override</label>
                        <input
                          id="preview-flag-code"
                          name="preview_flag_code"
                          type="text"
                          defaultValue={previewFlagCode ?? ''}
                          autoCorrect="off"
                          autoCapitalize="none"
                          spellCheck={false}
                          placeholder="e.g. PA"
                          maxLength={10}
                          mix={[inputStyle]}
                        />
                      </div>
                      <div mix={[actionGroupStyle]}>
                        <button type="submit" mix={[compactSecondaryButtonStyle]}>Preview</button>
                        {previewShipId ? (
                          <a
                            href={`${routes.admin.checklistTemplates.index.href()}?template=${encodeURIComponent(selectedTemplate.code)}&version=${encodeURIComponent(activeVersion.id)}`}
                            mix={[compactSecondaryButtonStyle]}
                          >
                            Clear
                          </a>
                        ) : null}
                      </div>
                    </form>

                    {previewItems ? (
                      previewItems.length === 0 ? (
                        <p mix={[metaTextStyle]}>
                          No checklist items exist in v{activeVersion.versionNumber} yet.
                        </p>
                      ) : (
                        <>
                          {previewShip ? (
                            <p mix={[previewSummaryTextStyle]}>
                              Evaluated v{activeVersion.versionNumber} against <strong>{previewShip.name}</strong> ({previewShip.type_iacs} / {previewShip.type_mms}, flag {previewFlagCode ?? previewShip.flag_code}, GT {previewShip.gross_tonnage ?? '—'}).
                            </p>
                          ) : null}
                          <div tabIndex={0} role="region" aria-label="Ship applicability preview results" mix={[tableRegionStyle]}>
                            <table mix={[dataTableStyle, previewTableStyle]}>
                              <caption mix={[visuallyHiddenStyle]}>
                                Checklist applicability preview for {selectedTemplate.code} v{activeVersion.versionNumber}
                              </caption>
                              <thead mix={[tableHeadStyle]}>
                                <tr>
                                  <th scope="col" mix={[tableThStyle]}>Section</th>
                                  <th scope="col" mix={[tableThStyle]}>Item</th>
                                  <th scope="col" mix={[tableThStyle]}>Status</th>
                                  <th scope="col" mix={[tableThStyle]}>Evaluation Reason</th>
                                </tr>
                              </thead>
                              <tbody>
                                {previewItems.map((pi) => (
                                  <tr key={pi.itemId} mix={pi.isApplicable ? [tableTrStyle] : [tableTrStyle, mutedRowStyle]}>
                                    <th scope="row" mix={[tableTdStyle, monoTextStyle]}>{pi.sectionCode}</th>
                                    <td mix={[tableTdStyle]}>
                                      {pi.itemCode ? <span mix={[itemCodePillStyle]}>{pi.itemCode}</span> : null}{' '}
                                      <span>{pi.itemContent}</span>
                                    </td>
                                    <td mix={[tableTdStyle]}>
                                      <span mix={[pi.isApplicable ? badgeToneStyles.success : badgeToneStyles.neutral]}>
                                        {pi.isApplicable ? 'Applicable' : 'N/A'}
                                      </span>
                                    </td>
                                    <td mix={[tableTdStyle, metaTextStyle]}>{pi.reason ?? (pi.isApplicable ? 'Matches all rules' : '—')}</td>
                                  </tr>
                                ))}
                              </tbody>
                            </table>
                          </div>
                        </>
                      )
                    ) : null}
                  </div>
                </details>
              </section>
            ) : null}

            <section id="checklist-sections" mix={[panelCardStyle]}>
              <div mix={[sectionHeaderRowStyle]}>
                <h2 mix={[sectionTitleStyle]}>
                  Checklist Sections
                  <span mix={[countPillStyle]}>
                    {selectedSections.length} sections · {totalItemsCount} items
                  </span>
                </h2>
              </div>

              {selectedSections.length === 0 ? (
                <div mix={[emptyStateStyle]}>No sections defined on this template version yet.</div>
              ) : (
                <div mix={[sectionListStackStyle]}>
                  {selectedSections.map((sec) => {
                    let versionId = activeVersion ? activeVersion.id : null
                    let sectionTableHeadingId = `sec-heading-${sec.id}`
                    return (
                      <article key={sec.id} id={`section-${sec.id}`} mix={[sectionCardStyle]}>
                        <header mix={[sectionCardHeaderStyle]}>
                          <div mix={[sectionTitleLeftStyle]}>
                            <span mix={[sectionNumBadgeStyle]} aria-hidden="true">{sec.sectionNumber}</span>
                            <div mix={[sectionTitleBodyStyle]}>
                              <h3 id={sectionTableHeadingId} mix={[sectionHeadingTextStyle]}>
                                <span>{sec.title}</span>
                                <span mix={[itemCodePillStyle]}>{sec.code}</span>
                                <span mix={[countPillStyle]}>
                                  {sec.items.length} {sec.items.length === 1 ? 'item' : 'items'}
                                </span>
                              </h3>
                              {sec.description ? <p mix={[sectionDescTextStyle]}>{sec.description}</p> : null}
                            </div>
                          </div>

                          {isDraftEditable ? (
                            <form method="post" action={routes.admin.checklistTemplates.sectionDelete.href()}>
                              <input type="hidden" name="_csrf" value={csrf} />
                              <input type="hidden" name="template_code" value={selectedTemplate.code} />
                              {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                              <input type="hidden" name="section_id" value={String(sec.id)} />
                              <button
                                type="submit"
                                aria-label={`Delete section ${sec.code} ${sec.title}`}
                                mix={[compactDangerButtonStyle]}
                              >
                                Delete Section
                              </button>
                            </form>
                          ) : null}
                        </header>

                        {(sec.conditions ?? []).length > 0 || isDraftEditable ? (
                          <div mix={[sectionScopeBarStyle]}>
                            {renderConditionPills({
                              conditions: sec.conditions ?? [],
                              label: 'Section Scope',
                              isDraftEditable,
                              deleteAction: routes.admin.checklistTemplates.sectionConditionDelete.href(),
                              csrf,
                              templateCode: selectedTemplate.code,
                              versionId,
                            })}
                            {isDraftEditable ? (
                              <details mix={[inlineDisclosureStyle]}>
                                <summary mix={[inlineDisclosureSummaryStyle]}>
                                  <ChevronIcon />
                                  <span>+ Add section applicability rule</span>
                                </summary>
                                <div mix={[inlineDisclosureBodyStyle]}>
                                  <form
                                    method="post"
                                    action={routes.admin.checklistTemplates.sectionConditionUpsert.href()}
                                    mix={[builderRowGridStyle]}
                                  >
                                    <input type="hidden" name="_csrf" value={csrf} />
                                    <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                    {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                                    <input type="hidden" name="section_id" value={String(sec.id)} />
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-cond-type`} mix={[compactLabelStyle]}>Rule Field</label>
                                      <select id={`sec-${sec.id}-cond-type`} name="condition_type" mix={[compactInputStyle]}>
                                        {SHIP_CONDITION_TYPE_GROUPS.map((grp) => (
                                          <optgroup key={grp.group} label={grp.group}>
                                            {grp.options.map((opt) => (
                                              <option key={opt.value} value={opt.value}>
                                                {opt.label} ({opt.example})
                                              </option>
                                            ))}
                                          </optgroup>
                                        ))}
                                      </select>
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-cond-op`} mix={[compactLabelStyle]}>Operator</label>
                                      <select id={`sec-${sec.id}-cond-op`} name="condition_operator" mix={[compactInputStyle]}>
                                        {CONDITION_OPERATORS.map((op) => (
                                          <option key={op} value={op}>{op}</option>
                                        ))}
                                      </select>
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-cond-val`} mix={[compactLabelStyle]}>Value *</label>
                                      <input
                                        id={`sec-${sec.id}-cond-val`}
                                        name="condition_value"
                                        type="text"
                                        required
                                        autoCorrect="off"
                                        autoCapitalize="none"
                                        spellCheck={false}
                                        placeholder="e.g. BC or BC,OT"
                                        mix={[compactInputStyle]}
                                      />
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-cond-grp`} mix={[compactLabelStyle]}>OR Group</label>
                                      <input
                                        id={`sec-${sec.id}-cond-grp`}
                                        name="condition_group"
                                        type="number"
                                        min="1"
                                        defaultValue="1"
                                        mix={[compactInputStyle]}
                                      />
                                    </div>
                                    <div>
                                      <button type="submit" mix={[compactSecondaryButtonStyle]}>Add Rule</button>
                                    </div>
                                  </form>
                                </div>
                              </details>
                            ) : null}
                          </div>
                        ) : null}

                        <div mix={[sectionCardBodyStyle]}>
                          {sec.items.length > 0 ? (
                            <div tabIndex={0} role="region" aria-labelledby={sectionTableHeadingId} mix={[tableRegionStyle]}>
                              <table mix={[dataTableStyle, itemsTableStyle]}>
                                <caption mix={[visuallyHiddenStyle]}>
                                  Checklist items in section {sec.sectionNumber}: {sec.title}
                                </caption>
                                <thead mix={[tableHeadStyle]}>
                                  <tr>
                                    <th scope="col" mix={[tableThStyle]}>Item</th>
                                    <th scope="col" mix={[tableThStyle]}>Checklist Content, Particulars &amp; Rules</th>
                                    <th scope="col" mix={[tableThStyle]}>Rule Ref</th>
                                    <th scope="col" mix={[tableThStyle]}>Requirement</th>
                                    {isDraftEditable ? <th scope="col" mix={[tableThStyle]}>Actions</th> : null}
                                  </tr>
                                </thead>
                                <tbody>
                                  {sec.items.map((it) => {
                                    let st = it.targetSpaceType ? spaceTypeByCode.get(it.targetSpaceType) : undefined
                                    let et = it.targetEquipmentType ? equipmentTypeByCode.get(it.targetEquipmentType) : undefined
                                    let reqNot = it.requiredNotationId ? notationById.get(it.requiredNotationId) : undefined
                                    let hasTargets = Boolean(it.targetSpaceType || it.targetEquipmentType || reqNot)
                                    let particulars = it.particulars ?? []
                                    let conditions = it.conditions ?? []

                                    return (
                                      <tr key={it.id} mix={[tableTrStyle]}>
                                        <th scope="row" mix={[itemIdentityCellStyle]}>
                                          <div mix={[itemIdentityStackStyle]}>
                                            <span mix={[itemNumberTextStyle]}>#{it.itemNumber}</span>
                                            {it.code ? <span mix={[itemCodePillStyle]}>{it.code}</span> : null}
                                          </div>
                                        </th>
                                        <td mix={[tableTdStyle]}>
                                          <div mix={[itemCellContentStyle]}>{it.content}</div>
                                          {it.description ? <div mix={[itemDescriptionStyle]}>{it.description}</div> : null}

                                          {hasTargets ? (
                                            <div mix={[itemMetaGroupStyle]}>
                                              <span mix={[itemMetaGroupLabelStyle]}>Scope:</span>
                                              {it.targetSpaceType ? (
                                                <span mix={[badgeToneStyles.info]}>
                                                  Space: {st ? `${st.code} (${st.label})` : it.targetSpaceType}
                                                </span>
                                              ) : null}
                                              {it.targetEquipmentType ? (
                                                <span mix={[badgeToneStyles.info]}>
                                                  Equipment: {et ? `${et.code} (${et.label})` : it.targetEquipmentType}
                                                </span>
                                              ) : null}
                                              {reqNot ? (
                                                <span mix={[badgeToneStyles.neutral]}>
                                                  Notation: {reqNot.notation_code}
                                                </span>
                                              ) : null}
                                            </div>
                                          ) : null}

                                          {particulars.length > 0 ? (
                                            <div mix={[itemMetaGroupStyle]}>
                                              <span mix={[itemMetaGroupLabelStyle]}>Particulars:</span>
                                              {particulars.map((pt) => (
                                                <span key={pt.id} mix={[badgeToneStyles.info]}>
                                                  <span>{formatParticularText(pt)}</span>
                                                  {isDraftEditable ? (
                                                    <form
                                                      method="post"
                                                      action={routes.admin.checklistTemplates.particularDelete.href()}
                                                      mix={[pillRemoveFormStyle]}
                                                    >
                                                      <input type="hidden" name="_csrf" value={csrf} />
                                                      <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                                      {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                                                      <input type="hidden" name="particular_id" value={String(pt.id)} />
                                                      <button
                                                        type="submit"
                                                        aria-label={`Remove particular ${pt.attrTitle}`}
                                                        mix={[pillRemoveButtonStyle]}
                                                      >
                                                        ×
                                                      </button>
                                                    </form>
                                                  ) : null}
                                                </span>
                                              ))}
                                            </div>
                                          ) : null}

                                          {renderConditionPills({
                                            conditions,
                                            label: 'Rules',
                                            prefix: 'Rule ',
                                            isDraftEditable,
                                            deleteAction: routes.admin.checklistTemplates.conditionDelete.href(),
                                            csrf,
                                            templateCode: selectedTemplate.code,
                                            versionId,
                                          })}

                                          {isDraftEditable ? (
                                            <details mix={[inlineDisclosureStyle]}>
                                              <summary mix={[inlineDisclosureSummaryStyle]}>
                                                <ChevronIcon />
                                                <span>Configure rules, particulars &amp; targets</span>
                                              </summary>
                                              <div mix={[inlineDisclosureBodyStyle]}>
                                                <div mix={[builderBoxStyle]}>
                                                  <div mix={[builderBoxTitleStyle]}>Add Applicability Rule</div>
                                                  <form
                                                    method="post"
                                                    action={routes.admin.checklistTemplates.conditionUpsert.href()}
                                                    mix={[builderRowGridStyle]}
                                                  >
                                                    <input type="hidden" name="_csrf" value={csrf} />
                                                    <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                                    {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                                                    <input type="hidden" name="checklist_item_id" value={String(it.id)} />
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-cond-type`} mix={[compactLabelStyle]}>Rule Field</label>
                                                      <select id={`item-${it.id}-cond-type`} name="condition_type" defaultValue="flag_code" mix={[compactInputStyle]}>
                                                        {SHIP_CONDITION_TYPE_GROUPS.map((grp) => (
                                                          <optgroup key={grp.group} label={grp.group}>
                                                            {grp.options.map((opt) => (
                                                              <option key={opt.value} value={opt.value}>
                                                                {opt.label} ({opt.example})
                                                              </option>
                                                            ))}
                                                          </optgroup>
                                                        ))}
                                                      </select>
                                                    </div>
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-cond-op`} mix={[compactLabelStyle]}>Operator</label>
                                                      <select id={`item-${it.id}-cond-op`} name="condition_operator" mix={[compactInputStyle]}>
                                                        {CONDITION_OPERATORS.map((op) => (
                                                          <option key={op} value={op}>{op}</option>
                                                        ))}
                                                      </select>
                                                    </div>
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-cond-val`} mix={[compactLabelStyle]}>Value *</label>
                                                      <input
                                                        id={`item-${it.id}-cond-val`}
                                                        name="condition_value"
                                                        type="text"
                                                        required
                                                        autoCorrect="off"
                                                        autoCapitalize="none"
                                                        spellCheck={false}
                                                        placeholder="e.g. PA or BC"
                                                        mix={[compactInputStyle]}
                                                      />
                                                    </div>
                                                    <div>
                                                      <button type="submit" mix={[compactSecondaryButtonStyle]}>+ Rule</button>
                                                    </div>
                                                  </form>
                                                </div>

                                                <div mix={[builderBoxStyle]}>
                                                  <div mix={[builderBoxTitleStyle]}>Add Particular Field</div>
                                                  <form
                                                    method="post"
                                                    action={routes.admin.checklistTemplates.particularUpsert.href()}
                                                    mix={[builderRowGridStyle]}
                                                  >
                                                    <input type="hidden" name="_csrf" value={csrf} />
                                                    <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                                    {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                                                    <input type="hidden" name="checklist_item_id" value={String(it.id)} />
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-attr-key`} mix={[compactLabelStyle]}>Key *</label>
                                                      <input
                                                        id={`item-${it.id}-attr-key`}
                                                        name="attr_key"
                                                        type="text"
                                                        required
                                                        autoCorrect="off"
                                                        autoCapitalize="none"
                                                        spellCheck={false}
                                                        placeholder="thickness"
                                                        mix={[compactInputStyle]}
                                                      />
                                                    </div>
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-attr-title`} mix={[compactLabelStyle]}>Title *</label>
                                                      <input
                                                        id={`item-${it.id}-attr-title`}
                                                        name="attr_title"
                                                        type="text"
                                                        required
                                                        placeholder="Plate Thickness"
                                                        mix={[compactInputStyle]}
                                                      />
                                                    </div>
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-data-type`} mix={[compactLabelStyle]}>Data Type</label>
                                                      <select id={`item-${it.id}-data-type`} name="data_type" mix={[compactInputStyle]}>
                                                        {PARTICULAR_DATA_TYPES.map((dt) => (
                                                          <option key={dt} value={dt}>{dt}</option>
                                                        ))}
                                                      </select>
                                                    </div>
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-unit`} mix={[compactLabelStyle]}>Unit</label>
                                                      <input
                                                        id={`item-${it.id}-unit`}
                                                        name="unit"
                                                        type="text"
                                                        placeholder="mm"
                                                        mix={[compactInputStyle]}
                                                      />
                                                    </div>
                                                    <div>
                                                      <button type="submit" mix={[compactSecondaryButtonStyle]}>+ Particular</button>
                                                    </div>
                                                  </form>
                                                </div>

                                                <div mix={[builderBoxStyle]}>
                                                  <div mix={[builderBoxTitleStyle]}>Breakdown Targets</div>
                                                  <form
                                                    method="post"
                                                    action={routes.admin.checklistTemplates.itemUpsert.href()}
                                                    mix={[builderRowGridStyle]}
                                                  >
                                                    <input type="hidden" name="_csrf" value={csrf} />
                                                    <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                                    {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                                                    <input type="hidden" name="section_id" value={String(sec.id)} />
                                                    <input type="hidden" name="item_id" value={String(it.id)} />
                                                    <input type="hidden" name="item_number" value={String(it.itemNumber)} />
                                                    <input type="hidden" name="code" value={it.code ?? ''} />
                                                    <input type="hidden" name="content" value={it.content} />
                                                    <input type="hidden" name="description" value={it.description ?? ''} />
                                                    <input type="hidden" name="required_notation_id" value={it.requiredNotationId ? String(it.requiredNotationId) : ''} />
                                                    <input type="hidden" name="reg_reference" value={it.regReference ?? ''} />
                                                    <input type="hidden" name="is_mandatory" value={it.isMandatory ? 'true' : 'false'} />
                                                    <input type="hidden" name="completion_stage" value={it.completionStage ?? 'before_approval'} />
                                                    <input type="hidden" name="sort_order" value={String(it.sortOrder)} />
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-space-type`} mix={[compactLabelStyle]}>Target Space Type</label>
                                                      <select
                                                        id={`item-${it.id}-space-type`}
                                                        name="target_space_type"
                                                        defaultValue={it.targetSpaceType ?? ''}
                                                        mix={[compactInputStyle]}
                                                      >
                                                        <option value="">— None —</option>
                                                        {spaceTypes.map((space) => (
                                                          <option key={space.code} value={space.code}>
                                                            {space.code} — {space.label}
                                                          </option>
                                                        ))}
                                                      </select>
                                                    </div>
                                                    <div>
                                                      <label htmlFor={`item-${it.id}-equip-type`} mix={[compactLabelStyle]}>Target Equipment Type</label>
                                                      <select
                                                        id={`item-${it.id}-equip-type`}
                                                        name="target_equipment_type"
                                                        defaultValue={it.targetEquipmentType ?? ''}
                                                        mix={[compactInputStyle]}
                                                      >
                                                        <option value="">— None —</option>
                                                        {equipmentTypes.map((equip) => (
                                                          <option key={equip.code} value={equip.code}>
                                                            {equip.code} — {equip.label}
                                                          </option>
                                                        ))}
                                                      </select>
                                                    </div>
                                                    <div>
                                                      <button type="submit" mix={[compactSecondaryButtonStyle]}>Save Targets</button>
                                                    </div>
                                                  </form>
                                                </div>
                                              </div>
                                            </details>
                                          ) : null}
                                        </td>
                                        <td mix={[tableTdStyle, monoTextStyle]}>
                                          {it.regReference ?? <span mix={[metaTextStyle]}>—</span>}
                                        </td>
                                        <td mix={[tableTdStyle]}>
                                          <div mix={[actionGroupStyle]}>
                                            <span mix={[it.isMandatory ? badgeToneStyles.info : badgeToneStyles.neutral]}>
                                              {it.isMandatory ? 'Mandatory' : 'Optional'}
                                            </span>
                                            {it.completionStage === 'after_approval' ? (
                                              <span mix={[badgeToneStyles.warn]}>After Approval</span>
                                            ) : null}
                                          </div>
                                        </td>
                                        {isDraftEditable ? (
                                          <td mix={[tableTdStyle]}>
                                            <form method="post" action={routes.admin.checklistTemplates.itemDelete.href()}>
                                              <input type="hidden" name="_csrf" value={csrf} />
                                              <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                              {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                                              <input type="hidden" name="item_id" value={String(it.id)} />
                                              <button
                                                type="submit"
                                                aria-label={`Delete item ${it.code ?? it.itemNumber}`}
                                                mix={[compactDangerButtonStyle]}
                                              >
                                                Delete
                                              </button>
                                            </form>
                                          </td>
                                        ) : null}
                                      </tr>
                                    )
                                  })}
                                </tbody>
                              </table>
                            </div>
                          ) : (
                            <p mix={[metaTextStyle]}>No items in this section yet.</p>
                          )}

                          {isDraftEditable ? (
                            <details open={sec.items.length === 0} mix={[disclosureStyle]}>
                              <summary mix={[disclosureSummaryStyle]}>
                                <span mix={[disclosureSummaryLeftStyle]}>
                                  <ChevronIcon />
                                  <span>+ Add Checklist Item to Section {sec.sectionNumber}</span>
                                </span>
                              </summary>
                              <div mix={[disclosureBodyStyle]}>
                                <form
                                  method="post"
                                  action={routes.admin.checklistTemplates.itemUpsert.href()}
                                >
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <input type="hidden" name="template_code" value={selectedTemplate.code} />
                                  {versionId ? <input type="hidden" name="version_id" value={versionId} /> : null}
                                  <input type="hidden" name="section_id" value={String(sec.id)} />
                                  <div mix={[formGridStyle]}>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-add-num`} mix={[labelStyle]}>Item # *</label>
                                      <input
                                        id={`sec-${sec.id}-add-num`}
                                        name="item_number"
                                        type="number"
                                        min="1"
                                        required
                                        defaultValue={String(sec.items.length + 1)}
                                        mix={[inputStyle]}
                                      />
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-add-code`} mix={[labelStyle]}>Item Code</label>
                                      <input
                                        id={`sec-${sec.id}-add-code`}
                                        name="code"
                                        type="text"
                                        autoCorrect="off"
                                        autoCapitalize="none"
                                        spellCheck={false}
                                        placeholder="HULL-01"
                                        mix={[inputStyle]}
                                      />
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-add-content`} mix={[labelStyle]}>Content *</label>
                                      <input
                                        id={`sec-${sec.id}-add-content`}
                                        name="content"
                                        type="text"
                                        required
                                        placeholder="Inspect hatch covers and coamings"
                                        mix={[inputStyle]}
                                      />
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-add-notation`} mix={[labelStyle]}>Required Notation</label>
                                      <select id={`sec-${sec.id}-add-notation`} name="required_notation_id" mix={[inputStyle]}>
                                        <option value="">— Any Vessel —</option>
                                        {notations.map((n) => (
                                          <option key={n.id} value={String(n.id)}>{n.notation_code}</option>
                                        ))}
                                      </select>
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-add-space`} mix={[labelStyle]}>Target Space Type</label>
                                      <select id={`sec-${sec.id}-add-space`} name="target_space_type" mix={[inputStyle]}>
                                        <option value="">— None —</option>
                                        {spaceTypes.map((st) => (
                                          <option key={st.code} value={st.code}>{st.code} — {st.label}</option>
                                        ))}
                                      </select>
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-add-equip`} mix={[labelStyle]}>Target Equipment Type</label>
                                      <select id={`sec-${sec.id}-add-equip`} name="target_equipment_type" mix={[inputStyle]}>
                                        <option value="">— None —</option>
                                        {equipmentTypes.map((et) => (
                                          <option key={et.code} value={et.code}>{et.code} — {et.label}</option>
                                        ))}
                                      </select>
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-add-ref`} mix={[labelStyle]}>Reg Reference</label>
                                      <input
                                        id={`sec-${sec.id}-add-ref`}
                                        name="reg_reference"
                                        type="text"
                                        placeholder="IACS UR Z7"
                                        mix={[inputStyle]}
                                      />
                                    </div>
                                    <div>
                                      <label htmlFor={`sec-${sec.id}-add-stage`} mix={[labelStyle]}>Completion Stage</label>
                                      <select id={`sec-${sec.id}-add-stage`} name="completion_stage" mix={[inputStyle]}>
                                        <option value="before_approval">Before Approval</option>
                                        <option value="after_approval">After Approval</option>
                                      </select>
                                    </div>
                                  </div>
                                  <button type="submit" mix={[compactSecondaryButtonStyle]}>Add Item</button>
                                </form>
                              </div>
                            </details>
                          ) : null}
                        </div>
                      </article>
                    )
                  })}
                </div>
              )}

              {isDraftEditable ? (
                <details open={selectedSections.length === 0} mix={[disclosureStyle, disclosureTopMarginStyle]}>
                  <summary mix={[disclosureSummaryStyle]}>
                    <span mix={[disclosureSummaryLeftStyle]}>
                      <ChevronIcon />
                      <span>+ Add Section to {selectedTemplate.code}</span>
                    </span>
                  </summary>
                  <div mix={[disclosureBodyStyle]}>
                    <form
                      method="post"
                      action={routes.admin.checklistTemplates.sectionUpsert.href()}
                    >
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="checklist_template_code" value={selectedTemplate.code} />
                      {activeVersion ? <input type="hidden" name="template_version_id" value={activeVersion.id} /> : null}
                      <div mix={[formGridStyle]}>
                        <div>
                          <label htmlFor="sec-code" mix={[labelStyle]}>Section Code *</label>
                          <input
                            id="sec-code"
                            name="code"
                            type="text"
                            required
                            autoCorrect="off"
                            autoCapitalize="none"
                            spellCheck={false}
                            placeholder="HULL"
                            mix={[inputStyle]}
                          />
                        </div>
                        <div>
                          <label htmlFor="sec-num" mix={[labelStyle]}>Section No. *</label>
                          <input id="sec-num" name="section_number" type="text" required placeholder="1" mix={[inputStyle]} />
                        </div>
                        <div>
                          <label htmlFor="sec-title" mix={[labelStyle]}>Section Title *</label>
                          <input id="sec-title" name="title" type="text" required placeholder="Hull Structure & Holds" mix={[inputStyle]} />
                        </div>
                        <div>
                          <label htmlFor="sec-desc" mix={[labelStyle]}>Description</label>
                          <input id="sec-desc" name="description" type="text" mix={[inputStyle]} />
                        </div>
                      </div>
                      <button type="submit" mix={[primaryLinkButtonStyle]}>Add Section</button>
                    </form>
                  </div>
                </details>
              ) : null}
            </section>
          </>
        ) : (
          <section mix={[panelCardStyle]}>
            <div mix={[emptyStateStyle]}>No checklist templates defined yet. Create one from the left panel.</div>
          </section>
        )}

        <section id="workflow-types" mix={[panelCardStyle]}>
          <div mix={[sectionHeaderRowStyle]}>
            <h2 id="workflow-types-heading" mix={[sectionTitleStyle]}>
              Report Workflow Types
              <span mix={[countPillStyle]}>{workflowTypes.length}</span>
            </h2>
          </div>

          <div tabIndex={0} role="region" aria-labelledby="workflow-types-heading" mix={[tableRegionStyle]}>
            <table mix={[dataTableStyle, workflowTableStyle]}>
              <caption mix={[visuallyHiddenStyle]}>
                Configured report workflow types and approval policies
              </caption>
              <thead mix={[tableHeadStyle]}>
                <tr>
                  <th scope="col" mix={[tableThStyle]}>Code</th>
                  <th scope="col" mix={[tableThStyle]}>Name</th>
                  <th scope="col" mix={[tableThStyle]}>Job Type</th>
                  <th scope="col" mix={[tableThStyle]}>Countersign</th>
                  <th scope="col" mix={[tableThStyle]}>Review</th>
                  <th scope="col" mix={[tableThStyle]}>Release Action</th>
                  <th scope="col" mix={[tableThStyle]}>KPI Days</th>
                  <th scope="col" mix={[tableThStyle]}>Actions</th>
                </tr>
              </thead>
              <tbody>
                {workflowTypes.map((wf) => {
                  let isSelectedWorkflow = selectedTemplate?.workflow_type_code === wf.code
                  return (
                    <tr key={wf.code} mix={isSelectedWorkflow ? [tableTrStyle, activeWorkflowRowStyle] : [tableTrStyle]}>
                      <th scope="row" mix={[tableTdStyle, monoTextStyle]}>
                        <span mix={[actionGroupStyle]}>
                          <strong>{wf.code}</strong>
                          {isSelectedWorkflow ? (
                            <span mix={[badgeToneStyles.info]}>Active</span>
                          ) : null}
                        </span>
                      </th>
                      <td mix={[tableTdStyle]}>{wf.name}</td>
                      <td mix={[tableTdStyle]}>
                        <span mix={[badgeToneStyles.neutral]}>{wf.job_type}</span>
                      </td>
                      <td mix={[tableTdStyle]}>
                        <span mix={[badgeToneStyles[wf.countersign_policy === 'always' ? 'warn' : 'neutral']]}>
                          {wf.countersign_policy}
                        </span>
                      </td>
                      <td mix={[tableTdStyle]}>
                        <span mix={[badgeToneStyles[wf.review_policy === 'mandatory' ? 'info' : 'neutral']]}>
                          {wf.review_policy}
                        </span>
                      </td>
                      <td mix={[tableTdStyle, monoTextStyle]}>{wf.release_action_code}</td>
                      <td mix={[tableTdStyle]}>
                        {wf.submit_deadline_days !== null ? (
                          <span mix={[countPillStyle]}>{wf.submit_deadline_days}d</span>
                        ) : (
                          '—'
                        )}
                      </td>
                      <td mix={[tableTdStyle]}>
                        <form method="post" action={routes.admin.checklistTemplates.workflowDelete.href()}>
                          <input type="hidden" name="_csrf" value={csrf} />
                          <input type="hidden" name="code" value={wf.code} />
                          <button
                            type="submit"
                            aria-label={`Delete workflow type ${wf.code}`}
                            mix={[compactDangerButtonStyle]}
                          >
                            Delete
                          </button>
                        </form>
                      </td>
                    </tr>
                  )
                })}
              </tbody>
            </table>
          </div>

          <details mix={[disclosureStyle, disclosureTopMarginStyle]}>
            <summary mix={[disclosureSummaryStyle]}>
              <span mix={[disclosureSummaryLeftStyle]}>
                <ChevronIcon />
                <span>+ Create / Update Workflow Type</span>
              </span>
            </summary>
            <div mix={[disclosureBodyStyle]}>
              <form
                method="post"
                action={routes.admin.checklistTemplates.workflowUpsert.href()}
                aria-label="Create or update workflow type"
              >
                <input type="hidden" name="_csrf" value={csrf} />
                <div mix={[formGridStyle]}>
                  <div>
                    <label htmlFor="wf-code" mix={[labelStyle]}>Code *</label>
                    <input
                      id="wf-code"
                      name="code"
                      type="text"
                      required
                      autoCorrect="off"
                      autoCapitalize="none"
                      spellCheck={false}
                      placeholder="custom_survey"
                      mix={[inputStyle]}
                    />
                  </div>
                  <div>
                    <label htmlFor="wf-name" mix={[labelStyle]}>Name *</label>
                    <input id="wf-name" name="name" type="text" required placeholder="Custom Survey Report" mix={[inputStyle]} />
                  </div>
                  <div>
                    <label htmlFor="wf-jtype" mix={[labelStyle]}>Job Type *</label>
                    <select id="wf-jtype" name="job_type" mix={[inputStyle]}>
                      <option value="survey">survey</option>
                      <option value="audit">audit</option>
                      <option value="mc_testing">mc_testing</option>
                      <option value="newbuilding">newbuilding</option>
                      <option value="pac">pac</option>
                    </select>
                  </div>
                  <div>
                    <label htmlFor="wf-cs" mix={[labelStyle]}>Countersign Policy *</label>
                    <select id="wf-cs" name="countersign_policy" mix={[inputStyle]}>
                      <option value="if_lead_lacks_release">if_lead_lacks_release</option>
                      <option value="always">always</option>
                      <option value="never">never</option>
                    </select>
                  </div>
                  <div>
                    <label htmlFor="wf-rev" mix={[labelStyle]}>Review Policy *</label>
                    <select id="wf-rev" name="review_policy" mix={[inputStyle]}>
                      <option value="mandatory">mandatory</option>
                      <option value="optional">optional</option>
                    </select>
                  </div>
                  <div>
                    <label htmlFor="wf-rel" mix={[labelStyle]}>Release Action Code *</label>
                    <input
                      id="wf-rel"
                      name="release_action_code"
                      type="text"
                      required
                      autoCorrect="off"
                      autoCapitalize="none"
                      spellCheck={false}
                      defaultValue="survey.report.release"
                      mix={[inputStyle]}
                    />
                  </div>
                  <div>
                    <label htmlFor="wf-days" mix={[labelStyle]}>Submit Deadline (Days)</label>
                    <input id="wf-days" name="submit_deadline_days" type="number" min="1" defaultValue="14" mix={[inputStyle]} />
                  </div>
                </div>
                <button type="submit" mix={[primaryLinkButtonStyle]}>Save Workflow Type</button>
              </form>
            </div>
          </details>
        </section>
      </TwoColumnWorkspace>
    )
  }
}
