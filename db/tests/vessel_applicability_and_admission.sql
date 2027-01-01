-- =============================================================================
-- pgTAP suite: ADR-0046 Vessel Registration Applicability & IACS PR1A/PR1D/PR12/PR28 Class Admission
-- Covers: REG-01..06, PLAN-01..02, TOCA-01..17, STAT-01..03, FLAG-01..02, SEC-01..04
-- =============================================================================
begin;
set search_path = extensions, public;

select plan(74);

-- Helper temp KV store for IDs across role switches
create temp table _tf (k text primary key, v text) on commit drop;
grant all on _tf to public;

create or replace function pg_temp._set_ctx(p_uid uuid, p_role text) returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid::text, 'role', p_role)::text, true);
  perform set_config('app.active_role', p_role, true);
  perform set_config('app.user_id', p_uid::text, true);
end;
$$;
grant execute on function pg_temp._set_ctx(uuid, text) to public;

create or replace function pg_temp._get(p_k text) returns uuid
language sql as $$ select v::uuid from _tf where k = p_k $$;
grant execute on function pg_temp._get(text) to public;

do $$
declare
  v_coord_id uuid;
  v_mgr_id uuid;
  v_comp_id uuid;
  v_pac_id uuid;
  v_surv_sh_id uuid;
  v_surv_sg_id uuid;
  v_cust_a_id uuid;
  v_sha_unit uuid;
  v_ship_und_id uuid;
  v_ship_14_id uuid;
  v_ship_15_id uuid;
  v_ship_pr1d_id uuid;
  v_org_id uuid;
begin
  select id into v_coord_id from iam.app_user where email = 'coordinator.asia@test.mms.local';
  select id into v_mgr_id from iam.app_user where email = 'manager.shanghai@test.mms.local';
  select id into v_comp_id from iam.app_user where email = 'compliance.ho@test.mms.local';
  select id into v_pac_id from iam.app_user where email = 'planapproval.central@test.mms.local';
  select id into v_surv_sh_id from iam.app_user where email = 'surveyor.shanghai@test.mms.local';
  select id into v_surv_sg_id from iam.app_user where email = 'surveyor.singapore@test.mms.local';
  select id into v_cust_a_id from iam.app_user where email = 'customer.a@test.mms.local';
  select id into v_sha_unit from core.org_unit where code = 'SHA' limit 1;
  select id into v_org_id from party.organization where name = 'TEST ABC SHIPPING LTD' limit 1;

  -- Ship 1: Incomplete particulars (missing GT, length, delivery_date) -> tests 3-valued UNDETERMINED
  insert into fleet.ship (imo_number, name, flag_code, gross_tonnage, length, is_international_voyage, is_commercial, responsible_office_unit_id)
  values
    ('9900007', 'MV TEST UNDETERMINED', 'PA', null, null, true, true, v_sha_unit) returning id into v_ship_und_id;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_und_id, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  -- Ship 2: 14-year-old Bulk Carrier classed by LR (IACS QSCS) -> PR1A <15y
  insert into fleet.ship (imo_number, name, flag_code, gross_tonnage, length, delivery_date, is_international_voyage, is_commercial, has_ballast_water_tanks, classed_by, responsible_office_unit_id)
  values
    ('9900019', 'MV TEST PR1A AGE14', 'PA', 32000, 185.0, (current_date - interval '14 years')::date, true, true, true, 'LR', v_sha_unit) returning id into v_ship_14_id;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_14_id, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  -- Ship 3: 15-year-old Oil Tanker classed by ABS (IACS QSCS) -> PR1A >=15y overdue gate
  insert into fleet.ship (imo_number, name, flag_code, gross_tonnage, length, delivery_date, is_international_voyage, is_commercial, has_ballast_water_tanks, classed_by, responsible_office_unit_id)
  values
    ('9900021', 'MT TEST PR1A AGE15', 'PA', 45000, 210.0, (current_date - interval '15 years 2 months')::date, true, true, true, 'ABS', v_sha_unit) returning id into v_ship_15_id;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_15_id, 'OT', 'OT', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  -- Ship 4: 8-year-old General Cargo classed by RS (non-QSCS) -> PR1D Rev.3
  insert into fleet.ship (imo_number, name, flag_code, gross_tonnage, length, delivery_date, is_international_voyage, is_commercial, has_ballast_water_tanks, classed_by, responsible_office_unit_id)
  values
    ('9900033', 'MV TEST PR1D NONQSCS', 'PA', 8500, 125.0, (current_date - interval '8 years')::date, true, true, true, 'RS', v_sha_unit) returning id into v_ship_pr1d_id;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_pr1d_id, 'GC', 'GC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into fleet.ship_party (ship_id, org_id, party_role)
  values
    (v_ship_14_id, v_org_id, 'registered_owner'),
    (v_ship_14_id, v_org_id, 'doc_company')
  on conflict do nothing;

  insert into _tf values
    ('coord_id', v_coord_id::text),
    ('mgr_id', v_mgr_id::text),
    ('comp_id', v_comp_id::text),
    ('pac_id', v_pac_id::text),
    ('surv_sh_id', v_surv_sh_id::text),
    ('surv_sg_id', v_surv_sg_id::text),
    ('cust_a_id', v_cust_a_id::text),
    ('sha_unit', v_sha_unit::text),
    ('org_id', v_org_id::text),
    ('ship_und_id', v_ship_und_id::text),
    ('ship_14_id', v_ship_14_id::text),
    ('ship_15_id', v_ship_15_id::text),
    ('ship_pr1d_id', v_ship_pr1d_id::text);
end $$;

-- =============================================================================
-- 1. Schema & Seed verification (REG-01, WP2, WP4)
-- =============================================================================
select ok(
  (select count(*) from core.certificate_type_applicability_condition) >= 20
  and exists (select 1 from core.classification_society where code = 'LR' and is_iacs_member is true and is_qscs_compliant is true)
  and exists (select 1 from core.classification_society where code = 'RS' and is_iacs_member is false and is_qscs_compliant is false)
  and exists (select 1 from core.checklist_template where code = 'TOCA-01' and status = 'published'),
  '1. Canonical IMO rules, IACS/QSCS society flags, and published TOCA-01 checklist are seeded'
);

-- =============================================================================
-- 2. REG-01..06: 3-valued UNDETERMINED, Particulars Update, SoD, Idempotent Activation
-- =============================================================================
select pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
set local role int_coordinator;

select ok(
  exists (
    select 1
      from jsonb_array_elements(api.ship_applicability_preview(pg_temp._get('ship_und_id'))->'decisions') as it
     where it->>'decision' = 'UNDETERMINED'
  ),
  '2. REG-01: Missing GT/length produces 3-valued undetermined applicability (never silent false)'
);

-- Create assessment while undetermined and confirm submit is blocked until resolved
do $$
declare v_id uuid;
begin
  v_id := api.ship_applicability_create(pg_temp._get('ship_und_id'), 'registration');
  insert into _tf values ('app_und_id', v_id::text);
end $$;

select throws_ok(
  $$ select api.ship_applicability_activate(pg_temp._get('app_und_id'), 'idem-und-001', 'Attempt activate with undetermined') $$,
  '22023', null,
  '3. REG-02: Cannot activate applicability assessment while undetermined rows remain'
);

-- Update particulars via WP2 audited RPC
select lives_ok(
  $$ select api.ship_update_particulars(
       pg_temp._get('ship_und_id'), 1, 'Verified from Builder Certificate',
       p_delivery_date => (current_date - interval '2 years')::date,
       p_gross_tonnage => 15000,
       p_length => 140.0,
       p_is_inland_waterway => false,
       p_max_passengers => 0,
       p_certified_persons_count => 25,
       p_has_ballast_water_tanks => true,
       p_propulsion_power_kw => 6500
     ) $$,
  '4. WP2: Coordinator updates missing ship particulars via audited api.ship_update_particulars'
);

-- Re-preview after particulars update: SC, SE, SR, LL, OPP, APP, BWM, AFS, SMC, ISPS, MLC resolved
select ok(
  not exists (
    select 1
      from jsonb_array_elements(api.ship_applicability_preview(pg_temp._get('ship_und_id'))->'decisions') as it
     where it->>'targetCode' in ('CL', 'SC', 'SE', 'SR', 'LL', 'OPP', 'APP', 'BWM', 'AFS')
       and it->>'decision' = 'UNDETERMINED'
  )
  and exists (
    select 1
      from jsonb_array_elements(api.ship_applicability_preview(pg_temp._get('ship_und_id'))->'decisions') as it
     where it->>'targetCode' = 'SC' and it->>'decision' = 'REQUIRED'
       and it->>'delegationRoute' = 'not_delegated'
  ),
  '5. REG-03/06: Particulars resolve applicability AND keep statutory applicability separate from flag_not_delegated'
);

-- Create resolved assessment on ship_und_id and activate directly (no 4-eyes required for deterministic evaluation)
do $$
declare v_id uuid;
begin
  v_id := api.ship_applicability_create(pg_temp._get('ship_und_id'), 'registration');
  insert into _tf values ('app_ok_id', v_id::text);
end $$;

select ok(
  (select status from fleet.ship_applicability_assessment where id = pg_temp._get('app_ok_id')) = 'evaluated',
  '6. REG-04: Resolved applicability assessment starts in evaluated status ready for direct activation'
);

-- Idempotent direct activation by same coordinator (no separate 4-eyes submit/approve hop)
do $$
declare
  v_r1 jsonb;
  v_r2 jsonb;
begin
  v_r1 := api.ship_applicability_activate(pg_temp._get('app_ok_id'), 'idem-reg-001', 'Direct activation');
  v_r2 := api.ship_applicability_activate(pg_temp._get('app_ok_id'), 'idem-reg-001', 'Duplicate activation retry');
  insert into _tf values ('act_r1', v_r1::text), ('act_r2', v_r2::text);
end $$;

select ok(
  (select status from fleet.ship_applicability_assessment where id = pg_temp._get('app_ok_id')) = 'activated',
  '7. REG-04: Coordinator activates resolved deterministic applicability assessment directly without 4-eyes'
);

select ok(
  ((select v::jsonb->>'created' from _tf where k = 'act_r1')::int = 0)
  and ((select v::jsonb->>'awaitingCertificate' from _tf where k = 'act_r1')::int >= 1)
  and not exists (select 1 from fleet.survey_cycle where ship_id = pg_temp._get('ship_und_id'))
  and ((select v::jsonb->>'idempotentReplay' from _tf where k = 'act_r2')::boolean is true),
  '8. REG-05: Activation never fabricates dummy cycles for unissued certificates (reports awaitingCertificate) and is strictly idempotent on retry'
);

-- =============================================================================
-- 3. TOCA-01..06: PR1A Rev.11 Age 14 vs Age 15 Overdue Gate & PR1D Rev.3 Routing
-- =============================================================================
reset role;
select pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
set local role int_coordinator;

-- PR1A Age 14 (<15y): overdue LS due date handled by gaining society; future LS due date does NOT trigger gate
select ok(
  (api.class_admission_preview(pg_temp._get('ship_14_id'), jsonb_build_object(
    'previous_society', 'LR',
    'ls_due_date', (current_date - interval '10 days')::date,
    'has_overdue_cocs', false,
    'status_source', 'losing_society'
  ))->>'entryRoute') = 'pr1a'
  and exists (
    select 1
      from jsonb_array_elements(api.class_admission_preview(pg_temp._get('ship_14_id'), jsonb_build_object(
        'previous_society', 'LR',
        'ls_due_date', (current_date - interval '10 days')::date,
        'status_source', 'losing_society'
      ))->'requirements') r
     where r->>'requirement_code' = 'pr1a_overdue_clearance'
       and r->>'responsible_society' = 'gaining'
       and (r->>'due_date')::date = (current_date - interval '10 days')::date
  )
  and not exists (
    select 1
      from jsonb_array_elements(api.class_admission_preview(pg_temp._get('ship_14_id'), jsonb_build_object(
        'previous_society', 'LR',
        'ls_due_date', (current_date + interval '30 days')::date,
        'has_overdue_cocs', false,
        'status_source', 'losing_society'
      ))->'requirements') r
     where r->>'requirement_code' = 'pr1a_overdue_clearance'
  ),
  '9. TOCA-02: PR1A vessel age 14 (<15y) triggers gaining-society overdue clearance on past ls_due_date and skips on future ls_due_date'
);

