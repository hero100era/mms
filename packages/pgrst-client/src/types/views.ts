export interface SurveyRequestRow {
  id: string
  request_no: string
  request_kind: 'ship' | 'doc'
  ship_id: string | null
  ship_name: string | null
  ship_imo_number: string | null
  org_id: string
  org_name: string
  office_unit_id: string
  station_name: string
  status: 'draft' | 'submitted' | 'accepted' | 'clarification_requested' | 'rejected' | 'cancelled'
  survey_types: string[]
  port_name: string
  port_country: string
  port_code: string | null
  estimated_arrival: string
  estimated_departure: string
  agent_contact: {
    name?: string
    email?: string
    phone?: string
    company?: string
  }
  additional_emails: string[]
  scope_description: string | null
  triage_notes: string | null
  created_at: string
  created_by: string | null
  updated_at: string
  updated_by: string | null
  row_version: number
}

export type JobType = 'survey' | 'audit' | 'mc_testing' | 'newbuilding' | 'pac' | 'manual_support'
export type JobStatus =
  | 'draft'
  | 'assigned'
  | 'executing'
  | 'pending_review'
  | 'approved'
  | 'completed'
  | 'cancelled'
  | 'rejected'

export interface JobRow {
  id: string
  job_type: JobType
  parent_job_id: string | null
  survey_request_id: string | null
  survey_request_no: string | null
  ship_id: string | null
  ship_name: string | null
  ship_imo_number: string | null
  org_id: string | null
  org_name: string | null
  office_unit_id: string
  office_unit_name: string | null
  handling_unit_id: string | null
  handling_unit_name: string | null
  lead_user_id: string | null
  lead_user_name: string | null
  reviewer_user_id: string | null
  reviewer_user_name: string | null
  job_status: JobStatus
  review_status: 'pending' | 'approved' | 'revision_requested' | null
  reviewed_by: string | null
  reviewed_at: string | null
  review_notes: string | null
  staged_payload: Record<string, unknown> | null
  description: string | null
  location: string | null
  fee: number | null
  comments: string | null
  additional: string | null
  is_active: boolean
  created_at: string
  created_by: string | null
  updated_at: string
  updated_by: string | null
  row_version: number
}

export interface JobParticipantRow {
  id: string
  user_id: string
  display_name: string | null
  is_monitor: boolean
  is_trainee: boolean
}

export interface JobReviewRow {
  id: string
  round_no: number
  reviewer_user_id: string
  reviewer_name: string | null
  decision: 'approve' | 'request_revision'
  reason: string
  notes: string | null
  reviewed_at: string
}

export interface AttendanceRecordRow {
  id: string
  job_id: string
  user_id: string
  attended_from: string
  attended_to: string
  attendance_mode: 'onboard_afloat' | 'drydock' | 'in_water' | 'yard_site' | 'factory' | 'remote'
  port_code: string | null
  location_detail: string | null
  boarding_evidence_doc_id: string | null
  notes: string | null
  created_at: string
}

export interface BillingMilestoneRow {
  id: string
  job_id: string
  fee_type:
    | 'intake_fee'
    | 'attendance_hourly'
    | 'statutory_certificate_fee'
    | 'plan_appraisal_fee'
    | 'manual_support_fee'
    | 'travel_disbursement'
  description: string | null
  amount: number
  currency: string
  billed_status: 'unbilled' | 'invoiced' | 'paid' | 'waived'
  invoiced_at: string | null
  paid_at: string | null
  created_at: string
}

