-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION is_internal_caller()
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  select coalesce(private.active_role(), '') in (
    'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
    'int_manager', 'int_compliance', 'int_hr', 'int_training', 'int_finance', 'int_sysadmin'
  );
$$;

GRANT EXECUTE ON FUNCTION active_role() TO int_training;

GRANT EXECUTE ON FUNCTION caller_role() TO int_training;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_training;

GRANT EXECUTE ON FUNCTION claims() TO int_training;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_training;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_training;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_training;

GRANT EXECUTE ON FUNCTION is_worker() TO int_training;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_training;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_training;

GRANT EXECUTE ON FUNCTION my_offices() TO int_training;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_training;

GRANT EXECUTE ON FUNCTION my_position() TO int_training;

GRANT EXECUTE ON FUNCTION my_scope() TO int_training;

GRANT EXECUTE ON FUNCTION my_units() TO int_training;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION pre_request() TO int_training;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION uid() TO int_training;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION user_display_name(p_user_id uuid) TO int_training;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER POLICY administration_type_read ON administration_type TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY breakdown_template_read ON breakdown_template TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY breakdown_template_node_read ON breakdown_template_node TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY breakdown_template_node_particular_read ON breakdown_template_node_particular TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY certificate_action_read ON certificate_action TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY certificate_category_read ON certificate_category TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY certificate_internal_category_read ON certificate_internal_category TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY certificate_status_read ON certificate_status TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY certificate_template_read ON certificate_template TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY certificate_type_read ON certificate_type TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY certificate_validity_type_read ON certificate_validity_type TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY checklist_item_read ON checklist_item TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY checklist_item_particular_read ON checklist_item_particular TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY checklist_result_read ON checklist_result TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY checklist_section_read ON checklist_section TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY class_notation_read ON class_notation TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY class_status_read ON class_status TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY classification_society_read ON classification_society TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY document_staff_read ON document TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY document_version_staff_read ON document_version TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY finding_status_read ON finding_status TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY finding_type_read ON finding_type TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY flag_read ON flag TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY flag_cert_authorization_read ON flag_cert_authorization TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY flag_ro_agreement_read ON flag_ro_agreement TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY flag_survey_authorization_read ON flag_survey_authorization TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY notation_compatibility_read ON notation_compatibility TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY notation_group_read ON notation_group TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY org_unit_read ON org_unit TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY org_unit_type_read ON org_unit_type TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY region_read ON region TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY report_template_read ON report_template TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY ship_status_read ON ship_status TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY society_group_rendering_read ON society_group_rendering TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY survey_audit_catalog_read ON survey_audit_catalog TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY survey_audit_status_read ON survey_audit_status TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY survey_audit_type_read ON survey_audit_type TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY survey_documentation_read ON survey_documentation TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY survey_preparation_read ON survey_preparation TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY survey_preparation_section_read ON survey_preparation_section TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY vessel_type_iacs_read ON vessel_type_iacs TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY vessel_type_mms_read ON vessel_type_mms TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_training;

GRANT SELECT ON TABLE administration_type TO int_training;

GRANT SELECT ON TABLE breakdown_template TO int_training;

GRANT SELECT ON TABLE breakdown_template_node TO int_training;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_training;

GRANT SELECT ON TABLE certificate_action TO int_training;

GRANT SELECT ON TABLE certificate_category TO int_training;

GRANT SELECT ON TABLE certificate_internal_category TO int_training;

GRANT SELECT ON TABLE certificate_status TO int_training;

GRANT SELECT ON TABLE certificate_template TO int_training;

GRANT SELECT ON TABLE certificate_type TO int_training;

GRANT SELECT ON TABLE certificate_validity_type TO int_training;

GRANT SELECT ON TABLE checklist_item TO int_training;

GRANT SELECT ON TABLE checklist_item_particular TO int_training;

GRANT SELECT ON TABLE checklist_result TO int_training;

GRANT SELECT ON TABLE checklist_section TO int_training;

GRANT SELECT ON TABLE class_notation TO int_training;

GRANT SELECT ON TABLE class_status TO int_training;

GRANT SELECT ON TABLE classification_society TO int_training;

GRANT SELECT ON TABLE document TO int_training;

GRANT SELECT ON TABLE document_version TO int_training;

GRANT SELECT ON TABLE finding_status TO int_training;

GRANT SELECT ON TABLE finding_type TO int_training;

GRANT SELECT ON TABLE flag TO int_training;

GRANT SELECT ON TABLE flag_cert_authorization TO int_training;

GRANT SELECT ON TABLE flag_ro_agreement TO int_training;

GRANT SELECT ON TABLE flag_survey_authorization TO int_training;

GRANT SELECT ON TABLE notation_compatibility TO int_training;

GRANT SELECT ON TABLE notation_group TO int_training;

GRANT SELECT ON TABLE org_unit TO int_training;

GRANT SELECT ON TABLE org_unit_coverage TO int_training;

GRANT SELECT ON TABLE org_unit_type TO int_training;

GRANT SELECT ON TABLE region TO int_training;

GRANT SELECT ON TABLE report_template TO int_training;

GRANT SELECT ON TABLE routing_rule TO int_training;

GRANT SELECT ON TABLE ship_status TO int_training;

GRANT SELECT ON TABLE society_group_rendering TO int_training;

GRANT SELECT ON TABLE survey_audit_catalog TO int_training;

GRANT SELECT ON TABLE survey_audit_status TO int_training;

GRANT SELECT ON TABLE survey_audit_type TO int_training;

GRANT SELECT ON TABLE survey_documentation TO int_training;

GRANT SELECT ON TABLE survey_preparation TO int_training;

GRANT SELECT ON TABLE survey_preparation_section TO int_training;

GRANT SELECT ON TABLE vessel_type_iacs TO int_training;

GRANT SELECT ON TABLE vessel_type_mms TO int_training;

-- ===== schema: party  (pgschema 1.14.1) =====

set local search_path = party;

ALTER POLICY organization_staff_read ON organization TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY organization_address_staff_read ON organization_address TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

GRANT SELECT ON TABLE organization TO int_training;

GRANT SELECT ON TABLE organization_address TO int_training;

-- ===== schema: iam  (pgschema 1.14.1) =====

set local search_path = iam;

ALTER POLICY job_title_read ON job_title TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

-- ===== schema: audit_trail  (pgschema 1.14.1) =====

set local search_path = audit_trail;

ALTER POLICY event_own_read ON event TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY event_type_read ON event_type TO audit_sealer, ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker;

ALTER POLICY retention_class_read ON retention_class TO audit_sealer, ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker;

GRANT SELECT ON TABLE event TO int_training;

GRANT SELECT ON TABLE event_type TO int_training;

GRANT SELECT ON TABLE retention_class TO int_training;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER POLICY certificate_staff_read ON certificate TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY finding_comment_staff_read ON finding_comment TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY finding_comment_certificate_staff_read ON finding_comment_certificate TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY finding_comment_survey_audit_staff_read ON finding_comment_survey_audit TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY ship_staff_read ON ship TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY ship_breakdown_staff_read ON ship_breakdown TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY ship_breakdown_node_staff_read ON ship_breakdown_node TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY ship_breakdown_node_particular_staff_read ON ship_breakdown_node_particular TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY ship_class_notation_staff_read ON ship_class_notation TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY ship_party_staff_read ON ship_party TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY survey_audit_staff_read ON survey_audit TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

GRANT SELECT ON TABLE certificate TO int_training;

GRANT SELECT ON TABLE finding_comment TO int_training;

GRANT SELECT ON TABLE finding_comment_certificate TO int_training;

GRANT SELECT ON TABLE finding_comment_survey_audit TO int_training;

GRANT SELECT ON TABLE ship TO int_training;

GRANT SELECT ON TABLE ship_breakdown TO int_training;

GRANT SELECT ON TABLE ship_breakdown_node TO int_training;

GRANT SELECT ON TABLE ship_breakdown_node_particular TO int_training;

GRANT SELECT ON TABLE ship_class_notation TO int_training;

GRANT SELECT ON TABLE ship_party TO int_training;

GRANT SELECT ON TABLE survey_audit TO int_training;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER POLICY attendance_record_staff_read ON attendance_record TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY billing_milestone_staff_read ON billing_milestone TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY certificate_line_staff_read ON certificate_line TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY checklist_entry_staff_read ON checklist_entry TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY checklist_entry_particular_staff_read ON checklist_entry_particular TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY finding_line_staff_read ON finding_line TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY job_staff_read ON job TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY job_participant_staff_read ON job_participant TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY job_review_staff_read ON job_review TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY survey_line_staff_read ON survey_line TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY survey_request_staff_read ON survey_request TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY survey_request_item_staff_read ON survey_request_item TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

GRANT SELECT ON TABLE attendance_record TO int_training;

GRANT SELECT ON TABLE billing_milestone TO int_training;

GRANT SELECT ON TABLE certificate_line TO int_training;

GRANT SELECT ON TABLE checklist_entry TO int_training;

GRANT SELECT ON TABLE checklist_entry_particular TO int_training;

GRANT SELECT ON TABLE finding_line TO int_training;

GRANT SELECT ON TABLE job TO int_training;

GRANT SELECT ON TABLE job_participant TO int_training;

GRANT SELECT ON TABLE job_review TO int_training;

GRANT SELECT ON TABLE survey_line TO int_training;

GRANT SELECT ON TABLE survey_request TO int_training;

GRANT SELECT ON TABLE survey_request_item TO int_training;

-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

CREATE TABLE IF NOT EXISTS remedial_case (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    source_type text NOT NULL,
    job_id uuid,
    affected_row_codes text[] DEFAULT '{}' NOT NULL,
    suspend_immediately boolean DEFAULT true NOT NULL,
    status text DEFAULT 'open' NOT NULL,
    opened_by uuid NOT NULL,
    opened_by_role text NOT NULL,
    reason text NOT NULL,
    probation_monitoring_months integer DEFAULT 6 NOT NULL,
    closed_by uuid,
    closed_at timestamptz,
    closure_notes text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT remedial_case_pk PRIMARY KEY (id),
    CONSTRAINT remedial_case_close_four_eyes_ck CHECK (closed_by IS NULL OR closed_by <> user_id),
    CONSTRAINT remedial_case_four_eyes_ck CHECK (opened_by <> user_id),
    CONSTRAINT remedial_case_probation_ck CHECK (probation_monitoring_months >= 1 AND probation_monitoring_months <= 24),
    CONSTRAINT remedial_case_reason_ck CHECK (length(TRIM(BOTH FROM reason)) >= 5),
    CONSTRAINT remedial_case_source_ck CHECK (source_type IN ('unqualified_survey'::text, 'psc_detention'::text, 'flag_complaint'::text, 'monitoring_unsatisfactory'::text, 'internal_audit'::text, 'monitoring_overdue'::text, 'refresher_overdue'::text)),
    CONSTRAINT remedial_case_status_ck CHECK (status IN ('open'::text, 'ready_for_reinstatement'::text, 'closed'::text))
);

CREATE INDEX IF NOT EXISTS remedial_case_user_ix ON remedial_case (user_id, status);

ALTER TABLE remedial_case ENABLE ROW LEVEL SECURITY;

CREATE POLICY remedial_case_admin_read ON remedial_case FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY remedial_case_report_read ON remedial_case FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY remedial_case_self_read ON remedial_case FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (user_id = private.uid());

CREATE TABLE IF NOT EXISTS remedial_requirement (
    id uuid DEFAULT uuidv7(),
    case_id uuid NOT NULL,
    requirement_type text NOT NULL,
    course_code text,
    required_count integer DEFAULT 1 NOT NULL,
    description text NOT NULL,
    status text DEFAULT 'pending' NOT NULL,
    completed_at timestamptz,
    verified_by uuid,
    verification_notes text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT remedial_requirement_pk PRIMARY KEY (id),
    CONSTRAINT remedial_requirement_case_fk FOREIGN KEY (case_id) REFERENCES remedial_case (id) ON DELETE CASCADE,
    CONSTRAINT remedial_requirement_course_fk FOREIGN KEY (course_code) REFERENCES training_course (code),
    CONSTRAINT remedial_requirement_count_ck CHECK (required_count >= 1),
    CONSTRAINT remedial_requirement_status_ck CHECK (status IN ('pending'::text, 'completed'::text)),
    CONSTRAINT remedial_requirement_type_ck CHECK (requirement_type IN ('course'::text, 'supervised_survey'::text, 're_monitoring'::text))
);

CREATE INDEX IF NOT EXISTS remedial_requirement_case_ix ON remedial_requirement (case_id, status);

ALTER TABLE remedial_requirement ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS staff_competency_profile (
    user_id uuid,
    is_exclusive boolean DEFAULT true NOT NULL,
    academic_qualification text,
    prior_maritime_years numeric(4,1),
    prior_ro_name text,
    entry_verified_at timestamptz,
    entry_verified_by uuid,
    is_authorized_trainer boolean DEFAULT false NOT NULL,
    is_authorized_tutor boolean DEFAULT false NOT NULL,
    is_authorized_monitor boolean DEFAULT false NOT NULL,
    monitoring_interval_months integer DEFAULT 24 NOT NULL,
    grace_period_months integer DEFAULT 3 NOT NULL,
    notes text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT staff_competency_profile_pk PRIMARY KEY (user_id),
    CONSTRAINT staff_competency_profile_four_eyes_ck CHECK (entry_verified_by IS NULL OR entry_verified_by <> user_id),
    CONSTRAINT staff_competency_profile_grace_ck CHECK (grace_period_months >= 0 AND grace_period_months <= 12),
    CONSTRAINT staff_competency_profile_mon_interval_ck CHECK (monitoring_interval_months >= 1 AND monitoring_interval_months <= 60)
);

ALTER TABLE staff_competency_profile ENABLE ROW LEVEL SECURITY;

CREATE POLICY staff_competency_profile_admin_read ON staff_competency_profile FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY staff_competency_profile_report_read ON staff_competency_profile FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY staff_competency_profile_self_read ON staff_competency_profile FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (user_id = private.uid());

CREATE TABLE IF NOT EXISTS training_module (
    code text,
    module_type text NOT NULL,
    title text NOT NULL,
    description text,
    ro_code_ref text,
    is_general boolean DEFAULT false NOT NULL,
    min_exam_score numeric(5,2) DEFAULT 70.00 NOT NULL,
    min_practical_count integer DEFAULT 0 NOT NULL,
    active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT training_module_pk PRIMARY KEY (code),
    CONSTRAINT training_module_practical_ck CHECK (min_practical_count >= 0),
    CONSTRAINT training_module_score_ck CHECK (min_exam_score >= 0::numeric AND min_exam_score <= 100::numeric),
    CONSTRAINT training_module_type_ck CHECK (module_type IN ('T'::text, 'P'::text))
);

ALTER TABLE training_module ENABLE ROW LEVEL SECURITY;

CREATE POLICY training_module_read ON training_module FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS matrix_row_module_map (
    row_code text,
    module_code text,
    min_target_level text DEFAULT 'Q' NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    CONSTRAINT matrix_row_module_map_pk PRIMARY KEY (row_code, module_code),
    CONSTRAINT matrix_row_module_map_module_fk FOREIGN KEY (module_code) REFERENCES training_module (code) ON DELETE CASCADE,
    CONSTRAINT matrix_row_module_map_row_fk FOREIGN KEY (row_code) REFERENCES matrix_row (code) ON DELETE CASCADE,
    CONSTRAINT matrix_row_module_map_level_ck CHECK (min_target_level IN ('T'::text, 'Q'::text, 'L'::text))
);

ALTER TABLE matrix_row_module_map ENABLE ROW LEVEL SECURITY;

CREATE POLICY matrix_row_module_map_read ON matrix_row_module_map FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS module_course_map (
    module_code text,
    course_code text,
    is_mandatory boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    CONSTRAINT module_course_map_pk PRIMARY KEY (module_code, course_code),
    CONSTRAINT module_course_map_course_fk FOREIGN KEY (course_code) REFERENCES training_course (code) ON DELETE CASCADE,
    CONSTRAINT module_course_map_module_fk FOREIGN KEY (module_code) REFERENCES training_module (code) ON DELETE CASCADE
);

ALTER TABLE module_course_map ENABLE ROW LEVEL SECURITY;

CREATE POLICY module_course_map_read ON module_course_map FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS training_plan (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    title text NOT NULL,
    plan_kind text DEFAULT 'onboarding' NOT NULL,
    status text DEFAULT 'draft' NOT NULL,
    target_completion_date date,
    assigned_tutor_id uuid,
    prepared_by uuid NOT NULL,
    approved_by uuid,
    approved_at timestamptz,
    completed_at timestamptz,
    notes text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT training_plan_pk PRIMARY KEY (id),
    CONSTRAINT training_plan_approver_four_eyes_ck CHECK (approved_by IS NULL OR approved_by <> user_id),
    CONSTRAINT training_plan_kind_ck CHECK (plan_kind IN ('onboarding'::text, 'scope_expansion'::text, 'remedial'::text, 'prior_ro_transfer'::text)),
    CONSTRAINT training_plan_status_ck CHECK (status IN ('draft'::text, 'active'::text, 'completed'::text, 'cancelled'::text)),
    CONSTRAINT training_plan_tutor_four_eyes_ck CHECK (assigned_tutor_id IS NULL OR assigned_tutor_id <> user_id)
);

CREATE INDEX IF NOT EXISTS training_plan_user_ix ON training_plan (user_id, created_at DESC);

ALTER TABLE training_plan ENABLE ROW LEVEL SECURITY;

CREATE POLICY training_plan_admin_read ON training_plan FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY training_plan_report_read ON training_plan FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY training_plan_self_read ON training_plan FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING ((user_id = private.uid()) OR (assigned_tutor_id = private.uid()));

CREATE TABLE IF NOT EXISTS staff_course_enrollment (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    course_code text NOT NULL,
    plan_id uuid,
    module_code text,
    remedial_case_id uuid,
    enrollment_reason text DEFAULT 'training_plan' NOT NULL,
    affected_row_codes text[] DEFAULT '{}' NOT NULL,
    due_date date,
    grace_until date,
    status text DEFAULT 'enrolled' NOT NULL,
    completed_record_id uuid,
    completed_at timestamptz,
    enrolled_by uuid NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT staff_course_enrollment_pk PRIMARY KEY (id),
    CONSTRAINT staff_course_enrollment_course_fk FOREIGN KEY (course_code) REFERENCES training_course (code),
    CONSTRAINT staff_course_enrollment_module_fk FOREIGN KEY (module_code) REFERENCES training_module (code) ON DELETE SET NULL,
    CONSTRAINT staff_course_enrollment_plan_fk FOREIGN KEY (plan_id) REFERENCES training_plan (id) ON DELETE SET NULL,
    CONSTRAINT staff_course_enrollment_record_fk FOREIGN KEY (completed_record_id) REFERENCES staff_training_record (id) ON DELETE SET NULL,
    CONSTRAINT staff_course_enrollment_remedial_fk FOREIGN KEY (remedial_case_id) REFERENCES remedial_case (id) ON DELETE SET NULL,
    CONSTRAINT staff_course_enrollment_reason_ck CHECK (enrollment_reason IN ('training_plan'::text, 'refresher'::text, 'regulatory_update'::text, 'remedial'::text)),
    CONSTRAINT staff_course_enrollment_status_ck CHECK (status IN ('enrolled'::text, 'completed'::text, 'overdue'::text, 'waived'::text))
);

CREATE INDEX IF NOT EXISTS staff_course_enrollment_due_ix ON staff_course_enrollment (grace_until) WHERE status IN ('enrolled'::text, 'overdue'::text);

CREATE INDEX IF NOT EXISTS staff_course_enrollment_user_ix ON staff_course_enrollment (user_id, status);

ALTER TABLE staff_course_enrollment ENABLE ROW LEVEL SECURITY;

