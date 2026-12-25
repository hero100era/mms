-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION explain_authority(
    p_action_code text,
    p_amount numeric DEFAULT NULL,
    p_unit_id uuid DEFAULT NULL,
    p_record_id uuid DEFAULT NULL
)
RETURNS TABLE(allowed boolean, reason_code text, action_code text, rule_id uuid, details jsonb)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_position record;
  v_rule record;
  v_role text := private.active_role();
  v_src text := private.audit_source();
  v_uid uuid := private.uid();
  v_proposal record;
  v_qual_user uuid;
begin
  -- 1. Break-glass prohibition check
  if v_src = 'break_glass' and exists (
    select 1 from iam.break_glass_forbidden_action bg where bg.action_code = p_action_code
  ) then
    return query select false, 'break_glass_forbidden'::text, p_action_code, null::uuid,
      jsonb_build_object('source', 'break_glass');
    return;
  end if;

  -- 2. Sysadmin cannot approve regulated business records
  if v_role = 'int_sysadmin' and p_action_code in (
    'survey.request.triage', 'survey.job.assign', 'survey.report.release',
    'survey.report.countersign', 'audit_trail.report.release', 'billing.credit_note.approve',
    'hr.position.set', 'qual.grant', 'qual.revoke', 'cert.issue', 'cert.cancel',
    'cert.revoke', 'compliance.record.hold'
  ) then
    return query select false, 'sysadmin_cannot_approve'::text, p_action_code, null::uuid,
      jsonb_build_object('role', v_role);
    return;
  end if;

  -- 3. Position check
  select * into v_position from private.my_position();
  if not found then
    return query select false, 'no_position'::text, p_action_code, null::uuid,
      jsonb_build_object('role', v_role);
    return;
  end if;

  -- 4. Scope check (if p_unit_id supplied)
  if p_unit_id is not null then
    if not (p_unit_id = any (private.my_units()) or p_unit_id = any (private.my_offices())) then
      return query select false, 'out_of_scope'::text, p_action_code, null::uuid,
        jsonb_build_object('unit_id', p_unit_id);
      return;
    end if;
  end if;

  -- 5. Segregation of duties checks (if p_record_id supplied)
  if p_record_id is not null then
    if p_action_code = 'hr.position.set' then
      if p_record_id = v_uid then
        return query select false, 'cannot_approve_own'::text, p_action_code, null::uuid,
          jsonb_build_object('user_id', p_record_id);
        return;
      end if;
      select proposed_by, user_id into v_proposal from iam.position_proposal where id = p_record_id;
      if found and (v_proposal.proposed_by = v_uid or v_proposal.user_id = v_uid) then
        return query select false, 'cannot_confirm_own_proposal'::text, p_action_code, null::uuid,
          jsonb_build_object('proposal_id', p_record_id);
        return;
      end if;
    elsif p_action_code = 'qual.grant' then
      if p_record_id = v_uid then
        return query select false, 'cannot_grant_self'::text, p_action_code, null::uuid,
          jsonb_build_object('user_id', p_record_id);
        return;
      end if;
    elsif p_action_code = 'qual.revoke' then
      if p_record_id = v_uid then
        return query select false, 'cannot_revoke_self'::text, p_action_code, null::uuid,
          jsonb_build_object('user_id', p_record_id);
        return;
      end if;
      select user_id into v_qual_user from qual.staff_qualification where id = p_record_id;
      if found and v_qual_user = v_uid then
        return query select false, 'cannot_revoke_self'::text, p_action_code, null::uuid,
          jsonb_build_object('qualification_id', p_record_id, 'user_id', v_qual_user);
        return;
      end if;
    end if;
  end if;

  -- 6. Authority rule matching
  select r.id, r.min_grade, r.max_amount, r.requires_qualification
    into v_rule
    from iam.authority_rule r
   where r.action_code = p_action_code
     and r.db_role = v_role
     and (r.job_family is null or r.job_family = v_position.job_family)
     and (r.unit_type is null or r.unit_type = v_position.unit_type)
     and v_position.grade >= r.min_grade
     and r.valid @> now()
     and (r.max_amount is null or (p_amount is not null and p_amount <= r.max_amount))
   order by r.min_grade desc, r.max_amount nulls first
   limit 1;

  if not found then
    if not exists (select 1 from iam.authority_rule ar where ar.action_code = p_action_code and ar.db_role = v_role and ar.valid @> now()) then
      return query select false, 'rule_not_found'::text, p_action_code, null::uuid,
        jsonb_build_object('action', p_action_code, 'role', v_role);
    elsif p_amount is not null and exists (
      select 1 from iam.authority_rule ar
       where ar.action_code = p_action_code and ar.db_role = v_role and ar.valid @> now()
         and (ar.job_family is null or ar.job_family = v_position.job_family)
         and (ar.unit_type is null or ar.unit_type = v_position.unit_type)
         and v_position.grade >= ar.min_grade
         and ar.max_amount is not null and p_amount > ar.max_amount
    ) then
      return query select false, 'amount_exceeded'::text, p_action_code, null::uuid,
        jsonb_build_object('amount', p_amount);
    elsif not exists (
      select 1 from iam.authority_rule ar
       where ar.action_code = p_action_code and ar.db_role = v_role and ar.valid @> now()
         and (ar.job_family is null or ar.job_family = v_position.job_family)
         and (ar.unit_type is null or ar.unit_type = v_position.unit_type)
         and v_position.grade >= ar.min_grade
    ) then
      return query select false, 'min_grade_insufficient'::text, p_action_code, null::uuid,
        jsonb_build_object('grade', v_position.grade);
    else
      return query select false, 'position_ineligible'::text, p_action_code, null::uuid,
        jsonb_build_object('job_family', v_position.job_family, 'unit_type', v_position.unit_type);
    end if;
    return;
  end if;

  -- 7. Qualification check
  if v_rule.requires_qualification then
    if not exists (
      select 1
        from qual.staff_qualification sq
        left join qual.qualification_action qa on qa.qualification_code = sq.qualification_code
       where sq.user_id = v_uid
         and sq.valid @> now()
         and sq.revoked_at is null
         and sq.status = 'active'
         and (
           sq.qualification_code = p_action_code
           or qa.action_code = p_action_code
         )
    ) then
      return query select false, 'qualification_required'::text, p_action_code, v_rule.id,
        jsonb_build_object('action', p_action_code);
      return;
    end if;
  end if;

  -- 8. Allowed
  return query select true, 'ok'::text, p_action_code, v_rule.id,
    jsonb_build_object('title', v_position.job_title_code, 'grade', v_position.grade);
end;
$$;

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
