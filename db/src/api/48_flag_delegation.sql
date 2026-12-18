-- =============================================================================
-- ADR-0041: Flag Delegation 3-Grid Authorization Matrix
-- API views (security_invoker) and four-eyes governed write/preview RPCs.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1. Reference Catalog & Matrix Read Views
-- ---------------------------------------------------------------------------

create view api.certificate_document_outcomes
  with (security_invoker = true) as
select code, name, description, is_statutory_certificate, creates_vessel_certificate, is_active
  from core.certificate_document_outcome
 where is_active is true
 order by code;

create view api.maritime_conventions
  with (security_invoker = true) as
select code, name, short_name, imo_instrument, is_active
  from core.maritime_convention
 where is_active is true
 order by code;

create view api.plan_approval_types
  with (security_invoker = true) as
select
  p.code,
  p.name,
  p.category,
  p.certificate_type_code,
  ct.description as certificate_type_name,
  p.convention_code,
  p.flag_code,
  p.description,
  p.is_active
from core.plan_approval_type p
left join core.certificate_type ct on ct.code = p.certificate_type_code
where p.is_active is true
order by p.flag_code nulls first, p.category, p.certificate_type_code nulls last, p.code;

create view api.flag_convention_applicabilities
  with (security_invoker = true) as
select
  fca.id,
  fca.flag_code,
  f.name as flag_name,
  fca.convention_code,
  mc.short_name as convention_short_name,
  mc.name as convention_name,
  fca.party_status,
  fca.entry_into_force_date,
  lower(fca.effective_period) as effective_from,
  upper(fca.effective_period) as effective_to,
  fca.domestic_legislation_ref,
  fca.notes,
  fca.source_document_id,
  fca.status,
  fca.version_no,
  fca.supersedes_id,
  fca.created_by,
  fca.created_at,
  fca.submitted_by,
  fca.submitted_at,
  fca.approved_by,
  fca.approved_at,
  fca.updated_at
from core.flag_convention_applicability fca
join core.flag f on f.code = fca.flag_code
join core.maritime_convention mc on mc.code = fca.convention_code;

create view api.ro_delegation_instruments
  with (security_invoker = true) as
select
  i.id,
  i.flag_code,
  f.name as flag_name,
  i.instrument_type,
  i.reference_no,
  i.title,
  i.signed_date,
  lower(i.effective_period) as effective_from,
  upper(i.effective_period) as effective_to,
  i.contact_name,
  i.contact_email,
  i.contact_phone,
  i.source_document_id,
  i.status,
  i.suspension_reason,
  i.suspended_at,
  i.suspended_by,
  i.version_no,
  i.supersedes_id,
  i.created_by,
  i.created_at,
  i.submitted_by,
  i.submitted_at,
  i.approved_by,
  i.approved_at,
  i.updated_at,
  (select count(*)::integer from core.flag_cert_matrix cm where cm.instrument_id = i.id) as cert_matrix_count,
  (select count(*)::integer from core.flag_survey_matrix sm where sm.instrument_id = i.id) as survey_matrix_count,
  (select count(*)::integer from core.flag_plan_matrix pm where pm.instrument_id = i.id) as plan_matrix_count
from core.ro_delegation_instrument i
join core.flag f on f.code = i.flag_code;

create view api.flag_cert_matrices
  with (security_invoker = true) as
select
  m.id,
  m.instrument_id,
  i.reference_no as instrument_reference_no,
  i.status as instrument_status,
  m.flag_code,
  m.cert_code,
  ct.description as cert_description,
  coalesce(m.convention_code, ct.convention_code) as convention_code,
  m.document_outcome_code,
  o.name as document_outcome_name,
  m.full_term_auth,
  m.short_term_auth,
  m.conditional_auth,
  m.endorse_auth,
  m.extend_auth,
  m.exemption_auth,
  m.template_code,
  m.max_validity_months,
  m.ship_type_iacs,
  m.min_gt,
  m.max_gt,
  m.notes,
  m.updated_at
from core.flag_cert_matrix m
join core.ro_delegation_instrument i on i.id = m.instrument_id
join core.certificate_type ct on ct.code = m.cert_code
join core.certificate_document_outcome o on o.code = m.document_outcome_code;

create view api.flag_survey_matrices
  with (security_invoker = true) as
select
  m.id,
  m.instrument_id,
  i.reference_no as instrument_reference_no,
  i.status as instrument_status,
  m.flag_code,
  m.survey_catalog_id,
  sc.code as survey_catalog_code,
  sc.name as survey_catalog_name,
  sc.certificate_type_code,
  sc.survey_audit_type_code,
  sc.item_kind,
  m.auth_level,
  m.notes,
  m.updated_at
