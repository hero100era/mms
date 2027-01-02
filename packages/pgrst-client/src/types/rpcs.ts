import type {
  AttendanceRecordRow,
  AuditEventRow,
  BillingMilestoneRow,
  DocumentRow,
  DocumentVersionRow,
  JobParticipantRow,
  JobReviewRow,
  JobRow,
  JobAssignableStaffRow,
  QualExpiryReminderResult,
  StaffCompetencyDossier,
  StaffMatrixPayload,
  StaffMatrixSaveChange,
  StaffMatrixSaveResult,
  TrainingPlanCreateResult,
  TrainingPlanDetail,
  TrainingPathPreviewResult,
  ClientJobReportRow,
  JobReportWorklistRow,
  RemedialCaseOpenResult,
  QualComplianceSweepResult,
  StaffQualificationReadiness,
  SurveyLineRow,
  JobType,
} from './views.ts'
import type {
  AssignableRoleRow,
  ExplainAuthorityResult,
  ExternalUserMembershipRow,
  ExternalUserRow,
  MyAssignmentRow,
  MyContactRow,
  MyOrganizationRow,
  MyQualificationRow,
  OrgMemberRow,
  StaffAssignmentRow,
  StaffDirectoryRow,
} from './views.ts'

export interface OrgChartUnitNode {
  id: string
  code: string
  name: string
  unit_type: string
  parent_id: string | null
  region_code: string | null
  level: number
  path: string
  direct_staff_count: number
  subtree_staff_count?: number
  child_unit_count: number
}

export interface OrgChartUnitBranchResult {
  selected_unit: OrgChartUnitNode | null
  ancestors: OrgChartUnitNode[]
  children: OrgChartUnitNode[]
  matching_units: OrgChartUnitNode[]
  total_active_units: number
  my_unit_id: string | null
}

export interface OrgChartStaffRow {
  user_id: string
  display_name: string
  email: string | null
  status?: string
  job_title_code: string | null
  job_title: string | null
  job_title_zh?: string | null
  job_family: string | null
  unit_id: string | null
  unit_code: string | null
  unit_name: string | null
  unit_type: string | null
  region_code?: string | null
  unit_path?: string | null
  line_manager_id: string | null
  manager_name?: string | null
  manager_email?: string | null
  manager_job_title_code?: string | null
  manager_job_title?: string | null
  direct_reports_count: number
  subtree_reports_count?: number
  level?: number
}

export interface OrgChartStaffSearchResult {
  total_count: number
  page: number
  page_size: number
  rows: OrgChartStaffRow[]
  facets: {
    job_families: string[]
    regions: string[]
  }
}

export interface OrgChartPagedStaff {
  total_count: number
  page: number
  page_size: number
  rows: OrgChartStaffRow[]
}

export interface OrgChartPersonFocusResult {
  person: OrgChartStaffRow
  management_chain: OrgChartStaffRow[]
  direct_reports: OrgChartPagedStaff
  peers: OrgChartPagedStaff
}

