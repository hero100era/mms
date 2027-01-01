-- =============================================================================
-- ADR-0043: Retroactive Requirements API Surface
-- Views (security_invoker) and four-eyes governed catalog, rollout, and
-- ship-level compliance management RPCs.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1. Views
-- ---------------------------------------------------------------------------

create view api.retroactive_requirements
  with (security_invoker = true) as
select
  rr.id,
  rr.code,
  rr.title,
  rr.description,
  rr.verification_guidance,
  rr.source_authority,
  rr.requirement_category,
  rr.convention_code,
  mc.short_name as convention_short_name,
  rr.flag_code,
  f.name as flag_name,
  rr.regulatory_reference,
  rr.effective_date,
  rr.due_rule_type,
  rr.due_survey_catalog_id,
  sac.code as due_survey_catalog_code,
  sac.name as due_survey_catalog_name,
  rr.fixed_due_date,
  rr.not_later_than_date,
  rr.requires_plan_approval,
  rr.plan_approval_type_code,
  rr.status,
  rr.supersedes_id,
  rr.approved_by,
  rr.approved_at,
  rr.approval_reason,
  rr.published_at,
  rr.withdrawn_by,
  rr.withdrawn_at,
  rr.withdrawal_reason,
  rr.created_at,
  rr.created_by,
  rr.updated_at,
  rr.updated_by,
  rr.row_version,
  coalesce(
    (select array_agg(rrc.certificate_type_code order by rrc.certificate_type_code)
       from core.retroactive_requirement_certificate rrc
      where rrc.retroactive_requirement_id = rr.id),
    array[]::varchar[]
  ) as affected_certificate_codes,
  (select count(*)::int
     from core.retroactive_requirement_condition c
    where c.retroactive_requirement_id = rr.id) as condition_count,
  (select count(*)::int
     from fleet.ship_retroactive_requirement srr
    where srr.retroactive_requirement_id = rr.id
      and srr.applicability_status = 'applicable') as applicable_count,
  (select count(*)::int
     from fleet.ship_retroactive_requirement srr
     join fleet.finding_comment fc on fc.id = srr.finding_comment_id
    where srr.retroactive_requirement_id = rr.id
      and srr.applicability_status = 'applicable'
      and fc.status = 'C') as closed_count,
  (select count(*)::int
     from fleet.ship_retroactive_requirement srr
     join fleet.finding_comment fc on fc.id = srr.finding_comment_id
    where srr.retroactive_requirement_id = rr.id
      and srr.applicability_status = 'applicable'
      and (fc.status = 'O' or ((fc.status = 'A' or fc.status = 'P') and coalesce(fc.postponed_due_date, fc.due_date) < current_date))) as overdue_count,
  (select count(*)::int
     from fleet.ship_retroactive_requirement srr
    where srr.retroactive_requirement_id = rr.id
      and srr.applicability_status = 'exempted') as exempted_count,
  (select count(*)::int
     from fleet.ship_retroactive_requirement srr
    where srr.retroactive_requirement_id = rr.id
      and srr.applicability_status = 'not_applicable_verified') as not_applicable_count
from core.retroactive_requirement rr
left join core.maritime_convention mc on mc.code = rr.convention_code
left join core.flag f on f.code = rr.flag_code
left join core.survey_audit_catalog sac on sac.id = rr.due_survey_catalog_id
order by rr.effective_date desc, rr.code asc;

create view api.retroactive_requirement_conditions
  with (security_invoker = true) as
select
  c.id,
  c.retroactive_requirement_id,
  c.condition_type,
  c.condition_operator,
  c.condition_value,
  c.condition_group,
  c.created_at
from core.retroactive_requirement_condition c
order by c.retroactive_requirement_id, c.condition_group, c.id;

create view api.ship_retroactive_requirements
  with (security_invoker = true) as
