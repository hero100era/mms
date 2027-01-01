-- Plan Approval Management (ADR-0046) — PA-6 (Review Comments, Responses, Consultations)

-- ============================================================================
-- Views
-- ============================================================================

create or replace view api.pa_comments with (security_invoker = true) as
select
  c.id,
  c.project_id,
  p.project_no,
  c.document_id,
  d.document_no,
  d.title as document_title,
  c.revision_id,
  r.revision_label,
  c.discipline_id,
  c.comment_no,
  c.severity,
  c.rule_reference,
  c.title,
  c.body,
  c.status,
  c.raised_by,
  private.user_display_name(c.raised_by) as raised_by_name,
  c.raised_at,
  c.closed_by,
  private.user_display_name(c.closed_by) as closed_by_name,
  c.closed_at,
  c.closure_note,
  c.resolved_in_revision_id,
  c.created_at,
  c.updated_at,
  c.row_version
from pa.comment c
join pa.project p on p.id = c.project_id
join pa.document d on d.id = c.document_id
join pa.document_revision r on r.id = c.revision_id;

grant select on api.pa_comments to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create or replace view api.pa_comment_responses with (security_invoker = true) as
select
  cr.id,
  cr.comment_id,
  c.project_id,
  c.document_id,
  cr.responder_org_id,
  o.name as responder_org_name,
  cr.body,
  cr.proposed_revision_id,
  cr.created_at,
  cr.created_by,
  private.user_display_name(cr.created_by) as created_by_name
from pa.comment_response cr
join pa.comment c on c.id = cr.comment_id
left join party.organization o on o.id = cr.responder_org_id;

grant select on api.pa_comment_responses to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create or replace view api.pa_consultations with (security_invoker = true) as
select
  cn.id,
  cn.project_id,
  p.project_no,
  cn.document_id,
  d.document_no,
  d.title as document_title,
  cn.revision_id,
  r.revision_label,
  cn.requesting_discipline_id,
  cn.target_discipline_row_code,
  mr.label as target_discipline_label,
  cn.assigned_user_id,
  private.user_display_name(cn.assigned_user_id) as assigned_user_name,
  cn.question,
  cn.status,
  cn.response_text,
  cn.responded_by,
  private.user_display_name(cn.responded_by) as responded_by_name,
  cn.responded_at,
  cn.created_at,
  cn.updated_at,
  cn.row_version
from pa.consultation cn
join pa.project p on p.id = cn.project_id
join pa.document d on d.id = cn.document_id
join pa.document_revision r on r.id = cn.revision_id
left join qual.matrix_row mr
  on mr.section = 'plan_approval'
 and mr.code = cn.target_discipline_row_code;

grant select on api.pa_consultations to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- ============================================================================
-- RPCs
-- ============================================================================

create or replace function api.pa_comment_create(
  p_revision_id uuid,
  p_severity text,
  p_title text,
  p_body text,
  p_rule_reference text default null,
  p_discipline_id uuid default null,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rev pa.document_revision;
  v_doc pa.document;
  v_proj pa.project;
  v_next_no int;
  v_id uuid;
begin
  if p_severity not in ('non_conformity', 'observation', 'for_information', 'survey_attention') then
    raise exception 'invalid_comment_severity' using errcode = '22023';
  end if;
  if p_title is null or btrim(p_title) = '' then
    raise exception 'title_required' using errcode = '22023';
  end if;
  if p_body is null or btrim(p_body) = '' then
    raise exception 'body_required' using errcode = '22023';
  end if;

  select * into v_rev from pa.document_revision where id = p_revision_id;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;

  select * into v_doc from pa.document where id = v_rev.document_id for update;
  select * into v_proj from pa.project where id = v_doc.project_id;

  if not private.pa_can_read_project(v_proj.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if private.active_role() = 'ext_user' then
    raise exception 'internal_only' using errcode = '42501';
  end if;

  perform private.pa_assert_qualified_for_revision(private.uid(), p_revision_id);

  select coalesce(max(comment_no), 0) + 1 into v_next_no
    from pa.comment
   where document_id = v_doc.id;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'PA comment raised'));

  insert into pa.comment (
    project_id, document_id, revision_id, discipline_id,
    comment_no, severity, rule_reference, title, body, raised_by
  ) values (
    v_proj.id, v_doc.id, v_rev.id, coalesce(p_discipline_id, v_doc.primary_discipline_id),
    v_next_no, p_severity, nullif(btrim(p_rule_reference), ''),
    btrim(p_title), btrim(p_body), private.uid()
  )
  returning id into v_id;

  perform private.emit_event(
    'pa.comment.created',
    'success',
    'pa_comment',
    v_id,
    v_proj.handling_unit_id,
    coalesce(nullif(btrim(p_reason), ''), 'PA comment raised'),
    jsonb_build_object(
      'project_id', v_proj.id,
      'document_id', v_doc.id,
      'revision_id', v_rev.id,
      'comment_no', v_next_no,
      'severity', p_severity
    )
  );

  return v_id;
