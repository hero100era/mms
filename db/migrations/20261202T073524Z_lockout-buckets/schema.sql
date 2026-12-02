-- ===== schema: auth  (pgschema 1.14.1) =====

set local search_path = auth;

CREATE OR REPLACE FUNCTION is_throttled(
    p_login_name text,
    p_ip inet,
    p_window interval DEFAULT '00:15:00'::interval,
    p_max_attempts integer DEFAULT 5
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  with account as (
    select count(*) as n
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
       )
  ), address as (
    select count(*) as n
      from iam.login_attempt a
     where a.at > now() - p_window
       and a.outcome = 'failure'
       and coalesce(a.reason, '') <> 'throttled'
       and a.client_ip = p_ip
  )
  select (select n from account) >= p_max_attempts
      or (select n from address) >= p_max_attempts;
$$;

CREATE OR REPLACE FUNCTION record_attempt(
    p_login_name text,
    p_ip inet,
    p_outcome text,
    p_reason text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user_id uuid;
  v_count int;
begin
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

    if v_count = 5 then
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
