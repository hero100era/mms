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

export type JobType = 'survey' | 'audit' | 'mc_testing' | 'newbuilding' | 'manual_support'
export type JobStatus =
  | 'draft'
  | 'assigned'
  | 'executing'
  | 'pending_review'
  | 'approved'
  | 'completed'
  | 'cancelled'
  | 'rejected'

export type ReportStatus =
  | 'draft'
  | 'onboard_approved'
  | 'countersign_pending'
  | 'under_review'
  | 'approved'
  | 'released'
  | 'superseded'

export interface JobRow {
  id: string
  job_type: JobType
  report_workflow_type_code: string | null
  current_report_id: string | null
  current_report_revision: number | null
  current_report_status: ReportStatus | null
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
  commenced_date?: string | null
  completed_date?: string | null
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
  imo_number: string | null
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
  composed_class_string?: string | null
  delivery_date?: string | null
  is_international_voyage?: boolean | null
  is_commercial?: boolean | null
  is_inland_waterway?: boolean | null
  max_passengers?: number | null
  certified_persons_count?: number | null
  has_ballast_water_tanks?: boolean | null
  is_self_propelled?: boolean | null
  propulsion_power_kw?: number | null
  row_version?: number
  builder_org_id?: string | null
  builder_name?: string | null
  yard_hull_no?: string | null
  imo_exemption_code?: string | null
  imo_exemption_note?: string | null
  identity_label?: string | null
  all_types_iacs?: string[]
  all_types_mms?: string[]
}

export interface ShipTypeRow {
  id: string
  ship_id: string
  type_iacs: string
  type_iacs_name: string
  type_mms: string
  type_mms_name: string
  is_primary: boolean
  created_at: string
  created_by: string | null
  updated_at: string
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
  group_id: number
  group_code: string
  group_name: string
  group_display_order: number
  is_parameterized: boolean
  parameter_template: string | null
  supports_construction_mark?: boolean
  construction_mark?: string | null
  status: 'requested' | 'active' | 'suspended' | 'withdrawn' | 'cancelled'
  effective_status: 'requested' | 'active' | 'suspended' | 'suspended_by_class' | 'withdrawn' | 'cancelled'
  display_order: number
  assigned_date: string | null
  effective_date: string | null
  expiry_date: string | null
  parameter_values: Record<string, string> | null
  resolved_notation: string | null
  approved_by: string | null
  approved_by_name: string | null
  approval_reference: string | null
  survey_request_id: string | null
  job_id: string | null
  remarks: string | null
  is_current: boolean
  row_version: number
  created_by: string | null
  created_by_name: string | null
  created_at: string
  updated_at: string
}

export interface NotationGroupRow {
  id: number
  group_code: string
  group_name: string
  description: string | null
  display_order: number
  separator_before: string | null
  separator_within: string | null
  min_notations: number
  max_notations: number | null
  is_mandatory: boolean
  allows_multiple: boolean
  is_prefix: boolean
  is_active: boolean
  created_at: string
}

export interface NotationGroupRenderingRow {
  id: number
  group_id: number
  group_code: string
  group_name: string
  separator_before: string | null
  separator_within: string | null
  prefix: string | null
  suffix: string | null
  display_order: number
  is_active: boolean
}

export interface ClassNotationCatalogRow {
  id: number
  group_id: number
  group_code: string
  group_name: string
  group_display_order: number
  notation_code: string
  notation_symbol: string | null
  notation_name: string
  description: string | null
  is_parameterized: boolean
  parameter_template: string | null
  applicable_rules: string | null
  rule_reference: string | null
  rule_edition: string | null
  requires_design_review: boolean
  requires_assignment_survey: boolean
  supports_construction_mark?: boolean
  effective_from: string | null
  superseded_date: string | null
  superseded_by: number | null
  superseded_by_code: string | null
  is_active: boolean
  display_order: number
  row_version: number
  created_at: string
  updated_at: string
  ship_type_codes: string[]
  parameter_count: number
  survey_requirement_count: number
}

export interface ClassNotationParameterRow {
  id: number
  notation_id: number
  param_key: string
  label: string
  data_type: string
  unit: string | null
  allowed_values: string[] | null
  min_value: number | null
  max_value: number | null
  regex_pattern: string | null
  is_required: boolean
  default_value: string | null
  display_order: number
}

export interface ClassNotationShipTypeRow {
  notation_id: number
  vessel_type_code: string
  vessel_type_name: string
}

export interface ClassNotationSurveyRequirementRow {
  id: number
  notation_id: number
  survey_catalog_id: number
  survey_catalog_code: string
  survey_catalog_name: string
  is_prerequisite_for_assignment: boolean
  period_months: number | null
  remarks: string | null
  is_active: boolean
}

export interface NotationCompatibilityRow {
  id: number
  notation_id: number
  notation_code: string
  notation_name: string
  related_notation_id: number
  related_notation_code: string
  related_notation_name: string
  compatibility_type: 'requires' | 'incompatible' | 'recommended'
  description: string | null
  is_active: boolean
}

export interface NotationStatusReasonRow {
  code: string
  applies_to: 'suspend' | 'withdraw' | 'reinstate' | 'cancel' | 'amend' | 'supersede'
  label: string
  description: string | null
  is_active: boolean
  display_order: number
}

export interface ShipClassNotationPublicEventRow {
  id: string
  ship_class_notation_id: string
  ship_id: string
  notation_code: string
  notation_name: string
  event_type: string
  from_status: string | null
  to_status: string
  effective_date: string
  reason_code: string | null
  reason_label: string | null
  reason_text: string | null
  parameter_values_before: Record<string, string> | null
  parameter_values_after: Record<string, string> | null
  approval_reference: string | null
  occurred_at: string
}

export interface ShipClassNotationEventRow {
  id: string
  ship_class_notation_id: string
  ship_id: string
  notation_code: string
  notation_name: string
  event_type: string
  from_status: string | null
  to_status: string
  effective_date: string
  reason_code: string | null
  reason_label: string | null
  reason_text: string | null
  internal_note?: string | null
  parameter_values_before: Record<string, string> | null
  parameter_values_after: Record<string, string> | null
  approval_reference: string | null
  survey_request_id?: string | null
  job_id?: string | null
  finding_id?: string | null
  actor_id?: string
  actor_name?: string | null
  occurred_at: string
}

export interface NotationSuspensionCandidateRow {
  ship_class_notation_id: string
  ship_id: string
  ship_name: string
  imo_number: string | null
  responsible_office_unit_id: string | null
  notation_id: number
  notation_code: string
  notation_name: string
  resolved_notation: string | null
  trigger_kind: 'overdue_survey' | 'overdue_condition_of_class'
  source_id: string
  reference_label: string
  due_date: string
  overdue_days: number
}

export interface ShipCertificateEndorsement {
  id: string
  endorsementKind: 'annual' | 'intermediate' | 'periodical' | 'bottom' | 'extension' | 'statement' | string
  anniversaryIndex: number | null
  surveyAuditId: string | null
  endorsedDate: string
  placeEndorsed: string | null
  jobId: string | null
  jobReportId: string | null
  remarks: string | null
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
  class_notation_text?: string | null
  notation_reissue_required?: boolean
  endorsement_profile?: string | null
  endorsements?: ShipCertificateEndorsement[] | null
  utn?: string | null
  place_of_issue?: string | null
  form_data?: Record<string, unknown> | null
  pdf_sha256?: string | null
  signed_at?: string | null
  signer_subject?: string | null
  signature_level?: string | null
  cert_document_id?: string | null
  draft_document_id?: string | null
  document_outcome_code?: string | null
  flag_code_at_issuance?: string | null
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
  ship_class_notation_id?: string | null
  survey_catalog_code: string | null
  survey_catalog_name: string | null
  item_kind: 'survey' | 'audit' | 'doc' | null
  description: string
  survey_cycle_id?: string | null
  obligation_kind?: string | null
  cycle_anniversary_index?: number | null
  last_held_date: string | null
  place_held: string
  completed_for_cycle?: boolean
  commenced_date?: string | null
  commenced_job_id?: string | null
  last_completed_job_id?: string | null
  due_date: string | null
  postponement_date: string | null
  extension_until?: string | null
  extension_basis?: string | null
  extension_document_id?: string | null
  satisfied_by_survey_audit_id?: string | null
  schedule_status: string | null
  schedule_status_name: string | null
  window_from: string | null
  window_to: string | null
  derived_status?: string | null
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
  ship_breakdown_node_id?: string | null
  ship_breakdown_node_path?: string | null
  is_active: boolean
  created_at: string
  updated_at: string
  severity?: string | null
  regulatory_reference?: string | null
  flag_concurrence_doc_id?: string | null
  risk_mitigation?: string | null
}

export interface BreakdownNodeKindRow {
  code: string
  label: string
  description: string | null
  sort_order: number
  is_active: boolean
}

