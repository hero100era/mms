import { SHIP_CONDITION_OPERATORS, SHIP_CONDITION_TYPE_GROUPS } from '../../condition-types.ts'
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
import { badgeToneStyles } from '../../../theme.ts'
import {
  chevronIconStyle,
  itemMetaGroupLabelStyle,
  itemMetaGroupStyle,
  pillRemoveButtonStyle,
  pillRemoveFormStyle,
} from './styles.ts'

export { SHIP_CONDITION_TYPE_GROUPS }
export const CONDITION_OPERATORS = SHIP_CONDITION_OPERATORS
export const PARTICULAR_DATA_TYPES = ['text', 'decimal', 'integer', 'boolean', 'date', 'selection'] as const
export const COMPLETION_STAGE_OPTIONS = [
  { value: 'after_approval', label: 'Before Report Release (Post-Onboard — Default)' },
  { value: 'before_approval', label: 'Before Onboard Statement (Stage 1)' },
] as const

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
  defaultCompletionStage?: 'before_approval' | 'after_approval'
  sortOrder?: number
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

export function templateStatusTone(status: string): keyof typeof badgeToneStyles {
  if (status === 'published') return 'success'
  if (status === 'retired') return 'danger'
  return 'warn'
}

export function formatShortDate(raw: string | null | undefined): string | null {
  if (!raw) return null
  return raw.slice(0, 10)
}

export function ChevronIcon() {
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

export function formatParticularText(pt: NonNullable<ChecklistTemplateSectionItem['items'][number]['particulars']>[number]): string {
  let details: string[] = [pt.dataType]
  if (pt.unit) details.push(pt.unit)
  if (pt.minValue !== null || pt.maxValue !== null) {
    details.push(`${pt.minValue ?? '…'}–${pt.maxValue ?? '…'}`)
  }
  if (pt.isRequired) details.push('required')
  return `${pt.attrTitle} (${details.join(', ')})`
}

export function renderConditionPills(params: {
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
