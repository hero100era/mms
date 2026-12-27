-- =============================================================================
-- 4. State Machine Transitions: Submit, Countersign, Review, Release, Amend, Void
-- =============================================================================

-- Stage 1 Onboard Approval: locks survey actions, onboard certificates, public findings,
-- and before_approval checklists, seals onboard_content_hash + onboard_snapshot, and keeps
-- post-attendance reporting (after_approval checklists, private notes, docs) open until Stage 2.
create function api.job_report_onboard_approve(
  p_job_report_id uuid,
  p_expected_row_version int,
  p_reason text,
  p_issued_place text default null,
  p_class_status text default null,
  p_master_name text default null,
  p_master_rank text default null,
  p_remarks text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_onboard_hash text;
  v_onboard_snap jsonb;
  v_last_att date;
  v_default_place text;
  v_class_status text;
  v_has_open_coc boolean;
  v_seq integer;
  v_statement_no text;
  v_statement_id uuid;
  v_now timestamptz := now();
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_report.status <> 'draft' then
    raise exception 'invalid_state_transition: only draft reports may receive Stage 1 onboard approval' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if v_job.lead_user_id is null or v_job.reviewer_user_id is null then
    raise exception 'dual_assignment_required' using errcode = '22023';
  end if;
  if private.uid() <> coalesce(v_job.lead_user_id, v_report.prepared_by) and private.active_role() <> 'int_manager' then
    raise exception 'insufficient_privilege: only job lead or manager may grant onboard approval' using errcode = '42501';
  end if;

  -- Verify Stage 1 readiness (attendance, survey lines, mandatory before_approval checklists)
  perform private.assert_report_complete(p_job_report_id);

  -- Resolve & validate class_status (auto-derive when omitted)
  select exists (
    select 1 from survey.finding_line fl
     where fl.job_id = v_job.id
       and fl.is_private is false
       and fl.finding_type = 'C'
       and coalesce(fl.status, 'A') <> 'C'
  ) into v_has_open_coc;

  v_class_status := coalesce(
    nullif(btrim(p_class_status), ''),
    case when v_has_open_coc then 'maintained_with_conditions' else 'maintained' end
  );
  if v_class_status not in ('maintained', 'maintained_with_conditions', 'suspended', 'withdrawn', 'not_applicable') then
    raise exception 'invalid_class_status: %', v_class_status using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  -- Lock onboard-committed survey actions, active certificates, and public findings
  update survey.survey_line
     set onboard_locked_at = coalesce(onboard_locked_at, v_now),
         updated_by = private.uid()
   where job_id = v_job.id;

  update survey.certificate_line
     set onboard_locked_at = coalesce(onboard_locked_at, v_now),
         issued_onboard_at = coalesce(issued_onboard_at, v_now),
         issue_date = coalesce(issue_date, (v_now at time zone 'UTC')::date),
         updated_by = private.uid()
   where job_id = v_job.id
     and line_status = 'active';

  update survey.finding_line
     set onboard_locked_at = coalesce(onboard_locked_at, v_now),
         issued_onboard_at = coalesce(issued_onboard_at, v_now),
         updated_by = private.uid()
   where job_id = v_job.id
     and is_private is false;

  select max(coalesce(a.attended_local_date, (a.attended_to at time zone 'UTC')::date)) into v_last_att
    from survey.attendance_record a
   where a.job_id = v_job.id;

  select coalesce(
    nullif(btrim(p_issued_place), ''),
    (
      select nullif(btrim(concat_ws(' — ', nullif(a.port_code, ''), nullif(a.location_detail, ''))), '')
        from survey.attendance_record a
       where a.job_id = v_job.id
       order by a.attended_to desc nulls last, a.created_at desc
       limit 1
    ),
    nullif(btrim(v_job.location), '')
  ) into v_default_place;

  v_onboard_hash := private.report_content_hash(v_job.id, false);
  v_onboard_snap := private.report_build_snapshot(v_job.id, p_job_report_id);

  update survey.job_report
     set status = 'onboard_approved',
         onboard_approved_by = private.uid(),
         onboard_approved_at = v_now,
         onboard_content_hash = v_onboard_hash,
         onboard_snapshot = v_onboard_snap,
         last_attendance_date = coalesce(v_last_att, last_attendance_date),
         updated_by = private.uid()
   where id = p_job_report_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  -- ADR-0044: Atomically issue the immutable Onboard Survey Statement record
  select coalesce(max(sequence_no), 0) + 1 into v_seq
    from survey.survey_statement
   where job_id = v_job.id;

  v_statement_no := 'STMT-' || upper(left(replace(v_job.id::text, '-', ''), 8)) || '-' || lpad(v_seq::text, 2, '0');

  -- Supersede any prior active statement on this report (defensive)
  update survey.survey_statement
     set status = 'superseded',
         superseded_at = v_now,
         superseded_reason = 'Superseded by new Stage 1 onboard approval',
         updated_by = private.uid()
   where job_report_id = p_job_report_id
     and status in ('issued', 'acknowledged');

  insert into survey.survey_statement (
    job_id, job_report_id, statement_no, sequence_no, statement_kind, status,
    class_status, issued_place, issued_at, issued_by, reason, remarks,
    master_name, master_rank, content_hash, content_snapshot, created_by, updated_by
  ) values (
    v_job.id, p_job_report_id, v_statement_no, v_seq, 'final_onboard', 'issued',
    v_class_status, v_default_place, v_now, private.uid(), btrim(p_reason), nullif(btrim(p_remarks), ''),
    nullif(btrim(p_master_name), ''), nullif(btrim(p_master_rank), ''),
    v_onboard_hash, v_onboard_snap, private.uid(), private.uid()
  )
  returning id into v_statement_id;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    p_job_report_id, 'onboard_approved', 'draft', 'onboard_approved', btrim(p_reason),
    'Issued ' || v_statement_no || ' (' || v_class_status || ')', private.uid()
  );

  perform private.emit_event(
    'survey.report.onboard_approved', 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object(
      'job_id', v_job.id,
      'revision_no', v_report.revision_no,
      'statement_id', v_statement_id,
      'statement_no', v_statement_no,
      'class_status', v_class_status,
      'onboard_content_hash', v_onboard_hash
    )
  );

  return p_job_report_id;