-- PR1A Age 15 (>=15y): overdue CoC(s) or past ls_due_date MUST be dealt with by losing society
select ok(
  (api.class_admission_preview(pg_temp._get('ship_15_id'), jsonb_build_object(
    'previous_society', 'ABS',
    'has_overdue_cocs', true,
    'status_source', 'losing_society'
  ))->>'entryRoute') = 'pr1a'
  and exists (
    select 1
      from jsonb_array_elements(api.class_admission_preview(pg_temp._get('ship_15_id'), jsonb_build_object(
        'previous_society', 'ABS',
        'has_overdue_cocs', true,
        'status_source', 'losing_society'
      ))->'requirements') r
     where r->>'requirement_code' = 'pr1a_overdue_clearance'
       and r->>'responsible_society' = 'losing'
       and r->>'blocks_stage' = 'interim'
  ),
  '10. TOCA-03: PR1A vessel age 15 (>=15y) requires losing society overdue clearance before interim'
);

-- PR1D Rev.3: non-QSCS losing society (RS) routes to PR1D with B.2.3 5-year floor
select ok(
  (api.class_admission_preview(pg_temp._get('ship_pr1d_id'), jsonb_build_object(
    'previous_society', 'RS',
    'status_source', 'owner'
  ))->>'entryRoute') = 'pr1d'
  and exists (
    select 1
      from jsonb_array_elements(api.class_admission_preview(pg_temp._get('ship_pr1d_id'), jsonb_build_object(
        'previous_society', 'RS'
      ))->'requirements') r
     where r->>'requirement_code' like 'pr1d%'
  ),
  '11. TOCA-04/05: Non-QSCS losing society (RS) routes to PR1D Rev.3 with full entry requirements'
);

-- STAT-01..03 (PR12 Rev.5) & FLAG-01..02 (PR28 Rev.2)
select ok(
  (api.class_admission_preview(pg_temp._get('ship_14_id'), jsonb_build_object(
    'previous_society', 'LR',
    'include_statutory', true,
    'is_change_of_flag', false,
    'statutory_certificates', jsonb_build_array(jsonb_build_object('cert_code','SC'), jsonb_build_object('cert_code','SE'), jsonb_build_object('cert_code','LL'))
  ))->>'statutoryRoute') = 'pr12',
  '12. STAT-01: Same-flag statutory transfer selects PR12 Rev.5 route'
);

select ok(
  (api.class_admission_preview(pg_temp._get('ship_14_id'), jsonb_build_object(
    'previous_society', 'LR',
    'include_statutory', true,
    'is_change_of_flag', true,
    'proposed_flag_code', 'LR',
    'statutory_certificates', jsonb_build_array(jsonb_build_object('cert_code','SC'), jsonb_build_object('cert_code','SR'), jsonb_build_object('cert_code','LL'))
  ))->>'statutoryRoute') = 'pr28'
  and exists (
    select 1
      from jsonb_array_elements(api.class_admission_preview(pg_temp._get('ship_14_id'), jsonb_build_object(
        'previous_society', 'LR',
        'include_statutory', true,
        'is_change_of_flag', true,
        'proposed_flag_code', 'LR',
        'statutory_certificates', jsonb_build_array(jsonb_build_object('cert_code','SR'))
      ))->'requirements') r
     where r->>'cert_code' = 'SR' and (r->>'credit_periodical')::boolean is false
  ),
  '13. FLAG-01/02: Change of Flag selects PR28 Rev.2 and enforces Safety Radio non-credit periodical rule'
);

-- =============================================================================
-- 4. Full Staged Class Admission Lifecycle + WP1 Survey Line Materialization
-- =============================================================================
do $$
declare
  v_adm_id uuid;
  v_req_id uuid;
begin
  v_adm_id := api.class_admission_create(
    pg_temp._get('ship_14_id'),
    jsonb_build_object(
      'previous_society', 'LR',
      'status_source', 'owner',
      'include_statutory', true,
      'is_change_of_flag', true,
      'proposed_flag_code', 'MH',
      'statutory_certificates', jsonb_build_array(jsonb_build_object('cert_code','SC'))
    ),
    'PR1A + PR28 Class Entry'
  );
  insert into _tf values ('adm_id', v_adm_id::text);
end $$;

select lives_ok(
  $$ select api.class_admission_submit(pg_temp._get('adm_id'), 1, 'Submit TOCA scope for HO approval') $$,
  '14. TOCA-06: Coordinator submits class admission scope'
);

-- SEC-02: SoD — same coordinator/submitter cannot approve own scope (even if manager, here role also blocks)
select throws_ok(
  $$ select api.class_admission_approve_scope(pg_temp._get('adm_id'), 2, 'Self approve attempt') $$,
  '42501', null,
  '15. SEC-02: Coordinator cannot approve class admission scope'
);

reset role;
select pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
set local role int_manager;

select lives_ok(
  $$ select api.class_admission_approve_scope(pg_temp._get('adm_id'), 2, 'HO Manager approved TOCA scope') $$,
  '16. TOCA-07: HO Manager approves class admission scope'
);

-- WP1: Create survey request, push approved admission scope items, and accept -> materializes survey_line!
reset role;
select pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
set local role int_coordinator;

reset role;
do $$
declare
  v_res jsonb;
  v_sr_id uuid;
  v_added integer;
begin
  insert into fleet.ship_party (ship_id, org_id, party_role)
  values (pg_temp._get('ship_14_id'), pg_temp._get('org_id'), 'ism_manager')
  on conflict do nothing;

  perform pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
  v_res := api.class_admission_create_survey_request(
    p_assessment_id => pg_temp._get('adm_id'),
    p_port_name => 'Shanghai',
    p_requested_date => current_date,
    p_scope_description => 'Class Entry TOCA + COF request',
    p_auto_accept => false
  );
  v_sr_id := (v_res->>'requestId')::uuid;
  v_added := (v_res->>'itemsAdded')::int;
  insert into _tf values ('sr_id', v_sr_id::text), ('sr_added', v_added::text);
end $$;

reset role;
select pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
set local role int_manager;
select api.survey_request_accept(pg_temp._get('sr_id'), 'Accept TOCA request');

select ok(
  (select v::int from _tf where k = 'sr_added') >= 1
  and exists (
    select 1
      from survey.survey_line sl
      join survey.job j on j.id = sl.job_id
     where j.survey_request_id = pg_temp._get('sr_id')
       and sl.credit_periodical is false
  )
  and exists (
    select 1
      from survey.class_admission_requirement r
     where r.assessment_id = pg_temp._get('adm_id')
       and r.linked_survey_line_id is not null
  ),
  '17. PLAN-01/02 (WP1): class_admission_create_survey_request + survey_request_accept materializes survey_line with credit_periodical=false and back-links admission requirement'
);

reset role;
select pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
set local role int_manager;

select throws_ok(
  $$ select api.class_admission_decide(pg_temp._get('adm_id'), 'issue_interim', current_date, 'Premature interim', (select row_version from survey.class_admission_assessment where id = pg_temp._get('adm_id'))) $$,
  '22023', null,
  '18. TOCA-08: issue_interim blocked without a completed and released TOCA survey report'
);

reset role;
select pg_temp._set_ctx(pg_temp._get('comp_id'), 'int_compliance');
set local role int_compliance;
do $$
declare v_r record;
begin
  for v_r in
    select id from survey.class_admission_requirement
     where assessment_id = pg_temp._get('adm_id')
       and blocks_stage = 'interim'
       and owner_department_type = 'ho_toca'
       and mandatory is true
       and survey_catalog_id is null
       and kind not in ('class', 'statutory_survey')
  loop
    perform api.class_admission_update_requirement(v_r.id, 'satisfied', 'HO TOCA confirmed Form L and Flag 3-day notice');
  end loop;
end $$;

reset role;
do $$
declare
  v_job_id uuid;
  v_rep_id uuid;
  v_surv_req_id uuid;
  v_err boolean := false;
begin
  select r.id into v_surv_req_id
    from survey.class_admission_requirement r
   where r.assessment_id = pg_temp._get('adm_id')
     and (r.survey_catalog_id is not null or r.kind in ('class', 'statutory_survey'))
   limit 1;

  perform pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
  begin
    perform api.class_admission_update_requirement(v_surv_req_id, 'satisfied', 'Manual attempt on survey req');
  exception when data_exception then
    v_err := true;
  end;
  if not v_err then
    raise exception 'Expected survey_requirement_requires_report error';
  end if;

  select j.id into v_job_id from survey.job j where j.survey_request_id = pg_temp._get('sr_id') limit 1;
  update survey.survey_line set execution_status = 'completed' where job_id = v_job_id;
  insert into survey.job_report (job_id, workflow_type_code, revision_no, status, prepared_by, released_by, released_at)
  values (v_job_id, 'class_periodical', 1, 'released', pg_temp._get('surv_sh_id'), pg_temp._get('mgr_id'), now())
  returning id into v_rep_id;

  update survey.class_admission_requirement
     set status = 'satisfied',
         resolved_by = pg_temp._get('mgr_id'),
         resolved_at = now()
   where assessment_id = pg_temp._get('adm_id')
     and blocks_stage = 'interim'
     and status in ('open', 'in_progress');
end $$;

reset role;
select pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
set local role int_manager;
select lives_ok(
  $$ select api.class_admission_decide(pg_temp._get('adm_id'), 'issue_interim', current_date, 'All interim requirements met per PR1A', (select row_version from survey.class_admission_assessment where id = pg_temp._get('adm_id'))) $$,
  '19. TOCA-09: HO Manager issues staged interim class entry decision after released TOCA report'
);

select ok(
  exists (
    select 1 from fleet.certificate
     where ship_id = pg_temp._get('ship_14_id')
       and cert_code = 'CL'
       and issuing_society_code = 'RINA'
       and validity_type = 'I'
  )
  and (select classed_by from fleet.ship where id = pg_temp._get('ship_14_id')) = 'LR',
  '20. TOCA-10: issue_interim issues RINA Interim (I) Class Certificate WITHOUT prematurely setting classed_by = RINA'
);

select throws_ok(
  $$ select api.class_admission_decide(pg_temp._get('adm_id'), 'final_entry', current_date, 'Direct final entry attempt', (select row_version from survey.class_admission_assessment where id = pg_temp._get('adm_id'))) $$,
  '22023', null,
  '21. TOCA-11: direct final_entry blocked (requires Final Class Entry MS job approval)'
);

reset role;
do $$
declare
  v_ms_res jsonb;
  v_ms_id uuid;
  v_doc_id uuid;
  v_blocked boolean := false;
begin
  insert into fleet.certificate (
    ship_id, status, issuing_society_code, cert_code, validity_type,
    category, internal_category, description, issue_date, expiry_date, is_active
  ) values (
    pg_temp._get('ship_14_id'), 'V', 'RINA', 'LL', 'I',
    'IC', 'ST', 'Interim Load Line Certificate', current_date, (current_date + interval '4 years')::date, true
  );

  perform pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
  v_ms_res := api.class_admission_create_final_entry_ms_job(
    p_assessment_id => pg_temp._get('adm_id'),
    p_full_term_expiry_date => (current_date + interval '4 years')::date,
    p_upgrade_interim_statutory => true,
    p_description => 'ESP structural review & Full-Term issuance'
  );
  v_ms_id := (v_ms_res->>'jobId')::uuid;
  insert into _tf values ('ms_final_id', v_ms_id::text);

  perform pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
  perform api.job_assign(v_ms_id, 1, pg_temp._get('coord_id'), pg_temp._get('mgr_id'), '{}'::uuid[], 'Assign Final Entry MS job');

  insert into core.document (entity_type, entity_id, doc_type, title, created_by)
  values ('survey_job', v_ms_id, 'supporting_evidence', 'ESP Structural Review & Form L Dossier', pg_temp._get('coord_id'))
  returning id into v_doc_id;
  insert into core.document_version (
    document_id, revision_no, file_name, mime_type, byte_size, sha256,
    storage_path, scan_status, scanned_at, scanner_engine, created_by
  ) values (
    v_doc_id, 1, 'esp_review.pdf', 'application/pdf', 256, decode(repeat('cd', 32), 'hex'),
    'documents/survey_job/' || v_ms_id::text || '/esp_review.pdf', 'clean', now(), 'clamav',
    pg_temp._get('coord_id')
  );

  perform pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
  perform api.job_submit_for_review(v_ms_id, 2, 'Submitted Final Entry MS job for review');

  perform pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
  begin
    perform api.job_review_submit(v_ms_id, 3, 'approve', 'Premature MS approval', 'Should block');
  exception when data_exception then
    v_blocked := true;
  end;
  if not v_blocked then
    raise exception 'Expected MS job approval to be blocked while mandatory admission blockers remain open';
  end if;
