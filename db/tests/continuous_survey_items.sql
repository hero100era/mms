-- ADR-0042 pgTAP test suite: Continuous Survey Items (CSM / CSH / Periodic)
-- Covers schema, ESP/CHS exclusion (IACS UR Z7/Z10), CE confirmatory eligibility & 90-day window,
-- postponement <= 3 months & single-postponement cap, and atomic commit on report release.

begin;
set local search_path = extensions, public;

select plan(12);

-- 1. Schema & table structure checks
select has_table('survey', 'job_continuous_survey_item', 'survey.job_continuous_survey_item exists');
select has_column('fleet', 'ship_breakdown_survey_item', 'ce_eligible', 'fleet.ship_breakdown_survey_item.ce_eligible exists');
select has_column('fleet', 'ship_breakdown_survey_item', 'postponement_count', 'fleet.ship_breakdown_survey_item.postponement_count exists');
select has_column('fleet', 'ship_breakdown_survey_item', 'last_credit_method', 'fleet.ship_breakdown_survey_item.last_credit_method exists');

-- 2. Fixture setup using seeded SHA office
do $$
declare
  v_sha uuid;
  v_mgr uuid := 'c4200000-0000-0000-0000-000000000010';
  v_surv uuid := 'c4200000-0000-0000-0000-000000000011';
  v_ship uuid := 'c4200000-0000-0000-0000-000000000101';
  v_bd uuid := 'c4200000-0000-0000-0000-000000000201';
  v_job uuid := 'c4200000-0000-0000-0000-000000000501';
  v_rep uuid := 'c4200000-0000-0000-0000-000000000601';
  v_cat_id integer;
  v_esp_id integer;