export interface ApiRpcs {
  ship_type_add: {
    args: {
      p_ship_id: string
      p_type_iacs: string
      p_type_mms: string
      p_is_primary?: boolean
      p_reason?: string | null
    }
    result: string
  }
  ship_type_remove: {
    args: {
      p_ship_type_id: string
      p_reason: string
    }
    result: boolean
  }
  ship_update_particulars: {
    args: {
      p_ship_id: string
      p_expected_row_version: number
      p_reason: string
      p_flag_code?: string | null
      p_delivery_date?: string | null
      p_gross_tonnage?: number | null
      p_deadweight?: number | null
      p_length?: number | null
      p_is_international_voyage?: boolean | null
      p_is_commercial?: boolean | null
      p_is_inland_waterway?: boolean | null
      p_max_passengers?: number | null
      p_certified_persons_count?: number | null
      p_has_ballast_water_tanks?: boolean | null
      p_propulsion_power_kw?: number | null
      p_port_of_registry?: string | null
      p_call_sign?: string | null
      p_mmsi_number?: string | null
      p_is_self_propelled?: boolean | null
      p_status?: string | null
    }
    result: number
  }
  survey_request_item_add: {
    args: {
      p_request_id: string
      p_survey_audit_id?: string | null
      p_survey_catalog_id?: number | null
      p_finding_comment_id?: string | null
      p_ship_breakdown_survey_item_id?: string | null
      p_notes?: string | null
    }
    result: string
  }
  ship_applicability_preview: {
    args: { p_ship_id: string; p_effective_date?: string }
    result: Record<string, unknown>
  }
  ship_applicability_create: {
    args: { p_ship_id: string; p_context?: string; p_effective_date?: string; p_reason?: string }
    result: string
  }
  ship_applicability_activate: {
    args: { p_assessment_id: string; p_idempotency_key: string; p_reason?: string }
    result: Record<string, unknown>
  }
  class_admission_preview: {
    args: { p_ship_id: string; p_inputs?: Record<string, unknown> }
    result: Record<string, unknown>
  }
  class_admission_create: {
    args: { p_ship_id: string; p_inputs?: Record<string, unknown>; p_reason?: string }
    result: string
  }
  class_admission_submit: {
    args: { p_assessment_id: string; p_expected_version: number; p_reason?: string }
    result: number
  }
  class_admission_approve_scope: {
    args: { p_assessment_id: string; p_expected_version: number; p_reason?: string }
    result: number
  }
  class_admission_update_requirement: {
    args: { p_requirement_id: string; p_status: string; p_reason: string; p_evidence_document_id?: string | null }
    result: void
  }
  class_admission_add_requirement: {
    args: {
      p_assessment_id: string
      p_procedure_code: string
      p_clause_reference: string
      p_kind: string
      p_blocks_stage: string
      p_owner_department_type: string
      p_responsible_society: string
      p_description: string
      p_reason: string
      p_procedure_revision?: string | null
      p_mandatory?: boolean | null
      p_evidence_required?: string | null
      p_due_date?: string | null
      p_survey_catalog_id?: number | null
      p_cert_code?: string | null
    }
    result: string
  }
  class_admission_remove_requirement: {
    args: { p_requirement_id: string; p_reason: string }
    result: void
  }
  class_admission_standing_rule_upsert: {
    args: {
      p_rule_code: string
      p_procedure_code: string
      p_clause_reference: string
      p_kind: string
      p_blocks_stage: string
      p_owner_department_type: string
      p_responsible_society: string
      p_description: string
      p_reason: string
      p_id?: string | null
      p_entry_route?: string | null
      p_statutory_route?: string | null
      p_procedure_revision?: string | null
      p_mandatory?: boolean | null
      p_survey_catalog_id?: number | null
      p_cert_code?: string | null
      p_evidence_required?: string | null
      p_effective_from?: string | null
      p_effective_to?: string | null
      p_is_active?: boolean | null
    }
    result: string
  }
  class_admission_standing_rule_toggle: {
    args: { p_id: string; p_is_active: boolean; p_reason: string }
    result: void
  }
  class_admission_standing_rule_condition_create: {
    args: {
      p_standing_rule_id: string
      p_condition_type: string
      p_condition_operator?: string | null
      p_condition_value?: string | null
      p_condition_group?: number | null
      p_reason?: string | null
    }
    result: number
  }
  class_admission_standing_rule_condition_delete: {
    args: { p_id: number; p_reason: string }
    result: void
  }
  class_admission_create_survey_request: {
    args: {
      p_assessment_id: string
      p_port_name: string
      p_requested_date?: string
      p_scope_description?: string | null
      p_auto_accept?: boolean
      p_idempotency_key?: string | null
      p_reason?: string
    }
    result: {
      assessmentId: string
      requestId: string
      requestNo: string
      itemsAdded: number
      autoAccepted: boolean
      jobId: string | null
      idempotentReplay: boolean
    }
  }
  class_admission_gate_status: {
    args: { p_job_report_id: string }
    result: {
      hasAdmission: boolean
      assessmentId?: string
      shipId?: string
      status?: string
      entryRoute?: string
      statutoryRoute?: string
      openHoBlockers?: Array<{
        id: string
        requirementCode: string
        ownerDepartmentType: string
        procedureCode: string
        clauseReference: string
        description: string
        status: string
        dueDate: string | null
      }>
      openHoCount?: number
      openSurveyBlockersCount?: number
      interimExpiryDate?: string | null
      flagChangeEffected?: boolean
      willAutoIssueInterim?: boolean
    }
  }
  class_admission_create_final_entry_ms_job: {
    args: {
      p_assessment_id: string
      p_full_term_expiry_date?: string | null
      p_upgrade_interim_statutory?: boolean | null
      p_description?: string | null
      p_reason?: string | null
    }
    result: {
      assessmentId: string
      jobId: string
    }
  }
  job_report_prior_survey_upsert: {
    args: {
      p_report_id: string
      p_survey_catalog_id: number
      p_last_held_date: string
      p_notes?: string | null
    }
    result: string
  }
  job_report_prior_survey_delete: {
    args: {
      p_prior_survey_id: string
    }
    result: void
  }
  ship_flag_change_effect: {
    args: {
      p_assessment_id: string
      p_registry_evidence_doc_id: string
      p_expected_version: number
      p_effective_date?: string | null
      p_remarks?: string | null
    }
    result: Record<string, unknown>
  }
  survey_request_configure_admission: {
    args: {
      p_request_id: string
      p_inputs?: Record<string, unknown>
      p_reason?: string
    }
    result: string
  }
  class_admission_decide: {
    args: {
      p_assessment_id: string
      p_decision: 'issue_interim' | 'withdraw_interim' | 'final_entry' | 'reject' | 'defer'
      p_effective_date: string
      p_decision_basis: string
      p_expected_version: number
      p_decision_document_id?: string | null
      p_full_term_expiry_date?: string | null
      p_upgrade_interim_statutory?: boolean | null
    }
    result: string
  }
  certificate_applicability_rule_create: {
    args: {
      p_certificate_type_code: string
      p_condition_type: string
      p_condition_operator?: 'eq' | 'neq' | 'in' | 'not_in'
      p_condition_value: string
      p_condition_group?: number
      p_clause_reference?: string | null
      p_reason: string
    }
    result: number
  }
  certificate_applicability_rule_delete: {
    args: {
      p_id: number
      p_reason: string
    }
    result: void
  }
  ship_detail: {
    args: {
      p_ship_id: string
    }
    result: unknown
  }
  ship_notation_request: {
    args: {
      p_ship_id: string
      p_notation_id: number
      p_parameter_values?: Record<string, string> | null
      p_effective_date?: string | null
      p_expiry_date?: string | null
      p_display_order?: number
      p_survey_request_id?: string | null
      p_remarks?: string | null
      p_construction_mark?: string | null
    }
    result: string
  }
  ship_notation_assign: {
    args: {
      p_ship_class_notation_id: string
      p_expected_row_version: number
      p_assigned_date?: string | null
      p_effective_date?: string | null
      p_approval_reference?: string | null
      p_job_id?: string | null
      p_remarks?: string | null
    }
    result: null
  }
  ship_notation_suspend: {
    args: {
      p_ship_class_notation_id: string
      p_expected_row_version: number
      p_reason_code: string
      p_reason_text?: string | null
      p_effective_date?: string | null
      p_finding_id?: string | null
      p_internal_note?: string | null
    }
    result: null
  }
  ship_notation_reinstate: {
    args: {
      p_ship_class_notation_id: string
      p_expected_row_version: number
      p_reason_code: string
      p_reason_text?: string | null
      p_effective_date?: string | null
      p_approval_reference?: string | null
      p_job_id?: string | null
      p_internal_note?: string | null
    }
    result: null
  }
  ship_notation_withdraw: {
    args: {
      p_ship_class_notation_id: string
      p_expected_row_version: number
      p_reason_code: string
      p_reason_text?: string | null
      p_effective_date?: string | null
      p_internal_note?: string | null
    }
    result: null
  }
  ship_notation_cancel: {
    args: {
      p_ship_class_notation_id: string
      p_expected_row_version: number
      p_reason_code: string
      p_reason_text?: string | null
      p_internal_note?: string | null
    }
    result: null
  }
  ship_notation_amend_parameters: {
    args: {
      p_ship_class_notation_id: string
      p_expected_row_version: number
      p_parameter_values: Record<string, string>
      p_reason_code: string
      p_reason_text?: string | null
      p_effective_date?: string | null
      p_internal_note?: string | null
    }
    result: null
  }
  ship_notation_convert: {
    args: {
      p_ship_class_notation_id: string
      p_expected_row_version: number
      p_target_notation_id: number
      p_parameter_values?: Record<string, string> | null
      p_reason_code?: string
      p_reason_text?: string | null
      p_effective_date?: string | null
      p_approval_reference?: string | null
    }
    result: string
  }
  ship_notation_preview_string: {
    args: {
      p_ship_id: string
      p_add_notation_id?: number | null
      p_add_parameter_values?: Record<string, string> | null
      p_remove_ship_notation_id?: string | null
      p_add_construction_mark?: string | null
    }
    result: {
      currentString: string | null
      previewString: string | null
      advisories: Array<{ kind: string; message: string; groupCode?: string; recommendedCode?: string }>
    }
  }
  ship_notation_bulk_transfer: {
    args: {
      p_ship_id: string
      p_items: Array<{ notation_id: number; parameter_values?: Record<string, string> | null; display_order?: number; remarks?: string | null }>
      p_survey_request_id?: string | null
      p_remarks?: string | null
    }
    result: { createdIds: string[]; count: number }
  }
  class_notation_upsert: {
    args: {
      p_id?: number | null
      p_expected_row_version?: number | null
      p_group_id: number
      p_notation_code: string
      p_notation_symbol?: string | null
      p_notation_name: string
      p_description?: string | null
      p_is_parameterized?: boolean
      p_parameter_template?: string | null
      p_applicable_rules?: string | null
      p_rule_reference?: string | null
      p_rule_edition?: string | null
      p_requires_design_review?: boolean
      p_requires_assignment_survey?: boolean
      p_effective_from?: string | null
      p_superseded_date?: string | null
      p_superseded_by?: number | null
      p_is_active?: boolean
      p_display_order?: number
      p_ship_type_codes?: string[] | null
      p_supports_construction_mark?: boolean
    }
    result: number
  }
  class_notation_delete: {
    args: { p_id: number }
    result: null
  }
  class_notation_parameter_upsert: {
    args: {
      p_id?: number | null
      p_notation_id: number
      p_param_key: string
      p_label: string
      p_data_type?: string
      p_unit?: string | null
      p_allowed_values?: string[] | null
      p_min_value?: number | null
      p_max_value?: number | null
      p_regex_pattern?: string | null
      p_is_required?: boolean
      p_default_value?: string | null
      p_display_order?: number
    }
    result: number
  }
  class_notation_parameter_delete: {
    args: { p_parameter_id: number }
    result: null
  }
  class_notation_survey_requirement_upsert: {
    args: {
      p_notation_id: number
      p_survey_catalog_id: number
      p_is_prerequisite_for_assignment?: boolean
      p_period_months?: number | null
      p_remarks?: string | null
      p_is_active?: boolean
    }
    result: number
  }
  class_notation_survey_requirement_delete: {
    args: { p_id: number }
    result: null
  }
  notation_compatibility_upsert: {
    args: {
      p_notation_id: number
      p_related_notation_id: number
      p_compatibility_type: 'requires' | 'incompatible' | 'recommended'
      p_description?: string | null
      p_is_active?: boolean
    }
    result: number
  }
  notation_compatibility_delete: {
    args: { p_id: number }
    result: null
  }
  notation_group_rendering_upsert: {
    args: {
      p_group_id: number
      p_separator_before?: string | null
      p_separator_within?: string | null
      p_prefix?: string | null
      p_suffix?: string | null
      p_display_order?: number
      p_is_active?: boolean
    }
    result: number
  }
  notation_group_rendering_delete: {
    args: { p_id: number }
    result: null
  }
  ship_breakdown_tree: {
    args: {
      p_ship_id: string
      p_parent_node_id?: string | null
      p_include_removed?: boolean
    }
    result: unknown
  }
  ship_breakdown_node_detail: {
    args: { p_node_id: string }
    result: unknown
  }
  ship_breakdown_search: {
    args: {
      p_ship_id: string
      p_query?: string | null
      p_node_kind?: string | null
      p_space_type?: string | null
      p_include_removed?: boolean
      p_equipment_type?: string | null
    }
    result: unknown
  }
  ship_breakdown_items_due: {
    args: {
      p_ship_id: string
      p_horizon_days?: number
    }
    result: unknown
  }
  ship_breakdown_template_diff: {
    args: {
      p_ship_id: string
      p_new_template_id: number
    }
    result: unknown
  }
  breakdown_template_create: {
    args: {
      p_code: string
      p_name: string
      p_version?: string
      p_description?: string | null
      p_vessel_type_codes?: string[] | null
      p_clone_from_template_id?: number | null
      p_reason?: string | null
    }
    result: number
  }
  breakdown_template_update: {
    args: {
      p_template_id: number
      p_name: string
      p_description?: string | null
      p_vessel_type_codes?: string[] | null
      p_expected_row_version?: number | null
      p_reason?: string | null
    }
    result: number
  }
  breakdown_template_delete: {
    args: {
      p_template_id: number
      p_reason?: string | null
    }
    result: number
  }
  breakdown_template_publish: {
    args: {
      p_template_id: number
      p_expected_row_version?: number | null
      p_reason?: string | null
    }
    result: number
  }
  breakdown_template_retire: {
    args: {
      p_template_id: number
      p_expected_row_version?: number | null
      p_reason?: string | null
    }
    result: number
  }
  breakdown_template_node_upsert: {
    args: {
      p_template_id: number
      p_code: string
      p_name: string
      p_node_kind?: string
      p_parent_node_id?: number | null
      p_node_id?: number | null
      p_description?: string | null
      p_space_type?: string | null
      p_equipment_type?: string | null
      p_instance_code_pattern?: string | null
      p_class_notation_id?: number | null
      p_sort_order?: number
      p_is_instantiable?: boolean
      p_default_quantity?: number
      p_is_mandatory?: boolean
      p_is_leaf?: boolean
    }
    result: number
  }
  breakdown_template_node_delete: {
    args: {
      p_template_node_id: number
      p_reason?: string | null
    }
    result: number
  }
  breakdown_template_node_particular_upsert: {
    args: {
      p_template_node_id: number
      p_attr_key: string
      p_attr_title: string
      p_data_type?: string
      p_default_value?: string | null
      p_selection_options?: unknown
      p_unit?: string | null
      p_is_required?: boolean
      p_is_internal?: boolean
      p_sort_order?: number
      p_particular_id?: number | null
    }
    result: number
  }
  breakdown_template_node_particular_delete: {
    args: { p_particular_id: number }
    result: number
  }
  breakdown_template_node_survey_item_upsert: {
    args: {
      p_template_node_id: number
      p_survey_catalog_id: number
      p_scheme?: string
      p_interval_months?: number
    }
    result: number
  }
  breakdown_template_node_survey_item_delete: {
    args: { p_survey_item_id: number }
    result: number
  }
  ship_breakdown_instantiate: {
    args: {
      p_ship_id: string
      p_template_id: number
      p_quantities?: Record<string, number>
      p_excluded_template_node_ids?: number[]
      p_reason?: string | null
    }
    result: string
  }
  ship_breakdown_clone: {
    args: {
      p_target_ship_id: string
      p_source_ship_id: string
      p_reason?: string | null
    }
    result: string
  }
  ship_breakdown_node_add: {
    args: {
      p_ship_id: string
      p_code: string
      p_name: string
      p_node_kind?: string
      p_parent_node_id?: string | null
      p_space_type?: string | null
      p_equipment_type?: string | null
      p_description?: string | null
      p_installed_date?: string | null
      p_sort_order?: number
      p_reason_code?: string | null
      p_public_summary?: string | null
      p_internal_note?: string | null
      p_reference_no?: string | null
      p_job_id?: string | null
    }
    result: string
  }
  ship_breakdown_node_update: {
    args: {
      p_node_id: string
      p_name: string
      p_description?: string | null
      p_node_kind?: string | null
      p_space_type?: string | null
      p_equipment_type?: string | null
      p_installed_date?: string | null
      p_sort_order?: number | null
      p_expected_row_version?: number | null
      p_reason_code?: string | null
      p_public_summary?: string | null
      p_internal_note?: string | null
    }
    result: string
  }
  ship_breakdown_node_move: {
    args: {
      p_node_id: string
      p_new_parent_node_id?: string | null
      p_sort_order?: number | null
      p_expected_row_version?: number | null
      p_reason_code?: string | null
      p_public_summary?: string | null
      p_internal_note?: string | null
    }
    result: string
  }
  ship_breakdown_node_particulars_save: {
    args: {
      p_node_id: string
      p_particulars: Array<{
        attrKey: string
        attrTitle?: string
        attrValue: string | null
        dataType?: string
        unit?: string | null
        isInternal?: boolean
        sortOrder?: number
      }>
      p_expected_row_version?: number | null
      p_reason_code?: string | null
      p_public_summary?: string | null
      p_internal_note?: string | null
    }
    result: string
  }
  ship_breakdown_node_remove: {
    args: {
      p_node_id: string
      p_removed_date?: string | null
      p_reason_code?: string | null
      p_expected_row_version?: number | null
      p_public_summary?: string | null
      p_internal_note?: string | null
      p_reference_no?: string | null
      p_job_id?: string | null
    }
    result: string
  }
  ship_breakdown_node_replace: {
    args: {
      p_old_node_id: string
      p_new_name?: string | null
      p_new_code?: string | null
      p_installed_date?: string | null
      p_expected_row_version?: number | null
      p_reason_code?: string | null
      p_public_summary?: string | null
      p_internal_note?: string | null
      p_reference_no?: string | null
      p_job_id?: string | null
    }
    result: string
  }
  ship_breakdown_apply_template_upgrade: {
    args: {
      p_ship_id: string
      p_new_template_id: number
      p_add_template_node_ids?: number[]
      p_expected_row_version?: number | null
      p_reason?: string | null
    }
    result: string
  }
  ship_breakdown_condition_record: {
    args: {
      p_node_id: string
      p_assessed_date?: string | null
      p_coating_condition?: string | null
      p_coating_type?: string | null
      p_corrosion_level?: string | null
      p_wastage_pct?: number | null
      p_job_id?: string | null
      p_remarks?: string | null
    }
    result: string
  }
  survey_request_detail: {
    args: {
      p_request_id: string
      p_include_stations?: boolean
      p_include_audit?: boolean
    }
    result: unknown
  }
  survey_request_create: {
    args: {
      p_ship_id: string | null
      p_org_id: string
      p_office_unit_id: string | null
      p_port_name?: string | null
      p_port_country?: string
      p_port_code?: string | null
      p_estimated_arrival: string
      p_estimated_departure: string
      p_survey_types: string[]
      p_scope_description?: string | null
      p_agent_contact?: Record<string, unknown>
      p_request_kind?: 'ship' | 'doc' | null
      p_additional_emails?: string[]
    }
    result: string
  }
  survey_request_submit: {
    args: {
      p_id: string
      p_reason?: string
    }
    result: string
  }
  survey_request_accept: {
    args: {
      p_id: string
      p_reason: string
      p_triage_notes?: string
    }
    result: void
  }
  survey_request_request_clarification: {
    args: {
      p_id: string
      p_reason: string
      p_notes?: string
    }
    result: void
  }
  survey_request_reject: {
    args: {
      p_id: string
      p_reason: string
      p_notes?: string
    }
    result: void
  }
  survey_request_transfer: {
    args: {
      p_id: string
      p_new_office_unit_id: string
      p_reason: string
    }
    result: void
  }
  document_create_version: {
    args: {
      p_entity_type: string
      p_entity_id: string
      p_doc_type: string
      p_title: string
      p_file_name: string
      p_mime_type: string
      p_byte_size: number
      p_sha256: string
      p_storage_path: string
      p_upload_id?: string | null
    }
    result: string
  }
  document_version_promote: {
    args: {
      p_version_id: string
      p_storage_path: string
    }
    result: void
  }
  staff_directory: {
    args?: Record<string, never>
    result: StaffDirectoryRow[]
  }
  staff_assignments: {
    args?: { p_user_id?: string } | Record<string, never>
    result: StaffAssignmentRow[]
  }
  assignable_roles: {
    args?: { p_user_id?: string } | Record<string, never>
    result: AssignableRoleRow[]
  }
  staff_position_set: {
    args: {
      p_user_id: string
      p_job_title_code: string
      p_unit_id: string
      p_family_override: string | null
      p_line_manager_id: string | null
      p_valid_from: string | null
      p_reason: string
    }
    result: string
  }
  staff_position_close: {
    args: {
      p_user_id: string
      p_reason: string
    }
    result: void
  }
  role_assignment_grant: {
    args: {
      p_user_id: string
      p_db_role: string
      p_scope_type: string
      p_scope_unit_id: string | null
      p_reason: string
    }
    result: string
  }
  role_assignment_revoke: {
    args: {
      p_id: string
      p_reason: string
    }
    result: void
  }
  external_users: {
    args?: Record<string, never> | Record<string, unknown>
    result: ExternalUserRow[]
  }
  create_external_user: {
    args: {
      p_email: string
      p_display_name: string
      p_reason: string
    }
    result: string
  }
  invite_external_user: {
    args: {
      p_user_id: string
      p_reason: string
    }
    result: void
  }
  position_proposal_confirm: {
    args: {
      p_id: string
      p_job_title_code: string | null
      p_unit_id: string | null
      p_line_manager_id: string | null
      p_reason: string
    }
    result: string
  }
  position_proposal_reject: {
    args: {
      p_id: string
      p_reason: string
    }
    result: void
  }
  org_unit_create: {
    args: {
      p_code: string
      p_name: string
      p_unit_type: string
      p_parent_id: string | null
      p_region_code: string | null
      p_function_code: string | null
      p_reason: string
    }
    result: string
  }
  org_unit_update: {
    args: {
      p_id: string
      p_name: string
      p_parent_id: string | null
      p_region_code: string | null
      p_function_code: string | null
      p_reason: string
    }
    result: void
  }
  org_unit_close: {
    args: {
      p_id: string
      p_reason: string
    }
    result: void
  }
  org_coverage_set: {
    args: {
      p_unit_id: string
      p_covered_unit_id: string
      p_reason: string
    }
    result: string
  }
  org_coverage_end: {
    args: {
      p_id: string
      p_reason: string
    }
    result: void
  }
  routing_rule_set: {
    args: {
      p_work_type: string
      p_region_code: string | null
      p_handling_unit_id: string
      p_reason: string
    }
    result: string
  }
  user_suspend: {
    args: {
      p_user_id: string
      p_reason: string
    }
    result: void
  }
  user_reactivate: {
    args: {
      p_user_id: string
      p_reason: string
    }
    result: void
  }
  membership_grant: {
    args: {
      p_user_id: string
      p_org_id: string
      p_member_role: string
      p_reason: string
    }
    result: string
  }
  membership_revoke: {
    args: {
      p_id: string
      p_reason: string
    }
    result: void
  }
  my_qualifications: {
    args?: Record<string, never>
    result: MyQualificationRow[]
  }
  training_course_upsert: {
    args: {
      p_code: string
      p_title: string
      p_training_kind: string
      p_delivery_mode?: string
      p_duration_hours?: number
      p_passing_score?: number | null
      p_validity_months?: number | null
      p_description?: string | null
      p_active?: boolean
      p_module_codes?: string[] | null
    }
    result: string
  }
  training_course_delete: {
    args: {
      p_code: string
    }
    result: 'deleted' | 'deactivated'
  }
  staff_training_record_submit: {
    args: {
      p_user_id?: string | null
      p_course_id: string
      p_provider_name: string
      p_instructor_name?: string | null
      p_completed_on?: string | null
      p_valid_until?: string | null
      p_duration_hours?: number
      p_exam_score?: number | null
      p_passed?: boolean
      p_certificate_ref?: string | null
      p_notes?: string | null
    }
    result: string
  }
  staff_training_record_verify: {
    args: {
      p_id: string
      p_decision: 'verified' | 'rejected'
      p_reason: string
    }
    result: void
  }
  my_assignments: {
    args?: Record<string, never>
    result: MyAssignmentRow[]
  }
  explain_authority: {
    args: {
      p_action_code: string
      p_amount?: number | null
      p_unit_id?: string | null
      p_record_id?: string | null
    }
    result: ExplainAuthorityResult[]
  }
  ship_certificate_create: {
    args: {
      p_ship_id: string
      p_cert_code: string
      p_issue_date: string
      p_issuing_society_code?: string
      p_status?: string
      p_validity_type?: string
      p_category?: string
      p_internal_category?: string
      p_expiry_date?: string | null
      p_extended_date?: string | null
      p_description?: string | null
      p_remarks?: string | null
    }
    result: string
  }
  ship_survey_audit_create: {
    args: {
      p_ship_id: string
      p_last_held_date?: string | null
      p_place_held: string
      p_certificate_id?: string | null
      p_survey_catalog_id?: number | null
      p_description?: string | null
      p_schedule_status?: string | null
      p_anniversary_index?: number | null
    }
    result: string
  }
  ship_create: {
    args: {
      p_imo_number?: string | null
      p_name: string
      p_flag_code?: string | null
      p_type_iacs: string
      p_type_mms: string
      p_type_other?: string | null
      p_status?: string
      p_administration_type?: string
      p_classed_by?: string | null
      p_previous_society?: string | null
      p_dual_class?: string | null
      p_class_status?: string | null
      p_class_entry_date?: string | null
      p_previous_names?: string | null
      p_gross_tonnage?: number | null
      p_net_tons?: number | null
      p_national_tons?: number | null
      p_deadweight?: number | null
      p_light_ship?: number | null
      p_ballast_capacity?: number | null
      p_equipment_number?: number | null
      p_length?: number | null
      p_length_oa?: number | null
      p_length_bp?: number | null
      p_moulded_breadth?: number | null
      p_moulded_depth?: number | null
      p_moulded_draft?: number | null
      p_design_draft?: number | null
      p_build_year?: number | null
      p_build_date?: string | null
      p_contract_date?: string | null
      p_keel_laid_date?: string | null
      p_commissioning_date?: string | null
      p_port_of_registry?: string | null
      p_date_of_registry?: string | null
      p_registry_number?: string | null
      p_official_number?: string | null
      p_call_sign?: string | null
      p_signal_letter?: string | null
      p_mmsi_number?: string | null
      p_parties?: Array<{
        org_id: string
        party_role: string
      }>
      p_responsible_office_unit_id?: string | null
      p_builder_org_id?: string | null
      p_yard_hull_no?: string | null
      p_imo_exemption_code?: string | null
      p_imo_exemption_note?: string | null
    }
    result: string
  }
  ship_assign_imo: {
    args: {
      p_ship_id: string
      p_imo_number: string
      p_expected_row_version: number
      p_reason: string
    }
    result: number
  }
  ship_set_imo_exemption: {
    args: {
      p_ship_id: string
      p_code: string | null
      p_note: string | null
      p_expected_row_version: number
      p_reason: string
    }
    result: number
  }
  ship_set_responsible_office: {
    args: {
      p_ship_id: string
      p_responsible_office_unit_id: string | null
      p_reason?: string
    }
    result: void
  }
  ship_set_classification_society: {
    args: {
      p_ship_id: string
      p_field: string
      p_society_code: string | null
      p_reason?: string
    }
    result: void
  }
  organization_create: {
    args: {
      p_name: string
      p_org_type?: string
      p_responsible_office_unit_id?: string | null
      p_reason?: string
    }
    result: string
  }
  organization_set_responsible_office: {
    args: {
      p_org_id: string
      p_responsible_office_unit_id: string | null
      p_reason?: string
    }
    result: void
  }
  organization_update: {
    args: {
      p_org_id: string
      p_name?: string | null
      p_imo_company_number?: string | null
      p_primary_email?: string | null
      p_billing_email?: string | null
      p_primary_phone?: string | null
      p_emergency_phone_24h?: string | null
      p_website?: string | null
      p_registration_no?: string | null
      p_tax_id?: string | null
      p_reason?: string
    }
    result: void
  }
  organization_address_upsert: {
    args: {
      p_org_id: string
      p_address_type: 'registered' | 'operations' | 'billing'
      p_address_line_1: string
      p_city: string
      p_country_code: string
      p_address_line_2?: string | null
      p_state_province?: string | null
      p_postal_code?: string | null
      p_is_primary?: boolean
      p_address_id?: string | null
      p_reason?: string
    }
    result: string
  }
  organization_address_remove: {
    args: {
      p_address_id: string
      p_reason?: string
    }
    result: void
  }
  my_contact: {
    args?: Record<string, never>
    result: MyContactRow[]
  }
  my_contact_update: {
    args: {
      p_display_name?: string | null
      p_preferred_locale?: string | null
      p_salutation?: string | null
      p_mobile_phone?: string | null
      p_alternate_phone?: string | null
      p_timezone?: string | null
      p_mailing_address_line_1?: string | null
      p_mailing_address_line_2?: string | null
      p_mailing_city?: string | null
      p_mailing_state_province?: string | null
      p_mailing_postal_code?: string | null
      p_mailing_country_code?: string | null
    }
    result: void
  }
  my_organizations: {
    args?: Record<string, never>
    result: MyOrganizationRow[]
  }
  org_members: {
    args: {
      p_org_id: string
    }
    result: OrgMemberRow[]
  }
  external_user_memberships: {
    args?: {
      p_user_id?: string | null
    }
    result: ExternalUserMembershipRow[]
  }
  org_member_invite: {
    args: {
      p_org_id: string
      p_email: string
      p_display_name: string
      p_member_role: 'org_admin' | 'requester' | 'viewer'
      p_maritime_designation?: string | null
      p_job_title?: string | null
      p_department?: string | null
      p_work_email?: string | null
      p_work_phone?: string | null
      p_emergency_phone_24h?: string | null
      p_mobile_phone?: string | null
      p_salutation?: string | null
      p_timezone?: string | null
      p_office_address_id?: string | null
      p_based_port_code?: string | null
      p_is_primary_contact?: boolean
      p_notify_survey_updates?: boolean
      p_notify_certificate_alerts?: boolean
      p_notify_billing?: boolean
      p_authorization_ref?: string | null
      p_reason?: string
    }
    result: string
  }
  org_member_update: {
    args: {
      p_membership_id: string
      p_member_role?: 'org_admin' | 'requester' | 'viewer' | null
      p_maritime_designation?: string | null
      p_job_title?: string | null
      p_department?: string | null
      p_work_email?: string | null
      p_work_phone?: string | null
      p_emergency_phone_24h?: string | null
      p_office_address_id?: string | null
      p_based_port_code?: string | null
      p_is_primary_contact?: boolean | null
      p_notify_survey_updates?: boolean | null
      p_notify_certificate_alerts?: boolean | null
      p_notify_billing?: boolean | null
      p_authorization_ref?: string | null
      p_reason?: string
    }
    result: void
  }
  org_member_revoke: {
    args: {
      p_membership_id: string
      p_reason: string
    }
    result: void
  }
  org_admin_transfer: {
    args: {
      p_org_id: string
      p_new_admin_user_id: string
      p_keep_previous_as_requester?: boolean
      p_authorization_ref?: string | null
      p_reason?: string
    }
    result: string
  }
  upload_prepare: {
    args: {
      p_upload_id: string
      p_entity_type: string
      p_entity_id: string
      p_doc_type: string
      p_file_name: string
      p_quarantine_path: string
      p_expires_at: string
    }
    result: void
  }
  upload_get_for_finalize: {
    args: {
      p_upload_id: string
    }
    result: Array<{
      id: string
      entity_type: string
      entity_id: string
      doc_type: string
      file_name: string
      quarantine_path: string
      upload_state: string
      created_by: string | null
    }>
  }
  upload_claim_for_finalize: {
    args: {
      p_upload_id: string
      p_entity_type: string
      p_entity_id: string
      p_doc_type: string
      p_quarantine_path: string
    }
    result: Array<{
      id: string
      entity_type: string
      entity_id: string
      doc_type: string
      file_name: string
      quarantine_path: string
      upload_state: string
      created_by: string | null
      sha256: string | null
      byte_size: number | null
    }>
  }
  upload_release_finalize_claim: {
    args: {
      p_upload_id: string
    }
    result: void
  }
  upload_mark_pending_scan: {
    args: {
      p_upload_id: string
    }
    result: void
  }
  upload_enqueue_scan: {
    args: {
      p_version_id: string
    }
    result: string
  }
  survey_request_update: {
    args: {
      p_id: string
      p_expected_row_version: number
      p_port_name?: string | null
      p_port_country?: string | null
      p_port_code?: string | null
      p_estimated_arrival?: string | null
      p_estimated_departure?: string | null
      p_survey_types?: string[] | null
      p_scope_description?: string | null
      p_agent_contact?: Record<string, unknown> | null
      p_additional_emails?: string[] | null
      p_office_unit_id?: string | null
      p_reason?: string | null
    }
    result: string
  }
  survey_request_recall: {
    args: {
      p_id: string
      p_expected_row_version: number
      p_reason: string
    }
    result: string
  }
  survey_request_cancel: {
    args: {
      p_id: string
      p_expected_row_version: number
      p_reason: string
    }
    result: string
  }
  job_detail: {
    args: {
      p_job_id: string
    }
    result: {
      job: JobRow
      participants: JobParticipantRow[]
      surveyLines: SurveyLineRow[]
      findingLines: Array<Record<string, unknown>>
      reviews: JobReviewRow[]
      attendanceRecords: AttendanceRecordRow[]
      billingMilestones: BillingMilestoneRow[]
      childJobs: JobRow[]
      documents: DocumentRow[]
      versions: DocumentVersionRow[]
      auditEvents: AuditEventRow[]
    } | null
  }
  job_create: {
    args: {
      p_job_type: JobType
      p_office_unit_id: string
      p_ship_id?: string | null
      p_org_id?: string | null
      p_parent_job_id?: string | null
      p_handling_unit_id?: string | null
      p_description?: string | null
      p_location?: string | null
      p_staged_payload?: Record<string, unknown> | null
      p_reason?: string
    }
    result: string
  }
  job_assignable_staff: {
    args: {
      p_job_id: string
    }
    result: JobAssignableStaffRow[]
  }
  job_assign: {
    args: {
      p_job_id: string
      p_expected_row_version: number
      p_lead_user_id: string
      p_reviewer_user_id: string
      p_participant_ids?: string[]
      p_reason?: string
    }
    result: string
  }
  job_reassign_lead: {
    args: {
      p_job_id: string
      p_expected_row_version: number
      p_new_lead_user_id: string
      p_reason: string
    }
    result: string
  }
  job_reassign_reviewer: {
    args: {
      p_job_id: string
      p_expected_row_version: number
      p_new_reviewer_user_id: string
      p_reason: string
    }
    result: string
  }
  job_update_dates: {
    args: {
      p_job_id: string
      p_expected_row_version: number
      p_commenced_date?: string | null
      p_completed_date?: string | null
      p_location?: string | null
      p_reason?: string
    }
    result: string
  }
  job_start: {
    args: {
      p_job_id: string
      p_expected_row_version: number
      p_reason?: string
    }
    result: string
  }
  job_submit_for_review: {
    args: {
      p_job_id: string
      p_expected_row_version: number
      p_reason: string
      p_staged_payload?: Record<string, unknown> | null
    }
    result: string
  }
  job_review_submit: {
    args: {
      p_job_id: string
      p_expected_row_version: number
      p_decision: 'approve' | 'request_revision'
      p_reason: string
      p_notes?: string | null
    }
    result: string
  }
  job_attendance_add: {
    args: {
      p_job_id: string
      p_attended_from: string
      p_attended_to: string
      p_attendance_mode: 'onboard_afloat' | 'drydock' | 'in_water' | 'yard_site' | 'factory' | 'remote'
      p_port_code?: string | null
      p_location_detail?: string | null
      p_boarding_evidence_doc_id?: string | null
      p_notes?: string | null
      p_attended_local_date?: string | null
    }
    result: string
  }
  job_billing_milestone_add: {
    args: {
      p_job_id: string
      p_fee_type:
        | 'intake_fee'
        | 'attendance_hourly'
        | 'statutory_certificate_fee'
        | 'plan_appraisal_fee'
        | 'manual_support_fee'
        | 'travel_disbursement'
      p_amount: number | string
      p_currency?: string
      p_description?: string | null
    }
    result: string
  }
  finding_comment_postpone: {
    args: {
      p_finding_id: string
      p_new_due_date: string
      p_reason: string
      p_risk_mitigation: string
      p_flag_concurrence_doc_id?: string | null
    }
    result: string
  }
  finding_comment_close: {
    args: {
      p_finding_id: string
      p_closing_job_id: string
      p_reason: string
      p_evidence_doc_id?: string | null
    }
    result: string
  }
  job_participant_set: {
    args: {
      p_job_id: string
      p_user_id: string
      p_is_trainee?: boolean
      p_is_monitor?: boolean
      p_reason?: string
    }
    result: string
  }
  practical_training_log_record: {
    args: {
      p_job_id: string | null
      p_qualification_code: string
      p_trainee_user_id: string
      p_mentor_user_id: string
      p_activity_date: string
      p_role_performed?: 'observed' | 'assisted' | 'led_under_supervision'
      p_competency_rating?: 'satisfactory' | 'needs_improvement' | 'unsatisfactory'
      p_remarks?: string | null
      p_survey_line_id?: string | null
      p_sign_off?: boolean
      p_activity_kind?: 'field_survey' | 'plan_approval' | 'audit' | 'works_inspection'
      p_activity_ref?: string | null
      p_module_code?: string | null
      p_plan_id?: string | null
    }
    result: string
  }
  practical_training_log_sign_off: {
    args: {
      p_id: string
      p_competency_rating?: 'satisfactory' | 'needs_improvement' | 'unsatisfactory'
      p_remarks?: string | null
    }
    result: null
  }
  activity_monitoring_record_create: {
    args: {
      p_monitored_user_id: string
      p_monitoring_date: string
      p_monitoring_kind: 'field_survey' | 'audit_witness' | 'plan_approval_review' | 'works_inspection' | 'office_review'
      p_outcome: 'satisfactory' | 'satisfactory_with_observations' | 'unsatisfactory'
      p_next_monitoring_due: string
      p_findings_summary: string
      p_job_id?: string | null
      p_qualification_code?: string | null
      p_corrective_action?: string | null
      p_report_document_id?: string | null
      p_eval_safety_awareness?: string | null
      p_eval_requirements_application?: string | null
      p_eval_technical_capability?: string | null
      p_eval_related_requirements?: string | null
      p_eval_reporting_communication?: string | null
      p_conclusion_capability?: string | null
      p_conclusion_improvements?: string | null
      p_conclusion_recommended_training?: string | null
    }
    result: string
  }
  flag_authorization_grant: {
    args: {
      p_user_id: string
      p_authority_kind: 'flag_state' | 'notified_body' | 'approved_body'
      p_flag_code: string
      p_scope_codes?: string[]
      p_valid_from?: string | null
      p_valid_until?: string | null
      p_reason: string
    }
    result: string
  }
  flag_authorization_suspend: {
    args: {
      p_id: string
      p_reason: string
    }
    result: null
  }
  flag_authorization_reinstate: {
    args: {
      p_id: string
      p_reason: string
    }
    result: null
  }
  flag_authorization_revoke: {
    args: {
      p_id: string
      p_reason: string
    }
    result: null
  }
  staff_competency_dossier: {
    args: {
      p_user_id: string
    }
    result: StaffCompetencyDossier
  }
  qual_expiry_reminder_enqueue: {
    args: {
      p_within_days?: number
    }
    result: QualExpiryReminderResult
  }
  staff_matrix_get: {
    args: {
      p_user_id: string
    }
    result: StaffMatrixPayload
  }
  staff_matrix_save: {
    args: {
      p_user_id: string
      p_changes: StaffMatrixSaveChange[]
      p_reason: string
      p_basis_type?: string
      p_evidence_note?: string | null
    }
    result: StaffMatrixSaveResult
  }
  qual_matrix_row_upsert: {
    args: {
      p_code: string
      p_section: 'class' | 'class_module' | 'statutory' | 'auditor' | 'plan_approval' | 'materials_testing' | 'technical'
      p_label: string
      p_description?: string | null
      p_sort_order?: number
      p_vessel_type_iacs_codes?: string[]
      p_vessel_type_mms_codes?: string[]
      p_certificate_type_code?: string | null
      p_survey_catalog_codes?: string[]
      p_reverification_months?: number | null
      p_active?: boolean
      p_reason?: string
    }
    result: string
  }
  staff_competency_profile_upsert: {
    args: {
      p_user_id: string
      p_is_exclusive?: boolean
      p_academic_qualification?: string | null
      p_prior_maritime_years?: number | null
      p_prior_ro_name?: string | null
      p_verify_entry?: boolean
      p_is_authorized_trainer?: boolean
      p_is_authorized_tutor?: boolean
      p_is_authorized_monitor?: boolean
      p_monitoring_interval_months?: number
      p_grace_period_months?: number
      p_notes?: string | null
      p_reason?: string
      p_english_proficiency_verified?: boolean | null
      p_english_proficiency_note?: string | null
      p_staff_category?: 'surveyor' | 'plan_approval' | 'auditor' | 'support' | null
      p_education_pathway?: 'tertiary_engineering' | 'marine_nautical_officer' | 'radio_technical_4b' | 'support_equivalent' | null
      p_radio_4b_verified?: boolean | null
    }
    result: string
  }
  training_module_upsert: {
    args: {
      p_code: string
      p_module_type: 'T' | 'P'
      p_title: string
      p_description?: string | null
      p_ro_code_ref?: string | null
      p_is_general?: boolean
      p_min_exam_score?: number
      p_min_practical_count?: number
      p_course_codes?: string[]
      p_matrix_row_codes?: string[]
      p_reason?: string
      p_evaluation_criteria?: string | null
      p_learning_objectives?: string | null
      p_training_scope?: string | null
      p_max_delivery_months?: number | null
      p_min_classroom_pct?: number | null
      p_max_exam_attempts?: number | null
    }
    result: string
  }
  training_plan_add_module: {
    args: {
      p_plan_id: string
      p_module_code: string
      p_addition_reason: string
    }
    result: string
  }
  annual_performance_review_record: {
    args: {
      p_user_id: string
      p_review_year: number
      p_review_date: string
      p_qualifications_maintained: boolean
      p_monitoring_evaluated?: boolean
      p_outcome?: 'continued' | 'training_recommended' | 'scope_adjusted' | 'remedial_required'
      p_training_needs_notes?: string | null
      p_remarks?: string | null
    }
    result: string
  }
  training_plan_create: {
    args: {
      p_user_id: string
      p_title: string
      p_plan_kind?: 'onboarding' | 'scope_expansion' | 'remedial' | 'prior_ro_transfer'
      p_targets?: Array<{ row_code: string; col_code: string; target_level: string }>
      p_target_completion_date?: string | null
      p_assigned_tutor_id?: string | null
      p_notes?: string | null
      p_require_approval?: boolean
    }
    result: TrainingPlanCreateResult
  }
  training_plan_get: {
    args: {
      p_plan_id: string
    }
    result: TrainingPlanDetail
  }
  training_module_examine: {
    args: {
      p_enrollment_id: string
      p_exam_date: string
      p_exam_score: number
      p_exam_method?: 'written' | 'oral' | 'online' | 'combined'
      p_passed?: boolean
      p_remarks?: string | null
      p_short_term_eval_notes?: string | null
    }
    result: string
  }
  training_module_tutor_confirm: {
    args: {
      p_enrollment_id: string
      p_remarks?: string | null
      p_short_term_eval_notes?: string | null
    }
    result: string
  }
  training_module_credit_prior_experience: {
    args: {
      p_enrollment_id: string
      p_exemption_reason: string
    }
    result: string
  }
  training_plan_grant_target: {
    args: {
      p_target_id: string
      p_reason?: string
    }
    result: string
  }
  course_enrollment_batch_assign: {
    args: {
      p_course_code: string
      p_enrollment_reason?: 'refresher' | 'regulatory_update' | 'remedial'
      p_affected_row_codes?: string[]
      p_due_date?: string | null
      p_user_ids?: string[] | null
    }
    result: number
  }
  remedial_case_open: {
    args: {
      p_user_id: string
      p_source_type: 'unqualified_survey' | 'psc_detention' | 'internal_audit' | 'monitoring_unsatisfactory' | 'flag_feedback'
      p_job_id?: string | null
      p_affected_row_codes?: string[]
      p_suspend_immediately?: boolean
      p_reason?: string | null
      p_requirements?: Array<{ requirement_type: string; course_code?: string | null; description: string }>
      p_probation_months?: number
    }
    result: RemedialCaseOpenResult
  }
  remedial_requirement_complete: {
    args: {
      p_requirement_id: string
      p_notes?: string | null
    }
    result: string
  }
  remedial_case_reinstate: {
    args: {
      p_case_id: string
      p_closure_notes: string
    }
    result: number
  }
  qual_compliance_sweep: {
    args: Record<string, never>
    result: QualComplianceSweepResult
  }
  training_plan_approve: {
    args: {
      p_plan_id: string
      p_notes?: string | null
    }
    result: string
  }
  training_plan_reject: {
    args: {
      p_plan_id: string
      p_reason: string
    }
    result: string
  }
  training_module_credit_request: {
    args: {
      p_enrollment_id: string
      p_exemption_reason: string
    }
    result: string
  }
  training_module_credit_approve: {
    args: {
      p_enrollment_id: string
      p_approval_notes?: string | null
    }
    result: string
  }
  training_plan_recommend_target: {
    args: {
      p_target_id: string
      p_notes?: string | null
    }
    result: string
  }
  activity_monitoring_record_review: {
    args: {
      p_record_id: string
      p_review_status: 'verified' | 'remedial_opened'
      p_review_notes: string
    }
    result: string
  }
  remedial_case_propose_reinstatement: {
    args: {
      p_case_id: string
      p_proposal_notes: string
    }
    result: string
  }
  training_module_dependency_upsert: {
    args: {
      p_module_code: string
      p_prerequisite_module_code: string
      p_dependency_kind?: 'strict' | 'recommended'
      p_reason?: string
    }
    result: string
  }
  training_module_dependency_delete: {
    args: {
      p_module_code: string
      p_prerequisite_module_code: string
      p_reason?: string
    }
    result: boolean
  }
  training_module_row_map_upsert: {
    args: {
      p_row_code: string
      p_col_code?: string
      p_module_code: string
      p_reason?: string
    }
    result: string
  }
  training_module_row_map_delete: {
    args: {
      p_row_code: string
      p_col_code?: string
      p_module_code: string
      p_reason?: string
    }
    result: boolean
  }
  training_path_preview: {
    args: {
      p_row_code: string
      p_col_code?: string
    }
    result: TrainingPathPreviewResult
  }
  client_job_reports: {
    args: { p_ship_id?: string | null }
    result: ClientJobReportRow[]
  }
  job_report_open: {
    args: { p_job_id: string; p_workflow_type_code?: string | null; p_reason?: string }
    result: string
  }
  job_report_check: {
    args: { p_job_report_id: string }
    result: {
      jobReportId: string
      isComplete: boolean
      countersignRequired: boolean
      issues: Array<{ code: string; count?: number; docType?: string; message: string }>
    }
  }
  job_report_detail: {
    args: { p_job_report_id: string }
    result: Record<string, unknown> | null
  }
  job_report_worklist: {
    args: { p_scope?: string }
    result: JobReportWorklistRow[]
  }
  job_survey_line_initialize: {
    args: {
      p_survey_line_id: string
      p_checklist_template_code?: string | null
      p_template_version_id?: string | null
      p_target_flag_code?: string | null
    }
    result: {
      surveyLineId: string
      templateCode?: string | null
      alreadyInitialized: boolean
      entriesCreated: number
      particularsCreated: number
    }
  }
  job_report_survey_line_upsert: {
    args: {
      p_job_id: string
      p_survey_line_id?: string | null
      p_survey_audit_id?: string | null
      p_survey_catalog_id?: number | null
      p_description?: string | null
      p_execution_status?: string | null
      p_postponement_date?: string | null
      p_credit_periodical?: boolean
      p_is_advance_survey?: boolean | null
      p_amended_anniversary_date?: string | null
      p_advance_reason?: string | null
      p_completed_date?: string | null
      p_advance_mode?: string | null
      p_dispensation_i_14_g?: boolean | null
      p_expected_row_version?: number | null
    }
    result: string
  }
  job_report_survey_line_reset: {
    args: { p_survey_line_id: string }
    result: string
  }
  job_report_survey_line_remove: {
    args: { p_survey_line_id: string }
    result: string
  }
  job_checklist_entry_upsert: {
    args: {
      p_job_id: string
      p_survey_line_id: string
      p_entry_id?: number | null
      p_item_id?: number | null
      p_ship_breakdown_node_id?: string | null
      p_result?: string | null
      p_metadata?: Record<string, unknown> | null
      p_remark?: string | null
      p_not_applicable_reason?: string | null
      p_finding_line_id?: string | null
      p_expected_row_version?: number | null
    }
    result: number
  }
  job_checklist_section_batch_result: {
    args: {
      p_job_id: string
      p_survey_line_id: string
      p_result: string
      p_section_id?: number | null
      p_ship_breakdown_node_id?: string | null
      p_section_code?: string | null
      p_only_unexamined?: boolean | null
      p_not_applicable_reason?: string | null
    }
    result: number
  }
  job_checklist_particular_update: {
    args: {
      p_particular_id: number
      p_attr_result: string | null
      p_expected_row_version?: number | null
    }
    result: number
  }
  job_checklist_add_ad_hoc_entry: {
    args: {
      p_job_id: string
      p_survey_line_id: string
      p_item_content: string
      p_reg_reference?: string | null
      p_ship_breakdown_node_id?: string | null
      p_is_mandatory?: boolean | null
      p_section_title?: string | null
    }
    result: number
  }
  job_checklist_import_catalog_items: {
    args: {
      p_survey_line_id: string
      p_item_ids: number[]
      p_target_flag_code?: string | null
    }
    result: { surveyLineId: string; entriesCreated: number }
  }
  job_checklist_entry_create_finding: {
    args: {
      p_entry_id: number
      p_finding_type?: string | null
      p_subject?: string | null
      p_body?: string | null
      p_due_date?: string | null
      p_severity?: string | null
      p_is_private?: boolean | null
    }
    result: string
  }
  job_checklist_previous_particulars: {
    args: { p_job_id: string }
    result: Array<{
      itemId: number
      shipBreakdownNodeId: string | null
      attrKey: string
      attrResult: string
      unit: string | null
      releasedAt: string | null
      jobNumber: string | null
    }>
  }
  job_checklist_evidence_attach: {
    args: { p_entry_id: number; p_document_id: string; p_caption?: string | null }
    result: string
  }
  job_checklist_evidence_remove: {
    args: { p_evidence_id: string }
    result: string
  }
  job_report_finding_line_upsert: {
    args: {
      p_job_id: string
      p_finding_line_id?: string | null
      p_finding_comment_id?: string | null
      p_finding_type?: string
      p_is_private?: boolean
      p_due_date?: string | null
      p_status?: string
      p_postponed_due_date?: string | null
      p_subject?: string | null
      p_body?: string | null
      p_regulatory_reference?: string | null
      p_severity?: string | null
      p_ship_breakdown_node_id?: string | null
      p_issued_onboard_at?: string | null
      p_flag_concurrence_doc_id?: string | null
      p_risk_mitigation?: string | null
      p_expected_row_version?: number | null
    }
    result: string
  }
  job_report_finding_line_remove: {
    args: { p_finding_line_id: string }
    result: string
  }
  job_report_continuous_survey_upsert: {
    args: {
      p_job_id: string
      p_ship_breakdown_survey_item_id: string
      p_action?: string
      p_credit_method?: string | null
      p_examination_date?: string | null
      p_ce_overhaul_date?: string | null
      p_postpone_to?: string | null
      p_postponement_reason?: string | null
      p_linked_finding_line_id?: string | null
      p_evidence_document_id?: string | null
      p_remarks?: string | null
      p_expected_row_version?: number | null
    }
    result: string
  }
  job_report_continuous_survey_bulk_stage: {
    args: {
      p_job_id: string
      p_horizon_days?: number
    }
    result: number
  }
  job_report_continuous_survey_remove: {
    args: { p_line_id: string }
    result: void
  }
  job_report_certificate_line_upsert: {
    args: {
      p_job_id: string
      p_certificate_line_id?: string | null
      p_ref_certificate_id?: string | null
      p_action_code?: string
      p_cert_code?: string | null
      p_validity_type?: string
      p_category?: string
      p_internal_category?: string
      p_description?: string | null
      p_expiry_date?: string | null
      p_extended_date?: string | null
      p_issued_onboard_at?: string | null
      p_endorsement_kind?: string | null
      p_anniversary_index?: number | null
      p_survey_audit_id?: string | null
      p_expected_row_version?: number | null
      p_certificate_template_code?: string | null
      p_form_data?: Record<string, unknown> | null
      p_place_of_issue?: string | null
      p_issue_date?: string | null
      p_issuing_society_code?: string | null
      p_flag_code_at_issuance?: string | null
    }
    result: string
  }
  job_report_certificate_line_remove: {
    args: { p_certificate_line_id: string }
    result: string
  }
  job_report_onboard_approve: {
    args: {
      p_job_report_id: string
      p_expected_row_version: number
      p_reason: string
      p_issued_place?: string | null
      p_class_status?: string | null
      p_master_name?: string | null
      p_master_rank?: string | null
      p_remarks?: string | null
    }
    result: string
  }
  job_survey_statement_acknowledge: {
    args: {
      p_statement_id: string
      p_master_name: string
      p_master_rank?: string | null
      p_signed_document_id?: string | null
      p_notes?: string | null
    }
    result: string
  }
  job_survey_statement_reissue: {
    args: {
      p_job_report_id: string
      p_reason: string
      p_issued_place?: string | null
      p_class_status?: string | null
      p_master_name?: string | null
      p_master_rank?: string | null
      p_remarks?: string | null
    }
    result: string
  }
  job_certificate_line_withdraw_and_replace: {
    args: {
      p_certificate_line_id: string
      p_reason: string
      p_action_code?: string | null
      p_cert_code?: string | null
      p_validity_type?: string | null
      p_category?: string | null
      p_internal_category?: string | null
      p_description?: string | null
      p_expiry_date?: string | null
      p_extended_date?: string | null
    }
    result: string
  }
  job_report_approve_and_release: {
    args: { p_job_report_id: string; p_expected_row_version: number; p_reason: string; p_notes?: string | null }
    result: {
      jobReportId: string
      status: string
      posting: Record<string, unknown>
    }
  }
  job_report_submit: {
    args: { p_job_report_id: string; p_expected_row_version: number; p_reason: string }
    result: string
  }
  job_report_countersign: {
    args: { p_job_report_id: string; p_expected_row_version: number; p_decision: string; p_notes?: string | null }
    result: string
  }
  job_report_review: {
    args: { p_job_report_id: string; p_expected_row_version: number; p_decision: string; p_reason: string; p_notes?: string | null }
    result: string
  }
  job_report_release: {
    args: { p_job_report_id: string; p_expected_row_version: number; p_reason: string }
    result: {
      jobReportId: string
      revisionNo: number
      status: string
      posting: Record<string, unknown>
    }
  }
  job_report_open_amendment: {
    args: { p_job_id: string; p_reason_code: string; p_reason_text?: string | null }
    result: string
  }
  checklist_template_detail: {
    args: { p_code: string; p_version_id?: string | null }
    result: Record<string, unknown> | null
  }
  checklist_template_upsert: {
    args: {
      p_code: string
      p_survey_catalog_id: number
      p_name: string
      p_version?: string
      p_workflow_type_code?: string | null
      p_description?: string | null
    }
    result: string
  }
  checklist_template_set_status: {
    args: { p_code: string; p_status: string }
    result: string
  }
  checklist_template_delete: {
    args: { p_code: string }
    result: string
  }
  checklist_template_version_clone: {
    args: { p_source_version_id: string; p_change_summary?: string | null }
    result: string
  }
  checklist_template_version_publish: {
    args: { p_version_id: string; p_effective_from?: string | null; p_change_summary?: string | null }
    result: string
  }
  checklist_template_version_retire: {
    args: { p_version_id: string }
    result: string
  }
  checklist_template_version_preview_ship: {
    args: { p_version_id: string; p_ship_id: string; p_target_flag_code?: string | null }
    result: Array<{
      itemId: number
      sectionCode: string
      sectionTitle: string
      itemCode: string | null
      itemContent: string
      isApplicable: boolean
      reason: string | null
    }>
  }
  checklist_section_upsert: {
    args: {
      p_checklist_template_code: string
      p_code: string
      p_section_number: string
      p_title: string
      p_description?: string | null
      p_section_id?: number | null
      p_template_version_id?: string | null
      p_sort_order?: number | null
      p_expected_row_version?: number | null
      p_default_completion_stage?: string | null
    }
    result: number
  }
  checklist_section_delete: {
    args: { p_section_id: number }
    result: number
  }
  checklist_item_upsert: {
    args: {
      p_section_id: number
      p_item_number: number
      p_content: string
      p_code?: string | null
      p_description?: string | null
      p_reg_reference?: string | null
      p_is_mandatory?: boolean
      p_sort_order?: number
      p_item_id?: number | null
      p_completion_stage?: string | null
      p_target_space_type?: string | null
      p_target_equipment_type?: string | null
    }
    result: number
  }
  checklist_item_delete: {
    args: { p_item_id: number }
    result: number
  }
  checklist_item_particular_upsert: {
    args: {
      p_checklist_item_id: number
      p_attr_key: string
      p_attr_title: string
      p_data_type?: string | null
      p_unit?: string | null
      p_default_value?: string | null
      p_selection_options?: unknown[] | null
      p_min_value?: number | null
      p_max_value?: number | null
      p_is_required?: boolean | null
      p_sort_order?: number | null
      p_particular_id?: number | null
    }
    result: number
  }
  checklist_item_particular_delete: {
    args: { p_particular_id: number }
    result: number
  }
  checklist_item_condition_upsert: {
    args: {
      p_checklist_item_id: number
      p_condition_type: string
      p_condition_value: string
      p_condition_operator?: string | null
      p_condition_group?: number | null
      p_condition_id?: number | null
    }
    result: number
  }
  checklist_item_condition_delete: {
    args: { p_condition_id: number }
    result: number
  }
  checklist_section_condition_upsert: {
    args: {
      p_section_id: number
      p_condition_type: string
      p_condition_value: string
      p_condition_operator?: string | null
      p_condition_group?: number | null
      p_condition_id?: number | null
    }
    result: number
  }
  checklist_section_condition_delete: {
    args: { p_condition_id: number }
    result: number
  }
  report_workflow_type_upsert: {
    args: {
      p_code: string
      p_name: string
      p_job_type: string
      p_countersign_policy: string
      p_review_policy: string
      p_release_action_code: string
      p_countersign_action_code?: string | null
      p_submit_deadline_days?: number | null
      p_requires_attendance?: boolean
      p_is_active?: boolean
    }
    result: string
  }
  report_workflow_type_delete: {
    args: { p_code: string }
    result: string
  }
  org_chart_unit_branch: {
    args: {
      p_unit_id?: string | null
      p_unit_query?: string | null
      p_limit?: number
    }
    result: OrgChartUnitBranchResult
  }
  org_chart_search_staff: {
    args: {
      p_unit_id?: string | null
      p_include_subtree?: boolean
      p_q?: string | null
      p_job_family?: string | null
      p_region_code?: string | null
      p_page?: number
      p_page_size?: number
    }
    result: OrgChartStaffSearchResult
  }
  org_chart_person_focus: {
    args: {
      p_user_id: string
      p_reports_page?: number
      p_reports_page_size?: number
      p_peers_page?: number
      p_peers_page_size?: number
    }
    result: OrgChartPersonFocusResult | null
  }
  org_unit_alias_upsert: {
    args: {
      p_unit_id: string
      p_source: string
      p_external_key: string
      p_reason: string
    }
    result: string
  }
  org_unit_alias_delete: {
    args: {
      p_id: string
      p_reason: string
    }
    result: boolean
  }
  org_unit_bulk_sync: {
    args: {
      p_units: Array<{
        code: string
        name: string
        unit_type: string
        parent_code?: string | null
        region_code?: string | null
        function_code?: string | null
        hris_code?: string | null
      }>
      p_reason: string
    }
    result: { created: number; updated: number }
  }
  position_proposal_bulk_confirm: {
    args: {
      p_ids: string[]
      p_reason: string
    }
    result: {
      confirmed_count: number
      skipped_count: number
      skipped: Array<{ id: string; reason: string }>
    }
  }
  survey_extension_grant: {
    args: {
      p_survey_audit_id: string
      p_extension_until: string
      p_extension_basis: 'solas_i_14_e' | 'solas_i_14_f' | 'class_postponement' | 'iacs_ur_z21' | 'force_majeure_class'
      p_authorisation_document_id?: string | null
      p_reason?: string | null
      p_force_majeure_override?: boolean | null
    }
    result: {
      surveyAuditId: string
      extensionUntil: string
      extensionBasis: string
      legalBasis: string
      maxAllowedUntil: string | null
      forceMajeureOverride: boolean
    }
  }
  survey_cycle_harmonise_preview: {
    args: {
      p_ship_id: string
      p_target_expiry_date?: string | null
    }
    result: {
      eligible: boolean
      reason?: string
      shipId: string
      flagCode: string
      flagName?: string
      flagIsHssc?: boolean
      targetExpiryDate?: string
      targetAnniversaryMonth?: number
      targetAnniversaryDay?: number
      items: Array<{
        surveyAuditId: string
        description: string
        certificateTypeCode: string | null
        obligationKind: string | null
        currentDueDate: string | null
        currentWindowFrom: string | null
        currentWindowTo: string | null
        proposedAnniversaryMonth: number
        proposedAnniversaryDay: number
        proposedCycleExpiryDate: string
        proposedDueDate: string | null
        proposedWindowFrom: string | null
        proposedWindowTo: string | null
        requiredCertificateAction: string
      }>
    }
  }
  survey_cycle_harmonise_apply: {
    args: {
      p_ship_id: string
      p_target_expiry_date: string
      p_include_class?: boolean
      p_basis_note?: string | null
    }
    result: {
      shipId: string
      hsscCycleId: string
      classCycleId: string | null
      targetExpiryDate: string
      recomputedCount: number
    }
  }
  survey_request_window_check: {
    args: {
      p_ship_id: string
      p_survey_audit_ids: string[]
      p_requested_date?: string | null
    }
    result: {
      shipId: string
      requestedDate: string
      flagIsHssc: boolean
      flagAmendExpiryOnAdvance: boolean
      hasAdvanceWarnings: boolean
      hasOverdueEscalations: boolean
      items: Array<{
        surveyAuditId: string
        description: string
        obligationKind: string | null
        dueDate: string | null
        windowFrom: string | null
        windowTo: string | null
        classification: 'in_window' | 'due' | 'extended' | 'advance_warning' | 'overdue_escalation'
        daysEarly: number | null
        daysOverdue: number | null
        warning: string | null
      }>
    }
  }
  flag_convention_applicability_create: {
    args: {
      p_flag_code: string
      p_convention_code: string
      p_party_status: string
      p_effective_from?: string
      p_effective_to?: string | null
      p_entry_into_force_date?: string | null
      p_domestic_legislation_ref?: string | null
      p_notes?: string | null
      p_source_document_id?: string | null
      p_supersedes_id?: string | null
    }
    result: string
  }
  flag_convention_applicability_submit: {
    args: { p_id: string }
    result: string
  }
  flag_convention_applicability_approve: {
    args: { p_id: string }
    result: string
  }
  ro_delegation_instrument_create: {
    args: {
      p_flag_code: string
      p_instrument_type: string
      p_reference_no: string
      p_title: string
      p_effective_from?: string
      p_effective_to?: string | null
      p_signed_date?: string | null
      p_contact_name?: string | null
      p_contact_email?: string | null
      p_contact_phone?: string | null
      p_source_document_id?: string | null
      p_supersedes_id?: string | null
    }
    result: string
  }
  ro_delegation_instrument_submit: {
    args: { p_id: string }
    result: string
  }
  ro_delegation_instrument_approve: {
    args: { p_id: string }
    result: string
  }
  ro_delegation_instrument_suspend: {
    args: { p_id: string; p_reason: string }
    result: string
  }
  flag_cert_matrix_upsert: {
    args: {
      p_instrument_id: string
      p_cert_code: string
      p_document_outcome_code?: string
      p_full_term_auth?: string
      p_short_term_auth?: string
      p_conditional_auth?: string
      p_endorse_auth?: string
      p_extend_auth?: string
      p_exemption_auth?: string
      p_convention_code?: string | null
      p_template_code?: string | null
      p_max_validity_months?: number | null
      p_ship_type_iacs?: string | null
      p_min_gt?: number | null
      p_max_gt?: number | null
      p_notes?: string | null
    }
    result: string | null
  }
  flag_cert_matrix_save_batch: {
    args: {
      p_instrument_id: string
      p_rows: Array<{
        cert_code: string
        document_outcome_code: string
        full_term_auth: string
        short_term_auth: string
        conditional_auth: string
        endorse_auth: string
        extend_auth: string
        exemption_auth: string
        convention_code?: string | null
        template_code?: string | null
        max_validity_months?: number | null
        ship_type_iacs?: string | null
        min_gt?: number | null
        max_gt?: number | null
        notes?: string | null
      }>
    }
    result: number
  }
  flag_survey_matrix_upsert: {
    args: {
      p_instrument_id: string
      p_survey_catalog_id: number
      p_auth_level?: string
      p_notes?: string | null
    }
    result: string | null
  }
  flag_survey_matrix_save_batch: {
    args: {
      p_instrument_id: string
      p_rows: Array<{
        survey_catalog_id: number
        auth_level: string
        notes?: string | null
      }>
    }
    result: number
  }
  flag_plan_matrix_upsert: {
    args: {
      p_instrument_id: string
      p_plan_type_code: string
      p_auth_level?: string
      p_notes?: string | null
    }
    result: string | null
  }
  flag_plan_matrix_save_batch: {
    args: {
      p_instrument_id: string
      p_rows: Array<{
        plan_type_code: string
        auth_level: string
        notes?: string | null
      }>
    }
    result: number
  }
  flag_national_cert_add: {
    args: {
      p_instrument_id: string
      p_cert_code: string
      p_description: string
      p_endorsement_profile?: string
      p_document_outcome_code?: string
      p_full_term_auth?: string
      p_short_term_auth?: string
      p_conditional_auth?: string
      p_endorse_auth?: string
      p_extend_auth?: string
      p_exemption_auth?: string
      p_max_validity_months?: number | null
      p_notes?: string | null
    }
    result: string
  }
  flag_national_survey_add: {
    args: {
      p_instrument_id: string
      p_code: string
      p_name: string
      p_item_kind?: string
      p_certificate_type_code?: string | null
      p_survey_audit_type_code?: string
      p_auth_level?: string
      p_description?: string | null
      p_notes?: string | null
    }
    result: number
  }
  flag_national_plan_add: {
    args: {
      p_instrument_id: string
      p_code: string
      p_name: string
      p_category?: string
      p_certificate_type_code?: string | null
      p_auth_level?: string
      p_description?: string | null
      p_notes?: string | null
    }
    result: string
  }
  flag_case_authorization_create: {
    args: {
      p_ship_id: string
      p_auth_scope: 'certificate' | 'survey' | 'plan'
      p_reference_no: string
      p_cert_code?: string | null
      p_survey_catalog_id?: number | null
      p_plan_type_code?: string | null
      p_operation_code?: string | null
      p_effective_from?: string
      p_effective_to?: string | null
      p_max_validity_months?: number | null
      p_conditions_text?: string | null
      p_source_document_id?: string | null
    }
    result: string
  }
  flag_case_authorization_submit: {
    args: { p_id: string }
    result: string
  }
  flag_case_authorization_approve: {
    args: { p_id: string }
    result: string
  }
  certificate_issuance_route_preview: {
    args: {
      p_ship_id: string
      p_cert_code: string
      p_operation_code?: string
      p_effective_at?: string
      p_personnel_user_id?: string | null
      p_context?: Record<string, unknown>
    }
    result: FlagAuthorizationPreviewResult
  }
  survey_authorization_preview: {
    args: {
      p_ship_id: string
      p_survey_catalog_id: number
      p_effective_at?: string
      p_personnel_user_id?: string | null
    }
    result: FlagAuthorizationPreviewResult
  }
  plan_authorization_preview: {
    args: {
      p_ship_id: string
      p_plan_type_code: string
      p_effective_at?: string
      p_personnel_user_id?: string | null
    }
    result: FlagAuthorizationPreviewResult
  }
  external_admin_certificate_submit: {
    args: {
      p_id: string
      p_submission_reference: string
      p_notes?: string | null
    }
    result: string
  }
  external_admin_certificate_record_issuance: {
    args: {
      p_id: string
      p_admin_certificate_no: string
      p_admin_issue_date: string
      p_admin_expiry_date?: string | null
      p_admin_document_id?: string | null
      p_notes?: string | null
    }
    result: string
  }
  retroactive_requirement_save: {
    args: {
      p_id?: string | null
      p_code: string
      p_title: string
      p_description: string
      p_verification_guidance?: string | null
      p_source_authority: string
      p_requirement_category: string
      p_convention_code?: string | null
      p_flag_code?: string | null
      p_regulatory_reference: string
      p_effective_date: string
      p_due_rule_type: string
      p_due_survey_catalog_id?: number | null
      p_fixed_due_date?: string | null
      p_not_later_than_date?: string | null
      p_requires_plan_approval?: boolean
      p_plan_approval_type_code?: string | null
      p_certificate_codes?: string[] | null
      p_conditions?: Array<{
        condition_type: string
        condition_operator: string
        condition_value: string
        condition_group: number
      }>
    }
    result: string
  }
  retroactive_requirement_publish: {
    args: {
      p_req_id: string
      p_reason: string
    }
    result: string
  }
  retroactive_requirement_withdraw: {
    args: {
      p_req_id: string
      p_status: 'withdrawn' | 'superseded'
      p_reason: string
    }
    result: string
  }
  retroactive_requirement_preview_fleet: {
    args: {
      p_req_id: string
    }
    result: RetroactiveRequirementFleetPreviewRow[]
  }
  retroactive_requirement_rollout: {
    args: {
      p_req_id: string
    }
    result: {
      retroactive_requirement_id: string
      code: string
      created: number
      updated: number
      superseded: number
      skipped: number
    }
  }
  ship_retroactive_requirements_sync: {
    args: {
      p_ship_id: string
    }
    result: {
      ship_id: string
      created: number
      updated: number
      superseded: number
      skipped: number
    }
  }
  ship_retroactive_requirement_set_status: {
    args: {
      p_ship_req_id: string
      p_status: 'applicable' | 'not_applicable_verified' | 'exempted'
      p_reason: string
      p_exemption_document_id?: string | null
    }
    result: string
  }
  certificate_template_upsert: {
    args: {
      p_code: string
      p_name: string
      p_version?: string | null
      p_cert_code?: string | null
      p_flag_code?: string | null
      p_validity_type?: string | null
      p_document_outcome_code?: string | null
      p_category?: string | null
      p_internal_category?: string | null
      p_description?: string | null
      p_rml_content?: string | null
      p_rml_sha256?: string | null
      p_field_schema?: unknown[] | null
      p_expected_row_version?: number | null
    }
    result: string
  }
  certificate_template_publish: {
    args: { p_code: string }
    result: string
  }
  certificate_template_retire: {
    args: { p_code: string }
    result: string
  }
  certificate_template_clone: {
    args: {
      p_source_code: string
      p_new_code: string
      p_new_version?: string | null
    }
    result: string
  }
  certificate_template_resolve: {
    args: {
      p_cert_code: string
      p_flag_code?: string | null
      p_validity_type?: string | null
      p_document_outcome_code?: string | null
    }
    result: Array<{
      code: string
      name: string
      version: string
      certCode: string
      flagCode: string | null
      validityType: string | null
      documentOutcomeCode: string | null
      fieldSchema: unknown[]
      rmlSha256: string | null
      publishedAt: string | null
    }>
  }
  ship_certificate_data_get: {
    args: {
      p_ship_id: string
      p_cert_code: string
    }
    result: {
      source: 'ship_certificate_data' | 'none'
      formData: Record<string, unknown>
      lastCertificateId: string | null
      lastCertificateNo: number | null
      lastIssueDate: string | null
      lastTemplateCode: string | null
      updatedAt: string | null
    }
  }
  certificate_render_context: {
    args: {
      p_certificate_id?: string | null
      p_certificate_line_id?: string | null
    }
    result: Record<string, unknown>
  }
  certificate_allocate_utn: {
    args: {
      p_certificate_id?: string | null
      p_certificate_line_id?: string | null
      p_ship_id?: string | null
    }
    result: { utn: string; alreadyIssued: boolean }
  }
  certificate_record_issued_pdf: {
    args: {
      p_certificate_id?: string | null
      p_certificate_line_id?: string | null
      p_template_code?: string | null
      p_utn?: string | null
      p_data_snapshot?: Record<string, unknown> | null
      p_form_data?: Record<string, unknown> | null
      p_pdf_sha256?: string | null
      p_signed_at?: string | null
      p_signer_subject?: string | null
      p_signature_level?: string | null
      p_place_of_issue?: string | null
      p_issued_pdf_storage_key?: string | null
    }
    result: {
      utn: string | null
      pdfSha256: string | null
      signatureLevel: string | null
      issuedPdfStorageKey?: string | null
    }
  }
  certificate_verify_public: {
    args: {
      p_utn: string
      p_imo_number?: string | null
    }
    result: {
      found: boolean
      utn?: string
      certificateNo?: number
      version?: number
      status?: string
      statusLabel?: string
      isValid?: boolean
      certCode?: string
      certTypeName?: string
      validityType?: string
      validityTypeName?: string
      issuingSocietyCode?: string
      shipName?: string | null
      imoNumber?: string | null
      flagCode?: string | null
      flagName?: string | null
      issueDate?: string
      expiryDate?: string | null
      extendedDate?: string | null
      placeOfIssue?: string | null
      pdfSha256?: string | null
      signedAt?: string | null
      signerSubject?: string | null
      signatureLevel?: string | null
      supersededByUtn?: string | null
      endorsements?: Array<{
        kind: string
        anniversaryIndex: number | null
        endorsedDate: string
        placeEndorsed: string | null
      }>
    }
  }

