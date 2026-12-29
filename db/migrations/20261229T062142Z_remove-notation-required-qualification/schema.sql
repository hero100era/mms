-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

GRANT EXECUTE ON FUNCTION assert_notation_qualification(p_user_id uuid, p_notation_id integer) TO PUBLIC;

DROP FUNCTION IF EXISTS assert_notation_qualification(uuid, integer);

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER TABLE class_notation DROP COLUMN required_qualification_code;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_required_qualification_code text, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[]) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_required_qualification_code text, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[]) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_required_qualification_code text, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[]) FROM int_manager;

REVOKE EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_required_qualification_code text, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[]) FROM int_sysadmin;

DROP FUNCTION IF EXISTS class_notation_upsert(integer, integer, integer, text, text, text, text, boolean, text, text, text, date, boolean, boolean, text, date, date, integer, boolean, integer, text[]);

CREATE OR REPLACE FUNCTION class_notation_upsert(
    p_id integer DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL,
    p_group_id integer DEFAULT NULL,
    p_notation_code text DEFAULT NULL,
    p_notation_symbol text DEFAULT NULL,
    p_notation_name text DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_is_parameterized boolean DEFAULT false,
    p_parameter_template text DEFAULT NULL,
    p_applicable_rules text DEFAULT NULL,
    p_rule_reference text DEFAULT NULL,
    p_rule_edition date DEFAULT NULL,
    p_requires_design_review boolean DEFAULT false,
    p_requires_assignment_survey boolean DEFAULT true,
    p_effective_from date DEFAULT NULL,
    p_superseded_date date DEFAULT NULL,
    p_superseded_by integer DEFAULT NULL,
    p_is_active boolean DEFAULT true,
    p_display_order integer DEFAULT 0,
    p_ship_type_codes text[] DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id integer;
  v_code text := btrim(coalesce(p_notation_code, ''));
  v_name text := btrim(coalesce(p_notation_name, ''));
  v_existing record;
  v_vt text;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');

  if v_code = '' then
    raise exception 'notation_code_required' using errcode = '22023';
  end if;
  if v_name = '' then
    raise exception 'notation_name_required' using errcode = '22023';
  end if;
  if p_group_id is null or not exists (select 1 from core.notation_group where id = p_group_id) then
    raise exception 'notation_group_not_found' using errcode = 'P0002';
  end if;

  if p_id is null then
    insert into core.class_notation (
      group_id, notation_code, notation_symbol, notation_name,
      description, is_parameterized, parameter_template, applicable_rules,
      rule_reference, rule_edition, requires_design_review, requires_assignment_survey,
      effective_from, superseded_date, superseded_by,
      is_active, display_order
    ) values (
      p_group_id, v_code, nullif(btrim(coalesce(p_notation_symbol, '')), ''), v_name,
      nullif(btrim(coalesce(p_description, '')), ''), coalesce(p_is_parameterized, false),
      nullif(btrim(coalesce(p_parameter_template, '')), ''),
      nullif(btrim(coalesce(p_applicable_rules, '')), ''),
      nullif(btrim(coalesce(p_rule_reference, '')), ''), p_rule_edition,
      coalesce(p_requires_design_review, false), coalesce(p_requires_assignment_survey, true),
      p_effective_from, p_superseded_date, p_superseded_by,
      coalesce(p_is_active, true), coalesce(p_display_order, 0)
    )
    returning id into v_id;
  else
    select * into v_existing from core.class_notation where id = p_id for update;
    if not found then
      raise exception 'notation_not_found' using errcode = 'P0002';
    end if;
    if p_expected_row_version is not null and v_existing.row_version <> p_expected_row_version then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;
    if p_superseded_by is not null and p_superseded_by = p_id then
      raise exception 'cannot_supersede_self' using errcode = '22023';
    end if;

    update core.class_notation
       set group_id = p_group_id,
           notation_code = v_code,
           notation_symbol = nullif(btrim(coalesce(p_notation_symbol, '')), ''),
           notation_name = v_name,
           description = nullif(btrim(coalesce(p_description, '')), ''),
           is_parameterized = coalesce(p_is_parameterized, false),
           parameter_template = nullif(btrim(coalesce(p_parameter_template, '')), ''),
           applicable_rules = nullif(btrim(coalesce(p_applicable_rules, '')), ''),
           rule_reference = nullif(btrim(coalesce(p_rule_reference, '')), ''),
           rule_edition = p_rule_edition,
           requires_design_review = coalesce(p_requires_design_review, false),
           requires_assignment_survey = coalesce(p_requires_assignment_survey, true),
           effective_from = p_effective_from,
           superseded_date = p_superseded_date,
           superseded_by = p_superseded_by,
           is_active = coalesce(p_is_active, true),
           display_order = coalesce(p_display_order, 0)
     where id = p_id
     returning id into v_id;
  end if;

  if p_ship_type_codes is not null then
    delete from core.class_notation_ship_type where notation_id = v_id;
    foreach v_vt in array p_ship_type_codes
    loop
      if nullif(btrim(coalesce(v_vt, '')), '') is not null then
        insert into core.class_notation_ship_type (notation_id, vessel_type_code)
        values (v_id, upper(btrim(v_vt)))
        on conflict do nothing;
      end if;
    end loop;
  end if;

  perform private.emit_event(
    'core.class_notation.saved',
    'success',
    'class_notation',
    null,
    null,
    null,
    jsonb_build_object(
      'notation_id', v_id,
      'notation_code', v_code,
      'is_active', coalesce(p_is_active, true)
    )
  );

  return v_id;
end;
$$;

REVOKE EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[]) FROM PUBLIC;

