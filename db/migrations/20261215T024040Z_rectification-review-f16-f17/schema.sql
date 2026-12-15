-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION can_read_document(
    p_document_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select exists (
    select 1
    from core.document d
    where d.id = p_document_id
      and (
        case
          when d.entity_type = 'survey_request' then
            case
              when private.active_role() = 'ext_user' then
                exists (
                  select 1 from survey.survey_request r
                  where r.id = d.entity_id
                    and (
                      (r.ship_id is not null and private.ext_can_read_ship(r.ship_id))
                      or (r.ship_id is null and r.org_id = any (private.my_org_ids()))
                    )
                )
              else
                exists (
                  select 1 from survey.survey_request r
                  where r.id = d.entity_id
                    and r.office_unit_id = any (private.my_handling_offices())
                )
            end
          when d.entity_type = 'survey_job' then
            case
              when private.active_role() = 'ext_user' then
                exists (
                  select 1 from survey.job j
                  where j.id = d.entity_id
                    and (
                      (j.ship_id is not null and private.ext_can_read_ship(j.ship_id))
                      or (j.ship_id is null and j.org_id = any (private.my_org_ids()))
                    )
                )
              else
                exists (
                  select 1 from survey.job j
                  where j.id = d.entity_id
                    and (
                      j.office_unit_id = any (private.my_handling_offices())
                      or (j.handling_unit_id is not null and j.handling_unit_id = any (private.my_handling_offices()))
                    )
                )
            end
          else false
        end
      )
  );
$$;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER POLICY certificate_ext_read ON certificate USING (((ship_id IS NOT NULL) AND private.ext_can_read_ship(ship_id)) OR ((ship_id IS NULL) AND (org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[]))));

ALTER POLICY finding_comment_ext_read ON finding_comment USING ((is_private IS FALSE) AND (((ship_id IS NOT NULL) AND private.ext_can_read_ship(ship_id)) OR ((ship_id IS NULL) AND (org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])))));

ALTER POLICY survey_audit_ext_read ON survey_audit USING (((ship_id IS NOT NULL) AND private.ext_can_read_ship(ship_id)) OR ((ship_id IS NULL) AND ((org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) OR (EXISTS ( SELECT 1 FROM certificate c WHERE (c.id = survey_audit.certificate_id))))));

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER POLICY survey_request_ext_read ON survey_request USING (((ship_id IS NOT NULL) AND private.ext_can_read_ship(ship_id)) OR ((ship_id IS NULL) AND (org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[]))));

ALTER POLICY survey_request_item_ext_read ON survey_request_item USING (EXISTS ( SELECT 1 FROM survey_request sr WHERE ((sr.id = survey_request_item.survey_request_id) AND (((sr.ship_id IS NOT NULL) AND private.ext_can_read_ship(sr.ship_id)) OR ((sr.ship_id IS NULL) AND (sr.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])))))));

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE VIEW survey_schedule WITH (security_invoker=true) AS
 SELECT sa.id,
    sa.ship_id,
    s.name AS ship_name,
    s.imo_number,
    s.flag_code,
    COALESCE(fl.is_hssc, false) AS flag_is_hssc,
    COALESCE(fl.amend_expiry_on_advance, false) AS flag_amend_expiry_on_advance,
    sa.org_id,
    sa.certificate_id,
    sa.certificate_type_code,
    c.expiry_date AS certificate_expiry_date,
    sa.survey_catalog_id,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    sac.hssc_resolution,
    sa.survey_cycle_id,
    sc.cycle_kind,
    sc.anniversary_month,
    sc.anniversary_day,
    sc.cycle_start_date,
    sc.cycle_expiry_date,
    sc.harmonised_with_id,
    COALESCE(sc.is_provisional, false) AS cycle_is_provisional,
    sa.obligation_kind,
    sa.cycle_anniversary_index,
    sa.description,
    sa.last_held_date,
    sa.place_held,
    sa.completed_for_cycle,
    sa.commenced_date,
    sa.due_date,
    sa.window_from,
    sa.window_to,
    sa.extension_until,
    sa.extension_basis,
    sa.extension_document_id,
    sa.postponement_date,
    sa.satisfied_by_survey_audit_id,
    sa.is_ordered,
    sa.is_active,
        CASE
            WHEN sa.is_active IS NOT TRUE THEN 'inactive'::text
            WHEN sa.completed_for_cycle IS TRUE THEN 'completed'::text
            WHEN sa.satisfied_by_survey_audit_id IS NOT NULL THEN 'waived'::text
            WHEN sa.commenced_date IS NOT NULL AND (sa.last_held_date IS NULL OR sa.commenced_date > sa.last_held_date) THEN 'in_progress'::text
            WHEN COALESCE(sc.is_provisional, false) IS TRUE THEN 'provisional'::text
            WHEN COALESCE(sa.extension_until, sa.postponement_date) IS NOT NULL AND CURRENT_DATE <= COALESCE(sa.extension_until, sa.postponement_date) AND COALESCE(sa.window_to, sa.due_date) IS NOT NULL AND CURRENT_DATE > COALESCE(sa.window_to, sa.due_date) THEN 'extended'::text
            WHEN COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) IS NOT NULL AND CURRENT_DATE > COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) THEN 'overdue'::text
            WHEN sa.due_date IS NOT NULL AND CURRENT_DATE >= sa.due_date THEN 'due'::text
            WHEN sa.window_from IS NOT NULL AND CURRENT_DATE >= sa.window_from THEN 'in_window'::text
            ELSE 'not_due'::text
        END AS derived_status,
        CASE
            WHEN COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) IS NOT NULL THEN COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) - CURRENT_DATE
            ELSE NULL::integer
        END AS days_to_window_end,
        CASE
            WHEN c.id IS NULL THEN NULL::text
            WHEN c.expiry_date IS NOT NULL AND CURRENT_DATE > COALESCE(c.extended_date, c.expiry_date) THEN 'expired'::text
            WHEN COALESCE(sc.is_provisional, false) IS TRUE THEN 'provisional'::text
            WHEN sa.is_active IS TRUE AND sa.completed_for_cycle IS NOT TRUE AND sa.satisfied_by_survey_audit_id IS NULL AND COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) IS NOT NULL AND CURRENT_DATE > COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) THEN 'invalid_overdue'::text
            ELSE 'valid'::text
        END AS certificate_validity_status
   FROM fleet.survey_audit sa
     LEFT JOIN fleet.ship s ON s.id = sa.ship_id
     LEFT JOIN core.flag fl ON fl.code::text = s.flag_code::text
     LEFT JOIN fleet.certificate c ON c.id = sa.certificate_id
     LEFT JOIN fleet.survey_cycle sc ON sc.id = sa.survey_cycle_id
     LEFT JOIN core.survey_audit_catalog sac ON sac.id = sa.survey_catalog_id;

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

  -- F-07: Direct registration is for external-society onboarding only.
  -- MMS statutory/class certificates must be issued exclusively through ADR-0039 four-eyes report release.
  if upper(coalesce(nullif(btrim(p_issuing_society_code), ''), 'CCS')) = 'MMS' then
    raise exception 'mms_certificate_requires_released_report' using errcode = '42501';
  end if;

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
    class_notation_text,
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
    case when p_cert_code = 'CL' then private.compose_ship_class_string(p_ship_id) else null end,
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
