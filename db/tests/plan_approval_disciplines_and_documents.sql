-- PA-4 & PA-5: Plan approval project jobs, matrix qualification, documents, submissions, revisions, uploads
begin;
set local search_path = public, extensions;
select plan(16);

create temporary table _pa45_ctx (k text primary key, v text) on commit drop;
grant all on _pa45_ctx to int_coordinator, int_manager, int_surveyor, int_sysadmin, ext_user;

do $$
declare
  v_actor uuid;
  v_pac_unit uuid;
  v_station_unit uuid;
  v_pac_coord uuid := 'f5a40000-0000-4000-8000-000000000001'::uuid;
  v_pac_mgr uuid := 'f5a40000-0000-4000-8000-000000000002'::uuid;
  v_qual_rev uuid := 'f5a40000-0000-4000-8000-000000000003'::uuid;
  v_unqual_rev uuid := 'f5a40000-0000-4000-8000-000000000004'::uuid;
  v_ext_app uuid := 'f5a40000-0000-4000-8000-000000000005'::uuid;
  v_ext_for uuid := 'f5a40000-0000-4000-8000-000000000006'::uuid;
  v_qual_lead2 uuid := 'f5a40000-0000-4000-8000-000000000007'::uuid;
  v_org_app uuid;
  v_org_for uuid;
  v_ship1 uuid;
  v_ship2 uuid;
  v_row_code text;
  v_col_code text;
  v_core_doc uuid;
  v_core_ver1 uuid;
  v_core_ver2 uuid;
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
  select id into v_station_unit from core.org_unit where unit_type = 'station' and active is true order by id limit 1;
  if v_station_unit is null then
    if not exists (select 1 from core.org_unit where unit_type = 'regional_office') then
      insert into core.org_unit (code, name, unit_type, parent_id, region_code, active)
      values ('RO-TEST', 'Test Regional Office', 'regional_office', (select id from core.org_unit where unit_type = 'head_office' limit 1), (select code from core.region limit 1), true);
    end if;
    insert into core.org_unit (code, name, unit_type, parent_id, region_code, active)
    values ('STN-TEST', 'Test Station', 'station', (select id from core.org_unit where unit_type = 'regional_office' limit 1), (select code from core.region limit 1), true)
    returning id into v_station_unit;
  end if;

  select code into v_row_code from qual.matrix_row where section = 'plan_approval' and active is true order by code limit 1;
  select col_code into v_col_code from pa.ship_scope_map where type_mms = 'BC';

  insert into party.organization (name, org_type, status, responsible_office_unit_id)
  values ('PA45 Applicant Yard', 'company', 'active', v_station_unit)
  returning id into v_org_app;

  insert into party.organization (name, org_type, status, responsible_office_unit_id)
  values ('PA45 Foreign Org', 'company', 'active', v_station_unit)
  returning id into v_org_for;

  insert into iam.app_user (id, kind, display_name, email, status, entra_tenant_id, entra_object_id) values
    (v_pac_coord, 'internal', 'PA45 PAC Coord', 'pa45.coord@mms.test', 'active', '11111111-1111-4111-8111-111111111111', v_pac_coord),
    (v_pac_mgr, 'internal', 'PA45 PAC Mgr', 'pa45.mgr@mms.test', 'active', '11111111-1111-4111-8111-111111111111', v_pac_mgr),
    (v_qual_rev, 'internal', 'PA45 Qual Reviewer', 'pa45.qual@mms.test', 'active', '11111111-1111-4111-8111-111111111111', v_qual_rev),
    (v_qual_lead2, 'internal', 'PA45 Qual Reviewer 2', 'pa45.qual2@mms.test', 'active', '11111111-1111-4111-8111-111111111111', v_qual_lead2),
    (v_unqual_rev, 'internal', 'PA45 Unqual Reviewer', 'pa45.unqual@mms.test', 'active', '11111111-1111-4111-8111-111111111111', v_unqual_rev);

  insert into iam.app_user (id, kind, display_name, email, status) values
    (v_ext_app, 'external', 'PA45 Ext Applicant', 'pa45.ext.app@mms.test', 'active'),
    (v_ext_for, 'external', 'PA45 Ext Foreign', 'pa45.ext.for@mms.test', 'active');

  insert into iam.staff_position (user_id, unit_id, job_title_code, job_family, valid, reason, set_by) values
    (v_pac_coord, v_pac_unit, 'senior_admins', 'office_admin', tstzrange(now() - interval '1 day', null), 'pa45-test', v_actor),
    (v_pac_mgr, v_pac_unit, 'managers', 'management', tstzrange(now() - interval '1 day', null), 'pa45-test', v_actor),
    (v_qual_rev, v_pac_unit, 'senior_surveyors', 'plan', tstzrange(now() - interval '1 day', null), 'pa45-test', v_actor),
    (v_qual_lead2, v_pac_unit, 'senior_surveyors', 'plan', tstzrange(now() - interval '1 day', null), 'pa45-test', v_actor),
    (v_unqual_rev, v_pac_unit, 'senior_surveyors', 'plan', tstzrange(now() - interval '1 day', null), 'pa45-test', v_actor);

  insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
    (v_pac_coord, 'int_coordinator', 'unit', v_pac_unit, tstzrange(now() - interval '1 day', null), 'manual', v_actor, 'pa45-test'),
    (v_pac_mgr, 'int_manager', 'unit', v_pac_unit, tstzrange(now() - interval '1 day', null), 'manual', v_actor, 'pa45-test'),
    (v_qual_rev, 'int_surveyor', 'unit', v_pac_unit, tstzrange(now() - interval '1 day', null), 'manual', v_actor, 'pa45-test'),
    (v_qual_lead2, 'int_surveyor', 'unit', v_pac_unit, tstzrange(now() - interval '1 day', null), 'manual', v_actor, 'pa45-test'),
    (v_unqual_rev, 'int_surveyor', 'unit', v_pac_unit, tstzrange(now() - interval '1 day', null), 'manual', v_actor, 'pa45-test');

  insert into iam.org_membership (org_id, user_id, member_role, valid, granted_by) values
    (v_org_app, v_ext_app, 'org_admin', tstzrange(now() - interval '1 day', null), v_actor),
    (v_org_for, v_ext_for, 'org_admin', tstzrange(now() - interval '1 day', null), v_actor);

  -- Grant qualified reviewers the exact plan_approval matrix cell (level Q and L)
  insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, granted_by, grant_reason) values
    (v_qual_rev, v_row_code, v_col_code, 'Q', 'active', tstzrange(now() - interval '1 day', null), v_actor, 'pa45-test'),
    (v_qual_lead2, v_row_code, v_col_code, 'L', 'active', tstzrange(now() - interval '1 day', null), v_actor, 'pa45-test');

  insert into fleet.ship (name, status, administration_type, responsible_office_unit_id, builder_org_id, yard_hull_no, contract_date)
  values
    ('PA45 HULL 1', 'under_construction', 'C', v_station_unit, v_org_app, 'PA45-H01', date '2026-02-01') returning id into v_ship1;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship1, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;
  insert into fleet.ship (name, status, administration_type, responsible_office_unit_id, builder_org_id, yard_hull_no, contract_date)
  values
    ('PA45 HULL 2', 'under_construction', 'C', v_station_unit, v_org_app, 'PA45-H02', date '2026-02-01') returning id into v_ship2;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship2, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into fleet.ship_party (ship_id, org_id, party_role, valid) values
    (v_ship1, v_org_app, 'registered_owner', tstzrange(now() - interval '1 day', null)),
    (v_ship2, v_org_app, 'registered_owner', tstzrange(now() - interval '1 day', null));

  insert into core.document (entity_type, entity_id, doc_type, title)
  values ('pa_document_revision', gen_random_uuid(), 'pa_drawing', 'Midship Section')
  returning id into v_core_doc;

  insert into core.document_version (document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256, scan_status)
  values (v_core_doc, 1, 'pa/test/midship-a.pdf', 'midship_a.pdf', 'application/pdf', 102400, decode(repeat('a', 64), 'hex'), 'clean')
  returning id into v_core_ver1;

  insert into core.document_version (document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256, scan_status)
  values (v_core_doc, 2, 'pa/test/midship-b.pdf', 'midship_b.pdf', 'application/pdf', 105000, decode(repeat('b', 64), 'hex'), 'clean')
  returning id into v_core_ver2;

  insert into _pa45_ctx values
    ('pac_unit', v_pac_unit::text),
    ('station_unit', v_station_unit::text),
    ('pac_coord', v_pac_coord::text),
    ('pac_mgr', v_pac_mgr::text),
    ('qual_rev', v_qual_rev::text),
    ('qual_lead2', v_qual_lead2::text),
    ('unqual_rev', v_unqual_rev::text),
    ('ext_app', v_ext_app::text),
    ('ext_for', v_ext_for::text),
    ('org_app', v_org_app::text),
    ('org_for', v_org_for::text),
    ('ship1', v_ship1::text),
    ('ship2', v_ship2::text),
    ('row_code', v_row_code),
    ('col_code', v_col_code),
    ('core_ver1', v_core_ver1::text),
    ('core_ver2', v_core_ver2::text);
