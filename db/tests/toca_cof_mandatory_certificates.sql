-- pgTAP test: TOCA + Change of Flag mandatory certificate enforcement & ITC 1969 Art. 10(3) TM registration (REG)
begin;
set search_path = extensions, public;
select plan(13);

create temp table _tcm (k text primary key, v text) on commit drop;
grant all on _tcm to public;

-- 1-3. Reference seed verification: RI = Reissued, REG = Registered, FLAG society exists
select is(
  (select name from core.certificate_action where code = 'RI'),
  'Reissued',
  '1. core.certificate_action RI is labeled Reissued'
);
select is(
  (select name from core.certificate_action where code = 'REG'),
  'Registered',
  '2. core.certificate_action REG is seeded as Registered'
);
select ok(
  exists (select 1 from core.classification_society where code = 'FLAG'),
  '3. core.classification_society includes FLAG for Flag Administration direct issuers'
);

-- Setup: vessel, HO TOCA assessment (PR1A + PR28 with LL and TM), approved scope, job + report
do $$
declare
  v_org uuid := 'f5910000-0000-0000-0000-000000000001';
  v_ship uuid := 'f5910000-0000-0000-0000-000000000010';
  v_office uuid;
  v_coord uuid := 'f5910000-0000-0000-0000-000000000031';
  v_mgr uuid := 'f5910000-0000-0000-0000-000000000032';
  v_surv uuid := 'f5910000-0000-0000-0000-000000000033';
  v_adm_id uuid;
  v_job_id uuid;
  v_rep_id uuid;
  v_toca_cat_id integer;
  v_cof_cat_id integer;
  v_ill_cat_id integer;
  v_cl_cat_id integer;
