-- pgTAP regression tests for Tier B Owner Decisions:
--   R-19: Strict four-eyes on onboard-locked certificate replacement (reviewer cannot amend; returns with comments)
--   R-21: Removal of void on released reports (api.job_report_void dropped, 'voided' removed, allows_void removed)
--   J-01: Competence matrix hard blocker + four-eyes-approved case-by-case manual bypass
--   RA-01: Shared four-eyes governance workflow (iam.privileged_change)
--   R-24 / RLS-01: Org-admin-configurable client portal ship_party visibility

begin;
set local search_path = public, extensions;

\i db/seed/010_core_reference.sql
\i db/seed/020_iam_reference.sql
\i db/seed/025_qual_reference.sql

select plan(16);

do $$
declare
  v_sha uuid := (select id from core.org_unit where code = 'SHA');
  v_org uuid := 'b1000000-0000-0000-0000-000000000001';
  v_ship uuid := 'b1000000-0000-0000-0000-000000000010';
  v_ext_admin uuid := 'b1000000-0000-0000-0000-000000000021';
  v_ext_member uuid := 'b1000000-0000-0000-0000-000000000022';
  v_coord uuid := 'b1000000-0000-0000-0000-000000000031';
  v_mgr1 uuid := 'b1000000-0000-0000-0000-000000000032';
  v_mgr2 uuid := 'b1000000-0000-0000-0000-000000000033';
  v_surv uuid := 'b1000000-0000-0000-0000-000000000034';
  v_rev uuid := 'b1000000-0000-0000-0000-000000000035';
  v_job uuid := 'b1000000-0000-0000-0000-000000000040';
  v_cat_id int := (select id from core.survey_audit_catalog where certificate_type_code = 'SC' and survey_audit_type_code = 'A' limit 1);
begin
  insert into party.organization (id, name, org_type, status, responsible_office_unit_id)
  values (v_org, 'Tier B Test Shipping Co', 'company', 'active', v_sha);

  insert into fleet.ship (id, name, imo_number, flag_code, type_mms, type_iacs, responsible_office_unit_id, status)
  values (v_ship, 'MV TIER B', '9000007', (select code from core.flag limit 1), 'GC', 'GC', v_sha, 'in_service');

  insert into fleet.ship_party (ship_id, org_id, party_role, valid)
  values (v_ship, v_org, 'agent', tstzrange(now() - interval '1 day', null));

  insert into iam.app_user (id, kind, display_name, email, status, entra_tenant_id, entra_object_id) values
    (v_ext_admin, 'external', 'Ext Admin', 'ext_admin_b@test.local', 'active', null, null),
    (v_ext_member, 'external', 'Ext Member', 'ext_member_b@test.local', 'active', null, null),
    (v_coord, 'internal', 'Coord B', 'coord_b@test.local', 'active', '00000000-0000-0000-0000-000000000001', 'b1000000-0000-0000-0000-000000000131'),
    (v_mgr1, 'internal', 'Mgr1 B', 'mgr1_b@test.local', 'active', '00000000-0000-0000-0000-000000000001', 'b1000000-0000-0000-0000-000000000132'),
    (v_mgr2, 'internal', 'Mgr2 B', 'mgr2_b@test.local', 'active', '00000000-0000-0000-0000-000000000001', 'b1000000-0000-0000-0000-000000000133'),
    (v_surv, 'internal', 'Surv B', 'surv_b@test.local', 'active', '00000000-0000-0000-0000-000000000001', 'b1000000-0000-0000-0000-000000000134'),
    (v_rev, 'internal', 'Rev B', 'rev_b@test.local', 'active', '00000000-0000-0000-0000-000000000001', 'b1000000-0000-0000-0000-000000000135');

  insert into iam.org_membership (user_id, org_id, member_role, valid, granted_by) values
    (v_ext_admin, v_org, 'org_admin', tstzrange(now() - interval '1 day', null), v_mgr1),
    (v_ext_member, v_org, 'viewer', tstzrange(now() - interval '1 day', null), v_mgr1);

  insert into iam.staff_position (user_id, job_title_code, job_family, unit_id, valid, set_by, reason) values
    (v_coord, 'admins', 'office_admin', v_sha, tstzrange(now() - interval '1 day', null), v_mgr1, 'seed'),
    (v_mgr1, 'managers', 'management', v_sha, tstzrange(now() - interval '1 day', null), v_mgr2, 'seed'),
    (v_mgr2, 'managers', 'management', v_sha, tstzrange(now() - interval '1 day', null), v_mgr1, 'seed'),
    (v_surv, 'surveyors', 'survey', v_sha, tstzrange(now() - interval '1 day', null), v_mgr1, 'seed'),
    (v_rev, 'senior_surveyors', 'survey', v_sha, tstzrange(now() - interval '1 day', null), v_mgr1, 'seed');

  insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
    (v_coord, 'int_coordinator', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr1, 'seed'),
    (v_mgr1, 'int_manager', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr2, 'seed'),
    (v_mgr2, 'int_manager', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr1, 'seed'),
    (v_surv, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr1, 'seed'),
    (v_rev, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr1, 'seed');

  insert into qual.staff_qualification (user_id, qualification_code, valid, granted_by, grant_reason) values
    (v_surv, 'survey.report.release', tstzrange(now() - interval '1 day', null), v_mgr1, 'seed'),
    (v_rev, 'survey.report.release', tstzrange(now() - interval '1 day', null), v_mgr1, 'seed'),
    (v_rev, 'survey.report.countersign', tstzrange(now() - interval '1 day', null), v_mgr1, 'seed');

  -- Give reviewer SC:ANNUAL competence, but intentionally omit it for v_surv to test J-01 hard block + bypass
  insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, granted_by, grant_reason)
  values (v_rev, 'SC', 'ANNUAL', 'Q', 'active', tstzrange(now() - interval '1 day', null), v_mgr1, 'seed');

  insert into survey.job (id, job_type, ship_id, org_id, office_unit_id, job_status, created_by, updated_by)
  values (v_job, 'survey', v_ship, v_org, v_sha, 'draft', v_coord, v_coord);

  insert into survey.survey_line (job_id, survey_catalog_id, created_by, updated_by)
  values (v_job, v_cat_id, v_coord, v_coord);
