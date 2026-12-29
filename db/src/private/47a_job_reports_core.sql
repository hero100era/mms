-- C-5 & D-3: Single source of truth for renewal expiry calculation and instrument-specific legal basis citation.
create function private.renewal_new_expiry(
  p_done_date date,
  p_cycle_expiry_date date,
  p_dispensation_i_14_g boolean default false,
  p_obligation_kind text default 'renewal',
  p_certificate_type_code text default null
)
returns table (
  new_expiry date,
  legal_basis text
)
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_code text := upper(coalesce(p_certificate_type_code, ''));
  v_is_ism boolean := p_obligation_kind = 'audit_renewal' and (v_code in ('SMC', 'DOC') or v_code like 'ISM%');
  v_is_isps boolean := p_obligation_kind = 'audit_renewal' and (v_code in ('ISSC') or v_code like 'ISPS%');
  v_is_mlc boolean := p_obligation_kind = 'audit_renewal' and (v_code in ('MLC', 'DMLC') or v_code like 'MLC%');
  v_case text;
begin
  if p_done_date < (p_cycle_expiry_date - interval '3 months')::date then
    new_expiry := (p_done_date + interval '5 years')::date;
    v_case := 'early';
  elsif p_done_date <= p_cycle_expiry_date then
    new_expiry := (p_cycle_expiry_date + interval '5 years')::date;
    v_case := 'within_window';
  elsif coalesce(p_dispensation_i_14_g, false) is true then
    new_expiry := (p_done_date + interval '5 years')::date;
    v_case := 'dispensation';
  else
    new_expiry := (p_cycle_expiry_date + interval '5 years')::date;
    v_case := 'after_expiry';
  end if;

  if v_is_ism then
    legal_basis := case v_case
      when 'early' then 'ISM Code Part B 13.11 (early renewal)'
      when 'within_window' then 'ISM Code Part B 13.10'
      when 'dispensation' then 'ISM Code Part B 13.13 (dispensation)'
      else 'ISM Code Part B 13.11'
    end;
  elsif v_is_isps then
    legal_basis := case v_case
      when 'early' then 'ISPS Code Part A/19.3.2.2'
      when 'within_window' then 'ISPS Code Part A/19.3.2.1'
      when 'dispensation' then 'ISPS Code Part A/19.3.6 (dispensation)'
      else 'ISPS Code Part A/19.3.2.2'
    end;
  elsif v_is_mlc then
    legal_basis := case v_case
      when 'early' then 'MLC, 2006 Standard A5.1.3(3)(b)'
      when 'within_window' then 'MLC, 2006 Standard A5.1.3(3)(a)'
      when 'dispensation' then 'MLC, 2006 Standard A5.1.3(4) (dispensation)'
      else 'MLC, 2006 Standard A5.1.3(3)(b)'
    end;
  else
    legal_basis := case v_case
      when 'early' then 'SOLAS I/14(b)(iii)'
      when 'within_window' then 'SOLAS I/14(b)(i)'
      when 'dispensation' then 'SOLAS I/14(g)'
      else 'SOLAS I/14(b)(ii)'
    end;
  end if;

  return next;
end;
$$;

revoke all on function private.renewal_new_expiry(date, date, boolean, text, text) from public;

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

-- Stage-1 / Stage-2 split guard: allows editing post-onboard reporting items in 'draft' or 'onboard_approved'
-- while onboard-committed items remain locked via private.assert_report_editable (draft-only).
create function private.assert_report_reporting_editable(p_job_id uuid)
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

