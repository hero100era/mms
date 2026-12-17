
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
      raise exception 'out_of_scope' using
        errcode = '42501',
        detail = jsonb_build_object('event', 'authz.denied.out_of_scope', 'subject_kind', 'position_proposal', 'subject_id', p_id, 'role', private.caller_role(), 'reason', 'global_scope_required')::text;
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
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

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
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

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
  perform private.assert_role_in(array['int_hr', 'int_compliance', 'int_training']);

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
  perform private.assert_role_in(array['int_hr', 'int_compliance', 'int_training']);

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
  perform private.assert_role_in(array[
    'int_compliance', 'int_manager', 'int_sysadmin', 'int_hr',
    'int_coordinator', 'int_surveyor', 'int_auditor', 'int_finance'
  ]);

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
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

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
  perform private.assert_role_in(array['int_hr', 'int_compliance', 'int_training']);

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
  perform private.assert_role_in(array['int_hr', 'int_compliance', 'int_training']);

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
  coalesce(
    (select array_agg(mcm.module_code order by mcm.module_code)
       from qual.module_course_map mcm
      where mcm.course_code = c.code),
    '{}'::text[]
  ) as module_codes,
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
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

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
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function api.training_course_upsert(
  p_code text,
  p_title text,
  p_training_kind text,
  p_delivery_mode text default 'classroom',
  p_duration_hours numeric default 0,
  p_passing_score numeric default null,
  p_validity_months integer default null,
  p_description text default null,
  p_active boolean default true,
  p_module_codes text[] default null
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
  v_mc text;
  v_id uuid;
begin
  perform private.assert_role_in(array['int_hr', 'int_compliance', 'int_training']);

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

  if p_module_codes is not null then
    delete from qual.module_course_map where course_code = v_code;
    foreach v_mc in array p_module_codes loop
      if btrim(v_mc) <> '' then
        insert into qual.module_course_map (module_code, course_code, is_mandatory)
        values (upper(btrim(v_mc)), v_code, true)
        on conflict do nothing;
      end if;
    end loop;
  end if;

  perform private.emit_event(
    'qual.training_course.upserted', 'success', 'training_course', v_id, null, 'Upsert training course ' || v_code,
    jsonb_build_object('code', v_code, 'title', v_title, 'training_kind', p_training_kind, 'module_codes', coalesce(p_module_codes, '{}'::text[]))
  );

  return v_id;
end;
$$;

revoke all on function api.training_course_upsert(text, text, text, text, numeric, numeric, integer, text, boolean, text[]) from public;
grant execute on function api.training_course_upsert(text, text, text, text, numeric, numeric, integer, text, boolean, text[]) to
  int_hr, int_compliance, int_training;

create function api.training_course_delete(
  p_code text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_course qual.training_course;
  v_in_use boolean := false;
begin
  perform private.assert_role_in(array['int_hr', 'int_compliance', 'int_training']);

  select * into v_course from qual.training_course where code = v_code for update;
  if not found then
    raise exception 'training_course_not_found' using errcode = 'P0002';
  end if;

  v_in_use := exists (select 1 from qual.staff_training_record where course_id = v_course.id)
    or exists (select 1 from qual.staff_course_enrollment where course_code = v_code)
    or exists (select 1 from qual.remedial_requirement where course_code = v_code);

  perform private.set_change_context('Delete training course ' || v_code);

  if v_in_use then
    delete from qual.module_course_map where course_code = v_code;
    update qual.training_course set active = false where id = v_course.id;

    perform private.emit_event(
      'qual.training_course.deactivated', 'success', 'training_course', v_course.id, null,
      'Deactivated referenced training course ' || v_code,
      jsonb_build_object('code', v_code, 'reason', 'historical_records_exist')
    );
    return 'deactivated';
  end if;

  delete from qual.training_course where id = v_course.id;

  perform private.emit_event(
    'qual.training_course.deleted', 'success', 'training_course', v_course.id, null,
    'Deleted training course ' || v_code,
    jsonb_build_object('code', v_code)
  );
  return 'deleted';
end;
$$;

revoke all on function api.training_course_delete(text) from public;
grant execute on function api.training_course_delete(text) to
  int_hr, int_compliance, int_training;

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
  perform private.assert_role_in(array[
    'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
    'int_manager', 'int_compliance', 'int_hr', 'int_training', 'int_finance', 'int_sysadmin'
  ]);

  if v_target_user <> v_uid then
    perform private.assert_role_in(array['int_hr', 'int_training', 'int_compliance', 'int_manager']);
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
    case
      when v_course.passing_score is not null and p_exam_score is not null and p_exam_score < v_course.passing_score then false
      else coalesce(p_passed, true)
    end,
    nullif(btrim(p_certificate_ref), ''), nullif(btrim(p_notes), ''), 'submitted'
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
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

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
  v_course qual.training_course;
  v_target_unit uuid;
  v_event_code text;
  v_plan_id uuid;
  v_course_passed boolean := true;
begin
  perform private.assert_role_in(array['int_hr', 'int_training', 'int_compliance', 'int_manager']);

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

  if v_role in ('int_hr', 'int_compliance', 'int_training') and v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  end if;

  perform private.set_change_context(btrim(p_reason));

  update qual.staff_training_record
     set status = p_decision,
         verified_by = v_uid,
         verified_at = now(),
         verify_reason = btrim(p_reason)
   where id = p_id;

  if p_decision = 'verified' and v_rec.course_id is not null then
    select * into v_course from qual.training_course where id = v_rec.course_id;
    v_course_passed := coalesce(v_rec.passed, true)
      and (v_course.passing_score is null or v_rec.exam_score is null or v_rec.exam_score >= v_course.passing_score);

    if v_course_passed then
      for v_plan_id in
        with updated as (
          update qual.staff_course_enrollment sce
             set status = 'completed',
                 completed_record_id = p_id,
                 completed_at = now()
           where sce.course_code = v_course.code
             and sce.user_id = v_rec.user_id
             and sce.status in ('enrolled', 'in_progress', 'overdue')
          returning sce.plan_id
        )
        select distinct plan_id from updated where plan_id is not null
      loop
        perform qual.sync_plan_theoretical_modules(v_plan_id, v_uid);
      end loop;
    end if;
  end if;

  v_event_code := case when p_decision = 'verified' then 'qual.training_record.verified' else 'qual.training_record.rejected' end;
  perform private.emit_event(
    v_event_code, 'success', 'staff_training_record', p_id, v_target_unit, btrim(p_reason),
    jsonb_build_object('user_id', v_rec.user_id, 'course_id', v_rec.course_id, 'decision', p_decision)
  );
end;
$$;

revoke all on function api.staff_training_record_verify(uuid, text, text) from public;
grant execute on function api.staff_training_record_verify(uuid, text, text) to
  int_hr, int_training, int_compliance, int_manager;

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
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function api.practical_training_log_record(
  p_job_id uuid,
  p_qualification_code text,
  p_trainee_user_id uuid,
  p_mentor_user_id uuid,
  p_activity_date date,
  p_role_performed text default null,
  p_competency_rating text default null,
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
  perform private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_hr', 'int_training', 'int_compliance']);

  if p_competency_rating is null or p_competency_rating not in ('satisfactory', 'needs_improvement', 'unsatisfactory') then
    raise exception 'competency_rating_required: must be satisfactory, needs_improvement, or unsatisfactory' using errcode = '22023';
  end if;
  if p_role_performed is null or p_role_performed not in ('observed', 'assisted', 'led_under_supervision') then
    raise exception 'role_performed_required: must be observed, assisted, or led_under_supervision' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  -- S-2: Enforce job scope check
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'authz.denied.out_of_scope', 'subject_kind', 'survey_job', 'subject_id', p_job_id, 'role', v_role)::text;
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

  -- S-2: Require trainee and mentor to be actual participants or attendees on the job
  if p_trainee_user_id <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and not exists (select 1 from survey.job_participant jp where jp.job_id = p_job_id and jp.user_id = p_trainee_user_id)
     and not exists (select 1 from survey.attendance_record ar where ar.job_id = p_job_id and ar.user_id = p_trainee_user_id) then
    raise exception 'trainee_not_job_participant: trainee must be assigned or have recorded attendance on the job' using errcode = '22023';
  end if;

  if p_mentor_user_id <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and not exists (select 1 from survey.job_participant jp where jp.job_id = p_job_id and jp.user_id = p_mentor_user_id)
     and not exists (select 1 from survey.attendance_record ar where ar.job_id = p_job_id and ar.user_id = p_mentor_user_id) then
    raise exception 'mentor_not_job_participant: mentor must be assigned or have recorded attendance on the job' using errcode = '22023';
  end if;

  -- S-2: Require mentor to hold an active qualification for the qualification code being trained
  if not exists (
    select 1
      from qual.staff_qualification sq
     where sq.user_id = p_mentor_user_id
       and sq.qualification_code = p_qualification_code
       and sq.status = 'active'
       and sq.revoked_at is null
       and sq.valid @> now()
  ) then
    raise exception 'mentor_not_qualified: mentor must hold an active qualification for %', p_qualification_code using errcode = '42501';
  end if;

  if v_sign then
    if v_uid = p_trainee_user_id then
      raise exception 'cannot_sign_off_own_training' using errcode = '42501';
    end if;
    -- S-2: Restrict technical sign-off to the qualified mentor or technical manager/compliance (not HR/training)
    if v_uid <> p_mentor_user_id and v_role not in ('int_manager', 'int_compliance') then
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
    p_role_performed,
    p_competency_rating,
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
  int_surveyor, int_auditor, int_coordinator, int_manager, int_hr, int_training, int_compliance;

create function api.practical_training_log_sign_off(
  p_id uuid,
  p_competency_rating text default null,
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
  perform private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_manager', 'int_compliance']);

  if p_competency_rating is null or p_competency_rating not in ('satisfactory', 'needs_improvement', 'unsatisfactory') then
    raise exception 'competency_rating_required: must be satisfactory, needs_improvement, or unsatisfactory' using errcode = '22023';
  end if;

  select * into v_row from qual.practical_training_log where id = p_id for update;
  if not found then
    raise exception 'practical_training_log_not_found' using errcode = 'P0002';
  end if;

  if not private.can_read_job(v_row.job_id) then
    raise exception 'out_of_scope' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'authz.denied.out_of_scope', 'subject_kind', 'survey_job', 'subject_id', v_row.job_id, 'role', v_role)::text;
  end if;

  if v_row.signed_off_at is not null then
    raise exception 'practical_training_already_signed' using errcode = '22023';
  end if;

  if v_uid = v_row.trainee_user_id then
    raise exception 'cannot_sign_off_own_training' using errcode = '42501';
  end if;

  if v_uid <> v_row.mentor_user_id and v_role not in ('int_manager', 'int_compliance') then
    raise exception 'only_mentor_or_manager_can_sign_off' using errcode = '42501';
  end if;

  select coalesce(j.handling_unit_id, j.office_unit_id) into v_unit from survey.job j where j.id = v_row.job_id;

  perform private.set_change_context(coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training signed off'));

  update qual.practical_training_log
     set competency_rating = p_competency_rating,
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
  int_surveyor, int_auditor, int_manager, int_compliance;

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
  mr.review_status,
  mr.reviewed_by,
  case when mr.reviewed_by is not null then private.user_display_name(mr.reviewed_by) else null end as reviewed_by_name,
  mr.reviewed_at,
  mr.review_notes,
  mr.created_at
from qual.activity_monitoring_record mr
left join survey.job j on j.id = mr.job_id
left join qual.qualification q on q.code = mr.qualification_code;

grant select on api.activity_monitoring_records to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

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
  perform private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_manager', 'int_hr', 'int_training', 'int_compliance']);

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
  int_surveyor, int_auditor, int_manager, int_hr, int_training, int_compliance;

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
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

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
  perform private.assert_role_in(array['int_hr', 'int_compliance', 'int_training']);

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
  perform private.assert_role_in(array['int_hr', 'int_compliance', 'int_training']);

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
  if v_role not in ('int_hr', 'int_training', 'int_compliance', 'int_manager', 'int_sysadmin') and v_uid <> p_user_id then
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
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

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
     and v_role not in ('int_hr', 'int_training', 'int_compliance', 'int_sysadmin')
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
    'profile', coalesce((
      select jsonb_build_object(
        'is_exclusive', cp.is_exclusive,
        'academic_qualification', cp.academic_qualification,
        'prior_maritime_years', cp.prior_maritime_years,
        'prior_ro_name', cp.prior_ro_name,
        'english_proficiency_verified', cp.english_proficiency_verified,
        'english_proficiency_note', cp.english_proficiency_note,
        'entry_verified_at', cp.entry_verified_at,
        'is_authorized_trainer', cp.is_authorized_trainer,
        'is_authorized_tutor', cp.is_authorized_tutor,
        'is_authorized_monitor', cp.is_authorized_monitor,
        'monitoring_interval_months', cp.monitoring_interval_months,
        'grace_period_months', cp.grace_period_months
      )
      from qual.staff_competency_profile cp
      where cp.user_id = p_user_id
    ), jsonb_build_object(
      'is_exclusive', true,
      'english_proficiency_verified', false,
      'monitoring_interval_months', 24,
      'grace_period_months', 3,
      'is_authorized_trainer', false,
      'is_authorized_tutor', false,
      'is_authorized_monitor', false
    )),
    'qualifications', v_quals,
    'flagAuthorizations', v_flags,
    'trainingRecords', v_training,
    'practicalLogs', v_practical,
    'monitoringRecords', v_monitoring,
    'matrix', v_matrix,
    'trainingPlans', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', tp.id,
        'title', tp.title,
        'plan_kind', tp.plan_kind,
        'status', tp.status,
        'target_completion_date', tp.target_completion_date,
        'assigned_tutor_name', case when tp.assigned_tutor_id is not null then private.user_display_name(tp.assigned_tutor_id) else null end,
        'completed_at', tp.completed_at
      ) order by tp.created_at desc)
      from qual.training_plan tp
      where tp.user_id = p_user_id
    ), '[]'::jsonb),
    'courseEnrollments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sce.id,
        'course_code', sce.course_code,
        'course_title', tc.title,
        'enrollment_reason', sce.enrollment_reason,
        'due_date', sce.due_date,
        'grace_until', sce.grace_until,
        'status', sce.status,
        'completed_at', sce.completed_at
      ) order by sce.due_date nulls last, sce.created_at desc)
      from qual.staff_course_enrollment sce
      join qual.training_course tc on tc.code = sce.course_code
      where sce.user_id = p_user_id
    ), '[]'::jsonb),
    'remedialCases', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', rc.id,
        'source_type', rc.source_type,
        'affected_row_codes', rc.affected_row_codes,
        'status', rc.status,
        'reason', rc.reason,
        'opened_by_role', rc.opened_by_role,
        'created_at', rc.created_at,
        'closed_at', rc.closed_at
      ) order by rc.created_at desc)
      from qual.remedial_case rc
      where rc.user_id = p_user_id
    ), '[]'::jsonb)
  );