end;
$$;

-- ADR-0044: Record Master / Owner's Representative acknowledgment and optional signed PDF for an issued statement.
create function api.job_survey_statement_acknowledge(
  p_statement_id uuid,
  p_master_name text,
  p_master_rank text default 'Master',
  p_signed_document_id uuid default null,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_stmt survey.survey_statement;
  v_report survey.job_report;
  v_job survey.job;
  v_now timestamptz := now();
begin
  if p_master_name is null or btrim(p_master_name) = '' then
    raise exception 'master_name_required' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_stmt from survey.survey_statement where id = p_statement_id for update;
  if not found then
    raise exception 'survey_statement_not_found' using errcode = 'P0002';
  end if;
  if v_stmt.status = 'superseded' then
    raise exception 'invalid_state_transition: superseded survey statement cannot be acknowledged' using errcode = '22023';
  end if;

  select * into v_report from survey.job_report where id = v_stmt.job_report_id;
  select * into v_job from survey.job where id = v_stmt.job_id;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if p_signed_document_id is not null then
    if not exists (select 1 from core.document where id = p_signed_document_id) then
      raise exception 'signed_document_not_found' using errcode = 'P0002';
    end if;
  end if;

  perform private.set_change_context(
    coalesce(nullif(btrim(p_notes), ''), 'Master acknowledgment recorded for ' || v_stmt.statement_no),
    v_job.org_id
  );

  update survey.survey_statement
     set status = 'acknowledged',
         master_name = btrim(p_master_name),
         master_rank = coalesce(nullif(btrim(p_master_rank), ''), 'Master'),
         master_acknowledged_at = coalesce(master_acknowledged_at, v_now),
         master_acknowledged_by = private.uid(),
         signed_document_id = coalesce(p_signed_document_id, signed_document_id),
         updated_by = private.uid()
   where id = p_statement_id;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    v_report.id, 'statement_acknowledged', v_report.status, v_report.status,
    v_stmt.statement_no || ' acknowledged by ' || btrim(p_master_name) || ' (' || coalesce(nullif(btrim(p_master_rank), ''), 'Master') || ')',
    nullif(btrim(p_notes), ''),
    private.uid()
  );

  perform private.emit_event(
    'survey.statement.acknowledged', 'success', 'survey_statement', p_statement_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id),
    'Master acknowledgment recorded for ' || v_stmt.statement_no,
    jsonb_build_object(
      'job_id', v_job.id,
      'job_report_id', v_report.id,
      'statement_no', v_stmt.statement_no,
      'master_name', btrim(p_master_name),
      'signed_document_id', p_signed_document_id
    )
  );

  return p_statement_id;
