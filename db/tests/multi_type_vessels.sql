-- pgTAP tests for Option A: Multi-type vessels (e.g. Oil/Chemical Tanker OT + CT)
begin;
set local search_path = public, extensions;
select plan(20);

create temporary table _mtv_ctx (k text primary key, v text) on commit drop;
grant all on _mtv_ctx to int_coordinator, int_manager, int_surveyor, int_sysadmin;

do $$
declare
  v_mgr uuid;
  v_surv uuid;
  v_eng uuid;
  v_office uuid;
  v_ship uuid;
  v_add_id uuid;
  v_proj uuid;
  v_req uuid;
  v_job uuid;
  v_cl_ann_cat integer;
  v_inst uuid;
  v_flag_code varchar(3);
  v_ct_notation_id integer;
begin
  select id into v_mgr from iam.app_user where email = 'manager.shanghai@test.mms.local' limit 1;
  select id into v_surv from iam.app_user where email = 'surveyor.shanghai@test.mms.local' limit 1;
  select id into v_eng from iam.app_user where email = 'planapproval.central@test.mms.local' limit 1;
  select id into v_office from core.org_unit where unit_type = 'station' and name ilike '%Shanghai%' limit 1;
  if v_office is null then
    select id into v_office from core.org_unit where unit_type = 'station' and active is true limit 1;
  end if;
  select code into v_flag_code from core.flag where is_active is true order by code limit 1;

  -- Create a fresh Oil Tanker (primary OT / OT)
  insert into fleet.ship (
    imo_number, name, flag_code, gross_tonnage, build_year,
    status, responsible_office_unit_id, is_international_voyage, is_commercial
  ) values (
    '9998884', 'MT DUAL CHEM OIL', v_flag_code, 25000, 2022,
    'in_service', v_office, true, true
  )
  returning id into v_ship;

  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary)
  values (v_ship, 'OT', 'OT', true);

  -- Ensure manager has global int_manager session for RPC tests
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_mgr::text, 'role', 'int_manager')::text, true);

  insert into _mtv_ctx values
    ('mgr', v_mgr::text),
    ('surv', v_surv::text),
    ('eng', v_eng::text),
    ('office', v_office::text),
    ('flag', v_flag_code::text),
    ('ship', v_ship::text);

  -- Create a PA project linked to this ship
  insert into pa.project (project_no, project_kind, title, status, office_unit_id, handling_unit_id, created_by, updated_by)
  values ('PA-MTV-001', 'newbuilding', 'Multi-type Tanker PA Test', 'open', v_office, v_office, v_mgr, v_mgr)
  returning id into v_proj;

  insert into pa.project_vessel (project_id, ship_id, rules_edition, is_active, created_by, updated_by)
  values (v_proj, v_ship, '2026', true, v_mgr, v_mgr);

  insert into _mtv_ctx values ('proj', v_proj::text);

  -- Clear engineer's PA_2A and PA_2K cells for clean isolation
  delete from qual.staff_matrix_entry
   where user_id = v_eng
     and row_code in ('PA_2A', 'PA_2K');

  -- Clear surveyor's OIL / CHEM class cells for clean isolation
  delete from qual.staff_matrix_entry
   where user_id = v_surv
     and row_code in ('OIL', 'CHEM')
     and col_code = 'FIS_ANNUAL';

  -- Find CL Annual catalog item
  select id into v_cl_ann_cat
    from core.survey_audit_catalog
   where certificate_type_code = 'CL'
     and survey_audit_type_code = 'A'
   limit 1;

  -- Create a survey job with a CL Annual line for the ship
  insert into survey.job (ship_id, job_type, job_status, office_unit_id, handling_unit_id, created_by, updated_by)
  values (v_ship, 'survey', 'assigned', v_office, v_office, v_mgr, v_mgr)
  returning id into v_job;

  insert into survey.survey_line (job_id, survey_catalog_id, created_by, updated_by)
  values (v_job, v_cl_ann_cat, v_mgr, v_mgr);

  insert into _mtv_ctx values ('job', v_job::text);

  -- Create an active flag delegation instrument with a CT-only IBC row and a BC-only IMSBC row
  delete from core.ro_delegation_instrument where flag_code = v_flag_code and status = 'active';
  insert into core.ro_delegation_instrument (
    flag_code, instrument_type, reference_no, title, version_no, status, effective_period, approved_by, approved_at, created_by, updated_by
  ) values (
    v_flag_code, 'ro_agreement', 'RO-MTV-TEST-001', 'MTV Test RO Agreement', 99, 'active',
    tstzrange(now() - interval '30 days', null), v_eng, now(), v_mgr, v_mgr
  )
  returning id into v_inst;

  insert into core.flag_cert_matrix (
    instrument_id, flag_code, cert_code, ship_type_iacs,
    full_term_auth, short_term_auth, conditional_auth, endorse_auth,
    created_by, updated_by
  ) values
    (v_inst, v_flag_code, 'IBC', 'CT', 'full', 'full', 'full', 'full', v_mgr, v_mgr),
    (v_inst, v_flag_code, 'IMSBC', 'BC', 'full', 'full', 'full', 'full', v_mgr, v_mgr);

  -- Find or create a CT-only class notation
  select cn.id into v_ct_notation_id
    from core.class_notation cn
    join core.class_notation_ship_type st on st.notation_id = cn.id
   where cn.is_active is true
     and cn.superseded_by is null
     and st.vessel_type_code = 'CT'
     and not exists (
       select 1 from core.class_notation_ship_type st2
        where st2.notation_id = cn.id and st2.vessel_type_code = 'OT'
     )
   limit 1;

  if v_ct_notation_id is not null then
    insert into _mtv_ctx values ('ct_notation_id', v_ct_notation_id::text);
  end if;
