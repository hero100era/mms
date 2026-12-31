import type {
  AuditEventRow,
  ClassAdmissionAssessmentRow,
  ClassAdmissionRequirementRow,
  DocumentVersionRow,
  JobAssignableStaffRow,
  JobType,
  OrganizationRow,
  OrgUnitRow,
  ShipRow,
  SurveyRequestRow,
} from '@mms/pgrst-client'

export type SurveyRequestItem = SurveyRequestRow
export type ShipItem = ShipRow
export type StationItem = OrgUnitRow
export type OrgItem = OrganizationRow
export type DocumentVersionItem = DocumentVersionRow
export type AuditEventItem = AuditEventRow

export interface LinkedJobSummary {
  id: string
  job_type: JobType
  job_status: string
  review_status: string | null
  office_unit_id: string
  handling_unit_id: string | null
  lead_user_id: string | null
  lead_user_name?: string | null
  reviewer_user_id: string | null
  reviewer_user_name?: string | null
  description: string | null
  row_version: number
  created_at: string
}

export interface OrgContactPrefill {
  displayName: string
  email: string
  phone: string
  designation: string
  notifySurveyUpdates: boolean
}

import type { PaginationState } from '../../lib/pagination.ts'

export type SurveyListProps = {
  csrf: string
  role: string
  requests: SurveyRequestItem[]
  ships: ShipItem[]
  pagination?: PaginationState
  message?: string
  error?: string
}

export interface PeriodicalScheduleOption {
  id: string
  shipId: string
  code: string
  description: string
  nextDueDate: string
  rangeFromDate: string | null
  rangeToDate: string | null
  statusLabel: string
  tone: 'danger' | 'warn' | 'info'
}

export interface NonPeriodicalCatalogOption {
  id: number
  code: string
  name: string
  description: string | null
}

export type NewSurveyProps = {
  csrf: string
  mode?: 'create' | 'edit'
  requestId?: string
  requestNo?: string
  requestStatus?: SurveyRequestRow['status']
  rowVersion?: number
  ships: ShipItem[]
  orgs: OrgItem[]
  orgContacts?: OrgContactPrefill[]
  periodicalByShip: Record<string, PeriodicalScheduleOption[]>
  nonPeriodicalSurveys: NonPeriodicalCatalogOption[]
  docSurveys: NonPeriodicalCatalogOption[]
  error?: string
  values?: {
    request_kind?: 'ship' | 'doc'
    ship_id?: string
    org_id?: string
    port_name?: string
    port_country?: string
    port_code?: string
    estimated_arrival?: string
    estimated_departure?: string
    scope_description?: string
    survey_types?: string[]
    agent_name?: string
    agent_email?: string
    agent_phone?: string
    additional_emails?: string
    reason?: string
  }
}

export interface LinkedClassAdmissionSummary {
  assessment: ClassAdmissionAssessmentRow
  requirements: ClassAdmissionRequirementRow[]
}

export type SurveyDetailProps = {
  csrf: string
  role: string
  request: SurveyRequestItem
  versions?: DocumentVersionItem[]
  auditEvents?: AuditEventItem[]
  jobs?: LinkedJobSummary[]
  classAdmission?: LinkedClassAdmissionSummary | null
  message?: string
  error?: string
}

export type TriageQueueProps = {
  csrf: string
  role: string
  requests: SurveyRequestItem[]
  currentFilter: string
  pagination?: PaginationState
  message?: string
  error?: string
}

export type TriageDetailProps = {
  csrf: string
  role: string
  request: SurveyRequestItem
  versions?: DocumentVersionItem[]
  stations: StationItem[]
  auditEvents?: AuditEventItem[]
  jobs?: LinkedJobSummary[]
  staffOptions?: Array<{ id: string; display_name: string; job_title_code?: string | null }>
  assignableStaffByJob?: Record<string, JobAssignableStaffRow[]>
  message?: string
  error?: string
}
