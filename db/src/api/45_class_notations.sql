-- ADR-0037: Class Notation Catalogue, Lifecycle, Preview, Admin & Transfer APIs

-- ---------------------------------------------------------------------------
-- 1. Catalogue & Reference Views
-- ---------------------------------------------------------------------------

create view api.notation_groups
with (security_invoker = true)
as
select
  ng.id,
  ng.group_code,
  ng.group_name,
  ng.description,
  ng.display_order,
  ng.separator_before,
  ng.separator_within,
  ng.min_notations,
  ng.max_notations,
  ng.is_mandatory,
  ng.allows_multiple,
  ng.is_prefix,
  ng.is_active,
  ng.created_at
from core.notation_group ng
order by ng.display_order, ng.id;

create view api.notation_group_renderings
with (security_invoker = true)
as
select
  ngr.id,
  ngr.group_id,
  ng.group_code,
  ng.group_name,
  ngr.separator_before,
  ngr.separator_within,
  ngr.prefix,
  ngr.suffix,
  ngr.display_order,
  ngr.is_active
from core.notation_group_rendering ngr
join core.notation_group ng on ng.id = ngr.group_id
order by ngr.display_order, ngr.id;

create view api.class_notations
with (security_invoker = true)
as
select
  cn.id,
  cn.group_id,
  ng.group_code,
  ng.group_name,
  ng.display_order as group_display_order,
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
  cn.supports_construction_mark,
  cn.effective_from,
  cn.superseded_date,
  cn.superseded_by,
  sup.notation_code as superseded_by_code,
  cn.is_active,
  cn.display_order,
  cn.row_version,
  cn.created_at,
  cn.updated_at,
  coalesce((
    select array_agg(st.vessel_type_code order by st.vessel_type_code)
      from core.class_notation_ship_type st
     where st.notation_id = cn.id
  ), '{}'::varchar[]) as ship_type_codes,
  (
    select count(*)::int
      from core.class_notation_parameter p
     where p.notation_id = cn.id
  ) as parameter_count,
  (
    select count(*)::int
      from core.class_notation_survey_requirement sr
     where sr.notation_id = cn.id
       and sr.is_active is true
  ) as survey_requirement_count
from core.class_notation cn
join core.notation_group ng on ng.id = cn.group_id
left join core.class_notation sup on sup.id = cn.superseded_by;

create view api.class_notation_parameters
with (security_invoker = true)
as
select
  p.id,
  p.notation_id,
  p.param_key,
  p.label,
  p.data_type::text as data_type,
  p.unit,
  p.allowed_values,
  p.min_value,
  p.max_value,
  p.regex_pattern,
  p.is_required,
  p.default_value,
  p.display_order
from core.class_notation_parameter p
order by p.notation_id, p.display_order, p.id;

create view api.class_notation_ship_types
with (security_invoker = true)
as
select
  st.notation_id,
  st.vessel_type_code,
  vt.name as vessel_type_name
from core.class_notation_ship_type st
join core.vessel_type_mms vt on vt.code = st.vessel_type_code
order by st.notation_id, st.vessel_type_code;

create view api.class_notation_survey_requirements
with (security_invoker = true)
as
select
  sr.id,
  sr.notation_id,
  sr.survey_catalog_id,
  sac.code as survey_catalog_code,
  sac.name as survey_catalog_name,
  sr.is_prerequisite_for_assignment,
  sr.period_months,
  sr.remarks,
  sr.is_active
from core.class_notation_survey_requirement sr
join core.survey_audit_catalog sac on sac.id = sr.survey_catalog_id
order by sr.notation_id, sac.code;

create view api.notation_compatibilities
with (security_invoker = true)
as
select
  nc.id,
  nc.notation_id,
  cn1.notation_code,
  cn1.notation_name,
  nc.related_notation_id,
  cn2.notation_code as related_notation_code,
  cn2.notation_name as related_notation_name,
  nc.compatibility_type::text as compatibility_type,
  nc.description,
  nc.is_active
from core.notation_compatibility nc
join core.class_notation cn1 on cn1.id = nc.notation_id
join core.class_notation cn2 on cn2.id = nc.related_notation_id
order by cn1.notation_code, nc.compatibility_type, cn2.notation_code;

create view api.notation_status_reasons
with (security_invoker = true)
as
select
  r.code,
  r.applies_to,
  r.label,
  r.description,
  r.is_active,
  r.display_order
from core.notation_status_reason r
order by r.applies_to, r.display_order, r.code;

-- Full notation event log for internal staff (includes internal_note)
create view api.ship_class_notation_events
with (security_invoker = true)
as
select
  e.id,
  e.ship_class_notation_id,
  e.ship_id,
  cn.notation_code,
  cn.notation_name,
  e.event_type,
  e.from_status,
  e.to_status,
  e.effective_date,
  e.reason_code,
  r.label as reason_label,
  e.reason_text,
  e.internal_note,
  e.parameter_values_before,
  e.parameter_values_after,
  e.approval_reference,
  e.survey_request_id,
  e.job_id,
  e.finding_id,
  e.actor_id,
  u.display_name as actor_name,
  e.occurred_at
from fleet.ship_class_notation_event e
join fleet.ship_class_notation scn on scn.id = e.ship_class_notation_id
join core.class_notation cn on cn.id = scn.notation_id
left join core.notation_status_reason r on r.code = e.reason_code
left join iam.app_user u on u.id = e.actor_id;

