-- Plan Approval Management (ADR-0046) — PA-7 (Plan Approval Letters & Regulated Issuance)

-- ============================================================================
-- Views
-- ============================================================================

create or replace view api.pa_letters with (security_invoker = true) as
select
  l.id,
  l.project_id,
  p.project_no,
  p.title as project_title,
  l.discipline_id,
  l.letter_no,
  l.letter_kind,
  l.status,
  l.title,
  l.summary_notes,
  l.prepared_by,
  private.user_display_name(l.prepared_by) as prepared_by_name,
  l.issued_by,
  private.user_display_name(l.issued_by) as issued_by_name,
  l.issued_at,
  l.superseded_by_letter_id,
  l.pdf_document_id,
  l.pdf_version_id,
  l.render_status,
  l.render_error,
  (select count(*)::int from pa.letter_item li where li.letter_id = l.id) as item_count,
  l.created_at,
  l.updated_at,
  l.row_version
from pa.letter l
join pa.project p on p.id = l.project_id;

grant select on api.pa_letters to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace view api.pa_letter_items with (security_invoker = true) as
select
  li.id,
  li.letter_id,
  l.project_id,
  l.letter_no,
  l.status as letter_status,
  li.document_id,
  d.document_no,
  d.title as document_title,
  d.discipline_row_code,
  li.revision_id,
  r.revision_label,
  li.determination,
  li.conditions_text,
  li.requires_survey_verification,
  li.verification_scope,
  coalesce(
    (select array_agg(iv.project_vessel_id order by iv.project_vessel_id)
       from pa.item_vessel iv
      where iv.letter_item_id = li.id),
    '{}'::uuid[]
  ) as project_vessel_ids,
  li.created_at,
  li.updated_at,
  li.row_version
from pa.letter_item li
join pa.letter l on l.id = li.letter_id
join pa.document d on d.id = li.document_id
join pa.document_revision r on r.id = li.revision_id;

grant select on api.pa_letter_items to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

-- ============================================================================
-- RPCs
-- ============================================================================

create or replace function api.pa_letter_create(
  p_project_id uuid,
  p_discipline_id uuid,
  p_title text,
  p_letter_kind text default 'approval',
  p_summary_notes text default null,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_proj pa.project;
  v_pd pa.project_discipline;
  v_id uuid;
begin
  perform private.assert_not_break_glass('pa.letter.prepare');
  perform private.assert_authority('pa.letter.prepare');

  if p_title is null or btrim(p_title) = '' then
    raise exception 'title_required' using errcode = '22023';
  end if;
  if p_letter_kind not in ('approval', 'comment_sheet', 'rejection', 'superseding_approval') then
    raise exception 'invalid_letter_kind' using errcode = '22023';
  end if;

  select * into v_proj from pa.project where id = p_project_id;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if not private.pa_can_read_project(v_proj.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  select * into v_pd from pa.project_discipline where id = p_discipline_id and project_id = p_project_id;
  if not found then
    raise exception 'discipline_project_mismatch' using errcode = '22023';
  end if;

  if not private.pa_user_qualified_for_project_discipline(private.uid(), v_proj.id, v_pd.discipline_row_code) then
    raise exception 'preparer_not_qualified' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'PA letter draft created'));

  insert into pa.letter (
    project_id, discipline_id, letter_kind, title, summary_notes, prepared_by
  ) values (
    v_proj.id, p_discipline_id, p_letter_kind, btrim(p_title),
    nullif(btrim(p_summary_notes), ''), private.uid()
  )
  returning id into v_id;

  perform private.emit_event(
    'pa.letter.created',
    'success',
    'pa_letter',
    v_id,
    v_proj.handling_unit_id,
    coalesce(nullif(btrim(p_reason), ''), 'PA letter draft created'),
    jsonb_build_object('project_id', v_proj.id, 'discipline_id', p_discipline_id, 'letter_kind', p_letter_kind)
  );

  return v_id;
end;
$$;

revoke all on function api.pa_letter_create(uuid, uuid, text, text, text, text) from public;
grant execute on function api.pa_letter_create(uuid, uuid, text, text, text, text) to
  int_surveyor, int_manager, int_coordinator;