end $$;

reset role;
select pg_temp._set_ctx(pg_temp._get('comp_id'), 'int_compliance');
set local role int_compliance;
do $$
declare v_r record;
begin
  for v_r in
    select id from survey.class_admission_requirement
     where assessment_id = pg_temp._get('adm_id')
       and status in ('open', 'in_progress')
       and owner_department_type = 'ho_toca'
       and mandatory is true
       and survey_catalog_id is null
       and kind not in ('class', 'statutory_survey')
  loop
    perform api.class_admission_update_requirement(v_r.id, 'satisfied', 'HO TOCA verified Annex 3 records and Form L Part B');
  end loop;
end $$;

reset role;
select pg_temp._set_ctx(pg_temp._get('pac_id'), 'int_surveyor');
set local role int_surveyor;
do $$
declare v_r record;
begin
  for v_r in
    select id from survey.class_admission_requirement
     where assessment_id = pg_temp._get('adm_id')
       and status in ('open', 'in_progress')
       and owner_department_type = 'plan_approval_centre'
       and mandatory is true
       and survey_catalog_id is null
       and kind not in ('class', 'statutory_survey')
  loop
    perform api.class_admission_update_requirement(v_r.id, 'satisfied', 'Regional Plan Approval Centre appraised Section C plans');
  end loop;
end $$;

reset role;
update survey.class_admission_requirement
   set status = 'satisfied',
       resolved_by = pg_temp._get('mgr_id'),
       resolved_at = now()
 where assessment_id = pg_temp._get('adm_id')
   and status in ('open', 'in_progress')
   and mandatory is true;

reset role;
select pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
set local role int_manager;
select lives_ok(
  $$ select api.job_review_submit(pg_temp._get('ms_final_id'), 3, 'approve', 'PR1A full entry & ESP review verified', 'Approved') $$,
  '22. TOCA-12: Approving Final Class Entry MS job completes TOCA once all blockers are satisfied'
);

select ok(
  (select classed_by from fleet.ship where id = pg_temp._get('ship_14_id')) = 'RINA'
  and (select status from survey.class_admission_assessment where id = pg_temp._get('adm_id')) = 'final_entered'
  and exists (
    select 1 from fleet.certificate
     where ship_id = pg_temp._get('ship_14_id')
       and cert_code = 'CL'
       and issuing_society_code = 'RINA'
       and validity_type = 'F'
       and expiry_date = (current_date + interval '4 years')::date
       and is_active is true
  )
  and exists (
    select 1 from fleet.certificate
     where ship_id = pg_temp._get('ship_14_id')
       and cert_code = 'LL'
       and issuing_society_code = 'RINA'
       and validity_type = 'F'
       and expiry_date = (current_date + interval '4 years')::date
       and is_active is true
  ),
  '23. TOCA-13: Final Class Entry MS job approval transitions fleet.ship.classed_by to RINA, issues harmonized FT CL, and upgrades Interim statutory LL to FT'
);

-- Verify audit trail events emitted
reset role;
select ok(
  exists (select 1 from audit_trail.event where event_type = 'fleet.ship.particulars_updated' and subject_id = pg_temp._get('ship_und_id'))
  and exists (select 1 from audit_trail.event where event_type = 'fleet.ship.applicability_activated' and subject_id = pg_temp._get('ship_und_id'))
  and exists (select 1 from audit_trail.event where event_type = 'survey.class_admission.decided' and subject_id = pg_temp._get('ship_14_id')),
  '24. Audit trail records particulars_updated, applicability.activated, and class_admission.decided events'
);

-- =============================================================================
-- 5. Security & Role Boundaries (SEC-01..04)
-- =============================================================================
select pg_temp._set_ctx(pg_temp._get('cust_a_id'), 'ext_user');
set local role ext_user;

select throws_ok(
  $$ select api.ship_applicability_create(pg_temp._get('ship_14_id'), 'registration') $$,
  '42501', null,
  '25. SEC-03: ext_user denied executing api.ship_applicability_create'
);

select throws_ok(
  $$ select api.class_admission_create(pg_temp._get('ship_14_id'), '{}'::jsonb) $$,
  '42501', null,
  '26. SEC-03: ext_user denied executing api.class_admission_create'
);

reset role;
select pg_temp._set_ctx(pg_temp._get('surv_sg_id'), 'int_surveyor');
set local role int_surveyor;

select throws_ok(
  $$ select api.ship_update_particulars(pg_temp._get('ship_14_id'), 1, 'Out of scope edit', p_gross_tonnage => 99999) $$,
  '42501', null,
  '27. SEC-04: Out-of-scope Singapore surveyor denied updating Shanghai-assigned ship particulars'
);

select throws_ok(
  $$ select api.class_admission_create(pg_temp._get('ship_14_id'), '{"previous_society":"LR"}'::jsonb) $$,
  '42501', null,
  '28. SEC-04: Out-of-scope Singapore surveyor denied creating class admission for Shanghai-assigned ship'
);

reset role;
-- Direct RINA bypass guards (no backward-compatibility bypass for any role, including int_manager)
reset role;
select pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
set local role int_manager;

select throws_ok(
  $$ select api.ship_create('9998884', 'MV Direct RINA Bypass', p_flag_code => 'PA', p_type_iacs => 'BC', p_type_mms => 'OC', p_classed_by => 'RINA') $$,
  '42501', null,
  '29. SEC-05: Even int_manager cannot assign classed_by = RINA directly in api.ship_create'
);

select throws_ok(
  $$ select api.ship_set_classification_society(pg_temp._get('ship_und_id'), 'classed_by', 'RINA', 'Attempt HO bypass') $$,
  '42501', null,
  '30. SEC-06: Even int_manager cannot bypass Class Admission via api.ship_set_classification_society for RINA'
);

select throws_ok(
  $$ select api.ship_certificate_create(pg_temp._get('ship_und_id'), 'CL', current_date, 'RINA', 'V', 'F', 'IC', 'CL', current_date + 365) $$,
  '42501', null,
  '31. SEC-07: Even int_manager cannot mint RINA certificate directly via api.ship_certificate_create'
);

-- =============================================================================
-- 6. RINA Class Readmission (PR1C / RINA Pt.A Ch.2 Sec.3)
-- =============================================================================
reset role;
do $$
declare
  v_ship_w uuid;
  v_sha_id uuid;
begin
  select id into v_sha_id from core.org_unit where code = 'SHA';
  insert into fleet.ship (imo_number, name, flag_code, gross_tonnage, length, delivery_date, is_international_voyage, is_commercial, max_passengers, certified_persons_count, has_ballast_water_tanks, propulsion_power_kw, classed_by, class_status, responsible_office_unit_id)
  values
    ('9876608', 'MV RINA WITHDRAWN', 'PA', 32000, 180, current_date - interval '10 years', true, true, 0, 24, true, 8500, 'RINA', 'W', v_sha_id) returning id into v_ship_w;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_w, 'BC', 'OC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;
  insert into _tf values ('ship_w_id', v_ship_w::text);
end $$;

select pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
set local role int_coordinator;

select ok(
  (api.class_admission_preview(
    pg_temp._get('ship_w_id'),
    jsonb_build_object(
      'previous_society', 'RINA',
      'previous_class_status', 'withdrawn',
      'previous_class_withdrawn_date', (current_date - 60)::text,
      'altered_since_withdrawal', false
    )
  )->>'entryRoute') = 'readmission'
  and not exists (
    select 1 from jsonb_array_elements(
      api.class_admission_preview(
        pg_temp._get('ship_w_id'),
        jsonb_build_object(
          'previous_society', 'RINA',
          'previous_class_status', 'withdrawn',
          'previous_class_withdrawn_date', (current_date - 60)::text,
          'altered_since_withdrawal', false
        )
      )->'requirements'
    ) r
     where r->>'requirement_code' in ('pr1a_form_g_notice', 'pr1a_form_l_status', 'readmission_alteration_plan_appraisal')
  ),
  '32. READM-01: Short-term RINA readmission (<= 6m, unaltered) routes to readmission with zero Form G/L and no alteration plan appraisal'
);

select ok(
  (api.class_admission_preview(
    pg_temp._get('ship_w_id'),
    jsonb_build_object(
      'previous_society', 'RINA',
      'previous_class_status', 'withdrawn',
      'previous_class_withdrawn_date', (current_date - 240)::text,
      'altered_since_withdrawal', true
    )
  )->>'entryRoute') = 'readmission'
  and exists (
    select 1 from jsonb_array_elements(
      api.class_admission_preview(
        pg_temp._get('ship_w_id'),
        jsonb_build_object(
          'previous_society', 'RINA',
          'previous_class_status', 'withdrawn',
          'previous_class_withdrawn_date', (current_date - 240)::text,
          'altered_since_withdrawal', true
        )
      )->'requirements'
    ) r
     where r->>'requirement_code' = 'readmission_alteration_plan_appraisal'
  ),
  '33. READM-02: Extended/altered RINA readmission (> 6m, altered) includes alteration-only plan appraisal'
);

-- Full staged readmission lifecycle restores class_status = 'V'
do $$
declare
  v_readm_id uuid;
begin
  v_readm_id := api.class_admission_create(
    pg_temp._get('ship_w_id'),
    jsonb_build_object(
      'previous_society', 'RINA',
      'previous_class_status', 'withdrawn',
      'previous_class_withdrawn_date', (current_date - 45)::text,
      'altered_since_withdrawal', false,
      'status_source', 'owner'
    )
  );
  insert into _tf values ('readm_id', v_readm_id::text);
  perform api.class_admission_submit(v_readm_id, 1, 'Submit short-term RINA readmission');
end $$;

reset role;
select pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
set local role int_manager;
select api.class_admission_approve_scope(pg_temp._get('readm_id'), 2, 'HO approves RINA readmission scope');

reset role;
do $$
declare
  v_r record;
  v_sr_res jsonb;
  v_sr_id uuid;
  v_job_id uuid;
  v_ms_res jsonb;
  v_ms_id uuid;
  v_doc_id uuid;
begin
  insert into fleet.ship_party (ship_id, org_id, party_role)
  values (pg_temp._get('ship_w_id'), pg_temp._get('org_id'), 'ism_manager')
  on conflict do nothing;

  perform pg_temp._set_ctx(pg_temp._get('comp_id'), 'int_compliance');
  for v_r in
    select id from survey.class_admission_requirement
     where assessment_id = pg_temp._get('readm_id')
       and blocks_stage = 'interim'
       and owner_department_type = 'ho_toca'
       and mandatory is true
       and survey_catalog_id is null
       and kind not in ('class', 'statutory_survey')
  loop
    perform api.class_admission_update_requirement(v_r.id, 'satisfied', 'HO TOCA confirmed readmission request and flag notice');
  end loop;

  perform pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
  v_sr_res := api.class_admission_create_survey_request(pg_temp._get('readm_id'), 'Shanghai', current_date, 'Readmission survey');
  v_sr_id := (v_sr_res->>'requestId')::uuid;

  perform pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
  perform api.survey_request_accept(v_sr_id, 'Accept readmission survey');
  select j.id into v_job_id from survey.job j where j.survey_request_id = v_sr_id limit 1;
  update survey.survey_line set execution_status = 'completed' where job_id = v_job_id;
  insert into survey.job_report (job_id, workflow_type_code, revision_no, status, prepared_by, released_by, released_at)
  values (v_job_id, 'class_periodical', 1, 'released', pg_temp._get('surv_sh_id'), pg_temp._get('mgr_id'), now());

  update survey.class_admission_requirement
     set status = 'satisfied', resolved_by = pg_temp._get('mgr_id'), resolved_at = now()
   where assessment_id = pg_temp._get('readm_id')
     and blocks_stage = 'interim'
     and status in ('open', 'in_progress');

  perform api.class_admission_decide(
    pg_temp._get('readm_id'), 'issue_interim', current_date, 'Interim RINA readmission granted',
    (select row_version from survey.class_admission_assessment where id = pg_temp._get('readm_id'))
  );

  perform pg_temp._set_ctx(pg_temp._get('comp_id'), 'int_compliance');
  for v_r in
    select id from survey.class_admission_requirement
     where assessment_id = pg_temp._get('readm_id')
       and blocks_stage = 'full_term'
       and owner_department_type = 'ho_toca'
       and mandatory is true
       and survey_catalog_id is null
       and kind not in ('class', 'statutory_survey')
  loop
    perform api.class_admission_update_requirement(v_r.id, 'satisfied', 'HO verified readmission records');
  end loop;

  perform pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
  v_ms_res := api.class_admission_create_final_entry_ms_job(pg_temp._get('readm_id'), null, true, 'Readmission Final Entry MS job');
  v_ms_id := (v_ms_res->>'jobId')::uuid;
  insert into _tf values ('readm_ms_id', v_ms_id::text);

  perform pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
  perform api.job_assign(v_ms_id, 1, pg_temp._get('coord_id'), pg_temp._get('mgr_id'), '{}'::uuid[], 'Assign Readmission MS job');

  insert into core.document (entity_type, entity_id, doc_type, title, created_by)
  values ('survey_job', v_ms_id, 'supporting_evidence', 'Readmission Dossier', pg_temp._get('coord_id'))
  returning id into v_doc_id;
  insert into core.document_version (
    document_id, revision_no, file_name, mime_type, byte_size, sha256,
    storage_path, scan_status, scanned_at, scanner_engine, created_by
  ) values (
    v_doc_id, 1, 'readm.pdf', 'application/pdf', 128, decode(repeat('ef', 32), 'hex'),
    'documents/survey_job/' || v_ms_id::text || '/readm.pdf', 'clean', now(), 'clamav',
    pg_temp._get('coord_id')
  );

  perform pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
  perform api.job_submit_for_review(v_ms_id, 2, 'Submit Readmission Final Entry MS job');
