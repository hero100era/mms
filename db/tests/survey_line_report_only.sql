-- pgTAP tests for report-only periodical survey lines (credit_periodical = false)
-- and Gate 7k (endorsement_requires_periodical_credit)

begin;
set local search_path = public, extensions;

\i db/seed/010_core_reference.sql
\i db/seed/020_iam_reference.sql
\i db/seed/025_qual_reference.sql

select plan(13);

do $$
declare
  v_sha uuid := (select id from core.org_unit where code = 'SHA');
  v_flag text := (select code from core.flag limit 1);
  v_org uuid := 'e2000000-0000-0000-0000-000000000001';
  v_ship uuid := 'e2000000-0000-0000-0000-000000000010';
  v_mgr uuid := 'e2000000-0000-0000-0000-000000000031';
  v_lead uuid := 'e2000000-0000-0000-0000-000000000032';
  v_rev uuid := 'e2000000-0000-0000-0000-000000000033';
  v_job uuid := 'e2000000-0000-0000-0000-000000000040';
  v_report uuid := 'e2000000-0000-0000-0000-000000000050';
  v_cycle uuid := 'e2000000-0000-0000-0000-000000000060';
  v_sa uuid := 'e2000000-0000-0000-0000-000000000070';
  v_cat_scheduled int;
  v_cat_unscheduled int;
  v_cert_code text;
begin
  select id, certificate_type_code into v_cat_scheduled, v_cert_code
    from core.survey_audit_catalog
   where is_periodical is true
     and item_kind = 'survey'
     and certificate_type_code is not null
   order by id asc
   limit 1;

  if v_cert_code is null then
    select id into v_cat_scheduled
      from core.survey_audit_catalog
     where is_periodical is true and item_kind = 'survey'
     order by id asc
     limit 1;
    select code into v_cert_code from core.certificate_type order by code asc limit 1;
  end if;

  select id into v_cat_unscheduled
    from core.survey_audit_catalog
   where is_periodical is true and item_kind = 'survey' and id <> v_cat_scheduled
   order by id asc
   limit 1;

  insert into party.organization (id, name, org_type, status, responsible_office_unit_id)
  values (v_org, 'Report Only Test Co', 'company', 'active', v_sha);

  insert into fleet.ship (id, name, imo_number, flag_code, responsible_office_unit_id, status)
  values
    (v_ship, 'MV COF TEST', '9000302', v_flag, v_sha, 'in_service');
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship, 'GC', 'GC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into iam.app_user (id, kind, display_name, email, status, entra_tenant_id, entra_object_id) values
    (v_mgr, 'internal', 'Mgr R', 'mgr_r@test.local', 'active', '00000000-0000-0000-0000-000000000001', 'e2000000-0000-0000-0000-000000000131'),
    (v_lead, 'internal', 'Lead R', 'lead_r@test.local', 'active', '00000000-0000-0000-0000-000000000001', 'e2000000-0000-0000-0000-000000000132'),
    (v_rev, 'internal', 'Rev R', 'rev_r@test.local', 'active', '00000000-0000-0000-0000-000000000001', 'e2000000-0000-0000-0000-000000000133');

  insert into iam.staff_position (user_id, job_title_code, job_family, unit_id, valid, set_by, reason) values
    (v_mgr, 'managers', 'management', v_sha, tstzrange(now() - interval '1 day', null), v_rev, 'seed'),
    (v_lead, 'surveyors', 'survey', v_sha, tstzrange(now() - interval '1 day', null), v_mgr, 'seed'),
    (v_rev, 'senior_surveyors', 'survey', v_sha, tstzrange(now() - interval '1 day', null), v_mgr, 'seed');

  insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
    (v_mgr, 'int_manager', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_rev, 'seed'),
    (v_lead, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'seed'),
    (v_rev, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'seed');

  insert into fleet.survey_cycle (
    id, ship_id, cycle_kind, anniversary_month, anniversary_day,
    cycle_start_date, cycle_expiry_date, status, is_provisional, created_by, updated_by
  ) values (
    v_cycle, v_ship, 'hssc',
    extract(month from current_date)::smallint,
    least(extract(day from current_date)::smallint, 28),
    (current_date - interval '1 year')::date,
    (current_date + interval '4 years')::date,
    'active', false, v_mgr, v_mgr
  );

  insert into fleet.survey_audit (
    id, ship_id, org_id, certificate_type_code, survey_catalog_id, survey_cycle_id,
    obligation_kind, cycle_anniversary_index, description,
    last_held_date, place_held, due_date, window_from, window_to,
    schedule_status, is_ordered, is_active, created_by, updated_by
  ) values (
    v_sa, v_ship, v_org, v_cert_code, v_cat_scheduled, v_cycle,
    'annual', 1, 'Annual Statutory Survey (In Window)',
    (current_date - interval '1 year')::date, 'Shanghai',
    current_date, (current_date - interval '3 months')::date, (current_date + interval '3 months')::date,
    'B', false, true, v_mgr, v_mgr
  );

  insert into survey.job (
    id, job_type, ship_id, org_id, office_unit_id, job_status,
    lead_user_id, reviewer_user_id, description, created_by, updated_by
  ) values (
    v_job, 'survey', v_ship, v_org, v_sha, 'executing',
    v_lead, v_rev, 'Change of Flag Survey', v_mgr, v_mgr
  );

  insert into survey.job_report (
    id, job_id, revision_no, workflow_type_code, status, prepared_by,
    last_attendance_date, created_by, updated_by
  ) values (
    v_report, v_job, 1, (select code from core.report_workflow_type limit 1), 'draft', v_lead,
    current_date, v_lead, v_lead
  );

  perform set_config('test.unsched_cat_id', v_cat_unscheduled::text, true);
  perform set_config('test.cert_code', v_cert_code, true);
