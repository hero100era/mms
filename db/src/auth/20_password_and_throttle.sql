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
