-- Plan Approval Management (ADR-0046) — PA-3 Projects, Parties, PR 29 Contracts, Vessels

-- ============================================================================
-- Views (all security_invoker = true)
-- ============================================================================

create or replace view api.pa_projects with (security_invoker = true) as
select
  p.id,
  p.project_no,
  p.project_kind,
  p.title,
  p.office_unit_id,
  ou.code as office_unit_code,
  ou.name as office_unit_name,
  p.handling_unit_id,
  hu.code as handling_unit_code,
  hu.name as handling_unit_name,
  p.class_admission_requirement_id,
  p.status,
  p.closed_reason,
  (select count(*)::int from pa.project_vessel pv where pv.project_id = p.id and pv.is_active is true) as active_vessel_count,
  (select count(*)::int from pa.construction_contract cc where cc.project_id = p.id) as contract_count,
  (select o.name
     from pa.project_party pp
     join party.organization o on o.id = pp.org_id
    where pp.project_id = p.id and pp.party_role = 'applicant'
    order by pp.created_at asc limit 1) as primary_applicant_name,
  p.created_at,
  p.created_by,
  p.updated_at,
  p.updated_by,
  p.row_version
from pa.project p
left join core.org_unit ou on ou.id = p.office_unit_id
left join core.org_unit hu on hu.id = p.handling_unit_id;

grant select on api.pa_projects to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create or replace view api.pa_project_parties with (security_invoker = true) as
select
  pp.id,
  pp.project_id,
  pp.org_id,
  o.name as org_name,
  o.org_type,
  pp.party_role,
  pp.created_at,
  pp.created_by,
  pp.updated_at,
  pp.updated_by,
  pp.row_version
from pa.project_party pp
join party.organization o on o.id = pp.org_id;

grant select on api.pa_project_parties to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create or replace view api.pa_construction_contracts with (security_invoker = true) as
select
  cc.id,
  cc.project_id,
  cc.contract_kind,
  cc.contract_ref,
  cc.signed_date,
  cc.parent_contract_id,
  pcc.contract_ref as parent_contract_ref,
  cc.class_rules_edition,
  cc.evidence_document_id,
  (select count(*)::int from pa.project_vessel pv where pv.contract_id = cc.id and pv.is_active is true) as active_vessel_count,
  cc.created_at,
  cc.created_by,
  cc.updated_at,
  cc.updated_by,
  cc.row_version
from pa.construction_contract cc
left join pa.construction_contract pcc on pcc.id = cc.parent_contract_id;

grant select on api.pa_construction_contracts to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create or replace view api.pa_project_vessels with (security_invoker = true) as
select
  pv.id,
  pv.project_id,
  pv.ship_id,
  s.name as ship_name,
  private.ship_identity_label(s.id) as identity_label,
  s.imo_number,
  s.yard_hull_no,
  s.builder_org_id,
  bo.name as builder_name,
  s.flag_code,
  private.ship_primary_type_iacs(s.id) as type_iacs,
  private.ship_primary_type_mms(s.id) as type_mms,
  private.ship_all_types_iacs(s.id) as all_types_iacs,
  private.ship_all_types_mms(s.id) as all_types_mms,
  private.pa_ship_scope_cols(s.id) as scope_col_codes,
  s.status as ship_status,
  s.contract_date,
  s.keel_laid_date,
  s.delivery_date,
  pv.contract_id,
  cc.contract_ref,
  cc.contract_kind,
  cc.signed_date as contract_signed_date,
  cc.class_rules_edition as contract_rules_edition,
  pv.contract_basis,
  pv.option_exercised_date,
  pv.rules_edition,
  pv.basis_note,
  pv.is_active,
  case
    when pv.contract_id is not null then
      (select count(*)::int from pa.project_vessel pv2 where pv2.contract_id = pv.contract_id and pv2.is_active is true)
    else 1
  end as series_size,
  pv.created_at,
  pv.created_by,
  pv.updated_at,
  pv.updated_by,
  pv.row_version
