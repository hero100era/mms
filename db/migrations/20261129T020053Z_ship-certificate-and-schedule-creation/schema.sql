-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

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
  v_cert_desc text;
  v_desc text;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_not_break_glass('certificate.issue');

  if not exists (select 1 from fleet.ship where id = p_ship_id) then
    raise exception 'ship_not_found' using errcode = '22023';
  end if;

  select description into v_cert_desc
    from core.certificate_type
   where code = p_cert_code;
  if not found then
    raise exception 'certificate_type_not_found' using errcode = '22023';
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
    null,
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
  v_cert_type_code varchar(10);
  v_catalog_name text;
  v_desc text;
  v_place text := left(nullif(btrim(p_place_held), ''), 50);
  v_status text := nullif(btrim(p_schedule_status), '');
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_not_break_glass('survey.job.assign');

  if not exists (select 1 from fleet.ship where id = p_ship_id) then
    raise exception 'ship_not_found' using errcode = '22023';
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
      raise exception 'certificate_not_found' using errcode = '22023';
    end if;
  end if;

  if p_survey_catalog_id is not null then
    select name into v_catalog_name
      from core.survey_audit_catalog
     where id = p_survey_catalog_id;
    if not found then
      raise exception 'survey_catalog_not_found' using errcode = '22023';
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
    null,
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

CREATE OR REPLACE VIEW certificate_categories WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.certificate_category
  ORDER BY code;

CREATE OR REPLACE VIEW certificate_internal_categories WITH (security_invoker=true) AS
 SELECT code,
    name,
    description
   FROM core.certificate_internal_category
  ORDER BY code;

CREATE OR REPLACE VIEW certificate_statuses WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.certificate_status
  ORDER BY code;

CREATE OR REPLACE VIEW certificate_types WITH (security_invoker=true) AS
 SELECT code,
    description
   FROM core.certificate_type
  ORDER BY description, code;

CREATE OR REPLACE VIEW certificate_validity_types WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.certificate_validity_type
  ORDER BY code;

CREATE OR REPLACE VIEW classification_societies WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.classification_society
  ORDER BY name, code;

CREATE OR REPLACE VIEW survey_audit_catalog WITH (security_invoker=true) AS
 SELECT id,
    code,
    name,
    item_kind,
    description
   FROM core.survey_audit_catalog
  WHERE is_active IS TRUE
  ORDER BY item_kind, name, code;

CREATE OR REPLACE VIEW survey_audit_statuses WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.survey_audit_status
  ORDER BY code;

