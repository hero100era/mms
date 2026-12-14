begin;
set local search_path = public, extensions;
select plan(12);

-- 1-4. R-01 & R-02 schema columns exist
select has_column('fleet', 'certificate', 'superseded_by_id', 'R-02: fleet.certificate.superseded_by_id exists');
select has_column('survey', 'certificate_line', 'posted_report_id', 'R-01: survey.certificate_line.posted_report_id exists');
select has_column('survey', 'survey_line', 'posted_report_id', 'R-01: survey.survey_line.posted_report_id exists');
select has_column('survey', 'finding_line', 'posted_report_id', 'R-01: survey.finding_line.posted_report_id exists');

-- 5. R-11: private.breakdown_event_append_only pins search_path = ''
select ok(
  exists (
    select 1
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'private'
       and p.proname = 'breakdown_event_append_only'
       and exists (
         select 1 from unnest(coalesce(p.proconfig, array[]::text[])) cfg
          where cfg = 'search_path=' or cfg = 'search_path=""'
       )
  ),
  'R-11: private.breakdown_event_append_only pins search_path = empty'
);

-- 6. D-03: private.record_survey_schedule_event rejects null ship_id
select throws_ok(
  $$select private.record_survey_schedule_event(null::uuid, 'window_updated')$$,
  '22023', null,
  'D-03: record_survey_schedule_event rejects null p_ship_id'
);

-- 7. D-03: private.record_survey_schedule_event rejects blank event_type
select throws_ok(
  $$select private.record_survey_schedule_event(gen_random_uuid(), '   ')$$,
  '22023', null,
  'D-03: record_survey_schedule_event rejects blank p_event_type'
);

-- 8. E-02 / R-07: private.document_latest_version_clean rejects 0-version doc and non-clean latest version
do $$
declare
  v_doc uuid := 'f9000000-0000-0000-0000-000000000001';
  v_user uuid := (select id from iam.app_user limit 1);
begin
  insert into core.document (id, entity_type, entity_id, title, doc_type, created_by)
  values (v_doc, 'ship', gen_random_uuid(), 'Tier A Test Doc', 'certificate', v_user);
end $$;

select is(
  private.document_latest_version_clean('f9000000-0000-0000-0000-000000000001'::uuid),
  false,
  'E-02: document_latest_version_clean returns false for 0-version document'
);

insert into core.document_version (id, document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256, scan_status, created_by)
select 'f9000000-0000-0000-0000-000000000011', 'f9000000-0000-0000-0000-000000000001', 1,
       'clean/test/v1.pdf', 'v1.pdf', 'application/pdf', 100, decode(repeat('a', 64), 'hex'), 'clean', (select id from iam.app_user limit 1);

select is(
  private.document_latest_version_clean('f9000000-0000-0000-0000-000000000001'::uuid),
  true,
  'R-07: document_latest_version_clean returns true when latest version (v1) is clean'
);

insert into core.document_version (id, document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256, scan_status, created_by)
select 'f9000000-0000-0000-0000-000000000012', 'f9000000-0000-0000-0000-000000000001', 2,
       'quarantine/test/v2.pdf', 'v2.pdf', 'application/pdf', 100, decode(repeat('b', 64), 'hex'), 'pending', (select id from iam.app_user limit 1);

select is(
  private.document_latest_version_clean('f9000000-0000-0000-0000-000000000001'::uuid),
  false,
  'R-07: document_latest_version_clean returns false when v2 is pending even though v1 was clean'
);

-- 11. U-01: only worker (and owner/superuser) has execute on private.document_version_record_scan
select is(
  (select count(*)::int
     from pg_roles r
     cross join pg_proc p
     join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'private'
      and p.proname = 'document_version_record_scan'
      and r.rolname in ('int_sysadmin', 'int_compliance', 'int_coordinator', 'int_manager', 'ext_user', 'web_anon')
      and has_function_privilege(r.rolname, p.oid, 'EXECUTE')),
  0,
  'U-01: no API/user role has execute on private.document_version_record_scan'
);

-- 12. Q-13: api.training_plan_create defaults p_require_approval to true
select ok(
  (select pg_get_function_arguments(p.oid) ~* 'p_require_approval boolean DEFAULT true'
     from pg_proc p
     join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'api'
      and p.proname = 'training_plan_create'
    limit 1),
  'Q-13: api.training_plan_create defaults p_require_approval to true'
);

select * from finish();
rollback;