-- Phase 4: Suspension candidates worklist (active notations with overdue linked
-- periodic surveys or overdue Conditions of Class on the vessel).
create view api.notation_suspension_candidates
with (security_invoker = true)
as
select
  scn.id as ship_class_notation_id,
  scn.ship_id,
  s.name as ship_name,
  s.imo_number,
  s.responsible_office_unit_id,
  cn.id as notation_id,
  cn.notation_code,
  cn.notation_name,
  private.render_notation_token(
    cn.notation_code,
    cn.notation_symbol,
    cn.is_parameterized,
    cn.parameter_template,
    scn.parameter_values,
    scn.construction_mark
  ) as resolved_notation,
  'overdue_survey'::text as trigger_kind,
  sa.id as source_id,
  sa.description::text as reference_label,
  coalesce(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) as due_date,
  (current_date - coalesce(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date))::int as overdue_days
from fleet.ship_class_notation scn
join fleet.ship s on s.id = scn.ship_id
join core.class_notation cn on cn.id = scn.notation_id
join fleet.survey_audit sa
  on sa.ship_class_notation_id = scn.id
 and sa.is_active is true
 and sa.satisfied_by_survey_audit_id is null
 and (
   sa.schedule_status = 'O'
   or coalesce(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) < current_date
 )
where scn.status = 'active'
union all
select
  scn.id as ship_class_notation_id,
  scn.ship_id,
  s.name as ship_name,
  s.imo_number,
  s.responsible_office_unit_id,
  cn.id as notation_id,
  cn.notation_code,
  cn.notation_name,
  private.render_notation_token(
    cn.notation_code,
    cn.notation_symbol,
    cn.is_parameterized,
    cn.parameter_template,
    scn.parameter_values,
    scn.construction_mark
  ) as resolved_notation,
  'overdue_condition_of_class'::text as trigger_kind,
  fc.id as source_id,
  fc.subject::text as reference_label,
  coalesce(fc.postponed_due_date, fc.due_date) as due_date,
  (current_date - coalesce(fc.postponed_due_date, fc.due_date))::int as overdue_days
from fleet.ship_class_notation scn
join fleet.ship s on s.id = scn.ship_id
join core.class_notation cn on cn.id = scn.notation_id
join fleet.finding_comment fc
  on fc.ship_id = scn.ship_id
 and fc.is_active is true
 and fc.finding_type = 'C'
 and (fc.status = 'A' or fc.status = 'O')
 and coalesce(fc.postponed_due_date, fc.due_date) < current_date
where scn.status = 'active';

grant select on
  api.notation_groups,
  api.notation_group_renderings,
  api.class_notations,
  api.class_notation_parameters,
  api.class_notation_ship_types,
  api.class_notation_survey_requirements,
  api.notation_compatibilities,
  api.notation_status_reasons
to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on
  api.ship_class_notation_events,
  api.notation_suspension_candidates
to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- ---------------------------------------------------------------------------
-- 2. Ship Notation Lifecycle RPCs
-- ---------------------------------------------------------------------------

create function api.ship_notation_request(
  p_ship_id uuid,
  p_notation_id integer,
  p_parameter_values jsonb default null,
  p_effective_date date default null,
  p_expiry_date date default null,
  p_display_order integer default 0,
  p_survey_request_id uuid default null,
  p_remarks text default null,
  p_construction_mark text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.uid();
  v_ship record;
  v_norm_params jsonb;
  v_id uuid;
  v_not record;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('fleet.ship.notation.request');

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if p_survey_request_id is not null and not exists (
    select 1 from survey.survey_request sr where sr.id = p_survey_request_id and sr.ship_id = p_ship_id
  ) then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;

  if exists (
    select 1
      from fleet.ship_class_notation scn
     where scn.ship_id = p_ship_id
       and scn.notation_id = p_notation_id
       and scn.is_current is true
  ) then
    raise exception 'notation_already_current_on_ship' using errcode = '23505';
  end if;

  v_norm_params := private.validate_notation_parameters(p_notation_id, p_parameter_values);
  perform private.validate_ship_notation_addition(p_ship_id, p_notation_id, null, false);

  select cn.notation_code, cn.supports_construction_mark
    into v_not
    from core.class_notation cn
   where cn.id = p_notation_id;

  if nullif(btrim(coalesce(p_construction_mark, '')), '') is not null
     and not coalesce(v_not.supports_construction_mark, false) then
    raise exception 'notation_does_not_support_construction_mark' using errcode = '22023';
  end if;

  insert into fleet.ship_class_notation (
    ship_id,
    notation_id,
    status,
    display_order,
    effective_date,
    expiry_date,
    parameter_values,
    construction_mark,
    survey_request_id,
    remarks,
    is_current
  ) values (
    p_ship_id,
    p_notation_id,
    'requested',
    coalesce(p_display_order, 0),
    p_effective_date,
    p_expiry_date,
    v_norm_params,
    nullif(btrim(coalesce(p_construction_mark, '')), ''),
    p_survey_request_id,
    nullif(btrim(coalesce(p_remarks, '')), ''),
    true
  )
  returning id into v_id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    parameter_values_after,
    survey_request_id,
    internal_note,
    actor_id
  ) values (
    v_id,
    p_ship_id,
    'requested',
    null,
    'requested',
    coalesce(p_effective_date, current_date),
    v_norm_params,
    p_survey_request_id,
    nullif(btrim(coalesce(p_remarks, '')), ''),
    v_uid
  );

  perform private.emit_event(
    'fleet.ship_notation.requested',
    'success',
    'ship_class_notation',
    v_id,
    v_ship.responsible_office_unit_id,
    null,
    jsonb_build_object(
      'ship_id', p_ship_id,
      'imo_number', v_ship.imo_number,
      'notation_id', p_notation_id,
      'notation_code', v_not.notation_code,
      'parameter_values', v_norm_params
    )
  );

  return v_id;
