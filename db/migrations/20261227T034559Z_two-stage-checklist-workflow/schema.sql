-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

GRANT EXECUTE ON FUNCTION assert_checklist_editable(p_job_id uuid) TO PUBLIC;

GRANT EXECUTE ON FUNCTION report_content_hash(p_job_id uuid) TO PUBLIC;

DROP FUNCTION IF EXISTS report_content_hash(uuid);

DROP FUNCTION IF EXISTS assert_checklist_editable(uuid);

CREATE OR REPLACE FUNCTION assert_checklist_editable(
    p_job_id uuid,
    p_completion_stage text DEFAULT 'before_approval'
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

  if coalesce(p_completion_stage, 'before_approval') = 'after_approval' then
    if v_report.status not in ('draft', 'onboard_approved') then
      raise exception 'report_not_editable: post-onboard checklist items are locked in status %', v_report.status using errcode = '22023';
    end if;
  else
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
     and not v_is_participant then
    raise exception 'insufficient_privilege: only attending lead or non-monitor participant may record checklist results'
      using errcode = '42501';
  end if;

  return v_report.id;
end;
$$;

CREATE OR REPLACE FUNCTION report_content_hash(
    p_job_id uuid,
    p_include_after_approval boolean DEFAULT true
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
        'due_date', sl.due_date,
        'postponement_date', sl.postponement_date,
        'window_from', sl.window_from,
        'window_to', sl.window_to,
        'completed_date', sl.completed_date,
        'advance_mode', sl.advance_mode,
        'credit_periodical', sl.credit_periodical,
        'is_advance_survey', sl.is_advance_survey,
        'amended_anniversary_date', sl.amended_anniversary_date,
        'advance_reason', sl.advance_reason,
        'dispensation_i_14_g', sl.dispensation_i_14_g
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
        'reg_reference', ce.reg_reference,
        'is_mandatory', ce.is_mandatory,
        'completion_stage', ce.completion_stage,
        'is_applicable', ce.is_applicable,
        'applicable_reason', ce.applicable_reason,
        'ship_breakdown_node_id', ce.ship_breakdown_node_id,
        'result', ce.result,
        'result_outcome', ce.result_outcome,
        'remark', ce.remark,
        'not_applicable_reason', ce.not_applicable_reason,
        'finding_line_id', ce.finding_line_id,
        'metadata', ce.metadata,
        'particulars', coalesce((
          select jsonb_agg(jsonb_build_object(
            'attr_key', cep.attr_key,
            'attr_title', cep.attr_title,
            'unit', cep.unit,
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
        and (p_include_after_approval is true or ce.completion_stage = 'before_approval')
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
        'issued_onboard_at', cl.issued_onboard_at,
        'line_status', cl.line_status,
        'supersedes_line_id', cl.supersedes_line_id
      ) order by cl.id)
      from survey.certificate_line cl
      where cl.job_id = p_job_id
    ), '[]'::jsonb)
  );

  return encode(sha256(convert_to(v_canonical::text, 'UTF8')), 'hex');
end;
$$;

REVOKE EXECUTE ON FUNCTION assert_checklist_editable(p_job_id uuid, p_completion_stage text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION report_content_hash(p_job_id uuid, p_include_after_approval boolean) FROM PUBLIC;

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

  -- 4. Finding lines completeness (type, subject, and narrative)
  select count(*)::int into v_cnt
    from survey.finding_line fl
   where fl.job_id = v_job.id
     and (
       fl.finding_type is null
       or nullif(btrim(coalesce(fl.subject, '')), '') is null
       or nullif(btrim(coalesce(fl.body, '')), '') is null
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'finding_incomplete',
      'count', v_cnt,
      'message', format('%s finding line(s) are missing required type, subject, or narrative.', v_cnt)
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
     and ce.completion_stage = 'before_approval'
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
     and ce.completion_stage = 'before_approval'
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
     and ce.completion_stage = 'before_approval'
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
     and ce.completion_stage = 'before_approval'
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
     and sl.survey_catalog_id is not null
     and (
       sl.credit_periodical is true
       or exists (
         select 1 from core.survey_audit_catalog c_occ
          where c_occ.id = sl.survey_catalog_id
            and c_occ.code in ('OCC-TOCA', 'OCC-COF')
       )
     )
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

  -- 7i. Renewal certificate line expiry must match calculated renewal expiry via private.renewal_new_expiry (C-5 / V14)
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
    cross join lateral private.renewal_new_expiry(
      coalesce(sl.completed_date, v_report.last_attendance_date, current_date),
      sc.cycle_expiry_date,
      coalesce(sl.dispensation_i_14_g, false),
      sa.obligation_kind,
      coalesce(sa.certificate_type_code, cl.cert_code)
    ) rne
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sa.obligation_kind in ('renewal', 'audit_renewal')
     and cl.expiry_date is not null
     and cl.expiry_date <> rne.new_expiry;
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

  -- 8. TOCA / Class Admission HO & Plan Approval prerequisite blocker (PR1A / PR1D / PR1C)
  select count(*)::int into v_cnt
    from survey.class_admission_assessment a
    join survey.class_admission_requirement r on r.assessment_id = a.id
   where (
       a.survey_request_id = v_job.survey_request_id
       or exists (
         select 1
           from survey.class_admission_requirement r_sl
           join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
          where r_sl.assessment_id = a.id
            and sl.job_id = v_job.id
       )
     )
     and a.status in ('draft', 'submitted', 'scope_approved')
     and r.blocks_stage = 'interim'
     and r.mandatory is true
     and r.owner_department_type in ('ho_toca', 'plan_approval_centre')
     and r.status not in ('satisfied', 'waived');
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'toca_ho_initiation_incomplete',
      'count', v_cnt,
      'message', format('%s mandatory HO TOCA / Plan Approval prerequisite(s) (e.g. Form L confirmation, Flag 3-day notice, or Plan Appraisal) must be confirmed before approving this TOCA job report.', v_cnt)
    ));
  end if;

  -- 7k. Endorsing an existing certificate (EN) requires the matching periodical survey line to credit the schedule (SOLAS I/14)
  select count(distinct cl.id)::int into v_cnt
    from survey.certificate_line cl
    join survey.survey_line sl
      on sl.job_id = v_job.id
     and sl.survey_audit_id is not null
     and sl.credit_periodical is false
    join fleet.survey_audit sa
      on sa.id = sl.survey_audit_id
   where cl.job_id = v_job.id
     and cl.line_status = 'active'
     and cl.action_code = 'EN'
     and (
       (sa.certificate_id is not null and cl.ref_certificate_id = sa.certificate_id)
       or (sa.certificate_type_code is not null and cl.cert_code = sa.certificate_type_code)
     )
     and not exists (
       select 1
         from survey.survey_line sl_ok
         join fleet.survey_audit sa_ok on sa_ok.id = sl_ok.survey_audit_id
        where sl_ok.job_id = v_job.id
          and sl_ok.credit_periodical is true
          and (
            (sa_ok.certificate_id is not null and cl.ref_certificate_id = sa_ok.certificate_id)
            or (sa_ok.certificate_type_code is not null and cl.cert_code = sa_ok.certificate_type_code)
          )
          and (
            cl.endorsement_kind is null
            or cl.endorsement_kind not in ('annual', 'intermediate', 'periodical')
            or sa_ok.obligation_kind is null
            or sa_ok.obligation_kind = cl.endorsement_kind
          )
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'endorsement_requires_periodical_credit',
      'count', v_cnt,
      'message', format('%s certificate endorsement line(s) (EN) match a non-crediting or mismatched periodical survey; set Credit Periodical = Yes with matching survey kind or remove the endorsement.', v_cnt)
    ));
  end if;

  -- 7l. ADR-0041: Full-Term certificate endorsement slot validity (HSSC 3 Annual + 1 Intermediate/Periodical, etc.)
  select count(*) into v_cnt
    from survey.certificate_line cl
   where cl.job_id = v_job.id
     and cl.line_status = 'active'
     and cl.posted_report_id is null
     and cl.action_code = 'EN'
     and cl.ref_certificate_id is not null
     and private.certificate_endorsement_slot_error(
       v_job.id, cl.id, cl.ref_certificate_id, cl.action_code, cl.endorsement_kind, cl.anniversary_index
     ) is not null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'endorsement_slot_invalid',
      'count', v_cnt,
      'message', format('%s certificate endorsement line(s) (EN) have a missing, duplicate, or out-of-rule HSSC endorsement slot.', v_cnt)
    ));
  end if;

  -- 7m. ADR-0041 / IACS PR1C: 3-month Class Renewal extension requires a completed Annual-scope survey on the job
  select count(*) into v_cnt
    from survey.certificate_line cl
    join fleet.certificate c on c.id = cl.ref_certificate_id
   where cl.job_id = v_job.id
     and cl.line_status = 'active'
     and cl.posted_report_id is null
     and cl.action_code = 'EX'
     and c.validity_type = 'F'
     and (c.cert_code = 'CL' or c.internal_category = 'CL')
     and c.expiry_date is not null
     and cl.extended_date is not null
     and cl.extended_date > c.expiry_date
     and (
       cl.extended_date > (c.expiry_date + interval '3 months')::date
       or not exists (
         select 1
           from survey.survey_line sl
           left join fleet.survey_audit sa on sa.id = sl.survey_audit_id
           left join core.survey_audit_catalog cat on cat.id = coalesce(sl.survey_catalog_id, sa.survey_catalog_id)
          where sl.job_id = v_job.id
            and sl.execution_status = 'completed'
            and (
              cat.code in ('CL-EXT-A', 'CL-A')
              or (sa.obligation_kind = 'annual' and coalesce(sa.certificate_type_code, cat.certificate_type_code) = 'CL')
            )
       )
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'renewal_extension_requires_annual_scope_survey',
      'count', v_cnt,
      'message', format('%s Class renewal extension(s) (EX) exceed 3 months or lack a completed Annual-scope survey (CL-EXT-A / CL-A) required under IACS PR1C.', v_cnt)
    ));
  end if;

  -- 7n. ADR-0042: Staged continuous survey item completeness checks
  select count(*)::int into v_cnt
    from survey.job_continuous_survey_item jcsi
   where jcsi.job_id = v_job.id
     and jcsi.action = 'defer_with_coc'
     and jcsi.linked_finding_line_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'continuous_survey_coc_required',
      'count', v_cnt,
      'message', format('%s deferred continuous survey item(s) require a linked Condition of Class / Finding.', v_cnt)
    ));
  end if;

  select count(*)::int into v_cnt
    from survey.job_continuous_survey_item jcsi
   where jcsi.job_id = v_job.id
     and jcsi.action = 'credit'
     and jcsi.credit_method = 'ce_confirmatory'
     and jcsi.evidence_document_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'continuous_survey_ce_evidence_required',
      'count', v_cnt,
      'message', format('%s Chief Engineer confirmatory credit item(s) require an attached CE overhaul report document.', v_cnt)
    ));
  end if;

  -- 7o. ADR-0043: Overdue retroactive requirements block full-term issuance/endorsement
  -- of affected certificates unless closed or validly postponed in this report.
  if v_job.ship_id is not null then
    select count(distinct srr.id)::int into v_cnt
      from fleet.ship_retroactive_requirement srr
      join fleet.finding_comment fc on fc.id = srr.finding_comment_id
      join core.retroactive_requirement_certificate rrc
        on rrc.retroactive_requirement_id = srr.retroactive_requirement_id
      join survey.certificate_line cl
        on cl.job_id = v_job.id
       and cl.line_status = 'active'
       and cl.cert_code = rrc.certificate_type_code
       and cl.validity_type = 'FT'
       and cl.action_code in ('IS', 'EN')
     where srr.ship_id = v_job.ship_id
       and srr.applicability_status = 'applicable'
       and fc.finding_type = 'R'
       and fc.is_active is true
       and (
         fc.status = 'O'
         or (fc.status in ('A', 'P') and coalesce(fc.postponed_due_date, fc.due_date) < current_date)
       )
       and not exists (
         select 1
           from survey.finding_line fl
          where fl.job_id = v_job.id
            and fl.finding_comment_id = fc.id
            and (
              fl.status = 'C'
              or (fl.status = 'P' and fl.postponed_due_date >= current_date)
            )
       );
    if v_cnt > 0 then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'overdue_retroactive_requirement',
        'count', v_cnt,
        'message', format('%s overdue retroactive requirement(s) affect full-term certificate(s) in this report. Close or postpone with concurrence, or issue a short-term/conditional certificate.', v_cnt)
      ));
    end if;
  end if;

  -- 9. TOCA / Class Admission: block submission/release if any active overdue Condition of Class remains open (IACS PR1A)
  if v_job.ship_id is not null and exists (
    select 1
      from survey.class_admission_assessment a
     where a.ship_id = v_job.ship_id
       and a.status in ('scope_approved', 'interim_issued')
       and (
         a.survey_request_id = v_job.survey_request_id
         or exists (
           select 1
             from survey.class_admission_requirement r_sl
             join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
            where r_sl.assessment_id = a.id
              and sl.job_id = v_job.id
         )
       )
  ) then
    select count(*)::int into v_cnt
      from survey.finding_line fl
     where fl.job_id = v_job.id
       and fl.finding_type = 'C'
       and fl.status = 'A'
       and coalesce(fl.postponed_due_date, fl.due_date) < current_date;
    if v_cnt > 0 then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'toca_overdue_coc_open',
        'count', v_cnt,
        'message', format('%s active overdue Condition(s) of Class remain open on this TOCA report. Rectify/close onboard or obtain valid postponement before submission.', v_cnt)
      ));
    end if;
  end if;

  return v_issues;
