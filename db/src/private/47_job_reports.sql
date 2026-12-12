-- ADR-0039: Survey Job Reporting Workflow — Private Helpers, Completeness Checks,
-- Content Hashing/Snapshotting, and Atomic Release Posting.

create function private.can_read_job(p_job_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_office uuid;
  v_handling uuid;
  v_offices uuid[];
begin
  select j.office_unit_id, j.handling_unit_id
    into v_office, v_handling
    from survey.job j
   where j.id = p_job_id;

  if not found then
    return false;
  end if;

  v_offices := private.my_handling_offices();
  return v_office = any (v_offices)
      or (v_handling is not null and v_handling = any (v_offices));
end;
$$;

create function private.job_review_append_only()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'job_review_append_only' using errcode = '42501';
end;
$$;

create function private.job_report_event_append_only()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'job_report_event_append_only' using errcode = '42501';
end;
$$;

create function private.resolve_report_workflow_type(p_job_id uuid)
returns varchar
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_has_statutory boolean := false;
  v_has_periodical boolean := false;
  v_line_count integer := 0;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.report_workflow_type_code is not null then
    return v_job.report_workflow_type_code;
  end if;

  if v_job.job_type = 'audit' then
    return 'audit';
  elsif v_job.job_type = 'newbuilding' then
    return 'newbuilding_progress';
  elsif v_job.job_type = 'mc_testing' then
    return 'mc_testing';
  elsif v_job.job_type = 'pac' then
    return 'pac';
  elsif v_job.job_type = 'manual_support' then
    return null;
  end if;

  select
    count(*)::int,
    coalesce(bool_or(coalesce(sac.is_statutory, false)), false),
    coalesce(bool_or(coalesce(sac.is_periodical, false)), false)
  into v_line_count, v_has_statutory, v_has_periodical
  from survey.survey_line sl
  left join core.survey_audit_catalog sac on sac.id = sl.survey_catalog_id
  where sl.job_id = p_job_id;

  if v_has_statutory then
    return 'statutory';
  elsif v_has_periodical or v_line_count > 0 then
    return 'class_periodical';
  else
    return 'occasional_damage';
  end if;
end;
$$;

create function private.assert_report_editable(p_job_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
     and status in ('draft', 'countersign_pending', 'under_review', 'approved')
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
  ) into v_is_participant;

  if v_uid <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and not v_is_participant
     and v_role not in ('int_manager') then
    raise exception 'insufficient_privilege: only lead, participant, or manager may edit draft report' using errcode = '42501';
  end if;

  return v_report.id;
end;
$$;


create function private.assert_job_scope_editable(p_job_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
       and status in ('draft', 'countersign_pending', 'under_review', 'approved')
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
  ) into v_is_participant;

  if v_uid <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and not v_is_participant
     and v_role not in ('int_manager', 'int_coordinator') then
    raise exception 'insufficient_privilege: only lead, participant, coordinator, or manager may edit job survey scope' using errcode = '42501';
  end if;

  return v_job.org_id;
end;
$$;

create function private.report_content_hash(p_job_id uuid)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_canonical jsonb;
begin
  v_canonical := jsonb_build_object(
    'survey_lines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sl.id,
        'survey_audit_id', sl.survey_audit_id,
        'survey_catalog_id', sl.survey_catalog_id,
        'description', sl.description,
        'execution_status', sl.execution_status,
        'next_due_date', sl.next_due_date,
        'postponement_date', sl.postponement_date,
        'range_from_date', sl.range_from_date,
        'range_to_date', sl.range_to_date,
        'credit_periodical', sl.credit_periodical
      ) order by sl.id)
      from survey.survey_line sl
      where sl.job_id = p_job_id
    ), '[]'::jsonb),
    'checklist_entries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ce.id,
        'survey_line_id', ce.survey_line_id,
        'item_id', ce.item_id,
        'ship_breakdown_node_id', ce.ship_breakdown_node_id,
        'result', ce.result,
        'metadata', ce.metadata,
        'particulars', coalesce((
          select jsonb_agg(jsonb_build_object(
            'attr_key', cep.attr_key,
            'attr_result', cep.attr_result,
            'ship_breakdown_node_id', cep.ship_breakdown_node_id
          ) order by cep.sort_order, cep.id)
          from survey.checklist_entry_particular cep
          where cep.checklist_entry_id = ce.id
        ), '[]'::jsonb)
      ) order by ce.id)
      from survey.checklist_entry ce
      where ce.job_id = p_job_id
    ), '[]'::jsonb),
    'finding_lines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', fl.id,
        'finding_comment_id', fl.finding_comment_id,
        'finding_type', fl.finding_type,
        'is_private', fl.is_private,
        'due_date', fl.due_date,
        'status', fl.status,
        'postponed_due_date', fl.postponed_due_date,
        'subject', fl.subject,
        'body', fl.body,
        'regulatory_reference', fl.regulatory_reference,
        'severity', fl.severity,
        'ship_breakdown_node_id', fl.ship_breakdown_node_id,
        'issued_onboard_at', fl.issued_onboard_at
      ) order by fl.id)
      from survey.finding_line fl
      where fl.job_id = p_job_id
    ), '[]'::jsonb),
    'certificate_lines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', cl.id,
        'certificate_no', cl.certificate_no,
        'ref_certificate_id', cl.ref_certificate_id,
        'action_code', cl.action_code,
        'cert_code', cl.cert_code,
        'validity_type', cl.validity_type,
        'category', cl.category,
        'internal_category', cl.internal_category,
        'description', cl.description,
        'expiry_date', cl.expiry_date,
        'extended_date', cl.extended_date,
        'issued_onboard_at', cl.issued_onboard_at
      ) order by cl.id)
      from survey.certificate_line cl
      where cl.job_id = p_job_id
    ), '[]'::jsonb)
  );

  return encode(sha256(convert_to(v_canonical::text, 'UTF8')), 'hex');
