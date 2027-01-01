-- PA-3: Plan approval projects, parties, IACS PR 29 construction contracts, vessels, RLS
begin;
set local search_path = public, extensions;
select plan(16);

create temporary table _pa3_ctx (k text primary key, v text) on commit drop;
grant all on _pa3_ctx to int_coordinator, int_manager, int_surveyor, int_sysadmin, ext_user;

do $$
declare
  v_actor uuid;
  v_pac_unit uuid;
  v_station_unit uuid;
  v_pac_coord uuid := 'f5a30000-0000-4000-8000-000000000001'::uuid;
  v_non_pac_coord uuid := 'f5a30000-0000-4000-8000-000000000002'::uuid;
  v_ext_applicant uuid := 'f5a30000-0000-4000-8000-000000000003'::uuid;
  v_ext_foreign uuid := 'f5a30000-0000-4000-8000-000000000004'::uuid;
  v_sysadmin uuid := 'f5a30000-0000-4000-8000-000000000005'::uuid;
  v_org_app uuid;
  v_org_foreign uuid;
  v_ship1 uuid;
  v_ship2 uuid;
  v_ship3 uuid;
  v_ship_bad_date uuid;
begin
  select id into v_actor from iam.app_user where kind = 'internal' order by id limit 1;
  if v_actor is null then
    insert into iam.app_user (kind, display_name, email, status, entra_tenant_id, entra_object_id)
    values ('internal', 'PA Test Actor', 'pa.test.actor@mms.test', 'active', '00000000-0000-4000-8000-000000009999'::uuid, '00000000-0000-4000-8000-000000000001'::uuid)
    returning id into v_actor;
  end if;
  select id into v_pac_unit from core.org_unit where unit_type = 'plan_approval_centre' and active is true order by id limit 1;
  if v_pac_unit is null then
    if not exists (select 1 from core.org_unit where unit_type = 'head_office') then
      insert into core.org_unit (code, name, unit_type, active)
      values ('HO-TEST', 'Test Head Office', 'head_office', true);
    end if;
    insert into core.org_unit (code, name, unit_type, parent_id, active)
    values ('PAC-TEST', 'Test Plan Approval Centre', 'plan_approval_centre', (select id from core.org_unit where unit_type = 'head_office' limit 1), true)
    returning id into v_pac_unit;
  end if;
  select id into v_station_unit from core.org_unit where unit_type = 'station' and active is true order by id limit 1;
  if v_station_unit is null then
    if not exists (select 1 from core.org_unit where unit_type = 'regional_office') then
      insert into core.org_unit (code, name, unit_type, parent_id, region_code, active)
      values ('RO-TEST', 'Test Regional Office', 'regional_office', (select id from core.org_unit where unit_type = 'head_office' limit 1), (select code from core.region limit 1), true);
    end if;
    insert into core.org_unit (code, name, unit_type, parent_id, region_code, active)
    values ('STN-TEST', 'Test Station', 'station', (select id from core.org_unit where unit_type = 'regional_office' limit 1), (select code from core.region limit 1), true)
    returning id into v_station_unit;
  end if;

  insert into party.organization (name, org_type, status, responsible_office_unit_id)
  values ('PA3 Applicant Shipyard', 'company', 'active', v_station_unit)
  returning id into v_org_app;

  insert into party.organization (name, org_type, status, responsible_office_unit_id)
  values ('PA3 Foreign Org', 'company', 'active', v_station_unit)
  returning id into v_org_foreign;

  insert into iam.app_user (id, kind, display_name, email, status, entra_tenant_id, entra_object_id) values
    (v_pac_coord, 'internal', 'PA3 PAC Coord', 'pa3.pac.coord@mms.test', 'active', '11111111-1111-4111-8111-111111111111', v_pac_coord),
    (v_non_pac_coord, 'internal', 'PA3 Station Coord', 'pa3.stn.coord@mms.test', 'active', '11111111-1111-4111-8111-111111111111', v_non_pac_coord),
    (v_sysadmin, 'internal', 'PA3 Sysadmin', 'pa3.sysadmin@mms.test', 'active', '11111111-1111-4111-8111-111111111111', v_sysadmin);

  insert into iam.app_user (id, kind, display_name, email, status) values
    (v_ext_applicant, 'external', 'PA3 Ext Applicant', 'pa3.ext.app@mms.test', 'active'),
    (v_ext_foreign, 'external', 'PA3 Ext Foreign', 'pa3.ext.for@mms.test', 'active');

  insert into iam.staff_position (user_id, unit_id, job_title_code, job_family, valid, reason, set_by) values
    (v_pac_coord, v_pac_unit, 'senior_admins', 'office_admin', tstzrange(now() - interval '1 day', null), 'pa3-test', v_actor),
    (v_non_pac_coord, v_station_unit, 'senior_admins', 'office_admin', tstzrange(now() - interval '1 day', null), 'pa3-test', v_actor);

  insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
    (v_pac_coord, 'int_coordinator', 'unit', v_pac_unit, tstzrange(now() - interval '1 day', null), 'manual', v_actor, 'pa3-test'),
    (v_non_pac_coord, 'int_coordinator', 'unit', v_station_unit, tstzrange(now() - interval '1 day', null), 'manual', v_actor, 'pa3-test'),
    (v_sysadmin, 'int_sysadmin', 'global', null, tstzrange(now() - interval '1 day', null), 'manual', v_actor, 'pa3-test');

  insert into iam.org_membership (org_id, user_id, member_role, valid, granted_by) values
    (v_org_app, v_ext_applicant, 'org_admin', tstzrange(now() - interval '1 day', null), v_actor),
    (v_org_foreign, v_ext_foreign, 'org_admin', tstzrange(now() - interval '1 day', null), v_actor);

  -- Create 3 pre-IMO newbuilding hulls (contract_date 2026-01-15) + 1 mismatched date hull
  insert into fleet.ship (name, status, administration_type, responsible_office_unit_id, builder_org_id, yard_hull_no, contract_date)
  values
    ('PA3 NB HULL 1', 'under_construction', 'C', v_station_unit, v_org_app, 'PA3-H01', date '2026-01-15') returning id into v_ship1;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship1, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;
  insert into fleet.ship (name, status, administration_type, responsible_office_unit_id, builder_org_id, yard_hull_no, contract_date)
  values
    ('PA3 NB HULL 2', 'under_construction', 'C', v_station_unit, v_org_app, 'PA3-H02', date '2026-01-15') returning id into v_ship2;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship2, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;
  insert into fleet.ship (name, status, administration_type, responsible_office_unit_id, builder_org_id, yard_hull_no, contract_date)
  values
    ('PA3 NB HULL 3', 'under_construction', 'C', v_station_unit, v_org_app, 'PA3-H03', date '2026-01-15') returning id into v_ship3;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship3, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;
  insert into fleet.ship (name, status, administration_type, responsible_office_unit_id, builder_org_id, yard_hull_no, contract_date)
  values
    ('PA3 NB BAD DATE', 'under_construction', 'C', v_station_unit, v_org_app, 'PA3-H99', date '2026-06-01') returning id into v_ship_bad_date;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_bad_date, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into fleet.ship_party (ship_id, org_id, party_role, valid) values
    (v_ship1, v_org_app, 'registered_owner', tstzrange(now() - interval '1 day', null)),
    (v_ship2, v_org_app, 'registered_owner', tstzrange(now() - interval '1 day', null)),
    (v_ship3, v_org_app, 'registered_owner', tstzrange(now() - interval '1 day', null));

  insert into _pa3_ctx values
    ('pac_unit', v_pac_unit::text),
    ('station_unit', v_station_unit::text),
    ('pac_coord', v_pac_coord::text),
    ('non_pac_coord', v_non_pac_coord::text),
    ('ext_app', v_ext_applicant::text),
    ('ext_for', v_ext_foreign::text),
    ('sysadmin', v_sysadmin::text),
    ('org_app', v_org_app::text),
    ('org_for', v_org_foreign::text),
    ('ship1', v_ship1::text),
    ('ship2', v_ship2::text),
    ('ship3', v_ship3::text),
    ('ship_bad_date', v_ship_bad_date::text);
