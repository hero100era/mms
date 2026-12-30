-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION assert_authority(
    p_action_code text,
    p_amount numeric DEFAULT NULL
)
RETURNS TABLE(rule_id uuid, title text, grade integer, unit_id uuid, unit_type text)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_position record;
  v_rule record;
begin
  -- Enforce the explicit break-glass prohibition before any position lookup.
  perform private.assert_not_break_glass(p_action_code);

  select * into v_position from private.my_position();
  if not found then
    raise exception 'insufficient_authority' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'authz.denied.insufficient_authority', 'subject_kind', 'authority_rule', 'action', p_action_code, 'role', private.active_role(), 'reason', 'no_position')::text;
  end if;

  select r.id, r.min_grade, r.max_amount, r.requires_qualification
    into v_rule
    from iam.authority_rule r
   where r.action_code = p_action_code
     and r.db_role = private.active_role()
     and (r.job_family is null or r.job_family = v_position.job_family)
     and (r.unit_type is null or r.unit_type = v_position.unit_type)
     and v_position.grade >= r.min_grade
     and r.valid @> now()
     and (r.max_amount is null or (p_amount is not null and p_amount <= r.max_amount))
   order by r.min_grade desc, r.max_amount nulls first
   limit 1;

  if not found then
    raise exception 'insufficient_authority' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'authz.denied.insufficient_authority', 'subject_kind', 'authority_rule', 'org_unit_id', v_position.unit_id, 'action', p_action_code, 'role', private.active_role(), 'title', v_position.job_title_code, 'grade', v_position.grade, 'unit_type', v_position.unit_type, 'amount', p_amount)::text;
  end if;

  if v_rule.requires_qualification then
    if not private.user_has_active_qualification(private.uid(), p_action_code) then
      raise exception 'insufficient_authority' using
        errcode = '42501',
        detail = jsonb_build_object('event', 'authz.denied.insufficient_authority', 'subject_kind', 'authority_rule', 'subject_id', v_rule.id, 'org_unit_id', v_position.unit_id, 'action', p_action_code, 'role', private.active_role(), 'reason', 'qualification_required')::text;
    end if;
  end if;

  perform set_config('mms.authority_rule_id', v_rule.id::text, true);
  perform set_config('mms.authority_title', v_position.job_title_code, true);
  perform set_config('mms.authority_grade', v_position.grade::text, true);
  perform set_config('mms.authority_unit_id', v_position.unit_id::text, true);

  return query select v_rule.id, v_position.job_title_code, v_position.grade,
                      v_position.unit_id, v_position.unit_type;
end;
$$;

CREATE OR REPLACE FUNCTION explain_authority(
    p_action_code text,
    p_amount numeric DEFAULT NULL,
    p_unit_id uuid DEFAULT NULL,
    p_record_id uuid DEFAULT NULL
)
RETURNS TABLE(allowed boolean, reason_code text, action_code text, rule_id uuid, details jsonb)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_position record;
  v_rule record;
  v_role text := private.active_role();
  v_src text := private.audit_source();
  v_uid uuid := private.uid();
  v_proposal record;
  v_qual_user uuid;
