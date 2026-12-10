-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

CREATE TABLE IF NOT EXISTS training_module_dependency (
    module_code text,
    prerequisite_module_code text,
    dependency_kind text DEFAULT 'strict' NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    CONSTRAINT training_module_dependency_pk PRIMARY KEY (module_code, prerequisite_module_code),
    CONSTRAINT training_module_dependency_mod_fk FOREIGN KEY (module_code) REFERENCES training_module (code) ON DELETE CASCADE,
    CONSTRAINT training_module_dependency_pre_fk FOREIGN KEY (prerequisite_module_code) REFERENCES training_module (code) ON DELETE CASCADE,
    CONSTRAINT training_module_dependency_kind_ck CHECK (dependency_kind IN ('strict'::text, 'recommended'::text)),
    CONSTRAINT training_module_dependency_no_self_ck CHECK (module_code <> prerequisite_module_code)
);

CREATE INDEX IF NOT EXISTS training_module_dependency_pre_ix ON training_module_dependency (prerequisite_module_code);

ALTER TABLE training_module_dependency ENABLE ROW LEVEL SECURITY;

CREATE POLICY training_module_dependency_read ON training_module_dependency FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE OR REPLACE FUNCTION trg_training_module_dependency_no_cycle()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SET search_path = ''
AS $$
declare
  v_has_cycle boolean;
begin
  with recursive chain(code) as (
    select new.prerequisite_module_code
    union
    select d.prerequisite_module_code
      from qual.training_module_dependency d
      join chain c on c.code = d.module_code
  )
  select exists (select 1 from chain where code = new.module_code)
    into v_has_cycle;

  if v_has_cycle then
    raise exception 'cyclic_module_dependency' using errcode = '22023';
  end if;
  return new;
end;
$$;

ALTER TABLE training_module_dependency
ADD CONSTRAINT training_module_dependency_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

CREATE OR REPLACE TRIGGER training_module_dependency_no_cycle
    BEFORE INSERT OR UPDATE ON training_module_dependency
    FOR EACH ROW
    EXECUTE FUNCTION trg_training_module_dependency_no_cycle();

REVOKE EXECUTE ON FUNCTION trg_training_module_dependency_no_cycle() FROM PUBLIC;

ALTER TABLE matrix_row
ADD COLUMN inactivity_limit_months integer CONSTRAINT matrix_row_inactivity_ck CHECK (inactivity_limit_months IS NULL OR inactivity_limit_months >= 6 AND inactivity_limit_months <= 60);

ALTER TABLE matrix_row_module_map ADD COLUMN col_code text DEFAULT '*' NOT NULL;

ALTER TABLE matrix_row_module_map DROP CONSTRAINT matrix_row_module_map_pk;

ALTER TABLE matrix_row_module_map
ADD CONSTRAINT matrix_row_module_map_pk PRIMARY KEY (row_code, col_code, module_code);

ALTER TABLE staff_competency_profile ADD COLUMN english_proficiency_verified boolean DEFAULT false NOT NULL;

ALTER TABLE staff_competency_profile ADD COLUMN english_proficiency_note text;

ALTER TABLE staff_module_enrollment ADD COLUMN short_term_eval_notes text;

ALTER TABLE staff_module_enrollment
ADD COLUMN exempted_by uuid CONSTRAINT staff_module_enrollment_exempt_by_fk REFERENCES iam.app_user (id);

ALTER TABLE staff_module_enrollment ADD COLUMN exempted_at timestamptz;

ALTER TABLE qual.staff_module_enrollment
ADD CONSTRAINT staff_module_enrollment_exempt_four_eyes_ck CHECK (exempted_by IS NULL OR exempted_by <> user_id) NOT VALID;

ALTER TABLE qual.staff_module_enrollment VALIDATE CONSTRAINT staff_module_enrollment_exempt_four_eyes_ck;