end;
$$;

revoke all on function api.staff_competency_dossier(uuid) from public;
grant execute on function api.staff_competency_dossier(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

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
  perform private.assert_role_in(array['int_hr', 'int_compliance', 'int_training']);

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
     where ra.db_role in ('int_hr', 'int_compliance', 'int_training')
       and ra.revoked_at is null
       and ra.valid @> now()
       and u.status = 'active'
       and u.email is not null;

    -- C-6: Fan out one outbox row per recipient so retries never duplicate emails to earlier recipients.
    with inserted as (
      insert into core.outbox (kind, payload, enqueued_by)
      select
        'qual_expiry_reminder',
        jsonb_build_object(
          'within_days', v_days,
          'recipient', rec.email,
          'expiring_qualifications', v_expiring_quals,
          'expiring_flags', v_expiring_flags,
          'expiring_matrix_entries', v_expiring_matrix,
          'due_monitoring', v_due_monitoring,
          'total_items', v_count
        ),
        private.uid()
      from unnest(v_recipients) with ordinality as rec(email, ord)
      returning id
    )
    select id into v_outbox_id from inserted order by id desc limit 1;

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
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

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
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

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
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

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
     and v_role not in ('int_hr', 'int_training', 'int_compliance', 'int_sysadmin')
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
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function api.staff_matrix_save(
  p_user_id uuid,
  p_changes jsonb,
  p_reason text,
  p_basis_type text default 'training_and_practical',
  p_evidence_note text default null,
  p_expected_row_version integer default null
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
  -- S-1: Remove int_sysadmin from qualification matrix authority
  perform private.assert_role_in(array['int_hr', 'int_training', 'int_compliance']);

  if v_uid = p_user_id then
    raise exception 'four_eyes_violation: cannot modify own qualification matrix' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if p_basis_type not in ('training_and_practical', 'grandfathered', 'prior_ro_transfer', 'compliance_override') then
    raise exception 'invalid_basis_type' using errcode = '22023';
  end if;

  -- S-1: compliance_override and grandfathered must go through four-eyes privileged_change approval
  if p_basis_type in ('compliance_override', 'grandfathered') then
    raise exception 'privileged_change_required: % requires four-eyes privileged change approval', p_basis_type using errcode = '42501';
  end if;

  if p_expected_row_version is not null and exists (
    select 1 from qual.staff_matrix_entry e
     where e.user_id = p_user_id
       and e.revoked_at is null
       and e.valid @> now()
       and e.row_version <> p_expected_row_version
  ) then
    raise exception 'stale_row_version' using errcode = '40001';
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

    -- Block reactivating a cell that is locked under an open corrective remedial case
    if v_level is not null and exists (
      select 1
        from qual.staff_matrix_entry sme
        join qual.remedial_case rc on rc.id = sme.remedial_case_id
       where sme.user_id = p_user_id
         and sme.row_code = v_row_code
         and sme.col_code = v_col_code
         and sme.status = 'suspended'
         and sme.revoked_at is null
         and rc.status <> 'closed'
    ) then
      raise exception 'remedial_hold_active: %:%', v_row_code, v_col_code using errcode = '22023';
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

revoke all on function api.staff_matrix_save(uuid, jsonb, text, text, text, integer) from public;
grant execute on function api.staff_matrix_save(uuid, jsonb, text, text, text, integer) to
  int_hr, int_training, int_compliance;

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
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_sysadmin']);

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
  int_training, int_compliance, int_sysadmin;

-- =============================================================================
-- Phase 5: RO Code Training Plans, T/P Modules, Auto-Enrollment,
--          2-Year Monitoring + 3-Month Grace Auto-Suspension & Remedial Cases
-- =============================================================================

create view api.qual_training_modules
with (security_invoker = true) as
select
  m.code,
  m.module_type,
  m.title,
  m.description,
  m.ro_code_ref,
  m.evaluation_criteria,
  m.is_general,
  m.min_exam_score,
  m.min_practical_count,
  m.active,
  coalesce((
    select array_agg(mc.course_code order by mc.course_code)
      from qual.module_course_map mc
     where mc.module_code = m.code
  ), '{}'::text[]) as course_codes,
  coalesce((
    select array_agg(distinct mr.row_code order by mr.row_code)
      from qual.matrix_row_module_map mr
     where mr.module_code = m.code
  ), '{}'::text[]) as matrix_row_codes,
  coalesce((
    select array_agg(d.prerequisite_module_code order by d.prerequisite_module_code)
      from qual.training_module_dependency d
     where d.module_code = m.code
  ), '{}'::text[]) as prerequisite_codes
from qual.training_module m
order by m.module_type desc, m.is_general desc, m.code;

grant select on api.qual_training_modules to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create view api.qual_training_module_dependencies
with (security_invoker = true) as
select
  d.module_code,
  m.title as module_title,
  m.module_type,
  d.prerequisite_module_code,
  pm.title as prerequisite_title,
  pm.module_type as prerequisite_type,
  d.dependency_kind
from qual.training_module_dependency d
join qual.training_module m on m.code = d.module_code
join qual.training_module pm on pm.code = d.prerequisite_module_code
order by d.module_code, d.prerequisite_module_code;

grant select on api.qual_training_module_dependencies to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create view api.qual_matrix_row_module_maps
with (security_invoker = true) as
select
  mm.row_code,
  r.label as row_label,
  r.section,
  mm.col_code,
  mm.module_code,
  m.title as module_title,
  m.module_type
from qual.matrix_row_module_map mm
join qual.matrix_row r on r.code = mm.row_code
join qual.training_module m on m.code = mm.module_code
order by r.section, r.sort_order, mm.col_code, m.module_type desc, mm.module_code;

grant select on api.qual_matrix_row_module_maps to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create view api.qual_training_plans
with (security_invoker = true) as
select
  tp.id,
  tp.user_id,
  private.user_display_name(tp.user_id) as staff_name,
  tp.title,
  tp.plan_kind,
  tp.status,
  tp.target_completion_date,
  tp.assigned_tutor_id,
  case when tp.assigned_tutor_id is not null then private.user_display_name(tp.assigned_tutor_id) else null end as assigned_tutor_name,
  tp.prepared_by,
  private.user_display_name(tp.prepared_by) as prepared_by_name,
  tp.approved_by,
  case when tp.approved_by is not null then private.user_display_name(tp.approved_by) else null end as approved_by_name,
  tp.approved_at,
  tp.rejection_reason,
  tp.completed_at,
  tp.notes,
  tp.created_at,
  (select count(*)::int from qual.training_plan_target t where t.plan_id = tp.id) as target_count,
  (select count(*)::int from qual.training_plan_target t where t.plan_id = tp.id and t.status = 'granted') as granted_count,
  (select count(*)::int from qual.staff_module_enrollment e where e.plan_id = tp.id) as module_count,
  (select count(*)::int from qual.staff_module_enrollment e where e.plan_id = tp.id and e.status in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')) as completed_module_count
from qual.training_plan tp
order by tp.created_at desc;

grant select on api.qual_training_plans to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create view api.qual_course_enrollments
with (security_invoker = true) as
select
  sce.id,
  sce.user_id,
  private.user_display_name(sce.user_id) as staff_name,
  sce.course_code,
  tc.title as course_title,
  sce.plan_id,
  sce.module_code,
  sce.remedial_case_id,
  sce.enrollment_reason,
  sce.affected_row_codes,
  sce.due_date,
  sce.grace_until,
  sce.status,
  sce.completed_record_id,
  sce.completed_at,
  private.user_display_name(sce.enrolled_by) as enrolled_by_name,
  sce.created_at
from qual.staff_course_enrollment sce
join qual.training_course tc on tc.code = sce.course_code
order by sce.due_date nulls last, sce.created_at desc;

grant select on api.qual_course_enrollments to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create view api.qual_remedial_cases
with (security_invoker = true) as
select
  rc.id,
  rc.user_id,
  private.user_display_name(rc.user_id) as staff_name,
  rc.source_type,
  rc.job_id,
  rc.affected_row_codes,
  rc.suspend_immediately,
  rc.status,
  rc.opened_by,
  private.user_display_name(rc.opened_by) as opened_by_name,
  rc.opened_by_role,
  rc.reason,
  rc.probation_monitoring_months,
  rc.reinstatement_proposed_by,
  case when rc.reinstatement_proposed_by is not null then private.user_display_name(rc.reinstatement_proposed_by) else null end as reinstatement_proposed_by_name,
  rc.reinstatement_proposed_at,
  rc.reinstatement_proposal_notes,
  rc.closed_by,
  case when rc.closed_by is not null then private.user_display_name(rc.closed_by) else null end as closed_by_name,
  rc.closed_at,
  rc.closure_notes,
  rc.created_at,
  (select count(*)::int from qual.remedial_requirement rr where rr.case_id = rc.id) as total_requirements,
  (select count(*)::int from qual.remedial_requirement rr where rr.case_id = rc.id and rr.status = 'completed') as completed_requirements
from qual.remedial_case rc
order by rc.created_at desc;

grant select on api.qual_remedial_cases to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- 1. Surveyor RO Code Entry Profile, Exclusivity & Trainer/Tutor/Monitor Designations
create function api.staff_competency_profile_upsert(
  p_user_id uuid,
  p_is_exclusive boolean default true,
  p_academic_qualification text default null,
  p_prior_maritime_years numeric default null,
  p_prior_ro_name text default null,
  p_verify_entry boolean default false,
  p_is_authorized_trainer boolean default false,
  p_is_authorized_tutor boolean default false,
  p_is_authorized_monitor boolean default false,
  p_monitoring_interval_months int default 24,
  p_grace_period_months int default 3,
  p_notes text default null,
  p_reason text default 'Competency profile updated',
  p_english_proficiency_verified boolean default false,
  p_english_proficiency_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_hr']);

  if p_verify_entry and v_uid = p_user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Competency profile updated'));

  insert into qual.staff_competency_profile (
    user_id, is_exclusive, academic_qualification, prior_maritime_years, prior_ro_name,
    english_proficiency_verified, english_proficiency_note,
    entry_verified_at, entry_verified_by,
    is_authorized_trainer, is_authorized_tutor, is_authorized_monitor,
    monitoring_interval_months, grace_period_months, notes
  ) values (
    p_user_id,
    coalesce(p_is_exclusive, true),
    nullif(trim(coalesce(p_academic_qualification, '')), ''),
    p_prior_maritime_years,
    nullif(trim(coalesce(p_prior_ro_name, '')), ''),
    coalesce(p_english_proficiency_verified, false),
    nullif(trim(coalesce(p_english_proficiency_note, '')), ''),
    case when p_verify_entry then now() else null end,
    case when p_verify_entry then v_uid else null end,
    coalesce(p_is_authorized_trainer, false),
    coalesce(p_is_authorized_tutor, false),
    coalesce(p_is_authorized_monitor, false),
    coalesce(p_monitoring_interval_months, 24),
    coalesce(p_grace_period_months, 3),
    nullif(trim(coalesce(p_notes, '')), '')
  )
  on conflict (user_id) do update set
    is_exclusive = excluded.is_exclusive,
    academic_qualification = excluded.academic_qualification,
    prior_maritime_years = excluded.prior_maritime_years,
    prior_ro_name = excluded.prior_ro_name,
    english_proficiency_verified = excluded.english_proficiency_verified,
    english_proficiency_note = excluded.english_proficiency_note,
    entry_verified_at = coalesce(excluded.entry_verified_at, qual.staff_competency_profile.entry_verified_at),
    entry_verified_by = coalesce(excluded.entry_verified_by, qual.staff_competency_profile.entry_verified_by),
    is_authorized_trainer = excluded.is_authorized_trainer,
    is_authorized_tutor = excluded.is_authorized_tutor,
    is_authorized_monitor = excluded.is_authorized_monitor,
    monitoring_interval_months = excluded.monitoring_interval_months,
    grace_period_months = excluded.grace_period_months,
    notes = excluded.notes;

  perform private.emit_event(
    'qual.profile.updated', 'success', 'app_user', p_user_id, null,
    coalesce(nullif(trim(p_reason), ''), 'Competency profile updated'),
    jsonb_build_object(
      'is_exclusive', coalesce(p_is_exclusive, true),
      'is_authorized_trainer', coalesce(p_is_authorized_trainer, false),
      'is_authorized_tutor', coalesce(p_is_authorized_tutor, false),
      'is_authorized_monitor', coalesce(p_is_authorized_monitor, false),
      'monitoring_interval_months', coalesce(p_monitoring_interval_months, 24),
      'grace_period_months', coalesce(p_grace_period_months, 3)
    )
  );

  return p_user_id;
end;
$$;

revoke all on function api.staff_competency_profile_upsert(uuid, boolean, text, numeric, text, boolean, boolean, boolean, boolean, int, int, text, text, boolean, text) from public;
grant execute on function api.staff_competency_profile_upsert(uuid, boolean, text, numeric, text, boolean, boolean, boolean, boolean, int, int, text, text, boolean, text) to
  int_training, int_compliance, int_hr;

-- 2. Upsert RO Code T/P Training Module + course & matrix row mappings
create function api.training_module_upsert(
  p_code text,
  p_module_type text,
  p_title text,
  p_description text default null,
  p_ro_code_ref text default null,
  p_is_general boolean default false,
  p_min_exam_score numeric default 80.00,
  p_min_practical_count int default 0,
  p_course_codes text[] default null,
  p_matrix_row_codes text[] default null,
  p_reason text default 'Training module updated',
  p_evaluation_criteria text default null,
  p_prerequisite_module_codes text[] default '{}'
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_code text := upper(trim(coalesce(p_code, '')));
  v_cc text;
  v_rc text;
  v_pre text;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance']);

  if v_code = '' or p_title is null or length(trim(p_title)) < 2 then
    raise exception 'invalid_training_module' using errcode = '22023';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Training module updated'));

  insert into qual.training_module (
    code, module_type, title, description, ro_code_ref, evaluation_criteria, is_general, min_exam_score, min_practical_count
  ) values (
    v_code, p_module_type, trim(p_title), nullif(trim(coalesce(p_description, '')), ''),
    nullif(trim(coalesce(p_ro_code_ref, '')), ''),
    nullif(trim(coalesce(p_evaluation_criteria, '')), ''),
    coalesce(p_is_general, false),
    coalesce(p_min_exam_score, 80.00),
    coalesce(p_min_practical_count, 0)
  )
  on conflict (code) do update set
    module_type = excluded.module_type,
    title = excluded.title,
    description = excluded.description,
    ro_code_ref = excluded.ro_code_ref,
    evaluation_criteria = coalesce(excluded.evaluation_criteria, qual.training_module.evaluation_criteria),
    is_general = excluded.is_general,
    min_exam_score = excluded.min_exam_score,
    min_practical_count = excluded.min_practical_count,
    active = true;

  if p_course_codes is not null then
    delete from qual.module_course_map where module_code = v_code;
    foreach v_cc in array p_course_codes loop
      if trim(v_cc) <> '' then
        insert into qual.module_course_map (module_code, course_code, is_mandatory)
        values (v_code, upper(trim(v_cc)), true)
        on conflict do nothing;
      end if;
    end loop;
  end if;

  if p_matrix_row_codes is not null then
    delete from qual.matrix_row_module_map where module_code = v_code;
    foreach v_rc in array p_matrix_row_codes loop
      if trim(v_rc) <> '' then
        insert into qual.matrix_row_module_map (row_code, col_code, module_code, min_target_level)
        values (upper(trim(v_rc)), '*', v_code, 'Q')
        on conflict do nothing;
      end if;
    end loop;
  end if;

  if p_prerequisite_module_codes is not null then
    delete from qual.training_module_dependency where module_code = v_code;
    foreach v_pre in array p_prerequisite_module_codes loop
      if trim(v_pre) <> '' then
        insert into qual.training_module_dependency (module_code, prerequisite_module_code, dependency_kind)
        values (v_code, upper(trim(v_pre)), 'strict')
        on conflict do nothing;
      end if;
    end loop;
  end if;

  perform private.emit_event(
    'qual.module.upserted', 'success', 'training_module', null, null,
    coalesce(nullif(trim(p_reason), ''), 'Training module updated'),
    jsonb_build_object('code', v_code, 'module_type', p_module_type, 'title', trim(p_title))
  );

  return v_code;
end;
$$;

revoke all on function api.training_module_upsert(text, text, text, text, text, boolean, numeric, int, text[], text[], text, text, text[]) from public;
grant execute on function api.training_module_upsert(text, text, text, text, text, boolean, numeric, int, text[], text[], text, text, text[]) to
  int_training, int_compliance;

-- 3. Create Onboarding / Expansion Training Plan & Auto-Enroll Modules + Courses
create function api.training_plan_create(
  p_user_id uuid,
  p_title text,
  p_plan_kind text default 'onboarding',
  p_targets jsonb default '[]'::jsonb,
  p_target_completion_date date default null,
  p_assigned_tutor_id uuid default null,
  p_notes text default null,
  p_require_approval boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_target_unit uuid;
  v_plan_id uuid;
  v_item jsonb;
  v_row_code text;
  v_col_code text;
  v_target_level text;
  v_row_codes text[] := '{}';
  v_mod record;
  v_course record;
  v_existing_rec_id uuid;
  v_enrolled_modules int := 0;
  v_enrolled_courses int := 0;
  v_grace_months int := 3;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_manager']);

  if p_user_id = v_uid then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if p_title is null or length(trim(p_title)) < 3 then
    raise exception 'title_required' using errcode = '22023';
  end if;

  if jsonb_typeof(p_targets) <> 'array' or jsonb_array_length(p_targets) = 0 then
    raise exception 'targets_required' using errcode = '22023';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = p_user_id and sp.valid @> now()
   limit 1;

  if v_role = 'int_manager' and v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  end if;

  select coalesce(cp.grace_period_months, 3) into v_grace_months
    from qual.staff_competency_profile cp
   where cp.user_id = p_user_id;

  perform private.set_change_context('Training plan created: ' || trim(p_title));

  insert into qual.training_plan (
    user_id, title, plan_kind, status, target_completion_date,
    assigned_tutor_id, prepared_by, approved_by, approved_at, notes
  ) values (
    p_user_id, trim(p_title), coalesce(p_plan_kind, 'onboarding'),
    case when coalesce(p_require_approval, true) then 'pending_approval' else 'active' end,
    p_target_completion_date, p_assigned_tutor_id,
    v_uid, null, null, nullif(trim(coalesce(p_notes, '')), '')
  )
  returning id into v_plan_id;

  for v_item in select * from jsonb_array_elements(p_targets) loop
    v_row_code := upper(trim(coalesce(v_item->>'row_code', '')));
    v_col_code := upper(trim(coalesce(v_item->>'col_code', '')));
    v_target_level := upper(trim(coalesce(v_item->>'target_level', 'Q')));

    if v_row_code = '' or v_col_code = '' then
      raise exception 'invalid_target_cell' using errcode = '22023';
    end if;

    insert into qual.training_plan_target (plan_id, row_code, col_code, target_level, status)
    values (v_plan_id, v_row_code, v_col_code, v_target_level, 'in_progress')
    on conflict (plan_id, row_code, col_code) do nothing;

    if not (v_row_code = any(v_row_codes)) then
      v_row_codes := array_append(v_row_codes, v_row_code);
    end if;
  end loop;

  for v_mod in
    with recursive direct_mods(code) as (
      select distinct m.code
        from qual.training_module m
       where m.active
         and (
           (coalesce(p_plan_kind, 'onboarding') = 'onboarding' and m.is_general)
           or exists (
             select 1
               from qual.training_plan_target t
               join qual.matrix_row_module_map mm
                 on mm.row_code = t.row_code
                and mm.col_code in ('*', t.col_code)
              where t.plan_id = v_plan_id
                and mm.module_code = m.code
           )
         )
    ),
    transitive_mods(code) as (
      select code from direct_mods
      union
      select d.prerequisite_module_code
        from qual.training_module_dependency d
        join transitive_mods tm on tm.code = d.module_code
        join qual.training_module pm on pm.code = d.prerequisite_module_code and pm.active
       where d.dependency_kind = 'strict'
    )
    select distinct m.code, m.module_type,
      exists (
        select 1
          from qual.staff_module_enrollment prev
         where prev.user_id = p_user_id
           and prev.module_code = m.code
           and prev.status in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')
      ) as already_completed
      from transitive_mods tm
      join qual.training_module m on m.code = tm.code
     order by m.module_type desc, m.code
  loop
    insert into qual.staff_module_enrollment (
      plan_id, user_id, module_code, status, exemption_reason
    ) values (
      v_plan_id, p_user_id, v_mod.code,
      case when v_mod.already_completed then 'exempted_prior_ro' else 'enrolled' end,
      case when v_mod.already_completed then 'Carried forward from prior completed module record' else null end
    )
    on conflict do nothing;
    v_enrolled_modules := v_enrolled_modules + 1;

    if v_mod.already_completed then
      continue;
    end if;

    for v_course in
      select mc.course_code, tc.id as course_id
        from qual.module_course_map mc
        join qual.training_course tc on tc.code = mc.course_code and tc.active is true
       where mc.module_code = v_mod.code
    loop
      select str.id into v_existing_rec_id
        from qual.staff_training_record str
       where str.user_id = p_user_id
         and str.course_id = v_course.course_id
         and str.status = 'verified'
         and (str.valid_until is null or str.valid_until >= current_date)
       order by str.completed_on desc
       limit 1;

      insert into qual.staff_course_enrollment (
        user_id, course_code, plan_id, module_code, enrollment_reason,
        due_date, grace_until, status, completed_record_id, completed_at, enrolled_by
      ) values (
        p_user_id, v_course.course_code, v_plan_id, v_mod.code, 'training_plan',
        p_target_completion_date,
        case when p_target_completion_date is not null then (p_target_completion_date + make_interval(months => coalesce(v_grace_months, 3)))::date else null end,
        case when v_existing_rec_id is not null then 'completed' else 'enrolled' end,
        v_existing_rec_id,
        case when v_existing_rec_id is not null then now() else null end,
        v_uid
      );
      v_enrolled_courses := v_enrolled_courses + 1;
    end loop;
  end loop;

  perform private.emit_event(
    'qual.training_plan.created', 'success', 'training_plan', v_plan_id, v_target_unit,
    trim(p_title),
    jsonb_build_object(
      'user_id', p_user_id,
      'plan_kind', coalesce(p_plan_kind, 'onboarding'),
      'target_count', jsonb_array_length(p_targets),
      'enrolled_modules', v_enrolled_modules,
      'enrolled_courses', v_enrolled_courses
    )
  );

  return jsonb_build_object(
    'plan_id', v_plan_id,
    'enrolled_modules', v_enrolled_modules,
    'enrolled_courses', v_enrolled_courses
  );
end;
$$;

revoke all on function api.training_plan_create(uuid, text, text, jsonb, date, uuid, text, boolean) from public;
grant execute on function api.training_plan_create(uuid, text, text, jsonb, date, uuid, text, boolean) to
  int_training, int_compliance, int_manager;

-- 4. Fetch full Training Plan detail
create function api.training_plan_get(p_plan_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_plan qual.training_plan;
begin
  select * into v_plan from qual.training_plan where id = p_plan_id;
  if not found then
    raise exception 'training_plan_not_found' using errcode = 'P0002';
  end if;

  if v_uid <> v_plan.user_id
     and v_uid <> coalesce(v_plan.assigned_tutor_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and v_role not in ('int_training', 'int_compliance', 'int_hr', 'int_manager', 'int_sysadmin')
  then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  return jsonb_build_object(
    'plan', jsonb_build_object(
      'id', v_plan.id,
      'user_id', v_plan.user_id,
      'staff_name', private.user_display_name(v_plan.user_id),
      'title', v_plan.title,
      'plan_kind', v_plan.plan_kind,
      'status', v_plan.status,
      'target_completion_date', v_plan.target_completion_date,
      'assigned_tutor_id', v_plan.assigned_tutor_id,
      'assigned_tutor_name', case when v_plan.assigned_tutor_id is not null then private.user_display_name(v_plan.assigned_tutor_id) else null end,
      'prepared_by', v_plan.prepared_by,
      'prepared_by_name', private.user_display_name(v_plan.prepared_by),
      'approved_by', v_plan.approved_by,
      'approved_by_name', case when v_plan.approved_by is not null then private.user_display_name(v_plan.approved_by) else null end,
      'approved_at', v_plan.approved_at,
      'rejection_reason', v_plan.rejection_reason,
      'notes', v_plan.notes,
      'created_at', v_plan.created_at,
      'completed_at', v_plan.completed_at
    ),
    'targets', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', t.id,
        'row_code', t.row_code,
        'row_label', r.label,
        'section', r.section,
        'col_code', t.col_code,
        'target_level', t.target_level,
        'status', t.status,
        'recommended_by', t.recommended_by,
        'recommended_by_name', case when t.recommended_by is not null then private.user_display_name(t.recommended_by) else null end,
        'recommended_at', t.recommended_at,
        'recommendation_notes', t.recommendation_notes,
        'granted_by', t.granted_by,
        'granted_by_name', case when t.granted_by is not null then private.user_display_name(t.granted_by) else null end,
        'granted_at', t.granted_at
      ) order by r.section, r.sort_order, t.col_code)
      from qual.training_plan_target t
      join qual.matrix_row r on r.code = t.row_code
      where t.plan_id = p_plan_id
    ), '[]'::jsonb),
    'modules', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', e.id,
        'module_code', e.module_code,
        'module_type', m.module_type,
        'title', m.title,
        'ro_code_ref', m.ro_code_ref,
        'evaluation_criteria', m.evaluation_criteria,
        'prerequisite_codes', coalesce((
          select array_agg(d.prerequisite_module_code order by d.prerequisite_module_code)
            from qual.training_module_dependency d
           where d.module_code = m.code
             and d.dependency_kind = 'strict'
        ), '{}'::text[]),
        'min_exam_score', m.min_exam_score,
        'min_practical_count', m.min_practical_count,
        'status', e.status,
        'exam_date', e.exam_date,
        'exam_score', e.exam_score,
        'exam_method', e.exam_method,
        'examined_by_name', case when e.examined_by is not null then private.user_display_name(e.examined_by) else null end,
        'examined_at', e.examined_at,
        'exam_remarks', e.exam_remarks,
        'tutor_confirmed_by_name', case when e.tutor_confirmed_by is not null then private.user_display_name(e.tutor_confirmed_by) else null end,
        'tutor_confirmed_at', e.tutor_confirmed_at,
        'tutor_remarks', e.tutor_remarks,
        'short_term_eval_notes', e.short_term_eval_notes,
        'exemption_reason', e.exemption_reason,
        'exemption_requested_by', e.exemption_requested_by,
        'exemption_requested_by_name', case when e.exemption_requested_by is not null then private.user_display_name(e.exemption_requested_by) else null end,
        'exemption_requested_at', e.exemption_requested_at,
        'exempted_by_name', case when e.exempted_by is not null then private.user_display_name(e.exempted_by) else null end,
        'signed_off_practical_count', (
          select count(*)::int
            from qual.practical_training_log ptl
           where ptl.trainee_user_id = v_plan.user_id
             and ptl.signed_off_at is not null
             and (
               ptl.module_code = e.module_code
               or ptl.matrix_row_code in (
                 select mm.row_code from qual.matrix_row_module_map mm where mm.module_code = e.module_code
               )
             )
        )
      ) order by m.module_type desc, m.is_general desc, m.code)
      from qual.staff_module_enrollment e
      join qual.training_module m on m.code = e.module_code
      where e.plan_id = p_plan_id
    ), '[]'::jsonb),
    'courses', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sce.id,
        'course_code', sce.course_code,
        'course_title', tc.title,
        'module_code', sce.module_code,
        'due_date', sce.due_date,
        'grace_until', sce.grace_until,
        'status', sce.status,
        'completed_at', sce.completed_at
      ) order by sce.module_code, sce.course_code)
      from qual.staff_course_enrollment sce
      join qual.training_course tc on tc.code = sce.course_code
      where sce.plan_id = p_plan_id
    ), '[]'::jsonb)
  );
