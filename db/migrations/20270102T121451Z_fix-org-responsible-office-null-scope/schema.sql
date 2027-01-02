-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION organization_set_responsible_office(
    p_org_id uuid,
    p_responsible_office_unit_id uuid,
    p_reason text DEFAULT 'Updated company responsible office'
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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