end;
$$;

revoke all on function api.pa_comment_create(uuid, text, text, text, text, uuid, text) from public;
grant execute on function api.pa_comment_create(uuid, text, text, text, text, uuid, text) to
  int_surveyor, int_manager, int_coordinator;

create or replace function api.pa_comment_respond(
  p_comment_id uuid,
  p_body text,
  p_proposed_revision_id uuid default null,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_comment pa.comment;
  v_proj pa.project;
  v_org_id uuid;
  v_id uuid;
begin
  if p_body is null or btrim(p_body) = '' then
    raise exception 'body_required' using errcode = '22023';
  end if;

  select * into v_comment from pa.comment where id = p_comment_id for update;
  if not found then
    raise exception 'comment_not_found' using errcode = 'P0002';
  end if;

  if v_comment.status in ('closed', 'withdrawn') then
    raise exception 'comment_closed' using errcode = '40001';
  end if;

  select * into v_proj from pa.project where id = v_comment.project_id;
  if not private.pa_can_read_project(v_proj.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if private.active_role() = 'ext_user' then
    perform private.pa_assert_project_submission_writable(v_proj.id);
    select pp.org_id into v_org_id
      from pa.project_party pp
     where pp.project_id = v_proj.id
       and pp.org_id = any (private.my_org_ids())
     limit 1;

  end if;

  if p_proposed_revision_id is not null then
    if not exists (
      select 1 from pa.document_revision r
       where r.id = p_proposed_revision_id
         and r.document_id = v_comment.document_id
    ) then
      raise exception 'revision_document_mismatch' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'PA comment responded'));

  insert into pa.comment_response (
    comment_id, responder_org_id, body, proposed_revision_id, created_by
  ) values (
    v_comment.id, v_org_id, btrim(p_body), p_proposed_revision_id, private.uid()
  )
  returning id into v_id;

  if v_comment.status = 'open' then
    update pa.comment
       set status = 'responded'
     where id = v_comment.id;
  end if;

  perform private.emit_event(
    'pa.comment.responded',
    'success',
    'pa_comment',
    v_comment.id,
    v_proj.handling_unit_id,
    coalesce(nullif(btrim(p_reason), ''), 'PA comment responded'),
    jsonb_build_object('response_id', v_id, 'project_id', v_proj.id)
  );

  return v_id;
end;
$$;

revoke all on function api.pa_comment_respond(uuid, text, uuid, text) from public;
grant execute on function api.pa_comment_respond(uuid, text, uuid, text) to
  ext_user, int_surveyor, int_coordinator, int_manager;

create or replace function api.pa_comment_close(
  p_comment_id uuid,
  p_status text,
  p_closure_note text,
  p_resolved_in_revision_id uuid default null,
  p_expected_row_version int default 1,
  p_reason text default null
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_comment pa.comment;
  v_proj pa.project;
  v_new_ver int;
begin
  if p_status not in ('closed', 'carried_to_survey', 'withdrawn') then
    raise exception 'invalid_comment_status' using errcode = '22023';
  end if;
  if p_closure_note is null or btrim(p_closure_note) = '' then
    raise exception 'closure_note_required' using errcode = '22023';
  end if;

  select * into v_comment from pa.comment where id = p_comment_id for update;
  if not found then
    raise exception 'comment_not_found' using errcode = 'P0002';
  end if;

  if v_comment.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  select * into v_proj from pa.project where id = v_comment.project_id;
  if not private.pa_can_read_project(v_proj.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  perform private.pa_assert_qualified_for_revision(private.uid(), v_comment.revision_id);

  if p_resolved_in_revision_id is not null then
    if not exists (
      select 1 from pa.document_revision r
       where r.id = p_resolved_in_revision_id
         and r.document_id = v_comment.document_id
    ) then
      raise exception 'revision_document_mismatch' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), btrim(p_closure_note)));

  update pa.comment
     set status = p_status,
         closed_by = private.uid(),
         closed_at = now(),
         closure_note = btrim(p_closure_note),
         resolved_in_revision_id = p_resolved_in_revision_id
   where id = v_comment.id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.comment.closed',
    'success',
    'pa_comment',
    v_comment.id,
    v_proj.handling_unit_id,
    coalesce(nullif(btrim(p_reason), ''), btrim(p_closure_note)),
    jsonb_build_object('status', p_status, 'project_id', v_proj.id)
  );

  return v_new_ver;
end;
$$;

revoke all on function api.pa_comment_close(uuid, text, text, uuid, int, text) from public;
grant execute on function api.pa_comment_close(uuid, text, text, uuid, int, text) to
  int_surveyor, int_manager, int_coordinator;

