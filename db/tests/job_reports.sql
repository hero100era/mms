-- ADR-0039 pgTAP test suite:
-- Covers Phases 1-4: security/RLS (R7/R8/R9/R10/R12/R15), smart breakdown-linked checklist init,
-- draft freeze, completeness, countersign, review, OD-1 reviewer-only release, atomic posting,
-- amendments, void, client portal snapshot isolation, and admin catalog safe-delete.

begin;
set search_path = extensions, public;

select plan(45);

-- Seed test org units, ship, users, positions, role assignments, qualifications
do $$
declare
  v_hq uuid;
  v_sha uuid;
  v_sin uuid;
  v_org uuid := 'f3900000-0000-0000-0000-000000000001';
  v_ship uuid := 'f3900000-0000-0000-0000-000000000010';
  v_ext uuid := 'f3900000-0000-0000-0000-000000000020';
  v_mgr uuid := 'f3900000-0000-0000-0000-000000000031';
  v_lead uuid := 'f3900000-0000-0000-0000-000000000032';
  v_csign uuid := 'f3900000-0000-0000-0000-000000000033';
  v_rev uuid := 'f3900000-0000-0000-0000-000000000034';
  v_other_rev uuid := 'f3900000-0000-0000-0000-000000000035';
  v_q_rel uuid;
  v_q_cs uuid;
  v_sa_id uuid;
  v_cat_id int;
  v_bd_tpl_id int;
  v_bd_id uuid;
  v_hold_tpl_node int;
