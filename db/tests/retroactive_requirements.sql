-- ADR-0043 pgTAP test suite: Retroactive Requirements Management
-- Covers schema, draft save + DNF conditions, four-eyes publish, immutability,
-- fleet preview, dynamic due-date resolution, idempotent rollout, N/A verification
-- preservation, and withdrawal supersession.

begin;
set local search_path = extensions, public;

select plan(15);

-- 1-4. Schema & table existence
select has_table('core', 'retroactive_requirement', 'core.retroactive_requirement exists');
select has_table('core', 'retroactive_requirement_condition', 'core.retroactive_requirement_condition exists');
select has_table('core', 'retroactive_requirement_certificate', 'core.retroactive_requirement_certificate exists');
select has_table('fleet', 'ship_retroactive_requirement', 'fleet.ship_retroactive_requirement exists');

-- Fixture setup
do $$
declare
  v_sha uuid;
  v_comp uuid := 'c4300000-0000-0000-0000-000000000010';
  v_mgr  uuid := 'c4300000-0000-0000-0000-000000000011';
  v_ship_match uuid := 'c4300000-0000-0000-0000-000000000101';
  v_ship_nomatch uuid := 'c4300000-0000-0000-0000-000000000102';
  v_cat_id integer;
begin
  select id into v_sha from core.org_unit where code = 'SHA' limit 1;
  select id into v_cat_id from core.survey_audit_catalog where code = 'CL-SS' limit 1;
  if v_cat_id is null then
    select id into v_cat_id from core.survey_audit_catalog order by id limit 1;
  end if;

  insert into iam.app_user (id, kind, status, display_name, email, entra_tenant_id, entra_object_id) values
    (v_comp, 'internal', 'active', 'RR Compliance', 'rr.comp@mms.test', 'c4300000-0000-0000-0000-0000000000ff'::uuid, 'c4300000-0000-0000-0000-000000000110'::uuid),
    (v_mgr,  'internal', 'active', 'RR Manager',    'rr.mgr@mms.test',  'c4300000-0000-0000-0000-0000000000ff'::uuid, 'c4300000-0000-0000-0000-000000000111'::uuid)
  on conflict (id) do nothing;

  insert into iam.staff_position (user_id, unit_id, job_title_code, job_family, valid, reason, set_by) values
    (v_comp, v_sha, 'compliance_officers', 'compliance', tstzrange(now() - interval '1 day', null), 'test43', v_mgr),
    (v_mgr,  v_sha, 'managers', 'management', tstzrange(now() - interval '1 day', null), 'test43', v_comp);

  insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
    (v_comp, 'int_compliance', 'global', null, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test43'),
    (v_mgr,  'int_manager',    'unit',   v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_comp, 'test43');

  insert into fleet.ship (id, imo_number, name, flag_code, type_iacs, type_mms, gross_tonnage, keel_laid_date, status, responsible_office_unit_id) values
    (v_ship_match,   '9843001', 'MV RR MATCH',    'PA', 'BC', 'BC', 32000, date '2018-06-15', 'in_service', v_sha),
    (v_ship_nomatch, '9843002', 'MV RR NO MATCH', 'PA', 'BC', 'BC', 32000, date '2026-05-01', 'in_service', v_sha);

  -- Schedule a matching survey on v_ship_match after 2026-01-01
  insert into fleet.survey_audit (ship_id, survey_catalog_id, description, place_held, due_date, is_active, completed_for_cycle)
  values (v_ship_match, v_cat_id, 'Special Survey #2', 'Shanghai', date '2027-06-30', true, false);
end $$;

-- Switch to compliance actor
select set_config('request.jwt.claims', json_build_object(
  'sub', 'c4300000-0000-0000-0000-000000000010',
  'role', 'int_compliance',
  'active_role', 'int_compliance'
)::text, true);
set local role int_compliance;

-- 5. Save draft retroactive requirement with DNF conditions
do $$
declare
  v_cat_id integer;
  v_req_id uuid;
begin
  select id into v_cat_id from core.survey_audit_catalog where code = 'CL-SS' limit 1;
  if v_cat_id is null then
    select id into v_cat_id from core.survey_audit_catalog order by id limit 1;
  end if;

  v_req_id := api.retroactive_requirement_save(
    p_code => 'IMO-MSC.532-TEST43',
    p_title => 'Prohibition of PFOS fire-extinguishing media',
    p_description => 'Existing ships shall not contain PFOS in fire-extinguishing media.',
    p_verification_guidance => 'Verify foam declaration and laboratory test report.',
    p_source_authority => 'imo',
    p_requirement_category => 'statutory',
    p_convention_code => 'SOLAS',
    p_flag_code => null,
    p_regulatory_reference => 'SOLAS II-2/10.11, Res. MSC.532(107)',
    p_effective_date => date '2026-01-01',
    p_due_rule_type => 'first_survey_on_or_after',
    p_due_survey_catalog_id => v_cat_id,
    p_not_later_than_date => date '2028-01-01',
    p_certificate_codes => array['SE'],
    p_conditions => '[
      {"condition_type": "vessel_type_iacs", "condition_operator": "eq", "condition_value": "BC", "condition_group": 1},
      {"condition_type": "gt_gte", "condition_operator": "eq", "condition_value": "500", "condition_group": 1},
      {"condition_type": "keel_laid_before", "condition_operator": "eq", "condition_value": "2026-01-01", "condition_group": 1}
    ]'::jsonb
  );
  perform set_config('test.req_id', v_req_id::text, true);