create or replace function api.pa_consultation_request(
  p_revision_id uuid,
  p_requesting_discipline_id uuid,
  p_target_discipline_row_code text,
  p_question text,
  p_assigned_user_id uuid default null,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rev pa.document_revision;
  v_doc pa.document;
  v_proj pa.project;
  v_id uuid;
begin
  if p_question is null or btrim(p_question) = '' then
    raise exception 'question_required' using errcode = '22023';
  end if;

  select * into v_rev from pa.document_revision where id = p_revision_id;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;
  select * into v_doc from pa.document where id = v_rev.document_id;
  select * into v_proj from pa.project where id = v_doc.project_id;

  if not private.pa_can_read_project(v_proj.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if not exists (
    select 1 from pa.project_discipline pd
     where pd.id = p_requesting_discipline_id
       and pd.project_id = v_proj.id
  ) then
    raise exception 'discipline_project_mismatch' using errcode = '22023';
  end if;

  if not exists (
    select 1 from qual.matrix_row r
     where r.section = 'plan_approval'
       and r.code = p_target_discipline_row_code
       and r.active is true
  ) then
    raise exception 'invalid_discipline_row_code' using errcode = '22023';
  end if;

  if p_assigned_user_id is not null then
    if not private.pa_user_qualified_for_project_discipline(p_assigned_user_id, v_proj.id, p_target_discipline_row_code) then
      raise exception 'assignee_not_qualified_for_discipline' using errcode = '42501';
    end if;
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'PA consultation requested'));

  insert into pa.consultation (
    project_id, document_id, revision_id, requesting_discipline_id,
    target_discipline_row_code, assigned_user_id, question
  ) values (
    v_proj.id, v_doc.id, v_rev.id, p_requesting_discipline_id,
    p_target_discipline_row_code, p_assigned_user_id, btrim(p_question)
  )
  returning id into v_id;

  perform private.emit_event(
    'pa.consultation.requested',
    'success',
    'pa_consultation',
    v_id,
    v_proj.handling_unit_id,
    coalesce(nullif(btrim(p_reason), ''), 'PA consultation requested'),
    jsonb_build_object(
      'project_id', v_proj.id,
      'target_discipline_row_code', p_target_discipline_row_code
    )
  );

  return v_id;
end;
$$;

revoke all on function api.pa_consultation_request(uuid, uuid, text, text, uuid, text) from public;
grant execute on function api.pa_consultation_request(uuid, uuid, text, text, uuid, text) to
  int_surveyor, int_coordinator, int_manager;

create or replace function api.pa_consultation_respond(
  p_consultation_id uuid,
  p_response_text text,
  p_expected_row_version int,
  p_reason text default null
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cn pa.consultation;
  v_proj pa.project;
  v_new_ver int;
begin
  if p_response_text is null or btrim(p_response_text) = '' then
    raise exception 'response_required' using errcode = '22023';
  end if;

  select * into v_cn from pa.consultation where id = p_consultation_id for update;
  if not found then
    raise exception 'consultation_not_found' using errcode = 'P0002';
  end if;
  if v_cn.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_cn.status in ('completed', 'cancelled') then
    raise exception 'consultation_closed' using errcode = '40001';
  end if;

  select * into v_proj from pa.project where id = v_cn.project_id;
  if not private.pa_can_read_project(v_proj.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if not private.pa_user_qualified_for_project_discipline(private.uid(), v_proj.id, v_cn.target_discipline_row_code) then
    raise exception 'not_qualified_for_consultation_discipline' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'PA consultation responded'));

  update pa.consultation
     set status = 'completed',
         response_text = btrim(p_response_text),
         responded_by = private.uid(),
         responded_at = now()
   where id = v_cn.id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.consultation.completed',
    'success',
    'pa_consultation',
    v_cn.id,
    v_proj.handling_unit_id,
    coalesce(nullif(btrim(p_reason), ''), 'PA consultation responded'),
    jsonb_build_object('project_id', v_proj.id)
  );

  return v_new_ver;
end;
$$;

revoke all on function api.pa_consultation_respond(uuid, text, int, text) from public;
grant execute on function api.pa_consultation_respond(uuid, text, int, text) to
  int_surveyor, int_manager;

create or replace function api.pa_consultation_cancel(
  p_consultation_id uuid,
  p_expected_row_version int,
  p_reason text
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cn pa.consultation;
  v_proj pa.project;
  v_new_ver int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_cn from pa.consultation where id = p_consultation_id for update;
  if not found then
    raise exception 'consultation_not_found' using errcode = 'P0002';
  end if;
  if v_cn.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_cn.status in ('completed', 'cancelled') then
    raise exception 'consultation_closed' using errcode = '40001';
  end if;

  select * into v_proj from pa.project where id = v_cn.project_id;
  if not private.pa_can_read_project(v_proj.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  perform private.set_change_context(btrim(p_reason));

  update pa.consultation
     set status = 'cancelled'
   where id = v_cn.id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.consultation.cancelled',
    'success',
    'pa_consultation',
    v_cn.id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('project_id', v_proj.id)
  );

  return v_new_ver;
end;
$$;

revoke all on function api.pa_consultation_cancel(uuid, int, text) from public;
grant execute on function api.pa_consultation_cancel(uuid, int, text) to
  int_surveyor, int_coordinator, int_manager;
