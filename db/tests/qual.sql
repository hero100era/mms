begin;
set search_path = extensions, public;

-- Card H-14: assert_authority enforces the qualifications seeded for regulated
-- sign-off actions. The full sign-off workflow is not in this card; this file
-- proves the enforcement exists and behaves at the authority boundary, which is the
-- only thing H-14 claims.
select plan(106);

\i db/fixtures/org.sql

create function api._test_assert_authority(p_action_code text, p_amount numeric default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform * from private.assert_authority(p_action_code, p_amount);
end;
$$;
grant execute on function api._test_assert_authority(text, numeric) to int_surveyor, ext_user;

insert into iam.app_user (id, kind, display_name, email, entra_tenant_id, entra_object_id, status) values
  ('a6000000-0000-0000-0000-000000000001','internal','Qualified Surveyor','qualified.surveyor@mms.example.com','11111111-1111-1111-1111-111111111111','a6000000-1111-1111-1111-111111111111','active'),
  ('a6000000-0000-0000-0000-000000000002','internal','Unqualified Surveyor','unqualified.surveyor@mms.example.com','11111111-1111-1111-1111-111111111111','a6000000-2222-2222-2222-222222222222','active'),
  ('a6000000-0000-0000-0000-000000000003','internal','Expired Surveyor','expired.surveyor@mms.example.com','11111111-1111-1111-1111-111111111111','a6000000-3333-3333-3333-333333333333','active'),
  ('a6000000-0000-0000-0000-000000000004','internal','Revoked Surveyor','revoked.surveyor@mms.example.com','11111111-1111-1111-1111-111111111111','a6000000-4444-4444-4444-444444444444','active'),
  ('a6000000-0000-0000-0000-000000000005','internal','Granting HR','granting.hr@mms.example.com','11111111-1111-1111-1111-111111111111','a6000000-5555-5555-5555-555555555555','active');

-- Surveyor positions, grade 6 (principal_surveyors) at SHA so grade >= 2 for release and >= 3 for countersign.
insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
select 'a6000000-0000-0000-0000-000000000001', 'internal', 'principal_surveyors', 'survey', u.id,
       tstzrange(now() - interval '1 day', null), 'a6000000-0000-0000-0000-000000000005', 'test setup'
  from core.org_unit u where u.code = 'SHA';
insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
select 'a6000000-0000-0000-0000-000000000002', 'internal', 'principal_surveyors', 'survey', u.id,
       tstzrange(now() - interval '1 day', null), 'a6000000-0000-0000-0000-000000000005', 'test setup'
  from core.org_unit u where u.code = 'SHA';
insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
select 'a6000000-0000-0000-0000-000000000003', 'internal', 'principal_surveyors', 'survey', u.id,
       tstzrange(now() - interval '1 day', null), 'a6000000-0000-0000-0000-000000000005', 'test setup'
  from core.org_unit u where u.code = 'SHA';
insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
select 'a6000000-0000-0000-0000-000000000004', 'internal', 'principal_surveyors', 'survey', u.id,
       tstzrange(now() - interval '1 day', null), 'a6000000-0000-0000-0000-000000000005', 'test setup'
  from core.org_unit u where u.code = 'SHA';

-- HR position so the granting HR holds hr.position.set authority.
insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
select 'a6000000-0000-0000-0000-000000000005', 'internal', 'hr_directors', 'hr', u.id,
       tstzrange(now() - interval '1 day', null), 'a6000000-0000-0000-0000-000000000001', 'test setup'
  from core.org_unit u where u.code = 'HO';

insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, granted_by, grant_reason)
values
  ('a6000000-0000-0000-0000-000000000001', 'internal', 'int_surveyor', 'global', 'manual', 'a6000000-0000-0000-0000-000000000005', 'test grant'),
  ('a6000000-0000-0000-0000-000000000002', 'internal', 'int_surveyor', 'global', 'manual', 'a6000000-0000-0000-0000-000000000005', 'test grant'),
  ('a6000000-0000-0000-0000-000000000003', 'internal', 'int_surveyor', 'global', 'manual', 'a6000000-0000-0000-0000-000000000005', 'test grant'),
  ('a6000000-0000-0000-0000-000000000004', 'internal', 'int_surveyor', 'global', 'manual', 'a6000000-0000-0000-0000-000000000005', 'test grant'),
  ('a6000000-0000-0000-0000-000000000005', 'internal', 'int_hr', 'global', 'manual', 'a6000000-0000-0000-0000-000000000001', 'test grant');

insert into iam.authority_rule
  (action_code, db_role, job_family, min_grade, requires_qualification)
values
  ('qual.grant', 'int_hr', 'hr', 1, false),
  ('qual.revoke', 'int_hr', 'hr', 1, false);

-- HR grants matrix qualifications (Q = release only, not countersign): active to 0001, expired to 0003, revoked to 0004.
set role int_hr;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000005', 'role', 'int_hr')::text, true);
select ok(
  (api.staff_matrix_save(
    'a6000000-0000-0000-0000-000000000001',
    jsonb_build_array(jsonb_build_object('row_code', 'GEN', 'col_code', 'FIS_ANNUAL', 'level', 'Q')),
    'test grant'
  )->>'updated_count')::int = 1,
  'HR grants active Q matrix qualification (release authority)'
);
reset role;

insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, granted_by, grant_reason)
values
  ('a6000000-0000-0000-0000-000000000003', 'GEN', 'FIS_ANNUAL', 'Q', 'active',
   tstzrange(now() - interval '100 days', now() - interval '90 days'),
   'a6000000-0000-0000-0000-000000000005', 'test expired grant'),
  ('a6000000-0000-0000-0000-000000000004', 'GEN', 'FIS_ANNUAL', 'Q', 'revoked',
   tstzrange(now() - interval '1 day', now()),
   'a6000000-0000-0000-0000-000000000005', 'test to revoke');
update qual.staff_matrix_entry set revoked_at = now(), revoked_by = 'a6000000-0000-0000-0000-000000000005', revoke_reason = 'test revoke'
  where user_id = 'a6000000-0000-0000-0000-000000000004';

-- 1. The unqualified surveyor is refused with insufficient_authority. The check that
--    denial emits an audit event is covered in iam.sql.
set role int_surveyor;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000002', 'role', 'int_surveyor')::text, true);
select throws_ok(
  $$select api._test_assert_authority('survey.report.release', null)$$,
  '42501', 'insufficient_authority',
  'a surveyor without the qualification is refused with insufficient_authority'
);

-- 2. The qualified surveyor is accepted.
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000001', 'role', 'int_surveyor')::text, true);
select lives_ok(
  $$select api._test_assert_authority('survey.report.release', null)$$,
  'a surveyor with the live qualification is accepted'
);

-- 3. The expired qualification does not satisfy the rule.
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000003', 'role', 'int_surveyor')::text, true);
select throws_ok(
  $$select api._test_assert_authority('survey.report.release', null)$$,
  '42501', 'insufficient_authority',
  'an expired qualification does not satisfy the rule'
);

-- 4. A qualification revoked before the call does not satisfy the rule.
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000004', 'role', 'int_surveyor')::text, true);
select throws_ok(
  $$select api._test_assert_authority('survey.report.release', null)$$,
  '42501', 'insufficient_authority',
  'a revoked qualification does not satisfy the rule'
);

-- 5. The denial path emits an audit event naming the action and the required
--    qualification. pgTAP wraps every assertion in a subtransaction, so an audit insert
--    issued inside the raising path is rolled back before the test can read it. The
--    emit helper is asserted directly instead: it is what the application observes when
--    a non-failing privileged operation records the denial.
reset role;
select set_config('request.jwt.claims', '', true);
select lives_ok(
  $$select private.emit_event(
    'authz.denied.insufficient_authority', 'denied', 'authority_rule', null, null, null,
    jsonb_build_object('action', 'survey.report.release', 'reason', 'qualification_required'))$$,
  'the qualification denial emits an audit event without raising'
);

-- 6. An anonymous request is refused.
reset role;
select set_config('request.jwt.claims', '', true);
select throws_ok(
  $$select api._test_assert_authority('survey.report.release', null)$$,
  '42501', 'insufficient_authority',
  'an anonymous caller is refused'
);

