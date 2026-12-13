-- Survey window management & HSSC cycle engine pgTAP test suite
-- Covers Phases 0-3:
-- - private.anniversary_in_year (leap year, month-end clamping)
-- - private.infer_cycle_kind (flag is_hssc = true vs false)
-- - private.survey_window (annual, intermediate 18m, renewal, bottom 36m, audit_intermediate)
-- - fleet.survey_schedule_event append-only enforcement
-- - api.survey_schedule derived status & SOLAS I/14(i) certificate_validity_status
-- - api.survey_overdue_worklist recommended actions (D3)
-- - api.survey_request_window_check advance & overdue classifications (W11)
-- - api.survey_extension_grant statutory caps & authorisation doc gate (W6)
-- - api.survey_cycle_harmonise_preview / apply respecting core.flag.is_hssc (D1)

begin;
set search_path = extensions, public;

select plan(18);

-- 1-3: Month-end and leap-year clamping without drift (W12)
select is(
  private.anniversary_in_year(2::smallint, 29::smallint, 2024),
  date '2024-02-29',
  '1. Leap-year 29 Feb anniversary stays 29 Feb in leap year'
);

select is(
  private.anniversary_in_year(2::smallint, 29::smallint, 2025),
  date '2025-02-28',
  '2. Leap-year 29 Feb anniversary clamps to 28 Feb in non-leap year'
);

select is(
  private.anniversary_in_year(4::smallint, 31::smallint, 2026),
  date '2026-04-30',
  '3. 31st anniversary clamps cleanly to 30 Apr in 30-day month'
);

-- 4-5: Flag HSSC scheme determines harmonised vs per-certificate statutory cycle (D1)
select is(
  private.infer_cycle_kind('SC', 'SC-A', 'survey', true),
  'hssc',
  '4. Statutory survey under HSSC flag maps to shared hssc cycle'
);

select is(
  private.infer_cycle_kind('SC', 'SC-A', 'survey', false),
  'certificate',
  '5. Statutory survey under non-HSSC flag maps to per-certificate cycle'
);

-- Setup test ships (one HSSC flag, one non-HSSC flag), cycle, certificate, survey_audit, event
do $$
declare
  v_hq uuid;
  v_ship uuid := 'f4100000-0000-0000-0000-000000000010';
  v_ship_non_hssc uuid := 'f4100000-0000-0000-0000-000000000011';
  v_cycle uuid := 'f4100000-0000-0000-0000-000000000020';
  v_cert uuid := 'f4100000-0000-0000-0000-000000000030';
  v_sa_overdue uuid := 'f4100000-0000-0000-0000-000000000040';
  v_sa_future uuid := 'f4100000-0000-0000-0000-000000000041';
  v_ev uuid := 'f4100000-0000-0000-0000-000000000050';
begin
  select id into v_hq from core.org_unit where code = 'HQ' limit 1;

  insert into core.flag (code, name, fullname, is_hssc, amend_expiry_on_advance, is_active)
  values ('ZNH', 'NonHSSC', 'Test Non-HSSC Flag', false, false, true)
  on conflict (code) do update set is_hssc = false;

  insert into fleet.ship (id, name, imo_number, flag_code, responsible_office_unit_id, status)
  values
    (v_ship, 'MV HSSC WINDOW TEST', '9941001', 'PA', v_hq, 'AC'),
    (v_ship_non_hssc, 'MV NON-HSSC TEST', '9941002', 'ZNH', v_hq, 'AC');

  insert into fleet.survey_cycle (
    id, ship_id, cycle_kind, anniversary_month, anniversary_day,
    cycle_start_date, cycle_expiry_date, status
  ) values (
    v_cycle, v_ship, 'hssc', 6, 15,
    date '2025-06-15', date '2030-06-15', 'active'
  );

  insert into fleet.certificate (
    id, ship_id, status, issuing_society_code, cert_code,
    validity_type, category, internal_category, issue_date, expiry_date
  ) values (
    v_cert, v_ship, 'V', 'MMS', 'SC',
    'FT', 'ST', 'ST', date '2025-06-15', date '2030-06-15'
  );

  insert into fleet.survey_audit (
    id, ship_id, certificate_id, survey_cycle_id, obligation_kind, cycle_anniversary_index,
    description, last_held_date, place_held, due_date, window_from, window_to, schedule_status
  ) values
    (v_sa_overdue, v_ship, v_cert, v_cycle, 'annual', 1,
     'SC Annual Overdue Test', current_date - 400, 'Panama',
     current_date - 120, current_date - 210, current_date - 30, 'D'),
    (v_sa_future, v_ship, v_cert, v_cycle, 'annual', 2,
     'SC Annual Future Test', current_date - 60, 'Panama',
     current_date + 300, current_date + 210, current_date + 390, 'B');

  insert into fleet.survey_schedule_event (
    id, ship_id, survey_cycle_id, survey_audit_id, event_type, legal_basis
  ) values (
    v_ev, v_ship, v_cycle, v_sa_overdue, 'cycle_created', 'HSSC Res. A.1207(34)'
  );
end $$;

-- 6: Annual window (1st anniversary = 2026-06-15, ±3 months)
select is(
  (select row(due_date, window_from, window_to)::text
     from private.survey_window('f4100000-0000-0000-0000-000000000020', 'annual', 1::smallint)),
  row(date '2026-06-15', date '2026-03-15', date '2026-09-15')::text,
  '6. Annual 1st anniversary window is 2026-03-15 .. 2026-09-15 (due 2026-06-15)'
);

