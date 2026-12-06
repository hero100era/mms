-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION assert_role_in(
    p_allowed text[]
)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
begin
  if not (v_role = any (p_allowed)) then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  return v_role;
end;
$$;

CREATE OR REPLACE FUNCTION assert_ship_in_scope(
    p_responsible_office_unit_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if coalesce(private.active_role(), '') = 'int_sysadmin' then
    return;
  end if;
  if p_responsible_office_unit_id is not null then
    perform private.assert_in_scope(p_responsible_office_unit_id);
  elsif not exists (select 1 from private.my_scope() where is_global) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
end;
$$;

REVOKE EXECUTE ON FUNCTION assert_role_in(p_allowed text[]) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_ship_in_scope(p_responsible_office_unit_id uuid) FROM PUBLIC;

-- ===== schema: party  (pgschema 1.14.1) =====

set local search_path = party;

ALTER POLICY organization_ext_read ON organization USING (id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[]));

-- ===== schema: audit_trail  (pgschema 1.14.1) =====

set local search_path = audit_trail;

ALTER POLICY event_manager_read ON event USING ((scope_unit_id = ANY (( SELECT private.my_offices() AS my_offices)::uuid[])) OR (scope_unit_id = ANY (( SELECT private.my_units() AS my_units)::uuid[])));

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER POLICY certificate_ext_read ON certificate USING ((org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) OR (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = certificate.ship_id) AND (sp.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) AND (sp.valid @> now())))));

ALTER POLICY finding_comment_ext_read ON finding_comment USING ((is_private IS FALSE) AND ((org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) OR (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = finding_comment.ship_id) AND (sp.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) AND (sp.valid @> now()))))));

ALTER POLICY ship_ext_read ON ship USING (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = ship.id) AND (sp.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) AND (sp.valid @> now()))));



ALTER POLICY ship_breakdown_ext_read ON ship_breakdown USING (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = ship_breakdown.ship_id) AND (sp.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) AND (sp.valid @> now()))));

ALTER POLICY ship_breakdown_node_ext_read ON ship_breakdown_node USING (EXISTS ( SELECT 1 FROM (ship_breakdown sb JOIN ship_party sp ON ((sp.ship_id = sb.ship_id))) WHERE ((sb.id = ship_breakdown_node.ship_breakdown_id) AND (sp.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) AND (sp.valid @> now()))));

ALTER POLICY ship_breakdown_node_particular_ext_read ON ship_breakdown_node_particular USING (EXISTS ( SELECT 1 FROM ((ship_breakdown_node sbn JOIN ship_breakdown sb ON ((sb.id = sbn.ship_breakdown_id))) JOIN ship_party sp ON ((sp.ship_id = sb.ship_id))) WHERE ((sbn.id = ship_breakdown_node_particular.ship_breakdown_node_id) AND (sp.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) AND (sp.valid @> now()))));

ALTER POLICY ship_class_notation_ext_read ON ship_class_notation USING (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = ship_class_notation.ship_id) AND (sp.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) AND (sp.valid @> now()))));

ALTER POLICY ship_party_ext_read ON ship_party USING (org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[]));

ALTER POLICY survey_audit_ext_read ON survey_audit USING ((org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) OR (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = survey_audit.ship_id) AND (sp.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) AND (sp.valid @> now())))) OR (EXISTS ( SELECT 1 FROM certificate c WHERE (c.id = survey_audit.certificate_id))));

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER POLICY job_ext_read ON job USING ((org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) OR (EXISTS ( SELECT 1 FROM fleet.ship_party sp WHERE ((sp.ship_id = job.ship_id) AND (sp.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) AND (sp.valid @> now())))));

ALTER POLICY survey_request_ext_read ON survey_request USING (org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[]));