end;
$$;

-- ADR-0044: Issue a Revised Onboard Survey Statement while the report is in onboard_approved status
-- (e.g. after withdrawing and replacing an onboard-locked certificate before Head Office release).
create function api.job_survey_statement_reissue(
  p_job_report_id uuid,
  p_reason text,
  p_issued_place text default null,
  p_class_status text default null,
  p_master_name text default null,
  p_master_rank text default null,
  p_remarks text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_prev survey.survey_statement;
  v_onboard_hash text;
  v_onboard_snap jsonb;
  v_class_status text;
  v_seq integer;
  v_statement_no text;
  v_new_id uuid;
  v_now timestamptz := now();
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.status <> 'onboard_approved' then
    raise exception 'invalid_state_transition: revised statements may only be issued while report is onboard_approved' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if private.uid() <> coalesce(v_job.lead_user_id, v_report.prepared_by) and private.active_role() <> 'int_manager' then
    raise exception 'insufficient_privilege: only job lead or manager may reissue an onboard statement' using errcode = '42501';
  end if;

  select * into v_prev
    from survey.survey_statement
   where job_report_id = p_job_report_id
     and status in ('issued', 'acknowledged')
   for update;

  v_class_status := coalesce(
    nullif(btrim(p_class_status), ''),
    v_prev.class_status,
    'maintained'
  );
  if v_class_status not in ('maintained', 'maintained_with_conditions', 'suspended', 'withdrawn', 'not_applicable') then
    raise exception 'invalid_class_status: %', v_class_status using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  -- Ensure any newly drafted active certificates or public findings are stamped & locked
  update survey.certificate_line
     set onboard_locked_at = coalesce(onboard_locked_at, v_now),
         issued_onboard_at = coalesce(issued_onboard_at, v_now),
         issue_date = coalesce(issue_date, (v_now at time zone 'UTC')::date),
         updated_by = private.uid()
   where job_id = v_job.id
     and line_status = 'active';

  update survey.finding_line
     set onboard_locked_at = coalesce(onboard_locked_at, v_now),
         issued_onboard_at = coalesce(issued_onboard_at, v_now),
         updated_by = private.uid()
   where job_id = v_job.id
     and is_private is false;

  if v_prev.id is not null then
    update survey.survey_statement
       set status = 'superseded',
           superseded_at = v_now,
           superseded_reason = btrim(p_reason),
           updated_by = private.uid()
     where id = v_prev.id;
  end if;

  v_onboard_hash := private.report_content_hash(v_job.id, false);
  v_onboard_snap := private.report_build_snapshot(v_job.id, p_job_report_id);

  update survey.job_report
     set onboard_content_hash = v_onboard_hash,
         onboard_snapshot = v_onboard_snap,
         updated_by = private.uid()
   where id = p_job_report_id;

  select coalesce(max(sequence_no), 0) + 1 into v_seq
    from survey.survey_statement
   where job_id = v_job.id;

  v_statement_no := 'STMT-' || upper(left(replace(v_job.id::text, '-', ''), 8)) || '-' || lpad(v_seq::text, 2, '0');

  insert into survey.survey_statement (
    job_id, job_report_id, statement_no, sequence_no, statement_kind, status,
    class_status, issued_place, issued_at, issued_by, reason, remarks,
    master_name, master_rank, supersedes_statement_id,
    content_hash, content_snapshot, created_by, updated_by
  ) values (
    v_job.id, p_job_report_id, v_statement_no, v_seq, 'revised', 'issued',
    v_class_status, coalesce(nullif(btrim(p_issued_place), ''), v_prev.issued_place, nullif(btrim(v_job.location), '')),
    v_now, private.uid(), btrim(p_reason), coalesce(nullif(btrim(p_remarks), ''), v_prev.remarks),
    coalesce(nullif(btrim(p_master_name), ''), v_prev.master_name),
    coalesce(nullif(btrim(p_master_rank), ''), v_prev.master_rank),
    v_prev.id,
    v_onboard_hash, v_onboard_snap, private.uid(), private.uid()
  )
  returning id into v_new_id;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    p_job_report_id, 'statement_revised', 'onboard_approved', 'onboard_approved', btrim(p_reason),
    'Issued revised statement ' || v_statement_no || coalesce(' superseding ' || v_prev.statement_no, ''),
    private.uid()
  );

  perform private.emit_event(
    'survey.statement.revised', 'success', 'survey_statement', v_new_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object(
      'job_id', v_job.id,
      'job_report_id', p_job_report_id,
      'statement_no', v_statement_no,
      'supersedes_statement_id', v_prev.id,
      'supersedes_statement_no', v_prev.statement_no,
      'onboard_content_hash', v_onboard_hash
    )
  );

  return v_new_id;
