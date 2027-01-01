-- PA-6, PA-7, PA-8, PA-9: Comments, consultations, regulated letters, survey handover, approved plans, TOCA gate
begin;
set local search_path = public, extensions;
select plan(20);

create temporary table _pa69_ctx (k text primary key, v text) on commit drop;
grant all on _pa69_ctx to int_coordinator, int_manager, int_surveyor, int_sysadmin, ext_user, worker;

do $$
declare
  v_actor uuid;
  v_pac_unit uuid;
  v_stn_unit uuid;
  v_org_app uuid;
  v_ship uuid;
  v_row1 text;
  v_row2 text;
  v_col text;
  v_prep uuid := 'f5a60000-0000-4000-8000-000000000001'::uuid;
  v_sign uuid := 'f5a60000-0000-4000-8000-000000000002'::uuid;
  v_cons uuid := 'f5a60000-0000-4000-8000-000000000003'::uuid;
  v_surv uuid := 'f5a60000-0000-4000-8000-000000000004'::uuid;
  v_ext uuid := 'f5a60000-0000-4000-8000-000000000005'::uuid;
begin
  select id into v_actor from iam.app_user where kind = 'internal' order by id limit 1;
  if v_actor is null then
    insert into iam.app_user (kind, display_name, email, status, entra_tenant_id, entra_object_id)
    values ('internal', 'PA Test Actor', 'pa.test.actor@mms.test', 'active', '00000000-0000-4000-8000-000000009999'::uuid, '00000000-0000-4000-8000-000000000001'::uuid)
    returning id into v_actor;
  end if;
  select id into v_pac_unit from core.org_unit where unit_type = 'plan_approval_centre' and active is true order by id limit 1;
  if v_pac_unit is null then
    if not exists (select 1 from core.org_unit where unit_type = 'head_office') then
      insert into core.org_unit (code, name, unit_type, active)
      values ('HO-TEST', 'Test Head Office', 'head_office', true);
    end if;
    insert into core.org_unit (code, name, unit_type, parent_id, active)
    values ('PAC-TEST', 'Test Plan Approval Centre', 'plan_approval_centre', (select id from core.org_unit where unit_type = 'head_office' limit 1), true)
    returning id into v_pac_unit;
  end if;
  select id into v_stn_unit from core.org_unit where unit_type = 'station' and active is true order by id limit 1;
  if v_stn_unit is null then
    if not exists (select 1 from core.org_unit where unit_type = 'regional_office') then
      insert into core.org_unit (code, name, unit_type, parent_id, region_code, active)
      values ('RO-TEST', 'Test Regional Office', 'regional_office', (select id from core.org_unit where unit_type = 'head_office' limit 1), (select code from core.region limit 1), true);
    end if;
    insert into core.org_unit (code, name, unit_type, parent_id, region_code, active)
    values ('STN-TEST', 'Test Station', 'station', (select id from core.org_unit where unit_type = 'regional_office' limit 1), (select code from core.region limit 1), true)
    returning id into v_stn_unit;
  end if;
  select code into v_row1 from qual.matrix_row where section = 'plan_approval' and active is true order by code limit 1;
  select code into v_row2 from qual.matrix_row where section = 'plan_approval' and active is true and code <> v_row1 order by code limit 1;
  select col_code into v_col from pa.ship_scope_map where type_mms = 'BC';

  insert into party.organization (name, org_type, status, responsible_office_unit_id)
  values ('PA69 Shipyard Ltd', 'company', 'active', v_stn_unit) returning id into v_org_app;

  -- Ship WITHOUT ship_party to verify PA-8 ext_can_read_ship via PA project
  insert into fleet.ship (name, status, administration_type, responsible_office_unit_id, builder_org_id, yard_hull_no, contract_date)
  values
    ('PA69 NEWBUILD', 'under_construction', 'C', v_stn_unit, v_org_app, 'PA69-01', date '2026-03-01') returning id into v_ship;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into iam.app_user (id, kind, display_name, email, status, entra_tenant_id, entra_object_id) values
    (v_prep, 'internal', 'PA69 Preparer', 'pa69.prep@mms.test', 'active', '11111111-1111-4111-8111-111111111111', v_prep),
    (v_sign, 'internal', 'PA69 Signatory', 'pa69.sign@mms.test', 'active', '11111111-1111-4111-8111-111111111111', v_sign),
    (v_cons, 'internal', 'PA69 Consultant', 'pa69.cons@mms.test', 'active', '11111111-1111-4111-8111-111111111111', v_cons),
    (v_surv, 'internal', 'PA69 Field Surveyor', 'pa69.surv@mms.test', 'active', '11111111-1111-4111-8111-111111111111', v_surv);

  insert into iam.app_user (id, kind, display_name, email, status) values
    (v_ext, 'external', 'PA69 Ext Yard', 'pa69.ext@mms.test', 'active');

  insert into iam.staff_position (user_id, unit_id, job_title_code, job_family, valid, reason, set_by) values
    (v_prep, v_pac_unit, 'senior_surveyors', 'plan', tstzrange(now() - interval '1 day', null), 'pa69', v_actor),
    (v_sign, v_pac_unit, 'managers', 'management', tstzrange(now() - interval '1 day', null), 'pa69', v_actor),
    (v_cons, v_pac_unit, 'senior_surveyors', 'plan', tstzrange(now() - interval '1 day', null), 'pa69', v_actor),
    (v_surv, v_stn_unit, 'senior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'pa69', v_actor);

  insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
    (v_prep, 'int_coordinator', 'unit', v_pac_unit, tstzrange(now() - interval '1 day', null), 'manual', v_actor, 'pa69'),
    (v_prep, 'int_surveyor', 'unit', v_pac_unit, tstzrange(now() - interval '1 day', null), 'manual', v_actor, 'pa69'),
    (v_sign, 'int_manager', 'unit', v_pac_unit, tstzrange(now() - interval '1 day', null), 'manual', v_actor, 'pa69'),
    (v_cons, 'int_surveyor', 'unit', v_pac_unit, tstzrange(now() - interval '1 day', null), 'manual', v_actor, 'pa69'),
    (v_surv, 'int_surveyor', 'unit', v_stn_unit, tstzrange(now() - interval '1 day', null), 'manual', v_actor, 'pa69');

  insert into iam.org_membership (org_id, user_id, member_role, valid, granted_by) values
    (v_org_app, v_ext, 'org_admin', tstzrange(now() - interval '1 day', null), v_actor);

  insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, granted_by, grant_reason) values
    (v_prep, v_row1, v_col, 'Q', 'active', tstzrange(now() - interval '1 day', null), v_actor, 'pa69'),
    (v_sign, v_row1, v_col, 'L', 'active', tstzrange(now() - interval '1 day', null), v_actor, 'pa69'),
    (v_cons, v_row2, v_col, 'Q', 'active', tstzrange(now() - interval '1 day', null), v_actor, 'pa69');

  insert into _pa69_ctx values
    ('pac_unit', v_pac_unit::text),
    ('stn_unit', v_stn_unit::text),
    ('org_app', v_org_app::text),
    ('ship', v_ship::text),
    ('row1', v_row1),
    ('row2', v_row2),
    ('prep', v_prep::text),
    ('sign', v_sign::text),
    ('cons', v_cons::text),
    ('surv', v_surv::text),
    ('ext', v_ext::text);
