-- =============================================================================
-- pgTAP suite: Report-Line Optimistic Concurrency Enforcement (F-04)
-- Verifies that survey_line, finding_line, and certificate_line upserts:
--   1. Allow inserts without p_expected_row_version
--   2. Reject updates with NULL p_expected_row_version (SQLSTATE 22023)
--   3. Succeed when p_expected_row_version matches current row_version
--   4. Reject stale updates from a second client (SQLSTATE 40001) without
--      overwriting the newer data
-- =============================================================================
begin;
set search_path = extensions, public;

select plan(15);

create temp table _rlc (k text primary key, v text) on commit drop;
grant all on _rlc to public;

do $$
declare
  v_surv_a uuid;
  v_surv_b uuid;
  v_org_id uuid;
  v_unit_id uuid;
  v_ship_id uuid;
  v_job_id uuid;
  v_cert_code text;
  v_cat_code text;
  v_int_cat_code text;
begin
  select id into v_surv_a from iam.app_user where email = 'surveyor.shanghai@test.mms.local';
  select id into v_surv_b from iam.app_user where email = 'surveyor.singapore@test.mms.local';
  select id into v_org_id from party.organization limit 1;
  select id into v_unit_id from core.org_unit where name ilike '%shanghai%' limit 1;
  select code into v_cert_code from core.certificate_type order by code asc limit 1;
  select code into v_cat_code from core.certificate_category order by code asc limit 1;
  select code into v_int_cat_code from core.certificate_internal_category order by code asc limit 1;

  insert into fleet.ship (imo_number, name, gross_tonnage, type_iacs, type_mms, flag_code, responsible_office_unit_id)
  values ('9876591', 'MV CONCURRENCY TEST', 24000, 'BC', 'BC', 'PA', v_unit_id)
  returning id into v_ship_id;

  insert into survey.job (job_type, ship_id, org_id, office_unit_id, lead_user_id, job_status)
  values ('survey', v_ship_id, v_org_id, v_unit_id, v_surv_a, 'draft')
  returning id into v_job_id;

  insert into survey.job_report (job_id, revision_no, workflow_type_code, status, prepared_by, created_by, updated_by)
  values (v_job_id, 1, (select code from core.report_workflow_type limit 1), 'draft', v_surv_a, v_surv_a, v_surv_a);

  insert into survey.job_participant (job_id, user_id)
  values (v_job_id, v_surv_b);

  -- Give Client B (independent surveyor) a Shanghai role_assignment so both clients are in scope
  insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, valid, granted_by, grant_reason)
  select v_surv_b, user_kind, db_role, scope_type, scope_unit_id, 'manual', valid, granted_by, 'concurrency test'
    from iam.role_assignment
   where user_id = v_surv_a
     and db_role = 'int_surveyor'
     and revoked_at is null
   limit 1;

  insert into _rlc values
    ('surv_a', v_surv_a::text),
    ('surv_b', v_surv_b::text),
    ('job_id', v_job_id::text),
    ('cert_code', v_cert_code),
    ('cat_code', v_cat_code),
    ('int_cat_code', v_int_cat_code);
end $$;

-- Act as Client A (manager.shanghai)
select set_config('request.jwt.claims', jsonb_build_object(
  'sub', (select v from _rlc where k = 'surv_a'),
  'role', 'int_surveyor',
  'org_id', (select id::text from party.organization limit 1)
)::text, true);
set local role int_surveyor;

-- 1. Survey line insert works without p_expected_row_version
insert into _rlc (k, v)
select 'sl_id', api.job_report_survey_line_upsert(
  p_job_id => (select v::uuid from _rlc where k = 'job_id'),
  p_description => 'Initial survey line description',
  p_execution_status => 'scheduled'
)::text;

select is(
  (select row_version from survey.survey_line where id = (select v::uuid from _rlc where k = 'sl_id')),
  1,
  '1. Survey line insert succeeds without p_expected_row_version and initializes row_version = 1'
);

-- 2. Survey line update without p_expected_row_version fails with 22023
select throws_ok(
  format(
    $q$select api.job_report_survey_line_upsert(
      p_job_id => %L::uuid,
      p_survey_line_id => %L::uuid,
      p_description => 'Bypass attempt'
    )$q$,
    (select v from _rlc where k = 'job_id'),
    (select v from _rlc where k = 'sl_id')
  ),
  '22023',
  'expected_row_version_required: survey line update requires expected_row_version',
  '2. Survey line update rejects NULL p_expected_row_version'
);