-- 7: Intermediate window (2nd anniv -3m .. 3rd anniv +3m = 18 months, fixing W4)
select is(
  (select row(due_date, window_from, window_to)::text
     from private.survey_window('f4100000-0000-0000-0000-000000000020', 'intermediate', 3::smallint)),
  row(date '2028-06-15', date '2027-03-15', date '2028-09-15')::text,
  '7. Intermediate window spans 2nd anniv -3m to 3rd anniv +3m (2027-03-15 .. 2028-09-15)'
);

-- 8: Renewal window (expiry -3m .. expiry)
select is(
  (select row(due_date, window_from, window_to)::text
     from private.survey_window('f4100000-0000-0000-0000-000000000020', 'renewal', 5::smallint)),
  row(date '2030-06-15', date '2030-03-15', date '2030-06-15')::text,
  '8. Renewal window spans cycle_expiry_date -3m to cycle_expiry_date'
);

-- 9: Bottom survey 36-month maximum interval (W13)
select is(
  (select row(due_date, window_from, window_to)::text
     from private.survey_window('f4100000-0000-0000-0000-000000000020', 'bottom', null, date '2025-05-01')),
  row(date '2028-05-01', date '2028-02-01', date '2028-05-01')::text,
  '9. Bottom survey caps due_date at last_completed + 36 months when earlier than cycle expiry'
);

-- 10: Audit intermediate window (ISM/ISPS/MLC: 2nd anniv .. 3rd anniv)
select is(
  (select row(due_date, window_from, window_to)::text
     from private.survey_window('f4100000-0000-0000-0000-000000000020', 'audit_intermediate', 3::smallint)),
  row(date '2028-06-15', date '2027-06-15', date '2028-06-15')::text,
  '10. Audit intermediate window spans 2nd anniversary to 3rd anniversary'
);

-- 11: Append-only trigger on fleet.survey_schedule_event
select throws_ok(
  $$ update fleet.survey_schedule_event set legal_basis = 'tampered' where id = 'f4100000-0000-0000-0000-000000000050' $$,
  '42501',
  null,
  '11. fleet.survey_schedule_event rejects UPDATE (append-only)'
);

-- 12: api.survey_schedule derives overdue status & SOLAS I/14(i) certificate invalidity
select is(
  (select row(derived_status, certificate_validity_status)::text
     from api.survey_schedule
    where id = 'f4100000-0000-0000-0000-000000000040'),
  row('overdue', 'invalid_overdue')::text,
  '12. api.survey_schedule derives overdue and invalid_overdue when window_to has elapsed'
);

-- 13: api.survey_overdue_worklist surfaces overdue statutory row with recommended action (D3)
select is(
  (select recommended_action
     from api.survey_overdue_worklist
    where survey_audit_id = 'f4100000-0000-0000-0000-000000000040'),
  'flag_notification_invalid_cert',
  '13. api.survey_overdue_worklist flags overdue HSSC survey for flag notification review'
);

-- 14-15: api.survey_request_window_check classifies overdue_escalation and advance_warning (W11)
select is(
  (api.survey_request_window_check(
    'f4100000-0000-0000-0000-000000000010',
    array['f4100000-0000-0000-0000-000000000040'::uuid, 'f4100000-0000-0000-0000-000000000041'::uuid],
    current_date
  )->>'hasOverdueEscalations')::boolean,
  true,
  '14. survey_request_window_check flags overdue escalation for elapsed window'
);

select is(
  (api.survey_request_window_check(
    'f4100000-0000-0000-0000-000000000010',
    array['f4100000-0000-0000-0000-000000000041'::uuid],
    current_date
  )->'items'->0->>'classification'),
  'advance_warning',
  '15. survey_request_window_check flags advance_warning before window_from'
);

-- 16-18: Extension cap, missing statutory doc rejection, and non-HSSC harmonisation check
-- Run as int_manager with HQ scope via local JWT claims
select set_config('request.jwt.claims', json_build_object(
  'sub', (select id from iam.app_user order by created_at limit 1),
  'role', 'int_manager'
)::text, true);

select throws_ok(
  $$ select api.survey_extension_grant(
       'f4100000-0000-0000-0000-000000000040',
       (current_date + interval '4 months')::date,
       'solas_i_14_e',
       null,
       'Exceeds 3 month cap'
     ) $$,
  '22023',
  null,
  '16. survey_extension_grant rejects extension exceeding 3-month SOLAS I/14(e) cap'
);

select throws_ok(
  $$ select api.survey_extension_grant(
       'f4100000-0000-0000-0000-000000000040',
       (current_date - 10)::date,
       'solas_i_14_f',
       null,
       'Missing flag authorisation document'
     ) $$,
  '22023',
  null,
  '17. survey_extension_grant rejects statutory extension without authorisation_document_id'
);

select is(
  (api.survey_cycle_harmonise_preview('f4100000-0000-0000-0000-000000000011')->>'eligible')::boolean,
  false,
  '18. survey_cycle_harmonise_preview marks non-HSSC flag vessel as ineligible for harmonisation'
);

select * from finish();
rollback;
