-- ADR-0038: Ship Breakdown Structure Lifecycle, Tree Integrity, Instantiation,
-- Sister-Ship Cloning, CMS/CHS Crediting & ESP Advisories

create function private.breakdown_event_append_only()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'breakdown_log_append_only' using errcode = '42501';
end;
$$;

-- Prevent mutations on published templates (only draft templates can be edited/deleted;
-- published templates may only transition status -> 'retired').
create function private.breakdown_template_immutable()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    if old.status <> 'draft' then
      raise exception 'published_template_immutable' using errcode = '22023';
    end if;
    return old;
  end if;

  if tg_op = 'UPDATE' and old.status = 'published' then
    if new.status = 'retired'
       and new.code = old.code
       and new.version = old.version
       and new.name = old.name
       and new.description is not distinct from old.description
       and new.parent_template_id is not distinct from old.parent_template_id then
      return new;
    end if;
    raise exception 'published_template_immutable' using errcode = '22023';
  end if;

  if tg_op = 'UPDATE' and old.status = 'retired' then
    raise exception 'retired_template_immutable' using errcode = '22023';
  end if;

  return new;
end;
$$;

-- Enforce cycle-free template tree and compute level automatically.
create function private.breakdown_template_node_tree_check()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_parent_id integer;
  v_depth integer := 0;
  v_guard integer := 0;
begin
  if new.parent_node_id is null then
    new.level := 0;
    return new;
  end if;

  v_parent_id := new.parent_node_id;
  while v_parent_id is not null loop
    if new.id is not null and v_parent_id = new.id then
      raise exception 'breakdown_tree_cycle' using errcode = '22023';
    end if;
    v_depth := v_depth + 1;
    v_guard := v_guard + 1;
    if v_guard > 32 then
      raise exception 'breakdown_tree_cycle' using errcode = '22023';
    end if;
    select btn.parent_node_id
      into v_parent_id
      from core.breakdown_template_node btn
     where btn.id = v_parent_id
       and btn.template_id = new.template_id;
  end loop;

  new.level := v_depth;
  return new;
end;
$$;

-- Enforce cycle-free ship breakdown tree, same-ship invariant, active-parent invariant,
-- and maintain depth automatically.
create function private.ship_breakdown_node_tree_check()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_bd_ship_id uuid;
  v_parent record;
  v_parent_id uuid;
  v_depth integer := 0;
  v_guard integer := 0;
begin
  select sb.ship_id into v_bd_ship_id
    from fleet.ship_breakdown sb
   where sb.id = new.ship_breakdown_id;

  if v_bd_ship_id is null then
    raise exception 'ship_breakdown_not_found' using errcode = 'P0002';
  end if;
  if new.ship_id <> v_bd_ship_id then
    raise exception 'breakdown_node_ship_mismatch' using errcode = '22023';
  end if;

  if new.parent_node_id is null then
    new.depth := 0;
    return new;
  end if;

  select id, ship_breakdown_id, status, parent_node_id
    into v_parent
    from fleet.ship_breakdown_node
   where id = new.parent_node_id;

  if not found or v_parent.ship_breakdown_id <> new.ship_breakdown_id then
    raise exception 'breakdown_parent_not_found' using errcode = '22023';
  end if;

  if new.status = 'active' and v_parent.status <> 'active' then
    raise exception 'breakdown_parent_not_active' using errcode = '22023';
  end if;

  v_parent_id := new.parent_node_id;
  while v_parent_id is not null loop
    if v_parent_id = new.id then
      raise exception 'breakdown_tree_cycle' using errcode = '22023';
    end if;
    v_depth := v_depth + 1;
    v_guard := v_guard + 1;
    if v_guard > 32 then
      raise exception 'breakdown_tree_cycle' using errcode = '22023';
    end if;
    select sbn.parent_node_id
      into v_parent_id
      from fleet.ship_breakdown_node sbn
     where sbn.id = v_parent_id;
  end loop;

  new.depth := v_depth;
  return new;
end;
$$;

