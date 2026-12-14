-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

REVOKE EXECUTE ON FUNCTION document_version_record_scan(p_version_id uuid, p_status text, p_scanner_engine text, p_threat_name text, p_promoted_path text, p_detail jsonb, p_expected_attempts integer) FROM int_sysadmin;

CREATE OR REPLACE FUNCTION after_approval_checklist_issues(
    p_job_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_issues jsonb := '[]'::jsonb;
  v_cnt int := 0;
begin
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    left join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = p_job_id
     and ce.is_applicable is true
     and ce.is_mandatory is true
     and ce.completion_stage = 'after_approval'
     and coalesce(sl.execution_status::text, 'completed') <> 'partial'
     and (ce.result is null or cr.outcome = 'not_examined');
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'after_approval_checklist_unexamined',
      'count', v_cnt,
      'message', format('%s mandatory after-approval checklist item(s) are not yet examined.', v_cnt)
    ));
  end if;

  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = p_job_id
     and ce.is_applicable is true
     and ce.completion_stage = 'after_approval'
     and cr.requires_remark is true
     and nullif(btrim(coalesce(ce.remark, '')), '') is null
     and nullif(btrim(coalesce(ce.not_applicable_reason, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'after_approval_checklist_remark_required',
      'count', v_cnt,
      'message', format('%s after-approval checklist item(s) require a remark or N/A justification.', v_cnt)
    ));
  end if;

  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = p_job_id
     and ce.is_applicable is true
     and ce.completion_stage = 'after_approval'
     and cr.requires_finding is true
     and ce.finding_line_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'after_approval_checklist_finding_required',
      'count', v_cnt,
      'message', format('%s deficient after-approval checklist item(s) require a linked finding.', v_cnt)
    ));
  end if;

  select count(*)::int into v_cnt
    from survey.checklist_entry_particular cep
    join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = p_job_id
     and ce.is_applicable is true
     and ce.completion_stage = 'after_approval'
     and cr.outcome not in ('not_examined', 'not_applicable')
     and cep.is_required is true
     and nullif(btrim(coalesce(cep.attr_result, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'after_approval_checklist_particular_required',
      'count', v_cnt,
      'message', format('%s required after-approval checklist measurement/particular field(s) are empty.', v_cnt)
    ));
  end if;

  return v_issues;
end;
$$;

CREATE OR REPLACE FUNCTION assert_release_sod(
    p_job_id uuid,
    p_lead_user_id uuid,
    p_reviewer_user_id uuid,
    p_prepared_by uuid,
    p_countersigned_by uuid
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
begin
  if v_uid is null then
    raise exception 'unauthenticated_caller' using errcode = '42501';
  end if;
  if v_uid = p_lead_user_id or v_uid = p_prepared_by then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;
  if p_countersigned_by is not null and v_uid = p_countersigned_by then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;
  if exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id and jp.user_id = v_uid
  ) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;
  if p_reviewer_user_id is not null and v_uid <> p_reviewer_user_id then
    raise exception 'only_designated_reviewer_may_release' using errcode = '42501';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION document_latest_version_clean(
    p_document_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select coalesce(
    (
      select dv.scan_status = 'clean'
        from core.document_version dv
       where dv.document_id = p_document_id
       order by dv.revision_no desc
       limit 1
    ),
    false
  );
$$;

REVOKE EXECUTE ON FUNCTION after_approval_checklist_issues(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_release_sod(p_job_id uuid, p_lead_user_id uuid, p_reviewer_user_id uuid, p_prepared_by uuid, p_countersigned_by uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION document_latest_version_clean(p_document_id uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION assert_checklist_editable(
    p_job_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_report survey.job_report;
  v_uid uuid := private.uid();
  v_is_participant boolean := false;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.job_type = 'manual_support' then
    raise exception 'report_not_applicable_for_manual_support' using errcode = '22023';
  end if;

  select * into v_report
    from survey.job_report
   where job_id = p_job_id
     and status in ('draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved')
   limit 1;

  if not found then
    raise exception 'report_not_editable: no open draft report revision' using errcode = '22023';
  end if;

  if v_report.status <> 'draft' then
    raise exception 'report_not_editable: report is frozen in status %', v_report.status using errcode = '22023';
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = v_uid
       and jp.is_monitor is false
  ) into v_is_participant;

  if v_uid is null then
    raise exception 'insufficient_privilege: authenticated user required' using errcode = '42501';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_uid is distinct from v_job.lead_user_id
     and not v_is_participant then
    raise exception 'insufficient_privilege: only attending lead or non-monitor participant may record checklist results'
      using errcode = '42501';
  end if;

  return v_report.id;
end;
$$;

CREATE OR REPLACE FUNCTION assert_job_scope_editable(
    p_job_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_has_any_report boolean := false;
  v_report survey.job_report;
  v_uid uuid := private.uid();
  v_role text := private.active_role();
  v_is_participant boolean := false;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.job_type = 'manual_support' then
    raise exception 'report_not_applicable_for_manual_support' using errcode = '22023';
  end if;

  if v_job.job_status in ('approved', 'completed', 'cancelled') then
    raise exception 'job_scope_locked: job is in % status', v_job.job_status using errcode = '22023';
  end if;

  select exists (
    select 1 from survey.job_report where job_id = p_job_id
  ) into v_has_any_report;

  if v_has_any_report then
    select * into v_report
      from survey.job_report
     where job_id = p_job_id
       and status in ('draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved')
     limit 1;

    if not found then
      raise exception 'report_not_editable: no open draft report revision' using errcode = '22023';
    end if;

    if v_report.status <> 'draft' then
      raise exception 'report_not_editable: report is frozen in status %', v_report.status using errcode = '22023';
    end if;
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = v_uid
       and jp.is_monitor is false
  ) into v_is_participant;

  if v_uid is null then
    raise exception 'insufficient_privilege: authenticated user required' using errcode = '42501';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_uid is distinct from v_job.lead_user_id
     and not v_is_participant
     and v_role not in ('int_manager', 'int_coordinator') then
    raise exception 'insufficient_privilege: only lead, participant, coordinator, or manager may edit job survey scope' using errcode = '42501';
  end if;

  return v_job.org_id;
end;
$$;

CREATE OR REPLACE FUNCTION assert_report_editable(
    p_job_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_report survey.job_report;
  v_uid uuid := private.uid();
  v_role text := private.active_role();
  v_is_participant boolean := false;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.job_type = 'manual_support' then
    raise exception 'report_not_applicable_for_manual_support' using errcode = '22023';
  end if;

  select * into v_report
    from survey.job_report
   where job_id = p_job_id
     and status in ('draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved')
   limit 1;

  if not found then
    raise exception 'report_not_editable: no open draft report revision' using errcode = '22023';
  end if;

  if v_report.status <> 'draft' then
    raise exception 'report_not_editable: report is frozen in status %', v_report.status using errcode = '22023';
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = v_uid
       and jp.is_monitor is false
  ) into v_is_participant;

  if v_uid is null then
    raise exception 'insufficient_privilege: authenticated user required' using errcode = '42501';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_uid is distinct from v_job.lead_user_id
     and not v_is_participant
     and v_role not in ('int_manager') then
    raise exception 'insufficient_privilege: only lead, participant, or manager may edit draft report' using errcode = '42501';
  end if;

  return v_report.id;
end;
$$;

CREATE OR REPLACE FUNCTION assert_report_reporting_editable(
    p_job_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_report survey.job_report;
  v_uid uuid := private.uid();
  v_role text := private.active_role();
  v_is_participant boolean := false;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.job_type = 'manual_support' then
    raise exception 'report_not_applicable_for_manual_support' using errcode = '22023';
  end if;

  select * into v_report
    from survey.job_report
   where job_id = p_job_id
     and status in ('draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved')
   limit 1;

  if not found then
    raise exception 'report_not_editable: no open report revision' using errcode = '22023';
  end if;

  if v_report.status not in ('draft', 'onboard_approved') then
    raise exception 'report_not_editable: report is frozen in status %', v_report.status using errcode = '22023';
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = v_uid
       and jp.is_monitor is false
  ) into v_is_participant;

  if v_uid is null then
    raise exception 'insufficient_privilege: authenticated user required' using errcode = '42501';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_uid is distinct from v_job.lead_user_id
     and not v_is_participant
     and v_role not in ('int_manager') then
    raise exception 'insufficient_privilege: only lead, participant, or manager may edit report' using errcode = '42501';
  end if;

  return v_report.id;
end;
$$;

CREATE OR REPLACE FUNCTION breakdown_event_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SET search_path = ''
AS $$
begin
  raise exception 'breakdown_log_append_only' using errcode = '42501';
end;
$$;

CREATE OR REPLACE FUNCTION credit_ship_breakdown_items_for_job(
    p_job_id uuid
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_credit_date date;
  v_count integer := 0;
  v_rec record;
begin
  -- Prefer latest attendance date on the job, falling back to current_date
  select coalesce(max(a.attended_to)::date, current_date)
    into v_credit_date
    from survey.attendance_record a
   where a.job_id = p_job_id;

  -- ADR-0040: Credit active items whose node has a local (non-carried) checklist entry with credits_breakdown_item = true
  for v_rec in
    select
      sbsi.id,
      sbsi.interval_months,
      coalesce(max(ce.completed_at)::date, v_credit_date) as item_credit_date
      from survey.checklist_entry ce
      join core.checklist_result cr
        on cr.code = ce.result
       and cr.credits_breakdown_item is true
      join fleet.ship_breakdown_survey_item sbsi
        on sbsi.ship_breakdown_node_id = ce.ship_breakdown_node_id
       and sbsi.status = 'active'
      left join survey.survey_line sl on sl.id = ce.survey_line_id
     where ce.job_id = p_job_id
       and ce.is_applicable is true
       and ce.ship_breakdown_node_id is not null
       and ce.carried_from_job_id is null
       and (sl.survey_catalog_id is null or sl.survey_catalog_id = sbsi.survey_catalog_id)
     group by sbsi.id, sbsi.interval_months
  loop
    update fleet.ship_breakdown_survey_item
       set last_credited_date = greatest(coalesce(last_credited_date, v_rec.item_credit_date), v_rec.item_credit_date),
           last_credited_job_id = p_job_id,
           next_due_date = case
             when v_rec.interval_months is not null
               then (greatest(coalesce(last_credited_date, v_rec.item_credit_date), v_rec.item_credit_date) + make_interval(months => v_rec.interval_months))::date
             else next_due_date
           end,
           postponed_to = null
     where id = v_rec.id
       and last_credited_job_id is distinct from p_job_id
       and (last_credited_date is null or v_rec.item_credit_date >= last_credited_date);
    if found then
      v_count := v_count + 1;
    end if;
  end loop;

  return v_count;
end;
$$;

CREATE OR REPLACE FUNCTION document_version_record_scan(
    p_version_id uuid,
    p_status text,
    p_scanner_engine text,
    p_threat_name text DEFAULT NULL,
    p_promoted_path text DEFAULT NULL,
    p_detail jsonb DEFAULT '{}',
    p_expected_attempts integer DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_version core.document_version;
  v_doc core.document;
  v_req survey.survey_request;
  v_job survey.job;
  v_unit_id uuid;
begin
  if not private.is_worker() then
    raise exception 'worker_role_required' using errcode = '42501';
  end if;

  if p_status not in ('clean', 'infected', 'error') then
    raise exception 'invalid_scan_status: %', p_status using errcode = '22023';
  end if;

  if p_status in ('clean', 'infected') and not private.is_approved_scanner(p_scanner_engine) then
    raise exception 'unapproved_scanner_engine' using errcode = '42501';
  end if;

  select * into v_version from core.document_version where id = p_version_id for update;
  if not found then
    raise exception 'version_not_found' using errcode = 'P0002';
  end if;

  -- One verdict per version. Two concurrent scan requests (a double click, two
  -- workers) both reach this point; the second one blocks on the row lock above
  -- and then sees the verdict the first one committed. Recording it again would
  -- duplicate the audit row and could move a clean version back to error or
  -- overwrite its promoted path.
  if v_version.scan_status = p_status then
    return;
  end if;
  if v_version.scan_status = 'clean' then
    raise exception 'scan_already_recorded' using errcode = '22023';
  end if;
  -- Lease check: a late verdict from a worker whose claim expired (crash,
  -- network stall, then a retry by another worker) must not overwrite the
  -- state the current claimant is working from. The fencing token
  -- (p_expected_attempts) catches the case where another worker already
  -- reclaimed the row and extended the lease deadline.
  if private.is_worker()
     and v_version.scan_status <> 'scanning'
     and not (
       p_status = 'error'
       and v_version.scan_status = 'pending'
       and not (v_version.storage_path like 'quarantine/%')
     ) then
    raise exception 'scan_claim_required' using errcode = '22023';
  end if;
  if p_expected_attempts is not null and v_version.scan_attempts <> p_expected_attempts then
    raise exception 'scan_claim_expired' using errcode = '22023';
  end if;
  if v_version.scan_status = 'scanning' and v_version.scan_lease_expires_at < clock_timestamp() then
    raise exception 'scan_claim_expired' using errcode = '22023';
  end if;

  select * into v_doc from core.document where id = v_version.document_id;
  if v_doc.entity_type = 'survey_request' then
    select * into v_req from survey.survey_request where id = v_doc.entity_id;
    v_unit_id := v_req.office_unit_id;
  elsif v_doc.entity_type = 'survey_job' then
    select * into v_job from survey.job where id = v_doc.entity_id;
    v_unit_id := coalesce(v_job.handling_unit_id, v_job.office_unit_id);
  end if;

  if p_status = 'clean' then
    if v_version.scan_status = 'infected' then
      raise exception 'cannot_mark_infected_document_as_clean' using errcode = '42501';
    end if;
    if p_promoted_path is not null and (
      btrim(p_promoted_path) = ''
      or p_promoted_path like 'quarantine/%'
      or position('..' in p_promoted_path) > 0
      or p_promoted_path !~ '^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)+$'
      or left(p_promoted_path, length('documents/' || v_doc.entity_type || '/' || v_doc.entity_id::text || '/'))
         <> ('documents/' || v_doc.entity_type || '/' || v_doc.entity_id::text || '/')
      or length(p_promoted_path) <= length('documents/' || v_doc.entity_type || '/' || v_doc.entity_id::text || '/')
    ) then
      raise exception 'invalid_promoted_path' using errcode = '22023';
    end if;

    update core.document_version
       set scan_status = 'clean',
           scan_lease_expires_at = null,
           scanned_at = clock_timestamp(),
           threat_name = null,
           scanner_engine = p_scanner_engine,
           storage_path = coalesce(p_promoted_path, storage_path)
     where id = p_version_id;

    perform private.emit_event(
      'core.document.scan_passed', 'success', 'document_version', p_version_id, v_unit_id, null,
      jsonb_build_object(
        'scanner_engine', p_scanner_engine,
        'sha256', encode(v_version.sha256, 'hex'),
        'byte_size', v_version.byte_size,
        'promoted_path', p_promoted_path
      )
    );
  elsif p_status = 'infected' then
    update core.document_version
       set scan_status = 'infected',
           scan_lease_expires_at = null,
           scanned_at = clock_timestamp(),
           threat_name = p_threat_name,
           scanner_engine = p_scanner_engine
     where id = p_version_id;

    perform private.emit_event(
      'core.document.malware_detected', 'failure', 'document_version', p_version_id, v_unit_id, null,
      jsonb_build_object(
        'scanner_engine', p_scanner_engine,
        'threat_name', p_threat_name,
        'sha256', encode(v_version.sha256, 'hex'),
        'byte_size', v_version.byte_size,
        'quarantine_path', v_version.storage_path
      )
    );
  else
    -- Transient scan error must not overwrite an already definitive clean or infected verdict!
    if v_version.scan_status in ('clean', 'infected') then
      return;
    end if;

    update core.document_version
       set scan_status = 'error',
           scan_lease_expires_at = null,
           scanned_at = clock_timestamp(),
           scanner_engine = p_scanner_engine
     where id = p_version_id;
  end if;

  insert into audit_trail.malware_scan_run (
    version_id, document_id, file_name, sha256, byte_size,
    scanner_engine, status, threat_name, quarantine_path, promoted_path,
    scanned_by, detail
  ) values (
    p_version_id, v_version.document_id, v_version.file_name, v_version.sha256, v_version.byte_size,
    p_scanner_engine, p_status, p_threat_name, v_version.storage_path, p_promoted_path,
    private.caller_role(),
    p_detail
  );
end;
$$;

CREATE OR REPLACE FUNCTION emit_event(
    p_event_type text,
    p_outcome text,
    p_subject_type text,
    p_subject_id uuid,
    p_scope_unit_id uuid,
    p_reason text,
    p_detail jsonb DEFAULT '{}'
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  c jsonb := private.claims();
  h jsonb := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  v_reason_required boolean;
  v_reason text := coalesce(p_reason, nullif(current_setting('mms.reason', true), ''));
  v_on_behalf_of uuid := nullif(current_setting('mms.on_behalf_of', true), '')::uuid;
  v_authority_rule_id uuid := coalesce((p_detail ->> 'authority_rule_id')::uuid, nullif(current_setting('mms.authority_rule_id', true), '')::uuid);
  v_actor_title text := coalesce(nullif(current_setting('mms.authority_title', true), ''), c ->> 'title');
  v_actor_grade int := coalesce(nullif(current_setting('mms.authority_grade', true), '')::int, nullif(c ->> 'grade', '')::int);
  v_actor_unit_id uuid := coalesce(nullif(current_setting('mms.authority_unit_id', true), '')::uuid, nullif(c ->> 'org_unit_id', '')::uuid);
  v_pos record;
begin
  select reason_required into v_reason_required
    from audit_trail.event_type
   where code = p_event_type;
  if not found then
    raise exception 'invalid_event_type: %', p_event_type using errcode = '22023';
  end if;

  if v_reason_required and (v_reason is null or btrim(v_reason) = '') then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if v_on_behalf_of is not null and not exists (
    select 1 from party.organization where id = v_on_behalf_of
  ) then
    raise exception 'invalid_on_behalf_of' using errcode = '22023';
  end if;

  if v_actor_title is null or v_actor_grade is null or v_actor_unit_id is null then
    select p.job_title_code, t.grade, p.unit_id
      into v_pos
      from iam.staff_position p
      join iam.job_title t on t.code = p.job_title_code
     where p.user_id = nullif(c ->> 'sub', '')::uuid
       and p.valid @> now()
     limit 1;
    if found then
      v_actor_title := coalesce(v_actor_title, v_pos.job_title_code);
      v_actor_grade := coalesce(v_actor_grade, v_pos.grade);
      v_actor_unit_id := coalesce(v_actor_unit_id, v_pos.unit_id);
    end if;
  end if;

  if private.caller_role() = 'int_sysadmin' then
    v_actor_title := coalesce(v_actor_title, 'System Administrator');
    if v_actor_unit_id is null then
      select id into v_actor_unit_id from core.org_unit where unit_type = 'head_office' limit 1;
    end if;
  end if;

  insert into audit_trail.event (
    event_type, outcome, actor_id, session_id, db_role, auth_method,
    on_behalf_of, initiated_by, actor_title, actor_grade, actor_unit_id,
    authority_rule_id, subject_type, subject_id, scope_unit_id,
    request_id, trace_id, source, client_ip, user_agent, reason, detail
  ) values (
    p_event_type,
    p_outcome,
    nullif(c ->> 'sub', '')::uuid,
    nullif(c ->> 'sid', '')::uuid,
    coalesce(nullif(c ->> 'role', ''), private.caller_role()),
    c -> 'amr' ->> 0,
    v_on_behalf_of,
    nullif(current_setting('mms.initiated_by', true), '')::uuid,
    v_actor_title,
    v_actor_grade,
    v_actor_unit_id,
    v_authority_rule_id,
    p_subject_type,
    p_subject_id,
    p_scope_unit_id,
    h ->> 'x-request-id',
    split_part(h ->> 'traceparent', '-', 2),
    private.audit_source(),
    nullif(h ->> 'x-client-ip', '')::inet,
    nullif(h ->> 'user-agent', ''),
    v_reason,
    p_detail
  );

  -- E-07: Clear single-event authority snapshot GUCs so they never leak across calls,
  -- while preserving mms.reason / mms.on_behalf_of for subsequent change_log triggers in the same tx.
  perform set_config('mms.authority_rule_id', '', true);
  perform set_config('mms.authority_title', '', true);
  perform set_config('mms.authority_grade', '', true);
  perform set_config('mms.authority_unit_id', '', true);
end;
$$;

CREATE OR REPLACE FUNCTION post_released_report(
    p_job_report_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_unit_id uuid;
  v_done_date date;
  v_place text;
  v_sl record;
  v_sa fleet.survey_audit;
  v_cat core.survey_audit_catalog;
  v_cycle fleet.survey_cycle;
  v_cycle_id uuid;
  v_new_cycle_id uuid;
  v_obligation_kind text;
  v_next_anniv_idx smallint;
  v_line_done_date date;
  v_completed_advance boolean;
  v_advance_mode text;
  v_new_anniv date;
  v_new_expiry date;
  v_legal_basis text;
  v_flag_is_hssc boolean := true;
  v_flag_amend_expiry boolean := false;
  v_win record;
  v_sibling record;
  v_before jsonb;
  v_other_certs_count int;
  v_effective_end date;
  v_overdue_days int;
  v_completed_for_cycle boolean;
  v_hssc_ref text;
  v_window_rule text;
  v_fl record;
  v_cl record;
  v_new_fc_id uuid;
  v_new_cert_id uuid;
  v_credited_breakdown int := 0;
  v_posted_surveys int := 0;
  v_posted_findings int := 0;
  v_posted_certs int := 0;
  v_snapshot jsonb;
  v_prev_report_id uuid;
  v_old_cert fleet.certificate;
  v_target_cert_id uuid;
begin
  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  select * into v_job from survey.job where id = v_report.job_id for update;
  v_unit_id := coalesce(v_job.handling_unit_id, v_job.office_unit_id);

  select coalesce(max(a.attended_to)::date, v_report.last_attendance_date, current_date)
    into v_done_date
    from survey.attendance_record a
   where a.job_id = v_job.id;

  v_place := left(coalesce(nullif(btrim(v_job.location), ''), 'At Sea'), 50);

  if v_job.ship_id is not null then
    select coalesce(f.is_hssc, false), coalesce(f.amend_expiry_on_advance, false)
      into v_flag_is_hssc, v_flag_amend_expiry
      from fleet.ship s
      left join core.flag f on f.code = s.flag_code
     where s.id = v_job.ship_id;
  end if;

  -- 1. Survey lines -> fleet.survey_audit (HSSC Res. A.1207(34) / SOLAS I/14 / IACS UR Z7)
  -- V13: Deterministic lock ordering (cycles then survey_audit rows by id) to serialize concurrent releases
  for v_sl in
    select sl.*
      from survey.survey_line sl
     where sl.job_id = v_job.id
       and sl.survey_audit_id is not null
       and sl.posted_report_id is null
     order by sl.survey_audit_id
  loop
    select * into v_sa from fleet.survey_audit where id = v_sl.survey_audit_id for update;
    v_cat := null;
    if coalesce(v_sl.survey_catalog_id, v_sa.survey_catalog_id) is not null then
      select * into v_cat
        from core.survey_audit_catalog
       where id = coalesce(v_sl.survey_catalog_id, v_sa.survey_catalog_id);
    end if;

    v_hssc_ref := format('HSSC Res. %s', coalesce(v_cat.hssc_resolution, 'A.1207(34)'));
    v_line_done_date := coalesce(v_sl.completed_date, v_done_date);
    v_obligation_kind := coalesce(
      v_sa.obligation_kind,
      v_cat.obligation_kind,
      case when v_cat.id is not null then private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind) else 'other' end
    );
    v_window_rule := coalesce(v_cat.window_rule, case
      when v_obligation_kind = 'annual' then 'each_anniversary'
      when v_obligation_kind in ('intermediate', 'periodical') then 'second_or_third_anniversary'
      when v_obligation_kind in ('renewal', 'audit_renewal') then 'renewal_3m'
      when v_obligation_kind = 'bottom' then 'bottom_36m'
      when v_obligation_kind = 'audit_intermediate' then 'audit_2nd_3rd'
      else 'interval_from_last'
    end);
    v_cycle_id := coalesce(
      v_sa.survey_cycle_id,
      private.ensure_ship_survey_cycle(v_job.ship_id, v_sa.certificate_id, v_cat.id, null, v_sa.last_held_date)
    );
    v_cycle := null;
    if v_cycle_id is not null then
      select * into v_cycle from fleet.survey_cycle where id = v_cycle_id for update;
    end if;

    v_before := jsonb_build_object(
      'survey_cycle_id', v_sa.survey_cycle_id,
      'last_held_date', v_sa.last_held_date,
      'commenced_date', v_sa.commenced_date,
      'due_date', v_sa.due_date,
      'window_from', v_sa.window_from,
      'window_to', v_sa.window_to,
      'cycle_anniversary_index', v_sa.cycle_anniversary_index,
      'completed_for_cycle', v_sa.completed_for_cycle
    );

    if v_sl.execution_status = 'completed' and v_sl.credit_periodical is true then
      v_legal_basis := v_hssc_ref;
      v_completed_for_cycle := false;

      -- V12 (Option B): Detect and log late completion past effective window end (SOLAS I/14(i))
      v_effective_end := coalesce(v_sa.extension_until, v_sa.window_to, v_sa.due_date);
      if v_effective_end is not null and v_line_done_date > v_effective_end then
        v_overdue_days := (v_line_done_date - v_effective_end)::integer;
        perform private.record_survey_schedule_event(
          v_job.ship_id, 'completed_overdue', v_cycle_id, v_sl.survey_audit_id,
          case when coalesce(v_cat.is_statutory, false) then 'SOLAS I/14(i)' else 'MMS Rules Pt.1 Ch.3' end,
          v_before,
          jsonb_build_object('completed_date', v_line_done_date, 'effective_window_end', v_effective_end, 'overdue_days', v_overdue_days),
          v_job.id, p_job_report_id, null
        );
      end if;

      if v_obligation_kind in ('renewal', 'audit_renewal') then
        if v_cycle.id is null then
          raise exception 'renewal_cycle_required: renewal survey requires an active survey cycle'
            using errcode = '22023';
        end if;
        -- SOLAS I/14(b): explicit threshold against cycle_expiry_date - 3 months
        v_completed_advance := v_line_done_date < (v_cycle.cycle_expiry_date - interval '3 months')::date;
        if v_completed_advance then
          v_new_expiry := (v_line_done_date + interval '5 years')::date;
          v_legal_basis := 'SOLAS I/14(b)(iii)';
        elsif v_line_done_date <= v_cycle.cycle_expiry_date then
          v_new_expiry := (v_cycle.cycle_expiry_date + interval '5 years')::date;
          v_legal_basis := 'SOLAS I/14(b)(i)';
        else
          v_new_expiry := case
            when coalesce(v_sl.dispensation_i_14_g, false) is true then (v_line_done_date + interval '5 years')::date
            else (v_cycle.cycle_expiry_date + interval '5 years')::date
          end;
          v_legal_basis := case
            when coalesce(v_sl.dispensation_i_14_g, false) is true then 'SOLAS I/14(g)'
            else 'SOLAS I/14(b)(ii)'
          end;
        end if;

        -- V2: On a shared HSSC cycle, check if any other certificate on the cycle is NOT renewed in this report
        v_other_certs_count := 0;
        if v_cycle.cycle_kind = 'hssc' and v_sa.certificate_id is not null then
          select count(distinct sa2.certificate_id)::int into v_other_certs_count
            from fleet.survey_audit sa2
           where sa2.survey_cycle_id = v_cycle.id
             and sa2.is_active is true
             and sa2.certificate_id is not null
             and sa2.certificate_id <> v_sa.certificate_id
             and not exists (
               select 1
                 from survey.survey_line sl2
                 join fleet.survey_audit sa3 on sa3.id = sl2.survey_audit_id
                where sl2.job_id = v_job.id
                  and sl2.execution_status = 'completed'
                  and sl2.credit_periodical is true
                  and sa3.certificate_id = sa2.certificate_id
                  and sa3.obligation_kind in ('renewal', 'audit_renewal')
             );
        end if;

        if v_other_certs_count > 0 then
          -- V2: Detach this single renewed certificate into its own per-certificate cycle; leave other certs untouched
          insert into fleet.survey_cycle (
            ship_id, cycle_kind, certificate_id,
            anniversary_month, anniversary_day,
            cycle_start_date, cycle_expiry_date,
            status, is_provisional, supersedes_id, basis_note,
            created_by, updated_by
          ) values (
            v_cycle.ship_id, 'certificate', v_sa.certificate_id,
            extract(month from v_new_expiry)::smallint,
            extract(day from v_new_expiry)::smallint,
            v_line_done_date, v_new_expiry,
            'active', false, v_cycle.id,
            format('Detached from shared HSSC cycle on partial renewal (%s)', v_legal_basis),
            private.uid(), private.uid()
          ) returning id into v_new_cycle_id;

          update fleet.survey_audit
             set survey_cycle_id = v_new_cycle_id,
                 completed_for_cycle = false,
                 cycle_anniversary_index = case
                   when obligation_kind = 'annual' then 1::smallint
                   when obligation_kind in ('intermediate', 'audit_intermediate') then 3::smallint
                   when obligation_kind in ('renewal', 'audit_renewal') then 5::smallint
                   else cycle_anniversary_index
                 end,
                 satisfied_by_survey_audit_id = null,
                 updated_by = private.uid()
           where survey_cycle_id = v_cycle.id
             and certificate_id = v_sa.certificate_id
             and is_active is true;

          select * into v_old_cert from fleet.certificate where id = v_sa.certificate_id for update;
          if found then
            update fleet.certificate
               set is_active = false,
                   updated_by = private.uid()
             where id = v_old_cert.id;

            insert into fleet.certificate (
              certificate_no, version, ship_id, org_id, certificate_template_code,
              status, remarks, issuing_society_code, cert_code, validity_type,
              category, internal_category, description, issue_date, expiry_date,
              extended_date, mlc_declaration_date, mlc_declaration_place, doc_administration,
              cert_document_id, draft_document_id, class_notation_text, notation_reissue_required,
              is_active, created_by, updated_by
            ) values (
              v_old_cert.certificate_no, v_old_cert.version + 1, v_old_cert.ship_id, v_old_cert.org_id,
              v_old_cert.certificate_template_code, 'V', v_old_cert.remarks, v_old_cert.issuing_society_code,
              v_old_cert.cert_code, v_old_cert.validity_type, v_old_cert.category, v_old_cert.internal_category,
              v_old_cert.description, v_line_done_date, v_new_expiry,
              null, v_old_cert.mlc_declaration_date, v_old_cert.mlc_declaration_place, v_old_cert.doc_administration,
              null, null,
              case when v_old_cert.cert_code = 'CL' and v_old_cert.ship_id is not null then private.compose_ship_class_string(v_old_cert.ship_id) else v_old_cert.class_notation_text end,
              false, true, private.uid(), private.uid()
            ) returning id into v_new_cert_id;

            update fleet.certificate
               set superseded_by_id = v_new_cert_id,
                   updated_by = private.uid()
             where id = v_old_cert.id;

            update fleet.survey_cycle
               set certificate_id = v_new_cert_id,
                   updated_by = private.uid()
             where id = v_new_cycle_id;

            update fleet.survey_audit
               set certificate_id = v_new_cert_id,
                   updated_by = private.uid()
             where survey_cycle_id = v_new_cycle_id
               and certificate_id = v_old_cert.id
               and is_active is true;
          end if;

          perform private.record_survey_schedule_event(
            v_job.ship_id, 'harmonisation_broken', v_new_cycle_id, v_sl.survey_audit_id, v_legal_basis,
            v_before,
            jsonb_build_object('detached_certificate_id', v_sa.certificate_id, 'other_certificates_remaining', v_other_certs_count),
            v_job.id, p_job_report_id, null
          );
          v_cycle_id := v_new_cycle_id;
          perform private.recompute_cycle_survey_windows(v_new_cycle_id, false);
        else
          update fleet.survey_cycle
             set status = 'superseded',
                 updated_by = private.uid()
           where id = v_cycle.id;

          insert into fleet.survey_cycle (
            ship_id, cycle_kind, certificate_id,
            anniversary_month, anniversary_day,
            cycle_start_date, cycle_expiry_date,
            harmonised_with_id, status, is_provisional, supersedes_id, basis_note,
            created_by, updated_by
          ) values (
            v_cycle.ship_id, v_cycle.cycle_kind, v_cycle.certificate_id,
            extract(month from v_new_expiry)::smallint,
            extract(day from v_new_expiry)::smallint,
            v_line_done_date, v_new_expiry,
            v_cycle.harmonised_with_id, 'active', false, v_cycle.id,
            format('Re-based by renewal survey (%s)', v_legal_basis),
            private.uid(), private.uid()
          ) returning id into v_new_cycle_id;

          -- V3: Repoint any linked dependent cycles (e.g. class) to the new HSSC master cycle
          if v_cycle.cycle_kind = 'hssc' then
            update fleet.survey_cycle
               set harmonised_with_id = v_new_cycle_id,
                   updated_by = private.uid()
             where harmonised_with_id = v_cycle.id
               and status = 'active';
          end if;

          update fleet.survey_audit
             set survey_cycle_id = v_new_cycle_id,
                 completed_for_cycle = false,
                 cycle_anniversary_index = case
                   when obligation_kind = 'annual' then 1::smallint
                   when obligation_kind in ('intermediate', 'audit_intermediate') then 3::smallint
                   when obligation_kind in ('renewal', 'audit_renewal') then 5::smallint
                   else cycle_anniversary_index
                 end,
                 satisfied_by_survey_audit_id = null,
                 updated_by = private.uid()
           where survey_cycle_id = v_cycle.id
             and is_active is true;

          v_target_cert_id := coalesce(v_cycle.certificate_id, v_sa.certificate_id);
          if v_target_cert_id is not null then
            select * into v_old_cert from fleet.certificate where id = v_target_cert_id for update;
            if found then
              update fleet.certificate
                 set is_active = false,
                     updated_by = private.uid()
               where id = v_old_cert.id;

              insert into fleet.certificate (
                certificate_no, version, ship_id, org_id, certificate_template_code,
                status, remarks, issuing_society_code, cert_code, validity_type,
                category, internal_category, description, issue_date, expiry_date,
                extended_date, mlc_declaration_date, mlc_declaration_place, doc_administration,
                cert_document_id, draft_document_id, class_notation_text, notation_reissue_required,
                is_active, created_by, updated_by
              ) values (
                v_old_cert.certificate_no, v_old_cert.version + 1, v_old_cert.ship_id, v_old_cert.org_id,
                v_old_cert.certificate_template_code, 'V', v_old_cert.remarks, v_old_cert.issuing_society_code,
                v_old_cert.cert_code, v_old_cert.validity_type, v_old_cert.category, v_old_cert.internal_category,
                v_old_cert.description, v_line_done_date, v_new_expiry,
                null, v_old_cert.mlc_declaration_date, v_old_cert.mlc_declaration_place, v_old_cert.doc_administration,
                null, null,
                case when v_old_cert.cert_code = 'CL' and v_old_cert.ship_id is not null then private.compose_ship_class_string(v_old_cert.ship_id) else v_old_cert.class_notation_text end,
                false, true, private.uid(), private.uid()
              ) returning id into v_new_cert_id;

              update fleet.certificate
                 set superseded_by_id = v_new_cert_id,
                     updated_by = private.uid()
               where id = v_old_cert.id;

              if v_cycle.certificate_id = v_old_cert.id then
                update fleet.survey_cycle
                   set certificate_id = v_new_cert_id,
                       updated_by = private.uid()
                 where id = v_new_cycle_id;
              end if;

              update fleet.survey_audit
                 set certificate_id = v_new_cert_id,
                     updated_by = private.uid()
               where survey_cycle_id = v_new_cycle_id
                 and certificate_id = v_old_cert.id
                 and is_active is true;
            end if;
          end if;

          v_cycle_id := v_new_cycle_id;
          perform private.recompute_cycle_survey_windows(v_new_cycle_id, true);
        end if;

        select w.due_date, w.window_from, w.window_to
          into v_win
          from private.survey_window(v_new_cycle_id, v_obligation_kind, 5::smallint, v_line_done_date, v_cat.id) w;

        update fleet.survey_audit
           set survey_cycle_id = v_new_cycle_id,
               obligation_kind = v_obligation_kind,
               cycle_anniversary_index = 5::smallint,
               completed_for_cycle = false,
               last_held_date = v_line_done_date,
               last_completed_job_id = v_job.id,
               commenced_date = null,
               commenced_job_id = null,
               extension_until = null,
               extension_basis = null,
               extension_document_id = null,
               postponement_date = null,
               place_held = v_place,
               due_date = v_win.due_date,
               window_from = v_win.window_from,
               window_to = v_win.window_to,
               schedule_status = 'B',
               is_ordered = false,
               updated_by = private.uid()
         where id = v_sl.survey_audit_id;

        perform private.record_survey_schedule_event(
          v_job.ship_id, 'cycle_rebased', v_new_cycle_id, v_sl.survey_audit_id, v_legal_basis,
          v_before,
          jsonb_build_object(
            'survey_cycle_id', v_new_cycle_id,
            'cycle_expiry_date', v_new_expiry,
            'due_date', v_win.due_date,
            'window_from', v_win.window_from,
            'window_to', v_win.window_to
          ),
          v_job.id, p_job_report_id, null
        );
      else
        v_completed_advance :=
          coalesce(v_sl.is_advance_survey, false)
          or (v_sa.window_from is not null and v_line_done_date < v_sa.window_from);

        -- V11: Mark completed_for_cycle when Annual #4 or 2nd/3rd Intermediate is finished
        if v_window_rule = 'each_anniversary' then
          if coalesce(v_sa.cycle_anniversary_index, 1) >= 4 then
            v_next_anniv_idx := 4::smallint;
            v_completed_for_cycle := true;
          else
            v_next_anniv_idx := (coalesce(v_sa.cycle_anniversary_index, 1) + 1)::smallint;
          end if;
        elsif v_window_rule in ('second_or_third_anniversary', 'audit_2nd_3rd') then
          v_next_anniv_idx := v_sa.cycle_anniversary_index;
          v_completed_for_cycle := true;
        else
          v_next_anniv_idx := v_sa.cycle_anniversary_index;
        end if;

        -- V5 + Decision #1: Both statutory AND class advance surveys ALWAYS amend the anniversary date (SOLAS I/14(h)(i)+(ii))
        if v_completed_advance and v_window_rule in ('each_anniversary', 'second_or_third_anniversary') and v_cycle.id is not null then
          v_advance_mode := coalesce(
            v_sl.advance_mode,
            case when v_flag_amend_expiry is true then 'amend_expiry' else 'keep_expiry_add_surveys' end
          );
          v_new_anniv := coalesce(v_sl.amended_anniversary_date, v_line_done_date);
          v_new_expiry := v_cycle.cycle_expiry_date;

          if v_advance_mode = 'amend_expiry' or v_flag_amend_expiry is true then
            v_legal_basis := 'SOLAS I/14(h)(i)-(ii)';
            v_new_expiry := least(
              v_cycle.cycle_expiry_date,
              private.anniversary_in_year(
                extract(month from v_new_anniv)::smallint,
                extract(day from v_new_anniv)::smallint,
                extract(year from v_cycle.cycle_expiry_date)::integer
              )
            );
          else
            v_legal_basis := 'SOLAS I/14(h)(i)-(iii)';
          end if;

          update fleet.survey_cycle
             set anniversary_month = extract(month from v_new_anniv)::smallint,
                 anniversary_day = extract(day from v_new_anniv)::smallint,
                 cycle_expiry_date = v_new_expiry,
                 basis_note = format('Anniversary amended on advance survey (%s)', v_legal_basis),
                 updated_by = private.uid()
           where id = v_cycle.id;

          perform private.recompute_cycle_survey_windows(v_cycle.id, true);

          perform private.record_survey_schedule_event(
            v_job.ship_id, 'anniversary_amended', v_cycle.id, v_sl.survey_audit_id, v_legal_basis,
            v_before,
            jsonb_build_object(
              'anniversary_month', extract(month from v_new_anniv)::smallint,
              'anniversary_day', extract(day from v_new_anniv)::smallint,
              'cycle_expiry_date', v_new_expiry,
              'advance_mode', v_advance_mode,
              'flag_amend_expiry_on_advance', v_flag_amend_expiry
            ),
            v_job.id, p_job_report_id, null
          );
        end if;

        select w.due_date, w.window_from, w.window_to
          into v_win
          from private.survey_window(v_cycle_id, v_obligation_kind, v_next_anniv_idx, v_line_done_date, v_cat.id) w;

        update fleet.survey_audit
           set survey_cycle_id = v_cycle_id,
               obligation_kind = v_obligation_kind,
               cycle_anniversary_index = v_next_anniv_idx,
               completed_for_cycle = v_completed_for_cycle,
               last_held_date = v_line_done_date,
               last_completed_job_id = v_job.id,
               commenced_date = null,
               commenced_job_id = null,
               extension_until = null,
               extension_basis = null,
               extension_document_id = null,
               postponement_date = null,
               place_held = v_place,
               due_date = v_win.due_date,
               window_from = v_win.window_from,
               window_to = v_win.window_to,
               schedule_status = 'B',
               is_ordered = false,
               updated_by = private.uid()
         where id = v_sl.survey_audit_id;

        -- V9: Intermediate / 2nd-3rd Periodical waives ONLY the matching certificate's Annual survey (never wildcard on null)
        if v_window_rule = 'second_or_third_anniversary' and v_cycle_id is not null
           and (v_sa.certificate_id is not null or v_sa.certificate_type_code is not null) then
          for v_sibling in
            select id
              from fleet.survey_audit
             where survey_cycle_id = v_cycle_id
               and obligation_kind = 'annual'
               and is_active is true
               and id <> v_sl.survey_audit_id
               and (
                 (v_sa.certificate_id is not null and certificate_id = v_sa.certificate_id)
                 or (v_sa.certificate_id is null and v_sa.certificate_type_code is not null and certificate_type_code = v_sa.certificate_type_code)
               )
             order by id
               for update
          loop
            update fleet.survey_audit
               set satisfied_by_survey_audit_id = v_sl.survey_audit_id,
                   cycle_anniversary_index = least(coalesce(cycle_anniversary_index, 2) + 1, 4)::smallint,
                   updated_by = private.uid()
             where id = v_sibling.id;

            perform private.record_survey_schedule_event(
              v_job.ship_id, 'obligation_waived_by_intermediate', v_cycle_id, v_sibling.id, v_hssc_ref,
              null,
              jsonb_build_object('satisfied_by_survey_audit_id', v_sl.survey_audit_id),
              v_job.id, p_job_report_id, null
            );
          end loop;
          perform private.recompute_cycle_survey_windows(v_cycle_id, false);
        end if;
      end if;

      v_posted_surveys := v_posted_surveys + 1;
      perform private.record_survey_schedule_event(
        v_job.ship_id, 'credited', v_cycle_id, v_sl.survey_audit_id, v_legal_basis,
        v_before,
        jsonb_build_object(
          'last_held_date', v_line_done_date,
          'due_date', v_win.due_date,
          'window_from', v_win.window_from,
          'window_to', v_win.window_to,
          'completed_for_cycle', v_completed_for_cycle,
          'advance_survey', v_completed_advance,
          'advance_mode', v_sl.advance_mode
        ),
        v_job.id, p_job_report_id, null
      );
      perform private.emit_event(
        'fleet.survey_audit.credited', 'success', 'survey_audit', v_sl.survey_audit_id, v_unit_id,
        format(
          '%s by released report rev %s',
          case when v_completed_advance then 'Credited in advance' else 'Credited' end,
          v_report.revision_no
        ),
        jsonb_build_object(
          'job_id', v_job.id,
          'job_report_id', p_job_report_id,
          'done_date', v_line_done_date,
          'advance_survey', v_completed_advance,
          'advance_mode', v_sl.advance_mode,
          'amended_anniversary_date', v_sl.amended_anniversary_date,
          'advance_reason', v_sl.advance_reason,
          'due_date', v_win.due_date,
          'window_from', v_win.window_from,
          'window_to', v_win.window_to
        )
      );
    elsif v_sl.execution_status = 'partial' then
      -- Split-attendance commencement: record commenced_date without overwriting last_held_date (W9)
      update fleet.survey_audit
         set commenced_date = coalesce(commenced_date, v_line_done_date),
             commenced_job_id = coalesce(commenced_job_id, v_job.id),
             place_held = v_place,
             schedule_status = 'P',
             updated_by = private.uid()
       where id = v_sl.survey_audit_id;
      v_posted_surveys := v_posted_surveys + 1;
      perform private.record_survey_schedule_event(
        v_job.ship_id,
        case when v_obligation_kind in ('renewal', 'audit_renewal') then 'renewal_commenced' else 'partial_credited' end,
        v_cycle_id, v_sl.survey_audit_id, 'IACS UR Z7',
        v_before,
        jsonb_build_object('commenced_date', coalesce(v_sa.commenced_date, v_line_done_date), 'commenced_job_id', coalesce(v_sa.commenced_job_id, v_job.id)),
        v_job.id, p_job_report_id, null
      );
      perform private.emit_event(
        'fleet.survey_audit.credited', 'success', 'survey_audit', v_sl.survey_audit_id, v_unit_id,
        format('Partially held (commenced) by released report rev %s', v_report.revision_no),
        jsonb_build_object(
          'job_id', v_job.id,
          'job_report_id', p_job_report_id,
          'done_date', v_line_done_date,
          'partial', true,
          'advance_survey', coalesce(v_sl.is_advance_survey, false),
          'advance_reason', v_sl.advance_reason
        )
      );
    elsif v_sl.execution_status = 'postponed' then
      -- V6: Extension must already be granted via api.survey_extension_grant (enforced by Gate 7g); never write unvalidated dates here.
      if v_sa.extension_until is null or v_sa.extension_basis is null then
        raise exception 'postponement_extension_required: grant extension via api.survey_extension_grant before release'
          using errcode = '22023';
      end if;
      v_posted_surveys := v_posted_surveys + 1;
      perform private.emit_event(
        'fleet.survey_audit.postponed', 'success', 'survey_audit', v_sl.survey_audit_id, v_unit_id,
        format('Postponed to %s (%s) confirmed by released report rev %s', v_sa.extension_until, v_sa.extension_basis, v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'extension_until', v_sa.extension_until, 'extension_basis', v_sa.extension_basis)
      );
    end if;

    if (v_sl.execution_status = 'completed' and v_sl.credit_periodical is true)
       or v_sl.execution_status in ('partial', 'postponed') then
      update survey.survey_line
         set posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_sl.id;
    end if;
  end loop;

  -- 2. Finding lines -> fleet.finding_comment
  for v_fl in
    select fl.*
      from survey.finding_line fl
     where fl.job_id = v_job.id
       and fl.posted_report_id is null
     order by fl.created_at, fl.id
  loop
    if v_fl.finding_comment_id is null then
      insert into fleet.finding_comment (
        ship_id, org_id, finding_type, is_private, date_issued, place_issued,
        due_date, status, postponed_due_date, mms_reference, subject, body,
        regulatory_reference, severity, raised_by, flag_concurrence_doc_id,
        ship_breakdown_node_id, created_by, updated_by
      ) values (
        v_job.ship_id, v_job.org_id, coalesce(v_fl.finding_type, 'M'), v_fl.is_private,
        coalesce(v_fl.issued_onboard_at::date, v_done_date), v_place,
        v_fl.due_date, coalesce(v_fl.status, 'A'), v_fl.postponed_due_date,
        v_fl.mms_reference, coalesce(v_fl.subject, 'Survey Finding'), coalesce(v_fl.body, ''),
        v_fl.regulatory_reference, v_fl.severity, coalesce(v_fl.raised_by, v_report.prepared_by),
        v_fl.flag_concurrence_doc_id, v_fl.ship_breakdown_node_id,
        private.uid(), private.uid()
      ) returning id into v_new_fc_id;

      update survey.finding_line
         set finding_comment_id = v_new_fc_id,
             posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_fl.id;

      v_posted_findings := v_posted_findings + 1;
      perform private.emit_event(
        'fleet.finding.created', 'success', 'finding_comment', v_new_fc_id, v_unit_id,
        format('Raised by released report rev %s', v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'finding_line_id', v_fl.id)
      );
    elsif v_fl.status = 'C' then
      perform private.finding_comment_apply_close(
        v_fl.finding_comment_id, v_job.id,
        format('Closed by released report rev %s', v_report.revision_no),
        v_fl.flag_concurrence_doc_id
      );
      update survey.finding_line
         set posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_fl.id;
      v_posted_findings := v_posted_findings + 1;
    else
      update fleet.finding_comment
         set due_date = coalesce(v_fl.due_date, due_date),
             postponed_due_date = coalesce(v_fl.postponed_due_date, postponed_due_date),
             status = coalesce(v_fl.status, status),
             subject = coalesce(v_fl.subject, subject),
             body = coalesce(v_fl.body, body),
             severity = coalesce(v_fl.severity, severity),
             regulatory_reference = coalesce(v_fl.regulatory_reference, regulatory_reference),
             ship_breakdown_node_id = coalesce(v_fl.ship_breakdown_node_id, ship_breakdown_node_id),
             updated_by = private.uid()
       where id = v_fl.finding_comment_id;
      v_posted_findings := v_posted_findings + 1;
      perform private.emit_event(
        'fleet.finding.updated', 'success', 'finding_comment', v_fl.finding_comment_id, v_unit_id,
        format('Updated by released report rev %s', v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'finding_line_id', v_fl.id)
      );
      update survey.finding_line
         set posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_fl.id;
    end if;
  end loop;

  -- 3. Certificate lines -> fleet.certificate
  for v_cl in
    select cl.*
      from survey.certificate_line cl
     where cl.job_id = v_job.id
       and cl.line_status = 'active'
       and cl.posted_report_id is null
     order by cl.created_at, cl.id
  loop
    if v_cl.action_code in ('I', 'RI') and v_cl.ref_certificate_id is null then
      insert into fleet.certificate (
        certificate_no, version, ship_id, org_id, certificate_template_code,
        status, issuing_society_code, cert_code, validity_type, category,
        internal_category, description, issue_date, expiry_date, extended_date,
        mlc_declaration_date, mlc_declaration_place, doc_administration,
        cert_document_id, draft_document_id, is_active, created_by, updated_by
      ) values (
        v_cl.certificate_no, v_cl.version, v_job.ship_id, v_job.org_id, v_cl.certificate_template_code,
        'V', 'MMS', v_cl.cert_code, v_cl.validity_type, v_cl.category,
        v_cl.internal_category, v_cl.description, coalesce(v_cl.issued_onboard_at::date, v_done_date),
        v_cl.expiry_date, v_cl.extended_date, v_cl.mlc_declaration_date,
        v_cl.mlc_declaration_place, v_cl.doc_administration,
        v_cl.cert_document_id, v_cl.draft_document_id, true, private.uid(), private.uid()
      ) returning id into v_new_cert_id;

      update survey.certificate_line
         set ref_certificate_id = v_new_cert_id,
             posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_cl.id;

      v_posted_certs := v_posted_certs + 1;
      perform private.emit_event(
        'fleet.certificate.issued', 'success', 'certificate', v_new_cert_id, v_unit_id,
        format('Issued by released report rev %s', v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'certificate_line_id', v_cl.id)
      );
    elsif v_cl.ref_certificate_id is not null then
      if v_cl.action_code = 'W' then
        update fleet.certificate
           set status = 'W',
               is_active = false,
               updated_by = private.uid()
         where id = v_cl.ref_certificate_id;
      elsif v_cl.action_code = 'EX' then
        update fleet.certificate
           set extended_date = coalesce(v_cl.extended_date, extended_date),
               expiry_date = coalesce(v_cl.expiry_date, expiry_date),
               updated_by = private.uid()
         where id = v_cl.ref_certificate_id;
      elsif v_cl.action_code in ('EN', 'S') then
        update fleet.certificate
           set expiry_date = coalesce(v_cl.expiry_date, expiry_date),
               remarks = coalesce(v_cl.description, remarks),
               updated_by = private.uid()
         where id = v_cl.ref_certificate_id;
      else
        raise exception 'invalid_certificate_action: action % cannot mutate an existing certificate', v_cl.action_code
          using errcode = '22023';
      end if;

      update survey.certificate_line
         set posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_cl.id;

      v_posted_certs := v_posted_certs + 1;
      perform private.emit_event(
        'fleet.certificate.updated', 'success', 'certificate', v_cl.ref_certificate_id, v_unit_id,
        format('Action %s applied by released report rev %s', v_cl.action_code, v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'action_code', v_cl.action_code)
      );
    elsif v_cl.action_code not in ('I', 'RI') then
      raise exception 'invalid_certificate_action: action % requires ref_certificate_id', v_cl.action_code
        using errcode = '22023';
    end if;
  end loop;

  -- 4. Breakdown credits (R3: moved from approve to release, idempotent per job)
  v_credited_breakdown := private.credit_ship_breakdown_items_for_job(v_job.id);

  -- 5. Supersede any previous released revision for this job
  select id into v_prev_report_id
    from survey.job_report
   where job_id = v_job.id
     and status = 'released'
     and id <> p_job_report_id
   for update;

  if v_prev_report_id is not null then
    update survey.job_report
       set status = 'superseded',
           updated_by = private.uid()
     where id = v_prev_report_id;

    insert into survey.job_report_event (
      job_report_id, event_type, from_status, to_status, reason, actor_id
    ) values (
      v_prev_report_id, 'superseded', 'released', 'superseded',
      format('Superseded by revision %s', v_report.revision_no), private.uid()
    );
  end if;

  -- 6. Build and store immutable content snapshot
  v_snapshot := private.report_build_snapshot(v_job.id, p_job_report_id);

  update survey.job_report
     set content_snapshot = v_snapshot,
         updated_by = private.uid()
   where id = p_job_report_id;

  return jsonb_build_object(
    'postedSurveys', v_posted_surveys,
    'postedFindings', v_posted_findings,
    'postedCertificates', v_posted_certs,
    'creditedBreakdownItems', v_credited_breakdown,
    'supersededReportId', v_prev_report_id
  );
end;
$$;

CREATE OR REPLACE FUNCTION record_survey_schedule_event(
    p_ship_id uuid,
    p_event_type text,
    p_survey_cycle_id uuid DEFAULT NULL,
    p_survey_audit_id uuid DEFAULT NULL,
    p_legal_basis text DEFAULT NULL,
    p_before_values jsonb DEFAULT NULL,
    p_after_values jsonb DEFAULT NULL,
    p_job_id uuid DEFAULT NULL,
    p_job_report_id uuid DEFAULT NULL,
    p_authorisation_document_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
begin
  if p_ship_id is null then
    raise exception 'schedule_event_ship_required' using errcode = '22023';
  end if;
  if nullif(btrim(coalesce(p_event_type, '')), '') is null then
    raise exception 'schedule_event_type_required' using errcode = '22023';
  end if;

  insert into fleet.survey_schedule_event (
    ship_id,
    survey_cycle_id,
    survey_audit_id,
    event_type,
    legal_basis,
    before_values,
    after_values,
    job_id,
    job_report_id,
    authorisation_document_id,
    actor_id
  ) values (
    p_ship_id,
    p_survey_cycle_id,
    p_survey_audit_id,
    p_event_type,
    p_legal_basis,
    p_before_values,
    p_after_values,
    p_job_id,
    p_job_report_id,
    p_authorisation_document_id,
    private.uid()
  ) returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION report_completeness_issues(
    p_job_report_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_wf core.report_workflow_type;
  v_ship fleet.ship;
  v_issues jsonb := '[]'::jsonb;
  v_cnt integer;
  v_req record;
begin
  select * into v_report from survey.job_report where id = p_job_report_id;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  select * into v_job from survey.job where id = v_report.job_id;
  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;
  if v_job.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_job.ship_id;
  end if;

  -- 1. Attendance check
  if v_wf.requires_attendance then
    select count(*)::int into v_cnt
      from survey.attendance_record a
     where a.job_id = v_job.id;
    if v_cnt = 0 then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'attendance_required',
        'message', 'At least one attendance record is required before submission.'
      ));
    end if;
  end if;

  -- 2. Survey line execution status check
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'survey_line_status_missing',
      'count', v_cnt,
      'message', format('%s survey line(s) are missing an execution status.', v_cnt)
    ));
  end if;

  -- 3. Statutory completed survey lines require at least one certificate action
  if v_wf.code = 'statutory' then
    select count(*)::int into v_cnt
      from survey.survey_line sl
      join core.survey_audit_catalog sac on sac.id = sl.survey_catalog_id
     where sl.job_id = v_job.id
       and sac.is_statutory is true
       and sl.execution_status = 'completed';
    if v_cnt > 0 and not exists (select 1 from survey.certificate_line cl where cl.job_id = v_job.id) then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'statutory_certificate_action_required',
        'message', 'Completed statutory survey lines require at least one certificate action.'
      ));
    end if;
  end if;

  -- 4. Finding lines completeness (type, subject, body, and severity for non-conformities/deficiencies)
  select count(*)::int into v_cnt
    from survey.finding_line fl
   where fl.job_id = v_job.id
     and (
       fl.finding_type is null
       or nullif(btrim(coalesce(fl.subject, '')), '') is null
       or nullif(btrim(coalesce(fl.body, '')), '') is null
       or (fl.finding_type in ('N', 'D') and fl.severity is null)
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'finding_incomplete',
      'count', v_cnt,
      'message', format('%s finding line(s) are missing required type, subject, body, or severity.', v_cnt)
    ));
  end if;

  -- 5. MC testing requires a certificate line
  if v_wf.code = 'mc_testing' then
    if not exists (select 1 from survey.certificate_line cl where cl.job_id = v_job.id) then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'product_certificate_required',
        'message', 'M&C testing reports require at least one product certificate line.'
      ));
    end if;
  end if;

  -- 6. Conditional required clean documents (e.g. ESP thickness measurement report, PAC approval letter)
  for v_req in
    select r.id, r.doc_type, r.description
      from core.report_document_requirement r
     where r.workflow_type_code = v_wf.code
       and r.is_active is true
       and (r.vessel_type_mms is null or r.vessel_type_mms = v_ship.type_mms)
       and (
         r.survey_audit_type_code is null
         or exists (
           select 1
             from survey.survey_line sl
             join core.survey_audit_catalog sac on sac.id = sl.survey_catalog_id
            where sl.job_id = v_job.id
              and sac.survey_audit_type_code = r.survey_audit_type_code
         )
       )
  loop
    if not exists (
      select 1
        from core.document d
       where d.entity_type in ('survey_job', 'job_report')
         and d.entity_id in (v_job.id, v_report.id)
         and d.doc_type = v_req.doc_type
         and d.status = 'active'
         and private.document_latest_version_clean(d.id)
    ) then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'required_document_missing',
        'docType', v_req.doc_type,
        'message', format('Clean required document missing: %s (%s).', v_req.description, v_req.doc_type)
      ));
    end if;
  end loop;

  -- 7. ADR-0040: Checklist completeness gates (data-driven via core.checklist_result)
  -- 7a. Mandatory applicable before_approval entries still unexamined on COMPLETED survey lines (F16: postponed/partial exempt)
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    left join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and ce.is_applicable is true
     and ce.is_mandatory is true
     and ce.completion_stage = 'before_approval'
     and coalesce(sl.execution_status::text, 'completed') = 'completed'
     and (ce.result is null or cr.outcome = 'not_examined');
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_mandatory_unexamined',
      'count', v_cnt,
      'message', format('%s mandatory applicable checklist item(s) are not yet examined.', v_cnt)
    ));
  end if;

  -- 7a-partial. Partial (part-held) survey lines with an initialized checklist must examine at least 1 applicable item (F16)
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status = 'partial'
     and exists (
       select 1 from survey.checklist_entry ce
        where ce.survey_line_id = sl.id
          and ce.is_applicable is true
     )
     and not exists (
       select 1
         from survey.checklist_entry ce
         join core.checklist_result cr on cr.code = ce.result
        where ce.survey_line_id = sl.id
          and ce.is_applicable is true
          and cr.outcome <> 'not_examined'
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_partial_none_examined',
      'count', v_cnt,
      'message', format('%s partial survey line(s) have no examined checklist items.', v_cnt)
    ));
  end if;

  -- 7b. Split remark vs N/A justification gates (F17) on non-postponed lines
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and cr.requires_remark is true
     and cr.outcome = 'not_applicable'
     and nullif(btrim(coalesce(ce.not_applicable_reason, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_na_reason_required',
      'count', v_cnt,
      'message', format('%s not-applicable checklist item(s) require an N/A justification.', v_cnt)
    ));
  end if;

  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and cr.requires_remark is true
     and cr.outcome <> 'not_applicable'
     and nullif(btrim(coalesce(ce.remark, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_remark_required',
      'count', v_cnt,
      'message', format('%s checklist item(s) require a remark.', v_cnt)
    ));
  end if;

  -- 7c. Deficient entries requiring a linked finding/condition
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and cr.requires_finding is true
     and ce.finding_line_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_finding_required',
      'count', v_cnt,
      'message', format('%s deficient checklist item(s) require a linked finding or condition.', v_cnt)
    ));
  end if;

  -- 7d. Required particulars missing on answered applicable checklist entries
  select count(*)::int into v_cnt
    from survey.checklist_entry_particular cep
    join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and cr.outcome not in ('not_examined', 'not_applicable')
     and cep.is_required is true
     and nullif(btrim(coalesce(cep.attr_result, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_particular_required',
      'count', v_cnt,
      'message', format('%s required checklist measurement/particular field(s) are empty.', v_cnt)
    ));
  end if;

  -- 7d-range. Out-of-range numeric particulars require an explanatory remark or linked finding (F18)
  select count(*)::int into v_cnt
    from survey.checklist_entry_particular cep
    join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and cr.outcome not in ('not_examined', 'not_applicable')
     and cep.data_type in ('integer', 'decimal')
     and nullif(btrim(coalesce(cep.attr_result, '')), '') is not null
     and btrim(cep.attr_result) ~ '^-?[0-9]+(\.[0-9]+)?$'
     and (
       (cep.min_value is not null and btrim(cep.attr_result)::numeric < cep.min_value)
       or (cep.max_value is not null and btrim(cep.attr_result)::numeric > cep.max_value)
     )
     and nullif(btrim(coalesce(ce.remark, '')), '') is null
     and ce.finding_line_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_particular_out_of_range_remark_required',
      'count', v_cnt,
      'message', format('%s out-of-range checklist measurement(s) require a remark or linked finding.', v_cnt)
    ));
  end if;

  -- 7e. Completed periodical survey lines that have an active published checklist template but no initialized checklist entries
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sl.survey_catalog_id is not null
     and exists (
       select 1
         from core.checklist_template rt
         join core.checklist_template_version v
           on v.checklist_template_code = rt.code
          and v.status = 'published'
          and (v.effective_from is null or v.effective_from <= current_date)
        where rt.survey_catalog_id = sl.survey_catalog_id
          and rt.is_active is true
     )
     and not exists (
       select 1
         from survey.checklist_entry ce
        where ce.survey_line_id = sl.id
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_not_initialized',
      'count', v_cnt,
      'message', format('%s completed periodical survey line(s) have a published checklist template but no initialized checklist.', v_cnt)
    ));
  end if;

  -- 7f. Advance periodical survey amended anniversary date must be within [completed_date, completed_date + 3 months] (SOLAS I/14(h), V21)
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sl.amended_anniversary_date is not null
     and (
       sl.amended_anniversary_date < coalesce(sl.completed_date, v_report.last_attendance_date, current_date)
       or sl.amended_anniversary_date > (coalesce(sl.completed_date, v_report.last_attendance_date, current_date) + interval '3 months')::date
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'advance_anniversary_out_of_range',
      'count', v_cnt,
      'message', format('%s advance periodical survey line(s) have an amended anniversary date outside the SOLAS I/14(h) 3-month limit after completion.', v_cnt)
    ));
  end if;

  -- 7g. Postponed survey lines must have an approved extension granted via api.survey_extension_grant (V6)
  select count(*)::int into v_cnt
    from survey.survey_line sl
    join fleet.survey_audit sa on sa.id = sl.survey_audit_id
   where sl.job_id = v_job.id
     and sl.execution_status = 'postponed'
     and (sa.extension_until is null or sa.extension_basis is null);
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'postponement_extension_required',
      'count', v_cnt,
      'message', format('%s postponed survey line(s) lack an approved extension/postponement record.', v_cnt)
    ));
  end if;

  -- 7h. Overdue statutory completion without extension requires a certificate line on the report (SOLAS I/14(i), Option B, V12)
  select count(*)::int into v_cnt
    from survey.survey_line sl
    join fleet.survey_audit sa on sa.id = sl.survey_audit_id
    join core.survey_audit_catalog sac on sac.id = coalesce(sl.survey_catalog_id, sa.survey_catalog_id)
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sac.is_statutory is true
     and coalesce(sa.extension_until, sa.window_to, sa.due_date) is not null
     and coalesce(sl.completed_date, v_report.last_attendance_date, current_date) > coalesce(sa.extension_until, sa.window_to, sa.due_date)
     and not exists (
       select 1
         from survey.certificate_line cl
        where cl.job_id = v_job.id
          and cl.line_status = 'active'
          and cl.action_code in ('I', 'RI', 'EN')
          and (
            (sa.certificate_id is not null and cl.ref_certificate_id = sa.certificate_id)
            or (sa.certificate_type_code is not null and cl.cert_code = sa.certificate_type_code)
          )
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'overdue_statutory_certificate_action_required',
      'count', v_cnt,
      'message', format('%s overdue statutory survey line(s) require a certificate endorsement or re-issue line on the report (SOLAS I/14(i)).', v_cnt)
    ));
  end if;

  -- 7i. Renewal certificate line expiry must match calculated SOLAS I/14(b) expiry unless I/14(g) dispensation is flagged (V14)
  select count(*)::int into v_cnt
    from survey.survey_line sl
    join fleet.survey_audit sa on sa.id = sl.survey_audit_id
    join fleet.survey_cycle sc on sc.id = sa.survey_cycle_id
    join survey.certificate_line cl
      on cl.job_id = v_job.id
     and cl.line_status = 'active'
     and cl.action_code in ('I', 'RI')
     and (
       (sa.certificate_id is not null and cl.ref_certificate_id = sa.certificate_id)
       or (sa.certificate_type_code is not null and cl.cert_code = sa.certificate_type_code)
     )
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and coalesce(sl.dispensation_i_14_g, false) is false
     and sa.obligation_kind in ('renewal', 'audit_renewal')
     and cl.expiry_date is not null
     and cl.expiry_date <> (
       case
         when coalesce(sl.completed_date, v_report.last_attendance_date, current_date) < (sc.cycle_expiry_date - interval '3 months')::date
           then (coalesce(sl.completed_date, v_report.last_attendance_date, current_date) + interval '5 years')::date
         else (sc.cycle_expiry_date + interval '5 years')::date
       end
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'renewal_certificate_expiry_mismatch',
      'count', v_cnt,
      'message', format('%s renewal certificate line(s) have an expiry date that disagrees with the calculated SOLAS I/14(b) expiry.', v_cnt)
    ));
  end if;

  -- 7j. Renewal survey completion must be within 15 months of commencement (IACS UR Z7, V15)
  select count(*)::int into v_cnt
    from survey.survey_line sl
    join fleet.survey_audit sa on sa.id = sl.survey_audit_id
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sa.obligation_kind in ('renewal', 'audit_renewal')
     and sa.commenced_date is not null
     and coalesce(sl.completed_date, v_report.last_attendance_date, current_date) > (sa.commenced_date + interval '15 months')::date;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'renewal_exceeds_15_month_commencement',
      'count', v_cnt,
      'message', format('%s renewal survey line(s) exceed the 15-month maximum completion period from commencement.', v_cnt)
    ));
  end if;

  return v_issues;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_path(
    p_node_id uuid
)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  with recursive seed as (
    select n.id, n.parent_node_id, n.name, n.ship_id
      from fleet.ship_breakdown_node n
     where n.id = p_node_id
       and (
         (private.caller_role() like 'int_%' or private.caller_role() in ('postgres', 'mms_owner', 'worker'))
         or exists (
           select 1
             from fleet.ship_party sp
            where sp.ship_id = n.ship_id
              and sp.org_id = any (private.my_org_ids())
              and sp.valid @> now()
         )
       )
  ),
  ancestors as (
    select id, parent_node_id, name, 0 as step
      from seed
    union all
    select p.id, p.parent_node_id, p.name, a.step + 1
      from fleet.ship_breakdown_node p
      join ancestors a on p.id = a.parent_node_id
     where a.step < 32
  )
  select string_agg(name, ' › ' order by step desc)
    from ancestors;
