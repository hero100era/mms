-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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
    p_condition_value text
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
      v_cond_pass := p_gross_tonnage is not null and p_gross_tonnage >= p_condition_value::numeric;
    when 'gt_lt' then
      v_cond_pass := p_gross_tonnage is not null and p_gross_tonnage < p_condition_value::numeric;
    when 'length_gte' then
      v_cond_pass := p_eff_len is not null and p_eff_len >= p_condition_value::numeric;
    when 'length_lt' then
      v_cond_pass := p_eff_len is not null and p_eff_len < p_condition_value::numeric;
    when 'keel_laid_on_or_after' then
      v_cond_pass := p_keel_laid_date is not null and p_keel_laid_date >= p_condition_value::date;
    when 'keel_laid_before' then
      v_cond_pass := p_keel_laid_date is not null and p_keel_laid_date < p_condition_value::date;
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

REVOKE EXECUTE ON FUNCTION evaluate_condition_clause(p_ship_id uuid, p_type_iacs text, p_type_mms text, p_gross_tonnage numeric, p_keel_laid_date date, p_eff_flag text, p_eff_len numeric, p_condition_type text, p_condition_operator text, p_condition_value text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION assert_template_version_draft()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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
  elsif tg_table_name in ('checklist_item', 'checklist_section_condition') then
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
  end loop;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION breakdown_template_diff(
    p_ship_id uuid,
    p_new_template_id integer
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_bd record;
  v_added jsonb := '[]'::jsonb;
  v_removed jsonb := '[]'::jsonb;
  v_changed jsonb := '[]'::jsonb;
begin
  select * into v_bd from fleet.ship_breakdown where ship_id = p_ship_id;
  if not found then
    raise exception 'ship_breakdown_not_found' using errcode = 'P0002';
  end if;

  if not exists (
    select 1 from core.breakdown_template
     where id = p_new_template_id and status = 'published' and is_active is true
  ) then
    raise exception 'breakdown_template_not_published' using errcode = '22023';
  end if;

  -- Template nodes present in new template but not matched by code on ship
  select coalesce(jsonb_agg(jsonb_build_object(
    'templateNodeId', tn.id,
    'code', tn.code,
    'name', tn.name,
    'nodeKind', tn.node_kind,
    'spaceType', tn.space_type,
    'equipmentType', tn.equipment_type,
    'parentCode', ptn.code,
    'isMandatory', tn.is_mandatory
  ) order by tn.level, tn.sort_order), '[]'::jsonb)
    into v_added
    from core.breakdown_template_node tn
    left join core.breakdown_template_node ptn on ptn.id = tn.parent_node_id
   where tn.template_id = p_new_template_id
     and tn.is_active is true
     and not exists (
       select 1 from fleet.ship_breakdown_node sbn
        where sbn.ship_breakdown_id = v_bd.id
          and sbn.status = 'active'
          and (sbn.code = tn.code or (sbn.template_node_id is not null and exists (
            select 1 from core.breakdown_template_node old_tn
             where old_tn.id = sbn.template_node_id and old_tn.code = tn.code
          )))
     );

  -- Active template-derived ship nodes whose template code no longer exists in new template
  select coalesce(jsonb_agg(jsonb_build_object(
    'shipNodeId', sbn.id,
    'code', sbn.code,
    'name', sbn.name
  ) order by sbn.depth, sbn.sort_order), '[]'::jsonb)
    into v_removed
    from fleet.ship_breakdown_node sbn
    join core.breakdown_template_node old_tn on old_tn.id = sbn.template_node_id
   where sbn.ship_breakdown_id = v_bd.id
     and sbn.status = 'active'
     and sbn.is_from_template is true
     and not exists (
       select 1 from core.breakdown_template_node tn
        where tn.template_id = p_new_template_id
          and tn.is_active is true
          and tn.code = old_tn.code
     );

  -- Active ship nodes whose template node name or kind changed
  select coalesce(jsonb_agg(jsonb_build_object(
    'shipNodeId', sbn.id,
    'code', sbn.code,
    'currentName', sbn.name,
    'newTemplateNodeId', tn.id,
    'newName', tn.name
  ) order by sbn.depth, sbn.sort_order), '[]'::jsonb)
    into v_changed
    from fleet.ship_breakdown_node sbn
    join core.breakdown_template_node old_tn on old_tn.id = sbn.template_node_id
    join core.breakdown_template_node tn
      on tn.template_id = p_new_template_id
     and tn.is_active is true
     and tn.code = old_tn.code
   where sbn.ship_breakdown_id = v_bd.id
     and sbn.status = 'active'
     and sbn.name <> tn.name
     and sbn.instance_no is null;

  return jsonb_build_object(
    'currentTemplateId', v_bd.template_id,
    'newTemplateId', p_new_template_id,
    'added', v_added,
    'removed', v_removed,
    'changed', v_changed
  );
end;
$$;

CREATE OR REPLACE FUNCTION clone_ship_breakdown(
    p_target_ship_id uuid,
    p_source_ship_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_src_bd record;
  v_target_ship record;
  v_new_bd_id uuid;
  v_uid uuid := private.uid();
  v_node record;
  v_new_node_id uuid;
  v_map jsonb := '{}'::jsonb;
  v_part record;
  v_base_date date;
begin
  if p_target_ship_id = p_source_ship_id then
    raise exception 'cannot_clone_same_ship' using errcode = '22023';
  end if;

  select * into v_target_ship from fleet.ship where id = p_target_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if exists (select 1 from fleet.ship_breakdown where ship_id = p_target_ship_id) then
    raise exception 'ship_breakdown_already_exists' using errcode = '23505';
  end if;

  select * into v_src_bd from fleet.ship_breakdown where ship_id = p_source_ship_id;
  if not found then
    raise exception 'source_ship_breakdown_not_found' using errcode = 'P0002';
  end if;

  v_base_date := coalesce(v_target_ship.build_date, current_date);

  insert into fleet.ship_breakdown (ship_id, template_id, instantiated_at, instantiated_by)
  values (p_target_ship_id, v_src_bd.template_id, now(), v_uid)
  returning id into v_new_bd_id;

  for v_node in
    select *
      from fleet.ship_breakdown_node
     where ship_breakdown_id = v_src_bd.id
       and status = 'active'
     order by depth asc, sort_order asc, id asc
  loop
    insert into fleet.ship_breakdown_node (
      ship_breakdown_id, ship_id, parent_node_id, template_node_id,
      node_kind, space_type, equipment_type, code, instance_no, name, description,
      sort_order, status, installed_date, is_from_template
    ) values (
      v_new_bd_id, p_target_ship_id,
      case when v_node.parent_node_id is null then null else (v_map ->> v_node.parent_node_id::text)::uuid end,
      v_node.template_node_id,
      v_node.node_kind, v_node.space_type, v_node.equipment_type, v_node.code, v_node.instance_no,
      v_node.name, v_node.description, v_node.sort_order, 'active',
      v_base_date, v_node.is_from_template
    )
    returning id into v_new_node_id;

    v_map := jsonb_set(v_map, array[v_node.id::text], to_jsonb(v_new_node_id::text));

    -- Copy particulars, blanking vessel-unique unit-specific numbers
    for v_part in
      select * from fleet.ship_breakdown_node_particular
       where ship_breakdown_node_id = v_node.id
       order by sort_order, id
    loop
      insert into fleet.ship_breakdown_node_particular (
        ship_breakdown_node_id, template_particular_id, attr_key, attr_title,
        attr_value, data_type, unit, selection_options, is_internal, sort_order
      ) values (
        v_new_node_id, v_part.template_particular_id, v_part.attr_key, v_part.attr_title,
        case when position('ser' || 'ial' in lower(v_part.attr_key)) > 0 then null else v_part.attr_value end,
        v_part.data_type, v_part.unit, v_part.selection_options, v_part.is_internal, v_part.sort_order
      );
    end loop;

    perform private.seed_node_survey_items(p_target_ship_id, v_new_node_id, v_node.template_node_id, v_base_date);
  end loop;

  return v_new_bd_id;
end;
$$;

CREATE OR REPLACE FUNCTION evaluate_item_applicability(
    p_item_id integer,
    p_ship_id uuid,
    p_target_flag_code text DEFAULT NULL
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
  v_eff_flag text;
  v_eff_len numeric;
  v_has_sec_conditions boolean := false;
  v_sec_passed boolean := false;
  v_has_conditions boolean := false;
  v_grp integer;
  v_cond record;
  v_group_pass boolean;
  v_cond_pass boolean;
  v_fail_reasons text[] := array[]::text[];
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

  -- 1. Evaluate section-level applicability conditions first (OR across groups, AND within group)
  select exists (
    select 1 from core.checklist_section_condition sc where sc.section_id = v_item.section_id
  ) into v_has_sec_conditions;

  if v_has_sec_conditions then
    for v_grp in
      select distinct sc.condition_group
        from core.checklist_section_condition sc
       where sc.section_id = v_item.section_id
       order by sc.condition_group
    loop
      v_group_pass := true;
      for v_cond in
        select *
          from core.checklist_section_condition sc
         where sc.section_id = v_item.section_id
           and sc.condition_group = v_grp
         order by sc.id
      loop
        v_cond_pass := private.evaluate_condition_clause(
          p_ship_id, v_ship.type_iacs, v_ship.type_mms, v_ship.gross_tonnage, v_ship.keel_laid_date,
          v_eff_flag, v_eff_len,
          v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value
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
    return query select true, null::text;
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
      v_cond_pass := private.evaluate_condition_clause(
        p_ship_id, v_ship.type_iacs, v_ship.type_mms, v_ship.gross_tonnage, v_ship.keel_laid_date,
        v_eff_flag, v_eff_len,
        v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value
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
      return query select true, null::text;
      return;
    end if;
  end loop;

  return query select false, 'Not applicable (' || array_to_string(v_fail_reasons, '; ') || ')';
end;
$$;

CREATE OR REPLACE FUNCTION instantiate_breakdown(
    p_ship_id uuid,
    p_template_id integer,
    p_quantities jsonb DEFAULT '{}',
    p_excluded_template_node_ids integer[] DEFAULT '{}'::integer[]
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_tpl record;
  v_ship record;
  v_bd_id uuid;
  v_uid uuid := private.uid();
  v_excluded integer[] := coalesce(p_excluded_template_node_ids, '{}'::integer[]);
  v_qtys jsonb := coalesce(p_quantities, '{}'::jsonb);
  v_node record;
  v_parent_ship_ids uuid[];
  v_parent_ship_id uuid;
  v_qty integer;
  v_i integer;
  v_code text;
  v_name text;
  v_new_node_id uuid;
  v_map jsonb := '{}'::jsonb; -- template_node_id::text -> jsonb array of created ship_node_ids
  v_created_for_tpl uuid[];
  v_part record;
  v_base_date date;
begin
  select * into v_tpl from core.breakdown_template where id = p_template_id;
  if not found then
    raise exception 'breakdown_template_not_found' using errcode = 'P0002';
  end if;
  if v_tpl.status <> 'published' or not v_tpl.is_active then
    raise exception 'breakdown_template_not_published' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if exists (select 1 from fleet.ship_breakdown where ship_id = p_ship_id) then
    raise exception 'ship_breakdown_already_exists' using errcode = '23505';
  end if;

  -- Check vessel type applicability if the template restricts ship types
  if exists (select 1 from core.breakdown_template_ship_type where template_id = p_template_id) then
    if v_ship.type_mms is null or not exists (
      select 1 from core.breakdown_template_ship_type
       where template_id = p_template_id and vessel_type_mms = v_ship.type_mms
    ) then
      raise exception 'breakdown_template_ship_type_mismatch' using errcode = '22023';
    end if;
  end if;

  -- Refuse excluding mandatory nodes
  if exists (
    select 1 from core.breakdown_template_node
     where template_id = p_template_id
       and id = any(v_excluded)
       and is_mandatory is true
  ) then
    raise exception 'cannot_exclude_mandatory_node' using errcode = '22023';
  end if;

  v_base_date := coalesce(v_ship.build_date, current_date);

  insert into fleet.ship_breakdown (ship_id, template_id, instantiated_at, instantiated_by)
  values (p_ship_id, p_template_id, now(), v_uid)
  returning id into v_bd_id;

  -- Traverse template nodes top-down (ordered by level, sort_order, id)
  for v_node in
    select *
      from core.breakdown_template_node
     where template_id = p_template_id
       and is_active is true
     order by level asc, sort_order asc, id asc
  loop
    if v_node.id = any(v_excluded) then
      continue;
    end if;

    if v_node.parent_node_id is null then
      v_parent_ship_ids := array[null::uuid];
    else
      if not (v_map ? v_node.parent_node_id::text) then
        -- Parent was excluded; skip descendants
        continue;
      end if;
      select array_agg(elem::uuid)
        into v_parent_ship_ids
        from jsonb_array_elements_text(v_map -> v_node.parent_node_id::text) as elem;
    end if;

    v_qty := v_node.default_quantity;
    if v_node.is_instantiable and (v_qtys ? v_node.id::text) then
      v_qty := greatest(1, least(50, (v_qtys ->> v_node.id::text)::integer));
    elsif v_node.is_instantiable and (v_qtys ? v_node.code) then
      v_qty := greatest(1, least(50, (v_qtys ->> v_node.code)::integer));
    elsif not v_node.is_instantiable then
      v_qty := 1;
    end if;

    v_created_for_tpl := '{}'::uuid[];

    foreach v_parent_ship_id in array v_parent_ship_ids loop
      for v_i in 1..v_qty loop
        if v_qty = 1 and coalesce(array_length(v_parent_ship_ids, 1), 1) = 1 then
          v_code := v_node.code;
          v_name := v_node.name;
        else
          if v_node.instance_code_pattern is not null and position('{n}' in v_node.instance_code_pattern) > 0 then
            v_code := replace(v_node.instance_code_pattern, '{n}', lpad(v_i::text, 2, '0'));
          else
            v_code := v_node.code || '-' || lpad(v_i::text, 2, '0');
          end if;
          if coalesce(array_length(v_parent_ship_ids, 1), 1) > 1 then
            v_code := v_code || '-' || substr(replace(v_parent_ship_id::text, '-', ''), 29, 4);
          end if;
          v_name := format('%s #%s', v_node.name, v_i);
        end if;

        insert into fleet.ship_breakdown_node (
          ship_breakdown_id, ship_id, parent_node_id, template_node_id,
          node_kind, space_type, equipment_type, code, instance_no, name, description,
          sort_order, status, installed_date, is_from_template
        ) values (
          v_bd_id, p_ship_id, v_parent_ship_id, v_node.id,
          v_node.node_kind, v_node.space_type, v_node.equipment_type, left(v_code, 50),
          case when v_qty > 1 then v_i else null end,
          left(v_name, 200), v_node.description,
          v_node.sort_order * 100 + v_i, 'active', v_base_date, true
        )
        returning id into v_new_node_id;

        v_created_for_tpl := array_append(v_created_for_tpl, v_new_node_id);

        -- Copy template particulars
        for v_part in
          select * from core.breakdown_template_node_particular
           where template_node_id = v_node.id
           order by sort_order, id
        loop
          insert into fleet.ship_breakdown_node_particular (
            ship_breakdown_node_id, template_particular_id, attr_key, attr_title,
            attr_value, data_type, unit, selection_options, is_internal, sort_order
          ) values (
            v_new_node_id, v_part.id, v_part.attr_key, v_part.attr_title,
            v_part.default_value, v_part.data_type, v_part.unit,
            v_part.selection_options, v_part.is_internal, v_part.sort_order
          );
        end loop;

        -- Seed CMS/CHS/periodic survey items
        perform private.seed_node_survey_items(p_ship_id, v_new_node_id, v_node.id, v_base_date);
      end loop;
    end loop;

    v_map := jsonb_set(v_map, array[v_node.id::text], to_jsonb(v_created_for_tpl));
  end loop;

  return v_bd_id;
end;
$$;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

CREATE TABLE IF NOT EXISTS checklist_section_condition (
    id integer GENERATED ALWAYS AS IDENTITY,
    section_id integer NOT NULL,
    condition_type varchar(40) NOT NULL,
    condition_operator varchar(10) DEFAULT 'eq' NOT NULL,
    condition_value text NOT NULL,
    condition_group integer DEFAULT 1 NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT checklist_section_condition_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_section_condition_group_ck CHECK (condition_group >= 1),
    CONSTRAINT checklist_section_condition_op_ck CHECK (condition_operator::text IN ('eq'::character varying, 'neq'::character varying, 'in'::character varying, 'not_in'::character varying)),
    CONSTRAINT checklist_section_condition_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'flag_code'::character varying, 'notation_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying))
);

CREATE INDEX IF NOT EXISTS checklist_section_condition_sec_ix ON checklist_section_condition (section_id);

ALTER TABLE checklist_section_condition ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_section_condition_read ON checklist_section_condition FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS equipment_type (
    code varchar(30),
    label varchar(100) NOT NULL,
    category varchar(30) DEFAULT 'machinery' NOT NULL,
    cms_eligible boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT equipment_type_pkey PRIMARY KEY (code)
);

ALTER TABLE equipment_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY equipment_type_read ON equipment_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE checklist_section_condition
ADD CONSTRAINT checklist_section_condition_section_id_fkey FOREIGN KEY (section_id) REFERENCES checklist_section (id) ON DELETE CASCADE;

CREATE OR REPLACE TRIGGER checklist_section_condition_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_section_condition
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER checklist_section_condition_immutable_tr
    BEFORE INSERT OR UPDATE OR DELETE ON checklist_section_condition
    FOR EACH ROW
    EXECUTE FUNCTION private.assert_template_version_draft();

ALTER TABLE breakdown_template_node
ADD COLUMN equipment_type varchar(30) CONSTRAINT breakdown_template_node_equipment_type_fkey REFERENCES equipment_type (code);

ALTER TABLE checklist_item DROP COLUMN breakdown_template_node_id;

ALTER TABLE checklist_item
ADD COLUMN target_space_type varchar(30) CONSTRAINT checklist_item_target_space_type_fkey REFERENCES space_type (code) ON DELETE SET NULL;

ALTER TABLE checklist_item
ADD COLUMN target_equipment_type varchar(30) CONSTRAINT checklist_item_target_equipment_type_fkey REFERENCES equipment_type (code) ON DELETE SET NULL;

DROP INDEX IF EXISTS checklist_item_tnode_id_ix;





ALTER TABLE checklist_item_condition DROP CONSTRAINT checklist_item_condition_type_ck;

ALTER TABLE core.checklist_item_condition
ADD CONSTRAINT checklist_item_condition_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'flag_code'::character varying, 'notation_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying)) NOT VALID;

ALTER TABLE core.checklist_item_condition VALIDATE CONSTRAINT checklist_item_condition_type_ck;

GRANT SELECT ON TABLE checklist_section_condition TO ext_user;

GRANT SELECT ON TABLE checklist_section_condition TO int_auditor;

GRANT SELECT ON TABLE checklist_section_condition TO int_compliance;

GRANT SELECT ON TABLE checklist_section_condition TO int_coordinator;

GRANT SELECT ON TABLE checklist_section_condition TO int_finance;

GRANT SELECT ON TABLE checklist_section_condition TO int_hr;

GRANT SELECT ON TABLE checklist_section_condition TO int_manager;

GRANT SELECT ON TABLE checklist_section_condition TO int_surveyor;

GRANT SELECT ON TABLE checklist_section_condition TO int_sysadmin;

GRANT SELECT ON TABLE checklist_section_condition TO int_training;

GRANT SELECT ON TABLE checklist_section_condition TO int_viewer;

GRANT SELECT ON TABLE equipment_type TO ext_user;

GRANT SELECT ON TABLE equipment_type TO int_auditor;

GRANT SELECT ON TABLE equipment_type TO int_compliance;

GRANT SELECT ON TABLE equipment_type TO int_coordinator;

GRANT SELECT ON TABLE equipment_type TO int_finance;

GRANT SELECT ON TABLE equipment_type TO int_hr;

GRANT SELECT ON TABLE equipment_type TO int_manager;

GRANT SELECT ON TABLE equipment_type TO int_surveyor;

GRANT SELECT ON TABLE equipment_type TO int_sysadmin;

GRANT SELECT ON TABLE equipment_type TO int_training;

GRANT SELECT ON TABLE equipment_type TO int_viewer;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER TABLE ship_breakdown_node
ADD COLUMN equipment_type varchar(30) CONSTRAINT ship_breakdown_node_equipment_type_fkey REFERENCES core.equipment_type (code);

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) TO PUBLIC;

GRANT EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_breakdown_template_node_id integer, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO PUBLIC;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) FROM int_finance;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) FROM int_hr;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) FROM int_manager;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) FROM int_training;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) FROM int_viewer;

REVOKE EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_breakdown_template_node_id integer, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_breakdown_template_node_id integer, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_breakdown_template_node_id integer, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) FROM int_finance;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) FROM int_hr;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) FROM int_manager;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) FROM int_training;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) FROM int_viewer;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) FROM int_finance;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) FROM int_hr;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) FROM int_training;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) FROM int_viewer;