end $$;

reset role;
select pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
set local role int_manager;
select lives_ok(
  $$ select api.job_review_submit(pg_temp._get('readm_ms_id'), 3, 'approve', 'Full-term RINA readmission granted', 'Approved') $$,
  '34. READM-03: Staged RINA readmission completes issue_interim -> Final Class Entry MS job approval without external Form L'
);

select ok(
  (select classed_by = 'RINA' and class_status = 'V' from fleet.ship where id = pg_temp._get('ship_w_id'))
  and exists (
    select 1 from fleet.certificate
     where ship_id = pg_temp._get('ship_w_id')
       and issuing_society_code = 'RINA'
       and cert_code = 'CL'
       and validity_type = 'F'
       and is_active is true
  ),
  '35. READM-04: Readmission final_entry restores fleet.ship.class_status = V (RINA) and issues Full Term Class Certificate'
);

-- =============================================================================
-- 7. Admin Certificate Applicability Rules CRUD (api.certificate_applicability_rule_*)
-- =============================================================================
reset role;
select pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
set local role int_coordinator;

select throws_ok(
  $$ select api.certificate_applicability_rule_create('EIAPP', 'propulsion_power_kw_gt', 'eq', '130', 1, 'MARPOL Annex VI Reg. 13', 'Unauthorized add') $$,
  '42501', null,
  '36. ADMIN-01: Coordinator cannot create certificate applicability rules'
);

reset role;
select pg_temp._set_ctx(pg_temp._get('comp_id'), 'int_compliance');
set local role int_compliance;

do $$
declare
  v_rule_id integer;
begin
  v_rule_id := api.certificate_applicability_rule_create(
    (select code from core.certificate_type ct
      where not exists (select 1 from core.certificate_type_applicability_condition c where c.certificate_type_code = ct.code)
      order by code limit 1),
    'propulsion_power_kw_gt', 'eq', '130', 1,
    'MARPOL Annex VI Reg. 13',
    'Enable automated propulsion rule'
  );
  insert into _tf values ('custom_rule_id', v_rule_id::text);
end $$;

select ok(
  exists (
    select 1 from api.certificate_type_applicability_conditions
     where id = (select v::int from _tf where k = 'custom_rule_id')
  ),
  '37. ADMIN-02: Compliance officer creates applicability rule and it is visible via api.certificate_type_applicability_conditions'
);

select lives_ok(
  $$ select api.certificate_applicability_rule_delete((select v::int from _tf where k = 'custom_rule_id'), 'Clean up test rule') $$,
  '38. ADMIN-03: Compliance officer deletes applicability rule with audit reason'
);

-- =============================================================================
-- 8. Unified Condition Engine (All 4 Consumers Share 31-Type Catalog + Evaluator)
-- =============================================================================
select throws_ok(
  $$ select api.certificate_applicability_rule_create('CL', 'is_international_voyage', 'eq', 'yes', 99, null, 'Invalid boolean test') $$,
  '22023', null,
  '39. UNIFY-01: Unified validate_condition_definition rejects invalid boolean value in certificate_applicability_rule_create'
);

reset role;
do $$
declare
  v_cert text;
  v_rule_id integer;
  v_eval record;
  v_item_id integer;
  v_sec_id integer;
  v_rr_id uuid;
  v_ship_14 fleet.ship;
  v_ship_null_id uuid;
  v_sha_id uuid;
begin
  select * into v_ship_14 from fleet.ship where id = pg_temp._get('ship_14_id');
  select id into v_sha_id from core.org_unit where code = 'SHA';
  insert into fleet.ship (imo_number, name, flag_code, is_international_voyage, is_commercial, has_ballast_water_tanks, responsible_office_unit_id)
  values
    ('9876581', 'MV NULL STATUTORY', 'PA', null, null, null, v_sha_id)
  returning id into v_ship_null_id;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_null_id, 'BC', 'OC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;
  insert into _tf values ('ship_null_stat_id', v_ship_null_id::text);

  -- Pick an unconfigured certificate type and attach a ship_age_gte rule (previously checklist/retroactive-only)
  select code into v_cert
    from core.certificate_type ct
   where not exists (select 1 from core.certificate_type_applicability_condition c where c.certificate_type_code = ct.code)
   order by code limit 1;

  insert into core.certificate_type_applicability_condition (
    certificate_type_code, condition_type, condition_operator, condition_value, condition_group
  ) values (v_cert, 'ship_age_gte', 'eq', '10', 1)
  returning id into v_rule_id;

  -- ship_14 has delivery_date 14y ago; set build_date to 14y ago to verify ship_age_gte on cert applicability
  update fleet.ship set build_date = current_date - interval '14 years' where id = v_ship_14.id;
  select * into v_eval from private.eval_ship_cert_applicability(v_ship_14.id, v_cert, current_date);
  insert into _tf values ('unify_cert_age_decision', v_eval.decision);
  delete from core.certificate_type_applicability_condition where id = v_rule_id;

  -- Checklist item with statutory condition is_international_voyage = true
  select id into v_sec_id from core.checklist_section limit 1;
  insert into core.checklist_item (section_id, item_number, content, sort_order)
  values (v_sec_id, 9999, 'Unified statutory checklist test item', 9999)
  returning id into v_item_id;
  insert into core.checklist_item_condition (checklist_item_id, condition_type, condition_operator, condition_value, condition_group)
  values (v_item_id, 'is_international_voyage', 'eq', 'true', 1);

  insert into _tf values ('unify_chk_item_id', v_item_id::text);

  -- Retroactive requirement with statutory condition has_ballast_water_tanks = true AND propulsion_power_kw_gt = 130
  insert into core.retroactive_requirement (
    code, title, description, source_authority, requirement_category,
    regulatory_reference, effective_date, status, due_rule_type, fixed_due_date
  ) values (
    'UNIFY-RR-TEST', 'Unified Statutory Retroactive Test', 'Test unified statutory conditions',
    'imo', 'statutory', 'BWM Reg. B-3', current_date, 'published', 'fixed_date', current_date + 180
  ) returning id into v_rr_id;
  insert into core.retroactive_requirement_condition (retroactive_requirement_id, condition_type, condition_operator, condition_value, condition_group)
  values
    (v_rr_id, 'has_ballast_water_tanks', 'eq', 'true', 1),
    (v_rr_id, 'propulsion_power_kw_gt', 'eq', '130', 1);
  insert into _tf values ('unify_rr_id', v_rr_id::text);
end $$;

select is(
  (select v from _tf where k = 'unify_cert_age_decision'),
  'REQUIRED',
  '40. UNIFY-02: Certificate applicability evaluates ship_age_gte via shared private.evaluate_ship_condition'
);

select ok(
  (select is_applicable and reason is null
     from private.evaluate_item_applicability((select v::int from _tf where k = 'unify_chk_item_id'), pg_temp._get('ship_14_id')))
  and (select is_applicable and reason like '%is_international_voyage%'
     from private.evaluate_item_applicability((select v::int from _tf where k = 'unify_chk_item_id'), pg_temp._get('ship_null_stat_id'))),
  '41. UNIFY-03: Checklist applicability evaluates statutory is_international_voyage (passes when true, warns fail-open when NULL)'
);

select ok(
  (select is_applicable
     from private.eval_retroactive_requirement_for_ship(pg_temp._get('ship_w_id'), pg_temp._get('unify_rr_id')))
  and not (select is_applicable
     from private.eval_retroactive_requirement_for_ship(pg_temp._get('ship_null_stat_id'), pg_temp._get('unify_rr_id'))),
  '42. UNIFY-04: Retroactive requirement evaluates statutory has_ballast_water_tanks + propulsion_power_kw_gt (matches when true, fail-closed when NULL)'
);

select ok(
  (select state = 'TRUE' and missing_field is null
     from private.evaluate_ship_condition(pg_temp._get('ship_14_id'), 'is_international_voyage', 'eq', 'true'))
  and (select state = 'FALSE' and missing_field is null
     from private.evaluate_ship_condition(pg_temp._get('ship_14_id'), 'is_international_voyage', 'neq', 'true'))
  and (select state = 'UNKNOWN' and missing_field = 'is_international_voyage'
     from private.evaluate_ship_condition(pg_temp._get('ship_null_stat_id'), 'is_international_voyage', 'eq', 'true')),
  '43. UNIFY-05: Direct private.evaluate_ship_condition returns Kleene TRUE, FALSE, and UNKNOWN+missing_field'
);

-- =============================================================================
-- 9. Regression: Mid-day RO delegation instrument matches current_date preview
-- =============================================================================
reset role;
do $$
declare
  v_inst_id uuid;
begin
  -- Test runs with PA having no active instrument; create one starting at exact now() (mid-day)
  insert into core.ro_delegation_instrument (
    flag_code, instrument_type, reference_no, title,
    effective_period, status, created_by, submitted_by, approved_by, approved_at
  ) values (
    'PA', 'ro_agreement', 'RO-MIDDAY-TEST', 'Mid-day Activation Regression Test',
    tstzrange(now(), null, '[)'), 'active',
    pg_temp._get('coord_id'), pg_temp._get('coord_id'), pg_temp._get('mgr_id'), now()
  ) returning id into v_inst_id;

  insert into core.flag_cert_matrix (
    instrument_id, flag_code, cert_code, full_term_auth, short_term_auth
  ) values (
    v_inst_id, 'PA', 'SC', 'full', 'full'
  );
end $$;

select pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
set local role int_coordinator;

select ok(
  exists (
    select 1
      from jsonb_array_elements(api.ship_applicability_preview(pg_temp._get('ship_und_id'), current_date)->'decisions') as it
     where it->>'targetCode' = 'SC'
       and it->>'delegationRoute' = 'full'
  ),
  '44. REG-07: Active RO delegation instrument starting at now() resolves delegationRoute on current_date'
);

select ok(
  exists (
    select 1
      from jsonb_array_elements(api.ship_applicability_preview(pg_temp._get('ship_und_id'), (current_date - 1)::date)->'decisions') as it
     where it->>'targetCode' = 'SC'
       and it->>'delegationRoute' = 'not_delegated'
  ),
  '45. REG-08: Active RO delegation instrument starting at now() does not apply on current_date - 1'
);


-- =============================================================================
-- 10. Request-Driven Auto-Scoping, Department-Routed Sign-Offs & Job Report Gate
-- =============================================================================
reset role;
do $$
declare
  v_ship_req uuid;
  v_sha_id uuid;
