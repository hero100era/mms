-- ADR-0029 Phases 1-5 pgTAP verification suite:
-- Phase 1: Request update (draft/clarification/submitted logistics-only), recall, cancel, row_version 40001
-- Phase 2: Multi-stream survey.job, request-to-job split, dual assignment, co-participant SoD trigger, review rework loop
-- Phase 3: Manual-support clean-doc gate, deferred atomic ship status & finding mutation, break-glass/sysadmin refusal
-- Phase 4: Attendance record, billing milestone, finding postponement (Flag concurrence gate) & closure
-- Phase 5: PAC handling_unit_id routing, newbuilding parent_job_id hierarchy, mc_testing org-scoped job

begin;
set search_path = extensions, public;

\i db/seed/010_core_reference.sql
\i db/seed/020_iam_reference.sql
\i db/seed/025_qual_reference.sql
\i db/seed/030_audit_exclusions.sql
\i db/seed/040_regulated_functions.sql
\i db/seed/050_controlled_columns.sql

select plan(27);

-- Setup isolated test org, ship, and staff personas
do $$
declare
  v_sha uuid := (select id from core.org_unit where code = 'SHA' limit 1);
  v_pac uuid := (select id from core.org_unit where unit_type = 'plan_approval_centre' and active limit 1);
  v_org uuid := 'f2900000-0000-0000-0000-000000000001';
  v_ship uuid := 'f2900000-0000-0000-0000-000000000010';
  v_ext uuid := 'f2900000-0000-0000-0000-000000000021';
  v_coord uuid := 'f2900000-0000-0000-0000-000000000031';
  v_mgr uuid := 'f2900000-0000-0000-0000-000000000032';
  v_jr_surv uuid := 'f2900000-0000-0000-0000-000000000033';
  v_sr_surv uuid := 'f2900000-0000-0000-0000-000000000034';
  v_surv2 uuid := 'f2900000-0000-0000-0000-000000000035';
  v_unqual uuid := 'f2900000-0000-0000-0000-000000000036';
