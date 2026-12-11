-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION assert_notation_qualification(
    p_user_id uuid,
    p_notation_id integer
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION flag_class_certificates_reissue(
    p_ship_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  update fleet.certificate
     set notation_reissue_required = true
   where ship_id = p_ship_id
     and cert_code = 'CL'
     and is_active is true
     and status = 'V';
end;
$$;

CREATE OR REPLACE FUNCTION notation_event_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  raise exception 'immutable_ledger_row' using errcode = '55000';
end;
$$;

CREATE OR REPLACE FUNCTION render_notation_token(
    p_notation_code text,
    p_notation_symbol text,
    p_is_parameterized boolean,
    p_parameter_template text,
    p_parameter_values jsonb
)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION compose_ship_class_string(
    p_ship_id uuid
)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION ship_notation_advisories(
    p_ship_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION staff_display_name(
    p_user_id uuid
)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when p_user_id is null or not private.is_internal_caller() then null
    else (select u.display_name from iam.app_user u where u.id = p_user_id)
  end;
$$;

CREATE OR REPLACE FUNCTION sync_notation_survey_schedules(
    p_ship_class_notation_id uuid,
    p_ship_id uuid,
    p_notation_id integer,
    p_effective_date date
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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
      description,
      last_held_date,
      place_held,
      next_due_date,
      schedule_status,
      range_from_date,
      range_to_date,
      is_active
    ) values (
      p_ship_id,
      coalesce(v_req.certificate_type_code, 'CL'),
      v_req.survey_catalog_id,
      p_ship_class_notation_id,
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

CREATE OR REPLACE FUNCTION validate_notation_parameters(
    p_notation_id integer,
    p_parameter_values jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION validate_ship_notation_addition(
    p_ship_id uuid,
    p_notation_id integer,
    p_exclude_ship_notation_id uuid DEFAULT NULL,
    p_check_requires boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

REVOKE EXECUTE ON FUNCTION assert_notation_qualification(p_user_id uuid, p_notation_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_class_certificates_reissue(p_ship_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION notation_event_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION sync_notation_survey_schedules(p_ship_class_notation_id uuid, p_ship_id uuid, p_notation_id integer, p_effective_date date) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION validate_notation_parameters(p_notation_id integer, p_parameter_values jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION validate_ship_notation_addition(p_ship_id uuid, p_notation_id integer, p_exclude_ship_notation_id uuid, p_check_requires boolean) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO ext_user;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_auditor;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_compliance;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_coordinator;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_finance;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_hr;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_manager;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_surveyor;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_training;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) TO int_viewer;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

REVOKE SELECT ON TABLE society_group_rendering FROM ext_user;

REVOKE SELECT ON TABLE society_group_rendering FROM int_auditor;

REVOKE SELECT ON TABLE society_group_rendering FROM int_compliance;

REVOKE SELECT ON TABLE society_group_rendering FROM int_coordinator;

REVOKE SELECT ON TABLE society_group_rendering FROM int_finance;

REVOKE SELECT ON TABLE society_group_rendering FROM int_hr;

REVOKE SELECT ON TABLE society_group_rendering FROM int_manager;

REVOKE SELECT ON TABLE society_group_rendering FROM int_surveyor;

REVOKE SELECT ON TABLE society_group_rendering FROM int_sysadmin;

REVOKE SELECT ON TABLE society_group_rendering FROM int_training;

REVOKE SELECT ON TABLE society_group_rendering FROM int_viewer;

DROP TABLE IF EXISTS society_group_rendering CASCADE;

DROP TYPE IF EXISTS notation_status_enum RESTRICT;

CREATE TABLE IF NOT EXISTS class_notation_parameter (
    id integer GENERATED ALWAYS AS IDENTITY,
    notation_id integer NOT NULL,
    param_key varchar(60) NOT NULL,
    label varchar(120) NOT NULL,
    data_type data_type_enum DEFAULT 'text'::data_type_enum NOT NULL,
    unit varchar(30),
    allowed_values text[],
    min_value numeric,
    max_value numeric,
    regex_pattern varchar(200),
    is_required boolean DEFAULT true NOT NULL,
    default_value text,
    display_order integer DEFAULT 0 NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT class_notation_parameter_pkey PRIMARY KEY (id),
    CONSTRAINT uq_class_notation_param UNIQUE (notation_id, param_key),
    CONSTRAINT class_notation_parameter_notation_id_fkey FOREIGN KEY (notation_id) REFERENCES class_notation (id) ON DELETE CASCADE,
    CONSTRAINT chk_class_notation_param_range CHECK (min_value IS NULL OR max_value IS NULL OR max_value >= min_value)
);

CREATE INDEX IF NOT EXISTS class_notation_param_notation_ix ON class_notation_parameter (notation_id);

ALTER TABLE class_notation_parameter ENABLE ROW LEVEL SECURITY;

CREATE POLICY class_notation_parameter_read ON class_notation_parameter FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS class_notation_ship_type (
    notation_id integer,
    vessel_type_code varchar(2),
    CONSTRAINT class_notation_ship_type_pk PRIMARY KEY (notation_id, vessel_type_code),
    CONSTRAINT class_notation_ship_type_notation_id_fkey FOREIGN KEY (notation_id) REFERENCES class_notation (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS class_notation_ship_type_vt_ix ON class_notation_ship_type (vessel_type_code);

ALTER TABLE class_notation_ship_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY class_notation_ship_type_read ON class_notation_ship_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS class_notation_survey_requirement (
    id integer GENERATED ALWAYS AS IDENTITY,
    notation_id integer NOT NULL,
    survey_catalog_id integer NOT NULL,
    is_prerequisite_for_assignment boolean DEFAULT false NOT NULL,
    period_months integer,
    remarks text,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT class_notation_survey_requirement_pkey PRIMARY KEY (id),
    CONSTRAINT uq_class_notation_survey_req UNIQUE (notation_id, survey_catalog_id),
    CONSTRAINT class_notation_survey_requirement_notation_id_fkey FOREIGN KEY (notation_id) REFERENCES class_notation (id) ON DELETE CASCADE,
    CONSTRAINT chk_class_notation_survey_period CHECK (period_months IS NULL OR period_months > 0)
);

CREATE INDEX IF NOT EXISTS class_notation_survey_req_catalog_ix ON class_notation_survey_requirement (survey_catalog_id);

CREATE INDEX IF NOT EXISTS class_notation_survey_req_notation_ix ON class_notation_survey_requirement (notation_id);

ALTER TABLE class_notation_survey_requirement ENABLE ROW LEVEL SECURITY;

CREATE POLICY class_notation_survey_requirement_read ON class_notation_survey_requirement FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS notation_group_rendering (
    id integer GENERATED ALWAYS AS IDENTITY,
    group_id integer NOT NULL,
    separator_before varchar(20),
    separator_within varchar(10),
    prefix varchar(20),
    suffix varchar(20),
    display_order integer NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT notation_group_rendering_pkey PRIMARY KEY (id),
    CONSTRAINT uq_notation_group_render UNIQUE (group_id),
    CONSTRAINT notation_group_rendering_group_id_fkey FOREIGN KEY (group_id) REFERENCES notation_group (id)
);

CREATE INDEX IF NOT EXISTS notation_group_rendering_group_ix ON notation_group_rendering (group_id);

ALTER TABLE notation_group_rendering ENABLE ROW LEVEL SECURITY;

CREATE POLICY notation_group_rendering_read ON notation_group_rendering FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS notation_status_reason (
    code varchar(40),
    applies_to text NOT NULL,
    label varchar(160) NOT NULL,
    description text,
    is_active boolean DEFAULT true NOT NULL,
    display_order integer DEFAULT 0 NOT NULL,
    CONSTRAINT notation_status_reason_pkey PRIMARY KEY (code),
    CONSTRAINT chk_notation_status_reason_applies CHECK (applies_to IN ('suspend'::text, 'withdraw'::text, 'reinstate'::text, 'cancel'::text, 'amend'::text, 'supersede'::text))
);

ALTER TABLE notation_status_reason ENABLE ROW LEVEL SECURITY;

CREATE POLICY notation_status_reason_read ON notation_status_reason FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE class_notation_ship_type
ADD CONSTRAINT class_notation_ship_type_vessel_type_code_fkey FOREIGN KEY (vessel_type_code) REFERENCES vessel_type_mms (code);

ALTER TABLE class_notation_survey_requirement
ADD CONSTRAINT class_notation_survey_requirement_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES survey_audit_catalog (id);

CREATE OR REPLACE TRIGGER class_notation_param_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON class_notation_parameter
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER class_notation_ship_type_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON class_notation_ship_type
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER class_notation_survey_req_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON class_notation_survey_requirement
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER notation_group_rendering_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON notation_group_rendering
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER notation_status_reason_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON notation_status_reason
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

ALTER TABLE class_notation DROP COLUMN society_code;

ALTER TABLE class_notation DROP COLUMN allowed_parameters;

ALTER TABLE class_notation DROP COLUMN applicable_ship_types;

ALTER TABLE class_notation ADD COLUMN rule_reference varchar(200);

ALTER TABLE class_notation ADD COLUMN rule_edition date;

ALTER TABLE class_notation ADD COLUMN requires_design_review boolean DEFAULT false NOT NULL;

ALTER TABLE class_notation ADD COLUMN requires_assignment_survey boolean DEFAULT true NOT NULL;

ALTER TABLE class_notation ADD COLUMN required_qualification_code varchar(60);

ALTER TABLE class_notation ADD COLUMN created_by uuid;

ALTER TABLE class_notation ADD COLUMN updated_by uuid;

ALTER TABLE class_notation ADD COLUMN row_version integer DEFAULT 1 NOT NULL;

ALTER TABLE core.class_notation ADD CONSTRAINT class_notation_group_id_not_null NOT NULL group_id NOT VALID;

ALTER TABLE core.class_notation VALIDATE CONSTRAINT class_notation_group_id_not_null;

ALTER TABLE core.class_notation ADD CONSTRAINT class_notation_created_at_not_null NOT NULL created_at NOT VALID;

ALTER TABLE core.class_notation VALIDATE CONSTRAINT class_notation_created_at_not_null;

ALTER TABLE class_notation ALTER COLUMN created_at SET DEFAULT now();

ALTER TABLE core.class_notation ADD CONSTRAINT class_notation_updated_at_not_null NOT NULL updated_at NOT VALID;

ALTER TABLE core.class_notation VALIDATE CONSTRAINT class_notation_updated_at_not_null;

ALTER TABLE class_notation ALTER COLUMN updated_at SET DEFAULT now();

ALTER TABLE class_notation
ADD CONSTRAINT uq_class_notation_code UNIQUE (notation_code);

CREATE OR REPLACE TRIGGER class_notation_stamp
    BEFORE INSERT OR UPDATE ON class_notation
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

DROP INDEX IF EXISTS class_notation_society_ix;

ALTER TABLE class_status ADD COLUMN suspends_notations boolean DEFAULT false NOT NULL;

CREATE OR REPLACE TRIGGER notation_compat_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON notation_compatibility
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER notation_group_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON notation_group
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

GRANT SELECT ON TABLE class_notation_parameter TO ext_user;

GRANT SELECT ON TABLE class_notation_parameter TO int_auditor;

GRANT SELECT ON TABLE class_notation_parameter TO int_compliance;

GRANT SELECT ON TABLE class_notation_parameter TO int_coordinator;

GRANT SELECT ON TABLE class_notation_parameter TO int_finance;

GRANT SELECT ON TABLE class_notation_parameter TO int_hr;

GRANT SELECT ON TABLE class_notation_parameter TO int_manager;

GRANT SELECT ON TABLE class_notation_parameter TO int_surveyor;

GRANT SELECT ON TABLE class_notation_parameter TO int_sysadmin;

GRANT SELECT ON TABLE class_notation_parameter TO int_training;

GRANT SELECT ON TABLE class_notation_parameter TO int_viewer;

GRANT SELECT ON TABLE class_notation_ship_type TO ext_user;

GRANT SELECT ON TABLE class_notation_ship_type TO int_auditor;

GRANT SELECT ON TABLE class_notation_ship_type TO int_compliance;

GRANT SELECT ON TABLE class_notation_ship_type TO int_coordinator;

GRANT SELECT ON TABLE class_notation_ship_type TO int_finance;

GRANT SELECT ON TABLE class_notation_ship_type TO int_hr;

GRANT SELECT ON TABLE class_notation_ship_type TO int_manager;

GRANT SELECT ON TABLE class_notation_ship_type TO int_surveyor;

GRANT SELECT ON TABLE class_notation_ship_type TO int_sysadmin;

GRANT SELECT ON TABLE class_notation_ship_type TO int_training;

GRANT SELECT ON TABLE class_notation_ship_type TO int_viewer;

GRANT SELECT ON TABLE class_notation_survey_requirement TO ext_user;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_auditor;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_compliance;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_coordinator;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_finance;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_hr;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_manager;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_surveyor;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_sysadmin;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_training;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_viewer;

GRANT SELECT ON TABLE notation_group_rendering TO ext_user;

GRANT SELECT ON TABLE notation_group_rendering TO int_auditor;

GRANT SELECT ON TABLE notation_group_rendering TO int_compliance;

GRANT SELECT ON TABLE notation_group_rendering TO int_coordinator;

GRANT SELECT ON TABLE notation_group_rendering TO int_finance;

GRANT SELECT ON TABLE notation_group_rendering TO int_hr;

GRANT SELECT ON TABLE notation_group_rendering TO int_manager;

GRANT SELECT ON TABLE notation_group_rendering TO int_surveyor;

GRANT SELECT ON TABLE notation_group_rendering TO int_sysadmin;

GRANT SELECT ON TABLE notation_group_rendering TO int_training;

GRANT SELECT ON TABLE notation_group_rendering TO int_viewer;

GRANT SELECT ON TABLE notation_status_reason TO ext_user;

GRANT SELECT ON TABLE notation_status_reason TO int_auditor;

GRANT SELECT ON TABLE notation_status_reason TO int_compliance;

GRANT SELECT ON TABLE notation_status_reason TO int_coordinator;

GRANT SELECT ON TABLE notation_status_reason TO int_finance;

GRANT SELECT ON TABLE notation_status_reason TO int_hr;

GRANT SELECT ON TABLE notation_status_reason TO int_manager;

GRANT SELECT ON TABLE notation_status_reason TO int_surveyor;

GRANT SELECT ON TABLE notation_status_reason TO int_sysadmin;

GRANT SELECT ON TABLE notation_status_reason TO int_training;

GRANT SELECT ON TABLE notation_status_reason TO int_viewer;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

CREATE TABLE IF NOT EXISTS ship_class_notation_event (
    id uuid DEFAULT uuidv7(),
    ship_class_notation_id uuid NOT NULL,
    ship_id uuid NOT NULL,
    event_type text NOT NULL,
    from_status text,
    to_status text NOT NULL,
    effective_date date NOT NULL,
    reason_code varchar(40),
    reason_text text,
    internal_note text,
    parameter_values_before jsonb,
    parameter_values_after jsonb,
    approval_reference varchar(200),
    survey_request_id uuid,
    job_id uuid,
    finding_id uuid,
    actor_id uuid NOT NULL,
    occurred_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT ship_class_notation_event_pk PRIMARY KEY (id),
    CONSTRAINT ship_class_notation_event_scn_fk FOREIGN KEY (ship_class_notation_id) REFERENCES ship_class_notation (id) ON DELETE RESTRICT,
    CONSTRAINT ship_class_notation_event_type_ck CHECK (event_type IN ('requested'::text, 'assigned'::text, 'suspended'::text, 'reinstated'::text, 'withdrawn'::text, 'cancelled'::text, 'amended'::text, 'superseded'::text))
);

CREATE INDEX IF NOT EXISTS ship_class_notation_event_actor_ix ON ship_class_notation_event (actor_id);

CREATE INDEX IF NOT EXISTS ship_class_notation_event_finding_ix ON ship_class_notation_event (finding_id);

CREATE INDEX IF NOT EXISTS ship_class_notation_event_reason_ix ON ship_class_notation_event (reason_code);

CREATE INDEX IF NOT EXISTS ship_class_notation_event_scn_ix ON ship_class_notation_event (ship_class_notation_id, occurred_at DESC);

CREATE INDEX IF NOT EXISTS ship_class_notation_event_ship_ix ON ship_class_notation_event (ship_id, occurred_at DESC);

ALTER TABLE ship_class_notation_event ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_class_notation_event_ext_read ON ship_class_notation_event FOR SELECT TO ext_user USING ((event_type = ANY (ARRAY['assigned', 'suspended', 'reinstated', 'withdrawn', 'amended', 'superseded'])) AND (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = ship_class_notation_event.ship_id) AND (sp.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) AND (sp.valid @> now())))));

CREATE POLICY ship_class_notation_event_staff_read ON ship_class_notation_event FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE ship_class_notation_event
ADD CONSTRAINT ship_class_notation_event_actor_fk FOREIGN KEY (actor_id) REFERENCES iam.app_user (id);

ALTER TABLE ship_class_notation_event
ADD CONSTRAINT ship_class_notation_event_finding_fk FOREIGN KEY (finding_id) REFERENCES finding_comment (id) ON DELETE SET NULL;

ALTER TABLE ship_class_notation_event
ADD CONSTRAINT ship_class_notation_event_reason_fk FOREIGN KEY (reason_code) REFERENCES core.notation_status_reason (code);

ALTER TABLE ship_class_notation_event
ADD CONSTRAINT ship_class_notation_event_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE RESTRICT;

CREATE OR REPLACE TRIGGER ship_class_notation_event_append_only
    BEFORE UPDATE OR DELETE ON ship_class_notation_event
    FOR EACH ROW
    EXECUTE FUNCTION private.notation_event_append_only();

ALTER TABLE certificate ADD COLUMN class_notation_text text;

ALTER TABLE certificate ADD COLUMN notation_reissue_required boolean DEFAULT false NOT NULL;

ALTER TABLE ship_class_notation DROP COLUMN society_code;

ALTER TABLE ship_class_notation DROP COLUMN group_id;

ALTER TABLE ship_class_notation DROP COLUMN suspended_date;

ALTER TABLE ship_class_notation DROP COLUMN withdrawn_date;

ALTER TABLE ship_class_notation DROP COLUMN reinstated_date;

ALTER TABLE ship_class_notation DROP COLUMN resolved_notation;

ALTER TABLE ship_class_notation DROP COLUMN last_survey_date;

ALTER TABLE ship_class_notation DROP COLUMN next_survey_due;

ALTER TABLE ship_class_notation DROP COLUMN survey_cycle_months;

ALTER TABLE ship_class_notation ADD COLUMN survey_request_id uuid;

ALTER TABLE ship_class_notation ADD COLUMN job_id uuid;

ALTER TABLE ship_class_notation ALTER COLUMN status DROP DEFAULT;

ALTER TABLE ship_class_notation ALTER COLUMN status TYPE text USING status::text;

ALTER TABLE ship_class_notation ALTER COLUMN status SET DEFAULT 'requested';

ALTER TABLE ship_class_notation ALTER COLUMN assigned_date DROP NOT NULL;

ALTER TABLE fleet.ship_class_notation
ADD CONSTRAINT ship_class_notation_assigned_date_ck CHECK ((status IN ('requested'::text, 'cancelled'::text)) OR assigned_date IS NOT NULL) NOT VALID;

ALTER TABLE fleet.ship_class_notation VALIDATE CONSTRAINT ship_class_notation_assigned_date_ck;

ALTER TABLE fleet.ship_class_notation
ADD CONSTRAINT ship_class_notation_is_current_ck CHECK ((status IN ('requested'::text, 'active'::text, 'suspended'::text)) AND is_current IS TRUE OR (status = ANY (ARRAY['withdrawn'::text, 'cancelled'::text])) AND is_current IS FALSE) NOT VALID;

ALTER TABLE fleet.ship_class_notation VALIDATE CONSTRAINT ship_class_notation_is_current_ck;

ALTER TABLE fleet.ship_class_notation
ADD CONSTRAINT ship_class_notation_status_ck CHECK (status IN ('requested'::text, 'active'::text, 'suspended'::text, 'withdrawn'::text, 'cancelled'::text)) NOT VALID;

ALTER TABLE fleet.ship_class_notation VALIDATE CONSTRAINT ship_class_notation_status_ck;

ALTER TABLE ship_class_notation DROP CONSTRAINT ship_class_notation_notation_fk;

ALTER TABLE fleet.ship_class_notation
ADD CONSTRAINT ship_class_notation_notation_fk FOREIGN KEY (notation_id) REFERENCES core.class_notation (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE fleet.ship_class_notation VALIDATE CONSTRAINT ship_class_notation_notation_fk;

ALTER TABLE ship_class_notation DROP CONSTRAINT ship_class_notation_ship_fk;

ALTER TABLE fleet.ship_class_notation
ADD CONSTRAINT ship_class_notation_ship_fk FOREIGN KEY (ship_id) REFERENCES fleet.ship (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE fleet.ship_class_notation VALIDATE CONSTRAINT ship_class_notation_ship_fk;

ALTER POLICY ship_class_notation_ext_read ON ship_class_notation USING ((status = ANY (ARRAY['active', 'suspended', 'withdrawn'])) AND (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = ship_class_notation.ship_id) AND (sp.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) AND (sp.valid @> now())))));










ALTER TABLE survey_audit
ADD COLUMN ship_class_notation_id uuid CONSTRAINT survey_audit_ship_notation_fk REFERENCES ship_class_notation (id) ON DELETE SET NULL;



GRANT SELECT ON TABLE ship_class_notation_event TO ext_user;

GRANT SELECT ON TABLE ship_class_notation_event TO int_auditor;

GRANT SELECT ON TABLE ship_class_notation_event TO int_compliance;

GRANT SELECT ON TABLE ship_class_notation_event TO int_coordinator;

GRANT SELECT ON TABLE ship_class_notation_event TO int_finance;

GRANT SELECT ON TABLE ship_class_notation_event TO int_hr;

GRANT SELECT ON TABLE ship_class_notation_event TO int_manager;

GRANT SELECT ON TABLE ship_class_notation_event TO int_surveyor;

GRANT SELECT ON TABLE ship_class_notation_event TO int_sysadmin;

GRANT SELECT ON TABLE ship_class_notation_event TO int_training;

GRANT SELECT ON TABLE ship_class_notation_event TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION class_notation_delete(
    p_id integer
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_existing record;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');

  select id, notation_code into v_existing
    from core.class_notation
   where id = p_id
     for update;

  if not found then
    raise exception 'notation_not_found' using errcode = 'P0002';
  end if;

  if exists (select 1 from fleet.ship_class_notation where notation_id = p_id) then
    raise exception 'notation_in_use'
      using errcode = '23503',
            detail = 'Cannot delete class notation because it is referenced by one or more ship notation records.';
  end if;

  if exists (
    select 1 from core.notation_compatibility
     where notation_id = p_id or related_notation_id = p_id
  ) then
    raise exception 'notation_in_use'
      using errcode = '23503',
            detail = 'Cannot delete class notation because it is referenced by compatibility rules.';
  end if;

  if exists (select 1 from core.class_notation where superseded_by = p_id) then
    raise exception 'notation_in_use'
      using errcode = '23503',
            detail = 'Cannot delete class notation because another notation references it as superseding.';
  end if;

  delete from core.class_notation where id = p_id;

  perform private.emit_event(
    'core.class_notation.deleted',
    'success',
    'class_notation',
    null,
    null,
    null,
    jsonb_build_object(
      'notation_id', p_id,
      'notation_code', v_existing.notation_code
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION class_notation_parameter_delete(
    p_parameter_id integer
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');
  delete from core.class_notation_parameter where id = p_parameter_id;
end;
$$;

CREATE OR REPLACE FUNCTION class_notation_parameter_upsert(
    p_id integer DEFAULT NULL,
    p_notation_id integer DEFAULT NULL,
    p_param_key text DEFAULT NULL,
    p_label text DEFAULT NULL,
    p_data_type text DEFAULT 'text',
    p_unit text DEFAULT NULL,
    p_allowed_values text[] DEFAULT NULL,
    p_min_value numeric DEFAULT NULL,
    p_max_value numeric DEFAULT NULL,
    p_regex_pattern text DEFAULT NULL,
    p_is_required boolean DEFAULT true,
    p_default_value text DEFAULT NULL,
    p_display_order integer DEFAULT 0
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id integer;
  v_key text := btrim(coalesce(p_param_key, ''));
  v_label text := btrim(coalesce(p_label, ''));
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');

  if v_key = '' or v_label = '' then
    raise exception 'parameter_key_and_label_required' using errcode = '22023';
  end if;

  if p_id is null then
    insert into core.class_notation_parameter (
      notation_id, param_key, label, data_type, unit, allowed_values,
      min_value, max_value, regex_pattern, is_required, default_value, display_order
    ) values (
      p_notation_id, v_key, v_label, p_data_type::core.data_type_enum,
      nullif(btrim(coalesce(p_unit, '')), ''), p_allowed_values,
      p_min_value, p_max_value, nullif(btrim(coalesce(p_regex_pattern, '')), ''),
      coalesce(p_is_required, true), nullif(btrim(coalesce(p_default_value, '')), ''),
      coalesce(p_display_order, 0)
    )
    returning id into v_id;
  else
    update core.class_notation_parameter
       set param_key = v_key,
           label = v_label,
           data_type = p_data_type::core.data_type_enum,
           unit = nullif(btrim(coalesce(p_unit, '')), ''),
           allowed_values = p_allowed_values,
           min_value = p_min_value,
           max_value = p_max_value,
           regex_pattern = nullif(btrim(coalesce(p_regex_pattern, '')), ''),
           is_required = coalesce(p_is_required, true),
           default_value = nullif(btrim(coalesce(p_default_value, '')), ''),
           display_order = coalesce(p_display_order, 0),
           updated_at = now()
     where id = p_id
     returning id into v_id;
  end if;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION class_notation_survey_requirement_delete(
    p_id integer
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');
  delete from core.class_notation_survey_requirement where id = p_id;
end;
$$;

CREATE OR REPLACE FUNCTION class_notation_survey_requirement_upsert(
    p_notation_id integer,
    p_survey_catalog_id integer,
    p_is_prerequisite_for_assignment boolean DEFAULT false,
    p_period_months integer DEFAULT NULL,
    p_remarks text DEFAULT NULL,
    p_is_active boolean DEFAULT true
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
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');

  insert into core.class_notation_survey_requirement (
    notation_id, survey_catalog_id, is_prerequisite_for_assignment, period_months, remarks, is_active
  ) values (
    p_notation_id, p_survey_catalog_id, coalesce(p_is_prerequisite_for_assignment, false),
    p_period_months, nullif(btrim(coalesce(p_remarks, '')), ''), coalesce(p_is_active, true)
  )
  on conflict (notation_id, survey_catalog_id) do update
    set is_prerequisite_for_assignment = excluded.is_prerequisite_for_assignment,
        period_months = excluded.period_months,
        remarks = excluded.remarks,
        is_active = excluded.is_active,
        updated_at = now()
  returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION class_notation_upsert(
    p_id integer DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL,
    p_group_id integer DEFAULT NULL,
    p_notation_code text DEFAULT NULL,
    p_notation_symbol text DEFAULT NULL,
    p_notation_name text DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_is_parameterized boolean DEFAULT false,
    p_parameter_template text DEFAULT NULL,
    p_applicable_rules text DEFAULT NULL,
    p_rule_reference text DEFAULT NULL,
    p_rule_edition date DEFAULT NULL,
    p_requires_design_review boolean DEFAULT false,
    p_requires_assignment_survey boolean DEFAULT true,
    p_required_qualification_code text DEFAULT NULL,
    p_effective_from date DEFAULT NULL,
    p_superseded_date date DEFAULT NULL,
    p_superseded_by integer DEFAULT NULL,
    p_is_active boolean DEFAULT true,
    p_display_order integer DEFAULT 0,
    p_ship_type_codes text[] DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id integer;
  v_code text := btrim(coalesce(p_notation_code, ''));
  v_name text := btrim(coalesce(p_notation_name, ''));
  v_qual text := nullif(btrim(coalesce(p_required_qualification_code, '')), '');
  v_existing record;
  v_vt text;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');

  if v_code = '' then
    raise exception 'notation_code_required' using errcode = '22023';
  end if;
  if v_name = '' then
    raise exception 'notation_name_required' using errcode = '22023';
  end if;
  if p_group_id is null or not exists (select 1 from core.notation_group where id = p_group_id) then
    raise exception 'notation_group_not_found' using errcode = 'P0002';
  end if;
  if v_qual is not null and not exists (select 1 from qual.qualification where code = v_qual) then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if p_id is null then
    insert into core.class_notation (
      group_id, notation_code, notation_symbol, notation_name,
      description, is_parameterized, parameter_template, applicable_rules,
      rule_reference, rule_edition, requires_design_review, requires_assignment_survey,
      required_qualification_code, effective_from, superseded_date, superseded_by,
      is_active, display_order
    ) values (
      p_group_id, v_code, nullif(btrim(coalesce(p_notation_symbol, '')), ''), v_name,
      nullif(btrim(coalesce(p_description, '')), ''), coalesce(p_is_parameterized, false),
      nullif(btrim(coalesce(p_parameter_template, '')), ''),
      nullif(btrim(coalesce(p_applicable_rules, '')), ''),
      nullif(btrim(coalesce(p_rule_reference, '')), ''), p_rule_edition,
      coalesce(p_requires_design_review, false), coalesce(p_requires_assignment_survey, true),
      v_qual, p_effective_from, p_superseded_date, p_superseded_by,
      coalesce(p_is_active, true), coalesce(p_display_order, 0)
    )
    returning id into v_id;
  else
    select * into v_existing from core.class_notation where id = p_id for update;
    if not found then
      raise exception 'notation_not_found' using errcode = 'P0002';
    end if;
    if p_expected_row_version is not null and v_existing.row_version <> p_expected_row_version then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;
    if p_superseded_by is not null and p_superseded_by = p_id then
      raise exception 'cannot_supersede_self' using errcode = '22023';
    end if;

    update core.class_notation
       set group_id = p_group_id,
           notation_code = v_code,
           notation_symbol = nullif(btrim(coalesce(p_notation_symbol, '')), ''),
           notation_name = v_name,
           description = nullif(btrim(coalesce(p_description, '')), ''),
           is_parameterized = coalesce(p_is_parameterized, false),
           parameter_template = nullif(btrim(coalesce(p_parameter_template, '')), ''),
           applicable_rules = nullif(btrim(coalesce(p_applicable_rules, '')), ''),
           rule_reference = nullif(btrim(coalesce(p_rule_reference, '')), ''),
           rule_edition = p_rule_edition,
           requires_design_review = coalesce(p_requires_design_review, false),
           requires_assignment_survey = coalesce(p_requires_assignment_survey, true),
           required_qualification_code = v_qual,
           effective_from = p_effective_from,
           superseded_date = p_superseded_date,
           superseded_by = p_superseded_by,
           is_active = coalesce(p_is_active, true),
           display_order = coalesce(p_display_order, 0)
     where id = p_id
     returning id into v_id;
  end if;

  if p_ship_type_codes is not null then
    delete from core.class_notation_ship_type where notation_id = v_id;
    foreach v_vt in array p_ship_type_codes
    loop
      if nullif(btrim(coalesce(v_vt, '')), '') is not null then
        insert into core.class_notation_ship_type (notation_id, vessel_type_code)
        values (v_id, upper(btrim(v_vt)))
        on conflict do nothing;
      end if;
    end loop;
  end if;

  perform private.emit_event(
    'core.class_notation.saved',
    'success',
    'class_notation',
    null,
    null,
    null,
    jsonb_build_object(
      'notation_id', v_id,
      'notation_code', v_code,
      'is_active', coalesce(p_is_active, true)
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION notation_compatibility_delete(
    p_id integer
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');
  delete from core.notation_compatibility where id = p_id;
end;
$$;

CREATE OR REPLACE FUNCTION notation_compatibility_upsert(
    p_notation_id integer,
    p_related_notation_id integer,
    p_compatibility_type text,
    p_description text DEFAULT NULL,
    p_is_active boolean DEFAULT true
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
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');

  if p_notation_id = p_related_notation_id then
    raise exception 'cannot_relate_notation_to_self' using errcode = '22023';
  end if;

  insert into core.notation_compatibility (
    notation_id, related_notation_id, compatibility_type, description, is_active
  ) values (
    p_notation_id, p_related_notation_id, p_compatibility_type::core.compatibility_type_enum,
    nullif(btrim(coalesce(p_description, '')), ''), coalesce(p_is_active, true)
  )
  on conflict (notation_id, related_notation_id, compatibility_type) do update
    set description = excluded.description,
        is_active = excluded.is_active,
        updated_at = now()
  returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION notation_group_rendering_delete(
    p_id integer
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_existing record;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');

  select id, group_id into v_existing
    from core.notation_group_rendering
   where id = p_id
     for update;

  if not found then
    raise exception 'rendering_not_found' using errcode = 'P0002';
  end if;

  delete from core.notation_group_rendering where id = p_id;

  perform private.emit_event(
    'core.notation_group_rendering.deleted',
    'success',
    'notation_group_rendering',
    null,
    null,
    null,
    jsonb_build_object(
      'rendering_id', p_id,
      'group_id', v_existing.group_id
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION notation_group_rendering_upsert(
    p_group_id integer,
    p_separator_before text DEFAULT NULL,
    p_separator_within text DEFAULT NULL,
    p_prefix text DEFAULT NULL,
    p_suffix text DEFAULT NULL,
    p_display_order integer DEFAULT 1,
    p_is_active boolean DEFAULT true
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
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');

  insert into core.notation_group_rendering (
    group_id, separator_before, separator_within, prefix, suffix, display_order, is_active
  ) values (
    p_group_id, p_separator_before, p_separator_within, p_prefix, p_suffix,
    coalesce(p_display_order, 1), coalesce(p_is_active, true)
  )
  on conflict (group_id) do update
    set separator_before = excluded.separator_before,
        separator_within = excluded.separator_within,
        prefix = excluded.prefix,
        suffix = excluded.suffix,
        display_order = excluded.display_order,
        is_active = excluded.is_active
  returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_notation_amend_parameters(
    p_ship_class_notation_id uuid,
    p_expected_row_version integer,
    p_parameter_values jsonb,
    p_reason_code text,
    p_reason_text text DEFAULT NULL,
    p_effective_date date DEFAULT CURRENT_DATE,
    p_internal_note text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_row record;
  v_ship record;
  v_not record;
  v_norm jsonb;
  v_eff date := coalesce(p_effective_date, current_date);
begin
  perform private.assert_role_in(array['int_surveyor', 'int_manager']);
  perform private.assert_authority('fleet.ship.notation.assign');

  select * into v_row
    from fleet.ship_class_notation scn
   where scn.id = p_ship_class_notation_id
     for update;
  if not found then
    raise exception 'ship_notation_not_found' using errcode = 'P0002';
  end if;

  if v_row.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_row.status not in ('requested', 'active', 'suspended') then
    raise exception 'invalid_notation_transition' using errcode = '22023';
  end if;

  if not exists (
    select 1 from core.notation_status_reason r
     where r.code = p_reason_code and r.applies_to = 'amend' and r.is_active is true
  ) then
    raise exception 'invalid_reason_code' using errcode = '22023';
  end if;

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = v_row.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  v_norm := private.validate_notation_parameters(v_row.notation_id, p_parameter_values);

  select cn.notation_code into v_not
    from core.class_notation cn
   where cn.id = v_row.notation_id;

  update fleet.ship_class_notation
     set parameter_values = v_norm,
         effective_date = v_eff
   where id = v_row.id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    reason_code,
    reason_text,
    internal_note,
    parameter_values_before,
    parameter_values_after,
    actor_id
  ) values (
    v_row.id,
    v_row.ship_id,
    'amended',
    v_row.status,
    v_row.status,
    v_eff,
    p_reason_code,
    nullif(btrim(coalesce(p_reason_text, '')), ''),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    v_row.parameter_values,
    v_norm,
    v_uid
  );

  if v_row.status = 'active' then
    perform private.flag_class_certificates_reissue(v_row.ship_id);
  end if;

  perform private.emit_event(
    'fleet.ship_notation.amended',
    'success',
    'ship_class_notation',
    v_row.id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(coalesce(p_reason_text, '')), ''), p_reason_code),
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'imo_number', v_ship.imo_number,
      'notation_code', v_not.notation_code,
      'parameter_values_before', v_row.parameter_values,
      'parameter_values_after', v_norm
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION ship_notation_assign(
    p_ship_class_notation_id uuid,
    p_expected_row_version integer,
    p_assigned_date date DEFAULT CURRENT_DATE,
    p_effective_date date DEFAULT CURRENT_DATE,
    p_approval_reference text DEFAULT NULL,
    p_job_id uuid DEFAULT NULL,
    p_remarks text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_row record;
  v_ship record;
  v_not record;
  v_eff date := coalesce(p_effective_date, p_assigned_date, current_date);
  v_asg date := coalesce(p_assigned_date, current_date);
  v_schedules_created integer := 0;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_manager']);
  perform private.assert_authority('fleet.ship.notation.assign');

  select * into v_row
    from fleet.ship_class_notation scn
   where scn.id = p_ship_class_notation_id
     for update;
  if not found then
    raise exception 'ship_notation_not_found' using errcode = 'P0002';
  end if;

  if v_row.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_row.status <> 'requested' then
    raise exception 'invalid_notation_transition' using errcode = '22023';
  end if;

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = v_row.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  -- ADR-0037 OD-5: 4-eyes separation of duties on assignment
  if v_row.created_by = v_uid then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  -- Phase 5: Surveyor qualification gate when notation specifies required_qualification_code
  perform private.assert_notation_qualification(v_uid, v_row.notation_id);

  if p_job_id is not null and not exists (
    select 1 from survey.job j where j.id = p_job_id and j.ship_id = v_row.ship_id
  ) then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  -- Enforce prerequisites ('requires') and re-verify compatibility & cardinality on activation
  perform private.validate_ship_notation_addition(v_row.ship_id, v_row.notation_id, v_row.id, true);

  select cn.notation_code
    into v_not
    from core.class_notation cn
   where cn.id = v_row.notation_id;

  update fleet.ship_class_notation
     set status = 'active',
         assigned_date = v_asg,
         effective_date = v_eff,
         approved_by = v_uid,
         approval_reference = coalesce(nullif(btrim(coalesce(p_approval_reference, '')), ''), approval_reference),
         job_id = coalesce(p_job_id, job_id),
         remarks = coalesce(nullif(btrim(coalesce(p_remarks, '')), ''), remarks),
         is_current = true
   where id = v_row.id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    parameter_values_before,
    parameter_values_after,
    approval_reference,
    job_id,
    internal_note,
    actor_id
  ) values (
    v_row.id,
    v_row.ship_id,
    'assigned',
    'requested',
    'active',
    v_eff,
    v_row.parameter_values,
    v_row.parameter_values,
    nullif(btrim(coalesce(p_approval_reference, '')), ''),
    coalesce(p_job_id, v_row.job_id),
    nullif(btrim(coalesce(p_remarks, '')), ''),
    v_uid
  );

  -- Phase 4: Auto-schedule periodic surveys & flag active Classification certificates
  v_schedules_created := private.sync_notation_survey_schedules(v_row.id, v_row.ship_id, v_row.notation_id, v_eff);
  perform private.flag_class_certificates_reissue(v_row.ship_id);

  perform private.emit_event(
    'fleet.ship_notation.assigned',
    'success',
    'ship_class_notation',
    v_row.id,
    v_ship.responsible_office_unit_id,
    null,
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'imo_number', v_ship.imo_number,
      'notation_code', v_not.notation_code,
      'assigned_date', v_asg,
      'effective_date', v_eff,
      'approval_reference', p_approval_reference,
      'schedules_created', v_schedules_created
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION ship_notation_cancel(
    p_ship_class_notation_id uuid,
    p_expected_row_version integer,
    p_reason_code text,
    p_reason_text text DEFAULT NULL,
    p_internal_note text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_row record;
  v_ship record;
  v_not record;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('fleet.ship.notation.request');

  select * into v_row
    from fleet.ship_class_notation scn
   where scn.id = p_ship_class_notation_id
     for update;
  if not found then
    raise exception 'ship_notation_not_found' using errcode = 'P0002';
  end if;

  if v_row.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_row.status <> 'requested' then
    raise exception 'invalid_notation_transition' using errcode = '22023';
  end if;

  if not exists (
    select 1 from core.notation_status_reason r
     where r.code = p_reason_code and r.applies_to = 'cancel' and r.is_active is true
  ) then
    raise exception 'invalid_reason_code' using errcode = '22023';
  end if;

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = v_row.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  select cn.notation_code
    into v_not
    from core.class_notation cn
   where cn.id = v_row.notation_id;

  update fleet.ship_class_notation
     set status = 'cancelled',
         is_current = false
   where id = v_row.id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    reason_code,
    reason_text,
    internal_note,
    actor_id
  ) values (
    v_row.id,
    v_row.ship_id,
    'cancelled',
    'requested',
    'cancelled',
    current_date,
    p_reason_code,
    nullif(btrim(coalesce(p_reason_text, '')), ''),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    v_uid
  );

  perform private.emit_event(
    'fleet.ship_notation.cancelled',
    'success',
    'ship_class_notation',
    v_row.id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(coalesce(p_reason_text, '')), ''), p_reason_code),
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'imo_number', v_ship.imo_number,
      'notation_code', v_not.notation_code,
      'reason_code', p_reason_code
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION ship_notation_convert(
    p_ship_class_notation_id uuid,
    p_expected_row_version integer,
    p_target_notation_id integer,
    p_parameter_values jsonb DEFAULT NULL,
    p_reason_code text DEFAULT 'SUPERSEDED_BY_RULE',
    p_reason_text text DEFAULT NULL,
    p_effective_date date DEFAULT CURRENT_DATE,
    p_approval_reference text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_row record;
  v_ship record;
  v_norm jsonb;
  v_new_id uuid;
  v_eff date := coalesce(p_effective_date, current_date);
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
  perform private.assert_authority('fleet.ship.notation.withdraw');
  perform private.assert_authority('fleet.ship.notation.assign');

  select * into v_row
    from fleet.ship_class_notation scn
   where scn.id = p_ship_class_notation_id
     for update;
  if not found then
    raise exception 'ship_notation_not_found' using errcode = 'P0002';
  end if;

  if v_row.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_row.status not in ('active', 'suspended') then
    raise exception 'invalid_notation_transition' using errcode = '22023';
  end if;

  if v_row.notation_id = p_target_notation_id then
    raise exception 'cannot_convert_to_same_notation' using errcode = '22023';
  end if;

  if not exists (
    select 1 from core.notation_status_reason r
     where r.code = p_reason_code and r.applies_to = 'supersede' and r.is_active is true
  ) then
    raise exception 'invalid_reason_code' using errcode = '22023';
  end if;

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = v_row.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  v_norm := private.validate_notation_parameters(p_target_notation_id, p_parameter_values);
  perform private.validate_ship_notation_addition(v_row.ship_id, p_target_notation_id, v_row.id, true);

  -- Withdraw old notation
  update fleet.ship_class_notation
     set status = 'withdrawn',
         effective_date = v_eff,
         is_current = false
   where id = v_row.id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    reason_code,
    reason_text,
    actor_id
  ) values (
    v_row.id,
    v_row.ship_id,
    'superseded',
    v_row.status,
    'withdrawn',
    v_eff,
    p_reason_code,
    nullif(btrim(coalesce(p_reason_text, '')), ''),
    v_uid
  );

  update fleet.survey_audit
     set is_active = false
   where ship_class_notation_id = v_row.id
     and is_active is true;

  -- Create and activate target notation
  insert into fleet.ship_class_notation (
    ship_id,
    notation_id,
    status,
    display_order,
    assigned_date,
    effective_date,
    parameter_values,
    approved_by,
    approval_reference,
    is_current
  ) values (
    v_row.ship_id,
    p_target_notation_id,
    'active',
    v_row.display_order,
    v_eff,
    v_eff,
    v_norm,
    v_uid,
    nullif(btrim(coalesce(p_approval_reference, '')), ''),
    true
  )
  returning id into v_new_id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    reason_code,
    reason_text,
    parameter_values_after,
    approval_reference,
    actor_id
  ) values (
    v_new_id,
    v_row.ship_id,
    'assigned',
    null,
    'active',
    v_eff,
    p_reason_code,
    nullif(btrim(coalesce(p_reason_text, '')), ''),
    v_norm,
    nullif(btrim(coalesce(p_approval_reference, '')), ''),
    v_uid
  );

  perform private.sync_notation_survey_schedules(v_new_id, v_row.ship_id, p_target_notation_id, v_eff);
  perform private.flag_class_certificates_reissue(v_row.ship_id);

  perform private.emit_event(
    'fleet.ship_notation.converted',
    'success',
    'ship_class_notation',
    v_new_id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(coalesce(p_reason_text, '')), ''), p_reason_code),
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'imo_number', v_ship.imo_number,
      'old_ship_class_notation_id', v_row.id,
      'new_ship_class_notation_id', v_new_id,
      'target_notation_id', p_target_notation_id,
      'reason_code', p_reason_code
    )
  );

  return v_new_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_notation_preview_string(
    p_ship_id uuid,
    p_add_notation_id integer DEFAULT NULL,
    p_add_parameter_values jsonb DEFAULT NULL,
    p_remove_ship_notation_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_current text;
  v_preview text := '';
  v_first boolean := true;
  v_grp record;
  v_chunk text;
begin
  if not exists (select 1 from api.ships s where s.id = p_ship_id) then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  v_current := private.compose_ship_class_string(p_ship_id);

  for v_grp in
    with combined as (
      select
        cn.id as notation_id,
        cn.group_id,
        cn.notation_code,
        cn.notation_symbol,
        cn.is_parameterized,
        cn.parameter_template,
        scn.parameter_values,
        scn.display_order as scn_order,
        cn.display_order as cn_order
      from fleet.ship_class_notation scn
      join core.class_notation cn on cn.id = scn.notation_id
      where scn.ship_id = p_ship_id
        and scn.status = 'active'
        and (p_remove_ship_notation_id is null or scn.id <> p_remove_ship_notation_id)
      union all
      select
        cn.id as notation_id,
        cn.group_id,
        cn.notation_code,
        cn.notation_symbol,
        cn.is_parameterized,
        cn.parameter_template,
        p_add_parameter_values as parameter_values,
        0 as scn_order,
        cn.display_order as cn_order
      from core.class_notation cn
      where p_add_notation_id is not null
        and cn.id = p_add_notation_id
    )
    select
      ng.id as group_id,
      coalesce(ngr.display_order, ng.display_order) as grp_order,
      coalesce(ngr.separator_before, ng.separator_before, ' ') as sep_before,
      coalesce(ngr.separator_within, ng.separator_within, ', ') as sep_within,
      coalesce(ngr.prefix, '') as grp_prefix,
      coalesce(ngr.suffix, '') as grp_suffix,
      string_agg(
        private.render_notation_token(
          c.notation_code,
          c.notation_symbol,
          c.is_parameterized,
          c.parameter_template,
          c.parameter_values
        ),
        coalesce(ngr.separator_within, ng.separator_within, ', ')
        order by c.scn_order, c.cn_order, c.notation_code
      ) as tokens
    from combined c
    join core.notation_group ng on ng.id = c.group_id
    left join core.notation_group_rendering ngr
      on ngr.group_id = ng.id
     and ngr.is_active is true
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
      v_preview := v_chunk;
      v_first := false;
    else
      v_preview := v_preview || v_grp.sep_before || v_chunk;
    end if;
  end loop;

  return jsonb_build_object(
    'currentString', v_current,
    'previewString', nullif(btrim(v_preview), ''),
    'advisories', private.ship_notation_advisories(p_ship_id)
  );
end;
$$;

CREATE OR REPLACE FUNCTION ship_notation_reinstate(
    p_ship_class_notation_id uuid,
    p_expected_row_version integer,
    p_reason_code text,
    p_reason_text text DEFAULT NULL,
    p_effective_date date DEFAULT CURRENT_DATE,
    p_approval_reference text DEFAULT NULL,
    p_job_id uuid DEFAULT NULL,
    p_internal_note text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_row record;
  v_ship record;
  v_not record;
  v_eff date := coalesce(p_effective_date, current_date);
begin
  perform private.assert_role_in(array['int_surveyor', 'int_manager']);
  perform private.assert_authority('fleet.ship.notation.reinstate');

  select * into v_row
    from fleet.ship_class_notation scn
   where scn.id = p_ship_class_notation_id
     for update;
  if not found then
    raise exception 'ship_notation_not_found' using errcode = 'P0002';
  end if;

  if v_row.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_row.status <> 'suspended' then
    raise exception 'invalid_notation_transition' using errcode = '22023';
  end if;

  if not exists (
    select 1 from core.notation_status_reason r
     where r.code = p_reason_code and r.applies_to = 'reinstate' and r.is_active is true
  ) then
    raise exception 'invalid_reason_code' using errcode = '22023';
  end if;

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = v_row.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  perform private.validate_ship_notation_addition(v_row.ship_id, v_row.notation_id, v_row.id, true);

  select cn.notation_code
    into v_not
    from core.class_notation cn
   where cn.id = v_row.notation_id;

  update fleet.ship_class_notation
     set status = 'active',
         effective_date = v_eff,
         approval_reference = coalesce(nullif(btrim(coalesce(p_approval_reference, '')), ''), approval_reference),
         job_id = coalesce(p_job_id, job_id),
         is_current = true
   where id = v_row.id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    reason_code,
    reason_text,
    internal_note,
    approval_reference,
    job_id,
    actor_id
  ) values (
    v_row.id,
    v_row.ship_id,
    'reinstated',
    'suspended',
    'active',
    v_eff,
    p_reason_code,
    nullif(btrim(coalesce(p_reason_text, '')), ''),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    nullif(btrim(coalesce(p_approval_reference, '')), ''),
    p_job_id,
    v_uid
  );

  perform private.flag_class_certificates_reissue(v_row.ship_id);

  perform private.emit_event(
    'fleet.ship_notation.reinstated',
    'success',
    'ship_class_notation',
    v_row.id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(coalesce(p_reason_text, '')), ''), p_reason_code),
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'imo_number', v_ship.imo_number,
      'notation_code', v_not.notation_code,
      'reason_code', p_reason_code,
      'effective_date', v_eff
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION ship_notation_request(
    p_ship_id uuid,
    p_notation_id integer,
    p_parameter_values jsonb DEFAULT NULL,
    p_effective_date date DEFAULT NULL,
    p_expiry_date date DEFAULT NULL,
    p_display_order integer DEFAULT 0,
    p_survey_request_id uuid DEFAULT NULL,
    p_remarks text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_ship record;
  v_norm_params jsonb;
  v_id uuid;
  v_not record;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('fleet.ship.notation.request');

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if p_survey_request_id is not null and not exists (
    select 1 from survey.survey_request sr where sr.id = p_survey_request_id and sr.ship_id = p_ship_id
  ) then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;

  if exists (
    select 1
      from fleet.ship_class_notation scn
     where scn.ship_id = p_ship_id
       and scn.notation_id = p_notation_id
       and scn.is_current is true
  ) then
    raise exception 'notation_already_current_on_ship' using errcode = '23505';
  end if;

  v_norm_params := private.validate_notation_parameters(p_notation_id, p_parameter_values);
  perform private.validate_ship_notation_addition(p_ship_id, p_notation_id, null, false);

  select cn.notation_code
    into v_not
    from core.class_notation cn
   where cn.id = p_notation_id;

  insert into fleet.ship_class_notation (
    ship_id,
    notation_id,
    status,
    display_order,
    effective_date,
    expiry_date,
    parameter_values,
    survey_request_id,
    remarks,
    is_current
  ) values (
    p_ship_id,
    p_notation_id,
    'requested',
    coalesce(p_display_order, 0),
    p_effective_date,
    p_expiry_date,
    v_norm_params,
    p_survey_request_id,
    nullif(btrim(coalesce(p_remarks, '')), ''),
    true
  )
  returning id into v_id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    parameter_values_after,
    survey_request_id,
    internal_note,
    actor_id
  ) values (
    v_id,
    p_ship_id,
    'requested',
    null,
    'requested',
    coalesce(p_effective_date, current_date),
    v_norm_params,
    p_survey_request_id,
    nullif(btrim(coalesce(p_remarks, '')), ''),
    v_uid
  );

  perform private.emit_event(
    'fleet.ship_notation.requested',
    'success',
    'ship_class_notation',
    v_id,
    v_ship.responsible_office_unit_id,
    null,
    jsonb_build_object(
      'ship_id', p_ship_id,
      'imo_number', v_ship.imo_number,
      'notation_id', p_notation_id,
      'notation_code', v_not.notation_code,
      'parameter_values', v_norm_params
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_notation_bulk_transfer(
    p_ship_id uuid,
    p_items jsonb,
    p_survey_request_id uuid DEFAULT NULL,
    p_remarks text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_item jsonb;
  v_new_id uuid;
  v_ids uuid[] := '{}'::uuid[];
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'transfer_items_required' using errcode = '22023';
  end if;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_new_id := api.ship_notation_request(
      p_ship_id => p_ship_id,
      p_notation_id => (v_item ->> 'notation_id')::integer,
      p_parameter_values => v_item -> 'parameter_values',
      p_effective_date => coalesce((v_item ->> 'effective_date')::date, current_date),
      p_display_order => coalesce((v_item ->> 'display_order')::integer, 0),
      p_survey_request_id => p_survey_request_id,
      p_remarks => coalesce(v_item ->> 'remarks', p_remarks, 'Transfer of Class bulk request')
    );
    v_ids := array_append(v_ids, v_new_id);
  end loop;

  return jsonb_build_object(
    'createdIds', to_jsonb(v_ids),
    'count', array_length(v_ids, 1)
  );
end;
$$;

CREATE OR REPLACE FUNCTION ship_notation_suspend(
    p_ship_class_notation_id uuid,
    p_expected_row_version integer,
    p_reason_code text,
    p_reason_text text DEFAULT NULL,
    p_effective_date date DEFAULT CURRENT_DATE,
    p_finding_id uuid DEFAULT NULL,
    p_internal_note text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_row record;
  v_ship record;
  v_not record;
  v_eff date := coalesce(p_effective_date, current_date);
begin
  perform private.assert_role_in(array['int_surveyor', 'int_manager', 'int_compliance']);
  perform private.assert_authority('fleet.ship.notation.suspend');

  select * into v_row
    from fleet.ship_class_notation scn
   where scn.id = p_ship_class_notation_id
     for update;
  if not found then
    raise exception 'ship_notation_not_found' using errcode = 'P0002';
  end if;

  if v_row.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_row.status <> 'active' then
    raise exception 'invalid_notation_transition' using errcode = '22023';
  end if;

  if not exists (
    select 1 from core.notation_status_reason r
     where r.code = p_reason_code and r.applies_to = 'suspend' and r.is_active is true
  ) then
    raise exception 'invalid_reason_code' using errcode = '22023';
  end if;

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = v_row.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  select cn.notation_code
    into v_not
    from core.class_notation cn
   where cn.id = v_row.notation_id;

  update fleet.ship_class_notation
     set status = 'suspended',
         effective_date = v_eff,
         is_current = true
   where id = v_row.id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    reason_code,
    reason_text,
    internal_note,
    finding_id,
    actor_id
  ) values (
    v_row.id,
    v_row.ship_id,
    'suspended',
    'active',
    'suspended',
    v_eff,
    p_reason_code,
    nullif(btrim(coalesce(p_reason_text, '')), ''),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    p_finding_id,
    v_uid
  );

  perform private.flag_class_certificates_reissue(v_row.ship_id);

  perform private.emit_event(
    'fleet.ship_notation.suspended',
    'success',
    'ship_class_notation',
    v_row.id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(coalesce(p_reason_text, '')), ''), p_reason_code),
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'imo_number', v_ship.imo_number,
      'notation_code', v_not.notation_code,
      'reason_code', p_reason_code,
      'effective_date', v_eff
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION ship_notation_withdraw(
    p_ship_class_notation_id uuid,
    p_expected_row_version integer,
    p_reason_code text,
    p_reason_text text DEFAULT NULL,
    p_effective_date date DEFAULT CURRENT_DATE,
    p_internal_note text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_row record;
  v_ship record;
  v_not record;
  v_dependent_code text;
  v_eff date := coalesce(p_effective_date, current_date);
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
  perform private.assert_authority('fleet.ship.notation.withdraw');

  select * into v_row
    from fleet.ship_class_notation scn
   where scn.id = p_ship_class_notation_id
     for update;
  if not found then
    raise exception 'ship_notation_not_found' using errcode = 'P0002';
  end if;

  if v_row.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_row.status not in ('active', 'suspended') then
    raise exception 'invalid_notation_transition' using errcode = '22023';
  end if;

  if not exists (
    select 1 from core.notation_status_reason r
     where r.code = p_reason_code and r.applies_to = 'withdraw' and r.is_active is true
  ) then
    raise exception 'invalid_reason_code' using errcode = '22023';
  end if;

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = v_row.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  -- Block withdrawal if another active notation on this ship requires this notation
  select cn_dep.notation_code
    into v_dependent_code
    from fleet.ship_class_notation scn_dep
    join core.notation_compatibility nc
      on nc.notation_id = scn_dep.notation_id
     and nc.related_notation_id = v_row.notation_id
     and nc.compatibility_type = 'requires'
     and nc.is_active is true
    join core.class_notation cn_dep on cn_dep.id = scn_dep.notation_id
   where scn_dep.ship_id = v_row.ship_id
     and scn_dep.status = 'active'
     and scn_dep.id <> v_row.id
   limit 1;

  if v_dependent_code is not null then
    raise exception 'notation_required_by_active_dependent:%', v_dependent_code using errcode = '22023';
  end if;

  select cn.notation_code
    into v_not
    from core.class_notation cn
   where cn.id = v_row.notation_id;

  update fleet.ship_class_notation
     set status = 'withdrawn',
         effective_date = v_eff,
         is_current = false
   where id = v_row.id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    reason_code,
    reason_text,
    internal_note,
    actor_id
  ) values (
    v_row.id,
    v_row.ship_id,
    'withdrawn',
    v_row.status,
    'withdrawn',
    v_eff,
    p_reason_code,
    nullif(btrim(coalesce(p_reason_text, '')), ''),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    v_uid
  );

  -- Phase 4: Deactivate linked periodic survey schedules & flag CL certificates
  update fleet.survey_audit
     set is_active = false
   where ship_class_notation_id = v_row.id
     and is_active is true;

  perform private.flag_class_certificates_reissue(v_row.ship_id);

  perform private.emit_event(
    'fleet.ship_notation.withdrawn',
    'success',
    'ship_class_notation',
    v_row.id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(coalesce(p_reason_text, '')), ''), p_reason_code),
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'imo_number', v_ship.imo_number,
      'notation_code', v_not.notation_code,
      'reason_code', p_reason_code,
      'effective_date', v_eff
    )
  );
end;
$$;

CREATE OR REPLACE VIEW class_notation_parameters WITH (security_invoker=true) AS
 SELECT id,
    notation_id,
    param_key,
    label,
    data_type::text AS data_type,
    unit,
    allowed_values,
    min_value,
    max_value,
    regex_pattern,
    is_required,
    default_value,
    display_order
   FROM core.class_notation_parameter p
  ORDER BY notation_id, display_order, id;

CREATE OR REPLACE VIEW class_notation_ship_types WITH (security_invoker=true) AS
 SELECT st.notation_id,
    st.vessel_type_code,
    vt.name AS vessel_type_name
   FROM core.class_notation_ship_type st
     JOIN core.vessel_type_mms vt ON vt.code::text = st.vessel_type_code::text
  ORDER BY st.notation_id, st.vessel_type_code;

CREATE OR REPLACE VIEW class_notation_survey_requirements WITH (security_invoker=true) AS
 SELECT sr.id,
    sr.notation_id,
    sr.survey_catalog_id,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    sr.is_prerequisite_for_assignment,
    sr.period_months,
    sr.remarks,
    sr.is_active
   FROM core.class_notation_survey_requirement sr
     JOIN core.survey_audit_catalog sac ON sac.id = sr.survey_catalog_id
  ORDER BY sr.notation_id, sac.code;

CREATE OR REPLACE VIEW class_notations WITH (security_invoker=true) AS
 SELECT cn.id,
    cn.group_id,
    ng.group_code,
    ng.group_name,
    ng.display_order AS group_display_order,
    cn.notation_code,
    cn.notation_symbol,
    cn.notation_name,
    cn.description,
    cn.is_parameterized,
    cn.parameter_template,
    cn.applicable_rules,
    cn.rule_reference,
    cn.rule_edition,
    cn.requires_design_review,
    cn.requires_assignment_survey,
    cn.required_qualification_code,
    cn.effective_from,
    cn.superseded_date,
    cn.superseded_by,
    sup.notation_code AS superseded_by_code,
    cn.is_active,
    cn.display_order,
    cn.row_version,
    cn.created_at,
    cn.updated_at,
    COALESCE(( SELECT array_agg(st.vessel_type_code ORDER BY st.vessel_type_code) AS array_agg
           FROM core.class_notation_ship_type st
          WHERE st.notation_id = cn.id), '{}'::character varying[]) AS ship_type_codes,
    ( SELECT count(*)::integer AS count
           FROM core.class_notation_parameter p
          WHERE p.notation_id = cn.id) AS parameter_count,
    ( SELECT count(*)::integer AS count
           FROM core.class_notation_survey_requirement sr
          WHERE sr.notation_id = cn.id AND sr.is_active IS TRUE) AS survey_requirement_count
   FROM core.class_notation cn
     JOIN core.notation_group ng ON ng.id = cn.group_id
     LEFT JOIN core.class_notation sup ON sup.id = cn.superseded_by;

CREATE OR REPLACE VIEW notation_compatibilities WITH (security_invoker=true) AS
 SELECT nc.id,
    nc.notation_id,
    cn1.notation_code,
    cn1.notation_name,
    nc.related_notation_id,
    cn2.notation_code AS related_notation_code,
    cn2.notation_name AS related_notation_name,
    nc.compatibility_type::text AS compatibility_type,
    nc.description,
    nc.is_active
   FROM core.notation_compatibility nc
     JOIN core.class_notation cn1 ON cn1.id = nc.notation_id
     JOIN core.class_notation cn2 ON cn2.id = nc.related_notation_id
  ORDER BY cn1.notation_code, nc.compatibility_type, cn2.notation_code;

CREATE OR REPLACE VIEW notation_group_renderings WITH (security_invoker=true) AS
 SELECT ngr.id,
    ngr.group_id,
    ng.group_code,
    ng.group_name,
    ngr.separator_before,
    ngr.separator_within,
    ngr.prefix,
    ngr.suffix,
    ngr.display_order,
    ngr.is_active
   FROM core.notation_group_rendering ngr
     JOIN core.notation_group ng ON ng.id = ngr.group_id
  ORDER BY ngr.display_order, ngr.id;

CREATE OR REPLACE VIEW notation_groups WITH (security_invoker=true) AS
 SELECT id,
    group_code,
    group_name,
    description,
    display_order,
    separator_before,
    separator_within,
    min_notations,
    max_notations,
    is_mandatory,
    allows_multiple,
    is_prefix,
    is_active,
    created_at
   FROM core.notation_group ng
  ORDER BY display_order, id;

CREATE OR REPLACE VIEW notation_status_reasons WITH (security_invoker=true) AS
 SELECT code,
    applies_to,
    label,
    description,
    is_active,
    display_order
   FROM core.notation_status_reason r
  ORDER BY applies_to, display_order, code;

CREATE OR REPLACE VIEW notation_suspension_candidates WITH (security_invoker=true) AS
 SELECT scn.id AS ship_class_notation_id,
    scn.ship_id,
    s.name AS ship_name,
    s.imo_number,
    s.responsible_office_unit_id,
    cn.id AS notation_id,
    cn.notation_code,
    cn.notation_name,
    private.render_notation_token(cn.notation_code::text, cn.notation_symbol::text, cn.is_parameterized, cn.parameter_template::text, scn.parameter_values) AS resolved_notation,
    'overdue_survey'::text AS trigger_kind,
    sa.id AS source_id,
    sa.description::text AS reference_label,
    COALESCE(sa.postponement_date, sa.next_due_date) AS due_date,
    CURRENT_DATE - COALESCE(sa.postponement_date, sa.next_due_date) AS overdue_days
   FROM fleet.ship_class_notation scn
     JOIN fleet.ship s ON s.id = scn.ship_id
     JOIN core.class_notation cn ON cn.id = scn.notation_id
     JOIN fleet.survey_audit sa ON sa.ship_class_notation_id = scn.id AND sa.is_active IS TRUE AND (sa.schedule_status::text = 'O'::text OR COALESCE(sa.postponement_date, sa.next_due_date) < CURRENT_DATE)
  WHERE scn.status = 'active'::text
UNION ALL
 SELECT scn.id AS ship_class_notation_id,
    scn.ship_id,
    s.name AS ship_name,
    s.imo_number,
    s.responsible_office_unit_id,
    cn.id AS notation_id,
    cn.notation_code,
    cn.notation_name,
    private.render_notation_token(cn.notation_code::text, cn.notation_symbol::text, cn.is_parameterized, cn.parameter_template::text, scn.parameter_values) AS resolved_notation,
    'overdue_condition_of_class'::text AS trigger_kind,
    fc.id AS source_id,
    fc.subject::text AS reference_label,
    COALESCE(fc.postponed_due_date, fc.due_date) AS due_date,
    CURRENT_DATE - COALESCE(fc.postponed_due_date, fc.due_date) AS overdue_days
   FROM fleet.ship_class_notation scn
     JOIN fleet.ship s ON s.id = scn.ship_id
     JOIN core.class_notation cn ON cn.id = scn.notation_id
     JOIN fleet.finding_comment fc ON fc.ship_id = scn.ship_id AND fc.is_active IS TRUE AND fc.finding_type::text = 'C'::text AND (fc.status::text = 'A'::text OR fc.status::text = 'O'::text) AND COALESCE(fc.postponed_due_date, fc.due_date) < CURRENT_DATE
  WHERE scn.status = 'active'::text;

CREATE OR REPLACE VIEW ship_class_notation_events WITH (security_invoker=true) AS
 SELECT e.id,
    e.ship_class_notation_id,
    e.ship_id,
    cn.notation_code,
    cn.notation_name,
    e.event_type,
    e.from_status,
    e.to_status,
    e.effective_date,
    e.reason_code,
    r.label AS reason_label,
    e.reason_text,
    e.internal_note,
    e.parameter_values_before,
    e.parameter_values_after,
    e.approval_reference,
    e.survey_request_id,
    e.job_id,
    e.finding_id,
    e.actor_id,
    u.display_name AS actor_name,
    e.occurred_at
   FROM fleet.ship_class_notation_event e
     JOIN fleet.ship_class_notation scn ON scn.id = e.ship_class_notation_id
     JOIN core.class_notation cn ON cn.id = scn.notation_id
     LEFT JOIN core.notation_status_reason r ON r.code::text = e.reason_code::text
     LEFT JOIN iam.app_user u ON u.id = e.actor_id;

CREATE OR REPLACE VIEW ship_class_notation_public_events WITH (security_invoker=true) AS
 SELECT e.id,
    e.ship_class_notation_id,
    e.ship_id,
    cn.notation_code,
    cn.notation_name,
    e.event_type,
    e.from_status,
    e.to_status,
    e.effective_date,
    e.reason_code,
    r.label AS reason_label,
    e.reason_text,
    e.parameter_values_before,
    e.parameter_values_after,
    e.approval_reference,
    e.occurred_at
   FROM fleet.ship_class_notation_event e
     JOIN fleet.ship_class_notation scn ON scn.id = e.ship_class_notation_id
     JOIN core.class_notation cn ON cn.id = scn.notation_id
     LEFT JOIN core.notation_status_reason r ON r.code::text = e.reason_code::text;

REVOKE EXECUTE ON FUNCTION class_notation_delete(p_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_notation_parameter_delete(p_parameter_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_notation_parameter_upsert(p_id integer, p_notation_id integer, p_param_key text, p_label text, p_data_type text, p_unit text, p_allowed_values text[], p_min_value numeric, p_max_value numeric, p_regex_pattern text, p_is_required boolean, p_default_value text, p_display_order integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_notation_survey_requirement_delete(p_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_notation_survey_requirement_upsert(p_notation_id integer, p_survey_catalog_id integer, p_is_prerequisite_for_assignment boolean, p_period_months integer, p_remarks text, p_is_active boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_required_qualification_code text, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[]) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION notation_compatibility_delete(p_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION notation_compatibility_upsert(p_notation_id integer, p_related_notation_id integer, p_compatibility_type text, p_description text, p_is_active boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION notation_group_rendering_delete(p_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION notation_group_rendering_upsert(p_group_id integer, p_separator_before text, p_separator_within text, p_prefix text, p_suffix text, p_display_order integer, p_is_active boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_notation_amend_parameters(p_ship_class_notation_id uuid, p_expected_row_version integer, p_parameter_values jsonb, p_reason_code text, p_reason_text text, p_effective_date date, p_internal_note text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_notation_assign(p_ship_class_notation_id uuid, p_expected_row_version integer, p_assigned_date date, p_effective_date date, p_approval_reference text, p_job_id uuid, p_remarks text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_notation_bulk_transfer(p_ship_id uuid, p_items jsonb, p_survey_request_id uuid, p_remarks text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_notation_cancel(p_ship_class_notation_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text, p_internal_note text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_notation_convert(p_ship_class_notation_id uuid, p_expected_row_version integer, p_target_notation_id integer, p_parameter_values jsonb, p_reason_code text, p_reason_text text, p_effective_date date, p_approval_reference text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_notation_reinstate(p_ship_class_notation_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text, p_effective_date date, p_approval_reference text, p_job_id uuid, p_internal_note text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_notation_request(p_ship_id uuid, p_notation_id integer, p_parameter_values jsonb, p_effective_date date, p_expiry_date date, p_display_order integer, p_survey_request_id uuid, p_remarks text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_notation_suspend(p_ship_class_notation_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text, p_effective_date date, p_finding_id uuid, p_internal_note text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_notation_withdraw(p_ship_class_notation_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text, p_effective_date date, p_internal_note text) FROM PUBLIC;

DROP VIEW IF EXISTS ship_certificates RESTRICT;

CREATE OR REPLACE VIEW ship_certificates WITH (security_invoker=true) AS
 SELECT c.id,
    c.certificate_no,
    c.version,
    c.ship_id,
    c.org_id,
    c.certificate_template_code,
    c.status,
    cs.name AS status_name,
    c.remarks,
    c.issuing_society_code,
    c.cert_code,
    c.validity_type,
    c.category,
    c.internal_category,
    c.description,
    c.issue_date,
    c.expiry_date,
    c.extended_date,
    c.doc_administration,
    c.class_notation_text,
    c.notation_reissue_required,
    c.is_active,
    c.created_at,
    c.updated_at
   FROM fleet.certificate c
     LEFT JOIN core.certificate_status cs ON cs.code::text = c.status::text;

DROP VIEW IF EXISTS ship_class_notations RESTRICT;

CREATE OR REPLACE VIEW ship_class_notations WITH (security_invoker=true) AS
 SELECT scn.id,
    scn.ship_id,
    scn.notation_id,
    cn.notation_code,
    cn.notation_symbol,
    cn.notation_name,
    cn.group_id,
    ng.group_code,
    ng.group_name,
    ng.display_order AS group_display_order,
    cn.is_parameterized,
    cn.parameter_template,
    cn.required_qualification_code,
    scn.status,
        CASE
            WHEN scn.status = 'active'::text AND COALESCE(cs.suspends_notations, false) THEN 'suspended_by_class'::text
            ELSE scn.status
        END AS effective_status,
    scn.display_order,
    scn.assigned_date,
    scn.effective_date,
    scn.expiry_date,
    scn.parameter_values,
    private.render_notation_token(cn.notation_code::text, cn.notation_symbol::text, cn.is_parameterized, cn.parameter_template::text, scn.parameter_values) AS resolved_notation,
    scn.approved_by,
    private.staff_display_name(scn.approved_by) AS approved_by_name,
    scn.approval_reference,
    scn.survey_request_id,
    scn.job_id,
    scn.remarks,
    scn.is_current,
    scn.row_version,
    scn.created_by,
    private.staff_display_name(scn.created_by) AS created_by_name,
    scn.created_at,
    scn.updated_at
   FROM fleet.ship_class_notation scn
     JOIN fleet.ship s ON s.id = scn.ship_id
     JOIN core.class_notation cn ON cn.id = scn.notation_id
     JOIN core.notation_group ng ON ng.id = cn.group_id
     LEFT JOIN core.class_status cs ON cs.code::text = s.class_status::text;

DROP VIEW IF EXISTS ship_survey_audits RESTRICT;

CREATE OR REPLACE VIEW ship_survey_audits WITH (security_invoker=true) AS
 SELECT sa.id,
    sa.ship_id,
    sa.org_id,
    sa.certificate_type_code,
    sa.certificate_id,
    sa.survey_catalog_id,
    sa.ship_class_notation_id,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    sac.item_kind,
    sa.description,
    sa.last_held_date,
    sa.place_held,
    sa.next_due_date,
    sa.postponement_date,
    sa.schedule_status,
    sas.name AS schedule_status_name,
    sa.range_from_date,
    sa.range_to_date,
    sa.fee,
    sa.is_ordered,
    sa.is_active,
    sa.created_at,
    sa.updated_at,
    sac.is_periodical AS survey_catalog_is_periodical
   FROM fleet.survey_audit sa
     LEFT JOIN core.survey_audit_catalog sac ON sac.id = sa.survey_catalog_id
     LEFT JOIN core.survey_audit_status sas ON sas.code::text = sa.schedule_status::text;

CREATE OR REPLACE VIEW class_statuses WITH (security_invoker=true) AS
 SELECT code,
    name,
    suspends_notations
   FROM core.class_status
  ORDER BY code;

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
    s.breakdown_template_id,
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
    private.compose_ship_class_string(s.id) AS composed_class_string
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
     LEFT JOIN core.breakdown_template bt ON bt.id = s.breakdown_template_id;

CREATE OR REPLACE FUNCTION ship_certificate_create(
    p_ship_id uuid,
    p_cert_code text,
    p_issue_date date,
    p_issuing_society_code text DEFAULT 'CCS',
    p_status text DEFAULT 'V',
    p_validity_type text DEFAULT 'F',
    p_category text DEFAULT 'IC',
    p_internal_category text DEFAULT 'ST',
    p_expiry_date date DEFAULT NULL,
    p_extended_date date DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_remarks text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_role text := coalesce(private.active_role(), '');
  v_ship fleet.ship;
  v_cert_desc text;
  v_desc text;
begin
  v_role := private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('certificate.issue');

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  select description into v_cert_desc
    from core.certificate_type
   where code = p_cert_code;
  if not found then
    raise exception 'certificate_type_not_found' using errcode = 'P0002';
  end if;

  if p_issue_date is null then
    raise exception 'issue_date_required' using errcode = '22023';
  end if;
  if p_expiry_date is not null and p_expiry_date < p_issue_date then
    raise exception 'invalid_dates: expiry_date must be >= issue_date' using errcode = '22023';
  end if;
  if p_extended_date is not null and p_expiry_date is not null and p_extended_date < p_expiry_date then
    raise exception 'invalid_dates: extended_date must be >= expiry_date' using errcode = '22023';
  end if;

  v_desc := left(coalesce(nullif(btrim(p_description), ''), v_cert_desc), 120);

  perform private.set_change_context('Recorded vessel certificate');

  insert into fleet.certificate (
    ship_id,
    status,
    remarks,
    issuing_society_code,
    cert_code,
    validity_type,
    category,
    internal_category,
    description,
    issue_date,
    expiry_date,
    extended_date,
    class_notation_text,
    created_by,
    updated_by
  ) values (
    p_ship_id,
    coalesce(nullif(btrim(p_status), ''), 'V'),
    nullif(btrim(p_remarks), ''),
    coalesce(nullif(btrim(p_issuing_society_code), ''), 'CCS'),
    p_cert_code,
    coalesce(nullif(btrim(p_validity_type), ''), 'F'),
    coalesce(nullif(btrim(p_category), ''), 'IC'),
    coalesce(nullif(btrim(p_internal_category), ''), 'ST'),
    v_desc,
    p_issue_date,
    p_expiry_date,
    p_extended_date,
    case when p_cert_code = 'CL' then private.compose_ship_class_string(p_ship_id) else null end,
    private.uid(),
    private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'fleet.certificate.created',
    'success',
    'certificate',
    v_id,
    v_ship.responsible_office_unit_id,
    null,
    jsonb_build_object(
      'ship_id', p_ship_id,
      'cert_code', p_cert_code,
      'issue_date', p_issue_date,
      'expiry_date', p_expiry_date
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_detail(
    p_ship_id uuid
)
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  select case
    when exists (select 1 from api.ships s where s.id = p_ship_id) then
      jsonb_build_object(
        'ship', (select to_jsonb(s) from api.ships s where s.id = p_ship_id),
        'parties', coalesce((
          select jsonb_agg(to_jsonb(p) order by p.party_role)
          from api.ship_parties p
          where p.ship_id = p_ship_id
        ), '[]'::jsonb),
        'composedClassString', private.compose_ship_class_string(p_ship_id),
        'notationAdvisories', private.ship_notation_advisories(p_ship_id),
        'notations', coalesce((
          select jsonb_agg(to_jsonb(n) order by n.group_display_order, n.display_order, n.notation_code)
          from api.ship_class_notations n
          where n.ship_id = p_ship_id
        ), '[]'::jsonb),
        'notationEvents', coalesce((
          select jsonb_agg(to_jsonb(e) order by e.occurred_at desc)
          from api.ship_class_notation_public_events e
          where e.ship_id = p_ship_id
        ), '[]'::jsonb),
        'certificates', coalesce((
          select jsonb_agg(to_jsonb(c) order by c.expiry_date)
          from api.ship_certificates c
          where c.ship_id = p_ship_id
        ), '[]'::jsonb),
        'surveyAudits', coalesce((
          select jsonb_agg(to_jsonb(a) order by a.next_due_date)
          from api.ship_survey_audits a
          where a.ship_id = p_ship_id
        ), '[]'::jsonb),
        'findings', coalesce((
          select jsonb_agg(to_jsonb(f) order by f.date_issued desc)
          from api.ship_finding_comments f
          where f.ship_id = p_ship_id
        ), '[]'::jsonb),
        'breakdowns', coalesce((
          select jsonb_agg(to_jsonb(b) order by b.revision desc)
          from api.ship_breakdowns b
          where b.ship_id = p_ship_id
        ), '[]'::jsonb),
        'breakdownNodes', coalesce((
          select jsonb_agg(to_jsonb(n) order by n.level, n.sort_order)
          from api.ship_breakdown_nodes n
          where n.ship_id = p_ship_id
        ), '[]'::jsonb),
        'breakdownParticulars', coalesce((
          select jsonb_agg(to_jsonb(p) order by p.sort_order)
          from api.ship_breakdown_node_particulars p
          where p.ship_id = p_ship_id
        ), '[]'::jsonb),
        'surveyRequests', coalesce((
          select jsonb_agg(to_jsonb(r) order by r.created_at desc)
          from api.survey_requests r
          where r.ship_id = p_ship_id
        ), '[]'::jsonb)
      )
    else null
  end;
$$;

GRANT EXECUTE ON FUNCTION class_notation_delete(p_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_notation_delete(p_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION class_notation_delete(p_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION class_notation_parameter_delete(p_parameter_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_notation_parameter_delete(p_parameter_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION class_notation_parameter_delete(p_parameter_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION class_notation_parameter_upsert(p_id integer, p_notation_id integer, p_param_key text, p_label text, p_data_type text, p_unit text, p_allowed_values text[], p_min_value numeric, p_max_value numeric, p_regex_pattern text, p_is_required boolean, p_default_value text, p_display_order integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_notation_parameter_upsert(p_id integer, p_notation_id integer, p_param_key text, p_label text, p_data_type text, p_unit text, p_allowed_values text[], p_min_value numeric, p_max_value numeric, p_regex_pattern text, p_is_required boolean, p_default_value text, p_display_order integer) TO int_manager;

GRANT EXECUTE ON FUNCTION class_notation_parameter_upsert(p_id integer, p_notation_id integer, p_param_key text, p_label text, p_data_type text, p_unit text, p_allowed_values text[], p_min_value numeric, p_max_value numeric, p_regex_pattern text, p_is_required boolean, p_default_value text, p_display_order integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION class_notation_survey_requirement_delete(p_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_notation_survey_requirement_delete(p_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION class_notation_survey_requirement_delete(p_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION class_notation_survey_requirement_upsert(p_notation_id integer, p_survey_catalog_id integer, p_is_prerequisite_for_assignment boolean, p_period_months integer, p_remarks text, p_is_active boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_notation_survey_requirement_upsert(p_notation_id integer, p_survey_catalog_id integer, p_is_prerequisite_for_assignment boolean, p_period_months integer, p_remarks text, p_is_active boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION class_notation_survey_requirement_upsert(p_notation_id integer, p_survey_catalog_id integer, p_is_prerequisite_for_assignment boolean, p_period_months integer, p_remarks text, p_is_active boolean) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_required_qualification_code text, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[]) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_required_qualification_code text, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[]) TO int_manager;

GRANT EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_required_qualification_code text, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[]) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION notation_compatibility_delete(p_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION notation_compatibility_delete(p_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION notation_compatibility_delete(p_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION notation_compatibility_upsert(p_notation_id integer, p_related_notation_id integer, p_compatibility_type text, p_description text, p_is_active boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION notation_compatibility_upsert(p_notation_id integer, p_related_notation_id integer, p_compatibility_type text, p_description text, p_is_active boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION notation_compatibility_upsert(p_notation_id integer, p_related_notation_id integer, p_compatibility_type text, p_description text, p_is_active boolean) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION notation_group_rendering_delete(p_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION notation_group_rendering_delete(p_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION notation_group_rendering_delete(p_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION notation_group_rendering_upsert(p_group_id integer, p_separator_before text, p_separator_within text, p_prefix text, p_suffix text, p_display_order integer, p_is_active boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION notation_group_rendering_upsert(p_group_id integer, p_separator_before text, p_separator_within text, p_prefix text, p_suffix text, p_display_order integer, p_is_active boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION notation_group_rendering_upsert(p_group_id integer, p_separator_before text, p_separator_within text, p_prefix text, p_suffix text, p_display_order integer, p_is_active boolean) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_notation_amend_parameters(p_ship_class_notation_id uuid, p_expected_row_version integer, p_parameter_values jsonb, p_reason_code text, p_reason_text text, p_effective_date date, p_internal_note text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_notation_amend_parameters(p_ship_class_notation_id uuid, p_expected_row_version integer, p_parameter_values jsonb, p_reason_code text, p_reason_text text, p_effective_date date, p_internal_note text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_notation_assign(p_ship_class_notation_id uuid, p_expected_row_version integer, p_assigned_date date, p_effective_date date, p_approval_reference text, p_job_id uuid, p_remarks text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_notation_assign(p_ship_class_notation_id uuid, p_expected_row_version integer, p_assigned_date date, p_effective_date date, p_approval_reference text, p_job_id uuid, p_remarks text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_notation_bulk_transfer(p_ship_id uuid, p_items jsonb, p_survey_request_id uuid, p_remarks text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_notation_bulk_transfer(p_ship_id uuid, p_items jsonb, p_survey_request_id uuid, p_remarks text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_notation_bulk_transfer(p_ship_id uuid, p_items jsonb, p_survey_request_id uuid, p_remarks text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_notation_cancel(p_ship_class_notation_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text, p_internal_note text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_notation_cancel(p_ship_class_notation_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text, p_internal_note text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_notation_cancel(p_ship_class_notation_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text, p_internal_note text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_notation_convert(p_ship_class_notation_id uuid, p_expected_row_version integer, p_target_notation_id integer, p_parameter_values jsonb, p_reason_code text, p_reason_text text, p_effective_date date, p_approval_reference text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_notation_convert(p_ship_class_notation_id uuid, p_expected_row_version integer, p_target_notation_id integer, p_parameter_values jsonb, p_reason_code text, p_reason_text text, p_effective_date date, p_approval_reference text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_notation_reinstate(p_ship_class_notation_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text, p_effective_date date, p_approval_reference text, p_job_id uuid, p_internal_note text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_notation_reinstate(p_ship_class_notation_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text, p_effective_date date, p_approval_reference text, p_job_id uuid, p_internal_note text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_notation_request(p_ship_id uuid, p_notation_id integer, p_parameter_values jsonb, p_effective_date date, p_expiry_date date, p_display_order integer, p_survey_request_id uuid, p_remarks text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_notation_request(p_ship_id uuid, p_notation_id integer, p_parameter_values jsonb, p_effective_date date, p_expiry_date date, p_display_order integer, p_survey_request_id uuid, p_remarks text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_notation_request(p_ship_id uuid, p_notation_id integer, p_parameter_values jsonb, p_effective_date date, p_expiry_date date, p_display_order integer, p_survey_request_id uuid, p_remarks text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_notation_suspend(p_ship_class_notation_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text, p_effective_date date, p_finding_id uuid, p_internal_note text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_notation_suspend(p_ship_class_notation_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text, p_effective_date date, p_finding_id uuid, p_internal_note text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_notation_suspend(p_ship_class_notation_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text, p_effective_date date, p_finding_id uuid, p_internal_note text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_notation_withdraw(p_ship_class_notation_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text, p_effective_date date, p_internal_note text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_notation_withdraw(p_ship_class_notation_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text, p_effective_date date, p_internal_note text) TO int_manager;

GRANT SELECT ON TABLE class_notation_parameters TO ext_user;

GRANT SELECT ON TABLE class_notation_parameters TO int_auditor;

GRANT SELECT ON TABLE class_notation_parameters TO int_compliance;

GRANT SELECT ON TABLE class_notation_parameters TO int_coordinator;

GRANT SELECT ON TABLE class_notation_parameters TO int_finance;

GRANT SELECT ON TABLE class_notation_parameters TO int_hr;

GRANT SELECT ON TABLE class_notation_parameters TO int_manager;

GRANT SELECT ON TABLE class_notation_parameters TO int_surveyor;

GRANT SELECT ON TABLE class_notation_parameters TO int_sysadmin;

GRANT SELECT ON TABLE class_notation_parameters TO int_training;

GRANT SELECT ON TABLE class_notation_parameters TO int_viewer;

GRANT SELECT ON TABLE class_notation_ship_types TO ext_user;

GRANT SELECT ON TABLE class_notation_ship_types TO int_auditor;

GRANT SELECT ON TABLE class_notation_ship_types TO int_compliance;

GRANT SELECT ON TABLE class_notation_ship_types TO int_coordinator;

GRANT SELECT ON TABLE class_notation_ship_types TO int_finance;

GRANT SELECT ON TABLE class_notation_ship_types TO int_hr;

GRANT SELECT ON TABLE class_notation_ship_types TO int_manager;

GRANT SELECT ON TABLE class_notation_ship_types TO int_surveyor;

GRANT SELECT ON TABLE class_notation_ship_types TO int_sysadmin;

GRANT SELECT ON TABLE class_notation_ship_types TO int_training;

GRANT SELECT ON TABLE class_notation_ship_types TO int_viewer;

GRANT SELECT ON TABLE class_notation_survey_requirements TO ext_user;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_auditor;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_compliance;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_coordinator;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_finance;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_hr;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_manager;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_surveyor;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_sysadmin;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_training;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_viewer;

GRANT SELECT ON TABLE class_notations TO ext_user;

GRANT SELECT ON TABLE class_notations TO int_auditor;

GRANT SELECT ON TABLE class_notations TO int_compliance;

GRANT SELECT ON TABLE class_notations TO int_coordinator;

GRANT SELECT ON TABLE class_notations TO int_finance;

GRANT SELECT ON TABLE class_notations TO int_hr;

GRANT SELECT ON TABLE class_notations TO int_manager;

GRANT SELECT ON TABLE class_notations TO int_surveyor;

GRANT SELECT ON TABLE class_notations TO int_sysadmin;

GRANT SELECT ON TABLE class_notations TO int_training;

GRANT SELECT ON TABLE class_notations TO int_viewer;

GRANT SELECT ON TABLE notation_compatibilities TO ext_user;

GRANT SELECT ON TABLE notation_compatibilities TO int_auditor;

GRANT SELECT ON TABLE notation_compatibilities TO int_compliance;

GRANT SELECT ON TABLE notation_compatibilities TO int_coordinator;

GRANT SELECT ON TABLE notation_compatibilities TO int_finance;

GRANT SELECT ON TABLE notation_compatibilities TO int_hr;

GRANT SELECT ON TABLE notation_compatibilities TO int_manager;

GRANT SELECT ON TABLE notation_compatibilities TO int_surveyor;

GRANT SELECT ON TABLE notation_compatibilities TO int_sysadmin;

GRANT SELECT ON TABLE notation_compatibilities TO int_training;

GRANT SELECT ON TABLE notation_compatibilities TO int_viewer;

GRANT SELECT ON TABLE notation_group_renderings TO ext_user;

GRANT SELECT ON TABLE notation_group_renderings TO int_auditor;

GRANT SELECT ON TABLE notation_group_renderings TO int_compliance;

GRANT SELECT ON TABLE notation_group_renderings TO int_coordinator;

GRANT SELECT ON TABLE notation_group_renderings TO int_finance;

GRANT SELECT ON TABLE notation_group_renderings TO int_hr;

GRANT SELECT ON TABLE notation_group_renderings TO int_manager;

GRANT SELECT ON TABLE notation_group_renderings TO int_surveyor;

GRANT SELECT ON TABLE notation_group_renderings TO int_sysadmin;

GRANT SELECT ON TABLE notation_group_renderings TO int_training;

GRANT SELECT ON TABLE notation_group_renderings TO int_viewer;

GRANT SELECT ON TABLE notation_groups TO ext_user;

GRANT SELECT ON TABLE notation_groups TO int_auditor;

GRANT SELECT ON TABLE notation_groups TO int_compliance;

GRANT SELECT ON TABLE notation_groups TO int_coordinator;

GRANT SELECT ON TABLE notation_groups TO int_finance;

GRANT SELECT ON TABLE notation_groups TO int_hr;

GRANT SELECT ON TABLE notation_groups TO int_manager;

GRANT SELECT ON TABLE notation_groups TO int_surveyor;

GRANT SELECT ON TABLE notation_groups TO int_sysadmin;

GRANT SELECT ON TABLE notation_groups TO int_training;

GRANT SELECT ON TABLE notation_groups TO int_viewer;

GRANT SELECT ON TABLE notation_status_reasons TO ext_user;

GRANT SELECT ON TABLE notation_status_reasons TO int_auditor;

GRANT SELECT ON TABLE notation_status_reasons TO int_compliance;

GRANT SELECT ON TABLE notation_status_reasons TO int_coordinator;

GRANT SELECT ON TABLE notation_status_reasons TO int_finance;

GRANT SELECT ON TABLE notation_status_reasons TO int_hr;

GRANT SELECT ON TABLE notation_status_reasons TO int_manager;

GRANT SELECT ON TABLE notation_status_reasons TO int_surveyor;

GRANT SELECT ON TABLE notation_status_reasons TO int_sysadmin;

GRANT SELECT ON TABLE notation_status_reasons TO int_training;

GRANT SELECT ON TABLE notation_status_reasons TO int_viewer;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_auditor;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_compliance;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_coordinator;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_finance;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_hr;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_manager;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_surveyor;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_sysadmin;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_training;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_viewer;

GRANT SELECT ON TABLE ship_certificates TO ext_user;

GRANT SELECT ON TABLE ship_certificates TO int_auditor;

GRANT SELECT ON TABLE ship_certificates TO int_compliance;

GRANT SELECT ON TABLE ship_certificates TO int_coordinator;

GRANT SELECT ON TABLE ship_certificates TO int_finance;

GRANT SELECT ON TABLE ship_certificates TO int_hr;

GRANT SELECT ON TABLE ship_certificates TO int_manager;

GRANT SELECT ON TABLE ship_certificates TO int_surveyor;

GRANT SELECT ON TABLE ship_certificates TO int_sysadmin;

GRANT SELECT ON TABLE ship_certificates TO int_training;

GRANT SELECT ON TABLE ship_certificates TO int_viewer;

GRANT SELECT ON TABLE ship_class_notation_events TO int_auditor;

GRANT SELECT ON TABLE ship_class_notation_events TO int_compliance;

GRANT SELECT ON TABLE ship_class_notation_events TO int_coordinator;

GRANT SELECT ON TABLE ship_class_notation_events TO int_finance;

GRANT SELECT ON TABLE ship_class_notation_events TO int_hr;

GRANT SELECT ON TABLE ship_class_notation_events TO int_manager;

GRANT SELECT ON TABLE ship_class_notation_events TO int_surveyor;

GRANT SELECT ON TABLE ship_class_notation_events TO int_sysadmin;

GRANT SELECT ON TABLE ship_class_notation_events TO int_training;

GRANT SELECT ON TABLE ship_class_notation_events TO int_viewer;

GRANT SELECT ON TABLE ship_class_notation_public_events TO ext_user;

GRANT SELECT ON TABLE ship_class_notation_public_events TO int_auditor;

GRANT SELECT ON TABLE ship_class_notation_public_events TO int_compliance;

GRANT SELECT ON TABLE ship_class_notation_public_events TO int_coordinator;

GRANT SELECT ON TABLE ship_class_notation_public_events TO int_finance;

GRANT SELECT ON TABLE ship_class_notation_public_events TO int_hr;

GRANT SELECT ON TABLE ship_class_notation_public_events TO int_manager;

GRANT SELECT ON TABLE ship_class_notation_public_events TO int_surveyor;

GRANT SELECT ON TABLE ship_class_notation_public_events TO int_sysadmin;

GRANT SELECT ON TABLE ship_class_notation_public_events TO int_training;

GRANT SELECT ON TABLE ship_class_notation_public_events TO int_viewer;

GRANT SELECT ON TABLE ship_class_notations TO ext_user;

GRANT SELECT ON TABLE ship_class_notations TO int_auditor;

GRANT SELECT ON TABLE ship_class_notations TO int_compliance;

GRANT SELECT ON TABLE ship_class_notations TO int_coordinator;

GRANT SELECT ON TABLE ship_class_notations TO int_finance;

GRANT SELECT ON TABLE ship_class_notations TO int_hr;

GRANT SELECT ON TABLE ship_class_notations TO int_manager;

GRANT SELECT ON TABLE ship_class_notations TO int_surveyor;

GRANT SELECT ON TABLE ship_class_notations TO int_sysadmin;

GRANT SELECT ON TABLE ship_class_notations TO int_training;

GRANT SELECT ON TABLE ship_class_notations TO int_viewer;

GRANT SELECT ON TABLE ship_survey_audits TO ext_user;

GRANT SELECT ON TABLE ship_survey_audits TO int_auditor;

GRANT SELECT ON TABLE ship_survey_audits TO int_compliance;

GRANT SELECT ON TABLE ship_survey_audits TO int_coordinator;

GRANT SELECT ON TABLE ship_survey_audits TO int_finance;

GRANT SELECT ON TABLE ship_survey_audits TO int_hr;

GRANT SELECT ON TABLE ship_survey_audits TO int_manager;

GRANT SELECT ON TABLE ship_survey_audits TO int_surveyor;

GRANT SELECT ON TABLE ship_survey_audits TO int_sysadmin;

GRANT SELECT ON TABLE ship_survey_audits TO int_training;

GRANT SELECT ON TABLE ship_survey_audits TO int_viewer;
