-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION assert_template_version_draft()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ver_id uuid;
  v_status text;
  v_sec_id integer;
  v_item_id integer;
begin
  if tg_table_name = 'checklist_section' then
    v_ver_id := coalesce(new.template_version_id, old.template_version_id);
  elsif tg_table_name = 'checklist_item' then
    v_sec_id := coalesce(new.section_id, old.section_id);
    select cs.template_version_id into v_ver_id
      from core.checklist_section cs
     where cs.id = v_sec_id;
  elsif tg_table_name in ('checklist_item_particular', 'checklist_item_condition') then
    v_item_id := coalesce(new.checklist_item_id, old.checklist_item_id);
    select cs.template_version_id into v_ver_id
      from core.checklist_item ci
      join core.checklist_section cs on cs.id = ci.section_id
     where ci.id = v_item_id;
  end if;

  if v_ver_id is not null then
    select status into v_status
      from core.checklist_template_version
     where id = v_ver_id;
    if v_status is not null and v_status <> 'draft' then
      raise exception 'checklist_template_version_immutable: cannot modify % on % version', tg_table_name, v_status
        using errcode = '42501';
    end if;
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION evaluate_item_applicability(
    p_item_id integer,
    p_ship_id uuid,
    p_target_flag_code text DEFAULT NULL
)
RETURNS TABLE(is_applicable boolean, reason text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_item core.checklist_item;
  v_eff_flag text;
  v_eff_len numeric;
  v_has_conditions boolean := false;
  v_grp integer;
  v_cond record;
  v_group_pass boolean;
  v_cond_pass boolean;
  v_fail_reasons text[] := array[]::text[];
  v_vals text[];
begin
  select * into v_item from core.checklist_item where id = p_item_id;
  if not found then
    return query select false, 'Checklist item not found';
    return;
  end if;

  if p_ship_id is null then
    return query select true, null::text;
    return;
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    return query select true, null::text;
    return;
  end if;

  v_eff_flag := upper(nullif(btrim(coalesce(p_target_flag_code, v_ship.flag_code, '')), ''));
  v_eff_len := coalesce(v_ship.length, v_ship.length_bp, v_ship.length_oa);

  -- Legacy required_notation_id gate (if set on item)
  if v_item.required_notation_id is not null then
    if not exists (
      select 1
        from fleet.ship_class_notation scn
       where scn.ship_id = p_ship_id
         and scn.notation_id = v_item.required_notation_id
         and scn.status = 'active'
    ) then
      return query select false, 'Required class notation not active on ship';
      return;
    end if;
  end if;

  select exists (
    select 1 from core.checklist_item_condition c where c.checklist_item_id = p_item_id
  ) into v_has_conditions;

  if not v_has_conditions then
    return query select true, null::text;
    return;
  end if;

  -- Evaluate condition groups (OR across groups, AND within a group)
  for v_grp in
    select distinct c.condition_group
      from core.checklist_item_condition c
     where c.checklist_item_id = p_item_id
     order by c.condition_group
  loop
    v_group_pass := true;
    for v_cond in
      select *
        from core.checklist_item_condition c
       where c.checklist_item_id = p_item_id
         and c.condition_group = v_grp
       order by c.id
    loop
      v_cond_pass := false;
      v_vals := array(select upper(btrim(x)) from unnest(string_to_array(v_cond.condition_value, ',')) as x where btrim(x) <> '');

      case v_cond.condition_type
        when 'vessel_type_iacs' then
          if v_cond.condition_operator in ('eq', 'in') then
            v_cond_pass := upper(coalesce(v_ship.type_iacs, '')) = any (v_vals);
          else
            v_cond_pass := upper(coalesce(v_ship.type_iacs, '')) <> all (v_vals);
          end if;
        when 'vessel_type_mms' then
          if v_cond.condition_operator in ('eq', 'in') then
            v_cond_pass := upper(coalesce(v_ship.type_mms, '')) = any (v_vals);
          else
            v_cond_pass := upper(coalesce(v_ship.type_mms, '')) <> all (v_vals);
          end if;
        when 'flag_code' then
          if v_cond.condition_operator in ('eq', 'in') then
            v_cond_pass := coalesce(v_eff_flag, '') = any (v_vals);
          else
            v_cond_pass := coalesce(v_eff_flag, '') <> all (v_vals);
          end if;
        when 'gt_gte' then
          v_cond_pass := v_ship.gross_tonnage is not null and v_ship.gross_tonnage >= v_cond.condition_value::numeric;
        when 'gt_lt' then
          v_cond_pass := v_ship.gross_tonnage is not null and v_ship.gross_tonnage < v_cond.condition_value::numeric;
        when 'length_gte' then
          v_cond_pass := v_eff_len is not null and v_eff_len >= v_cond.condition_value::numeric;
        when 'length_lt' then
          v_cond_pass := v_eff_len is not null and v_eff_len < v_cond.condition_value::numeric;
        when 'keel_laid_on_or_after' then
          v_cond_pass := v_ship.keel_laid_date is not null and v_ship.keel_laid_date >= v_cond.condition_value::date;
        when 'keel_laid_before' then
          v_cond_pass := v_ship.keel_laid_date is not null and v_ship.keel_laid_date < v_cond.condition_value::date;
        when 'notation_code' then
          if v_cond.condition_operator in ('eq', 'in') then
            v_cond_pass := exists (
              select 1
                from fleet.ship_class_notation scn
                join core.class_notation cn on cn.id = scn.notation_id
               where scn.ship_id = p_ship_id
                 and scn.status = 'active'
                 and upper(cn.code) = any (v_vals)
            );
          else
            v_cond_pass := not exists (
              select 1
                from fleet.ship_class_notation scn
                join core.class_notation cn on cn.id = scn.notation_id
               where scn.ship_id = p_ship_id
                 and scn.status = 'active'
                 and upper(cn.code) = any (v_vals)
            );
          end if;
        when 'space_type' then
          if v_cond.condition_operator in ('eq', 'in') then
            v_cond_pass := exists (
              select 1
                from fleet.ship_breakdown_node sbn
               where sbn.ship_id = p_ship_id
                 and sbn.status = 'active'
                 and upper(coalesce(sbn.space_type_code, '')) = any (v_vals)
            );
          else
            v_cond_pass := not exists (
              select 1
                from fleet.ship_breakdown_node sbn
               where sbn.ship_id = p_ship_id
                 and sbn.status = 'active'
                 and upper(coalesce(sbn.space_type_code, '')) = any (v_vals)
            );
          end if;
        else
          v_cond_pass := true;
      end case;

      if not v_cond_pass then
        v_group_pass := false;
        v_fail_reasons := array_append(
          v_fail_reasons,
          format('%s %s %s', v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value)
        );
      end if;
    end loop;

    if v_group_pass then
      return query select true, null::text;
      return;
    end if;
  end loop;

  return query select false, 'Not applicable (' || array_to_string(v_fail_reasons, '; ') || ')';
end;
$$;

CREATE OR REPLACE FUNCTION validate_particular_value(
    p_data_type text,
    p_selection_options jsonb,
    p_value text
)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
declare
  v_trimmed text;
  v_num numeric;
  v_dt date;
  v_ts timestamptz;
  v_allowed boolean;
begin
  if p_value is null then
    return null;
  end if;
  v_trimmed := btrim(p_value);
  if v_trimmed = '' then
    return null;
  end if;

  if p_data_type = 'integer' then
    if v_trimmed !~ '^-?[0-9]+$' then
      raise exception 'invalid_particular_integer: expected integer value' using errcode = '22023';
    end if;
  elsif p_data_type = 'decimal' then
    begin
      v_num := v_trimmed::numeric;
    exception when others then
      raise exception 'invalid_particular_decimal: expected numeric value' using errcode = '22023';
    end;
  elsif p_data_type = 'boolean' then
    if lower(v_trimmed) not in ('true', 'false', 'yes', 'no', '1', '0') then
      raise exception 'invalid_particular_boolean: expected true/false' using errcode = '22023';
    end if;
  elsif p_data_type = 'date' then
    begin
      v_dt := v_trimmed::date;
    exception when others then
      raise exception 'invalid_particular_date: expected YYYY-MM-DD' using errcode = '22023';
    end;
  elsif p_data_type = 'datetime' then
    begin
      v_ts := v_trimmed::timestamptz;
    exception when others then
      raise exception 'invalid_particular_datetime: expected ISO timestamp' using errcode = '22023';
    end;
  elsif p_data_type = 'selection' and p_selection_options is not null and jsonb_typeof(p_selection_options) = 'array' then
    select exists (
      select 1 from jsonb_array_elements_text(p_selection_options) opt where opt = v_trimmed
    ) into v_allowed;
    if not v_allowed then
      raise exception 'invalid_particular_option: value not in selection_options' using errcode = '22023';
    end if;
  end if;

  return v_trimmed;
end;
$$;

REVOKE EXECUTE ON FUNCTION assert_template_version_draft() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION evaluate_item_applicability(p_item_id integer, p_ship_id uuid, p_target_flag_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION validate_particular_value(p_data_type text, p_selection_options jsonb, p_value text) FROM PUBLIC;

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
       and jp.is_monitor is false
  ) into v_is_participant;

  if v_uid <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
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
       and jp.is_monitor is false
  ) into v_is_participant;

  if v_uid <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and not v_is_participant
     and v_role not in ('int_manager') then
    raise exception 'insufficient_privilege: only lead, participant, or manager may edit draft report' using errcode = '42501';
  end if;

  return v_report.id;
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

  -- ADR-0040: Credit active items whose node has a checklist entry with credits_breakdown_item = true
  for v_rec in
    select distinct sbsi.id, sbsi.interval_months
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
    'jobChecklists', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', jc.id,
        'surveyLineId', jc.survey_line_id,
        'templateVersionId', jc.template_version_id,
        'templateCode', jc.template_code,
        'templateVersionNumber', jc.template_version_number,
        'targetFlagCode', jc.target_flag_code,
        'applicabilitySnapshot', jc.applicability_snapshot,
        'generatedAt', jc.generated_at
      ) order by jc.generated_at, jc.id)
      from survey.job_checklist jc
      where jc.job_id = p_job_id
    ), '[]'::jsonb),
    'checklistEntries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ce.id,
        'surveyLineId', ce.survey_line_id,
        'jobChecklistId', ce.job_checklist_id,
        'itemId', ce.item_id,
        'isAdHoc', ce.is_ad_hoc,
        'itemCode', coalesce(ce.item_code, ci.code),
        'itemContent', coalesce(ce.item_content, ci.content),
        'regReference', coalesce(ce.reg_reference, ci.reg_reference),
        'sectionCode', coalesce(ce.section_code, cs.code),
        'sectionNumber', coalesce(ce.section_number, cs.section_number),
        'sectionTitle', coalesce(ce.section_title, cs.title),
        'isMandatory', ce.is_mandatory,
        'completionStage', ce.completion_stage,
        'isApplicable', ce.is_applicable,
        'applicableReason', ce.applicable_reason,
        'shipBreakdownNodeId', ce.ship_breakdown_node_id,
        'breakdownNodeCode', sbn.code,
        'breakdownNodeName', sbn.name,
        'result', ce.result,
        'remark', ce.remark,
        'notApplicableReason', ce.not_applicable_reason,
        'findingLineId', ce.finding_line_id,
        'completedBy', ce.completed_by,
        'completedByName', cu.display_name,
        'completedAt', ce.completed_at,
        'carriedFromJobId', ce.carried_from_job_id,
        'carriedFromJobNumber', cj.job_number,
        'carriedFromLocation', cj.location,
        'carriedFromOfficeName', cou.name,
        'rowVersion', ce.row_version,
        'metadata', ce.metadata,
        'particulars', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', cep.id,
            'attrKey', cep.attr_key,
            'attrTitle', cep.attr_title,
            'dataType', cep.data_type,
            'unit', cep.unit,
            'selectionOptions', cep.selection_options,
            'minValue', cep.min_value,
            'maxValue', cep.max_value,
            'isRequired', cep.is_required,
            'attrResult', cep.attr_result,
            'rowVersion', cep.row_version
          ) order by cep.sort_order, cep.id)
          from survey.checklist_entry_particular cep
          where cep.checklist_entry_id = ce.id
        ), '[]'::jsonb),
        'evidence', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', ev.id,
            'documentId', ev.document_id,
            'title', d.title,
            'caption', ev.caption,
            'uploadedAt', ev.uploaded_at
          ) order by ev.sort_order, ev.uploaded_at, ev.id)
          from survey.checklist_entry_evidence ev
          join core.document d on d.id = ev.document_id
          where ev.checklist_entry_id = ce.id
        ), '[]'::jsonb),
        'evidenceCount', (
          select count(*)::int from survey.checklist_entry_evidence ev where ev.checklist_entry_id = ce.id
        )
      ) order by coalesce(ce.section_number, cs.section_number) nulls last, ce.sort_order, ce.id)
      from survey.checklist_entry ce
      left join core.checklist_item ci on ci.id = ce.item_id
      left join core.checklist_section cs on cs.id = ci.section_id
      left join fleet.ship_breakdown_node sbn on sbn.id = ce.ship_breakdown_node_id
      left join iam.app_user cu on cu.id = ce.completed_by
      left join survey.job cj on cj.id = ce.carried_from_job_id
      left join core.org_unit cou on cou.id = cj.office_unit_id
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

  -- 7. ADR-0040: Checklist completeness gates (data-driven via core.checklist_result)
  -- 7a. Mandatory applicable before_approval entries still unexamined ('N' or 'PI' or null) on non-partial survey lines
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    left join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and ce.is_applicable is true
     and ce.is_mandatory is true
     and ce.completion_stage = 'before_approval'
     and coalesce(sl.execution_status::text, 'completed') <> 'partial'
     and (ce.result is null or cr.outcome = 'not_examined');
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_mandatory_unexamined',
      'count', v_cnt,
      'message', format('%s mandatory applicable checklist item(s) are not yet examined.', v_cnt)
    ));
  end if;

  -- 7b. Entries whose result requires a remark or N/A reason
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and ce.is_applicable is true
     and cr.requires_remark is true
     and nullif(btrim(coalesce(ce.remark, '')), '') is null
     and nullif(btrim(coalesce(ce.not_applicable_reason, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_remark_required',
      'count', v_cnt,
      'message', format('%s checklist item(s) require a remark or N/A justification.', v_cnt)
    ));
  end if;

  -- 7c. Deficient entries requiring a linked finding/condition
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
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
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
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

  return v_issues;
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
        'job_checklist_id', ce.job_checklist_id,
        'item_id', ce.item_id,
        'is_ad_hoc', ce.is_ad_hoc,
        'section_code', ce.section_code,
        'item_code', ce.item_code,
        'item_content', ce.item_content,
        'is_applicable', ce.is_applicable,
        'ship_breakdown_node_id', ce.ship_breakdown_node_id,
        'result', ce.result,
        'remark', ce.remark,
        'not_applicable_reason', ce.not_applicable_reason,
        'finding_line_id', ce.finding_line_id,
        'metadata', ce.metadata,
        'particulars', coalesce((
          select jsonb_agg(jsonb_build_object(
            'attr_key', cep.attr_key,
            'attr_result', cep.attr_result,
            'ship_breakdown_node_id', cep.ship_breakdown_node_id
          ) order by cep.sort_order, cep.id)
          from survey.checklist_entry_particular cep
          where cep.checklist_entry_id = ce.id
        ), '[]'::jsonb),
        'evidence_doc_ids', coalesce((
          select jsonb_agg(ev.document_id order by ev.sort_order, ev.id)
          from survey.checklist_entry_evidence ev
          where ev.checklist_entry_id = ce.id
        ), '[]'::jsonb)
      ) order by ce.id)
      from survey.checklist_entry ce
      where ce.job_id = p_job_id
        and ce.completion_stage = 'before_approval'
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

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

