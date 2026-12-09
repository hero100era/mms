-- API surface for company external users, single org_admin governance,
-- and maritime contact directory (ADR-0036).

create function api.my_contact()
returns table(
  user_id uuid,
  email text,
  display_name text,
  kind text,
  status text,
  preferred_locale text,
  salutation text,
  mobile_phone text,
  alternate_phone text,
  timezone text,
  mailing_address_line_1 text,
  mailing_address_line_2 text,
  mailing_city text,
  mailing_state_province text,
  mailing_postal_code text,
  mailing_country_code varchar(3)
)
language sql
stable
security definer
set search_path = ''
as $$
  select u.id as user_id,
         u.email,
         u.display_name,
         u.kind,
         u.status,
         u.preferred_locale,
         c.salutation,
         c.mobile_phone,
         c.alternate_phone,
         coalesce(c.timezone, 'UTC') as timezone,
         c.mailing_address_line_1,
         c.mailing_address_line_2,
         c.mailing_city,
         c.mailing_state_province,
         c.mailing_postal_code,
         c.mailing_country_code
    from iam.app_user u
    left join iam.user_contact c on c.user_id = u.id
   where u.id = private.uid();
$$;

create function api.my_contact_update(
  p_display_name text default null,
  p_preferred_locale text default null,
  p_salutation text default null,
  p_mobile_phone text default null,
  p_alternate_phone text default null,
  p_timezone text default 'UTC',
  p_mailing_address_line_1 text default null,
  p_mailing_address_line_2 text default null,
  p_mailing_city text default null,
  p_mailing_state_province text default null,
  p_mailing_postal_code text default null,
  p_mailing_country_code text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.uid();
  v_user iam.app_user;
  v_display_name text;
  v_locale text;
  v_salutation text := left(nullif(btrim(p_salutation), ''), 30);
  v_mobile text := left(nullif(btrim(p_mobile_phone), ''), 40);
  v_alt text := left(nullif(btrim(p_alternate_phone), ''), 40);
  v_tz text := coalesce(left(nullif(btrim(p_timezone), ''), 64), 'UTC');
  v_line1 text := left(nullif(btrim(p_mailing_address_line_1), ''), 200);
  v_line2 text := left(nullif(btrim(p_mailing_address_line_2), ''), 200);
  v_city text := left(nullif(btrim(p_mailing_city), ''), 120);
  v_state text := left(nullif(btrim(p_mailing_state_province), ''), 120);
  v_postal text := left(nullif(btrim(p_mailing_postal_code), ''), 40);
  v_country varchar(3) := nullif(upper(btrim(p_mailing_country_code)), '')::varchar(3);
begin
  if v_uid is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;

  select * into v_user from iam.app_user where id = v_uid for update;
  if not found then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;
  if v_user.kind <> 'external' then
    raise exception 'external_user_required' using errcode = '42501';
  end if;

  v_display_name := coalesce(nullif(left(btrim(p_display_name), 100), ''), v_user.display_name);
  v_locale := coalesce(nullif(lower(btrim(p_preferred_locale)), ''), v_user.preferred_locale);
  if v_locale not in ('en', 'zh') then
    raise exception 'invalid_locale' using errcode = '22023';
  end if;

  if v_country is not null and not exists (
    select 1 from core.flag where code = v_country and is_active is true
  ) then
    raise exception 'country_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context('Updated personal contact profile');

  update iam.app_user
     set display_name = v_display_name,
         preferred_locale = v_locale,
         updated_by = v_uid
   where id = v_uid;

  insert into iam.user_contact (
    user_id, user_kind, salutation, mobile_phone, alternate_phone, timezone,
    mailing_address_line_1, mailing_address_line_2, mailing_city,
    mailing_state_province, mailing_postal_code, mailing_country_code,
    created_by, updated_by
  ) values (
    v_uid, 'external', v_salutation, v_mobile, v_alt, v_tz,
    v_line1, v_line2, v_city, v_state, v_postal, v_country,
    v_uid, v_uid
  )
  on conflict (user_id) do update
    set salutation = excluded.salutation,
        mobile_phone = excluded.mobile_phone,
        alternate_phone = excluded.alternate_phone,
        timezone = excluded.timezone,
        mailing_address_line_1 = excluded.mailing_address_line_1,
        mailing_address_line_2 = excluded.mailing_address_line_2,
        mailing_city = excluded.mailing_city,
        mailing_state_province = excluded.mailing_state_province,
        mailing_postal_code = excluded.mailing_postal_code,
        mailing_country_code = excluded.mailing_country_code,
        updated_by = v_uid;

  perform private.emit_event(
    'auth.user_contact.updated', 'success', 'app_user', v_uid, null, 'Updated personal contact profile',
    jsonb_build_object('timezone', v_tz, 'preferred_locale', v_locale)
  );
end;
$$;

create function api.my_organizations()
returns table(
  org_id uuid,
  org_name text,
  org_type text,
  status text,
  member_role text,
  maritime_designation text,
  is_primary_contact boolean,
  responsible_office_unit_id uuid,
  responsible_office_unit_name text
)
language sql
stable
security definer
set search_path = ''
as $$
  select o.id as org_id,
         o.name as org_name,
         o.org_type,
         o.status,
         m.member_role,
         m.maritime_designation,
         m.is_primary_contact,
         o.responsible_office_unit_id,
         private.org_unit_name(o.responsible_office_unit_id) as responsible_office_unit_name
    from iam.org_membership m
    join party.organization o on o.id = m.org_id
   where m.user_id = private.uid()
     and m.revoked_at is null
     and m.valid @> now()
     and o.status = 'active'
   order by
     case m.member_role when 'org_admin' then 0 when 'requester' then 1 else 2 end,
     o.name asc;
$$;

create function api.org_members(p_org_id uuid)
returns table(
  membership_id uuid,
  org_id uuid,
  user_id uuid,
  display_name text,
  login_email text,
  user_status text,
  email_verified_at timestamptz,
  member_role text,
  maritime_designation text,
  job_title text,
  department text,
  work_email text,
  work_phone text,
  emergency_phone_24h text,
  office_address_id uuid,
  based_port_code text,
  is_primary_contact boolean,
  notify_survey_updates boolean,
  notify_certificate_alerts boolean,
  notify_billing boolean,
  authorization_ref text,
  salutation text,
  mobile_phone text,
  alternate_phone text,
  timezone text,
  granted_at timestamptz,
  granted_by uuid
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_org party.organization;
begin
  select * into v_org from party.organization where id = p_org_id;
  if not found then
    raise exception 'organization_not_found' using errcode = 'P0002';
  end if;

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_org_ids())) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  elsif v_role in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor') then
    if not exists (select 1 from private.my_scope() where is_global) then
      if v_org.responsible_office_unit_id is null
         or not (
           v_org.responsible_office_unit_id = any (private.my_units())
           or v_org.responsible_office_unit_id = any (private.my_offices())
         ) then
        raise exception 'out_of_scope' using errcode = '42501';
      end if;
    end if;
  elsif v_role in ('int_compliance', 'int_sysadmin') then
    null;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  return query
  select m.id as membership_id,
         m.org_id,
         m.user_id,
         u.display_name,
         u.email as login_email,
         u.status as user_status,
         u.email_verified_at,
         m.member_role,
         m.maritime_designation,
         m.job_title,
         m.department,
         m.work_email,
         m.work_phone,
         m.emergency_phone_24h,
         m.office_address_id,
         m.based_port_code,
         m.is_primary_contact,
         m.notify_survey_updates,
         m.notify_certificate_alerts,
         m.notify_billing,
         m.authorization_ref,
         c.salutation,
         -- Anti-enumeration: suppress user-owned mobile/alt phone until the user activates their account
         case when u.status = 'active' or v_role <> 'ext_user' then c.mobile_phone else null end as mobile_phone,
         case when u.status = 'active' or v_role <> 'ext_user' then c.alternate_phone else null end as alternate_phone,
         coalesce(c.timezone, 'UTC') as timezone,
         lower(m.valid) as granted_at,
         m.granted_by
    from iam.org_membership m
    join iam.app_user u on u.id = m.user_id
    left join iam.user_contact c on c.user_id = u.id
   where m.org_id = p_org_id
     and m.revoked_at is null
     and m.valid @> now()
   order by
     case m.member_role when 'org_admin' then 0 when 'requester' then 1 else 2 end,
     m.is_primary_contact desc,
     u.display_name asc;