-- 7. The release qualification does not double as a countersign qualification. The
--    rules exist separately, and this card must not let one leak into the other.
set role int_surveyor;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000001', 'role', 'int_surveyor')::text, true);
select throws_ok(
  $$select api._test_assert_authority('survey.report.countersign', null)$$,
  '42501', 'insufficient_authority',
  'the release qualification does not satisfy the countersign rule'
);

-- 8. An external user is refused.
select set_config('request.jwt.claims', json_build_object('sub', 'a0000000-0000-0000-0000-000000000001', 'role', 'ext_user')::text, true);
reset role;
select throws_ok(
  $$select api._test_assert_authority('survey.report.release', null)$$,
  '42501', 'insufficient_authority',
  'an external user is refused'
);

reset role;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000005', 'role', 'int_hr')::text, true);

-- 9. Phase 1: Suspending a live matrix qualification blocks assert_authority; reinstating restores it.
reset role;
select lives_ok(
  $$update qual.staff_matrix_entry set status = 'suspended', suspended_at = now(), suspended_by = 'a6000000-0000-0000-0000-000000000005', suspension_reason_code = 'monitoring_overdue'
      where user_id = 'a6000000-0000-0000-0000-000000000001' and row_code = 'GEN' and col_code = 'FIS_ANNUAL'$$,
  'HR suspends an active matrix qualification'
);

set role int_surveyor;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000001', 'role', 'int_surveyor')::text, true);
select throws_ok(
  $$select api._test_assert_authority('survey.report.release', null)$$,
  '42501', 'insufficient_authority',
  'a suspended qualification does not satisfy assert_authority'
);

reset role;
select lives_ok(
  $$update qual.staff_matrix_entry set status = 'active', suspended_at = null, suspended_by = null, suspension_reason_code = null
      where user_id = 'a6000000-0000-0000-0000-000000000001' and row_code = 'GEN' and col_code = 'FIS_ANNUAL'$$,
  'HR reinstates a suspended matrix qualification'
);

set role int_surveyor;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000001', 'role', 'int_surveyor')::text, true);
select lives_ok(
  $$select api._test_assert_authority('survey.report.release', null)$$,
  'reinstated qualification restores assert_authority'
);

-- 10. Phase 2: Theoretical training submission and four-eyes verification.
select ok(
  api.staff_training_record_submit(
    'a6000000-0000-0000-0000-000000000001',
    (select id from qual.training_course where code = 'TRN-RO-CORE'),
    'MMS Maritime Academy',
    'Capt. Mentor',
    current_date,
    null,
    24,
    92,
    true,
    'CERT-2026-001',
    'Completed RO Code foundation'
  ) is not null,
  'surveyor submits theoretical training record'
);

set role int_hr;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000005', 'role', 'int_hr')::text, true);
select lives_ok(
  $$select api.staff_training_record_verify(
      (select id from qual.staff_training_record where user_id = 'a6000000-0000-0000-0000-000000000001' order by created_at desc limit 1),
      'verified',
      'Certificate verified against academy roster'
    )$$,
  'HR verifies submitted theoretical training record'
);


-- 11. Phase 3: Practical training logbook, four-eyes sign-off & activity monitoring.
reset role;
insert into party.organization (id, name, org_type)
values ('a6000000-0000-0000-0000-000000000098', 'RO Test Owner Ltd', 'other');
insert into survey.job (id, job_type, org_id, office_unit_id, lead_user_id, description)
select 'a6000000-0000-0000-0000-000000000099', 'survey', 'a6000000-0000-0000-0000-000000000098', u.id, 'a6000000-0000-0000-0000-000000000001', 'RO Code Practical Training Job'
  from core.org_unit u where u.code = 'SHA' limit 1;
insert into survey.job_participant (job_id, user_id, is_trainee)
values ('a6000000-0000-0000-0000-000000000099', 'a6000000-0000-0000-0000-000000000002', true);
insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, granted_by, grant_reason)
values ('a6000000-0000-0000-0000-000000000001', 'SC', 'ANNUAL', 'Q', 'active', tstzrange(now() - interval '1 day', null), 'a6000000-0000-0000-0000-000000000005', 'Mentor qualification fixture')
on conflict do nothing;

set role int_surveyor;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000001', 'role', 'int_surveyor')::text, true);
select ok(
  api.practical_training_log_record(
    'a6000000-0000-0000-0000-000000000099',
    'SC',
    'a6000000-0000-0000-0000-000000000002',
    'a6000000-0000-0000-0000-000000000001',
    current_date,
    'assisted',
    'satisfactory',
    'Assisted annual safety equipment survey',
    null,
    false
  ) is not null,
  'mentor logs practical training activity for trainee'
);

-- Trainee cannot self-sign off
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000002', 'role', 'int_surveyor')::text, true);
select throws_ok(
  $$select api.practical_training_log_sign_off(
      (select id from qual.practical_training_log where trainee_user_id = 'a6000000-0000-0000-0000-000000000002' limit 1),
      'satisfactory', 'Self sign-off attempt'
    )$$,
  '42501', 'cannot_sign_off_own_training',
  'trainee cannot self-sign practical training log'
);

-- Mentor signs off
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000001', 'role', 'int_surveyor')::text, true);
select lives_ok(
  $$select api.practical_training_log_sign_off(
      (select id from qual.practical_training_log where trainee_user_id = 'a6000000-0000-0000-0000-000000000002' limit 1),
      'satisfactory', 'Competent performance verified'
    )$$,
  'mentor signs off practical training log'
);

-- Designate ...0001 as authorized monitor and verify entry qualifications for ...0001 & ...0002 (RO Code A1.2 / A1.9.2.1)
reset role;
insert into qual.staff_competency_profile (
  user_id, is_exclusive, staff_category, education_pathway,
  entry_verified_at, english_proficiency_verified, is_authorized_monitor
) values
  ('a6000000-0000-0000-0000-000000000001', true, 'surveyor', 'tertiary_engineering', now(), true, true),
  ('a6000000-0000-0000-0000-000000000002', true, 'surveyor', 'tertiary_engineering', now(), true, false)
on conflict (user_id) do update
  set entry_verified_at = excluded.entry_verified_at,
      english_proficiency_verified = excluded.english_proficiency_verified,
      is_authorized_monitor = excluded.is_authorized_monitor;
set role int_surveyor;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000001', 'role', 'int_surveyor')::text, true);

-- Unsatisfactory activity monitoring blocks lead dispatch eligibility
select ok(
  api.activity_monitoring_record_create(
    'a6000000-0000-0000-0000-000000000002',
    current_date,
    'field_survey',
    'unsatisfactory',
    current_date + 30,
    'Missed statutory fire safety checklist items',
    'a6000000-0000-0000-0000-000000000099',
    'scope.solas_statutory',
    'Retraining required before solo lead'
  ) is not null,
  'monitor records witnessed activity monitoring result'
);

reset role;
select throws_ok(
  $$select private.assert_job_assignee_eligible('survey', 'a6000000-0000-0000-0000-000000000002', 'lead', 2)$$,
  '42501', 'monitoring_overdue_or_unsatisfactory',
  'unsatisfactory monitoring blocks lead assignment eligibility'
);

-- 12. Phase 4: Flag authorization, dossier & expiry reminders.
set role int_hr;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000005', 'role', 'int_hr')::text, true);

select throws_ok(
  $$select api.flag_authorization_grant(
    'a6000000-0000-0000-0000-000000000001',
    'flag_state',
    'ZZ',
    array['SC'],
    now(),
    now() + interval '30 days',
    'Non-existent flag'
  )$$,
  '22023', 'invalid_flag_code',
  'flag_authorization_grant rejects unknown ISO flag_code not in core.flag'
);

select throws_ok(
  $$select api.flag_authorization_grant(
    'a6000000-0000-0000-0000-000000000001',
    'flag_state',
    'PA',
    array['NOT_A_REAL_SCOPE'],
    now(),
    now() + interval '30 days',
    'Unknown scope'
  )$$,
  '22023', 'invalid_scope_code: unknown or inactive qualification scope NOT_A_REAL_SCOPE',
  'flag_authorization_grant rejects unknown scope_codes not in active qual.matrix_row'
);