export interface SpaceTypeRow {
  code: string
  label: string
  is_ballast: boolean
  esp_relevant: boolean
  sort_order: number
  is_active: boolean
}

export interface EquipmentTypeRow {
  code: string
  label: string
  category: string
  cms_eligible: boolean
  sort_order: number
  is_active: boolean
}

export interface BreakdownChangeReasonRow {
  code: string
  label: string
  description: string | null
  requires_reference: boolean
  sort_order: number
  is_active: boolean
}

export interface BreakdownTemplateRow {
  id: number
  code: string
  name: string
  description: string | null
  version: string
  status: 'draft' | 'published' | 'retired'
  is_active: boolean
  parent_template_id: number | null
  published_at: string | null
  published_by_name: string | null
  created_at: string
  updated_at: string
  row_version: number
  vessel_type_codes: string[]
  node_count: number
  in_use_ship_count: number
  can_delete: boolean
}

export interface BreakdownTemplateNodeRow {
  id: number
  template_id: number
  parent_node_id: number | null
  code: string
  name: string
  description: string | null
  category: string | null
  node_kind: string
  node_kind_label: string
  space_type: string | null
  space_type_label: string | null
  equipment_type: string | null
  equipment_type_label: string | null
  instance_code_pattern: string | null
  class_notation_id: number | null
  class_notation_code: string | null
  level: number
  sort_order: number
  is_instantiable: boolean
  default_quantity: number
  is_mandatory: boolean
  is_leaf: boolean
  is_active: boolean
  created_at: string
  updated_at: string
  particular_count: number
  survey_item_count: number
}

export interface BreakdownTemplateNodeParticularRow {
  id: number
  template_node_id: number
  template_id: number
  attr_key: string
  attr_title: string
  data_type: string
  default_value: string | null
  selection_options: unknown
  unit: string | null
  is_required: boolean
  is_internal: boolean
  sort_order: number
  created_at: string
  updated_at: string
}

export interface BreakdownTemplateNodeSurveyItemRow {
  id: number
  template_node_id: number
  template_id: number
  survey_catalog_id: number
  survey_catalog_code: string
  survey_catalog_name: string
  scheme: 'CMS' | 'CHS' | 'PERIODIC'
  interval_months: number
  created_at: string
  updated_at: string
}

export interface ShipBreakdownRow {
  id: string
  ship_id: string
  template_id: number | null
  template_code: string | null
  template_name: string | null
  template_version: string | null
  instantiated_at: string
  instantiated_by_name: string | null
  created_at: string
  updated_at: string
  row_version: number
}

export interface ShipBreakdownNodeRow {
  id: string
  ship_breakdown_id: string
  ship_id: string
  parent_node_id: string | null
  template_node_id: number | null
  node_kind: string
  space_type: string | null
  equipment_type: string | null
  code: string
  instance_no: number | null
  name: string
  description: string | null
  depth: number
  sort_order: number
  status: 'active' | 'removed'
  installed_date: string | null
  removed_date: string | null
  replaces_node_id: string | null
  is_from_template: boolean
  is_modified: boolean
  metadata: Record<string, unknown> | null
  created_at: string
  updated_at: string
  row_version: number
}

export interface ShipBreakdownNodeParticularRow {
  id: string
  ship_breakdown_node_id: string
  ship_breakdown_id: string
  ship_id: string
  template_particular_id: number | null
  attr_key: string
  attr_title: string
  attr_value: string | null
  selection_options: unknown
  data_type: string
  unit: string | null
  is_internal: boolean
  is_modified: boolean
  sort_order: number
  created_at: string
  updated_at: string
  row_version: number
}

export interface ShipBreakdownEventRow {
  id: string
  ship_id: string
  ship_breakdown_id: string
  ship_breakdown_node_id: string | null
  node_code: string | null
  node_name: string | null
  event_type: string
  reason_code: string | null
  reason_label: string | null
  public_summary: string | null
  internal_note: string | null
  reference_no: string | null
  job_id: string | null
  old_values: Record<string, unknown> | null
  new_values: Record<string, unknown> | null
  recorded_by_name: string | null
  recorded_at: string
}

export interface ShipBreakdownSurveyItemRow {
  id: string
  ship_id: string
  ship_breakdown_node_id: string
  node_code: string
  node_name: string
  node_status: 'active' | 'removed'
  survey_catalog_id: number
  survey_catalog_code: string
  survey_catalog_name: string
  scheme: 'CMS' | 'CHS' | 'PERIODIC'
  interval_months: number
  last_credited_date: string | null
  last_credited_job_id: string | null
  last_credit_method: 'surveyor_open_up' | 'surveyor_external_running' | 'ce_confirmatory' | 'pms_audit' | 'checklist_auto' | null
  next_due_date: string | null
  postponed_to: string | null
  effective_due_date: string | null
  ce_eligible: boolean
  equipment_cms_eligible: boolean
  postponement_count: number
  status: 'active' | 'retired'
  created_at: string
  updated_at: string
  row_version: number
}

