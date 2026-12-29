-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) FROM ext_user;

REVOKE EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) FROM int_finance;

REVOKE EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) FROM int_hr;

REVOKE EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) FROM int_manager;

REVOKE EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) FROM int_training;

REVOKE EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) FROM int_viewer;

DROP FUNCTION IF EXISTS render_notation_token(text, text, boolean, text, jsonb);

CREATE OR REPLACE FUNCTION render_notation_token(
    p_notation_code text,
    p_notation_symbol text,
    p_is_parameterized boolean,
    p_parameter_template text,
    p_parameter_values jsonb,
    p_construction_mark text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
declare
  v_result text;
  v_rec record;
  v_mark text := nullif(btrim(coalesce(p_construction_mark, '')), '');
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
    -- Strip any unpopulated optional {param_key} placeholders and clean empty delimiters
    v_result := regexp_replace(v_result, '\{[a-zA-Z0-9_]+\}', '', 'g');
    v_result := regexp_replace(v_result, '\(\s*,?\s*\)', '', 'g');
    v_result := regexp_replace(v_result, '\[\s*,?\s*\]', '', 'g');
    v_result := regexp_replace(v_result, ',\s*([\)\]])', '\1', 'g');
    v_result := regexp_replace(v_result, '([\(\[])\s*,\s*', '\1', 'g');
    v_result := regexp_replace(v_result, '\s{2,}', ' ', 'g');
    v_result := btrim(v_result, ' -');
  else
    v_result := coalesce(nullif(btrim(coalesce(p_notation_symbol, '')), ''), p_notation_code);
  end if;

  if v_mark is not null then
    return v_mark || v_result;
  end if;
  return v_result;
end;
$$;

REVOKE EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb, p_construction_mark text) FROM PUBLIC;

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
          scn.parameter_values,
          scn.construction_mark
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

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb, p_construction_mark text) TO ext_user;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb, p_construction_mark text) TO int_auditor;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb, p_construction_mark text) TO int_compliance;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb, p_construction_mark text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb, p_construction_mark text) TO int_finance;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb, p_construction_mark text) TO int_hr;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb, p_construction_mark text) TO int_manager;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb, p_construction_mark text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb, p_construction_mark text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb, p_construction_mark text) TO int_training;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb, p_construction_mark text) TO int_viewer;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER TABLE class_notation ADD COLUMN supports_construction_mark boolean DEFAULT false NOT NULL;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER TABLE ship_class_notation
ADD COLUMN construction_mark varchar(10) CONSTRAINT ship_class_notation_construction_mark_ck CHECK (construction_mark IS NULL OR (construction_mark::text IN ('✠'::character varying, '✠·'::character varying, '●'::character varying)));

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[]) TO PUBLIC;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) TO PUBLIC;

GRANT EXECUTE ON FUNCTION ship_notation_request(p_ship_id uuid, p_notation_id integer, p_parameter_values jsonb, p_effective_date date, p_expiry_date date, p_display_order integer, p_survey_request_id uuid, p_remarks text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[]) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[]) FROM int_manager;

REVOKE EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[]) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) FROM ext_user;

REVOKE EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) FROM int_finance;

REVOKE EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) FROM int_hr;

REVOKE EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) FROM int_manager;

REVOKE EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) FROM int_training;

REVOKE EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid) FROM int_viewer;

