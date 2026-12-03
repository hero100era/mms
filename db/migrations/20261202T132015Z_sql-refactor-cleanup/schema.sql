-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

GRANT EXECUTE ON FUNCTION upload_claim_for_finalize(p_upload_id uuid) TO PUBLIC;

GRANT EXECUTE ON FUNCTION upload_get_for_finalize(p_upload_id uuid) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_claim_for_finalize(p_upload_id uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION upload_claim_for_finalize(p_upload_id uuid) FROM worker;

REVOKE EXECUTE ON FUNCTION upload_get_for_finalize(p_upload_id uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION upload_get_for_finalize(p_upload_id uuid) FROM worker;

DROP FUNCTION IF EXISTS upload_get_for_finalize(uuid);

DROP FUNCTION IF EXISTS upload_claim_for_finalize(uuid);

CREATE OR REPLACE FUNCTION survey_request_triage_transition(
    p_id uuid,
    p_to_status text,
    p_event_code text,
    p_reason text,
    p_notes text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_req survey.survey_request;
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_req from survey.survey_request where id = p_id for update;
  if not found then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;

  if v_req.status <> 'submitted' then
    raise exception 'invalid_state_transition: must be submitted' using errcode = '22023';
  end if;

  -- R6.3: Segregation of Duties (Four-Eyes Review): Creator cannot triage their own survey request
  if v_req.created_by is not null and v_req.created_by = private.uid() then
    raise exception 'creator_cannot_approve' using errcode = '42501';
  end if;

  perform private.assert_in_scope(v_req.office_unit_id);
  perform private.assert_authority('survey.request.triage');
  perform private.set_change_context(p_reason, v_req.org_id);

  update survey.survey_request
     set status = p_to_status,
         triage_notes = coalesce(p_notes, triage_notes),
         updated_by = private.uid()
   where id = p_id
     and status = 'submitted';
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    p_event_code, 'success', 'survey_request', p_id, v_req.office_unit_id, p_reason,
    jsonb_build_object('request_no', v_req.request_no, 'status', p_to_status, 'triage_notes', p_notes)
  );
end;
$$;

REVOKE EXECUTE ON FUNCTION survey_request_triage_transition(p_id uuid, p_to_status text, p_event_code text, p_reason text, p_notes text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION my_offices()
RETURNS uuid[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select coalesce(array_agg(u.id), '{}')
    from core.org_unit u
   where u.id = any (private.my_units())
     and u.unit_type = 'station'
     and u.active;
$$;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION survey_request_accept(
    p_id uuid,
    p_reason text,
    p_triage_notes text DEFAULT NULL
)
RETURNS void
LANGUAGE sql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
  select private.survey_request_triage_transition(
    p_id, 'accepted', 'survey.request.accepted', p_reason, p_triage_notes
  );
$$;

CREATE OR REPLACE FUNCTION survey_request_reject(
    p_id uuid,
    p_reason text,
    p_notes text DEFAULT NULL
)
RETURNS void
LANGUAGE sql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
  select private.survey_request_triage_transition(
    p_id, 'rejected', 'survey.request.rejected', p_reason, p_notes
  );
$$;

CREATE OR REPLACE FUNCTION survey_request_request_clarification(
    p_id uuid,
    p_reason text,
    p_notes text DEFAULT NULL
)
RETURNS void
LANGUAGE sql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
  select private.survey_request_triage_transition(
    p_id, 'clarification_requested', 'survey.request.clarification_requested', p_reason, p_notes
  );
$$;