end;
$$;

revoke all on function api.training_plan_get(uuid) from public;
grant execute on function api.training_plan_get(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;


-- 5. Trainer Examination of Theoretical (T) Module
create function api.training_module_examine(
  p_enrollment_id uuid,
  p_exam_date date,
  p_exam_score numeric,
  p_exam_method text default 'written',
  p_passed boolean default true,
  p_remarks text default null,
  p_short_term_eval_notes text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_enr qual.staff_module_enrollment;
  v_mod qual.training_module;
  v_is_trainer boolean := false;
  v_incomplete_courses int := 0;
  v_missing_prereqs text;
  v_new_status text;
begin
  select * into v_enr from qual.staff_module_enrollment where id = p_enrollment_id for update;
  if not found then
    raise exception 'module_enrollment_not_found' using errcode = 'P0002';
  end if;

  select * into v_mod from qual.training_module where code = v_enr.module_code;
  if v_mod.module_type <> 'T' then
    raise exception 'module_is_not_theoretical' using errcode = '22023';
  end if;

  if v_uid = v_enr.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if v_enr.plan_id is not null and exists (
    select 1 from qual.training_plan tp where tp.id = v_enr.plan_id and tp.status in ('draft', 'pending_approval', 'rejected', 'cancelled')
  ) then
    raise exception 'training_plan_not_approved' using errcode = '22023';
  end if;

  select coalesce(cp.is_authorized_trainer, false) into v_is_trainer
    from qual.staff_competency_profile cp
   where cp.user_id = v_uid;

  if v_role not in ('int_training', 'int_compliance') and not coalesce(v_is_trainer, false) then
    raise exception 'trainer_authority_required' using errcode = '42501';
  end if;

  if p_passed is null then
    raise exception 'exam_passed_flag_required' using errcode = '22023';
  end if;

  if p_passed is true then
    -- RO Code Appendix 2 & IACS PR 7: enforce strict prerequisite modules before examination
    select string_agg(d.prerequisite_module_code, ', ' order by d.prerequisite_module_code)
      into v_missing_prereqs
      from qual.training_module_dependency d
     where d.module_code = v_enr.module_code
       and d.dependency_kind = 'strict'
       and not exists (
         select 1
           from qual.staff_module_enrollment pe
          where pe.user_id = v_enr.user_id
            and pe.module_code = d.prerequisite_module_code
            and pe.status in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')
       );

    if v_missing_prereqs is not null then
      raise exception 'prerequisite_module_incomplete: %', v_missing_prereqs using errcode = '22023';
    end if;

    select count(*)::int into v_incomplete_courses
      from qual.staff_course_enrollment sce
     where sce.plan_id = v_enr.plan_id
       and sce.user_id = v_enr.user_id
       and sce.module_code = v_enr.module_code
       and sce.status <> 'completed'
       and sce.status <> 'waived';

    if v_incomplete_courses > 0 then
      raise exception 'mandatory_courses_incomplete: %', v_incomplete_courses using errcode = '22023';
    end if;

    if p_exam_score is null then
      raise exception 'exam_score_required' using errcode = '22023';
    end if;
    if p_exam_score < v_mod.min_exam_score then
      raise exception 'exam_score_below_pass_threshold' using errcode = '22023';
    end if;
    v_new_status := 'examined_passed';
  else
    v_new_status := 'failed';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_remarks), ''), 'T-module examined'));

  update qual.staff_module_enrollment
     set status = v_new_status,
         exam_date = coalesce(p_exam_date, current_date),
         exam_score = p_exam_score,
         exam_method = coalesce(p_exam_method, 'written'),
         examined_by = v_uid,
         examined_at = now(),
         exam_remarks = nullif(trim(coalesce(p_remarks, '')), ''),
         short_term_eval_notes = coalesce(nullif(trim(coalesce(p_short_term_eval_notes, '')), ''), short_term_eval_notes)
   where id = p_enrollment_id;

  perform qual.refresh_training_plan_targets(v_enr.plan_id);

  perform private.emit_event(
    'qual.module.examined', 'success', 'staff_module_enrollment', p_enrollment_id, null,
    coalesce(nullif(trim(p_remarks), ''), 'Theoretical module examined'),
    jsonb_build_object(
      'user_id', v_enr.user_id,
      'module_code', v_enr.module_code,
      'exam_score', p_exam_score,
      'status', v_new_status
    )
  );

  return v_new_status;