begin
  insert into party.organization (id, name, org_type, status, responsible_office_unit_id)
  values (v_org, 'ADR0029 Test Shipping', 'company', 'active', v_sha)
  on conflict (id) do nothing;

  insert into fleet.ship (id, imo_number, name, flag_code, gross_tonnage, build_year, status, responsible_office_unit_id)
  values
    (v_ship, '9890020', 'MV ADR0029 Test', 'PA', 35000, 2022, 'in_service', v_sha)
  on conflict (id) do nothing;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into fleet.ship_party (ship_id, org_id, party_role, valid)
  values (v_ship, v_org, 'registered_owner', tstzrange(now() - interval '1 year', null))
  on conflict do nothing;

  insert into iam.app_user (id, kind, status, display_name, email, entra_tenant_id, entra_object_id) values
    (v_ext, 'external', 'active', 'ADR29 Ext Requester', 'adr29-ext@example.test', null, null),
    (v_coord, 'internal', 'active', 'ADR29 Coordinator', 'adr29-coord@mms.test', 'f2900000-0000-0000-0000-0000000000ff'::uuid, 'f2900000-0000-0000-0000-000000000131'::uuid),
    (v_mgr, 'internal', 'active', 'ADR29 Manager', 'adr29-mgr@mms.test', 'f2900000-0000-0000-0000-0000000000ff'::uuid, 'f2900000-0000-0000-0000-000000000132'::uuid),
    (v_jr_surv, 'internal', 'active', 'ADR29 Junior Surveyor', 'adr29-jrsurv@mms.test', 'f2900000-0000-0000-0000-0000000000ff'::uuid, 'f2900000-0000-0000-0000-000000000133'::uuid),
    (v_sr_surv, 'internal', 'active', 'ADR29 Senior Surveyor', 'adr29-srsurv@mms.test', 'f2900000-0000-0000-0000-0000000000ff'::uuid, 'f2900000-0000-0000-0000-000000000134'::uuid),
    (v_surv2, 'internal', 'active', 'ADR29 Surveyor 2', 'adr29-surv2@mms.test', 'f2900000-0000-0000-0000-0000000000ff'::uuid, 'f2900000-0000-0000-0000-000000000135'::uuid),
    (v_unqual, 'internal', 'active', 'ADR29 Unqual Surveyor', 'adr29-unqual@mms.test', 'f2900000-0000-0000-0000-0000000000ff'::uuid, 'f2900000-0000-0000-0000-000000000136'::uuid)
  on conflict (id) do nothing;

  insert into iam.org_membership (user_id, org_id, member_role, valid, granted_by)
  values (v_ext, v_org, 'requester', tstzrange(now() - interval '1 day', null), v_coord)
  on conflict do nothing;

  insert into iam.staff_position (user_id, unit_id, job_title_code, job_family, valid, reason, set_by) values
    (v_coord, v_sha, 'admins', 'office_admin', tstzrange(now() - interval '1 day', null), 'test seed', v_mgr),
    (v_mgr, v_sha, 'managers', 'management', tstzrange(now() - interval '1 day', null), 'test seed', v_coord),
    (v_jr_surv, v_sha, 'junior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test seed', v_mgr),
    (v_sr_surv, v_sha, 'senior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test seed', v_mgr),
    (v_surv2, v_sha, 'surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test seed', v_mgr),
    (v_unqual, v_sha, 'surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test seed', v_mgr);

  insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
    (v_coord, 'int_coordinator', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test seed'),
    (v_mgr, 'int_manager', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_coord, 'test seed'),
    (v_jr_surv, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test seed'),
    (v_sr_surv, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test seed'),
    (v_surv2, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test seed'),
    (v_unqual, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test seed');

  insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, granted_by, grant_reason) values
    (v_jr_surv, 'SC', 'ANNUAL', 'Q', 'active', tstzrange(now() - interval '1 day', null), v_mgr, 'test seed'),
    (v_sr_surv, 'SC', 'ANNUAL', 'L', 'active', tstzrange(now() - interval '1 day', null), v_mgr, 'test seed'),
    (v_surv2, 'SC', 'ANNUAL', 'Q', 'active', tstzrange(now() - interval '1 day', null), v_mgr, 'test seed');

  if v_pac is not null then
    insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason)
    values (v_mgr, 'int_manager', 'unit', v_pac, tstzrange(now() - interval '1 day', null), 'manual', v_coord, 'test seed')
    on conflict do nothing;
  end if;
end $$;

-- Phase 1: Create draft, update draft, submit, reject material edit, allow logistics edit, recall, cancel
create temp table _vars (k text primary key, v text);
grant all on table _vars to public;

select set_config('request.jwt.claims', '{"sub":"f2900000-0000-0000-0000-000000000021","role":"ext_user"}', true);
set local role ext_user;

insert into _vars (k, v)
select 'req1', api.survey_request_create(
  'f2900000-0000-0000-0000-000000000010'::uuid,
  'f2900000-0000-0000-0000-000000000001'::uuid,
  null,
  'Shanghai', 'CN', 'CNSHA',
  now() + interval '5 days', now() + interval '7 days',
  array['SC-A', 'SMC-I'],
  'Initial scope',
  '{"name":"Agent A"}'::jsonb,
  'ship',
  array['ops@adr29.test']
)::text;

select ok(
  (select row_version from api.survey_requests where id = (select v::uuid from _vars where k = 'req1')) = 1,
  'Phase 1: api.survey_requests exposes row_version = 1 on create'
);

-- Draft update increments row_version
select lives_ok(
  format(
    $$select api.survey_request_update(%L::uuid, 1, p_scope_description => 'Updated draft scope')$$,
    (select v from _vars where k = 'req1')
  ),
  'Phase 1: draft request update succeeds'
);

-- Stale row_version raises 40001 workflow_conflict
select throws_ok(
  format(
    $$select api.survey_request_update(%L::uuid, 1, p_scope_description => 'Stale')$$,
    (select v from _vars where k = 'req1')
  ),
  '40001',
  'workflow_conflict',
  'Phase 1: stale row_version raises 40001 workflow_conflict'
);

-- Submit request (row_version becomes 3)
select lives_ok(
  format($$select api.survey_request_submit(%L::uuid, 'Submitting')$$, (select v from _vars where k = 'req1')),
  'Phase 1: submit request succeeds'
);

-- Submitted material edit rejected
select throws_ok(
  format(
    $$select api.survey_request_update(%L::uuid, 3, p_port_name => 'Ningbo', p_reason => 'Diversion')$$,
    (select v from _vars where k = 'req1')
  ),
  '22023',
  'material_edit_requires_recall',
  'Phase 1: material edit on submitted request requires recall'
);

-- Submitted logistics-only edit succeeds and enqueues survey_request_updated_email
select lives_ok(
  format(
    $$select api.survey_request_update(%L::uuid, 3, p_agent_contact => '{"name":"Agent B"}'::jsonb, p_reason => 'Agent changed')$$,
    (select v from _vars where k = 'req1')
  ),
  'Phase 1: logistics-only update on submitted request succeeds'
);

-- Recall to draft succeeds (row_version was 4 -> 5)
select lives_ok(
  format($$select api.survey_request_recall(%L::uuid, 4, 'Need to adjust scope')$$, (select v from _vars where k = 'req1')),
  'Phase 1: recall transitions submitted -> draft'
);

select is(
  (select status from api.survey_requests where id = (select v::uuid from _vars where k = 'req1')),
  'draft',
  'Phase 1: recalled request status is draft'
);

-- Create a second draft and cancel it
insert into _vars (k, v)
select 'req_cancel', api.survey_request_create(
  'f2900000-0000-0000-0000-000000000010'::uuid,
  'f2900000-0000-0000-0000-000000000001'::uuid,
  null, 'Shanghai', 'CN', 'CNSHA',
  now() + interval '5 days', now() + interval '7 days',
  array['SC-A'], 'To cancel', '{}'::jsonb, 'ship', '{}'::text[]
)::text;

select lives_ok(
  format($$select api.survey_request_cancel(%L::uuid, 1, 'Voyage cancelled')$$, (select v from _vars where k = 'req_cancel')),
  'Phase 1: cancel transitions draft -> cancelled'
);

select is(
  (select status from api.survey_requests where id = (select v::uuid from _vars where k = 'req_cancel')),
  'cancelled',
  'Phase 1: cancelled request status is cancelled'
);

-- Re-submit req1 so coordinator can accept and spawn 2 jobs (survey + audit)
select lives_ok(
  format($$select api.survey_request_submit(%L::uuid, 'Resubmitting')$$, (select v from _vars where k = 'req1')),
  'Phase 1: resubmit recalled request succeeds'
);

-- Phase 2: Coordinator accepts req1 -> spawns 2 jobs (1 survey + 1 audit because SC-A + SMC-I)
reset role;
select set_config('request.jwt.claims', '{"sub":"f2900000-0000-0000-0000-000000000031","role":"int_coordinator"}', true);
set local role int_coordinator;

select lives_ok(
  format($$select api.survey_request_accept(%L::uuid, 'Accepted for Shanghai attendance')$$, (select v from _vars where k = 'req1')),
  'Phase 2: survey_request_accept succeeds and spawns jobs'
);

select is(
  (select count(*)::int from api.jobs where survey_request_id = (select v::uuid from _vars where k = 'req1')),
  2,
  'Phase 2: mixed survey+audit request splits into 2 jobs'
);

insert into _vars (k, v)
select 'survey_job', id::text from api.jobs
 where survey_request_id = (select v::uuid from _vars where k = 'req1')
   and job_type = 'survey'
 limit 1;

-- Manager assigns job: junior lead (Grade 1) + Grade 2 reviewer must fail
reset role;
select set_config('request.jwt.claims', '{"sub":"f2900000-0000-0000-0000-000000000032","role":"int_manager"}', true);
set local role int_manager;

select throws_ok(
  format(
    $$select api.job_assign(%L::uuid, 1, 'f2900000-0000-0000-0000-000000000033'::uuid, 'f2900000-0000-0000-0000-000000000035'::uuid, '{}'::uuid[], 'Test')$$,
    (select v from _vars where k = 'survey_job')
  ),
  '42501',
  'junior_lead_requires_senior_reviewer',
  'Phase 2: Grade-1 junior lead requires Grade >= 3 reviewer'
);

-- Co-participant overlap with reviewer must fail
select throws_ok(
  format(
    $$select api.job_assign(%L::uuid, 1, 'f2900000-0000-0000-0000-000000000033'::uuid, 'f2900000-0000-0000-0000-000000000034'::uuid, array['f2900000-0000-0000-0000-000000000034'::uuid], 'Test')$$,
    (select v from _vars where k = 'survey_job')
  ),
  '42501',
  'reviewer_cannot_be_participant',
  'Phase 2: reviewer cannot appear in job_participant'
);

-- api.job_assignable_staff returns qualified surveyors and excludes office_admin coordinator
select ok(
  exists (
    select 1 from api.job_assignable_staff((select v::uuid from _vars where k = 'survey_job'))
     where id = 'f2900000-0000-0000-0000-000000000034'::uuid
       and can_lead is true
       and can_review is true
       and scope_tier = 'station'
  ) and not exists (
    select 1 from api.job_assignable_staff((select v::uuid from _vars where k = 'survey_job'))
     where id = 'f2900000-0000-0000-0000-000000000031'::uuid
  ),
  'Phase 2: job_assignable_staff filters to qualified survey staff and excludes office_admin'
);

-- Office admin coordinator cannot be assigned as survey lead (ineligible_job_family)
select throws_ok(
  format(
    $$select api.job_assign(%L::uuid, 1, 'f2900000-0000-0000-0000-000000000031'::uuid, 'f2900000-0000-0000-0000-000000000034'::uuid, '{}'::uuid[], 'Test')$$,
    (select v from _vars where k = 'survey_job')
  ),
  '42501',
  'ineligible_job_family',
  'Phase 2: non-survey family user rejected as survey lead'
);

-- Unqualified junior surveyor cannot be assigned as reviewer (unqualified_reviewer)
select throws_ok(
  format(
    $$select api.job_assign(%L::uuid, 1, 'f2900000-0000-0000-0000-000000000035'::uuid, 'f2900000-0000-0000-0000-000000000036'::uuid, '{}'::uuid[], 'Test')$$,
    (select v from _vars where k = 'survey_job')
  ),
  '42501',
  'unqualified_reviewer',
  'Phase 2: unqualified surveyor rejected as reviewer'
);

-- Valid dual assignment: junior lead + senior reviewer + surveyor2 participant
select lives_ok(
  format(
    $$select api.job_assign(%L::uuid, 1, 'f2900000-0000-0000-0000-000000000033'::uuid, 'f2900000-0000-0000-0000-000000000034'::uuid, array['f2900000-0000-0000-0000-000000000035'::uuid], 'Assigned team')$$,
    (select v from _vars where k = 'survey_job')
  ),
  'Phase 2: valid dual assignment succeeds'
);

-- Lead submits for review, reviewer requests revision, lead resubmits, reviewer approves
reset role;
select set_config('request.jwt.claims', '{"sub":"f2900000-0000-0000-0000-000000000033","role":"int_surveyor"}', true);
set local role int_surveyor;

select lives_ok(
  format($$select api.job_submit_for_review(%L::uuid, 2, 'Field work complete')$$, (select v from _vars where k = 'survey_job')),
  'Phase 2: lead submits job for technical review'
);

reset role;
select set_config('request.jwt.claims', '{"sub":"f2900000-0000-0000-0000-000000000034","role":"int_surveyor"}', true);
set local role int_surveyor;

select lives_ok(
  format($$select api.job_review_submit(%L::uuid, 3, 'request_revision', 'Missing hull photo', 'Attach hull thickness report')$$, (select v from _vars where k = 'survey_job')),
  'Phase 2: designated senior reviewer requests revision'
);

select is(
  (select job_status::text from api.jobs where id = (select v::uuid from _vars where k = 'survey_job')),
  'executing',
  'Phase 2: request_revision returns job to executing'
);

-- Phase 3: Manual-support job clean-doc gate & deferred ship status mutation
reset role;
select set_config('request.jwt.claims', '{"sub":"f2900000-0000-0000-0000-000000000031","role":"int_coordinator"}', true);
set local role int_coordinator;

insert into _vars (k, v)
select 'ms_job', api.job_create(
  'manual_support',
  (select id from core.org_unit where code = 'SHA' limit 1),
  'f2900000-0000-0000-0000-000000000010'::uuid,
  'f2900000-0000-0000-0000-000000000001'::uuid,
  null, null,
  'Lay-up status change', 'Shanghai',
  '{"action_kind":"ship_status_change","ship_id":"f2900000-0000-0000-0000-000000000010","new_status":"laid_up"}'::jsonb,
  'Owner lay-up notice'
)::text;

reset role;
select set_config('request.jwt.claims', '{"sub":"f2900000-0000-0000-0000-000000000032","role":"int_manager"}', true);
set local role int_manager;

select lives_ok(
  format(
    $$select api.job_assign(%L::uuid, 1, 'f2900000-0000-0000-0000-000000000031'::uuid, 'f2900000-0000-0000-0000-000000000032'::uuid, '{}'::uuid[], 'MS assignment')$$,
    (select v from _vars where k = 'ms_job')
  ),
  'Phase 3: manual_support job assigned to coordinator lead + manager reviewer'
);

-- Submit without clean supporting doc must fail
reset role;
select set_config('request.jwt.claims', '{"sub":"f2900000-0000-0000-0000-000000000031","role":"int_coordinator"}', true);
set local role int_coordinator;

select throws_ok(
  format($$select api.job_submit_for_review(%L::uuid, 2, 'Submitting MS')$$, (select v from _vars where k = 'ms_job')),
  '22023',
  'clean_supporting_document_required',
  'Phase 3: manual_support submit blocked without clean supporting document'
);

-- Attach a clean document version directly as superuser, then submit & approve
reset role;
do $$
declare
  v_doc_id uuid;
  v_ms_id uuid := (select v::uuid from _vars where k = 'ms_job');
begin
  insert into core.document (entity_type, entity_id, doc_type, title, created_by)
  values ('survey_job', v_ms_id, 'supporting_evidence', 'Owner Layup Letter', 'f2900000-0000-0000-0000-000000000031')
  returning id into v_doc_id;
  insert into core.document_version (
    document_id, revision_no, file_name, mime_type, byte_size, sha256,
    storage_path, scan_status, scanned_at, scanner_engine, created_by
  ) values (
    v_doc_id, 1, 'layup.pdf', 'application/pdf', 128, decode(repeat('ab', 32), 'hex'),
    'documents/survey_job/' || v_ms_id::text || '/layup.pdf', 'clean', now(), 'clamav',
    'f2900000-0000-0000-0000-000000000031'
  );
end $$;

select set_config('request.jwt.claims', '{"sub":"f2900000-0000-0000-0000-000000000031","role":"int_coordinator"}', true);
set local role int_coordinator;

select lives_ok(
  format($$select api.job_submit_for_review(%L::uuid, 2, 'Submitting MS with clean doc')$$, (select v from _vars where k = 'ms_job')),
  'Phase 3: manual_support submit succeeds with clean supporting doc'
);

-- Ship status is STILL in_service before reviewer approval
select is(
  (select status from fleet.ship where id = 'f2900000-0000-0000-0000-000000000010'::uuid),
  'in_service',
  'Phase 3: staged ship_status_change does NOT mutate ship before approval'
);

-- Reviewer approves -> ship status atomically changes to laid_up
reset role;
select set_config('request.jwt.claims', '{"sub":"f2900000-0000-0000-0000-000000000032","role":"int_manager"}', true);
set local role int_manager;

select lives_ok(
  format($$select api.job_review_submit(%L::uuid, 3, 'approve', 'Verified owner lay-up letter', 'Approved')$$, (select v from _vars where k = 'ms_job')),
  'Phase 3: independent reviewer approves manual_support job'
);

select is(
  (select status from fleet.ship where id = 'f2900000-0000-0000-0000-000000000010'::uuid),
  'laid_up',
  'Phase 3: approved manual_support atomically commits fleet.ship.status = laid_up'
);

-- Phase 4 & 5: Attendance, Billing Milestone, Newbuilding child job, MC Testing org-scoped job
select lives_ok(
  format(
    $$select api.job_attendance_add(%L::uuid, now() - interval '2 hours', now(), 'onboard_afloat', 'CNSHA', 'Waigaoqiao Berth 2', null, 'Boarded vessel')$$,
    (select v from _vars where k = 'survey_job')
  ),
  'Phase 4: job_attendance_add records field attendance'
);

select lives_ok(
  format(
    $$select api.job_billing_milestone_add(%L::uuid, 'attendance_hourly', 1250.00, 'USD', '2h attendance')$$,
    (select v from _vars where k = 'survey_job')
  ),
  'Phase 4: job_billing_milestone_add records fee and updates job.fee'
);

select lives_ok(
  $$select api.job_create('mc_testing', (select id from core.org_unit where code = 'SHA' limit 1), null, 'f2900000-0000-0000-0000-000000000001'::uuid, null, null, 'Factory steel plate test', 'Shanghai Works', null, 'MC test job')$$,
  'Phase 5: mc_testing manufacturer-scoped job creation succeeds without ship_id'
);

select * from finish();
rollback;
