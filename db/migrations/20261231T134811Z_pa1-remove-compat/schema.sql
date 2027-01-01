-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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

CREATE OR REPLACE FUNCTION normalize_cert_matrix_operation(
    p_operation_code text
)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
AS $$
begin
  if p_operation_code in ('full_term', 'short_term', 'conditional', 'endorse', 'extend', 'exemption') then
    return p_operation_code;
  end if;
  raise exception 'invalid_operation_code' using errcode = '22023';
end;
$$;

CREATE OR REPLACE FUNCTION user_has_active_qualification(
    p_user_id uuid,
    p_action_code text
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select exists (
    select 1
      from qual.staff_matrix_entry sme
      join qual.matrix_row r on r.code = sme.row_code
     where sme.user_id = p_user_id
       and sme.revoked_at is null
       and sme.status = 'active'
       and sme.valid @> now()
       and (
         (p_action_code = 'survey.report.release'
           and r.section in ('class', 'class_module', 'statutory')
           and sme.level in ('Q', 'L'))
         or (p_action_code = 'survey.report.countersign'
           and r.section in ('class', 'class_module', 'statutory')
           and sme.level = 'L')
         or (p_action_code = 'audit_trail.report.release'
           and (r.section = 'auditor' or r.code in ('ISM', 'ISPS', 'MLC'))
           and sme.level in ('Q', 'L'))
         or (p_action_code = 'plan.drawing.approve'
           and (r.section = 'plan_approval' or r.code like 'PA_%')
           and sme.level in ('Q', 'L'))
         or (p_action_code in ('mts.report.technical_review', 'mts.condition_of_class.approve')
           and (
             ((r.section = 'plan_approval' or r.code like 'PA_%') and sme.level in ('Q', 'L'))
             or (r.section in ('class', 'class_module', 'statutory') and sme.level = 'L')
           ))
       )
  );
$$;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER TABLE checklist_item DROP COLUMN required_notation_id;

DROP INDEX IF EXISTS checklist_item_notation_ix;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text, p_target_space_type text, p_target_equipment_type text, p_expected_row_version integer) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text, p_target_space_type text, p_target_equipment_type text, p_expected_row_version integer) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text, p_target_space_type text, p_target_equipment_type text, p_expected_row_version integer) FROM int_manager;

REVOKE EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text, p_target_space_type text, p_target_equipment_type text, p_expected_row_version integer) FROM int_sysadmin;

DROP FUNCTION IF EXISTS checklist_item_upsert(integer, integer, text, text, text, integer, text, boolean, integer, integer, text, text, text, integer);

