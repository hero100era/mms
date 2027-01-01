-- pgTAP regression tests for Code Review Rectification Findings F-03 through F-10:
--   F-03: api.finding_comment_close evidence & field-job completion/attendance/report verification
--   F-04: api.finding_comment_postpone flag concurrence doc status/scan/ownership verification
--   F-05: api.finding_comment_postpone date bounds (non-null, future, extending, window cap)
--   F-06: Uniform portal_visible_party_roles enforcement across jobs, client reports, documents, previews
--   F-07: api.ship_certificate_create blocks non-manager 'RINA' issuance while preserving external onboarding
--   F-08: Unassigned lead/reviewer fails closed in SoD/report RPCs; int_manager review bypass removed
--   F-09: Returning an approved report requires designated reviewer + release_action_code qualification
--   F-10: Provisional survey cycles return 'provisional' validity and are excluded from overdue worklist

begin;
set local search_path = public, extensions;

\i db/seed/010_core_reference.sql
\i db/seed/020_iam_reference.sql
\i db/seed/025_qual_reference.sql

select plan(27);

do $$
declare
  v_sha uuid := (select id from core.org_unit where code = 'SHA');
  v_flag text := (select code from core.flag limit 1);
  v_org uuid := 'f1000000-0000-0000-0000-000000000001';
  v_ship uuid := 'f1000000-0000-0000-0000-000000000010';
  v_ship2 uuid := 'f1000000-0000-0000-0000-000000000011';
  v_ext_user uuid := 'f1000000-0000-0000-0000-000000000021';
  v_mgr uuid := 'f1000000-0000-0000-0000-000000000031';
  v_surv uuid := 'f1000000-0000-0000-0000-000000000032';
  v_rev uuid := 'f1000000-0000-0000-0000-000000000033';
  v_job_unassigned uuid := 'f1000000-0000-0000-0000-000000000040';
  v_job_draft uuid := 'f1000000-0000-0000-0000-000000000041';
  v_job_inprog uuid := 'f1000000-0000-0000-0000-000000000042';
  v_job_report uuid := 'f1000000-0000-0000-0000-000000000043';
  v_job_ship2 uuid := 'f1000000-0000-0000-0000-000000000044';
  v_finding_close uuid := 'f1000000-0000-0000-0000-000000000050';
  v_finding_postpone uuid := 'f1000000-0000-0000-0000-000000000051';
  v_doc_clean uuid := 'f1000000-0000-0000-0000-000000000060';
  v_doc_pending uuid := 'f1000000-0000-0000-0000-000000000061';
  v_doc_other_ship uuid := 'f1000000-0000-0000-0000-000000000062';
  v_report_approved uuid := 'f1000000-0000-0000-0000-000000000070';
  v_cert_prov uuid := 'f1000000-0000-0000-0000-000000000080';
  v_cycle_prov uuid := 'f1000000-0000-0000-0000-000000000081';
  v_req_ship uuid := 'f1000000-0000-0000-0000-000000000090';
  v_doc_req uuid := 'f1000000-0000-0000-0000-000000000091';
  v_cat_id int := (select id from core.survey_audit_catalog where certificate_type_code = 'SC' and survey_audit_type_code = 'A' limit 1);