end;
$$;

create function api.ship_notation_assign(
  p_ship_class_notation_id uuid,
  p_expected_row_version integer,
  p_assigned_date date default current_date,
  p_effective_date date default current_date,
  p_approval_reference text default null,
  p_job_id uuid default null,
  p_remarks text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.ship_notation_suspend(
  p_ship_class_notation_id uuid,
  p_expected_row_version integer,
  p_reason_code text,
  p_reason_text text default null,
  p_effective_date date default current_date,
  p_finding_id uuid default null,
  p_internal_note text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.uid();
  v_row record;
  v_ship record;
  v_not record;
  v_eff date := coalesce(p_effective_date, current_date);
begin
  perform private.assert_role_in(array['int_surveyor', 'int_manager', 'int_compliance']);
  perform private.assert_authority('fleet.ship.notation.suspend');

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

  if v_row.status <> 'active' then
    raise exception 'invalid_notation_transition' using errcode = '22023';
  end if;

  if not exists (
    select 1 from core.notation_status_reason r
     where r.code = p_reason_code and r.applies_to = 'suspend' and r.is_active is true
  ) then
    raise exception 'invalid_reason_code' using errcode = '22023';
  end if;

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = v_row.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  select cn.notation_code
    into v_not
    from core.class_notation cn
   where cn.id = v_row.notation_id;

  update fleet.ship_class_notation
     set status = 'suspended',
         effective_date = v_eff,
         is_current = true
   where id = v_row.id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    reason_code,
    reason_text,
    internal_note,
    finding_id,
    actor_id
  ) values (
    v_row.id,
    v_row.ship_id,
    'suspended',
    'active',
    'suspended',
    v_eff,
    p_reason_code,
    nullif(btrim(coalesce(p_reason_text, '')), ''),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    p_finding_id,
    v_uid
  );

  perform private.flag_class_certificates_reissue(v_row.ship_id);

  perform private.emit_event(
    'fleet.ship_notation.suspended',
    'success',
    'ship_class_notation',
    v_row.id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(coalesce(p_reason_text, '')), ''), p_reason_code),
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'imo_number', v_ship.imo_number,
      'notation_code', v_not.notation_code,
      'reason_code', p_reason_code,
      'effective_date', v_eff
    )
  );
end;
$$;

create function api.ship_notation_reinstate(
  p_ship_class_notation_id uuid,
  p_expected_row_version integer,
  p_reason_code text,
  p_reason_text text default null,
  p_effective_date date default current_date,
  p_approval_reference text default null,
  p_job_id uuid default null,
  p_internal_note text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.uid();
  v_row record;
  v_ship record;
  v_not record;
  v_eff date := coalesce(p_effective_date, current_date);
begin
  perform private.assert_role_in(array['int_surveyor', 'int_manager']);
  perform private.assert_authority('fleet.ship.notation.reinstate');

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

  if v_row.status <> 'suspended' then
    raise exception 'invalid_notation_transition' using errcode = '22023';
  end if;

  if not exists (
    select 1 from core.notation_status_reason r
     where r.code = p_reason_code and r.applies_to = 'reinstate' and r.is_active is true
  ) then
    raise exception 'invalid_reason_code' using errcode = '22023';
  end if;

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = v_row.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  perform private.validate_ship_notation_addition(v_row.ship_id, v_row.notation_id, v_row.id, true);

  select cn.notation_code
    into v_not
    from core.class_notation cn
   where cn.id = v_row.notation_id;

  update fleet.ship_class_notation
     set status = 'active',
         effective_date = v_eff,
         approval_reference = coalesce(nullif(btrim(coalesce(p_approval_reference, '')), ''), approval_reference),
         job_id = coalesce(p_job_id, job_id),
         is_current = true
   where id = v_row.id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    reason_code,
    reason_text,
    internal_note,
    approval_reference,
    job_id,
    actor_id
  ) values (
    v_row.id,
    v_row.ship_id,
    'reinstated',
    'suspended',
    'active',
    v_eff,
    p_reason_code,
    nullif(btrim(coalesce(p_reason_text, '')), ''),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    nullif(btrim(coalesce(p_approval_reference, '')), ''),
    p_job_id,
    v_uid
  );

  perform private.flag_class_certificates_reissue(v_row.ship_id);

  perform private.emit_event(
    'fleet.ship_notation.reinstated',
    'success',
    'ship_class_notation',
    v_row.id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(coalesce(p_reason_text, '')), ''), p_reason_code),
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'imo_number', v_ship.imo_number,
      'notation_code', v_not.notation_code,
      'reason_code', p_reason_code,
      'effective_date', v_eff
    )
  );
end;
$$;