create or replace function api.pa_letter_add_item(
  p_letter_id uuid,
  p_revision_id uuid,
  p_determination text,
  p_conditions_text text default null,
  p_requires_survey_verification boolean default false,
  p_verification_scope text default null,
  p_project_vessel_ids uuid[] default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_letter pa.letter;
  v_rev pa.document_revision;
  v_doc pa.document;
  v_item_id uuid;
  v_pv_id uuid;
begin
  perform private.assert_not_break_glass('pa.letter.prepare');
  perform private.assert_authority('pa.letter.prepare');

  if p_determination not in (
    'approved', 'approved_with_comments', 'examined_no_objection',
    'returned_for_resubmission', 'rejected', 'noted_for_information'
  ) then
    raise exception 'invalid_determination' using errcode = '22023';
  end if;

  select * into v_letter from pa.letter where id = p_letter_id for update;
  if not found then
    raise exception 'letter_not_found' using errcode = 'P0002';
  end if;
  if v_letter.status <> 'draft' then
    raise exception 'pa_letter_immutable' using errcode = '42501';
  end if;
  if not private.pa_can_read_project(v_letter.project_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  select * into v_rev from pa.document_revision where id = p_revision_id;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;
  select * into v_doc from pa.document where id = v_rev.document_id;
  if v_doc.project_id <> v_letter.project_id then
    raise exception 'revision_project_mismatch' using errcode = '22023';
  end if;

  perform private.pa_assert_qualified_for_revision(private.uid(), p_revision_id);
  perform private.set_change_context('PA letter item added');

  insert into pa.letter_item (
    letter_id, document_id, revision_id, determination,
    conditions_text, requires_survey_verification, verification_scope
  ) values (
    v_letter.id, v_doc.id, v_rev.id, p_determination,
    nullif(btrim(p_conditions_text), ''), coalesce(p_requires_survey_verification, false),
    nullif(btrim(p_verification_scope), '')
  )
  returning id into v_item_id;

  -- Scope item to explicitly provided project vessels, or inherit from revision_vessel / active project vessels
  if p_project_vessel_ids is not null and cardinality(p_project_vessel_ids) > 0 then
    foreach v_pv_id in array p_project_vessel_ids loop
      if not exists (
        select 1 from pa.project_vessel pv
         where pv.id = v_pv_id
           and pv.project_id = v_letter.project_id
      ) then
        raise exception 'vessel_not_in_project' using errcode = '22023';
      end if;
      insert into pa.item_vessel (letter_item_id, project_vessel_id, created_by)
      values (v_item_id, v_pv_id, private.uid())
      on conflict do nothing;
    end loop;
  else
    insert into pa.item_vessel (letter_item_id, project_vessel_id, created_by)
    select v_item_id, rv.project_vessel_id, private.uid()
      from pa.revision_vessel rv
     where rv.revision_id = v_rev.id
    on conflict do nothing;
  end if;

  return v_item_id;
end;
$$;

revoke all on function api.pa_letter_add_item(uuid, uuid, text, text, boolean, text, uuid[]) from public;
grant execute on function api.pa_letter_add_item(uuid, uuid, text, text, boolean, text, uuid[]) to
  int_surveyor, int_manager, int_coordinator;

create or replace function api.pa_letter_remove_item(p_letter_item_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item pa.letter_item;
  v_letter pa.letter;
begin
  perform private.assert_not_break_glass('pa.letter.prepare');
  perform private.assert_authority('pa.letter.prepare');

  select * into v_item from pa.letter_item where id = p_letter_item_id;
  if not found then
    raise exception 'letter_item_not_found' using errcode = 'P0002';
  end if;

  select * into v_letter from pa.letter where id = v_item.letter_id for update;
  if v_letter.status <> 'draft' then
    raise exception 'pa_letter_immutable' using errcode = '42501';
  end if;
  if not private.pa_can_read_project(v_letter.project_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  perform private.set_change_context('PA letter item removed');
  delete from pa.letter_item where id = p_letter_item_id;
end;
$$;

revoke all on function api.pa_letter_remove_item(uuid) from public;
grant execute on function api.pa_letter_remove_item(uuid) to
  int_surveyor, int_manager, int_coordinator;

create or replace function api.pa_letter_issue(
  p_letter_id uuid,
  p_expected_row_version int,
  p_reason text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_letter pa.letter;
  v_proj pa.project;
  v_item record;
  v_item_count int;
  v_letter_no text;
  v_open_nc int;
begin
  -- Step 1: Validate inputs & non-break-glass
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  perform private.assert_not_break_glass('pa.letter.issue');

  -- Step 2: Lock letter & check optimistic concurrency
  select * into v_letter from pa.letter where id = p_letter_id for update;
  if not found then
    raise exception 'letter_not_found' using errcode = 'P0002';
  end if;
  if v_letter.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_letter.status <> 'draft' then
    raise exception 'pa_letter_already_issued' using errcode = '40001';
  end if;

  -- Step 3: Scope check
  select * into v_proj from pa.project where id = v_letter.project_id;
  if not private.pa_can_read_project(v_proj.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  -- Step 4: Dual-eye SoD check for formal approval letters
  if v_letter.letter_kind in ('approval', 'superseding_approval')
     and v_letter.prepared_by = private.uid() then
    raise exception 'pa_letter_sod_violation' using errcode = '42501';
  end if;

  -- Step 5: Must contain at least one item
  select count(*)::int into v_item_count from pa.letter_item where letter_id = v_letter.id;
  if v_item_count = 0 then
    raise exception 'pa_letter_empty' using errcode = '22023';
  end if;

  -- Step 6 & 7: Verify matrix qualification & no open non-conformities on approved items
  for v_item in
    select li.*
      from pa.letter_item li
     where li.letter_id = v_letter.id
  loop
    perform private.pa_assert_qualified_for_revision(private.uid(), v_item.revision_id);

    if v_item.determination in ('approved', 'examined_no_objection') then
      select count(*)::int into v_open_nc
        from pa.comment c
       where c.revision_id = v_item.revision_id
         and c.severity = 'non_conformity'
         and c.status in ('open', 'responded');
      if v_open_nc > 0 then
        raise exception 'pa_open_non_conformity_blocks_approval' using errcode = '40001';
      end if;
    end if;
  end loop;

  -- Step 8: Assign sequential letter number
  v_letter_no := 'PAL-' || to_char(now() at time zone 'UTC', 'YYYY') || '-' || lpad(nextval('pa.letter_no_seq')::text, 5, '0');

  perform private.set_change_context(btrim(p_reason));

  -- Step 9: Mark letter issued & request background PDF rendering
  update pa.letter
     set status = 'issued',
         letter_no = v_letter_no,
         issued_by = private.uid(),
         issued_at = now(),
         render_status = 'pending',
         render_error = null
   where id = v_letter.id;

  -- Step 10: Mark each included revision as disposed
  update pa.document_revision r
     set status = 'disposed'
   where r.id in (
     select li.revision_id
       from pa.letter_item li
      where li.letter_id = v_letter.id
   );

  -- Step 10b: Create survey attention verification items for any letter item requiring survey verification
  insert into pa.survey_attention_verification (
    letter_item_id, project_vessel_id, ship_id, created_by
  )
  select li.id, iv.project_vessel_id, pv.ship_id, private.uid()
    from pa.letter_item li
    join pa.item_vessel iv on iv.letter_item_id = li.id
    join pa.project_vessel pv on pv.id = iv.project_vessel_id
   where li.letter_id = v_letter.id
     and li.requires_survey_verification is true
  on conflict (letter_item_id, project_vessel_id) do nothing;

  -- Step 11: Enqueue background PDF render job in core.outbox
  insert into core.outbox (kind, payload, enqueued_by)
  values (
    'pa_letter_render',
    jsonb_build_object(
      'letter_id', v_letter.id,
      'letter_no', v_letter_no,
      'project_id', v_proj.id
    ),
    private.uid()
  );

  -- Step 12: Emit regulated audit event
  perform private.emit_event(
    'pa.letter.issued',
    'success',
    'pa_letter',
    v_letter.id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object(
      'project_id', v_proj.id,
      'discipline_id', v_letter.discipline_id,
      'letter_no', v_letter_no,
      'letter_kind', v_letter.letter_kind,
      'item_count', v_item_count
    )
  );

  return v_letter_no;
end;
$$;

revoke all on function api.pa_letter_issue(uuid, int, text) from public;
grant execute on function api.pa_letter_issue(uuid, int, text) to
  int_surveyor, int_manager;
