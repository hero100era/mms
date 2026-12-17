-- API surface for the organisation model (flow C, sysadmin only).

create view api.org_units
with (security_invoker = true)
as
select u.id, u.code, u.name, u.unit_type, u.parent_id, u.region_code,
       u.function_code, u.active, u.valid
  from core.org_unit u;

create view api.org_unit_hierarchy
with (security_invoker = true)
as
with recursive tree as (
  select u.id,
         u.code,
         u.name,
         u.unit_type,
         u.parent_id,
         u.region_code,
         u.function_code,
         u.active,
         u.level,
         u.path::text as path,
         array[u.name]::text[] as path_names,
         array[u.id]::uuid[] as path_ids,
         array[u.code]::text[] as path_codes
    from core.org_unit u
   where u.parent_id is null
  union all
  select u.id,
         u.code,
         u.name,
         u.unit_type,
         u.parent_id,
         u.region_code,
         u.function_code,
         u.active,
         u.level,
         u.path::text as path,
         t.path_names || u.name,
         t.path_ids || u.id,
         t.path_codes || u.code
    from core.org_unit u
    join tree t on u.parent_id = t.id
   where not (u.id = any(t.path_ids))
)
select t.id,
       t.code,
       t.name,
       t.unit_type,
       t.parent_id,
       t.region_code,
       t.function_code,
       t.active,
       t.level,
       t.path,
       array_to_string(t.path_names, ' > ') as full_path,
       t.path_ids,
       t.path_codes,
       (
         select count(*)
           from iam.staff_position p
           join iam.app_user au on au.id = p.user_id
          where p.unit_id = t.id
            and p.valid @> now()
            and au.kind = 'internal'
            and au.status in ('active', 'invited')
       ) as direct_staff_count
  from tree t;

