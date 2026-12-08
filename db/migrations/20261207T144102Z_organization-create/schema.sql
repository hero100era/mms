-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION organization_create(
    p_name text,
    p_org_type text DEFAULT 'company',
    p_responsible_office_unit_id uuid DEFAULT NULL,
    p_reason text DEFAULT 'Registered company'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

REVOKE EXECUTE ON FUNCTION organization_create(p_name text, p_org_type text, p_responsible_office_unit_id uuid, p_reason text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION organization_create(p_name text, p_org_type text, p_responsible_office_unit_id uuid, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION organization_create(p_name text, p_org_type text, p_responsible_office_unit_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION organization_create(p_name text, p_org_type text, p_responsible_office_unit_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION organization_create(p_name text, p_org_type text, p_responsible_office_unit_id uuid, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION organization_create(p_name text, p_org_type text, p_responsible_office_unit_id uuid, p_reason text) TO int_sysadmin;