-- F20: Checklist attestation guard — only lead or attending non-monitor participants may record results, measurements, or evidence.
create function private.assert_checklist_editable(
  p_job_id uuid,
  p_completion_stage text default 'before_approval'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.report_content_hash(
  p_job_id uuid,
  p_include_after_approval boolean default true
)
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
        'issuing_society_code', cl.issuing_society_code,
        'flag_code_at_issuance', cl.flag_code_at_issuance,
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

-- ADR-0041: Validate HSSC/Class endorsement slot against certificate profile, ledger, and sibling staged lines
create function private.certificate_endorsement_slot_error(
  p_job_id uuid,
  p_certificate_line_id uuid,
  p_ref_certificate_id uuid,
  p_action_code text,
  p_endorsement_kind text,
  p_anniversary_index smallint
)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_cert fleet.certificate;
  v_profile text;
  v_kind text := nullif(lower(btrim(p_endorsement_kind)), '');
  v_alt_kind text;
  v_exclude_id uuid := coalesce(p_certificate_line_id, '00000000-0000-0000-0000-000000000000'::uuid);
  v_slot_taken boolean := false;
  v_alt_taken boolean := false;
  v_y2_is_annual boolean := false;
  v_y3_is_annual boolean := false;
begin
  if p_action_code <> 'EN' or p_ref_certificate_id is null then
    return null;
  end if;

  select c.* into v_cert from fleet.certificate c where c.id = p_ref_certificate_id;
  if not found then
    return 'certificate_not_found';
  end if;

  select coalesce(ct.endorsement_profile, 'none')
    into v_profile
    from core.certificate_type ct
   where ct.code = v_cert.cert_code;
  v_profile := coalesce(v_profile, 'none');

  if v_kind = 'bottom' then
    if v_cert.validity_type <> 'F' then
      return 'endorsement_requires_full_term';
    end if;
    return null;
  end if;

  if v_cert.validity_type <> 'F' then
    return 'endorsement_requires_full_term';
  end if;

  if v_profile = 'none' then
    return 'certificate_type_not_endorsable';
  end if;

  if v_kind is null then
    return 'endorsement_kind_required';
  end if;

  if v_profile = 'annual_3_intermediate_1' then
    if v_kind not in ('annual', 'intermediate') then
      return 'endorsement_kind_invalid_for_profile';
    end if;
    if p_anniversary_index is null or p_anniversary_index not between 1 and 4 then
      return 'endorsement_anniversary_required';
    end if;
    if v_kind = 'intermediate' and p_anniversary_index not in (2, 3) then
      return 'endorsement_intermediate_window_invalid';
    end if;
  elsif v_profile = 'annual_3_periodical_1' then
    if v_kind not in ('annual', 'periodical') then
      return 'endorsement_kind_invalid_for_profile';
    end if;
    if p_anniversary_index is null or p_anniversary_index not between 1 and 4 then
      return 'endorsement_anniversary_required';
    end if;
    if v_kind = 'periodical' and p_anniversary_index not in (2, 3) then
      return 'endorsement_periodical_window_invalid';
    end if;
  elsif v_profile = 'annual_4' then
    if v_kind <> 'annual' then
      return 'endorsement_kind_invalid_for_profile';
    end if;
    if p_anniversary_index is null or p_anniversary_index not between 1 and 4 then
      return 'endorsement_anniversary_required';
    end if;
  elsif v_profile = 'periodical_4' then
    if v_kind <> 'periodical' then
      return 'endorsement_kind_invalid_for_profile';
    end if;
    if p_anniversary_index is null or p_anniversary_index not between 1 and 4 then
      return 'endorsement_anniversary_required';
    end if;
  elsif v_profile = 'intermediate_1' then
    if v_kind <> 'intermediate' then
      return 'endorsement_kind_invalid_for_profile';
    end if;
    if p_anniversary_index is not null then
      return 'endorsement_anniversary_not_applicable';
    end if;
  end if;

  -- Check existing ledger + other unposted active staged lines on this job
  if v_profile = 'intermediate_1' then
    select exists (
      select 1 from fleet.certificate_endorsement ce
       where ce.certificate_id = p_ref_certificate_id
         and ce.endorsement_kind = 'intermediate'
      union all
      select 1 from survey.certificate_line cl
       where cl.job_id = p_job_id
         and cl.id <> v_exclude_id
         and cl.ref_certificate_id = p_ref_certificate_id
         and cl.line_status = 'active'
         and cl.posted_report_id is null
         and cl.action_code = 'EN'
         and cl.endorsement_kind = 'intermediate'
    ) into v_slot_taken;
    if v_slot_taken then
      return 'endorsement_slot_already_filled';
    end if;
    return null;
  end if;

  select exists (
    select 1 from fleet.certificate_endorsement ce
     where ce.certificate_id = p_ref_certificate_id
       and ce.endorsement_kind in ('annual', 'intermediate', 'periodical')
       and ce.anniversary_index = p_anniversary_index
    union all
    select 1 from survey.certificate_line cl
     where cl.job_id = p_job_id
       and cl.id <> v_exclude_id
       and cl.ref_certificate_id = p_ref_certificate_id
       and cl.line_status = 'active'
       and cl.posted_report_id is null
       and cl.action_code = 'EN'
       and cl.endorsement_kind in ('annual', 'intermediate', 'periodical')
       and cl.anniversary_index = p_anniversary_index
  ) into v_slot_taken;

  if v_slot_taken then
    return 'endorsement_slot_already_filled';
  end if;

  if v_profile in ('annual_3_intermediate_1', 'annual_3_periodical_1') then
    v_alt_kind := case when v_profile = 'annual_3_intermediate_1' then 'intermediate' else 'periodical' end;

    select exists (
      select 1 from fleet.certificate_endorsement ce
       where ce.certificate_id = p_ref_certificate_id
         and ce.endorsement_kind = v_alt_kind
      union all
      select 1 from survey.certificate_line cl
       where cl.job_id = p_job_id
         and cl.id <> v_exclude_id
         and cl.ref_certificate_id = p_ref_certificate_id
         and cl.line_status = 'active'
         and cl.posted_report_id is null
         and cl.action_code = 'EN'
         and cl.endorsement_kind = v_alt_kind
    ) into v_alt_taken;

    if v_kind = v_alt_kind and v_alt_taken then
      return 'endorsement_intermediate_already_used';
    end if;

    if v_kind = 'annual' and p_anniversary_index = 3 then
      select exists (
        select 1 from fleet.certificate_endorsement ce
         where ce.certificate_id = p_ref_certificate_id
           and ce.endorsement_kind = 'annual'
           and ce.anniversary_index = 2
        union all
        select 1 from survey.certificate_line cl
         where cl.job_id = p_job_id
           and cl.id <> v_exclude_id
           and cl.ref_certificate_id = p_ref_certificate_id
           and cl.line_status = 'active'
           and cl.posted_report_id is null
           and cl.action_code = 'EN'
           and cl.endorsement_kind = 'annual'
           and cl.anniversary_index = 2
      ) into v_y2_is_annual;
      if v_y2_is_annual then
        return 'endorsement_y3_requires_intermediate_or_periodical';
      end if;
    elsif v_kind = 'annual' and p_anniversary_index = 2 then
      select exists (
        select 1 from fleet.certificate_endorsement ce
         where ce.certificate_id = p_ref_certificate_id
           and ce.endorsement_kind = 'annual'
           and ce.anniversary_index = 3
        union all
        select 1 from survey.certificate_line cl
         where cl.job_id = p_job_id
           and cl.id <> v_exclude_id
           and cl.ref_certificate_id = p_ref_certificate_id
           and cl.line_status = 'active'
           and cl.posted_report_id is null
           and cl.action_code = 'EN'
           and cl.endorsement_kind = 'annual'
           and cl.anniversary_index = 3
      ) into v_y3_is_annual;
      if v_y3_is_annual then
        return 'endorsement_y2_requires_intermediate_or_periodical';
      end if;
    end if;
  end if;

  return null;
end;
$$;

create function private.flag_ratified_convention(
  p_flag_code text,
  p_convention_code text,
  p_at timestamptz default now()
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_has_rows boolean;
  v_ratified boolean;
begin
  if p_flag_code is null or btrim(p_flag_code) = '' or p_convention_code is null or btrim(p_convention_code) = '' then
    return true;
  end if;

  select exists (
    select 1
      from core.flag_convention_applicability fca
     where fca.flag_code = p_flag_code
       and fca.convention_code = p_convention_code
       and fca.status = 'active'
  ) into v_has_rows;

  if not v_has_rows then
    return true;
  end if;

  select coalesce(bool_or(fca.party_status in ('party', 'territorial_extension')), false)
    into v_ratified
    from core.flag_convention_applicability fca
   where fca.flag_code = p_flag_code
     and fca.convention_code = p_convention_code
     and fca.status = 'active'
     and fca.effective_period @> coalesce(p_at, now());

  return coalesce(v_ratified, false);
end;
$$;

-- Single source of truth for mandatory TOCA / Change-of-Flag certificate coverage on a job.
-- Used by both report_build_snapshot (UI coverage strip) and report_completeness_issues (Onboard Statement gate).
create function private.job_admission_mandatory_certificates(p_job_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_adm survey.class_admission_assessment;
  v_result jsonb := '[]'::jsonb;
  v_rec record;
  v_cl survey.certificate_line;
  v_cov text;
  v_tm_eligible boolean;
  v_cl_name text;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found or v_job.ship_id is null then
    return '[]'::jsonb;
  end if;

  select a.*
    into v_adm
    from survey.class_admission_assessment a
   where (
       (v_job.survey_request_id is not null and a.survey_request_id = v_job.survey_request_id)
       or a.final_entry_job_id = v_job.id
       or exists (
         select 1
           from survey.class_admission_requirement r_sl
           join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
          where r_sl.assessment_id = a.id
            and sl.job_id = v_job.id
       )
     )
     and a.status in ('scope_approved', 'interim_issued')
   order by a.assessment_revision desc
   limit 1;

  if not found then
    return '[]'::jsonb;
  end if;

  -- 1. Certificate of Classification (CL) is mandatory for TOCA / admission routes (not flag_change_only)
  if v_adm.entry_route <> 'flag_change_only'
     and (
       v_adm.status = 'scope_approved'
       or not exists (
         select 1
           from fleet.certificate fc
          where fc.ship_id = v_job.ship_id
            and fc.cert_code = 'CL'
            and fc.is_active is true
            and fc.status = 'V'
       )
     ) then
    select ct.description into v_cl_name from core.certificate_type ct where ct.code = 'CL';
    select cl.*
      into v_cl
      from survey.certificate_line cl
     where cl.job_id = v_job.id
       and cl.line_status = 'active'
       and cl.cert_code = 'CL'
       and cl.action_code in ('I', 'RI')
     order by cl.created_at desc, cl.id desc
     limit 1;

    v_cov := case when v_cl.id is not null then 'issued' else 'missing' end;

    v_result := v_result || jsonb_build_array(jsonb_build_object(
      'certCode', 'CL',
      'certName', coalesce(v_cl_name, 'Certificate of Classification'),
      'requirementId', null,
      'requirementKind', 'class_survey',
      'isFlagAdminOnly', false,
      'isWaived', false,
      'tmCarryoverEligible', false,
      'coverageStatus', v_cov,
      'certificateLineId', v_cl.id,
      'actionCode', v_cl.action_code,
      'validityType', v_cl.validity_type,
      'issuingSocietyCode', v_cl.issuing_society_code,
      'expiryDate', v_cl.expiry_date,
      'previousSociety', v_adm.previous_society,
      'previousFlagCode', v_adm.previous_flag_code,
      'proposedFlagCode', v_adm.proposed_flag_code
    ));
  end if;

  -- 2. Statutory certificates required at onboard/statutory_certificate stage by PR12 / PR28
  for v_rec in
    select distinct on (r.cert_code)
           r.id as requirement_id,
           r.cert_code,
           coalesce(ct.description, r.cert_code) as cert_name,
           r.kind as requirement_kind,
           (r.kind = 'flag_notification' or r.responsible_society = 'flag') as is_flag_admin_only,
           (r.status = 'waived') as is_waived
      from survey.class_admission_requirement r
      left join core.certificate_type ct on ct.code = r.cert_code
     where r.assessment_id = v_adm.id
       and r.mandatory is true
       and r.cert_code is not null
       and r.cert_code <> 'CL'
       and r.blocks_stage = 'statutory_certificate'
       and r.status <> 'satisfied'
     order by r.cert_code, r.id
  loop
    v_cl := null;
    select cl.*
      into v_cl
      from survey.certificate_line cl
     where cl.job_id = v_job.id
       and cl.line_status = 'active'
       and cl.cert_code = v_rec.cert_code
       and (
         (cl.action_code in ('I', 'RI') and not (cl.cert_code = 'TM' and cl.validity_type = 'C'))
         or cl.action_code = 'REG'
       )
     order by
       case when cl.action_code in ('I', 'RI') then 0 else 1 end,
       cl.created_at desc,
       cl.id desc
     limit 1;

    v_tm_eligible := (
      v_rec.cert_code = 'TM'
      and v_adm.statutory_route = 'pr28'
      and not coalesce(v_adm.altered_since_withdrawal, false)
      and private.flag_ratified_convention(v_adm.previous_flag_code, 'TONNAGE_69', now())
      and private.flag_ratified_convention(v_adm.proposed_flag_code, 'TONNAGE_69', now())
    );

    if v_cl.id is not null then
      if v_cl.action_code = 'REG' then
        v_cov := 'registered';
      elsif v_cl.document_outcome_code = 'SURVEY_RECOMMENDATION' or v_rec.is_flag_admin_only then
        v_cov := 'flag_recommendation';
      else
        v_cov := 'issued';
      end if;
    elsif v_rec.is_waived then
      v_cov := 'waived';
    else
      v_cov := 'missing';
    end if;

    v_result := v_result || jsonb_build_array(jsonb_build_object(
      'certCode', v_rec.cert_code,
      'certName', v_rec.cert_name,
      'requirementId', v_rec.requirement_id,
      'requirementKind', v_rec.requirement_kind,
      'isFlagAdminOnly', v_rec.is_flag_admin_only,
      'isWaived', v_rec.is_waived,
      'tmCarryoverEligible', v_tm_eligible,
      'coverageStatus', v_cov,
      'certificateLineId', v_cl.id,
      'actionCode', v_cl.action_code,
      'validityType', v_cl.validity_type,
      'issuingSocietyCode', v_cl.issuing_society_code,
      'expiryDate', v_cl.expiry_date,
      'previousSociety', v_adm.previous_society,
      'previousFlagCode', v_adm.previous_flag_code,
      'proposedFlagCode', v_adm.proposed_flag_code
    ));
  end loop;

  return v_result;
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
        'dueDate', sl.due_date,
        'postponementDate', sl.postponement_date,
        'windowFrom', sl.window_from,
        'windowTo', sl.window_to,
        'completedDate', sl.completed_date,
        'advanceMode', sl.advance_mode,
        'creditPeriodical', sl.credit_periodical,
        'isAdvanceSurvey', sl.is_advance_survey,
        'amendedAnniversaryDate', sl.amended_anniversary_date,
        'advanceReason', sl.advance_reason,
        'dispensationI14g', sl.dispensation_i_14_g,
        'initialized', sl.initialized,
        'postedReportId', sl.posted_report_id,
        'onboardLockedAt', sl.onboard_locked_at,
        'rowVersion', sl.row_version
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
        'carriedFromJobNumber', coalesce(csr.request_no, left(cj.id::text, 8)),
        'carriedFromLocation', cj.location,
        'carriedFromOfficeName', cou.name,
        'sourceTemplateCode', ce.source_template_code,
        'scopeOrigin', ce.scope_origin,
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
      left join survey.survey_request csr on csr.id = cj.survey_request_id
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
        'riskMitigation', fl.risk_mitigation,
        'regulatoryReference', fl.regulatory_reference,
        'shipBreakdownNodeId', fl.ship_breakdown_node_id,
        'breakdownNodeCode', bn.code,
        'breakdownNodeName', bn.name,
        'flagConcurrenceDocId', fl.flag_concurrence_doc_id,
        'flagConcurrenceDocTitle', fdoc.title,
        'issuedOnboardAt', fl.issued_onboard_at,
        'onboardLockedAt', fl.onboard_locked_at,
        'postedReportId', fl.posted_report_id,
        'rowVersion', fl.row_version
      ) order by fl.created_at, fl.id)
      from survey.finding_line fl
      left join fleet.ship_breakdown_node bn on bn.id = fl.ship_breakdown_node_id
      left join core.document fdoc on fdoc.id = fl.flag_concurrence_doc_id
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
        'riskMitigation', fl.risk_mitigation,
        'regulatoryReference', fl.regulatory_reference,
        'shipBreakdownNodeId', fl.ship_breakdown_node_id,
        'breakdownNodeCode', bn.code,
        'breakdownNodeName', bn.name,
        'flagConcurrenceDocId', fl.flag_concurrence_doc_id,
        'flagConcurrenceDocTitle', fdoc.title,
        'issuedOnboardAt', fl.issued_onboard_at,
        'onboardLockedAt', fl.onboard_locked_at,
        'postedReportId', fl.posted_report_id,
        'rowVersion', fl.row_version
      ) order by fl.created_at, fl.id)
      from survey.finding_line fl
      left join fleet.ship_breakdown_node bn on bn.id = fl.ship_breakdown_node_id
      left join core.document fdoc on fdoc.id = fl.flag_concurrence_doc_id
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
        'internalCategory', cl.internal_category,
        'description', cl.description,
        'issueDate', cl.issue_date,
        'expiryDate', cl.expiry_date,
        'extendedDate', cl.extended_date,
        'endorsementKind', cl.endorsement_kind,
        'anniversaryIndex', cl.anniversary_index,
        'surveyAuditId', cl.survey_audit_id,
        'issuedOnboardAt', cl.issued_onboard_at,
        'onboardLockedAt', cl.onboard_locked_at,
        'postedReportId', cl.posted_report_id,
        'lineStatus', cl.line_status,
        'supersedesLineId', cl.supersedes_line_id,
        'supersededReason', cl.superseded_reason,
        'issuingSocietyCode', cl.issuing_society_code,
        'flagCodeAtIssuance', cl.flag_code_at_issuance,
        'certificateTemplateCode', cl.certificate_template_code,
        'documentOutcomeCode', cl.document_outcome_code,
        'formData', cl.form_data,
        'utn', cl.utn,
        'placeOfIssue', cl.place_of_issue,
        'pdfSha256', cl.pdf_sha256,
        'signedAt', cl.signed_at,
        'signerSubject', cl.signer_subject,
        'signatureLevel', cl.signature_level,
        'rowVersion', cl.row_version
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
    ), '[]'::jsonb),
    'continuousSurveyItems', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', jcsi.id,
        'shipBreakdownSurveyItemId', jcsi.ship_breakdown_survey_item_id,
        'shipBreakdownNodeId', sbsi.ship_breakdown_node_id,
        'nodeCode', sbn.code,
        'nodeName', sbn.name,
        'surveyCatalogId', sbsi.survey_catalog_id,
        'surveyCatalogCode', sac.code,
        'surveyCatalogName', sac.name,
        'scheme', sbsi.scheme,
        'intervalMonths', sbsi.interval_months,
        'ceEligible', (sbsi.ce_eligible or (sbsi.scheme = 'CMS' and coalesce(et.cms_eligible, false))),
        'lastCreditedDate', sbsi.last_credited_date,
        'nextDueDate', sbsi.next_due_date,
        'effectiveDueDate', coalesce(sbsi.postponed_to, sbsi.next_due_date),
        'postponementCount', sbsi.postponement_count,
        'action', jcsi.action,
        'creditMethod', jcsi.credit_method,
        'examinationDate', jcsi.examination_date,
        'ceOverhaulDate', jcsi.ce_overhaul_date,
        'postponeTo', jcsi.postpone_to,
        'postponementReason', jcsi.postponement_reason,
        'linkedFindingLineId', jcsi.linked_finding_line_id,
        'linkedFindingSubject', fl.subject,
        'evidenceDocumentId', jcsi.evidence_document_id,
        'evidenceDocumentTitle', doc.title,
        'remarks', jcsi.remarks,
        'postedReportId', jcsi.posted_report_id,
        'updatedByName', upd.display_name,
        'rowVersion', jcsi.row_version
      ) order by sbn.code, sac.code, jcsi.id)
      from survey.job_continuous_survey_item jcsi
      join fleet.ship_breakdown_survey_item sbsi on sbsi.id = jcsi.ship_breakdown_survey_item_id
      join fleet.ship_breakdown_node sbn on sbn.id = sbsi.ship_breakdown_node_id
      join core.survey_audit_catalog sac on sac.id = sbsi.survey_catalog_id
      left join core.equipment_type et on et.code = sbn.equipment_type
      left join survey.finding_line fl on fl.id = jcsi.linked_finding_line_id
      left join core.document doc on doc.id = jcsi.evidence_document_id
      left join iam.app_user upd on upd.id = jcsi.updated_by
      where jcsi.job_id = p_job_id
    ), '[]'::jsonb),
    'retroactiveRequirements', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', srr.id,
        'requirementCode', rr.code,
        'subject', rr.title,
        'sourceAuthority', rr.source_authority,
        'regulatoryReference', rr.regulatory_reference,
        'applicabilityStatus', srr.applicability_status,
        'computedDueDate', srr.computed_due_date,
        'closedAt', srr.closed_at,
        'closedJobId', srr.closed_job_id
      ) order by srr.computed_due_date nulls last, rr.code)
      from fleet.ship_retroactive_requirement srr
      join core.retroactive_requirement rr on rr.id = srr.retroactive_requirement_id
      where v_job.ship_id is not null
        and srr.ship_id = v_job.ship_id
        and srr.applicability_status in ('applicable', 'exempted')
    ), '[]'::jsonb),
    'mandatoryAdmissionCertificates', private.job_admission_mandatory_certificates(p_job_id)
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


