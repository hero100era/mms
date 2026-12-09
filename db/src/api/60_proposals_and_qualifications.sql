
-- H-13: HR review of position proposals. The proposal supplies the person and the
-- directory attributes; HR supplies (or accepts) the job title and organisation unit.
-- Confirmation goes through api.staff_position_set, so a confirmed proposal is
-- indistinguishable in the database from a position HR typed by hand.
create view api.position_proposals with (security_invoker = true) as
select p.id,
       p.user_id,
       u.display_name,
       u.email,
       p.status,
       p.job_title_code,
       t.label_en as job_title_label,
       p.unit_id,
       o.code as unit_code,
       o.name as unit_name,
       p.entra_job_title,
       p.entra_department,
       p.entra_office,
       p.source,
       p.proposed_at,
       p.decided_at,
       p.decided_by,
       p.decision_reason,
       p.staff_position_id,
       p.line_manager_id,
       lm.display_name as line_manager_name,
       p.entra_manager_oid,
       p.proposal_kind
  from iam.position_proposal p
  join iam.app_user u on u.id = p.user_id
  left join iam.job_title t on t.code = p.job_title_code
  left join core.org_unit o on o.id = p.unit_id
  left join iam.app_user lm on lm.id = p.line_manager_id;

create function api.position_proposal_confirm(
  p_id uuid,
  p_job_title_code text,
  p_unit_id uuid,
  p_line_manager_id uuid,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_proposal iam.position_proposal;
  v_title text;
  v_unit uuid;
  v_position_id uuid;
begin
  if private.caller_role() <> 'int_hr' then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  perform private.assert_not_break_glass('hr.position.set');

  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_proposal from iam.position_proposal where id = p_id for update;
  if not found then
    raise exception 'position_proposal_not_found';
  end if;
  if v_proposal.status <> 'pending' then
    raise exception 'position_proposal_already_decided' using errcode = '22023';
  end if;

  -- R6.3: Segregation of Duties - Creator/proposer cannot confirm own proposal, nor can user confirm their own position
  if (v_proposal.proposed_by is not null and v_proposal.proposed_by = private.uid())
     or v_proposal.user_id = private.uid() then
    raise exception 'cannot_confirm_own_proposal' using errcode = '42501';
  end if;

  v_title := coalesce(nullif(btrim(p_job_title_code), ''), v_proposal.job_title_code);
  v_unit := coalesce(p_unit_id, v_proposal.unit_id);
  if v_title is null or v_unit is null then
    raise exception 'position_proposal_incomplete' using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason);
  v_position_id := api.staff_position_set(
    v_proposal.user_id, v_title, v_unit, null, p_line_manager_id, now(), p_reason
  );

  perform private.assert_authority('hr.position.set');
  perform private.set_change_context(p_reason);

  update iam.position_proposal
     set status = 'confirmed',
         decided_at = now(),
         decided_by = private.uid(),
         decision_reason = p_reason,
         staff_position_id = v_position_id,
         job_title_code = v_title,
         unit_id = v_unit
   where id = p_id;

  perform private.emit_event(
    'iam.position.proposal_confirmed', 'success', 'staff_user', v_proposal.user_id, v_unit,
    p_reason, jsonb_build_object('proposal_id', p_id, 'position_id', v_position_id)
  );
  return v_position_id;
end;
$$;