end;
$$;

revoke all on function api.training_module_examine(uuid, date, numeric, text, boolean, text, text) from public;
grant execute on function api.training_module_examine(uuid, date, numeric, text, boolean, text, text) to
  int_training, int_compliance, int_manager, int_surveyor, int_auditor;

-- 6. Tutor Confirmation of Practical (P) Module
create function api.training_module_tutor_confirm(
  p_enrollment_id uuid,
  p_remarks text default null,
  p_short_term_eval_notes text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_enr qual.staff_module_enrollment;
  v_mod qual.training_module;
  v_is_tutor boolean := false;
  v_has_lead_cell boolean := false;
  v_signed_off_count int := 0;
  v_missing_prereqs text;
begin
  select * into v_enr from qual.staff_module_enrollment where id = p_enrollment_id for update;
  if not found then
    raise exception 'module_enrollment_not_found' using errcode = 'P0002';
  end if;

  select * into v_mod from qual.training_module where code = v_enr.module_code;
  if v_mod.module_type <> 'P' then
    raise exception 'module_is_not_practical' using errcode = '22023';
  end if;

  if v_uid = v_enr.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if v_enr.plan_id is not null and exists (
    select 1 from qual.training_plan tp where tp.id = v_enr.plan_id and tp.status in ('draft', 'pending_approval', 'rejected', 'cancelled')
  ) then
    raise exception 'training_plan_not_approved' using errcode = '22023';
  end if;

  select coalesce(cp.is_authorized_tutor, false) into v_is_tutor
    from qual.staff_competency_profile cp
   where cp.user_id = v_uid;

  select exists (
    select 1
      from qual.staff_matrix_entry sme
      join qual.matrix_row_module_map mm on mm.row_code = sme.row_code
     where sme.user_id = v_uid
       and mm.module_code = v_enr.module_code
       and sme.level = 'L'
       and sme.status = 'active'
       and sme.revoked_at is null
       and sme.valid @> now()
  ) into v_has_lead_cell;

  if v_role not in ('int_training', 'int_compliance', 'int_manager')
     and not coalesce(v_is_tutor, false)
     and not coalesce(v_has_lead_cell, false)
  then
    raise exception 'tutor_authority_required' using errcode = '42501';
  end if;

  -- RO Code Appendix 2 & IACS PR 7: enforce strict prerequisite modules (e.g. paired T-module) before Tutor P-module sign-off
  select string_agg(d.prerequisite_module_code, ', ' order by d.prerequisite_module_code)
    into v_missing_prereqs
    from qual.training_module_dependency d
   where d.module_code = v_enr.module_code
     and d.dependency_kind = 'strict'
     and not exists (
       select 1
         from qual.staff_module_enrollment pe
        where pe.user_id = v_enr.user_id
          and pe.module_code = d.prerequisite_module_code
          and pe.status in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')
     );

  if v_missing_prereqs is not null then
    raise exception 'prerequisite_module_incomplete: %', v_missing_prereqs using errcode = '22023';
  end if;

  select count(*)::int into v_signed_off_count
    from qual.practical_training_log ptl
   where ptl.trainee_user_id = v_enr.user_id
     and ptl.signed_off_at is not null
     and ptl.competency_rating = 'satisfactory'
     and (
       ptl.module_code = v_enr.module_code
       or ptl.matrix_row_code in (
         select mm.row_code from qual.matrix_row_module_map mm where mm.module_code = v_enr.module_code
       )
     );

  if v_signed_off_count < v_mod.min_practical_count then
    raise exception 'insufficient_practical_logs: have % need %', v_signed_off_count, v_mod.min_practical_count using errcode = '22023';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_remarks), ''), 'P-module confirmed by tutor'));

  update qual.staff_module_enrollment
     set status = 'tutor_confirmed',
         tutor_confirmed_by = v_uid,
         tutor_confirmed_at = now(),
         tutor_remarks = nullif(trim(coalesce(p_remarks, '')), ''),
         short_term_eval_notes = coalesce(nullif(trim(coalesce(p_short_term_eval_notes, '')), ''), short_term_eval_notes)
   where id = p_enrollment_id;

  perform qual.refresh_training_plan_targets(v_enr.plan_id);

  perform private.emit_event(
    'qual.module.tutor_confirmed', 'success', 'staff_module_enrollment', p_enrollment_id, null,
    coalesce(nullif(trim(p_remarks), ''), 'Practical module confirmed by tutor'),
    jsonb_build_object(
      'user_id', v_enr.user_id,
      'module_code', v_enr.module_code,
      'signed_off_practical_count', v_signed_off_count
    )
  );

  return 'tutor_confirmed';