end $$;

-- 1. Non-PAC coordinator denied project creation
set local role int_coordinator;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa3_ctx where k = 'non_pac_coord'), 'role', 'int_coordinator')::text, true);
select throws_ok(
  $$select api.pa_project_create(
      'newbuilding', 'PA3 Denied Project',
      (select v::uuid from _pa3_ctx where k = 'station_unit'),
      (select v::uuid from _pa3_ctx where k = 'pac_unit'),
      (select v::uuid from _pa3_ctx where k = 'org_app')
    )$$,
  '42501',
  null,
  'PA-3: non-PAC coordinator denied pa_project_create'
);

-- 2. Sysadmin denied project creation
set local role int_sysadmin;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa3_ctx where k = 'sysadmin'), 'role', 'int_sysadmin')::text, true);
select throws_ok(
  $$select api.pa_project_create(
      'newbuilding', 'PA3 Sysadmin Project',
      (select v::uuid from _pa3_ctx where k = 'station_unit'),
      (select v::uuid from _pa3_ctx where k = 'pac_unit'),
      (select v::uuid from _pa3_ctx where k = 'org_app')
    )$$,
  '42501',
  null,
  'PA-3: sysadmin denied pa_project_create'
);

-- 3. PAC coordinator creates newbuilding project
set local role int_coordinator;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa3_ctx where k = 'pac_coord'), 'role', 'int_coordinator')::text, true);
do $$
declare
  v_proj uuid;
  v_cc uuid;