create function api.position_proposal_reject(p_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_proposal iam.position_proposal;
  v_current_unit uuid;
begin
  perform private.assert_authority('hr.position.set');
  perform private.assert_not_break_glass('hr.position.set');

  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_proposal from iam.position_proposal where id = p_id for update;
  if not found then
    raise exception 'position_proposal_not_found';
  end if;
  if v_proposal.status <> 'pending' then
    raise exception 'position_proposal_already_decided' using errcode = '22023';
  end if;
  if v_proposal.user_id = private.uid() then
    raise exception 'cannot_reject_own_proposal' using errcode = '42501';
  end if;
  if v_proposal.unit_id is not null then
    perform private.assert_in_scope(v_proposal.unit_id);
  else
    select sp.unit_id into v_current_unit
      from iam.staff_position sp
     where sp.user_id = v_proposal.user_id
       and sp.valid @> now()
     limit 1;
    if v_current_unit is not null then
      perform private.assert_in_scope(v_current_unit);
    elsif not coalesce((select s.is_global from private.my_scope() s), false) then
      perform private.emit_event(
        'authz.denied.out_of_scope', 'denied', 'position_proposal', p_id, null, null,
        jsonb_build_object('role', private.caller_role(), 'reason', 'global_scope_required'));
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;

  perform private.set_change_context(p_reason);
  update iam.position_proposal
     set status = 'rejected',
         decided_at = now(),
         decided_by = private.uid(),
         decision_reason = p_reason
   where id = p_id;

  perform private.emit_event(
    'iam.position.proposal_rejected', 'success', 'staff_user', v_proposal.user_id, v_proposal.unit_id,
    p_reason, jsonb_build_object('proposal_id', p_id)
  );
end;
$$;

revoke all on function api.position_proposal_confirm(uuid, text, uuid, uuid, text) from public;

-- Card H-13: the page needs the two pickers next to the queue, and the HR login role has
-- no grant on iam directly, so both are exposed as read-only views here.
create view api.position_job_titles
with (security_invoker = true)
as
select t.code, t.label_en, t.label_zh, t.job_family, t.grade
  from iam.job_title t
 where t.active
 order by t.grade desc, t.code;

create view api.position_units
with (security_invoker = true)
as
select u.id, u.code, u.name, u.unit_type
  from core.org_unit u
 where u.active and not isempty(u.valid) and upper_inf(u.valid)
 order by u.code;

revoke all on function api.position_proposal_reject(uuid, text) from public;

grant execute on function api.position_proposal_confirm(uuid, text, uuid, uuid, text) to int_hr;
grant execute on function api.position_proposal_reject(uuid, text) to int_hr;
grant select on api.position_proposals to int_hr, int_sysadmin;
revoke all on api.position_job_titles from public;
grant select on api.position_job_titles to int_hr;
revoke all on api.position_units from public;
grant select on api.position_units to int_hr, int_sysadmin;

-- Card H-14: qual integration (competence and qualification APIs)
create view api.qualifications
with (security_invoker = true)
as
select
  q.code,
  q.name,
  coalesce(
    array_agg(qa.action_code order by qa.action_code) filter (where qa.action_code is not null),
    '{}'::text[]
  ) as action_codes,
  q.job_family,
  q.category,
  q.validity_months,
  q.monitoring_interval_months,
  q.min_practical_count,
  q.is_statutory,
  q.active,
  q.description,
  q.created_at,
  q.updated_at
from qual.qualification q
left join qual.qualification_action qa on qa.qualification_code = q.code
group by
  q.code, q.name, q.job_family, q.category, q.validity_months,
  q.monitoring_interval_months, q.min_practical_count, q.is_statutory,
  q.active, q.description, q.created_at, q.updated_at;

revoke all on api.qualifications from public;
grant select on api.qualifications to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create function api.my_qualifications()
returns table(
  qualification_code text,
  name text,
  action_codes text[],
  valid_from timestamptz,
  valid_until timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  select q.code,
         q.name,
         coalesce(
           array_agg(qa.action_code order by qa.action_code) filter (where qa.action_code is not null),
           '{}'::text[]
         ),
         lower(sq.valid),
         upper(sq.valid)
    from qual.staff_qualification sq
    join qual.qualification q on q.code = sq.qualification_code
    left join qual.qualification_action qa on qa.qualification_code = q.code
   where sq.user_id = private.uid()
     and sq.valid @> now()
     and sq.revoked_at is null
     and sq.status = 'active'
   group by q.code, q.name, sq.valid
   order by q.code;
$$;

revoke all on function api.my_qualifications() from public;
grant execute on function api.my_qualifications() to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create function api.staff_qualification_grant(
  p_user_id uuid,
  p_qualification_code text,
  p_valid_from timestamptz default now(),
  p_valid_until timestamptz default null,
  p_reason text default null,
  p_vessel_type_codes text[] default '{}'::text[],
  p_flag_codes text[] default '{}'::text[],
  p_enforce_prerequisites boolean default false,
  p_override_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_valid_from timestamptz := coalesce(p_valid_from, now());
  v_valid tstzrange;
  v_role text := private.caller_role();
  v_target_unit uuid;
  v_readiness jsonb;
  v_override_used boolean := false;
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.grant');

  if p_user_id = private.uid() then
    raise exception 'cannot_grant_self' using errcode = '42501';
  end if;

  if not exists (select 1 from iam.app_user where id = p_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = p_user_id
     and sp.valid @> now()
   limit 1;
  perform private.assert_in_scope(v_target_unit);

  if not exists (select 1 from qual.qualification where code = p_qualification_code) then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if p_valid_until is not null and p_valid_until <= v_valid_from then
    raise exception 'invalid_valid_range' using errcode = '22023';
  end if;

  if coalesce(p_enforce_prerequisites, false) then
    v_readiness := api.staff_qualification_readiness(p_user_id, p_qualification_code);
    if not coalesce((v_readiness->>'ready')::boolean, false) then
      if p_override_reason is not null and length(trim(p_override_reason)) >= 5 then
        if v_role <> 'int_compliance' then
          raise exception 'override_requires_compliance' using errcode = '42501';
        end if;
        v_override_used := true;
      else
        raise exception 'prerequisites_not_met' using errcode = '42501';
      end if;
    end if;
  end if;

  perform private.set_change_context(trim(p_reason));

  v_valid := tstzrange(v_valid_from, p_valid_until);

  insert into qual.staff_qualification (
    user_id, qualification_code, status, valid, vessel_type_codes, flag_codes, granted_by, grant_reason
  ) values (
    p_user_id,
    p_qualification_code,
    'active',
    v_valid,
    coalesce(p_vessel_type_codes, '{}'::text[]),
    coalesce(p_flag_codes, '{}'::text[]),
    private.uid(),
    trim(p_reason)
  ) returning id into v_id;

  perform private.emit_event(
    'qual.qualification.granted', 'success', 'staff_qualification', v_id, v_target_unit, trim(p_reason),
    jsonb_build_object(
      'user_id', p_user_id,
      'qualification_code', p_qualification_code,
      'valid_from', v_valid_from,
      'valid_until', p_valid_until,
      'prerequisite_override', v_override_used,
      'override_reason', case when v_override_used then trim(p_override_reason) else null end
    )
  );

  return v_id;
end;
$$;

revoke all on function api.staff_qualification_grant(uuid, text, timestamptz, timestamptz, text, text[], text[], boolean, text) from public;
grant execute on function api.staff_qualification_grant(uuid, text, timestamptz, timestamptz, text, text[], text[], boolean, text) to
  int_hr, int_compliance;

create function api.staff_qualification_revoke(
  p_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sq record;
  v_role text := private.caller_role();
  v_target_unit uuid;
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.revoke');

  select * into v_sq
    from qual.staff_qualification
   where id = p_id
     for update;

  if not found then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if v_sq.revoked_at is not null then
    raise exception 'already_revoked' using errcode = '22023';
  end if;

  if v_sq.user_id = private.uid() then
    raise exception 'cannot_revoke_self' using errcode = '42501';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_sq.user_id
     and sp.valid @> now()
   limit 1;
  if v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  elsif not coalesce((select s.is_global from private.my_scope() s), false) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_reason));

  update qual.staff_qualification
     set status = 'revoked',
         revoked_at = now(),
         revoked_by = private.uid(),
         revoke_reason = trim(p_reason),
         valid = case
           when isempty(valid) or lower(valid) >= now() then 'empty'::tstzrange
           else tstzrange(lower(valid), now(), '[)')
         end
   where id = p_id;

  perform private.emit_event(
    'qual.qualification.revoked', 'success', 'staff_qualification', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object(
      'user_id', v_sq.user_id,
      'qualification_code', v_sq.qualification_code,
      'revoked_at', now()
    )
  );
end;
$$;

revoke all on function api.staff_qualification_revoke(uuid, text) from public;
grant execute on function api.staff_qualification_revoke(uuid, text) to
  int_hr, int_compliance;

-- R6.2: Authority decision explanation for diagnostic and support tooling
create function api.explain_authority(
  p_action_code text,
  p_amount numeric default null,
  p_unit_id uuid default null,
  p_record_id uuid default null
)
returns table(
  allowed boolean,
  reason_code text,
  action_code text,
  rule_id uuid,
  details jsonb
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
begin
  if v_role not in (
    'int_compliance', 'int_manager', 'int_sysadmin', 'int_hr',
    'int_coordinator', 'int_surveyor', 'int_auditor', 'int_finance'
  ) then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  return query select * from private.explain_authority(p_action_code, p_amount, p_unit_id, p_record_id);
end;
$$;

revoke all on function api.explain_authority(text, numeric, uuid, uuid) from public;
grant execute on function api.explain_authority(text, numeric, uuid, uuid) to
  int_compliance, int_manager, int_sysadmin, int_hr, int_coordinator, int_surveyor, int_auditor, int_finance;



-- Phase 1 & 2 (RO Code / ADR-0030): Scoped staff qualifications view, suspend/reinstate RPCs,
-- and theoretical/refresher training catalog & verified training record APIs.

create view api.staff_qualifications
with (security_invoker = true)
as
select
  sq.id,
  sq.user_id,
  private.user_display_name(sq.user_id) as user_name,
  sq.qualification_code,
  q.name as qualification_name,
  q.category,
  q.job_family,
  q.is_statutory,
  sq.status,
  lower(sq.valid) as valid_from,
  upper(sq.valid) as valid_until,
  (sq.status = 'active' and sq.revoked_at is null and sq.valid @> now()) as is_currently_valid,
  sq.vessel_type_codes,
  sq.flag_codes,
  sq.granted_by,
  private.user_display_name(sq.granted_by) as granted_by_name,
  sq.grant_reason,
  sq.suspended_at,
  sq.suspended_by,
  private.user_display_name(sq.suspended_by) as suspended_by_name,
  sq.suspend_reason,
  sq.revoked_at,
  sq.revoked_by,
  private.user_display_name(sq.revoked_by) as revoked_by_name,
  sq.revoke_reason,
  sq.created_at,
  sq.updated_at
from qual.staff_qualification sq
join qual.qualification q on q.code = sq.qualification_code;

revoke all on api.staff_qualifications from public;
grant select on api.staff_qualifications to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create function api.staff_qualification_suspend(
  p_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sq record;
  v_role text := private.caller_role();
  v_target_unit uuid;
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.revoke');

  select * into v_sq
    from qual.staff_qualification
   where id = p_id
     for update;

  if not found then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if v_sq.revoked_at is not null or v_sq.status = 'revoked' then
    raise exception 'already_revoked' using errcode = '22023';
  end if;

  if v_sq.status = 'suspended' then
    raise exception 'already_suspended' using errcode = '22023';
  end if;

  if v_sq.user_id = private.uid() then
    raise exception 'cannot_suspend_self' using errcode = '42501';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_sq.user_id
     and sp.valid @> now()
   limit 1;
  if v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  elsif not coalesce((select s.is_global from private.my_scope() s), false) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_reason));

  update qual.staff_qualification
     set status = 'suspended',
         suspended_at = now(),
         suspended_by = private.uid(),
         suspend_reason = trim(p_reason)
   where id = p_id;

  perform private.emit_event(
    'qual.qualification.suspended', 'success', 'staff_qualification', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object(
      'user_id', v_sq.user_id,
      'qualification_code', v_sq.qualification_code,
      'suspended_at', now()
    )
  );
end;
$$;

revoke all on function api.staff_qualification_suspend(uuid, text) from public;
grant execute on function api.staff_qualification_suspend(uuid, text) to
  int_hr, int_compliance;

create function api.staff_qualification_reinstate(
  p_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sq record;
  v_role text := private.caller_role();
  v_target_unit uuid;
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.grant');

  select * into v_sq
    from qual.staff_qualification
   where id = p_id
     for update;

  if not found then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if v_sq.status <> 'suspended' or v_sq.revoked_at is not null then
    raise exception 'qualification_not_suspended' using errcode = '22023';
  end if;

  if v_sq.user_id = private.uid() then
    raise exception 'cannot_reinstate_self' using errcode = '42501';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_sq.user_id
     and sp.valid @> now()
   limit 1;
  if v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  elsif not coalesce((select s.is_global from private.my_scope() s), false) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_reason));

  update qual.staff_qualification
     set status = 'active',
         suspended_at = null,
         suspended_by = null,
         suspend_reason = null
   where id = p_id;

  perform private.emit_event(
    'qual.qualification.reinstated', 'success', 'staff_qualification', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object(
      'user_id', v_sq.user_id,
      'qualification_code', v_sq.qualification_code,
      'reinstated_at', now()
    )
  );
end;
$$;

revoke all on function api.staff_qualification_reinstate(uuid, text) from public;
grant execute on function api.staff_qualification_reinstate(uuid, text) to
  int_hr, int_compliance;

create view api.training_courses
with (security_invoker = true)
as
select
  c.id,
  c.code,
  c.title,
  c.training_kind,
  c.delivery_mode,
  c.duration_hours,
  c.passing_score,
  c.validity_months,
  c.description,
  c.active,
  coalesce(
    array_agg(qp.qualification_code order by qp.qualification_code) filter (where qp.qualification_code is not null),
    '{}'::text[]
  ) as prerequisite_for,
  c.created_at,
  c.updated_at
from qual.training_course c
left join qual.qualification_prerequisite qp on qp.course_id = c.id
group by
  c.id, c.code, c.title, c.training_kind, c.delivery_mode,
  c.duration_hours, c.passing_score, c.validity_months,
  c.description, c.active, c.created_at, c.updated_at;

revoke all on api.training_courses from public;
grant select on api.training_courses to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create view api.staff_training_records
with (security_invoker = true)
as
select
  r.id,
  r.user_id,
  private.user_display_name(r.user_id) as user_name,
  r.course_id,
  c.code as course_code,
  c.title as course_title,
  c.training_kind,
  c.delivery_mode,
  r.provider_name,
  r.instructor_name,
  r.completed_on,
  r.valid_until,
  r.duration_hours,
  r.exam_score,
  r.passed,
  r.certificate_ref,
  r.notes,
  r.status,
  r.verified_by,
  private.user_display_name(r.verified_by) as verified_by_name,
  r.verified_at,
  r.verify_reason,
  r.created_at,
  r.updated_at
from qual.staff_training_record r
join qual.training_course c on c.id = r.course_id;

revoke all on api.staff_training_records from public;
grant select on api.staff_training_records to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create function api.training_course_upsert(
  p_code text,
  p_title text,
  p_training_kind text,
  p_delivery_mode text default 'classroom',
  p_duration_hours numeric default 0,
  p_passing_score numeric default null,
  p_validity_months integer default null,
  p_description text default null,
  p_active boolean default true
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_title text := btrim(coalesce(p_title, ''));
  v_id uuid;
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if length(v_code) < 2 or length(v_title) < 3 then
    raise exception 'invalid_training_course' using errcode = '22023';
  end if;

  if p_training_kind not in ('theoretical', 'refresher', 'flag_briefing', 'regulatory_update') then
    raise exception 'invalid_training_kind' using errcode = '22023';
  end if;

  if p_delivery_mode not in ('classroom', 'elearning', 'external', 'blended') then
    raise exception 'invalid_delivery_mode' using errcode = '22023';
  end if;

  perform private.set_change_context('Upsert training course ' || v_code);

  insert into qual.training_course (
    code, title, training_kind, delivery_mode, duration_hours, passing_score, validity_months, description, active
  ) values (
    v_code, v_title, p_training_kind, p_delivery_mode,
    coalesce(p_duration_hours, 0), p_passing_score, p_validity_months,
    nullif(btrim(p_description), ''), coalesce(p_active, true)
  )
  on conflict (code) do update
    set title = excluded.title,
        training_kind = excluded.training_kind,
        delivery_mode = excluded.delivery_mode,
        duration_hours = excluded.duration_hours,
        passing_score = excluded.passing_score,
        validity_months = excluded.validity_months,
        description = excluded.description,
        active = excluded.active
  returning id into v_id;

  perform private.emit_event(
    'qual.training_course.upserted', 'success', 'training_course', v_id, null, 'Upsert training course ' || v_code,
    jsonb_build_object('code', v_code, 'title', v_title, 'training_kind', p_training_kind)
  );

  return v_id;
end;
$$;

revoke all on function api.training_course_upsert(text, text, text, text, numeric, numeric, integer, text, boolean) from public;
grant execute on function api.training_course_upsert(text, text, text, text, numeric, numeric, integer, text, boolean) to
  int_hr, int_compliance;

create function api.staff_training_record_submit(
  p_user_id uuid,
  p_course_id uuid,
  p_provider_name text,
  p_instructor_name text default null,
  p_completed_on date default current_date,
  p_valid_until date default null,
  p_duration_hours numeric default 0,
  p_exam_score numeric default null,
  p_passed boolean default true,
  p_certificate_ref text default null,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_target_user uuid := coalesce(p_user_id, v_uid);
  v_target_unit uuid;
  v_course qual.training_course;
  v_valid_until date := p_valid_until;
  v_id uuid;
begin
  if v_role not in (
    'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
    'int_manager', 'int_compliance', 'int_hr', 'int_finance', 'int_sysadmin'
  ) then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_target_user <> v_uid then
    if v_role not in ('int_hr', 'int_compliance', 'int_manager') then
      raise exception 'insufficient_authority' using errcode = '42501';
    end if;
    if v_role = 'int_manager' and not (v_target_user in (select private.my_reports())) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;

  if not exists (
    select 1 from iam.app_user u
     where u.id = v_target_user
       and u.kind = 'internal'
       and u.status <> 'deactivated'
  ) then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  select * into v_course from qual.training_course where id = p_course_id and active is true;
  if not found then
    raise exception 'training_course_not_found' using errcode = 'P0002';
  end if;

  if p_provider_name is null or length(btrim(p_provider_name)) < 2 then
    raise exception 'provider_required' using errcode = '22023';
  end if;

  if v_valid_until is null and v_course.validity_months is not null then
    v_valid_until := (p_completed_on + make_interval(months => v_course.validity_months))::date;
  end if;

  if v_valid_until is not null and v_valid_until < p_completed_on then
    raise exception 'invalid_valid_until' using errcode = '22023';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_target_user
     and sp.valid @> now()
   limit 1;

  perform private.set_change_context('Submitted theoretical training record for ' || v_course.code);

  insert into qual.staff_training_record (
    user_id, course_id, provider_name, instructor_name, completed_on, valid_until,
    duration_hours, exam_score, passed, certificate_ref, notes, status
  ) values (
    v_target_user, p_course_id, btrim(p_provider_name), nullif(btrim(p_instructor_name), ''),
    coalesce(p_completed_on, current_date), v_valid_until,
    coalesce(p_duration_hours, v_course.duration_hours), p_exam_score,
    coalesce(p_passed, true), nullif(btrim(p_certificate_ref), ''), nullif(btrim(p_notes), ''), 'submitted'
  ) returning id into v_id;

  perform private.emit_event(
    'qual.training_record.submitted', 'success', 'staff_training_record', v_id, v_target_unit,
    'Submitted training record for ' || v_course.code,
    jsonb_build_object('user_id', v_target_user, 'course_code', v_course.code, 'completed_on', p_completed_on)
  );

  return v_id;
end;
$$;

revoke all on function api.staff_training_record_submit(uuid, uuid, text, text, date, date, numeric, numeric, boolean, text, text) from public;
grant execute on function api.staff_training_record_submit(uuid, uuid, text, text, date, date, numeric, numeric, boolean, text, text) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create function api.staff_training_record_verify(
  p_id uuid,
  p_decision text,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_rec qual.staff_training_record;
  v_target_unit uuid;
  v_event_code text;
begin
  if v_role not in ('int_hr', 'int_compliance', 'int_manager') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if p_decision not in ('verified', 'rejected') then
    raise exception 'invalid_decision' using errcode = '22023';
  end if;

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_rec
    from qual.staff_training_record
   where id = p_id
     for update;

  if not found then
    raise exception 'training_record_not_found' using errcode = 'P0002';
  end if;

  if v_rec.status <> 'submitted' then
    raise exception 'training_record_already_decided' using errcode = '22023';
  end if;

  -- Four-eyes SoD: cannot verify or reject your own training record
  if v_rec.user_id = v_uid then
    raise exception 'cannot_verify_own_training' using errcode = '42501';
  end if;

  if v_role = 'int_manager' and not (v_rec.user_id in (select private.my_reports())) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_rec.user_id
     and sp.valid @> now()
   limit 1;

  if v_role in ('int_hr', 'int_compliance') and v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  end if;

  perform private.set_change_context(btrim(p_reason));

  update qual.staff_training_record
     set status = p_decision,
         verified_by = v_uid,
         verified_at = now(),
         verify_reason = btrim(p_reason)
   where id = p_id;

  v_event_code := case when p_decision = 'verified' then 'qual.training_record.verified' else 'qual.training_record.rejected' end;
  perform private.emit_event(
    v_event_code, 'success', 'staff_training_record', p_id, v_target_unit, btrim(p_reason),
    jsonb_build_object('user_id', v_rec.user_id, 'course_id', v_rec.course_id, 'decision', p_decision)
  );
end;
$$;

revoke all on function api.staff_training_record_verify(uuid, text, text) from public;
grant execute on function api.staff_training_record_verify(uuid, text, text) to
  int_hr, int_compliance, int_manager;

-- ============================================================================
-- Phase 3: Practical Training Logbook & Witnessed Activity Monitoring
-- ============================================================================

create view api.practical_training_logs
with (security_invoker = true) as
select
  ptl.id,
  ptl.job_id,
  j.description as job_description,
  j.job_type,
  ptl.survey_line_id,
  ptl.qualification_code,
  q.name as qualification_name,
  ptl.trainee_user_id,
  private.user_display_name(ptl.trainee_user_id) as trainee_name,
  ptl.mentor_user_id,
  private.user_display_name(ptl.mentor_user_id) as mentor_name,
  ptl.activity_date,
  ptl.vessel_type_code,
  ptl.role_performed,
  ptl.competency_rating,
  ptl.remarks,
  ptl.signed_off_at,
  ptl.signed_off_by,
  case when ptl.signed_off_by is not null then private.user_display_name(ptl.signed_off_by) else null end as signed_off_by_name,
  ptl.created_at
from qual.practical_training_log ptl
join qual.qualification q on q.code = ptl.qualification_code
join survey.job j on j.id = ptl.job_id;

grant select on api.practical_training_logs to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create function api.practical_training_log_record(
  p_job_id uuid,
  p_qualification_code text,
  p_trainee_user_id uuid,
  p_mentor_user_id uuid,
  p_activity_date date,
  p_role_performed text default 'assisted',
  p_competency_rating text default 'satisfactory',
  p_remarks text default null,
  p_survey_line_id uuid default null,
  p_sign_off boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_job survey.job;
  v_vessel_type text;
  v_id uuid;
  v_sign boolean := coalesce(p_sign_off, false);
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if not exists (select 1 from qual.qualification where code = p_qualification_code) then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if p_trainee_user_id = p_mentor_user_id then
    raise exception 'cannot_mentor_self' using errcode = '42501';
  end if;

  if not exists (select 1 from iam.app_user where id = p_trainee_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'trainee_not_found' using errcode = 'P0002';
  end if;

  if not exists (select 1 from iam.app_user where id = p_mentor_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'mentor_not_found' using errcode = 'P0002';
  end if;

  if v_sign then
    if v_uid = p_trainee_user_id then
      raise exception 'cannot_sign_off_own_training' using errcode = '42501';
    end if;
    if v_uid <> p_mentor_user_id and v_role not in ('int_manager', 'int_hr', 'int_compliance') then
      raise exception 'only_mentor_or_manager_can_sign_off' using errcode = '42501';
    end if;
  end if;

  if v_job.ship_id is not null then
    select s.type_iacs into v_vessel_type from fleet.ship s where s.id = v_job.ship_id;
  end if;

  perform private.set_change_context('Practical training activity logged');

  insert into qual.practical_training_log (
    job_id, survey_line_id, qualification_code, trainee_user_id, mentor_user_id,
    activity_date, vessel_type_code, role_performed, competency_rating, remarks,
    signed_off_at, signed_off_by
  ) values (
    p_job_id,
    p_survey_line_id,
    p_qualification_code,
    p_trainee_user_id,
    p_mentor_user_id,
    coalesce(p_activity_date, current_date),
    v_vessel_type,
    coalesce(p_role_performed, 'assisted'),
    coalesce(p_competency_rating, 'satisfactory'),
    nullif(trim(coalesce(p_remarks, '')), ''),
    case when v_sign then now() else null end,
    case when v_sign then v_uid else null end
  ) returning id into v_id;

  perform private.emit_event(
    case when v_sign then 'qual.practical.signed_off' else 'qual.practical.logged' end,
    'success',
    'practical_training_log',
    v_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id),
    coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training logged'),
    jsonb_build_object(
      'job_id', p_job_id,
      'trainee_user_id', p_trainee_user_id,
      'mentor_user_id', p_mentor_user_id,
      'qualification_code', p_qualification_code,
      'signed_off', v_sign
    )
  );

  return v_id;
end;
$$;

revoke all on function api.practical_training_log_record(uuid, text, uuid, uuid, date, text, text, text, uuid, boolean) from public;
grant execute on function api.practical_training_log_record(uuid, text, uuid, uuid, date, text, text, text, uuid, boolean) to
  int_surveyor, int_auditor, int_coordinator, int_manager, int_hr, int_compliance;

create function api.practical_training_log_sign_off(
  p_id uuid,
  p_competency_rating text default 'satisfactory',
  p_remarks text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_row qual.practical_training_log;
  v_unit uuid;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_manager', 'int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select * into v_row from qual.practical_training_log where id = p_id for update;
  if not found then
    raise exception 'practical_training_log_not_found' using errcode = 'P0002';
  end if;

  if v_row.signed_off_at is not null then
    raise exception 'practical_training_already_signed' using errcode = '22023';
  end if;

  if v_uid = v_row.trainee_user_id then
    raise exception 'cannot_sign_off_own_training' using errcode = '42501';
  end if;

  if v_uid <> v_row.mentor_user_id and v_role not in ('int_manager', 'int_hr', 'int_compliance') then
    raise exception 'only_mentor_or_manager_can_sign_off' using errcode = '42501';
  end if;

  select coalesce(j.handling_unit_id, j.office_unit_id) into v_unit from survey.job j where j.id = v_row.job_id;

  perform private.set_change_context(coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training signed off'));

  update qual.practical_training_log
     set competency_rating = coalesce(p_competency_rating, v_row.competency_rating),
         remarks = coalesce(nullif(trim(coalesce(p_remarks, '')), ''), v_row.remarks),
         signed_off_at = now(),
         signed_off_by = v_uid
   where id = p_id;

  perform private.emit_event(
    'qual.practical.signed_off', 'success', 'practical_training_log', p_id, v_unit,
    coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training signed off'),
    jsonb_build_object('trainee_user_id', v_row.trainee_user_id, 'qualification_code', v_row.qualification_code)
  );
end;
$$;

revoke all on function api.practical_training_log_sign_off(uuid, text, text) from public;
grant execute on function api.practical_training_log_sign_off(uuid, text, text) to
  int_surveyor, int_auditor, int_manager, int_hr, int_compliance;

create view api.activity_monitoring_records
with (security_invoker = true) as
select
  mr.id,
  mr.monitored_user_id,
  private.user_display_name(mr.monitored_user_id) as monitored_user_name,
  mr.monitor_user_id,
  private.user_display_name(mr.monitor_user_id) as monitor_user_name,
  mr.job_id,
  j.description as job_description,
  mr.qualification_code,
  q.name as qualification_name,
  mr.monitoring_date,
  mr.monitoring_kind,
  mr.outcome,
  mr.next_monitoring_due,
  mr.findings_summary,
  mr.corrective_action,
  mr.report_document_id,
  mr.created_at
from qual.activity_monitoring_record mr
left join survey.job j on j.id = mr.job_id
left join qual.qualification q on q.code = mr.qualification_code;

grant select on api.activity_monitoring_records to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create function api.activity_monitoring_record_create(
  p_monitored_user_id uuid,
  p_monitoring_date date,
  p_monitoring_kind text,
  p_outcome text,
  p_next_monitoring_due date,
  p_findings_summary text,
  p_job_id uuid default null,
  p_qualification_code text default null,
  p_corrective_action text default null,
  p_report_document_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_id uuid;
  v_unit uuid;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_manager', 'int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_uid = p_monitored_user_id then
    raise exception 'cannot_monitor_self' using errcode = '42501';
  end if;

  if not exists (select 1 from iam.app_user where id = p_monitored_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  if p_findings_summary is null or length(trim(p_findings_summary)) < 5 then
    raise exception 'findings_summary_required' using errcode = '22023';
  end if;

  if p_next_monitoring_due < p_monitoring_date then
    raise exception 'invalid_next_monitoring_due' using errcode = '22023';
  end if;

  select sp.unit_id into v_unit
    from iam.staff_position sp
   where sp.user_id = p_monitored_user_id and sp.valid @> now()
   limit 1;

  perform private.set_change_context(trim(p_findings_summary));

  insert into qual.activity_monitoring_record (
    monitored_user_id, monitor_user_id, job_id, qualification_code,
    monitoring_date, monitoring_kind, outcome, next_monitoring_due,
    findings_summary, corrective_action, report_document_id
  ) values (
    p_monitored_user_id,
    v_uid,
    p_job_id,
    nullif(trim(coalesce(p_qualification_code, '')), ''),
    p_monitoring_date,
    coalesce(p_monitoring_kind, 'field_survey'),
    p_outcome,
    p_next_monitoring_due,
    trim(p_findings_summary),
    nullif(trim(coalesce(p_corrective_action, '')), ''),
    p_report_document_id
  ) returning id into v_id;

  perform private.emit_event(
    'qual.monitoring.recorded', 'success', 'activity_monitoring_record', v_id, v_unit,
    trim(p_findings_summary),
    jsonb_build_object(
      'monitored_user_id', p_monitored_user_id,
      'outcome', p_outcome,
      'next_monitoring_due', p_next_monitoring_due,
      'job_id', p_job_id
    )
  );

  return v_id;
end;
$$;

revoke all on function api.activity_monitoring_record_create(uuid, date, text, text, date, text, uuid, text, text, uuid) from public;
grant execute on function api.activity_monitoring_record_create(uuid, date, text, text, date, text, uuid, text, text, uuid) to
  int_surveyor, int_auditor, int_manager, int_hr, int_compliance;

-- ============================================================================
-- Phase 4: Flag Authorizations, Readiness Evaluation, Dossier & Reminders
-- ============================================================================

create view api.flag_authorizations
with (security_invoker = true) as
select
  fa.id,
  fa.user_id,
  private.user_display_name(fa.user_id) as user_name,
  fa.flag_code,
  fa.scope_codes,
  fa.status,
  lower(fa.valid) as valid_from,
  upper(fa.valid) as valid_until,
  fa.granted_by,
  private.user_display_name(fa.granted_by) as granted_by_name,
  fa.grant_reason,
  fa.revoked_at,
  fa.revoked_by,
  fa.revoke_reason,
  (fa.status = 'active' and fa.revoked_at is null and fa.valid @> now()) as is_currently_active,
  fa.created_at
from qual.flag_authorization fa;

grant select on api.flag_authorizations to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create function api.flag_authorization_grant(
  p_user_id uuid,
  p_flag_code text,
  p_scope_codes text[] default '{}'::text[],
  p_valid_from timestamptz default now(),
  p_valid_until timestamptz default null,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_flag text := upper(trim(coalesce(p_flag_code, '')));
  v_valid_from timestamptz := coalesce(p_valid_from, now());
  v_target_unit uuid;
  v_id uuid;
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.grant');

  if p_user_id = private.uid() then
    raise exception 'cannot_grant_self' using errcode = '42501';
  end if;

  if v_flag !~ '^[A-Z]{2,3}$' then
    raise exception 'invalid_flag_code' using errcode = '22023';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if p_valid_until is not null and p_valid_until <= v_valid_from then
    raise exception 'invalid_valid_range' using errcode = '22023';
  end if;

  if not exists (select 1 from iam.app_user where id = p_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = p_user_id and sp.valid @> now()
   limit 1;
  perform private.assert_in_scope(v_target_unit);

  perform private.set_change_context(trim(p_reason));

  insert into qual.flag_authorization (
    user_id, flag_code, scope_codes, status, valid, granted_by, grant_reason
  ) values (
    p_user_id,
    v_flag,
    coalesce(p_scope_codes, '{}'::text[]),
    'active',
    tstzrange(v_valid_from, p_valid_until),
    private.uid(),
    trim(p_reason)
  ) returning id into v_id;

  perform private.emit_event(
    'qual.flag.granted', 'success', 'flag_authorization', v_id, v_target_unit, trim(p_reason),
    jsonb_build_object('user_id', p_user_id, 'flag_code', v_flag, 'scope_codes', coalesce(p_scope_codes, '{}'::text[]))
  );

  return v_id;
end;
$$;

revoke all on function api.flag_authorization_grant(uuid, text, text[], timestamptz, timestamptz, text) from public;
grant execute on function api.flag_authorization_grant(uuid, text, text[], timestamptz, timestamptz, text) to
  int_hr, int_compliance;

create function api.flag_authorization_revoke(
  p_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_row qual.flag_authorization;
  v_target_unit uuid;
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.revoke');

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_row from qual.flag_authorization where id = p_id for update;
  if not found then
    raise exception 'flag_authorization_not_found' using errcode = 'P0002';
  end if;

  if v_row.user_id = private.uid() then
    raise exception 'cannot_revoke_self' using errcode = '42501';
  end if;

  if v_row.revoked_at is not null then
    raise exception 'flag_authorization_already_revoked' using errcode = '22023';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_row.user_id and sp.valid @> now()
   limit 1;
  perform private.assert_in_scope(v_target_unit);

  perform private.set_change_context(trim(p_reason));

  update qual.flag_authorization
     set status = 'revoked',
         revoked_at = now(),
         revoked_by = private.uid(),
         revoke_reason = trim(p_reason)
   where id = p_id;

  perform private.emit_event(
    'qual.flag.revoked', 'success', 'flag_authorization', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object('user_id', v_row.user_id, 'flag_code', v_row.flag_code)
  );
end;
$$;

revoke all on function api.flag_authorization_revoke(uuid, text) from public;
grant execute on function api.flag_authorization_revoke(uuid, text) to
  int_hr, int_compliance;

create function api.staff_qualification_readiness(
  p_user_id uuid,
  p_qualification_code text
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_qual qual.qualification;
  v_courses jsonb;
  v_missing_courses int := 0;
  v_signed_practical int := 0;
  v_mon_status text := 'none';
  v_mon_due date := null;
  v_practical_ok boolean := true;
  v_mon_ok boolean := true;
begin
  if v_role not in ('int_hr', 'int_compliance', 'int_manager', 'int_sysadmin') and v_uid <> p_user_id then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select * into v_qual from qual.qualification where code = p_qualification_code;
  if not found then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  with req as (
    select
      qp.course_id,
      tc.code,
      tc.title,
      qp.is_refresher,
      (
        select jsonb_build_object('completed_on', tr.completed_on, 'valid_until', tr.valid_until)
          from qual.staff_training_record tr
         where tr.user_id = p_user_id
           and tr.course_id = qp.course_id
           and tr.status = 'verified'
           and tr.passed = true
           and (tr.valid_until is null or tr.valid_until >= current_date)
         order by tr.completed_on desc
         limit 1
      ) as matched
    from qual.qualification_prerequisite qp
    join qual.training_course tc on tc.id = qp.course_id
    where qp.qualification_code = p_qualification_code
  )
  select
    coalesce(jsonb_agg(jsonb_build_object(
      'course_id', r.course_id,
      'code', r.code,
      'title', r.title,
      'is_refresher', r.is_refresher,
      'satisfied', (r.matched is not null),
      'completed_on', r.matched->>'completed_on',
      'valid_until', r.matched->>'valid_until'
    ) order by r.code), '[]'::jsonb),
    coalesce(count(*) filter (where r.matched is null), 0)::int
  into v_courses, v_missing_courses
  from req r;

  select count(*)::int
    into v_signed_practical
    from qual.practical_training_log ptl
   where ptl.trainee_user_id = p_user_id
     and ptl.qualification_code = p_qualification_code
     and ptl.signed_off_at is not null
     and ptl.competency_rating = 'satisfactory';

  select
    case
      when mr.outcome = 'unsatisfactory' then 'unsatisfactory'
      when mr.next_monitoring_due < current_date then 'overdue'
      when mr.next_monitoring_due <= current_date + 60 then 'due_soon'
      else 'current'
    end,
    mr.next_monitoring_due
  into v_mon_status, v_mon_due
  from qual.activity_monitoring_record mr
  where mr.monitored_user_id = p_user_id
  order by mr.monitoring_date desc, mr.created_at desc
  limit 1;

  v_mon_status := coalesce(v_mon_status, 'none');
  v_practical_ok := (v_signed_practical >= coalesce(v_qual.min_practical_count, 0));
  v_mon_ok := (v_mon_status not in ('overdue', 'unsatisfactory'));

  return jsonb_build_object(
    'user_id', p_user_id,
    'qualification_code', v_qual.code,
    'qualification_name', v_qual.name,
    'ready', (v_missing_courses = 0 and v_practical_ok and v_mon_ok),
    'required_courses', v_courses,
    'missing_courses_count', v_missing_courses,
    'min_practical_count', coalesce(v_qual.min_practical_count, 0),
    'signed_practical_count', v_signed_practical,
    'practical_satisfied', v_practical_ok,
    'monitoring_status', v_mon_status,
    'next_monitoring_due', v_mon_due
  );
end;
$$;

revoke all on function api.staff_qualification_readiness(uuid, text) from public;
grant execute on function api.staff_qualification_readiness(uuid, text) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create function api.staff_competency_dossier(p_user_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_staff jsonb;
  v_quals jsonb;
  v_flags jsonb;
  v_training jsonb;
  v_practical jsonb;
  v_monitoring jsonb;
  v_matrix jsonb;
begin
  if v_uid <> p_user_id
     and v_role not in ('int_hr', 'int_compliance', 'int_sysadmin')
     and not (v_role = 'int_manager' and p_user_id in (select private.my_reports())) then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'id', u.id,
    'display_name', u.display_name,
    'email', u.email,
    'status', u.status,
    'job_title', jt.label_en,
    'job_family', sp.job_family,
    'grade', jt.grade,
    'unit_code', ou.code,
    'unit_name', ou.name
  )
  into v_staff
  from iam.app_user u
  left join lateral (
    select sp1.job_title_code, sp1.job_family, sp1.unit_id
      from iam.staff_position sp1
     where sp1.user_id = u.id and sp1.valid @> now()
     order by lower(sp1.valid) desc
     limit 1
  ) sp on true
  left join iam.job_title jt on jt.code = sp.job_title_code
  left join core.org_unit ou on ou.id = sp.unit_id
  where u.id = p_user_id and u.kind = 'internal';

  if v_staff is null then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', sq.id,
    'qualification_code', sq.qualification_code,
    'qualification_name', q.name,
    'category', q.category,
    'status', sq.status,
    'valid_from', lower(sq.valid),
    'valid_until', upper(sq.valid),
    'vessel_type_codes', sq.vessel_type_codes,
    'flag_codes', sq.flag_codes,
    'granted_by_name', private.user_display_name(sq.granted_by),
    'grant_reason', sq.grant_reason,
    'is_currently_active', (sq.status = 'active' and sq.revoked_at is null and sq.valid @> now())
  ) order by sq.created_at desc), '[]'::jsonb)
  into v_quals
  from qual.staff_qualification sq
  join qual.qualification q on q.code = sq.qualification_code
  where sq.user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', fa.id,
    'flag_code', fa.flag_code,
    'scope_codes', fa.scope_codes,
    'status', fa.status,
    'valid_from', lower(fa.valid),
    'valid_until', upper(fa.valid),
    'granted_by_name', private.user_display_name(fa.granted_by),
    'grant_reason', fa.grant_reason,
    'is_currently_active', (fa.status = 'active' and fa.revoked_at is null and fa.valid @> now())
  ) order by fa.flag_code, fa.created_at desc), '[]'::jsonb)
  into v_flags
  from qual.flag_authorization fa
  where fa.user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', tr.id,
    'course_code', tc.code,
    'course_title', tc.title,
    'training_kind', tc.training_kind,
    'provider_name', tr.provider_name,
    'completed_on', tr.completed_on,
    'valid_until', tr.valid_until,
    'duration_hours', tr.duration_hours,
    'exam_score', tr.exam_score,
    'passed', tr.passed,
    'status', tr.status,
    'verified_by_name', case when tr.verified_by is not null then private.user_display_name(tr.verified_by) else null end,
    'verified_at', tr.verified_at
  ) order by tr.completed_on desc), '[]'::jsonb)
  into v_training
  from qual.staff_training_record tr
  join qual.training_course tc on tc.id = tr.course_id
  where tr.user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', ptl.id,
    'job_description', j.description,
    'qualification_code', ptl.qualification_code,
    'qualification_name', q.name,
    'activity_date', ptl.activity_date,
    'vessel_type_code', ptl.vessel_type_code,
    'role_performed', ptl.role_performed,
    'competency_rating', ptl.competency_rating,
    'mentor_name', private.user_display_name(ptl.mentor_user_id),
    'signed_off_at', ptl.signed_off_at,
    'signed_off_by_name', case when ptl.signed_off_by is not null then private.user_display_name(ptl.signed_off_by) else null end,
    'remarks', ptl.remarks
  ) order by ptl.activity_date desc), '[]'::jsonb)
  into v_practical
  from qual.practical_training_log ptl
  join qual.qualification q on q.code = ptl.qualification_code
  join survey.job j on j.id = ptl.job_id
  where ptl.trainee_user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', mr.id,
    'job_description', j.description,
    'qualification_code', mr.qualification_code,
    'monitoring_date', mr.monitoring_date,
    'monitoring_kind', mr.monitoring_kind,
    'outcome', mr.outcome,
    'next_monitoring_due', mr.next_monitoring_due,
    'monitor_name', private.user_display_name(mr.monitor_user_id),
    'findings_summary', mr.findings_summary,
    'corrective_action', mr.corrective_action
  ) order by mr.monitoring_date desc), '[]'::jsonb)
  into v_monitoring
  from qual.activity_monitoring_record mr
  left join survey.job j on j.id = mr.job_id
  where mr.monitored_user_id = p_user_id;

  v_matrix := jsonb_build_object(
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
        'code', r.code,
        'section', r.section,
        'label', r.label,
        'description', r.description,
        'sort_order', r.sort_order,
        'certificate_type_code', r.certificate_type_code,
        'reverification_months', r.reverification_months
      ) order by r.section, r.sort_order, r.code)
      from qual.matrix_row r
      where r.active
    ), '[]'::jsonb),
    'columns', coalesce((
      select jsonb_agg(jsonb_build_object(
        'section', c.section,
        'code', c.code,
        'group_label', c.group_label,
        'label', c.label,
        'sort_order', c.sort_order
      ) order by c.section, c.sort_order, c.code)
      from qual.matrix_column c
    ), '[]'::jsonb),
    'cellRules', coalesce((
      select jsonb_agg(jsonb_build_object(
        'row_code', cr.row_code,
        'section', cr.section,
        'col_code', cr.col_code,
        'is_applicable', cr.is_applicable,
        'min_practical_count', cr.min_practical_count,
        'note', cr.note
      ))
      from qual.matrix_cell_rule cr
    ), '[]'::jsonb),
    'entries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', e.id,
        'row_code', e.row_code,
        'col_code', e.col_code,
        'level', e.level,
        'status', e.status,
        'valid_from', lower(e.valid),
        'valid_until', upper(e.valid),
        'basis_type', e.basis_type,
        'evidence_note', e.evidence_note,
        'granted_by_name', private.user_display_name(e.granted_by),
        'grant_reason', e.grant_reason
      ) order by e.row_code, e.col_code)
      from qual.staff_matrix_entry e
      where e.user_id = p_user_id
        and e.status = 'active'
        and e.revoked_at is null
        and e.valid @> now()
    ), '[]'::jsonb)
  );

  return jsonb_build_object(
    'generated_at', now(),
    'staff', v_staff,
    'qualifications', v_quals,
    'flagAuthorizations', v_flags,
    'trainingRecords', v_training,
    'practicalLogs', v_practical,
    'monitoringRecords', v_monitoring,
    'matrix', v_matrix
  );