REVOKE EXECUTE ON FUNCTION ship_certificate_create(p_ship_id uuid, p_cert_code text, p_issue_date date, p_issuing_society_code text, p_status text, p_validity_type text, p_category text, p_internal_category text, p_expiry_date date, p_extended_date date, p_description text, p_remarks text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_next_due_date date, p_range_from_date date, p_range_to_date date, p_postponement_date date, p_schedule_status text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION ship_certificate_create(p_ship_id uuid, p_cert_code text, p_issue_date date, p_issuing_society_code text, p_status text, p_validity_type text, p_category text, p_internal_category text, p_expiry_date date, p_extended_date date, p_description text, p_remarks text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_certificate_create(p_ship_id uuid, p_cert_code text, p_issue_date date, p_issuing_society_code text, p_status text, p_validity_type text, p_category text, p_internal_category text, p_expiry_date date, p_extended_date date, p_description text, p_remarks text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_certificate_create(p_ship_id uuid, p_cert_code text, p_issue_date date, p_issuing_society_code text, p_status text, p_validity_type text, p_category text, p_internal_category text, p_expiry_date date, p_extended_date date, p_description text, p_remarks text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_certificate_create(p_ship_id uuid, p_cert_code text, p_issue_date date, p_issuing_society_code text, p_status text, p_validity_type text, p_category text, p_internal_category text, p_expiry_date date, p_extended_date date, p_description text, p_remarks text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_next_due_date date, p_range_from_date date, p_range_to_date date, p_postponement_date date, p_schedule_status text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_next_due_date date, p_range_from_date date, p_range_to_date date, p_postponement_date date, p_schedule_status text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_next_due_date date, p_range_from_date date, p_range_to_date date, p_postponement_date date, p_schedule_status text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_next_due_date date, p_range_from_date date, p_range_to_date date, p_postponement_date date, p_schedule_status text) TO int_surveyor;

GRANT SELECT ON TABLE certificate_categories TO ext_user;

GRANT SELECT ON TABLE certificate_categories TO int_auditor;

GRANT SELECT ON TABLE certificate_categories TO int_compliance;

GRANT SELECT ON TABLE certificate_categories TO int_coordinator;

GRANT SELECT ON TABLE certificate_categories TO int_finance;

GRANT SELECT ON TABLE certificate_categories TO int_hr;

GRANT SELECT ON TABLE certificate_categories TO int_manager;

GRANT SELECT ON TABLE certificate_categories TO int_surveyor;

GRANT SELECT ON TABLE certificate_categories TO int_sysadmin;

GRANT SELECT ON TABLE certificate_categories TO int_viewer;

GRANT SELECT ON TABLE certificate_internal_categories TO ext_user;

GRANT SELECT ON TABLE certificate_internal_categories TO int_auditor;

GRANT SELECT ON TABLE certificate_internal_categories TO int_compliance;

GRANT SELECT ON TABLE certificate_internal_categories TO int_coordinator;

GRANT SELECT ON TABLE certificate_internal_categories TO int_finance;

GRANT SELECT ON TABLE certificate_internal_categories TO int_hr;

GRANT SELECT ON TABLE certificate_internal_categories TO int_manager;

GRANT SELECT ON TABLE certificate_internal_categories TO int_surveyor;

GRANT SELECT ON TABLE certificate_internal_categories TO int_sysadmin;

GRANT SELECT ON TABLE certificate_internal_categories TO int_viewer;

GRANT SELECT ON TABLE certificate_statuses TO ext_user;

GRANT SELECT ON TABLE certificate_statuses TO int_auditor;

GRANT SELECT ON TABLE certificate_statuses TO int_compliance;

GRANT SELECT ON TABLE certificate_statuses TO int_coordinator;

GRANT SELECT ON TABLE certificate_statuses TO int_finance;

GRANT SELECT ON TABLE certificate_statuses TO int_hr;

GRANT SELECT ON TABLE certificate_statuses TO int_manager;

GRANT SELECT ON TABLE certificate_statuses TO int_surveyor;

GRANT SELECT ON TABLE certificate_statuses TO int_sysadmin;

GRANT SELECT ON TABLE certificate_statuses TO int_viewer;

GRANT SELECT ON TABLE certificate_types TO ext_user;

GRANT SELECT ON TABLE certificate_types TO int_auditor;

GRANT SELECT ON TABLE certificate_types TO int_compliance;

GRANT SELECT ON TABLE certificate_types TO int_coordinator;

GRANT SELECT ON TABLE certificate_types TO int_finance;

GRANT SELECT ON TABLE certificate_types TO int_hr;

GRANT SELECT ON TABLE certificate_types TO int_manager;

GRANT SELECT ON TABLE certificate_types TO int_surveyor;

GRANT SELECT ON TABLE certificate_types TO int_sysadmin;

GRANT SELECT ON TABLE certificate_types TO int_viewer;

GRANT SELECT ON TABLE certificate_validity_types TO ext_user;

GRANT SELECT ON TABLE certificate_validity_types TO int_auditor;

GRANT SELECT ON TABLE certificate_validity_types TO int_compliance;

GRANT SELECT ON TABLE certificate_validity_types TO int_coordinator;

GRANT SELECT ON TABLE certificate_validity_types TO int_finance;

GRANT SELECT ON TABLE certificate_validity_types TO int_hr;

GRANT SELECT ON TABLE certificate_validity_types TO int_manager;

GRANT SELECT ON TABLE certificate_validity_types TO int_surveyor;

GRANT SELECT ON TABLE certificate_validity_types TO int_sysadmin;

GRANT SELECT ON TABLE certificate_validity_types TO int_viewer;

GRANT SELECT ON TABLE classification_societies TO ext_user;

GRANT SELECT ON TABLE classification_societies TO int_auditor;

GRANT SELECT ON TABLE classification_societies TO int_compliance;

GRANT SELECT ON TABLE classification_societies TO int_coordinator;

GRANT SELECT ON TABLE classification_societies TO int_finance;

GRANT SELECT ON TABLE classification_societies TO int_hr;

GRANT SELECT ON TABLE classification_societies TO int_manager;

GRANT SELECT ON TABLE classification_societies TO int_surveyor;

GRANT SELECT ON TABLE classification_societies TO int_sysadmin;

GRANT SELECT ON TABLE classification_societies TO int_viewer;

GRANT SELECT ON TABLE survey_audit_catalog TO ext_user;

GRANT SELECT ON TABLE survey_audit_catalog TO int_auditor;

GRANT SELECT ON TABLE survey_audit_catalog TO int_compliance;

GRANT SELECT ON TABLE survey_audit_catalog TO int_coordinator;

GRANT SELECT ON TABLE survey_audit_catalog TO int_finance;

GRANT SELECT ON TABLE survey_audit_catalog TO int_hr;

GRANT SELECT ON TABLE survey_audit_catalog TO int_manager;

GRANT SELECT ON TABLE survey_audit_catalog TO int_surveyor;

GRANT SELECT ON TABLE survey_audit_catalog TO int_sysadmin;

GRANT SELECT ON TABLE survey_audit_catalog TO int_viewer;

GRANT SELECT ON TABLE survey_audit_statuses TO ext_user;

GRANT SELECT ON TABLE survey_audit_statuses TO int_auditor;

GRANT SELECT ON TABLE survey_audit_statuses TO int_compliance;

GRANT SELECT ON TABLE survey_audit_statuses TO int_coordinator;

GRANT SELECT ON TABLE survey_audit_statuses TO int_finance;

GRANT SELECT ON TABLE survey_audit_statuses TO int_hr;

GRANT SELECT ON TABLE survey_audit_statuses TO int_manager;

GRANT SELECT ON TABLE survey_audit_statuses TO int_surveyor;

GRANT SELECT ON TABLE survey_audit_statuses TO int_sysadmin;

GRANT SELECT ON TABLE survey_audit_statuses TO int_viewer;
