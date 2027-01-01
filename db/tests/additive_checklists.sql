begin;
set search_path = extensions, public;

select plan(12);

-- Seed test actors & ship for additive checklist composition tests (ADR-0041 Phase 2)
create temp table _temp (
  org_id uuid,
  unit_id uuid,
  ship_id uuid,
  ct_ship_id uuid,
  surveyor_id uuid,
  admin_id uuid,
  admin2_id uuid,
  job_id uuid,
  ct_job_id uuid,
  sl_ext_id uuid,
  sl_cr_id uuid,
  sl_cin_ct_id uuid,
  report_id uuid
);
grant all on _temp to public;

do $$
declare
  v_org_id uuid;
  v_unit_id uuid;
  v_ship_id uuid;
  v_ct_ship_id uuid;
  v_surveyor_id uuid;
  v_admin_id uuid;
  v_admin2_id uuid;
  v_job_id uuid;
  v_ct_job_id uuid;
  v_sl_ext_id uuid;
  v_sl_cr_id uuid;
  v_sl_cin_ct_id uuid;
  v_report_id uuid;
  v_cat_ext_id integer;
  v_cat_cr_id integer;
  v_cat_cin_id integer;
begin
  perform set_config('app.change_reason', 'ADR-0041 Phase 2 pgTAP setup', true);

  select id into v_org_id from party.organization limit 1;
  select id into v_unit_id from core.org_unit where active is true limit 1;

  insert into fleet.ship (name, imo_number, flag_code, gross_tonnage, keel_laid_date, status)
  values
    ('MV ADDITIVE TEST', '9911226', 'PA', 25000, date '2020-01-01', 'in_service')
  returning id into v_ship_id;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_id, 'BC', 'OT', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into fleet.ship (name, imo_number, flag_code, gross_tonnage, keel_laid_date, status)
  values
    ('MT CHEM ADDITIVE', '9911238', 'PA', 18000, date '2020-01-01', 'in_service')
  returning id into v_ct_ship_id;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ct_ship_id, 'CT', 'OT', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  select u.id, coalesce(ra.scope_unit_id, v_unit_id) into v_surveyor_id, v_unit_id
    from iam.app_user u
    join iam.role_assignment ra on ra.user_id = u.id and ra.db_role = 'int_surveyor' and ra.valid @> now()
   where u.status = 'active'
   limit 1;

  select u.id into v_admin_id
    from iam.app_user u
    join iam.role_assignment ra on ra.user_id = u.id and ra.db_role = 'int_sysadmin' and ra.valid @> now()
   where u.status = 'active'
   limit 1;

  select u.id into v_admin2_id
    from iam.app_user u
    join iam.role_assignment ra on ra.user_id = u.id and ra.db_role = 'int_manager' and ra.valid @> now()
   where u.status = 'active' and u.id <> v_admin_id
   limit 1;

  -- Ensure CLS-AS-01, CLS-EXT-A, HSSC-SC-A, HSSC-SC-IN, HSSC-SC-R are published for initialization tests
  update core.checklist_template_version
     set status = 'published',
         effective_from = coalesce(effective_from, current_date),
         published_at = coalesce(published_at, now())
   where checklist_template_code in ('CLS-AS-01', 'CLS-EXT-A', 'HSSC-SC-A', 'HSSC-SC-IN', 'HSSC-SC-R')
     and status = 'draft';

  update core.checklist_template
     set status = 'published', is_active = true
   where code in ('CLS-AS-01', 'CLS-EXT-A', 'HSSC-SC-A', 'HSSC-SC-IN', 'HSSC-SC-R');

  select id into v_cat_ext_id from core.survey_audit_catalog where code = 'CL-EXT-A' limit 1;
  select id into v_cat_cr_id from core.survey_audit_catalog where code = 'SC-R' limit 1;
  select id into v_cat_cin_id from core.survey_audit_catalog where code = 'SC-IN' limit 1;

  insert into survey.job (
    job_type, report_workflow_type_code, ship_id, org_id, office_unit_id,
    handling_unit_id, lead_user_id, job_status, location, commenced_date,
    created_by, updated_by
  ) values (
    'survey', 'class_periodical', v_ship_id, v_org_id, v_unit_id,
    v_unit_id, v_surveyor_id, 'executing', 'Rotterdam', current_date,
    v_surveyor_id, v_surveyor_id
  ) returning id into v_job_id;

  insert into survey.job_report (
    job_id, revision_no, workflow_type_code, status, prepared_by, created_by, updated_by
  ) values (
    v_job_id, 1, 'class_periodical', 'draft', v_surveyor_id, v_surveyor_id, v_surveyor_id
  ) returning id into v_report_id;

  insert into survey.survey_line (job_id, survey_catalog_id, description)
  values (v_job_id, v_cat_ext_id, 'Class Renewal Extension Annual-Scope Survey')
  returning id into v_sl_ext_id;

  insert into survey.survey_line (job_id, survey_catalog_id, description)
  values (v_job_id, v_cat_cr_id, 'Safety Construction Renewal Survey')
  returning id into v_sl_cr_id;

  insert into survey.job (
    job_type, report_workflow_type_code, ship_id, org_id, office_unit_id,
    handling_unit_id, lead_user_id, job_status, location, commenced_date,
    created_by, updated_by
  ) values (
    'survey', 'class_periodical', v_ct_ship_id, v_org_id, v_unit_id,
    v_unit_id, v_surveyor_id, 'executing', 'Houston', current_date,
    v_surveyor_id, v_surveyor_id
  ) returning id into v_ct_job_id;

  insert into survey.job_report (
    job_id, revision_no, workflow_type_code, status, prepared_by, created_by, updated_by
  ) values (
    v_ct_job_id, 1, 'class_periodical', 'draft', v_surveyor_id, v_surveyor_id, v_surveyor_id
  );

  insert into survey.survey_line (job_id, survey_catalog_id, description)
  values (v_ct_job_id, v_cat_cin_id, 'Safety Construction Intermediate Survey')
  returning id into v_sl_cin_ct_id;

  insert into _temp values (
    v_org_id, v_unit_id, v_ship_id, v_ct_ship_id,
    v_surveyor_id, v_admin_id, v_admin2_id,
    v_job_id, v_ct_job_id, v_sl_ext_id, v_sl_cr_id, v_sl_cin_ct_id, v_report_id
  );