CREATE TABLE IF NOT EXISTS checklist_item_condition (
    id integer GENERATED ALWAYS AS IDENTITY,
    checklist_item_id integer NOT NULL,
    condition_type varchar(40) NOT NULL,
    condition_operator varchar(10) DEFAULT 'eq' NOT NULL,
    condition_value text NOT NULL,
    condition_group integer DEFAULT 1 NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT checklist_item_condition_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_item_condition_checklist_item_id_fkey FOREIGN KEY (checklist_item_id) REFERENCES checklist_item (id) ON DELETE CASCADE,
    CONSTRAINT checklist_item_condition_group_ck CHECK (condition_group >= 1),
    CONSTRAINT checklist_item_condition_op_ck CHECK (condition_operator::text IN ('eq'::character varying, 'neq'::character varying, 'in'::character varying, 'not_in'::character varying)),
    CONSTRAINT checklist_item_condition_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'flag_code'::character varying, 'notation_code'::character varying, 'space_type'::character varying))
);

CREATE INDEX IF NOT EXISTS checklist_item_condition_item_ix ON checklist_item_condition (checklist_item_id);

ALTER TABLE checklist_item_condition ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_item_condition_read ON checklist_item_condition FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS checklist_template_version (
    id uuid DEFAULT uuidv7(),
    report_template_code varchar(10) NOT NULL,
    version_number integer NOT NULL,
    status varchar(20) DEFAULT 'draft' NOT NULL,
    effective_from date,
    change_summary text,
    created_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    published_by uuid,
    published_at timestamptz,
    retired_by uuid,
    retired_at timestamptz,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT checklist_template_version_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_template_version_tpl_no_uk UNIQUE (report_template_code, version_number),
    CONSTRAINT checklist_template_version_report_template_code_fkey FOREIGN KEY (report_template_code) REFERENCES report_template (code) ON DELETE CASCADE,
    CONSTRAINT checklist_template_version_no_ck CHECK (version_number >= 1),
    CONSTRAINT checklist_template_version_status_ck CHECK (status::text IN ('draft'::character varying, 'published'::character varying, 'retired'::character varying))
);

CREATE UNIQUE INDEX IF NOT EXISTS checklist_template_version_one_draft_uk ON checklist_template_version (report_template_code) WHERE ((status)::text = 'draft'::text);

CREATE UNIQUE INDEX IF NOT EXISTS checklist_template_version_one_published_uk ON checklist_template_version (report_template_code) WHERE ((status)::text = 'published'::text);

CREATE INDEX IF NOT EXISTS checklist_template_version_tpl_ix ON checklist_template_version (report_template_code, version_number DESC);

ALTER TABLE checklist_template_version ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_template_version_read ON checklist_template_version FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE OR REPLACE TRIGGER checklist_item_condition_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_item_condition
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER checklist_item_condition_immutable_tr
    BEFORE INSERT OR UPDATE OR DELETE ON checklist_item_condition
    FOR EACH ROW
    EXECUTE FUNCTION private.assert_template_version_draft();

CREATE OR REPLACE TRIGGER checklist_template_version_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_template_version
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

ALTER TABLE checklist_item
ADD COLUMN completion_stage varchar(20) DEFAULT 'before_approval' NOT NULL CONSTRAINT checklist_item_completion_stage_ck CHECK (completion_stage::text IN ('before_approval'::character varying, 'after_approval'::character varying));

ALTER TABLE core.checklist_item ADD CONSTRAINT checklist_item_section_id_not_null NOT NULL section_id NOT VALID;

ALTER TABLE core.checklist_item VALIDATE CONSTRAINT checklist_item_section_id_not_null;

ALTER TABLE core.checklist_item ADD CONSTRAINT checklist_item_content_not_null NOT NULL content NOT VALID;

ALTER TABLE core.checklist_item VALIDATE CONSTRAINT checklist_item_content_not_null;

ALTER TABLE core.checklist_item ADD CONSTRAINT checklist_item_created_at_not_null NOT NULL created_at NOT VALID;

ALTER TABLE core.checklist_item VALIDATE CONSTRAINT checklist_item_created_at_not_null;

ALTER TABLE core.checklist_item ADD CONSTRAINT checklist_item_updated_at_not_null NOT NULL updated_at NOT VALID;

ALTER TABLE core.checklist_item VALIDATE CONSTRAINT checklist_item_updated_at_not_null;

ALTER TABLE core.checklist_item ADD CONSTRAINT checklist_item_is_active_not_null NOT NULL is_active NOT VALID;

ALTER TABLE core.checklist_item VALIDATE CONSTRAINT checklist_item_is_active_not_null;

ALTER TABLE checklist_item DROP CONSTRAINT checklist_item_referenced_item_id_fkey;

ALTER TABLE core.checklist_item
ADD CONSTRAINT checklist_item_referenced_item_id_fkey FOREIGN KEY (referenced_item_id) REFERENCES core.checklist_item (id) ON DELETE SET NULL NOT VALID;

ALTER TABLE core.checklist_item VALIDATE CONSTRAINT checklist_item_referenced_item_id_fkey;

CREATE OR REPLACE TRIGGER checklist_item_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_item
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER checklist_item_immutable_tr
    BEFORE INSERT OR UPDATE OR DELETE ON checklist_item
    FOR EACH ROW
    EXECUTE FUNCTION private.assert_template_version_draft();



ALTER TABLE checklist_item_particular ADD COLUMN min_value numeric;

ALTER TABLE checklist_item_particular ADD COLUMN max_value numeric;

CREATE OR REPLACE TRIGGER checklist_item_particular_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_item_particular
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER checklist_item_particular_immutable_tr
    BEFORE INSERT OR UPDATE OR DELETE ON checklist_item_particular
    FOR EACH ROW
    EXECUTE FUNCTION private.assert_template_version_draft();

ALTER TABLE checklist_result
ADD COLUMN outcome varchar(20) DEFAULT 'not_examined' NOT NULL CONSTRAINT checklist_result_outcome_ck CHECK (outcome::text IN ('satisfactory'::character varying, 'deficient'::character varying, 'not_applicable'::character varying, 'not_examined'::character varying));

ALTER TABLE checklist_result ADD COLUMN requires_remark boolean DEFAULT false NOT NULL;

ALTER TABLE checklist_result ADD COLUMN requires_finding boolean DEFAULT false NOT NULL;

ALTER TABLE checklist_result ADD COLUMN credits_breakdown_item boolean DEFAULT false NOT NULL;

ALTER TABLE checklist_result ADD COLUMN sort_order integer DEFAULT 0 NOT NULL;

CREATE OR REPLACE TRIGGER checklist_result_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_result
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

ALTER TABLE checklist_section DROP COLUMN survey_catalog_id;

ALTER TABLE checklist_section DROP COLUMN report_template_code;

ALTER TABLE checklist_section
ADD COLUMN template_version_id uuid NOT NULL CONSTRAINT checklist_section_template_version_id_fkey REFERENCES checklist_template_version (id) ON DELETE CASCADE;

ALTER TABLE checklist_section ADD COLUMN sort_order integer DEFAULT 0 NOT NULL;

ALTER TABLE core.checklist_section ADD CONSTRAINT checklist_section_is_active_not_null NOT NULL is_active NOT VALID;

ALTER TABLE core.checklist_section VALIDATE CONSTRAINT checklist_section_is_active_not_null;

ALTER TABLE checklist_section
ADD CONSTRAINT checklist_section_ver_code_uk UNIQUE (template_version_id, code);