export interface ShipRow {
  id: string
  imo_number: string
  name: string
  type_iacs: string
  type_mms: string
  type_other?: string | null
  flag_code: string
  gross_tonnage: number | null
  build_year: number | null
  status: string
  responsible_mts_unit_id?: string | null
  responsible_office_unit_id?: string | null
  created_at?: string
  updated_at?: string
  class_number?: number
  previous_names?: string | null
  build_date?: string | null
  commissioning_date?: string | null
  keel_laid_date?: string | null
  contract_date?: string | null
  class_entry_date?: string | null
  administration_type?: string
  classed_by?: string | null
  previous_society?: string | null
  port_of_registry?: string | null
  date_of_registry?: string | null
  registry_number?: string | null
  call_sign?: string | null
  official_number?: string | null
  signal_letter?: string | null
  mmsi_number?: string | null
  class_status?: string | null
  dual_class?: string | null
  net_tons?: number | null
  national_tons?: number | null
  deadweight?: number | null
  light_ship?: number | null
  ballast_capacity?: number | null
  equipment_number?: number | null
  length?: number | null
  length_oa?: number | null
  length_bp?: number | null
  moulded_depth?: number | null
  moulded_breadth?: number | null
  moulded_draft?: number | null
  design_draft?: number | null
  breakdown_template_id?: number | null
  is_active?: boolean
  responsible_mts_unit_name?: string | null
  responsible_office_unit_name?: string | null
  flag_name?: string | null
  type_iacs_name?: string | null
  type_mms_name?: string | null
  administration_type_name?: string | null
  classed_by_name?: string | null
  previous_society_name?: string | null
  dual_class_name?: string | null
  class_status_name?: string | null
  ship_status_name?: string | null
  breakdown_template_name?: string | null
}

export interface ShipPartyRow {
  id: string
  ship_id: string
  org_id: string
  org_name: string
  org_type: string
  party_role: string
  valid: string
  is_current: boolean
  created_at: string
  updated_at: string
}

export interface ShipClassNotationRow {
  id: string
  ship_id: string
  notation_id: number
  notation_code: string
  notation_symbol: string | null
  notation_name: string
  society_code: string
  group_id: number
  group_code: string
  group_name: string
  status: string
  display_order: number
  assigned_date: string
  effective_date: string | null
  expiry_date: string | null
  resolved_notation: string | null
  last_survey_date: string | null
  next_survey_due: string | null
  survey_cycle_months: number | null
  remarks: string | null
  is_current: boolean
  created_at: string
  updated_at: string
}

export interface ShipCertificateRow {
  id: string
  certificate_no: number
  version: number
  ship_id: string | null
  org_id: string | null
  certificate_template_code: string | null
  status: string
  status_name: string | null
  remarks: string | null
  issuing_society_code: string
  cert_code: string
  validity_type: string
  category: string
  internal_category: string
  description: string | null
  issue_date: string
  expiry_date: string | null
  extended_date: string | null
  doc_administration: string | null
  is_active: boolean
  created_at: string
  updated_at: string
}

export interface ShipSurveyAuditRow {
  id: string
  ship_id: string | null
  org_id: string | null
  certificate_type_code: string | null
  certificate_id: string | null
  survey_catalog_id: number | null
  survey_catalog_code: string | null
  survey_catalog_name: string | null
  item_kind: 'survey' | 'audit' | 'doc' | null
  description: string
  last_held_date: string
  place_held: string
  next_due_date: string | null
  postponement_date: string | null
  schedule_status: string | null
  schedule_status_name: string | null
  range_from_date: string | null
  range_to_date: string | null
  fee: number | null
  is_ordered: boolean
  is_active: boolean
  created_at: string
  updated_at: string
  survey_catalog_is_periodical: boolean | null
}

export interface ShipFindingCommentRow {
  id: string
  ship_id: string | null
  org_id: string | null
  finding_type: string
  finding_type_name: string | null
  is_private: boolean
  date_issued: string
  place_issued: string | null
  due_date: string | null
  status: string
  status_name: string | null
  postponed_due_date: string | null
  mms_reference: string | null
  subject: string
  body: string
  is_active: boolean
  created_at: string
  updated_at: string
}

export interface ShipBreakdownRow {
  id: number
  ship_id: string
  template_id: number | null
  name: string
  description: string | null
  revision: number
  is_active: boolean
  applied_at: string | null
  applied_by: string | null
  created_at: string
  updated_at: string
}

export interface ShipBreakdownNodeRow {
  id: number
  ship_breakdown_id: number
  ship_id: string
  parent_node_id: number | null
  template_node_id: number | null
  code: string
  name: string
  description: string | null
  category: string | null
  node_type: string | null
  level: number
  sort_order: number
  is_from_template: boolean
  is_modified: boolean
  is_active: boolean
  metadata: Record<string, unknown> | null
  created_at: string
  updated_at: string
}

