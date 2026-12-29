-- pgTAP test suite for direct local-office job linking to approved class admission assessments
-- Covers:
--   1. Approved class admission assessment (survey_request_id IS NULL) starts with linked_job_id IS NULL
--   2. Direct local-office job adding OCC-TOCA & OCC-COF via api.job_report_survey_line_upsert auto-links matching requirements
--   3. api.class_admission_assessments exposes linked_job_id, linked_job_status, linked_report_id, linked_report_status
--   4. api.class_admission_gate_status recognizes the direct job report (hasAdmission = true)
--   5. Removing a draft survey line via api.job_report_survey_line_remove unlinks linked_survey_line_id and reverts status to 'open'

begin;
set search_path = extensions, public;

select plan(9);

create temp table _ctx (
  org_id uuid,
  ship_id uuid,
  office_id uuid,
  coord_id uuid,
  mgr_id uuid,
  surv_id uuid,
  adm_id uuid,
  job_id uuid,
  report_id uuid,
  toca_line_id uuid,
  cof_line_id uuid
);
grant all on _ctx to public;

do $$
declare
  v_org uuid := 'f5900000-0000-0000-0000-000000000001';
  v_ship uuid := 'f5900000-0000-0000-0000-000000000010';
  v_office uuid;
  v_coord uuid := 'f5900000-0000-0000-0000-000000000031';
  v_mgr uuid := 'f5900000-0000-0000-0000-000000000032';
  v_surv uuid := 'f5900000-0000-0000-0000-000000000033';
