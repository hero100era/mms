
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
  perform private.assert_capability('qual.practical.record');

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
    perform private.assert_capability('qual.practical.sign_off');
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
  perform private.assert_capability('qual.practical.sign_off');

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
    jsonb_build_object(
      'trainee_user_id', v_row.trainee_user_id,
      'qualification_code', v_row.qualification_code,
      'sign_off_basis', case when v_uid = v_row.mentor_user_id then 'technical_mentor' else 'administrative' end
    )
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
  perform private.assert_capability('qual.monitoring.create');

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