ALTER POLICY survey_request_item_ext_read ON survey_request_item USING (EXISTS ( SELECT 1 FROM survey_request sr WHERE ((sr.id = survey_request_item.survey_request_id) AND (sr.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])))));

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION survey_request_detail(
    p_request_id uuid,
    p_include_stations boolean DEFAULT false,
    p_include_audit boolean DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
declare
  v_request jsonb;
  v_docs jsonb;
  v_versions jsonb;
  v_audit jsonb;
  v_stations jsonb;
begin
  select to_jsonb(r) into v_request
    from api.survey_requests r
   where r.id = p_request_id;

  if v_request is null then
    return null;
  end if;

  select coalesce(jsonb_agg(to_jsonb(d)), '[]'::jsonb) into v_docs
    from api.documents d
   where d.entity_type = 'survey_request'
     and d.entity_id = p_request_id;

  select coalesce(jsonb_agg(to_jsonb(v) order by v.revision_no desc), '[]'::jsonb) into v_versions
    from api.document_versions v
   where v.document_id in (
     select d.id
       from api.documents d
      where d.entity_type = 'survey_request'
        and d.entity_id = p_request_id
   );

  if p_include_audit then
    select coalesce(jsonb_agg(to_jsonb(e) order by e.occurred_at desc), '[]'::jsonb) into v_audit
      from api.audit_events e
     where e.subject_id = p_request_id;
  else
    v_audit := '[]'::jsonb;
  end if;

  if p_include_stations then
    select coalesce(jsonb_agg(to_jsonb(u) order by u.unit_type asc, u.name asc), '[]'::jsonb) into v_stations
      from api.org_units u
     where u.unit_type in ('station', 'regional_office')
       and u.active is true;
  else
    v_stations := '[]'::jsonb;
  end if;

  return jsonb_build_object(
    'request', v_request,
    'documents', v_docs,
    'versions', v_versions,
    'auditEvents', v_audit,
    'stations', v_stations
  );
end;
$$;

REVOKE EXECUTE ON FUNCTION survey_request_detail(p_request_id uuid, p_include_stations boolean, p_include_audit boolean) FROM PUBLIC;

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
  v_role := private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('certificate.issue');

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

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
  v_role := private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('fleet.ship.responsible_office.set');

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if p_responsible_office_unit_id is not null and not exists (
    select 1 from core.org_unit u
     where u.id = p_responsible_office_unit_id
       and u.unit_type in ('station', 'regional_office')
       and u.active is true
  ) then
    raise exception 'responsible_office_must_be_station_or_regional_office' using errcode = '23514';
  end if;

  if v_role <> 'int_sysadmin' and p_responsible_office_unit_id is not null then
    perform private.assert_in_scope(p_responsible_office_unit_id);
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
  v_role := private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('fleet.survey_audit.create');

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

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

GRANT EXECUTE ON FUNCTION survey_request_detail(p_request_id uuid, p_include_stations boolean, p_include_audit boolean) TO ext_user;

GRANT EXECUTE ON FUNCTION survey_request_detail(p_request_id uuid, p_include_stations boolean, p_include_audit boolean) TO int_auditor;

GRANT EXECUTE ON FUNCTION survey_request_detail(p_request_id uuid, p_include_stations boolean, p_include_audit boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION survey_request_detail(p_request_id uuid, p_include_stations boolean, p_include_audit boolean) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_request_detail(p_request_id uuid, p_include_stations boolean, p_include_audit boolean) TO int_finance;

GRANT EXECUTE ON FUNCTION survey_request_detail(p_request_id uuid, p_include_stations boolean, p_include_audit boolean) TO int_hr;

GRANT EXECUTE ON FUNCTION survey_request_detail(p_request_id uuid, p_include_stations boolean, p_include_audit boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION survey_request_detail(p_request_id uuid, p_include_stations boolean, p_include_audit boolean) TO int_surveyor;

GRANT EXECUTE ON FUNCTION survey_request_detail(p_request_id uuid, p_include_stations boolean, p_include_audit boolean) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION survey_request_detail(p_request_id uuid, p_include_stations boolean, p_include_audit boolean) TO int_viewer;