end;
$$;

create function api.external_user_memberships(p_user_id uuid default null)
returns table(
  membership_id uuid,
  user_id uuid,
  org_id uuid,
  org_name text,
  member_role text,
  maritime_designation text,
  is_primary_contact boolean,
  granted_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
begin
  if v_role not in ('int_coordinator', 'int_manager', 'int_compliance', 'int_sysadmin') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  return query
  select m.id as membership_id,
         m.user_id,
         m.org_id,
         o.name as org_name,
         m.member_role,
         m.maritime_designation,
         m.is_primary_contact,
         lower(m.valid) as granted_at
    from iam.org_membership m
    join party.organization o on o.id = m.org_id
   where m.revoked_at is null
     and m.valid @> now()
     and (p_user_id is null or m.user_id = p_user_id)
     and (
       v_role in ('int_compliance', 'int_sysadmin')
       or coalesce((select s.is_global from private.my_scope() s), false)
       or o.responsible_office_unit_id = any (private.my_units())
       or o.responsible_office_unit_id = any (private.my_offices())
     )
   order by o.name asc;
end;
$$;

create function api.org_member_invite(
  p_org_id uuid,
  p_email text,
  p_display_name text,
  p_member_role text,
  p_maritime_designation text default 'general',
  p_job_title text default null,
  p_department text default null,
  p_work_email text default null,
  p_work_phone text default null,
  p_emergency_phone_24h text default null,
  p_mobile_phone text default null,
  p_salutation text default null,
  p_timezone text default 'UTC',
  p_office_address_id uuid default null,
  p_based_port_code text default null,
  p_is_primary_contact boolean default false,
  p_notify_survey_updates boolean default true,
  p_notify_certificate_alerts boolean default true,
  p_notify_billing boolean default false,
  p_authorization_ref text default null,
  p_reason text default 'Added organization external user'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_org party.organization;
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_display_name text := left(btrim(coalesce(p_display_name, '')), 100);
  v_member_role text := lower(btrim(coalesce(p_member_role, '')));
  v_designation text := coalesce(nullif(lower(btrim(p_maritime_designation)), ''), 'general');
  v_work_email text := nullif(lower(btrim(p_work_email)), '');
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Added organization external user');
  v_user iam.app_user;
  v_user_id uuid;
  v_membership_id uuid;
  v_token text;
  v_expires timestamptz;
begin
  select * into v_org from party.organization where id = p_org_id and status = 'active' for update;
  if not found then
    raise exception 'organization_not_found' using errcode = 'P0002';
  end if;

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_admin_org_ids())) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
    if v_member_role = 'org_admin' then
      raise exception 'org_admin_cannot_self_grant_admin' using errcode = '42501';
    end if;
  elsif v_role = 'int_coordinator' then
    perform private.assert_authority('iam.external_user.create');
    perform private.assert_in_scope(v_org.responsible_office_unit_id);
  elsif v_role = 'int_sysadmin' then
    null;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if v_email = '' or v_email not like '%@%' or v_email like '% %' then
    raise exception 'invalid_email' using errcode = '22023';
  end if;
  if v_work_email is not null and (v_work_email not like '%@%' or v_work_email like '% %') then
    raise exception 'invalid_work_email' using errcode = '22023';
  end if;
  if v_display_name = '' then
    raise exception 'display_name_required' using errcode = '22023';
  end if;
  if v_member_role not in ('org_admin', 'requester', 'viewer') then
    raise exception 'invalid_member_role' using errcode = '22023';
  end if;
  if v_designation not in (
    'dpa', 'alternate_dpa', 'cso',
    'technical_superintendent', 'marine_superintendent',
    'fleet_manager', 'port_agent', 'crew_mlc_manager',
    'finance_billing', 'authorized_signatory', 'general'
  ) then
    raise exception 'invalid_maritime_designation' using errcode = '22023';
  end if;

  if p_office_address_id is not null and not exists (
    select 1 from party.organization_address a
     where a.id = p_office_address_id
       and a.org_id = p_org_id
       and a.valid @> now()
  ) then
    raise exception 'organization_address_not_found' using errcode = 'P0002';
  end if;

  if v_member_role = 'org_admin' and exists (
    select 1 from iam.org_membership m
     where m.org_id = p_org_id
       and m.member_role = 'org_admin'
       and m.revoked_at is null
       and m.valid @> now()
  ) then
    raise exception 'org_admin_already_exists' using errcode = '23505';
  end if;

  perform private.set_change_context(v_reason, p_org_id);

  select * into v_user
    from iam.app_user
   where email = v_email
     and kind = 'external'
     and status <> 'deactivated'
   for update;

  if not found then
    insert into iam.app_user (kind, email, display_name, status, created_by)
    values ('external', v_email, v_display_name, 'invited', private.uid())
    returning id into v_user_id;

    insert into iam.user_contact (
      user_id, user_kind, salutation, mobile_phone, timezone, created_by, updated_by
    ) values (
      v_user_id,
      'external',
      left(nullif(btrim(p_salutation), ''), 30),
      left(nullif(btrim(p_mobile_phone), ''), 40),
      coalesce(left(nullif(btrim(p_timezone), ''), 64), 'UTC'),
      private.uid(),
      private.uid()
    );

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
        'email', v_email,
        'display_name', v_display_name,
        'org_id', p_org_id,
        'org_name', v_org.name,
        'token', v_token
      ),
      'pending',
      private.uid()
    );

    perform private.emit_event(
      'auth.user.created', 'success', 'app_user', v_user_id, v_org.responsible_office_unit_id, v_reason,
      jsonb_build_object('email', v_email, 'kind', 'external', 'org_id', p_org_id)
    );
    perform private.emit_event(
      'auth.invite.created', 'success', 'app_user', v_user_id, v_org.responsible_office_unit_id, v_reason,
      jsonb_build_object('expires_at', v_expires, 'org_id', p_org_id)
    );
  else
    v_user_id := v_user.id;
    if exists (
      select 1 from iam.org_membership m
       where m.user_id = v_user_id
         and m.org_id = p_org_id
         and m.revoked_at is null
         and m.valid @> now()
    ) then
      raise exception 'membership_already_exists' using errcode = '23505';
    end if;

    insert into core.outbox (kind, payload, status, enqueued_by)
    values (
      'company_membership_notice',
      jsonb_build_object(
        'user_id', v_user_id,
        'email', v_user.email,
        'display_name', v_user.display_name,
        'org_id', p_org_id,
        'org_name', v_org.name,
        'member_role', v_member_role
      ),
      'pending',
      private.uid()
    );
  end if;

  if coalesce(p_is_primary_contact, false) then
    update iam.org_membership
       set is_primary_contact = false
     where org_id = p_org_id
       and is_primary_contact is true
       and revoked_at is null;
  end if;

  insert into iam.org_membership (
    user_id, user_kind, org_id, member_role, maritime_designation,
    job_title, department, work_email, work_phone, emergency_phone_24h,
    office_address_id, based_port_code, is_primary_contact,
    notify_survey_updates, notify_certificate_alerts, notify_billing,
    authorization_ref, granted_by
  ) values (
    v_user_id,
    'external',
    p_org_id,
    v_member_role,
    v_designation,
    left(nullif(btrim(p_job_title), ''), 120),
    left(nullif(btrim(p_department), ''), 120),
    v_work_email,
    left(nullif(btrim(p_work_phone), ''), 40),
    left(nullif(btrim(p_emergency_phone_24h), ''), 40),
    p_office_address_id,
    left(nullif(upper(btrim(p_based_port_code)), ''), 10),
    coalesce(p_is_primary_contact, false),
    coalesce(p_notify_survey_updates, true),
    coalesce(p_notify_certificate_alerts, true),
    coalesce(p_notify_billing, false),
    left(nullif(btrim(p_authorization_ref), ''), 120),
    private.uid()
  ) returning id into v_membership_id;

  perform private.emit_event(
    'auth.membership.granted',
    'success',
    'org_membership',
    v_membership_id,
    v_org.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'user_id', v_user_id,
      'org_id', p_org_id,
      'member_role', v_member_role,
      'maritime_designation', v_designation
    )
  );

  return v_membership_id;
