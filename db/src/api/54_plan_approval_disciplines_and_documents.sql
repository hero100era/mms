-- Plan Approval Management (ADR-0046) — PA-4 (Project Disciplines) & PA-5 (Document Register, Submissions, Revisions)

-- ============================================================================
-- PA-4 Views
-- ============================================================================

create or replace view api.pa_project_disciplines with (security_invoker = true) as
select
  pd.id,
  pd.project_id,
  p.project_no,
  p.title as project_title,
  pd.discipline_row_code,
  private.pa_discipline_label(pd.discipline_row_code) as discipline_label,
  pd.description,
  pd.status,
  p.office_unit_id,
  p.handling_unit_id,
  pd.lead_user_id,
  private.user_display_name(pd.lead_user_id) as lead_user_name,
  pd.reviewer_user_id,
  private.user_display_name(pd.reviewer_user_id) as reviewer_user_name,
  pd.closed_at,
  pd.closed_by,
  pd.close_reason,
  pd.created_at,
  pd.updated_at,
  pd.row_version
from pa.project_discipline pd
join pa.project p on p.id = pd.project_id;

grant select on api.pa_project_disciplines to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create or replace view api.pa_project_discipline_members with (security_invoker = true) as
select
  pm.discipline_id,
  pd.project_id,
  pm.user_id,
  private.user_display_name(pm.user_id) as user_name,
  pm.member_role,
  pm.added_at
from pa.project_discipline_member pm
join pa.project_discipline pd on pd.id = pm.discipline_id;

grant select on api.pa_project_discipline_members to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create or replace view api.staff_pa_qualifications with (security_invoker = true) as
select
  e.user_id,
  u.display_name,
  e.row_code as discipline_row_code,
  r.label as discipline_label,
  e.col_code as scope_col_code,
  c.label as scope_col_label,
  e.level,
  e.status,
  lower(e.valid) as valid_from,
  upper(e.valid) as valid_to
from qual.staff_matrix_entry e
join iam.app_user u on u.id = e.user_id
join qual.matrix_row r on r.section = 'plan_approval' and r.code = e.row_code
join qual.matrix_column c on c.section = 'plan_approval' and c.code = e.col_code
where true
  and e.status = 'active'
  and e.revoked_at is null
  and e.valid @> now()
  and r.active is true;

grant select on api.staff_pa_qualifications to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- ============================================================================
-- PA-5 Views
-- ============================================================================

create or replace view api.pa_documents with (security_invoker = true) as
select
  d.id,
  d.project_id,
  p.project_no,
  d.document_no,
  d.title,
  d.discipline_row_code,
  private.pa_discipline_label(d.discipline_row_code) as discipline_label,
  d.plan_type_code,
  pat.name as plan_type_name,
  (d.plan_type_code is not null) as is_statutory,
  d.purpose,
  d.primary_discipline_id,
  pd.description as primary_discipline_description,
  d.default_vessel_scope,
  d.alteration_basis_kind,
  d.alteration_basis_date,
  d.alteration_rules_edition,
  d.core_document_id,
  d.status,
  (select count(*)::int from pa.document_revision r where r.document_id = d.id) as revision_count,
  (select r.revision_label from pa.document_revision r where r.document_id = d.id order by r.created_at desc limit 1) as latest_revision_label,
  (select r.status from pa.document_revision r where r.document_id = d.id order by r.created_at desc limit 1) as latest_revision_status,
  d.created_at,
  d.created_by,
  d.updated_at,
  d.updated_by,
  d.row_version
from pa.document d
join pa.project p on p.id = d.project_id
join pa.project_discipline pd on pd.id = d.primary_discipline_id
left join core.plan_approval_type pat on pat.code = d.plan_type_code;

grant select on api.pa_documents to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create or replace view api.pa_submissions with (security_invoker = true) as
select
  s.id,
  s.project_id,
  p.project_no,
  s.submission_no,
  s.transmittal_ref,
  s.submitted_by_org_id,
  o.name as submitted_by_org_name,
  s.status,
  s.submitted_at,
  s.acknowledged_at,
  s.acknowledged_by,
  private.user_display_name(s.acknowledged_by) as acknowledged_by_name,
  (select count(*)::int from pa.document_revision r where r.submission_id = s.id) as revision_count,
  s.created_at,
  s.created_by,
  s.updated_at,
  s.updated_by,
  s.row_version
from pa.submission s
join pa.project p on p.id = s.project_id
left join party.organization o on o.id = s.submitted_by_org_id;

