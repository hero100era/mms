import { css } from 'remix/component'
import type {
  CertificateDocumentOutcomeRow,
  CertificateTypeRow,
  FlagAuthorizationEvaluationRow,
  FlagAuthorizationPreviewResult,
  FlagCertMatrixRow,
  FlagConventionApplicabilityRow,
  FlagPlanMatrixRow,
  FlagRow,
  FlagSurveyMatrixRow,
  MaritimeConventionRow,
  PlanApprovalTypeRow,
  RoDelegationInstrumentRow,
  ShipRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'
import { routes } from '../../../../routes.ts'
import { statusTone } from '../../../../lib/format/status.ts'

export type FlagDelegationAdminTab = 'matrix' | 'preview' | 'conventions'

export type MatrixGridTab = 'certificates' | 'surveys' | 'plans'

export interface FlagDelegationsAdminPageProps {
  csrf: string
  role: string
  activeTab: FlagDelegationAdminTab
  activeGrid: MatrixGridTab
  message?: string
  error?: string
  degradedLabels?: string[]
  flags: FlagRow[]
  conventions: MaritimeConventionRow[]
  certTypes: CertificateTypeRow[]
  outcomes: CertificateDocumentOutcomeRow[]
  surveyCatalog: SurveyAuditCatalogRow[]
  planTypes: PlanApprovalTypeRow[]
  ships: ShipRow[]
  applicabilities: FlagConventionApplicabilityRow[]
  instruments: RoDelegationInstrumentRow[]
  selectedFlag: string
  selectedInstrument: RoDelegationInstrumentRow | null
  certMatrices: FlagCertMatrixRow[]
  surveyMatrices: FlagSurveyMatrixRow[]
  planMatrices: FlagPlanMatrixRow[]
  evaluations: FlagAuthorizationEvaluationRow[]
  previewScope: 'certificate' | 'survey' | 'plan'
  previewShipId: string
  previewCertCode: string
  previewOperation: string
  previewSurveyId: number | null
  previewPlanCode: string
  previewResult: FlagAuthorizationPreviewResult | null
}

export const SURVEY_COLUMNS = [
  { code: 'I', label: 'Initial (I)' },
  { code: 'A', label: 'Annual (A)' },
  { code: 'In', label: 'Interm. (In)' },
  { code: 'P', label: 'Period. (P)' },
  { code: 'R', label: 'Renewal (R)' },
  { code: 'Ad', label: 'Addit. (Ad)' },
  { code: 'It', label: 'Interim (It)' },
] as const

export const PLAN_CATEGORIES = [
  { code: 'stability', label: 'Stability' },
  { code: 'fire_safety', label: 'Fire Safety' },
  { code: 'lsa', label: 'LSA' },
  { code: 'pollution', label: 'Pollution' },
  { code: 'security', label: 'Security' },
  { code: 'cargo', label: 'Cargo' },
  { code: 'structural', label: 'Structural' },
  { code: 'energy_efficiency', label: 'Energy Efficiency' },
  { code: 'cyber_resilience', label: 'Cyber Resilience (UR E26)' },
  { code: 'other', label: 'Other / National' },
] as const

export const tabBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '8px',
  marginBottom: '16px',
})

export const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(180px, 1fr))',
  gap: '12px',
  marginBottom: '12px',
})

export const fieldStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '4px',
  fontSize: '0.85rem',
})

export const inputStyle = css({
  padding: '6px 8px',
  border: '1px solid #cbd5e1',
  borderRadius: '6px',
  fontSize: '0.875rem',
  backgroundColor: '#fff',
})

export const matrixWrapperStyle = css({
  minWidth: 0,
  width: '100%',
})

export const matrixPanelStyle = css({
  minWidth: 0,
  overflow: 'hidden',
})

export const matrixTableRegionStyle = css({
  overflowX: 'auto',
  maxWidth: '100%',
  width: '100%',
  border: '1px solid var(--line)',
  borderRadius: '8px',
  backgroundColor: 'var(--panel)',
})

export const matrixTableStyle = css({
  width: '100%',
  borderCollapse: 'separate',
  borderSpacing: 0,
  textAlign: 'left',
  fontSize: '0.8rem',
  fontVariantNumeric: 'tabular-nums',
})