DROP VIEW IF EXISTS class_notations RESTRICT;

CREATE OR REPLACE VIEW class_notations WITH (security_invoker=true) AS
 SELECT cn.id,
    cn.group_id,
    ng.group_code,
    ng.group_name,
    ng.display_order AS group_display_order,
    cn.notation_code,
    cn.notation_symbol,
    cn.notation_name,
    cn.description,
    cn.is_parameterized,
    cn.parameter_template,
    cn.applicable_rules,
    cn.rule_reference,
    cn.rule_edition,
    cn.requires_design_review,
    cn.requires_assignment_survey,
    cn.effective_from,
    cn.superseded_date,
    cn.superseded_by,
    sup.notation_code AS superseded_by_code,
    cn.is_active,
    cn.display_order,
    cn.row_version,
    cn.created_at,
    cn.updated_at,
    COALESCE(( SELECT array_agg(st.vessel_type_code ORDER BY st.vessel_type_code) AS array_agg
           FROM core.class_notation_ship_type st
          WHERE st.notation_id = cn.id), '{}'::character varying[]) AS ship_type_codes,
    ( SELECT count(*)::integer AS count
           FROM core.class_notation_parameter p
          WHERE p.notation_id = cn.id) AS parameter_count,
    ( SELECT count(*)::integer AS count
           FROM core.class_notation_survey_requirement sr
          WHERE sr.notation_id = cn.id AND sr.is_active IS TRUE) AS survey_requirement_count
   FROM core.class_notation cn
     JOIN core.notation_group ng ON ng.id = cn.group_id
     LEFT JOIN core.class_notation sup ON sup.id = cn.superseded_by;

DROP VIEW IF EXISTS ship_class_notations RESTRICT;