grant select on api.pa_submissions to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create or replace view api.pa_document_revisions with (security_invoker = true) as
select
  r.id,
  r.document_id,
  d.project_id,
  d.document_no,
  d.title as document_title,
  d.discipline_row_code,
  d.plan_type_code,
  d.primary_discipline_id,
  r.revision_label,
  r.core_version_id,
  cv.document_id as core_document_id,
  cv.revision_no as core_revision_no,
  cv.file_name,
  cv.mime_type,
  cv.byte_size,
  cv.scan_status,
  cv.storage_path,
  r.submission_id,
  sub.submission_no,
  sub.status as submission_status,
  r.status,
  coalesce(
    (select array_agg(rv.project_vessel_id order by rv.project_vessel_id)
       from pa.revision_vessel rv where rv.revision_id = r.id),
    '{}'::uuid[]
  ) as project_vessel_ids,
  (select count(*)::int from pa.revision_vessel rv where rv.revision_id = r.id) as vessel_count,
  r.created_at,
  r.created_by,
  r.updated_at,
  r.updated_by,
  r.row_version,
  r.stamped_core_version_id,
  scv.document_id as stamped_core_document_id,
  scv.revision_no as stamped_core_revision_no,
  scv.file_name as stamped_file_name,
  scv.mime_type as stamped_mime_type,
  scv.byte_size as stamped_byte_size,
  scv.scan_status as stamped_scan_status,
  r.stamped_at,
  r.stamped_by
from pa.document_revision r
join pa.document d on d.id = r.document_id
join core.document_version cv on cv.id = r.core_version_id
left join core.document_version scv on scv.id = r.stamped_core_version_id
join pa.submission sub on sub.id = r.submission_id;

grant select on api.pa_document_revisions to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- ============================================================================
-- PA-4 RPCs: Project Disciplines & Staff Assignment (project-oriented)
-- ============================================================================