end;
$$;

create function private.report_build_snapshot(p_job_id uuid, p_job_report_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_ship fleet.ship;
begin
  select * into v_report from survey.job_report where id = p_job_report_id;
  select * into v_job from survey.job where id = p_job_id;
  if v_job.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_job.ship_id;
  end if;

  return jsonb_build_object(
    'reportId', p_job_report_id,
    'jobId', p_job_id,
    'revisionNo', v_report.revision_no,
    'workflowTypeCode', v_report.workflow_type_code,
    'jobType', v_job.job_type,
    'shipId', v_job.ship_id,
    'shipName', v_ship.name,
    'shipImoNumber', v_ship.imo_number,
    'location', v_job.location,
    'description', v_job.description,
    'amendmentReasonCode', v_report.amendment_reason_code,
    'amendmentReasonText', v_report.amendment_reason_text,
    'lastAttendanceDate', v_report.last_attendance_date,
    'surveyLines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sl.id,
        'surveyAuditId', sl.survey_audit_id,
        'surveyCatalogId', sl.survey_catalog_id,
        'description', sl.description,
        'executionStatus', sl.execution_status,
        'nextDueDate', sl.next_due_date,
        'postponementDate', sl.postponement_date,
        'rangeFromDate', sl.range_from_date,
        'rangeToDate', sl.range_to_date,
        'creditPeriodical', sl.credit_periodical
      ) order by sl.created_at, sl.id)
      from survey.survey_line sl
      where sl.job_id = p_job_id
    ), '[]'::jsonb),
    'checklistEntries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ce.id,
        'surveyLineId', ce.survey_line_id,
        'itemId', ce.item_id,
        'itemCode', ci.code,
        'itemContent', ci.content,
        'sectionCode', cs.code,
        'sectionTitle', cs.title,
        'shipBreakdownNodeId', ce.ship_breakdown_node_id,
        'breakdownNodeCode', sbn.code,
        'breakdownNodeName', sbn.name,
        'result', ce.result,
        'metadata', ce.metadata,
        'particulars', coalesce((
          select jsonb_agg(jsonb_build_object(
            'attrKey', cep.attr_key,
            'attrTitle', cep.attr_title,
            'unit', cep.unit,
            'attrResult', cep.attr_result
          ) order by cep.sort_order, cep.id)
          from survey.checklist_entry_particular cep
          where cep.checklist_entry_id = ce.id
        ), '[]'::jsonb)
      ) order by cs.section_number nulls last, ci.sort_order nulls last, ce.id)
      from survey.checklist_entry ce
      left join core.checklist_item ci on ci.id = ce.item_id
      left join core.checklist_section cs on cs.id = ci.section_id
      left join fleet.ship_breakdown_node sbn on sbn.id = ce.ship_breakdown_node_id
      where ce.job_id = p_job_id
    ), '[]'::jsonb),
    'findings', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', fl.id,
        'findingCommentId', fl.finding_comment_id,
        'findingType', fl.finding_type,
        'isPrivate', fl.is_private,
        'status', fl.status,
        'severity', fl.severity,
        'dueDate', fl.due_date,
        'postponedDueDate', fl.postponed_due_date,
        'subject', fl.subject,
        'body', fl.body,
        'regulatoryReference', fl.regulatory_reference,
        'shipBreakdownNodeId', fl.ship_breakdown_node_id,
        'issuedOnboardAt', fl.issued_onboard_at
      ) order by fl.created_at, fl.id)
      from survey.finding_line fl
      where fl.job_id = p_job_id
    ), '[]'::jsonb),
    'publicFindings', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', fl.id,
        'findingCommentId', fl.finding_comment_id,
        'findingType', fl.finding_type,
        'status', fl.status,
        'severity', fl.severity,
        'dueDate', fl.due_date,
        'postponedDueDate', fl.postponed_due_date,
        'subject', fl.subject,
        'body', fl.body,
        'regulatoryReference', fl.regulatory_reference,
        'issuedOnboardAt', fl.issued_onboard_at
      ) order by fl.created_at, fl.id)
      from survey.finding_line fl
      where fl.job_id = p_job_id
        and fl.is_private is false
    ), '[]'::jsonb),
    'certificateLines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', cl.id,
        'certificateNo', cl.certificate_no,
        'refCertificateId', cl.ref_certificate_id,
        'actionCode', cl.action_code,
        'certCode', cl.cert_code,
        'validityType', cl.validity_type,
        'category', cl.category,
        'description', cl.description,
        'expiryDate', cl.expiry_date,
        'extendedDate', cl.extended_date,
        'issuedOnboardAt', cl.issued_onboard_at
      ) order by cl.created_at, cl.id)
      from survey.certificate_line cl
      where cl.job_id = p_job_id
    ), '[]'::jsonb),
    'attendance', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', a.id,
        'attendedFrom', a.attended_from,
        'attendedTo', a.attended_to,
        'attendanceMode', a.attendance_mode,
        'portCode', a.port_code,
        'locationDetail', a.location_detail
      ) order by a.attended_from)
      from survey.attendance_record a
      where a.job_id = p_job_id
    ), '[]'::jsonb)
  );
