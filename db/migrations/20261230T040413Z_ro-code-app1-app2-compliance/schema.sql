-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

CREATE TABLE IF NOT EXISTS annual_performance_review (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    review_year integer NOT NULL,
    review_date date NOT NULL,
    reviewer_id uuid NOT NULL,
    qualifications_maintained boolean NOT NULL,
    monitoring_evaluated boolean DEFAULT true NOT NULL,
    training_needs_notes text,
    outcome text DEFAULT 'continued' NOT NULL,
    remarks text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT annual_performance_review_pk PRIMARY KEY (id),
    CONSTRAINT annual_performance_review_user_year_uq UNIQUE (user_id, review_year),
    CONSTRAINT annual_performance_review_four_eyes_ck CHECK (reviewer_id <> user_id),
    CONSTRAINT annual_performance_review_outcome_ck CHECK (outcome IN ('continued'::text, 'continued_with_training'::text, 'remedial_required'::text, 'scope_reduced'::text)),
    CONSTRAINT annual_performance_review_year_ck CHECK (review_year >= 2000 AND review_year <= 2100)
);

CREATE INDEX IF NOT EXISTS annual_performance_review_user_ix ON annual_performance_review (user_id, review_year DESC);

ALTER TABLE annual_performance_review ENABLE ROW LEVEL SECURITY;

CREATE POLICY annual_performance_review_admin_read ON annual_performance_review FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY annual_performance_review_report_read ON annual_performance_review FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY annual_performance_review_self_read ON annual_performance_review FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (user_id = private.uid());

ALTER TABLE annual_performance_review
ADD CONSTRAINT annual_performance_review_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE annual_performance_review
ADD CONSTRAINT annual_performance_review_reviewer_fk FOREIGN KEY (reviewer_id) REFERENCES iam.app_user (id);

ALTER TABLE annual_performance_review
ADD CONSTRAINT annual_performance_review_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE annual_performance_review
ADD CONSTRAINT annual_performance_review_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

CREATE OR REPLACE TRIGGER annual_performance_review_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON annual_performance_review
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER annual_performance_review_stamp
    BEFORE INSERT OR UPDATE ON annual_performance_review
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

ALTER TABLE activity_monitoring_record
ADD COLUMN eval_safety_awareness text CONSTRAINT activity_monitoring_eval_safety_ck CHECK (eval_safety_awareness IS NULL OR (eval_safety_awareness IN ('satisfactory'::text, 'needs_improvement'::text, 'unsatisfactory'::text, 'not_applicable'::text)));

ALTER TABLE activity_monitoring_record
ADD COLUMN eval_requirements_application text CONSTRAINT activity_monitoring_eval_req_ck CHECK (eval_requirements_application IS NULL OR (eval_requirements_application IN ('satisfactory'::text, 'needs_improvement'::text, 'unsatisfactory'::text, 'not_applicable'::text)));

ALTER TABLE activity_monitoring_record
ADD COLUMN eval_technical_capability text CONSTRAINT activity_monitoring_eval_tech_ck CHECK (eval_technical_capability IS NULL OR (eval_technical_capability IN ('satisfactory'::text, 'needs_improvement'::text, 'unsatisfactory'::text, 'not_applicable'::text)));

ALTER TABLE activity_monitoring_record
ADD COLUMN eval_related_requirements text CONSTRAINT activity_monitoring_eval_rel_ck CHECK (eval_related_requirements IS NULL OR (eval_related_requirements IN ('satisfactory'::text, 'needs_improvement'::text, 'unsatisfactory'::text, 'not_applicable'::text)));

ALTER TABLE activity_monitoring_record
ADD COLUMN eval_reporting_communication text CONSTRAINT activity_monitoring_eval_rep_ck CHECK (eval_reporting_communication IS NULL OR (eval_reporting_communication IN ('satisfactory'::text, 'needs_improvement'::text, 'unsatisfactory'::text, 'not_applicable'::text)));

ALTER TABLE activity_monitoring_record ADD COLUMN conclusion_capability text;

ALTER TABLE activity_monitoring_record ADD COLUMN conclusion_improvements text;

ALTER TABLE activity_monitoring_record ADD COLUMN conclusion_recommended_training text;

ALTER TABLE practical_training_log
ADD COLUMN activity_kind text DEFAULT 'field_survey' NOT NULL CONSTRAINT practical_training_log_activity_kind_ck CHECK (activity_kind IN ('field_survey'::text, 'plan_approval'::text, 'audit'::text));

ALTER TABLE practical_training_log ADD COLUMN activity_ref text;

ALTER TABLE practical_training_log ALTER COLUMN job_id DROP NOT NULL;

ALTER TABLE qual.practical_training_log
ADD CONSTRAINT practical_training_log_activity_ref_ck CHECK (activity_kind = 'field_survey'::text AND job_id IS NOT NULL OR (activity_kind IN ('plan_approval'::text, 'audit'::text)) AND (job_id IS NOT NULL OR length(TRIM(BOTH FROM COALESCE(activity_ref, ''::text))) >= 3)) NOT VALID;

ALTER TABLE qual.practical_training_log VALIDATE CONSTRAINT practical_training_log_activity_ref_ck;

ALTER TABLE staff_competency_profile
ADD COLUMN staff_category text DEFAULT 'surveyor' NOT NULL CONSTRAINT staff_competency_profile_category_ck CHECK (staff_category IN ('surveyor'::text, 'plan_approval'::text, 'auditor'::text, 'support'::text));

ALTER TABLE staff_competency_profile
ADD COLUMN education_pathway text CONSTRAINT staff_competency_profile_edu_pathway_ck CHECK (education_pathway IS NULL OR (education_pathway IN ('tertiary_engineering'::text, 'marine_nautical_officer'::text, 'radio_technical_4b'::text, 'support_equivalent'::text)));

ALTER TABLE staff_competency_profile ADD COLUMN radio_4b_verified boolean DEFAULT false NOT NULL;

ALTER TABLE staff_module_enrollment
ADD COLUMN attempt_count integer DEFAULT 0 NOT NULL CONSTRAINT staff_module_enrollment_attempt_ck CHECK (attempt_count >= 0);

ALTER TABLE staff_module_enrollment ADD COLUMN retraining_required boolean DEFAULT false NOT NULL;

ALTER TABLE staff_module_enrollment ADD COLUMN is_plan_addition boolean DEFAULT false NOT NULL;

ALTER TABLE staff_module_enrollment
ADD COLUMN addition_reason text CONSTRAINT staff_module_enrollment_addition_reason_ck CHECK (addition_reason IS NULL OR length(TRIM(BOTH FROM addition_reason)) >= 5);

ALTER TABLE training_course DROP CONSTRAINT training_course_delivery_ck;

ALTER TABLE qual.training_course
ADD CONSTRAINT training_course_delivery_ck CHECK (delivery_mode IN ('classroom'::text, 'elearning'::text, 'external'::text, 'blended'::text, 'self_study'::text, 'seminar'::text, 'individual'::text)) NOT VALID;

ALTER TABLE qual.training_course VALIDATE CONSTRAINT training_course_delivery_ck;

ALTER TABLE training_module ADD COLUMN learning_objectives text;

ALTER TABLE training_module ADD COLUMN training_scope text;

ALTER TABLE training_module
ADD COLUMN max_delivery_months integer CONSTRAINT training_module_max_delivery_ck CHECK (max_delivery_months IS NULL OR max_delivery_months > 0);

ALTER TABLE training_module
ADD COLUMN min_classroom_pct numeric(5,2) CONSTRAINT training_module_min_classroom_ck CHECK (min_classroom_pct IS NULL OR min_classroom_pct >= 0::numeric AND min_classroom_pct <= 100::numeric);

ALTER TABLE training_module
ADD COLUMN max_exam_attempts integer CONSTRAINT training_module_max_attempts_ck CHECK (max_exam_attempts IS NULL OR max_exam_attempts >= 1);

GRANT SELECT ON TABLE annual_performance_review TO int_auditor;

GRANT SELECT ON TABLE annual_performance_review TO int_compliance;

GRANT SELECT ON TABLE annual_performance_review TO int_coordinator;

GRANT SELECT ON TABLE annual_performance_review TO int_finance;

GRANT SELECT ON TABLE annual_performance_review TO int_hr;

GRANT SELECT ON TABLE annual_performance_review TO int_manager;

GRANT SELECT ON TABLE annual_performance_review TO int_surveyor;

GRANT SELECT ON TABLE annual_performance_review TO int_sysadmin;

GRANT SELECT ON TABLE annual_performance_review TO int_training;

GRANT SELECT ON TABLE annual_performance_review TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid) TO PUBLIC;

GRANT EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean) TO PUBLIC;

GRANT EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text, p_english_proficiency_verified boolean, p_english_proficiency_note text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION training_module_upsert(p_code text, p_module_type text, p_title text, p_description text, p_ro_code_ref text, p_is_general boolean, p_min_exam_score numeric, p_min_practical_count integer, p_course_codes text[], p_matrix_row_codes text[], p_reason text, p_evaluation_criteria text, p_prerequisite_module_codes text[]) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid) FROM int_hr;

REVOKE EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid) FROM int_manager;

REVOKE EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid) FROM int_training;

REVOKE EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean) FROM int_hr;

REVOKE EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean) FROM int_manager;

REVOKE EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean) FROM int_training;

REVOKE EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text, p_english_proficiency_verified boolean, p_english_proficiency_note text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text, p_english_proficiency_verified boolean, p_english_proficiency_note text) FROM int_hr;

REVOKE EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text, p_english_proficiency_verified boolean, p_english_proficiency_note text) FROM int_training;