CREATE OR REPLACE VIEW ship_class_notations WITH (security_invoker=true) AS
 SELECT scn.id,
    scn.ship_id,
    scn.notation_id,
    cn.notation_code,
    cn.notation_symbol,
    cn.notation_name,
    cn.group_id,
    ng.group_code,
    ng.group_name,
    ng.display_order AS group_display_order,
    cn.is_parameterized,
    cn.parameter_template,
    scn.status,
        CASE
            WHEN scn.status = 'active'::text AND COALESCE(cs.suspends_notations, false) THEN 'suspended_by_class'::text
            ELSE scn.status
        END AS effective_status,
    scn.display_order,
    scn.assigned_date,
    scn.effective_date,
    scn.expiry_date,
    scn.parameter_values,
    private.render_notation_token(cn.notation_code::text, cn.notation_symbol::text, cn.is_parameterized, cn.parameter_template::text, scn.parameter_values) AS resolved_notation,
    scn.approved_by,
    private.staff_display_name(scn.approved_by) AS approved_by_name,
    scn.approval_reference,
    scn.survey_request_id,
    scn.job_id,
    scn.remarks,
    scn.is_current,
    scn.row_version,
    scn.created_by,
    private.staff_display_name(scn.created_by) AS created_by_name,
    scn.created_at,
    scn.updated_at
   FROM fleet.ship_class_notation scn
     JOIN fleet.ship s ON s.id = scn.ship_id
     JOIN core.class_notation cn ON cn.id = scn.notation_id
     JOIN core.notation_group ng ON ng.id = cn.group_id
     LEFT JOIN core.class_status cs ON cs.code::text = s.class_status::text;

CREATE OR REPLACE FUNCTION ship_notation_assign(
    p_ship_class_notation_id uuid,
    p_expected_row_version integer,
    p_assigned_date date DEFAULT CURRENT_DATE,
    p_effective_date date DEFAULT CURRENT_DATE,
    p_approval_reference text DEFAULT NULL,
    p_job_id uuid DEFAULT NULL,
    p_remarks text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_row record;
  v_ship record;
  v_not record;
  v_eff date := coalesce(p_effective_date, p_assigned_date, current_date);
  v_asg date := coalesce(p_assigned_date, current_date);
  v_schedules_created integer := 0;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_manager']);
  perform private.assert_authority('fleet.ship.notation.assign');

  select * into v_row
    from fleet.ship_class_notation scn
   where scn.id = p_ship_class_notation_id
     for update;
  if not found then
    raise exception 'ship_notation_not_found' using errcode = 'P0002';
  end if;

  if v_row.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_row.status <> 'requested' then
    raise exception 'invalid_notation_transition' using errcode = '22023';
  end if;

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = v_row.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  -- ADR-0037 OD-5: 4-eyes separation of duties on assignment
  if v_row.created_by = v_uid then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if p_job_id is not null and not exists (
    select 1 from survey.job j where j.id = p_job_id and j.ship_id = v_row.ship_id
  ) then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  -- Enforce prerequisites ('requires') and re-verify compatibility & cardinality on activation
  perform private.validate_ship_notation_addition(v_row.ship_id, v_row.notation_id, v_row.id, true);

  select cn.notation_code, cn.requires_design_review, cn.requires_assignment_survey
    into v_not
    from core.class_notation cn
   where cn.id = v_row.notation_id;

  -- N-06: Enforce notation assignment survey, design review, and prerequisite survey gates
  if coalesce(v_not.requires_assignment_survey, false) is true
     and coalesce(p_job_id, v_row.job_id) is null then
    raise exception 'assignment_survey_job_required' using errcode = '22023';
  end if;
  if coalesce(v_not.requires_design_review, false) is true
     and coalesce(nullif(btrim(coalesce(p_approval_reference, '')), ''), v_row.approval_reference) is null then
    raise exception 'design_review_reference_required' using errcode = '22023';
  end if;
  if exists (
    select 1
      from core.class_notation_survey_requirement sr
     where sr.notation_id = v_row.notation_id
       and sr.is_prerequisite_for_assignment is true
       and sr.is_active is true
       and not exists (
         select 1
           from fleet.survey_audit sa
          where sa.ship_id = v_row.ship_id
            and sa.survey_catalog_id = sr.survey_catalog_id
            and sa.last_held_date is not null
       )
       and not exists (
         select 1
           from survey.survey_line sl
          where sl.job_id = coalesce(p_job_id, v_row.job_id)
            and sl.survey_catalog_id = sr.survey_catalog_id
            and sl.execution_status = 'completed'
       )
  ) then
    raise exception 'prerequisite_assignment_survey_incomplete' using errcode = '22023';
  end if;

  update fleet.ship_class_notation
     set status = 'active',
         assigned_date = v_asg,
         effective_date = v_eff,
         approved_by = v_uid,
         approval_reference = coalesce(nullif(btrim(coalesce(p_approval_reference, '')), ''), approval_reference),
         job_id = coalesce(p_job_id, job_id),
         remarks = coalesce(nullif(btrim(coalesce(p_remarks, '')), ''), remarks),
         is_current = true
   where id = v_row.id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    parameter_values_before,
    parameter_values_after,
    approval_reference,
    job_id,
    internal_note,
    actor_id
  ) values (
    v_row.id,
    v_row.ship_id,
    'assigned',
    'requested',
    'active',
    v_eff,
    v_row.parameter_values,
    v_row.parameter_values,
    nullif(btrim(coalesce(p_approval_reference, '')), ''),
    coalesce(p_job_id, v_row.job_id),
    nullif(btrim(coalesce(p_remarks, '')), ''),
    v_uid
  );

  -- Phase 4: Auto-schedule periodic surveys & flag active Classification certificates
  v_schedules_created := private.sync_notation_survey_schedules(v_row.id, v_row.ship_id, v_row.notation_id, v_eff);
  perform private.flag_class_certificates_reissue(v_row.ship_id);

  perform private.emit_event(
    'fleet.ship_notation.assigned',
    'success',
    'ship_class_notation',
    v_row.id,
    v_ship.responsible_office_unit_id,
    null,
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'imo_number', v_ship.imo_number,
      'notation_code', v_not.notation_code,
      'assigned_date', v_asg,
      'effective_date', v_eff,
      'approval_reference', p_approval_reference,
      'schedules_created', v_schedules_created
    )
  );
