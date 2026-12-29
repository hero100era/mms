-- =============================================================================
-- 5. Phase 4: Admin Checklist Template & Workflow Catalog RPCs (Safe Delete)
-- =============================================================================

create function api.checklist_template_detail(
  p_code text,
  p_version_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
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

create function api.checklist_template_upsert(
  p_code text,
  p_survey_catalog_id integer,
  p_name text,
  p_version text default '1.0',
  p_workflow_type_code text default null,
  p_description text default null,
  p_expected_row_version integer default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_code text := upper(btrim(p_code));
  v_existing core.checklist_template;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

  select * into v_existing from core.checklist_template where code = v_code;
  if found and v_existing.survey_catalog_id is distinct from p_survey_catalog_id and exists (
    select 1 from core.checklist_template_version
     where checklist_template_code = v_code
       and status = 'published'
  ) then
    raise exception 'template_catalog_locked: cannot change survey_catalog_id while published versions exist'
      using errcode = '22023';
  end if;

  perform private.set_change_context('Upsert checklist template ' || v_code, null);

  if p_expected_row_version is not null and exists (
    select 1 from core.checklist_template ct
     where ct.code = v_code
       and ct.row_version <> p_expected_row_version
  ) then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;

  insert into core.checklist_template (
    code, survey_catalog_id, workflow_type_code, name, version, status, description
  ) values (
    v_code, p_survey_catalog_id, p_workflow_type_code, btrim(p_name), btrim(p_version), 'draft', p_description
  )
  on conflict (code) do update
     set survey_catalog_id = excluded.survey_catalog_id,
         workflow_type_code = excluded.workflow_type_code,
         name = excluded.name,
         version = excluded.version,
         description = excluded.description,
         updated_at = now(),
         row_version = core.checklist_template.row_version + 1;

  -- Ensure at least one version exists for newly created templates
  if not exists (select 1 from core.checklist_template_version where checklist_template_code = v_code) then
    insert into core.checklist_template_version (
      checklist_template_code, version_number, status, change_summary, created_by, updated_by
    ) values (
      v_code, 1, 'draft', 'Initial draft', private.uid(), private.uid()
    );
  end if;

  return v_code;
end;
$$;

create function api.checklist_template_set_status(
  p_code text,
  p_status text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_status not in ('draft', 'published', 'retired') then
    raise exception 'invalid_template_status' using errcode = '22023';
  end if;
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  if p_status = 'published' and not exists (
    select 1 from core.checklist_template_version
     where checklist_template_code = p_code
       and status = 'published'
  ) then
    raise exception 'published_template_version_required: publish a checklist template version instead of setting template status directly'
      using errcode = '22023';
  end if;
  perform private.set_change_context('Set checklist template status ' || p_code || ' -> ' || p_status, null);

  update core.checklist_template
     set status = p_status,
         is_active = (p_status <> 'retired'),
         updated_at = now(),
         row_version = row_version + 1
   where code = p_code;
  if not found then
    raise exception 'checklist_template_not_found' using errcode = 'P0002';
  end if;
  return p_code;
end;
$$;

create function api.checklist_template_delete(p_code text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tpl core.checklist_template;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

  select * into v_tpl from core.checklist_template where code = p_code for update;
  if not found then
    raise exception 'checklist_template_not_found' using errcode = 'P0002';
  end if;
  if v_tpl.status = 'published' or exists (
    select 1 from core.checklist_template_version
     where checklist_template_code = p_code and status = 'published'
  ) then
    raise exception 'cannot_delete_published_template' using errcode = '22023';
  end if;
  if exists (
    select 1
      from survey.job_checklist jc
      join core.checklist_template_version v on v.id = jc.template_version_id
     where v.checklist_template_code = p_code
  ) or exists (
    select 1
      from survey.checklist_entry ce
      join core.checklist_item ci on ci.id = ce.item_id
      join core.checklist_section cs on cs.id = ci.section_id
      join core.checklist_template_version v on v.id = cs.template_version_id
     where v.checklist_template_code = p_code
  ) then
    raise exception 'checklist_template_in_use' using errcode = '23503';
  end if;

  perform private.set_change_context('Delete unreferenced checklist template ' || p_code, null);
  delete from core.checklist_template where code = p_code;
  return p_code;
end;
$$;

-- ADR-0040: Immutable template version lifecycle RPCs (self-publish permitted per OD-1)
create function api.checklist_template_version_clone(
  p_source_version_id uuid,
  p_change_summary text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.checklist_template_version_publish(
  p_version_id uuid,
  p_effective_from date default current_date,
  p_change_summary text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ver core.checklist_template_version;
  v_item_count integer;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

  select * into v_ver from core.checklist_template_version where id = p_version_id for update;
  if not found then
    raise exception 'template_version_not_found' using errcode = 'P0002';
  end if;
  if v_ver.status <> 'draft' then
    raise exception 'only_draft_version_can_be_published' using errcode = '22023';
  end if;

  -- Four-eyes document control (OD-1): draft author or last editor cannot publish own checklist version
  if private.uid() = v_ver.created_by or private.uid() = v_ver.updated_by then
    raise exception 'four_eyes_violation: draft author or last editor cannot publish own checklist template version'
      using errcode = '42501';
  end if;

  -- ADR-0041: Reject circular or overly deep (> 5 hops) section include graphs before publishing.
  if exists (
    with recursive graph as (
      select
        v_ver.checklist_template_code::text as cur_tpl,
        cs.code::text as cur_sec,
        csi.include_template_code::text as next_tpl,
        csi.include_section_code::text as next_sec,
        1 as depth,
        array[v_ver.checklist_template_code::text || ':' || cs.code::text] as path,
        (csi.include_template_code::text || ':' || csi.include_section_code::text)
          = (v_ver.checklist_template_code::text || ':' || cs.code::text) as is_cycle
      from core.checklist_section cs
      join core.checklist_section_include csi on csi.section_id = cs.id and csi.is_active is true
      where cs.template_version_id = p_version_id
        and cs.is_active is true

      union all

      select
        g.next_tpl as cur_tpl,
        g.next_sec as cur_sec,
        csi2.include_template_code::text as next_tpl,
        csi2.include_section_code::text as next_sec,
        g.depth + 1 as depth,
        g.path || (g.next_tpl || ':' || g.next_sec) as path,
        (csi2.include_template_code::text || ':' || csi2.include_section_code::text) = any(
          g.path || (g.next_tpl || ':' || g.next_sec)
        ) as is_cycle
      from graph g
      join lateral (
        select tv2.id
        from core.checklist_template_version tv2
        where tv2.checklist_template_code = g.next_tpl
          and (
            tv2.id = p_version_id
            or (tv2.status = 'published' and (tv2.effective_from is null or tv2.effective_from <= current_date))
            or tv2.status = 'draft'
          )
        order by
          case when tv2.id = p_version_id then 0 when tv2.status = 'published' then 1 else 2 end,
          tv2.effective_from desc nulls last,
          tv2.version_number desc
        limit 1
      ) tv_next on true
      join core.checklist_section cs2
        on cs2.template_version_id = tv_next.id
       and cs2.code = g.next_sec
       and cs2.is_active is true
      join core.checklist_section_include csi2
        on csi2.section_id = cs2.id
       and csi2.is_active is true
      where not g.is_cycle
        and g.depth < 6
    )
    select 1 from graph where is_cycle or depth > 5
  ) then
    raise exception 'checklist_include_cycle_detected: circular or overly deep section include graph detected in %', v_ver.checklist_template_code
      using errcode = '22023';
  end if;

  select count(*)::int into v_item_count
    from private.resolve_checklist_version_items(p_version_id);
  if v_item_count = 0 then
    raise exception 'template_version_has_no_active_items' using errcode = '22023';
  end if;

  -- F15: Publish-time integrity validation (unique non-null item codes & valid selection_options arrays)
  if exists (
    select 1
      from core.checklist_item ci
      join core.checklist_section cs on cs.id = ci.section_id
     where cs.template_version_id = p_version_id
       and cs.is_active is true
       and ci.is_active is true
       and nullif(btrim(coalesce(ci.code, '')), '') is not null
     group by upper(btrim(ci.code))
    having count(*) > 1
  ) then
    raise exception 'duplicate_checklist_item_code: active items within a template version must have unique codes'
      using errcode = '22023';
  end if;

  if exists (
    select 1
      from core.checklist_item_particular cip
      join core.checklist_item ci on ci.id = cip.checklist_item_id
      join core.checklist_section cs on cs.id = ci.section_id
     where cs.template_version_id = p_version_id
       and cs.is_active is true
       and ci.is_active is true
       and cip.data_type in ('selection', 'multi_select')
       and (
         cip.selection_options is null
         or jsonb_typeof(cip.selection_options) <> 'array'
         or jsonb_array_length(cip.selection_options) = 0
       )
  ) then
    raise exception 'invalid_particular_selection_options: selection/multi_select particulars require non-empty selection_options array'
      using errcode = '22023';
  end if;

  perform private.set_change_context('Publish checklist template version ' || v_ver.checklist_template_code || ' v' || v_ver.version_number, null);

  -- F13: Only auto-retire currently active published versions when the new version takes effect immediately;
  -- future-dated rule amendments (effective_from > current_date) coexist as staged published versions.
  if coalesce(p_effective_from, current_date) <= current_date then
    update core.checklist_template_version
       set status = 'retired',
           retired_by = private.uid(),
           retired_at = now(),
           row_version = row_version + 1
     where checklist_template_code = v_ver.checklist_template_code
       and status = 'published'
       and (effective_from is null or effective_from <= current_date);
  end if;

  update core.checklist_template_version
     set status = 'published',
         effective_from = coalesce(p_effective_from, current_date),
         change_summary = coalesce(nullif(btrim(p_change_summary), ''), change_summary),
         published_by = private.uid(),
         published_at = now(),
         row_version = row_version + 1
   where id = p_version_id;

  update core.checklist_template
     set status = 'published',
         version = v_ver.version_number::text || '.0',
         is_active = true,
         updated_at = now(),
         row_version = row_version + 1
   where code = v_ver.checklist_template_code;

  return p_version_id;
end;
$$;

create function api.checklist_template_version_retire(p_version_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ver core.checklist_template_version;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

  select * into v_ver from core.checklist_template_version where id = p_version_id for update;
  if not found then
    raise exception 'template_version_not_found' using errcode = 'P0002';
  end if;
  if v_ver.status <> 'published' then
    raise exception 'only_published_version_can_be_retired' using errcode = '22023';
  end if;

  perform private.set_change_context('Retire checklist template version ' || v_ver.checklist_template_code || ' v' || v_ver.version_number, null);

  update core.checklist_template_version
     set status = 'retired',
         retired_by = private.uid(),
         retired_at = now(),
         row_version = row_version + 1
   where id = p_version_id;

  return p_version_id;
end;
$$;

create function api.checklist_template_version_preview_ship(
  p_version_id uuid,
  p_ship_id uuid,
  p_target_flag_code text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_items jsonb;
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'itemId', ci.id,
    'sectionCode', cs.code,
    'sectionTitle', cs.title,
    'itemCode', ci.code,
    'itemContent', ci.content,
    'isApplicable', app.is_applicable,
    'reason', app.reason
  ) order by cs.sort_order, cs.section_number, ci.sort_order, ci.item_number, ci.id), '[]'::jsonb)
    into v_items
    from core.checklist_item ci
    join core.checklist_section cs on cs.id = ci.section_id
    cross join lateral private.evaluate_item_applicability(ci.id, p_ship_id, p_target_flag_code) app
   where cs.template_version_id = p_version_id
     and cs.is_active is true
     and ci.is_active is true;

  return v_items;
end;
$$;

create function api.checklist_section_upsert(
  p_checklist_template_code text,
  p_code text,
  p_section_number text,
  p_title text,
  p_description text default null,
  p_section_id integer default null,
  p_template_version_id uuid default null,
  p_sort_order integer default 0,
  p_expected_row_version integer default null,
  p_default_completion_stage text default 'after_approval'
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ver_id uuid;
  v_id integer;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

  if p_section_id is null then
    if p_template_version_id is not null then
      v_ver_id := p_template_version_id;
    else
      select id into v_ver_id
        from core.checklist_template_version
       where checklist_template_code = upper(btrim(p_checklist_template_code))
         and status = 'draft'
       limit 1;
      if v_ver_id is null
         and not exists (
           select 1 from core.checklist_template_version
            where checklist_template_code = upper(btrim(p_checklist_template_code))
         )
         and exists (
           select 1 from core.checklist_template
            where code = upper(btrim(p_checklist_template_code))
              and status = 'draft'
         ) then
        insert into core.checklist_template_version (
          checklist_template_code, version_number, status, change_summary, created_by, updated_by
        ) values (
          upper(btrim(p_checklist_template_code)), 1, 'draft', 'Initial draft', private.uid(), private.uid()
        ) returning id into v_ver_id;
      end if;
    end if;
    if v_ver_id is null then
      raise exception 'draft_template_version_required: clone published version to draft before editing'
        using errcode = '22023';
    end if;
    perform private.set_change_context('Create checklist section', null);
    insert into core.checklist_section (
      template_version_id, code, section_number, title, description, default_completion_stage, sort_order
    ) values (
      v_ver_id, btrim(p_code), btrim(p_section_number), btrim(p_title), p_description,
      coalesce(nullif(btrim(p_default_completion_stage), ''), 'after_approval'),
      coalesce(p_sort_order, 0)
    ) returning id into v_id;
  else
    perform private.set_change_context('Update checklist section', null);
    if p_expected_row_version is not null and exists (
      select 1 from core.checklist_section cs
       where cs.id = p_section_id
         and cs.row_version <> p_expected_row_version
    ) then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;
    update core.checklist_section
       set code = btrim(p_code),
           section_number = btrim(p_section_number),
           title = btrim(p_title),
           description = p_description,
           default_completion_stage = coalesce(nullif(btrim(p_default_completion_stage), ''), default_completion_stage),
           sort_order = coalesce(p_sort_order, sort_order),
           row_version = row_version + 1
     where id = p_section_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

create function api.checklist_section_delete(p_section_id integer)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  if exists (
    select 1 from survey.checklist_entry ce
    join core.checklist_item ci on ci.id = ce.item_id
    where ci.section_id = p_section_id
  ) then
    raise exception 'checklist_section_in_use' using errcode = '23503';
  end if;
  perform private.set_change_context('Delete unreferenced checklist section', null);
  delete from core.checklist_section where id = p_section_id;
  return p_section_id;
end;
$$;

create function api.checklist_item_upsert(
  p_section_id integer,
  p_item_number integer,
  p_content text,
  p_code text default null,
  p_description text default null,
  p_required_notation_id integer default null,
  p_reg_reference text default null,
  p_is_mandatory boolean default true,
  p_sort_order integer default 0,
  p_item_id integer default null,
  p_completion_stage text default null,
  p_target_space_type text default null,
  p_target_equipment_type text default null,
  p_expected_row_version integer default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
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
      required_notation_id, reg_reference, is_mandatory, completion_stage, sort_order
    ) values (
      p_section_id, nullif(btrim(p_code), ''), p_item_number, left(p_content, 1000), p_description,
      nullif(btrim(p_target_space_type), ''), nullif(btrim(p_target_equipment_type), ''),
      p_required_notation_id, p_reg_reference, coalesce(p_is_mandatory, true),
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
           required_notation_id = p_required_notation_id,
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

create function api.checklist_item_delete(p_item_id integer)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  if exists (select 1 from survey.checklist_entry where item_id = p_item_id) then
    raise exception 'checklist_item_in_use' using errcode = '23503';
  end if;
  perform private.set_change_context('Delete unreferenced checklist item', null);
  delete from core.checklist_item where id = p_item_id;
  return p_item_id;
end;
$$;

create function api.checklist_item_particular_upsert(
  p_checklist_item_id integer,
  p_attr_key text,
  p_attr_title text,
  p_data_type core.data_type_enum default 'text',
  p_unit text default null,
  p_default_value text default null,
  p_selection_options jsonb default null,
  p_min_value numeric default null,
  p_max_value numeric default null,
  p_is_required boolean default true,
  p_sort_order integer default 0,
  p_particular_id integer default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id integer;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.set_change_context('Upsert checklist item particular', null);

  if p_particular_id is null then
    insert into core.checklist_item_particular (
      checklist_item_id, attr_key, attr_title, data_type, unit,
      default_value, selection_options, min_value, max_value, is_required, sort_order
    ) values (
      p_checklist_item_id, btrim(p_attr_key), btrim(p_attr_title), coalesce(p_data_type, 'text'),
      nullif(btrim(p_unit), ''), nullif(btrim(p_default_value), ''), p_selection_options,
      p_min_value, p_max_value, coalesce(p_is_required, true), coalesce(p_sort_order, 0)
    ) returning id into v_id;
  else
    update core.checklist_item_particular
       set attr_key = btrim(p_attr_key),
           attr_title = btrim(p_attr_title),
           data_type = coalesce(p_data_type, data_type),
           unit = nullif(btrim(p_unit), ''),
           default_value = nullif(btrim(p_default_value), ''),
           selection_options = p_selection_options,
           min_value = p_min_value,
           max_value = p_max_value,
           is_required = coalesce(p_is_required, is_required),
           sort_order = coalesce(p_sort_order, sort_order),
           updated_at = now()
     where id = p_particular_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

create function api.checklist_item_particular_delete(p_particular_id integer)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.set_change_context('Delete checklist item particular', null);
  delete from core.checklist_item_particular where id = p_particular_id;
  return p_particular_id;
end;
$$;

create function api.checklist_item_condition_upsert(
  p_checklist_item_id integer,
  p_condition_type text,
  p_condition_value text,
  p_condition_operator text default 'eq',
  p_condition_group integer default 1,
  p_condition_id integer default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id integer;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.validate_condition_definition(p_condition_type, p_condition_operator, p_condition_value);
  perform private.set_change_context('Upsert checklist item applicability condition', null);

  if p_condition_id is null then
    insert into core.checklist_item_condition (
      checklist_item_id, condition_type, condition_operator, condition_value, condition_group
    ) values (
      p_checklist_item_id, btrim(p_condition_type), coalesce(nullif(btrim(p_condition_operator), ''), 'eq'),
      btrim(p_condition_value), coalesce(p_condition_group, 1)
    ) returning id into v_id;
  else
    update core.checklist_item_condition
       set condition_type = btrim(p_condition_type),
           condition_operator = coalesce(nullif(btrim(p_condition_operator), ''), condition_operator),
           condition_value = btrim(p_condition_value),
           condition_group = coalesce(p_condition_group, condition_group)
     where id = p_condition_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

create function api.checklist_item_condition_delete(p_condition_id integer)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.set_change_context('Delete checklist item applicability condition', null);
  delete from core.checklist_item_condition where id = p_condition_id;
  return p_condition_id;
end;
$$;

create function api.checklist_section_condition_upsert(
  p_section_id integer,
  p_condition_type text,
  p_condition_value text,
  p_condition_operator text default 'eq',
  p_condition_group integer default 1,
  p_condition_id integer default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id integer;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.validate_condition_definition(p_condition_type, p_condition_operator, p_condition_value);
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

create function api.checklist_section_condition_delete(p_condition_id integer)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.set_change_context('Delete checklist section applicability condition', null);
  delete from core.checklist_section_condition where id = p_condition_id;
  return p_condition_id;
end;
$$;

create function api.report_workflow_type_upsert(
  p_code text,
  p_name text,
  p_job_type text,
  p_countersign_policy text,
  p_review_policy text,
  p_release_action_code text,
  p_countersign_action_code text default null,
  p_submit_deadline_days integer default null,
  p_requires_attendance boolean default true,
  p_is_active boolean default true
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.set_change_context('Upsert report workflow type ' || p_code, null);

  insert into core.report_workflow_type (
    code, name, job_type, countersign_policy, review_policy,
    release_action_code, countersign_action_code, submit_deadline_days,
    requires_attendance, is_active
  ) values (
    lower(btrim(p_code)), btrim(p_name), p_job_type, p_countersign_policy, p_review_policy,
    p_release_action_code, p_countersign_action_code, p_submit_deadline_days,
    coalesce(p_requires_attendance, true), coalesce(p_is_active, true)
  )
  on conflict (code) do update
     set name = excluded.name,
         job_type = excluded.job_type,
         countersign_policy = excluded.countersign_policy,
         review_policy = excluded.review_policy,
         release_action_code = excluded.release_action_code,
         countersign_action_code = excluded.countersign_action_code,
         submit_deadline_days = excluded.submit_deadline_days,
         requires_attendance = excluded.requires_attendance,
         is_active = excluded.is_active,
         updated_at = now();

  return lower(btrim(p_code));
end;
$$;

create function api.report_workflow_type_delete(p_code text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  if exists (select 1 from survey.job where report_workflow_type_code = p_code)
     or exists (select 1 from survey.job_report where workflow_type_code = p_code)
     or exists (select 1 from core.checklist_template where workflow_type_code = p_code) then
    raise exception 'report_workflow_type_in_use' using errcode = '23503';
  end if;
  perform private.set_change_context('Delete unreferenced report workflow type ' || p_code, null);
  delete from core.report_workflow_type where code = p_code;
  return p_code;
end;
$$;

-- =============================================================================
-- 6. Grants
-- =============================================================================

revoke all on function api.client_job_reports(uuid) from public;
grant execute on function api.client_job_reports(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

revoke all on function api.job_report_open(uuid, text, text) from public;
grant execute on function api.job_report_open(uuid, text, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager, int_sysadmin;

revoke all on function api.job_report_check(uuid) from public;
grant execute on function api.job_report_check(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

revoke all on function api.job_report_detail(uuid) from public;
grant execute on function api.job_report_detail(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

revoke all on function api.job_report_worklist(text) from public;
grant execute on function api.job_report_worklist(text) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

revoke all on function api.job_survey_line_initialize(uuid, text, uuid, text) from public;
grant execute on function api.job_survey_line_initialize(uuid, text, uuid, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_survey_line_upsert(uuid, uuid, uuid, integer, text, text, date, boolean, boolean, date, text, date, text, boolean, integer) from public;
grant execute on function api.job_report_survey_line_upsert(uuid, uuid, uuid, integer, text, text, date, boolean, boolean, date, text, date, text, boolean, integer) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_report_survey_extension_grant(uuid, date, text, uuid, text, boolean, integer, boolean, uuid, uuid, integer) from public;
grant execute on function api.job_report_survey_extension_grant(uuid, date, text, uuid, text, boolean, integer, boolean, uuid, uuid, integer) to
  int_manager, int_compliance;

revoke all on function api.job_report_survey_line_reset(uuid) from public;
grant execute on function api.job_report_survey_line_reset(uuid) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_report_survey_line_remove(uuid) from public;
grant execute on function api.job_report_survey_line_remove(uuid) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_checklist_entry_upsert(uuid, uuid, bigint, integer, uuid, text, jsonb, text, text, uuid, integer, boolean) from public;
grant execute on function api.job_checklist_entry_upsert(uuid, uuid, bigint, integer, uuid, text, jsonb, text, text, uuid, integer, boolean) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.checklist_entry_set_applicability(bigint, boolean, text, integer) from public;
grant execute on function api.checklist_entry_set_applicability(bigint, boolean, text, integer) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_checklist_section_batch_result(uuid, uuid, text, integer, uuid, text, boolean, text, integer) from public;
grant execute on function api.job_checklist_section_batch_result(uuid, uuid, text, integer, uuid, text, boolean, text, integer) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_checklist_particular_update(bigint, text, integer) from public;
grant execute on function api.job_checklist_particular_update(bigint, text, integer) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_finding_line_upsert(uuid, uuid, uuid, text, boolean, date, text, date, text, text, text, text, uuid, timestamptz, uuid, text, integer) from public;
grant execute on function api.job_report_finding_line_upsert(uuid, uuid, uuid, text, boolean, date, text, date, text, text, text, text, uuid, timestamptz, uuid, text, integer) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_finding_line_remove(uuid) from public;
grant execute on function api.job_report_finding_line_remove(uuid) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_certificate_line_upsert(uuid, uuid, uuid, text, text, text, text, text, text, date, date, timestamptz, text, smallint, uuid, integer, text, jsonb, text, date, text, text) from public;
grant execute on function api.job_report_certificate_line_upsert(uuid, uuid, uuid, text, text, text, text, text, text, date, date, timestamptz, text, smallint, uuid, integer, text, jsonb, text, date, text, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_certificate_line_remove(uuid) from public;
grant execute on function api.job_report_certificate_line_remove(uuid) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_onboard_approve(uuid, int, text, text, text, text, text, text) from public;
grant execute on function api.job_report_onboard_approve(uuid, int, text, text, text, text, text, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_survey_statement_acknowledge(uuid, text, text, uuid, text) from public;
grant execute on function api.job_survey_statement_acknowledge(uuid, text, text, uuid, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_survey_statement_reissue(uuid, text, text, text, text, text, text) from public;
grant execute on function api.job_survey_statement_reissue(uuid, text, text, text, text, text, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_certificate_line_withdraw_and_replace(uuid, text, text, text, text, text, text, text, date, date) from public;
grant execute on function api.job_certificate_line_withdraw_and_replace(uuid, text, text, text, text, text, text, text, date, date) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_approve_and_release(uuid, int, text, text) from public;
grant execute on function api.job_report_approve_and_release(uuid, int, text, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_submit(uuid, int, text) from public;
grant execute on function api.job_report_submit(uuid, int, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_countersign(uuid, int, text, text) from public;
grant execute on function api.job_report_countersign(uuid, int, text, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_review(uuid, int, text, text, text) from public;
grant execute on function api.job_report_review(uuid, int, text, text, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_release(uuid, int, text) from public;
grant execute on function api.job_report_release(uuid, int, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_open_amendment(uuid, text, text) from public;
grant execute on function api.job_report_open_amendment(uuid, text, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.checklist_template_detail(text, uuid) from public;
grant execute on function api.checklist_template_detail(text, uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_template_upsert(text, integer, text, text, text, text, integer) from public;
grant execute on function api.checklist_template_upsert(text, integer, text, text, text, text, integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_template_set_status(text, text) from public;
grant execute on function api.checklist_template_set_status(text, text) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_template_delete(text) from public;
grant execute on function api.checklist_template_delete(text) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_section_upsert(text, text, text, text, text, integer, uuid, integer, integer, text) from public;
grant execute on function api.checklist_section_upsert(text, text, text, text, text, integer, uuid, integer, integer, text) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_section_delete(integer) from public;
grant execute on function api.checklist_section_delete(integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_item_upsert(integer, integer, text, text, text, integer, text, boolean, integer, integer, text, text, text, integer) from public;
grant execute on function api.checklist_item_upsert(integer, integer, text, text, text, integer, text, boolean, integer, integer, text, text, text, integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_item_delete(integer) from public;
grant execute on function api.checklist_item_delete(integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.report_workflow_type_upsert(text, text, text, text, text, text, text, integer, boolean, boolean) from public;
grant execute on function api.report_workflow_type_upsert(text, text, text, text, text, text, text, integer, boolean, boolean) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.report_workflow_type_delete(text) from public;
grant execute on function api.report_workflow_type_delete(text) to
  int_manager, int_compliance, int_sysadmin;

-- ADR-0040: Grants for new checklist execution, evidence, and versioned template RPCs
revoke all on function api.job_checklist_add_ad_hoc_entry(uuid, uuid, text, text, uuid, boolean, text) from public;
grant execute on function api.job_checklist_add_ad_hoc_entry(uuid, uuid, text, text, uuid, boolean, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_checklist_import_catalog_items(uuid, integer[], text) from public;
grant execute on function api.job_checklist_import_catalog_items(uuid, integer[], text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_checklist_entry_create_finding(bigint, text, text, text, date, text, boolean) from public;
grant execute on function api.job_checklist_entry_create_finding(bigint, text, text, text, date, text, boolean) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_checklist_previous_particulars(uuid) from public;
grant execute on function api.job_checklist_previous_particulars(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

revoke all on function api.job_checklist_evidence_attach(bigint, uuid, text) from public;
grant execute on function api.job_checklist_evidence_attach(bigint, uuid, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_checklist_evidence_remove(uuid) from public;
grant execute on function api.job_checklist_evidence_remove(uuid) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.checklist_template_version_clone(uuid, text) from public;
grant execute on function api.checklist_template_version_clone(uuid, text) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_template_version_publish(uuid, date, text) from public;
grant execute on function api.checklist_template_version_publish(uuid, date, text) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_template_version_retire(uuid) from public;
grant execute on function api.checklist_template_version_retire(uuid) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_template_version_preview_ship(uuid, uuid, text) from public;
grant execute on function api.checklist_template_version_preview_ship(uuid, uuid, text) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_item_particular_upsert(integer, text, text, core.data_type_enum, text, text, jsonb, numeric, numeric, boolean, integer, integer) from public;
grant execute on function api.checklist_item_particular_upsert(integer, text, text, core.data_type_enum, text, text, jsonb, numeric, numeric, boolean, integer, integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_item_particular_delete(integer) from public;
grant execute on function api.checklist_item_particular_delete(integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_item_condition_upsert(integer, text, text, text, integer, integer) from public;
grant execute on function api.checklist_item_condition_upsert(integer, text, text, text, integer, integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_item_condition_delete(integer) from public;
grant execute on function api.checklist_item_condition_delete(integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_section_condition_upsert(integer, text, text, text, integer, integer) from public;
grant execute on function api.checklist_section_condition_upsert(integer, text, text, text, integer, integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_section_condition_delete(integer) from public;
grant execute on function api.checklist_section_condition_delete(integer) to
  int_manager, int_compliance, int_sysadmin;

-- =============================================================================
-- ADR-0042: Continuous Survey Items (CSM / CSH / Periodic) Staging RPCs
-- =============================================================================

create function api.job_report_continuous_survey_upsert(
  p_job_id uuid,
  p_ship_breakdown_survey_item_id uuid,
  p_action text default 'credit',
  p_credit_method text default 'surveyor_open_up',
  p_examination_date date default null,
  p_ce_overhaul_date date default null,
  p_postpone_to date default null,
  p_postponement_reason text default null,
  p_linked_finding_line_id uuid default null,
  p_evidence_document_id uuid default null,
  p_remarks text default null,
  p_expected_row_version integer default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_sbsi fleet.ship_breakdown_survey_item;
  v_eq_cms_eligible boolean := false;
  v_has_esp boolean := false;
  v_has_pms boolean := false;
  v_existing survey.job_continuous_survey_item;
  v_id uuid;
  v_action text := lower(btrim(coalesce(p_action, 'credit')));
  v_method text := nullif(lower(btrim(coalesce(p_credit_method, ''))), '');
  v_exam_date date;
  v_base_due date;
  v_max_postpone date;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  perform private.assert_report_editable(p_job_id);

  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.ship_id is null then
    raise exception 'continuous_survey_requires_ship: job has no associated vessel' using errcode = '22023';
  end if;

  select sbsi.*
    into v_sbsi
    from fleet.ship_breakdown_survey_item sbsi
   where sbsi.id = p_ship_breakdown_survey_item_id
     and sbsi.ship_id = v_job.ship_id
     and sbsi.status = 'active';
  if not found then
    raise exception 'continuous_survey_item_not_found: active survey item does not belong to this vessel'
      using errcode = 'P0002';
  end if;

  select coalesce(et.cms_eligible, false)
    into v_eq_cms_eligible
    from fleet.ship_breakdown_node sbn
    left join core.equipment_type et on et.code = sbn.equipment_type
   where sbn.id = v_sbsi.ship_breakdown_node_id;

  if v_action not in ('credit', 'postpone', 'defer_with_coc', 'not_examined') then
    raise exception 'invalid_continuous_survey_action: %', v_action using errcode = '22023';
  end if;

  -- IACS UR Z7 / Z10: Continuous Hull Survey (CHS) is not permitted for ESP vessels
  select exists (
    select 1
      from fleet.ship_class_notation scn
      join core.class_notation cn on cn.id = scn.notation_id
     where scn.ship_id = v_job.ship_id
       and scn.is_current is true
       and scn.status = 'active'
       and upper(cn.notation_code) = 'ESP'
  ) into v_has_esp;

  if v_sbsi.scheme = 'CHS' and v_has_esp and v_action in ('credit', 'postpone') then
    raise exception 'chs_not_permitted_for_esp: Continuous Hull Survey (CHS) is not permitted on ESP vessels under IACS UR Z7 / Z10'
      using errcode = '22023';
  end if;

  -- Default examination date from latest attendance or current_date
  if p_examination_date is not null then
    v_exam_date := p_examination_date;
  else
    select coalesce(max(a.attended_to)::date, current_date)
      into v_exam_date
      from survey.attendance_record a
     where a.job_id = p_job_id;
  end if;

  if v_action = 'credit' then
    if v_method is null then
      v_method := 'surveyor_open_up';
    end if;
    if v_method not in ('surveyor_open_up', 'surveyor_external_running', 'ce_confirmatory', 'pms_audit') then
      raise exception 'invalid_credit_method: %', v_method using errcode = '22023';
    end if;

    if v_method = 'ce_confirmatory' then
      if not (v_sbsi.ce_eligible or (v_sbsi.scheme = 'CMS' and v_eq_cms_eligible)) then
        raise exception 'ce_confirmatory_not_eligible: this item is not eligible for Chief Engineer confirmatory survey'
          using errcode = '22023';
      end if;
      if p_ce_overhaul_date is null then
        raise exception 'ce_overhaul_date_required: Chief Engineer overhaul date is required for confirmatory survey'
          using errcode = '22023';
      end if;
      if p_ce_overhaul_date > v_exam_date then
        raise exception 'ce_overhaul_date_after_examination: Chief Engineer overhaul date cannot be after the confirmatory examination date'
          using errcode = '22023';
      end if;
      if (v_exam_date - p_ce_overhaul_date) > 90 then
        raise exception 'ce_confirmatory_window_exceeded: confirmatory survey must occur within 90 days of the Chief Engineer overhaul'
          using errcode = '22023';
      end if;
    end if;

    if v_method = 'pms_audit' then
      select exists (
        select 1
          from fleet.ship_class_notation scn
          join core.class_notation cn on cn.id = scn.notation_id
         where scn.ship_id = v_job.ship_id
           and scn.is_current is true
           and scn.status = 'active'
           and upper(cn.notation_code) = 'PMS'
      ) into v_has_pms;
      if not v_has_pms then
        raise exception 'pms_notation_required: PMS audit credit requires an active PMS class notation (IACS UR Z20)'
          using errcode = '22023';
      end if;
    end if;
  else
    v_method := null;
  end if;

  if v_action = 'postpone' then
    if p_postpone_to is null then
      raise exception 'postpone_to_required: postponement target date is required' using errcode = '22023';
    end if;
    if nullif(btrim(coalesce(p_postponement_reason, '')), '') is null then
      raise exception 'postponement_reason_required: a justification is required to postpone a continuous survey item'
        using errcode = '22023';
    end if;
    if v_sbsi.postponement_count >= 1 then
      raise exception 'postponement_limit_exceeded: this item has already been postponed once since its last credit; examine or defer with a Condition of Class'
        using errcode = '22023';
    end if;
    v_base_due := coalesce(v_sbsi.next_due_date, v_exam_date);
    v_max_postpone := (v_base_due + interval '3 months')::date;
    if p_postpone_to <= coalesce(v_sbsi.postponed_to, v_base_due) then
      raise exception 'postpone_to_must_extend_due: postponement date must be later than the current due date'
        using errcode = '22023';
    end if;
    if p_postpone_to > v_max_postpone then
      raise exception 'postponement_exceeds_3_months: continuous survey items may be postponed by at most 3 months (max %)', v_max_postpone
        using errcode = '22023';
    end if;
  end if;

  if p_linked_finding_line_id is not null and not exists (
    select 1 from survey.finding_line fl
     where fl.id = p_linked_finding_line_id
       and fl.job_id = p_job_id
  ) then
    raise exception 'finding_line_not_in_job: linked finding does not belong to this job' using errcode = '22023';
  end if;

  select * into v_existing
    from survey.job_continuous_survey_item
   where job_id = p_job_id
     and ship_breakdown_survey_item_id = p_ship_breakdown_survey_item_id;

  if found then
    if v_existing.posted_report_id is not null then
      raise exception 'continuous_survey_item_already_posted: posted item cannot be modified'
        using errcode = '22023';
    end if;
    if p_expected_row_version is not null and v_existing.row_version <> p_expected_row_version then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;

    update survey.job_continuous_survey_item
       set action = v_action,
           credit_method = v_method,
           examination_date = case when v_action = 'credit' then v_exam_date else null end,
           ce_overhaul_date = case when v_action = 'credit' and v_method = 'ce_confirmatory' then p_ce_overhaul_date else null end,
           postpone_to = case when v_action = 'postpone' then p_postpone_to else null end,
           postponement_reason = case when v_action = 'postpone' then nullif(btrim(p_postponement_reason), '') else null end,
           linked_finding_line_id = p_linked_finding_line_id,
           evidence_document_id = p_evidence_document_id,
           remarks = nullif(btrim(coalesce(p_remarks, '')), ''),
           updated_by = private.uid()
     where id = v_existing.id
    returning id into v_id;
  else
    insert into survey.job_continuous_survey_item (
      job_id,
      ship_breakdown_survey_item_id,
      action,
      credit_method,
      examination_date,
      ce_overhaul_date,
      postpone_to,
      postponement_reason,
      linked_finding_line_id,
      evidence_document_id,
      remarks,
      created_by,
      updated_by
    ) values (
      p_job_id,
      p_ship_breakdown_survey_item_id,
      v_action,
      v_method,
      case when v_action = 'credit' then v_exam_date else null end,
      case when v_action = 'credit' and v_method = 'ce_confirmatory' then p_ce_overhaul_date else null end,
      case when v_action = 'postpone' then p_postpone_to else null end,
      case when v_action = 'postpone' then nullif(btrim(p_postponement_reason), '') else null end,
      p_linked_finding_line_id,
      p_evidence_document_id,
      nullif(btrim(coalesce(p_remarks, '')), ''),
      private.uid(),
      private.uid()
    ) returning id into v_id;
  end if;

  return v_id;
end;
$$;

create function api.job_report_continuous_survey_bulk_stage(
  p_job_id uuid,
  p_horizon_days integer default 90
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_exam_date date;
  v_has_esp boolean := false;
  v_horizon integer := greatest(0, least(coalesce(p_horizon_days, 90), 365));
  v_inserted integer := 0;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  perform private.assert_report_editable(p_job_id);

  select * into v_job from survey.job where id = p_job_id;
  if not found or v_job.ship_id is null then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  select coalesce(max(a.attended_to)::date, current_date)
    into v_exam_date
    from survey.attendance_record a
   where a.job_id = p_job_id;

  select exists (
    select 1
      from fleet.ship_class_notation scn
      join core.class_notation cn on cn.id = scn.notation_id
     where scn.ship_id = v_job.ship_id
       and scn.is_current is true
       and scn.status = 'active'
       and upper(cn.notation_code) = 'ESP'
  ) into v_has_esp;

  insert into survey.job_continuous_survey_item (
    job_id,
    ship_breakdown_survey_item_id,
    action,
    credit_method,
    examination_date,
    created_by,
    updated_by
  )
  select
    p_job_id,
    sbsi.id,
    'credit',
    'surveyor_open_up',
    v_exam_date,
    private.uid(),
    private.uid()
    from fleet.ship_breakdown_survey_item sbsi
   where sbsi.ship_id = v_job.ship_id
     and sbsi.status = 'active'
     and not (v_has_esp and sbsi.scheme = 'CHS')
     and coalesce(sbsi.postponed_to, sbsi.next_due_date) is not null
     and coalesce(sbsi.postponed_to, sbsi.next_due_date) <= (v_exam_date + v_horizon)
     and not exists (
       select 1 from survey.job_continuous_survey_item jcsi
        where jcsi.job_id = p_job_id
          and jcsi.ship_breakdown_survey_item_id = sbsi.id
     );

  get diagnostics v_inserted = row_count;
  return v_inserted;
end;
$$;

create function api.job_report_continuous_survey_remove(p_line_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row survey.job_continuous_survey_item;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_row from survey.job_continuous_survey_item where id = p_line_id;
  if not found then
    raise exception 'continuous_survey_line_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_report_editable(v_row.job_id);
  if v_row.posted_report_id is not null then
    raise exception 'continuous_survey_item_already_posted: posted item cannot be removed'
      using errcode = '22023';
  end if;

  delete from survey.job_continuous_survey_item where id = p_line_id;
end;
$$;

revoke all on function api.job_report_continuous_survey_upsert(uuid, uuid, text, text, date, date, date, text, uuid, uuid, text, integer) from public;
grant execute on function api.job_report_continuous_survey_upsert(uuid, uuid, text, text, date, date, date, text, uuid, uuid, text, integer) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_report_continuous_survey_bulk_stage(uuid, integer) from public;
grant execute on function api.job_report_continuous_survey_bulk_stage(uuid, integer) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_report_continuous_survey_remove(uuid) from public;
grant execute on function api.job_report_continuous_survey_remove(uuid) to
  int_surveyor, int_auditor, int_coordinator, int_manager;
