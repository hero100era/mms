-- I-06: positions, assignments and self-service authority context.

create function api.my_position()
returns table(job_title_code text, job_family text, grade int, unit_id uuid, unit_type text)
language sql
stable
security definer
set search_path = ''
as $$
  select * from private.my_position();
$$;

create function api.my_scope_units()
returns table(unit_id uuid, unit_type text, name text)
language sql
stable
security definer
set search_path = ''
as $$
  select u.id, u.unit_type, u.name
    from unnest(private.my_units()) as x(id)
    join core.org_unit u on u.id = x.id
   order by u.unit_type, u.name;
$$;

create function api.my_authorities()
returns table(action_code text, rule_id uuid, max_amount numeric, currency char(3), requires_qualification boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select r.action_code, r.id, r.max_amount, r.currency, r.requires_qualification
    from iam.authority_rule r
    join private.my_position() p on true
   where r.db_role = private.active_role()
     and (r.job_family is null or r.job_family = p.job_family)
     and (r.unit_type is null or r.unit_type = p.unit_type)
     and p.grade >= r.min_grade
     and r.valid @> now()
   order by r.action_code, r.min_grade;
$$;

create function api.my_reports()
returns table(user_id uuid, display_name text, title text, unit_id uuid)
language sql
stable
security definer
set search_path = ''
as $$
  select u.id, u.display_name, p.job_title_code, p.unit_id
    from private.my_reports() r(user_id)
    join iam.app_user u on u.id = r.user_id
    left join iam.staff_position p on p.user_id = r.user_id and p.valid @> now()
   order by u.display_name;
$$;

create function api.my_assignments()
returns table(id uuid, db_role text, scope_type text, scope_unit_id uuid, source text, valid tstzrange)
language sql
stable
security definer
set search_path = ''
as $$
  select a.id, a.db_role, a.scope_type, a.scope_unit_id, a.source, a.valid
    from iam.role_assignment a
   where a.user_id = private.uid()
     and a.revoked_at is null
     and a.valid @> now()
   order by a.db_role;
$$;

create function api.staff_position_set(
  p_user_id uuid,
  p_job_title_code text,
  p_unit_id uuid,
  p_family_override text,
  p_line_manager_id uuid,
  p_valid_from timestamptz,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user iam.app_user;
  v_unit core.org_unit;
  v_unit_type core.org_unit_type;
  v_title iam.job_title;
  v_family text;
  v_position_id uuid;
  v_old_position_id uuid;
  v_old_title text;
  v_old_unit uuid;
  v_old_lower timestamptz;
  v_valid_from timestamptz;
begin
  perform private.assert_authority('hr.position.set');
  perform private.assert_not_break_glass('hr.position.set');
  perform private.assert_in_scope(p_unit_id);
  if p_user_id = private.uid() then
    raise exception 'cannot_set_own_position' using errcode = '42501';
  end if;
  if p_line_manager_id is not null then
    if p_line_manager_id = p_user_id then
      raise exception 'cannot_manage_self' using errcode = '22023';
    end if;
    if not exists (
      select 1 from iam.app_user m
       where m.id = p_line_manager_id
         and m.kind = 'internal'
         and m.status = 'active'
    ) then
      raise exception 'invalid_line_manager' using errcode = '22023';
    end if;
  end if;
  perform private.set_change_context(p_reason);

  v_valid_from := coalesce(p_valid_from, now());

  select * into v_user from iam.app_user where id = p_user_id and kind = 'internal' and status <> 'deactivated' for update;
  if not found then
    raise exception 'internal_user_not_found';
  end if;
  if exists (select 1 from iam.break_glass_account b where b.user_id = p_user_id) then
    raise exception 'break_glass_cannot_hold_position' using errcode = '42501';
  end if;
  select * into v_unit from core.org_unit where id = p_unit_id and active;
  if not found then
    raise exception 'org_unit_not_found';
  end if;
  select * into v_unit_type from core.org_unit_type where code = v_unit.unit_type;
  select * into v_title from iam.job_title where code = p_job_title_code and active;
  if not found then
    raise exception 'job_title_not_found';
  end if;

  v_family := coalesce(p_family_override, v_title.job_family, v_unit_type.default_family);
  if v_family is null then
    raise exception 'job_family_required' using errcode = '22023';
  end if;

  select p.id, p.job_title_code, p.unit_id, lower(p.valid)
    into v_old_position_id, v_old_title, v_old_unit, v_old_lower
    from iam.staff_position p
   where p.user_id = p_user_id
     and not isempty(p.valid)
     and (p.valid @> v_valid_from or upper_inf(p.valid))
   order by lower(p.valid) desc
   limit 1
   for update;

  if v_old_unit is not null then
    perform private.assert_in_scope(v_old_unit);
  end if;

  if v_old_position_id is not null and v_valid_from < v_old_lower then
    raise exception 'valid_from_precedes_current_position' using errcode = '22023';
  end if;

  if v_valid_from > now() then
    update iam.role_assignment
       set revoked_at = now(), revoked_by = private.uid(), revoke_reason = p_reason
     where user_id = p_user_id
       and source = 'position'
       and revoked_at is null
       and lower(valid) >= v_valid_from;

    update iam.role_assignment
       set valid = tstzrange(lower(valid), v_valid_from)
     where user_id = p_user_id
       and source = 'position'
       and revoked_at is null
       and lower(valid) < v_valid_from
       and (upper_inf(valid) or upper(valid) > v_valid_from);
  else
    update iam.role_assignment
       set revoked_at = now(), revoked_by = private.uid(), revoke_reason = p_reason
     where user_id = p_user_id
       and source = 'position'
       and revoked_at is null;
  end if;

  if v_old_position_id is not null and v_old_lower = v_valid_from then
    update iam.staff_position
       set job_title_code = p_job_title_code,
           job_family = v_family,
           unit_id = p_unit_id,
           line_manager_id = p_line_manager_id,
           valid = tstzrange(v_valid_from, null),
           set_by = private.uid(),
           reason = p_reason
     where id = v_old_position_id
    returning id into v_position_id;
  else
    if v_old_position_id is not null then
      update iam.staff_position
         set valid = tstzrange(lower(valid), v_valid_from)
       where id = v_old_position_id;
    end if;

    insert into iam.staff_position
      (user_id, user_kind, job_title_code, job_family, unit_id, line_manager_id, valid, set_by, reason)
    values
      (p_user_id, 'internal', p_job_title_code, v_family, p_unit_id, p_line_manager_id,
       tstzrange(v_valid_from, null), private.uid(), p_reason)
    returning id into v_position_id;
  end if;

  insert into iam.role_assignment
    (user_id, user_kind, db_role, scope_type, scope_unit_id, source, position_id, valid, granted_by, grant_reason)
  select p_user_id, 'internal', x.db_role,
         case when x.scope_unit_id is null then 'global' else 'unit' end,
         x.scope_unit_id, 'position', v_position_id, tstzrange(v_valid_from, null),
         private.uid(), p_reason
    from (
      select r.db_role,
             case r.scope_target
               when 'own_unit' then
                 case when v_unit.unit_type in ('head_office', 'ho_department') then null else v_unit.id end
               when 'parent_unit' then v_unit.parent_id
               else null
             end as scope_unit_id
        from iam.default_role_rule r
       where (r.unit_type is null or r.unit_type = v_unit.unit_type)
         and (r.unit_function is null or r.unit_function = v_unit.function_code)
         and (r.job_family is null or r.job_family = v_family)
         and v_title.grade between r.min_grade and r.max_grade
    ) x
   where not exists (
     select 1 from iam.role_assignment a
      where a.user_id = p_user_id
        and a.db_role = x.db_role
        and a.scope_unit_id is not distinct from x.scope_unit_id
        and a.revoked_at is null
        and a.valid && tstzrange(v_valid_from, null)
   );

  perform private.emit_event(
    'iam.position.changed', 'success', 'app_user', p_user_id, p_unit_id, p_reason,
    jsonb_build_object(
      'old_title', v_old_title, 'old_unit_id', v_old_unit,
      'new_title', p_job_title_code, 'new_unit_id', p_unit_id,
      'family', v_family, 'grade', v_title.grade));

  return v_position_id;
end;
$$;

create function api.staff_position_close(p_user_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_unit uuid;
  v_suspended_count integer := 0;
begin
  perform private.assert_authority('hr.position.set');
  perform private.assert_not_break_glass('hr.position.set');
  if p_user_id = private.uid() then
    raise exception 'cannot_close_own_position' using errcode = '42501';
  end if;
  perform private.set_change_context(p_reason);

  select unit_id into v_unit from iam.staff_position
   where user_id = p_user_id and valid @> now() for update;
  if not found then
    raise exception 'current_position_not_found';
  end if;

  -- R2.5: lock the subject before closing periods and suspending the user.
  perform 1 from iam.app_user where id = p_user_id for update;

  perform private.assert_in_scope(v_unit);

  update iam.staff_position
     set valid = tstzrange(lower(valid), now())
   where user_id = p_user_id and valid @> now();

  update iam.role_assignment
     set revoked_at = now(), revoked_by = private.uid(), revoke_reason = p_reason
   where user_id = p_user_id and source = 'position' and revoked_at is null;

  if not exists (
    select 1 from iam.role_assignment
     where user_id = p_user_id and revoked_at is null and valid @> now()
  ) then
    update iam.app_user set status = 'suspended' where id = p_user_id and status = 'active';
    get diagnostics v_suspended_count = row_count;
  end if;

  perform private.emit_event(
    'iam.position.closed', 'success', 'app_user', p_user_id, v_unit, p_reason, '{}'::jsonb);

  if v_suspended_count > 0 then
    perform private.assert_authority('hr.position.set');
    perform private.set_change_context(p_reason);
    perform private.emit_event(
      'auth.user.suspended', 'success', 'app_user', p_user_id, v_unit, p_reason,
      jsonb_build_object('via', 'staff_position_close'));
  end if;
end;
$$;

create function api.role_assignment_grant(
  p_user_id uuid,
  p_db_role text,
  p_scope_type text,
  p_scope_unit_id uuid,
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
  perform private.assert_sysadmin();
  if p_user_id = private.uid() then
    raise exception 'cannot_grant_self' using errcode = '42501';
  end if;
  perform private.assert_not_break_glass('iam.assignment.grant');
  perform private.assert_role_eligible(p_user_id, p_db_role);
  perform private.set_change_context(p_reason);

  -- R2.5 / H6: lock the subject user, requiring an active internal non-break-glass account.
  perform 1 from iam.app_user
   where id = p_user_id
     and status = 'active'
     and kind = 'internal'
     for update;
  if not found then
    raise exception 'internal_active_user_not_found' using errcode = '42501';
  end if;
  if exists (select 1 from iam.break_glass_account b where b.user_id = p_user_id) then
    raise exception 'break_glass_cannot_receive_manual_assignment' using errcode = '42501';
  end if;

  insert into iam.role_assignment
    (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason)
  values
    (p_user_id, 'internal', p_db_role, p_scope_type, p_scope_unit_id, 'manual', private.uid(), p_reason)
  returning id into v_id;

  perform private.emit_event(
    'iam.assignment.granted', 'success', 'app_user', p_user_id, p_scope_unit_id, p_reason,
    jsonb_build_object('db_role', p_db_role, 'scope_type', p_scope_type, 'assignment_id', v_id));
  return v_id;
end;
$$;

create function api.role_assignment_revoke(p_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid;
  v_role text;
  v_scope_unit uuid;
begin
  perform private.assert_sysadmin();
  perform private.set_change_context(p_reason);

  update iam.role_assignment
     set revoked_at = now(), revoked_by = private.uid(), revoke_reason = p_reason
   where id = p_id and revoked_at is null
  returning user_id, db_role, scope_unit_id into v_user, v_role, v_scope_unit;

  if not found then
    raise exception 'assignment_not_found_or_revoked';
  end if;

  perform private.emit_event(
    'iam.assignment.revoked', 'success', 'app_user', v_user, v_scope_unit, p_reason,
    jsonb_build_object('db_role', v_role, 'assignment_id', p_id));
end;
$$;

create view api.staff_positions
with (security_invoker = true)
as
select p.id, p.user_id, u.display_name, p.job_title_code, p.job_family, p.unit_id,
       p.line_manager_id, p.valid, p.set_by, p.reason
  from iam.staff_position p
  join iam.app_user u on u.id = p.user_id;

revoke all on function api.my_position() from public;
revoke all on function api.my_scope_units() from public;
revoke all on function api.my_authorities() from public;
revoke all on function api.my_reports() from public;
revoke all on function api.my_assignments() from public;
revoke all on function api.staff_position_set(uuid, text, uuid, text, uuid, timestamptz, text) from public;
revoke all on function api.staff_position_close(uuid, text) from public;
revoke all on function api.role_assignment_grant(uuid, text, text, uuid, text) from public;
revoke all on function api.role_assignment_revoke(uuid, text) from public;

grant execute on function api.my_position() to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function api.my_scope_units() to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function api.my_authorities() to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function api.my_reports() to int_manager, int_compliance, int_hr, int_sysadmin;
grant execute on function api.my_assignments() to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function api.staff_position_set(uuid, text, uuid, text, uuid, timestamptz, text) to int_hr;
grant execute on function api.staff_position_close(uuid, text) to int_hr;
grant execute on function api.role_assignment_grant(uuid, text, text, uuid, text) to int_sysadmin;
grant execute on function api.role_assignment_revoke(uuid, text) to int_sysadmin;
grant select on api.staff_positions to int_hr;

create view api.organizations
with (security_invoker = true)
as
select
  o.id,
  o.name,
  o.org_type,
  o.status,
  o.responsible_office_unit_id,
  private.org_unit_name(o.responsible_office_unit_id) as responsible_office_unit_name,
  o.imo_company_number,
  o.primary_email,
  o.billing_email,
  o.primary_phone,
  o.emergency_phone_24h,
  o.website,
  o.registration_no,
  o.tax_id,
  o.portal_visible_party_roles,
  private.org_active_member_count(o.id) as active_member_count,
  private.org_admin_user_id(o.id) as org_admin_user_id,
  private.org_admin_name(o.id) as org_admin_name,
  private.org_admin_email(o.id) as org_admin_email
from party.organization o;

create view api.organization_addresses
with (security_invoker = true)
as
select
  a.id,
  a.org_id,
  a.address_type,
  a.address_line_1,
  a.address_line_2,
  a.city,
  a.state_province,
  a.postal_code,
  a.country_code,
  f.fullname as country_name,
  a.is_primary,
  a.valid,
  (a.valid @> now()) as is_current,
  a.created_at,
  a.updated_at
from party.organization_address a
left join core.flag f on f.code = a.country_code;

create function api.organization_update(
  p_org_id uuid,
  p_name text default null,
  p_imo_company_number text default null,
  p_primary_email text default null,
  p_billing_email text default null,
  p_primary_phone text default null,
  p_emergency_phone_24h text default null,
  p_website text default null,
  p_registration_no text default null,
  p_tax_id text default null,
  p_reason text default 'Updated organization contact profile',
  p_expected_row_version integer default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Updated organization contact profile');
  v_org party.organization;
  v_name text;
  v_imo text;
  v_primary_email text;
  v_billing_email text;
  v_primary_phone text;
  v_emergency_phone text;
  v_website text;
  v_registration_no text;
  v_tax_id text;
begin
  select * into v_org from party.organization where id = p_org_id and status = 'active' for update;
  if not found then
    raise exception 'organization_not_found' using errcode = 'P0002';
  end if;
  if p_expected_row_version is not null and v_org.row_version <> p_expected_row_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_admin_org_ids())) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
    if p_name is not null and lower(btrim(p_name)) <> lower(btrim(v_org.name)) then
      raise exception 'organization_name_change_requires_staff' using errcode = '42501';
    end if;
    if p_imo_company_number is not null
       and nullif(btrim(p_imo_company_number), '') is distinct from v_org.imo_company_number then
      raise exception 'imo_company_number_change_requires_staff' using errcode = '42501';
    end if;
    v_name := v_org.name;
    v_imo := v_org.imo_company_number;
  elsif v_role in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_sysadmin') then
    perform private.assert_not_break_glass('party.organization.update');
    if not private.is_sysadmin() then
      perform private.assert_authority('party.organization.update');
      if v_org.responsible_office_unit_id is not null then
        perform private.assert_in_scope(v_org.responsible_office_unit_id);
      elsif not exists (select 1 from private.my_scope() where is_global) then
        raise exception 'out_of_scope' using errcode = '42501';
      end if;
    end if;
    v_name := coalesce(nullif(left(btrim(p_name), 200), ''), v_org.name);
    v_imo := case
      when p_imo_company_number is null then v_org.imo_company_number
      else nullif(btrim(p_imo_company_number), '')
    end;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if v_imo is not null and not private.is_valid_imo_number(v_imo) then
    raise exception 'invalid_imo_company_number' using errcode = '22023';
  end if;

  if v_name <> v_org.name and exists (
    select 1 from party.organization o
     where lower(btrim(o.name)) = lower(v_name)
       and o.status = 'active'
       and o.id <> p_org_id
  ) then
    raise exception 'organization_already_exists' using errcode = '23505';
  end if;

  v_primary_email := case
    when p_primary_email is null then v_org.primary_email
    else nullif(lower(btrim(p_primary_email)), '')
  end;
  v_billing_email := case
    when p_billing_email is null then v_org.billing_email
    else nullif(lower(btrim(p_billing_email)), '')
  end;
  if v_primary_email is not null and (v_primary_email not like '%@%' or v_primary_email like '% %') then
    raise exception 'invalid_email' using errcode = '22023';
  end if;
  if v_billing_email is not null and (v_billing_email not like '%@%' or v_billing_email like '% %') then
    raise exception 'invalid_email' using errcode = '22023';
  end if;

  v_primary_phone := case
    when p_primary_phone is null then v_org.primary_phone
    else left(nullif(btrim(p_primary_phone), ''), 40)
  end;
  v_emergency_phone := case
    when p_emergency_phone_24h is null then v_org.emergency_phone_24h
    else left(nullif(btrim(p_emergency_phone_24h), ''), 40)
  end;
  v_website := case
    when p_website is null then v_org.website
    else left(nullif(btrim(p_website), ''), 200)
  end;
  v_registration_no := case
    when p_registration_no is null then v_org.registration_no
    else left(nullif(btrim(p_registration_no), ''), 80)
  end;
  v_tax_id := case
    when p_tax_id is null then v_org.tax_id
    else left(nullif(btrim(p_tax_id), ''), 80)
  end;

  perform private.set_change_context(v_reason, p_org_id);

  update party.organization
     set name = v_name,
         imo_company_number = v_imo,
         primary_email = v_primary_email,
         billing_email = v_billing_email,
         primary_phone = v_primary_phone,
         emergency_phone_24h = v_emergency_phone,
         website = v_website,
         registration_no = v_registration_no,
         tax_id = v_tax_id,
         updated_by = private.uid()
   where id = p_org_id;

  perform private.emit_event(
    'party.organization.updated',
    'success',
    'organization',
    p_org_id,
    v_org.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'org_name', v_name,
      'imo_company_number', v_imo
    )
  );
end;
$$;

create function api.organization_address_upsert(
  p_org_id uuid,
  p_address_type text,
  p_address_line_1 text,
  p_city text,
  p_country_code text,
  p_address_line_2 text default null,
  p_state_province text default null,
  p_postal_code text default null,
  p_is_primary boolean default false,
  p_address_id uuid default null,
  p_reason text default 'Updated company address'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_org party.organization;
  v_type text := lower(btrim(coalesce(p_address_type, '')));
  v_line1 text := left(btrim(coalesce(p_address_line_1, '')), 200);
  v_line2 text := left(nullif(btrim(p_address_line_2), ''), 200);
  v_city text := left(btrim(coalesce(p_city, '')), 120);
  v_state text := left(nullif(btrim(p_state_province), ''), 120);
  v_postal text := left(nullif(btrim(p_postal_code), ''), 40);
  v_country text := upper(btrim(coalesce(p_country_code, '')));
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Updated company address');
  v_id uuid;
begin
  select * into v_org from party.organization where id = p_org_id and status = 'active' for update;
  if not found then
    raise exception 'organization_not_found' using errcode = 'P0002';
  end if;

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_admin_org_ids())) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif v_role in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_sysadmin') then
    perform private.assert_not_break_glass('party.organization.update');
    if not private.is_sysadmin() then
      perform private.assert_authority('party.organization.update');
      if v_org.responsible_office_unit_id is not null then
        perform private.assert_in_scope(v_org.responsible_office_unit_id);
      elsif not exists (select 1 from private.my_scope() where is_global) then
        raise exception 'out_of_scope' using errcode = '42501';
      end if;
    end if;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if v_type not in ('registered', 'operations', 'billing') then
    raise exception 'invalid_address_type' using errcode = '22023';
  end if;
  if v_line1 = '' then
    raise exception 'address_line_1_required' using errcode = '22023';
  end if;
  if v_city = '' then
    raise exception 'city_required' using errcode = '22023';
  end if;
  if not exists (select 1 from core.flag where code = v_country and is_active is true) then
    raise exception 'country_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context(v_reason, p_org_id);

  if coalesce(p_is_primary, false) then
    update party.organization_address
       set is_primary = false,
           updated_by = private.uid()
     where org_id = p_org_id
       and address_type = v_type
       and is_primary is true
       and valid @> now()
       and id is distinct from p_address_id;
  end if;

  if p_address_id is not null then
    update party.organization_address
       set address_type = v_type,
           address_line_1 = v_line1,
           address_line_2 = v_line2,
           city = v_city,
           state_province = v_state,
           postal_code = v_postal,
           country_code = v_country,
           is_primary = coalesce(p_is_primary, false),
           updated_by = private.uid()
     where id = p_address_id
       and org_id = p_org_id
       and valid @> now()
    returning id into v_id;
    if not found then
      raise exception 'organization_address_not_found' using errcode = 'P0002';
    end if;
  else
    insert into party.organization_address (
      org_id, address_type, address_line_1, address_line_2, city,
      state_province, postal_code, country_code, is_primary,
      created_by, updated_by
    ) values (
      p_org_id, v_type, v_line1, v_line2, v_city,
      v_state, v_postal, v_country, coalesce(p_is_primary, false),
      private.uid(), private.uid()
    ) returning id into v_id;
  end if;

  perform private.emit_event(
    'party.organization_address.upserted',
    'success',
    'organization_address',
    v_id,
    v_org.responsible_office_unit_id,
    v_reason,
    jsonb_build_object('org_id', p_org_id, 'address_type', v_type, 'country_code', v_country)
  );

  return v_id;
end;
$$;

create function api.organization_address_remove(
  p_address_id uuid,
  p_reason text default 'Removed company address'
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_addr party.organization_address;
  v_org party.organization;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Removed company address');
begin
  select * into v_addr from party.organization_address where id = p_address_id and valid @> now() for update;
  if not found then
    raise exception 'organization_address_not_found' using errcode = 'P0002';
  end if;

  select * into v_org from party.organization where id = v_addr.org_id for update;

  if v_role = 'ext_user' then
    if not (v_addr.org_id = any (private.my_admin_org_ids())) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif v_role in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_sysadmin') then
    perform private.assert_not_break_glass('party.organization.update');
    if not private.is_sysadmin() then
      perform private.assert_authority('party.organization.update');
      if v_org.responsible_office_unit_id is not null then
        perform private.assert_in_scope(v_org.responsible_office_unit_id);
      elsif not exists (select 1 from private.my_scope() where is_global) then
        raise exception 'out_of_scope' using errcode = '42501';
      end if;
    end if;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  perform private.set_change_context(v_reason, v_addr.org_id);

  update party.organization_address
     set is_primary = false,
         valid = case
           when isempty(valid) or lower(valid) >= now() then 'empty'::tstzrange
           else tstzrange(lower(valid), now(), '[)')
         end,
         updated_by = private.uid()
   where id = p_address_id;

  perform private.emit_event(
    'party.organization_address.removed',
    'success',
    'organization_address',
    p_address_id,
    v_org.responsible_office_unit_id,
    v_reason,
    jsonb_build_object('org_id', v_addr.org_id, 'address_type', v_addr.address_type)
  );
end;
$$;

create function api.organization_set_responsible_office(
  p_org_id uuid,
  p_responsible_office_unit_id uuid,
  p_reason text default 'Updated company responsible office'
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Updated company responsible office');
  v_org party.organization;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_sysadmin') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_not_break_glass('party.organization.responsible_office.set');
  if not private.is_sysadmin() then
    perform private.assert_authority('party.organization.responsible_office.set');
  end if;

  select * into v_org from party.organization where id = p_org_id for update;
  if not found then
    raise exception 'organization_not_found' using errcode = 'P0002';
  end if;

  if not private.is_sysadmin() then
    if v_org.responsible_office_unit_id is not null then
      perform private.assert_in_scope(v_org.responsible_office_unit_id);
    elsif not exists (select 1 from private.my_scope() where is_global) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
    if p_responsible_office_unit_id is not null then
      perform private.assert_in_scope(p_responsible_office_unit_id);
    elsif not exists (select 1 from private.my_scope() where is_global) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;

  if p_responsible_office_unit_id is not null and not exists (
    select 1 from core.org_unit u
     where u.id = p_responsible_office_unit_id
       and u.unit_type in ('station', 'regional_office')
       and u.active is true
  ) then
    raise exception 'responsible_office_must_be_station_or_regional_office' using errcode = '23514';
  end if;

  perform private.set_change_context(v_reason, p_org_id);

  update party.organization
     set responsible_office_unit_id = p_responsible_office_unit_id,
         updated_by = private.uid()
   where id = p_org_id;

  perform private.emit_event(
    'party.organization.responsible_office_changed',
    'success',
    'organization',
    p_org_id,
    p_responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'org_name', v_org.name,
      'previous_office_unit_id', v_org.responsible_office_unit_id,
      'new_office_unit_id', p_responsible_office_unit_id
    )
  );
end;
$$;

revoke all on function api.organization_set_responsible_office(uuid, uuid, text) from public;
grant execute on function api.organization_set_responsible_office(uuid, uuid, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager, int_sysadmin;

create function api.organization_create(
  p_name text,
  p_org_type text default 'company',
  p_responsible_office_unit_id uuid default null,
  p_reason text default 'Registered company'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_name text := left(btrim(coalesce(p_name, '')), 200);
  v_org_type text := coalesce(nullif(lower(btrim(p_org_type)), ''), 'company');
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Registered company');
  v_id uuid;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_sysadmin') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_not_break_glass('party.organization.create');
  if not private.is_sysadmin() then
    perform private.assert_authority('party.organization.create');
  end if;

  if v_name = '' or char_length(btrim(coalesce(p_name, ''))) > 200 then
    raise exception 'organization_name_invalid' using errcode = '22023';
  end if;
  if v_org_type not in ('company', 'other') then
    raise exception 'invalid_org_type' using errcode = '22023';
  end if;

  if p_responsible_office_unit_id is not null then
    if not exists (
      select 1 from core.org_unit u
       where u.id = p_responsible_office_unit_id
         and u.unit_type in ('station', 'regional_office')
         and u.active is true
    ) then
      raise exception 'responsible_office_must_be_station_or_regional_office' using errcode = '23514';
    end if;
    if not private.is_sysadmin() then
      perform private.assert_in_scope(p_responsible_office_unit_id);
    end if;
  elsif not private.is_sysadmin() and not exists (select 1 from private.my_scope() where is_global) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if exists (
    select 1 from party.organization o
     where lower(btrim(o.name)) = lower(v_name)
       and o.status = 'active'
  ) then
    raise exception 'organization_already_exists' using errcode = '23505';
  end if;

  perform private.set_change_context(v_reason);

  insert into party.organization (
    name,
    org_type,
    status,
    responsible_office_unit_id,
    created_by,
    updated_by
  ) values (
    v_name,
    v_org_type,
    'active',
    p_responsible_office_unit_id,
    private.uid(),
    private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'party.organization.created',
    'success',
    'organization',
    v_id,
    p_responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'org_name', v_name,
      'org_type', v_org_type,
      'responsible_office_unit_id', p_responsible_office_unit_id
    )
  );

  return v_id;
end;
$$;

revoke all on function api.organization_create(text, text, uuid, text) from public;
grant execute on function api.organization_create(text, text, uuid, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager, int_sysadmin;

grant select on api.organizations, api.organization_addresses to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
revoke all on function api.organization_update(uuid, text, text, text, text, text, text, text, text, text, text, integer) from public;
grant execute on function api.organization_update(uuid, text, text, text, text, text, text, text, text, text, text, integer) to
  ext_user, int_surveyor, int_auditor, int_coordinator, int_manager, int_sysadmin;
revoke all on function api.organization_address_upsert(uuid, text, text, text, text, text, text, text, boolean, uuid, text) from public;
grant execute on function api.organization_address_upsert(uuid, text, text, text, text, text, text, text, boolean, uuid, text) to
  ext_user, int_surveyor, int_auditor, int_coordinator, int_manager, int_sysadmin;
revoke all on function api.organization_address_remove(uuid, text) from public;
grant execute on function api.organization_address_remove(uuid, text) to
  ext_user, int_surveyor, int_auditor, int_coordinator, int_manager, int_sysadmin;

create view api.user_directory
with (security_invoker = true)
as
select
  u.id,
  u.display_name,
  u.email,
  p.job_title_code as title,
  p.unit_id,
  private.user_directory_grade(u.id) as grade,
  private.user_directory_line_manager(u.id) as line_manager_id
from iam.app_user u
left join iam.staff_position p on p.user_id = u.id and p.valid @> now()
where u.kind = 'internal' and u.status in ('active', 'invited');

grant select on api.user_directory to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create view api.org_chart_nodes
with (security_invoker = true)
as
select
  u.id as user_id,
  u.display_name,
  u.email,
  u.status,
  p.job_title_code,
  jt.label_en as job_title,
  jt.label_zh as job_title_zh,
  p.job_family,
  p.unit_id,
  ou.code as unit_code,
  ou.name as unit_name,
  ou.unit_type,
  ou.region_code,
  ou.path::text as unit_path,
  lm.line_manager_id,
  m.display_name as manager_name,
  m.email as manager_email,
  mp.job_title_code as manager_job_title_code,
  mjt.label_en as manager_job_title,
  private.org_chart_direct_reports_count(u.id) as direct_reports_count
from iam.app_user u
left join iam.staff_position p on p.user_id = u.id and p.valid @> now()
left join iam.job_title jt on jt.code = p.job_title_code
left join core.org_unit ou on ou.id = p.unit_id
cross join lateral (
  select private.user_directory_line_manager(u.id) as line_manager_id
) lm
left join iam.app_user m on m.id = lm.line_manager_id and m.kind = 'internal' and m.status in ('active', 'invited')
left join iam.staff_position mp on mp.user_id = m.id and mp.valid @> now()
left join iam.job_title mjt on mjt.code = mp.job_title_code
where u.kind = 'internal'
  and u.status in ('active', 'invited');

grant select on api.org_chart_nodes to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function api.org_chart_management_chain(p_user_id uuid)
returns table(
  user_id uuid,
  display_name text,
  email text,
  job_title_code text,
  job_title text,
  job_family text,
  unit_id uuid,
  unit_code text,
  unit_name text,
  unit_type text,
  line_manager_id uuid,
  direct_reports_count bigint,
  level int
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not private.is_internal_caller() then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  return query
  with recursive chain as (
    select m.id as user_id,
           m.display_name,
           m.email,
           mp.job_title_code,
           mjt.label_en as job_title,
           mp.job_family,
           mp.unit_id,
           ou.code as unit_code,
           ou.name as unit_name,
           ou.unit_type,
           mp.line_manager_id,
           1 as level,
           array[p_user_id, m.id]::uuid[] as visited
      from iam.staff_position ep
      join iam.app_user m on m.id = ep.line_manager_id
      left join iam.staff_position mp on mp.user_id = m.id and mp.valid @> now()
      left join iam.job_title mjt on mjt.code = mp.job_title_code
      left join core.org_unit ou on ou.id = mp.unit_id
     where ep.user_id = p_user_id
       and ep.valid @> now()
       and m.kind = 'internal'
       and m.status in ('active', 'invited')
       and m.id <> p_user_id
    union all
    select m.id as user_id,
           m.display_name,
           m.email,
           mp.job_title_code,
           mjt.label_en as job_title,
           mp.job_family,
           mp.unit_id,
           ou.code as unit_code,
           ou.name as unit_name,
           ou.unit_type,
           mp.line_manager_id,
           c.level + 1,
           c.visited || m.id
      from chain c
      join iam.app_user m on m.id = c.line_manager_id
      left join iam.staff_position mp on mp.user_id = m.id and mp.valid @> now()
      left join iam.job_title mjt on mjt.code = mp.job_title_code
      left join core.org_unit ou on ou.id = mp.unit_id
     where m.kind = 'internal'
       and m.status in ('active', 'invited')
       and c.level < 50
       and not (m.id = any(c.visited))
  )
  select c.user_id,
         c.display_name,
         c.email,
         c.job_title_code,
         c.job_title,
         c.job_family,
         c.unit_id,
         c.unit_code,
         c.unit_name,
         c.unit_type,
         c.line_manager_id,
         private.org_chart_direct_reports_count(c.user_id) as direct_reports_count,
         c.level
    from chain c
   order by c.level;
end;
$$;

create function api.org_chart_reports(p_manager_id uuid, p_max_depth int default null)
returns table(
  user_id uuid,
  display_name text,
  email text,
  job_title_code text,
  job_title text,
  job_family text,
  unit_id uuid,
  unit_code text,
  unit_name text,
  unit_type text,
  line_manager_id uuid,
  direct_reports_count bigint,
  level int
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not private.is_internal_caller() then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if p_max_depth is not null and p_max_depth < 1 then
    return;
  end if;

  return query
  with recursive reports as (
    select u.id as user_id,
           u.display_name,
           u.email,
           p.job_title_code,
           jt.label_en as job_title,
           p.job_family,
           p.unit_id,
           ou.code as unit_code,
           ou.name as unit_name,
           ou.unit_type,
           p.line_manager_id,
           1 as level,
           array[p_manager_id, u.id]::uuid[] as visited
      from iam.staff_position p
      join iam.app_user u on u.id = p.user_id
      left join iam.job_title jt on jt.code = p.job_title_code
      left join core.org_unit ou on ou.id = p.unit_id
     where p.line_manager_id = p_manager_id
       and p.valid @> now()
       and u.kind = 'internal'
       and u.status in ('active', 'invited')
       and u.id <> p_manager_id
    union all
    select u.id as user_id,
           u.display_name,
           u.email,
           p.job_title_code,
           jt.label_en as job_title,
           p.job_family,
           p.unit_id,
           ou.code as unit_code,
           ou.name as unit_name,
           ou.unit_type,
           p.line_manager_id,
           r.level + 1,
           r.visited || u.id
      from iam.staff_position p
      join reports r on p.line_manager_id = r.user_id
      join iam.app_user u on u.id = p.user_id
      left join iam.job_title jt on jt.code = p.job_title_code
      left join core.org_unit ou on ou.id = p.unit_id
     where p.valid @> now()
       and u.kind = 'internal'
       and u.status in ('active', 'invited')
       and r.level < coalesce(p_max_depth, 50)
       and not (u.id = any(r.visited))
  )
  select r.user_id,
         r.display_name,
         r.email,
         r.job_title_code,
         r.job_title,
         r.job_family,
         r.unit_id,
         r.unit_code,
         r.unit_name,
         r.unit_type,
         r.line_manager_id,
         private.org_chart_direct_reports_count(r.user_id) as direct_reports_count,
         r.level
    from reports r
   order by r.level, r.display_name;
end;
$$;

create function api.org_chart_peers(p_user_id uuid)
returns table(
  user_id uuid,
  display_name text,
  email text,
  job_title_code text,
  job_title text,
  job_family text,
  unit_id uuid,
  unit_code text,
  unit_name text,
  unit_type text,
  line_manager_id uuid,
  direct_reports_count bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_manager_id uuid;
begin
  if not private.is_internal_caller() then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select p.line_manager_id into v_manager_id
    from iam.staff_position p
   where p.user_id = p_user_id
     and p.valid @> now()
   limit 1;

  if v_manager_id is null then
    return;
  end if;

  return query
  select u.id as user_id,
         u.display_name,
         u.email,
         p.job_title_code,
         jt.label_en as job_title,
         p.job_family,
         p.unit_id,
         ou.code as unit_code,
         ou.name as unit_name,
         ou.unit_type,
         p.line_manager_id,
         private.org_chart_direct_reports_count(u.id) as direct_reports_count
    from iam.staff_position p
    join iam.app_user u on u.id = p.user_id
    left join iam.job_title jt on jt.code = p.job_title_code
    left join core.org_unit ou on ou.id = p.unit_id
   where p.line_manager_id = v_manager_id
     and p.user_id <> p_user_id
     and p.valid @> now()
     and u.kind = 'internal'
     and u.status in ('active', 'invited')
   order by u.display_name;
end;
$$;

create function api.org_chart_for_user(p_user_id uuid default null)
returns table(
  relation text,
  level int,
  user_id uuid,
  display_name text,
  email text,
  job_title_code text,
  job_title text,
  job_family text,
  unit_id uuid,
  unit_code text,
  unit_name text,
  unit_type text,
  line_manager_id uuid,
  direct_reports_count bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_target uuid := coalesce(p_user_id, private.uid());
begin
  if not private.is_internal_caller() then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if v_target is null then
    return;
  end if;

  return query
  select 'chain'::text as relation,
         -c.level as level,
         c.user_id,
         c.display_name,
         c.email,
         c.job_title_code,
         c.job_title,
         c.job_family,
         c.unit_id,
         c.unit_code,
         c.unit_name,
         c.unit_type,
         c.line_manager_id,
         c.direct_reports_count
    from api.org_chart_management_chain(v_target) c
  union all
  select 'self'::text as relation,
         0 as level,
         u.id as user_id,
         u.display_name,
         u.email,
         p.job_title_code,
         jt.label_en as job_title,
         p.job_family,
         p.unit_id,
         ou.code as unit_code,
         ou.name as unit_name,
         ou.unit_type,
         p.line_manager_id,
         private.org_chart_direct_reports_count(u.id) as direct_reports_count
    from iam.app_user u
    left join iam.staff_position p on p.user_id = u.id and p.valid @> now()
    left join iam.job_title jt on jt.code = p.job_title_code
    left join core.org_unit ou on ou.id = p.unit_id
   where u.id = v_target
     and u.kind = 'internal'
     and u.status in ('active', 'invited')
  union all
  select 'peer'::text as relation,
         0 as level,
         pr.user_id,
         pr.display_name,
         pr.email,
         pr.job_title_code,
         pr.job_title,
         pr.job_family,
         pr.unit_id,
         pr.unit_code,
         pr.unit_name,
         pr.unit_type,
         pr.line_manager_id,
         pr.direct_reports_count
    from api.org_chart_peers(v_target) pr
  union all
  select 'direct_report'::text as relation,
         1 as level,
         rp.user_id,
         rp.display_name,
         rp.email,
         rp.job_title_code,
         rp.job_title,
         rp.job_family,
         rp.unit_id,
         rp.unit_code,
         rp.unit_name,
         rp.unit_type,
         rp.line_manager_id,
         rp.direct_reports_count
    from api.org_chart_reports(v_target, 1) rp
   order by level, relation, display_name;
end;
$$;

revoke all on function api.org_chart_management_chain(uuid) from public;
revoke all on function api.org_chart_reports(uuid, int) from public;
revoke all on function api.org_chart_peers(uuid) from public;
revoke all on function api.org_chart_for_user(uuid) from public;

grant execute on function api.org_chart_management_chain(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function api.org_chart_reports(uuid, int) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function api.org_chart_peers(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function api.org_chart_for_user(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;


create function api.staff_directory()
returns table(id uuid, display_name text, kind text, status text)
language sql
stable
security definer
set search_path = ''
as $$
  select u.id, u.display_name, u.kind, u.status
    from iam.app_user u
   where u.kind = 'internal'
   order by u.display_name;
$$;

create function api.staff_assignments(p_user_id uuid default null)
returns table(id uuid, user_id uuid, display_name text, db_role text, scope_type text,
              scope_unit_id uuid, source text, valid tstzrange, revoked_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select a.id, a.user_id, u.display_name, a.db_role, a.scope_type, a.scope_unit_id,
         a.source, a.valid, a.revoked_at
    from iam.role_assignment a
    join iam.app_user u on u.id = a.user_id
   where p_user_id is null or a.user_id = p_user_id
   order by u.display_name, a.db_role;
$$;

create function api.assignable_roles(p_user_id uuid default null)
returns table(role_name text, description text, eligible boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.assert_sysadmin();
  return query
  select r.role_name,
         r.description,
         case
           when p_user_id is null then true
           when r.role_name = 'int_sysadmin' then true
           when exists (
             select 1
               from iam.staff_position p
               join iam.job_title t on t.code = p.job_title_code
               join core.org_unit u on u.id = p.unit_id
               join iam.default_role_rule dr on dr.db_role = r.role_name
              where p.user_id = p_user_id
                and p.valid @> now()
                and (dr.unit_type is null or dr.unit_type = u.unit_type)
                and (dr.unit_function is null or dr.unit_function = u.function_code)
                and (dr.job_family is null or dr.job_family = p.job_family)
                and t.grade between dr.min_grade and dr.max_grade
           ) then true
           else false
         end as eligible
    from iam.db_role r
   where r.kind = 'internal'
   order by r.role_name;
end;
$$;

revoke all on function api.staff_directory() from public;
revoke all on function api.staff_assignments(uuid) from public;
revoke all on function api.assignable_roles(uuid) from public;
grant execute on function api.staff_directory() to int_hr, int_sysadmin;
grant execute on function api.staff_assignments(uuid) to int_hr, int_sysadmin;
grant execute on function api.assignable_roles(uuid) to int_sysadmin;


-- ============================================================================
-- Scalable Org Chart RPCs (8,000+ employees / 1,000+ org units)
-- ============================================================================

create function api.org_chart_unit_branch(
  p_unit_id uuid default null,
  p_unit_query text default null,
  p_limit int default 30
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_selected_path extensions.ltree;
  v_query text := nullif(btrim(coalesce(p_unit_query, '')), '');
  v_limit int := greatest(1, least(coalesce(p_limit, 30), 100));
  v_my_unit_id uuid;
  v_total_active_units bigint;
  v_selected jsonb;
  v_ancestors jsonb;
  v_children jsonb;
  v_matches jsonb;
begin
  if not private.is_internal_caller() then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select p.unit_id into v_my_unit_id
    from iam.staff_position p
    join core.org_unit u on u.id = p.unit_id and u.active
   where p.user_id = private.uid()
     and p.valid @> now()
   limit 1;

  select count(*) into v_total_active_units
    from core.org_unit
   where active;

  if p_unit_id is not null then
    select u.path into v_selected_path
      from core.org_unit u
     where u.id = p_unit_id
       and u.active;
  end if;

  with active_staff_by_unit as (
    select p.unit_id, count(*)::bigint as direct_cnt
      from iam.staff_position p
      join iam.app_user au on au.id = p.user_id
     where p.valid @> now()
       and au.kind = 'internal'
       and au.status in ('active', 'invited')
     group by p.unit_id
  ),
  child_counts as (
    select parent_id, count(*)::bigint as child_cnt
      from core.org_unit
     where active and parent_id is not null
     group by parent_id
  ),
  selected_row as (
    select u.id, u.code, u.name, u.unit_type, u.parent_id, u.region_code, u.level,
           u.path::text as path,
           coalesce(s.direct_cnt, 0) as direct_staff_count,
           coalesce((
             select sum(s2.direct_cnt)
               from core.org_unit du
               join active_staff_by_unit s2 on s2.unit_id = du.id
              where du.active
                and du.path operator(extensions.<@) u.path
           ), 0)::bigint as subtree_staff_count,
           coalesce(cc.child_cnt, 0) as child_unit_count
      from core.org_unit u
      left join active_staff_by_unit s on s.unit_id = u.id
      left join child_counts cc on cc.parent_id = u.id
     where p_unit_id is not null
       and u.id = p_unit_id
       and u.active
  ),
  ancestor_rows as (
    select u.id, u.code, u.name, u.unit_type, u.parent_id, u.region_code, u.level,
           u.path::text as path,
           coalesce(s.direct_cnt, 0) as direct_staff_count,
           coalesce(cc.child_cnt, 0) as child_unit_count
      from core.org_unit u
      left join active_staff_by_unit s on s.unit_id = u.id
      left join child_counts cc on cc.parent_id = u.id
     where v_selected_path is not null
       and u.active
       and u.path operator(extensions.@>) v_selected_path
     order by u.level asc, u.code asc
  ),
  child_rows as (
    select u.id, u.code, u.name, u.unit_type, u.parent_id, u.region_code, u.level,
           u.path::text as path,
           coalesce(s.direct_cnt, 0) as direct_staff_count,
           coalesce((
             select sum(s2.direct_cnt)
               from core.org_unit du
               join active_staff_by_unit s2 on s2.unit_id = du.id
              where du.active
                and du.path operator(extensions.<@) u.path
           ), 0)::bigint as subtree_staff_count,
           coalesce(cc.child_cnt, 0) as child_unit_count
      from core.org_unit u
      left join active_staff_by_unit s on s.unit_id = u.id
      left join child_counts cc on cc.parent_id = u.id
     where u.active
       and (
         (v_selected_path is null and u.parent_id is null)
         or (v_selected_path is not null and u.parent_id = p_unit_id)
       )
     order by u.unit_type asc, u.name asc, u.code asc
  ),
  match_rows as (
    select u.id, u.code, u.name, u.unit_type, u.parent_id, u.region_code, u.level,
           u.path::text as path,
           coalesce(s.direct_cnt, 0) as direct_staff_count,
           coalesce((
             select sum(s2.direct_cnt)
               from core.org_unit du
               join active_staff_by_unit s2 on s2.unit_id = du.id
              where du.active
                and du.path operator(extensions.<@) u.path
           ), 0)::bigint as subtree_staff_count,
           coalesce(cc.child_cnt, 0) as child_unit_count
      from core.org_unit u
      left join active_staff_by_unit s on s.unit_id = u.id
      left join child_counts cc on cc.parent_id = u.id
     where v_query is not null
       and u.active
       and (
         u.code ilike '%' || v_query || '%'
         or u.name ilike '%' || v_query || '%'
         or coalesce(u.region_code, '') ilike '%' || v_query || '%'
       )
     order by
       case when lower(u.code) = lower(v_query) then 0
            when lower(u.code) like lower(v_query) || '%' then 1
            when lower(u.name) like lower(v_query) || '%' then 2
            else 3 end,
       u.level asc,
       u.name asc
     limit v_limit
  )
  select
    (select to_jsonb(selected_row) from selected_row limit 1),
    coalesce((select jsonb_agg(to_jsonb(ancestor_rows)) from ancestor_rows), '[]'::jsonb),
    coalesce((select jsonb_agg(to_jsonb(child_rows)) from child_rows), '[]'::jsonb),
    coalesce((select jsonb_agg(to_jsonb(match_rows)) from match_rows), '[]'::jsonb)
  into v_selected, v_ancestors, v_children, v_matches;

  return jsonb_build_object(
    'selected_unit', v_selected,
    'ancestors', v_ancestors,
    'children', v_children,
    'matching_units', v_matches,
    'total_active_units', v_total_active_units,
    'my_unit_id', v_my_unit_id
  );
end;
$$;

create function api.org_chart_search_staff(
  p_unit_id uuid default null,
  p_include_subtree boolean default true,
  p_q text default null,
  p_job_family text default null,
  p_region_code text default null,
  p_page int default 1,
  p_page_size int default 30
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_unit_path extensions.ltree;
  v_q text := nullif(btrim(coalesce(p_q, '')), '');
  v_family text := nullif(btrim(coalesce(p_job_family, '')), '');
  v_region text := nullif(btrim(coalesce(p_region_code, '')), '');
  v_page int := greatest(1, coalesce(p_page, 1));
  v_page_size int := greatest(1, least(coalesce(p_page_size, 30), 100));
  v_offset int := (v_page - 1) * v_page_size;
  v_total bigint;
  v_rows jsonb;
  v_families jsonb;
  v_regions jsonb;
begin
  if not private.is_internal_caller() then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if p_unit_id is not null then
    select u.path into v_unit_path
      from core.org_unit u
     where u.id = p_unit_id
       and u.active;
  end if;

  with filtered as (
    select u.id as user_id,
           u.display_name,
           u.email,
           u.status,
           p.job_title_code,
           jt.label_en as job_title,
           jt.label_zh as job_title_zh,
           p.job_family,
           p.unit_id,
           ou.code as unit_code,
           ou.name as unit_name,
           ou.unit_type,
           ou.region_code,
           ou.path::text as unit_path,
           p.line_manager_id,
           m.display_name as manager_name,
           m.email as manager_email,
           mp.job_title_code as manager_job_title_code,
           mjt.label_en as manager_job_title
      from iam.app_user u
      left join iam.staff_position p on p.user_id = u.id and p.valid @> now()
      left join iam.job_title jt on jt.code = p.job_title_code
      left join core.org_unit ou on ou.id = p.unit_id
      left join iam.app_user m on m.id = p.line_manager_id and m.kind = 'internal' and m.status in ('active', 'invited')
      left join iam.staff_position mp on mp.user_id = m.id and mp.valid @> now()
      left join iam.job_title mjt on mjt.code = mp.job_title_code
     where u.kind = 'internal'
       and u.status in ('active', 'invited')
       and (
         p_unit_id is null
         or (
           coalesce(p_include_subtree, true)
           and v_unit_path is not null
           and ou.path operator(extensions.<@) v_unit_path
         )
         or (
           not coalesce(p_include_subtree, true)
           and p.unit_id = p_unit_id
         )
       )
       and (v_family is null or p.job_family = v_family)
       and (v_region is null or ou.region_code = v_region)
       and (
         v_q is null
         or u.display_name ilike '%' || v_q || '%'
         or coalesce(u.email, '') ilike '%' || v_q || '%'
         or coalesce(jt.label_en, '') ilike '%' || v_q || '%'
         or coalesce(ou.name, '') ilike '%' || v_q || '%'
         or coalesce(ou.code, '') ilike '%' || v_q || '%'
       )
  ),
  paged as (
    select f.*
      from filtered f
     order by f.display_name asc, f.user_id asc
     limit v_page_size
     offset v_offset
  ),
  report_counts as (
    select sp.line_manager_id as manager_id, count(*)::bigint as cnt
      from iam.staff_position sp
      join iam.app_user ru on ru.id = sp.user_id
     where sp.line_manager_id in (select user_id from paged)
       and sp.valid @> now()
       and ru.kind = 'internal'
       and ru.status in ('active', 'invited')
     group by sp.line_manager_id
  ),
  final_rows as (
    select p.*,
           coalesce(rc.cnt, 0) as direct_reports_count
      from paged p
      left join report_counts rc on rc.manager_id = p.user_id
     order by p.display_name asc, p.user_id asc
  )
  select
    (select count(*) from filtered),
    coalesce((select jsonb_agg(to_jsonb(final_rows)) from final_rows), '[]'::jsonb),
    coalesce((
      select jsonb_agg(distinct f.job_family order by f.job_family)
        from filtered f
       where f.job_family is not null
    ), '[]'::jsonb),
    coalesce((
      select jsonb_agg(distinct f.region_code order by f.region_code)
        from filtered f
       where f.region_code is not null
    ), '[]'::jsonb)
  into v_total, v_rows, v_families, v_regions;

  return jsonb_build_object(
    'total_count', coalesce(v_total, 0),
    'page', v_page,
    'page_size', v_page_size,
    'rows', v_rows,
    'facets', jsonb_build_object(
      'job_families', v_families,
      'regions', v_regions
    )
  );
end;
$$;

create function api.org_chart_person_focus(
  p_user_id uuid,
  p_reports_page int default 1,
  p_reports_page_size int default 24,
  p_peers_page int default 1,
  p_peers_page_size int default 16
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_reports_page int := greatest(1, coalesce(p_reports_page, 1));
  v_reports_size int := greatest(1, least(coalesce(p_reports_page_size, 24), 100));
  v_reports_offset int := (v_reports_page - 1) * v_reports_size;
  v_peers_page int := greatest(1, coalesce(p_peers_page, 1));
  v_peers_size int := greatest(1, least(coalesce(p_peers_page_size, 16), 100));
  v_peers_offset int := (v_peers_page - 1) * v_peers_size;
  v_manager_id uuid;
  v_person jsonb;
  v_chain jsonb;
  v_reports_total bigint;
  v_reports_rows jsonb;
  v_peers_total bigint;
  v_peers_rows jsonb;
  v_subtree_reports bigint;
begin
  if not private.is_internal_caller() then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select p.line_manager_id into v_manager_id
    from iam.staff_position p
   where p.user_id = p_user_id
     and p.valid @> now()
   limit 1;

  -- Total subtree reports (bounded depth 20)
  with recursive sub as (
    select p.user_id, 1 as depth, array[p_user_id, p.user_id]::uuid[] as visited
      from iam.staff_position p
      join iam.app_user u on u.id = p.user_id
     where p.line_manager_id = p_user_id
       and p.valid @> now()
       and u.kind = 'internal'
       and u.status in ('active', 'invited')
       and p.user_id <> p_user_id
    union all
    select p.user_id, s.depth + 1, s.visited || p.user_id
      from iam.staff_position p
      join sub s on p.line_manager_id = s.user_id
      join iam.app_user u on u.id = p.user_id
     where p.valid @> now()
       and u.kind = 'internal'
       and u.status in ('active', 'invited')
       and s.depth < 20
       and not (p.user_id = any(s.visited))
  )
  select count(*) into v_subtree_reports from sub;

  -- Focused person
  select jsonb_build_object(
    'user_id', u.id,
    'display_name', u.display_name,
    'email', u.email,
    'status', u.status,
    'job_title_code', p.job_title_code,
    'job_title', jt.label_en,
    'job_title_zh', jt.label_zh,
    'job_family', p.job_family,
    'unit_id', p.unit_id,
    'unit_code', ou.code,
    'unit_name', ou.name,
    'unit_type', ou.unit_type,
    'region_code', ou.region_code,
    'unit_path', ou.path::text,
    'line_manager_id', p.line_manager_id,
    'manager_name', m.display_name,
    'manager_email', m.email,
    'manager_job_title_code', mp.job_title_code,
    'manager_job_title', mjt.label_en,
    'direct_reports_count', private.org_chart_direct_reports_count(u.id),
    'subtree_reports_count', coalesce(v_subtree_reports, 0)
  )
    into v_person
    from iam.app_user u
    left join iam.staff_position p on p.user_id = u.id and p.valid @> now()
    left join iam.job_title jt on jt.code = p.job_title_code
    left join core.org_unit ou on ou.id = p.unit_id
    left join iam.app_user m on m.id = p.line_manager_id and m.kind = 'internal' and m.status in ('active', 'invited')
    left join iam.staff_position mp on mp.user_id = m.id and mp.valid @> now()
    left join iam.job_title mjt on mjt.code = mp.job_title_code
   where u.id = p_user_id
     and u.kind = 'internal'
     and u.status in ('active', 'invited');

  if v_person is null then
    return null;
  end if;

  -- Management chain ordered top-down (root manager -> direct manager)
  select coalesce(jsonb_agg(to_jsonb(mc) order by mc.level desc), '[]'::jsonb)
    into v_chain
    from api.org_chart_management_chain(p_user_id) mc;

  -- Direct reports (paginated, batch report counts only for page)
  with all_reports as (
    select u.id as user_id,
           u.display_name,
           u.email,
           p.job_title_code,
           jt.label_en as job_title,
           p.job_family,
           p.unit_id,
           ou.code as unit_code,
           ou.name as unit_name,
           ou.unit_type,
           p.line_manager_id
      from iam.staff_position p
      join iam.app_user u on u.id = p.user_id
      left join iam.job_title jt on jt.code = p.job_title_code
      left join core.org_unit ou on ou.id = p.unit_id
     where p.line_manager_id = p_user_id
       and p.valid @> now()
       and u.kind = 'internal'
       and u.status in ('active', 'invited')
       and u.id <> p_user_id
  ),
  paged_reports as (
    select * from all_reports
     order by display_name asc, user_id asc
     limit v_reports_size
     offset v_reports_offset
  ),
  report_child_counts as (
    select sp.line_manager_id as manager_id, count(*)::bigint as cnt
      from iam.staff_position sp
      join iam.app_user ru on ru.id = sp.user_id
     where sp.line_manager_id in (select user_id from paged_reports)
       and sp.valid @> now()
       and ru.kind = 'internal'
       and ru.status in ('active', 'invited')
     group by sp.line_manager_id
  ),
  final_reports as (
    select pr.*, coalesce(rcc.cnt, 0) as direct_reports_count
      from paged_reports pr
      left join report_child_counts rcc on rcc.manager_id = pr.user_id
     order by pr.display_name asc, pr.user_id asc
  )
  select (select count(*) from all_reports),
         coalesce((select jsonb_agg(to_jsonb(final_reports)) from final_reports), '[]'::jsonb)
    into v_reports_total, v_reports_rows;

  -- Peers (paginated)
  if v_manager_id is null then
    v_peers_total := 0;
    v_peers_rows := '[]'::jsonb;
  else
    with all_peers as (
      select u.id as user_id,
             u.display_name,
             u.email,
             p.job_title_code,
             jt.label_en as job_title,
             p.job_family,
             p.unit_id,
             ou.code as unit_code,
             ou.name as unit_name,
             ou.unit_type,
             p.line_manager_id
        from iam.staff_position p
        join iam.app_user u on u.id = p.user_id
        left join iam.job_title jt on jt.code = p.job_title_code
        left join core.org_unit ou on ou.id = p.unit_id
       where p.line_manager_id = v_manager_id
         and p.user_id <> p_user_id
         and p.valid @> now()
         and u.kind = 'internal'
         and u.status in ('active', 'invited')
    ),
    paged_peers as (
      select * from all_peers
       order by display_name asc, user_id asc
       limit v_peers_size
       offset v_peers_offset
    ),
    peer_child_counts as (
      select sp.line_manager_id as manager_id, count(*)::bigint as cnt
        from iam.staff_position sp
        join iam.app_user ru on ru.id = sp.user_id
       where sp.line_manager_id in (select user_id from paged_peers)
         and sp.valid @> now()
         and ru.kind = 'internal'
         and ru.status in ('active', 'invited')
       group by sp.line_manager_id
    ),
    final_peers as (
      select pp.*, coalesce(pcc.cnt, 0) as direct_reports_count
        from paged_peers pp
        left join peer_child_counts pcc on pcc.manager_id = pp.user_id
       order by pp.display_name asc, pp.user_id asc
    )
    select (select count(*) from all_peers),
           coalesce((select jsonb_agg(to_jsonb(final_peers)) from final_peers), '[]'::jsonb)
      into v_peers_total, v_peers_rows;
  end if;

  return jsonb_build_object(
    'person', v_person,
    'management_chain', v_chain,
    'direct_reports', jsonb_build_object(
      'total_count', coalesce(v_reports_total, 0),
      'page', v_reports_page,
      'page_size', v_reports_size,
      'rows', v_reports_rows
    ),
    'peers', jsonb_build_object(
      'total_count', coalesce(v_peers_total, 0),
      'page', v_peers_page,
      'page_size', v_peers_size,
      'rows', v_peers_rows
    )
  );
end;
$$;

revoke all on function api.org_chart_unit_branch(uuid, text, int) from public;
revoke all on function api.org_chart_search_staff(uuid, boolean, text, text, text, int, int) from public;
revoke all on function api.org_chart_person_focus(uuid, int, int, int, int) from public;
grant execute on function api.org_chart_unit_branch(uuid, text, int) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function api.org_chart_search_staff(uuid, boolean, text, text, text, int, int) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function api.org_chart_person_focus(uuid, int, int, int, int) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- R-24 / RLS-01: Allows an organization's org_admin (or internal manager/sysadmin)
-- to configure which fleet.ship_party roles are visible in the client portal.
create function api.organization_portal_visibility_set(
  p_org_id uuid,
  p_party_roles text[],
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.active_role();
  v_org party.organization;
  v_clean_roles text[];
  v_allowed text[] := array[
    'registered_owner', 'bareboat_charterer', 'doc_company', 'ism_manager',
    'isps_operator', 'commercial_operator', 'builder', 'agent', 'mlc_owner'
  ]::text[];
begin
  if private.uid() is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_org from party.organization where id = p_org_id for update;
  if not found then
    raise exception 'organization_not_found' using errcode = 'P0002';
  end if;

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_admin_org_ids())) then
      raise exception 'org_admin_required' using errcode = '42501';
    end if;
  elsif v_role in ('int_manager', 'int_sysadmin') then
    if v_org.responsible_office_unit_id is not null then
      perform private.assert_in_scope(v_org.responsible_office_unit_id);
    end if;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select coalesce(array_agg(distinct r order by r), '{}'::text[])
    into v_clean_roles
    from unnest(coalesce(p_party_roles, '{}'::text[])) as r;

  if not (v_clean_roles <@ v_allowed) then
    raise exception 'invalid_party_role' using errcode = '22023';
  end if;

  perform private.set_change_context(btrim(p_reason), p_org_id);

  update party.organization
     set portal_visible_party_roles = v_clean_roles,
         updated_by = private.uid()
   where id = p_org_id;

  perform private.emit_event(
    'party.organization.portal_visibility_updated', 'success', 'organization', p_org_id,
    v_org.responsible_office_unit_id, btrim(p_reason),
    jsonb_build_object(
      'previous_roles', to_jsonb(v_org.portal_visible_party_roles),
      'portal_visible_party_roles', to_jsonb(v_clean_roles)
    )
  );

  return p_org_id;
end;
$$;

revoke all on function api.organization_portal_visibility_set(uuid, text[], text) from public;
grant execute on function api.organization_portal_visibility_set(uuid, text[], text) to
  ext_user, int_manager, int_sysadmin;