select
  srr.id,
  srr.ship_id,
  s.imo_number,
  s.name as ship_name,
  srr.retroactive_requirement_id,
  rr.code as requirement_code,
  rr.title as requirement_title,
  rr.description as requirement_description,
  rr.verification_guidance,
  rr.source_authority,
  rr.requirement_category,
  rr.convention_code,
  rr.flag_code as requirement_flag_code,
  rr.regulatory_reference,
  rr.effective_date,
  rr.due_rule_type,
  rr.requires_plan_approval,
  rr.plan_approval_type_code,
  rr.status as requirement_status,
  srr.applicability_status,
  srr.applicability_reason,
  srr.applicability_snapshot,
  srr.computed_due_date,
  srr.due_survey_audit_id,
  sa.description as due_survey_description,
  sac.code as due_survey_catalog_code,
  srr.finding_comment_id,
  fc.status as finding_status,
  fc.due_date as finding_due_date,
  fc.postponed_due_date as finding_postponed_due_date,
  fc.flag_concurrence_doc_id,
  case
    when srr.applicability_status = 'exempted' then 'exempted'
    when srr.applicability_status = 'not_applicable_verified' then 'not_applicable'
    when srr.applicability_status = 'superseded' then 'superseded'
    when fc.status = 'C' or srr.closed_at is not null then 'closed'
    when fc.status = 'O' or ((fc.status = 'A' or fc.status = 'P') and coalesce(fc.postponed_due_date, fc.due_date, srr.computed_due_date) < current_date) then 'overdue'
    when fc.status = 'P' then 'postponed'
    else 'open'
  end as compliance_state,
  srr.exemption_document_id,
  srr.exclusion_reason,
  srr.evaluated_at,
  srr.closed_job_id,
  srr.closed_report_id,
  srr.closed_at,
  srr.row_version
from fleet.ship_retroactive_requirement srr
join fleet.ship s on s.id = srr.ship_id
join core.retroactive_requirement rr on rr.id = srr.retroactive_requirement_id
left join fleet.finding_comment fc on fc.id = srr.finding_comment_id
left join fleet.survey_audit sa on sa.id = srr.due_survey_audit_id
left join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
order by
  coalesce(fc.postponed_due_date, fc.due_date, srr.computed_due_date) asc nulls last,
  rr.code asc;

grant select on api.retroactive_requirements to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.retroactive_requirement_conditions to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.ship_retroactive_requirements to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- ---------------------------------------------------------------------------
-- 2. Catalog Governance RPCs
-- ---------------------------------------------------------------------------

