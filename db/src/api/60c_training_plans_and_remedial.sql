-- =============================================================================
-- Phase 5: RO Code Training Plans, T/P Modules, Auto-Enrollment,
--          2-Year Monitoring + 3-Month Grace Auto-Suspension & Remedial Cases
-- =============================================================================

create view api.qual_training_modules
with (security_invoker = true) as
select
  m.code,
  m.module_type,
  m.title,
  m.description,
  m.ro_code_ref,
  m.learning_objectives,
  m.training_scope,
  m.evaluation_criteria,
  m.is_general,
  m.min_exam_score,
  m.min_practical_count,
  m.max_delivery_months,
  m.min_classroom_pct,
  m.max_exam_attempts,
  m.active,
  coalesce((
    select array_agg(mc.course_code order by mc.course_code)
      from qual.module_course_map mc
     where mc.module_code = m.code
  ), '{}'::text[]) as course_codes,
  coalesce((
    select array_agg(distinct mr.row_code order by mr.row_code)
      from qual.matrix_row_module_map mr
     where mr.module_code = m.code
  ), '{}'::text[]) as matrix_row_codes,
  coalesce((
    select array_agg(d.prerequisite_module_code order by d.prerequisite_module_code)
      from qual.training_module_dependency d
     where d.module_code = m.code
  ), '{}'::text[]) as prerequisite_codes
from qual.training_module m
order by m.module_type desc, m.is_general desc, m.code;

grant select on api.qual_training_modules to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create view api.qual_training_module_dependencies
with (security_invoker = true) as
select
  d.module_code,
  m.title as module_title,
  m.module_type,
  d.prerequisite_module_code,
  pm.title as prerequisite_title,
  pm.module_type as prerequisite_type,
  d.dependency_kind
from qual.training_module_dependency d
join qual.training_module m on m.code = d.module_code
join qual.training_module pm on pm.code = d.prerequisite_module_code
order by d.module_code, d.prerequisite_module_code;

grant select on api.qual_training_module_dependencies to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create view api.qual_matrix_row_module_maps
with (security_invoker = true) as
select
  mm.row_code,
  r.label as row_label,
  r.section,
  mm.col_code,
  mm.module_code,
  m.title as module_title,
  m.module_type
from qual.matrix_row_module_map mm
join qual.matrix_row r on r.code = mm.row_code
join qual.training_module m on m.code = mm.module_code
order by r.section, r.sort_order, mm.col_code, m.module_type desc, mm.module_code;