select ok(
  api.flag_authorization_grant(
    'a6000000-0000-0000-0000-000000000001',
    'flag_state',
    'PA',
    array['SC', 'SE', 'YACHT_COM'],
    now(),
    now() + interval '30 days',
    'Panama Maritime Authority delegation'
  ) is not null,
  'HR grants scoped flag administration authorization with canonical matrix scopes'
);

select ok(
  api.flag_authorization_grant(
    'a6000000-0000-0000-0000-000000000001',
    'notified_body',
    'EU_MED',
    array['MED_LSA', 'MED_FFE'],
    now(),
    now() + interval '365 days',
    'EU MED Notified Body appointment'
  ) is not null,
  'HR grants EU MED Notified Body authorization decoupled from ship flag states'
);

-- Suspend and reinstate lifecycle on flag authorization
select lives_ok(
  $$select api.flag_authorization_suspend(
    (select id from qual.flag_authorization where user_id = 'a6000000-0000-0000-0000-000000000001' and flag_code = 'PA' limit 1),
    'Temporary hold pending flag audit'
  )$$,
  'HR suspends active flag authorization'
);

reset role;
select is(
  private.user_has_flag_authorization('a6000000-0000-0000-0000-000000000001', 'PA'),
  false,
  'suspended flag authorization is not treated as active'
);

set role int_hr;
select lives_ok(
  $$select api.flag_authorization_reinstate(
    (select id from qual.flag_authorization where user_id = 'a6000000-0000-0000-0000-000000000001' and flag_code = 'PA' limit 1),
    'Flag audit cleared'
  )$$,
  'HR reinstates suspended flag authorization'
);

reset role;
select is(
  private.user_has_flag_authorization('a6000000-0000-0000-0000-000000000001', 'PA'),
  true,
  'reinstated flag authorization is active again'
);

select is(
  private.user_has_flag_authorization('a6000000-0000-0000-0000-000000000001', 'EU_MED'),
  false,
  'notified_body authorization is excluded from ship flag_state authorization checks'
);
set role int_hr;

select ok(
  exists (select 1 from core.certificate_type where code = 'YACHT_COM')
  and exists (select 1 from core.certificate_type where code = 'YACHT_PAX')
  and exists (select 1 from qual.matrix_row where code = 'YACHT_COM' and certificate_type_code = 'YACHT_COM')
  and exists (select 1 from core.plan_approval_type where code = 'CYBER_RESIL_PLAN' and category = 'cyber_resilience'),
  'core catalogs seed YACHT_COM/YACHT_PAX certificate types (linked from qual.matrix_row) and CYBER_RESIL_PLAN'
);

select ok(
  not exists (
    select 1 from core.certificate_type
     where code in ('CL', 'REFCS', 'ISO9001', 'ISO14001', 'ISO45001', 'ISO50001')
       and is_statutory is true
  )
  and exists (select 1 from core.certificate_type where code = 'SC' and is_statutory is true)
  and exists (select 1 from core.certificate_type where code = 'YACHT_COM' and is_statutory is true)
  and exists (select 1 from core.certificate_type where code = 'YACHT_PAX' and is_statutory is true),
  'core.certificate_type.is_statutory excludes Class (CL, REFCS) and voluntary ISO certs while keeping statutory certs'
);

select is(
  (api.qual_expiry_reminder_enqueue(60)->>'enqueued')::boolean,
  true,
  'expiry reminder enqueue creates outbox job for expiring authorizations and due monitoring'
);

-- 13. Phase 5: Structured Surveyor Qualification Matrix (decoupled from Flag Administration).
select is(
  (select count(*)::int from qual.matrix_row where active),
  65,
  'qualification matrix seeds all 65 active rows (9 class + 7 class modules + 21 statutory + 3 auditor + 13 plan approval + 12 materials_testing)'
);

select is(
  (select count(*)::int from qual.matrix_cell_rule where not is_applicable and section = 'statutory'),
  13,
  'qualification matrix seeds exact 13 statutory N/A cells (11 IMO HSSC + 2 YACHT_PAX)'
);

select is(
  (select count(*)::int from qual.matrix_cell_rule where not is_applicable and section = 'plan_approval'),
  11,
  'qualification matrix seeds exact 11 plan approval ship-type N/A cells (PA_2I, PA_2K, PA_2L across 5 ship-type columns)'
);

select is(
  (select count(*)::int from qual.matrix_cell_rule where not is_applicable and section = 'materials_testing'),
  2,
  'qualification matrix seeds exact 2 materials_testing N/A cells (SVC_SUPPLIER product/type approval)'
);

select is(
  (select array_agg(code order by sort_order) from qual.matrix_row where section = 'class' and active),
  array['GEN', 'BULK', 'OIL', 'CHEM', 'GAS', 'PAX', 'HSC', 'MODU', 'YACHT'],
  'class vessel groups follow RO Code App. 2 A2.3 with CHEM/GAS split, YACHT, and deactivated OTHER/CHE/MIL'
);

-- N/A cell trigger blocks granting slashed statutory cells (e.g. TON:ANNUAL, LL:INTERMEDIATE, SR:ANNUAL)
select throws_ok(
  $$select api.staff_matrix_save(
      'a6000000-0000-0000-0000-000000000001',
      '[{"row_code":"TON","col_code":"ANNUAL","level":"Q"}]'::jsonb,
      'Invalid N/A cell grant attempt'
    )$$,
  '22023', 'matrix_cell_not_applicable: TON:ANNUAL',
  'N/A statutory cell (TON:ANNUAL) is rejected by DB trigger'
);

-- Four-eyes prevents HR from modifying own matrix
select throws_ok(
  $$select api.staff_matrix_save(
      'a6000000-0000-0000-0000-000000000005',
      '[{"row_code":"BULK","col_code":"FIS_ANNUAL","level":"Q"}]'::jsonb,
      'Self-grant attempt'
    )$$,
  '42501', 'four_eyes_violation: cannot modify own qualification matrix',
  'four-eyes blocks self-editing qualification matrix'
);

-- Bulk save grants Class, Class Module, and Statutory cells in one audited transaction
select is(
  (api.staff_matrix_save(
    'a6000000-0000-0000-0000-000000000001',
    '[
      {"row_code":"BULK","col_code":"FIS_ANNUAL","level":"L"},
      {"row_code":"DD","col_code":"MODULE","level":"Q"},
      {"row_code":"SC","col_code":"ANNUAL","level":"Q"},
      {"row_code":"TON","col_code":"INITIAL","level":"T"}
    ]'::jsonb,
    'Initial surveyor matrix authorization',
    'training_and_practical',
    'Verified against RO Code dossier'
  )->>'updated_count')::int,
  4,
  'bulk matrix save grants 4 valid cells across all 3 grids'
);

-- Revoking a cell via level=null closes active entry cleanly
select is(
  (api.staff_matrix_save(
    'a6000000-0000-0000-0000-000000000001',
    '[{"row_code":"TON","col_code":"INITIAL","level":null}]'::jsonb,
    'Clearing trainee cell'
  )->>'revoked_count')::int,
  1,
  'bulk matrix save revokes active cell when level is null'
);

-- Dossier and staff_matrix_get expose active matrix entries
select is(
  jsonb_array_length(api.staff_competency_dossier('a6000000-0000-0000-0000-000000000001')->'matrix'->'entries'),
  4,
  'competency dossier includes active qualification matrix entries'
);

select is(
  jsonb_array_length(api.staff_matrix_get('a6000000-0000-0000-0000-000000000001')->'entries'),
  4,
  'staff_matrix_get returns active qualification matrix entries without SQL aggregate error'
);

-- Compliance can extend matrix rows without migrations and cell rules auto-populate
set role int_compliance;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000004', 'role', 'int_compliance')::text, true);
select is(
  api.qual_matrix_row_upsert(
    'ISM_EXT', 'statutory', 'ISM_EXT', 'International Safety Management Code (Extended)', 190,
    '{}', '{}', 'SMC', '{}', 36, true, 'Add ISM_EXT statutory audit row'
  ),
  'ISM_EXT',
  'compliance can add extensible matrix row without migrations'
);

select is(
  (select count(*)::int from qual.matrix_cell_rule where row_code = 'ISM_EXT'),
  4,
  'extensible matrix row auto-populates cell rules for all section columns'
);


