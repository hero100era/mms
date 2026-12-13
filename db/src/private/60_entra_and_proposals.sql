
create function private.entra_sync_list_staff()
returns table (
  user_id uuid,
  entra_tenant_id uuid,
  entra_object_id uuid,
  display_name text,
  email text,
  status text,
  has_position boolean,
  current_job_title_code text,
  current_unit_code text,
  current_line_manager_entra_oid uuid
)
language plpgsql
security definer
stable
set search_path = ''
as $$
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  return query
  select u.id,
         u.entra_tenant_id,
         u.entra_object_id,
         u.display_name,
         u.email,
         u.status,
         (sp.id is not null) as has_position,
         sp.job_title_code as current_job_title_code,
         ou.code as current_unit_code,
         lm.entra_object_id as current_line_manager_entra_oid
    from iam.app_user u
    left join lateral (
      select p.id, p.job_title_code, p.unit_id, p.line_manager_id
        from iam.staff_position p
       where p.user_id = u.id
         and not isempty(p.valid)
         and upper_inf(p.valid)
       order by lower(p.valid) desc
       limit 1
    ) sp on true
    left join core.org_unit ou on ou.id = sp.unit_id
    left join iam.app_user lm on lm.id = sp.line_manager_id
   where u.kind = 'internal'
     and u.status in ('active', 'suspended')
     and u.entra_tenant_id is not null
     and u.entra_object_id is not null
   order by u.id;
end;
$$;

