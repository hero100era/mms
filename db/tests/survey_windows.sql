-- Survey window management & HSSC cycle engine pgTAP test suite
-- Covers Phases 0-3 + Verification Fixes (V1-V22):
-- - private.anniversary_in_year (leap year, month-end clamping)
-- - private.infer_cycle_kind (flag is_hssc = true vs false, per-cert audits V19)
-- - private.survey_window (annual, intermediate 18m, renewal + 15m earliest_commencement V15,
--     bottom 36m, audit_intermediate, SR-P annual window_rule V10, null last_completed V16)
-- - fleet.survey_schedule_event append-only enforcement
-- - api.survey_schedule derived status ('completed' V11) & SOLAS I/14(i) certificate_validity_status
-- - api.survey_overdue_worklist recommended actions (D3)
-- - api.survey_request_window_check advance & overdue classifications (W11)
-- - api.survey_extension_grant statutory caps, renewal-only I/14(e)/(f), IACS UR Z21 tailshaft,
--     class 3m cap + HO Compliance/MTS force majeure bypass, clean authorisation doc gate (V7, V8)
-- - api.survey_cycle_harmonise_preview / apply respecting core.flag.is_hssc (D1) and cert alignment (V4)

begin;
set search_path = extensions, public;

select plan(27);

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

-- 4-6: Flag HSSC scheme & per-certificate audit cycles (D1, V19)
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

select is(
  private.infer_cycle_kind('DOC', 'DOC-A', 'audit', true),
  'certificate',
  '6. ISM/ISPS/MLC audit certificates always map to per-certificate cycle (V19)'
);

-- Setup test ships (one HSSC flag, one non-HSSC flag), cycles, certificates, survey_audits, clean doc, event
do $$
declare
  v_hq uuid;
  v_ship uuid := 'f4100000-0000-0000-0000-000000000010';
  v_ship_non_hssc uuid := 'f4100000-0000-0000-0000-000000000011';
  v_cycle uuid := 'f4100000-0000-0000-0000-000000000020';
  v_cycle_class uuid := 'f4100000-0000-0000-0000-000000000021';
  v_cert uuid := 'f4100000-0000-0000-0000-000000000030';
  v_cert_unaligned uuid := 'f4100000-0000-0000-0000-000000000031';
  v_sa_overdue uuid := 'f4100000-0000-0000-0000-000000000040';
  v_sa_future uuid := 'f4100000-0000-0000-0000-000000000041';
  v_sa_renewal uuid := 'f4100000-0000-0000-0000-000000000042';
  v_sa_class_ann uuid := 'f4100000-0000-0000-0000-000000000043';
  v_sa_tailshaft uuid := 'f4100000-0000-0000-0000-000000000044';
  v_sa_done uuid := 'f4100000-0000-0000-0000-000000000045';
  v_ev uuid := 'f4100000-0000-0000-0000-000000000050';
  v_doc_clean uuid := 'f4100000-0000-0000-0000-000000000060';
  v_mgr uuid := 'f4100000-0000-0000-0000-000000000099';
  v_seed_actor uuid;
