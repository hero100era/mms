import { daysBetween } from '../../../../../lib/format/date.ts'
import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  CertificateTemplateRow,
  CertificateTypeRow,
  ReportAmendmentReasonRow,
  ChecklistTemplateRow,
  ShipCertificateDataRow,
  ShipCertificateRow,
  ShipFindingCommentRow,
  ShipSurveyAuditRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'
import type { CertificateFieldDef } from '../../../../../certificates/rml-template-binder.ts'

import { routes } from '../../../../../routes.ts'
import { ChecklistItemEditor } from '../../../../public/checklist-item-editor.tsx'
import { ChecklistParticularEditor } from '../../../../public/checklist-particular-editor.tsx'
import {
  actionGroupStyle,
  badgeToneStyles,
  compactDangerButtonStyle,
  compactSecondaryButtonStyle,
  countPillStyle,
  dataTableStyle,
  emptyStateStyle,
  kpiCardStyle,
  kpiGridStyle,
  kpiLabelStyle,
  kpiValueStyle,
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
} from '../../../../theme.ts'
import {
  railCardHeaderStyle,
  railCardHighlightStyle,
  railCardStyle,
  railCardTitleStyle,
  type WorkflowStep,
} from '../../../../components/two-column-workspace.tsx'
import type { JobReportContent, JobReportDetailPayload } from '../../types.ts'


export const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(12rem, 1fr))',
  gap: '0.75rem',
  marginBottom: '0.9rem',
})
export const stackedFormStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.65rem',
})
export const inlineFormStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.45rem',
  flexWrap: 'wrap',
})
export const labelStyle = css({ display: 'block', fontSize: '0.82rem', fontWeight: 600, marginBottom: '0.2rem' })
export const inputStyle = css({
  width: '100%',
  padding: '0.42rem 0.62rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.88rem',
})
export const compactSelectStyle = css({
  padding: '0.3rem 0.45rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.84rem',
})
export const metaTextStyle = css({ fontSize: '0.84rem', color: 'var(--muted)' })
export const addSectionFormStyle = css({
  marginTop: '1.25rem',
  paddingTop: '1rem',
  borderTop: '1px solid var(--line)',
})
export const subHeadingStyle = css({
  margin: '0 0 0.75rem',
  fontSize: '0.98rem',
  fontWeight: 700,
})
export const filterRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.45rem',
  marginBottom: '0.85rem',
})
export const batchBarStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  gap: '0.6rem',
  marginBottom: '0.9rem',
  padding: '0.65rem 0.85rem',
  borderRadius: '8px',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
})
export const gateWarnListStyle = css({
  margin: '0.45rem 0 0',
  paddingLeft: '1.15rem',
  fontSize: '0.82rem',
  color: 'var(--warn-ink)',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.3rem',
})
export const gateWarnBoxStyle = css({
  backgroundColor: 'var(--warn-bg)',
  border: '1px solid var(--warn-line)',
  color: 'var(--warn-ink)',
  borderRadius: '10px',
  padding: '0.9rem 1rem',
})
export const gateOkBoxStyle = css({
  backgroundColor: 'var(--success-bg)',
  border: '1px solid var(--success-line)',
  color: 'var(--success-ink)',
  borderRadius: '10px',
  padding: '0.85rem 1rem',
  fontSize: '0.86rem',
  fontWeight: 600,
})
export const secondaryActionDividerStyle = css({
  marginTop: '0.85rem',
  paddingTop: '0.85rem',
  borderTop: '1px solid var(--line)',
})
export const fullWidthButtonStyle = css({
  width: '100%',
})
export const hashNoteStyle = css({
  marginTop: '0.75rem',
  marginBottom: 0,
  fontSize: '0.82rem',
  color: 'var(--muted)',
  wordBreak: 'break-all',
})
export const disclosureStyle = css({
  border: '1px solid var(--line)',
  borderRadius: '10px',
  padding: '0.85rem 1rem',
  backgroundColor: 'var(--panel-subtle)',
  marginTop: '0.85rem',
})
export const disclosureSummaryStyle = css({
  cursor: 'pointer',
  fontWeight: 700,
  fontSize: '0.9rem',
  color: 'var(--ink)',
})

export function reportStatusTone(status: string): keyof typeof badgeToneStyles {
  if (status === 'released' || status === 'approved') return 'success'
  if (status === 'superseded') return 'danger'
  if (status === 'countersign_pending' || status === 'under_review') return 'warn'
  return 'info'
}