create function api.ship_notation_withdraw(
  p_ship_class_notation_id uuid,
  p_expected_row_version integer,
  p_reason_code text,
  p_reason_text text default null,
  p_effective_date date default current_date,
  p_internal_note text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.uid();
  v_row record;
  v_ship record;
  v_not record;
  v_dependent_code text;
  v_eff date := coalesce(p_effective_date, current_date);
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
  perform private.assert_authority('fleet.ship.notation.withdraw');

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

  if v_row.status not in ('active', 'suspended') then
    raise exception 'invalid_notation_transition' using errcode = '22023';
  end if;

  if not exists (
    select 1 from core.notation_status_reason r
     where r.code = p_reason_code and r.applies_to = 'withdraw' and r.is_active is true
  ) then
    raise exception 'invalid_reason_code' using errcode = '22023';
  end if;

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = v_row.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  -- Block withdrawal if another active notation on this ship requires this notation
  select cn_dep.notation_code
    into v_dependent_code
    from fleet.ship_class_notation scn_dep
    join core.notation_compatibility nc
      on nc.notation_id = scn_dep.notation_id
     and nc.related_notation_id = v_row.notation_id
     and nc.compatibility_type = 'requires'
     and nc.is_active is true
    join core.class_notation cn_dep on cn_dep.id = scn_dep.notation_id
   where scn_dep.ship_id = v_row.ship_id
     and scn_dep.status = 'active'
     and scn_dep.id <> v_row.id
   limit 1;

  if v_dependent_code is not null then
    raise exception 'notation_required_by_active_dependent:%', v_dependent_code using errcode = '22023';
  end if;

  select cn.notation_code
    into v_not
    from core.class_notation cn
   where cn.id = v_row.notation_id;

  update fleet.ship_class_notation
     set status = 'withdrawn',
         effective_date = v_eff,
         is_current = false
   where id = v_row.id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    reason_code,
    reason_text,
    internal_note,
    actor_id
  ) values (
    v_row.id,
    v_row.ship_id,
    'withdrawn',
    v_row.status,
    'withdrawn',
    v_eff,
    p_reason_code,
    nullif(btrim(coalesce(p_reason_text, '')), ''),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    v_uid
  );

  -- Phase 4: Deactivate linked periodic survey schedules & flag CL certificates
  update fleet.survey_audit
     set is_active = false
   where ship_class_notation_id = v_row.id
     and is_active is true;

  perform private.flag_class_certificates_reissue(v_row.ship_id);

  perform private.emit_event(
    'fleet.ship_notation.withdrawn',
    'success',
    'ship_class_notation',
    v_row.id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(coalesce(p_reason_text, '')), ''), p_reason_code),
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'imo_number', v_ship.imo_number,
      'notation_code', v_not.notation_code,
      'reason_code', p_reason_code,
      'effective_date', v_eff
    )
  );
end;
$$;

create function api.ship_notation_cancel(
  p_ship_class_notation_id uuid,
  p_expected_row_version integer,
  p_reason_code text,
  p_reason_text text default null,
  p_internal_note text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.uid();
  v_row record;
  v_ship record;
  v_not record;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('fleet.ship.notation.request');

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

  if not exists (
    select 1 from core.notation_status_reason r
     where r.code = p_reason_code and r.applies_to = 'cancel' and r.is_active is true
  ) then
    raise exception 'invalid_reason_code' using errcode = '22023';
  end if;

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = v_row.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  select cn.notation_code
    into v_not
    from core.class_notation cn
   where cn.id = v_row.notation_id;

  update fleet.ship_class_notation
     set status = 'cancelled',
         is_current = false
   where id = v_row.id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    reason_code,
    reason_text,
    internal_note,
    actor_id
  ) values (
    v_row.id,
    v_row.ship_id,
    'cancelled',
    'requested',
    'cancelled',
    current_date,
    p_reason_code,
    nullif(btrim(coalesce(p_reason_text, '')), ''),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    v_uid
  );

  perform private.emit_event(
    'fleet.ship_notation.cancelled',
    'success',
    'ship_class_notation',
    v_row.id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(coalesce(p_reason_text, '')), ''), p_reason_code),
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'imo_number', v_ship.imo_number,
      'notation_code', v_not.notation_code,
      'reason_code', p_reason_code
    )
  );
end;
$$;

create function api.ship_notation_amend_parameters(
  p_ship_class_notation_id uuid,
  p_expected_row_version integer,
  p_parameter_values jsonb,
  p_reason_code text,
  p_reason_text text default null,
  p_effective_date date default current_date,
  p_internal_note text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.uid();
  v_row record;
  v_ship record;
  v_not record;
  v_norm jsonb;
  v_eff date := coalesce(p_effective_date, current_date);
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

  if v_row.status not in ('requested', 'active', 'suspended') then
    raise exception 'invalid_notation_transition' using errcode = '22023';
  end if;

  if not exists (
    select 1 from core.notation_status_reason r
     where r.code = p_reason_code and r.applies_to = 'amend' and r.is_active is true
  ) then
    raise exception 'invalid_reason_code' using errcode = '22023';
  end if;

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = v_row.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  v_norm := private.validate_notation_parameters(v_row.notation_id, p_parameter_values);

  select cn.notation_code into v_not
    from core.class_notation cn
   where cn.id = v_row.notation_id;

  update fleet.ship_class_notation
     set parameter_values = v_norm
   where id = v_row.id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    reason_code,
    reason_text,
    internal_note,
    parameter_values_before,
    parameter_values_after,
    actor_id
  ) values (
    v_row.id,
    v_row.ship_id,
    'amended',
    v_row.status,
    v_row.status,
    v_eff,
    p_reason_code,
    nullif(btrim(coalesce(p_reason_text, '')), ''),
    nullif(btrim(coalesce(p_internal_note, '')), ''),
    v_row.parameter_values,
    v_norm,
    v_uid
  );

  if v_row.status = 'active' then
    perform private.flag_class_certificates_reissue(v_row.ship_id);
  end if;

  perform private.emit_event(
    'fleet.ship_notation.amended',
    'success',
    'ship_class_notation',
    v_row.id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(coalesce(p_reason_text, '')), ''), p_reason_code),
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'imo_number', v_ship.imo_number,
      'notation_code', v_not.notation_code,
      'parameter_values_before', v_row.parameter_values,
      'parameter_values_after', v_norm
    )
  );
end;
$$;

