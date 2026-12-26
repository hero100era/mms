-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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
  v_eval record;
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
    'is_international_voyage', v_ship.is_international_voyage,
    'is_commercial', v_ship.is_commercial,
    'is_inland_waterway', v_ship.is_inland_waterway,
    'max_passengers', v_ship.max_passengers,
    'certified_persons_count', v_ship.certified_persons_count,
    'has_ballast_water_tanks', v_ship.has_ballast_water_tanks,
    'is_self_propelled', v_ship.is_self_propelled,
    'propulsion_power_kw', v_ship.propulsion_power_kw,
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
  -- Delegates to unified private.evaluate_ship_condition (fail-closed on UNKNOWN).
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
      select * into v_eval
        from private.evaluate_ship_condition(
          p_ship_id, v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value,
          current_date, null
        );
      if v_eval.state = 'TRUE' then
        v_cond_ok := true;
      elsif v_eval.state = 'UNKNOWN'
        and v_cond.condition_type in ('vessel_type_iacs', 'vessel_type_mms', 'flag_code')
        and v_cond.condition_operator in ('neq', 'not_in') then
        v_cond_ok := true;
      else
        v_cond_ok := false;
      end if;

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

CREATE OR REPLACE FUNCTION evaluate_ship_condition(
    p_ship_id uuid,
    p_condition_type text,
    p_condition_operator text,
    p_condition_value text,
    p_effective_date date DEFAULT CURRENT_DATE,
    p_target_flag_code text DEFAULT NULL
)
RETURNS TABLE(state text, missing_field text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  p_ship fleet.ship;
  v_type text := lower(btrim(coalesce(p_condition_type, '')));
  v_op text := lower(coalesce(nullif(btrim(p_condition_operator), ''), 'eq'));
  v_raw text := btrim(coalesce(p_condition_value, ''));
  v_vals text[];
  v_eff_flag text;
  v_eff_len numeric;
  v_eff_build_date date;
  v_ship_age numeric;
  v_bool boolean;
  v_match boolean;
begin
  select * into p_ship from fleet.ship where id = p_ship_id;
  if not found then
    return query select 'UNKNOWN'::text, 'ship'::text;
    return;
  end if;

  v_vals := array(
    select upper(btrim(x))
      from unnest(string_to_array(v_raw, ',')) as x
     where btrim(x) <> ''
  );

  v_eff_flag := upper(nullif(btrim(coalesce(p_target_flag_code, p_ship.flag_code, '')), ''));
  v_eff_len := coalesce(p_ship.length, p_ship.length_bp, p_ship.length_oa);
  v_eff_build_date := coalesce(
    p_ship.build_date,
    case when p_ship.build_year is not null then make_date(p_ship.build_year, 1, 1) end
  );
  v_ship_age := case
    when v_eff_build_date is not null
      then greatest(0, extract(year from age(coalesce(p_effective_date, current_date), v_eff_build_date))::numeric)
  end;

  case v_type
    -- 1. Vessel identity & flag
    when 'vessel_type_iacs' then
      if p_ship.type_iacs is null then
        return query select 'UNKNOWN'::text, 'type_iacs'::text;
        return;
      end if;
      v_match := upper(btrim(p_ship.type_iacs)) = any (v_vals);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'vessel_type_mms' then
      if p_ship.type_mms is null then
        return query select 'UNKNOWN'::text, 'type_mms'::text;
        return;
      end if;
      v_match := upper(btrim(p_ship.type_mms)) = any (v_vals);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'flag_code' then
      if v_eff_flag is null then
        return query select 'UNKNOWN'::text, 'flag_code'::text;
        return;
      end if;
      v_match := v_eff_flag = any (v_vals);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    -- 2. Dimensions & tonnage
    when 'gt_gte' then
      if p_ship.gross_tonnage is null then
        return query select 'UNKNOWN'::text, 'gross_tonnage'::text;
        return;
      end if;
      return query select case when p_ship.gross_tonnage >= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'gt_lt' then
      if p_ship.gross_tonnage is null then
        return query select 'UNKNOWN'::text, 'gross_tonnage'::text;
        return;
      end if;
      return query select case when p_ship.gross_tonnage < v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'dwt_gte' then
      if p_ship.deadweight is null then
        return query select 'UNKNOWN'::text, 'deadweight'::text;
        return;
      end if;
      return query select case when p_ship.deadweight >= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'dwt_lt' then
      if p_ship.deadweight is null then
        return query select 'UNKNOWN'::text, 'deadweight'::text;
        return;
      end if;
      return query select case when p_ship.deadweight < v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'length_gte' then
      if v_eff_len is null then
        return query select 'UNKNOWN'::text, 'length'::text;
        return;
      end if;
      return query select case when v_eff_len >= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'length_lt' then
      if v_eff_len is null then
        return query select 'UNKNOWN'::text, 'length'::text;
        return;
      end if;
      return query select case when v_eff_len < v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'length_oa_gte' then
      if p_ship.length_oa is null then
        return query select 'UNKNOWN'::text, 'length_oa'::text;
        return;
      end if;
      return query select case when p_ship.length_oa >= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'length_oa_lt' then
      if p_ship.length_oa is null then
        return query select 'UNKNOWN'::text, 'length_oa'::text;
        return;
      end if;
      return query select case when p_ship.length_oa < v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    -- 3. Dates & age
    when 'keel_laid_on_or_after' then
      if p_ship.keel_laid_date is null then
        return query select 'UNKNOWN'::text, 'keel_laid_date'::text;
        return;
      end if;
      return query select case when p_ship.keel_laid_date >= v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'keel_laid_before' then
      if p_ship.keel_laid_date is null then
        return query select 'UNKNOWN'::text, 'keel_laid_date'::text;
        return;
      end if;
      return query select case when p_ship.keel_laid_date < v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'contract_date_on_or_after' then
      if p_ship.contract_date is null then
        return query select 'UNKNOWN'::text, 'contract_date'::text;
        return;
      end if;
      return query select case when p_ship.contract_date >= v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'contract_date_before' then
      if p_ship.contract_date is null then
        return query select 'UNKNOWN'::text, 'contract_date'::text;
        return;
      end if;
      return query select case when p_ship.contract_date < v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'build_date_on_or_after' then
      if p_ship.build_date is null then
        return query select 'UNKNOWN'::text, 'build_date'::text;
        return;
      end if;
      return query select case when p_ship.build_date >= v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'build_date_before' then
      if p_ship.build_date is null then
        return query select 'UNKNOWN'::text, 'build_date'::text;
        return;
      end if;
      return query select case when p_ship.build_date < v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'ship_age_gte' then
      if v_ship_age is null then
        return query select 'UNKNOWN'::text, 'build_date'::text;
        return;
      end if;
      return query select case when v_ship_age >= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'ship_age_lt' then
      if v_ship_age is null then
        return query select 'UNKNOWN'::text, 'build_date'::text;
        return;
      end if;
      return query select case when v_ship_age < v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    -- 4. Class, certificates & ship breakdown
    when 'certificate_code' then
      v_match := exists (
        select 1
          from fleet.certificate fc
         where fc.ship_id = p_ship.id
           and fc.is_active = true
           and fc.superseded_by_id is null
           and fc.status = 'V'
           and upper(fc.cert_code) = any (v_vals)
      );
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'notation_code' then
      v_match := exists (
        select 1
          from fleet.ship_class_notation scn
          join core.class_notation cn on cn.id = scn.notation_id
         where scn.ship_id = p_ship.id
           and scn.status = 'active'
           and scn.is_current is true
           and upper(cn.notation_code) = any (v_vals)
      );
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'space_type' then
      v_match := exists (
        select 1
          from fleet.ship_breakdown_node sbn
         where sbn.ship_id = p_ship.id
           and sbn.status = 'active'
           and upper(coalesce(sbn.space_type, '')) = any (v_vals)
      );
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'equipment_type' then
      v_match := exists (
        select 1
          from fleet.ship_breakdown_node sbn
         where sbn.ship_id = p_ship.id
           and sbn.status = 'active'
           and upper(coalesce(sbn.equipment_type, '')) = any (v_vals)
      );
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    -- 5. Statutory / operational particulars
    when 'is_international_voyage' then
      if p_ship.is_international_voyage is null then
        return query select 'UNKNOWN'::text, 'is_international_voyage'::text;
        return;
      end if;
      v_bool := v_raw::boolean;
      v_match := (p_ship.is_international_voyage = v_bool);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'is_commercial' then
      if p_ship.is_commercial is null then
        return query select 'UNKNOWN'::text, 'is_commercial'::text;
        return;
      end if;
      v_bool := v_raw::boolean;
      v_match := (p_ship.is_commercial = v_bool);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'is_inland_waterway' then
      if p_ship.is_inland_waterway is null then
        return query select 'UNKNOWN'::text, 'is_inland_waterway'::text;
        return;
      end if;
      v_bool := v_raw::boolean;
      v_match := (p_ship.is_inland_waterway = v_bool);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'max_passengers_gt' then
      if p_ship.max_passengers is null then
        return query select 'UNKNOWN'::text, 'max_passengers'::text;
        return;
      end if;
      return query select case when p_ship.max_passengers > v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'max_passengers_lte' then
      if p_ship.max_passengers is null then
        return query select 'UNKNOWN'::text, 'max_passengers'::text;
        return;
      end if;
      return query select case when p_ship.max_passengers <= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'certified_persons_gt' then
      if p_ship.certified_persons_count is null then
        return query select 'UNKNOWN'::text, 'certified_persons_count'::text;
        return;
      end if;
      return query select case when p_ship.certified_persons_count > v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'has_ballast_water_tanks' then
      if p_ship.has_ballast_water_tanks is null then
        return query select 'UNKNOWN'::text, 'has_ballast_water_tanks'::text;
        return;
      end if;
      v_bool := v_raw::boolean;
      v_match := (p_ship.has_ballast_water_tanks = v_bool);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'is_self_propelled' then
      if p_ship.is_self_propelled is null then
        return query select 'UNKNOWN'::text, 'is_self_propelled'::text;
        return;
      end if;
      v_bool := v_raw::boolean;
      v_match := (p_ship.is_self_propelled = v_bool);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'propulsion_power_kw_gt' then
      if p_ship.propulsion_power_kw is null then
        return query select 'UNKNOWN'::text, 'propulsion_power_kw'::text;
        return;
      end if;
      return query select case when p_ship.propulsion_power_kw > v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    else
      return query select 'UNKNOWN'::text, null::text;
  end case;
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
  p_ship fleet.ship;
  v_type text := lower(btrim(coalesce(p_condition_type, '')));
  v_op text := lower(coalesce(nullif(btrim(p_condition_operator), ''), 'eq'));
  v_val text := btrim(coalesce(p_condition_value, ''));
  v_num numeric;
  v_dt date;
begin
  if v_type not in (
    -- Vessel identity & flag
    'vessel_type_iacs', 'vessel_type_mms', 'flag_code',
    -- Dimensions & tonnage
    'gt_gte', 'gt_lt', 'dwt_gte', 'dwt_lt',
    'length_gte', 'length_lt', 'length_oa_gte', 'length_oa_lt',
    -- Dates & age
    'keel_laid_on_or_after', 'keel_laid_before',
    'contract_date_on_or_after', 'contract_date_before',
    'build_date_on_or_after', 'build_date_before',
    'ship_age_gte', 'ship_age_lt',
    -- Class, certificates & breakdown
    'certificate_code', 'notation_code', 'space_type', 'equipment_type',
    -- Statutory / operational particulars
    'is_international_voyage', 'is_commercial', 'is_inland_waterway',
    'max_passengers_gt', 'max_passengers_lte', 'certified_persons_gt',
    'has_ballast_water_tanks', 'is_self_propelled', 'propulsion_power_kw_gt'
  ) then
    raise exception 'invalid_condition_type: %', v_type using errcode = '22023';
  end if;

  if v_op not in ('eq', 'neq', 'in', 'not_in') then
    raise exception 'invalid_condition_operator: %', v_op using errcode = '22023';
  end if;

  if v_val = '' then
    raise exception 'condition_value_required' using errcode = '22023';
  end if;

  if v_type in (
    'gt_gte', 'gt_lt', 'dwt_gte', 'dwt_lt',
    'length_gte', 'length_lt', 'length_oa_gte', 'length_oa_lt',
    'ship_age_gte', 'ship_age_lt',
    'max_passengers_gt', 'max_passengers_lte',
    'certified_persons_gt', 'propulsion_power_kw_gt'
  ) then
    begin
      v_num := v_val::numeric;
    exception when others then
      raise exception 'invalid_condition_numeric_value: % requires a numeric threshold', v_type using errcode = '22023';
    end;
    if v_num < 0 then
      raise exception 'invalid_condition_numeric_value: threshold must be non-negative' using errcode = '22023';
    end if;
  elsif v_type in (
    'keel_laid_on_or_after', 'keel_laid_before',
    'contract_date_on_or_after', 'contract_date_before',
    'build_date_on_or_after', 'build_date_before'
  ) then
    begin
      v_dt := v_val::date;
    exception when others then
      raise exception 'invalid_condition_date_value: % requires a YYYY-MM-DD date', v_type using errcode = '22023';
    end;
  elsif v_type in (
    'is_international_voyage', 'is_commercial', 'is_inland_waterway', 'has_ballast_water_tanks', 'is_self_propelled'
  ) then
    if lower(v_val) not in ('true', 'false') then
      raise exception 'invalid_condition_boolean_value: % requires true or false', v_type using errcode = '22023';
    end if;
  end if;
end;
$$;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER TABLE certificate_type_applicability_condition DROP CONSTRAINT cert_type_app_cond_type_ck;

ALTER TABLE core.certificate_type_applicability_condition
ADD CONSTRAINT cert_type_app_cond_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'flag_code'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'dwt_gte'::character varying, 'dwt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'length_oa_gte'::character varying, 'length_oa_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'contract_date_on_or_after'::character varying, 'contract_date_before'::character varying, 'build_date_on_or_after'::character varying, 'build_date_before'::character varying, 'ship_age_gte'::character varying, 'ship_age_lt'::character varying, 'certificate_code'::character varying, 'notation_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying, 'is_international_voyage'::character varying, 'is_commercial'::character varying, 'is_inland_waterway'::character varying, 'max_passengers_gt'::character varying, 'max_passengers_lte'::character varying, 'certified_persons_gt'::character varying, 'has_ballast_water_tanks'::character varying, 'is_self_propelled'::character varying, 'propulsion_power_kw_gt'::character varying)) NOT VALID;

ALTER TABLE core.certificate_type_applicability_condition VALIDATE CONSTRAINT cert_type_app_cond_type_ck;

ALTER TABLE checklist_item_condition DROP CONSTRAINT checklist_item_condition_type_ck;

ALTER TABLE core.checklist_item_condition
ADD CONSTRAINT checklist_item_condition_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'flag_code'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'dwt_gte'::character varying, 'dwt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'length_oa_gte'::character varying, 'length_oa_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'contract_date_on_or_after'::character varying, 'contract_date_before'::character varying, 'build_date_on_or_after'::character varying, 'build_date_before'::character varying, 'ship_age_gte'::character varying, 'ship_age_lt'::character varying, 'certificate_code'::character varying, 'notation_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying, 'is_international_voyage'::character varying, 'is_commercial'::character varying, 'is_inland_waterway'::character varying, 'max_passengers_gt'::character varying, 'max_passengers_lte'::character varying, 'certified_persons_gt'::character varying, 'has_ballast_water_tanks'::character varying, 'is_self_propelled'::character varying, 'propulsion_power_kw_gt'::character varying)) NOT VALID;

ALTER TABLE core.checklist_item_condition VALIDATE CONSTRAINT checklist_item_condition_type_ck;

ALTER TABLE checklist_section_condition DROP CONSTRAINT checklist_section_condition_type_ck;

ALTER TABLE core.checklist_section_condition
ADD CONSTRAINT checklist_section_condition_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'flag_code'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'dwt_gte'::character varying, 'dwt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'length_oa_gte'::character varying, 'length_oa_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'contract_date_on_or_after'::character varying, 'contract_date_before'::character varying, 'build_date_on_or_after'::character varying, 'build_date_before'::character varying, 'ship_age_gte'::character varying, 'ship_age_lt'::character varying, 'certificate_code'::character varying, 'notation_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying, 'is_international_voyage'::character varying, 'is_commercial'::character varying, 'is_inland_waterway'::character varying, 'max_passengers_gt'::character varying, 'max_passengers_lte'::character varying, 'certified_persons_gt'::character varying, 'has_ballast_water_tanks'::character varying, 'is_self_propelled'::character varying, 'propulsion_power_kw_gt'::character varying)) NOT VALID;

ALTER TABLE core.checklist_section_condition VALIDATE CONSTRAINT checklist_section_condition_type_ck;

ALTER TABLE class_admission_standing_rule_condition DROP CONSTRAINT class_adm_sr_cond_type_ck;

ALTER TABLE core.class_admission_standing_rule_condition
ADD CONSTRAINT class_adm_sr_cond_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'flag_code'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'dwt_gte'::character varying, 'dwt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'length_oa_gte'::character varying, 'length_oa_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'contract_date_on_or_after'::character varying, 'contract_date_before'::character varying, 'build_date_on_or_after'::character varying, 'build_date_before'::character varying, 'ship_age_gte'::character varying, 'ship_age_lt'::character varying, 'certificate_code'::character varying, 'notation_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying, 'is_international_voyage'::character varying, 'is_commercial'::character varying, 'is_inland_waterway'::character varying, 'max_passengers_gt'::character varying, 'max_passengers_lte'::character varying, 'certified_persons_gt'::character varying, 'has_ballast_water_tanks'::character varying, 'is_self_propelled'::character varying, 'propulsion_power_kw_gt'::character varying)) NOT VALID;

ALTER TABLE core.class_admission_standing_rule_condition VALIDATE CONSTRAINT class_adm_sr_cond_type_ck;

ALTER TABLE retroactive_requirement_condition DROP CONSTRAINT retroactive_req_cond_type_ck;

ALTER TABLE core.retroactive_requirement_condition
ADD CONSTRAINT retroactive_req_cond_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'flag_code'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'dwt_gte'::character varying, 'dwt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'length_oa_gte'::character varying, 'length_oa_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'contract_date_on_or_after'::character varying, 'contract_date_before'::character varying, 'build_date_on_or_after'::character varying, 'build_date_before'::character varying, 'ship_age_gte'::character varying, 'ship_age_lt'::character varying, 'certificate_code'::character varying, 'notation_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying, 'is_international_voyage'::character varying, 'is_commercial'::character varying, 'is_inland_waterway'::character varying, 'max_passengers_gt'::character varying, 'max_passengers_lte'::character varying, 'certified_persons_gt'::character varying, 'has_ballast_water_tanks'::character varying, 'is_self_propelled'::character varying, 'propulsion_power_kw_gt'::character varying)) NOT VALID;

ALTER TABLE core.retroactive_requirement_condition VALIDATE CONSTRAINT retroactive_req_cond_type_ck;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER TABLE ship ADD COLUMN is_self_propelled boolean DEFAULT true;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text) FROM int_surveyor;