create function private.deprovision_staff_user(
  p_user_id uuid,
  p_reason text,
  p_details jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user iam.app_user;
  v_worker_id uuid;
  v_worker_name text;
  v_revoked_sessions int := 0;
  v_revoked_assignments int := 0;
  v_closed_positions int := 0;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_user
    from iam.app_user
   where id = p_user_id and kind = 'internal'
     for update;

  if not found then
    raise exception 'staff_user_not_found' using errcode = 'P0002';
  end if;

  if v_user.status = 'deactivated' then
    return jsonb_build_object(
      'user_id', p_user_id,
      'status', 'already_deactivated',
      'deactivated', false
    );
  end if;

  -- Setup actor identity for worker if session or role is worker
  if private.is_worker() then
    select id, display_name into v_worker_id, v_worker_name
      from iam.app_user
     where kind = 'service' and service_name = 'worker' and status = 'active';

    if v_worker_id is null then
      insert into iam.app_user (id, kind, display_name, service_name, status)
      values ('00000000-0000-0000-0000-000000000001', 'service', 'Outbox Worker', 'worker', 'active')
      on conflict (service_name) do update set status = 'active'
      returning id, display_name into v_worker_id, v_worker_name;
    end if;

    perform set_config('request.jwt.claims',
      jsonb_build_object(
        'sub', v_worker_id::text,
        'name', coalesce(v_worker_name, 'worker'),
        'role', 'worker',
        'src', 'job'
      )::text, true);
  else
    v_worker_id := private.uid();
  end if;

  perform set_config('mms.reason', p_reason, true);

  -- 1. Close active and future positions
  update iam.staff_position
     set valid = case
                   when lower(valid) < now() then tstzrange(lower(valid), now())
                   else 'empty'::tstzrange
                 end,
         reason = p_reason
   where user_id = p_user_id
     and not isempty(valid)
     and (upper_inf(valid) or upper(valid) > now());
  get diagnostics v_closed_positions = row_count;

  -- 2. Revoke active role assignments
  update iam.role_assignment
     set revoked_at = now(),
         revoked_by = v_worker_id,
         revoke_reason = p_reason
   where user_id = p_user_id
     and revoked_at is null;
  get diagnostics v_revoked_assignments = row_count;

  -- Count active sessions that will be revoked by user deactivation
  select count(*) into v_revoked_sessions
    from iam.session
   where user_id = p_user_id
     and revoked_at is null;

  -- 3. Transition user status to deactivated
  -- Trigger private.app_user_revoke_sessions automatically revokes all active sessions in iam.session
  update iam.app_user
     set status = 'deactivated'
   where id = p_user_id;

  -- 4. Emit regulated audit event
  perform private.emit_event(
    'auth.user.deactivated',
    'success',
    'app_user',
    p_user_id,
    null,
    p_reason,
    jsonb_build_object(
      'user_id', p_user_id,
      'email', v_user.email,
      'display_name', v_user.display_name,
      'entra_tenant_id', v_user.entra_tenant_id,
      'entra_object_id', v_user.entra_object_id,
      'closed_positions', v_closed_positions,
      'revoked_assignments', v_revoked_assignments,
      'details', p_details
    )
  );

  return jsonb_build_object(
    'user_id', p_user_id,
    'status', 'deactivated',
    'deactivated', true,
    'closed_positions', v_closed_positions,
    'revoked_assignments', v_revoked_assignments,
    'revoked_sessions', v_revoked_sessions
  );
end;
$$;

create function private.record_entra_sync_run(
  p_status text,
  p_users_checked int,
  p_users_deprovisioned int,
  p_deprovisioned_user_ids uuid[],
  p_error_message text default null,
  p_detail jsonb default '{}'::jsonb
)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_run_id bigint;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  insert into audit_trail.entra_sync_run (
    status, users_checked, users_deprovisioned, deprovisioned_user_ids, error_message, detail
  )
  values (
    p_status, p_users_checked, p_users_deprovisioned, coalesce(p_deprovisioned_user_ids, '{}'), p_error_message, p_detail
  )
  returning id into v_run_id;

  return v_run_id;
end;
$$;

revoke all on function private.entra_sync_list_staff() from public;
revoke all on function private.deprovision_staff_user(uuid, text, jsonb) from public;
revoke all on function private.record_entra_sync_run(text, int, int, uuid[], text, jsonb) from public;

grant execute on function private.entra_sync_list_staff() to worker, int_sysadmin;
grant execute on function private.deprovision_staff_user(uuid, text, jsonb) to worker, int_sysadmin;
grant execute on function private.record_entra_sync_run(text, int, int, uuid[], text, jsonb) to worker, int_sysadmin;

-- H-13: stage a position proposal from directory attributes. Called by the Entra sync
-- (worker) and available to a sysadmin for a manual stage. It writes a proposal, never a
-- position: HR confirms it through api.position_proposal_confirm, which goes through the
-- ordinary staff_position_set path so authority, scope and audit are identical.
--
-- The guesses are exact code matches only. A directory string like
-- "Senior Surveyor (Asia)" is not mapped onto a job title here, because inventing that
-- mapping inside a function would silently encode an organisational decision.
create function private.position_proposal_record(
  p_user_id uuid,
  p_entra_job_title text,
  p_entra_department text,
  p_entra_office text,
  p_payload jsonb default '{}'::jsonb,
  p_proposed_by uuid default null,
  p_entra_manager_oid uuid default null,
  p_proposal_kind text default 'initial'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user iam.app_user;
  v_title text;
  v_unit uuid;
  v_manager_id uuid;
  v_id uuid;
  v_proposer uuid;
  v_kind text := coalesce(nullif(btrim(p_proposal_kind), ''), 'initial');
begin
  if not (private.is_worker_or_admin() or private.caller_role() = 'int_hr') then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  if v_kind not in ('initial', 'transfer_drift') then
    raise exception 'invalid_proposal_kind' using errcode = '22023';
  end if;

  select * into v_user from iam.app_user
   where id = p_user_id and kind = 'internal' and status = 'active';
  if not found then
    raise exception 'internal_user_not_found';
  end if;

  select t.code into v_title from iam.job_title t
   where t.active and lower(t.code) = lower(btrim(coalesce(p_entra_job_title, '')));
  -- Resolve org unit deterministically: explicit alias mappings first, then exact unit code
  select coalesce(
    (select a.unit_id from core.org_unit_alias a join core.org_unit u on u.id = a.unit_id and u.active
      where a.active and a.source = 'entra_extension'
        and lower(a.external_key) = lower(btrim(coalesce(p_payload->>'orgUnitCode', ''))) limit 1),
    (select a.unit_id from core.org_unit_alias a join core.org_unit u on u.id = a.unit_id and u.active
      where a.active and a.source = 'entra_office'
        and lower(a.external_key) = lower(btrim(coalesce(p_entra_office, ''))) limit 1),
    (select a.unit_id from core.org_unit_alias a join core.org_unit u on u.id = a.unit_id and u.active
      where a.active and a.source = 'entra_department'
        and lower(a.external_key) = lower(btrim(coalesce(p_entra_department, ''))) limit 1),
    (select u.id from core.org_unit u
      where u.active and lower(u.code) = lower(btrim(coalesce(p_payload->>'orgUnitCode', ''))) limit 1),
    (select u.id from core.org_unit u
      where u.active and lower(u.code) = lower(btrim(coalesce(p_entra_office, ''))) limit 1),
    (select u.id from core.org_unit u
      where u.active and lower(u.code) = lower(btrim(coalesce(p_entra_department, ''))) limit 1)
  ) into v_unit;

  if p_entra_manager_oid is not null and v_user.entra_tenant_id is not null then
    select m.id into v_manager_id
      from iam.app_user m
     where m.kind = 'internal'
       and m.status = 'active'
       and m.entra_tenant_id = v_user.entra_tenant_id
       and m.entra_object_id = p_entra_manager_oid
       and m.id <> v_user.id
     limit 1;
  end if;

  v_proposer := case
    when private.is_worker() then coalesce(p_proposed_by, nullif(private.uid(), '00000000-0000-0000-0000-000000000001'::uuid))
    else nullif(private.uid(), '00000000-0000-0000-0000-000000000001'::uuid)
  end;

  insert into iam.position_proposal (
    user_id, job_title_code, unit_id, line_manager_id,
    entra_job_title, entra_department, entra_office, entra_manager_oid,
    proposal_kind, source, source_payload, proposed_by
  )
  values (
    v_user.id, v_title, v_unit, v_manager_id,
    nullif(btrim(p_entra_job_title), ''),
    nullif(btrim(p_entra_department), ''),
    nullif(btrim(p_entra_office), ''),
    p_entra_manager_oid,
    v_kind,
    case when private.is_worker() then 'entra' else 'hr' end,
    coalesce(p_payload, '{}'::jsonb),
    v_proposer
  )
  on conflict (user_id) where status = 'pending'
  do update set job_title_code = excluded.job_title_code,
                unit_id = excluded.unit_id,
                line_manager_id = excluded.line_manager_id,
                entra_job_title = excluded.entra_job_title,
                entra_department = excluded.entra_department,
                entra_office = excluded.entra_office,
                entra_manager_oid = excluded.entra_manager_oid,
                proposal_kind = excluded.proposal_kind,
                source_payload = excluded.source_payload,
                proposed_by = coalesce(excluded.proposed_by, iam.position_proposal.proposed_by),
                proposed_at = now()
  returning id into v_id;

  perform private.emit_event(
    'iam.position.proposed', 'success', 'staff_user', v_user.id, v_unit,
    case when v_kind = 'transfer_drift' then 'position drift proposed from directory attributes' else 'position proposed from directory attributes' end,
    jsonb_build_object(
      'proposal_id', v_id,
      'proposal_kind', v_kind,
      'job_title_guess', v_title,
      'unit_guess', v_unit,
      'line_manager_guess', v_manager_id
    )
  );
  return v_id;
end;
$$;

revoke all on function private.position_proposal_record(uuid, text, text, text, jsonb, uuid, uuid, text) from public;
grant execute on function private.position_proposal_record(uuid, text, text, text, jsonb, uuid, uuid, text) to worker, int_hr, int_sysadmin;


-- ============================================================================
-- Entra Graph Delta Cursor, Pre-Login Staff Seeding & Low-Risk Metadata Sync
-- ============================================================================

create function private.entra_sync_cursor_get(
  p_tenant_id uuid,
  p_sync_kind text default 'users_delta'
)
returns text
language plpgsql
security definer
stable
set search_path = ''
as $$
declare
  v_link text;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  select delta_link into v_link
    from audit_trail.entra_sync_cursor
   where tenant_id = p_tenant_id
     and sync_kind = coalesce(nullif(btrim(p_sync_kind), ''), 'users_delta');
  return v_link;
end;
$$;

create function private.entra_sync_cursor_set(
  p_tenant_id uuid,
  p_sync_kind text,
  p_delta_link text,
  p_run_id bigint default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  insert into audit_trail.entra_sync_cursor (tenant_id, sync_kind, delta_link, updated_at, last_run_id)
  values (
    p_tenant_id,
    coalesce(nullif(btrim(p_sync_kind), ''), 'users_delta'),
    p_delta_link,
    clock_timestamp(),
    p_run_id
  )
  on conflict (tenant_id, sync_kind)
  do update set delta_link = excluded.delta_link,
                updated_at = excluded.updated_at,
                last_run_id = coalesce(excluded.last_run_id, audit_trail.entra_sync_cursor.last_run_id);
end;
$$;

-- Pre-login internal staff seeding: creates or refreshes iam.app_user for Entra
-- accounts holding MMS.User so managers and org-chart links resolve before day-1 login.
create function private.entra_sync_seed_staff(
  p_tenant_id uuid,
  p_object_id uuid,
  p_email text,
  p_display_name text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
  v_email text := nullif(lower(btrim(coalesce(p_email, ''))), '');
  v_name text := coalesce(nullif(btrim(coalesce(p_display_name, '')), ''), v_email, p_object_id::text);
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  select id into v_user_id
    from iam.app_user
   where kind = 'internal'
     and entra_tenant_id = p_tenant_id
     and entra_object_id = p_object_id
   limit 1;

  if v_user_id is null then
    insert into iam.app_user (
      kind, status, entra_tenant_id, entra_object_id, email, display_name
    )
    values (
      'internal', 'active', p_tenant_id, p_object_id, v_email, v_name
    )
    returning id into v_user_id;
  else
    update iam.app_user
       set display_name = coalesce(nullif(btrim(p_display_name), ''), display_name),
           email = coalesce(v_email, email)
     where id = v_user_id
       and status in ('active', 'invited')
       and (
         display_name is distinct from coalesce(nullif(btrim(p_display_name), ''), display_name)
         or email is distinct from coalesce(v_email, email)
       );
  end if;

  return v_user_id;
end;
$$;

-- Low-risk non-authority metadata sync: updates display_name/email and optionally
-- intra-unit line_manager_id without modifying unit_id or job_title_code.
create function private.entra_sync_apply_metadata(
  p_user_id uuid,
  p_display_name text default null,
  p_email text default null,
  p_entra_manager_oid uuid default null,
  p_auto_sync_intra_unit_manager boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user iam.app_user;
  v_manager_id uuid;
  v_profile_updated boolean := false;
  v_manager_updated boolean := false;
  v_email text := nullif(lower(btrim(coalesce(p_email, ''))), '');
  v_name text := nullif(btrim(coalesce(p_display_name, '')), '');
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  select * into v_user
    from iam.app_user
   where id = p_user_id
     and kind = 'internal'
     and status in ('active', 'invited');

  if not found then
    return jsonb_build_object('profile_updated', false, 'manager_updated', false);
  end if;

  if (v_name is not null and v_name is distinct from v_user.display_name)
     or (v_email is not null and v_email is distinct from v_user.email) then
    update iam.app_user
       set display_name = coalesce(v_name, display_name),
           email = coalesce(v_email, email)
     where id = p_user_id;
    v_profile_updated := true;
  end if;

  if coalesce(p_auto_sync_intra_unit_manager, false)
     and p_entra_manager_oid is not null
     and v_user.entra_tenant_id is not null then
    select m.id into v_manager_id
      from iam.app_user m
     where m.kind = 'internal'
       and m.status in ('active', 'invited')
       and m.entra_tenant_id = v_user.entra_tenant_id
       and m.entra_object_id = p_entra_manager_oid
       and m.id <> p_user_id
     limit 1;

    if v_manager_id is not null then
      update iam.staff_position
         set line_manager_id = v_manager_id
       where user_id = p_user_id
         and valid @> now()
         and line_manager_id is distinct from v_manager_id;
      if found then
        v_manager_updated := true;
        perform private.audit_event(
          'org.unit.changed', 'success', 'staff_position', p_user_id, null,
          'Entra delta sync: updated intra-unit reporting manager',
          jsonb_build_object('line_manager_id', v_manager_id, 'entra_manager_oid', p_entra_manager_oid)
        );
      end if;
    end if;
  end if;

  return jsonb_build_object(
    'profile_updated', v_profile_updated,
    'manager_updated', v_manager_updated
  );
end;
$$;

revoke all on function private.entra_sync_cursor_get(uuid, text) from public;
revoke all on function private.entra_sync_cursor_set(uuid, text, text, bigint) from public;
revoke all on function private.entra_sync_seed_staff(uuid, uuid, text, text) from public;
revoke all on function private.entra_sync_apply_metadata(uuid, text, text, uuid, boolean) from public;

grant execute on function private.entra_sync_cursor_get(uuid, text) to worker, int_sysadmin;
grant execute on function private.entra_sync_cursor_set(uuid, text, text, bigint) to worker, int_sysadmin;
grant execute on function private.entra_sync_seed_staff(uuid, uuid, text, text) to worker, int_sysadmin;
grant execute on function private.entra_sync_apply_metadata(uuid, text, text, uuid, boolean) to worker, int_sysadmin;