begin
  -- 1. Break-glass prohibition check
  if v_src = 'break_glass' and exists (
    select 1 from iam.break_glass_forbidden_action bg where bg.action_code = p_action_code
  ) then
    return query select false, 'break_glass_forbidden'::text, p_action_code, null::uuid,
      jsonb_build_object('source', 'break_glass');
    return;
  end if;

  -- 2. Sysadmin cannot approve regulated business records
  if v_role = 'int_sysadmin' and p_action_code in (
    'survey.request.triage', 'survey.job.assign', 'survey.report.release',
    'survey.report.countersign', 'audit_trail.report.release', 'billing.credit_note.approve',
    'hr.position.set', 'qual.grant', 'qual.revoke', 'cert.issue', 'cert.cancel',
    'cert.revoke', 'compliance.record.hold'
  ) then
    return query select false, 'sysadmin_cannot_approve'::text, p_action_code, null::uuid,
      jsonb_build_object('role', v_role);
    return;
  end if;

  -- 3. Position check
  select * into v_position from private.my_position();
  if not found then
    return query select false, 'no_position'::text, p_action_code, null::uuid,
      jsonb_build_object('role', v_role);
    return;
  end if;

  -- 4. Scope check (if p_unit_id supplied)
  if p_unit_id is not null then
    if not (p_unit_id = any (private.my_units()) or p_unit_id = any (private.my_offices())) then
      return query select false, 'out_of_scope'::text, p_action_code, null::uuid,
        jsonb_build_object('unit_id', p_unit_id);
      return;
    end if;
  end if;

  -- 5. Segregation of duties checks (if p_record_id supplied)
  if p_record_id is not null then
    if p_action_code = 'hr.position.set' then
      if p_record_id = v_uid then
        return query select false, 'cannot_approve_own'::text, p_action_code, null::uuid,
          jsonb_build_object('user_id', p_record_id);
        return;
      end if;
      select proposed_by, user_id into v_proposal from iam.position_proposal where id = p_record_id;
      if found and (v_proposal.proposed_by = v_uid or v_proposal.user_id = v_uid) then
        return query select false, 'cannot_confirm_own_proposal'::text, p_action_code, null::uuid,
          jsonb_build_object('proposal_id', p_record_id);
        return;
      end if;
    elsif p_action_code = 'qual.grant' then
      if p_record_id = v_uid then
        return query select false, 'cannot_grant_self'::text, p_action_code, null::uuid,
          jsonb_build_object('user_id', p_record_id);
        return;
      end if;
    elsif p_action_code = 'qual.revoke' then
      if p_record_id = v_uid then
        return query select false, 'cannot_revoke_self'::text, p_action_code, null::uuid,
          jsonb_build_object('user_id', p_record_id);
        return;
      end if;
      select user_id into v_qual_user from qual.staff_matrix_entry where id = p_record_id;
      if found and v_qual_user = v_uid then
        return query select false, 'cannot_revoke_self'::text, p_action_code, null::uuid,
          jsonb_build_object('qualification_id', p_record_id, 'user_id', v_qual_user);
        return;
      end if;
    end if;
  end if;

  -- 6. Authority rule matching
  select r.id, r.min_grade, r.max_amount, r.requires_qualification
    into v_rule
    from iam.authority_rule r
   where r.action_code = p_action_code
     and r.db_role = v_role
     and (r.job_family is null or r.job_family = v_position.job_family)
     and (r.unit_type is null or r.unit_type = v_position.unit_type)
     and v_position.grade >= r.min_grade
     and r.valid @> now()
     and (r.max_amount is null or (p_amount is not null and p_amount <= r.max_amount))
   order by r.min_grade desc, r.max_amount nulls first
   limit 1;

  if not found then
    if not exists (select 1 from iam.authority_rule ar where ar.action_code = p_action_code and ar.db_role = v_role and ar.valid @> now()) then
      return query select false, 'rule_not_found'::text, p_action_code, null::uuid,
        jsonb_build_object('action', p_action_code, 'role', v_role);
    elsif p_amount is not null and exists (
      select 1 from iam.authority_rule ar
       where ar.action_code = p_action_code and ar.db_role = v_role and ar.valid @> now()
         and (ar.job_family is null or ar.job_family = v_position.job_family)
         and (ar.unit_type is null or ar.unit_type = v_position.unit_type)
         and v_position.grade >= ar.min_grade
         and ar.max_amount is not null and p_amount > ar.max_amount
    ) then
      return query select false, 'amount_exceeded'::text, p_action_code, null::uuid,
        jsonb_build_object('amount', p_amount);
    elsif not exists (
      select 1 from iam.authority_rule ar
       where ar.action_code = p_action_code and ar.db_role = v_role and ar.valid @> now()
         and (ar.job_family is null or ar.job_family = v_position.job_family)
         and (ar.unit_type is null or ar.unit_type = v_position.unit_type)
         and v_position.grade >= ar.min_grade
    ) then
      return query select false, 'min_grade_insufficient'::text, p_action_code, null::uuid,
        jsonb_build_object('grade', v_position.grade);
    else
      return query select false, 'position_ineligible'::text, p_action_code, null::uuid,
        jsonb_build_object('job_family', v_position.job_family, 'unit_type', v_position.unit_type);
    end if;
    return;
  end if;

  -- 7. Qualification check
  if v_rule.requires_qualification then
    if not private.user_has_active_qualification(v_uid, p_action_code) then
      return query select false, 'qualification_required'::text, p_action_code, v_rule.id,
        jsonb_build_object('action', p_action_code);
      return;
    end if;
  end if;

  -- 8. Allowed
  return query select true, 'ok'::text, p_action_code, v_rule.id,
    jsonb_build_object('title', v_position.job_title_code, 'grade', v_position.grade);