end;
$$;

revoke all on function api.training_module_tutor_confirm(uuid, text, text) from public;
grant execute on function api.training_module_tutor_confirm(uuid, text, text) to
  int_training, int_compliance, int_manager, int_surveyor, int_auditor;

-- 6b. IACS PR 7 §5.5 & §6: Documented Prior-Experience Credit / Plan Reduction
create function api.training_module_credit_prior_experience(
  p_enrollment_id uuid,
  p_exemption_reason text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_enr qual.staff_module_enrollment;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance']);

  if p_exemption_reason is null or length(trim(p_exemption_reason)) < 5 then
    raise exception 'exemption_reason_required' using errcode = '22023';
  end if;

  select * into v_enr from qual.staff_module_enrollment where id = p_enrollment_id for update;
  if not found then
    raise exception 'module_enrollment_not_found' using errcode = 'P0002';
  end if;

  if v_uid = v_enr.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  perform private.set_change_context('IACS PR 7 §5.5 prior-experience credit: ' || trim(p_exemption_reason));

  update qual.staff_module_enrollment
     set status = 'exempted_prior_ro',
         exemption_reason = trim(p_exemption_reason),
         exempted_by = v_uid,
         exempted_at = now()
   where id = p_enrollment_id;

  -- Waive pending training_plan course enrollments for the credited module
  update qual.staff_course_enrollment
     set status = 'waived',
         completed_at = now()
   where plan_id = v_enr.plan_id
     and user_id = v_enr.user_id
     and module_code = v_enr.module_code
     and status in ('enrolled', 'overdue');

  perform qual.refresh_training_plan_targets(v_enr.plan_id);

  perform private.emit_event(
    'qual.module.prior_experience_credited', 'success', 'staff_module_enrollment', p_enrollment_id, null,
    trim(p_exemption_reason),
    jsonb_build_object(
      'user_id', v_enr.user_id,
      'module_code', v_enr.module_code,
      'plan_id', v_enr.plan_id
    )
  );

  return 'exempted_prior_ro';
end;
$$;

revoke all on function api.training_module_credit_prior_experience(uuid, text) from public;
grant execute on function api.training_module_credit_prior_experience(uuid, text) to
  int_training, int_compliance;

-- 7. Grant Qualification Matrix Target upon completed T & P modules
create function api.training_plan_grant_target(
  p_target_id uuid,
  p_reason text default 'Training plan T and P modules completed'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_target qual.training_plan_target;
  v_plan qual.training_plan;
  v_row qual.matrix_row;
  v_incomplete int := 0;
  v_is_exclusive boolean := true;
  v_valid_until timestamptz;
  v_entry_id uuid;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance']);

  select * into v_target from qual.training_plan_target where id = p_target_id for update;
  if not found then
    raise exception 'training_plan_target_not_found' using errcode = 'P0002';
  end if;

  select * into v_plan from qual.training_plan where id = v_target.plan_id for update;
  if v_plan.status in ('draft', 'pending_approval', 'rejected', 'cancelled') then
    raise exception 'training_plan_not_approved' using errcode = '22023';
  end if;
  if v_uid = v_plan.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;
  if v_target.status <> 'recommended' or v_target.recommended_by is null then
    raise exception 'target_recommendation_required' using errcode = '22023';
  end if;
  if v_uid = v_target.recommended_by then
    raise exception 'four_eyes_violation: approver must differ from recommender' using errcode = '42501';
  end if;

  select * into v_row from qual.matrix_row where code = v_target.row_code;

  select coalesce(cp.is_exclusive, true) into v_is_exclusive
    from qual.staff_competency_profile cp
   where cp.user_id = v_plan.user_id;

  if v_row.section = 'statutory' and not coalesce(v_is_exclusive, true) and v_role <> 'int_compliance' then
    raise exception 'exclusive_surveyor_required_for_statutory' using errcode = '22023';
  end if;

  select count(*)::int into v_incomplete
    from qual.staff_module_enrollment e
    join qual.training_module m on m.code = e.module_code
   where e.plan_id = v_plan.id
     and (
       m.is_general
       or exists (
         select 1 from qual.matrix_row_module_map mm
          where mm.row_code = v_target.row_code
            and mm.module_code = e.module_code
       )
     )
     and e.status not in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro');

  if v_incomplete > 0 then
    raise exception 'required_modules_incomplete: %', v_incomplete using errcode = '22023';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Training plan target granted'));

  update qual.staff_matrix_entry e
     set status = 'revoked',
         valid = tstzrange(lower(e.valid), now(), '[)'),
         revoked_at = now(),
         revoked_by = v_uid,
         revoke_reason = 'Superseded by training plan grant'
   where e.user_id = v_plan.user_id
     and e.row_code = v_target.row_code
     and e.col_code = v_target.col_code
     and e.revoked_at is null
     and e.valid @> now();

  v_valid_until := case
    when v_row.reverification_months is not null then now() + make_interval(months => v_row.reverification_months)
    else null
  end;

  insert into qual.staff_matrix_entry (
    user_id, row_code, col_code, level, status, valid,
    basis_type, evidence_note, granted_by, grant_reason, training_plan_id
  ) values (
    v_plan.user_id, v_target.row_code, v_target.col_code, v_target.target_level, 'active',
    tstzrange(now(), v_valid_until, '[)'),
    'training_and_practical',
    'Completed training plan: ' || v_plan.title,
    v_uid,
    coalesce(nullif(trim(p_reason), ''), 'Training plan T and P modules completed'),
    v_plan.id
  )
  returning id into v_entry_id;

  update qual.training_plan_target
     set status = 'granted',
         granted_at = now(),
         granted_by = v_uid
   where id = p_target_id;

  if not exists (
    select 1 from qual.training_plan_target t
     where t.plan_id = v_plan.id and t.status <> 'granted'
  ) then
    update qual.training_plan
       set status = 'completed',
           completed_at = now()
     where id = v_plan.id;
  end if;

  perform private.emit_event(
    'qual.training_plan.target_granted', 'success', 'staff_matrix_entry', v_entry_id, null,
    coalesce(nullif(trim(p_reason), ''), 'Training plan target granted'),
    jsonb_build_object(
      'plan_id', v_plan.id,
      'user_id', v_plan.user_id,
      'row_code', v_target.row_code,
      'col_code', v_target.col_code,
      'level', v_target.target_level
    )
  );

  return v_entry_id;
end;
$$;

revoke all on function api.training_plan_grant_target(uuid, text) from public;
grant execute on function api.training_plan_grant_target(uuid, text) to
  int_training, int_compliance;

-- 8. Batch-Enroll Mandatory Refresher / Regulatory Update Courses (3-month default grace)
create function api.course_enrollment_batch_assign(
  p_course_code text,
  p_enrollment_reason text default 'refresher',
  p_affected_row_codes text[] default '{}',
  p_due_date date default null,
  p_user_ids uuid[] default null
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_course_code text := upper(trim(coalesce(p_course_code, '')));
  v_due date := coalesce(p_due_date, (current_date + interval '60 days')::date);
  v_count int := 0;
  v_u record;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance']);

  if not exists (select 1 from qual.training_course where code = v_course_code) then
    raise exception 'course_not_found: %', v_course_code using errcode = 'P0002';
  end if;

  perform private.set_change_context('Batch enrolled mandatory course ' || v_course_code);

  for v_u in
    select distinct u.id as user_id, coalesce(cp.grace_period_months, 3) as grace_months
      from iam.app_user u
      left join qual.staff_competency_profile cp on cp.user_id = u.id
     where u.kind = 'internal'
       and u.status = 'active'
       and (
         (p_user_ids is not null and array_length(p_user_ids, 1) > 0 and u.id = any(p_user_ids))
         or (
           (p_user_ids is null or array_length(p_user_ids, 1) is null)
           and exists (
             select 1 from qual.staff_matrix_entry sme
              where sme.user_id = u.id
                and sme.status = 'active'
                and sme.revoked_at is null
                and sme.valid @> now()
                and (
                  coalesce(array_length(p_affected_row_codes, 1), 0) = 0
                  or sme.row_code = any(p_affected_row_codes)
                )
           )
         )
       )
  loop
    insert into qual.staff_course_enrollment (
      user_id, course_code, enrollment_reason, affected_row_codes,
      due_date, grace_until, status, enrolled_by
    ) values (
      v_u.user_id, v_course_code, coalesce(p_enrollment_reason, 'refresher'),
      coalesce(p_affected_row_codes, '{}'),
      v_due, (v_due + make_interval(months => v_u.grace_months))::date,
      'enrolled', v_uid
    );
    v_count := v_count + 1;
  end loop;

  perform private.emit_event(
    'qual.course.batch_enrolled', 'success', 'training_course', null, null,
    'Batch enrolled ' || v_course_code,
    jsonb_build_object(
      'course_code', v_course_code,
      'enrollment_reason', coalesce(p_enrollment_reason, 'refresher'),
      'affected_row_codes', coalesce(p_affected_row_codes, '{}'),
      'due_date', v_due,
      'enrolled_count', v_count
    )
  );

  return v_count;
end;
$$;

revoke all on function api.course_enrollment_batch_assign(text, text, text[], date, uuid[]) from public;
grant execute on function api.course_enrollment_batch_assign(text, text, text[], date, uuid[]) to
  int_training, int_compliance;

-- 9. Open Corrective Action / Remedial Suspension Case (HO Training & Compliance)
create function api.remedial_case_open(
  p_user_id uuid,
  p_source_type text,
  p_job_id uuid default null,
  p_affected_row_codes text[] default '{}',
  p_suspend_immediately boolean default true,
  p_reason text default null,
  p_requirements jsonb default '[]'::jsonb,
  p_probation_months int default 6
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_case_id uuid;
  v_suspended_cells int := 0;
  v_req jsonb;
  v_req_type text;
  v_course_code text;
  v_desc text;
  v_req_count int := 0;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance']);

  if v_uid = p_user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 5 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_reason));

  insert into qual.remedial_case (
    user_id, source_type, job_id, affected_row_codes, suspend_immediately,
    status, opened_by, opened_by_role, reason, probation_monitoring_months
  ) values (
    p_user_id, p_source_type, p_job_id, coalesce(p_affected_row_codes, '{}'),
    coalesce(p_suspend_immediately, true),
    'open', v_uid, v_role, trim(p_reason), coalesce(p_probation_months, 6)
  )
  returning id into v_case_id;

  if coalesce(p_suspend_immediately, true) then
    update qual.staff_matrix_entry sme
       set status = 'suspended',
           suspension_reason_code = 'corrective_action',
           suspended_at = now(),
           suspended_by = v_uid,
           remedial_case_id = v_case_id
     where sme.user_id = p_user_id
       and sme.status = 'active'
       and sme.revoked_at is null
       and sme.valid @> now()
       and (
         coalesce(array_length(p_affected_row_codes, 1), 0) = 0
         or sme.row_code = any(p_affected_row_codes)
       );
    get diagnostics v_suspended_cells = row_count;
  end if;

  if jsonb_typeof(p_requirements) = 'array' then
    for v_req in select * from jsonb_array_elements(p_requirements) loop
      v_req_type := coalesce(v_req->>'requirement_type', 'course');
      v_course_code := nullif(upper(trim(coalesce(v_req->>'course_code', ''))), '');
      v_desc := coalesce(nullif(trim(coalesce(v_req->>'description', '')), ''), 'Mandatory remedial requirement');

      insert into qual.remedial_requirement (
        case_id, requirement_type, course_code, required_count, description, status
      ) values (
        v_case_id, v_req_type, v_course_code,
        greatest(coalesce((v_req->>'required_count')::int, 1), 1),
        v_desc, 'pending'
      );
      v_req_count := v_req_count + 1;

      if v_req_type = 'course' and v_course_code is not null then
        insert into qual.staff_course_enrollment (
          user_id, course_code, remedial_case_id, enrollment_reason,
          affected_row_codes, due_date, grace_until, status, enrolled_by
        ) values (
          p_user_id, v_course_code, v_case_id, 'remedial',
          coalesce(p_affected_row_codes, '{}'),
          (current_date + interval '30 days')::date,
          (current_date + interval '30 days')::date,
          'enrolled', v_uid
        );
      end if;
    end loop;
  end if;

  perform private.emit_event(
    'qual.remedial.opened', 'success', 'remedial_case', v_case_id, null,
    trim(p_reason),
    jsonb_build_object(
      'user_id', p_user_id,
      'source_type', p_source_type,
      'opened_by_role', v_role,
      'suspended_cells', v_suspended_cells,
      'requirement_count', v_req_count
    )
  );

  return jsonb_build_object(
    'case_id', v_case_id,
    'suspended_cells', v_suspended_cells,
    'requirement_count', v_req_count
  );
end;
$$;

revoke all on function api.remedial_case_open(uuid, text, uuid, text[], boolean, text, jsonb, int) from public;
grant execute on function api.remedial_case_open(uuid, text, uuid, text[], boolean, text, jsonb, int) to
  int_training, int_compliance;

-- 10. Verify completion of a Remedial Requirement
create function api.remedial_requirement_complete(
  p_requirement_id uuid,
  p_notes text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_req qual.remedial_requirement;
  v_case qual.remedial_case;
  v_case_status text;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance']);

  select * into v_req from qual.remedial_requirement where id = p_requirement_id for update;
  if not found then
    raise exception 'remedial_requirement_not_found' using errcode = 'P0002';
  end if;

  select * into v_case from qual.remedial_case where id = v_req.case_id for update;
  if v_uid = v_case.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;
  if v_case.reinstatement_proposed_by is not null and v_uid = v_case.reinstatement_proposed_by then
    raise exception 'four_eyes_violation: reinstatement approver must differ from proposer' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_notes), ''), 'Remedial requirement verified'));

  update qual.remedial_requirement
     set status = 'completed',
         completed_at = now(),
         verified_by = v_uid,
         verification_notes = nullif(trim(coalesce(p_notes, '')), '')
   where id = p_requirement_id;

  if not exists (
    select 1 from qual.remedial_requirement
     where case_id = v_case.id and status <> 'completed'
  ) then
    update qual.remedial_case
       set status = 'ready_for_reinstatement'
     where id = v_case.id and status = 'open';
    v_case_status := 'ready_for_reinstatement';
  else
    v_case_status := v_case.status;
  end if;

  perform private.emit_event(
    'qual.remedial.requirement_completed', 'success', 'remedial_requirement', p_requirement_id, null,
    coalesce(nullif(trim(p_notes), ''), 'Remedial requirement verified'),
    jsonb_build_object('case_id', v_case.id, 'case_status', v_case_status)
  );

  return v_case_status;