begin
  -- Organization with portal visibility restricted to registered_owner only (excludes agent)
  insert into party.organization (id, name, org_type, status, responsible_office_unit_id, portal_visible_party_roles)
  values (v_org, 'F03-F10 Test Shipping Co', 'company', 'active', v_sha, array['registered_owner']);

  insert into fleet.ship (id, name, imo_number, flag_code, responsible_office_unit_id, status)
  values
    (v_ship, 'MV REVIEW ALPHA', '9000106', v_flag, v_sha, 'in_service'),
    (v_ship2, 'MV REVIEW BETA', '9000118', v_flag, v_sha, 'in_service');
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship, 'GC', 'GC', true),
    (v_ship2, 'GC', 'GC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  -- Org is only an 'agent' on v_ship (excluded by portal_visible_party_roles)
  insert into fleet.ship_party (ship_id, org_id, party_role, valid)
  values (v_ship, v_org, 'agent', tstzrange(now() - interval '1 day', null));

  insert into iam.app_user (id, kind, display_name, email, status, entra_tenant_id, entra_object_id) values
    (v_ext_user, 'external', 'Ext Agent', 'ext_f06@test.local', 'active', null, null),
    (v_mgr, 'internal', 'Mgr F', 'mgr_f@test.local', 'active', '00000000-0000-0000-0000-000000000001', 'f1000000-0000-0000-0000-000000000131'),
    (v_surv, 'internal', 'Surv F', 'surv_f@test.local', 'active', '00000000-0000-0000-0000-000000000001', 'f1000000-0000-0000-0000-000000000132'),
    (v_rev, 'internal', 'Rev F', 'rev_f@test.local', 'active', '00000000-0000-0000-0000-000000000001', 'f1000000-0000-0000-0000-000000000133');

  insert into iam.org_membership (user_id, org_id, member_role, valid, granted_by)
  values (v_ext_user, v_org, 'viewer', tstzrange(now() - interval '1 day', null), v_mgr);

  insert into iam.staff_position (user_id, job_title_code, job_family, unit_id, valid, set_by, reason) values
    (v_mgr, 'managers', 'management', v_sha, tstzrange(now() - interval '1 day', null), v_rev, 'seed'),
    (v_surv, 'surveyors', 'survey', v_sha, tstzrange(now() - interval '1 day', null), v_mgr, 'seed'),
    (v_rev, 'senior_surveyors', 'survey', v_sha, tstzrange(now() - interval '1 day', null), v_mgr, 'seed');

  insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
    (v_mgr, 'int_manager', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_rev, 'seed'),
    (v_surv, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'seed'),
    (v_rev, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'seed');

  -- Reviewer initially has Trainee (T) only (no survey.report.release) to test F-09
  insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, granted_by, grant_reason) values
    (v_surv, 'GEN', 'FIS_ANNUAL', 'Q', 'active', tstzrange(now() - interval '1 day', null), v_mgr, 'seed'),
    (v_rev, 'GEN', 'FIS_ANNUAL', 'T', 'active', tstzrange(now() - interval '1 day', null), v_mgr, 'seed'),
    (v_mgr, 'GEN', 'FIS_ANNUAL', 'L', 'active', tstzrange(now() - interval '1 day', null), v_rev, 'seed');

  -- Jobs
  insert into survey.job (id, job_type, ship_id, org_id, office_unit_id, job_status, lead_user_id, reviewer_user_id, created_by, updated_by) values
    (v_job_unassigned, 'survey', v_ship, v_org, v_sha, 'draft', null, null, v_mgr, v_mgr),
    (v_job_draft, 'survey', v_ship, v_org, v_sha, 'draft', v_surv, v_rev, v_mgr, v_mgr),
    (v_job_inprog, 'survey', v_ship, v_org, v_sha, 'executing', v_surv, v_rev, v_mgr, v_mgr),
    (v_job_report, 'survey', v_ship, v_org, v_sha, 'pending_review', v_surv, v_rev, v_mgr, v_mgr),
    (v_job_ship2, 'survey', v_ship2, v_org, v_sha, 'executing', v_surv, v_rev, v_mgr, v_mgr);

  -- Documents: clean on v_ship, pending scan on v_ship, clean on v_ship2
  insert into core.document (id, entity_type, entity_id, doc_type, title, status, created_by, updated_by) values
    (v_doc_clean, 'survey_job', v_job_inprog, 'evidence', 'Clean Evidence Doc', 'active', v_surv, v_surv),
    (v_doc_pending, 'survey_job', v_job_inprog, 'flag_concurrence', 'Pending Scan Doc', 'active', v_surv, v_surv),
    (v_doc_other_ship, 'survey_job', v_job_ship2, 'evidence', 'Other Ship Doc', 'active', v_surv, v_surv);

  insert into core.document_version (document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256, scan_status, created_by) values
    (v_doc_clean, 1, 'test/clean.pdf', 'clean.pdf', 'application/pdf', 1024, decode(repeat('a', 64), 'hex'), 'clean', v_surv),
    (v_doc_pending, 1, 'test/pending.pdf', 'pending.pdf', 'application/pdf', 1024, decode(repeat('b', 64), 'hex'), 'pending', v_surv),
    (v_doc_other_ship, 1, 'test/other.pdf', 'other.pdf', 'application/pdf', 1024, decode(repeat('c', 64), 'hex'), 'clean', v_surv);

  -- Open non-statutory findings on v_ship
  insert into fleet.finding_comment (
    id, ship_id, org_id, finding_type, date_issued, due_date, status, subject, body, created_by, updated_by
  ) values
    (v_finding_close, v_ship, v_org, 'C', current_date - 5, current_date + 30, 'O', 'Close test', 'Verify closure guards', v_surv, v_surv),
    (v_finding_postpone, v_ship, v_org, 'C', current_date - 5, current_date + 30, 'O', 'Postpone test', 'Verify postpone guards', v_surv, v_surv);

  -- Approved report on v_job_report (for F-08 / F-09 tests)
  insert into survey.job_report (
    id, job_id, revision_no, workflow_type_code, status,
    prepared_by, onboard_approved_by, onboard_approved_at,
    reviewed_by, reviewed_at, created_by, updated_by
  ) values (
    v_report_approved, v_job_report, 1, 'class_periodical', 'approved',
    v_surv, v_surv, now(),
    v_rev, now(), v_surv, v_rev
  );

  -- Provisional certificate + provisional survey cycle with past window_to (for F-10)
  insert into fleet.certificate (
    id, ship_id, cert_code, issuing_society_code, status, validity_type, category, internal_category,
    issue_date, expiry_date, created_by, updated_by
  ) values (
    v_cert_prov, v_ship, 'SC', 'RINA', 'V', 'I', 'C', 'CL',
    current_date - 120, current_date + 60, v_mgr, v_mgr
  );

  insert into fleet.survey_cycle (
    id, ship_id, cycle_kind, certificate_id, anniversary_month, anniversary_day,
    cycle_start_date, cycle_expiry_date, status, is_provisional, created_by, updated_by
  ) values (
    v_cycle_prov, v_ship, 'class', null,
    extract(month from current_date)::int, extract(day from current_date)::int,
    current_date - 120, current_date + 60, 'active', true, v_mgr, v_mgr
  );

  insert into fleet.survey_audit (
    ship_id, certificate_type_code, certificate_id, survey_catalog_id, survey_cycle_id,
    description, place_held, due_date, window_from, window_to, schedule_status, created_by, updated_by
  ) values (
    v_ship, 'SC', v_cert_prov, v_cat_id, v_cycle_prov,
    'Provisional annual survey', 'Shanghai',
    current_date - 40, current_date - 100, current_date - 10, 'D', v_mgr, v_mgr
  );

  -- Ship-linked survey request + item + document (for F-17 negative tests)
  insert into survey.survey_request (
    id, request_no, request_kind, org_id, ship_id, office_unit_id, status, port_name, created_by, updated_by
  ) values (
    v_req_ship, 'SR-F17-001', 'ship', v_org, v_ship, v_sha, 'submitted', 'Shanghai', v_ext_user, v_ext_user
  );

  insert into survey.survey_request_item (
    survey_request_id, survey_catalog_id, created_by, updated_by
  ) values (
    v_req_ship, v_cat_id, v_ext_user, v_ext_user
  );

  insert into core.document (id, entity_type, entity_id, doc_type, title, status, created_by, updated_by)
  values (v_doc_req, 'survey_request', v_req_ship, 'application', 'Excluded Ship Request Doc', 'active', v_ext_user, v_ext_user);