create function api.retroactive_requirement_save(
  p_id uuid default null,
  p_code text default null,
  p_title text default null,
  p_description text default null,
  p_verification_guidance text default null,
  p_source_authority text default null,
  p_requirement_category text default null,
  p_convention_code text default null,
  p_flag_code text default null,
  p_regulatory_reference text default null,
  p_effective_date date default null,
  p_due_rule_type text default null,
  p_due_survey_catalog_id integer default null,
  p_fixed_due_date date default null,
  p_not_later_than_date date default null,
  p_requires_plan_approval boolean default false,
  p_plan_approval_type_code text default null,
  p_certificate_codes text[] default null,
  p_conditions jsonb default '[]'::jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_existing core.retroactive_requirement;
  v_id uuid;
  v_code text := upper(trim(coalesce(p_code, '')));
  v_title text := trim(coalesce(p_title, ''));
  v_desc text := trim(coalesce(p_description, ''));
  v_reg_ref text := trim(coalesce(p_regulatory_reference, ''));
  v_cond jsonb;
  v_cert text;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden: retroactive requirement authoring requires compliance, manager, or sysadmin role'
      using errcode = '42501';
  end if;

  if v_code = '' or v_title = '' or v_desc = '' or v_reg_ref = '' then
    raise exception 'code, title, description, and regulatory_reference are required'
      using errcode = '22023';
  end if;

  if p_effective_date is null then
    raise exception 'effective_date is required' using errcode = '22023';
  end if;

  if p_due_rule_type = 'fixed_date' and p_fixed_due_date is null then
    raise exception 'fixed_due_date is required when due_rule_type is fixed_date' using errcode = '22023';
  end if;

  if p_due_rule_type = 'first_survey_on_or_after' and p_due_survey_catalog_id is null then
    raise exception 'due_survey_catalog_id is required when due_rule_type is first_survey_on_or_after' using errcode = '22023';
  end if;

  if p_id is null then
    insert into core.retroactive_requirement (
      code, title, description, verification_guidance,
      source_authority, requirement_category,
      convention_code, flag_code, regulatory_reference,
      effective_date, due_rule_type, due_survey_catalog_id,
      fixed_due_date, not_later_than_date,
      requires_plan_approval, plan_approval_type_code,
      status, created_by, updated_by
    ) values (
      v_code, v_title, v_desc, nullif(trim(coalesce(p_verification_guidance, '')), ''),
      p_source_authority, p_requirement_category,
      nullif(trim(coalesce(p_convention_code, '')), ''),
      nullif(upper(trim(coalesce(p_flag_code, ''))), ''),
      v_reg_ref,
      p_effective_date, p_due_rule_type, p_due_survey_catalog_id,
      p_fixed_due_date, p_not_later_than_date,
      coalesce(p_requires_plan_approval, false),
      nullif(trim(coalesce(p_plan_approval_type_code, '')), ''),
      'draft', v_uid, v_uid
    ) returning id into v_id;
  else
    select * into v_existing from core.retroactive_requirement where id = p_id for update;
    if not found then
      raise exception 'retroactive_requirement_not_found' using errcode = 'P0002';
    end if;
    if v_existing.status <> 'draft' then
      raise exception 'retroactive_requirement_immutable: only draft requirements can be edited (status=%)', v_existing.status
        using errcode = '42501';
    end if;

    update core.retroactive_requirement
       set code = v_code,
           title = v_title,
           description = v_desc,
           verification_guidance = nullif(trim(coalesce(p_verification_guidance, '')), ''),
           source_authority = p_source_authority,
           requirement_category = p_requirement_category,
           convention_code = nullif(trim(coalesce(p_convention_code, '')), ''),
           flag_code = nullif(upper(trim(coalesce(p_flag_code, ''))), ''),
           regulatory_reference = v_reg_ref,
           effective_date = p_effective_date,
           due_rule_type = p_due_rule_type,
           due_survey_catalog_id = p_due_survey_catalog_id,
           fixed_due_date = p_fixed_due_date,
           not_later_than_date = p_not_later_than_date,
           requires_plan_approval = coalesce(p_requires_plan_approval, false),
           plan_approval_type_code = nullif(trim(coalesce(p_plan_approval_type_code, '')), ''),
           updated_by = v_uid,
           updated_at = now(),
           row_version = row_version + 1
     where id = p_id;
    v_id := p_id;
  end if;

  -- Replace affected certificates if provided
  if p_certificate_codes is not null then
    delete from core.retroactive_requirement_certificate
     where retroactive_requirement_id = v_id;
    foreach v_cert in array p_certificate_codes loop
      if nullif(trim(v_cert), '') is not null then
        insert into core.retroactive_requirement_certificate (retroactive_requirement_id, certificate_type_code)
        values (v_id, upper(trim(v_cert)))
        on conflict do nothing;
      end if;
    end loop;
  end if;

  -- Replace DNF applicability conditions if provided
  if p_conditions is not null then
    if jsonb_typeof(p_conditions) <> 'array' then
      raise exception 'p_conditions must be a JSON array' using errcode = '22023';
    end if;
    delete from core.retroactive_requirement_condition
     where retroactive_requirement_id = v_id;
    for v_cond in select * from jsonb_array_elements(p_conditions) loop
      perform private.validate_condition_definition(
        trim(coalesce(v_cond->>'condition_type', '')),
        coalesce(nullif(trim(v_cond->>'condition_operator'), ''), 'eq'),
        trim(coalesce(v_cond->>'condition_value', ''))
      );
      insert into core.retroactive_requirement_condition (
        retroactive_requirement_id,
        condition_type,
        condition_operator,
        condition_value,
        condition_group
      ) values (
        v_id,
        trim(coalesce(v_cond->>'condition_type', '')),
        coalesce(nullif(trim(v_cond->>'condition_operator'), ''), 'eq'),
        trim(coalesce(v_cond->>'condition_value', '')),
        coalesce((v_cond->>'condition_group')::int, 1)
      );
    end loop;
  end if;

  perform private.emit_event(
    case when p_id is null then 'core.retroactive_requirement.created' else 'core.retroactive_requirement.updated' end,
    'success', 'retroactive_requirement', v_id, null,
    format('Saved draft retroactive requirement %s', v_code),
    jsonb_build_object('code', v_code, 'source_authority', p_source_authority, 'due_rule_type', p_due_rule_type)
  );

  return v_id;
end;
$$;

create function api.retroactive_requirement_publish(
  p_req_id uuid,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.retroactive_requirement;
  v_reason text := trim(coalesce(p_reason, ''));
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden: publishing retroactive requirements requires compliance, manager, or sysadmin role'
      using errcode = '42501';
  end if;

  if length(v_reason) < 5 then
    raise exception 'approval reason must be at least 5 characters' using errcode = '22023';
  end if;

  select * into v_row from core.retroactive_requirement where id = p_req_id for update;
  if not found then
    raise exception 'retroactive_requirement_not_found' using errcode = 'P0002';
  end if;

  if v_row.status <> 'draft' then
    raise exception 'only draft retroactive requirements can be published (status=%)', v_row.status
      using errcode = '22023';
  end if;

  if v_row.created_by is not null and v_row.created_by = v_uid then
    raise exception 'four_eyes_violation: publisher must be different from creator'
      using errcode = '42501';
  end if;

  update core.retroactive_requirement
     set status = 'published',
         approved_by = v_uid,
         approved_at = now(),
         approval_reason = v_reason,
         published_at = now(),
         updated_by = v_uid,
         updated_at = now(),
         row_version = row_version + 1
   where id = p_req_id;

  perform private.emit_event(
    'core.retroactive_requirement.published', 'success', 'retroactive_requirement', p_req_id, null,
    v_reason, jsonb_build_object('code', v_row.code)
  );

  return p_req_id;
end;
$$;

create function api.retroactive_requirement_withdraw(
  p_req_id uuid,
  p_status text,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.retroactive_requirement;
  v_reason text := trim(coalesce(p_reason, ''));
  v_ship_id uuid;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden: withdrawing retroactive requirements requires compliance, manager, or sysadmin role'
      using errcode = '42501';
  end if;

  if p_status not in ('withdrawn', 'superseded') then
    raise exception 'p_status must be withdrawn or superseded' using errcode = '22023';
  end if;

  if length(v_reason) < 5 then
    raise exception 'withdrawal reason must be at least 5 characters' using errcode = '22023';
  end if;

  select * into v_row from core.retroactive_requirement where id = p_req_id for update;
  if not found then
    raise exception 'retroactive_requirement_not_found' using errcode = 'P0002';
  end if;

  update core.retroactive_requirement
     set status = p_status,
         withdrawn_by = v_uid,
         withdrawn_at = now(),
         withdrawal_reason = v_reason,
         updated_by = v_uid,
         updated_at = now(),
         row_version = row_version + 1
   where id = p_req_id;

  -- Supersede open ship assignments for withdrawn/superseded requirements
  for v_ship_id in
    select ship_id
      from fleet.ship_retroactive_requirement
     where retroactive_requirement_id = p_req_id
       and applicability_status = 'applicable'
  loop
    perform private.sync_ship_retroactive_requirement(v_ship_id, p_req_id, v_uid);
  end loop;

  perform private.emit_event(
    'core.retroactive_requirement.' || p_status, 'success', 'retroactive_requirement', p_req_id, null,
    v_reason, jsonb_build_object('code', v_row.code)
  );

  return p_req_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. Fleet Impact Preview, Rollout & Ship-Level Compliance RPCs
-- ---------------------------------------------------------------------------

create function api.retroactive_requirement_preview_fleet(
  p_req_id uuid
)
returns table (
  ship_id uuid,
  imo_number text,
  ship_name text,
  flag_code varchar(3),
  type_iacs varchar(2),
  gross_tonnage decimal(9, 2),
  keel_laid_date date,
  match_reason text,
  computed_due_date date,
  due_survey_catalog_code varchar(20),
  already_assigned boolean,
  current_applicability_status text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
begin
  if v_role not in ('int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  if not exists (select 1 from core.retroactive_requirement where id = p_req_id) then
    raise exception 'retroactive_requirement_not_found' using errcode = 'P0002';
  end if;

  return query
  select
    s.id as ship_id,
    s.imo_number,
    s.name as ship_name,
    s.flag_code,
    private.ship_primary_type_iacs(s.id) as type_iacs,
    s.gross_tonnage,
    s.keel_laid_date,
    ev.reason as match_reason,
    dd.computed_due_date,
    sac.code as due_survey_catalog_code,
    (srr.id is not null) as already_assigned,
    srr.applicability_status as current_applicability_status
  from fleet.ship s
  cross join lateral private.eval_retroactive_requirement_for_ship(s.id, p_req_id) ev
  left join lateral private.compute_retroactive_due_date(s.id, p_req_id) dd on true
  left join fleet.survey_audit sa on sa.id = dd.due_survey_audit_id
  left join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
  left join fleet.ship_retroactive_requirement srr
    on srr.ship_id = s.id and srr.retroactive_requirement_id = p_req_id
  where s.is_active is true
    and ev.is_applicable is true
  order by dd.computed_due_date asc nulls last, s.name asc;
end;
$$;

create function api.retroactive_requirement_rollout(
  p_req_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_req core.retroactive_requirement;
  v_ship_id uuid;
  v_res text;
  v_created int := 0;
  v_updated int := 0;
  v_superseded int := 0;
  v_skipped int := 0;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden: fleet rollout requires compliance, manager, or sysadmin role'
      using errcode = '42501';
  end if;

  select * into v_req from core.retroactive_requirement where id = p_req_id;
  if not found then
    raise exception 'retroactive_requirement_not_found' using errcode = 'P0002';
  end if;
  if v_req.status <> 'published' then
    raise exception 'only published retroactive requirements can be rolled out (status=%)', v_req.status
      using errcode = '22023';
  end if;

  for v_ship_id in
    select id from fleet.ship where is_active is true order by id
  loop
    v_res := private.sync_ship_retroactive_requirement(v_ship_id, p_req_id, v_uid);
    if v_res = 'created' then v_created := v_created + 1;
    elsif v_res = 'updated' then v_updated := v_updated + 1;
    elsif v_res = 'superseded' then v_superseded := v_superseded + 1;
    elsif v_res = 'skipped' then v_skipped := v_skipped + 1;
    end if;
  end loop;

  perform private.emit_event(
    'core.retroactive_requirement.rolled_out', 'success', 'retroactive_requirement', p_req_id, null,
    format('Rolled out %s to fleet (created=%s, updated=%s, superseded=%s, skipped=%s)',
           v_req.code, v_created, v_updated, v_superseded, v_skipped),
    jsonb_build_object(
      'code', v_req.code,
      'created', v_created,
      'updated', v_updated,
      'superseded', v_superseded,
      'skipped', v_skipped
    )
  );

  return jsonb_build_object(
    'retroactive_requirement_id', p_req_id,
    'code', v_req.code,
    'created', v_created,
    'updated', v_updated,
    'superseded', v_superseded,
    'skipped', v_skipped
  );
end;
$$;

create function api.ship_retroactive_requirements_sync(
  p_ship_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_summary jsonb;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_coordinator', 'int_surveyor', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  if not exists (select 1 from fleet.ship where id = p_ship_id) then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  v_summary := private.sync_ship_all_retroactive_requirements(p_ship_id, v_uid);

  perform private.emit_event(
    'fleet.ship.retroactive_requirements_synced', 'success', 'ship', p_ship_id, null,
    'Re-evaluated published retroactive requirements for ship',
    v_summary
  );

  return v_summary;
end;
$$;

create function api.ship_retroactive_requirement_set_status(
  p_ship_req_id uuid,
  p_status text,
  p_reason text,
  p_exemption_document_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row fleet.ship_retroactive_requirement;
  v_req core.retroactive_requirement;
  v_reason text := trim(coalesce(p_reason, ''));
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_surveyor', 'int_sysadmin') then
    raise exception 'forbidden: updating ship retroactive requirement status requires compliance, manager, surveyor, or sysadmin role'
      using errcode = '42501';
  end if;

  if p_status not in ('applicable', 'not_applicable_verified', 'exempted') then
    raise exception 'p_status must be applicable, not_applicable_verified, or exempted' using errcode = '22023';
  end if;

  if length(v_reason) < 5 then
    raise exception 'reason must be at least 5 characters' using errcode = '22023';
  end if;

  select * into v_row from fleet.ship_retroactive_requirement where id = p_ship_req_id for update;
  if not found then
    raise exception 'ship_retroactive_requirement_not_found' using errcode = 'P0002';
  end if;

  select * into v_req from core.retroactive_requirement where id = v_row.retroactive_requirement_id;

  if p_exemption_document_id is not null then
    perform private.assert_clean_source_document(p_exemption_document_id);
  end if;

  if p_status in ('not_applicable_verified', 'exempted') then
    if v_row.finding_comment_id is not null then
      update fleet.finding_comment
         set status = 'X',
             is_active = false,
             flag_concurrence_doc_id = coalesce(p_exemption_document_id, flag_concurrence_doc_id),
             updated_by = v_uid,
             updated_at = now(),
             row_version = row_version + 1
       where id = v_row.finding_comment_id
         and status <> 'C';
    end if;

    update fleet.ship_retroactive_requirement
       set applicability_status = p_status,
           exclusion_reason = v_reason,
           exemption_document_id = coalesce(p_exemption_document_id, exemption_document_id),
           evaluated_at = now(),
           evaluated_by = v_uid,
           updated_by = v_uid,
           updated_at = now(),
           row_version = row_version + 1
     where id = p_ship_req_id;
  else
    -- Restore to applicable
    update fleet.ship_retroactive_requirement
       set applicability_status = 'superseded',
           exclusion_reason = null,
           updated_by = v_uid,
           updated_at = now(),
           row_version = row_version + 1
     where id = p_ship_req_id;
    perform private.sync_ship_retroactive_requirement(v_row.ship_id, v_row.retroactive_requirement_id, v_uid);
  end if;

  perform private.emit_event(
    'fleet.ship_retroactive_requirement.status_changed', 'success', 'ship_retroactive_requirement', p_ship_req_id, null,
    v_reason,
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'requirement_code', v_req.code,
      'new_status', p_status,
      'exemption_document_id', p_exemption_document_id
    )
  );

  return p_ship_req_id;
end;
$$;

grant execute on function api.retroactive_requirement_save(
  uuid, text, text, text, text, text, text, text, text, text, date, text, integer, date, date, boolean, text, text[], jsonb
) to int_compliance, int_manager, int_sysadmin;

grant execute on function api.retroactive_requirement_publish(uuid, text)
  to int_compliance, int_manager, int_sysadmin;

grant execute on function api.retroactive_requirement_withdraw(uuid, text, text)
  to int_compliance, int_manager, int_sysadmin;

grant execute on function api.retroactive_requirement_preview_fleet(uuid)
  to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

grant execute on function api.retroactive_requirement_rollout(uuid)
  to int_compliance, int_manager, int_sysadmin;

grant execute on function api.ship_retroactive_requirements_sync(uuid)
  to int_compliance, int_manager, int_coordinator, int_surveyor, int_sysadmin;

grant execute on function api.ship_retroactive_requirement_set_status(uuid, text, text, uuid)
  to int_compliance, int_manager, int_surveyor, int_sysadmin;

revoke all on function api.retroactive_requirement_save(
  uuid, text, text, text, text, text, text, text, text, text, date, text, integer, date, date, boolean, text, text[], jsonb
) from public;
revoke all on function api.retroactive_requirement_publish(uuid, text) from public;
revoke all on function api.retroactive_requirement_withdraw(uuid, text, text) from public;
revoke all on function api.retroactive_requirement_preview_fleet(uuid) from public;
revoke all on function api.retroactive_requirement_rollout(uuid) from public;
revoke all on function api.ship_retroactive_requirements_sync(uuid) from public;
revoke all on function api.ship_retroactive_requirement_set_status(uuid, text, text, uuid) from public;
