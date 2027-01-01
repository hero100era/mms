-- pgTAP test suite for unified two-stage checklist workflow & section default_completion_stage
-- Covers:
--   1. core.checklist_section.default_completion_stage CRUD, detail exposure, version clone, item inheritance & override
--   2. Stage 1 (before_approval) onboard gate succeeds while Stage 2 (after_approval) items/particulars remain pending
--   3. In onboard_approved: Stage 1 items are locked; Stage 2 items, particulars, and evidence are editable via unified RPCs
--   4. Stage 2 completeness gate enforced at api.job_report_submit (before technical review)
--   5. Stage 2 items & particulars are sealed in content_hash and locked once submitted (under_review / approved)
--   6. Obsolete api.job_checklist_post_approval_update RPC is removed

begin;
set search_path = extensions, public;

select plan(18);

create temp table _ctx (
  org_id uuid,
  ship_id uuid,
  mgr_id uuid,
  lead_id uuid,
  rev_id uuid,
  job_id uuid,
  report_id uuid,
  survey_line_id uuid,
  doc_id uuid,
  tpl_code text,
  ver1_id uuid,
  ver2_id uuid,
  sec1_id int,
  sec2_id int,
  stage1_entry_id bigint,
  stage2_entry_id bigint,
  stage2_part_id bigint,
  ev_id uuid
);
grant select, insert, update on _ctx to public;

-- Seed isolated org, ship, users, clean evidence doc, and a two-stage checklist template
do $$
declare
  v_sha uuid;
  v_org uuid := 'f4900000-0000-0000-0000-000000000001';
  v_ship uuid := 'f4900000-0000-0000-0000-000000000010';
  v_mgr uuid := 'f4900000-0000-0000-0000-000000000031';
  v_mgr2 uuid := 'f4900000-0000-0000-0000-000000000036';
  v_lead uuid := 'f4900000-0000-0000-0000-000000000032';
  v_rev uuid := 'f4900000-0000-0000-0000-000000000034';
  v_job uuid := 'f4900000-0000-0000-0000-000000000050';
  v_doc uuid := 'f4900000-0000-0000-0000-000000000060';
  v_cat_id int;
  v_sa_id uuid;
