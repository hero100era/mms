-- pgTAP verification for survey execution status rules:
--   1. Non-periodical survey lines (survey_audit_id IS NULL) cannot be set to 'postponed' on insert or update.
--   2. Non-periodical survey lines never persist a postponement_date.
--   3. private.report_completeness_issues blocks 'scheduled' and 'executing' lines with survey_line_status_not_final,
--      and clears once lines reach a final attendance outcome ('completed', 'partial', or periodical 'postponed').
--   4. Periodical survey lines (survey_audit_id IS NOT NULL) can still be set to 'postponed'.

begin;
set local search_path = public, api, private, survey, fleet, core, iam, extensions;

select plan(7);

create temp table _ses_ids (k text primary key, v text) on commit drop;
grant select, insert, update on _ses_ids to int_manager, int_surveyor;

do $$
declare
  v_org_id uuid;
  v_ship_id uuid := '00000000-0000-4000-8000-000000000a01';
  v_mgr_id uuid;
  v_surv_id uuid;
  v_rev_id uuid;
  v_office uuid;
  v_job_id uuid;
  v_rep_id uuid;
  v_np_cat_id integer;
  v_per_cat_id integer;
  v_sa_id uuid;
begin
  select responsible_office_unit_id into v_office from fleet.ship where id = v_ship_id;
  select org_id into v_org_id from fleet.ship_party where ship_id = v_ship_id limit 1;
  v_mgr_id := '00000000-0000-4000-8000-000000000105';
  insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason)
  values (v_mgr_id, 'int_manager', 'unit', v_office, tstzrange(now() - interval '1 day', null), 'manual', '00000000-0000-4000-8000-000000000104'::uuid, 'test-ses');
  select user_id into v_surv_id from iam.staff_position where job_family = 'survey' limit 1;
  select user_id into v_rev_id from iam.staff_position where job_family = 'survey' and user_id <> v_surv_id limit 1;
  select id into v_np_cat_id from core.survey_audit_catalog where is_periodical is false and is_active is true order by id limit 1;
  select id into v_per_cat_id from core.survey_audit_catalog where is_periodical is true and is_active is true order by id limit 1;

  insert into fleet.survey_audit (
    ship_id, org_id, survey_catalog_id, description,
    last_held_date, place_held,
    due_date, window_from, window_to, schedule_status, is_ordered, is_active,
    created_by, updated_by
  ) values (
    v_ship_id, v_org_id, v_per_cat_id, 'Test Periodical Survey',
    current_date - 335, 'Singapore',
    current_date + 30, current_date - 30, current_date + 60, 'B', true, true,
    v_mgr_id, v_mgr_id
  ) returning id into v_sa_id;

  perform set_config('request.jwt.claims', json_build_object('sub', v_mgr_id, 'role', 'int_manager')::text, true);

  v_job_id := api.job_create(
    p_job_type => 'survey',
    p_office_unit_id => v_office,
    p_ship_id => v_ship_id,
    p_org_id => v_org_id,
    p_description => 'Execution Status Rules Test Job',
    p_location => 'Singapore'
  );
  perform api.job_assign(p_job_id => v_job_id, p_expected_row_version => 1, p_lead_user_id => v_surv_id, p_reviewer_user_id => coalesce(v_rev_id, v_mgr_id), p_reason => 'Assign');
  perform api.job_start(p_job_id => v_job_id, p_expected_row_version => 2, p_reason => 'Start');
  select id into v_rep_id from survey.job_report where job_id = v_job_id order by revision_no desc limit 1;

  insert into survey.attendance_record (job_id, user_id, attended_from, attended_to, attendance_mode, port_code, created_by)
  values (v_job_id, v_mgr_id, now() - interval '2 hours', now() - interval '1 hour', 'onboard_afloat', 'SGSIN', v_mgr_id);

  insert into _ses_ids values
    ('mgr_id', v_mgr_id::text),
    ('job_id', v_job_id::text),
    ('rep_id', v_rep_id::text),
    ('sa_id', v_sa_id::text),
    ('np_cat_id', v_np_cat_id::text),
    ('per_cat_id', v_per_cat_id::text);
end $$;

select set_config('request.jwt.claims', json_build_object('sub', (select v from _ses_ids where k = 'mgr_id'), 'role', 'int_manager')::text, true);
set local role int_manager;