end $$;

-- 1. api.job_create rejects job_type = 'pac'
set local role int_coordinator;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa45_ctx where k = 'pac_coord'), 'role', 'int_coordinator')::text, true);
select throws_ok(
  $$select api.job_create(
      'pac',
      (select v::uuid from _pa45_ctx where k = 'station_unit'),
      (select v::uuid from _pa45_ctx where k = 'ship1'),
      null,
      null,
      (select v::uuid from _pa45_ctx where k = 'pac_unit'),
      'Direct PAC job not allowed'
    )$$,
  '22023',
  'invalid_job_type',
  'PA-4: api.job_create rejects pac job_type'
);

-- Setup project + construction contract + 2 vessels
do $$
declare
  v_proj uuid;
  v_contract uuid;
  v_pv1 uuid;
  v_pv2 uuid;
begin
  v_proj := api.pa_project_create(
    'newbuilding',
    'PA45 Series Project',
    (select v::uuid from _pa45_ctx where k = 'station_unit'),
    (select v::uuid from _pa45_ctx where k = 'pac_unit'),
    (select v::uuid from _pa45_ctx where k = 'org_app')
  );
  v_contract := api.pa_contract_create(
    v_proj,
    'original',
    'YARD-PA45-2026',
    date '2026-02-01',
    'MMS Rules 2026'
  );
  v_pv1 := api.pa_project_vessel_add(v_proj, (select v::uuid from _pa45_ctx where k = 'ship1'), 'MMS Rules 2026', v_contract, 'contract_vessel');
  v_pv2 := api.pa_project_vessel_add(v_proj, (select v::uuid from _pa45_ctx where k = 'ship2'), 'MMS Rules 2026', v_contract, 'contract_vessel');
  insert into _pa45_ctx values ('proj', v_proj::text), ('pv1', v_pv1::text), ('pv2', v_pv2::text);
