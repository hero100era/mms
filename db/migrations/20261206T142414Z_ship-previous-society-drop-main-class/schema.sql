-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER TABLE ship DROP COLUMN main_class;

ALTER TABLE ship
ADD COLUMN previous_society varchar(20) CONSTRAINT ship_previous_society_fkey REFERENCES core.classification_society (code);

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) FROM int_manager;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) FROM int_surveyor;

DROP FUNCTION IF EXISTS ship_create(text, text, text, text, text, text, text, text, text, text, numeric, integer, integer, text, text, text, jsonb, uuid);

CREATE OR REPLACE FUNCTION ship_create(
    p_imo_number text,
    p_name text,
    p_flag_code text DEFAULT 'PA',
    p_type_iacs text DEFAULT 'BC',
    p_type_mms text DEFAULT 'OC',
    p_type_other text DEFAULT NULL,
    p_status text DEFAULT 'in_service',
    p_administration_type text DEFAULT 'C',
    p_classed_by text DEFAULT NULL,
    p_previous_society text DEFAULT NULL,
    p_dual_class text DEFAULT NULL,
    p_class_status text DEFAULT NULL,
    p_class_entry_date date DEFAULT NULL,
    p_previous_names text DEFAULT NULL,
    p_gross_tonnage numeric DEFAULT NULL,
    p_net_tons numeric DEFAULT NULL,
    p_national_tons numeric DEFAULT NULL,
    p_deadweight integer DEFAULT NULL,
    p_light_ship numeric DEFAULT NULL,
    p_ballast_capacity numeric DEFAULT NULL,
    p_equipment_number integer DEFAULT NULL,
    p_length numeric DEFAULT NULL,
    p_length_oa numeric DEFAULT NULL,
    p_length_bp numeric DEFAULT NULL,
    p_moulded_breadth numeric DEFAULT NULL,
    p_moulded_depth numeric DEFAULT NULL,
    p_moulded_draft numeric DEFAULT NULL,
    p_design_draft numeric DEFAULT NULL,
    p_build_year integer DEFAULT NULL,
    p_build_date date DEFAULT NULL,
    p_contract_date date DEFAULT NULL,
    p_keel_laid_date date DEFAULT NULL,
    p_commissioning_date date DEFAULT NULL,
    p_port_of_registry text DEFAULT NULL,
    p_date_of_registry date DEFAULT NULL,
    p_registry_number text DEFAULT NULL,
    p_official_number text DEFAULT NULL,
    p_call_sign text DEFAULT NULL,
    p_signal_letter text DEFAULT NULL,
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
  v_previous_names text := left(nullif(btrim(p_previous_names), ''), 500);
  v_flag text := coalesce(nullif(upper(btrim(p_flag_code)), ''), 'PA');
  v_type_iacs text := coalesce(nullif(upper(btrim(p_type_iacs)), ''), 'BC');
  v_type_mms text := coalesce(nullif(upper(btrim(p_type_mms)), ''), 'OC');
  v_type_other text := left(nullif(btrim(p_type_other), ''), 50);
  v_status text := coalesce(nullif(lower(btrim(p_status)), ''), 'in_service');
  v_admin_type text := coalesce(nullif(upper(btrim(p_administration_type)), ''), 'C');
  v_classed_by text := nullif(upper(btrim(p_classed_by)), '');
  v_previous_society text := nullif(upper(btrim(p_previous_society)), '');
  v_dual_class text := nullif(upper(btrim(p_dual_class)), '');
  v_class_status text := nullif(upper(btrim(p_class_status)), '');
  v_port text := left(nullif(btrim(p_port_of_registry), ''), 50);
  v_registry_number text := left(nullif(upper(btrim(p_registry_number)), ''), 20);
  v_official_number text := left(nullif(upper(btrim(p_official_number)), ''), 10);
  v_call_sign text := left(nullif(upper(btrim(p_call_sign)), ''), 10);
  v_signal_letter text := left(nullif(upper(btrim(p_signal_letter)), ''), 10);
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
  if v_previous_society is not null and not exists (select 1 from core.classification_society where code = v_previous_society) then
    raise exception 'previous_society_not_found' using errcode = 'P0002';
  end if;
  if v_dual_class is not null and not exists (select 1 from core.classification_society where code = v_dual_class) then
    raise exception 'dual_class_society_not_found' using errcode = 'P0002';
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
  if (p_net_tons is not null and p_net_tons < 0)
     or (p_national_tons is not null and p_national_tons < 0)
     or (p_light_ship is not null and p_light_ship < 0)
     or (p_ballast_capacity is not null and p_ballast_capacity < 0)
     or (p_equipment_number is not null and p_equipment_number < 0)
     or (p_length is not null and p_length < 0)
     or (p_length_oa is not null and p_length_oa < 0)
     or (p_length_bp is not null and p_length_bp < 0)
     or (p_moulded_breadth is not null and p_moulded_breadth < 0)
     or (p_moulded_depth is not null and p_moulded_depth < 0)
     or (p_moulded_draft is not null and p_moulded_draft < 0)
     or (p_design_draft is not null and p_design_draft < 0) then
    raise exception 'invalid_ship_particular' using errcode = '22023';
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
    previous_names,
    flag_code,
    type_iacs,
    type_mms,
    type_other,
    status,
    administration_type,
    classed_by,
    previous_society,
    dual_class,
    class_status,
    class_entry_date,
    gross_tonnage,
    net_tons,
    national_tons,
    deadweight,
    light_ship,
    ballast_capacity,
    equipment_number,
    length,
    length_oa,
    length_bp,
    moulded_breadth,
    moulded_depth,
    moulded_draft,
    design_draft,
    build_year,
    build_date,
    contract_date,
    keel_laid_date,
    commissioning_date,
    port_of_registry,
    date_of_registry,
    registry_number,
    official_number,
    call_sign,
    signal_letter,
    mmsi_number,
    responsible_office_unit_id,
    created_by,
    updated_by
  ) values (
    v_imo,
    v_name,
    v_previous_names,
    v_flag,
    v_type_iacs,
    v_type_mms,
    v_type_other,
    v_status,
    v_admin_type,
    v_classed_by,
    v_previous_society,
    v_dual_class,
    v_class_status,
    p_class_entry_date,
    p_gross_tonnage,
    p_net_tons,
    p_national_tons,
    p_deadweight,
    p_light_ship,
    p_ballast_capacity,
    p_equipment_number,
    p_length,
    p_length_oa,
    p_length_bp,
    p_moulded_breadth,
    p_moulded_depth,
    p_moulded_draft,
    p_design_draft,
    p_build_year,
    p_build_date,
    p_contract_date,
    p_keel_laid_date,
    p_commissioning_date,
    v_port,
    p_date_of_registry,
    v_registry_number,
    v_official_number,
    v_call_sign,
    v_signal_letter,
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
    s.previous_society,
    s.port_of_registry,
    s.date_of_registry,
    s.registry_number,
    s.call_sign,
    s.official_number,
    s.signal_letter,
    s.mmsi_number,
    s.class_status,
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
    admin_type.name AS administration_type_name,
    cb.name AS classed_by_name,
    ps.name AS previous_society_name,
    dc.name AS dual_class_name,
    cs.name AS class_status_name,
    ss.name AS ship_status_name,
    bt.name AS breakdown_template_name
   FROM fleet.ship s
     LEFT JOIN core.flag f ON f.code::text = s.flag_code::text
     LEFT JOIN core.vessel_type_iacs vt ON vt.code::text = s.type_iacs::text
     LEFT JOIN core.vessel_type_mms vtm ON vtm.code::text = s.type_mms::text
     LEFT JOIN core.administration_type admin_type ON admin_type.code::text = s.administration_type::text
     LEFT JOIN core.classification_society cb ON cb.code::text = s.classed_by::text
     LEFT JOIN core.classification_society ps ON ps.code::text = s.previous_society::text
     LEFT JOIN core.classification_society dc ON dc.code::text = s.dual_class::text
     LEFT JOIN core.class_status cs ON cs.code::text = s.class_status::text
     LEFT JOIN core.ship_status ss ON ss.code::text = s.status::text
     LEFT JOIN core.breakdown_template bt ON bt.id = s.breakdown_template_id;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_type_other text, p_status text, p_administration_type text, p_classed_by text, p_previous_society text, p_dual_class text, p_class_status text, p_class_entry_date date, p_previous_names text, p_gross_tonnage numeric, p_net_tons numeric, p_national_tons numeric, p_deadweight integer, p_light_ship numeric, p_ballast_capacity numeric, p_equipment_number integer, p_length numeric, p_length_oa numeric, p_length_bp numeric, p_moulded_breadth numeric, p_moulded_depth numeric, p_moulded_draft numeric, p_design_draft numeric, p_build_year integer, p_build_date date, p_contract_date date, p_keel_laid_date date, p_commissioning_date date, p_port_of_registry text, p_date_of_registry date, p_registry_number text, p_official_number text, p_call_sign text, p_signal_letter text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_type_other text, p_status text, p_administration_type text, p_classed_by text, p_previous_society text, p_dual_class text, p_class_status text, p_class_entry_date date, p_previous_names text, p_gross_tonnage numeric, p_net_tons numeric, p_national_tons numeric, p_deadweight integer, p_light_ship numeric, p_ballast_capacity numeric, p_equipment_number integer, p_length numeric, p_length_oa numeric, p_length_bp numeric, p_moulded_breadth numeric, p_moulded_depth numeric, p_moulded_draft numeric, p_design_draft numeric, p_build_year integer, p_build_date date, p_contract_date date, p_keel_laid_date date, p_commissioning_date date, p_port_of_registry text, p_date_of_registry date, p_registry_number text, p_official_number text, p_call_sign text, p_signal_letter text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_type_other text, p_status text, p_administration_type text, p_classed_by text, p_previous_society text, p_dual_class text, p_class_status text, p_class_entry_date date, p_previous_names text, p_gross_tonnage numeric, p_net_tons numeric, p_national_tons numeric, p_deadweight integer, p_light_ship numeric, p_ballast_capacity numeric, p_equipment_number integer, p_length numeric, p_length_oa numeric, p_length_bp numeric, p_moulded_breadth numeric, p_moulded_depth numeric, p_moulded_draft numeric, p_design_draft numeric, p_build_year integer, p_build_date date, p_contract_date date, p_keel_laid_date date, p_commissioning_date date, p_port_of_registry text, p_date_of_registry date, p_registry_number text, p_official_number text, p_call_sign text, p_signal_letter text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_type_other text, p_status text, p_administration_type text, p_classed_by text, p_previous_society text, p_dual_class text, p_class_status text, p_class_entry_date date, p_previous_names text, p_gross_tonnage numeric, p_net_tons numeric, p_national_tons numeric, p_deadweight integer, p_light_ship numeric, p_ballast_capacity numeric, p_equipment_number integer, p_length numeric, p_length_oa numeric, p_length_bp numeric, p_moulded_breadth numeric, p_moulded_depth numeric, p_moulded_draft numeric, p_design_draft numeric, p_build_year integer, p_build_date date, p_contract_date date, p_keel_laid_date date, p_commissioning_date date, p_port_of_registry text, p_date_of_registry date, p_registry_number text, p_official_number text, p_call_sign text, p_signal_letter text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_type_other text, p_status text, p_administration_type text, p_classed_by text, p_previous_society text, p_dual_class text, p_class_status text, p_class_entry_date date, p_previous_names text, p_gross_tonnage numeric, p_net_tons numeric, p_national_tons numeric, p_deadweight integer, p_light_ship numeric, p_ballast_capacity numeric, p_equipment_number integer, p_length numeric, p_length_oa numeric, p_length_bp numeric, p_moulded_breadth numeric, p_moulded_depth numeric, p_moulded_draft numeric, p_design_draft numeric, p_build_year integer, p_build_date date, p_contract_date date, p_keel_laid_date date, p_commissioning_date date, p_port_of_registry text, p_date_of_registry date, p_registry_number text, p_official_number text, p_call_sign text, p_signal_letter text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) TO int_surveyor;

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