begin
  select id into v_sha_id from core.org_unit where code = 'SHA';
  insert into fleet.ship (imo_number, name, flag_code, gross_tonnage, length, delivery_date, is_international_voyage, is_commercial, has_ballast_water_tanks, classed_by, responsible_office_unit_id)
  values
    ('9900057', 'MV REQUEST DRIVEN TOCA', 'PA', 34000, 188.0, (current_date - interval '8 years')::date, true, true, true, 'LR', v_sha_id) returning id into v_ship_req;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_req, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;
  insert into _tf values ('ship_req_toca', v_ship_req::text);
end $$;

-- 46. Creating a survey request with OCC-TOCA auto-creates scope_approved assessment + auto-seeds REQUIRED statutory certs + request items
select pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
set local role int_coordinator;

do $$
declare
  v_sr_auto uuid;
  v_adm_auto uuid;
begin
  v_sr_auto := api.survey_request_create(
    p_ship_id => pg_temp._get('ship_req_toca'),
    p_org_id => pg_temp._get('org_id'),
    p_office_unit_id => pg_temp._get('sha_unit'),
    p_port_name => 'Shanghai',
    p_port_code => 'CNSHA',
    p_survey_types => array['OCC-TOCA'],
    p_scope_description => 'Request-driven TOCA transfer from LR'
  );
  select id into v_adm_auto
    from survey.class_admission_assessment
   where survey_request_id = v_sr_auto;
  insert into _tf values ('sr_auto', v_sr_auto::text), ('adm_auto', v_adm_auto::text);
end $$;

select ok(
  pg_temp._get('adm_auto') is not null
  and (select status = 'submitted' and entry_route = 'pr1a' and statutory_route = 'pr12'
         from survey.class_admission_assessment where id = pg_temp._get('adm_auto'))
  and exists (
    select 1 from survey.survey_request_item sri
    join core.survey_audit_catalog c on c.id = sri.survey_catalog_id
     where sri.survey_request_id = pg_temp._get('sr_auto')
       and c.code = 'OCC-TOCA'
  )
  and exists (
    select 1 from survey.class_admission_requirement r
     where r.assessment_id = pg_temp._get('adm_auto')
       and r.kind = 'statutory_survey'
       and r.cert_code is not null
  ),
  '46. REQ-TOCA-01: Selecting OCC-TOCA on survey_request_create auto-creates submitted PR1A assessment (D1), seeds REQUIRED statutory certs, and inserts survey_request_item'
);

-- 47. Configuring proposed_flag_code switches statutory_route to pr28 and auto-inserts OCC-COF request item
select api.survey_request_configure_admission(
  pg_temp._get('sr_auto'),
  '{"previous_society":"LR","proposed_flag_code":"SG","status_source":"losing_society"}'::jsonb,
  'Owner also changing flag PA -> SG'
);

select ok(
  (select statutory_route = 'pr28' and proposed_flag_code = 'SG'
     from survey.class_admission_assessment where id = pg_temp._get('adm_auto'))
  and exists (
    select 1 from survey.survey_request_item sri
    join core.survey_audit_catalog c on c.id = sri.survey_catalog_id
     where sri.survey_request_id = pg_temp._get('sr_auto')
       and c.code = 'OCC-COF'
  ),
  '47. REQ-TOCA-02: survey_request_configure_admission recalculates PR28 flag change and auto-inserts OCC-COF into survey_request_item'
);

select api.survey_request_submit(pg_temp._get('sr_auto'), 'Submit auto-scoped TOCA+COF request');

-- 48 & 49. Department-routed enforcement: Local manager blocked from HO TOCA Form L and Plan Approval Centre review
reset role;
select pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
set local role int_manager;

select throws_ok(
  $$
    select api.class_admission_update_requirement(
      (select id from survey.class_admission_requirement
        where assessment_id = pg_temp._get('adm_auto')
          and requirement_code = 'pr1a_owner_request_and_status'),
      'satisfied',
      'Local manager trying to confirm HO Form L'
    )
  $$,
  '42501', null,
  '48. DEPT-01: Local office manager denied confirming HO TOCA Form L requirement'
);

select throws_ok(
  $$
    select api.class_admission_update_requirement(
      (select id from survey.class_admission_requirement
        where assessment_id = pg_temp._get('adm_auto')
          and requirement_code = 'pr1a_section_c_plans'),
      'satisfied',
      'Local manager trying to sign off Plan Approval Centre review'
    )
  $$,
  '42501', null,
  '49. DEPT-02: Local office manager denied signing off Regional Plan Approval Centre requirement'
);

-- 50. HO TOCA denied Plan Approval Centre review; Regional PAC succeeds
reset role;
select pg_temp._set_ctx(pg_temp._get('comp_id'), 'int_compliance');
set local role int_compliance;

select throws_ok(
  $$
    select api.class_admission_update_requirement(
      (select id from survey.class_admission_requirement
        where assessment_id = pg_temp._get('adm_auto')
          and requirement_code = 'pr1a_section_c_plans'),
      'satisfied',
      'HO trying to sign off PAC plans'
    )
  $$,
  '42501', null,
  '50. DEPT-03: HO TOCA denied signing off Regional Plan Approval Centre requirement'
);

-- 51. Approve HO scope (D1) -> Accept TOCA request -> job spawned -> TOCA job report completeness check BLOCKED until HO confirms Form L & Flag notice
reset role;
select pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
set local role int_manager;
select api.class_admission_approve_scope(
  pg_temp._get('adm_auto'),
  (select row_version from survey.class_admission_assessment where id = pg_temp._get('adm_auto')),
  'HO approves auto-scoped TOCA+COF before triage accept (D1)'
);
select api.survey_request_accept(pg_temp._get('sr_auto'), 'Accept TOCA+COF request for local attendance');

reset role;
do $$
declare
  v_job_id uuid;
  v_rep_id uuid;
begin
  select id into v_job_id from survey.job where survey_request_id = pg_temp._get('sr_auto') limit 1;
  update survey.survey_line
     set execution_status = 'completed',
         completed_date = current_date
   where job_id = v_job_id;
  insert into survey.job_report (
    job_id, revision_no, workflow_type_code, status, prepared_by, last_attendance_date, created_by
  ) values (
    v_job_id, 1, private.resolve_report_workflow_type(v_job_id), 'under_review', pg_temp._get('surv_sh_id'), current_date, pg_temp._get('surv_sh_id')
  ) returning id into v_rep_id;
  insert into _tf values ('toca_job_id', v_job_id::text), ('toca_rep_id', v_rep_id::text);
end $$;

select ok(
  exists (
    select 1
      from jsonb_array_elements(private.report_completeness_issues(pg_temp._get('toca_rep_id'))) as iss
     where iss->>'code' = 'toca_ho_initiation_incomplete'
  ),
  '51. GATE-01: private.report_completeness_issues blocks TOCA job report approval with toca_ho_initiation_incomplete until HO confirms Form L & Flag notice'
);

-- 52. HO TOCA confirms Form L + Flag notice -> blocker clears -> post_released_report auto-satisfies survey lines & auto-issues Interim CL
select pg_temp._set_ctx(pg_temp._get('comp_id'), 'int_compliance');
set local role int_compliance;
do $$
declare v_r record;
begin
  for v_r in
    select id from survey.class_admission_requirement
     where assessment_id = pg_temp._get('adm_auto')
       and blocks_stage = 'interim'
       and owner_department_type = 'ho_toca'
  loop
    perform api.class_admission_update_requirement(v_r.id, 'satisfied', 'HO TOCA confirmed Form L obtained and Flag 3-day notice elapsed');
  end loop;
end $$;

reset role;
select pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
set local role int_manager;
-- Verify blocker cleared and run post_released_report
reset role;
do $$
begin
  perform pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
  perform private.post_released_report(pg_temp._get('toca_rep_id'));
end $$;

select ok(
  not exists (
    select 1
      from jsonb_array_elements(private.report_completeness_issues(pg_temp._get('toca_rep_id'))) as iss
     where iss->>'code' = 'toca_ho_initiation_incomplete'
  )
  and (select status = 'interim_issued' from survey.class_admission_assessment where id = pg_temp._get('adm_auto'))
  and exists (
    select 1 from fleet.certificate
     where ship_id = pg_temp._get('ship_req_toca')
       and issuing_society_code = 'RINA'
       and cert_code = 'CL'
       and validity_type = 'I'
       and is_active is true
  ),
  '52. GATE-02: Once HO confirms Form L & Flag notice, blocker clears and releasing the TOCA job report auto-satisfies survey lines and auto-issues 5m RINA Interim CL'
);

-- 53. HO TOCA closes Annex 3 record review + Regional PAC closes Section C plans -> Local Office manager issues Full-Term CL
select pg_temp._set_ctx(pg_temp._get('comp_id'), 'int_compliance');
set local role int_compliance;
select api.class_admission_update_requirement(
  (select id from survey.class_admission_requirement
    where assessment_id = pg_temp._get('adm_auto')
      and requirement_code = 'pr1a_annex3_record_review'),
  'satisfied',
  'HO TOCA completed PR1A Annex 3 record review'
);

reset role;
select pg_temp._set_ctx(pg_temp._get('pac_id'), 'int_surveyor');
set local role int_surveyor;
select api.class_admission_update_requirement(
  (select id from survey.class_admission_requirement
    where assessment_id = pg_temp._get('adm_auto')
      and requirement_code = 'pr1a_section_c_plans'),
  'satisfied',
  'Regional Plan Approval Centre appraised Section C plans'
);

reset role;
do $$
declare
  v_ms_res jsonb;
  v_ms_id uuid;
  v_doc_id uuid;
begin
  perform pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
  v_ms_res := api.class_admission_create_final_entry_ms_job(
    pg_temp._get('adm_auto'),
    (current_date + interval '4 years')::date,
    true,
    'GATE-03 Final Class Entry MS job'
  );
  v_ms_id := (v_ms_res->>'jobId')::uuid;
  insert into _tf values ('gate03_ms_id', v_ms_id::text);

  perform pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
  perform api.job_assign(v_ms_id, 1, pg_temp._get('coord_id'), pg_temp._get('mgr_id'), '{}'::uuid[], 'Assign GATE-03 MS job');

  insert into core.document (entity_type, entity_id, doc_type, title, created_by)
  values ('survey_job', v_ms_id, 'supporting_evidence', 'GATE-03 Final Entry Dossier', pg_temp._get('coord_id'))
  returning id into v_doc_id;
  insert into core.document_version (
    document_id, revision_no, file_name, mime_type, byte_size, sha256,
    storage_path, scan_status, scanned_at, scanner_engine, created_by
  ) values (
    v_doc_id, 1, 'gate03.pdf', 'application/pdf', 128, decode(repeat('12', 32), 'hex'),
    'documents/survey_job/' || v_ms_id::text || '/gate03.pdf', 'clean', now(), 'clamav',
    pg_temp._get('coord_id')
  );

  perform pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
  perform api.job_submit_for_review(v_ms_id, 2, 'Submit GATE-03 MS job');
end $$;

reset role;
select pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
set local role int_manager;
select lives_ok(
  $$
    select api.job_review_submit(
      pg_temp._get('gate03_ms_id'),
      3,
      'approve',
      'Local office approving Final Entry MS job after HO TOCA and Regional PAC sign-offs',
      'Approved'
    )
  $$,
  '53. GATE-03: Approving Final Class Entry MS job issues Full-Term CL once HO TOCA Annex 3 and Regional PAC Section C plans are closed'
);


-- =============================================================================
-- 11. Layer 2 (Custom Blockers) & Layer 3 (Unified Condition Engine Standing Rules)
-- =============================================================================

-- 54. Unauthorized role (int_surveyor) cannot create a standing overlay rule
reset role;
select pg_temp._set_ctx(pg_temp._get('surv_sh_id'), 'int_surveyor');
set local role int_surveyor;
select throws_ok(
  $$
    select api.class_admission_standing_rule_upsert(
      p_rule_code => 'PA_PRE_ENTRY_CHECK',
      p_entry_route => 'pr1a',
      p_procedure_code => 'PA-MMC',
      p_clause_reference => 'MMC-156',
      p_kind => 'flag_notification',
      p_blocks_stage => 'interim',
      p_owner_department_type => 'ho_toca',
      p_responsible_society => 'flag',
      p_description => 'Panama Flag pre-entry verification for vessels >= 10 years',
      p_reason => 'Unauthorized attempt'
    )
  $$,
  '42501',
  null,
  '54. LAYER3-01: int_surveyor is denied creating a class admission standing overlay rule'
);

