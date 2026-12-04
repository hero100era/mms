-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE TABLE IF NOT EXISTS approved_scanner_engine (
    engine text,
    description text NOT NULL,
    production boolean DEFAULT true NOT NULL,
    CONSTRAINT approved_scanner_engine_pkey PRIMARY KEY (engine),
    CONSTRAINT approved_scanner_engine_engine_ck CHECK (btrim(engine) <> ''::text)
);

ALTER TABLE approved_scanner_engine ENABLE ROW LEVEL SECURITY;

CREATE POLICY approved_scanner_engine_read ON approved_scanner_engine FOR SELECT TO int_compliance, int_sysadmin, worker USING (true);

CREATE OR REPLACE FUNCTION app_user_revoke_sessions()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if new.status in ('suspended', 'deactivated')
     and new.status is distinct from old.status then
    update iam.session
       set revoked_at = now(),
           revoke_reason = 'user_' || new.status
     where user_id = new.id
       and revoked_at is null;
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION audit_no_truncate()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  raise exception '%.% cannot be truncated', tg_table_schema, tg_table_name;
end;
$$;

CREATE OR REPLACE FUNCTION audit_redact(
    p_schema text,
    p_table text,
    p_row jsonb
)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when p_row is null then null
    else coalesce(
      (select jsonb_object_agg(e.key,
         case when x.mode = 'mask' then to_jsonb('***'::text) else e.value end)
       from jsonb_each(p_row) as e(key, value)
       left join audit_trail.excluded_column x
         on x.schema_name = p_schema
        and x.table_name = p_table
        and x.column_name = e.key
       where x.mode is distinct from 'omit'),
      '{}'::jsonb)
  end;
$$;

CREATE OR REPLACE FUNCTION caller_role()
RETURNS text
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
declare
  v_role text := nullif(current_setting('role', true), '');
  v_current text := current_user::text;
begin
  -- Inside a SECURITY DEFINER function PostgreSQL switches the execution
  -- context to the definer, so `current_user` alone only ever names mms_owner.
  -- The caller survives in two other places, and each covers a different path:
  --   * the `role` GUC is set by SET ROLE / SET LOCAL ROLE, which is how
  --     PostgREST switches from authenticator to a capability role;
  --   * `session_user` still names the original login role when the connection
  --     itself was opened with SET SESSION AUTHORIZATION (the outbox worker),
  --     because the definer switch only replaces the current user.
  -- Order matters: the GUC wins because an in-function role switch is the more
  -- specific statement of intent. `current_user` is the last resort for the owner.
  if v_role is not null and v_role <> 'none' then
    return v_role;
  end if;
  if session_user::text <> v_current then
    return session_user::text;
  end if;
  return v_current;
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

CREATE OR REPLACE FUNCTION change_log_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if tg_op = 'DELETE'
     and current_setting('mms.retention_purge_allowed', true) = 'true'
     and private.caller_role() in ('audit_sealer', 'worker', 'int_sysadmin', 'mms_owner', 'migrator', 'postgres') then
    if exists (
      select 1 from audit_trail.seal s
       where old.tx_id >= s.from_xid and old.tx_id < s.to_xid
    ) then
      return old;
    end if;
  end if;
  raise exception 'audit_trail.change_log is append-only';
end;
$$;

CREATE OR REPLACE FUNCTION claims()
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb;
$$;

CREATE OR REPLACE FUNCTION claim(
    p_claim text
)
RETURNS text
LANGUAGE sql
STABLE
AS $$
  select nullif(private.claims() ->> p_claim, '');
$$;

CREATE OR REPLACE FUNCTION active_role()
RETURNS text
LANGUAGE sql
STABLE
AS $$
  select private.claim('role');
$$;