CREATE POLICY staff_course_enrollment_admin_read ON staff_course_enrollment FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY staff_course_enrollment_report_read ON staff_course_enrollment FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY staff_course_enrollment_self_read ON staff_course_enrollment FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (user_id = private.uid());

CREATE TABLE IF NOT EXISTS staff_module_enrollment (
    id uuid DEFAULT uuidv7(),
    plan_id uuid,
    user_id uuid NOT NULL,
    module_code text NOT NULL,
    status text DEFAULT 'enrolled' NOT NULL,
    exam_date date,
    exam_score numeric(5,2),
    exam_method text,
    examined_by uuid,
    examined_at timestamptz,
    exam_remarks text,
    tutor_confirmed_by uuid,
    tutor_confirmed_at timestamptz,
    tutor_remarks text,
    exemption_reason text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT staff_module_enrollment_pk PRIMARY KEY (id),
    CONSTRAINT staff_module_enrollment_module_fk FOREIGN KEY (module_code) REFERENCES training_module (code),
    CONSTRAINT staff_module_enrollment_plan_fk FOREIGN KEY (plan_id) REFERENCES training_plan (id) ON DELETE SET NULL,
    CONSTRAINT staff_module_enrollment_exam_four_eyes_ck CHECK (examined_by IS NULL OR examined_by <> user_id),
    CONSTRAINT staff_module_enrollment_exam_method_ck CHECK (exam_method IS NULL OR (exam_method IN ('written'::text, 'oral'::text, 'case_study'::text, 'practical_demo'::text))),
    CONSTRAINT staff_module_enrollment_status_ck CHECK (status IN ('enrolled'::text, 'in_progress'::text, 'examined_passed'::text, 'tutor_confirmed'::text, 'exempted_prior_ro'::text, 'failed'::text)),
    CONSTRAINT staff_module_enrollment_tutor_four_eyes_ck CHECK (tutor_confirmed_by IS NULL OR tutor_confirmed_by <> user_id)
);

CREATE UNIQUE INDEX IF NOT EXISTS staff_module_enrollment_plan_uq ON staff_module_enrollment (plan_id, user_id, module_code) WHERE (plan_id IS NOT NULL);

CREATE INDEX IF NOT EXISTS staff_module_enrollment_user_ix ON staff_module_enrollment (user_id, status);

ALTER TABLE staff_module_enrollment ENABLE ROW LEVEL SECURITY;

CREATE POLICY staff_module_enrollment_admin_read ON staff_module_enrollment FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY staff_module_enrollment_report_read ON staff_module_enrollment FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY staff_module_enrollment_self_read ON staff_module_enrollment FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING ((user_id = private.uid()) OR (examined_by = private.uid()) OR (tutor_confirmed_by = private.uid()));

CREATE TABLE IF NOT EXISTS training_plan_target (
    id uuid DEFAULT uuidv7(),
    plan_id uuid NOT NULL,
    row_code text NOT NULL,
    col_code text NOT NULL,
    target_level text DEFAULT 'Q' NOT NULL,
    status text DEFAULT 'in_progress' NOT NULL,
    granted_at timestamptz,
    granted_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT training_plan_target_pk PRIMARY KEY (id),
    CONSTRAINT training_plan_target_uq UNIQUE (plan_id, row_code, col_code),
    CONSTRAINT training_plan_target_plan_fk FOREIGN KEY (plan_id) REFERENCES training_plan (id) ON DELETE CASCADE,
    CONSTRAINT training_plan_target_row_fk FOREIGN KEY (row_code) REFERENCES matrix_row (code),
    CONSTRAINT training_plan_target_level_ck CHECK (target_level IN ('T'::text, 'Q'::text, 'L'::text)),
    CONSTRAINT training_plan_target_status_ck CHECK (status IN ('in_progress'::text, 'ready_for_grant'::text, 'granted'::text))
);

CREATE INDEX IF NOT EXISTS training_plan_target_plan_ix ON training_plan_target (plan_id);