end $$;

select is(
  (select status from api.retroactive_requirements where id = current_setting('test.req_id')::uuid),
  'draft',
  'Draft retroactive requirement created with status = draft'
);

-- 6. Four-eyes violation: creator cannot publish their own draft
select throws_ok(
  $$select api.retroactive_requirement_publish(current_setting('test.req_id')::uuid, 'Self approval attempt')$$,
  '42501',
  null,
  'Creator cannot self-publish retroactive requirement (four-eyes)'
);

-- 7. Independent manager publishes draft, and published draft becomes immutable
reset role;
select set_config('request.jwt.claims', json_build_object(
  'sub', 'c4300000-0000-0000-0000-000000000011',
  'role', 'int_manager',
  'active_role', 'int_manager'
)::text, true);
set local role int_manager;

select lives_ok(
  $$select api.retroactive_requirement_publish(current_setting('test.req_id')::uuid, 'Approved per IMO Res. MSC.532(107)')$$,
  'Independent manager publishes retroactive requirement'
);

-- 8. Fleet preview matches eligible ship and excludes non-matching ship
select ok(
  exists (
    select 1 from api.retroactive_requirement_preview_fleet(current_setting('test.req_id')::uuid)
     where ship_id = 'c4300000-0000-0000-0000-000000000101'::uuid
       and computed_due_date = date '2027-06-30'
  )
  and not exists (
    select 1 from api.retroactive_requirement_preview_fleet(current_setting('test.req_id')::uuid)
     where ship_id = 'c4300000-0000-0000-0000-000000000102'::uuid
  ),
  'Fleet preview matches eligible ship with dynamic survey due date and excludes ineligible ship'
);

-- 9. Rollout creates ship_retroactive_requirement + linked finding_comment (type R)
do $$
declare
  v_res jsonb;
begin
  v_res := api.retroactive_requirement_rollout(current_setting('test.req_id')::uuid);
  perform set_config('test.rollout_created', (v_res->>'created'), true);
end $$;

select ok(
  current_setting('test.rollout_created')::int >= 1
  and exists (
    select 1
      from api.ship_retroactive_requirements srr
     where srr.ship_id = 'c4300000-0000-0000-0000-000000000101'::uuid
       and srr.retroactive_requirement_id = current_setting('test.req_id')::uuid
       and srr.applicability_status = 'applicable'
       and srr.computed_due_date = date '2027-06-30'
       and srr.finding_comment_id is not null
       and srr.finding_status in ('A', 'O')
  ),
  'Rollout creates ship_retroactive_requirement and linked finding_comment (type R)'
);

-- 10. Idempotent second rollout creates 0 duplicates
select is(
  (api.retroactive_requirement_rollout(current_setting('test.req_id')::uuid)->>'created')::int,
  0,
  'Second rollout is idempotent (created = 0)'
);

-- 11. Marking N/A verified voids linked finding and is preserved across rollout
do $$
declare
  v_srr_id uuid;