end;
$$;

revoke all on function api.remedial_requirement_complete(uuid, text) from public;
grant execute on function api.remedial_requirement_complete(uuid, text) to
  int_training, int_compliance;

-- 11. Reinstate Qualifications & Close Remedial Case
create function api.remedial_case_reinstate(
  p_case_id uuid,
  p_closure_notes text
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_case qual.remedial_case;
  v_pending int := 0;
  v_reinstated int := 0;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance']);

  if p_closure_notes is null or length(trim(p_closure_notes)) < 5 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_case from qual.remedial_case where id = p_case_id for update;
  if not found then
    raise exception 'remedial_case_not_found' using errcode = 'P0002';
  end if;

  if v_uid = v_case.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if v_case.opened_by_role = 'int_compliance' and v_role <> 'int_compliance' then
    raise exception 'compliance_reinstatement_required' using errcode = '42501';
  end if;

  if v_case.status <> 'reinstatement_proposed' or v_case.reinstatement_proposed_by is null then
    raise exception 'reinstatement_proposal_required' using errcode = '22023';
  end if;
  if v_uid = v_case.reinstatement_proposed_by then
    raise exception 'four_eyes_violation: reinstater must differ from proposer' using errcode = '42501';
  end if;

  select count(*)::int into v_pending
    from qual.remedial_requirement
   where case_id = p_case_id and status <> 'completed';

  if v_pending > 0 then
    raise exception 'remedial_requirements_pending: %', v_pending using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_closure_notes));

  update qual.staff_matrix_entry sme
     set status = 'active',
         suspension_reason_code = null,
         suspended_at = null,
         suspended_by = null,
         remedial_case_id = null
   where sme.remedial_case_id = p_case_id
     and sme.status = 'suspended'
     and sme.revoked_at is null;
  get diagnostics v_reinstated = row_count;

  update qual.remedial_case
     set status = 'closed',
         closed_by = v_uid,
         closed_at = now(),
         closure_notes = trim(p_closure_notes)
   where id = p_case_id;

  insert into qual.staff_competency_profile (user_id, monitoring_interval_months, grace_period_months)
  values (v_case.user_id, v_case.probation_monitoring_months, 3)
  on conflict (user_id) do update set
    monitoring_interval_months = least(qual.staff_competency_profile.monitoring_interval_months, excluded.monitoring_interval_months);

  perform private.emit_event(
    'qual.remedial.reinstated', 'success', 'remedial_case', p_case_id, null,
    trim(p_closure_notes),
    jsonb_build_object(
      'user_id', v_case.user_id,
      'reinstated_cells', v_reinstated,
      'probation_monitoring_months', v_case.probation_monitoring_months
    )
  );

  return v_reinstated;
end;
$$;

revoke all on function api.remedial_case_reinstate(uuid, text) from public;
grant execute on function api.remedial_case_reinstate(uuid, text) to
  int_training, int_compliance;

-- 12. Daily Compliance Sweep: 2-Year Monitoring + 3-Month Grace & Overdue Refresher Auto-Suspension
create function api.qual_compliance_sweep()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_mon_suspended int := 0;
  v_ref_suspended int := 0;
  v_inact_suspended int := 0;
  v_rec record;
  v_cnt int;
begin
  perform private.assert_role_in(array['worker', 'int_training', 'int_compliance']);

  perform private.set_change_context('Automated RO Code monitoring & refresher compliance sweep');

  for v_rec in
    with latest_mon as (
      select distinct on (mr.monitored_user_id)
             mr.monitored_user_id as user_id,
             mr.next_monitoring_due
        from qual.activity_monitoring_record mr
       where mr.outcome in ('satisfactory', 'satisfactory_with_observations')
       order by mr.monitored_user_id, mr.monitoring_date desc, mr.created_at desc
    ),
    active_staff as (
      select sme.user_id,
             min(lower(sme.valid)) as earliest_grant_at,
             coalesce(cp.monitoring_interval_months, 24) as mon_months,
             coalesce(cp.grace_period_months, 3) as grace_months
        from qual.staff_matrix_entry sme
        left join qual.staff_competency_profile cp on cp.user_id = sme.user_id
       where sme.status = 'active'
         and sme.revoked_at is null
         and sme.valid @> now()
       group by sme.user_id, cp.monitoring_interval_months, cp.grace_period_months
    )
    select a.user_id
      from active_staff a
      left join latest_mon lm on lm.user_id = a.user_id
     where (
       lm.next_monitoring_due is not null
       and (lm.next_monitoring_due + make_interval(months => a.grace_months))::date < current_date
     )
     or (
       lm.next_monitoring_due is null
       and (a.earliest_grant_at + make_interval(months => (a.mon_months + a.grace_months))) < now()
     )
  loop
    update qual.staff_matrix_entry sme
       set status = 'suspended',
           suspension_reason_code = 'monitoring_overdue',
           suspended_at = now()
     where sme.user_id = v_rec.user_id
       and sme.status = 'active'
       and sme.revoked_at is null
       and sme.valid @> now();
    get diagnostics v_cnt = row_count;
    v_mon_suspended := v_mon_suspended + v_cnt;

    if v_cnt > 0 then
      perform private.emit_event(
        'qual.compliance.auto_suspended', 'success', 'app_user', v_rec.user_id, null,
        'Monitoring overdue beyond 3-month grace period',
        jsonb_build_object('reason_code', 'monitoring_overdue', 'suspended_cells', v_cnt)
      );
    end if;
  end loop;

  for v_rec in
    select sce.id, sce.user_id, sce.course_code, sce.affected_row_codes
      from qual.staff_course_enrollment sce
     where sce.enrollment_reason in ('refresher', 'regulatory_update')
       and sce.status in ('enrolled', 'overdue')
       and sce.grace_until is not null
       and sce.grace_until < current_date
  loop
    update qual.staff_course_enrollment
       set status = 'overdue'
     where id = v_rec.id and status = 'enrolled';

    update qual.staff_matrix_entry sme
       set status = 'suspended',
           suspension_reason_code = 'refresher_overdue',
           suspended_at = now()
     where sme.user_id = v_rec.user_id
       and sme.status = 'active'
       and sme.revoked_at is null
       and sme.valid @> now()
       and (
         coalesce(array_length(v_rec.affected_row_codes, 1), 0) = 0
         or sme.row_code = any(v_rec.affected_row_codes)
       );
    get diagnostics v_cnt = row_count;
    v_ref_suspended := v_ref_suspended + v_cnt;

    if v_cnt > 0 then
      perform private.emit_event(
        'qual.compliance.auto_suspended', 'success', 'app_user', v_rec.user_id, null,
        'Mandatory refresher overdue beyond 3-month grace period: ' || v_rec.course_code,
        jsonb_build_object('reason_code', 'refresher_overdue', 'course_code', v_rec.course_code, 'suspended_cells', v_cnt)
      );
    end if;
  end loop;

  -- Step 3 (IACS PR 7 §10): Suspend active matrix cells that exceed row inactivity_limit_months
  -- without recent survey activity, signed-off practical logs, or verified refresher maintenance
  for v_rec in
    select sme.id, sme.user_id, sme.row_code, sme.col_code, mr.inactivity_limit_months
      from qual.staff_matrix_entry sme
      join qual.matrix_row mr on mr.code = sme.row_code
     where sme.status = 'active'
       and sme.revoked_at is null
       and sme.valid @> now()
       and mr.inactivity_limit_months is not null
       and lower(sme.valid) < (now() - make_interval(months => mr.inactivity_limit_months))
       and not exists (
         select 1
           from qual.practical_training_log ptl
          where ptl.trainee_user_id = sme.user_id
            and ptl.matrix_row_code = sme.row_code
            and ptl.signed_off_at is not null
            and ptl.activity_date >= (current_date - make_interval(months => mr.inactivity_limit_months))::date
       )
       and not exists (
         select 1
           from qual.staff_training_record str
           join qual.training_course tc on tc.id = str.course_id
          where str.user_id = sme.user_id
            and str.status = 'verified'
            and tc.training_kind in ('refresher', 'regulatory_update')
            and str.completed_on >= (current_date - make_interval(months => mr.inactivity_limit_months))::date
       )
       and not exists (
         select 1
           from survey.job j
          where j.is_active
            and j.created_at >= (now() - make_interval(months => mr.inactivity_limit_months))
            and (
              j.lead_user_id = sme.user_id
              or exists (
                select 1
                  from survey.job_participant jp
                 where jp.job_id = j.id
                   and jp.user_id = sme.user_id
                   and not jp.is_trainee
              )
            )
       )
  loop
    update qual.staff_matrix_entry
       set status = 'suspended',
           suspension_reason_code = 'inactivity_lapse',
           suspended_at = now()
     where id = v_rec.id
       and status = 'active';
    get diagnostics v_cnt = row_count;
    v_inact_suspended := v_inact_suspended + v_cnt;

    if v_cnt > 0 then
      perform private.emit_event(
        'qual.compliance.auto_suspended', 'success', 'app_user', v_rec.user_id, null,
        format('IACS PR 7 §10 inactivity lapse (>%s months) on %s:%s', v_rec.inactivity_limit_months, v_rec.row_code, v_rec.col_code),
        jsonb_build_object('reason_code', 'inactivity_lapse', 'row_code', v_rec.row_code, 'col_code', v_rec.col_code)
      );
    end if;
  end loop;

  return jsonb_build_object(
    'monitoring_suspended_cells', v_mon_suspended,
    'refresher_suspended_cells', v_ref_suspended,
    'inactivity_suspended_cells', v_inact_suspended,
    'total_suspended_cells', v_mon_suspended + v_ref_suspended + v_inact_suspended
  );