  // F-16: Atomic survey extension grant + optional report survey-line postponement
  job_report_survey_extension_grant: {
    args: {
      p_survey_audit_id: string
      p_extension_until: string
      p_extension_basis: string
      p_authorisation_document_id?: string | null
      p_reason?: string | null
      p_force_majeure_override?: boolean | null
      p_expected_survey_audit_row_version?: number | null
      p_mark_postponed?: boolean | null
      p_job_id?: string | null
      p_survey_line_id?: string | null
      p_expected_survey_line_row_version?: number | null
    }
    result: Record<string, unknown>
  }

  // F-18: Complete ApiRpcs coverage of all api.* PostgreSQL RPCs
  break_glass_register: {
    args: {
      p_user_id: string
      p_label: string
      p_reason: string
    }
    result: void
  }
  break_glass_state: {
    args: Record<string, never>
    result: Record<string, unknown>
  }
  checklist_entry_set_applicability: {
    args: {
      p_entry_id: number | string
      p_is_applicable: boolean
      p_reason: string
      p_expected_row_version: number
    }
    result: number | string
  }
  emergency_reenable_break_glass: {
    args: {
      p_user_id: string
      p_operator: string
      p_reason: string
    }
    result: boolean
  }
  emergency_revoke_assignment: {
    args: {
      p_assignment_id: string
      p_reason: string
      p_operator?: string | null
    }
    result: boolean
  }
  emergency_revoke_sessions: {
    args: {
      p_user_id: string
      p_reason: string
      p_operator?: string | null
    }
    result: number
  }
  emergency_suspend_user: {
    args: {
      p_user_id: string
      p_reason: string
      p_operator?: string | null
    }
    result: boolean
  }
  job_competence_bypass_revoke: {
    args: {
      p_bypass_id: string
      p_reason: string
    }
    result: string
  }
  job_update_description: {
    args: {
      p_job_id: string
      p_expected_row_version: number
      p_description: string
      p_reason?: string | null
    }
    result: string
  }
  my_authorities: {
    args: Record<string, never>
    result: Array<{
      action_code: string
      rule_id: string
      max_amount: number | string | null
      currency: string | null
      requires_qualification: boolean
    }>
  }
  my_identities: {
    args: Record<string, never>
    result: Array<{
      id: string
      provider: string
      issuer: string
      email_at_link: string | null
      linked_at: string
    }>
  }
  my_position: {
    args: Record<string, never>
    result: Array<{
      job_title_code: string
      job_family: string
      grade: number
      unit_id: string
      unit_type: string
    }>
  }
  my_profile: {
    args: Record<string, never>
    result: Array<{
      id: string
      email: string
      display_name: string
      kind: string
      status: string
      created_at: string
      email_verified_at: string | null
    }>
  }
  my_reports: {
    args: Record<string, never>
    result: Array<{
      user_id: string
      display_name: string
      title: string | null
      unit_id: string | null
    }>
  }
  my_scope_units: {
    args: Record<string, never>
    result: Array<{
      unit_id: string
      unit_type: string
      name: string
    }>
  }
  my_sessions: {
    args: Record<string, never>
    result: Array<{
      id: string
      active_role: string
      auth_method: string
      created_at: string
      last_seen_at: string
      idle_expires_at: string
      expires_at: string
      client_ip: string | null
      user_agent: string | null
      is_current: boolean
    }>
  }
  org_chart_for_user: {
    args: {
      p_user_id?: string | null
    }
    result: Array<Record<string, unknown>>
  }
  org_chart_management_chain: {
    args: {
      p_user_id: string
    }
    result: Array<Record<string, unknown>>
  }
  org_chart_peers: {
    args: {
      p_user_id: string
    }
    result: Array<Record<string, unknown>>
  }
  org_chart_reports: {
    args: {
      p_manager_id: string
      p_max_depth?: number | null
    }
    result: Array<Record<string, unknown>>
  }
  organization_portal_visibility_set: {
    args: {
      p_org_id: string
      p_party_roles: string[]
      p_reason: string
    }
    result: string
  }
  privileged_change_approve: {
    args: {
      p_change_id: string
      p_expected_row_version: number
      p_decision_note: string
    }
    result: Record<string, unknown>
  }
  privileged_change_cancel: {
    args: {
      p_change_id: string
      p_expected_row_version: number
      p_reason: string
    }
    result: string
  }
  privileged_change_propose: {
    args: {
      p_change_kind: string
      p_target_entity_type: string
      p_target_entity_id: string
      p_target_user_id: string
      p_payload: Record<string, unknown>
      p_reason: string
      p_expires_in_hours?: number | null
    }
    result: string
  }
  privileged_change_reject: {
    args: {
      p_change_id: string
      p_expected_row_version: number
      p_decision_note: string
    }
    result: string
  }
  revoke_all_my_sessions: {
    args: {
      p_keep_current?: boolean | null
    }
    result: void
  }
  revoke_my_session: {
    args: {
      p_session_id: string
    }
    result: void
  }
  pa_comment_close: {
    args: {
      p_comment_id: string
      p_status: string
      p_closure_note: string
      p_resolved_in_revision_id?: string | null
      p_expected_row_version?: number | null
      p_reason?: string | null
    }
    result: number
  }
  pa_comment_create: {
    args: {
      p_revision_id: string
      p_severity: string
      p_title: string
      p_body: string
      p_rule_reference?: string | null
      p_discipline_id?: string | null
      p_reason?: string | null
    }
    result: string
  }
  pa_comment_respond: {
    args: {
      p_comment_id: string
      p_body: string
      p_proposed_revision_id?: string | null
      p_reason?: string | null
    }
    result: string
  }
  pa_consultation_cancel: {
    args: {
      p_consultation_id: string
      p_expected_row_version: number
      p_reason: string
    }
    result: number
  }
  pa_consultation_request: {
    args: {
      p_revision_id: string
      p_requesting_discipline_id: string
      p_target_discipline_row_code: string
      p_question: string
      p_assigned_user_id?: string | null
      p_reason?: string | null
    }
    result: string
  }
  pa_consultation_respond: {
    args: {
      p_consultation_id: string
      p_response_text: string
      p_expected_row_version: number
      p_reason?: string | null
    }
    result: number
  }
  pa_contract_create: {
    args: {
      p_project_id: string
      p_contract_kind: string
      p_contract_ref: string
      p_signed_date: string
      p_class_rules_edition: string
      p_parent_contract_id?: string | null
      p_evidence_document_id?: string | null
      p_reason?: string | null
    }
    result: string
  }
  pa_contract_update: {
    args: {
      p_contract_id: string
      p_contract_ref: string
      p_signed_date: string
      p_class_rules_edition: string
      p_evidence_document_id: string
      p_expected_row_version: number
      p_reason: string
    }
    result: number
  }
  pa_document_cancel: {
    args: {
      p_document_id: string
      p_expected_row_version: number
      p_reason: string
    }
    result: number
  }
  pa_document_register: {
    args: {
      p_project_id: string
      p_document_no: string
      p_title: string
      p_discipline_row_code: string
      p_primary_discipline_id: string
      p_plan_type_code?: string | null
      p_purpose?: string | null
      p_default_vessel_scope?: string | null
      p_alteration_basis_kind?: string | null
      p_alteration_basis_date?: string | null
      p_alteration_rules_edition?: string | null
      p_reason?: string | null
    }
    result: string
  }
  pa_document_update: {
    args: {
      p_document_id: string
      p_title: string
      p_plan_type_code: string
      p_purpose: string
      p_default_vessel_scope: string
      p_alteration_basis_kind: string
      p_alteration_basis_date: string
      p_alteration_rules_edition: string
      p_expected_row_version: number
      p_reason: string
    }
    result: number
  }
  pa_letter_add_item: {
    args: {
      p_letter_id: string
      p_revision_id: string
      p_determination: string
      p_conditions_text?: string | null
      p_requires_survey_verification?: boolean | null
      p_verification_scope?: string | null
      p_project_vessel_ids?: string[] | null
    }
    result: string
  }
  pa_letter_create: {
    args: {
      p_project_id: string
      p_discipline_id: string
      p_title: string
      p_letter_kind?: string | null
      p_summary_notes?: string | null
      p_reason?: string | null
    }
    result: string
  }
  pa_letter_issue: {
    args: {
      p_letter_id: string
      p_expected_row_version: number
      p_reason: string
    }
    result: string
  }
  pa_letter_remove_item: {
    args: {
      p_letter_item_id: string
    }
    result: void
  }
  pa_project_create: {
    args: {
      p_project_kind: string
      p_title: string
      p_office_unit_id: string
      p_handling_unit_id: string
      p_applicant_org_id: string
      p_class_admission_requirement_id?: string | null
      p_reason?: string | null
    }
    result: string
  }
  pa_assignable_staff: {
    args: {
      p_project_id: string
      p_discipline_row_code: string
    }
    result: Array<{
      user_id: string
      display_name: string
      email: string | null
      unit_code: string
      job_title_code: string
      job_family: string
      can_lead: boolean
      can_review: boolean
      monitoring_status: string
    }>
  }
  pa_project_discipline_assign: {
    args: {
      p_discipline_id: string
      p_lead_user_id: string
      p_reviewer_user_id: string
      p_member_ids?: string[] | null
      p_expected_row_version?: number | null
      p_reason?: string | null
    }
    result: string
  }
  pa_project_discipline_close: {
    args: {
      p_discipline_id: string
      p_expected_row_version: number
      p_reason: string
    }
    result: string
  }
  pa_project_discipline_create: {
    args: {
      p_project_id: string
      p_discipline_row_code: string
      p_description?: string | null
      p_lead_user_id?: string | null
      p_reviewer_user_id?: string | null
      p_reason?: string | null
    }
    result: string
  }
  pa_project_party_remove: {
    args: {
      p_project_id: string
      p_party_id: string
      p_reason: string
    }
    result: void
  }
  pa_project_party_set: {
    args: {
      p_project_id: string
      p_org_id: string
      p_party_role: string
      p_reason?: string | null
    }
    result: string
  }
  pa_project_set_status: {
    args: {
      p_project_id: string
      p_status: string
      p_expected_row_version: number
      p_reason: string
    }
    result: number
  }
  pa_project_update: {
    args: {
      p_project_id: string
      p_title: string
      p_office_unit_id: string
      p_expected_row_version: number
      p_reason: string
    }
    result: number
  }
  pa_project_vessel_add: {
    args: {
      p_project_id: string
      p_ship_id: string
      p_rules_edition: string
      p_contract_id?: string | null
      p_contract_basis?: string | null
      p_option_exercised_date?: string | null
      p_basis_note?: string | null
      p_reason?: string | null
    }
    result: string
  }
  pa_project_vessel_deactivate: {
    args: {
      p_project_vessel_id: string
      p_expected_row_version: number
      p_reason: string
    }
    result: number
  }
  pa_project_vessel_update: {
    args: {
      p_project_vessel_id: string
      p_rules_edition: string
      p_contract_id: string
      p_contract_basis: string
      p_option_exercised_date: string
      p_basis_note: string
      p_expected_row_version: number
      p_reason: string
    }
    result: number
  }
  pa_revision_attach: {
    args: {
      p_submission_id: string
      p_document_id: string
      p_revision_label: string
      p_core_version_id: string
      p_project_vessel_ids?: string[] | null
    }
    result: string
  }
  pa_revision_attach_stamped: {
    args: {
      p_revision_id: string
      p_stamped_core_version_id: string
      p_reason?: string | null
    }
    result: number
  }
  pa_revision_detach: {
    args: {
      p_revision_id: string
    }
    result: void
  }
  pa_revision_set_vessels: {
    args: {
      p_revision_id: string
      p_project_vessel_ids: string[]
      p_reason: string
    }
    result: void
  }
  pa_revision_withdraw: {
    args: {
      p_revision_id: string
      p_expected_row_version: number
      p_reason: string
    }
    result: number
  }
  pa_submission_acknowledge: {
    args: {
      p_submission_id: string
      p_expected_row_version: number
      p_reason?: string | null
    }
    result: number
  }
  pa_submission_create: {
    args: {
      p_project_id: string
      p_transmittal_ref?: string | null
      p_submitted_by_org_id?: string | null
      p_reason?: string | null
    }
    result: string
  }
  pa_submission_submit: {
    args: {
      p_submission_id: string
      p_expected_row_version: number
      p_reason?: string | null
    }
    result: number
  }
  pa_survey_attention_verify: {
    args: {
      p_verification_id: string
      p_status: string
      p_verification_note: string
      p_survey_job_id?: string | null
      p_evidence_document_id?: string | null
      p_expected_row_version?: number | null
      p_reason?: string | null
    }
    result: number
  }
}

export interface RetroactiveRequirementFleetPreviewRow {
  ship_id: string
  imo_number: string
  ship_name: string
  flag_code: string
  type_iacs: string
  gross_tonnage: number | null
  keel_laid_date: string | null
  match_reason: string
  computed_due_date: string | null
  due_survey_catalog_code: string | null
  already_assigned: boolean
  current_applicability_status: string | null
}

export interface FlagAuthorizationPreviewResult {
  eval_scope?: 'certificate' | 'survey' | 'plan'
  decision: 'AUTHORIZED' | 'NOT_AUTHORIZED' | 'APPROVAL_REQUIRED' | 'UNDETERMINED'
  auth_level?: string | null
  reason_code: string
  reason_detail: string
  ship_id?: string
  flag_code?: string
  cert_code?: string | null
  survey_catalog_id?: number | null
  plan_type_code?: string | null
  convention_code?: string | null
  operation_code?: string
  document_outcome_code?: string | null
  template_code?: string | null
  max_validity_months?: number | null
  instrument_id?: string | null
  instrument_version?: number | null
  case_authorization_id?: string | null
  convention_applicability_id?: string | null
  personnel_user_id?: string | null
  personnel_authorized?: boolean | null
}