-- Single source of truth for certificate issuance & onboard-approval validation:
--   (a) Linked survey completion (only for issue/reissue actions 'I'/'RI' with survey_audit_id).
--   (b) Certificate issue date and job completion date <= reference date (UTC date of onboard approval).
--   (c) Expiry caps: Interim/Short Term <= 5 months, Conditional <= 3 months,
--       Full Term (non-renewal) <= cycle/window due date (renewal FT uses check 7i / renewal_new_expiry).
create function private.certificate_line_issuance_issues(
  p_certificate_line_id uuid,
  p_reference_date date default null
)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v_cl survey.certificate_line;
  v_job survey.job;
  v_report survey.job_report;
  v_sa fleet.survey_audit;
  v_ref_cert fleet.certificate;
  v_cycle fleet.survey_cycle;
  v_today date;
  v_issue_date date;
  v_anchor date;
  v_window_due date;
  v_issues jsonb := '[]'::jsonb;
begin
  select * into v_cl from survey.certificate_line where id = p_certificate_line_id;
  if not found or v_cl.line_status <> 'active' then
    return v_issues;
  end if;

  select * into v_job from survey.job where id = v_cl.job_id;
  select * into v_report
    from survey.job_report
   where job_id = v_cl.job_id
   order by revision_no desc, created_at desc
   limit 1;

  v_today := coalesce(p_reference_date, (coalesce(v_report.onboard_approved_at, now()) at time zone 'UTC')::date);
  v_issue_date := coalesce(v_cl.issue_date, (v_cl.issued_onboard_at at time zone 'UTC')::date);
  v_anchor := coalesce(v_issue_date, v_job.completed_date, v_today);

  if v_cl.survey_audit_id is not null then
    select * into v_sa from fleet.survey_audit where id = v_cl.survey_audit_id;
  end if;
  if v_cl.ref_certificate_id is not null then
    select * into v_ref_cert from fleet.certificate where id = v_cl.ref_certificate_id;
  end if;

  -- (a) Only when issuing/reissuing a certificate (I/RI), verify the related survey is completed:
  --   1. If a matching survey is staged in the current job (explicit survey_audit_id or matching cert_code),
  --      it MUST be staged as execution_status = 'completed' in the current job (prior cycle state never overrides).
  --   2. If no matching survey is staged in the current job, require a matching ship survey_audit completed in a
  --      prior job (last_completed_job_id is not null or completed_for_cycle is true) whenever the cert_code has a
  --      survey requirement in the catalog or ship schedule.
  if v_cl.action_code in ('I', 'RI') then
    if v_cl.survey_audit_id is not null then
      if exists (
        select 1
          from survey.survey_line sl
         where sl.job_id = v_cl.job_id
           and sl.survey_audit_id = v_cl.survey_audit_id
      ) then
        if not exists (
          select 1
            from survey.survey_line sl
           where sl.job_id = v_cl.job_id
             and sl.survey_audit_id = v_cl.survey_audit_id
             and sl.execution_status = 'completed'
        ) then
          v_issues := v_issues || jsonb_build_array(jsonb_build_object(
            'code', 'linked_survey_not_completed',
            'certificateLineId', v_cl.id,
            'field', 'survey_audit_id',
            'message', format('Certificate %s cannot be issued until the linked survey is completed.', v_cl.cert_code)
          ));
        end if;
      elsif not (v_sa.last_completed_job_id is not null or coalesce(v_sa.completed_for_cycle, false) is true) then
        v_issues := v_issues || jsonb_build_array(jsonb_build_object(
          'code', 'linked_survey_not_completed',
          'certificateLineId', v_cl.id,
          'field', 'survey_audit_id',
          'message', format('Certificate %s cannot be issued until the linked survey is completed.', v_cl.cert_code)
        ));
      end if;
    else
      if exists (
        select 1
          from survey.survey_line sl
          left join fleet.survey_audit sa_m on sa_m.id = sl.survey_audit_id
          left join core.survey_audit_catalog cat_m on cat_m.id = coalesce(sl.survey_catalog_id, sa_m.survey_catalog_id)
         where sl.job_id = v_cl.job_id
           and coalesce(sa_m.certificate_type_code, cat_m.certificate_type_code) = v_cl.cert_code
      ) then
        if not exists (
          select 1
            from survey.survey_line sl
            left join fleet.survey_audit sa_m on sa_m.id = sl.survey_audit_id
            left join core.survey_audit_catalog cat_m on cat_m.id = coalesce(sl.survey_catalog_id, sa_m.survey_catalog_id)
           where sl.job_id = v_cl.job_id
             and coalesce(sa_m.certificate_type_code, cat_m.certificate_type_code) = v_cl.cert_code
             and sl.execution_status = 'completed'
        ) then
          v_issues := v_issues || jsonb_build_array(jsonb_build_object(
            'code', 'linked_survey_not_completed',
            'certificateLineId', v_cl.id,
            'field', 'survey_audit_id',
            'message', format('Certificate %s cannot be issued until the related %s survey in this job is completed.', v_cl.cert_code, v_cl.cert_code)
          ));
        end if;
      elsif v_job.ship_id is not null and (
        exists (
          select 1
            from core.survey_audit_catalog cat_req
           where cat_req.certificate_type_code = v_cl.cert_code
        )
        or exists (
          select 1
            from fleet.survey_audit sa_req
            left join core.survey_audit_catalog cat_req on cat_req.id = sa_req.survey_catalog_id
           where sa_req.ship_id = v_job.ship_id
             and coalesce(sa_req.certificate_type_code, cat_req.certificate_type_code) = v_cl.cert_code
        )
      ) then
        if not exists (
          select 1
            from fleet.survey_audit sa_done
            left join core.survey_audit_catalog cat_done on cat_done.id = sa_done.survey_catalog_id
           where sa_done.ship_id = v_job.ship_id
             and coalesce(sa_done.certificate_type_code, cat_done.certificate_type_code) = v_cl.cert_code
             and (sa_done.last_completed_job_id is not null or coalesce(sa_done.completed_for_cycle, false) is true)
        ) then
          v_issues := v_issues || jsonb_build_array(jsonb_build_object(
            'code', 'linked_survey_not_completed',
            'certificateLineId', v_cl.id,
            'field', 'survey_audit_id',
            'message', format('Certificate %s cannot be issued until a related %s survey has been completed.', v_cl.cert_code, v_cl.cert_code)
          ));
        end if;
      end if;
    end if;
  end if;

  -- (a2) ITC 1969: Conditional (C) validity is not permitted for International Tonnage Certificate (TM).
  if v_cl.action_code in ('I', 'RI') and v_cl.cert_code = 'TM' and v_cl.validity_type = 'C' then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'tm_conditional_not_permitted',
      'certificateLineId', v_cl.id,
      'field', 'validity_type',
      'message', 'International Tonnage Certificate (TM) cannot be issued as Conditional (C) under ITC 1969. Issue Interim/Short-Term (I/S) if authorized, Full-Term (F), or Register the previous-flag TM (REG) for up to 3 months under ITC 1969 Art. 10(3).'
    ));
  end if;

  -- (a3) External certificate registration (REG): require external issuer; enforce ITC 1969 Art. 10(3) for TM carryover.
  if v_cl.action_code = 'REG' then
    if v_cl.issuing_society_code is null or btrim(v_cl.issuing_society_code) = '' or v_cl.issuing_society_code = private.own_society_code() then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'registered_certificate_requires_external_issuer',
        'certificateLineId', v_cl.id,
        'field', 'issuing_society_code',
        'message', format('Registered certificate %s (REG) must specify the external issuing society or Flag Administration (not %s).', v_cl.cert_code, private.own_society_code())
      ));
    end if;

    if v_cl.cert_code = 'TM' then
      declare
        v_adm_tm survey.class_admission_assessment;
      begin
        select a.*
          into v_adm_tm
          from survey.class_admission_assessment a
         where (
             (v_job.survey_request_id is not null and a.survey_request_id = v_job.survey_request_id)
             or a.final_entry_job_id = v_job.id
             or exists (
               select 1
                 from survey.class_admission_requirement r_sl
                 join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
                where r_sl.assessment_id = a.id
                  and sl.job_id = v_job.id
             )
           )
           and a.statutory_route = 'pr28'
           and a.status in ('scope_approved', 'interim_issued')
         order by a.assessment_revision desc
         limit 1;

        if found then
          if coalesce(v_adm_tm.altered_since_withdrawal, false) is true then
            v_issues := v_issues || jsonb_build_array(jsonb_build_object(
              'code', 'tm_carryover_not_eligible_altered',
              'certificateLineId', v_cl.id,
              'field', 'action_code',
              'message', 'Cannot register previous-flag TM under ITC 1969 Art. 10(3) because vessel has alterations affecting tonnage; issue a new TM instead.'
            ));
          end if;
          if not private.flag_ratified_convention(v_adm_tm.previous_flag_code, 'TONNAGE_69', now())
             or not private.flag_ratified_convention(v_adm_tm.proposed_flag_code, 'TONNAGE_69', now()) then
            v_issues := v_issues || jsonb_build_array(jsonb_build_object(
              'code', 'tm_carryover_flag_not_party',
              'certificateLineId', v_cl.id,
              'field', 'action_code',
              'message', format('Cannot register previous-flag TM under ITC 1969 Art. 10(3): both losing flag (%s) and gaining flag (%s) must be ITC 1969 Contracting Governments.', coalesce(v_adm_tm.previous_flag_code, '?'), coalesce(v_adm_tm.proposed_flag_code, '?'))
            ));
          end if;
        end if;

        if v_cl.expiry_date is null or v_cl.expiry_date > (v_anchor + interval '3 months')::date then
          v_issues := v_issues || jsonb_build_array(jsonb_build_object(
            'code', 'tm_carryover_exceeds_3_months',
            'certificateLineId', v_cl.id,
            'field', 'expiry_date',
            'message', format(
              'Registered previous-flag TM (ITC 1969 Art. 10(3)) must specify an expiry date not exceeding 3 months from %s (max %s).',
              v_anchor, (v_anchor + interval '3 months')::date
            )
          ));
        end if;
      end;
    end if;
  end if;

  -- (b) Issue date and job completion date must not be later than reference today (UTC).
  if v_issue_date is not null and v_issue_date > v_today then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'certificate_issue_date_in_future',
      'certificateLineId', v_cl.id,
      'field', 'issue_date',
      'message', format('Certificate %s issue date (%s) cannot be later than %s.', v_cl.cert_code, v_issue_date, v_today)
    ));
  end if;
  if v_job.completed_date is not null and v_job.completed_date > v_today then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'job_completed_date_in_future',
      'certificateLineId', v_cl.id,
      'field', 'completed_date',
      'message', format('Job completion date (%s) cannot be later than %s.', v_job.completed_date, v_today)
    ));
  end if;

  -- (c) Expiry date caps by validity type (skip withdrawals and blank expiry dates).
  if v_cl.action_code <> 'W' and v_cl.expiry_date is not null then
    if v_cl.validity_type in ('I', 'S') and v_cl.expiry_date > (v_anchor + interval '5 months')::date then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'certificate_expiry_exceeds_5_months',
        'certificateLineId', v_cl.id,
        'field', 'expiry_date',
        'message', format(
          'Interim/Short-Term certificate %s expiry (%s) cannot exceed 5 months from %s (max %s).',
          v_cl.cert_code, v_cl.expiry_date, v_anchor, (v_anchor + interval '5 months')::date
        )
      ));
    elsif v_cl.validity_type = 'C' and v_cl.expiry_date > (v_anchor + interval '3 months')::date then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'certificate_expiry_exceeds_3_months',
        'certificateLineId', v_cl.id,
        'field', 'expiry_date',
        'message', format(
          'Conditional certificate %s expiry (%s) cannot exceed 3 months from %s (max %s).',
          v_cl.cert_code, v_cl.expiry_date, v_anchor, (v_anchor + interval '3 months')::date
        )
      ));
    elsif v_cl.validity_type = 'F'
          and coalesce(v_sa.obligation_kind, '') not in ('renewal', 'audit_renewal') then
      v_window_due := null;
      if v_sa.id is not null then
        if v_sa.survey_cycle_id is not null then
          select * into v_cycle from fleet.survey_cycle where id = v_sa.survey_cycle_id;
        end if;
        v_window_due := coalesce(v_cycle.cycle_expiry_date, v_sa.window_to, v_sa.due_date);
      elsif v_ref_cert.id is not null then
        select * into v_cycle
          from fleet.survey_cycle sc
         where sc.certificate_id = v_ref_cert.id
           and sc.status = 'active'
         limit 1;
        v_window_due := v_cycle.cycle_expiry_date;
      end if;

      if v_window_due is not null and v_cl.expiry_date > v_window_due then
        v_issues := v_issues || jsonb_build_array(jsonb_build_object(
          'code', 'certificate_expiry_after_window_due',
          'certificateLineId', v_cl.id,
          'field', 'expiry_date',
          'message', format(
            'Full-Term certificate %s expiry (%s) cannot be after the window due date (%s).',
            v_cl.cert_code, v_cl.expiry_date, v_window_due
          )
        ));
      end if;
    end if;
  end if;

  return v_issues;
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

  -- 2b. Survey lines must reach a final attendance outcome before Onboard Statement / submission
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status in ('scheduled', 'executing');
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'survey_line_status_not_final',
      'count', v_cnt,
      'message', format('%s survey line(s) are still Scheduled or Executing; set each to Completed, Part-Held, or Postponed (or remove from scope).', v_cnt)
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
    left join fleet.survey_audit sa on sa.id = sl.survey_audit_id
   where sl.job_id = v_job.id
     and sl.execution_status = 'postponed'
     and (sa.id is null or sa.extension_until is null or sa.extension_basis is null);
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

  -- 8b. TOCA / Change-of-Flag mandatory certificates must all be issued, recommended to Flag, or registered (e.g. TM Art. 10(3)) before Onboard Statement
  declare
    v_missing_certs text[];
  begin
    select array_agg(elem->>'certCode' order by elem->>'certCode')
      into v_missing_certs
      from jsonb_array_elements(private.job_admission_mandatory_certificates(v_job.id)) elem
     where elem->>'coverageStatus' = 'missing';

    if coalesce(array_length(v_missing_certs, 1), 0) > 0 then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'mandatory_admission_certificates_unaddressed',
        'count', array_length(v_missing_certs, 1),
        'missingCertCodes', to_jsonb(v_missing_certs),
        'message', format(
          '%s mandatory TOCA / Change-of-Flag certificate(s) must be issued, recommended to Flag, or registered before Onboard Statement approval: %s.',
          array_length(v_missing_certs, 1),
          array_to_string(v_missing_certs, ', ')
        )
      ));
    end if;
  end;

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
       and cl.validity_type = 'F'
       and cl.action_code in ('I', 'RI', 'EN')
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

  -- 7p. Certificate issuance validation (linked survey completed for I/RI, issue/job dates <= approval UTC date, expiry caps)
  declare
    v_cert_ref_date date := (coalesce(v_report.onboard_approved_at, now()) at time zone 'UTC')::date;
    v_cert_line_id uuid;
    v_cert_line_issues jsonb;
    v_cert_issue jsonb;
  begin
    for v_cert_line_id in
      select cl.id
        from survey.certificate_line cl
       where cl.job_id = v_job.id
         and cl.line_status = 'active'
         and cl.posted_report_id is null
       order by cl.created_at, cl.id
    loop
      v_cert_line_issues := private.certificate_line_issuance_issues(v_cert_line_id, v_cert_ref_date);
      for v_cert_issue in select value from jsonb_array_elements(v_cert_line_issues)
      loop
        v_issues := v_issues || jsonb_build_array(jsonb_build_object(
          'code', v_cert_issue->>'code',
          'count', 1,
          'message', v_cert_issue->>'message'
        ));
      end loop;
    end loop;
  end;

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