from pa.project_vessel pv
join fleet.ship s on s.id = pv.ship_id
left join party.organization bo on bo.id = s.builder_org_id
left join pa.construction_contract cc on cc.id = pv.contract_id;

grant select on api.pa_project_vessels to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- ============================================================================
-- RPCs
-- ============================================================================

create or replace function api.pa_project_create(
  p_project_kind text,
  p_title text,
  p_office_unit_id uuid,
  p_handling_unit_id uuid,
  p_applicant_org_id uuid,
  p_class_admission_requirement_id uuid default null,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.uid();
  v_project_id uuid;
  v_project_no text;
  v_req record;
  v_handling record;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Plan approval project created');
begin
  perform private.pa_assert_project_manage_access(null, 'pa.project.manage');

  if p_project_kind is null or p_project_kind not in ('newbuilding', 'alteration', 'class_admission') then
    raise exception 'invalid_project_kind' using errcode = '22023';
  end if;
  if p_title is null or length(btrim(p_title)) < 3 or length(btrim(p_title)) > 200 then
    raise exception 'invalid_project_title' using errcode = '22023';
  end if;
  if p_office_unit_id is null or not exists (select 1 from core.org_unit where id = p_office_unit_id and active is true) then
    raise exception 'invalid_office_unit' using errcode = '22023';
  end if;

  select id, unit_type, active
    into v_handling
    from core.org_unit
   where id = p_handling_unit_id;
  if not found or v_handling.active is not true or v_handling.unit_type <> 'plan_approval_centre' then
    raise exception 'invalid_handling_unit' using errcode = '22023';
  end if;

  if not (
    p_handling_unit_id = any(private.my_units())
    or p_office_unit_id = any(private.my_handling_offices())
  ) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if p_applicant_org_id is null or not exists (select 1 from party.organization where id = p_applicant_org_id) then
    raise exception 'applicant_org_not_found' using errcode = '22023';
  end if;

  if p_project_kind = 'class_admission' then
    if p_class_admission_requirement_id is null then
      raise exception 'class_admission_requirement_required' using errcode = '22023';
    end if;
    select r.id, r.kind, r.owner_department_type, r.status, a.ship_id
      into v_req
      from survey.class_admission_requirement r
      join survey.class_admission_assessment a on a.id = r.assessment_id
     where r.id = p_class_admission_requirement_id
     for update of r;
    if not found then
      raise exception 'class_admission_requirement_not_found' using errcode = 'P0002';
    end if;
    if v_req.kind <> 'plan_appraisal' or v_req.owner_department_type <> 'plan_approval_centre' then
      raise exception 'invalid_class_admission_requirement' using errcode = '22023';
    end if;
  elsif p_class_admission_requirement_id is not null then
    raise exception 'class_admission_requirement_forbidden' using errcode = '22023';
  end if;

  v_project_no := 'PA-' || to_char(now() at time zone 'UTC', 'YYYY') || '-'
                  || lpad(nextval('pa.project_no_seq')::text, 5, '0');

  perform private.set_change_context(v_reason);

  insert into pa.project (
    project_no, project_kind, title, office_unit_id, handling_unit_id,
    class_admission_requirement_id, status
  )
  values (
    v_project_no, p_project_kind, btrim(p_title), p_office_unit_id, p_handling_unit_id,
    p_class_admission_requirement_id, 'open'
  )
  returning id into v_project_id;

  insert into pa.project_party (project_id, org_id, party_role)
  values (v_project_id, p_applicant_org_id, 'applicant');

  if p_project_kind = 'class_admission' then
    if v_req.status = 'pending' then
      update survey.class_admission_requirement
         set status = 'in_progress'
       where id = p_class_admission_requirement_id;
    end if;
  end if;

  perform private.emit_event(
    'pa.project.created',
    'success',
    'pa.project',
    v_project_id,
    p_handling_unit_id,
    v_reason,
    jsonb_build_object(
      'project_no', v_project_no,
      'project_kind', p_project_kind,
      'handling_unit_id', p_handling_unit_id,
      'applicant_org_id', p_applicant_org_id,
      'created_by', v_uid
    )
  );

  return v_project_id;
end;
$$;

revoke all on function api.pa_project_create(text, text, uuid, uuid, uuid, uuid, text) from public;
grant execute on function api.pa_project_create(text, text, uuid, uuid, uuid, uuid, text) to
  int_coordinator, int_manager;

create or replace function api.pa_project_update(
  p_project_id uuid,
  p_title text,
  p_office_unit_id uuid,
  p_expected_row_version int,
  p_reason text
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_proj pa.project%rowtype;
  v_new_ver int;
begin
  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_title is null or length(btrim(p_title)) < 3 or length(btrim(p_title)) > 200 then
    raise exception 'invalid_project_title' using errcode = '22023';
  end if;
  if p_office_unit_id is null or not exists (select 1 from core.org_unit where id = p_office_unit_id and active is true) then
    raise exception 'invalid_office_unit' using errcode = '22023';
  end if;

  select * into v_proj from pa.project where id = p_project_id for update;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'project_not_open' using errcode = '22023';
  end if;

  perform private.set_change_context(btrim(p_reason));

  update pa.project
     set title = btrim(p_title),
         office_unit_id = p_office_unit_id
   where id = p_project_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.project.updated',
    'success',
    'pa.project',
    p_project_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('title', btrim(p_title), 'office_unit_id', p_office_unit_id)
  );

  return v_new_ver;
end;
$$;

revoke all on function api.pa_project_update(uuid, text, uuid, int, text) from public;
grant execute on function api.pa_project_update(uuid, text, uuid, int, text) to
  int_coordinator, int_manager;

create or replace function api.pa_project_set_status(
  p_project_id uuid,
  p_status text,
  p_expected_row_version int,
  p_reason text
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_proj pa.project%rowtype;
  v_new_ver int;
begin
  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_status is null or p_status not in ('open', 'on_hold', 'closed', 'cancelled') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  select * into v_proj from pa.project where id = p_project_id for update;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_proj.status = p_status then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  if v_proj.status = 'on_hold' and p_status not in ('open', 'closed', 'cancelled') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  perform private.set_change_context(btrim(p_reason));

  update pa.project
     set status = p_status,
         closed_reason = case when p_status in ('closed', 'cancelled') then btrim(p_reason) else closed_reason end
   where id = p_project_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.project.status_changed',
    'success',
    'pa.project',
    p_project_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('from_status', v_proj.status, 'to_status', p_status)
  );

  return v_new_ver;
end;
$$;

revoke all on function api.pa_project_set_status(uuid, text, int, text) from public;
grant execute on function api.pa_project_set_status(uuid, text, int, text) to
  int_coordinator, int_manager;

create or replace function api.pa_project_party_set(
  p_project_id uuid,
  p_org_id uuid,
  p_party_role text,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_proj pa.project%rowtype;
  v_party_id uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Project party added');
begin
  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');

  select * into v_proj from pa.project where id = p_project_id for update;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'project_not_open' using errcode = '22023';
  end if;
  if p_party_role is null or p_party_role not in ('applicant', 'builder', 'designer', 'owner') then
    raise exception 'invalid_party_role' using errcode = '22023';
  end if;
  if p_org_id is null or not exists (select 1 from party.organization where id = p_org_id) then
    raise exception 'org_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context(v_reason);

  insert into pa.project_party (project_id, org_id, party_role)
  values (p_project_id, p_org_id, p_party_role)
  on conflict (project_id, org_id, party_role) do update
    set updated_at = now()
  returning id into v_party_id;

  perform private.emit_event(
    'pa.project.party_updated',
    'success',
    'pa.project',
    p_project_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object('action', 'set', 'party_id', v_party_id, 'org_id', p_org_id, 'party_role', p_party_role)
  );

  return v_party_id;
end;
$$;

revoke all on function api.pa_project_party_set(uuid, uuid, text, text) from public;
grant execute on function api.pa_project_party_set(uuid, uuid, text, text) to
  int_coordinator, int_manager;

create or replace function api.pa_project_party_remove(
  p_project_id uuid,
  p_party_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_proj pa.project%rowtype;
  v_party pa.project_party%rowtype;
  v_applicant_count int;
begin
  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_proj from pa.project where id = p_project_id for update;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'project_not_open' using errcode = '22023';
  end if;

  select * into v_party
    from pa.project_party
   where id = p_party_id and project_id = p_project_id
   for update;
  if not found then
    raise exception 'project_party_not_found' using errcode = 'P0002';
  end if;

  if v_party.party_role = 'applicant' then
    select count(*)::int into v_applicant_count
      from pa.project_party
     where project_id = p_project_id and party_role = 'applicant';
    if v_applicant_count <= 1 then
      raise exception 'applicant_party_required' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(btrim(p_reason));

  delete from pa.project_party where id = p_party_id;

  perform private.emit_event(
    'pa.project.party_updated',
    'success',
    'pa.project',
    p_project_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('action', 'remove', 'party_id', p_party_id, 'org_id', v_party.org_id, 'party_role', v_party.party_role)
  );
end;
$$;

revoke all on function api.pa_project_party_remove(uuid, uuid, text) from public;
grant execute on function api.pa_project_party_remove(uuid, uuid, text) to
  int_coordinator, int_manager;

create or replace function api.pa_contract_create(
  p_project_id uuid,
  p_contract_kind text,
  p_contract_ref text,
  p_signed_date date,
  p_class_rules_edition text,
  p_parent_contract_id uuid default null,
  p_evidence_document_id uuid default null,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_proj pa.project%rowtype;
  v_contract_id uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Construction contract recorded');
begin
  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');

  select * into v_proj from pa.project where id = p_project_id for update;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'project_not_open' using errcode = '22023';
  end if;
  if v_proj.project_kind <> 'newbuilding' then
    raise exception 'contract_only_for_newbuilding' using errcode = '22023';
  end if;
  if p_contract_kind is null or p_contract_kind not in ('original', 'amendment_additional_vessels', 'type_change') then
    raise exception 'invalid_contract_kind' using errcode = '22023';
  end if;
  if p_contract_ref is null or length(btrim(p_contract_ref)) < 1 then
    raise exception 'contract_ref_required' using errcode = '22023';
  end if;
  if p_signed_date is null then
    raise exception 'signed_date_required' using errcode = '22023';
  end if;
  if p_class_rules_edition is null or length(btrim(p_class_rules_edition)) < 1 then
    raise exception 'class_rules_edition_required' using errcode = '22023';
  end if;
  if p_contract_kind = 'original' and p_parent_contract_id is not null then
    raise exception 'original_contract_cannot_have_parent' using errcode = '22023';
  end if;
  if p_contract_kind <> 'original' then
    if p_parent_contract_id is null or not exists (
      select 1 from pa.construction_contract where id = p_parent_contract_id and project_id = p_project_id
    ) then
      raise exception 'parent_contract_required' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(v_reason);

  insert into pa.construction_contract (
    project_id, contract_kind, contract_ref, signed_date,
    parent_contract_id, class_rules_edition, evidence_document_id
  )
  values (
    p_project_id, p_contract_kind, btrim(p_contract_ref), p_signed_date,
    p_parent_contract_id, btrim(p_class_rules_edition), p_evidence_document_id
  )
  returning id into v_contract_id;

  perform private.emit_event(
    'pa.contract.created',
    'success',
    'pa.construction_contract',
    v_contract_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object(
      'project_id', p_project_id,
      'contract_kind', p_contract_kind,
      'contract_ref', btrim(p_contract_ref),
      'signed_date', p_signed_date,
      'class_rules_edition', btrim(p_class_rules_edition)
    )
  );

  return v_contract_id;
end;
$$;

revoke all on function api.pa_contract_create(uuid, text, text, date, text, uuid, uuid, text) from public;
grant execute on function api.pa_contract_create(uuid, text, text, date, text, uuid, uuid, text) to
  int_coordinator, int_manager;

create or replace function api.pa_contract_update(
  p_contract_id uuid,
  p_contract_ref text,
  p_signed_date date,
  p_class_rules_edition text,
  p_evidence_document_id uuid,
  p_expected_row_version int,
  p_reason text
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cc pa.construction_contract%rowtype;
  v_proj pa.project%rowtype;
  v_new_ver int;
begin
  select * into v_cc from pa.construction_contract where id = p_contract_id for update;
  if not found then
    raise exception 'contract_not_found' using errcode = 'P0002';
  end if;

  perform private.pa_assert_project_manage_access(v_cc.project_id, 'pa.project.manage');

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_cc.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  select * into v_proj from pa.project where id = v_cc.project_id;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'project_not_open' using errcode = '22023';
  end if;
  if p_contract_ref is null or length(btrim(p_contract_ref)) < 1 then
    raise exception 'contract_ref_required' using errcode = '22023';
  end if;
  if p_signed_date is null then
    raise exception 'signed_date_required' using errcode = '22023';
  end if;
  if p_class_rules_edition is null or length(btrim(p_class_rules_edition)) < 1 then
    raise exception 'class_rules_edition_required' using errcode = '22023';
  end if;

  -- Check existing active vessels on this contract still satisfy PR 29 signed_date / option rules
  if exists (
    select 1
      from pa.project_vessel pv
      join fleet.ship s on s.id = pv.ship_id
     where pv.contract_id = p_contract_id
       and pv.is_active is true
       and s.contract_date is distinct from p_signed_date
  ) then
    raise exception 'contract_date_mismatch' using errcode = '22023';
  end if;

  if exists (
    select 1
      from pa.project_vessel pv
     where pv.contract_id = p_contract_id
       and pv.is_active is true
       and pv.contract_basis = 'exercised_option'
       and pv.option_exercised_date > (p_signed_date + interval '1 year')::date
  ) then
    raise exception 'option_outside_series' using errcode = '22023';
  end if;

  perform private.set_change_context(btrim(p_reason));

  update pa.construction_contract
     set contract_ref = btrim(p_contract_ref),
         signed_date = p_signed_date,
         class_rules_edition = btrim(p_class_rules_edition),
         evidence_document_id = p_evidence_document_id
   where id = p_contract_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.contract.updated',
    'success',
    'pa.construction_contract',
    p_contract_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object(
      'project_id', v_cc.project_id,
      'contract_ref', btrim(p_contract_ref),
      'signed_date', p_signed_date,
      'class_rules_edition', btrim(p_class_rules_edition)
    )
  );

  return v_new_ver;
end;
$$;

revoke all on function api.pa_contract_update(uuid, text, date, text, uuid, int, text) from public;
grant execute on function api.pa_contract_update(uuid, text, date, text, uuid, int, text) to
  int_coordinator, int_manager;

create or replace function api.pa_project_vessel_add(
  p_project_id uuid,
  p_ship_id uuid,
  p_rules_edition text,
  p_contract_id uuid default null,
  p_contract_basis text default null,
  p_option_exercised_date date default null,
  p_basis_note text default null,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_proj pa.project%rowtype;
  v_ship fleet.ship%rowtype;
  v_cc pa.construction_contract%rowtype;
  v_other_active_on_contract int;
  v_pv_id uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Vessel added to plan approval project');
begin
  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');

  select * into v_proj from pa.project where id = p_project_id for update;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'project_not_open' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if p_rules_edition is null or length(btrim(p_rules_edition)) < 1 then
    raise exception 'rules_edition_required' using errcode = '22023';
  end if;

  if v_proj.project_kind = 'newbuilding' then
    -- PR 29: contract_id required
    if p_contract_id is null then
      raise exception 'contract_required_for_newbuilding' using errcode = '22023';
    end if;
    select * into v_cc from pa.construction_contract where id = p_contract_id and project_id = p_project_id;
    if not found then
      raise exception 'contract_not_found' using errcode = 'P0002';
    end if;

    -- One active newbuilding project per ship
    if exists (
      select 1
        from pa.project_vessel pv
        join pa.project pr on pr.id = pv.project_id
       where pv.ship_id = p_ship_id
         and pv.is_active is true
         and pr.project_kind = 'newbuilding'
         and pr.status in ('open', 'on_hold')
         and pr.id <> p_project_id
    ) then
      raise exception 'ship_already_in_active_newbuilding_project' using errcode = '23505';
    end if;

    -- PR 29: ship.contract_date must match contract.signed_date
    if v_ship.contract_date is distinct from v_cc.signed_date then
      raise exception 'contract_date_mismatch' using errcode = '22023';
    end if;

    -- PR 29: exercised option within 1 year of contract signed_date
    if p_contract_basis = 'exercised_option' then
      if p_option_exercised_date is null or p_option_exercised_date > (v_cc.signed_date + interval '1 year')::date then
        raise exception 'option_outside_series' using errcode = '22023';
      end if;
    elsif p_contract_basis <> 'contract_vessel' or p_option_exercised_date is not null then
      raise exception 'invalid_contract_basis' using errcode = '22023';
    end if;

    -- PR 29: rules edition consistency
    select count(*)::int into v_other_active_on_contract
      from pa.project_vessel
     where contract_id = p_contract_id
       and is_active is true
       and ship_id <> p_ship_id;

    if btrim(p_rules_edition) <> v_cc.class_rules_edition then
      if not (
        (v_cc.contract_kind <> 'original' or v_other_active_on_contract = 0)
        and length(btrim(coalesce(p_basis_note, ''))) >= 3
      ) then
        raise exception 'series_rules_edition_mismatch' using errcode = '22023';
      end if;
    end if;
  else
    -- alteration / class_admission: contract forbidden, basis_note required
    if p_contract_id is not null or p_contract_basis is not null or p_option_exercised_date is not null then
      raise exception 'contract_forbidden_for_project_kind' using errcode = '22023';
    end if;
    if length(btrim(coalesce(p_basis_note, ''))) < 3 then
      raise exception 'basis_note_required' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(v_reason);

  insert into pa.project_vessel (
    project_id, ship_id, contract_id, contract_basis,
    option_exercised_date, rules_edition, basis_note, is_active
  )
  values (
    p_project_id, p_ship_id, p_contract_id, p_contract_basis,
    p_option_exercised_date, btrim(p_rules_edition), nullif(btrim(p_basis_note), ''), true
  )
  returning id into v_pv_id;

  perform private.emit_event(
    'pa.project.vessel_updated',
    'success',
    'pa.project_vessel',
    v_pv_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object(
      'action', 'add',
      'project_id', p_project_id,
      'ship_id', p_ship_id,
      'contract_id', p_contract_id,
      'rules_edition', btrim(p_rules_edition)
    )
  );

  return v_pv_id;
end;
$$;

revoke all on function api.pa_project_vessel_add(uuid, uuid, text, uuid, text, date, text, text) from public;
grant execute on function api.pa_project_vessel_add(uuid, uuid, text, uuid, text, date, text, text) to
  int_coordinator, int_manager;

create or replace function api.pa_project_vessel_update(
  p_project_vessel_id uuid,
  p_rules_edition text,
  p_contract_id uuid,
  p_contract_basis text,
  p_option_exercised_date date,
  p_basis_note text,
  p_expected_row_version int,
  p_reason text
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_pv pa.project_vessel%rowtype;
  v_proj pa.project%rowtype;
  v_ship fleet.ship%rowtype;
  v_cc pa.construction_contract%rowtype;
  v_other_active_on_contract int;
  v_new_ver int;
begin
  select * into v_pv from pa.project_vessel where id = p_project_vessel_id for update;
  if not found then
    raise exception 'project_vessel_not_found' using errcode = 'P0002';
  end if;

  perform private.pa_assert_project_manage_access(v_pv.project_id, 'pa.project.manage');

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_pv.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  select * into v_proj from pa.project where id = v_pv.project_id;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'project_not_open' using errcode = '22023';
  end if;
  select * into v_ship from fleet.ship where id = v_pv.ship_id;

  if p_rules_edition is null or length(btrim(p_rules_edition)) < 1 then
    raise exception 'rules_edition_required' using errcode = '22023';
  end if;

  if v_proj.project_kind = 'newbuilding' then
    if p_contract_id is null then
      raise exception 'contract_required_for_newbuilding' using errcode = '22023';
    end if;
    select * into v_cc from pa.construction_contract where id = p_contract_id and project_id = v_pv.project_id;
    if not found then
      raise exception 'contract_not_found' using errcode = 'P0002';
    end if;
    if v_ship.contract_date is distinct from v_cc.signed_date then
      raise exception 'contract_date_mismatch' using errcode = '22023';
    end if;
    if p_contract_basis = 'exercised_option' then
      if p_option_exercised_date is null or p_option_exercised_date > (v_cc.signed_date + interval '1 year')::date then
        raise exception 'option_outside_series' using errcode = '22023';
      end if;
    elsif p_contract_basis <> 'contract_vessel' or p_option_exercised_date is not null then
      raise exception 'invalid_contract_basis' using errcode = '22023';
    end if;

    select count(*)::int into v_other_active_on_contract
      from pa.project_vessel
     where contract_id = p_contract_id
       and is_active is true
       and id <> p_project_vessel_id;

    if btrim(p_rules_edition) <> v_cc.class_rules_edition then
      if not (
        (v_cc.contract_kind <> 'original' or v_other_active_on_contract = 0)
        and length(btrim(coalesce(p_basis_note, ''))) >= 3
      ) then
        raise exception 'series_rules_edition_mismatch' using errcode = '22023';
      end if;
    end if;
  else
    if p_contract_id is not null or p_contract_basis is not null or p_option_exercised_date is not null then
      raise exception 'contract_forbidden_for_project_kind' using errcode = '22023';
    end if;
    if length(btrim(coalesce(p_basis_note, ''))) < 3 then
      raise exception 'basis_note_required' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(btrim(p_reason));

  update pa.project_vessel
     set contract_id = p_contract_id,
         contract_basis = p_contract_basis,
         option_exercised_date = p_option_exercised_date,
         rules_edition = btrim(p_rules_edition),
         basis_note = nullif(btrim(p_basis_note), '')
   where id = p_project_vessel_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.project.vessel_updated',
    'success',
    'pa.project_vessel',
    p_project_vessel_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object(
      'action', 'update',
      'project_id', v_pv.project_id,
      'ship_id', v_pv.ship_id,
      'contract_id', p_contract_id,
      'rules_edition', btrim(p_rules_edition)
    )
  );

  return v_new_ver;
end;
$$;

revoke all on function api.pa_project_vessel_update(uuid, text, uuid, text, date, text, int, text) from public;
grant execute on function api.pa_project_vessel_update(uuid, text, uuid, text, date, text, int, text) to
  int_coordinator, int_manager;

create or replace function api.pa_project_vessel_deactivate(
  p_project_vessel_id uuid,
  p_expected_row_version int,
  p_reason text
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_pv pa.project_vessel%rowtype;
  v_proj pa.project%rowtype;
  v_new_ver int;
begin
  select * into v_pv from pa.project_vessel where id = p_project_vessel_id for update;
  if not found then
    raise exception 'project_vessel_not_found' using errcode = 'P0002';
  end if;

  perform private.pa_assert_project_manage_access(v_pv.project_id, 'pa.project.manage');

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_pv.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  select * into v_proj from pa.project where id = v_pv.project_id;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'project_not_open' using errcode = '22023';
  end if;

  perform private.set_change_context(btrim(p_reason));

  update pa.project_vessel
     set is_active = false
   where id = p_project_vessel_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.project.vessel_updated',
    'success',
    'pa.project_vessel',
    p_project_vessel_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('action', 'deactivate', 'project_id', v_pv.project_id, 'ship_id', v_pv.ship_id)
  );

  return v_new_ver;
end;
$$;

revoke all on function api.pa_project_vessel_deactivate(uuid, int, text) from public;
grant execute on function api.pa_project_vessel_deactivate(uuid, int, text) to
  int_coordinator, int_manager;