CREATE OR REPLACE FUNCTION crypto_shred_key_guard()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if tg_op = 'DELETE' then
    raise exception 'audit_trail.crypto_shred_key records cannot be deleted';
  end if;
  if tg_op = 'UPDATE' then
    if old.key_status = 'shredded' then
      raise exception 'shredded keys cannot be modified or restored';
    end if;
    if new.subject_id <> old.subject_id then
      raise exception 'subject_id is immutable';
    end if;
    if old.key_status = 'active' and new.key_status not in ('active', 'shredded') then
      raise exception 'crypto_shred_key status can only transition to shredded';
    end if;
    if new.key_status = 'shredded' and new.encrypted_key not like 'SHREDDED_ZEROIZED_%' then
      raise exception 'shredded key material must be zeroized';
    end if;
    return new;
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION enqueue_security_alert(
    p_alert_type text,
    p_severity text,
    p_source text,
    p_message text,
    p_details jsonb DEFAULT '{}'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job_id uuid;
begin
  insert into core.outbox (kind, payload, status)
  values (
    'security_alert',
    jsonb_build_object(
      'alert_type', p_alert_type,
      'severity', p_severity,
      'source', p_source,
      'message', p_message,
      'details', coalesce(p_details, '{}'::jsonb)
    ),
    'pending'
  )
  returning id into v_job_id;

  return v_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION event_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if tg_op = 'DELETE'
     and current_setting('mms.retention_purge_allowed', true) = 'true'
     and private.caller_role() in ('audit_sealer', 'worker', 'int_sysadmin', 'mms_owner', 'migrator', 'postgres') then
    if exists (
      select 1 from audit_trail.seal s
       where old.tx_id >= s.from_xid and old.tx_id < s.to_xid
    ) then
      return old;
    end if;
  end if;
  raise exception 'audit_trail.event is append-only';
end;
$$;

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

CREATE OR REPLACE FUNCTION is_approved_scanner(
    p_engine text
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select exists (
    select 1
      from private.approved_scanner_engine e
     where e.engine = p_engine
       and e.production = true
  );
$$;

CREATE OR REPLACE FUNCTION enforce_upload_approved_scanner()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if new.upload_state in ('clean', 'infected')
     and (tg_op = 'INSERT'
          or old.upload_state is distinct from new.upload_state
          or old.scanner_engine is distinct from new.scanner_engine) then
    if new.scanner_engine is null or not private.is_approved_scanner(new.scanner_engine) then
      raise exception 'unapproved_scanner_engine: %', coalesce(new.scanner_engine, '<null>')
        using errcode = '22023';
    end if;
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION is_emergency()
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  select private.caller_role() = 'mms_emergency';
$$;

CREATE OR REPLACE FUNCTION is_internal_caller()
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  select coalesce(private.active_role(), '') in (
    'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
    'int_manager', 'int_compliance', 'int_hr', 'int_finance', 'int_sysadmin'
  );
$$;

CREATE OR REPLACE FUNCTION is_sysadmin()
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  select private.caller_role() = 'int_sysadmin';
$$;

CREATE OR REPLACE FUNCTION is_worker()
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  select private.caller_role() = 'worker';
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

CREATE OR REPLACE FUNCTION get_quarantine_scan_target(
    p_version_id uuid
)
RETURNS TABLE(version_id uuid, document_id uuid, entity_type text, entity_id uuid, file_name text, mime_type text, byte_size bigint, sha256 text, storage_path text, scan_status text, threat_name text, created_at timestamptz, scan_lease_expires_at timestamptz, scan_attempts integer)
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
  select
    v.id as version_id,
    v.document_id,
    d.entity_type,
    d.entity_id,
    v.file_name,
    v.mime_type,
    v.byte_size,
    encode(v.sha256, 'hex') as sha256,
    v.storage_path,
    v.scan_status,
    v.threat_name,
    v.created_at,
    v.scan_lease_expires_at,
    v.scan_attempts
  from core.document_version v
  join core.document d on d.id = v.document_id
  where v.id = p_version_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_begin(
    p_job_id uuid,
    p_lease_seconds integer DEFAULT 60,
    p_worker_id text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job core.outbox;
  v_worker_id uuid;
  v_worker_name text;
  v_worker_tag text;
begin
  if not private.is_worker() then
    raise exception 'worker_role_required' using errcode = '42501';
  end if;

  select id, display_name into v_worker_id, v_worker_name
    from iam.app_user
   where kind = 'service' and service_name = 'worker' and status = 'active';

  if v_worker_id is null then
    insert into iam.app_user (id, kind, display_name, service_name, status)
    values ('00000000-0000-0000-0000-000000000001', 'service', 'Outbox Worker', 'worker', 'active')
    on conflict (service_name) do update set status = 'active'
    returning id, display_name into v_worker_id, v_worker_name;
  end if;

  select * into v_job
    from core.outbox
   where id = p_job_id
     for update;

  if not found then
    raise exception 'job_not_found';
  end if;

  if v_job.status <> 'pending'
     and not (v_job.status = 'processing' and v_job.lease_expires_at < now() and v_job.attempts < v_job.max_attempts) then
    raise exception 'job_not_pending' using errcode = '55P03';
  end if;

  v_worker_tag := coalesce(p_worker_id, v_worker_id::text);

  perform set_config('request.jwt.claims',
    jsonb_build_object(
      'sub', v_worker_id::text,
      'name', coalesce(v_worker_name, 'worker'),
      'role', 'worker',
      'src', 'job'
    )::text, true);

  if v_job.enqueued_by is not null then
    perform set_config('mms.initiated_by', v_job.enqueued_by::text, true);
  else
    perform set_config('mms.initiated_by', '', true);
  end if;

  update core.outbox
     set status = 'processing',
         attempts = attempts + 1,
         lease_expires_at = now() + (greatest(coalesce(p_lease_seconds, 60), 1) || ' seconds')::interval,
         leased_by = v_worker_tag
   where id = p_job_id
  returning * into v_job;

  return jsonb_build_object(
    'id', v_job.id,
    'kind', v_job.kind,
    'payload', v_job.payload,
    'status', v_job.status,
    'attempts', v_job.attempts,
    'max_attempts', v_job.max_attempts,
    'lease_expires_at', v_job.lease_expires_at,
    'leased_by', v_job.leased_by,
    'enqueued_by', v_job.enqueued_by,
    'created_at', v_job.created_at
  );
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

CREATE OR REPLACE FUNCTION job_heartbeat_batch(
    p_job_ids uuid[],
    p_extend_seconds integer DEFAULT 60,
    p_worker_id text DEFAULT NULL
)
RETURNS TABLE(job_id uuid)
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

  if p_job_ids is null or cardinality(p_job_ids) = 0 then
    return;
  end if;

  return query
    update core.outbox
       set lease_expires_at = now() + (greatest(coalesce(p_extend_seconds, 60), 1) || ' seconds')::interval
     where id = any(p_job_ids)
       and status = 'processing'
       and leased_by = p_worker_id
       and lease_expires_at >= now()
    returning id;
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

CREATE OR REPLACE FUNCTION list_pending_quarantine_scans(
    p_limit integer DEFAULT 50
)
RETURNS TABLE(version_id uuid, document_id uuid, entity_type text, entity_id uuid, file_name text, mime_type text, byte_size bigint, sha256 text, storage_path text, created_at timestamptz)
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
  select
    v.id as version_id,
    v.document_id,
    d.entity_type,
    d.entity_id,
    v.file_name,
    v.mime_type,
    v.byte_size,
    encode(v.sha256, 'hex') as sha256,
    v.storage_path,
    v.created_at
  from core.document_version v
  join core.document d on d.id = v.document_id
  where v.storage_path like 'quarantine/%'
    and (
      v.scan_status = 'pending'
      or (v.scan_status = 'scanning' and v.scan_lease_expires_at < clock_timestamp() and v.scan_attempts < 5)
      or (v.scan_status = 'error' and v.scan_attempts < 5)
    )
  order by v.created_at asc
  limit coalesce(p_limit, 50);
end;
$$;

CREATE OR REPLACE FUNCTION next_certificate_no()
RETURNS bigint
LANGUAGE sql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
  select nextval('fleet.certificate_no_seq');
$$;

CREATE OR REPLACE FUNCTION org_chart_direct_reports_count(
    p_user_id uuid
)
RETURNS bigint
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when private.is_internal_caller() then (
      select count(*)
        from iam.staff_position p
        join iam.app_user u on u.id = p.user_id
       where p.line_manager_id = p_user_id
         and p.valid @> now()
         and u.kind = 'internal'
         and u.status in ('active', 'invited')
    )
    else 0::bigint
  end;
$$;

CREATE OR REPLACE FUNCTION org_unit_name(
    p_id uuid
)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select name
    from core.org_unit
   where id = p_id
     and (
       coalesce(private.active_role(), '') <> 'ext_user'
       or (unit_type in ('station', 'regional_office') and active)
     );
$$;

CREATE OR REPLACE FUNCTION org_unit_path_cascade()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if old.path::text is distinct from new.path::text or old.level is distinct from new.level then
    update core.org_unit
       set parent_id = parent_id
     where parent_id = new.id;
  end if;
  return null;
end;
$$;

CREATE OR REPLACE FUNCTION org_unit_tree_check()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_parent_type text;
  v_parent_level int;
  v_parent_path extensions.ltree;
  v_parent_code text;
  v_label text;
  v_cycle boolean;
begin
  v_label := coalesce(
    nullif(regexp_replace(new.code, '[^A-Za-z0-9_]', '_', 'g'), ''),
    replace(new.id::text, '-', '_')
  );

  if new.parent_id is null then
    if new.unit_type <> 'head_office' then
      raise exception 'org_unit_parent_required';
    end if;
    new.level := 0;
    new.path := v_label::extensions.ltree;
  else
    if new.unit_type = 'head_office' then
      raise exception 'org_unit_head_office_has_no_parent';
    end if;

    select unit_type, level, path, code
      into v_parent_type, v_parent_level, v_parent_path, v_parent_code
      from core.org_unit
     where id = new.parent_id;

    if v_parent_type is null then
      raise exception 'org_unit_parent_not_found';
    end if;

    if not (
      (v_parent_type = 'head_office' and new.unit_type in
        ('ho_department', 'regional_office', 'plan_approval_centre', 'mts_centre'))
      or (v_parent_type = 'regional_office' and new.unit_type = 'station')
    ) then
      raise exception 'org_unit_invalid_parent_type: % under %', new.unit_type, v_parent_type;
    end if;

    with recursive ancestors(id) as (
      select new.parent_id
      union
      select u.parent_id
        from core.org_unit u
        join ancestors a on u.id = a.id
       where u.parent_id is not null
    )
    select exists (select 1 from ancestors where id = new.id) into v_cycle;

    if v_cycle then
      raise exception 'org_unit_cycle';
    end if;

    new.level := coalesce(v_parent_level, 0) + 1;
    if v_parent_path is null then
      v_parent_path := coalesce(
        nullif(regexp_replace(v_parent_code, '[^A-Za-z0-9_]', '_', 'g'), ''),
        replace(new.parent_id::text, '-', '_')
      )::extensions.ltree;
    end if;
    new.path := v_parent_path operator(extensions.||) v_label::extensions.ltree;
  end if;

  if new.unit_type in ('regional_office', 'station', 'mts_centre') and new.region_code is null then
    raise exception 'org_unit_region_required';
  end if;

  return new;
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
     -- A retryable state: restore prepared (sha256 IS NULL) uploads back to 'prepared'
     -- (expires_at is already in the past) and uploaded/finalized rows to 'error' so
     -- the next sweep retries blob deletion once the storage error clears.
     set upload_state = case when sha256 is null then 'prepared' else 'error' end,
         updated_at = clock_timestamp()
   where id = p_upload_id
     and upload_state = 'abandoned';
end;
$$;

CREATE OR REPLACE FUNCTION reconciliation_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  raise exception 'audit reconciliation records are append-only';
end;
$$;

CREATE OR REPLACE FUNCTION record_entra_sync_run(
    p_status text,
    p_users_checked integer,
    p_users_deprovisioned integer,
    p_deprovisioned_user_ids uuid[],
    p_error_message text DEFAULT NULL,
    p_detail jsonb DEFAULT '{}'
)
RETURNS bigint
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_run_id bigint;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  insert into audit_trail.entra_sync_run (
    status, users_checked, users_deprovisioned, deprovisioned_user_ids, error_message, detail
  )
  values (
    p_status, p_users_checked, p_users_deprovisioned, coalesce(p_deprovisioned_user_ids, '{}'), p_error_message, p_detail
  )
  returning id into v_run_id;

  return v_run_id;
end;
$$;

CREATE OR REPLACE FUNCTION record_malware_scan_run(
    p_file_name text,
    p_sha256 bytea,
    p_byte_size bigint,
    p_scanner_engine text,
    p_status text,
    p_threat_name text DEFAULT NULL,
    p_quarantine_path text DEFAULT '',
    p_promoted_path text DEFAULT NULL,
    p_scanned_by text DEFAULT NULL,
    p_detail jsonb DEFAULT '{}',
    p_version_id uuid DEFAULT NULL,
    p_document_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  -- R1.1/R1.2: a scan-run ledger row may only be written by the worker that
  -- performed the scan (or an explicitly authorised sysadmin). The EXECUTE
  -- grant is a first gate, not the only one: every sibling definer function in
  -- this schema checks the same caller class (ADR-0017).
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  insert into audit_trail.malware_scan_run (
    version_id, document_id, file_name, sha256, byte_size,
    scanner_engine, status, threat_name, quarantine_path, promoted_path,
    scanned_by, detail
  ) values (
    p_version_id, p_document_id, p_file_name, p_sha256, p_byte_size,
    p_scanner_engine, p_status, p_threat_name, p_quarantine_path, p_promoted_path,
    coalesce(p_scanned_by, private.caller_role()), p_detail
  );
end;
$$;

CREATE OR REPLACE FUNCTION retention_purge_run_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  raise exception 'audit_trail.retention_purge_run is append-only';
end;
$$;

CREATE OR REPLACE FUNCTION role_assignment_sod()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if new.revoked_at is null then
    perform 1 from iam.app_user where id = new.user_id for update;
    if new.db_role = 'int_sysadmin' then
      if exists (
        select 1 from iam.role_assignment a
         where a.user_id = new.user_id
           and a.id is distinct from new.id
           and a.revoked_at is null
           and a.db_role <> 'int_sysadmin'
      ) then
        raise exception 'int_sysadmin_cannot_combine_with_business_role' using errcode = '23514';
      end if;
    elsif exists (
      select 1 from iam.role_assignment a
       where a.user_id = new.user_id
         and a.id is distinct from new.id
         and a.revoked_at is null
         and a.db_role = 'int_sysadmin'
    ) then
      raise exception 'int_sysadmin_cannot_combine_with_business_role' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION scan_claim_lease()
RETURNS interval
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  select interval '10 minutes'
$$;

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

CREATE OR REPLACE FUNCTION renew_quarantine_scan_lease(
    p_version_id uuid,
    p_expected_attempts integer
)
RETURNS boolean
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_rows integer;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  update core.document_version
     set scan_lease_expires_at = clock_timestamp() + private.scan_claim_lease()
   where id = p_version_id
     and scan_status = 'scanning'
     and scan_attempts = p_expected_attempts
     and scan_lease_expires_at >= clock_timestamp();

  get diagnostics v_rows = row_count;
  return v_rows = 1;
end;
$$;

CREATE OR REPLACE FUNCTION seal_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  raise exception 'audit_trail.seal is append-only';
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

CREATE OR REPLACE FUNCTION set_change_context(
    p_reason text,
    p_on_behalf_of uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required';
  end if;
  if p_on_behalf_of is not null and not exists (
    select 1 from party.organization where id = p_on_behalf_of
  ) then
    raise exception 'invalid_on_behalf_of' using errcode = '22023';
  end if;
  perform set_config('mms.reason', p_reason, true);
  perform set_config('mms.on_behalf_of', coalesce(p_on_behalf_of::text, ''), true);
end;
$$;

CREATE OR REPLACE FUNCTION survey_request_office_check()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_type text;
begin
  select unit_type into v_type from core.org_unit where id = new.office_unit_id and active;
  if v_type is null or v_type not in ('station', 'regional_office') then
    raise exception 'office_unit_id must reference an active station or regional office' using errcode = '23514';
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $$
  select nullif(private.claim('sub'), '')::uuid;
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

CREATE OR REPLACE FUNCTION assert_role_eligible(
    p_user_id uuid,
    p_db_role text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if p_db_role = 'int_sysadmin' then
    return;
  end if;
  if exists (
    select 1
      from iam.staff_position p
      join iam.job_title t on t.code = p.job_title_code
      join core.org_unit u on u.id = p.unit_id
      join iam.default_role_rule r on r.db_role = p_db_role
     where p.user_id = p_user_id
       and p.valid @> now()
       and (r.unit_type is null or r.unit_type = u.unit_type)
       and (r.unit_function is null or r.unit_function = u.function_code)
       and (r.job_family is null or r.job_family = p.job_family)
       and t.grade between r.min_grade and r.max_grade
  ) then
    return;
  end if;
  perform private.emit_event(
    'authz.denied.insufficient_authority', 'denied', 'app_user', p_user_id, null, null,
    jsonb_build_object('role', p_db_role, 'reason', 'role_not_eligible'));
  raise exception 'role_not_eligible' using errcode = '42501';
end;
$$;

CREATE OR REPLACE FUNCTION deprovision_staff_user(
    p_user_id uuid,
    p_reason text,
    p_details jsonb DEFAULT '{}'
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user iam.app_user;
  v_worker_id uuid;
  v_worker_name text;
  v_revoked_sessions int := 0;
  v_revoked_assignments int := 0;
  v_closed_positions int := 0;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_user
    from iam.app_user
   where id = p_user_id and kind = 'internal'
     for update;

  if not found then
    raise exception 'staff_user_not_found' using errcode = 'P0002';
  end if;

  if v_user.status = 'deactivated' then
    return jsonb_build_object(
      'user_id', p_user_id,
      'status', 'already_deactivated',
      'deactivated', false
    );
  end if;

  -- Setup actor identity for worker if session or role is worker
  if private.is_worker() then
    select id, display_name into v_worker_id, v_worker_name
      from iam.app_user
     where kind = 'service' and service_name = 'worker' and status = 'active';

    if v_worker_id is null then
      insert into iam.app_user (id, kind, display_name, service_name, status)
      values ('00000000-0000-0000-0000-000000000001', 'service', 'Outbox Worker', 'worker', 'active')
      on conflict (service_name) do update set status = 'active'
      returning id, display_name into v_worker_id, v_worker_name;
    end if;

    perform set_config('request.jwt.claims',
      jsonb_build_object(
        'sub', v_worker_id::text,
        'name', coalesce(v_worker_name, 'worker'),
        'role', 'worker',
        'src', 'job'
      )::text, true);
  else
    v_worker_id := private.uid();
  end if;

  perform set_config('mms.reason', p_reason, true);

  -- 1. Close active and future positions
  update iam.staff_position
     set valid = case
                   when lower(valid) < now() then tstzrange(lower(valid), now())
                   else 'empty'::tstzrange
                 end,
         reason = p_reason
   where user_id = p_user_id
     and not isempty(valid)
     and (upper_inf(valid) or upper(valid) > now());
  get diagnostics v_closed_positions = row_count;

  -- 2. Revoke active role assignments
  update iam.role_assignment
     set revoked_at = now(),
         revoked_by = v_worker_id,
         revoke_reason = p_reason
   where user_id = p_user_id
     and revoked_at is null;
  get diagnostics v_revoked_assignments = row_count;

  -- Count active sessions that will be revoked by user deactivation
  select count(*) into v_revoked_sessions
    from iam.session
   where user_id = p_user_id
     and revoked_at is null;

  -- 3. Transition user status to deactivated
  -- Trigger private.app_user_revoke_sessions automatically revokes all active sessions in iam.session
  update iam.app_user
     set status = 'deactivated'
   where id = p_user_id;

  -- 4. Emit regulated audit event
  perform private.emit_event(
    'auth.user.deactivated',
    'success',
    'app_user',
    p_user_id,
    null,
    p_reason,
    jsonb_build_object(
      'user_id', p_user_id,
      'email', v_user.email,
      'display_name', v_user.display_name,
      'entra_tenant_id', v_user.entra_tenant_id,
      'entra_object_id', v_user.entra_object_id,
      'closed_positions', v_closed_positions,
      'revoked_assignments', v_revoked_assignments,
      'details', p_details
    )
  );

  return jsonb_build_object(
    'user_id', p_user_id,
    'status', 'deactivated',
    'deactivated', true,
    'closed_positions', v_closed_positions,
    'revoked_assignments', v_revoked_assignments,
    'revoked_sessions', v_revoked_sessions
  );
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
    if p_promoted_path is not null and (
      btrim(p_promoted_path) = ''
      or p_promoted_path like 'quarantine/%'
      or position('..' in p_promoted_path) > 0
      or p_promoted_path !~ '^[a-zA-Z0-9._/-]+$'
    ) then
      raise exception 'invalid_promoted_path' using errcode = '22023';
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

CREATE OR REPLACE FUNCTION my_org_ids()
RETURNS uuid[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select coalesce(array_agg(m.org_id), '{}')
  from iam.org_membership m
  where m.user_id = private.uid()
    and m.revoked_at is null
    and m.valid @> now();
$$;

CREATE OR REPLACE FUNCTION my_position()
RETURNS TABLE(job_title_code text, job_family text, grade integer, unit_id uuid, unit_type text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select p.job_title_code, p.job_family, t.grade, p.unit_id, u.unit_type
  from iam.staff_position p
  join iam.job_title t on t.code = p.job_title_code
  join core.org_unit u on u.id = p.unit_id
  where p.user_id = private.uid()
    and p.valid @> now();
$$;

CREATE OR REPLACE FUNCTION assert_authority(
    p_action_code text,
    p_amount numeric DEFAULT NULL
)
RETURNS TABLE(rule_id uuid, title text, grade integer, unit_id uuid, unit_type text)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_position record;
  v_rule record;
begin
  -- Enforce the explicit break-glass prohibition before any position lookup.
  perform private.assert_not_break_glass(p_action_code);

  select * into v_position from private.my_position();
  if not found then
    perform private.emit_event(
      'authz.denied.insufficient_authority', 'denied', 'authority_rule', null, null, null,
      jsonb_build_object('action', p_action_code, 'role', private.active_role(), 'reason', 'no_position'));
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select r.id, r.min_grade, r.max_amount, r.requires_qualification
    into v_rule
    from iam.authority_rule r
   where r.action_code = p_action_code
     and r.db_role = private.active_role()
     and (r.job_family is null or r.job_family = v_position.job_family)
     and (r.unit_type is null or r.unit_type = v_position.unit_type)
     and v_position.grade >= r.min_grade
     and r.valid @> now()
     and (r.max_amount is null or (p_amount is not null and p_amount <= r.max_amount))
   order by r.min_grade desc, r.max_amount nulls first
   limit 1;

  if not found then
    perform private.emit_event(
      'authz.denied.insufficient_authority', 'denied', 'authority_rule', null,
      v_position.unit_id, null,
      jsonb_build_object(
        'action', p_action_code,
        'role', private.active_role(),
        'title', v_position.job_title_code,
        'grade', v_position.grade,
        'unit_type', v_position.unit_type,
        'amount', p_amount));
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_rule.requires_qualification then
    if not exists (
      select 1
        from qual.staff_qualification sq
        left join qual.qualification_action qa on qa.qualification_code = sq.qualification_code
       where sq.user_id = private.uid()
         and sq.valid @> now()
         and sq.revoked_at is null
         and (
           sq.qualification_code = p_action_code
           or qa.action_code = p_action_code
         )
    ) then
      perform private.emit_event(
        'authz.denied.insufficient_authority', 'denied', 'authority_rule', v_rule.id,
        v_position.unit_id, null,
        jsonb_build_object(
          'action', p_action_code,
          'role', private.active_role(),
          'title', v_position.job_title_code,
          'grade', v_position.grade,
          'unit_type', v_position.unit_type,
          'reason', 'qualification_required'));
      raise exception 'insufficient_authority' using errcode = '42501';
    end if;
  end if;

  perform set_config('mms.authority_rule_id', v_rule.id::text, true);
  perform set_config('mms.authority_title', v_position.job_title_code, true);
  perform set_config('mms.authority_grade', v_position.grade::text, true);
  perform set_config('mms.authority_unit_id', v_position.unit_id::text, true);

  return query select v_rule.id, v_position.job_title_code, v_position.grade,
                      v_position.unit_id, v_position.unit_type;
end;
$$;

CREATE OR REPLACE FUNCTION my_reports()
RETURNS SETOF uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  with recursive r(user_id) as (
    select p.user_id
      from iam.staff_position p
     where p.line_manager_id = private.uid()
       and p.valid @> now()
    union
    select p.user_id
      from iam.staff_position p
      join r on p.line_manager_id = r.user_id
     where p.valid @> now()
  )
  select user_id from r;
$$;

CREATE OR REPLACE FUNCTION my_scope()
RETURNS TABLE(is_global boolean, unit_ids uuid[])
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select coalesce(bool_or(a.scope_type = 'global'), false),
         coalesce(array_agg(a.scope_unit_id) filter (where a.scope_type = 'unit'), '{}')
  from iam.role_assignment a
  where a.user_id = private.uid()
    and a.db_role = private.active_role()
    and a.revoked_at is null
    and a.valid @> now();
$$;

CREATE OR REPLACE FUNCTION my_units()
RETURNS uuid[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  with s as (select * from private.my_scope()),
  roots as (
    select unnest(s.unit_ids) as id from s
    union
    select c.covered_unit_id
      from s
      join core.org_unit_coverage c on c.unit_id = any (s.unit_ids)
     where c.valid @> now()
  )
  select case when (select is_global from s) then
           (select coalesce(array_agg(u.id), '{}') from core.org_unit u where u.active)
         else
           (select coalesce(array_agg(distinct d.id), '{}')
              from core.org_unit_descendants(array(select id from roots)) d
              join core.org_unit u on u.id = d.id
             where u.active)
         end;
$$;

CREATE OR REPLACE FUNCTION my_handling_offices()
RETURNS uuid[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select coalesce(array_agg(u.id), '{}')
    from core.org_unit u
   where u.id = any (private.my_units())
     and u.unit_type in ('station', 'regional_office')
     and u.active;
$$;

CREATE OR REPLACE FUNCTION can_read_document(
    p_document_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select exists (
    select 1
    from core.document d
    where d.id = p_document_id
      and (
        case
          when d.entity_type = 'survey_request' then
            case
              when private.active_role() = 'ext_user' then
                exists (
                  select 1 from survey.survey_request r
                  where r.id = d.entity_id
                    and r.org_id = any (private.my_org_ids())
                )
              else
                exists (
                  select 1 from survey.survey_request r
                  where r.id = d.entity_id
                    and r.office_unit_id = any (private.my_handling_offices())
                )
            end
          else false
        end
      )
  );
$$;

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

CREATE OR REPLACE FUNCTION assert_in_scope(
    p_unit_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if p_unit_id is null then
    raise exception 'unit_required' using errcode = '22023';
  end if;
  if p_unit_id = any (private.my_units())
     or p_unit_id = any (private.my_offices()) then
    return;
  end if;
  perform private.emit_event(
    'authz.denied.out_of_scope', 'denied', 'org_unit', p_unit_id, p_unit_id, null,
    jsonb_build_object('role', private.active_role()));
  raise exception 'out_of_scope' using errcode = '42501';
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
  v_position record;
  v_rule record;
  v_role text := private.active_role();
  v_src text := private.audit_source();
  v_uid uuid := private.uid();
  v_req_creator uuid;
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
    if p_action_code = 'survey.request.triage' then
      select created_by into v_req_creator from survey.survey_request where id = p_record_id;
      if found and v_req_creator is not null and v_req_creator = v_uid then
        return query select false, 'creator_cannot_approve'::text, p_action_code, null::uuid,
          jsonb_build_object('record_id', p_record_id);
        return;
      end if;
    elsif p_action_code = 'hr.position.set' then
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

CREATE OR REPLACE FUNCTION my_writable_org_ids()
RETURNS uuid[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select coalesce(array_agg(m.org_id), '{}')
    from iam.org_membership m
   where m.user_id = private.uid()
     and m.revoked_at is null
     and m.valid @> now()
     and m.member_role in ('org_admin', 'requester');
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
           and s.to_xid <= v_max_sealed_xid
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
           and s.to_xid <= v_max_sealed_xid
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

CREATE OR REPLACE FUNCTION stamp()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if tg_op = 'INSERT' then
    new.created_at := coalesce(new.created_at, now());
    new.created_by := coalesce(new.created_by, private.uid());
    new.updated_at := now();
    new.updated_by := coalesce(new.updated_by, private.uid());
    new.row_version := 1;
  elsif tg_op = 'UPDATE' then
    new.created_at := old.created_at;
    new.created_by := old.created_by;
    new.updated_at := now();
    new.updated_by := coalesce(private.uid(), old.updated_by);
    new.row_version := old.row_version + 1;
  end if;
  return new;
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

CREATE OR REPLACE FUNCTION upload_mark_verdict_by_path(
    p_quarantine_path text,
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
  v_upload_id uuid;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  select id into v_upload_id
    from core.upload
   where quarantine_path = p_quarantine_path
     and upload_state in ('uploaded', 'finalizing', 'pending_scan', 'error');

  if v_upload_id is null then
    return;
  end if;

  perform private.upload_mark_verdict(
    v_upload_id, p_state, p_engine, p_threat, p_doc_version_id
  );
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

CREATE OR REPLACE FUNCTION user_directory_grade(
    p_user_id uuid
)
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when private.active_role() = 'int_hr' then t.grade
    when p_user_id = private.uid() then t.grade
    when p_user_id in (select private.my_reports()) then t.grade
    else null
  end
  from iam.staff_position p
  join iam.job_title t on t.code = p.job_title_code
  where p.user_id = p_user_id
    and p.valid @> now()
  order by upper(p.valid) nulls last
  limit 1;
$$;

CREATE OR REPLACE FUNCTION user_directory_line_manager(
    p_user_id uuid
)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when private.is_internal_caller() then p.line_manager_id
    else null
  end
  from iam.staff_position p
  where p.user_id = p_user_id
    and p.valid @> now()
  order by upper(p.valid) nulls last
  limit 1;
$$;

REVOKE EXECUTE ON FUNCTION active_role() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION app_user_revoke_sessions() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_authority(p_action_code text, p_amount numeric) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_in_scope(p_unit_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_not_break_glass(p_action_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_role_eligible(p_user_id uuid, p_db_role text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_sysadmin() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION audit_capture() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION audit_no_truncate() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION audit_redact(p_schema text, p_table text, p_row jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION audit_source() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION caller_role() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION can_read_document(p_document_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION change_log_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION claim(p_claim text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION claim_quarantine_scan(p_version_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION claims() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION crypto_shred_key_guard() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION deprovision_staff_user(p_user_id uuid, p_reason text, p_details jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION document_version_record_scan(p_version_id uuid, p_status text, p_scanner_engine text, p_threat_name text, p_promoted_path text, p_detail jsonb, p_expected_attempts integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION emit_event(p_event_type text, p_outcome text, p_subject_type text, p_subject_id uuid, p_scope_unit_id uuid, p_reason text, p_detail jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION enforce_upload_approved_scanner() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION enqueue_security_alert(p_alert_type text, p_severity text, p_source text, p_message text, p_details jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION entra_sync_list_staff() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION event_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION forwarder_watermark_monotonic() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION get_quarantine_scan_target(p_version_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION is_approved_scanner(p_engine text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION is_emergency() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION is_internal_caller() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION is_sysadmin() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION is_worker() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION is_worker_or_admin() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_begin(p_job_id uuid, p_lease_seconds integer, p_worker_id text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_claim(p_limit integer, p_lease_seconds integer, p_worker_id text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_complete(p_job_id uuid, p_status text, p_error text, p_error_class text, p_retry_delay_seconds integer, p_worker_id text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_heartbeat(p_job_id uuid, p_extend_seconds integer, p_worker_id text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_heartbeat_batch(p_job_ids uuid[], p_extend_seconds integer, p_worker_id text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_poll(p_limit integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION list_pending_quarantine_scans(p_limit integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_handling_offices() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_offices() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_org_ids() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_position() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_reports() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_scope() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_units() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_writable_org_ids() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION next_certificate_no() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_unit_name(p_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_unit_path_cascade() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_unit_tree_check() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION position_proposal_record(p_user_id uuid, p_entra_job_title text, p_entra_department text, p_entra_office text, p_payload jsonb, p_proposed_by uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pre_request() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION purge_sealed_audit_records(p_retention_class text, p_older_than timestamp with time zone, p_max_rows integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION quarantine_sweep_expired(p_retention_interval interval) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION quarantine_sweep_restore(p_upload_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION reconciliation_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION record_entra_sync_run(p_status text, p_users_checked integer, p_users_deprovisioned integer, p_deprovisioned_user_ids uuid[], p_error_message text, p_detail jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION record_malware_scan_run(p_file_name text, p_sha256 bytea, p_byte_size bigint, p_scanner_engine text, p_status text, p_threat_name text, p_quarantine_path text, p_promoted_path text, p_scanned_by text, p_detail jsonb, p_version_id uuid, p_document_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION release_quarantine_scan_claim(p_version_id uuid, p_reason text, p_expected_attempts integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION renew_quarantine_scan_lease(p_version_id uuid, p_expected_attempts integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION retention_purge_run_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION role_assignment_sod() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION scan_claim_lease() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION seal_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION seal_chain_guard() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION set_change_context(p_reason text, p_on_behalf_of uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION shred_subject_key(p_subject_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION stamp() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_request_office_check() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_request_triage_transition(p_id uuid, p_to_status text, p_event_code text, p_reason text, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION uid() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_mark_verdict(p_upload_id uuid, p_state text, p_engine text, p_threat text, p_doc_version_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_mark_verdict_by_path(p_quarantine_path text, p_state text, p_engine text, p_threat text, p_doc_version_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone, p_created_by uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION active_role() TO ext_user;

GRANT EXECUTE ON FUNCTION active_role() TO int_auditor;

GRANT EXECUTE ON FUNCTION active_role() TO int_compliance;

GRANT EXECUTE ON FUNCTION active_role() TO int_coordinator;

GRANT EXECUTE ON FUNCTION active_role() TO int_finance;

GRANT EXECUTE ON FUNCTION active_role() TO int_hr;

GRANT EXECUTE ON FUNCTION active_role() TO int_manager;

GRANT EXECUTE ON FUNCTION active_role() TO int_surveyor;

GRANT EXECUTE ON FUNCTION active_role() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION active_role() TO int_viewer;

GRANT EXECUTE ON FUNCTION active_role() TO web_anon;

GRANT EXECUTE ON FUNCTION active_role() TO worker;

GRANT EXECUTE ON FUNCTION caller_role() TO ext_user;

GRANT EXECUTE ON FUNCTION caller_role() TO int_auditor;

GRANT EXECUTE ON FUNCTION caller_role() TO int_compliance;

GRANT EXECUTE ON FUNCTION caller_role() TO int_coordinator;

GRANT EXECUTE ON FUNCTION caller_role() TO int_finance;

GRANT EXECUTE ON FUNCTION caller_role() TO int_hr;

GRANT EXECUTE ON FUNCTION caller_role() TO int_manager;

GRANT EXECUTE ON FUNCTION caller_role() TO int_surveyor;

GRANT EXECUTE ON FUNCTION caller_role() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION caller_role() TO int_viewer;

GRANT EXECUTE ON FUNCTION caller_role() TO web_anon;

GRANT EXECUTE ON FUNCTION caller_role() TO worker;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO ext_user;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_auditor;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_compliance;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_finance;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_hr;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_manager;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_viewer;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO web_anon;

GRANT EXECUTE ON FUNCTION claim_quarantine_scan(p_version_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION claim_quarantine_scan(p_version_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION claims() TO ext_user;

GRANT EXECUTE ON FUNCTION claims() TO int_auditor;

GRANT EXECUTE ON FUNCTION claims() TO int_compliance;

GRANT EXECUTE ON FUNCTION claims() TO int_coordinator;

GRANT EXECUTE ON FUNCTION claims() TO int_finance;

GRANT EXECUTE ON FUNCTION claims() TO int_hr;

GRANT EXECUTE ON FUNCTION claims() TO int_manager;

GRANT EXECUTE ON FUNCTION claims() TO int_surveyor;

GRANT EXECUTE ON FUNCTION claims() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION claims() TO int_viewer;

GRANT EXECUTE ON FUNCTION claims() TO web_anon;

GRANT EXECUTE ON FUNCTION deprovision_staff_user(p_user_id uuid, p_reason text, p_details jsonb) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION deprovision_staff_user(p_user_id uuid, p_reason text, p_details jsonb) TO worker;

GRANT EXECUTE ON FUNCTION document_version_record_scan(p_version_id uuid, p_status text, p_scanner_engine text, p_threat_name text, p_promoted_path text, p_detail jsonb, p_expected_attempts integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION document_version_record_scan(p_version_id uuid, p_status text, p_scanner_engine text, p_threat_name text, p_promoted_path text, p_detail jsonb, p_expected_attempts integer) TO worker;

GRANT EXECUTE ON FUNCTION enqueue_security_alert(p_alert_type text, p_severity text, p_source text, p_message text, p_details jsonb) TO audit_sealer;

GRANT EXECUTE ON FUNCTION enqueue_security_alert(p_alert_type text, p_severity text, p_source text, p_message text, p_details jsonb) TO auth_gateway;

GRANT EXECUTE ON FUNCTION enqueue_security_alert(p_alert_type text, p_severity text, p_source text, p_message text, p_details jsonb) TO worker;

GRANT EXECUTE ON FUNCTION entra_sync_list_staff() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION entra_sync_list_staff() TO worker;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION get_quarantine_scan_target(p_version_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION get_quarantine_scan_target(p_version_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION is_approved_scanner(p_engine text) TO worker;

GRANT EXECUTE ON FUNCTION is_emergency() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION is_emergency() TO mms_emergency;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_auditor;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_compliance;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_coordinator;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_finance;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_hr;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_manager;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_surveyor;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_viewer;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_auditor;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_compliance;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_coordinator;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_finance;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_hr;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_manager;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_surveyor;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_viewer;

GRANT EXECUTE ON FUNCTION is_worker() TO ext_user;

GRANT EXECUTE ON FUNCTION is_worker() TO int_auditor;

GRANT EXECUTE ON FUNCTION is_worker() TO int_compliance;

GRANT EXECUTE ON FUNCTION is_worker() TO int_coordinator;

GRANT EXECUTE ON FUNCTION is_worker() TO int_finance;

GRANT EXECUTE ON FUNCTION is_worker() TO int_hr;

GRANT EXECUTE ON FUNCTION is_worker() TO int_manager;

GRANT EXECUTE ON FUNCTION is_worker() TO int_surveyor;

GRANT EXECUTE ON FUNCTION is_worker() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION is_worker() TO int_viewer;

GRANT EXECUTE ON FUNCTION is_worker() TO web_anon;

GRANT EXECUTE ON FUNCTION is_worker() TO worker;

GRANT EXECUTE ON FUNCTION is_worker_or_admin() TO int_hr;

GRANT EXECUTE ON FUNCTION is_worker_or_admin() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION is_worker_or_admin() TO worker;

GRANT EXECUTE ON FUNCTION job_begin(p_job_id uuid, p_lease_seconds integer, p_worker_id text) TO worker;

GRANT EXECUTE ON FUNCTION job_claim(p_limit integer, p_lease_seconds integer, p_worker_id text) TO worker;

GRANT EXECUTE ON FUNCTION job_complete(p_job_id uuid, p_status text, p_error text, p_error_class text, p_retry_delay_seconds integer, p_worker_id text) TO worker;

GRANT EXECUTE ON FUNCTION job_heartbeat(p_job_id uuid, p_extend_seconds integer, p_worker_id text) TO worker;

GRANT EXECUTE ON FUNCTION job_heartbeat_batch(p_job_ids uuid[], p_extend_seconds integer, p_worker_id text) TO worker;

GRANT EXECUTE ON FUNCTION job_poll(p_limit integer) TO worker;

GRANT EXECUTE ON FUNCTION list_pending_quarantine_scans(p_limit integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION list_pending_quarantine_scans(p_limit integer) TO worker;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO ext_user;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_finance;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_hr;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_manager;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_offices() TO ext_user;

GRANT EXECUTE ON FUNCTION my_offices() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_offices() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_offices() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_offices() TO int_finance;

GRANT EXECUTE ON FUNCTION my_offices() TO int_hr;

GRANT EXECUTE ON FUNCTION my_offices() TO int_manager;

GRANT EXECUTE ON FUNCTION my_offices() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_offices() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_offices() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_org_ids() TO ext_user;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_finance;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_hr;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_manager;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_position() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_position() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_position() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_position() TO int_finance;

GRANT EXECUTE ON FUNCTION my_position() TO int_hr;

GRANT EXECUTE ON FUNCTION my_position() TO int_manager;

GRANT EXECUTE ON FUNCTION my_position() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_position() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_position() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_reports() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_reports() TO int_hr;

GRANT EXECUTE ON FUNCTION my_reports() TO int_manager;

GRANT EXECUTE ON FUNCTION my_reports() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_scope() TO ext_user;

GRANT EXECUTE ON FUNCTION my_scope() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_scope() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_scope() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_scope() TO int_finance;

GRANT EXECUTE ON FUNCTION my_scope() TO int_hr;

GRANT EXECUTE ON FUNCTION my_scope() TO int_manager;

GRANT EXECUTE ON FUNCTION my_scope() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_scope() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_scope() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_units() TO ext_user;

GRANT EXECUTE ON FUNCTION my_units() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_units() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_units() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_units() TO int_finance;

GRANT EXECUTE ON FUNCTION my_units() TO int_hr;

GRANT EXECUTE ON FUNCTION my_units() TO int_manager;

GRANT EXECUTE ON FUNCTION my_units() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_units() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_units() TO int_viewer;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION position_proposal_record(p_user_id uuid, p_entra_job_title text, p_entra_department text, p_entra_office text, p_payload jsonb, p_proposed_by uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION position_proposal_record(p_user_id uuid, p_entra_job_title text, p_entra_department text, p_entra_office text, p_payload jsonb, p_proposed_by uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION position_proposal_record(p_user_id uuid, p_entra_job_title text, p_entra_department text, p_entra_office text, p_payload jsonb, p_proposed_by uuid) TO worker;

GRANT EXECUTE ON FUNCTION pre_request() TO ext_user;

GRANT EXECUTE ON FUNCTION pre_request() TO int_auditor;

GRANT EXECUTE ON FUNCTION pre_request() TO int_compliance;

GRANT EXECUTE ON FUNCTION pre_request() TO int_coordinator;

GRANT EXECUTE ON FUNCTION pre_request() TO int_finance;

GRANT EXECUTE ON FUNCTION pre_request() TO int_hr;

GRANT EXECUTE ON FUNCTION pre_request() TO int_manager;

GRANT EXECUTE ON FUNCTION pre_request() TO int_surveyor;

GRANT EXECUTE ON FUNCTION pre_request() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION pre_request() TO int_viewer;

GRANT EXECUTE ON FUNCTION pre_request() TO web_anon;

GRANT EXECUTE ON FUNCTION purge_sealed_audit_records(p_retention_class text, p_older_than timestamp with time zone, p_max_rows integer, p_reason text) TO audit_sealer;

GRANT EXECUTE ON FUNCTION purge_sealed_audit_records(p_retention_class text, p_older_than timestamp with time zone, p_max_rows integer, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION purge_sealed_audit_records(p_retention_class text, p_older_than timestamp with time zone, p_max_rows integer, p_reason text) TO worker;

GRANT EXECUTE ON FUNCTION quarantine_sweep_expired(p_retention_interval interval) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION quarantine_sweep_expired(p_retention_interval interval) TO worker;

GRANT EXECUTE ON FUNCTION quarantine_sweep_restore(p_upload_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION quarantine_sweep_restore(p_upload_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION record_entra_sync_run(p_status text, p_users_checked integer, p_users_deprovisioned integer, p_deprovisioned_user_ids uuid[], p_error_message text, p_detail jsonb) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION record_entra_sync_run(p_status text, p_users_checked integer, p_users_deprovisioned integer, p_deprovisioned_user_ids uuid[], p_error_message text, p_detail jsonb) TO worker;

GRANT EXECUTE ON FUNCTION record_malware_scan_run(p_file_name text, p_sha256 bytea, p_byte_size bigint, p_scanner_engine text, p_status text, p_threat_name text, p_quarantine_path text, p_promoted_path text, p_scanned_by text, p_detail jsonb, p_version_id uuid, p_document_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION record_malware_scan_run(p_file_name text, p_sha256 bytea, p_byte_size bigint, p_scanner_engine text, p_status text, p_threat_name text, p_quarantine_path text, p_promoted_path text, p_scanned_by text, p_detail jsonb, p_version_id uuid, p_document_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION release_quarantine_scan_claim(p_version_id uuid, p_reason text, p_expected_attempts integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION release_quarantine_scan_claim(p_version_id uuid, p_reason text, p_expected_attempts integer) TO worker;

GRANT EXECUTE ON FUNCTION renew_quarantine_scan_lease(p_version_id uuid, p_expected_attempts integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION renew_quarantine_scan_lease(p_version_id uuid, p_expected_attempts integer) TO worker;

GRANT EXECUTE ON FUNCTION shred_subject_key(p_subject_id uuid, p_reason text) TO audit_sealer;

GRANT EXECUTE ON FUNCTION shred_subject_key(p_subject_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION shred_subject_key(p_subject_id uuid, p_reason text) TO worker;

GRANT EXECUTE ON FUNCTION uid() TO ext_user;

GRANT EXECUTE ON FUNCTION uid() TO int_auditor;

GRANT EXECUTE ON FUNCTION uid() TO int_compliance;

GRANT EXECUTE ON FUNCTION uid() TO int_coordinator;

GRANT EXECUTE ON FUNCTION uid() TO int_finance;

GRANT EXECUTE ON FUNCTION uid() TO int_hr;

GRANT EXECUTE ON FUNCTION uid() TO int_manager;

GRANT EXECUTE ON FUNCTION uid() TO int_surveyor;

GRANT EXECUTE ON FUNCTION uid() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION uid() TO int_viewer;

GRANT EXECUTE ON FUNCTION uid() TO web_anon;

GRANT EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) TO worker;

GRANT EXECUTE ON FUNCTION upload_mark_verdict(p_upload_id uuid, p_state text, p_engine text, p_threat text, p_doc_version_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION upload_mark_verdict(p_upload_id uuid, p_state text, p_engine text, p_threat text, p_doc_version_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION upload_mark_verdict_by_path(p_quarantine_path text, p_state text, p_engine text, p_threat text, p_doc_version_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION upload_mark_verdict_by_path(p_quarantine_path text, p_state text, p_engine text, p_threat text, p_doc_version_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone, p_created_by uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone, p_created_by uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone, p_created_by uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone, p_created_by uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone, p_created_by uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone, p_created_by uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone, p_created_by uuid) TO worker;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_viewer;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

CREATE TYPE certificate_applicability_enum AS ENUM (
    'Vessel',
    'Company'
);

CREATE TYPE compatibility_type_enum AS ENUM (
    'requires',
    'incompatible',
    'supersedes',
    'recommended'
);

CREATE TYPE data_type_enum AS ENUM (
    'text',
    'integer',
    'decimal',
    'boolean',
    'date',
    'datetime',
    'selection',
    'multi_select'
);

CREATE TYPE notation_status_enum AS ENUM (
    'active',
    'suspended',
    'withdrawn',
    'reinstated',
    'expired',
    'pending',
    'conditional'
);

CREATE TYPE survey_execution_status_enum AS ENUM (
    'partial',
    'scheduled',
    'executing',
    'completed',
    'postponed'
);

CREATE TYPE task_status_enum AS ENUM (
    'draft',
    'submitted',
    'accepted',
    'assigned',
    'scheduled',
    'planning',
    'executing',
    'pending_review',
    'approved',
    'completed',
    'cancelled',
    'rejected'
);

CREATE TABLE IF NOT EXISTS administration_type (
    code varchar(2),
    name varchar(100) NOT NULL,
    CONSTRAINT administration_type_pkey PRIMARY KEY (code)
);

ALTER TABLE administration_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY administration_type_read ON administration_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS breakdown_template (
    id integer GENERATED ALWAYS AS IDENTITY,
    code varchar(50) NOT NULL,
    name varchar(200) NOT NULL,
    description text,
    vessel_type varchar(100),
    version varchar(20) DEFAULT '1.0' NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    parent_template_id integer,
    created_by uuid,
    updated_by uuid,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT breakdown_template_pkey PRIMARY KEY (id),
    CONSTRAINT uq_template_code_version UNIQUE (code, version),
    CONSTRAINT breakdown_template_parent_template_id_fkey FOREIGN KEY (parent_template_id) REFERENCES breakdown_template (id) ON DELETE SET NULL
);

CREATE INDEX IF NOT EXISTS breakdown_template_parent_ix ON breakdown_template (parent_template_id);

ALTER TABLE breakdown_template ENABLE ROW LEVEL SECURITY;

CREATE POLICY breakdown_template_read ON breakdown_template FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS breakdown_template_node (
    id integer GENERATED ALWAYS AS IDENTITY,
    template_id integer NOT NULL,
    parent_node_id integer,
    code varchar(50) NOT NULL,
    name varchar(200) NOT NULL,
    description text,
    category varchar(100),
    node_type varchar(50),
    level integer DEFAULT 0 NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    is_instantiable boolean DEFAULT true NOT NULL,
    default_quantity integer DEFAULT 1 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    metadata jsonb DEFAULT '{}',
    is_mandatory boolean DEFAULT true NOT NULL,
    is_leaf boolean DEFAULT false NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT breakdown_template_node_pkey PRIMARY KEY (id),
    CONSTRAINT uq_template_node_code UNIQUE (template_id, code),
    CONSTRAINT uq_template_node_template_id_id UNIQUE (template_id, id),
    CONSTRAINT breakdown_template_node_template_id_fkey FOREIGN KEY (template_id) REFERENCES breakdown_template (id) ON DELETE CASCADE,
    CONSTRAINT chk_no_self_parent CHECK (id <> parent_node_id)
);

CREATE INDEX IF NOT EXISTS breakdown_template_node_parent_ix ON breakdown_template_node (template_id, parent_node_id);

CREATE INDEX IF NOT EXISTS breakdown_template_node_template_ix ON breakdown_template_node (template_id);

ALTER TABLE breakdown_template_node ENABLE ROW LEVEL SECURITY;

CREATE POLICY breakdown_template_node_read ON breakdown_template_node FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS breakdown_template_node_particular (
    id integer GENERATED ALWAYS AS IDENTITY,
    template_node_id integer NOT NULL,
    attr_key varchar(100) NOT NULL,
    attr_title varchar(200) NOT NULL,
    data_type data_type_enum NOT NULL,
    default_value text,
    selection_options jsonb,
    unit varchar(20),
    is_required boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT breakdown_template_node_particular_pkey PRIMARY KEY (id),
    CONSTRAINT uq_tnode_attr UNIQUE (template_node_id, attr_key),
    CONSTRAINT breakdown_template_node_particular_template_node_id_fkey FOREIGN KEY (template_node_id) REFERENCES breakdown_template_node (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS breakdown_template_node_part_node_ix ON breakdown_template_node_particular (template_node_id);

ALTER TABLE breakdown_template_node_particular ENABLE ROW LEVEL SECURITY;

CREATE POLICY breakdown_template_node_particular_read ON breakdown_template_node_particular FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS certificate_action (
    code varchar(3),
    name varchar(100) NOT NULL,
    CONSTRAINT certificate_action_pkey PRIMARY KEY (code)
);

ALTER TABLE certificate_action ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_action_read ON certificate_action FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS certificate_category (
    code varchar(3),
    name varchar(100) NOT NULL,
    CONSTRAINT certificate_category_pkey PRIMARY KEY (code)
);

ALTER TABLE certificate_category ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_category_read ON certificate_category FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS certificate_internal_category (
    code varchar(3),
    name varchar(100) NOT NULL,
    description text,
    CONSTRAINT certificate_internal_category_pkey PRIMARY KEY (code)
);

ALTER TABLE certificate_internal_category ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_internal_category_read ON certificate_internal_category FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS certificate_status (
    code varchar(2),
    name varchar(100) NOT NULL,
    CONSTRAINT certificate_status_pkey PRIMARY KEY (code)
);

ALTER TABLE certificate_status ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_status_read ON certificate_status FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS certificate_type (
    code varchar(10),
    description varchar(100) NOT NULL,
    CONSTRAINT certificate_type_pkey PRIMARY KEY (code)
);

ALTER TABLE certificate_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_type_read ON certificate_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS certificate_validity_type (
    code varchar(2),
    name varchar(100) NOT NULL,
    CONSTRAINT certificate_validity_type_pkey PRIMARY KEY (code)
);

ALTER TABLE certificate_validity_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_validity_type_read ON certificate_validity_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS certificate_template (
    code varchar(10),
    name varchar(100) NOT NULL,
    version varchar(20) NOT NULL,
    cert_code varchar(10),
    validity_type varchar(2),
    category varchar(3),
    internal_category varchar(3),
    file_path_xml varchar(255),
    file_path_html varchar(255),
    file_path_pdf varchar(255),
    description text,
    applicability certificate_applicability_enum,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true,
    CONSTRAINT certificate_template_pkey PRIMARY KEY (code),
    CONSTRAINT certificate_template_category_fkey FOREIGN KEY (category) REFERENCES certificate_category (code),
    CONSTRAINT certificate_template_cert_code_fkey FOREIGN KEY (cert_code) REFERENCES certificate_type (code),
    CONSTRAINT certificate_template_internal_category_fkey FOREIGN KEY (internal_category) REFERENCES certificate_internal_category (code),
    CONSTRAINT certificate_template_validity_type_fkey FOREIGN KEY (validity_type) REFERENCES certificate_validity_type (code)
);

CREATE INDEX IF NOT EXISTS certificate_template_category_ix ON certificate_template (category);

CREATE INDEX IF NOT EXISTS certificate_template_cert_code_ix ON certificate_template (cert_code);

CREATE INDEX IF NOT EXISTS certificate_template_internal_cat_ix ON certificate_template (internal_category);

CREATE INDEX IF NOT EXISTS certificate_template_validity_type_ix ON certificate_template (validity_type);

ALTER TABLE certificate_template ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_template_read ON certificate_template FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS checklist_result (
    code varchar(2),
    description varchar(200) NOT NULL,
    CONSTRAINT checklist_result_pkey PRIMARY KEY (code)
);

ALTER TABLE checklist_result ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_result_read ON checklist_result FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS class_status (
    code varchar(2),
    name varchar(100) NOT NULL,
    CONSTRAINT class_status_pkey PRIMARY KEY (code)
);

ALTER TABLE class_status ENABLE ROW LEVEL SECURITY;

CREATE POLICY class_status_read ON class_status FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS classification_society (
    code varchar(20),
    name varchar(100) NOT NULL,
    CONSTRAINT classification_society_pkey PRIMARY KEY (code)
);

ALTER TABLE classification_society ENABLE ROW LEVEL SECURITY;

CREATE POLICY classification_society_read ON classification_society FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS document (
    id uuid DEFAULT uuidv7(),
    entity_type text NOT NULL,
    entity_id uuid NOT NULL,
    doc_type text NOT NULL,
    title text NOT NULL,
    status text DEFAULT 'active' NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT document_pk PRIMARY KEY (id),
    CONSTRAINT document_logical_uk UNIQUE (entity_type, entity_id, doc_type),
    CONSTRAINT document_status_ck CHECK (status IN ('active'::text, 'archived'::text, 'superseded'::text))
);

CREATE INDEX IF NOT EXISTS document_entity_ix ON document (entity_type, entity_id);

ALTER TABLE document ENABLE ROW LEVEL SECURITY;

CREATE POLICY document_ext_read ON document FOR SELECT TO ext_user USING (private.can_read_document(id));

CREATE POLICY document_staff_read ON document FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (private.can_read_document(id));

CREATE TABLE IF NOT EXISTS document_version (
    id uuid DEFAULT uuidv7(),
    document_id uuid NOT NULL,
    revision_no integer DEFAULT 1 NOT NULL,
    storage_path text NOT NULL,
    file_name text NOT NULL,
    mime_type text NOT NULL,
    byte_size bigint NOT NULL,
    sha256 bytea NOT NULL,
    scan_status text DEFAULT 'pending' NOT NULL,
    scan_lease_expires_at timestamptz,
    scan_attempts integer DEFAULT 0 NOT NULL,
    scanned_at timestamptz,
    threat_name text,
    scanner_engine text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    CONSTRAINT document_version_pk PRIMARY KEY (id),
    CONSTRAINT document_version_revision_uk UNIQUE (document_id, revision_no),
    CONSTRAINT document_version_document_fk FOREIGN KEY (document_id) REFERENCES document (id),
    CONSTRAINT document_version_byte_size_ck CHECK (byte_size >= 0),
    CONSTRAINT document_version_revision_ck CHECK (revision_no >= 1),
    CONSTRAINT document_version_scan_status_ck CHECK (scan_status IN ('pending'::text, 'scanning'::text, 'clean'::text, 'infected'::text, 'error'::text)),
    CONSTRAINT document_version_sha256_ck CHECK (octet_length(sha256) = 32)
);

CREATE INDEX IF NOT EXISTS document_version_document_ix ON document_version (document_id);

ALTER TABLE document_version ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS finding_status (
    code varchar(1),
    name varchar(30) NOT NULL,
    CONSTRAINT finding_status_pkey PRIMARY KEY (code)
);

ALTER TABLE finding_status ENABLE ROW LEVEL SECURITY;

CREATE POLICY finding_status_read ON finding_status FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS finding_type (
    code varchar(2),
    name varchar(100) NOT NULL,
    CONSTRAINT finding_type_pkey PRIMARY KEY (code)
);

ALTER TABLE finding_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY finding_type_read ON finding_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS flag (
    code varchar(3),
    name varchar(20) NOT NULL,
    fullname varchar(100) NOT NULL,
    is_hssc boolean DEFAULT true,
    is_active boolean DEFAULT true,
    CONSTRAINT flag_pkey PRIMARY KEY (code)
);

ALTER TABLE flag ENABLE ROW LEVEL SECURITY;

CREATE POLICY flag_read ON flag FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS flag_cert_authorization (
    id integer GENERATED ALWAYS AS IDENTITY,
    flag_code varchar(3) NOT NULL,
    cert_code varchar(10) NOT NULL,
    validity_type varchar(2),
    category varchar(3),
    internal_category varchar(3),
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true,
    CONSTRAINT flag_cert_authorization_pkey PRIMARY KEY (id),
    CONSTRAINT flag_cert_authorization_category_fkey FOREIGN KEY (category) REFERENCES certificate_category (code),
    CONSTRAINT flag_cert_authorization_cert_code_fkey FOREIGN KEY (cert_code) REFERENCES certificate_type (code) ON DELETE CASCADE,
    CONSTRAINT flag_cert_authorization_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES flag (code) ON DELETE CASCADE,
    CONSTRAINT flag_cert_authorization_internal_category_fkey FOREIGN KEY (internal_category) REFERENCES certificate_internal_category (code),
    CONSTRAINT flag_cert_authorization_validity_type_fkey FOREIGN KEY (validity_type) REFERENCES certificate_validity_type (code)
);

CREATE INDEX IF NOT EXISTS flag_cert_auth_cert_code_ix ON flag_cert_authorization (cert_code);

CREATE INDEX IF NOT EXISTS flag_cert_auth_flag_code_ix ON flag_cert_authorization (flag_code);

ALTER TABLE flag_cert_authorization ENABLE ROW LEVEL SECURITY;

CREATE POLICY flag_cert_authorization_read ON flag_cert_authorization FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS flag_ro_agreement (
    id integer GENERATED ALWAYS AS IDENTITY,
    flag_code varchar(3) NOT NULL,
    email varchar(50),
    tel varchar(30),
    fax varchar(30),
    contact varchar(100),
    contract_file varchar(128),
    contract_start date,
    contract_end date,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT flag_ro_agreement_pkey PRIMARY KEY (id),
    CONSTRAINT flag_ro_agreement_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES flag (code) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS flag_ro_agreement_flag_code_ix ON flag_ro_agreement (flag_code);

ALTER TABLE flag_ro_agreement ENABLE ROW LEVEL SECURITY;

CREATE POLICY flag_ro_agreement_read ON flag_ro_agreement FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS notation_group (
    id integer GENERATED ALWAYS AS IDENTITY,
    group_code varchar(50) NOT NULL,
    group_name varchar(200) NOT NULL,
    description text,
    display_order integer DEFAULT 1 NOT NULL,
    separator_before varchar(3) DEFAULT '.',
    separator_within varchar(3) DEFAULT ',',
    min_notations integer DEFAULT 0 NOT NULL,
    max_notations integer,
    is_mandatory boolean GENERATED ALWAYS AS ((min_notations >= 1)) STORED,
    allows_multiple boolean GENERATED ALWAYS AS (((max_notations IS NULL) OR (max_notations > 1))) STORED,
    is_prefix boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT notation_group_pkey PRIMARY KEY (id),
    CONSTRAINT notation_group_group_code_key UNIQUE (group_code)
);

ALTER TABLE notation_group ENABLE ROW LEVEL SECURITY;

CREATE POLICY notation_group_read ON notation_group FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS class_notation (
    id integer GENERATED ALWAYS AS IDENTITY,
    society_code varchar(20) NOT NULL,
    group_id integer,
    notation_code varchar(100) NOT NULL,
    notation_symbol varchar(200),
    notation_name varchar(300) NOT NULL,
    description text,
    is_parameterized boolean DEFAULT false NOT NULL,
    parameter_template varchar(200),
    allowed_parameters jsonb,
    applicable_ship_types text[],
    applicable_rules varchar(500),
    effective_from date,
    superseded_date date,
    superseded_by integer,
    is_active boolean DEFAULT true NOT NULL,
    display_order integer DEFAULT 0 NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT class_notation_pkey PRIMARY KEY (id),
    CONSTRAINT uq_notation_per_society UNIQUE (society_code, notation_code),
    CONSTRAINT class_notation_group_id_fkey FOREIGN KEY (group_id) REFERENCES notation_group (id),
    CONSTRAINT class_notation_society_code_fkey FOREIGN KEY (society_code) REFERENCES classification_society (code),
    CONSTRAINT class_notation_superseded_by_fkey FOREIGN KEY (superseded_by) REFERENCES class_notation (id)
);

CREATE INDEX IF NOT EXISTS class_notation_group_ix ON class_notation (group_id);

CREATE INDEX IF NOT EXISTS class_notation_society_ix ON class_notation (society_code);

CREATE INDEX IF NOT EXISTS class_notation_superseded_ix ON class_notation (superseded_by);

ALTER TABLE class_notation ENABLE ROW LEVEL SECURITY;

CREATE POLICY class_notation_read ON class_notation FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS notation_compatibility (
    id integer GENERATED ALWAYS AS IDENTITY,
    notation_id integer NOT NULL,
    related_notation_id integer NOT NULL,
    compatibility_type compatibility_type_enum NOT NULL,
    description text,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT notation_compatibility_pkey PRIMARY KEY (id),
    CONSTRAINT uq_notation_compat UNIQUE (notation_id, related_notation_id, compatibility_type),
    CONSTRAINT notation_compatibility_notation_id_fkey FOREIGN KEY (notation_id) REFERENCES class_notation (id),
    CONSTRAINT notation_compatibility_related_notation_id_fkey FOREIGN KEY (related_notation_id) REFERENCES class_notation (id),
    CONSTRAINT chk_no_self_prereq CHECK (notation_id <> related_notation_id)
);

CREATE INDEX IF NOT EXISTS notation_compat_notation_ix ON notation_compatibility (notation_id);

CREATE INDEX IF NOT EXISTS notation_compat_related_ix ON notation_compatibility (related_notation_id);

ALTER TABLE notation_compatibility ENABLE ROW LEVEL SECURITY;

CREATE POLICY notation_compatibility_read ON notation_compatibility FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS org_unit_type (
    code text,
    scoping text NOT NULL,
    default_family text,
    CONSTRAINT org_unit_type_pk PRIMARY KEY (code),
    CONSTRAINT org_unit_type_scoping_ck CHECK (scoping IN ('location'::text, 'routed'::text, 'global'::text))
);

ALTER TABLE org_unit_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY org_unit_type_read ON org_unit_type FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS outbox (
    id uuid DEFAULT uuidv7(),
    kind text NOT NULL,
    payload jsonb DEFAULT '{}' NOT NULL,
    status text DEFAULT 'pending' NOT NULL,
    attempts integer DEFAULT 0 NOT NULL,
    max_attempts integer DEFAULT 5 NOT NULL,
    next_at timestamptz DEFAULT now() NOT NULL,
    lease_expires_at timestamptz,
    leased_by text,
    last_error_class text,
    enqueued_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT outbox_pkey PRIMARY KEY (id),
    CONSTRAINT outbox_attempts_ck CHECK (attempts >= 0),
    CONSTRAINT outbox_max_attempts_ck CHECK (max_attempts >= 1),
    CONSTRAINT outbox_status_ck CHECK (status IN ('pending'::text, 'processing'::text, 'done'::text, 'failed'::text, 'dead_letter'::text))
);

CREATE INDEX IF NOT EXISTS outbox_lease_expired_ix ON outbox (lease_expires_at) WHERE (status = 'processing'::text);

CREATE INDEX IF NOT EXISTS outbox_pending_ix ON outbox (next_at) WHERE (status = 'pending'::text);

ALTER TABLE outbox ENABLE ROW LEVEL SECURITY;

CREATE POLICY outbox_worker_admin_all ON outbox TO int_sysadmin, worker USING (true) WITH CHECK (true);

CREATE TABLE IF NOT EXISTS region (
    code text,
    name text NOT NULL,
    CONSTRAINT region_pk PRIMARY KEY (code)
);

ALTER TABLE region ENABLE ROW LEVEL SECURITY;

CREATE POLICY region_read ON region FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS org_unit (
    id uuid DEFAULT uuidv7(),
    code text NOT NULL,
    name text NOT NULL,
    unit_type text NOT NULL,
    parent_id uuid,
    region_code text,
    function_code text,
    level integer DEFAULT 0 NOT NULL,
    path extensions.ltree,
    active boolean DEFAULT true NOT NULL,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    CONSTRAINT org_unit_pk PRIMARY KEY (id),
    CONSTRAINT org_unit_code_uk UNIQUE (code),
    CONSTRAINT org_unit_parent_fk FOREIGN KEY (parent_id) REFERENCES org_unit (id),
    CONSTRAINT org_unit_region_fk FOREIGN KEY (region_code) REFERENCES region (code),
    CONSTRAINT org_unit_type_fk FOREIGN KEY (unit_type) REFERENCES org_unit_type (code),
    CONSTRAINT org_unit_function_ck CHECK ((unit_type = 'ho_department'::text) = (function_code IS NOT NULL)),
    CONSTRAINT org_unit_level_ck CHECK (level >= 0),
    CONSTRAINT org_unit_parent_ck CHECK (parent_id IS DISTINCT FROM id),
    CONSTRAINT org_unit_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid))
);

CREATE INDEX IF NOT EXISTS org_unit_parent_ix ON org_unit (parent_id);

CREATE INDEX IF NOT EXISTS org_unit_path_ix ON org_unit USING gist (path);

CREATE INDEX IF NOT EXISTS org_unit_region_ix ON org_unit (region_code);

ALTER TABLE org_unit ENABLE ROW LEVEL SECURITY;

CREATE POLICY org_unit_read ON org_unit FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS org_unit_coverage (
    id uuid DEFAULT uuidv7(),
    unit_id uuid NOT NULL,
    covered_unit_id uuid NOT NULL,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    set_by uuid NOT NULL,
    reason text NOT NULL,
    CONSTRAINT org_unit_coverage_pk PRIMARY KEY (id),
    CONSTRAINT org_unit_coverage_covered_fk FOREIGN KEY (covered_unit_id) REFERENCES org_unit (id),
    CONSTRAINT org_unit_coverage_unit_fk FOREIGN KEY (unit_id) REFERENCES org_unit (id),
    CONSTRAINT org_unit_coverage_self_ck CHECK (unit_id <> covered_unit_id),
    CONSTRAINT org_unit_coverage_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid)),
    CONSTRAINT org_unit_coverage_ex EXCLUDE USING gist (unit_id WITH =, covered_unit_id WITH =, valid WITH &&)
);

CREATE INDEX IF NOT EXISTS org_unit_coverage_covered_ix ON org_unit_coverage (covered_unit_id);

ALTER TABLE org_unit_coverage ENABLE ROW LEVEL SECURITY;

CREATE POLICY org_unit_coverage_read ON org_unit_coverage FOR SELECT TO int_compliance, int_coordinator, int_manager, int_sysadmin USING (true);

CREATE TABLE IF NOT EXISTS routing_rule (
    id uuid DEFAULT uuidv7(),
    work_type text NOT NULL,
    region_code text,
    handling_unit_id uuid NOT NULL,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    CONSTRAINT routing_rule_pk PRIMARY KEY (id),
    CONSTRAINT routing_rule_handling_fk FOREIGN KEY (handling_unit_id) REFERENCES org_unit (id),
    CONSTRAINT routing_rule_region_fk FOREIGN KEY (region_code) REFERENCES region (code),
    CONSTRAINT routing_rule_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid)),
    CONSTRAINT routing_rule_ex EXCLUDE USING gist (work_type WITH =, COALESCE(region_code, '*'::text) WITH =, valid WITH &&)
);

CREATE INDEX IF NOT EXISTS routing_rule_handling_ix ON routing_rule (handling_unit_id);

ALTER TABLE routing_rule ENABLE ROW LEVEL SECURITY;

CREATE POLICY routing_rule_read ON routing_rule FOR SELECT TO int_compliance, int_coordinator, int_manager, int_sysadmin USING (true);

CREATE TABLE IF NOT EXISTS ship_status (
    code varchar(20),
    name varchar(100) NOT NULL,
    CONSTRAINT ship_status_pkey PRIMARY KEY (code)
);

ALTER TABLE ship_status ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_status_read ON ship_status FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS society_group_rendering (
    id integer GENERATED ALWAYS AS IDENTITY,
    society_code varchar(20) NOT NULL,
    group_id integer NOT NULL,
    separator_before varchar(20),
    separator_within varchar(10),
    prefix varchar(20),
    suffix varchar(20),
    display_order integer NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT society_group_rendering_pkey PRIMARY KEY (id),
    CONSTRAINT uq_society_group_render UNIQUE (society_code, group_id),
    CONSTRAINT society_group_rendering_group_id_fkey FOREIGN KEY (group_id) REFERENCES notation_group (id),
    CONSTRAINT society_group_rendering_society_code_fkey FOREIGN KEY (society_code) REFERENCES classification_society (code)
);

CREATE INDEX IF NOT EXISTS society_group_rendering_group_ix ON society_group_rendering (group_id);

CREATE INDEX IF NOT EXISTS society_group_rendering_society_ix ON society_group_rendering (society_code);

ALTER TABLE society_group_rendering ENABLE ROW LEVEL SECURITY;

CREATE POLICY society_group_rendering_read ON society_group_rendering FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_audit_status (
    code varchar(2),
    name varchar(100) NOT NULL,
    CONSTRAINT survey_audit_status_pkey PRIMARY KEY (code)
);

ALTER TABLE survey_audit_status ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_audit_status_read ON survey_audit_status FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_audit_type (
    code varchar(2),
    name varchar(100) NOT NULL,
    is_scheduled boolean NOT NULL,
    CONSTRAINT survey_audit_type_pkey PRIMARY KEY (code)
);

ALTER TABLE survey_audit_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_audit_type_read ON survey_audit_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_audit_catalog (
    id integer GENERATED ALWAYS AS IDENTITY,
    code varchar(20) NOT NULL,
    name varchar(120) NOT NULL,
    description text,
    item_kind text DEFAULT 'survey' NOT NULL,
    certificate_type_code varchar(10),
    survey_audit_type_code varchar(2),
    fee numeric(9,2),
    period interval,
    window_before interval,
    window_after interval,
    is_statutory boolean DEFAULT false NOT NULL,
    is_mandatory boolean DEFAULT false NOT NULL,
    is_periodical boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT survey_audit_catalog_pkey PRIMARY KEY (id),
    CONSTRAINT survey_audit_catalog_cert_type_kind_uk UNIQUE (certificate_type_code, survey_audit_type_code),
    CONSTRAINT survey_audit_catalog_code_key UNIQUE (code),
    CONSTRAINT survey_audit_catalog_certificate_type_code_fkey FOREIGN KEY (certificate_type_code) REFERENCES certificate_type (code) ON DELETE SET NULL,
    CONSTRAINT survey_audit_catalog_survey_audit_type_code_fkey FOREIGN KEY (survey_audit_type_code) REFERENCES survey_audit_type (code),
    CONSTRAINT survey_audit_catalog_item_kind_check CHECK (item_kind IN ('survey'::text, 'audit'::text, 'doc'::text))
);

CREATE INDEX IF NOT EXISTS survey_audit_catalog_cert_type_ix ON survey_audit_catalog (certificate_type_code);

CREATE INDEX IF NOT EXISTS survey_audit_catalog_type_ix ON survey_audit_catalog (survey_audit_type_code);

ALTER TABLE survey_audit_catalog ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_audit_catalog_read ON survey_audit_catalog FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS checklist_section (
    id integer GENERATED ALWAYS AS IDENTITY,
    survey_catalog_id integer,
    code varchar(50) NOT NULL,
    section_number varchar(20) NOT NULL,
    title text NOT NULL,
    description text,
    is_active boolean DEFAULT true,
    CONSTRAINT checklist_section_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_section_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES survey_audit_catalog (id)
);

CREATE INDEX IF NOT EXISTS checklist_section_catalog_id_ix ON checklist_section (survey_catalog_id);

ALTER TABLE checklist_section ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_section_read ON checklist_section FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS checklist_item (
    id integer GENERATED ALWAYS AS IDENTITY,
    code varchar(100),
    item_number integer NOT NULL,
    section_id integer,
    content varchar(1000),
    description text,
    breakdown_template_node_id integer,
    reg_reference text,
    referenced_item_id integer,
    is_mandatory boolean DEFAULT true NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true,
    CONSTRAINT checklist_item_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_item_breakdown_template_node_id_fkey FOREIGN KEY (breakdown_template_node_id) REFERENCES breakdown_template_node (id) ON DELETE SET NULL,
    CONSTRAINT checklist_item_referenced_item_id_fkey FOREIGN KEY (referenced_item_id) REFERENCES checklist_item (id) ON DELETE CASCADE,
    CONSTRAINT checklist_item_section_id_fkey FOREIGN KEY (section_id) REFERENCES checklist_section (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS checklist_item_ref_item_id_ix ON checklist_item (referenced_item_id);

CREATE INDEX IF NOT EXISTS checklist_item_section_id_ix ON checklist_item (section_id);

CREATE INDEX IF NOT EXISTS checklist_item_tnode_id_ix ON checklist_item (breakdown_template_node_id);

ALTER TABLE checklist_item ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_item_read ON checklist_item FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS checklist_item_particular (
    id integer GENERATED ALWAYS AS IDENTITY,
    checklist_item_id integer NOT NULL,
    attr_key varchar(100) NOT NULL,
    attr_title varchar(300) NOT NULL,
    data_type data_type_enum DEFAULT 'text'::data_type_enum NOT NULL,
    unit varchar(50),
    default_value text,
    selection_options jsonb,
    is_required boolean DEFAULT true NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    description text,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT checklist_item_particular_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_item_particular_checklist_item_id_attr_key_key UNIQUE (checklist_item_id, attr_key),
    CONSTRAINT checklist_item_particular_checklist_item_id_fkey FOREIGN KEY (checklist_item_id) REFERENCES checklist_item (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS checklist_item_part_item_id_ix ON checklist_item_particular (checklist_item_id);

ALTER TABLE checklist_item_particular ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_item_particular_read ON checklist_item_particular FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS flag_survey_authorization (
    id integer GENERATED ALWAYS AS IDENTITY,
    flag_code varchar(3) NOT NULL,
    survey_catalog_id integer NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true,
    CONSTRAINT flag_survey_authorization_pkey PRIMARY KEY (id),
    CONSTRAINT flag_survey_authorization_flag_catalog_uk UNIQUE (flag_code, survey_catalog_id),
    CONSTRAINT flag_survey_authorization_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES flag (code) ON DELETE CASCADE,
    CONSTRAINT flag_survey_authorization_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES survey_audit_catalog (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS flag_survey_auth_catalog_id_ix ON flag_survey_authorization (survey_catalog_id);

CREATE INDEX IF NOT EXISTS flag_survey_auth_flag_code_ix ON flag_survey_authorization (flag_code);

ALTER TABLE flag_survey_authorization ENABLE ROW LEVEL SECURITY;

CREATE POLICY flag_survey_authorization_read ON flag_survey_authorization FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS report_template (
    code varchar(10),
    survey_catalog_id integer NOT NULL,
    name varchar(100) NOT NULL,
    version varchar(20) NOT NULL,
    file_path_rml varchar(255),
    file_path_html varchar(255),
    file_path_pdf varchar(255),
    description text,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true,
    CONSTRAINT report_template_pkey PRIMARY KEY (code),
    CONSTRAINT report_template_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES survey_audit_catalog (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS report_template_catalog_id_ix ON report_template (survey_catalog_id);

ALTER TABLE report_template ENABLE ROW LEVEL SECURITY;

CREATE POLICY report_template_read ON report_template FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_documentation (
    id integer GENERATED ALWAYS AS IDENTITY,
    survey_catalog_id integer NOT NULL,
    code varchar(100),
    description text,
    guidance text,
    remarks text,
    file_path varchar(255),
    is_mandatory boolean DEFAULT true,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true,
    CONSTRAINT survey_documentation_pkey PRIMARY KEY (id),
    CONSTRAINT survey_documentation_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES survey_audit_catalog (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS survey_doc_catalog_id_ix ON survey_documentation (survey_catalog_id);

ALTER TABLE survey_documentation ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_documentation_read ON survey_documentation FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_preparation_section (
    id integer GENERATED ALWAYS AS IDENTITY,
    survey_catalog_id integer NOT NULL,
    code varchar(100),
    category varchar(20),
    content varchar(1000),
    description text,
    guidance text,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true,
    CONSTRAINT survey_preparation_section_pkey PRIMARY KEY (id),
    CONSTRAINT survey_preparation_section_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES survey_audit_catalog (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS survey_prep_section_catalog_id_ix ON survey_preparation_section (survey_catalog_id);

ALTER TABLE survey_preparation_section ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_preparation_section_read ON survey_preparation_section FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_preparation (
    id integer GENERATED ALWAYS AS IDENTITY,
    section_id integer NOT NULL,
    code varchar(100),
    category varchar(2),
    description text,
    guidance text,
    remarks text,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true,
    CONSTRAINT survey_preparation_pkey PRIMARY KEY (id),
    CONSTRAINT survey_preparation_section_id_fkey FOREIGN KEY (section_id) REFERENCES survey_preparation_section (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS survey_prep_section_id_ix ON survey_preparation (section_id);

ALTER TABLE survey_preparation ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_preparation_read ON survey_preparation FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS upload (
    id uuid DEFAULT uuidv7(),
    entity_type text NOT NULL,
    entity_id uuid NOT NULL,
    doc_type text NOT NULL,
    file_name text NOT NULL,
    mime_type text,
    byte_size bigint,
    sha256 bytea,
    quarantine_path text NOT NULL,
    upload_state text DEFAULT 'prepared' NOT NULL,
    scanner_engine text,
    threat_name text,
    scanned_at timestamptz,
    document_version_id uuid,
    expires_at timestamptz NOT NULL,
    finalize_lease_expires_at timestamptz,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT upload_pk PRIMARY KEY (id),
    CONSTRAINT upload_document_version_fk FOREIGN KEY (document_version_id) REFERENCES document_version (id),
    CONSTRAINT upload_byte_size_ck CHECK (byte_size IS NULL OR byte_size >= 0),
    CONSTRAINT upload_clean_version_ck CHECK (upload_state = 'clean'::text AND document_version_id IS NOT NULL OR upload_state <> 'clean'::text AND document_version_id IS NULL),
    CONSTRAINT upload_entity_type_ck CHECK (entity_type = 'survey_request'::text),
    CONSTRAINT upload_expiry_ck CHECK (expires_at > created_at),
    CONSTRAINT upload_sha256_ck CHECK (sha256 IS NULL OR octet_length(sha256) = 32),
    CONSTRAINT upload_state_ck CHECK (upload_state IN ('prepared'::text, 'uploaded'::text, 'finalizing'::text, 'pending_scan'::text, 'clean'::text, 'infected'::text, 'error'::text, 'abandoned'::text)),
    CONSTRAINT upload_verdict_ck CHECK ((upload_state <> ALL (ARRAY['clean'::text, 'infected'::text])) OR scanner_engine IS NOT NULL AND scanned_at IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS upload_entity_ix ON upload (entity_type, entity_id);

CREATE UNIQUE INDEX IF NOT EXISTS upload_path_uk ON upload (quarantine_path);

CREATE INDEX IF NOT EXISTS upload_state_ix ON upload (upload_state, expires_at);

ALTER TABLE upload ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS vessel_type_iacs (
    code varchar(2),
    name varchar(100) NOT NULL,
    CONSTRAINT vessel_type_iacs_pkey PRIMARY KEY (code)
);

ALTER TABLE vessel_type_iacs ENABLE ROW LEVEL SECURITY;

CREATE POLICY vessel_type_iacs_read ON vessel_type_iacs FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS vessel_type_mms (
    code varchar(2),
    name varchar(100) NOT NULL,
    CONSTRAINT vessel_type_mms_pkey PRIMARY KEY (code)
);

ALTER TABLE vessel_type_mms ENABLE ROW LEVEL SECURITY;

CREATE POLICY vessel_type_mms_read ON vessel_type_mms FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE OR REPLACE FUNCTION org_unit_descendants(
    p_roots uuid[]
)
RETURNS TABLE(id uuid)
LANGUAGE sql
STABLE
AS $$
  with recursive d(id) as (
    select unnest(p_roots)
    union
    select u.id
      from core.org_unit u
      join d on u.parent_id = d.id
  )
  select id from d;
$$;

ALTER TABLE breakdown_template_node
ADD CONSTRAINT fk_template_node_parent_same_template FOREIGN KEY (template_id, parent_node_id) REFERENCES breakdown_template_node (template_id, id) ON DELETE CASCADE;

ALTER TABLE upload
ADD CONSTRAINT upload_scanner_fk FOREIGN KEY (scanner_engine) REFERENCES private.approved_scanner_engine (engine);

CREATE POLICY document_version_ext_read ON document_version FOR SELECT TO ext_user USING (private.can_read_document(document_id));

CREATE POLICY document_version_staff_read ON document_version FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (private.can_read_document(document_id));

CREATE POLICY org_unit_ext_read ON org_unit FOR SELECT TO ext_user USING ((unit_type = ANY (ARRAY['station', 'regional_office'])) AND active);

CREATE OR REPLACE TRIGGER breakdown_template_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON breakdown_template
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER breakdown_template_node_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON breakdown_template_node
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER class_notation_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON class_notation
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER document_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON document
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER document_stamp
    BEFORE INSERT OR UPDATE ON document
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER document_version_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON document_version
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER flag_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON flag
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER flag_cert_authorization_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON flag_cert_authorization
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER flag_ro_agreement_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON flag_ro_agreement
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER flag_survey_authorization_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON flag_survey_authorization
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER org_unit_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON org_unit
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER org_unit_coverage_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON org_unit_coverage
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER org_unit_path_cascade
    AFTER UPDATE OF code, parent_id ON org_unit
    FOR EACH ROW
    EXECUTE FUNCTION private.org_unit_path_cascade();

CREATE OR REPLACE TRIGGER org_unit_tree_check
    BEFORE INSERT OR UPDATE ON org_unit
    FOR EACH ROW
    EXECUTE FUNCTION private.org_unit_tree_check();

CREATE OR REPLACE TRIGGER outbox_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON outbox
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER routing_rule_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON routing_rule
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER survey_audit_catalog_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON survey_audit_catalog
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER upload_approved_scanner_tr
    BEFORE INSERT OR UPDATE ON upload
    FOR EACH ROW
    EXECUTE FUNCTION private.enforce_upload_approved_scanner();

CREATE OR REPLACE TRIGGER upload_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON upload
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER upload_stamp
    BEFORE INSERT OR UPDATE ON upload
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

REVOKE EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_finance;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_hr;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_manager;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_viewer;

GRANT SELECT ON TABLE administration_type TO ext_user;

GRANT SELECT ON TABLE administration_type TO int_auditor;

GRANT SELECT ON TABLE administration_type TO int_compliance;

GRANT SELECT ON TABLE administration_type TO int_coordinator;

GRANT SELECT ON TABLE administration_type TO int_finance;

GRANT SELECT ON TABLE administration_type TO int_hr;

GRANT SELECT ON TABLE administration_type TO int_manager;

GRANT SELECT ON TABLE administration_type TO int_surveyor;

GRANT SELECT ON TABLE administration_type TO int_sysadmin;

GRANT SELECT ON TABLE administration_type TO int_viewer;

GRANT SELECT ON TABLE breakdown_template TO ext_user;

GRANT SELECT ON TABLE breakdown_template TO int_auditor;

GRANT SELECT ON TABLE breakdown_template TO int_compliance;

GRANT SELECT ON TABLE breakdown_template TO int_coordinator;

GRANT SELECT ON TABLE breakdown_template TO int_finance;

GRANT SELECT ON TABLE breakdown_template TO int_hr;

GRANT SELECT ON TABLE breakdown_template TO int_manager;

GRANT SELECT ON TABLE breakdown_template TO int_surveyor;

GRANT SELECT ON TABLE breakdown_template TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_template TO int_viewer;

GRANT SELECT ON TABLE breakdown_template_node TO ext_user;

GRANT SELECT ON TABLE breakdown_template_node TO int_auditor;

GRANT SELECT ON TABLE breakdown_template_node TO int_compliance;

GRANT SELECT ON TABLE breakdown_template_node TO int_coordinator;

GRANT SELECT ON TABLE breakdown_template_node TO int_finance;

GRANT SELECT ON TABLE breakdown_template_node TO int_hr;

GRANT SELECT ON TABLE breakdown_template_node TO int_manager;

GRANT SELECT ON TABLE breakdown_template_node TO int_surveyor;

GRANT SELECT ON TABLE breakdown_template_node TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_template_node TO int_viewer;

GRANT SELECT ON TABLE breakdown_template_node_particular TO ext_user;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_auditor;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_compliance;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_coordinator;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_finance;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_hr;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_manager;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_surveyor;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_viewer;

GRANT SELECT ON TABLE certificate_action TO ext_user;

GRANT SELECT ON TABLE certificate_action TO int_auditor;

GRANT SELECT ON TABLE certificate_action TO int_compliance;

GRANT SELECT ON TABLE certificate_action TO int_coordinator;

GRANT SELECT ON TABLE certificate_action TO int_finance;

GRANT SELECT ON TABLE certificate_action TO int_hr;

GRANT SELECT ON TABLE certificate_action TO int_manager;

GRANT SELECT ON TABLE certificate_action TO int_surveyor;

GRANT SELECT ON TABLE certificate_action TO int_sysadmin;

GRANT SELECT ON TABLE certificate_action TO int_viewer;

GRANT SELECT ON TABLE certificate_category TO ext_user;

GRANT SELECT ON TABLE certificate_category TO int_auditor;

GRANT SELECT ON TABLE certificate_category TO int_compliance;

GRANT SELECT ON TABLE certificate_category TO int_coordinator;

GRANT SELECT ON TABLE certificate_category TO int_finance;

GRANT SELECT ON TABLE certificate_category TO int_hr;

GRANT SELECT ON TABLE certificate_category TO int_manager;

GRANT SELECT ON TABLE certificate_category TO int_surveyor;

GRANT SELECT ON TABLE certificate_category TO int_sysadmin;

GRANT SELECT ON TABLE certificate_category TO int_viewer;

GRANT SELECT ON TABLE certificate_internal_category TO ext_user;

GRANT SELECT ON TABLE certificate_internal_category TO int_auditor;

GRANT SELECT ON TABLE certificate_internal_category TO int_compliance;

GRANT SELECT ON TABLE certificate_internal_category TO int_coordinator;

GRANT SELECT ON TABLE certificate_internal_category TO int_finance;

GRANT SELECT ON TABLE certificate_internal_category TO int_hr;

GRANT SELECT ON TABLE certificate_internal_category TO int_manager;

GRANT SELECT ON TABLE certificate_internal_category TO int_surveyor;

GRANT SELECT ON TABLE certificate_internal_category TO int_sysadmin;

GRANT SELECT ON TABLE certificate_internal_category TO int_viewer;

GRANT SELECT ON TABLE certificate_status TO ext_user;

GRANT SELECT ON TABLE certificate_status TO int_auditor;

GRANT SELECT ON TABLE certificate_status TO int_compliance;

GRANT SELECT ON TABLE certificate_status TO int_coordinator;

GRANT SELECT ON TABLE certificate_status TO int_finance;

GRANT SELECT ON TABLE certificate_status TO int_hr;

GRANT SELECT ON TABLE certificate_status TO int_manager;

GRANT SELECT ON TABLE certificate_status TO int_surveyor;

GRANT SELECT ON TABLE certificate_status TO int_sysadmin;

GRANT SELECT ON TABLE certificate_status TO int_viewer;

GRANT SELECT ON TABLE certificate_template TO ext_user;

GRANT SELECT ON TABLE certificate_template TO int_auditor;

GRANT SELECT ON TABLE certificate_template TO int_compliance;

GRANT SELECT ON TABLE certificate_template TO int_coordinator;

GRANT SELECT ON TABLE certificate_template TO int_finance;

GRANT SELECT ON TABLE certificate_template TO int_hr;

GRANT SELECT ON TABLE certificate_template TO int_manager;

GRANT SELECT ON TABLE certificate_template TO int_surveyor;

GRANT SELECT ON TABLE certificate_template TO int_sysadmin;

GRANT SELECT ON TABLE certificate_template TO int_viewer;

GRANT SELECT ON TABLE certificate_type TO ext_user;

GRANT SELECT ON TABLE certificate_type TO int_auditor;

GRANT SELECT ON TABLE certificate_type TO int_compliance;

GRANT SELECT ON TABLE certificate_type TO int_coordinator;

GRANT SELECT ON TABLE certificate_type TO int_finance;

GRANT SELECT ON TABLE certificate_type TO int_hr;

GRANT SELECT ON TABLE certificate_type TO int_manager;

GRANT SELECT ON TABLE certificate_type TO int_surveyor;

GRANT SELECT ON TABLE certificate_type TO int_sysadmin;

GRANT SELECT ON TABLE certificate_type TO int_viewer;

GRANT SELECT ON TABLE certificate_validity_type TO ext_user;

GRANT SELECT ON TABLE certificate_validity_type TO int_auditor;

GRANT SELECT ON TABLE certificate_validity_type TO int_compliance;

GRANT SELECT ON TABLE certificate_validity_type TO int_coordinator;

GRANT SELECT ON TABLE certificate_validity_type TO int_finance;

GRANT SELECT ON TABLE certificate_validity_type TO int_hr;

GRANT SELECT ON TABLE certificate_validity_type TO int_manager;

GRANT SELECT ON TABLE certificate_validity_type TO int_surveyor;

GRANT SELECT ON TABLE certificate_validity_type TO int_sysadmin;

GRANT SELECT ON TABLE certificate_validity_type TO int_viewer;

GRANT SELECT ON TABLE checklist_item TO ext_user;

GRANT SELECT ON TABLE checklist_item TO int_auditor;

GRANT SELECT ON TABLE checklist_item TO int_compliance;

GRANT SELECT ON TABLE checklist_item TO int_coordinator;

GRANT SELECT ON TABLE checklist_item TO int_finance;

GRANT SELECT ON TABLE checklist_item TO int_hr;

GRANT SELECT ON TABLE checklist_item TO int_manager;

GRANT SELECT ON TABLE checklist_item TO int_surveyor;

GRANT SELECT ON TABLE checklist_item TO int_sysadmin;

GRANT SELECT ON TABLE checklist_item TO int_viewer;

GRANT SELECT ON TABLE checklist_item_particular TO ext_user;

GRANT SELECT ON TABLE checklist_item_particular TO int_auditor;

GRANT SELECT ON TABLE checklist_item_particular TO int_compliance;

GRANT SELECT ON TABLE checklist_item_particular TO int_coordinator;

GRANT SELECT ON TABLE checklist_item_particular TO int_finance;

GRANT SELECT ON TABLE checklist_item_particular TO int_hr;

GRANT SELECT ON TABLE checklist_item_particular TO int_manager;

GRANT SELECT ON TABLE checklist_item_particular TO int_surveyor;

GRANT SELECT ON TABLE checklist_item_particular TO int_sysadmin;

GRANT SELECT ON TABLE checklist_item_particular TO int_viewer;

GRANT SELECT ON TABLE checklist_result TO ext_user;

GRANT SELECT ON TABLE checklist_result TO int_auditor;

GRANT SELECT ON TABLE checklist_result TO int_compliance;

GRANT SELECT ON TABLE checklist_result TO int_coordinator;

GRANT SELECT ON TABLE checklist_result TO int_finance;

GRANT SELECT ON TABLE checklist_result TO int_hr;

GRANT SELECT ON TABLE checklist_result TO int_manager;

GRANT SELECT ON TABLE checklist_result TO int_surveyor;

GRANT SELECT ON TABLE checklist_result TO int_sysadmin;

GRANT SELECT ON TABLE checklist_result TO int_viewer;

GRANT SELECT ON TABLE checklist_section TO ext_user;

GRANT SELECT ON TABLE checklist_section TO int_auditor;

GRANT SELECT ON TABLE checklist_section TO int_compliance;

GRANT SELECT ON TABLE checklist_section TO int_coordinator;

GRANT SELECT ON TABLE checklist_section TO int_finance;

GRANT SELECT ON TABLE checklist_section TO int_hr;

GRANT SELECT ON TABLE checklist_section TO int_manager;

GRANT SELECT ON TABLE checklist_section TO int_surveyor;

GRANT SELECT ON TABLE checklist_section TO int_sysadmin;

GRANT SELECT ON TABLE checklist_section TO int_viewer;

GRANT SELECT ON TABLE class_notation TO ext_user;

GRANT SELECT ON TABLE class_notation TO int_auditor;

GRANT SELECT ON TABLE class_notation TO int_compliance;

GRANT SELECT ON TABLE class_notation TO int_coordinator;

GRANT SELECT ON TABLE class_notation TO int_finance;

GRANT SELECT ON TABLE class_notation TO int_hr;

GRANT SELECT ON TABLE class_notation TO int_manager;

GRANT SELECT ON TABLE class_notation TO int_surveyor;

GRANT SELECT ON TABLE class_notation TO int_sysadmin;

GRANT SELECT ON TABLE class_notation TO int_viewer;

GRANT SELECT ON TABLE class_status TO ext_user;

GRANT SELECT ON TABLE class_status TO int_auditor;

GRANT SELECT ON TABLE class_status TO int_compliance;

GRANT SELECT ON TABLE class_status TO int_coordinator;

GRANT SELECT ON TABLE class_status TO int_finance;

GRANT SELECT ON TABLE class_status TO int_hr;

GRANT SELECT ON TABLE class_status TO int_manager;

GRANT SELECT ON TABLE class_status TO int_surveyor;

GRANT SELECT ON TABLE class_status TO int_sysadmin;

GRANT SELECT ON TABLE class_status TO int_viewer;

GRANT SELECT ON TABLE classification_society TO ext_user;

GRANT SELECT ON TABLE classification_society TO int_auditor;

GRANT SELECT ON TABLE classification_society TO int_compliance;

GRANT SELECT ON TABLE classification_society TO int_coordinator;

GRANT SELECT ON TABLE classification_society TO int_finance;

GRANT SELECT ON TABLE classification_society TO int_hr;

GRANT SELECT ON TABLE classification_society TO int_manager;

GRANT SELECT ON TABLE classification_society TO int_surveyor;

GRANT SELECT ON TABLE classification_society TO int_sysadmin;

GRANT SELECT ON TABLE classification_society TO int_viewer;

GRANT SELECT ON TABLE document TO ext_user;

GRANT SELECT ON TABLE document TO int_auditor;

GRANT SELECT ON TABLE document TO int_compliance;

GRANT SELECT ON TABLE document TO int_coordinator;

GRANT SELECT ON TABLE document TO int_finance;

GRANT SELECT ON TABLE document TO int_hr;

GRANT SELECT ON TABLE document TO int_manager;

GRANT SELECT ON TABLE document TO int_surveyor;

GRANT SELECT ON TABLE document TO int_sysadmin;

GRANT SELECT ON TABLE document TO int_viewer;

GRANT SELECT ON TABLE document_version TO ext_user;

GRANT SELECT ON TABLE document_version TO int_auditor;

GRANT SELECT ON TABLE document_version TO int_compliance;

GRANT SELECT ON TABLE document_version TO int_coordinator;

GRANT SELECT ON TABLE document_version TO int_finance;

GRANT SELECT ON TABLE document_version TO int_hr;

GRANT SELECT ON TABLE document_version TO int_manager;

GRANT SELECT ON TABLE document_version TO int_surveyor;

GRANT SELECT ON TABLE document_version TO int_sysadmin;

GRANT SELECT ON TABLE document_version TO int_viewer;

GRANT SELECT ON TABLE finding_status TO ext_user;

GRANT SELECT ON TABLE finding_status TO int_auditor;

GRANT SELECT ON TABLE finding_status TO int_compliance;

GRANT SELECT ON TABLE finding_status TO int_coordinator;

GRANT SELECT ON TABLE finding_status TO int_finance;

GRANT SELECT ON TABLE finding_status TO int_hr;

GRANT SELECT ON TABLE finding_status TO int_manager;

GRANT SELECT ON TABLE finding_status TO int_surveyor;

GRANT SELECT ON TABLE finding_status TO int_sysadmin;

GRANT SELECT ON TABLE finding_status TO int_viewer;

GRANT SELECT ON TABLE finding_type TO ext_user;

GRANT SELECT ON TABLE finding_type TO int_auditor;

GRANT SELECT ON TABLE finding_type TO int_compliance;

GRANT SELECT ON TABLE finding_type TO int_coordinator;

GRANT SELECT ON TABLE finding_type TO int_finance;

GRANT SELECT ON TABLE finding_type TO int_hr;

GRANT SELECT ON TABLE finding_type TO int_manager;

GRANT SELECT ON TABLE finding_type TO int_surveyor;

GRANT SELECT ON TABLE finding_type TO int_sysadmin;

GRANT SELECT ON TABLE finding_type TO int_viewer;

GRANT SELECT ON TABLE flag TO ext_user;

GRANT SELECT ON TABLE flag TO int_auditor;

GRANT SELECT ON TABLE flag TO int_compliance;

GRANT SELECT ON TABLE flag TO int_coordinator;

GRANT SELECT ON TABLE flag TO int_finance;

GRANT SELECT ON TABLE flag TO int_hr;

GRANT SELECT ON TABLE flag TO int_manager;

GRANT SELECT ON TABLE flag TO int_surveyor;

GRANT SELECT ON TABLE flag TO int_sysadmin;

GRANT SELECT ON TABLE flag TO int_viewer;

GRANT SELECT ON TABLE flag_cert_authorization TO ext_user;

GRANT SELECT ON TABLE flag_cert_authorization TO int_auditor;

GRANT SELECT ON TABLE flag_cert_authorization TO int_compliance;

GRANT SELECT ON TABLE flag_cert_authorization TO int_coordinator;

GRANT SELECT ON TABLE flag_cert_authorization TO int_finance;

GRANT SELECT ON TABLE flag_cert_authorization TO int_hr;

GRANT SELECT ON TABLE flag_cert_authorization TO int_manager;

GRANT SELECT ON TABLE flag_cert_authorization TO int_surveyor;

GRANT SELECT ON TABLE flag_cert_authorization TO int_sysadmin;

GRANT SELECT ON TABLE flag_cert_authorization TO int_viewer;

GRANT SELECT ON TABLE flag_ro_agreement TO int_auditor;

GRANT SELECT ON TABLE flag_ro_agreement TO int_compliance;

GRANT SELECT ON TABLE flag_ro_agreement TO int_coordinator;

GRANT SELECT ON TABLE flag_ro_agreement TO int_finance;

GRANT SELECT ON TABLE flag_ro_agreement TO int_hr;

GRANT SELECT ON TABLE flag_ro_agreement TO int_manager;

GRANT SELECT ON TABLE flag_ro_agreement TO int_surveyor;

GRANT SELECT ON TABLE flag_ro_agreement TO int_sysadmin;

GRANT SELECT ON TABLE flag_ro_agreement TO int_viewer;

GRANT SELECT ON TABLE flag_survey_authorization TO ext_user;

GRANT SELECT ON TABLE flag_survey_authorization TO int_auditor;

GRANT SELECT ON TABLE flag_survey_authorization TO int_compliance;

GRANT SELECT ON TABLE flag_survey_authorization TO int_coordinator;

GRANT SELECT ON TABLE flag_survey_authorization TO int_finance;

GRANT SELECT ON TABLE flag_survey_authorization TO int_hr;

GRANT SELECT ON TABLE flag_survey_authorization TO int_manager;

GRANT SELECT ON TABLE flag_survey_authorization TO int_surveyor;

GRANT SELECT ON TABLE flag_survey_authorization TO int_sysadmin;

GRANT SELECT ON TABLE flag_survey_authorization TO int_viewer;

GRANT SELECT ON TABLE notation_compatibility TO ext_user;

GRANT SELECT ON TABLE notation_compatibility TO int_auditor;

GRANT SELECT ON TABLE notation_compatibility TO int_compliance;

GRANT SELECT ON TABLE notation_compatibility TO int_coordinator;

GRANT SELECT ON TABLE notation_compatibility TO int_finance;

GRANT SELECT ON TABLE notation_compatibility TO int_hr;

GRANT SELECT ON TABLE notation_compatibility TO int_manager;

GRANT SELECT ON TABLE notation_compatibility TO int_surveyor;

GRANT SELECT ON TABLE notation_compatibility TO int_sysadmin;

GRANT SELECT ON TABLE notation_compatibility TO int_viewer;

GRANT SELECT ON TABLE notation_group TO ext_user;

GRANT SELECT ON TABLE notation_group TO int_auditor;

GRANT SELECT ON TABLE notation_group TO int_compliance;

GRANT SELECT ON TABLE notation_group TO int_coordinator;

GRANT SELECT ON TABLE notation_group TO int_finance;

GRANT SELECT ON TABLE notation_group TO int_hr;

GRANT SELECT ON TABLE notation_group TO int_manager;

GRANT SELECT ON TABLE notation_group TO int_surveyor;

GRANT SELECT ON TABLE notation_group TO int_sysadmin;

GRANT SELECT ON TABLE notation_group TO int_viewer;

GRANT SELECT ON TABLE org_unit TO ext_user;

GRANT SELECT ON TABLE org_unit TO int_auditor;

GRANT SELECT ON TABLE org_unit TO int_compliance;

GRANT SELECT ON TABLE org_unit TO int_coordinator;

GRANT SELECT ON TABLE org_unit TO int_finance;

GRANT SELECT ON TABLE org_unit TO int_hr;

GRANT SELECT ON TABLE org_unit TO int_manager;

GRANT SELECT ON TABLE org_unit TO int_surveyor;

GRANT SELECT ON TABLE org_unit TO int_sysadmin;

GRANT SELECT ON TABLE org_unit TO int_viewer;

GRANT SELECT ON TABLE org_unit_coverage TO int_auditor;

GRANT SELECT ON TABLE org_unit_coverage TO int_compliance;

GRANT SELECT ON TABLE org_unit_coverage TO int_coordinator;

GRANT SELECT ON TABLE org_unit_coverage TO int_finance;

GRANT SELECT ON TABLE org_unit_coverage TO int_hr;

GRANT SELECT ON TABLE org_unit_coverage TO int_manager;

GRANT SELECT ON TABLE org_unit_coverage TO int_surveyor;

GRANT SELECT ON TABLE org_unit_coverage TO int_sysadmin;

GRANT SELECT ON TABLE org_unit_coverage TO int_viewer;

GRANT SELECT ON TABLE org_unit_type TO int_auditor;

GRANT SELECT ON TABLE org_unit_type TO int_compliance;

GRANT SELECT ON TABLE org_unit_type TO int_coordinator;

GRANT SELECT ON TABLE org_unit_type TO int_finance;

GRANT SELECT ON TABLE org_unit_type TO int_hr;

GRANT SELECT ON TABLE org_unit_type TO int_manager;

GRANT SELECT ON TABLE org_unit_type TO int_surveyor;

GRANT SELECT ON TABLE org_unit_type TO int_sysadmin;

GRANT SELECT ON TABLE org_unit_type TO int_viewer;

GRANT SELECT ON TABLE region TO int_auditor;

GRANT SELECT ON TABLE region TO int_compliance;

GRANT SELECT ON TABLE region TO int_coordinator;

GRANT SELECT ON TABLE region TO int_finance;

GRANT SELECT ON TABLE region TO int_hr;

GRANT SELECT ON TABLE region TO int_manager;

GRANT SELECT ON TABLE region TO int_surveyor;

GRANT SELECT ON TABLE region TO int_sysadmin;

GRANT SELECT ON TABLE region TO int_viewer;

GRANT SELECT ON TABLE report_template TO ext_user;

GRANT SELECT ON TABLE report_template TO int_auditor;

GRANT SELECT ON TABLE report_template TO int_compliance;

GRANT SELECT ON TABLE report_template TO int_coordinator;

GRANT SELECT ON TABLE report_template TO int_finance;

GRANT SELECT ON TABLE report_template TO int_hr;

GRANT SELECT ON TABLE report_template TO int_manager;

GRANT SELECT ON TABLE report_template TO int_surveyor;

GRANT SELECT ON TABLE report_template TO int_sysadmin;

GRANT SELECT ON TABLE report_template TO int_viewer;

GRANT SELECT ON TABLE routing_rule TO int_auditor;

GRANT SELECT ON TABLE routing_rule TO int_compliance;

GRANT SELECT ON TABLE routing_rule TO int_coordinator;

GRANT SELECT ON TABLE routing_rule TO int_finance;

GRANT SELECT ON TABLE routing_rule TO int_hr;

GRANT SELECT ON TABLE routing_rule TO int_manager;

GRANT SELECT ON TABLE routing_rule TO int_surveyor;

GRANT SELECT ON TABLE routing_rule TO int_sysadmin;

GRANT SELECT ON TABLE routing_rule TO int_viewer;

GRANT SELECT ON TABLE ship_status TO ext_user;

GRANT SELECT ON TABLE ship_status TO int_auditor;

GRANT SELECT ON TABLE ship_status TO int_compliance;

GRANT SELECT ON TABLE ship_status TO int_coordinator;

GRANT SELECT ON TABLE ship_status TO int_finance;

GRANT SELECT ON TABLE ship_status TO int_hr;

GRANT SELECT ON TABLE ship_status TO int_manager;

GRANT SELECT ON TABLE ship_status TO int_surveyor;

GRANT SELECT ON TABLE ship_status TO int_sysadmin;

GRANT SELECT ON TABLE ship_status TO int_viewer;

GRANT SELECT ON TABLE society_group_rendering TO ext_user;

GRANT SELECT ON TABLE society_group_rendering TO int_auditor;

GRANT SELECT ON TABLE society_group_rendering TO int_compliance;

GRANT SELECT ON TABLE society_group_rendering TO int_coordinator;

GRANT SELECT ON TABLE society_group_rendering TO int_finance;

GRANT SELECT ON TABLE society_group_rendering TO int_hr;

GRANT SELECT ON TABLE society_group_rendering TO int_manager;

GRANT SELECT ON TABLE society_group_rendering TO int_surveyor;

GRANT SELECT ON TABLE society_group_rendering TO int_sysadmin;

GRANT SELECT ON TABLE society_group_rendering TO int_viewer;

GRANT SELECT ON TABLE survey_audit_catalog TO ext_user;

GRANT SELECT ON TABLE survey_audit_catalog TO int_auditor;

GRANT SELECT ON TABLE survey_audit_catalog TO int_compliance;

GRANT SELECT ON TABLE survey_audit_catalog TO int_coordinator;

GRANT SELECT ON TABLE survey_audit_catalog TO int_finance;

GRANT SELECT ON TABLE survey_audit_catalog TO int_hr;

GRANT SELECT ON TABLE survey_audit_catalog TO int_manager;

GRANT SELECT ON TABLE survey_audit_catalog TO int_surveyor;

GRANT SELECT ON TABLE survey_audit_catalog TO int_sysadmin;

GRANT SELECT ON TABLE survey_audit_catalog TO int_viewer;

GRANT SELECT ON TABLE survey_audit_status TO ext_user;

GRANT SELECT ON TABLE survey_audit_status TO int_auditor;

GRANT SELECT ON TABLE survey_audit_status TO int_compliance;

GRANT SELECT ON TABLE survey_audit_status TO int_coordinator;

GRANT SELECT ON TABLE survey_audit_status TO int_finance;

GRANT SELECT ON TABLE survey_audit_status TO int_hr;

GRANT SELECT ON TABLE survey_audit_status TO int_manager;

GRANT SELECT ON TABLE survey_audit_status TO int_surveyor;

GRANT SELECT ON TABLE survey_audit_status TO int_sysadmin;

GRANT SELECT ON TABLE survey_audit_status TO int_viewer;

GRANT SELECT ON TABLE survey_audit_type TO ext_user;

GRANT SELECT ON TABLE survey_audit_type TO int_auditor;

GRANT SELECT ON TABLE survey_audit_type TO int_compliance;

GRANT SELECT ON TABLE survey_audit_type TO int_coordinator;

GRANT SELECT ON TABLE survey_audit_type TO int_finance;

GRANT SELECT ON TABLE survey_audit_type TO int_hr;

GRANT SELECT ON TABLE survey_audit_type TO int_manager;

GRANT SELECT ON TABLE survey_audit_type TO int_surveyor;

GRANT SELECT ON TABLE survey_audit_type TO int_sysadmin;

GRANT SELECT ON TABLE survey_audit_type TO int_viewer;

GRANT SELECT ON TABLE survey_documentation TO ext_user;

GRANT SELECT ON TABLE survey_documentation TO int_auditor;

GRANT SELECT ON TABLE survey_documentation TO int_compliance;

GRANT SELECT ON TABLE survey_documentation TO int_coordinator;

GRANT SELECT ON TABLE survey_documentation TO int_finance;

GRANT SELECT ON TABLE survey_documentation TO int_hr;

GRANT SELECT ON TABLE survey_documentation TO int_manager;

GRANT SELECT ON TABLE survey_documentation TO int_surveyor;

GRANT SELECT ON TABLE survey_documentation TO int_sysadmin;

GRANT SELECT ON TABLE survey_documentation TO int_viewer;

GRANT SELECT ON TABLE survey_preparation TO ext_user;

GRANT SELECT ON TABLE survey_preparation TO int_auditor;

GRANT SELECT ON TABLE survey_preparation TO int_compliance;

GRANT SELECT ON TABLE survey_preparation TO int_coordinator;

GRANT SELECT ON TABLE survey_preparation TO int_finance;

GRANT SELECT ON TABLE survey_preparation TO int_hr;

GRANT SELECT ON TABLE survey_preparation TO int_manager;

GRANT SELECT ON TABLE survey_preparation TO int_surveyor;

GRANT SELECT ON TABLE survey_preparation TO int_sysadmin;

GRANT SELECT ON TABLE survey_preparation TO int_viewer;

GRANT SELECT ON TABLE survey_preparation_section TO ext_user;

GRANT SELECT ON TABLE survey_preparation_section TO int_auditor;

GRANT SELECT ON TABLE survey_preparation_section TO int_compliance;

GRANT SELECT ON TABLE survey_preparation_section TO int_coordinator;

GRANT SELECT ON TABLE survey_preparation_section TO int_finance;

GRANT SELECT ON TABLE survey_preparation_section TO int_hr;

GRANT SELECT ON TABLE survey_preparation_section TO int_manager;

GRANT SELECT ON TABLE survey_preparation_section TO int_surveyor;

GRANT SELECT ON TABLE survey_preparation_section TO int_sysadmin;

GRANT SELECT ON TABLE survey_preparation_section TO int_viewer;

GRANT SELECT ON TABLE vessel_type_iacs TO ext_user;

GRANT SELECT ON TABLE vessel_type_iacs TO int_auditor;

GRANT SELECT ON TABLE vessel_type_iacs TO int_compliance;

GRANT SELECT ON TABLE vessel_type_iacs TO int_coordinator;

GRANT SELECT ON TABLE vessel_type_iacs TO int_finance;

GRANT SELECT ON TABLE vessel_type_iacs TO int_hr;

GRANT SELECT ON TABLE vessel_type_iacs TO int_manager;

GRANT SELECT ON TABLE vessel_type_iacs TO int_surveyor;

GRANT SELECT ON TABLE vessel_type_iacs TO int_sysadmin;

GRANT SELECT ON TABLE vessel_type_iacs TO int_viewer;

GRANT SELECT ON TABLE vessel_type_mms TO ext_user;

GRANT SELECT ON TABLE vessel_type_mms TO int_auditor;

GRANT SELECT ON TABLE vessel_type_mms TO int_compliance;

GRANT SELECT ON TABLE vessel_type_mms TO int_coordinator;

GRANT SELECT ON TABLE vessel_type_mms TO int_finance;

GRANT SELECT ON TABLE vessel_type_mms TO int_hr;

GRANT SELECT ON TABLE vessel_type_mms TO int_manager;

GRANT SELECT ON TABLE vessel_type_mms TO int_surveyor;

GRANT SELECT ON TABLE vessel_type_mms TO int_sysadmin;

GRANT SELECT ON TABLE vessel_type_mms TO int_viewer;