end;
$$;

create function private.report_requires_countersign(p_job_report_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_wf core.report_workflow_type;
  v_has_release boolean := false;
begin
  select * into v_report from survey.job_report where id = p_job_report_id;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;

  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;

  if v_wf.countersign_policy = 'never' then
    return false;
  elsif v_wf.countersign_policy = 'always' then
    return true;
  else
    -- 'if_lead_lacks_release'
    v_has_release := private.user_has_active_qualification(v_report.prepared_by, v_wf.release_action_code);
    return not v_has_release;
  end if;
end;
$$;

create function private.report_completeness_issues(p_job_report_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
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
        join core.document_version dv on dv.document_id = d.id
       where d.entity_type in ('survey_job', 'job_report')
         and d.entity_id in (v_job.id, v_report.id)
         and d.doc_type = v_req.doc_type
         and d.status = 'active'
         and dv.scan_status = 'clean'
    ) then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'required_document_missing',
        'docType', v_req.doc_type,
        'message', format('Clean required document missing: %s (%s).', v_req.description, v_req.doc_type)
      ));
    end if;
  end loop;

  return v_issues;
end;
$$;

create function private.assert_report_complete(p_job_report_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_issues jsonb;
begin
  v_issues := private.report_completeness_issues(p_job_report_id);
  if jsonb_array_length(v_issues) > 0 then
    raise exception 'report_incomplete'
      using errcode = '22023',
            detail = v_issues::text;
  end if;
end;
$$;

create function private.finding_comment_apply_close(
  p_finding_id uuid,
  p_closing_job_id uuid,
  p_reason text,
  p_evidence_doc_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_fc fleet.finding_comment;
  v_job survey.job;
begin
  select * into v_fc from fleet.finding_comment where id = p_finding_id for update;
  if not found then
    raise exception 'finding_comment_not_found' using errcode = 'P0002';
  end if;
  if v_fc.status in ('C', 'X') then
    return p_finding_id;
  end if;

  select * into v_job from survey.job where id = p_closing_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  update fleet.finding_comment
     set status = 'C',
         closed_by = private.uid(),
         closed_at = now(),
         closing_job_id = p_closing_job_id,
         is_active = false,
         updated_by = private.uid()
   where id = p_finding_id;

  perform private.emit_event(
    'fleet.finding.closed', 'success', 'finding_comment', p_finding_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('closing_job_id', p_closing_job_id, 'evidence_doc_id', p_evidence_doc_id)
  );
  return p_finding_id;
end;
$$;

-- Atomic release posting transaction (ADR-0039 §2.4):
-- Posts survey_line, finding_line, certificate_line, breakdown credits, snapshot, and events.
create function private.post_released_report(p_job_report_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_unit_id uuid;
  v_done_date date;
  v_place text;
  v_sl record;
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

  -- 1. Survey lines -> fleet.survey_audit
  for v_sl in
    select sl.*
      from survey.survey_line sl
     where sl.job_id = v_job.id
       and sl.survey_audit_id is not null
     order by sl.created_at, sl.id
  loop
    if v_sl.execution_status = 'completed' and v_sl.credit_periodical is true then
      update fleet.survey_audit
         set last_held_date = v_done_date,
             place_held = v_place,
             next_due_date = coalesce(v_sl.next_due_date, next_due_date),
             range_from_date = coalesce(v_sl.range_from_date, range_from_date),
             range_to_date = coalesce(v_sl.range_to_date, range_to_date),
             schedule_status = 'D',
             is_ordered = false,
             updated_by = private.uid()
       where id = v_sl.survey_audit_id;
      v_posted_surveys := v_posted_surveys + 1;
      perform private.emit_event(
        'fleet.survey_audit.credited', 'success', 'survey_audit', v_sl.survey_audit_id, v_unit_id,
        format('Credited by released report rev %s', v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'done_date', v_done_date)
      );
    elsif v_sl.execution_status = 'postponed' and v_sl.postponement_date is not null then
      update fleet.survey_audit
         set postponement_date = v_sl.postponement_date,
             schedule_status = 'PP',
             updated_by = private.uid()
       where id = v_sl.survey_audit_id;
      v_posted_surveys := v_posted_surveys + 1;
      perform private.emit_event(
        'fleet.survey_audit.postponed', 'success', 'survey_audit', v_sl.survey_audit_id, v_unit_id,
        format('Postponed by released report rev %s', v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'postponement_date', v_sl.postponement_date)
      );
    end if;
  end loop;

  -- 2. Finding lines -> fleet.finding_comment
  for v_fl in
    select fl.*
      from survey.finding_line fl
     where fl.job_id = v_job.id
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
    end if;
  end loop;

  -- 3. Certificate lines -> fleet.certificate
  for v_cl in
    select cl.*
      from survey.certificate_line cl
     where cl.job_id = v_job.id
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
        update fleet.certificate
           set expiry_date = coalesce(v_cl.expiry_date, expiry_date),
               extended_date = coalesce(v_cl.extended_date, extended_date),
               description = coalesce(v_cl.description, description),
               updated_by = private.uid()
         where id = v_cl.ref_certificate_id;
      end if;

      v_posted_certs := v_posted_certs + 1;
      perform private.emit_event(
        'fleet.certificate.updated', 'success', 'certificate', v_cl.ref_certificate_id, v_unit_id,
        format('Action %s applied by released report rev %s', v_cl.action_code, v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'action_code', v_cl.action_code)
      );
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

revoke all on function private.can_read_job(uuid) from public;
grant execute on function private.can_read_job(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

revoke all on function private.job_review_append_only() from public;
revoke all on function private.job_report_event_append_only() from public;
revoke all on function private.resolve_report_workflow_type(uuid) from public;
revoke all on function private.assert_report_editable(uuid) from public;
revoke all on function private.assert_job_scope_editable(uuid) from public;
revoke all on function private.report_content_hash(uuid) from public;
revoke all on function private.report_build_snapshot(uuid, uuid) from public;
revoke all on function private.report_requires_countersign(uuid) from public;
revoke all on function private.report_completeness_issues(uuid) from public;
revoke all on function private.assert_report_complete(uuid) from public;
revoke all on function private.finding_comment_apply_close(uuid, uuid, text, uuid) from public;
revoke all on function private.post_released_report(uuid) from public;