export const matrixThStyle = css({
  padding: '0.45rem 0.35rem',
  fontSize: '0.72rem',
  textTransform: 'uppercase',
  letterSpacing: '0.02em',
  color: 'var(--muted)',
  fontWeight: 700,
  borderBottom: '1px solid var(--line)',
  whiteSpace: 'normal',
  lineHeight: 1.2,
})

export const matrixTdStyle = css({
  padding: '0.4rem 0.35rem',
  verticalAlign: 'middle',
  borderBottom: '1px solid var(--line)',
})

export const matrixCertCellStyle = css({
  padding: '0.4rem 0.45rem',
  verticalAlign: 'middle',
  borderBottom: '1px solid var(--line)',
  maxWidth: '165px',
  whiteSpace: 'normal',
})

export const compactSelectStyle = css({
  padding: '3px 4px',
  border: '1px solid #cbd5e1',
  borderRadius: '4px',
  fontSize: '0.75rem',
  backgroundColor: '#fff',
  width: '100%',
  minWidth: '68px',
  maxWidth: '108px',
})

export const compactOutcomeSelectStyle = css({
  padding: '3px 4px',
  border: '1px solid #cbd5e1',
  borderRadius: '4px',
  fontSize: '0.75rem',
  backgroundColor: '#fff',
  width: '100%',
  minWidth: '105px',
  maxWidth: '132px',
})

export const compactNumberStyle = css({
  padding: '3px 4px',
  border: '1px solid #cbd5e1',
  borderRadius: '4px',
  fontSize: '0.75rem',
  backgroundColor: '#fff',
  width: '50px',
})

export const legendStyle = css({
  fontSize: '0.78rem',
  color: 'var(--muted)',
  marginBottom: '8px',
})

export const inlineFormStyle = css({
  display: 'inline-flex',
  gap: '6px',
  alignItems: 'center',
  flexWrap: 'wrap',
})

export const badgeBaseStyle = css({
  display: 'inline-block',
  padding: '2px 8px',
  borderRadius: '999px',
  fontSize: '0.75rem',
  fontWeight: 600,
})

export const badgeActiveStyle = css({
  backgroundColor: '#dcfce7',
  color: '#166534',
})

export const badgePendingStyle = css({
  backgroundColor: '#fef3c7',
  color: '#92400e',
})

export const badgeDraftStyle = css({
  backgroundColor: '#e2e8f0',
  color: '#334155',
})

export const badgeDangerStyle = css({
  backgroundColor: '#fee2e2',
  color: '#991b1b',
})

export const badgeNationalStyle = css({
  backgroundColor: '#dbeafe',
  color: '#1e40af',
})

export const nationalFormCardStyle = css({
  marginTop: '16px',
  padding: '14px 16px',
  borderRadius: '8px',
  border: '1px dashed #94a3b8',
  backgroundColor: '#f8fafc',
})

export const nationalFormTitleStyle = css({
  margin: '0 0 8px 0',
  fontSize: '0.92rem',
  fontWeight: 700,
})

export const previewCardStyle = css({
  border: '1px solid #cbd5e1',
  borderRadius: '8px',
  padding: '16px',
  backgroundColor: '#f8fafc',
  marginTop: '12px',
})

export const agreementBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  justifyContent: 'space-between',
  alignItems: 'center',
  gap: '12px',
  padding: '12px 14px',
  borderRadius: '8px',
  backgroundColor: '#f8fafc',
  border: '1px solid #e2e8f0',
  marginBottom: '16px',
})

export const getStatusBadgeStyle = (status: string) => {
  let tone = statusTone(status)
  if (tone === 'ok') return badgeActiveStyle
  if (tone === 'warn') return badgePendingStyle
  if (tone === 'danger') return badgeDangerStyle
  return badgeDraftStyle
}

export function tabHref(
  tab: FlagDelegationAdminTab,
  opts?: { flag?: string; instrument_id?: string; grid?: MatrixGridTab },
): string {
  let qs = new URLSearchParams({ tab })
  if (opts?.grid) qs.set('grid', opts.grid)
  if (opts?.flag) qs.set('flag', opts.flag)
  if (opts?.instrument_id) qs.set('instrument_id', opts.instrument_id)
  return `${routes.admin.flagDelegations.index.href()}?${qs.toString()}`
}