-- 1. Insert non-periodical survey line with execution_status = 'postponed' is rejected
select throws_ok(
  format(
    $$select api.job_report_survey_line_upsert(
      p_job_id => %L::uuid,
      p_survey_catalog_id => %s,
      p_description => 'Occasional Damage Survey',
      p_execution_status => 'postponed',
      p_postponement_date => current_date + 30,
      p_credit_periodical => false
    )$$,
    (select v from _ses_ids where k = 'job_id'),
    (select v from _ses_ids where k = 'np_cat_id')
  ),
  '22023',
  'postponement_requires_periodical_survey: only scheduled periodical surveys can be postponed',
  '1. Inserting non-periodical survey line as postponed is rejected'
);

-- 2. Insert non-periodical survey line as scheduled (with stray postponement_date) succeeds and clears postponement_date
do $$
declare
  v_np_line_id uuid;
begin
  v_np_line_id := api.job_report_survey_line_upsert(
    p_job_id => (select v::uuid from _ses_ids where k = 'job_id'),
    p_survey_catalog_id => (select v::int from _ses_ids where k = 'np_cat_id'),
    p_description => 'Occasional Damage Survey',
    p_execution_status => 'scheduled',
    p_postponement_date => current_date + 30,
    p_credit_periodical => false
  );
  insert into _ses_ids values ('np_line_id', v_np_line_id::text);
end $$;

reset role;
select is(
  (select postponement_date from survey.survey_line where id = (select v::uuid from _ses_ids where k = 'np_line_id')),
  null::date,
  '2. Non-periodical survey line clears postponement_date to NULL'
);

-- 3. Completeness blocks scheduled survey line with survey_line_status_not_final
select ok(
  exists (
    select 1
      from jsonb_array_elements(private.report_completeness_issues((select v::uuid from _ses_ids where k = 'rep_id'))) elem
     where elem->>'code' = 'survey_line_status_not_final'
  ),
  '3. report_completeness_issues flags scheduled survey line as survey_line_status_not_final'
);

-- 4. Updating non-periodical line to postponed is rejected
select set_config('request.jwt.claims', json_build_object('sub', (select v from _ses_ids where k = 'mgr_id'), 'role', 'int_manager')::text, true);
set local role int_manager;

select throws_ok(
  format(
    $$select api.job_report_survey_line_upsert(
      p_job_id => %L::uuid,
      p_survey_line_id => %L::uuid,
      p_execution_status => 'postponed',
      p_postponement_date => current_date + 30,
      p_expected_row_version => 1
    )$$,
    (select v from _ses_ids where k = 'job_id'),
    (select v from _ses_ids where k = 'np_line_id')
  ),
  '22023',
  'postponement_requires_periodical_survey: only scheduled periodical surveys can be postponed',
  '4. Updating non-periodical survey line to postponed is rejected'
);

-- 5. Updating non-periodical line to executing still triggers survey_line_status_not_final
select lives_ok(
  format(
    $$select api.job_report_survey_line_upsert(
      p_job_id => %L::uuid,
      p_survey_line_id => %L::uuid,
      p_execution_status => 'executing',
      p_expected_row_version => 1
    )$$,
    (select v from _ses_ids where k = 'job_id'),
    (select v from _ses_ids where k = 'np_line_id')
  ),
  '5a. Updating non-periodical line to executing succeeds while in progress'
);

reset role;
select ok(
  exists (
    select 1
      from jsonb_array_elements(private.report_completeness_issues((select v::uuid from _ses_ids where k = 'rep_id'))) elem
     where elem->>'code' = 'survey_line_status_not_final'
  ),
  '5b. report_completeness_issues still flags executing survey line as survey_line_status_not_final'
);

-- 6. Updating non-periodical line to partial + periodical line to postponed clears survey_line_status_not_final
select set_config('request.jwt.claims', json_build_object('sub', (select v from _ses_ids where k = 'mgr_id'), 'role', 'int_manager')::text, true);
set local role int_manager;

select api.job_report_survey_line_upsert(
  p_job_id => (select v::uuid from _ses_ids where k = 'job_id'),
  p_survey_line_id => (select v::uuid from _ses_ids where k = 'np_line_id'),
  p_execution_status => 'partial',
  p_expected_row_version => 2
);

select api.job_report_survey_line_upsert(
  p_job_id => (select v::uuid from _ses_ids where k = 'job_id'),
  p_survey_audit_id => (select v::uuid from _ses_ids where k = 'sa_id'),
  p_execution_status => 'postponed',
  p_postponement_date => current_date + 45
);

reset role;
select ok(
  not exists (
    select 1
      from jsonb_array_elements(private.report_completeness_issues((select v::uuid from _ses_ids where k = 'rep_id'))) elem
     where elem->>'code' = 'survey_line_status_not_final'
  ),
  '6. Final outcomes (partial + periodical postponed) clear survey_line_status_not_final'
);

select * from finish();
rollback;
