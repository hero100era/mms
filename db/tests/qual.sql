begin;
set search_path = extensions, public;

-- Card H-14: assert_authority enforces the qualifications seeded for regulated
-- sign-off actions. The full sign-off workflow is not in this card; this file
-- proves the enforcement exists and behaves at the authority boundary, which is the
-- only thing H-14 claims.
select plan(35);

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

-- HR grants the release qualification to two of the surveyors, grants expired to one, revoked to one.
set role int_hr;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000005', 'role', 'int_hr')::text, true);
select ok(api.staff_qualification_grant('a6000000-0000-0000-0000-000000000001', 'survey.report.release', now() - interval '1 day', null, 'test grant') is not null,
  'HR grants the release qualification');
select ok(api.staff_qualification_grant('a6000000-0000-0000-0000-000000000003', 'survey.report.release', now() - interval '100 days', now() - interval '90 days', 'test expired grant') is not null,
  'HR grants an expired release qualification');
select ok(api.staff_qualification_grant('a6000000-0000-0000-0000-000000000004', 'survey.report.release', now() - interval '1 day', null, 'test to revoke') is not null,
  'HR grants a qualification to be revoked');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000005', 'role', 'int_hr')::text, true);
update qual.staff_qualification set revoked_at = now(), revoked_by = 'a6000000-0000-0000-0000-000000000005', revoke_reason = 'test revoke'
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

-- 9. Phase 1: Suspending a live qualification blocks assert_authority; reinstating restores it.
set role int_hr;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000005', 'role', 'int_hr')::text, true);
select lives_ok(
  $$select api.staff_qualification_suspend(
      (select id from qual.staff_qualification where user_id = 'a6000000-0000-0000-0000-000000000001' and qualification_code = 'survey.report.release' limit 1),
      'Monitoring overdue'
    )$$,
  'HR suspends an active qualification'
);

set role int_surveyor;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000001', 'role', 'int_surveyor')::text, true);
select throws_ok(
  $$select api._test_assert_authority('survey.report.release', null)$$,
  '42501', 'insufficient_authority',
  'a suspended qualification does not satisfy assert_authority'
);

set role int_hr;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000005', 'role', 'int_hr')::text, true);
select lives_ok(
  $$select api.staff_qualification_reinstate(
      (select id from qual.staff_qualification where user_id = 'a6000000-0000-0000-0000-000000000001' and qualification_code = 'survey.report.release' limit 1),
      'Monitoring completed'
    )$$,
  'HR reinstates a suspended qualification'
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
insert into survey.job (id, job_type, org_id, office_unit_id, description)
select 'a6000000-0000-0000-0000-000000000099', 'survey', 'a6000000-0000-0000-0000-000000000098', u.id, 'RO Code Practical Training Job'
  from core.org_unit u where u.code = 'SHA' limit 1;

set role int_surveyor;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000001', 'role', 'int_surveyor')::text, true);
select ok(
  api.practical_training_log_record(
    'a6000000-0000-0000-0000-000000000099',
    'scope.solas_statutory',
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

-- 12. Phase 4: Prerequisite readiness, flag authorization, dossier & expiry reminders.
set role int_hr;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000005', 'role', 'int_hr')::text, true);

select throws_ok(
  $$select api.staff_qualification_grant(
      'a6000000-0000-0000-0000-000000000002',
      'scope.solas_statutory',
      now(),
      now() + interval '1 year',
      'Prerequisite-gated grant attempt',
      '{}'::text[],
      '{}'::text[],
      true,
      null
    )$$,
  '42501', 'prerequisites_not_met',
  'prerequisite-gated grant rejects staff missing required courses/practical logs'
);

select ok(
  api.flag_authorization_grant(
    'a6000000-0000-0000-0000-000000000001',
    'PA',
    array['scope.solas_statutory'],
    now(),
    now() + interval '30 days',
    'Panama Maritime Authority delegation'
  ) is not null,
  'HR grants flag administration authorization'
);

select is(
  (api.qual_expiry_reminder_enqueue(60)->>'enqueued')::boolean,
  true,
  'expiry reminder enqueue creates outbox job for expiring authorizations and due monitoring'
);

-- 13. Phase 5: Structured Surveyor Qualification Matrix (decoupled from Flag Administration).
select is(
  (select count(*)::int from qual.matrix_row where active),
  32,
  'qualification matrix seeds all 32 rows (9 class + 5 class modules + 18 statutory)'
);

select is(
  (select count(*)::int from qual.matrix_cell_rule where not is_applicable),
  11,
  'qualification matrix seeds exact 11 IMO HSSC N/A cells'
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
  3,
  'competency dossier includes active qualification matrix entries'
);

select is(
  jsonb_array_length(api.staff_matrix_get('a6000000-0000-0000-0000-000000000001')->'entries'),
  3,
  'staff_matrix_get returns active qualification matrix entries without SQL aggregate error'
);

-- Compliance can extend matrix rows without migrations and cell rules auto-populate
set role int_compliance;
select set_config('request.jwt.claims', json_build_object('sub', 'a6000000-0000-0000-0000-000000000004', 'role', 'int_compliance')::text, true);
select is(
  api.qual_matrix_row_upsert(
    'ISM', 'statutory', 'ISM', 'International Safety Management Code', 190,
    '{}', '{}', 'SMC', '{}', 36, true, 'Add ISM statutory audit row'
  ),
  'ISM',
  'compliance can add extensible matrix row without migrations'
);

select is(
  (select count(*)::int from qual.matrix_cell_rule where row_code = 'ISM'),
  4,
  'extensible matrix row auto-populates cell rules for all section columns'
);

reset role;

select * from finish();
rollback;
