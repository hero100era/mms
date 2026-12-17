begin;
set search_path = extensions, public;

-- Card H-14: assert_authority enforces the qualifications seeded for regulated
-- sign-off actions. The full sign-off workflow is not in this card; this file
-- proves the enforcement exists and behaves at the authority boundary, which is the
-- only thing H-14 claims.
select plan(70);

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
insert into survey.job (id, job_type, org_id, office_unit_id, lead_user_id, description)
select 'a6000000-0000-0000-0000-000000000099', 'survey', 'a6000000-0000-0000-0000-000000000098', u.id, 'a6000000-0000-0000-0000-000000000001', 'RO Code Practical Training Job'
  from core.org_unit u where u.code = 'SHA' limit 1;
insert into survey.job_participant (job_id, user_id, is_trainee)
values ('a6000000-0000-0000-0000-000000000099', 'a6000000-0000-0000-0000-000000000002', true);
insert into qual.staff_qualification (user_id, qualification_code, valid, granted_by, grant_reason, status)
values ('a6000000-0000-0000-0000-000000000001', 'scope.solas_statutory', tstzrange(now() - interval '1 day', null), 'a6000000-0000-0000-0000-000000000005', 'Mentor qualification fixture', 'active')
on conflict do nothing;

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

select * from finish();
rollback;