create function api.org_unit_create(
  p_code text,
  p_name text,
  p_unit_type text,
  p_parent_id uuid,
  p_region_code text,
  p_function_code text,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  -- Two callers may create a unit (ADR-0018): a sysadmin anywhere in the tree, or
  -- a delegated regional administrator inside their own scope. The delegated path
  -- needs a position that carries the authority rule AND a parent the caller
  -- already administers, so it can never add a unit above itself.
  if not private.is_sysadmin() then
    perform private.assert_authority('org.unit.create');
    perform private.assert_in_scope(p_parent_id);
  end if;
  perform private.set_change_context(p_reason);

  insert into core.org_unit (code, name, unit_type, parent_id, region_code, function_code)
  values (p_code, p_name, p_unit_type, p_parent_id, p_region_code, p_function_code)
  returning id into v_id;

  perform private.emit_event(
    'org.unit.created', 'success', 'org_unit', v_id, v_id, p_reason,
    jsonb_build_object('code', p_code, 'unit_type', p_unit_type));

  return v_id;
end;
$$;

create function api.org_unit_update(
  p_id uuid,
  p_name text,
  p_parent_id uuid,
  p_region_code text,
  p_function_code text,
  p_reason text,
  p_expected_row_version integer default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_existing core.org_unit;
begin
  if not private.is_sysadmin() then
    perform private.assert_authority('org.unit.create');
    perform private.assert_in_scope(p_id);
    select * into v_existing from core.org_unit where id = p_id;
    if not found then
      raise exception 'org_unit_not_found';
    end if;
    -- Re-parenting, region changes, and function changes alter scope and role
    -- eligibility boundaries: reserved for the sysadmin (ADR-0018).
    if p_parent_id is distinct from v_existing.parent_id then
      raise exception 'parent_change_requires_sysadmin' using errcode = '42501';
    end if;
    if p_region_code is distinct from v_existing.region_code then
      raise exception 'region_change_requires_sysadmin' using errcode = '42501';
    end if;
    if p_function_code is distinct from v_existing.function_code then
      raise exception 'function_change_requires_sysadmin' using errcode = '42501';
    end if;
  end if;
  perform private.set_change_context(p_reason);

  if p_expected_row_version is not null and exists (
    select 1 from core.org_unit u where u.id = p_id and u.row_version <> p_expected_row_version
  ) then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;

  update core.org_unit
     set name = p_name,
         parent_id = p_parent_id,
         region_code = p_region_code,
         function_code = p_function_code,
         row_version = row_version + 1
   where id = p_id;

  if not found then
    raise exception 'org_unit_not_found';
  end if;

  perform private.emit_event(
    'org.unit.changed', 'success', 'org_unit', p_id, p_id, p_reason, '{}'::jsonb);
end;
$$;

create function api.org_unit_close(p_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.is_sysadmin() then
    perform private.assert_authority('org.unit.close');
    perform private.assert_in_scope(p_id);
  end if;
  perform private.set_change_context(p_reason);

  if exists (
    select 1 from core.org_unit c
     where c.parent_id = p_id
       and c.active
  ) then
    raise exception 'org_unit_has_active_children' using errcode = '23514';
  end if;

  if exists (
    select 1 from iam.staff_position sp
     where sp.unit_id = p_id
       and sp.valid @> now()
  ) then
    raise exception 'org_unit_has_active_staff' using errcode = '23514';
  end if;

  update core.org_unit
     set active = false,
         valid = case
           when isempty(valid) or lower(valid) >= now() then 'empty'::tstzrange
           else tstzrange(lower(valid), now(), '[)')
         end
   where id = p_id and active;

  if not found then
    raise exception 'org_unit_not_found_or_already_closed';
  end if;

  perform private.emit_event(
    'org.unit.closed', 'success', 'org_unit', p_id, p_id, p_reason, '{}'::jsonb);
end;
$$;

create function api.org_coverage_set(
  p_unit_id uuid,
  p_covered_unit_id uuid,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_actor uuid := nullif(private.claim('sub'), '')::uuid;
  v_actor_unit_id uuid;
  v_claim_unit_id uuid := nullif(private.claim('org_unit_id'), '')::uuid;
  v_now timestamptz;
begin
  perform private.assert_sysadmin();
  perform private.assert_not_break_glass('org.coverage.set');
  perform private.set_change_context(p_reason);

  if v_actor is null then
    raise exception 'actor_required';
  end if;

  select unit_id into v_actor_unit_id from private.my_position() limit 1;
  if (v_actor_unit_id is not null and (p_unit_id = v_actor_unit_id or p_covered_unit_id = v_actor_unit_id))
     or (v_claim_unit_id is not null and (p_unit_id = v_claim_unit_id or p_covered_unit_id = v_claim_unit_id)) then
    raise exception 'cannot_change_own_coverage' using errcode = '42501';
  end if;

  if not exists (select 1 from core.org_unit where id = p_unit_id and active) then
    raise exception 'org_unit_not_found';
  end if;
  if not exists (select 1 from core.org_unit where id = p_covered_unit_id and active) then
    raise exception 'covered_unit_not_found';
  end if;

  -- R2.5: serialise coverage changes for the participating units in deterministic
  -- UUID order before closing the open period and opening a new one.
  perform 1 from core.org_unit where id in (p_unit_id, p_covered_unit_id) order by id for update;

  v_now := clock_timestamp();
  update core.org_unit_coverage
     set valid = tstzrange(lower(valid), greatest(lower(valid), v_now))
   where unit_id = p_unit_id
     and covered_unit_id = p_covered_unit_id
     and upper_inf(valid);

  insert into core.org_unit_coverage (unit_id, covered_unit_id, valid, set_by, reason)
  values (p_unit_id, p_covered_unit_id, tstzrange(v_now, null), v_actor, p_reason)
  returning id into v_id;

  perform private.emit_event(
    'org.coverage.granted', 'success', 'org_unit_coverage', v_id, p_covered_unit_id,
    p_reason, jsonb_build_object('unit_id', p_unit_id, 'covered_unit_id', p_covered_unit_id));

  return v_id;
end;
$$;

create function api.org_coverage_end(p_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_unit uuid;
  v_covered uuid;
  v_actor_unit_id uuid;
  v_claim_unit_id uuid := nullif(private.claim('org_unit_id'), '')::uuid;
begin
  perform private.assert_sysadmin();
  perform private.assert_not_break_glass('org.coverage.end');
  perform private.set_change_context(p_reason);

  select unit_id, covered_unit_id into v_unit, v_covered
    from core.org_unit_coverage
   where id = p_id and upper_inf(valid)
   for update;

  if v_covered is null then
    raise exception 'coverage_not_found_or_already_ended';
  end if;

  select unit_id into v_actor_unit_id from private.my_position() limit 1;
  if (v_actor_unit_id is not null and (v_unit = v_actor_unit_id or v_covered = v_actor_unit_id))
     or (v_claim_unit_id is not null and (v_unit = v_claim_unit_id or v_covered = v_claim_unit_id)) then
    raise exception 'cannot_change_own_coverage' using errcode = '42501';
  end if;

  update core.org_unit_coverage
     set valid = tstzrange(lower(valid), greatest(lower(valid), clock_timestamp()))
   where id = p_id;

  perform private.emit_event(
    'org.coverage.ended', 'success', 'org_unit_coverage', p_id, v_covered,
    p_reason, '{}'::jsonb);
end;
$$;

create function api.routing_rule_set(
  p_work_type text,
  p_region_code text,
  p_handling_unit_id uuid,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_now timestamptz;
begin
  perform private.assert_sysadmin();
  perform private.set_change_context(p_reason);

  if not exists (select 1 from core.org_unit where id = p_handling_unit_id and active) then
    raise exception 'handling_unit_not_found';
  end if;

  v_now := clock_timestamp();
  update core.routing_rule
     set valid = tstzrange(lower(valid), greatest(lower(valid), v_now))
   where work_type = p_work_type
     and region_code is not distinct from p_region_code
     and upper_inf(valid);

  insert into core.routing_rule (work_type, region_code, handling_unit_id, valid)
  values (p_work_type, p_region_code, p_handling_unit_id, tstzrange(v_now, null))
  returning id into v_id;

  perform private.emit_event(
    'org.routing_rule.changed', 'success', 'routing_rule', v_id, p_handling_unit_id,
    p_reason, jsonb_build_object('work_type', p_work_type, 'region_code', p_region_code));

  return v_id;
end;
$$;

revoke all on function api.org_unit_create(text, text, text, uuid, text, text, text) from public;
revoke all on function api.org_unit_update(uuid, text, uuid, text, text, text, integer) from public;
revoke all on function api.org_unit_close(uuid, text) from public;
revoke all on function api.org_coverage_set(uuid, uuid, text) from public;
revoke all on function api.org_coverage_end(uuid, text) from public;
revoke all on function api.routing_rule_set(text, text, uuid, text) from public;

grant execute on function api.org_unit_create(text, text, text, uuid, text, text, text)
  to int_sysadmin, int_coordinator, int_manager;
grant execute on function api.org_unit_update(uuid, text, uuid, text, text, text, integer)
  to int_sysadmin, int_coordinator, int_manager;
grant execute on function api.org_unit_close(uuid, text) to int_sysadmin, int_coordinator, int_manager;
grant execute on function api.org_coverage_set(uuid, uuid, text) to int_sysadmin;
grant execute on function api.org_coverage_end(uuid, text) to int_sysadmin;
grant execute on function api.routing_rule_set(text, text, uuid, text) to int_sysadmin;

grant select on api.org_units to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.org_unit_hierarchy to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;



-- External directory / HRIS alias mapping for core.org_unit (Entra / HRIS sync)
create view api.org_unit_aliases
with (security_invoker = true)
as
select a.id,
       a.unit_id,
       u.code as unit_code,
       u.name as unit_name,
       u.unit_type,
       a.source,
       a.external_key,
       a.active,
       a.created_at
  from core.org_unit_alias a
  join core.org_unit u on u.id = a.unit_id
 where a.active;

create function api.org_unit_alias_upsert(
  p_unit_id uuid,
  p_source text,
  p_external_key text,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_key text := btrim(coalesce(p_external_key, ''));
begin
  if private.caller_role() not in ('int_sysadmin', 'int_manager', 'int_coordinator') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_key = '' then
    raise exception 'external_key_required' using errcode = '22023';
  end if;
  if p_source not in ('entra_office', 'entra_department', 'entra_extension', 'hris_code') then
    raise exception 'invalid_alias_source' using errcode = '22023';
  end if;
  if not exists (select 1 from core.org_unit where id = p_unit_id and active) then
    raise exception 'org_unit_not_found' using errcode = 'P0002';
  end if;

  update core.org_unit_alias
     set unit_id = p_unit_id
   where source = p_source
     and lower(external_key) = lower(v_key)
     and active
  returning id into v_id;

  if v_id is null then
    insert into core.org_unit_alias (unit_id, source, external_key, active)
    values (p_unit_id, p_source, v_key, true)
    returning id into v_id;
  end if;

  perform private.audit_event(
    'org.unit.changed', 'success', 'org_unit_alias', v_id, p_unit_id, p_reason,
    jsonb_build_object('source', p_source, 'external_key', v_key)
  );
  return v_id;
end;
$$;

create function api.org_unit_alias_delete(p_id uuid, p_reason text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_unit_id uuid;
begin
  if private.caller_role() not in ('int_sysadmin', 'int_manager', 'int_coordinator') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  update core.org_unit_alias
     set active = false
   where id = p_id
     and active
  returning unit_id into v_unit_id;

  if v_unit_id is null then
    raise exception 'org_unit_alias_not_found' using errcode = 'P0002';
  end if;

  perform private.audit_event(
    'org.unit.changed', 'success', 'org_unit_alias', p_id, v_unit_id, p_reason,
    jsonb_build_object('action', 'alias_removed')
  );
  return true;
end;
$$;

-- Audited HRIS / CSV bulk org-unit sync (sysadmin only).
-- Accepts JSON array of { code, name, unit_type, parent_code?, region_code?, function_code?, hris_code? }
-- ordered parent-before-child (or multi-pass resolved by code).
create function api.org_unit_bulk_sync(
  p_units jsonb,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item jsonb;
  v_code text;
  v_name text;
  v_type text;
  v_parent_code text;
  v_parent_id uuid;
  v_region text;
  v_function text;
  v_hris_code text;
  v_unit_id uuid;
  v_created int := 0;
  v_updated int := 0;
begin
  perform private.assert_sysadmin();
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_units is null or jsonb_typeof(p_units) <> 'array' then
    raise exception 'units_array_required' using errcode = '22023';
  end if;

  for v_item in select * from jsonb_array_elements(p_units)
  loop
    v_code := upper(btrim(coalesce(v_item->>'code', '')));
    v_name := btrim(coalesce(v_item->>'name', ''));
    v_type := btrim(coalesce(v_item->>'unit_type', ''));
    v_parent_code := nullif(upper(btrim(coalesce(v_item->>'parent_code', ''))), '');
    v_region := nullif(upper(btrim(coalesce(v_item->>'region_code', ''))), '');
    v_function := nullif(btrim(coalesce(v_item->>'function_code', '')), '');
    v_hris_code := nullif(btrim(coalesce(v_item->>'hris_code', '')), '');

    if v_code = '' or v_name = '' or v_type = '' then
      raise exception 'org_unit_row_incomplete: code, name, and unit_type are required' using errcode = '22023';
    end if;

    v_parent_id := null;
    if v_parent_code is not null then
      select id into v_parent_id
        from core.org_unit
       where upper(code) = v_parent_code and active
       limit 1;
      if v_parent_id is null then
        raise exception 'parent_org_unit_not_found: %', v_parent_code using errcode = '23503';
      end if;
    end if;

    select id into v_unit_id from core.org_unit where upper(code) = v_code limit 1;
    if v_unit_id is null then
      insert into core.org_unit (code, name, unit_type, parent_id, region_code, function_code, active)
      values (v_code, v_name, v_type, v_parent_id, v_region, v_function, true)
      returning id into v_unit_id;
      v_created := v_created + 1;
    else
      update core.org_unit
         set name = v_name,
             parent_id = coalesce(v_parent_id, parent_id),
             region_code = coalesce(v_region, region_code),
             function_code = coalesce(v_function, function_code),
             active = true
       where id = v_unit_id;
      v_updated := v_updated + 1;
    end if;

    if v_hris_code is not null then
      update core.org_unit_alias
         set unit_id = v_unit_id
       where source = 'hris_code'
         and lower(external_key) = lower(v_hris_code)
         and active;
      if not found then
        insert into core.org_unit_alias (unit_id, source, external_key, active)
        values (v_unit_id, 'hris_code', v_hris_code, true);
      end if;
    end if;
  end loop;

  perform private.audit_event(
    'org.unit.changed', 'success', 'org_unit', null, null, p_reason,
    jsonb_build_object('action', 'bulk_sync', 'created', v_created, 'updated', v_updated)
  );

  return jsonb_build_object('created', v_created, 'updated', v_updated);
end;
$$;

revoke all on function api.org_unit_alias_upsert(uuid, text, text, text) from public;
revoke all on function api.org_unit_alias_delete(uuid, text) from public;
revoke all on function api.org_unit_bulk_sync(jsonb, text) from public;

grant select on api.org_unit_aliases to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function api.org_unit_alias_upsert(uuid, text, text, text) to
  int_sysadmin, int_manager, int_coordinator;
grant execute on function api.org_unit_alias_delete(uuid, text) to
  int_sysadmin, int_manager, int_coordinator;
grant execute on function api.org_unit_bulk_sync(jsonb, text) to
  int_sysadmin;