end $$;

-- Switch to int_manager for RPC calls
set local role int_manager;

-- 1. Rejects adding duplicate of existing type (OT, OT)
select throws_ok(
  $$select api.ship_type_add((select v::uuid from _mtv_ctx where k = 'ship'), 'OT', 'OT', false, 'Duplicate existing')$$,
  '23505',
  'ship_type_already_exists',
  'ship_type_add rejects duplicate of existing ship type'
);

-- 2. Adds Chemical Tanker (CT, CT) as vessel type
do $$
declare
  v_id uuid;
begin
  v_id := api.ship_type_add(
    (select v::uuid from _mtv_ctx where k = 'ship'),
    'CT', 'CT', false, 'Dual Oil/Chemical Tanker certification'
  );
  insert into _mtv_ctx values ('add_id', v_id::text);
end $$;

select ok(
  (select v is not null from _mtv_ctx where k = 'add_id'),
  'ship_type_add succeeds for CT/CT on OT ship'
);

-- 3. Rejects duplicate vessel type (CT, CT)
select throws_ok(
  $$select api.ship_type_add((select v::uuid from _mtv_ctx where k = 'ship'), 'CT', 'CT', false, 'Duplicate secondary')$$,
  '23505',
  'ship_type_already_exists',
  'ship_type_add rejects duplicate ship type'
);

-- 4. api.ships exposes all_types_iacs = {CT,OT} and all_types_mms = {CT,OT}
select is(
  (select array_to_string(all_types_iacs, ',') || '|' || array_to_string(all_types_mms, ',')
     from api.ships where id = (select v::uuid from _mtv_ctx where k = 'ship')),
  'CT,OT|CT,OT',
  'api.ships exposes combined all_types_iacs and all_types_mms'
);

-- 5. api.ship_detail includes vesselTypes with both primary OT and secondary CT
select is(
  (select jsonb_array_length(api.ship_detail((select v::uuid from _mtv_ctx where k = 'ship'))->'vesselTypes')),
  2,
  'api.ship_detail includes unified vesselTypes array with 2 types'
);

