begin;
set local search_path = extensions, public;

select plan(20);

-- P-4: FK index on fleet.ship_breakdown_event(ship_breakdown_id)
select has_index(
  'fleet',
  'ship_breakdown_event',
  'ship_breakdown_event_breakdown_ix',
  'P-4: ship_breakdown_event_breakdown_ix exists'
);

-- C-8: atomic auth.session_establish exists
select has_function(
  'auth',
  'session_establish',
  array['uuid', 'text', 'text', 'inet', 'text', 'uuid', 'jsonb'],
  'C-8: auth.session_establish exists with atomic signature'
);

-- C-3: All 11 content-editing RPCs accept p_expected_row_version
select is(
  (
    select count(*)::int
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'api'
       and p.proname in (
         'job_report_survey_line_upsert',
         'job_report_finding_line_upsert',
         'job_report_certificate_line_upsert',
         'job_checklist_section_batch_result',
         'organization_update',
         'org_unit_update',
         'ship_set_responsible_office',
         'survey_extension_grant',
         'survey_cycle_harmonise_apply',
         'staff_matrix_save',
         'checklist_template_upsert',
         'checklist_section_upsert',
         'checklist_item_upsert'
       )
       and 'p_expected_row_version' = any (p.proargnames)
  ),
  13,
  'C-3: all 13 content-editing API RPCs accept p_expected_row_version'
);

-- C-5 & D-3: Table-driven boundary tests for private.renewal_new_expiry
select is(
  (select row(new_expiry, legal_basis)::text from private.renewal_new_expiry(date '2030-03-14', date '2030-06-15', false, 'renewal', 'SC')),
  row(date '2035-03-14', 'SOLAS I/14(b)(iii)')::text,
  'C-5: renewal completed >3m before expiry re-dates from completion (SOLAS I/14(b)(iii))'
);

select is(
  (select row(new_expiry, legal_basis)::text from private.renewal_new_expiry(date '2030-03-15', date '2030-06-15', false, 'renewal', 'SC')),
  row(date '2035-06-15', 'SOLAS I/14(b)(i)')::text,
  'C-5: renewal completed exactly 3m before expiry preserves anniversary (SOLAS I/14(b)(i))'
);

select is(
  (select row(new_expiry, legal_basis)::text from private.renewal_new_expiry(date '2030-06-15', date '2030-06-15', false, 'renewal', 'SC')),
  row(date '2035-06-15', 'SOLAS I/14(b)(i)')::text,
  'C-5: renewal completed on expiry day preserves anniversary (SOLAS I/14(b)(i))'
);

select is(
  (select row(new_expiry, legal_basis)::text from private.renewal_new_expiry(date '2030-06-16', date '2030-06-15', false, 'renewal', 'SC')),
  row(date '2035-06-15', 'SOLAS I/14(b)(ii)')::text,
  'C-5: renewal completed expiry + 1d without dispensation preserves cycle expiry (SOLAS I/14(b)(ii))'
);

select is(
  (select row(new_expiry, legal_basis)::text from private.renewal_new_expiry(date '2030-06-16', date '2030-06-15', true, 'renewal', 'SC')),
  row(date '2035-06-16', 'SOLAS I/14(g)')::text,
  'C-5: renewal completed expiry + 1d with dispensation re-dates from completion (SOLAS I/14(g))'
);

select is(
  (select legal_basis from private.renewal_new_expiry(date '2030-05-01', date '2030-06-15', false, 'audit_renewal', 'SMC')),
  'ISM Code Part B 13.10',
  'D-3: ISM SMC audit_renewal cites ISM Code Part B 13.10'
);

select is(
  (select legal_basis from private.renewal_new_expiry(date '2030-05-01', date '2030-06-15', false, 'audit_renewal', 'ISSC')),
  'ISPS Code Part A/19.3.2.1',
  'D-3: ISPS ISSC audit_renewal cites ISPS Code Part A/19.3.2.1'
);

select is(
  (select legal_basis from private.renewal_new_expiry(date '2030-05-01', date '2030-06-15', false, 'audit_renewal', 'MLC')),
  'MLC, 2006 Standard A5.1.3(3)(a)',
  'D-3: MLC audit_renewal cites MLC, 2006 Standard A5.1.3(3)(a)'
);