create function api.ship_notation_convert(
  p_ship_class_notation_id uuid,
  p_expected_row_version integer,
  p_target_notation_id integer,
  p_parameter_values jsonb default null,
  p_reason_code text default 'SUPERSEDED_BY_RULE',
  p_reason_text text default null,
  p_effective_date date default current_date,
  p_approval_reference text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.uid();
  v_row record;
  v_ship record;
  v_norm jsonb;
  v_new_id uuid;
  v_eff date := coalesce(p_effective_date, current_date);
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
  perform private.assert_authority('fleet.ship.notation.withdraw');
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

  if v_row.status not in ('active', 'suspended') then
    raise exception 'invalid_notation_transition' using errcode = '22023';
  end if;

  if v_row.notation_id = p_target_notation_id then
    raise exception 'cannot_convert_to_same_notation' using errcode = '22023';
  end if;

  if not exists (
    select 1 from core.notation_status_reason r
     where r.code = p_reason_code and r.applies_to = 'supersede' and r.is_active is true
  ) then
    raise exception 'invalid_reason_code' using errcode = '22023';
  end if;

  select s.id, s.responsible_office_unit_id, s.imo_number
    into v_ship
    from fleet.ship s
   where s.id = v_row.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  v_norm := private.validate_notation_parameters(p_target_notation_id, p_parameter_values);
  perform private.validate_ship_notation_addition(v_row.ship_id, p_target_notation_id, v_row.id, true);

  -- Withdraw old notation
  update fleet.ship_class_notation
     set status = 'withdrawn',
         effective_date = v_eff,
         is_current = false
   where id = v_row.id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    reason_code,
    reason_text,
    actor_id
  ) values (
    v_row.id,
    v_row.ship_id,
    'superseded',
    v_row.status,
    'withdrawn',
    v_eff,
    p_reason_code,
    nullif(btrim(coalesce(p_reason_text, '')), ''),
    v_uid
  );

  update fleet.survey_audit
     set is_active = false
   where ship_class_notation_id = v_row.id
     and is_active is true;

  -- Create and activate target notation
  insert into fleet.ship_class_notation (
    ship_id,
    notation_id,
    status,
    display_order,
    assigned_date,
    effective_date,
    parameter_values,
    approved_by,
    approval_reference,
    is_current
  ) values (
    v_row.ship_id,
    p_target_notation_id,
    'active',
    v_row.display_order,
    v_eff,
    v_eff,
    v_norm,
    v_uid,
    nullif(btrim(coalesce(p_approval_reference, '')), ''),
    true
  )
  returning id into v_new_id;

  insert into fleet.ship_class_notation_event (
    ship_class_notation_id,
    ship_id,
    event_type,
    from_status,
    to_status,
    effective_date,
    reason_code,
    reason_text,
    parameter_values_after,
    approval_reference,
    actor_id
  ) values (
    v_new_id,
    v_row.ship_id,
    'assigned',
    null,
    'active',
    v_eff,
    p_reason_code,
    nullif(btrim(coalesce(p_reason_text, '')), ''),
    v_norm,
    nullif(btrim(coalesce(p_approval_reference, '')), ''),
    v_uid
  );

  perform private.sync_notation_survey_schedules(v_new_id, v_row.ship_id, p_target_notation_id, v_eff);
  perform private.flag_class_certificates_reissue(v_row.ship_id);

  perform private.emit_event(
    'fleet.ship_notation.converted',
    'success',
    'ship_class_notation',
    v_new_id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(coalesce(p_reason_text, '')), ''), p_reason_code),
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'imo_number', v_ship.imo_number,
      'old_ship_class_notation_id', v_row.id,
      'new_ship_class_notation_id', v_new_id,
      'target_notation_id', p_target_notation_id,
      'reason_code', p_reason_code
    )
  );

  return v_new_id;
end;
$$;