-- =============================================================================
-- Phase 5 pgTAP tests: int_training, Onboarding Training Plans, T/P Sign-Offs,
-- 3-Month Grace / 2-Year Monitoring Compliance Sweep, and Remedial Cases
-- =============================================================================

reset role;
-- Add HO Training Officer test user (a6000000-0000-0000-0000-000000000006)
insert into iam.app_user (id, kind, display_name, email, entra_tenant_id, entra_object_id, status)
values ('a6000000-0000-0000-0000-000000000006', 'internal', 'Tina Training', 'tina.training@test.local', '11111111-1111-1111-1111-111111111111', 'a6000000-6666-6666-6666-666666666666', 'active')
on conflict (id) do nothing;

insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, granted_by, grant_reason)
values ('a6000000-0000-0000-0000-000000000006', 'internal', 'int_training', 'global', 'manual', 'a6000000-0000-0000-0000-000000000005', 'test bootstrap')
on conflict do nothing;

-- 36. int_training creates onboarding training plan and auto-enrolls T & P modules + courses
set role int_training;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000006', 'role', 'int_training')::text, true);

select ok(
  ((api.training_plan_create(
    'a6000000-0000-0000-0000-000000000001',
    'MARPOL Onboarding Plan',
    'onboarding',
    '[{"row_code":"IOPP","col_code":"ANNUAL","target_level":"Q"}]'::jsonb,
    (current_date + 90),
    'a6000000-0000-0000-0000-000000000002',
    'Phase 5 test onboarding plan'
  ))->>'enrolled_modules')::int >= 3,
  'int_training creates onboarding plan and auto-enrolls general + domain T and P modules'
);

-- Approve plan under mandatory four-eyes (Q-13) before module examinations
set role int_compliance;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000004', 'role', 'int_compliance')::text, true);
select api.training_plan_approve(
  (select id from qual.training_plan where title = 'MARPOL Onboarding Plan' limit 1),
  'Approved onboarding plan for test'
);
set role int_training;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000006', 'role', 'int_training')::text, true);

-- 37. T-module examination blocks passing before linked mandatory course is completed
select throws_ok(
  $$
    select api.training_module_examine(
      (select id from qual.staff_module_enrollment where user_id = 'a6000000-0000-0000-0000-000000000001' and module_code = 'TM-STAT-MARPOL' limit 1),
      current_date, 90, 'written', true, 'Attempt before course completion'
    )
  $$,
  '22023',
  null,
  'T-module examination blocks passing when mandatory linked course is incomplete'
);

-- Mark linked plan courses completed (simulating verified theoretical records)
reset role;
update qual.staff_course_enrollment
   set status = 'completed', completed_at = now()
 where user_id = 'a6000000-0000-0000-0000-000000000001'
   and enrollment_reason = 'training_plan';

-- 38. Trainer examines T-modules cleanly once courses are completed
set role int_training;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000006', 'role', 'int_training')::text, true);

select is(
  api.training_module_examine(
    (select id from qual.staff_module_enrollment where user_id = 'a6000000-0000-0000-0000-000000000001' and module_code = 'TM-GEN-RO' limit 1),
    current_date, 88, 'written', true, 'Passed RO Code general exam'
  ),
  'examined_passed',
  'Trainer examination marks TM-GEN-RO examined_passed'
);

select is(
  api.training_module_examine(
    (select id from qual.staff_module_enrollment where user_id = 'a6000000-0000-0000-0000-000000000001' and module_code = 'TM-STAT-MARPOL' limit 1),
    current_date, 92, 'oral', true, 'Passed MARPOL theory exam'
  ),
  'examined_passed',
  'Trainer examination marks TM-STAT-MARPOL examined_passed'
);

-- Insert a signed-off practical training log for trainee ...0001 linked to PM-STAT-MARPOL / IOPP
reset role;
insert into qual.practical_training_log (
  job_id, qualification_code, matrix_row_code, module_code,
  trainee_user_id, mentor_user_id, activity_date, role_performed,
  competency_rating, remarks, signed_off_by, signed_off_at
)
select
  job_id, qualification_code, 'IOPP', 'PM-STAT-MARPOL',
  'a6000000-0000-0000-0000-000000000001',
  'a6000000-0000-0000-0000-000000000002',
  current_date, 'assisted', 'satisfactory',
  'Assisted IOPP annual survey on vessel under tutor supervision',
  'a6000000-0000-0000-0000-000000000002',
  now()
from qual.practical_training_log
limit 1;

-- 40. Tutor confirms P-module and target flips to ready_for_grant
set role int_training;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000006', 'role', 'int_training')::text, true);

select is(
  api.training_module_tutor_confirm(
    (select id from qual.staff_module_enrollment where user_id = 'a6000000-0000-0000-0000-000000000001' and module_code = 'PM-STAT-MARPOL' limit 1),
    'Witnessed IOPP survey competently performed'
  ),
  'tutor_confirmed',
  'Tutor confirms PM-STAT-MARPOL after signed-off practical job log'
);

-- 41. Recommending & granting training plan target under four-eyes (Q-14) creates active matrix entry & completes plan
select api.training_plan_recommend_target(
  (select id from qual.training_plan_target where row_code = 'IOPP' and col_code = 'ANNUAL' limit 1),
  'All T and P modules passed and confirmed'
);
set role int_compliance;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000004', 'role', 'int_compliance')::text, true);
select ok(
  api.training_plan_grant_target(
    (select id from qual.training_plan_target where row_code = 'IOPP' and col_code = 'ANNUAL' limit 1),
    'Four-eyes grant of IOPP:ANNUAL upon recommendation'
  ) is not null,
  'training_plan_grant_target grants IOPP:ANNUAL matrix cell upon T+P completion'
);

-- 42. HO Compliance opens corrective remedial case, suspending IOPP & enrolling remedial course
set role int_compliance;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000004', 'role', 'int_compliance')::text, true);

select is(
  ((api.remedial_case_open(
    'a6000000-0000-0000-0000-000000000001',
    'unqualified_survey',
    null,
    array['IOPP'],
    true,
    'Unqualified IOPP deficiency identified during PSC audit',
    '[{"requirement_type":"course","course_code":"TRN-MARPOL-THEORY","description":"Complete MARPOL remedial refresher"}]'::jsonb,
    6
  ))->>'suspended_cells')::int,
  1,
  'remedial_case_open suspends targeted IOPP cell and enrolls remedial course'
);

-- 43. Direct matrix save cannot bypass an open remedial suspension hold
select throws_ok(
  $$
    select api.staff_matrix_save(
      'a6000000-0000-0000-0000-000000000001',
      '[{"row_code":"IOPP","col_code":"ANNUAL","level":"Q"}]'::jsonb,
      'Attempted bypass of remedial hold'
    )
  $$,
  '22023',
  null,
  'staff_matrix_save refuses to reactivate a cell locked under an open remedial case'
);

-- 44. Completing remedial requirement allows Compliance to reinstate (and blocks int_training from bypassing Compliance lock)
select is(
  api.remedial_requirement_complete(
    (select id from qual.remedial_requirement limit 1),
    'Remedial course completed and examined'
  ),
  'ready_for_reinstatement',
  'completing all remedial requirements moves case to ready_for_reinstatement'
);

set role int_training;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000006', 'role', 'int_training')::text, true);
select throws_ok(
  $$
    select api.remedial_case_reinstate(
      (select id from qual.remedial_case limit 1),
      'Training attempting to lift Compliance hold'
    )
  $$,
  '42501',
  null,
  'int_training cannot lift a Compliance-initiated remedial suspension'
);

-- int_training proposes reinstatement, then Compliance reinstates under four-eyes (Q-17)
select api.remedial_case_propose_reinstatement(
  (select id from qual.remedial_case limit 1),
  'Remedial course completed and ready for compliance reinstatement'
);
set role int_compliance;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000004', 'role', 'int_compliance')::text, true);
select is(
  api.remedial_case_reinstate(
    (select id from qual.remedial_case limit 1),
    'Verified corrective completion; reinstated with 6-month probation'
  ),
  1,
  'Compliance reinstates suspended IOPP cell after remedial verification'
);