begin
  select id into v_hq from core.org_unit where code = 'HQ' limit 1;
  if v_hq is null then
    v_hq := 'f4100000-0000-0000-0000-000000000001';
    insert into core.org_unit (id, code, name, unit_type)
    values (v_hq, 'HQ_W', 'Window Test HQ', 'head_office')
    on conflict (id) do nothing;
  end if;

  insert into core.flag (code, name, fullname, is_hssc, amend_expiry_on_advance, is_active)
  values ('ZNH', 'NonHSSC', 'Test Non-HSSC Flag', false, false, true)
  on conflict (code) do update set is_hssc = false;

  insert into fleet.ship (id, name, imo_number, flag_code, responsible_office_unit_id, status)
  values
    (v_ship, 'MV HSSC WINDOW TEST', '9941001', 'PA', v_hq, 'in_service'),
    (v_ship_non_hssc, 'MV NON-HSSC TEST', '9941002', 'ZNH', v_hq, 'in_service');

  insert into fleet.survey_cycle (
    id, ship_id, cycle_kind, anniversary_month, anniversary_day,
    cycle_start_date, cycle_expiry_date, status
  ) values
    (v_cycle, v_ship, 'hssc', 6, 15, date '2025-06-15', date '2030-06-15', 'active'),
    (v_cycle_class, v_ship, 'class', 6, 15, date '2025-06-15', date '2030-06-15', 'active');

  insert into fleet.certificate (
    id, ship_id, status, issuing_society_code, cert_code,
    validity_type, category, internal_category, issue_date, expiry_date
  ) values
    (v_cert, v_ship, 'V', 'MMS', 'SC', 'F', 'C', 'ST', date '2025-06-15', date '2030-06-15'),
    (v_cert_unaligned, v_ship, 'V', 'MMS', 'SE', 'F', 'C', 'ST', date '2024-01-10', date '2029-01-10');

  insert into fleet.survey_audit (
    id, ship_id, certificate_id, survey_cycle_id, obligation_kind, cycle_anniversary_index,
    description, last_held_date, place_held, due_date, window_from, window_to, schedule_status, completed_for_cycle
  ) values
    (v_sa_overdue, v_ship, v_cert, v_cycle, 'annual', 1,
     'SC Annual Overdue Test', current_date - 400, 'Panama',
     current_date - 120, current_date - 210, current_date - 30, 'D', false),
    (v_sa_future, v_ship, v_cert, v_cycle, 'annual', 2,
     'SC Annual Future Test', current_date - 60, 'Panama',
     current_date + 300, current_date + 210, current_date + 390, 'B', false),
    (v_sa_renewal, v_ship, v_cert, v_cycle, 'renewal', 5,
     'SC Renewal Test', date '2025-06-15', 'Panama',
     date '2030-06-15', date '2030-03-15', date '2030-06-15', 'B', false),
    (v_sa_class_ann, v_ship, null, v_cycle_class, 'annual', 1,
     'Class Annual Test', date '2025-06-15', 'Singapore',
     date '2026-06-15', date '2026-03-15', date '2026-09-15', 'B', false),
    (v_sa_tailshaft, v_ship, null, v_cycle_class, 'tailshaft', null,
     'Tailshaft Survey Test', date '2021-06-15', 'Singapore',
     date '2026-06-15', date '2026-03-15', date '2026-06-15', 'B', false),
    (v_sa_done, v_ship, v_cert, v_cycle, 'intermediate', 3,
     'SC Intermediate Done Test', date '2027-06-15', 'Panama',
     date '2028-06-15', date '2027-03-15', date '2028-09-15', 'B', true);

  insert into core.document (id, entity_type, entity_id, doc_type, title, status)
  values (v_doc_clean, 'ship', v_ship, 'flag_authorisation', 'Force Majeure & UR Z21 Evidence', 'active');

  insert into core.document_version (
    document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256, scan_status
  ) values (
    v_doc_clean, 1, 'test/fm-evidence.pdf', 'fm-evidence.pdf', 'application/pdf', 1024, decode(repeat('aa', 32), 'hex'), 'clean'
  );

  insert into iam.app_user (id, email, display_name, kind, status, entra_tenant_id, entra_object_id)
  values (v_mgr, 'window-test-mgr@mms.test', 'Window Test Manager', 'internal', 'active',
          'f4100000-0000-0000-0000-0000000000f0', 'f4100000-0000-0000-0000-0000000000f1');

  select id into v_seed_actor from iam.app_user where id <> v_mgr order by created_at limit 1;

  insert into iam.staff_position (user_id, unit_id, job_title_code, job_family, valid, reason, set_by)
  values (v_mgr, v_hq, 'managers', 'management', tstzrange(now() - interval '1 day', null), 'test seed', v_seed_actor);

  insert into iam.role_assignment (user_id, db_role, scope_type, valid, source, granted_by, grant_reason)
  values (v_mgr, 'int_manager', 'global', tstzrange(now() - interval '1 day', null), 'manual', v_seed_actor, 'test seed');

  insert into fleet.survey_schedule_event (
    id, ship_id, survey_cycle_id, survey_audit_id, event_type, legal_basis
  ) values (
    v_ev, v_ship, v_cycle, v_sa_overdue, 'cycle_created', 'HSSC Res. A.1207(34)'
  );
end $$;

-- 7: Annual window (1st anniversary = 2026-06-15, ±3 months)
select is(
  (select row(due_date, window_from, window_to)::text
     from private.survey_window('f4100000-0000-0000-0000-000000000020', 'annual', 1::smallint)),
  row(date '2026-06-15', date '2026-03-15', date '2026-09-15')::text,
  '7. Annual 1st anniversary window is 2026-03-15 .. 2026-09-15 (due 2026-06-15)'
);