REVOKE EXECUTE ON FUNCTION training_module_upsert(p_code text, p_module_type text, p_title text, p_description text, p_ro_code_ref text, p_is_general boolean, p_min_exam_score numeric, p_min_practical_count integer, p_course_codes text[], p_matrix_row_codes text[], p_reason text, p_evaluation_criteria text, p_prerequisite_module_codes text[]) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION training_module_upsert(p_code text, p_module_type text, p_title text, p_description text, p_ro_code_ref text, p_is_general boolean, p_min_exam_score numeric, p_min_practical_count integer, p_course_codes text[], p_matrix_row_codes text[], p_reason text, p_evaluation_criteria text, p_prerequisite_module_codes text[]) FROM int_training;

DROP FUNCTION IF EXISTS training_module_upsert(text, text, text, text, text, boolean, numeric, integer, text[], text[], text, text, text[]);

DROP FUNCTION IF EXISTS staff_competency_profile_upsert(uuid, boolean, text, numeric, text, boolean, boolean, boolean, boolean, integer, integer, text, text, boolean, text);

DROP FUNCTION IF EXISTS practical_training_log_record(uuid, text, uuid, uuid, date, text, text, text, uuid, boolean);

DROP FUNCTION IF EXISTS activity_monitoring_record_create(uuid, date, text, text, date, text, uuid, text, text, uuid);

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
    p_report_document_id uuid DEFAULT NULL,
    p_eval_safety_awareness text DEFAULT NULL,
    p_eval_requirements_application text DEFAULT NULL,
    p_eval_technical_capability text DEFAULT NULL,
    p_eval_related_requirements text DEFAULT NULL,
    p_eval_reporting_communication text DEFAULT NULL,
    p_conclusion_capability text DEFAULT NULL,
    p_conclusion_improvements text DEFAULT NULL,
    p_conclusion_recommended_training text DEFAULT NULL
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
  v_is_monitor boolean := false;
  v_qual_code text := nullif(trim(coalesce(p_qualification_code, '')), '');
  v_id uuid;
  v_unit uuid;