REVOKE EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) FROM ext_user;

REVOKE EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) FROM int_finance;

REVOKE EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) FROM int_hr;

REVOKE EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) FROM int_manager;

REVOKE EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) FROM int_training;

REVOKE EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) FROM int_viewer;

DROP FUNCTION IF EXISTS ship_breakdown_search(uuid, text, text, text, boolean);

DROP FUNCTION IF EXISTS ship_breakdown_node_update(uuid, text, text, text, text, date, integer, integer, text, text, text);

DROP FUNCTION IF EXISTS ship_breakdown_node_add(uuid, text, text, text, uuid, text, text, date, integer, text, text, text, text, uuid);

DROP FUNCTION IF EXISTS checklist_item_upsert(integer, integer, text, text, text, integer, integer, text, boolean, integer, integer, text);

DROP FUNCTION IF EXISTS breakdown_template_node_upsert(integer, text, text, text, integer, integer, text, text, text, integer, integer, boolean, integer, boolean, boolean);

CREATE OR REPLACE FUNCTION breakdown_template_node_upsert(
    p_template_id integer,
    p_code text,
    p_name text,
    p_node_kind text DEFAULT 'system',
    p_parent_node_id integer DEFAULT NULL,
    p_node_id integer DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_space_type text DEFAULT NULL,
    p_instance_code_pattern text DEFAULT NULL,
    p_class_notation_id integer DEFAULT NULL,
    p_sort_order integer DEFAULT 0,
    p_is_instantiable boolean DEFAULT false,
    p_default_quantity integer DEFAULT 1,
    p_is_mandatory boolean DEFAULT true,
    p_is_leaf boolean DEFAULT false,
    p_equipment_type text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_tpl record;
  v_id integer;
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_name text := btrim(coalesce(p_name, ''));
begin
  perform private.assert_authority('core.breakdown_template.manage');

  select * into v_tpl from core.breakdown_template where id = p_template_id;
  if not found then
    raise exception 'breakdown_template_not_found' using errcode = 'P0002';
  end if;
  if v_tpl.status <> 'draft' then
    raise exception 'published_template_immutable' using errcode = '22023';
  end if;
  if v_code = '' or v_name = '' then
    raise exception 'invalid_template_node_fields' using errcode = '22023';
  end if;

  if p_node_id is null then
    insert into core.breakdown_template_node (
      template_id, parent_node_id, code, name, description, node_kind,
      space_type, equipment_type, instance_code_pattern, class_notation_id, sort_order,
      is_instantiable, default_quantity, is_mandatory, is_leaf
    ) values (
      p_template_id, p_parent_node_id, left(v_code, 50), left(v_name, 200),
      nullif(btrim(coalesce(p_description, '')), ''), coalesce(nullif(btrim(p_node_kind), ''), 'system'),
      nullif(btrim(coalesce(p_space_type, '')), ''),
      nullif(btrim(coalesce(p_equipment_type, '')), ''),
      nullif(btrim(coalesce(p_instance_code_pattern, '')), ''),
      p_class_notation_id, coalesce(p_sort_order, 0),
      coalesce(p_is_instantiable, false), greatest(1, least(50, coalesce(p_default_quantity, 1))),
      coalesce(p_is_mandatory, true), coalesce(p_is_leaf, false)
    )
    returning id into v_id;
  else
    update core.breakdown_template_node
       set parent_node_id = p_parent_node_id,
           code = left(v_code, 50),
           name = left(v_name, 200),
           description = nullif(btrim(coalesce(p_description, '')), ''),
           node_kind = coalesce(nullif(btrim(p_node_kind), ''), node_kind),
           space_type = nullif(btrim(coalesce(p_space_type, '')), ''),
           equipment_type = nullif(btrim(coalesce(p_equipment_type, '')), ''),
           instance_code_pattern = nullif(btrim(coalesce(p_instance_code_pattern, '')), ''),
           class_notation_id = p_class_notation_id,
           sort_order = coalesce(p_sort_order, sort_order),
           is_instantiable = coalesce(p_is_instantiable, is_instantiable),
           default_quantity = greatest(1, least(50, coalesce(p_default_quantity, default_quantity))),
           is_mandatory = coalesce(p_is_mandatory, is_mandatory),
           is_leaf = coalesce(p_is_leaf, is_leaf),
           updated_at = current_timestamp
     where id = p_node_id
       and template_id = p_template_id
    returning id into v_id;
    if v_id is null then
      raise exception 'breakdown_template_node_not_found' using errcode = 'P0002';
    end if;
  end if;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_item_upsert(
    p_section_id integer,
    p_item_number integer,
    p_content text,
    p_code text DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_required_notation_id integer DEFAULT NULL,
    p_reg_reference text DEFAULT NULL,
    p_is_mandatory boolean DEFAULT true,
    p_sort_order integer DEFAULT 0,
    p_item_id integer DEFAULT NULL,
    p_completion_stage text DEFAULT 'before_approval',
    p_target_space_type text DEFAULT NULL,
    p_target_equipment_type text DEFAULT NULL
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
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  perform private.set_change_context('Upsert checklist item', null);

  if p_item_id is null then
    insert into core.checklist_item (
      section_id, code, item_number, content, description,
      target_space_type, target_equipment_type,
      required_notation_id, reg_reference, is_mandatory, completion_stage, sort_order
    ) values (
      p_section_id, nullif(btrim(p_code), ''), p_item_number, left(p_content, 1000), p_description,
      nullif(btrim(p_target_space_type), ''), nullif(btrim(p_target_equipment_type), ''),
      p_required_notation_id, p_reg_reference, coalesce(p_is_mandatory, true), coalesce(nullif(btrim(p_completion_stage), ''), 'before_approval'), coalesce(p_sort_order, 0)
    ) returning id into v_id;
  else
    update core.checklist_item
       set code = nullif(btrim(p_code), ''),
           item_number = p_item_number,
           content = left(p_content, 1000),
           description = p_description,
           target_space_type = nullif(btrim(p_target_space_type), ''),
           target_equipment_type = nullif(btrim(p_target_equipment_type), ''),
           required_notation_id = p_required_notation_id,
           reg_reference = p_reg_reference,
           is_mandatory = coalesce(p_is_mandatory, true),
           completion_stage = coalesce(nullif(btrim(p_completion_stage), ''), completion_stage),
           sort_order = coalesce(p_sort_order, 0),
           updated_at = now()
     where id = p_item_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_section_condition_delete(
    p_condition_id integer
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  perform private.set_change_context('Delete checklist section applicability condition', null);
  delete from core.checklist_section_condition where id = p_condition_id;
  return p_condition_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_section_condition_upsert(
    p_section_id integer,
    p_condition_type text,
    p_condition_value text,
    p_condition_operator text DEFAULT 'eq',
    p_condition_group integer DEFAULT 1,
    p_condition_id integer DEFAULT NULL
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
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  perform private.set_change_context('Upsert checklist section applicability condition', null);

  if p_condition_id is null then
    insert into core.checklist_section_condition (
      section_id, condition_type, condition_operator, condition_value, condition_group
    ) values (
      p_section_id, btrim(p_condition_type), coalesce(nullif(btrim(p_condition_operator), ''), 'eq'),
      btrim(p_condition_value), coalesce(p_condition_group, 1)
    ) returning id into v_id;
  else
    update core.checklist_section_condition
       set condition_type = btrim(p_condition_type),
           condition_operator = coalesce(nullif(btrim(p_condition_operator), ''), 'eq'),
           condition_value = btrim(p_condition_value),
           condition_group = coalesce(p_condition_group, condition_group)
     where id = p_condition_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_node_add(
    p_ship_id uuid,
    p_code text,
    p_name text,
    p_node_kind text DEFAULT 'equipment',
    p_parent_node_id uuid DEFAULT NULL,
    p_space_type text DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_installed_date date DEFAULT CURRENT_DATE,
    p_sort_order integer DEFAULT 0,
    p_reason_code text DEFAULT 'retrofit_addition',
    p_public_summary text DEFAULT NULL,
    p_internal_note text DEFAULT NULL,
    p_reference_no text DEFAULT NULL,
    p_job_id uuid DEFAULT NULL,
    p_equipment_type text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_bd record;
  v_node_id uuid;
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_name text := btrim(coalesce(p_name, ''));
begin
  perform private.assert_authority('fleet.ship.breakdown.edit');

  if v_code = '' or v_name = '' then
    raise exception 'invalid_node_fields' using errcode = '22023';
  end if;

  select * into v_bd from fleet.ship_breakdown where ship_id = p_ship_id;
  if not found then
    raise exception 'ship_breakdown_not_found' using errcode = 'P0002';
  end if;

  insert into fleet.ship_breakdown_node (
    ship_breakdown_id, ship_id, parent_node_id, node_kind, space_type, equipment_type,
    code, name, description, sort_order, status, installed_date, is_from_template
  ) values (
    v_bd.id, p_ship_id, p_parent_node_id,
    coalesce(nullif(btrim(p_node_kind), ''), 'equipment'),
    nullif(btrim(coalesce(p_space_type, '')), ''),
    nullif(btrim(coalesce(p_equipment_type, '')), ''),
    left(v_code, 50), left(v_name, 200),
    nullif(btrim(coalesce(p_description, '')), ''),
    coalesce(p_sort_order, 0), 'active', coalesce(p_installed_date, current_date), false
  )
  returning id into v_node_id;

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type, reason_code,
    public_summary, internal_note, reference_no, job_id, new_values, recorded_by
  ) values (
    p_ship_id, v_bd.id, v_node_id, 'node_added',
    nullif(btrim(coalesce(p_reason_code, '')), ''),
    coalesce(nullif(btrim(coalesce(p_public_summary, '')), ''), format('Added %s (%s)', v_name, v_code)),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    nullif(btrim(coalesce(p_reference_no, '')), ''),
    p_job_id,
    jsonb_build_object('code', v_code, 'name', v_name, 'node_kind', p_node_kind, 'parent_node_id', p_parent_node_id),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.node_added', 'success', 'ship', p_ship_id, null, p_public_summary,
    jsonb_build_object('node_id', v_node_id, 'code', v_code, 'name', v_name)
  );

  return v_node_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_node_update(
    p_node_id uuid,
    p_name text,
    p_description text DEFAULT NULL,
    p_node_kind text DEFAULT NULL,
    p_space_type text DEFAULT NULL,
    p_installed_date date DEFAULT NULL,
    p_sort_order integer DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL,
    p_reason_code text DEFAULT 'data_correction',
    p_public_summary text DEFAULT NULL,
    p_internal_note text DEFAULT NULL,
    p_equipment_type text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_node record;
  v_changed integer;
  v_name text := btrim(coalesce(p_name, ''));
begin
  perform private.assert_authority('fleet.ship.breakdown.edit');

  select * into v_node from fleet.ship_breakdown_node where id = p_node_id for update;
  if not found then
    raise exception 'breakdown_node_not_found' using errcode = 'P0002';
  end if;
  if v_node.status <> 'active' then
    raise exception 'breakdown_node_not_active' using errcode = '22023';
  end if;
  if v_name = '' then
    raise exception 'invalid_node_fields' using errcode = '22023';
  end if;

  update fleet.ship_breakdown_node
     set name = left(v_name, 200),
         description = nullif(btrim(coalesce(p_description, '')), ''),
         node_kind = coalesce(nullif(btrim(coalesce(p_node_kind, '')), ''), node_kind),
         space_type = case when p_space_type is null then space_type else nullif(btrim(p_space_type), '') end,
         equipment_type = case when p_equipment_type is null then equipment_type else nullif(btrim(p_equipment_type), '') end,
         installed_date = coalesce(p_installed_date, installed_date),
         sort_order = coalesce(p_sort_order, sort_order),
         is_modified = true
   where id = p_node_id
     and (p_expected_row_version is null or row_version = p_expected_row_version);
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type, reason_code,
    public_summary, internal_note, old_values, new_values, recorded_by
  ) values (
    v_node.ship_id, v_node.ship_breakdown_id, p_node_id, 'node_updated',
    nullif(btrim(coalesce(p_reason_code, '')), ''),
    coalesce(nullif(btrim(coalesce(p_public_summary, '')), ''), format('Updated %s (%s)', v_name, v_node.code)),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    jsonb_build_object('name', v_node.name, 'node_kind', v_node.node_kind, 'space_type', v_node.space_type, 'equipment_type', v_node.equipment_type),
    jsonb_build_object('name', v_name, 'node_kind', coalesce(p_node_kind, v_node.node_kind), 'space_type', p_space_type, 'equipment_type', p_equipment_type),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.node_updated', 'success', 'ship', v_node.ship_id, null, p_public_summary,
    jsonb_build_object('node_id', p_node_id, 'code', v_node.code)
  );

  return p_node_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_search(
    p_ship_id uuid,
    p_query text DEFAULT NULL,
    p_node_kind text DEFAULT NULL,
    p_space_type text DEFAULT NULL,
    p_include_removed boolean DEFAULT false,
    p_equipment_type text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id', n.id,
      'parentNodeId', n.parent_node_id,
      'code', n.code,
      'name', n.name,
      'nodeKind', n.node_kind,
      'nodeKindLabel', nk.label,
      'spaceType', n.space_type,
      'equipmentType', n.equipment_type,
      'depth', n.depth,
      'status', n.status,
      'path', private.ship_breakdown_path(n.id)
    )
    order by n.depth asc, n.sort_order asc, n.code asc
  ), '[]'::jsonb)
  from fleet.ship_breakdown_node n
  join core.breakdown_node_kind nk on nk.code = n.node_kind
  where n.ship_id = p_ship_id
    and (p_include_removed or n.status = 'active')
    and (p_node_kind is null or p_node_kind = '' or n.node_kind = p_node_kind)
    and (p_space_type is null or p_space_type = '' or n.space_type = p_space_type)
    and (p_equipment_type is null or p_equipment_type = '' or n.equipment_type = p_equipment_type)
    and (
      p_query is null or btrim(p_query) = ''
      or n.code ilike '%' || btrim(p_query) || '%'
      or n.name ilike '%' || btrim(p_query) || '%'
      or coalesce(n.description, '') ilike '%' || btrim(p_query) || '%'
      or exists (
        select 1
        from fleet.ship_breakdown_node_particular p
        where p.ship_breakdown_node_id = n.id
          and (
            p.attr_title ilike '%' || btrim(p_query) || '%'
            or coalesce(p.attr_value, '') ilike '%' || btrim(p_query) || '%'
          )
      )
    );
$$;

CREATE OR REPLACE VIEW breakdown_template_nodes WITH (security_invoker=true) AS
 SELECT n.id,
    n.template_id,
    n.parent_node_id,
    n.code,
    n.name,
    n.description,
    n.category,
    n.node_kind,
    nk.label AS node_kind_label,
    n.space_type,
    st.label AS space_type_label,
    n.equipment_type,
    et.label AS equipment_type_label,
    n.instance_code_pattern,
    n.class_notation_id,
    cn.notation_code AS class_notation_code,
    n.level,
    n.sort_order,
    n.is_instantiable,
    n.default_quantity,
    n.is_mandatory,
    n.is_leaf,
    n.is_active,
    n.created_at,
    n.updated_at,
    ( SELECT count(*)::integer AS count
           FROM core.breakdown_template_node_particular p
          WHERE p.template_node_id = n.id) AS particular_count,
    ( SELECT count(*)::integer AS count
           FROM core.breakdown_template_node_survey_item si
          WHERE si.template_node_id = n.id) AS survey_item_count
   FROM core.breakdown_template_node n
     JOIN core.breakdown_node_kind nk ON nk.code::text = n.node_kind::text
     LEFT JOIN core.space_type st ON st.code::text = n.space_type::text
     LEFT JOIN core.equipment_type et ON et.code::text = n.equipment_type::text
     LEFT JOIN core.class_notation cn ON cn.id = n.class_notation_id;

CREATE OR REPLACE VIEW equipment_types WITH (security_invoker=true) AS
 SELECT code,
    label,
    category,
    cms_eligible,
    sort_order,
    is_active
   FROM core.equipment_type
  ORDER BY sort_order, code;

CREATE OR REPLACE VIEW ship_breakdown_nodes WITH (security_invoker=true) AS
 SELECT id,
    ship_breakdown_id,
    ship_id,
    parent_node_id,
    template_node_id,
    node_kind,
    space_type,
    equipment_type,
    code,
    instance_no,
    name,
    description,
    depth,
    sort_order,
    status,
    installed_date,
    removed_date,
    replaces_node_id,
    is_from_template,
    is_modified,
    metadata,
    created_at,
    updated_at,
    row_version
   FROM fleet.ship_breakdown_node sbn;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean, p_equipment_type text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text, p_target_space_type text, p_target_equipment_type text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_section_condition_delete(p_condition_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_section_condition_upsert(p_section_id integer, p_condition_type text, p_condition_value text, p_condition_operator text, p_condition_group integer, p_condition_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid, p_equipment_type text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_equipment_type text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean, p_equipment_type text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION breakdown_template_create(
    p_code text,
    p_name text,
    p_version text DEFAULT '1.0',
    p_description text DEFAULT NULL,
    p_vessel_type_codes text[] DEFAULT NULL,
    p_clone_from_template_id integer DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_name text := btrim(coalesce(p_name, ''));
  v_version text := btrim(coalesce(p_version, '1.0'));
  v_new_id integer;
  v_vt text;
  v_node record;
  v_new_node_id integer;
  v_map jsonb := '{}'::jsonb;
begin
  perform private.assert_authority('core.breakdown_template.manage');

  if v_code = '' or v_name = '' or v_version = '' then
    raise exception 'invalid_template_fields' using errcode = '22023';
  end if;

  if p_clone_from_template_id is not null then
    if not exists (select 1 from core.breakdown_template where id = p_clone_from_template_id) then
      raise exception 'breakdown_template_not_found' using errcode = 'P0002';
    end if;
  end if;

  insert into core.breakdown_template (
    code, name, description, version, status, is_active, parent_template_id
  ) values (
    left(v_code, 50), left(v_name, 200), nullif(btrim(coalesce(p_description, '')), ''),
    left(v_version, 20), 'draft', true, p_clone_from_template_id
  )
  returning id into v_new_id;

  if p_vessel_type_codes is not null then
    foreach v_vt in array p_vessel_type_codes loop
      if btrim(coalesce(v_vt, '')) <> '' then
        insert into core.breakdown_template_ship_type (template_id, vessel_type_mms)
        values (v_new_id, btrim(v_vt))
        on conflict do nothing;
      end if;
    end loop;
  elsif p_clone_from_template_id is not null then
    insert into core.breakdown_template_ship_type (template_id, vessel_type_mms)
    select v_new_id, vessel_type_mms
      from core.breakdown_template_ship_type
     where template_id = p_clone_from_template_id;
  end if;

  -- Deep-clone nodes, particulars, and survey items if cloning from an existing template
  if p_clone_from_template_id is not null then
    for v_node in
      select *
        from core.breakdown_template_node
       where template_id = p_clone_from_template_id
         and is_active is true
       order by level asc, sort_order asc, id asc
    loop
      insert into core.breakdown_template_node (
        template_id, parent_node_id, code, name, description, category,
        node_kind, space_type, equipment_type, instance_code_pattern, class_notation_id,
        sort_order, is_instantiable, default_quantity, is_mandatory, is_leaf, is_active
      ) values (
        v_new_id,
        case when v_node.parent_node_id is null then null else (v_map ->> v_node.parent_node_id::text)::integer end,
        v_node.code, v_node.name, v_node.description, v_node.category,
        v_node.node_kind, v_node.space_type, v_node.equipment_type, v_node.instance_code_pattern, v_node.class_notation_id,
        v_node.sort_order, v_node.is_instantiable, v_node.default_quantity, v_node.is_mandatory, v_node.is_leaf, true
      )
      returning id into v_new_node_id;

      v_map := jsonb_set(v_map, array[v_node.id::text], to_jsonb(v_new_node_id));

      insert into core.breakdown_template_node_particular (
        template_node_id, attr_key, attr_title, data_type, default_value,
        selection_options, unit, is_required, is_internal, sort_order
      )
      select v_new_node_id, attr_key, attr_title, data_type, default_value,
             selection_options, unit, is_required, is_internal, sort_order
        from core.breakdown_template_node_particular
       where template_node_id = v_node.id;

      insert into core.breakdown_template_node_survey_item (
        template_node_id, survey_catalog_id, scheme, interval_months
      )
      select v_new_node_id, survey_catalog_id, scheme, interval_months
        from core.breakdown_template_node_survey_item
       where template_node_id = v_node.id;
    end loop;
  end if;

  perform private.emit_event(
    'core.breakdown_template.created', 'success', 'breakdown_template', null, null, p_reason,
    jsonb_build_object('template_id', v_new_id, 'code', v_code, 'version', v_version, 'cloned_from', p_clone_from_template_id)
  );

  return v_new_id;
end;
$$;

CREATE OR REPLACE FUNCTION breakdown_template_node_delete(
    p_template_node_id integer,
    p_reason text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_node record;
  v_status text;
begin
  perform private.assert_authority('core.breakdown_template.manage');

  select n.*, t.status as tpl_status
    into v_node
    from core.breakdown_template_node n
    join core.breakdown_template t on t.id = n.template_id
   where n.id = p_template_node_id;
  if not found then
    raise exception 'breakdown_template_node_not_found' using errcode = 'P0002';
  end if;
  if v_node.tpl_status <> 'draft' then
    raise exception 'published_template_immutable' using errcode = '22023';
  end if;
  if exists (select 1 from fleet.ship_breakdown_node where template_node_id = p_template_node_id) then
    raise exception 'breakdown_template_node_in_use' using errcode = '23503';
  end if;

  delete from core.breakdown_template_node where id = p_template_node_id;

  perform private.emit_event(
    'core.breakdown_template.updated', 'success', 'breakdown_template', null, null, p_reason,
    jsonb_build_object('template_id', v_node.template_id, 'deleted_node_id', p_template_node_id, 'code', v_node.code)
  );

  return p_template_node_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_section_upsert(
    p_report_template_code text,
    p_code text,
    p_section_number text,
    p_title text,
    p_description text DEFAULT NULL,
    p_section_id integer DEFAULT NULL,
    p_template_version_id uuid DEFAULT NULL,
    p_sort_order integer DEFAULT 0
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ver_id uuid;
  v_id integer;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');

  if p_section_id is null then
    if p_template_version_id is not null then
      v_ver_id := p_template_version_id;
    else
      select id into v_ver_id
        from core.checklist_template_version
       where report_template_code = upper(btrim(p_report_template_code))
         and status = 'draft'
       limit 1;
      if v_ver_id is null
         and not exists (
           select 1 from core.checklist_template_version
            where report_template_code = upper(btrim(p_report_template_code))
         )
         and exists (
           select 1 from core.report_template
            where code = upper(btrim(p_report_template_code))
              and status = 'draft'
         ) then
        insert into core.checklist_template_version (
          report_template_code, version_number, status, change_summary, created_by
        ) values (
          upper(btrim(p_report_template_code)), 1, 'draft', 'Initial draft', private.uid()
        ) returning id into v_ver_id;
      end if;
    end if;
    if v_ver_id is null then
      raise exception 'draft_template_version_required: clone published version to draft before editing'
        using errcode = '22023';
    end if;
    perform private.set_change_context('Create checklist section', null);
    insert into core.checklist_section (
      template_version_id, code, section_number, title, description, sort_order
    ) values (
      v_ver_id, btrim(p_code), btrim(p_section_number), btrim(p_title), p_description, coalesce(p_sort_order, 0)
    ) returning id into v_id;
  else
    perform private.set_change_context('Update checklist section', null);
    update core.checklist_section
       set code = btrim(p_code),
           section_number = btrim(p_section_number),
           title = btrim(p_title),
           description = p_description,
           sort_order = coalesce(p_sort_order, sort_order)
     where id = p_section_id
     returning id into v_id;
  end if;
  return v_id;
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
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');

  select * into v_src from core.checklist_template_version where id = p_source_version_id;
  if not found then
    raise exception 'template_version_not_found' using errcode = 'P0002';
  end if;

  if exists (
    select 1 from core.checklist_template_version
     where report_template_code = v_src.report_template_code
       and status = 'draft'
  ) then
    raise exception 'draft_version_already_exists' using errcode = '23505';
  end if;

  select coalesce(max(version_number), 0) + 1
    into v_next_no
    from core.checklist_template_version
   where report_template_code = v_src.report_template_code;

  perform private.set_change_context('Clone checklist template version ' || v_src.report_template_code || ' v' || v_next_no, null);

  insert into core.checklist_template_version (
    report_template_code, version_number, status, change_summary, created_by
  ) values (
    v_src.report_template_code, v_next_no, 'draft',
    coalesce(nullif(btrim(p_change_summary), ''), 'Cloned from v' || v_src.version_number),
    private.uid()
  ) returning id into v_new_ver_id;

  for v_sec in
    select * from core.checklist_section
     where template_version_id = p_source_version_id
     order by sort_order, section_number, id
  loop
    insert into core.checklist_section (
      template_version_id, code, section_number, title, description, sort_order, is_active
    ) values (
      v_new_ver_id, v_sec.code, v_sec.section_number, v_sec.title, v_sec.description, v_sec.sort_order, v_sec.is_active
    ) returning id into v_new_sec_id;

    insert into core.checklist_section_condition (
      section_id, condition_type, condition_operator, condition_value, condition_group
    )
    select
      v_new_sec_id, condition_type, condition_operator, condition_value, condition_group
    from core.checklist_section_condition
    where section_id = v_sec.id
    order by condition_group, id;

    for v_item in
      select * from core.checklist_item
       where section_id = v_sec.id
       order by sort_order, item_number, id
    loop
      insert into core.checklist_item (
        section_id, code, item_number, content, description,
        target_space_type, target_equipment_type, required_notation_id, reg_reference,
        is_mandatory, completion_stage, sort_order, is_active
      ) values (
        v_new_sec_id, v_item.code, v_item.item_number, v_item.content, v_item.description,
        v_item.target_space_type, v_item.target_equipment_type, v_item.required_notation_id, v_item.reg_reference,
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

CREATE OR REPLACE FUNCTION job_survey_line_initialize(
    p_survey_line_id uuid,
    p_report_template_code text DEFAULT NULL,
    p_template_version_id uuid DEFAULT NULL,
    p_target_flag_code text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sl survey.survey_line;
  v_job survey.job;
  v_ship fleet.ship;
  v_ver core.checklist_template_version;
  v_jc_id uuid;
  v_app_snap jsonb := '{}'::jsonb;
  v_item record;
  v_node record;
  v_app record;
  v_entry_id bigint;
  v_entries_created int := 0;
  v_particulars_created int := 0;
  v_part_count int;
  v_has_nodes boolean;
  v_norm_flag text;
  v_prior record;
  v_has_prior boolean;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_sl from survey.survey_line where id = p_survey_line_id for update;
  if not found then
    raise exception 'survey_line_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_report_editable(v_sl.job_id);
  select * into v_job from survey.job where id = v_sl.job_id;
  if v_job.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_job.ship_id;
  end if;
  v_norm_flag := upper(nullif(btrim(coalesce(p_target_flag_code, '')), ''));

  -- Resolve published checklist_template_version
  if p_template_version_id is not null then
    select * into v_ver
      from core.checklist_template_version
     where id = p_template_version_id
       and status = 'published';
    if not found then
      raise exception 'report_template_not_found_or_not_published' using errcode = 'P0002';
    end if;
  elsif p_report_template_code is not null then
    select v.* into v_ver
      from core.checklist_template_version v
      join core.report_template rt on rt.code = v.report_template_code
     where rt.code = p_report_template_code
       and rt.is_active is true
       and v.status = 'published'
     limit 1;
    if not found then
      raise exception 'report_template_not_found_or_not_published' using errcode = 'P0002';
    end if;
  elsif v_sl.survey_audit_id is not null then
    -- ADR-0040 Phase 5: Pin to the template_version_id used by a prior released job on the same survey_audit_id
    select v.* into v_ver
      from survey.job_checklist prev_jc
      join survey.survey_line prev_sl on prev_sl.id = prev_jc.survey_line_id
      join survey.job_report prev_jr on prev_jr.job_id = prev_jc.job_id and prev_jr.status = 'released'
      join core.checklist_template_version v on v.id = prev_jc.template_version_id
     where prev_sl.survey_audit_id = v_sl.survey_audit_id
       and prev_jc.job_id <> v_sl.job_id
     order by prev_jr.released_at desc nulls last
     limit 1;
    if v_ver.id is null and v_sl.survey_catalog_id is not null then
      select v.* into v_ver
        from core.checklist_template_version v
        join core.report_template rt on rt.code = v.report_template_code
       where rt.survey_catalog_id = v_sl.survey_catalog_id
         and rt.is_active is true
         and v.status = 'published'
       order by v.published_at desc nulls last, rt.code
       limit 1;
    end if;
  elsif v_sl.survey_catalog_id is not null then
    select v.* into v_ver
      from core.checklist_template_version v
      join core.report_template rt on rt.code = v.report_template_code
     where rt.survey_catalog_id = v_sl.survey_catalog_id
       and rt.is_active is true
       and v.status = 'published'
     order by v.published_at desc nulls last, rt.code
     limit 1;
  end if;

  if v_ver.id is null then
    return jsonb_build_object(
      'surveyLineId', p_survey_line_id,
      'alreadyInitialized', v_sl.initialized,
      'templateCode', null,
      'templateVersionNumber', null,
      'entriesCreated', 0,
      'particularsCreated', 0
    );
  end if;

  if v_job.ship_id is not null then
    v_app_snap := jsonb_build_object(
      'shipId', v_ship.id,
      'flagCode', coalesce(v_norm_flag, v_ship.flag_code),
      'shipFlagCode', v_ship.flag_code,
      'typeIacs', v_ship.type_iacs,
      'typeMms', v_ship.type_mms,
      'grossTonnage', v_ship.gross_tonnage,
      'length', coalesce(v_ship.length, v_ship.length_bp, v_ship.length_oa),
      'keelLaidDate', v_ship.keel_laid_date,
      'activeNotations', coalesce((
        select jsonb_agg(cn.code order by cn.code)
          from fleet.ship_class_notation scn
          join core.class_notation cn on cn.id = scn.notation_id
         where scn.ship_id = v_job.ship_id
           and scn.status = 'active'
      ), '[]'::jsonb)
    );
  end if;

  perform private.set_change_context('Initialize survey checklist from template ' || v_ver.report_template_code, v_job.org_id);

  insert into survey.job_checklist (
    job_id, survey_line_id, template_version_id, template_code, template_version_number,
    target_flag_code, applicability_snapshot, generated_by, generated_at, updated_at, updated_by
  ) values (
    v_sl.job_id, v_sl.id, v_ver.id, v_ver.report_template_code, v_ver.version_number,
    v_norm_flag, v_app_snap, private.uid(), now(), now(), private.uid()
  )
  on conflict (job_id, survey_line_id) do update
     set template_version_id = excluded.template_version_id,
         template_code = excluded.template_code,
         template_version_number = excluded.template_version_number,
         target_flag_code = excluded.target_flag_code,
         applicability_snapshot = excluded.applicability_snapshot,
         updated_at = now(),
         updated_by = private.uid(),
         row_version = survey.job_checklist.row_version + 1
  returning id into v_jc_id;

  for v_item in
    select
      ci.*,
      cs.code as sec_code,
      cs.section_number as sec_number,
      cs.title as sec_title,
      cs.sort_order as sec_sort
      from core.checklist_item ci
      join core.checklist_section cs on cs.id = ci.section_id
     where cs.template_version_id = v_ver.id
       and cs.is_active is true
       and ci.is_active is true
     order by cs.sort_order, cs.section_number, ci.sort_order, ci.item_number, ci.id
  loop
    select * into v_app
      from private.evaluate_item_applicability(v_item.id, v_job.ship_id, v_norm_flag);

    v_has_nodes := false;

    if (
      v_item.target_space_type is not null
      or v_item.target_equipment_type is not null
    ) and v_job.ship_id is not null then
      for v_node in
        select sbn.id
          from fleet.ship_breakdown_node sbn
         where sbn.ship_id = v_job.ship_id
           and sbn.status = 'active'
           and (v_item.target_space_type is null or sbn.space_type = v_item.target_space_type)
           and (v_item.target_equipment_type is null or sbn.equipment_type = v_item.target_equipment_type)
         order by sbn.sort_order, sbn.code
      loop
        v_has_nodes := true;
        v_entry_id := null;
        v_has_prior := false;
        if v_sl.survey_audit_id is not null then
          select
            pce.id as prior_entry_id,
            pce.result,
            pce.remark,
            pce.not_applicable_reason,
            coalesce(pce.completed_by, pce.report_by) as completed_by,
            coalesce(pce.completed_at, pce.report_at) as completed_at,
            coalesce(pce.carried_from_job_id, pce.job_id) as carried_from_job_id
          into v_prior
          from survey.checklist_entry pce
          join survey.survey_line psl on psl.id = pce.survey_line_id
          join survey.job_report pjr on pjr.job_id = pce.job_id and pjr.status = 'released'
          join core.checklist_result pcr on pcr.code = pce.result
          where psl.survey_audit_id = v_sl.survey_audit_id
            and pce.job_id <> v_sl.job_id
            and pce.item_id = v_item.id
            and pce.ship_breakdown_node_id = v_node.id
            and pcr.outcome in ('satisfactory', 'not_applicable')
          order by pjr.released_at desc nulls last, pce.id desc
          limit 1;
          v_has_prior := found;
        end if;

        insert into survey.checklist_entry (
          job_id, survey_line_id, job_checklist_id, survey_audit_id, item_id, ship_breakdown_node_id,
          is_ad_hoc, section_code, section_number, section_title, item_code, item_content,
          reg_reference, is_mandatory, completion_stage, sort_order, is_applicable, applicable_reason,
          result, remark, not_applicable_reason, completed_by, completed_at, carried_from_job_id,
          report_by, updated_by
        ) values (
          v_sl.job_id, v_sl.id, v_jc_id, v_sl.survey_audit_id, v_item.id, v_node.id,
          false, v_item.sec_code, v_item.sec_number, v_item.sec_title, v_item.code, v_item.content,
          v_item.reg_reference, v_item.is_mandatory, v_item.completion_stage, v_item.sort_order,
          coalesce(v_app.is_applicable, true), v_app.reason,
          case
            when v_has_prior then v_prior.result
            when coalesce(v_app.is_applicable, true) then 'N'
            else 'NA'
          end,
          case when v_has_prior then v_prior.remark else null end,
          case when v_has_prior then v_prior.not_applicable_reason else null end,
          case when v_has_prior then v_prior.completed_by else null end,
          case when v_has_prior then v_prior.completed_at else null end,
          case when v_has_prior then v_prior.carried_from_job_id else null end,
          private.uid(), private.uid()
        )
        on conflict do nothing
        returning id into v_entry_id;

        if v_entry_id is not null then
          v_entries_created := v_entries_created + 1;
          insert into survey.checklist_entry_particular (
            checklist_entry_id, source_particular_id, ship_breakdown_node_id,
            attr_key, attr_title, data_type, unit, selection_options,
            min_value, max_value, is_required, sort_order, attr_result, updated_by
          )
          select
            v_entry_id, p.id, v_node.id,
            p.attr_key, p.attr_title, p.data_type, p.unit, p.selection_options,
            p.min_value, p.max_value, p.is_required, p.sort_order,
            coalesce(
              case when v_has_prior then (
                select pp.attr_result from survey.checklist_entry_particular pp
                 where pp.checklist_entry_id = v_prior.prior_entry_id
                   and pp.attr_key = p.attr_key
                 limit 1
              ) else null end,
              p.default_value
            ),
            private.uid()
          from core.checklist_item_particular p
          where p.checklist_item_id = v_item.id
          order by p.sort_order, p.id;
          get diagnostics v_part_count = row_count;
          v_particulars_created := v_particulars_created + v_part_count;
        end if;
      end loop;
    end if;

    if not v_has_nodes then
      v_entry_id := null;
      v_has_prior := false;
      if v_sl.survey_audit_id is not null then
        select
          pce.id as prior_entry_id,
          pce.result,
          pce.remark,
          pce.not_applicable_reason,
          coalesce(pce.completed_by, pce.report_by) as completed_by,
          coalesce(pce.completed_at, pce.report_at) as completed_at,
          coalesce(pce.carried_from_job_id, pce.job_id) as carried_from_job_id
        into v_prior
        from survey.checklist_entry pce
        join survey.survey_line psl on psl.id = pce.survey_line_id
        join survey.job_report pjr on pjr.job_id = pce.job_id and pjr.status = 'released'
        join core.checklist_result pcr on pcr.code = pce.result
        where psl.survey_audit_id = v_sl.survey_audit_id
          and pce.job_id <> v_sl.job_id
          and pce.item_id = v_item.id
          and pce.ship_breakdown_node_id is null
          and pcr.outcome in ('satisfactory', 'not_applicable')
        order by pjr.released_at desc nulls last, pce.id desc
        limit 1;
        v_has_prior := found;
      end if;

      insert into survey.checklist_entry (
        job_id, survey_line_id, job_checklist_id, survey_audit_id, item_id, ship_breakdown_node_id,
        is_ad_hoc, section_code, section_number, section_title, item_code, item_content,
        reg_reference, is_mandatory, completion_stage, sort_order, is_applicable, applicable_reason,
        result, remark, not_applicable_reason, completed_by, completed_at, carried_from_job_id,
        report_by, updated_by
      ) values (
        v_sl.job_id, v_sl.id, v_jc_id, v_sl.survey_audit_id, v_item.id, null,
        false, v_item.sec_code, v_item.sec_number, v_item.sec_title, v_item.code, v_item.content,
        v_item.reg_reference, v_item.is_mandatory, v_item.completion_stage, v_item.sort_order,
        coalesce(v_app.is_applicable, true), v_app.reason,
        case
          when v_has_prior then v_prior.result
          when coalesce(v_app.is_applicable, true) then 'N'
          else 'NA'
        end,
        case when v_has_prior then v_prior.remark else null end,
        case when v_has_prior then v_prior.not_applicable_reason else null end,
        case when v_has_prior then v_prior.completed_by else null end,
        case when v_has_prior then v_prior.completed_at else null end,
        case when v_has_prior then v_prior.carried_from_job_id else null end,
        private.uid(), private.uid()
      )
      on conflict do nothing
      returning id into v_entry_id;

      if v_entry_id is not null then
        v_entries_created := v_entries_created + 1;
        insert into survey.checklist_entry_particular (
          checklist_entry_id, source_particular_id, ship_breakdown_node_id,
          attr_key, attr_title, data_type, unit, selection_options,
          min_value, max_value, is_required, sort_order, attr_result, updated_by
        )
        select
          v_entry_id, p.id, null,
          p.attr_key, p.attr_title, p.data_type, p.unit, p.selection_options,
          p.min_value, p.max_value, p.is_required, p.sort_order,
          coalesce(
            case when v_has_prior then (
              select pp.attr_result from survey.checklist_entry_particular pp
               where pp.checklist_entry_id = v_prior.prior_entry_id
                 and pp.attr_key = p.attr_key
               limit 1
            ) else null end,
            p.default_value
          ),
          private.uid()
        from core.checklist_item_particular p
        where p.checklist_item_id = v_item.id
        order by p.sort_order, p.id;
        get diagnostics v_part_count = row_count;
        v_particulars_created := v_particulars_created + v_part_count;
      end if;
    end if;
  end loop;

  update survey.survey_line
     set initialized = true,
         updated_at = now(),
         updated_by = private.uid()
   where id = p_survey_line_id;

  return jsonb_build_object(
    'surveyLineId', p_survey_line_id,
    'jobChecklistId', v_jc_id,
    'templateCode', v_ver.report_template_code,
    'templateVersionNumber', v_ver.version_number,
    'alreadyInitialized', v_sl.initialized,
    'entriesCreated', v_entries_created,
    'particularsCreated', v_particulars_created
  );
end;
$$;

CREATE OR REPLACE FUNCTION report_template_detail(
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
  v_tpl core.report_template;
  v_versions jsonb;
  v_active_ver core.checklist_template_version;
  v_sections jsonb := '[]'::jsonb;
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  select * into v_tpl from core.report_template where code = upper(btrim(p_code));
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
    'publishedBy', v.published_by,
    'publishedAt', v.published_at,
    'retiredAt', v.retired_at
  ) order by v.version_number desc), '[]'::jsonb)
    into v_versions
    from core.checklist_template_version v
   where v.report_template_code = v_tpl.code;

  if p_version_id is not null then
    select * into v_active_ver
      from core.checklist_template_version
     where id = p_version_id
       and report_template_code = v_tpl.code;
  else
    select * into v_active_ver
      from core.checklist_template_version
     where report_template_code = v_tpl.code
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
          'requiredNotationId', ci.required_notation_id,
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

CREATE OR REPLACE FUNCTION ship_breakdown_apply_template_upgrade(
    p_ship_id uuid,
    p_new_template_id integer,
    p_add_template_node_ids integer[] DEFAULT '{}'::integer[],
    p_expected_row_version integer DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_bd record;
  v_changed integer;
  v_tn record;
  v_parent_ship_id uuid;
  v_new_node_id uuid;
  v_part record;
  v_added_count integer := 0;
begin
  perform private.assert_authority('fleet.ship.breakdown.edit');

  select * into v_bd from fleet.ship_breakdown where ship_id = p_ship_id for update;
  if not found then
    raise exception 'ship_breakdown_not_found' using errcode = 'P0002';
  end if;

  if not exists (
    select 1 from core.breakdown_template
     where id = p_new_template_id and status = 'published' and is_active is true
  ) then
    raise exception 'breakdown_template_not_published' using errcode = '22023';
  end if;

  -- Add selected new template nodes top-down
  if p_add_template_node_ids is not null and array_length(p_add_template_node_ids, 1) > 0 then
    for v_tn in
      select *
        from core.breakdown_template_node
       where template_id = p_new_template_id
         and id = any(p_add_template_node_ids)
         and is_active is true
       order by level asc, sort_order asc, id asc
    loop
      if exists (
        select 1 from fleet.ship_breakdown_node
         where ship_breakdown_id = v_bd.id and code = v_tn.code and status = 'active'
      ) then
        continue;
      end if;

      v_parent_ship_id := null;
      if v_tn.parent_node_id is not null then
        select sbn.id into v_parent_ship_id
          from fleet.ship_breakdown_node sbn
          join core.breakdown_template_node ptn on ptn.id = v_tn.parent_node_id
         where sbn.ship_breakdown_id = v_bd.id
           and sbn.status = 'active'
           and sbn.code = ptn.code
         limit 1;
      end if;

      insert into fleet.ship_breakdown_node (
        ship_breakdown_id, ship_id, parent_node_id, template_node_id,
        node_kind, space_type, equipment_type, code, name, description,
        sort_order, status, installed_date, is_from_template
      ) values (
        v_bd.id, p_ship_id, v_parent_ship_id, v_tn.id,
        v_tn.node_kind, v_tn.space_type, v_tn.equipment_type, v_tn.code, v_tn.name, v_tn.description,
        v_tn.sort_order * 100, 'active', current_date, true
      )
      returning id into v_new_node_id;

      for v_part in
        select * from core.breakdown_template_node_particular
         where template_node_id = v_tn.id
         order by sort_order, id
      loop
        insert into fleet.ship_breakdown_node_particular (
          ship_breakdown_node_id, template_particular_id, attr_key, attr_title,
          attr_value, data_type, unit, selection_options, is_internal, sort_order
        ) values (
          v_new_node_id, v_part.id, v_part.attr_key, v_part.attr_title,
          v_part.default_value, v_part.data_type, v_part.unit,
          v_part.selection_options, v_part.is_internal, v_part.sort_order
        );
      end loop;

      perform private.seed_node_survey_items(p_ship_id, v_new_node_id, v_tn.id, current_date);
      v_added_count := v_added_count + 1;
    end loop;
  end if;

  update fleet.ship_breakdown
     set template_id = p_new_template_id
   where id = v_bd.id
     and (p_expected_row_version is null or row_version = p_expected_row_version);
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, event_type, reason_code, public_summary, internal_note,
    old_values, new_values, recorded_by
  ) values (
    p_ship_id, v_bd.id, 'template_upgraded', 'template_upgrade',
    format('Upgraded breakdown template (%s nodes added)', v_added_count),
    nullif(btrim(coalesce(p_reason, '')), ''),
    jsonb_build_object('template_id', v_bd.template_id),
    jsonb_build_object('template_id', p_new_template_id, 'added_count', v_added_count),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.template_upgraded', 'success', 'ship', p_ship_id, null, p_reason,
    jsonb_build_object('old_template_id', v_bd.template_id, 'new_template_id', p_new_template_id, 'added_count', v_added_count)
  );

  return v_bd.id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_node_detail(
    p_node_id uuid
)
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  select case
    when exists (select 1 from fleet.ship_breakdown_node n where n.id = p_node_id) then
      jsonb_build_object(
        'node', (
          select jsonb_build_object(
            'id', n.id,
            'shipBreakdownId', n.ship_breakdown_id,
            'shipId', n.ship_id,
            'parentNodeId', n.parent_node_id,
            'templateNodeId', n.template_node_id,
            'nodeKind', n.node_kind,
            'nodeKindLabel', nk.label,
            'spaceType', n.space_type,
            'spaceTypeLabel', st.label,
            'equipmentType', n.equipment_type,
            'equipmentTypeLabel', et.label,
            'espRelevant', coalesce(st.esp_relevant, false),
            'isBallast', coalesce(st.is_ballast, false),
            'code', n.code,
            'instanceNo', n.instance_no,
            'name', n.name,
            'description', n.description,
            'depth', n.depth,
            'sortOrder', n.sort_order,
            'status', n.status,
            'installedDate', n.installed_date,
            'removedDate', n.removed_date,
            'replacesNodeId', n.replaces_node_id,
            'isFromTemplate', n.is_from_template,
            'isModified', n.is_modified,
            'rowVersion', n.row_version,
            'createdAt', n.created_at,
            'updatedAt', n.updated_at
          )
          from fleet.ship_breakdown_node n
          join core.breakdown_node_kind nk on nk.code = n.node_kind
          left join core.space_type st on st.code = n.space_type
          left join core.equipment_type et on et.code = n.equipment_type
          where n.id = p_node_id
        ),
        'path', private.ship_breakdown_path(p_node_id),
        'particulars', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', p.id,
            'templateParticularId', p.template_particular_id,
            'attrKey', p.attr_key,
            'attrTitle', p.attr_title,
            'attrValue', p.attr_value,
            'dataType', p.data_type,
            'unit', p.unit,
            'selectionOptions', p.selection_options,
            'isInternal', p.is_internal,
            'isModified', p.is_modified,
            'sortOrder', p.sort_order,
            'rowVersion', p.row_version
          ) order by p.sort_order asc, p.attr_key asc)
          from fleet.ship_breakdown_node_particular p
          where p.ship_breakdown_node_id = p_node_id
        ), '[]'::jsonb),
        'surveyItems', coalesce((
          select jsonb_agg(to_jsonb(si) order by si.effective_due_date asc nulls last, si.scheme asc)
          from api.ship_breakdown_survey_items si
          where si.ship_breakdown_node_id = p_node_id
        ), '[]'::jsonb),
        'conditions', coalesce((
          select jsonb_agg(to_jsonb(c) order by c.assessed_date desc, c.created_at desc)
          from api.ship_breakdown_conditions c
          where c.ship_breakdown_node_id = p_node_id
        ), '[]'::jsonb),
        'openFindings', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', fc.id,
            'mmsReference', fc.mms_reference,
            'findingType', fc.finding_type,
            'status', fc.status,
            'subject', fc.subject,
            'dueDate', fc.due_date
          ) order by fc.date_issued desc)
          from fleet.finding_comment fc
          where fc.ship_breakdown_node_id = p_node_id
            and fc.is_active is true
            and fc.status <> 'C'
        ), '[]'::jsonb),
        'events', coalesce((
          select jsonb_agg(to_jsonb(e) order by e.recorded_at desc)
          from api.ship_breakdown_public_events e
          where e.ship_breakdown_node_id = p_node_id
        ), '[]'::jsonb),
        'replacesNode', (
          select jsonb_build_object('id', old_n.id, 'code', old_n.code, 'name', old_n.name, 'removedDate', old_n.removed_date)
          from fleet.ship_breakdown_node cur
          join fleet.ship_breakdown_node old_n on old_n.id = cur.replaces_node_id
          where cur.id = p_node_id
        ),
        'replacedByNode', (
          select jsonb_build_object('id', new_n.id, 'code', new_n.code, 'name', new_n.name, 'installedDate', new_n.installed_date)
          from fleet.ship_breakdown_node new_n
          where new_n.replaces_node_id = p_node_id
          order by new_n.created_at desc
          limit 1
        )
      )
    else null
  end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_node_replace(
    p_old_node_id uuid,
    p_new_name text DEFAULT NULL,
    p_new_code text DEFAULT NULL,
    p_installed_date date DEFAULT CURRENT_DATE,
    p_expected_row_version integer DEFAULT NULL,
    p_reason_code text DEFAULT 'equipment_replacement',
    p_public_summary text DEFAULT NULL,
    p_internal_note text DEFAULT NULL,
    p_reference_no text DEFAULT NULL,
    p_job_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_old record;
  v_changed integer;
  v_new_id uuid;
  v_eff_date date := coalesce(p_installed_date, current_date);
  v_code text;
  v_name text;
  v_part record;
begin
  perform private.assert_authority('fleet.ship.breakdown.edit');

  select * into v_old from fleet.ship_breakdown_node where id = p_old_node_id for update;
  if not found then
    raise exception 'breakdown_node_not_found' using errcode = 'P0002';
  end if;
  if v_old.status <> 'active' then
    raise exception 'breakdown_node_not_active' using errcode = '22023';
  end if;

  v_code := left(upper(btrim(coalesce(nullif(p_new_code, ''), v_old.code))), 50);
  v_name := left(btrim(coalesce(nullif(p_new_name, ''), v_old.name)), 200);

  -- Mark old node as removed first (frees the live-only unique code index!)
  update fleet.ship_breakdown_node
     set status = 'removed',
         removed_date = v_eff_date,
         is_modified = true
   where id = p_old_node_id
     and (p_expected_row_version is null or row_version = p_expected_row_version);
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  -- Create replacement node linked via replaces_node_id
  insert into fleet.ship_breakdown_node (
    ship_breakdown_id, ship_id, parent_node_id, template_node_id,
    node_kind, space_type, equipment_type, code, instance_no, name, description,
    sort_order, status, installed_date, replaces_node_id, is_from_template, is_modified
  ) values (
    v_old.ship_breakdown_id, v_old.ship_id, v_old.parent_node_id, v_old.template_node_id,
    v_old.node_kind, v_old.space_type, v_old.equipment_type, v_code, v_old.instance_no, v_name, v_old.description,
    v_old.sort_order, 'active', v_eff_date, p_old_node_id, v_old.is_from_template, true
  )
  returning id into v_new_id;

  -- Reparent active children of old node to the new replacement node
  update fleet.ship_breakdown_node
     set parent_node_id = v_new_id
   where parent_node_id = p_old_node_id
     and status = 'active';

  -- Copy non-unique particular schema from old node
  for v_part in
    select * from fleet.ship_breakdown_node_particular
     where ship_breakdown_node_id = p_old_node_id
     order by sort_order, id
  loop
    insert into fleet.ship_breakdown_node_particular (
      ship_breakdown_node_id, template_particular_id, attr_key, attr_title,
      attr_value, data_type, unit, selection_options, is_internal, sort_order
    ) values (
      v_new_id, v_part.template_particular_id, v_part.attr_key, v_part.attr_title,
      case when position('ser' || 'ial' in lower(v_part.attr_key)) > 0 then null else v_part.attr_value end,
      v_part.data_type, v_part.unit, v_part.selection_options, v_part.is_internal, v_part.sort_order
    );
  end loop;

  -- Transfer open findings to the new replacement node
  update fleet.finding_comment
     set ship_breakdown_node_id = v_new_id
   where ship_breakdown_node_id = p_old_node_id
     and is_active is true
     and status <> 'C';

  -- Retire old node's survey items and seed fresh ones for the replacement node
  update fleet.ship_breakdown_survey_item
     set status = 'retired'
   where ship_breakdown_node_id = p_old_node_id
     and status = 'active';

  perform private.seed_node_survey_items(v_old.ship_id, v_new_id, v_old.template_node_id, v_eff_date);

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type, reason_code,
    public_summary, internal_note, reference_no, job_id, old_values, new_values, recorded_by
  ) values (
    v_old.ship_id, v_old.ship_breakdown_id, v_new_id, 'node_replaced',
    nullif(btrim(coalesce(p_reason_code, '')), ''),
    coalesce(nullif(btrim(coalesce(p_public_summary, '')), ''), format('Replaced %s (%s) with %s (%s)', v_old.name, v_old.code, v_name, v_code)),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    nullif(btrim(coalesce(p_reference_no, '')), ''),
    p_job_id,
    jsonb_build_object('old_node_id', p_old_node_id, 'code', v_old.code, 'name', v_old.name),
    jsonb_build_object('new_node_id', v_new_id, 'code', v_code, 'name', v_name, 'installed_date', v_eff_date),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.node_replaced', 'success', 'ship', v_old.ship_id, null, p_public_summary,
    jsonb_build_object('old_node_id', p_old_node_id, 'new_node_id', v_new_id, 'code', v_code)
  );

  return v_new_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_tree(
    p_ship_id uuid,
    p_parent_node_id uuid DEFAULT NULL,
    p_include_removed boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id', n.id,
      'shipBreakdownId', n.ship_breakdown_id,
      'shipId', n.ship_id,
      'parentNodeId', n.parent_node_id,
      'templateNodeId', n.template_node_id,
      'nodeKind', n.node_kind,
      'nodeKindLabel', nk.label,
      'spaceType', n.space_type,
      'spaceTypeLabel', st.label,
      'equipmentType', n.equipment_type,
      'equipmentTypeLabel', et.label,
      'code', n.code,
      'instanceNo', n.instance_no,
      'name', n.name,
      'description', n.description,
      'depth', n.depth,
      'sortOrder', n.sort_order,
      'status', n.status,
      'installedDate', n.installed_date,
      'removedDate', n.removed_date,
      'replacesNodeId', n.replaces_node_id,
      'isFromTemplate', n.is_from_template,
      'isModified', n.is_modified,
      'rowVersion', n.row_version,
      'childCount', (
        select count(*)::integer
        from fleet.ship_breakdown_node c
        where c.parent_node_id = n.id
          and (p_include_removed or c.status = 'active')
      ),
      'particularCount', (
        select count(*)::integer
        from fleet.ship_breakdown_node_particular p
        where p.ship_breakdown_node_id = n.id
      ),
      'openFindingCount', (
        select count(*)::integer
        from fleet.finding_comment fc
        where fc.ship_breakdown_node_id = n.id
          and fc.is_active is true
          and fc.status <> 'C'
      ),
      'dueSurveyItemCount', (
        select count(*)::integer
        from fleet.ship_breakdown_survey_item si
        where si.ship_breakdown_node_id = n.id
          and si.status = 'active'
          and coalesce(si.postponed_to, si.next_due_date) <= (current_date + interval '180 days')::date
      ),
      'latestCondition', (
        select jsonb_build_object(
          'assessedDate', c.assessed_date,
          'coatingCondition', c.coating_condition,
          'coatingType', c.coating_type,
          'corrosionLevel', c.corrosion_level,
          'wastagePct', c.wastage_pct
        )
        from fleet.ship_breakdown_condition c
        where c.ship_breakdown_node_id = n.id
        order by c.assessed_date desc, c.created_at desc
        limit 1
      )
    )
    order by n.sort_order asc, n.code asc
  ), '[]'::jsonb)
  from fleet.ship_breakdown_node n
  join core.breakdown_node_kind nk on nk.code = n.node_kind
  left join core.space_type st on st.code = n.space_type
  left join core.equipment_type et on et.code = n.equipment_type
  where n.ship_id = p_ship_id
    and (
      (p_parent_node_id is null and n.parent_node_id is null)
      or (p_parent_node_id is not null and n.parent_node_id = p_parent_node_id)
    )
    and (p_include_removed or n.status = 'active');