from core.flag_survey_matrix m
join core.ro_delegation_instrument i on i.id = m.instrument_id
join core.survey_audit_catalog sc on sc.id = m.survey_catalog_id;

create view api.flag_plan_matrices
  with (security_invoker = true) as
select
  m.id,
  m.instrument_id,
  i.reference_no as instrument_reference_no,
  i.status as instrument_status,
  m.flag_code,
  m.plan_type_code,
  pt.name as plan_type_name,
  pt.category as plan_category,
  pt.certificate_type_code,
  pt.convention_code,
  m.auth_level,
  m.notes,
  m.updated_at
from core.flag_plan_matrix m
join core.ro_delegation_instrument i on i.id = m.instrument_id
join core.plan_approval_type pt on pt.code = m.plan_type_code;

create view api.flag_case_authorizations
  with (security_invoker = true) as
select
  a.id,
  a.flag_code,
  f.name as flag_name,
  a.ship_id,
  s.name as ship_name,
  s.imo_number,
  a.auth_scope,
  a.cert_code,
  a.survey_catalog_id,
  sc.code as survey_catalog_code,
  sc.name as survey_catalog_name,
  a.plan_type_code,
  pt.name as plan_type_name,
  a.operation_code,
  a.reference_no,
  lower(a.effective_period) as effective_from,
  upper(a.effective_period) as effective_to,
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
from fleet.flag_case_authorization a
join core.flag f on f.code = a.flag_code
join fleet.ship s on s.id = a.ship_id
left join core.survey_audit_catalog sc on sc.id = a.survey_catalog_id
left join core.plan_approval_type pt on pt.code = a.plan_type_code;

create view api.external_admin_certificates
  with (security_invoker = true) as
select
  e.id,
  e.ship_id,
  s.name as ship_name,
  s.imo_number,
  e.flag_code,
  f.name as flag_name,
  e.cert_code,
  e.job_id,
  e.certificate_line_id,
  e.evaluation_id,
  e.status,
  e.submitted_at,
  e.submitted_by,
  e.submission_reference,
  e.admin_response_at,
  e.admin_certificate_no,
  e.admin_issue_date,
  e.admin_expiry_date,
  e.admin_document_id,
  e.linked_certificate_id,
  e.notes,
  e.created_at,
  e.updated_at
from fleet.external_admin_certificate e
join fleet.ship s on s.id = e.ship_id
join core.flag f on f.code = e.flag_code;

create view api.flag_authorization_evaluations
  with (security_invoker = true) as
select
  ev.id,
  ev.ship_id,
  s.name as ship_name,
  s.imo_number,
  ev.flag_code,
  ev.eval_scope,
  ev.cert_code,
  ev.survey_catalog_id,
  ev.plan_type_code,
  ev.convention_code,
  ev.operation_code,
  ev.decision,
  ev.auth_level,
  ev.document_outcome_code,
  ev.template_code,
  ev.max_validity_months,
  ev.instrument_id,
  ev.instrument_version,
  ev.case_authorization_id,
  ev.convention_applicability_id,
  ev.personnel_user_id,
  ev.personnel_authorized,
  ev.reason_code,
  ev.reason_detail,
  ev.evaluated_at,
  ev.evaluated_by,
  ev.job_id,
  ev.certificate_line_id
from fleet.flag_authorization_evaluation ev
join fleet.ship s on s.id = ev.ship_id;

grant select on
  api.certificate_document_outcomes,
  api.maritime_conventions,
  api.plan_approval_types
to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on
  api.flag_convention_applicabilities,
  api.ro_delegation_instruments,
  api.flag_cert_matrices,
  api.flag_survey_matrices,
  api.flag_plan_matrices,
  api.flag_case_authorizations,
  api.external_admin_certificates,
  api.flag_authorization_evaluations
to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- ---------------------------------------------------------------------------
-- 2. Convention Applicability Governance RPCs (Background IMO Guardrail)
-- ---------------------------------------------------------------------------