create or replace function api.pa_project_discipline_create(
  p_project_id uuid,
  p_discipline_row_code text,
  p_description text default null,
  p_lead_user_id uuid default null,
  p_reviewer_user_id uuid default null,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_proj pa.project%rowtype;
  v_disc_id uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Plan approval discipline created');
begin
  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');

  select * into v_proj from pa.project where id = p_project_id for update;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.status <> 'open' then
    raise exception 'project_not_open' using errcode = '22023';
  end if;

  if p_discipline_row_code is null or not exists (
    select 1 from qual.matrix_row r
     where r.section = 'plan_approval'
       and r.code = p_discipline_row_code
       and r.active is true
  ) then
    raise exception 'discipline_not_plan_approval' using errcode = '22023';
  end if;

  if p_lead_user_id is not null and p_reviewer_user_id is not null and p_lead_user_id = p_reviewer_user_id then
    raise exception 'lead_and_reviewer_must_differ' using errcode = '42501';
  end if;

  if p_lead_user_id is not null then
    if not exists (select 1 from iam.app_user where id = p_lead_user_id and kind = 'internal' and status = 'active') then
      raise exception 'invalid_lead_user' using errcode = '22023';
    end if;
    if private.user_has_overdue_monitoring(p_lead_user_id) then
      raise exception 'monitoring_overdue_or_unsatisfactory' using errcode = '42501';
    end if;
    if not private.pa_user_qualified_for_project_discipline(p_lead_user_id, p_project_id, p_discipline_row_code) then
      raise exception 'unqualified_lead' using errcode = '42501';
    end if;
  end if;

  if p_reviewer_user_id is not null then
    if not exists (select 1 from iam.app_user where id = p_reviewer_user_id and kind = 'internal' and status = 'active') then
      raise exception 'invalid_reviewer_user' using errcode = '22023';
    end if;
    if private.user_has_overdue_monitoring(p_reviewer_user_id) then
      raise exception 'monitoring_overdue_or_unsatisfactory' using errcode = '42501';
    end if;
    if not private.pa_user_qualified_for_project_discipline(p_reviewer_user_id, p_project_id, p_discipline_row_code) then
      raise exception 'unqualified_reviewer' using errcode = '42501';
    end if;
  end if;

  perform private.set_change_context(v_reason);

  insert into pa.project_discipline (
    project_id, discipline_row_code, description, status,
    lead_user_id, reviewer_user_id
  )
  values (
    p_project_id,
    p_discipline_row_code,
    left(coalesce(nullif(btrim(p_description), ''), v_proj.project_no || ' — ' || p_discipline_row_code), 200),
    'open',
    p_lead_user_id,
    p_reviewer_user_id
  )
  returning id into v_disc_id;

  perform private.emit_event(
    'pa.discipline.created',
    'success',
    'pa.project_discipline',
    v_disc_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object(
      'project_id', p_project_id,
      'discipline_row_code', p_discipline_row_code,
      'lead_user_id', p_lead_user_id,
      'reviewer_user_id', p_reviewer_user_id
    )
  );

  return v_disc_id;
end;
$$;

revoke all on function api.pa_project_discipline_create(uuid, text, text, uuid, uuid, text) from public;
grant execute on function api.pa_project_discipline_create(uuid, text, text, uuid, uuid, text) to
  int_coordinator, int_manager;

create or replace function api.pa_project_discipline_assign(
  p_discipline_id uuid,
  p_lead_user_id uuid,
  p_reviewer_user_id uuid,
  p_member_ids uuid[] default null,
  p_expected_row_version int default null,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_disc pa.project_discipline%rowtype;
  v_proj pa.project%rowtype;
  v_uid uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Plan approval discipline team assigned');
begin
  select * into v_disc from pa.project_discipline where id = p_discipline_id for update;
  if not found then
    raise exception 'discipline_not_found' using errcode = 'P0002';
  end if;

  perform private.pa_assert_project_manage_access(v_disc.project_id, 'pa.project.manage');

  select * into v_proj from pa.project where id = v_disc.project_id;
  if v_proj.status <> 'open' or v_disc.status <> 'open' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  if p_expected_row_version is not null and v_disc.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if p_lead_user_id is null or p_reviewer_user_id is null then
    raise exception 'lead_and_reviewer_required' using errcode = '22023';
  end if;
  if p_lead_user_id = p_reviewer_user_id then
    raise exception 'lead_and_reviewer_must_differ' using errcode = '42501';
  end if;
  if not exists (select 1 from iam.app_user where id = p_lead_user_id and kind = 'internal' and status = 'active') then
    raise exception 'invalid_lead_user' using errcode = '22023';
  end if;
  if not exists (select 1 from iam.app_user where id = p_reviewer_user_id and kind = 'internal' and status = 'active') then
    raise exception 'invalid_reviewer_user' using errcode = '22023';
  end if;
  if p_member_ids is not null and p_reviewer_user_id = any(p_member_ids) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;

  if private.user_has_overdue_monitoring(p_lead_user_id) or private.user_has_overdue_monitoring(p_reviewer_user_id) then
    raise exception 'monitoring_overdue_or_unsatisfactory' using errcode = '42501';
  end if;
  if not private.pa_user_qualified_for_project_discipline(p_lead_user_id, v_disc.project_id, v_disc.discipline_row_code) then
    raise exception 'unqualified_lead' using errcode = '42501';
  end if;
  if not private.pa_user_qualified_for_project_discipline(p_reviewer_user_id, v_disc.project_id, v_disc.discipline_row_code) then
    raise exception 'unqualified_reviewer' using errcode = '42501';
  end if;

  perform private.set_change_context(v_reason);

  update pa.project_discipline
     set lead_user_id = p_lead_user_id,
         reviewer_user_id = p_reviewer_user_id,
         row_version = row_version + 1
   where id = p_discipline_id;

  if p_member_ids is not null then
    delete from pa.project_discipline_member
     where discipline_id = p_discipline_id
       and not (user_id = any(p_member_ids));

    foreach v_uid in array p_member_ids loop
      if v_uid is not null and v_uid <> p_lead_user_id and v_uid <> p_reviewer_user_id then
        insert into pa.project_discipline_member (discipline_id, user_id, member_role, added_by)
        values (p_discipline_id, v_uid, 'participant', private.uid())
        on conflict (discipline_id, user_id) do nothing;
      end if;
    end loop;
  end if;

  perform private.emit_event(
    'pa.discipline.assigned',
    'success',
    'pa.project_discipline',
    p_discipline_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object(
      'project_id', v_disc.project_id,
      'discipline_row_code', v_disc.discipline_row_code,
      'lead_user_id', p_lead_user_id,
      'reviewer_user_id', p_reviewer_user_id
    )
  );

  return p_discipline_id;
end;
$$;

revoke all on function api.pa_project_discipline_assign(uuid, uuid, uuid, uuid[], int, text) from public;
grant execute on function api.pa_project_discipline_assign(uuid, uuid, uuid, uuid[], int, text) to
  int_coordinator, int_manager;

create or replace function api.pa_project_discipline_close(
  p_discipline_id uuid,
  p_expected_row_version int,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_disc pa.project_discipline%rowtype;
  v_proj pa.project%rowtype;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_disc from pa.project_discipline where id = p_discipline_id for update;
  if not found then
    raise exception 'discipline_not_found' using errcode = 'P0002';
  end if;

  perform private.pa_assert_project_manage_access(v_disc.project_id, 'pa.project.manage');

  if v_disc.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_disc.status <> 'open' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  if exists (
    select 1
      from pa.document d
      join pa.document_revision r on r.document_id = d.id
     where d.primary_discipline_id = p_discipline_id
       and d.status = 'active'
       and r.status in ('submitted', 'under_review')
  ) then
    raise exception 'pa_discipline_has_open_revisions' using errcode = '40001';
  end if;

  if exists (
    select 1
      from pa.letter l
     where l.discipline_id = p_discipline_id
       and l.status = 'draft'
  ) then
    raise exception 'pa_discipline_has_draft_letters' using errcode = '40001';
  end if;

  if exists (
    select 1
      from pa.comment c
     where c.discipline_id = p_discipline_id
       and c.severity = 'non_conformity'
       and c.status in ('open', 'responded')
  ) then
    raise exception 'pa_discipline_has_open_non_conformities' using errcode = '40001';
  end if;

  select * into v_proj from pa.project where id = v_disc.project_id;
  perform private.set_change_context(btrim(p_reason));

  update pa.project_discipline
     set status = 'closed',
         closed_at = now(),
         closed_by = private.uid(),
         close_reason = btrim(p_reason),
         row_version = row_version + 1
   where id = p_discipline_id;

  perform private.emit_event(
    'pa.discipline.closed',
    'success',
    'pa.project_discipline',
    p_discipline_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object(
      'project_id', v_disc.project_id,
      'discipline_row_code', v_disc.discipline_row_code
    )
  );

  return p_discipline_id;
end;
$$;

revoke all on function api.pa_project_discipline_close(uuid, int, text) from public;
grant execute on function api.pa_project_discipline_close(uuid, int, text) to
  int_coordinator, int_manager;

create or replace function api.pa_assignable_staff(
  p_project_id uuid,
  p_discipline_row_code text
)
returns table (
  user_id uuid,
  display_name text,
  email text,
  unit_code text,
  job_title_code text,
  job_family text,
  can_lead boolean,
  can_review boolean,
  monitoring_status text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not private.pa_can_read_project(p_project_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  return query
  with active_pos as (
    select distinct on (sp.user_id)
      sp.user_id,
      sp.job_title_code,
      sp.job_family,
      u.code as unit_code
    from iam.staff_position sp
    join core.org_unit u on u.id = sp.unit_id
    where sp.valid @> now()
    order by sp.user_id, lower(sp.valid) desc
  )
  select
    au.id as user_id,
    au.display_name,
    au.email,
    ap.unit_code,
    ap.job_title_code,
    ap.job_family,
    (
      not private.user_has_overdue_monitoring(au.id)
      and private.pa_user_qualified_for_project_discipline(au.id, p_project_id, p_discipline_row_code)
    ) as can_lead,
    (
      not private.user_has_overdue_monitoring(au.id)
      and private.pa_user_qualified_for_project_discipline(au.id, p_project_id, p_discipline_row_code)
    ) as can_review,
    case when private.user_has_overdue_monitoring(au.id) then 'overdue' else 'current' end as monitoring_status
  from iam.app_user au
  join active_pos ap on ap.user_id = au.id
  where au.kind = 'internal'
    and au.status = 'active'
    and (
      private.pa_user_qualified_for_project_discipline(au.id, p_project_id, p_discipline_row_code)
      or ap.job_family in ('plan', 'management')
    )
  order by can_lead desc, au.display_name asc;
end;
$$;

revoke all on function api.pa_assignable_staff(uuid, text) from public;
grant execute on function api.pa_assignable_staff(uuid, text) to
  int_surveyor, int_coordinator, int_manager, int_compliance;

-- ============================================================================
-- PA-5 RPCs: Documents, Submissions, Revisions
-- ============================================================================

create or replace function api.pa_document_register(
  p_project_id uuid,
  p_document_no text,
  p_title text,
  p_discipline_row_code text,
  p_primary_discipline_id uuid,
  p_plan_type_code text default null,
  p_purpose text default 'approval',
  p_default_vessel_scope text default 'all',
  p_alteration_basis_kind text default null,
  p_alteration_basis_date date default null,
  p_alteration_rules_edition text default null,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_pd pa.project_discipline%rowtype;
  v_proj pa.project%rowtype;
  v_doc_id uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Plan approval document registered');
begin
  perform private.pa_assert_project_submission_writable(p_project_id, p_primary_discipline_id);

  select * into v_proj from pa.project where id = p_project_id;
  select * into v_pd from pa.project_discipline where id = p_primary_discipline_id and project_id = p_project_id;
  if not found then
    raise exception 'primary_discipline_not_in_project' using errcode = '22023';
  end if;
  if v_pd.discipline_row_code <> p_discipline_row_code then
    raise exception 'primary_discipline_mismatch' using errcode = '22023';
  end if;
  if p_document_no is null or length(btrim(p_document_no)) < 1 then
    raise exception 'document_no_required' using errcode = '22023';
  end if;
  if p_title is null or length(btrim(p_title)) < 2 or length(btrim(p_title)) > 300 then
    raise exception 'invalid_document_title' using errcode = '22023';
  end if;
  if p_purpose not in ('approval', 'information') then
    raise exception 'invalid_document_purpose' using errcode = '22023';
  end if;
  if p_default_vessel_scope not in ('all', 'selected') then
    raise exception 'invalid_vessel_scope' using errcode = '22023';
  end if;

  perform private.set_change_context(v_reason);

  insert into pa.document (
    project_id, document_no, title, discipline_row_code, plan_type_code,
    purpose, primary_discipline_id, default_vessel_scope,
    alteration_basis_kind, alteration_basis_date, alteration_rules_edition, status
  )
  values (
    p_project_id, btrim(p_document_no), btrim(p_title), p_discipline_row_code, nullif(btrim(p_plan_type_code), ''),
    p_purpose, p_primary_discipline_id, p_default_vessel_scope,
    nullif(btrim(p_alteration_basis_kind), ''), p_alteration_basis_date, nullif(btrim(p_alteration_rules_edition), ''), 'active'
  )
  returning id into v_doc_id;

  perform private.emit_event(
    'pa.document.registered',
    'success',
    'pa.document',
    v_doc_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object(
      'project_id', p_project_id,
      'document_no', btrim(p_document_no),
      'discipline_row_code', p_discipline_row_code,
      'plan_type_code', nullif(btrim(p_plan_type_code), ''),
      'primary_discipline_id', p_primary_discipline_id
    )
  );

  return v_doc_id;
end;
$$;

revoke all on function api.pa_document_register(uuid, text, text, text, uuid, text, text, text, text, date, text, text) from public;
grant execute on function api.pa_document_register(uuid, text, text, text, uuid, text, text, text, text, date, text, text) to
  ext_user, int_surveyor, int_coordinator, int_manager;

create or replace function api.pa_document_update(
  p_document_id uuid,
  p_title text,
  p_plan_type_code text,
  p_purpose text,
  p_default_vessel_scope text,
  p_alteration_basis_kind text,
  p_alteration_basis_date date,
  p_alteration_rules_edition text,
  p_expected_row_version int,
  p_reason text
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_doc pa.document%rowtype;
  v_proj pa.project%rowtype;
  v_new_ver int;
begin
  perform private.pa_assert_document_writable(p_document_id);

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_doc from pa.document where id = p_document_id for update;
  if v_doc.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  select * into v_proj from pa.project where id = v_doc.project_id;

  perform private.set_change_context(btrim(p_reason));

  update pa.document
     set title = btrim(p_title),
         plan_type_code = nullif(btrim(p_plan_type_code), ''),
         purpose = p_purpose,
         default_vessel_scope = p_default_vessel_scope,
         alteration_basis_kind = nullif(btrim(p_alteration_basis_kind), ''),
         alteration_basis_date = p_alteration_basis_date,
         alteration_rules_edition = nullif(btrim(p_alteration_rules_edition), '')
   where id = p_document_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.document.updated',
    'success',
    'pa.document',
    p_document_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('project_id', v_doc.project_id, 'title', btrim(p_title))
  );

  return v_new_ver;
end;
$$;

revoke all on function api.pa_document_update(uuid, text, text, text, text, text, date, text, int, text) from public;
grant execute on function api.pa_document_update(uuid, text, text, text, text, text, date, text, int, text) to
  ext_user, int_surveyor, int_coordinator, int_manager;

create or replace function api.pa_document_cancel(
  p_document_id uuid,
  p_expected_row_version int,
  p_reason text
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_doc pa.document%rowtype;
  v_proj pa.project%rowtype;
  v_new_ver int;
begin
  perform private.pa_assert_document_writable(p_document_id);

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_doc from pa.document where id = p_document_id for update;
  if v_doc.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  select * into v_proj from pa.project where id = v_doc.project_id;

  perform private.set_change_context(btrim(p_reason));

  update pa.document
     set status = 'cancelled'
   where id = p_document_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.document.cancelled',
    'success',
    'pa.document',
    p_document_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('project_id', v_doc.project_id, 'document_no', v_doc.document_no)
  );

  return v_new_ver;
end;
$$;

revoke all on function api.pa_document_cancel(uuid, int, text) from public;
grant execute on function api.pa_document_cancel(uuid, int, text) to
  int_surveyor, int_coordinator, int_manager;

create or replace function api.pa_submission_create(
  p_project_id uuid,
  p_transmittal_ref text default null,
  p_submitted_by_org_id uuid default null,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_proj pa.project%rowtype;
  v_next_no int;
  v_org_id uuid := p_submitted_by_org_id;
  v_sub_id uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Submission draft created');
begin
  perform private.pa_assert_project_submission_writable(p_project_id);

  select * into v_proj from pa.project where id = p_project_id for update;

  if private.active_role() = 'ext_user' then
    if v_org_id is null then
      select pp.org_id into v_org_id
        from pa.project_party pp
       where pp.project_id = p_project_id
         and pp.party_role in ('applicant', 'designer')
         and pp.org_id = any(private.my_writable_org_ids())
       order by pp.created_at asc limit 1;
    elsif not (v_org_id = any(private.my_writable_org_ids())) then
      raise exception 'unauthorized' using errcode = '42501';
    end if;
  elsif v_org_id is null then
    select pp.org_id into v_org_id
      from pa.project_party pp
     where pp.project_id = p_project_id and pp.party_role = 'applicant'
     order by pp.created_at asc limit 1;
  end if;

  select coalesce(max(s.submission_no), 0) + 1 into v_next_no
    from pa.submission s
   where s.project_id = p_project_id;

  perform private.set_change_context(v_reason);

  insert into pa.submission (project_id, submission_no, transmittal_ref, submitted_by_org_id, status)
  values (p_project_id, v_next_no, nullif(btrim(p_transmittal_ref), ''), v_org_id, 'draft')
  returning id into v_sub_id;

  return v_sub_id;
end;
$$;

revoke all on function api.pa_submission_create(uuid, text, uuid, text) from public;
grant execute on function api.pa_submission_create(uuid, text, uuid, text) to
  ext_user, int_surveyor, int_coordinator, int_manager;

create or replace function api.pa_revision_attach(
  p_submission_id uuid,
  p_document_id uuid,
  p_revision_label text,
  p_core_version_id uuid,
  p_project_vessel_ids uuid[] default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sub pa.submission%rowtype;
  v_doc pa.document%rowtype;
  v_cv record;
  v_rev_id uuid;
  v_pv_ids uuid[];
  v_pv_id uuid;
begin
  select * into v_sub from pa.submission where id = p_submission_id for update;
  if not found then
    raise exception 'submission_not_found' using errcode = 'P0002';
  end if;
  if v_sub.status <> 'draft' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  perform private.pa_assert_document_writable(p_document_id);

  select * into v_doc from pa.document where id = p_document_id;
  if v_doc.project_id <> v_sub.project_id then
    raise exception 'document_project_mismatch' using errcode = '22023';
  end if;

  select cv.id, cd.entity_type, cd.entity_id
    into v_cv
    from core.document_version cv
    join core.document cd on cd.id = cv.document_id
   where cv.id = p_core_version_id;
  if not found or v_cv.entity_type <> 'pa_document' or v_cv.entity_id <> p_document_id then
    raise exception 'document_version_mismatch' using errcode = '22023';
  end if;

  if p_project_vessel_ids is not null and array_length(p_project_vessel_ids, 1) > 0 then
    v_pv_ids := p_project_vessel_ids;
  elsif v_doc.default_vessel_scope = 'all' then
    select coalesce(array_agg(pv.id order by pv.created_at), '{}'::uuid[])
      into v_pv_ids
      from pa.project_vessel pv
     where pv.project_id = v_doc.project_id
       and pv.is_active is true;
  else
    v_pv_ids := '{}'::uuid[];
  end if;

  if coalesce(array_length(v_pv_ids, 1), 0) = 0 then
    raise exception 'revision_vessels_required' using errcode = '22023';
  end if;

  -- Verify every vessel belongs to this project
  if exists (
    select 1 from unnest(v_pv_ids) x(id)
     where not exists (
       select 1 from pa.project_vessel pv
        where pv.id = x.id and pv.project_id = v_doc.project_id
     )
  ) then
    raise exception 'vessel_not_in_project' using errcode = '22023';
  end if;

  perform private.set_change_context('Revision attached to submission');

  begin
    insert into pa.document_revision (document_id, revision_label, core_version_id, submission_id, status)
    values (p_document_id, btrim(p_revision_label), p_core_version_id, p_submission_id, 'submitted')
    returning id into v_rev_id;
  exception when unique_violation then
    raise exception 'revision_label_conflict' using errcode = '23505';
  end;

  foreach v_pv_id in array v_pv_ids loop
    insert into pa.revision_vessel (revision_id, project_vessel_id, created_by)
    values (v_rev_id, v_pv_id, private.uid())
    on conflict do nothing;
  end loop;

  return v_rev_id;
end;
$$;

revoke all on function api.pa_revision_attach(uuid, uuid, text, uuid, uuid[]) from public;
grant execute on function api.pa_revision_attach(uuid, uuid, text, uuid, uuid[]) to
  ext_user, int_surveyor, int_coordinator, int_manager;

create or replace function api.pa_revision_detach(p_revision_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rev pa.document_revision%rowtype;
  v_sub pa.submission%rowtype;
begin
  select * into v_rev from pa.document_revision where id = p_revision_id for update;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;
  select * into v_sub from pa.submission where id = v_rev.submission_id for update;
  if v_sub.status <> 'draft' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  perform private.pa_assert_document_writable(v_rev.document_id);

  perform private.set_change_context('Revision detached from draft submission');
  delete from pa.revision_vessel where revision_id = p_revision_id;
  delete from pa.document_revision where id = p_revision_id;
end;
$$;

revoke all on function api.pa_revision_detach(uuid) from public;
grant execute on function api.pa_revision_detach(uuid) to
  ext_user, int_surveyor, int_coordinator, int_manager;

create or replace function api.pa_revision_attach_stamped(
  p_revision_id uuid,
  p_stamped_core_version_id uuid,
  p_reason text default null
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rev pa.document_revision%rowtype;
  v_cv record;
  v_new_ver int;
begin
  if private.active_role() not in ('int_surveyor', 'int_coordinator', 'int_manager') then
    raise exception 'unauthorized' using errcode = '42501';
  end if;

  select * into v_rev from pa.document_revision where id = p_revision_id for update;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;

  if v_rev.status in ('withdrawn', 'superseded') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  perform private.pa_assert_document_writable(v_rev.document_id);

  if p_stamped_core_version_id = v_rev.core_version_id then
    raise exception 'stamped_version_same_as_original' using errcode = '22023';
  end if;

  select cv.id, cd.entity_type, cd.entity_id
    into v_cv
    from core.document_version cv
    join core.document cd on cd.id = cv.document_id
   where cv.id = p_stamped_core_version_id;
  if not found or v_cv.entity_type <> 'pa_document' or v_cv.entity_id <> v_rev.document_id then
    raise exception 'document_version_mismatch' using errcode = '22023';
  end if;

  perform private.set_change_context(
    coalesce(nullif(btrim(p_reason), ''), 'Stamped/approved drawing attached to revision')
  );

  begin
    update pa.document_revision
       set stamped_core_version_id = p_stamped_core_version_id,
           stamped_at = now(),
           stamped_by = private.uid()
     where id = p_revision_id
    returning row_version into v_new_ver;
  exception when unique_violation then
    raise exception 'stamped_version_already_attached' using errcode = '23505';
  end;

  return v_new_ver;
end;
$$;

revoke all on function api.pa_revision_attach_stamped(uuid, uuid, text) from public;
grant execute on function api.pa_revision_attach_stamped(uuid, uuid, text) to
  int_surveyor, int_coordinator, int_manager;

create or replace function api.pa_revision_set_vessels(
  p_revision_id uuid,
  p_project_vessel_ids uuid[],
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rev pa.document_revision%rowtype;
  v_doc pa.document%rowtype;
  v_proj pa.project%rowtype;
  v_pv_id uuid;
begin
  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  select * into v_rev from pa.document_revision where id = p_revision_id for update;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;
  if v_rev.status in ('disposed', 'superseded', 'withdrawn') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  perform private.pa_assert_document_writable(v_rev.document_id);

  select * into v_doc from pa.document where id = v_rev.document_id;
  select * into v_proj from pa.project where id = v_doc.project_id;

  if coalesce(array_length(p_project_vessel_ids, 1), 0) = 0 then
    raise exception 'revision_vessels_required' using errcode = '22023';
  end if;
  if exists (
    select 1 from unnest(p_project_vessel_ids) x(id)
     where not exists (
       select 1 from pa.project_vessel pv where pv.id = x.id and pv.project_id = v_doc.project_id
     )
  ) then
    raise exception 'vessel_not_in_project' using errcode = '22023';
  end if;

  perform private.set_change_context(btrim(p_reason));
  delete from pa.revision_vessel where revision_id = p_revision_id;
  foreach v_pv_id in array p_project_vessel_ids loop
    insert into pa.revision_vessel (revision_id, project_vessel_id, created_by)
    values (p_revision_id, v_pv_id, private.uid())
    on conflict do nothing;
  end loop;

  perform private.emit_event(
    'pa.revision.vessels_changed',
    'success',
    'pa.document_revision',
    p_revision_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('project_id', v_doc.project_id, 'project_vessel_ids', p_project_vessel_ids)
  );
end;
$$;

revoke all on function api.pa_revision_set_vessels(uuid, uuid[], text) from public;
grant execute on function api.pa_revision_set_vessels(uuid, uuid[], text) to
  ext_user, int_surveyor, int_coordinator, int_manager;

create or replace function api.pa_revision_withdraw(
  p_revision_id uuid,
  p_expected_row_version int,
  p_reason text
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rev pa.document_revision%rowtype;
  v_doc pa.document%rowtype;
  v_proj pa.project%rowtype;
  v_new_ver int;
begin
  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  select * into v_rev from pa.document_revision where id = p_revision_id for update;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;
  if v_rev.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_rev.status in ('disposed', 'withdrawn') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  perform private.pa_assert_document_writable(v_rev.document_id);

  select * into v_doc from pa.document where id = v_rev.document_id;
  select * into v_proj from pa.project where id = v_doc.project_id;

  perform private.set_change_context(btrim(p_reason));
  update pa.document_revision
     set status = 'withdrawn'
   where id = p_revision_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.revision.withdrawn',
    'success',
    'pa.document_revision',
    p_revision_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('project_id', v_doc.project_id, 'document_id', v_doc.id, 'revision_label', v_rev.revision_label)
  );

  return v_new_ver;
end;
$$;

revoke all on function api.pa_revision_withdraw(uuid, int, text) from public;
grant execute on function api.pa_revision_withdraw(uuid, int, text) to
  ext_user, int_surveyor, int_coordinator, int_manager;

create or replace function api.pa_submission_submit(
  p_submission_id uuid,
  p_expected_row_version int,
  p_reason text default null
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sub pa.submission%rowtype;
  v_proj pa.project%rowtype;
  v_rev_count int;
  v_new_ver int;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Submission submitted');
begin
  select * into v_sub from pa.submission where id = p_submission_id for update;
  if not found then
    raise exception 'submission_not_found' using errcode = 'P0002';
  end if;
  if v_sub.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_sub.status <> 'draft' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  perform private.pa_assert_project_submission_writable(v_sub.project_id);

  select * into v_proj from pa.project where id = v_sub.project_id;

  select count(*)::int into v_rev_count
    from pa.document_revision r
   where r.submission_id = p_submission_id;
  if v_rev_count = 0 then
    raise exception 'submission_empty' using errcode = '22023';
  end if;

  -- Every attached revision must have a clean scan_status
  if exists (
    select 1
      from pa.document_revision r
      join core.document_version cv on cv.id = r.core_version_id
     where r.submission_id = p_submission_id
       and cv.scan_status <> 'clean'
  ) then
    raise exception 'revision_not_clean' using errcode = '22023';
  end if;

  perform private.set_change_context(v_reason);

  update pa.submission
     set status = 'submitted',
         submitted_at = now()
   where id = p_submission_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.submission.submitted',
    'success',
    'pa.submission',
    p_submission_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object('project_id', v_sub.project_id, 'submission_no', v_sub.submission_no, 'revision_count', v_rev_count)
  );

  return v_new_ver;
end;
$$;

revoke all on function api.pa_submission_submit(uuid, int, text) from public;
grant execute on function api.pa_submission_submit(uuid, int, text) to
  ext_user, int_surveyor, int_coordinator, int_manager;

create or replace function api.pa_submission_acknowledge(
  p_submission_id uuid,
  p_expected_row_version int,
  p_reason text default null
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sub pa.submission%rowtype;
  v_proj pa.project%rowtype;
  v_new_ver int;
  v_rec record;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Submission acknowledged by PAC');
begin
  select * into v_sub from pa.submission where id = p_submission_id for update;
  if not found then
    raise exception 'submission_not_found' using errcode = 'P0002';
  end if;
  perform private.pa_assert_project_manage_access(v_sub.project_id, 'pa.project.manage');

  if v_sub.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_sub.status <> 'submitted' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  select * into v_proj from pa.project where id = v_sub.project_id;

  perform private.set_change_context(v_reason);

  update pa.submission
     set status = 'acknowledged',
         acknowledged_at = now(),
         acknowledged_by = private.uid()
   where id = p_submission_id
   returning row_version into v_new_ver;

  -- Move attached revisions from submitted -> under_review
  update pa.document_revision
     set status = 'under_review'
   where submission_id = p_submission_id
     and status = 'submitted';

  -- Enqueue one outbox row per recipient email (C10 strict single-recipient payload)
  for v_rec in
    select distinct coalesce(nullif(btrim(m.work_email), ''), nullif(btrim(u.email), '')) as email
      from pa.project_party pp
      join iam.org_membership m on m.org_id = pp.org_id
      join iam.app_user u on u.id = m.user_id
     where pp.project_id = v_sub.project_id
       and pp.party_role = 'applicant'
       and m.revoked_at is null
       and m.valid @> now()
       and u.status = 'active'
       and coalesce(nullif(btrim(m.work_email), ''), nullif(btrim(u.email), '')) is not null
  loop
    insert into core.outbox (kind, payload, status, enqueued_by)
    values (
      'pa_submission_acknowledged_email',
      jsonb_build_object(
        'recipient', v_rec.email,
        'projectId', v_sub.project_id,
        'projectNo', v_proj.project_no,
        'submissionId', v_sub.id,
        'submissionNo', v_sub.submission_no
      ),
      'pending',
      private.uid()
    );
  end loop;

  perform private.emit_event(
    'pa.submission.acknowledged',
    'success',
    'pa.submission',
    p_submission_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object('project_id', v_sub.project_id, 'submission_no', v_sub.submission_no)
  );

  return v_new_ver;
end;
$$;

revoke all on function api.pa_submission_acknowledge(uuid, int, text) from public;
grant execute on function api.pa_submission_acknowledge(uuid, int, text) to
  int_coordinator, int_manager;