end $$;

-- Setup project, contract, vessel, job, document, submission, revision
set local role int_coordinator;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa69_ctx where k = 'prep'), 'role', 'int_coordinator')::text, true);
do $$
declare
  v_proj uuid;
  v_contract uuid;
  v_pv uuid;
  v_job uuid;
  v_doc uuid;
begin
  v_proj := api.pa_project_create('newbuilding', 'PA69 Series', (select v::uuid from _pa69_ctx where k = 'stn_unit'), (select v::uuid from _pa69_ctx where k = 'pac_unit'), (select v::uuid from _pa69_ctx where k = 'org_app'));
  v_contract := api.pa_contract_create(v_proj, 'original', 'PA69-C1', date '2026-03-01', 'MMS Rules 2026');
  v_pv := api.pa_project_vessel_add(v_proj, (select v::uuid from _pa69_ctx where k = 'ship'), 'MMS Rules 2026', v_contract, 'contract_vessel');
  v_job := api.pa_project_discipline_create(v_proj, (select v from _pa69_ctx where k = 'row1'), 'Hull Structural Review');
  v_doc := api.pa_document_register(v_proj, 'PA69-H1', 'Shell Expansion', (select v from _pa69_ctx where k = 'row1'), v_job);
  insert into _pa69_ctx values ('proj', v_proj::text), ('pv', v_pv::text), ('job', v_job::text), ('doc', v_doc::text);
end $$;

reset role;
do $$
declare
  v_cd uuid;
  v_cv uuid;
begin
  insert into core.document (entity_type, entity_id, doc_type, title)
  values ('pa_document', (select v::uuid from _pa69_ctx where k = 'doc'), 'pa_drawing', 'Shell Expansion') returning id into v_cd;
  insert into core.document_version (document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256, scan_status)
  values (v_cd, 1, 'pa/pa69/h1.pdf', 'h1.pdf', 'application/pdf', 2048, decode(repeat('a', 64), 'hex'), 'clean') returning id into v_cv;
  insert into _pa69_ctx values ('core_ver', v_cv::text);
end $$;