end;
$$;

revoke all on function api.qual_compliance_sweep() from public;
grant execute on function api.qual_compliance_sweep() to
  worker, int_training, int_compliance;


-- =============================================================================
-- Phase 6: Four-Eyes Workflow RPCs & RO Code Appendix 2 Curriculum Catalog APIs
-- =============================================================================

-- 1. Four-Eyes Training Plan Approval / Rejection
create function api.training_plan_approve(
  p_plan_id uuid,
  p_notes text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_plan qual.training_plan;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_manager']);

  select * into v_plan from qual.training_plan where id = p_plan_id for update;
  if not found then
    raise exception 'training_plan_not_found' using errcode = 'P0002';
  end if;

  if v_plan.status not in ('draft', 'pending_approval') then
    raise exception 'training_plan_not_pending_approval' using errcode = '22023';
  end if;

  if v_uid = v_plan.prepared_by or v_uid = v_plan.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_notes), ''), 'Approved training plan under four-eyes'));

  update qual.training_plan
     set status = 'active',
         approved_by = v_uid,
         approved_at = now(),
         rejection_reason = null,
         notes = case when nullif(trim(p_notes), '') is not null then coalesce(notes || E'\n', '') || 'Approval: ' || trim(p_notes) else notes end
   where id = p_plan_id;

  perform qual.sync_plan_theoretical_modules(p_plan_id, v_uid);

  perform private.emit_event(
    'qual.plan.approved', 'success', 'training_plan', p_plan_id, null,
    coalesce(nullif(trim(p_notes), ''), 'Approved training plan'),
    jsonb_build_object('user_id', v_plan.user_id, 'prepared_by', v_plan.prepared_by)
  );

  return 'active';
end;
$$;

revoke all on function api.training_plan_approve(uuid, text) from public;
grant execute on function api.training_plan_approve(uuid, text) to
  int_training, int_compliance, int_manager;