end $$;

-- 1. Seeded HSSC A.1207 includes exist
select ok(
  (select count(*) >= 40 from core.checklist_section_include),
  'Seeded HSSC A.1207 + PR1C declarative checklist_section_include rows are present'
);

-- 2. Initialize CLS-EXT-A on CL-EXT-A survey line and verify inherited CLS-AS-01 + primary PR1C items
do $$
declare
  v_t _temp;
begin
  select * into v_t from _temp;
  perform set_config('request.jwt.claims', json_build_object('sub', v_t.surveyor_id::text, 'role', 'int_surveyor', 'active_role', 'int_surveyor')::text, true);
  perform set_config('app.change_reason', 'Initialize CLS-EXT-A checklist', true);
  perform api.job_survey_line_initialize(v_t.sl_ext_id, 'CLS-EXT-A', null, 'PA');
end $$;

select is(
  (select count(*)::int from survey.checklist_entry ce join _temp t on t.sl_ext_id = ce.survey_line_id where ce.scope_origin = 'inherited' and ce.source_template_code = 'CLS-AS-01'),
  3,
  'CLS-EXT-A materializes all 3 inherited items from CLS-AS-01 with source_template_code = CLS-AS-01'
);

select is(
  (select count(*)::int from survey.checklist_entry ce join _temp t on t.sl_ext_id = ce.survey_line_id where ce.scope_origin = 'primary' and ce.source_template_code = 'CLS-EXT-A'),
  3,
  'CLS-EXT-A materializes all 3 primary IACS PR1C delta items with source_template_code = CLS-EXT-A'
);

select ok(
  exists (
    select 1
      from survey.job_checklist jc
      join _temp t on t.sl_ext_id = jc.survey_line_id
     where jsonb_array_length(jc.applicability_snapshot->'resolvedTemplates') = 2
       and exists (
         select 1 from jsonb_array_elements(jc.applicability_snapshot->'resolvedTemplates') elem
          where elem->>'templateCode' = 'CLS-AS-01' and elem->>'scopeOrigin' = 'inherited'
       )
  ),
  'job_checklist.applicability_snapshot records resolvedTemplates with CLS-AS-01 inherited provenance'
);