ALTER TABLE training_module ADD COLUMN evaluation_criteria text;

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
       with recursive req_mods(code) as (
         select mm.module_code
           from qual.matrix_row_module_map mm
          where mm.row_code = t.row_code
            and mm.col_code in ('*', t.col_code)
         union
         select m.code
           from qual.training_module m
           join qual.training_plan tp on tp.id = t.plan_id
          where m.active and m.is_general and tp.plan_kind = 'onboarding'
         union
         select d.prerequisite_module_code
           from qual.training_module_dependency d
           join req_mods rm on rm.code = d.module_code
          where d.dependency_kind = 'strict'
       )
       select 1
         from qual.staff_module_enrollment e
        where e.plan_id = p_plan_id
          and e.module_code in (select code from req_mods)
          and e.status not in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')
     );
end;
$$;

GRANT SELECT ON TABLE training_module_dependency TO int_auditor;

GRANT SELECT ON TABLE training_module_dependency TO int_compliance;

GRANT SELECT ON TABLE training_module_dependency TO int_coordinator;

GRANT SELECT ON TABLE training_module_dependency TO int_finance;

GRANT SELECT ON TABLE training_module_dependency TO int_hr;

GRANT SELECT ON TABLE training_module_dependency TO int_manager;

GRANT SELECT ON TABLE training_module_dependency TO int_surveyor;

GRANT SELECT ON TABLE training_module_dependency TO int_sysadmin;

GRANT SELECT ON TABLE training_module_dependency TO int_training;

GRANT SELECT ON TABLE training_module_dependency TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION training_module_upsert(p_code text, p_module_type text, p_title text, p_description text, p_ro_code_ref text, p_is_general boolean, p_min_exam_score numeric, p_min_practical_count integer, p_course_codes text[], p_matrix_row_codes text[], p_reason text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text) FROM int_hr;

REVOKE EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text) FROM int_training;

REVOKE EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text) FROM int_training;

REVOKE EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text) FROM int_training;