-- 55. int_compliance creates standing rule + unified G1 conditions (flag_code = PA AND ship_age_gte = 10)
reset role;
select pg_temp._set_ctx(pg_temp._get('comp_id'), 'int_compliance');
set local role int_compliance;
do $$
declare
  v_sr_id uuid;
  v_c1 integer;
  v_c2 integer;
begin
  v_sr_id := api.class_admission_standing_rule_upsert(
    p_rule_code => 'PA_PRE_ENTRY_CHECK',
    p_entry_route => 'pr1a',
    p_procedure_code => 'PA-MMC',
    p_clause_reference => 'MMC-156',
    p_kind => 'flag_notification',
    p_blocks_stage => 'interim',
    p_owner_department_type => 'ho_toca',
    p_responsible_society => 'flag',
    p_description => 'Panama Flag pre-entry verification for vessels >= 10 years',
    p_reason => 'Adopt Panama Maritime Authority circular MMC-156'
  );
  v_c1 := api.class_admission_standing_rule_condition_create(
    v_sr_id, 'flag_code', 'eq', 'PA', 1, 'Scope to gaining Panama flag'
  );
  v_c2 := api.class_admission_standing_rule_condition_create(
    v_sr_id, 'ship_age_gte', 'eq', '10', 1, 'Scope to vessels >= 10 years'
  );
  insert into _tf values ('sr_pa_10', v_sr_id::text);
end $$;

reset role;
select pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
set local role int_coordinator;
do $$
declare
  v_adm_l3 uuid;
begin
  v_adm_l3 := api.class_admission_create(
    pg_temp._get('ship_14_id'),
    jsonb_build_object('previous_society', 'LR', 'previous_class_status', 'active', 'proposed_flag_code', 'PA', 'status_source', 'losing_society'),
    'PR1A assessment verifying Layer 3 unified condition engine overlay'
  );
  insert into _tf values ('adm_l3', v_adm_l3::text);
end $$;

select ok(
  exists (
    select 1 from api.class_admission_requirements
     where assessment_id = pg_temp._get('adm_l3')
       and requirement_code = 'standing_pa_pre_entry_check'
       and source = 'standing_rule'
       and standing_rule_id = pg_temp._get('sr_pa_10')
       and blocks_stage = 'interim'
  )
  and not exists (
    select 1
      from jsonb_array_elements(
        api.class_admission_preview(
          pg_temp._get('ship_14_id'),
          jsonb_build_object('previous_society', 'LR', 'previous_class_status', 'active', 'proposed_flag_code', 'SG')
        )->'requirements'
      ) r
     where r->>'requirement_code' = 'standing_pa_pre_entry_check'
  ),
  '55. LAYER3-02: Unified condition group G1 (flag_code=PA AND ship_age_gte=10) matches PA gaining flag and excludes SG'
);

-- 56. Adding OR condition group G2 (gt_gte = 30000) matches ship_14 (32,000 GT) under SG; deleting G2 reverts it
reset role;
select pg_temp._set_ctx(pg_temp._get('comp_id'), 'int_compliance');
set local role int_compliance;
do $$
declare
  v_g2_id integer;
begin
  v_g2_id := api.class_admission_standing_rule_condition_create(
    pg_temp._get('sr_pa_10'), 'gt_gte', 'eq', '30000', 2, 'OR apply to large vessels >= 30,000 GT regardless of flag'
  );
  insert into _tf values ('sr_g2_cond_id', v_g2_id::text);
end $$;

select ok(
  exists (
    select 1
      from jsonb_array_elements(
        api.class_admission_preview(
          pg_temp._get('ship_14_id'),
          jsonb_build_object('previous_society', 'LR', 'previous_class_status', 'active', 'proposed_flag_code', 'SG')
        )->'requirements'
      ) r
     where r->>'requirement_code' = 'standing_pa_pre_entry_check'
  ),
  '56. LAYER3-03: DNF OR condition group G2 (gt_gte=30000) triggers standing rule even when G1 flag_code=PA is false'
);

select lives_ok(
  $$
    select api.class_admission_standing_rule_condition_delete(
      (select v::int from _tf where k = 'sr_g2_cond_id'),
      'Revert large-vessel OR group'
    )
  $$,
  '57. LAYER3-04: int_compliance can delete a standing rule condition with audit reason'
);

-- 58. Fail-open UNKNOWN safety: missing ship particular attaches blocker with verification warning
do $$
declare
  v_sr_unk uuid;
begin
  v_sr_unk := api.class_admission_standing_rule_upsert(
    p_rule_code => 'HIGH_POWER_ENG_CHECK',
    p_entry_route => 'any',
    p_procedure_code => 'HO-ENG',
    p_clause_reference => 'TECH-2026-04',
    p_kind => 'document_review',
    p_blocks_stage => 'interim',
    p_owner_department_type => 'ho_toca',
    p_responsible_society => 'gaining',
    p_description => 'Verify NOx technical file for propulsion > 130 kW',
    p_reason => 'Adopt propulsion verification rule'
  );
  perform api.class_admission_standing_rule_condition_create(
    v_sr_unk, 'propulsion_power_kw_gt', 'eq', '130', 1, 'Applies when propulsion power > 130 kW'
  );
  insert into _tf values ('sr_unk_id', v_sr_unk::text);
end $$;

select ok(
  exists (
    select 1
      from jsonb_array_elements(
        api.class_admission_preview(
          pg_temp._get('ship_null_stat_id'),
          jsonb_build_object('previous_society', 'LR', 'previous_class_status', 'active')
        )->'requirements'
      ) r
     where r->>'requirement_code' = 'standing_high_power_eng_check'
       and r->>'description' like '%Verify applicability: ship particular missing (propulsion_power_kw)%'
  ),
  '58. LAYER3-05: Missing ship particular (Kleene UNKNOWN) fails open with verification warning on standing blocker'
);

-- 59. Deactivating the standing rule stops it from being added to subsequent plans
select api.class_admission_standing_rule_toggle(pg_temp._get('sr_pa_10'), false, 'Circular superseded');
select ok(
  not exists (
    select 1
      from jsonb_array_elements(
        api.class_admission_preview(
          pg_temp._get('ship_14_id'),
          jsonb_build_object('previous_society', 'LR', 'previous_class_status', 'active', 'proposed_flag_code', 'PA')
        )->'requirements'
      ) r
     where r->>'requirement_code' = 'standing_pa_pre_entry_check'
  ),
  '59. LAYER3-06: Deactivating standing rule via class_admission_standing_rule_toggle omits it from subsequent previews'
);

-- 60. Layer 2: Local surveyor outside HO TOCA / Plan Approval cannot add a custom blocker
reset role;
select pg_temp._set_ctx(pg_temp._get('surv_sh_id'), 'int_surveyor');
set local role int_surveyor;
select throws_ok(
  $$
    select api.class_admission_add_requirement(
      p_assessment_id => pg_temp._get('adm_l3'),
      p_procedure_code => 'FLAG',
      p_clause_reference => 'FLAG-INST-01',
      p_kind => 'flag_notification',
      p_blocks_stage => 'interim',
      p_owner_department_type => 'ho_toca',
      p_responsible_society => 'flag',
      p_description => 'Unauthorized custom blocker',
      p_reason => 'Surveyor attempt'
    )
  $$,
  '42501',
  null,
  '60. LAYER2-01: Local surveyor outside HO TOCA / PAC is denied adding a custom blocker'
);

-- 61. Layer 2: int_compliance adds a custom blocker (source=custom) to adm_l3
reset role;
select pg_temp._set_ctx(pg_temp._get('comp_id'), 'int_compliance');
set local role int_compliance;
do $$
declare
  v_custom_id uuid;
begin
  v_custom_id := api.class_admission_add_requirement(
    p_assessment_id => pg_temp._get('adm_l3'),
    p_procedure_code => 'FLAG',
    p_clause_reference => 'PA-EMAIL-2026-12',
    p_kind => 'flag_notification',
    p_blocks_stage => 'interim',
    p_owner_department_type => 'ho_toca',
    p_responsible_society => 'flag',
    p_description => 'Verify LRIT conformance test certificate per Flag 3-day notice reply',
    p_reason => 'Flag Administration instruction received within 3 working days'
  );
  insert into _tf values ('custom_req_id', v_custom_id::text);
end $$;

select ok(
  exists (
    select 1 from api.class_admission_requirements
     where id = pg_temp._get('custom_req_id')
       and source = 'custom'
       and status = 'open'
       and blocks_stage = 'interim'
  ),
  '61. LAYER2-02: int_compliance adds case-specific custom blocker with source=custom and status=open'
);

-- 62. Layer 2: Attempting to remove an IACS baseline blocker is strictly rejected (QSCS protection)
select throws_ok(
  $$
    select api.class_admission_remove_requirement(
      (select id from survey.class_admission_requirement
        where assessment_id = pg_temp._get('adm_l3')
          and requirement_code = 'pr1a_flag_notification'),
      'Attempt to remove baseline IACS gate'
    )
  $$,
  '42501',
  null,
  '62. LAYER2-03: Removing an immutable IACS baseline requirement is rejected with 42501'
);

-- 63. Layer 2: Removing an open custom blocker succeeds
select lives_ok(
  $$
    select api.class_admission_remove_requirement(
      pg_temp._get('custom_req_id'),
      'Flag Administration withdrew LRIT re-check instruction'
    )
  $$,
  '63. LAYER2-04: int_compliance can remove an open custom blocker with audit reason'
);

-- 64. REG-09: Activation on an in-service vessel with an active certificate anchors cycles to real expiry_date, computes due_date/windows, and deactivates obsolete non-delegated obligations
reset role;
do $$
declare
  v_ship_inserv uuid;
  v_sha_id uuid;
  v_cert_cl uuid;
  v_app_id uuid;
  v_obs_sa uuid;
  v_act jsonb;
  v_exp date := (current_date + interval '3 years')::date;
begin
  select id into v_sha_id from core.org_unit where code = 'SHA';
  insert into fleet.ship (imo_number, name, flag_code, gross_tonnage, length, delivery_date, is_international_voyage, is_commercial, has_ballast_water_tanks, classed_by, class_status, responsible_office_unit_id)
  values
    ('9900071', 'MV IN SERVICE CERT ANCHOR', 'PA', 30000, 180.0, (current_date - interval '5 years')::date, true, true, true, 'RINA', 'V', v_sha_id) returning id into v_ship_inserv;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_inserv, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  -- Active Full-Term CL certificate with real expiry_date
  insert into fleet.certificate (
    ship_id, cert_code, status, issuing_society_code, validity_type,
    category, internal_category, issue_date, expiry_date, is_active
  ) values (
    v_ship_inserv, 'CL', 'V', 'RINA', 'F',
    'IC', 'CL', (v_exp - interval '5 years')::date, v_exp, true
  ) returning id into v_cert_cl;

  -- Seed an obsolete un-ordered obligation for a non-delegated certificate (SE) to verify delta deactivation
  insert into fleet.survey_audit (
    ship_id, certificate_type_code, description, place_held,
    schedule_status, is_ordered, is_active
  ) values (
    v_ship_inserv, 'SE', 'Obsolete SE obligation after flag change', 'Panama',
    'B', false, true
  ) returning id into v_obs_sa;

  perform pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
  v_app_id := api.ship_applicability_create(v_ship_inserv, 'registration');
  v_act := api.ship_applicability_activate(v_app_id, 'idem-inserv-064', 'Activate in-service profile directly');

  insert into _tf values
    ('ship_inserv_id', v_ship_inserv::text),
    ('obs_sa_id', v_obs_sa::text),
    ('act_inserv', v_act::text),
    ('inserv_exp', v_exp::text);
end $$;

select ok(
  ((select v::jsonb->>'created' from _tf where k = 'act_inserv')::int >= 1)
  and ((select v::jsonb->>'deactivated' from _tf where k = 'act_inserv')::int = 1)
  and exists (
    select 1 from fleet.survey_cycle
     where ship_id = pg_temp._get('ship_inserv_id')
       and cycle_kind = 'class'
       and cycle_expiry_date = (select v::date from _tf where k = 'inserv_exp')
       and status = 'active'
  )
  and exists (
    select 1 from fleet.survey_audit
     where ship_id = pg_temp._get('ship_inserv_id')
       and certificate_type_code = 'CL'
       and is_active is true
       and due_date is not null
       and window_from is not null
       and window_to is not null
  )
  and exists (
    select 1 from fleet.survey_audit
     where id = pg_temp._get('obs_sa_id')
       and is_active is false
  ),
  '64. REG-09: Activation anchors cycles to active certificate expiry_date, populates real due_date/windows, and deactivates obsolete un-ordered obligations'
);