export interface ShipBreakdownConditionRow {
  id: string
  ship_id: string
  ship_breakdown_node_id: string
  node_code: string
  node_name: string
  space_type: string | null
  assessed_date: string
  coating_condition: string | null
  coating_type: string | null
  corrosion_level: string | null
  wastage_pct: number | null
  job_id: string | null
  assessed_by_name: string | null
  remarks: string | null
  created_at: string
  updated_at: string
  row_version: number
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
  portal_visible_party_roles?: string[] | null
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

export type QualificationCategory =
  | 'role_signoff'
  | 'survey_scope'
  | 'vessel_type'
  | 'audit_scheme'
  | 'plan_approval'
  | 'flag_authorization'

export type TrainingKind = 'theoretical' | 'refresher' | 'flag_briefing' | 'regulatory_update'
export type TrainingDeliveryMode = 'classroom' | 'elearning' | 'external' | 'blended'

export interface TrainingCourseRow {
  id: string
  code: string
  title: string
  training_kind: TrainingKind
  delivery_mode: TrainingDeliveryMode
  duration_hours: number
  passing_score: number | null
  validity_months: number | null
  description: string | null
  active: boolean
  prerequisite_for: string[]
  module_codes?: string[]
  created_at: string
  updated_at: string
}

export interface StaffTrainingRecordRow {
  id: string
  user_id: string
  user_name: string | null
  course_id: string
  course_code: string
  course_title: string
  training_kind: TrainingKind
  delivery_mode: TrainingDeliveryMode
  provider_name: string
  instructor_name: string | null
  completed_on: string
  valid_until: string | null
  duration_hours: number
  exam_score: number | null
  passed: boolean
  certificate_ref: string | null
  notes: string | null
  status: 'submitted' | 'verified' | 'rejected'
  verified_by: string | null
  verified_by_name: string | null
  verified_at: string | null
  verify_reason: string | null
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
  convention_code: string | null
  flag_code: string | null
  is_statutory: boolean
}

export interface ClassificationSocietyRow {
  code: string
  name: string
  is_own_society: boolean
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
  flag_code: string | null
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
  suspends_notations?: boolean | null
}

export interface OrgUnitAliasRow {
  id: string
  unit_id: string
  unit_code: string
  unit_name: string
  unit_type: string
  source: 'entra_office' | 'entra_department' | 'entra_extension' | 'hris_code'
  external_key: string
  active: boolean
  created_at: string
}

export interface CertificateTemplateRow {
  code: string
  name: string
  version: string
  cert_code: string | null
  cert_type_description: string | null
  flag_code: string | null
  flag_name: string | null
  flag_fullname: string | null
  validity_type: string | null
  validity_type_name: string | null
  document_outcome_code: string | null
  document_outcome_name: string | null
  category: string | null
  internal_category: string | null
  status: 'draft' | 'published' | 'retired'
  rml_content: string | null
  rml_sha256: string | null
  field_schema: unknown[]
  parent_template_code: string | null
  description: string | null
  published_at: string | null
  published_by: string | null
  retired_at: string | null
  retired_by: string | null
  is_active: boolean
  row_version: number
  created_at: string
  updated_at: string
}

export interface ShipCertificateDataRow {
  id: string
  ship_id: string
  cert_code: string
  form_data: Record<string, unknown>
  last_certificate_id: string | null
  last_template_code: string | null
  updated_at: string
}

export interface ShipFlagHistoryRow {
  id: string
  ship_id: string
  assessment_id: string | null
  previous_flag_code: string
  new_flag_code: string
  effective_date: string
  registry_evidence_doc_id: string
  effected_by: string | null
  effected_at: string
  remarks: string | null
  created_at: string
}

export interface JobReportPriorSurveyRow {
  id: string
  report_id: string
  survey_catalog_id: number
  survey_code: string
  survey_name: string
  cert_code: string | null
  last_held_date: string
  notes: string | null
  created_at: string
  updated_at: string
  row_version: number
}

export interface ApiViews {
  ship_applicability_assessments: ShipApplicabilityAssessmentRow
  ship_applicability_decisions: ShipApplicabilityDecisionRow
  class_admission_assessments: ClassAdmissionAssessmentRow
  class_admission_requirements: ClassAdmissionRequirementRow
  class_admission_standing_rules: ClassAdmissionStandingRuleRow
  class_admission_standing_rule_conditions: ClassAdmissionStandingRuleConditionRow
  class_admission_decisions: ClassAdmissionDecisionRow
  ship_flag_history: ShipFlagHistoryRow
  job_report_prior_surveys: JobReportPriorSurveyRow
  certificate_type_applicability_conditions: CertificateTypeApplicabilityConditionRow
  survey_requests: SurveyRequestRow
  ships: ShipRow
  ship_types: ShipTypeRow
  ship_parties: ShipPartyRow
  ship_class_notations: ShipClassNotationRow
  ship_class_notation_events: ShipClassNotationEventRow
  ship_class_notation_public_events: ShipClassNotationPublicEventRow
  notation_groups: NotationGroupRow
  notation_group_renderings: NotationGroupRenderingRow
  class_notations: ClassNotationCatalogRow
  class_notation_parameters: ClassNotationParameterRow
  class_notation_ship_types: ClassNotationShipTypeRow
  class_notation_survey_requirements: ClassNotationSurveyRequirementRow
  notation_compatibilities: NotationCompatibilityRow
  notation_status_reasons: NotationStatusReasonRow
  notation_suspension_candidates: NotationSuspensionCandidateRow
  ship_certificates: ShipCertificateRow
  ship_survey_audits: ShipSurveyAuditRow
  survey_schedule: SurveyScheduleRow
  ship_survey_cycles: ShipSurveyCycleRow
  ship_survey_schedule_events: ShipSurveyScheduleEventRow
  survey_overdue_worklist: SurveyOverdueWorklistRow
  ship_finding_comments: ShipFindingCommentRow
  breakdown_node_kinds: BreakdownNodeKindRow
  space_types: SpaceTypeRow
  equipment_types: EquipmentTypeRow
  breakdown_change_reasons: BreakdownChangeReasonRow
  breakdown_templates: BreakdownTemplateRow
  breakdown_template_nodes: BreakdownTemplateNodeRow
  breakdown_template_node_particulars: BreakdownTemplateNodeParticularRow
  breakdown_template_node_survey_items: BreakdownTemplateNodeSurveyItemRow
  ship_breakdowns: ShipBreakdownRow
  ship_breakdown_nodes: ShipBreakdownNodeRow
  ship_breakdown_node_particulars: ShipBreakdownNodeParticularRow
  ship_breakdown_public_events: ShipBreakdownEventRow
  ship_breakdown_survey_items: ShipBreakdownSurveyItemRow
  ship_breakdown_conditions: ShipBreakdownConditionRow
  certificate_types: CertificateTypeRow
  certificate_templates: CertificateTemplateRow
  ship_certificate_data: ShipCertificateDataRow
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
  org_unit_aliases: OrgUnitAliasRow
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
  training_courses: TrainingCourseRow
  staff_training_records: StaffTrainingRecordRow
  practical_training_logs: PracticalTrainingLogRow
  activity_monitoring_records: ActivityMonitoringRecordRow
  annual_performance_reviews: AnnualPerformanceReviewRow
  flag_authorizations: FlagAuthorizationRow
  certificate_document_outcomes: CertificateDocumentOutcomeRow
  maritime_conventions: MaritimeConventionRow
  plan_approval_types: PlanApprovalTypeRow
  flag_convention_applicabilities: FlagConventionApplicabilityRow
  ro_delegation_instruments: RoDelegationInstrumentRow
  flag_cert_matrices: FlagCertMatrixRow
  flag_survey_matrices: FlagSurveyMatrixRow
  flag_plan_matrices: FlagPlanMatrixRow
  flag_case_authorizations: FlagCaseAuthorizationRow
  flag_authorization_evaluations: FlagAuthorizationEvaluationRow
  external_admin_certificates: ExternalAdminCertificateRow
  retroactive_requirements: RetroactiveRequirementRow
  retroactive_requirement_conditions: RetroactiveRequirementConditionRow
  ship_retroactive_requirements: ShipRetroactiveRequirementRow
  qual_matrix_rows: QualMatrixRow
  qual_matrix_columns: QualMatrixColumn
  qual_matrix_cell_rules: QualMatrixCellRule
  qual_training_modules: QualTrainingModuleRow
  qual_training_module_dependencies: QualTrainingModuleDependencyRow
  qual_matrix_row_module_maps: QualMatrixRowModuleMapRow
  qual_training_plans: QualTrainingPlanRow
  qual_course_enrollments: QualCourseEnrollmentRow
  qual_remedial_cases: QualRemedialCaseRow
  jobs: JobRow
  client_jobs: ClientJobRow
  report_workflow_types: ReportWorkflowTypeRow
  report_amendment_reasons: ReportAmendmentReasonRow
  checklist_templates: ChecklistTemplateRow
  checklist_results: ChecklistResultRow
  pa_comment_responses: PaCommentResponsesRow
  pa_comments: PaCommentsRow
  pa_construction_contracts: PaConstructionContractsRow
  pa_consultations: PaConsultationsRow
  pa_document_revisions: PaDocumentRevisionsRow
  pa_documents: PaDocumentsRow
  pa_letter_items: PaLetterItemsRow
  pa_letters: PaLettersRow
  pa_project_discipline_members: PaProjectDisciplineMembersRow
  pa_project_disciplines: PaProjectDisciplinesRow
  pa_project_parties: PaProjectPartiesRow
  pa_project_vessels: PaProjectVesselsRow
  pa_projects: PaProjectsRow
  pa_ship_approved_documents: PaShipApprovedDocumentsRow
  pa_submissions: PaSubmissionsRow
  pa_survey_attention: PaSurveyAttentionRow
  staff_pa_qualifications: StaffPaQualificationsRow
}

export interface PracticalTrainingLogRow {
  id: string
  job_id: string | null
  job_description: string | null
  job_type: string | null
  activity_kind: 'field_survey' | 'plan_approval' | 'audit' | 'works_inspection'
  activity_ref: string | null
  module_code: string | null
  plan_id: string | null
  survey_line_id: string | null
  qualification_code: string
  qualification_name: string
  trainee_user_id: string
  trainee_name: string | null
  mentor_user_id: string
  mentor_name: string | null
  activity_date: string
  vessel_type_code: string | null
  role_performed: 'observed' | 'assisted' | 'led_under_supervision'
  competency_rating: 'satisfactory' | 'needs_improvement' | 'unsatisfactory'
  remarks: string | null
  signed_off_at: string | null
  signed_off_by: string | null
  signed_off_by_name: string | null
  created_at: string
}

export interface ActivityMonitoringRecordRow {
  id: string
  monitored_user_id: string
  monitored_user_name: string | null
  monitor_user_id: string
  monitor_user_name: string | null
  job_id: string | null
  job_description: string | null
  qualification_code: string | null
  qualification_name: string | null
  monitoring_date: string
  monitoring_kind: 'field_survey' | 'audit_witness' | 'plan_approval_review' | 'works_inspection' | 'office_review'
  outcome: 'satisfactory' | 'satisfactory_with_observations' | 'unsatisfactory'
  next_monitoring_due: string
  findings_summary: string
  corrective_action: string | null
  report_document_id: string | null
  review_status?: 'submitted' | 'verified' | 'remedial_opened'
  reviewed_by?: string | null
  reviewed_by_name?: string | null
  reviewed_at?: string | null
  eval_safety_awareness?: string | null
  eval_requirements_application?: string | null
  eval_technical_capability?: string | null
  eval_related_requirements?: string | null
  eval_reporting_communication?: string | null
  conclusion_capability?: string | null
  conclusion_improvements?: string | null
  conclusion_recommended_training?: string | null
  review_notes?: string | null
  created_at: string
}

export interface AnnualPerformanceReviewRow {
  id: string
  user_id: string
  staff_name: string | null
  reviewer_id: string
  reviewer_name: string | null
  review_year: number
  review_date: string
  qualifications_maintained: boolean
  monitoring_evaluated: boolean
  outcome: 'continued' | 'training_recommended' | 'scope_adjusted' | 'remedial_required'
  training_needs_notes: string | null
  remarks: string | null
  created_at: string
}

export type FlagAuthorityKind = 'flag_state' | 'notified_body' | 'approved_body'

export interface FlagAuthorizationRow {
  id: string
  user_id: string
  user_name: string | null
  authority_kind: FlagAuthorityKind
  flag_code: string
  flag_name: string | null
  scope_codes: string[]
  status: 'active' | 'suspended' | 'revoked'
  valid_from: string | null
  valid_until: string | null
  granted_by: string
  granted_by_name: string | null
  grant_reason: string
  suspended_at: string | null
  suspended_by: string | null
  suspend_reason: string | null
  revoked_at: string | null
  revoked_by: string | null
  revoke_reason: string | null
  is_currently_active: boolean
  created_at: string
}

export interface StaffQualificationReadiness {
  user_id: string
  qualification_code: string
  qualification_name: string
  ready: boolean
  required_courses: Array<{
    course_id: string
    code: string
    title: string
    is_refresher: boolean
    satisfied: boolean
    completed_on: string | null
    valid_until: string | null
  }>
  missing_courses_count: number
  min_practical_count: number
  signed_practical_count: number
  practical_satisfied: boolean
  monitoring_status: 'current' | 'due_soon' | 'overdue' | 'unsatisfactory' | 'none'
  next_monitoring_due: string | null
}

export interface StaffCompetencyDossier {
  generated_at: string
  staff: {
    id: string
    display_name: string
    email: string | null
    status: string
    job_title: string | null
    job_family: string | null
    grade: number | null
    unit_code: string | null
    unit_name: string | null
  }
  qualifications: Array<{
    id: string
    qualification_code: string
    qualification_name: string
    category: string
    status: string
    valid_from: string | null
    valid_until: string | null
    vessel_type_codes: string[]
    flag_codes: string[]
    granted_by_name: string | null
    grant_reason: string
    is_currently_active: boolean
  }>
  flagAuthorizations: Array<{
    id: string
    authority_kind: FlagAuthorityKind
    flag_code: string
    scope_codes: string[]
    status: string
    valid_from: string | null
    valid_until: string | null
    granted_by_name: string | null
    grant_reason: string
    is_currently_active: boolean
  }>
  trainingRecords: Array<{
    id: string
    course_code: string
    course_title: string
    training_kind: string
    provider_name: string
    completed_on: string
    valid_until: string | null
    duration_hours: number
    exam_score: number | null
    passed: boolean
    status: string
    verified_by_name: string | null
    verified_at: string | null
  }>
  practicalLogs: Array<{
    id: string
    job_description: string | null
    qualification_code: string
    qualification_name: string
    activity_date: string
    vessel_type_code: string | null
    role_performed: string
    competency_rating: string
    mentor_name: string | null
    signed_off_at: string | null
    signed_off_by_name: string | null
    remarks: string | null
  }>
  monitoringRecords: Array<{
    id: string
    job_description: string | null
    qualification_code: string | null
    monitoring_date: string
    monitoring_kind: string
    outcome: string
    next_monitoring_due: string
    monitor_name: string | null
    findings_summary: string
    corrective_action: string | null
  }>
  matrix?: StaffMatrixGridData
  profile?: StaffCompetencyProfile
  trainingPlans?: Array<{
    id: string
    title: string
    plan_kind: string
    status: string
    target_completion_date: string | null
    assigned_tutor_name: string | null
    completed_at: string | null
  }>
  courseEnrollments?: Array<{
    id: string
    course_code: string
    course_title: string
    enrollment_reason: string
    due_date: string | null
    grace_until: string | null
    status: string
    completed_at: string | null
  }>
  remedialCases?: Array<{
    id: string
    source_type: string
    affected_row_codes: string[]
    status: string
    reason: string
    opened_by_role: string
    created_at: string
    closed_at: string | null
  }>
}

export interface QualExpiryReminderResult {
  enqueued: boolean
  outbox_id: string | null
  within_days: number
  total_items: number
  expiring_qualifications_count: number
  expiring_flags_count: number
  expiring_matrix_count?: number
  due_monitoring_count: number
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
  monitoring_status?: 'current' | 'due_soon' | 'overdue' | 'unsatisfactory' | 'none'
  next_monitoring_due?: string | null
  flag_codes?: string[]
  matrix_match_status?: 'matched' | 'partial' | 'missing' | 'not_applicable'
  matrix_matched_cells?: string[]
  matrix_missing_cells?: string[]
  has_suspended_matrix?: boolean
}

export interface SurveyLineRow {
  id: string
  job_id: string
  survey_audit_id: string | null
  survey_catalog_id: number | null
  description: string | null
  due_date: string | null
  postponement_date: string | null
  execution_status: string | null
  window_from: string | null
  window_to: string | null
  completed_date?: string | null
  initialized: boolean
  credit_periodical: boolean
  is_advance_survey?: boolean
  advance_mode?: 'keep_expiry_add_surveys' | 'amend_expiry' | null
  amended_anniversary_date?: string | null
  advance_reason?: string | null
  dispensation_i_14_g?: boolean
  posted_report_id?: string | null
  created_at: string
  updated_at: string
  row_version: number
}

export type QualMatrixSection = 'class' | 'class_module' | 'statutory' | 'auditor' | 'plan_approval' | 'materials_testing' | 'technical'
export type QualMatrixLevel = 'T' | 'Q' | 'L'
export type QualMatrixBasisType =
  | 'training_and_practical'
  | 'grandfathered'
  | 'prior_ro_transfer'
  | 'compliance_override'

export interface QualMatrixRow {
  code: string
  section: QualMatrixSection
  label: string
  description: string | null
  sort_order: number
  vessel_type_iacs_codes?: string[]
  vessel_type_mms_codes?: string[]
  certificate_type_code: string | null
  survey_catalog_codes?: string[]
  reverification_months: number | null
  active?: boolean
}

export interface QualMatrixColumn {
  section: QualMatrixSection
  code: string
  group_label: string | null
  label: string
  survey_audit_type_codes?: string[]
  sort_order: number
}

export interface QualMatrixCellRule {
  row_code: string
  section: QualMatrixSection
  col_code: string
  is_applicable: boolean
  min_practical_count: number
  note: string | null
}

export interface StaffMatrixEntry {
  id: string
  row_code: string
  col_code: string
  level: QualMatrixLevel
  status: 'active' | 'suspended' | 'revoked'
  valid_from: string | null
  valid_until: string | null
  basis_type: QualMatrixBasisType
  evidence_note: string | null
  granted_by_name: string | null
  grant_reason: string
}

export interface StaffMatrixGridData {
  rows: QualMatrixRow[]
  columns: QualMatrixColumn[]
  cellRules: QualMatrixCellRule[]
  entries: StaffMatrixEntry[]
  practicalCounts?: Array<{
    row_code: string
    col_code: string | null
    signed_off_count: number
  }>
}

export interface StaffMatrixPayload extends StaffMatrixGridData {
  staff: {
    id: string
    display_name: string
    email: string | null
    status: string
  }
}

export interface StaffMatrixSaveChange {
  row_code: string
  col_code: string
  level: QualMatrixLevel | null
  valid_until?: string | null
}

export interface StaffMatrixSaveResult {
  updated_count: number
  revoked_count: number
}

export interface StaffCompetencyProfile {
  is_exclusive: boolean
  academic_qualification?: string | null
  prior_maritime_years?: number | null
  prior_ro_name?: string | null
  entry_verified_at?: string | null
  is_authorized_trainer: boolean
  is_authorized_tutor: boolean
  is_authorized_monitor: boolean
  monitoring_interval_months: number
  grace_period_months: number
  english_proficiency_verified?: boolean
  english_proficiency_note?: string | null
}

export interface QualTrainingModuleRow {
  code: string
  module_type: 'T' | 'P'
  title: string
  description: string | null
  ro_code_ref: string | null
  learning_objectives?: string | null
  training_scope?: string | null
  evaluation_criteria?: string | null
  is_general: boolean
  min_exam_score: number
  min_practical_count: number
  max_delivery_months?: number | null
  min_classroom_pct?: number | null
  max_exam_attempts?: number | null
  active: boolean
  course_codes: string[]
  matrix_row_codes: string[]
  prerequisite_codes?: string[]
}

export interface QualTrainingModuleDependencyRow {
  module_code: string
  module_title: string
  module_type: 'T' | 'P'
  prerequisite_module_code: string
  prerequisite_title: string
  prerequisite_type: 'T' | 'P'
  dependency_kind: 'strict' | 'recommended'
}

export interface QualTrainingPlanRow {
  id: string
  user_id: string
  staff_name: string | null
  title: string
  plan_kind: 'onboarding' | 'scope_expansion' | 'remedial' | 'prior_ro_transfer'
  status: 'draft' | 'pending_approval' | 'active' | 'completed' | 'cancelled' | 'rejected'
  target_completion_date: string | null
  assigned_tutor_id: string | null
  assigned_tutor_name: string | null
  prepared_by?: string
  prepared_by_name: string | null
  approved_by?: string | null
  approved_by_name?: string | null
  approved_at: string | null
  rejection_reason?: string | null
  completed_at: string | null
  notes: string | null
  created_at: string
  target_count: number
  granted_count: number
  module_count: number
  completed_module_count: number
}

export interface QualCourseEnrollmentRow {
  id: string
  user_id: string
  staff_name: string | null
  course_code: string
  course_title: string
  plan_id: string | null
  module_code: string | null
  remedial_case_id: string | null
  enrollment_reason: 'training_plan' | 'refresher' | 'regulatory_update' | 'remedial'
  affected_row_codes: string[]
  due_date: string | null
  grace_until: string | null
  status: 'enrolled' | 'in_progress' | 'completed' | 'overdue' | 'waived'
  completed_record_id: string | null
  completed_at: string | null
  enrolled_by_name: string | null
  created_at: string
}

export interface QualRemedialCaseRow {
  id: string
  user_id: string
  staff_name: string | null
  source_type: 'unqualified_survey' | 'psc_detention' | 'internal_audit' | 'monitoring_unsatisfactory' | 'flag_feedback'
  job_id: string | null
  affected_row_codes: string[]
  suspend_immediately: boolean
  status: 'open' | 'in_remediation' | 'ready_for_reinstatement' | 'reinstatement_proposed' | 'closed' | 'closed_reinstated' | 'closed_revoked'
  reinstatement_proposed_by?: string | null
  reinstatement_proposed_by_name?: string | null
  reinstatement_proposed_at?: string | null
  reinstatement_proposal_notes?: string | null
  closed_by?: string | null
  closed_by_name?: string | null
  opened_by: string
  opened_by_name: string | null
  opened_by_role: string
  reason: string
  probation_monitoring_months: number
  closed_at: string | null
  closure_notes: string | null
  created_at: string
  total_requirements: number
  completed_requirements: number
}

export interface TrainingPlanCreateResult {
  plan_id: string
  targets_count: number
  enrolled_modules: number
  enrolled_courses: number
}

export interface TrainingPlanDetail {
  plan: {
    id: string
    user_id: string
    staff_name: string | null
    title: string
    plan_kind: string
    status: string
    target_completion_date: string | null
    assigned_tutor_id: string | null
    assigned_tutor_name: string | null
    prepared_by?: string
    prepared_by_name: string | null
    approved_by?: string | null
    approved_by_name?: string | null
    approved_at?: string | null
    rejection_reason?: string | null
    notes: string | null
    created_at: string
    completed_at: string | null
  }
  targets: Array<{
    id: string
    row_code: string
    row_label: string
    section: string
    col_code: string
    target_level: QualMatrixLevel
    status: 'in_progress' | 'ready_for_grant' | 'recommended' | 'granted' | 'cancelled'
    recommended_by?: string | null
    recommended_by_name?: string | null
    recommended_at?: string | null
    recommendation_notes?: string | null
    granted_by?: string | null
    granted_by_name?: string | null
    granted_at: string | null
    current_matrix_level?: QualMatrixLevel | null
    trainee_granted_at?: string | null
  }>
  modules: Array<{
    id: string
    module_code: string
    module_type: 'T' | 'P'
    title: string
    ro_code_ref: string | null
    evaluation_criteria?: string | null
    prerequisite_codes?: string[]
    min_exam_score: number
    min_practical_count: number
    status: 'enrolled' | 'in_progress' | 'credit_requested' | 'examined_passed' | 'examined_failed' | 'failed' | 'tutor_confirmed' | 'exempted_prior_ro'
    exam_date: string | null
    exam_score: number | null
    exam_method: string | null
    examined_by_name: string | null
    examined_at: string | null
    exam_remarks: string | null
    tutor_confirmed_by_name: string | null
    tutor_confirmed_at: string | null
    tutor_remarks: string | null
    short_term_eval_notes?: string | null
    exemption_reason?: string | null
    exemption_requested_by?: string | null
    exemption_requested_by_name?: string | null
    exemption_requested_at?: string | null
    exempted_by_name?: string | null
    signed_off_practical_count: number
  }>
  courses: Array<{
    id: string
    course_code: string
    course_title: string
    module_code: string | null
    due_date: string | null
    grace_until: string | null
    status: string
    completed_at: string | null
  }>
}

export interface RemedialCaseOpenResult {
  case_id: string
  suspended_cells: number
  requirements_count: number
}

export interface QualComplianceSweepResult {
  monitoring_suspended_cells: number
  refresher_suspended_cells: number
  inactivity_suspended_cells?: number
  overdue_enrollments_marked?: number
  total_suspended_cells: number
}


export interface QualMatrixRowModuleMapRow {
  row_code: string
  row_label: string
  section: QualMatrixSection
  col_code: string
  module_code: string
  module_title: string
  module_type: 'T' | 'P'
}

export interface TrainingPathPreviewResult {
  row_code: string
  col_code: string
  modules: Array<{
    code: string
    module_type: 'T' | 'P'
    title: string
    ro_code_ref: string | null
    is_general: boolean
    depth: number
    prerequisites: string[]
  }>
  courses: Array<{
    course_code: string
    course_title: string
    training_kind: string
    duration_hours: number | null
  }>
}

export interface ClientJobRow {
  id: string
  job_type: JobType
  survey_request_id: string | null
  survey_request_no: string | null
  ship_id: string | null
  ship_name: string | null
  ship_imo_number: string | null
  org_id: string | null
  org_name: string | null
  job_status: JobStatus
  description: string | null
  location: string | null
  created_at: string
  updated_at: string
}

export interface ClientJobReportRow {
  report_id: string
  job_id: string
  job_type: JobType
  ship_id: string | null
  ship_name: string | null
  ship_imo_number: string | null
  revision_no: number
  workflow_type_code: string
  released_at: string
  report_document_id: string | null
  public_findings: Array<Record<string, unknown>>
  certificate_lines: Array<Record<string, unknown>>
  survey_lines: Array<Record<string, unknown>>
}

export interface ReportWorkflowTypeRow {
  code: string
  name: string
  job_type: string
  countersign_policy: 'never' | 'if_lead_lacks_release' | 'always'
  review_policy: 'mandatory' | 'optional'
  release_action_code: string
  countersign_action_code: string | null
  submit_deadline_days: number | null
  requires_attendance: boolean
  requires_onboard_approval?: boolean
  is_active: boolean
  document_requirements: Array<{
    id: number
    docType: string
    vesselTypeMms: string | null
    surveyAuditTypeCode: string | null
    description: string
    isActive: boolean
  }>
}

export interface ReportAmendmentReasonRow {
  code: string
  name: string
  is_active: boolean
}

export interface ChecklistTemplateRow {
  code: string
  survey_catalog_id: number
  survey_catalog_code?: string | null
  survey_catalog_name: string | null
  survey_catalog_is_periodical?: boolean | null
  workflow_type_code: string | null
  name: string
  version: string
  status: 'draft' | 'published' | 'retired'
  description: string | null
  is_active: boolean
  row_version: number
  created_at: string
  updated_at: string
  published_version_id?: string | null
  published_version_number?: number | null
  draft_version_id?: string | null
  draft_version_number?: number | null
  section_count: number
}

export interface ChecklistResultRow {
  code: string
  description: string
  outcome: 'satisfactory' | 'deficient' | 'not_applicable' | 'not_examined'
  requires_remark: boolean
  requires_finding: boolean
  credits_breakdown_item: boolean
  sort_order: number
}

export interface JobReportWorklistRow {
  job_report_id: string
  job_id: string
  revision_no: number
  workflow_type_code: string
  workflow_type_name: string
  status: ReportStatus
  job_type: JobType
  ship_id: string | null
  ship_name: string | null
  ship_imo_number: string | null
  prepared_by: string
  prepared_by_name: string | null
  reviewer_user_id: string | null
  reviewer_user_name: string | null
  last_attendance_date: string | null
  submit_deadline_days: number | null
  days_since_attendance: number | null
  is_overdue: boolean
  updated_at: string
}

export interface SurveyScheduleRow {
  id: string
  ship_id: string | null
  ship_name: string | null
  imo_number: string | null
  flag_code: string | null
  flag_is_hssc: boolean
  flag_amend_expiry_on_advance: boolean
  org_id: string | null
  certificate_id: string | null
  certificate_type_code: string | null
  certificate_expiry_date: string | null
  survey_catalog_id: number | null
  survey_catalog_code: string | null
  survey_catalog_name: string | null
  hssc_resolution: string | null
  survey_cycle_id: string | null
  cycle_kind: string | null
  anniversary_month: number | null
  anniversary_day: number | null
  cycle_start_date: string | null
  cycle_expiry_date: string | null
  cycle_is_provisional?: boolean | null
  harmonised_with_id: string | null
  obligation_kind: string | null
  cycle_anniversary_index: number | null
  description: string
  last_held_date: string | null
  place_held: string
  completed_for_cycle?: boolean
  commenced_date: string | null
  due_date: string | null
  window_from: string | null
  window_to: string | null
  extension_until: string | null
  extension_basis: string | null
  extension_document_id: string | null
  postponement_date: string | null
  satisfied_by_survey_audit_id: string | null
  is_ordered: boolean
  is_active: boolean
  derived_status: 'not_due' | 'in_window' | 'due' | 'overdue' | 'extended' | 'in_progress' | 'waived' | 'completed' | 'inactive'
  days_to_window_end: number | null
  certificate_validity_status: 'valid' | 'expired' | 'invalid_overdue' | null
}

export interface ShipSurveyCycleRow {
  id: string
  ship_id: string
  cycle_kind: 'hssc' | 'class' | 'certificate' | 'ism' | 'isps' | 'mlc' | 'tailshaft' | 'boiler'
  certificate_id: string | null
  anniversary_month: number
  anniversary_day: number
  cycle_start_date: string
  cycle_expiry_date: string
  harmonised_with_id: string | null
  is_provisional?: boolean
  status: 'active' | 'superseded'
  supersedes_id: string | null
  basis_note: string | null
  created_at: string
  updated_at: string
}

export interface ShipSurveyScheduleEventRow {
  id: string
  ship_id: string
  survey_cycle_id: string | null
  survey_audit_id: string | null
  event_type: string
  legal_basis: string | null
  before_values: Record<string, unknown> | null
  after_values: Record<string, unknown> | null
  job_id: string | null
  job_report_id: string | null
  authorisation_document_id: string | null
  actor_id: string | null
  occurred_at: string
}

export interface SurveyOverdueWorklistRow {
  survey_audit_id: string
  ship_id: string
  ship_name: string
  imo_number: string | null
  flag_code: string
  flag_is_hssc: boolean
  responsible_office_unit_id: string | null
  certificate_id: string | null
  certificate_type_code: string | null
  survey_catalog_id: number | null
  survey_catalog_code: string | null
  survey_catalog_name: string | null
  cycle_kind: string | null
  obligation_kind: string | null
  description: string
  due_date: string | null
  window_from: string | null
  window_to: string | null
  extension_until: string | null
  postponement_date: string | null
  derived_status: string
  overdue_days: number
  certificate_validity_status: 'valid' | 'expired' | 'invalid_overdue' | null
  recommended_action: 'class_suspension_review' | 'flag_notification_invalid_cert' | 'audit_overdue_review'
}

export interface CertificateDocumentOutcomeRow {
  code: string
  name: string
  description: string
  is_statutory_certificate: boolean
  creates_vessel_certificate: boolean
  is_active: boolean
}

export interface MaritimeConventionRow {
  code: string
  name: string
  short_name: string
  imo_instrument: string | null
  is_active: boolean
}

export interface PlanApprovalTypeRow {
  code: string
  name: string
  category: string
  certificate_type_code: string | null
  certificate_type_name: string | null
  convention_code: string | null
  flag_code: string | null
  description: string | null
  is_active: boolean
}

export interface FlagConventionApplicabilityRow {
  id: string
  flag_code: string
  flag_name: string
  convention_code: string
  convention_short_name: string
  convention_name: string
  party_status: 'party' | 'non_party' | 'territorial_extension' | 'denounced' | 'unknown'
  entry_into_force_date: string | null
  effective_from: string | null
  effective_to: string | null
  domestic_legislation_ref: string | null
  notes: string | null
  source_document_id: string | null
  status: 'draft' | 'pending_review' | 'active' | 'suspended' | 'superseded'
  version_no: number
  supersedes_id: string | null
  created_by: string | null
  created_at: string
  submitted_by: string | null
  submitted_at: string | null
  approved_by: string | null
  approved_at: string | null
  updated_at: string
}

export interface RoDelegationInstrumentRow {
  id: string
  flag_code: string
  flag_name: string
  instrument_type: 'ro_agreement' | 'addendum' | 'circular' | 'authorization_letter' | 'suspension_notice'
  reference_no: string
  title: string
  signed_date: string | null
  effective_from: string | null
  effective_to: string | null
  contact_name: string | null
  contact_email: string | null
  contact_phone: string | null
  source_document_id: string | null
  status: 'draft' | 'pending_review' | 'active' | 'suspended' | 'superseded'
  suspension_reason: string | null
  suspended_at: string | null
  suspended_by: string | null
  version_no: number
  supersedes_id: string | null
  created_by: string | null
  created_at: string
  submitted_by: string | null
  submitted_at: string | null
  approved_by: string | null
  approved_at: string | null
  updated_at: string
  cert_matrix_count: number
  survey_matrix_count: number
  plan_matrix_count: number
}

export type CertMatrixAuthLevel = 'full' | 'case_by_case' | 'admin_only' | 'none'
export type SurveyMatrixAuthLevel = 'full' | 'case_by_case' | 'none'
export type PlanMatrixAuthLevel = 'full_approval' | 'review_and_recommend' | 'case_by_case' | 'none'

export interface FlagCertMatrixRow {
  id: string
  instrument_id: string
  instrument_reference_no: string
  instrument_status: string
  flag_code: string
  cert_code: string
  cert_description: string
  convention_code: string | null
  document_outcome_code: string
  document_outcome_name: string
  full_term_auth: CertMatrixAuthLevel
  short_term_auth: CertMatrixAuthLevel
  conditional_auth: CertMatrixAuthLevel
  endorse_auth: CertMatrixAuthLevel
  extend_auth: CertMatrixAuthLevel
  exemption_auth: CertMatrixAuthLevel
  template_code: string | null
  max_validity_months: number | null
  ship_type_iacs: string | null
  min_gt: number | null
  max_gt: number | null
  notes: string | null
  updated_at: string
}

export interface FlagSurveyMatrixRow {
  id: string
  instrument_id: string
  instrument_reference_no: string
  instrument_status: string
  flag_code: string
  survey_catalog_id: number
  survey_catalog_code: string
  survey_catalog_name: string
  certificate_type_code: string | null
  survey_audit_type_code: string | null
  item_kind: string
  auth_level: SurveyMatrixAuthLevel
  notes: string | null
  updated_at: string
}

export interface FlagPlanMatrixRow {
  id: string
  instrument_id: string
  instrument_reference_no: string
  instrument_status: string
  flag_code: string
  plan_type_code: string
  plan_type_name: string
  plan_category: string
  certificate_type_code: string
  convention_code: string | null
  auth_level: PlanMatrixAuthLevel
  notes: string | null
  updated_at: string
}

export interface FlagCaseAuthorizationRow {
  id: string
  flag_code: string
  flag_name: string
  ship_id: string
  ship_name: string
  imo_number: string | null
  auth_scope: 'certificate' | 'survey' | 'plan'
  cert_code: string | null
  survey_catalog_id: number | null
  survey_catalog_code: string | null
  survey_catalog_name: string | null
  plan_type_code: string | null
  plan_type_name: string | null
  operation_code: string | null
  reference_no: string
  effective_from: string | null
  effective_to: string | null
  max_validity_months: number | null
  conditions_text: string | null
  source_document_id: string | null
  status: 'draft' | 'pending_review' | 'active' | 'used' | 'expired' | 'revoked'
  created_by: string | null
  created_at: string
  submitted_by: string | null
  submitted_at: string | null
  approved_by: string | null
  approved_at: string | null
}

export interface FlagAuthorizationEvaluationRow {
  id: string
  ship_id: string
  ship_name: string
  imo_number: string | null
  flag_code: string
  eval_scope: 'certificate' | 'survey' | 'plan'
  cert_code: string | null
  survey_catalog_id: number | null
  plan_type_code: string | null
  convention_code: string | null
  operation_code: string
  decision: 'AUTHORIZED' | 'NOT_AUTHORIZED' | 'APPROVAL_REQUIRED' | 'UNDETERMINED'
  auth_level: string | null
  document_outcome_code: string | null
  template_code: string | null
  max_validity_months: number | null
  instrument_id: string | null
  instrument_version: number | null
  case_authorization_id: string | null
  convention_applicability_id: string | null
  personnel_user_id: string | null
  personnel_authorized: boolean | null
  reason_code: string
  reason_detail: string
  evaluated_at: string
  evaluated_by: string | null
  job_id: string | null
  certificate_line_id: string | null
}

export interface ExternalAdminCertificateRow {
  id: string
  ship_id: string
  ship_name: string
  imo_number: string | null
  flag_code: string
  flag_name: string
  cert_code: string
  job_id: string | null
  certificate_line_id: string | null
  evaluation_id: string | null
  status: 'pending_submission' | 'submitted_to_admin' | 'admin_issued' | 'admin_rejected' | 'cancelled'
  submitted_at: string | null
  submitted_by: string | null
  submission_reference: string | null
  admin_response_at: string | null
  admin_certificate_no: string | null
  admin_issue_date: string | null
  admin_expiry_date: string | null
  admin_document_id: string | null
  linked_certificate_id: string | null
  notes: string | null
  created_at: string
  updated_at: string
}

export interface RetroactiveRequirementRow {
  id: string
  code: string
  title: string
  description: string
  verification_guidance: string | null
  source_authority: 'imo' | 'iacs' | 'flag' | 'class_rule'
  requirement_category: 'statutory' | 'class'
  convention_code: string | null
  convention_short_name: string | null
  flag_code: string | null
  flag_name: string | null
  regulatory_reference: string
  effective_date: string
  due_rule_type: 'fixed_date' | 'first_survey_on_or_after' | 'first_survey_any_on_or_after' | 'first_intermediate_or_renewal_on_or_after' | 'next_drydock_on_or_after' | 'immediate'
  due_survey_catalog_id: number | null
  due_survey_catalog_code: string | null
  due_survey_catalog_name: string | null
  fixed_due_date: string | null
  not_later_than_date: string | null
  requires_plan_approval: boolean
  plan_approval_type_code: string | null
  status: 'draft' | 'published' | 'superseded' | 'withdrawn'
  supersedes_id: string | null
  approved_by: string | null
  approved_at: string | null
  approval_reason: string | null
  published_at: string | null
  withdrawn_by: string | null
  withdrawn_at: string | null
  withdrawal_reason: string | null
  created_at: string
  created_by: string | null
  updated_at: string
  updated_by: string | null
  row_version: number
  affected_certificate_codes: string[]
  condition_count: number
  applicable_count: number
  closed_count: number
  overdue_count: number
  exempted_count: number
  not_applicable_count: number
}

export interface RetroactiveRequirementConditionRow {
  id: number
  retroactive_requirement_id: string
  condition_type: string
  condition_operator: 'eq' | 'neq' | 'in' | 'not_in'
  condition_value: string
  condition_group: number
  created_at: string
}

export interface ShipRetroactiveRequirementRow {
  id: string
  ship_id: string
  imo_number: string | null
  ship_name: string
  retroactive_requirement_id: string
  requirement_code: string
  requirement_title: string
  requirement_description: string
  verification_guidance: string | null
  source_authority: 'imo' | 'iacs' | 'flag' | 'class_rule'
  requirement_category: 'statutory' | 'class'
  convention_code: string | null
  requirement_flag_code: string | null
  regulatory_reference: string
  effective_date: string
  due_rule_type: string
  requires_plan_approval: boolean
  plan_approval_type_code: string | null
  requirement_status: string
  applicability_status: 'applicable' | 'not_applicable_verified' | 'exempted' | 'superseded'
  applicability_reason: string | null
  applicability_snapshot: Record<string, unknown>
  computed_due_date: string | null
  due_survey_audit_id: string | null
  due_survey_description: string | null
  due_survey_catalog_code: string | null
  finding_comment_id: string | null
  finding_status: string | null
  finding_due_date: string | null
  finding_postponed_due_date: string | null
  flag_concurrence_doc_id: string | null
  compliance_state: 'open' | 'postponed' | 'overdue' | 'closed' | 'exempted' | 'not_applicable' | 'superseded'
  exemption_document_id: string | null
  exclusion_reason: string | null
  evaluated_at: string
  closed_job_id: string | null
  closed_report_id: string | null
  closed_at: string | null
  row_version: number
}

export interface ShipApplicabilityAssessmentRow {
  id: string
  ship_id: string
  context: string
  revision_no: number
  status: string
  effective_date: string
  input_snapshot: Record<string, unknown>
  input_digest: string
  activated_by: string | null
  activated_at: string | null
  activation_ref: string | null
  created_at: string
  updated_at: string
  row_version: number
}

export interface ShipApplicabilityDecisionRow {
  id: string
  assessment_id: string
  target_kind: string
  target_code: string
  decision: 'REQUIRED' | 'CONDITIONAL' | 'NOT_APPLICABLE' | 'UNDETERMINED'
  delegation_route: string | null
  reason_code: string | null
  explanation: string | null
  clause_reference: string | null
  missing_inputs: string[]
  materialized_survey_cycle_id: string | null
  materialized_survey_audit_id: string | null
  created_at: string
  updated_at: string
}

export interface ClassAdmissionAssessmentRow {
  id: string
  ship_id: string
  survey_request_id: string | null
  final_entry_job_id: string | null
  assessment_revision: number
  entry_route: 'pr1a' | 'pr1a_delivery' | 'pr1d' | 'readmission' | 'flag_change_only' | 'ho_review'
  statutory_route: 'pr12' | 'pr28' | 'none'
  status: 'draft' | 'submitted' | 'scope_approved' | 'interim_issued' | 'final_entered' | 'rejected' | 'withdrawn' | 'superseded'
  request_received_date: string
  delivery_date: string | null
  previous_society: string | null
  previous_society_qscs: boolean | null
  previous_class_status: string | null
  previous_flag_code: string | null
  proposed_flag_code: string | null
  status_source: 'losing_society' | 'owner' | null
  vessel_age_years: number | null
  input_snapshot: Record<string, unknown>
  procedure_manifest: Array<{ procedure: string; revision: string }>
  scope_digest: string
  submitted_by: string | null
  submitted_at: string | null
  approved_by: string | null
  approved_at: string | null
  interim_issued_at: string | null
  final_entry_at: string | null
  created_at: string
  updated_at: string
  row_version: number
  linked_job_id?: string | null
  linked_job_status?: string | null
  linked_report_id?: string | null
  linked_report_revision_no?: number | null
  linked_report_status?: string | null
}

export interface ClassAdmissionRequirementRow {
  id: string
  assessment_id: string
  requirement_code: string
  source: 'baseline' | 'standing_rule' | 'custom'
  standing_rule_id: string | null
  procedure_code: string
  procedure_revision: string
  clause_reference: string
  kind: string
  blocks_stage: 'interim' | 'full_term' | 'statutory_certificate' | 'none'
  owner_department_type: 'ho_toca' | 'plan_approval_centre' | 'local_office'
  responsible_society: 'gaining' | 'losing' | 'flag' | 'owner'
  mandatory: boolean
  credit_periodical: boolean
  cert_code: string | null
  survey_catalog_id: number | null
  description: string
  evidence_required: string | null
  status: 'open' | 'in_progress' | 'satisfied' | 'waived' | 'carried_over'
  resolution_remarks: string | null
  evidence_document_id: string | null
  linked_request_item_id: string | null
  linked_survey_line_id: string | null
  resolved_by: string | null
  resolved_at: string | null
  created_at: string
  updated_at: string
}

export interface ClassAdmissionDecisionRow {
  id: string
  assessment_id: string
  decision: 'issue_interim' | 'withdraw_interim' | 'final_entry' | 'reject' | 'defer'
  effective_date: string
  decision_basis: string
  decision_document_id: string | null
  approved_by: string
  approved_at: string
  prior_decision_id: string | null
}

export interface CertificateTypeApplicabilityConditionRow {
  id: number
  certificate_type_code: string
  certificate_type_name: string
  condition_type: string
  condition_operator: 'eq' | 'neq' | 'in' | 'not_in'
  condition_value: string
  condition_group: number
  clause_reference: string | null
  created_at: string
}

export interface ClassAdmissionStandingRuleRow {
  id: string
  rule_code: string
  entry_route: string
  statutory_route: string
  procedure_code: string
  procedure_revision: string
  clause_reference: string
  kind: string
  blocks_stage: 'interim' | 'full_term' | 'statutory_certificate' | 'none'
  owner_department_type: 'ho_toca' | 'plan_approval_centre' | 'local_office'
  responsible_society: 'gaining' | 'losing' | 'flag' | 'owner'
  mandatory: boolean
  survey_catalog_id: number | null
  cert_code: string | null
  description: string
  evidence_required: string | null
  effective_from: string
  effective_to: string | null
  is_active: boolean
  created_at: string
  updated_at: string
  row_version: number
}

export interface ClassAdmissionStandingRuleConditionRow {
  id: number
  standing_rule_id: string
  rule_code: string
  condition_type: string
  condition_operator: 'eq' | 'neq' | 'in' | 'not_in'
  condition_value: string
  condition_group: number
  created_at: string
}

export interface PaCommentResponsesRow {
  id: string | null
  comment_id: string | null
  project_id: string | null
  document_id: string | null
  responder_org_id: string | null
  responder_org_name: string | null
  body: string | null
  proposed_revision_id: string | null
  created_at: string | null
  created_by: string | null
  created_by_name: string | null
}

export interface PaCommentsRow {
  id: string | null
  project_id: string | null
  project_no: string | null
  document_id: string | null
  document_no: string | null
  document_title: string | null
  revision_id: string | null
  revision_label: string | null
  discipline_id: string | null
  comment_no: number | null
  severity: string | null
  rule_reference: string | null
  title: string | null
  body: string | null
  status: string | null
  raised_by: string | null
  raised_by_name: string | null
  raised_at: string | null
  closed_by: string | null
  closed_by_name: string | null
  closed_at: string | null
  closure_note: string | null
  resolved_in_revision_id: string | null
  created_at: string | null
  updated_at: string | null
  row_version: number | null
}

export interface PaConstructionContractsRow {
  id: string | null
  project_id: string | null
  contract_kind: string | null
  contract_ref: string | null
  signed_date: string | null
  parent_contract_id: string | null
  parent_contract_ref: string | null
  class_rules_edition: string | null
  evidence_document_id: string | null
  active_vessel_count: number | null
  created_at: string | null
  created_by: string | null
  updated_at: string | null
  updated_by: string | null
  row_version: number | null
}

export interface PaConsultationsRow {
  id: string | null
  project_id: string | null
  project_no: string | null
  document_id: string | null
  document_no: string | null
  document_title: string | null
  revision_id: string | null
  revision_label: string | null
  requesting_discipline_id: string | null
  target_discipline_row_code: string | null
  target_discipline_label: string | null
  assigned_user_id: string | null
  assigned_user_name: string | null
  question: string | null
  status: string | null
  response_text: string | null
  responded_by: string | null
  responded_by_name: string | null
  responded_at: string | null
  created_at: string | null
  updated_at: string | null
  row_version: number | null
}

export interface PaDocumentRevisionsRow {
  id: string | null
  document_id: string | null
  project_id: string | null
  document_no: string | null
  document_title: string | null
  discipline_row_code: string | null
  plan_type_code: string | null
  primary_discipline_id: string | null
  revision_label: string | null
  core_version_id: string | null
  core_document_id: string | null
  core_revision_no: number | null
  file_name: string | null
  mime_type: string | null
  byte_size: number | null
  scan_status: string | null
  storage_path: string | null
  submission_id: string | null
  submission_no: number | null
  submission_status: string | null
  status: string | null
  project_vessel_ids: string[] | null
  vessel_count: number | null
  created_at: string | null
  created_by: string | null
  updated_at: string | null
  updated_by: string | null
  row_version: number | null
  stamped_core_version_id: string | null
  stamped_core_document_id: string | null
  stamped_core_revision_no: number | null
  stamped_file_name: string | null
  stamped_mime_type: string | null
  stamped_byte_size: number | null
  stamped_scan_status: string | null
  stamped_at: string | null
  stamped_by: string | null
}

export interface PaDocumentsRow {
  id: string | null
  project_id: string | null
  project_no: string | null
  document_no: string | null
  title: string | null
  discipline_row_code: string | null
  discipline_label: string | null
  plan_type_code: string | null
  plan_type_name: string | null
  is_statutory: boolean | null
  purpose: string | null
  primary_discipline_id: string | null
  primary_discipline_description: string | null
  default_vessel_scope: string | null
  alteration_basis_kind: string | null
  alteration_basis_date: string | null
  alteration_rules_edition: string | null
  core_document_id: string | null
  status: string | null
  revision_count: number | null
  latest_revision_label: string | null
  latest_revision_status: string | null
  created_at: string | null
  created_by: string | null
  updated_at: string | null
  updated_by: string | null
  row_version: number | null
}

export interface PaLetterItemsRow {
  id: string | null
  letter_id: string | null
  project_id: string | null
  letter_no: string | null
  letter_status: string | null
  document_id: string | null
  document_no: string | null
  document_title: string | null
  discipline_row_code: string | null
  revision_id: string | null
  revision_label: string | null
  determination: string | null
  conditions_text: string | null
  requires_survey_verification: boolean | null
  verification_scope: string | null
  project_vessel_ids: string[] | null
  created_at: string | null
  updated_at: string | null
  row_version: number | null
}

export interface PaLettersRow {
  id: string | null
  project_id: string | null
  project_no: string | null
  project_title: string | null
  discipline_id: string | null
  letter_no: string | null
  letter_kind: string | null
  status: string | null
  title: string | null
  summary_notes: string | null
  prepared_by: string | null
  prepared_by_name: string | null
  issued_by: string | null
  issued_by_name: string | null
  issued_at: string | null
  superseded_by_letter_id: string | null
  pdf_document_id: string | null
  pdf_version_id: string | null
  render_status: string | null
  render_error: string | null
  item_count: number | null
  created_at: string | null
  updated_at: string | null
  row_version: number | null
}

export interface PaProjectDisciplineMembersRow {
  discipline_id: string | null
  project_id: string | null
  user_id: string | null
  user_name: string | null
  member_role: string | null
  added_at: string | null
}

export interface PaProjectDisciplinesRow {
  id: string | null
  project_id: string | null
  project_no: string | null
  project_title: string | null
  discipline_row_code: string | null
  discipline_label: string | null
  description: string | null
  status: string | null
  office_unit_id: string | null
  handling_unit_id: string | null
  lead_user_id: string | null
  lead_user_name: string | null
  reviewer_user_id: string | null
  reviewer_user_name: string | null
  closed_at: string | null
  closed_by: string | null
  close_reason: string | null
  created_at: string | null
  updated_at: string | null
  row_version: number | null
}

export interface PaProjectPartiesRow {
  id: string | null
  project_id: string | null
  org_id: string | null
  org_name: string | null
  org_type: string | null
  party_role: string | null
  created_at: string | null
  created_by: string | null
  updated_at: string | null
  updated_by: string | null
  row_version: number | null
}

export interface PaProjectVesselsRow {
  id: string | null
  project_id: string | null
  ship_id: string | null
  ship_name: string | null
  identity_label: string | null
  imo_number: string | null
  yard_hull_no: string | null
  builder_org_id: string | null
  builder_name: string | null
  flag_code: string | null
  type_iacs: string | null
  type_mms: string | null
  all_types_iacs: string[] | null
  all_types_mms: string[] | null
  scope_col_codes: string[] | null
  ship_status: string | null
  contract_date: string | null
  keel_laid_date: string | null
  delivery_date: string | null
  contract_id: string | null
  contract_ref: string | null
  contract_kind: string | null
  contract_signed_date: string | null
  contract_rules_edition: string | null
  contract_basis: string | null
  option_exercised_date: string | null
  rules_edition: string | null
  basis_note: string | null
  is_active: boolean | null
  series_size: number | null
  created_at: string | null
  created_by: string | null
  updated_at: string | null
  updated_by: string | null
  row_version: number | null
}

export interface PaProjectsRow {
  id: string | null
  project_no: string | null
  project_kind: string | null
  title: string | null
  office_unit_id: string | null
  office_unit_code: string | null
  office_unit_name: string | null
  handling_unit_id: string | null
  handling_unit_code: string | null
  handling_unit_name: string | null
  class_admission_requirement_id: string | null
  status: string | null
  closed_reason: string | null
  active_vessel_count: number | null
  contract_count: number | null
  primary_applicant_name: string | null
  created_at: string | null
  created_by: string | null
  updated_at: string | null
  updated_by: string | null
  row_version: number | null
}

export interface PaShipApprovedDocumentsRow {
  ship_id: string | null
  project_id: string | null
  project_no: string | null
  project_kind: string | null
  document_id: string | null
  document_no: string | null
  document_title: string | null
  discipline_row_code: string | null
  discipline_label: string | null
  plan_type_code: string | null
  revision_id: string | null
  revision_label: string | null
  core_version_id: string | null
  letter_item_id: string | null
  letter_id: string | null
  letter_no: string | null
  issued_at: string | null
  pdf_document_id: string | null
  pdf_version_id: string | null
  determination: string | null
  conditions_text: string | null
  requires_survey_verification: boolean | null
  verification_scope: string | null
}

export interface PaSubmissionsRow {
  id: string | null
  project_id: string | null
  project_no: string | null
  submission_no: number | null
  transmittal_ref: string | null
  submitted_by_org_id: string | null
  submitted_by_org_name: string | null
  status: string | null
  submitted_at: string | null
  acknowledged_at: string | null
  acknowledged_by: string | null
  acknowledged_by_name: string | null
  revision_count: number | null
  created_at: string | null
  created_by: string | null
  updated_at: string | null
  updated_by: string | null
  row_version: number | null
}

export interface PaSurveyAttentionRow {
  id: string | null
  letter_item_id: string | null
  letter_id: string | null
  letter_no: string | null
  project_id: string | null
  project_no: string | null
  project_title: string | null
  document_id: string | null
  document_no: string | null
  document_title: string | null
  discipline_row_code: string | null
  revision_id: string | null
  revision_label: string | null
  determination: string | null
  conditions_text: string | null
  verification_scope: string | null
  project_vessel_id: string | null
  ship_id: string | null
  ship_name: string | null
  imo_number: string | null
  yard_hull_no: string | null
  survey_job_id: string | null
  status: string | null
  verified_by: string | null
  verified_by_name: string | null
  verified_at: string | null
  verification_note: string | null
  evidence_document_id: string | null
  created_at: string | null
  updated_at: string | null
  row_version: number | null
}

export interface StaffPaQualificationsRow {
  user_id: string | null
  display_name: string | null
  discipline_row_code: string | null
  discipline_label: string | null
  scope_col_code: string | null
  scope_col_label: string | null
  level: string | null
  status: string | null
  valid_from: string | null
  valid_to: string | null
}