export function buildReportWorkflowSteps(detail: JobReportDetailPayload): WorkflowStep[] {
  let { report, job, completeness } = detail
  let status = report.status
  let order = ['draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved', 'released']
  let idx = order.indexOf(status)
  let isTerminalBad = status === 'superseded'

  let stateFor = (stepIdx: number): WorkflowStep['state'] => {
    if (isTerminalBad) return stepIdx === 0 ? 'done' : 'blocked'
    if (idx > stepIdx) return 'done'
    if (idx === stepIdx) return 'active'
    return 'pending'
  }

  let steps: WorkflowStep[] = [
    {
      key: 'draft',
      label: 'Draft & Attendance',
      detail: `Preparer: ${report.preparedByName ?? 'Lead'} · Rev ${report.revisionNo}`,
      state: stateFor(0),
    },
    {
      key: 'onboard_approved',
      label: 'Stage 1: Onboard Approval',
      detail: report.onboardApprovedAt
        ? `Locked ${report.onboardApprovedAt.slice(0, 10)} (${report.onboardApprovedByName ?? 'Lead'})`
        : report.requiresOnboardApproval
          ? 'Required before submission'
          : 'Locks survey actions & certificates onboard',
      state: report.onboardApprovedAt
        ? idx > 1
          ? 'done'
          : 'active'
        : idx > 1
          ? 'skipped'
          : stateFor(1),
    },
  ]

  if (completeness.countersignRequired || status === 'countersign_pending') {
    steps.push({
      key: 'countersign',
      label: 'Countersignature',
      detail: status === 'countersign_pending' ? 'Awaiting senior countersign' : 'Required by workflow policy',
      state: stateFor(2),
    })
  } else {
    steps.push({
      key: 'countersign',
      label: 'Countersignature',
      detail: 'Not required for this preparer',
      state: 'skipped',
    })
  }

  steps.push(
    {
      key: 'review',
      label: 'Stage 2: Technical Review',
      detail: `Reviewer: ${job.reviewerUserName ?? 'Unassigned'}`,
      state: stateFor(3),
    },
    {
      key: 'approved',
      label: 'Approved for Release',
      detail: 'Reviewer sign-off complete',
      state: stateFor(4),
    },
    {
      key: 'released',
      label: 'Final Release & Register Post',
      detail: report.releasedAt
        ? `Released ${report.releasedAt.slice(0, 10)}`
        : 'Posts lines, findings & certs to register',
      state: status === 'released' ? 'done' : stateFor(5),
    },
  )

  return steps
}


export const findingMetaRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.35rem',
  alignItems: 'center',
  marginTop: '0.3rem',
})

export const findingFullRowFieldStyle = css({
  gridColumn: '1 / -1',
})

export const findingEditorCardStyle = css({
  marginBottom: '1rem',
  padding: '1rem',
  borderRadius: '10px',
  border: '1px solid var(--accent)',
  backgroundColor: 'var(--bg-subtle, #f8fafc)',
})

export const findingEditorHeaderStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem',
  flexWrap: 'wrap',
  marginBottom: '0.75rem',
})

export const findingTextareaStyle = css({
  width: '100%',
  padding: '0.45rem 0.6rem',
  border: '1px solid var(--line)',
  borderRadius: '6px',
  backgroundColor: 'var(--surface)',
  color: 'var(--ink)',
  font: 'inherit',
  fontSize: '0.88rem',
  resize: 'vertical',
})

export const findingFieldBlockStyle = css({
  marginBottom: '0.75rem',
})

export const FINDING_TYPE_OPTIONS: Array<{ code: string; label: string }> = [
  { code: 'C', label: 'C — Class Condition' },
  { code: 'S', label: 'S — Statutory Condition' },
  { code: 'D', label: 'D — Deficiency' },
  { code: 'N', label: 'N — Non-conformity' },
  { code: 'O', label: 'O — Observation' },
  { code: 'M', label: 'M — Memorandum' },
  { code: 'R', label: 'R — Retroactive Requirement' },
]

export function findingTypeLabel(code: string | null | undefined): string {
  if (!code) return '—'
  return FINDING_TYPE_OPTIONS.find((o) => o.code === code)?.label ?? code
}

export function findingStatusMeta(code: string | null | undefined): { label: string; tone: keyof typeof badgeToneStyles } {
  switch (code) {
    case 'C':
      return { label: 'Closed', tone: 'success' }
    case 'P':
      return { label: 'Postponed', tone: 'warn' }
    case 'O':
      return { label: 'Overdue', tone: 'danger' }
    case 'X':
      return { label: 'Voided', tone: 'neutral' }
    default:
      return { label: 'Active', tone: 'info' }
  }
}

export function findingActionMeta(
  findingCommentId: string | null | undefined,
  status: string | null | undefined,
): { label: string; tone: keyof typeof badgeToneStyles } {
  if (!findingCommentId) return { label: 'New Finding', tone: 'info' }
  if (status === 'C') return { label: 'Close Existing', tone: 'success' }
  if (status === 'P') return { label: 'Postpone Existing', tone: 'warn' }
  return { label: 'Update Existing', tone: 'neutral' }
}

export function isStatutoryOrMajorFinding(findingType: string | null | undefined, severity: string | null | undefined): boolean {
  return (
    findingType === 'S' ||
    findingType === 'SD' ||
    findingType === 'ST' ||
    findingType === 'MN' ||
    severity === 'detainable' ||
    severity === 'major_non_conformity'
  )
}

export function periodicalDueOptions(shipSurveyAudits: ShipSurveyAuditRow[]): Array<{ id: string; dueDate: string; label: string }> {
  let out: Array<{ id: string; dueDate: string; label: string }> = []
  for (let sa of shipSurveyAudits) {
    let effDue = sa.postponement_date ?? sa.due_date
    if (!effDue) continue
    let dateStr = effDue.slice(0, 10)
    let title = sa.survey_catalog_name || sa.description || 'Periodical Survey'
    out.push({ id: sa.id, dueDate: dateStr, label: `${title} — Due ${dateStr}` })
  }
  return out
}

export function buildFindingsQueryHref(baseHref: string, params: Record<string, string>, hash?: string): string {
  let sep = baseHref.includes('?') ? '&' : '?'
  let qs = Object.entries(params)
    .map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(v)}`)
    .join('&')
  return `${baseHref}${sep}${qs}${hash ? `#${hash}` : ''}`
}