begin
  perform private.assert_capability('qual.monitoring.create');

  if v_uid = p_monitored_user_id then
    raise exception 'cannot_monitor_self' using errcode = '42501';
  end if;

  -- RO Code Appendix 1 A1.9.2.1 & A1.9.3.1: monitor must be authorized to undertake activity monitoring
  select coalesce(cp.is_authorized_monitor, false) into v_is_monitor
    from qual.staff_competency_profile cp
   where cp.user_id = v_uid;

  if v_role not in ('int_compliance', 'int_training', 'int_manager') and not coalesce(v_is_monitor, false) then
    raise exception 'monitor_authority_required: caller must be designated as an authorized monitor' using errcode = '42501';
  end if;

  -- RO Code Appendix 1 A1.9.2.1: field/audit monitor must be qualified in the specific matrix scope being monitored
  if v_role in ('int_surveyor', 'int_auditor')
     and v_qual_code is not null
     and exists (select 1 from qual.matrix_row r where r.code = v_qual_code)
     and not exists (
       select 1
         from qual.staff_matrix_entry sme
        where sme.user_id = v_uid
          and sme.row_code = v_qual_code
          and sme.level in ('Q', 'L')
          and sme.status = 'active'
          and sme.revoked_at is null
          and sme.valid @> now()
     ) then
    raise exception 'monitor_not_qualified_for_scope: %', v_qual_code using errcode = '42501';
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
    findings_summary, corrective_action,
    eval_safety_awareness, eval_requirements_application, eval_technical_capability,
    eval_related_requirements, eval_reporting_communication,
    conclusion_capability, conclusion_improvements, conclusion_recommended_training,
    report_document_id
  ) values (
    p_monitored_user_id,
    v_uid,
    p_job_id,
    v_qual_code,
    p_monitoring_date,
    coalesce(p_monitoring_kind, 'field_survey'),
    p_outcome,
    p_next_monitoring_due,
    trim(p_findings_summary),
    nullif(trim(coalesce(p_corrective_action, '')), ''),
    nullif(trim(coalesce(p_eval_safety_awareness, '')), ''),
    nullif(trim(coalesce(p_eval_requirements_application, '')), ''),
    nullif(trim(coalesce(p_eval_technical_capability, '')), ''),
    nullif(trim(coalesce(p_eval_related_requirements, '')), ''),
    nullif(trim(coalesce(p_eval_reporting_communication, '')), ''),
    nullif(trim(coalesce(p_conclusion_capability, '')), ''),
    nullif(trim(coalesce(p_conclusion_improvements, '')), ''),
    nullif(trim(coalesce(p_conclusion_recommended_training, '')), ''),
    p_report_document_id
  ) returning id into v_id;

  perform private.emit_event(
    'qual.monitoring.recorded', 'success', 'activity_monitoring_record', v_id, v_unit,
    trim(p_findings_summary),
    jsonb_build_object(
      'monitored_user_id', p_monitored_user_id,
      'monitoring_kind', coalesce(p_monitoring_kind, 'field_survey'),
      'outcome', p_outcome,
      'next_monitoring_due', p_next_monitoring_due,
      'job_id', p_job_id
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION annual_performance_review_record(
    p_user_id uuid,
    p_review_year integer,
    p_review_date date,
    p_qualifications_maintained boolean,
    p_monitoring_evaluated boolean DEFAULT true,
    p_outcome text DEFAULT 'continued',
    p_training_needs_notes text DEFAULT NULL,
    p_remarks text DEFAULT NULL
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
  v_target_unit uuid;
  v_id uuid;
begin
  perform private.assert_role_in(array['int_manager', 'int_training', 'int_compliance', 'int_hr']);

  if v_uid = p_user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if not exists (select 1 from iam.app_user where id = p_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  if p_outcome not in ('continued', 'continued_with_training', 'remedial_required', 'scope_reduced') then
    raise exception 'invalid_review_outcome' using errcode = '22023';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = p_user_id and sp.valid @> now()
   limit 1;

  if v_role = 'int_manager' and v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  end if;

  perform private.set_change_context('Annual performance review recorded for year ' || p_review_year::text);

  insert into qual.annual_performance_review (
    user_id, review_year, review_date, reviewer_id,
    qualifications_maintained, monitoring_evaluated,
    training_needs_notes, outcome, remarks
  ) values (
    p_user_id, p_review_year, coalesce(p_review_date, current_date), v_uid,
    coalesce(p_qualifications_maintained, false), coalesce(p_monitoring_evaluated, true),
    nullif(trim(coalesce(p_training_needs_notes, '')), ''),
    p_outcome,
    nullif(trim(coalesce(p_remarks, '')), '')
  )
  on conflict (user_id, review_year) do update set
    review_date = excluded.review_date,
    reviewer_id = excluded.reviewer_id,
    qualifications_maintained = excluded.qualifications_maintained,
    monitoring_evaluated = excluded.monitoring_evaluated,
    training_needs_notes = excluded.training_needs_notes,
    outcome = excluded.outcome,
    remarks = excluded.remarks
  returning id into v_id;

  perform private.emit_event(
    'qual.annual_review.recorded', 'success', 'annual_performance_review', v_id, v_target_unit,
    coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Annual performance review recorded'),
    jsonb_build_object(
      'user_id', p_user_id,
      'review_year', p_review_year,
      'qualifications_maintained', coalesce(p_qualifications_maintained, false),
      'monitoring_evaluated', coalesce(p_monitoring_evaluated, true),
      'outcome', p_outcome
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION practical_training_log_record(
    p_job_id uuid,
    p_qualification_code text,
    p_trainee_user_id uuid,
    p_mentor_user_id uuid,
    p_activity_date date,
    p_role_performed text DEFAULT NULL,
    p_competency_rating text DEFAULT NULL,
    p_remarks text DEFAULT NULL,
    p_survey_line_id uuid DEFAULT NULL,
    p_sign_off boolean DEFAULT false,
    p_activity_kind text DEFAULT 'field_survey',
    p_activity_ref text DEFAULT NULL,
    p_module_code text DEFAULT NULL,
    p_plan_id uuid DEFAULT NULL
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
  v_has_job boolean := false;
  v_vessel_type text;
  v_id uuid;
  v_sign boolean := coalesce(p_sign_off, false);
  v_kind text := coalesce(nullif(trim(coalesce(p_activity_kind, '')), ''), 'field_survey');
  v_ref text := nullif(trim(coalesce(p_activity_ref, '')), '');
  v_unit uuid;
begin
  perform private.assert_capability('qual.practical.record');

  if v_kind not in ('field_survey', 'plan_approval', 'audit') then
    raise exception 'invalid_activity_kind: must be field_survey, plan_approval, or audit' using errcode = '22023';
  end if;

  if p_competency_rating is null or p_competency_rating not in ('satisfactory', 'needs_improvement', 'unsatisfactory') then
    raise exception 'competency_rating_required: must be satisfactory, needs_improvement, or unsatisfactory' using errcode = '22023';
  end if;
  if p_role_performed is null or p_role_performed not in ('observed', 'assisted', 'led_under_supervision') then
    raise exception 'role_performed_required: must be observed, assisted, or led_under_supervision' using errcode = '22023';
  end if;

  if v_kind = 'field_survey' and p_job_id is null then
    raise exception 'job_required_for_field_survey' using errcode = '22023';
  end if;

  if v_kind in ('plan_approval', 'audit') and p_job_id is null and length(coalesce(v_ref, '')) < 3 then
    raise exception 'activity_ref_required: drawing/appraisal or audit reference required when job_id is null' using errcode = '22023';
  end if;

  if p_job_id is not null then
    select * into v_job from survey.job where id = p_job_id;
    if not found then
      raise exception 'job_not_found' using errcode = 'P0002';
    end if;
    v_has_job := true;

    -- S-2: Enforce job scope check
    if not private.can_read_job(p_job_id) then
      raise exception 'out_of_scope' using
        errcode = '42501',
        detail = jsonb_build_object('event', 'authz.denied.out_of_scope', 'subject_kind', 'survey_job', 'subject_id', p_job_id, 'role', v_role)::text;
    end if;
  end if;

  if not exists (select 1 from qual.matrix_row where code = p_qualification_code) then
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

  -- S-2: When tied to a survey job, require trainee and mentor to be actual participants or attendees
  if v_has_job then
    if p_trainee_user_id <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
       and not exists (select 1 from survey.job_participant jp where jp.job_id = p_job_id and jp.user_id = p_trainee_user_id)
       and not exists (select 1 from survey.attendance_record ar where ar.job_id = p_job_id and ar.user_id = p_trainee_user_id) then
      raise exception 'trainee_not_job_participant: trainee must be assigned or have recorded attendance on the job' using errcode = '22023';
    end if;

    if p_mentor_user_id <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
       and not exists (select 1 from survey.job_participant jp where jp.job_id = p_job_id and jp.user_id = p_mentor_user_id)
       and not exists (select 1 from survey.attendance_record ar where ar.job_id = p_job_id and ar.user_id = p_mentor_user_id) then
      raise exception 'mentor_not_job_participant: mentor must be assigned or have recorded attendance on the job' using errcode = '22023';
    end if;
  end if;

  -- S-2: Require mentor to hold an active Q/L matrix authorization for the matrix row being trained
  if not exists (
    select 1
      from qual.staff_matrix_entry sme
     where sme.user_id = p_mentor_user_id
       and sme.row_code = p_qualification_code
       and sme.level in ('Q', 'L')
       and sme.status = 'active'
       and sme.revoked_at is null
       and sme.valid @> now()
  ) then
    raise exception 'mentor_not_qualified: mentor must hold an active Q/L matrix qualification for %', p_qualification_code using errcode = '42501';
  end if;

  if v_sign then
    perform private.assert_capability('qual.practical.sign_off');
    if v_uid = p_trainee_user_id then
      raise exception 'cannot_sign_off_own_training' using errcode = '42501';
    end if;
    -- S-2: Restrict technical sign-off to the qualified mentor or technical manager/compliance (not HR/training)
    if v_uid <> p_mentor_user_id and v_role not in ('int_manager', 'int_compliance') then
      raise exception 'only_mentor_or_manager_can_sign_off' using errcode = '42501';
    end if;
  end if;

  if v_has_job and v_job.ship_id is not null then
    select s.type_iacs into v_vessel_type from fleet.ship s where s.id = v_job.ship_id;
  end if;

  if v_has_job then
    v_unit := coalesce(v_job.handling_unit_id, v_job.office_unit_id);
  else
    select sp.unit_id into v_unit
      from iam.staff_position sp
     where sp.user_id = p_trainee_user_id and sp.valid @> now()
     limit 1;
  end if;

  perform private.set_change_context('Practical training activity logged');

  insert into qual.practical_training_log (
    job_id, activity_kind, activity_ref, survey_line_id, qualification_code, matrix_row_code,
    module_code, plan_id, trainee_user_id, mentor_user_id,
    activity_date, vessel_type_code, role_performed, competency_rating, remarks,
    signed_off_at, signed_off_by
  ) values (
    p_job_id,
    v_kind,
    v_ref,
    p_survey_line_id,
    p_qualification_code,
    p_qualification_code,
    nullif(upper(trim(coalesce(p_module_code, ''))), ''),
    p_plan_id,
    p_trainee_user_id,
    p_mentor_user_id,
    coalesce(p_activity_date, current_date),
    v_vessel_type,
    p_role_performed,
    p_competency_rating,
    nullif(trim(coalesce(p_remarks, '')), ''),
    case when v_sign then now() else null end,
    case when v_sign then v_uid else null end
  ) returning id into v_id;

  perform private.emit_event(
    case when v_sign then 'qual.practical.signed_off' else 'qual.practical.logged' end,
    'success',
    'practical_training_log',
    v_id,
    v_unit,
    coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training logged'),
    jsonb_build_object(
      'job_id', p_job_id,
      'activity_kind', v_kind,
      'activity_ref', v_ref,
      'trainee_user_id', p_trainee_user_id,
      'mentor_user_id', p_mentor_user_id,
      'qualification_code', p_qualification_code,
      'signed_off', v_sign
    )
  );

  return v_id;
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
    p_reason text DEFAULT 'Competency profile updated',
    p_english_proficiency_verified boolean DEFAULT false,
    p_english_proficiency_note text DEFAULT NULL,
    p_staff_category text DEFAULT 'surveyor',
    p_education_pathway text DEFAULT NULL,
    p_radio_4b_verified boolean DEFAULT false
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
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_hr']);

  if p_verify_entry and v_uid = p_user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Competency profile updated'));

  insert into qual.staff_competency_profile (
    user_id, is_exclusive, staff_category, education_pathway, radio_4b_verified,
    academic_qualification, prior_maritime_years, prior_ro_name,
    english_proficiency_verified, english_proficiency_note,
    entry_verified_at, entry_verified_by,
    is_authorized_trainer, is_authorized_tutor, is_authorized_monitor,
    monitoring_interval_months, grace_period_months, notes
  ) values (
    p_user_id,
    coalesce(p_is_exclusive, true),
    coalesce(nullif(trim(coalesce(p_staff_category, '')), ''), 'surveyor'),
    nullif(trim(coalesce(p_education_pathway, '')), ''),
    coalesce(p_radio_4b_verified, false),
    nullif(trim(coalesce(p_academic_qualification, '')), ''),
    p_prior_maritime_years,
    nullif(trim(coalesce(p_prior_ro_name, '')), ''),
    coalesce(p_english_proficiency_verified, false),
    nullif(trim(coalesce(p_english_proficiency_note, '')), ''),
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
    staff_category = excluded.staff_category,
    education_pathway = coalesce(excluded.education_pathway, qual.staff_competency_profile.education_pathway),
    radio_4b_verified = excluded.radio_4b_verified,
    academic_qualification = excluded.academic_qualification,
    prior_maritime_years = excluded.prior_maritime_years,
    prior_ro_name = excluded.prior_ro_name,
    english_proficiency_verified = excluded.english_proficiency_verified,
    english_proficiency_note = excluded.english_proficiency_note,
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

CREATE OR REPLACE FUNCTION training_module_upsert(
    p_code text,
    p_module_type text,
    p_title text,
    p_description text DEFAULT NULL,
    p_ro_code_ref text DEFAULT NULL,
    p_is_general boolean DEFAULT false,
    p_min_exam_score numeric DEFAULT 80.00,
    p_min_practical_count integer DEFAULT 0,
    p_course_codes text[] DEFAULT NULL,
    p_matrix_row_codes text[] DEFAULT NULL,
    p_reason text DEFAULT 'Training module updated',
    p_evaluation_criteria text DEFAULT NULL,
    p_prerequisite_module_codes text[] DEFAULT '{}',
    p_learning_objectives text DEFAULT NULL,
    p_training_scope text DEFAULT NULL,
    p_max_delivery_months integer DEFAULT NULL,
    p_min_classroom_pct numeric DEFAULT NULL,
    p_max_exam_attempts integer DEFAULT NULL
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
  v_pre text;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance']);

  if v_code = '' or p_title is null or length(trim(p_title)) < 2 then
    raise exception 'invalid_training_module' using errcode = '22023';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Training module updated'));

  insert into qual.training_module (
    code, module_type, title, description, ro_code_ref,
    learning_objectives, training_scope, evaluation_criteria,
    is_general, min_exam_score, min_practical_count,
    max_delivery_months, min_classroom_pct, max_exam_attempts
  ) values (
    v_code, p_module_type, trim(p_title), nullif(trim(coalesce(p_description, '')), ''),
    nullif(trim(coalesce(p_ro_code_ref, '')), ''),
    nullif(trim(coalesce(p_learning_objectives, '')), ''),
    nullif(trim(coalesce(p_training_scope, '')), ''),
    nullif(trim(coalesce(p_evaluation_criteria, '')), ''),
    coalesce(p_is_general, false),
    coalesce(p_min_exam_score, 80.00),
    coalesce(p_min_practical_count, 0),
    p_max_delivery_months,
    p_min_classroom_pct,
    p_max_exam_attempts
  )
  on conflict (code) do update set
    module_type = excluded.module_type,
    title = excluded.title,
    description = excluded.description,
    ro_code_ref = excluded.ro_code_ref,
    learning_objectives = coalesce(excluded.learning_objectives, qual.training_module.learning_objectives),
    training_scope = coalesce(excluded.training_scope, qual.training_module.training_scope),
    evaluation_criteria = coalesce(excluded.evaluation_criteria, qual.training_module.evaluation_criteria),
    is_general = excluded.is_general,
    min_exam_score = excluded.min_exam_score,
    min_practical_count = excluded.min_practical_count,
    max_delivery_months = coalesce(excluded.max_delivery_months, qual.training_module.max_delivery_months),
    min_classroom_pct = coalesce(excluded.min_classroom_pct, qual.training_module.min_classroom_pct),
    max_exam_attempts = coalesce(excluded.max_exam_attempts, qual.training_module.max_exam_attempts),
    active = true;

  if p_course_codes is not null then
    delete from qual.module_course_map where module_code = v_code;
    foreach v_cc in array p_course_codes loop
      if trim(v_cc) <> '' then
        insert into qual.module_course_map (module_code, course_code, is_mandatory)
        values (v_code, upper(trim(v_cc)), true)
        on conflict do nothing;
      end if;
    end loop;
  end if;

  if p_matrix_row_codes is not null then
    delete from qual.matrix_row_module_map where module_code = v_code;
    foreach v_rc in array p_matrix_row_codes loop
      if trim(v_rc) <> '' then
        insert into qual.matrix_row_module_map (row_code, col_code, module_code, min_target_level)
        values (upper(trim(v_rc)), '*', v_code, 'Q')
        on conflict do nothing;
      end if;
    end loop;
  end if;

  if p_prerequisite_module_codes is not null then
    delete from qual.training_module_dependency where module_code = v_code;
    foreach v_pre in array p_prerequisite_module_codes loop
      if trim(v_pre) <> '' then
        insert into qual.training_module_dependency (module_code, prerequisite_module_code, dependency_kind)
        values (v_code, upper(trim(v_pre)), 'strict')
        on conflict do nothing;
      end if;
    end loop;
  end if;

  perform private.emit_event(
    'qual.module.upserted', 'success', 'training_module', null, null,
    coalesce(nullif(trim(p_reason), ''), 'Training module updated'),
    jsonb_build_object('code', v_code, 'module_type', p_module_type, 'title', trim(p_title))
  );

  return v_code;
end;
$$;

CREATE OR REPLACE FUNCTION training_plan_add_module(
    p_plan_id uuid,
    p_module_code text,
    p_addition_reason text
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
  v_plan qual.training_plan;
  v_mod_code text := upper(trim(coalesce(p_module_code, '')));
  v_enr_id uuid;
  v_course record;
  v_existing_rec_id uuid;
  v_grace_months int := 3;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_manager']);

  if p_addition_reason is null or length(trim(p_addition_reason)) < 5 then
    raise exception 'addition_reason_required' using errcode = '22023';
  end if;

  select * into v_plan from qual.training_plan where id = p_plan_id for update;
  if not found then
    raise exception 'training_plan_not_found' using errcode = 'P0002';
  end if;

  if v_plan.status in ('completed', 'cancelled', 'rejected') then
    raise exception 'training_plan_closed' using errcode = '22023';
  end if;

  if v_uid = v_plan.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if not exists (select 1 from qual.training_module where code = v_mod_code and active) then
    raise exception 'training_module_not_found: %', v_mod_code using errcode = 'P0002';
  end if;

  select coalesce(cp.grace_period_months, 3) into v_grace_months
    from qual.staff_competency_profile cp
   where cp.user_id = v_plan.user_id;

  perform private.set_change_context('RO Code A1.4.5 plan module addition: ' || trim(p_addition_reason));

  insert into qual.staff_module_enrollment (
    plan_id, user_id, module_code, status, is_plan_addition, addition_reason
  ) values (
    p_plan_id, v_plan.user_id, v_mod_code, 'enrolled', true, trim(p_addition_reason)
  )
  on conflict (plan_id, user_id, module_code) where plan_id is not null do update set
    is_plan_addition = true,
    addition_reason = excluded.addition_reason
  returning id into v_enr_id;

  for v_course in
    select mc.course_code, tc.id as course_id
      from qual.module_course_map mc
      join qual.training_course tc on tc.code = mc.course_code and tc.active is true
     where mc.module_code = v_mod_code
  loop
    if not exists (
      select 1 from qual.staff_course_enrollment sce
       where sce.plan_id = p_plan_id
         and sce.user_id = v_plan.user_id
         and sce.module_code = v_mod_code
         and sce.course_code = v_course.course_code
    ) then
      select str.id into v_existing_rec_id
        from qual.staff_training_record str
       where str.user_id = v_plan.user_id
         and str.course_id = v_course.course_id
         and str.status = 'verified'
         and (str.valid_until is null or str.valid_until >= current_date)
       order by str.completed_on desc
       limit 1;

      insert into qual.staff_course_enrollment (
        user_id, course_code, plan_id, module_code, enrollment_reason,
        due_date, grace_until, status, completed_record_id, completed_at, enrolled_by
      ) values (
        v_plan.user_id, v_course.course_code, p_plan_id, v_mod_code, 'training_plan',
        v_plan.target_completion_date,
        case when v_plan.target_completion_date is not null then (v_plan.target_completion_date + make_interval(months => coalesce(v_grace_months, 3)))::date else null end,
        case when v_existing_rec_id is not null then 'completed' else 'enrolled' end,
        v_existing_rec_id,
        case when v_existing_rec_id is not null then now() else null end,
        v_uid
      );
    end if;
  end loop;

  perform private.emit_event(
    'qual.plan.module_added', 'success', 'staff_module_enrollment', v_enr_id, null,
    trim(p_addition_reason),
    jsonb_build_object('plan_id', p_plan_id, 'user_id', v_plan.user_id, 'module_code', v_mod_code)
  );

  return v_enr_id;
end;
$$;

CREATE OR REPLACE VIEW annual_performance_reviews WITH (security_invoker=true) AS
 SELECT id,
    user_id,
    private.user_display_name(user_id) AS staff_name,
    review_year,
    review_date,
    reviewer_id,
    private.user_display_name(reviewer_id) AS reviewer_name,
    qualifications_maintained,
    monitoring_evaluated,
    training_needs_notes,
    outcome,
    remarks,
    created_at
   FROM qual.annual_performance_review apr
  ORDER BY review_year DESC, review_date DESC;

REVOKE EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid, p_eval_safety_awareness text, p_eval_requirements_application text, p_eval_technical_capability text, p_eval_related_requirements text, p_eval_reporting_communication text, p_conclusion_capability text, p_conclusion_improvements text, p_conclusion_recommended_training text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION annual_performance_review_record(p_user_id uuid, p_review_year integer, p_review_date date, p_qualifications_maintained boolean, p_monitoring_evaluated boolean, p_outcome text, p_training_needs_notes text, p_remarks text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean, p_activity_kind text, p_activity_ref text, p_module_code text, p_plan_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text, p_english_proficiency_verified boolean, p_english_proficiency_note text, p_staff_category text, p_education_pathway text, p_radio_4b_verified boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_module_upsert(p_code text, p_module_type text, p_title text, p_description text, p_ro_code_ref text, p_is_general boolean, p_min_exam_score numeric, p_min_practical_count integer, p_course_codes text[], p_matrix_row_codes text[], p_reason text, p_evaluation_criteria text, p_prerequisite_module_codes text[], p_learning_objectives text, p_training_scope text, p_max_delivery_months integer, p_min_classroom_pct numeric, p_max_exam_attempts integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_plan_add_module(p_plan_id uuid, p_module_code text, p_addition_reason text) FROM PUBLIC;

DROP VIEW IF EXISTS activity_monitoring_records RESTRICT;

CREATE OR REPLACE VIEW activity_monitoring_records WITH (security_invoker=true) AS
 SELECT mr.id,
    mr.monitored_user_id,
    private.user_display_name(mr.monitored_user_id) AS monitored_user_name,
    mr.monitor_user_id,
    private.user_display_name(mr.monitor_user_id) AS monitor_user_name,
    mr.job_id,
    j.description AS job_description,
    mr.qualification_code,
    COALESCE(mr_row.label, mr.qualification_code) AS qualification_name,
    mr.monitoring_date,
    mr.monitoring_kind,
    mr.outcome,
    mr.next_monitoring_due,
    mr.findings_summary,
    mr.corrective_action,
    mr.eval_safety_awareness,
    mr.eval_requirements_application,
    mr.eval_technical_capability,
    mr.eval_related_requirements,
    mr.eval_reporting_communication,
    mr.conclusion_capability,
    mr.conclusion_improvements,
    mr.conclusion_recommended_training,
    mr.report_document_id,
    mr.review_status,
    mr.reviewed_by,
        CASE
            WHEN mr.reviewed_by IS NOT NULL THEN private.user_display_name(mr.reviewed_by)
            ELSE NULL::text
        END AS reviewed_by_name,
    mr.reviewed_at,
    mr.review_notes,
    mr.created_at
   FROM qual.activity_monitoring_record mr
     LEFT JOIN survey.job j ON j.id = mr.job_id
     LEFT JOIN qual.matrix_row mr_row ON mr_row.code = mr.qualification_code;

DROP VIEW IF EXISTS practical_training_logs RESTRICT;

CREATE OR REPLACE VIEW practical_training_logs WITH (security_invoker=true) AS
 SELECT ptl.id,
    ptl.job_id,
    ptl.activity_kind,
    ptl.activity_ref,
    ptl.module_code,
    ptl.plan_id,
    j.description AS job_description,
    j.job_type,
    ptl.survey_line_id,
    COALESCE(ptl.matrix_row_code, ptl.qualification_code) AS qualification_code,
    COALESCE(mr.label, ptl.matrix_row_code, ptl.qualification_code) AS qualification_name,
    ptl.trainee_user_id,
    private.user_display_name(ptl.trainee_user_id) AS trainee_name,
    ptl.mentor_user_id,
    private.user_display_name(ptl.mentor_user_id) AS mentor_name,
    ptl.activity_date,
    ptl.vessel_type_code,
    ptl.role_performed,
    ptl.competency_rating,
    ptl.remarks,
    ptl.signed_off_at,
    ptl.signed_off_by,
        CASE
            WHEN ptl.signed_off_by IS NOT NULL THEN private.user_display_name(ptl.signed_off_by)
            ELSE NULL::text
        END AS signed_off_by_name,
    ptl.created_at
   FROM qual.practical_training_log ptl
     LEFT JOIN qual.matrix_row mr ON mr.code = COALESCE(ptl.matrix_row_code, ptl.qualification_code)
     LEFT JOIN survey.job j ON j.id = ptl.job_id;

DROP VIEW IF EXISTS qual_training_modules RESTRICT;

CREATE OR REPLACE VIEW qual_training_modules WITH (security_invoker=true) AS
 SELECT code,
    module_type,
    title,
    description,
    ro_code_ref,
    learning_objectives,
    training_scope,
    evaluation_criteria,
    is_general,
    min_exam_score,
    min_practical_count,
    max_delivery_months,
    min_classroom_pct,
    max_exam_attempts,
    active,
    COALESCE(( SELECT array_agg(mc.course_code ORDER BY mc.course_code) AS array_agg
           FROM qual.module_course_map mc
          WHERE mc.module_code = m.code), '{}'::text[]) AS course_codes,
    COALESCE(( SELECT array_agg(DISTINCT mr.row_code ORDER BY mr.row_code) AS array_agg
           FROM qual.matrix_row_module_map mr
          WHERE mr.module_code = m.code), '{}'::text[]) AS matrix_row_codes,
    COALESCE(( SELECT array_agg(d.prerequisite_module_code ORDER BY d.prerequisite_module_code) AS array_agg
           FROM qual.training_module_dependency d
          WHERE d.module_code = m.code), '{}'::text[]) AS prerequisite_codes
   FROM qual.training_module m
  ORDER BY module_type DESC, is_general DESC, code;

CREATE OR REPLACE FUNCTION practical_training_log_sign_off(
    p_id uuid,
    p_competency_rating text DEFAULT NULL,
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
  perform private.assert_capability('qual.practical.sign_off');

  if p_competency_rating is null or p_competency_rating not in ('satisfactory', 'needs_improvement', 'unsatisfactory') then
    raise exception 'competency_rating_required: must be satisfactory, needs_improvement, or unsatisfactory' using errcode = '22023';
  end if;

  select * into v_row from qual.practical_training_log where id = p_id for update;
  if not found then
    raise exception 'practical_training_log_not_found' using errcode = 'P0002';
  end if;

  if v_row.job_id is not null and not private.can_read_job(v_row.job_id) then
    raise exception 'out_of_scope' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'authz.denied.out_of_scope', 'subject_kind', 'survey_job', 'subject_id', v_row.job_id, 'role', v_role)::text;
  end if;

  if v_row.signed_off_at is not null then
    raise exception 'practical_training_already_signed' using errcode = '22023';
  end if;

  if v_uid = v_row.trainee_user_id then
    raise exception 'cannot_sign_off_own_training' using errcode = '42501';
  end if;

  if v_uid <> v_row.mentor_user_id and v_role not in ('int_manager', 'int_compliance') then
    raise exception 'only_mentor_or_manager_can_sign_off' using errcode = '42501';
  end if;

  if v_row.job_id is not null then
    select coalesce(j.handling_unit_id, j.office_unit_id) into v_unit from survey.job j where j.id = v_row.job_id;
  end if;

  perform private.set_change_context(coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training signed off'));

  update qual.practical_training_log
     set competency_rating = p_competency_rating,
         remarks = coalesce(nullif(trim(coalesce(p_remarks, '')), ''), v_row.remarks),
         signed_off_at = now(),
         signed_off_by = v_uid
   where id = p_id;

  perform private.emit_event(
    'qual.practical.signed_off', 'success', 'practical_training_log', p_id, v_unit,
    coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training signed off'),
    jsonb_build_object(
      'trainee_user_id', v_row.trainee_user_id,
      'qualification_code', v_row.qualification_code,
      'sign_off_basis', case when v_uid = v_row.mentor_user_id then 'technical_mentor' else 'administrative' end
    )
  );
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
  v_inact_suspended int := 0;
  v_rec record;
  v_cnt int;
begin
  perform private.assert_role_in(array['worker', 'int_training', 'int_compliance']);

  perform private.set_change_context('Automated RO Code monitoring & refresher compliance sweep');

  -- Step 1 (RO Code App. 1 A1.9.2.2): Track 2-year monitoring independently per discipline
  -- (field_survey, audit_witness, plan_approval_review) so dual-role staff must be monitored in each.
  for v_rec in
    with active_disciplines as (
      select sme.user_id,
             case
               when r.section in ('class', 'class_module', 'statutory') then 'field_survey'
               when r.code in ('ISM', 'ISPS', 'MLC') then 'audit_witness'
               when r.code = 'PLAN_APP' or r.code like 'PA_%' then 'plan_approval_review'
               else 'office_review'
             end as required_kind,
             min(lower(sme.valid)) as earliest_grant_at,
             coalesce(cp.monitoring_interval_months, 24) as mon_months,
             coalesce(cp.grace_period_months, 3) as grace_months
        from qual.staff_matrix_entry sme
        join qual.matrix_row r on r.code = sme.row_code
        left join qual.staff_competency_profile cp on cp.user_id = sme.user_id
       where sme.status = 'active'
         and sme.revoked_at is null
         and sme.valid @> now()
       group by sme.user_id, 2, cp.monitoring_interval_months, cp.grace_period_months
    ),
    latest_mon as (
      select distinct on (mr.monitored_user_id, mr.monitoring_kind)
             mr.monitored_user_id as user_id,
             mr.monitoring_kind,
             mr.next_monitoring_due
        from qual.activity_monitoring_record mr
       where mr.outcome in ('satisfactory', 'satisfactory_with_observations')
       order by mr.monitored_user_id, mr.monitoring_kind, mr.monitoring_date desc, mr.created_at desc
    )
    select a.user_id, a.required_kind
      from active_disciplines a
      left join latest_mon lm
        on lm.user_id = a.user_id
       and lm.monitoring_kind = a.required_kind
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
      from qual.matrix_row r
     where r.code = sme.row_code
       and sme.user_id = v_rec.user_id
       and sme.status = 'active'
       and sme.revoked_at is null
       and sme.valid @> now()
       and (
         case
           when r.section in ('class', 'class_module', 'statutory') then 'field_survey'
           when r.code in ('ISM', 'ISPS', 'MLC') then 'audit_witness'
           when r.code = 'PLAN_APP' or r.code like 'PA_%' then 'plan_approval_review'
           else 'office_review'
         end
       ) = v_rec.required_kind;
    get diagnostics v_cnt = row_count;
    v_mon_suspended := v_mon_suspended + v_cnt;

    if v_cnt > 0 then
      perform private.emit_event(
        'qual.compliance.auto_suspended', 'success', 'app_user', v_rec.user_id, null,
        'Monitoring overdue beyond grace period for ' || v_rec.required_kind,
        jsonb_build_object(
          'reason_code', 'monitoring_overdue',
          'monitoring_kind', v_rec.required_kind,
          'suspended_cells', v_cnt
        )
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

  -- Step 3 (IACS PR 7 §10): Suspend active matrix cells that exceed row inactivity_limit_months
  -- without recent survey activity, signed-off practical logs, or verified refresher maintenance
  for v_rec in
    select sme.id, sme.user_id, sme.row_code, sme.col_code, mr.inactivity_limit_months
      from qual.staff_matrix_entry sme
      join qual.matrix_row mr on mr.code = sme.row_code
     where sme.status = 'active'
       and sme.revoked_at is null
       and sme.valid @> now()
       and mr.inactivity_limit_months is not null
       and lower(sme.valid) < (now() - make_interval(months => mr.inactivity_limit_months))
       and not exists (
         select 1
           from qual.practical_training_log ptl
          where ptl.trainee_user_id = sme.user_id
            and ptl.matrix_row_code = sme.row_code
            and ptl.signed_off_at is not null
            and ptl.activity_date >= (current_date - make_interval(months => mr.inactivity_limit_months))::date
       )
       and not exists (
         select 1
           from qual.staff_training_record str
           join qual.training_course tc on tc.id = str.course_id
          where str.user_id = sme.user_id
            and str.status = 'verified'
            and tc.training_kind in ('refresher', 'regulatory_update')
            and str.completed_on >= (current_date - make_interval(months => mr.inactivity_limit_months))::date
       )
       and not exists (
         select 1
           from survey.job j
          where j.is_active
            and j.created_at >= (now() - make_interval(months => mr.inactivity_limit_months))
            and (
              j.lead_user_id = sme.user_id
              or exists (
                select 1
                  from survey.job_participant jp
                 where jp.job_id = j.id
                   and jp.user_id = sme.user_id
                   and not jp.is_trainee
              )
            )
       )
  loop
    update qual.staff_matrix_entry
       set status = 'suspended',
           suspension_reason_code = 'inactivity_lapse',
           suspended_at = now()
     where id = v_rec.id
       and status = 'active';
    get diagnostics v_cnt = row_count;
    v_inact_suspended := v_inact_suspended + v_cnt;

    if v_cnt > 0 then
      perform private.emit_event(
        'qual.compliance.auto_suspended', 'success', 'app_user', v_rec.user_id, null,
        format('IACS PR 7 §10 inactivity lapse (>%s months) on %s:%s', v_rec.inactivity_limit_months, v_rec.row_code, v_rec.col_code),
        jsonb_build_object('reason_code', 'inactivity_lapse', 'row_code', v_rec.row_code, 'col_code', v_rec.col_code)
      );
    end if;
  end loop;

  return jsonb_build_object(
    'monitoring_suspended_cells', v_mon_suspended,
    'refresher_suspended_cells', v_ref_suspended,
    'inactivity_suspended_cells', v_inact_suspended,
    'total_suspended_cells', v_mon_suspended + v_ref_suspended + v_inact_suspended
  );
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
    'id', sme.id,
    'qualification_code', sme.row_code || ':' || sme.col_code || ' (' || sme.level || ')',
    'qualification_name', r.label || ' — ' || coalesce(c.group_label || ' ', '') || coalesce(c.label, sme.col_code),
    'category', r.section,
    'status', sme.status,
    'valid_from', lower(sme.valid),
    'valid_until', upper(sme.valid),
    'vessel_type_codes', r.vessel_type_iacs_codes,
    'flag_codes', '{}'::text[],
    'granted_by_name', private.user_display_name(sme.granted_by),
    'grant_reason', sme.grant_reason,
    'is_currently_active', (sme.status = 'active' and sme.revoked_at is null and sme.valid @> now())
  ) order by sme.created_at desc), '[]'::jsonb)
  into v_quals
  from qual.staff_matrix_entry sme
  join qual.matrix_row r on r.code = sme.row_code
  left join qual.matrix_column c on c.section = r.section and c.code = sme.col_code
  where sme.user_id = p_user_id;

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
    'activity_kind', ptl.activity_kind,
    'activity_ref', ptl.activity_ref,
    'job_description', j.description,
    'qualification_code', coalesce(ptl.matrix_row_code, ptl.qualification_code),
    'qualification_name', coalesce(mr.label, ptl.matrix_row_code, ptl.qualification_code),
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
  left join qual.matrix_row mr on mr.code = coalesce(ptl.matrix_row_code, ptl.qualification_code)
  left join survey.job j on j.id = ptl.job_id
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
    'corrective_action', mr.corrective_action,
    'eval_safety_awareness', mr.eval_safety_awareness,
    'eval_requirements_application', mr.eval_requirements_application,
    'eval_technical_capability', mr.eval_technical_capability,
    'eval_related_requirements', mr.eval_related_requirements,
    'eval_reporting_communication', mr.eval_reporting_communication,
    'conclusion_capability', mr.conclusion_capability,
    'conclusion_improvements', mr.conclusion_improvements,
    'conclusion_recommended_training', mr.conclusion_recommended_training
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
        'staff_category', cp.staff_category,
        'education_pathway', cp.education_pathway,
        'radio_4b_verified', cp.radio_4b_verified,
        'academic_qualification', cp.academic_qualification,
        'prior_maritime_years', cp.prior_maritime_years,
        'prior_ro_name', cp.prior_ro_name,
        'english_proficiency_verified', cp.english_proficiency_verified,
        'english_proficiency_note', cp.english_proficiency_note,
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
      'staff_category', 'surveyor',
      'education_pathway', null,
      'radio_4b_verified', false,
      'english_proficiency_verified', false,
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
    ), '[]'::jsonb),
    'moduleEnrollments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sme.id,
        'plan_id', sme.plan_id,
        'module_code', sme.module_code,
        'module_type', m.module_type,
        'title', m.title,
        'status', sme.status,
        'exam_date', sme.exam_date,
        'exam_score', sme.exam_score,
        'exam_method', sme.exam_method,
        'attempt_count', sme.attempt_count,
        'retraining_required', sme.retraining_required,
        'is_plan_addition', sme.is_plan_addition,
        'addition_reason', sme.addition_reason,
        'examined_by_name', case when sme.examined_by is not null then private.user_display_name(sme.examined_by) else null end,
        'examined_at', sme.examined_at,
        'tutor_confirmed_by_name', case when sme.tutor_confirmed_by is not null then private.user_display_name(sme.tutor_confirmed_by) else null end,
        'tutor_confirmed_at', sme.tutor_confirmed_at,
        'exemption_reason', sme.exemption_reason
      ) order by coalesce(sme.examined_at, sme.tutor_confirmed_at, sme.created_at) desc)
      from qual.staff_module_enrollment sme
      join qual.training_module m on m.code = sme.module_code
      where sme.user_id = p_user_id
    ), '[]'::jsonb),
    'positionHistory', coalesce((
      select jsonb_agg(jsonb_build_object(
        'job_title', jt.label_en,
        'job_family', sp.job_family,
        'grade', jt.grade,
        'unit_code', ou.code,
        'unit_name', ou.name,
        'valid_from', lower(sp.valid),
        'valid_until', upper(sp.valid),
        'is_current', (sp.valid @> now())
      ) order by lower(sp.valid) desc)
      from iam.staff_position sp
      left join iam.job_title jt on jt.code = sp.job_title_code
      left join core.org_unit ou on ou.id = sp.unit_id
      where sp.user_id = p_user_id
    ), '[]'::jsonb),
    'annualReviews', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', apr.id,
        'review_year', apr.review_year,
        'review_date', apr.review_date,
        'reviewer_name', private.user_display_name(apr.reviewer_id),
        'qualifications_maintained', apr.qualifications_maintained,
        'monitoring_evaluated', apr.monitoring_evaluated,
        'training_needs_notes', apr.training_needs_notes,
        'outcome', apr.outcome,
        'remarks', apr.remarks
      ) order by apr.review_year desc)
      from qual.annual_performance_review apr
      where apr.user_id = p_user_id
    ), '[]'::jsonb)
  );
