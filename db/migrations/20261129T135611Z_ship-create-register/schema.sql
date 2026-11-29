-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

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
    p_org_id uuid DEFAULT NULL,
    p_party_role text DEFAULT 'registered_owner'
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
  v_party_role text := coalesce(nullif(lower(btrim(p_party_role)), ''), 'registered_owner');
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_not_break_glass('survey.job.assign');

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
    raise exception 'flag_not_found' using errcode = '22023';
  end if;
  if not exists (select 1 from core.vessel_type_iacs where code = v_type_iacs) then
    raise exception 'vessel_type_iacs_not_found' using errcode = '22023';
  end if;
  if not exists (select 1 from core.vessel_type_mms where code = v_type_mms) then
    raise exception 'vessel_type_mms_not_found' using errcode = '22023';
  end if;
  if not exists (select 1 from core.ship_status where code = v_status) then
    raise exception 'ship_status_not_found' using errcode = '22023';
  end if;
  if not exists (select 1 from core.administration_type where code = v_admin_type) then
    raise exception 'administration_type_not_found' using errcode = '22023';
  end if;

  if v_classed_by is not null and not exists (select 1 from core.classification_society where code = v_classed_by) then
    raise exception 'classification_society_not_found' using errcode = '22023';
  end if;
  if v_class_status is not null and not exists (select 1 from core.class_status where code = v_class_status) then
    raise exception 'class_status_not_found' using errcode = '22023';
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
    raise exception 'org_unit_not_found' using errcode = '22023';
  end if;

  if p_org_id is not null then
    if not exists (select 1 from party.organization where id = p_org_id and status = 'active') then
      raise exception 'organization_not_found' using errcode = '22023';
    end if;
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
    private.uid(),
    private.uid()
  ) returning id into v_id;

  if p_org_id is not null then
    insert into fleet.ship_party (
      ship_id,
      org_id,
      party_role,
      created_by,
      updated_by
    ) values (
      v_id,
      p_org_id,
      v_party_role,
      private.uid(),
      private.uid()
    );
  end if;

  perform private.emit_event(
    'fleet.ship.registered',
    'success',
    'ship',
    v_id,
    p_responsible_mts_unit_id,
    null,
    jsonb_build_object(
      'imo_number', v_imo,
      'name', v_name,
      'flag_code', v_flag,
      'type_iacs', v_type_iacs,
      'org_id', p_org_id
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE VIEW administration_types WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.administration_type
  ORDER BY code;

CREATE OR REPLACE VIEW class_statuses WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.class_status
  ORDER BY code;

CREATE OR REPLACE VIEW flags WITH (security_invoker=true) AS
 SELECT code,
    name,
    fullname
   FROM core.flag
  WHERE is_active IS TRUE
  ORDER BY fullname, code;

CREATE OR REPLACE VIEW ship_statuses WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.ship_status
  ORDER BY code;

CREATE OR REPLACE VIEW vessel_types_iacs WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.vessel_type_iacs
  ORDER BY code;

CREATE OR REPLACE VIEW vessel_types_mms WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.vessel_type_mms
  ORDER BY code;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_responsible_mts_unit_id uuid, p_org_id uuid, p_party_role text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_responsible_mts_unit_id uuid, p_org_id uuid, p_party_role text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_responsible_mts_unit_id uuid, p_org_id uuid, p_party_role text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_responsible_mts_unit_id uuid, p_org_id uuid, p_party_role text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_responsible_mts_unit_id uuid, p_org_id uuid, p_party_role text) TO int_surveyor;

GRANT SELECT ON TABLE administration_types TO ext_user;

GRANT SELECT ON TABLE administration_types TO int_auditor;

GRANT SELECT ON TABLE administration_types TO int_compliance;

GRANT SELECT ON TABLE administration_types TO int_coordinator;

GRANT SELECT ON TABLE administration_types TO int_finance;

GRANT SELECT ON TABLE administration_types TO int_hr;

GRANT SELECT ON TABLE administration_types TO int_manager;

GRANT SELECT ON TABLE administration_types TO int_surveyor;

GRANT SELECT ON TABLE administration_types TO int_sysadmin;

GRANT SELECT ON TABLE administration_types TO int_viewer;

GRANT SELECT ON TABLE class_statuses TO ext_user;

GRANT SELECT ON TABLE class_statuses TO int_auditor;

GRANT SELECT ON TABLE class_statuses TO int_compliance;

GRANT SELECT ON TABLE class_statuses TO int_coordinator;

GRANT SELECT ON TABLE class_statuses TO int_finance;

GRANT SELECT ON TABLE class_statuses TO int_hr;

GRANT SELECT ON TABLE class_statuses TO int_manager;

GRANT SELECT ON TABLE class_statuses TO int_surveyor;

GRANT SELECT ON TABLE class_statuses TO int_sysadmin;

GRANT SELECT ON TABLE class_statuses TO int_viewer;

GRANT SELECT ON TABLE flags TO ext_user;

GRANT SELECT ON TABLE flags TO int_auditor;

GRANT SELECT ON TABLE flags TO int_compliance;

GRANT SELECT ON TABLE flags TO int_coordinator;

GRANT SELECT ON TABLE flags TO int_finance;

GRANT SELECT ON TABLE flags TO int_hr;

GRANT SELECT ON TABLE flags TO int_manager;

GRANT SELECT ON TABLE flags TO int_surveyor;

GRANT SELECT ON TABLE flags TO int_sysadmin;

GRANT SELECT ON TABLE flags TO int_viewer;

GRANT SELECT ON TABLE ship_statuses TO ext_user;

GRANT SELECT ON TABLE ship_statuses TO int_auditor;

GRANT SELECT ON TABLE ship_statuses TO int_compliance;

GRANT SELECT ON TABLE ship_statuses TO int_coordinator;

GRANT SELECT ON TABLE ship_statuses TO int_finance;

GRANT SELECT ON TABLE ship_statuses TO int_hr;

GRANT SELECT ON TABLE ship_statuses TO int_manager;

GRANT SELECT ON TABLE ship_statuses TO int_surveyor;

GRANT SELECT ON TABLE ship_statuses TO int_sysadmin;

GRANT SELECT ON TABLE ship_statuses TO int_viewer;

GRANT SELECT ON TABLE vessel_types_iacs TO ext_user;

GRANT SELECT ON TABLE vessel_types_iacs TO int_auditor;

GRANT SELECT ON TABLE vessel_types_iacs TO int_compliance;

GRANT SELECT ON TABLE vessel_types_iacs TO int_coordinator;

GRANT SELECT ON TABLE vessel_types_iacs TO int_finance;

GRANT SELECT ON TABLE vessel_types_iacs TO int_hr;

GRANT SELECT ON TABLE vessel_types_iacs TO int_manager;

GRANT SELECT ON TABLE vessel_types_iacs TO int_surveyor;

GRANT SELECT ON TABLE vessel_types_iacs TO int_sysadmin;

GRANT SELECT ON TABLE vessel_types_iacs TO int_viewer;

GRANT SELECT ON TABLE vessel_types_mms TO ext_user;

GRANT SELECT ON TABLE vessel_types_mms TO int_auditor;

GRANT SELECT ON TABLE vessel_types_mms TO int_compliance;

GRANT SELECT ON TABLE vessel_types_mms TO int_coordinator;

GRANT SELECT ON TABLE vessel_types_mms TO int_finance;

GRANT SELECT ON TABLE vessel_types_mms TO int_hr;

GRANT SELECT ON TABLE vessel_types_mms TO int_manager;

GRANT SELECT ON TABLE vessel_types_mms TO int_surveyor;

GRANT SELECT ON TABLE vessel_types_mms TO int_sysadmin;

GRANT SELECT ON TABLE vessel_types_mms TO int_viewer;
