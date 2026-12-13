-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION checklist_insert_entry_with_particulars(
    p_job_id uuid,
    p_survey_line_id uuid,
    p_job_checklist_id uuid,
    p_survey_audit_id uuid,
    p_item_id integer,
    p_ship_breakdown_node_id uuid,
    p_sec_code text,
    p_sec_number text,
    p_sec_title text,
    p_item_code text,
    p_item_content text,
    p_reg_reference text,
    p_is_mandatory boolean,
    p_completion_stage text,
    p_sort_order integer,
    p_is_applicable boolean,
    p_applicable_reason text,
    p_last_cycle_close_at timestamptz DEFAULT NULL,
    p_allow_carry_forward boolean DEFAULT false
)
RETURNS TABLE(entry_id bigint, particulars_created integer)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_prior record;
  v_has_prior boolean := false;
  v_entry_id bigint;
  v_part_count integer := 0;
  v_result text;
  v_outcome text;
begin
  if p_allow_carry_forward is true and p_survey_audit_id is not null then
    -- F1 + F25: Carry over ONLY from same-cycle released PARTIAL attendance, matching item_code (or item_id fallback)
    select
      pce.id as prior_entry_id,
      pce.result,
      pcr.outcome as result_outcome,
      pce.remark,
      pce.not_applicable_reason,
      coalesce(pce.completed_by, pce.recorded_by) as completed_by,
      coalesce(pce.completed_at, pce.recorded_at) as completed_at,
      coalesce(pce.carried_from_job_id, pce.job_id) as carried_from_job_id
    into v_prior
    from survey.checklist_entry pce
    join survey.survey_line psl on psl.id = pce.survey_line_id
    join survey.job_report pjr on pjr.job_id = pce.job_id and pjr.status = 'released'
    join core.checklist_result pcr on pcr.code = pce.result
    where psl.survey_audit_id = p_survey_audit_id
      and pce.job_id <> p_job_id
      and psl.execution_status = 'partial'
      and pjr.released_at > coalesce(p_last_cycle_close_at, '-infinity'::timestamptz)
      and (
        (p_item_code is not null and pce.item_code = p_item_code)
        or pce.item_id = p_item_id
      )
      and pce.ship_breakdown_node_id is not distinct from p_ship_breakdown_node_id
      and pcr.outcome in ('satisfactory', 'not_applicable')
    order by pjr.released_at desc nulls last, pce.id desc
    limit 1;
    v_has_prior := found;
  end if;

  if v_has_prior then
    v_result := v_prior.result;
    v_outcome := v_prior.result_outcome;
  elsif coalesce(p_is_applicable, true) then
    v_result := 'N';
    v_outcome := 'not_examined';
  else
    v_result := 'NA';
    v_outcome := 'not_applicable';
  end if;

  insert into survey.checklist_entry (
    job_id, survey_line_id, job_checklist_id, survey_audit_id, item_id, ship_breakdown_node_id,
    is_ad_hoc, section_code, section_number, section_title, item_code, item_content,
    reg_reference, is_mandatory, completion_stage, sort_order, is_applicable, applicable_reason,
    result, result_outcome, remark, not_applicable_reason, completed_by, completed_at, carried_from_job_id,
    recorded_by, updated_by
  ) values (
    p_job_id, p_survey_line_id, p_job_checklist_id, p_survey_audit_id, p_item_id, p_ship_breakdown_node_id,
    false, p_sec_code, p_sec_number, p_sec_title, p_item_code, p_item_content,
    p_reg_reference, p_is_mandatory, coalesce(p_completion_stage, 'before_approval'), p_sort_order,
    coalesce(p_is_applicable, true), p_applicable_reason,
    v_result, v_outcome,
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
    insert into survey.checklist_entry_particular (
      checklist_entry_id, source_particular_id, ship_breakdown_node_id,
      attr_key, attr_title, data_type, unit, selection_options,
      min_value, max_value, is_required, sort_order, attr_result, updated_by
    )
    select
      v_entry_id, p.id, p_ship_breakdown_node_id,
      p.attr_key, p.attr_title, p.data_type, p.unit, p.selection_options,
      p.min_value, p.max_value, p.is_required, p.sort_order,
      case
        when v_has_prior then (
          select pp.attr_result from survey.checklist_entry_particular pp
           where pp.checklist_entry_id = v_prior.prior_entry_id
             and pp.attr_key = p.attr_key
           limit 1
        )
        when p.is_required is true then null
        else p.default_value
      end,
      private.uid()
    from core.checklist_item_particular p
    where p.checklist_item_id = p_item_id
    order by p.sort_order, p.id;
    get diagnostics v_part_count = row_count;
  end if;

  return query select v_entry_id, v_part_count;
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

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

REVOKE SELECT ON TABLE report_template FROM ext_user;

REVOKE SELECT ON TABLE report_template FROM int_auditor;

REVOKE SELECT ON TABLE report_template FROM int_compliance;

REVOKE SELECT ON TABLE report_template FROM int_coordinator;

REVOKE SELECT ON TABLE report_template FROM int_finance;

REVOKE SELECT ON TABLE report_template FROM int_hr;

REVOKE SELECT ON TABLE report_template FROM int_manager;

REVOKE SELECT ON TABLE report_template FROM int_surveyor;

REVOKE SELECT ON TABLE report_template FROM int_sysadmin;

REVOKE SELECT ON TABLE report_template FROM int_training;

REVOKE SELECT ON TABLE report_template FROM int_viewer;

DROP TRIGGER IF EXISTS report_template_audit_capture ON report_template;

DROP TABLE IF EXISTS report_template CASCADE;

CREATE TABLE IF NOT EXISTS checklist_template (
    code varchar(10),
    survey_catalog_id integer NOT NULL,
    workflow_type_code varchar(30),
    name varchar(100) NOT NULL,
    version varchar(20) NOT NULL,
    status varchar(20) DEFAULT 'published' NOT NULL,
    description text,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT checklist_template_pkey PRIMARY KEY (code),
    CONSTRAINT checklist_template_status_ck CHECK (status::text IN ('draft'::character varying, 'published'::character varying, 'retired'::character varying))
);

CREATE INDEX IF NOT EXISTS checklist_template_catalog_id_ix ON checklist_template (survey_catalog_id);

CREATE INDEX IF NOT EXISTS checklist_template_workflow_type_ix ON checklist_template (workflow_type_code);

ALTER TABLE checklist_template ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_template_read ON checklist_template FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE checklist_template
ADD CONSTRAINT checklist_template_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES survey_audit_catalog (id) ON DELETE CASCADE;

ALTER TABLE checklist_template
ADD CONSTRAINT checklist_template_workflow_type_code_fkey FOREIGN KEY (workflow_type_code) REFERENCES report_workflow_type (code) ON DELETE RESTRICT;

CREATE OR REPLACE TRIGGER checklist_template_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_template
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

ALTER TABLE core.checklist_template_version
ADD CONSTRAINT checklist_template_version_checklist_template_code_fkey FOREIGN KEY (checklist_template_code) REFERENCES core.checklist_template (code) ON DELETE CASCADE NOT VALID;

ALTER TABLE core.checklist_template_version VALIDATE CONSTRAINT checklist_template_version_checklist_template_code_fkey;

GRANT SELECT ON TABLE checklist_template TO ext_user;

GRANT SELECT ON TABLE checklist_template TO int_auditor;

GRANT SELECT ON TABLE checklist_template TO int_compliance;

GRANT SELECT ON TABLE checklist_template TO int_coordinator;

GRANT SELECT ON TABLE checklist_template TO int_finance;

GRANT SELECT ON TABLE checklist_template TO int_hr;

GRANT SELECT ON TABLE checklist_template TO int_manager;

GRANT SELECT ON TABLE checklist_template TO int_surveyor;

GRANT SELECT ON TABLE checklist_template TO int_sysadmin;

GRANT SELECT ON TABLE checklist_template TO int_training;

GRANT SELECT ON TABLE checklist_template TO int_viewer;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER TABLE survey.checklist_entry
ADD CONSTRAINT checklist_entry_recorded_by_fk FOREIGN KEY (recorded_by) REFERENCES iam.app_user (id) NOT VALID;

ALTER TABLE survey.checklist_entry VALIDATE CONSTRAINT checklist_entry_recorded_by_fk;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer, p_clear_finding boolean) TO PUBLIC;