end;
$$;

CREATE OR REPLACE FUNCTION staff_matrix_save(
    p_user_id uuid,
    p_changes jsonb,
    p_reason text,
    p_basis_type text DEFAULT 'training_and_practical',
    p_evidence_note text DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL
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
  v_is_exclusive boolean := true;
  v_radio_4b_verified boolean := false;
  v_row_section text;
begin
  -- S-1: Remove int_sysadmin from qualification matrix authority
  perform private.assert_capability('qual.matrix.save');

  if v_uid = p_user_id then
    raise exception 'four_eyes_violation: cannot modify own qualification matrix' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if p_basis_type not in ('training_and_practical', 'grandfathered', 'prior_ro_transfer', 'compliance_override') then
    raise exception 'invalid_basis_type' using errcode = '22023';
  end if;

  -- S-1: compliance_override and grandfathered must go through four-eyes privileged_change approval
  if p_basis_type in ('compliance_override', 'grandfathered') then
    raise exception 'privileged_change_required: % requires four-eyes privileged change approval', p_basis_type using errcode = '42501';
  end if;

  if p_expected_row_version is not null and exists (
    select 1 from qual.staff_matrix_entry e
     where e.user_id = p_user_id
       and e.revoked_at is null
       and e.valid @> now()
       and e.row_version <> p_expected_row_version
  ) then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;

  if p_changes is null or jsonb_typeof(p_changes) <> 'array' then
    raise exception 'changes_must_be_array' using errcode = '22023';
  end if;

  if not exists (select 1 from iam.app_user u where u.id = p_user_id and u.kind = 'internal') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  select coalesce(cp.is_exclusive, true), coalesce(cp.radio_4b_verified, false)
    into v_is_exclusive, v_radio_4b_verified
    from qual.staff_competency_profile cp
   where cp.user_id = p_user_id;

  v_is_exclusive := coalesce(v_is_exclusive, true);
  v_radio_4b_verified := coalesce(v_radio_4b_verified, false);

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

    -- RO Code Part 2 §4.2.4 & App. 2 Module 4B: statutory authorizations require exclusive surveyors,
    -- with the sole exception of Safety Radio (SR) when Module 4B qualification is verified.
    if v_level is not null and not v_is_exclusive then
      select r.section into v_row_section from qual.matrix_row r where r.code = v_row_code;
      if v_row_section = 'statutory' and not (v_row_code = 'SR' and v_radio_4b_verified) then
        raise exception 'exclusive_surveyor_required_for_statutory: non-exclusive staff may only hold SR with verified Module 4B' using errcode = '22023';
      end if;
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

CREATE OR REPLACE FUNCTION training_course_upsert(
    p_code text,
    p_title text,
    p_training_kind text,
    p_delivery_mode text DEFAULT 'classroom',
    p_duration_hours numeric DEFAULT 0,
    p_passing_score numeric DEFAULT NULL,
    p_validity_months integer DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_active boolean DEFAULT true,
    p_module_codes text[] DEFAULT NULL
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
  v_mc text;
  v_id uuid;
begin
  perform private.assert_role_in(array['int_hr', 'int_compliance', 'int_training']);

  if length(v_code) < 2 or length(v_title) < 3 then
    raise exception 'invalid_training_course' using errcode = '22023';
  end if;

  if p_training_kind not in ('theoretical', 'refresher', 'flag_briefing', 'regulatory_update') then
    raise exception 'invalid_training_kind' using errcode = '22023';
  end if;

  if p_delivery_mode not in ('classroom', 'elearning', 'external', 'blended', 'self_study', 'seminar', 'individual') then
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

  if p_module_codes is not null then
    delete from qual.module_course_map where course_code = v_code;
    foreach v_mc in array p_module_codes loop
      if btrim(v_mc) <> '' then
        insert into qual.module_course_map (module_code, course_code, is_mandatory)
        values (upper(btrim(v_mc)), v_code, true)
        on conflict do nothing;
      end if;
    end loop;
  end if;

  perform private.emit_event(
    'qual.training_course.upserted', 'success', 'training_course', v_id, null, 'Upsert training course ' || v_code,
    jsonb_build_object('code', v_code, 'title', v_title, 'training_kind', p_training_kind, 'module_codes', coalesce(p_module_codes, '{}'::text[]))
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION training_module_examine(
    p_enrollment_id uuid,
    p_exam_date date,
    p_exam_score numeric,
    p_exam_method text DEFAULT 'written',
    p_passed boolean DEFAULT true,
    p_remarks text DEFAULT NULL,
    p_short_term_eval_notes text DEFAULT NULL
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
  v_missing_prereqs text;
  v_new_status text;
  v_attempt_count int := 0;
  v_retraining_required boolean := false;
  v_has_retraining boolean := false;
  v_earliest_course_date date;
  v_latest_course_date date;
  v_total_hours numeric := 0;
  v_classroom_hours numeric := 0;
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

  if v_enr.plan_id is not null and exists (
    select 1 from qual.training_plan tp where tp.id = v_enr.plan_id and tp.status in ('draft', 'pending_approval', 'rejected', 'cancelled')
  ) then
    raise exception 'training_plan_not_approved' using errcode = '22023';
  end if;

  select coalesce(cp.is_authorized_trainer, false) into v_is_trainer
    from qual.staff_competency_profile cp
   where cp.user_id = v_uid;

  if v_role not in ('int_training', 'int_compliance') and not coalesce(v_is_trainer, false) then
    raise exception 'trainer_authority_required' using errcode = '42501';
  end if;

  if p_passed is null then
    raise exception 'exam_passed_flag_required' using errcode = '22023';
  end if;

  -- RO Code Appendix 1 A1.5.5.2.2: single resit rule — after failing allowed attempts, candidate must
  -- complete fresh verified theoretical training before another examination attempt.
  v_attempt_count := coalesce(v_enr.attempt_count, 0);
  v_retraining_required := coalesce(v_enr.retraining_required, false);
  if v_retraining_required then
    select exists (
      select 1
        from qual.module_course_map mc
        join qual.training_course tc on tc.code = mc.course_code
        join qual.staff_training_record str on str.course_id = tc.id
       where mc.module_code = v_enr.module_code
         and str.user_id = v_enr.user_id
         and str.status = 'verified'
         and str.passed is true
         and str.completed_on > coalesce(v_enr.exam_date, date '1900-01-01')
    ) into v_has_retraining;

    if not v_has_retraining then
      raise exception 'retraining_required_after_failed_resit: candidate must repeat theoretical training before re-examination' using errcode = '22023';
    end if;

    v_attempt_count := 0;
    v_retraining_required := false;
  end if;

  if p_passed is true then
    -- RO Code Appendix 2 & IACS PR 7: enforce strict prerequisite modules before examination
    select string_agg(d.prerequisite_module_code, ', ' order by d.prerequisite_module_code)
      into v_missing_prereqs
      from qual.training_module_dependency d
     where d.module_code = v_enr.module_code
       and d.dependency_kind = 'strict'
       and not exists (
         select 1
           from qual.staff_module_enrollment pe
          where pe.user_id = v_enr.user_id
            and pe.module_code = d.prerequisite_module_code
            and pe.status in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')
       );

    if v_missing_prereqs is not null then
      raise exception 'prerequisite_module_incomplete: %', v_missing_prereqs using errcode = '22023';
    end if;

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

    if p_exam_score is null then
      raise exception 'exam_score_required' using errcode = '22023';
    end if;
    if p_exam_score < v_mod.min_exam_score then
      raise exception 'exam_score_below_pass_threshold' using errcode = '22023';
    end if;

    -- RO Code Appendix 1 A1.5.5.1.2: enforce maximum theoretical delivery window (e.g. 12 months for ISM auditors)
    if v_mod.max_delivery_months is not null then
      select min(str.completed_on), max(str.completed_on)
        into v_earliest_course_date, v_latest_course_date
        from qual.staff_course_enrollment sce
        join qual.staff_training_record str on str.id = sce.completed_record_id
       where sce.plan_id = v_enr.plan_id
         and sce.user_id = v_enr.user_id
         and sce.module_code = v_enr.module_code
         and str.status = 'verified';

      if v_earliest_course_date is not null
         and coalesce(p_exam_date, current_date) > (v_earliest_course_date + make_interval(months => v_mod.max_delivery_months))::date
      then
        raise exception 'max_delivery_period_exceeded: theoretical training exceeded % months', v_mod.max_delivery_months using errcode = '22023';
      end if;
    end if;

    -- RO Code Appendix 1 A1.5.5.1.3: enforce minimum classroom-based theoretical training ratio (e.g. >= 50%)
    if v_mod.min_classroom_pct is not null then
      select
        coalesce(sum(greatest(coalesce(str.duration_hours, tc.duration_hours), 0)), 0),
        coalesce(sum(
          case tc.delivery_mode
            when 'classroom' then greatest(coalesce(str.duration_hours, tc.duration_hours), 0)
            when 'seminar'   then greatest(coalesce(str.duration_hours, tc.duration_hours), 0)
            when 'blended'   then greatest(coalesce(str.duration_hours, tc.duration_hours), 0) * 0.5
            else 0
          end
        ), 0)
        into v_total_hours, v_classroom_hours
        from qual.staff_course_enrollment sce
        join qual.training_course tc on tc.code = sce.course_code
        left join qual.staff_training_record str on str.id = sce.completed_record_id
       where sce.plan_id = v_enr.plan_id
         and sce.user_id = v_enr.user_id
         and sce.module_code = v_enr.module_code
         and sce.status = 'completed';

      if v_total_hours > 0 and ((v_classroom_hours / v_total_hours) * 100.0) < v_mod.min_classroom_pct then
        raise exception 'min_classroom_ratio_not_met: classroom hours below required % percent', v_mod.min_classroom_pct using errcode = '22023';
      end if;
    end if;

    v_attempt_count := v_attempt_count + 1;
    v_retraining_required := false;
    v_new_status := 'examined_passed';
  else
    v_attempt_count := v_attempt_count + 1;
    if v_mod.max_exam_attempts is not null and v_attempt_count >= v_mod.max_exam_attempts then
      v_retraining_required := true;
    end if;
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
         exam_remarks = nullif(trim(coalesce(p_remarks, '')), ''),
         attempt_count = v_attempt_count,
         retraining_required = v_retraining_required,
         short_term_eval_notes = coalesce(nullif(trim(coalesce(p_short_term_eval_notes, '')), ''), short_term_eval_notes)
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
      'prepared_by', v_plan.prepared_by,
      'prepared_by_name', private.user_display_name(v_plan.prepared_by),
      'approved_by', v_plan.approved_by,
      'approved_by_name', case when v_plan.approved_by is not null then private.user_display_name(v_plan.approved_by) else null end,
      'approved_at', v_plan.approved_at,
      'rejection_reason', v_plan.rejection_reason,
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
        'recommended_by', t.recommended_by,
        'recommended_by_name', case when t.recommended_by is not null then private.user_display_name(t.recommended_by) else null end,
        'recommended_at', t.recommended_at,
        'recommendation_notes', t.recommendation_notes,
        'granted_by', t.granted_by,
        'granted_by_name', case when t.granted_by is not null then private.user_display_name(t.granted_by) else null end,
        'granted_at', t.granted_at,
        'current_matrix_level', (
          select sme.level
            from qual.staff_matrix_entry sme
           where sme.user_id = v_plan.user_id
             and sme.row_code = t.row_code
             and sme.col_code = t.col_code
             and sme.status = 'active'
             and sme.revoked_at is null
             and sme.valid @> now()
           order by sme.created_at desc
           limit 1
        ),
        'trainee_granted_at', (
          select sme.created_at
            from qual.staff_matrix_entry sme
           where sme.user_id = v_plan.user_id
             and sme.row_code = t.row_code
             and sme.col_code = t.col_code
             and sme.level = 'T'
             and sme.status = 'active'
             and sme.revoked_at is null
             and sme.valid @> now()
           order by sme.created_at desc
           limit 1
        )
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
        'evaluation_criteria', m.evaluation_criteria,
        'prerequisite_codes', coalesce((
          select array_agg(d.prerequisite_module_code order by d.prerequisite_module_code)
            from qual.training_module_dependency d
           where d.module_code = m.code
             and d.dependency_kind = 'strict'
        ), '{}'::text[]),
        'min_exam_score', m.min_exam_score,
        'min_practical_count', m.min_practical_count,
        'status', e.status,
        'exam_date', e.exam_date,
        'exam_score', e.exam_score,
        'exam_method', e.exam_method,
        'examined_by_name', case when e.examined_by is not null then private.user_display_name(e.examined_by) else null end,
        'examined_at', e.examined_at,
        'exam_remarks', e.exam_remarks,
        'attempt_count', e.attempt_count,
        'retraining_required', e.retraining_required,
        'is_plan_addition', e.is_plan_addition,
        'addition_reason', e.addition_reason,
        'tutor_confirmed_by_name', case when e.tutor_confirmed_by is not null then private.user_display_name(e.tutor_confirmed_by) else null end,
        'tutor_confirmed_at', e.tutor_confirmed_at,
        'tutor_remarks', e.tutor_remarks,
        'short_term_eval_notes', e.short_term_eval_notes,
        'exemption_reason', e.exemption_reason,
        'exemption_requested_by', e.exemption_requested_by,
        'exemption_requested_by_name', case when e.exemption_requested_by is not null then private.user_display_name(e.exemption_requested_by) else null end,
        'exemption_requested_at', e.exemption_requested_at,
        'exempted_by_name', case when e.exempted_by is not null then private.user_display_name(e.exempted_by) else null end,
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
  v_radio_4b_verified boolean := false;
  v_staff_category text := 'surveyor';
  v_entry_verified_at timestamptz;
  v_english_verified boolean := false;
  v_valid_until timestamptz;
  v_entry_id uuid;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance']);

  select * into v_target from qual.training_plan_target where id = p_target_id for update;
  if not found then
    raise exception 'training_plan_target_not_found' using errcode = 'P0002';
  end if;

  select * into v_plan from qual.training_plan where id = v_target.plan_id for update;
  if v_plan.status in ('draft', 'pending_approval', 'rejected', 'cancelled') then
    raise exception 'training_plan_not_approved' using errcode = '22023';
  end if;
  if v_uid = v_plan.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;
  if v_target.status <> 'recommended' or v_target.recommended_by is null then
    raise exception 'target_recommendation_required' using errcode = '22023';
  end if;
  if v_uid = v_target.recommended_by then
    raise exception 'four_eyes_violation: approver must differ from recommender' using errcode = '42501';
  end if;

  select * into v_row from qual.matrix_row where code = v_target.row_code;

  select coalesce(cp.is_exclusive, true),
         coalesce(cp.radio_4b_verified, false),
         coalesce(cp.staff_category, 'surveyor'),
         cp.entry_verified_at,
         coalesce(cp.english_proficiency_verified, false)
    into v_is_exclusive, v_radio_4b_verified, v_staff_category, v_entry_verified_at, v_english_verified
    from qual.staff_competency_profile cp
   where cp.user_id = v_plan.user_id;

  -- RO Code Part 2 §4.2.4 & App. 2 Module 4B: statutory scopes require exclusive surveyors;
  -- non-exclusive exception applies strictly to Safety Radio (SR) with verified Module 4B.
  if v_row.section = 'statutory' and not coalesce(v_is_exclusive, true)
     and not (v_row.code = 'SR' and coalesce(v_radio_4b_verified, false)) then
    raise exception 'exclusive_surveyor_required_for_statutory' using errcode = '22023';
  end if;

  -- RO Code Part 2 §4.2.5 & App. 1 A1.2: verify formal entry education & English proficiency before independent Q/L grant
  if v_target.target_level in ('Q', 'L')
     and coalesce(v_staff_category, 'surveyor') <> 'support'
     and (v_entry_verified_at is null or not coalesce(v_english_verified, false)) then
    raise exception 'entry_qualification_unverified: formal education and English proficiency must be verified before Q/L grant' using errcode = '22023';
  end if;

  select count(*)::int into v_incomplete
    from qual.staff_module_enrollment e
    join qual.training_module m on m.code = e.module_code
   where e.plan_id = v_plan.id
     and (v_target.target_level in ('Q', 'L') or m.module_type = 'T')
     and (
       (m.is_general and v_plan.plan_kind = 'onboarding')
       or exists (
         select 1 from qual.matrix_row_module_map mm
          where mm.row_code = v_target.row_code
            and mm.col_code in ('*', v_target.col_code)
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

GRANT EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid, p_eval_safety_awareness text, p_eval_requirements_application text, p_eval_technical_capability text, p_eval_related_requirements text, p_eval_reporting_communication text, p_conclusion_capability text, p_conclusion_improvements text, p_conclusion_recommended_training text) TO int_auditor;

GRANT EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid, p_eval_safety_awareness text, p_eval_requirements_application text, p_eval_technical_capability text, p_eval_related_requirements text, p_eval_reporting_communication text, p_conclusion_capability text, p_conclusion_improvements text, p_conclusion_recommended_training text) TO int_compliance;

GRANT EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid, p_eval_safety_awareness text, p_eval_requirements_application text, p_eval_technical_capability text, p_eval_related_requirements text, p_eval_reporting_communication text, p_conclusion_capability text, p_conclusion_improvements text, p_conclusion_recommended_training text) TO int_hr;

GRANT EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid, p_eval_safety_awareness text, p_eval_requirements_application text, p_eval_technical_capability text, p_eval_related_requirements text, p_eval_reporting_communication text, p_conclusion_capability text, p_conclusion_improvements text, p_conclusion_recommended_training text) TO int_manager;

GRANT EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid, p_eval_safety_awareness text, p_eval_requirements_application text, p_eval_technical_capability text, p_eval_related_requirements text, p_eval_reporting_communication text, p_conclusion_capability text, p_conclusion_improvements text, p_conclusion_recommended_training text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid, p_eval_safety_awareness text, p_eval_requirements_application text, p_eval_technical_capability text, p_eval_related_requirements text, p_eval_reporting_communication text, p_conclusion_capability text, p_conclusion_improvements text, p_conclusion_recommended_training text) TO int_training;

GRANT EXECUTE ON FUNCTION annual_performance_review_record(p_user_id uuid, p_review_year integer, p_review_date date, p_qualifications_maintained boolean, p_monitoring_evaluated boolean, p_outcome text, p_training_needs_notes text, p_remarks text) TO int_compliance;

GRANT EXECUTE ON FUNCTION annual_performance_review_record(p_user_id uuid, p_review_year integer, p_review_date date, p_qualifications_maintained boolean, p_monitoring_evaluated boolean, p_outcome text, p_training_needs_notes text, p_remarks text) TO int_hr;

GRANT EXECUTE ON FUNCTION annual_performance_review_record(p_user_id uuid, p_review_year integer, p_review_date date, p_qualifications_maintained boolean, p_monitoring_evaluated boolean, p_outcome text, p_training_needs_notes text, p_remarks text) TO int_manager;

GRANT EXECUTE ON FUNCTION annual_performance_review_record(p_user_id uuid, p_review_year integer, p_review_date date, p_qualifications_maintained boolean, p_monitoring_evaluated boolean, p_outcome text, p_training_needs_notes text, p_remarks text) TO int_training;

GRANT EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean, p_activity_kind text, p_activity_ref text, p_module_code text, p_plan_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean, p_activity_kind text, p_activity_ref text, p_module_code text, p_plan_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean, p_activity_kind text, p_activity_ref text, p_module_code text, p_plan_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean, p_activity_kind text, p_activity_ref text, p_module_code text, p_plan_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean, p_activity_kind text, p_activity_ref text, p_module_code text, p_plan_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean, p_activity_kind text, p_activity_ref text, p_module_code text, p_plan_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean, p_activity_kind text, p_activity_ref text, p_module_code text, p_plan_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text, p_english_proficiency_verified boolean, p_english_proficiency_note text, p_staff_category text, p_education_pathway text, p_radio_4b_verified boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text, p_english_proficiency_verified boolean, p_english_proficiency_note text, p_staff_category text, p_education_pathway text, p_radio_4b_verified boolean) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text, p_english_proficiency_verified boolean, p_english_proficiency_note text, p_staff_category text, p_education_pathway text, p_radio_4b_verified boolean) TO int_training;