end;
$$;

-- Controlled RO Code replacement for an onboard-locked certificate line when an error is caught
-- before final release. Never deletes the original record; marks it 'superseded' and inserts a linked replacement.
create function api.job_certificate_line_withdraw_and_replace(
  p_certificate_line_id uuid,
  p_reason text,
  p_action_code text default null,
  p_cert_code text default null,
  p_validity_type text default null,
  p_category text default null,
  p_internal_category text default null,
  p_description text default null,
  p_expiry_date date default null,
  p_extended_date date default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old survey.certificate_line;
  v_job survey.job;
  v_report survey.job_report;
  v_auth_code text;
  v_new_id uuid;
  v_new_hash text;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_old from survey.certificate_line where id = p_certificate_line_id for update;
  if not found then
    raise exception 'certificate_line_not_found' using errcode = 'P0002';
  end if;
  if v_old.line_status <> 'active' then
    raise exception 'certificate_line_not_active: certificate line is already %', v_old.line_status using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_old.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  select * into v_report
    from survey.job_report
   where job_id = v_job.id
     and status = 'onboard_approved'
   limit 1
   for update;
  if not found then
    raise exception 'invalid_state_transition: controlled certificate replacement requires the report to be in onboard_approved status; reviewers must return the report with comments first'
      using errcode = '22023';
  end if;

  if v_job.reviewer_user_id is not null and private.uid() = v_job.reviewer_user_id then
    raise exception 'reviewer_cannot_modify_report_content' using errcode = '42501';
  end if;

  v_auth_code := 'survey.report.prepare';
  perform private.assert_not_break_glass(v_auth_code);
  perform private.assert_authority(v_auth_code);

  if not (
    private.uid() is not distinct from v_job.lead_user_id
    or private.uid() is not distinct from v_report.prepared_by
    or private.active_role() = 'int_manager'
    or exists (select 1 from survey.job_participant jp where jp.job_id = v_job.id and jp.user_id = private.uid())
  ) then
    raise exception 'not_authorized_to_edit_report' using errcode = '42501';
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  update survey.certificate_line
     set line_status = 'superseded',
         superseded_reason = p_reason,
         updated_by = private.uid()
   where id = v_old.id;

  insert into survey.certificate_line (
    job_id, ref_certificate_id, action_code, cert_code, validity_type,
    category, internal_category, issued_by_user_id, description,
    expiry_date, extended_date, line_status, supersedes_line_id, created_by, updated_by
  ) values (
    v_old.job_id,
    v_old.ref_certificate_id,
    coalesce(nullif(btrim(p_action_code), ''), v_old.action_code),
    coalesce(nullif(btrim(p_cert_code), ''), v_old.cert_code),
    coalesce(nullif(btrim(p_validity_type), ''), v_old.validity_type),
    coalesce(nullif(btrim(p_category), ''), v_old.category),
    coalesce(nullif(btrim(p_internal_category), ''), v_old.internal_category),
    private.uid(),
    coalesce(left(p_description, 120), v_old.description),
    coalesce(p_expiry_date, v_old.expiry_date),
    coalesce(p_extended_date, v_old.extended_date),
    'active',
    v_old.id,
    private.uid(),
    private.uid()
  ) returning id into v_new_id;

  -- Report is in onboard_approved; surveyor must re-submit for four-eyes review (ADR-0039 R-19).

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    v_report.id, 'certificate_superseded', v_report.status, v_report.status, p_reason,
    format('Superseded certificate #%s (%s) with replacement line %s', v_old.certificate_no, v_old.cert_code, v_new_id),
    private.uid()
  );

  perform private.emit_event(
    'survey.certificate.superseded', 'success', 'certificate_line', v_old.id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object(
      'job_id', v_job.id,
      'job_report_id', v_report.id,
      'old_certificate_line_id', v_old.id,
      'new_certificate_line_id', v_new_id
    )
  );

  return v_new_id;
