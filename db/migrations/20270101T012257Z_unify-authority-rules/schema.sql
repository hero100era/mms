-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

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
  perform private.assert_authority('qual.training.plan.manage');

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

CREATE OR REPLACE FUNCTION course_enrollment_batch_assign(
    p_course_code text,
    p_enrollment_reason text DEFAULT 'refresher',
    p_affected_row_codes text[] DEFAULT '{}',
    p_due_date date DEFAULT NULL,
    p_user_ids uuid[] DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_course_code text := upper(trim(coalesce(p_course_code, '')));
  v_due date := coalesce(p_due_date, (current_date + interval '60 days')::date);
  v_count int := 0;
  v_u record;
begin
  perform private.assert_authority('qual.curriculum.manage');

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

CREATE OR REPLACE FUNCTION org_unit_alias_delete(
    p_id uuid,
    p_reason text
)
RETURNS boolean
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_unit_id uuid;
begin
  if private.caller_role() <> 'int_sysadmin' then
    perform private.assert_authority('org.unit.alias.manage');
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  update core.org_unit_alias
     set active = false
   where id = p_id
     and active
  returning unit_id into v_unit_id;

  if v_unit_id is null then
    raise exception 'org_unit_alias_not_found' using errcode = 'P0002';
  end if;

  perform private.audit_event(
    'org.unit.changed', 'success', 'org_unit_alias', p_id, v_unit_id, p_reason,
    jsonb_build_object('action', 'alias_removed')
  );
  return true;
end;
$$;

CREATE OR REPLACE FUNCTION org_unit_alias_upsert(
    p_unit_id uuid,
    p_source text,
    p_external_key text,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_key text := btrim(coalesce(p_external_key, ''));
begin
  if private.caller_role() <> 'int_sysadmin' then
    perform private.assert_authority('org.unit.alias.manage');
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_key = '' then
    raise exception 'external_key_required' using errcode = '22023';
  end if;
  if p_source not in ('entra_office', 'entra_department', 'entra_extension', 'hris_code') then
    raise exception 'invalid_alias_source' using errcode = '22023';
  end if;
  if not exists (select 1 from core.org_unit where id = p_unit_id and active) then
    raise exception 'org_unit_not_found' using errcode = 'P0002';
  end if;

  update core.org_unit_alias
     set unit_id = p_unit_id
   where source = p_source
     and lower(external_key) = lower(v_key)
     and active
  returning id into v_id;

  if v_id is null then
    insert into core.org_unit_alias (unit_id, source, external_key, active)
    values (p_unit_id, p_source, v_key, true)
    returning id into v_id;
  end if;

  perform private.audit_event(
    'org.unit.changed', 'success', 'org_unit_alias', v_id, p_unit_id, p_reason,
    jsonb_build_object('source', p_source, 'external_key', v_key)
  );
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION position_proposal_bulk_confirm(
    p_ids uuid[],
    p_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_prop iam.position_proposal;
  v_confirmed int := 0;
  v_skipped jsonb := '[]'::jsonb;
begin
  perform private.assert_authority('hr.position.set');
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
  if not private.is_worker() then
    perform private.assert_authority('qual.curriculum.manage');
  end if;

  perform private.set_change_context('Automated RO Code monitoring & refresher compliance sweep');

  -- Step 1 (RO Code App. 1 A1.9.2.2): Track 2-year monitoring independently per discipline
  -- (field_survey, audit_witness, plan_approval_review) so dual-role staff must be monitored in each.
  for v_rec in
    with active_disciplines as (
      select sme.user_id,
             case
               when r.section in ('class', 'class_module', 'statutory') then 'field_survey'
               when r.section = 'auditor' or r.code in ('ISM', 'ISPS', 'MLC') then 'audit_witness'
               when r.section = 'plan_approval' or r.code like 'PA_%' then 'plan_approval_review'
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
           when r.section = 'plan_approval' or r.code like 'PA_%' then 'plan_approval_review'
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
  perform private.assert_authority('qual.catalog.manage');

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

CREATE OR REPLACE FUNCTION qual_matrix_row_upsert(
    p_code text,
    p_section text,
    p_label text,
    p_description text DEFAULT NULL,
    p_sort_order integer DEFAULT 100,
    p_vessel_type_iacs_codes text[] DEFAULT '{}',
    p_vessel_type_mms_codes text[] DEFAULT '{}',
    p_certificate_type_code text DEFAULT NULL,
    p_survey_catalog_codes text[] DEFAULT '{}',
    p_reverification_months integer DEFAULT NULL,
    p_active boolean DEFAULT true,
    p_reason text DEFAULT 'Matrix row updated'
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
begin
  if v_role <> 'int_sysadmin' then
    perform private.assert_authority('qual.curriculum.manage');
  end if;

  if v_code = '' or p_label is null or length(trim(p_label)) < 1 then
    raise exception 'invalid_matrix_row' using errcode = '22023';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  insert into qual.matrix_row (
    code, section, label, description, sort_order,
    vessel_type_iacs_codes, vessel_type_mms_codes,
    certificate_type_code, survey_catalog_codes,
    reverification_months, active
  ) values (
    v_code, p_section, trim(p_label), nullif(trim(coalesce(p_description, '')), ''),
    coalesce(p_sort_order, 100),
    coalesce(p_vessel_type_iacs_codes, '{}'),
    coalesce(p_vessel_type_mms_codes, '{}'),
    nullif(trim(coalesce(p_certificate_type_code, '')), ''),
    coalesce(p_survey_catalog_codes, '{}'),
    p_reverification_months,
    coalesce(p_active, true)
  )
  on conflict (code) do update set
    label = excluded.label,
    description = excluded.description,
    sort_order = excluded.sort_order,
    vessel_type_iacs_codes = excluded.vessel_type_iacs_codes,
    vessel_type_mms_codes = excluded.vessel_type_mms_codes,
    certificate_type_code = excluded.certificate_type_code,
    survey_catalog_codes = excluded.survey_catalog_codes,
    reverification_months = excluded.reverification_months,
    active = excluded.active;

  -- Ensure default applicable cell rules exist for all columns of this section
  insert into qual.matrix_cell_rule (row_code, section, col_code, is_applicable, min_practical_count)
  select v_code, c.section, c.code, true, 0
    from qual.matrix_column c
   where c.section = p_section
  on conflict (row_code, col_code) do nothing;

  perform private.emit_event(
    'qual.matrix_row.upserted', 'success', 'matrix_row', null, null,
    trim(p_reason),
    jsonb_build_object('code', v_code, 'section', p_section, 'label', trim(p_label))
  );

  return v_code;
end;
$$;

CREATE OR REPLACE FUNCTION remedial_case_open(
    p_user_id uuid,
    p_source_type text,
    p_job_id uuid DEFAULT NULL,
    p_affected_row_codes text[] DEFAULT '{}',
    p_suspend_immediately boolean DEFAULT true,
    p_reason text DEFAULT NULL,
    p_requirements jsonb DEFAULT '[]',
    p_probation_months integer DEFAULT 6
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
  v_case_id uuid;
  v_suspended_cells int := 0;
  v_req jsonb;
  v_req_type text;
  v_course_code text;
  v_desc text;
  v_req_count int := 0;
begin
  perform private.assert_authority('qual.remedial.manage');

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
  perform private.assert_authority('qual.remedial.manage');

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

CREATE OR REPLACE FUNCTION remedial_case_reinstate(
    p_case_id uuid,
    p_closure_notes text
)
RETURNS integer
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
  v_reinstated int := 0;
begin
  perform private.assert_authority('qual.remedial.manage');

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
  perform private.assert_authority('qual.remedial.manage');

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
  perform private.assert_authority('qual.catalog.manage');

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
  perform private.assert_authority('qual.matrix.save');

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
  perform private.assert_authority('qual.catalog.manage');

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
  perform private.assert_authority('qual.catalog.manage');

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
  perform private.assert_authority('qual.training.grant');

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
  perform private.assert_authority('qual.training.grant');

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
  if v_role <> 'int_sysadmin' then
    perform private.assert_authority('qual.catalog.manage');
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
  if v_role <> 'int_sysadmin' then
    perform private.assert_authority('qual.catalog.manage');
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
  if v_role <> 'int_sysadmin' then
    perform private.assert_authority('qual.catalog.manage');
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
  if v_role <> 'int_sysadmin' then
    perform private.assert_authority('qual.catalog.manage');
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
  perform private.assert_authority('qual.curriculum.manage');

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
  perform private.assert_authority('qual.training.plan.manage');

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
  perform private.assert_authority('qual.training.plan.manage');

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
  perform private.assert_authority('qual.training.plan.manage');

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
  perform private.assert_authority('qual.training.grant');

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
  perform private.assert_authority('qual.training.plan.manage');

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