export interface ShipBreakdownNodeParticularRow {
  id: number
  ship_breakdown_node_id: number
  ship_breakdown_id: number
  ship_id: string
  template_particular_id: number | null
  attr_key: string
  attr_title: string
  attr_value: string | null
  selection_options: unknown
  data_type: string
  unit: string | null
  is_modified: boolean
  sort_order: number
  created_at: string
  updated_at: string
}

export interface OrgUnitRow {
  id: string
  code: string
  name: string
  unit_type: string
  parent_id: string | null
  region_code: string | null
  function_code: string | null
  active: boolean
  valid: string
}

export interface OrgUnitHierarchyRow {
  id: string
  code: string
  name: string
  unit_type: string
  parent_id: string | null
  region_code: string | null
  function_code: string | null
  active: boolean
  level: number
  path: string
  full_path: string
  path_ids: string[]
  path_codes: string[]
  direct_staff_count: number
}

export interface OrgChartNodeRow {
  user_id: string
  display_name: string
  email: string | null
  status: string
  job_title_code: string | null
  job_title: string | null
  job_title_zh: string | null
  job_family: string | null
  unit_id: string | null
  unit_code: string | null
  unit_name: string | null
  unit_type: string | null
  region_code: string | null
  unit_path: string | null
  line_manager_id: string | null
  manager_name: string | null
  manager_email: string | null
  manager_job_title_code: string | null
  manager_job_title: string | null
  direct_reports_count: number
}

export interface OrganizationRow {
  id: string
  name: string
  org_type: string
  status: string
  responsible_office_unit_id?: string | null
  responsible_office_unit_name?: string | null
  imo_company_number?: string | null
  primary_email?: string | null
  billing_email?: string | null
  primary_phone?: string | null
  emergency_phone_24h?: string | null
  website?: string | null
  registration_no?: string | null
  tax_id?: string | null
  active_member_count?: number | null
  org_admin_user_id?: string | null
  org_admin_name?: string | null
  org_admin_email?: string | null
}

export interface OrganizationAddressRow {
  id: string
  org_id: string
  address_type: 'registered' | 'operations' | 'billing'
  address_line_1: string
  address_line_2: string | null
  city: string
  state_province: string | null
  postal_code: string | null
  country_code: string
  country_name: string | null
  is_primary: boolean
  valid: string
  is_current: boolean
  created_at: string
  updated_at: string
}

export interface OrgMemberRow {
  membership_id: string
  org_id: string
  user_id: string
  display_name: string
  login_email: string
  user_status: 'invited' | 'active' | 'suspended' | 'deactivated'
  email_verified_at: string | null
  member_role: 'org_admin' | 'requester' | 'viewer'
  maritime_designation: string
  job_title: string | null
  department: string | null
  work_email: string | null
  work_phone: string | null
  emergency_phone_24h: string | null
  office_address_id: string | null
  based_port_code: string | null
  is_primary_contact: boolean
  notify_survey_updates: boolean
  notify_certificate_alerts: boolean
  notify_billing: boolean
  authorization_ref: string | null
  salutation: string | null
  mobile_phone: string | null
  alternate_phone: string | null
  timezone: string
  granted_at: string
  granted_by: string
}

export interface ExternalUserMembershipRow {
  membership_id: string
  user_id: string
  org_id: string
  org_name: string
  member_role: 'org_admin' | 'requester' | 'viewer'
  maritime_designation: string
  is_primary_contact: boolean
  granted_at: string
}

export interface MyContactRow {
  user_id: string
  email: string
  display_name: string
  kind: string
  status: string
  preferred_locale: string
  salutation: string | null
  mobile_phone: string | null
  alternate_phone: string | null
  timezone: string
  mailing_address_line_1: string | null
  mailing_address_line_2: string | null
  mailing_city: string | null
  mailing_state_province: string | null
  mailing_postal_code: string | null
  mailing_country_code: string | null
}

export interface MyOrganizationRow {
  org_id: string
  org_name: string
  org_type: string
  status: string
  member_role: 'org_admin' | 'requester' | 'viewer'
  maritime_designation: string
  is_primary_contact: boolean
  responsible_office_unit_id: string | null
  responsible_office_unit_name: string | null
}

export interface DocumentRow {
  id: string
  entity_type: string
  entity_id: string
  doc_type: string
  title: string
  status: string
  created_at: string
  updated_at: string
}

