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
create function private.assert_checklist_editable(p_job_id uuid)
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
        'onboardLockedAt', sl.onboard_locked_at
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
        'postedReportId', fl.posted_report_id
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
        'postedReportId', fl.posted_report_id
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
        'certificateTemplateCode', cl.certificate_template_code,
        'formData', cl.form_data,
        'utn', cl.utn,
        'placeOfIssue', cl.place_of_issue,
        'pdfSha256', cl.pdf_sha256,
        'signedAt', cl.signed_at,
        'signerSubject', cl.signer_subject,
        'signatureLevel', cl.signature_level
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

  update fleet.ship_retroactive_requirement
     set closed_job_id = p_closing_job_id,
         closed_at = now(),
         updated_by = private.uid(),
         updated_at = now(),
         row_version = row_version + 1
   where finding_comment_id = p_finding_id
     and closed_at is null;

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
  v_flag_eval jsonb;
  v_eval_id uuid;
  v_ext_admin_id uuid;
  v_is_statutory boolean;
begin
  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  select * into v_job from survey.job where id = v_report.job_id for update;
  v_unit_id := coalesce(v_job.handling_unit_id, v_job.office_unit_id);

  select coalesce(v_job.completed_date, max(a.attended_to)::date, v_report.last_attendance_date, current_date)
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
        -- C-5 & D-3: single source of truth for renewal expiry and legal basis citation
        v_completed_advance := v_line_done_date < (v_cycle.cycle_expiry_date - interval '3 months')::date;
        select rne.new_expiry, rne.legal_basis
          into v_new_expiry, v_legal_basis
          from private.renewal_new_expiry(
            v_line_done_date,
            v_cycle.cycle_expiry_date,
            coalesce(v_sl.dispensation_i_14_g, false),
            v_obligation_kind,
            v_sa.certificate_type_code
          ) rne;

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

          if (v_advance_mode = 'amend_expiry' or v_flag_amend_expiry is true) and v_new_expiry is not null then
            update fleet.certificate
               set expiry_date = v_new_expiry,
                   updated_by = private.uid()
             where is_active is true
               and validity_type = 'F'
               and (
                 (v_sa.certificate_id is not null and id = v_sa.certificate_id)
                 or (v_sa.certificate_id is null and ship_id = v_job.ship_id and cert_code = v_sa.certificate_type_code)
               )
               and (expiry_date is null or expiry_date > v_new_expiry);
          end if;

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

    if v_sl.execution_status in ('completed', 'partial', 'postponed') then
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
        due_date, status, postponed_due_date, mms_reference, subject, body, risk_mitigation,
        regulatory_reference, severity, raised_by, flag_concurrence_doc_id,
        ship_breakdown_node_id, created_by, updated_by
      ) values (
        v_job.ship_id, v_job.org_id, coalesce(v_fl.finding_type, 'M'), v_fl.is_private,
        v_done_date, v_place,
        v_fl.due_date, coalesce(v_fl.status, 'A'), v_fl.postponed_due_date,
        v_fl.mms_reference, coalesce(v_fl.subject, 'Survey Finding'), coalesce(v_fl.body, ''), v_fl.risk_mitigation,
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
      update fleet.ship_retroactive_requirement
         set closed_report_id = p_job_report_id
       where finding_comment_id = v_fl.finding_comment_id;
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
             risk_mitigation = coalesce(v_fl.risk_mitigation, risk_mitigation),
             severity = coalesce(v_fl.severity, severity),
             regulatory_reference = coalesce(v_fl.regulatory_reference, regulatory_reference),
             ship_breakdown_node_id = coalesce(v_fl.ship_breakdown_node_id, ship_breakdown_node_id),
             flag_concurrence_doc_id = coalesce(v_fl.flag_concurrence_doc_id, flag_concurrence_doc_id),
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

  -- 3. Certificate lines -> fleet.certificate (with ADR-0041 fail-closed statutory delegation guard)
  for v_cl in
    select cl.*
      from survey.certificate_line cl
     where cl.job_id = v_job.id
       and cl.line_status = 'active'
       and cl.posted_report_id is null
     order by cl.created_at, cl.id
  loop
    v_flag_eval := null;
    v_eval_id := null;
    v_is_statutory := (
      v_job.ship_id is not null
      and v_cl.cert_code <> 'CL'
      and coalesce(v_cl.internal_category, 'ST') <> 'CL'
      and v_cl.action_code <> 'W'
    );

    if v_is_statutory then
      v_flag_eval := private.resolve_certificate_issuance_policy(
        v_job.ship_id,
        v_cl.cert_code,
        private.map_certificate_line_operation(v_cl.action_code, v_cl.validity_type, v_cl.category),
        now(),
        v_cl.issued_by_user_id,
        jsonb_build_object(
          'job_id', v_job.id,
          'job_report_id', p_job_report_id,
          'certificate_line_id', v_cl.id,
          'action_code', v_cl.action_code,
          'validity_type', v_cl.validity_type,
          'category', v_cl.category
        ),
        true
      );

      if coalesce(v_flag_eval->>'decision', 'NOT_AUTHORIZED') <> 'AUTHORIZED' then
        raise exception 'flag_delegation_denied: % (% — %)',
          coalesce(v_flag_eval->>'decision', 'NOT_AUTHORIZED'),
          coalesce(v_flag_eval->>'reason_code', 'unknown'),
          coalesce(v_flag_eval->>'reason_detail', 'Statutory certificate issuance is not authorized')
          using errcode = '42501';
      end if;

      v_eval_id := private.record_flag_authorization_evaluation(v_flag_eval, v_job.id, v_cl.id);
    end if;

    if v_cl.action_code in ('I', 'RI') and v_cl.ref_certificate_id is null then
      if v_is_statutory and (
        v_flag_eval->>'document_outcome_code' = 'SURVEY_RECOMMENDATION'
        or v_flag_eval->>'auth_level' = 'admin_only'
      ) then
        insert into fleet.external_admin_certificate (
          ship_id, flag_code, cert_code, job_id, certificate_line_id,
          evaluation_id, status, created_by, updated_by
        ) values (
          v_job.ship_id,
          v_flag_eval->>'flag_code',
          v_cl.cert_code,
          v_job.id,
          v_cl.id,
          v_eval_id,
          'pending_submission',
          private.uid(),
          private.uid()
        ) returning id into v_ext_admin_id;

        update survey.certificate_line
           set document_outcome_code = v_flag_eval->>'document_outcome_code',
               delegation_evaluation_id = v_eval_id,
               flag_code_at_issuance = v_flag_eval->>'flag_code',
               posted_report_id = p_job_report_id,
               updated_by = private.uid()
         where id = v_cl.id;

        v_posted_certs := v_posted_certs + 1;
        perform private.emit_event(
          'fleet.external_admin_certificate.created', 'success', 'external_admin_certificate', v_ext_admin_id, v_unit_id,
          format('Survey recommendation queued for Flag Administration issuance by released report rev %s', v_report.revision_no),
          jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'certificate_line_id', v_cl.id, 'evaluation_id', v_eval_id)
        );
      else
        insert into fleet.certificate (
          certificate_no, version, ship_id, org_id, certificate_template_code,
          status, issuing_society_code, cert_code, validity_type, category,
          internal_category, description, issue_date, expiry_date, extended_date,
          mlc_declaration_date, mlc_declaration_place, doc_administration,
          cert_document_id, draft_document_id,
          document_outcome_code, delegation_evaluation_id, flag_code_at_issuance,
          utn, place_of_issue, form_data, data_snapshot,
          pdf_sha256, signed_at, signer_subject, signature_level,
          is_active, created_by, updated_by
        ) values (
          v_cl.certificate_no, v_cl.version, v_job.ship_id, v_job.org_id, v_cl.certificate_template_code,
          'V', 'MMS', v_cl.cert_code, v_cl.validity_type, v_cl.category,
          v_cl.internal_category, v_cl.description, coalesce(v_cl.issued_onboard_at::date, v_done_date),
          v_cl.expiry_date, v_cl.extended_date, v_cl.mlc_declaration_date,
          v_cl.mlc_declaration_place, v_cl.doc_administration,
          v_cl.cert_document_id, v_cl.draft_document_id,
          case when v_is_statutory then v_flag_eval->>'document_outcome_code' else null end,
          v_eval_id,
          case when v_is_statutory then v_flag_eval->>'flag_code' else null end,
          v_cl.utn, v_cl.place_of_issue, coalesce(v_cl.form_data, '{}'::jsonb), v_cl.data_snapshot,
          v_cl.pdf_sha256, v_cl.signed_at, v_cl.signer_subject, v_cl.signature_level,
          true, private.uid(), private.uid()
        ) returning id into v_new_cert_id;

        -- Layer 2 write-back: persist living ship certificate technical data for future renewals/reissues
        if v_job.ship_id is not null and v_cl.form_data is not null and v_cl.form_data <> '{}'::jsonb then
          insert into fleet.ship_certificate_data (
            ship_id, cert_code, form_data, last_certificate_id, last_template_code, created_by, updated_by
          ) values (
            v_job.ship_id, v_cl.cert_code, v_cl.form_data, v_new_cert_id, v_cl.certificate_template_code, private.uid(), private.uid()
          )
          on conflict (ship_id, cert_code) do update
             set form_data = fleet.ship_certificate_data.form_data || excluded.form_data,
                 last_certificate_id = excluded.last_certificate_id,
                 last_template_code = coalesce(excluded.last_template_code, fleet.ship_certificate_data.last_template_code),
                 updated_by = private.uid(),
                 updated_at = now(),
                 row_version = fleet.ship_certificate_data.row_version + 1;
        end if;

        update survey.certificate_line
           set ref_certificate_id = v_new_cert_id,
               document_outcome_code = case when v_is_statutory then v_flag_eval->>'document_outcome_code' else document_outcome_code end,
               delegation_evaluation_id = coalesce(v_eval_id, delegation_evaluation_id),
               flag_code_at_issuance = case when v_is_statutory then v_flag_eval->>'flag_code' else flag_code_at_issuance end,
               posted_report_id = p_job_report_id,
               updated_by = private.uid()
         where id = v_cl.id;

        v_posted_certs := v_posted_certs + 1;
        perform private.emit_event(
          'fleet.certificate.issued', 'success', 'certificate', v_new_cert_id, v_unit_id,
          format('Issued by released report rev %s', v_report.revision_no),
          jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'certificate_line_id', v_cl.id, 'evaluation_id', v_eval_id)
        );
      end if;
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

        insert into fleet.certificate_endorsement (
          certificate_id, endorsement_kind, anniversary_index, survey_audit_id,
          endorsed_date, place_endorsed, endorsed_by_user_id,
          job_id, job_report_id, certificate_line_id, remarks,
          created_by, updated_by
        ) values (
          v_cl.ref_certificate_id, 'extension', null, v_cl.survey_audit_id,
          coalesce(v_cl.issued_onboard_at::date, v_done_date), v_place,
          coalesce(v_cl.issued_by_user_id, private.uid()),
          v_job.id, p_job_report_id, v_cl.id,
          coalesce(v_cl.description, case when v_cl.extended_date is not null then format('Extended to %s', v_cl.extended_date) else null end),
          private.uid(), private.uid()
        ) on conflict (certificate_line_id) where (certificate_line_id is not null) do nothing;
      elsif v_cl.action_code in ('EN', 'S') then
        if v_cl.expiry_date is not null then
          update fleet.certificate
             set expiry_date = v_cl.expiry_date,
                 updated_by = private.uid()
           where id = v_cl.ref_certificate_id;
        end if;

        insert into fleet.certificate_endorsement (
          certificate_id, endorsement_kind, anniversary_index, survey_audit_id,
          endorsed_date, place_endorsed, endorsed_by_user_id,
          job_id, job_report_id, certificate_line_id, remarks,
          created_by, updated_by
        ) values (
          v_cl.ref_certificate_id,
          coalesce(v_cl.endorsement_kind, case when v_cl.action_code = 'S' then 'statement' else 'annual' end),
          case when coalesce(v_cl.endorsement_kind, '') in ('annual', 'intermediate', 'periodical') then v_cl.anniversary_index else null end,
          v_cl.survey_audit_id,
          coalesce(v_cl.issued_onboard_at::date, v_done_date), v_place,
          coalesce(v_cl.issued_by_user_id, private.uid()),
          v_job.id, p_job_report_id, v_cl.id, v_cl.description,
          private.uid(), private.uid()
        ) on conflict (certificate_line_id) where (certificate_line_id is not null) do nothing;
      else
        raise exception 'invalid_certificate_action: action % cannot mutate an existing certificate', v_cl.action_code
          using errcode = '22023';
      end if;

      update survey.certificate_line
         set document_outcome_code = case when v_is_statutory then v_flag_eval->>'document_outcome_code' else document_outcome_code end,
             delegation_evaluation_id = coalesce(v_eval_id, delegation_evaluation_id),
             flag_code_at_issuance = case when v_is_statutory then v_flag_eval->>'flag_code' else flag_code_at_issuance end,
             posted_report_id = p_job_report_id,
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
  v_credited_breakdown := private.credit_ship_breakdown_items_for_job(v_job.id, p_job_report_id);

  -- 4b. Auto-satisfy completed TOCA / Change-of-Flag survey requirements and auto-issue Interim CL when all interim gates are clear
  update survey.class_admission_requirement r
     set status = 'satisfied',
         resolved_by = private.uid(),
         resolved_at = now(),
         resolution_remarks = coalesce(r.resolution_remarks, format('Completed via released job report rev %s', v_report.revision_no)),
         updated_by = private.uid()
    from survey.survey_line sl
   where r.linked_survey_line_id = sl.id
     and sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and r.status in ('open', 'in_progress');

  declare
    v_adm survey.class_admission_assessment;
    v_ship_flag varchar(3);
    v_open_interim integer;
    v_eff_date date := coalesce(v_report.last_attendance_date, current_date);
    v_dec_id uuid;
  begin
    for v_adm in
      select a.*
        from survey.class_admission_assessment a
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
         and a.status = 'scope_approved'
         and a.entry_route <> 'flag_change_only'
       for update
    loop
      select count(*)::int into v_open_interim
        from survey.class_admission_requirement r
       where r.assessment_id = v_adm.id
         and r.blocks_stage = 'interim'
         and r.mandatory is true
         and r.status not in ('satisfied', 'waived');

      if v_open_interim = 0 then
        insert into survey.class_admission_decision (
          assessment_id, decision, effective_date, decision_basis, approved_by, created_by
        ) values (
          v_adm.id, 'issue_interim', v_eff_date,
          format('Auto-issued Interim Certificate of Classification on release of TOCA job report rev %s', v_report.revision_no),
          private.uid(), private.uid()
        ) returning id into v_dec_id;

        update survey.class_admission_assessment
           set status = 'interim_issued',
               interim_issued_at = now(),
               updated_by = private.uid()
         where id = v_adm.id;

        select flag_code into v_ship_flag from fleet.ship where id = v_adm.ship_id;

        if not exists (
          select 1 from fleet.certificate c
           where c.ship_id = v_adm.ship_id
             and c.cert_code = 'CL'
             and c.validity_type = 'I'
             and c.is_active is true
        ) then
          insert into fleet.certificate (
            ship_id, status, issuing_society_code, cert_code, validity_type,
            category, internal_category, description, issue_date, expiry_date,
            flag_code_at_issuance, is_active, created_by
          ) values (
            v_adm.ship_id, 'V', 'RINA', 'CL', 'I',
            'IC', 'CL',
            left('Interim Certificate of Classification (' || upper(v_adm.entry_route) || ')', 120),
            v_eff_date,
            (v_eff_date + interval '5 months')::date,
            coalesce(v_adm.proposed_flag_code, v_ship_flag),
            true, private.uid()
          );
        end if;

        perform private.emit_event(
          'survey.class_admission.decided', 'success', 'ship', v_adm.ship_id,
          v_unit_id, format('Auto-issued Interim CL via released job report rev %s', v_report.revision_no),
          jsonb_build_object('assessment_id', v_adm.id, 'decision_id', v_dec_id, 'decision', 'issue_interim', 'job_report_id', p_job_report_id)
        );
      end if;
    end loop;
  end;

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
revoke all on function private.assert_report_reporting_editable(uuid) from public;
revoke all on function private.assert_checklist_editable(uuid) from public;
revoke all on function private.assert_job_scope_editable(uuid) from public;
revoke all on function private.report_content_hash(uuid) from public;
revoke all on function private.report_build_snapshot(uuid, uuid) from public;
revoke all on function private.report_requires_countersign(uuid) from public;
revoke all on function private.report_completeness_issues(uuid) from public;
revoke all on function private.assert_report_complete(uuid) from public;
revoke all on function private.finding_comment_apply_close(uuid, uuid, text, uuid) from public;
revoke all on function private.post_released_report(uuid) from public;