end;
$$;

create function api.org_member_update(
  p_membership_id uuid,
  p_member_role text default null,
  p_maritime_designation text default null,
  p_job_title text default null,
  p_department text default null,
  p_work_email text default null,
  p_work_phone text default null,
  p_emergency_phone_24h text default null,
  p_office_address_id uuid default null,
  p_based_port_code text default null,
  p_is_primary_contact boolean default null,
  p_notify_survey_updates boolean default null,
  p_notify_certificate_alerts boolean default null,
  p_notify_billing boolean default null,
  p_authorization_ref text default null,
  p_reason text default 'Updated company member details'
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_mem iam.org_membership;
  v_org party.organization;
  v_new_role text;
  v_new_designation text;
  v_work_email text;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Updated company member details');
begin
  select * into v_mem
    from iam.org_membership
   where id = p_membership_id
     and revoked_at is null
     and valid @> now()
   for update;
  if not found then
    raise exception 'membership_not_found_or_revoked' using errcode = 'P0002';
  end if;

  select * into v_org from party.organization where id = v_mem.org_id for update;

  if v_role = 'ext_user' then
    if not (v_mem.org_id = any (private.my_admin_org_ids())) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif v_role = 'int_coordinator' then
    perform private.assert_authority('iam.external_user.create');
    perform private.assert_in_scope(v_org.responsible_office_unit_id);
  elsif v_role = 'int_sysadmin' then
    null;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  v_new_role := coalesce(nullif(lower(btrim(p_member_role)), ''), v_mem.member_role);
  if v_new_role not in ('org_admin', 'requester', 'viewer') then
    raise exception 'invalid_member_role' using errcode = '22023';
  end if;
  if v_new_role is distinct from v_mem.member_role then
    if v_mem.member_role = 'org_admin' or v_new_role = 'org_admin' then
      raise exception 'use_org_admin_transfer' using errcode = '42501';
    end if;
  end if;

  v_new_designation := coalesce(nullif(lower(btrim(p_maritime_designation)), ''), v_mem.maritime_designation);
  if v_new_designation not in (
    'dpa', 'alternate_dpa', 'cso',
    'technical_superintendent', 'marine_superintendent',
    'fleet_manager', 'port_agent', 'crew_mlc_manager',
    'finance_billing', 'authorized_signatory', 'general'
  ) then
    raise exception 'invalid_maritime_designation' using errcode = '22023';
  end if;

  v_work_email := case
    when p_work_email is null then v_mem.work_email
    else nullif(lower(btrim(p_work_email)), '')
  end;
  if v_work_email is not null and (v_work_email not like '%@%' or v_work_email like '% %') then
    raise exception 'invalid_work_email' using errcode = '22023';
  end if;

  if p_office_address_id is not null and not exists (
    select 1 from party.organization_address a
     where a.id = p_office_address_id
       and a.org_id = v_mem.org_id
       and a.valid @> now()
  ) then
    raise exception 'organization_address_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context(v_reason, v_mem.org_id);

  if coalesce(p_is_primary_contact, false) then
    update iam.org_membership
       set is_primary_contact = false
     where org_id = v_mem.org_id
       and is_primary_contact is true
       and revoked_at is null
       and id <> p_membership_id;
  end if;

  update iam.org_membership
     set member_role = v_new_role,
         maritime_designation = v_new_designation,
         job_title = case when p_job_title is null then job_title else left(nullif(btrim(p_job_title), ''), 120) end,
         department = case when p_department is null then department else left(nullif(btrim(p_department), ''), 120) end,
         work_email = v_work_email,
         work_phone = case when p_work_phone is null then work_phone else left(nullif(btrim(p_work_phone), ''), 40) end,
         emergency_phone_24h = case when p_emergency_phone_24h is null then emergency_phone_24h else left(nullif(btrim(p_emergency_phone_24h), ''), 40) end,
         office_address_id = p_office_address_id,
         based_port_code = case when p_based_port_code is null then based_port_code else left(nullif(upper(btrim(p_based_port_code)), ''), 10) end,
         is_primary_contact = coalesce(p_is_primary_contact, is_primary_contact),
         notify_survey_updates = coalesce(p_notify_survey_updates, notify_survey_updates),
         notify_certificate_alerts = coalesce(p_notify_certificate_alerts, notify_certificate_alerts),
         notify_billing = coalesce(p_notify_billing, notify_billing),
         authorization_ref = case when p_authorization_ref is null then authorization_ref else left(nullif(btrim(p_authorization_ref), ''), 120) end
   where id = p_membership_id;

  perform private.emit_event(
    'auth.membership.updated',
    'success',
    'org_membership',
    p_membership_id,
    v_org.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'user_id', v_mem.user_id,
      'org_id', v_mem.org_id,
      'member_role', v_new_role,
      'maritime_designation', v_new_designation
    )
  );