end;
$$;

GRANT EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[]) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[]) TO int_manager;

GRANT EXECUTE ON FUNCTION class_notation_upsert(p_id integer, p_expected_row_version integer, p_group_id integer, p_notation_code text, p_notation_symbol text, p_notation_name text, p_description text, p_is_parameterized boolean, p_parameter_template text, p_applicable_rules text, p_rule_reference text, p_rule_edition date, p_requires_design_review boolean, p_requires_assignment_survey boolean, p_effective_from date, p_superseded_date date, p_superseded_by integer, p_is_active boolean, p_display_order integer, p_ship_type_codes text[]) TO int_sysadmin;

GRANT SELECT ON TABLE class_notations TO ext_user;

GRANT SELECT ON TABLE class_notations TO int_auditor;

GRANT SELECT ON TABLE class_notations TO int_compliance;

GRANT SELECT ON TABLE class_notations TO int_coordinator;

GRANT SELECT ON TABLE class_notations TO int_finance;

GRANT SELECT ON TABLE class_notations TO int_hr;

GRANT SELECT ON TABLE class_notations TO int_manager;

GRANT SELECT ON TABLE class_notations TO int_surveyor;

GRANT SELECT ON TABLE class_notations TO int_sysadmin;

GRANT SELECT ON TABLE class_notations TO int_training;

GRANT SELECT ON TABLE class_notations TO int_viewer;

GRANT SELECT ON TABLE ship_class_notations TO ext_user;

GRANT SELECT ON TABLE ship_class_notations TO int_auditor;

GRANT SELECT ON TABLE ship_class_notations TO int_compliance;

GRANT SELECT ON TABLE ship_class_notations TO int_coordinator;

GRANT SELECT ON TABLE ship_class_notations TO int_finance;

GRANT SELECT ON TABLE ship_class_notations TO int_hr;

GRANT SELECT ON TABLE ship_class_notations TO int_manager;

GRANT SELECT ON TABLE ship_class_notations TO int_surveyor;

GRANT SELECT ON TABLE ship_class_notations TO int_sysadmin;

GRANT SELECT ON TABLE ship_class_notations TO int_training;

GRANT SELECT ON TABLE ship_class_notations TO int_viewer;