ALTER TABLE checklist_section
ADD CONSTRAINT checklist_section_ver_num_uk UNIQUE (template_version_id, section_number);

CREATE OR REPLACE TRIGGER checklist_section_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_section
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER checklist_section_immutable_tr
    BEFORE INSERT OR UPDATE OR DELETE ON checklist_section
    FOR EACH ROW
    EXECUTE FUNCTION private.assert_template_version_draft();

DROP INDEX IF EXISTS checklist_section_catalog_id_ix;

DROP INDEX IF EXISTS checklist_section_template_ix;



CREATE OR REPLACE TRIGGER report_template_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON report_template
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

GRANT SELECT ON TABLE checklist_item_condition TO ext_user;

GRANT SELECT ON TABLE checklist_item_condition TO int_auditor;

GRANT SELECT ON TABLE checklist_item_condition TO int_compliance;

GRANT SELECT ON TABLE checklist_item_condition TO int_coordinator;

GRANT SELECT ON TABLE checklist_item_condition TO int_finance;

GRANT SELECT ON TABLE checklist_item_condition TO int_hr;

GRANT SELECT ON TABLE checklist_item_condition TO int_manager;

GRANT SELECT ON TABLE checklist_item_condition TO int_surveyor;

GRANT SELECT ON TABLE checklist_item_condition TO int_sysadmin;

GRANT SELECT ON TABLE checklist_item_condition TO int_training;

GRANT SELECT ON TABLE checklist_item_condition TO int_viewer;

GRANT SELECT ON TABLE checklist_template_version TO ext_user;

GRANT SELECT ON TABLE checklist_template_version TO int_auditor;

GRANT SELECT ON TABLE checklist_template_version TO int_compliance;

GRANT SELECT ON TABLE checklist_template_version TO int_coordinator;

GRANT SELECT ON TABLE checklist_template_version TO int_finance;

GRANT SELECT ON TABLE checklist_template_version TO int_hr;

GRANT SELECT ON TABLE checklist_template_version TO int_manager;

GRANT SELECT ON TABLE checklist_template_version TO int_surveyor;

GRANT SELECT ON TABLE checklist_template_version TO int_sysadmin;

GRANT SELECT ON TABLE checklist_template_version TO int_training;

GRANT SELECT ON TABLE checklist_template_version TO int_viewer;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

CREATE TABLE IF NOT EXISTS checklist_entry_evidence (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    checklist_entry_id bigint NOT NULL,
    document_id uuid NOT NULL,
    caption text,
    sort_order integer DEFAULT 0 NOT NULL,
    uploaded_by uuid NOT NULL,
    uploaded_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT checklist_entry_evidence_pk PRIMARY KEY (id),
    CONSTRAINT checklist_entry_evidence_entry_doc_uk UNIQUE (checklist_entry_id, document_id),
    CONSTRAINT checklist_entry_evidence_entry_fk FOREIGN KEY (checklist_entry_id) REFERENCES checklist_entry (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS checklist_entry_evidence_doc_ix ON checklist_entry_evidence (document_id);

CREATE INDEX IF NOT EXISTS checklist_entry_evidence_entry_ix ON checklist_entry_evidence (checklist_entry_id);

CREATE INDEX IF NOT EXISTS checklist_entry_evidence_job_ix ON checklist_entry_evidence (job_id);

ALTER TABLE checklist_entry_evidence ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_entry_evidence_staff_read ON checklist_entry_evidence FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

CREATE TABLE IF NOT EXISTS job_checklist (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    survey_line_id uuid NOT NULL,
    template_version_id uuid,
    template_code varchar(10),
    template_version_number integer,
    target_flag_code varchar(3),
    applicability_snapshot jsonb DEFAULT '{}' NOT NULL,
    generated_by uuid,
    generated_at timestamptz DEFAULT now() NOT NULL,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT job_checklist_pk PRIMARY KEY (id),
    CONSTRAINT job_checklist_line_uk UNIQUE (job_id, survey_line_id)
);

CREATE INDEX IF NOT EXISTS job_checklist_job_ix ON job_checklist (job_id);

CREATE INDEX IF NOT EXISTS job_checklist_tpl_ver_ix ON job_checklist (template_version_id);

ALTER TABLE job_checklist ENABLE ROW LEVEL SECURITY;

CREATE POLICY job_checklist_staff_read ON job_checklist FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

ALTER TABLE checklist_entry_evidence
ADD CONSTRAINT checklist_entry_evidence_doc_fk FOREIGN KEY (document_id) REFERENCES core.document (id) ON DELETE RESTRICT;

ALTER TABLE checklist_entry_evidence
ADD CONSTRAINT checklist_entry_evidence_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE RESTRICT;

ALTER TABLE checklist_entry_evidence
ADD CONSTRAINT checklist_entry_evidence_user_fk FOREIGN KEY (uploaded_by) REFERENCES iam.app_user (id);

ALTER TABLE job_checklist
ADD CONSTRAINT job_checklist_generated_by_fk FOREIGN KEY (generated_by) REFERENCES iam.app_user (id);

ALTER TABLE job_checklist
ADD CONSTRAINT job_checklist_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE RESTRICT;

ALTER TABLE job_checklist
ADD CONSTRAINT job_checklist_line_fk FOREIGN KEY (job_id, survey_line_id) REFERENCES survey_line (job_id, id) ON DELETE CASCADE;

ALTER TABLE job_checklist
ADD CONSTRAINT job_checklist_target_flag_fk FOREIGN KEY (target_flag_code) REFERENCES core.flag (code);

ALTER TABLE job_checklist
ADD CONSTRAINT job_checklist_tpl_ver_fk FOREIGN KEY (template_version_id) REFERENCES core.checklist_template_version (id) ON DELETE RESTRICT;

ALTER TABLE job_checklist
ADD CONSTRAINT job_checklist_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

CREATE OR REPLACE TRIGGER checklist_entry_evidence_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_entry_evidence
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER job_checklist_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON job_checklist
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

ALTER TABLE checklist_entry
ADD COLUMN job_checklist_id uuid CONSTRAINT checklist_entry_jc_fk REFERENCES job_checklist (id) ON DELETE CASCADE;

ALTER TABLE checklist_entry ADD COLUMN is_ad_hoc boolean DEFAULT false NOT NULL;

ALTER TABLE checklist_entry ADD COLUMN section_code varchar(50);

ALTER TABLE checklist_entry ADD COLUMN section_number varchar(20);

ALTER TABLE checklist_entry ADD COLUMN section_title text;

ALTER TABLE checklist_entry ADD COLUMN item_code varchar(100);

ALTER TABLE checklist_entry ADD COLUMN item_content text;

ALTER TABLE checklist_entry ADD COLUMN reg_reference text;

ALTER TABLE checklist_entry ADD COLUMN is_mandatory boolean DEFAULT true NOT NULL;

ALTER TABLE checklist_entry
ADD COLUMN completion_stage varchar(20) DEFAULT 'before_approval' NOT NULL CONSTRAINT checklist_entry_completion_stage_ck CHECK (completion_stage::text IN ('before_approval'::character varying, 'after_approval'::character varying));

ALTER TABLE checklist_entry ADD COLUMN sort_order integer DEFAULT 0 NOT NULL;

ALTER TABLE checklist_entry ADD COLUMN is_applicable boolean DEFAULT true NOT NULL;

ALTER TABLE checklist_entry ADD COLUMN applicable_reason text;

ALTER TABLE checklist_entry ADD COLUMN remark text;

ALTER TABLE checklist_entry ADD COLUMN not_applicable_reason text;

ALTER TABLE checklist_entry
ADD COLUMN finding_line_id uuid CONSTRAINT checklist_entry_finding_fk REFERENCES finding_line (id) ON DELETE SET NULL;

ALTER TABLE checklist_entry
ADD COLUMN completed_by uuid CONSTRAINT checklist_entry_completed_by_fk REFERENCES iam.app_user (id);

ALTER TABLE checklist_entry ADD COLUMN completed_at timestamptz;

ALTER TABLE checklist_entry
ADD COLUMN carried_from_job_id uuid CONSTRAINT checklist_entry_carried_job_fk REFERENCES job (id) ON DELETE SET NULL;

ALTER TABLE checklist_entry ADD COLUMN updated_at timestamptz DEFAULT now() NOT NULL;

ALTER TABLE checklist_entry
ADD COLUMN updated_by uuid CONSTRAINT checklist_entry_updated_by_fk REFERENCES iam.app_user (id);

ALTER TABLE checklist_entry ADD COLUMN row_version integer DEFAULT 1 NOT NULL;

ALTER TABLE survey.checklist_entry
ADD CONSTRAINT checklist_entry_ad_hoc_ck CHECK (is_ad_hoc IS FALSE OR is_ad_hoc IS TRUE AND item_id IS NULL AND NULLIF(btrim(COALESCE(item_content, ''::text)), ''::text) IS NOT NULL) NOT VALID;

ALTER TABLE survey.checklist_entry VALIDATE CONSTRAINT checklist_entry_ad_hoc_ck;









ALTER TABLE checklist_entry_particular ADD COLUMN min_value numeric;

ALTER TABLE checklist_entry_particular ADD COLUMN max_value numeric;

ALTER TABLE checklist_entry_particular
ADD COLUMN updated_by uuid CONSTRAINT checklist_entry_particular_updated_by_fk REFERENCES iam.app_user (id);

ALTER TABLE checklist_entry_particular ADD COLUMN row_version integer DEFAULT 1 NOT NULL;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_auditor;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_compliance;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_coordinator;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_finance;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_hr;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_manager;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_surveyor;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_sysadmin;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_training;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_viewer;

GRANT SELECT ON TABLE job_checklist TO int_auditor;

GRANT SELECT ON TABLE job_checklist TO int_compliance;

GRANT SELECT ON TABLE job_checklist TO int_coordinator;

GRANT SELECT ON TABLE job_checklist TO int_finance;

GRANT SELECT ON TABLE job_checklist TO int_hr;

GRANT SELECT ON TABLE job_checklist TO int_manager;

GRANT SELECT ON TABLE job_checklist TO int_surveyor;

GRANT SELECT ON TABLE job_checklist TO int_sysadmin;

GRANT SELECT ON TABLE job_checklist TO int_training;

GRANT SELECT ON TABLE job_checklist TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_breakdown_template_node_id integer, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer) TO PUBLIC;

GRANT EXECUTE ON FUNCTION checklist_section_upsert(p_report_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer) TO PUBLIC;

GRANT EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb) TO PUBLIC;

GRANT EXECUTE ON FUNCTION job_report_checklist_particular_update(p_particular_id bigint, p_attr_result text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION job_report_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid) TO PUBLIC;