REVOKE EXECUTE ON FUNCTION ship_notation_request(p_ship_id uuid, p_notation_id integer, p_parameter_values jsonb, p_effective_date date, p_expiry_date date, p_display_order integer, p_survey_request_id uuid, p_remarks text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION ship_notation_request(p_ship_id uuid, p_notation_id integer, p_parameter_values jsonb, p_effective_date date, p_expiry_date date, p_display_order integer, p_survey_request_id uuid, p_remarks text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION ship_notation_request(p_ship_id uuid, p_notation_id integer, p_parameter_values jsonb, p_effective_date date, p_expiry_date date, p_display_order integer, p_survey_request_id uuid, p_remarks text) FROM int_surveyor;

DROP FUNCTION IF EXISTS ship_notation_request(uuid, integer, jsonb, date, date, integer, uuid, text);

DROP FUNCTION IF EXISTS ship_notation_preview_string(uuid, integer, jsonb, uuid);

DROP FUNCTION IF EXISTS class_notation_upsert(integer, integer, integer, text, text, text, text, boolean, text, text, text, date, boolean, boolean, date, date, integer, boolean, integer, text[]);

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
    p_effective_from date DEFAULT NULL,
    p_superseded_date date DEFAULT NULL,
    p_superseded_by integer DEFAULT NULL,
    p_is_active boolean DEFAULT true,
    p_display_order integer DEFAULT 0,
    p_ship_type_codes text[] DEFAULT NULL,
    p_supports_construction_mark boolean DEFAULT false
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

  if p_id is null then
    insert into core.class_notation (
      group_id, notation_code, notation_symbol, notation_name,
      description, is_parameterized, parameter_template, applicable_rules,
      rule_reference, rule_edition, requires_design_review, requires_assignment_survey,
      supports_construction_mark, effective_from, superseded_date, superseded_by,
      is_active, display_order
    ) values (
      p_group_id, v_code, nullif(btrim(coalesce(p_notation_symbol, '')), ''), v_name,
      nullif(btrim(coalesce(p_description, '')), ''), coalesce(p_is_parameterized, false),
      nullif(btrim(coalesce(p_parameter_template, '')), ''),
      nullif(btrim(coalesce(p_applicable_rules, '')), ''),
      nullif(btrim(coalesce(p_rule_reference, '')), ''), p_rule_edition,
      coalesce(p_requires_design_review, false), coalesce(p_requires_assignment_survey, true),
      coalesce(p_supports_construction_mark, false), p_effective_from, p_superseded_date, p_superseded_by,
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
           supports_construction_mark = coalesce(p_supports_construction_mark, false),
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

CREATE OR REPLACE FUNCTION ship_notation_preview_string(
    p_ship_id uuid,
    p_add_notation_id integer DEFAULT NULL,
    p_add_parameter_values jsonb DEFAULT NULL,
    p_remove_ship_notation_id uuid DEFAULT NULL,
    p_add_construction_mark text DEFAULT NULL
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
  if not exists (select 1 from fleet.ship s where s.id = p_ship_id) then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  if private.active_role() = 'ext_user' then
    if not private.ext_can_read_ship(p_ship_id) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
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
        scn.construction_mark,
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
        p_add_construction_mark as construction_mark,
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
          c.parameter_values,
          c.construction_mark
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

CREATE OR REPLACE FUNCTION ship_notation_request(
    p_ship_id uuid,
    p_notation_id integer,
    p_parameter_values jsonb DEFAULT NULL,
    p_effective_date date DEFAULT NULL,
    p_expiry_date date DEFAULT NULL,
    p_display_order integer DEFAULT 0,
    p_survey_request_id uuid DEFAULT NULL,
    p_remarks text DEFAULT NULL,
    p_construction_mark text DEFAULT NULL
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

  select cn.notation_code, cn.supports_construction_mark
    into v_not
    from core.class_notation cn
   where cn.id = p_notation_id;

  if nullif(btrim(coalesce(p_construction_mark, '')), '') is not null
     and not coalesce(v_not.supports_construction_mark, false) then
    raise exception 'notation_does_not_support_construction_mark' using errcode = '22023';
  end if;

  insert into fleet.ship_class_notation (
    ship_id,
    notation_id,
    status,
    display_order,
    effective_date,
    expiry_date,
    parameter_values,
    construction_mark,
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
    nullif(btrim(coalesce(p_construction_mark, '')), ''),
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

REVOKE EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[], p_supports_construction_mark boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid, p_add_construction_mark text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_notation_request(p_ship_id uuid, p_notation_id integer, p_parameter_values jsonb, p_effective_date date, p_expiry_date date, p_display_order integer, p_survey_request_id uuid, p_remarks text, p_construction_mark text) FROM PUBLIC;

DROP VIEW IF EXISTS class_notations RESTRICT;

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
    cn.supports_construction_mark,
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
    cn.supports_construction_mark,
    scn.construction_mark,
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
    private.render_notation_token(cn.notation_code::text, cn.notation_symbol::text, cn.is_parameterized, cn.parameter_template::text, scn.parameter_values, scn.construction_mark::text) AS resolved_notation,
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

CREATE OR REPLACE VIEW notation_suspension_candidates WITH (security_invoker=true) AS
 SELECT scn.id AS ship_class_notation_id,
    scn.ship_id,
    s.name AS ship_name,
    s.imo_number,
    s.responsible_office_unit_id,
    cn.id AS notation_id,
    cn.notation_code,
    cn.notation_name,
    private.render_notation_token(cn.notation_code::text, cn.notation_symbol::text, cn.is_parameterized, cn.parameter_template::text, scn.parameter_values, scn.construction_mark::text) AS resolved_notation,
    'overdue_survey'::text AS trigger_kind,
    sa.id AS source_id,
    sa.description::text AS reference_label,
    COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) AS due_date,
    CURRENT_DATE - COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) AS overdue_days
   FROM fleet.ship_class_notation scn
     JOIN fleet.ship s ON s.id = scn.ship_id
     JOIN core.class_notation cn ON cn.id = scn.notation_id
     JOIN fleet.survey_audit sa ON sa.ship_class_notation_id = scn.id AND sa.is_active IS TRUE AND sa.satisfied_by_survey_audit_id IS NULL AND (sa.schedule_status::text = 'O'::text OR COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) < CURRENT_DATE)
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
    private.render_notation_token(cn.notation_code::text, cn.notation_symbol::text, cn.is_parameterized, cn.parameter_template::text, scn.parameter_values, scn.construction_mark::text) AS resolved_notation,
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
      p_remarks => coalesce(v_item ->> 'remarks', p_remarks, 'Transfer of Class bulk request'),
      p_construction_mark => v_item ->> 'construction_mark'
    );
    v_ids := array_append(v_ids, v_new_id);
  end loop;

  return jsonb_build_object(
    'createdIds', to_jsonb(v_ids),
    'count', array_length(v_ids, 1)
  );
end;
$$;

GRANT EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[], p_supports_construction_mark boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[], p_supports_construction_mark boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[], p_supports_construction_mark boolean) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid, p_add_construction_mark text) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid, p_add_construction_mark text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid, p_add_construction_mark text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid, p_add_construction_mark text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid, p_add_construction_mark text) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid, p_add_construction_mark text) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid, p_add_construction_mark text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid, p_add_construction_mark text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid, p_add_construction_mark text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid, p_add_construction_mark text) TO int_training;

GRANT EXECUTE ON FUNCTION ship_notation_preview_string(p_ship_id uuid, p_add_notation_id integer, p_add_parameter_values jsonb, p_remove_ship_notation_id uuid, p_add_construction_mark text) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_notation_request(p_ship_id uuid, p_notation_id integer, p_parameter_values jsonb, p_effective_date date, p_expiry_date date, p_display_order integer, p_survey_request_id uuid, p_remarks text, p_construction_mark text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_notation_request(p_ship_id uuid, p_notation_id integer, p_parameter_values jsonb, p_effective_date date, p_expiry_date date, p_display_order integer, p_survey_request_id uuid, p_remarks text, p_construction_mark text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_notation_request(p_ship_id uuid, p_notation_id integer, p_parameter_values jsonb, p_effective_date date, p_expiry_date date, p_display_order integer, p_survey_request_id uuid, p_remarks text, p_construction_mark text) TO int_surveyor;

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

GRANT SELECT ON TABLE api.notation_suspension_candidates TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer;