grant select on api.qual_matrix_row_module_maps to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create view api.qual_training_plans
with (security_invoker = true) as
select
  tp.id,
  tp.user_id,
  private.user_display_name(tp.user_id) as staff_name,
  tp.title,
  tp.plan_kind,
  tp.status,
  tp.target_completion_date,
  tp.assigned_tutor_id,
  case when tp.assigned_tutor_id is not null then private.user_display_name(tp.assigned_tutor_id) else null end as assigned_tutor_name,
  tp.prepared_by,
  private.user_display_name(tp.prepared_by) as prepared_by_name,
  tp.approved_by,
  case when tp.approved_by is not null then private.user_display_name(tp.approved_by) else null end as approved_by_name,
  tp.approved_at,
  tp.rejection_reason,
  tp.completed_at,
  tp.notes,
  tp.created_at,
  (select count(*)::int from qual.training_plan_target t where t.plan_id = tp.id) as target_count,
  (select count(*)::int from qual.training_plan_target t where t.plan_id = tp.id and t.status = 'granted') as granted_count,
  (select count(*)::int from qual.staff_module_enrollment e where e.plan_id = tp.id) as module_count,
  (select count(*)::int from qual.staff_module_enrollment e where e.plan_id = tp.id and e.status in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')) as completed_module_count
from qual.training_plan tp
order by tp.created_at desc;

grant select on api.qual_training_plans to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create view api.qual_course_enrollments
with (security_invoker = true) as
select
  sce.id,
  sce.user_id,
  private.user_display_name(sce.user_id) as staff_name,
  sce.course_code,
  tc.title as course_title,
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
  private.user_display_name(sce.enrolled_by) as enrolled_by_name,
  sce.created_at
from qual.staff_course_enrollment sce
join qual.training_course tc on tc.code = sce.course_code
order by sce.due_date nulls last, sce.created_at desc;

grant select on api.qual_course_enrollments to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create view api.qual_remedial_cases
with (security_invoker = true) as
select
  rc.id,
  rc.user_id,
  private.user_display_name(rc.user_id) as staff_name,
  rc.source_type,
  rc.job_id,
  rc.affected_row_codes,
  rc.suspend_immediately,
  rc.status,
  rc.opened_by,
  private.user_display_name(rc.opened_by) as opened_by_name,
  rc.opened_by_role,
  rc.reason,
  rc.probation_monitoring_months,
  rc.reinstatement_proposed_by,
  case when rc.reinstatement_proposed_by is not null then private.user_display_name(rc.reinstatement_proposed_by) else null end as reinstatement_proposed_by_name,
  rc.reinstatement_proposed_at,
  rc.reinstatement_proposal_notes,
  rc.closed_by,
  case when rc.closed_by is not null then private.user_display_name(rc.closed_by) else null end as closed_by_name,
  rc.closed_at,
  rc.closure_notes,
  rc.created_at,
  (select count(*)::int from qual.remedial_requirement rr where rr.case_id = rc.id) as total_requirements,
  (select count(*)::int from qual.remedial_requirement rr where rr.case_id = rc.id and rr.status = 'completed') as completed_requirements
from qual.remedial_case rc
order by rc.created_at desc;

grant select on api.qual_remedial_cases to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- 1. Surveyor RO Code Entry Profile, Exclusivity & Trainer/Tutor/Monitor Designations
create function api.staff_competency_profile_upsert(
  p_user_id uuid,
  p_is_exclusive boolean default true,
  p_academic_qualification text default null,
  p_prior_maritime_years numeric default null,
  p_prior_ro_name text default null,
  p_verify_entry boolean default false,
  p_is_authorized_trainer boolean default false,
  p_is_authorized_tutor boolean default false,
  p_is_authorized_monitor boolean default false,
  p_monitoring_interval_months int default 24,
  p_grace_period_months int default 3,
  p_notes text default null,
  p_reason text default 'Competency profile updated',
  p_english_proficiency_verified boolean default false,
  p_english_proficiency_note text default null,
  p_staff_category text default 'surveyor',
  p_education_pathway text default null,
  p_radio_4b_verified boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function api.staff_competency_profile_upsert(uuid, boolean, text, numeric, text, boolean, boolean, boolean, boolean, int, int, text, text, boolean, text, text, text, boolean) from public;
grant execute on function api.staff_competency_profile_upsert(uuid, boolean, text, numeric, text, boolean, boolean, boolean, boolean, int, int, text, text, boolean, text, text, text, boolean) to
  int_training, int_compliance, int_hr;

-- 2. Upsert RO Code T/P Training Module + course & matrix row mappings
create function api.training_module_upsert(
  p_code text,
  p_module_type text,
  p_title text,
  p_description text default null,
  p_ro_code_ref text default null,
  p_is_general boolean default false,
  p_min_exam_score numeric default 80.00,
  p_min_practical_count int default 0,
  p_course_codes text[] default null,
  p_matrix_row_codes text[] default null,
  p_reason text default 'Training module updated',
  p_evaluation_criteria text default null,
  p_prerequisite_module_codes text[] default '{}',
  p_learning_objectives text default null,
  p_training_scope text default null,
  p_max_delivery_months int default null,
  p_min_classroom_pct numeric default null,
  p_max_exam_attempts int default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function api.training_module_upsert(text, text, text, text, text, boolean, numeric, int, text[], text[], text, text, text[], text, text, int, numeric, int) from public;
grant execute on function api.training_module_upsert(text, text, text, text, text, boolean, numeric, int, text[], text[], text, text, text[], text, text, int, numeric, int) to
  int_training, int_compliance;

-- 3. Create Onboarding / Expansion Training Plan & Auto-Enroll Modules + Courses
create function api.training_plan_create(
  p_user_id uuid,
  p_title text,
  p_plan_kind text default 'onboarding',
  p_targets jsonb default '[]'::jsonb,
  p_target_completion_date date default null,
  p_assigned_tutor_id uuid default null,
  p_notes text default null,
  p_require_approval boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function api.training_plan_create(uuid, text, text, jsonb, date, uuid, text, boolean) from public;
grant execute on function api.training_plan_create(uuid, text, text, jsonb, date, uuid, text, boolean) to
  int_training, int_compliance, int_manager;

-- 4. Fetch full Training Plan detail
create function api.training_plan_get(p_plan_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function api.training_plan_get(uuid) from public;
grant execute on function api.training_plan_get(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;


-- 5. Trainer Examination of Theoretical (T) Module
create function api.training_module_examine(
  p_enrollment_id uuid,
  p_exam_date date,
  p_exam_score numeric,
  p_exam_method text default 'written',
  p_passed boolean default true,
  p_remarks text default null,
  p_short_term_eval_notes text default null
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

revoke all on function api.training_module_examine(uuid, date, numeric, text, boolean, text, text) from public;
grant execute on function api.training_module_examine(uuid, date, numeric, text, boolean, text, text) to
  int_training, int_compliance, int_manager, int_surveyor, int_auditor;

-- 6. Tutor Confirmation of Practical (P) Module
create function api.training_module_tutor_confirm(
  p_enrollment_id uuid,
  p_remarks text default null,
  p_short_term_eval_notes text default null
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

revoke all on function api.training_module_tutor_confirm(uuid, text, text) from public;
grant execute on function api.training_module_tutor_confirm(uuid, text, text) to
  int_training, int_compliance, int_manager, int_surveyor, int_auditor;

-- 6b. IACS PR 7 §5.5 & §6: Documented Prior-Experience Credit / Plan Reduction
create function api.training_module_credit_prior_experience(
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
  perform private.assert_role_in(array['int_training', 'int_compliance']);

  if p_exemption_reason is null or length(trim(p_exemption_reason)) < 5 then
    raise exception 'exemption_reason_required' using errcode = '22023';
  end if;

  select * into v_enr from qual.staff_module_enrollment where id = p_enrollment_id for update;
  if not found then
    raise exception 'module_enrollment_not_found' using errcode = 'P0002';
  end if;

  if v_uid = v_enr.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  perform private.set_change_context('IACS PR 7 §5.5 prior-experience credit: ' || trim(p_exemption_reason));

  update qual.staff_module_enrollment
     set status = 'exempted_prior_ro',
         exemption_reason = trim(p_exemption_reason),
         exempted_by = v_uid,
         exempted_at = now()
   where id = p_enrollment_id;

  -- Waive pending training_plan course enrollments for the credited module
  update qual.staff_course_enrollment
     set status = 'waived',
         completed_at = now()
   where plan_id = v_enr.plan_id
     and user_id = v_enr.user_id
     and module_code = v_enr.module_code
     and status in ('enrolled', 'overdue');

  perform qual.refresh_training_plan_targets(v_enr.plan_id);

  perform private.emit_event(
    'qual.module.prior_experience_credited', 'success', 'staff_module_enrollment', p_enrollment_id, null,
    trim(p_exemption_reason),
    jsonb_build_object(
      'user_id', v_enr.user_id,
      'module_code', v_enr.module_code,
      'plan_id', v_enr.plan_id
    )
  );

  return 'exempted_prior_ro';
end;
$$;

revoke all on function api.training_module_credit_prior_experience(uuid, text) from public;
grant execute on function api.training_module_credit_prior_experience(uuid, text) to
  int_training, int_compliance;

-- 7. Grant Qualification Matrix Target upon completed T & P modules
create function api.training_plan_grant_target(
  p_target_id uuid,
  p_reason text default 'Training plan T and P modules completed'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function api.training_plan_grant_target(uuid, text) from public;
grant execute on function api.training_plan_grant_target(uuid, text) to
  int_training, int_compliance;

-- 8. Batch-Enroll Mandatory Refresher / Regulatory Update Courses (3-month default grace)
create function api.course_enrollment_batch_assign(
  p_course_code text,
  p_enrollment_reason text default 'refresher',
  p_affected_row_codes text[] default '{}',
  p_due_date date default null,
  p_user_ids uuid[] default null
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_course_code text := upper(trim(coalesce(p_course_code, '')));
  v_due date := coalesce(p_due_date, (current_date + interval '60 days')::date);
  v_count int := 0;
  v_u record;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance']);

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

revoke all on function api.course_enrollment_batch_assign(text, text, text[], date, uuid[]) from public;
grant execute on function api.course_enrollment_batch_assign(text, text, text[], date, uuid[]) to
  int_training, int_compliance;

-- 9. Open Corrective Action / Remedial Suspension Case (HO Training & Compliance)
create function api.remedial_case_open(
  p_user_id uuid,
  p_source_type text,
  p_job_id uuid default null,
  p_affected_row_codes text[] default '{}',
  p_suspend_immediately boolean default true,
  p_reason text default null,
  p_requirements jsonb default '[]'::jsonb,
  p_probation_months int default 6
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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
  perform private.assert_role_in(array['int_training', 'int_compliance']);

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

revoke all on function api.remedial_case_open(uuid, text, uuid, text[], boolean, text, jsonb, int) from public;
grant execute on function api.remedial_case_open(uuid, text, uuid, text[], boolean, text, jsonb, int) to
  int_training, int_compliance;

-- 10. Verify completion of a Remedial Requirement
create function api.remedial_requirement_complete(
  p_requirement_id uuid,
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
  v_req qual.remedial_requirement;
  v_case qual.remedial_case;
  v_case_status text;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance']);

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

revoke all on function api.remedial_requirement_complete(uuid, text) from public;
grant execute on function api.remedial_requirement_complete(uuid, text) to
  int_training, int_compliance;

-- 11. Reinstate Qualifications & Close Remedial Case
create function api.remedial_case_reinstate(
  p_case_id uuid,
  p_closure_notes text
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_case qual.remedial_case;
  v_pending int := 0;
  v_reinstated int := 0;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance']);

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

  if v_case.status <> 'reinstatement_proposed' or v_case.reinstatement_proposed_by is null then
    raise exception 'reinstatement_proposal_required' using errcode = '22023';
  end if;
  if v_uid = v_case.reinstatement_proposed_by then
    raise exception 'four_eyes_violation: reinstater must differ from proposer' using errcode = '42501';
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

revoke all on function api.remedial_case_reinstate(uuid, text) from public;
grant execute on function api.remedial_case_reinstate(uuid, text) to
  int_training, int_compliance;

-- 12. Daily Compliance Sweep: 2-Year Monitoring + 3-Month Grace & Overdue Refresher Auto-Suspension
create function api.qual_compliance_sweep()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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
               when r.section = 'auditor' or r.code in ('ISM', 'ISPS', 'MLC') then 'audit_witness'
               when r.section = 'plan_approval' or r.code = 'PLAN_APP' or r.code like 'PA_%' then 'plan_approval_review'
               when r.section = 'materials_testing' then 'works_inspection'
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
           when r.section = 'auditor' or r.code in ('ISM', 'ISPS', 'MLC') then 'audit_witness'
           when r.section = 'plan_approval' or r.code = 'PLAN_APP' or r.code like 'PA_%' then 'plan_approval_review'
           when r.section = 'materials_testing' then 'works_inspection'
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

revoke all on function api.qual_compliance_sweep() from public;
grant execute on function api.qual_compliance_sweep() to
  worker, int_training, int_compliance;

-- 13. RO Code Appendix 1 A1.4.5: Documented addition of extra training module to an individual plan
create function api.training_plan_add_module(
  p_plan_id uuid,
  p_module_code text,
  p_addition_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function api.training_plan_add_module(uuid, text, text) from public;
grant execute on function api.training_plan_add_module(uuid, text, text) to
  int_training, int_compliance, int_manager;

-- 14. RO Code Appendix 1 A1.8.3 & A1.9.5: Annual Performance Review Verification
create view api.annual_performance_reviews
with (security_invoker = true) as
select
  apr.id,
  apr.user_id,
  private.user_display_name(apr.user_id) as staff_name,
  apr.review_year,
  apr.review_date,
  apr.reviewer_id,
  private.user_display_name(apr.reviewer_id) as reviewer_name,
  apr.qualifications_maintained,
  apr.monitoring_evaluated,
  apr.training_needs_notes,
  apr.outcome,
  apr.remarks,
  apr.created_at
from qual.annual_performance_review apr
order by apr.review_year desc, apr.review_date desc;

grant select on api.annual_performance_reviews to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function api.annual_performance_review_record(
  p_user_id uuid,
  p_review_year int,
  p_review_date date,
  p_qualifications_maintained boolean,
  p_monitoring_evaluated boolean default true,
  p_outcome text default 'continued',
  p_training_needs_notes text default null,
  p_remarks text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function api.annual_performance_review_record(uuid, int, date, boolean, boolean, text, text, text) from public;
grant execute on function api.annual_performance_review_record(uuid, int, date, boolean, boolean, text, text, text) to
  int_manager, int_training, int_compliance, int_hr;
