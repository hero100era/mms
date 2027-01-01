-- pgTAP tests for api.job_update_description

begin;
set local search_path = public, extensions;

\i db/seed/010_core_reference.sql
\i db/seed/020_iam_reference.sql
\i db/seed/025_qual_reference.sql

select plan(6);

do $$
declare
  v_sha uuid := (select id from core.org_unit where code = 'SHA');
  v_flag text := (select code from core.flag limit 1);
  v_org uuid := 'd1000000-0000-0000-0000-000000000001';
  v_ship uuid := 'd1000000-0000-0000-0000-000000000010';
  v_mgr uuid := 'd1000000-0000-0000-0000-000000000031';
  v_lead uuid := 'd1000000-0000-0000-0000-000000000032';
  v_rev uuid := 'd1000000-0000-0000-0000-000000000033';
  v_other uuid := 'd1000000-0000-0000-0000-000000000034';
  v_job uuid := 'd1000000-0000-0000-0000-000000000040';
  v_job_cancelled uuid := 'd1000000-0000-0000-0000-000000000041';
begin
  insert into party.organization (id, name, org_type, status, responsible_office_unit_id)
  values (v_org, 'Job Desc Test Co', 'company', 'active', v_sha);

  insert into fleet.ship (id, name, imo_number, flag_code, responsible_office_unit_id, status)
  values
    (v_ship, 'MV DESC TEST', '9000209', v_flag, v_sha, 'in_service');
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship, 'GC', 'GC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into iam.app_user (id, kind, display_name, email, status, entra_tenant_id, entra_object_id) values
    (v_mgr, 'internal', 'Mgr D', 'mgr_d@test.local', 'active', '00000000-0000-0000-0000-000000000001', 'd1000000-0000-0000-0000-000000000131'),
    (v_lead, 'internal', 'Lead D', 'lead_d@test.local', 'active', '00000000-0000-0000-0000-000000000001', 'd1000000-0000-0000-0000-000000000132'),
    (v_rev, 'internal', 'Rev D', 'rev_d@test.local', 'active', '00000000-0000-0000-0000-000000000001', 'd1000000-0000-0000-0000-000000000133'),
    (v_other, 'internal', 'Other Surv D', 'other_d@test.local', 'active', '00000000-0000-0000-0000-000000000001', 'd1000000-0000-0000-0000-000000000134');

  insert into iam.staff_position (user_id, job_title_code, job_family, unit_id, valid, set_by, reason) values
    (v_mgr, 'managers', 'management', v_sha, tstzrange(now() - interval '1 day', null), v_rev, 'seed'),
    (v_lead, 'surveyors', 'survey', v_sha, tstzrange(now() - interval '1 day', null), v_mgr, 'seed'),
    (v_rev, 'senior_surveyors', 'survey', v_sha, tstzrange(now() - interval '1 day', null), v_mgr, 'seed'),
    (v_other, 'surveyors', 'survey', v_sha, tstzrange(now() - interval '1 day', null), v_mgr, 'seed');

  insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
    (v_mgr, 'int_manager', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_rev, 'seed'),
    (v_lead, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'seed'),
    (v_rev, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'seed'),
    (v_other, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'seed');

  insert into survey.job (id, job_type, ship_id, org_id, office_unit_id, job_status, lead_user_id, reviewer_user_id, description, created_by, updated_by) values
    (v_job, 'survey', v_ship, v_org, v_sha, 'executing', v_lead, v_rev, 'Initial desc', v_mgr, v_mgr),
    (v_job_cancelled, 'survey', v_ship, v_org, v_sha, 'cancelled', v_lead, v_rev, 'Cancelled job', v_mgr, v_mgr);
end $$;

-- 1. Lead surveyor updates description successfully
select set_config('request.jwt.claims', '{"sub":"d1000000-0000-0000-0000-000000000032","role":"int_surveyor"}', true);
set local role int_surveyor;

select lives_ok(
  $$select api.job_update_description(
      'd1000000-0000-0000-0000-000000000040'::uuid,
      1,
      'Annual Class + Load Line survey at Shanghai'
    )$$,
  'Lead surveyor can update job description'
);

select is(
  (select description from survey.job where id = 'd1000000-0000-0000-0000-000000000040'::uuid),
  'Annual Class + Load Line survey at Shanghai',
  'Updated job description is persisted'
);

-- 2. Stale row_version rejected with workflow_conflict
select throws_ok(
  $$select api.job_update_description(
      'd1000000-0000-0000-0000-000000000040'::uuid,
      1,
      'Stale update'
    )$$,
  '40001',
  'workflow_conflict',
  'Stale row_version is rejected with workflow_conflict'
);

-- 3. >200 chars rejected
select throws_ok(
  $$select api.job_update_description(
      'd1000000-0000-0000-0000-000000000040'::uuid,
      2,
      repeat('x', 201)
    )$$,
  '22023',
  'description_too_long',
  'Description exceeding 200 characters is rejected'
);

-- 4. Cancelled job rejected
select throws_ok(
  $$select api.job_update_description(
      'd1000000-0000-0000-0000-000000000041'::uuid,
      1,
      'Edit cancelled job'
    )$$,
  '22023',
  null,
  'Cancelled job description cannot be edited'
);

-- 5. Unrelated surveyor blocked
reset role;
select set_config('request.jwt.claims', '{"sub":"d1000000-0000-0000-0000-000000000034","role":"int_surveyor"}', true);
set local role int_surveyor;

select throws_ok(
  $$select api.job_update_description(
      'd1000000-0000-0000-0000-000000000040'::uuid,
      2,
      'Unassigned surveyor edit'
    )$$,
  '42501',
  'insufficient_privilege',
  'Unassigned surveyor cannot alter another surveyor job description'
);

select * from finish();
rollback;