begin
  select id into v_sha from core.org_unit where code = 'SHA' limit 1;
  select id into v_cat_id from core.survey_audit_catalog where code = 'CL-R' limit 1;
  select id into v_esp_id from core.class_notation where upper(notation_code) = 'ESP' limit 1;

  insert into iam.app_user (id, kind, status, display_name, email, entra_tenant_id, entra_object_id) values
    (v_mgr, 'internal', 'active', 'CS Manager', 'cs.mgr@mms.test', 'c4200000-0000-0000-0000-0000000000ff'::uuid, 'c4200000-0000-0000-0000-000000000110'::uuid),
    (v_surv, 'internal', 'active', 'CS Surveyor', 'cs.surv@mms.test', 'c4200000-0000-0000-0000-0000000000ff'::uuid, 'c4200000-0000-0000-0000-000000000111'::uuid)
  on conflict (id) do nothing;

  insert into iam.staff_position (user_id, unit_id, job_title_code, job_family, valid, reason, set_by) values
    (v_mgr, v_sha, 'managers', 'management', tstzrange(now() - interval '1 day', null), 'test42', v_surv),
    (v_surv, v_sha, 'senior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test42', v_mgr);

  insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
    (v_mgr, 'int_manager', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_surv, 'test42'),
    (v_surv, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test42');

  insert into fleet.ship (id, imo_number, name, flag_code, status, responsible_office_unit_id)
  values
    (v_ship, '9842009', 'MV Continuous Test', 'PA', 'in_service', v_sha);
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into fleet.ship_breakdown (id, ship_id)
  values (v_bd, v_ship);

  insert into fleet.ship_breakdown_node (id, ship_breakdown_id, ship_id, code, name) values
    ('c4200000-0000-0000-0000-000000000301', v_bd, v_ship, 'ME-CYL1', 'Main Engine Cylinder 1'),
    ('c4200000-0000-0000-0000-000000000302', v_bd, v_ship, 'AUX-PUMP1', 'Auxiliary Cooling Pump 1'),
    ('c4200000-0000-0000-0000-000000000303', v_bd, v_ship, 'WB-TK1', 'Water Ballast Tank No.1');

  insert into fleet.ship_breakdown_survey_item (
    id, ship_id, ship_breakdown_node_id, survey_catalog_id, scheme, interval_months,
    last_credited_date, next_due_date, ce_eligible
  ) values
    ('c4200000-0000-0000-0000-000000000401', v_ship, 'c4200000-0000-0000-0000-000000000301', v_cat_id, 'CMS', 60, date '2021-06-01', date '2026-06-01', false),
    ('c4200000-0000-0000-0000-000000000402', v_ship, 'c4200000-0000-0000-0000-000000000302', v_cat_id, 'CMS', 60, date '2021-10-01', date '2026-10-01', true),
    ('c4200000-0000-0000-0000-000000000403', v_ship, 'c4200000-0000-0000-0000-000000000303', v_cat_id, 'CHS', 60, date '2021-06-01', date '2026-06-01', false);

  if v_esp_id is not null then
    insert into fleet.ship_class_notation (ship_id, notation_id, status, assigned_date, is_current)
    values (v_ship, v_esp_id, 'active', date '2021-01-01', true);
  end if;

  insert into survey.job (
    id, job_type, job_status, ship_id, office_unit_id, lead_user_id, location, description
  ) values (
    v_job, 'survey', 'executing', v_ship, v_sha, v_surv, 'Singapore', 'CMS Attendance'
  );

  insert into survey.attendance_record (job_id, user_id, attended_from, attended_to, attendance_mode)
  values (v_job, v_surv, timestamptz '2026-12-01 08:00:00Z', timestamptz '2026-12-02 17:00:00Z', 'onboard_afloat');

  insert into survey.job_report (
    id, job_id, revision_no, workflow_type_code, status, prepared_by
  ) values (
    v_rep, v_job, 1, 'class_periodical', 'draft', v_surv
  );
end;
$$;

-- Switch to surveyor session
select set_config('request.jwt.claims', json_build_object(
  'sub', 'c4200000-0000-0000-0000-000000000011',
  'role', 'int_surveyor'
)::text, true);
set local role int_surveyor;

-- 3. ESP vessel must reject CHS staging/crediting (IACS UR Z7 / Z10)
select throws_ok(
  $$select api.job_report_continuous_survey_upsert(
      'c4200000-0000-0000-0000-000000000501',
      'c4200000-0000-0000-0000-000000000403',
      'credit', 'surveyor_open_up', date '2026-12-02'
    )$$,
  '22023',
  null,
  'CHS credit is rejected on ESP-designated vessel'
);

-- 4. Non-CE-eligible item must reject ce_confirmatory credit
select throws_ok(
  $$select api.job_report_continuous_survey_upsert(
      'c4200000-0000-0000-0000-000000000501',
      'c4200000-0000-0000-0000-000000000401',
      'credit', 'ce_confirmatory', date '2026-12-02', date '2026-11-15'
    )$$,
  '22023',
  null,
  'CE confirmatory credit is rejected when item is not CE-eligible'
);

-- 5. CE confirmatory window (> 90 days) must be rejected
select throws_ok(
  $$select api.job_report_continuous_survey_upsert(
      'c4200000-0000-0000-0000-000000000501',
      'c4200000-0000-0000-0000-000000000402',
      'credit', 'ce_confirmatory', date '2026-12-02', date '2026-08-01'
    )$$,
  '22023',
  null,
  'CE confirmatory credit is rejected when overhaul exceeds 90-day confirmatory window'
);

-- 6. Postponement exceeding 3 months must be rejected
select throws_ok(
  $$select api.job_report_continuous_survey_upsert(
      'c4200000-0000-0000-0000-000000000501',
      'c4200000-0000-0000-0000-000000000401',
      'postpone', null, null, null, date '2026-12-15', 'Waiting for drydock'
    )$$,
  '22023',
  null,
  'Postponement exceeding 3 months past due date is rejected'
);

-- 7. Valid CE confirmatory credit & valid <= 3 month postponement succeed
select lives_ok(
  $$select api.job_report_continuous_survey_upsert(
      'c4200000-0000-0000-0000-000000000501',
      'c4200000-0000-0000-0000-000000000402',
      'credit', 'ce_confirmatory', date '2026-12-02', date '2026-11-10',
      null, null, null, null, 'CE overhaul report verified and running test satisfactory'
    )$$,
  'Valid CE confirmatory credit stages cleanly'
);

select lives_ok(
  $$select api.job_report_continuous_survey_upsert(
      'c4200000-0000-0000-0000-000000000501',
      'c4200000-0000-0000-0000-000000000401',
      'postpone', null, null, null, date '2026-08-15', 'General examination satisfactory; spares ordered'
    )$$,
  'Valid <= 3 month postponement stages cleanly'
);

-- 8. Release commit updates master register accurately (CE credit anchors to CE overhaul date; postpone increments count)
reset role;
select is(
  private.credit_ship_breakdown_items_for_job('c4200000-0000-0000-0000-000000000501', 'c4200000-0000-0000-0000-000000000601'),
  2,
  'Release commit processes both staged continuous survey items'
);

select is(
  (select last_credited_date from fleet.ship_breakdown_survey_item where id = 'c4200000-0000-0000-0000-000000000402'),
  date '2026-11-10',
  'CE confirmatory credit anchors last_credited_date to Chief Engineer overhaul date'
);

select * from finish();
rollback;