create function api.training_plan_reject(
  p_plan_id uuid,
  p_reason text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_plan qual.training_plan;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_manager']);

  if p_reason is null or length(trim(p_reason)) < 5 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_plan from qual.training_plan where id = p_plan_id for update;
  if not found then
    raise exception 'training_plan_not_found' using errcode = 'P0002';
  end if;

  if v_plan.status not in ('draft', 'pending_approval') then
    raise exception 'training_plan_not_pending_approval' using errcode = '22023';
  end if;

  if v_uid = v_plan.prepared_by or v_uid = v_plan.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  perform private.set_change_context('Rejected training plan: ' || trim(p_reason));

  update qual.training_plan
     set status = 'rejected',
         rejection_reason = trim(p_reason)
   where id = p_plan_id;

  perform private.emit_event(
    'qual.plan.rejected', 'success', 'training_plan', p_plan_id, null,
    trim(p_reason),
    jsonb_build_object('user_id', v_plan.user_id, 'prepared_by', v_plan.prepared_by)
  );

  return 'rejected';
end;
$$;

revoke all on function api.training_plan_reject(uuid, text) from public;
grant execute on function api.training_plan_reject(uuid, text) to
  int_training, int_compliance, int_manager;

-- 2. Two-Step Four-Eyes Prior-RO Experience Credit (IACS PR 7 §5.5)
create function api.training_module_credit_request(
  p_enrollment_id uuid,
  p_exemption_reason text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_enr qual.staff_module_enrollment;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_manager']);

  if p_exemption_reason is null or length(trim(p_exemption_reason)) < 10 then
    raise exception 'exemption_reason_required' using errcode = '22023';
  end if;

  select * into v_enr from qual.staff_module_enrollment where id = p_enrollment_id for update;
  if not found then
    raise exception 'module_enrollment_not_found' using errcode = 'P0002';
  end if;

  if v_uid = v_enr.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  perform private.set_change_context('Prior RO credit requested (PR 7 §5.5): ' || trim(p_exemption_reason));

  update qual.staff_module_enrollment
     set status = 'credit_requested',
         exemption_reason = trim(p_exemption_reason),
         exemption_requested_by = v_uid,
         exemption_requested_at = now()
   where id = p_enrollment_id;

  perform private.emit_event(
    'qual.module.prior_experience_requested', 'success', 'staff_module_enrollment', p_enrollment_id, null,
    trim(p_exemption_reason),
    jsonb_build_object('user_id', v_enr.user_id, 'module_code', v_enr.module_code, 'plan_id', v_enr.plan_id)
  );

  return 'credit_requested';
end;
$$;

revoke all on function api.training_module_credit_request(uuid, text) from public;
grant execute on function api.training_module_credit_request(uuid, text) to
  int_training, int_compliance, int_manager;

create function api.training_module_credit_approve(
  p_enrollment_id uuid,
  p_approval_notes text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_enr qual.staff_module_enrollment;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance']);

  select * into v_enr from qual.staff_module_enrollment where id = p_enrollment_id for update;
  if not found then
    raise exception 'module_enrollment_not_found' using errcode = 'P0002';
  end if;

  if v_enr.status <> 'credit_requested' then
    raise exception 'credit_not_requested' using errcode = '22023';
  end if;

  if v_uid = v_enr.user_id or (v_enr.exemption_requested_by is not null and v_uid = v_enr.exemption_requested_by) then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  perform private.set_change_context('Approved prior RO credit (PR 7 §5.5): ' || coalesce(nullif(trim(p_approval_notes), ''), v_enr.exemption_reason));

  update qual.staff_module_enrollment
     set status = 'exempted_prior_ro',
         exempted_by = v_uid,
         exempted_at = now(),
         exemption_reason = case when nullif(trim(p_approval_notes), '') is not null then v_enr.exemption_reason || ' [Approved: ' || trim(p_approval_notes) || ']' else v_enr.exemption_reason end
   where id = p_enrollment_id;

  if v_enr.plan_id is not null then
    update qual.staff_course_enrollment
       set status = 'waived',
           completed_at = now()
     where plan_id = v_enr.plan_id
       and user_id = v_enr.user_id
       and module_code = v_enr.module_code
       and status in ('enrolled', 'overdue');

    perform qual.refresh_training_plan_targets(v_enr.plan_id);
  end if;

  perform private.emit_event(
    'qual.module.prior_experience_credited', 'success', 'staff_module_enrollment', p_enrollment_id, null,
    coalesce(nullif(trim(p_approval_notes), ''), v_enr.exemption_reason),
    jsonb_build_object('user_id', v_enr.user_id, 'module_code', v_enr.module_code, 'plan_id', v_enr.plan_id, 'requested_by', v_enr.exemption_requested_by)
  );

  return 'exempted_prior_ro';
end;
$$;

revoke all on function api.training_module_credit_approve(uuid, text) from public;
grant execute on function api.training_module_credit_approve(uuid, text) to
  int_training, int_compliance;

-- 3. Four-Eyes Qualification Target Recommendation (Step 1 before independent training_plan_grant_target)
create function api.training_plan_recommend_target(
  p_target_id uuid,
  p_notes text default 'All T and P modules verified; recommended for qualification grant'
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_target qual.training_plan_target;
  v_plan qual.training_plan;
  v_incomplete int := 0;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_manager', 'int_surveyor']);

  select * into v_target from qual.training_plan_target where id = p_target_id for update;
  if not found then
    raise exception 'training_plan_target_not_found' using errcode = 'P0002';
  end if;

  select * into v_plan from qual.training_plan where id = v_target.plan_id for update;
  if v_plan.status in ('draft', 'pending_approval', 'rejected', 'cancelled') then
    raise exception 'training_plan_not_approved' using errcode = '22023';
  end if;

  if v_uid = v_plan.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if v_role = 'int_surveyor' and v_uid <> coalesce(v_plan.assigned_tutor_id, '00000000-0000-0000-0000-000000000000'::uuid) then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select count(*)::int into v_incomplete
    from qual.staff_module_enrollment e
    join qual.training_module m on m.code = e.module_code
   where e.plan_id = v_plan.id
     and (
       m.is_general
       or exists (
         select 1 from qual.matrix_row_module_map mm
          where mm.row_code = v_target.row_code
            and mm.col_code in ('*', v_target.col_code)
            and mm.module_code = e.module_code
       )
     )
     and e.status not in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro');

  if v_incomplete > 0 then
    raise exception 'required_modules_incomplete: %', v_incomplete using errcode = '22023';
  end if;

  perform private.set_change_context('Recommended qualification target: ' || v_target.row_code || ':' || v_target.col_code);

  update qual.training_plan_target
     set status = 'recommended',
         recommended_by = v_uid,
         recommended_at = now(),
         recommendation_notes = nullif(trim(coalesce(p_notes, '')), '')
   where id = p_target_id;

  perform private.emit_event(
    'qual.target.recommended', 'success', 'training_plan_target', p_target_id, null,
    coalesce(nullif(trim(p_notes), ''), 'Recommended for independent grant'),
    jsonb_build_object('user_id', v_plan.user_id, 'row_code', v_target.row_code, 'col_code', v_target.col_code)
  );

  return 'recommended';
end;
$$;

revoke all on function api.training_plan_recommend_target(uuid, text) from public;
grant execute on function api.training_plan_recommend_target(uuid, text) to
  int_training, int_compliance, int_manager, int_surveyor;

-- 4. Four-Eyes Activity Monitoring Review & Sign-Off
create function api.activity_monitoring_record_review(
  p_record_id uuid,
  p_review_status text,
  p_review_notes text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_rec qual.activity_monitoring_record;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_manager']);

  if p_review_status not in ('verified', 'remedial_opened') then
    raise exception 'invalid_review_status' using errcode = '22023';
  end if;

  if p_review_notes is null or length(trim(p_review_notes)) < 5 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_rec from qual.activity_monitoring_record where id = p_record_id for update;
  if not found then
    raise exception 'monitoring_record_not_found' using errcode = 'P0002';
  end if;

  if v_uid = v_rec.monitor_user_id or v_uid = v_rec.monitored_user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  perform private.set_change_context('Reviewed activity monitoring record: ' || trim(p_review_notes));

  update qual.activity_monitoring_record
     set review_status = p_review_status,
         reviewed_by = v_uid,
         reviewed_at = now(),
         review_notes = trim(p_review_notes)
   where id = p_record_id;

  perform private.emit_event(
    'qual.monitoring.reviewed', 'success', 'activity_monitoring_record', p_record_id, null,
    trim(p_review_notes),
    jsonb_build_object('monitored_user_id', v_rec.monitored_user_id, 'monitor_user_id', v_rec.monitor_user_id, 'review_status', p_review_status)
  );

  return p_review_status;
end;
$$;

revoke all on function api.activity_monitoring_record_review(uuid, text, text) from public;
grant execute on function api.activity_monitoring_record_review(uuid, text, text) to
  int_training, int_compliance, int_manager;

-- 5. Four-Eyes Remedial Case Reinstatement Proposal (Step 1 before independent remedial_case_reinstate)
create function api.remedial_case_propose_reinstatement(
  p_case_id uuid,
  p_proposal_notes text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_case qual.remedial_case;
  v_pending int := 0;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance']);

  if p_proposal_notes is null or length(trim(p_proposal_notes)) < 5 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_case from qual.remedial_case where id = p_case_id for update;
  if not found then
    raise exception 'remedial_case_not_found' using errcode = 'P0002';
  end if;

  if v_uid = v_case.user_id then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;

  if v_case.status = 'closed' then
    raise exception 'remedial_case_already_closed' using errcode = '22023';
  end if;

  select count(*)::int into v_pending
    from qual.remedial_requirement
   where case_id = p_case_id and status <> 'completed';

  if v_pending > 0 then
    raise exception 'remedial_requirements_pending: %', v_pending using errcode = '22023';
  end if;

  perform private.set_change_context('Proposed remedial reinstatement: ' || trim(p_proposal_notes));

  update qual.remedial_case
     set status = 'reinstatement_proposed',
         reinstatement_proposed_by = v_uid,
         reinstatement_proposed_at = now(),
         reinstatement_proposal_notes = trim(p_proposal_notes)
   where id = p_case_id;

  perform private.emit_event(
    'qual.remedial.reinstatement_proposed', 'success', 'remedial_case', p_case_id, null,
    trim(p_proposal_notes),
    jsonb_build_object('user_id', v_case.user_id, 'affected_row_codes', v_case.affected_row_codes)
  );

  return 'reinstatement_proposed';
end;
$$;

revoke all on function api.remedial_case_propose_reinstatement(uuid, text) from public;
grant execute on function api.remedial_case_propose_reinstatement(uuid, text) to
  int_training, int_compliance;

-- 6. Curriculum Admin RPCs: Prerequisite Dependencies, Row/Col Mappings & Live Path Preview
create function api.training_module_dependency_upsert(
  p_module_code text,
  p_prerequisite_module_code text,
  p_dependency_kind text default 'strict',
  p_reason text default 'Updated RO Code Appendix 2 module dependency'
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_mod text := upper(trim(coalesce(p_module_code, '')));
  v_pre text := upper(trim(coalesce(p_prerequisite_module_code, '')));
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_hr', 'int_sysadmin']);

  if v_mod = '' or v_pre = '' or v_mod = v_pre then
    raise exception 'invalid_module_dependency' using errcode = '22023';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Updated module dependency'));

  insert into qual.training_module_dependency (module_code, prerequisite_module_code, dependency_kind)
  values (v_mod, v_pre, coalesce(nullif(trim(p_dependency_kind), ''), 'strict'))
  on conflict (module_code, prerequisite_module_code) do update
    set dependency_kind = excluded.dependency_kind;

  perform private.emit_event(
    'qual.module.dependency_changed', 'success', 'training_module', null, null,
    coalesce(nullif(trim(p_reason), ''), 'Upserted prerequisite'),
    jsonb_build_object('action', 'upsert', 'module_code', v_mod, 'prerequisite_module_code', v_pre, 'dependency_kind', coalesce(p_dependency_kind, 'strict'))
  );

  return v_mod || ' -> ' || v_pre;
end;
$$;

revoke all on function api.training_module_dependency_upsert(text, text, text, text) from public;
grant execute on function api.training_module_dependency_upsert(text, text, text, text) to
  int_training, int_compliance, int_hr, int_sysadmin;

create function api.training_module_dependency_delete(
  p_module_code text,
  p_prerequisite_module_code text,
  p_reason text default 'Removed RO Code Appendix 2 module dependency'
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_mod text := upper(trim(coalesce(p_module_code, '')));
  v_pre text := upper(trim(coalesce(p_prerequisite_module_code, '')));
  v_cnt int := 0;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_hr', 'int_sysadmin']);

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Removed module dependency'));

  delete from qual.training_module_dependency
   where module_code = v_mod and prerequisite_module_code = v_pre;
  get diagnostics v_cnt = row_count;

  if v_cnt > 0 then
    perform private.emit_event(
      'qual.module.dependency_changed', 'success', 'training_module', null, null,
      coalesce(nullif(trim(p_reason), ''), 'Removed prerequisite'),
      jsonb_build_object('action', 'delete', 'module_code', v_mod, 'prerequisite_module_code', v_pre)
    );
  end if;

  return v_cnt > 0;
end;
$$;

revoke all on function api.training_module_dependency_delete(text, text, text) from public;
grant execute on function api.training_module_dependency_delete(text, text, text) to
  int_training, int_compliance, int_hr, int_sysadmin;

create function api.training_module_row_map_upsert(
  p_row_code text,
  p_col_code text,
  p_module_code text,
  p_reason text default 'Updated matrix row to module mapping'
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_row text := upper(trim(coalesce(p_row_code, '')));
  v_col text := coalesce(nullif(upper(trim(coalesce(p_col_code, ''))), ''), '*');
  v_mod text := upper(trim(coalesce(p_module_code, '')));
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_hr', 'int_sysadmin']);

  if v_row = '' or v_mod = '' then
    raise exception 'invalid_module_mapping' using errcode = '22023';
  end if;

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Updated matrix row module mapping'));

  insert into qual.matrix_row_module_map (row_code, col_code, module_code)
  values (v_row, v_col, v_mod)
  on conflict (row_code, col_code, module_code) do nothing;

  perform private.emit_event(
    'qual.module.mapping_changed', 'success', 'training_module', null, null,
    coalesce(nullif(trim(p_reason), ''), 'Mapped module to matrix row'),
    jsonb_build_object('action', 'upsert', 'row_code', v_row, 'col_code', v_col, 'module_code', v_mod)
  );

  return v_row || ':' || v_col || ' -> ' || v_mod;
end;
$$;

revoke all on function api.training_module_row_map_upsert(text, text, text, text) from public;
grant execute on function api.training_module_row_map_upsert(text, text, text, text) to
  int_training, int_compliance, int_hr, int_sysadmin;

create function api.training_module_row_map_delete(
  p_row_code text,
  p_col_code text,
  p_module_code text,
  p_reason text default 'Removed matrix row to module mapping'
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.caller_role();
  v_row text := upper(trim(coalesce(p_row_code, '')));
  v_col text := coalesce(nullif(upper(trim(coalesce(p_col_code, ''))), ''), '*');
  v_mod text := upper(trim(coalesce(p_module_code, '')));
  v_cnt int := 0;
begin
  perform private.assert_role_in(array['int_training', 'int_compliance', 'int_hr', 'int_sysadmin']);

  perform private.set_change_context(coalesce(nullif(trim(p_reason), ''), 'Removed matrix row module mapping'));

  delete from qual.matrix_row_module_map
   where row_code = v_row and col_code = v_col and module_code = v_mod;
  get diagnostics v_cnt = row_count;

  if v_cnt > 0 then
    perform private.emit_event(
      'qual.module.mapping_changed', 'success', 'training_module', null, null,
      coalesce(nullif(trim(p_reason), ''), 'Unmapped module from matrix row'),
      jsonb_build_object('action', 'delete', 'row_code', v_row, 'col_code', v_col, 'module_code', v_mod)
    );
  end if;

  return v_cnt > 0;
end;
$$;

revoke all on function api.training_module_row_map_delete(text, text, text, text) from public;
grant execute on function api.training_module_row_map_delete(text, text, text, text) to
  int_training, int_compliance, int_hr, int_sysadmin;

create function api.training_path_preview(
  p_row_code text,
  p_col_code text default '*'
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row text := upper(trim(coalesce(p_row_code, '')));
  v_col text := coalesce(nullif(upper(trim(coalesce(p_col_code, ''))), ''), '*');
  v_modules jsonb;
  v_courses jsonb;
begin
  with recursive direct_mods as (
    select m.code
      from qual.training_module m
     where m.active and m.is_general
    union
    select mm.module_code
      from qual.matrix_row_module_map mm
      join qual.training_module m on m.code = mm.module_code
     where m.active
       and mm.row_code = v_row
       and mm.col_code in ('*', v_col)
  ),
  all_mods as (
    select code, 0 as depth from direct_mods
    union
    select d.prerequisite_module_code, am.depth + 1
      from all_mods am
      join qual.training_module_dependency d on d.module_code = am.code
      join qual.training_module pm on pm.code = d.prerequisite_module_code
     where pm.active and am.depth < 10
  ),
  dedup_mods as (
    select code, max(depth) as max_depth from all_mods group by code
  )
  select
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'code', m.code,
        'module_type', m.module_type,
        'title', m.title,
        'ro_code_ref', m.ro_code_ref,
        'is_general', m.is_general,
        'depth', dm.max_depth,
        'prerequisites', coalesce((
          select array_agg(d.prerequisite_module_code order by d.prerequisite_module_code)
            from qual.training_module_dependency d
           where d.module_code = m.code and d.dependency_kind = 'strict'
        ), '{}'::text[])
      ) order by dm.max_depth desc, m.module_type desc, m.code)
      from dedup_mods dm
      join qual.training_module m on m.code = dm.code
    ), '[]'::jsonb),
    coalesce((
      select jsonb_agg(distinct jsonb_build_object(
        'course_code', tc.code,
        'course_title', tc.title,
        'training_kind', tc.training_kind,
        'duration_hours', tc.duration_hours
      ))
      from dedup_mods dm
      join qual.module_course_map mc on mc.module_code = dm.code
      join qual.training_course tc on tc.code = mc.course_code
      where tc.active
    ), '[]'::jsonb)
  into v_modules, v_courses;

  return jsonb_build_object(
    'row_code', v_row,
    'col_code', v_col,
    'modules', v_modules,
    'courses', v_courses
  );
end;
$$;

revoke all on function api.training_path_preview(text, text) from public;
grant execute on function api.training_path_preview(text, text) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;


create function api.position_proposal_bulk_confirm(
  p_ids uuid[],
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_prop iam.position_proposal;
  v_confirmed int := 0;
  v_skipped jsonb := '[]'::jsonb;
begin
  if private.caller_role() <> 'int_hr' then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  perform private.assert_not_break_glass('hr.position.set');
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_ids is null or array_length(p_ids, 1) is null then
    raise exception 'proposal_ids_required' using errcode = '22023';
  end if;

  foreach v_id in array p_ids
  loop
    select * into v_prop from iam.position_proposal where id = v_id;
    if not found or v_prop.status <> 'pending' then
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('id', v_id, 'reason', 'not_pending'));
      continue;
    end if;
    if v_prop.job_title_code is null or v_prop.unit_id is null then
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('id', v_id, 'reason', 'incomplete_mapping'));
      continue;
    end if;
    if (v_prop.proposed_by is not null and v_prop.proposed_by = private.uid())
       or v_prop.user_id = private.uid() then
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('id', v_id, 'reason', 'sod_conflict'));
      continue;
    end if;

    perform api.position_proposal_confirm(
      v_prop.id,
      v_prop.job_title_code,
      v_prop.unit_id,
      v_prop.line_manager_id,
      p_reason
    );
    v_confirmed := v_confirmed + 1;
  end loop;

  return jsonb_build_object(
    'confirmed_count', v_confirmed,
    'skipped_count', jsonb_array_length(v_skipped),
    'skipped', v_skipped
  );
end;
$$;

revoke all on function api.position_proposal_bulk_confirm(uuid[], text) from public;
grant execute on function api.position_proposal_bulk_confirm(uuid[], text) to int_hr;