-- 5. job_report_detail exposes sourceTemplateCode and scopeOrigin on checklistEntries
select ok(
  (
    select exists (
      select 1
        from jsonb_array_elements(
          (
            select api.job_report_detail(t.report_id)->'content'->'checklistEntries'
              from _temp t
          )
        ) e
       where e->>'sourceTemplateCode' = 'CLS-AS-01'
         and e->>'scopeOrigin' = 'inherited'
    )
  ),
  'api.job_report_detail exposes sourceTemplateCode and scopeOrigin on checklistEntries'
);

-- 6. Transitive 2-hop HSSC expansion: HSSC-SC-R (CR-2.4.2) -> HSSC-SC-IN (CIn-2.3.2) -> HSSC-SC-A (CA-2.2.2)
do $$
declare
  v_t _temp;
begin
  select * into v_t from _temp;
  perform set_config('request.jwt.claims', json_build_object('sub', v_t.surveyor_id::text, 'role', 'int_surveyor', 'active_role', 'int_surveyor')::text, true);
  perform api.job_survey_line_initialize(v_t.sl_cr_id, 'HSSC-SC-R', null, 'PA');
end $$;

select ok(
  exists (
    select 1
      from survey.checklist_entry ce
      join _temp t on t.sl_cr_id = ce.survey_line_id
     where ce.section_code = 'CR-2.4.2'
       and ce.source_template_code = 'HSSC-SC-A'
       and ce.scope_origin = 'inherited'
  ),
  'HSSC-SC-R transitively expands HSSC-SC-A items (2 hops via HSSC-SC-IN) under host section CR-2.4.2'
);

select ok(
  exists (
    select 1
      from survey.checklist_entry ce
      join _temp t on t.sl_cr_id = ce.survey_line_id
     where ce.section_code = 'CR-2.4.2'
       and ce.source_template_code = 'HSSC-SC-IN'
       and ce.scope_origin = 'inherited'
  ),
  'HSSC-SC-R includes HSSC-SC-IN delta items under host section CR-2.4.2'
);

-- 8 & 9. Exclude item codes + host-section vessel-type condition (Chemical Tanker on HSSC-SC-IN)
do $$
declare
  v_t _temp;
begin
  select * into v_t from _temp;
  perform set_config('request.jwt.claims', json_build_object('sub', v_t.surveyor_id::text, 'role', 'int_surveyor', 'active_role', 'int_surveyor')::text, true);
  perform api.job_survey_line_initialize(v_t.sl_cin_ct_id, 'HSSC-SC-IN', null, 'PA');
end $$;

select ok(
  exists (
    select 1
      from survey.checklist_entry ce
      join _temp t on t.sl_cin_ct_id = ce.survey_line_id
     where ce.section_code = 'CIn-2.3.4'
       and ce.item_code = 'CA-2.2.3.1'
       and ce.is_applicable is true
       and ce.source_template_code = 'HSSC-SC-A'
       and ce.scope_origin = 'inherited'
  ),
  'Chemical Tanker HSSC-SC-IN inherits CA-2.2.3.1 under host section CIn-2.3.4 as applicable (host CT condition governs over source OT condition)'
);

select ok(
  not exists (
    select 1
      from survey.checklist_entry ce
      join _temp t on t.sl_cin_ct_id = ce.survey_line_id
     where ce.section_code = 'CIn-2.3.4'
       and ce.item_code in ('CA-2.2.3.16', 'CA-2.2.3.18')
  ),
  'exclude_item_codes omits CA-2.2.3.16 and CA-2.2.3.18 from CIn-2.3.4'
);

-- 10. Clone preserves checklist_section_include rows
do $$
declare
  v_t _temp;
  v_src_id uuid;