DROP FUNCTION IF EXISTS ship_update_particulars(uuid, integer, text, text, date, numeric, integer, numeric, text, text, boolean, boolean, boolean, integer, integer, boolean, integer, text, text, text);

CREATE OR REPLACE FUNCTION ship_update_particulars(
    p_ship_id uuid,
    p_expected_row_version integer,
    p_reason text,
    p_flag_code text DEFAULT NULL,
    p_delivery_date date DEFAULT NULL,
    p_gross_tonnage numeric DEFAULT NULL,
    p_deadweight integer DEFAULT NULL,
    p_length numeric DEFAULT NULL,
    p_type_iacs text DEFAULT NULL,
    p_type_mms text DEFAULT NULL,
    p_is_international_voyage boolean DEFAULT NULL,
    p_is_commercial boolean DEFAULT NULL,
    p_is_inland_waterway boolean DEFAULT NULL,
    p_max_passengers integer DEFAULT NULL,
    p_certified_persons_count integer DEFAULT NULL,
    p_has_ballast_water_tanks boolean DEFAULT NULL,
    p_propulsion_power_kw integer DEFAULT NULL,
    p_port_of_registry text DEFAULT NULL,
    p_call_sign text DEFAULT NULL,
    p_mmsi_number text DEFAULT NULL,
    p_is_self_propelled boolean DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text;
  v_ship fleet.ship;
  v_reason text := nullif(btrim(p_reason), '');
  v_flag text := nullif(upper(btrim(p_flag_code)), '');
  v_type_iacs text := nullif(upper(btrim(p_type_iacs)), '');
  v_type_mms text := nullif(upper(btrim(p_type_mms)), '');
  v_new_version integer;
begin
  v_role := private.assert_role_in(array['int_coordinator', 'int_manager', 'int_surveyor']);
  perform private.assert_authority('fleet.ship.create');

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_ship.row_version <> p_expected_row_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;

  if v_flag is not null and not exists (select 1 from core.flag where code = v_flag) then
    raise exception 'flag_not_found' using errcode = 'P0002';
  end if;
  if v_type_iacs is not null and not exists (select 1 from core.vessel_type_iacs where code = v_type_iacs) then
    raise exception 'vessel_type_iacs_not_found' using errcode = 'P0002';
  end if;
  if v_type_mms is not null and not exists (select 1 from core.vessel_type_mms where code = v_type_mms) then
    raise exception 'vessel_type_mms_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context(v_reason);

  update fleet.ship
     set flag_code = coalesce(v_flag, flag_code),
         delivery_date = coalesce(p_delivery_date, delivery_date),
         gross_tonnage = coalesce(p_gross_tonnage, gross_tonnage),
         deadweight = coalesce(p_deadweight, deadweight),
         length = coalesce(p_length, length),
         type_iacs = coalesce(v_type_iacs, type_iacs),
         type_mms = coalesce(v_type_mms, type_mms),
         is_international_voyage = coalesce(p_is_international_voyage, is_international_voyage),
         is_commercial = coalesce(p_is_commercial, is_commercial),
         is_inland_waterway = coalesce(p_is_inland_waterway, is_inland_waterway),
         max_passengers = coalesce(p_max_passengers, max_passengers),
         certified_persons_count = coalesce(p_certified_persons_count, certified_persons_count),
         has_ballast_water_tanks = coalesce(p_has_ballast_water_tanks, has_ballast_water_tanks),
         is_self_propelled = coalesce(p_is_self_propelled, is_self_propelled),
         propulsion_power_kw = coalesce(p_propulsion_power_kw, propulsion_power_kw),
         port_of_registry = coalesce(left(nullif(btrim(p_port_of_registry), ''), 50), port_of_registry),
         call_sign = coalesce(left(nullif(btrim(p_call_sign), ''), 10), call_sign),
         mmsi_number = coalesce(left(nullif(btrim(p_mmsi_number), ''), 10), mmsi_number),
         updated_by = private.uid()
   where id = p_ship_id
   returning row_version into v_new_version;

  perform private.emit_event(
    'fleet.ship.particulars_updated',
    'success',
    'ship',
    p_ship_id,
    v_ship.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'imo_number', v_ship.imo_number,
      'previous_flag_code', v_ship.flag_code,
      'new_flag_code', coalesce(v_flag, v_ship.flag_code),
      'delivery_date', coalesce(p_delivery_date, v_ship.delivery_date)
    )
  );

  return v_new_version;