-- 1. PA-8: External applicant can read PA project ship via ext_can_read_ship even without ship_party
set local role ext_user;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa69_ctx where k = 'ext'), 'role', 'ext_user')::text, true);
select is(
  (select count(*)::int from api.ships where id = (select v::uuid from _pa69_ctx where k = 'ship')),
  1,
  'PA-8: ext_can_read_ship grants external PA applicant read access to project vessel'
);

-- Attach & submit revision
do $$
declare
  v_sub uuid;
  v_rev uuid;
begin
  v_sub := api.pa_submission_create((select v::uuid from _pa69_ctx where k = 'proj'), 'T-69', (select v::uuid from _pa69_ctx where k = 'org_app'));
  v_rev := api.pa_revision_attach(v_sub, (select v::uuid from _pa69_ctx where k = 'doc'), 'A', (select v::uuid from _pa69_ctx where k = 'core_ver'), array[(select v::uuid from _pa69_ctx where k = 'pv')]);
  perform api.pa_submission_submit(v_sub, 1, 'Submit for appraisal');
  insert into _pa69_ctx values ('sub', v_sub::text), ('rev', v_rev::text);
end $$;

set local role int_coordinator;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa69_ctx where k = 'prep'), 'role', 'int_coordinator')::text, true);
select lives_ok(
  $$select api.pa_submission_acknowledge((select v::uuid from _pa69_ctx where k = 'sub'), 2, 'Ack')$$,
  'PA-5/PA-8: pa_submission_acknowledge succeeds with fixed enqueued_by column'
);

-- 3. PA-6: Raise non-conformity comment
set local role int_surveyor;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa69_ctx where k = 'prep'), 'role', 'int_surveyor')::text, true);
do $$
declare
  v_c uuid;
begin
  v_c := api.pa_comment_create(
    (select v::uuid from _pa69_ctx where k = 'rev'),
    'non_conformity',
    'Plate thickness below rule minimum',
    'Increase sheer strake from 16mm to 18mm per Pt 3 Ch 4.',
    'Pt 3 Ch 4 Sec 2'
  );
  insert into _pa69_ctx values ('comment1', v_c::text);
end $$;

select is(
  (select comment_no from api.pa_comments where id = (select v::uuid from _pa69_ctx where k = 'comment1')),
  1,
  'PA-6: pa_comment_create assigns sequential comment_no = 1'
);

-- 4. PA-6: External applicant responds to comment -> status becomes responded
set local role ext_user;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa69_ctx where k = 'ext'), 'role', 'ext_user')::text, true);
select lives_ok(
  $$select api.pa_comment_respond((select v::uuid from _pa69_ctx where k = 'comment1'), 'Agreed, updated to 18mm.')$$,
  'PA-6: external applicant responds to comment'
);

select is(
  (select status from api.pa_comments where id = (select v::uuid from _pa69_ctx where k = 'comment1')),
  'responded',
  'PA-6: comment status moves to responded'
);

-- 6. PA-6: Cross-discipline consultation request & qualified response
set local role int_surveyor;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa69_ctx where k = 'prep'), 'role', 'int_surveyor')::text, true);
do $$
declare
  v_cn uuid;
begin
  v_cn := api.pa_consultation_request(
    (select v::uuid from _pa69_ctx where k = 'rev'),
    (select v::uuid from _pa69_ctx where k = 'job'),
    (select v from _pa69_ctx where k = 'row2'),
    'Please check fire boundary penetration details.',
    (select v::uuid from _pa69_ctx where k = 'cons')
  );
  insert into _pa69_ctx values ('cons1', v_cn::text);
end $$;

-- Unqualified preparer cannot answer consultation for row2
select throws_ok(
  $$select api.pa_consultation_respond((select v::uuid from _pa69_ctx where k = 'cons1'), 'Looks fine', 1)$$,
  '42501',
  'not_qualified_for_consultation_discipline',
  'PA-6: unqualified reviewer denied pa_consultation_respond'
);

-- Qualified consultant answers consultation for row2
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa69_ctx where k = 'cons'), 'role', 'int_surveyor')::text, true);
select lives_ok(
  $$select api.pa_consultation_respond((select v::uuid from _pa69_ctx where k = 'cons1'), 'Fire boundary details comply.', 1)$$,
  'PA-6: qualified consultant completes cross-discipline consultation'
);

-- 8. PA-7: Draft approval letter with survey attention
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa69_ctx where k = 'prep'), 'role', 'int_surveyor')::text, true);
do $$
declare
  v_l uuid;
  v_li uuid;
begin
  v_l := api.pa_letter_create((select v::uuid from _pa69_ctx where k = 'proj'), (select v::uuid from _pa69_ctx where k = 'job'), 'Hull Approval Letter 1');
  v_li := api.pa_letter_add_item(v_l, (select v::uuid from _pa69_ctx where k = 'rev'), 'approved', 'Verify weld NDT on site', true, 'Verify 18mm sheer strake welds during hull survey');
  insert into _pa69_ctx values ('letter1', v_l::text), ('item1', v_li::text);