end $$;

-- ============================================================================
-- F-03: api.finding_comment_close
-- ============================================================================
select set_config('request.jwt.claims', '{"sub":"f1000000-0000-0000-0000-000000000032","role":"int_surveyor"}', true);
set local role int_surveyor;

select throws_ok(
  $$select api.finding_comment_close(
      'f1000000-0000-0000-0000-000000000050'::uuid,
      'f1000000-0000-0000-0000-000000000041'::uuid,
      'Closing via draft job',
      'f1000000-0000-0000-0000-000000000060'::uuid
    )$$,
  '22023',
  'closing_job_not_eligible',
  'F-03: finding_comment_close rejects closing via a draft field job'
);

select throws_ok(
  $$select api.finding_comment_close(
      'f1000000-0000-0000-0000-000000000050'::uuid,
      'f1000000-0000-0000-0000-000000000042'::uuid,
      'Closing without attendance or report',
      'f1000000-0000-0000-0000-000000000060'::uuid
    )$$,
  '22023',
  'closing_job_attendance_or_approval_required',
  'F-03: finding_comment_close rejects field job lacking attendance or approved/released report'
);

-- Add surveyor attendance to v_job_inprog, then test evidence doc guards & success
reset role;
insert into survey.attendance_record (job_id, user_id, attended_from, attended_to, attendance_mode, created_by, updated_by)
values ('f1000000-0000-0000-0000-000000000042'::uuid, 'f1000000-0000-0000-0000-000000000032'::uuid, now() - interval '2 hours', now() - interval '1 hour', 'onboard_afloat', 'f1000000-0000-0000-0000-000000000032'::uuid, 'f1000000-0000-0000-0000-000000000032'::uuid);

