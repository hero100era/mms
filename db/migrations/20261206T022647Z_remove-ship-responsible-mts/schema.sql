-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION mts_unit_for_office(
    p_office_unit_id uuid
)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  with recursive ancestors(id, parent_id, depth) as (
    select u.id, u.parent_id, 0
      from core.org_unit u
     where u.id = p_office_unit_id
       and u.active is true
    union all
    select p.id, p.parent_id, a.depth + 1
      from core.org_unit p
      join ancestors a on p.id = a.parent_id
     where p.active is true
  )
  select m.id
    from ancestors a
    join core.org_unit_coverage c on c.covered_unit_id = a.id
    join core.org_unit m on m.id = c.unit_id
   where c.valid @> now()
     and m.unit_type = 'mts_centre'
     and m.active is true
   order by a.depth asc, m.code asc
   limit 1;
$$;

REVOKE EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_viewer;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER TABLE ship DROP COLUMN responsible_mts_unit_id;

DROP INDEX IF EXISTS ship_responsible_mts_ix;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_responsible_mts_unit_id uuid, p_parties jsonb, p_responsible_office_unit_id uuid) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_responsible_mts_unit_id uuid, p_parties jsonb, p_responsible_office_unit_id uuid) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_responsible_mts_unit_id uuid, p_parties jsonb, p_responsible_office_unit_id uuid) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_responsible_mts_unit_id uuid, p_parties jsonb, p_responsible_office_unit_id uuid) FROM int_manager;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_responsible_mts_unit_id uuid, p_parties jsonb, p_responsible_office_unit_id uuid) FROM int_surveyor;