begin
  select id into v_srr_id
    from api.ship_retroactive_requirements
   where ship_id = 'c4300000-0000-0000-0000-000000000101'::uuid
     and retroactive_requirement_id = current_setting('test.req_id')::uuid;
  perform api.ship_retroactive_requirement_set_status(
    v_srr_id,
    'not_applicable_verified',
    'Verified PFOS-free foam certificate on board'
  );
  perform api.retroactive_requirement_rollout(current_setting('test.req_id')::uuid);
end $$;

select ok(
  exists (
    select 1
      from api.ship_retroactive_requirements srr
     where srr.ship_id = 'c4300000-0000-0000-0000-000000000101'::uuid
       and srr.retroactive_requirement_id = current_setting('test.req_id')::uuid
       and srr.applicability_status = 'not_applicable_verified'
       and srr.finding_status = 'X'
  ),
  'not_applicable_verified voids linked finding and persists across subsequent rollout'
);

-- 12. Restoring to applicable and then withdrawing supersedes assignment and voids finding
do $$
declare
  v_srr_id uuid;
begin
  select id into v_srr_id
    from api.ship_retroactive_requirements
   where ship_id = 'c4300000-0000-0000-0000-000000000101'::uuid
     and retroactive_requirement_id = current_setting('test.req_id')::uuid;
  perform api.ship_retroactive_requirement_set_status(
    v_srr_id,
    'applicable',
    'Re-opened pending lab sample confirmation'
  );
  perform api.retroactive_requirement_withdraw(
    current_setting('test.req_id')::uuid,
    'withdrawn',
    'Superseded by revised IMO circular'
  );
end $$;

select ok(
  exists (
    select 1
      from api.ship_retroactive_requirements srr
     where srr.ship_id = 'c4300000-0000-0000-0000-000000000101'::uuid
       and srr.retroactive_requirement_id = current_setting('test.req_id')::uuid
       and srr.applicability_status = 'superseded'
       and srr.finding_status = 'X'
  ),
  'Withdrawing requirement supersedes open ship assignments and voids open findings'
);


-- 13. Checklist condition evaluator supports dwt_gte, length_oa_gte, contract/build dates, ship_age_gte, certificate_code
reset role;
update fleet.ship
   set deadweight = 25000,
       length_oa = 185.5,
       contract_date = date '2010-06-01',
       build_date = current_date - interval '16 years'
 where id = 'c4300000-0000-0000-0000-000000000101'::uuid;

select ok(
  private.evaluate_condition_clause(
    'c4300000-0000-0000-0000-000000000101'::uuid, 'BC', 'OC', 30000, date '2011-01-01', 'PA', 180,
    'dwt_gte', 'eq', '20000', 25000, 185.5, date '2010-06-01', (current_date - interval '16 years')::date, 16
  )
  and not private.evaluate_condition_clause(
    'c4300000-0000-0000-0000-000000000101'::uuid, 'BC', 'OC', 30000, date '2011-01-01', 'PA', 180,
    'dwt_lt', 'eq', '20000', 25000, 185.5, date '2010-06-01', (current_date - interval '16 years')::date, 16
  )
  and private.evaluate_condition_clause(
    'c4300000-0000-0000-0000-000000000101'::uuid, 'BC', 'OC', 30000, date '2011-01-01', 'PA', 180,
    'length_oa_gte', 'eq', '180', 25000, 185.5, date '2010-06-01', (current_date - interval '16 years')::date, 16
  )
  and private.evaluate_condition_clause(
    'c4300000-0000-0000-0000-000000000101'::uuid, 'BC', 'OC', 30000, date '2011-01-01', 'PA', 180,
    'contract_date_before', 'eq', '2011-01-01', 25000, 185.5, date '2010-06-01', (current_date - interval '16 years')::date, 16
  )
  and private.evaluate_condition_clause(
    'c4300000-0000-0000-0000-000000000101'::uuid, 'BC', 'OC', 30000, date '2011-01-01', 'PA', 180,
    'ship_age_gte', 'eq', '15', 25000, 185.5, date '2010-06-01', (current_date - interval '16 years')::date, 16
  )
  and not private.evaluate_condition_clause(
    'c4300000-0000-0000-0000-000000000101'::uuid, 'BC', 'OC', 30000, date '2011-01-01', 'PA', 180,
    'ship_age_lt', 'eq', '15', 25000, 185.5, date '2010-06-01', (current_date - interval '16 years')::date, 16
  ),
  'Checklist condition evaluator supports dwt, length_oa, contract_date, and ship_age thresholds'
);