begin
  v_proj := api.pa_project_create(
    'newbuilding', 'PA3 3-Hull Bulk Carrier Series',
    (select v::uuid from _pa3_ctx where k = 'station_unit'),
    (select v::uuid from _pa3_ctx where k = 'pac_unit'),
    (select v::uuid from _pa3_ctx where k = 'org_app'),
    null,
    'Initial NB plan approval project'
  );
  v_cc := api.pa_contract_create(
    v_proj, 'original', 'SC-2026-001', date '2026-01-15', 'RINA Rules 2026'
  );
  insert into _pa3_ctx values ('proj', v_proj::text), ('cc', v_cc::text);
end $$;

select ok(
  (select project_no like 'PA-%' and status = 'open' from api.pa_projects where id = (select v::uuid from _pa3_ctx where k = 'proj')),
  'PA-3: PAC coordinator created open newbuilding project with PA-YYYY-NNNNN number'
);

-- 4. Cannot remove last applicant party
select throws_ok(
  $$select api.pa_project_party_remove(
      (select v::uuid from _pa3_ctx where k = 'proj'),
      (select id from api.pa_project_parties where project_id = (select v::uuid from _pa3_ctx where k = 'proj') and party_role = 'applicant' limit 1),
      'Try removing sole applicant'
    )$$,
  '22023',
  'applicant_party_required',
  'PA-3: removing sole applicant party rejected'
);

-- 5-6. Add 2 contract vessels + 1 exercised option (+11 months) without IMO
select lives_ok(
  $$select api.pa_project_vessel_add(
      (select v::uuid from _pa3_ctx where k = 'proj'),
      (select v::uuid from _pa3_ctx where k = 'ship1'),
      'RINA Rules 2026',
      (select v::uuid from _pa3_ctx where k = 'cc'),
      'contract_vessel'
    )$$,
  'PA-3: pre-IMO contract vessel 1 added'
);

select lives_ok(
  $$select api.pa_project_vessel_add(
      (select v::uuid from _pa3_ctx where k = 'proj'),
      (select v::uuid from _pa3_ctx where k = 'ship2'),
      'RINA Rules 2026',
      (select v::uuid from _pa3_ctx where k = 'cc'),
      'contract_vessel'
    )$$,
  'PA-3: pre-IMO contract vessel 2 added'
);

-- 7. Exercised option +13 months rejected with option_outside_series
select throws_ok(
  $$select api.pa_project_vessel_add(
      (select v::uuid from _pa3_ctx where k = 'proj'),
      (select v::uuid from _pa3_ctx where k = 'ship3'),
      'RINA Rules 2026',
      (select v::uuid from _pa3_ctx where k = 'cc'),
      'exercised_option',
      date '2027-02-15'
    )$$,
  '22023',
  'option_outside_series',
  'PA-3: exercised option > 1 year after contract signed_date rejected'
);

