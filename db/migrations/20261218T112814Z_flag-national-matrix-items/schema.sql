-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER TABLE certificate_type
ADD COLUMN flag_code varchar(3) CONSTRAINT certificate_type_flag_code_fkey REFERENCES flag (code) ON DELETE RESTRICT;



ALTER TABLE plan_approval_type
ADD COLUMN flag_code varchar(3) CONSTRAINT plan_approval_type_flag_code_fkey REFERENCES flag (code) ON DELETE RESTRICT;

ALTER TABLE plan_approval_type ALTER COLUMN certificate_type_code DROP NOT NULL;



ALTER TABLE survey_audit_catalog
ADD COLUMN flag_code varchar(3) CONSTRAINT survey_audit_catalog_flag_code_fkey REFERENCES flag (code) ON DELETE RESTRICT;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION flag_national_cert_add(
    p_instrument_id uuid,
    p_cert_code text,
    p_description text,
    p_endorsement_profile text DEFAULT 'none',
    p_document_outcome_code text DEFAULT 'NATIONAL_CERT',
    p_full_term_auth text DEFAULT 'none',
    p_short_term_auth text DEFAULT 'none',
    p_conditional_auth text DEFAULT 'none',
    p_endorse_auth text DEFAULT 'none',
    p_extend_auth text DEFAULT 'none',
    p_exemption_auth text DEFAULT 'none',
    p_max_validity_months integer DEFAULT NULL,
    p_notes text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_inst core.ro_delegation_instrument;
  v_code text := upper(trim(coalesce(p_cert_code, '')));
  v_desc text := trim(coalesce(p_description, ''));
  v_existing_flag text;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: national items can only be added while instrument is draft' using errcode = '22023';
  end if;

  if length(v_code) = 0 or length(v_code) > 10 then
    raise exception 'invalid_cert_code: certificate code must be 1 to 10 characters' using errcode = '22023';
  end if;
  if length(v_desc) = 0 or length(v_desc) > 100 then
    raise exception 'invalid_description: description must be 1 to 100 characters' using errcode = '22023';
  end if;

  select flag_code into v_existing_flag from core.certificate_type where code = v_code;
  if found then
    if v_existing_flag is null or v_existing_flag <> v_inst.flag_code then
      raise exception 'certificate_code_in_use: certificate code % already exists outside flag %', v_code, v_inst.flag_code using errcode = '23505';
    end if;
  else
    insert into core.certificate_type (code, description, convention_code, flag_code, endorsement_profile)
    values (v_code, v_desc, null, v_inst.flag_code, coalesce(nullif(trim(p_endorsement_profile), ''), 'none'));
  end if;

  perform api.flag_cert_matrix_upsert(
    p_instrument_id,
    v_code,
    coalesce(nullif(trim(p_document_outcome_code), ''), 'NATIONAL_CERT'),
    coalesce(nullif(trim(p_full_term_auth), ''), 'none'),
    coalesce(nullif(trim(p_short_term_auth), ''), 'none'),
    coalesce(nullif(trim(p_conditional_auth), ''), 'none'),
    coalesce(nullif(trim(p_endorse_auth), ''), 'none'),
    coalesce(nullif(trim(p_extend_auth), ''), 'none'),
    coalesce(nullif(trim(p_exemption_auth), ''), 'none'),
    null,
    null,
    p_max_validity_months,
    null,
    null,
    null,
    nullif(trim(coalesce(p_notes, '')), '')
  );

  perform private.emit_event(
    'flag.matrix.updated', 'success', 'ro_delegation_instrument', p_instrument_id, null,
    format('Added flag-specific national certificate %s (%s) for flag %s', v_code, v_desc, v_inst.flag_code),
    jsonb_build_object('flag_code', v_inst.flag_code, 'cert_code', v_code, 'description', v_desc)
  );

  return v_code;
end;
$$;

CREATE OR REPLACE FUNCTION flag_national_plan_add(
    p_instrument_id uuid,
    p_code text,
    p_name text,
    p_category text DEFAULT 'other',
    p_certificate_type_code text DEFAULT NULL,
    p_auth_level text DEFAULT 'full_approval',
    p_description text DEFAULT NULL,
    p_notes text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_inst core.ro_delegation_instrument;
  v_code text := upper(trim(coalesce(p_code, '')));
  v_name text := trim(coalesce(p_name, ''));
  v_cert_code text := nullif(upper(trim(coalesce(p_certificate_type_code, ''))), '');
  v_cat text := coalesce(nullif(trim(p_category), ''), 'other');
  v_existing_flag text;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: national items can only be added while instrument is draft' using errcode = '22023';
  end if;

  if length(v_code) = 0 or length(v_code) > 40 then
    raise exception 'invalid_plan_code: plan code must be 1 to 40 characters' using errcode = '22023';
  end if;
  if length(v_name) = 0 or length(v_name) > 200 then
    raise exception 'invalid_plan_name: plan name must be 1 to 200 characters' using errcode = '22023';
  end if;
  if v_cert_code is not null then
    if not exists (
      select 1 from core.certificate_type ct
       where ct.code = v_cert_code
         and (ct.flag_code is null or ct.flag_code = v_inst.flag_code)
    ) then
      raise exception 'invalid_cert_code: certificate % is not available for flag %', v_cert_code, v_inst.flag_code using errcode = '22023';
    end if;
  end if;

  select flag_code into v_existing_flag from core.plan_approval_type where code = v_code;
  if found then
    if v_existing_flag is null or v_existing_flag <> v_inst.flag_code then
      raise exception 'plan_code_in_use: plan code % already exists outside flag %', v_code, v_inst.flag_code using errcode = '23505';
    end if;
  else
    insert into core.plan_approval_type (code, name, category, certificate_type_code, convention_code, flag_code, description)
    values (v_code, v_name, v_cat, v_cert_code, null, v_inst.flag_code, nullif(trim(coalesce(p_description, '')), ''));
  end if;

  perform api.flag_plan_matrix_upsert(
    p_instrument_id,
    v_code,
    coalesce(nullif(trim(p_auth_level), ''), 'none'),
    nullif(trim(coalesce(p_notes, '')), '')
  );

  perform private.emit_event(
    'flag.matrix.updated', 'success', 'ro_delegation_instrument', p_instrument_id, null,
    format('Added flag-specific national plan %s (%s) for flag %s', v_code, v_name, v_inst.flag_code),
    jsonb_build_object('flag_code', v_inst.flag_code, 'plan_type_code', v_code, 'name', v_name)
  );

  return v_code;
end;
$$;

CREATE OR REPLACE FUNCTION flag_national_survey_add(
    p_instrument_id uuid,
    p_code text,
    p_name text,
    p_item_kind text DEFAULT 'survey',
    p_certificate_type_code text DEFAULT NULL,
    p_survey_audit_type_code text DEFAULT 'I',
    p_auth_level text DEFAULT 'full',
    p_description text DEFAULT NULL,
    p_notes text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_inst core.ro_delegation_instrument;
  v_code text := upper(trim(coalesce(p_code, '')));
  v_name text := trim(coalesce(p_name, ''));
  v_cert_code text := nullif(upper(trim(coalesce(p_certificate_type_code, ''))), '');
  v_type_code text := nullif(trim(coalesce(p_survey_audit_type_code, '')), '');
  v_kind text := coalesce(nullif(trim(p_item_kind), ''), 'survey');
  v_catalog_id integer;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: national items can only be added while instrument is draft' using errcode = '22023';
  end if;

  if length(v_code) = 0 or length(v_code) > 20 then
    raise exception 'invalid_survey_code: survey code must be 1 to 20 characters' using errcode = '22023';
  end if;
  if length(v_name) = 0 or length(v_name) > 120 then
    raise exception 'invalid_survey_name: survey name must be 1 to 120 characters' using errcode = '22023';
  end if;
  if v_cert_code is not null then
    if not exists (
      select 1 from core.certificate_type ct
       where ct.code = v_cert_code
         and (ct.flag_code is null or ct.flag_code = v_inst.flag_code)
    ) then
      raise exception 'invalid_cert_code: certificate % is not available for flag %', v_cert_code, v_inst.flag_code using errcode = '22023';
    end if;
  end if;

  insert into core.survey_audit_catalog (
    code, name, description, item_kind, certificate_type_code, survey_audit_type_code,
    is_statutory, is_mandatory, is_periodical, flag_code
  ) values (
    v_code, v_name, nullif(trim(coalesce(p_description, '')), ''), v_kind,
    v_cert_code, coalesce(v_type_code, 'I'),
    true, false, true, v_inst.flag_code
  ) returning id into v_catalog_id;

  perform api.flag_survey_matrix_upsert(
    p_instrument_id,
    v_catalog_id,
    coalesce(nullif(trim(p_auth_level), ''), 'none'),
    nullif(trim(coalesce(p_notes, '')), '')
  );

  perform private.emit_event(
    'flag.matrix.updated', 'success', 'ro_delegation_instrument', p_instrument_id, null,
    format('Added flag-specific national survey %s (%s) for flag %s', v_code, v_name, v_inst.flag_code),
    jsonb_build_object('flag_code', v_inst.flag_code, 'survey_catalog_id', v_catalog_id, 'code', v_code, 'name', v_name)
  );

  return v_catalog_id;
end;
$$;

REVOKE EXECUTE ON FUNCTION flag_national_cert_add(p_instrument_id uuid, p_cert_code text, p_description text, p_endorsement_profile text, p_document_outcome_code text, p_full_term_auth text, p_short_term_auth text, p_conditional_auth text, p_endorse_auth text, p_extend_auth text, p_exemption_auth text, p_max_validity_months integer, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_national_plan_add(p_instrument_id uuid, p_code text, p_name text, p_category text, p_certificate_type_code text, p_auth_level text, p_description text, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_national_survey_add(p_instrument_id uuid, p_code text, p_name text, p_item_kind text, p_certificate_type_code text, p_survey_audit_type_code text, p_auth_level text, p_description text, p_notes text) FROM PUBLIC;

DROP VIEW IF EXISTS plan_approval_types RESTRICT;

CREATE OR REPLACE VIEW plan_approval_types WITH (security_invoker=true) AS
 SELECT p.code,
    p.name,
    p.category,
    p.certificate_type_code,
    ct.description AS certificate_type_name,
    p.convention_code,
    p.flag_code,
    p.description,
    p.is_active
   FROM core.plan_approval_type p
     LEFT JOIN core.certificate_type ct ON ct.code::text = p.certificate_type_code::text
  WHERE p.is_active IS TRUE
  ORDER BY p.flag_code NULLS FIRST, p.category, p.certificate_type_code, p.code;

DROP VIEW IF EXISTS survey_overdue_worklist RESTRICT;

DROP VIEW IF EXISTS survey_schedule RESTRICT;

DROP VIEW IF EXISTS ship_survey_audits RESTRICT;

DROP VIEW IF EXISTS ship_breakdown_survey_items RESTRICT;

DROP VIEW IF EXISTS flag_survey_matrices RESTRICT;

DROP VIEW IF EXISTS flag_case_authorizations RESTRICT;

DROP VIEW IF EXISTS class_notation_survey_requirements RESTRICT;

DROP VIEW IF EXISTS checklist_templates RESTRICT;

DROP VIEW IF EXISTS breakdown_template_node_survey_items RESTRICT;

DROP VIEW IF EXISTS survey_audit_catalog RESTRICT;

CREATE OR REPLACE VIEW survey_audit_catalog WITH (security_invoker=true) AS
 SELECT id,
    code,
    name,
    item_kind,
    description,
    certificate_type_code,
    survey_audit_type_code,
    flag_code,
    is_statutory,
    is_mandatory,
    is_periodical,
    window_before::text AS window_before,
    window_after::text AS window_after,
    window_before IS NOT NULL OR window_after IS NOT NULL AS has_window_period
   FROM core.survey_audit_catalog
  WHERE is_active IS TRUE
  ORDER BY flag_code NULLS FIRST, item_kind, name, code;

CREATE OR REPLACE VIEW certificate_types WITH (security_invoker=true) AS
 SELECT code,
    description,
    convention_code,
    flag_code
   FROM core.certificate_type
  ORDER BY flag_code NULLS FIRST, description, code;

CREATE OR REPLACE VIEW breakdown_template_node_survey_items WITH (security_invoker=true) AS
 SELECT si.id,
    si.template_node_id,
    n.template_id,
    si.survey_catalog_id,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    si.scheme,
    si.interval_months,
    si.created_at,
    si.updated_at
   FROM core.breakdown_template_node_survey_item si
     JOIN core.breakdown_template_node n ON n.id = si.template_node_id
     JOIN core.survey_audit_catalog sac ON sac.id = si.survey_catalog_id;

CREATE OR REPLACE VIEW checklist_templates WITH (security_invoker=true) AS
 SELECT rt.code,
    rt.survey_catalog_id,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    sac.is_periodical AS survey_catalog_is_periodical,
    rt.workflow_type_code,
    rt.name,
    rt.version,
    rt.status,
    rt.description,
    rt.is_active,
    rt.row_version,
    rt.created_at,
    rt.updated_at,
    pub.id AS published_version_id,
    pub.version_number AS published_version_number,
    drf.id AS draft_version_id,
    drf.version_number AS draft_version_number,
    ( SELECT count(*)::integer AS count
           FROM core.checklist_section cs
          WHERE cs.template_version_id = COALESCE(pub.id, drf.id) AND cs.is_active IS TRUE) AS section_count
   FROM core.checklist_template rt
     LEFT JOIN core.survey_audit_catalog sac ON sac.id = rt.survey_catalog_id
     LEFT JOIN LATERAL ( SELECT v.id,
            v.version_number
           FROM core.checklist_template_version v
          WHERE v.checklist_template_code::text = rt.code::text AND v.status::text = 'published'::text AND (v.effective_from IS NULL OR v.effective_from <= CURRENT_DATE)
          ORDER BY v.effective_from DESC NULLS LAST, v.version_number DESC
         LIMIT 1) pub ON true
     LEFT JOIN core.checklist_template_version drf ON drf.checklist_template_code::text = rt.code::text AND drf.status::text = 'draft'::text;

CREATE OR REPLACE VIEW class_notation_survey_requirements WITH (security_invoker=true) AS
 SELECT sr.id,
    sr.notation_id,
    sr.survey_catalog_id,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    sr.is_prerequisite_for_assignment,
    sr.period_months,
    sr.remarks,
    sr.is_active
   FROM core.class_notation_survey_requirement sr
     JOIN core.survey_audit_catalog sac ON sac.id = sr.survey_catalog_id
  ORDER BY sr.notation_id, sac.code;

CREATE OR REPLACE VIEW flag_case_authorizations WITH (security_invoker=true) AS
 SELECT a.id,
    a.flag_code,
    f.name AS flag_name,
    a.ship_id,
    s.name AS ship_name,
    s.imo_number,
    a.auth_scope,
    a.cert_code,
    a.survey_catalog_id,
    sc.code AS survey_catalog_code,
    sc.name AS survey_catalog_name,
    a.plan_type_code,
    pt.name AS plan_type_name,
    a.operation_code,
    a.reference_no,
    lower(a.effective_period) AS effective_from,
    upper(a.effective_period) AS effective_to,
    a.max_validity_months,
    a.conditions_text,
    a.source_document_id,
    a.status,
    a.created_by,
    a.created_at,
    a.submitted_by,
    a.submitted_at,
    a.approved_by,
    a.approved_at
   FROM fleet.flag_case_authorization a
     JOIN core.flag f ON f.code::text = a.flag_code::text
     JOIN fleet.ship s ON s.id = a.ship_id
     LEFT JOIN core.survey_audit_catalog sc ON sc.id = a.survey_catalog_id
     LEFT JOIN core.plan_approval_type pt ON pt.code = a.plan_type_code;

CREATE OR REPLACE VIEW flag_survey_matrices WITH (security_invoker=true) AS
 SELECT m.id,
    m.instrument_id,
    i.reference_no AS instrument_reference_no,
    i.status AS instrument_status,
    m.flag_code,
    m.survey_catalog_id,
    sc.code AS survey_catalog_code,
    sc.name AS survey_catalog_name,
    sc.certificate_type_code,
    sc.survey_audit_type_code,
    sc.item_kind,
    m.auth_level,
    m.notes,
    m.updated_at
   FROM core.flag_survey_matrix m
     JOIN core.ro_delegation_instrument i ON i.id = m.instrument_id
     JOIN core.survey_audit_catalog sc ON sc.id = m.survey_catalog_id;

CREATE OR REPLACE VIEW ship_breakdown_survey_items WITH (security_invoker=true) AS
 SELECT si.id,
    si.ship_id,
    si.ship_breakdown_node_id,
    sbn.code AS node_code,
    sbn.name AS node_name,
    sbn.status AS node_status,
    si.survey_catalog_id,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    si.scheme,
    si.interval_months,
    si.last_credited_date,
    si.last_credited_job_id,
    si.next_due_date,
    si.postponed_to,
    COALESCE(si.postponed_to, si.next_due_date) AS effective_due_date,
    si.status,
    si.created_at,
    si.updated_at,
    si.row_version
   FROM fleet.ship_breakdown_survey_item si
     JOIN fleet.ship_breakdown_node sbn ON sbn.id = si.ship_breakdown_node_id
     JOIN core.survey_audit_catalog sac ON sac.id = si.survey_catalog_id;

CREATE OR REPLACE VIEW ship_survey_audits WITH (security_invoker=true) AS
 SELECT sa.id,
    sa.ship_id,
    sa.org_id,
    sa.certificate_type_code,
    sa.certificate_id,
    sa.survey_catalog_id,
    sa.ship_class_notation_id,
    sa.survey_cycle_id,
    sa.obligation_kind,
    sa.cycle_anniversary_index,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    sac.item_kind,
    sa.description,
    sa.last_held_date,
    sa.place_held,
    sa.completed_for_cycle,
    sa.commenced_date,
    sa.commenced_job_id,
    sa.last_completed_job_id,
    sa.due_date,
    sa.postponement_date,
    sa.extension_until,
    sa.extension_basis,
    sa.extension_document_id,
    sa.satisfied_by_survey_audit_id,
    sa.schedule_status,
    sas.name AS schedule_status_name,
    sa.window_from,
    sa.window_to,
    sa.fee,
    sa.is_ordered,
    sa.is_active,
    sa.created_at,
    sa.updated_at,
    sac.is_periodical AS survey_catalog_is_periodical,
        CASE
            WHEN sa.is_active IS NOT TRUE THEN 'inactive'::text
            WHEN sa.completed_for_cycle IS TRUE THEN 'completed'::text
            WHEN sa.satisfied_by_survey_audit_id IS NOT NULL THEN 'waived'::text
            WHEN sa.commenced_date IS NOT NULL AND (sa.last_held_date IS NULL OR sa.commenced_date > sa.last_held_date) THEN 'in_progress'::text
            WHEN COALESCE(sa.extension_until, sa.postponement_date) IS NOT NULL AND CURRENT_DATE <= COALESCE(sa.extension_until, sa.postponement_date) AND COALESCE(sa.window_to, sa.due_date) IS NOT NULL AND CURRENT_DATE > COALESCE(sa.window_to, sa.due_date) THEN 'extended'::text
            WHEN COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) IS NOT NULL AND CURRENT_DATE > COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) THEN 'overdue'::text
            WHEN sa.due_date IS NOT NULL AND CURRENT_DATE >= sa.due_date THEN 'due'::text
            WHEN sa.window_from IS NOT NULL AND CURRENT_DATE >= sa.window_from THEN 'in_window'::text
            ELSE 'not_due'::text
        END AS derived_status
   FROM fleet.survey_audit sa
     LEFT JOIN core.survey_audit_catalog sac ON sac.id = sa.survey_catalog_id
     LEFT JOIN core.survey_audit_status sas ON sas.code::text = sa.schedule_status::text;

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

CREATE OR REPLACE VIEW survey_overdue_worklist WITH (security_invoker=true) AS
 SELECT ss.id AS survey_audit_id,
    ss.ship_id,
    ss.ship_name,
    ss.imo_number,
    ss.flag_code,
    ss.flag_is_hssc,
    s.responsible_office_unit_id,
    ss.certificate_id,
    ss.certificate_type_code,
    ss.survey_catalog_id,
    ss.survey_catalog_code,
    ss.survey_catalog_name,
    ss.cycle_kind,
    ss.obligation_kind,
    ss.description,
    ss.due_date,
    ss.window_from,
    ss.window_to,
    ss.extension_until,
    ss.postponement_date,
    ss.derived_status,
    - ss.days_to_window_end AS overdue_days,
    ss.certificate_validity_status,
        CASE
            WHEN ss.cycle_kind = 'class'::text THEN 'class_suspension_review'::text
            WHEN ss.cycle_kind = ANY (ARRAY['ism'::text, 'isps'::text, 'mlc'::text]) THEN 'audit_overdue_review'::text
            ELSE 'flag_notification_invalid_cert'::text
        END AS recommended_action
   FROM survey_schedule ss
     JOIN fleet.ship s ON s.id = ss.ship_id
  WHERE ss.derived_status = 'overdue'::text AND ss.cycle_is_provisional IS FALSE;

CREATE OR REPLACE FUNCTION flag_cert_matrix_upsert(
    p_instrument_id uuid,
    p_cert_code text,
    p_document_outcome_code text DEFAULT 'CONVENTION_CERT',
    p_full_term_auth text DEFAULT 'none',
    p_short_term_auth text DEFAULT 'none',
    p_conditional_auth text DEFAULT 'none',
    p_endorse_auth text DEFAULT 'none',
    p_extend_auth text DEFAULT 'none',
    p_exemption_auth text DEFAULT 'none',
    p_convention_code text DEFAULT NULL,
    p_template_code text DEFAULT NULL,
    p_max_validity_months integer DEFAULT NULL,
    p_ship_type_iacs text DEFAULT NULL,
    p_min_gt numeric DEFAULT NULL,
    p_max_gt numeric DEFAULT NULL,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_inst core.ro_delegation_instrument;
  v_id uuid;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: matrix can only be edited while instrument is draft' using errcode = '22023';
  end if;

  if exists (
    select 1 from core.certificate_type ct
     where ct.code = p_cert_code
       and ct.flag_code is not null
       and ct.flag_code <> v_inst.flag_code
  ) then
    raise exception 'invalid_flag_scope: certificate % belongs to another flag administration', p_cert_code using errcode = '22023';
  end if;

  if p_full_term_auth = 'none'
     and p_short_term_auth = 'none'
     and p_conditional_auth = 'none'
     and p_endorse_auth = 'none'
     and p_extend_auth = 'none'
     and p_exemption_auth = 'none'
  then
    delete from core.flag_cert_matrix
     where instrument_id = p_instrument_id
       and cert_code = p_cert_code;
    return null;
  end if;

  insert into core.flag_cert_matrix (
    instrument_id, flag_code, cert_code, convention_code, document_outcome_code,
    full_term_auth, short_term_auth, conditional_auth, endorse_auth, extend_auth, exemption_auth,
    template_code, max_validity_months, ship_type_iacs, min_gt, max_gt, notes,
    created_by, updated_by
  ) values (
    p_instrument_id, v_inst.flag_code, p_cert_code, p_convention_code, p_document_outcome_code,
    p_full_term_auth, p_short_term_auth, p_conditional_auth, p_endorse_auth, p_extend_auth, p_exemption_auth,
    p_template_code, p_max_validity_months, p_ship_type_iacs, p_min_gt, p_max_gt, p_notes,
    v_uid, v_uid
  )
  on conflict (instrument_id, cert_code) do update
    set convention_code = excluded.convention_code,
        document_outcome_code = excluded.document_outcome_code,
        full_term_auth = excluded.full_term_auth,
        short_term_auth = excluded.short_term_auth,
        conditional_auth = excluded.conditional_auth,
        endorse_auth = excluded.endorse_auth,
        extend_auth = excluded.extend_auth,
        exemption_auth = excluded.exemption_auth,
        template_code = excluded.template_code,
        max_validity_months = excluded.max_validity_months,
        ship_type_iacs = excluded.ship_type_iacs,
        min_gt = excluded.min_gt,
        max_gt = excluded.max_gt,
        notes = excluded.notes,
        updated_by = v_uid,
        updated_at = now()
  returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_plan_matrix_upsert(
    p_instrument_id uuid,
    p_plan_type_code text,
    p_auth_level text DEFAULT 'none',
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_inst core.ro_delegation_instrument;
  v_id uuid;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: matrix can only be edited while instrument is draft' using errcode = '22023';
  end if;

  if exists (
    select 1 from core.plan_approval_type pt
     where pt.code = p_plan_type_code
       and pt.flag_code is not null
       and pt.flag_code <> v_inst.flag_code
  ) then
    raise exception 'invalid_flag_scope: plan approval type % belongs to another flag administration', p_plan_type_code using errcode = '22023';
  end if;

  if p_auth_level = 'none' then
    delete from core.flag_plan_matrix
     where instrument_id = p_instrument_id
       and plan_type_code = p_plan_type_code;
    return null;
  end if;

  insert into core.flag_plan_matrix (
    instrument_id, flag_code, plan_type_code, auth_level, notes, created_by, updated_by
  ) values (
    p_instrument_id, v_inst.flag_code, p_plan_type_code, p_auth_level, p_notes, v_uid, v_uid
  )
  on conflict (instrument_id, plan_type_code) do update
    set auth_level = excluded.auth_level,
        notes = excluded.notes,
        updated_by = v_uid,
        updated_at = now()
  returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_survey_matrix_upsert(
    p_instrument_id uuid,
    p_survey_catalog_id integer,
    p_auth_level text DEFAULT 'none',
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_inst core.ro_delegation_instrument;
  v_id uuid;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: matrix can only be edited while instrument is draft' using errcode = '22023';
  end if;

  if exists (
    select 1 from core.survey_audit_catalog sc
     where sc.id = p_survey_catalog_id
       and sc.flag_code is not null
       and sc.flag_code <> v_inst.flag_code
  ) then
    raise exception 'invalid_flag_scope: survey catalog item % belongs to another flag administration', p_survey_catalog_id using errcode = '22023';
  end if;

  if p_auth_level = 'none' then
    delete from core.flag_survey_matrix
     where instrument_id = p_instrument_id
       and survey_catalog_id = p_survey_catalog_id;
    return null;
  end if;

  insert into core.flag_survey_matrix (
    instrument_id, flag_code, survey_catalog_id, auth_level, notes, created_by, updated_by
  ) values (
    p_instrument_id, v_inst.flag_code, p_survey_catalog_id, p_auth_level, p_notes, v_uid, v_uid
  )
  on conflict (instrument_id, survey_catalog_id) do update
    set auth_level = excluded.auth_level,
        notes = excluded.notes,
        updated_by = v_uid,
        updated_at = now()
  returning id into v_id;

  return v_id;
end;
$$;

GRANT EXECUTE ON FUNCTION flag_national_cert_add(p_instrument_id uuid, p_cert_code text, p_description text, p_endorsement_profile text, p_document_outcome_code text, p_full_term_auth text, p_short_term_auth text, p_conditional_auth text, p_endorse_auth text, p_extend_auth text, p_exemption_auth text, p_max_validity_months integer, p_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_national_cert_add(p_instrument_id uuid, p_cert_code text, p_description text, p_endorsement_profile text, p_document_outcome_code text, p_full_term_auth text, p_short_term_auth text, p_conditional_auth text, p_endorse_auth text, p_extend_auth text, p_exemption_auth text, p_max_validity_months integer, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION flag_national_cert_add(p_instrument_id uuid, p_cert_code text, p_description text, p_endorsement_profile text, p_document_outcome_code text, p_full_term_auth text, p_short_term_auth text, p_conditional_auth text, p_endorse_auth text, p_extend_auth text, p_exemption_auth text, p_max_validity_months integer, p_notes text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION flag_national_plan_add(p_instrument_id uuid, p_code text, p_name text, p_category text, p_certificate_type_code text, p_auth_level text, p_description text, p_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_national_plan_add(p_instrument_id uuid, p_code text, p_name text, p_category text, p_certificate_type_code text, p_auth_level text, p_description text, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION flag_national_plan_add(p_instrument_id uuid, p_code text, p_name text, p_category text, p_certificate_type_code text, p_auth_level text, p_description text, p_notes text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION flag_national_survey_add(p_instrument_id uuid, p_code text, p_name text, p_item_kind text, p_certificate_type_code text, p_survey_audit_type_code text, p_auth_level text, p_description text, p_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_national_survey_add(p_instrument_id uuid, p_code text, p_name text, p_item_kind text, p_certificate_type_code text, p_survey_audit_type_code text, p_auth_level text, p_description text, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION flag_national_survey_add(p_instrument_id uuid, p_code text, p_name text, p_item_kind text, p_certificate_type_code text, p_survey_audit_type_code text, p_auth_level text, p_description text, p_notes text) TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO ext_user;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_auditor;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_compliance;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_coordinator;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_finance;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_hr;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_manager;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_surveyor;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_training;

GRANT SELECT ON TABLE breakdown_template_node_survey_items TO int_viewer;

GRANT SELECT ON TABLE checklist_templates TO int_auditor;

GRANT SELECT ON TABLE checklist_templates TO int_compliance;

GRANT SELECT ON TABLE checklist_templates TO int_coordinator;

GRANT SELECT ON TABLE checklist_templates TO int_finance;

GRANT SELECT ON TABLE checklist_templates TO int_hr;

GRANT SELECT ON TABLE checklist_templates TO int_manager;

GRANT SELECT ON TABLE checklist_templates TO int_surveyor;

GRANT SELECT ON TABLE checklist_templates TO int_sysadmin;

GRANT SELECT ON TABLE checklist_templates TO int_training;

GRANT SELECT ON TABLE checklist_templates TO int_viewer;

GRANT SELECT ON TABLE class_notation_survey_requirements TO ext_user;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_auditor;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_compliance;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_coordinator;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_finance;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_hr;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_manager;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_surveyor;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_sysadmin;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_training;

GRANT SELECT ON TABLE class_notation_survey_requirements TO int_viewer;

GRANT SELECT ON TABLE flag_case_authorizations TO int_auditor;

GRANT SELECT ON TABLE flag_case_authorizations TO int_compliance;

GRANT SELECT ON TABLE flag_case_authorizations TO int_coordinator;

GRANT SELECT ON TABLE flag_case_authorizations TO int_finance;

GRANT SELECT ON TABLE flag_case_authorizations TO int_hr;

GRANT SELECT ON TABLE flag_case_authorizations TO int_manager;

GRANT SELECT ON TABLE flag_case_authorizations TO int_surveyor;

GRANT SELECT ON TABLE flag_case_authorizations TO int_sysadmin;

GRANT SELECT ON TABLE flag_case_authorizations TO int_training;

GRANT SELECT ON TABLE flag_case_authorizations TO int_viewer;

GRANT SELECT ON TABLE flag_survey_matrices TO int_auditor;

GRANT SELECT ON TABLE flag_survey_matrices TO int_compliance;

GRANT SELECT ON TABLE flag_survey_matrices TO int_coordinator;

GRANT SELECT ON TABLE flag_survey_matrices TO int_finance;

GRANT SELECT ON TABLE flag_survey_matrices TO int_hr;

GRANT SELECT ON TABLE flag_survey_matrices TO int_manager;

GRANT SELECT ON TABLE flag_survey_matrices TO int_surveyor;

GRANT SELECT ON TABLE flag_survey_matrices TO int_sysadmin;

GRANT SELECT ON TABLE flag_survey_matrices TO int_training;

GRANT SELECT ON TABLE flag_survey_matrices TO int_viewer;

GRANT SELECT ON TABLE plan_approval_types TO ext_user;

GRANT SELECT ON TABLE plan_approval_types TO int_auditor;

GRANT SELECT ON TABLE plan_approval_types TO int_compliance;

GRANT SELECT ON TABLE plan_approval_types TO int_coordinator;

GRANT SELECT ON TABLE plan_approval_types TO int_finance;

GRANT SELECT ON TABLE plan_approval_types TO int_hr;

GRANT SELECT ON TABLE plan_approval_types TO int_manager;

GRANT SELECT ON TABLE plan_approval_types TO int_surveyor;

GRANT SELECT ON TABLE plan_approval_types TO int_sysadmin;

GRANT SELECT ON TABLE plan_approval_types TO int_training;

GRANT SELECT ON TABLE plan_approval_types TO int_viewer;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_training;

GRANT SELECT ON TABLE ship_breakdown_survey_items TO int_viewer;

GRANT SELECT ON TABLE ship_survey_audits TO ext_user;

GRANT SELECT ON TABLE ship_survey_audits TO int_auditor;

GRANT SELECT ON TABLE ship_survey_audits TO int_compliance;

GRANT SELECT ON TABLE ship_survey_audits TO int_coordinator;

GRANT SELECT ON TABLE ship_survey_audits TO int_finance;

GRANT SELECT ON TABLE ship_survey_audits TO int_hr;

GRANT SELECT ON TABLE ship_survey_audits TO int_manager;

GRANT SELECT ON TABLE ship_survey_audits TO int_surveyor;

GRANT SELECT ON TABLE ship_survey_audits TO int_sysadmin;

GRANT SELECT ON TABLE ship_survey_audits TO int_training;

GRANT SELECT ON TABLE ship_survey_audits TO int_viewer;

GRANT SELECT ON TABLE survey_audit_catalog TO ext_user;

GRANT SELECT ON TABLE survey_audit_catalog TO int_auditor;

GRANT SELECT ON TABLE survey_audit_catalog TO int_compliance;

GRANT SELECT ON TABLE survey_audit_catalog TO int_coordinator;

GRANT SELECT ON TABLE survey_audit_catalog TO int_finance;

GRANT SELECT ON TABLE survey_audit_catalog TO int_hr;

GRANT SELECT ON TABLE survey_audit_catalog TO int_manager;

GRANT SELECT ON TABLE survey_audit_catalog TO int_surveyor;

GRANT SELECT ON TABLE survey_audit_catalog TO int_sysadmin;

GRANT SELECT ON TABLE survey_audit_catalog TO int_training;

GRANT SELECT ON TABLE survey_audit_catalog TO int_viewer;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_auditor;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_compliance;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_coordinator;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_finance;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_hr;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_manager;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_surveyor;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_sysadmin;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_training;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_viewer;

GRANT SELECT ON TABLE survey_schedule TO ext_user;

GRANT SELECT ON TABLE survey_schedule TO int_auditor;

GRANT SELECT ON TABLE survey_schedule TO int_compliance;

GRANT SELECT ON TABLE survey_schedule TO int_coordinator;

GRANT SELECT ON TABLE survey_schedule TO int_finance;

GRANT SELECT ON TABLE survey_schedule TO int_hr;

GRANT SELECT ON TABLE survey_schedule TO int_manager;

GRANT SELECT ON TABLE survey_schedule TO int_surveyor;

GRANT SELECT ON TABLE survey_schedule TO int_sysadmin;

GRANT SELECT ON TABLE survey_schedule TO int_training;

GRANT SELECT ON TABLE survey_schedule TO int_viewer;