export interface DocumentVersionRow {
  id: string
  document_id: string
  revision_no: number
  file_name: string
  mime_type: string
  byte_size: number
  sha256: string
  storage_path: string
  scan_status: string
  scanned_at: string | null
  threat_name: string | null
  scanner_engine: string | null
  created_at: string
  created_by: string | null
}

export interface StaffPositionRow {
  id: string
  user_id: string
  display_name: string
  job_title_code: string
  job_family: string
  unit_id: string
  line_manager_id: string | null
  valid: string
  set_by: string
  reason: string
}

export interface PositionProposalRow {
  id: string
  user_id: string
  display_name: string
  email: string | null
  status: string
  job_title_code: string | null
  job_title_label: string | null
  unit_id: string | null
  unit_code: string | null
  unit_name: string | null
  entra_job_title: string | null
  entra_department: string | null
  entra_office: string | null
  source: string
  proposed_at: string
  decided_at: string | null
  decided_by: string | null
  decision_reason: string | null
  staff_position_id: string | null
  line_manager_id?: string | null
  line_manager_name?: string | null
  entra_manager_oid?: string | null
  proposal_kind?: 'initial' | 'transfer_drift'
}

export interface PositionJobTitleRow {
  code: string
  label_en: string
  label_zh: string | null
  job_family: string
  grade: number
}

export interface PositionUnitRow {
  id: string
  code: string
  name: string
  unit_type: string
}

export interface BreakGlassAccountRow {
  user_id: string
  display_name: string
  label: string
  enabled: boolean
  activated_at: string | null
  valid_until: string | null
  reason: string | null
  last_drill_at: string | null
}

export interface UserDirectoryRow {
  id: string
  display_name: string
  email: string | null
  title: string | null
  unit_id: string | null
  grade: number | null
  line_manager_id: string | null
}

export interface ExternalUserRow {
  id: string
  email: string
  display_name: string
  status: string
  created_at: string
  email_verified_at?: string | null
}

export interface StaffDirectoryRow {
  id: string
  display_name: string
  kind: string
  status: string
}

export interface StaffAssignmentRow {
  id: string
  user_id: string
  display_name: string
  db_role: string
  scope_type: string
  scope_unit_id: string | null
  source: string
  valid: string
  revoked_at: string | null
}

export interface MyAssignmentRow {
  id: string
  db_role: string
  scope_type: string
  scope_unit_id: string | null
  source: string
  valid: string
}

export interface AssignableRoleRow {
  role_name: string
  description: string
  eligible: boolean
}

export interface ExplainAuthorityResult {
  allowed: boolean
  reason_code: string
  action_code: string
  rule_id: string | null
  details: Record<string, unknown>
}

export interface AuditEventRow {
  id: number
  occurred_at: string
  tx_id: string
  event_type: string
  outcome: string
  actor_id: string | null
  session_id: string | null
  db_role: string
  auth_method: string | null
  on_behalf_of: string | null
  initiated_by: string | null
  actor_title: string | null
  actor_grade: number | null
  actor_unit_id: string | null
  authority_rule_id: string | null
  subject_type: string | null
  subject_id: string | null
  subject_revision: number | null
  scope_unit_id: string | null
  request_id: string | null
  trace_id: string | null
  source: string
  client_ip: string | null
  user_agent: string | null
  reason: string | null
  detail: Record<string, unknown>
}

export interface AuditChangeRow {
  id: number
  occurred_at: string
  tx_id: string
  schema_name: string
  table_name: string
  op: 'I' | 'U' | 'D'
  row_id: string | null
  old_row: Record<string, unknown> | null
  new_row: Record<string, unknown> | null
  changed_cols: string[] | null
  actor_id: string | null
  actor_label: string | null
  db_role: string
  session_id: string | null
  auth_method: string | null
  on_behalf_of: string | null
  initiated_by: string | null
  request_id: string | null
  trace_id: string | null
  source: string
  client_ip: string | null
  reason: string | null
}

export interface MyActivityRow {
  id: number
  occurred_at: string
  event_type: string
  outcome: string
  subject_type: string | null
  subject_id: string | null
  reason: string | null
  detail: Record<string, unknown>
}

export interface QualificationRow {
  code: string
  name: string
  action_codes: string[]
  job_family: string | null
  description: string | null
  created_at: string
  updated_at: string
}

