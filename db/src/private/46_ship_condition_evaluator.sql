-- ============================================================================
-- Unified Ship Applicability Condition Engine
-- Shared by:
--   1. Certificate Applicability (ADR-0046, core.certificate_type_applicability_condition)
--   2. Retroactive Requirements  (ADR-0043, core.retroactive_requirement_condition)
--   3. Checklist Sections        (ADR-0040, core.checklist_section_condition)
--   4. Checklist Items           (ADR-0040, core.checklist_item_condition)
--   5. Class Admission Standing  (core.class_admission_standing_rule_condition)
--
-- Canonical 32-type condition catalog + Kleene 3-valued predicate evaluator
-- (state in 'TRUE', 'FALSE', 'UNKNOWN'; missing_field populated on 'UNKNOWN').
-- ============================================================================

create function private.validate_condition_definition(
  p_condition_type text,
  p_condition_operator text,
  p_condition_value text
)
returns void
language plpgsql
immutable
set search_path = ''
as $$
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

revoke all on function private.validate_condition_definition(text, text, text) from public;

create function private.evaluate_ship_condition(
  p_ship_id uuid,
  p_condition_type text,
  p_condition_operator text,
  p_condition_value text,
  p_effective_date date default current_date,
  p_target_flag_code text default null
)
returns table (
  state text,
  missing_field text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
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
    -- 1. Vessel identity & flag (multi-type aware: primary + additional ship types)
    when 'vessel_type_iacs' then
      if coalesce(array_length(private.ship_all_types_iacs(p_ship.id), 1), 0) = 0 then
        return query select 'UNKNOWN'::text, 'type_iacs'::text;
        return;
      end if;
      v_match := private.ship_all_types_iacs(p_ship.id) && v_vals;
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'vessel_type_mms' then
      if coalesce(array_length(private.ship_all_types_mms(p_ship.id), 1), 0) = 0 then
        return query select 'UNKNOWN'::text, 'type_mms'::text;
        return;
      end if;
      v_match := private.ship_all_types_mms(p_ship.id) && v_vals;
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

revoke all on function private.evaluate_ship_condition(uuid, text, text, text, date, text) from public;
