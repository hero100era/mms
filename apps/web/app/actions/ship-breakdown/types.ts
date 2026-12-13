import type {
  BreakdownChangeReasonRow,
  BreakdownNodeKindRow,
  BreakdownTemplateNodeRow,
  BreakdownTemplateRow,
  ShipBreakdownEventRow,
  ShipBreakdownNodeRow,
  ShipBreakdownRow,
  ShipBreakdownSurveyItemRow,
  ShipRow,
  SpaceTypeRow,
  EquipmentTypeRow,
} from '@mms/pgrst-client'

export interface BreakdownTreeNode {
  id: string
  shipBreakdownId: string
  shipId: string
  parentNodeId: string | null
  templateNodeId: number | null
  nodeKind: string
  nodeKindLabel: string
  spaceType: string | null
  spaceTypeLabel: string | null
  equipmentType?: string | null
  equipmentTypeLabel?: string | null
  code: string
  instanceNo: number | null
  name: string
  description: string | null
  depth: number
  sortOrder: number
  status: 'active' | 'removed'
  installedDate: string | null
  removedDate: string | null
  replacesNodeId: string | null
  isFromTemplate: boolean
  isModified: boolean
  rowVersion: number
  childCount: number
  particularCount: number
  openFindingCount: number
  dueSurveyItemCount: number
  latestCondition?: {
    assessedDate: string
    coatingCondition: string | null
    coatingType: string | null
    corrosionLevel: string | null
    wastagePct: number | null
  } | null
}

export interface BreakdownNodeDetail {
  node: BreakdownTreeNode & {
    espRelevant: boolean
    isBallast: boolean
    createdAt: string
    updatedAt: string
  }
  path: string | null
  particulars: Array<{
    id: string
    templateParticularId: number | null
    attrKey: string
    attrTitle: string
    attrValue: string | null
    dataType: string
    unit: string | null
    selectionOptions: unknown
    isInternal: boolean
    isModified: boolean
    sortOrder: number
    rowVersion: number
  }>
  surveyItems: ShipBreakdownSurveyItemRow[]
  conditions: Array<{
    id: string
    assessed_date: string
    coating_condition: string | null
    coating_type: string | null
    corrosion_level: string | null
    wastage_pct: number | null
    assessed_by_name: string | null
    remarks: string | null
  }>
  openFindings: Array<{
    id: string
    mmsReference: string | null
    findingType: string
    status: string
    subject: string
    dueDate: string | null
  }>
  events: ShipBreakdownEventRow[]
  replacesNode: { id: string; code: string; name: string; removedDate: string | null } | null
  replacedByNode: { id: string; code: string; name: string; installedDate: string | null } | null
}

export interface BreakdownSearchHit {
  id: string
  parentNodeId: string | null
  code: string
  name: string
  nodeKind: string
  nodeKindLabel: string
  spaceType: string | null
  depth: number
  status: 'active' | 'removed'
  path: string | null
}

export interface BreakdownEspAdvisory {
  kind: string
  nodeId: string
  code: string
  name: string
  assessedDate: string
  coatingCondition: string | null
  coatingType: string | null
  corrosionLevel: string | null
  message: string
}

export interface BreakdownTemplateDiff {
  currentTemplateId: number | null
  newTemplateId: number
  added: Array<{
    templateNodeId: number
    code: string
    name: string
    nodeKind: string
    spaceType: string | null
    parentCode: string | null
    isMandatory: boolean
  }>
  removed: Array<{ shipNodeId: string; code: string; name: string }>
  changed: Array<{ shipNodeId: string; code: string; currentName: string; newTemplateNodeId: number; newName: string }>
}

export interface ShipBreakdownPageProps {
  csrf: string
  role: string
  ship: ShipRow
  breakdown: ShipBreakdownRow | null
  canInstantiate: boolean
  canEdit: boolean
  canRemove: boolean
  canRecordCondition: boolean
  publishedTemplates: BreakdownTemplateRow[]
  selectedTemplateNodes?: BreakdownTemplateNodeRow[]
  selectedTemplateId?: number
  sisterShips: ShipRow[]
  rootNodes: BreakdownTreeNode[]
  allNodes: ShipBreakdownNodeRow[]
  selectedNodeDetail: BreakdownNodeDetail | null
  searchQuery: string
  searchResults: BreakdownSearchHit[] | null
  includeRemoved: boolean
  addChildParentId?: string | null
  dueItems: ShipBreakdownSurveyItemRow[]
  espAdvisories: BreakdownEspAdvisory[]
  recentEvents: ShipBreakdownEventRow[]
  upgradeDiff: BreakdownTemplateDiff | null
  nodeKinds: BreakdownNodeKindRow[]
  spaceTypes: SpaceTypeRow[]
  equipmentTypes?: EquipmentTypeRow[]
  changeReasons: BreakdownChangeReasonRow[]
  message?: string
  error?: string
}