end;
$$;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER TABLE checklist_section
ADD COLUMN default_completion_stage varchar(20) DEFAULT 'before_approval' NOT NULL CONSTRAINT checklist_section_default_stage_ck CHECK (default_completion_stage::text IN ('before_approval'::character varying, 'after_approval'::character varying));

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION checklist_section_upsert(p_checklist_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer, p_template_version_id uuid, p_sort_order integer, p_expected_row_version integer) TO PUBLIC;

GRANT EXECUTE ON FUNCTION job_checklist_post_approval_update(p_entry_id bigint, p_result text, p_remark text, p_not_applicable_reason text, p_expected_row_version integer) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_section_upsert(p_checklist_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer, p_template_version_id uuid, p_sort_order integer, p_expected_row_version integer) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION checklist_section_upsert(p_checklist_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer, p_template_version_id uuid, p_sort_order integer, p_expected_row_version integer) FROM int_manager;

REVOKE EXECUTE ON FUNCTION checklist_section_upsert(p_checklist_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer, p_template_version_id uuid, p_sort_order integer, p_expected_row_version integer) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION job_checklist_post_approval_update(p_entry_id bigint, p_result text, p_remark text, p_not_applicable_reason text, p_expected_row_version integer) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION job_checklist_post_approval_update(p_entry_id bigint, p_result text, p_remark text, p_not_applicable_reason text, p_expected_row_version integer) FROM int_manager;