end $$;

-- 2. pa_project_discipline_create creates a discipline under the project
do $$
declare
  v_job uuid;
begin
  v_job := api.pa_project_discipline_create(
    (select v::uuid from _pa45_ctx where k = 'proj'),
    (select v from _pa45_ctx where k = 'row_code'),
    'Hull structural drawings appraisal'
  );
  insert into _pa45_ctx values ('job1', v_job::text);
end $$;

select is(
  (select count(*)::int from api.pa_project_disciplines where project_id = (select v::uuid from _pa45_ctx where k = 'proj')),
  1,
  'PA-4: pa_project_discipline_create adds a discipline to the project'
);

-- 3. Unqualified reviewer is rejected by pa_project_discipline_assign
set local role int_manager;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa45_ctx where k = 'pac_mgr'), 'role', 'int_manager')::text, true);
select throws_ok(
  $$select api.pa_project_discipline_assign(
      (select v::uuid from _pa45_ctx where k = 'job1'),
      (select v::uuid from _pa45_ctx where k = 'unqual_rev'),
      (select v::uuid from _pa45_ctx where k = 'qual_lead2'),
      '{}'::uuid[],
      1,
      'Assign unqualified lead'
    )$$,
  '42501',
  null,
  'PA-4: unqualified reviewer rejected by pa_project_discipline_assign'
);

