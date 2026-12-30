-- ============================================================================
-- Phase 4: Flag Authorizations, Readiness Evaluation, Dossier & Reminders
-- ============================================================================

create view api.flag_authorizations
with (security_invoker = true) as
select
  fa.id,
  fa.user_id,
  private.user_display_name(fa.user_id) as user_name,
  fa.authority_kind,
  fa.flag_code,
  case
    when fa.authority_kind = 'flag_state' then f.fullname
    when fa.authority_kind = 'notified_body' then 'EU Marine Equipment Directive (Notified Body)'
    when fa.authority_kind = 'approved_body' then 'UK Marine Equipment Regulations (Approved Body)'
    else null
  end as flag_name,
  fa.scope_codes,
  fa.status,
  lower(fa.valid) as valid_from,
  upper(fa.valid) as valid_until,
  fa.granted_by,
  private.user_display_name(fa.granted_by) as granted_by_name,
  fa.grant_reason,
  fa.suspended_at,
  fa.suspended_by,
  fa.suspend_reason,
  fa.revoked_at,
  fa.revoked_by,
  fa.revoke_reason,
  (fa.status = 'active' and fa.revoked_at is null and fa.valid @> now()) as is_currently_active,
  fa.created_at
from qual.flag_authorization fa
left join core.flag f
  on fa.authority_kind = 'flag_state'
 and f.code = fa.flag_code;

grant select on api.flag_authorizations to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function api.flag_authorization_grant(
  p_user_id uuid,
  p_authority_kind text,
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
  v_authority_kind text := lower(trim(coalesce(p_authority_kind, '')));
  v_flag text := upper(trim(coalesce(p_flag_code, '')));
  v_scopes text[];
  v_unknown_scope text;
  v_valid_from timestamptz := coalesce(p_valid_from, now());
  v_target_unit uuid;
  v_id uuid;
begin
  perform private.assert_role_in(array['int_hr', 'int_compliance', 'int_training']);

  perform private.assert_authority('qual.grant');

  if p_user_id = private.uid() then
    raise exception 'cannot_grant_self' using errcode = '42501';
  end if;

  if v_authority_kind not in ('flag_state', 'notified_body', 'approved_body') then
    raise exception 'invalid_authority_kind' using errcode = '22023';
  end if;

  if v_authority_kind = 'flag_state' then
    if v_flag !~ '^[A-Z]{2,3}$'
       or not exists (select 1 from core.flag f where f.code = v_flag and f.is_active is true) then
      raise exception 'invalid_flag_code' using errcode = '22023';
    end if;
  elsif v_authority_kind = 'notified_body' then
    if v_flag <> 'EU_MED' and v_flag !~ '^EU_MED_[0-9]{4}$' then
      raise exception 'invalid_flag_code' using errcode = '22023';
    end if;
  elsif v_authority_kind = 'approved_body' then
    if v_flag <> 'UK_MER' and v_flag !~ '^UK_MER_[0-9]{4}$' then
      raise exception 'invalid_flag_code' using errcode = '22023';
    end if;
  end if;

  select coalesce(array_agg(distinct s order by s), '{}'::text[])
    into v_scopes
    from unnest(coalesce(p_scope_codes, '{}'::text[])) as raw(val)
    cross join lateral (select upper(trim(raw.val)) as s) norm
   where s <> '';

  select s
    into v_unknown_scope
    from unnest(v_scopes) as s
   where not exists (
     select 1 from qual.matrix_row mr where mr.code = s and mr.active is true
   )
   limit 1;

  if v_unknown_scope is not null then
    raise exception 'invalid_scope_code: unknown or inactive qualification scope %', v_unknown_scope using errcode = '22023';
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
    user_id, authority_kind, flag_code, scope_codes, status, valid, granted_by, grant_reason
  ) values (
    p_user_id,
    v_authority_kind,
    v_flag,
    v_scopes,
    'active',
    tstzrange(v_valid_from, p_valid_until),
    private.uid(),
    trim(p_reason)
  ) returning id into v_id;

  perform private.emit_event(
    'qual.flag.granted', 'success', 'flag_authorization', v_id, v_target_unit, trim(p_reason),
    jsonb_build_object('user_id', p_user_id, 'authority_kind', v_authority_kind, 'flag_code', v_flag, 'scope_codes', v_scopes)
  );

  return v_id;
end;
$$;