GRANT EXECUTE ON FUNCTION job_survey_line_initialize(p_survey_line_id uuid, p_report_template_code text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION report_template_detail(p_code text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_breakdown_template_node_id integer, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_breakdown_template_node_id integer, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer) FROM int_manager;

REVOKE EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_breakdown_template_node_id integer, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION checklist_section_upsert(p_report_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION checklist_section_upsert(p_report_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer) FROM int_manager;

REVOKE EXECUTE ON FUNCTION checklist_section_upsert(p_report_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb) FROM int_manager;

REVOKE EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION job_report_checklist_particular_update(p_particular_id bigint, p_attr_result text) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION job_report_checklist_particular_update(p_particular_id bigint, p_attr_result text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION job_report_checklist_particular_update(p_particular_id bigint, p_attr_result text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION job_report_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION job_report_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid) FROM int_manager;

REVOKE EXECUTE ON FUNCTION job_report_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION job_survey_line_initialize(p_survey_line_id uuid, p_report_template_code text) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION job_survey_line_initialize(p_survey_line_id uuid, p_report_template_code text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION job_survey_line_initialize(p_survey_line_id uuid, p_report_template_code text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION report_template_detail(p_code text) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION report_template_detail(p_code text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION report_template_detail(p_code text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION report_template_detail(p_code text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION report_template_detail(p_code text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION report_template_detail(p_code text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION report_template_detail(p_code text) FROM int_viewer;

DROP FUNCTION IF EXISTS report_template_detail(text);

DROP FUNCTION IF EXISTS job_survey_line_initialize(uuid, text);

DROP FUNCTION IF EXISTS job_report_checklist_section_batch_result(uuid, uuid, text, integer, uuid);

DROP FUNCTION IF EXISTS job_report_checklist_particular_update(bigint, text);

DROP FUNCTION IF EXISTS job_report_checklist_entry_upsert(uuid, uuid, bigint, integer, uuid, text, jsonb);

DROP FUNCTION IF EXISTS checklist_section_upsert(text, text, text, text, text, integer);

DROP FUNCTION IF EXISTS checklist_item_upsert(integer, integer, text, text, text, integer, integer, text, boolean, integer, integer);

CREATE OR REPLACE FUNCTION checklist_item_condition_delete(
    p_condition_id integer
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
  perform private.set_change_context('Delete checklist item applicability condition', null);
  delete from core.checklist_item_condition where id = p_condition_id;
  return p_condition_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_item_condition_upsert(
    p_checklist_item_id integer,
    p_condition_type text,
    p_condition_value text,
    p_condition_operator text DEFAULT 'eq',
    p_condition_group integer DEFAULT 1,
    p_condition_id integer DEFAULT NULL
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
  perform private.set_change_context('Upsert checklist item applicability condition', null);

  if p_condition_id is null then
    insert into core.checklist_item_condition (
      checklist_item_id, condition_type, condition_operator, condition_value, condition_group
    ) values (
      p_checklist_item_id, btrim(p_condition_type), coalesce(nullif(btrim(p_condition_operator), ''), 'eq'),
      btrim(p_condition_value), coalesce(p_condition_group, 1)
    ) returning id into v_id;
  else
    update core.checklist_item_condition
       set condition_type = btrim(p_condition_type),
           condition_operator = coalesce(nullif(btrim(p_condition_operator), ''), condition_operator),
           condition_value = btrim(p_condition_value),
           condition_group = coalesce(p_condition_group, condition_group)
     where id = p_condition_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_item_particular_delete(
    p_particular_id integer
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
  perform private.set_change_context('Delete checklist item particular', null);
  delete from core.checklist_item_particular where id = p_particular_id;
  return p_particular_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_item_particular_upsert(
    p_checklist_item_id integer,
    p_attr_key text,
    p_attr_title text,
    p_data_type core.data_type_enum DEFAULT 'text'::core.data_type_enum,
    p_unit text DEFAULT NULL,
    p_default_value text DEFAULT NULL,
    p_selection_options jsonb DEFAULT NULL,
    p_min_value numeric DEFAULT NULL,
    p_max_value numeric DEFAULT NULL,
    p_is_required boolean DEFAULT true,
    p_sort_order integer DEFAULT 0,
    p_particular_id integer DEFAULT NULL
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
  perform private.set_change_context('Upsert checklist item particular', null);

  if p_particular_id is null then
    insert into core.checklist_item_particular (
      checklist_item_id, attr_key, attr_title, data_type, unit,
      default_value, selection_options, min_value, max_value, is_required, sort_order
    ) values (
      p_checklist_item_id, btrim(p_attr_key), btrim(p_attr_title), coalesce(p_data_type, 'text'),
      nullif(btrim(p_unit), ''), nullif(btrim(p_default_value), ''), p_selection_options,
      p_min_value, p_max_value, coalesce(p_is_required, true), coalesce(p_sort_order, 0)
    ) returning id into v_id;
  else
    update core.checklist_item_particular
       set attr_key = btrim(p_attr_key),
           attr_title = btrim(p_attr_title),
           data_type = coalesce(p_data_type, data_type),
           unit = nullif(btrim(p_unit), ''),
           default_value = nullif(btrim(p_default_value), ''),
           selection_options = p_selection_options,
           min_value = p_min_value,
           max_value = p_max_value,
           is_required = coalesce(p_is_required, is_required),
           sort_order = coalesce(p_sort_order, sort_order),
           updated_at = now()
     where id = p_particular_id
     returning id into v_id;
  end if;
  return v_id;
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
    p_item_id integer DEFAULT NULL,
    p_completion_stage text DEFAULT 'before_approval'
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
      breakdown_template_node_id, required_notation_id, reg_reference, is_mandatory, completion_stage, sort_order
    ) values (
      p_section_id, nullif(btrim(p_code), ''), p_item_number, left(p_content, 1000), p_description,
      p_breakdown_template_node_id, p_required_notation_id, p_reg_reference, coalesce(p_is_mandatory, true), coalesce(nullif(btrim(p_completion_stage), ''), 'before_approval'), coalesce(p_sort_order, 0)
    ) returning id into v_id;
  else
    update core.checklist_item
       set code = nullif(btrim(p_code), ''),
           item_number = p_item_number,
           content = left(p_content, 1000),
           description = p_description,
           breakdown_template_node_id = p_breakdown_template_node_id,
           required_notation_id = p_required_notation_id,
           reg_reference = p_reg_reference,
           is_mandatory = coalesce(p_is_mandatory, true),
           completion_stage = coalesce(nullif(btrim(p_completion_stage), ''), completion_stage),
           sort_order = coalesce(p_sort_order, 0),
           updated_at = now()
     where id = p_item_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_section_upsert(
    p_report_template_code text,
    p_code text,
    p_section_number text,
    p_title text,
    p_description text DEFAULT NULL,
    p_section_id integer DEFAULT NULL,
    p_template_version_id uuid DEFAULT NULL,
    p_sort_order integer DEFAULT 0
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ver_id uuid;
  v_id integer;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');

  if p_section_id is null then
    if p_template_version_id is not null then
      v_ver_id := p_template_version_id;
    else
      select id into v_ver_id
        from core.checklist_template_version
       where report_template_code = p_report_template_code
         and status = 'draft'
       limit 1;
    end if;
    if v_ver_id is null then
      raise exception 'draft_template_version_required: clone published version to draft before editing'
        using errcode = '22023';
    end if;
    perform private.set_change_context('Create checklist section', null);
    insert into core.checklist_section (
      template_version_id, code, section_number, title, description, sort_order
    ) values (
      v_ver_id, btrim(p_code), btrim(p_section_number), btrim(p_title), p_description, coalesce(p_sort_order, 0)
    ) returning id into v_id;
  else
    perform private.set_change_context('Update checklist section', null);
    update core.checklist_section
       set code = btrim(p_code),
           section_number = btrim(p_section_number),
           title = btrim(p_title),
           description = p_description,
           sort_order = coalesce(p_sort_order, sort_order)
     where id = p_section_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_template_version_clone(
    p_source_version_id uuid,
    p_change_summary text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_src core.checklist_template_version;
  v_next_no integer;
  v_new_ver_id uuid;
  v_sec record;
  v_new_sec_id integer;
  v_item record;
  v_new_item_id integer;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');

  select * into v_src from core.checklist_template_version where id = p_source_version_id;
  if not found then
    raise exception 'template_version_not_found' using errcode = 'P0002';
  end if;

  if exists (
    select 1 from core.checklist_template_version
     where report_template_code = v_src.report_template_code
       and status = 'draft'
  ) then
    raise exception 'draft_version_already_exists' using errcode = '23505';
  end if;

  select coalesce(max(version_number), 0) + 1
    into v_next_no
    from core.checklist_template_version
   where report_template_code = v_src.report_template_code;

  perform private.set_change_context('Clone checklist template version ' || v_src.report_template_code || ' v' || v_next_no, null);

  insert into core.checklist_template_version (
    report_template_code, version_number, status, change_summary, created_by
  ) values (
    v_src.report_template_code, v_next_no, 'draft',
    coalesce(nullif(btrim(p_change_summary), ''), 'Cloned from v' || v_src.version_number),
    private.uid()
  ) returning id into v_new_ver_id;

  for v_sec in
    select * from core.checklist_section
     where template_version_id = p_source_version_id
     order by sort_order, section_number, id
  loop
    insert into core.checklist_section (
      template_version_id, code, section_number, title, description, sort_order, is_active
    ) values (
      v_new_ver_id, v_sec.code, v_sec.section_number, v_sec.title, v_sec.description, v_sec.sort_order, v_sec.is_active
    ) returning id into v_new_sec_id;

    for v_item in
      select * from core.checklist_item
       where section_id = v_sec.id
       order by sort_order, item_number, id
    loop
      insert into core.checklist_item (
        section_id, code, item_number, content, description,
        breakdown_template_node_id, required_notation_id, reg_reference,
        is_mandatory, completion_stage, sort_order, is_active
      ) values (
        v_new_sec_id, v_item.code, v_item.item_number, v_item.content, v_item.description,
        v_item.breakdown_template_node_id, v_item.required_notation_id, v_item.reg_reference,
        v_item.is_mandatory, v_item.completion_stage, v_item.sort_order, v_item.is_active
      ) returning id into v_new_item_id;

      insert into core.checklist_item_particular (
        checklist_item_id, attr_key, attr_title, data_type, unit,
        default_value, selection_options, min_value, max_value,
        is_required, sort_order, description
      )
      select
        v_new_item_id, attr_key, attr_title, data_type, unit,
        default_value, selection_options, min_value, max_value,
        is_required, sort_order, description
      from core.checklist_item_particular
      where checklist_item_id = v_item.id
      order by sort_order, id;

      insert into core.checklist_item_condition (
        checklist_item_id, condition_type, condition_operator, condition_value, condition_group
      )
      select
        v_new_item_id, condition_type, condition_operator, condition_value, condition_group
      from core.checklist_item_condition
      where checklist_item_id = v_item.id
      order by condition_group, id;
    end loop;
  end loop;

  return v_new_ver_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_template_version_preview_ship(
    p_version_id uuid,
    p_ship_id uuid,
    p_target_flag_code text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_items jsonb;
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'itemId', ci.id,
    'sectionCode', cs.code,
    'sectionTitle', cs.title,
    'itemCode', ci.code,
    'itemContent', ci.content,
    'isApplicable', app.is_applicable,
    'reason', app.reason
  ) order by cs.sort_order, cs.section_number, ci.sort_order, ci.item_number, ci.id), '[]'::jsonb)
    into v_items
    from core.checklist_item ci
    join core.checklist_section cs on cs.id = ci.section_id
    cross join lateral private.evaluate_item_applicability(ci.id, p_ship_id, p_target_flag_code) app
   where cs.template_version_id = p_version_id
     and cs.is_active is true
     and ci.is_active is true;

  return v_items;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_template_version_publish(
    p_version_id uuid,
    p_effective_from date DEFAULT CURRENT_DATE,
    p_change_summary text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ver core.checklist_template_version;
  v_item_count integer;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');

  select * into v_ver from core.checklist_template_version where id = p_version_id for update;
  if not found then
    raise exception 'template_version_not_found' using errcode = 'P0002';
  end if;
  if v_ver.status <> 'draft' then
    raise exception 'only_draft_version_can_be_published' using errcode = '22023';
  end if;

  select count(*)::int into v_item_count
    from core.checklist_item ci
    join core.checklist_section cs on cs.id = ci.section_id
   where cs.template_version_id = p_version_id
     and cs.is_active is true
     and ci.is_active is true;
  if v_item_count = 0 then
    raise exception 'template_version_has_no_active_items' using errcode = '22023';
  end if;

  perform private.set_change_context('Publish checklist template version ' || v_ver.report_template_code || ' v' || v_ver.version_number, null);

  -- Retire any existing published version for this template
  update core.checklist_template_version
     set status = 'retired',
         retired_by = private.uid(),
         retired_at = now(),
         row_version = row_version + 1
   where report_template_code = v_ver.report_template_code
     and status = 'published';

  update core.checklist_template_version
     set status = 'published',
         effective_from = coalesce(p_effective_from, current_date),
         change_summary = coalesce(nullif(btrim(p_change_summary), ''), change_summary),
         published_by = private.uid(),
         published_at = now(),
         row_version = row_version + 1
   where id = p_version_id;

  update core.report_template
     set status = 'published',
         version = v_ver.version_number::text || '.0',
         is_active = true,
         updated_at = now(),
         row_version = row_version + 1
   where code = v_ver.report_template_code;

  return p_version_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_template_version_retire(
    p_version_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ver core.checklist_template_version;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');

  select * into v_ver from core.checklist_template_version where id = p_version_id for update;
  if not found then
    raise exception 'template_version_not_found' using errcode = 'P0002';
  end if;
  if v_ver.status <> 'published' then
    raise exception 'only_published_version_can_be_retired' using errcode = '22023';
  end if;

  perform private.set_change_context('Retire checklist template version ' || v_ver.report_template_code || ' v' || v_ver.version_number, null);

  update core.checklist_template_version
     set status = 'retired',
         retired_by = private.uid(),
         retired_at = now(),
         row_version = row_version + 1
   where id = p_version_id;

  return p_version_id;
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
    is_applicable, result, report_by, updated_by
  ) values (
    p_job_id, p_survey_line_id, v_jc_id, null, p_ship_breakdown_node_id,
    true, 'ADHOC', '99', coalesce(nullif(btrim(p_section_title), ''), 'Additional / Ad-Hoc Items'),
    null, left(v_content, 1000), nullif(btrim(p_reg_reference), ''), coalesce(p_is_mandatory, true), 999,
    true, 'N', private.uid(), private.uid()
  ) returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_checklist_entry_create_finding(
    p_entry_id bigint,
    p_finding_type text DEFAULT 'C',
    p_subject text DEFAULT NULL,
    p_body text DEFAULT NULL,
    p_due_date date DEFAULT NULL,
    p_severity text DEFAULT NULL,
    p_is_private boolean DEFAULT false
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ce survey.checklist_entry;
  v_org_id uuid;
  v_fl_id uuid;
  v_subj text;
  v_txt text;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_ce from survey.checklist_entry where id = p_entry_id for update;
  if not found then
    raise exception 'checklist_entry_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_report_editable(v_ce.job_id);
  select org_id into v_org_id from survey.job where id = v_ce.job_id;
  perform private.set_change_context('Create finding from deficient checklist entry', v_org_id);

  v_subj := coalesce(
    nullif(btrim(p_subject), ''),
    left(coalesce(v_ce.item_code || ': ', '') || coalesce(v_ce.item_content, 'Checklist deficiency'), 200)
  );
  v_txt := coalesce(
    nullif(btrim(p_body), ''),
    nullif(btrim(v_ce.remark), ''),
    coalesce(v_ce.item_content, 'Deficiency recorded during checklist inspection.')
  );

  insert into survey.finding_line (
    job_id, finding_type, is_private, due_date, status, severity,
    subject, body, reference, ship_breakdown_node_id
  ) values (
    v_ce.job_id, coalesce(p_finding_type, 'C'), coalesce(p_is_private, false),
    p_due_date, 'A', p_severity, v_subj, v_txt, v_ce.reg_reference, v_ce.ship_breakdown_node_id
  ) returning id into v_fl_id;

  update survey.checklist_entry
     set finding_line_id = v_fl_id,
         result = coalesce(nullif(result, 'N'), 'D'),
         remark = coalesce(nullif(btrim(remark), ''), v_txt),
         updated_at = now(),
         updated_by = private.uid(),
         row_version = row_version + 1
   where id = p_entry_id;

  return v_fl_id;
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
  perform private.assert_report_editable(v_ce.job_id);

  select * into v_doc from core.document where id = p_document_id;
  if not found or v_doc.entity_type <> 'survey_job' or v_doc.entity_id <> v_ce.job_id then
    raise exception 'invalid_evidence_document: document must belong to the same survey job'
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

CREATE OR REPLACE FUNCTION job_checklist_evidence_remove(
    p_evidence_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ev survey.checklist_entry_evidence;
  v_org_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_ev from survey.checklist_entry_evidence where id = p_evidence_id;
  if not found then
    raise exception 'checklist_evidence_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_report_editable(v_ev.job_id);
  select org_id into v_org_id from survey.job where id = v_ev.job_id;
  perform private.set_change_context('Remove checklist entry evidence', v_org_id);

  delete from survey.checklist_entry_evidence where id = p_evidence_id;
  return p_evidence_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_checklist_import_catalog_items(
    p_survey_line_id uuid,
    p_item_ids integer[],
    p_target_flag_code text DEFAULT NULL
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
  v_jc_id uuid;
  v_item record;
  v_app record;
  v_entry_id bigint;
  v_created int := 0;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_sl from survey.survey_line where id = p_survey_line_id for update;
  if not found then
    raise exception 'survey_line_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_report_editable(v_sl.job_id);
  select * into v_job from survey.job where id = v_sl.job_id;
  perform private.set_change_context('Import published catalogue checklist items', v_job.org_id);

  insert into survey.job_checklist (job_id, survey_line_id, generated_by, updated_by)
  values (v_sl.job_id, v_sl.id, private.uid(), private.uid())
  on conflict (job_id, survey_line_id) do update
     set updated_at = now(), updated_by = private.uid()
  returning id into v_jc_id;

  for v_item in
    select ci.*, cs.code as sec_code, cs.section_number as sec_number, cs.title as sec_title
      from core.checklist_item ci
      join core.checklist_section cs on cs.id = ci.section_id
      join core.checklist_template_version v on v.id = cs.template_version_id
     where ci.id = any (p_item_ids)
       and v.status = 'published'
       and ci.is_active is true
     order by cs.section_number, ci.sort_order, ci.id
  loop
    select * into v_app
      from private.evaluate_item_applicability(v_item.id, v_job.ship_id, p_target_flag_code);

    v_entry_id := null;
    insert into survey.checklist_entry (
      job_id, survey_line_id, job_checklist_id, survey_audit_id, item_id,
      is_ad_hoc, section_code, section_number, section_title, item_code, item_content,
      reg_reference, is_mandatory, sort_order, is_applicable, applicable_reason,
      result, report_by, updated_by
    ) values (
      v_sl.job_id, v_sl.id, v_jc_id, v_sl.survey_audit_id, v_item.id,
      false, v_item.sec_code, v_item.sec_number, v_item.sec_title, v_item.code, v_item.content,
      v_item.reg_reference, v_item.is_mandatory, v_item.sort_order,
      coalesce(v_app.is_applicable, true), v_app.reason,
      case when coalesce(v_app.is_applicable, true) then 'N' else 'NA' end,
      private.uid(), private.uid()
    )
    on conflict do nothing
    returning id into v_entry_id;

    if v_entry_id is not null then
      v_created := v_created + 1;
      insert into survey.checklist_entry_particular (
        checklist_entry_id, source_particular_id,
        attr_key, attr_title, data_type, unit, selection_options,
        min_value, max_value, is_required, sort_order, attr_result, updated_by
      )
      select
        v_entry_id, p.id,
        p.attr_key, p.attr_title, p.data_type, p.unit, p.selection_options,
        p.min_value, p.max_value, p.is_required, p.sort_order, p.default_value, private.uid()
      from core.checklist_item_particular p
      where p.checklist_item_id = v_item.id
      order by p.sort_order, p.id;
    end if;
  end loop;

  return jsonb_build_object('surveyLineId', p_survey_line_id, 'entriesCreated', v_created);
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
  v_is_completed boolean := false;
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

  if v_report_status not in ('approved', 'released') then
    raise exception 'post_approval_update_requires_approved_or_released_report'
      using errcode = '22023';
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = v_ce.job_id
       and jp.user_id = v_uid
       and jp.is_monitor is false
  ) into v_is_participant;

  if v_uid <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and not v_is_participant
     and v_role not in ('int_manager', 'int_compliance') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select exists (
    select 1 from core.checklist_result cr
     where cr.code = p_result
       and cr.outcome in ('satisfactory', 'not_applicable')
  ) into v_is_completed;

  perform private.set_change_context('Post-approval checklist item update', v_job.org_id);

  update survey.checklist_entry
     set result = p_result,
         remark = case when p_remark is not null then nullif(btrim(p_remark), '') else remark end,
         not_applicable_reason = case when p_not_applicable_reason is not null then nullif(btrim(p_not_applicable_reason), '') else not_applicable_reason end,
         completed_by = case when v_is_completed then v_uid else null end,
         completed_at = case when v_is_completed then now() else null end,
         report_by = v_uid,
         report_at = now(),
         updated_at = now(),
         updated_by = v_uid,
         row_version = row_version + 1
   where id = p_entry_id;

  return p_entry_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_checklist_previous_particulars(
    p_job_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship_id uuid;
  v_result jsonb;
begin
  if private.active_role() = 'ext_user' or not private.can_read_job(p_job_id) then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  select ship_id into v_ship_id from survey.job where id = p_job_id;
  if v_ship_id is null then
    return '[]'::jsonb;
  end if;

  select coalesce(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    into v_result
    from (
      select distinct on (ce.item_id, ce.ship_breakdown_node_id, cep.attr_key)
        ce.item_id as "itemId",
        ce.ship_breakdown_node_id as "shipBreakdownNodeId",
        cep.attr_key as "attrKey",
        cep.attr_result as "attrResult",
        cep.unit as "unit",
        jr.released_at as "releasedAt",
        j.job_number as "jobNumber"
      from survey.checklist_entry_particular cep
      join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
      join survey.job j on j.id = ce.job_id
      join survey.job_report jr on jr.job_id = j.id and jr.status = 'released'
     where j.ship_id = v_ship_id
       and j.id <> p_job_id
       and ce.item_id is not null
       and nullif(btrim(coalesce(cep.attr_result, '')), '') is not null
     order by ce.item_id, ce.ship_breakdown_node_id, cep.attr_key, jr.released_at desc
    ) t;

  return v_result;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_checklist_entry_upsert(
    p_job_id uuid,
    p_survey_line_id uuid,
    p_entry_id bigint DEFAULT NULL,
    p_item_id integer DEFAULT NULL,
    p_ship_breakdown_node_id uuid DEFAULT NULL,
    p_result text DEFAULT NULL,
    p_metadata jsonb DEFAULT NULL,
    p_remark text DEFAULT NULL,
    p_not_applicable_reason text DEFAULT NULL,
    p_finding_line_id uuid DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL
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
  v_cur survey.checklist_entry;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  perform private.assert_report_editable(p_job_id);
  select org_id into v_org_id from survey.job where id = p_job_id;
  perform private.set_change_context('Update report checklist entry', v_org_id);

  if p_entry_id is null then
    insert into survey.checklist_entry (
      job_id, survey_line_id, item_id, ship_breakdown_node_id, result,
      remark, not_applicable_reason, finding_line_id, metadata,
      report_by, report_at, updated_at, updated_by
    ) values (
      p_job_id, p_survey_line_id, p_item_id, p_ship_breakdown_node_id,
      coalesce(p_result, 'N'), p_remark, p_not_applicable_reason, p_finding_line_id,
      coalesce(p_metadata, '{}'::jsonb), private.uid(), now(), now(), private.uid()
    ) returning id into v_id;
  else
    select * into v_cur
      from survey.checklist_entry
     where id = p_entry_id
       and job_id = p_job_id
       for update;
    if not found then
      raise exception 'checklist_entry_not_found' using errcode = 'P0002';
    end if;
    if p_expected_row_version is not null and v_cur.row_version <> p_expected_row_version then
      raise exception 'stale_row_version: checklist entry was modified by another user'
        using errcode = '40001';
    end if;

    update survey.checklist_entry
       set result = coalesce(p_result, result),
           metadata = coalesce(p_metadata, metadata),
           ship_breakdown_node_id = coalesce(p_ship_breakdown_node_id, ship_breakdown_node_id),
           remark = case when p_remark is not null then nullif(btrim(p_remark), '') else remark end,
           not_applicable_reason = case when p_not_applicable_reason is not null then nullif(btrim(p_not_applicable_reason), '') else not_applicable_reason end,
           finding_line_id = coalesce(p_finding_line_id, finding_line_id),
           completed_by = case
             when p_result is null then completed_by
             when exists (select 1 from core.checklist_result cr where cr.code = p_result and cr.outcome in ('satisfactory', 'not_applicable')) then private.uid()
             else null
           end,
           completed_at = case
             when p_result is null then completed_at
             when exists (select 1 from core.checklist_result cr where cr.code = p_result and cr.outcome in ('satisfactory', 'not_applicable')) then now()
             else null
           end,
           carried_from_job_id = case when p_result is not null then null else carried_from_job_id end,
           report_by = private.uid(),
           report_at = now(),
           updated_at = now(),
           updated_by = private.uid(),
           row_version = row_version + 1
     where id = p_entry_id
     returning id into v_id;
  end if;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_checklist_particular_update(
    p_particular_id bigint,
    p_attr_result text,
    p_expected_row_version integer DEFAULT NULL
)
RETURNS bigint
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cur survey.checklist_entry_particular;
  v_job_id uuid;
  v_org_id uuid;
  v_validated text;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select cep.*, ce.job_id
    into v_cur
    from survey.checklist_entry_particular cep
    join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
   where cep.id = p_particular_id
     for update of cep;
  if not found then
    raise exception 'checklist_particular_not_found' using errcode = 'P0002';
  end if;

  select ce.job_id into v_job_id
    from survey.checklist_entry ce
   where ce.id = v_cur.checklist_entry_id;

  perform private.assert_report_editable(v_job_id);
  if p_expected_row_version is not null and v_cur.row_version <> p_expected_row_version then
    raise exception 'stale_row_version: checklist particular was modified by another user'
      using errcode = '40001';
  end if;

  v_validated := private.validate_particular_value(v_cur.data_type::text, v_cur.selection_options, p_attr_result);
  select org_id into v_org_id from survey.job where id = v_job_id;
  perform private.set_change_context('Update checklist particular value', v_org_id);

  update survey.checklist_entry_particular
     set attr_result = v_validated,
         updated_at = now(),
         updated_by = private.uid(),
         row_version = row_version + 1
   where id = p_particular_id;

  return p_particular_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_checklist_section_batch_result(
    p_job_id uuid,
    p_survey_line_id uuid,
    p_result text,
    p_section_id integer DEFAULT NULL,
    p_ship_breakdown_node_id uuid DEFAULT NULL,
    p_section_code text DEFAULT NULL,
    p_only_unexamined boolean DEFAULT false,
    p_not_applicable_reason text DEFAULT NULL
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
         not_applicable_reason = coalesce(nullif(btrim(p_not_applicable_reason), ''), ce.not_applicable_reason),
         completed_by = case
           when exists (select 1 from core.checklist_result cr where cr.code = p_result and cr.outcome in ('satisfactory', 'not_applicable')) then private.uid()
           else null
         end,
         completed_at = case
           when exists (select 1 from core.checklist_result cr where cr.code = p_result and cr.outcome in ('satisfactory', 'not_applicable')) then now()
           else null
         end,
         carried_from_job_id = null,
         report_by = private.uid(),
         report_at = now(),
         updated_at = now(),
         updated_by = private.uid(),
         row_version = ce.row_version + 1
   where ce.job_id = p_job_id
     and ce.survey_line_id = p_survey_line_id
     and ce.is_applicable is true
     and (p_ship_breakdown_node_id is null or ce.ship_breakdown_node_id = p_ship_breakdown_node_id)
     and (p_section_code is null or ce.section_code = p_section_code)
     and (
       not coalesce(p_only_unexamined, false)
       or ce.result is null
       or ce.result = 'N'
     )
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

CREATE OR REPLACE FUNCTION job_survey_line_initialize(
    p_survey_line_id uuid,
    p_report_template_code text DEFAULT NULL,
    p_template_version_id uuid DEFAULT NULL,
    p_target_flag_code text DEFAULT NULL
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
  v_ship fleet.ship;
  v_ver core.checklist_template_version;
  v_jc_id uuid;
  v_app_snap jsonb := '{}'::jsonb;
  v_item record;
  v_node record;
  v_app record;
  v_entry_id bigint;
  v_entries_created int := 0;
  v_particulars_created int := 0;
  v_part_count int;
  v_has_nodes boolean;
  v_norm_flag text;
  v_prior record;
  v_has_prior boolean;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_sl from survey.survey_line where id = p_survey_line_id for update;
  if not found then
    raise exception 'survey_line_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_report_editable(v_sl.job_id);
  select * into v_job from survey.job where id = v_sl.job_id;
  if v_job.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_job.ship_id;
  end if;
  v_norm_flag := upper(nullif(btrim(coalesce(p_target_flag_code, '')), ''));

  -- Resolve published checklist_template_version
  if p_template_version_id is not null then
    select * into v_ver
      from core.checklist_template_version
     where id = p_template_version_id
       and status = 'published';
    if not found then
      raise exception 'report_template_not_found_or_not_published' using errcode = 'P0002';
    end if;
  elsif p_report_template_code is not null then
    select v.* into v_ver
      from core.checklist_template_version v
      join core.report_template rt on rt.code = v.report_template_code
     where rt.code = p_report_template_code
       and rt.is_active is true
       and v.status = 'published'
     limit 1;
    if not found then
      raise exception 'report_template_not_found_or_not_published' using errcode = 'P0002';
    end if;
  elsif v_sl.survey_audit_id is not null then
    -- ADR-0040 Phase 5: Pin to the template_version_id used by a prior released job on the same survey_audit_id
    select v.* into v_ver
      from survey.job_checklist prev_jc
      join survey.survey_line prev_sl on prev_sl.id = prev_jc.survey_line_id
      join survey.job_report prev_jr on prev_jr.job_id = prev_jc.job_id and prev_jr.status = 'released'
      join core.checklist_template_version v on v.id = prev_jc.template_version_id
     where prev_sl.survey_audit_id = v_sl.survey_audit_id
       and prev_jc.job_id <> v_sl.job_id
     order by prev_jr.released_at desc nulls last
     limit 1;
    if v_ver.id is null and v_sl.survey_catalog_id is not null then
      select v.* into v_ver
        from core.checklist_template_version v
        join core.report_template rt on rt.code = v.report_template_code
       where rt.survey_catalog_id = v_sl.survey_catalog_id
         and rt.is_active is true
         and v.status = 'published'
       order by v.published_at desc nulls last, rt.code
       limit 1;
    end if;
  elsif v_sl.survey_catalog_id is not null then
    select v.* into v_ver
      from core.checklist_template_version v
      join core.report_template rt on rt.code = v.report_template_code
     where rt.survey_catalog_id = v_sl.survey_catalog_id
       and rt.is_active is true
       and v.status = 'published'
     order by v.published_at desc nulls last, rt.code
     limit 1;
  end if;

  if v_ver.id is null then
    return jsonb_build_object(
      'surveyLineId', p_survey_line_id,
      'alreadyInitialized', v_sl.initialized,
      'templateCode', null,
      'templateVersionNumber', null,
      'entriesCreated', 0,
      'particularsCreated', 0
    );
  end if;

  if v_job.ship_id is not null then
    v_app_snap := jsonb_build_object(
      'shipId', v_ship.id,
      'flagCode', coalesce(v_norm_flag, v_ship.flag_code),
      'shipFlagCode', v_ship.flag_code,
      'typeIacs', v_ship.type_iacs,
      'typeMms', v_ship.type_mms,
      'grossTonnage', v_ship.gross_tonnage,
      'length', coalesce(v_ship.length, v_ship.length_bp, v_ship.length_oa),
      'keelLaidDate', v_ship.keel_laid_date,
      'activeNotations', coalesce((
        select jsonb_agg(cn.code order by cn.code)
          from fleet.ship_class_notation scn
          join core.class_notation cn on cn.id = scn.notation_id
         where scn.ship_id = v_job.ship_id
           and scn.status = 'active'
      ), '[]'::jsonb)
    );
  end if;

  perform private.set_change_context('Initialize survey checklist from template ' || v_ver.report_template_code, v_job.org_id);

  insert into survey.job_checklist (
    job_id, survey_line_id, template_version_id, template_code, template_version_number,
    target_flag_code, applicability_snapshot, generated_by, generated_at, updated_at, updated_by
  ) values (
    v_sl.job_id, v_sl.id, v_ver.id, v_ver.report_template_code, v_ver.version_number,
    v_norm_flag, v_app_snap, private.uid(), now(), now(), private.uid()
  )
  on conflict (job_id, survey_line_id) do update
     set template_version_id = excluded.template_version_id,
         template_code = excluded.template_code,
         template_version_number = excluded.template_version_number,
         target_flag_code = excluded.target_flag_code,
         applicability_snapshot = excluded.applicability_snapshot,
         updated_at = now(),
         updated_by = private.uid(),
         row_version = survey.job_checklist.row_version + 1
  returning id into v_jc_id;

  for v_item in
    select
      ci.*,
      cs.code as sec_code,
      cs.section_number as sec_number,
      cs.title as sec_title,
      cs.sort_order as sec_sort
      from core.checklist_item ci
      join core.checklist_section cs on cs.id = ci.section_id
     where cs.template_version_id = v_ver.id
       and cs.is_active is true
       and ci.is_active is true
     order by cs.sort_order, cs.section_number, ci.sort_order, ci.item_number, ci.id
  loop
    select * into v_app
      from private.evaluate_item_applicability(v_item.id, v_job.ship_id, v_norm_flag);

    v_has_nodes := false;

    if v_item.breakdown_template_node_id is not null and v_job.ship_id is not null then
      for v_node in
        select sbn.id
          from fleet.ship_breakdown_node sbn
         where sbn.ship_id = v_job.ship_id
           and sbn.template_node_id = v_item.breakdown_template_node_id
           and sbn.status = 'active'
         order by sbn.sort_order, sbn.code
      loop
        v_has_nodes := true;
        v_entry_id := null;
        v_has_prior := false;
        if v_sl.survey_audit_id is not null then
          select
            pce.id as prior_entry_id,
            pce.result,
            pce.remark,
            pce.not_applicable_reason,
            coalesce(pce.completed_by, pce.report_by) as completed_by,
            coalesce(pce.completed_at, pce.report_at) as completed_at,
            coalesce(pce.carried_from_job_id, pce.job_id) as carried_from_job_id
          into v_prior
          from survey.checklist_entry pce
          join survey.survey_line psl on psl.id = pce.survey_line_id
          join survey.job_report pjr on pjr.job_id = pce.job_id and pjr.status = 'released'
          join core.checklist_result pcr on pcr.code = pce.result
          where psl.survey_audit_id = v_sl.survey_audit_id
            and pce.job_id <> v_sl.job_id
            and pce.item_id = v_item.id
            and pce.ship_breakdown_node_id = v_node.id
            and pcr.outcome in ('satisfactory', 'not_applicable')
          order by pjr.released_at desc nulls last, pce.id desc
          limit 1;
          v_has_prior := found;
        end if;

        insert into survey.checklist_entry (
          job_id, survey_line_id, job_checklist_id, survey_audit_id, item_id, ship_breakdown_node_id,
          is_ad_hoc, section_code, section_number, section_title, item_code, item_content,
          reg_reference, is_mandatory, completion_stage, sort_order, is_applicable, applicable_reason,
          result, remark, not_applicable_reason, completed_by, completed_at, carried_from_job_id,
          report_by, updated_by
        ) values (
          v_sl.job_id, v_sl.id, v_jc_id, v_sl.survey_audit_id, v_item.id, v_node.id,
          false, v_item.sec_code, v_item.sec_number, v_item.sec_title, v_item.code, v_item.content,
          v_item.reg_reference, v_item.is_mandatory, v_item.completion_stage, v_item.sort_order,
          coalesce(v_app.is_applicable, true), v_app.reason,
          case
            when v_has_prior then v_prior.result
            when coalesce(v_app.is_applicable, true) then 'N'
            else 'NA'
          end,
          case when v_has_prior then v_prior.remark else null end,
          case when v_has_prior then v_prior.not_applicable_reason else null end,
          case when v_has_prior then v_prior.completed_by else null end,
          case when v_has_prior then v_prior.completed_at else null end,
          case when v_has_prior then v_prior.carried_from_job_id else null end,
          private.uid(), private.uid()
        )
        on conflict do nothing
        returning id into v_entry_id;

        if v_entry_id is not null then
          v_entries_created := v_entries_created + 1;
          insert into survey.checklist_entry_particular (
            checklist_entry_id, source_particular_id, ship_breakdown_node_id,
            attr_key, attr_title, data_type, unit, selection_options,
            min_value, max_value, is_required, sort_order, attr_result, updated_by
          )
          select
            v_entry_id, p.id, v_node.id,
            p.attr_key, p.attr_title, p.data_type, p.unit, p.selection_options,
            p.min_value, p.max_value, p.is_required, p.sort_order,
            coalesce(
              case when v_has_prior then (
                select pp.attr_result from survey.checklist_entry_particular pp
                 where pp.checklist_entry_id = v_prior.prior_entry_id
                   and pp.attr_key = p.attr_key
                 limit 1
              ) else null end,
              p.default_value
            ),
            private.uid()
          from core.checklist_item_particular p
          where p.checklist_item_id = v_item.id
          order by p.sort_order, p.id;
          get diagnostics v_part_count = row_count;
          v_particulars_created := v_particulars_created + v_part_count;
        end if;
      end loop;
    end if;

    if not v_has_nodes then
      v_entry_id := null;
      v_has_prior := false;
      if v_sl.survey_audit_id is not null then
        select
          pce.id as prior_entry_id,
          pce.result,
          pce.remark,
          pce.not_applicable_reason,
          coalesce(pce.completed_by, pce.report_by) as completed_by,
          coalesce(pce.completed_at, pce.report_at) as completed_at,
          coalesce(pce.carried_from_job_id, pce.job_id) as carried_from_job_id
        into v_prior
        from survey.checklist_entry pce
        join survey.survey_line psl on psl.id = pce.survey_line_id
        join survey.job_report pjr on pjr.job_id = pce.job_id and pjr.status = 'released'
        join core.checklist_result pcr on pcr.code = pce.result
        where psl.survey_audit_id = v_sl.survey_audit_id
          and pce.job_id <> v_sl.job_id
          and pce.item_id = v_item.id
          and pce.ship_breakdown_node_id is null
          and pcr.outcome in ('satisfactory', 'not_applicable')
        order by pjr.released_at desc nulls last, pce.id desc
        limit 1;
        v_has_prior := found;
      end if;

      insert into survey.checklist_entry (
        job_id, survey_line_id, job_checklist_id, survey_audit_id, item_id, ship_breakdown_node_id,
        is_ad_hoc, section_code, section_number, section_title, item_code, item_content,
        reg_reference, is_mandatory, completion_stage, sort_order, is_applicable, applicable_reason,
        result, remark, not_applicable_reason, completed_by, completed_at, carried_from_job_id,
        report_by, updated_by
      ) values (
        v_sl.job_id, v_sl.id, v_jc_id, v_sl.survey_audit_id, v_item.id, null,
        false, v_item.sec_code, v_item.sec_number, v_item.sec_title, v_item.code, v_item.content,
        v_item.reg_reference, v_item.is_mandatory, v_item.completion_stage, v_item.sort_order,
        coalesce(v_app.is_applicable, true), v_app.reason,
        case
          when v_has_prior then v_prior.result
          when coalesce(v_app.is_applicable, true) then 'N'
          else 'NA'
        end,
        case when v_has_prior then v_prior.remark else null end,
        case when v_has_prior then v_prior.not_applicable_reason else null end,
        case when v_has_prior then v_prior.completed_by else null end,
        case when v_has_prior then v_prior.completed_at else null end,
        case when v_has_prior then v_prior.carried_from_job_id else null end,
        private.uid(), private.uid()
      )
      on conflict do nothing
      returning id into v_entry_id;

      if v_entry_id is not null then
        v_entries_created := v_entries_created + 1;
        insert into survey.checklist_entry_particular (
          checklist_entry_id, source_particular_id, ship_breakdown_node_id,
          attr_key, attr_title, data_type, unit, selection_options,
          min_value, max_value, is_required, sort_order, attr_result, updated_by
        )
        select
          v_entry_id, p.id, null,
          p.attr_key, p.attr_title, p.data_type, p.unit, p.selection_options,
          p.min_value, p.max_value, p.is_required, p.sort_order,
          coalesce(
            case when v_has_prior then (
              select pp.attr_result from survey.checklist_entry_particular pp
               where pp.checklist_entry_id = v_prior.prior_entry_id
                 and pp.attr_key = p.attr_key
               limit 1
            ) else null end,
            p.default_value
          ),
          private.uid()
        from core.checklist_item_particular p
        where p.checklist_item_id = v_item.id
        order by p.sort_order, p.id;
        get diagnostics v_part_count = row_count;
        v_particulars_created := v_particulars_created + v_part_count;
      end if;
    end if;
  end loop;

  update survey.survey_line
     set initialized = true,
         updated_at = now(),
         updated_by = private.uid()
   where id = p_survey_line_id;

  return jsonb_build_object(
    'surveyLineId', p_survey_line_id,
    'jobChecklistId', v_jc_id,
    'templateCode', v_ver.report_template_code,
    'templateVersionNumber', v_ver.version_number,
    'alreadyInitialized', v_sl.initialized,
    'entriesCreated', v_entries_created,
    'particularsCreated', v_particulars_created
  );
end;
$$;

CREATE OR REPLACE FUNCTION report_template_detail(
    p_code text,
    p_version_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_tpl core.report_template;
  v_versions jsonb;
  v_active_ver core.checklist_template_version;
  v_sections jsonb := '[]'::jsonb;
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  select * into v_tpl from core.report_template where code = p_code;
  if not found then
    return null;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', v.id,
    'versionNumber', v.version_number,
    'status', v.status,
    'effectiveFrom', v.effective_from,
    'changeSummary', v.change_summary,
    'createdBy', v.created_by,
    'createdAt', v.created_at,
    'publishedBy', v.published_by,
    'publishedAt', v.published_at,
    'retiredAt', v.retired_at
  ) order by v.version_number desc), '[]'::jsonb)
    into v_versions
    from core.checklist_template_version v
   where v.report_template_code = v_tpl.code;

  if p_version_id is not null then
    select * into v_active_ver
      from core.checklist_template_version
     where id = p_version_id
       and report_template_code = v_tpl.code;
  else
    select * into v_active_ver
      from core.checklist_template_version
     where report_template_code = v_tpl.code
     order by
       case status when 'draft' then 1 when 'published' then 2 else 3 end,
       version_number desc
     limit 1;
  end if;

  if v_active_ver.id is not null then
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', cs.id,
      'templateVersionId', cs.template_version_id,
      'code', cs.code,
      'sectionNumber', cs.section_number,
      'title', cs.title,
      'description', cs.description,
      'sortOrder', cs.sort_order,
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
          'completionStage', ci.completion_stage,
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
              'selectionOptions', cip.selection_options,
              'minValue', cip.min_value,
              'maxValue', cip.max_value,
              'isRequired', cip.is_required,
              'sortOrder', cip.sort_order
            ) order by cip.sort_order, cip.id)
            from core.checklist_item_particular cip
            where cip.checklist_item_id = ci.id
          ), '[]'::jsonb),
          'conditions', coalesce((
            select jsonb_agg(jsonb_build_object(
              'id', cic.id,
              'conditionType', cic.condition_type,
              'conditionOperator', cic.condition_operator,
              'conditionValue', cic.condition_value,
              'conditionGroup', cic.condition_group
            ) order by cic.condition_group, cic.id)
            from core.checklist_item_condition cic
            where cic.checklist_item_id = ci.id
          ), '[]'::jsonb)
        ) order by ci.sort_order, ci.item_number, ci.id)
        from core.checklist_item ci
        where ci.section_id = cs.id
      ), '[]'::jsonb)
    ) order by cs.sort_order, cs.section_number, cs.id), '[]'::jsonb)
      into v_sections
      from core.checklist_section cs
     where cs.template_version_id = v_active_ver.id;
  end if;

  return jsonb_build_object(
    'template', to_jsonb(v_tpl),
    'versions', v_versions,
    'activeVersion', case when v_active_ver.id is not null then to_jsonb(v_active_ver) else null end,
    'sections', v_sections
  );
end;
$$;

CREATE OR REPLACE VIEW checklist_results WITH (security_invoker=true) AS
 SELECT code,
    description,
    outcome,
    requires_remark,
    requires_finding,
    credits_breakdown_item,
    sort_order
   FROM core.checklist_result cr
  ORDER BY sort_order, code;

CREATE OR REPLACE VIEW report_templates WITH (security_invoker=true) AS
 SELECT rt.code,
    rt.survey_catalog_id,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    sac.is_periodical AS survey_catalog_is_periodical,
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
    pub.id AS published_version_id,
    pub.version_number AS published_version_number,
    drf.id AS draft_version_id,
    drf.version_number AS draft_version_number,
    ( SELECT count(*)::integer AS count
           FROM core.checklist_section cs
          WHERE cs.template_version_id = COALESCE(pub.id, drf.id) AND cs.is_active IS TRUE) AS section_count
   FROM core.report_template rt
     LEFT JOIN core.survey_audit_catalog sac ON sac.id = rt.survey_catalog_id
     LEFT JOIN core.checklist_template_version pub ON pub.report_template_code::text = rt.code::text AND pub.status::text = 'published'::text
     LEFT JOIN core.checklist_template_version drf ON drf.report_template_code::text = rt.code::text AND drf.status::text = 'draft'::text;

REVOKE EXECUTE ON FUNCTION checklist_item_condition_delete(p_condition_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_item_condition_upsert(p_checklist_item_id integer, p_condition_type text, p_condition_value text, p_condition_operator text, p_condition_group integer, p_condition_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_item_particular_delete(p_particular_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_item_particular_upsert(p_checklist_item_id integer, p_attr_key text, p_attr_title text, p_data_type core.data_type_enum, p_unit text, p_default_value text, p_selection_options jsonb, p_min_value numeric, p_max_value numeric, p_is_required boolean, p_sort_order integer, p_particular_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_breakdown_template_node_id integer, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_section_upsert(p_report_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer, p_template_version_id uuid, p_sort_order integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_template_version_clone(p_source_version_id uuid, p_change_summary text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_template_version_preview_ship(p_version_id uuid, p_ship_id uuid, p_target_flag_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_template_version_publish(p_version_id uuid, p_effective_from date, p_change_summary text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_template_version_retire(p_version_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_checklist_add_ad_hoc_entry(p_job_id uuid, p_survey_line_id uuid, p_item_content text, p_reg_reference text, p_ship_breakdown_node_id uuid, p_is_mandatory boolean, p_section_title text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_checklist_entry_create_finding(p_entry_id bigint, p_finding_type text, p_subject text, p_body text, p_due_date date, p_severity text, p_is_private boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_checklist_evidence_attach(p_entry_id bigint, p_document_id uuid, p_caption text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_checklist_evidence_remove(p_evidence_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_checklist_import_catalog_items(p_survey_line_id uuid, p_item_ids integer[], p_target_flag_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_checklist_post_approval_update(p_entry_id bigint, p_result text, p_remark text, p_not_applicable_reason text, p_expected_row_version integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_checklist_previous_particulars(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_checklist_particular_update(p_particular_id bigint, p_attr_result text, p_expected_row_version integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid, p_section_code text, p_only_unexamined boolean, p_not_applicable_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_survey_line_initialize(p_survey_line_id uuid, p_report_template_code text, p_template_version_id uuid, p_target_flag_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION report_template_detail(p_code text, p_version_id uuid) FROM PUBLIC;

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
  perform private.assert_job_scope_editable(v_job_id);

  -- ADR-0040: Allow removing a draft survey_line if its checklist entries are untouched,
  -- but block removal once any result, remark, particular, finding link, or evidence is recorded.
  if exists (
    select 1
      from survey.checklist_entry ce
     where ce.survey_line_id = p_survey_line_id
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
  delete from survey.survey_line where id = p_survey_line_id;
  return p_survey_line_id;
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
  if v_tpl.status = 'published' or exists (
    select 1 from core.checklist_template_version
     where report_template_code = p_code and status = 'published'
  ) then
    raise exception 'cannot_delete_published_template' using errcode = '22023';
  end if;
  if exists (
    select 1
      from survey.job_checklist jc
      join core.checklist_template_version v on v.id = jc.template_version_id
     where v.report_template_code = p_code
  ) or exists (
    select 1
      from survey.checklist_entry ce
      join core.checklist_item ci on ci.id = ce.item_id
      join core.checklist_section cs on cs.id = ci.section_id
      join core.checklist_template_version v on v.id = cs.template_version_id
     where v.report_template_code = p_code
  ) then
    raise exception 'report_template_in_use' using errcode = '23503';
  end if;

  perform private.set_change_context('Delete unreferenced report template ' || p_code, null);
  delete from core.report_template where code = p_code;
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
declare
  v_code text := upper(btrim(p_code));
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  perform private.set_change_context('Upsert report template ' || v_code, null);

  insert into core.report_template (
    code, survey_catalog_id, workflow_type_code, name, version, status, file_path_html, description
  ) values (
    v_code, p_survey_catalog_id, p_workflow_type_code, btrim(p_name), btrim(p_version), 'draft', p_file_path_html, p_description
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

  -- Ensure at least one version exists for newly created templates
  if not exists (select 1 from core.checklist_template_version where report_template_code = v_code) then
    insert into core.checklist_template_version (
      report_template_code, version_number, status, change_summary, created_by
    ) values (
      v_code, 1, 'draft', 'Initial draft', private.uid()
    );
  end if;

  return v_code;
end;
$$;

GRANT EXECUTE ON FUNCTION checklist_item_condition_delete(p_condition_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_item_condition_delete(p_condition_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_item_condition_delete(p_condition_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_item_condition_upsert(p_checklist_item_id integer, p_condition_type text, p_condition_value text, p_condition_operator text, p_condition_group integer, p_condition_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_item_condition_upsert(p_checklist_item_id integer, p_condition_type text, p_condition_value text, p_condition_operator text, p_condition_group integer, p_condition_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_item_condition_upsert(p_checklist_item_id integer, p_condition_type text, p_condition_value text, p_condition_operator text, p_condition_group integer, p_condition_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_item_particular_delete(p_particular_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_item_particular_delete(p_particular_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_item_particular_delete(p_particular_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_item_particular_upsert(p_checklist_item_id integer, p_attr_key text, p_attr_title text, p_data_type core.data_type_enum, p_unit text, p_default_value text, p_selection_options jsonb, p_min_value numeric, p_max_value numeric, p_is_required boolean, p_sort_order integer, p_particular_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_item_particular_upsert(p_checklist_item_id integer, p_attr_key text, p_attr_title text, p_data_type core.data_type_enum, p_unit text, p_default_value text, p_selection_options jsonb, p_min_value numeric, p_max_value numeric, p_is_required boolean, p_sort_order integer, p_particular_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_item_particular_upsert(p_checklist_item_id integer, p_attr_key text, p_attr_title text, p_data_type core.data_type_enum, p_unit text, p_default_value text, p_selection_options jsonb, p_min_value numeric, p_max_value numeric, p_is_required boolean, p_sort_order integer, p_particular_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_breakdown_template_node_id integer, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_breakdown_template_node_id integer, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_breakdown_template_node_id integer, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_section_upsert(p_report_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer, p_template_version_id uuid, p_sort_order integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_section_upsert(p_report_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer, p_template_version_id uuid, p_sort_order integer) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_section_upsert(p_report_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer, p_template_version_id uuid, p_sort_order integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_template_version_clone(p_source_version_id uuid, p_change_summary text) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_template_version_clone(p_source_version_id uuid, p_change_summary text) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_template_version_clone(p_source_version_id uuid, p_change_summary text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_template_version_preview_ship(p_version_id uuid, p_ship_id uuid, p_target_flag_code text) TO int_auditor;

GRANT EXECUTE ON FUNCTION checklist_template_version_preview_ship(p_version_id uuid, p_ship_id uuid, p_target_flag_code text) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_template_version_preview_ship(p_version_id uuid, p_ship_id uuid, p_target_flag_code text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION checklist_template_version_preview_ship(p_version_id uuid, p_ship_id uuid, p_target_flag_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_template_version_preview_ship(p_version_id uuid, p_ship_id uuid, p_target_flag_code text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION checklist_template_version_preview_ship(p_version_id uuid, p_ship_id uuid, p_target_flag_code text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_template_version_preview_ship(p_version_id uuid, p_ship_id uuid, p_target_flag_code text) TO int_viewer;

GRANT EXECUTE ON FUNCTION checklist_template_version_publish(p_version_id uuid, p_effective_from date, p_change_summary text) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_template_version_publish(p_version_id uuid, p_effective_from date, p_change_summary text) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_template_version_publish(p_version_id uuid, p_effective_from date, p_change_summary text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_template_version_retire(p_version_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_template_version_retire(p_version_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_template_version_retire(p_version_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION job_checklist_add_ad_hoc_entry(p_job_id uuid, p_survey_line_id uuid, p_item_content text, p_reg_reference text, p_ship_breakdown_node_id uuid, p_is_mandatory boolean, p_section_title text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_checklist_add_ad_hoc_entry(p_job_id uuid, p_survey_line_id uuid, p_item_content text, p_reg_reference text, p_ship_breakdown_node_id uuid, p_is_mandatory boolean, p_section_title text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_checklist_add_ad_hoc_entry(p_job_id uuid, p_survey_line_id uuid, p_item_content text, p_reg_reference text, p_ship_breakdown_node_id uuid, p_is_mandatory boolean, p_section_title text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_checklist_entry_create_finding(p_entry_id bigint, p_finding_type text, p_subject text, p_body text, p_due_date date, p_severity text, p_is_private boolean) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_checklist_entry_create_finding(p_entry_id bigint, p_finding_type text, p_subject text, p_body text, p_due_date date, p_severity text, p_is_private boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION job_checklist_entry_create_finding(p_entry_id bigint, p_finding_type text, p_subject text, p_body text, p_due_date date, p_severity text, p_is_private boolean) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_checklist_evidence_attach(p_entry_id bigint, p_document_id uuid, p_caption text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_checklist_evidence_attach(p_entry_id bigint, p_document_id uuid, p_caption text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_checklist_evidence_attach(p_entry_id bigint, p_document_id uuid, p_caption text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_checklist_evidence_remove(p_evidence_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_checklist_evidence_remove(p_evidence_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION job_checklist_evidence_remove(p_evidence_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_checklist_import_catalog_items(p_survey_line_id uuid, p_item_ids integer[], p_target_flag_code text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_checklist_import_catalog_items(p_survey_line_id uuid, p_item_ids integer[], p_target_flag_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_checklist_import_catalog_items(p_survey_line_id uuid, p_item_ids integer[], p_target_flag_code text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_checklist_post_approval_update(p_entry_id bigint, p_result text, p_remark text, p_not_applicable_reason text, p_expected_row_version integer) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_checklist_post_approval_update(p_entry_id bigint, p_result text, p_remark text, p_not_applicable_reason text, p_expected_row_version integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION job_checklist_post_approval_update(p_entry_id bigint, p_result text, p_remark text, p_not_applicable_reason text, p_expected_row_version integer) TO int_manager;

GRANT EXECUTE ON FUNCTION job_checklist_post_approval_update(p_entry_id bigint, p_result text, p_remark text, p_not_applicable_reason text, p_expected_row_version integer) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_checklist_previous_particulars(p_job_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_checklist_previous_particulars(p_job_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION job_checklist_previous_particulars(p_job_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_checklist_previous_particulars(p_job_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION job_checklist_previous_particulars(p_job_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_checklist_previous_particulars(p_job_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION job_checklist_previous_particulars(p_job_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_checklist_particular_update(p_particular_id bigint, p_attr_result text, p_expected_row_version integer) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_checklist_particular_update(p_particular_id bigint, p_attr_result text, p_expected_row_version integer) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_checklist_particular_update(p_particular_id bigint, p_attr_result text, p_expected_row_version integer) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid, p_section_code text, p_only_unexamined boolean, p_not_applicable_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid, p_section_code text, p_only_unexamined boolean, p_not_applicable_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid, p_section_code text, p_only_unexamined boolean, p_not_applicable_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_survey_line_initialize(p_survey_line_id uuid, p_report_template_code text, p_template_version_id uuid, p_target_flag_code text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_survey_line_initialize(p_survey_line_id uuid, p_report_template_code text, p_template_version_id uuid, p_target_flag_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_survey_line_initialize(p_survey_line_id uuid, p_report_template_code text, p_template_version_id uuid, p_target_flag_code text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION report_template_detail(p_code text, p_version_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION report_template_detail(p_code text, p_version_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION report_template_detail(p_code text, p_version_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION report_template_detail(p_code text, p_version_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION report_template_detail(p_code text, p_version_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION report_template_detail(p_code text, p_version_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION report_template_detail(p_code text, p_version_id uuid) TO int_viewer;

GRANT SELECT ON TABLE checklist_results TO int_auditor;

GRANT SELECT ON TABLE checklist_results TO int_compliance;

GRANT SELECT ON TABLE checklist_results TO int_coordinator;

GRANT SELECT ON TABLE checklist_results TO int_finance;

GRANT SELECT ON TABLE checklist_results TO int_hr;

GRANT SELECT ON TABLE checklist_results TO int_manager;

GRANT SELECT ON TABLE checklist_results TO int_surveyor;

GRANT SELECT ON TABLE checklist_results TO int_sysadmin;

GRANT SELECT ON TABLE checklist_results TO int_training;

GRANT SELECT ON TABLE checklist_results TO int_viewer;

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