ALTER TABLE training_plan_target ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION refresh_training_plan_targets(
    p_plan_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if p_plan_id is null then
    return;
  end if;

  update qual.training_plan_target t
     set status = 'ready_for_grant'
   where t.plan_id = p_plan_id
     and t.status = 'in_progress'
     and not exists (
       select 1
         from qual.staff_module_enrollment e
         join qual.training_module m on m.code = e.module_code
        where e.plan_id = p_plan_id
          and (
            m.is_general
            or exists (
              select 1 from qual.matrix_row_module_map mm
               where mm.row_code = t.row_code
                 and mm.module_code = e.module_code
            )
          )
          and e.status not in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')
     );
end;
$$;

ALTER TABLE matrix_row_module_map
ADD CONSTRAINT matrix_row_module_map_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE module_course_map
ADD CONSTRAINT module_course_map_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE remedial_case
ADD CONSTRAINT remedial_case_closed_by_fk FOREIGN KEY (closed_by) REFERENCES iam.app_user (id);

ALTER TABLE remedial_case
ADD CONSTRAINT remedial_case_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE remedial_case
ADD CONSTRAINT remedial_case_job_fk FOREIGN KEY (job_id) REFERENCES survey.job (id) ON DELETE SET NULL;

ALTER TABLE remedial_case
ADD CONSTRAINT remedial_case_opened_by_fk FOREIGN KEY (opened_by) REFERENCES iam.app_user (id);

ALTER TABLE remedial_case
ADD CONSTRAINT remedial_case_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE remedial_case
ADD CONSTRAINT remedial_case_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

ALTER TABLE remedial_requirement
ADD CONSTRAINT remedial_requirement_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE remedial_requirement
ADD CONSTRAINT remedial_requirement_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE remedial_requirement
ADD CONSTRAINT remedial_requirement_verified_by_fk FOREIGN KEY (verified_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_competency_profile
ADD CONSTRAINT staff_competency_profile_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_competency_profile
ADD CONSTRAINT staff_competency_profile_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_competency_profile
ADD CONSTRAINT staff_competency_profile_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id) ON DELETE CASCADE;

ALTER TABLE staff_competency_profile
ADD CONSTRAINT staff_competency_profile_verified_by_fk FOREIGN KEY (entry_verified_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_course_enrollment
ADD CONSTRAINT staff_course_enrollment_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_course_enrollment
ADD CONSTRAINT staff_course_enrollment_enrolled_by_fk FOREIGN KEY (enrolled_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_course_enrollment
ADD CONSTRAINT staff_course_enrollment_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_course_enrollment
ADD CONSTRAINT staff_course_enrollment_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

ALTER TABLE staff_module_enrollment
ADD CONSTRAINT staff_module_enrollment_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_module_enrollment
ADD CONSTRAINT staff_module_enrollment_exam_by_fk FOREIGN KEY (examined_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_module_enrollment
ADD CONSTRAINT staff_module_enrollment_tutor_by_fk FOREIGN KEY (tutor_confirmed_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_module_enrollment
ADD CONSTRAINT staff_module_enrollment_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_module_enrollment
ADD CONSTRAINT staff_module_enrollment_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

ALTER TABLE training_module
ADD CONSTRAINT training_module_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE training_module
ADD CONSTRAINT training_module_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE training_plan
ADD CONSTRAINT training_plan_approved_by_fk FOREIGN KEY (approved_by) REFERENCES iam.app_user (id);

ALTER TABLE training_plan
ADD CONSTRAINT training_plan_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE training_plan
ADD CONSTRAINT training_plan_prepared_by_fk FOREIGN KEY (prepared_by) REFERENCES iam.app_user (id);

ALTER TABLE training_plan
ADD CONSTRAINT training_plan_tutor_fk FOREIGN KEY (assigned_tutor_id) REFERENCES iam.app_user (id);

ALTER TABLE training_plan
ADD CONSTRAINT training_plan_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE training_plan
ADD CONSTRAINT training_plan_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

ALTER TABLE training_plan_target
ADD CONSTRAINT training_plan_target_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE training_plan_target
ADD CONSTRAINT training_plan_target_granted_by_fk FOREIGN KEY (granted_by) REFERENCES iam.app_user (id);

ALTER TABLE training_plan_target
ADD CONSTRAINT training_plan_target_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

CREATE POLICY remedial_requirement_read ON remedial_requirement FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (EXISTS ( SELECT 1 FROM remedial_case rc WHERE (rc.id = remedial_requirement.case_id)));

CREATE POLICY training_plan_target_read ON training_plan_target FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (EXISTS ( SELECT 1 FROM training_plan tp WHERE (tp.id = training_plan_target.plan_id)));

CREATE OR REPLACE TRIGGER remedial_case_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON remedial_case
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER remedial_case_stamp
    BEFORE INSERT OR UPDATE ON remedial_case
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER remedial_requirement_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON remedial_requirement
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER remedial_requirement_stamp
    BEFORE INSERT OR UPDATE ON remedial_requirement
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER staff_competency_profile_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON staff_competency_profile
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER staff_competency_profile_stamp
    BEFORE INSERT OR UPDATE ON staff_competency_profile
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER staff_course_enrollment_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON staff_course_enrollment
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER staff_course_enrollment_stamp
    BEFORE INSERT OR UPDATE ON staff_course_enrollment
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER staff_module_enrollment_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON staff_module_enrollment
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER staff_module_enrollment_stamp
    BEFORE INSERT OR UPDATE ON staff_module_enrollment
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER training_module_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON training_module
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER training_module_stamp
    BEFORE INSERT OR UPDATE ON training_module
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER training_plan_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON training_plan
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER training_plan_stamp
    BEFORE INSERT OR UPDATE ON training_plan
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER training_plan_target_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON training_plan_target
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER training_plan_target_stamp
    BEFORE INSERT OR UPDATE ON training_plan_target
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

REVOKE EXECUTE ON FUNCTION refresh_training_plan_targets(p_plan_id uuid) FROM PUBLIC;

ALTER POLICY activity_monitoring_admin_read ON activity_monitoring_record TO int_compliance, int_hr, int_sysadmin, int_training;

ALTER POLICY activity_monitoring_self_read ON activity_monitoring_record TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY flag_authorization_admin_read ON flag_authorization TO int_compliance, int_hr, int_sysadmin, int_training;

ALTER POLICY flag_authorization_self_read ON flag_authorization TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY matrix_cell_rule_read ON matrix_cell_rule TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY matrix_column_read ON matrix_column TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY matrix_row_read ON matrix_row TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER TABLE practical_training_log
ADD COLUMN module_code text CONSTRAINT practical_training_log_module_fk REFERENCES training_module (code) ON DELETE SET NULL;

ALTER TABLE practical_training_log
ADD COLUMN plan_id uuid CONSTRAINT practical_training_log_plan_fk REFERENCES training_plan (id) ON DELETE SET NULL;

ALTER POLICY practical_training_log_admin_read ON practical_training_log TO int_compliance, int_hr, int_sysadmin, int_training;

ALTER POLICY practical_training_log_self_read ON practical_training_log TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY qualification_read ON qualification TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY qualification_action_read ON qualification_action TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY qualification_prerequisite_read ON qualification_prerequisite TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER TABLE staff_matrix_entry
ADD COLUMN suspension_reason_code text CONSTRAINT staff_matrix_entry_susp_reason_ck CHECK (suspension_reason_code IS NULL OR (suspension_reason_code IN ('monitoring_overdue'::text, 'refresher_overdue'::text, 'corrective_action'::text, 'administrative'::text, 'inactivity_lapse'::text)));

ALTER TABLE staff_matrix_entry ADD COLUMN suspended_at timestamptz;

ALTER TABLE staff_matrix_entry
ADD COLUMN suspended_by uuid CONSTRAINT staff_matrix_entry_susp_by_fk REFERENCES iam.app_user (id);

ALTER TABLE staff_matrix_entry
ADD COLUMN training_plan_id uuid CONSTRAINT staff_matrix_entry_plan_fk REFERENCES training_plan (id) ON DELETE SET NULL;

ALTER TABLE staff_matrix_entry
ADD COLUMN remedial_case_id uuid CONSTRAINT staff_matrix_entry_remedial_fk REFERENCES remedial_case (id) ON DELETE SET NULL;

ALTER POLICY staff_matrix_entry_admin_read ON staff_matrix_entry TO int_compliance, int_hr, int_sysadmin, int_training;

ALTER POLICY staff_matrix_entry_self_read ON staff_matrix_entry TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY staff_qualification_admin_read ON staff_qualification TO int_compliance, int_hr, int_sysadmin, int_training;

ALTER POLICY staff_qualification_self_read ON staff_qualification TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY staff_training_record_admin_read ON staff_training_record TO int_compliance, int_hr, int_sysadmin, int_training;

ALTER POLICY staff_training_record_self_read ON staff_training_record TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

ALTER POLICY training_course_read ON training_course TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;

GRANT SELECT ON TABLE activity_monitoring_record TO int_training;

GRANT SELECT ON TABLE flag_authorization TO int_training;

GRANT SELECT ON TABLE matrix_cell_rule TO int_training;

GRANT SELECT ON TABLE matrix_column TO int_training;

GRANT SELECT ON TABLE matrix_row TO int_training;

GRANT SELECT ON TABLE matrix_row_module_map TO int_auditor;

GRANT SELECT ON TABLE matrix_row_module_map TO int_compliance;

GRANT SELECT ON TABLE matrix_row_module_map TO int_coordinator;

GRANT SELECT ON TABLE matrix_row_module_map TO int_finance;

GRANT SELECT ON TABLE matrix_row_module_map TO int_hr;

GRANT SELECT ON TABLE matrix_row_module_map TO int_manager;

GRANT SELECT ON TABLE matrix_row_module_map TO int_surveyor;

GRANT SELECT ON TABLE matrix_row_module_map TO int_sysadmin;

GRANT SELECT ON TABLE matrix_row_module_map TO int_training;

GRANT SELECT ON TABLE matrix_row_module_map TO int_viewer;

GRANT SELECT ON TABLE module_course_map TO int_auditor;

GRANT SELECT ON TABLE module_course_map TO int_compliance;

GRANT SELECT ON TABLE module_course_map TO int_coordinator;

GRANT SELECT ON TABLE module_course_map TO int_finance;

GRANT SELECT ON TABLE module_course_map TO int_hr;

GRANT SELECT ON TABLE module_course_map TO int_manager;

GRANT SELECT ON TABLE module_course_map TO int_surveyor;

GRANT SELECT ON TABLE module_course_map TO int_sysadmin;

GRANT SELECT ON TABLE module_course_map TO int_training;

GRANT SELECT ON TABLE module_course_map TO int_viewer;

GRANT SELECT ON TABLE practical_training_log TO int_training;

GRANT SELECT ON TABLE qualification TO int_training;

GRANT SELECT ON TABLE qualification_action TO int_training;

GRANT SELECT ON TABLE qualification_prerequisite TO int_training;

GRANT SELECT ON TABLE remedial_case TO int_auditor;

GRANT SELECT ON TABLE remedial_case TO int_compliance;

GRANT SELECT ON TABLE remedial_case TO int_coordinator;

GRANT SELECT ON TABLE remedial_case TO int_finance;

GRANT SELECT ON TABLE remedial_case TO int_hr;

GRANT SELECT ON TABLE remedial_case TO int_manager;

GRANT SELECT ON TABLE remedial_case TO int_surveyor;

GRANT SELECT ON TABLE remedial_case TO int_sysadmin;

GRANT SELECT ON TABLE remedial_case TO int_training;

GRANT SELECT ON TABLE remedial_case TO int_viewer;

GRANT SELECT ON TABLE remedial_requirement TO int_auditor;

GRANT SELECT ON TABLE remedial_requirement TO int_compliance;

GRANT SELECT ON TABLE remedial_requirement TO int_coordinator;

GRANT SELECT ON TABLE remedial_requirement TO int_finance;

GRANT SELECT ON TABLE remedial_requirement TO int_hr;

GRANT SELECT ON TABLE remedial_requirement TO int_manager;

GRANT SELECT ON TABLE remedial_requirement TO int_surveyor;

GRANT SELECT ON TABLE remedial_requirement TO int_sysadmin;

GRANT SELECT ON TABLE remedial_requirement TO int_training;

GRANT SELECT ON TABLE remedial_requirement TO int_viewer;

GRANT SELECT ON TABLE staff_competency_profile TO int_auditor;

GRANT SELECT ON TABLE staff_competency_profile TO int_compliance;

GRANT SELECT ON TABLE staff_competency_profile TO int_coordinator;

GRANT SELECT ON TABLE staff_competency_profile TO int_finance;

GRANT SELECT ON TABLE staff_competency_profile TO int_hr;

GRANT SELECT ON TABLE staff_competency_profile TO int_manager;

GRANT SELECT ON TABLE staff_competency_profile TO int_surveyor;

GRANT SELECT ON TABLE staff_competency_profile TO int_sysadmin;

GRANT SELECT ON TABLE staff_competency_profile TO int_training;

GRANT SELECT ON TABLE staff_competency_profile TO int_viewer;

GRANT SELECT ON TABLE staff_course_enrollment TO int_auditor;

GRANT SELECT ON TABLE staff_course_enrollment TO int_compliance;

GRANT SELECT ON TABLE staff_course_enrollment TO int_coordinator;

GRANT SELECT ON TABLE staff_course_enrollment TO int_finance;

GRANT SELECT ON TABLE staff_course_enrollment TO int_hr;

GRANT SELECT ON TABLE staff_course_enrollment TO int_manager;

GRANT SELECT ON TABLE staff_course_enrollment TO int_surveyor;

GRANT SELECT ON TABLE staff_course_enrollment TO int_sysadmin;

GRANT SELECT ON TABLE staff_course_enrollment TO int_training;

GRANT SELECT ON TABLE staff_course_enrollment TO int_viewer;

GRANT SELECT ON TABLE staff_matrix_entry TO int_training;

GRANT SELECT ON TABLE staff_module_enrollment TO int_auditor;

GRANT SELECT ON TABLE staff_module_enrollment TO int_compliance;

GRANT SELECT ON TABLE staff_module_enrollment TO int_coordinator;

GRANT SELECT ON TABLE staff_module_enrollment TO int_finance;

GRANT SELECT ON TABLE staff_module_enrollment TO int_hr;

GRANT SELECT ON TABLE staff_module_enrollment TO int_manager;

GRANT SELECT ON TABLE staff_module_enrollment TO int_surveyor;

GRANT SELECT ON TABLE staff_module_enrollment TO int_sysadmin;

GRANT SELECT ON TABLE staff_module_enrollment TO int_training;

GRANT SELECT ON TABLE staff_module_enrollment TO int_viewer;

GRANT SELECT ON TABLE staff_qualification TO int_training;

GRANT SELECT ON TABLE staff_training_record TO int_training;

GRANT SELECT ON TABLE training_course TO int_training;

GRANT SELECT ON TABLE training_module TO int_auditor;

GRANT SELECT ON TABLE training_module TO int_compliance;

GRANT SELECT ON TABLE training_module TO int_coordinator;

GRANT SELECT ON TABLE training_module TO int_finance;

GRANT SELECT ON TABLE training_module TO int_hr;

GRANT SELECT ON TABLE training_module TO int_manager;

GRANT SELECT ON TABLE training_module TO int_surveyor;

GRANT SELECT ON TABLE training_module TO int_sysadmin;

GRANT SELECT ON TABLE training_module TO int_training;

GRANT SELECT ON TABLE training_module TO int_viewer;

GRANT SELECT ON TABLE training_plan TO int_auditor;

GRANT SELECT ON TABLE training_plan TO int_compliance;

GRANT SELECT ON TABLE training_plan TO int_coordinator;

GRANT SELECT ON TABLE training_plan TO int_finance;

GRANT SELECT ON TABLE training_plan TO int_hr;

GRANT SELECT ON TABLE training_plan TO int_manager;

GRANT SELECT ON TABLE training_plan TO int_surveyor;

GRANT SELECT ON TABLE training_plan TO int_sysadmin;

GRANT SELECT ON TABLE training_plan TO int_training;

GRANT SELECT ON TABLE training_plan TO int_viewer;

GRANT SELECT ON TABLE training_plan_target TO int_auditor;

GRANT SELECT ON TABLE training_plan_target TO int_compliance;

GRANT SELECT ON TABLE training_plan_target TO int_coordinator;

GRANT SELECT ON TABLE training_plan_target TO int_finance;

GRANT SELECT ON TABLE training_plan_target TO int_hr;

GRANT SELECT ON TABLE training_plan_target TO int_manager;

GRANT SELECT ON TABLE training_plan_target TO int_surveyor;

GRANT SELECT ON TABLE training_plan_target TO int_sysadmin;

GRANT SELECT ON TABLE training_plan_target TO int_training;

GRANT SELECT ON TABLE training_plan_target TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION course_enrollment_batch_assign(
    p_course_code text,
    p_enrollment_reason text DEFAULT 'refresher',
    p_affected_row_codes text[] DEFAULT '{}',
    p_due_date date DEFAULT NULL,
    p_user_ids uuid[] DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_course_code text := upper(trim(coalesce(p_course_code, '')));
  v_due date := coalesce(p_due_date, (current_date + interval '60 days')::date);
  v_count int := 0;
  v_u record;
begin
  if v_role not in ('int_training', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if not exists (select 1 from qual.training_course where code = v_course_code) then
    raise exception 'course_not_found: %', v_course_code using errcode = 'P0002';
  end if;

  perform private.set_change_context('Batch enrolled mandatory course ' || v_course_code);

  for v_u in
    select distinct u.id as user_id, coalesce(cp.grace_period_months, 3) as grace_months
      from iam.app_user u
      left join qual.staff_competency_profile cp on cp.user_id = u.id
     where u.kind = 'internal'
       and u.status = 'active'
       and (
         (p_user_ids is not null and array_length(p_user_ids, 1) > 0 and u.id = any(p_user_ids))
         or (
           (p_user_ids is null or array_length(p_user_ids, 1) is null)
           and exists (
             select 1 from qual.staff_matrix_entry sme
              where sme.user_id = u.id
                and sme.status = 'active'
                and sme.revoked_at is null
                and sme.valid @> now()
                and (
                  coalesce(array_length(p_affected_row_codes, 1), 0) = 0
                  or sme.row_code = any(p_affected_row_codes)
                )
           )
         )
       )
  loop
    insert into qual.staff_course_enrollment (
      user_id, course_code, enrollment_reason, affected_row_codes,
      due_date, grace_until, status, enrolled_by
    ) values (
      v_u.user_id, v_course_code, coalesce(p_enrollment_reason, 'refresher'),
      coalesce(p_affected_row_codes, '{}'),
      v_due, (v_due + make_interval(months => v_u.grace_months))::date,
      'enrolled', v_uid
    );
    v_count := v_count + 1;
  end loop;

  perform private.emit_event(
    'qual.course.batch_enrolled', 'success', 'training_course', null, null,
    'Batch enrolled ' || v_course_code,
    jsonb_build_object(
      'course_code', v_course_code,
      'enrollment_reason', coalesce(p_enrollment_reason, 'refresher'),
      'affected_row_codes', coalesce(p_affected_row_codes, '{}'),
      'due_date', v_due,
      'enrolled_count', v_count
    )
  );

  return v_count;
end;
$$;

CREATE OR REPLACE FUNCTION qual_compliance_sweep()
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_mon_suspended int := 0;
  v_ref_suspended int := 0;
  v_rec record;
  v_cnt int;
begin
  if v_role not in ('worker', 'int_training', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.set_change_context('Automated RO Code monitoring & refresher compliance sweep');

  for v_rec in
    with latest_mon as (
      select distinct on (mr.monitored_user_id)
             mr.monitored_user_id as user_id,
             mr.next_monitoring_due
        from qual.activity_monitoring_record mr
       where mr.outcome in ('satisfactory', 'satisfactory_with_observations')
       order by mr.monitored_user_id, mr.monitoring_date desc, mr.created_at desc
    ),
    active_staff as (
      select sme.user_id,
             min(lower(sme.valid)) as earliest_grant_at,
             coalesce(cp.monitoring_interval_months, 24) as mon_months,
             coalesce(cp.grace_period_months, 3) as grace_months
        from qual.staff_matrix_entry sme
        left join qual.staff_competency_profile cp on cp.user_id = sme.user_id
       where sme.status = 'active'
         and sme.revoked_at is null
         and sme.valid @> now()
       group by sme.user_id, cp.monitoring_interval_months, cp.grace_period_months
    )
    select a.user_id
      from active_staff a
      left join latest_mon lm on lm.user_id = a.user_id
     where (
       lm.next_monitoring_due is not null
       and (lm.next_monitoring_due + make_interval(months => a.grace_months))::date < current_date
     )
     or (
       lm.next_monitoring_due is null
       and (a.earliest_grant_at + make_interval(months => (a.mon_months + a.grace_months))) < now()
     )
  loop
    update qual.staff_matrix_entry sme
       set status = 'suspended',
           suspension_reason_code = 'monitoring_overdue',
           suspended_at = now()
     where sme.user_id = v_rec.user_id
       and sme.status = 'active'
       and sme.revoked_at is null
       and sme.valid @> now();
    get diagnostics v_cnt = row_count;
    v_mon_suspended := v_mon_suspended + v_cnt;

    if v_cnt > 0 then
      perform private.emit_event(
        'qual.compliance.auto_suspended', 'success', 'app_user', v_rec.user_id, null,
        'Monitoring overdue beyond 3-month grace period',
        jsonb_build_object('reason_code', 'monitoring_overdue', 'suspended_cells', v_cnt)
      );
    end if;
  end loop;

  for v_rec in
    select sce.id, sce.user_id, sce.course_code, sce.affected_row_codes
      from qual.staff_course_enrollment sce
     where sce.enrollment_reason in ('refresher', 'regulatory_update')
       and sce.status in ('enrolled', 'overdue')
       and sce.grace_until is not null
       and sce.grace_until < current_date
  loop
    update qual.staff_course_enrollment
       set status = 'overdue'
     where id = v_rec.id and status = 'enrolled';

    update qual.staff_matrix_entry sme
       set status = 'suspended',
           suspension_reason_code = 'refresher_overdue',
           suspended_at = now()
     where sme.user_id = v_rec.user_id
       and sme.status = 'active'
       and sme.revoked_at is null
       and sme.valid @> now()
       and (
         coalesce(array_length(v_rec.affected_row_codes, 1), 0) = 0
         or sme.row_code = any(v_rec.affected_row_codes)
       );
    get diagnostics v_cnt = row_count;
    v_ref_suspended := v_ref_suspended + v_cnt;

    if v_cnt > 0 then
      perform private.emit_event(
        'qual.compliance.auto_suspended', 'success', 'app_user', v_rec.user_id, null,
        'Mandatory refresher overdue beyond 3-month grace period: ' || v_rec.course_code,
        jsonb_build_object('reason_code', 'refresher_overdue', 'course_code', v_rec.course_code, 'suspended_cells', v_cnt)
      );
    end if;
  end loop;

  return jsonb_build_object(
    'monitoring_suspended_cells', v_mon_suspended,
    'refresher_suspended_cells', v_ref_suspended,
    'total_suspended_cells', v_mon_suspended + v_ref_suspended
  );
end;
$$;

CREATE OR REPLACE FUNCTION remedial_case_open(
    p_user_id uuid,
    p_source_type text,
    p_job_id uuid DEFAULT NULL,
    p_affected_row_codes text[] DEFAULT '{}',
    p_suspend_immediately boolean DEFAULT true,
    p_reason text DEFAULT NULL,
    p_requirements jsonb DEFAULT '[]',
    p_probation_months integer DEFAULT 6
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_case_id uuid;
  v_suspended_cells int := 0;
  v_req jsonb;
  v_req_type text;
  v_course_code text;
  v_desc text;
  v_req_count int := 0;
begin
  if v_role not in ('int_training', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_uid = p_user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 5 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_reason));

  insert into qual.remedial_case (
    user_id, source_type, job_id, affected_row_codes, suspend_immediately,
    status, opened_by, opened_by_role, reason, probation_monitoring_months
  ) values (
    p_user_id, p_source_type, p_job_id, coalesce(p_affected_row_codes, '{}'),
    coalesce(p_suspend_immediately, true),
    'open', v_uid, v_role, trim(p_reason), coalesce(p_probation_months, 6)
  )
  returning id into v_case_id;

  if coalesce(p_suspend_immediately, true) then
    update qual.staff_matrix_entry sme
       set status = 'suspended',
           suspension_reason_code = 'corrective_action',
           suspended_at = now(),
           suspended_by = v_uid,
           remedial_case_id = v_case_id
     where sme.user_id = p_user_id
       and sme.status = 'active'
       and sme.revoked_at is null
       and sme.valid @> now()
       and (
         coalesce(array_length(p_affected_row_codes, 1), 0) = 0
         or sme.row_code = any(p_affected_row_codes)
       );
    get diagnostics v_suspended_cells = row_count;
  end if;

  if jsonb_typeof(p_requirements) = 'array' then
    for v_req in select * from jsonb_array_elements(p_requirements) loop
      v_req_type := coalesce(v_req->>'requirement_type', 'course');
      v_course_code := nullif(upper(trim(coalesce(v_req->>'course_code', ''))), '');
      v_desc := coalesce(nullif(trim(coalesce(v_req->>'description', '')), ''), 'Mandatory remedial requirement');

      insert into qual.remedial_requirement (
        case_id, requirement_type, course_code, required_count, description, status
      ) values (
        v_case_id, v_req_type, v_course_code,
        greatest(coalesce((v_req->>'required_count')::int, 1), 1),
        v_desc, 'pending'
      );
      v_req_count := v_req_count + 1;

      if v_req_type = 'course' and v_course_code is not null then
        insert into qual.staff_course_enrollment (
          user_id, course_code, remedial_case_id, enrollment_reason,
          affected_row_codes, due_date, grace_until, status, enrolled_by
        ) values (
          p_user_id, v_course_code, v_case_id, 'remedial',
          coalesce(p_affected_row_codes, '{}'),
          (current_date + interval '30 days')::date,
          (current_date + interval '30 days')::date,
          'enrolled', v_uid
        );
      end if;
    end loop;
  end if;

  perform private.emit_event(
    'qual.remedial.opened', 'success', 'remedial_case', v_case_id, null,
    trim(p_reason),
    jsonb_build_object(
      'user_id', p_user_id,
      'source_type', p_source_type,
      'opened_by_role', v_role,
      'suspended_cells', v_suspended_cells,
      'requirement_count', v_req_count
    )
  );

  return jsonb_build_object(
    'case_id', v_case_id,
    'suspended_cells', v_suspended_cells,
    'requirement_count', v_req_count
  );
end;
$$;

CREATE OR REPLACE FUNCTION remedial_case_reinstate(
    p_case_id uuid,
    p_closure_notes text
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_case qual.remedial_case;
  v_pending int := 0;
  v_reinstated int := 0;
begin
  if v_role not in ('int_training', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if p_closure_notes is null or length(trim(p_closure_notes)) < 5 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_case from qual.remedial_case where id = p_case_id for update;
  if not found then
    raise exception 'remedial_case_not_found' using errcode = 'P0002';
  end if;

  if v_uid = v_case.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if v_case.opened_by_role = 'int_compliance' and v_role <> 'int_compliance' then
    raise exception 'compliance_reinstatement_required' using errcode = '42501';
  end if;

  select count(*)::int into v_pending
    from qual.remedial_requirement
   where case_id = p_case_id and status <> 'completed';

  if v_pending > 0 then
    raise exception 'remedial_requirements_pending: %', v_pending using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_closure_notes));

  update qual.staff_matrix_entry sme
     set status = 'active',
         suspension_reason_code = null,
         suspended_at = null,
         suspended_by = null,
         remedial_case_id = null
   where sme.remedial_case_id = p_case_id
     and sme.status = 'suspended'
     and sme.revoked_at is null;
  get diagnostics v_reinstated = row_count;

  update qual.remedial_case
     set status = 'closed',
         closed_by = v_uid,
         closed_at = now(),
         closure_notes = trim(p_closure_notes)
   where id = p_case_id;

  insert into qual.staff_competency_profile (user_id, monitoring_interval_months, grace_period_months)
  values (v_case.user_id, v_case.probation_monitoring_months, 3)
  on conflict (user_id) do update set
    monitoring_interval_months = least(qual.staff_competency_profile.monitoring_interval_months, excluded.monitoring_interval_months);

  perform private.emit_event(
    'qual.remedial.reinstated', 'success', 'remedial_case', p_case_id, null,
    trim(p_closure_notes),
    jsonb_build_object(
      'user_id', v_case.user_id,
      'reinstated_cells', v_reinstated,
      'probation_monitoring_months', v_case.probation_monitoring_months
    )
  );

  return v_reinstated;
end;
$$;

CREATE OR REPLACE FUNCTION remedial_requirement_complete(
    p_requirement_id uuid,
    p_notes text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_req qual.remedial_requirement;
  v_case qual.remedial_case;
  v_case_status text;
begin
  if v_role not in ('int_training', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select * into v_req from qual.remedial_requirement where id = p_requirement_id for update;
  if not found then
    raise exception 'remedial_requirement_not_found' using errcode = 'P0002';
  end if;

  select * into v_case from qual.remedial_case where id = v_req.case_id for update;
  if v_uid = v_case.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_notes), ''), 'Remedial requirement verified'));

  update qual.remedial_requirement
     set status = 'completed',
         completed_at = now(),
         verified_by = v_uid,
         verification_notes = nullif(trim(coalesce(p_notes, '')), '')
   where id = p_requirement_id;

  if not exists (
    select 1 from qual.remedial_requirement
     where case_id = v_case.id and status <> 'completed'
  ) then
    update qual.remedial_case
       set status = 'ready_for_reinstatement'
     where id = v_case.id and status = 'open';
    v_case_status := 'ready_for_reinstatement';
  else
    v_case_status := v_case.status;
  end if;

  perform private.emit_event(
    'qual.remedial.requirement_completed', 'success', 'remedial_requirement', p_requirement_id, null,
    coalesce(nullif(trim(p_notes), ''), 'Remedial requirement verified'),
    jsonb_build_object('case_id', v_case.id, 'case_status', v_case_status)
  );

  return v_case_status;
end;
$$;

CREATE OR REPLACE FUNCTION staff_competency_profile_upsert(
    p_user_id uuid,
    p_is_exclusive boolean DEFAULT true,
    p_academic_qualification text DEFAULT NULL,
    p_prior_maritime_years numeric DEFAULT NULL,
    p_prior_ro_name text DEFAULT NULL,
    p_verify_entry boolean DEFAULT false,
    p_is_authorized_trainer boolean DEFAULT false,
    p_is_authorized_tutor boolean DEFAULT false,
    p_is_authorized_monitor boolean DEFAULT false,
    p_monitoring_interval_months integer DEFAULT 24,
    p_grace_period_months integer DEFAULT 3,
    p_notes text DEFAULT NULL,
    p_reason text DEFAULT 'Competency profile updated'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
begin
  if v_role not in ('int_training', 'int_compliance', 'int_hr') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if p_verify_entry and v_uid = p_user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Competency profile updated'));

  insert into qual.staff_competency_profile (
    user_id, is_exclusive, academic_qualification, prior_maritime_years, prior_ro_name,
    entry_verified_at, entry_verified_by,
    is_authorized_trainer, is_authorized_tutor, is_authorized_monitor,
    monitoring_interval_months, grace_period_months, notes
  ) values (
    p_user_id,
    coalesce(p_is_exclusive, true),
    nullif(trim(coalesce(p_academic_qualification, '')), ''),
    p_prior_maritime_years,
    nullif(trim(coalesce(p_prior_ro_name, '')), ''),
    case when p_verify_entry then now() else null end,
    case when p_verify_entry then v_uid else null end,
    coalesce(p_is_authorized_trainer, false),
    coalesce(p_is_authorized_tutor, false),
    coalesce(p_is_authorized_monitor, false),
    coalesce(p_monitoring_interval_months, 24),
    coalesce(p_grace_period_months, 3),
    nullif(trim(coalesce(p_notes, '')), '')
  )
  on conflict (user_id) do update set
    is_exclusive = excluded.is_exclusive,
    academic_qualification = excluded.academic_qualification,
    prior_maritime_years = excluded.prior_maritime_years,
    prior_ro_name = excluded.prior_ro_name,
    entry_verified_at = coalesce(excluded.entry_verified_at, qual.staff_competency_profile.entry_verified_at),
    entry_verified_by = coalesce(excluded.entry_verified_by, qual.staff_competency_profile.entry_verified_by),
    is_authorized_trainer = excluded.is_authorized_trainer,
    is_authorized_tutor = excluded.is_authorized_tutor,
    is_authorized_monitor = excluded.is_authorized_monitor,
    monitoring_interval_months = excluded.monitoring_interval_months,
    grace_period_months = excluded.grace_period_months,
    notes = excluded.notes;

  perform private.emit_event(
    'qual.profile.updated', 'success', 'app_user', p_user_id, null,
    coalesce(nullif(trim(p_reason), ''), 'Competency profile updated'),
    jsonb_build_object(
      'is_exclusive', coalesce(p_is_exclusive, true),
      'is_authorized_trainer', coalesce(p_is_authorized_trainer, false),
      'is_authorized_tutor', coalesce(p_is_authorized_tutor, false),
      'is_authorized_monitor', coalesce(p_is_authorized_monitor, false),
      'monitoring_interval_months', coalesce(p_monitoring_interval_months, 24),
      'grace_period_months', coalesce(p_grace_period_months, 3)
    )
  );

  return p_user_id;
end;
$$;

CREATE OR REPLACE FUNCTION training_module_examine(
    p_enrollment_id uuid,
    p_exam_date date,
    p_exam_score numeric,
    p_exam_method text DEFAULT 'written',
    p_passed boolean DEFAULT true,
    p_remarks text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_enr qual.staff_module_enrollment;
  v_mod qual.training_module;
  v_is_trainer boolean := false;
  v_incomplete_courses int := 0;
  v_new_status text;
begin
  select * into v_enr from qual.staff_module_enrollment where id = p_enrollment_id for update;
  if not found then
    raise exception 'module_enrollment_not_found' using errcode = 'P0002';
  end if;

  select * into v_mod from qual.training_module where code = v_enr.module_code;
  if v_mod.module_type <> 'T' then
    raise exception 'module_is_not_theoretical' using errcode = '22023';
  end if;

  if v_uid = v_enr.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  select coalesce(cp.is_authorized_trainer, false) into v_is_trainer
    from qual.staff_competency_profile cp
   where cp.user_id = v_uid;

  if v_role not in ('int_training', 'int_compliance') and not coalesce(v_is_trainer, false) then
    raise exception 'trainer_authority_required' using errcode = '42501';
  end if;

  if coalesce(p_passed, true) then
    select count(*)::int into v_incomplete_courses
      from qual.staff_course_enrollment sce
     where sce.plan_id = v_enr.plan_id
       and sce.user_id = v_enr.user_id
       and sce.module_code = v_enr.module_code
       and sce.status <> 'completed'
       and sce.status <> 'waived';

    if v_incomplete_courses > 0 then
      raise exception 'mandatory_courses_incomplete: %', v_incomplete_courses using errcode = '22023';
    end if;

    if p_exam_score is not null and p_exam_score < v_mod.min_exam_score then
      raise exception 'exam_score_below_pass_threshold' using errcode = '22023';
    end if;
    v_new_status := 'examined_passed';
  else
    v_new_status := 'failed';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_remarks), ''), 'T-module examined'));

  update qual.staff_module_enrollment
     set status = v_new_status,
         exam_date = coalesce(p_exam_date, current_date),
         exam_score = p_exam_score,
         exam_method = coalesce(p_exam_method, 'written'),
         examined_by = v_uid,
         examined_at = now(),
         exam_remarks = nullif(trim(coalesce(p_remarks, '')), '')
   where id = p_enrollment_id;

  perform qual.refresh_training_plan_targets(v_enr.plan_id);

  perform private.emit_event(
    'qual.module.examined', 'success', 'staff_module_enrollment', p_enrollment_id, null,
    coalesce(nullif(trim(p_remarks), ''), 'Theoretical module examined'),
    jsonb_build_object(
      'user_id', v_enr.user_id,
      'module_code', v_enr.module_code,
      'exam_score', p_exam_score,
      'status', v_new_status
    )
  );

  return v_new_status;
end;
$$;

CREATE OR REPLACE FUNCTION training_module_tutor_confirm(
    p_enrollment_id uuid,
    p_remarks text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_enr qual.staff_module_enrollment;
  v_mod qual.training_module;
  v_is_tutor boolean := false;
  v_has_lead_cell boolean := false;
  v_signed_off_count int := 0;
begin
  select * into v_enr from qual.staff_module_enrollment where id = p_enrollment_id for update;
  if not found then
    raise exception 'module_enrollment_not_found' using errcode = 'P0002';
  end if;

  select * into v_mod from qual.training_module where code = v_enr.module_code;
  if v_mod.module_type <> 'P' then
    raise exception 'module_is_not_practical' using errcode = '22023';
  end if;

  if v_uid = v_enr.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  select coalesce(cp.is_authorized_tutor, false) into v_is_tutor
    from qual.staff_competency_profile cp
   where cp.user_id = v_uid;

  select exists (
    select 1
      from qual.staff_matrix_entry sme
      join qual.matrix_row_module_map mm on mm.row_code = sme.row_code
     where sme.user_id = v_uid
       and mm.module_code = v_enr.module_code
       and sme.level = 'L'
       and sme.status = 'active'
       and sme.revoked_at is null
       and sme.valid @> now()
  ) into v_has_lead_cell;

  if v_role not in ('int_training', 'int_compliance', 'int_manager')
     and not coalesce(v_is_tutor, false)
     and not coalesce(v_has_lead_cell, false)
  then
    raise exception 'tutor_authority_required' using errcode = '42501';
  end if;

  select count(*)::int into v_signed_off_count
    from qual.practical_training_log ptl
   where ptl.trainee_user_id = v_enr.user_id
     and ptl.signed_off_at is not null
     and ptl.competency_rating = 'satisfactory'
     and (
       ptl.module_code = v_enr.module_code
       or ptl.matrix_row_code in (
         select mm.row_code from qual.matrix_row_module_map mm where mm.module_code = v_enr.module_code
       )
     );

  if v_signed_off_count < v_mod.min_practical_count then
    raise exception 'insufficient_practical_logs: have % need %', v_signed_off_count, v_mod.min_practical_count using errcode = '22023';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_remarks), ''), 'P-module confirmed by tutor'));

  update qual.staff_module_enrollment
     set status = 'tutor_confirmed',
         tutor_confirmed_by = v_uid,
         tutor_confirmed_at = now(),
         tutor_remarks = nullif(trim(coalesce(p_remarks, '')), '')
   where id = p_enrollment_id;

  perform qual.refresh_training_plan_targets(v_enr.plan_id);

  perform private.emit_event(
    'qual.module.tutor_confirmed', 'success', 'staff_module_enrollment', p_enrollment_id, null,
    coalesce(nullif(trim(p_remarks), ''), 'Practical module confirmed by tutor'),
    jsonb_build_object(
      'user_id', v_enr.user_id,
      'module_code', v_enr.module_code,
      'signed_off_practical_count', v_signed_off_count
    )
  );

  return 'tutor_confirmed';
end;
$$;

CREATE OR REPLACE FUNCTION training_module_upsert(
    p_code text,
    p_module_type text,
    p_title text,
    p_description text DEFAULT NULL,
    p_ro_code_ref text DEFAULT NULL,
    p_is_general boolean DEFAULT false,
    p_min_exam_score numeric DEFAULT 80.00,
    p_min_practical_count integer DEFAULT 0,
    p_course_codes text[] DEFAULT '{}',
    p_matrix_row_codes text[] DEFAULT '{}',
    p_reason text DEFAULT 'Training module updated'
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_code text := upper(trim(coalesce(p_code, '')));
  v_cc text;
  v_rc text;
begin
  if v_role not in ('int_training', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_code = '' or p_title is null or length(trim(p_title)) < 2 then
    raise exception 'invalid_training_module' using errcode = '22023';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Training module updated'));

  insert into qual.training_module (
    code, module_type, title, description, ro_code_ref, is_general, min_exam_score, min_practical_count
  ) values (
    v_code, p_module_type, trim(p_title), nullif(trim(coalesce(p_description, '')), ''),
    nullif(trim(coalesce(p_ro_code_ref, '')), ''),
    coalesce(p_is_general, false),
    coalesce(p_min_exam_score, 80.00),
    coalesce(p_min_practical_count, 0)
  )
  on conflict (code) do update set
    module_type = excluded.module_type,
    title = excluded.title,
    description = excluded.description,
    ro_code_ref = excluded.ro_code_ref,
    is_general = excluded.is_general,
    min_exam_score = excluded.min_exam_score,
    min_practical_count = excluded.min_practical_count,
    active = true;

  delete from qual.module_course_map where module_code = v_code;
  foreach v_cc in array coalesce(p_course_codes, '{}') loop
    if trim(v_cc) <> '' then
      insert into qual.module_course_map (module_code, course_code, is_mandatory)
      values (v_code, upper(trim(v_cc)), true)
      on conflict do nothing;
    end if;
  end loop;

  delete from qual.matrix_row_module_map where module_code = v_code;
  foreach v_rc in array coalesce(p_matrix_row_codes, '{}') loop
    if trim(v_rc) <> '' then
      insert into qual.matrix_row_module_map (row_code, module_code, min_target_level)
      values (upper(trim(v_rc)), v_code, 'Q')
      on conflict do nothing;
    end if;
  end loop;

  perform private.emit_event(
    'qual.module.upserted', 'success', 'training_module', null, null,
    coalesce(nullif(trim(p_reason), ''), 'Training module updated'),
    jsonb_build_object('code', v_code, 'module_type', p_module_type, 'title', trim(p_title))
  );

  return v_code;
end;
$$;

CREATE OR REPLACE FUNCTION training_plan_create(
    p_user_id uuid,
    p_title text,
    p_plan_kind text DEFAULT 'onboarding',
    p_targets jsonb DEFAULT '[]',
    p_target_completion_date date DEFAULT NULL,
    p_assigned_tutor_id uuid DEFAULT NULL,
    p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_target_unit uuid;
  v_plan_id uuid;
  v_item jsonb;
  v_row_code text;
  v_col_code text;
  v_target_level text;
  v_row_codes text[] := '{}';
  v_mod record;
  v_course record;
  v_existing_rec_id uuid;
  v_enrolled_modules int := 0;
  v_enrolled_courses int := 0;
  v_grace_months int := 3;
begin
  if v_role not in ('int_training', 'int_compliance', 'int_manager') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if p_user_id = v_uid then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if p_title is null or length(trim(p_title)) < 3 then
    raise exception 'title_required' using errcode = '22023';
  end if;

  if jsonb_typeof(p_targets) <> 'array' or jsonb_array_length(p_targets) = 0 then
    raise exception 'targets_required' using errcode = '22023';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = p_user_id and sp.valid @> now()
   limit 1;

  if v_role = 'int_manager' and v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  end if;

  select coalesce(cp.grace_period_months, 3) into v_grace_months
    from qual.staff_competency_profile cp
   where cp.user_id = p_user_id;

  perform private.set_change_context('Training plan created: ' || trim(p_title));

  insert into qual.training_plan (
    user_id, title, plan_kind, status, target_completion_date,
    assigned_tutor_id, prepared_by, approved_by, approved_at, notes
  ) values (
    p_user_id, trim(p_title), coalesce(p_plan_kind, 'onboarding'), 'active',
    p_target_completion_date, p_assigned_tutor_id,
    v_uid, v_uid, now(), nullif(trim(coalesce(p_notes, '')), '')
  )
  returning id into v_plan_id;

  for v_item in select * from jsonb_array_elements(p_targets) loop
    v_row_code := upper(trim(coalesce(v_item->>'row_code', '')));
    v_col_code := upper(trim(coalesce(v_item->>'col_code', '')));
    v_target_level := upper(trim(coalesce(v_item->>'target_level', 'Q')));

    if v_row_code = '' or v_col_code = '' then
      raise exception 'invalid_target_cell' using errcode = '22023';
    end if;

    insert into qual.training_plan_target (plan_id, row_code, col_code, target_level, status)
    values (v_plan_id, v_row_code, v_col_code, v_target_level, 'in_progress')
    on conflict (plan_id, row_code, col_code) do nothing;

    if not (v_row_code = any(v_row_codes)) then
      v_row_codes := array_append(v_row_codes, v_row_code);
    end if;
  end loop;

  for v_mod in
    select distinct m.code, m.module_type
      from qual.training_module m
     where m.active
       and (
         (coalesce(p_plan_kind, 'onboarding') = 'onboarding' and m.is_general)
         or exists (
           select 1 from qual.matrix_row_module_map mm
            where mm.module_code = m.code
              and mm.row_code = any(v_row_codes)
         )
       )
     order by m.code
  loop
    insert into qual.staff_module_enrollment (plan_id, user_id, module_code, status)
    values (v_plan_id, p_user_id, v_mod.code, 'enrolled')
    on conflict do nothing;
    v_enrolled_modules := v_enrolled_modules + 1;

    for v_course in
      select mc.course_code, tc.id as course_id
        from qual.module_course_map mc
        join qual.training_course tc on tc.code = mc.course_code
       where mc.module_code = v_mod.code
    loop
      select str.id into v_existing_rec_id
        from qual.staff_training_record str
       where str.user_id = p_user_id
         and str.course_id = v_course.course_id
         and str.status = 'verified'
         and (str.valid_until is null or str.valid_until >= current_date)
       order by str.completed_on desc
       limit 1;

      insert into qual.staff_course_enrollment (
        user_id, course_code, plan_id, module_code, enrollment_reason,
        due_date, grace_until, status, completed_record_id, completed_at, enrolled_by
      ) values (
        p_user_id, v_course.course_code, v_plan_id, v_mod.code, 'training_plan',
        p_target_completion_date,
        case when p_target_completion_date is not null then (p_target_completion_date + make_interval(months => coalesce(v_grace_months, 3)))::date else null end,
        case when v_existing_rec_id is not null then 'completed' else 'enrolled' end,
        v_existing_rec_id,
        case when v_existing_rec_id is not null then now() else null end,
        v_uid
      );
      v_enrolled_courses := v_enrolled_courses + 1;
    end loop;
  end loop;

  perform private.emit_event(
    'qual.training_plan.created', 'success', 'training_plan', v_plan_id, v_target_unit,
    trim(p_title),
    jsonb_build_object(
      'user_id', p_user_id,
      'plan_kind', coalesce(p_plan_kind, 'onboarding'),
      'target_count', jsonb_array_length(p_targets),
      'enrolled_modules', v_enrolled_modules,
      'enrolled_courses', v_enrolled_courses
    )
  );

  return jsonb_build_object(
    'plan_id', v_plan_id,
    'enrolled_modules', v_enrolled_modules,
    'enrolled_courses', v_enrolled_courses
  );
end;
$$;

CREATE OR REPLACE FUNCTION training_plan_get(
    p_plan_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_plan qual.training_plan;
begin
  select * into v_plan from qual.training_plan where id = p_plan_id;
  if not found then
    raise exception 'training_plan_not_found' using errcode = 'P0002';
  end if;

  if v_uid <> v_plan.user_id
     and v_uid <> coalesce(v_plan.assigned_tutor_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and v_role not in ('int_training', 'int_compliance', 'int_hr', 'int_manager', 'int_sysadmin')
  then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  return jsonb_build_object(
    'plan', jsonb_build_object(
      'id', v_plan.id,
      'user_id', v_plan.user_id,
      'staff_name', private.user_display_name(v_plan.user_id),
      'title', v_plan.title,
      'plan_kind', v_plan.plan_kind,
      'status', v_plan.status,
      'target_completion_date', v_plan.target_completion_date,
      'assigned_tutor_id', v_plan.assigned_tutor_id,
      'assigned_tutor_name', case when v_plan.assigned_tutor_id is not null then private.user_display_name(v_plan.assigned_tutor_id) else null end,
      'prepared_by_name', private.user_display_name(v_plan.prepared_by),
      'notes', v_plan.notes,
      'created_at', v_plan.created_at,
      'completed_at', v_plan.completed_at
    ),
    'targets', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', t.id,
        'row_code', t.row_code,
        'row_label', r.label,
        'section', r.section,
        'col_code', t.col_code,
        'target_level', t.target_level,
        'status', t.status,
        'granted_at', t.granted_at
      ) order by r.section, r.sort_order, t.col_code)
      from qual.training_plan_target t
      join qual.matrix_row r on r.code = t.row_code
      where t.plan_id = p_plan_id
    ), '[]'::jsonb),
    'modules', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', e.id,
        'module_code', e.module_code,
        'module_type', m.module_type,
        'title', m.title,
        'ro_code_ref', m.ro_code_ref,
        'min_exam_score', m.min_exam_score,
        'min_practical_count', m.min_practical_count,
        'status', e.status,
        'exam_date', e.exam_date,
        'exam_score', e.exam_score,
        'exam_method', e.exam_method,
        'examined_by_name', case when e.examined_by is not null then private.user_display_name(e.examined_by) else null end,
        'examined_at', e.examined_at,
        'exam_remarks', e.exam_remarks,
        'tutor_confirmed_by_name', case when e.tutor_confirmed_by is not null then private.user_display_name(e.tutor_confirmed_by) else null end,
        'tutor_confirmed_at', e.tutor_confirmed_at,
        'tutor_remarks', e.tutor_remarks,
        'signed_off_practical_count', (
          select count(*)::int
            from qual.practical_training_log ptl
           where ptl.trainee_user_id = v_plan.user_id
             and ptl.signed_off_at is not null
             and (
               ptl.module_code = e.module_code
               or ptl.matrix_row_code in (
                 select mm.row_code from qual.matrix_row_module_map mm where mm.module_code = e.module_code
               )
             )
        )
      ) order by m.module_type desc, m.is_general desc, m.code)
      from qual.staff_module_enrollment e
      join qual.training_module m on m.code = e.module_code
      where e.plan_id = p_plan_id
    ), '[]'::jsonb),
    'courses', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sce.id,
        'course_code', sce.course_code,
        'course_title', tc.title,
        'module_code', sce.module_code,
        'due_date', sce.due_date,
        'grace_until', sce.grace_until,
        'status', sce.status,
        'completed_at', sce.completed_at
      ) order by sce.module_code, sce.course_code)
      from qual.staff_course_enrollment sce
      join qual.training_course tc on tc.code = sce.course_code
      where sce.plan_id = p_plan_id
    ), '[]'::jsonb)
  );