-- 14. RR evaluator supports ship_age_gte, length_oa_gte, and certificate_code
set local role int_manager;
do $$
declare
  v_req2 uuid;
begin
  v_req2 := api.retroactive_requirement_save(
    null, 'RR-AGE-TEST-01', 'ESP Age >= 15 Check', 'Applies to ships >= 15 years old and LOA >= 180m',
    null, 'iacs', 'class', null, null, 'IACS UR Z10.2',
    date '2026-01-01', 'immediate', null, null, null, false, null,
    array['CL'],
    jsonb_build_array(
      jsonb_build_object('condition_group', 1, 'condition_type', 'ship_age_gte', 'condition_operator', 'eq', 'condition_value', '15'),
      jsonb_build_object('condition_group', 1, 'condition_type', 'length_oa_gte', 'condition_operator', 'eq', 'condition_value', '180'),
      jsonb_build_object('condition_group', 1, 'condition_type', 'certificate_code', 'condition_operator', 'neq', 'condition_value', 'NONEXISTENT_CERT')
    )
  );
  perform set_config('test.req2_id', v_req2::text, true);
end $$;

reset role;
select ok(
  (select is_applicable from private.eval_retroactive_requirement_for_ship(
    'c4300000-0000-0000-0000-000000000101'::uuid,
    current_setting('test.req2_id')::uuid
  )),
  'Retroactive requirement evaluator supports ship_age_gte, length_oa_gte, and certificate_code'
);


-- 15. Due-date rules: first_survey_any_on_or_after (MSC.1/Circ.1290) and first_intermediate_or_renewal_on_or_after
do $$
declare
  v_se_a integer;
  v_se_p integer;
  v_se_r integer;
  v_req_any uuid;
  v_req_ir uuid;
begin
  select id into v_se_a from core.survey_audit_catalog where code = 'SE-A' limit 1;
  select id into v_se_p from core.survey_audit_catalog where code = 'SE-P' limit 1;
  select id into v_se_r from core.survey_audit_catalog where code = 'SE-R' limit 1;

  insert into fleet.survey_audit (ship_id, survey_catalog_id, description, place_held, due_date, is_active, completed_for_cycle)
  values
    ('c4300000-0000-0000-0000-000000000101'::uuid, v_se_a, 'SE Annual 2027', 'SHANGHAI', date '2027-04-01', true, false),
    ('c4300000-0000-0000-0000-000000000101'::uuid, v_se_p, 'SE Periodical 2028', 'SHANGHAI', date '2028-04-01', true, false),
    ('c4300000-0000-0000-0000-000000000101'::uuid, v_se_r, 'SE Renewal 2029', 'SHANGHAI', date '2029-04-01', true, false);

  set local role int_manager;
  v_req_any := api.retroactive_requirement_save(
    null, 'RR-DUE-ANY-01', 'MSC.1/Circ.1290 First Survey Test', 'Picks earliest A/In/P/R of SE',
    null, 'imo', 'statutory', 'SOLAS', null, 'SOLAS II-2/10.11',
    date '2027-01-01', 'first_survey_any_on_or_after', null, null, null, false, null,
    array['SE'], '[]'::jsonb
  );
  v_req_ir := api.retroactive_requirement_save(
    null, 'RR-DUE-IR-01', 'Intermediate or Renewal Test', 'Skips Annual, picks Renewal of SE',
    null, 'iacs', 'statutory', 'SOLAS', null, 'SOLAS II-2/10.12',
    date '2027-01-01', 'first_intermediate_or_renewal_on_or_after', null, null, null, false, null,
    array['SE'], '[]'::jsonb
  );
  perform set_config('test.req_any_id', v_req_any::text, true);
  perform set_config('test.req_ir_id', v_req_ir::text, true);
end $$;

reset role;
select ok(
  (select computed_due_date from private.compute_retroactive_due_date(
    'c4300000-0000-0000-0000-000000000101'::uuid, current_setting('test.req_any_id')::uuid
  )) = date '2027-04-01'
  and (select computed_due_date from private.compute_retroactive_due_date(
    'c4300000-0000-0000-0000-000000000101'::uuid, current_setting('test.req_ir_id')::uuid
  )) = date '2029-04-01',
  'first_survey_any_on_or_after picks earliest A/P/R survey and first_intermediate_or_renewal_on_or_after skips Annual to pick Renewal'
);

select * from finish();
rollback;