export interface MyQualificationRow {
  qualification_code: string
  name: string
  action_codes: string[]
  valid_from: string
  valid_until: string | null
}

export interface CertificateTypeRow {
  code: string
  description: string
}

export interface ClassificationSocietyRow {
  code: string
  name: string
}

export interface CertificateStatusRow {
  code: string
  name: string
}

export interface CertificateValidityTypeRow {
  code: string
  name: string
}

export interface CertificateCategoryRow {
  code: string
  name: string
}

export interface CertificateInternalCategoryRow {
  code: string
  name: string
  description: string
}

export interface SurveyAuditCatalogRow {
  id: number
  code: string
  name: string
  item_kind: 'survey' | 'audit' | 'doc'
  description: string | null
  certificate_type_code: string | null
  survey_audit_type_code: string | null
  is_statutory: boolean
  is_mandatory: boolean
  is_periodical: boolean
  window_before: string | null
  window_after: string | null
  has_window_period: boolean
}

export interface SurveyAuditStatusRow {
  code: string
  name: string
}

export interface FlagRow {
  code: string
  name: string
  fullname: string
}

export interface VesselTypeRow {
  code: string
  name: string
}

export interface ShipStatusRow {
  code: string
  name: string
}

export interface AdministrationTypeRow {
  code: string
  name: string
}

export interface ClassStatusRow {
  code: string
  name: string
}

export interface ApiViews {
  survey_requests: SurveyRequestRow
  ships: ShipRow
  ship_parties: ShipPartyRow
  ship_class_notations: ShipClassNotationRow
  ship_certificates: ShipCertificateRow
  ship_survey_audits: ShipSurveyAuditRow
  ship_finding_comments: ShipFindingCommentRow
  ship_breakdowns: ShipBreakdownRow
  ship_breakdown_nodes: ShipBreakdownNodeRow
  ship_breakdown_node_particulars: ShipBreakdownNodeParticularRow
  certificate_types: CertificateTypeRow
  classification_societies: ClassificationSocietyRow
  certificate_statuses: CertificateStatusRow
  certificate_validity_types: CertificateValidityTypeRow
  certificate_categories: CertificateCategoryRow
  certificate_internal_categories: CertificateInternalCategoryRow
  survey_audit_catalog: SurveyAuditCatalogRow
  survey_audit_statuses: SurveyAuditStatusRow
  flags: FlagRow
  vessel_types_iacs: VesselTypeRow
  vessel_types_mms: VesselTypeRow
  ship_statuses: ShipStatusRow
  administration_types: AdministrationTypeRow
  class_statuses: ClassStatusRow
  org_units: OrgUnitRow
  org_unit_hierarchy: OrgUnitHierarchyRow
  org_chart_nodes: OrgChartNodeRow
  organizations: OrganizationRow
  organization_addresses: OrganizationAddressRow
  documents: DocumentRow
  document_versions: DocumentVersionRow
  staff_positions: StaffPositionRow
  position_proposals: PositionProposalRow
  position_job_titles: PositionJobTitleRow
  position_units: PositionUnitRow
  break_glass_accounts: BreakGlassAccountRow
  user_directory: UserDirectoryRow
  audit_events: AuditEventRow
  audit_changes: AuditChangeRow
  my_activity: MyActivityRow
  qualifications: QualificationRow
  jobs: JobRow
}

export interface JobAssignableStaffRow {
  id: string
  display_name: string
  unit_id: string | null
  unit_code: string | null
  unit_name: string | null
  job_title_code: string | null
  job_title_label: string | null
  job_family: string | null
  grade: number | null
  scope_tier: 'station' | 'region' | 'other'
  can_lead: boolean
  can_review: boolean
  has_countersign_qual: boolean
  has_release_qual: boolean
  qualifications: string[]
}

export interface SurveyLineRow {
  id: string
  job_id: string
  survey_audit_id: string | null
  survey_catalog_id: number | null
  description: string | null
  next_due_date: string | null
  postponement_date: string | null
  execution_status: string | null
  range_from_date: string | null
  range_to_date: string | null
  initialized: boolean
  credit_periodical: boolean
  created_at: string
  updated_at: string
  row_version: number
}
