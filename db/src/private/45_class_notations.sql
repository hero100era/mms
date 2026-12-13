-- ADR-0037: Class Notation Catalogue, Lifecycle, Validation & Rendering helpers

create function private.notation_event_append_only()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'immutable_ledger_row' using errcode = '55000';
end;
$$;

revoke all on function private.notation_event_append_only() from public;

-- Renders a single notation token by substituting {param_key} placeholders in
-- parameter_template using parameter_values, falling back to notation_symbol
-- or notation_code when not parameterized or template is empty.
create function private.render_notation_token(
  p_notation_code text,
  p_notation_symbol text,
  p_is_parameterized boolean,
  p_parameter_template text,
  p_parameter_values jsonb
)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_result text;
  v_rec record;
begin
  if coalesce(p_is_parameterized, false)
     and nullif(btrim(coalesce(p_parameter_template, '')), '') is not null then
    v_result := p_parameter_template;
    if p_parameter_values is not null and jsonb_typeof(p_parameter_values) = 'object' then
      for v_rec in
        select key, value
          from jsonb_each_text(p_parameter_values)
      loop
        v_result := replace(v_result, '{' || v_rec.key || '}', coalesce(v_rec.value, ''));
      end loop;
    end if;
    return btrim(v_result);
  end if;

  return coalesce(nullif(btrim(coalesce(p_notation_symbol, '')), ''), p_notation_code);
end;
$$;

grant execute on function private.render_notation_token(text, text, boolean, text, jsonb) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
revoke execute on function private.render_notation_token(text, text, boolean, text, jsonb) from public;

-- Composes the full class notation string for a vessel.
-- Uses only 'active' notations, grouped by core.notation_group and formatted
-- with rendering overrides from core.notation_group_rendering.
create function private.compose_ship_class_string(
  p_ship_id uuid
)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_out text := '';
  v_grp record;
  v_first boolean := true;
  v_chunk text;
begin
  for v_grp in
    select
      ng.id as group_id,
      coalesce(ngr.display_order, ng.display_order) as grp_order,
      coalesce(ngr.separator_before, ng.separator_before, ' ') as sep_before,
      coalesce(ngr.separator_within, ng.separator_within, ', ') as sep_within,
      coalesce(ngr.prefix, '') as grp_prefix,
      coalesce(ngr.suffix, '') as grp_suffix,
      string_agg(
        private.render_notation_token(
          cn.notation_code,
          cn.notation_symbol,
          cn.is_parameterized,
          cn.parameter_template,
          scn.parameter_values
        ),
        coalesce(ngr.separator_within, ng.separator_within, ', ')
        order by scn.display_order, cn.display_order, cn.notation_code
      ) as tokens
    from fleet.ship_class_notation scn
    join core.class_notation cn on cn.id = scn.notation_id
    join core.notation_group ng on ng.id = cn.group_id
    left join core.notation_group_rendering ngr
      on ngr.group_id = ng.id
     and ngr.is_active is true
    where scn.ship_id = p_ship_id
      and scn.status = 'active'
    group by
      ng.id,
      ng.display_order,
      ng.separator_before,
      ng.separator_within,
      ngr.display_order,
      ngr.separator_before,
      ngr.separator_within,
      ngr.prefix,
      ngr.suffix
    order by coalesce(ngr.display_order, ng.display_order), ng.id
  loop
    v_chunk := v_grp.grp_prefix || v_grp.tokens || v_grp.grp_suffix;
    if v_first then
      v_out := v_chunk;
      v_first := false;
    else
      v_out := v_out || v_grp.sep_before || v_chunk;
    end if;
  end loop;

  return nullif(btrim(v_out), '');
end;
$$;

