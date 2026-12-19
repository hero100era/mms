-- ADR-0038: Ship Breakdown Management API Views & RPCs (Phases 2, 4 & 5)

-- =============================================================================
-- 1. Reference & Catalog Views (security_invoker = true)
-- =============================================================================

create view api.breakdown_node_kinds
with (security_invoker = true)
as
select code, label, description, sort_order, is_active
from core.breakdown_node_kind
order by sort_order, code;

create view api.space_types
with (security_invoker = true)
as
select code, label, is_ballast, esp_relevant, sort_order, is_active
from core.space_type
order by sort_order, code;

create view api.equipment_types
with (security_invoker = true)
as
select code, label, category, cms_eligible, sort_order, is_active
from core.equipment_type
order by sort_order, code;

create view api.breakdown_change_reasons
with (security_invoker = true)
as
select code, label, description, requires_reference, sort_order, is_active
from core.breakdown_change_reason
order by sort_order, code;

create view api.breakdown_templates
with (security_invoker = true)
as
select
  bt.id,
  bt.code,
  bt.name,
  bt.description,
  bt.version,
  bt.status,
  bt.is_active,
  bt.parent_template_id,
  bt.published_at,
  private.staff_display_name(bt.published_by) as published_by_name,
  bt.created_at,
  bt.updated_at,
  bt.row_version,
  coalesce((
    select array_agg(st.vessel_type_mms order by st.vessel_type_mms)
    from core.breakdown_template_ship_type st
    where st.template_id = bt.id
  ), '{}'::varchar[]) as vessel_type_codes,
  (
    select count(*)::integer
    from core.breakdown_template_node n
    where n.template_id = bt.id and n.is_active is true
  ) as node_count,
  (
    select count(*)::integer
    from fleet.ship_breakdown sb
    where sb.template_id = bt.id
  ) as in_use_ship_count,
  (
    bt.status = 'draft'
    and not exists (select 1 from fleet.ship_breakdown sb where sb.template_id = bt.id)
    and not exists (select 1 from core.breakdown_template child where child.parent_template_id = bt.id)
  ) as can_delete
from core.breakdown_template bt;

create view api.breakdown_template_nodes
with (security_invoker = true)
as
select
  n.id,
  n.template_id,
  n.parent_node_id,
  n.code,
  n.name,
  n.description,
  n.category,
  n.node_kind,
  nk.label as node_kind_label,
  n.space_type,
  st.label as space_type_label,
  n.equipment_type,
  et.label as equipment_type_label,
  n.instance_code_pattern,
  n.class_notation_id,
  cn.notation_code as class_notation_code,
  n.level,
  n.sort_order,
  n.is_instantiable,
  n.default_quantity,
  n.is_mandatory,
  n.is_leaf,
  n.is_active,
  n.created_at,
  n.updated_at,
  (
    select count(*)::integer
    from core.breakdown_template_node_particular p
    where p.template_node_id = n.id
  ) as particular_count,
  (
    select count(*)::integer
    from core.breakdown_template_node_survey_item si
    where si.template_node_id = n.id
  ) as survey_item_count
from core.breakdown_template_node n
join core.breakdown_node_kind nk on nk.code = n.node_kind
left join core.space_type st on st.code = n.space_type
left join core.equipment_type et on et.code = n.equipment_type
left join core.class_notation cn on cn.id = n.class_notation_id;

create view api.breakdown_template_node_particulars
with (security_invoker = true)
as
select
  p.id,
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
from core.breakdown_template_node_particular p
join core.breakdown_template_node n on n.id = p.template_node_id;

create view api.breakdown_template_node_survey_items
with (security_invoker = true)
as
select
  si.id,
  si.template_node_id,
  n.template_id,
  si.survey_catalog_id,
  sac.code as survey_catalog_code,
  sac.name as survey_catalog_name,
  si.scheme,
  si.interval_months,
  si.created_at,
  si.updated_at
from core.breakdown_template_node_survey_item si
join core.breakdown_template_node n on n.id = si.template_node_id
join core.survey_audit_catalog sac on sac.id = si.survey_catalog_id;

-- =============================================================================
-- 2. Ship Breakdown Operational Views (security_invoker = true)
-- =============================================================================

create view api.ship_breakdown_public_events
with (security_invoker = true)
as
select
  e.id,
  e.ship_id,
  e.ship_breakdown_id,
  e.ship_breakdown_node_id,
  sbn.code as node_code,
  sbn.name as node_name,
  e.event_type,
  e.reason_code,
  r.label as reason_label,
  e.public_summary,
  case when (private.caller_role() like 'int_%') then e.internal_note else null end as internal_note,
  e.reference_no,
  e.job_id,
  e.old_values,
  e.new_values,
  private.staff_display_name(e.recorded_by) as recorded_by_name,
  e.recorded_at