end $$;

-- R-21: api.job_report_void and allows_void removed
select is(
  (select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'api' and p.proname = 'job_report_void'),
  0,
  'R-21: api.job_report_void function is removed'
);

select is(
  (select count(*)::int from information_schema.columns
    where table_schema = 'core' and table_name = 'report_amendment_reason' and column_name = 'allows_void'),
  0,
  'R-21: core.report_amendment_reason.allows_void column is removed'
);

-- R-24 / RLS-01: Org-admin-configurable client portal ship_party visibility
select set_config('request.jwt.claims', '{"sub":"b1000000-0000-0000-0000-000000000022","role":"ext_user"}', true);
set local role ext_user;

select is(
  (select count(*)::int from api.ships where id = 'b1000000-0000-0000-0000-000000000010'::uuid),
  1,
  'R-24: ext_user initially sees ship where org is agent (default allows all roles)'
);

select throws_ok(
  $$select api.organization_portal_visibility_set(
      'b1000000-0000-0000-0000-000000000001'::uuid,
      array['registered_owner']::text[],
      'Restrict to owners only'
    )$$,
  '42501',
  'org_admin_required',
  'R-24: non-admin ext_user cannot change org portal visibility'
);

reset role;
select set_config('request.jwt.claims', '{"sub":"b1000000-0000-0000-0000-000000000021","role":"ext_user"}', true);
set local role ext_user;

select lives_ok(
  $$select api.organization_portal_visibility_set(
      'b1000000-0000-0000-0000-000000000001'::uuid,
      array['registered_owner', 'ism_manager']::text[],
      'Exclude agent ships from client portal'
    )$$,
  'R-24: org_admin can configure portal_visible_party_roles'
);

reset role;
select set_config('request.jwt.claims', '{"sub":"b1000000-0000-0000-0000-000000000022","role":"ext_user"}', true);
set local role ext_user;

select is(
  (select count(*)::int from api.ships where id = 'b1000000-0000-0000-0000-000000000010'::uuid),
  0,
  'R-24: ext_user can no longer see ship after org_admin removes agent role from portal visibility'
);

-- J-01 + RA-01: Hard competence blocker + four-eyes privileged_change manual bypass
reset role;
select set_config('request.jwt.claims', '{"sub":"b1000000-0000-0000-0000-000000000032","role":"int_manager"}', true);
set local role int_manager;

select throws_ok(
  $$select api.job_assign(
      'b1000000-0000-0000-0000-000000000040'::uuid, 1,
      'b1000000-0000-0000-0000-000000000034'::uuid,
      'b1000000-0000-0000-0000-000000000035'::uuid,
      '{}'::uuid[], 'Assign unqualified lead'
    )$$,
  '42501',
  null,
  'J-01: assigning surveyor lacking SC:ANNUAL competence is hard-blocked'
);

-- Propose competence bypass via shared iam.privileged_change (RA-01)
create temp table _tb_vars (k text primary key, v text);
grant all on table _tb_vars to public;

insert into _tb_vars (k, v)
values (
  'pc_id',
  api.privileged_change_propose(
    'competence_bypass',
    'survey_job',
    'b1000000-0000-0000-0000-000000000040'::uuid,
    'b1000000-0000-0000-0000-000000000034'::uuid,
    '{"assignment_role":"lead"}'::jsonb,
    'Emergency remote port attendance; senior remote supervision arranged',
    48
  )::text
);

select throws_ok(
  format($$select api.privileged_change_approve(%L::uuid, 1, 'Self approve')$$, (select v from _tb_vars where k = 'pc_id')),
  '42501',
  null,
  'RA-01: proposer cannot approve own privileged_change (four-eyes enforced)'
);