end;
$$;

CREATE OR REPLACE FUNCTION training_plan_grant_target(
    p_target_id uuid,
    p_reason text DEFAULT 'Training plan T and P modules completed'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_target qual.training_plan_target;
  v_plan qual.training_plan;
  v_row qual.matrix_row;
  v_incomplete int := 0;
  v_is_exclusive boolean := true;
  v_valid_until timestamptz;
  v_entry_id uuid;
begin
  if v_role not in ('int_training', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select * into v_target from qual.training_plan_target where id = p_target_id for update;
  if not found then
    raise exception 'training_plan_target_not_found' using errcode = 'P0002';
  end if;

  select * into v_plan from qual.training_plan where id = v_target.plan_id for update;
  if v_uid = v_plan.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  select * into v_row from qual.matrix_row where code = v_target.row_code;

  select coalesce(cp.is_exclusive, true) into v_is_exclusive
    from qual.staff_competency_profile cp
   where cp.user_id = v_plan.user_id;

  if v_row.section = 'statutory' and not coalesce(v_is_exclusive, true) and v_role <> 'int_compliance' then
    raise exception 'exclusive_surveyor_required_for_statutory' using errcode = '22023';
  end if;

  select count(*)::int into v_incomplete
    from qual.staff_module_enrollment e
    join qual.training_module m on m.code = e.module_code
   where e.plan_id = v_plan.id
     and (
       m.is_general
       or exists (
         select 1 from qual.matrix_row_module_map mm
          where mm.row_code = v_target.row_code
            and mm.module_code = e.module_code
       )
     )
     and e.status not in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro');

  if v_incomplete > 0 then
    raise exception 'required_modules_incomplete: %', v_incomplete using errcode = '22023';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Training plan target granted'));

  update qual.staff_matrix_entry e
     set status = 'revoked',
         valid = tstzrange(lower(e.valid), now(), '[)'),
         revoked_at = now(),
         revoked_by = v_uid,
         revoke_reason = 'Superseded by training plan grant'
   where e.user_id = v_plan.user_id
     and e.row_code = v_target.row_code
     and e.col_code = v_target.col_code
     and e.revoked_at is null
     and e.valid @> now();

  v_valid_until := case
    when v_row.reverification_months is not null then now() + make_interval(months => v_row.reverification_months)
    else null
  end;

  insert into qual.staff_matrix_entry (
    user_id, row_code, col_code, level, status, valid,
    basis_type, evidence_note, granted_by, grant_reason, training_plan_id
  ) values (
    v_plan.user_id, v_target.row_code, v_target.col_code, v_target.target_level, 'active',
    tstzrange(now(), v_valid_until, '[)'),
    'training_and_practical',
    'Completed training plan: ' || v_plan.title,
    v_uid,
    coalesce(nullif(trim(p_reason), ''), 'Training plan T and P modules completed'),
    v_plan.id
  )
  returning id into v_entry_id;

  update qual.training_plan_target
     set status = 'granted',
         granted_at = now(),
         granted_by = v_uid
   where id = p_target_id;

  if not exists (
    select 1 from qual.training_plan_target t
     where t.plan_id = v_plan.id and t.status <> 'granted'
  ) then
    update qual.training_plan
       set status = 'completed',
           completed_at = now()
     where id = v_plan.id;
  end if;

  perform private.emit_event(
    'qual.training_plan.target_granted', 'success', 'staff_matrix_entry', v_entry_id, null,
    coalesce(nullif(trim(p_reason), ''), 'Training plan target granted'),
    jsonb_build_object(
      'plan_id', v_plan.id,
      'user_id', v_plan.user_id,
      'row_code', v_target.row_code,
      'col_code', v_target.col_code,
      'level', v_target.target_level
    )
  );

  return v_entry_id;
end;
$$;

CREATE OR REPLACE VIEW qual_course_enrollments WITH (security_invoker=true) AS
 SELECT sce.id,
    sce.user_id,
    private.user_display_name(sce.user_id) AS staff_name,
    sce.course_code,
    tc.title AS course_title,
    sce.plan_id,
    sce.module_code,
    sce.remedial_case_id,
    sce.enrollment_reason,
    sce.affected_row_codes,
    sce.due_date,
    sce.grace_until,
    sce.status,
    sce.completed_record_id,
    sce.completed_at,
    private.user_display_name(sce.enrolled_by) AS enrolled_by_name,
    sce.created_at
   FROM qual.staff_course_enrollment sce
     JOIN qual.training_course tc ON tc.code = sce.course_code
  ORDER BY sce.due_date, sce.created_at DESC;

CREATE OR REPLACE VIEW qual_remedial_cases WITH (security_invoker=true) AS
 SELECT id,
    user_id,
    private.user_display_name(user_id) AS staff_name,
    source_type,
    job_id,
    affected_row_codes,
    suspend_immediately,
    status,
    opened_by,
    private.user_display_name(opened_by) AS opened_by_name,
    opened_by_role,
    reason,
    probation_monitoring_months,
    closed_at,
    closure_notes,
    created_at,
    ( SELECT count(*)::integer AS count
           FROM qual.remedial_requirement rr
          WHERE rr.case_id = rc.id) AS total_requirements,
    ( SELECT count(*)::integer AS count
           FROM qual.remedial_requirement rr
          WHERE rr.case_id = rc.id AND rr.status = 'completed'::text) AS completed_requirements
   FROM qual.remedial_case rc
  ORDER BY created_at DESC;

CREATE OR REPLACE VIEW qual_training_modules WITH (security_invoker=true) AS
 SELECT code,
    module_type,
    title,
    description,
    ro_code_ref,
    is_general,
    min_exam_score,
    min_practical_count,
    active,
    COALESCE(( SELECT array_agg(mc.course_code ORDER BY mc.course_code) AS array_agg
           FROM qual.module_course_map mc
          WHERE mc.module_code = m.code), '{}'::text[]) AS course_codes,
    COALESCE(( SELECT array_agg(mr.row_code ORDER BY mr.row_code) AS array_agg
           FROM qual.matrix_row_module_map mr
          WHERE mr.module_code = m.code), '{}'::text[]) AS matrix_row_codes
   FROM qual.training_module m
  ORDER BY module_type DESC, is_general DESC, code;

CREATE OR REPLACE VIEW qual_training_plans WITH (security_invoker=true) AS
 SELECT id,
    user_id,
    private.user_display_name(user_id) AS staff_name,
    title,
    plan_kind,
    status,
    target_completion_date,
    assigned_tutor_id,
        CASE
            WHEN assigned_tutor_id IS NOT NULL THEN private.user_display_name(assigned_tutor_id)
            ELSE NULL::text
        END AS assigned_tutor_name,
    private.user_display_name(prepared_by) AS prepared_by_name,
    approved_at,
    completed_at,
    notes,
    created_at,
    ( SELECT count(*)::integer AS count
           FROM qual.training_plan_target t
          WHERE t.plan_id = tp.id) AS target_count,
    ( SELECT count(*)::integer AS count
           FROM qual.training_plan_target t
          WHERE t.plan_id = tp.id AND t.status = 'granted'::text) AS granted_count,
    ( SELECT count(*)::integer AS count
           FROM qual.staff_module_enrollment e
          WHERE e.plan_id = tp.id) AS module_count,
    ( SELECT count(*)::integer AS count
           FROM qual.staff_module_enrollment e
          WHERE e.plan_id = tp.id AND (e.status = ANY (ARRAY['examined_passed'::text, 'tutor_confirmed'::text, 'exempted_prior_ro'::text]))) AS completed_module_count
   FROM qual.training_plan tp
  ORDER BY created_at DESC;

REVOKE EXECUTE ON FUNCTION course_enrollment_batch_assign(p_course_code text, p_enrollment_reason text, p_affected_row_codes text[], p_due_date date, p_user_ids uuid[]) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION qual_compliance_sweep() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION remedial_case_open(p_user_id uuid, p_source_type text, p_job_id uuid, p_affected_row_codes text[], p_suspend_immediately boolean, p_reason text, p_requirements jsonb, p_probation_months integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION remedial_case_reinstate(p_case_id uuid, p_closure_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION remedial_requirement_complete(p_requirement_id uuid, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_module_upsert(p_code text, p_module_type text, p_title text, p_description text, p_ro_code_ref text, p_is_general boolean, p_min_exam_score numeric, p_min_practical_count integer, p_course_codes text[], p_matrix_row_codes text[], p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_plan_create(p_user_id uuid, p_title text, p_plan_kind text, p_targets jsonb, p_target_completion_date date, p_assigned_tutor_id uuid, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_plan_get(p_plan_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_plan_grant_target(p_target_id uuid, p_reason text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION activity_monitoring_record_create(
    p_monitored_user_id uuid,
    p_monitoring_date date,
    p_monitoring_kind text,
    p_outcome text,
    p_next_monitoring_due date,
    p_findings_summary text,
    p_job_id uuid DEFAULT NULL,
    p_qualification_code text DEFAULT NULL,
    p_corrective_action text DEFAULT NULL,
    p_report_document_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_id uuid;
  v_unit uuid;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_manager', 'int_hr', 'int_training', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_uid = p_monitored_user_id then
    raise exception 'cannot_monitor_self' using errcode = '42501';
  end if;

  if not exists (select 1 from iam.app_user where id = p_monitored_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  if p_findings_summary is null or length(trim(p_findings_summary)) < 5 then
    raise exception 'findings_summary_required' using errcode = '22023';
  end if;

  if p_next_monitoring_due < p_monitoring_date then
    raise exception 'invalid_next_monitoring_due' using errcode = '22023';
  end if;

  select sp.unit_id into v_unit
    from iam.staff_position sp
   where sp.user_id = p_monitored_user_id and sp.valid @> now()
   limit 1;

  perform private.set_change_context(trim(p_findings_summary));

  insert into qual.activity_monitoring_record (
    monitored_user_id, monitor_user_id, job_id, qualification_code,
    monitoring_date, monitoring_kind, outcome, next_monitoring_due,
    findings_summary, corrective_action, report_document_id
  ) values (
    p_monitored_user_id,
    v_uid,
    p_job_id,
    nullif(trim(coalesce(p_qualification_code, '')), ''),
    p_monitoring_date,
    coalesce(p_monitoring_kind, 'field_survey'),
    p_outcome,
    p_next_monitoring_due,
    trim(p_findings_summary),
    nullif(trim(coalesce(p_corrective_action, '')), ''),
    p_report_document_id
  ) returning id into v_id;

  perform private.emit_event(
    'qual.monitoring.recorded', 'success', 'activity_monitoring_record', v_id, v_unit,
    trim(p_findings_summary),
    jsonb_build_object(
      'monitored_user_id', p_monitored_user_id,
      'outcome', p_outcome,
      'next_monitoring_due', p_next_monitoring_due,
      'job_id', p_job_id
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_authorization_grant(
    p_user_id uuid,
    p_flag_code text,
    p_scope_codes text[] DEFAULT '{}',
    p_valid_from timestamptz DEFAULT now(),
    p_valid_until timestamptz DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_flag text := upper(trim(coalesce(p_flag_code, '')));
  v_valid_from timestamptz := coalesce(p_valid_from, now());
  v_target_unit uuid;
  v_id uuid;
begin
  if v_role not in ('int_hr', 'int_compliance', 'int_training') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.grant');

  if p_user_id = private.uid() then
    raise exception 'cannot_grant_self' using errcode = '42501';
  end if;

  if v_flag !~ '^[A-Z]{2,3}$' then
    raise exception 'invalid_flag_code' using errcode = '22023';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if p_valid_until is not null and p_valid_until <= v_valid_from then
    raise exception 'invalid_valid_range' using errcode = '22023';
  end if;

  if not exists (select 1 from iam.app_user where id = p_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = p_user_id and sp.valid @> now()
   limit 1;
  perform private.assert_in_scope(v_target_unit);

  perform private.set_change_context(trim(p_reason));

  insert into qual.flag_authorization (
    user_id, flag_code, scope_codes, status, valid, granted_by, grant_reason
  ) values (
    p_user_id,
    v_flag,
    coalesce(p_scope_codes, '{}'::text[]),
    'active',
    tstzrange(v_valid_from, p_valid_until),
    private.uid(),
    trim(p_reason)
  ) returning id into v_id;

  perform private.emit_event(
    'qual.flag.granted', 'success', 'flag_authorization', v_id, v_target_unit, trim(p_reason),
    jsonb_build_object('user_id', p_user_id, 'flag_code', v_flag, 'scope_codes', coalesce(p_scope_codes, '{}'::text[]))
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_authorization_revoke(
    p_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_row qual.flag_authorization;
  v_target_unit uuid;
begin
  if v_role not in ('int_hr', 'int_compliance', 'int_training') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.revoke');

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_row from qual.flag_authorization where id = p_id for update;
  if not found then
    raise exception 'flag_authorization_not_found' using errcode = 'P0002';
  end if;

  if v_row.user_id = private.uid() then
    raise exception 'cannot_revoke_self' using errcode = '42501';
  end if;

  if v_row.revoked_at is not null then
    raise exception 'flag_authorization_already_revoked' using errcode = '22023';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_row.user_id and sp.valid @> now()
   limit 1;
  perform private.assert_in_scope(v_target_unit);

  perform private.set_change_context(trim(p_reason));

  update qual.flag_authorization
     set status = 'revoked',
         revoked_at = now(),
         revoked_by = private.uid(),
         revoke_reason = trim(p_reason)
   where id = p_id;

  perform private.emit_event(
    'qual.flag.revoked', 'success', 'flag_authorization', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object('user_id', v_row.user_id, 'flag_code', v_row.flag_code)
  );
end;
$$;

DROP FUNCTION IF EXISTS job_assignable_staff(uuid);

CREATE OR REPLACE FUNCTION job_assignable_staff(
    p_job_id uuid
)
RETURNS TABLE(id uuid, display_name text, unit_id uuid, unit_code text, unit_name text, job_title_code text, job_title_label text, job_family text, grade integer, scope_tier text, can_lead boolean, can_review boolean, has_countersign_qual boolean, has_release_qual boolean, qualifications text[], monitoring_status text, next_monitoring_due date, flag_codes text[], matrix_match_status text, matrix_matched_cells text[], matrix_missing_cells text[], has_suspended_matrix boolean)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_role text := private.active_role();
  v_target_unit uuid;
  v_parent_unit uuid;
  v_req_created_by uuid;
begin
  if v_role not in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor', 'int_sysadmin') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_job from survey.job j where j.id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  v_target_unit := coalesce(v_job.handling_unit_id, v_job.office_unit_id);
  if v_role <> 'int_sysadmin' then
    if not (
      v_job.office_unit_id = any (private.my_handling_offices())
      or (v_job.handling_unit_id is not null and v_job.handling_unit_id = any (private.my_handling_offices()))
    ) then
      perform private.assert_in_scope(v_target_unit);
    end if;
  end if;

  select u.parent_id into v_parent_unit from core.org_unit u where u.id = v_target_unit;

  if v_job.survey_request_id is not null then
    select sr.created_by into v_req_created_by
      from survey.survey_request sr
      join iam.app_user u on u.id = sr.created_by and u.kind = 'internal'
     where sr.id = v_job.survey_request_id;
  elsif v_job.job_type = 'manual_support' then
    v_req_created_by := v_job.created_by;
  end if;

  return query
  with active_pos as (
    select distinct on (sp.user_id)
      sp.user_id,
      sp.unit_id,
      ou.code as unit_code,
      ou.name as unit_name,
      ou.parent_id as unit_parent_id,
      sp.job_title_code,
      jt.label_en as job_title_label,
      sp.job_family,
      jt.grade
    from iam.staff_position sp
    join iam.job_title jt on jt.code = sp.job_title_code
    join core.org_unit ou on ou.id = sp.unit_id
    where sp.valid @> now()
    order by sp.user_id, jt.grade desc, sp.unit_id
  ),
  active_roles as (
    select
      ra.user_id,
      coalesce(bool_or(ra.db_role = 'int_surveyor'), false) as has_surveyor_role,
      coalesce(bool_or(ra.db_role = 'int_auditor'), false) as has_auditor_role,
      coalesce(bool_or(ra.db_role in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor')), false) as has_ops_role
    from iam.role_assignment ra
    where ra.valid @> now()
      and ra.revoked_at is null
    group by ra.user_id
  ),
  active_quals as (
    select
      sq.user_id,
      array_agg(distinct sq.qualification_code order by sq.qualification_code) as qual_codes,
      coalesce(bool_or(qa.action_code = 'survey.report.release'), false) as has_survey_release,
      coalesce(bool_or(qa.action_code = 'survey.report.countersign'), false) as has_survey_countersign,
      coalesce(bool_or(qa.action_code = 'audit_trail.report.release'), false) as has_audit_release,
      coalesce(bool_or(qa.action_code = 'plan.drawing.approve'), false) as has_plan_approve
    from qual.staff_qualification sq
    left join qual.qualification_action qa on qa.qualification_code = sq.qualification_code
    where sq.revoked_at is null
      and sq.status = 'active'
      and sq.valid @> now()
    group by sq.user_id
  ),
  active_flags as (
    select
      u_flags.user_id,
      array_agg(distinct u_flags.flag_code order by u_flags.flag_code) as flag_codes
    from (
      select fa.user_id, fa.flag_code
        from qual.flag_authorization fa
       where fa.status = 'active' and fa.revoked_at is null and fa.valid @> now()
      union all
      select sq.user_id, unnest(sq.flag_codes) as flag_code
        from qual.staff_qualification sq
       where sq.status = 'active' and sq.revoked_at is null and sq.valid @> now()
    ) u_flags
    group by u_flags.user_id
  ),
  latest_monitoring as (
    select distinct on (mr.monitored_user_id)
      mr.monitored_user_id as user_id,
      mr.outcome,
      mr.next_monitoring_due,
      case
        when mr.outcome = 'unsatisfactory' then 'unsatisfactory'
        when mr.next_monitoring_due < current_date then 'overdue'
        when mr.next_monitoring_due <= current_date + 60 then 'due_soon'
        else 'current'
      end as monitoring_status
    from qual.activity_monitoring_record mr
    order by mr.monitored_user_id, mr.monitoring_date desc, mr.created_at desc
  ),
  job_catalog_items as (
    select distinct
      cat.code as catalog_code,
      cat.certificate_type_code,
      cat.survey_audit_type_code,
      cat.is_statutory
    from (
      select sl.survey_catalog_id
        from survey.survey_line sl
       where sl.job_id = v_job.id and sl.survey_catalog_id is not null
      union
      select sri.survey_catalog_id
        from survey.survey_request_item sri
       where v_job.survey_request_id is not null
         and sri.survey_request_id = v_job.survey_request_id
         and sri.survey_catalog_id is not null
      union
      select sa.survey_catalog_id
        from survey.survey_request_item sri
        join fleet.survey_audit sa on sa.id = sri.survey_audit_id
       where v_job.survey_request_id is not null
         and sri.survey_request_id = v_job.survey_request_id
         and sa.survey_catalog_id is not null
    ) ids
    join core.survey_audit_catalog cat on cat.id = ids.survey_catalog_id
  ),
  job_ship as (
    select s.type_iacs, s.type_mms
      from fleet.ship s
     where s.id = v_job.ship_id
  ),
  job_required_cells as (
    -- Statutory cells from job survey lines / request items
    select distinct
      r.code as row_code,
      c.code as col_code,
      (r.code || ':' || c.code) as cell_key
    from job_catalog_items jci
    join qual.matrix_row r
      on r.section = 'statutory'
     and r.active
     and r.certificate_type_code = jci.certificate_type_code
    join qual.matrix_column c
      on c.section = 'statutory'
     and jci.survey_audit_type_code = any (c.survey_audit_type_codes)
    join qual.matrix_cell_rule cr
      on cr.row_code = r.code and cr.col_code = c.code and cr.is_applicable
    union
    -- Class Specific Modules from job survey lines / request items
    select distinct
      r.code as row_code,
      'MODULE'::text as col_code,
      (r.code || ':MODULE') as cell_key
    from job_catalog_items jci
    join qual.matrix_row r
      on r.section = 'class_module'
     and r.active
     and (
       jci.catalog_code = any (r.survey_catalog_codes)
       or (r.certificate_type_code is not null and r.certificate_type_code = jci.certificate_type_code)
     )
    union
    -- Class Fleet In Service cells from ship type + CL survey lines
    select distinct
      r.code as row_code,
      c.code as col_code,
      (r.code || ':' || c.code) as cell_key
    from job_ship js
    join qual.matrix_row r
      on r.section = 'class'
     and r.active
     and (js.type_mms = any (r.vessel_type_mms_codes) or js.type_iacs = any (r.vessel_type_iacs_codes))
    join job_catalog_items jci
      on jci.certificate_type_code = 'CL'
     and jci.survey_audit_type_code in ('A', 'In', 'R')
    join qual.matrix_column c
      on c.section = 'class'
     and jci.survey_audit_type_code = any (c.survey_audit_type_codes)
    union
    -- Newbuilding jobs require New Building Hull/Machinery for the ship's vessel group
    select distinct
      r.code as row_code,
      c.code as col_code,
      (r.code || ':' || c.code) as cell_key
    from job_ship js
    join qual.matrix_row r
      on v_job.job_type = 'newbuilding'
     and r.section = 'class'
     and r.active
     and (js.type_mms = any (r.vessel_type_mms_codes) or js.type_iacs = any (r.vessel_type_iacs_codes))
    join qual.matrix_column c
      on c.section = 'class'
     and c.code in ('NB_HULL', 'NB_MACHINERY')
  ),
  req_summary as (
    select
      count(*)::int as req_count,
      coalesce(array_agg(distinct cell_key order by cell_key), '{}'::text[]) as req_cells
    from job_required_cells
  ),
  staff_matrix_eval as (
    select
      e.user_id,
      coalesce(array_agg(distinct jrc.cell_key order by jrc.cell_key), '{}'::text[]) as matched_cells
    from job_required_cells jrc
    join qual.staff_matrix_entry e
      on e.row_code = jrc.row_code
     and e.col_code = jrc.col_code
     and e.status = 'active'
     and e.revoked_at is null
     and e.valid @> now()
     and e.level in ('Q', 'L')
    group by e.user_id
  ),
  evaluated as (
    select
      u.id,
      u.display_name,
      ap.unit_id,
      ap.unit_code,
      ap.unit_name,
      ap.job_title_code,
      ap.job_title_label,
      ap.job_family,
      ap.grade,
      case
        when ap.unit_id = v_target_unit then 'station'
        when v_parent_unit is not null and (ap.unit_parent_id = v_parent_unit or ap.unit_id = v_parent_unit) then 'region'
        else 'other'
      end as scope_tier,
      case
        when v_job.job_type in ('survey', 'newbuilding', 'audit', 'pac')
             and coalesce(lm.monitoring_status, 'none') in ('overdue', 'unsatisfactory') then false
        when v_job.job_type in ('survey', 'newbuilding') then
          (coalesce(ap.job_family, '') = 'survey' or coalesce(ar.has_surveyor_role, false))
          and (
            coalesce(ap.grade, 2) <= 1
            or coalesce(aq.has_survey_release, false)
            or coalesce(aq.has_survey_countersign, false)
          )
        when v_job.job_type = 'audit' then
          (coalesce(ap.job_family, '') = 'audit' or coalesce(ar.has_auditor_role, false))
          and coalesce(aq.has_audit_release, false)
        when v_job.job_type = 'pac' then
          (coalesce(ap.job_family, '') in ('plan', 'mts', 'survey') or coalesce(ar.has_surveyor_role, false))
          and (coalesce(ap.grade, 2) <= 1 or coalesce(aq.has_plan_approve, false))
        when v_job.job_type = 'mc_testing' then
          (coalesce(ap.job_family, '') in ('survey', 'mts', 'plan') or coalesce(ar.has_surveyor_role, false))
        when v_job.job_type = 'manual_support' then
          (coalesce(ap.job_family, '') in ('office_admin', 'survey', 'audit', 'management', 'mts', 'plan') or coalesce(ar.has_ops_role, false))
        else false
      end as can_lead,
      case
        when v_req_created_by is not null and u.id = v_req_created_by then false
        when v_job.job_type in ('survey', 'newbuilding') then
          (coalesce(ap.job_family, '') = 'survey' or coalesce(ar.has_surveyor_role, false))
          and (coalesce(aq.has_survey_countersign, false) or coalesce(aq.has_survey_release, false))
        when v_job.job_type = 'audit' then
          (coalesce(ap.job_family, '') = 'audit' or coalesce(ar.has_auditor_role, false))
          and coalesce(aq.has_audit_release, false)
        when v_job.job_type = 'pac' then
          (coalesce(ap.job_family, '') in ('plan', 'mts', 'survey') or coalesce(ar.has_surveyor_role, false))
          and coalesce(aq.has_plan_approve, false)
        when v_job.job_type = 'mc_testing' then
          (coalesce(ap.job_family, '') in ('survey', 'mts', 'plan') or coalesce(ar.has_surveyor_role, false))
        when v_job.job_type = 'manual_support' then
          (coalesce(ap.job_family, '') in ('office_admin', 'survey', 'audit', 'management', 'mts', 'plan') or coalesce(ar.has_ops_role, false))
        else false
      end as can_review,
      coalesce(aq.has_survey_countersign, false) as has_countersign_qual,
      case
        when v_job.job_type = 'audit' then coalesce(aq.has_audit_release, false)
        when v_job.job_type = 'pac' then coalesce(aq.has_plan_approve, false)
        else coalesce(aq.has_survey_release, false)
      end as has_release_qual,
      coalesce(aq.qual_codes, '{}'::text[]) as qualifications,
      coalesce(lm.monitoring_status, 'none') as monitoring_status,
      lm.next_monitoring_due,
      coalesce(af.flag_codes, '{}'::text[]) as flag_codes,
      case
        when rs.req_count = 0 then 'not_applicable'
        when coalesce(cardinality(sme.matched_cells), 0) = rs.req_count then 'matched'
        when coalesce(cardinality(sme.matched_cells), 0) > 0 then 'partial'
        else 'missing'
      end as matrix_match_status,
      coalesce(sme.matched_cells, '{}'::text[]) as matrix_matched_cells,
      coalesce((
        select array_agg(rc order by rc)
          from unnest(rs.req_cells) as rc
         where not (rc = any (coalesce(sme.matched_cells, '{}'::text[])))
      ), '{}'::text[]) as matrix_missing_cells,
      exists (
        select 1
          from qual.staff_matrix_entry smes
         where smes.user_id = u.id
           and smes.status = 'suspended'
           and smes.revoked_at is null
      ) as has_suspended_matrix
    from iam.app_user u
    cross join req_summary rs
    left join active_pos ap on ap.user_id = u.id
    left join active_roles ar on ar.user_id = u.id
    left join active_quals aq on aq.user_id = u.id
    left join active_flags af on af.user_id = u.id
    left join latest_monitoring lm on lm.user_id = u.id
    left join staff_matrix_eval sme on sme.user_id = u.id
    where u.kind = 'internal'
      and u.status = 'active'
  )
  select
    e.id,
    e.display_name,
    e.unit_id,
    e.unit_code,
    e.unit_name,
    e.job_title_code,
    e.job_title_label,
    e.job_family,
    e.grade,
    e.scope_tier,
    e.can_lead,
    e.can_review,
    e.has_countersign_qual,
    e.has_release_qual,
    e.qualifications,
    e.monitoring_status,
    e.next_monitoring_due,
    e.flag_codes,
    e.matrix_match_status,
    e.matrix_matched_cells,
    e.matrix_missing_cells,
    e.has_suspended_matrix
  from evaluated e
  where e.can_lead or e.can_review
  order by
    case e.scope_tier when 'station' then 1 when 'region' then 2 else 3 end asc,
    coalesce(e.grade, -1) desc,
    e.display_name asc;
end;
$$;

CREATE OR REPLACE FUNCTION practical_training_log_record(
    p_job_id uuid,
    p_qualification_code text,
    p_trainee_user_id uuid,
    p_mentor_user_id uuid,
    p_activity_date date,
    p_role_performed text DEFAULT 'assisted',
    p_competency_rating text DEFAULT 'satisfactory',
    p_remarks text DEFAULT NULL,
    p_survey_line_id uuid DEFAULT NULL,
    p_sign_off boolean DEFAULT false
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_job survey.job;
  v_vessel_type text;
  v_id uuid;
  v_sign boolean := coalesce(p_sign_off, false);
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_hr', 'int_training', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if not exists (select 1 from qual.qualification where code = p_qualification_code) then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if p_trainee_user_id = p_mentor_user_id then
    raise exception 'cannot_mentor_self' using errcode = '42501';
  end if;

  if not exists (select 1 from iam.app_user where id = p_trainee_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'trainee_not_found' using errcode = 'P0002';
  end if;

  if not exists (select 1 from iam.app_user where id = p_mentor_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'mentor_not_found' using errcode = 'P0002';
  end if;

  if v_sign then
    if v_uid = p_trainee_user_id then
      raise exception 'cannot_sign_off_own_training' using errcode = '42501';
    end if;
    if v_uid <> p_mentor_user_id and v_role not in ('int_manager', 'int_hr', 'int_training', 'int_compliance') then
      raise exception 'only_mentor_or_manager_can_sign_off' using errcode = '42501';
    end if;
  end if;

  if v_job.ship_id is not null then
    select s.type_iacs into v_vessel_type from fleet.ship s where s.id = v_job.ship_id;
  end if;

  perform private.set_change_context('Practical training activity logged');

  insert into qual.practical_training_log (
    job_id, survey_line_id, qualification_code, trainee_user_id, mentor_user_id,
    activity_date, vessel_type_code, role_performed, competency_rating, remarks,
    signed_off_at, signed_off_by
  ) values (
    p_job_id,
    p_survey_line_id,
    p_qualification_code,
    p_trainee_user_id,
    p_mentor_user_id,
    coalesce(p_activity_date, current_date),
    v_vessel_type,
    coalesce(p_role_performed, 'assisted'),
    coalesce(p_competency_rating, 'satisfactory'),
    nullif(trim(coalesce(p_remarks, '')), ''),
    case when v_sign then now() else null end,
    case when v_sign then v_uid else null end
  ) returning id into v_id;

  perform private.emit_event(
    case when v_sign then 'qual.practical.signed_off' else 'qual.practical.logged' end,
    'success',
    'practical_training_log',
    v_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id),
    coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training logged'),
    jsonb_build_object(
      'job_id', p_job_id,
      'trainee_user_id', p_trainee_user_id,
      'mentor_user_id', p_mentor_user_id,
      'qualification_code', p_qualification_code,
      'signed_off', v_sign
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION practical_training_log_sign_off(
    p_id uuid,
    p_competency_rating text DEFAULT 'satisfactory',
    p_remarks text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_row qual.practical_training_log;
  v_unit uuid;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_manager', 'int_hr', 'int_training', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select * into v_row from qual.practical_training_log where id = p_id for update;
  if not found then
    raise exception 'practical_training_log_not_found' using errcode = 'P0002';
  end if;

  if v_row.signed_off_at is not null then
    raise exception 'practical_training_already_signed' using errcode = '22023';
  end if;

  if v_uid = v_row.trainee_user_id then
    raise exception 'cannot_sign_off_own_training' using errcode = '42501';
  end if;

  if v_uid <> v_row.mentor_user_id and v_role not in ('int_manager', 'int_hr', 'int_training', 'int_compliance') then
    raise exception 'only_mentor_or_manager_can_sign_off' using errcode = '42501';
  end if;

  select coalesce(j.handling_unit_id, j.office_unit_id) into v_unit from survey.job j where j.id = v_row.job_id;

  perform private.set_change_context(coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training signed off'));

  update qual.practical_training_log
     set competency_rating = coalesce(p_competency_rating, v_row.competency_rating),
         remarks = coalesce(nullif(trim(coalesce(p_remarks, '')), ''), v_row.remarks),
         signed_off_at = now(),
         signed_off_by = v_uid
   where id = p_id;

  perform private.emit_event(
    'qual.practical.signed_off', 'success', 'practical_training_log', p_id, v_unit,
    coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training signed off'),
    jsonb_build_object('trainee_user_id', v_row.trainee_user_id, 'qualification_code', v_row.qualification_code)
  );
end;
$$;

CREATE OR REPLACE FUNCTION qual_expiry_reminder_enqueue(
    p_within_days integer DEFAULT 60
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_days integer := greatest(1, least(coalesce(p_within_days, 60), 365));
  v_expiring_quals jsonb;
  v_expiring_flags jsonb;
  v_expiring_matrix jsonb;
  v_due_monitoring jsonb;
  v_count integer := 0;
  v_outbox_id uuid := null;
  v_recipients text[];
begin
  if v_role not in ('int_hr', 'int_compliance', 'int_training') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', sq.user_id,
    'user_name', private.user_display_name(sq.user_id),
    'qualification_code', sq.qualification_code,
    'valid_until', upper(sq.valid)
  ) order by upper(sq.valid)), '[]'::jsonb)
  into v_expiring_quals
  from qual.staff_qualification sq
  where sq.status = 'active'
    and sq.revoked_at is null
    and upper(sq.valid) is not null
    and upper(sq.valid) <= now() + make_interval(days => v_days);

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', fa.user_id,
    'user_name', private.user_display_name(fa.user_id),
    'flag_code', fa.flag_code,
    'valid_until', upper(fa.valid)
  ) order by upper(fa.valid)), '[]'::jsonb)
  into v_expiring_flags
  from qual.flag_authorization fa
  where fa.status = 'active'
    and fa.revoked_at is null
    and upper(fa.valid) is not null
    and upper(fa.valid) <= now() + make_interval(days => v_days);

  with latest_mon as (
    select distinct on (mr.monitored_user_id)
      mr.monitored_user_id,
      mr.outcome,
      mr.next_monitoring_due
    from qual.activity_monitoring_record mr
    order by mr.monitored_user_id, mr.monitoring_date desc, mr.created_at desc
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', lm.monitored_user_id,
    'user_name', private.user_display_name(lm.monitored_user_id),
    'outcome', lm.outcome,
    'next_monitoring_due', lm.next_monitoring_due
  ) order by lm.next_monitoring_due), '[]'::jsonb)
  into v_due_monitoring
  from latest_mon lm
  where lm.outcome = 'unsatisfactory'
     or lm.next_monitoring_due <= current_date + v_days;

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', e.user_id,
    'user_name', private.user_display_name(e.user_id),
    'row_code', e.row_code,
    'col_code', e.col_code,
    'level', e.level,
    'valid_until', upper(e.valid)
  ) order by upper(e.valid)), '[]'::jsonb)
  into v_expiring_matrix
  from qual.staff_matrix_entry e
  where e.status = 'active'
    and e.revoked_at is null
    and upper(e.valid) is not null
    and not upper_inf(e.valid)
    and upper(e.valid) <= now() + make_interval(days => v_days);

  v_count := jsonb_array_length(v_expiring_quals)
           + jsonb_array_length(v_expiring_flags)
           + jsonb_array_length(v_expiring_matrix)
           + jsonb_array_length(v_due_monitoring);

  if v_count > 0 then
    select coalesce(array_agg(distinct u.email order by u.email), '{}'::text[])
      into v_recipients
      from iam.role_assignment ra
      join iam.app_user u on u.id = ra.user_id
     where ra.db_role in ('int_hr', 'int_compliance', 'int_training')
       and ra.revoked_at is null
       and ra.valid @> now()
       and u.status = 'active'
       and u.email is not null;

    insert into core.outbox (kind, payload, enqueued_by)
    values (
      'qual_expiry_reminder',
      jsonb_build_object(
        'within_days', v_days,
        'recipients', to_jsonb(v_recipients),
        'expiring_qualifications', v_expiring_quals,
        'expiring_flags', v_expiring_flags,
        'expiring_matrix_entries', v_expiring_matrix,
        'due_monitoring', v_due_monitoring,
        'total_items', v_count
      ),
      private.uid()
    ) returning id into v_outbox_id;

    perform private.emit_event(
      'qual.expiry_reminder.enqueued', 'success', 'outbox', v_outbox_id, null,
      format('Enqueued qualification & monitoring reminder (%s items within %s days)', v_count, v_days),
      jsonb_build_object('total_items', v_count, 'within_days', v_days)
    );
  end if;

  return jsonb_build_object(
    'enqueued', (v_outbox_id is not null),
    'outbox_id', v_outbox_id,
    'within_days', v_days,
    'total_items', v_count,
    'expiring_qualifications_count', jsonb_array_length(v_expiring_quals),
    'expiring_flags_count', jsonb_array_length(v_expiring_flags),
    'expiring_matrix_count', jsonb_array_length(v_expiring_matrix),
    'due_monitoring_count', jsonb_array_length(v_due_monitoring)
  );
end;
$$;

CREATE OR REPLACE FUNCTION qual_matrix_row_upsert(
    p_code text,
    p_section text,
    p_label text,
    p_description text DEFAULT NULL,
    p_sort_order integer DEFAULT 100,
    p_vessel_type_iacs_codes text[] DEFAULT '{}',
    p_vessel_type_mms_codes text[] DEFAULT '{}',
    p_certificate_type_code text DEFAULT NULL,
    p_survey_catalog_codes text[] DEFAULT '{}',
    p_reverification_months integer DEFAULT NULL,
    p_active boolean DEFAULT true,
    p_reason text DEFAULT 'Matrix row updated'
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_code text := upper(trim(coalesce(p_code, '')));
begin
  if v_role not in ('int_training', 'int_compliance', 'int_sysadmin') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_code = '' or p_label is null or length(trim(p_label)) < 1 then
    raise exception 'invalid_matrix_row' using errcode = '22023';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  insert into qual.matrix_row (
    code, section, label, description, sort_order,
    vessel_type_iacs_codes, vessel_type_mms_codes,
    certificate_type_code, survey_catalog_codes,
    reverification_months, active
  ) values (
    v_code, p_section, trim(p_label), nullif(trim(coalesce(p_description, '')), ''),
    coalesce(p_sort_order, 100),
    coalesce(p_vessel_type_iacs_codes, '{}'),
    coalesce(p_vessel_type_mms_codes, '{}'),
    nullif(trim(coalesce(p_certificate_type_code, '')), ''),
    coalesce(p_survey_catalog_codes, '{}'),
    p_reverification_months,
    coalesce(p_active, true)
  )
  on conflict (code) do update set
    label = excluded.label,
    description = excluded.description,
    sort_order = excluded.sort_order,
    vessel_type_iacs_codes = excluded.vessel_type_iacs_codes,
    vessel_type_mms_codes = excluded.vessel_type_mms_codes,
    certificate_type_code = excluded.certificate_type_code,
    survey_catalog_codes = excluded.survey_catalog_codes,
    reverification_months = excluded.reverification_months,
    active = excluded.active;

  -- Ensure default applicable cell rules exist for all columns of this section
  insert into qual.matrix_cell_rule (row_code, section, col_code, is_applicable, min_practical_count)
  select v_code, c.section, c.code, true, 0
    from qual.matrix_column c
   where c.section = p_section
  on conflict (row_code, col_code) do nothing;

  perform private.emit_event(
    'qual.matrix_row.upserted', 'success', 'matrix_row', null, null,
    trim(p_reason),
    jsonb_build_object('code', v_code, 'section', p_section, 'label', trim(p_label))
  );

  return v_code;
end;
$$;

CREATE OR REPLACE FUNCTION staff_competency_dossier(
    p_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_staff jsonb;
  v_quals jsonb;
  v_flags jsonb;
  v_training jsonb;
  v_practical jsonb;
  v_monitoring jsonb;
  v_matrix jsonb;
begin
  if v_uid <> p_user_id
     and v_role not in ('int_hr', 'int_training', 'int_compliance', 'int_sysadmin')
     and not (v_role = 'int_manager' and p_user_id in (select private.my_reports())) then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'id', u.id,
    'display_name', u.display_name,
    'email', u.email,
    'status', u.status,
    'job_title', jt.label_en,
    'job_family', sp.job_family,
    'grade', jt.grade,
    'unit_code', ou.code,
    'unit_name', ou.name
  )
  into v_staff
  from iam.app_user u
  left join lateral (
    select sp1.job_title_code, sp1.job_family, sp1.unit_id
      from iam.staff_position sp1
     where sp1.user_id = u.id and sp1.valid @> now()
     order by lower(sp1.valid) desc
     limit 1
  ) sp on true
  left join iam.job_title jt on jt.code = sp.job_title_code
  left join core.org_unit ou on ou.id = sp.unit_id
  where u.id = p_user_id and u.kind = 'internal';

  if v_staff is null then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', sq.id,
    'qualification_code', sq.qualification_code,
    'qualification_name', q.name,
    'category', q.category,
    'status', sq.status,
    'valid_from', lower(sq.valid),
    'valid_until', upper(sq.valid),
    'vessel_type_codes', sq.vessel_type_codes,
    'flag_codes', sq.flag_codes,
    'granted_by_name', private.user_display_name(sq.granted_by),
    'grant_reason', sq.grant_reason,
    'is_currently_active', (sq.status = 'active' and sq.revoked_at is null and sq.valid @> now())
  ) order by sq.created_at desc), '[]'::jsonb)
  into v_quals
  from qual.staff_qualification sq
  join qual.qualification q on q.code = sq.qualification_code
  where sq.user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', fa.id,
    'flag_code', fa.flag_code,
    'scope_codes', fa.scope_codes,
    'status', fa.status,
    'valid_from', lower(fa.valid),
    'valid_until', upper(fa.valid),
    'granted_by_name', private.user_display_name(fa.granted_by),
    'grant_reason', fa.grant_reason,
    'is_currently_active', (fa.status = 'active' and fa.revoked_at is null and fa.valid @> now())
  ) order by fa.flag_code, fa.created_at desc), '[]'::jsonb)
  into v_flags
  from qual.flag_authorization fa
  where fa.user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', tr.id,
    'course_code', tc.code,
    'course_title', tc.title,
    'training_kind', tc.training_kind,
    'provider_name', tr.provider_name,
    'completed_on', tr.completed_on,
    'valid_until', tr.valid_until,
    'duration_hours', tr.duration_hours,
    'exam_score', tr.exam_score,
    'passed', tr.passed,
    'status', tr.status,
    'verified_by_name', case when tr.verified_by is not null then private.user_display_name(tr.verified_by) else null end,
    'verified_at', tr.verified_at
  ) order by tr.completed_on desc), '[]'::jsonb)
  into v_training
  from qual.staff_training_record tr
  join qual.training_course tc on tc.id = tr.course_id
  where tr.user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', ptl.id,
    'job_description', j.description,
    'qualification_code', ptl.qualification_code,
    'qualification_name', q.name,
    'activity_date', ptl.activity_date,
    'vessel_type_code', ptl.vessel_type_code,
    'role_performed', ptl.role_performed,
    'competency_rating', ptl.competency_rating,
    'mentor_name', private.user_display_name(ptl.mentor_user_id),
    'signed_off_at', ptl.signed_off_at,
    'signed_off_by_name', case when ptl.signed_off_by is not null then private.user_display_name(ptl.signed_off_by) else null end,
    'remarks', ptl.remarks
  ) order by ptl.activity_date desc), '[]'::jsonb)
  into v_practical
  from qual.practical_training_log ptl
  join qual.qualification q on q.code = ptl.qualification_code
  join survey.job j on j.id = ptl.job_id
  where ptl.trainee_user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', mr.id,
    'job_description', j.description,
    'qualification_code', mr.qualification_code,
    'monitoring_date', mr.monitoring_date,
    'monitoring_kind', mr.monitoring_kind,
    'outcome', mr.outcome,
    'next_monitoring_due', mr.next_monitoring_due,
    'monitor_name', private.user_display_name(mr.monitor_user_id),
    'findings_summary', mr.findings_summary,
    'corrective_action', mr.corrective_action
  ) order by mr.monitoring_date desc), '[]'::jsonb)
  into v_monitoring
  from qual.activity_monitoring_record mr
  left join survey.job j on j.id = mr.job_id
  where mr.monitored_user_id = p_user_id;

  v_matrix := jsonb_build_object(
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
        'code', r.code,
        'section', r.section,
        'label', r.label,
        'description', r.description,
        'sort_order', r.sort_order,
        'certificate_type_code', r.certificate_type_code,
        'reverification_months', r.reverification_months
      ) order by r.section, r.sort_order, r.code)
      from qual.matrix_row r
      where r.active
    ), '[]'::jsonb),
    'columns', coalesce((
      select jsonb_agg(jsonb_build_object(
        'section', c.section,
        'code', c.code,
        'group_label', c.group_label,
        'label', c.label,
        'sort_order', c.sort_order
      ) order by c.section, c.sort_order, c.code)
      from qual.matrix_column c
    ), '[]'::jsonb),
    'cellRules', coalesce((
      select jsonb_agg(jsonb_build_object(
        'row_code', cr.row_code,
        'section', cr.section,
        'col_code', cr.col_code,
        'is_applicable', cr.is_applicable,
        'min_practical_count', cr.min_practical_count,
        'note', cr.note
      ))
      from qual.matrix_cell_rule cr
    ), '[]'::jsonb),
    'entries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', e.id,
        'row_code', e.row_code,
        'col_code', e.col_code,
        'level', e.level,
        'status', e.status,
        'valid_from', lower(e.valid),
        'valid_until', upper(e.valid),
        'basis_type', e.basis_type,
        'evidence_note', e.evidence_note,
        'granted_by_name', private.user_display_name(e.granted_by),
        'grant_reason', e.grant_reason
      ) order by e.row_code, e.col_code)
      from qual.staff_matrix_entry e
      where e.user_id = p_user_id
        and e.status = 'active'
        and e.revoked_at is null
        and e.valid @> now()
    ), '[]'::jsonb)
  );

  return jsonb_build_object(
    'generated_at', now(),
    'staff', v_staff,
    'profile', coalesce((
      select jsonb_build_object(
        'is_exclusive', cp.is_exclusive,
        'academic_qualification', cp.academic_qualification,
        'prior_maritime_years', cp.prior_maritime_years,
        'prior_ro_name', cp.prior_ro_name,
        'entry_verified_at', cp.entry_verified_at,
        'is_authorized_trainer', cp.is_authorized_trainer,
        'is_authorized_tutor', cp.is_authorized_tutor,
        'is_authorized_monitor', cp.is_authorized_monitor,
        'monitoring_interval_months', cp.monitoring_interval_months,
        'grace_period_months', cp.grace_period_months
      )
      from qual.staff_competency_profile cp
      where cp.user_id = p_user_id
    ), jsonb_build_object(
      'is_exclusive', true,
      'monitoring_interval_months', 24,
      'grace_period_months', 3,
      'is_authorized_trainer', false,
      'is_authorized_tutor', false,
      'is_authorized_monitor', false
    )),
    'qualifications', v_quals,
    'flagAuthorizations', v_flags,
    'trainingRecords', v_training,
    'practicalLogs', v_practical,
    'monitoringRecords', v_monitoring,
    'matrix', v_matrix,
    'trainingPlans', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', tp.id,
        'title', tp.title,
        'plan_kind', tp.plan_kind,
        'status', tp.status,
        'target_completion_date', tp.target_completion_date,
        'assigned_tutor_name', case when tp.assigned_tutor_id is not null then private.user_display_name(tp.assigned_tutor_id) else null end,
        'completed_at', tp.completed_at
      ) order by tp.created_at desc)
      from qual.training_plan tp
      where tp.user_id = p_user_id
    ), '[]'::jsonb),
    'courseEnrollments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sce.id,
        'course_code', sce.course_code,
        'course_title', tc.title,
        'enrollment_reason', sce.enrollment_reason,
        'due_date', sce.due_date,
        'grace_until', sce.grace_until,
        'status', sce.status,
        'completed_at', sce.completed_at
      ) order by sce.due_date nulls last, sce.created_at desc)
      from qual.staff_course_enrollment sce
      join qual.training_course tc on tc.code = sce.course_code
      where sce.user_id = p_user_id
    ), '[]'::jsonb),
    'remedialCases', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', rc.id,
        'source_type', rc.source_type,
        'affected_row_codes', rc.affected_row_codes,
        'status', rc.status,
        'reason', rc.reason,
        'opened_by_role', rc.opened_by_role,
        'created_at', rc.created_at,
        'closed_at', rc.closed_at
      ) order by rc.created_at desc)
      from qual.remedial_case rc
      where rc.user_id = p_user_id
    ), '[]'::jsonb)
  );