begin
  select id into v_sha from core.org_unit where code = 'SHA' limit 1;
  select id into v_cat_id from core.survey_audit_catalog where is_active is true order by id limit 1;

  insert into party.organization (id, name, org_type, responsible_office_unit_id, status)
  values (v_org, 'TwoStage Test Shipping', 'company', v_sha, 'active')
  on conflict (id) do nothing;

  insert into fleet.ship (id, imo_number, name, flag_code, status, responsible_office_unit_id)
  values
    (v_ship, '9490002', 'MV Two Stage', 'PA', 'in_service', v_sha)
  on conflict (id) do nothing;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship, 'OT', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into fleet.ship_party (ship_id, org_id, party_role, valid)
  values (v_ship, v_org, 'registered_owner', tstzrange(now() - interval '1 day', null))
  on conflict do nothing;

  insert into iam.app_user (id, kind, status, display_name, email, entra_tenant_id, entra_object_id) values
    (v_mgr, 'internal', 'active', 'Manager TS', 'mgr-ts@mms.test', 'f4900000-0000-0000-0000-0000000000ff'::uuid, 'f4900000-0000-0000-0000-000000000131'::uuid),
    (v_mgr2, 'internal', 'active', 'Manager Publisher TS', 'mgr2-ts@mms.test', 'f4900000-0000-0000-0000-0000000000ff'::uuid, 'f4900000-0000-0000-0000-000000000136'::uuid),
    (v_lead, 'internal', 'active', 'Lead Surveyor TS', 'lead-ts@mms.test', 'f4900000-0000-0000-0000-0000000000ff'::uuid, 'f4900000-0000-0000-0000-000000000132'::uuid),
    (v_rev, 'internal', 'active', 'Reviewer TS', 'rev-ts@mms.test', 'f4900000-0000-0000-0000-0000000000ff'::uuid, 'f4900000-0000-0000-0000-000000000134'::uuid)
  on conflict (id) do nothing;

  insert into iam.staff_position (user_id, unit_id, job_title_code, job_family, valid, reason, set_by) values
    (v_mgr, v_sha, 'managers', 'management', tstzrange(now() - interval '1 day', null), 'test-ts', v_rev),
    (v_mgr2, v_sha, 'managers', 'management', tstzrange(now() - interval '1 day', null), 'test-ts', v_rev),
    (v_lead, v_sha, 'senior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test-ts', v_mgr),
    (v_rev, v_sha, 'senior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test-ts', v_mgr);

  insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
    (v_mgr, 'int_manager', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_rev, 'test-ts'),
    (v_mgr2, 'int_manager', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_rev, 'test-ts'),
    (v_lead, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test-ts'),
    (v_rev, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test-ts');

  insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, granted_by, grant_reason) values
    (v_lead, 'GEN', 'FIS_ANNUAL', 'Q', 'active', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_mgr, 'test-ts'),
    (v_rev, 'GEN', 'FIS_ANNUAL', 'L', 'active', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_mgr, 'test-ts');

  insert into fleet.survey_audit (ship_id, survey_catalog_id, description, last_held_date, place_held, due_date, window_from, window_to, schedule_status)
  values (v_ship, v_cat_id, 'Annual Class Survey', current_date - 365, 'Shanghai', current_date + 10, current_date - 60, current_date + 60, 'D')
  returning id into v_sa_id;

  insert into survey.job (id, job_type, org_id, ship_id, office_unit_id, handling_unit_id, lead_user_id, reviewer_user_id, job_status, location)
  values (v_job, 'survey', v_org, v_ship, v_sha, v_sha, v_lead, v_rev, 'executing', 'Shanghai');

  insert into core.document (id, entity_type, entity_id, doc_type, title, status, created_by, updated_by)
  values (v_doc, 'survey_job', v_job, 'photo', 'Post-Onboard Photo.jpg', 'active', v_lead, v_lead);

  insert into core.document_version (document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256, scan_status, created_by)
  values (v_doc, 1, 'test/post-onboard-photo.jpg', 'Post-Onboard Photo.jpg', 'image/jpeg', 1024, decode(repeat('aa', 32), 'hex'), 'clean', v_lead);

  insert into _ctx (org_id, ship_id, mgr_id, lead_id, rev_id, job_id, doc_id, tpl_code)
  values (v_org, v_ship, v_mgr, v_lead, v_rev, v_job, v_doc, 'TS-TEST-01');
end $$;

-- 1. Verify obsolete RPC is removed
select is(
  (select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'api' and p.proname = 'job_checklist_post_approval_update'),
  0,
  '1. Obsolete api.job_checklist_post_approval_update RPC is removed'
);

-- Manager configures template with Stage 1 section and Stage 2 default section
select set_config('request.jwt.claims', '{"sub":"f4900000-0000-0000-0000-000000000031","role":"int_manager"}', true);
set local role int_manager;

do $$
declare
  v_cat_id int;
  v_ver_id uuid;
  v_sec1 int;
  v_sec2 int;
  v_it1 int;
  v_it2 int;
  v_it3 int;
begin
  select id into v_cat_id from core.survey_audit_catalog where is_active is true order by id limit 1;
  perform api.checklist_template_upsert('TS-TEST-01', v_cat_id, 'Two Stage Test Checklist', '1.0', 'class_periodical', 'Test');
  select id into v_ver_id from core.checklist_template_version where checklist_template_code = 'TS-TEST-01' limit 1;

  v_sec1 := api.checklist_section_upsert('TS-TEST-01', 'ONBOARD', '1', 'Onboard Inspection', null, null, v_ver_id, 10, null, 'before_approval');
  -- Section 2 omits p_default_completion_stage to verify default is after_approval (post-onboard)
  v_sec2 := api.checklist_section_upsert('TS-TEST-01', 'OFFICE', '2', 'Post-Onboard Verification', null, null, v_ver_id, 20, null);

  -- Item 1 in sec1 inherits before_approval
  v_it1 := api.checklist_item_upsert(v_sec1, 1, 'Verify hull integrity onboard', 'TS-01', null, null, true, 10, null, null);
  -- Item 2 in sec2 with NULL p_completion_stage inherits after_approval from section default
  v_it2 := api.checklist_item_upsert(v_sec2, 1, 'Verify office UTM calibration report', 'TS-02', null, null, true, 10, null, null);
  -- Item 3 in sec2 explicitly overrides to before_approval
  v_it3 := api.checklist_item_upsert(v_sec2, 2, 'Check onboard certificates copy', 'TS-03', null, null, true, 20, null, 'before_approval');

  perform api.checklist_item_particular_upsert(v_it2, 'utm_firm', 'UTM Company Name', 'text', null, null, null, null, null, true, 10, null);

  update _ctx set ver1_id = v_ver_id, sec1_id = v_sec1, sec2_id = v_sec2;
end $$;

select is(
  (select cs.default_completion_stage from core.checklist_section cs where cs.id = (select sec2_id from _ctx)),
  'after_approval',
  '1b. New checklist section defaults to after_approval (post-onboard) when stage is omitted'
);

select is(
  (select ci.completion_stage from core.checklist_item ci where ci.code = 'TS-02'),
  'after_approval',
  '2. New checklist item inherits section default_completion_stage (after_approval)'
);

select is(
  (select ci.completion_stage from core.checklist_item ci where ci.code = 'TS-03'),
  'before_approval',
  '3. Explicit p_completion_stage overrides section default_completion_stage'
);

select is(
  (select s->>'defaultCompletionStage'
     from jsonb_array_elements((api.checklist_template_detail('TS-TEST-01'))->'sections') s
    where s->>'code' = 'OFFICE'),
  'after_approval',
  '4. checklist_template_detail exposes defaultCompletionStage on sections'
);

-- Publish via second manager (four-eyes) and verify clone copies default_completion_stage
reset role;
select set_config('request.jwt.claims', '{"sub":"f4900000-0000-0000-0000-000000000036","role":"int_manager"}', true);
set local role int_manager;

select lives_ok(
  $$select api.checklist_template_version_publish((select ver1_id from _ctx), current_date, 'Publish v1')$$,
  '5. Reviewer publishes two-stage template version'
);

do $$
declare
  v_ver2 uuid;
begin
  v_ver2 := api.checklist_template_version_clone((select ver1_id from _ctx), 'Draft v2');
  update _ctx set ver2_id = v_ver2;
end $$;

select is(
  (select cs.default_completion_stage
     from core.checklist_section cs
    where cs.template_version_id = (select ver2_id from _ctx)
      and cs.code = 'OFFICE'),
  'after_approval',
  '6. checklist_template_version_clone copies default_completion_stage to cloned draft sections'
);

reset role;

-- Lead surveyor opens report, initializes survey line with TS-TEST-01, logs attendance
select set_config('request.jwt.claims', '{"sub":"f4900000-0000-0000-0000-000000000032","role":"int_surveyor"}', true);
set local role int_surveyor;

do $$
declare
  v_job uuid;
  v_rep uuid;
  v_sa uuid;
  v_cat int;
  v_sl uuid;
  v_e1 bigint;
  v_e2 bigint;
  v_p2 bigint;
begin
  select job_id into v_job from _ctx;
  select id, survey_catalog_id into v_sa, v_cat from fleet.survey_audit where ship_id = (select ship_id from _ctx) limit 1;

  v_rep := api.job_report_open(v_job, 'class_periodical', 'Open two-stage report');
  v_sl := api.job_report_survey_line_upsert(v_job, null, v_sa, v_cat, 'Annual Survey', 'completed', null, true, false, null, null, current_date);
  perform api.job_survey_line_initialize(v_sl, 'TS-TEST-01');
  perform api.job_attendance_add(v_job, now() - interval '6 hours', now() - interval '1 hour', 'onboard_afloat', 'CNSHA', 'Berth 4', null, 'Attended onboard');

  -- Mark only Stage 1 (before_approval) items satisfactory; leave Stage 2 (TS-02) unexamined & particular empty
  perform api.job_checklist_section_batch_result(v_job, v_sl, 'X', null, null, null, true);

  select id into v_e1 from survey.checklist_entry where job_id = v_job and item_code = 'TS-01';
  select id into v_e2 from survey.checklist_entry where job_id = v_job and item_code = 'TS-02';
  select id into v_p2 from survey.checklist_entry_particular where checklist_entry_id = v_e2 limit 1;

  update _ctx
     set report_id = v_rep,
         survey_line_id = v_sl,
         stage1_entry_id = v_e1,
         stage2_entry_id = v_e2,
         stage2_part_id = v_p2;
end $$;

-- 7. Stage 1 Onboard Approval succeeds even though Stage 2 item & particular are still pending
select lives_ok(
  $$select api.job_report_onboard_approve((select report_id from _ctx), (select row_version from survey.job_report where id = (select report_id from _ctx)), 'Issue onboard statement', 'Shanghai', 'maintained', null, 'Capt. Smith', 'Master')$$,
  '7. Stage 1 onboard approval succeeds while Stage 2 (after_approval) item and particular are still pending'
);

-- 8. In onboard_approved: Stage 1 item is locked
select throws_like(
  $$select api.job_checklist_entry_upsert(
      (select job_id from _ctx),
      (select survey_line_id from _ctx),
      (select stage1_entry_id from _ctx),
      null, null, 'R', null, 'Try edit after onboard', null, null,
      (select row_version from survey.checklist_entry where id = (select stage1_entry_id from _ctx))
    )$$,
  '%report_not_editable%',
  '8. Stage 1 (before_approval) item is locked once report is onboard_approved'
);

-- 9. In onboard_approved: Submit for technical review is blocked while Stage 2 item is incomplete
select throws_like(
  $$select api.job_report_submit(
      (select report_id from _ctx),
      (select row_version from survey.job_report where id = (select report_id from _ctx)),
      'Try submit with incomplete Stage 2'
    )$$,
  '%after_approval_checklist_incomplete%',
  '9. job_report_submit blocks submission while Stage 2 item is unexamined'
);

-- 10. In onboard_approved: Stage 2 item update via unified job_checklist_entry_upsert succeeds
select lives_ok(
  $$select api.job_checklist_entry_upsert(
      (select job_id from _ctx),
      (select survey_line_id from _ctx),
      (select stage2_entry_id from _ctx),
      null, null, 'X', null, 'Verified in office', null, null,
      (select row_version from survey.checklist_entry where id = (select stage2_entry_id from _ctx))
    )$$,
  '10. Stage 2 (after_approval) item is editable in onboard_approved via unified job_checklist_entry_upsert'
);

-- 11. Submit is STILL blocked while Stage 2 required particular is empty
select throws_like(
  $$select api.job_report_submit(
      (select report_id from _ctx),
      (select row_version from survey.job_report where id = (select report_id from _ctx)),
      'Try submit with empty Stage 2 required particular'
    )$$,
  '%after_approval_checklist_incomplete%',
  '11. job_report_submit blocks submission while Stage 2 required particular is empty'
);

-- 12. In onboard_approved: Stage 2 particular update succeeds
select lives_ok(
  $$select api.job_checklist_particular_update(
      (select stage2_part_id from _ctx),
      'SGS Marine NDT Ltd.',
      (select row_version from survey.checklist_entry_particular where id = (select stage2_part_id from _ctx))
    )$$,
  '12. Stage 2 required particular is editable in onboard_approved'
);

-- 13 & 14. In onboard_approved: Stage 2 evidence attach and remove succeed
select lives_ok(
  $$update _ctx set ev_id = api.job_checklist_evidence_attach((select stage2_entry_id from _ctx), (select doc_id from _ctx), 'UTM calibration cert')$$,
  '13. Stage 2 evidence attach succeeds in onboard_approved'
);

select lives_ok(
  $$select api.job_checklist_evidence_remove((select ev_id from _ctx))$$,
  '14. Stage 2 evidence remove succeeds in onboard_approved'
);

-- 15. Now Stage 2 is complete -> job_report_submit succeeds and seals Stage 2 into content_hash
select lives_ok(
  $$select api.job_report_submit(
      (select report_id from _ctx),
      (select row_version from survey.job_report where id = (select report_id from _ctx)),
      'Submit complete report for technical review'
    )$$,
  '15. job_report_submit succeeds once Stage 2 item and required particular are complete'
);

-- 16. Verify onboard_content_hash != content_hash (Stage 1 hash excludes Stage 2; submit hash includes Stage 2)
select ok(
  (select onboard_content_hash is distinct from content_hash
     from survey.job_report where id = (select report_id from _ctx)),
  '16. content_hash seals Stage 2 entries while onboard_content_hash sealed only Stage 1'
);

-- 17. Once submitted (under_review), Stage 2 item is locked
select throws_like(
  $$select api.job_checklist_entry_upsert(
      (select job_id from _ctx),
      (select survey_line_id from _ctx),
      (select stage2_entry_id from _ctx),
      null, null, 'R', null, 'Try edit after submit', null, null,
      (select row_version from survey.checklist_entry where id = (select stage2_entry_id from _ctx))
    )$$,
  '%report_not_editable%',
  '17. Stage 2 (after_approval) item is locked once report is submitted for technical review'
);

select * from finish();
rollback;