end;
$$;

REVOKE EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_is_self_propelled boolean) FROM PUBLIC;

CREATE OR REPLACE VIEW ships WITH (security_invoker=true) AS
 SELECT s.id,
    s.imo_number,
    s.name,
    s.type_iacs,
    s.type_mms,
    s.type_other,
    s.flag_code,
    s.gross_tonnage,
    s.build_year,
    s.status,
    private.mts_unit_for_office(s.responsible_office_unit_id) AS responsible_mts_unit_id,
    s.responsible_office_unit_id,
    s.created_at,
    s.updated_at,
    s.class_number,
    s.previous_names,
    s.build_date,
    s.commissioning_date,
    s.keel_laid_date,
    s.contract_date,
    s.class_entry_date,
    s.administration_type,
    s.classed_by,
    s.previous_society,
    s.port_of_registry,
    s.date_of_registry,
    s.registry_number,
    s.call_sign,
    s.official_number,
    s.signal_letter,
    s.mmsi_number,
    s.class_status,
    s.dual_class,
    s.net_tons,
    s.national_tons,
    s.deadweight,
    s.light_ship,
    s.ballast_capacity,
    s.equipment_number,
    s.length,
    s.length_oa,
    s.length_bp,
    s.moulded_depth,
    s.moulded_breadth,
    s.moulded_draft,
    s.design_draft,
    sb.template_id AS breakdown_template_id,
    s.is_active,
    private.org_unit_name(private.mts_unit_for_office(s.responsible_office_unit_id)) AS responsible_mts_unit_name,
    private.org_unit_name(s.responsible_office_unit_id) AS responsible_office_unit_name,
    f.fullname AS flag_name,
    vt.name AS type_iacs_name,
    vtm.name AS type_mms_name,
    admin_type.name AS administration_type_name,
    cb.name AS classed_by_name,
    ps.name AS previous_society_name,
    dc.name AS dual_class_name,
    cs.name AS class_status_name,
    ss.name AS ship_status_name,
    bt.name AS breakdown_template_name,
    private.compose_ship_class_string(s.id) AS composed_class_string,
    s.delivery_date,
    s.is_international_voyage,
    s.is_commercial,
    s.is_inland_waterway,
    s.max_passengers,
    s.certified_persons_count,
    s.has_ballast_water_tanks,
    s.propulsion_power_kw,
    s.row_version,
    s.is_self_propelled
   FROM fleet.ship s
     LEFT JOIN core.flag f ON f.code::text = s.flag_code::text
     LEFT JOIN core.vessel_type_iacs vt ON vt.code::text = s.type_iacs::text
     LEFT JOIN core.vessel_type_mms vtm ON vtm.code::text = s.type_mms::text
     LEFT JOIN core.administration_type admin_type ON admin_type.code::text = s.administration_type::text
     LEFT JOIN core.classification_society cb ON cb.code::text = s.classed_by::text
     LEFT JOIN core.classification_society ps ON ps.code::text = s.previous_society::text
     LEFT JOIN core.classification_society dc ON dc.code::text = s.dual_class::text
     LEFT JOIN core.class_status cs ON cs.code::text = s.class_status::text
     LEFT JOIN core.ship_status ss ON ss.code::text = s.status::text
     LEFT JOIN fleet.ship_breakdown sb ON sb.ship_id = s.id
     LEFT JOIN core.breakdown_template bt ON bt.id = sb.template_id;