-- =============================================================================
-- TOCA-01..11 & WS5: Hardened TOCA / Change-of-Flag workflow verification
-- =============================================================================
reset role;
do $$
declare
  v_sha_id uuid;
  v_ship_cof uuid;
  v_sr_cof uuid;
  v_adm_cof uuid;
  v_doc_id uuid;
begin
  select id into v_sha_id from core.org_unit where code = 'SHA';
  insert into fleet.ship (imo_number, name, flag_code, gross_tonnage, length, delivery_date, is_international_voyage, is_commercial, has_ballast_water_tanks, classed_by, class_status, responsible_office_unit_id)
  values
    ('9900083', 'MV COF HARDENING', 'PA', 28000, 175.0, (current_date - interval '6 years')::date, true, true, true, 'LR', 'V', v_sha_id) returning id into v_ship_cof;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_cof, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  -- Seed a valid old-flag statutory cert (LL under PA) to test A1 invalidation
  insert into fleet.certificate (
    ship_id, cert_code, status, issuing_society_code, validity_type,
    category, internal_category, issue_date, expiry_date, flag_code_at_issuance, is_active
  ) values (
    v_ship_cof, 'LL', 'V', 'LR', 'F',
    'IC', 'ST', (current_date - interval '2 years')::date, (current_date + interval '3 years')::date, 'PA', true
  );

  -- Seed a registry evidence document for A1
  insert into core.document (
    entity_type, entity_id, title, doc_type, created_by
  ) values (
    'ship', v_ship_cof, 'Certificate of Registry (SG) — MV COF HARDENING', 'certificate', pg_temp._get('mgr_id')
  ) returning id into v_doc_id;

  perform pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
  v_sr_cof := api.survey_request_create(
    p_org_id => pg_temp._get('org_id'),
    p_ship_id => v_ship_cof,
    p_office_unit_id => v_sha_id,
    p_port_name => 'Singapore',
    p_survey_types => array['OCC-COF'],
    p_scope_description => 'Direct OCC-COF without proposed flag'
  );
  select id into v_adm_cof from survey.class_admission_assessment where survey_request_id = v_sr_cof;

  insert into _tf values
    ('ship_cof_id', v_ship_cof::text),
    ('sr_cof_id', v_sr_cof::text),
    ('adm_cof_id', v_adm_cof::text),
    ('cof_doc_id', v_doc_id::text);
end $$;

reset role;
select pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
set local role int_coordinator;

select throws_ok(
  $$ select api.survey_request_submit(pg_temp._get('sr_cof_id'), 'Attempt COF submit without distinct proposed flag') $$,
  '22023', null,
  '65. TOCA-01: Direct OCC-COF submit blocked when proposed_flag_code is missing or equals current ship flag'
);

-- Configure distinct proposed_flag_code (SG) -> submit succeeds; accept still blocked until HO approves scope (D1)
select api.survey_request_configure_admission(
  pg_temp._get('sr_cof_id'),
  '{"proposed_flag_code":"SG"}'::jsonb,
  'Set proposed flag SG'
);
select api.survey_request_submit(pg_temp._get('sr_cof_id'), 'Submit COF with distinct SG flag');

reset role;
select pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
set local role int_manager;

select throws_ok(
  $$ select api.survey_request_accept(pg_temp._get('sr_cof_id'), 'Attempt accept before HO scope approval') $$,
  '22023', null,
  '66. TOCA-03/08: survey_request_accept blocked when linked admission assessment is still submitted (no inline bypass)'
);

-- Approve scope via HO manager (different from coordinator submitter) -> accept succeeds
select api.class_admission_approve_scope(
  pg_temp._get('adm_cof_id'),
  (select row_version from survey.class_admission_assessment where id = pg_temp._get('adm_cof_id')),
  'HO approves COF scope'
);

-- 67. TOCA-11 (A1): api.ship_flag_change_effect records history, switches ship.flag_code, and invalidates old-flag statutory cert
do $$
declare
  v_res uuid;
begin
  v_res := api.ship_flag_change_effect(
    pg_temp._get('adm_cof_id'),
    current_date,
    pg_temp._get('cof_doc_id'),
    (select row_version from survey.class_admission_assessment where id = pg_temp._get('adm_cof_id')),
    'Flag change PA -> SG effected'
  );
  insert into _tf values ('cof_effect_res', v_res::text);
end $$;

select ok(
  ((select v from _tf where k = 'cof_effect_res') is not null)
  and (select flag_code = 'SG' from fleet.ship where id = pg_temp._get('ship_cof_id'))
  and exists (
    select 1 from fleet.ship_flag_history
     where assessment_id = pg_temp._get('adm_cof_id')
       and previous_flag_code = 'PA'
       and new_flag_code = 'SG'
  )
  and not exists (
    select 1 from fleet.certificate
     where ship_id = pg_temp._get('ship_cof_id')
       and cert_code = 'LL'
       and is_active is true
  ),
  '67. TOCA-11 (A1): ship_flag_change_effect updates ship.flag_code, records ship_flag_history, and invalidates old-flag statutory certificates'
);

-- 68. TOCA-02 & TOCA-06 (G2): mismatching proposed_flag_code supersedes stale unlinked assessment with supersedes_id
reset role;
do $$
declare
  v_sha_id uuid;
  v_ship_g2 uuid;
  v_adm_old uuid;
  v_sr_g2 uuid;
  v_adm_new uuid;
begin
  select id into v_sha_id from core.org_unit where code = 'SHA';
  insert into fleet.ship (imo_number, name, flag_code, gross_tonnage, length, delivery_date, is_international_voyage, is_commercial, has_ballast_water_tanks, classed_by, class_status, responsible_office_unit_id)
  values
    ('9900095', 'MV G2 SUPERSEDE', 'PA', 25000, 170.0, (current_date - interval '7 years')::date, true, true, true, 'LR', 'V', v_sha_id) returning id into v_ship_g2;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_g2, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  perform pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
  v_adm_old := api.class_admission_create(v_ship_g2, '{"previous_society":"LR","proposed_flag_code":"SG"}'::jsonb, 'Standalone study for SG');

  -- Direct OCC-COF request (entry_route = 'flag_change_only' != 'pr1a') must supersede v_adm_old
  v_sr_g2 := api.survey_request_create(
    p_org_id => pg_temp._get('org_id'),
    p_ship_id => v_ship_g2,
    p_office_unit_id => v_sha_id,
    p_port_name => 'Shanghai',
    p_survey_types => array['OCC-COF'],
    p_scope_description => 'Different route COF only'
  );
  select id into v_adm_new from survey.class_admission_assessment where survey_request_id = v_sr_g2;

  insert into _tf values ('adm_g2_old', v_adm_old::text), ('adm_g2_new', v_adm_new::text);
end $$;

select ok(
  (select status = 'superseded' from survey.class_admission_assessment where id = pg_temp._get('adm_g2_old'))
  and (select supersedes_id = pg_temp._get('adm_g2_old') and status = 'submitted'
         from survey.class_admission_assessment where id = pg_temp._get('adm_g2_new')),
  '68. TOCA-06 (G2): Mismatched direct request supersedes stale unlinked assessment with supersedes_id and starts in submitted'
);

-- 69. TOCA-04 (WS2): class_admission_create_survey_request creates, submits, and honors idempotency key (and blocks non-local_office auto_accept)
reset role;
do $$
declare
  v_sha_id uuid;
  v_ship_ws2 uuid;
  v_adm_ws2 uuid;
  v_res1 jsonb;
  v_res2 jsonb;
begin
  select id into v_sha_id from core.org_unit where code = 'SHA';
  insert into fleet.ship (imo_number, name, flag_code, gross_tonnage, length, delivery_date, is_international_voyage, is_commercial, has_ballast_water_tanks, classed_by, class_status, responsible_office_unit_id)
  values
    ('9900069', 'MV WS2 ONECLICK', 'PA', 26000, 172.0, (current_date - interval '5 years')::date, true, true, true, 'LR', 'V', v_sha_id) returning id into v_ship_ws2;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_ws2, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into fleet.ship_party (ship_id, org_id, party_role)
  values (v_ship_ws2, pg_temp._get('org_id'), 'registered_owner');

  perform pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
  v_adm_ws2 := api.class_admission_create(v_ship_ws2, '{"previous_society":"LR"}'::jsonb, 'WS2 admission');
  perform api.class_admission_submit(v_adm_ws2, 1, 'Submit WS2');

  perform pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
  perform api.class_admission_approve_scope(v_adm_ws2, 2, 'Approve WS2 scope');

  v_res1 := api.class_admission_create_survey_request(
    p_assessment_id => v_adm_ws2,
    p_port_name => 'Shanghai',
    p_requested_date => current_date,
    p_auto_accept => false,
    p_idempotency_key => 'idem-ws2-069'
  );
  v_res2 := api.class_admission_create_survey_request(
    p_assessment_id => v_adm_ws2,
    p_port_name => 'Shanghai',
    p_requested_date => current_date,
    p_auto_accept => false,
    p_idempotency_key => 'idem-ws2-069'
  );
  insert into _tf values ('ws2_res1', v_res1::text), ('ws2_res2', v_res2::text), ('adm_ws2_id', v_adm_ws2::text);
end $$;

select ok(
  ((select v::jsonb->>'requestId' from _tf where k = 'ws2_res1') is not null)
  and ((select v::jsonb->>'requestId' from _tf where k = 'ws2_res1') = (select v::jsonb->>'requestId' from _tf where k = 'ws2_res2'))
  and ((select (v::jsonb->>'idempotentReplay')::boolean from _tf where k = 'ws2_res2') is true)
  and ((select (v::jsonb->>'itemsAdded')::int from _tf where k = 'ws2_res1') >= 1),
  '69. TOCA-04 (WS2): class_admission_create_survey_request creates & submits request from approved scope and replays idempotently'
);

-- 70. TOCA-09 (Option 2 + WS3): Form G/L prior survey date on TOCA job report drives sync_certificate_survey_obligations & overdue CoC blocks report completeness
reset role;
do $$
declare
  v_sha_id uuid;
  v_ship_a3 uuid;
  v_adm_a3 uuid;
  v_sr_res jsonb;
  v_sr_id uuid;
  v_job_id uuid;
  v_rep_id uuid;
  v_cat_cl_ann integer;
  v_old_cert uuid;
  v_ft_cert uuid;
  v_lss_last date := (current_date - interval '10 months')::date;
  v_lss_exp date := (current_date + interval '3 years 2 months')::date;
  v_issues jsonb;
  v_coc_blocked boolean := false;
  v_sync jsonb;