GRANT EXECUTE ON FUNCTION job_report_checklist_particular_update(p_particular_id bigint, p_attr_result text, p_expected_row_version integer) TO PUBLIC;

GRANT EXECUTE ON FUNCTION job_report_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid, p_section_code text, p_only_unexamined boolean, p_not_applicable_reason text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION report_template_delete(p_code text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION report_template_detail(p_code text, p_version_id uuid) TO PUBLIC;

GRANT EXECUTE ON FUNCTION report_template_set_status(p_code text, p_status text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION report_template_upsert(p_code text, p_survey_catalog_id integer, p_name text, p_version text, p_workflow_type_code text, p_description text, p_file_path_html text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer, p_clear_finding boolean) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer, p_clear_finding boolean) FROM int_manager;

REVOKE EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer, p_clear_finding boolean) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION job_report_checklist_particular_update(p_particular_id bigint, p_attr_result text, p_expected_row_version integer) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION job_report_checklist_particular_update(p_particular_id bigint, p_attr_result text, p_expected_row_version integer) FROM int_manager;

REVOKE EXECUTE ON FUNCTION job_report_checklist_particular_update(p_particular_id bigint, p_attr_result text, p_expected_row_version integer) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION job_report_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid, p_section_code text, p_only_unexamined boolean, p_not_applicable_reason text) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION job_report_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid, p_section_code text, p_only_unexamined boolean, p_not_applicable_reason text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION job_report_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid, p_section_code text, p_only_unexamined boolean, p_not_applicable_reason text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION report_template_delete(p_code text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION report_template_delete(p_code text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION report_template_delete(p_code text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION report_template_detail(p_code text, p_version_id uuid) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION report_template_detail(p_code text, p_version_id uuid) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION report_template_detail(p_code text, p_version_id uuid) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION report_template_detail(p_code text, p_version_id uuid) FROM int_manager;

REVOKE EXECUTE ON FUNCTION report_template_detail(p_code text, p_version_id uuid) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION report_template_detail(p_code text, p_version_id uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION report_template_detail(p_code text, p_version_id uuid) FROM int_viewer;

REVOKE EXECUTE ON FUNCTION report_template_set_status(p_code text, p_status text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION report_template_set_status(p_code text, p_status text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION report_template_set_status(p_code text, p_status text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION report_template_upsert(p_code text, p_survey_catalog_id integer, p_name text, p_version text, p_workflow_type_code text, p_description text, p_file_path_html text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION report_template_upsert(p_code text, p_survey_catalog_id integer, p_name text, p_version text, p_workflow_type_code text, p_description text, p_file_path_html text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION report_template_upsert(p_code text, p_survey_catalog_id integer, p_name text, p_version text, p_workflow_type_code text, p_description text, p_file_path_html text) FROM int_sysadmin;

DROP FUNCTION IF EXISTS report_template_upsert(text, integer, text, text, text, text, text);

DROP FUNCTION IF EXISTS report_template_set_status(text, text);

DROP FUNCTION IF EXISTS report_template_detail(text, uuid);

DROP FUNCTION IF EXISTS report_template_delete(text);

DROP FUNCTION IF EXISTS job_report_checklist_section_batch_result(uuid, uuid, text, integer, uuid, text, boolean, text);

DROP FUNCTION IF EXISTS job_report_checklist_particular_update(bigint, text, integer);

DROP FUNCTION IF EXISTS job_report_checklist_entry_upsert(uuid, uuid, bigint, integer, uuid, text, jsonb, text, text, uuid, integer, boolean);

CREATE OR REPLACE FUNCTION checklist_template_delete(
    p_code text
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_tpl core.checklist_template;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

  select * into v_tpl from core.checklist_template where code = p_code for update;
  if not found then
    raise exception 'checklist_template_not_found' using errcode = 'P0002';
  end if;
  if v_tpl.status = 'published' or exists (
    select 1 from core.checklist_template_version
     where checklist_template_code = p_code and status = 'published'
  ) then
    raise exception 'cannot_delete_published_template' using errcode = '22023';
  end if;
  if exists (
    select 1
      from survey.job_checklist jc
      join core.checklist_template_version v on v.id = jc.template_version_id
     where v.checklist_template_code = p_code
  ) or exists (
    select 1
      from survey.checklist_entry ce
      join core.checklist_item ci on ci.id = ce.item_id
      join core.checklist_section cs on cs.id = ci.section_id
      join core.checklist_template_version v on v.id = cs.template_version_id
     where v.checklist_template_code = p_code
  ) then
    raise exception 'checklist_template_in_use' using errcode = '23503';
  end if;

  perform private.set_change_context('Delete unreferenced checklist template ' || p_code, null);
  delete from core.checklist_template where code = p_code;
  return p_code;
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

CREATE OR REPLACE FUNCTION checklist_template_set_status(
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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  if p_status = 'published' and not exists (
    select 1 from core.checklist_template_version
     where checklist_template_code = p_code
       and status = 'published'
  ) then
    raise exception 'published_template_version_required: publish a checklist template version instead of setting template status directly'
      using errcode = '22023';
  end if;
  perform private.set_change_context('Set checklist template status ' || p_code || ' -> ' || p_status, null);

  update core.checklist_template
     set status = p_status,
         is_active = (p_status <> 'retired'),
         updated_at = now(),
         row_version = row_version + 1
   where code = p_code;
  if not found then
    raise exception 'checklist_template_not_found' using errcode = 'P0002';
  end if;
  return p_code;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_template_upsert(
    p_code text,
    p_survey_catalog_id integer,
    p_name text,
    p_version text DEFAULT '1.0',
    p_workflow_type_code text DEFAULT NULL,
    p_description text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_code text := upper(btrim(p_code));
  v_existing core.checklist_template;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

  select * into v_existing from core.checklist_template where code = v_code;
  if found and v_existing.survey_catalog_id is distinct from p_survey_catalog_id and exists (
    select 1 from core.checklist_template_version
     where checklist_template_code = v_code
       and status = 'published'
  ) then
    raise exception 'template_catalog_locked: cannot change survey_catalog_id while published versions exist'
      using errcode = '22023';
  end if;

  perform private.set_change_context('Upsert checklist template ' || v_code, null);

  insert into core.checklist_template (
    code, survey_catalog_id, workflow_type_code, name, version, status, description
  ) values (
    v_code, p_survey_catalog_id, p_workflow_type_code, btrim(p_name), btrim(p_version), 'draft', p_description
  )
  on conflict (code) do update
     set survey_catalog_id = excluded.survey_catalog_id,
         workflow_type_code = excluded.workflow_type_code,
         name = excluded.name,
         version = excluded.version,
         description = excluded.description,
         updated_at = now(),
         row_version = core.checklist_template.row_version + 1;

  -- Ensure at least one version exists for newly created templates
  if not exists (select 1 from core.checklist_template_version where checklist_template_code = v_code) then
    insert into core.checklist_template_version (
      checklist_template_code, version_number, status, change_summary, created_by, updated_by
    ) values (
      v_code, 1, 'draft', 'Initial draft', private.uid(), private.uid()
    );
  end if;

  return v_code;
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
  perform private.assert_checklist_editable(p_job_id);

  -- F9: Entry creation must go through initialize / import / ad-hoc RPCs
  if p_entry_id is null then
    raise exception 'checklist_entry_id_required: use job_survey_line_initialize, job_checklist_import_catalog_items, or job_checklist_add_ad_hoc_entry to create entries'
      using errcode = '22023';
  end if;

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

  select * into v_cur
    from survey.checklist_entry
   where id = p_entry_id
     and job_id = p_job_id
     for update;
  if not found then
    raise exception 'checklist_entry_not_found' using errcode = 'P0002';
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

  perform private.assert_checklist_editable(v_job_id);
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

CREATE OR REPLACE FUNCTION job_checklist_section_batch_result(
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
  v_res core.checklist_result;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  perform private.assert_checklist_editable(p_job_id);

  select * into v_res
    from core.checklist_result
   where code = p_result;
  if not found then
    raise exception 'invalid_checklist_result' using errcode = '22023';
  end if;
  -- F6: Bulk update allows only satisfactory (without requires_remark) or not_applicable (with mandatory reason)
  if not (
    (v_res.outcome = 'satisfactory' and v_res.requires_remark is false)
    or v_res.outcome = 'not_applicable'
  ) then
    raise exception 'bulk_result_not_allowed: bulk updates allow only satisfactory (no remark required) or not_applicable results'
      using errcode = '22023';
  end if;
  if v_res.outcome = 'not_applicable' and nullif(btrim(coalesce(p_not_applicable_reason, '')), '') is null then
    raise exception 'bulk_na_reason_required: not_applicable_reason is mandatory for bulk N/A updates'
      using errcode = '22023';
  end if;

  select org_id into v_org_id from survey.job where id = p_job_id;
  perform private.set_change_context('Batch update checklist results', v_org_id);

  update survey.checklist_entry ce
     set result = p_result,
         result_outcome = v_res.outcome,
         not_applicable_reason = coalesce(nullif(btrim(p_not_applicable_reason), ''), ce.not_applicable_reason),
         completed_by = private.uid(),
         completed_at = now(),
         carried_from_job_id = null,
         recorded_by = private.uid(),
         recorded_at = now(),
         updated_at = now(),
         updated_by = private.uid(),
         row_version = ce.row_version + 1
   where ce.job_id = p_job_id
     and ce.survey_line_id = p_survey_line_id
     and ce.is_applicable is true
     and ce.completion_stage = 'before_approval'
     and ce.finding_line_id is null
     and (
       ce.result is null
       or exists (
         select 1
           from core.checklist_result cur_cr
          where cur_cr.code = ce.result
            and cur_cr.outcome = 'not_examined'
       )
     )
     and (p_ship_breakdown_node_id is null or ce.ship_breakdown_node_id = p_ship_breakdown_node_id)
     and (p_section_code is null or ce.section_code = p_section_code)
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

CREATE OR REPLACE VIEW checklist_templates WITH (security_invoker=true) AS
 SELECT rt.code,
    rt.survey_catalog_id,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    sac.is_periodical AS survey_catalog_is_periodical,
    rt.workflow_type_code,
    rt.name,
    rt.version,
    rt.status,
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
   FROM core.checklist_template rt
     LEFT JOIN core.survey_audit_catalog sac ON sac.id = rt.survey_catalog_id
     LEFT JOIN LATERAL ( SELECT v.id,
            v.version_number
           FROM core.checklist_template_version v
          WHERE v.checklist_template_code::text = rt.code::text AND v.status::text = 'published'::text AND (v.effective_from IS NULL OR v.effective_from <= CURRENT_DATE)
          ORDER BY v.effective_from DESC NULLS LAST, v.version_number DESC
         LIMIT 1) pub ON true
     LEFT JOIN core.checklist_template_version drf ON drf.checklist_template_code::text = rt.code::text AND drf.status::text = 'draft'::text;

REVOKE EXECUTE ON FUNCTION checklist_template_delete(p_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_template_detail(p_code text, p_version_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_template_set_status(p_code text, p_status text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_template_upsert(p_code text, p_survey_catalog_id integer, p_name text, p_version text, p_workflow_type_code text, p_description text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer, p_clear_finding boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_checklist_particular_update(p_particular_id bigint, p_attr_result text, p_expected_row_version integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid, p_section_code text, p_only_unexamined boolean, p_not_applicable_reason text) FROM PUBLIC;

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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.validate_condition_definition(p_condition_type, p_condition_operator, p_condition_value);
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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  if exists (select 1 from survey.checklist_entry where item_id = p_item_id) then
    raise exception 'checklist_item_in_use' using errcode = '23503';
  end if;
  perform private.set_change_context('Delete unreferenced checklist item', null);
  delete from core.checklist_item where id = p_item_id;
  return p_item_id;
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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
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
    p_required_notation_id integer DEFAULT NULL,
    p_reg_reference text DEFAULT NULL,
    p_is_mandatory boolean DEFAULT true,
    p_sort_order integer DEFAULT 0,
    p_item_id integer DEFAULT NULL,
    p_completion_stage text DEFAULT 'before_approval',
    p_target_space_type text DEFAULT NULL,
    p_target_equipment_type text DEFAULT NULL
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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.set_change_context('Upsert checklist item', null);

  if p_item_id is null then
    insert into core.checklist_item (
      section_id, code, item_number, content, description,
      target_space_type, target_equipment_type,
      required_notation_id, reg_reference, is_mandatory, completion_stage, sort_order
    ) values (
      p_section_id, nullif(btrim(p_code), ''), p_item_number, left(p_content, 1000), p_description,
      nullif(btrim(p_target_space_type), ''), nullif(btrim(p_target_equipment_type), ''),
      p_required_notation_id, p_reg_reference, coalesce(p_is_mandatory, true), coalesce(nullif(btrim(p_completion_stage), ''), 'before_approval'), coalesce(p_sort_order, 0)
    ) returning id into v_id;
  else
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
           updated_at = now()
     where id = p_item_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_section_condition_delete(
    p_condition_id integer
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.set_change_context('Delete checklist section applicability condition', null);
  delete from core.checklist_section_condition where id = p_condition_id;
  return p_condition_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_section_condition_upsert(
    p_section_id integer,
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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.validate_condition_definition(p_condition_type, p_condition_operator, p_condition_value);
  perform private.set_change_context('Upsert checklist section applicability condition', null);

  if p_condition_id is null then
    insert into core.checklist_section_condition (
      section_id, condition_type, condition_operator, condition_value, condition_group
    ) values (
      p_section_id, btrim(p_condition_type), coalesce(nullif(btrim(p_condition_operator), ''), 'eq'),
      btrim(p_condition_value), coalesce(p_condition_group, 1)
    ) returning id into v_id;
  else
    update core.checklist_section_condition
       set condition_type = btrim(p_condition_type),
           condition_operator = coalesce(nullif(btrim(p_condition_operator), ''), 'eq'),
           condition_value = btrim(p_condition_value),
           condition_group = coalesce(p_condition_group, condition_group)
     where id = p_condition_id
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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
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
    p_checklist_template_code text,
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
      template_version_id, code, section_number, title, description, sort_order, is_active
    ) values (
      v_new_ver_id, v_sec.code, v_sec.section_number, v_sec.title, v_sec.description, v_sec.sort_order, v_sec.is_active
    ) returning id into v_new_sec_id;

    insert into core.checklist_section_condition (
      section_id, condition_type, condition_operator, condition_value, condition_group
    )
    select
      v_new_sec_id, condition_type, condition_operator, condition_value, condition_group
    from core.checklist_section_condition
    where section_id = v_sec.id
    order by condition_group, id;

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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

  select * into v_ver from core.checklist_template_version where id = p_version_id for update;
  if not found then
    raise exception 'template_version_not_found' using errcode = 'P0002';
  end if;
  if v_ver.status <> 'draft' then
    raise exception 'only_draft_version_can_be_published' using errcode = '22023';
  end if;

  -- Four-eyes document control (OD-1): draft author or last editor cannot publish own checklist version
  if private.uid() = v_ver.created_by or private.uid() = v_ver.updated_by then
    raise exception 'four_eyes_violation: draft author or last editor cannot publish own checklist template version'
      using errcode = '42501';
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

  -- F15: Publish-time integrity validation (unique non-null item codes & valid selection_options arrays)
  if exists (
    select 1
      from core.checklist_item ci
      join core.checklist_section cs on cs.id = ci.section_id
     where cs.template_version_id = p_version_id
       and cs.is_active is true
       and ci.is_active is true
       and nullif(btrim(coalesce(ci.code, '')), '') is not null
     group by upper(btrim(ci.code))
    having count(*) > 1
  ) then
    raise exception 'duplicate_checklist_item_code: active items within a template version must have unique codes'
      using errcode = '22023';
  end if;

  if exists (
    select 1
      from core.checklist_item_particular cip
      join core.checklist_item ci on ci.id = cip.checklist_item_id
      join core.checklist_section cs on cs.id = ci.section_id
     where cs.template_version_id = p_version_id
       and cs.is_active is true
       and ci.is_active is true
       and cip.data_type in ('selection', 'multi_select')
       and (
         cip.selection_options is null
         or jsonb_typeof(cip.selection_options) <> 'array'
         or jsonb_array_length(cip.selection_options) = 0
       )
  ) then
    raise exception 'invalid_particular_selection_options: selection/multi_select particulars require non-empty selection_options array'
      using errcode = '22023';
  end if;

  perform private.set_change_context('Publish checklist template version ' || v_ver.checklist_template_code || ' v' || v_ver.version_number, null);

  -- F13: Only auto-retire currently active published versions when the new version takes effect immediately;
  -- future-dated rule amendments (effective_from > current_date) coexist as staged published versions.
  if coalesce(p_effective_from, current_date) <= current_date then
    update core.checklist_template_version
       set status = 'retired',
           retired_by = private.uid(),
           retired_at = now(),
           row_version = row_version + 1
     where checklist_template_code = v_ver.checklist_template_code
       and status = 'published'
       and (effective_from is null or effective_from <= current_date);
  end if;

  update core.checklist_template_version
     set status = 'published',
         effective_from = coalesce(p_effective_from, current_date),
         change_summary = coalesce(nullif(btrim(p_change_summary), ''), change_summary),
         published_by = private.uid(),
         published_at = now(),
         row_version = row_version + 1
   where id = p_version_id;

  update core.checklist_template
     set status = 'published',
         version = v_ver.version_number::text || '.0',
         is_active = true,
         updated_at = now(),
         row_version = row_version + 1
   where code = v_ver.checklist_template_code;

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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

  select * into v_ver from core.checklist_template_version where id = p_version_id for update;
  if not found then
    raise exception 'template_version_not_found' using errcode = 'P0002';
  end if;
  if v_ver.status <> 'published' then
    raise exception 'only_published_version_can_be_retired' using errcode = '22023';
  end if;

  perform private.set_change_context('Retire checklist template version ' || v_ver.checklist_template_code || ' v' || v_ver.version_number, null);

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

  -- F8 + F20: Only attending lead or non-monitor participants may attest post-approval checklist items
  if v_uid <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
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

CREATE OR REPLACE FUNCTION job_survey_line_initialize(
    p_survey_line_id uuid,
    p_checklist_template_code text DEFAULT NULL,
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
  v_last_cycle_close_at timestamptz;
  v_existing_jc_id uuid;
  v_existing_ver_id uuid;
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

  -- Determine boundary of the most recent completed/credited cycle on this survey_audit_id
  -- so split-attendance pinning and carry-over only apply within the same open cycle.
  if v_sl.survey_audit_id is not null then
    select max(cjr.released_at)
      into v_last_cycle_close_at
      from survey.survey_line csl
      join survey.job_report cjr
        on cjr.job_id = csl.job_id
       and cjr.status = 'released'
     where csl.survey_audit_id = v_sl.survey_audit_id
       and csl.job_id <> v_sl.job_id
       and csl.execution_status = 'completed'
       and csl.credit_periodical is true;
  end if;

  -- Resolve published checklist_template_version
  if p_template_version_id is not null then
    select * into v_ver
      from core.checklist_template_version
     where id = p_template_version_id
       and status = 'published';
    if not found then
      raise exception 'checklist_template_not_found_or_not_published' using errcode = 'P0002';
    end if;
  elsif p_checklist_template_code is not null then
    select v.* into v_ver
      from core.checklist_template_version v
      join core.checklist_template rt on rt.code = v.checklist_template_code
     where rt.code = p_checklist_template_code
       and rt.is_active is true
       and v.status = 'published'
       and (v.effective_from is null or v.effective_from <= current_date)
     limit 1;
    if not found then
      raise exception 'checklist_template_not_found_or_not_published' using errcode = 'P0002';
    end if;
  elsif v_sl.survey_audit_id is not null then
    -- ADR-0040 Phase 5: Pin to template_version_id ONLY from a prior released PARTIAL attendance in the same open cycle
    select v.* into v_ver
      from survey.job_checklist prev_jc
      join survey.survey_line prev_sl on prev_sl.id = prev_jc.survey_line_id
      join survey.job_report prev_jr on prev_jr.job_id = prev_jc.job_id and prev_jr.status = 'released'
      join core.checklist_template_version v on v.id = prev_jc.template_version_id
     where prev_sl.survey_audit_id = v_sl.survey_audit_id
       and prev_jc.job_id <> v_sl.job_id
       and prev_sl.execution_status = 'partial'
       and prev_jr.released_at > coalesce(v_last_cycle_close_at, '-infinity'::timestamptz)
     order by prev_jr.released_at desc nulls last
     limit 1;
    if v_ver.id is null and v_sl.survey_catalog_id is not null then
      select v.* into v_ver
        from core.checklist_template_version v
        join core.checklist_template rt on rt.code = v.checklist_template_code
       where rt.survey_catalog_id = v_sl.survey_catalog_id
         and rt.is_active is true
         and v.status = 'published'
         and (v.effective_from is null or v.effective_from <= current_date)
       order by v.effective_from desc nulls last, v.published_at desc nulls last, rt.code
       limit 1;
    end if;
  elsif v_sl.survey_catalog_id is not null then
    select v.* into v_ver
      from core.checklist_template_version v
      join core.checklist_template rt on rt.code = v.checklist_template_code
     where rt.survey_catalog_id = v_sl.survey_catalog_id
       and rt.is_active is true
       and v.status = 'published'
       and (v.effective_from is null or v.effective_from <= current_date)
     order by v.effective_from desc nulls last, v.published_at desc nulls last, rt.code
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
        select jsonb_agg(cn.notation_code order by cn.notation_code)
          from fleet.ship_class_notation scn
          join core.class_notation cn on cn.id = scn.notation_id
         where scn.ship_id = v_job.ship_id
           and scn.status = 'active'
      ), '[]'::jsonb)
    );
  end if;

  perform private.set_change_context('Initialize survey checklist from template ' || v_ver.checklist_template_code, v_job.org_id);

  select id, template_version_id
    into v_existing_jc_id, v_existing_ver_id
    from survey.job_checklist
   where job_id = v_sl.job_id
     and survey_line_id = v_sl.id
     for update;

  if v_existing_jc_id is not null and v_existing_ver_id is distinct from v_ver.id then
    if exists (
      select 1
        from survey.checklist_entry ce
       where ce.survey_line_id = v_sl.id
         and (
           (ce.is_applicable is true and ce.result is not null and ce.result <> 'N')
           or nullif(btrim(coalesce(ce.remark, '')), '') is not null
           or nullif(btrim(coalesce(ce.not_applicable_reason, '')), '') is not null
           or ce.finding_line_id is not null
           or ce.is_ad_hoc is true
           or exists (
             select 1 from survey.checklist_entry_evidence ev
              where ev.checklist_entry_id = ce.id
           )
           or exists (
             select 1 from survey.checklist_entry_particular cep
              where cep.checklist_entry_id = ce.id
                and nullif(btrim(coalesce(cep.attr_result, '')), '') is not null
           )
         )
    ) then
      raise exception 'checklist_version_change_blocked: cannot switch checklist template version after results, remarks, measurements, or evidence have been recorded'
        using errcode = '22023';
    end if;

    delete from survey.checklist_entry_evidence ev
     using survey.checklist_entry ce
     where ev.checklist_entry_id = ce.id
       and ce.survey_line_id = v_sl.id
       and ce.is_ad_hoc is false;

    delete from survey.checklist_entry
     where survey_line_id = v_sl.id
       and is_ad_hoc is false;
  end if;

  insert into survey.job_checklist (
    job_id, survey_line_id, template_version_id, template_code, template_version_number,
    target_flag_code, applicability_snapshot, generated_by, generated_at, updated_at, updated_by
  ) values (
    v_sl.job_id, v_sl.id, v_ver.id, v_ver.checklist_template_code, v_ver.version_number,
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

    if (
      v_item.target_space_type is not null
      or v_item.target_equipment_type is not null
    ) and v_job.ship_id is not null then
      for v_node in
        select sbn.id
          from fleet.ship_breakdown_node sbn
         where sbn.ship_id = v_job.ship_id
           and sbn.status = 'active'
           and (v_item.target_space_type is null or sbn.space_type = v_item.target_space_type)
           and (v_item.target_equipment_type is null or sbn.equipment_type = v_item.target_equipment_type)
         order by sbn.sort_order, sbn.code
      loop
        v_has_nodes := true;
        select ins.entry_id, ins.particulars_created
          into v_entry_id, v_part_count
          from private.checklist_insert_entry_with_particulars(
            v_sl.job_id, v_sl.id, v_jc_id, v_sl.survey_audit_id, v_item.id, v_node.id,
            v_item.sec_code, v_item.sec_number, v_item.sec_title, v_item.code, v_item.content,
            v_item.reg_reference, v_item.is_mandatory, v_item.completion_stage, v_item.sort_order,
            coalesce(v_app.is_applicable, true), v_app.reason, v_last_cycle_close_at, true
          ) ins;
        if v_entry_id is not null then
          v_entries_created := v_entries_created + 1;
          v_particulars_created := v_particulars_created + coalesce(v_part_count, 0);
        end if;
      end loop;
    end if;

    if not v_has_nodes then
      select ins.entry_id, ins.particulars_created
        into v_entry_id, v_part_count
        from private.checklist_insert_entry_with_particulars(
          v_sl.job_id, v_sl.id, v_jc_id, v_sl.survey_audit_id, v_item.id, null,
          v_item.sec_code, v_item.sec_number, v_item.sec_title, v_item.code, v_item.content,
          v_item.reg_reference, v_item.is_mandatory, v_item.completion_stage, v_item.sort_order,
          coalesce(v_app.is_applicable, true), v_app.reason, v_last_cycle_close_at, true
        ) ins;
      if v_entry_id is not null then
        v_entries_created := v_entries_created + 1;
        v_particulars_created := v_particulars_created + coalesce(v_part_count, 0);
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
    'templateCode', v_ver.checklist_template_code,
    'templateVersionNumber', v_ver.version_number,
    'alreadyInitialized', v_sl.initialized,
    'entriesCreated', v_entries_created,
    'particularsCreated', v_particulars_created
  );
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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  if exists (select 1 from survey.job where report_workflow_type_code = p_code)
     or exists (select 1 from survey.job_report where workflow_type_code = p_code)
     or exists (select 1 from core.checklist_template where workflow_type_code = p_code) then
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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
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

GRANT EXECUTE ON FUNCTION checklist_template_delete(p_code text) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_template_delete(p_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_template_delete(p_code text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_template_detail(p_code text, p_version_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION checklist_template_detail(p_code text, p_version_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_template_detail(p_code text, p_version_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION checklist_template_detail(p_code text, p_version_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_template_detail(p_code text, p_version_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION checklist_template_detail(p_code text, p_version_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_template_detail(p_code text, p_version_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION checklist_template_set_status(p_code text, p_status text) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_template_set_status(p_code text, p_status text) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_template_set_status(p_code text, p_status text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_template_upsert(p_code text, p_survey_catalog_id integer, p_name text, p_version text, p_workflow_type_code text, p_description text) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_template_upsert(p_code text, p_survey_catalog_id integer, p_name text, p_version text, p_workflow_type_code text, p_description text) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_template_upsert(p_code text, p_survey_catalog_id integer, p_name text, p_version text, p_workflow_type_code text, p_description text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION job_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer, p_clear_finding boolean) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer, p_clear_finding boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION job_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer, p_clear_finding boolean) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_checklist_particular_update(p_particular_id bigint, p_attr_result text, p_expected_row_version integer) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_checklist_particular_update(p_particular_id bigint, p_attr_result text, p_expected_row_version integer) TO int_manager;

GRANT EXECUTE ON FUNCTION job_checklist_particular_update(p_particular_id bigint, p_attr_result text, p_expected_row_version integer) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid, p_section_code text, p_only_unexamined boolean, p_not_applicable_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid, p_section_code text, p_only_unexamined boolean, p_not_applicable_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_checklist_section_batch_result(p_job_id uuid, p_survey_line_id uuid, p_result text, p_section_id integer, p_ship_breakdown_node_id uuid, p_section_code text, p_only_unexamined boolean, p_not_applicable_reason text) TO int_surveyor;

GRANT SELECT ON TABLE checklist_templates TO int_auditor;

GRANT SELECT ON TABLE checklist_templates TO int_compliance;

GRANT SELECT ON TABLE checklist_templates TO int_coordinator;

GRANT SELECT ON TABLE checklist_templates TO int_finance;

GRANT SELECT ON TABLE checklist_templates TO int_hr;

GRANT SELECT ON TABLE checklist_templates TO int_manager;

GRANT SELECT ON TABLE checklist_templates TO int_surveyor;

GRANT SELECT ON TABLE checklist_templates TO int_sysadmin;

GRANT SELECT ON TABLE checklist_templates TO int_training;

GRANT SELECT ON TABLE checklist_templates TO int_viewer;