reset role;
-- 6. Condition evaluator: eq OT is TRUE, eq CT is TRUE, neq OT is FALSE, neq BC is TRUE
select is(
  (select state from private.evaluate_ship_condition((select v::uuid from _mtv_ctx where k = 'ship'), 'vessel_type_iacs', 'eq', 'OT')),
  'TRUE',
  'evaluate_ship_condition: vessel_type_iacs eq OT is TRUE on OT+CT ship'
);

select is(
  (select state from private.evaluate_ship_condition((select v::uuid from _mtv_ctx where k = 'ship'), 'vessel_type_iacs', 'eq', 'CT')),
  'TRUE',
  'evaluate_ship_condition: vessel_type_iacs eq CT is TRUE on OT+CT ship'
);

select is(
  (select state from private.evaluate_ship_condition((select v::uuid from _mtv_ctx where k = 'ship'), 'vessel_type_iacs', 'neq', 'OT')),
  'FALSE',
  'evaluate_ship_condition: vessel_type_iacs neq OT is FALSE on OT+CT ship (blocks OPP Form A)'
);

select is(
  (select state from private.evaluate_ship_condition((select v::uuid from _mtv_ctx where k = 'ship'), 'vessel_type_iacs', 'neq', 'BC')),
  'TRUE',
  'evaluate_ship_condition: vessel_type_iacs neq BC is TRUE on OT+CT ship'
);

-- 7. Plan Approval scope cols & applicable scope cols
select is(
  (select array_to_string(private.pa_ship_scope_cols((select v::uuid from _mtv_ctx where k = 'ship')), ',')),
  'BULK_OIL,CHEM_GAS',
  'pa_ship_scope_cols returns BULK_OIL,CHEM_GAS for OT+CT ship'
);

select is(
  (select array_to_string(private.pa_ship_applicable_scope_cols((select v::uuid from _mtv_ctx where k = 'ship'), 'PA_2K'), ',')),
  'CHEM_GAS',
  'pa_ship_applicable_scope_cols skips N/A BULK_OIL for PA_2K (IBC) on OT+CT ship'
);

-- 8. Plan Approval qualification: PA_2A requires BOTH BULK_OIL and CHEM_GAS; PA_2K requires CHEM_GAS only
reset role;
do $$
declare
  v_eng uuid := (select v::uuid from _mtv_ctx where k = 'eng');
  v_mgr uuid := (select v::uuid from _mtv_ctx where k = 'mgr');
begin
  -- Grant PA_2A only for BULK_OIL, and PA_2K for CHEM_GAS
  insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, grant_reason, granted_by)
  values
    (v_eng, 'PA_2A', 'BULK_OIL', 'Q', 'active', tstzrange(now() - interval '1 day', null), 'MTV test', v_mgr),
    (v_eng, 'PA_2K', 'CHEM_GAS', 'Q', 'active', tstzrange(now() - interval '1 day', null), 'MTV test', v_mgr);
end $$;

select is(
  private.pa_user_qualified_for_project_discipline(
    (select v::uuid from _mtv_ctx where k = 'eng'),
    (select v::uuid from _mtv_ctx where k = 'proj'),
    'PA_2A'
  ),
  false,
  'PA_2A on OT+CT vessel rejects engineer holding BULK_OIL only (missing CHEM_GAS)'
);

select is(
  private.pa_user_qualified_for_project_discipline(
    (select v::uuid from _mtv_ctx where k = 'eng'),
    (select v::uuid from _mtv_ctx where k = 'proj'),
    'PA_2K'
  ),
  true,
  'PA_2K (IBC) on OT+CT vessel accepts engineer holding CHEM_GAS only'
);

do $$
declare
  v_eng uuid := (select v::uuid from _mtv_ctx where k = 'eng');
  v_mgr uuid := (select v::uuid from _mtv_ctx where k = 'mgr');
begin
  insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, grant_reason, granted_by)
  values (v_eng, 'PA_2A', 'CHEM_GAS', 'Q', 'active', tstzrange(now() - interval '1 day', null), 'MTV test', v_mgr);
end $$;

