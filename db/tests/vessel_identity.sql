-- PA-2: Vessel identity, optional IMO, no silent defaults, yard identity, OFFSHORE matrix column
begin;
set local search_path = public, extensions;
select plan(17);

-- 1-3. No silent column defaults on flag_code, type_iacs, type_mms
select is(
  (select column_default from information_schema.columns where table_schema = 'fleet' and table_name = 'ship' and column_name = 'flag_code'),
  null,
  'PA-2: fleet.ship.flag_code has no column default'
);
select is(
  (select column_default from information_schema.columns where table_schema = 'fleet' and table_name = 'ship' and column_name = 'type_iacs'),
  null,
  'PA-2: fleet.ship.type_iacs has no column default'
);
select is(
  (select column_default from information_schema.columns where table_schema = 'fleet' and table_name = 'ship' and column_name = 'type_mms'),
  null,
  'PA-2: fleet.ship.type_mms has no column default'
);

-- 4. OFFSHORE column exists in qual.matrix_column with N/A exclusions for PA_2I, PA_2K, PA_2L
select is(
  (select count(*)::int from qual.matrix_cell_rule
    where section = 'plan_approval' and col_code = 'OFFSHORE' and row_code in ('PA_2I', 'PA_2K', 'PA_2L') and is_applicable is false),
  3,
  'PA-2: OFFSHORE column marks PA_2I, PA_2K, PA_2L as not applicable'
);

create temporary table _vi_ctx (k text primary key, v text) on commit drop;
grant all on _vi_ctx to int_coordinator, int_manager, int_surveyor;

do $$
declare
  v_office uuid;
  v_builder uuid;
  v_mgr uuid := 'f5a00000-0000-4000-8000-000000000001'::uuid;
  v_actor uuid;
begin
  select id into v_actor from iam.app_user where kind = 'internal' order by id limit 1;
  select id into v_office from core.org_unit where unit_type = 'station' and active is true order by id limit 1;
  insert into party.organization (name, org_type, status, responsible_office_unit_id)
  values ('Test Shipyard Co. Ltd', 'company', 'active', v_office)
  returning id into v_builder;

  insert into iam.app_user (id, kind, display_name, email, status, entra_tenant_id, entra_object_id)
  values (v_mgr, 'internal', 'PA2 Manager', 'pa2.mgr@mms.test', 'active', '11111111-1111-4111-8111-111111111111', v_mgr);
  insert into iam.staff_position (user_id, unit_id, job_title_code, job_family, valid, reason, set_by)
  values (v_mgr, v_office, 'managers', 'management', tstzrange(now() - interval '1 day', null), 'pa2-test', v_actor);
  insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason)
  values (v_mgr, 'int_manager', 'unit', v_office, tstzrange(now() - interval '1 day', null), 'manual', v_actor, 'pa2-test');

  insert into _vi_ctx values ('office', v_office::text), ('builder', v_builder::text), ('mgr', v_mgr::text);
end $$;

set local role int_manager;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _vi_ctx where k = 'mgr'), 'role', 'int_manager')::text, true);

-- 5. Newbuilding without IMO or flag succeeds with yard identity
do $$
declare
  v_nb uuid;
begin
  v_nb := api.ship_create(
    p_name => 'NB HULL 101',
    p_type_iacs => 'BC',
    p_type_mms => 'BC',
    p_status => 'under_construction',
    p_responsible_office_unit_id => (select v::uuid from _vi_ctx where k = 'office'),
    p_builder_org_id => (select v::uuid from _vi_ctx where k = 'builder'),
    p_yard_hull_no => 'H-101'
  );
  insert into _vi_ctx values ('nb_ship', v_nb::text);
end $$;

select ok(
  (select imo_number is null and flag_code is null and yard_hull_no = 'H-101'
     from fleet.ship where id = (select v::uuid from _vi_ctx where k = 'nb_ship')),
  'PA-2: newbuilding without IMO or flag succeeds with yard identity'
);

-- 6. Duplicate builder + yard_hull_no rejected with 23505
select throws_ok(
  $$select api.ship_create(
      p_name => 'NB HULL 101 DUP',
      p_type_iacs => 'BC',
      p_type_mms => 'BC',
      p_status => 'under_construction',
      p_responsible_office_unit_id => (select v::uuid from _vi_ctx where k = 'office'),
      p_builder_org_id => (select v::uuid from _vi_ctx where k = 'builder'),
      p_yard_hull_no => 'H-101'
    )$$,
  '23505',
  'yard_identity_conflict',
  'PA-2: duplicate (builder_org_id, yard_hull_no) rejected with 23505'
);