-- 4. Qualified reviewer + lead accepted by pa_project_discipline_assign
select lives_ok(
  $$select api.pa_project_discipline_assign(
      (select v::uuid from _pa45_ctx where k = 'job1'),
      (select v::uuid from _pa45_ctx where k = 'qual_rev'),
      (select v::uuid from _pa45_ctx where k = 'qual_lead2'),
      '{}'::uuid[],
      1,
      'Assign qualified lead and reviewer'
    )$$,
  'PA-4: qualified reviewers accepted by pa_project_discipline_assign'
);

-- 5. api.staff_pa_qualifications surfaces the qualified reviewer (self-read)
set local role int_surveyor;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa45_ctx where k = 'qual_rev'), 'role', 'int_surveyor')::text, true);
select is(
  (select count(*)::int from api.staff_pa_qualifications
    where user_id = (select v::uuid from _pa45_ctx where k = 'qual_rev')
      and discipline_row_code = (select v from _pa45_ctx where k = 'row_code')
      and scope_col_code = (select v from _pa45_ctx where k = 'col_code')),
  1,
  'PA-4: api.staff_pa_qualifications lists active plan_approval matrix entry'
);

-- 6. External applicant creates a draft submission
set local role ext_user;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa45_ctx where k = 'ext_app'), 'role', 'ext_user')::text, true);
do $$
declare
  v_sub uuid;
begin
  v_sub := api.pa_submission_create(
    (select v::uuid from _pa45_ctx where k = 'proj'),
    'Yard Transmittal #1',
    (select v::uuid from _pa45_ctx where k = 'org_app'),
    'Initial midship section package'
  );
  insert into _pa45_ctx values ('sub1', v_sub::text);
end $$;

select is(
  (select status from api.pa_submissions where id = (select v::uuid from _pa45_ctx where k = 'sub1')),
  'draft',
  'PA-5: external applicant creates draft submission'
);

-- 7. External foreign user cannot see the submission
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa45_ctx where k = 'ext_for'), 'role', 'ext_user')::text, true);
select is(
  (select count(*)::int from api.pa_submissions where id = (select v::uuid from _pa45_ctx where k = 'sub1')),
  0,
  'PA-5: foreign external user cannot see submission'
);

-- 8. External applicant registers a document and attaches Rev A
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa45_ctx where k = 'ext_app'), 'role', 'ext_user')::text, true);
do $$
declare
  v_doc uuid;
begin
  v_doc := api.pa_document_register(
    (select v::uuid from _pa45_ctx where k = 'proj'),
    'H-1001',
    'Midship Section',
    (select v from _pa45_ctx where k = 'row_code'),
    (select v::uuid from _pa45_ctx where k = 'job1')
  );
  insert into _pa45_ctx values ('doc1', v_doc::text);
end $$;

reset role;
do $$
declare
  v_core_doc uuid;
  v_ver1 uuid;
  v_ver2 uuid;
begin
  insert into core.document (entity_type, entity_id, doc_type, title)
  values ('pa_document', (select v::uuid from _pa45_ctx where k = 'doc1'), 'pa_drawing', 'Midship Section') returning id into v_core_doc;
  insert into core.document_version (document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256, scan_status)
  values (v_core_doc, 1, 'pa/test/h1001-a.pdf', 'h1001_a.pdf', 'application/pdf', 102400, decode(repeat('e', 64), 'hex'), 'clean')
  returning id into v_ver1;
  insert into core.document_version (document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256, scan_status)
  values (v_core_doc, 2, 'pa/test/h1001-b.pdf', 'h1001_b.pdf', 'application/pdf', 102400, decode(repeat('f', 64), 'hex'), 'clean')
  returning id into v_ver2;
  update _pa45_ctx set v = v_ver1::text where k = 'core_ver1';
  update _pa45_ctx set v = v_ver2::text where k = 'core_ver2';
end $$;