end;
$$;

create function api.job_report_submit(
  p_job_report_id uuid,
  p_expected_row_version int,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_wf core.report_workflow_type;
  v_needs_countersign boolean;
  v_next_status text;
  v_hash text;
  v_last_att date;
  v_after_issues jsonb := '[]'::jsonb;
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_report.status not in ('draft', 'onboard_approved') then
    raise exception 'invalid_state_transition: only draft or onboard-approved reports may be submitted' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if private.uid() <> coalesce(v_job.lead_user_id, v_report.prepared_by) and private.active_role() <> 'int_manager' then
    raise exception 'insufficient_privilege: only job lead or manager may submit report' using errcode = '42501';
  end if;

  perform private.assert_report_complete(p_job_report_id);

  v_after_issues := private.after_approval_checklist_issues(v_job.id);
  if jsonb_array_length(v_after_issues) > 0 then
    raise exception 'after_approval_checklist_incomplete'
      using errcode = '22023',
            detail = v_after_issues::text;
  end if;

  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;
  if v_report.status = 'draft' and v_wf.requires_onboard_approval is true then
    raise exception 'onboard_approval_required: complete Stage 1 onboard approval before submitting for technical review'
      using errcode = '22023';
  end if;
  v_needs_countersign := private.report_requires_countersign(p_job_report_id);
  v_hash := private.report_content_hash(v_job.id);

  select max(coalesce(a.attended_local_date, (a.attended_to at time zone 'UTC')::date)) into v_last_att
    from survey.attendance_record a
   where a.job_id = v_job.id;

  if v_needs_countersign then
    v_next_status := 'countersign_pending';
  elsif v_wf.review_policy = 'optional' then
    v_next_status := 'approved';
  else
    v_next_status := 'under_review';
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  update survey.job_report
     set status = v_next_status,
         submitted_at = now(),
         countersign_required = v_needs_countersign,
         content_hash = v_hash,
         last_attendance_date = v_last_att,
         updated_by = private.uid()
   where id = p_job_report_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  -- Keep revision-1 job operational status in sync
  if v_report.revision_no = 1 then
    update survey.job
       set job_status = case when v_next_status = 'approved' then 'approved'::core.task_status_enum else 'pending_review'::core.task_status_enum end,
           review_status = case when v_next_status = 'approved' then 'approved' else 'pending' end,
           updated_by = private.uid()
     where id = v_job.id;
  end if;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, actor_id
  ) values (
    p_job_report_id, 'submitted', v_report.status, v_next_status, p_reason, private.uid()
  );

  perform private.emit_event(
    'survey.report.submitted', 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('job_id', v_job.id, 'revision_no', v_report.revision_no, 'to_status', v_next_status, 'content_hash', v_hash)
  );

  return p_job_report_id;
end;
$$;

create function api.job_report_countersign(
  p_job_report_id uuid,
  p_expected_row_version int,
  p_decision text,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_wf core.report_workflow_type;
  v_next_status text;
  v_event_type text;
  v_changed int;
begin
  if p_decision not in ('countersign', 'return') then
    raise exception 'invalid_countersign_decision' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.report.countersign');
  perform private.assert_authority('survey.report.countersign');

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_report.status <> 'countersign_pending' then
    raise exception 'invalid_state_transition: report is not awaiting countersign' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if private.uid() = v_report.prepared_by then
    raise exception 'preparer_cannot_countersign_own_report' using errcode = '42501';
  end if;
  if exists (select 1 from survey.job_participant jp where jp.job_id = v_job.id and jp.user_id = private.uid()) then
    raise exception 'participant_cannot_countersign_report' using errcode = '42501';
  end if;

  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;
  if v_wf.countersign_action_code is null then
    raise exception 'countersign_not_configured' using errcode = '42501';
  end if;
  if not private.user_has_active_qualification(private.uid(), v_wf.countersign_action_code) then
    raise exception 'missing_countersign_qualification' using errcode = '42501';
  end if;

  if p_decision = 'countersign' then
    v_next_status := case when v_wf.review_policy = 'optional' then 'approved' else 'under_review' end;
    v_event_type := 'countersigned';
  else
    v_next_status := 'draft';
    v_event_type := 'countersign_returned';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_notes), ''), 'Report countersign ' || p_decision), v_job.org_id);

  update survey.job_report
     set status = v_next_status,
         countersigned_by = case when p_decision = 'countersign' then private.uid() else null end,
         countersigned_at = case when p_decision = 'countersign' then now() else null end,
         updated_by = private.uid()
   where id = p_job_report_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_report.revision_no = 1 and p_decision = 'return' then
    update survey.job
       set job_status = 'executing',
           review_status = 'revision_requested',
           updated_by = private.uid()
     where id = v_job.id;
  elsif v_report.revision_no = 1 and v_next_status = 'approved' then
    update survey.job
       set job_status = 'approved',
           review_status = 'approved',
           updated_by = private.uid()
     where id = v_job.id;
  end if;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    p_job_report_id, v_event_type, 'countersign_pending', v_next_status,
    coalesce(nullif(btrim(p_notes), ''), v_event_type), p_notes, private.uid()
  );

  perform private.emit_event(
    'survey.report.' || v_event_type, 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id),
    coalesce(nullif(btrim(p_notes), ''), v_event_type),
    jsonb_build_object('job_id', v_job.id, 'revision_no', v_report.revision_no, 'decision', p_decision)
  );

  return p_job_report_id;