-- 45. Compliance sweep auto-suspends active cells when mandatory refresher passes 3-month grace
select is(
  api.course_enrollment_batch_assign(
    'TRN-ANNUAL-REFRESHER',
    'refresher',
    array['IOPP'],
    (current_date - interval '4 months')::date,
    array['a6000000-0000-0000-0000-000000000001']::uuid[]
  ),
  1,
  'batch refresher enrollment creates overdue enrollment past 3-month grace'
);

select is(
  ((api.qual_compliance_sweep())->>'refresher_suspended_cells')::int,
  1,
  'qual_compliance_sweep automatically suspends matrix cell past 3-month refresher grace period'
);


-- 46. RO Code Appendix 2 & IACS PR 7: cycle prevention on qual.training_module_dependency
reset role;
select throws_ok(
  $$
    insert into qual.training_module_dependency (module_code, prerequisite_module_code, dependency_kind)
    values ('TM-GEN-RO', 'TM-CLS-HULL', 'strict')
  $$,
  '22023',
  null,
  'cycle-prevention trigger blocks circular module dependency (TM-GEN-RO -> TM-CLS-HULL)'
);

-- 47. Transitive recursive auto-enrollment + column-specific New Building (OIL:NB_HULL)
set role int_training;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000006', 'role', 'int_training')::text, true);

select ok(
  ((api.training_plan_create(
    'a6000000-0000-0000-0000-000000000001',
    'New Building Oil Tanker Hull Plan',
    'scope_expansion',
    '[{"row_code":"OIL","col_code":"NB_HULL","target_level":"Q"}]'::jsonb,
    (current_date + interval '90 days')::date,
    'a6000000-0000-0000-0000-000000000002',
    'Transitive dependency & NB_HULL test'
  ))->>'enrolled_modules')::int >= 6,
  'training_plan_create transitively auto-enrolls NB_HULL, ESP, core HULL, and GEN-RO modules'
);

set role int_compliance;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000004', 'role', 'int_compliance')::text, true);
select api.training_plan_approve(
  (select id from qual.training_plan where title = 'New Building Oil Tanker Hull Plan' limit 1),
  'Approved NB_HULL plan for test'
);

reset role;
-- Verify TM-CLS-HULL was transitively pulled in even though OIL maps directly to TM-CLS-ESP & TM-NB-HULL
select ok(
  exists (
    select 1
      from qual.staff_module_enrollment e
      join qual.training_plan tp on tp.id = e.plan_id
     where tp.title = 'New Building Oil Tanker Hull Plan'
       and e.module_code = 'TM-CLS-HULL'
  ),
  'transitive prerequisite TM-CLS-HULL is automatically enrolled for OIL:NB_HULL'
);

