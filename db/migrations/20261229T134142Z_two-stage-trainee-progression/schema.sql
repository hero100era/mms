-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

CREATE OR REPLACE FUNCTION refresh_training_plan_targets(
    p_plan_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_plan qual.training_plan;
  v_actor_id uuid;
  v_target record;
  v_entry_id uuid;
begin
  if p_plan_id is null then
    return;
  end if;

  select * into v_plan from qual.training_plan where id = p_plan_id;
  if not found then
    return;
  end if;

  -- Mark targets ready_for_grant once all required modules for their target_level are complete.
  -- Targets at level 'T' (Trainee) require only Theoretical (T) modules; 'Q'/'L' require both T and P.
  update qual.training_plan_target t
     set status = 'ready_for_grant'
   where t.plan_id = p_plan_id
     and t.status = 'in_progress'
     and not exists (
       with recursive req_mods(code) as (
         select mm.module_code
           from qual.matrix_row_module_map mm
           join qual.training_module m on m.code = mm.module_code
          where mm.row_code = t.row_code
            and mm.col_code in ('*', t.col_code)
            and (t.target_level in ('Q', 'L') or m.module_type = 'T')
         union
         select m.code
           from qual.training_module m
           join qual.training_plan tp on tp.id = t.plan_id
          where m.active
            and m.is_general
            and tp.plan_kind = 'onboarding'
            and (t.target_level in ('Q', 'L') or m.module_type = 'T')
         union
         select d.prerequisite_module_code
           from qual.training_module_dependency d
           join req_mods rm on rm.code = d.module_code
           join qual.training_module pm on pm.code = d.prerequisite_module_code
          where d.dependency_kind = 'strict'
            and (t.target_level in ('Q', 'L') or pm.module_type = 'T')
       )
       select 1
         from qual.staff_module_enrollment e
        where e.plan_id = p_plan_id
          and e.module_code in (select code from req_mods)
          and e.status not in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')
     );

  -- RO Code / IACS PR 7 two-stage progression (Stage 1: Theoretical T -> Trainee T):
  -- For active plans targeting Q or L, once all required Theoretical (T) modules for a target
  -- are complete, automatically assign Trainee ('T') on the qualification matrix if no active
  -- or suspended matrix entry currently exists for that cell (never downgrades existing Q or L).
  if v_plan.status <> 'active' then
    return;
  end if;

  v_actor_id := coalesce(nullif(private.uid(), v_plan.user_id), v_plan.approved_by, v_plan.prepared_by);
  if v_actor_id is null or v_actor_id = v_plan.user_id then
    return;
  end if;

  for v_target in
    select t.id, t.row_code, t.col_code, t.target_level
      from qual.training_plan_target t
     where t.plan_id = p_plan_id
       and t.target_level in ('Q', 'L')
       and t.status in ('in_progress', 'ready_for_grant', 'recommended')
       and not exists (
         select 1
           from qual.staff_matrix_entry sme
          where sme.user_id = v_plan.user_id
            and sme.row_code = t.row_code
            and sme.col_code = t.col_code
            and sme.revoked_at is null
            and sme.valid @> now()
       )
       and exists (
         with recursive req_t_mods(code) as (
           select mm.module_code
             from qual.matrix_row_module_map mm
             join qual.training_module m on m.code = mm.module_code
            where mm.row_code = t.row_code
              and mm.col_code in ('*', t.col_code)
              and m.module_type = 'T'
           union
           select m.code
             from qual.training_module m
            where m.active
              and m.is_general
              and v_plan.plan_kind = 'onboarding'
              and m.module_type = 'T'
           union
           select d.prerequisite_module_code
             from qual.training_module_dependency d
             join req_t_mods rm on rm.code = d.module_code
             join qual.training_module pm on pm.code = d.prerequisite_module_code
            where d.dependency_kind = 'strict'
              and pm.module_type = 'T'
         )
         select 1
           from qual.staff_module_enrollment e
          where e.plan_id = p_plan_id
            and e.module_code in (select code from req_t_mods)
       )
       and not exists (
         with recursive req_t_mods(code) as (
           select mm.module_code
             from qual.matrix_row_module_map mm
             join qual.training_module m on m.code = mm.module_code
            where mm.row_code = t.row_code
              and mm.col_code in ('*', t.col_code)
              and m.module_type = 'T'
           union
           select m.code
             from qual.training_module m
            where m.active
              and m.is_general
              and v_plan.plan_kind = 'onboarding'
              and m.module_type = 'T'
           union
           select d.prerequisite_module_code
             from qual.training_module_dependency d
             join req_t_mods rm on rm.code = d.module_code
             join qual.training_module pm on pm.code = d.prerequisite_module_code
            where d.dependency_kind = 'strict'
              and pm.module_type = 'T'
         )
         select 1
           from qual.staff_module_enrollment e
          where e.plan_id = p_plan_id
            and e.module_code in (select code from req_t_mods)
            and e.status not in ('examined_passed', 'exempted_prior_ro')
       )
  loop
    perform private.set_change_context('Stage 1 Trainee (T) granted upon completing Theoretical (T) modules');

    insert into qual.staff_matrix_entry (
      user_id, row_code, col_code, level, status, valid,
      basis_type, evidence_note, granted_by, grant_reason, training_plan_id
    ) values (
      v_plan.user_id, v_target.row_code, v_target.col_code, 'T', 'active',
      tstzrange(now(), null, '[)'),
      'training_and_practical',
      'Stage 1 Trainee (T): Theoretical (T) modules completed for plan: ' || v_plan.title,
      v_actor_id,
      'Stage 1 Trainee (T) authorization granted upon completing required Theoretical (T) modules',
      p_plan_id
    )
    returning id into v_entry_id;

    perform private.emit_event(
      'qual.matrix.updated', 'success', 'staff_matrix_entry', v_entry_id, null,
      'Stage 1 Trainee (T) granted upon completing Theoretical (T) modules',
      jsonb_build_object(
        'plan_id', p_plan_id,
        'user_id', v_plan.user_id,
        'row_code', v_target.row_code,
        'col_code', v_target.col_code,
        'level', 'T',
        'stage', 'stage_1_trainee'
      )
    );
  end loop;
end;
$$;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION training_plan_create(
    p_user_id uuid,
    p_title text,
    p_plan_kind text DEFAULT 'onboarding',
    p_targets jsonb DEFAULT '[]',
    p_target_completion_date date DEFAULT NULL,
    p_assigned_tutor_id uuid DEFAULT NULL,
    p_notes text DEFAULT NULL,
    p_require_approval boolean DEFAULT true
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
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_manager']);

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
    case when coalesce(p_require_approval, true) then 'pending_approval' else 'active' end,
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
           (
             coalesce(p_plan_kind, 'onboarding') = 'onboarding'
             and m.is_general
             and (
               m.module_type = 'T'
               or exists (
                 select 1
                   from qual.training_plan_target t
                  where t.plan_id = v_plan_id
                    and t.target_level in ('Q', 'L')
               )
             )
           )
           or exists (
             select 1
               from qual.training_plan_target t
               join qual.matrix_row_module_map mm
                 on mm.row_code = t.row_code
                and mm.col_code in ('*', t.col_code)
              where t.plan_id = v_plan_id
                and mm.module_code = m.code
                and (t.target_level in ('Q', 'L') or m.module_type = 'T')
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
         and (
           pm.module_type = 'T'
           or exists (
             select 1
               from qual.training_plan_target t
              where t.plan_id = v_plan_id
                and t.target_level in ('Q', 'L')
           )
         )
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

  if not coalesce(p_require_approval, true) then
    perform qual.sync_plan_theoretical_modules(v_plan_id, v_uid);
  end if;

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