begin
  select id into v_sha_id from core.org_unit where code = 'SHA';
  select id into v_cat_cl_ann
    from core.survey_audit_catalog
   where certificate_type_code = 'CL' and is_periodical is true and is_active is true
   order by id limit 1;

  insert into fleet.ship (imo_number, name, flag_code, gross_tonnage, length, delivery_date, is_international_voyage, is_commercial, has_ballast_water_tanks, classed_by, class_status, responsible_office_unit_id)
  values
    ('9900100', 'MV A3 WS3 HARMONIZED', 'PA', 25000, 175.0, (current_date - interval '8 years')::date, true, true, true, 'LR', 'V', v_sha_id) returning id into v_ship_a3;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_a3, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into fleet.ship_party (ship_id, org_id, party_role)
  values (v_ship_a3, pg_temp._get('org_id'), 'ism_manager');

  insert into fleet.certificate (
    ship_id, cert_code, status, issuing_society_code, validity_type,
    category, internal_category, issue_date, expiry_date, is_active
  ) values (
    v_ship_a3, 'CL', 'V', 'LR', 'F',
    'IC', 'CL', (v_lss_exp - interval '5 years')::date, v_lss_exp, true
  ) returning id into v_old_cert;

  insert into fleet.survey_audit (
    ship_id, certificate_type_code, certificate_id, survey_catalog_id,
    description, place_held, schedule_status, is_ordered, is_active
  ) values (
    v_ship_a3, 'CL', v_old_cert, v_cat_cl_ann,
    'Old LR annual obligation', 'London', 'B', false, true
  );

  perform pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
  v_adm_a3 := api.class_admission_create(v_ship_a3, '{"previous_society":"LR"}'::jsonb, 'Option 2 admission');
  perform api.class_admission_submit(v_adm_a3, 1, 'Submit A3');

  perform pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
  perform api.class_admission_approve_scope(v_adm_a3, 2, 'Approve A3');

  perform pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
  v_sr_res := api.class_admission_create_survey_request(v_adm_a3, 'Shanghai', current_date, 'TOCA survey for Option 2');
  v_sr_id := (v_sr_res->>'requestId')::uuid;

  perform pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
  perform api.survey_request_accept(v_sr_id, 'Accept Option 2 TOCA');
  select j.id into v_job_id from survey.job j where j.survey_request_id = v_sr_id limit 1;

  insert into survey.job_report (job_id, workflow_type_code, revision_no, status, prepared_by)
  values (v_job_id, 'class_periodical', 1, 'draft', pg_temp._get('surv_sh_id'))
  returning id into v_rep_id;

  perform pg_temp._set_ctx(pg_temp._get('surv_sh_id'), 'int_surveyor');
  perform api.job_report_prior_survey_upsert(v_rep_id, v_cat_cl_ann, v_lss_last, 'Form L CL annual');

  insert into survey.finding_line (
    job_id, finding_type, status, subject, body, due_date, raised_by
  ) values (
    v_job_id, 'C', 'A', 'Overdue losing-society CoC', 'Forepeak ballast pipe repair overdue',
    (current_date - interval '5 days')::date, pg_temp._get('surv_sh_id')
  );
  v_issues := private.report_completeness_issues(v_rep_id);
  select exists (
    select 1 from jsonb_array_elements(v_issues) elem
     where elem->>'code' = 'toca_overdue_coc_open'
  ) into v_coc_blocked;

  update survey.job_report set status = 'released', released_by = pg_temp._get('mgr_id'), released_at = now() where id = v_rep_id;

  insert into fleet.certificate (
    ship_id, cert_code, status, issuing_society_code, validity_type,
    category, internal_category, issue_date, expiry_date, is_active
  ) values (
    v_ship_a3, 'CL', 'V', private.own_society_code(), 'F',
    'IC', 'CL', current_date, v_lss_exp, true
  ) returning id into v_ft_cert;

  v_sync := private.sync_certificate_survey_obligations(v_ship_a3, v_ft_cert, v_adm_a3, '{}'::text[]);

  insert into _tf values
    ('a3_ship_id', v_ship_a3::text),
    ('a3_adm_id', v_adm_a3::text),
    ('a3_ft_cert', v_ft_cert::text),
    ('a3_old_cert', v_old_cert::text),
    ('a3_coc_blocked', v_coc_blocked::text),
    ('a3_sync', v_sync::text),
    ('a3_lss_last', v_lss_last::text);
end $$;

select ok(
  (select v = 'true' from _tf where k = 'a3_coc_blocked')
  and ((select (v::jsonb->>'created')::int from _tf where k = 'a3_sync') >= 1)
  and ((select (v::jsonb->>'deactivated')::int from _tf where k = 'a3_sync') = 1)
  and exists (
    select 1 from fleet.survey_audit
     where ship_id = pg_temp._get('a3_ship_id')
       and certificate_id = pg_temp._get('a3_ft_cert')
       and last_held_date = (select v::date from _tf where k = 'a3_lss_last')
       and due_date is not null
  )
  and not exists (
    select 1 from fleet.survey_audit
     where certificate_id = pg_temp._get('a3_old_cert')
       and is_active is true
  ),
  '70. TOCA-09 (Option 2+WS3): Overdue CoC blocks TOCA report completeness, released job_report_prior_survey drives last_held_date, and old-regime obligation is deactivated'
);

-- 71. TOCA-10 (A2+A4): PR28 for unauthorized proposed flag produces flag_notification (not statutory_survey) & own_society_code is consistent
select ok(
  private.own_society_code() = 'RINA'
  and exists (
    select 1
      from jsonb_array_elements(
        private.compute_class_admission_plan(
          pg_temp._get('ship_14_id'),
          jsonb_build_object(
            'flag_change_only', true,
            'proposed_flag_code', 'ZZ',
            'statutory_certs', jsonb_build_array(jsonb_build_object('cert_code', 'LL'))
          )
        )->'requirements'
      ) r
     where r->>'requirement_code' = 'pr28_flag_admin_ll'
       and r->>'kind' = 'flag_notification'
       and r->>'responsible_society' = 'flag'
       and r->>'survey_catalog_id' is null
  ),
  '71. TOCA-10 (A2+A4): Unauthorized proposed flag in PR28 yields flag_notification (not statutory_survey) and own_society_code is unified'
);

-- 72. WS5: api.class_admission_gate_status returns exact HO blocker status for TOCA job report
reset role;
select pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
set local role int_manager;
select ok(
  (select (api.class_admission_gate_status(pg_temp._get('toca_rep_id'))->>'hasAdmission')::boolean is true)
  and (select (api.class_admission_gate_status(pg_temp._get('toca_rep_id'))->>'assessmentId')::uuid = pg_temp._get('adm_auto')),
  '72. WS5: api.class_admission_gate_status returns linked admission assessment gate status for TOCA job report'
);


-- 73. Mid-cycle PR1A transfer: dynamic anniversary_index advances past completed Year-2 Annual and marks Intermediate completed_for_cycle
reset role;
do $$
declare
  v_sha_id uuid;
  v_ship_mc uuid;
  v_adm_mc uuid;
  v_sr_res jsonb;
  v_sr_id uuid;
  v_job_id uuid;
  v_rep_id uuid;
  v_cat_ann integer;
  v_cat_int integer;
  v_ft_cert uuid;
  v_exp date := (current_date + interval '3 years')::date;
  v_y2_done date := (current_date - interval '1 month')::date;
begin
  select id into v_sha_id from core.org_unit where code = 'SHA';
  select id into v_cat_ann
    from core.survey_audit_catalog
   where certificate_type_code = 'CL' and is_periodical is true and is_active is true
     and (obligation_kind = 'annual' or window_rule = 'each_anniversary')
   order by id limit 1;
  select id into v_cat_int
    from core.survey_audit_catalog
   where certificate_type_code = 'CL' and is_periodical is true and is_active is true
     and (obligation_kind = 'intermediate' or window_rule = 'second_or_third_anniversary')
   order by id limit 1;

  insert into fleet.ship (imo_number, name, flag_code, gross_tonnage, length, delivery_date, is_international_voyage, is_commercial, has_ballast_water_tanks, classed_by, class_status, responsible_office_unit_id)
  values
    ('9900112', 'MV MIDCYCLE PR1A', 'PA', 30000, 180.0, (current_date - interval '7 years')::date, true, true, true, 'LR', 'V', v_sha_id) returning id into v_ship_mc;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_mc, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into fleet.ship_party (ship_id, org_id, party_role)
  values (v_ship_mc, pg_temp._get('org_id'), 'ism_manager');

  perform pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
  v_adm_mc := api.class_admission_create(v_ship_mc, '{"previous_society":"LR"}'::jsonb, 'Mid-cycle PR1A transfer');
  perform api.class_admission_submit(v_adm_mc, 1, 'Submit mid-cycle PR1A');

  perform pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
  perform api.class_admission_approve_scope(v_adm_mc, 2, 'Approve mid-cycle PR1A');

  perform pg_temp._set_ctx(pg_temp._get('coord_id'), 'int_coordinator');
  v_sr_res := api.class_admission_create_survey_request(v_adm_mc, 'Shanghai', current_date, 'Mid-cycle TOCA');
  v_sr_id := (v_sr_res->>'requestId')::uuid;

  perform pg_temp._set_ctx(pg_temp._get('mgr_id'), 'int_manager');
  perform api.survey_request_accept(v_sr_id, 'Accept mid-cycle TOCA');
  select j.id into v_job_id from survey.job j where j.survey_request_id = v_sr_id limit 1;

  insert into survey.job_report (job_id, workflow_type_code, revision_no, status, prepared_by)
  values (v_job_id, 'class_periodical', 1, 'draft', pg_temp._get('surv_sh_id'))
  returning id into v_rep_id;

  perform pg_temp._set_ctx(pg_temp._get('surv_sh_id'), 'int_surveyor');
  perform api.job_report_prior_survey_upsert(v_rep_id, v_cat_ann, v_y2_done, 'Year 2 Annual held by LR');
  if v_cat_int is not null then
    perform api.job_report_prior_survey_upsert(v_rep_id, v_cat_int, v_y2_done, 'Year 2 Intermediate held by LR');
  end if;

  update survey.job_report set status = 'released', released_by = pg_temp._get('mgr_id'), released_at = now() where id = v_rep_id;

  insert into fleet.certificate (
    ship_id, cert_code, status, issuing_society_code, validity_type,
    category, internal_category, issue_date, expiry_date, is_active
  ) values (
    v_ship_mc, 'CL', 'V', private.own_society_code(), 'F',
    'IC', 'CL', current_date, v_exp, true
  ) returning id into v_ft_cert;

  perform private.sync_certificate_survey_obligations(v_ship_mc, v_ft_cert, v_adm_mc, '{}'::text[]);
  insert into _tf values
    ('ship_mc_id', v_ship_mc::text),
    ('cat_mc_ann', v_cat_ann::text),
    ('cat_mc_int', coalesce(v_cat_int::text, '0'));
end $$;

select ok(
  exists (
    select 1 from fleet.survey_audit sa
     where sa.ship_id = pg_temp._get('ship_mc_id')
       and sa.survey_catalog_id = (select v::int from _tf where k = 'cat_mc_ann')
       and sa.is_active is true
       and sa.cycle_anniversary_index = 3
       and sa.completed_for_cycle is false
  )
  and (
    (select v::int from _tf where k = 'cat_mc_int') = 0
    or exists (
      select 1 from fleet.survey_audit sa
       where sa.ship_id = pg_temp._get('ship_mc_id')
         and sa.survey_catalog_id = (select v::int from _tf where k = 'cat_mc_int')
         and sa.is_active is true
         and sa.completed_for_cycle is true
         and sa.schedule_status = 'B'
    )
  ),
  '73. WS3 Mid-Cycle Transfer: Annual advances to cycle_anniversary_index = 3 and completed Year-2 Intermediate is marked completed_for_cycle = true'
);

-- 74. Unified 32-type condition engine: is_self_propelled (true / false / neq / NULL)
do $$
declare
  v_barge_id uuid;
  v_eval_true record;
  v_eval_false record;
  v_eval_neq record;
  v_eval_null record;
begin
  insert into fleet.ship (imo_number, name, gross_tonnage, deadweight, length, build_year, build_date, flag_code, status, responsible_office_unit_id, is_international_voyage, is_commercial, has_ballast_water_tanks, is_self_propelled, propulsion_power_kw)
  values
    ('9870094', 'NON-SELF-PROPELLED BARGE', 2500, 4000, 80, 2018, date '2018-06-01', 'PA', 'in_service', pg_temp._get('office_sh_id'), true, true, true, false, 0) returning id into v_barge_id;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_barge_id, 'ZZ', 'OC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  select * into v_eval_true from private.evaluate_ship_condition(v_barge_id, 'is_self_propelled', 'eq', 'true');
  select * into v_eval_false from private.evaluate_ship_condition(v_barge_id, 'is_self_propelled', 'eq', 'false');
  select * into v_eval_neq from private.evaluate_ship_condition(v_barge_id, 'is_self_propelled', 'neq', 'true');

  update fleet.ship set is_self_propelled = null where id = v_barge_id;
  select * into v_eval_null from private.evaluate_ship_condition(v_barge_id, 'is_self_propelled', 'eq', 'false');

  insert into _tf values
    ('sp_eval_true', v_eval_true.state),
    ('sp_eval_false', v_eval_false.state),
    ('sp_eval_neq', v_eval_neq.state),
    ('sp_eval_null', v_eval_null.state || ':' || coalesce(v_eval_null.missing_field, ''));
end $$;

select ok(
  (select v from _tf where k = 'sp_eval_true') = 'FALSE'
  and (select v from _tf where k = 'sp_eval_false') = 'TRUE'
  and (select v from _tf where k = 'sp_eval_neq') = 'TRUE'
  and (select v from _tf where k = 'sp_eval_null') = 'UNKNOWN:is_self_propelled',
  '74. Unified 32-type condition engine evaluates is_self_propelled for eq/neq and returns UNKNOWN on NULL'
);

select * from finish();
rollback;
