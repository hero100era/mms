-- Plan Approval (ADR-0046) private helpers.
-- Note: functions referencing pa.* tables use LANGUAGE plpgsql so pgschema can
-- apply schema `private` before schema `pa`.

create or replace function private.pa_ship_scope_cols(p_ship_id uuid)
returns text[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_cols text[];
begin
  if p_ship_id is null then
    return '{}'::text[];
  end if;
  select coalesce(array_agg(distinct m.col_code order by m.col_code), '{}'::text[])
    into v_cols
    from pa.ship_scope_map m
   where m.type_mms = any (private.ship_all_types_mms(p_ship_id));
  return v_cols;
end;
$$;

revoke all on function private.pa_ship_scope_cols(uuid) from public;
grant execute on function private.pa_ship_scope_cols(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

-- Returns applicable plan-approval matrix scope columns for a ship + discipline
-- (filters out columns marked is_applicable = false in qual.matrix_cell_rule, e.g. PA_2K under BULK_OIL).
create or replace function private.pa_ship_applicable_scope_cols(
  p_ship_id uuid,
  p_discipline_row_code text
)
returns text[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_cols text[];
begin
  if p_ship_id is null or p_discipline_row_code is null then
    return '{}'::text[];
  end if;
  select coalesce(array_agg(u.col_code order by u.col_code), '{}'::text[])
    into v_cols
    from unnest(private.pa_ship_scope_cols(p_ship_id)) as u(col_code)
   where not exists (
     select 1
       from qual.matrix_cell_rule cr
      where cr.row_code = p_discipline_row_code
        and cr.col_code = u.col_code
        and cr.is_applicable is false
   );
  return v_cols;
end;
$$;

revoke all on function private.pa_ship_applicable_scope_cols(uuid, text) from public;
grant execute on function private.pa_ship_applicable_scope_cols(uuid, text) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace function private.qual_has_matrix_cell(
  p_user_id uuid,
  p_row_code text,
  p_col_code text,
  p_levels text[],
  p_at timestamptz default now()
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_user_id is null or p_row_code is null or p_col_code is null or p_levels is null then
    return false;
  end if;
  return exists (
    select 1
      from qual.staff_matrix_entry e
      join qual.matrix_row r
        on r.section = 'plan_approval'
       and r.code = e.row_code
     where e.user_id = p_user_id
       and e.row_code = p_row_code
       and e.col_code = p_col_code
       and e.status = 'active'
       and e.revoked_at is null
       and e.valid @> coalesce(p_at, now())
       and e.level = any(p_levels)
       and r.active is true
  );
end;
$$;

revoke all on function private.qual_has_matrix_cell(uuid, text, text, text[], timestamptz) from public;
grant execute on function private.qual_has_matrix_cell(uuid, text, text, text[], timestamptz) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace function private.pa_can_read_project(p_project_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_role text := private.active_role();
  v_uid uuid := private.uid();
  v_proj record;
begin
  if p_project_id is null then
    return false;
  end if;
  if private.is_worker() then
    return true;
  end if;
  if v_uid is null then
    return false;
  end if;
  if v_role in ('int_compliance', 'int_sysadmin') then
    return true;
  end if;

  if v_role = 'ext_user' then
    return exists (
      select 1
        from pa.project_party pp
       where pp.project_id = p_project_id
         and pp.org_id = any(private.my_org_ids())
    );
  end if;

  select p.office_unit_id, p.handling_unit_id
    into v_proj
    from pa.project p
   where p.id = p_project_id;
  if not found then
    return false;
  end if;

  if v_proj.handling_unit_id = any(private.my_units())
     or v_proj.office_unit_id = any(private.my_handling_offices()) then
    return true;
  end if;

  if exists (
    select 1
      from pa.project_discipline pd
     where pd.project_id = p_project_id
       and (
         pd.lead_user_id = v_uid
         or pd.reviewer_user_id = v_uid
         or exists (
           select 1
             from pa.project_discipline_member pm
            where pm.discipline_id = pd.id
              and pm.user_id = v_uid
         )
       )
  ) then
    return true;
  end if;

  return false;
end;
$$;

revoke all on function private.pa_can_read_project(uuid) from public;
grant execute on function private.pa_can_read_project(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace function private.pa_assert_project_manage_access(
  p_project_id uuid,
  p_action_code text default 'pa.project.manage'
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.active_role();
  v_proj record;
begin
  if v_role = 'int_sysadmin' then
    raise exception 'sysadmin_cannot_manage_pa_project' using errcode = '42501';
  end if;
  if v_role not in ('int_coordinator', 'int_manager') then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  perform private.assert_not_break_glass(p_action_code);
  perform private.assert_authority(p_action_code);

  if not private.user_in_department('plan_approval_centre') then
    raise exception 'pac_department_required' using errcode = '42501';
  end if;

  if p_project_id is not null then
    select p.office_unit_id, p.handling_unit_id
      into v_proj
      from pa.project p
     where p.id = p_project_id;
    if not found then
      raise exception 'project_not_found' using errcode = 'P0002';
    end if;
    if not (
      v_proj.handling_unit_id = any(private.my_units())
      or v_proj.office_unit_id = any(private.my_handling_offices())
    ) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;
end;
$$;

revoke all on function private.pa_assert_project_manage_access(uuid, text) from public;
grant execute on function private.pa_assert_project_manage_access(uuid, text) to
  int_coordinator, int_manager;

-- PA-4: Check if user holds Q/L matrix cell in discipline for >= 1 active vessel of project
create or replace function private.pa_user_qualified_for_project_discipline(
  p_user_id uuid,
  p_project_id uuid,
  p_discipline_row_code text,
  p_at timestamptz default now()
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_user_id is null or p_project_id is null or p_discipline_row_code is null then
    return false;
  end if;
  if exists (
    select 1 from pa.project_vessel pv
     where pv.project_id = p_project_id
       and pv.is_active is true
  ) then
    return exists (
      select 1
        from pa.project_vessel pv
        cross join lateral (
          select private.pa_ship_applicable_scope_cols(pv.ship_id, p_discipline_row_code) as cols
        ) sc
       where pv.project_id = p_project_id
         and pv.is_active is true
         and coalesce(array_length(sc.cols, 1), 0) > 0
         and not exists (
           select 1
             from unnest(sc.cols) as col_code
            where not private.qual_has_matrix_cell(
              p_user_id,
              p_discipline_row_code,
              col_code,
              array['Q', 'L'],
              p_at
            )
         )
    );
  end if;
  -- No active vessels linked yet: require any active Q/L cell in this discipline
  return exists (
    select 1
      from qual.staff_matrix_entry e
      join qual.matrix_row r
        on r.section = 'plan_approval'
       and r.code = e.row_code
     where e.user_id = p_user_id
       and e.row_code = p_discipline_row_code
       and e.status = 'active'
       and e.revoked_at is null
       and e.valid @> coalesce(p_at, now())
       and e.level in ('Q', 'L')
       and r.active is true
  );
end;
$$;

revoke all on function private.pa_user_qualified_for_project_discipline(uuid, uuid, text, timestamptz) from public;
grant execute on function private.pa_user_qualified_for_project_discipline(uuid, uuid, text, timestamptz) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

-- PA-5: Assert caller can write/upload to a PA project (register/submission)
create or replace function private.pa_assert_project_submission_writable(
  p_project_id uuid,
  p_primary_discipline_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.active_role();
  v_uid uuid := private.uid();
  v_proj record;
begin
  select p.id, p.status, p.office_unit_id, p.handling_unit_id
    into v_proj
    from pa.project p
   where p.id = p_project_id;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.status <> 'open' then
    raise exception 'project_not_open' using errcode = '22023';
  end if;

  if v_role = 'ext_user' then
    if not exists (
      select 1
        from pa.project_party pp
       where pp.project_id = p_project_id
         and pp.party_role in ('applicant', 'designer')
         and pp.org_id = any(private.my_writable_org_ids())
    ) then
      raise exception 'unauthorized' using errcode = '42501';
    end if;
    return;
  end if;

  if v_role = 'int_sysadmin' then
    raise exception 'sysadmin_cannot_manage_pa_project' using errcode = '42501';
  end if;

  -- Lead of primary PA discipline may also manage documents/submissions
  if p_primary_discipline_id is not null and exists (
    select 1 from pa.project_discipline pd
     where pd.id = p_primary_discipline_id
       and pd.lead_user_id = v_uid
  ) then
    return;
  end if;

  if v_role in ('int_surveyor', 'int_manager') and exists (
    select 1
      from pa.project_discipline pd
     where pd.project_id = p_project_id
       and pd.lead_user_id = v_uid
  ) then
    return;
  end if;

  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');
end;
$$;

revoke all on function private.pa_assert_project_submission_writable(uuid, uuid) from public;
grant execute on function private.pa_assert_project_submission_writable(uuid, uuid) to
  ext_user, int_surveyor, int_coordinator, int_manager;

create or replace function private.pa_assert_document_writable(p_document_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_doc record;
begin
  select d.id, d.project_id, d.primary_discipline_id, d.status
    into v_doc
    from pa.document d
   where d.id = p_document_id;
  if not found then
    raise exception 'pa_document_not_found' using errcode = 'P0002';
  end if;
  if v_doc.status <> 'active' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  perform private.pa_assert_project_submission_writable(v_doc.project_id, v_doc.primary_discipline_id);
end;
$$;

revoke all on function private.pa_assert_document_writable(uuid) from public;
grant execute on function private.pa_assert_document_writable(uuid) to
  ext_user, int_surveyor, int_coordinator, int_manager;

-- PA-5/PA-7: Assert user is qualified in exact (discipline, ship_scope_col) for EVERY vessel of a revision
create or replace function private.pa_assert_qualified_for_revision(
  p_user_id uuid,
  p_revision_id uuid,
  p_at timestamptz default now()
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_doc record;
  v_v record;
  v_all_cols text[];
  v_app_cols text[];
  v_col text;
  v_count int := 0;
begin
  select d.discipline_row_code, d.project_id
    into v_doc
    from pa.document_revision r
    join pa.document d on d.id = r.document_id
   where r.id = p_revision_id;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;

  if private.user_has_overdue_monitoring(p_user_id) then
    raise exception 'monitoring_overdue_or_unsatisfactory' using errcode = '42501';
  end if;

  for v_v in
    select s.id as ship_id
      from pa.revision_vessel rv
      join pa.project_vessel pv on pv.id = rv.project_vessel_id
      join fleet.ship s on s.id = pv.ship_id
     where rv.revision_id = p_revision_id
  loop
    v_count := v_count + 1;
    v_all_cols := private.pa_ship_scope_cols(v_v.ship_id);
    if coalesce(array_length(v_all_cols, 1), 0) = 0 then
      raise exception 'ship_scope_unmapped' using errcode = '22023';
    end if;
    v_app_cols := private.pa_ship_applicable_scope_cols(v_v.ship_id, v_doc.discipline_row_code);
    if coalesce(array_length(v_app_cols, 1), 0) = 0 then
      raise exception 'unqualified_for_discipline_scope' using errcode = '42501';
    end if;
    foreach v_col in array v_app_cols loop
      if not private.qual_has_matrix_cell(p_user_id, v_doc.discipline_row_code, v_col, array['Q', 'L'], p_at) then
        raise exception 'unqualified_for_discipline_scope' using errcode = '42501';
      end if;
    end loop;
  end loop;

  if v_count = 0 then
    raise exception 'revision_has_no_vessels' using errcode = '22023';
  end if;
end;
$$;

revoke all on function private.pa_assert_qualified_for_revision(uuid, uuid, timestamptz) from public;
grant execute on function private.pa_assert_qualified_for_revision(uuid, uuid, timestamptz) to
  int_surveyor, int_coordinator, int_manager, worker;

-- PA-5/PA-7: Helpers for core.document / core.upload hooks (safe for private-before-pa apply order)
create or replace function private.pa_can_read_pa_document(p_pa_document_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_project_id uuid;
begin
  select d.project_id into v_project_id from pa.document d where d.id = p_pa_document_id;
  if not found then
    return false;
  end if;
  return private.pa_can_read_project(v_project_id);
end;
$$;

revoke all on function private.pa_can_read_pa_document(uuid) from public;
grant execute on function private.pa_can_read_pa_document(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace function private.pa_can_read_pa_letter(p_pa_letter_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_rec record;
begin
  select l.project_id, l.status into v_rec from pa.letter l where l.id = p_pa_letter_id;
  if not found then
    return false;
  end if;
  if private.active_role() = 'ext_user' and v_rec.status <> 'issued' then
    return false;
  end if;
  return private.pa_can_read_project(v_rec.project_id);
end;
$$;

revoke all on function private.pa_can_read_pa_letter(uuid) from public;
grant execute on function private.pa_can_read_pa_letter(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace function private.pa_entity_scope_unit(p_entity_type text, p_entity_id uuid)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_unit_id uuid;
begin
  if p_entity_type = 'pa_document' then
    select p.handling_unit_id into v_unit_id
      from pa.document d
      join pa.project p on p.id = d.project_id
     where d.id = p_entity_id;
  elsif p_entity_type = 'pa_letter' then
    select p.handling_unit_id into v_unit_id
      from pa.letter l
      join pa.project p on p.id = l.project_id
     where l.id = p_entity_id;
  end if;
  return v_unit_id;
end;
$$;

revoke all on function private.pa_entity_scope_unit(text, uuid) from public;
grant execute on function private.pa_entity_scope_unit(text, uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;


create or replace function private.pa_project_appraisal_complete(p_project_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_active_docs int;
  v_undisposed_docs int;
  v_open_ncs int;
begin
  select count(*)::int into v_active_docs
    from pa.document d
   where d.project_id = p_project_id
     and d.status = 'active';

  if v_active_docs = 0 then
    return false;
  end if;

  -- Every active document must have at least one issued positive determination on a non-superseded/non-withdrawn revision
  select count(*)::int into v_undisposed_docs
    from pa.document d
   where d.project_id = p_project_id
     and d.status = 'active'
     and not exists (
       select 1
         from pa.letter_item li
         join pa.letter l on l.id = li.letter_id
         join pa.document_revision r on r.id = li.revision_id
        where li.document_id = d.id
          and l.status = 'issued'
          and r.status = 'disposed'
          and li.determination in ('approved', 'approved_with_comments', 'examined_no_objection', 'noted_for_information')
     );

  if v_undisposed_docs > 0 then
    return false;
  end if;

  select count(*)::int into v_open_ncs
    from pa.comment c
   where c.project_id = p_project_id
     and c.severity = 'non_conformity'
     and c.status in ('open', 'responded');

  return v_open_ncs = 0;
end;
$$;

revoke all on function private.pa_project_appraisal_complete(uuid) from public;
grant execute on function private.pa_project_appraisal_complete(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;


create or replace function private.pa_discipline_label(p_row_code text)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select r.label
    from qual.matrix_row r
   where r.section = 'plan_approval'
     and r.code = p_row_code
   limit 1;
$$;

revoke all on function private.pa_discipline_label(text) from public;
grant execute on function private.pa_discipline_label(text) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;


create or replace function private.pa_letter_render_complete(
  p_letter_id uuid,
  p_pdf_document_id uuid default null,
  p_pdf_version_id uuid default null,
  p_error text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_letter pa.letter;
begin
  select * into v_letter from pa.letter where id = p_letter_id for update;
  if not found then
    raise exception 'letter_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context(
    case when p_error is null then 'PA letter PDF rendered' else 'PA letter PDF render failed' end
  );

  if p_error is null then
    update pa.letter
       set pdf_document_id = p_pdf_document_id,
           pdf_version_id = p_pdf_version_id,
           render_status = 'rendered',
           render_error = null
     where id = v_letter.id;
  else
    update pa.letter
       set render_status = 'failed',
           render_error = left(p_error, 2000)
     where id = v_letter.id;
  end if;
end;
$$;

revoke all on function private.pa_letter_render_complete(uuid, uuid, uuid, text) from public;
grant execute on function private.pa_letter_render_complete(uuid, uuid, uuid, text) to worker;