end;
$$;

create function api.job_report_review(
  p_job_report_id uuid,
  p_expected_row_version int,
  p_decision text,
  p_reason text,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_wf core.report_workflow_type;
  v_auth_code text;
  v_current_hash text;
  v_round_no int;
  v_next_status text;
  v_event_type text;
  v_changed int;
begin
  if p_decision not in ('approve', 'request_revision', 'reject') then
    raise exception 'invalid_review_decision' using errcode = '22023';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  -- Allow release authority to return an approved report via request_revision or reject
  if v_report.status = 'approved' and p_decision in ('request_revision', 'reject') then
    null;
  elsif v_report.status <> 'under_review' then
    raise exception 'invalid_state_transition: report is not under review' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_job.lead_user_id is null or v_job.reviewer_user_id is null then
    raise exception 'dual_assignment_required' using errcode = '22023';
  end if;

  if v_report.status = 'approved' then
    select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;
    perform private.assert_not_break_glass(v_wf.release_action_code);
    perform private.assert_authority(v_wf.release_action_code);
    if not private.user_has_active_qualification(private.uid(), v_wf.release_action_code) then
      raise exception 'release_qualification_required' using errcode = '42501';
    end if;
  else
    v_auth_code := case when v_job.job_type = 'pac' then 'pac.job.review' else 'survey.job.review' end;
    perform private.assert_not_break_glass(v_auth_code);
    perform private.assert_authority(v_auth_code);
  end if;

  if private.uid() = v_report.prepared_by or private.uid() = v_job.lead_user_id then
    raise exception 'lead_cannot_review_own_job' using errcode = '42501';
  end if;
  if exists (select 1 from survey.job_participant jp where jp.job_id = v_job.id and jp.user_id = private.uid()) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;
  if private.uid() <> v_job.reviewer_user_id then
    raise exception 'only_designated_reviewer_may_review' using errcode = '42501';
  end if;

  -- Verify frozen content hash matches on approval
  if p_decision = 'approve' then
    v_current_hash := private.report_content_hash(v_job.id);
    if v_report.content_hash is distinct from v_current_hash then
      raise exception 'report_content_hash_mismatch' using errcode = '40001';
    end if;
    v_next_status := 'approved';
    v_event_type := 'review_approved';
  elsif p_decision = 'request_revision' then
    v_next_status := case when v_report.onboard_approved_at is not null then 'onboard_approved' else 'draft' end;
    v_event_type := 'revision_requested';
  else
    -- OD-3: reject returns report to onboard_approved (if Stage 1 locked) or draft without cancelling the job
    v_next_status := case when v_report.onboard_approved_at is not null then 'onboard_approved' else 'draft' end;
    v_event_type := 'rejected';
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  select coalesce(max(round_no), 0) + 1 into v_round_no
    from survey.job_review
   where job_id = v_job.id;

  insert into survey.job_review (
    job_id, job_report_id, round_no, reviewer_user_id, decision, reason, notes, created_by, updated_by
  ) values (
    v_job.id, p_job_report_id, v_round_no, private.uid(), p_decision, p_reason, p_notes, private.uid(), private.uid()
  );

  update survey.job_report
     set status = v_next_status,
         reviewed_by = private.uid(),
         reviewed_at = now(),
         last_review_decision = p_decision,
         last_review_comments = coalesce(nullif(btrim(p_notes), ''), p_reason),
         updated_by = private.uid()
   where id = p_job_report_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_report.revision_no = 1 then
    update survey.job
       set job_status = case when p_decision = 'approve' then 'approved'::core.task_status_enum else 'executing'::core.task_status_enum end,
           review_status = case when p_decision = 'approve' then 'approved' else 'revision_requested' end,
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = v_job.id;
  end if;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    p_job_report_id, v_event_type, v_report.status, v_next_status, p_reason, p_notes, private.uid()
  );

  perform private.emit_event(
    'survey.report.' || v_event_type, 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('job_id', v_job.id, 'revision_no', v_report.revision_no, 'decision', p_decision, 'round_no', v_round_no)
  );

  return p_job_report_id;