-- 7. In-service ship without flag rejected (no PA fallback)
select throws_ok(
  $$select api.ship_create(
      p_imo_number => '9500018',
      p_name => 'MV NO FLAG',
      p_type_iacs => 'BC',
      p_type_mms => 'BC',
      p_status => 'in_service',
      p_responsible_office_unit_id => (select v::uuid from _vi_ctx where k = 'office')
    )$$,
  '22023',
  'flag_required_for_status',
  'PA-2: in-service ship without flag rejected (no silent PA fallback)'
);

-- 8. In-service ship without IMO or exemption rejected
select throws_ok(
  $$select api.ship_create(
      p_name => 'MV NO IMO NO EXEMPT',
      p_flag_code => 'PA',
      p_type_iacs => 'BC',
      p_type_mms => 'BC',
      p_status => 'in_service',
      p_official_number => 'OFF-999',
      p_responsible_office_unit_id => (select v::uuid from _vi_ctx where k = 'office')
    )$$,
  '22023',
  'imo_or_exemption_required',
  'PA-2: in-service ship without IMO or exemption rejected'
);

-- 9. Invalid IMO check digit rejected
select throws_ok(
  $$select api.ship_create(
      p_imo_number => '9500010',
      p_name => 'MV BAD CHECK DIGIT',
      p_flag_code => 'PA',
      p_type_iacs => 'BC',
      p_type_mms => 'BC',
      p_status => 'in_service',
      p_responsible_office_unit_id => (select v::uuid from _vi_ctx where k = 'office')
    )$$,
  '22023',
  'invalid_imo_number',
  'PA-2: invalid IMO check digit rejected'
);

-- 10. In-service ship with IMO exemption accepted
do $$
declare
  v_ex uuid;
begin
  v_ex := api.ship_create(
    p_name => 'MY EXEMPT YACHT',
    p_flag_code => 'PA',
    p_type_iacs => 'BC',
    p_type_mms => 'YT',
    p_status => 'in_service',
    p_official_number => 'YT-1001',
    p_imo_exemption_code => 'pleasure_yacht_not_trading',
    p_responsible_office_unit_id => (select v::uuid from _vi_ctx where k = 'office')
  );
  insert into _vi_ctx values ('exempt_ship', v_ex::text);
end $$;

select is(
  (select imo_exemption_code from fleet.ship where id = (select v::uuid from _vi_ctx where k = 'exempt_ship')),
  'pleasure_yacht_not_trading',
  'PA-2: in-service ship with IMO exemption accepted'
);

-- 11. Status transition out of under_construction without flag rejected
select throws_ok(
  $$select api.ship_update_particulars(
      p_ship_id => (select v::uuid from _vi_ctx where k = 'nb_ship'),
      p_expected_row_version => 1,
      p_reason => 'Try entering service without flag',
      p_status => 'in_service'
    )$$,
  '22023',
  'flag_required_for_status',
  'PA-2: leaving under_construction without flag rejected'
);

-- 12-14. All 3 flag delegation resolvers return flag_not_declared when flag_code is null
reset role;
select is(
  (private.resolve_certificate_issuance_policy((select v::uuid from _vi_ctx where k = 'nb_ship'), 'SC', 'full_term', now(), null)->>'reason_code'),
  'flag_not_declared',
  'PA-2: resolve_certificate_issuance_policy returns flag_not_declared for undeclared flag'
);
select is(
  (private.resolve_survey_authorization((select v::uuid from _vi_ctx where k = 'nb_ship'), (select id from core.survey_audit_catalog limit 1), now(), null)->>'reason_code'),
  'flag_not_declared',
  'PA-2: resolve_survey_authorization returns flag_not_declared for undeclared flag'
);
select is(
  (private.resolve_plan_authorization((select v::uuid from _vi_ctx where k = 'nb_ship'), (select code from core.plan_approval_type limit 1), now(), null)->>'reason_code'),
  'flag_not_declared',
  'PA-2: resolve_plan_authorization returns flag_not_declared for undeclared flag'
);

-- 15-16. ship_assign_imo succeeds once, clears exemption, and rejects second assignment
set local role int_manager;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _vi_ctx where k = 'mgr'), 'role', 'int_manager')::text, true);

select is(
  api.ship_assign_imo(
    (select v::uuid from _vi_ctx where k = 'exempt_ship'),
    '9500027',
    1,
    'IMO assigned by IHS'
  ),
  2,
  'PA-2: ship_assign_imo assigns valid IMO and bumps row_version'
);

select ok(
  (select imo_number = '9500027' and imo_exemption_code is null
     from fleet.ship where id = (select v::uuid from _vi_ctx where k = 'exempt_ship')),
  'PA-2: ship_assign_imo clears imo_exemption_code'
);

select throws_ok(
  $$select api.ship_assign_imo(
      (select v::uuid from _vi_ctx where k = 'exempt_ship'),
      '9500039',
      2,
      'Try reassigning IMO'
    )$$,
  '22023',
  'imo_already_assigned',
  'PA-2: ship_assign_imo rejects second assignment'
);

select * from finish();
rollback;