-- 8: Intermediate window (2nd anniv -3m .. 3rd anniv +3m = 18 months, fixing W4)
select is(
  (select row(due_date, window_from, window_to)::text
     from private.survey_window('f4100000-0000-0000-0000-000000000020', 'intermediate', 3::smallint)),
  row(date '2028-06-15', date '2027-03-15', date '2028-09-15')::text,
  '8. Intermediate window spans 2nd anniv -3m to 3rd anniv +3m (2027-03-15 .. 2028-09-15)'
);

-- 9: Renewal window & 15-month earliest_commencement (V15)
select is(
  (select row(due_date, window_from, window_to, earliest_commencement)::text
     from private.survey_window('f4100000-0000-0000-0000-000000000020', 'renewal', 5::smallint)),
  row(date '2030-06-15', date '2030-03-15', date '2030-06-15', date '2029-03-15')::text,
  '9. Renewal window spans expiry -3m..expiry with earliest_commencement at expiry -15m (V15)'
);

-- 10: Bottom survey 36-month maximum interval (W13)
select is(
  (select row(due_date, window_from, window_to)::text
     from private.survey_window('f4100000-0000-0000-0000-000000000020', 'bottom', null, date '2025-05-01')),
  row(date '2028-05-01', date '2028-02-01', date '2028-05-01')::text,
  '10. Bottom survey caps due_date at last_completed + 36 months when earlier than cycle expiry'
);

-- 11: Audit intermediate window (ISM/ISPS/MLC: 2nd anniv .. 3rd anniv)
select is(
  (select row(due_date, window_from, window_to)::text
     from private.survey_window('f4100000-0000-0000-0000-000000000020', 'audit_intermediate', 3::smallint)),
  row(date '2028-06-15', date '2027-06-15', date '2028-06-15')::text,
  '11. Audit intermediate window spans 2nd anniversary to 3rd anniversary'
);

-- 12: SR-P (Safety Radio Periodical) uses each_anniversary window_rule (V10)
select is(
  (select row(due_date, window_from, window_to)::text
     from private.survey_window(
       'f4100000-0000-0000-0000-000000000020',
       'periodical',
       1::smallint,
       null,
       (select id from core.survey_audit_catalog where code = 'SR-P' limit 1)
     )),
  row(date '2026-06-15', date '2026-03-15', date '2026-09-15')::text,
  '12. SR-P periodical survey uses each_anniversary ±3m window instead of 2nd/3rd anniversary (V10)'
);

-- 13: Non-cycle obligation with null last_completed returns null instead of inventing current_date (V16)
select is(
  (select due_date from private.survey_window(null, 'other', null, null, null)),
  null::date,
  '13. Non-cycle obligation with null last_completed returns null due_date (V16)'
);

-- 14: Append-only trigger on fleet.survey_schedule_event
select throws_ok(
  $$ update fleet.survey_schedule_event set legal_basis = 'tampered' where id = 'f4100000-0000-0000-0000-000000000050' $$,
  '42501',
  null,
  '14. fleet.survey_schedule_event rejects UPDATE (append-only)'
);

-- 15: api.survey_schedule derives overdue status & SOLAS I/14(i) certificate invalidity
select is(
  (select row(derived_status, certificate_validity_status)::text
     from api.survey_schedule
    where id = 'f4100000-0000-0000-0000-000000000040'),
  row('overdue', 'invalid_overdue')::text,
  '15. api.survey_schedule derives overdue and invalid_overdue when window_to has elapsed'
);

-- 16: api.survey_schedule returns derived_status = 'completed' when completed_for_cycle = true (V11)
select is(
  (select derived_status
     from api.survey_schedule
    where id = 'f4100000-0000-0000-0000-000000000045'),
  'completed',
  '16. api.survey_schedule derives completed when completed_for_cycle is true (V11)'
);

-- 17: api.survey_overdue_worklist surfaces overdue statutory row with recommended action (D3)
select is(
  (select recommended_action
     from api.survey_overdue_worklist
    where survey_audit_id = 'f4100000-0000-0000-0000-000000000040'),
  'flag_notification_invalid_cert',
  '17. api.survey_overdue_worklist flags overdue HSSC survey for flag notification review'
);

-- 18-19: api.survey_request_window_check classifies overdue_escalation and advance_warning (W11)
select is(
  (api.survey_request_window_check(
    'f4100000-0000-0000-0000-000000000010',
    array['f4100000-0000-0000-0000-000000000040'::uuid, 'f4100000-0000-0000-0000-000000000041'::uuid],
    current_date
  )->>'hasOverdueEscalations')::boolean,
  true,
  '18. survey_request_window_check flags overdue escalation for elapsed window'
);