select set_config('request.jwt.claims', '{"sub":"f1000000-0000-0000-0000-000000000032","role":"int_surveyor"}', true);
set local role int_surveyor;

select throws_ok(
  $$select api.finding_comment_close(
      'f1000000-0000-0000-0000-000000000050'::uuid,
      'f1000000-0000-0000-0000-000000000042'::uuid,
      'Closing without evidence',
      null
    )$$,
  '22023',
  'evidence_document_required',
  'F-03: finding_comment_close rejects NULL evidence document'
);

select throws_ok(
  $$select api.finding_comment_close(
      'f1000000-0000-0000-0000-000000000050'::uuid,
      'f1000000-0000-0000-0000-000000000042'::uuid,
      'Closing with pending scan doc',
      'f1000000-0000-0000-0000-000000000061'::uuid
    )$$,
  '22023',
  'document_scan_not_clean',
  'F-03: finding_comment_close rejects unscanned/pending evidence document'
);

select throws_ok(
  $$select api.finding_comment_close(
      'f1000000-0000-0000-0000-000000000050'::uuid,
      'f1000000-0000-0000-0000-000000000042'::uuid,
      'Closing with other ship doc',
      'f1000000-0000-0000-0000-000000000062'::uuid
    )$$,
  '22023',
  'document_job_mismatch',
  'F-03: finding_comment_close rejects evidence document from another job/ship'
);

select lives_ok(
  $$select api.finding_comment_close(
      'f1000000-0000-0000-0000-000000000050'::uuid,
      'f1000000-0000-0000-0000-000000000042'::uuid,
      'Verified onboard repair with photographic evidence',
      'f1000000-0000-0000-0000-000000000060'::uuid
    )$$,
  'F-03: finding_comment_close succeeds with attendance and clean evidence document'
);

-- ============================================================================
-- F-04 & F-05: api.finding_comment_postpone
-- ============================================================================
reset role;
select set_config('request.jwt.claims', '{"sub":"f1000000-0000-0000-0000-000000000031","role":"int_manager"}', true);
set local role int_manager;
select throws_ok(
  $$select api.finding_comment_postpone(
      'f1000000-0000-0000-0000-000000000051'::uuid,
      null,
      'Null date test',
      'Mitigation',
      null
    )$$,
  '22023',
  'new_due_date_required',
  'F-05: finding_comment_postpone rejects NULL new due date'
);

select throws_ok(
  $$select api.finding_comment_postpone(
      'f1000000-0000-0000-0000-000000000051'::uuid,
      current_date - 1,
      'Past date test',
      'Mitigation',
      null
    )$$,
  '22023',
  'new_due_date_must_be_future',
  'F-05: finding_comment_postpone rejects past due date'
);

