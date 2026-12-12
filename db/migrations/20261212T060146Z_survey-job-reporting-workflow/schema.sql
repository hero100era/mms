-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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

CREATE OR REPLACE FUNCTION can_read_job(
    p_job_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION finding_comment_apply_close(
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

CREATE OR REPLACE FUNCTION job_report_event_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  raise exception 'job_report_event_append_only' using errcode = '42501';
end;
$$;

CREATE OR REPLACE FUNCTION job_review_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  raise exception 'job_review_append_only' using errcode = '42501';
end;
$$;

CREATE OR REPLACE FUNCTION report_build_snapshot(
    p_job_id uuid,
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

CREATE OR REPLACE FUNCTION assert_report_complete(
    p_job_report_id uuid
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION report_content_hash(
    p_job_id uuid
)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION report_requires_countersign(
    p_job_report_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION resolve_report_workflow_type(
    p_job_id uuid
)
RETURNS varchar
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

REVOKE EXECUTE ON FUNCTION assert_report_complete(p_job_report_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_report_editable(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION can_read_job(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION finding_comment_apply_close(p_finding_id uuid, p_closing_job_id uuid, p_reason text, p_evidence_doc_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_event_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_review_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION post_released_report(p_job_report_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION report_build_snapshot(p_job_id uuid, p_job_report_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION report_completeness_issues(p_job_report_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION report_content_hash(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION report_requires_countersign(p_job_report_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION resolve_report_workflow_type(p_job_id uuid) FROM PUBLIC;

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

  -- Credit active items whose node has a satisfactory checklist entry ('S' or 'C') on this job
  for v_rec in
    select distinct sbsi.id, sbsi.interval_months
      from survey.checklist_entry ce
      join fleet.ship_breakdown_survey_item sbsi
        on sbsi.ship_breakdown_node_id = ce.ship_breakdown_node_id
       and sbsi.status = 'active'
      left join survey.survey_line sl on sl.id = ce.survey_line_id
     where ce.job_id = p_job_id
       and ce.ship_breakdown_node_id is not null
       and ce.result in ('X', 'R', 'S', 'C')
       and (sl.survey_catalog_id is null or sl.survey_catalog_id = sbsi.survey_catalog_id)
  loop
    update fleet.ship_breakdown_survey_item
       set last_credited_date = v_credit_date,
           last_credited_job_id = p_job_id,
           next_due_date = case
             when v_rec.interval_months is not null
               then (v_credit_date + make_interval(months => v_rec.interval_months))::date
             else next_due_date
           end,
           postponed_to = null
     where id = v_rec.id;
    v_count := v_count + 1;
  end loop;

  return v_count;
end;
$$;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_viewer;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

CREATE TABLE IF NOT EXISTS report_amendment_reason (
    code varchar(30),
    name varchar(200) NOT NULL,
    allows_void boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT report_amendment_reason_pkey PRIMARY KEY (code)
);

ALTER TABLE report_amendment_reason ENABLE ROW LEVEL SECURITY;

CREATE POLICY report_amendment_reason_read ON report_amendment_reason FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS report_workflow_type (
    code varchar(30),
    name varchar(200) NOT NULL,
    job_type text NOT NULL,
    countersign_policy text NOT NULL,
    review_policy text NOT NULL,
    release_action_code text NOT NULL,
    countersign_action_code text,
    submit_deadline_days integer,
    requires_attendance boolean DEFAULT true NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT report_workflow_type_pkey PRIMARY KEY (code),
    CONSTRAINT report_workflow_type_countersign_ck CHECK (countersign_policy IN ('never'::text, 'if_lead_lacks_release'::text, 'always'::text)),
    CONSTRAINT report_workflow_type_countersign_code_ck CHECK (countersign_policy = 'never'::text OR countersign_action_code IS NOT NULL),
    CONSTRAINT report_workflow_type_deadline_ck CHECK (submit_deadline_days IS NULL OR submit_deadline_days > 0),
    CONSTRAINT report_workflow_type_job_type_ck CHECK (job_type IN ('survey'::text, 'audit'::text, 'mc_testing'::text, 'newbuilding'::text, 'pac'::text)),
    CONSTRAINT report_workflow_type_review_ck CHECK (review_policy IN ('mandatory'::text, 'optional'::text))
);

ALTER TABLE report_workflow_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY report_workflow_type_read ON report_workflow_type FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS report_document_requirement (
    id integer GENERATED ALWAYS AS IDENTITY,
    workflow_type_code varchar(30) NOT NULL,
    doc_type text NOT NULL,
    vessel_type_mms varchar(2),
    survey_audit_type_code varchar(2),
    description text NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT report_document_requirement_pkey PRIMARY KEY (id),
    CONSTRAINT report_document_requirement_workflow_type_code_fkey FOREIGN KEY (workflow_type_code) REFERENCES report_workflow_type (code) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS report_doc_req_survey_type_ix ON report_document_requirement (survey_audit_type_code);

CREATE INDEX IF NOT EXISTS report_doc_req_vessel_type_ix ON report_document_requirement (vessel_type_mms);

CREATE INDEX IF NOT EXISTS report_doc_req_workflow_ix ON report_document_requirement (workflow_type_code);

ALTER TABLE report_document_requirement ENABLE ROW LEVEL SECURITY;

CREATE POLICY report_document_requirement_read ON report_document_requirement FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE report_document_requirement
ADD CONSTRAINT report_document_requirement_survey_audit_type_code_fkey FOREIGN KEY (survey_audit_type_code) REFERENCES survey_audit_type (code);

ALTER TABLE report_document_requirement
ADD CONSTRAINT report_document_requirement_vessel_type_mms_fkey FOREIGN KEY (vessel_type_mms) REFERENCES vessel_type_mms (code);

CREATE OR REPLACE TRIGGER report_amendment_reason_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON report_amendment_reason
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER report_document_requirement_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON report_document_requirement
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER report_workflow_type_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON report_workflow_type
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

ALTER TABLE checklist_item
ADD COLUMN required_notation_id integer CONSTRAINT checklist_item_notation_fk REFERENCES class_notation (id) ON DELETE SET NULL;



ALTER TABLE checklist_section
ADD COLUMN report_template_code varchar(10) CONSTRAINT checklist_section_report_template_code_fkey REFERENCES report_template (code) ON DELETE CASCADE;



ALTER TABLE report_template
ADD COLUMN workflow_type_code varchar(30) CONSTRAINT report_template_workflow_type_code_fkey REFERENCES report_workflow_type (code) ON DELETE RESTRICT;

ALTER TABLE report_template
ADD COLUMN status varchar(20) DEFAULT 'published' NOT NULL CONSTRAINT report_template_status_ck CHECK (status::text IN ('draft'::character varying, 'published'::character varying, 'retired'::character varying));

ALTER TABLE report_template ADD COLUMN row_version integer DEFAULT 1 NOT NULL;



GRANT SELECT ON TABLE report_amendment_reason TO int_auditor;

GRANT SELECT ON TABLE report_amendment_reason TO int_compliance;

GRANT SELECT ON TABLE report_amendment_reason TO int_coordinator;

GRANT SELECT ON TABLE report_amendment_reason TO int_finance;

GRANT SELECT ON TABLE report_amendment_reason TO int_hr;

GRANT SELECT ON TABLE report_amendment_reason TO int_manager;

GRANT SELECT ON TABLE report_amendment_reason TO int_surveyor;

GRANT SELECT ON TABLE report_amendment_reason TO int_sysadmin;

GRANT SELECT ON TABLE report_amendment_reason TO int_training;

GRANT SELECT ON TABLE report_amendment_reason TO int_viewer;

GRANT SELECT ON TABLE report_document_requirement TO int_auditor;

GRANT SELECT ON TABLE report_document_requirement TO int_compliance;

GRANT SELECT ON TABLE report_document_requirement TO int_coordinator;

GRANT SELECT ON TABLE report_document_requirement TO int_finance;

GRANT SELECT ON TABLE report_document_requirement TO int_hr;

GRANT SELECT ON TABLE report_document_requirement TO int_manager;

GRANT SELECT ON TABLE report_document_requirement TO int_surveyor;

GRANT SELECT ON TABLE report_document_requirement TO int_sysadmin;

GRANT SELECT ON TABLE report_document_requirement TO int_training;

GRANT SELECT ON TABLE report_document_requirement TO int_viewer;

GRANT SELECT ON TABLE report_workflow_type TO int_auditor;

GRANT SELECT ON TABLE report_workflow_type TO int_compliance;

GRANT SELECT ON TABLE report_workflow_type TO int_coordinator;

GRANT SELECT ON TABLE report_workflow_type TO int_finance;

GRANT SELECT ON TABLE report_workflow_type TO int_hr;

GRANT SELECT ON TABLE report_workflow_type TO int_manager;

GRANT SELECT ON TABLE report_workflow_type TO int_surveyor;

GRANT SELECT ON TABLE report_workflow_type TO int_sysadmin;

GRANT SELECT ON TABLE report_workflow_type TO int_training;

GRANT SELECT ON TABLE report_workflow_type TO int_viewer;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

REVOKE SELECT ON TABLE finding_line FROM ext_user;

CREATE TABLE IF NOT EXISTS job_report (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    revision_no integer NOT NULL,
    workflow_type_code varchar(30) NOT NULL,
    status text DEFAULT 'draft' NOT NULL,
    supersedes_report_id uuid,
    amendment_reason_code varchar(30),
    amendment_reason_text text,
    prepared_by uuid NOT NULL,
    submitted_at timestamptz,
    countersign_required boolean DEFAULT false NOT NULL,
    countersigned_by uuid,
    countersigned_at timestamptz,
    reviewed_by uuid,
    reviewed_at timestamptz,
    released_by uuid,
    released_at timestamptz,
    content_hash text,
    content_snapshot jsonb,
    report_document_id uuid,
    draft_document_id uuid,
    last_attendance_date date,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT job_report_pk PRIMARY KEY (id),
    CONSTRAINT job_report_job_rev_uk UNIQUE (job_id, revision_no),
    CONSTRAINT job_report_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE RESTRICT,
    CONSTRAINT job_report_supersedes_fk FOREIGN KEY (supersedes_report_id) REFERENCES job_report (id) ON DELETE RESTRICT,
    CONSTRAINT job_report_amend_ck CHECK (revision_no = 1 OR supersedes_report_id IS NOT NULL AND amendment_reason_code IS NOT NULL),
    CONSTRAINT job_report_released_ck CHECK ((status IN ('released'::text, 'superseded'::text)) = (released_at IS NOT NULL) OR status = 'voided'::text),
    CONSTRAINT job_report_rev_ck CHECK (revision_no >= 1),
    CONSTRAINT job_report_sod_countersign_ck CHECK (countersigned_by IS NULL OR countersigned_by <> prepared_by),
    CONSTRAINT job_report_sod_release_ck CHECK (released_by IS NULL OR released_by <> prepared_by),
    CONSTRAINT job_report_sod_review_ck CHECK (reviewed_by IS NULL OR reviewed_by <> prepared_by),
    CONSTRAINT job_report_status_ck CHECK (status IN ('draft'::text, 'countersign_pending'::text, 'under_review'::text, 'approved'::text, 'released'::text, 'superseded'::text, 'voided'::text))
);

CREATE INDEX IF NOT EXISTS job_report_amend_reason_ix ON job_report (amendment_reason_code);

CREATE INDEX IF NOT EXISTS job_report_countersigned_by_ix ON job_report (countersigned_by);

CREATE INDEX IF NOT EXISTS job_report_doc_ix ON job_report (report_document_id);

CREATE INDEX IF NOT EXISTS job_report_draft_doc_ix ON job_report (draft_document_id);

CREATE INDEX IF NOT EXISTS job_report_job_ix ON job_report (job_id);

CREATE UNIQUE INDEX IF NOT EXISTS job_report_open_uk ON job_report (job_id) WHERE status IN ('draft'::text, 'countersign_pending'::text, 'under_review'::text, 'approved'::text);

CREATE INDEX IF NOT EXISTS job_report_prepared_by_ix ON job_report (prepared_by);

CREATE INDEX IF NOT EXISTS job_report_released_by_ix ON job_report (released_by);

CREATE UNIQUE INDEX IF NOT EXISTS job_report_released_uk ON job_report (job_id) WHERE (status = 'released'::text);

CREATE INDEX IF NOT EXISTS job_report_reviewed_by_ix ON job_report (reviewed_by);

CREATE INDEX IF NOT EXISTS job_report_status_ix ON job_report (status);

CREATE INDEX IF NOT EXISTS job_report_supersedes_ix ON job_report (supersedes_report_id);

CREATE INDEX IF NOT EXISTS job_report_wf_ix ON job_report (workflow_type_code);

ALTER TABLE job_report ENABLE ROW LEVEL SECURITY;

CREATE POLICY job_report_staff_read ON job_report FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

CREATE TABLE IF NOT EXISTS job_report_event (
    id uuid DEFAULT uuidv7(),
    job_report_id uuid NOT NULL,
    event_type text NOT NULL,
    from_status text,
    to_status text NOT NULL,
    reason text,
    notes text,
    actor_id uuid NOT NULL,
    occurred_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT job_report_event_pk PRIMARY KEY (id),
    CONSTRAINT job_report_event_report_fk FOREIGN KEY (job_report_id) REFERENCES job_report (id) ON DELETE RESTRICT,
    CONSTRAINT job_report_event_type_ck CHECK (event_type IN ('created'::text, 'submitted'::text, 'countersigned'::text, 'countersign_returned'::text, 'review_approved'::text, 'revision_requested'::text, 'rejected'::text, 'released'::text, 'amendment_opened'::text, 'superseded'::text, 'voided'::text))
);

CREATE INDEX IF NOT EXISTS job_report_event_actor_ix ON job_report_event (actor_id);

CREATE INDEX IF NOT EXISTS job_report_event_report_ix ON job_report_event (job_report_id, occurred_at);

ALTER TABLE job_report_event ENABLE ROW LEVEL SECURITY;

ALTER TABLE job_report
ADD CONSTRAINT job_report_amend_reason_fk FOREIGN KEY (amendment_reason_code) REFERENCES core.report_amendment_reason (code) ON DELETE RESTRICT;

ALTER TABLE job_report
ADD CONSTRAINT job_report_countersigned_by_fk FOREIGN KEY (countersigned_by) REFERENCES iam.app_user (id);

ALTER TABLE job_report
ADD CONSTRAINT job_report_doc_fk FOREIGN KEY (report_document_id) REFERENCES core.document (id) ON DELETE RESTRICT;

ALTER TABLE job_report
ADD CONSTRAINT job_report_draft_doc_fk FOREIGN KEY (draft_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE job_report
ADD CONSTRAINT job_report_prepared_by_fk FOREIGN KEY (prepared_by) REFERENCES iam.app_user (id);

ALTER TABLE job_report
ADD CONSTRAINT job_report_released_by_fk FOREIGN KEY (released_by) REFERENCES iam.app_user (id);

ALTER TABLE job_report
ADD CONSTRAINT job_report_reviewed_by_fk FOREIGN KEY (reviewed_by) REFERENCES iam.app_user (id);

ALTER TABLE job_report
ADD CONSTRAINT job_report_wf_fk FOREIGN KEY (workflow_type_code) REFERENCES core.report_workflow_type (code) ON DELETE RESTRICT;

ALTER TABLE job_report_event
ADD CONSTRAINT job_report_event_actor_fk FOREIGN KEY (actor_id) REFERENCES iam.app_user (id);

CREATE POLICY job_report_event_staff_read ON job_report_event FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (EXISTS ( SELECT 1 FROM job_report jr WHERE ((jr.id = job_report_event.job_report_id) AND private.can_read_job(jr.job_id))));

CREATE OR REPLACE TRIGGER job_report_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON job_report
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER job_report_event_append_only
    BEFORE UPDATE OR DELETE ON job_report_event
    FOR EACH ROW
    EXECUTE FUNCTION private.job_report_event_append_only();

CREATE OR REPLACE TRIGGER job_report_stamp
    BEFORE INSERT OR UPDATE ON job_report
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

ALTER TABLE attendance_record DROP CONSTRAINT attendance_record_job_fk;

ALTER TABLE survey.attendance_record
ADD CONSTRAINT attendance_record_job_fk FOREIGN KEY (job_id) REFERENCES survey.job (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.attendance_record VALIDATE CONSTRAINT attendance_record_job_fk;

ALTER POLICY attendance_record_staff_read ON attendance_record USING (private.can_read_job(job_id));

ALTER TABLE billing_milestone DROP CONSTRAINT billing_milestone_job_fk;

ALTER TABLE survey.billing_milestone
ADD CONSTRAINT billing_milestone_job_fk FOREIGN KEY (job_id) REFERENCES survey.job (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.billing_milestone VALIDATE CONSTRAINT billing_milestone_job_fk;

ALTER POLICY billing_milestone_staff_read ON billing_milestone USING (private.can_read_job(job_id));

ALTER TABLE certificate_line ADD COLUMN issued_onboard_at timestamptz;

ALTER TABLE certificate_line DROP CONSTRAINT certificate_line_job_fk;

ALTER TABLE survey.certificate_line
ADD CONSTRAINT certificate_line_job_fk FOREIGN KEY (job_id) REFERENCES survey.job (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.certificate_line VALIDATE CONSTRAINT certificate_line_job_fk;

ALTER POLICY certificate_line_staff_read ON certificate_line USING (private.can_read_job(job_id));

ALTER TABLE checklist_entry DROP CONSTRAINT checklist_entry_job_fk;

ALTER TABLE survey.checklist_entry
ADD CONSTRAINT checklist_entry_job_fk FOREIGN KEY (job_id) REFERENCES survey.job (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.checklist_entry VALIDATE CONSTRAINT checklist_entry_job_fk;

ALTER POLICY checklist_entry_staff_read ON checklist_entry USING (private.can_read_job(job_id));

ALTER POLICY checklist_entry_particular_staff_read ON checklist_entry_particular USING (EXISTS ( SELECT 1 FROM checklist_entry ce WHERE ((ce.id = checklist_entry_particular.checklist_entry_id) AND private.can_read_job(ce.job_id))));

ALTER TABLE finding_line ADD COLUMN issued_onboard_at timestamptz;

ALTER TABLE finding_line DROP CONSTRAINT finding_line_job_fk;

ALTER TABLE survey.finding_line
ADD CONSTRAINT finding_line_job_fk FOREIGN KEY (job_id) REFERENCES survey.job (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.finding_line VALIDATE CONSTRAINT finding_line_job_fk;

DROP POLICY IF EXISTS finding_line_ext_read ON finding_line;

ALTER POLICY finding_line_staff_read ON finding_line USING (private.can_read_job(job_id));

ALTER TABLE job
ADD COLUMN report_workflow_type_code varchar(30) CONSTRAINT job_workflow_type_fk REFERENCES core.report_workflow_type (code) ON DELETE RESTRICT;

ALTER TABLE job DROP CONSTRAINT job_parent_fk;

ALTER TABLE survey.job
ADD CONSTRAINT job_parent_fk FOREIGN KEY (parent_job_id) REFERENCES survey.job (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.job VALIDATE CONSTRAINT job_parent_fk;



ALTER POLICY job_participant_staff_read ON job_participant USING (private.can_read_job(job_id));

ALTER TABLE job_review
ADD COLUMN job_report_id uuid CONSTRAINT job_review_report_fk REFERENCES job_report (id) ON DELETE RESTRICT;

ALTER TABLE job_review DROP CONSTRAINT job_review_job_fk;

ALTER TABLE survey.job_review
ADD CONSTRAINT job_review_job_fk FOREIGN KEY (job_id) REFERENCES survey.job (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.job_review VALIDATE CONSTRAINT job_review_job_fk;

ALTER TABLE job_review DROP CONSTRAINT job_review_decision_ck;

ALTER TABLE survey.job_review
ADD CONSTRAINT job_review_decision_ck CHECK (decision IN ('approve'::text, 'request_revision'::text, 'reject'::text)) NOT VALID;

ALTER TABLE survey.job_review VALIDATE CONSTRAINT job_review_decision_ck;

CREATE OR REPLACE TRIGGER job_review_append_only
    BEFORE UPDATE OR DELETE ON job_review
    FOR EACH ROW
    EXECUTE FUNCTION private.job_review_append_only();

ALTER POLICY job_review_staff_read ON job_review USING (private.can_read_job(job_id));



ALTER TABLE survey_line DROP CONSTRAINT survey_line_job_fk;

ALTER TABLE survey.survey_line
ADD CONSTRAINT survey_line_job_fk FOREIGN KEY (job_id) REFERENCES survey.job (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.survey_line VALIDATE CONSTRAINT survey_line_job_fk;

ALTER POLICY survey_line_staff_read ON survey_line USING (private.can_read_job(job_id));

GRANT SELECT ON TABLE job_report TO int_auditor;

GRANT SELECT ON TABLE job_report TO int_compliance;

GRANT SELECT ON TABLE job_report TO int_coordinator;

GRANT SELECT ON TABLE job_report TO int_finance;

GRANT SELECT ON TABLE job_report TO int_hr;

GRANT SELECT ON TABLE job_report TO int_manager;

GRANT SELECT ON TABLE job_report TO int_surveyor;

GRANT SELECT ON TABLE job_report TO int_sysadmin;

GRANT SELECT ON TABLE job_report TO int_training;

GRANT SELECT ON TABLE job_report TO int_viewer;

GRANT SELECT ON TABLE job_report_event TO int_auditor;

GRANT SELECT ON TABLE job_report_event TO int_compliance;

GRANT SELECT ON TABLE job_report_event TO int_coordinator;

GRANT SELECT ON TABLE job_report_event TO int_finance;

GRANT SELECT ON TABLE job_report_event TO int_hr;

GRANT SELECT ON TABLE job_report_event TO int_manager;

GRANT SELECT ON TABLE job_report_event TO int_surveyor;

GRANT SELECT ON TABLE job_report_event TO int_sysadmin;

GRANT SELECT ON TABLE job_report_event TO int_training;

GRANT SELECT ON TABLE job_report_event TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

REVOKE EXECUTE ON FUNCTION job_detail(p_job_id uuid) FROM ext_user;

CREATE OR REPLACE FUNCTION checklist_item_delete(
    p_item_id integer
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  if exists (select 1 from survey.checklist_entry where item_id = p_item_id) then
    raise exception 'checklist_item_in_use' using errcode = '23503';
  end if;
  perform private.set_change_context('Delete unreferenced checklist item', null);
  delete from core.checklist_item where id = p_item_id;
  return p_item_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_item_upsert(
    p_section_id integer,
    p_item_number integer,
    p_content text,
    p_code text DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_breakdown_template_node_id integer DEFAULT NULL,
    p_required_notation_id integer DEFAULT NULL,
    p_reg_reference text DEFAULT NULL,
    p_is_mandatory boolean DEFAULT true,
    p_sort_order integer DEFAULT 0,
    p_item_id integer DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id integer;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  perform private.set_change_context('Upsert checklist item', null);

  if p_item_id is null then
    insert into core.checklist_item (
      section_id, code, item_number, content, description,
      breakdown_template_node_id, required_notation_id, reg_reference, is_mandatory, sort_order
    ) values (
      p_section_id, p_code, p_item_number, left(p_content, 1000), p_description,
      p_breakdown_template_node_id, p_required_notation_id, p_reg_reference, coalesce(p_is_mandatory, true), coalesce(p_sort_order, 0)
    ) returning id into v_id;
  else
    update core.checklist_item
       set code = p_code,
           item_number = p_item_number,
           content = left(p_content, 1000),
           description = p_description,
           breakdown_template_node_id = p_breakdown_template_node_id,
           required_notation_id = p_required_notation_id,
           reg_reference = p_reg_reference,
           is_mandatory = coalesce(p_is_mandatory, true),
           sort_order = coalesce(p_sort_order, 0),
           updated_at = now()
     where id = p_item_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_section_delete(
    p_section_id integer
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  if exists (
    select 1 from survey.checklist_entry ce
    join core.checklist_item ci on ci.id = ce.item_id
    where ci.section_id = p_section_id
  ) then
    raise exception 'checklist_section_in_use' using errcode = '23503';
  end if;
  perform private.set_change_context('Delete unreferenced checklist section', null);
  delete from core.checklist_section where id = p_section_id;
  return p_section_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_section_upsert(
    p_report_template_code text,
    p_code text,
    p_section_number text,
    p_title text,
    p_description text DEFAULT NULL,
    p_section_id integer DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cat_id integer;
  v_id integer;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  select survey_catalog_id into v_cat_id from core.report_template where code = p_report_template_code;
  if v_cat_id is null then
    raise exception 'report_template_not_found' using errcode = 'P0002';
  end if;
  perform private.set_change_context('Upsert checklist section', null);

  if p_section_id is null then
    insert into core.checklist_section (
      survey_catalog_id, report_template_code, code, section_number, title, description
    ) values (
      v_cat_id, p_report_template_code, btrim(p_code), btrim(p_section_number), btrim(p_title), p_description
    ) returning id into v_id;
  else
    update core.checklist_section
       set code = btrim(p_code),
           section_number = btrim(p_section_number),
           title = btrim(p_title),
           description = p_description
     where id = p_section_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION client_job_reports(
    p_ship_id uuid DEFAULT NULL
)
RETURNS TABLE(report_id uuid, job_id uuid, job_type text, ship_id uuid, ship_name text, ship_imo_number text, revision_no integer, workflow_type_code varchar, released_at timestamptz, report_document_id uuid, public_findings jsonb, certificate_lines jsonb, survey_lines jsonb)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.active_role();
  v_org_ids uuid[];
begin
  if v_role = 'ext_user' then
    v_org_ids := private.my_org_ids();
    return query
    select
      jr.id,
      j.id,
      j.job_type,
      j.ship_id,
      s.name::text,
      s.imo_number::text,
      jr.revision_no,
      jr.workflow_type_code,
      jr.released_at,
      jr.report_document_id,
      coalesce(jr.content_snapshot->'publicFindings', '[]'::jsonb),
      coalesce(jr.content_snapshot->'certificateLines', '[]'::jsonb),
      coalesce(jr.content_snapshot->'surveyLines', '[]'::jsonb)
    from survey.job_report jr
    join survey.job j on j.id = jr.job_id
    left join fleet.ship s on s.id = j.ship_id
    where jr.status = 'released'
      and (p_ship_id is null or j.ship_id = p_ship_id)
      and (
        j.org_id = any (v_org_ids)
        or exists (
          select 1 from fleet.ship_party sp
           where sp.ship_id = j.ship_id
             and sp.org_id = any (v_org_ids)
             and sp.valid @> now()
        )
      )
    order by jr.released_at desc;
  else
    return query
    select
      jr.id,
      j.id,
      j.job_type,
      j.ship_id,
      s.name::text,
      s.imo_number::text,
      jr.revision_no,
      jr.workflow_type_code,
      jr.released_at,
      jr.report_document_id,
      coalesce(jr.content_snapshot->'publicFindings', '[]'::jsonb),
      coalesce(jr.content_snapshot->'certificateLines', '[]'::jsonb),
      coalesce(jr.content_snapshot->'surveyLines', '[]'::jsonb)
    from survey.job_report jr
    join survey.job j on j.id = jr.job_id
    left join fleet.ship s on s.id = j.ship_id
    where jr.status = 'released'
      and private.can_read_job(j.id)
      and (p_ship_id is null or j.ship_id = p_ship_id)
    order by jr.released_at desc;
  end if;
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
  perform private.assert_report_editable(v_job_id);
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
  perform private.assert_report_editable(p_job_id);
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

CREATE OR REPLACE FUNCTION job_report_check(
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
  v_issues jsonb;
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  select * into v_report from survey.job_report where id = p_job_report_id;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if not private.can_read_job(v_report.job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  v_issues := private.report_completeness_issues(p_job_report_id);
  return jsonb_build_object(
    'jobReportId', p_job_report_id,
    'isComplete', jsonb_array_length(v_issues) = 0,
    'countersignRequired', private.report_requires_countersign(p_job_report_id),
    'issues', v_issues
  );
end;
$$;

CREATE OR REPLACE FUNCTION job_report_checklist_entry_upsert(
    p_job_id uuid,
    p_survey_line_id uuid,
    p_entry_id bigint DEFAULT NULL,
    p_item_id integer DEFAULT NULL,
    p_ship_breakdown_node_id uuid DEFAULT NULL,
    p_result text DEFAULT NULL,
    p_metadata jsonb DEFAULT NULL
)
RETURNS bigint
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id bigint;
  v_org_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  perform private.assert_report_editable(p_job_id);
  select org_id into v_org_id from survey.job where id = p_job_id;
  perform private.set_change_context('Update report checklist entry', v_org_id);

  if p_entry_id is null then
    insert into survey.checklist_entry (
      job_id, survey_line_id, item_id, ship_breakdown_node_id, result, metadata, report_by, report_at
    ) values (
      p_job_id, p_survey_line_id, p_item_id, p_ship_breakdown_node_id,
      coalesce(p_result, 'N'), coalesce(p_metadata, '{}'::jsonb), private.uid(), now()
    ) returning id into v_id;
  else
    update survey.checklist_entry
       set result = coalesce(p_result, result),
           metadata = coalesce(p_metadata, metadata),
           ship_breakdown_node_id = coalesce(p_ship_breakdown_node_id, ship_breakdown_node_id),
           report_by = private.uid(),
           report_at = now()
     where id = p_entry_id
       and job_id = p_job_id
     returning id into v_id;
    if v_id is null then
      raise exception 'checklist_entry_not_found' using errcode = 'P0002';
    end if;
  end if;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_checklist_particular_update(
    p_particular_id bigint,
    p_attr_result text
)
RETURNS bigint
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

  select ce.job_id into v_job_id
    from survey.checklist_entry_particular cep
    join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
   where cep.id = p_particular_id;
  if v_job_id is null then
    raise exception 'checklist_particular_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_report_editable(v_job_id);
  select org_id into v_org_id from survey.job where id = v_job_id;
  perform private.set_change_context('Update checklist particular value', v_org_id);

  update survey.checklist_entry_particular
     set attr_result = p_attr_result,
         updated_at = now()
   where id = p_particular_id;

  return p_particular_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_checklist_section_batch_result(
    p_job_id uuid,
    p_survey_line_id uuid,
    p_result text,
    p_section_id integer DEFAULT NULL,
    p_ship_breakdown_node_id uuid DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_org_id uuid;
  v_count int;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  perform private.assert_report_editable(p_job_id);
  select org_id into v_org_id from survey.job where id = p_job_id;
  perform private.set_change_context('Batch update checklist results', v_org_id);

  update survey.checklist_entry ce
     set result = p_result,
         report_by = private.uid(),
         report_at = now()
   where ce.job_id = p_job_id
     and ce.survey_line_id = p_survey_line_id
     and (p_ship_breakdown_node_id is null or ce.ship_breakdown_node_id = p_ship_breakdown_node_id)
     and (
       p_section_id is null
       or exists (
         select 1 from core.checklist_item ci
          where ci.id = ce.item_id
            and ci.section_id = p_section_id
       )
     );
  get diagnostics v_count = row_count;
  return v_count;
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
  if v_wf.countersign_action_code is not null
     and not private.user_has_active_qualification(private.uid(), v_wf.countersign_action_code) then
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

CREATE OR REPLACE FUNCTION job_report_detail(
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
  v_revisions jsonb;
  v_events jsonb;
  v_reviews jsonb;
  v_live_content jsonb;
  v_check jsonb;
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_report from survey.job_report where id = p_job_report_id;
  if not found then
    return null;
  end if;
  if not private.can_read_job(v_report.job_id) then
    return null;
  end if;

  select * into v_job from survey.job where id = v_report.job_id;
  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;
  if v_job.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_job.ship_id;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', r.id,
    'revisionNo', r.revision_no,
    'status', r.status,
    'amendmentReasonCode', r.amendment_reason_code,
    'amendmentReasonText', r.amendment_reason_text,
    'submittedAt', r.submitted_at,
    'releasedAt', r.released_at,
    'contentSnapshot', r.content_snapshot
  ) order by r.revision_no desc), '[]'::jsonb)
    into v_revisions
    from survey.job_report r
   where r.job_id = v_report.job_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', e.id,
    'eventType', e.event_type,
    'fromStatus', e.from_status,
    'toStatus', e.to_status,
    'reason', e.reason,
    'notes', e.notes,
    'actorId', e.actor_id,
    'actorName', u.display_name,
    'occurredAt', e.occurred_at
  ) order by e.occurred_at desc), '[]'::jsonb)
    into v_events
    from survey.job_report_event e
    left join iam.app_user u on u.id = e.actor_id
   where e.job_report_id = p_job_report_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', rv.id,
    'roundNo', rv.round_no,
    'decision', rv.decision,
    'reason', rv.reason,
    'notes', rv.notes,
    'reviewerUserId', rv.reviewer_user_id,
    'reviewerName', u.display_name,
    'reviewedAt', rv.reviewed_at
  ) order by rv.round_no desc), '[]'::jsonb)
    into v_reviews
    from survey.job_review rv
    left join iam.app_user u on u.id = rv.reviewer_user_id
   where rv.job_report_id = p_job_report_id or (rv.job_report_id is null and rv.job_id = v_report.job_id);

  if v_report.status in ('released', 'superseded', 'voided') and v_report.content_snapshot is not null then
    v_live_content := v_report.content_snapshot;
  else
    v_live_content := private.report_build_snapshot(v_report.job_id, p_job_report_id);
  end if;

  if v_report.status = 'draft' then
    v_check := jsonb_build_object(
      'isComplete', jsonb_array_length(private.report_completeness_issues(p_job_report_id)) = 0,
      'countersignRequired', private.report_requires_countersign(p_job_report_id),
      'issues', private.report_completeness_issues(p_job_report_id)
    );
  else
    v_check := jsonb_build_object(
      'isComplete', true,
      'countersignRequired', v_report.countersign_required,
      'issues', '[]'::jsonb
    );
  end if;

  return jsonb_build_object(
    'report', jsonb_build_object(
      'id', v_report.id,
      'jobId', v_report.job_id,
      'revisionNo', v_report.revision_no,
      'workflowTypeCode', v_report.workflow_type_code,
      'workflowTypeName', v_wf.name,
      'countersignPolicy', v_wf.countersign_policy,
      'reviewPolicy', v_wf.review_policy,
      'releaseActionCode', v_wf.release_action_code,
      'submitDeadlineDays', v_wf.submit_deadline_days,
      'status', v_report.status,
      'supersedesReportId', v_report.supersedes_report_id,
      'amendmentReasonCode', v_report.amendment_reason_code,
      'amendmentReasonText', v_report.amendment_reason_text,
      'preparedBy', v_report.prepared_by,
      'preparedByName', (select display_name from iam.app_user where id = v_report.prepared_by),
      'submittedAt', v_report.submitted_at,
      'countersignRequired', v_report.countersign_required,
      'countersignedBy', v_report.countersigned_by,
      'countersignedByName', (select display_name from iam.app_user where id = v_report.countersigned_by),
      'countersignedAt', v_report.countersigned_at,
      'reviewedBy', v_report.reviewed_by,
      'reviewedByName', (select display_name from iam.app_user where id = v_report.reviewed_by),
      'reviewedAt', v_report.reviewed_at,
      'releasedBy', v_report.released_by,
      'releasedByName', (select display_name from iam.app_user where id = v_report.released_by),
      'releasedAt', v_report.released_at,
      'contentHash', v_report.content_hash,
      'reportDocumentId', v_report.report_document_id,
      'draftDocumentId', v_report.draft_document_id,
      'lastAttendanceDate', v_report.last_attendance_date,
      'rowVersion', v_report.row_version,
      'createdAt', v_report.created_at,
      'updatedAt', v_report.updated_at
    ),
    'job', jsonb_build_object(
      'id', v_job.id,
      'jobType', v_job.job_type,
      'jobStatus', v_job.job_status,
      'shipId', v_job.ship_id,
      'shipName', v_ship.name,
      'shipImoNumber', v_ship.imo_number,
      'leadUserId', v_job.lead_user_id,
      'leadUserName', (select display_name from iam.app_user where id = v_job.lead_user_id),
      'reviewerUserId', v_job.reviewer_user_id,
      'reviewerUserName', (select display_name from iam.app_user where id = v_job.reviewer_user_id),
      'location', v_job.location,
      'description', v_job.description,
      'rowVersion', v_job.row_version
    ),
    'content', v_live_content,
    'completeness', v_check,
    'revisions', v_revisions,
    'events', v_events,
    'reviews', v_reviews
  );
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
  perform private.assert_report_editable(v_job_id);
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
  perform private.assert_report_editable(p_job_id);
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

CREATE OR REPLACE FUNCTION job_report_open(
    p_job_id uuid,
    p_workflow_type_code text DEFAULT NULL,
    p_reason text DEFAULT 'Survey report revision 1 opened'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_existing_id uuid;
  v_wf_code varchar(30);
  v_report_id uuid;
  v_prepared_by uuid;
begin
  if private.active_role() not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_sysadmin') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.job_type = 'manual_support' then
    raise exception 'report_not_applicable_for_manual_support' using errcode = '22023';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  select id into v_existing_id
    from survey.job_report
   where job_id = p_job_id
     and status in ('draft', 'countersign_pending', 'under_review', 'approved')
   limit 1;
  if v_existing_id is not null then
    return v_existing_id;
  end if;

  if exists (select 1 from survey.job_report where job_id = p_job_id) then
    raise exception 'use_open_amendment_for_subsequent_revision' using errcode = '22023';
  end if;

  v_wf_code := coalesce(nullif(btrim(p_workflow_type_code), ''), private.resolve_report_workflow_type(p_job_id));
  if v_wf_code is null or not exists (select 1 from core.report_workflow_type where code = v_wf_code and is_active is true) then
    raise exception 'invalid_workflow_type' using errcode = '22023';
  end if;

  v_prepared_by := coalesce(v_job.lead_user_id, private.uid());

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Survey report revision 1 opened'), v_job.org_id);

  if v_job.report_workflow_type_code is null or v_job.report_workflow_type_code <> v_wf_code then
    update survey.job
       set report_workflow_type_code = v_wf_code,
           updated_by = private.uid()
     where id = p_job_id;
  end if;

  insert into survey.job_report (
    job_id, revision_no, workflow_type_code, status, prepared_by, created_by, updated_by
  ) values (
    p_job_id, 1, v_wf_code, 'draft', v_prepared_by, private.uid(), private.uid()
  ) returning id into v_report_id;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, actor_id
  ) values (
    v_report_id, 'created', null, 'draft', coalesce(nullif(btrim(p_reason), ''), 'Report revision 1 opened'), private.uid()
  );

  return v_report_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_open_amendment(
    p_job_id uuid,
    p_reason_code text,
    p_reason_text text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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
       and status in ('draft', 'countersign_pending', 'under_review', 'approved')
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

  -- Four-eyes & OD-1: only the designated reviewer may release; preparer may never release
  if private.uid() = v_report.prepared_by then
    raise exception 'preparer_cannot_release_own_report' using errcode = '42501';
  end if;
  if v_job.reviewer_user_id is not null and private.uid() <> v_job.reviewer_user_id then
    raise exception 'only_designated_reviewer_may_release' using errcode = '42501';
  end if;
  if not private.user_has_active_qualification(private.uid(), v_wf.release_action_code) then
    raise exception 'missing_release_qualification' using errcode = '42501';
  end if;

  v_current_hash := private.report_content_hash(v_job.id);
  if v_report.content_hash is distinct from v_current_hash then
    raise exception 'report_content_hash_mismatch' using errcode = '40001';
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

CREATE OR REPLACE FUNCTION job_report_review(
    p_job_report_id uuid,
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
  v_report survey.job_report;
  v_job survey.job;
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

  -- Allow release authority to return an approved report to draft via request_revision
  if v_report.status = 'approved' and p_decision = 'request_revision' then
    null;
  elsif v_report.status <> 'under_review' then
    raise exception 'invalid_state_transition: report is not under review' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  v_auth_code := case when v_job.job_type = 'pac' then 'pac.job.review' else 'survey.job.review' end;
  perform private.assert_not_break_glass(v_auth_code);
  perform private.assert_authority(v_auth_code);

  if private.uid() = v_report.prepared_by or private.uid() = v_job.lead_user_id then
    raise exception 'lead_cannot_review_own_job' using errcode = '42501';
  end if;
  if exists (select 1 from survey.job_participant jp where jp.job_id = v_job.id and jp.user_id = private.uid()) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;
  if v_report.status = 'under_review'
     and v_job.reviewer_user_id is not null
     and private.uid() <> v_job.reviewer_user_id
     and private.active_role() <> 'int_manager' then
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
    v_next_status := 'draft';
    v_event_type := 'revision_requested';
  else
    -- OD-3: reject returns report to draft with mandatory notes without cancelling the job
    v_next_status := 'draft';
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

CREATE OR REPLACE FUNCTION job_report_submit(
    p_job_report_id uuid,
    p_expected_row_version integer,
    p_reason text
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
  v_needs_countersign boolean;
  v_next_status text;
  v_hash text;
  v_last_att date;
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
    raise exception 'invalid_state_transition: only draft reports may be submitted' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if private.uid() <> coalesce(v_job.lead_user_id, v_report.prepared_by) and private.active_role() <> 'int_manager' then
    raise exception 'insufficient_privilege: only job lead or manager may submit report' using errcode = '42501';
  end if;

  perform private.assert_report_complete(p_job_report_id);

  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;
  v_needs_countersign := private.report_requires_countersign(p_job_report_id);
  v_hash := private.report_content_hash(v_job.id);

  select max(a.attended_to)::date into v_last_att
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
    p_job_report_id, 'submitted', 'draft', v_next_status, p_reason, private.uid()
  );

  perform private.emit_event(
    'survey.report.submitted', 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('job_id', v_job.id, 'revision_no', v_report.revision_no, 'to_status', v_next_status, 'content_hash', v_hash)
  );

  return p_job_report_id;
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
  v_org_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  select job_id into v_job_id from survey.survey_line where id = p_survey_line_id;
  if v_job_id is null then
    raise exception 'survey_line_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_report_editable(v_job_id);
  select org_id into v_org_id from survey.job where id = v_job_id;
  perform private.set_change_context('Remove draft report survey line', v_org_id);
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
    p_next_due_date date DEFAULT NULL,
    p_postponement_date date DEFAULT NULL,
    p_range_from_date date DEFAULT NULL,
    p_range_to_date date DEFAULT NULL,
    p_credit_periodical boolean DEFAULT true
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
  perform private.assert_report_editable(p_job_id);
  select org_id into v_org_id from survey.job where id = p_job_id;
  perform private.set_change_context('Update report survey line', v_org_id);

  if p_survey_line_id is null then
    insert into survey.survey_line (
      job_id, survey_audit_id, survey_catalog_id, description, execution_status,
      next_due_date, postponement_date, range_from_date, range_to_date, credit_periodical,
      created_by, updated_by
    ) values (
      p_job_id, p_survey_audit_id, p_survey_catalog_id, left(p_description, 120),
      p_execution_status::core.survey_execution_status_enum,
      p_next_due_date, p_postponement_date, p_range_from_date, p_range_to_date, coalesce(p_credit_periodical, true),
      private.uid(), private.uid()
    ) returning id into v_id;
  else
    update survey.survey_line
       set survey_audit_id = coalesce(p_survey_audit_id, survey_audit_id),
           survey_catalog_id = coalesce(p_survey_catalog_id, survey_catalog_id),
           description = coalesce(left(p_description, 120), description),
           execution_status = coalesce(p_execution_status::core.survey_execution_status_enum, execution_status),
           next_due_date = p_next_due_date,
           postponement_date = p_postponement_date,
           range_from_date = p_range_from_date,
           range_to_date = p_range_to_date,
           credit_periodical = coalesce(p_credit_periodical, credit_periodical),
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

CREATE OR REPLACE FUNCTION job_report_void(
    p_job_report_id uuid,
    p_expected_row_version integer,
    p_reason_code text,
    p_reason_text text DEFAULT NULL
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
  v_reason core.report_amendment_reason;
  v_changed int;
begin
  perform private.assert_not_break_glass('survey.report.void');
  perform private.assert_authority('survey.report.void');

  select * into v_reason from core.report_amendment_reason where code = p_reason_code and is_active is true;
  if not found or not v_reason.allows_void then
    raise exception 'invalid_void_reason' using errcode = '22023';
  end if;

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_report.status <> 'released' then
    raise exception 'invalid_state_transition: only released reports may be voided' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason_text), ''), 'Report voided: ' || p_reason_code), v_job.org_id);

  update survey.job_report
     set status = 'voided',
         amendment_reason_code = p_reason_code,
         amendment_reason_text = p_reason_text,
         updated_by = private.uid()
   where id = p_job_report_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    p_job_report_id, 'voided', 'released', 'voided', p_reason_code, p_reason_text, private.uid()
  );

  -- OD-4: Void reverses nothing silently; emits reconciliation event for compliance
  perform private.emit_event(
    'survey.report.voided', 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id),
    coalesce(nullif(btrim(p_reason_text), ''), 'Report voided: ' || p_reason_code),
    jsonb_build_object('job_id', v_job.id, 'revision_no', v_report.revision_no, 'reconciliation_required', true)
  );

  return p_job_report_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_worklist(
    p_scope text DEFAULT 'all'
)
RETURNS TABLE(job_report_id uuid, job_id uuid, revision_no integer, workflow_type_code varchar, workflow_type_name varchar, status text, job_type text, ship_id uuid, ship_name text, ship_imo_number text, prepared_by uuid, prepared_by_name text, reviewer_user_id uuid, reviewer_user_name text, last_attendance_date date, submit_deadline_days integer, days_since_attendance integer, is_overdue boolean, updated_at timestamptz)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  return query
  with base as (
    select
      jr.id as job_report_id,
      jr.job_id,
      jr.revision_no,
      jr.workflow_type_code,
      wf.name as workflow_type_name,
      jr.status,
      j.job_type,
      j.ship_id,
      s.name::text as ship_name,
      s.imo_number::text as ship_imo_number,
      jr.prepared_by,
      pu.display_name::text as prepared_by_name,
      j.reviewer_user_id,
      ru.display_name::text as reviewer_user_name,
      coalesce(jr.last_attendance_date, (select max(a.attended_to)::date from survey.attendance_record a where a.job_id = j.id)) as eff_att_date,
      wf.submit_deadline_days,
      wf.countersign_action_code,
      wf.release_action_code,
      jr.updated_at
    from survey.job_report jr
    join survey.job j on j.id = jr.job_id
    join core.report_workflow_type wf on wf.code = jr.workflow_type_code
    left join fleet.ship s on s.id = j.ship_id
    left join iam.app_user pu on pu.id = jr.prepared_by
    left join iam.app_user ru on ru.id = j.reviewer_user_id
    where jr.status in ('draft', 'countersign_pending', 'under_review', 'approved')
      and private.can_read_job(j.id)
  )
  select
    b.job_report_id,
    b.job_id,
    b.revision_no,
    b.workflow_type_code,
    b.workflow_type_name,
    b.status,
    b.job_type,
    b.ship_id,
    b.ship_name,
    b.ship_imo_number,
    b.prepared_by,
    b.prepared_by_name,
    b.reviewer_user_id,
    b.reviewer_user_name,
    b.eff_att_date,
    b.submit_deadline_days,
    case when b.eff_att_date is not null then (current_date - b.eff_att_date)::int else null end as days_since_attendance,
    case
      when b.status = 'draft' and b.eff_att_date is not null and b.submit_deadline_days is not null
        then (current_date - b.eff_att_date) > b.submit_deadline_days
      else false
    end as is_overdue,
    b.updated_at
  from base b
  where
    case coalesce(p_scope, 'all')
      when 'my_drafts' then b.status = 'draft' and b.prepared_by = v_uid
      when 'awaiting_countersign' then b.status = 'countersign_pending' and b.prepared_by <> v_uid
      when 'awaiting_review' then b.status = 'under_review' and b.reviewer_user_id = v_uid
      when 'awaiting_release' then b.status = 'approved' and b.reviewer_user_id = v_uid
      when 'overdue' then b.status = 'draft' and b.eff_att_date is not null and b.submit_deadline_days is not null and (current_date - b.eff_att_date) > b.submit_deadline_days
      else true
    end
  order by b.updated_at desc;
end;
$$;

CREATE OR REPLACE FUNCTION job_survey_line_initialize(
    p_survey_line_id uuid,
    p_report_template_code text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sl survey.survey_line;
  v_job survey.job;
  v_tpl_code varchar(10);
  v_item record;
  v_node record;
  v_entry_id bigint;
  v_entries_created int := 0;
  v_particulars_created int := 0;
  v_part_count int;
  v_has_nodes boolean;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_sl from survey.survey_line where id = p_survey_line_id for update;
  if not found then
    raise exception 'survey_line_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_report_editable(v_sl.job_id);
  select * into v_job from survey.job where id = v_sl.job_id;

  if v_sl.initialized is true then
    return jsonb_build_object(
      'surveyLineId', p_survey_line_id,
      'alreadyInitialized', true,
      'entriesCreated', 0,
      'particularsCreated', 0
    );
  end if;

  -- Pick explicit template or latest published template matching survey_catalog_id
  if p_report_template_code is not null then
    select code into v_tpl_code
      from core.report_template
     where code = p_report_template_code
       and status = 'published'
       and is_active is true;
    if v_tpl_code is null then
      raise exception 'report_template_not_found_or_not_published' using errcode = 'P0002';
    end if;
  elsif v_sl.survey_catalog_id is not null then
    select code into v_tpl_code
      from core.report_template
     where survey_catalog_id = v_sl.survey_catalog_id
       and status = 'published'
       and is_active is true
     order by updated_at desc, code
     limit 1;
  end if;

  perform private.set_change_context('Initialize survey checklist from template', v_job.org_id);

  for v_item in
    select ci.*
      from core.checklist_item ci
      join core.checklist_section cs on cs.id = ci.section_id
     where ci.is_active is true
       and cs.is_active is true
       and (
         (v_tpl_code is not null and cs.report_template_code = v_tpl_code)
         or (cs.report_template_code is null and v_sl.survey_catalog_id is not null and cs.survey_catalog_id = v_sl.survey_catalog_id)
       )
       and (
         ci.required_notation_id is null
         or (
           v_job.ship_id is not null and exists (
             select 1
               from fleet.ship_class_notation scn
              where scn.ship_id = v_job.ship_id
                and scn.notation_id = ci.required_notation_id
                and scn.status = 'active'
           )
         )
       )
     order by cs.section_number, ci.sort_order, ci.item_number
  loop
    v_has_nodes := false;
    if v_item.breakdown_template_node_id is not null and v_job.ship_id is not null then
      for v_node in
        select sbn.id
          from fleet.ship_breakdown_node sbn
          join fleet.ship_breakdown sb on sb.id = sbn.ship_breakdown_id
         where sb.ship_id = v_job.ship_id
           and sbn.template_node_id = v_item.breakdown_template_node_id
           and sbn.status = 'active'
         order by sbn.sort_order, sbn.code
      loop
        v_has_nodes := true;
        insert into survey.checklist_entry (
          job_id, survey_line_id, survey_audit_id, item_id, ship_breakdown_node_id, result, report_by
        ) values (
          v_sl.job_id, v_sl.id, v_sl.survey_audit_id, v_item.id, v_node.id, 'N', private.uid()
        ) returning id into v_entry_id;
        v_entries_created := v_entries_created + 1;

        insert into survey.checklist_entry_particular (
          checklist_entry_id, source_particular_id, ship_breakdown_node_id,
          attr_key, attr_title, data_type, unit, selection_options, is_required, sort_order, attr_result
        )
        select
          v_entry_id, p.id, v_node.id,
          p.attr_key, p.attr_title, p.data_type, p.unit, p.selection_options, p.is_required, p.sort_order, p.default_value
        from core.checklist_item_particular p
        where p.checklist_item_id = v_item.id
        order by p.sort_order, p.id;
        get diagnostics v_part_count = row_count;
        v_particulars_created := v_particulars_created + v_part_count;
      end loop;
    end if;

    if not v_has_nodes then
      insert into survey.checklist_entry (
        job_id, survey_line_id, survey_audit_id, item_id, ship_breakdown_node_id, result, report_by
      ) values (
        v_sl.job_id, v_sl.id, v_sl.survey_audit_id, v_item.id, null, 'N', private.uid()
      ) returning id into v_entry_id;
      v_entries_created := v_entries_created + 1;

      insert into survey.checklist_entry_particular (
        checklist_entry_id, source_particular_id, ship_breakdown_node_id,
        attr_key, attr_title, data_type, unit, selection_options, is_required, sort_order, attr_result
      )
      select
        v_entry_id, p.id, null,
        p.attr_key, p.attr_title, p.data_type, p.unit, p.selection_options, p.is_required, p.sort_order, p.default_value
      from core.checklist_item_particular p
      where p.checklist_item_id = v_item.id
      order by p.sort_order, p.id;
      get diagnostics v_part_count = row_count;
      v_particulars_created := v_particulars_created + v_part_count;
    end if;
  end loop;

  update survey.survey_line
     set initialized = true,
         updated_by = private.uid()
   where id = p_survey_line_id;

  return jsonb_build_object(
    'surveyLineId', p_survey_line_id,
    'templateCode', v_tpl_code,
    'alreadyInitialized', false,
    'entriesCreated', v_entries_created,
    'particularsCreated', v_particulars_created
  );
end;
$$;

CREATE OR REPLACE FUNCTION report_template_delete(
    p_code text
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_tpl core.report_template;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');

  select * into v_tpl from core.report_template where code = p_code for update;
  if not found then
    raise exception 'report_template_not_found' using errcode = 'P0002';
  end if;
  if v_tpl.status = 'published' then
    raise exception 'cannot_delete_published_template' using errcode = '22023';
  end if;
  if exists (
    select 1
      from survey.checklist_entry ce
      join core.checklist_item ci on ci.id = ce.item_id
      join core.checklist_section cs on cs.id = ci.section_id
     where cs.report_template_code = p_code
  ) then
    raise exception 'report_template_in_use' using errcode = '23503';
  end if;

  perform private.set_change_context('Delete unreferenced report template ' || p_code, null);
  delete from core.report_template where code = p_code;
  return p_code;
end;
$$;

CREATE OR REPLACE FUNCTION report_template_detail(
    p_code text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_tpl core.report_template;
  v_sections jsonb;
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  select * into v_tpl from core.report_template where code = p_code;
  if not found then
    return null;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', cs.id,
    'code', cs.code,
    'sectionNumber', cs.section_number,
    'title', cs.title,
    'description', cs.description,
    'isActive', cs.is_active,
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ci.id,
        'code', ci.code,
        'itemNumber', ci.item_number,
        'content', ci.content,
        'description', ci.description,
        'breakdownTemplateNodeId', ci.breakdown_template_node_id,
        'requiredNotationId', ci.required_notation_id,
        'regReference', ci.reg_reference,
        'isMandatory', ci.is_mandatory,
        'sortOrder', ci.sort_order,
        'isActive', ci.is_active,
        'particulars', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', cip.id,
            'attrKey', cip.attr_key,
            'attrTitle', cip.attr_title,
            'dataType', cip.data_type,
            'unit', cip.unit,
            'defaultValue', cip.default_value,
            'isRequired', cip.is_required,
            'sortOrder', cip.sort_order
          ) order by cip.sort_order, cip.id)
          from core.checklist_item_particular cip
          where cip.checklist_item_id = ci.id
        ), '[]'::jsonb)
      ) order by ci.sort_order, ci.item_number, ci.id)
      from core.checklist_item ci
      where ci.section_id = cs.id
    ), '[]'::jsonb)
  ) order by cs.section_number, cs.id), '[]'::jsonb)
    into v_sections
    from core.checklist_section cs
   where cs.report_template_code = v_tpl.code
      or (cs.report_template_code is null and cs.survey_catalog_id = v_tpl.survey_catalog_id);

  return jsonb_build_object(
    'template', to_jsonb(v_tpl),
    'sections', v_sections
  );
end;
$$;

CREATE OR REPLACE FUNCTION report_template_set_status(
    p_code text,
    p_status text
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if p_status not in ('draft', 'published', 'retired') then
    raise exception 'invalid_template_status' using errcode = '22023';
  end if;
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  perform private.set_change_context('Set report template status ' || p_code || ' -> ' || p_status, null);

  update core.report_template
     set status = p_status,
         is_active = (p_status <> 'retired'),
         updated_at = now(),
         row_version = row_version + 1
   where code = p_code;
  if not found then
    raise exception 'report_template_not_found' using errcode = 'P0002';
  end if;
  return p_code;
end;
$$;

CREATE OR REPLACE FUNCTION report_template_upsert(
    p_code text,
    p_survey_catalog_id integer,
    p_name text,
    p_version text DEFAULT '1.0',
    p_workflow_type_code text DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_file_path_html text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  perform private.set_change_context('Upsert report template ' || p_code, null);

  insert into core.report_template (
    code, survey_catalog_id, workflow_type_code, name, version, status, file_path_html, description
  ) values (
    upper(btrim(p_code)), p_survey_catalog_id, p_workflow_type_code, btrim(p_name), btrim(p_version), 'draft', p_file_path_html, p_description
  )
  on conflict (code) do update
     set survey_catalog_id = excluded.survey_catalog_id,
         workflow_type_code = excluded.workflow_type_code,
         name = excluded.name,
         version = excluded.version,
         file_path_html = excluded.file_path_html,
         description = excluded.description,
         updated_at = now(),
         row_version = core.report_template.row_version + 1;

  return upper(btrim(p_code));
end;
$$;

CREATE OR REPLACE FUNCTION report_workflow_type_delete(
    p_code text
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  if exists (select 1 from survey.job where report_workflow_type_code = p_code)
     or exists (select 1 from survey.job_report where workflow_type_code = p_code)
     or exists (select 1 from core.report_template where workflow_type_code = p_code) then
    raise exception 'report_workflow_type_in_use' using errcode = '23503';
  end if;
  perform private.set_change_context('Delete unreferenced report workflow type ' || p_code, null);
  delete from core.report_workflow_type where code = p_code;
  return p_code;
end;
$$;

CREATE OR REPLACE FUNCTION report_workflow_type_upsert(
    p_code text,
    p_name text,
    p_job_type text,
    p_countersign_policy text,
    p_review_policy text,
    p_release_action_code text,
    p_countersign_action_code text DEFAULT NULL,
    p_submit_deadline_days integer DEFAULT NULL,
    p_requires_attendance boolean DEFAULT true,
    p_is_active boolean DEFAULT true
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  perform private.set_change_context('Upsert report workflow type ' || p_code, null);

  insert into core.report_workflow_type (
    code, name, job_type, countersign_policy, review_policy,
    release_action_code, countersign_action_code, submit_deadline_days,
    requires_attendance, is_active
  ) values (
    lower(btrim(p_code)), btrim(p_name), p_job_type, p_countersign_policy, p_review_policy,
    p_release_action_code, p_countersign_action_code, p_submit_deadline_days,
    coalesce(p_requires_attendance, true), coalesce(p_is_active, true)
  )
  on conflict (code) do update
     set name = excluded.name,
         job_type = excluded.job_type,
         countersign_policy = excluded.countersign_policy,
         review_policy = excluded.review_policy,
         release_action_code = excluded.release_action_code,
         countersign_action_code = excluded.countersign_action_code,
         submit_deadline_days = excluded.submit_deadline_days,
         requires_attendance = excluded.requires_attendance,
         is_active = excluded.is_active,
         updated_at = now();

  return lower(btrim(p_code));
end;
$$;

CREATE OR REPLACE VIEW client_jobs WITH (security_invoker=true) AS
 SELECT j.id,
    j.job_type,
    j.survey_request_id,
    sr.request_no AS survey_request_no,
    j.ship_id,
    s.name AS ship_name,
    s.imo_number AS ship_imo_number,
    j.org_id,
    o.name AS org_name,
    j.job_status,
    j.description,
    j.location,
    j.created_at,
    j.updated_at
   FROM survey.job j
     LEFT JOIN survey.survey_request sr ON sr.id = j.survey_request_id
     LEFT JOIN fleet.ship s ON s.id = j.ship_id
     LEFT JOIN party.organization o ON o.id = j.org_id;

CREATE OR REPLACE VIEW report_amendment_reasons WITH (security_invoker=true) AS
 SELECT code,
    name,
    allows_void,
    is_active
   FROM core.report_amendment_reason;

CREATE OR REPLACE VIEW report_templates WITH (security_invoker=true) AS
 SELECT rt.code,
    rt.survey_catalog_id,
    sac.name AS survey_catalog_name,
    rt.workflow_type_code,
    rt.name,
    rt.version,
    rt.status,
    rt.file_path_rml,
    rt.file_path_html,
    rt.file_path_pdf,
    rt.description,
    rt.is_active,
    rt.row_version,
    rt.created_at,
    rt.updated_at,
    ( SELECT count(*)::integer AS count
           FROM core.checklist_section cs
          WHERE cs.report_template_code::text = rt.code::text OR cs.report_template_code IS NULL AND cs.survey_catalog_id = rt.survey_catalog_id) AS section_count
   FROM core.report_template rt
     LEFT JOIN core.survey_audit_catalog sac ON sac.id = rt.survey_catalog_id;

CREATE OR REPLACE VIEW report_workflow_types WITH (security_invoker=true) AS
 SELECT code,
    name,
    job_type,
    countersign_policy,
    review_policy,
    release_action_code,
    countersign_action_code,
    submit_deadline_days,
    requires_attendance,
    is_active,
    COALESCE(( SELECT jsonb_agg(jsonb_build_object('id', r.id, 'docType', r.doc_type, 'vesselTypeMms', r.vessel_type_mms, 'surveyAuditTypeCode', r.survey_audit_type_code, 'description', r.description, 'isActive', r.is_active) ORDER BY r.id) AS jsonb_agg
           FROM core.report_document_requirement r
          WHERE r.workflow_type_code::text = w.code::text), '[]'::jsonb) AS document_requirements
   FROM core.report_workflow_type w;

REVOKE EXECUTE ON FUNCTION checklist_item_delete(p_item_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_breakdown_template_node_id integer, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_section_delete(p_section_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_section_upsert(p_report_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION client_job_reports(p_ship_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_certificate_line_remove(p_certificate_line_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_check(p_job_report_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_checklist_particular_update(p_particular_id bigint, p_attr_result text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_countersign(p_job_report_id uuid, p_expected_row_version integer, p_decision text, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_detail(p_job_report_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_finding_line_remove(p_finding_line_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_finding_line_upsert(p_job_id uuid, p_finding_line_id uuid, p_finding_comment_id uuid, p_finding_type text, p_is_private boolean, p_due_date date, p_status text, p_postponed_due_date date, p_subject text, p_body text, p_regulatory_reference text, p_severity text, p_ship_breakdown_node_id uuid, p_issued_onboard_at timestamp with time zone) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_open(p_job_id uuid, p_workflow_type_code text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_open_amendment(p_job_id uuid, p_reason_code text, p_reason_text text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_release(p_job_report_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_review(p_job_report_id uuid, p_expected_row_version integer, p_decision text, p_reason text, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_submit(p_job_report_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_survey_line_remove(p_survey_line_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_next_due_date date, p_postponement_date date, p_range_from_date date, p_range_to_date date, p_credit_periodical boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_void(p_job_report_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_worklist(p_scope text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_survey_line_initialize(p_survey_line_id uuid, p_report_template_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION report_template_delete(p_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION report_template_detail(p_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION report_template_set_status(p_code text, p_status text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION report_template_upsert(p_code text, p_survey_catalog_id integer, p_name text, p_version text, p_workflow_type_code text, p_description text, p_file_path_html text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION report_workflow_type_delete(p_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION report_workflow_type_upsert(p_code text, p_name text, p_job_type text, p_countersign_policy text, p_review_policy text, p_release_action_code text, p_countersign_action_code text, p_submit_deadline_days integer, p_requires_attendance boolean, p_is_active boolean) FROM PUBLIC;

DROP VIEW IF EXISTS jobs RESTRICT;

CREATE OR REPLACE VIEW jobs WITH (security_invoker=true) AS
 SELECT j.id,
    j.job_type,
    j.report_workflow_type_code,
    ( SELECT jr.id
           FROM survey.job_report jr
          WHERE jr.job_id = j.id
          ORDER BY jr.revision_no DESC
         LIMIT 1) AS current_report_id,
    ( SELECT jr.revision_no
           FROM survey.job_report jr
          WHERE jr.job_id = j.id
          ORDER BY jr.revision_no DESC
         LIMIT 1) AS current_report_revision,
    ( SELECT jr.status
           FROM survey.job_report jr
          WHERE jr.job_id = j.id
          ORDER BY jr.revision_no DESC
         LIMIT 1) AS current_report_status,
    j.parent_job_id,
    j.survey_request_id,
    sr.request_no AS survey_request_no,
    j.ship_id,
    s.name AS ship_name,
    s.imo_number AS ship_imo_number,
    j.org_id,
    o.name AS org_name,
    j.office_unit_id,
    private.org_unit_name(j.office_unit_id) AS office_unit_name,
    j.handling_unit_id,
        CASE
            WHEN j.handling_unit_id IS NOT NULL THEN private.org_unit_name(j.handling_unit_id)
            ELSE NULL::text
        END AS handling_unit_name,
    j.lead_user_id,
    lu.display_name AS lead_user_name,
    j.reviewer_user_id,
    ru.display_name AS reviewer_user_name,
    j.job_status,
    j.review_status,
    j.reviewed_by,
    j.reviewed_at,
    j.review_notes,
    j.staged_payload,
    j.description,
    j.location,
    j.fee,
    j.comments,
    j.additional,
    j.is_active,
    j.created_at,
    j.created_by,
    j.updated_at,
    j.updated_by,
    j.row_version
   FROM survey.job j
     LEFT JOIN survey.survey_request sr ON sr.id = j.survey_request_id
     LEFT JOIN fleet.ship s ON s.id = j.ship_id
     LEFT JOIN party.organization o ON o.id = j.org_id
     LEFT JOIN iam.app_user lu ON lu.id = j.lead_user_id
     LEFT JOIN iam.app_user ru ON ru.id = j.reviewer_user_id;

CREATE OR REPLACE FUNCTION job_attendance_add(
    p_job_id uuid,
    p_attended_from timestamptz,
    p_attended_to timestamptz,
    p_attendance_mode text,
    p_port_code text DEFAULT NULL,
    p_location_detail text DEFAULT NULL,
    p_boarding_evidence_doc_id uuid DEFAULT NULL,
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
  v_id uuid;
begin
  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.job_type not in ('survey', 'audit', 'mc_testing', 'newbuilding') then
    raise exception 'attendance_not_applicable_for_job_type' using errcode = '22023';
  end if;
  if v_job.job_status not in ('assigned', 'executing')
     and not exists (select 1 from survey.job_report jr where jr.job_id = p_job_id and jr.status = 'draft') then
    raise exception 'invalid_state_transition: attendance may only be added while assigned, executing, or in open draft report' using errcode = '22023';
  end if;
  if p_attended_to < p_attended_from then
    raise exception 'invalid_dates: attended_to must be >= attended_from' using errcode = '22023';
  end if;
  if private.active_role() in ('ext_user', 'int_viewer', 'int_compliance') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if private.active_role() not in ('int_manager', 'int_coordinator')
     and private.uid() <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and not exists (select 1 from survey.job_participant jp where jp.job_id = p_job_id and jp.user_id = private.uid()) then
    raise exception 'insufficient_privilege: only lead, participant, coordinator, or manager may log attendance' using errcode = '42501';
  end if;

  insert into survey.attendance_record (
    job_id, user_id, attended_from, attended_to, attendance_mode,
    port_code, location_detail, boarding_evidence_doc_id, notes, created_by
  ) values (
    p_job_id, private.uid(), p_attended_from, p_attended_to, p_attendance_mode,
    p_port_code, p_location_detail, p_boarding_evidence_doc_id, p_notes, private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'survey.attendance.recorded', 'success', 'survey_job', p_job_id, v_job.office_unit_id, p_notes,
    jsonb_build_object('attendance_id', v_id, 'attendance_mode', p_attendance_mode, 'port_code', p_port_code)
  );
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_billing_milestone_add(
    p_job_id uuid,
    p_fee_type text,
    p_amount numeric,
    p_currency character DEFAULT 'USD',
    p_description text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_id uuid;
  v_total numeric(12, 2);
begin
  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if private.active_role() not in ('int_coordinator', 'int_manager', 'int_finance', 'int_surveyor', 'int_auditor') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  if private.active_role() <> 'int_finance' then
    perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
    if exists (select 1 from survey.job_report jr where jr.job_id = p_job_id and jr.status = 'released')
       and not exists (select 1 from survey.job_report jr where jr.job_id = p_job_id and jr.status = 'draft') then
      raise exception 'billing_locked_after_report_release' using errcode = '22023';
    end if;
  end if;

  insert into survey.billing_milestone (
    job_id, fee_type, description, amount, currency, billed_status, created_by
  ) values (
    p_job_id, p_fee_type, p_description, p_amount, upper(p_currency), 'unbilled', private.uid()
  ) returning id into v_id;

  select coalesce(sum(amount), 0) into v_total
    from survey.billing_milestone
   where job_id = p_job_id
     and billed_status <> 'waived';

  update survey.job
     set fee = least(v_total, 9999999.99),
         updated_by = private.uid()
   where id = p_job_id;

  perform private.emit_event(
    'survey.billing_milestone.created', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_description,
    jsonb_build_object('milestone_id', v_id, 'fee_type', p_fee_type, 'amount', p_amount, 'currency', upper(p_currency))
  );
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_detail(
    p_job_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
declare
  v_job jsonb;
  v_participants jsonb;
  v_survey_lines jsonb;
  v_finding_lines jsonb;
  v_reviews jsonb;
  v_attendance jsonb;
  v_billing jsonb;
  v_children jsonb;
  v_docs jsonb;
  v_versions jsonb;
  v_audit jsonb;
  v_reports jsonb;
begin
  if private.active_role() = 'ext_user' then
    return null;
  end if;
  select to_jsonb(j) into v_job
    from api.jobs j
   where j.id = p_job_id;

  if v_job is null then
    return null;
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', jp.id,
        'user_id', jp.user_id,
        'display_name', u.display_name,
        'is_monitor', jp.is_monitor,
        'is_trainee', jp.is_trainee
      )
      order by jp.created_at asc
    ),
    '[]'::jsonb
  ) into v_participants
    from survey.job_participant jp
    left join iam.app_user u on u.id = jp.user_id
   where jp.job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(sl) order by sl.created_at asc), '[]'::jsonb) into v_survey_lines
    from survey.survey_line sl
   where sl.job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(fl) order by fl.created_at asc), '[]'::jsonb) into v_finding_lines
    from survey.finding_line fl
   where fl.job_id = p_job_id;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', jr.id,
        'round_no', jr.round_no,
        'reviewer_user_id', jr.reviewer_user_id,
        'reviewer_name', u.display_name,
        'decision', jr.decision,
        'reason', jr.reason,
        'notes', jr.notes,
        'reviewed_at', jr.reviewed_at
      )
      order by jr.round_no desc
    ),
    '[]'::jsonb
  ) into v_reviews
    from survey.job_review jr
    left join iam.app_user u on u.id = jr.reviewer_user_id
   where jr.job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(ar) order by ar.attended_from desc), '[]'::jsonb) into v_attendance
    from survey.attendance_record ar
   where ar.job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(bm) order by bm.created_at asc), '[]'::jsonb) into v_billing
    from survey.billing_milestone bm
   where bm.job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(cj) order by cj.created_at asc), '[]'::jsonb) into v_children
    from api.jobs cj
   where cj.parent_job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(d)), '[]'::jsonb) into v_docs
    from api.documents d
   where d.entity_type = 'survey_job'
     and d.entity_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(v) order by v.revision_no desc), '[]'::jsonb) into v_versions
    from api.document_versions v
   where v.document_id in (
     select d.id
       from api.documents d
      where d.entity_type = 'survey_job'
        and d.entity_id = p_job_id
   );

  select coalesce(jsonb_agg(to_jsonb(e) order by e.occurred_at desc), '[]'::jsonb) into v_audit
    from api.audit_events e
   where e.subject_id = p_job_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', jr.id,
    'revisionNo', jr.revision_no,
    'workflowTypeCode', jr.workflow_type_code,
    'status', jr.status,
    'submittedAt', jr.submitted_at,
    'releasedAt', jr.released_at,
    'amendmentReasonCode', jr.amendment_reason_code,
    'rowVersion', jr.row_version
  ) order by jr.revision_no desc), '[]'::jsonb) into v_reports
    from survey.job_report jr
   where jr.job_id = p_job_id;

  return jsonb_build_object(
    'job', v_job,
    'participants', v_participants,
    'surveyLines', v_survey_lines,
    'findingLines', v_finding_lines,
    'reviews', v_reviews,
    'attendanceRecords', v_attendance,
    'billingMilestones', v_billing,
    'childJobs', v_children,
    'documents', v_docs,
    'versions', v_versions,
    'auditEvents', v_audit,
    'reports', v_reports
  );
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
        join core.document_version dv on dv.document_id = d.id
       where d.entity_type = 'survey_job'
         and d.entity_id = p_job_id
         and dv.scan_status = 'clean'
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
      select status into v_old_ship_status from fleet.ship where id = v_target_id for update;
      if not found then
        raise exception 'ship_not_found' using errcode = 'P0002';
      end if;
      update fleet.ship
         set status = v_new_status,
             updated_by = private.uid()
       where id = v_target_id;
      perform private.emit_event(
        'fleet.ship.status_changed', 'success', 'ship', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('previous_status', v_old_ship_status, 'new_status', v_new_status, 'manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_issue' then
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

CREATE OR REPLACE FUNCTION job_start(
    p_job_id uuid,
    p_expected_row_version integer,
    p_reason text DEFAULT 'Job execution started'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_changed int;
begin
  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status <> 'assigned' then
    raise exception 'invalid_state_transition: job must be assigned to start' using errcode = '22023';
  end if;
  if v_job.lead_user_id is null or v_job.reviewer_user_id is null then
    raise exception 'lead_and_reviewer_required' using errcode = '22023';
  end if;
  if private.uid() <> v_job.lead_user_id and private.active_role() not in ('int_manager', 'int_coordinator') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Job execution started'), v_job.org_id);
  update survey.job
     set job_status = 'executing',
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_job.job_type <> 'manual_support'
     and not exists (select 1 from survey.job_report where job_id = p_job_id) then
    perform api.job_report_open(p_job_id, v_job.report_workflow_type_code, 'Report revision 1 opened on job start');
  end if;

  return p_job_id;
end;
$$;

GRANT EXECUTE ON FUNCTION checklist_item_delete(p_item_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_item_delete(p_item_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_item_delete(p_item_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_breakdown_template_node_id integer, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_breakdown_template_node_id integer, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_breakdown_template_node_id integer, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_section_delete(p_section_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_section_delete(p_section_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_section_delete(p_section_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_section_upsert(p_report_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_section_upsert(p_report_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_section_upsert(p_report_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION client_job_reports(p_ship_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION client_job_reports(p_ship_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION client_job_reports(p_ship_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION client_job_reports(p_ship_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION client_job_reports(p_ship_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION client_job_reports(p_ship_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION client_job_reports(p_ship_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION client_job_reports(p_ship_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION client_job_reports(p_ship_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION client_job_reports(p_ship_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION client_job_reports(p_ship_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_remove(p_certificate_line_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_remove(p_certificate_line_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_remove(p_certificate_line_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_check(p_job_report_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_check(p_job_report_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION job_report_check(p_job_report_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_report_check(p_job_report_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_check(p_job_report_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_check(p_job_report_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION job_report_check(p_job_report_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_checklist_particular_update(p_particular_id bigint, p_attr_result text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_checklist_particular_update(p_particular_id bigint, p_attr_result text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_checklist_particular_update(p_particular_id bigint, p_attr_result text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_countersign(p_job_report_id uuid, p_expected_row_version integer, p_decision text, p_notes text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_countersign(p_job_report_id uuid, p_expected_row_version integer, p_decision text, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_countersign(p_job_report_id uuid, p_expected_row_version integer, p_decision text, p_notes text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_detail(p_job_report_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_detail(p_job_report_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION job_report_detail(p_job_report_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_report_detail(p_job_report_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_detail(p_job_report_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_detail(p_job_report_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION job_report_detail(p_job_report_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION job_report_finding_line_remove(p_finding_line_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_finding_line_remove(p_finding_line_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_finding_line_remove(p_finding_line_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_finding_line_upsert(p_job_id uuid, p_finding_line_id uuid, p_finding_comment_id uuid, p_finding_type text, p_is_private boolean, p_due_date date, p_status text, p_postponed_due_date date, p_subject text, p_body text, p_regulatory_reference text, p_severity text, p_ship_breakdown_node_id uuid, p_issued_onboard_at timestamp with time zone) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_finding_line_upsert(p_job_id uuid, p_finding_line_id uuid, p_finding_comment_id uuid, p_finding_type text, p_is_private boolean, p_due_date date, p_status text, p_postponed_due_date date, p_subject text, p_body text, p_regulatory_reference text, p_severity text, p_ship_breakdown_node_id uuid, p_issued_onboard_at timestamp with time zone) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_finding_line_upsert(p_job_id uuid, p_finding_line_id uuid, p_finding_comment_id uuid, p_finding_type text, p_is_private boolean, p_due_date date, p_status text, p_postponed_due_date date, p_subject text, p_body text, p_regulatory_reference text, p_severity text, p_ship_breakdown_node_id uuid, p_issued_onboard_at timestamp with time zone) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_open(p_job_id uuid, p_workflow_type_code text, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_open(p_job_id uuid, p_workflow_type_code text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_report_open(p_job_id uuid, p_workflow_type_code text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_open(p_job_id uuid, p_workflow_type_code text, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_open(p_job_id uuid, p_workflow_type_code text, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION job_report_open_amendment(p_job_id uuid, p_reason_code text, p_reason_text text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_open_amendment(p_job_id uuid, p_reason_code text, p_reason_text text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_open_amendment(p_job_id uuid, p_reason_code text, p_reason_text text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_release(p_job_report_id uuid, p_expected_row_version integer, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_release(p_job_report_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_release(p_job_report_id uuid, p_expected_row_version integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_review(p_job_report_id uuid, p_expected_row_version integer, p_decision text, p_reason text, p_notes text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_review(p_job_report_id uuid, p_expected_row_version integer, p_decision text, p_reason text, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_review(p_job_report_id uuid, p_expected_row_version integer, p_decision text, p_reason text, p_notes text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_submit(p_job_report_id uuid, p_expected_row_version integer, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_submit(p_job_report_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_submit(p_job_report_id uuid, p_expected_row_version integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_survey_line_remove(p_survey_line_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_survey_line_remove(p_survey_line_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_survey_line_remove(p_survey_line_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_next_due_date date, p_postponement_date date, p_range_from_date date, p_range_to_date date, p_credit_periodical boolean) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_next_due_date date, p_postponement_date date, p_range_from_date date, p_range_to_date date, p_credit_periodical boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_next_due_date date, p_postponement_date date, p_range_from_date date, p_range_to_date date, p_credit_periodical boolean) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_void(p_job_report_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text) TO int_compliance;

GRANT EXECUTE ON FUNCTION job_report_void(p_job_report_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_worklist(p_scope text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_worklist(p_scope text) TO int_compliance;

GRANT EXECUTE ON FUNCTION job_report_worklist(p_scope text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_report_worklist(p_scope text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_worklist(p_scope text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_worklist(p_scope text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION job_report_worklist(p_scope text) TO int_viewer;

GRANT EXECUTE ON FUNCTION job_survey_line_initialize(p_survey_line_id uuid, p_report_template_code text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_survey_line_initialize(p_survey_line_id uuid, p_report_template_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_survey_line_initialize(p_survey_line_id uuid, p_report_template_code text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION report_template_delete(p_code text) TO int_compliance;

GRANT EXECUTE ON FUNCTION report_template_delete(p_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION report_template_delete(p_code text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION report_template_detail(p_code text) TO int_auditor;

GRANT EXECUTE ON FUNCTION report_template_detail(p_code text) TO int_compliance;

GRANT EXECUTE ON FUNCTION report_template_detail(p_code text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION report_template_detail(p_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION report_template_detail(p_code text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION report_template_detail(p_code text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION report_template_detail(p_code text) TO int_viewer;

GRANT EXECUTE ON FUNCTION report_template_set_status(p_code text, p_status text) TO int_compliance;

GRANT EXECUTE ON FUNCTION report_template_set_status(p_code text, p_status text) TO int_manager;

GRANT EXECUTE ON FUNCTION report_template_set_status(p_code text, p_status text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION report_template_upsert(p_code text, p_survey_catalog_id integer, p_name text, p_version text, p_workflow_type_code text, p_description text, p_file_path_html text) TO int_compliance;

GRANT EXECUTE ON FUNCTION report_template_upsert(p_code text, p_survey_catalog_id integer, p_name text, p_version text, p_workflow_type_code text, p_description text, p_file_path_html text) TO int_manager;

GRANT EXECUTE ON FUNCTION report_template_upsert(p_code text, p_survey_catalog_id integer, p_name text, p_version text, p_workflow_type_code text, p_description text, p_file_path_html text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION report_workflow_type_delete(p_code text) TO int_compliance;

GRANT EXECUTE ON FUNCTION report_workflow_type_delete(p_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION report_workflow_type_delete(p_code text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION report_workflow_type_upsert(p_code text, p_name text, p_job_type text, p_countersign_policy text, p_review_policy text, p_release_action_code text, p_countersign_action_code text, p_submit_deadline_days integer, p_requires_attendance boolean, p_is_active boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION report_workflow_type_upsert(p_code text, p_name text, p_job_type text, p_countersign_policy text, p_review_policy text, p_release_action_code text, p_countersign_action_code text, p_submit_deadline_days integer, p_requires_attendance boolean, p_is_active boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION report_workflow_type_upsert(p_code text, p_name text, p_job_type text, p_countersign_policy text, p_review_policy text, p_release_action_code text, p_countersign_action_code text, p_submit_deadline_days integer, p_requires_attendance boolean, p_is_active boolean) TO int_sysadmin;

GRANT SELECT ON TABLE client_jobs TO ext_user;

GRANT SELECT ON TABLE client_jobs TO int_auditor;

GRANT SELECT ON TABLE client_jobs TO int_compliance;

GRANT SELECT ON TABLE client_jobs TO int_coordinator;

GRANT SELECT ON TABLE client_jobs TO int_finance;

GRANT SELECT ON TABLE client_jobs TO int_hr;

GRANT SELECT ON TABLE client_jobs TO int_manager;

GRANT SELECT ON TABLE client_jobs TO int_surveyor;

GRANT SELECT ON TABLE client_jobs TO int_sysadmin;

GRANT SELECT ON TABLE client_jobs TO int_training;

GRANT SELECT ON TABLE client_jobs TO int_viewer;

GRANT SELECT ON TABLE jobs TO int_auditor;

GRANT SELECT ON TABLE jobs TO int_compliance;

GRANT SELECT ON TABLE jobs TO int_coordinator;

GRANT SELECT ON TABLE jobs TO int_finance;

GRANT SELECT ON TABLE jobs TO int_hr;

GRANT SELECT ON TABLE jobs TO int_manager;

GRANT SELECT ON TABLE jobs TO int_surveyor;

GRANT SELECT ON TABLE jobs TO int_sysadmin;

GRANT SELECT ON TABLE jobs TO int_training;

GRANT SELECT ON TABLE jobs TO int_viewer;

GRANT SELECT ON TABLE report_amendment_reasons TO int_auditor;

GRANT SELECT ON TABLE report_amendment_reasons TO int_compliance;

GRANT SELECT ON TABLE report_amendment_reasons TO int_coordinator;

GRANT SELECT ON TABLE report_amendment_reasons TO int_finance;

GRANT SELECT ON TABLE report_amendment_reasons TO int_hr;

GRANT SELECT ON TABLE report_amendment_reasons TO int_manager;

GRANT SELECT ON TABLE report_amendment_reasons TO int_surveyor;

GRANT SELECT ON TABLE report_amendment_reasons TO int_sysadmin;

GRANT SELECT ON TABLE report_amendment_reasons TO int_training;

GRANT SELECT ON TABLE report_amendment_reasons TO int_viewer;

GRANT SELECT ON TABLE report_templates TO int_auditor;

GRANT SELECT ON TABLE report_templates TO int_compliance;

GRANT SELECT ON TABLE report_templates TO int_coordinator;

GRANT SELECT ON TABLE report_templates TO int_finance;

GRANT SELECT ON TABLE report_templates TO int_hr;

GRANT SELECT ON TABLE report_templates TO int_manager;

GRANT SELECT ON TABLE report_templates TO int_surveyor;

GRANT SELECT ON TABLE report_templates TO int_sysadmin;

GRANT SELECT ON TABLE report_templates TO int_training;

GRANT SELECT ON TABLE report_templates TO int_viewer;

GRANT SELECT ON TABLE report_workflow_types TO int_auditor;

GRANT SELECT ON TABLE report_workflow_types TO int_compliance;

GRANT SELECT ON TABLE report_workflow_types TO int_coordinator;

GRANT SELECT ON TABLE report_workflow_types TO int_finance;

GRANT SELECT ON TABLE report_workflow_types TO int_hr;

GRANT SELECT ON TABLE report_workflow_types TO int_manager;

GRANT SELECT ON TABLE report_workflow_types TO int_surveyor;

GRANT SELECT ON TABLE report_workflow_types TO int_sysadmin;

GRANT SELECT ON TABLE report_workflow_types TO int_training;

GRANT SELECT ON TABLE report_workflow_types TO int_viewer;
