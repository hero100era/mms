-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

ALTER TABLE activity_monitoring_record
ADD COLUMN review_status text DEFAULT 'submitted' NOT NULL CONSTRAINT activity_monitoring_review_status_ck CHECK (review_status IN ('submitted'::text, 'verified'::text, 'remedial_opened'::text));

ALTER TABLE activity_monitoring_record
ADD COLUMN reviewed_by uuid CONSTRAINT activity_monitoring_reviewed_by_fk REFERENCES iam.app_user (id);

ALTER TABLE activity_monitoring_record ADD COLUMN reviewed_at timestamptz;

ALTER TABLE activity_monitoring_record ADD COLUMN review_notes text;

ALTER TABLE qual.activity_monitoring_record
ADD CONSTRAINT activity_monitoring_review_four_eyes_ck CHECK (reviewed_by IS NULL OR reviewed_by <> monitor_user_id AND reviewed_by <> monitored_user_id) NOT VALID;

ALTER TABLE qual.activity_monitoring_record VALIDATE CONSTRAINT activity_monitoring_review_four_eyes_ck;

ALTER TABLE remedial_case
ADD COLUMN reinstatement_proposed_by uuid CONSTRAINT remedial_case_reinst_proposed_by_fk REFERENCES iam.app_user (id);

ALTER TABLE remedial_case ADD COLUMN reinstatement_proposed_at timestamptz;

ALTER TABLE remedial_case ADD COLUMN reinstatement_proposal_notes text;

ALTER TABLE qual.remedial_case
ADD CONSTRAINT remedial_case_reinst_four_eyes_ck CHECK (closed_by IS NULL OR reinstatement_proposed_by IS NULL OR closed_by <> reinstatement_proposed_by) NOT VALID;

ALTER TABLE qual.remedial_case VALIDATE CONSTRAINT remedial_case_reinst_four_eyes_ck;

ALTER TABLE remedial_case DROP CONSTRAINT remedial_case_status_ck;

ALTER TABLE qual.remedial_case
ADD CONSTRAINT remedial_case_status_ck CHECK (status IN ('open'::text, 'ready_for_reinstatement'::text, 'reinstatement_proposed'::text, 'closed'::text)) NOT VALID;

ALTER TABLE qual.remedial_case VALIDATE CONSTRAINT remedial_case_status_ck;

ALTER TABLE staff_module_enrollment
ADD COLUMN exemption_requested_by uuid CONSTRAINT staff_module_enrollment_exempt_req_fk REFERENCES iam.app_user (id);

ALTER TABLE staff_module_enrollment ADD COLUMN exemption_requested_at timestamptz;

ALTER TABLE staff_module_enrollment
ADD COLUMN evidence_document_id uuid CONSTRAINT staff_module_enrollment_evidence_doc_fk REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE qual.staff_module_enrollment
ADD CONSTRAINT staff_module_enrollment_exempt_two_step_ck CHECK (exempted_by IS NULL OR exemption_requested_by IS NULL OR exempted_by <> exemption_requested_by) NOT VALID;

ALTER TABLE qual.staff_module_enrollment VALIDATE CONSTRAINT staff_module_enrollment_exempt_two_step_ck;

ALTER TABLE staff_module_enrollment DROP CONSTRAINT staff_module_enrollment_status_ck;

ALTER TABLE qual.staff_module_enrollment
ADD CONSTRAINT staff_module_enrollment_status_ck CHECK (status IN ('enrolled'::text, 'in_progress'::text, 'credit_requested'::text, 'examined_passed'::text, 'tutor_confirmed'::text, 'exempted_prior_ro'::text, 'failed'::text)) NOT VALID;

ALTER TABLE qual.staff_module_enrollment VALIDATE CONSTRAINT staff_module_enrollment_status_ck;

ALTER TABLE training_plan ADD COLUMN rejection_reason text;

ALTER TABLE training_plan DROP CONSTRAINT training_plan_approver_four_eyes_ck;

ALTER TABLE qual.training_plan
ADD CONSTRAINT training_plan_approver_four_eyes_ck CHECK (approved_by IS NULL OR approved_by <> user_id AND approved_by <> prepared_by) NOT VALID;

ALTER TABLE qual.training_plan VALIDATE CONSTRAINT training_plan_approver_four_eyes_ck;

ALTER TABLE training_plan DROP CONSTRAINT training_plan_status_ck;

ALTER TABLE qual.training_plan
ADD CONSTRAINT training_plan_status_ck CHECK (status IN ('draft'::text, 'pending_approval'::text, 'active'::text, 'completed'::text, 'cancelled'::text, 'rejected'::text)) NOT VALID;