select throws_ok(
  $$select api.finding_comment_postpone(
      'f1000000-0000-0000-0000-000000000051'::uuid,
      current_date + 10,
      'Shorter than existing due date',
      'Mitigation',
      null
    )$$,
  '22023',
  'new_due_date_must_exceed_current_due_date',
  'F-05: finding_comment_postpone rejects non-extending due date'
);

select throws_ok(
  $$select api.finding_comment_postpone(
      'f1000000-0000-0000-0000-000000000051'::uuid,
      (current_date + 30 + interval '7 months')::date,
      'Too far in future',
      'Mitigation',
      null
    )$$,
  '22023',
  'postponement_exceeds_maximum_window',
  'F-05: finding_comment_postpone rejects >6 month postponement on non-statutory finding'
);

select throws_ok(
  $$select api.finding_comment_postpone(
      'f1000000-0000-0000-0000-000000000051'::uuid,
      current_date + 60,
      'Pending concurrence doc',
      'Mitigation',
      'f1000000-0000-0000-0000-000000000061'::uuid
    )$$,
  '22023',
  'document_scan_not_clean',
  'F-04: finding_comment_postpone rejects unscanned/pending flag concurrence document'
);

select throws_ok(
  $$select api.finding_comment_postpone(
      'f1000000-0000-0000-0000-000000000051'::uuid,
      current_date + 60,
      'Wrong ship concurrence doc',
      'Mitigation',
      'f1000000-0000-0000-0000-000000000062'::uuid
    )$$,
  '22023',
  'document_ship_mismatch',
  'F-04: finding_comment_postpone rejects flag concurrence document from another ship'
);

select lives_ok(
  $$select api.finding_comment_postpone(
      'f1000000-0000-0000-0000-000000000051'::uuid,
      current_date + 60,
      'Valid 30-day extension',
      'Temporary operational restriction in place',
      'f1000000-0000-0000-0000-000000000060'::uuid
    )$$,
  'F-04/F-05: finding_comment_postpone succeeds with valid date and clean concurrence document'
);

-- ============================================================================
-- F-06: Uniform portal_visible_party_roles enforcement
-- ============================================================================
reset role;
select set_config('request.jwt.claims', '{"sub":"f1000000-0000-0000-0000-000000000021","role":"ext_user"}', true);
set local role ext_user;

select is(
  (select count(*)::int from api.client_jobs where ship_id = 'f1000000-0000-0000-0000-000000000010'::uuid),
  0,
  'F-06: ext_user sees 0 jobs on ship whose party_role is excluded by portal_visible_party_roles'
);

select is(
  (select count(*)::int from api.client_job_reports('f1000000-0000-0000-0000-000000000010'::uuid)),
  0,
  'F-06: ext_user sees 0 client_job_reports on ship excluded by portal_visible_party_roles'
);

select throws_ok(
  $$select api.ship_notation_preview_string('f1000000-0000-0000-0000-000000000010'::uuid, null, null, null)$$,
  '42501',
  'insufficient_privilege',
  'F-06: ship_notation_preview_string blocks ext_user when ship party_role is excluded'
);

select is(
  (select count(*)::int from survey.survey_request where id = 'f1000000-0000-0000-0000-000000000090'::uuid),
  0,
  'F-17: ext_user sees 0 ship-linked survey_request rows when ship party_role is excluded'
);

select is(
  (select count(*)::int from survey.survey_request_item where survey_request_id = 'f1000000-0000-0000-0000-000000000090'::uuid),
  0,
  'F-17: ext_user sees 0 ship-linked survey_request_item rows when ship party_role is excluded'
);

select is(
  private.can_read_document('f1000000-0000-0000-0000-000000000091'::uuid),
  false,
  'F-17: ext_user cannot read document attached to ship-linked survey_request when ship party_role is excluded'
);

select is(
  (select count(*)::int from fleet.finding_comment where ship_id = 'f1000000-0000-0000-0000-000000000010'::uuid),
  0,
  'F-17: ext_user sees 0 ship-linked finding_comment rows even when org_id matches if party_role is excluded'
);