select is(
  (api.survey_request_window_check(
    'f4100000-0000-0000-0000-000000000010',
    array['f4100000-0000-0000-0000-000000000041'::uuid],
    current_date
  )->'items'->0->>'classification'),
  'advance_warning',
  '19. survey_request_window_check flags advance_warning before window_from'
);

-- 20-27: Extension authority, renewal-only I/14(e)/(f), IACS UR Z21, force majeure bypass, harmonisation alignment
select set_config('request.jwt.claims', json_build_object(
  'sub', 'f4100000-0000-0000-0000-000000000099',
  'role', 'int_manager',
  'scope', 'global'
)::text, true);
set local role int_manager;

-- 20: SOLAS I/14(e) rejected on annual survey (V7: renewal-only)
select throws_ok(
  $$ select api.survey_extension_grant(
       'f4100000-0000-0000-0000-000000000040',
       (current_date + interval '1 month')::date,
       'solas_i_14_e',
       'f4100000-0000-0000-0000-000000000060',
       'Invalid on annual'
     ) $$,
  '22023',
  null,
  '20. survey_extension_grant rejects SOLAS I/14(e) on non-renewal (annual) survey (V7)'
);

-- 21: SOLAS I/14(e) rejected when exceeding cycle_expiry_date + 3 months (V7)
select throws_ok(
  $$ select api.survey_extension_grant(
       'f4100000-0000-0000-0000-000000000042',
       date '2030-10-15',
       'solas_i_14_e',
       'f4100000-0000-0000-0000-000000000060',
       'Exceeds 3m from cycle expiry'
     ) $$,
  '22023',
  null,
  '21. survey_extension_grant rejects SOLAS I/14(e) exceeding cycle_expiry_date + 3 months (V7)'
);

-- 22: SOLAS I/14(f) rejected without authorisation_document_id (V8)
select throws_ok(
  $$ select api.survey_extension_grant(
       'f4100000-0000-0000-0000-000000000042',
       date '2030-07-10',
       'solas_i_14_f',
       null,
       'Missing flag authorisation document'
     ) $$,
  '22023',
  null,
  '22. survey_extension_grant rejects statutory extension without authorisation_document_id (V8)'
);

-- 23: Class postponement > 3 months rejected without force majeure override (V7)
select throws_ok(
  $$ select api.survey_extension_grant(
       'f4100000-0000-0000-0000-000000000043',
       date '2027-02-15',
       'class_postponement',
       null,
       'Exceeds 3m standard cap'
     ) $$,
  '22023',
  null,
  '23. survey_extension_grant rejects class postponement > 3m without force majeure override (V7)'
);

-- 24: Class postponement > 3 months succeeds with force majeure override + clean evidence doc + reason (V7)
select is(
  (api.survey_extension_grant(
    'f4100000-0000-0000-0000-000000000043',
    date '2027-02-15',
    'class_postponement',
    'f4100000-0000-0000-0000-000000000060',
    'Port blockade force majeure approved by HO Compliance / MTS',
    true
  )->>'forceMajeureOverride')::boolean,
  true,
  '24. survey_extension_grant allows >3m class postponement with HO Compliance/MTS force majeure evidence (V7)'
);

-- 25: Tailshaft survey allows up to 12m extension under IACS UR Z21 with clean condition-monitoring evidence (V7)
select is(
  (api.survey_extension_grant(
    'f4100000-0000-0000-0000-000000000044',
    date '2027-06-15',
    'iacs_ur_z21',
    'f4100000-0000-0000-0000-000000000060',
    'Oil-lubricated shaft condition monitoring satisfactory per IACS UR Z21'
  )->>'extensionBasis'),
  'iacs_ur_z21',
  '25. survey_extension_grant supports IACS UR Z21 12-month tailshaft extension with evidence (V7)'
);

-- 26: Non-HSSC flag vessel ineligible for harmonisation (D1)
select is(
  (api.survey_cycle_harmonise_preview('f4100000-0000-0000-0000-000000000011')->>'eligible')::boolean,
  false,
  '26. survey_cycle_harmonise_preview marks non-HSSC flag vessel as ineligible for harmonisation'
);

-- 27: Harmonise apply rejects ship with unaligned statutory certificate expiry (V4)
select throws_ok(
  $$ select api.survey_cycle_harmonise_apply(
       'f4100000-0000-0000-0000-000000000010',
       date '2030-06-15',
       true,
       'Attempt harmonise with unaligned SE cert'
     ) $$,
  '22023',
  null,
  '27. survey_cycle_harmonise_apply rejects ship with unaligned statutory certificate expiry (V4)'
);

select * from finish();
rollback;