$$;

CREATE OR REPLACE FUNCTION ship_esp_advisories(
    p_ship_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_advisories jsonb := '[]'::jsonb;
  v_rec record;
begin
  if not (
    (private.caller_role() like 'int_%' or private.caller_role() in ('postgres', 'mms_owner', 'worker'))
    or exists (
      select 1
        from fleet.ship_party sp
       where sp.ship_id = p_ship_id
         and sp.org_id = any (private.my_org_ids())
         and sp.valid @> now()
    )
  ) then
    return '[]'::jsonb;
  end if;

  for v_rec in
    with latest as (
      select distinct on (c.ship_breakdown_node_id)
        c.ship_breakdown_node_id,
        c.assessed_date,
        c.coating_condition,
        c.coating_type,
        c.corrosion_level
      from fleet.ship_breakdown_condition c
      where c.ship_id = p_ship_id
      order by c.ship_breakdown_node_id, c.assessed_date desc, c.created_at desc
    )
    select
      n.id as node_id,
      n.code,
      n.name,
      st.is_ballast,
      st.esp_relevant,
      l.assessed_date,
      l.coating_condition,
      l.coating_type,
      l.corrosion_level
    from fleet.ship_breakdown_node n
    join core.space_type st on st.code = n.space_type
    join latest l on l.ship_breakdown_node_id = n.id
    where n.ship_id = p_ship_id
      and n.status = 'active'
      and st.esp_relevant is true
      and (
        (st.is_ballast is true and (
          l.coating_condition in ('poor', 'not_coated')
          or l.coating_type in ('soft', 'semi_hard', 'none')
        ))
        or l.corrosion_level in ('substantial', 'excessive')
      )
    order by n.code
  loop
    v_advisories := v_advisories || jsonb_build_array(jsonb_build_object(
      'kind', 'esp_annual_examination_candidate',
      'nodeId', v_rec.node_id,
      'code', v_rec.code,
      'name', v_rec.name,
      'assessedDate', v_rec.assessed_date,
      'coatingCondition', v_rec.coating_condition,
      'corrosionLevel', v_rec.corrosion_level,
      'message', format(
        'ESP Advisory: %s (%s) has coating=%s, corrosion=%s (assessed %s) — consider annual internal examination.',
        v_rec.name,
        v_rec.code,
        coalesce(v_rec.coating_condition, 'n/a'),
        coalesce(v_rec.corrosion_level, 'n/a'),
        v_rec.assessed_date
      )
    ));
  end loop;

  return v_advisories;
end;
$$;

CREATE OR REPLACE FUNCTION stamp()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if tg_op = 'INSERT' then
    new.created_at := coalesce(new.created_at, now());
    if private.caller_role() like 'int_%' or private.caller_role() = 'ext_user' then
      new.created_by := coalesce(private.uid(), new.created_by);
    else
      new.created_by := coalesce(new.created_by, private.uid());
    end if;
    new.updated_at := now();
    new.updated_by := coalesce(private.uid(), new.updated_by);
    new.row_version := 1;
  elsif tg_op = 'UPDATE' then
    new.created_at := old.created_at;
    new.created_by := old.created_by;
    new.updated_at := now();
    new.updated_by := coalesce(private.uid(), old.updated_by);
    new.row_version := old.row_version + 1;
  end if;
  return new;
end;
$$;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER TABLE certificate
ADD COLUMN superseded_by_id uuid CONSTRAINT certificate_superseded_by_fk REFERENCES certificate (id) ON DELETE SET NULL;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER TABLE certificate_line
ADD COLUMN posted_report_id uuid CONSTRAINT certificate_line_posted_report_fk REFERENCES job_report (id) ON DELETE RESTRICT;



ALTER TABLE finding_line
ADD COLUMN posted_report_id uuid CONSTRAINT finding_line_posted_report_fk REFERENCES job_report (id) ON DELETE RESTRICT;



ALTER TABLE survey_line
ADD COLUMN posted_report_id uuid CONSTRAINT survey_line_posted_report_fk REFERENCES job_report (id) ON DELETE RESTRICT;

-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

CREATE OR REPLACE FUNCTION sync_plan_theoretical_modules(
    p_plan_id uuid,
    p_actor_id uuid DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_plan_status text;
  v_updated_total int := 0;
  v_pass_updated int := 0;
  v_mod record;
  v_exam_date date;
  v_exam_score numeric;
  v_examined_by uuid;
begin
  if p_plan_id is null then
    return 0;
  end if;

  select status into v_plan_status from qual.training_plan where id = p_plan_id;
  if v_plan_status is distinct from 'active' then
    return 0;
  end if;

  loop
    v_pass_updated := 0;

    for v_mod in
      select e.id as enrollment_id, e.user_id, e.module_code
        from qual.staff_module_enrollment e
        join qual.training_module m on m.code = e.module_code
       where e.plan_id = p_plan_id
         and m.module_type = 'T'
         and e.status in ('enrolled', 'in_progress', 'failed')
         and exists (
           select 1
             from qual.staff_course_enrollment sce
            where sce.plan_id = e.plan_id
              and sce.user_id = e.user_id
              and sce.module_code = e.module_code
         )
         and not exists (
           select 1
             from qual.staff_course_enrollment sce
             left join qual.staff_training_record str on str.id = sce.completed_record_id
            where sce.plan_id = e.plan_id
              and sce.user_id = e.user_id
              and sce.module_code = e.module_code
              and (
                sce.status not in ('completed', 'waived')
                or (
                  sce.status = 'completed'
                  and (
                    str.id is null
                    or str.status <> 'verified'
                    or str.passed is not true
                    or (str.exam_score is not null and str.exam_score < m.min_exam_score)
                  )
                )
              )
         )
         and not exists (
           select 1
             from qual.training_module_dependency d
            where d.module_code = e.module_code
              and d.dependency_kind = 'strict'
              and not exists (
                select 1
                  from qual.staff_module_enrollment pe
                 where pe.user_id = e.user_id
                   and pe.module_code = d.prerequisite_module_code
                   and pe.status in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')
              )
         )
    loop
      select str.completed_on, str.exam_score, str.verified_by
        into v_exam_date, v_exam_score, v_examined_by
        from qual.staff_course_enrollment sce
        left join qual.staff_training_record str on str.id = sce.completed_record_id
       where sce.plan_id = p_plan_id
         and sce.user_id = v_mod.user_id
         and sce.module_code = v_mod.module_code
       order by str.completed_on desc nulls last, sce.completed_at desc nulls last
       limit 1;

      update qual.staff_module_enrollment
         set status = 'examined_passed',
             exam_date = coalesce(v_exam_date, current_date),
             exam_score = v_exam_score,
             exam_method = 'written',
             examined_by = coalesce(v_examined_by, p_actor_id),
             examined_at = now(),
             exam_remarks = 'Passed via verified course examination'
       where id = v_mod.enrollment_id;

      v_pass_updated := v_pass_updated + 1;
      v_updated_total := v_updated_total + 1;
    end loop;

    exit when v_pass_updated = 0;
  end loop;

  perform qual.refresh_training_plan_targets(p_plan_id);
  return v_updated_total;
end;
$$;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION document_version_record_scan(p_version_id uuid, p_status text, p_scanner_engine text, p_threat_name text, p_promoted_path text, p_detail jsonb) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION document_version_record_scan(p_version_id uuid, p_status text, p_scanner_engine text, p_threat_name text, p_promoted_path text, p_detail jsonb) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION document_version_record_scan(p_version_id uuid, p_status text, p_scanner_engine text, p_threat_name text, p_promoted_path text, p_detail jsonb) FROM worker;

DROP FUNCTION IF EXISTS document_version_record_scan(uuid, text, text, text, text, jsonb);

CREATE OR REPLACE VIEW ship_breakdown_public_events WITH (security_invoker=true) AS
 SELECT e.id,
    e.ship_id,
    e.ship_breakdown_id,
    e.ship_breakdown_node_id,
    sbn.code AS node_code,
    sbn.name AS node_name,
    e.event_type,
    e.reason_code,
    r.label AS reason_label,
    e.public_summary,
        CASE
            WHEN private.caller_role() ~~ 'int_%'::text THEN e.internal_note
            ELSE NULL::text
        END AS internal_note,
    e.reference_no,
    e.job_id,
    e.old_values,
    e.new_values,
    private.staff_display_name(e.recorded_by) AS recorded_by_name,
    e.recorded_at
   FROM fleet.ship_breakdown_event e
     LEFT JOIN fleet.ship_breakdown_node sbn ON sbn.id = e.ship_breakdown_node_id
     LEFT JOIN core.breakdown_change_reason r ON r.code::text = e.reason_code::text;

CREATE OR REPLACE FUNCTION finding_comment_close(
    p_finding_id uuid,
    p_closing_job_id uuid,
    p_reason text,
    p_evidence_doc_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_fc fleet.finding_comment;
  v_job survey.job;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_closing_job_id is null then
    raise exception 'closing_job_required' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.deficiency.close');
  perform private.assert_authority('survey.deficiency.close');

  select * into v_fc from fleet.finding_comment where id = p_finding_id for update;
  if not found then
    raise exception 'finding_comment_not_found' using errcode = 'P0002';
  end if;
  if v_fc.ship_id is not null then
    perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_fc.ship_id));
  end if;
  if v_fc.status in ('C', 'X') then
    raise exception 'invalid_state_transition: finding already closed or voided' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_closing_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if not private.can_read_job(p_closing_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if v_fc.ship_id is not null and v_job.ship_id is distinct from v_fc.ship_id then
    raise exception 'finding_comment_ship_mismatch' using errcode = '22023';
  end if;

  if v_job.job_type = 'manual_support' then
    if v_job.job_status not in ('approved', 'completed')
       or v_job.reviewer_user_id is null
       or v_job.reviewer_user_id = v_job.lead_user_id then
      raise exception 'approved_manual_support_job_required' using errcode = '42501';
    end if;
    if not exists (
      select 1
        from core.document d
       where d.entity_type = 'survey_job'
         and d.entity_id = p_closing_job_id
         and d.status = 'active'
         and private.document_latest_version_clean(d.id)
    ) then
      raise exception 'clean_supporting_document_required' using errcode = '22023';
    end if;
  elsif v_job.job_type not in ('survey', 'audit', 'mc_testing', 'newbuilding') then
    raise exception 'invalid_closing_job_type' using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason, v_fc.org_id);

  update fleet.finding_comment
     set status = 'C',
         closed_by = private.uid(),
         closed_at = now(),
         closing_job_id = p_closing_job_id,
         is_active = false,
         updated_by = private.uid()
   where id = p_finding_id;

  perform private.emit_event(
    'fleet.finding.closed', 'success', 'finding_comment', p_finding_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('closing_job_id', p_closing_job_id, 'evidence_doc_id', p_evidence_doc_id)
  );
  return p_finding_id;
end;
$$;

CREATE OR REPLACE FUNCTION finding_comment_postpone(
    p_finding_id uuid,
    p_new_due_date date,
    p_reason text,
    p_risk_mitigation text,
    p_flag_concurrence_doc_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_fc fleet.finding_comment;
  v_is_statutory boolean;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_risk_mitigation is null or btrim(p_risk_mitigation) = '' then
    raise exception 'risk_mitigation_required' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.deficiency.postpone');
  perform private.assert_authority('survey.deficiency.postpone');

  select * into v_fc from fleet.finding_comment where id = p_finding_id for update;
  if not found then
    raise exception 'finding_comment_not_found' using errcode = 'P0002';
  end if;
  if v_fc.ship_id is not null then
    perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_fc.ship_id));
  end if;
  if v_fc.status in ('C', 'X') then
    raise exception 'invalid_state_transition: cannot postpone closed or voided finding' using errcode = '22023';
  end if;

  v_is_statutory := (
    v_fc.finding_type in ('S', 'SD', 'ST', 'MN')
    or v_fc.severity in ('detainable', 'major_non_conformity')
  );
  if v_is_statutory and p_flag_concurrence_doc_id is null then
    raise exception 'flag_concurrence_document_required' using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason, v_fc.org_id);

  update fleet.finding_comment
     set status = 'P',
         postponed_due_date = p_new_due_date,
         flag_concurrence_doc_id = coalesce(p_flag_concurrence_doc_id, flag_concurrence_doc_id),
         updated_by = private.uid()
   where id = p_finding_id;

  perform private.emit_event(
    'fleet.finding.postponed', 'success', 'finding_comment', p_finding_id, null, p_reason,
    jsonb_build_object(
      'previous_due_date', v_fc.due_date,
      'postponed_due_date', p_new_due_date,
      'risk_mitigation', p_risk_mitigation,
      'flag_concurrence_doc_id', p_flag_concurrence_doc_id
    )
  );
  return p_finding_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_checklist_add_ad_hoc_entry(
    p_job_id uuid,
    p_survey_line_id uuid,
    p_item_content text,
    p_reg_reference text DEFAULT NULL,
    p_ship_breakdown_node_id uuid DEFAULT NULL,
    p_is_mandatory boolean DEFAULT true,
    p_section_title text DEFAULT 'Additional / Ad-Hoc Items'
)
RETURNS bigint
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_org_id uuid;
  v_jc_id uuid;
  v_id bigint;
  v_content text := nullif(btrim(coalesce(p_item_content, '')), '');
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  perform private.assert_report_editable(p_job_id);

  if v_content is null then
    raise exception 'ad_hoc_item_content_required' using errcode = '22023';
  end if;

  select org_id into v_org_id from survey.job where id = p_job_id;
  if p_ship_breakdown_node_id is not null and not exists (
    select 1
      from fleet.ship_breakdown_node n
      join survey.job j on j.id = p_job_id
     where n.id = p_ship_breakdown_node_id
       and (j.ship_id is null or n.ship_id = j.ship_id)
  ) then
    raise exception 'breakdown_node_ship_mismatch: breakdown node must belong to the job ship'
      using errcode = '22023';
  end if;
  perform private.set_change_context('Add ad-hoc checklist entry', v_org_id);

  insert into survey.job_checklist (job_id, survey_line_id, generated_by, updated_by)
  values (p_job_id, p_survey_line_id, private.uid(), private.uid())
  on conflict (job_id, survey_line_id) do update
     set updated_at = now(), updated_by = private.uid()
  returning id into v_jc_id;

  insert into survey.checklist_entry (
    job_id, survey_line_id, job_checklist_id, item_id, ship_breakdown_node_id,
    is_ad_hoc, section_code, section_number, section_title,
    item_code, item_content, reg_reference, is_mandatory, sort_order,
    is_applicable, result, recorded_by, updated_by
  ) values (
    p_job_id, p_survey_line_id, v_jc_id, null, p_ship_breakdown_node_id,
    true, 'ADHOC', '99', coalesce(nullif(btrim(p_section_title), ''), 'Additional / Ad-Hoc Items'),
    null, left(v_content, 1000), nullif(btrim(p_reg_reference), ''), coalesce(p_is_mandatory, true), 999,
    true, 'N', private.uid(), private.uid()
  ) returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_checklist_evidence_attach(
    p_entry_id bigint,
    p_document_id uuid,
    p_caption text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ce survey.checklist_entry;
  v_doc core.document;
  v_org_id uuid;
  v_ev_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_ce from survey.checklist_entry where id = p_entry_id;
  if not found then
    raise exception 'checklist_entry_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_checklist_editable(v_ce.job_id);

  select * into v_doc from core.document where id = p_document_id;
  if not found or v_doc.entity_type <> 'survey_job' or v_doc.entity_id <> v_ce.job_id then
    raise exception 'invalid_evidence_document: document must belong to the same survey job'
      using errcode = '22023';
  end if;
  if v_doc.status <> 'active' or not private.document_latest_version_clean(p_document_id) then
    raise exception 'evidence_document_not_clean: evidence document must be active and have passed malware scanning'
      using errcode = '22023';
  end if;

  select org_id into v_org_id from survey.job where id = v_ce.job_id;
  perform private.set_change_context('Attach evidence document to checklist entry', v_org_id);

  insert into survey.checklist_entry_evidence (
    job_id, checklist_entry_id, document_id, caption, uploaded_by
  ) values (
    v_ce.job_id, p_entry_id, p_document_id, nullif(btrim(p_caption), ''), private.uid()
  )
  on conflict (checklist_entry_id, document_id) do update
     set caption = coalesce(excluded.caption, survey.checklist_entry_evidence.caption)
  returning id into v_ev_id;

  return v_ev_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_checklist_post_approval_update(
    p_entry_id bigint,
    p_result text,
    p_remark text DEFAULT NULL,
    p_not_applicable_reason text DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL
)
RETURNS bigint
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ce survey.checklist_entry;
  v_job survey.job;
  v_report_status text;
  v_uid uuid := private.uid();
  v_role text := private.active_role();
  v_is_participant boolean := false;
  v_res core.checklist_result;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_ce from survey.checklist_entry where id = p_entry_id for update;
  if not found then
    raise exception 'checklist_entry_not_found' using errcode = 'P0002';
  end if;

  if v_ce.completion_stage <> 'after_approval' then
    raise exception 'checklist_entry_locked_before_approval: only after_approval items may be updated post-approval'
      using errcode = '42501';
  end if;

  if p_expected_row_version is not null and v_ce.row_version <> p_expected_row_version then
    raise exception 'stale_row_version: checklist entry was modified by another user'
      using errcode = '40001';
  end if;

  select * into v_job from survey.job where id = v_ce.job_id;
  select status into v_report_status
    from survey.job_report
   where job_id = v_ce.job_id
   order by revision_no desc
   limit 1;

  if v_report_status not in ('onboard_approved', 'approved') then
    raise exception 'post_approval_update_requires_approved_report: after-approval items may only be updated while the report is onboard-approved or approved and not yet released'
      using errcode = '22023';
  end if;
  select * into v_res from core.checklist_result where code = p_result;
  if not found then
    raise exception 'invalid_checklist_result' using errcode = '22023';
  end if;

  if v_res.requires_remark is true and v_res.outcome = 'not_applicable'
     and nullif(btrim(coalesce(p_not_applicable_reason, v_ce.not_applicable_reason, '')), '') is null then
    raise exception 'checklist_na_reason_required: N/A justification is required for this result'
      using errcode = '22023';
  end if;
  if v_res.requires_remark is true and v_res.outcome <> 'not_applicable'
     and nullif(btrim(coalesce(p_remark, v_ce.remark, '')), '') is null then
    raise exception 'checklist_remark_required: remark is required for this result'
      using errcode = '22023';
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = v_ce.job_id
       and jp.user_id = v_uid
       and jp.is_monitor is false
  ) into v_is_participant;

  -- F8 + F20 + R-06: Only attending lead or non-monitor participants in scope may attest post-approval checklist items
  if v_uid is null then
    raise exception 'insufficient_privilege: authenticated user required' using errcode = '42501';
  end if;
  if not private.can_read_job(v_ce.job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if v_uid is distinct from v_job.lead_user_id
     and not v_is_participant then
    raise exception 'insufficient_privilege: only attending lead or non-monitor participant may update after-approval checklist items'
      using errcode = '42501';
  end if;

  perform private.set_change_context('Post-approval checklist item update', v_job.org_id);

  update survey.checklist_entry
     set result = p_result,
         result_outcome = v_res.outcome,
         remark = case when p_remark is not null then nullif(btrim(p_remark), '') else remark end,
         not_applicable_reason = case when p_not_applicable_reason is not null then nullif(btrim(p_not_applicable_reason), '') else not_applicable_reason end,
         completed_by = case when v_res.outcome in ('satisfactory', 'not_applicable') then v_uid else null end,
         completed_at = case when v_res.outcome in ('satisfactory', 'not_applicable') then now() else null end,
         recorded_by = v_uid,
         recorded_at = now(),
         updated_at = now(),
         updated_by = v_uid,
         row_version = row_version + 1
   where id = p_entry_id;

  return p_entry_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_participant_set(
    p_job_id uuid,
    p_user_id uuid,
    p_is_trainee boolean DEFAULT false,
    p_is_monitor boolean DEFAULT false,
    p_reason text DEFAULT 'Participant updated'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_role text := private.active_role();
  v_id uuid;
begin
  if v_role not in ('int_coordinator', 'int_manager', 'int_compliance', 'int_surveyor', 'int_auditor') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.job_status in ('approved', 'completed', 'cancelled', 'rejected') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  if v_role in ('int_surveyor', 'int_auditor') then
    if v_job.lead_user_id is null or v_job.lead_user_id <> private.uid() then
      raise exception 'insufficient_authority' using errcode = '42501';
    end if;
  elsif v_role <> 'int_compliance' then
    if not (
      v_job.office_unit_id = any (private.my_handling_offices())
      or (v_job.handling_unit_id is not null and v_job.handling_unit_id = any (private.my_handling_offices()))
    ) then
      perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
    end if;
  end if;

  if not exists (select 1 from iam.app_user where id = p_user_id and kind = 'internal' and status = 'active') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  if p_user_id = v_job.reviewer_user_id then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;

  if coalesce(p_is_monitor, false) and p_user_id = v_job.lead_user_id then
    raise exception 'lead_cannot_monitor_self' using errcode = '42501';
  end if;

  perform private.set_change_context(trim(p_reason), v_job.org_id);

  insert into survey.job_participant (job_id, user_id, is_trainee, is_monitor)
  values (p_job_id, p_user_id, coalesce(p_is_trainee, false), coalesce(p_is_monitor, false))
  on conflict (job_id, user_id) do update
    set is_trainee = excluded.is_trainee,
        is_monitor = excluded.is_monitor
  returning id into v_id;

  perform private.emit_event(
    'survey.job.participant_set', 'success', 'survey_job', p_job_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id),
    trim(p_reason),
    jsonb_build_object(
      'participant_id', v_id,
      'user_id', p_user_id,
      'is_trainee', coalesce(p_is_trainee, false),
      'is_monitor', coalesce(p_is_monitor, false)
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_reassign_lead(
    p_job_id uuid,
    p_expected_row_version integer,
    p_new_lead_user_id uuid,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_lead_grade int;
  v_reviewer_grade int;
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status in ('approved', 'completed', 'cancelled', 'rejected') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.job.assign');
  perform private.assert_authority('survey.job.assign');
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_job.reviewer_user_id is not null and p_new_lead_user_id = v_job.reviewer_user_id then
    raise exception 'lead_cannot_be_reviewer' using errcode = '42501';
  end if;

  v_lead_grade := private.user_active_grade(p_new_lead_user_id);
  v_reviewer_grade := case when v_job.reviewer_user_id is not null then private.user_active_grade(v_job.reviewer_user_id) else null end;
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
  end if;
  perform private.assert_job_assignee_eligible(v_job.job_type, p_new_lead_user_id, 'lead', v_lead_grade);
  if v_job.reviewer_user_id is not null then
    perform private.assert_job_assignee_eligible(v_job.job_type, v_job.reviewer_user_id, 'reviewer', v_lead_grade);
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);
  delete from survey.job_participant where job_id = p_job_id and user_id = p_new_lead_user_id;

  update survey.job
     set lead_user_id = p_new_lead_user_id,
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.job.lead_reassigned', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('previous_lead_user_id', v_job.lead_user_id, 'new_lead_user_id', p_new_lead_user_id)
  );
  return p_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_reassign_reviewer(
    p_job_id uuid,
    p_expected_row_version integer,
    p_new_reviewer_user_id uuid,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_lead_grade int;
  v_reviewer_grade int;
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status in ('approved', 'completed', 'cancelled', 'rejected') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.job.assign');
  perform private.assert_authority('survey.job.assign');
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_job.lead_user_id is not null and p_new_reviewer_user_id = v_job.lead_user_id then
    raise exception 'lead_cannot_be_reviewer' using errcode = '42501';
  end if;

  v_lead_grade := case when v_job.lead_user_id is not null then private.user_active_grade(v_job.lead_user_id) else null end;
  v_reviewer_grade := private.user_active_grade(p_new_reviewer_user_id);
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
  end if;
  perform private.assert_job_assignee_eligible(v_job.job_type, p_new_reviewer_user_id, 'reviewer', v_lead_grade);

  perform private.set_change_context(p_reason, v_job.org_id);

  update survey.job
     set reviewer_user_id = p_new_reviewer_user_id,
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.job.reviewer_reassigned', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('previous_reviewer_user_id', v_job.reviewer_user_id, 'new_reviewer_user_id', p_new_reviewer_user_id)
  );
  return p_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_approve_and_release(
    p_job_report_id uuid,
    p_expected_row_version integer,
    p_reason text,
    p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION job_report_certificate_line_remove(
    p_certificate_line_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job_id uuid;
  v_org_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  select job_id into v_job_id from survey.certificate_line where id = p_certificate_line_id;
  if v_job_id is null then
    raise exception 'certificate_line_not_found' using errcode = 'P0002';
  end if;
  if exists (
    select 1 from survey.certificate_line cl
     where cl.id = p_certificate_line_id
       and cl.posted_report_id is not null
  ) then
    raise exception 'certificate_line_already_posted: released certificate lines cannot be removed'
      using errcode = '22023';
  end if;
  if exists (
    select 1 from survey.certificate_line cl
     where cl.id = p_certificate_line_id
       and cl.onboard_locked_at is not null
  ) then
    raise exception 'certificate_locked_after_onboard_approval: onboard-approved certificates cannot be deleted'
      using errcode = '22023';
  end if;
  perform private.assert_report_reporting_editable(v_job_id);
  select org_id into v_org_id from survey.job where id = v_job_id;
  perform private.set_change_context('Remove draft report certificate line', v_org_id);
  delete from survey.certificate_line where id = p_certificate_line_id;
  return p_certificate_line_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_certificate_line_upsert(
    p_job_id uuid,
    p_certificate_line_id uuid DEFAULT NULL,
    p_ref_certificate_id uuid DEFAULT NULL,
    p_action_code text DEFAULT 'I',
    p_cert_code text DEFAULT NULL,
    p_validity_type text DEFAULT 'F',
    p_category text DEFAULT 'IC',
    p_internal_category text DEFAULT 'CL',
    p_description text DEFAULT NULL,
    p_expiry_date date DEFAULT NULL,
    p_extended_date date DEFAULT NULL,
    p_issued_onboard_at timestamptz DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_org_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  if p_certificate_line_id is null then
    -- Allow drafting new post-onboard certificates (e.g., Full-Term replacement) during onboard_approved
    perform private.assert_report_reporting_editable(p_job_id);
  else
    if exists (
      select 1 from survey.certificate_line cl
       where cl.id = p_certificate_line_id
         and cl.job_id = p_job_id
         and cl.onboard_locked_at is not null
    ) then
      raise exception 'certificate_locked_after_onboard_approval: onboard-approved certificates cannot be altered; use controlled withdraw and replace'
        using errcode = '22023';
    end if;
    perform private.assert_report_reporting_editable(p_job_id);
  end if;
  if p_certificate_line_id is not null and exists (
    select 1 from survey.certificate_line cl
     where cl.id = p_certificate_line_id
       and cl.job_id = p_job_id
       and cl.posted_report_id is not null
  ) then
    raise exception 'certificate_line_already_posted: released certificate lines are immutable'
      using errcode = '22023';
  end if;
  if p_ref_certificate_id is not null and not exists (
    select 1
      from fleet.certificate c
      join survey.job j on j.id = p_job_id
     where c.id = p_ref_certificate_id
       and (j.ship_id is null or c.ship_id = j.ship_id)
  ) then
    raise exception 'certificate_ship_mismatch: referenced certificate must belong to the job ship'
      using errcode = '22023';
  end if;
  if coalesce(p_action_code, 'I') in ('W', 'EX', 'EN', 'S') and p_ref_certificate_id is null and p_certificate_line_id is null then
    raise exception 'ref_certificate_id_required: action % requires ref_certificate_id', p_action_code
      using errcode = '22023';
  end if;
  select org_id into v_org_id from survey.job where id = p_job_id;
  perform private.set_change_context('Update report certificate line', v_org_id);

  if p_certificate_line_id is null then
    if p_cert_code is null then
      raise exception 'cert_code_required' using errcode = '22023';
    end if;
    insert into survey.certificate_line (
      job_id, ref_certificate_id, action_code, cert_code, validity_type,
      category, internal_category, issued_by_user_id, issued_onboard_at,
      description, expiry_date, extended_date, created_by, updated_by
    ) values (
      p_job_id, p_ref_certificate_id, coalesce(p_action_code, 'I'), p_cert_code,
      coalesce(p_validity_type, 'F'), coalesce(p_category, 'IC'), coalesce(p_internal_category, 'CL'),
      private.uid(), p_issued_onboard_at, left(p_description, 120),
      p_expiry_date, p_extended_date, private.uid(), private.uid()
    ) returning id into v_id;
  else
    update survey.certificate_line
       set ref_certificate_id = coalesce(p_ref_certificate_id, ref_certificate_id),
           action_code = coalesce(p_action_code, action_code),
           cert_code = coalesce(p_cert_code, cert_code),
           validity_type = coalesce(p_validity_type, validity_type),
           category = coalesce(p_category, category),
           internal_category = coalesce(p_internal_category, internal_category),
           issued_onboard_at = p_issued_onboard_at,
           description = left(p_description, 120),
           expiry_date = p_expiry_date,
           extended_date = p_extended_date,
           updated_by = private.uid()
     where id = p_certificate_line_id
       and job_id = p_job_id
     returning id into v_id;
    if v_id is null then
      raise exception 'certificate_line_not_found' using errcode = 'P0002';
    end if;
  end if;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_countersign(
    p_job_report_id uuid,
    p_expected_row_version integer,
    p_decision text,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION job_report_finding_line_remove(
    p_finding_line_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job_id uuid;
  v_org_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  select job_id into v_job_id from survey.finding_line where id = p_finding_line_id;
  if v_job_id is null then
    raise exception 'finding_line_not_found' using errcode = 'P0002';
  end if;
  if exists (
    select 1 from survey.finding_line fl
     where fl.id = p_finding_line_id
       and fl.posted_report_id is not null
  ) then
    raise exception 'finding_line_already_posted: released finding lines cannot be removed'
      using errcode = '22023';
  end if;
  if exists (
    select 1 from survey.finding_line fl
     where fl.id = p_finding_line_id
       and fl.onboard_locked_at is not null
  ) then
    raise exception 'finding_locked_after_onboard_approval: onboard-approved findings cannot be deleted'
      using errcode = '22023';
  end if;
  if exists (
    select 1 from survey.finding_line fl
     where fl.id = p_finding_line_id
       and fl.is_private is true
  ) then
    perform private.assert_report_reporting_editable(v_job_id);
  else
    perform private.assert_report_editable(v_job_id);
  end if;
  select org_id into v_org_id from survey.job where id = v_job_id;
  perform private.set_change_context('Remove draft report finding line', v_org_id);
  delete from survey.finding_line where id = p_finding_line_id;
  return p_finding_line_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_finding_line_upsert(
    p_job_id uuid,
    p_finding_line_id uuid DEFAULT NULL,
    p_finding_comment_id uuid DEFAULT NULL,
    p_finding_type text DEFAULT 'C',
    p_is_private boolean DEFAULT false,
    p_due_date date DEFAULT NULL,
    p_status text DEFAULT 'A',
    p_postponed_due_date date DEFAULT NULL,
    p_subject text DEFAULT NULL,
    p_body text DEFAULT NULL,
    p_regulatory_reference text DEFAULT NULL,
    p_severity text DEFAULT NULL,
    p_ship_breakdown_node_id uuid DEFAULT NULL,
    p_issued_onboard_at timestamptz DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_org_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  if p_finding_line_id is null then
    if coalesce(p_is_private, false) is true then
      perform private.assert_report_reporting_editable(p_job_id);
    else
      perform private.assert_report_editable(p_job_id);
    end if;
  else
    if exists (
      select 1 from survey.finding_line fl
       where fl.id = p_finding_line_id
         and fl.job_id = p_job_id
         and (fl.onboard_locked_at is not null or fl.is_private is false)
    ) then
      if exists (
        select 1 from survey.finding_line fl
         where fl.id = p_finding_line_id
           and fl.job_id = p_job_id
           and fl.onboard_locked_at is not null
      ) then
        raise exception 'finding_locked_after_onboard_approval: onboard-approved public findings cannot be modified'
          using errcode = '22023';
      end if;
      perform private.assert_report_editable(p_job_id);
    else
      perform private.assert_report_reporting_editable(p_job_id);
    end if;
  end if;
  if p_finding_line_id is not null and exists (
    select 1 from survey.finding_line fl
     where fl.id = p_finding_line_id
       and fl.job_id = p_job_id
       and fl.posted_report_id is not null
  ) then
    raise exception 'finding_line_already_posted: released finding lines are immutable'
      using errcode = '22023';
  end if;
  if p_finding_comment_id is not null and not exists (
    select 1
      from fleet.finding_comment fc
      join survey.job j on j.id = p_job_id
     where fc.id = p_finding_comment_id
       and (j.ship_id is null or fc.ship_id = j.ship_id)
  ) then
    raise exception 'finding_comment_ship_mismatch: finding comment must belong to the job ship'
      using errcode = '22023';
  end if;
  if p_ship_breakdown_node_id is not null and not exists (
    select 1
      from fleet.ship_breakdown_node n
      join survey.job j on j.id = p_job_id
     where n.id = p_ship_breakdown_node_id
       and (j.ship_id is null or n.ship_id = j.ship_id)
  ) then
    raise exception 'breakdown_node_ship_mismatch: breakdown node must belong to the job ship'
      using errcode = '22023';
  end if;
  select org_id into v_org_id from survey.job where id = p_job_id;
  perform private.set_change_context('Update report finding line', v_org_id);

  if p_finding_line_id is null then
    insert into survey.finding_line (
      job_id, finding_comment_id, finding_type, is_private, due_date, status,
      postponed_due_date, subject, body, regulatory_reference, severity,
      raised_by, ship_breakdown_node_id, issued_onboard_at, created_by, updated_by
    ) values (
      p_job_id, p_finding_comment_id, coalesce(p_finding_type, 'C'), coalesce(p_is_private, false),
      p_due_date, coalesce(p_status, 'A'), p_postponed_due_date,
      left(p_subject, 500), p_body, p_regulatory_reference, p_severity,
      private.uid(), p_ship_breakdown_node_id, p_issued_onboard_at, private.uid(), private.uid()
    ) returning id into v_id;
  else
    update survey.finding_line
       set finding_comment_id = coalesce(p_finding_comment_id, finding_comment_id),
           finding_type = coalesce(p_finding_type, finding_type),
           is_private = coalesce(p_is_private, is_private),
           due_date = p_due_date,
           status = coalesce(p_status, status),
           postponed_due_date = p_postponed_due_date,
           subject = coalesce(left(p_subject, 500), subject),
           body = coalesce(p_body, body),
           regulatory_reference = p_regulatory_reference,
           severity = p_severity,
           ship_breakdown_node_id = p_ship_breakdown_node_id,
           issued_onboard_at = p_issued_onboard_at,
           updated_by = private.uid()
     where id = p_finding_line_id
       and job_id = p_job_id
     returning id into v_id;
    if v_id is null then
      raise exception 'finding_line_not_found' using errcode = 'P0002';
    end if;
  end if;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_release(
    p_job_report_id uuid,
    p_expected_row_version integer,
    p_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION job_report_survey_line_remove(
    p_survey_line_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job_id uuid;
  v_job survey.job;
begin
  if private.active_role() = 'int_coordinator' then
    perform private.assert_not_break_glass('survey.job.assign');
    perform private.assert_authority('survey.job.assign');
  else
    perform private.assert_not_break_glass('survey.report.prepare');
    perform private.assert_authority('survey.report.prepare');
  end if;

  select job_id into v_job_id from survey.survey_line where id = p_survey_line_id;
  if v_job_id is null then
    raise exception 'survey_line_not_found' using errcode = 'P0002';
  end if;
  if exists (
    select 1 from survey.survey_line sl
     where sl.id = p_survey_line_id
       and sl.posted_report_id is not null
  ) then
    raise exception 'survey_line_already_posted: released survey lines cannot be removed'
      using errcode = '22023';
  end if;
  perform private.assert_job_scope_editable(v_job_id);

  -- ADR-0040 + F28: Allow removing a draft survey_line if its local checklist entries are untouched
  -- (ignoring unmodified carried-forward entries), but block once local results/remarks/particulars/findings/evidence exist.
  if exists (
    select 1
      from survey.checklist_entry ce
     where ce.survey_line_id = p_survey_line_id
       and ce.carried_from_job_id is null
       and (
         (ce.is_applicable is true and ce.result is distinct from 'N')
         or nullif(btrim(coalesce(ce.remark, '')), '') is not null
         or nullif(btrim(coalesce(ce.not_applicable_reason, '')), '') is not null
         or ce.finding_line_id is not null
         or ce.is_ad_hoc is true
         or exists (
           select 1 from survey.checklist_entry_particular cep
            where cep.checklist_entry_id = ce.id
              and nullif(btrim(coalesce(cep.attr_result, '')), '') is not null
         )
         or exists (
           select 1 from survey.checklist_entry_evidence ev
            where ev.checklist_entry_id = ce.id
         )
       )
  ) then
    raise exception 'survey_line_has_recorded_checklist_data: cannot remove survey line with recorded checklist results or evidence'
      using errcode = '23503';
  end if;

  select * into v_job from survey.job where id = v_job_id;
  perform private.set_change_context('Remove job survey scope line', v_job.org_id);
  -- F29: Explicit guarded cleanup before deleting survey_line (supports ON DELETE RESTRICT FKs)
  delete from survey.checklist_entry_evidence ev
   using survey.checklist_entry ce
   where ev.checklist_entry_id = ce.id
     and ce.survey_line_id = p_survey_line_id;
  delete from survey.checklist_entry where survey_line_id = p_survey_line_id;
  delete from survey.job_checklist where survey_line_id = p_survey_line_id;
  delete from survey.survey_line where id = p_survey_line_id;
  return p_survey_line_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_survey_line_upsert(
    p_job_id uuid,
    p_survey_line_id uuid DEFAULT NULL,
    p_survey_audit_id uuid DEFAULT NULL,
    p_survey_catalog_id integer DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_execution_status text DEFAULT NULL,
    p_postponement_date date DEFAULT NULL,
    p_credit_periodical boolean DEFAULT true,
    p_is_advance_survey boolean DEFAULT NULL,
    p_amended_anniversary_date date DEFAULT NULL,
    p_advance_reason text DEFAULT NULL,
    p_completed_date date DEFAULT NULL,
    p_advance_mode text DEFAULT NULL,
    p_dispensation_i_14_g boolean DEFAULT false
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_job survey.job;
  v_sa fleet.survey_audit;
  v_cat core.survey_audit_catalog;
  v_cycle_id uuid;
  v_obligation_kind text;
  v_anniv_idx smallint;
  v_win record;
  v_survey_audit_id uuid := p_survey_audit_id;
  v_catalog_id integer := p_survey_catalog_id;
  v_desc text := nullif(btrim(p_description), '');
  v_due_date date := null;
  v_postponed date := p_postponement_date;
  v_window_from date := null;
  v_window_to date := null;
  v_is_advance boolean := p_is_advance_survey;
  v_adv_reason text := nullif(btrim(p_advance_reason), '');
  v_adv_mode text := nullif(btrim(p_advance_mode), '');
begin
  if private.active_role() = 'int_coordinator' then
    perform private.assert_not_break_glass('survey.job.assign');
    perform private.assert_authority('survey.job.assign');
  else
    perform private.assert_not_break_glass('survey.report.prepare');
    perform private.assert_authority('survey.report.prepare');
  end if;

  if v_adv_mode is not null and v_adv_mode not in ('keep_expiry_add_surveys', 'amend_expiry') then
    raise exception 'invalid_advance_mode' using errcode = '22023';
  end if;

  perform private.assert_job_scope_editable(p_job_id);
  select * into v_job from survey.job where id = p_job_id;
  perform private.set_change_context('Update job survey scope line', v_job.org_id);

  -- Auto-link or instantiate fleet.survey_audit when a periodical catalog item is added without survey_audit_id
  if v_survey_audit_id is null and v_catalog_id is not null and v_job.ship_id is not null then
    select * into v_cat from core.survey_audit_catalog where id = v_catalog_id;
    if found and v_cat.is_periodical is true then
      select * into v_sa
        from fleet.survey_audit
       where ship_id = v_job.ship_id
         and survey_catalog_id = v_catalog_id
         and is_active is true
       order by due_date asc nulls last, created_at desc
       limit 1;

      if found then
        v_survey_audit_id := v_sa.id;
      else
        v_obligation_kind := coalesce(
          v_cat.obligation_kind,
          private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind)
        );
        v_anniv_idx := case
          when v_obligation_kind = 'annual' then 1::smallint
          when v_obligation_kind in ('intermediate', 'periodical', 'audit_intermediate') then 3::smallint
          when v_obligation_kind in ('renewal', 'audit_renewal') then 5::smallint
          else null
        end;
        v_cycle_id := private.ensure_ship_survey_cycle(
          v_job.ship_id, null, v_cat.id, null, current_date
        );
        select w.due_date, w.window_from, w.window_to
          into v_win
          from private.survey_window(v_cycle_id, v_obligation_kind, v_anniv_idx, current_date, v_cat.id) w;

        insert into fleet.survey_audit (
          ship_id, org_id, certificate_type_code, survey_catalog_id,
          survey_cycle_id, obligation_kind, cycle_anniversary_index,
          description, last_held_date, place_held,
          due_date, window_from, window_to,
          schedule_status, is_ordered, is_active,
          created_by, updated_by
        ) values (
          v_job.ship_id, v_job.org_id, v_cat.certificate_type_code, v_cat.id,
          v_cycle_id, v_obligation_kind, v_anniv_idx,
          left(coalesce(v_desc, v_cat.name), 120),
          current_date,
          left(coalesce(nullif(btrim(v_job.location), ''), 'TBD'), 50),
          v_win.due_date, v_win.window_from, v_win.window_to,
          'B', true, true,
          private.uid(), private.uid()
        ) returning * into v_sa;
        v_survey_audit_id := v_sa.id;
      end if;
    end if;
  end if;

  if v_survey_audit_id is not null then
    select * into v_sa from fleet.survey_audit where id = v_survey_audit_id;
    if not found then
      raise exception 'survey_audit_not_found' using errcode = 'P0002';
    end if;
    if v_job.ship_id is not null and v_sa.ship_id is not null and v_sa.ship_id <> v_job.ship_id then
      raise exception 'survey_audit_ship_mismatch' using errcode = '22023';
    end if;
    if p_survey_line_id is null and exists (
      select 1 from survey.survey_line
       where job_id = p_job_id
         and survey_audit_id = v_survey_audit_id
    ) then
      raise exception 'duplicate_periodical_survey_line' using errcode = '23505';
    end if;

    v_catalog_id := coalesce(v_catalog_id, v_sa.survey_catalog_id);
    v_desc := coalesce(v_desc, v_sa.description);
    -- Always derive due_date / window_from / window_to from the register schedule (never user-typed)
    v_due_date := v_sa.due_date;
    v_postponed := coalesce(v_postponed, v_sa.extension_until, v_sa.postponement_date);
    v_window_from := v_sa.window_from;
    v_window_to := v_sa.window_to;
  elsif v_catalog_id is not null and v_desc is null then
    select * into v_cat from core.survey_audit_catalog where id = v_catalog_id;
    v_desc := v_cat.name;
  end if;

  -- Auto-flag advance periodical survey when added ahead of window_from (IMO HSSC / SOLAS I/14(h))
  v_is_advance := coalesce(
    v_is_advance,
    (v_survey_audit_id is not null and v_window_from is not null and current_date < v_window_from)
  );

  if p_survey_line_id is null then
    insert into survey.survey_line (
      job_id, survey_audit_id, survey_catalog_id, description, execution_status,
      due_date, postponement_date, window_from, window_to, completed_date, credit_periodical,
      is_advance_survey, advance_mode, amended_anniversary_date, advance_reason, dispensation_i_14_g,
      created_by, updated_by
    ) values (
      p_job_id, v_survey_audit_id, v_catalog_id, left(v_desc, 120),
      coalesce(p_execution_status, 'scheduled')::core.survey_execution_status_enum,
      v_due_date, v_postponed, v_window_from, v_window_to, p_completed_date,
      coalesce(p_credit_periodical, v_survey_audit_id is not null),
      coalesce(v_is_advance, false),
      v_adv_mode,
      p_amended_anniversary_date,
      left(v_adv_reason, 255),
      coalesce(p_dispensation_i_14_g, false),
      private.uid(), private.uid()
    ) returning id into v_id;
  else
    if exists (
      select 1 from survey.survey_line sl
       where sl.id = p_survey_line_id
         and sl.job_id = p_job_id
         and sl.posted_report_id is not null
    ) then
      raise exception 'survey_line_already_posted: released survey lines are immutable'
        using errcode = '22023';
    end if;
    update survey.survey_line
       set survey_audit_id = coalesce(v_survey_audit_id, survey_audit_id),
           survey_catalog_id = coalesce(v_catalog_id, survey_catalog_id),
           description = coalesce(left(v_desc, 120), description),
           execution_status = coalesce(p_execution_status::core.survey_execution_status_enum, execution_status),
           due_date = coalesce(v_due_date, due_date),
           postponement_date = v_postponed,
           window_from = coalesce(v_window_from, window_from),
           window_to = coalesce(v_window_to, window_to),
           completed_date = coalesce(p_completed_date, completed_date),
           credit_periodical = coalesce(p_credit_periodical, credit_periodical),
           is_advance_survey = coalesce(p_is_advance_survey, is_advance_survey),
           advance_mode = coalesce(v_adv_mode, advance_mode),
           amended_anniversary_date = coalesce(p_amended_anniversary_date, amended_anniversary_date),
           advance_reason = coalesce(left(v_adv_reason, 255), advance_reason),
           dispensation_i_14_g = coalesce(p_dispensation_i_14_g, dispensation_i_14_g),
           updated_by = private.uid()
     where id = p_survey_line_id
       and job_id = p_job_id
     returning id into v_id;
    if v_id is null then
      raise exception 'survey_line_not_found' using errcode = 'P0002';
    end if;
  end if;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_review_submit(
    p_job_id uuid,
    p_expected_row_version integer,
    p_decision text,
    p_reason text,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_round_no int;
  v_changed int;
  v_lead_grade int;
  v_reviewer_grade int;
  v_action_kind text;
  v_target_id uuid;
  v_new_status text;
  v_old_ship_status text;
  v_created_finding_id uuid;
begin
  if p_decision not in ('approve', 'request_revision') then
    raise exception 'invalid_review_decision' using errcode = '22023';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_decision = 'request_revision' and (p_notes is null or btrim(p_notes) = '') then
    raise exception 'review_notes_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status <> 'pending_review' then
    raise exception 'invalid_state_transition: job must be in pending_review' using errcode = '22023';
  end if;

  -- Four-eyes & co-participant SoD checks
  if v_job.reviewer_user_id is null or private.uid() <> v_job.reviewer_user_id then
    raise exception 'only_designated_reviewer_can_review' using errcode = '42501';
  end if;
  if v_job.lead_user_id = private.uid() then
    raise exception 'lead_cannot_review_own_job' using errcode = '42501';
  end if;
  if exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = private.uid()
  ) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;

  if v_job.job_type = 'manual_support' then
    perform private.assert_not_break_glass('manual_support.approve');
    if private.active_role() = 'int_sysadmin' then
      raise exception 'insufficient_privilege: sysadmin cannot approve manual_support' using errcode = '42501';
    end if;
    perform private.assert_authority('manual_support.approve');
  elsif v_job.job_type = 'pac' then
    perform private.assert_not_break_glass('pac.job.review');
    perform private.assert_authority('pac.job.review');
  else
    perform private.assert_not_break_glass('survey.job.review');
    perform private.assert_authority('survey.job.review');
  end if;

  -- Re-verify reviewer grade and active qualification at sign-off (ADR-0029 §3.4)
  v_lead_grade := private.user_active_grade(v_job.lead_user_id);
  v_reviewer_grade := private.user_active_grade(private.uid());
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
  end if;
  perform private.assert_job_assignee_eligible(v_job.job_type, private.uid(), 'reviewer', v_lead_grade);

  perform private.set_change_context(p_reason, v_job.org_id);

  select coalesce(max(round_no), 0) + 1 into v_round_no
    from survey.job_review
   where job_id = p_job_id;

  insert into survey.job_review (
    job_id, round_no, reviewer_user_id, decision, reason, notes, created_by
  ) values (
    p_job_id, v_round_no, private.uid(), p_decision, p_reason, p_notes, private.uid()
  );

  if p_decision = 'request_revision' then
    update survey.job
       set job_status = 'executing',
           review_status = 'revision_requested',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = p_job_id
       and row_version = p_expected_row_version;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;

    perform private.emit_event(
      'survey.job.revision_requested', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('round_no', v_round_no, 'notes', p_notes)
    );
    return p_job_id;
  end if;

  -- Decision = 'approve'
  if v_job.job_type = 'manual_support' then
    if not exists (
      select 1
        from core.document d
       where d.entity_type = 'survey_job'
         and d.entity_id = p_job_id
         and d.status = 'active'
         and private.document_latest_version_clean(d.id)
    ) then
      raise exception 'clean_supporting_document_required' using errcode = '22023';
    end if;

    v_action_kind := coalesce(v_job.staged_payload ->> 'action_kind', '');
    if v_action_kind = 'ship_status_change' then
      v_target_id := coalesce((v_job.staged_payload ->> 'ship_id')::uuid, v_job.ship_id);
      v_new_status := v_job.staged_payload ->> 'new_status';
      if v_target_id is null or v_new_status is null then
        raise exception 'invalid_staged_payload: ship_id and new_status required' using errcode = '22023';
      end if;
      if v_job.ship_id is not null and v_target_id <> v_job.ship_id then
        raise exception 'staged_payload_ship_mismatch' using errcode = '22023';
      end if;
      select status into v_old_ship_status from fleet.ship where id = v_target_id for update;
      if not found then
        raise exception 'ship_not_found' using errcode = 'P0002';
      end if;
      perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_target_id));
      update fleet.ship
         set status = v_new_status,
             updated_by = private.uid()
       where id = v_target_id;
      perform private.emit_event(
        'fleet.ship.status_changed', 'success', 'ship', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('previous_status', v_old_ship_status, 'new_status', v_new_status, 'manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_issue' then
      v_target_id := coalesce((v_job.staged_payload ->> 'ship_id')::uuid, v_job.ship_id);
      if v_job.ship_id is not null and v_target_id is not null and v_target_id <> v_job.ship_id then
        raise exception 'staged_payload_ship_mismatch' using errcode = '22023';
      end if;
      if v_target_id is not null then
        perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_target_id));
      end if;
      insert into fleet.finding_comment (
        ship_id, org_id, finding_type, is_private, date_issued, place_issued,
        due_date, status, subject, body, regulatory_reference, severity,
        raised_by, created_by
      ) values (
        coalesce((v_job.staged_payload ->> 'ship_id')::uuid, v_job.ship_id),
        coalesce((v_job.staged_payload ->> 'org_id')::uuid, v_job.org_id),
        coalesce(v_job.staged_payload ->> 'finding_type', 'CO'),
        coalesce((v_job.staged_payload ->> 'is_private')::boolean, false),
        coalesce((v_job.staged_payload ->> 'date_issued')::date, current_date),
        v_job.staged_payload ->> 'place_issued',
        (v_job.staged_payload ->> 'due_date')::date,
        coalesce(v_job.staged_payload ->> 'status', 'A'),
        coalesce(v_job.staged_payload ->> 'subject', 'Manual-support finding'),
        coalesce(v_job.staged_payload ->> 'body', p_reason),
        v_job.staged_payload ->> 'regulatory_reference',
        v_job.staged_payload ->> 'severity',
        v_job.lead_user_id,
        private.uid()
      ) returning id into v_created_finding_id;
      perform private.emit_event(
        'fleet.finding.created', 'success', 'finding_comment', v_created_finding_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_update' then
      v_target_id := (v_job.staged_payload ->> 'finding_id')::uuid;
      if v_target_id is null then
        raise exception 'invalid_staged_payload: finding_id required' using errcode = '22023';
      end if;
      if not exists (
        select 1 from fleet.finding_comment fc
         where fc.id = v_target_id
           and (v_job.ship_id is null or fc.ship_id = v_job.ship_id)
      ) then
        raise exception 'finding_comment_ship_mismatch' using errcode = '22023';
      end if;
      if exists (select 1 from fleet.finding_comment fc where fc.id = v_target_id and fc.ship_id is not null) then
        perform private.assert_ship_in_scope((
          select s.responsible_office_unit_id
            from fleet.finding_comment fc
            join fleet.ship s on s.id = fc.ship_id
           where fc.id = v_target_id
        ));
      end if;
      update fleet.finding_comment
         set subject = coalesce(v_job.staged_payload ->> 'subject', subject),
             body = coalesce(v_job.staged_payload ->> 'body', body),
             due_date = coalesce((v_job.staged_payload ->> 'due_date')::date, due_date),
             postponed_due_date = coalesce((v_job.staged_payload ->> 'postponed_due_date')::date, postponed_due_date),
             status = coalesce(v_job.staged_payload ->> 'status', status),
             regulatory_reference = coalesce(v_job.staged_payload ->> 'regulatory_reference', regulatory_reference),
             severity = coalesce(v_job.staged_payload ->> 'severity', severity),
             updated_by = private.uid()
       where id = v_target_id;
      if not found then
        raise exception 'finding_comment_not_found' using errcode = 'P0002';
      end if;
      perform private.emit_event(
        'fleet.finding.updated', 'success', 'finding_comment', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_close' then
      v_target_id := (v_job.staged_payload ->> 'finding_id')::uuid;
      if v_target_id is null then
        raise exception 'invalid_staged_payload: finding_id required' using errcode = '22023';
      end if;
      if not exists (
        select 1 from fleet.finding_comment fc
         where fc.id = v_target_id
           and (v_job.ship_id is null or fc.ship_id = v_job.ship_id)
      ) then
        raise exception 'finding_comment_ship_mismatch' using errcode = '22023';
      end if;
      if exists (select 1 from fleet.finding_comment fc where fc.id = v_target_id and fc.ship_id is not null) then
        perform private.assert_ship_in_scope((
          select s.responsible_office_unit_id
            from fleet.finding_comment fc
            join fleet.ship s on s.id = fc.ship_id
           where fc.id = v_target_id
        ));
      end if;
      update fleet.finding_comment
         set status = 'C',
             closed_by = private.uid(),
             closed_at = now(),
             closing_job_id = p_job_id,
             is_active = false,
             updated_by = private.uid()
       where id = v_target_id;
      if not found then
        raise exception 'finding_comment_not_found' using errcode = 'P0002';
      end if;
      perform private.emit_event(
        'fleet.finding.closed', 'success', 'finding_comment', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_delete' then
      v_target_id := (v_job.staged_payload ->> 'finding_id')::uuid;
      update fleet.finding_comment
         set status = 'X',
             closed_by = private.uid(),
             closed_at = now(),
             closing_job_id = p_job_id,
             is_active = false,
             updated_by = private.uid()
       where id = v_target_id;
      if not found then
        raise exception 'finding_comment_not_found' using errcode = 'P0002';
      end if;
      perform private.emit_event(
        'fleet.finding.deleted', 'success', 'finding_comment', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    else
      raise exception 'invalid_manual_support_action_kind' using errcode = '22023';
    end if;

    update survey.job
       set job_status = 'completed',
           review_status = 'approved',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = p_job_id
       and row_version = p_expected_row_version;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;

    perform private.emit_event(
      'survey.job.review_approved', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('round_no', v_round_no, 'action_kind', v_action_kind, 'notes', p_notes)
    );
    perform private.emit_event(
      'survey.job.completed', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('job_type', 'manual_support', 'action_kind', v_action_kind)
    );
  else
    update survey.job
       set job_status = 'approved',
           review_status = 'approved',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = p_job_id
       and row_version = p_expected_row_version;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;

    -- ADR-0039 (R3): breakdown crediting now executes atomically in private.post_released_report at release.

    perform private.emit_event(
      'survey.job.review_approved', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('round_no', v_round_no, 'notes', p_notes)
    );
  end if;

  return p_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_submit_for_review(
    p_job_id uuid,
    p_expected_row_version integer,
    p_reason text,
    p_staged_payload jsonb DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_payload jsonb;
  v_action_kind text;
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status not in ('assigned', 'executing') then
    raise exception 'invalid_state_transition: job must be assigned or executing' using errcode = '22023';
  end if;
  if v_job.reviewer_user_id is null or v_job.lead_user_id is null then
    raise exception 'lead_and_reviewer_required' using errcode = '22023';
  end if;
  if private.uid() <> v_job.lead_user_id and private.active_role() <> 'int_manager' then
    raise exception 'insufficient_privilege: only lead or manager can submit for review' using errcode = '42501';
  end if;

  v_payload := coalesce(p_staged_payload, v_job.staged_payload);

  if v_job.job_type = 'manual_support' then
    perform private.assert_not_break_glass('manual_support.execute');
    if private.active_role() = 'int_sysadmin' then
      raise exception 'insufficient_privilege: sysadmin cannot execute manual_support' using errcode = '42501';
    end if;
    if v_payload is null then
      raise exception 'staged_payload_required' using errcode = '22023';
    end if;
    v_action_kind := v_payload ->> 'action_kind';
    if v_action_kind is null or v_action_kind not in (
      'ship_status_change', 'finding_issue', 'finding_update', 'finding_close', 'finding_delete'
    ) then
      raise exception 'invalid_manual_support_action_kind' using errcode = '22023';
    end if;
    -- Clean supporting document gate (ADR-0029 §2 / R-07: latest revision must be clean)
    if not exists (
      select 1
        from core.document d
       where d.entity_type = 'survey_job'
         and d.entity_id = p_job_id
         and d.status = 'active'
         and private.document_latest_version_clean(d.id)
    ) then
      raise exception 'clean_supporting_document_required' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  update survey.job
     set job_status = 'pending_review',
         review_status = 'pending',
         staged_payload = v_payload,
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.job.submitted_for_review', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('job_type', v_job.job_type, 'reviewer_user_id', v_job.reviewer_user_id)
  );
  return p_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION organization_update(
    p_org_id uuid,
    p_name text DEFAULT NULL,
    p_imo_company_number text DEFAULT NULL,
    p_primary_email text DEFAULT NULL,
    p_billing_email text DEFAULT NULL,
    p_primary_phone text DEFAULT NULL,
    p_emergency_phone_24h text DEFAULT NULL,
    p_website text DEFAULT NULL,
    p_registration_no text DEFAULT NULL,
    p_tax_id text DEFAULT NULL,
    p_reason text DEFAULT 'Updated organization contact profile'
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Updated organization contact profile');
  v_org party.organization;
  v_name text;
  v_imo text;
  v_primary_email text;
  v_billing_email text;
  v_primary_phone text;
  v_emergency_phone text;
  v_website text;
  v_registration_no text;
  v_tax_id text;
begin
  select * into v_org from party.organization where id = p_org_id and status = 'active' for update;
  if not found then
    raise exception 'organization_not_found' using errcode = 'P0002';
  end if;

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_admin_org_ids())) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
    if p_name is not null and lower(btrim(p_name)) <> lower(btrim(v_org.name)) then
      raise exception 'organization_name_change_requires_staff' using errcode = '42501';
    end if;
    if p_imo_company_number is not null
       and nullif(btrim(p_imo_company_number), '') is distinct from v_org.imo_company_number then
      raise exception 'imo_company_number_change_requires_staff' using errcode = '42501';
    end if;
    v_name := v_org.name;
    v_imo := v_org.imo_company_number;
  elsif v_role in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_sysadmin') then
    perform private.assert_not_break_glass('party.organization.update');
    if not private.is_sysadmin() then
      perform private.assert_authority('party.organization.update');
      if v_org.responsible_office_unit_id is not null then
        perform private.assert_in_scope(v_org.responsible_office_unit_id);
      elsif not exists (select 1 from private.my_scope() where is_global) then
        raise exception 'out_of_scope' using errcode = '42501';
      end if;
    end if;
    v_name := coalesce(nullif(left(btrim(p_name), 200), ''), v_org.name);
    v_imo := case
      when p_imo_company_number is null then v_org.imo_company_number
      else nullif(btrim(p_imo_company_number), '')
    end;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if v_imo is not null and not private.is_valid_imo_number(v_imo) then
    raise exception 'invalid_imo_company_number' using errcode = '22023';
  end if;

  if v_name <> v_org.name and exists (
    select 1 from party.organization o
     where lower(btrim(o.name)) = lower(v_name)
       and o.status = 'active'
       and o.id <> p_org_id
  ) then
    raise exception 'organization_already_exists' using errcode = '23505';
  end if;

  v_primary_email := case
    when p_primary_email is null then v_org.primary_email
    else nullif(lower(btrim(p_primary_email)), '')
  end;
  v_billing_email := case
    when p_billing_email is null then v_org.billing_email
    else nullif(lower(btrim(p_billing_email)), '')
  end;
  if v_primary_email is not null and (v_primary_email not like '%@%' or v_primary_email like '% %') then
    raise exception 'invalid_email' using errcode = '22023';
  end if;
  if v_billing_email is not null and (v_billing_email not like '%@%' or v_billing_email like '% %') then
    raise exception 'invalid_email' using errcode = '22023';
  end if;

  v_primary_phone := case
    when p_primary_phone is null then v_org.primary_phone
    else left(nullif(btrim(p_primary_phone), ''), 40)
  end;
  v_emergency_phone := case
    when p_emergency_phone_24h is null then v_org.emergency_phone_24h
    else left(nullif(btrim(p_emergency_phone_24h), ''), 40)
  end;
  v_website := case
    when p_website is null then v_org.website
    else left(nullif(btrim(p_website), ''), 200)
  end;
  v_registration_no := case
    when p_registration_no is null then v_org.registration_no
    else left(nullif(btrim(p_registration_no), ''), 80)
  end;
  v_tax_id := case
    when p_tax_id is null then v_org.tax_id
    else left(nullif(btrim(p_tax_id), ''), 80)
  end;

  perform private.set_change_context(v_reason, p_org_id);

  update party.organization
     set name = v_name,
         imo_company_number = v_imo,
         primary_email = v_primary_email,
         billing_email = v_billing_email,
         primary_phone = v_primary_phone,
         emergency_phone_24h = v_emergency_phone,
         website = v_website,
         registration_no = v_registration_no,
         tax_id = v_tax_id,
         updated_by = private.uid()
   where id = p_org_id;

  perform private.emit_event(
    'party.organization.updated',
    'success',
    'organization',
    p_org_id,
    v_org.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'org_name', v_name,
      'imo_company_number', v_imo
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION remedial_case_reinstate(
    p_case_id uuid,
    p_closure_notes text
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_case qual.remedial_case;
  v_pending int := 0;
  v_reinstated int := 0;
begin
  if v_role not in ('int_training', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if p_closure_notes is null or length(trim(p_closure_notes)) < 5 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_case from qual.remedial_case where id = p_case_id for update;
  if not found then
    raise exception 'remedial_case_not_found' using errcode = 'P0002';
  end if;

  if v_uid = v_case.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if v_case.opened_by_role = 'int_compliance' and v_role <> 'int_compliance' then
    raise exception 'compliance_reinstatement_required' using errcode = '42501';
  end if;

  if v_case.status <> 'reinstatement_proposed' or v_case.reinstatement_proposed_by is null then
    raise exception 'reinstatement_proposal_required' using errcode = '22023';
  end if;
  if v_uid = v_case.reinstatement_proposed_by then
    raise exception 'four_eyes_violation: reinstater must differ from proposer' using errcode = '42501';
  end if;

  select count(*)::int into v_pending
    from qual.remedial_requirement
   where case_id = p_case_id and status <> 'completed';

  if v_pending > 0 then
    raise exception 'remedial_requirements_pending: %', v_pending using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_closure_notes));

  update qual.staff_matrix_entry sme
     set status = 'active',
         suspension_reason_code = null,
         suspended_at = null,
         suspended_by = null,
         remedial_case_id = null
   where sme.remedial_case_id = p_case_id
     and sme.status = 'suspended'
     and sme.revoked_at is null;
  get diagnostics v_reinstated = row_count;

  update qual.remedial_case
     set status = 'closed',
         closed_by = v_uid,
         closed_at = now(),
         closure_notes = trim(p_closure_notes)
   where id = p_case_id;

  insert into qual.staff_competency_profile (user_id, monitoring_interval_months, grace_period_months)
  values (v_case.user_id, v_case.probation_monitoring_months, 3)
  on conflict (user_id) do update set
    monitoring_interval_months = least(qual.staff_competency_profile.monitoring_interval_months, excluded.monitoring_interval_months);

  perform private.emit_event(
    'qual.remedial.reinstated', 'success', 'remedial_case', p_case_id, null,
    trim(p_closure_notes),
    jsonb_build_object(
      'user_id', v_case.user_id,
      'reinstated_cells', v_reinstated,
      'probation_monitoring_months', v_case.probation_monitoring_months
    )
  );

  return v_reinstated;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_apply_template_upgrade(
    p_ship_id uuid,
    p_new_template_id integer,
    p_add_template_node_ids integer[] DEFAULT '{}'::integer[],
    p_expected_row_version integer DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_bd record;
  v_changed integer;
  v_tn record;
  v_parent_ship_id uuid;
  v_new_node_id uuid;
  v_part record;
  v_added_count integer := 0;
begin
  perform private.assert_authority('fleet.ship.breakdown.edit');

  select * into v_bd from fleet.ship_breakdown where ship_id = p_ship_id for update;
  if not found then
    raise exception 'ship_breakdown_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = p_ship_id));

  if not exists (
    select 1 from core.breakdown_template
     where id = p_new_template_id and status = 'published' and is_active is true
  ) then
    raise exception 'breakdown_template_not_published' using errcode = '22023';
  end if;

  -- Add selected new template nodes top-down
  if p_add_template_node_ids is not null and array_length(p_add_template_node_ids, 1) > 0 then
    for v_tn in
      select *
        from core.breakdown_template_node
       where template_id = p_new_template_id
         and id = any(p_add_template_node_ids)
         and is_active is true
       order by level asc, sort_order asc, id asc
    loop
      if exists (
        select 1 from fleet.ship_breakdown_node
         where ship_breakdown_id = v_bd.id and code = v_tn.code and status = 'active'
      ) then
        continue;
      end if;

      v_parent_ship_id := null;
      if v_tn.parent_node_id is not null then
        select sbn.id into v_parent_ship_id
          from fleet.ship_breakdown_node sbn
          join core.breakdown_template_node ptn on ptn.id = v_tn.parent_node_id
         where sbn.ship_breakdown_id = v_bd.id
           and sbn.status = 'active'
           and sbn.code = ptn.code
         limit 1;
      end if;

      insert into fleet.ship_breakdown_node (
        ship_breakdown_id, ship_id, parent_node_id, template_node_id,
        node_kind, space_type, equipment_type, code, name, description,
        sort_order, status, installed_date, is_from_template
      ) values (
        v_bd.id, p_ship_id, v_parent_ship_id, v_tn.id,
        v_tn.node_kind, v_tn.space_type, v_tn.equipment_type, v_tn.code, v_tn.name, v_tn.description,
        v_tn.sort_order * 100, 'active', current_date, true
      )
      returning id into v_new_node_id;

      for v_part in
        select * from core.breakdown_template_node_particular
         where template_node_id = v_tn.id
         order by sort_order, id
      loop
        insert into fleet.ship_breakdown_node_particular (
          ship_breakdown_node_id, template_particular_id, attr_key, attr_title,
          attr_value, data_type, unit, selection_options, is_internal, sort_order
        ) values (
          v_new_node_id, v_part.id, v_part.attr_key, v_part.attr_title,
          v_part.default_value, v_part.data_type, v_part.unit,
          v_part.selection_options, v_part.is_internal, v_part.sort_order
        );
      end loop;

      perform private.seed_node_survey_items(p_ship_id, v_new_node_id, v_tn.id, current_date);
      v_added_count := v_added_count + 1;
    end loop;
  end if;

  update fleet.ship_breakdown
     set template_id = p_new_template_id
   where id = v_bd.id
     and (p_expected_row_version is null or row_version = p_expected_row_version);
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, event_type, reason_code, public_summary, internal_note,
    old_values, new_values, recorded_by
  ) values (
    p_ship_id, v_bd.id, 'template_upgraded', 'template_upgrade',
    format('Upgraded breakdown template (%s nodes added)', v_added_count),
    nullif(btrim(coalesce(p_reason, '')), ''),
    jsonb_build_object('template_id', v_bd.template_id),
    jsonb_build_object('template_id', p_new_template_id, 'added_count', v_added_count),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.template_upgraded', 'success', 'ship', p_ship_id, null, p_reason,
    jsonb_build_object('old_template_id', v_bd.template_id, 'new_template_id', p_new_template_id, 'added_count', v_added_count)
  );

  return v_bd.id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_clone(
    p_target_ship_id uuid,
    p_source_ship_id uuid,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_bd_id uuid;
  v_src_name text;
begin
  perform private.assert_authority('fleet.ship.breakdown.instantiate');
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = p_target_ship_id));

  v_bd_id := private.clone_ship_breakdown(p_target_ship_id, p_source_ship_id);

  select name into v_src_name from fleet.ship where id = p_source_ship_id;

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, event_type, reason_code, public_summary, internal_note,
    new_values, recorded_by
  ) values (
    p_target_ship_id, v_bd_id, 'cloned', 'sister_ship_clone',
    format('Cloned breakdown structure from sister vessel %s', coalesce(v_src_name, p_source_ship_id::text)),
    nullif(btrim(coalesce(p_reason, '')), ''),
    jsonb_build_object('source_ship_id', p_source_ship_id),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.cloned', 'success', 'ship', p_target_ship_id, null, p_reason,
    jsonb_build_object('ship_breakdown_id', v_bd_id, 'source_ship_id', p_source_ship_id)
  );

  return v_bd_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_condition_record(
    p_node_id uuid,
    p_assessed_date date DEFAULT CURRENT_DATE,
    p_coating_condition text DEFAULT NULL,
    p_coating_type text DEFAULT NULL,
    p_corrosion_level text DEFAULT NULL,
    p_wastage_pct numeric DEFAULT NULL,
    p_job_id uuid DEFAULT NULL,
    p_remarks text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_node record;
  v_cond_id uuid;
begin
  perform private.assert_authority('fleet.ship.breakdown.condition.record');

  select * into v_node from fleet.ship_breakdown_node where id = p_node_id;
  if not found then
    raise exception 'breakdown_node_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_node.ship_id));
  if v_node.status <> 'active' then
    raise exception 'breakdown_node_not_active' using errcode = '22023';
  end if;

  insert into fleet.ship_breakdown_condition (
    ship_id, ship_breakdown_node_id, assessed_date,
    coating_condition, coating_type, corrosion_level, wastage_pct,
    job_id, assessed_by, remarks
  ) values (
    v_node.ship_id, p_node_id, coalesce(p_assessed_date, current_date),
    nullif(btrim(coalesce(p_coating_condition, '')), ''),
    nullif(btrim(coalesce(p_coating_type, '')), ''),
    nullif(btrim(coalesce(p_corrosion_level, '')), ''),
    p_wastage_pct,
    p_job_id, private.uid(),
    nullif(btrim(coalesce(p_remarks, '')), '')
  )
  returning id into v_cond_id;

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type, reason_code,
    public_summary, job_id, new_values, recorded_by
  ) values (
    v_node.ship_id, v_node.ship_breakdown_id, p_node_id, 'condition_recorded', 'survey_inspection',
    format('Recorded condition assessment for %s (%s): coating %s, corrosion %s',
      v_node.name, v_node.code,
      coalesce(p_coating_condition, 'n/a'),
      coalesce(p_corrosion_level, 'n/a')),
    p_job_id,
    jsonb_build_object(
      'condition_id', v_cond_id,
      'assessed_date', coalesce(p_assessed_date, current_date),
      'coating_condition', p_coating_condition,
      'coating_type', p_coating_type,
      'corrosion_level', p_corrosion_level,
      'wastage_pct', p_wastage_pct
    ),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.condition_recorded', 'success', 'ship', v_node.ship_id, null, p_remarks,
    jsonb_build_object('node_id', p_node_id, 'condition_id', v_cond_id, 'coating_condition', p_coating_condition, 'corrosion_level', p_corrosion_level)
  );

  return v_cond_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_instantiate(
    p_ship_id uuid,
    p_template_id integer,
    p_quantities jsonb DEFAULT '{}',
    p_excluded_template_node_ids integer[] DEFAULT '{}'::integer[],
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_bd_id uuid;
  v_tpl record;
begin
  perform private.assert_authority('fleet.ship.breakdown.instantiate');
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = p_ship_id));

  v_bd_id := private.instantiate_breakdown(p_ship_id, p_template_id, p_quantities, p_excluded_template_node_ids);

  select code, name, version into v_tpl from core.breakdown_template where id = p_template_id;

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, event_type, reason_code, public_summary, internal_note,
    new_values, recorded_by
  ) values (
    p_ship_id, v_bd_id, 'instantiated', 'initial_setup',
    format('Instantiated breakdown from template %s (%s v%s)', v_tpl.name, v_tpl.code, v_tpl.version),
    nullif(btrim(coalesce(p_reason, '')), ''),
    jsonb_build_object('template_id', p_template_id, 'quantities', coalesce(p_quantities, '{}'::jsonb)),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.instantiated', 'success', 'ship', p_ship_id, null, p_reason,
    jsonb_build_object('ship_breakdown_id', v_bd_id, 'template_id', p_template_id)
  );

  return v_bd_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_node_add(
    p_ship_id uuid,
    p_code text,
    p_name text,
    p_node_kind text DEFAULT 'equipment',
    p_parent_node_id uuid DEFAULT NULL,
    p_space_type text DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_installed_date date DEFAULT CURRENT_DATE,
    p_sort_order integer DEFAULT 0,
    p_reason_code text DEFAULT 'retrofit_addition',
    p_public_summary text DEFAULT NULL,
    p_internal_note text DEFAULT NULL,
    p_reference_no text DEFAULT NULL,
    p_job_id uuid DEFAULT NULL,
    p_equipment_type text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_bd record;
  v_node_id uuid;
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_name text := btrim(coalesce(p_name, ''));
begin
  perform private.assert_authority('fleet.ship.breakdown.edit');

  if v_code = '' or v_name = '' then
    raise exception 'invalid_node_fields' using errcode = '22023';
  end if;

  select * into v_bd from fleet.ship_breakdown where ship_id = p_ship_id;
  if not found then
    raise exception 'ship_breakdown_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = p_ship_id));

  insert into fleet.ship_breakdown_node (
    ship_breakdown_id, ship_id, parent_node_id, node_kind, space_type, equipment_type,
    code, name, description, sort_order, status, installed_date, is_from_template
  ) values (
    v_bd.id, p_ship_id, p_parent_node_id,
    coalesce(nullif(btrim(p_node_kind), ''), 'equipment'),
    nullif(btrim(coalesce(p_space_type, '')), ''),
    nullif(btrim(coalesce(p_equipment_type, '')), ''),
    left(v_code, 50), left(v_name, 200),
    nullif(btrim(coalesce(p_description, '')), ''),
    coalesce(p_sort_order, 0), 'active', coalesce(p_installed_date, current_date), false
  )
  returning id into v_node_id;

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type, reason_code,
    public_summary, internal_note, reference_no, job_id, new_values, recorded_by
  ) values (
    p_ship_id, v_bd.id, v_node_id, 'node_added',
    nullif(btrim(coalesce(p_reason_code, '')), ''),
    coalesce(nullif(btrim(coalesce(p_public_summary, '')), ''), format('Added %s (%s)', v_name, v_code)),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    nullif(btrim(coalesce(p_reference_no, '')), ''),
    p_job_id,
    jsonb_build_object('code', v_code, 'name', v_name, 'node_kind', p_node_kind, 'parent_node_id', p_parent_node_id),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.node_added', 'success', 'ship', p_ship_id, null, p_public_summary,
    jsonb_build_object('node_id', v_node_id, 'code', v_code, 'name', v_name)
  );

  return v_node_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_node_move(
    p_node_id uuid,
    p_new_parent_node_id uuid DEFAULT NULL,
    p_sort_order integer DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL,
    p_reason_code text DEFAULT 'data_correction',
    p_public_summary text DEFAULT NULL,
    p_internal_note text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_node record;
  v_changed integer;
begin
  perform private.assert_authority('fleet.ship.breakdown.edit');

  select * into v_node from fleet.ship_breakdown_node where id = p_node_id for update;
  if not found then
    raise exception 'breakdown_node_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_node.ship_id));
  if v_node.status <> 'active' then
    raise exception 'breakdown_node_not_active' using errcode = '22023';
  end if;

  update fleet.ship_breakdown_node
     set parent_node_id = p_new_parent_node_id,
         sort_order = coalesce(p_sort_order, sort_order),
         is_modified = true
   where id = p_node_id
     and (p_expected_row_version is null or row_version = p_expected_row_version);
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.recompute_breakdown_subtree_depth(p_node_id);

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type, reason_code,
    public_summary, internal_note, old_values, new_values, recorded_by
  ) values (
    v_node.ship_id, v_node.ship_breakdown_id, p_node_id, 'node_moved',
    nullif(btrim(coalesce(p_reason_code, '')), ''),
    coalesce(nullif(btrim(coalesce(p_public_summary, '')), ''), format('Moved %s (%s)', v_node.name, v_node.code)),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    jsonb_build_object('parent_node_id', v_node.parent_node_id),
    jsonb_build_object('parent_node_id', p_new_parent_node_id),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.node_moved', 'success', 'ship', v_node.ship_id, null, p_public_summary,
    jsonb_build_object('node_id', p_node_id, 'new_parent_node_id', p_new_parent_node_id)
  );

  return p_node_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_node_particulars_save(
    p_node_id uuid,
    p_particulars jsonb,
    p_expected_row_version integer DEFAULT NULL,
    p_reason_code text DEFAULT 'data_correction',
    p_public_summary text DEFAULT NULL,
    p_internal_note text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_node record;
  v_changed integer;
  v_item jsonb;
  v_key text;
  v_existing record;
  v_dtype core.data_type_enum;
  v_opts jsonb;
  v_clean_val text;
  v_old_vals jsonb := '{}'::jsonb;
  v_new_vals jsonb := '{}'::jsonb;
begin
  perform private.assert_authority('fleet.ship.breakdown.edit');

  select * into v_node from fleet.ship_breakdown_node where id = p_node_id for update;
  if not found then
    raise exception 'breakdown_node_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_node.ship_id));
  if v_node.status <> 'active' then
    raise exception 'breakdown_node_not_active' using errcode = '22023';
  end if;
  if p_particulars is null or jsonb_typeof(p_particulars) <> 'array' then
    raise exception 'invalid_particulars_payload' using errcode = '22023';
  end if;

  for v_item in select * from jsonb_array_elements(p_particulars) loop
    v_key := lower(btrim(coalesce(v_item ->> 'attrKey', v_item ->> 'attr_key', '')));
    if v_key = '' then
      raise exception 'invalid_particular_key' using errcode = '22023';
    end if;

    select * into v_existing
      from fleet.ship_breakdown_node_particular
     where ship_breakdown_node_id = p_node_id
       and attr_key = v_key;

    if found then
      v_dtype := v_existing.data_type;
      v_opts := v_existing.selection_options;
      v_clean_val := private.validate_particular_value(v_key, v_dtype::text, v_opts, v_item ->> 'attrValue');
      v_old_vals := jsonb_set(v_old_vals, array[v_key], to_jsonb(v_existing.attr_value));
      v_new_vals := jsonb_set(v_new_vals, array[v_key], to_jsonb(v_clean_val));

      update fleet.ship_breakdown_node_particular
         set attr_value = v_clean_val,
             is_modified = true
       where id = v_existing.id;
    else
      v_dtype := coalesce(nullif(v_item ->> 'dataType', '')::core.data_type_enum, 'text'::core.data_type_enum);
      v_opts := v_item -> 'selectionOptions';
      v_clean_val := private.validate_particular_value(v_key, v_dtype::text, v_opts, v_item ->> 'attrValue');
      v_new_vals := jsonb_set(v_new_vals, array[v_key], to_jsonb(v_clean_val));

      insert into fleet.ship_breakdown_node_particular (
        ship_breakdown_node_id, attr_key, attr_title, attr_value, data_type,
        unit, selection_options, is_internal, is_modified, sort_order
      ) values (
        p_node_id,
        left(v_key, 100),
        left(coalesce(nullif(btrim(v_item ->> 'attrTitle'), ''), initcap(replace(v_key, '_', ' '))), 200),
        v_clean_val,
        v_dtype,
        nullif(btrim(coalesce(v_item ->> 'unit', '')), ''),
        v_opts,
        coalesce((v_item ->> 'isInternal')::boolean, false),
        true,
        coalesce((v_item ->> 'sortOrder')::integer, 100)
      );
    end if;
  end loop;

  -- Bump node row_version & is_modified with optimistic locking check
  update fleet.ship_breakdown_node
     set is_modified = true
   where id = p_node_id
     and (p_expected_row_version is null or row_version = p_expected_row_version);
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type, reason_code,
    public_summary, internal_note, old_values, new_values, recorded_by
  ) values (
    v_node.ship_id, v_node.ship_breakdown_id, p_node_id, 'particulars_updated',
    nullif(btrim(coalesce(p_reason_code, '')), ''),
    coalesce(nullif(btrim(coalesce(p_public_summary, '')), ''), format('Updated particulars for %s (%s)', v_node.name, v_node.code)),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    v_old_vals, v_new_vals, private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.particulars_updated', 'success', 'ship', v_node.ship_id, null, p_public_summary,
    jsonb_build_object('node_id', p_node_id, 'code', v_node.code)
  );

  return p_node_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_node_remove(
    p_node_id uuid,
    p_removed_date date DEFAULT CURRENT_DATE,
    p_reason_code text DEFAULT 'decommissioned',
    p_expected_row_version integer DEFAULT NULL,
    p_public_summary text DEFAULT NULL,
    p_internal_note text DEFAULT NULL,
    p_reference_no text DEFAULT NULL,
    p_job_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_node record;
  v_changed integer;
begin
  perform private.assert_authority('fleet.ship.breakdown.remove');

  select * into v_node from fleet.ship_breakdown_node where id = p_node_id for update;
  if not found then
    raise exception 'breakdown_node_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_node.ship_id));
  if v_node.status <> 'active' then
    raise exception 'breakdown_node_already_removed' using errcode = '22023';
  end if;

  -- Block if active children exist
  if exists (
    select 1 from fleet.ship_breakdown_node
     where parent_node_id = p_node_id and status = 'active'
  ) then
    raise exception 'breakdown_node_has_active_children' using errcode = '22023';
  end if;

  -- Block if open findings exist on this node (must close or replace instead)
  if exists (
    select 1 from fleet.finding_comment
     where ship_breakdown_node_id = p_node_id
       and is_active is true
       and status <> 'C'
  ) then
    raise exception 'breakdown_node_has_open_findings' using errcode = '22023';
  end if;

  update fleet.ship_breakdown_node
     set status = 'removed',
         removed_date = coalesce(p_removed_date, current_date),
         is_modified = true
   where id = p_node_id
     and (p_expected_row_version is null or row_version = p_expected_row_version);
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  -- Retire active CMS/CHS survey items on this node
  update fleet.ship_breakdown_survey_item
     set status = 'retired'
   where ship_breakdown_node_id = p_node_id
     and status = 'active';

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type, reason_code,
    public_summary, internal_note, reference_no, job_id, old_values, new_values, recorded_by
  ) values (
    v_node.ship_id, v_node.ship_breakdown_id, p_node_id, 'node_removed',
    nullif(btrim(coalesce(p_reason_code, '')), ''),
    coalesce(nullif(btrim(coalesce(p_public_summary, '')), ''), format('Removed %s (%s)', v_node.name, v_node.code)),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    nullif(btrim(coalesce(p_reference_no, '')), ''),
    p_job_id,
    jsonb_build_object('status', 'active'),
    jsonb_build_object('status', 'removed', 'removed_date', coalesce(p_removed_date, current_date)),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.node_removed', 'success', 'ship', v_node.ship_id, null, p_public_summary,
    jsonb_build_object('node_id', p_node_id, 'code', v_node.code, 'reason_code', p_reason_code)
  );

  return p_node_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_node_replace(
    p_old_node_id uuid,
    p_new_name text DEFAULT NULL,
    p_new_code text DEFAULT NULL,
    p_installed_date date DEFAULT CURRENT_DATE,
    p_expected_row_version integer DEFAULT NULL,
    p_reason_code text DEFAULT 'equipment_replacement',
    p_public_summary text DEFAULT NULL,
    p_internal_note text DEFAULT NULL,
    p_reference_no text DEFAULT NULL,
    p_job_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_old record;
  v_changed integer;
  v_new_id uuid;
  v_eff_date date := coalesce(p_installed_date, current_date);
  v_code text;
  v_name text;
  v_part record;
begin
  perform private.assert_authority('fleet.ship.breakdown.edit');

  select * into v_old from fleet.ship_breakdown_node where id = p_old_node_id for update;
  if not found then
    raise exception 'breakdown_node_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_old.ship_id));
  if v_old.status <> 'active' then
    raise exception 'breakdown_node_not_active' using errcode = '22023';
  end if;

  v_code := left(upper(btrim(coalesce(nullif(p_new_code, ''), v_old.code))), 50);
  v_name := left(btrim(coalesce(nullif(p_new_name, ''), v_old.name)), 200);

  -- Mark old node as removed first (frees the live-only unique code index!)
  update fleet.ship_breakdown_node
     set status = 'removed',
         removed_date = v_eff_date,
         is_modified = true
   where id = p_old_node_id
     and (p_expected_row_version is null or row_version = p_expected_row_version);
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  -- Create replacement node linked via replaces_node_id
  insert into fleet.ship_breakdown_node (
    ship_breakdown_id, ship_id, parent_node_id, template_node_id,
    node_kind, space_type, equipment_type, code, instance_no, name, description,
    sort_order, status, installed_date, replaces_node_id, is_from_template, is_modified
  ) values (
    v_old.ship_breakdown_id, v_old.ship_id, v_old.parent_node_id, v_old.template_node_id,
    v_old.node_kind, v_old.space_type, v_old.equipment_type, v_code, v_old.instance_no, v_name, v_old.description,
    v_old.sort_order, 'active', v_eff_date, p_old_node_id, v_old.is_from_template, true
  )
  returning id into v_new_id;

  -- Reparent active children of old node to the new replacement node
  update fleet.ship_breakdown_node
     set parent_node_id = v_new_id
   where parent_node_id = p_old_node_id
     and status = 'active';

  -- Copy non-unique particular schema from old node
  for v_part in
    select * from fleet.ship_breakdown_node_particular
     where ship_breakdown_node_id = p_old_node_id
     order by sort_order, id
  loop
    insert into fleet.ship_breakdown_node_particular (
      ship_breakdown_node_id, template_particular_id, attr_key, attr_title,
      attr_value, data_type, unit, selection_options, is_internal, sort_order
    ) values (
      v_new_id, v_part.template_particular_id, v_part.attr_key, v_part.attr_title,
      case when position('ser' || 'ial' in lower(v_part.attr_key)) > 0 then null else v_part.attr_value end,
      v_part.data_type, v_part.unit, v_part.selection_options, v_part.is_internal, v_part.sort_order
    );
  end loop;

  -- Transfer open findings to the new replacement node
  update fleet.finding_comment
     set ship_breakdown_node_id = v_new_id
   where ship_breakdown_node_id = p_old_node_id
     and is_active is true
     and status <> 'C';

  -- Retire old node's survey items and seed fresh ones for the replacement node
  update fleet.ship_breakdown_survey_item
     set status = 'retired'
   where ship_breakdown_node_id = p_old_node_id
     and status = 'active';

  perform private.seed_node_survey_items(v_old.ship_id, v_new_id, v_old.template_node_id, v_eff_date);

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type, reason_code,
    public_summary, internal_note, reference_no, job_id, old_values, new_values, recorded_by
  ) values (
    v_old.ship_id, v_old.ship_breakdown_id, v_new_id, 'node_replaced',
    nullif(btrim(coalesce(p_reason_code, '')), ''),
    coalesce(nullif(btrim(coalesce(p_public_summary, '')), ''), format('Replaced %s (%s) with %s (%s)', v_old.name, v_old.code, v_name, v_code)),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    nullif(btrim(coalesce(p_reference_no, '')), ''),
    p_job_id,
    jsonb_build_object('old_node_id', p_old_node_id, 'code', v_old.code, 'name', v_old.name),
    jsonb_build_object('new_node_id', v_new_id, 'code', v_code, 'name', v_name, 'installed_date', v_eff_date),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.node_replaced', 'success', 'ship', v_old.ship_id, null, p_public_summary,
    jsonb_build_object('old_node_id', p_old_node_id, 'new_node_id', v_new_id, 'code', v_code)
  );

  return v_new_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_node_update(
    p_node_id uuid,
    p_name text,
    p_description text DEFAULT NULL,
    p_node_kind text DEFAULT NULL,
    p_space_type text DEFAULT NULL,
    p_installed_date date DEFAULT NULL,
    p_sort_order integer DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL,
    p_reason_code text DEFAULT 'data_correction',
    p_public_summary text DEFAULT NULL,
    p_internal_note text DEFAULT NULL,
    p_equipment_type text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_node record;
  v_changed integer;
  v_name text := btrim(coalesce(p_name, ''));
begin
  perform private.assert_authority('fleet.ship.breakdown.edit');

  select * into v_node from fleet.ship_breakdown_node where id = p_node_id for update;
  if not found then
    raise exception 'breakdown_node_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_node.ship_id));
  if v_node.status <> 'active' then
    raise exception 'breakdown_node_not_active' using errcode = '22023';
  end if;
  if v_name = '' then
    raise exception 'invalid_node_fields' using errcode = '22023';
  end if;

  update fleet.ship_breakdown_node
     set name = left(v_name, 200),
         description = nullif(btrim(coalesce(p_description, '')), ''),
         node_kind = coalesce(nullif(btrim(coalesce(p_node_kind, '')), ''), node_kind),
         space_type = case when p_space_type is null then space_type else nullif(btrim(p_space_type), '') end,
         equipment_type = case when p_equipment_type is null then equipment_type else nullif(btrim(p_equipment_type), '') end,
         installed_date = coalesce(p_installed_date, installed_date),
         sort_order = coalesce(p_sort_order, sort_order),
         is_modified = true
   where id = p_node_id
     and (p_expected_row_version is null or row_version = p_expected_row_version);
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type, reason_code,
    public_summary, internal_note, old_values, new_values, recorded_by
  ) values (
    v_node.ship_id, v_node.ship_breakdown_id, p_node_id, 'node_updated',
    nullif(btrim(coalesce(p_reason_code, '')), ''),
    coalesce(nullif(btrim(coalesce(p_public_summary, '')), ''), format('Updated %s (%s)', v_name, v_node.code)),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    jsonb_build_object('name', v_node.name, 'node_kind', v_node.node_kind, 'space_type', v_node.space_type, 'equipment_type', v_node.equipment_type),
    jsonb_build_object('name', v_name, 'node_kind', coalesce(p_node_kind, v_node.node_kind), 'space_type', p_space_type, 'equipment_type', p_equipment_type),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.node_updated', 'success', 'ship', v_node.ship_id, null, p_public_summary,
    jsonb_build_object('node_id', p_node_id, 'code', v_node.code)
  );

  return p_node_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_notation_amend_parameters(
    p_ship_class_notation_id uuid,
    p_expected_row_version integer,
    p_parameter_values jsonb,
    p_reason_code text,
    p_reason_text text DEFAULT NULL,
    p_effective_date date DEFAULT CURRENT_DATE,
    p_internal_note text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_row record;
  v_ship record;
  v_not record;
  v_norm jsonb;
  v_eff date := coalesce(p_effective_date, current_date);
begin
  perform private.assert_role_in(array['int_surveyor', 'int_manager']);
  perform private.assert_authority('fleet.ship.notation.assign');

  select * into v_row
    from fleet.ship_class_notation scn
   where scn.id = p_ship_class_notation_id
     for update;
  if not found then
    raise exception 'ship_notation_not_found' using errcode = 'P0002';
  end if;

  if v_row.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_row.status not in ('requested', 'active', 'suspended') then
    raise exception 'invalid_notation_transition' using errcode = '22023';
  end if;

  if not exists (
    select 1 from core.notation_status_reason r
     where r.code = p_reason_code and r.applies_to = 'amend' and r.is_active is true
  ) then
    raise exception 'invalid_reason_code' using errcode = '22023';
  end if;

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = v_row.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  v_norm := private.validate_notation_parameters(v_row.notation_id, p_parameter_values);

  select cn.notation_code into v_not
    from core.class_notation cn
   where cn.id = v_row.notation_id;

  update fleet.ship_class_notation
     set parameter_values = v_norm
   where id = v_row.id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    reason_code,
    reason_text,
    internal_note,
    parameter_values_before,
    parameter_values_after,
    actor_id
  ) values (
    v_row.id,
    v_row.ship_id,
    'amended',
    v_row.status,
    v_row.status,
    v_eff,
    p_reason_code,
    nullif(btrim(coalesce(p_reason_text, '')), ''),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    v_row.parameter_values,
    v_norm,
    v_uid
  );

  if v_row.status = 'active' then
    perform private.flag_class_certificates_reissue(v_row.ship_id);
  end if;

  perform private.emit_event(
    'fleet.ship_notation.amended',
    'success',
    'ship_class_notation',
    v_row.id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(coalesce(p_reason_text, '')), ''), p_reason_code),
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'imo_number', v_ship.imo_number,
      'notation_code', v_not.notation_code,
      'parameter_values_before', v_row.parameter_values,
      'parameter_values_after', v_norm
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION ship_notation_assign(
    p_ship_class_notation_id uuid,
    p_expected_row_version integer,
    p_assigned_date date DEFAULT CURRENT_DATE,
    p_effective_date date DEFAULT CURRENT_DATE,
    p_approval_reference text DEFAULT NULL,
    p_job_id uuid DEFAULT NULL,
    p_remarks text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_row record;
  v_ship record;
  v_not record;
  v_eff date := coalesce(p_effective_date, p_assigned_date, current_date);
  v_asg date := coalesce(p_assigned_date, current_date);
  v_schedules_created integer := 0;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_manager']);
  perform private.assert_authority('fleet.ship.notation.assign');

  select * into v_row
    from fleet.ship_class_notation scn
   where scn.id = p_ship_class_notation_id
     for update;
  if not found then
    raise exception 'ship_notation_not_found' using errcode = 'P0002';
  end if;

  if v_row.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_row.status <> 'requested' then
    raise exception 'invalid_notation_transition' using errcode = '22023';
  end if;

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = v_row.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  -- ADR-0037 OD-5: 4-eyes separation of duties on assignment
  if v_row.created_by = v_uid then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  -- Phase 5: Surveyor qualification gate when notation specifies required_qualification_code
  perform private.assert_notation_qualification(v_uid, v_row.notation_id);

  if p_job_id is not null and not exists (
    select 1 from survey.job j where j.id = p_job_id and j.ship_id = v_row.ship_id
  ) then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  -- Enforce prerequisites ('requires') and re-verify compatibility & cardinality on activation
  perform private.validate_ship_notation_addition(v_row.ship_id, v_row.notation_id, v_row.id, true);

  select cn.notation_code, cn.requires_design_review, cn.requires_assignment_survey
    into v_not
    from core.class_notation cn
   where cn.id = v_row.notation_id;

  -- N-06: Enforce notation assignment survey, design review, and prerequisite survey gates
  if coalesce(v_not.requires_assignment_survey, false) is true
     and coalesce(p_job_id, v_row.job_id) is null then
    raise exception 'assignment_survey_job_required' using errcode = '22023';
  end if;
  if coalesce(v_not.requires_design_review, false) is true
     and coalesce(nullif(btrim(coalesce(p_approval_reference, '')), ''), v_row.approval_reference) is null then
    raise exception 'design_review_reference_required' using errcode = '22023';
  end if;
  if exists (
    select 1
      from core.class_notation_survey_requirement sr
     where sr.notation_id = v_row.notation_id
       and sr.is_prerequisite_for_assignment is true
       and sr.is_active is true
       and not exists (
         select 1
           from fleet.survey_audit sa
          where sa.ship_id = v_row.ship_id
            and sa.survey_catalog_id = sr.survey_catalog_id
            and sa.last_held_date is not null
       )
       and not exists (
         select 1
           from survey.survey_line sl
          where sl.job_id = coalesce(p_job_id, v_row.job_id)
            and sl.survey_catalog_id = sr.survey_catalog_id
            and sl.execution_status = 'completed'
       )
  ) then
    raise exception 'prerequisite_assignment_survey_incomplete' using errcode = '22023';
  end if;

  update fleet.ship_class_notation
     set status = 'active',
         assigned_date = v_asg,
         effective_date = v_eff,
         approved_by = v_uid,
         approval_reference = coalesce(nullif(btrim(coalesce(p_approval_reference, '')), ''), approval_reference),
         job_id = coalesce(p_job_id, job_id),
         remarks = coalesce(nullif(btrim(coalesce(p_remarks, '')), ''), remarks),
         is_current = true
   where id = v_row.id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    parameter_values_before,
    parameter_values_after,
    approval_reference,
    job_id,
    internal_note,
    actor_id
  ) values (
    v_row.id,
    v_row.ship_id,
    'assigned',
    'requested',
    'active',
    v_eff,
    v_row.parameter_values,
    v_row.parameter_values,
    nullif(btrim(coalesce(p_approval_reference, '')), ''),
    coalesce(p_job_id, v_row.job_id),
    nullif(btrim(coalesce(p_remarks, '')), ''),
    v_uid
  );

  -- Phase 4: Auto-schedule periodic surveys & flag active Classification certificates
  v_schedules_created := private.sync_notation_survey_schedules(v_row.id, v_row.ship_id, v_row.notation_id, v_eff);
  perform private.flag_class_certificates_reissue(v_row.ship_id);

  perform private.emit_event(
    'fleet.ship_notation.assigned',
    'success',
    'ship_class_notation',
    v_row.id,
    v_ship.responsible_office_unit_id,
    null,
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'imo_number', v_ship.imo_number,
      'notation_code', v_not.notation_code,
      'assigned_date', v_asg,
      'effective_date', v_eff,
      'approval_reference', p_approval_reference,
      'schedules_created', v_schedules_created
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION ship_notation_preview_string(
    p_ship_id uuid,
    p_add_notation_id integer DEFAULT NULL,
    p_add_parameter_values jsonb DEFAULT NULL,
    p_remove_ship_notation_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_current text;
  v_preview text := '';
  v_first boolean := true;
  v_grp record;
  v_chunk text;
begin
  if not exists (select 1 from fleet.ship s where s.id = p_ship_id) then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  if private.active_role() = 'ext_user' then
    if not exists (
      select 1
        from fleet.ship_party sp
       where sp.ship_id = p_ship_id
         and sp.org_id = any(private.my_org_ids())
         and sp.valid @> now()
    ) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  end if;

  v_current := private.compose_ship_class_string(p_ship_id);

  for v_grp in
    with combined as (
      select
        cn.id as notation_id,
        cn.group_id,
        cn.notation_code,
        cn.notation_symbol,
        cn.is_parameterized,
        cn.parameter_template,
        scn.parameter_values,
        scn.display_order as scn_order,
        cn.display_order as cn_order
      from fleet.ship_class_notation scn
      join core.class_notation cn on cn.id = scn.notation_id
      where scn.ship_id = p_ship_id
        and scn.status = 'active'
        and (p_remove_ship_notation_id is null or scn.id <> p_remove_ship_notation_id)
      union all
      select
        cn.id as notation_id,
        cn.group_id,
        cn.notation_code,
        cn.notation_symbol,
        cn.is_parameterized,
        cn.parameter_template,
        p_add_parameter_values as parameter_values,
        0 as scn_order,
        cn.display_order as cn_order
      from core.class_notation cn
      where p_add_notation_id is not null
        and cn.id = p_add_notation_id
    )
    select
      ng.id as group_id,
      coalesce(ngr.display_order, ng.display_order) as grp_order,
      coalesce(ngr.separator_before, ng.separator_before, ' ') as sep_before,
      coalesce(ngr.separator_within, ng.separator_within, ', ') as sep_within,
      coalesce(ngr.prefix, '') as grp_prefix,
      coalesce(ngr.suffix, '') as grp_suffix,
      string_agg(
        private.render_notation_token(
          c.notation_code,
          c.notation_symbol,
          c.is_parameterized,
          c.parameter_template,
          c.parameter_values
        ),
        coalesce(ngr.separator_within, ng.separator_within, ', ')
        order by c.scn_order, c.cn_order, c.notation_code
      ) as tokens
    from combined c
    join core.notation_group ng on ng.id = c.group_id
    left join core.notation_group_rendering ngr
      on ngr.group_id = ng.id
     and ngr.is_active is true
    group by
      ng.id,
      ng.display_order,
      ng.separator_before,
      ng.separator_within,
      ngr.display_order,
      ngr.separator_before,
      ngr.separator_within,
      ngr.prefix,
      ngr.suffix
    order by coalesce(ngr.display_order, ng.display_order), ng.id
  loop
    v_chunk := v_grp.grp_prefix || v_grp.tokens || v_grp.grp_suffix;
    if v_first then
      v_preview := v_chunk;
      v_first := false;
    else
      v_preview := v_preview || v_grp.sep_before || v_chunk;
    end if;
  end loop;

  return jsonb_build_object(
    'currentString', v_current,
    'previewString', nullif(btrim(v_preview), ''),
    'advisories', private.ship_notation_advisories(p_ship_id)
  );
end;
$$;

CREATE OR REPLACE FUNCTION survey_cycle_harmonise_apply(
    p_ship_id uuid,
    p_target_expiry_date date,
    p_include_class boolean DEFAULT true,
    p_basis_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_flag core.flag;
  v_unaligned_cnt int := 0;
  v_start date;
  v_anniv_m smallint;
  v_anniv_d smallint;
  v_hssc_cycle_id uuid;
  v_class_cycle_id uuid;
  v_recomputed int := 0;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager', 'int_compliance']);
  perform private.assert_authority('fleet.survey_audit.create');

  if p_target_expiry_date is null then
    raise exception 'target_expiry_date_required' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  select * into v_flag from core.flag where code = v_ship.flag_code;
  if coalesce(v_flag.is_hssc, false) is not true then
    raise exception 'flag_not_hssc: flag % has not implemented the HSSC scheme', v_ship.flag_code
      using errcode = '22023';
  end if;

  -- V4 / E-04: Refuse to silently move windows for certificates whose actual expiry_date is not yet aligned
  select count(distinct c.id)::int into v_unaligned_cnt
    from fleet.certificate c
   where c.ship_id = p_ship_id
     and c.is_active is true
     and c.status = 'V'
     and (
       c.internal_category = 'ST'
       or (p_include_class is true and c.internal_category = 'CL')
     )
     and coalesce(c.cert_code, '') not in ('DOC', 'SMC', 'ISSC', 'MLC', 'ISMC', 'ISPSC', 'MLCC')
     and c.expiry_date is distinct from p_target_expiry_date;

  if v_unaligned_cnt > 0 then
    raise exception 'certificate_not_harmonised: % statutory survey(s) belong to certificates whose expiry_date does not match %; issue/shorten certificates first',
      v_unaligned_cnt, p_target_expiry_date
      using errcode = '22023';
  end if;

  v_start := (p_target_expiry_date - interval '5 years')::date;
  v_anniv_m := extract(month from p_target_expiry_date)::smallint;
  v_anniv_d := extract(day from p_target_expiry_date)::smallint;

  perform private.set_change_context(coalesce(nullif(btrim(p_basis_note), ''), 'HSSC survey cycle harmonisation'));

  update fleet.survey_cycle
     set status = 'superseded',
         updated_by = private.uid()
   where ship_id = p_ship_id
     and status = 'active'
     and cycle_kind in ('hssc', 'certificate')
     and (certificate_id is null or certificate_id in (
       select c.id from fleet.certificate c
        where c.ship_id = p_ship_id and c.is_active is true and c.expiry_date = p_target_expiry_date
     ));

  insert into fleet.survey_cycle (
    ship_id, cycle_kind, anniversary_month, anniversary_day,
    cycle_start_date, cycle_expiry_date, status, is_provisional, basis_note,
    created_by, updated_by
  ) values (
    p_ship_id, 'hssc', v_anniv_m, v_anniv_d,
    v_start, p_target_expiry_date, 'active', false,
    coalesce(nullif(btrim(p_basis_note), ''), 'Harmonised under IMO Res. A.1207(34)'),
    private.uid(), private.uid()
  ) returning id into v_hssc_cycle_id;

  update fleet.survey_audit sa
     set survey_cycle_id = v_hssc_cycle_id,
         updated_by = private.uid()
    from core.survey_audit_catalog sac
   where sa.ship_id = p_ship_id
     and sa.is_active is true
     and sa.survey_catalog_id = sac.id
     and sac.is_statutory is true
     and sac.item_kind = 'survey';

  if p_include_class is true then
    select id into v_class_cycle_id
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = 'class'
       and status = 'active'
     limit 1;

    if v_class_cycle_id is not null then
      update fleet.survey_cycle
         set anniversary_month = v_anniv_m,
             anniversary_day = v_anniv_d,
             cycle_start_date = v_start,
             cycle_expiry_date = p_target_expiry_date,
             harmonised_with_id = v_hssc_cycle_id,
             is_provisional = false,
             basis_note = 'Harmonised with HSSC cycle',
             updated_by = private.uid()
       where id = v_class_cycle_id;
    else
      insert into fleet.survey_cycle (
        ship_id, cycle_kind, anniversary_month, anniversary_day,
        cycle_start_date, cycle_expiry_date, harmonised_with_id, status, is_provisional, basis_note,
        created_by, updated_by
      ) values (
        p_ship_id, 'class', v_anniv_m, v_anniv_d,
        v_start, p_target_expiry_date, v_hssc_cycle_id, 'active', false, 'Harmonised with HSSC cycle',
        private.uid(), private.uid()
      ) returning id into v_class_cycle_id;
    end if;
  end if;

  v_recomputed := private.recompute_cycle_survey_windows(v_hssc_cycle_id, p_include_class);

  perform private.record_survey_schedule_event(
    p_ship_id,
    'cycle_rebased',
    v_hssc_cycle_id,
    null,
    'HSSC Res. A.1207(34) Harmonisation',
    null,
    jsonb_build_object(
      'hssc_cycle_id', v_hssc_cycle_id,
      'class_cycle_id', v_class_cycle_id,
      'target_expiry_date', p_target_expiry_date,
      'recomputed_surveys', v_recomputed
    )
  );

  return jsonb_build_object(
    'shipId', p_ship_id,
    'hsscCycleId', v_hssc_cycle_id,
    'classCycleId', v_class_cycle_id,
    'targetExpiryDate', p_target_expiry_date,
    'recomputedCount', v_recomputed
  );
end;
$$;

CREATE OR REPLACE FUNCTION survey_extension_grant(
    p_survey_audit_id uuid,
    p_extension_until date,
    p_extension_basis text,
    p_authorisation_document_id uuid DEFAULT NULL,
    p_reason text DEFAULT NULL,
    p_force_majeure_override boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sa fleet.survey_audit;
  v_ship fleet.ship;
  v_cat core.survey_audit_catalog;
  v_cycle fleet.survey_cycle;
  v_doc core.document;
  v_latest_scan text;
  v_basis text := nullif(btrim(p_extension_basis), '');
  v_reason text := nullif(btrim(p_reason), '');
  v_base_end date;
  v_max_until date;
  v_legal_label text;
  v_before jsonb;
begin
  -- V8: Dedicated extension authority restricted to HO Manager / Compliance (MTS)
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
  perform private.assert_authority('fleet.survey_extension.grant');

  if p_extension_until is null then
    raise exception 'extension_until_required' using errcode = '22023';
  end if;
  if v_basis is null or v_basis not in ('solas_i_14_e', 'solas_i_14_f', 'class_postponement', 'iacs_ur_z21', 'force_majeure_class') then
    raise exception 'invalid_extension_basis' using errcode = '22023';
  end if;

  select * into v_sa from fleet.survey_audit where id = p_survey_audit_id for update;
  if not found then
    raise exception 'survey_audit_not_found' using errcode = 'P0002';
  end if;
  if v_sa.is_active is not true or v_sa.completed_for_cycle is true then
    raise exception 'survey_obligation_not_open' using errcode = '22023';
  end if;

  if v_sa.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_sa.ship_id;
    if found then
      perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);
    end if;
  end if;

  if v_sa.survey_catalog_id is not null then
    select * into v_cat from core.survey_audit_catalog where id = v_sa.survey_catalog_id;
  end if;
  if v_sa.survey_cycle_id is not null then
    select * into v_cycle from fleet.survey_cycle where id = v_sa.survey_cycle_id;
  end if;

  -- V7: Map extension bases strictly to SOLAS I/14(e)/(f), IACS UR Z21 (tailshaft), and MMS Rules Pt.1 Ch.3
  if v_basis in ('solas_i_14_e', 'solas_i_14_f') then
    if coalesce(v_sa.obligation_kind, '') not in ('renewal', 'audit_renewal') then
      raise exception 'solas_extension_renewal_only: % applies only to renewal/certificate validity', v_basis
        using errcode = '22023';
    end if;
    v_base_end := coalesce(v_cycle.cycle_expiry_date, v_sa.window_to, v_sa.due_date, current_date);
    if v_basis = 'solas_i_14_f' then
      v_max_until := (v_base_end + interval '1 month')::date;
      v_legal_label := 'SOLAS I/14(f)';
    else
      v_max_until := (v_base_end + interval '3 months')::date;
      v_legal_label := 'SOLAS I/14(e)';
    end if;
  elsif v_basis = 'iacs_ur_z21' then
    if coalesce(v_sa.obligation_kind, '') <> 'tailshaft' then
      raise exception 'iacs_ur_z21_tailshaft_only: IACS UR Z21 applies only to tailshaft/screwshaft surveys'
        using errcode = '22023';
    end if;
    v_base_end := coalesce(v_sa.window_to, v_sa.due_date, current_date);
    -- IACS UR Z21: 3 months standard, up to 12 months with documented oil-lubricated / condition monitoring evidence
    v_max_until := case
      when p_authorisation_document_id is not null then (v_base_end + interval '12 months')::date
      else (v_base_end + interval '3 months')::date
    end;
    v_legal_label := 'IACS UR Z21';
  else
    -- Class postponement (MMS Rules Pt.1 Ch.3): 3-month cap, with HO Compliance / MTS force majeure override
    if coalesce(v_cat.is_statutory, false) is true then
      raise exception 'class_postponement_not_allowed_for_statutory' using errcode = '22023';
    end if;
    v_base_end := coalesce(v_sa.window_to, v_sa.due_date, current_date);
    v_max_until := (v_base_end + interval '3 months')::date;
    if p_force_majeure_override is true or v_basis = 'force_majeure_class' then
      v_basis := 'force_majeure_class';
      if p_authorisation_document_id is null then
        raise exception 'force_majeure_evidence_document_required' using errcode = '22023';
      end if;
      if v_reason is null then
        raise exception 'force_majeure_reason_required' using errcode = '22023';
      end if;
      v_max_until := null; -- Case-by-case HO Compliance / MTS bypass with documented force majeure evidence
      v_legal_label := 'MMS Rules Pt.1 Ch.3 (Force Majeure Bypass)';
    else
      v_legal_label := 'MMS Rules Pt.1 Ch.3';
    end if;
  end if;

  if p_extension_until <= v_base_end then
    raise exception 'extension_until_must_exceed_window_end' using errcode = '22023';
  end if;

  if v_max_until is not null and p_extension_until > v_max_until then
    raise exception 'extension_exceeds_regulatory_cap: max allowed for % is %', v_legal_label, v_max_until
      using errcode = '22023';
  end if;

  -- Statutory extensions require an Administration authorisation document
  if (v_basis in ('solas_i_14_e', 'solas_i_14_f') or coalesce(v_cat.is_statutory, false) is true)
     and p_authorisation_document_id is null then
    raise exception 'extension_authorisation_document_required' using errcode = '22023';
  end if;

  -- V8: Verify authorisation/evidence document is active, linked to this ship or survey_audit, and clean-scanned
  if p_authorisation_document_id is not null then
    select * into v_doc from core.document where id = p_authorisation_document_id;
    if not found then
      raise exception 'authorisation_document_not_found' using errcode = 'P0002';
    end if;
    if v_doc.status <> 'active' then
      raise exception 'authorisation_document_not_active' using errcode = '22023';
    end if;
    if not (
      (v_doc.entity_type = 'ship' and v_doc.entity_id = v_sa.ship_id)
      or (v_doc.entity_type = 'survey_audit' and v_doc.entity_id = v_sa.id)
    ) then
      raise exception 'authorisation_document_entity_mismatch' using errcode = '22023';
    end if;
    if not private.document_latest_version_clean(v_doc.id) then
      raise exception 'authorisation_document_not_clean' using errcode = '22023';
    end if;
  end if;

  v_before := jsonb_build_object(
    'extension_until', v_sa.extension_until,
    'extension_basis', v_sa.extension_basis,
    'extension_document_id', v_sa.extension_document_id,
    'postponement_date', v_sa.postponement_date
  );

  perform private.set_change_context(coalesce(v_reason, format('Granted %s extension', v_legal_label)));

  update fleet.survey_audit
     set extension_until = p_extension_until,
         extension_basis = v_basis,
         extension_document_id = p_authorisation_document_id,
         postponement_date = p_extension_until,
         schedule_status = 'PP',
         updated_by = private.uid()
   where id = p_survey_audit_id;

  if v_sa.ship_id is not null then
    perform private.record_survey_schedule_event(
      v_sa.ship_id,
      'extension_granted',
      v_sa.survey_cycle_id,
      v_sa.id,
      v_legal_label,
      v_before,
      jsonb_build_object(
        'extension_until', p_extension_until,
        'extension_basis', v_basis,
        'extension_document_id', p_authorisation_document_id,
        'force_majeure_override', (v_basis = 'force_majeure_class'),
        'reason', v_reason
      ),
      null,
      null,
      p_authorisation_document_id
    );
  end if;

  perform private.emit_event(
    'fleet.survey_audit.extended',
    'success',
    'survey_audit',
    v_sa.id,
    v_ship.responsible_office_unit_id,
    format('Extended to %s under %s', p_extension_until, v_legal_label),
    jsonb_build_object(
      'extension_until', p_extension_until,
      'extension_basis', v_basis,
      'authorisation_document_id', p_authorisation_document_id,
      'force_majeure_override', (v_basis = 'force_majeure_class')
    )
  );

  return jsonb_build_object(
    'surveyAuditId', v_sa.id,
    'extensionUntil', p_extension_until,
    'extensionBasis', v_basis,
    'legalBasis', v_legal_label,
    'maxAllowedUntil', v_max_until,
    'forceMajeureOverride', (v_basis = 'force_majeure_class')
  );
end;
$$;

CREATE OR REPLACE FUNCTION survey_request_window_check(
    p_ship_id uuid,
    p_survey_audit_ids uuid[],
    p_requested_date date DEFAULT CURRENT_DATE
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_flag_is_hssc boolean := true;
  v_flag_amend_expiry boolean := false;
  v_req_date date := coalesce(p_requested_date, current_date);
  v_items jsonb := '[]'::jsonb;
  v_has_advance boolean := false;
  v_has_overdue boolean := false;
  v_rec record;
  v_eff_end date;
  v_classification text;
  v_warning text;
  v_days_early int;
  v_days_overdue int;
begin
  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if private.active_role() = 'ext_user' then
    if not exists (
      select 1
        from fleet.ship_party sp
       where sp.ship_id = v_ship.id
         and sp.org_id = any(private.my_org_ids())
         and sp.valid @> now()
    ) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif private.active_role() is not null then
    perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);
  end if;

  select coalesce(f.is_hssc, false), coalesce(f.amend_expiry_on_advance, false)
    into v_flag_is_hssc, v_flag_amend_expiry
    from core.flag f
   where f.code = v_ship.flag_code;

  for v_rec in
    select sa.id, sa.description, sa.obligation_kind, sa.due_date, sa.window_from, sa.window_to,
           sa.extension_until, sa.postponement_date
      from fleet.survey_audit sa
     where sa.ship_id = p_ship_id
       and sa.id = any(coalesce(p_survey_audit_ids, array[]::uuid[]))
       and sa.is_active is true
     order by sa.due_date nulls last, sa.description
  loop
    v_eff_end := coalesce(v_rec.extension_until, v_rec.postponement_date, v_rec.window_to, v_rec.due_date);
    v_days_early := null;
    v_days_overdue := null;
    v_warning := null;

    if v_eff_end is not null and v_req_date > v_eff_end then
      v_classification := 'overdue_escalation';
      v_days_overdue := (v_req_date - v_eff_end)::integer;
      v_has_overdue := true;
      v_warning := format(
        'Overdue by %s day(s) past window end %s; statutory certificate may cease to be valid under SOLAS I/14(i).',
        v_days_overdue, v_eff_end
      );
    elsif v_rec.window_from is not null and v_req_date < v_rec.window_from then
      v_classification := 'advance_warning';
      v_days_early := (v_rec.window_from - v_req_date)::integer;
      v_has_advance := true;
      if v_rec.obligation_kind in ('renewal', 'audit_renewal') then
        v_warning := format(
          'Requested %s day(s) before renewal window (%s); completing >3 months early resets 5-year expiry to completion date under SOLAS I/14(b)(iii).',
          v_days_early, v_rec.window_from
        );
      else
        v_warning := format(
          'Requested %s day(s) before window (%s); completing in advance requires amending the anniversary date under SOLAS I/14(h)(i)-(ii)%s (expiry may remain unchanged with additional surveys per I/14(h)(iii)).',
          v_days_early, v_rec.window_from,
          case when v_flag_amend_expiry then ' (flag also amends expiry)' else '' end
        );
      end if;
    elsif coalesce(v_rec.extension_until, v_rec.postponement_date) is not null
          and v_rec.window_to is not null and v_req_date > v_rec.window_to then
      v_classification := 'extended';
    elsif v_rec.due_date is not null and v_req_date >= v_rec.due_date then
      v_classification := 'due';
    else
      v_classification := 'in_window';
    end if;

    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'surveyAuditId', v_rec.id,
      'description', v_rec.description,
      'obligationKind', v_rec.obligation_kind,
      'dueDate', v_rec.due_date,
      'windowFrom', v_rec.window_from,
      'windowTo', v_rec.window_to,
      'classification', v_classification,
      'daysEarly', v_days_early,
      'daysOverdue', v_days_overdue,
      'warning', v_warning
    ));
  end loop;

  return jsonb_build_object(
    'shipId', p_ship_id,
    'requestedDate', v_req_date,
    'flagIsHssc', v_flag_is_hssc,
    'flagAmendExpiryOnAdvance', v_flag_amend_expiry,
    'hasAdvanceWarnings', v_has_advance,
    'hasOverdueEscalations', v_has_overdue,
    'items', v_items
  );
end;
$$;

CREATE OR REPLACE FUNCTION training_module_examine(
    p_enrollment_id uuid,
    p_exam_date date,
    p_exam_score numeric,
    p_exam_method text DEFAULT 'written',
    p_passed boolean DEFAULT true,
    p_remarks text DEFAULT NULL,
    p_short_term_eval_notes text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_enr qual.staff_module_enrollment;
  v_mod qual.training_module;
  v_is_trainer boolean := false;
  v_incomplete_courses int := 0;
  v_missing_prereqs text;
  v_new_status text;
begin
  select * into v_enr from qual.staff_module_enrollment where id = p_enrollment_id for update;
  if not found then
    raise exception 'module_enrollment_not_found' using errcode = 'P0002';
  end if;

  select * into v_mod from qual.training_module where code = v_enr.module_code;
  if v_mod.module_type <> 'T' then
    raise exception 'module_is_not_theoretical' using errcode = '22023';
  end if;

  if v_uid = v_enr.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if v_enr.plan_id is not null and exists (
    select 1 from qual.training_plan tp where tp.id = v_enr.plan_id and tp.status in ('draft', 'pending_approval', 'rejected', 'cancelled')
  ) then
    raise exception 'training_plan_not_approved' using errcode = '22023';
  end if;

  select coalesce(cp.is_authorized_trainer, false) into v_is_trainer
    from qual.staff_competency_profile cp
   where cp.user_id = v_uid;

  if v_role not in ('int_training', 'int_compliance') and not coalesce(v_is_trainer, false) then
    raise exception 'trainer_authority_required' using errcode = '42501';
  end if;

  if p_passed is null then
    raise exception 'exam_passed_flag_required' using errcode = '22023';
  end if;

  if p_passed is true then
    -- RO Code Appendix 2 & IACS PR 7: enforce strict prerequisite modules before examination
    select string_agg(d.prerequisite_module_code, ', ' order by d.prerequisite_module_code)
      into v_missing_prereqs
      from qual.training_module_dependency d
     where d.module_code = v_enr.module_code
       and d.dependency_kind = 'strict'
       and not exists (
         select 1
           from qual.staff_module_enrollment pe
          where pe.user_id = v_enr.user_id
            and pe.module_code = d.prerequisite_module_code
            and pe.status in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')
       );

    if v_missing_prereqs is not null then
      raise exception 'prerequisite_module_incomplete: %', v_missing_prereqs using errcode = '22023';
    end if;

    select count(*)::int into v_incomplete_courses
      from qual.staff_course_enrollment sce
     where sce.plan_id = v_enr.plan_id
       and sce.user_id = v_enr.user_id
       and sce.module_code = v_enr.module_code
       and sce.status <> 'completed'
       and sce.status <> 'waived';

    if v_incomplete_courses > 0 then
      raise exception 'mandatory_courses_incomplete: %', v_incomplete_courses using errcode = '22023';
    end if;

    if p_exam_score is null then
      raise exception 'exam_score_required' using errcode = '22023';
    end if;
    if p_exam_score < v_mod.min_exam_score then
      raise exception 'exam_score_below_pass_threshold' using errcode = '22023';
    end if;
    v_new_status := 'examined_passed';
  else
    v_new_status := 'failed';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_remarks), ''), 'T-module examined'));

  update qual.staff_module_enrollment
     set status = v_new_status,
         exam_date = coalesce(p_exam_date, current_date),
         exam_score = p_exam_score,
         exam_method = coalesce(p_exam_method, 'written'),
         examined_by = v_uid,
         examined_at = now(),
         exam_remarks = nullif(trim(coalesce(p_remarks, '')), ''),
         short_term_eval_notes = coalesce(nullif(trim(coalesce(p_short_term_eval_notes, '')), ''), short_term_eval_notes)
   where id = p_enrollment_id;

  perform qual.refresh_training_plan_targets(v_enr.plan_id);

  perform private.emit_event(
    'qual.module.examined', 'success', 'staff_module_enrollment', p_enrollment_id, null,
    coalesce(nullif(trim(p_remarks), ''), 'Theoretical module examined'),
    jsonb_build_object(
      'user_id', v_enr.user_id,
      'module_code', v_enr.module_code,
      'exam_score', p_exam_score,
      'status', v_new_status
    )
  );

  return v_new_status;
end;
$$;

CREATE OR REPLACE FUNCTION training_plan_create(
    p_user_id uuid,
    p_title text,
    p_plan_kind text DEFAULT 'onboarding',
    p_targets jsonb DEFAULT '[]',
    p_target_completion_date date DEFAULT NULL,
    p_assigned_tutor_id uuid DEFAULT NULL,
    p_notes text DEFAULT NULL,
    p_require_approval boolean DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_target_unit uuid;
  v_plan_id uuid;
  v_item jsonb;
  v_row_code text;
  v_col_code text;
  v_target_level text;
  v_row_codes text[] := '{}';
  v_mod record;
  v_course record;
  v_existing_rec_id uuid;
  v_enrolled_modules int := 0;
  v_enrolled_courses int := 0;
  v_grace_months int := 3;
begin
  if v_role not in ('int_training', 'int_compliance', 'int_manager') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if p_user_id = v_uid then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if p_title is null or length(trim(p_title)) < 3 then
    raise exception 'title_required' using errcode = '22023';
  end if;

  if jsonb_typeof(p_targets) <> 'array' or jsonb_array_length(p_targets) = 0 then
    raise exception 'targets_required' using errcode = '22023';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = p_user_id and sp.valid @> now()
   limit 1;

  if v_role = 'int_manager' and v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  end if;

  select coalesce(cp.grace_period_months, 3) into v_grace_months
    from qual.staff_competency_profile cp
   where cp.user_id = p_user_id;

  perform private.set_change_context('Training plan created: ' || trim(p_title));

  insert into qual.training_plan (
    user_id, title, plan_kind, status, target_completion_date,
    assigned_tutor_id, prepared_by, approved_by, approved_at, notes
  ) values (
    p_user_id, trim(p_title), coalesce(p_plan_kind, 'onboarding'),
    case when coalesce(p_require_approval, true) then 'pending_approval' else 'active' end,
    p_target_completion_date, p_assigned_tutor_id,
    v_uid, null, null, nullif(trim(coalesce(p_notes, '')), '')
  )
  returning id into v_plan_id;

  for v_item in select * from jsonb_array_elements(p_targets) loop
    v_row_code := upper(trim(coalesce(v_item->>'row_code', '')));
    v_col_code := upper(trim(coalesce(v_item->>'col_code', '')));
    v_target_level := upper(trim(coalesce(v_item->>'target_level', 'Q')));

    if v_row_code = '' or v_col_code = '' then
      raise exception 'invalid_target_cell' using errcode = '22023';
    end if;

    insert into qual.training_plan_target (plan_id, row_code, col_code, target_level, status)
    values (v_plan_id, v_row_code, v_col_code, v_target_level, 'in_progress')
    on conflict (plan_id, row_code, col_code) do nothing;

    if not (v_row_code = any(v_row_codes)) then
      v_row_codes := array_append(v_row_codes, v_row_code);
    end if;
  end loop;

  for v_mod in
    with recursive direct_mods(code) as (
      select distinct m.code
        from qual.training_module m
       where m.active
         and (
           (coalesce(p_plan_kind, 'onboarding') = 'onboarding' and m.is_general)
           or exists (
             select 1
               from qual.training_plan_target t
               join qual.matrix_row_module_map mm
                 on mm.row_code = t.row_code
                and mm.col_code in ('*', t.col_code)
              where t.plan_id = v_plan_id
                and mm.module_code = m.code
           )
         )
    ),
    transitive_mods(code) as (
      select code from direct_mods
      union
      select d.prerequisite_module_code
        from qual.training_module_dependency d
        join transitive_mods tm on tm.code = d.module_code
        join qual.training_module pm on pm.code = d.prerequisite_module_code and pm.active
       where d.dependency_kind = 'strict'
    )
    select distinct m.code, m.module_type,
      exists (
        select 1
          from qual.staff_module_enrollment prev
         where prev.user_id = p_user_id
           and prev.module_code = m.code
           and prev.status in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')
      ) as already_completed
      from transitive_mods tm
      join qual.training_module m on m.code = tm.code
     order by m.module_type desc, m.code
  loop
    insert into qual.staff_module_enrollment (
      plan_id, user_id, module_code, status, exemption_reason
    ) values (
      v_plan_id, p_user_id, v_mod.code,
      case when v_mod.already_completed then 'exempted_prior_ro' else 'enrolled' end,
      case when v_mod.already_completed then 'Carried forward from prior completed module record' else null end
    )
    on conflict do nothing;
    v_enrolled_modules := v_enrolled_modules + 1;

    if v_mod.already_completed then
      continue;
    end if;

    for v_course in
      select mc.course_code, tc.id as course_id
        from qual.module_course_map mc
        join qual.training_course tc on tc.code = mc.course_code and tc.active is true
       where mc.module_code = v_mod.code
    loop
      select str.id into v_existing_rec_id
        from qual.staff_training_record str
       where str.user_id = p_user_id
         and str.course_id = v_course.course_id
         and str.status = 'verified'
         and (str.valid_until is null or str.valid_until >= current_date)
       order by str.completed_on desc
       limit 1;

      insert into qual.staff_course_enrollment (
        user_id, course_code, plan_id, module_code, enrollment_reason,
        due_date, grace_until, status, completed_record_id, completed_at, enrolled_by
      ) values (
        p_user_id, v_course.course_code, v_plan_id, v_mod.code, 'training_plan',
        p_target_completion_date,
        case when p_target_completion_date is not null then (p_target_completion_date + make_interval(months => coalesce(v_grace_months, 3)))::date else null end,
        case when v_existing_rec_id is not null then 'completed' else 'enrolled' end,
        v_existing_rec_id,
        case when v_existing_rec_id is not null then now() else null end,
        v_uid
      );
      v_enrolled_courses := v_enrolled_courses + 1;
    end loop;
  end loop;

  perform private.emit_event(
    'qual.training_plan.created', 'success', 'training_plan', v_plan_id, v_target_unit,
    trim(p_title),
    jsonb_build_object(
      'user_id', p_user_id,
      'plan_kind', coalesce(p_plan_kind, 'onboarding'),
      'target_count', jsonb_array_length(p_targets),
      'enrolled_modules', v_enrolled_modules,
      'enrolled_courses', v_enrolled_courses
    )
  );

  return jsonb_build_object(
    'plan_id', v_plan_id,
    'enrolled_modules', v_enrolled_modules,
    'enrolled_courses', v_enrolled_courses
  );
end;
$$;

CREATE OR REPLACE FUNCTION training_plan_grant_target(
    p_target_id uuid,
    p_reason text DEFAULT 'Training plan T and P modules completed'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_target qual.training_plan_target;
  v_plan qual.training_plan;
  v_row qual.matrix_row;
  v_incomplete int := 0;
  v_is_exclusive boolean := true;
  v_valid_until timestamptz;
  v_entry_id uuid;
begin
  if v_role not in ('int_training', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select * into v_target from qual.training_plan_target where id = p_target_id for update;
  if not found then
    raise exception 'training_plan_target_not_found' using errcode = 'P0002';
  end if;

  select * into v_plan from qual.training_plan where id = v_target.plan_id for update;
  if v_plan.status in ('draft', 'pending_approval', 'rejected', 'cancelled') then
    raise exception 'training_plan_not_approved' using errcode = '22023';
  end if;
  if v_uid = v_plan.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;
  if v_target.status <> 'recommended' or v_target.recommended_by is null then
    raise exception 'target_recommendation_required' using errcode = '22023';
  end if;
  if v_uid = v_target.recommended_by then
    raise exception 'four_eyes_violation: approver must differ from recommender' using errcode = '42501';
  end if;

  select * into v_row from qual.matrix_row where code = v_target.row_code;

  select coalesce(cp.is_exclusive, true) into v_is_exclusive
    from qual.staff_competency_profile cp
   where cp.user_id = v_plan.user_id;

  if v_row.section = 'statutory' and not coalesce(v_is_exclusive, true) and v_role <> 'int_compliance' then
    raise exception 'exclusive_surveyor_required_for_statutory' using errcode = '22023';
  end if;

  select count(*)::int into v_incomplete
    from qual.staff_module_enrollment e
    join qual.training_module m on m.code = e.module_code
   where e.plan_id = v_plan.id
     and (
       m.is_general
       or exists (
         select 1 from qual.matrix_row_module_map mm
          where mm.row_code = v_target.row_code
            and mm.module_code = e.module_code
       )
     )
     and e.status not in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro');

  if v_incomplete > 0 then
    raise exception 'required_modules_incomplete: %', v_incomplete using errcode = '22023';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Training plan target granted'));

  update qual.staff_matrix_entry e
     set status = 'revoked',
         valid = tstzrange(lower(e.valid), now(), '[)'),
         revoked_at = now(),
         revoked_by = v_uid,
         revoke_reason = 'Superseded by training plan grant'
   where e.user_id = v_plan.user_id
     and e.row_code = v_target.row_code
     and e.col_code = v_target.col_code
     and e.revoked_at is null
     and e.valid @> now();

  v_valid_until := case
    when v_row.reverification_months is not null then now() + make_interval(months => v_row.reverification_months)
    else null
  end;

  insert into qual.staff_matrix_entry (
    user_id, row_code, col_code, level, status, valid,
    basis_type, evidence_note, granted_by, grant_reason, training_plan_id
  ) values (
    v_plan.user_id, v_target.row_code, v_target.col_code, v_target.target_level, 'active',
    tstzrange(now(), v_valid_until, '[)'),
    'training_and_practical',
    'Completed training plan: ' || v_plan.title,
    v_uid,
    coalesce(nullif(trim(p_reason), ''), 'Training plan T and P modules completed'),
    v_plan.id
  )
  returning id into v_entry_id;

  update qual.training_plan_target
     set status = 'granted',
         granted_at = now(),
         granted_by = v_uid
   where id = p_target_id;

  if not exists (
    select 1 from qual.training_plan_target t
     where t.plan_id = v_plan.id and t.status <> 'granted'
  ) then
    update qual.training_plan
       set status = 'completed',
           completed_at = now()
     where id = v_plan.id;
  end if;

  perform private.emit_event(
    'qual.training_plan.target_granted', 'success', 'staff_matrix_entry', v_entry_id, null,
    coalesce(nullif(trim(p_reason), ''), 'Training plan target granted'),
    jsonb_build_object(
      'plan_id', v_plan.id,
      'user_id', v_plan.user_id,
      'row_code', v_target.row_code,
      'col_code', v_target.col_code,
      'level', v_target.target_level
    )
  );

  return v_entry_id;
end;
$$;