REVOKE EXECUTE ON FUNCTION training_module_upsert(p_code text, p_module_type text, p_title text, p_description text, p_ro_code_ref text, p_is_general boolean, p_min_exam_score numeric, p_min_practical_count integer, p_course_codes text[], p_matrix_row_codes text[], p_reason text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION training_module_upsert(p_code text, p_module_type text, p_title text, p_description text, p_ro_code_ref text, p_is_general boolean, p_min_exam_score numeric, p_min_practical_count integer, p_course_codes text[], p_matrix_row_codes text[], p_reason text) FROM int_training;

DROP FUNCTION IF EXISTS training_module_upsert(text, text, text, text, text, boolean, numeric, integer, text[], text[], text);

DROP FUNCTION IF EXISTS training_module_tutor_confirm(uuid, text);

DROP FUNCTION IF EXISTS training_module_examine(uuid, date, numeric, text, boolean, text);

DROP FUNCTION IF EXISTS staff_competency_profile_upsert(uuid, boolean, text, numeric, text, boolean, boolean, boolean, boolean, integer, integer, text, text);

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
    p_english_proficiency_note text DEFAULT NULL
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
    english_proficiency_verified, english_proficiency_note,
    entry_verified_at, entry_verified_by,
    is_authorized_trainer, is_authorized_tutor, is_authorized_monitor,
    monitoring_interval_months, grace_period_months, notes
  ) values (
    p_user_id,
    coalesce(p_is_exclusive, true),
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

CREATE OR REPLACE FUNCTION training_module_credit_prior_experience(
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
  if v_role not in ('int_training', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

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
      insert into qual.matrix_row_module_map (row_code, col_code, module_code, min_target_level)
      values (upper(trim(v_rc)), '*', v_code, 'Q')
      on conflict do nothing;
    end if;
  end loop;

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

CREATE OR REPLACE VIEW qual_training_module_dependencies WITH (security_invoker=true) AS
 SELECT d.module_code,
    m.title AS module_title,
    m.module_type,
    d.prerequisite_module_code,
    pm.title AS prerequisite_title,
    pm.module_type AS prerequisite_type,
    d.dependency_kind
   FROM qual.training_module_dependency d
     JOIN qual.training_module m ON m.code = d.module_code
     JOIN qual.training_module pm ON pm.code = d.prerequisite_module_code
  ORDER BY d.module_code, d.prerequisite_module_code;

REVOKE EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text, p_english_proficiency_verified boolean, p_english_proficiency_note text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_module_credit_prior_experience(p_enrollment_id uuid, p_exemption_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text, p_short_term_eval_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text, p_short_term_eval_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_module_upsert(p_code text, p_module_type text, p_title text, p_description text, p_ro_code_ref text, p_is_general boolean, p_min_exam_score numeric, p_min_practical_count integer, p_course_codes text[], p_matrix_row_codes text[], p_reason text, p_evaluation_criteria text, p_prerequisite_module_codes text[]) FROM PUBLIC;

DROP VIEW IF EXISTS qual_training_modules RESTRICT;

CREATE OR REPLACE VIEW qual_training_modules WITH (security_invoker=true) AS
 SELECT code,
    module_type,
    title,
    description,
    ro_code_ref,
    evaluation_criteria,
    is_general,
    min_exam_score,
    min_practical_count,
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

GRANT EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text, p_english_proficiency_verified boolean, p_english_proficiency_note text) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text, p_english_proficiency_verified boolean, p_english_proficiency_note text) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_competency_profile_upsert(p_user_id uuid, p_is_exclusive boolean, p_academic_qualification text, p_prior_maritime_years numeric, p_prior_ro_name text, p_verify_entry boolean, p_is_authorized_trainer boolean, p_is_authorized_tutor boolean, p_is_authorized_monitor boolean, p_monitoring_interval_months integer, p_grace_period_months integer, p_notes text, p_reason text, p_english_proficiency_verified boolean, p_english_proficiency_note text) TO int_training;

GRANT EXECUTE ON FUNCTION training_module_credit_prior_experience(p_enrollment_id uuid, p_exemption_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_module_credit_prior_experience(p_enrollment_id uuid, p_exemption_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text, p_short_term_eval_notes text) TO int_auditor;

GRANT EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text, p_short_term_eval_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text, p_short_term_eval_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text, p_short_term_eval_notes text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION training_module_examine(p_enrollment_id uuid, p_exam_date date, p_exam_score numeric, p_exam_method text, p_passed boolean, p_remarks text, p_short_term_eval_notes text) TO int_training;

GRANT EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text, p_short_term_eval_notes text) TO int_auditor;

GRANT EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text, p_short_term_eval_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text, p_short_term_eval_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text, p_short_term_eval_notes text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION training_module_tutor_confirm(p_enrollment_id uuid, p_remarks text, p_short_term_eval_notes text) TO int_training;

GRANT EXECUTE ON FUNCTION training_module_upsert(p_code text, p_module_type text, p_title text, p_description text, p_ro_code_ref text, p_is_general boolean, p_min_exam_score numeric, p_min_practical_count integer, p_course_codes text[], p_matrix_row_codes text[], p_reason text, p_evaluation_criteria text, p_prerequisite_module_codes text[]) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_module_upsert(p_code text, p_module_type text, p_title text, p_description text, p_ro_code_ref text, p_is_general boolean, p_min_exam_score numeric, p_min_practical_count integer, p_course_codes text[], p_matrix_row_codes text[], p_reason text, p_evaluation_criteria text, p_prerequisite_module_codes text[]) TO int_training;

GRANT SELECT ON TABLE qual_training_module_dependencies TO int_auditor;

GRANT SELECT ON TABLE qual_training_module_dependencies TO int_compliance;

GRANT SELECT ON TABLE qual_training_module_dependencies TO int_coordinator;

GRANT SELECT ON TABLE qual_training_module_dependencies TO int_finance;

GRANT SELECT ON TABLE qual_training_module_dependencies TO int_hr;

GRANT SELECT ON TABLE qual_training_module_dependencies TO int_manager;

GRANT SELECT ON TABLE qual_training_module_dependencies TO int_surveyor;

GRANT SELECT ON TABLE qual_training_module_dependencies TO int_sysadmin;

GRANT SELECT ON TABLE qual_training_module_dependencies TO int_training;

GRANT SELECT ON TABLE qual_training_module_dependencies TO int_viewer;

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