-- 8. Exercised option +11 months succeeds
select lives_ok(
  $$select api.pa_project_vessel_add(
      (select v::uuid from _pa3_ctx where k = 'proj'),
      (select v::uuid from _pa3_ctx where k = 'ship3'),
      'RINA Rules 2026',
      (select v::uuid from _pa3_ctx where k = 'cc'),
      'exercised_option',
      date '2026-12-15'
    )$$,
  'PA-3: exercised option +11 months succeeds'
);

-- 9. Ship with mismatched contract_date rejected
select throws_ok(
  $$select api.pa_project_vessel_add(
      (select v::uuid from _pa3_ctx where k = 'proj'),
      (select v::uuid from _pa3_ctx where k = 'ship_bad_date'),
      'RINA Rules 2026',
      (select v::uuid from _pa3_ctx where k = 'cc'),
      'contract_vessel'
    )$$,
  '22023',
  'contract_date_mismatch',
  'PA-3: ship with mismatched contract_date rejected'
);

-- 10. Series rules edition mismatch rejected when multiple vessels share original contract
select throws_ok(
  $$select api.pa_project_vessel_update(
      (select id from api.pa_project_vessels where ship_id = (select v::uuid from _pa3_ctx where k = 'ship2')),
      'RINA Rules 2027',
      (select v::uuid from _pa3_ctx where k = 'cc'),
      'contract_vessel',
      null,
      'Custom edition',
      1,
      'Attempt edition drift in series'
    )$$,
  '22023',
  'series_rules_edition_mismatch',
  'PA-3: series rules edition mismatch rejected on multi-vessel original contract'
);

-- 11. Second active newbuilding project for same ship rejected
select throws_ok(
  $$do $b$
    declare
      v_proj2 uuid;
      v_cc2 uuid;
    begin
      v_proj2 := api.pa_project_create(
        'newbuilding', 'PA3 Duplicate NB Project',
        (select v::uuid from _pa3_ctx where k = 'station_unit'),
        (select v::uuid from _pa3_ctx where k = 'pac_unit'),
        (select v::uuid from _pa3_ctx where k = 'org_app')
      );
      v_cc2 := api.pa_contract_create(v_proj2, 'original', 'SC-2026-DUP', date '2026-01-15', 'RINA Rules 2026');
      perform api.pa_project_vessel_add(v_proj2, (select v::uuid from _pa3_ctx where k = 'ship1'), 'RINA Rules 2026', v_cc2, 'contract_vessel');
    end $b$ $$,
  '23505',
  'ship_already_in_active_newbuilding_project',
  'PA-3: second active newbuilding project for same ship rejected'
);

-- 12. Optimistic concurrency conflict (40001) on stale row_version
select throws_ok(
  $$select api.pa_project_set_status(
      (select v::uuid from _pa3_ctx where k = 'proj'),
      'on_hold',
      999,
      'Stale version test'
    )$$,
  '40001',
  'workflow_conflict',
  'PA-3: stale row_version raises workflow_conflict (40001)'
);

-- 13. View exposes scope_col_codes = {BULK_OIL} and series_size = 3
select is(
  (select array_to_string(scope_col_codes, ',') || ':' || series_size::text from api.pa_project_vessels where ship_id = (select v::uuid from _pa3_ctx where k = 'ship1')),
  'BULK_OIL:3',
  'PA-3: api.pa_project_vessels exposes scope_col_codes and series_size = 3'
);

-- 14. External applicant can read project and all 3 vessels
set local role ext_user;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa3_ctx where k = 'ext_app'), 'role', 'ext_user')::text, true);
select is(
  (select count(*)::int from api.pa_project_vessels where project_id = (select v::uuid from _pa3_ctx where k = 'proj')),
  3,
  'PA-3: external applicant sees all 3 vessels of their project'
);

-- 15. Foreign external user sees 0 rows even with project_id guess
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa3_ctx where k = 'ext_for'), 'role', 'ext_user')::text, true);
select is(
  (select count(*)::int from api.pa_projects where id = (select v::uuid from _pa3_ctx where k = 'proj')),
  0,
  'PA-3: foreign external user cannot read project even by ID'
);

-- 16. Audit trail captured project creation event
reset role;
select ok(
  exists (
    select 1 from audit_trail.event
     where event_type = 'pa.project.created'
       and subject_id = (select v::uuid from _pa3_ctx where k = 'proj')
  ),
  'PA-3: pa.project.created event recorded in audit_trail.event'
);

select * from finish();
rollback;