end;
$$;

create function api.job_report_release(
  p_job_report_id uuid,
  p_expected_row_version int,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_wf core.report_workflow_type;
  v_current_hash text;
  v_posting jsonb;
  v_changed int;
  v_after_issues jsonb := '[]'::jsonb;
  v_after_cnt int := 0;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_report.status <> 'approved' then
    raise exception 'invalid_state_transition: only approved reports may be released' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;

  perform private.assert_not_break_glass(v_wf.release_action_code);
  perform private.assert_authority(v_wf.release_action_code);

  -- Four-eyes & OD-1 (R-16): centralized SoD check across all release paths
  perform private.assert_release_sod(v_job.id, v_job.lead_user_id, v_job.reviewer_user_id, v_report.prepared_by, v_report.countersigned_by);
  if not private.user_has_active_qualification(private.uid(), v_wf.release_action_code) then
    raise exception 'missing_release_qualification' using errcode = '42501';
  end if;

  v_current_hash := private.report_content_hash(v_job.id);
  if v_report.content_hash is distinct from v_current_hash then
    raise exception 'report_content_hash_mismatch' using errcode = '40001';
  end if;

  -- R-17: Verify all after_approval checklist items are completed before releasing & freezing the snapshot
  v_after_issues := private.after_approval_checklist_issues(v_job.id);
  if jsonb_array_length(v_after_issues) > 0 then
    raise exception 'after_approval_checklist_incomplete'
      using errcode = '22023',
            detail = v_after_issues::text;
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  -- Atomic posting transaction (survey_audit, finding_comment, certificate, breakdown credits, supersede, snapshot)
  v_posting := private.post_released_report(p_job_report_id);

  update survey.job_report
     set status = 'released',
         released_by = private.uid(),
         released_at = now(),
         updated_by = private.uid()
   where id = p_job_report_id
     and row_version = p_expected_row_version + 1; -- incremented once by post_released_report snapshot write
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_job.job_status <> 'completed' then
    update survey.job
       set job_status = 'completed',
           updated_by = private.uid()
     where id = v_job.id;
  end if;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, actor_id
  ) values (
    p_job_report_id, 'released', 'approved', 'released', p_reason, private.uid()
  );

  perform private.emit_event(
    'survey.report.released', 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object(
      'job_id', v_job.id,
      'revision_no', v_report.revision_no,
      'content_hash', v_report.content_hash,
      'posting', v_posting
    )
  );

  return jsonb_build_object(
    'jobReportId', p_job_report_id,
    'revisionNo', v_report.revision_no,
    'status', 'released',
    'posting', v_posting
  );
end;
$$;

