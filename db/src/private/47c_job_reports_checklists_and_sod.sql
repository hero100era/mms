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
