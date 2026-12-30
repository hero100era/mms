-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

ALTER TABLE activity_monitoring_record DROP CONSTRAINT activity_monitoring_kind_ck;

ALTER TABLE qual.activity_monitoring_record
ADD CONSTRAINT activity_monitoring_kind_ck CHECK (monitoring_kind IN ('field_survey'::text, 'audit_witness'::text, 'plan_approval_review'::text, 'works_inspection'::text, 'office_review'::text)) NOT VALID;

ALTER TABLE qual.activity_monitoring_record VALIDATE CONSTRAINT activity_monitoring_kind_ck;

ALTER TABLE matrix_column DROP CONSTRAINT matrix_column_section_ck;

ALTER TABLE qual.matrix_column
ADD CONSTRAINT matrix_column_section_ck CHECK (section IN ('class'::text, 'class_module'::text, 'statutory'::text, 'auditor'::text, 'plan_approval'::text, 'materials_testing'::text, 'technical'::text)) NOT VALID;

ALTER TABLE qual.matrix_column VALIDATE CONSTRAINT matrix_column_section_ck;

ALTER TABLE matrix_row DROP CONSTRAINT matrix_row_section_ck;

ALTER TABLE qual.matrix_row
ADD CONSTRAINT matrix_row_section_ck CHECK (section IN ('class'::text, 'class_module'::text, 'statutory'::text, 'auditor'::text, 'plan_approval'::text, 'materials_testing'::text, 'technical'::text)) NOT VALID;

ALTER TABLE qual.matrix_row VALIDATE CONSTRAINT matrix_row_section_ck;

ALTER TABLE practical_training_log DROP CONSTRAINT practical_training_log_activity_kind_ck;

ALTER TABLE qual.practical_training_log
ADD CONSTRAINT practical_training_log_activity_kind_ck CHECK (activity_kind IN ('field_survey'::text, 'plan_approval'::text, 'audit'::text, 'works_inspection'::text)) NOT VALID;

ALTER TABLE qual.practical_training_log VALIDATE CONSTRAINT practical_training_log_activity_kind_ck;

ALTER TABLE practical_training_log DROP CONSTRAINT practical_training_log_activity_ref_ck;

ALTER TABLE qual.practical_training_log
ADD CONSTRAINT practical_training_log_activity_ref_ck CHECK (activity_kind = 'field_survey'::text AND job_id IS NOT NULL OR (activity_kind IN ('plan_approval'::text, 'audit'::text, 'works_inspection'::text)) AND (job_id IS NOT NULL OR length(TRIM(BOTH FROM COALESCE(activity_ref, ''::text))) >= 3)) NOT VALID;

ALTER TABLE qual.practical_training_log VALIDATE CONSTRAINT practical_training_log_activity_ref_ck;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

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

  if v_kind not in ('field_survey', 'plan_approval', 'audit', 'works_inspection') then
    raise exception 'invalid_activity_kind: must be field_survey, plan_approval, audit, or works_inspection' using errcode = '22023';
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

  if v_kind in ('plan_approval', 'audit', 'works_inspection') and p_job_id is null and length(coalesce(v_ref, '')) < 3 then
    raise exception 'activity_ref_required: drawing/appraisal, audit, or works order reference required when job_id is null' using errcode = '22023';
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
