-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

GRANT EXECUTE ON FUNCTION release_quarantine_scan_claim(p_version_id uuid, p_reason text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_authority(p_action_code text, p_amount numeric) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION assert_authority(p_action_code text, p_amount numeric) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION assert_authority(p_action_code text, p_amount numeric) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION assert_authority(p_action_code text, p_amount numeric) FROM int_finance;

REVOKE EXECUTE ON FUNCTION assert_authority(p_action_code text, p_amount numeric) FROM int_hr;

REVOKE EXECUTE ON FUNCTION assert_authority(p_action_code text, p_amount numeric) FROM int_manager;

REVOKE EXECUTE ON FUNCTION assert_authority(p_action_code text, p_amount numeric) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION assert_authority(p_action_code text, p_amount numeric) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION assert_authority(p_action_code text, p_amount numeric) FROM int_viewer;

REVOKE EXECUTE ON FUNCTION assert_in_scope(p_unit_id uuid) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION assert_in_scope(p_unit_id uuid) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION assert_in_scope(p_unit_id uuid) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION assert_in_scope(p_unit_id uuid) FROM int_finance;

REVOKE EXECUTE ON FUNCTION assert_in_scope(p_unit_id uuid) FROM int_hr;

REVOKE EXECUTE ON FUNCTION assert_in_scope(p_unit_id uuid) FROM int_manager;

REVOKE EXECUTE ON FUNCTION assert_in_scope(p_unit_id uuid) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION assert_in_scope(p_unit_id uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION assert_in_scope(p_unit_id uuid) FROM int_viewer;

REVOKE EXECUTE ON FUNCTION release_quarantine_scan_claim(p_version_id uuid, p_reason text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION release_quarantine_scan_claim(p_version_id uuid, p_reason text) FROM worker;

REVOKE EXECUTE ON FUNCTION set_change_context(p_reason text, p_on_behalf_of uuid) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION set_change_context(p_reason text, p_on_behalf_of uuid) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION set_change_context(p_reason text, p_on_behalf_of uuid) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION set_change_context(p_reason text, p_on_behalf_of uuid) FROM int_finance;

REVOKE EXECUTE ON FUNCTION set_change_context(p_reason text, p_on_behalf_of uuid) FROM int_hr;

REVOKE EXECUTE ON FUNCTION set_change_context(p_reason text, p_on_behalf_of uuid) FROM int_manager;

REVOKE EXECUTE ON FUNCTION set_change_context(p_reason text, p_on_behalf_of uuid) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION set_change_context(p_reason text, p_on_behalf_of uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION set_change_context(p_reason text, p_on_behalf_of uuid) FROM int_viewer;

DROP FUNCTION IF EXISTS release_quarantine_scan_claim(uuid, text);

CREATE OR REPLACE FUNCTION forwarder_watermark_monotonic()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if (new.last_change_log_tx_id, new.last_change_log_id) < (old.last_change_log_tx_id, old.last_change_log_id)
     or (new.last_event_tx_id, new.last_event_id) < (old.last_event_tx_id, old.last_event_id)
     or (old.last_tx_id is not null and (new.last_tx_id is null or new.last_tx_id < old.last_tx_id))
     or new.forwarded_batch_count < old.forwarded_batch_count
     or new.forwarded_record_count < old.forwarded_record_count then
    raise exception 'forwarder_watermark_cannot_regress' using errcode = '22023';
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION release_quarantine_scan_claim(
    p_version_id uuid,
    p_reason text,
    p_expected_attempts integer
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  if p_expected_attempts is null then
    raise exception 'expected_attempts_required' using errcode = '22023';
  end if;

  update core.document_version
     set scan_status = case when scan_attempts >= 5 then 'error' else 'pending' end,
         scan_lease_expires_at = null
   where id = p_version_id
     and scan_status = 'scanning'
     and scan_attempts = p_expected_attempts;

  if found and p_reason is not null and btrim(p_reason) <> '' then
    perform private.emit_event(
      'core.document.scan_claim_released', 'failure', 'document_version', p_version_id, null, null,
      jsonb_build_object('reason', p_reason, 'scan_attempts', p_expected_attempts)
    );
  end if;
end;
$$;

REVOKE EXECUTE ON FUNCTION forwarder_watermark_monotonic() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION release_quarantine_scan_claim(p_version_id uuid, p_reason text, p_expected_attempts integer) FROM PUBLIC;

CREATE OR REPLACE FUNCTION assert_not_break_glass(
    p_action_code text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if (private.audit_source() = 'break_glass'
      or exists (select 1 from iam.break_glass_account b where b.user_id = private.uid()))
     and exists (
       select 1 from iam.break_glass_forbidden_action f
        where f.action_code = p_action_code
     ) then
    perform private.emit_event(
      'authz.denied.break_glass_forbidden', 'denied', 'authority_rule', null, null, null,
      jsonb_build_object('action', p_action_code, 'role', private.active_role()));
    raise exception 'break_glass_forbidden_operation' using errcode = '42501';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION assert_sysadmin()
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if private.caller_role() <> 'int_sysadmin' then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  perform set_config('mms.authority_title', 'System Administrator', true);
  perform set_config('mms.authority_unit_id', coalesce((select id::text from core.org_unit where unit_type = 'head_office' limit 1), ''), true);
end;
$$;

CREATE OR REPLACE FUNCTION audit_capture()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  c     jsonb := private.claims();
  h     jsonb := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  raw_o jsonb := case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end;
  raw_n jsonb := case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end;
  v_raw_key text := coalesce(raw_n ->> 'id', raw_o ->> 'id', raw_n ->> 'code', raw_o ->> 'code', raw_n ->> 'user_id', raw_o ->> 'user_id');
  v_row_id  uuid := case
    when v_raw_key ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    then v_raw_key::uuid
    else null
  end;
  cols  text[];
begin
  if tg_op = 'UPDATE' then
    select array_agg(k.key order by k.key) into cols
      from jsonb_object_keys(raw_n) as k(key)
     where raw_n -> k.key is distinct from raw_o -> k.key
       and k.key not in ('updated_at', 'row_version');
    if cols is null then
      return null;
    end if;
  end if;

  insert into audit_trail.change_log (
    schema_name, table_name, op, row_id, row_key, old_row, new_row, changed_cols,
    actor_id, actor_label, db_role, session_id, auth_method, on_behalf_of, initiated_by,
    request_id, trace_id, source, client_ip, reason
  ) values (
    tg_table_schema, tg_table_name, left(tg_op, 1),
    v_row_id,
    v_raw_key,
    private.audit_redact(tg_table_schema, tg_table_name, raw_o),
    private.audit_redact(tg_table_schema, tg_table_name, raw_n),
    cols,
    nullif(c ->> 'sub', '')::uuid,
    c ->> 'name',
    coalesce(nullif(c ->> 'role', ''), private.caller_role()),
    nullif(c ->> 'sid', '')::uuid,
    c -> 'amr' ->> 0,
    nullif(current_setting('mms.on_behalf_of', true), '')::uuid,
    nullif(current_setting('mms.initiated_by', true), '')::uuid,
    h ->> 'x-request-id',
    split_part(h ->> 'traceparent', '-', 2),
    private.audit_source(),
    nullif(h ->> 'x-client-ip', '')::inet,
    nullif(current_setting('mms.reason', true), '')
  );
  return null;
end;
$$;

CREATE OR REPLACE FUNCTION audit_source()
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  -- H-10 / C3: `src` names who acted. Any user registered in iam.break_glass_account
  -- is always attributed as `break_glass` (fail-closed regardless of JWT claims).
  -- Otherwise a break-glass claim only counts while its own window is open, so a
  -- captured token degrades to its unprivileged default (`web`, or `dba` for a
  -- request that carries no claims at all).
  select case
    when exists (
      select 1 from iam.break_glass_account b
       where b.user_id = private.uid()
    ) then 'break_glass'
    when private.claims() ->> 'src' = 'break_glass' then
      case
        when (private.claims() ->> 'bg') ~ '^[0-9]+$'
         and (private.claims() ->> 'bg')::bigint > extract(epoch from now())::bigint
        then 'break_glass'
        else 'web'
      end
    else coalesce(
      nullif(private.claims() ->> 'src', ''),
      case when private.claims() = '{}'::jsonb then 'dba' else 'web' end
    )
  end;
$$;

DROP FUNCTION IF EXISTS claim_quarantine_scan(uuid);

CREATE OR REPLACE FUNCTION claim_quarantine_scan(
    p_version_id uuid
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_attempts integer;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  -- A claim whose lease expired with the attempt budget spent is parked in
  -- 'error' for attention instead of being retried forever by the scheduler.
  update core.document_version
     set scan_status = 'error',
         scan_lease_expires_at = null
   where id = p_version_id
     and scan_status = 'scanning'
     and scan_lease_expires_at < clock_timestamp()
     and scan_attempts >= 5;

  update core.document_version v
     set scan_status = 'scanning',
         scan_lease_expires_at = clock_timestamp() + private.scan_claim_lease(),
         scan_attempts = scan_attempts + 1
   where v.id = p_version_id
     and v.storage_path like 'quarantine/%'
     and (
       (v.scan_status = 'pending')
       or (v.scan_status = 'scanning' and v.scan_lease_expires_at < clock_timestamp() and v.scan_attempts < 5)
       or (v.scan_status = 'error' and v.scan_attempts < 5)
     )
   returning v.scan_attempts into v_attempts;

  return v_attempts;
end;
$$;

CREATE OR REPLACE FUNCTION document_version_record_scan(
    p_version_id uuid,
    p_status text,
    p_scanner_engine text,
    p_threat_name text DEFAULT NULL,
    p_promoted_path text DEFAULT NULL,
    p_detail jsonb DEFAULT '{}',
    p_expected_attempts integer DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_version core.document_version;
  v_doc core.document;
  v_req survey.survey_request;
  v_unit_id uuid;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  if p_status not in ('clean', 'infected', 'error') then
    raise exception 'invalid_scan_status: %', p_status using errcode = '22023';
  end if;

  if p_status in ('clean', 'infected') and not private.is_approved_scanner(p_scanner_engine) then
    raise exception 'unapproved_scanner_engine' using errcode = '42501';
  end if;

  select * into v_version from core.document_version where id = p_version_id for update;
  if not found then
    raise exception 'version_not_found' using errcode = 'P0002';
  end if;

  -- One verdict per version. Two concurrent scan requests (a double click, two
  -- workers) both reach this point; the second one blocks on the row lock above
  -- and then sees the verdict the first one committed. Recording it again would
  -- duplicate the audit row and could move a clean version back to error or
  -- overwrite its promoted path.
  if v_version.scan_status = p_status then
    return;
  end if;
  if v_version.scan_status = 'clean' then
    raise exception 'scan_already_recorded' using errcode = '22023';
  end if;
  -- Lease check: a late verdict from a worker whose claim expired (crash,
  -- network stall, then a retry by another worker) must not overwrite the
  -- state the current claimant is working from. The fencing token
  -- (p_expected_attempts) catches the case where another worker already
  -- reclaimed the row and extended the lease deadline.
  if private.is_worker() and v_version.scan_status <> 'scanning' then
    raise exception 'scan_claim_required' using errcode = '22023';
  end if;
  if p_expected_attempts is not null and v_version.scan_attempts <> p_expected_attempts then
    raise exception 'scan_claim_expired' using errcode = '22023';
  end if;
  if v_version.scan_status = 'scanning' and v_version.scan_lease_expires_at < clock_timestamp() then
    raise exception 'scan_claim_expired' using errcode = '22023';
  end if;

  select * into v_doc from core.document where id = v_version.document_id;
  if v_doc.entity_type = 'survey_request' then
    select * into v_req from survey.survey_request where id = v_doc.entity_id;
    v_unit_id := v_req.office_unit_id;
  end if;

  if p_status = 'clean' then
    if v_version.scan_status = 'infected' then
      raise exception 'cannot_mark_infected_document_as_clean' using errcode = '42501';
    end if;

    update core.document_version
       set scan_status = 'clean',
           scan_lease_expires_at = null,
           scanned_at = clock_timestamp(),
           threat_name = null,
           scanner_engine = p_scanner_engine,
           storage_path = coalesce(p_promoted_path, storage_path)
     where id = p_version_id;

    perform private.emit_event(
      'core.document.scan_passed', 'success', 'document_version', p_version_id, v_unit_id, null,
      jsonb_build_object(
        'scanner_engine', p_scanner_engine,
        'sha256', encode(v_version.sha256, 'hex'),
        'byte_size', v_version.byte_size,
        'promoted_path', p_promoted_path
      )
    );
  elsif p_status = 'infected' then
    update core.document_version
       set scan_status = 'infected',
           scan_lease_expires_at = null,
           scanned_at = clock_timestamp(),
           threat_name = p_threat_name,
           scanner_engine = p_scanner_engine
     where id = p_version_id;

    perform private.emit_event(
      'core.document.malware_detected', 'failure', 'document_version', p_version_id, v_unit_id, null,
      jsonb_build_object(
        'scanner_engine', p_scanner_engine,
        'threat_name', p_threat_name,
        'sha256', encode(v_version.sha256, 'hex'),
        'byte_size', v_version.byte_size,
        'quarantine_path', v_version.storage_path
      )
    );
  else
    -- Transient scan error must not overwrite an already definitive clean or infected verdict!
    if v_version.scan_status in ('clean', 'infected') then
      return;
    end if;

    update core.document_version
       set scan_status = 'error',
           scan_lease_expires_at = null,
           scanned_at = clock_timestamp(),
           scanner_engine = p_scanner_engine
     where id = p_version_id;
  end if;

  insert into audit_trail.malware_scan_run (
    version_id, document_id, file_name, sha256, byte_size,
    scanner_engine, status, threat_name, quarantine_path, promoted_path,
    scanned_by, detail
  ) values (
    p_version_id, v_version.document_id, v_version.file_name, v_version.sha256, v_version.byte_size,
    p_scanner_engine, p_status, p_threat_name, v_version.storage_path, p_promoted_path,
    private.caller_role(),
    p_detail
  );
end;
$$;

CREATE OR REPLACE FUNCTION emit_event(
    p_event_type text,
    p_outcome text,
    p_subject_type text,
    p_subject_id uuid,
    p_scope_unit_id uuid,
    p_reason text,
    p_detail jsonb DEFAULT '{}'
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  c jsonb := private.claims();
  h jsonb := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  v_reason_required boolean;
  v_reason text := coalesce(p_reason, nullif(current_setting('mms.reason', true), ''));
  v_on_behalf_of uuid := nullif(current_setting('mms.on_behalf_of', true), '')::uuid;
  v_authority_rule_id uuid := coalesce((p_detail ->> 'authority_rule_id')::uuid, nullif(current_setting('mms.authority_rule_id', true), '')::uuid);
  v_actor_title text := coalesce(nullif(current_setting('mms.authority_title', true), ''), c ->> 'title');
  v_actor_grade int := coalesce(nullif(current_setting('mms.authority_grade', true), '')::int, nullif(c ->> 'grade', '')::int);
  v_actor_unit_id uuid := coalesce(nullif(current_setting('mms.authority_unit_id', true), '')::uuid, nullif(c ->> 'org_unit_id', '')::uuid);
  v_pos record;
begin
  select reason_required into v_reason_required
    from audit_trail.event_type
   where code = p_event_type;
  if not found then
    raise exception 'invalid_event_type: %', p_event_type using errcode = '22023';
  end if;

  if v_reason_required and (v_reason is null or btrim(v_reason) = '') then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if v_on_behalf_of is not null and not exists (
    select 1 from party.organization where id = v_on_behalf_of
  ) then
    raise exception 'invalid_on_behalf_of' using errcode = '22023';
  end if;

  if v_actor_title is null or v_actor_grade is null or v_actor_unit_id is null then
    select p.job_title_code, t.grade, p.unit_id
      into v_pos
      from iam.staff_position p
      join iam.job_title t on t.code = p.job_title_code
     where p.user_id = nullif(c ->> 'sub', '')::uuid
       and p.valid @> now()
     limit 1;
    if found then
      v_actor_title := coalesce(v_actor_title, v_pos.job_title_code);
      v_actor_grade := coalesce(v_actor_grade, v_pos.grade);
      v_actor_unit_id := coalesce(v_actor_unit_id, v_pos.unit_id);
    end if;
  end if;

  if private.caller_role() = 'int_sysadmin' then
    v_actor_title := coalesce(v_actor_title, 'System Administrator');
    if v_actor_unit_id is null then
      select id into v_actor_unit_id from core.org_unit where unit_type = 'head_office' limit 1;
    end if;
  end if;

  insert into audit_trail.event (
    event_type, outcome, actor_id, session_id, db_role, auth_method,
    on_behalf_of, initiated_by, actor_title, actor_grade, actor_unit_id,
    authority_rule_id, subject_type, subject_id, scope_unit_id,
    request_id, trace_id, source, client_ip, user_agent, reason, detail
  ) values (
    p_event_type,
    p_outcome,
    nullif(c ->> 'sub', '')::uuid,
    nullif(c ->> 'sid', '')::uuid,
    coalesce(nullif(c ->> 'role', ''), private.caller_role()),
    c -> 'amr' ->> 0,
    v_on_behalf_of,
    nullif(current_setting('mms.initiated_by', true), '')::uuid,
    v_actor_title,
    v_actor_grade,
    v_actor_unit_id,
    v_authority_rule_id,
    p_subject_type,
    p_subject_id,
    p_scope_unit_id,
    h ->> 'x-request-id',
    split_part(h ->> 'traceparent', '-', 2),
    private.audit_source(),
    nullif(h ->> 'x-client-ip', '')::inet,
    nullif(h ->> 'user-agent', ''),
    v_reason,
    p_detail
  );

  perform set_config('mms.authority_rule_id', '', true);
  perform set_config('mms.authority_title', '', true);
  perform set_config('mms.authority_grade', '', true);
  perform set_config('mms.authority_unit_id', '', true);
  perform set_config('mms.reason', '', true);
  perform set_config('mms.on_behalf_of', '', true);
end;
$$;

CREATE OR REPLACE FUNCTION entra_sync_list_staff()
RETURNS TABLE(user_id uuid, entra_tenant_id uuid, entra_object_id uuid, display_name text, email text, status text, has_position boolean)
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
  select u.id, u.entra_tenant_id, u.entra_object_id, u.display_name, u.email, u.status,
         exists (
           select 1 from iam.staff_position sp
            where sp.user_id = u.id
              and not isempty(sp.valid)
              and upper_inf(sp.valid)
         ) as has_position
    from iam.app_user u
   where u.kind = 'internal'
     and u.status in ('active', 'suspended')
     and u.entra_tenant_id is not null
     and u.entra_object_id is not null
   order by u.id;
end;
$$;

CREATE OR REPLACE FUNCTION is_sysadmin()
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  select private.caller_role() = 'int_sysadmin';
$$;

CREATE OR REPLACE FUNCTION is_worker_or_admin()
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if private.is_worker() then
    return true;
  end if;
  return private.caller_role() = 'int_sysadmin';
end;
$$;

CREATE OR REPLACE FUNCTION job_claim(
    p_limit integer DEFAULT 10,
    p_lease_seconds integer DEFAULT 60,
    p_worker_id text DEFAULT NULL
)
RETURNS TABLE(id uuid, kind text, payload jsonb, attempts integer, max_attempts integer, lease_expires_at timestamptz, leased_by text, enqueued_by uuid)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_worker_id uuid;
  v_worker_name text;
  v_worker_tag text;
  v_lease interval := (greatest(coalesce(p_lease_seconds, 60), 1) || ' seconds')::interval;
begin
  if not private.is_worker() then
    raise exception 'worker_role_required' using errcode = '42501';
  end if;

  select u.id, u.display_name into v_worker_id, v_worker_name
    from iam.app_user u
   where u.kind = 'service' and u.service_name = 'worker' and u.status = 'active';

  if v_worker_id is null then
    insert into iam.app_user (id, kind, display_name, service_name, status)
    values ('00000000-0000-0000-0000-000000000001', 'service', 'Outbox Worker', 'worker', 'active')
    on conflict (service_name) do update set status = 'active'
    returning iam.app_user.id, iam.app_user.display_name into v_worker_id, v_worker_name;
  end if;

  v_worker_tag := coalesce(nullif(btrim(p_worker_id), ''), v_worker_id::text);

  perform set_config('request.jwt.claims',
    jsonb_build_object(
      'sub', v_worker_id::text,
      'name', coalesce(v_worker_name, 'worker'),
      'role', 'worker',
      'src', 'job'
    )::text, true);
  perform set_config('mms.initiated_by', '', true);

  -- Sweep expired processing jobs whose attempt budget is exhausted into dead_letter
  update core.outbox o
     set status = 'dead_letter',
         lease_expires_at = null,
         leased_by = null,
         last_error_class = coalesce(o.last_error_class, 'max_attempts_exceeded'),
         payload = o.payload - 'token'
   where o.status = 'processing'
     and o.lease_expires_at is not null
     and o.lease_expires_at < now()
     and o.attempts >= o.max_attempts;

  return query
  with candidate as (
    select o.id
      from core.outbox o
     where ((o.status = 'pending' and o.next_at <= now())
            or (o.status = 'processing' and o.lease_expires_at is not null and o.lease_expires_at < now() and o.attempts < o.max_attempts))
     order by o.next_at, o.created_at
     limit least(greatest(coalesce(p_limit, 10), 1), 100)
       for update skip locked
  ),
  claimed as (
    update core.outbox o
       set status = 'processing',
           attempts = o.attempts + 1,
           lease_expires_at = now() + v_lease,
           leased_by = v_worker_tag
      from candidate c
     where o.id = c.id
     returning o.id, o.kind, o.payload, o.attempts, o.max_attempts,
               o.lease_expires_at, o.leased_by, o.enqueued_by
  )
  select * from claimed;
end;
$$;

CREATE OR REPLACE FUNCTION job_complete(
    p_job_id uuid,
    p_status text DEFAULT 'done',
    p_error text DEFAULT NULL,
    p_error_class text DEFAULT NULL,
    p_retry_delay_seconds integer DEFAULT NULL,
    p_worker_id text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job core.outbox;
  v_worker_id uuid;
  v_worker_name text;
  v_retry_delay int;
begin
  if not private.is_worker() then
    raise exception 'worker_role_required' using errcode = '42501';
  end if;

  if p_status not in ('done', 'failed', 'dead_letter', 'retry') then
    raise exception 'invalid_job_status' using errcode = '22023';
  end if;

  if p_worker_id is null or btrim(p_worker_id) = '' then
    raise exception 'worker_id_required' using errcode = '22023';
  end if;

  select * into v_job
    from core.outbox
   where id = p_job_id
     and status = 'processing'
     and leased_by = p_worker_id
     and lease_expires_at >= now()
     for update;

  if not found then
    raise exception 'job_not_processing';
  end if;

  select id, display_name into v_worker_id, v_worker_name
    from iam.app_user
   where kind = 'service' and service_name = 'worker' and status = 'active';

  if v_worker_id is not null then
    perform set_config('request.jwt.claims',
      jsonb_build_object(
        'sub', v_worker_id::text,
        'name', coalesce(v_worker_name, 'worker'),
        'role', 'worker',
        'src', 'job'
      )::text, true);
  end if;

  if v_job.enqueued_by is not null then
    perform set_config('mms.initiated_by', v_job.enqueued_by::text, true);
  end if;

  if p_status = 'done' then
    update core.outbox
       set status = 'done',
           lease_expires_at = null,
           leased_by = null,
           payload = payload - 'token'
     where id = p_job_id;
  elsif p_status = 'dead_letter' then
    update core.outbox
       set status = 'dead_letter',
           lease_expires_at = null,
           leased_by = null,
           last_error_class = coalesce(p_error_class, 'terminal'),
           payload = (case
             when p_error is not null then jsonb_set(payload, '{error}', to_jsonb(p_error))
             else payload
           end) - 'token'
     where id = p_job_id;
  elsif p_status = 'retry' then
    if v_job.attempts >= v_job.max_attempts or coalesce(p_error_class, '') = 'fatal' then
      update core.outbox
         set status = 'dead_letter',
             lease_expires_at = null,
             leased_by = null,
             last_error_class = coalesce(p_error_class, 'max_attempts_exceeded'),
             payload = (case
               when p_error is not null then jsonb_set(payload, '{error}', to_jsonb(p_error))
               else payload
             end) - 'token'
       where id = p_job_id;
    else
      v_retry_delay := coalesce(p_retry_delay_seconds, least(300, (5 * power(2, least(greatest(v_job.attempts - 1, 0), 10)))::int));
      update core.outbox
         set status = 'pending',
             next_at = now() + (v_retry_delay || ' seconds')::interval,
             lease_expires_at = null,
             leased_by = null,
             last_error_class = coalesce(p_error_class, 'transient'),
             payload = case
               when p_error is not null then jsonb_set(payload, '{error}', to_jsonb(p_error))
               else payload
             end
       where id = p_job_id;
    end if;
  elsif p_status = 'failed' then
    update core.outbox
       set status = 'failed',
           lease_expires_at = null,
           leased_by = null,
           last_error_class = coalesce(p_error_class, 'unhandled'),
           payload = (case
             when p_error is not null then jsonb_set(payload, '{error}', to_jsonb(p_error))
             else payload
           end) - 'token'
     where id = p_job_id;
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION job_heartbeat(
    p_job_id uuid,
    p_extend_seconds integer DEFAULT 60,
    p_worker_id text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker() then
    raise exception 'worker_role_required' using errcode = '42501';
  end if;

  if p_worker_id is null or btrim(p_worker_id) = '' then
    raise exception 'worker_id_required' using errcode = '22023';
  end if;

  update core.outbox
     set lease_expires_at = now() + (greatest(coalesce(p_extend_seconds, 60), 1) || ' seconds')::interval
   where id = p_job_id
     and status = 'processing'
     and leased_by = p_worker_id
     and lease_expires_at >= now();

  if not found then
    raise exception 'job_not_processing';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION job_poll(
    p_limit integer DEFAULT 10
)
RETURNS TABLE(id uuid, kind text, payload jsonb, attempts integer, enqueued_by uuid)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker() then
    raise exception 'worker_role_required' using errcode = '42501';
  end if;

  -- A job that another instance has already claimed (`processing`) or finished
  -- (`done`) must never be handed out twice: `job_begin` has already bumped
  -- `attempts` and set the worker context, so re-processing would re-send the
  -- invite mail and double the audit attribution. Only terminal states are
  -- retried, and `failed` is terminal here (a human re-queues it).
  --
  -- R7.2: durable outbox leasing with `FOR UPDATE SKIP LOCKED`.
  -- Reclaims orphaned jobs whose lease has expired.
  return query
  select o.id, o.kind, o.payload, o.attempts, o.enqueued_by
    from core.outbox o
   where ((o.status = 'pending' and o.next_at <= now())
          or (o.status = 'processing' and o.lease_expires_at is not null and o.lease_expires_at < now()))
     and o.attempts < o.max_attempts
   order by o.next_at, o.created_at
   limit coalesce(p_limit, 10)
     for update skip locked;
end;
$$;

CREATE OR REPLACE FUNCTION position_proposal_record(
    p_user_id uuid,
    p_entra_job_title text,
    p_entra_department text,
    p_entra_office text,
    p_payload jsonb DEFAULT '{}',
    p_proposed_by uuid DEFAULT NULL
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
  v_id uuid;
  v_proposer uuid;
begin
  if not (private.is_worker_or_admin() or private.caller_role() = 'int_hr') then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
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

  v_proposer := case
    when private.is_worker() then coalesce(p_proposed_by, nullif(private.uid(), '00000000-0000-0000-0000-000000000001'::uuid))
    else nullif(private.uid(), '00000000-0000-0000-0000-000000000001'::uuid)
  end;

  insert into iam.position_proposal (
    user_id, job_title_code, unit_id, entra_job_title, entra_department, entra_office,
    source, source_payload, proposed_by
  )
  values (
    v_user.id, v_title, v_unit,
    nullif(btrim(p_entra_job_title), ''),
    nullif(btrim(p_entra_department), ''),
    nullif(btrim(p_entra_office), ''),
    case when private.is_worker() then 'entra' else 'hr' end,
    coalesce(p_payload, '{}'::jsonb),
    v_proposer
  )
  on conflict (user_id) where status = 'pending'
  do update set job_title_code = excluded.job_title_code,
                unit_id = excluded.unit_id,
                entra_job_title = excluded.entra_job_title,
                entra_department = excluded.entra_department,
                entra_office = excluded.entra_office,
                source_payload = excluded.source_payload,
                proposed_by = coalesce(excluded.proposed_by, iam.position_proposal.proposed_by),
                proposed_at = now()
  returning id into v_id;

  perform private.emit_event(
    'iam.position.proposed', 'success', 'staff_user', v_user.id, v_unit,
    'position proposed from directory attributes',
    jsonb_build_object('proposal_id', v_id, 'job_title_guess', v_title, 'unit_guess', v_unit)
  );
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION pre_request()
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  c jsonb := private.claims();
  r text := c ->> 'role';
  k text;
  v_bg_raw text := nullif(c ->> 'bg', '');
  v_sub_raw text := c ->> 'sub';
  v_sid_raw text := c ->> 'sid';
  v_bg bigint;
  v_sub uuid;
  v_sid uuid;
begin
  select kind into k from iam.db_role where role_name = r;
  if k is null then
    raise exception using errcode = 'PT403', message = 'role_not_allowed';
  end if;
  if private.caller_role() not in ('mms_owner', 'migrator', 'postgres')
     and private.caller_role() <> r then
    raise exception using errcode = 'PT403', message = 'role_not_allowed';
  end if;
  if k = 'anon' then
    if c ? 'sub' then
      raise exception using errcode = 'PT401', message = 'anon_with_subject';
    end if;
    return;
  end if;
  -- Only the capability roles the plan exposes through PostgREST may pass this
  -- gate. The owner, migrator, sealer, worker and other login roles can hold a
  -- valid session too, but they must never reach the PostgREST execution path.
  if k not in ('internal', 'external') then
    raise exception using errcode = 'PT403', message = 'role_not_allowed';
  end if;
  if v_sub_raw is null or v_sub_raw !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     or v_sid_raw is null or v_sid_raw !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception using errcode = 'PT401', message = 'session_invalid';
  end if;
  v_sub := v_sub_raw::uuid;
  v_sid := v_sid_raw::uuid;
  if v_bg_raw is not null then
    if v_bg_raw !~ '^[0-9]+$' then
      raise exception using errcode = 'PT401', message = 'break_glass_expired';
    end if;
    v_bg := v_bg_raw::bigint;
  end if;
  -- H-10 / R8.5: Synchronous denial. A break-glass session must satisfy at request time:
  -- session active AND break-glass activation active AND current timestamp < activation expiry.
  -- Even if physical session revocation has not yet run asynchronously, this gate immediately
  -- denies the request the exact moment the activation window closes.
  if v_bg is not null and v_bg <= extract(epoch from now())::bigint then
    raise exception using errcode = 'PT401', message = 'break_glass_expired';
  end if;
  if (coalesce(c ->> 'src', '') = 'break_glass'
      or exists (select 1 from iam.break_glass_account b where b.user_id = v_sub))
     and v_bg is null then
    raise exception using errcode = 'PT401', message = 'break_glass_expired';
  end if;
  if exists (
    select 1 from iam.break_glass_account b
     where b.user_id = v_sub
       and (
         not b.enabled
         or b.valid_until is null
         or now() >= b.valid_until
       )
  ) then
    raise exception using errcode = 'PT401', message = 'break_glass_expired';
  end if;
  if not exists (
    select 1
      from iam.session s
      join iam.app_user u on u.id = s.user_id
     where s.id = v_sid
       and s.user_id = v_sub
       and s.active_role = r
       and s.revoked_at is null
       and now() < s.idle_expires_at
       and now() < s.expires_at
       and u.status = 'active'
       and ((k = 'external' and u.kind = 'external')
         or (k = 'internal' and u.kind = 'internal' and exists (
               select 1 from iam.role_assignment a
                where a.user_id = u.id
                  and a.db_role = r
                  and a.revoked_at is null
                  and a.valid @> now())))
  ) then
    raise exception using errcode = 'PT401', message = 'session_invalid';
  end if;
  if exists (
    select 1 from iam.break_glass_account b
     where b.user_id = v_sub
       and coalesce(c ->> 'src', '') <> 'break_glass'
  ) then
    raise exception using errcode = 'PT401', message = 'break_glass_expired';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION purge_sealed_audit_records(
    p_retention_class text,
    p_older_than timestamptz,
    p_max_rows integer DEFAULT 1000,
    p_reason text DEFAULT 'Lifecycle retention purge of sealed audit records'
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_max_sealed_xid xid8;
  v_purged_change_logs int := 0;
  v_purged_events int := 0;
  v_active_years int;
  v_disposition text;
  v_max_rows int := least(greatest(coalesce(p_max_rows, 1000), 1), 10000);
  v_purge_run_id bigint;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Lifecycle retention purge of sealed audit records');
begin
  if private.caller_role() not in ('audit_sealer', 'worker', 'int_sysadmin', 'mms_owner', 'migrator', 'postgres') then
    raise exception 'retention_purge_role_required' using errcode = '42501';
  end if;
  select active_db_retention_years, disposition_policy
    into v_active_years, v_disposition
    from audit_trail.retention_class
   where class_code = p_retention_class;
  if not found then
    raise exception 'invalid_retention_class: %', p_retention_class using errcode = '22023';
  end if;
  if v_disposition = 'perpetual' or v_active_years is null then
    raise exception 'perpetual_retention_class_cannot_be_purged: %', p_retention_class using errcode = '42501';
  end if;
  if p_older_than is null or p_older_than > now() - make_interval(years => v_active_years) then
    raise exception 'retention_cutoff_within_active_window: class % requires % years', p_retention_class, v_active_years
      using errcode = '22023';
  end if;

  select max(to_xid) into v_max_sealed_xid from audit_trail.seal;
  if v_max_sealed_xid is null then
    raise exception 'cannot_purge_unsealed_audit: no audit seals exist' using errcode = '55000';
  end if;

  -- The live rows may be the only copy if the WORM artifact has never been verified
  -- or failed its most recent verification. Refuse to destroy them unless every seal
  -- in the horizon has a latest verification status of PASS.
  if exists (
    select 1
      from audit_trail.seal s
      left join lateral (
        select v.status
          from audit_trail.seal_verification v
         where v.seal_id = s.id
         order by v.verified_at desc
         limit 1
      ) lv on true
     where s.to_xid <= v_max_sealed_xid
       and coalesce(lv.status, '') <> 'PASS'
  ) then
    raise exception 'cannot_purge_unverified_seal' using errcode = '55000';
  end if;

  -- Enable retention purge for this transaction only
  perform set_config('mms.retention_purge_allowed', 'true', true);

  -- Purge change logs for tables matching this retention class (or unclassified change logs under RC-5)
  with eligible_changes as (
    select c.id
    from audit_trail.change_log c
    left join audit_trail.table_retention_policy p
      on p.schema_name = c.schema_name
     and p.table_name = c.table_name
    where (
      (p_retention_class = 'RC-5' and (p.retention_class = 'RC-5' or p.retention_class is null))
      or p.retention_class = p_retention_class
    )
      and c.occurred_at < p_older_than
      and exists (
        select 1
          from audit_trail.seal s
         where c.tx_id >= s.from_xid
           and c.tx_id < s.to_xid
      )
      and not exists (
        select 1
          from audit_trail.reconciliation_discrepancy rd
         where rd.change_log_id = c.id
      )
    order by c.id
    limit v_max_rows
    for update of c skip locked
  ),
  deleted_changes as (
    delete from audit_trail.change_log c
    using eligible_changes ec
    where c.id = ec.id
    returning c.id
  )
  select count(*) into v_purged_change_logs from deleted_changes;

  -- Purge events matching this retention class
  with eligible_events as (
    select e.id
    from audit_trail.event e
    join audit_trail.event_type t on t.code = e.event_type
    where t.retention_class = p_retention_class
      and e.occurred_at < p_older_than
      and exists (
        select 1
          from audit_trail.seal s
         where e.tx_id >= s.from_xid
           and e.tx_id < s.to_xid
      )
    order by e.id
    limit v_max_rows
    for update of e skip locked
  ),
  deleted_events as (
    delete from audit_trail.event e
    using eligible_events ee
    where e.id = ee.id
    returning e.id
  )
  select count(*) into v_purged_events from deleted_events;

  -- Reset retention purge flag
  perform set_config('mms.retention_purge_allowed', 'false', true);

  -- Record retention purge run
  insert into audit_trail.retention_purge_run (
    retention_class, cutoff_time, max_sealed_xid,
    change_log_purged_count, event_purged_count,
    executed_by, reason, status
  ) values (
    p_retention_class, p_older_than, v_max_sealed_xid,
    v_purged_change_logs, v_purged_events,
    coalesce(nullif(private.active_role(), ''), private.caller_role()),
    v_reason,
    'completed'
  ) returning id into v_purge_run_id;

  -- Emit regulated operational audit event (audit_trail.retention.purged)
  perform private.emit_event(
    'audit_trail.retention.purged',
    'success',
    'retention_class',
    null,
    null,
    v_reason,
    jsonb_build_object(
      'run_id', v_purge_run_id,
      'retention_class', p_retention_class,
      'cutoff_time', p_older_than,
      'max_sealed_xid', v_max_sealed_xid::text,
      'change_logs_purged', v_purged_change_logs,
      'events_purged', v_purged_events
    )
  );

  return jsonb_build_object(
    'run_id', v_purge_run_id,
    'retention_class', p_retention_class,
    'cutoff_time', p_older_than,
    'max_sealed_xid', v_max_sealed_xid::text,
    'change_logs_purged', v_purged_change_logs,
    'events_purged', v_purged_events
  );
end;
$$;

CREATE OR REPLACE FUNCTION quarantine_sweep_expired(
    p_retention_interval interval DEFAULT '24:00:00'::interval
)
RETURNS TABLE(upload_id uuid, quarantine_path text, sha256 text, byte_size bigint, upload_state text)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  return query
  with expired as (
    select u.id, u.quarantine_path, encode(u.sha256, 'hex') as sha256, u.byte_size, u.upload_state, u.created_by
      from core.upload u
     where (u.upload_state = 'prepared' and u.expires_at < clock_timestamp())
        or (
          u.upload_state in ('uploaded', 'error')
          and u.created_at < clock_timestamp() - p_retention_interval
        )
        or (
          u.upload_state = 'finalizing'
          and u.finalize_lease_expires_at is not null
          and u.finalize_lease_expires_at < clock_timestamp()
        )
        -- Active 'finalizing' (within lease) and 'pending_scan' rows are in flight:
        -- a slow request or scanner outage must not have its bytes deleted underneath it.
     for update skip locked
  ),
  updated as (
    update core.upload u
       set upload_state = 'abandoned',
           finalize_lease_expires_at = null,
           updated_at = clock_timestamp(),
           updated_by = coalesce(private.uid(), (select created_by from expired where id = u.id))
      from expired e
     where u.id = e.id
     returning u.id, u.quarantine_path, encode(u.sha256, 'hex') as sha256, u.byte_size, u.upload_state
  )
  select * from updated;
end;
$$;

CREATE OR REPLACE FUNCTION quarantine_sweep_restore(
    p_upload_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;
  update core.upload
     -- A retryable state: the next sweep reconsiders it once the storage error clears.
     set upload_state = 'error',
         updated_at = clock_timestamp()
   where id = p_upload_id
     and upload_state = 'abandoned'
     and sha256 is not null;
end;
$$;

CREATE OR REPLACE FUNCTION seal_chain_guard()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_last_hash text;
  v_last_to_xid xid8;
begin
  perform pg_advisory_xact_lock(hashtext('audit_trail.seal'));

  if new.from_xid >= new.to_xid then
    raise exception 'seal_from_xid_after_to_xid' using errcode = '23514';
  end if;

  select s.seal_hash, s.to_xid
    into v_last_hash, v_last_to_xid
    from audit_trail.seal s
   order by s.id desc
   limit 1;

  if not found then
    if new.prev_seal_hash <> repeat('0', 64) then
      raise exception 'seal_genesis_required' using errcode = '23514';
    end if;
    return new;
  end if;

  if new.prev_seal_hash = repeat('0', 64) then
    raise exception 'seal_genesis_must_be_first' using errcode = '23514';
  end if;

  if new.prev_seal_hash <> v_last_hash or new.from_xid <> v_last_to_xid then
    raise exception 'seal_prev_hash_unknown_or_horizon_not_contiguous' using errcode = '23514';
  end if;

  return new;
end;
$$;

CREATE OR REPLACE FUNCTION shred_subject_key(
    p_subject_id uuid,
    p_reason text
)
RETURNS boolean
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_status text;
  v_actor_id uuid := private.uid();
begin
  if private.caller_role() not in ('audit_sealer', 'worker', 'int_sysadmin', 'mms_owner', 'migrator', 'postgres') then
    raise exception 'shred_role_required' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'shred_reason_required' using errcode = '22023';
  end if;

  select key_status into v_status
  from audit_trail.crypto_shred_key
  where subject_id = p_subject_id
  for update;

  if not found then
    insert into audit_trail.crypto_shred_key (
      subject_id, key_status, algorithm, encrypted_key, key_fingerprint,
      created_at, shredded_at, shredded_by, shred_reason
    ) values (
      p_subject_id, 'shredded', 'AES-256-GCM',
      'SHREDDED_ZEROIZED_' || repeat('0', 64),
      'SHREDDED',
      clock_timestamp(),
      clock_timestamp(),
      v_actor_id,
      p_reason
    )
    on conflict (subject_id) do nothing;

    if found then
      perform private.emit_event(
        'privacy.crypto_shred.executed',
        'success',
        'data_subject',
        p_subject_id,
        null,
        p_reason,
        jsonb_build_object('subject_id', p_subject_id, 'reason', p_reason)
      );

      return true;
    end if;

    select key_status into v_status
    from audit_trail.crypto_shred_key
    where subject_id = p_subject_id
    for update;
  end if;

  if v_status = 'shredded' then
    return false;
  end if;

  update audit_trail.crypto_shred_key
  set key_status = 'shredded',
      encrypted_key = 'SHREDDED_ZEROIZED_' || repeat('0', 64),
      shredded_at = clock_timestamp(),
      shredded_by = v_actor_id,
      shred_reason = p_reason
  where subject_id = p_subject_id;

  perform private.emit_event(
    'privacy.crypto_shred.executed',
    'success',
    'data_subject',
    p_subject_id,
    null,
    p_reason,
    jsonb_build_object('subject_id', p_subject_id, 'reason', p_reason)
  );

  return true;
end;
$$;

CREATE OR REPLACE FUNCTION upload_mark_uploaded(
    p_upload_id uuid,
    p_sha256 bytea,
    p_byte_size bigint,
    p_mime_type text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_rows integer;
begin
  if not private.is_worker() and private.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;

  update core.upload
     set upload_state = 'uploaded',
         sha256 = p_sha256,
         byte_size = p_byte_size,
         mime_type = p_mime_type,
         updated_at = clock_timestamp(),
         updated_by = coalesce(private.uid(), updated_by)
   where id = p_upload_id
     and upload_state = 'prepared'
     and expires_at > clock_timestamp()
     and (private.is_worker() or created_by = private.uid());

  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception 'upload_not_found_or_invalid_state' using errcode = '42501';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION upload_mark_verdict(
    p_upload_id uuid,
    p_state text,
    p_engine text,
    p_threat text DEFAULT NULL,
    p_doc_version_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_current_state text;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;
  if p_state not in ('pending_scan', 'clean', 'infected', 'error', 'abandoned') then
    raise exception 'invalid_upload_verdict_state' using errcode = '22023';
  end if;

  select upload_state into v_current_state
    from core.upload
   where id = p_upload_id
     for update;

  if not found then
    raise exception 'upload_not_found' using errcode = '42501';
  end if;
  if v_current_state in ('clean', 'infected', 'abandoned') then
    raise exception 'upload_state_terminal: %', v_current_state using errcode = '22023';
  end if;
  if p_state in ('clean', 'infected') and not private.is_approved_scanner(p_engine) then
    raise exception 'unapproved_scanner_engine: %', coalesce(p_engine, '<null>') using errcode = '22023';
  end if;
  if v_current_state not in ('uploaded', 'finalizing', 'pending_scan', 'error') then
    raise exception 'upload_state_transition_invalid: % -> %', v_current_state, p_state using errcode = '22023';
  end if;

  update core.upload
     set upload_state = p_state,
         scanner_engine = p_engine,
         threat_name = p_threat,
         scanned_at = clock_timestamp(),
         finalize_lease_expires_at = null,
         document_version_id = case when p_state = 'clean' then p_doc_version_id else null end,
         updated_at = clock_timestamp(),
         updated_by = coalesce(private.uid(), updated_by)
   where id = p_upload_id;
end;
$$;

CREATE OR REPLACE FUNCTION upload_prepare(
    p_upload_id uuid,
    p_entity_type text,
    p_entity_id uuid,
    p_doc_type text,
    p_file_name text,
    p_quarantine_path text,
    p_expires_at timestamptz,
    p_created_by uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_actor uuid;
  v_role text;
  v_req survey.survey_request;
begin
  if p_quarantine_path is null
     or p_quarantine_path !~ '^quarantine/[A-Za-z0-9._/-]+$'
     or position('..' in p_quarantine_path) > 0 then
    raise exception 'invalid_quarantine_path' using errcode = '22023';
  end if;

  if not private.is_worker() then
    v_actor := private.uid();
    if v_actor is null then
      raise exception 'authentication_required' using errcode = '42501';
    end if;
    v_role := private.active_role();
    if p_entity_type = 'survey_request' then
      select * into v_req from survey.survey_request where id = p_entity_id;
      if not found then
        raise exception 'survey_request_not_found' using errcode = 'P0002';
      end if;
      if v_role = 'ext_user' then
        if not (v_req.org_id = any (private.my_writable_org_ids())) then
          raise exception 'unauthorized' using errcode = '42501';
        end if;
      elsif v_role in ('int_viewer', 'int_compliance') then
        raise exception 'insufficient_privilege' using errcode = '42501';
      else
        perform private.assert_in_scope(v_req.office_unit_id);
      end if;
      if v_req.status = 'rejected' then
        raise exception 'invalid_state: cannot attach document to rejected request' using errcode = '22023';
      end if;
    else
      raise exception 'unsupported_entity_type: %', p_entity_type using errcode = '22023';
    end if;
  else
    v_actor := coalesce(p_created_by, private.uid());
  end if;

  insert into core.upload (
    id, entity_type, entity_id, doc_type, file_name, quarantine_path,
    upload_state, expires_at, created_by
  ) values (
    p_upload_id, p_entity_type, p_entity_id, p_doc_type, p_file_name, p_quarantine_path,
    'prepared', least(p_expires_at, now() + interval '1 hour'), v_actor
  );
end;
$$;

GRANT EXECUTE ON FUNCTION release_quarantine_scan_claim(p_version_id uuid, p_reason text, p_expected_attempts integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION release_quarantine_scan_claim(p_version_id uuid, p_reason text, p_expected_attempts integer) TO worker;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER TABLE upload ADD COLUMN finalize_lease_expires_at timestamptz;

ALTER TABLE core.upload
ADD CONSTRAINT upload_byte_size_ck CHECK (byte_size IS NULL OR byte_size >= 0) NOT VALID;

ALTER TABLE core.upload VALIDATE CONSTRAINT upload_byte_size_ck;

-- ===== schema: iam  (pgschema 1.14.1) =====

set local search_path = iam;

CREATE POLICY org_membership_admin_read ON org_membership FOR SELECT TO int_compliance, int_sysadmin USING (true);

ALTER POLICY org_membership_staff_read ON org_membership TO int_coordinator, int_manager USING (( SELECT s.is_global FROM private.my_scope() s(is_global, unit_ids)) OR (EXISTS ( SELECT 1 FROM party.organization o WHERE ((o.id = org_membership.org_id) AND (o.responsible_office_unit_id = ANY (private.my_units()))))));

-- ===== schema: audit_trail  (pgschema 1.14.1) =====

set local search_path = audit_trail;

CREATE OR REPLACE TRIGGER forwarder_watermark_monotonic
    BEFORE UPDATE ON forwarder_watermark
    FOR EACH ROW
    EXECUTE FUNCTION private.forwarder_watermark_monotonic();

CREATE OR REPLACE TRIGGER forwarder_watermark_no_truncate
    BEFORE TRUNCATE ON forwarder_watermark
    FOR EACH STATEMENT
    EXECUTE FUNCTION private.audit_no_truncate();

ALTER TABLE seal
ADD CONSTRAINT seal_prev_hash_uk UNIQUE (prev_seal_hash);

ALTER TABLE seal DROP CONSTRAINT seal_xid_range_ck;

ALTER TABLE audit_trail.seal
ADD CONSTRAINT seal_xid_range_ck CHECK (from_xid < to_xid) NOT VALID;

ALTER TABLE audit_trail.seal VALIDATE CONSTRAINT seal_xid_range_ck;

ALTER TABLE seal_verification ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE TRIGGER seal_verification_append_only
    BEFORE UPDATE OR DELETE ON seal_verification
    FOR EACH ROW
    EXECUTE FUNCTION private.reconciliation_append_only();

CREATE OR REPLACE TRIGGER seal_verification_no_truncate
    BEFORE TRUNCATE ON seal_verification
    FOR EACH STATEMENT
    EXECUTE FUNCTION private.audit_no_truncate();

CREATE POLICY seal_verification_insert ON seal_verification FOR INSERT TO audit_sealer WITH CHECK (true);

CREATE POLICY seal_verification_read ON seal_verification FOR SELECT TO audit_sealer, int_compliance, int_sysadmin, worker USING (true);

-- ===== schema: auth  (pgschema 1.14.1) =====

set local search_path = auth;

CREATE OR REPLACE FUNCTION break_glass_deactivate(
    p_user_id uuid,
    p_reason text
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_count int;
  v_label text;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select label into v_label from iam.break_glass_account where user_id = p_user_id;
  if not found then
    raise exception 'not_break_glass_account' using errcode = '42501';
  end if;

  update iam.role_assignment
     set revoked_at = now(),
         revoked_by = p_user_id,
         revoke_reason = btrim(p_reason),
         valid = case
           when isempty(valid) or lower(valid) >= least(now(), upper(valid)) then 'empty'::tstzrange
           else tstzrange(lower(valid), least(now(), upper(valid)), '[)')
         end
   where user_id = p_user_id
     and source = 'break_glass'
     and revoked_at is null;
  get diagnostics v_count = row_count;

  -- Revoke every live session the account opened, so nothing outlives the window.
  update iam.session
     set revoked_at = now(), revoke_reason = 'break_glass_deactivated'
   where user_id = p_user_id
     and revoked_at is null;

  update iam.break_glass_account
     set activated_at = null,
         valid_until = null,
         reason = null
   where user_id = p_user_id;

  perform private.emit_event(
    'auth.breakglass.deactivated', 'success', 'user', p_user_id, null, btrim(p_reason),
    jsonb_build_object('label', v_label, 'assignments_revoked', v_count)
  );

  return v_count;
end;
$$;

CREATE OR REPLACE FUNCTION change_password(
    p_sid uuid,
    p_hash text
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user uuid;
  v_step_up timestamptz;
  v_status text;
  v_email text;
begin
  if p_hash is null or length(p_hash) < 20 then
    raise exception 'invalid_password_hash' using errcode = '22023';
  end if;
  select user_id,
         coalesce(
           nullif(case when jsonb_typeof(data) = 'array' then data->0->>'stepUpAt' else data->>'stepUpAt' end, ''),
           nullif(case when jsonb_typeof(data) = 'array' then data->0->'auth'->>'stepUpAt' else data->'auth'->>'stepUpAt' end, '')
         )::timestamptz
    into v_user, v_step_up
    from iam.session
   where id = p_sid
     and revoked_at is null
     and idle_expires_at > now()
     and expires_at > now();
  if v_user is null then
    raise exception 'session_not_found' using errcode = '42501';
  end if;
  if v_step_up is null or v_step_up < now() - interval '10 minutes' then
    raise exception 'step_up_required' using errcode = '42501';
  end if;
  select status, email into v_status, v_email from iam.app_user where id = v_user and kind = 'external';
  if not found then
    raise exception 'external_user_required' using errcode = '42501';
  end if;
  if v_status <> 'active' then
    raise exception 'user_inactive' using errcode = '42501';
  end if;
  insert into iam.password_credential (user_id, hash)
  values (v_user, p_hash)
  on conflict (user_id) do update set hash = excluded.hash, set_at = now();
  perform auth.log_event('auth.password.set', 'success', v_user, jsonb_build_object('method', 'password'));
  update iam.session
     set revoked_at = now(), revoke_reason = 'password_changed'
   where user_id = v_user and revoked_at is null;
  return jsonb_build_object('user_id', v_user, 'email', v_email);
end;
$$;

CREATE OR REPLACE FUNCTION is_throttled(
    p_login_name text,
    p_ip inet,
    p_window interval DEFAULT '00:15:00'::interval,
    p_max_attempts integer DEFAULT 5
)
RETURNS boolean
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_account_count bigint;
  v_address_count bigint;
begin
  if p_login_name is not null then
    perform pg_advisory_xact_lock(hashtext('login:' || lower(p_login_name)));
  end if;

  select count(*) into v_account_count
    from iam.login_attempt a
   where a.at > now() - p_window
     and a.outcome = 'failure'
     and coalesce(a.reason, '') <> 'throttled'
     and a.login_name = lower(p_login_name)
     and not exists (
       select 1 from iam.login_attempt s
        where s.login_name = lower(p_login_name)
          and s.outcome = 'success'
          and s.at > a.at
     );

  select count(*) into v_address_count
    from iam.login_attempt a
   where a.at > now() - p_window
     and a.outcome = 'failure'
     and coalesce(a.reason, '') <> 'throttled'
     and a.client_ip = p_ip;

  return v_account_count >= p_max_attempts
      or v_address_count >= p_max_attempts;
end;
$$;

CREATE OR REPLACE FUNCTION record_attempt(
    p_login_name text,
    p_ip inet,
    p_outcome text,
    p_reason text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user_id uuid;
  v_count int;
begin
  if p_login_name is not null then
    perform pg_advisory_xact_lock(hashtext('login:' || lower(p_login_name)));
  end if;

  insert into iam.login_attempt (login_name, client_ip, outcome, reason)
  values (lower(p_login_name), p_ip, p_outcome, p_reason);

  if p_outcome = 'failure' and coalesce(p_reason, '') <> 'throttled' then
    -- Mirrors auth.is_throttled exactly: the account bucket is cleared by a later success
    -- (see the EXISTS clause there), and the IP bucket is independent of it.
    select count(*) into v_count
      from iam.login_attempt a
     where a.at > now() - interval '15 minutes'
       and a.outcome = 'failure'
       and coalesce(a.reason, '') <> 'throttled'
       and a.login_name = lower(p_login_name)
       and not exists (
         select 1 from iam.login_attempt s
          where s.login_name = lower(p_login_name)
            and s.outcome = 'success'
            and s.at > a.at
       );

    if v_count >= 5 and not exists (
      select 1
        from audit_trail.event e
       where e.event_type = 'auth.lockout'
         and e.occurred_at > now() - interval '15 minutes'
         and e.detail ->> 'login_name' = lower(p_login_name)
         and not exists (
           select 1 from iam.login_attempt s
            where s.login_name = lower(p_login_name)
              and s.outcome = 'success'
              and s.at > e.occurred_at
         )
    ) then
      select id into v_user_id
        from iam.app_user
       where email = lower(p_login_name)
         and kind = 'external'
         and status <> 'deactivated';

      perform auth.log_event(
        'auth.lockout',
        'failure',
        v_user_id,
        jsonb_build_object(
          'login_name', lower(p_login_name),
          'client_ip', p_ip::text,
          'reason', coalesce(p_reason, 'too_many_failures')
        )
      );
    end if;
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION request_password_reset(
    p_email text,
    p_client_ip inet DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user_id uuid;
  v_display_name text;
  v_status text;
  v_token text;
  v_expires timestamptz;
  v_recent_user int;
  v_recent_ip int;
begin
  if p_email is null or btrim(p_email) = '' or p_email not like '%@%' or p_email like '% %' then
    return;
  end if;

  if p_client_ip is not null then
    perform pg_advisory_xact_lock(hashtext('pwd_reset_ip:' || p_client_ip::text));
    select count(*) into v_recent_ip
      from audit_trail.event
     where event_type = 'auth.password.reset_requested'
       and occurred_at > now() - interval '15 minutes'
       and (client_ip = p_client_ip or detail ->> 'client_ip' = p_client_ip::text);
    if v_recent_ip >= 20 then
      return;
    end if;
  end if;

  select id, display_name, status
    into v_user_id, v_display_name, v_status
    from iam.app_user
   where email = lower(btrim(p_email))
     and kind = 'external';

  if v_user_id is null or v_status not in ('invited', 'active') then
    return;
  end if;

  perform pg_advisory_xact_lock(hashtext('pwd_reset_user:' || v_user_id::text));
  select count(*) into v_recent_user
    from audit_trail.event
   where event_type = 'auth.password.reset_requested'
     and occurred_at > now() - interval '15 minutes'
     and subject_id = v_user_id;
  if v_recent_user >= 5 then
    return;
  end if;

  v_token := encode(sha256(convert_to(
    gen_random_uuid()::text || gen_random_uuid()::text || clock_timestamp()::text, 'UTF8'
  )), 'hex');
  v_expires := now() + interval '30 minutes';

  update iam.one_time_token
     set expires_at = now()
   where user_id = v_user_id
     and purpose = 'password_reset'
     and used_at is null
     and expires_at > now();

  insert into iam.one_time_token (user_id, purpose, token_hash, expires_at)
  values (v_user_id, 'password_reset', sha256(convert_to(v_token, 'UTF8')), v_expires);

  insert into core.outbox (kind, payload, status)
  values (
    'password_reset_email',
    jsonb_build_object(
      'user_id', v_user_id,
      'email', lower(btrim(p_email)),
      'display_name', v_display_name,
      'token', v_token
    ),
    'pending'
  );

  if p_client_ip is not null then
    perform set_config(
      'request.headers',
      (coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb
        || jsonb_build_object('x-client-ip', p_client_ip::text))::text,
      true
    );
  end if;

  perform auth.log_event(
    'auth.password.reset_requested',
    'success',
    v_user_id,
    jsonb_build_object('client_ip', p_client_ip::text)
  );
end;
$$;

CREATE OR REPLACE FUNCTION step_up_record(
    p_user_id text,
    p_ip text,
    p_success boolean,
    p_session_id text DEFAULT NULL,
    p_window interval DEFAULT '00:15:00'::interval
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  perform pg_advisory_xact_lock(hashtext('step_up:' || coalesce(p_user_id, '')));

  if p_success then
    delete from iam.step_up_attempt
     where user_id = p_user_id
       and outcome = 'failure';
    return;
  end if;

  insert into iam.step_up_attempt (user_id, client_ip, session_id, outcome)
  values (p_user_id, p_ip, p_session_id, 'failure');

  -- Opportunistic cleanup of expired step-up throttle records
  delete from iam.step_up_attempt
   where at < now() - (p_window * 2);
end;
$$;

CREATE OR REPLACE FUNCTION step_up_status(
    p_user_id text,
    p_ip text,
    p_session_id text DEFAULT NULL,
    p_window interval DEFAULT '00:15:00'::interval,
    p_max_attempts integer DEFAULT 5
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cutoff timestamptz := now() - p_window;
  v_user_count int;
  v_user_oldest timestamptz;
  v_ip_count int;
  v_ip_oldest timestamptz;
  v_sess_count int := 0;
  v_sess_oldest timestamptz := null;
  v_throttled boolean := false;
  v_oldest_throttled timestamptz := null;
  v_retry_after int := 60;
begin
  perform pg_advisory_xact_lock(hashtext('step_up:' || coalesce(p_user_id, '')));

  select count(*), min(a.at)
    into v_user_count, v_user_oldest
    from iam.step_up_attempt a
   where a.user_id = p_user_id
     and a.outcome = 'failure'
     and a.at > v_cutoff;

  select count(*), min(a.at)
    into v_ip_count, v_ip_oldest
    from iam.step_up_attempt a
   where a.client_ip = p_ip
     and a.outcome = 'failure'
     and a.at > v_cutoff;

  if p_session_id is not null then
    select count(*), min(a.at)
      into v_sess_count, v_sess_oldest
      from iam.step_up_attempt a
     where a.session_id = p_session_id
       and a.outcome = 'failure'
       and a.at > v_cutoff;
  end if;

  if v_user_count >= p_max_attempts then
    v_throttled := true;
    v_oldest_throttled := coalesce(least(v_oldest_throttled, v_user_oldest), v_user_oldest);
  end if;
  if v_ip_count >= p_max_attempts then
    v_throttled := true;
    v_oldest_throttled := coalesce(least(v_oldest_throttled, v_ip_oldest), v_ip_oldest);
  end if;
  if p_session_id is not null and v_sess_count >= p_max_attempts then
    v_throttled := true;
    v_oldest_throttled := coalesce(least(v_oldest_throttled, v_sess_oldest), v_sess_oldest);
  end if;

  if v_throttled and v_oldest_throttled is not null then
    v_retry_after := greatest(1, ceil(extract(epoch from (v_oldest_throttled + p_window - now())))::int);
  end if;

  return jsonb_build_object(
    'throttled', v_throttled,
    'retry_after', v_retry_after
  );
end;
$$;

CREATE OR REPLACE FUNCTION token_issue(
    p_target_user uuid,
    p_purpose text,
    p_by_sid uuid
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_actor uuid;
  v_actor_role text;
  v_actor_kind text;
  v_target iam.app_user;
  v_token text;
  v_expires timestamptz;
begin
  if p_purpose not in ('invite', 'password_reset') then
    raise exception 'unknown_token_purpose' using errcode = '22023';
  end if;
  select s.user_id, s.active_role, u.kind
    into v_actor, v_actor_role, v_actor_kind
    from iam.session s
    join iam.app_user u on u.id = s.user_id
   where s.id = p_by_sid
     and s.revoked_at is null
     and s.idle_expires_at > now()
     and s.expires_at > now()
     and u.status = 'active';
  if v_actor is null then
    raise exception 'session_not_found' using errcode = '42501';
  end if;
  if v_actor_kind = 'internal' and not exists (
    select 1 from iam.role_assignment a
     where a.user_id = v_actor
       and a.db_role = v_actor_role
       and a.revoked_at is null
       and a.valid @> now()
  ) then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  select * into v_target from iam.app_user where id = p_target_user;
  if not found or v_target.status = 'deactivated' then
    raise exception 'user_not_found' using errcode = '42501';
  end if;
  if v_actor <> p_target_user and v_actor_role not in ('int_coordinator', 'int_sysadmin') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  if v_target.kind <> 'external' then
    if p_purpose = 'invite' then
      raise exception 'invite_requires_external_user' using errcode = '42501';
    else
      raise exception 'external_user_required' using errcode = '42501';
    end if;
  end if;
  v_expires := case when p_purpose = 'invite' then now() + interval '72 hours' else now() + interval '30 minutes' end;
  v_token := encode(sha256(convert_to(
    gen_random_uuid()::text || gen_random_uuid()::text || clock_timestamp()::text, 'UTF8'
  )), 'hex');
  update iam.one_time_token
     set expires_at = now()
   where user_id = p_target_user
     and purpose = p_purpose
     and used_at is null
     and expires_at > now();
  insert into iam.one_time_token (user_id, purpose, token_hash, expires_at, created_by)
  values (p_target_user, p_purpose, sha256(convert_to(v_token, 'UTF8')), v_expires, v_actor);
  perform auth.log_event(
    case when p_purpose = 'invite' then 'auth.invite.created' else 'auth.password.reset_requested' end,
    'success',
    p_target_user,
    jsonb_build_object('issued_by', v_actor, 'purpose', p_purpose, 'expires_at', v_expires)
  );
  return jsonb_build_object('token', v_token, 'expires_at', v_expires);
end;
$$;

CREATE OR REPLACE FUNCTION totp_verify(
    p_user_id uuid,
    p_code text
)
RETURNS boolean
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cred record;
  v_step bigint;
  v_expected text;
  v_ok boolean := false;
  v_offset int;
  v_matched bigint;
begin
  if p_code is null or p_code !~ '^[0-9]{6,8}$' then
    return false;
  end if;

  select c.secret, c.digits, c.period, c.algorithm, c.last_step, c.confirmed_at,
         c.failed_attempts, c.locked_until
    into v_cred
    from iam.totp_credential c
   where c.user_id = p_user_id
   for update;

  if not found then
    return false;
  end if;

  -- Locked out by repeated wrong codes: refuse without spending a comparison.
  if v_cred.locked_until is not null and v_cred.locked_until > now() then
    return false;
  end if;

  -- Lockout window has expired: reset failure counter for a fresh attempt window.
  if v_cred.locked_until is not null and v_cred.locked_until <= now() then
    v_cred.failed_attempts := 0;
    v_cred.locked_until := null;
  end if;

  v_step := floor(extract(epoch from now()) / v_cred.period)::bigint;

  -- One step of drift either way: a phone whose clock lags 20 s would otherwise
  -- fail every code in the last seconds of each window.
  -- NOTE: a plpgsql FOR loop resets its control variable to NULL on exit, so the
  -- matched step is captured in v_matched inside the loop rather than read from
  -- v_offset afterwards. Reading v_offset after the loop silently wrote NULL and
  -- disabled replay protection entirely.
  for v_offset in -1..1 loop
    exit when v_ok;
    if v_cred.last_step is not null and v_step + v_offset <= v_cred.last_step then
      continue;
    end if;
    v_expected := extensions.totp_code(v_cred.secret, v_cred.period, v_step + v_offset,
                                       v_cred.digits, v_cred.algorithm);
    if v_expected = p_code then
      v_ok := true;
      v_matched := v_step + v_offset;
    end if;
  end loop;

  if v_ok then
    update iam.totp_credential
       set last_step = v_matched,
           failed_attempts = 0,
           locked_until = null,
           confirmed_at = coalesce(confirmed_at, now())
     where user_id = p_user_id;
  else
    update iam.totp_credential
       set failed_attempts = v_cred.failed_attempts + 1,
           locked_until = case when v_cred.failed_attempts + 1 >= 5
                               then now() + interval '15 minutes'
                               else null end
     where user_id = p_user_id;
  end if;

  return v_ok;
end;
$$;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER TABLE certificate DROP CONSTRAINT certificate_org_fk;

ALTER TABLE fleet.certificate
ADD CONSTRAINT certificate_org_fk FOREIGN KEY (org_id) REFERENCES party.organization (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE fleet.certificate VALIDATE CONSTRAINT certificate_org_fk;

ALTER TABLE certificate DROP CONSTRAINT certificate_ship_fk;

ALTER TABLE fleet.certificate
ADD CONSTRAINT certificate_ship_fk FOREIGN KEY (ship_id) REFERENCES fleet.ship (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE fleet.certificate VALIDATE CONSTRAINT certificate_ship_fk;

ALTER POLICY survey_audit_ext_read ON survey_audit USING ((org_id = ANY (private.my_org_ids())) OR (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = survey_audit.ship_id) AND (sp.org_id = ANY (private.my_org_ids())) AND (sp.valid @> now())))) OR (EXISTS ( SELECT 1 FROM certificate c WHERE (c.id = survey_audit.certificate_id))));

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER POLICY certificate_line_staff_read ON certificate_line USING (EXISTS ( SELECT 1 FROM job j WHERE ((j.id = certificate_line.job_id) AND (j.office_unit_id = ANY (private.my_handling_offices())))));

ALTER TABLE checklist_entry DROP CONSTRAINT checklist_entry_line_fk;

ALTER TABLE survey.checklist_entry
ADD CONSTRAINT checklist_entry_line_fk FOREIGN KEY (job_id, survey_line_id) REFERENCES survey.survey_line (job_id, id) ON DELETE CASCADE NOT VALID;

ALTER TABLE survey.checklist_entry VALIDATE CONSTRAINT checklist_entry_line_fk;

ALTER POLICY checklist_entry_staff_read ON checklist_entry USING (EXISTS ( SELECT 1 FROM job j WHERE ((j.id = checklist_entry.job_id) AND (j.office_unit_id = ANY (private.my_handling_offices())))));

ALTER POLICY checklist_entry_particular_staff_read ON checklist_entry_particular USING (EXISTS ( SELECT 1 FROM (checklist_entry ce JOIN job j ON ((j.id = ce.job_id))) WHERE ((ce.id = checklist_entry_particular.checklist_entry_id) AND (j.office_unit_id = ANY (private.my_handling_offices())))));

ALTER POLICY finding_line_staff_read ON finding_line USING (EXISTS ( SELECT 1 FROM job j WHERE ((j.id = finding_line.job_id) AND (j.office_unit_id = ANY (private.my_handling_offices())))));

ALTER TABLE job DROP CONSTRAINT job_org_fk;

ALTER TABLE survey.job
ADD CONSTRAINT job_org_fk FOREIGN KEY (org_id) REFERENCES party.organization (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.job VALIDATE CONSTRAINT job_org_fk;

ALTER TABLE job DROP CONSTRAINT job_ship_fk;

ALTER TABLE survey.job
ADD CONSTRAINT job_ship_fk FOREIGN KEY (ship_id) REFERENCES fleet.ship (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.job VALIDATE CONSTRAINT job_ship_fk;

ALTER POLICY job_staff_read ON job USING (office_unit_id = ANY (private.my_handling_offices()));

ALTER POLICY job_participant_staff_read ON job_participant USING (EXISTS ( SELECT 1 FROM job j WHERE ((j.id = job_participant.job_id) AND (j.office_unit_id = ANY (private.my_handling_offices())))));

ALTER POLICY survey_line_staff_read ON survey_line USING (EXISTS ( SELECT 1 FROM job j WHERE ((j.id = survey_line.job_id) AND (j.office_unit_id = ANY (private.my_handling_offices())))));

CREATE OR REPLACE TRIGGER survey_request_office_check
    BEFORE INSERT OR UPDATE OF office_unit_id ON survey_request
    FOR EACH ROW
    EXECUTE FUNCTION private.survey_request_office_check();

ALTER TABLE survey_request_item DROP CONSTRAINT survey_request_item_catalog_fk;

ALTER TABLE survey.survey_request_item
ADD CONSTRAINT survey_request_item_catalog_fk FOREIGN KEY (survey_catalog_id) REFERENCES core.survey_audit_catalog (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.survey_request_item VALIDATE CONSTRAINT survey_request_item_catalog_fk;

ALTER TABLE survey_request_item DROP CONSTRAINT survey_request_item_fc_fk;

ALTER TABLE survey.survey_request_item
ADD CONSTRAINT survey_request_item_fc_fk FOREIGN KEY (finding_comment_id) REFERENCES fleet.finding_comment (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.survey_request_item VALIDATE CONSTRAINT survey_request_item_fc_fk;

ALTER TABLE survey_request_item DROP CONSTRAINT survey_request_item_sa_fk;

ALTER TABLE survey.survey_request_item
ADD CONSTRAINT survey_request_item_sa_fk FOREIGN KEY (survey_audit_id) REFERENCES fleet.survey_audit (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.survey_request_item VALIDATE CONSTRAINT survey_request_item_sa_fk;

-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

CREATE OR REPLACE TRIGGER qualification_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON qualification
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER qualification_action_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON qualification_action
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

ALTER TABLE qual.staff_qualification
ADD CONSTRAINT staff_qualification_revoke_reason_ck CHECK (revoke_reason IS NULL OR length(TRIM(BOTH FROM revoke_reason)) >= 3) NOT VALID;

ALTER TABLE qual.staff_qualification VALIDATE CONSTRAINT staff_qualification_revoke_reason_ck;

ALTER TABLE qual.staff_qualification
ADD CONSTRAINT staff_qualification_revoked_by_ck CHECK (revoked_by IS NULL OR revoked_by <> user_id) NOT VALID;

ALTER TABLE qual.staff_qualification VALIDATE CONSTRAINT staff_qualification_revoked_by_ck;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION emergency_revoke_assignment(p_assignment_id uuid, p_reason text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION emergency_revoke_sessions(p_user_id uuid, p_reason text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION emergency_suspend_user(p_user_id uuid, p_reason text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text) FROM ext_user;

REVOKE EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text) FROM int_finance;

REVOKE EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text) FROM int_hr;

REVOKE EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION emergency_revoke_assignment(p_assignment_id uuid, p_reason text) FROM mms_emergency;

REVOKE EXECUTE ON FUNCTION emergency_revoke_sessions(p_user_id uuid, p_reason text) FROM mms_emergency;

REVOKE EXECUTE ON FUNCTION emergency_suspend_user(p_user_id uuid, p_reason text) FROM mms_emergency;

DROP FUNCTION IF EXISTS emergency_suspend_user(uuid, text);

DROP FUNCTION IF EXISTS emergency_revoke_sessions(uuid, text);

DROP FUNCTION IF EXISTS emergency_revoke_assignment(uuid, text);

DROP FUNCTION IF EXISTS document_create_version(text, uuid, text, text, text, text, bigint, bytea, text);

CREATE OR REPLACE FUNCTION document_create_version(
    p_entity_type text,
    p_entity_id uuid,
    p_doc_type text,
    p_title text,
    p_file_name text,
    p_mime_type text,
    p_byte_size bigint,
    p_sha256 bytea,
    p_storage_path text,
    p_upload_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_doc_id uuid;
  v_rev int;
  v_version_id uuid;
  v_req survey.survey_request;
  v_upload core.upload;
  v_role text := private.active_role();
begin
  if p_entity_type = 'survey_request' then
    select * into v_req from survey.survey_request where id = p_entity_id;
    if not found then
      raise exception 'survey_request_not_found' using errcode = 'P0002';
    end if;
    if v_role = 'ext_user' then
      if not (v_req.org_id = any (private.my_writable_org_ids())) then
        raise exception 'unauthorized' using errcode = '42501';
      end if;
    elsif v_role in ('int_viewer', 'int_compliance') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    else
      perform private.assert_in_scope(v_req.office_unit_id);
    end if;
    if v_req.status = 'rejected' then
      raise exception 'invalid_state: cannot attach document to rejected request' using errcode = '22023';
    end if;
  else
    raise exception 'unsupported_entity_type: %', p_entity_type using errcode = '22023';
  end if;

  if p_sha256 is null or octet_length(p_sha256) <> 32 then
    raise exception 'sha256_required_32_bytes' using errcode = '22023';
  end if;

  if p_storage_path is null
     or btrim(p_storage_path) = ''
     or position('..' in p_storage_path) > 0 then
    raise exception 'invalid_storage_path' using errcode = '22023';
  end if;

  -- C8: prevent cross-tenant quarantine blob hijacking by binding the storage
  -- path and metadata to a caller-owned core.upload row locked FOR UPDATE.
  if p_storage_path like 'quarantine/%' then
    select * into v_upload
      from core.upload u
     where u.quarantine_path = p_storage_path
       and (p_upload_id is null or u.id = p_upload_id)
       and u.upload_state = 'finalizing'
       and u.entity_type = p_entity_type
       and u.entity_id = p_entity_id
       and u.doc_type = p_doc_type
       and (u.created_by = private.uid() or v_role = 'int_sysadmin' or private.is_worker())
       for update;
    if not found then
      raise exception 'upload_not_found_or_invalid_state' using errcode = '42501';
    end if;
    if (v_upload.sha256 is not null and v_upload.sha256 <> p_sha256)
       or (v_upload.byte_size is not null and v_upload.byte_size <> p_byte_size)
       or (v_upload.mime_type is not null and v_upload.mime_type <> p_mime_type) then
      raise exception 'upload_metadata_mismatch' using errcode = '22023';
    end if;
  elsif not private.is_worker() then
    select * into v_upload
      from core.upload u
     where (p_upload_id is null or u.id = p_upload_id)
       and u.upload_state in ('finalizing', 'clean')
       and u.entity_type = p_entity_type
       and u.entity_id = p_entity_id
       and u.doc_type = p_doc_type
       and u.sha256 = p_sha256
       and (u.created_by = private.uid() or v_role = 'int_sysadmin')
     order by u.updated_at desc
     limit 1
       for update;
    if not found then
      raise exception 'invalid_storage_path: non-quarantine path requires verified upload' using errcode = '42501';
    end if;
    if (v_upload.byte_size is not null and v_upload.byte_size <> p_byte_size)
       or (v_upload.mime_type is not null and v_upload.mime_type <> p_mime_type) then
      raise exception 'upload_metadata_mismatch' using errcode = '22023';
    end if;
  end if;

  -- R2.1: create-or-find the logical document atomically. ON CONFLICT takes a
  -- row lock on an existing document, so two concurrent first uploads resolve
  -- to one logical document. The title belongs to the logical document, so a
  -- later revision may rename it without creating a second document.
  insert into core.document (entity_type, entity_id, doc_type, title, created_by)
  values (p_entity_type, p_entity_id, p_doc_type, p_title, private.uid())
  on conflict (entity_type, entity_id, doc_type) do update
     set title = excluded.title
  returning id into v_doc_id;

  -- R2.2: serialise revision allocation for this document. The lock is held
  -- until commit, so concurrent callers cannot both read the same max(revision_no).
  select id into v_doc_id from core.document where id = v_doc_id for update;

  select coalesce(max(revision_no), 0) + 1 into v_rev
    from core.document_version
   where document_id = v_doc_id;

  -- A duplicate revision should be impossible while the lock is held. If one
  -- still reaches unique(document_id, revision_no), return a stable domain
  -- error rather than leaking a raw 23505 to the caller.
  -- ADR-0023 §3: "clean" is not a property of a path.
  --
  -- A version starts `pending` and no upload row is attached. The only thing
  -- that can turn it `clean` is private.document_version_record_scan, called by
  -- the worker after the approved scanner returns a verdict, which also stamps
  -- scanned_at and links the core.upload row it verified. A caller that writes a
  -- non-quarantine path therefore gets an unscanned version, not a clean one.
  begin
    insert into core.document_version (
      document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256,
      scan_status, scanned_at, created_by
    ) values (
      v_doc_id, v_rev, p_storage_path, p_file_name, p_mime_type, p_byte_size, p_sha256,
      'pending', null,
      private.uid()
    ) returning id into v_version_id;
  exception
    when unique_violation then
      raise exception 'document_revision_conflict' using errcode = '40001';
  end;

  perform private.emit_event(
    'core.document.created', 'success', 'document_version', v_version_id, v_req.office_unit_id, null,
    jsonb_build_object(
      'document_id', v_doc_id,
      'revision_no', v_rev,
      'file_name', p_file_name,
      'mime_type', p_mime_type,
      'byte_size', p_byte_size,
      'sha256', encode(p_sha256, 'hex')
    )
  );

  return v_version_id;
end;
$$;

CREATE OR REPLACE FUNCTION emergency_revoke_assignment(
    p_assignment_id uuid,
    p_reason text,
    p_operator text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user uuid;
  v_changed integer;
begin
  if not private.is_emergency() then
    raise exception 'emergency_role_required' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  select user_id into v_user from iam.role_assignment where id = p_assignment_id;
  if not found then
    raise exception 'assignment_not_found' using errcode = '42501';
  end if;
  perform set_config('mms.reason', btrim(p_reason), true);
  update iam.role_assignment
     set revoked_at = now(),
         revoked_by = null,
         revoke_reason = 'break_glass: ' || btrim(p_reason),
         valid = case
           when isempty(valid) or lower(valid) >= least(now(), upper(valid)) then 'empty'::tstzrange
           else tstzrange(lower(valid), least(now(), upper(valid)), '[)')
         end
   where id = p_assignment_id
     and revoked_at is null;
  get diagnostics v_changed = row_count;
  if v_changed > 0 then
    perform private.emit_event(
      'iam.assignment.revoked', 'success', 'app_user', v_user, null, btrim(p_reason),
      jsonb_build_object(
        'via', 'emergency_revoke_assignment',
        'assignment_id', p_assignment_id,
        'operator', nullif(btrim(p_operator), '')
      ));
  end if;
  return v_changed > 0;
end;
$$;

CREATE OR REPLACE FUNCTION emergency_revoke_sessions(
    p_user_id uuid,
    p_reason text,
    p_operator text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_changed int;
begin
  if not private.is_emergency() then
    raise exception 'emergency_role_required' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  perform set_config('mms.reason', btrim(p_reason), true);
  update iam.session
     set revoked_at = now(), revoke_reason = 'break_glass: ' || btrim(p_reason)
   where user_id = p_user_id
     and revoked_at is null;
  get diagnostics v_changed = row_count;
  if v_changed > 0 then
    perform private.emit_event(
      'auth.session.revoked', 'success', 'app_user', p_user_id, null, btrim(p_reason),
      jsonb_build_object(
        'via', 'emergency_revoke_sessions',
        'sessions_revoked', v_changed,
        'operator', nullif(btrim(p_operator), '')
      ));
  end if;
  return v_changed;
end;
$$;

CREATE OR REPLACE FUNCTION emergency_suspend_user(
    p_user_id uuid,
    p_reason text,
    p_operator text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_changed integer;
begin
  if not private.is_emergency() then
    raise exception 'emergency_role_required' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  perform set_config('mms.reason', btrim(p_reason), true);
  update iam.app_user
     set status = 'suspended'
   where id = p_user_id
     and status in ('active', 'invited')
     and kind <> 'service';
  get diagnostics v_changed = row_count;
  if v_changed > 0 then
    perform private.emit_event(
      'auth.user.suspended', 'success', 'app_user', p_user_id, null, btrim(p_reason),
      jsonb_build_object(
        'via', 'emergency_suspend_user',
        'operator', nullif(btrim(p_operator), '')
      ));
  end if;
  return v_changed > 0;
end;
$$;

REVOKE EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION emergency_revoke_assignment(p_assignment_id uuid, p_reason text, p_operator text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION emergency_revoke_sessions(p_user_id uuid, p_reason text, p_operator text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION emergency_suspend_user(p_user_id uuid, p_reason text, p_operator text) FROM PUBLIC;

CREATE OR REPLACE VIEW position_units WITH (security_invoker=true) AS
 SELECT id,
    code,
    name,
    unit_type
   FROM core.org_unit u
  WHERE active AND NOT isempty(valid) AND upper_inf(valid)
  ORDER BY code;

CREATE OR REPLACE FUNCTION break_glass_register(
    p_user_id uuid,
    p_label text,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user iam.app_user;
begin
  if not private.is_sysadmin() then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_label is null or btrim(p_label) = '' then
    raise exception 'label_required' using errcode = '22023';
  end if;

  select * into v_user from iam.app_user where id = p_user_id;
  if not found then
    raise exception 'unknown_user' using errcode = '22023';
  end if;
  if v_user.kind <> 'internal' then
    raise exception 'break_glass_requires_internal_user' using errcode = '22023';
  end if;
  if v_user.status <> 'active' then
    raise exception 'break_glass_requires_active_user' using errcode = '22023';
  end if;
  if exists (
    select 1 from iam.staff_position p
     where p.user_id = p_user_id and p.valid @> now()
  ) then
    raise exception 'break_glass_account_holds_position' using errcode = '23514';
  end if;
  if exists (select 1 from iam.break_glass_account b where b.user_id = p_user_id) then
    raise exception 'already_break_glass_account' using errcode = '23505';
  end if;

  perform private.set_change_context(p_reason);

  insert into iam.break_glass_account (user_id, label)
  values (p_user_id, btrim(p_label));

  perform private.emit_event(
    'auth.breakglass.registered', 'success', 'user', p_user_id, null, p_reason,
    jsonb_build_object('label', btrim(p_label))
  );
end;
$$;

CREATE OR REPLACE FUNCTION create_external_user(
    p_email text,
    p_display_name text,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user_id uuid;
  v_token text;
  v_expires timestamptz;
begin
  if private.is_sysadmin() then
    null;
  else
    perform private.assert_authority('iam.external_user.create');
  end if;

  perform private.set_change_context(p_reason);

  if p_email is null or btrim(p_email) = '' or p_email not like '%@%' or p_email like '% %' then
    raise exception 'invalid_email' using errcode = '22023';
  end if;

  if p_display_name is null or btrim(p_display_name) = '' then
    raise exception 'display_name_required' using errcode = '22023';
  end if;

  p_email := lower(btrim(p_email));
  p_display_name := btrim(p_display_name);

  if exists (
    select 1 from iam.app_user
     where email = p_email and kind = 'external' and status <> 'deactivated'
  ) then
    raise exception 'email_already_registered' using errcode = '23505';
  end if;

  insert into iam.app_user (kind, email, display_name, status, created_by)
  values ('external', p_email, p_display_name, 'invited', private.uid())
  returning id into v_user_id;

  v_token := encode(sha256(convert_to(
    gen_random_uuid()::text || gen_random_uuid()::text || clock_timestamp()::text, 'UTF8'
  )), 'hex');
  v_expires := now() + interval '72 hours';

  insert into iam.one_time_token (user_id, purpose, token_hash, expires_at, created_by)
  values (v_user_id, 'invite', sha256(convert_to(v_token, 'UTF8')), v_expires, private.uid());

  insert into core.outbox (kind, payload, status, enqueued_by)
  values (
    'invite_email',
    jsonb_build_object(
      'user_id', v_user_id,
      'email', lower(p_email),
      'display_name', p_display_name,
      'token', v_token
    ),
    'pending',
    private.uid()
  );

  perform private.emit_event(
    'auth.user.created', 'success', 'app_user', v_user_id, null, p_reason,
    jsonb_build_object('email', lower(p_email), 'kind', 'external')
  );

  if not private.is_sysadmin() then
    perform private.assert_authority('iam.external_user.create');
  end if;
  perform private.set_change_context(p_reason);
  perform private.emit_event(
    'auth.invite.created', 'success', 'app_user', v_user_id, null, p_reason,
    jsonb_build_object('expires_at', v_expires)
  );

  return v_user_id;
end;
$$;

CREATE OR REPLACE FUNCTION document_version_promote(
    p_version_id uuid,
    p_storage_path text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_version core.document_version;
  v_doc core.document;
  v_req survey.survey_request;
  v_role text := coalesce(private.active_role(), '');
begin
  if v_role in ('', 'ext_user', 'int_viewer', 'int_compliance')
     and not private.is_worker() then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_version from core.document_version where id = p_version_id for update;
  if not found then
    raise exception 'version_not_found' using errcode = 'P0002';
  end if;

  if not (v_version.storage_path like 'quarantine/%') then
    raise exception 'already_promoted' using errcode = '22023';
  end if;

  if p_storage_path is null
     or btrim(p_storage_path) = ''
     or p_storage_path like 'quarantine/%'
     or position('..' in p_storage_path) > 0
     or p_storage_path !~ '^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)+$' then
    raise exception 'invalid_promoted_path' using errcode = '22023';
  end if;

  select * into v_doc from core.document where id = v_version.document_id;
  if not found then
    raise exception 'document_not_found' using errcode = 'P0002';
  end if;

  if v_doc.entity_type = 'survey_request' then
    select * into v_req from survey.survey_request where id = v_doc.entity_id;
    if not found then
      raise exception 'survey_request_not_found' using errcode = 'P0002';
    end if;
    if v_role <> 'int_sysadmin' and not private.is_worker() then
      perform private.assert_in_scope(v_req.office_unit_id);
    end if;
  else
    raise exception 'unsupported_entity_type: %', v_doc.entity_type using errcode = '22023';
  end if;

  -- ADR-0023 §8: promotion moves a file out of quarantine for download. It must
  -- therefore require a *recorded clean verdict*, not merely "not infected".
  -- A pending version has never been scanned; allowing it through is the hole
  -- this ADR closes.
  if v_version.scan_status = 'infected' then
    raise exception 'infected_document_cannot_be_promoted' using errcode = '42501';
  end if;
  if v_version.scan_status <> 'clean' or v_version.scanned_at is null then
    raise exception 'unscanned_document_cannot_be_promoted' using errcode = '42501';
  end if;

  update core.document_version
     set storage_path = p_storage_path,
         scan_status = 'clean',
         scanned_at = coalesce(scanned_at, clock_timestamp())
   where id = p_version_id;

  perform private.emit_event(
    'core.document.promoted',
    'success',
    'document_version',
    p_version_id,
    case when v_doc.entity_type = 'survey_request' then v_req.office_unit_id else null end,
    null,
    jsonb_build_object(
      'document_id', v_version.document_id,
      'storage_path', p_storage_path
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION emergency_reenable_break_glass(
    p_user_id uuid,
    p_operator text,
    p_reason text
)
RETURNS boolean
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_changed int;
begin
  if not private.is_emergency() then
    raise exception 'emergency_role_required' using errcode = '42501';
  end if;
  if p_operator is null or btrim(p_operator) = '' then
    raise exception 'operator_required' using errcode = '22023';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  perform set_config('mms.reason', btrim(p_reason), true);
  update iam.break_glass_account
     set enabled = true,
         activated_at = null,
         valid_until = null,
         reason = null
   where user_id = p_user_id
     and not enabled;
  get diagnostics v_changed = row_count;
  if v_changed > 0 then
    perform private.emit_event(
      'auth.breakglass.registered', 'success', 'user', p_user_id, null, btrim(p_reason),
      jsonb_build_object(
        'via', 'emergency_reenable_break_glass',
        'operator', btrim(p_operator)
      ));
  end if;
  return v_changed > 0;
end;
$$;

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
  v_role text := private.caller_role();
begin
  if v_role not in (
    'int_compliance', 'int_manager', 'int_sysadmin', 'int_hr',
    'int_coordinator', 'int_surveyor', 'int_auditor', 'int_finance'
  ) then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  return query select * from private.explain_authority(p_action_code, p_amount, p_unit_id, p_record_id);
end;
$$;

CREATE OR REPLACE FUNCTION external_users()
RETURNS TABLE(id uuid, email text, display_name text, status text, created_at timestamptz, email_verified_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select u.id, u.email, u.display_name, u.status, u.created_at, u.email_verified_at
    from iam.app_user u
   where u.kind = 'external'
     and (
       private.caller_role() in ('mms_owner', 'migrator', 'postgres')
       or private.caller_role() = 'int_sysadmin'
       or (
         private.caller_role() = 'int_coordinator'
         and (
           u.created_by = private.uid()
           or exists (
             select 1
               from iam.org_membership m
               join party.organization o on o.id = m.org_id
              where m.user_id = u.id
                and m.revoked_at is null
                and m.valid @> now()
                and (
                  o.responsible_office_unit_id is null
                  or o.responsible_office_unit_id = any (private.my_units())
                  or o.responsible_office_unit_id = any (private.my_offices())
                )
           )
         )
       )
     )
   order by u.created_at desc;
$$;

CREATE OR REPLACE FUNCTION invite_external_user(
    p_user_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user iam.app_user;
  v_token text;
  v_expires timestamptz;
begin
  if private.is_sysadmin() then
    null;
  else
    perform private.assert_authority('iam.external_user.create');
  end if;

  perform private.set_change_context(p_reason);

  -- R2.5: lock the subject user before changing membership/identity state.
  select * into v_user from iam.app_user where id = p_user_id and kind = 'external' for update;
  if not found then
    raise exception 'external_user_not_found';
  end if;
  if not private.is_sysadmin() then
    if not (
      coalesce((select s.is_global from private.my_scope() s), false)
      or v_user.created_by = private.uid()
      or exists (
        select 1
          from iam.org_membership m
          join party.organization o on o.id = m.org_id
         where m.user_id = v_user.id
           and m.revoked_at is null
           and m.valid @> now()
           and (
             o.responsible_office_unit_id = any (private.my_units())
             or o.responsible_office_unit_id = any (private.my_offices())
           )
      )
    ) then
      perform private.emit_event(
        'authz.denied.out_of_scope', 'denied', 'app_user', p_user_id, null, null,
        jsonb_build_object('role', private.caller_role()));
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;
  if v_user.status = 'deactivated' then
    raise exception 'user_deactivated';
  end if;
  if v_user.status <> 'invited' then
    raise exception 'user_already_active_or_not_invited' using errcode = '42501';
  end if;

  v_token := encode(sha256(convert_to(
    gen_random_uuid()::text || gen_random_uuid()::text || clock_timestamp()::text, 'UTF8'
  )), 'hex');
  v_expires := now() + interval '72 hours';

  update iam.one_time_token
     set expires_at = now()
   where user_id = p_user_id
     and purpose = 'invite'
     and used_at is null
     and expires_at > now();

  insert into iam.one_time_token (user_id, purpose, token_hash, expires_at, created_by)
  values (p_user_id, 'invite', sha256(convert_to(v_token, 'UTF8')), v_expires, private.uid());

  insert into core.outbox (kind, payload, status, enqueued_by)
  values (
    'invite_email',
    jsonb_build_object(
      'user_id', p_user_id,
      'email', v_user.email,
      'display_name', v_user.display_name,
      'token', v_token
    ),
    'pending',
    private.uid()
  );

  perform private.emit_event(
    'auth.invite.created', 'success', 'app_user', p_user_id, null, p_reason,
    jsonb_build_object('expires_at', v_expires)
  );
end;
$$;

CREATE OR REPLACE FUNCTION membership_grant(
    p_user_id uuid,
    p_org_id uuid,
    p_member_role text,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_user iam.app_user;
  v_org party.organization;
begin
  if private.is_sysadmin() then
    null;
  else
    perform private.assert_authority('iam.external_user.create');
  end if;

  perform private.set_change_context(p_reason);

  -- R2.5: lock the subject user before changing membership/identity state.
  select * into v_user from iam.app_user where id = p_user_id and kind = 'external' for update;
  if not found then
    raise exception 'external_user_not_found';
  end if;

  select * into v_org from party.organization where id = p_org_id and status = 'active';
  if not found then
    raise exception 'organization_not_found';
  end if;

  if not private.is_sysadmin() then
    perform private.assert_in_scope(v_org.responsible_office_unit_id);
  end if;

  if p_member_role not in ('org_admin', 'requester', 'viewer') then
    raise exception 'invalid_member_role' using errcode = '22023';
  end if;

  insert into iam.org_membership (user_id, user_kind, org_id, member_role, granted_by)
  values (p_user_id, 'external', p_org_id, p_member_role, private.uid())
  returning id into v_id;

  perform private.emit_event(
    'auth.membership.granted', 'success', 'org_membership', v_id, null, p_reason,
    jsonb_build_object('user_id', p_user_id, 'org_id', p_org_id, 'member_role', p_member_role)
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION membership_revoke(
    p_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_mem iam.org_membership;
  v_org_unit_id uuid;
begin
  if private.is_sysadmin() then
    null;
  else
    perform private.assert_authority('iam.external_user.create');
  end if;

  perform private.set_change_context(p_reason);

  select * into v_mem from iam.org_membership where id = p_id and revoked_at is null for update;
  if not found then
    raise exception 'membership_not_found_or_revoked';
  end if;

  if not private.is_sysadmin() then
    select o.responsible_office_unit_id into v_org_unit_id
      from party.organization o
     where o.id = v_mem.org_id;
    perform private.assert_in_scope(v_org_unit_id);
  end if;

  update iam.org_membership
     set revoked_at = now(),
         revoked_by = private.uid()
   where id = p_id;

  perform private.emit_event(
    'auth.membership.revoked', 'success', 'org_membership', p_id, null, p_reason,
    jsonb_build_object('user_id', v_mem.user_id, 'org_id', v_mem.org_id, 'member_role', v_mem.member_role)
  );
end;
$$;

CREATE OR REPLACE FUNCTION org_coverage_end(
    p_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_unit uuid;
  v_covered uuid;
  v_actor_unit_id uuid;
  v_claim_unit_id uuid := nullif(private.claim('org_unit_id'), '')::uuid;
begin
  perform private.assert_sysadmin();
  perform private.set_change_context(p_reason);

  select unit_id, covered_unit_id into v_unit, v_covered
    from core.org_unit_coverage
   where id = p_id and upper_inf(valid)
   for update;

  if v_covered is null then
    raise exception 'coverage_not_found_or_already_ended';
  end if;

  select unit_id into v_actor_unit_id from private.my_position() limit 1;
  if (v_actor_unit_id is not null and (v_unit = v_actor_unit_id or v_covered = v_actor_unit_id))
     or (v_claim_unit_id is not null and (v_unit = v_claim_unit_id or v_covered = v_claim_unit_id)) then
    raise exception 'cannot_change_own_coverage' using errcode = '42501';
  end if;

  update core.org_unit_coverage
     set valid = tstzrange(lower(valid), greatest(lower(valid), clock_timestamp()))
   where id = p_id;

  perform private.emit_event(
    'org.coverage.ended', 'success', 'org_unit_coverage', p_id, v_covered,
    p_reason, '{}'::jsonb);
end;
$$;

CREATE OR REPLACE FUNCTION org_coverage_set(
    p_unit_id uuid,
    p_covered_unit_id uuid,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_actor uuid := nullif(private.claim('sub'), '')::uuid;
  v_actor_unit_id uuid;
  v_claim_unit_id uuid := nullif(private.claim('org_unit_id'), '')::uuid;
  v_now timestamptz;
begin
  perform private.assert_sysadmin();
  perform private.set_change_context(p_reason);

  if v_actor is null then
    raise exception 'actor_required';
  end if;

  select unit_id into v_actor_unit_id from private.my_position() limit 1;
  if (v_actor_unit_id is not null and (p_unit_id = v_actor_unit_id or p_covered_unit_id = v_actor_unit_id))
     or (v_claim_unit_id is not null and (p_unit_id = v_claim_unit_id or p_covered_unit_id = v_claim_unit_id)) then
    raise exception 'cannot_change_own_coverage' using errcode = '42501';
  end if;

  if not exists (select 1 from core.org_unit where id = p_unit_id and active) then
    raise exception 'org_unit_not_found';
  end if;
  if not exists (select 1 from core.org_unit where id = p_covered_unit_id and active) then
    raise exception 'covered_unit_not_found';
  end if;

  -- R2.5: serialise coverage changes for the participating units in deterministic
  -- UUID order before closing the open period and opening a new one.
  perform 1 from core.org_unit where id in (p_unit_id, p_covered_unit_id) order by id for update;

  v_now := clock_timestamp();
  update core.org_unit_coverage
     set valid = tstzrange(lower(valid), greatest(lower(valid), v_now))
   where unit_id = p_unit_id
     and covered_unit_id = p_covered_unit_id
     and upper_inf(valid);

  insert into core.org_unit_coverage (unit_id, covered_unit_id, valid, set_by, reason)
  values (p_unit_id, p_covered_unit_id, tstzrange(v_now, null), v_actor, p_reason)
  returning id into v_id;

  perform private.emit_event(
    'org.coverage.granted', 'success', 'org_unit_coverage', v_id, p_covered_unit_id,
    p_reason, jsonb_build_object('unit_id', p_unit_id, 'covered_unit_id', p_covered_unit_id));

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION org_unit_close(
    p_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_sysadmin() then
    perform private.assert_authority('org.unit.close');
    perform private.assert_in_scope(p_id);
  end if;
  perform private.set_change_context(p_reason);

  if exists (
    select 1 from core.org_unit c
     where c.parent_id = p_id
       and c.active
  ) then
    raise exception 'org_unit_has_active_children' using errcode = '23514';
  end if;

  if exists (
    select 1 from iam.staff_position sp
     where sp.unit_id = p_id
       and sp.valid @> now()
  ) then
    raise exception 'org_unit_has_active_staff' using errcode = '23514';
  end if;

  update core.org_unit
     set active = false,
         valid = case
           when isempty(valid) or lower(valid) >= now() then 'empty'::tstzrange
           else tstzrange(lower(valid), now(), '[)')
         end
   where id = p_id and active;

  if not found then
    raise exception 'org_unit_not_found_or_already_closed';
  end if;

  perform private.emit_event(
    'org.unit.closed', 'success', 'org_unit', p_id, p_id, p_reason, '{}'::jsonb);
end;
$$;

CREATE OR REPLACE FUNCTION org_unit_update(
    p_id uuid,
    p_name text,
    p_parent_id uuid,
    p_region_code text,
    p_function_code text,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_existing core.org_unit;
begin
  if not private.is_sysadmin() then
    perform private.assert_authority('org.unit.create');
    perform private.assert_in_scope(p_id);
    select * into v_existing from core.org_unit where id = p_id;
    if not found then
      raise exception 'org_unit_not_found';
    end if;
    -- Re-parenting, region changes, and function changes alter scope and role
    -- eligibility boundaries: reserved for the sysadmin (ADR-0018).
    if p_parent_id is distinct from v_existing.parent_id then
      raise exception 'parent_change_requires_sysadmin' using errcode = '42501';
    end if;
    if p_region_code is distinct from v_existing.region_code then
      raise exception 'region_change_requires_sysadmin' using errcode = '42501';
    end if;
    if p_function_code is distinct from v_existing.function_code then
      raise exception 'function_change_requires_sysadmin' using errcode = '42501';
    end if;
  end if;
  perform private.set_change_context(p_reason);

  update core.org_unit
     set name = p_name,
         parent_id = p_parent_id,
         region_code = p_region_code,
         function_code = p_function_code
   where id = p_id;

  if not found then
    raise exception 'org_unit_not_found';
  end if;

  perform private.emit_event(
    'org.unit.changed', 'success', 'org_unit', p_id, p_id, p_reason, '{}'::jsonb);
end;
$$;

CREATE OR REPLACE FUNCTION organization_set_responsible_office(
    p_org_id uuid,
    p_responsible_office_unit_id uuid,
    p_reason text DEFAULT 'Updated company responsible office'
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Updated company responsible office');
  v_org party.organization;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_sysadmin') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_not_break_glass('party.organization.responsible_office.set');
  if not private.is_sysadmin() then
    perform private.assert_authority('party.organization.responsible_office.set');
  end if;

  select * into v_org from party.organization where id = p_org_id for update;
  if not found then
    raise exception 'organization_not_found' using errcode = 'P0002';
  end if;

  if not private.is_sysadmin() then
    perform private.assert_in_scope(v_org.responsible_office_unit_id);
    perform private.assert_in_scope(p_responsible_office_unit_id);
  end if;

  if p_responsible_office_unit_id is not null and not exists (
    select 1 from core.org_unit u
     where u.id = p_responsible_office_unit_id
       and u.unit_type in ('station', 'regional_office')
       and u.active is true
  ) then
    raise exception 'responsible_office_must_be_station_or_regional_office' using errcode = '23514';
  end if;

  perform private.set_change_context(v_reason, p_org_id);

  update party.organization
     set responsible_office_unit_id = p_responsible_office_unit_id,
         updated_by = private.uid()
   where id = p_org_id;

  perform private.emit_event(
    'party.organization.responsible_office_changed',
    'success',
    'organization',
    p_org_id,
    p_responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'org_name', v_org.name,
      'previous_office_unit_id', v_org.responsible_office_unit_id,
      'new_office_unit_id', p_responsible_office_unit_id
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION position_proposal_confirm(
    p_id uuid,
    p_job_title_code text,
    p_unit_id uuid,
    p_line_manager_id uuid,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_proposal iam.position_proposal;
  v_title text;
  v_unit uuid;
  v_position_id uuid;
begin
  if private.caller_role() <> 'int_hr' then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  perform private.assert_not_break_glass('hr.position.set');

  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_proposal from iam.position_proposal where id = p_id for update;
  if not found then
    raise exception 'position_proposal_not_found';
  end if;
  if v_proposal.status <> 'pending' then
    raise exception 'position_proposal_already_decided' using errcode = '22023';
  end if;

  -- R6.3: Segregation of Duties - Creator/proposer cannot confirm own proposal, nor can user confirm their own position
  if (v_proposal.proposed_by is not null and v_proposal.proposed_by = private.uid())
     or v_proposal.user_id = private.uid() then
    raise exception 'cannot_confirm_own_proposal' using errcode = '42501';
  end if;

  v_title := coalesce(nullif(btrim(p_job_title_code), ''), v_proposal.job_title_code);
  v_unit := coalesce(p_unit_id, v_proposal.unit_id);
  if v_title is null or v_unit is null then
    raise exception 'position_proposal_incomplete' using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason);
  v_position_id := api.staff_position_set(
    v_proposal.user_id, v_title, v_unit, null, p_line_manager_id, now(), p_reason
  );

  perform private.assert_authority('hr.position.set');
  perform private.set_change_context(p_reason);

  update iam.position_proposal
     set status = 'confirmed',
         decided_at = now(),
         decided_by = private.uid(),
         decision_reason = p_reason,
         staff_position_id = v_position_id,
         job_title_code = v_title,
         unit_id = v_unit
   where id = p_id;

  perform private.emit_event(
    'iam.position.proposal_confirmed', 'success', 'staff_user', v_proposal.user_id, v_unit,
    p_reason, jsonb_build_object('proposal_id', p_id, 'position_id', v_position_id)
  );
  return v_position_id;
end;
$$;

CREATE OR REPLACE FUNCTION position_proposal_reject(
    p_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_proposal iam.position_proposal;
  v_current_unit uuid;
begin
  perform private.assert_authority('hr.position.set');
  perform private.assert_not_break_glass('hr.position.set');

  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_proposal from iam.position_proposal where id = p_id for update;
  if not found then
    raise exception 'position_proposal_not_found';
  end if;
  if v_proposal.status <> 'pending' then
    raise exception 'position_proposal_already_decided' using errcode = '22023';
  end if;
  if v_proposal.user_id = private.uid() then
    raise exception 'cannot_reject_own_proposal' using errcode = '42501';
  end if;
  if v_proposal.unit_id is not null then
    perform private.assert_in_scope(v_proposal.unit_id);
  else
    select sp.unit_id into v_current_unit
      from iam.staff_position sp
     where sp.user_id = v_proposal.user_id
       and sp.valid @> now()
     limit 1;
    if v_current_unit is not null then
      perform private.assert_in_scope(v_current_unit);
    elsif not coalesce((select s.is_global from private.my_scope() s), false) then
      perform private.emit_event(
        'authz.denied.out_of_scope', 'denied', 'position_proposal', p_id, null, null,
        jsonb_build_object('role', private.caller_role(), 'reason', 'global_scope_required'));
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;

  perform private.set_change_context(p_reason);
  update iam.position_proposal
     set status = 'rejected',
         decided_at = now(),
         decided_by = private.uid(),
         decision_reason = p_reason
   where id = p_id;

  perform private.emit_event(
    'iam.position.proposal_rejected', 'success', 'staff_user', v_proposal.user_id, v_proposal.unit_id,
    p_reason, jsonb_build_object('proposal_id', p_id)
  );
end;
$$;

CREATE OR REPLACE FUNCTION role_assignment_grant(
    p_user_id uuid,
    p_db_role text,
    p_scope_type text,
    p_scope_unit_id uuid,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
begin
  perform private.assert_sysadmin();
  if p_user_id = private.uid() then
    raise exception 'cannot_grant_self' using errcode = '42501';
  end if;
  perform private.assert_role_eligible(p_user_id, p_db_role);
  perform private.set_change_context(p_reason);

  -- R2.5 / H6: lock the subject user, requiring an active internal non-break-glass account.
  perform 1 from iam.app_user
   where id = p_user_id
     and status = 'active'
     and kind = 'internal'
     for update;
  if not found then
    raise exception 'internal_active_user_not_found' using errcode = '42501';
  end if;
  if exists (select 1 from iam.break_glass_account b where b.user_id = p_user_id) then
    raise exception 'break_glass_cannot_receive_manual_assignment' using errcode = '42501';
  end if;

  insert into iam.role_assignment
    (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason)
  values
    (p_user_id, 'internal', p_db_role, p_scope_type, p_scope_unit_id, 'manual', private.uid(), p_reason)
  returning id into v_id;

  perform private.emit_event(
    'iam.assignment.granted', 'success', 'app_user', p_user_id, p_scope_unit_id, p_reason,
    jsonb_build_object('db_role', p_db_role, 'scope_type', p_scope_type, 'assignment_id', v_id));
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_certificate_create(
    p_ship_id uuid,
    p_cert_code text,
    p_issue_date date,
    p_issuing_society_code text DEFAULT 'CCS',
    p_status text DEFAULT 'V',
    p_validity_type text DEFAULT 'F',
    p_category text DEFAULT 'IC',
    p_internal_category text DEFAULT 'ST',
    p_expiry_date date DEFAULT NULL,
    p_extended_date date DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_remarks text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_role text := coalesce(private.active_role(), '');
  v_ship fleet.ship;
  v_cert_desc text;
  v_desc text;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_authority('certificate.issue');

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  if v_role <> 'int_sysadmin' and v_ship.responsible_office_unit_id is not null then
    perform private.assert_in_scope(v_ship.responsible_office_unit_id);
  end if;

  select description into v_cert_desc
    from core.certificate_type
   where code = p_cert_code;
  if not found then
    raise exception 'certificate_type_not_found' using errcode = 'P0002';
  end if;

  if p_issue_date is null then
    raise exception 'issue_date_required' using errcode = '22023';
  end if;
  if p_expiry_date is not null and p_expiry_date < p_issue_date then
    raise exception 'invalid_dates: expiry_date must be >= issue_date' using errcode = '22023';
  end if;
  if p_extended_date is not null and p_expiry_date is not null and p_extended_date < p_expiry_date then
    raise exception 'invalid_dates: extended_date must be >= expiry_date' using errcode = '22023';
  end if;

  v_desc := left(coalesce(nullif(btrim(p_description), ''), v_cert_desc), 120);

  perform private.set_change_context('Recorded vessel certificate');

  insert into fleet.certificate (
    ship_id,
    status,
    remarks,
    issuing_society_code,
    cert_code,
    validity_type,
    category,
    internal_category,
    description,
    issue_date,
    expiry_date,
    extended_date,
    created_by,
    updated_by
  ) values (
    p_ship_id,
    coalesce(nullif(btrim(p_status), ''), 'V'),
    nullif(btrim(p_remarks), ''),
    coalesce(nullif(btrim(p_issuing_society_code), ''), 'CCS'),
    p_cert_code,
    coalesce(nullif(btrim(p_validity_type), ''), 'F'),
    coalesce(nullif(btrim(p_category), ''), 'IC'),
    coalesce(nullif(btrim(p_internal_category), ''), 'ST'),
    v_desc,
    p_issue_date,
    p_expiry_date,
    p_extended_date,
    private.uid(),
    private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'fleet.certificate.created',
    'success',
    'certificate',
    v_id,
    v_ship.responsible_office_unit_id,
    null,
    jsonb_build_object(
      'ship_id', p_ship_id,
      'cert_code', p_cert_code,
      'issue_date', p_issue_date,
      'expiry_date', p_expiry_date
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_create(
    p_imo_number text,
    p_name text,
    p_flag_code text DEFAULT 'PA',
    p_type_iacs text DEFAULT 'BC',
    p_type_mms text DEFAULT 'OC',
    p_status text DEFAULT 'in_service',
    p_administration_type text DEFAULT 'C',
    p_classed_by text DEFAULT NULL,
    p_class_status text DEFAULT NULL,
    p_main_class text DEFAULT NULL,
    p_gross_tonnage numeric DEFAULT NULL,
    p_deadweight integer DEFAULT NULL,
    p_build_year integer DEFAULT NULL,
    p_port_of_registry text DEFAULT NULL,
    p_call_sign text DEFAULT NULL,
    p_mmsi_number text DEFAULT NULL,
    p_responsible_mts_unit_id uuid DEFAULT NULL,
    p_parties jsonb DEFAULT '[]',
    p_responsible_office_unit_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_role text := coalesce(private.active_role(), '');
  v_imo text := btrim(coalesce(p_imo_number, ''));
  v_name text := btrim(coalesce(p_name, ''));
  v_flag text := coalesce(nullif(upper(btrim(p_flag_code)), ''), 'PA');
  v_type_iacs text := coalesce(nullif(upper(btrim(p_type_iacs)), ''), 'BC');
  v_type_mms text := coalesce(nullif(upper(btrim(p_type_mms)), ''), 'OC');
  v_status text := coalesce(nullif(lower(btrim(p_status)), ''), 'in_service');
  v_admin_type text := coalesce(nullif(upper(btrim(p_administration_type)), ''), 'C');
  v_classed_by text := nullif(upper(btrim(p_classed_by)), '');
  v_class_status text := nullif(upper(btrim(p_class_status)), '');
  v_main_class text := left(nullif(btrim(p_main_class), ''), 30);
  v_port text := left(nullif(btrim(p_port_of_registry), ''), 50);
  v_call_sign text := left(nullif(upper(btrim(p_call_sign)), ''), 10);
  v_mmsi text := left(nullif(btrim(p_mmsi_number), ''), 10);
  v_parties jsonb := coalesce(p_parties, '[]'::jsonb);
  v_party jsonb;
  v_party_org_text text;
  v_party_org_id uuid;
  v_party_role text;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_authority('fleet.ship.create');

  if v_name = '' then
    raise exception 'ship_name_required' using errcode = '22023';
  end if;
  if v_imo !~ '^[0-9]{7}$' then
    raise exception 'invalid_imo_number' using errcode = '22023';
  end if;
  if exists (select 1 from fleet.ship where imo_number = v_imo) then
    raise exception 'imo_number_already_exists' using errcode = '23505';
  end if;

  if not exists (select 1 from core.flag where code = v_flag and is_active is true) then
    raise exception 'flag_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.vessel_type_iacs where code = v_type_iacs) then
    raise exception 'vessel_type_iacs_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.vessel_type_mms where code = v_type_mms) then
    raise exception 'vessel_type_mms_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.ship_status where code = v_status) then
    raise exception 'ship_status_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.administration_type where code = v_admin_type) then
    raise exception 'administration_type_not_found' using errcode = 'P0002';
  end if;

  if v_classed_by is not null and not exists (select 1 from core.classification_society where code = v_classed_by) then
    raise exception 'classification_society_not_found' using errcode = 'P0002';
  end if;
  if v_class_status is not null and not exists (select 1 from core.class_status where code = v_class_status) then
    raise exception 'class_status_not_found' using errcode = 'P0002';
  end if;

  if p_gross_tonnage is not null and p_gross_tonnage <= 0 then
    raise exception 'invalid_gross_tonnage' using errcode = '22023';
  end if;
  if p_deadweight is not null and p_deadweight <= 0 then
    raise exception 'invalid_deadweight' using errcode = '22023';
  end if;
  if p_build_year is not null and (p_build_year < 1900 or p_build_year > 2100) then
    raise exception 'invalid_build_year' using errcode = '22023';
  end if;

  if p_responsible_mts_unit_id is not null
     and not exists (select 1 from core.org_unit where id = p_responsible_mts_unit_id and active is true) then
    raise exception 'org_unit_not_found' using errcode = 'P0002';
  end if;
  if p_responsible_office_unit_id is not null
     and not exists (
       select 1 from core.org_unit
        where id = p_responsible_office_unit_id
          and unit_type in ('station', 'regional_office')
          and active is true
     ) then
    raise exception 'responsible_office_must_be_station_or_regional_office' using errcode = '23514';
  end if;
  if v_role <> 'int_sysadmin' and p_responsible_office_unit_id is not null then
    perform private.assert_in_scope(p_responsible_office_unit_id);
  end if;

  if jsonb_typeof(v_parties) <> 'array' then
    raise exception 'invalid_parties_payload' using errcode = '22023';
  end if;

  perform private.set_change_context('Registered vessel in fleet database');

  insert into fleet.ship (
    imo_number,
    name,
    flag_code,
    type_iacs,
    type_mms,
    status,
    administration_type,
    classed_by,
    class_status,
    main_class,
    gross_tonnage,
    deadweight,
    build_year,
    port_of_registry,
    call_sign,
    mmsi_number,
    responsible_mts_unit_id,
    responsible_office_unit_id,
    created_by,
    updated_by
  ) values (
    v_imo,
    v_name,
    v_flag,
    v_type_iacs,
    v_type_mms,
    v_status,
    v_admin_type,
    v_classed_by,
    v_class_status,
    v_main_class,
    p_gross_tonnage,
    p_deadweight,
    p_build_year,
    v_port,
    v_call_sign,
    v_mmsi,
    p_responsible_mts_unit_id,
    p_responsible_office_unit_id,
    private.uid(),
    private.uid()
  ) returning id into v_id;

  for v_party in select value from jsonb_array_elements(v_parties) loop
    if jsonb_typeof(v_party) <> 'object' then
      raise exception 'invalid_parties_payload' using errcode = '22023';
    end if;

    v_party_org_text := nullif(btrim(coalesce(v_party ->> 'org_id', '')), '');
    if v_party_org_text is null
       or v_party_org_text !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;
    v_party_org_id := v_party_org_text::uuid;

    if not exists (select 1 from party.organization where id = v_party_org_id and status = 'active') then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;

    v_party_role := coalesce(nullif(lower(btrim(v_party ->> 'party_role')), ''), 'registered_owner');
    if v_party_role not in (
      'registered_owner',
      'bareboat_charterer',
      'doc_company',
      'ism_manager',
      'isps_operator',
      'commercial_operator',
      'builder',
      'agent',
      'mlc_owner'
    ) then
      raise exception 'invalid_party_role' using errcode = '22023';
    end if;

    if exists (
      select 1 from fleet.ship_party
       where ship_id = v_id
         and org_id = v_party_org_id
         and party_role = v_party_role
    ) then
      raise exception 'duplicate_ship_party' using errcode = '23505';
    end if;

    insert into fleet.ship_party (
      ship_id,
      org_id,
      party_role,
      created_by,
      updated_by
    ) values (
      v_id,
      v_party_org_id,
      v_party_role,
      private.uid(),
      private.uid()
    );
  end loop;

  perform private.emit_event(
    'fleet.ship.registered',
    'success',
    'ship',
    v_id,
    coalesce(p_responsible_office_unit_id, p_responsible_mts_unit_id),
    null,
    jsonb_build_object(
      'imo_number', v_imo,
      'name', v_name,
      'flag_code', v_flag,
      'type_iacs', v_type_iacs,
      'responsible_office_unit_id', p_responsible_office_unit_id,
      'party_count', jsonb_array_length(v_parties)
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_set_responsible_office(
    p_ship_id uuid,
    p_responsible_office_unit_id uuid,
    p_reason text DEFAULT 'Updated vessel responsible office'
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Updated vessel responsible office');
  v_ship fleet.ship;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_authority('fleet.ship.responsible_office.set');

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if v_role <> 'int_sysadmin' and v_ship.responsible_office_unit_id is not null then
    perform private.assert_in_scope(v_ship.responsible_office_unit_id);
  end if;

  if p_responsible_office_unit_id is not null and not exists (
    select 1 from core.org_unit u
     where u.id = p_responsible_office_unit_id
       and u.unit_type in ('station', 'regional_office')
       and u.active is true
  ) then
    raise exception 'responsible_office_must_be_station_or_regional_office' using errcode = '23514';
  end if;

  if v_role <> 'int_sysadmin' and p_responsible_office_unit_id is not null then
    perform private.assert_in_scope(p_responsible_office_unit_id);
  end if;

  perform private.set_change_context(v_reason);

  update fleet.ship
     set responsible_office_unit_id = p_responsible_office_unit_id,
         updated_by = private.uid()
   where id = p_ship_id;

  perform private.emit_event(
    'fleet.ship.responsible_office_changed',
    'success',
    'ship',
    p_ship_id,
    coalesce(p_responsible_office_unit_id, v_ship.responsible_office_unit_id),
    v_reason,
    jsonb_build_object(
      'imo_number', v_ship.imo_number,
      'previous_office_unit_id', v_ship.responsible_office_unit_id,
      'new_office_unit_id', p_responsible_office_unit_id
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION ship_survey_audit_create(
    p_ship_id uuid,
    p_last_held_date date,
    p_place_held text,
    p_certificate_id uuid DEFAULT NULL,
    p_survey_catalog_id integer DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_next_due_date date DEFAULT NULL,
    p_range_from_date date DEFAULT NULL,
    p_range_to_date date DEFAULT NULL,
    p_postponement_date date DEFAULT NULL,
    p_schedule_status text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_role text := coalesce(private.active_role(), '');
  v_ship fleet.ship;
  v_cert_type_code varchar(10);
  v_catalog_name text;
  v_desc text;
  v_place text := left(nullif(btrim(p_place_held), ''), 50);
  v_status text := nullif(btrim(p_schedule_status), '');
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_authority('fleet.survey_audit.create');

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  if v_role <> 'int_sysadmin' and v_ship.responsible_office_unit_id is not null then
    perform private.assert_in_scope(v_ship.responsible_office_unit_id);
  end if;

  if p_last_held_date is null then
    raise exception 'last_held_date_required' using errcode = '22023';
  end if;
  if v_place is null then
    raise exception 'place_held_required' using errcode = '22023';
  end if;
  if p_range_from_date is not null and p_range_to_date is not null and p_range_to_date < p_range_from_date then
    raise exception 'invalid_window_range: range_to_date must be >= range_from_date' using errcode = '22023';
  end if;

  if p_certificate_id is not null then
    select cert_code into v_cert_type_code
      from fleet.certificate
     where id = p_certificate_id and ship_id = p_ship_id;
    if not found then
      raise exception 'certificate_not_found' using errcode = 'P0002';
    end if;
  end if;

  if p_survey_catalog_id is not null then
    select name into v_catalog_name
      from core.survey_audit_catalog
     where id = p_survey_catalog_id;
    if not found then
      raise exception 'survey_catalog_not_found' using errcode = 'P0002';
    end if;
  end if;

  v_desc := left(coalesce(nullif(btrim(p_description), ''), v_catalog_name), 120);
  if v_desc is null then
    raise exception 'description_required' using errcode = '22023';
  end if;

  if v_status is null then
    if p_postponement_date is not null and current_date <= p_postponement_date and p_next_due_date is not null and current_date > p_next_due_date then
      v_status := 'PP';
    elsif coalesce(p_postponement_date, p_range_to_date, p_next_due_date) is not null
          and current_date > coalesce(p_postponement_date, p_range_to_date, p_next_due_date) then
      v_status := 'O';
    elsif (p_range_from_date is not null and current_date >= p_range_from_date)
          or (p_next_due_date is not null and current_date >= p_next_due_date) then
      v_status := 'D';
    else
      v_status := 'B';
    end if;
  end if;

  perform private.set_change_context('Recorded vessel survey or audit schedule');

  insert into fleet.survey_audit (
    ship_id,
    certificate_type_code,
    certificate_id,
    survey_catalog_id,
    description,
    last_held_date,
    place_held,
    next_due_date,
    postponement_date,
    schedule_status,
    range_from_date,
    range_to_date,
    created_by,
    updated_by
  ) values (
    p_ship_id,
    v_cert_type_code,
    p_certificate_id,
    p_survey_catalog_id,
    v_desc,
    p_last_held_date,
    v_place,
    p_next_due_date,
    p_postponement_date,
    v_status,
    p_range_from_date,
    p_range_to_date,
    private.uid(),
    private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'fleet.survey_audit.created',
    'success',
    'survey_audit',
    v_id,
    v_ship.responsible_office_unit_id,
    null,
    jsonb_build_object(
      'ship_id', p_ship_id,
      'certificate_id', p_certificate_id,
      'survey_catalog_id', p_survey_catalog_id,
      'schedule_status', v_status,
      'next_due_date', p_next_due_date
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION staff_position_set(
    p_user_id uuid,
    p_job_title_code text,
    p_unit_id uuid,
    p_family_override text,
    p_line_manager_id uuid,
    p_valid_from timestamptz,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user iam.app_user;
  v_unit core.org_unit;
  v_unit_type core.org_unit_type;
  v_title iam.job_title;
  v_family text;
  v_position_id uuid;
  v_old_position_id uuid;
  v_old_title text;
  v_old_unit uuid;
  v_old_lower timestamptz;
  v_valid_from timestamptz;
begin
  perform private.assert_authority('hr.position.set');
  perform private.assert_not_break_glass('hr.position.set');
  perform private.assert_in_scope(p_unit_id);
  if p_user_id = private.uid() then
    raise exception 'cannot_set_own_position' using errcode = '42501';
  end if;
  if p_line_manager_id is not null then
    if p_line_manager_id = p_user_id then
      raise exception 'cannot_manage_self' using errcode = '22023';
    end if;
    if not exists (
      select 1 from iam.app_user m
       where m.id = p_line_manager_id
         and m.kind = 'internal'
         and m.status = 'active'
    ) then
      raise exception 'invalid_line_manager' using errcode = '22023';
    end if;
  end if;
  perform private.set_change_context(p_reason);

  v_valid_from := coalesce(p_valid_from, now());

  select * into v_user from iam.app_user where id = p_user_id and kind = 'internal' and status <> 'deactivated' for update;
  if not found then
    raise exception 'internal_user_not_found';
  end if;
  if exists (select 1 from iam.break_glass_account b where b.user_id = p_user_id) then
    raise exception 'break_glass_cannot_hold_position' using errcode = '42501';
  end if;
  select * into v_unit from core.org_unit where id = p_unit_id and active;
  if not found then
    raise exception 'org_unit_not_found';
  end if;
  select * into v_unit_type from core.org_unit_type where code = v_unit.unit_type;
  select * into v_title from iam.job_title where code = p_job_title_code and active;
  if not found then
    raise exception 'job_title_not_found';
  end if;

  v_family := coalesce(p_family_override, v_title.job_family, v_unit_type.default_family);
  if v_family is null then
    raise exception 'job_family_required' using errcode = '22023';
  end if;

  select p.id, p.job_title_code, p.unit_id, lower(p.valid)
    into v_old_position_id, v_old_title, v_old_unit, v_old_lower
    from iam.staff_position p
   where p.user_id = p_user_id
     and not isempty(p.valid)
     and (p.valid @> v_valid_from or upper_inf(p.valid))
   order by lower(p.valid) desc
   limit 1
   for update;

  if v_old_unit is not null then
    perform private.assert_in_scope(v_old_unit);
  end if;

  if v_old_position_id is not null and v_valid_from < v_old_lower then
    raise exception 'valid_from_precedes_current_position' using errcode = '22023';
  end if;

  if v_valid_from > now() then
    update iam.role_assignment
       set revoked_at = now(), revoked_by = private.uid(), revoke_reason = p_reason
     where user_id = p_user_id
       and source = 'position'
       and revoked_at is null
       and lower(valid) >= v_valid_from;

    update iam.role_assignment
       set valid = tstzrange(lower(valid), v_valid_from)
     where user_id = p_user_id
       and source = 'position'
       and revoked_at is null
       and lower(valid) < v_valid_from
       and (upper_inf(valid) or upper(valid) > v_valid_from);
  else
    update iam.role_assignment
       set revoked_at = now(), revoked_by = private.uid(), revoke_reason = p_reason
     where user_id = p_user_id
       and source = 'position'
       and revoked_at is null;
  end if;

  if v_old_position_id is not null and v_old_lower = v_valid_from then
    update iam.staff_position
       set job_title_code = p_job_title_code,
           job_family = v_family,
           unit_id = p_unit_id,
           line_manager_id = p_line_manager_id,
           valid = tstzrange(v_valid_from, null),
           set_by = private.uid(),
           reason = p_reason
     where id = v_old_position_id
    returning id into v_position_id;
  else
    if v_old_position_id is not null then
      update iam.staff_position
         set valid = tstzrange(lower(valid), v_valid_from)
       where id = v_old_position_id;
    end if;

    insert into iam.staff_position
      (user_id, user_kind, job_title_code, job_family, unit_id, line_manager_id, valid, set_by, reason)
    values
      (p_user_id, 'internal', p_job_title_code, v_family, p_unit_id, p_line_manager_id,
       tstzrange(v_valid_from, null), private.uid(), p_reason)
    returning id into v_position_id;
  end if;

  insert into iam.role_assignment
    (user_id, user_kind, db_role, scope_type, scope_unit_id, source, position_id, valid, granted_by, grant_reason)
  select p_user_id, 'internal', x.db_role,
         case when x.scope_unit_id is null then 'global' else 'unit' end,
         x.scope_unit_id, 'position', v_position_id, tstzrange(v_valid_from, null),
         private.uid(), p_reason
    from (
      select r.db_role,
             case r.scope_target
               when 'own_unit' then
                 case when v_unit.unit_type in ('head_office', 'ho_department') then null else v_unit.id end
               when 'parent_unit' then v_unit.parent_id
               else null
             end as scope_unit_id
        from iam.default_role_rule r
       where (r.unit_type is null or r.unit_type = v_unit.unit_type)
         and (r.unit_function is null or r.unit_function = v_unit.function_code)
         and (r.job_family is null or r.job_family = v_family)
         and v_title.grade between r.min_grade and r.max_grade
    ) x
   where not exists (
     select 1 from iam.role_assignment a
      where a.user_id = p_user_id
        and a.db_role = x.db_role
        and a.scope_unit_id is not distinct from x.scope_unit_id
        and a.revoked_at is null
        and a.valid && tstzrange(v_valid_from, null)
   );

  perform private.emit_event(
    'iam.position.changed', 'success', 'app_user', p_user_id, p_unit_id, p_reason,
    jsonb_build_object(
      'old_title', v_old_title, 'old_unit_id', v_old_unit,
      'new_title', p_job_title_code, 'new_unit_id', p_unit_id,
      'family', v_family, 'grade', v_title.grade));

  return v_position_id;
end;
$$;

CREATE OR REPLACE FUNCTION staff_qualification_grant(
    p_user_id uuid,
    p_qualification_code text,
    p_valid_from timestamptz DEFAULT now(),
    p_valid_until timestamptz DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_valid_from timestamptz := coalesce(p_valid_from, now());
  v_valid tstzrange;
  v_role text := private.caller_role();
  v_target_unit uuid;
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.grant');

  if p_user_id = private.uid() then
    raise exception 'cannot_grant_self' using errcode = '42501';
  end if;

  if not exists (select 1 from iam.app_user where id = p_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = p_user_id
     and sp.valid @> now()
   limit 1;
  perform private.assert_in_scope(v_target_unit);

  if not exists (select 1 from qual.qualification where code = p_qualification_code) then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if p_valid_until is not null and p_valid_until <= v_valid_from then
    raise exception 'invalid_valid_range' using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_reason));

  v_valid := tstzrange(v_valid_from, p_valid_until);

  insert into qual.staff_qualification (
    user_id, qualification_code, valid, granted_by, grant_reason
  ) values (
    p_user_id, p_qualification_code, v_valid, private.uid(), trim(p_reason)
  ) returning id into v_id;

  perform private.emit_event(
    'qual.qualification.granted', 'success', 'staff_qualification', v_id, v_target_unit, trim(p_reason),
    jsonb_build_object(
      'user_id', p_user_id,
      'qualification_code', p_qualification_code,
      'valid_from', v_valid_from,
      'valid_until', p_valid_until
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION staff_qualification_revoke(
    p_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sq record;
  v_role text := private.caller_role();
  v_target_unit uuid;
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.revoke');

  select * into v_sq
    from qual.staff_qualification
   where id = p_id
     for update;

  if not found then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if v_sq.revoked_at is not null then
    raise exception 'already_revoked' using errcode = '22023';
  end if;

  if v_sq.user_id = private.uid() then
    raise exception 'cannot_revoke_self' using errcode = '42501';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_sq.user_id
     and sp.valid @> now()
   limit 1;
  perform private.assert_in_scope(v_target_unit);

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_reason));

  update qual.staff_qualification
     set revoked_at = now(),
         revoked_by = private.uid(),
         revoke_reason = trim(p_reason),
         valid = case
           when isempty(valid) or lower(valid) >= now() then 'empty'::tstzrange
           else tstzrange(lower(valid), now(), '[)')
         end
   where id = p_id;

  perform private.emit_event(
    'qual.qualification.revoked', 'success', 'staff_qualification', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object(
      'user_id', v_sq.user_id,
      'qualification_code', v_sq.qualification_code,
      'revoked_at', now()
    )
  );
end;
$$;

DROP FUNCTION IF EXISTS upload_claim_for_finalize(uuid, text, uuid, text, text);

CREATE OR REPLACE FUNCTION upload_claim_for_finalize(
    p_upload_id uuid,
    p_entity_type text,
    p_entity_id uuid,
    p_doc_type text,
    p_quarantine_path text
)
RETURNS TABLE(id uuid, entity_type text, entity_id uuid, doc_type text, file_name text, quarantine_path text, upload_state text, created_by uuid, sha256 text, byte_size bigint)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if private.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;

  return query
  update core.upload u
     set upload_state = 'finalizing',
         finalize_lease_expires_at = now() + interval '15 minutes',
         updated_at = clock_timestamp(),
         updated_by = private.uid()
   where u.id = p_upload_id
     and u.upload_state = 'uploaded'
     and u.expires_at > clock_timestamp()
     and (u.created_by = private.uid() or private.active_role() = 'int_sysadmin')
     and u.entity_type = p_entity_type
     and u.entity_id = p_entity_id
     and u.doc_type = p_doc_type
     and u.quarantine_path = p_quarantine_path
   returning u.id, u.entity_type, u.entity_id, u.doc_type, u.file_name,
             u.quarantine_path, u.upload_state, u.created_by,
             encode(u.sha256, 'hex'), u.byte_size;
end;
$$;

CREATE OR REPLACE FUNCTION upload_enqueue_scan(
    p_version_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_version core.document_version;
  v_doc core.document;
  v_req survey.survey_request;
  v_role text := coalesce(private.active_role(), '');
  v_job_id uuid;
begin
  if private.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;
  if v_role in ('', 'int_viewer', 'int_compliance') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_version from core.document_version where id = p_version_id for update;
  if not found then
    raise exception 'version_not_found' using errcode = 'P0002';
  end if;

  if not (v_version.storage_path like 'quarantine/%') then
    raise exception 'invalid_state: document version is not in quarantine' using errcode = '22023';
  end if;
  if v_version.scan_status not in ('pending', 'error') then
    raise exception 'invalid_state: scan_status % cannot be enqueued', v_version.scan_status using errcode = '22023';
  end if;

  select * into v_doc from core.document where id = v_version.document_id;
  if not found then
    raise exception 'document_not_found' using errcode = 'P0002';
  end if;

  if v_doc.entity_type = 'survey_request' then
    select * into v_req from survey.survey_request where id = v_doc.entity_id;
    if not found then
      raise exception 'survey_request_not_found' using errcode = 'P0002';
    end if;
    if v_role = 'ext_user' then
      if not (v_req.org_id = any (private.my_writable_org_ids())) then
        raise exception 'unauthorized' using errcode = '42501';
      end if;
    elsif v_role <> 'int_sysadmin' then
      perform private.assert_in_scope(v_req.office_unit_id);
    end if;
  else
    raise exception 'unsupported_entity_type: %', v_doc.entity_type using errcode = '22023';
  end if;

  select o.id into v_job_id
    from core.outbox o
   where o.kind = 'malware_scan'
     and o.status in ('pending', 'processing')
     and o.payload ->> 'versionId' = p_version_id::text
   limit 1;
  if found then
    return v_job_id;
  end if;

  insert into core.outbox (kind, payload, status, enqueued_by)
  values (
    'malware_scan',
    jsonb_build_object('versionId', p_version_id),
    'pending',
    private.uid()
  ) returning id into v_job_id;

  return v_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION upload_mark_pending_scan(
    p_upload_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_rows integer;
begin
  if private.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;

  update core.upload
     set upload_state = 'pending_scan',
         scanner_engine = 'pending',
         finalize_lease_expires_at = null,
         updated_at = clock_timestamp(),
         updated_by = private.uid()
   where id = p_upload_id
     and upload_state = 'finalizing'
     and (created_by = private.uid() or private.active_role() = 'int_sysadmin');

  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception 'upload_not_found_or_invalid_state' using errcode = '42501';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION upload_prepare(
    p_upload_id uuid,
    p_entity_type text,
    p_entity_id uuid,
    p_doc_type text,
    p_file_name text,
    p_quarantine_path text,
    p_expires_at timestamptz
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  perform private.upload_prepare(
    p_upload_id, p_entity_type, p_entity_id, p_doc_type,
    p_file_name, p_quarantine_path, least(p_expires_at, now() + interval '1 hour'), private.uid()
  );
end;
$$;

CREATE OR REPLACE FUNCTION upload_release_finalize_claim(
    p_upload_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if private.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;

  update core.upload
     set upload_state = 'uploaded',
         finalize_lease_expires_at = null,
         updated_at = clock_timestamp(),
         updated_by = private.uid()
   where id = p_upload_id
     and upload_state = 'finalizing'
     and (created_by = private.uid() or private.active_role() = 'int_sysadmin');
end;
$$;

CREATE OR REPLACE FUNCTION user_reactivate(
    p_user_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user iam.app_user;
begin
  if private.is_sysadmin() then
    null;
  else
    perform private.assert_authority('iam.external_user.create');
  end if;

  perform private.set_change_context(p_reason);

  select * into v_user from iam.app_user where id = p_user_id for update;
  if not found then
    raise exception 'user_not_found';
  end if;
  if v_user.kind = 'service' then
    raise exception 'cannot_reactivate_service' using errcode = '42501';
  end if;
  if not private.is_sysadmin() then
    if v_user.kind <> 'external' then
      raise exception 'external_user_required' using errcode = '42501';
    end if;
    if not (
      coalesce((select s.is_global from private.my_scope() s), false)
      or v_user.created_by = private.uid()
      or exists (
        select 1
          from iam.org_membership m
          join party.organization o on o.id = m.org_id
         where m.user_id = v_user.id
           and m.revoked_at is null
           and m.valid @> now()
           and (
             o.responsible_office_unit_id = any (private.my_units())
             or o.responsible_office_unit_id = any (private.my_offices())
           )
      )
    ) then
      perform private.emit_event(
        'authz.denied.out_of_scope', 'denied', 'app_user', p_user_id, null, null,
        jsonb_build_object('role', private.caller_role()));
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;
  if v_user.status = 'active' then
    raise exception 'user_already_active';
  end if;
  if v_user.status = 'deactivated' then
    raise exception 'user_deactivated';
  end if;

  update iam.app_user
     set status = 'active'
   where id = p_user_id;

  perform private.emit_event(
    'auth.user.reactivated', 'success', 'app_user', p_user_id, null, p_reason,
    jsonb_build_object('user_id', p_user_id, 'email', v_user.email, 'kind', v_user.kind)
  );
end;
$$;

CREATE OR REPLACE FUNCTION user_suspend(
    p_user_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user iam.app_user;
begin
  if private.is_sysadmin() then
    null;
  else
    perform private.assert_authority('iam.external_user.create');
  end if;

  perform private.set_change_context(p_reason);

  select * into v_user from iam.app_user where id = p_user_id for update;
  if not found then
    raise exception 'user_not_found';
  end if;
  if v_user.kind = 'service' or p_user_id = private.uid() then
    raise exception 'cannot_suspend_self_or_service' using errcode = '42501';
  end if;
  if not private.is_sysadmin() then
    if v_user.kind <> 'external' then
      raise exception 'external_user_required' using errcode = '42501';
    end if;
    if not (
      coalesce((select s.is_global from private.my_scope() s), false)
      or v_user.created_by = private.uid()
      or exists (
        select 1
          from iam.org_membership m
          join party.organization o on o.id = m.org_id
         where m.user_id = v_user.id
           and m.revoked_at is null
           and m.valid @> now()
           and (
             o.responsible_office_unit_id = any (private.my_units())
             or o.responsible_office_unit_id = any (private.my_offices())
           )
      )
    ) then
      perform private.emit_event(
        'authz.denied.out_of_scope', 'denied', 'app_user', p_user_id, null, null,
        jsonb_build_object('role', private.caller_role()));
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;
  if v_user.status = 'suspended' then
    raise exception 'user_already_suspended';
  end if;
  if v_user.status = 'deactivated' then
    raise exception 'user_deactivated';
  end if;

  update iam.app_user
     set status = 'suspended'
   where id = p_user_id;

  perform private.emit_event(
    'auth.user.suspended', 'success', 'app_user', p_user_id, null, p_reason,
    jsonb_build_object('user_id', p_user_id, 'email', v_user.email, 'kind', v_user.kind)
  );
end;
$$;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION emergency_revoke_assignment(p_assignment_id uuid, p_reason text, p_operator text) TO mms_emergency;

GRANT EXECUTE ON FUNCTION emergency_revoke_sessions(p_user_id uuid, p_reason text, p_operator text) TO mms_emergency;

GRANT EXECUTE ON FUNCTION emergency_suspend_user(p_user_id uuid, p_reason text, p_operator text) TO mms_emergency;