end $$;

select set_config('request.jwt.claims', '{"sub":"e2000000-0000-0000-0000-000000000032","role":"int_surveyor"}', true);
set local role int_surveyor;

-- 1. Adding in-window periodical survey with default credit_periodical defaults to true
select set_config(
  'test.per_line_id',
  api.job_report_survey_line_upsert(
    'e2000000-0000-0000-0000-000000000040'::uuid,
    null,
    'e2000000-0000-0000-0000-000000000070'::uuid,
    null,
    'Annual Statutory Survey (In Window)',
    'scheduled'
  )::text,
  true
);

select is(
  (select sl.credit_periodical from survey.survey_line sl where sl.id = current_setting('test.per_line_id')::uuid),
  true,
  'Adding a periodical survey line defaults credit_periodical to true'
);

-- 2. Toggling credit_periodical to false keeps execution_status unchanged (does NOT force partial)
select api.job_report_survey_line_upsert(
  'e2000000-0000-0000-0000-000000000040'::uuid,
  current_setting('test.per_line_id')::uuid,
  'e2000000-0000-0000-0000-000000000070'::uuid,
  null,
  'Annual Statutory Survey (In Window)',
  'completed',
  null,
  false,
  p_expected_row_version => 1
);

select is(
  (select row(sl.credit_periodical, sl.execution_status::text)::text from survey.survey_line sl where sl.id = current_setting('test.per_line_id')::uuid),
  '(f,completed)',
  'Setting credit_periodical = false preserves execution_status = completed (report-only)'
);

-- 3. Adding an unscheduled periodical catalog item as report-only does NOT auto-create fleet.survey_audit
select set_config(
  'test.unsched_line_id',
  api.job_report_survey_line_upsert(
    'e2000000-0000-0000-0000-000000000040'::uuid,
    null,
    null,
    current_setting('test.unsched_cat_id')::int,
    'Unscheduled Periodical Report-Only',
    'scheduled',
    null,
    false
  )::text,
  true
);