select is(
  private.pa_user_qualified_for_project_discipline(
    (select v::uuid from _mtv_ctx where k = 'eng'),
    (select v::uuid from _mtv_ctx where k = 'proj'),
    'PA_2A'
  ),
  true,
  'PA_2A on OT+CT vessel accepts engineer holding both BULK_OIL and CHEM_GAS'
);

-- 9. Surveyor Class Qualification Matrix: OIL-only surveyor fails CL Annual on OT+CT ship; OIL+CHEM succeeds
do $$
declare
  v_surv uuid := (select v::uuid from _mtv_ctx where k = 'surv');
  v_mgr uuid := (select v::uuid from _mtv_ctx where k = 'mgr');
begin
  insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, grant_reason, granted_by)
  values (v_surv, 'OIL', 'FIS_ANNUAL', 'Q', 'active', tstzrange(now() - interval '1 day', null), 'MTV test', v_mgr);
end $$;

select is(
  array_to_string(private.job_missing_competence_cells((select v::uuid from _mtv_ctx where k = 'job'), (select v::uuid from _mtv_ctx where k = 'surv')), ','),
  'CHEM:FIS_ANNUAL',
  'Surveyor with OIL:FIS_ANNUAL only is missing CHEM:FIS_ANNUAL on OT+CT ship CL Annual job'
);

do $$
declare
  v_surv uuid := (select v::uuid from _mtv_ctx where k = 'surv');
  v_mgr uuid := (select v::uuid from _mtv_ctx where k = 'mgr');
begin
  insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, grant_reason, granted_by)
  values (v_surv, 'CHEM', 'FIS_ANNUAL', 'Q', 'active', tstzrange(now() - interval '1 day', null), 'MTV test', v_mgr);
end $$;

select is(
  array_to_string(private.job_missing_competence_cells((select v::uuid from _mtv_ctx where k = 'job'), (select v::uuid from _mtv_ctx where k = 'surv')), ','),
  '',
  'Surveyor with both OIL:FIS_ANNUAL and CHEM:FIS_ANNUAL has zero missing cells on OT+CT ship CL Annual job'
);

-- 10. Flag delegation: CT-restricted IBC row passes vessel scope guardrail on OT+CT vessel; BC-restricted IMSBC row rejects
select is(
  ((private.resolve_certificate_issuance_policy(
    (select v::uuid from _mtv_ctx where k = 'ship'),
    'IBC', 'full_term', now(), null, '{}'::jsonb, false
  )->>'reason_code') is distinct from 'vessel_outside_matrix_scope')::text
  || '|' ||
  (private.resolve_certificate_issuance_policy(
    (select v::uuid from _mtv_ctx where k = 'ship'),
    'IMSBC', 'full_term', now(), null, '{}'::jsonb, false
  )->>'reason_code'),
  'true|vessel_outside_matrix_scope',
  'Flag delegation passes vessel scope for CT-scoped IBC and rejects BC-scoped IMSBC on OT+CT vessel'
);

-- 11. Remove primary OT auto-promotes CT to primary; cannot remove last remaining type
set local role int_manager;
do $$
declare
  v_ot_id uuid;
begin
  select id into v_ot_id
    from api.ship_types
   where ship_id = (select v::uuid from _mtv_ctx where k = 'ship')
     and type_iacs = 'OT'
   limit 1;
  perform api.ship_type_remove(v_ot_id, 'Converted to chemical tanker only');
end $$;

select is(
  (select type_iacs || '|' || array_to_string(all_types_iacs, ',') from api.ships where id = (select v::uuid from _mtv_ctx where k = 'ship')),
  'CT|CT',
  'ship_type_remove of primary OT auto-promotes CT to primary'
);

select is(
  (select is_primary from api.ship_types where id = (select v::uuid from _mtv_ctx where k = 'add_id')),
  true,
  'remaining CT row is marked is_primary = true after OT removal'
);

select throws_ok(
  $$select api.ship_type_remove((select v::uuid from _mtv_ctx where k = 'add_id'), 'Try removing last type')$$,
  '22023',
  'cannot_remove_last_ship_type',
  'ship_type_remove refuses to remove the last remaining vessel type'
);

select * from finish();
rollback;