revoke all on function api.flag_authorization_grant(uuid, text, text, text[], timestamptz, timestamptz, text) from public;
grant execute on function api.flag_authorization_grant(uuid, text, text, text[], timestamptz, timestamptz, text) to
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

create function api.flag_authorization_suspend(
  p_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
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

  if v_row.revoked_at is not null or v_row.status <> 'active' then
    raise exception 'flag_authorization_not_active' using errcode = '22023';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_row.user_id and sp.valid @> now()
   limit 1;
  perform private.assert_in_scope(v_target_unit);

  perform private.set_change_context(trim(p_reason));

  update qual.flag_authorization
     set status = 'suspended',
         suspended_at = now(),
         suspended_by = private.uid(),
         suspend_reason = trim(p_reason)
   where id = p_id;

  perform private.emit_event(
    'qual.flag.suspended', 'success', 'flag_authorization', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object('user_id', v_row.user_id, 'authority_kind', v_row.authority_kind, 'flag_code', v_row.flag_code)
  );
end;
$$;

revoke all on function api.flag_authorization_suspend(uuid, text) from public;
grant execute on function api.flag_authorization_suspend(uuid, text) to
  int_hr, int_compliance;

create function api.flag_authorization_reinstate(
  p_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row qual.flag_authorization;
  v_target_unit uuid;
begin
  perform private.assert_role_in(array['int_hr', 'int_compliance', 'int_training']);
  perform private.assert_authority('qual.grant');

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_row from qual.flag_authorization where id = p_id for update;
  if not found then
    raise exception 'flag_authorization_not_found' using errcode = 'P0002';
  end if;

  if v_row.user_id = private.uid() then
    raise exception 'cannot_grant_self' using errcode = '42501';
  end if;

  if v_row.revoked_at is not null or v_row.status <> 'suspended' then
    raise exception 'flag_authorization_not_suspended' using errcode = '22023';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_row.user_id and sp.valid @> now()
   limit 1;
  perform private.assert_in_scope(v_target_unit);

  perform private.set_change_context(trim(p_reason));

  update qual.flag_authorization
     set status = 'active',
         suspended_at = null,
         suspended_by = null,
         suspend_reason = null
   where id = p_id;

  perform private.emit_event(
    'qual.flag.reinstated', 'success', 'flag_authorization', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object('user_id', v_row.user_id, 'authority_kind', v_row.authority_kind, 'flag_code', v_row.flag_code)
  );
end;
$$;

revoke all on function api.flag_authorization_reinstate(uuid, text) from public;
grant execute on function api.flag_authorization_reinstate(uuid, text) to
  int_hr, int_compliance;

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
    'id', sme.id,
    'qualification_code', sme.row_code || ':' || sme.col_code || ' (' || sme.level || ')',
    'qualification_name', r.label || ' — ' || coalesce(c.group_label || ' ', '') || coalesce(c.label, sme.col_code),
    'category', r.section,
    'status', sme.status,
    'valid_from', lower(sme.valid),
    'valid_until', upper(sme.valid),
    'vessel_type_codes', r.vessel_type_iacs_codes,
    'flag_codes', '{}'::text[],
    'granted_by_name', private.user_display_name(sme.granted_by),
    'grant_reason', sme.grant_reason,
    'is_currently_active', (sme.status = 'active' and sme.revoked_at is null and sme.valid @> now())
  ) order by sme.created_at desc), '[]'::jsonb)
  into v_quals
  from qual.staff_matrix_entry sme
  join qual.matrix_row r on r.code = sme.row_code
  left join qual.matrix_column c on c.section = r.section and c.code = sme.col_code
  where sme.user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', fa.id,
    'authority_kind', fa.authority_kind,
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
    'activity_kind', ptl.activity_kind,
    'activity_ref', ptl.activity_ref,
    'job_description', j.description,
    'qualification_code', coalesce(ptl.matrix_row_code, ptl.qualification_code),
    'qualification_name', coalesce(mr.label, ptl.matrix_row_code, ptl.qualification_code),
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
  left join qual.matrix_row mr on mr.code = coalesce(ptl.matrix_row_code, ptl.qualification_code)
  left join survey.job j on j.id = ptl.job_id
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
    'corrective_action', mr.corrective_action,
    'eval_safety_awareness', mr.eval_safety_awareness,
    'eval_requirements_application', mr.eval_requirements_application,
    'eval_technical_capability', mr.eval_technical_capability,
    'eval_related_requirements', mr.eval_related_requirements,
    'eval_reporting_communication', mr.eval_reporting_communication,
    'conclusion_capability', mr.conclusion_capability,
    'conclusion_improvements', mr.conclusion_improvements,
    'conclusion_recommended_training', mr.conclusion_recommended_training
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
        'staff_category', cp.staff_category,
        'education_pathway', cp.education_pathway,
        'radio_4b_verified', cp.radio_4b_verified,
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
      'staff_category', 'surveyor',
      'education_pathway', null,
      'radio_4b_verified', false,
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
    ), '[]'::jsonb),
    'moduleEnrollments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sme.id,
        'plan_id', sme.plan_id,
        'module_code', sme.module_code,
        'module_type', m.module_type,
        'title', m.title,
        'status', sme.status,
        'exam_date', sme.exam_date,
        'exam_score', sme.exam_score,
        'exam_method', sme.exam_method,
        'attempt_count', sme.attempt_count,
        'retraining_required', sme.retraining_required,
        'is_plan_addition', sme.is_plan_addition,
        'addition_reason', sme.addition_reason,
        'examined_by_name', case when sme.examined_by is not null then private.user_display_name(sme.examined_by) else null end,
        'examined_at', sme.examined_at,
        'tutor_confirmed_by_name', case when sme.tutor_confirmed_by is not null then private.user_display_name(sme.tutor_confirmed_by) else null end,
        'tutor_confirmed_at', sme.tutor_confirmed_at,
        'exemption_reason', sme.exemption_reason
      ) order by coalesce(sme.examined_at, sme.tutor_confirmed_at, sme.created_at) desc)
      from qual.staff_module_enrollment sme
      join qual.training_module m on m.code = sme.module_code
      where sme.user_id = p_user_id
    ), '[]'::jsonb),
    'positionHistory', coalesce((
      select jsonb_agg(jsonb_build_object(
        'job_title', jt.label_en,
        'job_family', sp.job_family,
        'grade', jt.grade,
        'unit_code', ou.code,
        'unit_name', ou.name,
        'valid_from', lower(sp.valid),
        'valid_until', upper(sp.valid),
        'is_current', (sp.valid @> now())
      ) order by lower(sp.valid) desc)
      from iam.staff_position sp
      left join iam.job_title jt on jt.code = sp.job_title_code
      left join core.org_unit ou on ou.id = sp.unit_id
      where sp.user_id = p_user_id
    ), '[]'::jsonb),
    'annualReviews', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', apr.id,
        'review_year', apr.review_year,
        'review_date', apr.review_date,
        'reviewer_name', private.user_display_name(apr.reviewer_id),
        'qualifications_maintained', apr.qualifications_maintained,
        'monitoring_evaluated', apr.monitoring_evaluated,
        'training_needs_notes', apr.training_needs_notes,
        'outcome', apr.outcome,
        'remarks', apr.remarks
      ) order by apr.review_year desc)
      from qual.annual_performance_review apr
      where apr.user_id = p_user_id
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

  v_expiring_quals := '[]'::jsonb;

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
  v_is_exclusive boolean := true;
  v_radio_4b_verified boolean := false;
  v_row_section text;
begin
  -- S-1: Remove int_sysadmin from qualification matrix authority
  perform private.assert_capability('qual.matrix.save');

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

  select coalesce(cp.is_exclusive, true), coalesce(cp.radio_4b_verified, false)
    into v_is_exclusive, v_radio_4b_verified
    from qual.staff_competency_profile cp
   where cp.user_id = p_user_id;

  v_is_exclusive := coalesce(v_is_exclusive, true);
  v_radio_4b_verified := coalesce(v_radio_4b_verified, false);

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

    -- RO Code Part 2 §4.2.4 & App. 2 Module 4B: statutory authorizations require exclusive surveyors,
    -- with the sole exception of Safety Radio (SR) when Module 4B qualification is verified.
    if v_level is not null and not v_is_exclusive then
      select r.section into v_row_section from qual.matrix_row r where r.code = v_row_code;
      if v_row_section = 'statutory' and not (v_row_code = 'SR' and v_radio_4b_verified) then
        raise exception 'exclusive_surveyor_required_for_statutory: non-exclusive staff may only hold SR with verified Module 4B' using errcode = '22023';
      end if;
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