select is(
  (select sl.survey_audit_id from survey.survey_line sl where sl.id = current_setting('test.unsched_line_id')::uuid),
  null::uuid,
  'Adding an unscheduled periodical catalog item with credit_periodical = false does not create fleet.survey_audit'
);

-- 3b. Updating an unscheduled report-only periodical line to advance_complete links/creates fleet.survey_audit and sets advance_mode
select api.job_report_survey_line_upsert(
  'e2000000-0000-0000-0000-000000000040'::uuid,
  current_setting('test.unsched_line_id')::uuid,
  null,
  current_setting('test.unsched_cat_id')::int,
  'Unscheduled Periodical Report-Only',
  'scheduled',
  null,
  true,
  null,
  null,
  null,
  null,
  'advance_complete',
  false,
  1
);

select is(
  (select row(sl.survey_audit_id is not null, sl.credit_periodical, sl.is_advance_survey, sl.advance_mode)::text
     from survey.survey_line sl where sl.id = current_setting('test.unsched_line_id')::uuid),
  '(t,t,t,keep_expiry_add_surveys)',
  'Switching unscheduled report-only periodical line to advance_complete links fleet.survey_audit and sets advance_mode'
);

-- 3c. Switching back via p_advance_mode => 'report_only' clears credit_periodical, is_advance_survey, and advance_mode
select api.job_report_survey_line_upsert(
  'e2000000-0000-0000-0000-000000000040'::uuid,
  current_setting('test.unsched_line_id')::uuid,
  null,
  current_setting('test.unsched_cat_id')::int,
  'Unscheduled Periodical Report-Only',
  'scheduled',
  null,
  true,
  null,
  null,
  null,
  null,
  'report_only',
  false,
  2
);

select is(
  (select row(sl.credit_periodical, sl.is_advance_survey, sl.advance_mode is null)::text
     from survey.survey_line sl where sl.id = current_setting('test.unsched_line_id')::uuid),
  '(f,f,t)',
  'Switching a line to report_only clears credit_periodical, is_advance_survey, and advance_mode'
);

-- 3d. Adding a second unscheduled periodical catalog item with p_advance_mode => 'report_only' creates no fleet.survey_audit
select set_config(
  'test.unsched_ro_id',
  api.job_report_survey_line_upsert(
    'e2000000-0000-0000-0000-000000000040'::uuid,
    null,
    null,
    (
      select id from core.survey_audit_catalog
       where is_periodical is true
         and id <> current_setting('test.unsched_cat_id')::int
         and id not in (select coalesce(survey_catalog_id, -1) from fleet.survey_audit where ship_id = 'e2000000-0000-0000-0000-000000000060'::uuid)
       order by id limit 1
    ),
    'TOCA Report-Only Periodical',
    'scheduled',
    null,
    true,
    null,
    null,
    null,
    null,
    'report_only'
  )::text,
  true
);

select is(
  (select row(sl.survey_audit_id is null, sl.credit_periodical, sl.is_advance_survey, sl.advance_mode is null)::text
     from survey.survey_line sl where sl.id = current_setting('test.unsched_ro_id')::uuid),
  '(t,f,f,t)',
  'Adding an unscheduled periodical item with p_advance_mode = report_only skips fleet.survey_audit creation and clears advance flags'
);

-- 4-6. Gate 7k: EN endorsement blocked on credit_periodical = false, I issuance allowed, EN allowed when credit_periodical = true
reset role;
insert into survey.certificate_line (
  id, job_id, action_code, cert_code, validity_type, category, internal_category,
  description, line_status, created_by, updated_by
) values (
  'e2000000-0000-0000-0000-000000000090'::uuid,
  'e2000000-0000-0000-0000-000000000040'::uuid,
  'EN',
  current_setting('test.cert_code'),
  (select code from core.certificate_validity_type limit 1),
  (select code from core.certificate_category limit 1),
  (select code from core.certificate_internal_category limit 1),
  'Endorsement test',
  'active',
  'e2000000-0000-0000-0000-000000000032'::uuid,
  'e2000000-0000-0000-0000-000000000032'::uuid
);