GRANT EXECUTE ON FUNCTION training_module_upsert(p_code text, p_module_type text, p_title text, p_description text, p_ro_code_ref text, p_is_general boolean, p_min_exam_score numeric, p_min_practical_count integer, p_course_codes text[], p_matrix_row_codes text[], p_reason text, p_evaluation_criteria text, p_prerequisite_module_codes text[], p_learning_objectives text, p_training_scope text, p_max_delivery_months integer, p_min_classroom_pct numeric, p_max_exam_attempts integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_module_upsert(p_code text, p_module_type text, p_title text, p_description text, p_ro_code_ref text, p_is_general boolean, p_min_exam_score numeric, p_min_practical_count integer, p_course_codes text[], p_matrix_row_codes text[], p_reason text, p_evaluation_criteria text, p_prerequisite_module_codes text[], p_learning_objectives text, p_training_scope text, p_max_delivery_months integer, p_min_classroom_pct numeric, p_max_exam_attempts integer) TO int_training;

GRANT EXECUTE ON FUNCTION training_plan_add_module(p_plan_id uuid, p_module_code text, p_addition_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_plan_add_module(p_plan_id uuid, p_module_code text, p_addition_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION training_plan_add_module(p_plan_id uuid, p_module_code text, p_addition_reason text) TO int_training;

GRANT SELECT ON TABLE activity_monitoring_records TO int_auditor;

GRANT SELECT ON TABLE activity_monitoring_records TO int_compliance;

GRANT SELECT ON TABLE activity_monitoring_records TO int_coordinator;

GRANT SELECT ON TABLE activity_monitoring_records TO int_finance;

GRANT SELECT ON TABLE activity_monitoring_records TO int_hr;

GRANT SELECT ON TABLE activity_monitoring_records TO int_manager;

GRANT SELECT ON TABLE activity_monitoring_records TO int_surveyor;

GRANT SELECT ON TABLE activity_monitoring_records TO int_sysadmin;

GRANT SELECT ON TABLE activity_monitoring_records TO int_training;

GRANT SELECT ON TABLE activity_monitoring_records TO int_viewer;

GRANT SELECT ON TABLE annual_performance_reviews TO int_auditor;

GRANT SELECT ON TABLE annual_performance_reviews TO int_compliance;

GRANT SELECT ON TABLE annual_performance_reviews TO int_coordinator;

GRANT SELECT ON TABLE annual_performance_reviews TO int_finance;

GRANT SELECT ON TABLE annual_performance_reviews TO int_hr;

GRANT SELECT ON TABLE annual_performance_reviews TO int_manager;

GRANT SELECT ON TABLE annual_performance_reviews TO int_surveyor;

GRANT SELECT ON TABLE annual_performance_reviews TO int_sysadmin;

GRANT SELECT ON TABLE annual_performance_reviews TO int_training;

GRANT SELECT ON TABLE annual_performance_reviews TO int_viewer;

GRANT SELECT ON TABLE practical_training_logs TO int_auditor;

GRANT SELECT ON TABLE practical_training_logs TO int_compliance;

GRANT SELECT ON TABLE practical_training_logs TO int_coordinator;

GRANT SELECT ON TABLE practical_training_logs TO int_finance;

GRANT SELECT ON TABLE practical_training_logs TO int_hr;

GRANT SELECT ON TABLE practical_training_logs TO int_manager;

GRANT SELECT ON TABLE practical_training_logs TO int_surveyor;

GRANT SELECT ON TABLE practical_training_logs TO int_sysadmin;

GRANT SELECT ON TABLE practical_training_logs TO int_training;

GRANT SELECT ON TABLE practical_training_logs TO int_viewer;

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