-- Recompute depth for all descendants after a node move.
create function private.recompute_breakdown_subtree_depth(p_root_node_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  with recursive tree as (
    select id, parent_node_id, depth
      from fleet.ship_breakdown_node
     where id = p_root_node_id
    union all
    select c.id, c.parent_node_id, t.depth + 1 as depth
      from fleet.ship_breakdown_node c
      join tree t on c.parent_node_id = t.id
  )
  update fleet.ship_breakdown_node n
     set depth = tree.depth
    from tree
   where n.id = tree.id
     and n.depth <> tree.depth;
end;
$$;
revoke all on function private.recompute_breakdown_subtree_depth(uuid) from public;

-- Strict server-side validation for ship breakdown particular values.
create function private.validate_particular_value(
  p_attr_key text,
  p_data_type text,
  p_options jsonb,
  p_value text
)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_val text := nullif(btrim(coalesce(p_value, '')), '');
  v_num numeric;
  v_date date;
  v_item text;
  v_allowed text[];
begin
  if v_val is null then
    return null;
  end if;

  if p_data_type = 'integer' then
    if v_val !~ '^-?[0-9]+$' then
      raise exception 'invalid_particular_value:%', p_attr_key
        using errcode = '22023', detail = format('Expected integer for %s', p_attr_key);
    end if;
  elsif p_data_type = 'decimal' then
    begin
      v_num := v_val::numeric;
    exception when others then
      raise exception 'invalid_particular_value:%', p_attr_key
        using errcode = '22023', detail = format('Expected decimal number for %s', p_attr_key);
    end;
  elsif p_data_type = 'boolean' then
    if lower(v_val) not in ('true', 'false', 'yes', 'no', '1', '0') then
      raise exception 'invalid_particular_value:%', p_attr_key
        using errcode = '22023', detail = format('Expected boolean for %s', p_attr_key);
    end if;
    v_val := case when lower(v_val) in ('true', 'yes', '1') then 'true' else 'false' end;
  elsif p_data_type = 'date' then
    begin
      v_date := v_val::date;
      v_val := to_char(v_date, 'YYYY-MM-DD');
    exception when others then
      raise exception 'invalid_particular_value:%', p_attr_key
        using errcode = '22023', detail = format('Expected YYYY-MM-DD date for %s', p_attr_key);
    end;
  elsif p_data_type = 'selection' then
    if p_options is not null and jsonb_typeof(p_options) = 'array' and jsonb_array_length(p_options) > 0 then
      select array_agg(elem)
        into v_allowed
        from jsonb_array_elements_text(p_options) as elem;
      if not (v_val = any(v_allowed)) then
        raise exception 'invalid_particular_value:%', p_attr_key
          using errcode = '22023', detail = format('Value "%s" is not in allowed options for %s', v_val, p_attr_key);
      end if;
    end if;
  elsif p_data_type = 'multi_select' then
    if p_options is not null and jsonb_typeof(p_options) = 'array' and jsonb_array_length(p_options) > 0 then
      select array_agg(elem)
        into v_allowed
        from jsonb_array_elements_text(p_options) as elem;
      foreach v_item in array string_to_array(v_val, ',') loop
        v_item := btrim(v_item);
        if v_item <> '' and not (v_item = any(v_allowed)) then
          raise exception 'invalid_particular_value:%', p_attr_key
            using errcode = '22023', detail = format('Value "%s" is not in allowed options for %s', v_item, p_attr_key);
        end if;
      end loop;
    end if;
  end if;

  return v_val;
end;
$$;
revoke all on function private.validate_particular_value(text, text, jsonb, text) from public;

-- Seed continuous/periodic survey items for a newly created ship breakdown node.
create function private.seed_node_survey_items(
  p_ship_id uuid,
  p_node_id uuid,
  p_template_node_id integer,
  p_base_date date default current_date
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rec record;
  v_base date := coalesce(p_base_date, current_date);
begin
  if p_template_node_id is null then
    return;
  end if;

  for v_rec in
    select survey_catalog_id, scheme, interval_months
      from core.breakdown_template_node_survey_item
     where template_node_id = p_template_node_id
  loop
    insert into fleet.ship_breakdown_survey_item (
      ship_id,
      ship_breakdown_node_id,
      survey_catalog_id,
      scheme,
      interval_months,
      next_due_date,
      status
    ) values (
      p_ship_id,
      p_node_id,
      v_rec.survey_catalog_id,
      v_rec.scheme,
      v_rec.interval_months,
      case when v_rec.interval_months is not null then (v_base + make_interval(months => v_rec.interval_months))::date else null end,
      'active'
    )
    on conflict (ship_breakdown_node_id, survey_catalog_id, scheme) do nothing;
  end loop;
end;
$$;
revoke all on function private.seed_node_survey_items(uuid, uuid, integer, date) from public;

-- Instantiate a published breakdown template onto a ship (with quantity expansion).
create function private.instantiate_breakdown(
  p_ship_id uuid,
  p_template_id integer,
  p_quantities jsonb default '{}'::jsonb,
  p_excluded_template_node_ids integer[] default '{}'::integer[]
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
    if not exists (
      select 1 from core.breakdown_template_ship_type
       where template_id = p_template_id
         and vessel_type_mms = any (private.ship_all_types_mms(p_ship_id))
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
revoke all on function private.instantiate_breakdown(uuid, integer, jsonb, integer[]) from public;

-- Clone active breakdown structure and non-unique particulars from a sister ship.
create function private.clone_ship_breakdown(
  p_target_ship_id uuid,
  p_source_ship_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
revoke all on function private.clone_ship_breakdown(uuid, uuid) from public;

-- Compute diff between a ship's current breakdown and a newer published template.
create function private.breakdown_template_diff(
  p_ship_id uuid,
  p_new_template_id integer
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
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
revoke all on function private.breakdown_template_diff(uuid, integer) from public;

-- Human-readable path for a ship breakdown node (e.g. "Machinery › Main Engine").
create function private.ship_breakdown_path(p_node_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  with recursive seed as (
    select n.id, n.parent_node_id, n.name, n.ship_id
      from fleet.ship_breakdown_node n
     where n.id = p_node_id
       and (
         (private.caller_role() like 'int_%' or private.caller_role() in ('postgres', 'mms_owner', 'worker'))
         or exists (
           select 1
             from fleet.ship_party sp
            where sp.ship_id = n.ship_id
              and sp.org_id = any (private.my_org_ids())
              and sp.valid @> now()
         )
       )
  ),
  ancestors as (
    select id, parent_node_id, name, 0 as step
      from seed
    union all
    select p.id, p.parent_node_id, p.name, a.step + 1
      from fleet.ship_breakdown_node p
      join ancestors a on p.id = a.parent_node_id
     where a.step < 32
  )
  select string_agg(name, ' › ' order by step desc)
    from ancestors;
$$;

grant execute on function private.ship_breakdown_path(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
revoke execute on function private.ship_breakdown_path(uuid) from public;

-- Phase 4 & ADR-0042: Commit staged continuous survey decisions and fallback checklist credits on report release.
create function private.credit_ship_breakdown_items_for_job(
  p_job_id uuid,
  p_job_report_id uuid default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_credit_date date;
  v_count integer := 0;
  v_rec record;
  v_new_credit_date date;
  v_new_next_due date;
begin
  -- Prefer latest attendance date on the job, falling back to current_date
  select coalesce(max(a.attended_to)::date, current_date)
    into v_credit_date
    from survey.attendance_record a
   where a.job_id = p_job_id;

  -- Step 1 (ADR-0042): Apply explicit staged continuous survey item decisions for this job
  for v_rec in
    select
      jcsi.id as line_id,
      jcsi.action,
      jcsi.credit_method,
      jcsi.examination_date,
      jcsi.ce_overhaul_date,
      jcsi.postpone_to,
      jcsi.postponement_reason,
      jcsi.linked_finding_line_id,
      jcsi.remarks,
      sbsi.id as sbsi_id,
      sbsi.ship_id,
      sbsi.ship_breakdown_node_id,
      sbsi.scheme,
      sbsi.interval_months,
      sbsi.last_credited_date,
      sbsi.next_due_date,
      sbsi.postponed_to,
      sbsi.postponement_count,
      sbn.ship_breakdown_id,
      sbn.code as node_code,
      sbn.name as node_name
      from survey.job_continuous_survey_item jcsi
      join fleet.ship_breakdown_survey_item sbsi
        on sbsi.id = jcsi.ship_breakdown_survey_item_id
       and sbsi.status = 'active'
      join fleet.ship_breakdown_node sbn
        on sbn.id = sbsi.ship_breakdown_node_id
     where jcsi.job_id = p_job_id
       and jcsi.posted_report_id is null
     order by jcsi.created_at, jcsi.id
  loop
    if v_rec.action = 'credit' then
      -- Per Class CMS rules, CE confirmatory credits anchor to the Chief Engineer overhaul date
      v_new_credit_date := case
        when v_rec.credit_method = 'ce_confirmatory'
          then coalesce(v_rec.ce_overhaul_date, v_rec.examination_date, v_credit_date)
        else coalesce(v_rec.examination_date, v_credit_date)
      end;
      v_new_credit_date := greatest(coalesce(v_rec.last_credited_date, v_new_credit_date), v_new_credit_date);
      v_new_next_due := case
        when v_rec.interval_months is not null
          then (v_new_credit_date + make_interval(months => v_rec.interval_months))::date
        else v_rec.next_due_date
      end;

      update fleet.ship_breakdown_survey_item
         set last_credited_date = v_new_credit_date,
             last_credited_job_id = p_job_id,
             last_credit_method = v_rec.credit_method,
             next_due_date = v_new_next_due,
             postponed_to = null,
             postponement_count = 0
       where id = v_rec.sbsi_id;

      insert into fleet.ship_breakdown_event (
        ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type,
        public_summary, internal_note, job_id, old_values, new_values, recorded_by
      ) values (
        v_rec.ship_id, v_rec.ship_breakdown_id, v_rec.ship_breakdown_node_id, 'survey_item_credited',
        format('%s item credited (%s) on %s; next due %s', v_rec.scheme, v_rec.credit_method, v_new_credit_date, coalesce(v_new_next_due::text, 'N/A')),
        v_rec.remarks,
        p_job_id,
        jsonb_build_object(
          'last_credited_date', v_rec.last_credited_date,
          'next_due_date', v_rec.next_due_date,
          'postponed_to', v_rec.postponed_to
        ),
        jsonb_build_object(
          'last_credited_date', v_new_credit_date,
          'next_due_date', v_new_next_due,
          'credit_method', v_rec.credit_method,
          'ce_overhaul_date', v_rec.ce_overhaul_date
        ),
        private.uid()
      );

      v_count := v_count + 1;

    elsif v_rec.action = 'postpone' then
      update fleet.ship_breakdown_survey_item
         set postponed_to = v_rec.postpone_to,
             postponement_count = postponement_count + 1
       where id = v_rec.sbsi_id;

      insert into fleet.ship_breakdown_event (
        ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type,
        public_summary, internal_note, job_id, old_values, new_values, recorded_by
      ) values (
        v_rec.ship_id, v_rec.ship_breakdown_id, v_rec.ship_breakdown_node_id, 'survey_item_postponed',
        format('%s item postponed to %s (%s)', v_rec.scheme, v_rec.postpone_to, v_rec.postponement_reason),
        v_rec.remarks,
        p_job_id,
        jsonb_build_object(
          'postponed_to', v_rec.postponed_to,
          'postponement_count', v_rec.postponement_count
        ),
        jsonb_build_object(
          'postponed_to', v_rec.postpone_to,
          'postponement_count', v_rec.postponement_count + 1,
          'postponement_reason', v_rec.postponement_reason
        ),
        private.uid()
      );

      v_count := v_count + 1;
    end if;

    if p_job_report_id is not null then
      update survey.job_continuous_survey_item
         set posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_rec.line_id;
    end if;
  end loop;

  -- Step 2 (ADR-0040 fallback): Credit active unstaged items whose node has a local checklist entry with credits_breakdown_item = true
  for v_rec in
    select
      sbsi.id,
      sbsi.interval_months,
      coalesce(max(ce.completed_at)::date, v_credit_date) as item_credit_date
      from survey.checklist_entry ce
      join core.checklist_result cr
        on cr.code = ce.result
       and cr.credits_breakdown_item is true
      join fleet.ship_breakdown_survey_item sbsi
        on sbsi.ship_breakdown_node_id = ce.ship_breakdown_node_id
       and sbsi.status = 'active'
      left join survey.survey_line sl on sl.id = ce.survey_line_id
     where ce.job_id = p_job_id
       and ce.is_applicable is true
       and ce.ship_breakdown_node_id is not null
       and ce.carried_from_job_id is null
       and (sl.survey_catalog_id is null or sl.survey_catalog_id = sbsi.survey_catalog_id)
       and not exists (
         select 1 from survey.job_continuous_survey_item jcsi
          where jcsi.job_id = p_job_id
            and jcsi.ship_breakdown_survey_item_id = sbsi.id
       )
     group by sbsi.id, sbsi.interval_months
  loop
    update fleet.ship_breakdown_survey_item
       set last_credited_date = greatest(coalesce(last_credited_date, v_rec.item_credit_date), v_rec.item_credit_date),
           last_credited_job_id = p_job_id,
           last_credit_method = 'checklist_auto',
           next_due_date = case
             when v_rec.interval_months is not null
               then (greatest(coalesce(last_credited_date, v_rec.item_credit_date), v_rec.item_credit_date) + make_interval(months => v_rec.interval_months))::date
             else next_due_date
           end,
           postponed_to = null,
           postponement_count = 0
     where id = v_rec.id
       and last_credited_job_id is distinct from p_job_id
       and (last_credited_date is null or v_rec.item_credit_date >= last_credited_date);
    if found then
      v_count := v_count + 1;
    end if;
  end loop;

  return v_count;
end;
$$;
revoke all on function private.credit_ship_breakdown_items_for_job(uuid, uuid) from public;

-- Phase 5: Non-blocking ESP advisories for ballast spaces with poor/uncoated coating or substantial corrosion.
create function private.ship_esp_advisories(p_ship_id uuid)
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
  if not (
    (private.caller_role() like 'int_%' or private.caller_role() in ('postgres', 'mms_owner', 'worker'))
    or exists (
      select 1
        from fleet.ship_party sp
       where sp.ship_id = p_ship_id
         and sp.org_id = any (private.my_org_ids())
         and sp.valid @> now()
    )
  ) then
    return '[]'::jsonb;
  end if;

  for v_rec in
    with latest as (
      select distinct on (c.ship_breakdown_node_id)
        c.ship_breakdown_node_id,
        c.assessed_date,
        c.coating_condition,
        c.coating_type,
        c.corrosion_level
      from fleet.ship_breakdown_condition c
      where c.ship_id = p_ship_id
      order by c.ship_breakdown_node_id, c.assessed_date desc, c.created_at desc
    )
    select
      n.id as node_id,
      n.code,
      n.name,
      st.is_ballast,
      st.esp_relevant,
      l.assessed_date,
      l.coating_condition,
      l.coating_type,
      l.corrosion_level
    from fleet.ship_breakdown_node n
    join core.space_type st on st.code = n.space_type
    join latest l on l.ship_breakdown_node_id = n.id
    where n.ship_id = p_ship_id
      and n.status = 'active'
      and st.esp_relevant is true
      and (
        (st.is_ballast is true and (
          l.coating_condition in ('poor', 'not_coated')
          or l.coating_type in ('soft', 'semi_hard', 'none')
        ))
        or l.corrosion_level in ('substantial', 'excessive')
      )
    order by n.code
  loop
    v_advisories := v_advisories || jsonb_build_array(jsonb_build_object(
      'kind', 'esp_annual_examination_candidate',
      'nodeId', v_rec.node_id,
      'code', v_rec.code,
      'name', v_rec.name,
      'assessedDate', v_rec.assessed_date,
      'coatingCondition', v_rec.coating_condition,
      'corrosionLevel', v_rec.corrosion_level,
      'message', format(
        'ESP Advisory: %s (%s) has coating=%s, corrosion=%s (assessed %s) — consider annual internal examination.',
        v_rec.name,
        v_rec.code,
        coalesce(v_rec.coating_condition, 'n/a'),
        coalesce(v_rec.corrosion_level, 'n/a'),
        v_rec.assessed_date
      )
    ));
  end loop;

  return v_advisories;
end;
$$;

grant execute on function private.ship_esp_advisories(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
revoke execute on function private.ship_esp_advisories(uuid) from public;

revoke all on function private.breakdown_event_append_only() from public;
revoke all on function private.breakdown_template_immutable() from public;
revoke all on function private.breakdown_template_node_tree_check() from public;
revoke all on function private.ship_breakdown_node_tree_check() from public;
