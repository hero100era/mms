create function api.create_external_user(
  p_email text,
  p_display_name text,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
  v_token text;
  v_expires timestamptz;
begin
  if private.is_sysadmin() then
    null;
  else
    perform private.assert_authority('iam.external_user.create');
  end if;

  perform private.set_change_context(p_reason);

  if p_email is null or btrim(p_email) = '' or p_email not like '%@%' or p_email like '% %' then
    raise exception 'invalid_email' using errcode = '22023';
  end if;

  if p_display_name is null or btrim(p_display_name) = '' then
    raise exception 'display_name_required' using errcode = '22023';
  end if;

  p_email := lower(btrim(p_email));
  p_display_name := btrim(p_display_name);

  if exists (
    select 1 from iam.app_user
     where email = p_email and kind = 'external' and status <> 'deactivated'
  ) then
    raise exception 'email_already_registered' using errcode = '23505';
  end if;

  insert into iam.app_user (kind, email, display_name, status, created_by)
  values ('external', p_email, p_display_name, 'invited', private.uid())
  returning id into v_user_id;

  v_token := encode(sha256(convert_to(
    gen_random_uuid()::text || gen_random_uuid()::text || clock_timestamp()::text, 'UTF8'
  )), 'hex');
  v_expires := now() + interval '72 hours';

  insert into iam.one_time_token (user_id, purpose, token_hash, expires_at, created_by)
  values (v_user_id, 'invite', sha256(convert_to(v_token, 'UTF8')), v_expires, private.uid());

  insert into core.outbox (kind, payload, status, enqueued_by)
  values (
    'invite_email',
    jsonb_build_object(
      'user_id', v_user_id,
      'email', lower(p_email),
      'display_name', p_display_name,
      'token', v_token
    ),
    'pending',
    private.uid()
  );

  perform private.emit_event(
    'auth.user.created', 'success', 'app_user', v_user_id, null, p_reason,
    jsonb_build_object('email', lower(p_email), 'kind', 'external')
  );

  if not private.is_sysadmin() then
    perform private.assert_authority('iam.external_user.create');
  end if;
  perform private.set_change_context(p_reason);
  perform private.emit_event(
    'auth.invite.created', 'success', 'app_user', v_user_id, null, p_reason,
    jsonb_build_object('expires_at', v_expires)
  );

  return v_user_id;
end;
$$;

create function api.invite_external_user(
  p_user_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user iam.app_user;
  v_token text;
  v_expires timestamptz;
begin
  if private.is_sysadmin() then
    null;
  else
    perform private.assert_authority('iam.external_user.create');
  end if;

  perform private.set_change_context(p_reason);

  -- R2.5: lock the subject user before changing membership/identity state.
  select * into v_user from iam.app_user where id = p_user_id and kind = 'external' for update;
  if not found then
    raise exception 'external_user_not_found';
  end if;
  if not private.is_sysadmin() then
    if not (
      coalesce((select s.is_global from private.my_scope() s), false)
      or v_user.created_by = private.uid()
      or exists (
        select 1
          from iam.org_membership m
          join party.organization o on o.id = m.org_id
         where m.user_id = v_user.id
           and m.revoked_at is null
           and m.valid @> now()
           and (
             o.responsible_office_unit_id = any (private.my_units())
             or o.responsible_office_unit_id = any (private.my_offices())
           )
      )
    ) then
      perform private.emit_event(
        'authz.denied.out_of_scope', 'denied', 'app_user', p_user_id, null, null,
        jsonb_build_object('role', private.caller_role()));
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;
  if v_user.status = 'deactivated' then
    raise exception 'user_deactivated';
  end if;
  if v_user.status <> 'invited' then
    raise exception 'user_already_active_or_not_invited' using errcode = '42501';
  end if;

  v_token := encode(sha256(convert_to(
    gen_random_uuid()::text || gen_random_uuid()::text || clock_timestamp()::text, 'UTF8'
  )), 'hex');
  v_expires := now() + interval '72 hours';

  update iam.one_time_token
     set expires_at = now()
   where user_id = p_user_id
     and purpose = 'invite'
     and used_at is null
     and expires_at > now();

  insert into iam.one_time_token (user_id, purpose, token_hash, expires_at, created_by)
  values (p_user_id, 'invite', sha256(convert_to(v_token, 'UTF8')), v_expires, private.uid());

  insert into core.outbox (kind, payload, status, enqueued_by)
  values (
    'invite_email',
    jsonb_build_object(
      'user_id', p_user_id,
      'email', v_user.email,
      'display_name', v_user.display_name,
      'token', v_token
    ),
    'pending',
    private.uid()
  );

  perform private.emit_event(
    'auth.invite.created', 'success', 'app_user', p_user_id, null, p_reason,
    jsonb_build_object('expires_at', v_expires)
  );
end;
$$;

create function api.external_users()
returns table(id uuid, email text, display_name text, status text, created_at timestamptz, email_verified_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select u.id, u.email, u.display_name, u.status, u.created_at, u.email_verified_at
    from iam.app_user u
   where u.kind = 'external'
     and (
       private.caller_role() in ('mms_owner', 'migrator', 'postgres')
       or private.caller_role() = 'int_sysadmin'
       or (
         private.caller_role() = 'int_coordinator'
         and (
           u.created_by = private.uid()
           or exists (
             select 1
               from iam.org_membership m
               join party.organization o on o.id = m.org_id
              where m.user_id = u.id
                and m.revoked_at is null
                and m.valid @> now()
                and (
                  coalesce((select s.is_global from private.my_scope() s), false)
                  or o.responsible_office_unit_id = any (private.my_units())
                  or o.responsible_office_unit_id = any (private.my_offices())
                )
           )
         )
       )
     )
   order by u.created_at desc;
$$;

create function api.my_identities()
returns table(id uuid, provider text, issuer text, email_at_link text, linked_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select i.id, i.provider, i.issuer, i.email_at_link, i.linked_at
    from iam.user_identity i
   where i.user_id = private.uid()
     and i.unlinked_at is null
   order by i.linked_at desc;
$$;

revoke all on function api.create_external_user(text, text, text) from public;
revoke all on function api.invite_external_user(uuid, text) from public;
revoke all on function api.external_users() from public;
revoke all on function api.my_identities() from public;

grant execute on function api.create_external_user(text, text, text) to int_coordinator, int_sysadmin;
grant execute on function api.invite_external_user(uuid, text) to int_coordinator, int_sysadmin;
grant execute on function api.external_users() to int_coordinator, int_sysadmin;
grant execute on function api.my_identities() to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function api.my_profile()
returns table(id uuid, email text, display_name text, kind text, status text, created_at timestamptz, email_verified_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select u.id, u.email, u.display_name, u.kind, u.status, u.created_at, u.email_verified_at
    from iam.app_user u
   where u.id = private.uid();
$$;

create function api.my_sessions()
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
language sql
stable
security definer
set search_path = ''
as $$
  select s.id, s.active_role, s.auth_method, s.created_at, s.last_seen_at,
         s.idle_expires_at, s.expires_at, s.client_ip, s.user_agent,
         (s.id = nullif(private.claim('sid'), '')::uuid) as is_current
    from iam.session s
   where s.user_id = private.uid()
     and s.revoked_at is null
     and s.idle_expires_at > now()
     and s.expires_at > now()
   order by s.last_seen_at desc;
$$;

create function api.revoke_my_session(p_session_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := private.uid();
begin
  if v_user_id is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;

  update iam.session
     set revoked_at = now(), revoke_reason = 'user_revoked'
   where id = p_session_id
     and user_id = v_user_id
     and revoked_at is null;

  if not found then
    raise exception 'session_not_found_or_revoked' using errcode = '42501';
  end if;

  perform private.emit_event(
    'auth.session.revoked', 'success', 'app_user', v_user_id, null, 'user_revoked',
    jsonb_build_object('session_id', p_session_id)
  );
end;
$$;

create function api.revoke_all_my_sessions(p_keep_current boolean default false)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := private.uid();
  v_current_sid uuid := nullif(private.claim('sid'), '')::uuid;
begin
  if v_user_id is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;

  update iam.session
     set revoked_at = now(), revoke_reason = case when p_keep_current then 'revoke_others' else 'logout_all' end
   where user_id = v_user_id
     and revoked_at is null
     and (not p_keep_current or id <> v_current_sid);

  perform private.emit_event(
    'auth.session.revoked', 'success', 'app_user', v_user_id, null,
    case when p_keep_current then 'revoke_others' else 'logout_all' end,
    jsonb_build_object('revoked_all', true, 'kept_current', p_keep_current)
  );
end;
$$;

revoke all on function api.my_profile() from public;
revoke all on function api.my_sessions() from public;
revoke all on function api.revoke_my_session(uuid) from public;
revoke all on function api.revoke_all_my_sessions(boolean) from public;

grant execute on function api.my_profile() to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function api.my_sessions() to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function api.revoke_my_session(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function api.revoke_all_my_sessions(boolean) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