create function api.flag_convention_applicability_create(
  p_flag_code text,
  p_convention_code text,
  p_party_status text,
  p_effective_from timestamptz default now(),
  p_effective_to timestamptz default null,
  p_entry_into_force_date date default null,
  p_domestic_legislation_ref text default null,
  p_notes text default null,
  p_source_document_id uuid default null,
  p_supersedes_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_id uuid;
  v_version integer := 1;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden: only compliance, manager, or sysadmin may manage convention applicability' using errcode = '42501';
  end if;

  if p_source_document_id is not null then
    perform private.assert_clean_source_document(p_source_document_id);
  end if;

  if p_supersedes_id is not null then
    select version_no + 1 into v_version from core.flag_convention_applicability where id = p_supersedes_id;
    v_version := coalesce(v_version, 1);
  end if;

  insert into core.flag_convention_applicability (
    flag_code, convention_code, party_status, entry_into_force_date,
    effective_period, domestic_legislation_ref, notes, source_document_id,
    status, version_no, supersedes_id, created_by, updated_by
  ) values (
    p_flag_code, p_convention_code, p_party_status, p_entry_into_force_date,
    tstzrange(coalesce(p_effective_from, now()), p_effective_to, '[)'),
    p_domestic_legislation_ref, p_notes, p_source_document_id,
    'draft', v_version, p_supersedes_id, v_uid, v_uid
  ) returning id into v_id;

  perform private.emit_event(
    'flag.convention_applicability.created', 'success', 'flag_convention_applicability', v_id, null,
    format('Created convention applicability draft for %s / %s (%s)', p_flag_code, p_convention_code, p_party_status),
    jsonb_build_object('flag_code', p_flag_code, 'convention_code', p_convention_code, 'party_status', p_party_status)
  );

  return v_id;
end;
$$;
revoke all on function api.flag_convention_applicability_create(text, text, text, timestamptz, timestamptz, date, text, text, uuid, uuid) from public;
grant execute on function api.flag_convention_applicability_create(text, text, text, timestamptz, timestamptz, date, text, text, uuid, uuid) to int_compliance, int_manager, int_sysadmin;

create function api.flag_convention_applicability_submit(p_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.flag_convention_applicability;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from core.flag_convention_applicability where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'draft' then
    raise exception 'invalid_state: only draft convention applicability can be submitted' using errcode = '22023';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  update core.flag_convention_applicability
     set status = 'pending_review',
         submitted_by = v_uid,
         submitted_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.convention_applicability.submitted', 'success', 'flag_convention_applicability', p_id, null,
    format('Submitted convention applicability for %s / %s', v_row.flag_code, v_row.convention_code),
    jsonb_build_object('flag_code', v_row.flag_code, 'convention_code', v_row.convention_code)
  );

  return p_id;
end;
$$;
revoke all on function api.flag_convention_applicability_submit(uuid) from public;
grant execute on function api.flag_convention_applicability_submit(uuid) to int_compliance, int_manager, int_sysadmin;

create function api.flag_convention_applicability_approve(p_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.flag_convention_applicability;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from core.flag_convention_applicability where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'pending_review' then
    raise exception 'invalid_state: only pending_review convention applicability can be approved' using errcode = '22023';
  end if;
  if v_uid is null or v_uid = v_row.created_by or v_uid = v_row.submitted_by then
    raise exception 'four_eyes_violation: approver must differ from creator and submitter' using errcode = '42501';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  if v_row.supersedes_id is not null then
    update core.flag_convention_applicability
       set status = 'superseded',
           updated_by = v_uid,
           updated_at = now()
     where id = v_row.supersedes_id
       and status = 'active';
  end if;

  update core.flag_convention_applicability
     set status = 'active',
         approved_by = v_uid,
         approved_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.convention_applicability.approved', 'success', 'flag_convention_applicability', p_id, null,
    format('Approved convention applicability for %s / %s (%s)', v_row.flag_code, v_row.convention_code, v_row.party_status),
    jsonb_build_object('flag_code', v_row.flag_code, 'convention_code', v_row.convention_code, 'party_status', v_row.party_status)
  );

  return p_id;
end;
$$;
revoke all on function api.flag_convention_applicability_approve(uuid) from public;
grant execute on function api.flag_convention_applicability_approve(uuid) to int_compliance, int_manager, int_sysadmin;

-- ---------------------------------------------------------------------------
-- 3. RO Delegation Agreement Header RPCs (Single Four-Eyes Lifecycle)
-- ---------------------------------------------------------------------------

create function api.ro_delegation_instrument_create(
  p_flag_code text,
  p_instrument_type text,
  p_reference_no text,
  p_title text,
  p_effective_from timestamptz default now(),
  p_effective_to timestamptz default null,
  p_signed_date date default null,
  p_contact_name text default null,
  p_contact_email text default null,
  p_contact_phone text default null,
  p_source_document_id uuid default null,
  p_supersedes_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_id uuid;
  v_version integer := 1;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  if p_source_document_id is not null then
    perform private.assert_clean_source_document(p_source_document_id);
  end if;

  if p_supersedes_id is not null then
    select version_no + 1 into v_version from core.ro_delegation_instrument where id = p_supersedes_id;
    v_version := coalesce(v_version, 1);
  end if;

  insert into core.ro_delegation_instrument (
    flag_code, instrument_type, reference_no, title, signed_date,
    effective_period, contact_name, contact_email, contact_phone,
    source_document_id, status, version_no, supersedes_id, created_by, updated_by
  ) values (
    p_flag_code, p_instrument_type, p_reference_no, p_title, p_signed_date,
    tstzrange(coalesce(p_effective_from, now()), p_effective_to, '[)'),
    p_contact_name, p_contact_email, p_contact_phone,
    p_source_document_id, 'draft', v_version, p_supersedes_id, v_uid, v_uid
  ) returning id into v_id;

  -- If superseding an existing instrument, clone its 3 matrices into the new draft
  if p_supersedes_id is not null then
    insert into core.flag_cert_matrix (
      instrument_id, flag_code, cert_code, convention_code, document_outcome_code,
      full_term_auth, short_term_auth, conditional_auth, endorse_auth, extend_auth, exemption_auth,
      template_code, max_validity_months, ship_type_iacs, min_gt, max_gt, notes,
      created_by, updated_by
    )
    select
      v_id, p_flag_code, cert_code, convention_code, document_outcome_code,
      full_term_auth, short_term_auth, conditional_auth, endorse_auth, extend_auth, exemption_auth,
      template_code, max_validity_months, ship_type_iacs, min_gt, max_gt, notes,
      v_uid, v_uid
    from core.flag_cert_matrix
    where instrument_id = p_supersedes_id;

    insert into core.flag_survey_matrix (
      instrument_id, flag_code, survey_catalog_id, auth_level, notes, created_by, updated_by
    )
    select
      v_id, p_flag_code, survey_catalog_id, auth_level, notes, v_uid, v_uid
    from core.flag_survey_matrix
    where instrument_id = p_supersedes_id;

    insert into core.flag_plan_matrix (
      instrument_id, flag_code, plan_type_code, auth_level, notes, created_by, updated_by
    )
    select
      v_id, p_flag_code, plan_type_code, auth_level, notes, v_uid, v_uid
    from core.flag_plan_matrix
    where instrument_id = p_supersedes_id;
  end if;

  perform private.emit_event(
    'flag.ro_instrument.created', 'success', 'ro_delegation_instrument', v_id, null,
    format('Created RO delegation instrument %s for flag %s', p_reference_no, p_flag_code),
    jsonb_build_object('flag_code', p_flag_code, 'reference_no', p_reference_no, 'instrument_type', p_instrument_type)
  );

  return v_id;
end;
$$;
revoke all on function api.ro_delegation_instrument_create(text, text, text, text, timestamptz, timestamptz, date, text, text, text, uuid, uuid) from public;
grant execute on function api.ro_delegation_instrument_create(text, text, text, text, timestamptz, timestamptz, date, text, text, text, uuid, uuid) to int_compliance, int_manager, int_sysadmin;

create function api.ro_delegation_instrument_submit(p_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.ro_delegation_instrument;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from core.ro_delegation_instrument where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'draft' then
    raise exception 'invalid_state: only draft instruments can be submitted' using errcode = '22023';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  update core.ro_delegation_instrument
     set status = 'pending_review',
         submitted_by = v_uid,
         submitted_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.ro_instrument.submitted', 'success', 'ro_delegation_instrument', p_id, null,
    format('Submitted RO delegation instrument %s for flag %s', v_row.reference_no, v_row.flag_code),
    jsonb_build_object('flag_code', v_row.flag_code, 'reference_no', v_row.reference_no)
  );

  return p_id;
end;
$$;
revoke all on function api.ro_delegation_instrument_submit(uuid) from public;
grant execute on function api.ro_delegation_instrument_submit(uuid) to int_compliance, int_manager, int_sysadmin;

create function api.ro_delegation_instrument_approve(p_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.ro_delegation_instrument;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from core.ro_delegation_instrument where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'pending_review' then
    raise exception 'invalid_state: only pending_review instruments can be approved' using errcode = '22023';
  end if;
  if v_uid is null or v_uid = v_row.created_by or v_uid = v_row.submitted_by then
    raise exception 'four_eyes_violation: approver must differ from creator and submitter' using errcode = '42501';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  if v_row.supersedes_id is not null then
    update core.ro_delegation_instrument
       set status = 'superseded',
           updated_by = v_uid,
           updated_at = now()
     where id = v_row.supersedes_id
       and status = 'active';
  end if;

  update core.ro_delegation_instrument
     set status = 'active',
         approved_by = v_uid,
         approved_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.ro_instrument.approved', 'success', 'ro_delegation_instrument', p_id, null,
    format('Approved RO delegation instrument %s for flag %s', v_row.reference_no, v_row.flag_code),
    jsonb_build_object('flag_code', v_row.flag_code, 'reference_no', v_row.reference_no)
  );

  return p_id;
end;
$$;
revoke all on function api.ro_delegation_instrument_approve(uuid) from public;
grant execute on function api.ro_delegation_instrument_approve(uuid) to int_compliance, int_manager, int_sysadmin;

create function api.ro_delegation_instrument_suspend(p_id uuid, p_reason text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.ro_delegation_instrument;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_reason is null or length(trim(p_reason)) = 0 then
    raise exception 'suspension_reason_required' using errcode = '22023';
  end if;

  select * into v_row from core.ro_delegation_instrument where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'active' then
    raise exception 'invalid_state: only active instruments can be suspended' using errcode = '22023';
  end if;

  update core.ro_delegation_instrument
     set status = 'suspended',
         suspension_reason = trim(p_reason),
         suspended_at = now(),
         suspended_by = v_uid,
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.ro_instrument.suspended', 'success', 'ro_delegation_instrument', p_id, null,
    format('Suspended RO delegation instrument %s for flag %s: %s', v_row.reference_no, v_row.flag_code, trim(p_reason)),
    jsonb_build_object('flag_code', v_row.flag_code, 'reference_no', v_row.reference_no, 'reason', trim(p_reason))
  );

  return p_id;
end;
$$;
revoke all on function api.ro_delegation_instrument_suspend(uuid, text) from public;
grant execute on function api.ro_delegation_instrument_suspend(uuid, text) to int_compliance, int_manager, int_sysadmin;

-- ---------------------------------------------------------------------------
-- 4. Grid 1 (Certificates), Grid 2 (Surveys), Grid 3 (Plans) Matrix RPCs
-- ---------------------------------------------------------------------------

create function api.flag_cert_matrix_upsert(
  p_instrument_id uuid,
  p_cert_code text,
  p_document_outcome_code text default 'CONVENTION_CERT',
  p_full_term_auth text default 'none',
  p_short_term_auth text default 'none',
  p_conditional_auth text default 'none',
  p_endorse_auth text default 'none',
  p_extend_auth text default 'none',
  p_exemption_auth text default 'none',
  p_convention_code text default null,
  p_template_code text default null,
  p_max_validity_months integer default null,
  p_ship_type_iacs text default null,
  p_min_gt numeric default null,
  p_max_gt numeric default null,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
revoke all on function api.flag_cert_matrix_upsert(uuid, text, text, text, text, text, text, text, text, text, text, integer, text, numeric, numeric, text) from public;
grant execute on function api.flag_cert_matrix_upsert(uuid, text, text, text, text, text, text, text, text, text, text, integer, text, numeric, numeric, text) to int_compliance, int_manager, int_sysadmin;

create function api.flag_cert_matrix_save_batch(
  p_instrument_id uuid,
  p_rows jsonb
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_inst core.ro_delegation_instrument;
  v_item jsonb;
  v_count integer := 0;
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

  for v_item in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb))
  loop
    perform api.flag_cert_matrix_upsert(
      p_instrument_id,
      v_item->>'cert_code',
      coalesce(nullif(v_item->>'document_outcome_code', ''), 'CONVENTION_CERT'),
      coalesce(nullif(v_item->>'full_term_auth', ''), 'none'),
      coalesce(nullif(v_item->>'short_term_auth', ''), 'none'),
      coalesce(nullif(v_item->>'conditional_auth', ''), 'none'),
      coalesce(nullif(v_item->>'endorse_auth', ''), 'none'),
      coalesce(nullif(v_item->>'extend_auth', ''), 'none'),
      coalesce(nullif(v_item->>'exemption_auth', ''), 'none'),
      nullif(v_item->>'convention_code', ''),
      nullif(v_item->>'template_code', ''),
      nullif(v_item->>'max_validity_months', '')::integer,
      nullif(v_item->>'ship_type_iacs', ''),
      nullif(v_item->>'min_gt', '')::numeric,
      nullif(v_item->>'max_gt', '')::numeric,
      nullif(v_item->>'notes', '')
    );
    v_count := v_count + 1;
  end loop;

  perform private.emit_event(
    'flag.matrix.updated', 'success', 'ro_delegation_instrument', p_instrument_id, null,
    format('Saved %s certificate matrix rows for flag %s (%s)', v_count, v_inst.flag_code, v_inst.reference_no),
    jsonb_build_object('flag_code', v_inst.flag_code, 'grid', 'certificates', 'row_count', v_count)
  );

  return v_count;
end;
$$;
revoke all on function api.flag_cert_matrix_save_batch(uuid, jsonb) from public;
grant execute on function api.flag_cert_matrix_save_batch(uuid, jsonb) to int_compliance, int_manager, int_sysadmin;

create function api.flag_survey_matrix_upsert(
  p_instrument_id uuid,
  p_survey_catalog_id integer,
  p_auth_level text default 'none',
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
revoke all on function api.flag_survey_matrix_upsert(uuid, integer, text, text) from public;
grant execute on function api.flag_survey_matrix_upsert(uuid, integer, text, text) to int_compliance, int_manager, int_sysadmin;

create function api.flag_survey_matrix_save_batch(
  p_instrument_id uuid,
  p_rows jsonb
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_inst core.ro_delegation_instrument;
  v_item jsonb;
  v_count integer := 0;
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

  for v_item in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb))
  loop
    perform api.flag_survey_matrix_upsert(
      p_instrument_id,
      (v_item->>'survey_catalog_id')::integer,
      coalesce(nullif(v_item->>'auth_level', ''), 'none'),
      nullif(v_item->>'notes', '')
    );
    v_count := v_count + 1;
  end loop;

  perform private.emit_event(
    'flag.matrix.updated', 'success', 'ro_delegation_instrument', p_instrument_id, null,
    format('Saved %s survey matrix cells for flag %s (%s)', v_count, v_inst.flag_code, v_inst.reference_no),
    jsonb_build_object('flag_code', v_inst.flag_code, 'grid', 'surveys', 'row_count', v_count)
  );

  return v_count;
end;
$$;
revoke all on function api.flag_survey_matrix_save_batch(uuid, jsonb) from public;
grant execute on function api.flag_survey_matrix_save_batch(uuid, jsonb) to int_compliance, int_manager, int_sysadmin;

create function api.flag_plan_matrix_upsert(
  p_instrument_id uuid,
  p_plan_type_code text,
  p_auth_level text default 'none',
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
revoke all on function api.flag_plan_matrix_upsert(uuid, text, text, text) from public;
grant execute on function api.flag_plan_matrix_upsert(uuid, text, text, text) to int_compliance, int_manager, int_sysadmin;

create function api.flag_plan_matrix_save_batch(
  p_instrument_id uuid,
  p_rows jsonb
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_inst core.ro_delegation_instrument;
  v_item jsonb;
  v_count integer := 0;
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

  for v_item in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb))
  loop
    perform api.flag_plan_matrix_upsert(
      p_instrument_id,
      v_item->>'plan_type_code',
      coalesce(nullif(v_item->>'auth_level', ''), 'none'),
      nullif(v_item->>'notes', '')
    );
    v_count := v_count + 1;
  end loop;

  perform private.emit_event(
    'flag.matrix.updated', 'success', 'ro_delegation_instrument', p_instrument_id, null,
    format('Saved %s plan approval matrix rows for flag %s (%s)', v_count, v_inst.flag_code, v_inst.reference_no),
    jsonb_build_object('flag_code', v_inst.flag_code, 'grid', 'plans', 'row_count', v_count)
  );

  return v_count;
end;
$$;
revoke all on function api.flag_plan_matrix_save_batch(uuid, jsonb) from public;
grant execute on function api.flag_plan_matrix_save_batch(uuid, jsonb) to int_compliance, int_manager, int_sysadmin;

-- ---------------------------------------------------------------------------
-- 4b. Flag-Specific National Matrix Item Creation RPCs
-- ---------------------------------------------------------------------------

create function api.flag_national_cert_add(
  p_instrument_id uuid,
  p_cert_code text,
  p_description text,
  p_endorsement_profile text default 'none',
  p_document_outcome_code text default 'NATIONAL_CERT',
  p_full_term_auth text default 'none',
  p_short_term_auth text default 'none',
  p_conditional_auth text default 'none',
  p_endorse_auth text default 'none',
  p_extend_auth text default 'none',
  p_exemption_auth text default 'none',
  p_max_validity_months integer default null,
  p_notes text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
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
revoke all on function api.flag_national_cert_add(uuid, text, text, text, text, text, text, text, text, text, text, integer, text) from public;
grant execute on function api.flag_national_cert_add(uuid, text, text, text, text, text, text, text, text, text, text, integer, text) to int_compliance, int_manager, int_sysadmin;

create function api.flag_national_survey_add(
  p_instrument_id uuid,
  p_code text,
  p_name text,
  p_item_kind text default 'survey',
  p_certificate_type_code text default null,
  p_survey_audit_type_code text default 'I',
  p_auth_level text default 'full',
  p_description text default null,
  p_notes text default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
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
revoke all on function api.flag_national_survey_add(uuid, text, text, text, text, text, text, text, text) from public;
grant execute on function api.flag_national_survey_add(uuid, text, text, text, text, text, text, text, text) to int_compliance, int_manager, int_sysadmin;

create function api.flag_national_plan_add(
  p_instrument_id uuid,
  p_code text,
  p_name text,
  p_category text default 'other',
  p_certificate_type_code text default null,
  p_auth_level text default 'full_approval',
  p_description text default null,
  p_notes text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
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
revoke all on function api.flag_national_plan_add(uuid, text, text, text, text, text, text, text) from public;
grant execute on function api.flag_national_plan_add(uuid, text, text, text, text, text, text, text) to int_compliance, int_manager, int_sysadmin;

-- ---------------------------------------------------------------------------
-- 5. Vessel Case-by-Case Flag Authorization RPCs
-- ---------------------------------------------------------------------------

create function api.flag_case_authorization_create(
  p_ship_id uuid,
  p_auth_scope text,
  p_reference_no text,
  p_cert_code text default null,
  p_survey_catalog_id integer default null,
  p_plan_type_code text default null,
  p_operation_code text default null,
  p_effective_from timestamptz default now(),
  p_effective_to timestamptz default null,
  p_max_validity_months integer default null,
  p_conditions_text text default null,
  p_source_document_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_flag_code varchar(3);
  v_id uuid;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select flag_code into v_flag_code from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if p_source_document_id is not null then
    perform private.assert_clean_source_document(p_source_document_id);
  end if;

  insert into fleet.flag_case_authorization (
    flag_code, ship_id, auth_scope, cert_code, survey_catalog_id, plan_type_code,
    operation_code, reference_no, effective_period, max_validity_months,
    conditions_text, source_document_id, status, created_by, updated_by
  ) values (
    v_flag_code, p_ship_id, p_auth_scope, p_cert_code, p_survey_catalog_id, p_plan_type_code,
    p_operation_code, p_reference_no,
    tstzrange(coalesce(p_effective_from, now()), p_effective_to, '[)'),
    p_max_validity_months, p_conditions_text, p_source_document_id, 'draft', v_uid, v_uid
  ) returning id into v_id;

  perform private.emit_event(
    'flag.case_authorization.created', 'success', 'flag_case_authorization', v_id, null,
    format('Created case-by-case %s flag authorization %s for ship %s', p_auth_scope, p_reference_no, p_ship_id),
    jsonb_build_object('ship_id', p_ship_id, 'flag_code', v_flag_code, 'auth_scope', p_auth_scope, 'reference_no', p_reference_no)
  );

  return v_id;
end;
$$;
revoke all on function api.flag_case_authorization_create(uuid, text, text, text, integer, text, text, timestamptz, timestamptz, integer, text, uuid) from public;
grant execute on function api.flag_case_authorization_create(uuid, text, text, text, integer, text, text, timestamptz, timestamptz, integer, text, uuid) to int_compliance, int_manager, int_sysadmin;

create function api.flag_case_authorization_submit(p_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row fleet.flag_case_authorization;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from fleet.flag_case_authorization where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'draft' then
    raise exception 'invalid_state' using errcode = '22023';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  update fleet.flag_case_authorization
     set status = 'pending_review',
         submitted_by = v_uid,
         submitted_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  return p_id;
end;
$$;
revoke all on function api.flag_case_authorization_submit(uuid) from public;
grant execute on function api.flag_case_authorization_submit(uuid) to int_compliance, int_manager, int_sysadmin;

create function api.flag_case_authorization_approve(p_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row fleet.flag_case_authorization;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from fleet.flag_case_authorization where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'pending_review' then
    raise exception 'invalid_state' using errcode = '22023';
  end if;
  if v_uid is null or v_uid = v_row.created_by or v_uid = v_row.submitted_by then
    raise exception 'four_eyes_violation: approver must differ from creator and submitter' using errcode = '42501';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  update fleet.flag_case_authorization
     set status = 'active',
         approved_by = v_uid,
         approved_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.case_authorization.approved', 'success', 'flag_case_authorization', p_id, null,
    format('Approved case-by-case flag authorization %s for ship %s', v_row.reference_no, v_row.ship_id),
    jsonb_build_object('ship_id', v_row.ship_id, 'flag_code', v_row.flag_code, 'auth_scope', v_row.auth_scope)
  );

  return p_id;
end;
$$;
revoke all on function api.flag_case_authorization_approve(uuid) from public;
grant execute on function api.flag_case_authorization_approve(uuid) to int_compliance, int_manager, int_sysadmin;

-- ---------------------------------------------------------------------------
-- 6. Read-Only Live Preview RPCs (Certificate, Survey, Plan)
-- ---------------------------------------------------------------------------

create function api.certificate_issuance_route_preview(
  p_ship_id uuid,
  p_cert_code text,
  p_operation_code text default 'full_term',
  p_effective_at timestamptz default now(),
  p_personnel_user_id uuid default null,
  p_context jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
begin
  if v_role not in (
    'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
    'int_manager', 'int_compliance', 'int_sysadmin'
  ) then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return private.resolve_certificate_issuance_policy(
    p_ship_id, p_cert_code, p_operation_code, p_effective_at,
    p_personnel_user_id, p_context, false
  );
end;
$$;
revoke all on function api.certificate_issuance_route_preview(uuid, text, text, timestamptz, uuid, jsonb) from public;
grant execute on function api.certificate_issuance_route_preview(uuid, text, text, timestamptz, uuid, jsonb)
  to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

create function api.survey_authorization_preview(
  p_ship_id uuid,
  p_survey_catalog_id integer,
  p_effective_at timestamptz default now(),
  p_personnel_user_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
begin
  if v_role not in (
    'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
    'int_manager', 'int_compliance', 'int_sysadmin'
  ) then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return private.resolve_survey_authorization(
    p_ship_id, p_survey_catalog_id, p_effective_at, p_personnel_user_id
  );
end;
$$;
revoke all on function api.survey_authorization_preview(uuid, integer, timestamptz, uuid) from public;
grant execute on function api.survey_authorization_preview(uuid, integer, timestamptz, uuid)
  to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

create function api.plan_authorization_preview(
  p_ship_id uuid,
  p_plan_type_code text,
  p_effective_at timestamptz default now(),
  p_personnel_user_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
begin
  if v_role not in (
    'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
    'int_manager', 'int_compliance', 'int_sysadmin'
  ) then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return private.resolve_plan_authorization(
    p_ship_id, p_plan_type_code, p_effective_at, p_personnel_user_id
  );
end;
$$;
revoke all on function api.plan_authorization_preview(uuid, text, timestamptz, uuid) from public;
grant execute on function api.plan_authorization_preview(uuid, text, timestamptz, uuid)
  to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

-- ---------------------------------------------------------------------------
-- 7. External Administration Certificate Follow-Up RPCs
-- ---------------------------------------------------------------------------

create function api.external_admin_certificate_submit(
  p_id uuid,
  p_submission_reference text,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row fleet.external_admin_certificate;
begin
  if v_role not in ('int_coordinator', 'int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from fleet.external_admin_certificate where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'pending_submission' then
    raise exception 'invalid_state: only pending_submission records can be submitted' using errcode = '22023';
  end if;

  update fleet.external_admin_certificate
     set status = 'submitted_to_admin',
         submitted_at = now(),
         submitted_by = v_uid,
         submission_reference = p_submission_reference,
         notes = coalesce(p_notes, notes),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'fleet.external_admin_certificate.submitted', 'success', 'external_admin_certificate', p_id, null,
    format('Submitted %s survey recommendation to flag %s (ref %s)', v_row.cert_code, v_row.flag_code, p_submission_reference),
    jsonb_build_object('ship_id', v_row.ship_id, 'flag_code', v_row.flag_code, 'cert_code', v_row.cert_code)
  );

  return p_id;
end;
$$;
revoke all on function api.external_admin_certificate_submit(uuid, text, text) from public;
grant execute on function api.external_admin_certificate_submit(uuid, text, text)
  to int_coordinator, int_compliance, int_manager, int_sysadmin;

create function api.external_admin_certificate_record_issuance(
  p_id uuid,
  p_admin_certificate_no text,
  p_admin_issue_date date,
  p_admin_expiry_date date default null,
  p_admin_document_id uuid default null,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row fleet.external_admin_certificate;
begin
  if v_role not in ('int_coordinator', 'int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from fleet.external_admin_certificate where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status not in ('pending_submission', 'submitted_to_admin') then
    raise exception 'invalid_state' using errcode = '22023';
  end if;

  if p_admin_document_id is not null then
    perform private.assert_clean_source_document(p_admin_document_id);
  end if;

  update fleet.external_admin_certificate
     set status = 'admin_issued',
         admin_response_at = now(),
         admin_certificate_no = p_admin_certificate_no,
         admin_issue_date = p_admin_issue_date,
         admin_expiry_date = p_admin_expiry_date,
         admin_document_id = p_admin_document_id,
         notes = coalesce(p_notes, notes),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'fleet.external_admin_certificate.issued', 'success', 'external_admin_certificate', p_id, null,
    format('Recorded Flag Administration %s certificate %s for flag %s', v_row.cert_code, p_admin_certificate_no, v_row.flag_code),
    jsonb_build_object('ship_id', v_row.ship_id, 'flag_code', v_row.flag_code, 'cert_code', v_row.cert_code, 'admin_certificate_no', p_admin_certificate_no)
  );

  return p_id;
end;
$$;
revoke all on function api.external_admin_certificate_record_issuance(uuid, text, date, date, uuid, text) from public;
grant execute on function api.external_admin_certificate_record_issuance(uuid, text, date, date, uuid, text)
  to int_coordinator, int_compliance, int_manager, int_sysadmin;