end $$;

-- 8. External user cannot see draft letter
set local role ext_user;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa69_ctx where k = 'ext'), 'role', 'ext_user')::text, true);
select is(
  (select count(*)::int from api.pa_letters where id = (select v::uuid from _pa69_ctx where k = 'letter1')),
  0,
  'PA-7: draft letter is hidden from external user'
);

-- 9. SoD: Preparer cannot issue own approval letter
set local role int_surveyor;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa69_ctx where k = 'prep'), 'role', 'int_surveyor')::text, true);
select throws_ok(
  $$select api.pa_letter_issue((select v::uuid from _pa69_ctx where k = 'letter1'), 1, 'Self issue')$$,
  '42501',
  'pa_letter_sod_violation',
  'PA-7: preparer blocked from issuing own approval letter (SoD)'
);

-- 10. Open non-conformity blocks approval letter issuance
set local role int_manager;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa69_ctx where k = 'sign'), 'role', 'int_manager')::text, true);
select throws_ok(
  $$select api.pa_letter_issue((select v::uuid from _pa69_ctx where k = 'letter1'), 1, 'Try issue with open NC')$$,
  '40001',
  'pa_open_non_conformity_blocks_approval',
  'PA-7: open non-conformity blocks formal approval issuance'
);

-- Close the non-conformity comment
select lives_ok(
  $$select api.pa_comment_close((select v::uuid from _pa69_ctx where k = 'comment1'), 'closed', 'Verified 18mm plate thickness', null, 2)$$,
  'PA-6: reviewer closes non-conformity comment'
);

-- 12. Project appraisal incomplete before letter is issued
select is(
  private.pa_project_appraisal_complete((select v::uuid from _pa69_ctx where k = 'proj')),
  false,
  'PA-9: pa_project_appraisal_complete is false before approval letter is issued'
);

-- 13. Signatory issues formal approval letter -> returns PAL-YYYY-NNNNN
select matches(
  api.pa_letter_issue((select v::uuid from _pa69_ctx where k = 'letter1'), 1, 'Approved per MMS Rules 2026'),
  '^PAL-[0-9]{4}-[0-9]{5}$',
  'PA-7: pa_letter_issue assigns sequential PAL-YYYY-NNNNN letter number'
);

-- 14. Issued letter is immutable (cannot add items after issue)
select throws_ok(
  $$select api.pa_letter_remove_item((select v::uuid from _pa69_ctx where k = 'item1'))$$,
  '42501',
  'pa_letter_immutable',
  'PA-7: issued letter items are immutable'
);

-- 15. Revision moved to disposed & project appraisal now complete
select is(
  (select status from api.pa_document_revisions where id = (select v::uuid from _pa69_ctx where k = 'rev')),
  'disposed',
  'PA-7: issued letter marks revision disposed'
);

select is(
  private.pa_project_appraisal_complete((select v::uuid from _pa69_ctx where k = 'proj')),
  true,
  'PA-9: pa_project_appraisal_complete becomes true after approval letter issued'
);

-- 17. External user now sees issued letter and ship approved documents
set local role ext_user;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa69_ctx where k = 'ext'), 'role', 'ext_user')::text, true);
select is(
  (select count(*)::int from api.pa_ship_approved_documents where ship_id = (select v::uuid from _pa69_ctx where k = 'ship')),
  1,
  'PA-8: api.pa_ship_approved_documents lists approved drawing for vessel'
);

-- 18. PA-8: Survey attention item auto-created on issue & verified by field surveyor
set local role int_surveyor;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa69_ctx where k = 'surv'), 'role', 'int_surveyor')::text, true);
select is(
  (select count(*)::int from api.pa_survey_attention where ship_id = (select v::uuid from _pa69_ctx where k = 'ship') and status = 'open'),
  1,
  'PA-8: pa_letter_issue auto-creates open survey_attention_verification row'
);

select lives_ok(
  $$select api.pa_survey_attention_verify(
      (select id from api.pa_survey_attention where ship_id = (select v::uuid from _pa69_ctx where k = 'ship') limit 1),
      'verified',
      'Confirmed 18mm sheer strake and NDT reports during block inspection'
    )$$,
  'PA-8: field surveyor verifies survey attention condition'
);

-- 20. Worker marks letter PDF render complete
set local role worker;
select lives_ok(
  $$select private.pa_letter_render_complete((select v::uuid from _pa69_ctx where k = 'letter1'), null, null, null)$$,
  'PA-7: worker records letter PDF render completion'
);

select * from finish();
rollback;