DROP FUNCTION IF EXISTS ship_create(text, text, text, text, text, text, text, text, text, text, numeric, integer, integer, text, text, text, uuid, jsonb, uuid);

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
  v_responsible_office_unit_id uuid := p_responsible_office_unit_id;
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

  if jsonb_typeof(v_parties) <> 'array' then
    raise exception 'invalid_parties_payload' using errcode = '22023';
  end if;

  if v_responsible_office_unit_id is null then
    select o.responsible_office_unit_id
      into v_responsible_office_unit_id
      from jsonb_array_elements(v_parties) with ordinality as elem(val, idx)
      join party.organization o
        on o.id::text = lower(nullif(btrim(coalesce(elem.val ->> 'org_id', '')), ''))
       and o.status = 'active'
      join core.org_unit u
        on u.id = o.responsible_office_unit_id
       and u.unit_type in ('station', 'regional_office')
       and u.active is true
     where jsonb_typeof(elem.val) = 'object'
     order by case coalesce(nullif(lower(btrim(elem.val ->> 'party_role')), ''), 'registered_owner')
       when 'doc_company' then 1
       when 'ism_manager' then 2
       when 'registered_owner' then 3
       else 4
     end, elem.idx
     limit 1;
  end if;

  if v_responsible_office_unit_id is not null
     and not exists (
       select 1 from core.org_unit
        where id = v_responsible_office_unit_id
          and unit_type in ('station', 'regional_office')
          and active is true
     ) then
    raise exception 'responsible_office_must_be_station_or_regional_office' using errcode = '23514';
  end if;
  if v_role <> 'int_sysadmin' then
    if v_responsible_office_unit_id is not null then
      if not exists (
        select 1
        from iam.role_assignment a
        where a.user_id = private.uid()
          and a.db_role = v_role
          and a.revoked_at is null
          and a.valid @> now()
          and (
            a.scope_type = 'global'
            or v_responsible_office_unit_id = a.scope_unit_id
            or v_responsible_office_unit_id in (
              select d.id
              from core.org_unit_descendants(array[a.scope_unit_id]) d
            )
            or exists (
              select 1
              from core.org_unit_coverage c
              where c.unit_id = a.scope_unit_id
                and c.valid @> now()
                and v_responsible_office_unit_id in (
                  select d.id
                  from core.org_unit_descendants(array[c.covered_unit_id]) d
                )
            )
          )
      ) then
        raise exception 'out_of_scope' using errcode = '42501';
      end if;
    elsif not exists (select 1 from private.my_scope() where is_global) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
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
    v_responsible_office_unit_id,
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
    v_responsible_office_unit_id,
    null,
    jsonb_build_object(
      'imo_number', v_imo,
      'name', v_name,
      'flag_code', v_flag,
      'type_iacs', v_type_iacs,
      'responsible_office_unit_id', v_responsible_office_unit_id,
      'party_count', jsonb_array_length(v_parties)
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE VIEW ships WITH (security_invoker=true) AS
 SELECT s.id,
    s.imo_number,
    s.name,
    s.type_iacs,
    s.type_mms,
    s.type_other,
    s.flag_code,
    s.gross_tonnage,
    s.build_year,
    s.status,
    private.mts_unit_for_office(s.responsible_office_unit_id) AS responsible_mts_unit_id,
    s.responsible_office_unit_id,
    s.created_at,
    s.updated_at,
    s.class_number,
    s.previous_names,
    s.build_date,
    s.commissioning_date,
    s.keel_laid_date,
    s.contract_date,
    s.class_entry_date,
    s.administration_type,
    s.classed_by,
    s.port_of_registry,
    s.date_of_registry,
    s.registry_number,
    s.call_sign,
    s.official_number,
    s.signal_letter,
    s.mmsi_number,
    s.class_status,
    s.main_class,
    s.dual_class,
    s.net_tons,
    s.national_tons,
    s.deadweight,
    s.light_ship,
    s.ballast_capacity,
    s.equipment_number,
    s.length,
    s.length_oa,
    s.length_bp,
    s.moulded_depth,
    s.moulded_breadth,
    s.moulded_draft,
    s.design_draft,
    s.breakdown_template_id,
    s.is_active,
    private.org_unit_name(private.mts_unit_for_office(s.responsible_office_unit_id)) AS responsible_mts_unit_name,
    private.org_unit_name(s.responsible_office_unit_id) AS responsible_office_unit_name,
    f.fullname AS flag_name,
    vt.name AS type_iacs_name,
    vtm.name AS type_mms_name,
    cs.name AS class_status_name,
    ss.name AS ship_status_name
   FROM fleet.ship s
     LEFT JOIN core.flag f ON f.code::text = s.flag_code::text
     LEFT JOIN core.vessel_type_iacs vt ON vt.code::text = s.type_iacs::text
     LEFT JOIN core.vessel_type_mms vtm ON vtm.code::text = s.type_mms::text
     LEFT JOIN core.class_status cs ON cs.code::text = s.class_status::text
     LEFT JOIN core.ship_status ss ON ss.code::text = s.status::text;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION ship_certificate_create(
    p_ship_id uuid,
    p_cert_code text,
    p_issue_date date,
    p_issuing_society_code text DEFAULT 'CCS',
    p_status text DEFAULT 'V',
    p_validity_type text DEFAULT 'F',
    p_category text DEFAULT 'IC',
    p_internal_category text DEFAULT 'ST',
    p_expiry_date date DEFAULT NULL,
    p_extended_date date DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_remarks text DEFAULT NULL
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
  v_ship fleet.ship;
  v_cert_desc text;
  v_desc text;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_authority('certificate.issue');

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  if v_role <> 'int_sysadmin' then
    if v_ship.responsible_office_unit_id is not null then
      perform private.assert_in_scope(v_ship.responsible_office_unit_id);
    elsif not exists (select 1 from private.my_scope() where is_global) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;

  select description into v_cert_desc
    from core.certificate_type
   where code = p_cert_code;
  if not found then
    raise exception 'certificate_type_not_found' using errcode = 'P0002';
  end if;

  if p_issue_date is null then
    raise exception 'issue_date_required' using errcode = '22023';
  end if;
  if p_expiry_date is not null and p_expiry_date < p_issue_date then
    raise exception 'invalid_dates: expiry_date must be >= issue_date' using errcode = '22023';
  end if;
  if p_extended_date is not null and p_expiry_date is not null and p_extended_date < p_expiry_date then
    raise exception 'invalid_dates: extended_date must be >= expiry_date' using errcode = '22023';
  end if;

  v_desc := left(coalesce(nullif(btrim(p_description), ''), v_cert_desc), 120);

  perform private.set_change_context('Recorded vessel certificate');

  insert into fleet.certificate (
    ship_id,
    status,
    remarks,
    issuing_society_code,
    cert_code,
    validity_type,
    category,
    internal_category,
    description,
    issue_date,
    expiry_date,
    extended_date,
    created_by,
    updated_by
  ) values (
    p_ship_id,
    coalesce(nullif(btrim(p_status), ''), 'V'),
    nullif(btrim(p_remarks), ''),
    coalesce(nullif(btrim(p_issuing_society_code), ''), 'CCS'),
    p_cert_code,
    coalesce(nullif(btrim(p_validity_type), ''), 'F'),
    coalesce(nullif(btrim(p_category), ''), 'IC'),
    coalesce(nullif(btrim(p_internal_category), ''), 'ST'),
    v_desc,
    p_issue_date,
    p_expiry_date,
    p_extended_date,
    private.uid(),
    private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'fleet.certificate.created',
    'success',
    'certificate',
    v_id,
    v_ship.responsible_office_unit_id,
    null,
    jsonb_build_object(
      'ship_id', p_ship_id,
      'cert_code', p_cert_code,
      'issue_date', p_issue_date,
      'expiry_date', p_expiry_date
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

CREATE OR REPLACE FUNCTION ship_survey_audit_create(
    p_ship_id uuid,
    p_last_held_date date,
    p_place_held text,
    p_certificate_id uuid DEFAULT NULL,
    p_survey_catalog_id integer DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_next_due_date date DEFAULT NULL,
    p_range_from_date date DEFAULT NULL,
    p_range_to_date date DEFAULT NULL,
    p_postponement_date date DEFAULT NULL,
    p_schedule_status text DEFAULT NULL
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
  v_ship fleet.ship;
  v_cert_type_code varchar(10);
  v_catalog_name text;
  v_desc text;
  v_place text := left(nullif(btrim(p_place_held), ''), 50);
  v_status text := nullif(btrim(p_schedule_status), '');
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_authority('fleet.survey_audit.create');

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  if v_role <> 'int_sysadmin' then
    if v_ship.responsible_office_unit_id is not null then
      perform private.assert_in_scope(v_ship.responsible_office_unit_id);
    elsif not exists (select 1 from private.my_scope() where is_global) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;

  if p_last_held_date is null then
    raise exception 'last_held_date_required' using errcode = '22023';
  end if;
  if v_place is null then
    raise exception 'place_held_required' using errcode = '22023';
  end if;
  if p_range_from_date is not null and p_range_to_date is not null and p_range_to_date < p_range_from_date then
    raise exception 'invalid_window_range: range_to_date must be >= range_from_date' using errcode = '22023';
  end if;

  if p_certificate_id is not null then
    select cert_code into v_cert_type_code
      from fleet.certificate
     where id = p_certificate_id and ship_id = p_ship_id;
    if not found then
      raise exception 'certificate_not_found' using errcode = 'P0002';
    end if;
  end if;

  if p_survey_catalog_id is not null then
    select name into v_catalog_name
      from core.survey_audit_catalog
     where id = p_survey_catalog_id;
    if not found then
      raise exception 'survey_catalog_not_found' using errcode = 'P0002';
    end if;
  end if;

  v_desc := left(coalesce(nullif(btrim(p_description), ''), v_catalog_name), 120);
  if v_desc is null then
    raise exception 'description_required' using errcode = '22023';
  end if;

  if v_status is null then
    if p_postponement_date is not null and current_date <= p_postponement_date and p_next_due_date is not null and current_date > p_next_due_date then
      v_status := 'PP';
    elsif coalesce(p_postponement_date, p_range_to_date, p_next_due_date) is not null
          and current_date > coalesce(p_postponement_date, p_range_to_date, p_next_due_date) then
      v_status := 'O';
    elsif (p_range_from_date is not null and current_date >= p_range_from_date)
          or (p_next_due_date is not null and current_date >= p_next_due_date) then
      v_status := 'D';
    else
      v_status := 'B';
    end if;
  end if;

  perform private.set_change_context('Recorded vessel survey or audit schedule');

  insert into fleet.survey_audit (
    ship_id,
    certificate_type_code,
    certificate_id,
    survey_catalog_id,
    description,
    last_held_date,
    place_held,
    next_due_date,
    postponement_date,
    schedule_status,
    range_from_date,
    range_to_date,
    created_by,
    updated_by
  ) values (
    p_ship_id,
    v_cert_type_code,
    p_certificate_id,
    p_survey_catalog_id,
    v_desc,
    p_last_held_date,
    v_place,
    p_next_due_date,
    p_postponement_date,
    v_status,
    p_range_from_date,
    p_range_to_date,
    private.uid(),
    private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'fleet.survey_audit.created',
    'success',
    'survey_audit',
    v_id,
    v_ship.responsible_office_unit_id,
    null,
    jsonb_build_object(
      'ship_id', p_ship_id,
      'certificate_id', p_certificate_id,
      'survey_catalog_id', p_survey_catalog_id,
      'schedule_status', v_status,
      'next_due_date', p_next_due_date
    )
  );

  return v_id;
end;
$$;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) TO int_surveyor;

GRANT SELECT ON TABLE ships TO ext_user;

GRANT SELECT ON TABLE ships TO int_auditor;

GRANT SELECT ON TABLE ships TO int_compliance;

GRANT SELECT ON TABLE ships TO int_coordinator;

GRANT SELECT ON TABLE ships TO int_finance;

GRANT SELECT ON TABLE ships TO int_hr;

GRANT SELECT ON TABLE ships TO int_manager;

GRANT SELECT ON TABLE ships TO int_surveyor;

GRANT SELECT ON TABLE ships TO int_sysadmin;

GRANT SELECT ON TABLE ships TO int_viewer;
