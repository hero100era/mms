-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

GRANT EXECUTE ON FUNCTION position_proposal_record(p_user_id uuid, p_entra_job_title text, p_entra_department text, p_entra_office text, p_payload jsonb, p_proposed_by uuid) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION position_proposal_record(p_user_id uuid, p_entra_job_title text, p_entra_department text, p_entra_office text, p_payload jsonb, p_proposed_by uuid) FROM int_hr;

REVOKE EXECUTE ON FUNCTION position_proposal_record(p_user_id uuid, p_entra_job_title text, p_entra_department text, p_entra_office text, p_payload jsonb, p_proposed_by uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION position_proposal_record(p_user_id uuid, p_entra_job_title text, p_entra_department text, p_entra_office text, p_payload jsonb, p_proposed_by uuid) FROM worker;

DROP FUNCTION IF EXISTS position_proposal_record(uuid, text, text, text, jsonb, uuid);

CREATE OR REPLACE FUNCTION position_proposal_record(
    p_user_id uuid,
    p_entra_job_title text,
    p_entra_department text,
    p_entra_office text,
    p_payload jsonb DEFAULT '{}',
    p_proposed_by uuid DEFAULT NULL,
    p_entra_manager_oid uuid DEFAULT NULL,
    p_proposal_kind text DEFAULT 'initial'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user iam.app_user;
  v_title text;
  v_unit uuid;
  v_manager_id uuid;
  v_id uuid;
  v_proposer uuid;
  v_kind text := coalesce(nullif(btrim(p_proposal_kind), ''), 'initial');
begin
  if not (private.is_worker_or_admin() or private.caller_role() = 'int_hr') then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  if v_kind not in ('initial', 'transfer_drift') then
    raise exception 'invalid_proposal_kind' using errcode = '22023';
  end if;

  select * into v_user from iam.app_user
   where id = p_user_id and kind = 'internal' and status = 'active';
  if not found then
    raise exception 'internal_user_not_found';
  end if;

  select t.code into v_title from iam.job_title t
   where t.active and lower(t.code) = lower(btrim(coalesce(p_entra_job_title, '')));
  select u.id into v_unit from core.org_unit u
   where u.active and lower(u.code) = lower(btrim(coalesce(p_entra_office, ''))) limit 1;

  if p_entra_manager_oid is not null and v_user.entra_tenant_id is not null then
    select m.id into v_manager_id
      from iam.app_user m
     where m.kind = 'internal'
       and m.status = 'active'
       and m.entra_tenant_id = v_user.entra_tenant_id
       and m.entra_object_id = p_entra_manager_oid
       and m.id <> v_user.id
     limit 1;
  end if;

  v_proposer := case
    when private.is_worker() then coalesce(p_proposed_by, nullif(private.uid(), '00000000-0000-0000-0000-000000000001'::uuid))
    else nullif(private.uid(), '00000000-0000-0000-0000-000000000001'::uuid)
  end;

  insert into iam.position_proposal (
    user_id, job_title_code, unit_id, line_manager_id,
    entra_job_title, entra_department, entra_office, entra_manager_oid,
    proposal_kind, source, source_payload, proposed_by
  )
  values (
    v_user.id, v_title, v_unit, v_manager_id,
    nullif(btrim(p_entra_job_title), ''),
    nullif(btrim(p_entra_department), ''),
    nullif(btrim(p_entra_office), ''),
    p_entra_manager_oid,
    v_kind,
    case when private.is_worker() then 'entra' else 'hr' end,
    coalesce(p_payload, '{}'::jsonb),
    v_proposer
  )
  on conflict (user_id) where status = 'pending'
  do update set job_title_code = excluded.job_title_code,
                unit_id = excluded.unit_id,
                line_manager_id = excluded.line_manager_id,
                entra_job_title = excluded.entra_job_title,
                entra_department = excluded.entra_department,
                entra_office = excluded.entra_office,
                entra_manager_oid = excluded.entra_manager_oid,
                proposal_kind = excluded.proposal_kind,
                source_payload = excluded.source_payload,
                proposed_by = coalesce(excluded.proposed_by, iam.position_proposal.proposed_by),
                proposed_at = now()
  returning id into v_id;

  perform private.emit_event(
    'iam.position.proposed', 'success', 'staff_user', v_user.id, v_unit,
    case when v_kind = 'transfer_drift' then 'position drift proposed from directory attributes' else 'position proposed from directory attributes' end,
    jsonb_build_object(
      'proposal_id', v_id,
      'proposal_kind', v_kind,
      'job_title_guess', v_title,
      'unit_guess', v_unit,
      'line_manager_guess', v_manager_id
    )
  );
  return v_id;
end;
$$;

REVOKE EXECUTE ON FUNCTION position_proposal_record(p_user_id uuid, p_entra_job_title text, p_entra_department text, p_entra_office text, p_payload jsonb, p_proposed_by uuid, p_entra_manager_oid uuid, p_proposal_kind text) FROM PUBLIC;

DROP FUNCTION IF EXISTS entra_sync_list_staff();

CREATE OR REPLACE FUNCTION entra_sync_list_staff()
RETURNS TABLE(user_id uuid, entra_tenant_id uuid, entra_object_id uuid, display_name text, email text, status text, has_position boolean, current_job_title_code text, current_unit_code text, current_line_manager_entra_oid uuid)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  return query
  select u.id,
         u.entra_tenant_id,
         u.entra_object_id,
         u.display_name,
         u.email,
         u.status,
         (sp.id is not null) as has_position,
         sp.job_title_code as current_job_title_code,
         ou.code as current_unit_code,
         lm.entra_object_id as current_line_manager_entra_oid
    from iam.app_user u
    left join lateral (
      select p.id, p.job_title_code, p.unit_id, p.line_manager_id
        from iam.staff_position p
       where p.user_id = u.id
         and not isempty(p.valid)
         and upper_inf(p.valid)
       order by lower(p.valid) desc
       limit 1
    ) sp on true
    left join core.org_unit ou on ou.id = sp.unit_id
    left join iam.app_user lm on lm.id = sp.line_manager_id
   where u.kind = 'internal'
     and u.status in ('active', 'suspended')
     and u.entra_tenant_id is not null
     and u.entra_object_id is not null
   order by u.id;
end;
$$;

GRANT EXECUTE ON FUNCTION position_proposal_record(p_user_id uuid, p_entra_job_title text, p_entra_department text, p_entra_office text, p_payload jsonb, p_proposed_by uuid, p_entra_manager_oid uuid, p_proposal_kind text) TO int_hr;

GRANT EXECUTE ON FUNCTION position_proposal_record(p_user_id uuid, p_entra_job_title text, p_entra_department text, p_entra_office text, p_payload jsonb, p_proposed_by uuid, p_entra_manager_oid uuid, p_proposal_kind text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION position_proposal_record(p_user_id uuid, p_entra_job_title text, p_entra_department text, p_entra_office text, p_payload jsonb, p_proposed_by uuid, p_entra_manager_oid uuid, p_proposal_kind text) TO worker;

-- ===== schema: iam  (pgschema 1.14.1) =====

set local search_path = iam;

ALTER TABLE position_proposal
ADD COLUMN line_manager_id uuid CONSTRAINT position_proposal_manager_fk REFERENCES app_user (id);

ALTER TABLE position_proposal ADD COLUMN entra_manager_oid uuid;

ALTER TABLE position_proposal
ADD COLUMN proposal_kind text DEFAULT 'initial' NOT NULL CONSTRAINT position_proposal_kind_ck CHECK (proposal_kind IN ('initial'::text, 'transfer_drift'::text));

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE VIEW position_proposals WITH (security_invoker=true) AS
 SELECT p.id,
    p.user_id,
    u.display_name,
    u.email,
    p.status,
    p.job_title_code,
    t.label_en AS job_title_label,
    p.unit_id,
    o.code AS unit_code,
    o.name AS unit_name,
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
    lm.display_name AS line_manager_name,
    p.entra_manager_oid,
    p.proposal_kind
   FROM iam.position_proposal p
     JOIN iam.app_user u ON u.id = p.user_id
     LEFT JOIN iam.job_title t ON t.code = p.job_title_code
     LEFT JOIN core.org_unit o ON o.id = p.unit_id
     LEFT JOIN iam.app_user lm ON lm.id = p.line_manager_id;

GRANT EXECUTE ON FUNCTION private.entra_sync_list_staff() TO int_sysadmin;
GRANT EXECUTE ON FUNCTION private.entra_sync_list_staff() TO worker;