-- 3. Client A updates survey line with current row_version = 1 -> succeeds (row_version becomes 2)
select lives_ok(
  format(
    $q$select api.job_report_survey_line_upsert(
      p_job_id => %L::uuid,
      p_survey_line_id => %L::uuid,
      p_description => 'Updated by Client A',
      p_expected_row_version => 1
    )$q$,
    (select v from _rlc where k = 'job_id'),
    (select v from _rlc where k = 'sl_id')
  ),
  '3. Survey line update with current row_version succeeds'
);

-- 4. Client B submits stale row_version = 1 -> rejected with 40001 and Client A data preserved
select set_config('request.jwt.claims', jsonb_build_object(
  'sub', (select v from _rlc where k = 'surv_b'),
  'role', 'int_surveyor',
  'org_id', (select id::text from party.organization limit 1)
)::text, true);
reset role;
set local role int_surveyor;

select throws_ok(
  format(
    $q$select api.job_report_survey_line_upsert(
      p_job_id => %L::uuid,
      p_survey_line_id => %L::uuid,
      p_description => 'Stale overwrite by Client B',
      p_expected_row_version => 1
    )$q$,
    (select v from _rlc where k = 'job_id'),
    (select v from _rlc where k = 'sl_id')
  ),
  '40001',
  'stale_row_version',
  '4. Survey line stale update from Client B is rejected with 40001'
);

-- Switch back to Client A for finding line tests
reset role;
set local role int_surveyor;
select set_config('request.jwt.claims', jsonb_build_object(
  'sub', (select v from _rlc where k = 'surv_a'),
  'role', 'int_surveyor',
  'org_id', (select id::text from party.organization limit 1)
)::text, true);

-- 5. Finding line insert works without p_expected_row_version
insert into _rlc (k, v)
select 'fl_id', api.job_report_finding_line_upsert(
  p_job_id => (select v::uuid from _rlc where k = 'job_id'),
  p_finding_type => 'C',
  p_subject => 'Initial finding subject',
  p_body => 'Initial finding body'
)::text;

select is(
  (select row_version from survey.finding_line where id = (select v::uuid from _rlc where k = 'fl_id')),
  1,
  '5. Finding line insert succeeds without p_expected_row_version and initializes row_version = 1'
);

-- 6. Finding line update without p_expected_row_version fails with 22023
select throws_ok(
  format(
    $q$select api.job_report_finding_line_upsert(
      p_job_id => %L::uuid,
      p_finding_line_id => %L::uuid,
      p_subject => 'Bypass attempt',
      p_body => 'Bypass body'
    )$q$,
    (select v from _rlc where k = 'job_id'),
    (select v from _rlc where k = 'fl_id')
  ),
  '22023',
  'expected_row_version_required: finding line update requires expected_row_version',
  '6. Finding line update rejects NULL p_expected_row_version'
);

-- 7. Client A updates finding line with row_version = 1 -> succeeds
select lives_ok(
  format(
    $q$select api.job_report_finding_line_upsert(
      p_job_id => %L::uuid,
      p_finding_line_id => %L::uuid,
      p_subject => 'Finding updated by Client A',
      p_body => 'Body updated by Client A',
      p_expected_row_version => 1
    )$q$,
    (select v from _rlc where k = 'job_id'),
    (select v from _rlc where k = 'fl_id')
  ),
  '7. Finding line update with current row_version succeeds'
);

-- 8. Client B submits stale row_version = 1 -> rejected with 40001
select set_config('request.jwt.claims', jsonb_build_object(
  'sub', (select v from _rlc where k = 'surv_b'),
  'role', 'int_surveyor',
  'org_id', (select id::text from party.organization limit 1)
)::text, true);
reset role;
set local role int_surveyor;

select throws_ok(
  format(
    $q$select api.job_report_finding_line_upsert(
      p_job_id => %L::uuid,
      p_finding_line_id => %L::uuid,
      p_subject => 'Stale finding overwrite',
      p_body => 'Stale body',
      p_expected_row_version => 1
    )$q$,
    (select v from _rlc where k = 'job_id'),
    (select v from _rlc where k = 'fl_id')
  ),
  '40001',
  'stale_row_version',
  '8. Finding line stale update from Client B is rejected with 40001'
);