select ok(
  exists (
    select 1
      from jsonb_array_elements(private.report_completeness_issues('e2000000-0000-0000-0000-000000000050'::uuid)) elem
     where elem->>'code' = 'endorsement_requires_periodical_credit'
  ),
  'Gate 7k blocks EN certificate endorsement when matching periodical survey line has credit_periodical = false'
);

update survey.certificate_line
   set action_code = 'I'
 where id = 'e2000000-0000-0000-0000-000000000090'::uuid;

select ok(
  not exists (
    select 1
      from jsonb_array_elements(private.report_completeness_issues('e2000000-0000-0000-0000-000000000050'::uuid)) elem
     where elem->>'code' = 'endorsement_requires_periodical_credit'
  ),
  'Gate 7k allows new certificate issuance (I, e.g. Change of Flag) when matching periodical line has credit_periodical = false'
);

update survey.certificate_line
   set action_code = 'EN'
 where id = 'e2000000-0000-0000-0000-000000000090'::uuid;

update survey.survey_line
   set credit_periodical = true
 where id = current_setting('test.per_line_id')::uuid;

select ok(
  not exists (
    select 1
      from jsonb_array_elements(private.report_completeness_issues('e2000000-0000-0000-0000-000000000050'::uuid)) elem
     where elem->>'code' = 'endorsement_requires_periodical_credit'
  ),
  'Gate 7k clears once matching periodical survey line has credit_periodical = true'
);

-- Clean up cert line and restore credit_periodical = false for release posting checks
delete from survey.certificate_line where id = 'e2000000-0000-0000-0000-000000000090'::uuid;
update survey.survey_line set credit_periodical = false where id = current_setting('test.per_line_id')::uuid;

-- 7. Releasing/posting the report with a completed report-only periodical line leaves fleet.survey_audit completely unchanged
do $$
begin
  perform private.post_released_report('e2000000-0000-0000-0000-000000000050'::uuid);
end $$;

select is(
  (
    select row(schedule_status, last_held_date, commenced_date, due_date, completed_for_cycle)::text
      from fleet.survey_audit
     where id = 'e2000000-0000-0000-0000-000000000070'::uuid
  ),
  format('(B,%s,,%s,f)', (current_date - interval '1 year')::date, current_date),
  'Posting a completed report-only periodical line leaves fleet.survey_audit status and dates untouched'
);

-- 8. Zero survey schedule events recorded for the non-credited periodical survey
select is(
  (
    select count(*)::int
      from fleet.survey_schedule_event
     where survey_audit_id = 'e2000000-0000-0000-0000-000000000070'::uuid
  ),
  0,
  'No fleet.survey_schedule_event is recorded for a report-only periodical survey'
);

-- 9. Completed report-only survey line is sealed with posted_report_id after release
select is(
  (select posted_report_id from survey.survey_line where id = current_setting('test.per_line_id')::uuid),
  'e2000000-0000-0000-0000-000000000050'::uuid,
  'Completed report-only survey line is sealed with posted_report_id on release'
);

-- 10. Sealed report-only survey line cannot be mutated after release
select set_config('request.jwt.claims', '{"sub":"e2000000-0000-0000-0000-000000000032","role":"int_surveyor"}', true);
set local role int_surveyor;

select throws_ok(
  $$select api.job_report_survey_line_upsert(
      'e2000000-0000-0000-0000-000000000040'::uuid,
      current_setting('test.per_line_id')::uuid,
      'e2000000-0000-0000-0000-000000000070'::uuid,
      null,
      'Attempted post-release edit',
      'completed',
      null,
      true
    )$$,
  '22023',
  'survey_line_already_posted: released survey lines are immutable',
  'Sealed report-only survey line is immutable after report release'
);

select * from finish();
rollback;