begin
  select * into v_t from _temp;
  perform set_config('request.jwt.claims', json_build_object('sub', v_t.admin_id::text, 'role', 'int_sysadmin', 'active_role', 'int_sysadmin')::text, true);
  select id into v_src_id from core.checklist_template_version where checklist_template_code = 'CLS-EXT-A' and status = 'published' limit 1;
  perform api.checklist_template_version_clone(v_src_id, 'Test clone preserves includes');
end $$;

select is(
  (
    select count(*)::int
      from core.checklist_section_include csi
      join core.checklist_section cs on cs.id = csi.section_id
      join core.checklist_template_version tv on tv.id = cs.template_version_id
     where tv.checklist_template_code = 'CLS-EXT-A'
       and tv.status = 'draft'
  ),
  2,
  'api.checklist_template_version_clone copies checklist_section_include rows'
);

-- 11. Publish-time DAG cycle check rejects circular include (CLS-AS-01 v2 -> CLS-EXT-A -> CLS-AS-01)
do $$
declare
  v_t _temp;
  v_as_v1 uuid;
  v_as_v2 uuid;
  v_sec_hull integer;
begin
  select * into v_t from _temp;
  perform set_config('request.jwt.claims', json_build_object('sub', v_t.admin_id::text, 'role', 'int_sysadmin', 'active_role', 'int_sysadmin')::text, true);

  select id into v_as_v1
    from core.checklist_template_version
   where checklist_template_code = 'CLS-AS-01' and status = 'published'
   limit 1;

  v_as_v2 := api.checklist_template_version_clone(v_as_v1, 'Cycle test draft');

  select id into v_sec_hull
    from core.checklist_section
   where template_version_id = v_as_v2 and code = 'HULL';

  -- Introduce cycle: CLS-AS-01:HULL -> CLS-EXT-A:EXT-HULL -> CLS-AS-01:HULL
  insert into core.checklist_section_include (section_id, include_template_code, include_section_code, sort_order)
  values (v_sec_hull, 'CLS-EXT-A', 'EXT-HULL', 5);

  -- Switch to second admin for four-eyes publish check
  perform set_config('request.jwt.claims', json_build_object('sub', v_t.admin2_id::text, 'role', 'int_manager', 'active_role', 'int_manager')::text, true);
end $$;

select throws_like(
  $$
    select api.checklist_template_version_publish(
      (select id from core.checklist_template_version where checklist_template_code = 'CLS-AS-01' and status = 'draft' limit 1),
      current_date,
      'Attempt cycle publish'
    )
  $$,
  '%checklist_include_cycle_detected%',
  'api.checklist_template_version_publish rejects circular section includes with checklist_include_cycle_detected'
);

-- 12. Historical snapshot immutability: adding an item to CLS-AS-01 v2 (after removing cycle) and publishing does not mutate initialized CLS-EXT-A entries
do $$
declare
  v_t _temp;
  v_as_v2 uuid;
  v_sec_hull integer;
begin
  select * into v_t from _temp;
  perform set_config('request.jwt.claims', json_build_object('sub', v_t.admin_id::text, 'role', 'int_sysadmin', 'active_role', 'int_sysadmin')::text, true);

  select id into v_as_v2
    from core.checklist_template_version
   where checklist_template_code = 'CLS-AS-01' and status = 'draft'
   limit 1;

  select id into v_sec_hull
    from core.checklist_section
   where template_version_id = v_as_v2 and code = 'HULL';

  delete from core.checklist_section_include where section_id = v_sec_hull;

  insert into core.checklist_item (section_id, code, item_number, content, reg_reference, is_mandatory, sort_order)
  values (v_sec_hull, 'HULL-NEW-V2', 99, 'New v2 annual hull item added after prior survey initialized', 'IACS UR Z7', true, 99);

  perform set_config('request.jwt.claims', json_build_object('sub', v_t.admin2_id::text, 'role', 'int_manager', 'active_role', 'int_manager')::text, true);
  perform api.checklist_template_version_publish(v_as_v2, current_date, 'Add v2 item');
end $$;

select is(
  (select count(*)::int from survey.checklist_entry ce join _temp t on t.sl_ext_id = ce.survey_line_id),
  6,
  'Publishing a new version of included base template CLS-AS-01 does not mutate already-initialized CLS-EXT-A survey entries'
);

select * from finish();
rollback;