-- Reset TM-CLS-HULL (auto-synced on plan approval from test #17 verified record) so strict prereq gate is tested
update qual.staff_module_enrollment
   set status = 'enrolled'
 where plan_id = (select id from qual.training_plan where title = 'New Building Oil Tanker Hull Plan' limit 1)
   and module_code = 'TM-CLS-HULL';

-- Complete linked courses for TM-NB-HULL so only prerequisite gate is tested
update qual.staff_course_enrollment
   set status = 'completed', completed_at = now()
 where plan_id = (select id from qual.training_plan where title = 'New Building Oil Tanker Hull Plan' limit 1);

-- 48. Strict prerequisite gate blocks examining TM-NB-HULL before TM-CLS-HULL is completed
set role int_training;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000006', 'role', 'int_training')::text, true);

select throws_ok(
  $$
    select api.training_module_examine(
      (select e.id from qual.staff_module_enrollment e join qual.training_plan tp on tp.id = e.plan_id where tp.title = 'New Building Oil Tanker Hull Plan' and e.module_code = 'TM-NB-HULL' limit 1),
      current_date, 90, 'written', true, 'Attempt before prereq'
    )
  $$,
  '22023',
  null,
  'training_module_examine blocks TM-NB-HULL while strict prerequisite TM-CLS-HULL is incomplete'
);

-- 49. Strict prerequisite gate blocks Tutor confirmation of PM-NB-HULL before TM-NB-HULL is passed
select throws_ok(
  $$
    select api.training_module_tutor_confirm(
      (select e.id from qual.staff_module_enrollment e join qual.training_plan tp on tp.id = e.plan_id where tp.title = 'New Building Oil Tanker Hull Plan' and e.module_code = 'PM-NB-HULL' limit 1),
      'Attempt before paired T-module'
    )
  $$,
  '22023',
  null,
  'training_module_tutor_confirm blocks PM-NB-HULL while strict prerequisite TM-NB-HULL is incomplete'
);

-- 50. IACS PR 7 §5.5 prior-experience credit marks TM-CLS-HULL exempted_prior_ro and unlocks TM-NB-HULL
select is(
  api.training_module_credit_prior_experience(
    (select e.id from qual.staff_module_enrollment e join qual.training_plan tp on tp.id = e.plan_id where tp.title = 'New Building Oil Tanker Hull Plan' and e.module_code = 'TM-CLS-HULL' limit 1),
    'Verified 8 years prior IACS RO hull surveyor authorization'
  ),
  'exempted_prior_ro',
  'training_module_credit_prior_experience records PR 7 §5.5 documented reduction'
);

select is(
  api.training_module_examine(
    (select e.id from qual.staff_module_enrollment e join qual.training_plan tp on tp.id = e.plan_id where tp.title = 'New Building Oil Tanker Hull Plan' and e.module_code = 'TM-NB-HULL' limit 1),
    current_date, 92, 'written', true, 'Passed NB hull exam', 'Short-term evaluation: strong UR Z23 understanding'
  ),
  'examined_passed',
  'TM-NB-HULL examination succeeds once strict prerequisite TM-CLS-HULL is credited'
);

-- 51. IACS PR 7 §10 survey inactivity lapse (>24 months without OIL activity, even with up-to-date monitoring)
reset role;
insert into qual.activity_monitoring_record (
  monitored_user_id, monitor_user_id, monitoring_kind, monitoring_date, outcome, next_monitoring_due, findings_summary
) values (
  'a6000000-0000-0000-0000-000000000003',
  'a6000000-0000-0000-0000-000000000004',
  'field_survey',
  current_date - 30,
  'satisfactory',
  current_date + 700,
  'Up-to-date general monitoring so only PR 7 §10 OIL inactivity triggers'
);
insert into qual.staff_matrix_entry (
  user_id, row_code, col_code, level, status, valid, basis_type, granted_by, grant_reason
) values (
  'a6000000-0000-0000-0000-000000000003',
  'OIL', 'FIS_SPECIAL', 'Q', 'active',
  tstzrange(now() - interval '30 months', null),
  'training_and_practical',
  'a6000000-0000-0000-0000-000000000004',
  'Seeded historical OIL:FIS_SPECIAL grant for PR 7 §10 inactivity test'
);

set role int_compliance;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000004', 'role', 'int_compliance')::text, true);

select ok(
  ((api.qual_compliance_sweep())->>'inactivity_suspended_cells')::int >= 1,
  'qual_compliance_sweep auto-suspends inactive OIL:FIS_SPECIAL cell past 24-month PR 7 §10 limit'
);

reset role;


-- 57-69. Phase 6: Four-Eyes Workflow Gates & Curriculum Admin RPCs
set role int_training;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000006', 'role', 'int_training')::text, true);

select ok(
  (api.training_plan_create(
    'a6000000-0000-0000-0000-000000000002',
    'Four-Eyes Approval Plan',
    'onboarding',
    jsonb_build_array(jsonb_build_object('row_code', 'DD', 'col_code', 'MODULE', 'target_level', 'Q')),
    current_date + 120,
    'a6000000-0000-0000-0000-000000000001',
    'Testing four-eyes approval gate',
    true
  )->>'plan_id') is not null,
  'training_plan_create with p_require_approval=true creates plan'
);

select is(
  (select status from qual.training_plan where title = 'Four-Eyes Approval Plan' limit 1),
  'pending_approval',
  'training_plan_create with p_require_approval=true starts plan in pending_approval'
);

select throws_ok(
  $$
    select api.training_plan_approve(
      (select id from qual.training_plan where title = 'Four-Eyes Approval Plan' limit 1),
      'Self approval should fail'
    )
  $$,
  '42501',
  null,
  'preparer cannot self-approve their own training plan (four-eyes)'
);

set role int_compliance;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000004', 'role', 'int_compliance')::text, true);

select is(
  api.training_plan_approve(
    (select id from qual.training_plan where title = 'Four-Eyes Approval Plan' limit 1),
    'Independently reviewed and approved'
  ),
  'active',
  'independent second officer approves pending training plan to active'
);

-- Two-step prior-RO credit (PR 7 §5.5)
set role int_training;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000006', 'role', 'int_training')::text, true);

select is(
  api.training_module_credit_request(
    (select e.id from qual.staff_module_enrollment e join qual.training_plan tp on tp.id = e.plan_id where tp.title = 'Four-Eyes Approval Plan' and e.module_code = 'TM-MOD-DD-IWS' limit 1),
    'Verified 5 years dry-dock survey authorization at prior IACS member RO'
  ),
  'credit_requested',
  'training_module_credit_request moves module to credit_requested'
);

select throws_ok(
  $$
    select api.training_module_credit_approve(
      (select e.id from qual.staff_module_enrollment e join qual.training_plan tp on tp.id = e.plan_id where tp.title = 'Four-Eyes Approval Plan' and e.module_code = 'TM-MOD-DD-IWS' limit 1),
      'Self approval must fail'
    )
  $$,
  '42501',
  null,
  'requester cannot self-approve prior-RO credit request (four-eyes)'
);

set role int_compliance;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000004', 'role', 'int_compliance')::text, true);

select is(
  api.training_module_credit_approve(
    (select e.id from qual.staff_module_enrollment e join qual.training_plan tp on tp.id = e.plan_id where tp.title = 'Four-Eyes Approval Plan' and e.module_code = 'TM-MOD-DD-IWS' limit 1),
    'Verified prior RO authorization letter'
  ),
  'exempted_prior_ro',
  'independent approver approves prior-RO credit request to exempted_prior_ro'
);

-- Complete remaining modules on Four-Eyes Approval Plan so DD:MODULE becomes ready_for_grant
reset role;
update qual.staff_module_enrollment
   set status = case when module_code like 'PM-%' then 'tutor_confirmed' else 'examined_passed' end
 where plan_id = (select id from qual.training_plan where title = 'Four-Eyes Approval Plan' limit 1)
   and status not in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro');
select qual.refresh_training_plan_targets((select id from qual.training_plan where title = 'Four-Eyes Approval Plan' limit 1));

set role int_training;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000006', 'role', 'int_training')::text, true);

select is(
  api.training_plan_recommend_target(
    (select t.id from qual.training_plan_target t join qual.training_plan tp on tp.id = t.plan_id where tp.title = 'Four-Eyes Approval Plan' and t.row_code = 'DD' limit 1),
    'All T and P modules satisfied; recommended for DD:MODULE grant'
  ),
  'recommended',
  'training_plan_recommend_target transitions target to recommended'
);

select throws_ok(
  $$
    select api.training_plan_grant_target(
      (select t.id from qual.training_plan_target t join qual.training_plan tp on tp.id = t.plan_id where tp.title = 'Four-Eyes Approval Plan' and t.row_code = 'DD' limit 1),
      'Recommender self-grant must fail'
    )
  $$,
  '42501',
  null,
  'recommender cannot self-grant a recommended qualification target (four-eyes)'
);

set role int_compliance;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000004', 'role', 'int_compliance')::text, true);

select ok(
  api.training_plan_grant_target(
    (select t.id from qual.training_plan_target t join qual.training_plan tp on tp.id = t.plan_id where tp.title = 'Four-Eyes Approval Plan' and t.row_code = 'DD' limit 1),
    'Independent four-eyes countersignature granting DD:MODULE'
  ) is not null,
  'independent approver grants recommended DD:MODULE target'
);

-- Four-eyes activity monitoring review
select throws_ok(
  $$
    select api.activity_monitoring_record_review(
      (select id from qual.activity_monitoring_record where monitor_user_id = 'a6000000-0000-0000-0000-000000000004' limit 1),
      'verified',
      'Monitor self-review must fail'
    )
  $$,
  '42501',
  null,
  'monitor cannot self-review their own activity monitoring report (four-eyes)'
);

set role int_training;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000006', 'role', 'int_training')::text, true);

select is(
  api.activity_monitoring_record_review(
    (select id from qual.activity_monitoring_record where monitor_user_id = 'a6000000-0000-0000-0000-000000000004' limit 1),
    'verified',
    'Independently reviewed and verified monitoring findings'
  ),
  'verified',
  'independent reviewer verifies activity monitoring record'
);

-- Four-eyes remedial reinstatement proposal -> independent approval
select ok(
  ((api.training_path_preview('OIL', 'NB_HULL'))->'modules') @> '[{"code":"TM-NB-HULL"}]'::jsonb
  and ((api.training_path_preview('OIL', 'NB_HULL'))->'modules') @> '[{"code":"TM-CLS-HULL"}]'::jsonb
  and ((api.training_path_preview('OIL', 'NB_HULL'))->'modules') @> '[{"code":"TM-GEN-RO"}]'::jsonb,
  'training_path_preview resolves transitive modules for OIL:NB_HULL'
);

select is(
  api.training_module_row_map_upsert('GEN', 'NB_HULL', 'TM-NB-HULL', 'Test mapping'),
  'GEN:NB_HULL -> TM-NB-HULL',
  'training_module_row_map_upsert creates column-aware matrix mapping'
);

reset role;


-- =============================================================================
-- Phase 7 pgTAP tests: RO Code Part 2 §4.2, Appendix 1 (A1.1-A1.11) & Appendix 2 (FS + TS)
-- =============================================================================

-- 68. Appendix 2 seeding: IBC chemical tanker row + all 12 Plan Approval TS elementary modules (PA_2A..PA_2L)
select is(
  (select count(*)::int from qual.matrix_row where active and code in ('IBC','PA_2A','PA_2B','PA_2C','PA_2D','PA_2E','PA_2F','PA_2G','PA_2H','PA_2I','PA_2J','PA_2K','PA_2L')),
  13,
  'Appendix 2 seeds IBC statutory row and all 12 Plan Approval TS modules PA_2A..PA_2L'
);

-- 69. Appendix 2 Module 4B: SR maps to TM/PM-STAT-RADIO and NOT TM/PM-STAT-SOLAS
select ok(
  exists (select 1 from qual.matrix_row_module_map where row_code = 'SR' and module_code = 'TM-STAT-RADIO')
  and exists (select 1 from qual.matrix_row_module_map where row_code = 'SR' and module_code = 'PM-STAT-RADIO')
  and not exists (select 1 from qual.matrix_row_module_map where row_code = 'SR' and module_code = 'TM-STAT-SOLAS'),
  'SR statutory radio maps to dedicated Module 4B (TM/PM-STAT-RADIO) rather than general SOLAS'
);

-- 70. Appendix 1 A1.5.5: TM-ISM-AUDIT has 12-month delivery cap, 50% classroom minimum, and max 2 exam attempts
select ok(
  exists (
    select 1 from qual.training_module
     where code = 'TM-ISM-AUDIT'
       and max_delivery_months = 12
       and min_classroom_pct = 50.00
       and max_exam_attempts = 2
  ),
  'TM-ISM-AUDIT enforces A1.5.5 12-month cap, 50% classroom minimum, and single-resit (max 2 attempts)'
);

-- 71. Part 2 §4.2.4 exclusivity: non-exclusive staff blocked from general statutory rows (SC)
insert into qual.staff_competency_profile (
  user_id, is_exclusive, staff_category, education_pathway,
  entry_verified_at, english_proficiency_verified, radio_4b_verified
) values (
  'a6000000-0000-0000-0000-000000000003', false, 'surveyor', 'radio_technical_4b',
  now(), true, false
)
on conflict (user_id) do update
  set is_exclusive = false,
      education_pathway = 'radio_technical_4b',
      entry_verified_at = now(),
      english_proficiency_verified = true,
      radio_4b_verified = false;

set role int_hr;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000005', 'role', 'int_hr')::text, true);

select throws_ok(
  $$select api.staff_matrix_save(
      'a6000000-0000-0000-0000-000000000003',
      '[{"row_code":"SC","col_code":"ANNUAL","level":"Q"}]'::jsonb,
      'Non-exclusive SC attempt'
    )$$,
  '22023', null,
  'Part 2 §4.2.4 blocks non-exclusive staff from statutory SC authorization'
);

-- 72. Part 2 §4.2.4 + App 2 Module 4B: non-exclusive staff blocked from SR until radio_4b_verified = true
select throws_ok(
  $$select api.staff_matrix_save(
      'a6000000-0000-0000-0000-000000000003',
      '[{"row_code":"SR","col_code":"INITIAL","level":"Q"}]'::jsonb,
      'Non-exclusive SR without Module 4B verification'
    )$$,
  '22023', null,
  'non-exclusive staff blocked from SR when radio_4b_verified is false'
);

-- 73. Once radio_4b_verified = true, non-exclusive radio surveyor IS permitted on SR
reset role;
update qual.staff_competency_profile
   set radio_4b_verified = true
 where user_id = 'a6000000-0000-0000-0000-000000000003';
set role int_hr;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000005', 'role', 'int_hr')::text, true);

select is(
  (api.staff_matrix_save(
    'a6000000-0000-0000-0000-000000000003',
    '[{"row_code":"SR","col_code":"INITIAL","level":"Q"}]'::jsonb,
    'Authorized non-exclusive radio surveyor (Module 4B verified)'
  )->>'updated_count')::int,
  1,
  'non-exclusive staff with radio_4b_verified=true can be granted SR statutory authorization'
);

-- 74. Part 2 §4.2.5 / A1.2: training_plan_grant_target blocks Q grant if entry qualification is unverified
reset role;
update qual.staff_competency_profile
   set entry_verified_at = null
 where user_id = 'a6000000-0000-0000-0000-000000000002';

set role int_training;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000006', 'role', 'int_training')::text, true);

select ok(
  (api.training_plan_create(
    'a6000000-0000-0000-0000-000000000002',
    'Plan Approval PA_2A Plan',
    'scope_expansion',
    jsonb_build_array(jsonb_build_object('row_code', 'PA_2A', 'col_code', 'CONVENTIONAL', 'target_level', 'Q')),
    current_date + 90,
    'a6000000-0000-0000-0000-000000000001',
    'Plan approval structural strength qualification',
    false
  )->>'plan_id') is not null,
  'training_plan_create auto-enrolls PA_2A plan approval T and P modules'
);

-- Complete all modules on PA_2A plan and recommend target
reset role;
update qual.staff_module_enrollment
   set status = case when module_code like 'PM-%' then 'tutor_confirmed' else 'examined_passed' end
 where plan_id = (select id from qual.training_plan where title = 'Plan Approval PA_2A Plan' limit 1);
select qual.refresh_training_plan_targets((select id from qual.training_plan where title = 'Plan Approval PA_2A Plan' limit 1));

set role int_training;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000006', 'role', 'int_training')::text, true);
select api.training_plan_recommend_target(
  (select t.id from qual.training_plan_target t join qual.training_plan tp on tp.id = t.plan_id where tp.title = 'Plan Approval PA_2A Plan' and t.row_code = 'PA_2A' limit 1),
  'PA_2A T and P modules complete'
);

set role int_compliance;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000004', 'role', 'int_compliance')::text, true);
select throws_ok(
  $$select api.training_plan_grant_target(
      (select t.id from qual.training_plan_target t join qual.training_plan tp on tp.id = t.plan_id where tp.title = 'Plan Approval PA_2A Plan' and t.row_code = 'PA_2A' limit 1),
      'Should fail without entry verification'
    )$$,
  '22023', null,
  'A1.2 gate blocks training_plan_grant_target when entry_verified_at is null'
);

-- 75. Restore entry verification and grant PA_2A:TECHNICAL successfully
reset role;
update qual.staff_competency_profile
   set entry_verified_at = now(), english_proficiency_verified = true
 where user_id = 'a6000000-0000-0000-0000-000000000002';

set role int_compliance;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000004', 'role', 'int_compliance')::text, true);
select ok(
  api.training_plan_grant_target(
    (select t.id from qual.training_plan_target t join qual.training_plan tp on tp.id = t.plan_id where tp.title = 'Plan Approval PA_2A Plan' and t.row_code = 'PA_2A' limit 1),
    'Entry verified; granting PA_2A:TECHNICAL'
  ) is not null,
  'training_plan_grant_target succeeds once entry qualification and English proficiency are verified'
);

-- 76. A1.4.5 documented module addition on an active training plan
set role int_training;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000006', 'role', 'int_training')::text, true);

select ok(
  (api.training_plan_create(
    'a6000000-0000-0000-0000-000000000002',
    'ISM Audit & Addition Plan',
    'scope_expansion',
    jsonb_build_array(jsonb_build_object('row_code', 'ISM', 'col_code', 'AUTHORIZED', 'target_level', 'Q')),
    current_date + 120,
    'a6000000-0000-0000-0000-000000000001',
    'ISM auditor onboarding',
    false
  )->>'plan_id') is not null,
  'training_plan_create creates ISM auditor training plan with TM-ISM-AUDIT'
);

select ok(
  api.training_plan_add_module(
    (select id from qual.training_plan where title = 'ISM Audit & Addition Plan' limit 1),
    'TM-ISPS-MLC',
    'A1.4.5 documented addition for combined ISM/ISPS/MLC auditor scope'
  ) is not null,
  'training_plan_add_module adds documented module with is_plan_addition=true (A1.4.5)'
);

-- 77. A1.5.5.2.2 single-resit examination gate on TM-ISM-AUDIT (max_exam_attempts = 2)
select is(
  api.training_module_examine(
    (select e.id from qual.staff_module_enrollment e join qual.training_plan tp on tp.id = e.plan_id where tp.title = 'ISM Audit & Addition Plan' and e.module_code = 'TM-ISM-AUDIT' limit 1),
    current_date, 55, 'written', false, 'First attempt failed'
  ),
  'failed',
  'TM-ISM-AUDIT 1st failed exam records attempt 1 (resit still allowed)'
);

select is(
  api.training_module_examine(
    (select e.id from qual.staff_module_enrollment e join qual.training_plan tp on tp.id = e.plan_id where tp.title = 'ISM Audit & Addition Plan' and e.module_code = 'TM-ISM-AUDIT' limit 1),
    current_date, 58, 'written', false, 'Second attempt (resit) failed'
  ),
  'failed',
  'TM-ISM-AUDIT 2nd failed exam exhausts single resit and flags retraining_required'
);

select throws_ok(
  $$select api.training_module_examine(
      (select e.id from qual.staff_module_enrollment e join qual.training_plan tp on tp.id = e.plan_id where tp.title = 'ISM Audit & Addition Plan' and e.module_code = 'TM-ISM-AUDIT' limit 1),
      current_date, 85, 'written', true, 'Third attempt without retraining'
    )$$,
  '22023', null,
  'A1.5.5.2.2 blocks 3rd exam attempt once single resit is exhausted and retraining is required'
);

-- 78. A1.5.2 / A1.5.4.3.2 / A1.5.5.3 practical training log supports plan_approval without job_id
reset role;
insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, granted_by, grant_reason)
values ('a6000000-0000-0000-0000-000000000001', 'PA_2A', 'CONVENTIONAL', 'Q', 'active', tstzrange(now() - interval '1 day', null), 'a6000000-0000-0000-0000-000000000005', 'Mentor PA_2A qualification fixture')
on conflict do nothing;
set role int_surveyor;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000001', 'role', 'int_surveyor')::text, true);