from fleet.ship_breakdown_event e
left join fleet.ship_breakdown_node sbn on sbn.id = e.ship_breakdown_node_id
left join core.breakdown_change_reason r on r.code = e.reason_code;

create view api.ship_breakdown_survey_items
with (security_invoker = true)
as
select
  si.id,
  si.ship_id,
  si.ship_breakdown_node_id,
  sbn.code as node_code,
  sbn.name as node_name,
  sbn.status as node_status,
  si.survey_catalog_id,
  sac.code as survey_catalog_code,
  sac.name as survey_catalog_name,
  si.scheme,
  si.interval_months,
  si.last_credited_date,
  si.last_credited_job_id,
  si.last_credit_method,
  si.next_due_date,
  si.postponed_to,
  coalesce(si.postponed_to, si.next_due_date) as effective_due_date,
  si.ce_eligible,
  coalesce(et.cms_eligible, false) as equipment_cms_eligible,
  si.postponement_count,
  si.status,
  si.created_at,
  si.updated_at,
  si.row_version
from fleet.ship_breakdown_survey_item si
join fleet.ship_breakdown_node sbn on sbn.id = si.ship_breakdown_node_id
join core.survey_audit_catalog sac on sac.id = si.survey_catalog_id
left join core.equipment_type et on et.code = sbn.equipment_type;

create view api.ship_breakdown_conditions
with (security_invoker = true)
as
select
  c.id,
  c.ship_id,
  c.ship_breakdown_node_id,
  sbn.code as node_code,
  sbn.name as node_name,
  sbn.space_type,
  c.assessed_date,
  c.coating_condition,
  c.coating_type,
  c.corrosion_level,
  c.wastage_pct,
  c.job_id,
  private.staff_display_name(c.assessed_by) as assessed_by_name,
  c.remarks,
  c.created_at,
  c.updated_at,
  c.row_version
from fleet.ship_breakdown_condition c
join fleet.ship_breakdown_node sbn on sbn.id = c.ship_breakdown_node_id;

-- =============================================================================
-- 3. Lazy Tree, Node Detail, Search & Due-Items Read RPCs (security invoker)
-- =============================================================================

create function api.ship_breakdown_tree(
  p_ship_id uuid,
  p_parent_node_id uuid default null,
  p_include_removed boolean default false
)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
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

create function api.ship_breakdown_node_detail(p_node_id uuid)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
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

create function api.ship_breakdown_search(
  p_ship_id uuid,
  p_query text default null,
  p_node_kind text default null,
  p_space_type text default null,
  p_include_removed boolean default false,
  p_equipment_type text default null
)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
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

create function api.ship_breakdown_items_due(
  p_ship_id uuid,
  p_horizon_days integer default 180
)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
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