end;
$$;

CREATE OR REPLACE FUNCTION user_has_active_qualification(
    p_user_id uuid,
    p_action_code text
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select exists (
    select 1
      from qual.staff_matrix_entry sme
      join qual.matrix_row r on r.code = sme.row_code
     where sme.user_id = p_user_id
       and sme.revoked_at is null
       and sme.status = 'active'
       and sme.valid @> now()
       and (
         (p_action_code = 'survey.report.release'
           and r.section in ('class', 'class_module', 'statutory')
           and sme.level in ('Q', 'L'))
         or (p_action_code = 'survey.report.countersign'
           and r.section in ('class', 'class_module', 'statutory')
           and sme.level = 'L')
         or (p_action_code = 'audit_trail.report.release'
           and r.code in ('ISM', 'ISPS', 'MLC')
           and sme.level in ('Q', 'L'))
         or (p_action_code = 'plan.drawing.approve'
           and r.code = 'PLAN_APP'
           and sme.level in ('Q', 'L'))
         or (p_action_code = 'mts.report.technical_review'
           and r.code = 'MTS_REV'
           and sme.level in ('Q', 'L'))
         or (p_action_code = 'mts.condition_of_class.approve'
           and r.code = 'MTS_REV'
           and sme.level in ('Q', 'L'))
       )
  );
$$;

CREATE OR REPLACE FUNCTION user_has_flag_authorization(
    p_user_id uuid,
    p_flag_code text
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select exists (
    select 1
      from qual.flag_authorization fa
     where fa.user_id = p_user_id
       and fa.flag_code = upper(trim(p_flag_code))
       and fa.status = 'active'
       and fa.revoked_at is null
       and fa.valid @> now()
  );
$$;

-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

REVOKE SELECT ON TABLE qualification FROM int_auditor;

REVOKE SELECT ON TABLE qualification FROM int_compliance;

REVOKE SELECT ON TABLE qualification FROM int_coordinator;

REVOKE SELECT ON TABLE qualification FROM int_finance;

REVOKE SELECT ON TABLE qualification FROM int_hr;

REVOKE SELECT ON TABLE qualification FROM int_manager;

REVOKE SELECT ON TABLE qualification FROM int_surveyor;

REVOKE SELECT ON TABLE qualification FROM int_sysadmin;

REVOKE SELECT ON TABLE qualification FROM int_training;

REVOKE SELECT ON TABLE qualification FROM int_viewer;

REVOKE SELECT ON TABLE qualification_action FROM int_auditor;

REVOKE SELECT ON TABLE qualification_action FROM int_compliance;

REVOKE SELECT ON TABLE qualification_action FROM int_coordinator;

REVOKE SELECT ON TABLE qualification_action FROM int_finance;

REVOKE SELECT ON TABLE qualification_action FROM int_hr;

REVOKE SELECT ON TABLE qualification_action FROM int_manager;

REVOKE SELECT ON TABLE qualification_action FROM int_surveyor;

REVOKE SELECT ON TABLE qualification_action FROM int_sysadmin;

REVOKE SELECT ON TABLE qualification_action FROM int_training;

REVOKE SELECT ON TABLE qualification_action FROM int_viewer;

REVOKE SELECT ON TABLE qualification_prerequisite FROM int_auditor;

REVOKE SELECT ON TABLE qualification_prerequisite FROM int_compliance;

REVOKE SELECT ON TABLE qualification_prerequisite FROM int_coordinator;

REVOKE SELECT ON TABLE qualification_prerequisite FROM int_finance;

REVOKE SELECT ON TABLE qualification_prerequisite FROM int_hr;

REVOKE SELECT ON TABLE qualification_prerequisite FROM int_manager;

REVOKE SELECT ON TABLE qualification_prerequisite FROM int_surveyor;

REVOKE SELECT ON TABLE qualification_prerequisite FROM int_sysadmin;

REVOKE SELECT ON TABLE qualification_prerequisite FROM int_training;

REVOKE SELECT ON TABLE qualification_prerequisite FROM int_viewer;

REVOKE SELECT ON TABLE staff_qualification FROM int_auditor;

REVOKE SELECT ON TABLE staff_qualification FROM int_compliance;

REVOKE SELECT ON TABLE staff_qualification FROM int_coordinator;

REVOKE SELECT ON TABLE staff_qualification FROM int_finance;

REVOKE SELECT ON TABLE staff_qualification FROM int_hr;

REVOKE SELECT ON TABLE staff_qualification FROM int_manager;

REVOKE SELECT ON TABLE staff_qualification FROM int_surveyor;

REVOKE SELECT ON TABLE staff_qualification FROM int_sysadmin;

REVOKE SELECT ON TABLE staff_qualification FROM int_training;

REVOKE SELECT ON TABLE staff_qualification FROM int_viewer;

DROP TRIGGER IF EXISTS qualification_audit_capture ON qualification;

DROP TRIGGER IF EXISTS qualification_stamp ON qualification;

DROP TRIGGER IF EXISTS qualification_action_audit_capture ON qualification_action;

DROP TRIGGER IF EXISTS qualification_prerequisite_audit_capture ON qualification_prerequisite;

DROP TRIGGER IF EXISTS staff_qualification_audit_capture ON staff_qualification;

DROP TRIGGER IF EXISTS staff_qualification_stamp ON staff_qualification;

DROP TABLE IF EXISTS staff_qualification CASCADE;

DROP TABLE IF EXISTS qualification_prerequisite CASCADE;

DROP TABLE IF EXISTS qualification_action CASCADE;

DROP TABLE IF EXISTS qualification CASCADE;

ALTER TABLE matrix_column DROP CONSTRAINT matrix_column_section_ck;

ALTER TABLE qual.matrix_column
ADD CONSTRAINT matrix_column_section_ck CHECK (section IN ('class'::text, 'class_module'::text, 'statutory'::text, 'technical'::text)) NOT VALID;

ALTER TABLE qual.matrix_column VALIDATE CONSTRAINT matrix_column_section_ck;

ALTER TABLE matrix_row DROP CONSTRAINT matrix_row_section_ck;

ALTER TABLE qual.matrix_row
ADD CONSTRAINT matrix_row_section_ck CHECK (section IN ('class'::text, 'class_module'::text, 'statutory'::text, 'technical'::text)) NOT VALID;

ALTER TABLE qual.matrix_row VALIDATE CONSTRAINT matrix_row_section_ck;

ALTER TABLE practical_training_log ALTER COLUMN qualification_code DROP NOT NULL;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text, p_vessel_type_codes text[], p_flag_codes text[], p_enforce_prerequisites boolean, p_override_reason text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION staff_qualification_reinstate(p_id uuid, p_reason text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION staff_qualification_revoke(p_id uuid, p_reason text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION staff_qualification_suspend(p_id uuid, p_reason text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text, p_vessel_type_codes text[], p_flag_codes text[], p_enforce_prerequisites boolean, p_override_reason text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text, p_vessel_type_codes text[], p_flag_codes text[], p_enforce_prerequisites boolean, p_override_reason text) FROM int_hr;

REVOKE EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) FROM int_finance;

REVOKE EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) FROM int_hr;

REVOKE EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) FROM int_training;

REVOKE EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) FROM int_viewer;