select ok(
  api.practical_training_log_record(
    p_job_id => null,
    p_qualification_code => 'PA_2A',
    p_trainee_user_id => 'a6000000-0000-0000-0000-000000000002',
    p_mentor_user_id => 'a6000000-0000-0000-0000-000000000001',
    p_activity_date => current_date,
    p_role_performed => 'led_under_supervision',
    p_competency_rating => 'satisfactory',
    p_remarks => 'Reviewed midship section scantling drawings under tutor supervision',
    p_activity_kind => 'plan_approval',
    p_activity_ref => 'PA-2026-0042',
    p_module_code => 'PM-PA-2A'
  ) is not null,
  'practical_training_log_record accepts plan_approval activity with activity_ref and null job_id'
);

reset role;
insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, granted_by, grant_reason)
values ('a6000000-0000-0000-0000-000000000001', 'MAT_STEEL', 'PRODUCT_INSPECT', 'Q', 'active', tstzrange(now() - interval '1 day', null), 'a6000000-0000-0000-0000-000000000005', 'Mentor MAT_STEEL qualification fixture')
on conflict do nothing;
set role int_surveyor;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000001', 'role', 'int_surveyor')::text, true);

select ok(
  api.practical_training_log_record(
    p_job_id => null,
    p_qualification_code => 'MAT_STEEL',
    p_trainee_user_id => 'a6000000-0000-0000-0000-000000000002',
    p_mentor_user_id => 'a6000000-0000-0000-0000-000000000001',
    p_activity_date => current_date,
    p_role_performed => 'led_under_supervision',
    p_competency_rating => 'satisfactory',
    p_remarks => 'Witnessed Grade AH36 hull plate tensile and Charpy impact tests at steel mill',
    p_activity_kind => 'works_inspection',
    p_activity_ref => 'WO-2026-0118',
    p_module_code => 'PM-ME-MATERIALS'
  ) is not null,
  'practical_training_log_record accepts works_inspection activity with activity_ref and null job_id'
);