begin
  select id into v_office from core.org_unit where code = 'SHA' limit 1;
  select id into v_toca_cat_id from core.survey_audit_catalog where code = 'OCC-TOCA' limit 1;
  select id into v_cof_cat_id from core.survey_audit_catalog where code = 'OCC-COF' limit 1;
  select id into v_ill_cat_id from core.survey_audit_catalog where certificate_type_code = 'LL' limit 1;
  select id into v_cl_cat_id from core.survey_audit_catalog where certificate_type_code = 'CL' limit 1;

  insert into party.organization (id, name, org_type, responsible_office_unit_id, status)
  values (v_org, 'TOCA COF Cert Test Owner', 'company', v_office, 'active')
  on conflict (id) do nothing;

  insert into fleet.ship (
    id, imo_number, name, flag_code, type_mms, status, responsible_office_unit_id,
    gross_tonnage, build_date, keel_laid_date, classed_by
  ) values (
    v_ship, '9899456', 'MV TOCA COF TEST', 'PA', 'BC', 'in_service', v_office,
    32000, date '2019-06-01', date '2018-01-15', 'LR'
  ) on conflict (id) do nothing;

  insert into fleet.ship_party (ship_id, org_id, party_role, valid)
  values (v_ship, v_org, 'registered_owner', tstzrange(now() - interval '1 day', null))
  on conflict do nothing;

  insert into iam.app_user (id, kind, status, display_name, email, entra_tenant_id, entra_object_id) values
    (v_coord, 'internal', 'active', 'TCM Coord', 'tcm-coord@mms.test', 'f5910000-0000-0000-0000-0000000000ff'::uuid, 'f5910000-0000-0000-0000-000000000131'::uuid),
    (v_mgr,   'internal', 'active', 'TCM Mgr',   'tcm-mgr@mms.test',   'f5910000-0000-0000-0000-0000000000ff'::uuid, 'f5910000-0000-0000-0000-000000000132'::uuid),
    (v_surv,  'internal', 'active', 'TCM Surv',  'tcm-surv@mms.test',  'f5910000-0000-0000-0000-0000000000ff'::uuid, 'f5910000-0000-0000-0000-000000000133'::uuid)
  on conflict (id) do nothing;

  insert into iam.staff_position (user_id, unit_id, job_title_code, job_family, valid, reason, set_by) values
    (v_coord, v_office, 'senior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test-tcm', v_mgr),
    (v_mgr,   v_office, 'managers',         'management', tstzrange(now() - interval '1 day', null), 'test-tcm', v_surv),
    (v_surv,  v_office, 'senior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test-tcm', v_mgr);

  insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
    (v_coord, 'int_coordinator', 'unit', v_office, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test-tcm'),
    (v_mgr,   'int_manager',     'unit', v_office, tstzrange(now() - interval '1 day', null), 'manual', v_surv, 'test-tcm'),
    (v_surv,  'int_surveyor',    'unit', v_office, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test-tcm');

  insert into qual.staff_qualification (user_id, qualification_code, valid, granted_by, grant_reason) values
    (v_surv,  'scope.hull_machinery', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_mgr, 'test-tcm'),
    (v_surv,  'survey.report.release', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_mgr, 'test-tcm'),
    (v_coord, 'scope.hull_machinery', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_mgr, 'test-tcm'),
    (v_coord, 'survey.report.release', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_mgr, 'test-tcm'),
    (v_coord, 'survey.report.countersign', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_mgr, 'test-tcm'),
    (v_mgr,   'mts.report.technical_review', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_surv, 'test-tcm'),
    (v_mgr,   'survey.report.release', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_surv, 'test-tcm');

  -- Ensure LR delegation instrument is active with full authorization for LL and TM
  update core.ro_delegation_instrument set status = 'active', approved_by = v_mgr, approved_at = now() where flag_code = 'LR';


  -- Create & submit PR1A + PR28 admission assessment as coordinator
  perform set_config('request.jwt.claims', json_build_object('sub', v_coord, 'role', 'int_coordinator')::text, true);

  v_adm_id := api.class_admission_create(
    p_ship_id => v_ship,
    p_inputs => jsonb_build_object(
      'request_received_date', current_date::text,
      'previous_society', 'LR',
      'previous_class_status', 'active',
      'proposed_flag_code', 'LR',
      'statutory_certificates', jsonb_build_array(
        jsonb_build_object('cert_code', 'LL', 'expiry_date', (current_date + interval '2 years')::date::text, 'old_flag_convention_party', true, 'society_authorized_by_old_flag', true),
        jsonb_build_object('cert_code', 'TM', 'old_flag_convention_party', true, 'society_authorized_by_old_flag', true)
      )
    ),
    p_reason => 'Create TOCA+COF scope'
  );
  perform api.class_admission_submit(v_adm_id, 1, 'Submit TOCA+COF scope');

  -- Approve assessment as manager (SoD)
  perform set_config('request.jwt.claims', json_build_object('sub', v_mgr, 'role', 'int_manager')::text, true);
  perform api.class_admission_approve_scope(v_adm_id, 2, 'Approve TOCA+COF scope');

  -- Mark HO TOCA / Plan Approval interim prerequisites as satisfied so we isolate certificate enforcement
  update survey.class_admission_requirement
     set status = 'satisfied', resolved_by = v_mgr, resolved_at = now()
   where assessment_id = v_adm_id
     and blocks_stage = 'interim'
     and owner_department_type in ('ho_toca', 'plan_approval_centre');

  -- Create job linked directly to admission
  v_job_id := api.job_create(
    p_job_type => 'survey',
    p_office_unit_id => v_office,
    p_ship_id => v_ship,
    p_org_id => v_org,
    p_description => 'TOCA + COF Onboard Job',
    p_location => 'Singapore'
  );
  perform api.job_assign(p_job_id => v_job_id, p_expected_row_version => 1, p_lead_user_id => v_surv, p_reviewer_user_id => v_coord, p_reason => 'Assign surveyor');
  perform api.job_start(p_job_id => v_job_id, p_expected_row_version => 2, p_reason => 'Start execution');
  select id into v_rep_id from survey.job_report where job_id = v_job_id order by revision_no desc limit 1;
  update survey.class_admission_assessment set final_entry_job_id = v_job_id where id = v_adm_id;

  -- Attendance + survey lines as surveyor
  perform set_config('request.jwt.claims', json_build_object('sub', v_surv, 'role', 'int_surveyor')::text, true);

  insert into survey.attendance_record (job_id, user_id, attended_from, attended_to, attendance_mode, port_code, created_by)
  values (v_job_id, v_surv, now() - interval '2 hours', now() - interval '1 hour', 'onboard_afloat', 'SGSIN', v_surv);

  -- Stage completed OCC-TOCA, OCC-COF, CL, and LL survey lines
  perform api.job_report_survey_line_upsert(p_job_id => v_job_id, p_survey_catalog_id => v_toca_cat_id, p_execution_status => 'completed', p_completed_date => current_date, p_description => 'TOCA done');
  perform api.job_report_survey_line_upsert(p_job_id => v_job_id, p_survey_catalog_id => v_cof_cat_id, p_execution_status => 'completed', p_completed_date => current_date, p_description => 'COF done');
  if v_cl_cat_id is not null then
    perform api.job_report_survey_line_upsert(p_job_id => v_job_id, p_survey_catalog_id => v_cl_cat_id, p_execution_status => 'completed', p_completed_date => current_date, p_description => 'CL done');
  end if;
  if v_ill_cat_id is not null then
    perform api.job_report_survey_line_upsert(p_job_id => v_job_id, p_survey_catalog_id => v_ill_cat_id, p_execution_status => 'completed', p_completed_date => current_date, p_description => 'LL done');
  end if;

  insert into _tcm values
    ('ship_id', v_ship::text),
    ('adm_id', v_adm_id::text),
    ('job_id', v_job_id::text),
    ('rep_id', v_rep_id::text);
end $$;

-- 4. PR28 generates both pr28_flag_tm (statutory_certificate) and pr28_full_term_tm (full_term)
select ok(
  exists (
    select 1 from survey.class_admission_requirement
     where assessment_id = (select v::uuid from _tcm where k = 'adm_id')
       and requirement_code = 'pr28_flag_tm'
       and blocks_stage = 'statutory_certificate'
  ) and exists (
    select 1 from survey.class_admission_requirement
     where assessment_id = (select v::uuid from _tcm where k = 'adm_id')
       and requirement_code = 'pr28_full_term_tm'
       and blocks_stage = 'full_term'
  ),
  '4. PR28 TM generates statutory_certificate onboard gate + full_term HO follow-up requirement'
);

-- 5. With no certificates staged, completeness check flags mandatory_admission_certificates_unaddressed for CL, LL, TM
select ok(
  exists (
    select 1
      from jsonb_array_elements(private.report_completeness_issues((select v::uuid from _tcm where k = 'rep_id'))) i
     where i->>'code' = 'mandatory_admission_certificates_unaddressed'
       and (i->'missingCertCodes') ? 'CL'
       and (i->'missingCertCodes') ? 'LL'
       and (i->'missingCertCodes') ? 'TM'
  ),
  '5. Missing CL, LL, TM triggers mandatory_admission_certificates_unaddressed'
);

-- 6. Onboard approval is blocked while mandatory certificates are unaddressed
select set_config('request.jwt.claims', '{"sub":"f5910000-0000-0000-0000-000000000033","role":"int_surveyor"}', true);
select throws_ok(
  format(
    $q$select api.job_report_onboard_approve('%s'::uuid, 1, 'Attempt onboard without certs')$q$,
    (select v from _tcm where k = 'rep_id')
  ),
  '22023',
  null,
  '6. Onboard approval blocks when mandatory TOCA/COF certificates are unaddressed'
);

-- 7. Conditional TM (I / C) is rejected under ITC 1969
do $$
declare
  v_job_id uuid := (select v::uuid from _tcm where k = 'job_id');
  v_cl_id uuid;
begin
  v_cl_id := api.job_report_certificate_line_upsert(
    p_job_id => v_job_id,
    p_action_code => 'I',
    p_cert_code => 'TM',
    p_validity_type => 'C',
    p_issue_date => current_date,
    p_expiry_date => (current_date + interval '2 months')::date,
    p_description => 'Invalid conditional TM'
  );
  insert into _tcm values ('cl_tm_cond', v_cl_id::text);
end $$;

select ok(
  exists (
    select 1
      from jsonb_array_elements(private.certificate_line_issuance_issues((select v::uuid from _tcm where k = 'cl_tm_cond'))) i
     where i->>'code' = 'tm_conditional_not_permitted'
  ),
  '7. Conditional (C) TM certificate is rejected with tm_conditional_not_permitted'
);

select ok(
  exists (
    select 1
      from jsonb_array_elements(private.job_admission_mandatory_certificates((select v::uuid from _tcm where k = 'job_id'))) m
     where m->>'certCode' = 'TM'
       and m->>'coverageStatus' = 'missing'
  ),
  '8. Conditional (C) TM does not satisfy mandatory TM coverage'
);

-- Remove invalid conditional TM, test REG validation failures (own issuer, >3m expiry)
select api.job_report_certificate_line_remove((select v::uuid from _tcm where k = 'cl_tm_cond'));

do $$
declare
  v_job_id uuid := (select v::uuid from _tcm where k = 'job_id');
  v_bad1 uuid;
  v_bad2 uuid;
begin
  v_bad1 := api.job_report_certificate_line_upsert(
    p_job_id => v_job_id,
    p_action_code => 'REG',
    p_cert_code => 'TM',
    p_validity_type => 'S',
    p_issue_date => current_date,
    p_expiry_date => (current_date + interval '2 months')::date,
    p_issuing_society_code => 'RINA'
  );
  v_bad2 := api.job_report_certificate_line_upsert(
    p_job_id => v_job_id,
    p_action_code => 'REG',
    p_cert_code => 'TM',
    p_validity_type => 'S',
    p_issue_date => current_date,
    p_expiry_date => (current_date + interval '4 months')::date,
    p_issuing_society_code => 'LR',
    p_flag_code_at_issuance => 'PA'
  );
  insert into _tcm values ('cl_reg_own', v_bad1::text), ('cl_reg_4m', v_bad2::text);
end $$;

select ok(
  exists (
    select 1
      from jsonb_array_elements(private.certificate_line_issuance_issues((select v::uuid from _tcm where k = 'cl_reg_own'))) i
     where i->>'code' = 'registered_certificate_requires_external_issuer'
  ),
  '9. REG certificate with own society fails with registered_certificate_requires_external_issuer'
);

select ok(
  exists (
    select 1
      from jsonb_array_elements(private.certificate_line_issuance_issues((select v::uuid from _tcm where k = 'cl_reg_4m'))) i
     where i->>'code' = 'tm_carryover_exceeds_3_months'
  ),
  '10. REG TM exceeding 3 months fails with tm_carryover_exceeds_3_months'
);

select api.job_report_certificate_line_remove((select v::uuid from _tcm where k = 'cl_reg_own'));
select api.job_report_certificate_line_remove((select v::uuid from _tcm where k = 'cl_reg_4m'));

-- 11. Stage valid CL (I/I), LL (I/I), and REG TM (LR, PA, <= 3 months) -> all mandatory certs addressed, 0 issuance issues
do $$
declare
  v_job_id uuid := (select v::uuid from _tcm where k = 'job_id');
  v_tm_id uuid;
begin
  perform api.job_report_certificate_line_upsert(
    p_job_id => v_job_id,
    p_action_code => 'I',
    p_cert_code => 'CL',
    p_validity_type => 'I',
    p_issue_date => current_date,
    p_expiry_date => (current_date + interval '5 months')::date,
    p_description => 'Interim Class Certificate'
  );
  perform api.job_report_certificate_line_upsert(
    p_job_id => v_job_id,
    p_action_code => 'I',
    p_cert_code => 'LL',
    p_validity_type => 'I',
    p_issue_date => current_date,
    p_expiry_date => (current_date + interval '5 months')::date,
    p_description => 'Interim Load Line Certificate'
  );
  v_tm_id := api.job_report_certificate_line_upsert(
    p_job_id => v_job_id,
    p_action_code => 'REG',
    p_cert_code => 'TM',
    p_validity_type => 'S',
    p_issue_date => current_date,
    p_expiry_date => (current_date + interval '3 months')::date,
    p_description => 'Previous-flag ITC 1969 TM registered for 3 months under Art. 10(3)',
    p_issuing_society_code => 'LR',
    p_flag_code_at_issuance => 'PA'
  );
  insert into _tcm values ('cl_tm_ok', v_tm_id::text);
end $$;

select is(
  jsonb_array_length(private.certificate_line_issuance_issues((select v::uuid from _tcm where k = 'cl_tm_ok'))),
  0,
  '11. Valid REG TM (external issuer LR, <= 3m) passes issuance validation without requiring TM-I survey'
);

select ok(
  not exists (
    select 1
      from jsonb_array_elements(private.report_completeness_issues((select v::uuid from _tcm where k = 'rep_id'))) i
     where i->>'code' = 'mandatory_admission_certificates_unaddressed'
  ),
  '12. Staging CL (I), LL (I), and TM (REG) clears mandatory_admission_certificates_unaddressed'
);

-- 13. Onboard approval succeeds!
select lives_ok(
  format(
    $q$select api.job_report_onboard_approve('%s'::uuid, (select row_version from survey.job_report where id = '%s'::uuid), 'All mandatory TOCA/COF certs addressed')$q$,
    (select v from _tcm where k = 'rep_id'),
    (select v from _tcm where k = 'rep_id')
  ),
  '13. Onboard Statement approval succeeds once all mandatory certificates are addressed'
);

select * from finish();
rollback;
