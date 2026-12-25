create view api.certificate_types
with (security_invoker = true)
as
select code, description, convention_code, flag_code
  from core.certificate_type
 order by flag_code nulls first, description, code;

create view api.classification_societies
with (security_invoker = true)
as
select code, name
  from core.classification_society
 order by name, code;

create view api.certificate_statuses
with (security_invoker = true)
as
select code, name
  from core.certificate_status
 order by code;

create view api.certificate_validity_types
with (security_invoker = true)
as
select code, name
  from core.certificate_validity_type
 order by code;

create view api.certificate_categories
with (security_invoker = true)
as
select code, name
  from core.certificate_category
 order by code;

create view api.certificate_internal_categories
with (security_invoker = true)
as
select code, name, description
  from core.certificate_internal_category
 order by code;

create view api.survey_audit_catalog
with (security_invoker = true)
as
select id, code, name, item_kind, description,
       certificate_type_code, survey_audit_type_code,
       flag_code,
       is_statutory, is_mandatory, is_periodical,
       window_before::text as window_before,
       window_after::text as window_after,
       (window_before is not null or window_after is not null) as has_window_period
  from core.survey_audit_catalog
 where is_active is true
 order by flag_code nulls first, item_kind, name, code;

create view api.survey_audit_statuses
with (security_invoker = true)
as
select code, name
  from core.survey_audit_status
 order by code;

grant select on api.certificate_types to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant select on api.classification_societies to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant select on api.certificate_statuses to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant select on api.certificate_validity_types to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant select on api.certificate_categories to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant select on api.certificate_internal_categories to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant select on api.survey_audit_catalog to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant select on api.survey_audit_statuses to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function api.ship_certificate_create(
  p_ship_id uuid,
  p_cert_code text,
  p_issue_date date,
  p_issuing_society_code text default 'CCS',
  p_status text default 'V',
  p_validity_type text default 'F',
  p_category text default 'IC',
  p_internal_category text default 'ST',
  p_expiry_date date default null,
  p_extended_date date default null,
  p_description text default null,
  p_remarks text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
  if upper(coalesce(nullif(btrim(p_issuing_society_code), ''), 'CCS')) = upper(private.own_society_code()) then
    raise exception 'rina_certificate_requires_released_report' using errcode = '42501';
  end if;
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

create function api.ship_survey_audit_create(
  p_ship_id uuid,
  p_last_held_date date default null,
  p_place_held text default 'Newbuilding',
  p_certificate_id uuid default null,
  p_survey_catalog_id integer default null,
  p_description text default null,
  p_schedule_status text default null,
  p_anniversary_index smallint default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_role text := coalesce(private.active_role(), '');
  v_ship fleet.ship;
  v_cert fleet.certificate;
  v_cat core.survey_audit_catalog;
  v_cert_type_code varchar(10);
  v_desc text;
  v_place text := left(coalesce(nullif(btrim(p_place_held), ''), 'Newbuilding'), 50);
  v_status text := nullif(btrim(p_schedule_status), '');
  v_cycle_id uuid;
  v_obligation_kind text;
  v_anniv_idx smallint;
  v_win record;
begin
  v_role := private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('fleet.survey_audit.create');

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if p_certificate_id is not null then
    select * into v_cert
      from fleet.certificate
     where id = p_certificate_id and ship_id = p_ship_id;
    if not found then
      raise exception 'certificate_not_found' using errcode = 'P0002';
    end if;
    v_cert_type_code := v_cert.cert_code;
  end if;

  if p_survey_catalog_id is not null then
    select * into v_cat
      from core.survey_audit_catalog
     where id = p_survey_catalog_id;
    if not found then
      raise exception 'survey_catalog_not_found' using errcode = 'P0002';
    end if;
    v_cert_type_code := coalesce(v_cert_type_code, v_cat.certificate_type_code);
  end if;

  v_desc := left(coalesce(nullif(btrim(p_description), ''), v_cat.name), 120);
  if v_desc is null then
    raise exception 'description_required' using errcode = '22023';
  end if;

  v_obligation_kind := coalesce(
    v_cat.obligation_kind,
    case when v_cat.id is not null then private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind) else 'other' end
  );

  -- V17: Validate p_anniversary_index range per obligation kind
  if p_anniversary_index is not null then
    if v_obligation_kind = 'annual' and p_anniversary_index not between 1 and 4 then
      raise exception 'invalid_anniversary_index: annual must be between 1 and 4' using errcode = '22023';
    elsif v_obligation_kind in ('intermediate', 'audit_intermediate') and p_anniversary_index not between 2 and 3 then
      raise exception 'invalid_anniversary_index: intermediate must be 2 or 3' using errcode = '22023';
    elsif v_obligation_kind in ('renewal', 'audit_renewal') and p_anniversary_index <> 5 then
      raise exception 'invalid_anniversary_index: renewal must be 5' using errcode = '22023';
    elsif p_anniversary_index not between 1 and 5 then
      raise exception 'invalid_anniversary_index: must be between 1 and 5' using errcode = '22023';
    end if;
  end if;

  v_anniv_idx := coalesce(
    p_anniversary_index,
    case
      when v_obligation_kind = 'annual' or v_cat.window_rule = 'each_anniversary' then 1::smallint
      when v_obligation_kind in ('intermediate', 'audit_intermediate') or v_cat.window_rule = 'second_or_third_anniversary' then 3::smallint
      when v_obligation_kind in ('renewal', 'audit_renewal') then 5::smallint
      else null
    end
  );

  v_cycle_id := private.ensure_ship_survey_cycle(
    p_ship_id,
    p_certificate_id,
    p_survey_catalog_id,
    v_cert.expiry_date,
    p_last_held_date
  );

  select w.due_date, w.window_from, w.window_to
    into v_win
    from private.survey_window(
      v_cycle_id,
      v_obligation_kind,
      v_anniv_idx,
      p_last_held_date,
      p_survey_catalog_id
    ) w;

  if v_status is null then
    if coalesce(v_win.window_to, v_win.due_date) is not null
       and current_date > coalesce(v_win.window_to, v_win.due_date) then
      v_status := 'O';
    elsif (v_win.window_from is not null and current_date >= v_win.window_from)
          or (v_win.due_date is not null and current_date >= v_win.due_date) then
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
    survey_cycle_id,
    obligation_kind,
    cycle_anniversary_index,
    description,
    last_held_date,
    place_held,
    due_date,
    schedule_status,
    window_from,
    window_to,
    created_by,
    updated_by
  ) values (
    p_ship_id,
    v_cert_type_code,
    p_certificate_id,
    p_survey_catalog_id,
    v_cycle_id,
    v_obligation_kind,
    v_anniv_idx,
    v_desc,
    p_last_held_date,
    v_place,
    v_win.due_date,
    v_status,
    v_win.window_from,
    v_win.window_to,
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
      'survey_cycle_id', v_cycle_id,
      'schedule_status', v_status,
      'due_date', v_win.due_date,
      'window_from', v_win.window_from,
      'window_to', v_win.window_to
    )
  );

  return v_id;