end;
$$;

revoke all on function api.staff_competency_dossier(uuid) from public;
grant execute on function api.staff_competency_dossier(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create function api.qual_expiry_reminder_enqueue(p_within_days integer default 60)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_days integer := greatest(1, least(coalesce(p_within_days, 60), 365));
  v_expiring_quals jsonb;
  v_expiring_flags jsonb;
  v_expiring_matrix jsonb;
  v_due_monitoring jsonb;
  v_count integer := 0;
  v_outbox_id uuid := null;
  v_recipients text[];
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', sq.user_id,
    'user_name', private.user_display_name(sq.user_id),
    'qualification_code', sq.qualification_code,
    'valid_until', upper(sq.valid)
  ) order by upper(sq.valid)), '[]'::jsonb)
  into v_expiring_quals
  from qual.staff_qualification sq
  where sq.status = 'active'
    and sq.revoked_at is null
    and upper(sq.valid) is not null
    and upper(sq.valid) <= now() + make_interval(days => v_days);

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', fa.user_id,
    'user_name', private.user_display_name(fa.user_id),
    'flag_code', fa.flag_code,
    'valid_until', upper(fa.valid)
  ) order by upper(fa.valid)), '[]'::jsonb)
  into v_expiring_flags
  from qual.flag_authorization fa
  where fa.status = 'active'
    and fa.revoked_at is null
    and upper(fa.valid) is not null
    and upper(fa.valid) <= now() + make_interval(days => v_days);

  with latest_mon as (
    select distinct on (mr.monitored_user_id)
      mr.monitored_user_id,
      mr.outcome,
      mr.next_monitoring_due
    from qual.activity_monitoring_record mr
    order by mr.monitored_user_id, mr.monitoring_date desc, mr.created_at desc
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', lm.monitored_user_id,
    'user_name', private.user_display_name(lm.monitored_user_id),
    'outcome', lm.outcome,
    'next_monitoring_due', lm.next_monitoring_due
  ) order by lm.next_monitoring_due), '[]'::jsonb)
  into v_due_monitoring
  from latest_mon lm
  where lm.outcome = 'unsatisfactory'
     or lm.next_monitoring_due <= current_date + v_days;

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', e.user_id,
    'user_name', private.user_display_name(e.user_id),
    'row_code', e.row_code,
    'col_code', e.col_code,
    'level', e.level,
    'valid_until', upper(e.valid)
  ) order by upper(e.valid)), '[]'::jsonb)
  into v_expiring_matrix
  from qual.staff_matrix_entry e
  where e.status = 'active'
    and e.revoked_at is null
    and upper(e.valid) is not null
    and not upper_inf(e.valid)
    and upper(e.valid) <= now() + make_interval(days => v_days);

  v_count := jsonb_array_length(v_expiring_quals)
           + jsonb_array_length(v_expiring_flags)
           + jsonb_array_length(v_expiring_matrix)
           + jsonb_array_length(v_due_monitoring);

  if v_count > 0 then
    select coalesce(array_agg(distinct u.email order by u.email), '{}'::text[])
      into v_recipients
      from iam.role_assignment ra
      join iam.app_user u on u.id = ra.user_id
     where ra.db_role in ('int_hr', 'int_compliance')
       and ra.revoked_at is null
       and ra.valid @> now()
       and u.status = 'active'
       and u.email is not null;

    insert into core.outbox (kind, payload, enqueued_by)
    values (
      'qual_expiry_reminder',
      jsonb_build_object(
        'within_days', v_days,
        'recipients', to_jsonb(v_recipients),
        'expiring_qualifications', v_expiring_quals,
        'expiring_flags', v_expiring_flags,
        'expiring_matrix_entries', v_expiring_matrix,
        'due_monitoring', v_due_monitoring,
        'total_items', v_count
      ),
      private.uid()
    ) returning id into v_outbox_id;

    perform private.emit_event(
      'qual.expiry_reminder.enqueued', 'success', 'outbox', v_outbox_id, null,
      format('Enqueued qualification & monitoring reminder (%s items within %s days)', v_count, v_days),
      jsonb_build_object('total_items', v_count, 'within_days', v_days)
    );
  end if;

  return jsonb_build_object(
    'enqueued', (v_outbox_id is not null),
    'outbox_id', v_outbox_id,
    'within_days', v_days,
    'total_items', v_count,
    'expiring_qualifications_count', jsonb_array_length(v_expiring_quals),
    'expiring_flags_count', jsonb_array_length(v_expiring_flags),
    'expiring_matrix_count', jsonb_array_length(v_expiring_matrix),
    'due_monitoring_count', jsonb_array_length(v_due_monitoring)
  );