end;
$$;

CREATE OR REPLACE FUNCTION staff_matrix_get(
    p_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_staff jsonb;
begin
  if v_uid <> p_user_id
     and v_role not in ('int_hr', 'int_training', 'int_compliance', 'int_sysadmin')
     and not (v_role = 'int_manager' and p_user_id in (select private.my_reports())) then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'id', u.id,
    'display_name', u.display_name,
    'email', u.email,
    'status', u.status
  )
  into v_staff
  from iam.app_user u
  where u.id = p_user_id and u.kind = 'internal';

  if v_staff is null then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  return jsonb_build_object(
    'staff', v_staff,
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
        'code', r.code,
        'section', r.section,
        'label', r.label,
        'description', r.description,
        'sort_order', r.sort_order,
        'vessel_type_iacs_codes', r.vessel_type_iacs_codes,
        'vessel_type_mms_codes', r.vessel_type_mms_codes,
        'certificate_type_code', r.certificate_type_code,
        'survey_catalog_codes', r.survey_catalog_codes,
        'reverification_months', r.reverification_months,
        'active', r.active
      ) order by r.section, r.sort_order, r.code)
      from qual.matrix_row r
      where r.active
    ), '[]'::jsonb),
    'columns', coalesce((
      select jsonb_agg(jsonb_build_object(
        'section', c.section,
        'code', c.code,
        'group_label', c.group_label,
        'label', c.label,
        'sort_order', c.sort_order
      ) order by c.section, c.sort_order, c.code)
      from qual.matrix_column c
    ), '[]'::jsonb),
    'cellRules', coalesce((
      select jsonb_agg(jsonb_build_object(
        'row_code', cr.row_code,
        'section', cr.section,
        'col_code', cr.col_code,
        'is_applicable', cr.is_applicable,
        'min_practical_count', cr.min_practical_count,
        'note', cr.note
      ))
      from qual.matrix_cell_rule cr
    ), '[]'::jsonb),
    'entries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', e.id,
        'row_code', e.row_code,
        'col_code', e.col_code,
        'level', e.level,
        'status', e.status,
        'valid_from', lower(e.valid),
        'valid_until', upper(e.valid),
        'basis_type', e.basis_type,
        'evidence_note', e.evidence_note,
        'granted_by_name', private.user_display_name(e.granted_by),
        'grant_reason', e.grant_reason
      ) order by e.row_code, e.col_code)
      from qual.staff_matrix_entry e
      where e.user_id = p_user_id
        and e.status = 'active'
        and e.revoked_at is null
        and e.valid @> now()
    ), '[]'::jsonb),
    'practicalCounts', coalesce((
      select jsonb_agg(jsonb_build_object(
        'row_code', pc.matrix_row_code,
        'col_code', pc.matrix_col_code,
        'signed_off_count', pc.signed_off_count
      ))
      from (
        select ptl.matrix_row_code, ptl.matrix_col_code, count(*)::int as signed_off_count
        from qual.practical_training_log ptl
        where ptl.trainee_user_id = p_user_id
          and ptl.matrix_row_code is not null
          and ptl.signed_off_at is not null
        group by ptl.matrix_row_code, ptl.matrix_col_code
      ) pc
    ), '[]'::jsonb)
  );