-- Flexible Stage 2 option: atomic Final Approval & Release in one step from under_review
-- (in addition to separate api.job_report_review('approve') -> api.job_report_release).
create function api.job_report_approve_and_release(
  p_job_report_id uuid,
  p_expected_row_version int,
  p_reason text,
  p_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_wf core.report_workflow_type;
  v_auth_code text;
  v_current_hash text;
  v_round_no int;
  v_posting jsonb;
  v_changed int;
  v_after_issues jsonb := '[]'::jsonb;
  v_after_cnt int := 0;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_report.status <> 'under_review' then
    raise exception 'invalid_state_transition: only under_review reports may be approved and released together' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;

  v_auth_code := case when v_job.job_type = 'pac' then 'pac.job.review' else 'survey.job.review' end;
  perform private.assert_not_break_glass(v_auth_code);
  perform private.assert_authority(v_auth_code);
  perform private.assert_not_break_glass(v_wf.release_action_code);
  perform private.assert_authority(v_wf.release_action_code);

  perform private.assert_release_sod(v_job.id, v_job.lead_user_id, v_job.reviewer_user_id, v_report.prepared_by, v_report.countersigned_by);
  if not private.user_has_active_qualification(private.uid(), v_wf.release_action_code) then
    raise exception 'missing_release_qualification' using errcode = '42501';
  end if;

  v_current_hash := private.report_content_hash(v_job.id);
  if v_report.content_hash is distinct from v_current_hash then
    raise exception 'report_content_hash_mismatch' using errcode = '40001';
  end if;

  v_after_issues := private.after_approval_checklist_issues(v_job.id);
  if jsonb_array_length(v_after_issues) > 0 then
    raise exception 'after_approval_checklist_incomplete'
      using errcode = '22023', detail = v_after_issues::text;
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  select coalesce(max(round_no), 0) + 1 into v_round_no
    from survey.job_review
   where job_id = v_job.id;

  insert into survey.job_review (
    job_id, job_report_id, round_no, reviewer_user_id, decision, reason, notes, created_by, updated_by
  ) values (
    v_job.id, p_job_report_id, v_round_no, private.uid(), 'approve', p_reason, p_notes, private.uid(), private.uid()
  );

  update survey.job_report
     set status = 'released',
         reviewed_by = private.uid(),
         reviewed_at = now(),
         released_by = private.uid(),
         released_at = now(),
         updated_by = private.uid()
   where id = p_job_report_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  v_posting := private.post_released_report(p_job_report_id);

  if v_report.revision_no = 1 then
    update survey.job
       set job_status = 'completed'::core.task_status_enum,
           review_status = 'approved',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = v_job.id;
  end if;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values
    (p_job_report_id, 'review_approved', 'under_review', 'approved', p_reason, p_notes, private.uid()),
    (p_job_report_id, 'released', 'approved', 'released', p_reason, p_notes, private.uid());

  perform private.emit_event(
    'survey.report.released', 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object(
      'job_id', v_job.id,
      'revision_no', v_report.revision_no,
      'round_no', v_round_no,
      'combined_approve_release', true,
      'posting', v_posting
    )
  );

  return jsonb_build_object(
    'jobReportId', p_job_report_id,
    'status', 'released',
    'posting', v_posting
  );
end;
$$;

create function api.job_report_open_amendment(
  p_job_id uuid,
  p_reason_code text,
  p_reason_text text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_released survey.job_report;
  v_new_id uuid;
  v_next_rev int;
begin
  perform private.assert_not_break_glass('survey.report.amend');
  perform private.assert_authority('survey.report.amend');

  if not exists (select 1 from core.report_amendment_reason where code = p_reason_code and is_active is true) then
    raise exception 'invalid_amendment_reason' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if exists (
    select 1 from survey.job_report
     where job_id = p_job_id
       and status in ('draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved')
  ) then
    raise exception 'open_report_revision_already_exists' using errcode = '22023';
  end if;

  select * into v_released
    from survey.job_report
   where job_id = p_job_id
     and status = 'released'
   limit 1;
  if not found then
    raise exception 'no_released_report_to_amend' using errcode = '22023';
  end if;

  select coalesce(max(revision_no), 0) + 1 into v_next_rev
    from survey.job_report
   where job_id = p_job_id;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason_text), ''), 'Amendment opened: ' || p_reason_code), v_job.org_id);

  insert into survey.job_report (
    job_id, revision_no, workflow_type_code, status,
    supersedes_report_id, amendment_reason_code, amendment_reason_text,
    prepared_by, created_by, updated_by
  ) values (
    p_job_id, v_next_rev, v_released.workflow_type_code, 'draft',
    v_released.id, p_reason_code, p_reason_text,
    coalesce(v_job.lead_user_id, private.uid()), private.uid(), private.uid()
  ) returning id into v_new_id;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    v_new_id, 'amendment_opened', null, 'draft', p_reason_code, p_reason_text, private.uid()
  );

  perform private.emit_event(
    'survey.report.amendment_opened', 'success', 'job_report', v_new_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id),
    coalesce(nullif(btrim(p_reason_text), ''), p_reason_code),
    jsonb_build_object('job_id', p_job_id, 'revision_no', v_next_rev, 'supersedes_report_id', v_released.id)
  );

  return v_new_id;
end;
$$;