REVOKE EXECUTE ON FUNCTION job_checklist_post_approval_update(p_entry_id bigint, p_result text, p_remark text, p_not_applicable_reason text, p_expected_row_version integer) FROM int_surveyor;

DROP FUNCTION IF EXISTS job_checklist_post_approval_update(bigint, text, text, text, integer);

DROP FUNCTION IF EXISTS checklist_section_upsert(text, text, text, text, text, integer, uuid, integer, integer);

CREATE OR REPLACE FUNCTION checklist_section_upsert(
    p_checklist_template_code text,
    p_code text,
    p_section_number text,
    p_title text,
    p_description text DEFAULT NULL,
    p_section_id integer DEFAULT NULL,
    p_template_version_id uuid DEFAULT NULL,
    p_sort_order integer DEFAULT 0,
    p_expected_row_version integer DEFAULT NULL,
    p_default_completion_stage text DEFAULT 'before_approval'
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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

  if p_section_id is null then
    if p_template_version_id is not null then
      v_ver_id := p_template_version_id;
    else
      select id into v_ver_id
        from core.checklist_template_version
       where checklist_template_code = upper(btrim(p_checklist_template_code))
         and status = 'draft'
       limit 1;
      if v_ver_id is null
         and not exists (
           select 1 from core.checklist_template_version
            where checklist_template_code = upper(btrim(p_checklist_template_code))
         )
         and exists (
           select 1 from core.checklist_template
            where code = upper(btrim(p_checklist_template_code))
              and status = 'draft'
         ) then
        insert into core.checklist_template_version (
          checklist_template_code, version_number, status, change_summary, created_by, updated_by
        ) values (
          upper(btrim(p_checklist_template_code)), 1, 'draft', 'Initial draft', private.uid(), private.uid()
        ) returning id into v_ver_id;
      end if;
    end if;
    if v_ver_id is null then
      raise exception 'draft_template_version_required: clone published version to draft before editing'
        using errcode = '22023';
    end if;
    perform private.set_change_context('Create checklist section', null);
    insert into core.checklist_section (
      template_version_id, code, section_number, title, description, default_completion_stage, sort_order
    ) values (
      v_ver_id, btrim(p_code), btrim(p_section_number), btrim(p_title), p_description,
      coalesce(nullif(btrim(p_default_completion_stage), ''), 'before_approval'),
      coalesce(p_sort_order, 0)
    ) returning id into v_id;
  else
    perform private.set_change_context('Update checklist section', null);
    if p_expected_row_version is not null and exists (
      select 1 from core.checklist_section cs
       where cs.id = p_section_id
         and cs.row_version <> p_expected_row_version
    ) then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;
    update core.checklist_section
       set code = btrim(p_code),
           section_number = btrim(p_section_number),
           title = btrim(p_title),
           description = p_description,
           default_completion_stage = coalesce(nullif(btrim(p_default_completion_stage), ''), default_completion_stage),
           sort_order = coalesce(p_sort_order, sort_order),
           row_version = row_version + 1
     where id = p_section_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

REVOKE EXECUTE ON FUNCTION checklist_section_upsert(p_checklist_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer, p_template_version_id uuid, p_sort_order integer, p_expected_row_version integer, p_default_completion_stage text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION checklist_entry_set_applicability(
    p_entry_id bigint,
    p_is_applicable boolean,
    p_reason text,
    p_expected_row_version integer
)
RETURNS bigint
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cur survey.checklist_entry;
  v_org_id uuid;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  if v_reason is null then
    raise exception 'applicability_override_reason_required' using errcode = '22023';
  end if;

  select * into v_cur from survey.checklist_entry where id = p_entry_id for update;
  if not found then
    raise exception 'checklist_entry_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_checklist_editable(v_cur.job_id, v_cur.completion_stage);

  if p_expected_row_version is null or v_cur.row_version <> p_expected_row_version then
    raise exception 'stale_row_version: checklist entry was modified by another user'
      using errcode = '40001';
  end if;

  select org_id into v_org_id from survey.job where id = v_cur.job_id;
  perform private.set_change_context('Override checklist item applicability: ' || v_reason, v_org_id);

  update survey.checklist_entry
     set is_applicable = p_is_applicable,
         applicable_reason = 'Surveyor override: ' || v_reason,
         result = case when p_is_applicable then 'N' else 'NA' end,
         result_outcome = case when p_is_applicable then 'not_examined' else 'not_applicable' end,
         not_applicable_reason = case when p_is_applicable then null else v_reason end,
         completed_by = case when p_is_applicable then null else private.uid() end,
         completed_at = case when p_is_applicable then null else now() end,
         carried_from_job_id = null,
         updated_at = now(),
         updated_by = private.uid(),
         row_version = row_version + 1
   where id = p_entry_id;

  return p_entry_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_item_upsert(
    p_section_id integer,
    p_item_number integer,
    p_content text,
    p_code text DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_required_notation_id integer DEFAULT NULL,
    p_reg_reference text DEFAULT NULL,
    p_is_mandatory boolean DEFAULT true,
    p_sort_order integer DEFAULT 0,
    p_item_id integer DEFAULT NULL,
    p_completion_stage text DEFAULT NULL,
    p_target_space_type text DEFAULT NULL,
    p_target_equipment_type text DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id integer;
  v_sec_default_stage text;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.set_change_context('Upsert checklist item', null);

  if p_item_id is null then
    select cs.default_completion_stage into v_sec_default_stage
      from core.checklist_section cs
     where cs.id = p_section_id;

    insert into core.checklist_item (
      section_id, code, item_number, content, description,
      target_space_type, target_equipment_type,
      required_notation_id, reg_reference, is_mandatory, completion_stage, sort_order
    ) values (
      p_section_id, nullif(btrim(p_code), ''), p_item_number, left(p_content, 1000), p_description,
      nullif(btrim(p_target_space_type), ''), nullif(btrim(p_target_equipment_type), ''),
      p_required_notation_id, p_reg_reference, coalesce(p_is_mandatory, true),
      coalesce(nullif(btrim(p_completion_stage), ''), v_sec_default_stage, 'before_approval'),
      coalesce(p_sort_order, 0)
    ) returning id into v_id;
  else
    if p_expected_row_version is not null and exists (
      select 1 from core.checklist_item ci
       where ci.id = p_item_id
         and ci.row_version <> p_expected_row_version
    ) then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;
    update core.checklist_item
       set code = nullif(btrim(p_code), ''),
           item_number = p_item_number,
           content = left(p_content, 1000),
           description = p_description,
           target_space_type = nullif(btrim(p_target_space_type), ''),
           target_equipment_type = nullif(btrim(p_target_equipment_type), ''),
           required_notation_id = p_required_notation_id,
           reg_reference = p_reg_reference,
           is_mandatory = coalesce(p_is_mandatory, true),
           completion_stage = coalesce(nullif(btrim(p_completion_stage), ''), completion_stage),
           sort_order = coalesce(p_sort_order, 0),
           updated_at = now(),
           row_version = row_version + 1
     where id = p_item_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_template_detail(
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
  v_tpl core.checklist_template;
  v_versions jsonb;
  v_active_ver core.checklist_template_version;
  v_sections jsonb := '[]'::jsonb;
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  select * into v_tpl from core.checklist_template where code = upper(btrim(p_code));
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
    'updatedBy', v.updated_by,
    'updatedAt', v.updated_at,
    'publishedBy', v.published_by,
    'publishedAt', v.published_at,
    'retiredAt', v.retired_at
  ) order by v.version_number desc), '[]'::jsonb)
    into v_versions
    from core.checklist_template_version v
   where v.checklist_template_code = v_tpl.code;

  if p_version_id is not null then
    select * into v_active_ver
      from core.checklist_template_version
     where id = p_version_id
       and checklist_template_code = v_tpl.code;
  else
    select * into v_active_ver
      from core.checklist_template_version
     where checklist_template_code = v_tpl.code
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
      'defaultCompletionStage', cs.default_completion_stage,
      'sortOrder', cs.sort_order,
      'isActive', cs.is_active,
      'conditions', coalesce((
        select jsonb_agg(jsonb_build_object(
          'id', csc.id,
          'conditionType', csc.condition_type,
          'conditionOperator', csc.condition_operator,
          'conditionValue', csc.condition_value,
          'conditionGroup', csc.condition_group
        ) order by csc.condition_group, csc.id)
        from core.checklist_section_condition csc
        where csc.section_id = cs.id
      ), '[]'::jsonb),
      'items', coalesce((
        select jsonb_agg(jsonb_build_object(
          'id', ci.id,
          'code', ci.code,
          'itemNumber', ci.item_number,
          'content', ci.content,
          'description', ci.description,
          'targetSpaceType', ci.target_space_type,
          'targetEquipmentType', ci.target_equipment_type,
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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

  select * into v_src from core.checklist_template_version where id = p_source_version_id;
  if not found then
    raise exception 'template_version_not_found' using errcode = 'P0002';
  end if;

  if exists (
    select 1 from core.checklist_template_version
     where checklist_template_code = v_src.checklist_template_code
       and status = 'draft'
  ) then
    raise exception 'draft_version_already_exists' using errcode = '23505';
  end if;

  select coalesce(max(version_number), 0) + 1
    into v_next_no
    from core.checklist_template_version
   where checklist_template_code = v_src.checklist_template_code;

  perform private.set_change_context('Clone checklist template version ' || v_src.checklist_template_code || ' v' || v_next_no, null);

  insert into core.checklist_template_version (
    checklist_template_code, version_number, status, change_summary, created_by, updated_by
  ) values (
    v_src.checklist_template_code, v_next_no, 'draft',
    coalesce(nullif(btrim(p_change_summary), ''), 'Cloned from v' || v_src.version_number),
    private.uid(), private.uid()
  ) returning id into v_new_ver_id;

  for v_sec in
    select * from core.checklist_section
     where template_version_id = p_source_version_id
     order by sort_order, section_number, id
  loop
    insert into core.checklist_section (
      template_version_id, code, section_number, title, description, default_completion_stage, sort_order, is_active
    ) values (
      v_new_ver_id, v_sec.code, v_sec.section_number, v_sec.title, v_sec.description, v_sec.default_completion_stage, v_sec.sort_order, v_sec.is_active
    ) returning id into v_new_sec_id;

    insert into core.checklist_section_condition (
      section_id, condition_type, condition_operator, condition_value, condition_group
    )
    select
      v_new_sec_id, condition_type, condition_operator, condition_value, condition_group
    from core.checklist_section_condition
    where section_id = v_sec.id
    order by condition_group, id;

    insert into core.checklist_section_include (
      section_id, include_template_code, include_section_code, exclude_item_codes, sort_order, is_active
    )
    select
      v_new_sec_id, include_template_code, include_section_code, exclude_item_codes, sort_order, is_active
    from core.checklist_section_include
    where section_id = v_sec.id
    order by sort_order, id;

    for v_item in
      select * from core.checklist_item
       where section_id = v_sec.id
       order by sort_order, item_number, id
    loop
      insert into core.checklist_item (
        section_id, code, item_number, content, description,
        target_space_type, target_equipment_type, required_notation_id, reg_reference,
        is_mandatory, completion_stage, sort_order, is_active
      ) values (
        v_new_sec_id, v_item.code, v_item.item_number, v_item.content, v_item.description,
        v_item.target_space_type, v_item.target_equipment_type, v_item.required_notation_id, v_item.reg_reference,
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
  perform private.assert_checklist_editable(v_ce.job_id, v_ce.completion_stage);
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
    subject, body, regulatory_reference, ship_breakdown_node_id,
    raised_by, created_by, updated_by
  ) values (
    v_ce.job_id, coalesce(p_finding_type, 'C'), coalesce(p_is_private, false),
    p_due_date, 'A', p_severity, v_subj, v_txt, v_ce.reg_reference, v_ce.ship_breakdown_node_id,
    private.uid(), private.uid(), private.uid()
  ) returning id into v_fl_id;

  update survey.checklist_entry
     set finding_line_id = v_fl_id,
         result = case
           when exists (select 1 from core.checklist_result cr where cr.code = result and cr.outcome = 'deficient') then result
           else 'D'
         end,
         result_outcome = 'deficient',
         remark = coalesce(nullif(btrim(remark), ''), v_txt),
         completed_by = null,
         completed_at = null,
         carried_from_job_id = null,
         updated_at = now(),
         updated_by = private.uid(),
         row_version = row_version + 1
   where id = p_entry_id;

  return v_fl_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_checklist_entry_upsert(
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
    p_expected_row_version integer DEFAULT NULL,
    p_clear_finding boolean DEFAULT false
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
  v_res core.checklist_result;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  -- F9: Entry creation must go through initialize / import / ad-hoc RPCs
  if p_entry_id is null then
    raise exception 'checklist_entry_id_required: use job_survey_line_initialize, job_checklist_import_catalog_items, or job_checklist_add_ad_hoc_entry to create entries'
      using errcode = '22023';
  end if;

  select * into v_cur
    from survey.checklist_entry
   where id = p_entry_id
     and job_id = p_job_id
     for update;
  if not found then
    raise exception 'checklist_entry_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_checklist_editable(p_job_id, v_cur.completion_stage);

  if p_result is not null then
    select * into v_res from core.checklist_result where code = p_result;
    if not found then
      raise exception 'invalid_checklist_result' using errcode = '22023';
    end if;
  end if;

  if p_finding_line_id is not null and not exists (
    select 1
      from survey.finding_line fl
     where fl.id = p_finding_line_id
       and fl.job_id = p_job_id
  ) then
    raise exception 'invalid_finding_line: finding line must belong to the same survey job'
      using errcode = '22023';
  end if;
  if v_cur.is_applicable is false then
    raise exception 'checklist_entry_not_applicable: override applicability via checklist_entry_set_applicability before recording a result'
      using errcode = '22023';
  end if;
  if p_ship_breakdown_node_id is not null and p_ship_breakdown_node_id is distinct from v_cur.ship_breakdown_node_id then
    raise exception 'checklist_entry_node_immutable: cannot reassign ship_breakdown_node_id on an existing entry'
      using errcode = '22023';
  end if;
  if p_expected_row_version is null then
    raise exception 'expected_row_version_required: checklist entry update requires expected_row_version'
      using errcode = '22023';
  end if;
  if v_cur.row_version <> p_expected_row_version then
    raise exception 'stale_row_version: checklist entry was modified by another user'
      using errcode = '40001';
  end if;

  select org_id into v_org_id from survey.job where id = p_job_id;
  perform private.set_change_context('Update report checklist entry', v_org_id);

  update survey.checklist_entry
     set result = coalesce(p_result, result),
         result_outcome = case when p_result is not null then v_res.outcome else result_outcome end,
         metadata = coalesce(p_metadata, metadata),
         remark = case when p_remark is not null then nullif(btrim(p_remark), '') else remark end,
         not_applicable_reason = case when p_not_applicable_reason is not null then nullif(btrim(p_not_applicable_reason), '') else not_applicable_reason end,
         finding_line_id = case
           when coalesce(p_clear_finding, false) then null
           else coalesce(p_finding_line_id, finding_line_id)
         end,
         completed_by = case
           when p_result is null then completed_by
           when v_res.outcome in ('satisfactory', 'not_applicable') then private.uid()
           else null
         end,
         completed_at = case
           when p_result is null then completed_at
           when v_res.outcome in ('satisfactory', 'not_applicable') then now()
           else null
         end,
         carried_from_job_id = case when p_result is not null then null else carried_from_job_id end,
         recorded_by = private.uid(),
         recorded_at = now(),
         updated_at = now(),
         updated_by = private.uid(),
         row_version = row_version + 1
   where id = p_entry_id
   returning id into v_id;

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
  perform private.assert_checklist_editable(v_ce.job_id, v_ce.completion_stage);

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
  v_completion_stage text;
  v_org_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_ev from survey.checklist_entry_evidence where id = p_evidence_id;
  if not found then
    raise exception 'checklist_evidence_not_found' using errcode = 'P0002';
  end if;
  select ce.completion_stage into v_completion_stage
    from survey.checklist_entry ce
   where ce.id = v_ev.checklist_entry_id;
  perform private.assert_checklist_editable(v_ev.job_id, v_completion_stage);
  select org_id into v_org_id from survey.job where id = v_ev.job_id;
  perform private.set_change_context('Remove checklist entry evidence', v_org_id);

  delete from survey.checklist_entry_evidence where id = p_evidence_id;
  return p_evidence_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_checklist_particular_update(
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
  v_completion_stage text;
  v_org_id uuid;
  v_validated text;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select cep.*
    into v_cur
    from survey.checklist_entry_particular cep
   where cep.id = p_particular_id
     for update of cep;
  if not found then
    raise exception 'checklist_particular_not_found' using errcode = 'P0002';
  end if;

  select ce.job_id, ce.completion_stage
    into v_job_id, v_completion_stage
    from survey.checklist_entry ce
   where ce.id = v_cur.checklist_entry_id;

  perform private.assert_checklist_editable(v_job_id, v_completion_stage);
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

CREATE OR REPLACE FUNCTION job_report_onboard_approve(
    p_job_report_id uuid,
    p_expected_row_version integer,
    p_reason text,
    p_issued_place text DEFAULT NULL,
    p_class_status text DEFAULT NULL,
    p_master_name text DEFAULT NULL,
    p_master_rank text DEFAULT NULL,
    p_remarks text DEFAULT NULL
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

CREATE OR REPLACE FUNCTION job_survey_statement_reissue(
    p_job_report_id uuid,
    p_reason text,
    p_issued_place text DEFAULT NULL,
    p_class_status text DEFAULT NULL,
    p_master_name text DEFAULT NULL,
    p_master_rank text DEFAULT NULL,
    p_remarks text DEFAULT NULL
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

GRANT EXECUTE ON FUNCTION checklist_section_upsert(p_checklist_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer, p_template_version_id uuid, p_sort_order integer, p_expected_row_version integer, p_default_completion_stage text) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_section_upsert(p_checklist_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer, p_template_version_id uuid, p_sort_order integer, p_expected_row_version integer, p_default_completion_stage text) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_section_upsert(p_checklist_template_code text, p_code text, p_section_number text, p_title text, p_description text, p_section_id integer, p_template_version_id uuid, p_sort_order integer, p_expected_row_version integer, p_default_completion_stage text) TO int_sysadmin;