REVOKE EXECUTE ON FUNCTION staff_qualification_reinstate(p_id uuid, p_reason text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION staff_qualification_reinstate(p_id uuid, p_reason text) FROM int_hr;

REVOKE EXECUTE ON FUNCTION staff_qualification_revoke(p_id uuid, p_reason text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION staff_qualification_revoke(p_id uuid, p_reason text) FROM int_hr;

REVOKE EXECUTE ON FUNCTION staff_qualification_suspend(p_id uuid, p_reason text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION staff_qualification_suspend(p_id uuid, p_reason text) FROM int_hr;

DROP FUNCTION IF EXISTS staff_qualification_suspend(uuid, text);

DROP FUNCTION IF EXISTS staff_qualification_revoke(uuid, text);

DROP FUNCTION IF EXISTS staff_qualification_reinstate(uuid, text);

DROP FUNCTION IF EXISTS staff_qualification_readiness(uuid, text);

DROP FUNCTION IF EXISTS staff_qualification_grant(uuid, text, timestamptz, timestamptz, text, text[], text[], boolean, text);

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

CREATE OR REPLACE VIEW practical_training_logs WITH (security_invoker=true) AS
 SELECT ptl.id,
    ptl.job_id,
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
     JOIN survey.job j ON j.id = ptl.job_id;

CREATE OR REPLACE VIEW training_courses WITH (security_invoker=true) AS
 SELECT id,
    code,
    title,
    training_kind,
    delivery_mode,
    duration_hours,
    passing_score,
    validity_months,
    description,
    active,
    COALESCE(( SELECT array_agg(DISTINCT mm.row_code ORDER BY mm.row_code) AS array_agg
           FROM qual.module_course_map mcm
             JOIN qual.matrix_row_module_map mm ON mm.module_code = mcm.module_code
          WHERE mcm.course_code = c.code), '{}'::text[]) AS prerequisite_for,
    COALESCE(( SELECT array_agg(mcm.module_code ORDER BY mcm.module_code) AS array_agg
           FROM qual.module_course_map mcm
          WHERE mcm.course_code = c.code), '{}'::text[]) AS module_codes,
    created_at,
    updated_at
   FROM qual.training_course c;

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
      sme.user_id,
      array_agg(distinct sme.row_code || ':' || sme.col_code || ':' || sme.level order by sme.row_code || ':' || sme.col_code || ':' || sme.level) as qual_codes,
      coalesce(bool_or(r.section in ('class', 'class_module', 'statutory') and sme.level in ('Q', 'L')), false) as has_survey_release,
      coalesce(bool_or(r.section in ('class', 'class_module', 'statutory') and sme.level = 'L'), false) as has_survey_countersign,
      coalesce(bool_or(r.code in ('ISM', 'ISPS', 'MLC') and sme.level in ('Q', 'L')), false) as has_audit_release,
      coalesce(bool_or(r.code = 'PLAN_APP' and sme.level in ('Q', 'L')), false) as has_plan_approve
    from qual.staff_matrix_entry sme
    join qual.matrix_row r on r.code = sme.row_code
    where sme.revoked_at is null
      and sme.status = 'active'
      and sme.valid @> now()
    group by sme.user_id
  ),
  active_flags as (
    select
      fa.user_id,
      array_agg(distinct fa.flag_code order by fa.flag_code) as flag_codes
    from qual.flag_authorization fa
    where fa.status = 'active'
      and fa.revoked_at is null
      and fa.valid @> now()
    group by fa.user_id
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

CREATE OR REPLACE FUNCTION my_qualifications()
RETURNS TABLE(qualification_code text, name text, action_codes text[], valid_from timestamptz, valid_until timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select sme.row_code || ':' || sme.col_code || ' (' || sme.level || ')',
         r.label || ' — ' || coalesce(c.group_label || ' ', '') || c.label,
         case
           when r.section in ('class', 'class_module', 'statutory') and sme.level = 'L' then array['survey.report.release', 'survey.report.countersign']
           when r.section in ('class', 'class_module', 'statutory') and sme.level = 'Q' then array['survey.report.release']
           when r.code in ('ISM', 'ISPS', 'MLC') and sme.level in ('Q', 'L') then array['audit_trail.report.release']
           when r.code = 'PLAN_APP' and sme.level in ('Q', 'L') then array['plan.drawing.approve']
           when r.code = 'MTS_REV' and sme.level in ('Q', 'L') then array['mts.report.technical_review', 'mts.condition_of_class.approve']
           else '{}'::text[]
         end,
         lower(sme.valid),
         upper(sme.valid)
    from qual.staff_matrix_entry sme
    join qual.matrix_row r on r.code = sme.row_code
    left join qual.matrix_column c on c.section = r.section and c.code = sme.col_code
   where sme.user_id = private.uid()
     and sme.valid @> now()
     and sme.revoked_at is null
     and sme.status = 'active'
   order by r.section, r.sort_order, sme.col_code;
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
  perform private.assert_capability('qual.practical.record');

  if p_competency_rating is null or p_competency_rating not in ('satisfactory', 'needs_improvement', 'unsatisfactory') then
    raise exception 'competency_rating_required: must be satisfactory, needs_improvement, or unsatisfactory' using errcode = '22023';
  end if;
  if p_role_performed is null or p_role_performed not in ('observed', 'assisted', 'led_under_supervision') then
    raise exception 'role_performed_required: must be observed, assisted, or led_under_supervision' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  -- S-2: Enforce job scope check
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'authz.denied.out_of_scope', 'subject_kind', 'survey_job', 'subject_id', p_job_id, 'role', v_role)::text;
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

  -- S-2: Require trainee and mentor to be actual participants or attendees on the job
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

  if v_job.ship_id is not null then
    select s.type_iacs into v_vessel_type from fleet.ship s where s.id = v_job.ship_id;
  end if;

  perform private.set_change_context('Practical training activity logged');

  insert into qual.practical_training_log (
    job_id, survey_line_id, qualification_code, matrix_row_code, trainee_user_id, mentor_user_id,
    activity_date, vessel_type_code, role_performed, competency_rating, remarks,
    signed_off_at, signed_off_by
  ) values (
    p_job_id,
    p_survey_line_id,
    p_qualification_code,
    p_qualification_code,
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
  perform private.assert_role_in(array['int_hr', 'int_compliance', 'int_training']);

  v_expiring_quals := '[]'::jsonb;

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

    -- C-6: Fan out one outbox row per recipient so retries never duplicate emails to earlier recipients.
    with inserted as (
      insert into core.outbox (kind, payload, enqueued_by)
      select
        'qual_expiry_reminder',
        jsonb_build_object(
          'within_days', v_days,
          'recipient', rec.email,
          'expiring_qualifications', v_expiring_quals,
          'expiring_flags', v_expiring_flags,
          'expiring_matrix_entries', v_expiring_matrix,
          'due_monitoring', v_due_monitoring,
          'total_items', v_count
        ),
        private.uid()
      from unnest(v_recipients) with ordinality as rec(email, ord)
      returning id
    )
    select id into v_outbox_id from inserted order by id desc limit 1;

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
    ), '[]'::jsonb)
  );
end;
$$;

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

GRANT SELECT ON TABLE training_courses TO int_auditor;

GRANT SELECT ON TABLE training_courses TO int_compliance;

GRANT SELECT ON TABLE training_courses TO int_coordinator;

GRANT SELECT ON TABLE training_courses TO int_finance;

GRANT SELECT ON TABLE training_courses TO int_hr;

GRANT SELECT ON TABLE training_courses TO int_manager;

GRANT SELECT ON TABLE training_courses TO int_surveyor;

GRANT SELECT ON TABLE training_courses TO int_sysadmin;

GRANT SELECT ON TABLE training_courses TO int_training;

GRANT SELECT ON TABLE training_courses TO int_viewer;
