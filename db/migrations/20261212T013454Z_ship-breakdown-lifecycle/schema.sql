-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION breakdown_event_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
AS $$
begin
  raise exception 'breakdown_log_append_only' using errcode = '42501';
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

CREATE OR REPLACE FUNCTION breakdown_template_immutable()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION breakdown_template_node_tree_check()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION credit_ship_breakdown_items_for_job(
    p_job_id uuid
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_credit_date date;
  v_count integer := 0;
  v_rec record;
begin
  -- Prefer latest attendance date on the job, falling back to current_date
  select coalesce(max(a.attended_to)::date, current_date)
    into v_credit_date
    from survey.attendance_record a
   where a.job_id = p_job_id;

  -- Credit active items whose node has a satisfactory checklist entry ('S' or 'C') on this job
  for v_rec in
    select distinct sbsi.id, sbsi.interval_months
      from survey.checklist_entry ce
      join fleet.ship_breakdown_survey_item sbsi
        on sbsi.ship_breakdown_node_id = ce.ship_breakdown_node_id
       and sbsi.status = 'active'
      left join survey.survey_line sl on sl.id = ce.survey_line_id
     where ce.job_id = p_job_id
       and ce.ship_breakdown_node_id is not null
       and ce.result in ('S', 'C')
       and (sl.survey_catalog_id is null or sl.survey_catalog_id = sbsi.survey_catalog_id)
  loop
    update fleet.ship_breakdown_survey_item
       set last_credited_date = v_credit_date,
           last_credited_job_id = p_job_id,
           next_due_date = case
             when v_rec.interval_months is not null
               then (v_credit_date + make_interval(months => v_rec.interval_months))::date
             else next_due_date
           end,
           postponed_to = null
     where id = v_rec.id;
    v_count := v_count + 1;
  end loop;

  return v_count;
end;
$$;

CREATE OR REPLACE FUNCTION recompute_breakdown_subtree_depth(
    p_root_node_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION seed_node_survey_items(
    p_ship_id uuid,
    p_node_id uuid,
    p_template_node_id integer,
    p_base_date date DEFAULT CURRENT_DATE
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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
      node_kind, space_type, code, instance_no, name, description,
      sort_order, status, installed_date, is_from_template
    ) values (
      v_new_bd_id, p_target_ship_id,
      case when v_node.parent_node_id is null then null else (v_map ->> v_node.parent_node_id::text)::uuid end,
      v_node.template_node_id,
      v_node.node_kind, v_node.space_type, v_node.code, v_node.instance_no,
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
          node_kind, space_type, code, instance_no, name, description,
          sort_order, status, installed_date, is_from_template
        ) values (
          v_bd_id, p_ship_id, v_parent_ship_id, v_node.id,
          v_node.node_kind, v_node.space_type, left(v_code, 50),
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

CREATE OR REPLACE FUNCTION ship_breakdown_node_tree_check()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION ship_breakdown_path(
    p_node_id uuid
)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  with recursive ancestors as (
    select id, parent_node_id, name, 0 as step
      from fleet.ship_breakdown_node
     where id = p_node_id
    union all
    select p.id, p.parent_node_id, p.name, a.step + 1
      from fleet.ship_breakdown_node p
      join ancestors a on p.id = a.parent_node_id
     where a.step < 32
  )
  select string_agg(name, ' › ' order by step desc)
    from ancestors;
$$;

CREATE OR REPLACE FUNCTION ship_esp_advisories(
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

CREATE OR REPLACE FUNCTION validate_particular_value(
    p_attr_key text,
    p_data_type text,
    p_options jsonb,
    p_value text
)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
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

REVOKE EXECUTE ON FUNCTION breakdown_template_diff(p_ship_id uuid, p_new_template_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION clone_ship_breakdown(p_target_ship_id uuid, p_source_ship_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION credit_ship_breakdown_items_for_job(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION instantiate_breakdown(p_ship_id uuid, p_template_id integer, p_quantities jsonb, p_excluded_template_node_ids integer[]) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION recompute_breakdown_subtree_depth(p_root_node_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION seed_node_survey_items(p_ship_id uuid, p_node_id uuid, p_template_node_id integer, p_base_date date) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION validate_particular_value(p_attr_key text, p_data_type text, p_options jsonb, p_value text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_viewer;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

CREATE TABLE IF NOT EXISTS breakdown_change_reason (
    code varchar(40),
    label varchar(120) NOT NULL,
    description text,
    requires_reference boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT breakdown_change_reason_pkey PRIMARY KEY (code)
);

ALTER TABLE breakdown_change_reason ENABLE ROW LEVEL SECURITY;

CREATE POLICY breakdown_change_reason_read ON breakdown_change_reason FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS breakdown_node_kind (
    code varchar(30),
    label varchar(100) NOT NULL,
    description text,
    sort_order integer DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT breakdown_node_kind_pkey PRIMARY KEY (code)
);

ALTER TABLE breakdown_node_kind ENABLE ROW LEVEL SECURITY;

CREATE POLICY breakdown_node_kind_read ON breakdown_node_kind FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS breakdown_template_node_survey_item (
    id integer GENERATED ALWAYS AS IDENTITY,
    template_node_id integer NOT NULL,
    survey_catalog_id integer NOT NULL,
    scheme varchar(20) DEFAULT 'CMS' NOT NULL,
    interval_months integer DEFAULT 60 NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT breakdown_template_node_survey_item_pkey PRIMARY KEY (id),
    CONSTRAINT uq_tnode_survey_item UNIQUE (template_node_id, survey_catalog_id, scheme),
    CONSTRAINT breakdown_template_node_survey_item_template_node_id_fkey FOREIGN KEY (template_node_id) REFERENCES breakdown_template_node (id) ON DELETE CASCADE,
    CONSTRAINT chk_tnode_survey_interval CHECK (interval_months >= 1 AND interval_months <= 120),
    CONSTRAINT chk_tnode_survey_scheme CHECK (scheme::text IN ('CMS'::character varying, 'CHS'::character varying, 'PERIODIC'::character varying))
);

CREATE INDEX IF NOT EXISTS breakdown_template_node_si_cat_ix ON breakdown_template_node_survey_item (survey_catalog_id);

CREATE INDEX IF NOT EXISTS breakdown_template_node_si_node_ix ON breakdown_template_node_survey_item (template_node_id);

ALTER TABLE breakdown_template_node_survey_item ENABLE ROW LEVEL SECURITY;

CREATE POLICY breakdown_template_node_survey_item_read ON breakdown_template_node_survey_item FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS breakdown_template_ship_type (
    template_id integer,
    vessel_type_mms varchar(2),
    CONSTRAINT breakdown_template_ship_type_pk PRIMARY KEY (template_id, vessel_type_mms),
    CONSTRAINT breakdown_template_ship_type_template_id_fkey FOREIGN KEY (template_id) REFERENCES breakdown_template (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS breakdown_template_ship_type_vt_ix ON breakdown_template_ship_type (vessel_type_mms);

ALTER TABLE breakdown_template_ship_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY breakdown_template_ship_type_read ON breakdown_template_ship_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS space_type (
    code varchar(30),
    label varchar(100) NOT NULL,
    is_ballast boolean DEFAULT false NOT NULL,
    esp_relevant boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT space_type_pkey PRIMARY KEY (code)
);

ALTER TABLE space_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY space_type_read ON space_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE breakdown_template_node_survey_item
ADD CONSTRAINT breakdown_template_node_survey_item_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES survey_audit_catalog (id) ON DELETE RESTRICT;

ALTER TABLE breakdown_template_ship_type
ADD CONSTRAINT breakdown_template_ship_type_vessel_type_mms_fkey FOREIGN KEY (vessel_type_mms) REFERENCES vessel_type_mms (code);

CREATE OR REPLACE TRIGGER breakdown_template_node_si_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON breakdown_template_node_survey_item
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER breakdown_template_ship_type_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON breakdown_template_ship_type
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

ALTER TABLE breakdown_template DROP COLUMN vessel_type;

ALTER TABLE breakdown_template
ADD COLUMN status varchar(20) DEFAULT 'draft' NOT NULL CONSTRAINT breakdown_template_status_ck CHECK (status::text IN ('draft'::character varying, 'published'::character varying, 'retired'::character varying));

ALTER TABLE breakdown_template ADD COLUMN published_at timestamptz;

ALTER TABLE breakdown_template ADD COLUMN published_by uuid;

ALTER TABLE breakdown_template ADD COLUMN row_version integer DEFAULT 1 NOT NULL;

CREATE OR REPLACE TRIGGER breakdown_template_immutable
    BEFORE UPDATE OR DELETE ON breakdown_template
    FOR EACH ROW
    EXECUTE FUNCTION private.breakdown_template_immutable();

CREATE OR REPLACE TRIGGER breakdown_template_stamp
    BEFORE INSERT OR UPDATE ON breakdown_template
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

ALTER TABLE breakdown_template_node DROP COLUMN node_type;

ALTER TABLE breakdown_template_node
ADD COLUMN node_kind varchar(30) DEFAULT 'system' NOT NULL CONSTRAINT breakdown_template_node_node_kind_fkey REFERENCES breakdown_node_kind (code);

ALTER TABLE breakdown_template_node
ADD COLUMN space_type varchar(30) CONSTRAINT breakdown_template_node_space_type_fkey REFERENCES space_type (code);

ALTER TABLE breakdown_template_node ADD COLUMN instance_code_pattern varchar(50);

ALTER TABLE breakdown_template_node
ADD COLUMN class_notation_id integer CONSTRAINT breakdown_template_node_notation_fk REFERENCES class_notation (id) ON DELETE SET NULL;

ALTER TABLE breakdown_template_node ALTER COLUMN is_instantiable SET DEFAULT false;

ALTER TABLE core.breakdown_template_node
ADD CONSTRAINT chk_template_node_default_qty CHECK (default_quantity >= 1 AND default_quantity <= 50) NOT VALID;

ALTER TABLE core.breakdown_template_node VALIDATE CONSTRAINT chk_template_node_default_qty;

CREATE OR REPLACE TRIGGER breakdown_template_node_tree_check
    BEFORE INSERT OR UPDATE ON breakdown_template_node
    FOR EACH ROW
    EXECUTE FUNCTION private.breakdown_template_node_tree_check();



ALTER TABLE breakdown_template_node_particular ADD COLUMN is_internal boolean DEFAULT false NOT NULL;

CREATE OR REPLACE TRIGGER breakdown_template_node_part_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON breakdown_template_node_particular
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

GRANT SELECT ON TABLE breakdown_change_reason TO ext_user;

GRANT SELECT ON TABLE breakdown_change_reason TO int_auditor;

GRANT SELECT ON TABLE breakdown_change_reason TO int_compliance;

GRANT SELECT ON TABLE breakdown_change_reason TO int_coordinator;

GRANT SELECT ON TABLE breakdown_change_reason TO int_finance;

GRANT SELECT ON TABLE breakdown_change_reason TO int_hr;

GRANT SELECT ON TABLE breakdown_change_reason TO int_manager;

GRANT SELECT ON TABLE breakdown_change_reason TO int_surveyor;

GRANT SELECT ON TABLE breakdown_change_reason TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_change_reason TO int_training;

GRANT SELECT ON TABLE breakdown_change_reason TO int_viewer;

GRANT SELECT ON TABLE breakdown_node_kind TO ext_user;

GRANT SELECT ON TABLE breakdown_node_kind TO int_auditor;

GRANT SELECT ON TABLE breakdown_node_kind TO int_compliance;

GRANT SELECT ON TABLE breakdown_node_kind TO int_coordinator;

GRANT SELECT ON TABLE breakdown_node_kind TO int_finance;

GRANT SELECT ON TABLE breakdown_node_kind TO int_hr;

GRANT SELECT ON TABLE breakdown_node_kind TO int_manager;

GRANT SELECT ON TABLE breakdown_node_kind TO int_surveyor;

GRANT SELECT ON TABLE breakdown_node_kind TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_node_kind TO int_training;

GRANT SELECT ON TABLE breakdown_node_kind TO int_viewer;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO ext_user;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_auditor;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_compliance;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_coordinator;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_finance;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_hr;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_manager;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_surveyor;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_training;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_viewer;

GRANT SELECT ON TABLE breakdown_template_ship_type TO ext_user;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_auditor;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_compliance;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_coordinator;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_finance;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_hr;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_manager;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_surveyor;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_training;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_viewer;

GRANT SELECT ON TABLE space_type TO ext_user;

GRANT SELECT ON TABLE space_type TO int_auditor;

GRANT SELECT ON TABLE space_type TO int_compliance;

GRANT SELECT ON TABLE space_type TO int_coordinator;

GRANT SELECT ON TABLE space_type TO int_finance;

GRANT SELECT ON TABLE space_type TO int_hr;

GRANT SELECT ON TABLE space_type TO int_manager;

GRANT SELECT ON TABLE space_type TO int_surveyor;

GRANT SELECT ON TABLE space_type TO int_sysadmin;

GRANT SELECT ON TABLE space_type TO int_training;

GRANT SELECT ON TABLE space_type TO int_viewer;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER TABLE ship DROP COLUMN breakdown_template_id;

DROP INDEX IF EXISTS ship_breakdown_template_ix;

CREATE TABLE fleet.ship_breakdown (
  id uuid NOT NULL DEFAULT uuidv7() PRIMARY KEY,
  ship_id uuid NOT NULL REFERENCES fleet.ship (id) ON DELETE CASCADE,
  template_id integer REFERENCES core.breakdown_template (id) ON DELETE SET NULL,
  instantiated_at timestamptz NOT NULL DEFAULT now(),
  instantiated_by uuid REFERENCES iam.app_user (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid,
  row_version integer NOT NULL DEFAULT 1,
  CONSTRAINT ship_breakdown_ship_uk UNIQUE (ship_id)
);
CREATE INDEX ship_breakdown_template_fk_ix ON fleet.ship_breakdown (template_id);
CREATE TRIGGER ship_breakdown_stamp
  BEFORE INSERT OR UPDATE ON fleet.ship_breakdown
  FOR EACH ROW EXECUTE FUNCTION private.stamp();
CREATE TRIGGER ship_breakdown_audit_capture
  AFTER INSERT OR UPDATE OR DELETE ON fleet.ship_breakdown
  FOR EACH ROW EXECUTE FUNCTION private.audit_capture();
ALTER TABLE fleet.ship_breakdown ENABLE ROW LEVEL SECURITY;
CREATE POLICY ship_breakdown_staff_read ON fleet.ship_breakdown
  FOR SELECT TO int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  USING (true);
CREATE POLICY ship_breakdown_ext_read ON fleet.ship_breakdown
  FOR SELECT TO ext_user
  USING (EXISTS (
    SELECT 1
    FROM fleet.ship_party sp
    WHERE sp.ship_id = fleet.ship_breakdown.ship_id
      AND sp.org_id = ANY ((SELECT private.my_org_ids())::uuid[])
      AND sp.valid @> now()
  ));
GRANT SELECT ON fleet.ship_breakdown TO
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

CREATE TABLE fleet.ship_breakdown_node (
  id uuid NOT NULL DEFAULT uuidv7() PRIMARY KEY,
  ship_breakdown_id uuid NOT NULL REFERENCES fleet.ship_breakdown (id) ON DELETE CASCADE,
  ship_id uuid NOT NULL REFERENCES fleet.ship (id) ON DELETE CASCADE,
  parent_node_id uuid,
  template_node_id integer REFERENCES core.breakdown_template_node (id) ON DELETE SET NULL,
  node_kind varchar(30) NOT NULL DEFAULT 'system' REFERENCES core.breakdown_node_kind (code),
  space_type varchar(30) REFERENCES core.space_type (code),
  code varchar(50) NOT NULL,
  instance_no integer,
  name varchar(200) NOT NULL,
  description text,
  depth integer NOT NULL DEFAULT 0,
  sort_order integer NOT NULL DEFAULT 0,
  status varchar(20) NOT NULL DEFAULT 'active',
  installed_date date,
  removed_date date,
  replaces_node_id uuid REFERENCES fleet.ship_breakdown_node (id) ON DELETE SET NULL,
  is_from_template boolean NOT NULL DEFAULT true,
  is_modified boolean NOT NULL DEFAULT false,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid,
  row_version integer NOT NULL DEFAULT 1,
  CONSTRAINT uq_ship_node_breakdown_id_id UNIQUE (ship_breakdown_id, id),
  CONSTRAINT fk_ship_node_parent_same_breakdown
    FOREIGN KEY (ship_breakdown_id, parent_node_id)
    REFERENCES fleet.ship_breakdown_node (ship_breakdown_id, id) ON DELETE RESTRICT,
  CONSTRAINT chk_no_self_parent_ship CHECK (parent_node_id IS NULL OR id <> parent_node_id),
  CONSTRAINT chk_ship_node_status CHECK (status IN ('active', 'removed')),
  CONSTRAINT chk_ship_node_removed_date CHECK (
    (status = 'removed' AND removed_date IS NOT NULL)
    OR (status = 'active' AND removed_date IS NULL)
  )
);
CREATE UNIQUE INDEX uq_ship_node_live_code ON fleet.ship_breakdown_node (ship_breakdown_id, code) WHERE (status = 'active');
CREATE INDEX ship_breakdown_node_breakdown_ix ON fleet.ship_breakdown_node (ship_breakdown_id);
CREATE INDEX ship_breakdown_node_ship_ix ON fleet.ship_breakdown_node (ship_id, status);
CREATE INDEX ship_breakdown_node_parent_ix ON fleet.ship_breakdown_node (parent_node_id);
CREATE INDEX ship_breakdown_node_template_ix ON fleet.ship_breakdown_node (template_node_id);
CREATE INDEX ship_breakdown_node_replaces_ix ON fleet.ship_breakdown_node (replaces_node_id);
CREATE TRIGGER ship_breakdown_node_tree_check
  BEFORE INSERT OR UPDATE ON fleet.ship_breakdown_node
  FOR EACH ROW EXECUTE FUNCTION private.ship_breakdown_node_tree_check();
CREATE TRIGGER ship_breakdown_node_stamp
  BEFORE INSERT OR UPDATE ON fleet.ship_breakdown_node
  FOR EACH ROW EXECUTE FUNCTION private.stamp();
CREATE TRIGGER ship_breakdown_node_audit_capture
  AFTER INSERT OR UPDATE OR DELETE ON fleet.ship_breakdown_node
  FOR EACH ROW EXECUTE FUNCTION private.audit_capture();
ALTER TABLE fleet.ship_breakdown_node ENABLE ROW LEVEL SECURITY;
CREATE POLICY ship_breakdown_node_staff_read ON fleet.ship_breakdown_node
  FOR SELECT TO int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  USING (true);
CREATE POLICY ship_breakdown_node_ext_read ON fleet.ship_breakdown_node
  FOR SELECT TO ext_user
  USING (EXISTS (
    SELECT 1
    FROM fleet.ship_breakdown sb
    JOIN fleet.ship_party sp ON sp.ship_id = sb.ship_id
    WHERE sb.id = fleet.ship_breakdown_node.ship_breakdown_id
      AND sp.org_id = ANY ((SELECT private.my_org_ids())::uuid[])
      AND sp.valid @> now()
  ));
GRANT SELECT ON fleet.ship_breakdown_node TO
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

CREATE TABLE fleet.ship_breakdown_node_particular (
  id uuid NOT NULL DEFAULT uuidv7() PRIMARY KEY,
  ship_breakdown_node_id uuid NOT NULL REFERENCES fleet.ship_breakdown_node (id) ON DELETE CASCADE,
  template_particular_id integer REFERENCES core.breakdown_template_node_particular (id) ON DELETE SET NULL,
  attr_key varchar(100) NOT NULL,
  attr_title varchar(200) NOT NULL,
  attr_value text,
  data_type core.data_type_enum NOT NULL DEFAULT 'text',
  unit varchar(20),
  selection_options jsonb,
  is_internal boolean NOT NULL DEFAULT false,
  is_modified boolean NOT NULL DEFAULT false,
  sort_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid,
  row_version integer NOT NULL DEFAULT 1,
  CONSTRAINT uq_snode_attr UNIQUE (ship_breakdown_node_id, attr_key)
);
CREATE INDEX ship_breakdown_node_part_node_ix ON fleet.ship_breakdown_node_particular (ship_breakdown_node_id);
CREATE INDEX ship_breakdown_node_part_tmpl_ix ON fleet.ship_breakdown_node_particular (template_particular_id);
CREATE TRIGGER ship_breakdown_node_particular_stamp
  BEFORE INSERT OR UPDATE ON fleet.ship_breakdown_node_particular
  FOR EACH ROW EXECUTE FUNCTION private.stamp();
CREATE TRIGGER ship_breakdown_node_particular_audit_capture
  AFTER INSERT OR UPDATE OR DELETE ON fleet.ship_breakdown_node_particular
  FOR EACH ROW EXECUTE FUNCTION private.audit_capture();
ALTER TABLE fleet.ship_breakdown_node_particular ENABLE ROW LEVEL SECURITY;
CREATE POLICY ship_breakdown_node_particular_staff_read ON fleet.ship_breakdown_node_particular
  FOR SELECT TO int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  USING (true);
CREATE POLICY ship_breakdown_node_particular_ext_read ON fleet.ship_breakdown_node_particular
  FOR SELECT TO ext_user
  USING (
    is_internal IS FALSE
    AND EXISTS (
      SELECT 1
      FROM fleet.ship_breakdown_node sbn
      JOIN fleet.ship_breakdown sb ON sb.id = sbn.ship_breakdown_id
      JOIN fleet.ship_party sp ON sp.ship_id = sb.ship_id
      WHERE sbn.id = fleet.ship_breakdown_node_particular.ship_breakdown_node_id
        AND sp.org_id = ANY ((SELECT private.my_org_ids())::uuid[])
        AND sp.valid @> now()
    )
  );
GRANT SELECT ON fleet.ship_breakdown_node_particular TO
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

CREATE TABLE IF NOT EXISTS ship_breakdown_condition (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    ship_breakdown_node_id uuid NOT NULL,
    assessed_date date NOT NULL,
    coating_condition varchar(20),
    coating_type varchar(20),
    corrosion_level varchar(20),
    wastage_pct numeric(5,2),
    job_id uuid,
    assessed_by uuid,
    remarks text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_breakdown_condition_pkey PRIMARY KEY (id),
    CONSTRAINT ship_breakdown_condition_ship_breakdown_node_id_fkey FOREIGN KEY (ship_breakdown_node_id) REFERENCES ship_breakdown_node (id) ON DELETE CASCADE,
    CONSTRAINT ship_breakdown_condition_ship_id_fkey FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE CASCADE,
    CONSTRAINT chk_sbc_coating_condition CHECK (coating_condition IS NULL OR (coating_condition::text IN ('good'::character varying, 'fair'::character varying, 'poor'::character varying, 'not_coated'::character varying))),
    CONSTRAINT chk_sbc_coating_type CHECK (coating_type IS NULL OR (coating_type::text IN ('hard'::character varying, 'soft'::character varying, 'semi_hard'::character varying, 'none'::character varying))),
    CONSTRAINT chk_sbc_corrosion_level CHECK (corrosion_level IS NULL OR (corrosion_level::text IN ('none'::character varying, 'slight'::character varying, 'moderate'::character varying, 'substantial'::character varying, 'excessive'::character varying))),
    CONSTRAINT chk_sbc_wastage_pct CHECK (wastage_pct IS NULL OR wastage_pct >= 0::numeric AND wastage_pct <= 100::numeric)
);

CREATE INDEX IF NOT EXISTS ship_breakdown_condition_job_ix ON ship_breakdown_condition (job_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_condition_node_ix ON ship_breakdown_condition (ship_breakdown_node_id, assessed_date DESC);

CREATE INDEX IF NOT EXISTS ship_breakdown_condition_ship_ix ON ship_breakdown_condition (ship_id, assessed_date DESC);

ALTER TABLE ship_breakdown_condition ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_breakdown_condition_ext_read ON ship_breakdown_condition FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = ship_breakdown_condition.ship_id) AND (sp.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) AND (sp.valid @> now()))));

CREATE POLICY ship_breakdown_condition_staff_read ON ship_breakdown_condition FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ship_breakdown_event (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    ship_breakdown_id uuid NOT NULL,
    ship_breakdown_node_id uuid,
    event_type varchar(40) NOT NULL,
    reason_code varchar(40),
    public_summary text,
    internal_note text,
    reference_no varchar(100),
    job_id uuid,
    old_values jsonb,
    new_values jsonb,
    recorded_by uuid,
    recorded_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT ship_breakdown_event_pkey PRIMARY KEY (id),
    CONSTRAINT ship_breakdown_event_ship_breakdown_id_fkey FOREIGN KEY (ship_breakdown_id) REFERENCES ship_breakdown (id) ON DELETE CASCADE,
    CONSTRAINT ship_breakdown_event_ship_breakdown_node_id_fkey FOREIGN KEY (ship_breakdown_node_id) REFERENCES ship_breakdown_node (id) ON DELETE SET NULL,
    CONSTRAINT ship_breakdown_event_ship_id_fkey FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE CASCADE,
    CONSTRAINT ship_breakdown_event_type_ck CHECK (event_type::text IN ('instantiated'::character varying, 'cloned'::character varying, 'node_added'::character varying, 'node_updated'::character varying, 'node_moved'::character varying, 'particulars_updated'::character varying, 'node_removed'::character varying, 'node_replaced'::character varying, 'template_upgraded'::character varying, 'condition_recorded'::character varying))
);

CREATE INDEX IF NOT EXISTS ship_breakdown_event_job_ix ON ship_breakdown_event (job_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_event_node_ix ON ship_breakdown_event (ship_breakdown_node_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_event_ship_ix ON ship_breakdown_event (ship_id, recorded_at DESC);

ALTER TABLE ship_breakdown_event ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_breakdown_event_ext_read ON ship_breakdown_event FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = ship_breakdown_event.ship_id) AND (sp.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) AND (sp.valid @> now()))));

CREATE POLICY ship_breakdown_event_staff_read ON ship_breakdown_event FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ship_breakdown_survey_item (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    ship_breakdown_node_id uuid NOT NULL,
    survey_catalog_id integer NOT NULL,
    scheme varchar(20) DEFAULT 'CMS' NOT NULL,
    interval_months integer DEFAULT 60 NOT NULL,
    last_credited_date date,
    last_credited_job_id uuid,
    next_due_date date,
    postponed_to date,
    status varchar(20) DEFAULT 'active' NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_breakdown_survey_item_pkey PRIMARY KEY (id),
    CONSTRAINT uq_ship_breakdown_survey_item UNIQUE (ship_breakdown_node_id, survey_catalog_id, scheme),
    CONSTRAINT ship_breakdown_survey_item_ship_breakdown_node_id_fkey FOREIGN KEY (ship_breakdown_node_id) REFERENCES ship_breakdown_node (id) ON DELETE CASCADE,
    CONSTRAINT ship_breakdown_survey_item_ship_id_fkey FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE CASCADE,
    CONSTRAINT chk_sbsi_interval CHECK (interval_months >= 1 AND interval_months <= 120),
    CONSTRAINT chk_sbsi_scheme CHECK (scheme::text IN ('CMS'::character varying, 'CHS'::character varying, 'PERIODIC'::character varying)),
    CONSTRAINT chk_sbsi_status CHECK (status::text IN ('active'::character varying, 'retired'::character varying))
);

CREATE INDEX IF NOT EXISTS ship_breakdown_survey_item_cat_ix ON ship_breakdown_survey_item (survey_catalog_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_survey_item_job_ix ON ship_breakdown_survey_item (last_credited_job_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_survey_item_node_ix ON ship_breakdown_survey_item (ship_breakdown_node_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_survey_item_ship_ix ON ship_breakdown_survey_item (ship_id, status, next_due_date);

ALTER TABLE ship_breakdown_survey_item ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_breakdown_survey_item_ext_read ON ship_breakdown_survey_item FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = ship_breakdown_survey_item.ship_id) AND (sp.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) AND (sp.valid @> now()))));

CREATE POLICY ship_breakdown_survey_item_staff_read ON ship_breakdown_survey_item FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE ship_breakdown_condition
ADD CONSTRAINT ship_breakdown_condition_assessed_by_fkey FOREIGN KEY (assessed_by) REFERENCES iam.app_user (id);

ALTER TABLE ship_breakdown_event
ADD CONSTRAINT ship_breakdown_event_reason_code_fkey FOREIGN KEY (reason_code) REFERENCES core.breakdown_change_reason (code);

ALTER TABLE ship_breakdown_event
ADD CONSTRAINT ship_breakdown_event_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES iam.app_user (id);

ALTER TABLE ship_breakdown_survey_item
ADD CONSTRAINT ship_breakdown_survey_item_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES core.survey_audit_catalog (id) ON DELETE RESTRICT;

CREATE OR REPLACE TRIGGER ship_breakdown_condition_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_breakdown_condition
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_breakdown_condition_stamp
    BEFORE INSERT OR UPDATE ON ship_breakdown_condition
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER ship_breakdown_event_append_only
    BEFORE UPDATE OR DELETE ON ship_breakdown_event
    FOR EACH ROW
    EXECUTE FUNCTION private.breakdown_event_append_only();

CREATE OR REPLACE TRIGGER ship_breakdown_survey_item_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_breakdown_survey_item
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_breakdown_survey_item_stamp
    BEFORE INSERT OR UPDATE ON ship_breakdown_survey_item
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

ALTER TABLE finding_comment
ADD COLUMN ship_breakdown_node_id uuid CONSTRAINT finding_comment_breakdown_node_fk REFERENCES ship_breakdown_node (id) ON DELETE RESTRICT;




GRANT SELECT ON TABLE ship_breakdown_condition TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_training;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_viewer;

GRANT SELECT ON TABLE ship_breakdown_event TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_event TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_event TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_event TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_event TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_event TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_event TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_event TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_event TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_event TO int_training;

GRANT SELECT ON TABLE ship_breakdown_event TO int_viewer;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_training;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_viewer;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;



ALTER TABLE survey.checklist_entry
ADD CONSTRAINT checklist_entry_node_fk FOREIGN KEY (ship_breakdown_node_id) REFERENCES fleet.ship_breakdown_node (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.checklist_entry VALIDATE CONSTRAINT checklist_entry_node_fk;



ALTER TABLE survey.checklist_entry_particular
ADD CONSTRAINT checklist_entry_particular_node_fk FOREIGN KEY (ship_breakdown_node_id) REFERENCES fleet.ship_breakdown_node (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.checklist_entry_particular VALIDATE CONSTRAINT checklist_entry_particular_node_fk;

ALTER TABLE finding_line
ADD COLUMN ship_breakdown_node_id uuid CONSTRAINT finding_line_breakdown_node_fk REFERENCES fleet.ship_breakdown_node (id) ON DELETE RESTRICT;



ALTER TABLE survey_request_item
ADD COLUMN ship_breakdown_survey_item_id uuid CONSTRAINT survey_request_item_sbsi_fk REFERENCES fleet.ship_breakdown_survey_item (id) ON DELETE RESTRICT;

ALTER TABLE survey_request_item DROP CONSTRAINT survey_request_item_target_ck;

ALTER TABLE survey.survey_request_item
ADD CONSTRAINT survey_request_item_target_ck CHECK (num_nonnulls(survey_audit_id, finding_comment_id, survey_catalog_id, ship_breakdown_survey_item_id) = 1) NOT VALID;

ALTER TABLE survey.survey_request_item VALIDATE CONSTRAINT survey_request_item_target_ck;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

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
        node_kind, space_type, instance_code_pattern, class_notation_id,
        sort_order, is_instantiable, default_quantity, is_mandatory, is_leaf, is_active
      ) values (
        v_new_id,
        case when v_node.parent_node_id is null then null else (v_map ->> v_node.parent_node_id::text)::integer end,
        v_node.code, v_node.name, v_node.description, v_node.category,
        v_node.node_kind, v_node.space_type, v_node.instance_code_pattern, v_node.class_notation_id,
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

CREATE OR REPLACE FUNCTION breakdown_template_delete(
    p_template_id integer,
    p_reason text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_tpl record;
begin
  perform private.assert_authority('core.breakdown_template.manage');

  select * into v_tpl from core.breakdown_template where id = p_template_id for update;
  if not found then
    raise exception 'breakdown_template_not_found' using errcode = 'P0002';
  end if;
  if v_tpl.status <> 'draft' then
    raise exception 'published_template_immutable' using errcode = '22023';
  end if;
  if exists (select 1 from fleet.ship_breakdown where template_id = p_template_id)
     or exists (select 1 from core.breakdown_template where parent_template_id = p_template_id) then
    raise exception 'breakdown_template_in_use' using errcode = '23503';
  end if;

  delete from core.breakdown_template where id = p_template_id;

  perform private.emit_event(
    'core.breakdown_template.deleted', 'success', 'breakdown_template', null, null, p_reason,
    jsonb_build_object('template_id', p_template_id, 'code', v_tpl.code, 'version', v_tpl.version)
  );

  return p_template_id;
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
  if exists (select 1 from fleet.ship_breakdown_node where template_node_id = p_template_node_id)
     or exists (select 1 from core.checklist_item where breakdown_template_node_id = p_template_node_id) then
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

CREATE OR REPLACE FUNCTION breakdown_template_node_particular_delete(
    p_particular_id integer
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_status text;
begin
  perform private.assert_authority('core.breakdown_template.manage');

  select t.status into v_status
    from core.breakdown_template_node_particular p
    join core.breakdown_template_node n on n.id = p.template_node_id
    join core.breakdown_template t on t.id = n.template_id
   where p.id = p_particular_id;
  if v_status is null then
    raise exception 'breakdown_template_particular_not_found' using errcode = 'P0002';
  end if;
  if v_status <> 'draft' then
    raise exception 'published_template_immutable' using errcode = '22023';
  end if;
  if exists (select 1 from fleet.ship_breakdown_node_particular where template_particular_id = p_particular_id) then
    raise exception 'breakdown_template_particular_in_use' using errcode = '23503';
  end if;

  delete from core.breakdown_template_node_particular where id = p_particular_id;
  return p_particular_id;
end;
$$;

CREATE OR REPLACE FUNCTION breakdown_template_node_particular_upsert(
    p_template_node_id integer,
    p_attr_key text,
    p_attr_title text,
    p_data_type core.data_type_enum DEFAULT 'text'::core.data_type_enum,
    p_default_value text DEFAULT NULL,
    p_selection_options jsonb DEFAULT NULL,
    p_unit text DEFAULT NULL,
    p_is_required boolean DEFAULT false,
    p_is_internal boolean DEFAULT false,
    p_sort_order integer DEFAULT 0,
    p_particular_id integer DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_status text;
  v_id integer;
  v_key text := lower(btrim(coalesce(p_attr_key, '')));
  v_title text := btrim(coalesce(p_attr_title, ''));
begin
  perform private.assert_authority('core.breakdown_template.manage');

  select t.status into v_status
    from core.breakdown_template_node n
    join core.breakdown_template t on t.id = n.template_id
   where n.id = p_template_node_id;
  if v_status is null then
    raise exception 'breakdown_template_node_not_found' using errcode = 'P0002';
  end if;
  if v_status <> 'draft' then
    raise exception 'published_template_immutable' using errcode = '22023';
  end if;
  if v_key = '' or v_title = '' then
    raise exception 'invalid_particular_fields' using errcode = '22023';
  end if;

  if p_particular_id is null then
    insert into core.breakdown_template_node_particular (
      template_node_id, attr_key, attr_title, data_type, default_value,
      selection_options, unit, is_required, is_internal, sort_order
    ) values (
      p_template_node_id, left(v_key, 100), left(v_title, 200), p_data_type,
      nullif(btrim(coalesce(p_default_value, '')), ''), p_selection_options,
      nullif(btrim(coalesce(p_unit, '')), ''), coalesce(p_is_required, false),
      coalesce(p_is_internal, false), coalesce(p_sort_order, 0)
    )
    on conflict (template_node_id, attr_key) do update
      set attr_title = excluded.attr_title,
          data_type = excluded.data_type,
          default_value = excluded.default_value,
          selection_options = excluded.selection_options,
          unit = excluded.unit,
          is_required = excluded.is_required,
          is_internal = excluded.is_internal,
          sort_order = excluded.sort_order,
          updated_at = current_timestamp
    returning id into v_id;
  else
    update core.breakdown_template_node_particular
       set attr_key = left(v_key, 100),
           attr_title = left(v_title, 200),
           data_type = p_data_type,
           default_value = nullif(btrim(coalesce(p_default_value, '')), ''),
           selection_options = p_selection_options,
           unit = nullif(btrim(coalesce(p_unit, '')), ''),
           is_required = coalesce(p_is_required, false),
           is_internal = coalesce(p_is_internal, false),
           sort_order = coalesce(p_sort_order, 0),
           updated_at = current_timestamp
     where id = p_particular_id
       and template_node_id = p_template_node_id
    returning id into v_id;
    if v_id is null then
      raise exception 'breakdown_template_particular_not_found' using errcode = 'P0002';
    end if;
  end if;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION breakdown_template_node_survey_item_delete(
    p_survey_item_id integer
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_status text;
begin
  perform private.assert_authority('core.breakdown_template.manage');

  select t.status into v_status
    from core.breakdown_template_node_survey_item si
    join core.breakdown_template_node n on n.id = si.template_node_id
    join core.breakdown_template t on t.id = n.template_id
   where si.id = p_survey_item_id;
  if v_status is null then
    raise exception 'breakdown_template_survey_item_not_found' using errcode = 'P0002';
  end if;
  if v_status <> 'draft' then
    raise exception 'published_template_immutable' using errcode = '22023';
  end if;

  delete from core.breakdown_template_node_survey_item where id = p_survey_item_id;
  return p_survey_item_id;
end;
$$;

CREATE OR REPLACE FUNCTION breakdown_template_node_survey_item_upsert(
    p_template_node_id integer,
    p_survey_catalog_id integer,
    p_scheme text DEFAULT 'CMS',
    p_interval_months integer DEFAULT 60
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_status text;
  v_id integer;
begin
  perform private.assert_authority('core.breakdown_template.manage');

  select t.status into v_status
    from core.breakdown_template_node n
    join core.breakdown_template t on t.id = n.template_id
   where n.id = p_template_node_id;
  if v_status is null then
    raise exception 'breakdown_template_node_not_found' using errcode = 'P0002';
  end if;
  if v_status <> 'draft' then
    raise exception 'published_template_immutable' using errcode = '22023';
  end if;

  insert into core.breakdown_template_node_survey_item (
    template_node_id, survey_catalog_id, scheme, interval_months
  ) values (
    p_template_node_id, p_survey_catalog_id, upper(btrim(coalesce(p_scheme, 'CMS'))),
    greatest(1, least(120, coalesce(p_interval_months, 60)))
  )
  on conflict (template_node_id, survey_catalog_id, scheme) do update
    set interval_months = excluded.interval_months,
        updated_at = current_timestamp
  returning id into v_id;

  return v_id;
end;
$$;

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
    p_is_leaf boolean DEFAULT false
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
      space_type, instance_code_pattern, class_notation_id, sort_order,
      is_instantiable, default_quantity, is_mandatory, is_leaf
    ) values (
      p_template_id, p_parent_node_id, left(v_code, 50), left(v_name, 200),
      nullif(btrim(coalesce(p_description, '')), ''), coalesce(nullif(btrim(p_node_kind), ''), 'system'),
      nullif(btrim(coalesce(p_space_type, '')), ''),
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

CREATE OR REPLACE FUNCTION breakdown_template_publish(
    p_template_id integer,
    p_expected_row_version integer DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_tpl record;
  v_changed integer;
begin
  perform private.assert_authority('core.breakdown_template.manage');

  select * into v_tpl from core.breakdown_template where id = p_template_id for update;
  if not found then
    raise exception 'breakdown_template_not_found' using errcode = 'P0002';
  end if;
  if v_tpl.status <> 'draft' then
    raise exception 'breakdown_template_not_draft' using errcode = '22023';
  end if;
  if not exists (
    select 1 from core.breakdown_template_node
     where template_id = p_template_id and is_active is true
  ) then
    raise exception 'breakdown_template_empty' using errcode = '22023';
  end if;

  update core.breakdown_template
     set status = 'published',
         is_active = true,
         published_at = now(),
         published_by = private.uid()
   where id = p_template_id
     and (p_expected_row_version is null or row_version = p_expected_row_version);
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'core.breakdown_template.published', 'success', 'breakdown_template', null, null, p_reason,
    jsonb_build_object('template_id', p_template_id, 'code', v_tpl.code, 'version', v_tpl.version)
  );

  return p_template_id;
end;
$$;

CREATE OR REPLACE FUNCTION breakdown_template_retire(
    p_template_id integer,
    p_expected_row_version integer DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_tpl record;
  v_changed integer;
begin
  perform private.assert_authority('core.breakdown_template.manage');

  select * into v_tpl from core.breakdown_template where id = p_template_id for update;
  if not found then
    raise exception 'breakdown_template_not_found' using errcode = 'P0002';
  end if;
  if v_tpl.status <> 'published' then
    raise exception 'breakdown_template_not_published' using errcode = '22023';
  end if;

  update core.breakdown_template
     set status = 'retired',
         is_active = false
   where id = p_template_id
     and (p_expected_row_version is null or row_version = p_expected_row_version);
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'core.breakdown_template.retired', 'success', 'breakdown_template', null, null, p_reason,
    jsonb_build_object('template_id', p_template_id, 'code', v_tpl.code, 'version', v_tpl.version)
  );

  return p_template_id;
end;
$$;

CREATE OR REPLACE FUNCTION breakdown_template_update(
    p_template_id integer,
    p_name text,
    p_description text DEFAULT NULL,
    p_vessel_type_codes text[] DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_tpl record;
  v_changed integer;
  v_vt text;
begin
  perform private.assert_authority('core.breakdown_template.manage');

  select * into v_tpl from core.breakdown_template where id = p_template_id for update;
  if not found then
    raise exception 'breakdown_template_not_found' using errcode = 'P0002';
  end if;
  if v_tpl.status <> 'draft' then
    raise exception 'published_template_immutable' using errcode = '22023';
  end if;

  update core.breakdown_template
     set name = left(btrim(coalesce(p_name, name)), 200),
         description = nullif(btrim(coalesce(p_description, '')), '')
   where id = p_template_id
     and (p_expected_row_version is null or row_version = p_expected_row_version);
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if p_vessel_type_codes is not null then
    delete from core.breakdown_template_ship_type where template_id = p_template_id;
    foreach v_vt in array p_vessel_type_codes loop
      if btrim(coalesce(v_vt, '')) <> '' then
        insert into core.breakdown_template_ship_type (template_id, vessel_type_mms)
        values (p_template_id, btrim(v_vt))
        on conflict do nothing;
      end if;
    end loop;
  end if;

  perform private.emit_event(
    'core.breakdown_template.updated', 'success', 'breakdown_template', null, null, p_reason,
    jsonb_build_object('template_id', p_template_id)
  );

  return p_template_id;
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
        node_kind, space_type, code, name, description,
        sort_order, status, installed_date, is_from_template
      ) values (
        v_bd.id, p_ship_id, v_parent_ship_id, v_tn.id,
        v_tn.node_kind, v_tn.space_type, v_tn.code, v_tn.name, v_tn.description,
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

CREATE OR REPLACE FUNCTION ship_breakdown_clone(
    p_target_ship_id uuid,
    p_source_ship_id uuid,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_bd_id uuid;
  v_src_name text;
begin
  perform private.assert_authority('fleet.ship.breakdown.instantiate');

  v_bd_id := private.clone_ship_breakdown(p_target_ship_id, p_source_ship_id);

  select name into v_src_name from fleet.ship where id = p_source_ship_id;

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, event_type, reason_code, public_summary, internal_note,
    new_values, recorded_by
  ) values (
    p_target_ship_id, v_bd_id, 'cloned', 'sister_ship_clone',
    format('Cloned breakdown structure from sister vessel %s', coalesce(v_src_name, p_source_ship_id::text)),
    nullif(btrim(coalesce(p_reason, '')), ''),
    jsonb_build_object('source_ship_id', p_source_ship_id),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.cloned', 'success', 'ship', p_target_ship_id, null, p_reason,
    jsonb_build_object('ship_breakdown_id', v_bd_id, 'source_ship_id', p_source_ship_id)
  );

  return v_bd_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_condition_record(
    p_node_id uuid,
    p_assessed_date date DEFAULT CURRENT_DATE,
    p_coating_condition text DEFAULT NULL,
    p_coating_type text DEFAULT NULL,
    p_corrosion_level text DEFAULT NULL,
    p_wastage_pct numeric DEFAULT NULL,
    p_job_id uuid DEFAULT NULL,
    p_remarks text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_node record;
  v_cond_id uuid;
begin
  perform private.assert_authority('fleet.ship.breakdown.condition.record');

  select * into v_node from fleet.ship_breakdown_node where id = p_node_id;
  if not found then
    raise exception 'breakdown_node_not_found' using errcode = 'P0002';
  end if;
  if v_node.status <> 'active' then
    raise exception 'breakdown_node_not_active' using errcode = '22023';
  end if;

  insert into fleet.ship_breakdown_condition (
    ship_id, ship_breakdown_node_id, assessed_date,
    coating_condition, coating_type, corrosion_level, wastage_pct,
    job_id, assessed_by, remarks
  ) values (
    v_node.ship_id, p_node_id, coalesce(p_assessed_date, current_date),
    nullif(btrim(coalesce(p_coating_condition, '')), ''),
    nullif(btrim(coalesce(p_coating_type, '')), ''),
    nullif(btrim(coalesce(p_corrosion_level, '')), ''),
    p_wastage_pct,
    p_job_id, private.uid(),
    nullif(btrim(coalesce(p_remarks, '')), '')
  )
  returning id into v_cond_id;

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type, reason_code,
    public_summary, job_id, new_values, recorded_by
  ) values (
    v_node.ship_id, v_node.ship_breakdown_id, p_node_id, 'condition_recorded', 'survey_inspection',
    format('Recorded condition assessment for %s (%s): coating %s, corrosion %s',
      v_node.name, v_node.code,
      coalesce(p_coating_condition, 'n/a'),
      coalesce(p_corrosion_level, 'n/a')),
    p_job_id,
    jsonb_build_object(
      'condition_id', v_cond_id,
      'assessed_date', coalesce(p_assessed_date, current_date),
      'coating_condition', p_coating_condition,
      'coating_type', p_coating_type,
      'corrosion_level', p_corrosion_level,
      'wastage_pct', p_wastage_pct
    ),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.condition_recorded', 'success', 'ship', v_node.ship_id, null, p_remarks,
    jsonb_build_object('node_id', p_node_id, 'condition_id', v_cond_id, 'coating_condition', p_coating_condition, 'corrosion_level', p_corrosion_level)
  );

  return v_cond_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_instantiate(
    p_ship_id uuid,
    p_template_id integer,
    p_quantities jsonb DEFAULT '{}',
    p_excluded_template_node_ids integer[] DEFAULT '{}'::integer[],
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_bd_id uuid;
  v_tpl record;
begin
  perform private.assert_authority('fleet.ship.breakdown.instantiate');

  v_bd_id := private.instantiate_breakdown(p_ship_id, p_template_id, p_quantities, p_excluded_template_node_ids);

  select code, name, version into v_tpl from core.breakdown_template where id = p_template_id;

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, event_type, reason_code, public_summary, internal_note,
    new_values, recorded_by
  ) values (
    p_ship_id, v_bd_id, 'instantiated', 'initial_setup',
    format('Instantiated breakdown from template %s (%s v%s)', v_tpl.name, v_tpl.code, v_tpl.version),
    nullif(btrim(coalesce(p_reason, '')), ''),
    jsonb_build_object('template_id', p_template_id, 'quantities', coalesce(p_quantities, '{}'::jsonb)),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.instantiated', 'success', 'ship', p_ship_id, null, p_reason,
    jsonb_build_object('ship_breakdown_id', v_bd_id, 'template_id', p_template_id)
  );

  return v_bd_id;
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
    p_job_id uuid DEFAULT NULL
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
    ship_breakdown_id, ship_id, parent_node_id, node_kind, space_type,
    code, name, description, sort_order, status, installed_date, is_from_template
  ) values (
    v_bd.id, p_ship_id, p_parent_node_id,
    coalesce(nullif(btrim(p_node_kind), ''), 'equipment'),
    nullif(btrim(coalesce(p_space_type, '')), ''),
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

CREATE OR REPLACE FUNCTION ship_breakdown_node_move(
    p_node_id uuid,
    p_new_parent_node_id uuid DEFAULT NULL,
    p_sort_order integer DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL,
    p_reason_code text DEFAULT 'data_correction',
    p_public_summary text DEFAULT NULL,
    p_internal_note text DEFAULT NULL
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
begin
  perform private.assert_authority('fleet.ship.breakdown.edit');

  select * into v_node from fleet.ship_breakdown_node where id = p_node_id for update;
  if not found then
    raise exception 'breakdown_node_not_found' using errcode = 'P0002';
  end if;
  if v_node.status <> 'active' then
    raise exception 'breakdown_node_not_active' using errcode = '22023';
  end if;

  update fleet.ship_breakdown_node
     set parent_node_id = p_new_parent_node_id,
         sort_order = coalesce(p_sort_order, sort_order),
         is_modified = true
   where id = p_node_id
     and (p_expected_row_version is null or row_version = p_expected_row_version);
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.recompute_breakdown_subtree_depth(p_node_id);

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type, reason_code,
    public_summary, internal_note, old_values, new_values, recorded_by
  ) values (
    v_node.ship_id, v_node.ship_breakdown_id, p_node_id, 'node_moved',
    nullif(btrim(coalesce(p_reason_code, '')), ''),
    coalesce(nullif(btrim(coalesce(p_public_summary, '')), ''), format('Moved %s (%s)', v_node.name, v_node.code)),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    jsonb_build_object('parent_node_id', v_node.parent_node_id),
    jsonb_build_object('parent_node_id', p_new_parent_node_id),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.node_moved', 'success', 'ship', v_node.ship_id, null, p_public_summary,
    jsonb_build_object('node_id', p_node_id, 'new_parent_node_id', p_new_parent_node_id)
  );

  return p_node_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_node_particulars_save(
    p_node_id uuid,
    p_particulars jsonb,
    p_expected_row_version integer DEFAULT NULL,
    p_reason_code text DEFAULT 'data_correction',
    p_public_summary text DEFAULT NULL,
    p_internal_note text DEFAULT NULL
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
  v_item jsonb;
  v_key text;
  v_existing record;
  v_dtype core.data_type_enum;
  v_opts jsonb;
  v_clean_val text;
  v_old_vals jsonb := '{}'::jsonb;
  v_new_vals jsonb := '{}'::jsonb;
begin
  perform private.assert_authority('fleet.ship.breakdown.edit');

  select * into v_node from fleet.ship_breakdown_node where id = p_node_id for update;
  if not found then
    raise exception 'breakdown_node_not_found' using errcode = 'P0002';
  end if;
  if v_node.status <> 'active' then
    raise exception 'breakdown_node_not_active' using errcode = '22023';
  end if;
  if p_particulars is null or jsonb_typeof(p_particulars) <> 'array' then
    raise exception 'invalid_particulars_payload' using errcode = '22023';
  end if;

  for v_item in select * from jsonb_array_elements(p_particulars) loop
    v_key := lower(btrim(coalesce(v_item ->> 'attrKey', v_item ->> 'attr_key', '')));
    if v_key = '' then
      raise exception 'invalid_particular_key' using errcode = '22023';
    end if;

    select * into v_existing
      from fleet.ship_breakdown_node_particular
     where ship_breakdown_node_id = p_node_id
       and attr_key = v_key;

    if found then
      v_dtype := v_existing.data_type;
      v_opts := v_existing.selection_options;
      v_clean_val := private.validate_particular_value(v_key, v_dtype::text, v_opts, v_item ->> 'attrValue');
      v_old_vals := jsonb_set(v_old_vals, array[v_key], to_jsonb(v_existing.attr_value));
      v_new_vals := jsonb_set(v_new_vals, array[v_key], to_jsonb(v_clean_val));

      update fleet.ship_breakdown_node_particular
         set attr_value = v_clean_val,
             is_modified = true
       where id = v_existing.id;
    else
      v_dtype := coalesce(nullif(v_item ->> 'dataType', '')::core.data_type_enum, 'text'::core.data_type_enum);
      v_opts := v_item -> 'selectionOptions';
      v_clean_val := private.validate_particular_value(v_key, v_dtype::text, v_opts, v_item ->> 'attrValue');
      v_new_vals := jsonb_set(v_new_vals, array[v_key], to_jsonb(v_clean_val));

      insert into fleet.ship_breakdown_node_particular (
        ship_breakdown_node_id, attr_key, attr_title, attr_value, data_type,
        unit, selection_options, is_internal, is_modified, sort_order
      ) values (
        p_node_id,
        left(v_key, 100),
        left(coalesce(nullif(btrim(v_item ->> 'attrTitle'), ''), initcap(replace(v_key, '_', ' '))), 200),
        v_clean_val,
        v_dtype,
        nullif(btrim(coalesce(v_item ->> 'unit', '')), ''),
        v_opts,
        coalesce((v_item ->> 'isInternal')::boolean, false),
        true,
        coalesce((v_item ->> 'sortOrder')::integer, 100)
      );
    end if;
  end loop;

  -- Bump node row_version & is_modified with optimistic locking check
  update fleet.ship_breakdown_node
     set is_modified = true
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
    v_node.ship_id, v_node.ship_breakdown_id, p_node_id, 'particulars_updated',
    nullif(btrim(coalesce(p_reason_code, '')), ''),
    coalesce(nullif(btrim(coalesce(p_public_summary, '')), ''), format('Updated particulars for %s (%s)', v_node.name, v_node.code)),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    v_old_vals, v_new_vals, private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.particulars_updated', 'success', 'ship', v_node.ship_id, null, p_public_summary,
    jsonb_build_object('node_id', p_node_id, 'code', v_node.code)
  );

  return p_node_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_node_remove(
    p_node_id uuid,
    p_removed_date date DEFAULT CURRENT_DATE,
    p_reason_code text DEFAULT 'decommissioned',
    p_expected_row_version integer DEFAULT NULL,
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
  v_node record;
  v_changed integer;
begin
  perform private.assert_authority('fleet.ship.breakdown.remove');

  select * into v_node from fleet.ship_breakdown_node where id = p_node_id for update;
  if not found then
    raise exception 'breakdown_node_not_found' using errcode = 'P0002';
  end if;
  if v_node.status <> 'active' then
    raise exception 'breakdown_node_already_removed' using errcode = '22023';
  end if;

  -- Block if active children exist
  if exists (
    select 1 from fleet.ship_breakdown_node
     where parent_node_id = p_node_id and status = 'active'
  ) then
    raise exception 'breakdown_node_has_active_children' using errcode = '22023';
  end if;

  -- Block if open findings exist on this node (must close or replace instead)
  if exists (
    select 1 from fleet.finding_comment
     where ship_breakdown_node_id = p_node_id
       and is_active is true
       and status <> 'C'
  ) then
    raise exception 'breakdown_node_has_open_findings' using errcode = '22023';
  end if;

  update fleet.ship_breakdown_node
     set status = 'removed',
         removed_date = coalesce(p_removed_date, current_date),
         is_modified = true
   where id = p_node_id
     and (p_expected_row_version is null or row_version = p_expected_row_version);
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  -- Retire active CMS/CHS survey items on this node
  update fleet.ship_breakdown_survey_item
     set status = 'retired'
   where ship_breakdown_node_id = p_node_id
     and status = 'active';

  insert into fleet.ship_breakdown_event (
    ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type, reason_code,
    public_summary, internal_note, reference_no, job_id, old_values, new_values, recorded_by
  ) values (
    v_node.ship_id, v_node.ship_breakdown_id, p_node_id, 'node_removed',
    nullif(btrim(coalesce(p_reason_code, '')), ''),
    coalesce(nullif(btrim(coalesce(p_public_summary, '')), ''), format('Removed %s (%s)', v_node.name, v_node.code)),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    nullif(btrim(coalesce(p_reference_no, '')), ''),
    p_job_id,
    jsonb_build_object('status', 'active'),
    jsonb_build_object('status', 'removed', 'removed_date', coalesce(p_removed_date, current_date)),
    private.uid()
  );

  perform private.emit_event(
    'fleet.ship.breakdown.node_removed', 'success', 'ship', v_node.ship_id, null, p_public_summary,
    jsonb_build_object('node_id', p_node_id, 'code', v_node.code, 'reason_code', p_reason_code)
  );

  return p_node_id;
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
    node_kind, space_type, code, instance_no, name, description,
    sort_order, status, installed_date, replaces_node_id, is_from_template, is_modified
  ) values (
    v_old.ship_breakdown_id, v_old.ship_id, v_old.parent_node_id, v_old.template_node_id,
    v_old.node_kind, v_old.space_type, v_code, v_old.instance_no, v_name, v_old.description,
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
    p_internal_note text DEFAULT NULL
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
    jsonb_build_object('name', v_node.name, 'node_kind', v_node.node_kind, 'space_type', v_node.space_type),
    jsonb_build_object('name', v_name, 'node_kind', coalesce(p_node_kind, v_node.node_kind), 'space_type', p_space_type),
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
      'parentNodeId', n.parent_node_id,
      'code', n.code,
      'name', n.name,
      'nodeKind', n.node_kind,
      'nodeKindLabel', nk.label,
      'spaceType', n.space_type,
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

CREATE OR REPLACE FUNCTION ship_breakdown_template_diff(
    p_ship_id uuid,
    p_new_template_id integer
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
begin
  if not exists (select 1 from fleet.ship where id = p_ship_id) then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  return private.breakdown_template_diff(p_ship_id, p_new_template_id);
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
  where n.ship_id = p_ship_id
    and (
      (p_parent_node_id is null and n.parent_node_id is null)
      or (p_parent_node_id is not null and n.parent_node_id = p_parent_node_id)
    )
    and (p_include_removed or n.status = 'active');
$$;

CREATE OR REPLACE VIEW breakdown_change_reasons WITH (security_invoker=true) AS
 SELECT code,
    label,
    description,
    requires_reference,
    sort_order,
    is_active
   FROM core.breakdown_change_reason
  ORDER BY sort_order, code;

CREATE OR REPLACE VIEW breakdown_node_kinds WITH (security_invoker=true) AS
 SELECT code,
    label,
    description,
    sort_order,
    is_active
   FROM core.breakdown_node_kind
  ORDER BY sort_order, code;

CREATE OR REPLACE VIEW breakdown_template_node_particulars WITH (security_invoker=true) AS
 SELECT p.id,
    p.template_node_id,
    n.template_id,
    p.attr_key,
    p.attr_title,
    p.data_type,
    p.default_value,
    p.selection_options,
    p.unit,
    p.is_required,
    p.is_internal,
    p.sort_order,
    p.created_at,
    p.updated_at
   FROM core.breakdown_template_node_particular p
     JOIN core.breakdown_template_node n ON n.id = p.template_node_id;

CREATE OR REPLACE VIEW breakdown_template_node_survey_items WITH (security_invoker=true) AS
 SELECT si.id,
    si.template_node_id,
    n.template_id,
    si.survey_catalog_id,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    si.scheme,
    si.interval_months,
    si.created_at,
    si.updated_at
   FROM core.breakdown_template_node_survey_item si
     JOIN core.breakdown_template_node n ON n.id = si.template_node_id
     JOIN core.survey_audit_catalog sac ON sac.id = si.survey_catalog_id;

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
     LEFT JOIN core.class_notation cn ON cn.id = n.class_notation_id;

CREATE OR REPLACE VIEW breakdown_templates WITH (security_invoker=true) AS
 SELECT id,
    code,
    name,
    description,
    version,
    status,
    is_active,
    parent_template_id,
    published_at,
    private.staff_display_name(published_by) AS published_by_name,
    created_at,
    updated_at,
    row_version,
    COALESCE(( SELECT array_agg(st.vessel_type_mms ORDER BY st.vessel_type_mms) AS array_agg
           FROM core.breakdown_template_ship_type st
          WHERE st.template_id = bt.id), '{}'::character varying[]) AS vessel_type_codes,
    ( SELECT count(*)::integer AS count
           FROM core.breakdown_template_node n
          WHERE n.template_id = bt.id AND n.is_active IS TRUE) AS node_count,
    ( SELECT count(*)::integer AS count
           FROM fleet.ship_breakdown sb
          WHERE sb.template_id = bt.id) AS in_use_ship_count,
    status::text = 'draft'::text AND NOT (EXISTS ( SELECT 1
           FROM fleet.ship_breakdown sb
          WHERE sb.template_id = bt.id)) AND NOT (EXISTS ( SELECT 1
           FROM core.breakdown_template child
          WHERE child.parent_template_id = bt.id)) AS can_delete
   FROM core.breakdown_template bt;

CREATE OR REPLACE VIEW ship_breakdown_conditions WITH (security_invoker=true) AS
 SELECT c.id,
    c.ship_id,
    c.ship_breakdown_node_id,
    sbn.code AS node_code,
    sbn.name AS node_name,
    sbn.space_type,
    c.assessed_date,
    c.coating_condition,
    c.coating_type,
    c.corrosion_level,
    c.wastage_pct,
    c.job_id,
    private.staff_display_name(c.assessed_by) AS assessed_by_name,
    c.remarks,
    c.created_at,
    c.updated_at,
    c.row_version
   FROM fleet.ship_breakdown_condition c
     JOIN fleet.ship_breakdown_node sbn ON sbn.id = c.ship_breakdown_node_id;

CREATE OR REPLACE VIEW ship_breakdown_public_events WITH (security_invoker=true) AS
 SELECT e.id,
    e.ship_id,
    e.ship_breakdown_id,
    e.ship_breakdown_node_id,
    sbn.code AS node_code,
    sbn.name AS node_name,
    e.event_type,
    e.reason_code,
    r.label AS reason_label,
    e.public_summary,
        CASE
            WHEN CURRENT_USER ~~ 'int_%'::text THEN e.internal_note
            ELSE NULL::text
        END AS internal_note,
    e.reference_no,
    e.job_id,
    e.old_values,
    e.new_values,
    private.staff_display_name(e.recorded_by) AS recorded_by_name,
    e.recorded_at
   FROM fleet.ship_breakdown_event e
     LEFT JOIN fleet.ship_breakdown_node sbn ON sbn.id = e.ship_breakdown_node_id
     LEFT JOIN core.breakdown_change_reason r ON r.code::text = e.reason_code::text;

CREATE OR REPLACE VIEW ship_breakdown_survey_items WITH (security_invoker=true) AS
 SELECT si.id,
    si.ship_id,
    si.ship_breakdown_node_id,
    sbn.code AS node_code,
    sbn.name AS node_name,
    sbn.status AS node_status,
    si.survey_catalog_id,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    si.scheme,
    si.interval_months,
    si.last_credited_date,
    si.last_credited_job_id,
    si.next_due_date,
    si.postponed_to,
    COALESCE(si.postponed_to, si.next_due_date) AS effective_due_date,
    si.status,
    si.created_at,
    si.updated_at,
    si.row_version
   FROM fleet.ship_breakdown_survey_item si
     JOIN fleet.ship_breakdown_node sbn ON sbn.id = si.ship_breakdown_node_id
     JOIN core.survey_audit_catalog sac ON sac.id = si.survey_catalog_id;

CREATE OR REPLACE VIEW space_types WITH (security_invoker=true) AS
 SELECT code,
    label,
    is_ballast,
    esp_relevant,
    sort_order,
    is_active
   FROM core.space_type
  ORDER BY sort_order, code;

CREATE OR REPLACE FUNCTION ship_breakdown_items_due(
    p_ship_id uuid,
    p_horizon_days integer DEFAULT 180
)
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  select coalesce(jsonb_agg(
    to_jsonb(si)
    order by si.effective_due_date asc nulls last, si.node_code asc
  ), '[]'::jsonb)
  from api.ship_breakdown_survey_items si
  where si.ship_id = p_ship_id
    and si.status = 'active'
    and si.node_status = 'active'
    and (
      p_horizon_days is null
      or si.effective_due_date is null
      or si.effective_due_date <= (current_date + make_interval(days => greatest(0, p_horizon_days)))::date
    );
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

REVOKE EXECUTE ON FUNCTION breakdown_template_create(p_code text, p_name text, p_version text, p_description text, p_vessel_type_codes text[], p_clone_from_template_id integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION breakdown_template_delete(p_template_id integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_delete(p_template_node_id integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_particular_delete(p_particular_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_particular_upsert(p_template_node_id integer, p_attr_key text, p_attr_title text, p_data_type core.data_type_enum, p_default_value text, p_selection_options jsonb, p_unit text, p_is_required boolean, p_is_internal boolean, p_sort_order integer, p_particular_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_survey_item_delete(p_survey_item_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_survey_item_upsert(p_template_node_id integer, p_survey_catalog_id integer, p_scheme text, p_interval_months integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION breakdown_template_publish(p_template_id integer, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION breakdown_template_retire(p_template_id integer, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION breakdown_template_update(p_template_id integer, p_name text, p_description text, p_vessel_type_codes text[], p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_apply_template_upgrade(p_ship_id uuid, p_new_template_id integer, p_add_template_node_ids integer[], p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_clone(p_target_ship_id uuid, p_source_ship_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_condition_record(p_node_id uuid, p_assessed_date date, p_coating_condition text, p_coating_type text, p_corrosion_level text, p_wastage_pct numeric, p_job_id uuid, p_remarks text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_instantiate(p_ship_id uuid, p_template_id integer, p_quantities jsonb, p_excluded_template_node_ids integer[], p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_items_due(p_ship_id uuid, p_horizon_days integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_detail(p_node_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_move(p_node_id uuid, p_new_parent_node_id uuid, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_particulars_save(p_node_id uuid, p_particulars jsonb, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_remove(p_node_id uuid, p_removed_date date, p_reason_code text, p_expected_row_version integer, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_replace(p_old_node_id uuid, p_new_name text, p_new_code text, p_installed_date date, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_template_diff(p_ship_id uuid, p_new_template_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_tree(p_ship_id uuid, p_parent_node_id uuid, p_include_removed boolean) FROM PUBLIC;

DROP VIEW IF EXISTS ship_breakdown_node_particulars RESTRICT;

CREATE OR REPLACE VIEW ship_breakdown_node_particulars WITH (security_invoker=true) AS
 SELECT sbnp.id,
    sbnp.ship_breakdown_node_id,
    sbn.ship_breakdown_id,
    sbn.ship_id,
    sbnp.template_particular_id,
    sbnp.attr_key,
    sbnp.attr_title,
    sbnp.attr_value,
    sbnp.selection_options,
    sbnp.data_type,
    sbnp.unit,
    sbnp.is_internal,
    sbnp.is_modified,
    sbnp.sort_order,
    sbnp.created_at,
    sbnp.updated_at,
    sbnp.row_version
   FROM fleet.ship_breakdown_node_particular sbnp
     JOIN fleet.ship_breakdown_node sbn ON sbn.id = sbnp.ship_breakdown_node_id;

DROP VIEW IF EXISTS ship_breakdown_nodes RESTRICT;

CREATE OR REPLACE VIEW ship_breakdown_nodes WITH (security_invoker=true) AS
 SELECT id,
    ship_breakdown_id,
    ship_id,
    parent_node_id,
    template_node_id,
    node_kind,
    space_type,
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

DROP VIEW IF EXISTS ship_breakdowns RESTRICT;

CREATE OR REPLACE VIEW ship_breakdowns WITH (security_invoker=true) AS
 SELECT sb.id,
    sb.ship_id,
    sb.template_id,
    bt.code AS template_code,
    bt.name AS template_name,
    bt.version AS template_version,
    sb.instantiated_at,
    private.staff_display_name(sb.instantiated_by) AS instantiated_by_name,
    sb.created_at,
    sb.updated_at,
    sb.row_version
   FROM fleet.ship_breakdown sb
     LEFT JOIN core.breakdown_template bt ON bt.id = sb.template_id;

DROP VIEW IF EXISTS ship_finding_comments RESTRICT;

CREATE OR REPLACE VIEW ship_finding_comments WITH (security_invoker=true) AS
 SELECT fc.id,
    fc.ship_id,
    fc.org_id,
    fc.finding_type,
    ft.name AS finding_type_name,
    fc.is_private,
    fc.date_issued,
    fc.place_issued,
    fc.due_date,
    fc.status,
    fs.name AS status_name,
    fc.postponed_due_date,
    fc.mms_reference,
    fc.subject,
    fc.body,
    fc.ship_breakdown_node_id,
    private.ship_breakdown_path(fc.ship_breakdown_node_id) AS ship_breakdown_node_path,
    fc.is_active,
    fc.created_at,
    fc.updated_at
   FROM fleet.finding_comment fc
     LEFT JOIN core.finding_type ft ON ft.code::text = fc.finding_type::text
     LEFT JOIN core.finding_status fs ON fs.code::text = fc.status::text;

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
     LEFT JOIN fleet.ship_breakdown sb ON sb.ship_id = s.id
     LEFT JOIN core.breakdown_template bt ON bt.id = sb.template_id;

CREATE OR REPLACE FUNCTION job_review_submit(
    p_job_id uuid,
    p_expected_row_version integer,
    p_decision text,
    p_reason text,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_round_no int;
  v_changed int;
  v_lead_grade int;
  v_reviewer_grade int;
  v_action_kind text;
  v_target_id uuid;
  v_new_status text;
  v_old_ship_status text;
  v_created_finding_id uuid;
begin
  if p_decision not in ('approve', 'request_revision') then
    raise exception 'invalid_review_decision' using errcode = '22023';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_decision = 'request_revision' and (p_notes is null or btrim(p_notes) = '') then
    raise exception 'review_notes_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status <> 'pending_review' then
    raise exception 'invalid_state_transition: job must be in pending_review' using errcode = '22023';
  end if;

  -- Four-eyes & co-participant SoD checks
  if v_job.reviewer_user_id is null or private.uid() <> v_job.reviewer_user_id then
    raise exception 'only_designated_reviewer_can_review' using errcode = '42501';
  end if;
  if v_job.lead_user_id = private.uid() then
    raise exception 'lead_cannot_review_own_job' using errcode = '42501';
  end if;
  if exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = private.uid()
  ) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;

  if v_job.job_type = 'manual_support' then
    perform private.assert_not_break_glass('manual_support.approve');
    if private.active_role() = 'int_sysadmin' then
      raise exception 'insufficient_privilege: sysadmin cannot approve manual_support' using errcode = '42501';
    end if;
    perform private.assert_authority('manual_support.approve');
  elsif v_job.job_type = 'pac' then
    perform private.assert_not_break_glass('pac.job.review');
    perform private.assert_authority('pac.job.review');
  else
    perform private.assert_not_break_glass('survey.job.review');
    perform private.assert_authority('survey.job.review');
  end if;

  -- Re-verify reviewer grade and active qualification at sign-off (ADR-0029 §3.4)
  v_lead_grade := private.user_active_grade(v_job.lead_user_id);
  v_reviewer_grade := private.user_active_grade(private.uid());
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
  end if;
  perform private.assert_job_assignee_eligible(v_job.job_type, private.uid(), 'reviewer', v_lead_grade);

  perform private.set_change_context(p_reason, v_job.org_id);

  select coalesce(max(round_no), 0) + 1 into v_round_no
    from survey.job_review
   where job_id = p_job_id;

  insert into survey.job_review (
    job_id, round_no, reviewer_user_id, decision, reason, notes, created_by
  ) values (
    p_job_id, v_round_no, private.uid(), p_decision, p_reason, p_notes, private.uid()
  );

  if p_decision = 'request_revision' then
    update survey.job
       set job_status = 'executing',
           review_status = 'revision_requested',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = p_job_id
       and row_version = p_expected_row_version;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;

    perform private.emit_event(
      'survey.job.revision_requested', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('round_no', v_round_no, 'notes', p_notes)
    );
    return p_job_id;
  end if;

  -- Decision = 'approve'
  if v_job.job_type = 'manual_support' then
    if not exists (
      select 1
        from core.document d
        join core.document_version dv on dv.document_id = d.id
       where d.entity_type = 'survey_job'
         and d.entity_id = p_job_id
         and dv.scan_status = 'clean'
    ) then
      raise exception 'clean_supporting_document_required' using errcode = '22023';
    end if;

    v_action_kind := coalesce(v_job.staged_payload ->> 'action_kind', '');
    if v_action_kind = 'ship_status_change' then
      v_target_id := coalesce((v_job.staged_payload ->> 'ship_id')::uuid, v_job.ship_id);
      v_new_status := v_job.staged_payload ->> 'new_status';
      if v_target_id is null or v_new_status is null then
        raise exception 'invalid_staged_payload: ship_id and new_status required' using errcode = '22023';
      end if;
      select status into v_old_ship_status from fleet.ship where id = v_target_id for update;
      if not found then
        raise exception 'ship_not_found' using errcode = 'P0002';
      end if;
      update fleet.ship
         set status = v_new_status,
             updated_by = private.uid()
       where id = v_target_id;
      perform private.emit_event(
        'fleet.ship.status_changed', 'success', 'ship', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('previous_status', v_old_ship_status, 'new_status', v_new_status, 'manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_issue' then
      insert into fleet.finding_comment (
        ship_id, org_id, finding_type, is_private, date_issued, place_issued,
        due_date, status, subject, body, regulatory_reference, severity,
        raised_by, created_by
      ) values (
        coalesce((v_job.staged_payload ->> 'ship_id')::uuid, v_job.ship_id),
        coalesce((v_job.staged_payload ->> 'org_id')::uuid, v_job.org_id),
        coalesce(v_job.staged_payload ->> 'finding_type', 'CO'),
        coalesce((v_job.staged_payload ->> 'is_private')::boolean, false),
        coalesce((v_job.staged_payload ->> 'date_issued')::date, current_date),
        v_job.staged_payload ->> 'place_issued',
        (v_job.staged_payload ->> 'due_date')::date,
        coalesce(v_job.staged_payload ->> 'status', 'A'),
        coalesce(v_job.staged_payload ->> 'subject', 'Manual-support finding'),
        coalesce(v_job.staged_payload ->> 'body', p_reason),
        v_job.staged_payload ->> 'regulatory_reference',
        v_job.staged_payload ->> 'severity',
        v_job.lead_user_id,
        private.uid()
      ) returning id into v_created_finding_id;
      perform private.emit_event(
        'fleet.finding.created', 'success', 'finding_comment', v_created_finding_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_update' then
      v_target_id := (v_job.staged_payload ->> 'finding_id')::uuid;
      update fleet.finding_comment
         set subject = coalesce(v_job.staged_payload ->> 'subject', subject),
             body = coalesce(v_job.staged_payload ->> 'body', body),
             due_date = coalesce((v_job.staged_payload ->> 'due_date')::date, due_date),
             postponed_due_date = coalesce((v_job.staged_payload ->> 'postponed_due_date')::date, postponed_due_date),
             status = coalesce(v_job.staged_payload ->> 'status', status),
             regulatory_reference = coalesce(v_job.staged_payload ->> 'regulatory_reference', regulatory_reference),
             severity = coalesce(v_job.staged_payload ->> 'severity', severity),
             updated_by = private.uid()
       where id = v_target_id;
      if not found then
        raise exception 'finding_comment_not_found' using errcode = 'P0002';
      end if;
      perform private.emit_event(
        'fleet.finding.updated', 'success', 'finding_comment', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_close' then
      v_target_id := (v_job.staged_payload ->> 'finding_id')::uuid;
      update fleet.finding_comment
         set status = 'C',
             closed_by = private.uid(),
             closed_at = now(),
             closing_job_id = p_job_id,
             is_active = false,
             updated_by = private.uid()
       where id = v_target_id;
      if not found then
        raise exception 'finding_comment_not_found' using errcode = 'P0002';
      end if;
      perform private.emit_event(
        'fleet.finding.closed', 'success', 'finding_comment', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_delete' then
      v_target_id := (v_job.staged_payload ->> 'finding_id')::uuid;
      update fleet.finding_comment
         set status = 'X',
             closed_by = private.uid(),
             closed_at = now(),
             closing_job_id = p_job_id,
             is_active = false,
             updated_by = private.uid()
       where id = v_target_id;
      if not found then
        raise exception 'finding_comment_not_found' using errcode = 'P0002';
      end if;
      perform private.emit_event(
        'fleet.finding.deleted', 'success', 'finding_comment', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    else
      raise exception 'invalid_manual_support_action_kind' using errcode = '22023';
    end if;

    update survey.job
       set job_status = 'completed',
           review_status = 'approved',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = p_job_id
       and row_version = p_expected_row_version;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;

    perform private.emit_event(
      'survey.job.review_approved', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('round_no', v_round_no, 'action_kind', v_action_kind, 'notes', p_notes)
    );
    perform private.emit_event(
      'survey.job.completed', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('job_type', 'manual_support', 'action_kind', v_action_kind)
    );
  else
    update survey.job
       set job_status = 'approved',
           review_status = 'approved',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = p_job_id
       and row_version = p_expected_row_version;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;

    perform private.credit_ship_breakdown_items_for_job(p_job_id);

    perform private.emit_event(
      'survey.job.review_approved', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('round_no', v_round_no, 'notes', p_notes)
    );
  end if;

  return p_job_id;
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
        'breakdownSummary', (
          select jsonb_build_object(
            'id', b.id,
            'templateId', b.template_id,
            'templateCode', b.template_code,
            'templateName', b.template_name,
            'templateVersion', b.template_version,
            'instantiatedAt', b.instantiated_at,
            'instantiatedByName', b.instantiated_by_name,
            'rowVersion', b.row_version,
            'activeNodeCount', (
              select count(*)::integer
              from fleet.ship_breakdown_node n
              where n.ship_breakdown_id = b.id and n.status = 'active'
            ),
            'removedNodeCount', (
              select count(*)::integer
              from fleet.ship_breakdown_node n
              where n.ship_breakdown_id = b.id and n.status = 'removed'
            ),
            'dueSurveyItemCount', (
              select count(*)::integer
              from fleet.ship_breakdown_survey_item si
              where si.ship_id = b.ship_id
                and si.status = 'active'
                and coalesce(si.postponed_to, si.next_due_date) <= (current_date + interval '180 days')::date
            )
          )
          from api.ship_breakdowns b
          where b.ship_id = p_ship_id
          limit 1
        ),
        'espAdvisories', private.ship_esp_advisories(p_ship_id),
        'surveyRequests', coalesce((
          select jsonb_agg(to_jsonb(r) order by r.created_at desc)
          from api.survey_requests r
          where r.ship_id = p_ship_id
        ), '[]'::jsonb)
      )
    else null
  end;
$$;

GRANT EXECUTE ON FUNCTION breakdown_template_create(p_code text, p_name text, p_version text, p_description text, p_vessel_type_codes text[], p_clone_from_template_id integer, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION breakdown_template_create(p_code text, p_name text, p_version text, p_description text, p_vessel_type_codes text[], p_clone_from_template_id integer, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION breakdown_template_create(p_code text, p_name text, p_version text, p_description text, p_vessel_type_codes text[], p_clone_from_template_id integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION breakdown_template_create(p_code text, p_name text, p_version text, p_description text, p_vessel_type_codes text[], p_clone_from_template_id integer, p_reason text) TO int_finance;

GRANT EXECUTE ON FUNCTION breakdown_template_create(p_code text, p_name text, p_version text, p_description text, p_vessel_type_codes text[], p_clone_from_template_id integer, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION breakdown_template_create(p_code text, p_name text, p_version text, p_description text, p_vessel_type_codes text[], p_clone_from_template_id integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION breakdown_template_create(p_code text, p_name text, p_version text, p_description text, p_vessel_type_codes text[], p_clone_from_template_id integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION breakdown_template_create(p_code text, p_name text, p_version text, p_description text, p_vessel_type_codes text[], p_clone_from_template_id integer, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION breakdown_template_create(p_code text, p_name text, p_version text, p_description text, p_vessel_type_codes text[], p_clone_from_template_id integer, p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION breakdown_template_create(p_code text, p_name text, p_version text, p_description text, p_vessel_type_codes text[], p_clone_from_template_id integer, p_reason text) TO int_viewer;

GRANT EXECUTE ON FUNCTION breakdown_template_delete(p_template_id integer, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION breakdown_template_delete(p_template_id integer, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION breakdown_template_delete(p_template_id integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION breakdown_template_delete(p_template_id integer, p_reason text) TO int_finance;

GRANT EXECUTE ON FUNCTION breakdown_template_delete(p_template_id integer, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION breakdown_template_delete(p_template_id integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION breakdown_template_delete(p_template_id integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION breakdown_template_delete(p_template_id integer, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION breakdown_template_delete(p_template_id integer, p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION breakdown_template_delete(p_template_id integer, p_reason text) TO int_viewer;

GRANT EXECUTE ON FUNCTION breakdown_template_node_delete(p_template_node_id integer, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION breakdown_template_node_delete(p_template_node_id integer, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION breakdown_template_node_delete(p_template_node_id integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION breakdown_template_node_delete(p_template_node_id integer, p_reason text) TO int_finance;

GRANT EXECUTE ON FUNCTION breakdown_template_node_delete(p_template_node_id integer, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION breakdown_template_node_delete(p_template_node_id integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION breakdown_template_node_delete(p_template_node_id integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION breakdown_template_node_delete(p_template_node_id integer, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION breakdown_template_node_delete(p_template_node_id integer, p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION breakdown_template_node_delete(p_template_node_id integer, p_reason text) TO int_viewer;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_delete(p_particular_id integer) TO int_auditor;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_delete(p_particular_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_delete(p_particular_id integer) TO int_coordinator;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_delete(p_particular_id integer) TO int_finance;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_delete(p_particular_id integer) TO int_hr;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_delete(p_particular_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_delete(p_particular_id integer) TO int_surveyor;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_delete(p_particular_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_delete(p_particular_id integer) TO int_training;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_delete(p_particular_id integer) TO int_viewer;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_upsert(p_template_node_id integer, p_attr_key text, p_attr_title text, p_data_type core.data_type_enum, p_default_value text, p_selection_options jsonb, p_unit text, p_is_required boolean, p_is_internal boolean, p_sort_order integer, p_particular_id integer) TO int_auditor;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_upsert(p_template_node_id integer, p_attr_key text, p_attr_title text, p_data_type core.data_type_enum, p_default_value text, p_selection_options jsonb, p_unit text, p_is_required boolean, p_is_internal boolean, p_sort_order integer, p_particular_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_upsert(p_template_node_id integer, p_attr_key text, p_attr_title text, p_data_type core.data_type_enum, p_default_value text, p_selection_options jsonb, p_unit text, p_is_required boolean, p_is_internal boolean, p_sort_order integer, p_particular_id integer) TO int_coordinator;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_upsert(p_template_node_id integer, p_attr_key text, p_attr_title text, p_data_type core.data_type_enum, p_default_value text, p_selection_options jsonb, p_unit text, p_is_required boolean, p_is_internal boolean, p_sort_order integer, p_particular_id integer) TO int_finance;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_upsert(p_template_node_id integer, p_attr_key text, p_attr_title text, p_data_type core.data_type_enum, p_default_value text, p_selection_options jsonb, p_unit text, p_is_required boolean, p_is_internal boolean, p_sort_order integer, p_particular_id integer) TO int_hr;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_upsert(p_template_node_id integer, p_attr_key text, p_attr_title text, p_data_type core.data_type_enum, p_default_value text, p_selection_options jsonb, p_unit text, p_is_required boolean, p_is_internal boolean, p_sort_order integer, p_particular_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_upsert(p_template_node_id integer, p_attr_key text, p_attr_title text, p_data_type core.data_type_enum, p_default_value text, p_selection_options jsonb, p_unit text, p_is_required boolean, p_is_internal boolean, p_sort_order integer, p_particular_id integer) TO int_surveyor;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_upsert(p_template_node_id integer, p_attr_key text, p_attr_title text, p_data_type core.data_type_enum, p_default_value text, p_selection_options jsonb, p_unit text, p_is_required boolean, p_is_internal boolean, p_sort_order integer, p_particular_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_upsert(p_template_node_id integer, p_attr_key text, p_attr_title text, p_data_type core.data_type_enum, p_default_value text, p_selection_options jsonb, p_unit text, p_is_required boolean, p_is_internal boolean, p_sort_order integer, p_particular_id integer) TO int_training;

GRANT EXECUTE ON FUNCTION breakdown_template_node_particular_upsert(p_template_node_id integer, p_attr_key text, p_attr_title text, p_data_type core.data_type_enum, p_default_value text, p_selection_options jsonb, p_unit text, p_is_required boolean, p_is_internal boolean, p_sort_order integer, p_particular_id integer) TO int_viewer;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_delete(p_survey_item_id integer) TO int_auditor;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_delete(p_survey_item_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_delete(p_survey_item_id integer) TO int_coordinator;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_delete(p_survey_item_id integer) TO int_finance;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_delete(p_survey_item_id integer) TO int_hr;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_delete(p_survey_item_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_delete(p_survey_item_id integer) TO int_surveyor;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_delete(p_survey_item_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_delete(p_survey_item_id integer) TO int_training;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_delete(p_survey_item_id integer) TO int_viewer;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_upsert(p_template_node_id integer, p_survey_catalog_id integer, p_scheme text, p_interval_months integer) TO int_auditor;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_upsert(p_template_node_id integer, p_survey_catalog_id integer, p_scheme text, p_interval_months integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_upsert(p_template_node_id integer, p_survey_catalog_id integer, p_scheme text, p_interval_months integer) TO int_coordinator;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_upsert(p_template_node_id integer, p_survey_catalog_id integer, p_scheme text, p_interval_months integer) TO int_finance;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_upsert(p_template_node_id integer, p_survey_catalog_id integer, p_scheme text, p_interval_months integer) TO int_hr;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_upsert(p_template_node_id integer, p_survey_catalog_id integer, p_scheme text, p_interval_months integer) TO int_manager;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_upsert(p_template_node_id integer, p_survey_catalog_id integer, p_scheme text, p_interval_months integer) TO int_surveyor;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_upsert(p_template_node_id integer, p_survey_catalog_id integer, p_scheme text, p_interval_months integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_upsert(p_template_node_id integer, p_survey_catalog_id integer, p_scheme text, p_interval_months integer) TO int_training;

GRANT EXECUTE ON FUNCTION breakdown_template_node_survey_item_upsert(p_template_node_id integer, p_survey_catalog_id integer, p_scheme text, p_interval_months integer) TO int_viewer;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) TO int_auditor;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) TO int_coordinator;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) TO int_finance;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) TO int_hr;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) TO int_surveyor;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) TO int_training;

GRANT EXECUTE ON FUNCTION breakdown_template_node_upsert(p_template_id integer, p_code text, p_name text, p_node_kind text, p_parent_node_id integer, p_node_id integer, p_description text, p_space_type text, p_instance_code_pattern text, p_class_notation_id integer, p_sort_order integer, p_is_instantiable boolean, p_default_quantity integer, p_is_mandatory boolean, p_is_leaf boolean) TO int_viewer;

GRANT EXECUTE ON FUNCTION breakdown_template_publish(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION breakdown_template_publish(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION breakdown_template_publish(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION breakdown_template_publish(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_finance;

GRANT EXECUTE ON FUNCTION breakdown_template_publish(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION breakdown_template_publish(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION breakdown_template_publish(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION breakdown_template_publish(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION breakdown_template_publish(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION breakdown_template_publish(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_viewer;

GRANT EXECUTE ON FUNCTION breakdown_template_retire(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION breakdown_template_retire(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION breakdown_template_retire(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION breakdown_template_retire(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_finance;

GRANT EXECUTE ON FUNCTION breakdown_template_retire(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION breakdown_template_retire(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION breakdown_template_retire(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION breakdown_template_retire(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION breakdown_template_retire(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION breakdown_template_retire(p_template_id integer, p_expected_row_version integer, p_reason text) TO int_viewer;

GRANT EXECUTE ON FUNCTION breakdown_template_update(p_template_id integer, p_name text, p_description text, p_vessel_type_codes text[], p_expected_row_version integer, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION breakdown_template_update(p_template_id integer, p_name text, p_description text, p_vessel_type_codes text[], p_expected_row_version integer, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION breakdown_template_update(p_template_id integer, p_name text, p_description text, p_vessel_type_codes text[], p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION breakdown_template_update(p_template_id integer, p_name text, p_description text, p_vessel_type_codes text[], p_expected_row_version integer, p_reason text) TO int_finance;

GRANT EXECUTE ON FUNCTION breakdown_template_update(p_template_id integer, p_name text, p_description text, p_vessel_type_codes text[], p_expected_row_version integer, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION breakdown_template_update(p_template_id integer, p_name text, p_description text, p_vessel_type_codes text[], p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION breakdown_template_update(p_template_id integer, p_name text, p_description text, p_vessel_type_codes text[], p_expected_row_version integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION breakdown_template_update(p_template_id integer, p_name text, p_description text, p_vessel_type_codes text[], p_expected_row_version integer, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION breakdown_template_update(p_template_id integer, p_name text, p_description text, p_vessel_type_codes text[], p_expected_row_version integer, p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION breakdown_template_update(p_template_id integer, p_name text, p_description text, p_vessel_type_codes text[], p_expected_row_version integer, p_reason text) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_apply_template_upgrade(p_ship_id uuid, p_new_template_id integer, p_add_template_node_ids integer[], p_expected_row_version integer, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_apply_template_upgrade(p_ship_id uuid, p_new_template_id integer, p_add_template_node_ids integer[], p_expected_row_version integer, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_apply_template_upgrade(p_ship_id uuid, p_new_template_id integer, p_add_template_node_ids integer[], p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_apply_template_upgrade(p_ship_id uuid, p_new_template_id integer, p_add_template_node_ids integer[], p_expected_row_version integer, p_reason text) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_apply_template_upgrade(p_ship_id uuid, p_new_template_id integer, p_add_template_node_ids integer[], p_expected_row_version integer, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_apply_template_upgrade(p_ship_id uuid, p_new_template_id integer, p_add_template_node_ids integer[], p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_apply_template_upgrade(p_ship_id uuid, p_new_template_id integer, p_add_template_node_ids integer[], p_expected_row_version integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_apply_template_upgrade(p_ship_id uuid, p_new_template_id integer, p_add_template_node_ids integer[], p_expected_row_version integer, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_apply_template_upgrade(p_ship_id uuid, p_new_template_id integer, p_add_template_node_ids integer[], p_expected_row_version integer, p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_apply_template_upgrade(p_ship_id uuid, p_new_template_id integer, p_add_template_node_ids integer[], p_expected_row_version integer, p_reason text) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_clone(p_target_ship_id uuid, p_source_ship_id uuid, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_clone(p_target_ship_id uuid, p_source_ship_id uuid, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_clone(p_target_ship_id uuid, p_source_ship_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_clone(p_target_ship_id uuid, p_source_ship_id uuid, p_reason text) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_clone(p_target_ship_id uuid, p_source_ship_id uuid, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_clone(p_target_ship_id uuid, p_source_ship_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_clone(p_target_ship_id uuid, p_source_ship_id uuid, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_clone(p_target_ship_id uuid, p_source_ship_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_clone(p_target_ship_id uuid, p_source_ship_id uuid, p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_clone(p_target_ship_id uuid, p_source_ship_id uuid, p_reason text) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_condition_record(p_node_id uuid, p_assessed_date date, p_coating_condition text, p_coating_type text, p_corrosion_level text, p_wastage_pct numeric, p_job_id uuid, p_remarks text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_condition_record(p_node_id uuid, p_assessed_date date, p_coating_condition text, p_coating_type text, p_corrosion_level text, p_wastage_pct numeric, p_job_id uuid, p_remarks text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_condition_record(p_node_id uuid, p_assessed_date date, p_coating_condition text, p_coating_type text, p_corrosion_level text, p_wastage_pct numeric, p_job_id uuid, p_remarks text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_condition_record(p_node_id uuid, p_assessed_date date, p_coating_condition text, p_coating_type text, p_corrosion_level text, p_wastage_pct numeric, p_job_id uuid, p_remarks text) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_condition_record(p_node_id uuid, p_assessed_date date, p_coating_condition text, p_coating_type text, p_corrosion_level text, p_wastage_pct numeric, p_job_id uuid, p_remarks text) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_condition_record(p_node_id uuid, p_assessed_date date, p_coating_condition text, p_coating_type text, p_corrosion_level text, p_wastage_pct numeric, p_job_id uuid, p_remarks text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_condition_record(p_node_id uuid, p_assessed_date date, p_coating_condition text, p_coating_type text, p_corrosion_level text, p_wastage_pct numeric, p_job_id uuid, p_remarks text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_condition_record(p_node_id uuid, p_assessed_date date, p_coating_condition text, p_coating_type text, p_corrosion_level text, p_wastage_pct numeric, p_job_id uuid, p_remarks text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_condition_record(p_node_id uuid, p_assessed_date date, p_coating_condition text, p_coating_type text, p_corrosion_level text, p_wastage_pct numeric, p_job_id uuid, p_remarks text) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_condition_record(p_node_id uuid, p_assessed_date date, p_coating_condition text, p_coating_type text, p_corrosion_level text, p_wastage_pct numeric, p_job_id uuid, p_remarks text) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_instantiate(p_ship_id uuid, p_template_id integer, p_quantities jsonb, p_excluded_template_node_ids integer[], p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_instantiate(p_ship_id uuid, p_template_id integer, p_quantities jsonb, p_excluded_template_node_ids integer[], p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_instantiate(p_ship_id uuid, p_template_id integer, p_quantities jsonb, p_excluded_template_node_ids integer[], p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_instantiate(p_ship_id uuid, p_template_id integer, p_quantities jsonb, p_excluded_template_node_ids integer[], p_reason text) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_instantiate(p_ship_id uuid, p_template_id integer, p_quantities jsonb, p_excluded_template_node_ids integer[], p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_instantiate(p_ship_id uuid, p_template_id integer, p_quantities jsonb, p_excluded_template_node_ids integer[], p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_instantiate(p_ship_id uuid, p_template_id integer, p_quantities jsonb, p_excluded_template_node_ids integer[], p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_instantiate(p_ship_id uuid, p_template_id integer, p_quantities jsonb, p_excluded_template_node_ids integer[], p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_instantiate(p_ship_id uuid, p_template_id integer, p_quantities jsonb, p_excluded_template_node_ids integer[], p_reason text) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_instantiate(p_ship_id uuid, p_template_id integer, p_quantities jsonb, p_excluded_template_node_ids integer[], p_reason text) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_items_due(p_ship_id uuid, p_horizon_days integer) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_breakdown_items_due(p_ship_id uuid, p_horizon_days integer) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_items_due(p_ship_id uuid, p_horizon_days integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_items_due(p_ship_id uuid, p_horizon_days integer) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_items_due(p_ship_id uuid, p_horizon_days integer) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_items_due(p_ship_id uuid, p_horizon_days integer) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_items_due(p_ship_id uuid, p_horizon_days integer) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_items_due(p_ship_id uuid, p_horizon_days integer) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_items_due(p_ship_id uuid, p_horizon_days integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_items_due(p_ship_id uuid, p_horizon_days integer) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_items_due(p_ship_id uuid, p_horizon_days integer) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_add(p_ship_id uuid, p_code text, p_name text, p_node_kind text, p_parent_node_id uuid, p_space_type text, p_description text, p_installed_date date, p_sort_order integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_detail(p_node_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_detail(p_node_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_detail(p_node_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_detail(p_node_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_detail(p_node_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_detail(p_node_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_detail(p_node_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_detail(p_node_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_detail(p_node_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_detail(p_node_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_detail(p_node_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_move(p_node_id uuid, p_new_parent_node_id uuid, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_move(p_node_id uuid, p_new_parent_node_id uuid, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_move(p_node_id uuid, p_new_parent_node_id uuid, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_move(p_node_id uuid, p_new_parent_node_id uuid, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_move(p_node_id uuid, p_new_parent_node_id uuid, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_move(p_node_id uuid, p_new_parent_node_id uuid, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_move(p_node_id uuid, p_new_parent_node_id uuid, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_move(p_node_id uuid, p_new_parent_node_id uuid, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_move(p_node_id uuid, p_new_parent_node_id uuid, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_move(p_node_id uuid, p_new_parent_node_id uuid, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_particulars_save(p_node_id uuid, p_particulars jsonb, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_particulars_save(p_node_id uuid, p_particulars jsonb, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_particulars_save(p_node_id uuid, p_particulars jsonb, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_particulars_save(p_node_id uuid, p_particulars jsonb, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_particulars_save(p_node_id uuid, p_particulars jsonb, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_particulars_save(p_node_id uuid, p_particulars jsonb, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_particulars_save(p_node_id uuid, p_particulars jsonb, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_particulars_save(p_node_id uuid, p_particulars jsonb, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_particulars_save(p_node_id uuid, p_particulars jsonb, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_particulars_save(p_node_id uuid, p_particulars jsonb, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_remove(p_node_id uuid, p_removed_date date, p_reason_code text, p_expected_row_version integer, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_remove(p_node_id uuid, p_removed_date date, p_reason_code text, p_expected_row_version integer, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_remove(p_node_id uuid, p_removed_date date, p_reason_code text, p_expected_row_version integer, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_remove(p_node_id uuid, p_removed_date date, p_reason_code text, p_expected_row_version integer, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_remove(p_node_id uuid, p_removed_date date, p_reason_code text, p_expected_row_version integer, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_remove(p_node_id uuid, p_removed_date date, p_reason_code text, p_expected_row_version integer, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_remove(p_node_id uuid, p_removed_date date, p_reason_code text, p_expected_row_version integer, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_remove(p_node_id uuid, p_removed_date date, p_reason_code text, p_expected_row_version integer, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_remove(p_node_id uuid, p_removed_date date, p_reason_code text, p_expected_row_version integer, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_remove(p_node_id uuid, p_removed_date date, p_reason_code text, p_expected_row_version integer, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_replace(p_old_node_id uuid, p_new_name text, p_new_code text, p_installed_date date, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_replace(p_old_node_id uuid, p_new_name text, p_new_code text, p_installed_date date, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_replace(p_old_node_id uuid, p_new_name text, p_new_code text, p_installed_date date, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_replace(p_old_node_id uuid, p_new_name text, p_new_code text, p_installed_date date, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_replace(p_old_node_id uuid, p_new_name text, p_new_code text, p_installed_date date, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_replace(p_old_node_id uuid, p_new_name text, p_new_code text, p_installed_date date, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_replace(p_old_node_id uuid, p_new_name text, p_new_code text, p_installed_date date, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_replace(p_old_node_id uuid, p_new_name text, p_new_code text, p_installed_date date, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_replace(p_old_node_id uuid, p_new_name text, p_new_code text, p_installed_date date, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_replace(p_old_node_id uuid, p_new_name text, p_new_code text, p_installed_date date, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text, p_reference_no text, p_job_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_node_update(p_node_id uuid, p_name text, p_description text, p_node_kind text, p_space_type text, p_installed_date date, p_sort_order integer, p_expected_row_version integer, p_reason_code text, p_public_summary text, p_internal_note text) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_search(p_ship_id uuid, p_query text, p_node_kind text, p_space_type text, p_include_removed boolean) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_template_diff(p_ship_id uuid, p_new_template_id integer) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_breakdown_template_diff(p_ship_id uuid, p_new_template_id integer) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_template_diff(p_ship_id uuid, p_new_template_id integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_template_diff(p_ship_id uuid, p_new_template_id integer) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_template_diff(p_ship_id uuid, p_new_template_id integer) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_template_diff(p_ship_id uuid, p_new_template_id integer) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_template_diff(p_ship_id uuid, p_new_template_id integer) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_template_diff(p_ship_id uuid, p_new_template_id integer) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_template_diff(p_ship_id uuid, p_new_template_id integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_template_diff(p_ship_id uuid, p_new_template_id integer) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_template_diff(p_ship_id uuid, p_new_template_id integer) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_tree(p_ship_id uuid, p_parent_node_id uuid, p_include_removed boolean) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_breakdown_tree(p_ship_id uuid, p_parent_node_id uuid, p_include_removed boolean) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_tree(p_ship_id uuid, p_parent_node_id uuid, p_include_removed boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_tree(p_ship_id uuid, p_parent_node_id uuid, p_include_removed boolean) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_tree(p_ship_id uuid, p_parent_node_id uuid, p_include_removed boolean) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_tree(p_ship_id uuid, p_parent_node_id uuid, p_include_removed boolean) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_tree(p_ship_id uuid, p_parent_node_id uuid, p_include_removed boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_tree(p_ship_id uuid, p_parent_node_id uuid, p_include_removed boolean) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_tree(p_ship_id uuid, p_parent_node_id uuid, p_include_removed boolean) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_tree(p_ship_id uuid, p_parent_node_id uuid, p_include_removed boolean) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_tree(p_ship_id uuid, p_parent_node_id uuid, p_include_removed boolean) TO int_viewer;

GRANT SELECT ON TABLE breakdown_change_reasons TO ext_user;

GRANT SELECT ON TABLE breakdown_change_reasons TO int_auditor;

GRANT SELECT ON TABLE breakdown_change_reasons TO int_compliance;

GRANT SELECT ON TABLE breakdown_change_reasons TO int_coordinator;

GRANT SELECT ON TABLE breakdown_change_reasons TO int_finance;

GRANT SELECT ON TABLE breakdown_change_reasons TO int_hr;

GRANT SELECT ON TABLE breakdown_change_reasons TO int_manager;

GRANT SELECT ON TABLE breakdown_change_reasons TO int_surveyor;

GRANT SELECT ON TABLE breakdown_change_reasons TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_change_reasons TO int_training;

GRANT SELECT ON TABLE breakdown_change_reasons TO int_viewer;

GRANT SELECT ON TABLE breakdown_node_kinds TO ext_user;

GRANT SELECT ON TABLE breakdown_node_kinds TO int_auditor;

GRANT SELECT ON TABLE breakdown_node_kinds TO int_compliance;

GRANT SELECT ON TABLE breakdown_node_kinds TO int_coordinator;

GRANT SELECT ON TABLE breakdown_node_kinds TO int_finance;

GRANT SELECT ON TABLE breakdown_node_kinds TO int_hr;

GRANT SELECT ON TABLE breakdown_node_kinds TO int_manager;

GRANT SELECT ON TABLE breakdown_node_kinds TO int_surveyor;

GRANT SELECT ON TABLE breakdown_node_kinds TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_node_kinds TO int_training;

GRANT SELECT ON TABLE breakdown_node_kinds TO int_viewer;

GRANT SELECT ON TABLE breakdown_template_node_particulars TO ext_user;

GRANT SELECT ON TABLE breakdown_template_node_particulars TO int_auditor;

GRANT SELECT ON TABLE breakdown_template_node_particulars TO int_compliance;

GRANT SELECT ON TABLE breakdown_template_node_particulars TO int_coordinator;

GRANT SELECT ON TABLE breakdown_template_node_particulars TO int_finance;

GRANT SELECT ON TABLE breakdown_template_node_particulars TO int_hr;

GRANT SELECT ON TABLE breakdown_template_node_particulars TO int_manager;

GRANT SELECT ON TABLE breakdown_template_node_particulars TO int_surveyor;

GRANT SELECT ON TABLE breakdown_template_node_particulars TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_template_node_particulars TO int_training;

GRANT SELECT ON TABLE breakdown_template_node_particulars TO int_viewer;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO ext_user;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_auditor;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_compliance;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_coordinator;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_finance;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_hr;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_manager;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_surveyor;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_training;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_viewer;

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

GRANT SELECT ON TABLE breakdown_templates TO ext_user;

GRANT SELECT ON TABLE breakdown_templates TO int_auditor;

GRANT SELECT ON TABLE breakdown_templates TO int_compliance;

GRANT SELECT ON TABLE breakdown_templates TO int_coordinator;

GRANT SELECT ON TABLE breakdown_templates TO int_finance;

GRANT SELECT ON TABLE breakdown_templates TO int_hr;

GRANT SELECT ON TABLE breakdown_templates TO int_manager;

GRANT SELECT ON TABLE breakdown_templates TO int_surveyor;

GRANT SELECT ON TABLE breakdown_templates TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_templates TO int_training;

GRANT SELECT ON TABLE breakdown_templates TO int_viewer;

GRANT SELECT ON TABLE ship_breakdown_conditions TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_conditions TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_conditions TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_conditions TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_conditions TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_conditions TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_conditions TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_conditions TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_conditions TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_conditions TO int_training;

GRANT SELECT ON TABLE ship_breakdown_conditions TO int_viewer;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_training;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_viewer;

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

GRANT SELECT ON TABLE ship_breakdown_public_events TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_public_events TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_public_events TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_public_events TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_public_events TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_public_events TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_public_events TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_public_events TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_public_events TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_public_events TO int_training;

GRANT SELECT ON TABLE ship_breakdown_public_events TO int_viewer;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_training;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_viewer;

GRANT SELECT ON TABLE ship_breakdowns TO ext_user;

GRANT SELECT ON TABLE ship_breakdowns TO int_auditor;

GRANT SELECT ON TABLE ship_breakdowns TO int_compliance;

GRANT SELECT ON TABLE ship_breakdowns TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdowns TO int_finance;

GRANT SELECT ON TABLE ship_breakdowns TO int_hr;

GRANT SELECT ON TABLE ship_breakdowns TO int_manager;

GRANT SELECT ON TABLE ship_breakdowns TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdowns TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdowns TO int_training;

GRANT SELECT ON TABLE ship_breakdowns TO int_viewer;

GRANT SELECT ON TABLE ship_finding_comments TO ext_user;

GRANT SELECT ON TABLE ship_finding_comments TO int_auditor;

GRANT SELECT ON TABLE ship_finding_comments TO int_compliance;

GRANT SELECT ON TABLE ship_finding_comments TO int_coordinator;

GRANT SELECT ON TABLE ship_finding_comments TO int_finance;

GRANT SELECT ON TABLE ship_finding_comments TO int_hr;

GRANT SELECT ON TABLE ship_finding_comments TO int_manager;

GRANT SELECT ON TABLE ship_finding_comments TO int_surveyor;

GRANT SELECT ON TABLE ship_finding_comments TO int_sysadmin;

GRANT SELECT ON TABLE ship_finding_comments TO int_training;

GRANT SELECT ON TABLE ship_finding_comments TO int_viewer;

GRANT SELECT ON TABLE space_types TO ext_user;

GRANT SELECT ON TABLE space_types TO int_auditor;

GRANT SELECT ON TABLE space_types TO int_compliance;

GRANT SELECT ON TABLE space_types TO int_coordinator;

GRANT SELECT ON TABLE space_types TO int_finance;

GRANT SELECT ON TABLE space_types TO int_hr;

GRANT SELECT ON TABLE space_types TO int_manager;

GRANT SELECT ON TABLE space_types TO int_surveyor;

GRANT SELECT ON TABLE space_types TO int_sysadmin;

GRANT SELECT ON TABLE space_types TO int_training;

GRANT SELECT ON TABLE space_types TO int_viewer;

GRANT SELECT ON TABLE api.ships TO
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
