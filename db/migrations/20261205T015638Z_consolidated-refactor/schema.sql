-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION ship_detail(
    p_ship_id uuid
)
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  select case
    when exists (select 1 from api.ships s where s.id = p_ship_id) then
      jsonb_build_object(
        'ship', (select to_jsonb(s) from api.ships s where s.id = p_ship_id),
        'parties', coalesce((
          select jsonb_agg(to_jsonb(p) order by p.party_role)
          from api.ship_parties p
          where p.ship_id = p_ship_id
        ), '[]'::jsonb),
        'notations', coalesce((
          select jsonb_agg(to_jsonb(n) order by n.display_order)
          from api.ship_class_notations n
          where n.ship_id = p_ship_id
        ), '[]'::jsonb),
        'certificates', coalesce((
          select jsonb_agg(to_jsonb(c) order by c.expiry_date)
          from api.ship_certificates c
          where c.ship_id = p_ship_id
        ), '[]'::jsonb),
        'surveyAudits', coalesce((
          select jsonb_agg(to_jsonb(a) order by a.next_due_date)
          from api.ship_survey_audits a
          where a.ship_id = p_ship_id
        ), '[]'::jsonb),
        'findings', coalesce((
          select jsonb_agg(to_jsonb(f) order by f.date_issued desc)
          from api.ship_finding_comments f
          where f.ship_id = p_ship_id
        ), '[]'::jsonb),
        'breakdowns', coalesce((
          select jsonb_agg(to_jsonb(b) order by b.revision desc)
          from api.ship_breakdowns b
          where b.ship_id = p_ship_id
        ), '[]'::jsonb),
        'breakdownNodes', coalesce((
          select jsonb_agg(to_jsonb(n) order by n.level, n.sort_order)
          from api.ship_breakdown_nodes n
          where n.ship_id = p_ship_id
        ), '[]'::jsonb),
        'breakdownParticulars', coalesce((
          select jsonb_agg(to_jsonb(p) order by p.sort_order)
          from api.ship_breakdown_node_particulars p
          where p.ship_id = p_ship_id
        ), '[]'::jsonb),
        'surveyRequests', coalesce((
          select jsonb_agg(to_jsonb(r) order by r.created_at desc)
          from api.survey_requests r
          where r.ship_id = p_ship_id
        ), '[]'::jsonb)
      )
    else null
  end;
$$;