set local role ext_user;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa45_ctx where k = 'ext_app'), 'role', 'ext_user')::text, true);
do $$
declare
  v_rev1 uuid;
begin
  v_rev1 := api.pa_revision_attach(
    (select v::uuid from _pa45_ctx where k = 'sub1'),
    (select v::uuid from _pa45_ctx where k = 'doc1'),
    'RevA',
    (select v::uuid from _pa45_ctx where k = 'core_ver1'),
    array[(select v::uuid from _pa45_ctx where k = 'pv1'), (select v::uuid from _pa45_ctx where k = 'pv2')]
  );
  insert into _pa45_ctx values ('rev1', v_rev1::text);
end $$;

select is(
  (select count(*)::int from api.pa_document_revisions where document_id = (select v::uuid from _pa45_ctx where k = 'doc1')),
  1,
  'PA-5: external applicant registers document and attaches Rev A'
);

-- 9. Rejects revision referencing a random non-project vessel ID
select throws_ok(
  $$select api.pa_revision_attach(
      (select v::uuid from _pa45_ctx where k = 'sub1'),
      (select v::uuid from _pa45_ctx where k = 'doc1'),
      'RevBad',
      (select v::uuid from _pa45_ctx where k = 'core_ver2'),
      array[gen_random_uuid()]
    )$$,
  '22023',
  null,
  'PA-5: rejects revision referencing vessel outside project'
);

-- 10. Upload target pa_document_revision works for applicant
select lives_ok(
  $$select api.upload_prepare(
      gen_random_uuid(),
      'pa_document',
      (select v::uuid from _pa45_ctx where k = 'doc1'),
      'pa_drawing',
      'midship_rev_a.pdf',
      'quarantine/pa/midship_rev_a.pdf',
      now() + interval '1 hour'
    )$$,
  'PA-5: upload_prepare accepts pa_document_revision for applicant'
);

-- 11. Foreign external user cannot initiate upload on another project's revision
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa45_ctx where k = 'ext_for'), 'role', 'ext_user')::text, true);
select throws_ok(
  $$select api.upload_prepare(
      gen_random_uuid(),
      'pa_document',
      (select v::uuid from _pa45_ctx where k = 'doc1'),
      'pa_drawing',
      'hijack.pdf',
      'quarantine/pa/hijack.pdf',
      now() + interval '1 hour'
    )$$,
  '42501',
  null,
  'PA-5: foreign external user denied upload_prepare on pa_document_revision'
);

-- 12. Submit package transitions submission to submitted and revision to submitted
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa45_ctx where k = 'ext_app'), 'role', 'ext_user')::text, true);
select lives_ok(
  $$select api.pa_submission_submit((select v::uuid from _pa45_ctx where k = 'sub1'), 1, 'Ready for PAC review')$$,
  'PA-5: applicant submits submission package'
);

select is(
  (select status from api.pa_document_revisions where id = (select v::uuid from _pa45_ctx where k = 'rev1')),
  'submitted',
  'PA-5: pa_submission_submit moves draft revision to submitted'
);

-- 13. Coordinator acknowledges submission -> acknowledged & revision under_review
set local role int_coordinator;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa45_ctx where k = 'pac_coord'), 'role', 'int_coordinator')::text, true);
select lives_ok(
  $$select api.pa_submission_acknowledge((select v::uuid from _pa45_ctx where k = 'sub1'), 2, 'Logged into PAC queue')$$,
  'PA-5: PAC coordinator acknowledges submission'
);

select is(
  (select status from api.pa_document_revisions where id = (select v::uuid from _pa45_ctx where k = 'rev1')),
  'under_review',
  'PA-5: acknowledged submission transitions revision to under_review'
);

-- 14. Internal qualified reviewer sees the document revision
set local role int_surveyor;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _pa45_ctx where k = 'qual_rev'), 'role', 'int_surveyor')::text, true);
select is(
  (select count(*)::int from api.pa_document_revisions where document_id = (select v::uuid from _pa45_ctx where k = 'doc1')),
  1,
  'PA-5: assigned PAC reviewer sees the document revision'
);

select * from finish();
rollback;