-- ============================================================================
-- F-07: api.ship_certificate_create MMS issuance guard
-- ============================================================================
reset role;
select set_config('request.jwt.claims', '{"sub":"f1000000-0000-0000-0000-000000000032","role":"int_surveyor"}', true);
set local role int_surveyor;

select throws_ok(
  $$select api.ship_certificate_create(
      'f1000000-0000-0000-0000-000000000010'::uuid,
      'SC', current_date, 'RINA', 'V', 'F', 'C', 'CL',
      current_date + 365, null, null, null
    )$$,
  '42501',
  'rina_certificate_requires_released_report',
  'F-07: int_surveyor cannot mint MMS certificate directly via ship_certificate_create'
);

select lives_ok(
  $$select api.ship_certificate_create(
      'f1000000-0000-0000-0000-000000000010'::uuid,
      'SC', current_date, 'CCS', 'V', 'F', 'C', 'CL',
      current_date + 365, null, null, null
    )$$,
  'F-07: int_surveyor can still onboard external-society (CCS) certificate'
);

reset role;
select set_config('request.jwt.claims', '{"sub":"f1000000-0000-0000-0000-000000000031","role":"int_manager"}', true);
set local role int_manager;

select throws_ok(
  $$select api.ship_certificate_create(
      'f1000000-0000-0000-0000-000000000010'::uuid,
      'SC', current_date, 'RINA', 'V', 'F', 'C', 'CL',
      current_date + 365, null, null, null
    )$$,
  '42501',
  'rina_certificate_requires_released_report',
  'F-07: int_manager also cannot mint MMS certificate directly via ship_certificate_create'
);

reset role;
select set_config('request.jwt.claims', '{"sub":"f1000000-0000-0000-0000-000000000032","role":"int_surveyor"}', true);
set local role int_surveyor;

-- ============================================================================
-- F-08 & F-09: Unassigned SoD fail-closed, int_manager bypass removed, approved-return release authority
-- ============================================================================
select throws_ok(
  $$select api.job_report_open(
      'f1000000-0000-0000-0000-000000000040'::uuid,
      'class_periodical',
      'Open on unassigned job'
    )$$,
  '22023',
  'dual_assignment_required',
  'F-08: job_report_open fails closed when lead_user_id or reviewer_user_id is NULL'
);

reset role;
select set_config('request.jwt.claims', '{"sub":"f1000000-0000-0000-0000-000000000031","role":"int_manager"}', true);
set local role int_manager;

select throws_ok(
  $$select api.job_report_review(
      'f1000000-0000-0000-0000-000000000070'::uuid,
      1, 'request_revision', 'Manager trying to bypass reviewer assignment', 'Notes'
    )$$,
  '42501',
  'only_designated_reviewer_may_review',
  'F-08: int_manager who is not designated reviewer_user_id is blocked from job_report_review'
);

reset role;
select set_config('request.jwt.claims', '{"sub":"f1000000-0000-0000-0000-000000000033","role":"int_surveyor"}', true);
set local role int_surveyor;

select throws_ok(
  $$select api.job_report_review(
      'f1000000-0000-0000-0000-000000000070'::uuid,
      1, 'request_revision', 'Reviewer lacking release qualification', 'Notes'
    )$$,
  '42501',
  null,
  'F-09: returning an approved report requires release_action_code qualification'
);

-- ============================================================================
-- F-10: Provisional survey cycle validity and overdue worklist exclusion
-- ============================================================================
select is(
  (select count(*)::int
     from api.survey_schedule
    where ship_id = 'f1000000-0000-0000-0000-000000000010'::uuid
      and cycle_is_provisional is true
      and derived_status = 'provisional'
      and certificate_validity_status = 'provisional')
  +
  case when (select count(*)::int
               from api.survey_overdue_worklist
              where ship_id = 'f1000000-0000-0000-0000-000000000010'::uuid) = 0
       then 1 else 0 end,
  2,
  'F-10: provisional cycle reports provisional validity and is excluded from survey_overdue_worklist'
);

select * from finish();
rollback;