end;
$$;

revoke all on function api.ship_certificate_create(uuid, text, date, text, text, text, text, text, date, date, text, text) from public;
revoke all on function api.ship_survey_audit_create(uuid, date, text, uuid, integer, text, text, smallint) from public;

grant execute on function api.ship_certificate_create(uuid, text, date, text, text, text, text, text, date, date, text, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager;
grant execute on function api.ship_survey_audit_create(uuid, date, text, uuid, integer, text, text, smallint) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

-- ---------------------------------------------------------------------------
-- Vessel Registration Reference Lookups and Creation
-- ---------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- Governed Survey Extensions (SOLAS I/14(e)/(f), MMS Rules Pt.1 Ch.3, IACS UR Z21, Force Majeure)
-- ---------------------------------------------------------------------------

create function api.survey_extension_grant(
  p_survey_audit_id uuid,
  p_extension_until date,
  p_extension_basis text,
  p_authorisation_document_id uuid default null,
  p_reason text default null,
  p_force_majeure_override boolean default false,
  p_expected_row_version integer default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sa fleet.survey_audit;
  v_ship fleet.ship;
  v_cat core.survey_audit_catalog;
  v_cycle fleet.survey_cycle;
  v_doc core.document;
  v_latest_scan text;
  v_basis text := nullif(btrim(p_extension_basis), '');
  v_reason text := nullif(btrim(p_reason), '');
  v_base_end date;
  v_max_until date;
  v_legal_label text;
  v_before jsonb;
begin
  -- V8: Dedicated extension authority restricted to HO Manager / Compliance (MTS)
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
  perform private.assert_authority('fleet.survey_extension.grant');

  if p_extension_until is null then
    raise exception 'extension_until_required' using errcode = '22023';
  end if;
  if v_basis is null or v_basis not in ('solas_i_14_e', 'solas_i_14_f', 'class_postponement', 'iacs_ur_z21', 'force_majeure_class') then
    raise exception 'invalid_extension_basis' using errcode = '22023';
  end if;

  select * into v_sa from fleet.survey_audit where id = p_survey_audit_id for update;
  if not found then
    raise exception 'survey_audit_not_found' using errcode = 'P0002';
  end if;
  if p_expected_row_version is not null and v_sa.row_version <> p_expected_row_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;
  if v_sa.is_active is not true or v_sa.completed_for_cycle is true then
    raise exception 'survey_obligation_not_open' using errcode = '22023';
  end if;

  if v_sa.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_sa.ship_id;
    if found then
      perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);
    end if;
  end if;

  if v_sa.survey_catalog_id is not null then
    select * into v_cat from core.survey_audit_catalog where id = v_sa.survey_catalog_id;
  end if;
  if v_sa.survey_cycle_id is not null then
    select * into v_cycle from fleet.survey_cycle where id = v_sa.survey_cycle_id;
  end if;

  -- V7: Map extension bases strictly to SOLAS I/14(e)/(f), IACS UR Z21 (tailshaft), and MMS Rules Pt.1 Ch.3
  if v_basis in ('solas_i_14_e', 'solas_i_14_f') then
    if coalesce(v_sa.obligation_kind, '') not in ('renewal', 'audit_renewal') then
      raise exception 'solas_extension_renewal_only: % applies only to renewal/certificate validity', v_basis
        using errcode = '22023';
    end if;
    v_base_end := coalesce(v_cycle.cycle_expiry_date, v_sa.window_to, v_sa.due_date, current_date);
    if v_basis = 'solas_i_14_f' then
      v_max_until := (v_base_end + interval '1 month')::date;
      v_legal_label := 'SOLAS I/14(f)';
    else
      v_max_until := (v_base_end + interval '3 months')::date;
      v_legal_label := 'SOLAS I/14(e)';
    end if;
  elsif v_basis = 'iacs_ur_z21' then
    if coalesce(v_sa.obligation_kind, '') <> 'tailshaft' then
      raise exception 'iacs_ur_z21_tailshaft_only: IACS UR Z21 applies only to tailshaft/screwshaft surveys'
        using errcode = '22023';
    end if;
    v_base_end := coalesce(v_sa.window_to, v_sa.due_date, current_date);
    -- IACS UR Z21: 3 months standard, up to 12 months with documented oil-lubricated / condition monitoring evidence
    v_max_until := case
      when p_authorisation_document_id is not null then (v_base_end + interval '12 months')::date
      else (v_base_end + interval '3 months')::date
    end;
    v_legal_label := 'IACS UR Z21';
  else
    -- Class postponement (MMS Rules Pt.1 Ch.3): 3-month cap, with HO Compliance / MTS force majeure override
    if coalesce(v_cat.is_statutory, false) is true then
      raise exception 'class_postponement_not_allowed_for_statutory' using errcode = '22023';
    end if;
    v_base_end := coalesce(v_sa.window_to, v_sa.due_date, current_date);
    v_max_until := (v_base_end + interval '3 months')::date;
    if p_force_majeure_override is true or v_basis = 'force_majeure_class' then
      v_basis := 'force_majeure_class';
      if p_authorisation_document_id is null then
        raise exception 'force_majeure_evidence_document_required' using errcode = '22023';
      end if;
      if v_reason is null then
        raise exception 'force_majeure_reason_required' using errcode = '22023';
      end if;
      v_max_until := null; -- Case-by-case HO Compliance / MTS bypass with documented force majeure evidence
      v_legal_label := 'MMS Rules Pt.1 Ch.3 (Force Majeure Bypass)';
    else
      v_legal_label := 'MMS Rules Pt.1 Ch.3';
    end if;
  end if;

  if p_extension_until <= v_base_end then
    raise exception 'extension_until_must_exceed_window_end' using errcode = '22023';
  end if;

  if v_max_until is not null and p_extension_until > v_max_until then
    raise exception 'extension_exceeds_regulatory_cap: max allowed for % is %', v_legal_label, v_max_until
      using errcode = '22023';
  end if;

  -- Statutory extensions require an Administration authorisation document
  if (v_basis in ('solas_i_14_e', 'solas_i_14_f') or coalesce(v_cat.is_statutory, false) is true)
     and p_authorisation_document_id is null then
    raise exception 'extension_authorisation_document_required' using errcode = '22023';
  end if;

  -- V8: Verify authorisation/evidence document is active, linked to this ship or survey_audit, and clean-scanned
  if p_authorisation_document_id is not null then
    select * into v_doc from core.document where id = p_authorisation_document_id;
    if not found then
      raise exception 'authorisation_document_not_found' using errcode = 'P0002';
    end if;
    if v_doc.status <> 'active' then
      raise exception 'authorisation_document_not_active' using errcode = '22023';
    end if;
    if not (
      (v_doc.entity_type = 'ship' and v_doc.entity_id = v_sa.ship_id)
      or (v_doc.entity_type = 'survey_audit' and v_doc.entity_id = v_sa.id)
    ) then
      raise exception 'authorisation_document_entity_mismatch' using errcode = '22023';
    end if;
    if not private.document_latest_version_clean(v_doc.id) then
      raise exception 'authorisation_document_not_clean' using errcode = '22023';
    end if;
  end if;

  v_before := jsonb_build_object(
    'extension_until', v_sa.extension_until,
    'extension_basis', v_sa.extension_basis,
    'extension_document_id', v_sa.extension_document_id,
    'postponement_date', v_sa.postponement_date
  );

  perform private.set_change_context(coalesce(v_reason, format('Granted %s extension', v_legal_label)));

  update fleet.survey_audit
     set extension_until = p_extension_until,
         extension_basis = v_basis,
         extension_document_id = p_authorisation_document_id,
         postponement_date = p_extension_until,
         schedule_status = 'PP',
         updated_by = private.uid()
   where id = p_survey_audit_id;

  if v_sa.ship_id is not null then
    perform private.record_survey_schedule_event(
      v_sa.ship_id,
      'extension_granted',
      v_sa.survey_cycle_id,
      v_sa.id,
      v_legal_label,
      v_before,
      jsonb_build_object(
        'extension_until', p_extension_until,
        'extension_basis', v_basis,
        'extension_document_id', p_authorisation_document_id,
        'force_majeure_override', (v_basis = 'force_majeure_class'),
        'reason', v_reason
      ),
      null,
      null,
      p_authorisation_document_id
    );
  end if;

  perform private.emit_event(
    'fleet.survey_audit.extended',
    'success',
    'survey_audit',
    v_sa.id,
    v_ship.responsible_office_unit_id,
    format('Extended to %s under %s', p_extension_until, v_legal_label),
    jsonb_build_object(
      'extension_until', p_extension_until,
      'extension_basis', v_basis,
      'authorisation_document_id', p_authorisation_document_id,
      'force_majeure_override', (v_basis = 'force_majeure_class')
    )
  );

  return jsonb_build_object(
    'surveyAuditId', v_sa.id,
    'extensionUntil', p_extension_until,
    'extensionBasis', v_basis,
    'legalBasis', v_legal_label,
    'maxAllowedUntil', v_max_until,
    'forceMajeureOverride', (v_basis = 'force_majeure_class')
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- HSSC Cycle Harmonisation Preview & Apply (V4: requires aligned certificate expiry)
-- ---------------------------------------------------------------------------

create function api.survey_cycle_harmonise_preview(
  p_ship_id uuid,
  p_target_expiry_date date default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ship fleet.ship;
  v_flag core.flag;
  v_target_expiry date;
  v_target_m smallint;
  v_target_d smallint;
  v_target_y int;
  v_items jsonb;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance']);

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  select * into v_flag from core.flag where code = v_ship.flag_code;
  if coalesce(v_flag.is_hssc, false) is not true then
    return jsonb_build_object(
      'eligible', false,
      'reason', 'flag_not_hssc',
      'shipId', p_ship_id,
      'flagCode', v_ship.flag_code,
      'flagName', v_flag.fullname,
      'items', '[]'::jsonb
    );
  end if;

  select coalesce(
    p_target_expiry_date,
    min(c.expiry_date) filter (where c.is_active is true and c.expiry_date is not null and c.expiry_date >= current_date),
    (current_date + interval '5 years')::date
  )
    into v_target_expiry
    from fleet.certificate c
   where c.ship_id = p_ship_id;

  v_target_m := extract(month from v_target_expiry)::smallint;
  v_target_d := extract(day from v_target_expiry)::smallint;
  v_target_y := extract(year from v_target_expiry)::int;

  -- V4: Compute resulting proposed windows and required certificate action per obligation
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'surveyAuditId', sa.id,
      'certificateId', sa.certificate_id,
      'description', sa.description,
      'certificateTypeCode', sa.certificate_type_code,
      'obligationKind', sa.obligation_kind,
      'certificateExpiryDate', c.expiry_date,
      'currentDueDate', sa.due_date,
      'currentWindowFrom', sa.window_from,
      'currentWindowTo', sa.window_to,
      'proposedAnniversaryMonth', v_target_m,
      'proposedAnniversaryDay', v_target_d,
      'proposedCycleExpiryDate', v_target_expiry,
      'proposedDueDate', case
        when sa.obligation_kind in ('renewal', 'audit_renewal') then v_target_expiry
        when sa.obligation_kind in ('intermediate', 'periodical') and coalesce(sac.window_rule, 'second_or_third_anniversary') = 'second_or_third_anniversary'
          then private.anniversary_in_year(v_target_m, v_target_d, v_target_y - 2)
        else private.anniversary_in_year(v_target_m, v_target_d, v_target_y - (5 - least(greatest(coalesce(sa.cycle_anniversary_index, 1), 1), 4)))
      end,
      'requiredCertificateAction', case
        when c.id is null then 'link_certificate'
        when c.expiry_date = v_target_expiry then 'already_aligned'
        when c.expiry_date > v_target_expiry then 'shorten_reissue'
        else 'early_renewal_i_14_b_iii'
      end
    ) order by sa.due_date nulls last, sa.description
  ), '[]'::jsonb)
    into v_items
    from fleet.survey_audit sa
    left join fleet.certificate c on c.id = sa.certificate_id
    left join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
   where sa.ship_id = p_ship_id
     and sa.is_active is true
     and private.is_cert_hssc_eligible(
       v_ship.flag_code,
       coalesce(c.cert_code, sa.certificate_type_code, sac.certificate_type_code),
       sac.code
     ) is true;

  return jsonb_build_object(
    'eligible', true,
    'shipId', p_ship_id,
    'flagCode', v_ship.flag_code,
    'flagIsHssc', true,
    'targetExpiryDate', v_target_expiry,
    'targetAnniversaryMonth', v_target_m,
    'targetAnniversaryDay', v_target_d,
    'items', v_items
  );