end;
$$;

create function api.org_member_revoke(
  p_membership_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_mem iam.org_membership;
  v_org party.organization;
begin
  select * into v_mem from iam.org_membership where id = p_membership_id and revoked_at is null for update;
  if not found then
    raise exception 'membership_not_found_or_revoked' using errcode = 'P0002';
  end if;

  select * into v_org from party.organization where id = v_mem.org_id for update;

  if v_role = 'ext_user' then
    if not (v_mem.org_id = any (private.my_admin_org_ids())) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
    if v_mem.user_id = private.uid() or v_mem.member_role = 'org_admin' then
      raise exception 'cannot_revoke_own_org_admin' using errcode = '42501';
    end if;
  elsif v_role = 'int_coordinator' then
    perform private.assert_authority('iam.external_user.create');
    perform private.assert_in_scope(v_org.responsible_office_unit_id);
  elsif v_role = 'int_sysadmin' then
    null;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  perform private.set_change_context(p_reason, v_mem.org_id);

  update iam.org_membership
     set revoked_at = now(),
         revoked_by = private.uid(),
         is_primary_contact = false
   where id = p_membership_id;

  perform private.emit_event(
    'auth.membership.revoked',
    'success',
    'org_membership',
    p_membership_id,
    v_org.responsible_office_unit_id,
    p_reason,
    jsonb_build_object(
      'user_id', v_mem.user_id,
      'org_id', v_mem.org_id,
      'member_role', v_mem.member_role
    )
  );
end;
$$;

create function api.org_admin_transfer(
  p_org_id uuid,
  p_new_admin_user_id uuid,
  p_keep_previous_as_requester boolean default true,
  p_authorization_ref text default null,
  p_reason text default 'Transferred company org_admin'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_org party.organization;
  v_target_user iam.app_user;
  v_old_admin iam.org_membership;
  v_existing_target iam.org_membership;
  v_new_admin_id uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Transferred company org_admin');
  v_auth_ref text := left(nullif(btrim(p_authorization_ref), ''), 120);
begin
  select * into v_org from party.organization where id = p_org_id and status = 'active' for update;
  if not found then
    raise exception 'organization_not_found' using errcode = 'P0002';
  end if;

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_admin_org_ids())) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif v_role = 'int_coordinator' then
    perform private.assert_authority('iam.external_user.create');
    perform private.assert_in_scope(v_org.responsible_office_unit_id);
  elsif v_role = 'int_sysadmin' then
    null;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_target_user
    from iam.app_user
   where id = p_new_admin_user_id
     and kind = 'external'
     and status in ('active', 'invited')
   for update;
  if not found then
    raise exception 'external_user_not_found' using errcode = 'P0002';
  end if;

  select * into v_old_admin
    from iam.org_membership
   where org_id = p_org_id
     and member_role = 'org_admin'
     and revoked_at is null
     and valid @> now()
   for update;

  if found and v_old_admin.user_id = p_new_admin_user_id then
    raise exception 'user_already_org_admin' using errcode = '22023';
  end if;

  select * into v_existing_target
    from iam.org_membership
   where org_id = p_org_id
     and user_id = p_new_admin_user_id
     and revoked_at is null
     and valid @> now()
   for update;

  if v_role = 'ext_user' and (not found or v_target_user.status <> 'active') then
    raise exception 'target_must_be_active_org_member' using errcode = '42501';
  end if;

  perform private.set_change_context(v_reason, p_org_id);

  if v_old_admin.id is not null then
    update iam.org_membership
       set revoked_at = now(),
           revoked_by = private.uid(),
           is_primary_contact = false
     where id = v_old_admin.id;

    if coalesce(p_keep_previous_as_requester, true) then
      insert into iam.org_membership (
        user_id, user_kind, org_id, member_role, maritime_designation,
        job_title, department, work_email, work_phone, emergency_phone_24h,
        office_address_id, based_port_code, is_primary_contact,
        notify_survey_updates, notify_certificate_alerts, notify_billing,
        granted_by
      ) values (
        v_old_admin.user_id, 'external', p_org_id, 'requester', v_old_admin.maritime_designation,
        v_old_admin.job_title, v_old_admin.department, v_old_admin.work_email, v_old_admin.work_phone, v_old_admin.emergency_phone_24h,
        v_old_admin.office_address_id, v_old_admin.based_port_code, v_old_admin.is_primary_contact,
        v_old_admin.notify_survey_updates, v_old_admin.notify_certificate_alerts, v_old_admin.notify_billing,
        private.uid()
      );
    end if;
  end if;

  if v_existing_target.id is not null then
    update iam.org_membership
       set revoked_at = now(),
           revoked_by = private.uid(),
           is_primary_contact = false
     where id = v_existing_target.id;

    insert into iam.org_membership (
      user_id, user_kind, org_id, member_role, maritime_designation,
      job_title, department, work_email, work_phone, emergency_phone_24h,
      office_address_id, based_port_code, is_primary_contact,
      notify_survey_updates, notify_certificate_alerts, notify_billing,
      authorization_ref, granted_by
    ) values (
      p_new_admin_user_id, 'external', p_org_id, 'org_admin', v_existing_target.maritime_designation,
      v_existing_target.job_title, v_existing_target.department, v_existing_target.work_email,
      v_existing_target.work_phone, v_existing_target.emergency_phone_24h,
      v_existing_target.office_address_id, v_existing_target.based_port_code, v_existing_target.is_primary_contact,
      v_existing_target.notify_survey_updates, v_existing_target.notify_certificate_alerts, v_existing_target.notify_billing,
      coalesce(v_auth_ref, v_existing_target.authorization_ref), private.uid()
    ) returning id into v_new_admin_id;
  else
    insert into iam.org_membership (
      user_id, user_kind, org_id, member_role, maritime_designation,
      authorization_ref, granted_by
    ) values (
      p_new_admin_user_id, 'external', p_org_id, 'org_admin', 'authorized_signatory',
      v_auth_ref, private.uid()
    ) returning id into v_new_admin_id;
  end if;

  perform private.emit_event(
    'auth.org_admin.transferred',
    'success',
    'org_membership',
    v_new_admin_id,
    v_org.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'org_id', p_org_id,
      'previous_admin_user_id', v_old_admin.user_id,
      'new_admin_user_id', p_new_admin_user_id,
      'keep_previous_as_requester', coalesce(p_keep_previous_as_requester, true),
      'authorization_ref', v_auth_ref
    )
  );

  return v_new_admin_id;