-- Independent second manager approves the competence bypass
reset role;
select set_config('request.jwt.claims', '{"sub":"b1000000-0000-0000-0000-000000000033","role":"int_manager"}', true);
set local role int_manager;

select lives_ok(
  format($$select api.privileged_change_approve(%L::uuid, 1, 'Verified remote supervision plan')$$, (select v from _tb_vars where k = 'pc_id')),
  'RA-01 + J-01: independent second manager approves competence bypass'
);

select is(
  (select count(*)::int from api.job_competence_bypasses where job_id = 'b1000000-0000-0000-0000-000000000040'::uuid),
  1,
  'J-01: approved privileged_change atomically creates survey.job_competence_bypass'
);

select lives_ok(
  $$select api.job_assign(
      'b1000000-0000-0000-0000-000000000040'::uuid, 1,
      'b1000000-0000-0000-0000-000000000034'::uuid,
      'b1000000-0000-0000-0000-000000000035'::uuid,
      '{}'::uuid[], 'Assigned with approved competence bypass'
    )$$,
  'J-01: job_assign succeeds once approved competence bypass covers missing cells'
);

-- R-19: Strict four-eyes on onboard-locked certificate replacement
reset role;
do $$
declare
  v_rep_id uuid;
  v_cert_line_id uuid;
begin
  insert into survey.job_report (job_id, revision_no, workflow_type_code, status, prepared_by, onboard_approved_by, onboard_approved_at, created_by, updated_by)
  values (
    'b1000000-0000-0000-0000-000000000040'::uuid, 1, 'statutory', 'under_review',
    'b1000000-0000-0000-0000-000000000034'::uuid,
    'b1000000-0000-0000-0000-000000000034'::uuid, now(),
    'b1000000-0000-0000-0000-000000000034'::uuid,
    'b1000000-0000-0000-0000-000000000034'::uuid
  ) returning id into v_rep_id;

  insert into survey.certificate_line (
    job_id, action_code, cert_code, validity_type, category, internal_category, line_status,
    onboard_locked_at, issued_onboard_at, created_by, updated_by
  ) values (
    'b1000000-0000-0000-0000-000000000040'::uuid, 'I', 'SC', 'F', (select code from core.certificate_category limit 1), (select code from core.certificate_internal_category limit 1), 'active',
    now(), now(),
    'b1000000-0000-0000-0000-000000000034'::uuid,
    'b1000000-0000-0000-0000-000000000034'::uuid
  ) returning id into v_cert_line_id;

  insert into _tb_vars (k, v) values ('rep_id', v_rep_id::text), ('cert_line_id', v_cert_line_id::text);
end $$;

-- Reviewer attempts to withdraw-and-replace certificate directly while under_review -> blocked!
select set_config('request.jwt.claims', '{"sub":"b1000000-0000-0000-0000-000000000035","role":"int_surveyor"}', true);
set local role int_surveyor;

select throws_ok(
  format($$select api.job_certificate_line_withdraw_and_replace(%L::uuid, 'Reviewer trying to edit')$$, (select v from _tb_vars where k = 'cert_line_id')),
  '22023',
  null,
  'R-19: cannot withdraw-and-replace locked certificate while report is under_review'
);

-- Reviewer returns report with mandatory review comments
select lives_ok(
  format($$select api.job_report_review(%L::uuid, 1, 'request_revision', 'Wrong expiry date', 'Please correct SC expiry date to 2029-12-31 and resubmit')$$, (select v from _tb_vars where k = 'rep_id')),
  'R-19: reviewer returns report to surveyor with review comments'
);

reset role;
select is(
  (select last_review_comments from survey.job_report where id = (select v::uuid from _tb_vars where k = 'rep_id')),
  'Please correct SC expiry date to 2029-12-31 and resubmit',
  'R-19: last_review_comments persisted on survey.job_report'
);

-- Reviewer STILL cannot call withdraw-and-replace even after returning to onboard_approved
select set_config('request.jwt.claims', '{"sub":"b1000000-0000-0000-0000-000000000035","role":"int_surveyor"}', true);
set local role int_surveyor;

select throws_ok(
  format($$select api.job_certificate_line_withdraw_and_replace(%L::uuid, 'Reviewer still cannot edit')$$, (select v from _tb_vars where k = 'cert_line_id')),
  '42501',
  'reviewer_cannot_modify_report_content',
  'R-19: designated reviewer is strictly forbidden from modifying certificate content'
);

-- Lead surveyor CAN now withdraw-and-replace in onboard_approved and prepare for resubmission
reset role;
select set_config('request.jwt.claims', '{"sub":"b1000000-0000-0000-0000-000000000034","role":"int_surveyor"}', true);
set local role int_surveyor;

select lives_ok(
  format($$select api.job_certificate_line_withdraw_and_replace(%L::uuid, 'Corrected expiry per reviewer comment', null, null, null, null, null, null, '2029-12-31'::date, null)$$, (select v from _tb_vars where k = 'cert_line_id')),
  'R-19: lead surveyor can withdraw-and-replace locked certificate after return to onboard_approved'
);

select * from finish();
rollback;