end;
$$;

create function api.survey_cycle_harmonise_apply(
  p_ship_id uuid,
  p_target_expiry_date date,
  p_include_class boolean default true,
  p_basis_note text default null,
  p_expected_row_version integer default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ship fleet.ship;
  v_flag core.flag;
  v_unaligned_cnt int := 0;
  v_start date;
  v_anniv_m smallint;
  v_anniv_d smallint;
  v_hssc_cycle_id uuid;
  v_class_cycle_id uuid;
  v_recomputed int := 0;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager', 'int_compliance']);
  perform private.assert_authority('fleet.survey_audit.create');

  if p_target_expiry_date is null then
    raise exception 'target_expiry_date_required' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  if p_expected_row_version is not null and v_ship.row_version <> p_expected_row_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  select * into v_flag from core.flag where code = v_ship.flag_code;
  if coalesce(v_flag.is_hssc, false) is not true then
    raise exception 'flag_not_hssc: flag % has not implemented the HSSC scheme', v_ship.flag_code
      using errcode = '22023';
  end if;

  -- V4 / E-04: Refuse to silently move windows for certificates whose actual expiry_date is not yet aligned
  select count(distinct c.id)::int into v_unaligned_cnt
    from fleet.certificate c
   where c.ship_id = p_ship_id
     and c.is_active is true
     and c.status = 'V'
     and (
       c.internal_category = 'ST'
       or (p_include_class is true and c.internal_category = 'CL')
     )
     and coalesce(c.cert_code, '') not in ('DOC', 'SMC', 'ISSC', 'MLC', 'ISMC', 'ISPSC', 'MLCC')
     and private.is_cert_hssc_eligible(v_ship.flag_code, c.cert_code, null) is true
     and c.expiry_date is distinct from p_target_expiry_date;

  if v_unaligned_cnt > 0 then
    raise exception 'certificate_not_harmonised: % statutory survey(s) belong to certificates whose expiry_date does not match %; issue/shorten certificates first',
      v_unaligned_cnt, p_target_expiry_date
      using errcode = '22023';
  end if;

  v_start := (p_target_expiry_date - interval '5 years')::date;
  v_anniv_m := extract(month from p_target_expiry_date)::smallint;
  v_anniv_d := extract(day from p_target_expiry_date)::smallint;

  perform private.set_change_context(coalesce(nullif(btrim(p_basis_note), ''), 'HSSC survey cycle harmonisation'));

  update fleet.survey_cycle
     set status = 'superseded',
         updated_by = private.uid()
   where ship_id = p_ship_id
     and status = 'active'
     and cycle_kind in ('hssc', 'certificate')
     and (certificate_id is null or certificate_id in (
       select c.id from fleet.certificate c
        where c.ship_id = p_ship_id
          and c.is_active is true
          and c.expiry_date = p_target_expiry_date
          and private.is_cert_hssc_eligible(v_ship.flag_code, c.cert_code, null) is true
     ));

  insert into fleet.survey_cycle (
    ship_id, cycle_kind, anniversary_month, anniversary_day,
    cycle_start_date, cycle_expiry_date, status, is_provisional, basis_note,
    created_by, updated_by
  ) values (
    p_ship_id, 'hssc', v_anniv_m, v_anniv_d,
    v_start, p_target_expiry_date, 'active', false,
    coalesce(nullif(btrim(p_basis_note), ''), 'Harmonised under IMO Res. A.1207(34)'),
    private.uid(), private.uid()
  ) returning id into v_hssc_cycle_id;

  update fleet.survey_audit sa
     set survey_cycle_id = v_hssc_cycle_id,
         updated_by = private.uid()
    from core.survey_audit_catalog sac
   where sa.ship_id = p_ship_id
     and sa.is_active is true
     and sa.survey_catalog_id = sac.id
     and sac.is_statutory is true
     and sac.item_kind = 'survey'
     and private.is_cert_hssc_eligible(
       v_ship.flag_code,
       coalesce(sa.certificate_type_code, sac.certificate_type_code),
       sac.code
     ) is true;

  if p_include_class is true then
    select id into v_class_cycle_id
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = 'class'
       and status = 'active'
     limit 1;

    if v_class_cycle_id is not null then
      update fleet.survey_cycle
         set anniversary_month = v_anniv_m,
             anniversary_day = v_anniv_d,
             cycle_start_date = v_start,
             cycle_expiry_date = p_target_expiry_date,
             harmonised_with_id = v_hssc_cycle_id,
             is_provisional = false,
             basis_note = 'Harmonised with HSSC cycle',
             updated_by = private.uid()
       where id = v_class_cycle_id;
    else
      insert into fleet.survey_cycle (
        ship_id, cycle_kind, anniversary_month, anniversary_day,
        cycle_start_date, cycle_expiry_date, harmonised_with_id, status, is_provisional, basis_note,
        created_by, updated_by
      ) values (
        p_ship_id, 'class', v_anniv_m, v_anniv_d,
        v_start, p_target_expiry_date, v_hssc_cycle_id, 'active', false, 'Harmonised with HSSC cycle',
        private.uid(), private.uid()
      ) returning id into v_class_cycle_id;
    end if;
  end if;

  v_recomputed := private.recompute_cycle_survey_windows(v_hssc_cycle_id, p_include_class);

  perform private.record_survey_schedule_event(
    p_ship_id,
    'cycle_rebased',
    v_hssc_cycle_id,
    null,
    'HSSC Res. A.1207(34) Harmonisation',
    null,
    jsonb_build_object(
      'hssc_cycle_id', v_hssc_cycle_id,
      'class_cycle_id', v_class_cycle_id,
      'target_expiry_date', p_target_expiry_date,
      'recomputed_surveys', v_recomputed
    )
  );

  return jsonb_build_object(
    'shipId', p_ship_id,
    'hsscCycleId', v_hssc_cycle_id,
    'classCycleId', v_class_cycle_id,
    'targetExpiryDate', p_target_expiry_date,
    'recomputedCount', v_recomputed
  );
end;
$$;

revoke all on function api.survey_extension_grant(uuid, date, text, uuid, text, boolean, integer) from public;
grant execute on function api.survey_extension_grant(uuid, date, text, uuid, text, boolean, integer) to
  int_manager, int_compliance;

revoke all on function api.survey_cycle_harmonise_preview(uuid, date) from public;
grant execute on function api.survey_cycle_harmonise_preview(uuid, date) to
  int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance;

revoke all on function api.survey_cycle_harmonise_apply(uuid, date, boolean, text, integer) from public;
grant execute on function api.survey_cycle_harmonise_apply(uuid, date, boolean, text, integer) to
  int_coordinator, int_manager, int_compliance;
