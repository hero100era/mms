-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

GRANT EXECUTE ON FUNCTION evaluate_condition_clause(p_ship_id uuid, p_type_iacs text, p_type_mms text, p_gross_tonnage numeric, p_keel_laid_date date, p_eff_flag text, p_eff_len numeric, p_condition_type text, p_condition_operator text, p_condition_value text) TO PUBLIC;

DROP FUNCTION IF EXISTS evaluate_condition_clause(uuid, text, text, numeric, date, text, numeric, text, text, text);

CREATE OR REPLACE FUNCTION evaluate_condition_clause(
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
    p_deadweight numeric DEFAULT NULL,
    p_length_oa numeric DEFAULT NULL,
    p_contract_date date DEFAULT NULL,
    p_build_date date DEFAULT NULL,
    p_ship_age numeric DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

REVOKE EXECUTE ON FUNCTION evaluate_condition_clause(p_ship_id uuid, p_type_iacs text, p_type_mms text, p_gross_tonnage numeric, p_keel_laid_date date, p_eff_flag text, p_eff_len numeric, p_condition_type text, p_condition_operator text, p_condition_value text, p_deadweight numeric, p_length_oa numeric, p_contract_date date, p_build_date date, p_ship_age numeric) FROM PUBLIC;

CREATE OR REPLACE FUNCTION eval_retroactive_requirement_for_ship(
    p_ship_id uuid,
    p_req_id uuid
)
RETURNS TABLE(is_applicable boolean, matched_group integer, reason text, snapshot jsonb)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_req core.retroactive_requirement;
  v_notations text[];
  v_certs text[];
  v_spaces text[];
  v_equips text[];
  v_eff_build_date date;
  v_ship_age numeric;
  v_snapshot jsonb;
  v_has_conds boolean;
  v_grp integer;
  v_grp_ok boolean;
  v_cond record;
  v_vals text[];
  v_val text;
  v_cond_ok boolean;
  v_reason text;
begin
  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    return query select false, null::integer, 'Ship not found'::text, '{}'::jsonb;
    return;
  end if;

  select * into v_req from core.retroactive_requirement where id = p_req_id;
  if not found then
    return query select false, null::integer, 'Retroactive requirement not found'::text, '{}'::jsonb;
    return;
  end if;

  select coalesce(array_agg(distinct cn.notation_code), array[]::text[])
    into v_notations
    from fleet.ship_class_notation scn
    join core.class_notation cn on cn.id = scn.notation_id
   where scn.ship_id = p_ship_id
     and scn.status = 'active';

  select coalesce(array_agg(distinct sbn.space_type), array[]::text[])
    into v_spaces
    from fleet.ship_breakdown_node sbn
   where sbn.ship_id = p_ship_id
     and sbn.status = 'active'
     and sbn.space_type is not null;

  select coalesce(array_agg(distinct sbn.equipment_type), array[]::text[])
    into v_equips
    from fleet.ship_breakdown_node sbn
   where sbn.ship_id = p_ship_id
     and sbn.status = 'active'
     and sbn.equipment_type is not null;

  select coalesce(array_agg(distinct upper(fc.cert_code)), array[]::text[])
    into v_certs
    from fleet.certificate fc
   where fc.ship_id = p_ship_id
     and fc.is_active = true
     and fc.superseded_by_id is null
     and fc.status = 'V';

  v_eff_build_date := coalesce(v_ship.build_date, case when v_ship.build_year is not null then make_date(v_ship.build_year, 1, 1) end);
  v_ship_age := case when v_eff_build_date is not null then greatest(0, extract(year from age(current_date, v_eff_build_date))::numeric) end;

  v_snapshot := jsonb_build_object(
    'imo_number', v_ship.imo_number,
    'flag_code', v_ship.flag_code,
    'type_iacs', v_ship.type_iacs,
    'type_mms', v_ship.type_mms,
    'gross_tonnage', v_ship.gross_tonnage,
    'deadweight', v_ship.deadweight,
    'length', v_ship.length,
    'length_oa', v_ship.length_oa,
    'keel_laid_date', v_ship.keel_laid_date,
    'contract_date', v_ship.contract_date,
    'build_date', v_ship.build_date,
    'ship_age_years', v_ship_age,
    'notations', to_jsonb(v_notations),
    'active_certificate_codes', to_jsonb(v_certs),
    'space_types', to_jsonb(v_spaces),
    'equipment_types', to_jsonb(v_equips)
  );

  -- Flag-specific requirement gate
  if v_req.flag_code is not null and v_ship.flag_code is distinct from v_req.flag_code then
    return query select false, null::integer,
      format('Ship flag %s does not match requirement flag %s', coalesce(v_ship.flag_code, 'NONE'), v_req.flag_code),
      v_snapshot;
    return;
  end if;

  select exists (
    select 1 from core.retroactive_requirement_condition c
     where c.retroactive_requirement_id = p_req_id
  ) into v_has_conds;

  if not v_has_conds then
    return query select true, 0,
      case when v_req.flag_code is not null
           then format('Applies to all vessels under flag %s', v_req.flag_code)
           else 'Applies to all active vessels (no restrictive conditions)'
      end,
      v_snapshot;
    return;
  end if;

  -- DNF evaluation: OR across distinct condition_group, AND within each group
  for v_grp in
    select distinct c.condition_group
      from core.retroactive_requirement_condition c
     where c.retroactive_requirement_id = p_req_id
     order by c.condition_group
  loop
    v_grp_ok := true;
    for v_cond in
      select *
        from core.retroactive_requirement_condition c
       where c.retroactive_requirement_id = p_req_id
         and c.condition_group = v_grp
       order by c.id
    loop
      v_val := trim(v_cond.condition_value);
      v_vals := array(select trim(x) from unnest(string_to_array(v_val, ',')) as x where trim(x) <> '');
      v_cond_ok := false;

      case v_cond.condition_type
        when 'vessel_type_iacs' then
          v_cond_ok := case v_cond.condition_operator
            when 'eq' then v_ship.type_iacs = v_val
            when 'neq' then v_ship.type_iacs is distinct from v_val
            when 'in' then v_ship.type_iacs = any(v_vals)
            when 'not_in' then v_ship.type_iacs is null or not (v_ship.type_iacs = any(v_vals))
            else false
          end;
        when 'vessel_type_mms' then
          v_cond_ok := case v_cond.condition_operator
            when 'eq' then v_ship.type_mms = v_val
            when 'neq' then v_ship.type_mms is distinct from v_val
            when 'in' then v_ship.type_mms = any(v_vals)
            when 'not_in' then v_ship.type_mms is null or not (v_ship.type_mms = any(v_vals))
            else false
          end;
        when 'flag_code' then
          v_cond_ok := case v_cond.condition_operator
            when 'eq' then v_ship.flag_code = v_val
            when 'neq' then v_ship.flag_code is distinct from v_val
            when 'in' then v_ship.flag_code = any(v_vals)
            when 'not_in' then v_ship.flag_code is null or not (v_ship.flag_code = any(v_vals))
            else false
          end;
        when 'gt_gte' then
          v_cond_ok := v_ship.gross_tonnage is not null and v_ship.gross_tonnage >= v_val::numeric;
        when 'gt_lt' then
          v_cond_ok := v_ship.gross_tonnage is not null and v_ship.gross_tonnage < v_val::numeric;
        when 'dwt_gte' then
          v_cond_ok := v_ship.deadweight is not null and v_ship.deadweight >= v_val::numeric;
        when 'dwt_lt' then
          v_cond_ok := v_ship.deadweight is not null and v_ship.deadweight < v_val::numeric;
        when 'length_gte' then
          v_cond_ok := v_ship.length is not null and v_ship.length >= v_val::numeric;
        when 'length_lt' then
          v_cond_ok := v_ship.length is not null and v_ship.length < v_val::numeric;
        when 'length_oa_gte' then
          v_cond_ok := v_ship.length_oa is not null and v_ship.length_oa >= v_val::numeric;
        when 'length_oa_lt' then
          v_cond_ok := v_ship.length_oa is not null and v_ship.length_oa < v_val::numeric;
        when 'keel_laid_on_or_after' then
          v_cond_ok := v_ship.keel_laid_date is not null and v_ship.keel_laid_date >= v_val::date;
        when 'keel_laid_before' then
          v_cond_ok := v_ship.keel_laid_date is not null and v_ship.keel_laid_date < v_val::date;
        when 'contract_date_on_or_after' then
          v_cond_ok := v_ship.contract_date is not null and v_ship.contract_date >= v_val::date;
        when 'contract_date_before' then
          v_cond_ok := v_ship.contract_date is not null and v_ship.contract_date < v_val::date;
        when 'build_date_on_or_after' then
          v_cond_ok := v_ship.build_date is not null and v_ship.build_date >= v_val::date;
        when 'build_date_before' then
          v_cond_ok := v_ship.build_date is not null and v_ship.build_date < v_val::date;
        when 'ship_age_gte' then
          v_cond_ok := v_ship_age is not null and v_ship_age >= v_val::numeric;
        when 'ship_age_lt' then
          v_cond_ok := v_ship_age is not null and v_ship_age < v_val::numeric;
        when 'certificate_code' then
          v_cond_ok := case v_cond.condition_operator
            when 'eq' then upper(v_val) = any(v_certs)
            when 'neq' then not (upper(v_val) = any(v_certs))
            when 'in' then v_certs && array(select upper(x) from unnest(v_vals) as x)
            when 'not_in' then not (v_certs && array(select upper(x) from unnest(v_vals) as x))
            else false
          end;
        when 'notation_code' then
          v_cond_ok := case v_cond.condition_operator
            when 'eq' then v_val = any(v_notations)
            when 'neq' then not (v_val = any(v_notations))
            when 'in' then v_notations && v_vals
            when 'not_in' then not (v_notations && v_vals)
            else false
          end;
        when 'space_type' then
          v_cond_ok := case v_cond.condition_operator
            when 'eq' then v_val = any(v_spaces)
            when 'neq' then not (v_val = any(v_spaces))
            when 'in' then v_spaces && v_vals
            when 'not_in' then not (v_spaces && v_vals)
            else false
          end;
        when 'equipment_type' then
          v_cond_ok := case v_cond.condition_operator
            when 'eq' then v_val = any(v_equips)
            when 'neq' then not (v_val = any(v_equips))
            when 'in' then v_equips && v_vals
            when 'not_in' then not (v_equips && v_vals)
            else false
          end;
        else
          v_cond_ok := false;
      end case;

      if not v_cond_ok then
        v_grp_ok := false;
        exit;
      end if;
    end loop;

    if v_grp_ok then
      v_reason := format('Matched applicability condition group %s', v_grp);
      return query select true, v_grp, v_reason, v_snapshot;
      return;
    end if;
  end loop;

  return query select false, null::integer, 'Did not match any applicability condition group'::text, v_snapshot;
end;
$$;

CREATE OR REPLACE FUNCTION evaluate_item_applicability(
    p_item_id integer,
    p_ship_id uuid,
    p_target_flag_code text DEFAULT NULL,
    p_host_section_id integer DEFAULT NULL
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
  v_eval_section_id integer;
  v_eff_flag text;
  v_eff_len numeric;
  v_eff_build_date date;
  v_ship_age numeric;
  v_has_sec_conditions boolean := false;
  v_sec_passed boolean := false;
  v_has_conditions boolean := false;
  v_grp integer;
  v_cond record;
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

  v_eff_flag := upper(nullif(btrim(coalesce(p_target_flag_code, v_ship.flag_code, '')), ''));
  v_eff_len := coalesce(v_ship.length, v_ship.length_bp, v_ship.length_oa);
  v_eff_build_date := coalesce(v_ship.build_date, case when v_ship.build_year is not null then make_date(v_ship.build_year, 1, 1) end);
  v_ship_age := case when v_eff_build_date is not null then greatest(0, extract(year from age(current_date, v_eff_build_date))::numeric) end;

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
        if v_cond.condition_type in ('gt_gte', 'gt_lt') and v_ship.gross_tonnage is null then
          v_missing_warnings := array_append(v_missing_warnings, 'gross_tonnage');
        elsif v_cond.condition_type in ('dwt_gte', 'dwt_lt') and v_ship.deadweight is null then
          v_missing_warnings := array_append(v_missing_warnings, 'deadweight');
        elsif v_cond.condition_type in ('length_gte', 'length_lt') and v_eff_len is null then
          v_missing_warnings := array_append(v_missing_warnings, 'length');
        elsif v_cond.condition_type in ('length_oa_gte', 'length_oa_lt') and v_ship.length_oa is null then
          v_missing_warnings := array_append(v_missing_warnings, 'length_oa');
        elsif v_cond.condition_type in ('keel_laid_on_or_after', 'keel_laid_before') and v_ship.keel_laid_date is null then
          v_missing_warnings := array_append(v_missing_warnings, 'keel_laid_date');
        elsif v_cond.condition_type in ('contract_date_on_or_after', 'contract_date_before') and v_ship.contract_date is null then
          v_missing_warnings := array_append(v_missing_warnings, 'contract_date');
        elsif v_cond.condition_type in ('build_date_on_or_after', 'build_date_before') and v_ship.build_date is null then
          v_missing_warnings := array_append(v_missing_warnings, 'build_date');
        elsif v_cond.condition_type in ('ship_age_gte', 'ship_age_lt') and v_ship_age is null then
          v_missing_warnings := array_append(v_missing_warnings, 'build_date');
        end if;
        v_cond_pass := private.evaluate_condition_clause(
          p_ship_id, v_ship.type_iacs, v_ship.type_mms, v_ship.gross_tonnage, v_ship.keel_laid_date,
          v_eff_flag, v_eff_len,
          v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value,
          v_ship.deadweight, v_ship.length_oa, v_ship.contract_date, v_ship.build_date, v_ship_age
        );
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
      if v_cond.condition_type in ('gt_gte', 'gt_lt') and v_ship.gross_tonnage is null then
        v_missing_warnings := array_append(v_missing_warnings, 'gross_tonnage');
      elsif v_cond.condition_type in ('dwt_gte', 'dwt_lt') and v_ship.deadweight is null then
        v_missing_warnings := array_append(v_missing_warnings, 'deadweight');
      elsif v_cond.condition_type in ('length_gte', 'length_lt') and v_eff_len is null then
        v_missing_warnings := array_append(v_missing_warnings, 'length');
      elsif v_cond.condition_type in ('length_oa_gte', 'length_oa_lt') and v_ship.length_oa is null then
        v_missing_warnings := array_append(v_missing_warnings, 'length_oa');
      elsif v_cond.condition_type in ('keel_laid_on_or_after', 'keel_laid_before') and v_ship.keel_laid_date is null then
        v_missing_warnings := array_append(v_missing_warnings, 'keel_laid_date');
      elsif v_cond.condition_type in ('contract_date_on_or_after', 'contract_date_before') and v_ship.contract_date is null then
        v_missing_warnings := array_append(v_missing_warnings, 'contract_date');
      elsif v_cond.condition_type in ('build_date_on_or_after', 'build_date_before') and v_ship.build_date is null then
        v_missing_warnings := array_append(v_missing_warnings, 'build_date');
      elsif v_cond.condition_type in ('ship_age_gte', 'ship_age_lt') and v_ship_age is null then
        v_missing_warnings := array_append(v_missing_warnings, 'build_date');
      end if;
      v_cond_pass := private.evaluate_condition_clause(
        p_ship_id, v_ship.type_iacs, v_ship.type_mms, v_ship.gross_tonnage, v_ship.keel_laid_date,
        v_eff_flag, v_eff_len,
        v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value,
        v_ship.deadweight, v_ship.length_oa, v_ship.contract_date, v_ship.build_date, v_ship_age
      );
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

CREATE OR REPLACE FUNCTION validate_condition_definition(
    p_condition_type text,
    p_condition_operator text,
    p_condition_value text
)
RETURNS void
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
declare
  v_type text := btrim(coalesce(p_condition_type, ''));
  v_op text := coalesce(nullif(btrim(p_condition_operator), ''), 'eq');
  v_val text := btrim(coalesce(p_condition_value, ''));
  v_num numeric;
  v_dt date;
begin
  if v_type not in (
    'vessel_type_iacs', 'vessel_type_mms', 'gt_gte', 'gt_lt',
    'dwt_gte', 'dwt_lt', 'length_gte', 'length_lt', 'length_oa_gte', 'length_oa_lt',
    'keel_laid_on_or_after', 'keel_laid_before',
    'contract_date_on_or_after', 'contract_date_before',
    'build_date_on_or_after', 'build_date_before',
    'ship_age_gte', 'ship_age_lt',
    'flag_code', 'notation_code', 'certificate_code', 'space_type', 'equipment_type'
  ) then
    raise exception 'invalid_condition_type: %', v_type using errcode = '22023';
  end if;

  if v_op not in ('eq', 'neq', 'in', 'not_in') then
    raise exception 'invalid_condition_operator: %', v_op using errcode = '22023';
  end if;

  if v_val = '' then
    raise exception 'condition_value_required' using errcode = '22023';
  end if;

  if v_type in ('gt_gte', 'gt_lt', 'dwt_gte', 'dwt_lt', 'length_gte', 'length_lt', 'length_oa_gte', 'length_oa_lt', 'ship_age_gte', 'ship_age_lt') then
    begin
      v_num := v_val::numeric;
    exception when others then
      raise exception 'invalid_condition_numeric_value: % requires a numeric threshold', v_type using errcode = '22023';
    end;
    if v_num < 0 then
      raise exception 'invalid_condition_numeric_value: threshold must be non-negative' using errcode = '22023';
    end if;
  elsif v_type in ('keel_laid_on_or_after', 'keel_laid_before', 'contract_date_on_or_after', 'contract_date_before', 'build_date_on_or_after', 'build_date_before') then
    begin
      v_dt := v_val::date;
    exception when others then
      raise exception 'invalid_condition_date_value: % requires a YYYY-MM-DD date', v_type using errcode = '22023';
    end;
  end if;
end;
$$;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER TABLE checklist_item_condition DROP CONSTRAINT checklist_item_condition_type_ck;

ALTER TABLE core.checklist_item_condition
ADD CONSTRAINT checklist_item_condition_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'dwt_gte'::character varying, 'dwt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'length_oa_gte'::character varying, 'length_oa_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'contract_date_on_or_after'::character varying, 'contract_date_before'::character varying, 'build_date_on_or_after'::character varying, 'build_date_before'::character varying, 'ship_age_gte'::character varying, 'ship_age_lt'::character varying, 'flag_code'::character varying, 'notation_code'::character varying, 'certificate_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying)) NOT VALID;

ALTER TABLE core.checklist_item_condition VALIDATE CONSTRAINT checklist_item_condition_type_ck;

ALTER TABLE checklist_section_condition DROP CONSTRAINT checklist_section_condition_type_ck;

ALTER TABLE core.checklist_section_condition
ADD CONSTRAINT checklist_section_condition_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'dwt_gte'::character varying, 'dwt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'length_oa_gte'::character varying, 'length_oa_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'contract_date_on_or_after'::character varying, 'contract_date_before'::character varying, 'build_date_on_or_after'::character varying, 'build_date_before'::character varying, 'ship_age_gte'::character varying, 'ship_age_lt'::character varying, 'flag_code'::character varying, 'notation_code'::character varying, 'certificate_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying)) NOT VALID;

ALTER TABLE core.checklist_section_condition VALIDATE CONSTRAINT checklist_section_condition_type_ck;

ALTER TABLE retroactive_requirement_condition DROP CONSTRAINT retroactive_req_cond_type_ck;

ALTER TABLE core.retroactive_requirement_condition
ADD CONSTRAINT retroactive_req_cond_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'dwt_gte'::character varying, 'dwt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'length_oa_gte'::character varying, 'length_oa_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'contract_date_on_or_after'::character varying, 'contract_date_before'::character varying, 'build_date_on_or_after'::character varying, 'build_date_before'::character varying, 'ship_age_gte'::character varying, 'ship_age_lt'::character varying, 'flag_code'::character varying, 'notation_code'::character varying, 'certificate_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying)) NOT VALID;

ALTER TABLE core.retroactive_requirement_condition VALIDATE CONSTRAINT retroactive_req_cond_type_ck;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION retroactive_requirement_save(
    p_id uuid DEFAULT NULL,
    p_code text DEFAULT NULL,
    p_title text DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_verification_guidance text DEFAULT NULL,
    p_source_authority text DEFAULT NULL,
    p_requirement_category text DEFAULT NULL,
    p_convention_code text DEFAULT NULL,
    p_flag_code text DEFAULT NULL,
    p_regulatory_reference text DEFAULT NULL,
    p_effective_date date DEFAULT NULL,
    p_due_rule_type text DEFAULT NULL,
    p_due_survey_catalog_id integer DEFAULT NULL,
    p_fixed_due_date date DEFAULT NULL,
    p_not_later_than_date date DEFAULT NULL,
    p_requires_plan_approval boolean DEFAULT false,
    p_plan_approval_type_code text DEFAULT NULL,
    p_certificate_codes text[] DEFAULT NULL,
    p_conditions jsonb DEFAULT '[]'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_existing core.retroactive_requirement;
  v_id uuid;
  v_code text := upper(trim(coalesce(p_code, '')));
  v_title text := trim(coalesce(p_title, ''));
  v_desc text := trim(coalesce(p_description, ''));
  v_reg_ref text := trim(coalesce(p_regulatory_reference, ''));
  v_cond jsonb;
  v_cert text;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden: retroactive requirement authoring requires compliance, manager, or sysadmin role'
      using errcode = '42501';
  end if;

  if v_code = '' or v_title = '' or v_desc = '' or v_reg_ref = '' then
    raise exception 'code, title, description, and regulatory_reference are required'
      using errcode = '22023';
  end if;

  if p_effective_date is null then
    raise exception 'effective_date is required' using errcode = '22023';
  end if;

  if p_due_rule_type = 'fixed_date' and p_fixed_due_date is null then
    raise exception 'fixed_due_date is required when due_rule_type is fixed_date' using errcode = '22023';
  end if;

  if p_due_rule_type = 'first_survey_on_or_after' and p_due_survey_catalog_id is null then
    raise exception 'due_survey_catalog_id is required when due_rule_type is first_survey_on_or_after' using errcode = '22023';
  end if;

  if p_id is null then
    insert into core.retroactive_requirement (
      code, title, description, verification_guidance,
      source_authority, requirement_category,
      convention_code, flag_code, regulatory_reference,
      effective_date, due_rule_type, due_survey_catalog_id,
      fixed_due_date, not_later_than_date,
      requires_plan_approval, plan_approval_type_code,
      status, created_by, updated_by
    ) values (
      v_code, v_title, v_desc, nullif(trim(coalesce(p_verification_guidance, '')), ''),
      p_source_authority, p_requirement_category,
      nullif(trim(coalesce(p_convention_code, '')), ''),
      nullif(upper(trim(coalesce(p_flag_code, ''))), ''),
      v_reg_ref,
      p_effective_date, p_due_rule_type, p_due_survey_catalog_id,
      p_fixed_due_date, p_not_later_than_date,
      coalesce(p_requires_plan_approval, false),
      nullif(trim(coalesce(p_plan_approval_type_code, '')), ''),
      'draft', v_uid, v_uid
    ) returning id into v_id;
  else
    select * into v_existing from core.retroactive_requirement where id = p_id for update;
    if not found then
      raise exception 'retroactive_requirement_not_found' using errcode = 'P0002';
    end if;
    if v_existing.status <> 'draft' then
      raise exception 'retroactive_requirement_immutable: only draft requirements can be edited (status=%)', v_existing.status
        using errcode = '42501';
    end if;

    update core.retroactive_requirement
       set code = v_code,
           title = v_title,
           description = v_desc,
           verification_guidance = nullif(trim(coalesce(p_verification_guidance, '')), ''),
           source_authority = p_source_authority,
           requirement_category = p_requirement_category,
           convention_code = nullif(trim(coalesce(p_convention_code, '')), ''),
           flag_code = nullif(upper(trim(coalesce(p_flag_code, ''))), ''),
           regulatory_reference = v_reg_ref,
           effective_date = p_effective_date,
           due_rule_type = p_due_rule_type,
           due_survey_catalog_id = p_due_survey_catalog_id,
           fixed_due_date = p_fixed_due_date,
           not_later_than_date = p_not_later_than_date,
           requires_plan_approval = coalesce(p_requires_plan_approval, false),
           plan_approval_type_code = nullif(trim(coalesce(p_plan_approval_type_code, '')), ''),
           updated_by = v_uid,
           updated_at = now(),
           row_version = row_version + 1
     where id = p_id;
    v_id := p_id;
  end if;

  -- Replace affected certificates if provided
  if p_certificate_codes is not null then
    delete from core.retroactive_requirement_certificate
     where retroactive_requirement_id = v_id;
    foreach v_cert in array p_certificate_codes loop
      if nullif(trim(v_cert), '') is not null then
        insert into core.retroactive_requirement_certificate (retroactive_requirement_id, certificate_type_code)
        values (v_id, upper(trim(v_cert)))
        on conflict do nothing;
      end if;
    end loop;
  end if;

  -- Replace DNF applicability conditions if provided
  if p_conditions is not null then
    if jsonb_typeof(p_conditions) <> 'array' then
      raise exception 'p_conditions must be a JSON array' using errcode = '22023';
    end if;
    delete from core.retroactive_requirement_condition
     where retroactive_requirement_id = v_id;
    for v_cond in select * from jsonb_array_elements(p_conditions) loop
      perform private.validate_condition_definition(
        trim(coalesce(v_cond->>'condition_type', '')),
        coalesce(nullif(trim(v_cond->>'condition_operator'), ''), 'eq'),
        trim(coalesce(v_cond->>'condition_value', ''))
      );
      insert into core.retroactive_requirement_condition (
        retroactive_requirement_id,
        condition_type,
        condition_operator,
        condition_value,
        condition_group
      ) values (
        v_id,
        trim(coalesce(v_cond->>'condition_type', '')),
        coalesce(nullif(trim(v_cond->>'condition_operator'), ''), 'eq'),
        trim(coalesce(v_cond->>'condition_value', '')),
        coalesce((v_cond->>'condition_group')::int, 1)
      );
    end loop;
  end if;

  perform private.emit_event(
    case when p_id is null then 'core.retroactive_requirement.created' else 'core.retroactive_requirement.updated' end,
    'success', 'retroactive_requirement', v_id, null,
    format('Saved draft retroactive requirement %s', v_code),
    jsonb_build_object('code', v_code, 'source_authority', p_source_authority, 'due_rule_type', p_due_rule_type)
  );

  return v_id;
end;
$$;