end;
$$;

revoke all on function api.qual_expiry_reminder_enqueue(integer) from public;
grant execute on function api.qual_expiry_reminder_enqueue(integer) to
  int_hr, int_compliance;

-- ---------------------------------------------------------------------------
-- Phase 5: Structured Surveyor Qualification Matrix views & RPCs
-- ---------------------------------------------------------------------------

create view api.qual_matrix_rows
with (security_invoker = true)
as
select
  r.code,
  r.section,
  r.label,
  r.description,
  r.sort_order,
  r.vessel_type_iacs_codes,
  r.vessel_type_mms_codes,
  r.certificate_type_code,
  r.survey_catalog_codes,
  r.reverification_months,
  r.active
from qual.matrix_row r
order by r.section, r.sort_order, r.code;

grant select on api.qual_matrix_rows to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create view api.qual_matrix_columns
with (security_invoker = true)
as
select
  c.section,
  c.code,
  c.group_label,
  c.label,
  c.survey_audit_type_codes,
  c.sort_order
from qual.matrix_column c
order by c.section, c.sort_order, c.code;

grant select on api.qual_matrix_columns to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create view api.qual_matrix_cell_rules
with (security_invoker = true)
as
select
  cr.row_code,
  cr.section,
  cr.col_code,
  cr.is_applicable,
  cr.min_practical_count,
  cr.note
