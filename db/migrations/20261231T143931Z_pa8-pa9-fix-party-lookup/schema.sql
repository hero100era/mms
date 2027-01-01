-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION ext_can_read_ship(
    p_ship_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if exists (
    select 1
      from fleet.ship_party sp
      join party.organization o on o.id = sp.org_id
     where sp.ship_id = p_ship_id
       and sp.org_id = any (private.my_org_ids())
       and sp.valid @> now()
       and sp.party_role = any (o.portal_visible_party_roles)
  ) then
    return true;
  end if;

  -- ADR-0046 (PA-8): external orgs participating in a PA project covering this ship
  if exists (
    select 1
      from pa.project_vessel pv
      join pa.project_party pp on pp.project_id = pv.project_id
     where pv.ship_id = p_ship_id
       and pp.org_id = any (private.my_org_ids())
  ) then
    return true;
  end if;

  return false;
end;
$$;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION pa_comment_respond(
    p_comment_id uuid,
    p_body text,
    p_proposed_revision_id uuid DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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