end;
$$;

revoke all on function api.my_contact() from public;
revoke all on function api.my_contact_update(text, text, text, text, text, text, text, text, text, text, text, text) from public;
revoke all on function api.my_organizations() from public;
revoke all on function api.org_members(uuid) from public;
revoke all on function api.external_user_memberships(uuid) from public;
revoke all on function api.org_member_invite(uuid, text, text, text, text, text, text, text, text, text, text, text, text, uuid, text, boolean, boolean, boolean, boolean, text, text) from public;
revoke all on function api.org_member_update(uuid, text, text, text, text, text, text, text, uuid, text, boolean, boolean, boolean, boolean, text, text) from public;
revoke all on function api.org_member_revoke(uuid, text) from public;
revoke all on function api.org_admin_transfer(uuid, uuid, boolean, text, text) from public;

grant execute on function api.my_contact() to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function api.my_contact_update(text, text, text, text, text, text, text, text, text, text, text, text) to
  ext_user;
grant execute on function api.my_organizations() to ext_user;
grant execute on function api.org_members(uuid) to
  ext_user, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;
grant execute on function api.external_user_memberships(uuid) to
  int_coordinator, int_manager, int_compliance, int_sysadmin;
grant execute on function api.org_member_invite(uuid, text, text, text, text, text, text, text, text, text, text, text, text, uuid, text, boolean, boolean, boolean, boolean, text, text) to
  ext_user, int_coordinator, int_sysadmin;
grant execute on function api.org_member_update(uuid, text, text, text, text, text, text, text, uuid, text, boolean, boolean, boolean, boolean, text, text) to
  ext_user, int_coordinator, int_sysadmin;
grant execute on function api.org_member_revoke(uuid, text) to
  ext_user, int_coordinator, int_sysadmin;
grant execute on function api.org_admin_transfer(uuid, uuid, boolean, text, text) to
  ext_user, int_coordinator, int_sysadmin;
