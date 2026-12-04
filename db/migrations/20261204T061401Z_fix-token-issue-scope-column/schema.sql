-- ===== schema: auth  (pgschema 1.14.1) =====

set local search_path = auth;

CREATE OR REPLACE FUNCTION token_issue(
    p_target_user uuid,
    p_purpose text,
    p_by_sid uuid
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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
  if v_actor <> p_target_user and v_actor_role not in ('int_coordinator', 'int_sysadmin') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  if v_actor <> p_target_user and v_actor_role = 'int_coordinator' then
    if not (
      v_target.created_by = v_actor
      or exists (
        select 1 from iam.role_assignment a
         where a.user_id = v_actor
           and a.db_role = v_actor_role
           and a.revoked_at is null
           and a.valid @> now()
      )
      or exists (
        select 1
          from iam.org_membership m
          join party.organization o on o.id = m.org_id
          join iam.role_assignment a
            on a.user_id = v_actor
           and a.db_role = v_actor_role
           and a.revoked_at is null
           and a.valid @> now()
           and a.scope_unit_id = o.responsible_office_unit_id
         where m.user_id = p_target_user
           and m.revoked_at is null
           and m.valid @> now()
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