ALTER TABLE qual.training_plan VALIDATE CONSTRAINT training_plan_status_ck;

ALTER TABLE training_plan_target
ADD COLUMN recommended_by uuid CONSTRAINT training_plan_target_recommended_by_fk REFERENCES iam.app_user (id);

ALTER TABLE training_plan_target ADD COLUMN recommended_at timestamptz;

ALTER TABLE training_plan_target ADD COLUMN recommendation_notes text;

ALTER TABLE qual.training_plan_target
ADD CONSTRAINT training_plan_target_four_eyes_ck CHECK (granted_by IS NULL OR recommended_by IS NULL OR granted_by <> recommended_by) NOT VALID;

ALTER TABLE qual.training_plan_target VALIDATE CONSTRAINT training_plan_target_four_eyes_ck;

ALTER TABLE training_plan_target DROP CONSTRAINT training_plan_target_status_ck;

ALTER TABLE qual.training_plan_target
ADD CONSTRAINT training_plan_target_status_ck CHECK (status IN ('in_progress'::text, 'ready_for_grant'::text, 'recommended'::text, 'granted'::text)) NOT VALID;

ALTER TABLE qual.training_plan_target VALIDATE CONSTRAINT training_plan_target_status_ck;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION training_plan_create(p_user_id uuid, p_title text, p_plan_kind text, p_targets jsonb, p_target_completion_date date, p_assigned_tutor_id uuid, p_notes text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION training_plan_create(p_user_id uuid, p_title text, p_plan_kind text, p_targets jsonb, p_target_completion_date date, p_assigned_tutor_id uuid, p_notes text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION training_plan_create(p_user_id uuid, p_title text, p_plan_kind text, p_targets jsonb, p_target_completion_date date, p_assigned_tutor_id uuid, p_notes text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION training_plan_create(p_user_id uuid, p_title text, p_plan_kind text, p_targets jsonb, p_target_completion_date date, p_assigned_tutor_id uuid, p_notes text) FROM int_training;

DROP FUNCTION IF EXISTS training_plan_create(uuid, text, text, jsonb, date, uuid, text);

CREATE OR REPLACE FUNCTION activity_monitoring_record_review(
    p_record_id uuid,
    p_review_status text,
    p_review_notes text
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
  v_rec qual.activity_monitoring_record;
begin
  if v_role not in ('int_training', 'int_compliance', 'int_manager') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if p_review_status not in ('verified', 'remedial_opened') then
    raise exception 'invalid_review_status' using errcode = '22023';
  end if;

  if p_review_notes is null or length(trim(p_review_notes)) < 5 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_rec from qual.activity_monitoring_record where id = p_record_id for update;
  if not found then
    raise exception 'monitoring_record_not_found' using errcode = 'P0002';
  end if;

  if v_uid = v_rec.monitor_user_id or v_uid = v_rec.monitored_user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  perform private.set_change_context('Reviewed activity monitoring record: ' || trim(p_review_notes));

  update qual.activity_monitoring_record
     set review_status = p_review_status,
         reviewed_by = v_uid,
         reviewed_at = now(),
         review_notes = trim(p_review_notes)
   where id = p_record_id;

  perform private.emit_event(
    'qual.monitoring.reviewed', 'success', 'activity_monitoring_record', p_record_id, null,
    trim(p_review_notes),
    jsonb_build_object('monitored_user_id', v_rec.monitored_user_id, 'monitor_user_id', v_rec.monitor_user_id, 'review_status', p_review_status)
  );

  return p_review_status;
end;
$$;

CREATE OR REPLACE FUNCTION remedial_case_propose_reinstatement(
    p_case_id uuid,
    p_proposal_notes text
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
  v_case qual.remedial_case;
  v_pending int := 0;
begin
  if v_role not in ('int_training', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if p_proposal_notes is null or length(trim(p_proposal_notes)) < 5 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_case from qual.remedial_case where id = p_case_id for update;
  if not found then
    raise exception 'remedial_case_not_found' using errcode = 'P0002';
  end if;

  if v_uid = v_case.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if v_case.status = 'closed' then
    raise exception 'remedial_case_already_closed' using errcode = '22023';
  end if;

  select count(*)::int into v_pending
    from qual.remedial_requirement
   where case_id = p_case_id and status <> 'completed';

  if v_pending > 0 then
    raise exception 'remedial_requirements_pending: %', v_pending using errcode = '22023';
  end if;

  perform private.set_change_context('Proposed remedial reinstatement: ' || trim(p_proposal_notes));

  update qual.remedial_case
     set status = 'reinstatement_proposed',
         reinstatement_proposed_by = v_uid,
         reinstatement_proposed_at = now(),
         reinstatement_proposal_notes = trim(p_proposal_notes)
   where id = p_case_id;

  perform private.emit_event(
    'qual.remedial.reinstatement_proposed', 'success', 'remedial_case', p_case_id, null,
    trim(p_proposal_notes),
    jsonb_build_object('user_id', v_case.user_id, 'affected_row_codes', v_case.affected_row_codes)
  );

  return 'reinstatement_proposed';
end;
$$;

CREATE OR REPLACE FUNCTION training_module_credit_approve(
    p_enrollment_id uuid,
    p_approval_notes text DEFAULT NULL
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
begin
  if v_role not in ('int_training', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select * into v_enr from qual.staff_module_enrollment where id = p_enrollment_id for update;
  if not found then
    raise exception 'module_enrollment_not_found' using errcode = 'P0002';
  end if;

  if v_enr.status <> 'credit_requested' then
    raise exception 'credit_not_requested' using errcode = '22023';
  end if;

  if v_uid = v_enr.user_id or (v_enr.exemption_requested_by is not null and v_uid = v_enr.exemption_requested_by) then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  perform private.set_change_context('Approved prior RO credit (PR 7 §5.5): ' || coalesce(nullif(trim(p_approval_notes), ''), v_enr.exemption_reason));

  update qual.staff_module_enrollment
     set status = 'exempted_prior_ro',
         exempted_by = v_uid,
         exempted_at = now(),
         exemption_reason = case when nullif(trim(p_approval_notes), '') is not null then v_enr.exemption_reason || ' [Approved: ' || trim(p_approval_notes) || ']' else v_enr.exemption_reason end
   where id = p_enrollment_id;

  if v_enr.plan_id is not null then
    update qual.staff_course_enrollment
       set status = 'waived',
           completed_at = now()
     where plan_id = v_enr.plan_id
       and user_id = v_enr.user_id
       and module_code = v_enr.module_code
       and status in ('enrolled', 'overdue');

    perform qual.refresh_training_plan_targets(v_enr.plan_id);
  end if;

  perform private.emit_event(
    'qual.module.prior_experience_credited', 'success', 'staff_module_enrollment', p_enrollment_id, null,
    coalesce(nullif(trim(p_approval_notes), ''), v_enr.exemption_reason),
    jsonb_build_object('user_id', v_enr.user_id, 'module_code', v_enr.module_code, 'plan_id', v_enr.plan_id, 'requested_by', v_enr.exemption_requested_by)
  );

  return 'exempted_prior_ro';
end;
$$;

CREATE OR REPLACE FUNCTION training_module_credit_request(
    p_enrollment_id uuid,
    p_exemption_reason text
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
begin
  if v_role not in ('int_training', 'int_compliance', 'int_manager') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if p_exemption_reason is null or length(trim(p_exemption_reason)) < 10 then
    raise exception 'exemption_reason_required' using errcode = '22023';
  end if;

  select * into v_enr from qual.staff_module_enrollment where id = p_enrollment_id for update;
  if not found then
    raise exception 'module_enrollment_not_found' using errcode = 'P0002';
  end if;

  if v_uid = v_enr.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  perform private.set_change_context('Prior RO credit requested (PR 7 §5.5): ' || trim(p_exemption_reason));

  update qual.staff_module_enrollment
     set status = 'credit_requested',
         exemption_reason = trim(p_exemption_reason),
         exemption_requested_by = v_uid,
         exemption_requested_at = now()
   where id = p_enrollment_id;

  perform private.emit_event(
    'qual.module.prior_experience_requested', 'success', 'staff_module_enrollment', p_enrollment_id, null,
    trim(p_exemption_reason),
    jsonb_build_object('user_id', v_enr.user_id, 'module_code', v_enr.module_code, 'plan_id', v_enr.plan_id)
  );

  return 'credit_requested';
end;
$$;

CREATE OR REPLACE FUNCTION training_module_dependency_delete(
    p_module_code text,
    p_prerequisite_module_code text,
    p_reason text DEFAULT 'Removed RO Code Appendix 2 module dependency'
)
RETURNS boolean
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_mod text := upper(trim(coalesce(p_module_code, '')));
  v_pre text := upper(trim(coalesce(p_prerequisite_module_code, '')));
  v_cnt int := 0;
begin
  if v_role not in ('int_training', 'int_compliance', 'int_hr', 'int_sysadmin') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Removed module dependency'));

  delete from qual.training_module_dependency
   where module_code = v_mod and prerequisite_module_code = v_pre;
  get diagnostics v_cnt = row_count;

  if v_cnt > 0 then
    perform private.emit_event(
      'qual.module.dependency_changed', 'success', 'training_module', null, null,
      coalesce(nullif(trim(p_reason), ''), 'Removed prerequisite'),
      jsonb_build_object('action', 'delete', 'module_code', v_mod, 'prerequisite_module_code', v_pre)
    );
  end if;

  return v_cnt > 0;
end;
$$;

CREATE OR REPLACE FUNCTION training_module_dependency_upsert(
    p_module_code text,
    p_prerequisite_module_code text,
    p_dependency_kind text DEFAULT 'strict',
    p_reason text DEFAULT 'Updated RO Code Appendix 2 module dependency'
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_mod text := upper(trim(coalesce(p_module_code, '')));
  v_pre text := upper(trim(coalesce(p_prerequisite_module_code, '')));
begin
  if v_role not in ('int_training', 'int_compliance', 'int_hr', 'int_sysadmin') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_mod = '' or v_pre = '' or v_mod = v_pre then
    raise exception 'invalid_module_dependency' using errcode = '22023';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Updated module dependency'));

  insert into qual.training_module_dependency (module_code, prerequisite_module_code, dependency_kind)
  values (v_mod, v_pre, coalesce(nullif(trim(p_dependency_kind), ''), 'strict'))
  on conflict (module_code, prerequisite_module_code) do update
    set dependency_kind = excluded.dependency_kind;

  perform private.emit_event(
    'qual.module.dependency_changed', 'success', 'training_module', null, null,
    coalesce(nullif(trim(p_reason), ''), 'Upserted prerequisite'),
    jsonb_build_object('action', 'upsert', 'module_code', v_mod, 'prerequisite_module_code', v_pre, 'dependency_kind', coalesce(p_dependency_kind, 'strict'))
  );

  return v_mod || ' -> ' || v_pre;
end;
$$;

CREATE OR REPLACE FUNCTION training_module_row_map_delete(
    p_row_code text,
    p_col_code text,
    p_module_code text,
    p_reason text DEFAULT 'Removed matrix row to module mapping'
)
RETURNS boolean
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_row text := upper(trim(coalesce(p_row_code, '')));
  v_col text := coalesce(nullif(upper(trim(coalesce(p_col_code, ''))), ''), '*');
  v_mod text := upper(trim(coalesce(p_module_code, '')));
  v_cnt int := 0;
begin
  if v_role not in ('int_training', 'int_compliance', 'int_hr', 'int_sysadmin') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Removed matrix row module mapping'));

  delete from qual.matrix_row_module_map
   where row_code = v_row and col_code = v_col and module_code = v_mod;
  get diagnostics v_cnt = row_count;

  if v_cnt > 0 then
    perform private.emit_event(
      'qual.module.mapping_changed', 'success', 'training_module', null, null,
      coalesce(nullif(trim(p_reason), ''), 'Unmapped module from matrix row'),
      jsonb_build_object('action', 'delete', 'row_code', v_row, 'col_code', v_col, 'module_code', v_mod)
    );
  end if;

  return v_cnt > 0;
end;
$$;

CREATE OR REPLACE FUNCTION training_module_row_map_upsert(
    p_row_code text,
    p_col_code text,
    p_module_code text,
    p_reason text DEFAULT 'Updated matrix row to module mapping'
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_row text := upper(trim(coalesce(p_row_code, '')));
  v_col text := coalesce(nullif(upper(trim(coalesce(p_col_code, ''))), ''), '*');
  v_mod text := upper(trim(coalesce(p_module_code, '')));
begin
  if v_role not in ('int_training', 'int_compliance', 'int_hr', 'int_sysadmin') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_row = '' or v_mod = '' then
    raise exception 'invalid_module_mapping' using errcode = '22023';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Updated matrix row module mapping'));

  insert into qual.matrix_row_module_map (row_code, col_code, module_code)
  values (v_row, v_col, v_mod)
  on conflict (row_code, col_code, module_code) do nothing;

  perform private.emit_event(
    'qual.module.mapping_changed', 'success', 'training_module', null, null,
    coalesce(nullif(trim(p_reason), ''), 'Mapped module to matrix row'),
    jsonb_build_object('action', 'upsert', 'row_code', v_row, 'col_code', v_col, 'module_code', v_mod)
  );

  return v_row || ':' || v_col || ' -> ' || v_mod;
end;
$$;

CREATE OR REPLACE FUNCTION training_path_preview(
    p_row_code text,
    p_col_code text DEFAULT '*'
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_row text := upper(trim(coalesce(p_row_code, '')));
  v_col text := coalesce(nullif(upper(trim(coalesce(p_col_code, ''))), ''), '*');
  v_modules jsonb;
  v_courses jsonb;
begin
  with recursive direct_mods as (
    select m.code
      from qual.training_module m
     where m.active and m.is_general
    union
    select mm.module_code
      from qual.matrix_row_module_map mm
      join qual.training_module m on m.code = mm.module_code
     where m.active
       and mm.row_code = v_row
       and mm.col_code in ('*', v_col)
  ),
  all_mods as (
    select code, 0 as depth from direct_mods
    union
    select d.prerequisite_module_code, am.depth + 1
      from all_mods am
      join qual.training_module_dependency d on d.module_code = am.code
      join qual.training_module pm on pm.code = d.prerequisite_module_code
     where pm.active and am.depth < 10
  ),
  dedup_mods as (
    select code, max(depth) as max_depth from all_mods group by code
  )
  select
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'code', m.code,
        'module_type', m.module_type,
        'title', m.title,
        'ro_code_ref', m.ro_code_ref,
        'is_general', m.is_general,
        'depth', dm.max_depth,
        'prerequisites', coalesce((
          select array_agg(d.prerequisite_module_code order by d.prerequisite_module_code)
            from qual.training_module_dependency d
           where d.module_code = m.code and d.dependency_kind = 'strict'
        ), '{}'::text[])
      ) order by dm.max_depth desc, m.module_type desc, m.code)
      from dedup_mods dm
      join qual.training_module m on m.code = dm.code
    ), '[]'::jsonb),
    coalesce((
      select jsonb_agg(distinct jsonb_build_object(
        'course_code', tc.code,
        'course_title', tc.title,
        'training_kind', tc.training_kind,
        'duration_hours', tc.duration_hours
      ))
      from dedup_mods dm
      join qual.module_course_map mc on mc.module_code = dm.code
      join qual.training_course tc on tc.code = mc.course_code
      where tc.active
    ), '[]'::jsonb)
  into v_modules, v_courses;

  return jsonb_build_object(
    'row_code', v_row,
    'col_code', v_col,
    'modules', v_modules,
    'courses', v_courses
  );
end;
$$;

CREATE OR REPLACE FUNCTION training_plan_approve(
    p_plan_id uuid,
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
  v_plan qual.training_plan;
begin
  if v_role not in ('int_training', 'int_compliance', 'int_manager') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select * into v_plan from qual.training_plan where id = p_plan_id for update;
  if not found then
    raise exception 'training_plan_not_found' using errcode = 'P0002';
  end if;

  if v_plan.status not in ('draft', 'pending_approval') then
    raise exception 'training_plan_not_pending_approval' using errcode = '22023';
  end if;

  if v_uid = v_plan.prepared_by or v_uid = v_plan.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_notes), ''), 'Approved training plan under four-eyes'));

  update qual.training_plan
     set status = 'active',
         approved_by = v_uid,
         approved_at = now(),
         rejection_reason = null,
         notes = case when nullif(trim(p_notes), '') is not null then coalesce(notes || E'\n', '') || 'Approval: ' || trim(p_notes) else notes end
   where id = p_plan_id;

  perform private.emit_event(
    'qual.plan.approved', 'success', 'training_plan', p_plan_id, null,
    coalesce(nullif(trim(p_notes), ''), 'Approved training plan'),
    jsonb_build_object('user_id', v_plan.user_id, 'prepared_by', v_plan.prepared_by)
  );

  return 'active';
end;
$$;

CREATE OR REPLACE FUNCTION training_plan_create(
    p_user_id uuid,
    p_title text,
    p_plan_kind text DEFAULT 'onboarding',
    p_targets jsonb DEFAULT '[]',
    p_target_completion_date date DEFAULT NULL,
    p_assigned_tutor_id uuid DEFAULT NULL,
    p_notes text DEFAULT NULL,
    p_require_approval boolean DEFAULT false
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
    p_user_id, trim(p_title), coalesce(p_plan_kind, 'onboarding'),
    case when coalesce(p_require_approval, false) then 'pending_approval' else 'active' end,
    p_target_completion_date, p_assigned_tutor_id,
    v_uid, null, null, nullif(trim(coalesce(p_notes, '')), '')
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
    with recursive direct_mods(code) as (
      select distinct m.code
        from qual.training_module m
       where m.active
         and (
           (coalesce(p_plan_kind, 'onboarding') = 'onboarding' and m.is_general)
           or exists (
             select 1
               from qual.training_plan_target t
               join qual.matrix_row_module_map mm
                 on mm.row_code = t.row_code
                and mm.col_code in ('*', t.col_code)
              where t.plan_id = v_plan_id
                and mm.module_code = m.code
           )
         )
    ),
    transitive_mods(code) as (
      select code from direct_mods
      union
      select d.prerequisite_module_code
        from qual.training_module_dependency d
        join transitive_mods tm on tm.code = d.module_code
        join qual.training_module pm on pm.code = d.prerequisite_module_code and pm.active
       where d.dependency_kind = 'strict'
    )
    select distinct m.code, m.module_type,
      exists (
        select 1
          from qual.staff_module_enrollment prev
         where prev.user_id = p_user_id
           and prev.module_code = m.code
           and prev.status in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')
      ) as already_completed
      from transitive_mods tm
      join qual.training_module m on m.code = tm.code
     order by m.module_type desc, m.code
  loop
    insert into qual.staff_module_enrollment (
      plan_id, user_id, module_code, status, exemption_reason
    ) values (
      v_plan_id, p_user_id, v_mod.code,
      case when v_mod.already_completed then 'exempted_prior_ro' else 'enrolled' end,
      case when v_mod.already_completed then 'Carried forward from prior completed module record' else null end
    )
    on conflict do nothing;
    v_enrolled_modules := v_enrolled_modules + 1;

    if v_mod.already_completed then
      continue;
    end if;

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

CREATE OR REPLACE FUNCTION training_plan_recommend_target(
    p_target_id uuid,
    p_notes text DEFAULT 'All T and P modules verified; recommended for qualification grant'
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
  v_target qual.training_plan_target;
  v_plan qual.training_plan;
  v_incomplete int := 0;
begin
  if v_role not in ('int_training', 'int_compliance', 'int_manager', 'int_surveyor') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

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

  if v_role = 'int_surveyor' and v_uid <> coalesce(v_plan.assigned_tutor_id, '00000000-0000-0000-0000-000000000000'::uuid) then
    raise exception 'insufficient_authority' using errcode = '42501';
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
            and mm.col_code in ('*', v_target.col_code)
            and mm.module_code = e.module_code
       )
     )
     and e.status not in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro');

  if v_incomplete > 0 then
    raise exception 'required_modules_incomplete: %', v_incomplete using errcode = '22023';
  end if;

  perform private.set_change_context('Recommended qualification target: ' || v_target.row_code || ':' || v_target.col_code);

  update qual.training_plan_target
     set status = 'recommended',
         recommended_by = v_uid,
         recommended_at = now(),
         recommendation_notes = nullif(trim(coalesce(p_notes, '')), '')
   where id = p_target_id;

  perform private.emit_event(
    'qual.target.recommended', 'success', 'training_plan_target', p_target_id, null,
    coalesce(nullif(trim(p_notes), ''), 'Recommended for independent grant'),
    jsonb_build_object('user_id', v_plan.user_id, 'row_code', v_target.row_code, 'col_code', v_target.col_code)
  );

  return 'recommended';
end;
$$;

CREATE OR REPLACE FUNCTION training_plan_reject(
    p_plan_id uuid,
    p_reason text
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
  v_plan qual.training_plan;
begin
  if v_role not in ('int_training', 'int_compliance', 'int_manager') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 5 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_plan from qual.training_plan where id = p_plan_id for update;
  if not found then
    raise exception 'training_plan_not_found' using errcode = 'P0002';
  end if;

  if v_plan.status not in ('draft', 'pending_approval') then
    raise exception 'training_plan_not_pending_approval' using errcode = '22023';
  end if;

  if v_uid = v_plan.prepared_by or v_uid = v_plan.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  perform private.set_change_context('Rejected training plan: ' || trim(p_reason));

  update qual.training_plan
     set status = 'rejected',
         rejection_reason = trim(p_reason)
   where id = p_plan_id;

  perform private.emit_event(
    'qual.plan.rejected', 'success', 'training_plan', p_plan_id, null,
    trim(p_reason),
    jsonb_build_object('user_id', v_plan.user_id, 'prepared_by', v_plan.prepared_by)
  );

  return 'rejected';
end;
$$;

CREATE OR REPLACE VIEW qual_matrix_row_module_maps WITH (security_invoker=true) AS
 SELECT mm.row_code,
    r.label AS row_label,
    r.section,
    mm.col_code,
    mm.module_code,
    m.title AS module_title,
    m.module_type
   FROM qual.matrix_row_module_map mm
     JOIN qual.matrix_row r ON r.code = mm.row_code
     JOIN qual.training_module m ON m.code = mm.module_code
  ORDER BY r.section, r.sort_order, mm.col_code, m.module_type DESC, mm.module_code;

REVOKE EXECUTE ON FUNCTION activity_monitoring_record_review(p_record_id uuid, p_review_status text, p_review_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION remedial_case_propose_reinstatement(p_case_id uuid, p_proposal_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_module_credit_approve(p_enrollment_id uuid, p_approval_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_module_credit_request(p_enrollment_id uuid, p_exemption_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_module_dependency_delete(p_module_code text, p_prerequisite_module_code text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_module_dependency_upsert(p_module_code text, p_prerequisite_module_code text, p_dependency_kind text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_module_row_map_delete(p_row_code text, p_col_code text, p_module_code text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_module_row_map_upsert(p_row_code text, p_col_code text, p_module_code text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_path_preview(p_row_code text, p_col_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_plan_approve(p_plan_id uuid, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_plan_create(p_user_id uuid, p_title text, p_plan_kind text, p_targets jsonb, p_target_completion_date date, p_assigned_tutor_id uuid, p_notes text, p_require_approval boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_plan_recommend_target(p_target_id uuid, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_plan_reject(p_plan_id uuid, p_reason text) FROM PUBLIC;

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
    q.name AS qualification_name,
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
     LEFT JOIN qual.qualification q ON q.code = mr.qualification_code;

DROP VIEW IF EXISTS qual_remedial_cases RESTRICT;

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
    reinstatement_proposed_by,
        CASE
            WHEN reinstatement_proposed_by IS NOT NULL THEN private.user_display_name(reinstatement_proposed_by)
            ELSE NULL::text
        END AS reinstatement_proposed_by_name,
    reinstatement_proposed_at,
    reinstatement_proposal_notes,
    closed_by,
        CASE
            WHEN closed_by IS NOT NULL THEN private.user_display_name(closed_by)
            ELSE NULL::text
        END AS closed_by_name,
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

DROP VIEW IF EXISTS qual_training_plans RESTRICT;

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
    prepared_by,
    private.user_display_name(prepared_by) AS prepared_by_name,
    approved_by,
        CASE
            WHEN approved_by IS NOT NULL THEN private.user_display_name(approved_by)
            ELSE NULL::text
        END AS approved_by_name,
    approved_at,
    rejection_reason,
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
  if v_case.reinstatement_proposed_by is not null and v_uid = v_case.reinstatement_proposed_by then
    raise exception 'four_eyes_violation: reinstatement approver must differ from proposer' using errcode = '42501';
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

  if coalesce(p_passed, true) then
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
         exam_remarks = nullif(trim(coalesce(p_remarks, '')), ''),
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

CREATE OR REPLACE FUNCTION training_module_tutor_confirm(
    p_enrollment_id uuid,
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
  v_is_tutor boolean := false;
  v_has_lead_cell boolean := false;
  v_signed_off_count int := 0;
  v_missing_prereqs text;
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

  if v_enr.plan_id is not null and exists (
    select 1 from qual.training_plan tp where tp.id = v_enr.plan_id and tp.status in ('draft', 'pending_approval', 'rejected', 'cancelled')
  ) then
    raise exception 'training_plan_not_approved' using errcode = '22023';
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

  -- RO Code Appendix 2 & IACS PR 7: enforce strict prerequisite modules (e.g. paired T-module) before Tutor P-module sign-off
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
         tutor_remarks = nullif(trim(coalesce(p_remarks, '')), ''),
         short_term_eval_notes = coalesce(nullif(trim(coalesce(p_short_term_eval_notes, '')), ''), short_term_eval_notes)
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
  if v_plan.status in ('draft', 'pending_approval', 'rejected', 'cancelled') then
    raise exception 'training_plan_not_approved' using errcode = '22023';
  end if;
  if v_uid = v_plan.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;
  if v_target.recommended_by is not null and v_uid = v_target.recommended_by then
    raise exception 'four_eyes_violation: approver must differ from recommender' using errcode = '42501';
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

GRANT EXECUTE ON FUNCTION activity_monitoring_record_review(p_record_id uuid, p_review_status text, p_review_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION activity_monitoring_record_review(p_record_id uuid, p_review_status text, p_review_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION activity_monitoring_record_review(p_record_id uuid, p_review_status text, p_review_notes text) TO int_training;

GRANT EXECUTE ON FUNCTION remedial_case_propose_reinstatement(p_case_id uuid, p_proposal_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION remedial_case_propose_reinstatement(p_case_id uuid, p_proposal_notes text) TO int_training;

GRANT EXECUTE ON FUNCTION training_module_credit_approve(p_enrollment_id uuid, p_approval_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_module_credit_approve(p_enrollment_id uuid, p_approval_notes text) TO int_training;

GRANT EXECUTE ON FUNCTION training_module_credit_request(p_enrollment_id uuid, p_exemption_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_module_credit_request(p_enrollment_id uuid, p_exemption_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION training_module_credit_request(p_enrollment_id uuid, p_exemption_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION training_module_dependency_delete(p_module_code text, p_prerequisite_module_code text, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_module_dependency_delete(p_module_code text, p_prerequisite_module_code text, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION training_module_dependency_delete(p_module_code text, p_prerequisite_module_code text, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION training_module_dependency_delete(p_module_code text, p_prerequisite_module_code text, p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION training_module_dependency_upsert(p_module_code text, p_prerequisite_module_code text, p_dependency_kind text, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_module_dependency_upsert(p_module_code text, p_prerequisite_module_code text, p_dependency_kind text, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION training_module_dependency_upsert(p_module_code text, p_prerequisite_module_code text, p_dependency_kind text, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION training_module_dependency_upsert(p_module_code text, p_prerequisite_module_code text, p_dependency_kind text, p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION training_module_row_map_delete(p_row_code text, p_col_code text, p_module_code text, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_module_row_map_delete(p_row_code text, p_col_code text, p_module_code text, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION training_module_row_map_delete(p_row_code text, p_col_code text, p_module_code text, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION training_module_row_map_delete(p_row_code text, p_col_code text, p_module_code text, p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION training_module_row_map_upsert(p_row_code text, p_col_code text, p_module_code text, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_module_row_map_upsert(p_row_code text, p_col_code text, p_module_code text, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION training_module_row_map_upsert(p_row_code text, p_col_code text, p_module_code text, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION training_module_row_map_upsert(p_row_code text, p_col_code text, p_module_code text, p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION training_path_preview(p_row_code text, p_col_code text) TO int_auditor;

GRANT EXECUTE ON FUNCTION training_path_preview(p_row_code text, p_col_code text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_path_preview(p_row_code text, p_col_code text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION training_path_preview(p_row_code text, p_col_code text) TO int_finance;

GRANT EXECUTE ON FUNCTION training_path_preview(p_row_code text, p_col_code text) TO int_hr;

GRANT EXECUTE ON FUNCTION training_path_preview(p_row_code text, p_col_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION training_path_preview(p_row_code text, p_col_code text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION training_path_preview(p_row_code text, p_col_code text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION training_path_preview(p_row_code text, p_col_code text) TO int_training;

GRANT EXECUTE ON FUNCTION training_path_preview(p_row_code text, p_col_code text) TO int_viewer;

GRANT EXECUTE ON FUNCTION training_plan_approve(p_plan_id uuid, p_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_plan_approve(p_plan_id uuid, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION training_plan_approve(p_plan_id uuid, p_notes text) TO int_training;

GRANT EXECUTE ON FUNCTION training_plan_create(p_user_id uuid, p_title text, p_plan_kind text, p_targets jsonb, p_target_completion_date date, p_assigned_tutor_id uuid, p_notes text, p_require_approval boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_plan_create(p_user_id uuid, p_title text, p_plan_kind text, p_targets jsonb, p_target_completion_date date, p_assigned_tutor_id uuid, p_notes text, p_require_approval boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION training_plan_create(p_user_id uuid, p_title text, p_plan_kind text, p_targets jsonb, p_target_completion_date date, p_assigned_tutor_id uuid, p_notes text, p_require_approval boolean) TO int_training;

GRANT EXECUTE ON FUNCTION training_plan_recommend_target(p_target_id uuid, p_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_plan_recommend_target(p_target_id uuid, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION training_plan_recommend_target(p_target_id uuid, p_notes text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION training_plan_recommend_target(p_target_id uuid, p_notes text) TO int_training;

GRANT EXECUTE ON FUNCTION training_plan_reject(p_plan_id uuid, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_plan_reject(p_plan_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION training_plan_reject(p_plan_id uuid, p_reason text) TO int_training;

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

GRANT SELECT ON TABLE qual_matrix_row_module_maps TO int_auditor;

GRANT SELECT ON TABLE qual_matrix_row_module_maps TO int_compliance;

GRANT SELECT ON TABLE qual_matrix_row_module_maps TO int_coordinator;

GRANT SELECT ON TABLE qual_matrix_row_module_maps TO int_finance;

GRANT SELECT ON TABLE qual_matrix_row_module_maps TO int_hr;

GRANT SELECT ON TABLE qual_matrix_row_module_maps TO int_manager;

GRANT SELECT ON TABLE qual_matrix_row_module_maps TO int_surveyor;

GRANT SELECT ON TABLE qual_matrix_row_module_maps TO int_sysadmin;

GRANT SELECT ON TABLE qual_matrix_row_module_maps TO int_training;

GRANT SELECT ON TABLE qual_matrix_row_module_maps TO int_viewer;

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

grant execute on function api.training_course_upsert(text, text, text, text, numeric, numeric, integer, text, boolean) to int_training;