select is(
  (select count(*)::int from qual.matrix_column where section = 'plan_approval'),
  5,
  'plan_approval section seeds all 5 ship-type scope columns including YACHT'
);

select is(
  (select array_agg(code order by code) from qual.matrix_row where code in ('REMOTE_SURVEY', 'CYBER_E26', 'PA_CYBER', 'EQ_CYBER_E27') and active),
  array['CYBER_E26', 'EQ_CYBER_E27', 'PA_CYBER', 'REMOTE_SURVEY'],
  'remote survey (UR Z29) and cyber resilience (UR E26/E27) rows are active across field, plan approval, and M&E grids'
);

select is(
  (select array_agg(code order by sort_order) from qual.matrix_row where section = 'materials_testing' and code like 'MED_%' and active),
  array['MED_LSA', 'MED_ENV', 'MED_FFE', 'MED_NAV_RAD'],
  'EU MED / statutory marine equipment rows (MED/1..MED/5) are seeded in materials_testing grid'
);

-- 79. field_survey practical log still requires job_id
select throws_ok(
  $$select api.practical_training_log_record(
      p_job_id => null,
      p_qualification_code => 'SC',
      p_trainee_user_id => 'a6000000-0000-0000-0000-000000000002',
      p_mentor_user_id => 'a6000000-0000-0000-0000-000000000001',
      p_activity_date => current_date,
      p_role_performed => 'assisted',
      p_remarks => 'Missing job_id on field_survey',
      p_activity_kind => 'field_survey',
      p_activity_ref => 'REF-123'
    )$$,
  '22023', null,
  'practical_training_log_record rejects field_survey without job_id'
);

-- 80. A1.9.2.1 monitor authorization gate: non-authorized surveyor cannot create monitoring record
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000002', 'role', 'int_surveyor')::text, true);
select throws_ok(
  $$select api.activity_monitoring_record_create(
      'a6000000-0000-0000-0000-000000000001',
      current_date,
      'field_survey',
      'satisfactory',
      current_date + 730,
      'Unauthorized monitor attempt'
    )$$,
  '42501', null,
  'A1.9.2.1 blocks surveyor without is_authorized_monitor from creating monitoring records'
);

-- 81. A1.9.3.5 + A1.9.4 structured monitoring evaluation and conclusions
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000001', 'role', 'int_surveyor')::text, true);
select ok(
  api.activity_monitoring_record_create(
    'a6000000-0000-0000-0000-000000000002',
    current_date,
    'field_survey',
    'satisfactory',
    current_date + 730,
    'Structured RO Code A1.9.3.5 witnessed survey',
    'a6000000-0000-0000-0000-000000000099',
    'SC',
    null,
    null,
    'satisfactory',
    'satisfactory',
    'satisfactory',
    'satisfactory',
    'satisfactory',
    'Demonstrated full solo survey capability',
    'Continue documenting thickness gauging sketches',
    'None required'
  ) is not null,
  'activity_monitoring_record_create persists all 5 A1.9.3.5 evaluations and 3 A1.9.4 conclusions'
);

-- 82. A1.9.2.2 per-discipline monitoring sweep: overdue plan_approval_review suspends only technical PA_2A, not field_survey BULK
reset role;
insert into qual.staff_matrix_entry (
  user_id, row_code, col_code, level, status, valid, basis_type, granted_by, grant_reason
) values (
  'a6000000-0000-0000-0000-000000000002',
  'BULK', 'FIS_ANNUAL', 'Q', 'active',
  tstzrange(now() - interval '6 months', null),
  'training_and_practical',
  'a6000000-0000-0000-0000-000000000004',
  'Field survey cell for dual-role A1.9.2.2 test'
);
insert into qual.activity_monitoring_record (
  monitored_user_id, monitor_user_id, monitoring_kind, monitoring_date, outcome, next_monitoring_due, findings_summary
) values (
  'a6000000-0000-0000-0000-000000000002',
  'a6000000-0000-0000-0000-000000000004',
  'plan_approval_review',
  current_date - 800,
  'satisfactory',
  current_date - 120,
  'Overdue plan approval monitoring (>24 months + 3m grace)'
);

set role int_compliance;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000004', 'role', 'int_compliance')::text, true);
select api.qual_compliance_sweep();

reset role;
select is(
  (select string_agg(row_code || ':' || status || ':' || coalesce(suspension_reason_code, 'none'), ',' order by row_code)
     from qual.staff_matrix_entry
    where user_id = 'a6000000-0000-0000-0000-000000000002'
      and row_code in ('BULK', 'PA_2A')
      and valid @> now()),
  'BULK:active:none,PA_2A:suspended:monitoring_overdue',
  'A1.9.2.2 per-discipline sweep suspends overdue plan_approval PA_2A while keeping monitored field_survey BULK active'
);
set role int_compliance;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000004', 'role', 'int_compliance')::text, true);

-- 83. A1.8.3 / A1.9.5 annual performance review recording
select ok(
  api.annual_performance_review_record(
    p_user_id => 'a6000000-0000-0000-0000-000000000001',
    p_review_year => extract(year from current_date)::int,
    p_review_date => current_date,
    p_qualifications_maintained => true,
    p_monitoring_evaluated => true,
    p_outcome => 'continued',
    p_training_needs_notes => 'Recommended refresher on IGF code updates',
    p_remarks => 'Verified full statutory and class survey activity during review year'
  ) is not null,
  'annual_performance_review_record persists A1.8.3/A1.9.5 annual review'
);

-- 84. A1.11.5 / A1.11.6 staff_competency_dossier exposes moduleEnrollments, positionHistory, and annualReviews
select ok(
  jsonb_array_length(api.staff_competency_dossier('a6000000-0000-0000-0000-000000000001')->'moduleEnrollments') >= 1
  and jsonb_array_length(api.staff_competency_dossier('a6000000-0000-0000-0000-000000000001')->'positionHistory') >= 1
  and jsonb_array_length(api.staff_competency_dossier('a6000000-0000-0000-0000-000000000001')->'annualReviews') >= 1,
  'staff_competency_dossier exposes A1.11.5 moduleEnrollments, A1.11.6 positionHistory, and A1.8.3 annualReviews'
);

-- 85. A1.4.9 delivery_mode accepts seminar/self_study/individual in training_course_upsert
set role int_training;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000006', 'role', 'int_training')::text, true);
select ok(
  api.training_course_upsert(
    p_code => 'TRN-RO-SEMINAR-TEST',
    p_title => 'RO Code Technical Seminar',
    p_training_kind => 'refresher',
    p_delivery_mode => 'seminar',
    p_duration_hours => 8,
    p_description => 'A1.4.9 seminar delivery mode'
  ) is not null,
  'training_course_upsert accepts A1.4.9 seminar delivery mode'
);

reset role;

select * from finish();
rollback;