begin
  select id into v_office from core.org_unit where code = 'SHA' limit 1;

  insert into party.organization (id, name, org_type, responsible_office_unit_id, status)
  values (v_org, 'Direct TOCA Test Owner', 'company', v_office, 'active')
  on conflict (id) do nothing;

  insert into fleet.ship (
    id, imo_number, name, flag_code, type_mms, status, responsible_office_unit_id,
    gross_tonnage, build_date, keel_laid_date, classed_by
  ) values (
    v_ship, '9899123', 'MV DIRECT TOCA TEST', 'PA', 'BC', 'in_service', v_office,
    25000, date '2018-06-01', date '2017-01-15', 'LR'
  ) on conflict (id) do nothing;

  insert into fleet.ship_party (ship_id, org_id, party_role, valid)
  values (v_ship, v_org, 'registered_owner', tstzrange(now() - interval '1 day', null))
  on conflict do nothing;

  insert into iam.app_user (id, kind, status, display_name, email, entra_tenant_id, entra_object_id) values
    (v_coord, 'internal', 'active', 'TOCA Coord', 'toca-coord@mms.test', 'f5900000-0000-0000-0000-0000000000ff'::uuid, 'f5900000-0000-0000-0000-000000000131'::uuid),
    (v_mgr,   'internal', 'active', 'TOCA Mgr',   'toca-mgr@mms.test',   'f5900000-0000-0000-0000-0000000000ff'::uuid, 'f5900000-0000-0000-0000-000000000132'::uuid),
    (v_surv,  'internal', 'active', 'TOCA Surv',  'toca-surv@mms.test',  'f5900000-0000-0000-0000-0000000000ff'::uuid, 'f5900000-0000-0000-0000-000000000133'::uuid)
  on conflict (id) do nothing;

  insert into iam.staff_position (user_id, unit_id, job_title_code, job_family, valid, reason, set_by) values
    (v_coord, v_office, 'senior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test-toca', v_mgr),
    (v_mgr,   v_office, 'managers',     'management', tstzrange(now() - interval '1 day', null), 'test-toca', v_surv),
    (v_surv,  v_office, 'senior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test-toca', v_mgr);

  insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
    (v_coord, 'int_coordinator', 'unit', v_office, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test-toca'),
    (v_mgr,   'int_manager',     'unit', v_office, tstzrange(now() - interval '1 day', null), 'manual', v_surv, 'test-toca'),
    (v_surv,  'int_surveyor',    'unit', v_office, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test-toca');

  insert into qual.staff_qualification (user_id, qualification_code, valid, granted_by, grant_reason) values
    (v_surv, 'scope.hull_machinery', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_mgr, 'test-toca'),
    (v_surv, 'survey.report.release', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_mgr, 'test-toca'),
    (v_coord, 'scope.hull_machinery', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_mgr, 'test-toca'),
    (v_coord, 'mts.report.technical_review', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_mgr, 'test-toca'),
    (v_coord, 'survey.report.release', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_mgr, 'test-toca'),
    (v_coord, 'survey.report.countersign', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_mgr, 'test-toca'),
    (v_mgr,  'mts.report.technical_review', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_surv, 'test-toca'),
    (v_mgr,  'survey.report.release', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_surv, 'test-toca');

  insert into _ctx (org_id, ship_id, office_id, coord_id, mgr_id, surv_id)
  values (v_org, v_ship, v_office, v_coord, v_mgr, v_surv);
end $$;

-- 1. Coordinator creates & submits TOCA + PR28 COF admission scope
select set_config('request.jwt.claims', '{"sub":"f5900000-0000-0000-0000-000000000031","role":"int_coordinator"}', true);
set local role int_coordinator;

do $$
declare
  v_adm uuid;
begin
  v_adm := api.class_admission_create(
    p_ship_id => (select ship_id from _ctx),
    p_inputs => jsonb_build_object(
      'request_received_date', current_date::text,
      'previous_society', 'LR',
      'previous_class_status', 'active',
      'proposed_flag_code', 'LR'
    ),
    p_reason => 'Create TOCA+COF scope'
  );
  perform api.class_admission_submit(v_adm, 1, 'Submit TOCA+COF scope');
  update _ctx set adm_id = v_adm;
end $$;

reset role;

-- 2. Manager approves admission scope (four-eyes)
select set_config('request.jwt.claims', '{"sub":"f5900000-0000-0000-0000-000000000032","role":"int_manager"}', true);
set local role int_manager;

select lives_ok(
  $$ select api.class_admission_approve_scope((select adm_id from _ctx), 2, 'HO approves TOCA+COF scope') $$,
  '1. HO manager approves class admission scope'
);

select is(
  (select linked_job_id from api.class_admission_assessments where id = (select adm_id from _ctx)),
  null::uuid,
  '2. Approved admission assessment has NULL linked_job_id before any request or direct job'
);

-- 3. Local office creates a direct job (no survey_request_id), assigns surveyor, starts executing
do $$
declare
  v_job uuid;
  v_rep uuid;
begin
  v_job := api.job_create(
    p_job_type => 'survey',
    p_office_unit_id => (select office_id from _ctx),
    p_ship_id => (select ship_id from _ctx),
    p_org_id => (select org_id from _ctx),
    p_description => 'Local office direct TOCA+COF job',
    p_location => 'Shanghai'
  );
  perform api.job_assign(p_job_id => v_job, p_expected_row_version => 1, p_lead_user_id => (select surv_id from _ctx), p_reviewer_user_id => (select coord_id from _ctx), p_reason => 'Assign surveyor');
  perform api.job_start(p_job_id => v_job, p_expected_row_version => 2, p_reason => 'Start execution');
  select id into v_rep from survey.job_report where job_id = v_job order by revision_no desc limit 1;
  update _ctx set job_id = v_job, report_id = v_rep;
end $$;

reset role;

-- 4. Surveyor adds OCC-TOCA and OCC-COF survey lines directly to the executing job
select set_config('request.jwt.claims', '{"sub":"f5900000-0000-0000-0000-000000000033","role":"int_surveyor"}', true);
set local role int_surveyor;

do $$
declare
  v_toca_cat int;
  v_cof_cat int;
  v_toca_line uuid;
  v_cof_line uuid;
begin
  select id into v_toca_cat from core.survey_audit_catalog where code = 'OCC-TOCA' limit 1;
  select id into v_cof_cat from core.survey_audit_catalog where code = 'OCC-COF' limit 1;

  v_toca_line := api.job_report_survey_line_upsert(
    p_job_id => (select job_id from _ctx),
    p_survey_catalog_id => v_toca_cat,
    p_description => 'Transfer of Class Survey'
  );
  v_cof_line := api.job_report_survey_line_upsert(
    p_job_id => (select job_id from _ctx),
    p_survey_catalog_id => v_cof_cat,
    p_description => 'Change of Flag Survey'
  );
  update _ctx set toca_line_id = v_toca_line, cof_line_id = v_cof_line;
end $$;

select ok(
  exists (
    select 1
      from survey.class_admission_requirement r
     where r.assessment_id = (select adm_id from _ctx)
       and r.linked_survey_line_id = (select toca_line_id from _ctx)
       and r.status = 'in_progress'
  ),
  '3. Adding OCC-TOCA survey line auto-links TOCA admission requirements and moves them to in_progress'
);

select ok(
  exists (
    select 1
      from survey.class_admission_requirement r
     where r.assessment_id = (select adm_id from _ctx)
       and r.linked_survey_line_id = (select cof_line_id from _ctx)
       and r.status = 'in_progress'
  ),
  '4. Adding OCC-COF survey line auto-links COF admission requirements and moves them to in_progress'
);

select is(
  (select linked_job_id from api.class_admission_assessments where id = (select adm_id from _ctx)),
  (select job_id from _ctx),
  '5. api.class_admission_assessments exposes direct local-office linked_job_id even when survey_request_id is NULL'
);

select is(
  (select linked_job_status from api.class_admission_assessments where id = (select adm_id from _ctx)),
  'executing',
  '6. api.class_admission_assessments exposes live linked_job_status = executing'
);

select is(
  (select (api.class_admission_gate_status((select report_id from _ctx)) ->> 'hasAdmission')::boolean),
  true,
  '7. api.class_admission_gate_status detects the approved admission on the direct local-office job report'
);

-- 5. Removing untouched OCC-COF draft survey line unlinks requirement and reverts status to open
select lives_ok(
  $$ select api.job_report_survey_line_remove((select cof_line_id from _ctx)) $$,
  '8. Removing untouched draft OCC-COF survey line succeeds and cleanly unlinks requirement'
);

select ok(
  exists (
    select 1
      from survey.class_admission_requirement r
      join core.survey_audit_catalog c on c.id = r.survey_catalog_id
     where r.assessment_id = (select adm_id from _ctx)
       and c.code = 'OCC-COF'
       and r.linked_survey_line_id is null
       and r.status = 'open'
  ),
  '9. Removed OCC-COF survey line unlinks requirement and reverts status to open'
);

select finish();
rollback;