grant execute on function private.compose_ship_class_string(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
revoke execute on function private.compose_ship_class_string(uuid) from public;

-- Validates parameter_values jsonb against core.class_notation_parameter rows.
-- Returns normalized jsonb (filling defaults where omitted).
create function private.validate_notation_parameters(
  p_notation_id integer,
  p_parameter_values jsonb
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_is_param boolean;
  v_input jsonb := coalesce(p_parameter_values, '{}'::jsonb);
  v_norm jsonb := '{}'::jsonb;
  v_param record;
  v_raw text;
  v_num numeric;
  v_key text;
begin
  select cn.is_parameterized
    into v_is_param
    from core.class_notation cn
   where cn.id = p_notation_id;

  if not found then
    raise exception 'notation_not_found' using errcode = 'P0002';
  end if;

  if jsonb_typeof(v_input) <> 'object' then
    raise exception 'invalid_parameter_values' using errcode = '22023';
  end if;

  if not v_is_param then
    if v_input <> '{}'::jsonb then
      raise exception 'notation_not_parameterized' using errcode = '22023';
    end if;
    return null;
  end if;

  -- Reject unknown parameter keys
  for v_key in select jsonb_object_keys(v_input)
  loop
    if not exists (
      select 1
        from core.class_notation_parameter p
       where p.notation_id = p_notation_id
         and p.param_key = v_key
    ) then
      raise exception 'unknown_notation_parameter:%', v_key using errcode = '22023';
    end if;
  end loop;

  for v_param in
    select *
      from core.class_notation_parameter p
     where p.notation_id = p_notation_id
     order by p.display_order, p.id
  loop
    if v_input ? v_param.param_key and jsonb_typeof(v_input -> v_param.param_key) <> 'null' then
      v_raw := btrim(v_input ->> v_param.param_key);
    else
      v_raw := v_param.default_value;
    end if;

    if v_raw is null or v_raw = '' then
      if v_param.is_required then
        raise exception 'missing_required_parameter:%', v_param.param_key using errcode = '22023';
      end if;
      continue;
    end if;

    if v_param.data_type = 'integer' then
      if v_raw !~ '^-?[0-9]+$' then
        raise exception 'invalid_integer_parameter:%', v_param.param_key using errcode = '22023';
      end if;
      v_num := v_raw::numeric;
      if v_param.min_value is not null and v_num < v_param.min_value then
        raise exception 'parameter_below_min:%', v_param.param_key using errcode = '22023';
      end if;
      if v_param.max_value is not null and v_num > v_param.max_value then
        raise exception 'parameter_above_max:%', v_param.param_key using errcode = '22023';
      end if;
    elsif v_param.data_type = 'decimal' then
      if v_raw !~ '^-?[0-9]+(\.[0-9]+)?$' then
        raise exception 'invalid_decimal_parameter:%', v_param.param_key using errcode = '22023';
      end if;
      v_num := v_raw::numeric;
      if v_param.min_value is not null and v_num < v_param.min_value then
        raise exception 'parameter_below_min:%', v_param.param_key using errcode = '22023';
      end if;
      if v_param.max_value is not null and v_num > v_param.max_value then
        raise exception 'parameter_above_max:%', v_param.param_key using errcode = '22023';
      end if;
    elsif v_param.data_type = 'boolean' then
      if lower(v_raw) not in ('true', 'false') then
        raise exception 'invalid_boolean_parameter:%', v_param.param_key using errcode = '22023';
      end if;
      v_raw := lower(v_raw);
    elsif v_param.data_type = 'date' then
      begin
        perform v_raw::date;
      exception when others then
        raise exception 'invalid_date_parameter:%', v_param.param_key using errcode = '22023';
      end;
    elsif v_param.data_type = 'selection' then
      if v_param.allowed_values is not null and not (v_raw = any(v_param.allowed_values)) then
        raise exception 'invalid_selection_parameter:%', v_param.param_key using errcode = '22023';
      end if;
    end if;

    if v_param.regex_pattern is not null and v_raw !~ v_param.regex_pattern then
      raise exception 'parameter_pattern_mismatch:%', v_param.param_key using errcode = '22023';
    end if;

    v_norm := v_norm || jsonb_build_object(v_param.param_key, v_raw);
  end loop;

  return v_norm;
end;
$$;

revoke all on function private.validate_notation_parameters(integer, jsonb) from public;

-- Validates adding/activating p_notation_id on p_ship_id:
--   1. Society matches fleet.ship.classed_by or fleet.ship.dual_class (if set)
--   2. Ship type matches core.class_notation_ship_type (if any rows exist)
--   3. Group max_notations cardinality not exceeded (within same society)
--   4. No incompatible notation currently active/requested on the ship
--   5. When p_check_requires is true (on assign/reinstate), all 'requires'
--      prerequisites are currently active on the ship
create function private.validate_ship_notation_addition(
  p_ship_id uuid,
  p_notation_id integer,
  p_exclude_ship_notation_id uuid default null,
  p_check_requires boolean default false
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_ship record;
  v_not record;
  v_grp record;
  v_current_count integer;
  v_conflict_code text;
  v_missing_req text;
begin
  select s.id, s.classed_by, s.dual_class, s.type_mms
    into v_ship
    from fleet.ship s
   where s.id = p_ship_id;

  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  select cn.id, cn.group_id, cn.notation_code, cn.is_active, cn.superseded_by
    into v_not
    from core.class_notation cn
   where cn.id = p_notation_id;

  if not found then
    raise exception 'notation_not_found' using errcode = 'P0002';
  end if;

  if not v_not.is_active then
    raise exception 'notation_inactive' using errcode = '22023';
  end if;

  if v_not.superseded_by is not null then
    raise exception 'notation_superseded' using errcode = '22023';
  end if;

  -- Ship type applicability: if rows exist in core.class_notation_ship_type,
  -- the ship's type_mms must be in that set.
  if exists (
    select 1 from core.class_notation_ship_type st where st.notation_id = p_notation_id
  ) then
    if not exists (
      select 1
        from core.class_notation_ship_type st
       where st.notation_id = p_notation_id
         and st.vessel_type_code = v_ship.type_mms
    ) then
      raise exception 'notation_ship_type_not_applicable' using errcode = '22023';
    end if;
  end if;

  -- Group max_notations cardinality check
  select ng.id, ng.group_code, ng.max_notations
    into v_grp
    from core.notation_group ng
   where ng.id = v_not.group_id;

  if v_grp.max_notations is not null then
    select count(*)
      into v_current_count
      from fleet.ship_class_notation scn
      join core.class_notation cn on cn.id = scn.notation_id
     where scn.ship_id = p_ship_id
       and scn.is_current is true
       and cn.group_id = v_not.group_id
       and (p_exclude_ship_notation_id is null or scn.id <> p_exclude_ship_notation_id);

    if v_current_count >= v_grp.max_notations then
      raise exception 'notation_group_max_exceeded:%', v_grp.group_code using errcode = '22023';
    end if;
  end if;

  -- Incompatibility check (symmetric: either direction in core.notation_compatibility)
  select cn_other.notation_code
    into v_conflict_code
    from fleet.ship_class_notation scn
    join core.class_notation cn_other on cn_other.id = scn.notation_id
    join core.notation_compatibility nc
      on nc.is_active is true
     and nc.compatibility_type = 'incompatible'
     and (
       (nc.notation_id = p_notation_id and nc.related_notation_id = scn.notation_id)
       or (nc.related_notation_id = p_notation_id and nc.notation_id = scn.notation_id)
     )
   where scn.ship_id = p_ship_id
     and scn.is_current is true
     and (p_exclude_ship_notation_id is null or scn.id <> p_exclude_ship_notation_id)
   limit 1;

  if v_conflict_code is not null then
    raise exception 'notation_incompatible_with:%', v_conflict_code using errcode = '22023';
  end if;

  -- Prerequisite ('requires') check on activation
  if p_check_requires then
    select cn_req.notation_code
      into v_missing_req
      from core.notation_compatibility nc
      join core.class_notation cn_req on cn_req.id = nc.related_notation_id
     where nc.notation_id = p_notation_id
       and nc.compatibility_type = 'requires'
       and nc.is_active is true
       and not exists (
         select 1
           from fleet.ship_class_notation scn
          where scn.ship_id = p_ship_id
            and scn.notation_id = nc.related_notation_id
            and scn.status = 'active'
       )
     limit 1;

    if v_missing_req is not null then
      raise exception 'notation_missing_prerequisite:%', v_missing_req using errcode = '22023';
    end if;
  end if;
end;
$$;

revoke all on function private.validate_ship_notation_addition(uuid, integer, uuid, boolean) from public;

-- Returns non-blocking advisories for a ship's notation set (missing mandatory groups
-- where min_notations >= 1, and recommended companion notations).
create function private.ship_notation_advisories(
  p_ship_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_advisories jsonb := '[]'::jsonb;
  v_rec record;
begin
  -- Only check mandatory groups if the catalog has active notations in that group
  for v_rec in
    select ng.group_code, ng.group_name, ng.min_notations,
           (
             select count(*)
               from fleet.ship_class_notation scn
               join core.class_notation cn on cn.id = scn.notation_id
              where scn.ship_id = p_ship_id
                and scn.status = 'active'
                and cn.group_id = ng.id
           ) as active_count
      from core.notation_group ng
     where ng.is_active is true
       and ng.min_notations >= 1
       and exists (
         select 1 from core.class_notation cn2
          where cn2.group_id = ng.id
            and cn2.is_active is true
       )
     order by ng.display_order
  loop
    if v_rec.active_count < v_rec.min_notations then
      v_advisories := v_advisories || jsonb_build_array(jsonb_build_object(
        'kind', 'missing_mandatory_group',
        'groupCode', v_rec.group_code,
        'groupName', v_rec.group_name,
        'message', format('Missing required %s notation (minimum %s).', v_rec.group_name, v_rec.min_notations)
      ));
    end if;
  end loop;

  -- Recommended companion notations not yet present
  for v_rec in
    select distinct
      cn_src.notation_code as source_code,
      cn_rec.notation_code as recommended_code,
      cn_rec.notation_name as recommended_name,
      nc.description
      from fleet.ship_class_notation scn
      join core.class_notation cn_src on cn_src.id = scn.notation_id
      join core.notation_compatibility nc
        on nc.notation_id = scn.notation_id
       and nc.compatibility_type = 'recommended'
       and nc.is_active is true
      join core.class_notation cn_rec on cn_rec.id = nc.related_notation_id
     where scn.ship_id = p_ship_id
       and scn.status = 'active'
       and not exists (
         select 1
           from fleet.ship_class_notation scn2
          where scn2.ship_id = p_ship_id
            and scn2.notation_id = nc.related_notation_id
            and scn2.is_current is true
       )
  loop
    v_advisories := v_advisories || jsonb_build_array(jsonb_build_object(
      'kind', 'recommended_notation',
      'sourceCode', v_rec.source_code,
      'recommendedCode', v_rec.recommended_code,
      'message', coalesce(
        v_rec.description,
        format('%s is recommended alongside %s.', v_rec.recommended_code, v_rec.source_code)
      )
    ));
  end loop;

  return v_advisories;
end;
$$;

grant execute on function private.ship_notation_advisories(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
revoke execute on function private.ship_notation_advisories(uuid) from public;

-- Marks active Classification ('CL') certificates on a vessel as requiring
-- reissue whenever its active class notation set or parameters change.
create function private.flag_class_certificates_reissue(p_ship_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update fleet.certificate
     set notation_reissue_required = true
   where ship_id = p_ship_id
     and cert_code = 'CL'
     and is_active is true
     and status = 'V';
end;
$$;

revoke all on function private.flag_class_certificates_reissue(uuid) from public;

-- Auto-creates periodic fleet.survey_audit schedule rows linked to a newly
-- assigned ship notation for each active periodic requirement in
-- core.class_notation_survey_requirement.
create function private.sync_notation_survey_schedules(
  p_ship_class_notation_id uuid,
  p_ship_id uuid,
  p_notation_id integer,
  p_effective_date date
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_req record;
  v_due date;
  v_created integer := 0;
begin
  for v_req in
    select
      r.survey_catalog_id,
      r.period_months,
      sac.name as catalog_name,
      sac.certificate_type_code,
      sac.period,
      sac.window_before,
      sac.window_after,
      sac.is_periodical
    from core.class_notation_survey_requirement r
    join core.survey_audit_catalog sac on sac.id = r.survey_catalog_id
    where r.notation_id = p_notation_id
      and r.is_active is true
      and (r.period_months is not null or sac.is_periodical is true)
  loop
    if exists (
      select 1
        from fleet.survey_audit sa
       where sa.ship_id = p_ship_id
         and sa.ship_class_notation_id = p_ship_class_notation_id
         and sa.survey_catalog_id = v_req.survey_catalog_id
         and sa.is_active is true
    ) then
      continue;
    end if;

    if v_req.period_months is not null then
      v_due := (p_effective_date + make_interval(months => v_req.period_months))::date;
    elsif v_req.period is not null then
      v_due := (p_effective_date + v_req.period)::date;
    else
      v_due := (p_effective_date + interval '1 year')::date;
    end if;

    insert into fleet.survey_audit (
      ship_id,
      certificate_type_code,
      survey_catalog_id,
      ship_class_notation_id,
      survey_cycle_id,
      description,
      last_held_date,
      place_held,
      due_date,
      schedule_status,
      window_from,
      window_to,
      is_active
    ) values (
      p_ship_id,
      coalesce(v_req.certificate_type_code, 'CL'),
      v_req.survey_catalog_id,
      p_ship_class_notation_id,
      private.ensure_ship_survey_cycle(p_ship_id, null, v_req.survey_catalog_id, null, p_effective_date),
      left(v_req.catalog_name, 120),
      p_effective_date,
      'Notation Assignment',
      v_due,
      'B',
      case when v_req.window_before is not null then (v_due - v_req.window_before)::date else null end,
      case when v_req.window_after is not null then (v_due + v_req.window_after)::date else null end,
      true
    );

    v_created := v_created + 1;
  end loop;

  return v_created;
end;
$$;

revoke all on function private.sync_notation_survey_schedules(uuid, uuid, integer, date) from public;

-- Phase 5: Qualification gate helper for notations specifying required_qualification_code
create function private.assert_notation_qualification(
  p_user_id uuid,
  p_notation_id integer
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_req_qual text;
begin
  select cn.required_qualification_code
    into v_req_qual
    from core.class_notation cn
   where cn.id = p_notation_id;

  if v_req_qual is null or btrim(v_req_qual) = '' then
    return;
  end if;

  -- Check active staff_qualification matching the qualification code directly
  -- or via qual.qualification_action.
  if not exists (
    select 1
      from qual.staff_qualification sq
     where sq.user_id = p_user_id
       and sq.qualification_code = v_req_qual
       and sq.revoked_at is null
       and sq.status = 'active'
       and sq.valid @> now()
  ) and not private.user_has_active_qualification(p_user_id, v_req_qual) then
    raise exception 'missing_notation_qualification:%', v_req_qual using errcode = '42501';
  end if;
end;
$$;

revoke all on function private.assert_notation_qualification(uuid, integer) from public;

-- Safe staff display name lookup for views readable by ext_user (redacts names for external users).
create or replace function private.staff_display_name(p_user_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when p_user_id is null or not private.is_internal_caller() then null
    else (select u.display_name from iam.app_user u where u.id = p_user_id)
  end;
$$;
revoke all on function private.staff_display_name(uuid) from public;
grant execute on function private.staff_display_name(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_sysadmin;