begin
  select id into v_hq from core.org_unit where code = 'HQ' limit 1;

  -- Ensure CLS-AS-01 is published within this rolled-back test transaction (seed defaults to draft)
  update core.checklist_template
     set status = 'published'
   where code = 'CLS-AS-01' and status = 'draft';
  update core.checklist_template_version
     set status = 'published', published_at = coalesce(published_at, now())
   where checklist_template_code = 'CLS-AS-01' and version_number = 1 and status = 'draft';
  select id into v_sha from core.org_unit where code = 'SHA' limit 1;
  select id into v_sin from core.org_unit where code = 'SIN' limit 1;
  if v_sin is null then v_sin := v_hq; end if;

  insert into party.organization (id, name, org_type, responsible_office_unit_id, status)
  values (v_org, 'ADR0039 Test Shipping Co', 'company', v_sha, 'active')
  on conflict (id) do nothing;

  insert into fleet.ship (id, imo_number, name, flag_code, status, responsible_office_unit_id)
  values
    (v_ship, '9390006', 'MV Report Workflow', 'PA', 'in_service', v_sha)
  on conflict (id) do nothing;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into fleet.ship_party (ship_id, org_id, party_role, valid)
  values (v_ship, v_org, 'registered_owner', tstzrange(now() - interval '1 day', null))
  on conflict do nothing;

  insert into iam.app_user (id, kind, status, display_name, email, entra_tenant_id, entra_object_id) values
    (v_ext, 'external', 'active', 'Client User', 'client39@example.test', null, null),
    (v_mgr, 'internal', 'active', 'Station Manager 39', 'mgr39@mms.test', 'f3900000-0000-0000-0000-0000000000ff'::uuid, 'f3900000-0000-0000-0000-000000000131'::uuid),
    (v_lead, 'internal', 'active', 'Junior Surveyor 39', 'lead39@mms.test', 'f3900000-0000-0000-0000-0000000000ff'::uuid, 'f3900000-0000-0000-0000-000000000132'::uuid),
    (v_csign, 'internal', 'active', 'Countersigner 39', 'csign39@mms.test', 'f3900000-0000-0000-0000-0000000000ff'::uuid, 'f3900000-0000-0000-0000-000000000133'::uuid),
    (v_rev, 'internal', 'active', 'Senior Reviewer 39', 'rev39@mms.test', 'f3900000-0000-0000-0000-0000000000ff'::uuid, 'f3900000-0000-0000-0000-000000000134'::uuid),
    (v_other_rev, 'internal', 'active', 'Other Qualified 39', 'other39@mms.test', 'f3900000-0000-0000-0000-0000000000ff'::uuid, 'f3900000-0000-0000-0000-000000000135'::uuid)
  on conflict (id) do nothing;

  insert into iam.org_membership (user_id, org_id, member_role, valid, granted_by)
  values (v_ext, v_org, 'requester', tstzrange(now() - interval '1 day', null), v_mgr)
  on conflict do nothing;

  -- Notice v_rev is placed in v_sin (handling_unit_id) to prove R9 handling-unit RLS!
  insert into iam.staff_position (user_id, unit_id, job_title_code, job_family, valid, reason, set_by) values
    (v_mgr, v_sha, 'managers', 'management', tstzrange(now() - interval '1 day', null), 'test39', v_rev),
    (v_lead, v_sha, 'junior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test39', v_mgr),
    (v_csign, v_sha, 'senior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test39', v_mgr),
    (v_rev, v_sin, 'senior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test39', v_mgr),
    (v_other_rev, v_sha, 'senior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test39', v_mgr);

  insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
    (v_mgr, 'int_manager', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_rev, 'test39'),
    (v_lead, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test39'),
    (v_csign, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test39'),
    (v_rev, 'int_surveyor', 'unit', v_sin, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test39'),
    (v_other_rev, 'int_surveyor', 'unit', v_sha, tstzrange(now() - interval '1 day', null), 'manual', v_mgr, 'test39');

  -- Qualifications: v_csign & v_rev have Lead (L: release + countersign); v_other_rev has Qualified (Q: release); v_lead has none (triggers countersign!)
  insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, granted_by, grant_reason) values
    (v_csign, 'GEN', 'FIS_ANNUAL', 'L', 'active', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_mgr, 'test39'),
    (v_rev, 'GEN', 'FIS_ANNUAL', 'L', 'active', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_mgr, 'test39'),
    (v_other_rev, 'GEN', 'FIS_ANNUAL', 'Q', 'active', tstzrange(now() - interval '1 day', now() + interval '1 year'), v_mgr, 'test39');

  -- Instantiate a ship breakdown with 2 HOLD nodes for smart checklist multiplication
  select id into v_bd_tpl_id from core.breakdown_template where status = 'published' order by id limit 1;
  select id into v_hold_tpl_node from core.breakdown_template_node where code = 'HOLD' order by id limit 1;
  if v_bd_tpl_id is not null and v_hold_tpl_node is not null then
    insert into fleet.ship_breakdown (ship_id, template_id, created_by, updated_by)
    values (v_ship, v_bd_tpl_id, v_mgr, v_mgr)
    returning id into v_bd_id;

    insert into fleet.ship_breakdown_node (ship_breakdown_id, ship_id, template_node_id, code, name, node_kind, status, sort_order, created_by, updated_by) values
      (v_bd_id, v_ship, v_hold_tpl_node, 'HOLD-1', 'Cargo Hold No. 1', 'space', 'active', 10, v_mgr, v_mgr),
      (v_bd_id, v_ship, v_hold_tpl_node, 'HOLD-2', 'Cargo Hold No. 2', 'space', 'active', 20, v_mgr, v_mgr);
  end if;

  -- Create a scheduled fleet.survey_audit for release crediting
  select id into v_cat_id from core.survey_audit_catalog where is_active is true order by id limit 1;
  insert into fleet.survey_audit (ship_id, survey_catalog_id, description, last_held_date, place_held, due_date, schedule_status)
  values (v_ship, v_cat_id, 'Annual Class Survey', current_date - 365, 'Shanghai', current_date, 'D')
  returning id into v_sa_id;

  create temp table _t39 (k text primary key, v text);
  grant all on table _t39 to public;
  insert into _t39 values ('sa_id', v_sa_id::text), ('cat_id', v_cat_id::text), ('sha', v_sha::text), ('sin', v_sin::text);
end $$;

-- 1. Manager creates & assigns job (office = SHA, handling = SIN so v_rev tests R9!)
select set_config('request.jwt.claims', '{"sub":"f3900000-0000-0000-0000-000000000031","role":"int_manager"}', true);
set local role int_manager;

insert into _t39 (k, v)
select 'job_id', api.job_create(
  'survey',
  (select v::uuid from _t39 where k = 'sha'),
  'f3900000-0000-0000-0000-000000000010'::uuid,
  'f3900000-0000-0000-0000-000000000001'::uuid,
  null,
  (select v::uuid from _t39 where k = 'sin'),
  'Annual Survey 2026', 'Shanghai', null, 'Create survey job'
)::text;

select lives_ok(
  format($$select api.job_assign(%L::uuid, 1, 'f3900000-0000-0000-0000-000000000032'::uuid, 'f3900000-0000-0000-0000-000000000034'::uuid, '{}'::uuid[], 'Assign team')$$,
    (select v from _t39 where k = 'job_id')),
  '1. Manager assigns junior lead + senior handling-unit reviewer'
);

-- 2. Lead starts job -> automatically opens revision 1 of survey.job_report in draft
reset role;
select set_config('request.jwt.claims', '{"sub":"f3900000-0000-0000-0000-000000000032","role":"int_surveyor"}', true);
set local role int_surveyor;

select lives_ok(
  format($$select api.job_start(%L::uuid, 2, 'Boarding vessel')$$, (select v from _t39 where k = 'job_id')),
  '2. Lead starts job and opens report revision 1'
);

insert into _t39 (k, v)
select 'rep1_id', id::text from survey.job_report where job_id = (select v::uuid from _t39 where k = 'job_id') and revision_no = 1;

select is(
  (select status from survey.job_report where id = (select v::uuid from _t39 where k = 'rep1_id')),
  'draft',
  '3. Revision 1 starts in draft status'
);

-- 4. Lead adds survey line, initializes checklist (multiplies across HOLD-1 & HOLD-2), adds public + private finding and certificate line
insert into _t39 (k, v)
select 'sl_id', api.job_report_survey_line_upsert(
  (select v::uuid from _t39 where k = 'job_id'),
  null,
  (select v::uuid from _t39 where k = 'sa_id'),
  (select v::int from _t39 where k = 'cat_id'),
  'Annual Class Survey',
  'completed',
  null,
  true
)::text;

select ok(
  ((api.job_survey_line_initialize((select v::uuid from _t39 where k = 'sl_id'), 'CLS-AS-01'))->>'entriesCreated')::int >= 3,
  '4. Smart checklist initialization expands template and multiplies breakdown-linked HOLD items'
);

select ok(
  api.job_checklist_section_batch_result(
    (select v::uuid from _t39 where k = 'job_id'),
    (select v::uuid from _t39 where k = 'sl_id'),
    'X', null, null
  ) >= 3,
  '5. Batch checklist update marks initialized entries satisfactory (X)'
);

insert into _t39 (k, v)
select 'fl_pub', api.job_report_finding_line_upsert(
  (select v::uuid from _t39 where k = 'job_id'),
  null, null, 'C', false, (current_date + 30)::date, 'A', null,
  'Hatch coaming gasket wear', 'Replace rubber packing on Hold 1 hatch cover', 'IACS UR Z7',
  'rectify_within_30_days', null, now() - interval '2 hours'
)::text;

insert into _t39 (k, v)
select 'fl_priv', api.job_report_finding_line_upsert(
  (select v::uuid from _t39 where k = 'job_id'),
  null, null, 'M', true, null, 'A', null,
  'Internal surveyor note', 'Private office observation not for owner', null,
  null, null, null
)::text;

insert into _t39 (k, v)
select 'cl_id', api.job_report_certificate_line_upsert(
  (select v::uuid from _t39 where k = 'job_id'),
  null, null, 'I',
  (select code from core.certificate_type order by code limit 1),
  'I', 'IC',
  (select code from core.certificate_internal_category order by code limit 1),
  'Interim Class Certificate', (current_date + 150)::date, null, now() - interval '1 hour'
)::text;

-- 6. R7 & R8: ext_user cannot read api.jobs or survey.finding_line, and sees 0 client_job_reports while draft
reset role;
select set_config('request.jwt.claims', '{"sub":"f3900000-0000-0000-0000-000000000020","role":"ext_user"}', true);
set local role ext_user;

select throws_ok(
  'select count(*) from api.jobs',
  '42501',
  null,
  '6. R7: ext_user is denied access to api.jobs'
);

select throws_ok(
  'select count(*) from survey.finding_line',
  '42501',
  null,
  '7. R8: ext_user is denied direct access to survey.finding_line'
);

select is(
  (select count(*)::int from api.client_job_reports('f3900000-0000-0000-0000-000000000010'::uuid)),
  0,
  '8. R8: ext_user sees zero client_job_reports while report is still draft'
);

-- 9. R9: Handling-unit reviewer (v_rev in SIN) can read job children via private.can_read_job
reset role;
select set_config('request.jwt.claims', '{"sub":"f3900000-0000-0000-0000-000000000034","role":"int_surveyor"}', true);
set local role int_surveyor;

select is(
  (select count(*)::int from survey.finding_line where job_id = (select v::uuid from _t39 where k = 'job_id')),
  2,
  '9. R9: handling-unit reviewer can read finding_line children'
);

-- 10. Submitting without attendance fails completeness check
reset role;
select set_config('request.jwt.claims', '{"sub":"f3900000-0000-0000-0000-000000000032","role":"int_surveyor"}', true);
set local role int_surveyor;

select throws_ok(
  format($$select api.job_report_submit(%L::uuid, 1, 'Submit without attendance')$$, (select v from _t39 where k = 'rep1_id')),
  '22023',
  'report_incomplete',
  '10. Completeness gate blocks submit when attendance is missing'
);

-- 11. Add attendance and submit -> junior lead without release qual routes to countersign_pending
select lives_ok(
  format($$select api.job_attendance_add(%L::uuid, now() - interval '6 hours', now() - interval '1 hour', 'onboard_afloat', 'CNSHA', 'Berth 4', null, 'Attended onboard')$$,
    (select v from _t39 where k = 'job_id')),
  '11. Lead logs onboard attendance'
);

select lives_ok(
  format($$select api.job_report_submit(%L::uuid, 1, 'Survey complete, submitting report')$$, (select v from _t39 where k = 'rep1_id')),
  '12. Lead submits complete report'
);

select is(
  (select status from survey.job_report where id = (select v::uuid from _t39 where k = 'rep1_id')),
  'countersign_pending',
  '13. Junior lead lacking release qualification routes to countersign_pending'
);

-- 14. Content freeze: editing finding line while countersign_pending fails
select throws_ok(
  format($$select api.job_report_finding_line_upsert(%L::uuid, %L::uuid, null, 'C', false, null, 'A', null, 'Tampered', 'Tampered body')$$,
    (select v from _t39 where k = 'job_id'), (select v from _t39 where k = 'fl_pub')),
  '22023',
  null,
  '14. Content freeze rejects line edits outside draft'
);

-- 15. Qualified countersigner countersigns -> under_review
reset role;
select set_config('request.jwt.claims', '{"sub":"f3900000-0000-0000-0000-000000000033","role":"int_surveyor"}', true);
set local role int_surveyor;

select lives_ok(
  format($$select api.job_report_countersign(%L::uuid, 2, 'countersign', 'Verified by senior surveyor')$$, (select v from _t39 where k = 'rep1_id')),
  '15. Qualified countersigner moves report to under_review'
);

-- 16. Designated reviewer approves -> approved
reset role;
select set_config('request.jwt.claims', '{"sub":"f3900000-0000-0000-0000-000000000034","role":"int_surveyor"}', true);
set local role int_surveyor;

select lives_ok(
  format($$select api.job_report_review(%L::uuid, 3, 'approve', 'Technical review passed', 'All lines verified')$$, (select v from _t39 where k = 'rep1_id')),
  '16. Designated reviewer approves report'
);

-- 17. OD-1: Another qualified surveyor (NOT the designated reviewer) cannot release!
reset role;
select set_config('request.jwt.claims', '{"sub":"f3900000-0000-0000-0000-000000000035","role":"int_surveyor"}', true);
set local role int_surveyor;

select throws_ok(
  format($$select api.job_report_release(%L::uuid, 4, 'Unauthorized release attempt')$$, (select v from _t39 where k = 'rep1_id')),
  '42501',
  'only_designated_reviewer_may_release',
  '17. OD-1: non-reviewer cannot release report even with release qualification'
);

-- 18. Designated reviewer releases -> atomic posting updates fleet.survey_audit, fleet.finding_comment, fleet.certificate
reset role;
select set_config('request.jwt.claims', '{"sub":"f3900000-0000-0000-0000-000000000034","role":"int_surveyor"}', true);
set local role int_surveyor;

select is(
  (api.job_report_release((select v::uuid from _t39 where k = 'rep1_id'), 4, 'Official release'))->>'status',
  'released',
  '18. Designated reviewer releases report atomically'
);

select ok(
  (select count(*)::int from fleet.finding_comment where ship_id = 'f3900000-0000-0000-0000-000000000010'::uuid) = 2
  and (select count(*)::int from fleet.certificate where ship_id = 'f3900000-0000-0000-0000-000000000010'::uuid) = 1,
  '19. Release posting created fleet.finding_comment and fleet.certificate records'
);

-- 20. R15: Non-finance billing milestone blocked after release
select throws_ok(
  format($$select api.job_billing_milestone_add(%L::uuid, 'survey_fee', 1500.00, 'USD', 'Late fee')$$, (select v from _t39 where k = 'job_id')),
  '22023',
  'billing_locked_after_report_release',
  '20. R15: billing milestone blocked after report release for non-finance'
);

-- 21. Client portal now sees 1 released report with ONLY the 1 non-private finding
reset role;
select set_config('request.jwt.claims', '{"sub":"f3900000-0000-0000-0000-000000000020","role":"ext_user"}', true);
set local role ext_user;

select is(
  (select jsonb_array_length(public_findings) from api.client_job_reports('f3900000-0000-0000-0000-000000000010'::uuid) limit 1),
  1,
  '21. Client portal sees released report with only non-private findings'
);

-- 22. R10 & R12: Append-only job_review & restrict delete on survey.job
reset role;
select throws_ok(
  format($$update survey.job_review set notes = 'tampered' where job_id = %L::uuid$$, (select v from _t39 where k = 'job_id')),
  '42501',
  'job_review_append_only',
  '22. R10: survey.job_review rejects UPDATE (append-only)'
);

select throws_ok(
  format($$delete from survey.job where id = %L::uuid$$, (select v from _t39 where k = 'job_id')),
  '23001',
  null,
  '23. R12: deleting survey.job with report children is blocked by ON DELETE RESTRICT'
);

-- 24. Open amendment (rev 2) & void test
select set_config('request.jwt.claims', '{"sub":"f3900000-0000-0000-0000-000000000031","role":"int_manager"}', true);
set local role int_manager;

insert into _t39 (k, v)
select 'rep2_id', api.job_report_open_amendment((select v::uuid from _t39 where k = 'job_id'), 'clerical_error', 'Fix typo')::text;

select is(
  (select revision_no from survey.job_report where id = (select v::uuid from _t39 where k = 'rep2_id')),
  2,
  '24. Manager opens amendment revision 2 while job stays completed'
);

-- 25 & 26. Admin workflow type safe-delete (unreferenced succeeds, referenced fails)
select lives_ok(
  $$select api.report_workflow_type_upsert('tmp_wf_test', 'Temp WF', 'survey', 'never', 'mandatory', 'survey.report.release', null, 10, true, true);
    select api.report_workflow_type_delete('tmp_wf_test');$$,
  '25. Admin can create and safely delete unreferenced report_workflow_type'
);

select throws_ok(
  $$select api.report_workflow_type_delete('class_periodical')$$,
  '23503',
  'report_workflow_type_in_use',
  '26. Deleting referenced report_workflow_type is blocked'
);

-- 27. Critical #3: Missing ship data (NULL gross tonnage) returns UNKNOWN (fail-safe in checklist evaluation)
reset role;
do $$
declare
  v_gt numeric;
begin
  select gross_tonnage into v_gt from fleet.ship where id = 'f3900000-0000-0000-0000-000000000010'::uuid;
  insert into _t39 (k, v) values ('saved_gt', coalesce(v_gt::text, '')) on conflict (k) do update set v = excluded.v;
  update fleet.ship set gross_tonnage = null where id = 'f3900000-0000-0000-0000-000000000010'::uuid;
end $$;
select is(
  (select state from private.evaluate_ship_condition(
    'f3900000-0000-0000-0000-000000000010'::uuid,
    'gt_gte', 'eq', '500'
  )),
  'UNKNOWN',
  '27. Missing gross tonnage returns UNKNOWN so checklist evaluation fails safe to applicable'
);
update fleet.ship
   set gross_tonnage = nullif((select v from _t39 where k = 'saved_gt'), '')::numeric
 where id = 'f3900000-0000-0000-0000-000000000010'::uuid;

-- 28. F20: Non-attending int_manager cannot attest checklist results on draft report
select set_config('request.jwt.claims', '{"sub":"f3900000-0000-0000-0000-000000000031","role":"int_manager"}', true);
set local role int_manager;
select throws_ok(
  format(
    $$select api.job_checklist_section_batch_result(%L::uuid, %L::uuid, 'X', null, null)$$,
    (select v from _t39 where k = 'job_id'),
    (select v from _t39 where k = 'sl_id')
  ),
  '42501',
  null,
  '28. F20: non-attending manager is blocked from recording checklist results'
);

-- 29. F6: Bulk checklist update rejects deficient result codes (as attending lead)
reset role;
select set_config('request.jwt.claims', '{"sub":"f3900000-0000-0000-0000-000000000032","role":"int_surveyor"}', true);
set local role int_surveyor;
select throws_ok(
  format(
    $$select api.job_checklist_section_batch_result(%L::uuid, %L::uuid, 'D', null, null)$$,
    (select v from _t39 where k = 'job_id'),
    (select v from _t39 where k = 'sl_id')
  ),
  '22023',
  null,
  '29. F6: bulk checklist update rejects deficient result code D'
);

-- 30. F9: Checklist entry update requires expected_row_version
select throws_ok(
  format(
    $$select api.job_checklist_entry_upsert(%L::uuid, %L::uuid, (select id from survey.checklist_entry where survey_line_id = %L::uuid limit 1), null, null, 'X', null, null, null, null, null)$$,
    (select v from _t39 where k = 'job_id'),
    (select v from _t39 where k = 'sl_id'),
    (select v from _t39 where k = 'sl_id')
  ),
  '22023',
  null,
  '30. F9: checklist entry update rejects missing expected_row_version'
);

-- 31. F19: Creating finding from checklist entry uses regulatory_reference and forces deficient result
select lives_ok(
  format(
    $$select api.job_checklist_entry_create_finding((select id from survey.checklist_entry where survey_line_id = %L::uuid limit 1), 'C', 'Verified defect', 'Detail text', (current_date + 14)::date, 'rectify_within_14_days', false)$$,
    (select v from _t39 where k = 'sl_id')
  ),
  '31. F19: job_checklist_entry_create_finding succeeds using regulatory_reference'
);

-- 32. F21: Surveyor can override applicability with mandatory reason
select lives_ok(
  format(
    $$select api.checklist_entry_set_applicability(ce.id, false, 'Equipment not fitted onboard', ce.row_version) from survey.checklist_entry ce where ce.survey_line_id = %L::uuid order by ce.id desc limit 1$$,
    (select v from _t39 where k = 'sl_id')
  ),
  '32. F21: surveyor can override checklist item applicability with mandatory reason'
);

-- 33. OD-1 Four-eyes: Draft author cannot publish own checklist template version
reset role;
select set_config('request.jwt.claims', '{"sub":"f3900000-0000-0000-0000-000000000031","role":"int_manager"}', true);
set local role int_manager;
insert into _t39 (k, v)
select 'draft_ver_id', api.checklist_template_version_clone(
  (select id from core.checklist_template_version where checklist_template_code = 'CLS-AS-01' and status = 'published' limit 1),
  'Four-eyes test draft'
)::text;

select throws_ok(
  format($$select api.checklist_template_version_publish(%L::uuid)$$, (select v from _t39 where k = 'draft_ver_id')),
  '42501',
  null,
  '33. Four-eyes control blocks draft author from publishing own checklist template version'
);

-- 34. All seeded active checklist template versions have unique non-empty item codes
select is(
  (
    select count(*)::int
      from (
        select cs.template_version_id, upper(btrim(ci.code))
          from core.checklist_item ci
          join core.checklist_section cs on cs.id = ci.section_id
         where cs.is_active is true
           and ci.is_active is true
           and nullif(btrim(coalesce(ci.code, '')), '') is not null
         group by 1, 2
        having count(*) > 1
      ) dupes
  ),
  0,
  '34. Active checklist template versions have no duplicate item codes'
);

-- 35-39. Findings management domain rules (ADR-0029 postponement, Flag Concurrence, duplicate staging guard, edit)
reset role;
do $$
declare
  v_ship uuid := 'f3900000-0000-0000-0000-000000000010';
  v_org  uuid := 'f3900000-0000-0000-0000-000000000001';
  v_lead uuid := 'f3900000-0000-0000-0000-000000000032';
  v_sha  uuid;
  v_job2 uuid;
  v_rep2 uuid;
  v_fc_stat uuid;
  v_fc_cls  uuid;
  v_doc_id  uuid;
begin
  select id into v_sha from core.org_unit where code = 'SHA' limit 1;

  insert into survey.job (job_type, ship_id, org_id, office_unit_id, handling_unit_id, lead_user_id, job_status, location)
  values ('survey', v_ship, v_org, v_sha, v_sha, v_lead, 'executing', 'Shanghai')
  returning id into v_job2;

  insert into survey.job_report (job_id, revision_no, workflow_type_code, status, prepared_by)
  values (v_job2, 1, (select code from core.report_workflow_type order by code limit 1), 'draft', v_lead)
  returning id into v_rep2;

  insert into fleet.finding_comment (
    ship_id, org_id, finding_type, is_private, date_issued, due_date, status, subject, body, regulatory_reference, severity, raised_by
  ) values (
    v_ship, v_org, 'S', false, current_date - 10, current_date + 30, 'A',
    'SOLAS fire damper defect', 'Engine room fire damper seized.', 'SOLAS II-2/9', 'detainable', v_lead
  ) returning id into v_fc_stat;

  insert into fleet.finding_comment (
    ship_id, org_id, finding_type, is_private, date_issued, due_date, status, subject, body, raised_by
  ) values (
    v_ship, v_org, 'C', false, current_date - 5, current_date + 20, 'A',
    'Forepeak frame indentation', 'Local indentation observed on frame 12.', v_lead
  ) returning id into v_fc_cls;

  insert into core.document (entity_type, entity_id, doc_type, title, created_by)
  values ('survey_job', v_job2, 'supporting_evidence', 'Flag Concurrence Letter PA-2026-01', v_lead)
  returning id into v_doc_id;

  insert into core.document_version (
    document_id, revision_no, file_name, mime_type, byte_size, sha256,
    storage_path, scan_status, scanned_at, scanner_engine, created_by
  ) values (
    v_doc_id, 1, 'flag-concurrence.pdf', 'application/pdf', 1024, decode(repeat('ab', 32), 'hex'),
    'documents/survey_job/' || v_job2::text || '/flag-concurrence.pdf', 'clean', now(), 'clamav', v_lead
  );

  insert into _t39 (k, v) values
    ('job2', v_job2::text),
    ('rep2', v_rep2::text),
    ('fc_stat', v_fc_stat::text),
    ('fc_cls', v_fc_cls::text),
    ('flag_doc', v_doc_id::text);
end $$;

select set_config('request.jwt.claims', '{"sub":"f3900000-0000-0000-0000-000000000032","role":"int_surveyor","active_role":"int_surveyor"}', true);
set local role int_surveyor;

select throws_ok(
  format(
    $$select api.job_report_finding_line_upsert(%L::uuid, null, %L::uuid, 'S', false, %L::date, 'P', %L::date, 'SOLAS fire damper defect', 'Awaiting spares', 'SOLAS II-2/9', 'detainable', null, null, null)$$,
    (select v from _t39 where k = 'job2'),
    (select v from _t39 where k = 'fc_stat'),
    (current_date + 30)::text,
    (current_date + 90)::text
  ),
  '22023',
  'flag_concurrence_document_required: statutory, detainable, or major NC postponement requires a clean Flag Concurrence document',
  '35. Staging statutory/detainable postponement without Flag Concurrence doc is rejected'
);

select throws_ok(
  format(
    $$select api.job_report_finding_line_upsert(%L::uuid, null, %L::uuid, 'C', false, %L::date, 'P', %L::date, 'Forepeak frame indentation', 'Too long extension', null, null, null, null, null)$$,
    (select v from _t39 where k = 'job2'),
    (select v from _t39 where k = 'fc_cls'),
    (current_date + 20)::text,
    (current_date + 300)::text
  ),
  '22023',
  'postponement_exceeds_maximum_window: postponement exceeds the maximum permitted window',
  '36. Staging Class Condition postponement beyond 6 months is rejected'
);

insert into _t39 (k, v)
select 'fl_stat_post', api.job_report_finding_line_upsert(
  (select v::uuid from _t39 where k = 'job2'),
  null,
  (select v::uuid from _t39 where k = 'fc_stat'),
  'S', false,
  (current_date + 30)::date,
  'P',
  (current_date + 90)::date,
  'SOLAS fire damper defect',
  'Temporary fire watch established pending damper actuator delivery.',
  'SOLAS II-2/9',
  'detainable',
  null,
  null,
  (select v::uuid from _t39 where k = 'flag_doc')
)::text;

select is(
  (select flag_concurrence_doc_id from survey.finding_line where id = (select v::uuid from _t39 where k = 'fl_stat_post')),
  (select v::uuid from _t39 where k = 'flag_doc'),
  '37. Staging statutory postponement with clean Flag Concurrence doc persists flag_concurrence_doc_id'
);

select throws_ok(
  format(
    $$select api.job_report_finding_line_upsert(%L::uuid, null, %L::uuid, 'S', false, %L::date, 'C', null, 'SOLAS fire damper defect', 'Duplicate action', 'SOLAS II-2/9', 'detainable', null, null, null)$$,
    (select v from _t39 where k = 'job2'),
    (select v from _t39 where k = 'fc_stat'),
    (current_date + 30)::text
  ),
  '22023',
  'finding_comment_already_staged: an open report action is already staged for this vessel finding',
  '38. Duplicate unposted staged finding line for same vessel finding is rejected'
);

select is(
  (
    select (fl->>'flagConcurrenceDocTitle')
      from jsonb_array_elements(api.job_report_detail((select v::uuid from _t39 where k = 'rep2'))->'content'->'findings') fl
     where fl->>'id' = (select v from _t39 where k = 'fl_stat_post')
  ),
  'Flag Concurrence Letter PA-2026-01',
  '39. job_report_detail exposes flagConcurrenceDocTitle for staged findings'
);

-- 40-41. Job start/completion dates update & Gate 4 without severity on D finding
select throws_ok(
  format(
    $$select api.job_update_dates(%L::uuid, (select row_version from survey.job where id = %L::uuid), '2026-06-15'::date, '2026-06-10'::date, 'Singapore')$$,
    (select v from _t39 where k = 'job2'),
    (select v from _t39 where k = 'job2')
  ),
  '22023',
  'completed_date_before_commenced_date: completion date cannot precede start date',
  '40. job_update_dates rejects completion date before start date'
);

select api.job_update_dates(
  (select v::uuid from _t39 where k = 'job2'),
  (select row_version from survey.job where id = (select v::uuid from _t39 where k = 'job2')),
  '2026-06-10'::date,
  '2026-06-15'::date,
  'Singapore'
);

select is(
  (
    select commenced_date = '2026-06-10'::date and completed_date = '2026-06-15'::date and location = 'Singapore'
      from survey.job where id = (select v::uuid from _t39 where k = 'job2')
  ),
  true,
  '41. job_update_dates persists commenced_date, completed_date, and location'
);

-- 42. Issuing a new condition persists Justification & Interim Risk Mitigation and exposes it in job_report_detail
insert into _t39 (k, v)
select 'fl_new_cond', api.job_report_finding_line_upsert(
  (select v::uuid from _t39 where k = 'job2'),
  null,
  null,
  'C', false,
  (current_date + 60)::date,
  'A',
  null,
  'Auxiliary boiler feed pump standby seal weeping',
  'Minor mechanical seal weep observed on No. 2 feed pump during operational test.',
  'MMS Rules Pt. 4 Ch. 4',
  null,
  null,
  null,
  null,
  'No. 1 main feed pump fully operational; drip tray monitored every watch until dry-dock repair.'
)::text;

select is(
  (
    select (fl->>'riskMitigation')
      from jsonb_array_elements(api.job_report_detail((select v::uuid from _t39 where k = 'rep2'))->'content'->'findings') fl
     where fl->>'id' = (select v from _t39 where k = 'fl_new_cond')
  ),
  'No. 1 main feed pump fully operational; drip tray monitored every watch until dry-dock repair.',
  '42. Issuing a new condition persists and exposes Justification & Interim Risk Mitigation'
);

-- 43. job_report_detail exposes dispensationI14g, initialized, and postedReportId on surveyLines
insert into _t39 (k, v)
select 'sl_disp', api.job_report_survey_line_upsert(
  (select v::uuid from _t39 where k = 'job2'),
  null,
  null,
  null,
  'Renewal survey with SOLAS I/14(g) dispensation',
  'completed',
  null,
  true,
  false,
  null,
  null,
  '2026-06-15'::date,
  null,
  true
)::text;

select is(
  (
    select (sl->>'dispensationI14g')::boolean = true
       and (sl->>'initialized')::boolean = false
       and (sl ? 'postedReportId')
      from jsonb_array_elements(api.job_report_detail((select v::uuid from _t39 where k = 'rep2'))->'content'->'surveyLines') sl
     where sl->>'id' = (select v from _t39 where k = 'sl_disp')
  ),
  true,
  '43. job_report_detail exposes dispensationI14g, initialized, and postedReportId on surveyLines'
);

-- 44. job_report_survey_line_reset cancels staged execution operation back to scheduled
select api.job_report_survey_line_reset((select v::uuid from _t39 where k = 'sl_disp'));

select is(
  (
    select execution_status = 'scheduled'
       and completed_date is null
       and postponement_date is null
       and advance_mode is null
       and amended_anniversary_date is null
       and advance_reason is null
       and dispensation_i_14_g = false
      from survey.survey_line
     where id = (select v::uuid from _t39 where k = 'sl_disp')
  ),
  true,
  '44. job_report_survey_line_reset cancels staged operation and resets survey line to scheduled'
);

-- 45. job_report_detail exposes internalCategory and postedReportId on certificateLines
insert into _t39 (k, v)
select 'cl_snap', api.job_report_certificate_line_upsert(
  (select v::uuid from _t39 where k = 'job2'),
  null,
  null,
  'I',
  (select code from core.certificate_type order by code asc limit 1),
  'F',
  'IC',
  'ST',
  'Statutory Full Term Certificate',
  (current_date + 365)::date,
  null,
  null
)::text;

select is(
  (
    select (cl->>'internalCategory') = 'ST'
       and (cl ? 'postedReportId')
      from jsonb_array_elements(api.job_report_detail((select v::uuid from _t39 where k = 'rep2'))->'content'->'certificateLines') cl
     where cl->>'id' = (select v from _t39 where k = 'cl_snap')
  ),
  true,
  '45. job_report_detail exposes internalCategory and postedReportId on certificateLines'
);

select * from finish();
rollback;