CREATE OR REPLACE FUNCTION ship_applicability_preview(
    p_ship_id uuid,
    p_effective_date date DEFAULT CURRENT_DATE
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_role text := private.active_role();
  v_eff_ts timestamptz := case
    when p_effective_date = current_date then now()
    else (p_effective_date + 1)::timestamptz - interval '1 microsecond'
  end;
  v_ct record;
  v_eval record;
  v_flag_ratified boolean;
  v_delegation_route text;
  v_decision text;
  v_reason text;
  v_expl text;
  v_items jsonb := '[]'::jsonb;
  v_input_snapshot jsonb;
begin
  if v_role = 'ext_user' then
    if not private.ext_can_read_ship(p_ship_id) then
      raise exception 'ship_not_found' using errcode = 'P0002';
    end if;
  else
    perform private.assert_role_in(array['int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance']);
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  v_input_snapshot := jsonb_build_object(
    'ship_id', v_ship.id,
    'imo_number', v_ship.imo_number,
    'flag_code', v_ship.flag_code,
    'type_iacs', v_ship.type_iacs,
    'type_mms', v_ship.type_mms,
    'gross_tonnage', v_ship.gross_tonnage,
    'deadweight', v_ship.deadweight,
    'length', v_ship.length,
    'keel_laid_date', v_ship.keel_laid_date,
    'delivery_date', v_ship.delivery_date,
    'is_international_voyage', v_ship.is_international_voyage,
    'is_commercial', v_ship.is_commercial,
    'is_inland_waterway', v_ship.is_inland_waterway,
    'max_passengers', v_ship.max_passengers,
    'certified_persons_count', v_ship.certified_persons_count,
    'has_ballast_water_tanks', v_ship.has_ballast_water_tanks,
    'is_self_propelled', v_ship.is_self_propelled,
    'propulsion_power_kw', v_ship.propulsion_power_kw,
    'effective_date', p_effective_date
  );

  for v_ct in
    select ct.code, ct.description, ct.convention_code, ct.flag_code as national_flag_code
      from core.certificate_type ct
     where ct.flag_code is null or ct.flag_code = v_ship.flag_code
     order by ct.code
  loop
    select * into v_eval from private.eval_ship_cert_applicability(v_ship.id, v_ct.code, p_effective_date);

    -- Layer 2: Flag convention ratification check (for statutory conventions)
    v_flag_ratified := true;
    if v_ct.convention_code is not null then
      select coalesce(bool_or(fca.party_status in ('party', 'territorial_extension')), false)
        into v_flag_ratified
        from core.flag_convention_applicability fca
       where fca.flag_code = v_ship.flag_code
         and fca.convention_code = v_ct.convention_code
         and fca.status = 'active'
         and fca.effective_period @> v_eff_ts;
      -- If no ratification table row exists at all for this flag/convention, treat as unverified/applicable
      if not exists (
        select 1 from core.flag_convention_applicability fca
         where fca.flag_code = v_ship.flag_code
           and fca.convention_code = v_ct.convention_code
           and fca.status = 'active'
      ) then
        v_flag_ratified := true;
      end if;
    end if;

    -- Layer 3: ADR-0041 RO Delegation route (strictly separate from convention applicability)
    if v_ct.code = 'CL' then
      v_delegation_route := 'class_society';
    else
      select case
               when fcm.full_term_auth = 'full' then 'full'
               when fcm.full_term_auth = 'case_by_case' or fcm.short_term_auth in ('full', 'case_by_case') then 'case_by_case'
               when fcm.full_term_auth = 'admin_only' then 'admin_only'
               else 'not_delegated'
             end
        into v_delegation_route
        from core.ro_delegation_instrument rdi
        join core.flag_cert_matrix fcm on fcm.instrument_id = rdi.id
       where rdi.flag_code = v_ship.flag_code
         and rdi.status = 'active'
         and rdi.effective_period @> v_eff_ts
         and fcm.cert_code = v_ct.code
       order by lower(rdi.effective_period) desc nulls last
       limit 1;
      v_delegation_route := coalesce(v_delegation_route, 'not_delegated');
    end if;

    v_decision := v_eval.decision;
    v_reason := v_eval.reason_code;
    v_expl := v_eval.explanation;

    if v_decision = 'REQUIRED' and not v_flag_ratified then
      v_decision := 'CONDITIONAL';
      v_reason := 'flag_not_party_to_convention';
      v_expl := 'Vessel meets technical thresholds, but Flag Administration has not ratified this convention (Statement of Compliance may be issued on request).';
    end if;

    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'targetKind', 'certificate',
      'targetCode', v_ct.code,
      'description', v_ct.description,
      'decision', v_decision,
      'delegationRoute', v_delegation_route,
      'reasonCode', v_reason,
      'explanation', v_expl,
      'clauseReference', v_eval.clause_reference,
      'missingInputs', v_eval.missing_inputs
    ));
  end loop;

  return jsonb_build_object(
    'shipId', v_ship.id,
    'effectiveDate', p_effective_date,
    'inputSnapshot', v_input_snapshot,
    'inputHash', md5(v_input_snapshot::text),
    'decisions', v_items
  );
end;
$$;

GRANT EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_is_self_propelled boolean) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_is_self_propelled boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_is_self_propelled boolean) TO int_surveyor;
