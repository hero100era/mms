-- ===== schema: auth =====

set local search_path = '';

-- ----- source: db/src/auth/10_identity.sql -----

-- auth: the gateway surface. These functions are the only way the BFF reads or
-- writes credentials, identities, sessions and one-time tokens. They are
-- SECURITY DEFINER and executable only by auth_gateway.

create table auth.config (
  singleton boolean primary key default true,
  entra_tenant_id uuid,
  entra_app_role text not null default 'MMS.User',
  updated_at timestamptz not null default now(),
  constraint auth_config_singleton_ck check (singleton)
);
alter table auth.config enable row level security;

create function auth.resolve_entra(
  p_tid uuid,
  p_oid uuid,
  p_upn text,
  p_name text,
  p_app_roles text[]
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_config auth.config;
  v_user iam.app_user;
  v_roles jsonb;
begin
  select * into v_config from auth.config where singleton;
  if v_config.entra_tenant_id is null then
    raise exception 'entra_tenant_not_configured' using errcode = '42501';
  end if;
  if p_tid is null or p_oid is null or p_tid <> v_config.entra_tenant_id then
    raise exception 'foreign_tenant' using errcode = '42501';
  end if;
  if not coalesce(p_app_roles, '{}') @> array[v_config.entra_app_role] then
    raise exception 'mms_user_role_required' using errcode = '42501';
  end if;
  if coalesce(p_app_roles, '{}') && array['Guest', 'MMS.Guest'] then
    raise exception 'guest_denied' using errcode = '42501';
  end if;

  insert into iam.app_user (kind, display_name, email, status, entra_tenant_id, entra_object_id)
  values (
    'internal',
    coalesce(nullif(trim(p_name), ''), coalesce(p_upn, p_oid::text)),
    case when p_upn like '%@%' then lower(p_upn) end,
    'active',
    p_tid,
    p_oid
  )
  on conflict (entra_tenant_id, entra_object_id) do update
    set display_name = excluded.display_name,
        email = coalesce(excluded.email, iam.app_user.email)
  returning * into v_user;

  select coalesce(jsonb_agg(distinct a.db_role order by a.db_role), '[]'::jsonb)
    into v_roles
    from iam.role_assignment a
   where a.user_id = v_user.id
     and a.revoked_at is null
     and a.valid @> now();

  return jsonb_build_object(
    'user_id', v_user.id,
    'status', v_user.status,
    'assignable_roles', v_roles,
    -- H-10: the BFF routes a break-glass identity to the reason form instead of the
    -- role chooser. Dormant means no assignable roles, which alone would look like
    -- "no access" and strand the account that exists to fix that.
    'break_glass', exists (
      select 1 from iam.break_glass_account b
       where b.user_id = v_user.id and b.enabled
    )
  );
end;
$$;

create function auth.resolve_external(
  p_provider text,
  p_issuer text,
  p_subject text
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
begin
  if p_provider not in ('microsoft', 'google') then
    raise exception 'unknown_provider' using errcode = '22023';
  end if;
  select i.user_id into v_user_id
    from iam.user_identity i
    join iam.app_user u on u.id = i.user_id and u.kind = 'external'
   where i.provider = p_provider
     and i.issuer = p_issuer
     and i.subject = p_subject
     and i.unlinked_at is null
     and u.status = 'active';
  if v_user_id is null then
    return jsonb_build_object('status', 'not_linked');
  end if;
  return jsonb_build_object('status', 'linked', 'user_id', v_user_id);
end;
$$;

-- ----- source: db/src/auth/20_password_and_throttle.sql -----

create function auth.password_lookup(p_login_name text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select jsonb_build_object('user_id', u.id, 'hash', c.hash, 'status', u.status)
       from iam.app_user u
       left join iam.password_credential c on c.user_id = u.id
      where u.kind = 'external'
        and u.email = lower(p_login_name)
        and u.status in ('invited', 'active', 'suspended')),
    jsonb_build_object('status', 'unknown')
  );
$$;

-- Two independent buckets, deliberately not the union of the two conditions.
--
-- A per-account counter keyed only on the email lets an unauthenticated caller lock a known
-- address from one host; a shared counter that also counts failures *by IP* lets one
-- attacker's traffic lock every account that IP has ever tried. The account bucket
-- therefore counts only failures against that name, and the IP bucket only failures from
-- that address. A success clears the account bucket (auth.record_attempt), because the
-- person who owns the password has proved they are not the attacker.
create function auth.is_throttled(
  p_login_name text,
  p_ip inet,
  p_window interval default interval '15 minutes',
  p_max_attempts int default 5
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account_count bigint;
  v_address_count bigint;
begin
  if p_login_name is not null then
    perform pg_advisory_xact_lock(hashtext('login:' || lower(p_login_name)));
  end if;

  select count(*) into v_account_count
    from iam.login_attempt a
   where a.at > now() - p_window
     and a.outcome = 'failure'
     and coalesce(a.reason, '') <> 'throttled'
     and a.login_name = lower(p_login_name)
     and not exists (
       select 1 from iam.login_attempt s
        where s.login_name = lower(p_login_name)
          and s.outcome = 'success'
          and s.at > a.at
     );

  select count(*) into v_address_count
    from iam.login_attempt a
   where a.at > now() - p_window
     and a.outcome = 'failure'
     and coalesce(a.reason, '') <> 'throttled'
     and a.client_ip = p_ip;

  return v_account_count >= p_max_attempts
      or v_address_count >= p_max_attempts;
end;
$$;

create function auth.record_attempt(
  p_login_name text,
  p_ip inet,
  p_outcome text,
  p_reason text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
  v_count int;
begin
  if p_login_name is not null then
    perform pg_advisory_xact_lock(hashtext('login:' || lower(p_login_name)));
  end if;

  insert into iam.login_attempt (login_name, client_ip, outcome, reason)
  values (lower(p_login_name), p_ip, p_outcome, p_reason);

  if p_outcome = 'failure' and coalesce(p_reason, '') <> 'throttled' then
    -- Mirrors auth.is_throttled exactly: the account bucket is cleared by a later success
    -- (see the EXISTS clause there), and the IP bucket is independent of it.
    select count(*) into v_count
      from iam.login_attempt a
     where a.at > now() - interval '15 minutes'
       and a.outcome = 'failure'
       and coalesce(a.reason, '') <> 'throttled'
       and a.login_name = lower(p_login_name)
       and not exists (
         select 1 from iam.login_attempt s
          where s.login_name = lower(p_login_name)
            and s.outcome = 'success'
            and s.at > a.at
       );

    if v_count >= 5 and not exists (
      select 1
        from audit_trail.event e
       where e.event_type = 'auth.lockout'
         and e.occurred_at > now() - interval '15 minutes'
         and e.detail ->> 'login_name' = lower(p_login_name)
         and not exists (
           select 1 from iam.login_attempt s
            where s.login_name = lower(p_login_name)
              and s.outcome = 'success'
              and s.at > e.occurred_at
         )
    ) then
      select id into v_user_id
        from iam.app_user
       where email = lower(p_login_name)
         and kind = 'external'
         and status <> 'deactivated';

      perform auth.log_event(
        'auth.lockout',
        'failure',
        v_user_id,
        jsonb_build_object(
          'login_name', lower(p_login_name),
          'client_ip', p_ip::text,
          'reason', coalesce(p_reason, 'too_many_failures')
        )
      );
    end if;
  end if;
end;
$$;

-- R2-H01: Multi-replica step-up throttle functions (dedicated namespace isolated
-- from iam.login_attempt).
create function auth.step_up_status(
  p_user_id text,
  p_ip text,
  p_session_id text default null,
  p_window interval default interval '15 minutes',
  p_max_attempts int default 5
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cutoff timestamptz := now() - p_window;
  v_user_count int;
  v_user_oldest timestamptz;
  v_ip_count int;
  v_ip_oldest timestamptz;
  v_sess_count int := 0;
  v_sess_oldest timestamptz := null;
  v_throttled boolean := false;
  v_oldest_throttled timestamptz := null;
  v_retry_after int := 60;
begin
  perform pg_advisory_xact_lock(hashtext('step_up:' || coalesce(p_user_id, '')));

  select count(*), min(a.at)
    into v_user_count, v_user_oldest
    from iam.step_up_attempt a
   where a.user_id = p_user_id
     and a.outcome = 'failure'
     and a.at > v_cutoff;

  select count(*), min(a.at)
    into v_ip_count, v_ip_oldest
    from iam.step_up_attempt a
   where a.client_ip = p_ip
     and a.outcome = 'failure'
     and a.at > v_cutoff;

  if p_session_id is not null then
    select count(*), min(a.at)
      into v_sess_count, v_sess_oldest
      from iam.step_up_attempt a
     where a.session_id = p_session_id
       and a.outcome = 'failure'
       and a.at > v_cutoff;
  end if;

  if v_user_count >= p_max_attempts then
    v_throttled := true;
    v_oldest_throttled := coalesce(least(v_oldest_throttled, v_user_oldest), v_user_oldest);
  end if;
  if v_ip_count >= p_max_attempts then
    v_throttled := true;
    v_oldest_throttled := coalesce(least(v_oldest_throttled, v_ip_oldest), v_ip_oldest);
  end if;
  if p_session_id is not null and v_sess_count >= p_max_attempts then
    v_throttled := true;
    v_oldest_throttled := coalesce(least(v_oldest_throttled, v_sess_oldest), v_sess_oldest);
  end if;

  if v_throttled and v_oldest_throttled is not null then
    v_retry_after := greatest(1, ceil(extract(epoch from (v_oldest_throttled + p_window - now())))::int);
  end if;

  return jsonb_build_object(
    'throttled', v_throttled,
    'retry_after', v_retry_after
  );
end;
$$;

create function auth.step_up_record(
  p_user_id text,
  p_ip text,
  p_success boolean,
  p_session_id text default null,
  p_window interval default interval '15 minutes'
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock(hashtext('step_up:' || coalesce(p_user_id, '')));

  if p_success then
    delete from iam.step_up_attempt
     where user_id = p_user_id
       and outcome = 'failure';
    return;
  end if;

  insert into iam.step_up_attempt (user_id, client_ip, session_id, outcome)
  values (p_user_id, p_ip, p_session_id, 'failure');

  -- Opportunistic cleanup of expired step-up throttle records
  delete from iam.step_up_attempt
   where at < now() - (p_window * 2);
end;
$$;

create function auth.step_up_clear(p_user_id text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_user_id is null then
    delete from iam.step_up_attempt;
  else
    delete from iam.step_up_attempt where user_id = p_user_id;
  end if;
end;
$$;

revoke all on function auth.step_up_status(text, text, text, interval, int) from public;
revoke all on function auth.step_up_record(text, text, boolean, text, interval) from public;
revoke all on function auth.step_up_clear(text) from public;

grant execute on function auth.step_up_status(text, text, text, interval, int) to auth_gateway;
grant execute on function auth.step_up_record(text, text, boolean, text, interval) to auth_gateway;
grant execute on function auth.step_up_clear(text) to auth_gateway;

-- ----- source: db/src/auth/30_session.sql -----

create function auth.session_create(
  p_user_id uuid,
  p_method text,
  p_active_role text,
  p_ip inet,
  p_user_agent text,
  p_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user iam.app_user;
  v_session iam.session;
  v_idle interval;
  v_absolute interval;
begin
  select * into v_user from iam.app_user where id = p_user_id;
  if not found or v_user.status <> 'active' or v_user.kind = 'service' then
    raise exception 'user_not_active' using errcode = '42501';
  end if;
  if p_method not in ('entra', 'microsoft', 'google', 'pwd') then
    raise exception 'unknown_auth_method' using errcode = '22023';
  end if;
  -- H-10: a break-glass account signs in while dormant, so it reaches the reason
  -- form and nothing else. The session is short-lived by construction (30 min idle,
  -- 4 h absolute, matching the longest activation window) and grants no authority:
  -- the account holds no assignment until `auth.break_glass_activate` runs, and
  -- `private.pre_request` checks exactly that, so PostgREST refuses every call
  -- in the meantime.
  if exists (select 1 from iam.break_glass_account b where b.user_id = p_user_id and b.enabled) then
    if p_active_role <> 'int_sysadmin' then
      raise exception 'break_glass_requires_sysadmin_session' using errcode = '42501';
    end if;
    v_idle := interval '30 minutes';
    v_absolute := interval '4 hours';
  elsif v_user.kind = 'external' then
    if p_active_role <> 'ext_user' then
      raise exception 'external_session_requires_ext_user' using errcode = '42501';
    end if;
    v_idle := interval '30 minutes';
    v_absolute := interval '8 hours';
  else
    if p_active_role = 'ext_user' or not exists (
      select 1 from iam.role_assignment a
       where a.user_id = p_user_id
         and a.db_role = p_active_role
         and a.revoked_at is null
         and a.valid @> now()
    ) then
      raise exception 'role_not_assigned' using errcode = '42501';
    end if;
    v_idle := interval '60 minutes';
    v_absolute := interval '12 hours';
  end if;

  insert into iam.session (
    id, user_id, user_kind, active_role, auth_method, idle_expires_at, expires_at,
    client_ip, user_agent
  ) values (
    coalesce(p_id, uuidv7()), p_user_id, v_user.kind, p_active_role, p_method,
    now() + v_idle, now() + v_absolute, p_ip, p_user_agent
  )
  returning * into v_session;

  return jsonb_build_object(
    'session_id', v_session.id,
    'user_id', v_session.user_id,
    'user_kind', v_session.user_kind,
    'active_role', v_session.active_role,
    'idle_expires_at', v_session.idle_expires_at,
    'expires_at', v_session.expires_at
  );
end;
$$;

create function auth.session_read(p_sid uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'session_id', s.id,
    'user_id', s.user_id,
    'user_kind', s.user_kind,
    'active_role', s.active_role,
    'auth_method', s.auth_method,
    'data', s.data,
    'created_at', s.created_at,
    'last_seen_at', s.last_seen_at,
    'idle_expires_at', s.idle_expires_at,
    'expires_at', s.expires_at
  )
  from iam.session s
  where s.id = p_sid
    and s.revoked_at is null
    and s.idle_expires_at > now()
    and s.expires_at > now();
$$;

create function auth.session_touch(p_sid uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_kind text;
  v_user_id uuid;
  v_is_break_glass boolean := false;
  v_idle interval;
begin
  select user_kind, user_id into v_kind, v_user_id
    from iam.session
   where id = p_sid and revoked_at is null
     and idle_expires_at > now() and expires_at > now();
  if v_kind is null then
    return null;
  end if;
  select exists (
    select 1 from iam.break_glass_account where user_id = v_user_id and enabled
  ) into v_is_break_glass;
  v_idle := case
    when v_kind = 'external' or v_is_break_glass then interval '30 minutes'
    else interval '60 minutes'
  end;
  update iam.session
     set last_seen_at = now(), idle_expires_at = now() + v_idle
   where id = p_sid;
  return auth.session_read(p_sid);
end;
$$;

create function auth.session_write(p_sid uuid, p_data jsonb)
returns void
language sql
security definer
set search_path = ''
as $$
  update iam.session
     set data = coalesce(p_data, '{}'::jsonb)
   where id = p_sid
     and revoked_at is null
     and idle_expires_at > now()
     and expires_at > now();
$$;

create function auth.session_set_role(p_sid uuid, p_role text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
  v_kind text;
begin
  select user_id, user_kind into v_user_id, v_kind
    from iam.session
   where id = p_sid and revoked_at is null
     and idle_expires_at > now() and expires_at > now();
  if v_user_id is null then
    raise exception 'session_not_found' using errcode = '42501';
  end if;
  if v_kind = 'external' then
    if p_role <> 'ext_user' then
      raise exception 'external_session_requires_ext_user' using errcode = '42501';
    end if;
  elsif p_role = 'ext_user' or not exists (
    select 1 from iam.role_assignment a
     where a.user_id = v_user_id
       and a.db_role = p_role
       and a.revoked_at is null
       and a.valid @> now()
  ) then
    raise exception 'role_not_assigned' using errcode = '42501';
  end if;
  update iam.session set active_role = p_role where id = p_sid;
end;
$$;

create function auth.session_revoke(p_sid uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  select auth.session_revoke_reason(p_sid, 'logout');
$$;

create function auth.session_revoke_reason(p_sid uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
begin
  select user_id into v_user_id from iam.session where id = p_sid and revoked_at is null;
  update iam.session
     set revoked_at = now(), revoke_reason = coalesce(p_reason, 'logout')
   where id = p_sid and revoked_at is null;
  if v_user_id is not null and coalesce(p_reason, 'logout') = 'logout' then
    perform auth.log_event('auth.logout', 'success', v_user_id, jsonb_build_object('session_id', p_sid));
  end if;
end;
$$;

create function auth.session_revoke(p_actor_sid uuid, p_target_sid uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
begin
  select user_id into v_user_id
    from iam.session
   where id = p_actor_sid
     and revoked_at is null
     and idle_expires_at > now()
     and expires_at > now();
  if v_user_id is null then
    raise exception 'session_not_found' using errcode = '42501';
  end if;

  update iam.session
     set revoked_at = now(), revoke_reason = 'user_revoked'
   where id = p_target_sid
     and user_id = v_user_id
     and revoked_at is null;

  if not found then
    raise exception 'target_session_not_found' using errcode = '42501';
  end if;

  perform auth.log_event('auth.session.revoked', 'success', v_user_id, jsonb_build_object('session_id', p_target_sid));
end;
$$;

create function auth.session_revoke_all(p_sid uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
begin
  select user_id into v_user_id
    from iam.session
   where id = p_sid
     and revoked_at is null
     and idle_expires_at > now()
     and expires_at > now();
  if v_user_id is null then
    raise exception 'session_not_found' using errcode = '42501';
  end if;

  update iam.session
     set revoked_at = now(), revoke_reason = 'logout_all'
   where user_id = v_user_id
     and revoked_at is null;

  perform auth.log_event('auth.session.revoked', 'success', v_user_id, jsonb_build_object('revoked_all', true, 'kept_current', false));
end;
$$;

create function auth.session_revoke_all(p_sid uuid, p_keep_current boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
begin
  select user_id into v_user_id
    from iam.session
   where id = p_sid
     and revoked_at is null
     and idle_expires_at > now()
     and expires_at > now();
  if v_user_id is null then
    raise exception 'session_not_found' using errcode = '42501';
  end if;

  update iam.session
     set revoked_at = now(), revoke_reason = case when p_keep_current then 'revoke_others' else 'logout_all' end
   where user_id = v_user_id
     and revoked_at is null
     and (not p_keep_current or id <> p_sid);

  perform auth.log_event('auth.session.revoked', 'success', v_user_id, jsonb_build_object('revoked_all', true, 'kept_current', p_keep_current));
end;
$$;

create function auth.user_sessions(p_sid uuid)
returns table(
  id uuid,
  active_role text,
  auth_method text,
  created_at timestamptz,
  last_seen_at timestamptz,
  idle_expires_at timestamptz,
  expires_at timestamptz,
  client_ip inet,
  user_agent text,
  is_current boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
begin
  select s.user_id into v_user_id
    from iam.session s
   where s.id = p_sid
     and s.revoked_at is null
     and s.idle_expires_at > now()
     and s.expires_at > now();
  if v_user_id is null then
    raise exception 'session_not_found' using errcode = '42501';
  end if;
  return query
    select s.id, s.active_role, s.auth_method, s.created_at, s.last_seen_at,
           s.idle_expires_at, s.expires_at, s.client_ip, s.user_agent,
           (s.id = p_sid) as is_current
      from iam.session s
     where s.user_id = v_user_id
       and s.revoked_at is null
       and s.idle_expires_at > now()
       and s.expires_at > now()
     order by s.last_seen_at desc;
end;
$$;

-- R2-H01: Multi-replica pre-authentication session persistence (CSRF & OAuth
-- PKCE/state/nonce transactions before login creates an iam.session row).
create function auth.pre_auth_read(p_id text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select data
    from iam.pre_auth_session
   where id = p_id
     and expires_at > now();
$$;

create function auth.pre_auth_write(
  p_id text,
  p_data jsonb,
  p_ttl interval default interval '10 minutes'
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into iam.pre_auth_session (id, data, expires_at)
  values (p_id, coalesce(p_data, '{}'::jsonb), now() + p_ttl)
  on conflict (id) do update
    set data = excluded.data,
        expires_at = excluded.expires_at;

  -- Opportunistic cleanup of expired pre-auth sessions
  delete from iam.pre_auth_session where expires_at <= now();
end;
$$;

create function auth.pre_auth_delete(p_id text)
returns void
language sql
security definer
set search_path = ''
as $$
  delete from iam.pre_auth_session where id = p_id;
$$;

revoke all on function auth.pre_auth_read(text) from public;
revoke all on function auth.pre_auth_write(text, jsonb, interval) from public;
revoke all on function auth.pre_auth_delete(text) from public;

grant execute on function auth.pre_auth_read(text) to auth_gateway;
grant execute on function auth.pre_auth_write(text, jsonb, interval) to auth_gateway;
grant execute on function auth.pre_auth_delete(text) to auth_gateway;

-- C-8: Atomic session creation + initial data write + pre_auth cleanup in one DB transaction.
create function auth.session_establish(
  p_user_id uuid,
  p_method text,
  p_active_role text,
  p_ip inet,
  p_user_agent text,
  p_id uuid,
  p_data jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_created jsonb;
  v_sid uuid;
begin
  v_created := auth.session_create(p_user_id, p_method, p_active_role, p_ip, p_user_agent, p_id);
  v_sid := (v_created->>'session_id')::uuid;
  perform auth.session_write(v_sid, coalesce(p_data, '{}'::jsonb));
  perform auth.pre_auth_delete(v_sid::text);
  return v_created;
end;
$$;

revoke all on function auth.session_establish(uuid, text, text, inet, text, uuid, jsonb) from public;
grant execute on function auth.session_establish(uuid, text, text, inet, text, uuid, jsonb) to auth_gateway;

-- ----- source: db/src/auth/40_token_and_credentials.sql -----

create function auth.token_issue(
  p_target_user uuid,
  p_purpose text,
  p_by_sid uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid;
  v_actor_role text;
  v_actor_kind text;
  v_target iam.app_user;
  v_token text;
  v_expires timestamptz;
begin
  if p_purpose not in ('invite', 'password_reset') then
    raise exception 'unknown_token_purpose' using errcode = '22023';
  end if;
  select s.user_id, s.active_role, u.kind
    into v_actor, v_actor_role, v_actor_kind
    from iam.session s
    join iam.app_user u on u.id = s.user_id
   where s.id = p_by_sid
     and s.revoked_at is null
     and s.idle_expires_at > now()
     and s.expires_at > now()
     and u.status = 'active';
  if v_actor is null then
    raise exception 'session_not_found' using errcode = '42501';
  end if;
  if v_actor_kind = 'internal' and not exists (
    select 1 from iam.role_assignment a
     where a.user_id = v_actor
       and a.db_role = v_actor_role
       and a.revoked_at is null
       and a.valid @> now()
  ) then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  select * into v_target from iam.app_user where id = p_target_user;
  if not found or v_target.status = 'deactivated' then
    raise exception 'user_not_found' using errcode = '42501';
  end if;
  -- B1-1: invite tokens may only be issued by coordinators or sysadmins (never self-issued).
  if p_purpose = 'invite' and v_actor_role not in ('int_coordinator', 'int_sysadmin') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  if v_actor <> p_target_user and v_actor_role not in ('int_coordinator', 'int_sysadmin') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  if v_actor <> p_target_user and v_actor_role = 'int_coordinator' then
    if not (
      v_target.created_by = v_actor
      or exists (
        select 1 from iam.role_assignment a
         where a.user_id = v_actor
           and a.db_role = 'int_coordinator'
           and a.scope_type = 'global'
           and a.revoked_at is null
           and a.valid @> now()
      )
      or exists (
        select 1
          from iam.org_membership m
          join party.organization o on o.id = m.org_id
          join iam.role_assignment a
            on a.user_id = v_actor
           and a.db_role = 'int_coordinator'
           and a.revoked_at is null
           and a.valid @> now()
         where m.user_id = p_target_user
           and m.revoked_at is null
           and m.valid @> now()
           and o.responsible_office_unit_id is not null
           and (
             a.scope_unit_id = o.responsible_office_unit_id
             or o.responsible_office_unit_id in (
               select d.id
                 from core.org_unit_descendants(array[a.scope_unit_id]) d
             )
             or exists (
               select 1
                 from core.org_unit_coverage c
                where c.unit_id = a.scope_unit_id
                  and c.valid @> now()
                  and o.responsible_office_unit_id in (
                    select d.id
                      from core.org_unit_descendants(array[c.covered_unit_id]) d
                  )
             )
           )
      )
    ) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;
  if v_target.kind <> 'external' then
    if p_purpose = 'invite' then
      raise exception 'invite_requires_external_user' using errcode = '42501';
    else
      raise exception 'external_user_required' using errcode = '42501';
    end if;
  end if;
  v_expires := case when p_purpose = 'invite' then now() + interval '72 hours' else now() + interval '30 minutes' end;
  v_token := encode(sha256(convert_to(
    gen_random_uuid()::text || gen_random_uuid()::text || clock_timestamp()::text, 'UTF8'
  )), 'hex');
  update iam.one_time_token
     set expires_at = now()
   where user_id = p_target_user
     and purpose = p_purpose
     and used_at is null
     and expires_at > now();
  insert into iam.one_time_token (user_id, purpose, token_hash, expires_at, created_by)
  values (p_target_user, p_purpose, sha256(convert_to(v_token, 'UTF8')), v_expires, v_actor);
  perform auth.log_event(
    case when p_purpose = 'invite' then 'auth.invite.created' else 'auth.password.reset_requested' end,
    'success',
    p_target_user,
    jsonb_build_object('issued_by', v_actor, 'purpose', p_purpose, 'expires_at', v_expires)
  );
  return jsonb_build_object('token', v_token, 'expires_at', v_expires);
end;
$$;

create function auth.token_consume(p_purpose text, p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid;
begin
  if p_purpose not in ('invite', 'password_reset') then
    raise exception 'unknown_token_purpose' using errcode = '22023';
  end if;
  update iam.one_time_token
     set used_at = now()
   where purpose = p_purpose
     and token_hash = sha256(convert_to(p_token, 'UTF8'))
     and used_at is null
     and expires_at > now()
  returning user_id into v_user;
  if v_user is null then
    return null;
  end if;
  return jsonb_build_object('user_id', v_user);
end;
$$;

create function auth.request_password_reset(
  p_email text,
  p_client_ip inet default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
  v_display_name text;
  v_status text;
  v_token text;
  v_expires timestamptz;
  v_recent_user int;
  v_recent_ip int;
begin
  if p_email is null or btrim(p_email) = '' or p_email not like '%@%' or p_email like '% %' then
    return;
  end if;

  if p_client_ip is not null then
    perform pg_advisory_xact_lock(hashtext('pwd_reset_ip:' || p_client_ip::text));
    select count(*) into v_recent_ip
      from audit_trail.event
     where event_type = 'auth.password.reset_requested'
       and occurred_at > now() - interval '15 minutes'
       and (client_ip = p_client_ip or detail ->> 'client_ip' = p_client_ip::text);
    if v_recent_ip >= 20 then
      return;
    end if;
  end if;

  select id, display_name, status
    into v_user_id, v_display_name, v_status
    from iam.app_user
   where email = lower(btrim(p_email))
     and kind = 'external';

  if v_user_id is null or v_status not in ('invited', 'active') then
    return;
  end if;

  perform pg_advisory_xact_lock(hashtext('pwd_reset_user:' || v_user_id::text));
  select count(*) into v_recent_user
    from audit_trail.event
   where event_type = 'auth.password.reset_requested'
     and occurred_at > now() - interval '15 minutes'
     and subject_id = v_user_id;
  if v_recent_user >= 5 then
    return;
  end if;

  v_token := encode(sha256(convert_to(
    gen_random_uuid()::text || gen_random_uuid()::text || clock_timestamp()::text, 'UTF8'
  )), 'hex');
  v_expires := now() + interval '30 minutes';

  update iam.one_time_token
     set expires_at = now()
   where user_id = v_user_id
     and purpose = 'password_reset'
     and used_at is null
     and expires_at > now();

  insert into iam.one_time_token (user_id, purpose, token_hash, expires_at)
  values (v_user_id, 'password_reset', sha256(convert_to(v_token, 'UTF8')), v_expires);

  insert into core.outbox (kind, payload, status)
  values (
    'password_reset_email',
    jsonb_build_object(
      'user_id', v_user_id,
      'email', lower(btrim(p_email)),
      'display_name', v_display_name,
      'token', v_token
    ),
    'pending'
  );

  if p_client_ip is not null then
    perform set_config(
      'request.headers',
      (coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb
        || jsonb_build_object('x-client-ip', p_client_ip::text))::text,
      true
    );
  end if;

  perform auth.log_event(
    'auth.password.reset_requested',
    'success',
    v_user_id,
    jsonb_build_object('client_ip', p_client_ip::text)
  );
end;
$$;

create function auth.set_password(p_credential text, p_hash text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid;
  v_consumed jsonb;
  v_status text;
  v_email text;
  v_is_reset boolean := false;
begin
  if p_hash is null or length(p_hash) < 20 then
    raise exception 'invalid_password_hash' using errcode = '22023';
  end if;
  if p_credential is null or p_credential !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_token' using errcode = '42501';
  end if;
  v_consumed := auth.token_consume('password_reset', p_credential);
  if v_consumed is not null then
    v_is_reset := true;
  else
    v_consumed := auth.token_consume('invite', p_credential);
  end if;
  if v_consumed is null then
    raise exception 'invalid_token' using errcode = '42501';
  end if;
  v_user := (v_consumed ->> 'user_id')::uuid;
  select status, email into v_status, v_email from iam.app_user where id = v_user and kind = 'external';
  if not found then
    raise exception 'external_user_required' using errcode = '42501';
  end if;
  if v_status not in ('invited', 'active') then
    raise exception 'user_inactive' using errcode = '42501';
  end if;
  insert into iam.password_credential (user_id, hash)
  values (v_user, p_hash)
  on conflict (user_id) do update set hash = excluded.hash, set_at = now();
  if v_status = 'invited' then
    update iam.app_user
       set status = 'active',
           email_verified_at = coalesce(email_verified_at, now())
     where id = v_user;
    perform auth.log_event('auth.invite.accepted', 'success', v_user, '{}'::jsonb);
  end if;
  perform auth.log_event('auth.password.set', 'success', v_user, jsonb_build_object('method', 'password'));
  if v_is_reset then
    perform auth.log_event('auth.password.reset_completed', 'success', v_user, '{}'::jsonb);
  end if;
  update iam.session
     set revoked_at = now(), revoke_reason = case when v_is_reset then 'password_reset' else 'password_changed' end
   where user_id = v_user and revoked_at is null;
  return jsonb_build_object('user_id', v_user, 'email', v_email);
end;
$$;

create function auth.change_password(p_sid uuid, p_hash text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid;
  v_step_up timestamptz;
  v_status text;
  v_email text;
begin
  if p_hash is null or length(p_hash) < 20 then
    raise exception 'invalid_password_hash' using errcode = '22023';
  end if;
  select user_id,
         coalesce(
           nullif(case when jsonb_typeof(data) = 'array' then data->0->>'stepUpAt' else data->>'stepUpAt' end, ''),
           nullif(case when jsonb_typeof(data) = 'array' then data->0->'auth'->>'stepUpAt' else data->'auth'->>'stepUpAt' end, '')
         )::timestamptz
    into v_user, v_step_up
    from iam.session
   where id = p_sid
     and revoked_at is null
     and idle_expires_at > now()
     and expires_at > now();
  if v_user is null then
    raise exception 'session_not_found' using errcode = '42501';
  end if;
  if v_step_up is null or v_step_up < now() - interval '10 minutes' then
    raise exception 'step_up_required' using errcode = 'MMS01';
  end if;
  select status, email into v_status, v_email from iam.app_user where id = v_user and kind = 'external';
  if not found then
    raise exception 'external_user_required' using errcode = '42501';
  end if;
  if v_status <> 'active' then
    raise exception 'user_inactive' using errcode = '42501';
  end if;
  insert into iam.password_credential (user_id, hash)
  values (v_user, p_hash)
  on conflict (user_id) do update set hash = excluded.hash, set_at = now();
  perform auth.log_event('auth.password.set', 'success', v_user, jsonb_build_object('method', 'password'));
  update iam.session
     set revoked_at = now(), revoke_reason = 'password_changed'
   where user_id = v_user and revoked_at is null;
  return jsonb_build_object('user_id', v_user, 'email', v_email);
end;
$$;

create function auth.link_identity(
  p_sid uuid,
  p_provider text,
  p_issuer text,
  p_subject text,
  p_email text,
  p_tenant_id uuid,
  p_object_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid;
  v_step_up timestamptz;
begin
  select user_id,
         coalesce(
           nullif(case when jsonb_typeof(data) = 'array' then data->0->>'stepUpAt' else data->>'stepUpAt' end, ''),
           nullif(case when jsonb_typeof(data) = 'array' then data->0->'auth'->>'stepUpAt' else data->'auth'->>'stepUpAt' end, '')
         )::timestamptz
    into v_user, v_step_up
    from iam.session
   where id = p_sid and revoked_at is null
     and idle_expires_at > now() and expires_at > now();
  if v_user is null then
    raise exception 'session_not_found' using errcode = '42501';
  end if;
  if v_step_up is null or v_step_up < now() - interval '10 minutes' then
    raise exception 'step_up_required' using errcode = 'MMS01';
  end if;
  perform 1 from iam.app_user where id = v_user and kind = 'external' and status = 'active' for update;
  if not found then
    raise exception 'external_user_required' using errcode = '42501';
  end if;
  if p_provider not in ('microsoft', 'google') then
    raise exception 'unknown_provider' using errcode = '22023';
  end if;
  if exists (
    select 1 from iam.user_identity
     where issuer = p_issuer and subject = p_subject and unlinked_at is null
  ) then
    raise exception 'duplicate_identity_link' using errcode = '23505';
  end if;
  insert into iam.user_identity (
    user_id, provider, issuer, subject, tenant_id, object_id, email_at_link
  ) values (
    v_user, p_provider, p_issuer, p_subject, p_tenant_id, p_object_id,
    case when p_email like '%@%' then lower(p_email) end
  );
  perform auth.log_event('auth.identity.linked', 'success', v_user, jsonb_build_object('provider', p_provider, 'issuer', p_issuer));
end;
$$;

create function auth.link_identity_by_token(
  p_token text,
  p_provider text,
  p_issuer text,
  p_subject text,
  p_email text,
  p_tenant_id uuid,
  p_object_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_consumed jsonb;
  v_user uuid;
  v_status text;
begin
  if p_provider not in ('microsoft', 'google') then
    raise exception 'unknown_provider' using errcode = '22023';
  end if;
  v_consumed := auth.token_consume('invite', p_token);
  if v_consumed is null then
    raise exception 'invalid_token' using errcode = '42501';
  end if;
  v_user := (v_consumed ->> 'user_id')::uuid;
  select status into v_status
    from iam.app_user
   where id = v_user and kind = 'external'
     for update;
  if not found then
    raise exception 'external_user_required' using errcode = '42501';
  end if;
  if v_status not in ('invited', 'active') then
    raise exception 'user_inactive' using errcode = '42501';
  end if;
  if exists (
    select 1 from iam.user_identity
     where issuer = p_issuer and subject = p_subject and unlinked_at is null
  ) then
    raise exception 'duplicate_identity_link' using errcode = '23505';
  end if;
  insert into iam.user_identity (
    user_id, provider, issuer, subject, tenant_id, object_id, email_at_link
  ) values (
    v_user, p_provider, p_issuer, p_subject, p_tenant_id, p_object_id,
    case when p_email like '%@%' then lower(p_email) end
  );
  if v_status = 'invited' then
    update iam.app_user
       set status = 'active',
           email_verified_at = coalesce(email_verified_at, now())
     where id = v_user;
    perform auth.log_event('auth.invite.accepted', 'success', v_user, '{}'::jsonb);
  end if;
  perform auth.log_event('auth.identity.linked', 'success', v_user, jsonb_build_object('provider', p_provider, 'issuer', p_issuer));
  return jsonb_build_object('user_id', v_user);
end;
$$;

create function auth.unlink_identity(p_sid uuid, p_identity_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid;
  v_step_up timestamptz;
  v_remaining int;
  v_provider text;
  v_issuer text;
begin
  select user_id,
         coalesce(
           nullif(case when jsonb_typeof(data) = 'array' then data->0->>'stepUpAt' else data->>'stepUpAt' end, ''),
           nullif(case when jsonb_typeof(data) = 'array' then data->0->'auth'->>'stepUpAt' else data->'auth'->>'stepUpAt' end, '')
         )::timestamptz
    into v_user, v_step_up
    from iam.session
   where id = p_sid and revoked_at is null
     and idle_expires_at > now() and expires_at > now();
  if v_user is null then
    raise exception 'session_not_found' using errcode = '42501';
  end if;
  if v_step_up is null or v_step_up < now() - interval '10 minutes' then
    raise exception 'step_up_required' using errcode = 'MMS01';
  end if;
  perform 1 from iam.app_user where id = v_user and kind = 'external' and status = 'active' for update;
  if not found then
    raise exception 'external_user_required' using errcode = '42501';
  end if;
  select provider, issuer into v_provider, v_issuer
    from iam.user_identity
   where id = p_identity_id and user_id = v_user and unlinked_at is null;
  if not found then
    raise exception 'identity_not_found' using errcode = '42501';
  end if;
  select count(*) into v_remaining
    from iam.user_identity i
   where i.user_id = v_user and i.id <> p_identity_id and i.unlinked_at is null;
  if v_remaining = 0 and not exists (
    select 1 from iam.password_credential where user_id = v_user
  ) then
    raise exception 'last_sign_in_method' using errcode = '42501';
  end if;
  update iam.user_identity set unlinked_at = now() where id = p_identity_id;
  perform auth.log_event('auth.identity.unlinked', 'success', v_user, jsonb_build_object('provider', v_provider, 'issuer', v_issuer));
end;
$$;

create function auth.user_identities(p_sid uuid)
returns table(id uuid, provider text, issuer text, email_at_link text, linked_at timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid;
begin
  select s.user_id into v_user
    from iam.session s
   where s.id = p_sid and s.revoked_at is null
     and s.idle_expires_at > now() and s.expires_at > now();
  if v_user is null then
    raise exception 'session_not_found' using errcode = '42501';
  end if;
  return query
    select i.id, i.provider, i.issuer, i.email_at_link, i.linked_at
      from iam.user_identity i
     where i.user_id = v_user
       and i.unlinked_at is null
     order by i.linked_at desc;
end;
$$;

create function auth.log_event(
  p_event_type text,
  p_outcome text,
  p_subject_id uuid,
  p_detail jsonb default '{}'
)
returns void
language sql
security definer
set search_path = ''
as $$
  select private.emit_event(p_event_type, p_outcome, 'user', p_subject_id, null, null, p_detail);
$$;

-- The BFF reads the quarantined bytes over its own storage credential and records what
-- it read. That is the only reason this is a gateway function: the digest must describe
-- the bytes the server actually inspected, never a value the caller supplied.
-- reachable only through the auth_gateway login role.
create function auth.upload_mark_uploaded(
  p_upload_id uuid,
  p_sha256 bytea,
  p_byte_size bigint,
  p_mime_type text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rows integer;
begin
  if p_sha256 is null or octet_length(p_sha256) <> 32 then
    raise exception using errcode = '22023', message = 'invalid_digest';
  end if;
  if p_byte_size is null or p_byte_size <= 0 then
    raise exception using errcode = '22023', message = 'invalid_size';
  end if;

  update core.upload
     set upload_state = 'uploaded',
         sha256 = p_sha256,
         byte_size = p_byte_size,
         mime_type = p_mime_type,
         updated_at = clock_timestamp(),
         updated_by = coalesce(created_by, updated_by)
   where id = p_upload_id
     and upload_state = 'prepared'
     and expires_at > clock_timestamp();

  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception using errcode = '42501', message = 'upload_not_found_or_invalid_state';
  end if;
end;
$$;

revoke all on schema auth from public;
revoke all on all functions in schema auth from public;
grant usage on schema auth to auth_gateway, worker;
grant execute on all functions in schema auth to auth_gateway;

-- ----- source: db/src/auth/50_totp.sql -----

-- Roles a user may choose from (active assignments only). Used by the BFF
-- role chooser; it deliberately does not create a session.
create or replace function auth.user_roles(p_user_id uuid)
returns text[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(array_agg(distinct ra.db_role order by ra.db_role), '{}'::text[])
  from iam.role_assignment ra
  where ra.user_id = p_user_id
    and ra.revoked_at is null
    and ra.valid @> now();
$$;

revoke all on function auth.user_roles(uuid) from public;
grant execute on function auth.user_roles(uuid) to auth_gateway;

-- ---------------------------------------------------------------------------
-- H-09: TOTP second factor for external password users.
--
-- TOTP (RFC 6238) is HMAC over the 30 s time step, and HMAC is the one primitive
-- PostgreSQL cannot do unaided, so this is the only place pgcrypto is used. The
-- shared secret never leaves the database: the BFF submits the six digits and
-- receives a boolean, so a compromised web tier cannot disable its own second
-- factor by reading the secret out of `iam.totp_credential`.
--
-- A correct code is single-use: `last_step` records the counter that was accepted,
-- and any code whose counter is not greater is refused. That defeats replay of a
-- captured code within its window, which is the attack TOTP is weakest against.
-- ---------------------------------------------------------------------------

-- The secret column holds the RFC 4226 key bytes, not the base32 text the user typed
-- into their app. This turns that text back into bytes.
create function auth.base32_decode(p_text text)
returns bytea
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_alphabet constant text := 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  v_clean text;
  v_bits integer := 0;
  v_value integer := 0;
  v_out bytea := ''::bytea;
  v_index integer;
  v_byte integer;
begin
  v_clean := upper(regexp_replace(coalesce(p_text, ''), '[^A-Za-z2-7]', '', 'g'));
  if v_clean = '' then
    raise exception 'invalid_base32' using errcode = '22023';
  end if;
  for v_index in 1..length(v_clean) loop
    v_byte := position(substr(v_clean, v_index, 1) in v_alphabet) - 1;
    if v_byte < 0 then
      raise exception 'invalid_base32' using errcode = '22023';
    end if;
    v_value := (v_value << 5) | v_byte;
    v_bits := v_bits + 5;
    if v_bits >= 8 then
      v_bits := v_bits - 8;
      v_out := v_out || set_byte('\x00'::bytea, 0, (v_value >> v_bits) & 255);
    end if;
  end loop;
  return v_out;
end;
$$;

revoke all on function auth.base32_decode(text) from public;
grant execute on function auth.base32_decode(text) to auth_gateway;

create function auth.totp_verify(p_user_id uuid, p_code text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cred record;
  v_step bigint;
  v_expected text;
  v_ok boolean := false;
  v_offset int;
  v_matched bigint;
begin
  if p_code is null or p_code !~ '^[0-9]{6,8}$' then
    return false;
  end if;

  select c.secret, c.digits, c.period, c.algorithm, c.last_step, c.confirmed_at,
         c.failed_attempts, c.locked_until
    into v_cred
    from iam.totp_credential c
   where c.user_id = p_user_id
   for update;

  if not found then
    return false;
  end if;

  -- Locked out by repeated wrong codes: refuse without spending a comparison.
  if v_cred.locked_until is not null and v_cred.locked_until > now() then
    return false;
  end if;

  -- Lockout window has expired: reset failure counter for a fresh attempt window.
  if v_cred.locked_until is not null and v_cred.locked_until <= now() then
    v_cred.failed_attempts := 0;
    v_cred.locked_until := null;
  end if;

  v_step := floor(extract(epoch from now()) / v_cred.period)::bigint;

  -- One step of drift either way: a phone whose clock lags 20 s would otherwise
  -- fail every code in the last seconds of each window.
  -- NOTE: a plpgsql FOR loop resets its control variable to NULL on exit, so the
  -- matched step is captured in v_matched inside the loop rather than read from
  -- v_offset afterwards. Reading v_offset after the loop silently wrote NULL and
  -- disabled replay protection entirely.
  for v_offset in -1..1 loop
    exit when v_ok;
    if v_cred.last_step is not null and v_step + v_offset <= v_cred.last_step then
      continue;
    end if;
    v_expected := extensions.totp_code(v_cred.secret, v_cred.period, v_step + v_offset,
                                       v_cred.digits, v_cred.algorithm);
    if v_expected = p_code then
      v_ok := true;
      v_matched := v_step + v_offset;
    end if;
  end loop;

  if v_ok then
    update iam.totp_credential
       set last_step = v_matched,
           failed_attempts = 0,
           locked_until = null,
           confirmed_at = coalesce(confirmed_at, now())
     where user_id = p_user_id;
  else
    update iam.totp_credential
       set failed_attempts = v_cred.failed_attempts + 1,
           locked_until = case when v_cred.failed_attempts + 1 >= 5
                               then now() + interval '15 minutes'
                               else null end
     where user_id = p_user_id;
  end if;

  return v_ok;
end;
$$;

create function auth.totp_enrol(
  p_user_id uuid,
  p_secret text,
  p_algorithm text default 'sha1'
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_kind text;
begin
  select kind into v_kind from iam.app_user where id = p_user_id;
  if v_kind is null then
    raise exception 'unknown_user' using errcode = '22023';
  end if;
  -- Only external users get a second factor here; staff are covered by the
  -- identity provider's Conditional Access policy (flow A).
  if v_kind <> 'external' then
    raise exception 'totp_is_external_only' using errcode = '22023';
  end if;
  if p_algorithm not in ('sha1', 'sha256', 'sha512') then
    raise exception 'unsupported_totp_algorithm' using errcode = '22023';
  end if;

  -- Refuse re-enrolment while the credential is actively locked out so an attacker
  -- or misconfigured flow cannot clear a 15-minute TOTP lockout by re-enrolling.
  if exists (
    select 1 from iam.totp_credential c
     where c.user_id = p_user_id
       and c.locked_until is not null
       and c.locked_until > now()
  ) then
    raise exception 'totp_locked' using errcode = '42501';
  end if;

  -- Enrolment is intentionally idempotent-by-replacement: re-enrolling replaces the
  -- secret and clears the replay watermark, which is what "reset my authenticator"
  -- means. `confirmed_at` is set on the first successful verification.
  insert into iam.totp_credential (user_id, secret, algorithm, confirmed_at, last_step, failed_attempts)
  values (p_user_id, auth.base32_decode(p_secret), p_algorithm, null, null, 0)
  on conflict (user_id) do update
    set secret = excluded.secret,
        algorithm = excluded.algorithm,
        confirmed_at = null,
        enrolled_at = now(),
        last_step = null,
        failed_attempts = 0,
        locked_until = null;

  perform private.emit_event(
    'auth.mfa.enrolled', 'success', 'user', p_user_id, null, null,
    jsonb_build_object('algorithm', p_algorithm));
end;
$$;

create function auth.totp_disable(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from iam.totp_credential where user_id = p_user_id;
  if found then
    perform private.emit_event(
      'auth.mfa.disabled', 'success', 'user', p_user_id, null, null, '{}'::jsonb);
  end if;
end;
$$;

-- Whether this user must supply a second factor, and whether they already have
-- one. The BFF asks before showing the code field, so an unenrolled user is sent
-- to enrolment rather than being locked out of their own account.
create function auth.totp_status(p_user_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'required', true,
    'enrolled', coalesce(bool_or(c.confirmed_at is not null), false),
    'locked', coalesce(bool_or(c.locked_until > now()), false)
  )
  from iam.app_user u
  left join iam.totp_credential c on c.user_id = u.id
  where u.id = p_user_id
    and u.kind = 'external'
    and u.status = 'active'
  having count(u.id) > 0
  ;
$$;

revoke all on function auth.totp_verify(uuid, text) from public;
revoke all on function auth.totp_enrol(uuid, text, text) from public;
revoke all on function auth.totp_disable(uuid) from public;
revoke all on function auth.totp_status(uuid) from public;
grant execute on function auth.totp_verify(uuid, text) to auth_gateway;



grant execute on function auth.totp_enrol(uuid, text, text) to auth_gateway;
grant execute on function auth.totp_disable(uuid) to auth_gateway;
grant execute on function auth.totp_status(uuid) to auth_gateway;

-- ---------------------------------------------------------------------------
-- H-10: break-glass access.
--
-- A break-glass account is dormant: it holds no `iam.role_assignment`, so it
-- cannot pass `private.pre_request` and no page beyond the activation form is
-- reachable. Activation creates exactly one global `int_sysadmin` assignment for
-- a bounded window (at most 4 hours) and records why. Expiry needs no sweep: the
-- pre-request gate re-checks `valid @> now()` on every request, so the next request
-- after `valid_until` is refused.
--
-- This is the single documented exception to invariant I7 (`granted_by <> user_id`,
-- enforced by `iam.role_assignment_granted_by_ck`). A classic break-glass account
-- has no colleague who can approve while the incident is on, so the activation is
-- self-granted; the controls that replace the approver are dormancy, physical
-- custody of the keys, alerts to IT security and HO Compliance, and the mandatory
-- post-incident review.
-- ---------------------------------------------------------------------------

-- ----- source: db/src/auth/60_break_glass.sql -----

-- The token claims signAccessToken() adds for an active break-glass window:
-- `src = 'break_glass'` (audit attribution for every action in the window) and
-- `bg = <valid_until epoch seconds>`.
create function auth.break_glass_claims(p_user_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select case
           when b.valid_until is null or b.valid_until <= now() then null
           else jsonb_build_object(
             'src', 'break_glass',
             'bg', floor(extract(epoch from b.valid_until))::bigint
           )
         end
    from iam.break_glass_account b
   where b.user_id = p_user_id
     and b.enabled;
$$;

create function auth.break_glass_activate(
  p_user_id uuid,
  p_reason text,
  p_valid_until timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_label text;
  v_enabled boolean;
  v_now timestamptz;
  v_until timestamptz;
  v_live int;
  v_assignment iam.role_assignment;
  v_existing jsonb;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using
      errcode = '22023',
      detail = jsonb_build_object('event', 'auth.breakglass.failure', 'outcome', 'failure', 'subject_kind', 'user', 'subject_id', p_user_id, 'reason', 'reason_required')::text;
  end if;

  select label, enabled into v_label, v_enabled
    from iam.break_glass_account
   where user_id = p_user_id
     for update;
  if not found then
    raise exception 'not_break_glass_account' using errcode = '42501';
  end if;
  if not v_enabled then
    raise exception 'break_glass_disabled' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'auth.breakglass.denied', 'outcome', 'denied', 'subject_kind', 'user', 'subject_id', p_user_id, 'reason', 'disabled')::text;
  end if;

  -- Already active: report the window instead of stacking a second assignment.
  if exists (
    select 1 from iam.role_assignment a
     where a.user_id = p_user_id
       and a.source = 'break_glass'
       and a.revoked_at is null
       and a.valid && tstzrange(now(), null, '[)')
  ) then
    select coalesce(jsonb_agg(to_jsonb(a) order by a.id), '[]'::jsonb) into v_existing
      from iam.role_assignment a
     where a.user_id = p_user_id
       and a.source = 'break_glass'
       and a.revoked_at is null
       and a.valid && tstzrange(now(), null, '[)');
    return jsonb_build_object(
      'activated', false,
      'reason', 'already_active',
      'assignments', v_existing
    );
  end if;

  -- The window is bounded by the card, whatever the caller asks for.
  v_now := clock_timestamp();
  v_until := least(coalesce(p_valid_until, v_now + interval '4 hours'), v_now + interval '4 hours');
  if v_until <= v_now then
    raise exception 'invalid_validity_window' using errcode = '22023';
  end if;

  -- Exactly one global int_sysadmin assignment while the window is open.
  select count(*) into v_live
    from iam.role_assignment a
   where a.user_id = p_user_id
     and a.db_role = 'int_sysadmin'
     and a.revoked_at is null
     and a.valid @> v_now;
  if v_live > 0 then
    raise exception 'already_holds_sysadmin' using errcode = '23514';
  end if;

  insert into iam.role_assignment (
    user_id, user_kind, db_role, scope_type, scope_unit_id,
    source, position_id, valid, granted_by, grant_reason
  ) values (
    p_user_id, 'internal', 'int_sysadmin', 'global', null,
    'break_glass', null, tstzrange(v_now, v_until, '[)'), p_user_id, btrim(p_reason)
  )
  returning * into v_assignment;

  update iam.break_glass_account
     set activated_at = v_now,
         valid_until = v_until,
         reason = btrim(p_reason)
   where user_id = p_user_id;

  perform private.emit_event(
    'auth.breakglass.activated', 'success', 'user', p_user_id, null, btrim(p_reason),
    jsonb_build_object(
      'label', v_label,
      'assignment_id', v_assignment.id,
      'valid_until', v_until,
      'window_hours', round(extract(epoch from (v_until - v_now)) / 3600, 2)
    )
  );

  -- Immediate alerts, through the existing outbox, so an activation cannot pass
  -- unnoticed even when nobody reads the audit trail.
  insert into core.outbox (kind, payload, status)
  select 'break_glass_alert',
         jsonb_build_object(
           'user_id', p_user_id,
           'label', v_label,
           'reason', btrim(p_reason),
           'valid_until', v_until,
           'audience', audience
         ),
         'pending'
    from unnest(array['it_security', 'ho_compliance']) as audience;

  return jsonb_build_object(
    'activated', true,
    'assignment_id', v_assignment.id,
    'valid_until', v_until
  );
end;
$$;

create function auth.break_glass_deactivate(p_user_id uuid, p_reason text)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count int;
  v_label text;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select label into v_label from iam.break_glass_account where user_id = p_user_id;
  if not found then
    raise exception 'not_break_glass_account' using errcode = '42501';
  end if;

  update iam.role_assignment
     set revoked_at = now(),
         revoked_by = p_user_id,
         revoke_reason = btrim(p_reason),
         valid = case
           when isempty(valid) or lower(valid) >= least(now(), upper(valid)) then 'empty'::tstzrange
           else tstzrange(lower(valid), least(now(), upper(valid)), '[)')
         end
   where user_id = p_user_id
     and source = 'break_glass'
     and revoked_at is null;
  get diagnostics v_count = row_count;

  -- Revoke every live session the account opened, so nothing outlives the window.
  update iam.session
     set revoked_at = now(), revoke_reason = 'break_glass_deactivated'
   where user_id = p_user_id
     and revoked_at is null;

  update iam.break_glass_account
     set activated_at = null,
         valid_until = null,
         reason = null
   where user_id = p_user_id;

  perform private.emit_event(
    'auth.breakglass.deactivated', 'success', 'user', p_user_id, null, btrim(p_reason),
    jsonb_build_object('label', v_label, 'assignments_revoked', v_count)
  );

  return v_count;
end;
$$;

create function auth.break_glass_failure(p_user_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.emit_event(
    'auth.breakglass.failure', 'failure', 'user', p_user_id, null, null,
    jsonb_build_object('reason', coalesce(p_reason, 'unknown')));
end;
$$;

revoke all on function auth.break_glass_claims(uuid) from public;
revoke all on function auth.break_glass_deactivate(uuid, text) from public;
revoke all on function auth.break_glass_failure(uuid, text) from public;
grant execute on function auth.break_glass_claims(uuid) to auth_gateway;
grant execute on function auth.break_glass_deactivate(uuid, text) to auth_gateway;
grant execute on function auth.break_glass_failure(uuid, text) to auth_gateway;

revoke all on function auth.break_glass_activate(uuid, text, timestamptz) from public;
grant execute on function auth.break_glass_activate(uuid, text, timestamptz) to auth_gateway;

-- H-10: the state the break-glass page needs, readable while the account is dormant.
-- This cannot go through PostgREST: a dormant account holds no assignment, so
-- `private.pre_request` refuses every API call, and the account that exists to fix a
-- lockout would be unable to learn that it is dormant. It runs as a definer function
-- granted to the gateway role and reads exactly one row.
create function auth.break_glass_state(p_user_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'label', b.label,
    'enabled', b.enabled,
    'dormant', b.valid_until is null or b.valid_until <= now(),
    'valid_until', b.valid_until,
    'reason', b.reason,
    'last_drill_at', b.last_drill_at,
    -- The drill is the control that keeps the account usable on the day it is needed.
    -- Overdue is computed on read against the 92-day quarterly threshold.
    'drill_overdue', b.last_drill_at is null
      or b.last_drill_at <= now() - interval '92 days'
  )
  from iam.break_glass_account b
  where b.user_id = p_user_id;
$$;

revoke all on function auth.break_glass_state(uuid) from public;
grant execute on function auth.break_glass_state(uuid) to auth_gateway;

-- H-10 / R8.5: the accounts whose drill is overdue. Overdue is evaluated against
-- the explicit 92-day quarterly threshold.
create function auth.break_glass_drill_overdue()
returns table(user_id uuid, label text, last_drill_at timestamptz, days_since_drill int)
language sql
stable
security definer
set search_path = ''
as $$
  select b.user_id,
         b.label,
         b.last_drill_at,
         case
           when b.last_drill_at is null then null
           else floor(extract(epoch from (now() - b.last_drill_at)) / 86400)::int
         end
    from iam.break_glass_account b
   where b.enabled
     and (b.last_drill_at is null or b.last_drill_at <= now() - interval '92 days')
   order by b.last_drill_at nulls first;
$$;

revoke all on function auth.break_glass_drill_overdue() from public;
grant execute on function auth.break_glass_drill_overdue() to auth_gateway, worker;

-- R8.5: Asynchronous cleanup for expired break-glass accounts.
-- Synchronous denial in private.pre_request() immediately denies requests the moment
-- valid_until passes; this function sweeps expired sessions and resets the activation window.
create function auth.break_glass_sweep_expired()
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count int := 0;
  v_rec record;
begin
  for v_rec in
    select user_id, label
      from iam.break_glass_account
     where enabled = true
       and valid_until is not null
       and valid_until <= now()
       for update
  loop
    update iam.session
       set revoked_at = now(),
           revoke_reason = 'break_glass_expired'
     where user_id = v_rec.user_id
       and revoked_at is null;

    update iam.break_glass_account
       set activated_at = null,
           valid_until = null,
           reason = null
     where user_id = v_rec.user_id;

    perform private.emit_event(
      'auth.breakglass.deactivated', 'success', 'user', v_rec.user_id, null,
      'break-glass activation window expired (asynchronous cleanup)',
      jsonb_build_object('label', v_rec.label)
    );

    v_count := v_count + 1;
  end loop;

  return v_count;
end;
$$;

revoke all on function auth.break_glass_sweep_expired() from public;
grant execute on function auth.break_glass_sweep_expired() to auth_gateway, worker;

-- R1.6: record a completed break-glass drill. The emitted audit event is the
-- evidence record (it enters the existing sealed audit pipeline), and
-- last_drill_at drives auth.break_glass_drill_overdue(). Only the gateway may
-- call this; it is not reachable from PostgREST capability roles.
create function auth.break_glass_drill_record(
  p_user_id uuid,
  p_operator text,
  p_outcome text,
  p_evidence jsonb default '{}'::jsonb
)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_at timestamptz := clock_timestamp();
  v_label text;
begin
  if p_operator is null or btrim(p_operator) = '' then
    raise exception 'operator_required' using errcode = '22023';
  end if;
  if p_outcome not in ('passed', 'failed') then
    raise exception 'invalid_drill_outcome' using errcode = '22023';
  end if;

  update iam.break_glass_account
     set last_drill_at = case when p_outcome = 'passed' then v_at else last_drill_at end
   where user_id = p_user_id
     and enabled
  returning label into v_label;

  if not found then
    raise exception 'break_glass_account_not_found' using errcode = 'P0002';
  end if;

  perform private.emit_event(
    'auth.breakglass.drill_recorded', 'success', 'break_glass_account', p_user_id, null, null,
    jsonb_build_object(
      'operator', btrim(p_operator),
      'outcome', p_outcome,
      'label', v_label,
      'performed_at', v_at,
      'evidence', coalesce(p_evidence, '{}'::jsonb)
    )
  );

  return v_at;
end;
$$;

revoke all on function auth.break_glass_drill_record(uuid, text, text, jsonb) from public;
grant execute on function auth.break_glass_drill_record(uuid, text, text, jsonb) to auth_gateway;
