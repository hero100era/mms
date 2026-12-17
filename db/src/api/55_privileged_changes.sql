-- Shared four-eyes governance workflow for high-impact privileged changes (RA-01)
-- and case-by-case competence matrix bypass approvals (J-01).

create view api.privileged_changes
with (security_invoker = true)
as
select
  pc.id,
  pc.change_kind,
  pc.target_entity_type,
  pc.target_entity_id,
  pc.target_user_id,
  tu.display_name as target_user_name,
  pc.payload,
  pc.reason,
  pc.status,
  pc.proposed_by,
  pu.display_name as proposed_by_name,
  pc.proposed_at,
  pc.expires_at,
  pc.decided_by,
  du.display_name as decided_by_name,
  pc.decided_at,
  pc.decision_note,
  pc.executed_at,
  pc.execution_result,
  pc.row_version
from iam.privileged_change pc
left join iam.app_user tu on tu.id = pc.target_user_id
left join iam.app_user pu on pu.id = pc.proposed_by
left join iam.app_user du on du.id = pc.decided_by;

grant select on api.privileged_changes to
  int_manager, int_compliance, int_sysadmin, int_hr;

create function api.privileged_change_propose(
  p_change_kind text,
  p_target_entity_type text,
  p_target_entity_id uuid,
  p_target_user_id uuid,
  p_payload jsonb,
  p_reason text,
  p_expires_in_hours int default 168
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.uid();
  v_role text := private.active_role();
  v_id uuid;
  v_hours int := coalesce(p_expires_in_hours, 168);
begin
  if v_uid is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_change_kind not in ('role_grant', 'role_revoke', 'competence_bypass', 'authority_rule_change', 'break_glass_register', 'staff_matrix_override') then
    raise exception 'invalid_privileged_change_kind' using errcode = '22023';
  end if;
  if p_target_entity_type is null or btrim(p_target_entity_type) = '' then
    raise exception 'target_entity_type_required' using errcode = '22023';
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'invalid_payload' using errcode = '22023';
  end if;
  if v_hours < 1 or v_hours > 720 then
    raise exception 'invalid_expiry_window' using errcode = '22023';
  end if;
  if p_target_user_id is not null and p_target_user_id = v_uid then
    raise exception 'cannot_propose_self_privileged_change' using errcode = '42501';
  end if;

  if p_change_kind = 'competence_bypass' then
    if v_role not in ('int_coordinator', 'int_manager', 'int_compliance') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
    if p_target_entity_id is null or p_target_user_id is null then
      raise exception 'job_and_user_required' using errcode = '22023';
    end if;
    if not private.can_read_job(p_target_entity_id) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
    if coalesce(p_payload->>'assignment_role', '') not in ('lead', 'reviewer') then
      raise exception 'invalid_assignment_role' using errcode = '22023';
    end if;
  elsif p_change_kind in ('role_grant', 'role_revoke', 'break_glass_register') then
    if v_role not in ('int_sysadmin', 'int_hr', 'int_compliance') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif p_change_kind = 'authority_rule_change' then
    if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif p_change_kind = 'staff_matrix_override' then
    if v_role not in ('int_hr', 'int_training', 'int_compliance') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
    if p_target_user_id is null then
      raise exception 'target_user_required' using errcode = '22023';
    end if;
    if coalesce(p_payload->>'basis_type', '') not in ('compliance_override', 'grandfathered') then
      raise exception 'invalid_basis_type' using errcode = '22023';
    end if;
    if p_payload->'changes' is null or jsonb_typeof(p_payload->'changes') <> 'array' then
      raise exception 'changes_must_be_array' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(p_reason, null);

  insert into iam.privileged_change (
    change_kind, target_entity_type, target_entity_id, target_user_id,
    payload, reason, status, proposed_by, expires_at
  ) values (
    p_change_kind, btrim(p_target_entity_type), p_target_entity_id, p_target_user_id,
    p_payload, btrim(p_reason), 'pending', v_uid, now() + make_interval(hours => v_hours)
  ) returning id into v_id;

  perform private.emit_event(
    'iam.privileged_change.proposed', 'success', 'privileged_change', v_id,
    null, btrim(p_reason),
    jsonb_build_object(
      'change_kind', p_change_kind,
      'target_entity_type', btrim(p_target_entity_type),
      'target_entity_id', p_target_entity_id,
      'target_user_id', p_target_user_id
    )
  );

  return v_id;
end;
$$;

create function api.privileged_change_approve(
  p_change_id uuid,
  p_expected_row_version int,
  p_decision_note text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.uid();
  v_role text := private.active_role();
  v_pc iam.privileged_change;
  v_changed int;
  v_result jsonb := '{}'::jsonb;
  v_bypass_id uuid;
  v_missing text[];
  v_valid_until timestamptz;
  v_role_assignment_id uuid;
  v_scope_type text;
  v_scope_unit_id uuid;
begin
  if v_uid is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;
  if p_decision_note is null or btrim(p_decision_note) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_pc from iam.privileged_change where id = p_change_id for update;
  if not found then
    raise exception 'privileged_change_not_found' using errcode = 'P0002';
  end if;
  if v_pc.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_pc.status <> 'pending' then
    raise exception 'invalid_state_transition: privileged change is already %', v_pc.status using errcode = '22023';
  end if;
  if v_pc.expires_at <= now() then
    update iam.privileged_change
       set status = 'expired',
           updated_by = v_uid
     where id = p_change_id;
    raise exception 'privileged_change_expired' using errcode = '22023';
  end if;

  -- Strict four-eyes separation of duties
  if v_uid = v_pc.proposed_by then
    raise exception 'four_eyes_violation: proposer cannot approve own privileged change' using errcode = '42501';
  end if;
  if v_pc.target_user_id is not null and v_uid = v_pc.target_user_id then
    raise exception 'four_eyes_violation: target user cannot approve own privileged change' using errcode = '42501';
  end if;

  -- Role / authority check by change kind
  if v_pc.change_kind = 'competence_bypass' then
    if v_role not in ('int_manager', 'int_compliance') then
      raise exception 'insufficient_privilege: manager or compliance required to approve competence bypass' using errcode = '42501';
    end if;
    if not private.can_read_job(v_pc.target_entity_id) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  elsif v_pc.change_kind in ('role_grant', 'role_revoke', 'break_glass_register') then
    if v_role not in ('int_sysadmin', 'int_compliance') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif v_pc.change_kind = 'authority_rule_change' then
    if v_role not in ('int_compliance', 'int_manager') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif v_pc.change_kind = 'staff_matrix_override' then
    if v_role not in ('int_compliance', 'int_manager') then
      raise exception 'insufficient_privilege: compliance or manager required to approve matrix override' using errcode = '42501';
    end if;
  end if;

  perform private.set_change_context(btrim(p_decision_note), null);

  -- Execute governed action atomically
  if v_pc.change_kind = 'competence_bypass' then
    v_missing := coalesce(
      array(select jsonb_array_elements_text(v_pc.payload->'missing_cells')),
      private.job_missing_competence_cells(v_pc.target_entity_id, v_pc.target_user_id)
    );
    if cardinality(v_missing) = 0 then
      v_missing := private.job_missing_competence_cells(v_pc.target_entity_id, v_pc.target_user_id);
    end if;
    if cardinality(v_missing) = 0 then
      raise exception 'competence_bypass_not_needed: user already meets required competence cells' using errcode = '22023';
    end if;
    v_valid_until := coalesce(
      nullif(v_pc.payload->>'valid_until', '')::timestamptz,
      now() + interval '30 days'
    );
    if v_valid_until <= now() then
      raise exception 'invalid_valid_until' using errcode = '22023';
    end if;

    insert into survey.job_competence_bypass (
      job_id, user_id, assignment_role, missing_cells, reason,
      requested_by, approved_by, valid_until, privileged_change_id,
      created_by, updated_by
    ) values (
      v_pc.target_entity_id,
      v_pc.target_user_id,
      v_pc.payload->>'assignment_role',
      v_missing,
      v_pc.reason || ' — Approved: ' || btrim(p_decision_note),
      v_pc.proposed_by,
      v_uid,
      v_valid_until,
      v_pc.id,
      v_uid,
      v_uid
    ) returning id into v_bypass_id;

    v_result := jsonb_build_object(
      'competence_bypass_id', v_bypass_id,
      'missing_cells', to_jsonb(v_missing),
      'valid_until', v_valid_until
    );
  elsif v_pc.change_kind = 'role_grant' then
    v_scope_type := coalesce(nullif(v_pc.payload->>'scope_type', ''), 'global');
    v_scope_unit_id := nullif(v_pc.payload->>'scope_unit_id', '')::uuid;
    insert into iam.role_assignment (
      user_id, db_role, scope_type, scope_unit_id, source,
      granted_by, grant_reason
    ) values (
      v_pc.target_user_id,
      v_pc.payload->>'db_role',
      v_scope_type,
      v_scope_unit_id,
      'manual',
      v_uid,
      v_pc.reason || ' — Approved: ' || btrim(p_decision_note)
    ) returning id into v_role_assignment_id;
    v_result := jsonb_build_object('role_assignment_id', v_role_assignment_id);
  elsif v_pc.change_kind = 'role_revoke' then
    update iam.role_assignment
       set revoked_at = now(),
           revoked_by = v_uid,
           revoke_reason = v_pc.reason || ' — Approved: ' || btrim(p_decision_note)
     where id = v_pc.target_entity_id
       and revoked_at is null;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'role_assignment_not_active' using errcode = '22023';
    end if;
    v_result := jsonb_build_object('revoked_role_assignment_id', v_pc.target_entity_id);
  elsif v_pc.change_kind = 'staff_matrix_override' then
    declare
      v_item jsonb;
      v_row_code text;
      v_col_code text;
      v_level text;
      v_valid_until timestamptz;
      v_basis text := v_pc.payload->>'basis_type';
      v_evidence text := nullif(btrim(coalesce(v_pc.payload->>'evidence_note', '')), '');
      v_upd integer := 0;
      v_rev integer := 0;
    begin
      for v_item in select value from jsonb_array_elements(v_pc.payload->'changes') loop
        v_row_code := upper(btrim(coalesce(v_item->>'row_code', '')));
        v_col_code := upper(btrim(coalesce(v_item->>'col_code', '')));
        v_level := nullif(upper(btrim(coalesce(v_item->>'level', ''))), '');
        v_valid_until := case
          when nullif(btrim(coalesce(v_item->>'valid_until', '')), '') is not null
            then (v_item->>'valid_until')::timestamptz
          else null
        end;
        if v_row_code = '' or v_col_code = '' then
          raise exception 'invalid_matrix_cell' using errcode = '22023';
        end if;
        if v_level is not null and v_level not in ('T', 'Q', 'L') then
          raise exception 'invalid_matrix_level: %', v_level using errcode = '22023';
        end if;
        update qual.staff_matrix_entry e
           set status = 'revoked',
               valid = tstzrange(lower(e.valid), now(), '[)'),
               revoked_at = now(),
               revoked_by = v_uid,
               revoke_reason = v_pc.reason || ' — Approved: ' || btrim(p_decision_note)
         where e.user_id = v_pc.target_user_id
           and e.row_code = v_row_code
           and e.col_code = v_col_code
           and e.revoked_at is null
           and e.valid @> now();
        if v_level is null then
          if found then
            v_rev := v_rev + 1;
          end if;
        else
          insert into qual.staff_matrix_entry (
            user_id, row_code, col_code, level, status, valid,
            basis_type, evidence_note, granted_by, grant_reason
          ) values (
            v_pc.target_user_id, v_row_code, v_col_code, v_level, 'active',
            tstzrange(now(), v_valid_until, '[)'),
            v_basis, v_evidence,
            v_uid, v_pc.reason || ' — Approved: ' || btrim(p_decision_note)
          );
          v_upd := v_upd + 1;
        end if;
      end loop;
      v_result := jsonb_build_object(
        'basis_type', v_basis,
        'updated_count', v_upd,
        'revoked_count', v_rev,
        'approved_by', v_uid,
        'proposed_by', v_pc.proposed_by
      );
    end;
  else
    v_result := jsonb_build_object('acknowledged', true);
  end if;

  update iam.privileged_change
     set status = 'approved',
         decided_by = v_uid,
         decided_at = now(),
         decision_note = btrim(p_decision_note),
         executed_at = now(),
         execution_result = v_result,
         updated_by = v_uid
   where id = p_change_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'iam.privileged_change.approved', 'success', 'privileged_change', p_change_id,
    null, btrim(p_decision_note),
    jsonb_build_object(
      'change_kind', v_pc.change_kind,
      'proposed_by', v_pc.proposed_by,
      'decided_by', v_uid,
      'result', v_result
    )
  );

  return jsonb_build_object(
    'changeId', p_change_id,
    'status', 'approved',
    'result', v_result
  );
end;
$$;

create function api.privileged_change_reject(
  p_change_id uuid,
  p_expected_row_version int,
  p_decision_note text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.uid();
  v_pc iam.privileged_change;
  v_changed int;
begin
  if v_uid is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;
  if p_decision_note is null or btrim(p_decision_note) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_pc from iam.privileged_change where id = p_change_id for update;
  if not found then
    raise exception 'privileged_change_not_found' using errcode = 'P0002';
  end if;
  if v_pc.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_pc.status <> 'pending' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  if v_uid = v_pc.proposed_by then
    raise exception 'four_eyes_violation: proposer must cancel instead of reject' using errcode = '42501';
  end if;

  perform private.set_change_context(btrim(p_decision_note), null);

  update iam.privileged_change
     set status = 'rejected',
         decided_by = v_uid,
         decided_at = now(),
         decision_note = btrim(p_decision_note),
         updated_by = v_uid
   where id = p_change_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'iam.privileged_change.rejected', 'success', 'privileged_change', p_change_id,
    null, btrim(p_decision_note),
    jsonb_build_object('change_kind', v_pc.change_kind, 'proposed_by', v_pc.proposed_by)
  );

  return p_change_id;
end;
$$;

create function api.privileged_change_cancel(
  p_change_id uuid,
  p_expected_row_version int,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.uid();
  v_pc iam.privileged_change;
  v_changed int;
begin
  if v_uid is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_pc from iam.privileged_change where id = p_change_id for update;
  if not found then
    raise exception 'privileged_change_not_found' using errcode = 'P0002';
  end if;
  if v_pc.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_pc.status <> 'pending' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  if v_uid <> v_pc.proposed_by then
    raise exception 'only_proposer_may_cancel' using errcode = '42501';
  end if;

  perform private.set_change_context(btrim(p_reason), null);

  update iam.privileged_change
     set status = 'cancelled',
         decision_note = btrim(p_reason),
         updated_by = v_uid
   where id = p_change_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'iam.privileged_change.cancelled', 'success', 'privileged_change', p_change_id,
    null, btrim(p_reason),
    jsonb_build_object('change_kind', v_pc.change_kind)
  );

  return p_change_id;
end;
$$;

revoke all on function api.privileged_change_propose(text, text, uuid, uuid, jsonb, text, int) from public;
grant execute on function api.privileged_change_propose(text, text, uuid, uuid, jsonb, text, int) to
  int_coordinator, int_manager, int_compliance, int_hr, int_sysadmin;

revoke all on function api.privileged_change_approve(uuid, int, text) from public;
grant execute on function api.privileged_change_approve(uuid, int, text) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.privileged_change_reject(uuid, int, text) from public;
grant execute on function api.privileged_change_reject(uuid, int, text) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.privileged_change_cancel(uuid, int, text) from public;
grant execute on function api.privileged_change_cancel(uuid, int, text) to
  int_coordinator, int_manager, int_compliance, int_hr, int_sysadmin;