-- D-1 & D-2: Survey window rules
-- Setup minimal synthetic ship + cycle for window tests
insert into core.flag (code, name, fullname, is_hssc) values ('ZZ', 'Test Flag', 'Republic of Test Flag', true) on conflict do nothing;
insert into fleet.ship (id, imo_number, name, flag_code)
values ('e1000000-0000-0000-0000-000000000001', '9999997', 'MV WINDOW TEST', 'ZZ')
on conflict do nothing;
insert into fleet.survey_cycle (id, ship_id, cycle_kind, cycle_start_date, cycle_expiry_date, anniversary_month, anniversary_day)
values ('e1000000-0000-0000-0000-000000000002', 'e1000000-0000-0000-0000-000000000001', 'hssc', date '2025-06-15', date '2030-06-15', 6, 15)
on conflict do nothing;

-- D-2: audit_renewal has earliest_commencement = window_from (not 4th anniv - 3m)
select is(
  (select row(window_from, earliest_commencement)::text
     from private.survey_window('e1000000-0000-0000-0000-000000000002', 'audit_renewal', 5::smallint)),
  row(date '2030-03-15', date '2030-03-15')::text,
  'D-2: audit_renewal earliest_commencement equals window_from (not 4th anniv - 3m)'
);

-- D-1: bottom_36m with no prior bottom starts at cycle_start_date
select is(
  (select row(window_from, window_to)::text
     from private.survey_window('e1000000-0000-0000-0000-000000000002', 'bottom', null, null)),
  row(date '2025-06-15', date '2028-06-15')::text,
  'D-1: bottom_36m without prior bottom spans cycle_start_date through 3rd anniversary'
);

-- S-1: int_sysadmin is no longer granted execute on api.staff_matrix_save
select is(
  has_function_privilege('int_sysadmin', 'api.staff_matrix_save(uuid, jsonb, text, text, text, integer)', 'execute'),
  false,
  'S-1: int_sysadmin cannot execute api.staff_matrix_save'
);

-- S-1: api.staff_matrix_save rejects direct compliance_override and grandfathered
set local role int_hr;
select set_config('request.jwt.claims', json_build_object('sub', 'a0000000-0000-0000-0000-000000000005', 'role', 'int_hr')::text, true);
select throws_ok(
  $$select api.staff_matrix_save('a0000000-0000-0000-0000-000000000001', '[]'::jsonb, 'Emergency override', 'compliance_override')$$,
  '42501',
  'privileged_change_required: compliance_override requires four-eyes privileged change approval',
  'S-1: direct compliance_override in staff_matrix_save is rejected'
);

select throws_ok(
  $$select api.staff_matrix_save('a0000000-0000-0000-0000-000000000001', '[]'::jsonb, 'Legacy grandfather', 'grandfathered')$$,
  '42501',
  'privileged_change_required: grandfathered requires four-eyes privileged change approval',
  'S-1: direct grandfathered in staff_matrix_save is rejected'
);

-- C-2: practical_training_log_record rejects NULL competency_rating
select throws_ok(
  $$select api.practical_training_log_record(
      'e1000000-0000-0000-0000-000000000099',
      'scope.solas_statutory',
      'a0000000-0000-0000-0000-000000000001',
      'a0000000-0000-0000-0000-000000000002',
      current_date,
      'assisted',
      null
    )$$,
  '22023',
  'competency_rating_required: must be satisfactory, needs_improvement, or unsatisfactory',
  'C-2: practical_training_log_record rejects NULL competency_rating'
);

-- S-2: int_hr and int_training cannot execute api.practical_training_log_sign_off
reset role;
select is(
  has_function_privilege('int_hr', 'api.practical_training_log_sign_off(uuid, text, text)', 'execute'),
  false,
  'S-2: int_hr cannot execute api.practical_training_log_sign_off'
);

select is(
  has_function_privilege('int_training', 'api.practical_training_log_sign_off(uuid, text, text)', 'execute'),
  false,
  'S-2: int_training cannot execute api.practical_training_log_sign_off'
);

-- S-4: iam.capability table exists and has RLS enabled
select ok(
  (select relrowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'iam' and c.relname = 'capability'),
  'S-4: iam.capability has RLS enabled'
);

select * from finish();
rollback;