from qual.matrix_cell_rule cr
order by cr.section, cr.row_code, cr.col_code;

grant select on api.qual_matrix_cell_rules to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create function api.staff_matrix_get(p_user_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_staff jsonb;
begin
  if v_uid <> p_user_id
     and v_role not in ('int_hr', 'int_compliance', 'int_sysadmin')
     and not (v_role = 'int_manager' and p_user_id in (select private.my_reports())) then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'id', u.id,
    'display_name', u.display_name,
    'email', u.email,
    'status', u.status
  )
  into v_staff
  from iam.app_user u
  where u.id = p_user_id and u.kind = 'internal';

  if v_staff is null then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  return jsonb_build_object(
    'staff', v_staff,
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
        'code', r.code,
        'section', r.section,
        'label', r.label,
        'description', r.description,
        'sort_order', r.sort_order,
        'vessel_type_iacs_codes', r.vessel_type_iacs_codes,
        'vessel_type_mms_codes', r.vessel_type_mms_codes,
        'certificate_type_code', r.certificate_type_code,
        'survey_catalog_codes', r.survey_catalog_codes,
        'reverification_months', r.reverification_months,
        'active', r.active
      ) order by r.section, r.sort_order, r.code)
      from qual.matrix_row r
      where r.active
    ), '[]'::jsonb),
    'columns', coalesce((
      select jsonb_agg(jsonb_build_object(
        'section', c.section,
        'code', c.code,
        'group_label', c.group_label,
        'label', c.label,
        'sort_order', c.sort_order
      ) order by c.section, c.sort_order, c.code)
      from qual.matrix_column c
    ), '[]'::jsonb),
    'cellRules', coalesce((
      select jsonb_agg(jsonb_build_object(
        'row_code', cr.row_code,
        'section', cr.section,
        'col_code', cr.col_code,
        'is_applicable', cr.is_applicable,
        'min_practical_count', cr.min_practical_count,
        'note', cr.note
      ))
      from qual.matrix_cell_rule cr
    ), '[]'::jsonb),
    'entries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', e.id,
        'row_code', e.row_code,
        'col_code', e.col_code,
        'level', e.level,
        'status', e.status,
        'valid_from', lower(e.valid),
        'valid_until', upper(e.valid),
        'basis_type', e.basis_type,
        'evidence_note', e.evidence_note,
        'granted_by_name', private.user_display_name(e.granted_by),
        'grant_reason', e.grant_reason
      ) order by e.row_code, e.col_code)
      from qual.staff_matrix_entry e
      where e.user_id = p_user_id
        and e.status = 'active'
        and e.revoked_at is null
        and e.valid @> now()
    ), '[]'::jsonb),
    'practicalCounts', coalesce((
      select jsonb_agg(jsonb_build_object(
        'row_code', pc.matrix_row_code,
        'col_code', pc.matrix_col_code,
        'signed_off_count', pc.signed_off_count
      ))
      from (
        select ptl.matrix_row_code, ptl.matrix_col_code, count(*)::int as signed_off_count
        from qual.practical_training_log ptl
        where ptl.trainee_user_id = p_user_id
          and ptl.matrix_row_code is not null
          and ptl.signed_off_at is not null
        group by ptl.matrix_row_code, ptl.matrix_col_code
      ) pc
    ), '[]'::jsonb)
  );