end;
$$;

CREATE OR REPLACE FUNCTION staff_matrix_save(
    p_user_id uuid,
    p_changes jsonb,
    p_reason text,
    p_basis_type text DEFAULT 'training_and_practical',
    p_evidence_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_item jsonb;
  v_row_code text;
  v_col_code text;
  v_level text;
  v_valid_until timestamptz;
  v_updated integer := 0;
  v_revoked integer := 0;
  v_changed_keys text[] := '{}'::text[];
begin
  if v_role not in ('int_hr', 'int_training', 'int_compliance', 'int_sysadmin') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_uid = p_user_id then
    raise exception 'four_eyes_violation: cannot modify own qualification matrix' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if p_basis_type not in ('training_and_practical', 'grandfathered', 'prior_ro_transfer', 'compliance_override') then
    raise exception 'invalid_basis_type' using errcode = '22023';
  end if;

  if p_changes is null or jsonb_typeof(p_changes) <> 'array' then
    raise exception 'changes_must_be_array' using errcode = '22023';
  end if;

  if not exists (select 1 from iam.app_user u where u.id = p_user_id and u.kind = 'internal') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  for v_item in select value from jsonb_array_elements(p_changes) loop
    v_row_code := upper(trim(coalesce(v_item ->> 'row_code', '')));
    v_col_code := upper(trim(coalesce(v_item ->> 'col_code', '')));
    v_level := nullif(upper(trim(coalesce(v_item ->> 'level', ''))), '');
    v_valid_until := case
      when nullif(trim(coalesce(v_item ->> 'valid_until', '')), '') is not null
        then (v_item ->> 'valid_until')::timestamptz
      else null
    end;

    if v_row_code = '' or v_col_code = '' then
      raise exception 'invalid_matrix_cell' using errcode = '22023';
    end if;

    if v_level is not null and v_level not in ('T', 'Q', 'L') then
      raise exception 'invalid_matrix_level: %', v_level using errcode = '22023';
    end if;

    -- Block reactivating a cell that is locked under an open corrective remedial case
    if v_level is not null and exists (
      select 1
        from qual.staff_matrix_entry sme
        join qual.remedial_case rc on rc.id = sme.remedial_case_id
       where sme.user_id = p_user_id
         and sme.row_code = v_row_code
         and sme.col_code = v_col_code
         and sme.status = 'suspended'
         and sme.revoked_at is null
         and rc.status <> 'closed'
    ) then
      raise exception 'remedial_hold_active: %:%', v_row_code, v_col_code using errcode = '22023';
    end if;

    -- Close any currently active entry for this cell
    update qual.staff_matrix_entry e
       set status = 'revoked',
           valid = tstzrange(lower(e.valid), now(), '[)'),
           revoked_at = now(),
           revoked_by = v_uid,
           revoke_reason = trim(p_reason)
     where e.user_id = p_user_id
       and e.row_code = v_row_code
       and e.col_code = v_col_code
       and e.revoked_at is null
       and e.valid @> now();

    if v_level is null then
      if found then
        v_revoked := v_revoked + 1;
        v_changed_keys := array_append(v_changed_keys, v_row_code || ':' || v_col_code || '=CLEAR');
      end if;
    else
      insert into qual.staff_matrix_entry (
        user_id, row_code, col_code, level, status, valid,
        basis_type, evidence_note, granted_by, grant_reason
      ) values (
        p_user_id, v_row_code, v_col_code, v_level, 'active',
        tstzrange(now(), v_valid_until, '[)'),
        p_basis_type, nullif(trim(coalesce(p_evidence_note, '')), ''),
        v_uid, trim(p_reason)
      );
      v_updated := v_updated + 1;
      v_changed_keys := array_append(v_changed_keys, v_row_code || ':' || v_col_code || '=' || v_level);
    end if;
  end loop;

  if v_updated > 0 or v_revoked > 0 then
    perform private.emit_event(
      'qual.matrix.updated', 'success', 'app_user', p_user_id, null,
      trim(p_reason),
      jsonb_build_object(
        'updated_count', v_updated,
        'revoked_count', v_revoked,
        'basis_type', p_basis_type,
        'cells', to_jsonb(v_changed_keys)
      )
    );
  end if;

  return jsonb_build_object(
    'updated_count', v_updated,
    'revoked_count', v_revoked
  );
end;
$$;

CREATE OR REPLACE FUNCTION staff_qualification_grant(
    p_user_id uuid,
    p_qualification_code text,
    p_valid_from timestamptz DEFAULT now(),
    p_valid_until timestamptz DEFAULT NULL,
    p_reason text DEFAULT NULL,
    p_vessel_type_codes text[] DEFAULT '{}',
    p_flag_codes text[] DEFAULT '{}',
    p_enforce_prerequisites boolean DEFAULT false,
    p_override_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_valid_from timestamptz := coalesce(p_valid_from, now());
  v_valid tstzrange;
  v_role text := private.caller_role();
  v_target_unit uuid;
  v_readiness jsonb;
  v_override_used boolean := false;
begin
  if v_role not in ('int_hr', 'int_compliance', 'int_training') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.grant');

  if p_user_id = private.uid() then
    raise exception 'cannot_grant_self' using errcode = '42501';
  end if;

  if not exists (select 1 from iam.app_user where id = p_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = p_user_id
     and sp.valid @> now()
   limit 1;
  perform private.assert_in_scope(v_target_unit);

  if not exists (select 1 from qual.qualification where code = p_qualification_code) then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if p_valid_until is not null and p_valid_until <= v_valid_from then
    raise exception 'invalid_valid_range' using errcode = '22023';
  end if;

  if coalesce(p_enforce_prerequisites, false) then
    v_readiness := api.staff_qualification_readiness(p_user_id, p_qualification_code);
    if not coalesce((v_readiness->>'ready')::boolean, false) then
      if p_override_reason is not null and length(trim(p_override_reason)) >= 5 then
        if v_role <> 'int_compliance' then
          raise exception 'override_requires_compliance' using errcode = '42501';
        end if;
        v_override_used := true;
      else
        raise exception 'prerequisites_not_met' using errcode = '42501';
      end if;
    end if;
  end if;

  perform private.set_change_context(trim(p_reason));

  v_valid := tstzrange(v_valid_from, p_valid_until);

  insert into qual.staff_qualification (
    user_id, qualification_code, status, valid, vessel_type_codes, flag_codes, granted_by, grant_reason
  ) values (
    p_user_id,
    p_qualification_code,
    'active',
    v_valid,
    coalesce(p_vessel_type_codes, '{}'::text[]),
    coalesce(p_flag_codes, '{}'::text[]),
    private.uid(),
    trim(p_reason)
  ) returning id into v_id;

  perform private.emit_event(
    'qual.qualification.granted', 'success', 'staff_qualification', v_id, v_target_unit, trim(p_reason),
    jsonb_build_object(
      'user_id', p_user_id,
      'qualification_code', p_qualification_code,
      'valid_from', v_valid_from,
      'valid_until', p_valid_until,
      'prerequisite_override', v_override_used,
      'override_reason', case when v_override_used then trim(p_override_reason) else null end
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION staff_qualification_readiness(
    p_user_id uuid,
    p_qualification_code text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_qual qual.qualification;
  v_courses jsonb;
  v_missing_courses int := 0;
  v_signed_practical int := 0;
  v_mon_status text := 'none';
  v_mon_due date := null;
  v_practical_ok boolean := true;
  v_mon_ok boolean := true;
begin
  if v_role not in ('int_hr', 'int_training', 'int_compliance', 'int_manager', 'int_sysadmin') and v_uid <> p_user_id then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select * into v_qual from qual.qualification where code = p_qualification_code;
  if not found then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  with req as (
    select
      qp.course_id,
      tc.code,
      tc.title,
      qp.is_refresher,
      (
        select jsonb_build_object('completed_on', tr.completed_on, 'valid_until', tr.valid_until)
          from qual.staff_training_record tr
         where tr.user_id = p_user_id
           and tr.course_id = qp.course_id
           and tr.status = 'verified'
           and tr.passed = true
           and (tr.valid_until is null or tr.valid_until >= current_date)
         order by tr.completed_on desc
         limit 1
      ) as matched
    from qual.qualification_prerequisite qp
    join qual.training_course tc on tc.id = qp.course_id
    where qp.qualification_code = p_qualification_code
  )
  select
    coalesce(jsonb_agg(jsonb_build_object(
      'course_id', r.course_id,
      'code', r.code,
      'title', r.title,
      'is_refresher', r.is_refresher,
      'satisfied', (r.matched is not null),
      'completed_on', r.matched->>'completed_on',
      'valid_until', r.matched->>'valid_until'
    ) order by r.code), '[]'::jsonb),
    coalesce(count(*) filter (where r.matched is null), 0)::int
  into v_courses, v_missing_courses
  from req r;

  select count(*)::int
    into v_signed_practical
    from qual.practical_training_log ptl
   where ptl.trainee_user_id = p_user_id
     and ptl.qualification_code = p_qualification_code
     and ptl.signed_off_at is not null
     and ptl.competency_rating = 'satisfactory';

  select
    case
      when mr.outcome = 'unsatisfactory' then 'unsatisfactory'
      when mr.next_monitoring_due < current_date then 'overdue'
      when mr.next_monitoring_due <= current_date + 60 then 'due_soon'
      else 'current'
    end,
    mr.next_monitoring_due
  into v_mon_status, v_mon_due
  from qual.activity_monitoring_record mr
  where mr.monitored_user_id = p_user_id
  order by mr.monitoring_date desc, mr.created_at desc
  limit 1;

  v_mon_status := coalesce(v_mon_status, 'none');
  v_practical_ok := (v_signed_practical >= coalesce(v_qual.min_practical_count, 0));
  v_mon_ok := (v_mon_status not in ('overdue', 'unsatisfactory'));

  return jsonb_build_object(
    'user_id', p_user_id,
    'qualification_code', v_qual.code,
    'qualification_name', v_qual.name,
    'ready', (v_missing_courses = 0 and v_practical_ok and v_mon_ok),
    'required_courses', v_courses,
    'missing_courses_count', v_missing_courses,
    'min_practical_count', coalesce(v_qual.min_practical_count, 0),
    'signed_practical_count', v_signed_practical,
    'practical_satisfied', v_practical_ok,
    'monitoring_status', v_mon_status,
    'next_monitoring_due', v_mon_due
  );
end;
$$;

CREATE OR REPLACE FUNCTION staff_qualification_reinstate(
    p_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sq record;
  v_role text := private.caller_role();
  v_target_unit uuid;
begin
  if v_role not in ('int_hr', 'int_compliance', 'int_training') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.grant');

  select * into v_sq
    from qual.staff_qualification
   where id = p_id
     for update;

  if not found then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if v_sq.status <> 'suspended' or v_sq.revoked_at is not null then
    raise exception 'qualification_not_suspended' using errcode = '22023';
  end if;

  if v_sq.user_id = private.uid() then
    raise exception 'cannot_reinstate_self' using errcode = '42501';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_sq.user_id
     and sp.valid @> now()
   limit 1;
  if v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  elsif not coalesce((select s.is_global from private.my_scope() s), false) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_reason));

  update qual.staff_qualification
     set status = 'active',
         suspended_at = null,
         suspended_by = null,
         suspend_reason = null
   where id = p_id;

  perform private.emit_event(
    'qual.qualification.reinstated', 'success', 'staff_qualification', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object(
      'user_id', v_sq.user_id,
      'qualification_code', v_sq.qualification_code,
      'reinstated_at', now()
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION staff_qualification_revoke(
    p_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sq record;
  v_role text := private.caller_role();
  v_target_unit uuid;
begin
  if v_role not in ('int_hr', 'int_compliance', 'int_training') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.revoke');

  select * into v_sq
    from qual.staff_qualification
   where id = p_id
     for update;

  if not found then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if v_sq.revoked_at is not null then
    raise exception 'already_revoked' using errcode = '22023';
  end if;

  if v_sq.user_id = private.uid() then
    raise exception 'cannot_revoke_self' using errcode = '42501';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_sq.user_id
     and sp.valid @> now()
   limit 1;
  if v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  elsif not coalesce((select s.is_global from private.my_scope() s), false) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_reason));

  update qual.staff_qualification
     set status = 'revoked',
         revoked_at = now(),
         revoked_by = private.uid(),
         revoke_reason = trim(p_reason),
         valid = case
           when isempty(valid) or lower(valid) >= now() then 'empty'::tstzrange
           else tstzrange(lower(valid), now(), '[)')
         end
   where id = p_id;

  perform private.emit_event(
    'qual.qualification.revoked', 'success', 'staff_qualification', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object(
      'user_id', v_sq.user_id,
      'qualification_code', v_sq.qualification_code,
      'revoked_at', now()
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION staff_qualification_suspend(
    p_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sq record;
  v_role text := private.caller_role();
  v_target_unit uuid;
begin
  if v_role not in ('int_hr', 'int_compliance', 'int_training') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.revoke');

  select * into v_sq
    from qual.staff_qualification
   where id = p_id
     for update;

  if not found then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if v_sq.revoked_at is not null or v_sq.status = 'revoked' then
    raise exception 'already_revoked' using errcode = '22023';
  end if;

  if v_sq.status = 'suspended' then
    raise exception 'already_suspended' using errcode = '22023';
  end if;

  if v_sq.user_id = private.uid() then
    raise exception 'cannot_suspend_self' using errcode = '42501';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_sq.user_id
     and sp.valid @> now()
   limit 1;
  if v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  elsif not coalesce((select s.is_global from private.my_scope() s), false) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_reason));

  update qual.staff_qualification
     set status = 'suspended',
         suspended_at = now(),
         suspended_by = private.uid(),
         suspend_reason = trim(p_reason)
   where id = p_id;

  perform private.emit_event(
    'qual.qualification.suspended', 'success', 'staff_qualification', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object(
      'user_id', v_sq.user_id,
      'qualification_code', v_sq.qualification_code,
      'suspended_at', now()
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION staff_training_record_submit(
    p_user_id uuid,
    p_course_id uuid,
    p_provider_name text,
    p_instructor_name text DEFAULT NULL,
    p_completed_on date DEFAULT CURRENT_DATE,
    p_valid_until date DEFAULT NULL,
    p_duration_hours numeric DEFAULT 0,
    p_exam_score numeric DEFAULT NULL,
    p_passed boolean DEFAULT true,
    p_certificate_ref text DEFAULT NULL,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_target_user uuid := coalesce(p_user_id, v_uid);
  v_target_unit uuid;
  v_course qual.training_course;
  v_valid_until date := p_valid_until;
  v_id uuid;
begin
  if v_role not in (
    'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
    'int_manager', 'int_compliance', 'int_hr', 'int_training', 'int_finance', 'int_sysadmin'
  ) then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_target_user <> v_uid then
    if v_role not in ('int_hr', 'int_training', 'int_compliance', 'int_manager') then
      raise exception 'insufficient_authority' using errcode = '42501';
    end if;
    if v_role = 'int_manager' and not (v_target_user in (select private.my_reports())) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;

  if not exists (
    select 1 from iam.app_user u
     where u.id = v_target_user
       and u.kind = 'internal'
       and u.status <> 'deactivated'
  ) then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  select * into v_course from qual.training_course where id = p_course_id and active is true;
  if not found then
    raise exception 'training_course_not_found' using errcode = 'P0002';
  end if;

  if p_provider_name is null or length(btrim(p_provider_name)) < 2 then
    raise exception 'provider_required' using errcode = '22023';
  end if;

  if v_valid_until is null and v_course.validity_months is not null then
    v_valid_until := (p_completed_on + make_interval(months => v_course.validity_months))::date;
  end if;

  if v_valid_until is not null and v_valid_until < p_completed_on then
    raise exception 'invalid_valid_until' using errcode = '22023';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_target_user
     and sp.valid @> now()
   limit 1;

  perform private.set_change_context('Submitted theoretical training record for ' || v_course.code);

  insert into qual.staff_training_record (
    user_id, course_id, provider_name, instructor_name, completed_on, valid_until,
    duration_hours, exam_score, passed, certificate_ref, notes, status
  ) values (
    v_target_user, p_course_id, btrim(p_provider_name), nullif(btrim(p_instructor_name), ''),
    coalesce(p_completed_on, current_date), v_valid_until,
    coalesce(p_duration_hours, v_course.duration_hours), p_exam_score,
    coalesce(p_passed, true), nullif(btrim(p_certificate_ref), ''), nullif(btrim(p_notes), ''), 'submitted'
  ) returning id into v_id;

  perform private.emit_event(
    'qual.training_record.submitted', 'success', 'staff_training_record', v_id, v_target_unit,
    'Submitted training record for ' || v_course.code,
    jsonb_build_object('user_id', v_target_user, 'course_code', v_course.code, 'completed_on', p_completed_on)
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION staff_training_record_verify(
    p_id uuid,
    p_decision text,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_rec qual.staff_training_record;
  v_target_unit uuid;
  v_event_code text;
begin
  if v_role not in ('int_hr', 'int_training', 'int_compliance', 'int_manager') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if p_decision not in ('verified', 'rejected') then
    raise exception 'invalid_decision' using errcode = '22023';
  end if;

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_rec
    from qual.staff_training_record
   where id = p_id
     for update;

  if not found then
    raise exception 'training_record_not_found' using errcode = 'P0002';
  end if;

  if v_rec.status <> 'submitted' then
    raise exception 'training_record_already_decided' using errcode = '22023';
  end if;

  -- Four-eyes SoD: cannot verify or reject your own training record
  if v_rec.user_id = v_uid then
    raise exception 'cannot_verify_own_training' using errcode = '42501';
  end if;

  if v_role = 'int_manager' and not (v_rec.user_id in (select private.my_reports())) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_rec.user_id
     and sp.valid @> now()
   limit 1;

  if v_role in ('int_hr', 'int_compliance', 'int_training') and v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  end if;

  perform private.set_change_context(btrim(p_reason));

  update qual.staff_training_record
     set status = p_decision,
         verified_by = v_uid,
         verified_at = now(),
         verify_reason = btrim(p_reason)
   where id = p_id;

  if p_decision = 'verified' and v_rec.course_id is not null then
    update qual.staff_course_enrollment sce
       set status = 'completed',
           completed_record_id = p_id,
           completed_at = now()
      from qual.training_course tc
     where tc.id = v_rec.course_id
       and sce.course_code = tc.code
       and sce.user_id = v_rec.user_id
       and sce.status in ('enrolled', 'overdue');
  end if;

  v_event_code := case when p_decision = 'verified' then 'qual.training_record.verified' else 'qual.training_record.rejected' end;
  perform private.emit_event(
    v_event_code, 'success', 'staff_training_record', p_id, v_target_unit, btrim(p_reason),
    jsonb_build_object('user_id', v_rec.user_id, 'course_id', v_rec.course_id, 'decision', p_decision)
  );
end;
$$;

CREATE OR REPLACE FUNCTION training_course_upsert(
    p_code text,
    p_title text,
    p_training_kind text,
    p_delivery_mode text DEFAULT 'classroom',
    p_duration_hours numeric DEFAULT 0,
    p_passing_score numeric DEFAULT NULL,
    p_validity_months integer DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_active boolean DEFAULT true
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_title text := btrim(coalesce(p_title, ''));
  v_id uuid;
begin
  if v_role not in ('int_hr', 'int_compliance', 'int_training') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if length(v_code) < 2 or length(v_title) < 3 then
    raise exception 'invalid_training_course' using errcode = '22023';
  end if;

  if p_training_kind not in ('theoretical', 'refresher', 'flag_briefing', 'regulatory_update') then
    raise exception 'invalid_training_kind' using errcode = '22023';
  end if;

  if p_delivery_mode not in ('classroom', 'elearning', 'external', 'blended') then
    raise exception 'invalid_delivery_mode' using errcode = '22023';
  end if;

  perform private.set_change_context('Upsert training course ' || v_code);

  insert into qual.training_course (
    code, title, training_kind, delivery_mode, duration_hours, passing_score, validity_months, description, active
  ) values (
    v_code, v_title, p_training_kind, p_delivery_mode,
    coalesce(p_duration_hours, 0), p_passing_score, p_validity_months,
    nullif(btrim(p_description), ''), coalesce(p_active, true)
  )
  on conflict (code) do update
    set title = excluded.title,
        training_kind = excluded.training_kind,
        delivery_mode = excluded.delivery_mode,
        duration_hours = excluded.duration_hours,
        passing_score = excluded.passing_score,
        validity_months = excluded.validity_months,
        description = excluded.description,
        active = excluded.active
  returning id into v_id;

  perform private.emit_event(
    'qual.training_course.upserted', 'success', 'training_course', v_id, null, 'Upsert training course ' || v_code,
    jsonb_build_object('code', v_code, 'title', v_title, 'training_kind', p_training_kind)
  );

  return v_id;
end;
$$;

GRANT EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION course_enrollment_batch_assign(p_course_code text, p_enrollment_reason text, p_affected_row_codes text[], p_due_date date, p_user_ids uuid[]) TO int_compliance;

GRANT EXECUTE ON FUNCTION course_enrollment_batch_assign(p_course_code text, p_enrollment_reason text, p_affected_row_codes text[], p_due_date date, p_user_ids uuid[]) TO int_training;

GRANT EXECUTE ON FUNCTION job_detail(p_job_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION my_assignments() TO int_training;

GRANT EXECUTE ON FUNCTION my_authorities() TO int_training;

GRANT EXECUTE ON FUNCTION my_contact() TO int_training;

GRANT EXECUTE ON FUNCTION my_identities() TO int_training;

GRANT EXECUTE ON FUNCTION my_position() TO int_training;

GRANT EXECUTE ON FUNCTION my_profile() TO int_training;

GRANT EXECUTE ON FUNCTION my_qualifications() TO int_training;

GRANT EXECUTE ON FUNCTION my_scope_units() TO int_training;

GRANT EXECUTE ON FUNCTION my_sessions() TO int_training;

GRANT EXECUTE ON FUNCTION org_chart_for_user(p_user_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION org_chart_management_chain(p_user_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION org_chart_peers(p_user_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION org_chart_reports(p_manager_id uuid, p_max_depth integer) TO int_training;

GRANT EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean) TO int_training;

GRANT EXECUTE ON FUNCTION practical_training_log_sign_off(p_id uuid, p_competency_rating text, p_remarks text) TO int_training;

GRANT EXECUTE ON FUNCTION qual_compliance_sweep() TO int_compliance;

GRANT EXECUTE ON FUNCTION qual_compliance_sweep() TO int_training;

GRANT EXECUTE ON FUNCTION qual_compliance_sweep() TO worker;

GRANT EXECUTE ON FUNCTION qual_matrix_row_upsert(p_code text, p_section text, p_label text, p_description text, p_sort_order integer, p_vessel_type_iacs_codes text[], p_vessel_type_mms_codes text[], p_certificate_type_code text, p_survey_catalog_codes text[], p_reverification_months integer, p_active boolean, p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION remedial_case_open(p_user_id uuid, p_source_type text, p_job_id uuid, p_affected_row_codes text[], p_suspend_immediately boolean, p_reason text, p_requirements jsonb, p_probation_months integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION remedial_case_open(p_user_id uuid, p_source_type text, p_job_id uuid, p_affected_row_codes text[], p_suspend_immediately boolean, p_reason text, p_requirements jsonb, p_probation_months integer) TO int_training;

GRANT EXECUTE ON FUNCTION remedial_case_reinstate(p_case_id uuid, p_closure_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION remedial_case_reinstate(p_case_id uuid, p_closure_notes text) TO int_training;

GRANT EXECUTE ON FUNCTION remedial_requirement_complete(p_requirement_id uuid, p_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION remedial_requirement_complete(p_requirement_id uuid, p_notes text) TO int_training;

GRANT EXECUTE ON FUNCTION revoke_all_my_sessions(p_keep_current boolean) TO int_training;

GRANT EXECUTE ON FUNCTION revoke_my_session(p_session_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_detail(p_ship_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION staff_competency_dossier(p_user_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION staff_matrix_get(p_user_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION staff_matrix_save(p_user_id uuid, p_changes jsonb, p_reason text, p_basis_type text, p_evidence_note text) TO int_training;

GRANT EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) TO int_training;

GRANT EXECUTE ON FUNCTION staff_training_record_submit(p_user_id uuid, p_course_id uuid, p_provider_name text, p_instructor_name text, p_completed_on date, p_valid_until date, p_duration_hours numeric, p_exam_score numeric, p_passed boolean, p_certificate_ref text, p_notes text) TO int_training;

GRANT EXECUTE ON FUNCTION staff_training_record_verify(p_id uuid, p_decision text, p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION survey_request_detail(p_request_id uuid, p_include_stations boolean, p_include_audit boolean) TO int_training;

GRANT EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text) TO int_auditor;

GRANT EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text) TO int_manager;

GRANT EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text) TO int_training;

GRANT EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text) TO int_auditor;

GRANT EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text) TO int_manager;

GRANT EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text) TO int_training;

GRANT EXECUTE ON FUNCTION training_module_upsert(p_code text, p_module_type text, p_title text, p_description text, p_ro_code_ref text, p_is_general boolean, p_min_exam_score numeric, p_min_practical_count integer, p_course_codes text[], p_matrix_row_codes text[], p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_module_upsert(p_code text, p_module_type text, p_title text, p_description text, p_ro_code_ref text, p_is_general boolean, p_min_exam_score numeric, p_min_practical_count integer, p_course_codes text[], p_matrix_row_codes text[], p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION training_plan_create(p_user_id uuid, p_title text, p_plan_kind text, p_targets jsonb, p_target_completion_date date, p_assigned_tutor_id uuid, p_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_plan_create(p_user_id uuid, p_title text, p_plan_kind text, p_targets jsonb, p_target_completion_date date, p_assigned_tutor_id uuid, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION training_plan_create(p_user_id uuid, p_title text, p_plan_kind text, p_targets jsonb, p_target_completion_date date, p_assigned_tutor_id uuid, p_notes text) TO int_training;

GRANT EXECUTE ON FUNCTION training_plan_get(p_plan_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION training_plan_get(p_plan_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_plan_get(p_plan_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION training_plan_get(p_plan_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION training_plan_get(p_plan_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION training_plan_get(p_plan_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION training_plan_get(p_plan_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION training_plan_get(p_plan_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION training_plan_get(p_plan_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION training_plan_get(p_plan_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION training_plan_grant_target(p_target_id uuid, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_plan_grant_target(p_target_id uuid, p_reason text) TO int_training;

GRANT SELECT ON TABLE activity_monitoring_records TO int_training;

GRANT SELECT ON TABLE administration_types TO int_training;

GRANT SELECT ON TABLE certificate_categories TO int_training;

GRANT SELECT ON TABLE certificate_internal_categories TO int_training;

GRANT SELECT ON TABLE certificate_statuses TO int_training;

GRANT SELECT ON TABLE certificate_types TO int_training;

GRANT SELECT ON TABLE certificate_validity_types TO int_training;

GRANT SELECT ON TABLE class_statuses TO int_training;

GRANT SELECT ON TABLE classification_societies TO int_training;

GRANT SELECT ON TABLE document_versions TO int_training;

GRANT SELECT ON TABLE documents TO int_training;

GRANT SELECT ON TABLE flag_authorizations TO int_training;

GRANT SELECT ON TABLE flags TO int_training;

GRANT SELECT ON TABLE jobs TO int_training;

GRANT SELECT ON TABLE my_activity TO int_training;

GRANT SELECT ON TABLE org_chart_nodes TO int_training;

GRANT SELECT ON TABLE org_unit_hierarchy TO int_training;

GRANT SELECT ON TABLE org_units TO int_training;

GRANT SELECT ON TABLE organization_addresses TO int_training;

GRANT SELECT ON TABLE organizations TO int_training;

GRANT SELECT ON TABLE practical_training_logs TO int_training;

GRANT SELECT ON TABLE qual_course_enrollments TO int_auditor;

GRANT SELECT ON TABLE qual_course_enrollments TO int_compliance;

GRANT SELECT ON TABLE qual_course_enrollments TO int_coordinator;

GRANT SELECT ON TABLE qual_course_enrollments TO int_finance;

GRANT SELECT ON TABLE qual_course_enrollments TO int_hr;

GRANT SELECT ON TABLE qual_course_enrollments TO int_manager;

GRANT SELECT ON TABLE qual_course_enrollments TO int_surveyor;

GRANT SELECT ON TABLE qual_course_enrollments TO int_sysadmin;

GRANT SELECT ON TABLE qual_course_enrollments TO int_training;

GRANT SELECT ON TABLE qual_course_enrollments TO int_viewer;

GRANT SELECT ON TABLE qual_matrix_cell_rules TO int_training;

GRANT SELECT ON TABLE qual_matrix_columns TO int_training;

GRANT SELECT ON TABLE qual_matrix_rows TO int_training;

GRANT SELECT ON TABLE qual_remedial_cases TO int_auditor;

GRANT SELECT ON TABLE qual_remedial_cases TO int_compliance;

GRANT SELECT ON TABLE qual_remedial_cases TO int_coordinator;

GRANT SELECT ON TABLE qual_remedial_cases TO int_finance;

GRANT SELECT ON TABLE qual_remedial_cases TO int_hr;

GRANT SELECT ON TABLE qual_remedial_cases TO int_manager;

GRANT SELECT ON TABLE qual_remedial_cases TO int_surveyor;

GRANT SELECT ON TABLE qual_remedial_cases TO int_sysadmin;

GRANT SELECT ON TABLE qual_remedial_cases TO int_training;

GRANT SELECT ON TABLE qual_remedial_cases TO int_viewer;

GRANT SELECT ON TABLE qual_training_modules TO int_auditor;

GRANT SELECT ON TABLE qual_training_modules TO int_compliance;

GRANT SELECT ON TABLE qual_training_modules TO int_coordinator;

GRANT SELECT ON TABLE qual_training_modules TO int_finance;

GRANT SELECT ON TABLE qual_training_modules TO int_hr;

GRANT SELECT ON TABLE qual_training_modules TO int_manager;

GRANT SELECT ON TABLE qual_training_modules TO int_surveyor;

GRANT SELECT ON TABLE qual_training_modules TO int_sysadmin;

GRANT SELECT ON TABLE qual_training_modules TO int_training;

GRANT SELECT ON TABLE qual_training_modules TO int_viewer;

GRANT SELECT ON TABLE qual_training_plans TO int_auditor;

GRANT SELECT ON TABLE qual_training_plans TO int_compliance;

GRANT SELECT ON TABLE qual_training_plans TO int_coordinator;

GRANT SELECT ON TABLE qual_training_plans TO int_finance;

GRANT SELECT ON TABLE qual_training_plans TO int_hr;

GRANT SELECT ON TABLE qual_training_plans TO int_manager;

GRANT SELECT ON TABLE qual_training_plans TO int_surveyor;

GRANT SELECT ON TABLE qual_training_plans TO int_sysadmin;

GRANT SELECT ON TABLE qual_training_plans TO int_training;

GRANT SELECT ON TABLE qual_training_plans TO int_viewer;

GRANT SELECT ON TABLE qualifications TO int_training;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_training;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_training;

GRANT SELECT ON TABLE ship_breakdowns TO int_training;

GRANT SELECT ON TABLE ship_certificates TO int_training;

GRANT SELECT ON TABLE ship_class_notations TO int_training;

GRANT SELECT ON TABLE ship_finding_comments TO int_training;

GRANT SELECT ON TABLE ship_parties TO int_training;

GRANT SELECT ON TABLE ship_statuses TO int_training;

GRANT SELECT ON TABLE ship_survey_audits TO int_training;

GRANT SELECT ON TABLE ships TO int_training;

GRANT SELECT ON TABLE staff_qualifications TO int_training;

GRANT SELECT ON TABLE staff_training_records TO int_training;

GRANT SELECT ON TABLE survey_audit_catalog TO int_training;

GRANT SELECT ON TABLE survey_audit_statuses TO int_training;

GRANT SELECT ON TABLE survey_requests TO int_training;

GRANT SELECT ON TABLE training_courses TO int_training;

GRANT SELECT ON TABLE user_directory TO int_training;

GRANT SELECT ON TABLE vessel_types_iacs TO int_training;

GRANT SELECT ON TABLE vessel_types_mms TO int_training;

-- Restore execute grants after RETURNS TABLE recreation of api.job_assignable_staff
GRANT EXECUTE ON FUNCTION api.job_assignable_staff(p_job_id uuid) TO int_auditor;
GRANT EXECUTE ON FUNCTION api.job_assignable_staff(p_job_id uuid) TO int_coordinator;
GRANT EXECUTE ON FUNCTION api.job_assignable_staff(p_job_id uuid) TO int_manager;
GRANT EXECUTE ON FUNCTION api.job_assignable_staff(p_job_id uuid) TO int_surveyor;
GRANT EXECUTE ON FUNCTION api.job_assignable_staff(p_job_id uuid) TO int_sysadmin;

-- Grant internal staff directory read access on iam.app_user, iam.job_title, iam.staff_position to int_training
alter policy app_user_internal_read on iam.app_user
  to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
     int_compliance, int_training, int_finance;

grant select (id, display_name, email, kind, status) on iam.app_user to int_training;

grant select (code, label_en, label_zh, job_family, active) on iam.job_title to int_training;

alter policy staff_position_staff_read on iam.staff_position
  to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
     int_compliance, int_training, int_finance, int_sysadmin;

grant select (id, user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason) on iam.staff_position to int_training;