CREATE OR REPLACE FUNCTION checklist_item_upsert(
    p_section_id integer,
    p_item_number integer,
    p_content text,
    p_code text DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_reg_reference text DEFAULT NULL,
    p_is_mandatory boolean DEFAULT true,
    p_sort_order integer DEFAULT 0,
    p_item_id integer DEFAULT NULL,
    p_completion_stage text DEFAULT NULL,
    p_target_space_type text DEFAULT NULL,
    p_target_equipment_type text DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id integer;
  v_sec_default_stage text;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.set_change_context('Upsert checklist item', null);

  if p_item_id is null then
    select cs.default_completion_stage into v_sec_default_stage
      from core.checklist_section cs
     where cs.id = p_section_id;

    insert into core.checklist_item (
      section_id, code, item_number, content, description,
      target_space_type, target_equipment_type,
      reg_reference, is_mandatory, completion_stage, sort_order
    ) values (
      p_section_id, nullif(btrim(p_code), ''), p_item_number, left(p_content, 1000), p_description,
      nullif(btrim(p_target_space_type), ''), nullif(btrim(p_target_equipment_type), ''),
      p_reg_reference, coalesce(p_is_mandatory, true),
      coalesce(nullif(btrim(p_completion_stage), ''), v_sec_default_stage, 'after_approval'),
      coalesce(p_sort_order, 0)
    ) returning id into v_id;
  else
    if p_expected_row_version is not null and exists (
      select 1 from core.checklist_item ci
       where ci.id = p_item_id
         and ci.row_version <> p_expected_row_version
    ) then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;
    update core.checklist_item
       set code = nullif(btrim(p_code), ''),
           item_number = p_item_number,
           content = left(p_content, 1000),
           description = p_description,
           target_space_type = nullif(btrim(p_target_space_type), ''),
           target_equipment_type = nullif(btrim(p_target_equipment_type), ''),
           reg_reference = p_reg_reference,
           is_mandatory = coalesce(p_is_mandatory, true),
           completion_stage = coalesce(nullif(btrim(p_completion_stage), ''), completion_stage),
           sort_order = coalesce(p_sort_order, 0),
           updated_at = now(),
           row_version = row_version + 1
     where id = p_item_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

REVOKE EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text, p_target_space_type text, p_target_equipment_type text, p_expected_row_version integer) FROM PUBLIC;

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
      'defaultCompletionStage', cs.default_completion_stage,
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
      template_version_id, code, section_number, title, description, default_completion_stage, sort_order, is_active
    ) values (
      v_new_ver_id, v_sec.code, v_sec.section_number, v_sec.title, v_sec.description, v_sec.default_completion_stage, v_sec.sort_order, v_sec.is_active
    ) returning id into v_new_sec_id;

    insert into core.checklist_section_condition (
      section_id, condition_type, condition_operator, condition_value, condition_group
    )
    select
      v_new_sec_id, condition_type, condition_operator, condition_value, condition_group
    from core.checklist_section_condition
    where section_id = v_sec.id
    order by condition_group, id;

    insert into core.checklist_section_include (
      section_id, include_template_code, include_section_code, exclude_item_codes, sort_order, is_active
    )
    select
      v_new_sec_id, include_template_code, include_section_code, exclude_item_codes, sort_order, is_active
    from core.checklist_section_include
    where section_id = v_sec.id
    order by sort_order, id;

    for v_item in
      select * from core.checklist_item
       where section_id = v_sec.id
       order by sort_order, item_number, id
    loop
      insert into core.checklist_item (
        section_id, code, item_number, content, description,
        target_space_type, target_equipment_type, reg_reference,
        is_mandatory, completion_stage, sort_order, is_active
      ) values (
        v_new_sec_id, v_item.code, v_item.item_number, v_item.content, v_item.description,
        v_item.target_space_type, v_item.target_equipment_type, v_item.reg_reference,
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

CREATE OR REPLACE FUNCTION job_assignable_staff(
    p_job_id uuid
)
RETURNS TABLE(id uuid, display_name text, unit_id uuid, unit_code text, unit_name text, job_title_code text, job_title_label text, job_family text, grade integer, scope_tier text, can_lead boolean, can_review boolean, has_countersign_qual boolean, has_release_qual boolean, qualifications text[], monitoring_status text, next_monitoring_due date, flag_codes text[], matrix_match_status text, matrix_matched_cells text[], matrix_missing_cells text[], has_suspended_matrix boolean)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_role text := private.active_role();
  v_target_unit uuid;
  v_parent_unit uuid;
  v_req_created_by uuid;
begin
  if v_role not in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor', 'int_sysadmin') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_job from survey.job j where j.id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  v_target_unit := coalesce(v_job.handling_unit_id, v_job.office_unit_id);
  if v_role <> 'int_sysadmin' then
    if not (
      v_job.office_unit_id = any (private.my_handling_offices())
      or (v_job.handling_unit_id is not null and v_job.handling_unit_id = any (private.my_handling_offices()))
    ) then
      perform private.assert_in_scope(v_target_unit);
    end if;
  end if;

  select u.parent_id into v_parent_unit from core.org_unit u where u.id = v_target_unit;

  if v_job.survey_request_id is not null then
    select sr.created_by into v_req_created_by
      from survey.survey_request sr
      join iam.app_user u on u.id = sr.created_by and u.kind = 'internal'
     where sr.id = v_job.survey_request_id;
  elsif v_job.job_type = 'manual_support' then
    v_req_created_by := v_job.created_by;
  end if;

  return query
  with active_pos as (
    select distinct on (sp.user_id)
      sp.user_id,
      sp.unit_id,
      ou.code as unit_code,
      ou.name as unit_name,
      ou.parent_id as unit_parent_id,
      sp.job_title_code,
      jt.label_en as job_title_label,
      sp.job_family,
      jt.grade
    from iam.staff_position sp
    join iam.job_title jt on jt.code = sp.job_title_code
    join core.org_unit ou on ou.id = sp.unit_id
    where sp.valid @> now()
    order by sp.user_id, jt.grade desc, sp.unit_id
  ),
  active_roles as (
    select
      ra.user_id,
      coalesce(bool_or(ra.db_role = 'int_surveyor'), false) as has_surveyor_role,
      coalesce(bool_or(ra.db_role = 'int_auditor'), false) as has_auditor_role,
      coalesce(bool_or(ra.db_role in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor')), false) as has_ops_role
    from iam.role_assignment ra
    where ra.valid @> now()
      and ra.revoked_at is null
    group by ra.user_id
  ),
  active_quals as (
    select
      sme.user_id,
      array_agg(distinct sme.row_code || ':' || sme.col_code || ':' || sme.level order by sme.row_code || ':' || sme.col_code || ':' || sme.level) as qual_codes,
      coalesce(bool_or(r.section in ('class', 'class_module', 'statutory') and sme.level in ('Q', 'L')), false) as has_survey_release,
      coalesce(bool_or(r.section in ('class', 'class_module', 'statutory') and sme.level = 'L'), false) as has_survey_countersign,
      coalesce(bool_or(r.code in ('ISM', 'ISPS', 'MLC') and sme.level in ('Q', 'L')), false) as has_audit_release,
      coalesce(bool_or((r.section = 'plan_approval' or r.code like 'PA_%') and sme.level in ('Q', 'L')), false) as has_plan_approve
    from qual.staff_matrix_entry sme
    join qual.matrix_row r on r.code = sme.row_code
    where sme.revoked_at is null
      and sme.status = 'active'
      and sme.valid @> now()
    group by sme.user_id
  ),
  active_flags as (
    select
      fa.user_id,
      array_agg(distinct fa.flag_code order by fa.flag_code) as flag_codes
    from qual.flag_authorization fa
    where fa.authority_kind = 'flag_state'
      and fa.status = 'active'
      and fa.revoked_at is null
      and fa.valid @> now()
    group by fa.user_id
  ),
  latest_monitoring as (
    select distinct on (mr.monitored_user_id)
      mr.monitored_user_id as user_id,
      mr.outcome,
      mr.next_monitoring_due,
      case
        when mr.outcome = 'unsatisfactory' then 'unsatisfactory'
        when mr.next_monitoring_due < current_date then 'overdue'
        when mr.next_monitoring_due <= current_date + 60 then 'due_soon'
        else 'current'
      end as monitoring_status
    from qual.activity_monitoring_record mr
    order by mr.monitored_user_id, mr.monitoring_date desc, mr.created_at desc
  ),
  job_catalog_items as (
    select distinct
      cat.code as catalog_code,
      cat.certificate_type_code,
      cat.survey_audit_type_code,
      cat.is_statutory
    from (
      select sl.survey_catalog_id
        from survey.survey_line sl
       where sl.job_id = v_job.id and sl.survey_catalog_id is not null
      union
      select sri.survey_catalog_id
        from survey.survey_request_item sri
       where v_job.survey_request_id is not null
         and sri.survey_request_id = v_job.survey_request_id
         and sri.survey_catalog_id is not null
      union
      select sa.survey_catalog_id
        from survey.survey_request_item sri
        join fleet.survey_audit sa on sa.id = sri.survey_audit_id
       where v_job.survey_request_id is not null
         and sri.survey_request_id = v_job.survey_request_id
         and sa.survey_catalog_id is not null
    ) ids
    join core.survey_audit_catalog cat on cat.id = ids.survey_catalog_id
  ),
  job_ship as (
    select s.type_iacs, s.type_mms
      from fleet.ship s
     where s.id = v_job.ship_id
  ),
  job_required_cells as (
    -- Statutory cells from job survey lines / request items
    select distinct
      r.code as row_code,
      c.code as col_code,
      (r.code || ':' || c.code) as cell_key
    from job_catalog_items jci
    join qual.matrix_row r
      on r.section = 'statutory'
     and r.active
     and r.certificate_type_code = jci.certificate_type_code
    join qual.matrix_column c
      on c.section = 'statutory'
     and jci.survey_audit_type_code = any (c.survey_audit_type_codes)
    join qual.matrix_cell_rule cr
      on cr.row_code = r.code and cr.col_code = c.code and cr.is_applicable
    union
    -- Class Specific Modules from job survey lines / request items
    select distinct
      r.code as row_code,
      'MODULE'::text as col_code,
      (r.code || ':MODULE') as cell_key
    from job_catalog_items jci
    join qual.matrix_row r
      on r.section = 'class_module'
     and r.active
     and (
       jci.catalog_code = any (r.survey_catalog_codes)
       or (r.certificate_type_code is not null and r.certificate_type_code = jci.certificate_type_code)
     )
    union
    -- Class Fleet In Service cells from ship type + CL survey lines
    select distinct
      r.code as row_code,
      c.code as col_code,
      (r.code || ':' || c.code) as cell_key
    from job_ship js
    join qual.matrix_row r
      on r.section = 'class'
     and r.active
     and (js.type_mms = any (r.vessel_type_mms_codes) or js.type_iacs = any (r.vessel_type_iacs_codes))
    join job_catalog_items jci
      on jci.certificate_type_code = 'CL'
     and jci.survey_audit_type_code in ('A', 'In', 'R')
    join qual.matrix_column c
      on c.section = 'class'
     and jci.survey_audit_type_code = any (c.survey_audit_type_codes)
    union
    -- Newbuilding jobs require New Building Hull/Machinery for the ship's vessel group
    select distinct
      r.code as row_code,
      c.code as col_code,
      (r.code || ':' || c.code) as cell_key
    from job_ship js
    join qual.matrix_row r
      on v_job.job_type = 'newbuilding'
     and r.section = 'class'
     and r.active
     and (js.type_mms = any (r.vessel_type_mms_codes) or js.type_iacs = any (r.vessel_type_iacs_codes))
    join qual.matrix_column c
      on c.section = 'class'
     and c.code in ('NB_HULL', 'NB_MACHINERY')
  ),
  req_summary as (
    select
      count(*)::int as req_count,
      coalesce(array_agg(distinct cell_key order by cell_key), '{}'::text[]) as req_cells
    from job_required_cells
  ),
  staff_matrix_eval as (
    select
      e.user_id,
      coalesce(array_agg(distinct jrc.cell_key order by jrc.cell_key), '{}'::text[]) as matched_cells
    from job_required_cells jrc
    join qual.staff_matrix_entry e
      on e.row_code = jrc.row_code
     and e.col_code = jrc.col_code
     and e.status = 'active'
     and e.revoked_at is null
     and e.valid @> now()
     and e.level in ('Q', 'L')
    group by e.user_id
  ),
  evaluated as (
    select
      u.id,
      u.display_name,
      ap.unit_id,
      ap.unit_code,
      ap.unit_name,
      ap.job_title_code,
      ap.job_title_label,
      ap.job_family,
      ap.grade,
      case
        when ap.unit_id = v_target_unit then 'station'
        when v_parent_unit is not null and (ap.unit_parent_id = v_parent_unit or ap.unit_id = v_parent_unit) then 'region'
        else 'other'
      end as scope_tier,
      case
        when v_job.job_type in ('survey', 'newbuilding', 'audit', 'pac')
             and coalesce(lm.monitoring_status, 'none') in ('overdue', 'unsatisfactory') then false
        when v_job.job_type in ('survey', 'newbuilding') then
          (coalesce(ap.job_family, '') = 'survey' or coalesce(ar.has_surveyor_role, false))
          and (
            coalesce(ap.grade, 2) <= 1
            or coalesce(aq.has_survey_release, false)
            or coalesce(aq.has_survey_countersign, false)
          )
        when v_job.job_type = 'audit' then
          (coalesce(ap.job_family, '') = 'audit' or coalesce(ar.has_auditor_role, false))
          and coalesce(aq.has_audit_release, false)
        when v_job.job_type = 'pac' then
          (coalesce(ap.job_family, '') in ('plan', 'mts', 'survey') or coalesce(ar.has_surveyor_role, false))
          and (coalesce(ap.grade, 2) <= 1 or coalesce(aq.has_plan_approve, false))
        when v_job.job_type = 'mc_testing' then
          (coalesce(ap.job_family, '') in ('survey', 'mts', 'plan') or coalesce(ar.has_surveyor_role, false))
        when v_job.job_type = 'manual_support' then
          (coalesce(ap.job_family, '') in ('office_admin', 'survey', 'audit', 'management', 'mts', 'plan') or coalesce(ar.has_ops_role, false))
        else false
      end as can_lead,
      case
        when v_req_created_by is not null and u.id = v_req_created_by then false
        when v_job.job_type in ('survey', 'newbuilding') then
          (coalesce(ap.job_family, '') = 'survey' or coalesce(ar.has_surveyor_role, false))
          and (coalesce(aq.has_survey_countersign, false) or coalesce(aq.has_survey_release, false))
        when v_job.job_type = 'audit' then
          (coalesce(ap.job_family, '') = 'audit' or coalesce(ar.has_auditor_role, false))
          and coalesce(aq.has_audit_release, false)
        when v_job.job_type = 'pac' then
          (coalesce(ap.job_family, '') in ('plan', 'mts', 'survey') or coalesce(ar.has_surveyor_role, false))
          and coalesce(aq.has_plan_approve, false)
        when v_job.job_type = 'mc_testing' then
          (coalesce(ap.job_family, '') in ('survey', 'mts', 'plan') or coalesce(ar.has_surveyor_role, false))
        when v_job.job_type = 'manual_support' then
          (coalesce(ap.job_family, '') in ('office_admin', 'survey', 'audit', 'management', 'mts', 'plan') or coalesce(ar.has_ops_role, false))
        else false
      end as can_review,
      coalesce(aq.has_survey_countersign, false) as has_countersign_qual,
      case
        when v_job.job_type = 'audit' then coalesce(aq.has_audit_release, false)
        when v_job.job_type = 'pac' then coalesce(aq.has_plan_approve, false)
        else coalesce(aq.has_survey_release, false)
      end as has_release_qual,
      coalesce(aq.qual_codes, '{}'::text[]) as qualifications,
      coalesce(lm.monitoring_status, 'none') as monitoring_status,
      lm.next_monitoring_due,
      coalesce(af.flag_codes, '{}'::text[]) as flag_codes,
      case
        when rs.req_count = 0 then 'not_applicable'
        when coalesce(cardinality(sme.matched_cells), 0) = rs.req_count then 'matched'
        when coalesce(cardinality(sme.matched_cells), 0) > 0 then 'partial'
        else 'missing'
      end as matrix_match_status,
      coalesce(sme.matched_cells, '{}'::text[]) as matrix_matched_cells,
      coalesce((
        select array_agg(rc order by rc)
          from unnest(rs.req_cells) as rc
         where not (rc = any (coalesce(sme.matched_cells, '{}'::text[])))
      ), '{}'::text[]) as matrix_missing_cells,
      exists (
        select 1
          from qual.staff_matrix_entry smes
         where smes.user_id = u.id
           and smes.status = 'suspended'
           and smes.revoked_at is null
      ) as has_suspended_matrix
    from iam.app_user u
    cross join req_summary rs
    left join active_pos ap on ap.user_id = u.id
    left join active_roles ar on ar.user_id = u.id
    left join active_quals aq on aq.user_id = u.id
    left join active_flags af on af.user_id = u.id
    left join latest_monitoring lm on lm.user_id = u.id
    left join staff_matrix_eval sme on sme.user_id = u.id
    where u.kind = 'internal'
      and u.status = 'active'
  )
  select
    e.id,
    e.display_name,
    e.unit_id,
    e.unit_code,
    e.unit_name,
    e.job_title_code,
    e.job_title_label,
    e.job_family,
    e.grade,
    e.scope_tier,
    e.can_lead,
    e.can_review,
    e.has_countersign_qual,
    e.has_release_qual,
    e.qualifications,
    e.monitoring_status,
    e.next_monitoring_due,
    e.flag_codes,
    e.matrix_match_status,
    e.matrix_matched_cells,
    e.matrix_missing_cells,
    e.has_suspended_matrix
  from evaluated e
  where e.can_lead or e.can_review
  order by
    case e.scope_tier when 'station' then 1 when 'region' then 2 else 3 end asc,
    coalesce(e.grade, -1) desc,
    e.display_name asc;
end;
$$;

CREATE OR REPLACE FUNCTION my_qualifications()
RETURNS TABLE(qualification_code text, name text, action_codes text[], valid_from timestamptz, valid_until timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select sme.row_code || ':' || sme.col_code || ' (' || sme.level || ')',
         r.label || ' — ' || coalesce(c.group_label || ' ', '') || c.label,
         case
           when r.section in ('class', 'class_module', 'statutory') and sme.level = 'L' then array['survey.report.release', 'survey.report.countersign']
           when r.section in ('class', 'class_module', 'statutory') and sme.level = 'Q' then array['survey.report.release']
           when (r.section = 'auditor' or r.code in ('ISM', 'ISPS', 'MLC')) and sme.level in ('Q', 'L') then array['audit_trail.report.release']
           when (r.section = 'plan_approval' or r.code like 'PA_%') and sme.level in ('Q', 'L') then array['plan.drawing.approve']
           else '{}'::text[]
         end,
         lower(sme.valid),
         upper(sme.valid)
    from qual.staff_matrix_entry sme
    join qual.matrix_row r on r.code = sme.row_code
    left join qual.matrix_column c on c.section = r.section and c.code = sme.col_code
   where sme.user_id = private.uid()
     and sme.valid @> now()
     and sme.revoked_at is null
     and sme.status = 'active'
   order by r.section, r.sort_order, sme.col_code;
$$;

CREATE OR REPLACE FUNCTION qual_compliance_sweep()
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_mon_suspended int := 0;
  v_ref_suspended int := 0;
  v_inact_suspended int := 0;
  v_rec record;
  v_cnt int;
begin
  perform private.assert_role_in(array['worker', 'int_training', 'int_compliance']);

  perform private.set_change_context('Automated RO Code monitoring & refresher compliance sweep');

  -- Step 1 (RO Code App. 1 A1.9.2.2): Track 2-year monitoring independently per discipline
  -- (field_survey, audit_witness, plan_approval_review) so dual-role staff must be monitored in each.
  for v_rec in
    with active_disciplines as (
      select sme.user_id,
             case
               when r.section in ('class', 'class_module', 'statutory') then 'field_survey'
               when r.section = 'auditor' or r.code in ('ISM', 'ISPS', 'MLC') then 'audit_witness'
               when r.section = 'plan_approval' or r.code like 'PA_%' then 'plan_approval_review'
               when r.section = 'materials_testing' then 'works_inspection'
               else 'office_review'
             end as required_kind,
             min(lower(sme.valid)) as earliest_grant_at,
             coalesce(cp.monitoring_interval_months, 24) as mon_months,
             coalesce(cp.grace_period_months, 3) as grace_months
        from qual.staff_matrix_entry sme
        join qual.matrix_row r on r.code = sme.row_code
        left join qual.staff_competency_profile cp on cp.user_id = sme.user_id
       where sme.status = 'active'
         and sme.revoked_at is null
         and sme.valid @> now()
       group by sme.user_id, 2, cp.monitoring_interval_months, cp.grace_period_months
    ),
    latest_mon as (
      select distinct on (mr.monitored_user_id, mr.monitoring_kind)
             mr.monitored_user_id as user_id,
             mr.monitoring_kind,
             mr.next_monitoring_due
        from qual.activity_monitoring_record mr
       where mr.outcome in ('satisfactory', 'satisfactory_with_observations')
       order by mr.monitored_user_id, mr.monitoring_kind, mr.monitoring_date desc, mr.created_at desc
    )
    select a.user_id, a.required_kind
      from active_disciplines a
      left join latest_mon lm
        on lm.user_id = a.user_id
       and lm.monitoring_kind = a.required_kind
     where (
       lm.next_monitoring_due is not null
       and (lm.next_monitoring_due + make_interval(months => a.grace_months))::date < current_date
     )
     or (
       lm.next_monitoring_due is null
       and (a.earliest_grant_at + make_interval(months => (a.mon_months + a.grace_months))) < now()
     )
  loop
    update qual.staff_matrix_entry sme
       set status = 'suspended',
           suspension_reason_code = 'monitoring_overdue',
           suspended_at = now()
      from qual.matrix_row r
     where r.code = sme.row_code
       and sme.user_id = v_rec.user_id
       and sme.status = 'active'
       and sme.revoked_at is null
       and sme.valid @> now()
       and (
         case
           when r.section in ('class', 'class_module', 'statutory') then 'field_survey'
           when r.section = 'auditor' or r.code in ('ISM', 'ISPS', 'MLC') then 'audit_witness'
           when r.section = 'plan_approval' or r.code like 'PA_%' then 'plan_approval_review'
           when r.section = 'materials_testing' then 'works_inspection'
           else 'office_review'
         end
       ) = v_rec.required_kind;
    get diagnostics v_cnt = row_count;
    v_mon_suspended := v_mon_suspended + v_cnt;

    if v_cnt > 0 then
      perform private.emit_event(
        'qual.compliance.auto_suspended', 'success', 'app_user', v_rec.user_id, null,
        'Monitoring overdue beyond grace period for ' || v_rec.required_kind,
        jsonb_build_object(
          'reason_code', 'monitoring_overdue',
          'monitoring_kind', v_rec.required_kind,
          'suspended_cells', v_cnt
        )
      );
    end if;
  end loop;

  for v_rec in
    select sce.id, sce.user_id, sce.course_code, sce.affected_row_codes
      from qual.staff_course_enrollment sce
     where sce.enrollment_reason in ('refresher', 'regulatory_update')
       and sce.status in ('enrolled', 'overdue')
       and sce.grace_until is not null
       and sce.grace_until < current_date
  loop
    update qual.staff_course_enrollment
       set status = 'overdue'
     where id = v_rec.id and status = 'enrolled';

    update qual.staff_matrix_entry sme
       set status = 'suspended',
           suspension_reason_code = 'refresher_overdue',
           suspended_at = now()
     where sme.user_id = v_rec.user_id
       and sme.status = 'active'
       and sme.revoked_at is null
       and sme.valid @> now()
       and (
         coalesce(array_length(v_rec.affected_row_codes, 1), 0) = 0
         or sme.row_code = any(v_rec.affected_row_codes)
       );
    get diagnostics v_cnt = row_count;
    v_ref_suspended := v_ref_suspended + v_cnt;

    if v_cnt > 0 then
      perform private.emit_event(
        'qual.compliance.auto_suspended', 'success', 'app_user', v_rec.user_id, null,
        'Mandatory refresher overdue beyond 3-month grace period: ' || v_rec.course_code,
        jsonb_build_object('reason_code', 'refresher_overdue', 'course_code', v_rec.course_code, 'suspended_cells', v_cnt)
      );
    end if;
  end loop;

  -- Step 3 (IACS PR 7 §10): Suspend active matrix cells that exceed row inactivity_limit_months
  -- without recent survey activity, signed-off practical logs, or verified refresher maintenance
  for v_rec in
    select sme.id, sme.user_id, sme.row_code, sme.col_code, mr.inactivity_limit_months
      from qual.staff_matrix_entry sme
      join qual.matrix_row mr on mr.code = sme.row_code
     where sme.status = 'active'
       and sme.revoked_at is null
       and sme.valid @> now()
       and mr.inactivity_limit_months is not null
       and lower(sme.valid) < (now() - make_interval(months => mr.inactivity_limit_months))
       and not exists (
         select 1
           from qual.practical_training_log ptl
          where ptl.trainee_user_id = sme.user_id
            and ptl.matrix_row_code = sme.row_code
            and ptl.signed_off_at is not null
            and ptl.activity_date >= (current_date - make_interval(months => mr.inactivity_limit_months))::date
       )
       and not exists (
         select 1
           from qual.staff_training_record str
           join qual.training_course tc on tc.id = str.course_id
          where str.user_id = sme.user_id
            and str.status = 'verified'
            and tc.training_kind in ('refresher', 'regulatory_update')
            and str.completed_on >= (current_date - make_interval(months => mr.inactivity_limit_months))::date
       )
       and not exists (
         select 1
           from survey.job j
          where j.is_active
            and j.created_at >= (now() - make_interval(months => mr.inactivity_limit_months))
            and (
              j.lead_user_id = sme.user_id
              or exists (
                select 1
                  from survey.job_participant jp
                 where jp.job_id = j.id
                   and jp.user_id = sme.user_id
                   and not jp.is_trainee
              )
            )
       )
  loop
    update qual.staff_matrix_entry
       set status = 'suspended',
           suspension_reason_code = 'inactivity_lapse',
           suspended_at = now()
     where id = v_rec.id
       and status = 'active';
    get diagnostics v_cnt = row_count;
    v_inact_suspended := v_inact_suspended + v_cnt;

    if v_cnt > 0 then
      perform private.emit_event(
        'qual.compliance.auto_suspended', 'success', 'app_user', v_rec.user_id, null,
        format('IACS PR 7 §10 inactivity lapse (>%s months) on %s:%s', v_rec.inactivity_limit_months, v_rec.row_code, v_rec.col_code),
        jsonb_build_object('reason_code', 'inactivity_lapse', 'row_code', v_rec.row_code, 'col_code', v_rec.col_code)
      );
    end if;
  end loop;

  return jsonb_build_object(
    'monitoring_suspended_cells', v_mon_suspended,
    'refresher_suspended_cells', v_ref_suspended,
    'inactivity_suspended_cells', v_inact_suspended,
    'total_suspended_cells', v_mon_suspended + v_ref_suspended + v_inact_suspended
  );
end;
$$;

GRANT EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text, p_target_space_type text, p_target_equipment_type text, p_expected_row_version integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text, p_target_space_type text, p_target_equipment_type text, p_expected_row_version integer) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text, p_target_space_type text, p_target_equipment_type text, p_expected_row_version integer) TO int_sysadmin;
