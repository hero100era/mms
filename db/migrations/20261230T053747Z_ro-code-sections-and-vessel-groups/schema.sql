-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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
           and (r.section = 'auditor' or r.code in ('ISM', 'ISPS', 'MLC'))
           and sme.level in ('Q', 'L'))
         or (p_action_code = 'plan.drawing.approve'
           and (r.section = 'plan_approval' or r.code like 'PA_%' or r.code = 'PLAN_APP')
           and sme.level in ('Q', 'L'))
         or (p_action_code in ('mts.report.technical_review', 'mts.condition_of_class.approve')
           and (
             (r.code = 'MTS_REV' and sme.level in ('Q', 'L'))
             or ((r.section = 'plan_approval' or r.code like 'PA_%') and sme.level in ('Q', 'L'))
             or (r.section in ('class', 'class_module', 'statutory') and sme.level = 'L')
           ))
       )
  );
$$;

-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

ALTER TABLE matrix_column DROP CONSTRAINT matrix_column_section_ck;

ALTER TABLE qual.matrix_column
ADD CONSTRAINT matrix_column_section_ck CHECK (section IN ('class'::text, 'class_module'::text, 'statutory'::text, 'auditor'::text, 'plan_approval'::text, 'technical'::text)) NOT VALID;

ALTER TABLE qual.matrix_column VALIDATE CONSTRAINT matrix_column_section_ck;

ALTER TABLE matrix_row DROP CONSTRAINT matrix_row_section_ck;

ALTER TABLE qual.matrix_row
ADD CONSTRAINT matrix_row_section_ck CHECK (section IN ('class'::text, 'class_module'::text, 'statutory'::text, 'auditor'::text, 'plan_approval'::text, 'technical'::text)) NOT VALID;

ALTER TABLE qual.matrix_row VALIDATE CONSTRAINT matrix_row_section_ck;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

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
           when (r.section = 'auditor' or r.code in ('ISM', 'ISPS', 'MLC')) and sme.level in ('Q', 'L') then array['audit_trail.report.release']
           when (r.section = 'plan_approval' or r.code like 'PA_%' or r.code = 'PLAN_APP') and sme.level in ('Q', 'L') then array['plan.drawing.approve']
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