create function api.ship_breakdown_template_diff(
  p_ship_id uuid,
  p_new_template_id integer
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
begin
  if not exists (select 1 from fleet.ship where id = p_ship_id) then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  return private.breakdown_template_diff(p_ship_id, p_new_template_id);
end;
$$;

-- =============================================================================
-- 4. Template Catalog Admin RPCs (core.breakdown_template.manage)
-- =============================================================================

create function api.breakdown_template_create(
  p_code text,
  p_name text,
  p_version text default '1.0',
  p_description text default null,
  p_vessel_type_codes text[] default null,
  p_clone_from_template_id integer default null,
  p_reason text default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.breakdown_template_update(
  p_template_id integer,
  p_name text,
  p_description text default null,
  p_vessel_type_codes text[] default null,
  p_expected_row_version integer default null,
  p_reason text default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.breakdown_template_delete(
  p_template_id integer,
  p_reason text default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.breakdown_template_publish(
  p_template_id integer,
  p_expected_row_version integer default null,
  p_reason text default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.breakdown_template_retire(
  p_template_id integer,
  p_expected_row_version integer default null,
  p_reason text default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.breakdown_template_node_upsert(
  p_template_id integer,
  p_code text,
  p_name text,
  p_node_kind text default 'system',
  p_parent_node_id integer default null,
  p_node_id integer default null,
  p_description text default null,
  p_space_type text default null,
  p_instance_code_pattern text default null,
  p_class_notation_id integer default null,
  p_sort_order integer default 0,
  p_is_instantiable boolean default false,
  p_default_quantity integer default 1,
  p_is_mandatory boolean default true,
  p_is_leaf boolean default false,
  p_equipment_type text default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.breakdown_template_node_delete(
  p_template_node_id integer,
  p_reason text default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.breakdown_template_node_particular_upsert(
  p_template_node_id integer,
  p_attr_key text,
  p_attr_title text,
  p_data_type core.data_type_enum default 'text',
  p_default_value text default null,
  p_selection_options jsonb default null,
  p_unit text default null,
  p_is_required boolean default false,
  p_is_internal boolean default false,
  p_sort_order integer default 0,
  p_particular_id integer default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.breakdown_template_node_particular_delete(
  p_particular_id integer
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.breakdown_template_node_survey_item_upsert(
  p_template_node_id integer,
  p_survey_catalog_id integer,
  p_scheme text default 'CMS',
  p_interval_months integer default 60
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.breakdown_template_node_survey_item_delete(
  p_survey_item_id integer
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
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

-- =============================================================================
-- 5. Ship Breakdown Lifecycle RPCs
-- =============================================================================

create function api.ship_breakdown_instantiate(
  p_ship_id uuid,
  p_template_id integer,
  p_quantities jsonb default '{}'::jsonb,
  p_excluded_template_node_ids integer[] default '{}'::integer[],
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_bd_id uuid;
  v_tpl record;
begin
  perform private.assert_authority('fleet.ship.breakdown.instantiate');
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = p_ship_id));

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

create function api.ship_breakdown_clone(
  p_target_ship_id uuid,
  p_source_ship_id uuid,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_bd_id uuid;
  v_src_name text;
begin
  perform private.assert_authority('fleet.ship.breakdown.instantiate');
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = p_target_ship_id));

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

create function api.ship_breakdown_node_add(
  p_ship_id uuid,
  p_code text,
  p_name text,
  p_node_kind text default 'equipment',
  p_parent_node_id uuid default null,
  p_space_type text default null,
  p_description text default null,
  p_installed_date date default current_date,
  p_sort_order integer default 0,
  p_reason_code text default 'retrofit_addition',
  p_public_summary text default null,
  p_internal_note text default null,
  p_reference_no text default null,
  p_job_id uuid default null
,
  p_equipment_type text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = p_ship_id));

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

create function api.ship_breakdown_node_update(
  p_node_id uuid,
  p_name text,
  p_description text default null,
  p_node_kind text default null,
  p_space_type text default null,
  p_installed_date date default null,
  p_sort_order integer default null,
  p_expected_row_version integer default null,
  p_reason_code text default 'data_correction',
  p_public_summary text default null,
  p_internal_note text default null
,
  p_equipment_type text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_node.ship_id));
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

create function api.ship_breakdown_node_move(
  p_node_id uuid,
  p_new_parent_node_id uuid default null,
  p_sort_order integer default null,
  p_expected_row_version integer default null,
  p_reason_code text default 'data_correction',
  p_public_summary text default null,
  p_internal_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_node record;
  v_changed integer;
begin
  perform private.assert_authority('fleet.ship.breakdown.edit');

  select * into v_node from fleet.ship_breakdown_node where id = p_node_id for update;
  if not found then
    raise exception 'breakdown_node_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_node.ship_id));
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

create function api.ship_breakdown_node_particulars_save(
  p_node_id uuid,
  p_particulars jsonb,
  p_expected_row_version integer default null,
  p_reason_code text default 'data_correction',
  p_public_summary text default null,
  p_internal_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_node.ship_id));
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

create function api.ship_breakdown_node_remove(
  p_node_id uuid,
  p_removed_date date default current_date,
  p_reason_code text default 'decommissioned',
  p_expected_row_version integer default null,
  p_public_summary text default null,
  p_internal_note text default null,
  p_reference_no text default null,
  p_job_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_node record;
  v_changed integer;
begin
  perform private.assert_authority('fleet.ship.breakdown.remove');

  select * into v_node from fleet.ship_breakdown_node where id = p_node_id for update;
  if not found then
    raise exception 'breakdown_node_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_node.ship_id));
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

create function api.ship_breakdown_node_replace(
  p_old_node_id uuid,
  p_new_name text default null,
  p_new_code text default null,
  p_installed_date date default current_date,
  p_expected_row_version integer default null,
  p_reason_code text default 'equipment_replacement',
  p_public_summary text default null,
  p_internal_note text default null,
  p_reference_no text default null,
  p_job_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_old.ship_id));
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

create function api.ship_breakdown_apply_template_upgrade(
  p_ship_id uuid,
  p_new_template_id integer,
  p_add_template_node_ids integer[] default '{}'::integer[],
  p_expected_row_version integer default null,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = p_ship_id));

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

create function api.ship_breakdown_condition_record(
  p_node_id uuid,
  p_assessed_date date default current_date,
  p_coating_condition text default null,
  p_coating_type text default null,
  p_corrosion_level text default null,
  p_wastage_pct numeric default null,
  p_job_id uuid default null,
  p_remarks text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_node record;
  v_cond_id uuid;
begin
  perform private.assert_authority('fleet.ship.breakdown.condition.record');

  select * into v_node from fleet.ship_breakdown_node where id = p_node_id;
  if not found then
    raise exception 'breakdown_node_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_node.ship_id));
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

-- =============================================================================
-- 6. Grants & Revokes
-- =============================================================================

grant select on
  api.breakdown_node_kinds,
  api.space_types,
  api.equipment_types,
  api.breakdown_change_reasons,
  api.breakdown_templates,
  api.breakdown_template_nodes,
  api.breakdown_template_node_particulars,
  api.breakdown_template_node_survey_items,
  api.ship_breakdown_public_events,
  api.ship_breakdown_survey_items,
  api.ship_breakdown_conditions
to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant execute on function
  api.ship_breakdown_tree(uuid, uuid, boolean),
  api.ship_breakdown_node_detail(uuid),
  api.ship_breakdown_search(uuid, text, text, text, boolean, text),
  api.ship_breakdown_items_due(uuid, integer),
  api.ship_breakdown_template_diff(uuid, integer)
to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant execute on function
  api.breakdown_template_create(text, text, text, text, text[], integer, text),
  api.breakdown_template_update(integer, text, text, text[], integer, text),
  api.breakdown_template_delete(integer, text),
  api.breakdown_template_publish(integer, integer, text),
  api.breakdown_template_retire(integer, integer, text),
  api.breakdown_template_node_upsert(integer, text, text, text, integer, integer, text, text, text, integer, integer, boolean, integer, boolean, boolean, text),
  api.breakdown_template_node_delete(integer, text),
  api.breakdown_template_node_particular_upsert(integer, text, text, core.data_type_enum, text, jsonb, text, boolean, boolean, integer, integer),
  api.breakdown_template_node_particular_delete(integer),
  api.breakdown_template_node_survey_item_upsert(integer, integer, text, integer),
  api.breakdown_template_node_survey_item_delete(integer),
  api.ship_breakdown_instantiate(uuid, integer, jsonb, integer[], text),
  api.ship_breakdown_clone(uuid, uuid, text),
  api.ship_breakdown_node_add(uuid, text, text, text, uuid, text, text, date, integer, text, text, text, text, uuid, text),
  api.ship_breakdown_node_update(uuid, text, text, text, text, date, integer, integer, text, text, text, text),
  api.ship_breakdown_node_move(uuid, uuid, integer, integer, text, text, text),
  api.ship_breakdown_node_particulars_save(uuid, jsonb, integer, text, text, text),
  api.ship_breakdown_node_remove(uuid, date, text, integer, text, text, text, uuid),
  api.ship_breakdown_node_replace(uuid, text, text, date, integer, text, text, text, text, uuid),
  api.ship_breakdown_apply_template_upgrade(uuid, integer, integer[], integer, text),
  api.ship_breakdown_condition_record(uuid, date, text, text, text, numeric, uuid, text)
to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

revoke execute on function
  api.ship_breakdown_tree(uuid, uuid, boolean),
  api.ship_breakdown_node_detail(uuid),
  api.ship_breakdown_search(uuid, text, text, text, boolean, text),
  api.ship_breakdown_items_due(uuid, integer),
  api.ship_breakdown_template_diff(uuid, integer),
  api.breakdown_template_create(text, text, text, text, text[], integer, text),
  api.breakdown_template_update(integer, text, text, text[], integer, text),
  api.breakdown_template_delete(integer, text),
  api.breakdown_template_publish(integer, integer, text),
  api.breakdown_template_retire(integer, integer, text),
  api.breakdown_template_node_upsert(integer, text, text, text, integer, integer, text, text, text, integer, integer, boolean, integer, boolean, boolean, text),
  api.breakdown_template_node_delete(integer, text),
  api.breakdown_template_node_particular_upsert(integer, text, text, core.data_type_enum, text, jsonb, text, boolean, boolean, integer, integer),
  api.breakdown_template_node_particular_delete(integer),
  api.breakdown_template_node_survey_item_upsert(integer, integer, text, integer),
  api.breakdown_template_node_survey_item_delete(integer),
  api.ship_breakdown_instantiate(uuid, integer, jsonb, integer[], text),
  api.ship_breakdown_clone(uuid, uuid, text),
  api.ship_breakdown_node_add(uuid, text, text, text, uuid, text, text, date, integer, text, text, text, text, uuid, text),
  api.ship_breakdown_node_update(uuid, text, text, text, text, date, integer, integer, text, text, text, text),
  api.ship_breakdown_node_move(uuid, uuid, integer, integer, text, text, text),
  api.ship_breakdown_node_particulars_save(uuid, jsonb, integer, text, text, text),
  api.ship_breakdown_node_remove(uuid, date, text, integer, text, text, text, uuid),
  api.ship_breakdown_node_replace(uuid, text, text, date, integer, text, text, text, text, uuid),
  api.ship_breakdown_apply_template_upgrade(uuid, integer, integer[], integer, text),
  api.ship_breakdown_condition_record(uuid, date, text, text, text, numeric, uuid, text)
from public;