end;
$$;

revoke all on function api.staff_matrix_get(uuid) from public;
grant execute on function api.staff_matrix_get(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create function api.staff_matrix_save(
  p_user_id uuid,
  p_changes jsonb,
  p_reason text,
  p_basis_type text default 'training_and_practical',
  p_evidence_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_item jsonb;
  v_row_code text;
  v_col_code text;
  v_level text;
  v_valid_until timestamptz;
  v_updated integer := 0;
  v_revoked integer := 0;
  v_changed_keys text[] := '{}'::text[];
begin
  if v_role not in ('int_hr', 'int_compliance', 'int_sysadmin') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_uid = p_user_id then
    raise exception 'four_eyes_violation: cannot modify own qualification matrix' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if p_basis_type not in ('training_and_practical', 'grandfathered', 'prior_ro_transfer', 'compliance_override') then
    raise exception 'invalid_basis_type' using errcode = '22023';
  end if;

  if p_changes is null or jsonb_typeof(p_changes) <> 'array' then
    raise exception 'changes_must_be_array' using errcode = '22023';
  end if;

  if not exists (select 1 from iam.app_user u where u.id = p_user_id and u.kind = 'internal') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  for v_item in select value from jsonb_array_elements(p_changes) loop
    v_row_code := upper(trim(coalesce(v_item ->> 'row_code', '')));
    v_col_code := upper(trim(coalesce(v_item ->> 'col_code', '')));
    v_level := nullif(upper(trim(coalesce(v_item ->> 'level', ''))), '');
    v_valid_until := case
      when nullif(trim(coalesce(v_item ->> 'valid_until', '')), '') is not null
        then (v_item ->> 'valid_until')::timestamptz
      else null
    end;

    if v_row_code = '' or v_col_code = '' then
      raise exception 'invalid_matrix_cell' using errcode = '22023';
    end if;

    if v_level is not null and v_level not in ('T', 'Q', 'L') then
      raise exception 'invalid_matrix_level: %', v_level using errcode = '22023';
    end if;

    -- Close any currently active entry for this cell
    update qual.staff_matrix_entry e
       set status = 'revoked',
           valid = tstzrange(lower(e.valid), now(), '[)'),
           revoked_at = now(),
           revoked_by = v_uid,
           revoke_reason = trim(p_reason)
     where e.user_id = p_user_id
       and e.row_code = v_row_code
       and e.col_code = v_col_code
       and e.revoked_at is null
       and e.valid @> now();

    if v_level is null then
      if found then
        v_revoked := v_revoked + 1;
        v_changed_keys := array_append(v_changed_keys, v_row_code || ':' || v_col_code || '=CLEAR');
      end if;
    else
      insert into qual.staff_matrix_entry (
        user_id, row_code, col_code, level, status, valid,
        basis_type, evidence_note, granted_by, grant_reason
      ) values (
        p_user_id, v_row_code, v_col_code, v_level, 'active',
        tstzrange(now(), v_valid_until, '[)'),
        p_basis_type, nullif(trim(coalesce(p_evidence_note, '')), ''),
        v_uid, trim(p_reason)
      );
      v_updated := v_updated + 1;
      v_changed_keys := array_append(v_changed_keys, v_row_code || ':' || v_col_code || '=' || v_level);
    end if;
  end loop;

  if v_updated > 0 or v_revoked > 0 then
    perform private.emit_event(
      'qual.matrix.updated', 'success', 'app_user', p_user_id, null,
      trim(p_reason),
      jsonb_build_object(
        'updated_count', v_updated,
        'revoked_count', v_revoked,
        'basis_type', p_basis_type,
        'cells', to_jsonb(v_changed_keys)
      )
    );
  end if;

  return jsonb_build_object(
    'updated_count', v_updated,
    'revoked_count', v_revoked
  );
end;
$$;

revoke all on function api.staff_matrix_save(uuid, jsonb, text, text, text) from public;
grant execute on function api.staff_matrix_save(uuid, jsonb, text, text, text) to
  int_hr, int_compliance, int_sysadmin;

create function api.qual_matrix_row_upsert(
  p_code text,
  p_section text,
  p_label text,
  p_description text default null,
  p_sort_order integer default 100,
  p_vessel_type_iacs_codes text[] default '{}',
  p_vessel_type_mms_codes text[] default '{}',
  p_certificate_type_code text default null,
  p_survey_catalog_codes text[] default '{}',
  p_reverification_months integer default null,
  p_active boolean default true,
  p_reason text default 'Matrix row updated'
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_code text := upper(trim(coalesce(p_code, '')));
begin
  if v_role not in ('int_compliance', 'int_sysadmin') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_code = '' or p_label is null or length(trim(p_label)) < 1 then
    raise exception 'invalid_matrix_row' using errcode = '22023';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  insert into qual.matrix_row (
    code, section, label, description, sort_order,
    vessel_type_iacs_codes, vessel_type_mms_codes,
    certificate_type_code, survey_catalog_codes,
    reverification_months, active
  ) values (
    v_code, p_section, trim(p_label), nullif(trim(coalesce(p_description, '')), ''),
    coalesce(p_sort_order, 100),
    coalesce(p_vessel_type_iacs_codes, '{}'),
    coalesce(p_vessel_type_mms_codes, '{}'),
    nullif(trim(coalesce(p_certificate_type_code, '')), ''),
    coalesce(p_survey_catalog_codes, '{}'),
    p_reverification_months,
    coalesce(p_active, true)
  )
  on conflict (code) do update set
    label = excluded.label,
    description = excluded.description,
    sort_order = excluded.sort_order,
    vessel_type_iacs_codes = excluded.vessel_type_iacs_codes,
    vessel_type_mms_codes = excluded.vessel_type_mms_codes,
    certificate_type_code = excluded.certificate_type_code,
    survey_catalog_codes = excluded.survey_catalog_codes,
    reverification_months = excluded.reverification_months,
    active = excluded.active;

  -- Ensure default applicable cell rules exist for all columns of this section
  insert into qual.matrix_cell_rule (row_code, section, col_code, is_applicable, min_practical_count)
  select v_code, c.section, c.code, true, 0
    from qual.matrix_column c
   where c.section = p_section
  on conflict (row_code, col_code) do nothing;

  perform private.emit_event(
    'qual.matrix_row.upserted', 'success', 'matrix_row', null, null,
    trim(p_reason),
    jsonb_build_object('code', v_code, 'section', p_section, 'label', trim(p_label))
  );

  return v_code;
end;
$$;

revoke all on function api.qual_matrix_row_upsert(text, text, text, text, integer, text[], text[], text, text[], integer, boolean, text) from public;
grant execute on function api.qual_matrix_row_upsert(text, text, text, text, integer, text[], text[], text, text[], integer, boolean, text) to
  int_compliance, int_sysadmin;
