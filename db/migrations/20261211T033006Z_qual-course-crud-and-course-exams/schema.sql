-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

CREATE OR REPLACE FUNCTION sync_plan_theoretical_modules(
    p_plan_id uuid,
    p_actor_id uuid DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_plan_status text;
  v_updated_total int := 0;
  v_pass_updated int := 0;
  v_mod record;
  v_exam_date date;
  v_exam_score numeric;
  v_examined_by uuid;
begin
  if p_plan_id is null then
    return 0;
  end if;

  select status into v_plan_status from qual.training_plan where id = p_plan_id;
  if v_plan_status is distinct from 'active' then
    return 0;
  end if;

  loop
    v_pass_updated := 0;

    for v_mod in
      select e.id as enrollment_id, e.user_id, e.module_code
        from qual.staff_module_enrollment e
        join qual.training_module m on m.code = e.module_code
       where e.plan_id = p_plan_id
         and m.module_type = 'T'
         and e.status in ('enrolled', 'in_progress', 'failed')
         and exists (
           select 1
             from qual.staff_course_enrollment sce
            where sce.plan_id = e.plan_id
              and sce.user_id = e.user_id
              and sce.module_code = e.module_code
         )
         and not exists (
           select 1
             from qual.staff_course_enrollment sce
            where sce.plan_id = e.plan_id
              and sce.user_id = e.user_id
              and sce.module_code = e.module_code
              and sce.status not in ('completed', 'waived')
         )
         and not exists (
           select 1
             from qual.training_module_dependency d
            where d.module_code = e.module_code
              and d.dependency_kind = 'strict'
              and not exists (
                select 1
                  from qual.staff_module_enrollment pe
                 where pe.user_id = e.user_id
                   and pe.module_code = d.prerequisite_module_code
                   and pe.status in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')
              )
         )
    loop
      select str.completed_on, str.exam_score, str.verified_by
        into v_exam_date, v_exam_score, v_examined_by
        from qual.staff_course_enrollment sce
        left join qual.staff_training_record str on str.id = sce.completed_record_id
       where sce.plan_id = p_plan_id
         and sce.user_id = v_mod.user_id
         and sce.module_code = v_mod.module_code
       order by str.completed_on desc nulls last, sce.completed_at desc nulls last
       limit 1;

      update qual.staff_module_enrollment
         set status = 'examined_passed',
             exam_date = coalesce(v_exam_date, current_date),
             exam_score = v_exam_score,
             exam_method = 'written',
             examined_by = coalesce(v_examined_by, p_actor_id),
             examined_at = now(),
             exam_remarks = 'Passed via verified course examination'
       where id = v_mod.enrollment_id;

      v_pass_updated := v_pass_updated + 1;
      v_updated_total := v_updated_total + 1;
    end loop;

    exit when v_pass_updated = 0;
  end loop;

  perform qual.refresh_training_plan_targets(p_plan_id);
  return v_updated_total;
end;
$$;

REVOKE EXECUTE ON FUNCTION sync_plan_theoretical_modules(p_plan_id uuid, p_actor_id uuid) FROM PUBLIC;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION training_course_upsert(p_code text, p_title text, p_training_kind text, p_delivery_mode text, p_duration_hours numeric, p_passing_score numeric, p_validity_months integer, p_description text, p_active boolean) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION training_course_upsert(p_code text, p_title text, p_training_kind text, p_delivery_mode text, p_duration_hours numeric, p_passing_score numeric, p_validity_months integer, p_description text, p_active boolean) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION training_course_upsert(p_code text, p_title text, p_training_kind text, p_delivery_mode text, p_duration_hours numeric, p_passing_score numeric, p_validity_months integer, p_description text, p_active boolean) FROM int_hr;

REVOKE EXECUTE ON FUNCTION training_course_upsert(p_code text, p_title text, p_training_kind text, p_delivery_mode text, p_duration_hours numeric, p_passing_score numeric, p_validity_months integer, p_description text, p_active boolean) FROM int_training;

DROP FUNCTION IF EXISTS training_course_upsert(text, text, text, text, numeric, numeric, integer, text, boolean);

CREATE OR REPLACE FUNCTION training_course_delete(
    p_code text
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_course qual.training_course;
  v_in_use boolean := false;
begin
  if v_role not in ('int_hr', 'int_compliance', 'int_training') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select * into v_course from qual.training_course where code = v_code for update;
  if not found then
    raise exception 'training_course_not_found' using errcode = 'P0002';
  end if;

  v_in_use := exists (select 1 from qual.staff_training_record where course_id = v_course.id)
    or exists (select 1 from qual.staff_course_enrollment where course_code = v_code)
    or exists (select 1 from qual.remedial_requirement where course_code = v_code);

  perform private.set_change_context('Delete training course ' || v_code);

  if v_in_use then
    delete from qual.module_course_map where course_code = v_code;
    update qual.training_course set active = false where id = v_course.id;

    perform private.emit_event(
      'qual.training_course.deactivated', 'success', 'training_course', v_course.id, null,
      'Deactivated referenced training course ' || v_code,
      jsonb_build_object('code', v_code, 'reason', 'historical_records_exist')
    );
    return 'deactivated';
  end if;

  delete from qual.training_course where id = v_course.id;

  perform private.emit_event(
    'qual.training_course.deleted', 'success', 'training_course', v_course.id, null,
    'Deleted training course ' || v_code,
    jsonb_build_object('code', v_code)
  );
  return 'deleted';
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

REVOKE EXECUTE ON FUNCTION training_course_delete(p_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_course_upsert(p_code text, p_title text, p_training_kind text, p_delivery_mode text, p_duration_hours numeric, p_passing_score numeric, p_validity_months integer, p_description text, p_active boolean, p_module_codes text[]) FROM PUBLIC;

DROP VIEW IF EXISTS training_courses RESTRICT;

CREATE OR REPLACE VIEW training_courses WITH (security_invoker=true) AS
 SELECT c.id,
    c.code,
    c.title,
    c.training_kind,
    c.delivery_mode,
    c.duration_hours,
    c.passing_score,
    c.validity_months,
    c.description,
    c.active,
    COALESCE(array_agg(qp.qualification_code ORDER BY qp.qualification_code) FILTER (WHERE qp.qualification_code IS NOT NULL), '{}'::text[]) AS prerequisite_for,
    COALESCE(( SELECT array_agg(mcm.module_code ORDER BY mcm.module_code) AS array_agg
           FROM qual.module_course_map mcm
          WHERE mcm.course_code = c.code), '{}'::text[]) AS module_codes,
    c.created_at,
    c.updated_at
   FROM qual.training_course c
     LEFT JOIN qual.qualification_prerequisite qp ON qp.course_id = c.id
  GROUP BY c.id, c.code, c.title, c.training_kind, c.delivery_mode, c.duration_hours, c.passing_score, c.validity_months, c.description, c.active, c.created_at, c.updated_at;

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
    case
      when v_course.passing_score is not null and p_exam_score is not null and p_exam_score < v_course.passing_score then false
      else coalesce(p_passed, true)
    end,
    nullif(btrim(p_certificate_ref), ''), nullif(btrim(p_notes), ''), 'submitted'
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
  v_course qual.training_course;
  v_target_unit uuid;
  v_event_code text;
  v_plan_id uuid;
  v_course_passed boolean := true;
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
    select * into v_course from qual.training_course where id = v_rec.course_id;
    v_course_passed := coalesce(v_rec.passed, true)
      and (v_course.passing_score is null or v_rec.exam_score is null or v_rec.exam_score >= v_course.passing_score);

    if v_course_passed then
      for v_plan_id in
        with updated as (
          update qual.staff_course_enrollment sce
             set status = 'completed',
                 completed_record_id = p_id,
                 completed_at = now()
           where sce.course_code = v_course.code
             and sce.user_id = v_rec.user_id
             and sce.status in ('enrolled', 'in_progress', 'overdue')
          returning sce.plan_id
        )
        select distinct plan_id from updated where plan_id is not null
      loop
        perform qual.sync_plan_theoretical_modules(v_plan_id, v_uid);
      end loop;
    end if;
  end if;

  v_event_code := case when p_decision = 'verified' then 'qual.training_record.verified' else 'qual.training_record.rejected' end;
  perform private.emit_event(
    v_event_code, 'success', 'staff_training_record', p_id, v_target_unit, btrim(p_reason),
    jsonb_build_object('user_id', v_rec.user_id, 'course_id', v_rec.course_id, 'decision', p_decision)
  );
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
    p_prerequisite_module_codes text[] DEFAULT '{}'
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
  if v_role not in ('int_training', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_code = '' or p_title is null or length(trim(p_title)) < 2 then
    raise exception 'invalid_training_module' using errcode = '22023';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Training module updated'));

  insert into qual.training_module (
    code, module_type, title, description, ro_code_ref, evaluation_criteria, is_general, min_exam_score, min_practical_count
  ) values (
    v_code, p_module_type, trim(p_title), nullif(trim(coalesce(p_description, '')), ''),
    nullif(trim(coalesce(p_ro_code_ref, '')), ''),
    nullif(trim(coalesce(p_evaluation_criteria, '')), ''),
    coalesce(p_is_general, false),
    coalesce(p_min_exam_score, 80.00),
    coalesce(p_min_practical_count, 0)
  )
  on conflict (code) do update set
    module_type = excluded.module_type,
    title = excluded.title,
    description = excluded.description,
    ro_code_ref = excluded.ro_code_ref,
    evaluation_criteria = coalesce(excluded.evaluation_criteria, qual.training_module.evaluation_criteria),
    is_general = excluded.is_general,
    min_exam_score = excluded.min_exam_score,
    min_practical_count = excluded.min_practical_count,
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

  perform qual.sync_plan_theoretical_modules(p_plan_id, v_uid);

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
        join qual.training_course tc on tc.code = mc.course_code and tc.active is true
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

GRANT EXECUTE ON FUNCTION training_course_delete(p_code text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_course_delete(p_code text) TO int_hr;

GRANT EXECUTE ON FUNCTION training_course_delete(p_code text) TO int_training;

GRANT EXECUTE ON FUNCTION training_course_upsert(p_code text, p_title text, p_training_kind text, p_delivery_mode text, p_duration_hours numeric, p_passing_score numeric, p_validity_months integer, p_description text, p_active boolean, p_module_codes text[]) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_course_upsert(p_code text, p_title text, p_training_kind text, p_delivery_mode text, p_duration_hours numeric, p_passing_score numeric, p_validity_months integer, p_description text, p_active boolean, p_module_codes text[]) TO int_hr;

GRANT EXECUTE ON FUNCTION training_course_upsert(p_code text, p_title text, p_training_kind text, p_delivery_mode text, p_duration_hours numeric, p_passing_score numeric, p_validity_months integer, p_description text, p_active boolean, p_module_codes text[]) TO int_training;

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