-- Preview composed class string with a hypothetical addition or removal
create function api.ship_notation_preview_string(
  p_ship_id uuid,
  p_add_notation_id integer default null,
  p_add_parameter_values jsonb default null,
  p_remove_ship_notation_id uuid default null,
  p_add_construction_mark text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_current text;
  v_preview text := '';
  v_first boolean := true;
  v_grp record;
  v_chunk text;
begin
  if not exists (select 1 from fleet.ship s where s.id = p_ship_id) then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  if private.active_role() = 'ext_user' then
    if not private.ext_can_read_ship(p_ship_id) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  end if;

  v_current := private.compose_ship_class_string(p_ship_id);

  for v_grp in
    with combined as (
      select
        cn.id as notation_id,
        cn.group_id,
        cn.notation_code,
        cn.notation_symbol,
        cn.is_parameterized,
        cn.parameter_template,
        scn.parameter_values,
        scn.construction_mark,
        scn.display_order as scn_order,
        cn.display_order as cn_order
      from fleet.ship_class_notation scn
      join core.class_notation cn on cn.id = scn.notation_id
      where scn.ship_id = p_ship_id
        and scn.status = 'active'
        and (p_remove_ship_notation_id is null or scn.id <> p_remove_ship_notation_id)
      union all
      select
        cn.id as notation_id,
        cn.group_id,
        cn.notation_code,
        cn.notation_symbol,
        cn.is_parameterized,
        cn.parameter_template,
        p_add_parameter_values as parameter_values,
        p_add_construction_mark as construction_mark,
        0 as scn_order,
        cn.display_order as cn_order
      from core.class_notation cn
      where p_add_notation_id is not null
        and cn.id = p_add_notation_id
    )
    select
      ng.id as group_id,
      coalesce(ngr.display_order, ng.display_order) as grp_order,
      coalesce(ngr.separator_before, ng.separator_before, ' ') as sep_before,
      coalesce(ngr.separator_within, ng.separator_within, ', ') as sep_within,
      coalesce(ngr.prefix, '') as grp_prefix,
      coalesce(ngr.suffix, '') as grp_suffix,
      string_agg(
        private.render_notation_token(
          c.notation_code,
          c.notation_symbol,
          c.is_parameterized,
          c.parameter_template,
          c.parameter_values,
          c.construction_mark
        ),
        coalesce(ngr.separator_within, ng.separator_within, ', ')
        order by c.scn_order, c.cn_order, c.notation_code
      ) as tokens
    from combined c
    join core.notation_group ng on ng.id = c.group_id
    left join core.notation_group_rendering ngr
      on ngr.group_id = ng.id
     and ngr.is_active is true
    group by
      ng.id,
      ng.display_order,
      ng.separator_before,
      ng.separator_within,
      ngr.display_order,
      ngr.separator_before,
      ngr.separator_within,
      ngr.prefix,
      ngr.suffix
    order by coalesce(ngr.display_order, ng.display_order), ng.id
  loop
    v_chunk := v_grp.grp_prefix || v_grp.tokens || v_grp.grp_suffix;
    if v_first then
      v_preview := v_chunk;
      v_first := false;
    else
      v_preview := v_preview || v_grp.sep_before || v_chunk;
    end if;
  end loop;

  return jsonb_build_object(
    'currentString', v_current,
    'previewString', nullif(btrim(v_preview), ''),
    'advisories', private.ship_notation_advisories(p_ship_id)
  );
end;
$$;

-- Phase 5: Transfer of Class (ToC) bulk notation request
create function api.ship_notation_bulk_transfer(
  p_ship_id uuid,
  p_items jsonb,
  p_survey_request_id uuid default null,
  p_remarks text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item jsonb;
  v_new_id uuid;
  v_ids uuid[] := '{}'::uuid[];
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'transfer_items_required' using errcode = '22023';
  end if;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_new_id := api.ship_notation_request(
      p_ship_id => p_ship_id,
      p_notation_id => (v_item ->> 'notation_id')::integer,
      p_parameter_values => v_item -> 'parameter_values',
      p_effective_date => coalesce((v_item ->> 'effective_date')::date, current_date),
      p_display_order => coalesce((v_item ->> 'display_order')::integer, 0),
      p_survey_request_id => p_survey_request_id,
      p_remarks => coalesce(v_item ->> 'remarks', p_remarks, 'Transfer of Class bulk request'),
      p_construction_mark => v_item ->> 'construction_mark'
    );
    v_ids := array_append(v_ids, v_new_id);
  end loop;

  return jsonb_build_object(
    'createdIds', to_jsonb(v_ids),
    'count', array_length(v_ids, 1)
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. Catalogue Admin RPCs (core.class_notation.manage)
-- ---------------------------------------------------------------------------

create function api.class_notation_upsert(
  p_id integer default null,
  p_expected_row_version integer default null,
  p_group_id integer default null,
  p_notation_code text default null,
  p_notation_symbol text default null,
  p_notation_name text default null,
  p_description text default null,
  p_is_parameterized boolean default false,
  p_parameter_template text default null,
  p_applicable_rules text default null,
  p_rule_reference text default null,
  p_rule_edition date default null,
  p_requires_design_review boolean default false,
  p_requires_assignment_survey boolean default true,
  p_effective_from date default null,
  p_superseded_date date default null,
  p_superseded_by integer default null,
  p_is_active boolean default true,
  p_display_order integer default 0,
  p_ship_type_codes text[] default null,
  p_supports_construction_mark boolean default false
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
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
      supports_construction_mark, effective_from, superseded_date, superseded_by,
      is_active, display_order
    ) values (
      p_group_id, v_code, nullif(btrim(coalesce(p_notation_symbol, '')), ''), v_name,
      nullif(btrim(coalesce(p_description, '')), ''), coalesce(p_is_parameterized, false),
      nullif(btrim(coalesce(p_parameter_template, '')), ''),
      nullif(btrim(coalesce(p_applicable_rules, '')), ''),
      nullif(btrim(coalesce(p_rule_reference, '')), ''), p_rule_edition,
      coalesce(p_requires_design_review, false), coalesce(p_requires_assignment_survey, true),
      coalesce(p_supports_construction_mark, false), p_effective_from, p_superseded_date, p_superseded_by,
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
           supports_construction_mark = coalesce(p_supports_construction_mark, false),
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

create function api.class_notation_delete(p_id integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_existing record;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');

  select id, notation_code into v_existing
    from core.class_notation
   where id = p_id
     for update;

  if not found then
    raise exception 'notation_not_found' using errcode = 'P0002';
  end if;

  if exists (select 1 from fleet.ship_class_notation where notation_id = p_id) then
    raise exception 'notation_in_use'
      using errcode = '23503',
            detail = 'Cannot delete class notation because it is referenced by one or more ship notation records.';
  end if;

  if exists (
    select 1 from core.notation_compatibility
     where notation_id = p_id or related_notation_id = p_id
  ) then
    raise exception 'notation_in_use'
      using errcode = '23503',
            detail = 'Cannot delete class notation because it is referenced by compatibility rules.';
  end if;

  if exists (select 1 from core.class_notation where superseded_by = p_id) then
    raise exception 'notation_in_use'
      using errcode = '23503',
            detail = 'Cannot delete class notation because another notation references it as superseding.';
  end if;

  delete from core.class_notation where id = p_id;

  perform private.emit_event(
    'core.class_notation.deleted',
    'success',
    'class_notation',
    null,
    null,
    null,
    jsonb_build_object(
      'notation_id', p_id,
      'notation_code', v_existing.notation_code
    )
  );
end;
$$;

create function api.class_notation_parameter_upsert(
  p_id integer default null,
  p_notation_id integer default null,
  p_param_key text default null,
  p_label text default null,
  p_data_type text default 'text',
  p_unit text default null,
  p_allowed_values text[] default null,
  p_min_value numeric default null,
  p_max_value numeric default null,
  p_regex_pattern text default null,
  p_is_required boolean default true,
  p_default_value text default null,
  p_display_order integer default 0
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id integer;
  v_key text := btrim(coalesce(p_param_key, ''));
  v_label text := btrim(coalesce(p_label, ''));
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');

  if v_key = '' or v_label = '' then
    raise exception 'parameter_key_and_label_required' using errcode = '22023';
  end if;

  if p_id is null then
    insert into core.class_notation_parameter (
      notation_id, param_key, label, data_type, unit, allowed_values,
      min_value, max_value, regex_pattern, is_required, default_value, display_order
    ) values (
      p_notation_id, v_key, v_label, p_data_type::core.data_type_enum,
      nullif(btrim(coalesce(p_unit, '')), ''), p_allowed_values,
      p_min_value, p_max_value, nullif(btrim(coalesce(p_regex_pattern, '')), ''),
      coalesce(p_is_required, true), nullif(btrim(coalesce(p_default_value, '')), ''),
      coalesce(p_display_order, 0)
    )
    returning id into v_id;
  else
    update core.class_notation_parameter
       set param_key = v_key,
           label = v_label,
           data_type = p_data_type::core.data_type_enum,
           unit = nullif(btrim(coalesce(p_unit, '')), ''),
           allowed_values = p_allowed_values,
           min_value = p_min_value,
           max_value = p_max_value,
           regex_pattern = nullif(btrim(coalesce(p_regex_pattern, '')), ''),
           is_required = coalesce(p_is_required, true),
           default_value = nullif(btrim(coalesce(p_default_value, '')), ''),
           display_order = coalesce(p_display_order, 0),
           updated_at = now()
     where id = p_id
     returning id into v_id;
  end if;

  return v_id;
end;
$$;

create function api.class_notation_parameter_delete(p_parameter_id integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');
  delete from core.class_notation_parameter where id = p_parameter_id;
end;
$$;

create function api.class_notation_survey_requirement_upsert(
  p_notation_id integer,
  p_survey_catalog_id integer,
  p_is_prerequisite_for_assignment boolean default false,
  p_period_months integer default null,
  p_remarks text default null,
  p_is_active boolean default true
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id integer;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');

  insert into core.class_notation_survey_requirement (
    notation_id, survey_catalog_id, is_prerequisite_for_assignment, period_months, remarks, is_active
  ) values (
    p_notation_id, p_survey_catalog_id, coalesce(p_is_prerequisite_for_assignment, false),
    p_period_months, nullif(btrim(coalesce(p_remarks, '')), ''), coalesce(p_is_active, true)
  )
  on conflict (notation_id, survey_catalog_id) do update
    set is_prerequisite_for_assignment = excluded.is_prerequisite_for_assignment,
        period_months = excluded.period_months,
        remarks = excluded.remarks,
        is_active = excluded.is_active,
        updated_at = now()
  returning id into v_id;

  return v_id;
end;
$$;

create function api.class_notation_survey_requirement_delete(p_id integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');
  delete from core.class_notation_survey_requirement where id = p_id;
end;
$$;

create function api.notation_compatibility_upsert(
  p_notation_id integer,
  p_related_notation_id integer,
  p_compatibility_type text,
  p_description text default null,
  p_is_active boolean default true
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id integer;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');

  if p_notation_id = p_related_notation_id then
    raise exception 'cannot_relate_notation_to_self' using errcode = '22023';
  end if;

  insert into core.notation_compatibility (
    notation_id, related_notation_id, compatibility_type, description, is_active
  ) values (
    p_notation_id, p_related_notation_id, p_compatibility_type::core.compatibility_type_enum,
    nullif(btrim(coalesce(p_description, '')), ''), coalesce(p_is_active, true)
  )
  on conflict (notation_id, related_notation_id, compatibility_type) do update
    set description = excluded.description,
        is_active = excluded.is_active,
        updated_at = now()
  returning id into v_id;

  return v_id;
end;
$$;

create function api.notation_compatibility_delete(p_id integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');
  delete from core.notation_compatibility where id = p_id;
end;
$$;

create function api.notation_group_rendering_upsert(
  p_group_id integer,
  p_separator_before text default null,
  p_separator_within text default null,
  p_prefix text default null,
  p_suffix text default null,
  p_display_order integer default 1,
  p_is_active boolean default true
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id integer;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');

  insert into core.notation_group_rendering (
    group_id, separator_before, separator_within, prefix, suffix, display_order, is_active
  ) values (
    p_group_id, p_separator_before, p_separator_within, p_prefix, p_suffix,
    coalesce(p_display_order, 1), coalesce(p_is_active, true)
  )
  on conflict (group_id) do update
    set separator_before = excluded.separator_before,
        separator_within = excluded.separator_within,
        prefix = excluded.prefix,
        suffix = excluded.suffix,
        display_order = excluded.display_order,
        is_active = excluded.is_active
  returning id into v_id;

  return v_id;
end;
$$;

create function api.notation_group_rendering_delete(p_id integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_existing record;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance', 'int_sysadmin']);
  perform private.assert_authority('core.class_notation.manage');

  select id, group_id into v_existing
    from core.notation_group_rendering
   where id = p_id
     for update;

  if not found then
    raise exception 'rendering_not_found' using errcode = 'P0002';
  end if;

  delete from core.notation_group_rendering where id = p_id;

  perform private.emit_event(
    'core.notation_group_rendering.deleted',
    'success',
    'notation_group_rendering',
    null,
    null,
    null,
    jsonb_build_object(
      'rendering_id', p_id,
      'group_id', v_existing.group_id
    )
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Function Grants & Revokes
-- ---------------------------------------------------------------------------

grant execute on function api.ship_notation_request(uuid, integer, jsonb, date, date, integer, uuid, text, text) to
  int_surveyor, int_coordinator, int_manager;
revoke execute on function api.ship_notation_request(uuid, integer, jsonb, date, date, integer, uuid, text, text) from public;

grant execute on function api.ship_notation_assign(uuid, integer, date, date, text, uuid, text) to
  int_surveyor, int_manager;
revoke execute on function api.ship_notation_assign(uuid, integer, date, date, text, uuid, text) from public;

grant execute on function api.ship_notation_suspend(uuid, integer, text, text, date, uuid, text) to
  int_surveyor, int_manager, int_compliance;
revoke execute on function api.ship_notation_suspend(uuid, integer, text, text, date, uuid, text) from public;

grant execute on function api.ship_notation_reinstate(uuid, integer, text, text, date, text, uuid, text) to
  int_surveyor, int_manager;
revoke execute on function api.ship_notation_reinstate(uuid, integer, text, text, date, text, uuid, text) from public;

grant execute on function api.ship_notation_withdraw(uuid, integer, text, text, date, text) to
  int_manager, int_compliance;
revoke execute on function api.ship_notation_withdraw(uuid, integer, text, text, date, text) from public;

grant execute on function api.ship_notation_cancel(uuid, integer, text, text, text) to
  int_surveyor, int_coordinator, int_manager;
revoke execute on function api.ship_notation_cancel(uuid, integer, text, text, text) from public;

grant execute on function api.ship_notation_amend_parameters(uuid, integer, jsonb, text, text, date, text) to
  int_surveyor, int_manager;
revoke execute on function api.ship_notation_amend_parameters(uuid, integer, jsonb, text, text, date, text) from public;

grant execute on function api.ship_notation_convert(uuid, integer, integer, jsonb, text, text, date, text) to
  int_manager, int_compliance;
revoke execute on function api.ship_notation_convert(uuid, integer, integer, jsonb, text, text, date, text) from public;

grant execute on function api.ship_notation_preview_string(uuid, integer, jsonb, uuid, text) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
revoke execute on function api.ship_notation_preview_string(uuid, integer, jsonb, uuid, text) from public;

grant execute on function api.ship_notation_bulk_transfer(uuid, jsonb, uuid, text) to
  int_surveyor, int_coordinator, int_manager;
revoke execute on function api.ship_notation_bulk_transfer(uuid, jsonb, uuid, text) from public;

grant execute on function api.class_notation_upsert(integer, integer, integer, text, text, text, text, boolean, text, text, text, date, boolean, boolean, date, date, integer, boolean, integer, text[], boolean) to
  int_manager, int_compliance, int_sysadmin;
revoke execute on function api.class_notation_upsert(integer, integer, integer, text, text, text, text, boolean, text, text, text, date, boolean, boolean, date, date, integer, boolean, integer, text[], boolean) from public;

grant execute on function api.class_notation_delete(integer) to
  int_manager, int_compliance, int_sysadmin;
revoke execute on function api.class_notation_delete(integer) from public;

grant execute on function api.class_notation_parameter_upsert(integer, integer, text, text, text, text, text[], numeric, numeric, text, boolean, text, integer) to
  int_manager, int_compliance, int_sysadmin;
revoke execute on function api.class_notation_parameter_upsert(integer, integer, text, text, text, text, text[], numeric, numeric, text, boolean, text, integer) from public;

grant execute on function api.class_notation_parameter_delete(integer) to
  int_manager, int_compliance, int_sysadmin;
revoke execute on function api.class_notation_parameter_delete(integer) from public;

grant execute on function api.class_notation_survey_requirement_upsert(integer, integer, boolean, integer, text, boolean) to
  int_manager, int_compliance, int_sysadmin;
revoke execute on function api.class_notation_survey_requirement_upsert(integer, integer, boolean, integer, text, boolean) from public;

grant execute on function api.class_notation_survey_requirement_delete(integer) to
  int_manager, int_compliance, int_sysadmin;
revoke execute on function api.class_notation_survey_requirement_delete(integer) from public;

grant execute on function api.notation_compatibility_upsert(integer, integer, text, text, boolean) to
  int_manager, int_compliance, int_sysadmin;
revoke execute on function api.notation_compatibility_upsert(integer, integer, text, text, boolean) from public;

grant execute on function api.notation_compatibility_delete(integer) to
  int_manager, int_compliance, int_sysadmin;
revoke execute on function api.notation_compatibility_delete(integer) from public;

grant execute on function api.notation_group_rendering_upsert(integer, text, text, text, text, integer, boolean) to
  int_manager, int_compliance, int_sysadmin;
revoke execute on function api.notation_group_rendering_upsert(integer, text, text, text, text, integer, boolean) from public;

grant execute on function api.notation_group_rendering_delete(integer) to
  int_manager, int_compliance, int_sysadmin;
revoke execute on function api.notation_group_rendering_delete(integer) from public;