REVOKE EXECUTE ON FUNCTION ship_detail(p_ship_id uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION ship_create(
    p_imo_number text,
    p_name text,
    p_flag_code text DEFAULT 'PA',
    p_type_iacs text DEFAULT 'BC',
    p_type_mms text DEFAULT 'OC',
    p_status text DEFAULT 'in_service',
    p_administration_type text DEFAULT 'C',
    p_classed_by text DEFAULT NULL,
    p_class_status text DEFAULT NULL,
    p_main_class text DEFAULT NULL,
    p_gross_tonnage numeric DEFAULT NULL,
    p_deadweight integer DEFAULT NULL,
    p_build_year integer DEFAULT NULL,
    p_port_of_registry text DEFAULT NULL,
    p_call_sign text DEFAULT NULL,
    p_mmsi_number text DEFAULT NULL,
    p_responsible_mts_unit_id uuid DEFAULT NULL,
    p_parties jsonb DEFAULT '[]',
    p_responsible_office_unit_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_role text := coalesce(private.active_role(), '');
  v_imo text := btrim(coalesce(p_imo_number, ''));
  v_name text := btrim(coalesce(p_name, ''));
  v_flag text := coalesce(nullif(upper(btrim(p_flag_code)), ''), 'PA');
  v_type_iacs text := coalesce(nullif(upper(btrim(p_type_iacs)), ''), 'BC');
  v_type_mms text := coalesce(nullif(upper(btrim(p_type_mms)), ''), 'OC');
  v_status text := coalesce(nullif(lower(btrim(p_status)), ''), 'in_service');
  v_admin_type text := coalesce(nullif(upper(btrim(p_administration_type)), ''), 'C');
  v_classed_by text := nullif(upper(btrim(p_classed_by)), '');
  v_class_status text := nullif(upper(btrim(p_class_status)), '');
  v_main_class text := left(nullif(btrim(p_main_class), ''), 30);
  v_port text := left(nullif(btrim(p_port_of_registry), ''), 50);
  v_call_sign text := left(nullif(upper(btrim(p_call_sign)), ''), 10);
  v_mmsi text := left(nullif(btrim(p_mmsi_number), ''), 10);
  v_parties jsonb := coalesce(p_parties, '[]'::jsonb);
  v_party jsonb;
  v_party_org_text text;
  v_party_org_id uuid;
  v_party_role text;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_authority('fleet.ship.create');

  if v_name = '' then
    raise exception 'ship_name_required' using errcode = '22023';
  end if;
  if v_imo !~ '^[0-9]{7}$' then
    raise exception 'invalid_imo_number' using errcode = '22023';
  end if;
  if exists (select 1 from fleet.ship where imo_number = v_imo) then
    raise exception 'imo_number_already_exists' using errcode = '23505';
  end if;

  if not exists (select 1 from core.flag where code = v_flag and is_active is true) then
    raise exception 'flag_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.vessel_type_iacs where code = v_type_iacs) then
    raise exception 'vessel_type_iacs_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.vessel_type_mms where code = v_type_mms) then
    raise exception 'vessel_type_mms_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.ship_status where code = v_status) then
    raise exception 'ship_status_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.administration_type where code = v_admin_type) then
    raise exception 'administration_type_not_found' using errcode = 'P0002';
  end if;

  if v_classed_by is not null and not exists (select 1 from core.classification_society where code = v_classed_by) then
    raise exception 'classification_society_not_found' using errcode = 'P0002';
  end if;
  if v_class_status is not null and not exists (select 1 from core.class_status where code = v_class_status) then
    raise exception 'class_status_not_found' using errcode = 'P0002';
  end if;

  if p_gross_tonnage is not null and p_gross_tonnage <= 0 then
    raise exception 'invalid_gross_tonnage' using errcode = '22023';
  end if;
  if p_deadweight is not null and p_deadweight <= 0 then
    raise exception 'invalid_deadweight' using errcode = '22023';
  end if;
  if p_build_year is not null and (p_build_year < 1900 or p_build_year > 2100) then
    raise exception 'invalid_build_year' using errcode = '22023';
  end if;

  if p_responsible_mts_unit_id is not null
     and not exists (select 1 from core.org_unit where id = p_responsible_mts_unit_id and active is true) then
    raise exception 'org_unit_not_found' using errcode = 'P0002';
  end if;
  if p_responsible_office_unit_id is not null
     and not exists (
       select 1 from core.org_unit
        where id = p_responsible_office_unit_id
          and unit_type in ('station', 'regional_office')
          and active is true
     ) then
    raise exception 'responsible_office_must_be_station_or_regional_office' using errcode = '23514';
  end if;
  if v_role <> 'int_sysadmin' then
    if p_responsible_office_unit_id is not null then
      if not exists (
        select 1
        from iam.role_assignment a
        where a.user_id = private.uid()
          and a.db_role = v_role
          and a.revoked_at is null
          and a.valid @> now()
          and (
            a.scope_type = 'global'
            or p_responsible_office_unit_id = a.scope_unit_id
            or p_responsible_office_unit_id in (
              select d.id
              from core.org_unit_descendants(array[a.scope_unit_id]) d
            )
            or exists (
              select 1
              from core.org_unit_coverage c
              where c.unit_id = a.scope_unit_id
                and c.valid @> now()
                and p_responsible_office_unit_id in (
                  select d.id
                  from core.org_unit_descendants(array[c.covered_unit_id]) d
                )
            )
          )
      ) then
        raise exception 'out_of_scope' using errcode = '42501';
      end if;
    end if;
    if p_responsible_mts_unit_id is not null then
      perform private.assert_in_scope(p_responsible_mts_unit_id);
    end if;
    if p_responsible_office_unit_id is null
       and p_responsible_mts_unit_id is null
       and not exists (select 1 from private.my_scope() where is_global) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;

  if jsonb_typeof(v_parties) <> 'array' then
    raise exception 'invalid_parties_payload' using errcode = '22023';
  end if;

  perform private.set_change_context('Registered vessel in fleet database');

  insert into fleet.ship (
    imo_number,
    name,
    flag_code,
    type_iacs,
    type_mms,
    status,
    administration_type,
    classed_by,
    class_status,
    main_class,
    gross_tonnage,
    deadweight,
    build_year,
    port_of_registry,
    call_sign,
    mmsi_number,
    responsible_mts_unit_id,
    responsible_office_unit_id,
    created_by,
    updated_by
  ) values (
    v_imo,
    v_name,
    v_flag,
    v_type_iacs,
    v_type_mms,
    v_status,
    v_admin_type,
    v_classed_by,
    v_class_status,
    v_main_class,
    p_gross_tonnage,
    p_deadweight,
    p_build_year,
    v_port,
    v_call_sign,
    v_mmsi,
    p_responsible_mts_unit_id,
    p_responsible_office_unit_id,
    private.uid(),
    private.uid()
  ) returning id into v_id;

  for v_party in select value from jsonb_array_elements(v_parties) loop
    if jsonb_typeof(v_party) <> 'object' then
      raise exception 'invalid_parties_payload' using errcode = '22023';
    end if;

    v_party_org_text := nullif(btrim(coalesce(v_party ->> 'org_id', '')), '');
    if v_party_org_text is null
       or v_party_org_text !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;
    v_party_org_id := v_party_org_text::uuid;

    if not exists (select 1 from party.organization where id = v_party_org_id and status = 'active') then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;

    v_party_role := coalesce(nullif(lower(btrim(v_party ->> 'party_role')), ''), 'registered_owner');
    if v_party_role not in (
      'registered_owner',
      'bareboat_charterer',
      'doc_company',
      'ism_manager',
      'isps_operator',
      'commercial_operator',
      'builder',
      'agent',
      'mlc_owner'
    ) then
      raise exception 'invalid_party_role' using errcode = '22023';
    end if;

    if exists (
      select 1 from fleet.ship_party
       where ship_id = v_id
         and org_id = v_party_org_id
         and party_role = v_party_role
    ) then
      raise exception 'duplicate_ship_party' using errcode = '23505';
    end if;

    insert into fleet.ship_party (
      ship_id,
      org_id,
      party_role,
      created_by,
      updated_by
    ) values (
      v_id,
      v_party_org_id,
      v_party_role,
      private.uid(),
      private.uid()
    );
  end loop;

  perform private.emit_event(
    'fleet.ship.registered',
    'success',
    'ship',
    v_id,
    coalesce(p_responsible_office_unit_id, p_responsible_mts_unit_id),
    null,
    jsonb_build_object(
      'imo_number', v_imo,
      'name', v_name,
      'flag_code', v_flag,
      'type_iacs', v_type_iacs,
      'responsible_office_unit_id', p_responsible_office_unit_id,
      'party_count', jsonb_array_length(v_parties)
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_set_responsible_office(
    p_ship_id uuid,
    p_responsible_office_unit_id uuid,
    p_reason text DEFAULT 'Updated vessel responsible office'
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Updated vessel responsible office');
  v_ship fleet.ship;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_authority('fleet.ship.responsible_office.set');

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if v_role <> 'int_sysadmin' then
    if v_ship.responsible_office_unit_id is not null then
      perform private.assert_in_scope(v_ship.responsible_office_unit_id);
    elsif v_ship.responsible_mts_unit_id is not null then
      perform private.assert_in_scope(v_ship.responsible_mts_unit_id);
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

  if v_role <> 'int_sysadmin' then
    if p_responsible_office_unit_id is not null then
      if not exists (
        select 1
        from iam.role_assignment a
        where a.user_id = private.uid()
          and a.db_role = v_role
          and a.revoked_at is null
          and a.valid @> now()
          and (
            a.scope_type = 'global'
            or p_responsible_office_unit_id = a.scope_unit_id
            or p_responsible_office_unit_id in (
              select d.id
              from core.org_unit_descendants(array[a.scope_unit_id]) d
            )
            or exists (
              select 1
              from core.org_unit_coverage c
              where c.unit_id = a.scope_unit_id
                and c.valid @> now()
                and p_responsible_office_unit_id in (
                  select d.id
                  from core.org_unit_descendants(array[c.covered_unit_id]) d
                )
            )
          )
      ) then
        raise exception 'out_of_scope' using errcode = '42501';
      end if;
    elsif v_ship.responsible_mts_unit_id is not null then
      perform private.assert_in_scope(v_ship.responsible_mts_unit_id);
    end if;
  end if;

  perform private.set_change_context(v_reason);

  update fleet.ship
     set responsible_office_unit_id = p_responsible_office_unit_id,
         updated_by = private.uid()
   where id = p_ship_id;

  perform private.emit_event(
    'fleet.ship.responsible_office_changed',
    'success',
    'ship',
    p_ship_id,
    coalesce(p_responsible_office_unit_id, v_ship.responsible_office_unit_id),
    v_reason,
    jsonb_build_object(
      'imo_number', v_ship.imo_number,
      'previous_office_unit_id', v_ship.responsible_office_unit_id,
      'new_office_unit_id', p_responsible_office_unit_id
    )
  );
end;
$$;

GRANT EXECUTE ON FUNCTION ship_detail(p_ship_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_detail(p_ship_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_detail(p_ship_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_detail(p_ship_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_detail(p_ship_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_detail(p_ship_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_detail(p_ship_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_detail(p_ship_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_detail(p_ship_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_detail(p_ship_id uuid) TO int_viewer;

GRANT SELECT ON TABLE audit_events TO int_auditor;

GRANT SELECT ON TABLE audit_events TO int_coordinator;

GRANT SELECT ON TABLE audit_events TO int_surveyor;

GRANT SELECT ON TABLE audit_events TO int_viewer;