-- Switch back to Client A for certificate line tests
reset role;
set local role int_surveyor;
select set_config('request.jwt.claims', jsonb_build_object(
  'sub', (select v from _rlc where k = 'surv_a'),
  'role', 'int_surveyor',
  'org_id', (select id::text from party.organization limit 1)
)::text, true);

-- 9. Certificate line insert works without p_expected_row_version
insert into _rlc (k, v)
select 'cl_id', api.job_report_certificate_line_upsert(
  p_job_id => (select v::uuid from _rlc where k = 'job_id'),
  p_action_code => 'I',
  p_cert_code => (select v from _rlc where k = 'cert_code'),
  p_validity_type => 'I',
  p_category => (select v from _rlc where k = 'cat_code'),
  p_internal_category => (select v from _rlc where k = 'int_cat_code'),
  p_description => 'Initial cert line'
)::text;

select is(
  (select row_version from survey.certificate_line where id = (select v::uuid from _rlc where k = 'cl_id')),
  1,
  '9. Certificate line insert succeeds without p_expected_row_version and initializes row_version = 1'
);

-- 10. Certificate line update without p_expected_row_version fails with 22023
select throws_ok(
  format(
    $q$select api.job_report_certificate_line_upsert(
      p_job_id => %L::uuid,
      p_certificate_line_id => %L::uuid,
      p_action_code => 'I',
      p_cert_code => %L,
      p_description => 'Bypass cert edit'
    )$q$,
    (select v from _rlc where k = 'job_id'),
    (select v from _rlc where k = 'cl_id'),
    (select v from _rlc where k = 'cert_code')
  ),
  '22023',
  'expected_row_version_required: certificate line update requires expected_row_version',
  '10. Certificate line update rejects NULL p_expected_row_version'
);

-- 11. Client A updates certificate line with row_version = 1 -> succeeds
select lives_ok(
  format(
    $q$select api.job_report_certificate_line_upsert(
      p_job_id => %L::uuid,
      p_certificate_line_id => %L::uuid,
      p_action_code => 'I',
      p_cert_code => %L,
      p_description => 'Cert updated by Client A',
      p_expected_row_version => 1
    )$q$,
    (select v from _rlc where k = 'job_id'),
    (select v from _rlc where k = 'cl_id'),
    (select v from _rlc where k = 'cert_code')
  ),
  '11. Certificate line update with current row_version succeeds'
);

-- 12. Client B submits stale row_version = 1 -> rejected with 40001 and Client A data preserved across all 3 tables
select set_config('request.jwt.claims', jsonb_build_object(
  'sub', (select v from _rlc where k = 'surv_b'),
  'role', 'int_surveyor',
  'org_id', (select id::text from party.organization limit 1)
)::text, true);
reset role;
set local role int_surveyor;

select throws_ok(
  format(
    $q$select api.job_report_certificate_line_upsert(
      p_job_id => %L::uuid,
      p_certificate_line_id => %L::uuid,
      p_action_code => 'I',
      p_cert_code => %L,
      p_description => 'Stale cert overwrite',
      p_expected_row_version => 1
    )$q$,
    (select v from _rlc where k = 'job_id'),
    (select v from _rlc where k = 'cl_id'),
    (select v from _rlc where k = 'cert_code')
  ),
  '40001',
  'stale_row_version',
  '12. Certificate line stale update from Client B is rejected with 40001'
);

reset role;

select is(
  (select description from survey.survey_line where id = (select v::uuid from _rlc where k = 'sl_id')),
  'Updated by Client A',
  '13. Stale survey line update did not overwrite Client A data'
);

select is(
  (select subject from survey.finding_line where id = (select v::uuid from _rlc where k = 'fl_id')),
  'Finding updated by Client A',
  '14. Stale finding line update did not overwrite Client A data'
);

select is(
  (select description from survey.certificate_line where id = (select v::uuid from _rlc where k = 'cl_id')),
  'Cert updated by Client A',
  '15. Stale certificate line update did not overwrite Client A data'
);

select * from finish();
rollback;