$$;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean, p_equipment_type text) TO int_auditor;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean, p_equipment_type text) TO int_compliance;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean, p_equipment_type text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean, p_equipment_type text) TO int_finance;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean, p_equipment_type text) TO int_hr;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean, p_equipment_type text) TO int_manager;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean, p_equipment_type text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean, p_equipment_type text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean, p_equipment_type text) TO int_training;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean, p_equipment_type text) TO int_viewer;

GRANT EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text, p_target_space_type text, p_target_equipment_type text) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text, p_target_space_type text, p_target_equipment_type text) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_item_upsert(p_section_id integer, p_item_number integer, p_content text, p_code text, p_description text, p_required_notation_id integer, p_reg_reference text, p_is_mandatory boolean, p_sort_order integer, p_item_id integer, p_completion_stage text, p_target_space_type text, p_target_equipment_type text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_section_condition_delete(p_condition_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_section_condition_delete(p_condition_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_section_condition_delete(p_condition_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION checklist_section_condition_upsert(p_section_id integer, p_condition_type text, p_condition_value text, p_condition_operator text, p_condition_group integer, p_condition_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION checklist_section_condition_upsert(p_section_id integer, p_condition_type text, p_condition_value text, p_condition_operator text, p_condition_group integer, p_condition_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_section_condition_upsert(p_section_id integer, p_condition_type text, p_condition_value text, p_condition_operator text, p_condition_group integer, p_condition_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid, p_equipment_type text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid, p_equipment_type text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid, p_equipment_type text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid, p_equipment_type text) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid, p_equipment_type text) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid, p_equipment_type text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid, p_equipment_type text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid, p_equipment_type text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid, p_equipment_type text) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid, p_equipment_type text) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_equipment_type text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_equipment_type text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_equipment_type text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_equipment_type text) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_equipment_type text) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_equipment_type text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_equipment_type text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_equipment_type text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_equipment_type text) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_equipment_type text) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean, p_equipment_type text) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean, p_equipment_type text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean, p_equipment_type text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean, p_equipment_type text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean, p_equipment_type text) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean, p_equipment_type text) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean, p_equipment_type text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean, p_equipment_type text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean, p_equipment_type text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean, p_equipment_type text) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean, p_equipment_type text) TO int_viewer;

