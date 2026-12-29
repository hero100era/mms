-- =============================================================================
-- Phase 6: Four-Eyes Workflow RPCs & RO Code Appendix 2 Curriculum Catalog APIs
-- =============================================================================

-- 1. Four-Eyes Training Plan Approval / Rejection
create function api.training_plan_approve(
  p_plan_id uuid,
  p_notes text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_plan qual.training_plan;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_manager']);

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

  perform qual.sync_plan_theoretical_modules(p_plan_id, v_uid);

  perform private.emit_event(
    'qual.plan.approved', 'success', 'training_plan', p_plan_id, null,
    coalesce(nullif(trim(p_notes), ''), 'Approved training plan'),
    jsonb_build_object('user_id', v_plan.user_id, 'prepared_by', v_plan.prepared_by)
  );

  return 'active';
end;
$$;

revoke all on function api.training_plan_approve(uuid, text) from public;
grant execute on function api.training_plan_approve(uuid, text) to
  int_training, int_compliance, int_manager;

create function api.training_plan_reject(
  p_plan_id uuid,
  p_reason text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_plan qual.training_plan;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_manager']);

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

revoke all on function api.training_plan_reject(uuid, text) from public;
grant execute on function api.training_plan_reject(uuid, text) to
  int_training, int_compliance, int_manager;

-- 2. Two-Step Four-Eyes Prior-RO Experience Credit (IACS PR 7 §5.5)
create function api.training_module_credit_request(
  p_enrollment_id uuid,
  p_exemption_reason text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_enr qual.staff_module_enrollment;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_manager']);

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

revoke all on function api.training_module_credit_request(uuid, text) from public;
grant execute on function api.training_module_credit_request(uuid, text) to
  int_training, int_compliance, int_manager;

create function api.training_module_credit_approve(
  p_enrollment_id uuid,
  p_approval_notes text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_enr qual.staff_module_enrollment;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance']);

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

revoke all on function api.training_module_credit_approve(uuid, text) from public;
grant execute on function api.training_module_credit_approve(uuid, text) to
  int_training, int_compliance;

-- 3. Four-Eyes Qualification Target Recommendation (Step 1 before independent training_plan_grant_target)
create function api.training_plan_recommend_target(
  p_target_id uuid,
  p_notes text default 'All T and P modules verified; recommended for qualification grant'
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_target qual.training_plan_target;
  v_plan qual.training_plan;
  v_incomplete int := 0;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_manager', 'int_surveyor']);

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

revoke all on function api.training_plan_recommend_target(uuid, text) from public;
grant execute on function api.training_plan_recommend_target(uuid, text) to
  int_training, int_compliance, int_manager, int_surveyor;

-- 4. Four-Eyes Activity Monitoring Review & Sign-Off
create function api.activity_monitoring_record_review(
  p_record_id uuid,
  p_review_status text,
  p_review_notes text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_rec qual.activity_monitoring_record;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_manager']);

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

revoke all on function api.activity_monitoring_record_review(uuid, text, text) from public;
grant execute on function api.activity_monitoring_record_review(uuid, text, text) to
  int_training, int_compliance, int_manager;

-- 5. Four-Eyes Remedial Case Reinstatement Proposal (Step 1 before independent remedial_case_reinstate)
create function api.remedial_case_propose_reinstatement(
  p_case_id uuid,
  p_proposal_notes text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_case qual.remedial_case;
  v_pending int := 0;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance']);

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

revoke all on function api.remedial_case_propose_reinstatement(uuid, text) from public;
grant execute on function api.remedial_case_propose_reinstatement(uuid, text) to
  int_training, int_compliance;

-- 6. Curriculum Admin RPCs: Prerequisite Dependencies, Row/Col Mappings & Live Path Preview
create function api.training_module_dependency_upsert(
  p_module_code text,
  p_prerequisite_module_code text,
  p_dependency_kind text default 'strict',
  p_reason text default 'Updated RO Code Appendix 2 module dependency'
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_mod text := upper(trim(coalesce(p_module_code, '')));
  v_pre text := upper(trim(coalesce(p_prerequisite_module_code, '')));
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_hr', 'int_sysadmin']);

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

revoke all on function api.training_module_dependency_upsert(text, text, text, text) from public;
grant execute on function api.training_module_dependency_upsert(text, text, text, text) to
  int_training, int_compliance, int_hr, int_sysadmin;

create function api.training_module_dependency_delete(
  p_module_code text,
  p_prerequisite_module_code text,
  p_reason text default 'Removed RO Code Appendix 2 module dependency'
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_mod text := upper(trim(coalesce(p_module_code, '')));
  v_pre text := upper(trim(coalesce(p_prerequisite_module_code, '')));
  v_cnt int := 0;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_hr', 'int_sysadmin']);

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

revoke all on function api.training_module_dependency_delete(text, text, text) from public;
grant execute on function api.training_module_dependency_delete(text, text, text) to
  int_training, int_compliance, int_hr, int_sysadmin;

create function api.training_module_row_map_upsert(
  p_row_code text,
  p_col_code text,
  p_module_code text,
  p_reason text default 'Updated matrix row to module mapping'
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_row text := upper(trim(coalesce(p_row_code, '')));
  v_col text := coalesce(nullif(upper(trim(coalesce(p_col_code, ''))), ''), '*');
  v_mod text := upper(trim(coalesce(p_module_code, '')));
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_hr', 'int_sysadmin']);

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

revoke all on function api.training_module_row_map_upsert(text, text, text, text) from public;
grant execute on function api.training_module_row_map_upsert(text, text, text, text) to
  int_training, int_compliance, int_hr, int_sysadmin;

create function api.training_module_row_map_delete(
  p_row_code text,
  p_col_code text,
  p_module_code text,
  p_reason text default 'Removed matrix row to module mapping'
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_row text := upper(trim(coalesce(p_row_code, '')));
  v_col text := coalesce(nullif(upper(trim(coalesce(p_col_code, ''))), ''), '*');
  v_mod text := upper(trim(coalesce(p_module_code, '')));
  v_cnt int := 0;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_hr', 'int_sysadmin']);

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

revoke all on function api.training_module_row_map_delete(text, text, text, text) from public;
grant execute on function api.training_module_row_map_delete(text, text, text, text) to
  int_training, int_compliance, int_hr, int_sysadmin;

create function api.training_path_preview(
  p_row_code text,
  p_col_code text default '*'
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function api.training_path_preview(text, text) from public;
grant execute on function api.training_path_preview(text, text) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;


create function api.position_proposal_bulk_confirm(
  p_ids uuid[],
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_prop iam.position_proposal;
  v_confirmed int := 0;
  v_skipped jsonb := '[]'::jsonb;
begin
  if private.caller_role() <> 'int_hr' then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  perform private.assert_not_break_glass('hr.position.set');
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_ids is null or array_length(p_ids, 1) is null then
    raise exception 'proposal_ids_required' using errcode = '22023';
  end if;

  foreach v_id in array p_ids
  loop
    select * into v_prop from iam.position_proposal where id = v_id;
    if not found or v_prop.status <> 'pending' then
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('id', v_id, 'reason', 'not_pending'));
      continue;
    end if;
    if v_prop.job_title_code is null or v_prop.unit_id is null then
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('id', v_id, 'reason', 'incomplete_mapping'));
      continue;
    end if;
    if (v_prop.proposed_by is not null and v_prop.proposed_by = private.uid())
       or v_prop.user_id = private.uid() then
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('id', v_id, 'reason', 'sod_conflict'));
      continue;
    end if;

    perform api.position_proposal_confirm(
      v_prop.id,
      v_prop.job_title_code,
      v_prop.unit_id,
      v_prop.line_manager_id,
      p_reason
    );
    v_confirmed := v_confirmed + 1;
  end loop;

  return jsonb_build_object(
    'confirmed_count', v_confirmed,
    'skipped_count', jsonb_array_length(v_skipped),
    'skipped', v_skipped
  );
end;
$$;

revoke all on function api.position_proposal_bulk_confirm(uuid[], text) from public;
grant execute on function api.position_proposal_bulk_confirm(uuid[], text) to int_hr;