-- R-16: Centralized Separation of Duties enforcement for all report release paths.
create function private.assert_release_sod(
  p_job_id uuid,
  p_lead_user_id uuid,
  p_reviewer_user_id uuid,
  p_prepared_by uuid,
  p_countersigned_by uuid
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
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
  if p_reviewer_user_id is null or v_uid <> p_reviewer_user_id then
    raise exception 'only_designated_reviewer_may_release' using errcode = '42501';
  end if;
end;
$$;
revoke all on function private.assert_release_sod(uuid, uuid, uuid, uuid, uuid) from public;

-- R-17: Centralized after-approval checklist completeness check shared by all release paths.
create function private.after_approval_checklist_issues(p_job_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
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
revoke all on function private.after_approval_checklist_issues(uuid) from public;


-- ============================================================================
-- ADR-0040: Checklist Template Immutability, Applicability Engine & Particular Validation
-- ============================================================================

create function private.assert_template_version_draft()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ver_ids uuid[] := '{}'::uuid[];
  v_ver_id uuid;
  v_status text;
begin
  if tg_table_name = 'checklist_section' then
    if tg_op in ('INSERT', 'UPDATE') and new.template_version_id is not null then
      v_ver_ids := array_append(v_ver_ids, new.template_version_id);
    end if;
    if tg_op in ('UPDATE', 'DELETE') and old.template_version_id is not null then
      v_ver_ids := array_append(v_ver_ids, old.template_version_id);
    end if;
  elsif tg_table_name in ('checklist_item', 'checklist_section_condition', 'checklist_section_include') then
    if tg_op in ('INSERT', 'UPDATE') and new.section_id is not null then
      select cs.template_version_id into v_ver_id
        from core.checklist_section cs
       where cs.id = new.section_id;
      if v_ver_id is not null then
        v_ver_ids := array_append(v_ver_ids, v_ver_id);
      end if;
    end if;
    if tg_op in ('UPDATE', 'DELETE') and old.section_id is not null then
      select cs.template_version_id into v_ver_id
        from core.checklist_section cs
       where cs.id = old.section_id;
      if v_ver_id is not null then
        v_ver_ids := array_append(v_ver_ids, v_ver_id);
      end if;
    end if;
  elsif tg_table_name in ('checklist_item_particular', 'checklist_item_condition') then
    if tg_op in ('INSERT', 'UPDATE') and new.checklist_item_id is not null then
      select cs.template_version_id into v_ver_id
        from core.checklist_item ci
        join core.checklist_section cs on cs.id = ci.section_id
       where ci.id = new.checklist_item_id;
      if v_ver_id is not null then
        v_ver_ids := array_append(v_ver_ids, v_ver_id);
      end if;
    end if;
    if tg_op in ('UPDATE', 'DELETE') and old.checklist_item_id is not null then
      select cs.template_version_id into v_ver_id
        from core.checklist_item ci
        join core.checklist_section cs on cs.id = ci.section_id
       where ci.id = old.checklist_item_id;
      if v_ver_id is not null then
        v_ver_ids := array_append(v_ver_ids, v_ver_id);
      end if;
    end if;
  end if;

  foreach v_ver_id in array v_ver_ids loop
    select status into v_status
      from core.checklist_template_version
     where id = v_ver_id;
    if v_status is not null and v_status <> 'draft' then
      raise exception 'checklist_template_version_immutable: cannot modify % on % version', tg_table_name, v_status
        using errcode = '42501';
    end if;
    if v_status = 'draft' and private.uid() is not null then
      update core.checklist_template_version
         set updated_by = private.uid(),
             updated_at = now()
       where id = v_ver_id;
    end if;
  end loop;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

create function private.evaluate_condition_clause(
  p_ship_id uuid,
  p_type_iacs text,
  p_type_mms text,
  p_gross_tonnage numeric,
  p_keel_laid_date date,
  p_eff_flag text,
  p_eff_len numeric,
  p_condition_type text,
  p_condition_operator text,
  p_condition_value text,
  p_deadweight numeric default null,
  p_length_oa numeric default null,
  p_contract_date date default null,
  p_build_date date default null,
  p_ship_age numeric default null
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_vals text[];
  v_cond_pass boolean := false;
begin
  v_vals := array(select upper(btrim(x)) from unnest(string_to_array(p_condition_value, ',')) as x where btrim(x) <> '');

  case p_condition_type
    when 'vessel_type_iacs' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := upper(coalesce(p_type_iacs, '')) = any (v_vals);
      else
        v_cond_pass := upper(coalesce(p_type_iacs, '')) <> all (v_vals);
      end if;
    when 'vessel_type_mms' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := upper(coalesce(p_type_mms, '')) = any (v_vals);
      else
        v_cond_pass := upper(coalesce(p_type_mms, '')) <> all (v_vals);
      end if;
    when 'flag_code' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := coalesce(p_eff_flag, '') = any (v_vals);
      else
        v_cond_pass := coalesce(p_eff_flag, '') <> all (v_vals);
      end if;
    when 'gt_gte' then
      v_cond_pass := p_gross_tonnage is null or p_gross_tonnage >= p_condition_value::numeric;
    when 'gt_lt' then
      v_cond_pass := p_gross_tonnage is null or p_gross_tonnage < p_condition_value::numeric;
    when 'dwt_gte' then
      v_cond_pass := p_deadweight is null or p_deadweight >= p_condition_value::numeric;
    when 'dwt_lt' then
      v_cond_pass := p_deadweight is null or p_deadweight < p_condition_value::numeric;
    when 'length_gte' then
      v_cond_pass := p_eff_len is null or p_eff_len >= p_condition_value::numeric;
    when 'length_lt' then
      v_cond_pass := p_eff_len is null or p_eff_len < p_condition_value::numeric;
    when 'length_oa_gte' then
      v_cond_pass := p_length_oa is null or p_length_oa >= p_condition_value::numeric;
    when 'length_oa_lt' then
      v_cond_pass := p_length_oa is null or p_length_oa < p_condition_value::numeric;
    when 'keel_laid_on_or_after' then
      v_cond_pass := p_keel_laid_date is null or p_keel_laid_date >= p_condition_value::date;
    when 'keel_laid_before' then
      v_cond_pass := p_keel_laid_date is null or p_keel_laid_date < p_condition_value::date;
    when 'contract_date_on_or_after' then
      v_cond_pass := p_contract_date is null or p_contract_date >= p_condition_value::date;
    when 'contract_date_before' then
      v_cond_pass := p_contract_date is null or p_contract_date < p_condition_value::date;
    when 'build_date_on_or_after' then
      v_cond_pass := p_build_date is null or p_build_date >= p_condition_value::date;
    when 'build_date_before' then
      v_cond_pass := p_build_date is null or p_build_date < p_condition_value::date;
    when 'ship_age_gte' then
      v_cond_pass := p_ship_age is null or p_ship_age >= p_condition_value::numeric;
    when 'ship_age_lt' then
      v_cond_pass := p_ship_age is null or p_ship_age < p_condition_value::numeric;
    when 'certificate_code' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := exists (
          select 1
            from fleet.certificate fc
           where fc.ship_id = p_ship_id
             and fc.is_active = true
             and fc.superseded_by_id is null
             and fc.status = 'V'
             and upper(fc.cert_code) = any (v_vals)
        );
      else
        v_cond_pass := not exists (
          select 1
            from fleet.certificate fc
           where fc.ship_id = p_ship_id
             and fc.is_active = true
             and fc.superseded_by_id is null
             and fc.status = 'V'
             and upper(fc.cert_code) = any (v_vals)
        );
      end if;
    when 'notation_code' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := exists (
          select 1
            from fleet.ship_class_notation scn
            join core.class_notation cn on cn.id = scn.notation_id
           where scn.ship_id = p_ship_id
             and scn.status = 'active'
             and upper(cn.notation_code) = any (v_vals)
        );
      else
        v_cond_pass := not exists (
          select 1
            from fleet.ship_class_notation scn
            join core.class_notation cn on cn.id = scn.notation_id
           where scn.ship_id = p_ship_id
             and scn.status = 'active'
             and upper(cn.notation_code) = any (v_vals)
        );
      end if;
    when 'space_type' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := exists (
          select 1
            from fleet.ship_breakdown_node sbn
           where sbn.ship_id = p_ship_id
             and sbn.status = 'active'
             and upper(coalesce(sbn.space_type, '')) = any (v_vals)
        );
      else
        v_cond_pass := not exists (
          select 1
            from fleet.ship_breakdown_node sbn
           where sbn.ship_id = p_ship_id
             and sbn.status = 'active'
             and upper(coalesce(sbn.space_type, '')) = any (v_vals)
        );
      end if;
    when 'equipment_type' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := exists (
          select 1
            from fleet.ship_breakdown_node sbn
           where sbn.ship_id = p_ship_id
             and sbn.status = 'active'
             and upper(coalesce(sbn.equipment_type, '')) = any (v_vals)
        );
      else
        v_cond_pass := not exists (
          select 1
            from fleet.ship_breakdown_node sbn
           where sbn.ship_id = p_ship_id
             and sbn.status = 'active'
             and upper(coalesce(sbn.equipment_type, '')) = any (v_vals)
        );
      end if;
    else
      v_cond_pass := true;
  end case;

  return v_cond_pass;
end;
$$;

create function private.evaluate_item_applicability(
  p_item_id integer,
  p_ship_id uuid,
  p_target_flag_code text default null,
  p_host_section_id integer default null
)
returns table (
  is_applicable boolean,
  reason text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_ship fleet.ship;
  v_item core.checklist_item;
  v_eval_section_id integer;
  v_has_sec_conditions boolean := false;
  v_sec_passed boolean := false;
  v_has_conditions boolean := false;
  v_grp integer;
  v_cond record;
  v_eval record;
  v_group_pass boolean;
  v_cond_pass boolean;
  v_fail_reasons text[] := array[]::text[];
  v_missing_warnings text[] := array[]::text[];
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

  -- 1. Evaluate section-level applicability conditions first (OR across groups, AND within group).
  -- For composed/inherited items, if the host section defines its own conditions, those govern applicability.
  if p_host_section_id is not null and exists (
    select 1 from core.checklist_section_condition sc where sc.section_id = p_host_section_id
  ) then
    v_eval_section_id := p_host_section_id;
  else
    v_eval_section_id := v_item.section_id;
  end if;

  select exists (
    select 1 from core.checklist_section_condition sc where sc.section_id = v_eval_section_id
  ) into v_has_sec_conditions;

  if v_has_sec_conditions then
    for v_grp in
      select distinct sc.condition_group
        from core.checklist_section_condition sc
       where sc.section_id = v_eval_section_id
       order by sc.condition_group
    loop
      v_group_pass := true;
      for v_cond in
        select *
          from core.checklist_section_condition sc
         where sc.section_id = v_eval_section_id
           and sc.condition_group = v_grp
         order by sc.id
      loop
        select * into v_eval
          from private.evaluate_ship_condition(
            p_ship_id, v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value,
            current_date, p_target_flag_code
          );
        if v_eval.state = 'TRUE' then
          v_cond_pass := true;
        elsif v_eval.state = 'FALSE' then
          v_cond_pass := false;
        else
          -- UNKNOWN: preserve fail-closed on missing vessel_type/flag for eq/in, fail-open with missing-particular notice otherwise
          if v_cond.condition_type in ('vessel_type_iacs', 'vessel_type_mms', 'flag_code') then
            v_cond_pass := v_cond.condition_operator in ('neq', 'not_in');
          else
            v_cond_pass := true;
            if v_eval.missing_field is not null then
              v_missing_warnings := array_append(v_missing_warnings, v_eval.missing_field);
            end if;
          end if;
        end if;
        if not v_cond_pass then
          v_group_pass := false;
          v_fail_reasons := array_append(
            v_fail_reasons,
            format('%s %s %s', v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value)
          );
        end if;
      end loop;
      if v_group_pass then
        v_sec_passed := true;
        exit;
      end if;
    end loop;

    if not v_sec_passed then
      return query select false, 'Section not applicable (' || array_to_string(v_fail_reasons, '; ') || ')';
      return;
    end if;
  end if;

  -- 2. Legacy required_notation_id gate (if set on item)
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

  -- 3. Evaluate item-level applicability conditions (OR across groups, AND within group)
  select exists (
    select 1 from core.checklist_item_condition c where c.checklist_item_id = p_item_id
  ) into v_has_conditions;

  if not v_has_conditions then
    if array_length(v_missing_warnings, 1) > 0 then
      return query select true, 'Warning: ship particular missing (' ||
        array_to_string(array(select distinct x from unnest(v_missing_warnings) x order by x), ', ') ||
        ') — verify applicability';
    else
      return query select true, null::text;
    end if;
    return;
  end if;

  v_fail_reasons := array[]::text[];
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
      select * into v_eval
        from private.evaluate_ship_condition(
          p_ship_id, v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value,
          current_date, p_target_flag_code
        );
      if v_eval.state = 'TRUE' then
        v_cond_pass := true;
      elsif v_eval.state = 'FALSE' then
        v_cond_pass := false;
      else
        if v_cond.condition_type in ('vessel_type_iacs', 'vessel_type_mms', 'flag_code') then
          v_cond_pass := v_cond.condition_operator in ('neq', 'not_in');
        else
          v_cond_pass := true;
          if v_eval.missing_field is not null then
            v_missing_warnings := array_append(v_missing_warnings, v_eval.missing_field);
          end if;
        end if;
      end if;
      if not v_cond_pass then
        v_group_pass := false;
        v_fail_reasons := array_append(
          v_fail_reasons,
          format('%s %s %s', v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value)
        );
      end if;
    end loop;

    if v_group_pass then
      if array_length(v_missing_warnings, 1) > 0 then
        return query select true, 'Warning: ship particular missing (' ||
          array_to_string(array(select distinct x from unnest(v_missing_warnings) x order by x), ', ') ||
          ') — verify applicability';
      else
        return query select true, null::text;
      end if;
      return;
    end if;
  end loop;

  return query select false, 'Not applicable (' || array_to_string(v_fail_reasons, '; ') || ')';
end;
$$;

create function private.validate_particular_value(
  p_data_type text,
  p_selection_options jsonb,
  p_value text
)
returns text
language plpgsql
immutable
set search_path = ''
as $$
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
    if lower(v_trimmed) in ('true', 'yes', '1') then
      v_trimmed := 'true';
    elsif lower(v_trimmed) in ('false', 'no', '0') then
      v_trimmed := 'false';
    else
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
  elsif p_data_type = 'multi_select' and p_selection_options is not null and jsonb_typeof(p_selection_options) = 'array' then
    if exists (
      select 1
        from unnest(string_to_array(v_trimmed, ',')) as tok
       where btrim(tok) <> ''
         and not exists (
           select 1 from jsonb_array_elements_text(p_selection_options) opt where opt = btrim(tok)
         )
    ) then
      raise exception 'invalid_particular_option: one or more values not in selection_options' using errcode = '22023';
    end if;
  end if;

  return v_trimmed;
end;
$$;

-- ADR-0041: Recursively resolve a checklist template version's direct + included section items (DAG depth <= 5).
create function private.resolve_checklist_version_items(
  p_template_version_id uuid
)
returns table (
  item_id integer,
  host_section_id integer,
  sec_code varchar(50),
  sec_number varchar(20),
  sec_title text,
  sec_sort integer,
  item_code varchar(100),
  item_number integer,
  item_content varchar(1000),
  reg_reference text,
  target_space_type varchar(30),
  target_equipment_type varchar(30),
  is_mandatory boolean,
  completion_stage varchar(20),
  item_sort integer,
  source_template_code varchar(10),
  source_version_number integer,
  scope_origin varchar(20),
  effective_sort_order integer
)
language sql
stable
security definer
set search_path = ''
as $$
  with recursive expanded_sections as (
    select
      cs.id as root_sec_id,
      cs.code as root_sec_code,
      cs.section_number as root_sec_number,
      cs.title as root_sec_title,
      cs.sort_order as root_sec_sort,
      cs.id as cur_sec_id,
      tv.checklist_template_code as cur_tpl_code,
      tv.version_number as cur_ver_no,
      0 as depth,
      array[tv.checklist_template_code::text || ':' || cs.code::text] as visited_keys,
      '{}'::text[] as excluded_codes,
      array[cs.sort_order, 1000000] as sort_path
    from core.checklist_section cs
    join core.checklist_template_version tv on tv.id = cs.template_version_id
    where cs.template_version_id = p_template_version_id
      and cs.is_active is true

    union all

    select
      es.root_sec_id,
      es.root_sec_code,
      es.root_sec_number,
      es.root_sec_title,
      es.root_sec_sort,
      cs2.id as cur_sec_id,
      tv2.checklist_template_code as cur_tpl_code,
      tv2.version_number as cur_ver_no,
      es.depth + 1 as depth,
      es.visited_keys || (tv2.checklist_template_code::text || ':' || cs2.code::text) as visited_keys,
      es.excluded_codes || coalesce(csi.exclude_item_codes, '{}'::text[]) as excluded_codes,
      -- Place included items at csi.sort_order within the host section (before higher-sort_order delta items)
      case
        when es.depth = 0 then array[es.root_sec_sort, csi.sort_order, cs2.sort_order]
        else es.sort_path || array[csi.sort_order, cs2.sort_order]
      end as sort_path
    from expanded_sections es
    join core.checklist_section_include csi
      on csi.section_id = es.cur_sec_id
     and csi.is_active is true
    join lateral (
      select tv_cand.id, tv_cand.checklist_template_code, tv_cand.version_number
      from core.checklist_template_version tv_cand
      where tv_cand.checklist_template_code = csi.include_template_code
        and (
          (tv_cand.status = 'published' and (tv_cand.effective_from is null or tv_cand.effective_from <= current_date))
          or tv_cand.status = 'draft'
        )
      order by
        case when tv_cand.status = 'published' then 0 else 1 end,
        tv_cand.effective_from desc nulls last,
        tv_cand.version_number desc
      limit 1
    ) tv2 on true
    join core.checklist_section cs2
      on cs2.template_version_id = tv2.id
     and cs2.code = csi.include_section_code
     and cs2.is_active is true
    where es.depth < 5
      and not ((tv2.checklist_template_code::text || ':' || cs2.code::text) = any(es.visited_keys))
  ),
  raw_items as (
    select
      ci.id as item_id,
      es.root_sec_id as host_section_id,
      es.root_sec_code as sec_code,
      es.root_sec_number as sec_number,
      es.root_sec_title as sec_title,
      es.root_sec_sort as sec_sort,
      ci.code as item_code,
      ci.item_number,
      ci.content as item_content,
      ci.reg_reference,
      ci.target_space_type,
      ci.target_equipment_type,
      ci.is_mandatory,
      ci.completion_stage,
      ci.sort_order as item_sort,
      es.cur_tpl_code as source_template_code,
      es.cur_ver_no as source_version_number,
      case when es.depth = 0 then 'primary'::varchar(20) else 'inherited'::varchar(20) end as scope_origin,
      es.depth,
      case
        when es.depth = 0 then array[es.root_sec_sort, ci.sort_order, ci.item_number, ci.id]
        else es.sort_path || array[ci.sort_order, ci.item_number, ci.id]
      end as full_sort_path
    from expanded_sections es
    join core.checklist_item ci
      on ci.section_id = es.cur_sec_id
     and ci.is_active is true
    where ci.code is null
       or not (ci.code = any(es.excluded_codes))
  ),
  deduped as (
    select distinct on (ri.host_section_id, coalesce(upper(btrim(ri.item_code)), 'ID:' || ri.item_id::text))
      ri.*
    from raw_items ri
    order by
      ri.host_section_id,
      coalesce(upper(btrim(ri.item_code)), 'ID:' || ri.item_id::text),
      ri.depth asc,
      ri.full_sort_path asc
  )
  select
    d.item_id,
    d.host_section_id,
    d.sec_code,
    d.sec_number,
    d.sec_title,
    d.sec_sort,
    d.item_code,
    d.item_number,
    d.item_content,
    d.reg_reference,
    d.target_space_type,
    d.target_equipment_type,
    d.is_mandatory,
    d.completion_stage,
    d.item_sort,
    d.source_template_code,
    d.source_version_number,
    d.scope_origin,
    (row_number() over (order by d.sec_sort, d.sec_number, d.full_sort_path, d.item_id))::integer * 10 as effective_sort_order
  from deduped d
  order by d.sec_sort, d.sec_number, d.full_sort_path, d.item_id;
$$;

-- F30: Shared entry + particular insertion helper (used by job_survey_line_initialize & job_checklist_import_catalog_items)
create function private.checklist_insert_entry_with_particulars(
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
  p_last_cycle_close_at timestamptz default null,
  p_allow_carry_forward boolean default false,
  p_source_template_code text default null,
  p_scope_origin text default 'primary'
)
returns table (
  entry_id bigint,
  particulars_created integer
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_prior record;
  v_has_prior boolean := false;
  v_prior_entry_id bigint;
  v_prior_remark text;
  v_prior_na_reason text;
  v_prior_completed_by uuid;
  v_prior_completed_at timestamptz;
  v_prior_carried_from_job_id uuid;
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
    v_prior_entry_id := v_prior.prior_entry_id;
    v_prior_remark := v_prior.remark;
    v_prior_na_reason := v_prior.not_applicable_reason;
    v_prior_completed_by := v_prior.completed_by;
    v_prior_completed_at := v_prior.completed_at;
    v_prior_carried_from_job_id := v_prior.carried_from_job_id;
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
    source_template_code, scope_origin,
    recorded_by, updated_by
  ) values (
    p_job_id, p_survey_line_id, p_job_checklist_id, p_survey_audit_id, p_item_id, p_ship_breakdown_node_id,
    false, p_sec_code, p_sec_number, p_sec_title, p_item_code, p_item_content,
    p_reg_reference, p_is_mandatory, coalesce(p_completion_stage, 'before_approval'), p_sort_order,
    coalesce(p_is_applicable, true), p_applicable_reason,
    v_result, v_outcome,
    v_prior_remark,
    v_prior_na_reason,
    v_prior_completed_by,
    v_prior_completed_at,
    v_prior_carried_from_job_id,
    p_source_template_code, coalesce(nullif(btrim(p_scope_origin), ''), 'primary'),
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
        when v_prior_entry_id is not null then (
          select pp.attr_result from survey.checklist_entry_particular pp
           where pp.checklist_entry_id = v_prior_entry_id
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

revoke all on function private.assert_template_version_draft() from public;
revoke all on function private.evaluate_condition_clause(uuid, text, text, numeric, date, text, numeric, text, text, text, numeric, numeric, date, date, numeric) from public;
revoke all on function private.evaluate_item_applicability(integer, uuid, text, integer) from public;
revoke all on function private.validate_particular_value(text, jsonb, text) from public;
revoke all on function private.resolve_checklist_version_items(uuid) from public;
revoke all on function private.checklist_insert_entry_with_particulars(uuid, uuid, uuid, uuid, integer, uuid, text, text, text, text, text, text, boolean, text, integer, boolean, text, timestamptz, boolean, text, text) from public;

revoke all on function private.certificate_endorsement_slot_error(uuid, uuid, uuid, text, text, smallint) from public;