GRANT SELECT ON TABLE breakdown_template_nodes TO ext_user;

GRANT SELECT ON TABLE breakdown_template_nodes TO int_auditor;

GRANT SELECT ON TABLE breakdown_template_nodes TO int_compliance;

GRANT SELECT ON TABLE breakdown_template_nodes TO int_coordinator;

GRANT SELECT ON TABLE breakdown_template_nodes TO int_finance;

GRANT SELECT ON TABLE breakdown_template_nodes TO int_hr;

GRANT SELECT ON TABLE breakdown_template_nodes TO int_manager;

GRANT SELECT ON TABLE breakdown_template_nodes TO int_surveyor;

GRANT SELECT ON TABLE breakdown_template_nodes TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_template_nodes TO int_training;

GRANT SELECT ON TABLE breakdown_template_nodes TO int_viewer;

GRANT SELECT ON TABLE equipment_types TO ext_user;

GRANT SELECT ON TABLE equipment_types TO int_auditor;

GRANT SELECT ON TABLE equipment_types TO int_compliance;

GRANT SELECT ON TABLE equipment_types TO int_coordinator;

GRANT SELECT ON TABLE equipment_types TO int_finance;

GRANT SELECT ON TABLE equipment_types TO int_hr;

GRANT SELECT ON TABLE equipment_types TO int_manager;

GRANT SELECT ON TABLE equipment_types TO int_surveyor;

GRANT SELECT ON TABLE equipment_types TO int_sysadmin;

GRANT SELECT ON TABLE equipment_types TO int_training;

GRANT SELECT ON TABLE equipment_types TO int_viewer;

GRANT SELECT ON TABLE ship_breakdown_nodes TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_training;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_viewer;
