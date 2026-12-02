-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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

REVOKE EXECUTE ON FUNCTION upload_mark_verdict_by_path(p_quarantine_path text, p_state text, p_engine text, p_threat text, p_doc_version_id uuid) FROM PUBLIC;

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

  select * into v_job
    from core.outbox
   where id = p_job_id
     and status = 'processing'
     and (p_worker_id is null or leased_by = p_worker_id)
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
  if exists (
    select 1 from iam.break_glass_account b
     where b.user_id = v_sub
       and (
         not b.enabled
         or (b.valid_until is not null and now() >= b.valid_until)
         or (c ->> 'src' = 'break_glass' and (b.valid_until is null or now() >= b.valid_until))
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
    for update skip locked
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
    for update skip locked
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
          u.upload_state in ('uploaded', 'finalizing', 'error')
          and u.created_at < clock_timestamp() - p_retention_interval
        )
        or (
          u.upload_state = 'pending_scan'
          and u.created_at < clock_timestamp() - p_retention_interval
          and not exists (
            select 1 from core.document_version dv
             where dv.storage_path = u.quarantine_path
               and dv.scan_status = 'pending'
          )
        )
     for update skip locked
  ),
  updated as (
    update core.upload u
       set upload_state = 'abandoned',
           updated_at = clock_timestamp(),
           updated_by = coalesce(private.uid(), (select created_by from expired where id = u.id))
      from expired e
     where u.id = e.id
     returning u.id, u.quarantine_path, encode(u.sha256, 'hex') as sha256, u.byte_size, u.upload_state
  )
  select * from updated;
end;
$$;

GRANT EXECUTE ON FUNCTION upload_mark_verdict_by_path(p_quarantine_path text, p_state text, p_engine text, p_threat text, p_doc_version_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION upload_mark_verdict_by_path(p_quarantine_path text, p_state text, p_engine text, p_threat text, p_doc_version_id uuid) TO worker;

-- ===== schema: auth  (pgschema 1.14.1) =====

set local search_path = auth;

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
  v_status text;
  v_email text;
begin
  if p_hash is null or length(p_hash) < 20 then
    raise exception 'invalid_password_hash' using errcode = '22023';
  end if;
  select user_id into v_user
    from iam.session
   where id = p_sid
     and revoked_at is null
     and idle_expires_at > now()
     and expires_at > now();
  if v_user is null then
    raise exception 'session_not_found' using errcode = '42501';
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

CREATE OR REPLACE FUNCTION upload_get_state(
    p_upload_id uuid
)
RETURNS TABLE(id uuid, entity_type text, entity_id uuid, doc_type text, file_name text, quarantine_path text, upload_state text, created_by uuid)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  return query
  select u.id, u.entity_type, u.entity_id, u.doc_type, u.file_name,
         u.quarantine_path, u.upload_state, u.created_by
    from core.upload u
   where u.id = p_upload_id;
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
  update core.upload
     set upload_state = 'uploaded',
         sha256 = p_sha256,
         byte_size = p_byte_size,
         mime_type = p_mime_type,
         updated_at = clock_timestamp(),
         updated_by = coalesce(created_by, updated_by)
   where id = p_upload_id
     and upload_state = 'prepared';

  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception 'upload_not_found_or_invalid_state' using errcode = '42501';
  end if;
end;
$$;

REVOKE EXECUTE ON FUNCTION change_password(p_sid uuid, p_hash text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_get_state(p_upload_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION is_throttled(
    p_login_name text,
    p_ip inet,
    p_window interval DEFAULT '00:15:00'::interval,
    p_max_attempts integer DEFAULT 5
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select count(*) >= p_max_attempts
    from iam.login_attempt a
   where a.at > now() - p_window
     and a.outcome = 'failure'
     and coalesce(a.reason, '') <> 'throttled'
     and (a.login_name = lower(p_login_name) or a.client_ip = p_ip);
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
  insert into iam.login_attempt (login_name, client_ip, outcome, reason)
  values (lower(p_login_name), p_ip, p_outcome, p_reason);

  if p_outcome = 'failure' and coalesce(p_reason, '') <> 'throttled' then
    select count(*) into v_count
      from iam.login_attempt a
     where a.at > now() - interval '15 minutes'
       and a.outcome = 'failure'
       and coalesce(a.reason, '') <> 'throttled'
       and (a.login_name = lower(p_login_name) or a.client_ip = p_ip);

    if v_count = 5 then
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
    select count(*) into v_recent_ip
      from audit_trail.event
     where event_type = 'auth.password.reset_requested'
       and occurred_at > now() - interval '15 minutes'
       and client_ip = p_client_ip;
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

  perform auth.log_event(
    'auth.password.reset_requested',
    'success',
    v_user_id,
    jsonb_build_object('client_ip', p_client_ip::text)
  );
end;
$$;

CREATE OR REPLACE FUNCTION set_password(
    p_credential text,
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
  v_consumed jsonb;
  v_status text;
  v_email text;
  v_is_reset boolean := false;
begin
  if p_hash is null or length(p_hash) < 20 then
    raise exception 'invalid_password_hash' using errcode = '22023';
  end if;
  if p_credential is null or p_credential !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_token' using errcode = '42501';
  end if;
  v_consumed := auth.token_consume('password_reset', p_credential);
  if v_consumed is not null then
    v_is_reset := true;
  else
    v_consumed := auth.token_consume('invite', p_credential);
  end if;
  if v_consumed is null then
    raise exception 'invalid_token' using errcode = '42501';
  end if;
  v_user := (v_consumed ->> 'user_id')::uuid;
  select status, email into v_status, v_email from iam.app_user where id = v_user and kind = 'external';
  if not found then
    raise exception 'external_user_required' using errcode = '42501';
  end if;
  if v_status not in ('invited', 'active') then
    raise exception 'user_inactive' using errcode = '42501';
  end if;
  insert into iam.password_credential (user_id, hash)
  values (v_user, p_hash)
  on conflict (user_id) do update set hash = excluded.hash, set_at = now();
  if v_status = 'invited' then
    update iam.app_user
       set status = 'active',
           email_verified_at = coalesce(email_verified_at, now())
     where id = v_user;
    perform auth.log_event('auth.invite.accepted', 'success', v_user, '{}'::jsonb);
  end if;
  perform auth.log_event('auth.password.set', 'success', v_user, jsonb_build_object('method', 'password'));
  if v_is_reset then
    perform auth.log_event('auth.password.reset_completed', 'success', v_user, '{}'::jsonb);
  end if;
  update iam.session
     set revoked_at = now(), revoke_reason = case when v_is_reset then 'password_reset' else 'password_changed' end
   where user_id = v_user and revoked_at is null;
  return jsonb_build_object('user_id', v_user, 'email', v_email);
end;
$$;

GRANT EXECUTE ON FUNCTION change_password(p_sid uuid, p_hash text) TO auth_gateway;

GRANT EXECUTE ON FUNCTION upload_get_state(p_upload_id uuid) TO auth_gateway;

GRANT EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) TO auth_gateway;

-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

ALTER TABLE qual.staff_qualification
ADD CONSTRAINT staff_qualification_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid)) NOT VALID;

ALTER TABLE qual.staff_qualification VALIDATE CONSTRAINT staff_qualification_valid_bounds_ck;

ALTER TABLE staff_qualification DROP CONSTRAINT staff_qualification_ex;

ALTER TABLE staff_qualification
ADD CONSTRAINT staff_qualification_ex EXCLUDE USING gist (user_id WITH =, qualification_code WITH =, valid WITH &&) WHERE (revoked_at IS NULL);

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION upload_claim_for_finalize(
    p_upload_id uuid,
    p_entity_type text,
    p_entity_id uuid,
    p_doc_type text,
    p_quarantine_path text
)
RETURNS TABLE(id uuid, entity_type text, entity_id uuid, doc_type text, file_name text, quarantine_path text, upload_state text, created_by uuid)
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
         updated_at = clock_timestamp(),
         updated_by = private.uid()
   where u.id = p_upload_id
     and u.upload_state = 'uploaded'
     and (u.created_by = private.uid() or private.active_role() = 'int_sysadmin')
     and u.entity_type = p_entity_type
     and u.entity_id = p_entity_id
     and u.doc_type = p_doc_type
     and u.quarantine_path = p_quarantine_path
   returning u.id, u.entity_type, u.entity_id, u.doc_type, u.file_name,
             u.quarantine_path, u.upload_state, u.created_by;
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

  select * into v_version from core.document_version where id = p_version_id;
  if not found then
    raise exception 'version_not_found' using errcode = '22023';
  end if;

  select * into v_doc from core.document where id = v_version.document_id;
  if not found then
    raise exception 'document_not_found' using errcode = '22023';
  end if;

  if v_doc.entity_type = 'survey_request' then
    select * into v_req from survey.survey_request where id = v_doc.entity_id;
    if not found then
      raise exception 'survey_request_not_found' using errcode = '22023';
    end if;
    if v_role = 'ext_user' then
      if not (v_req.org_id = any (private.my_writable_org_ids())) then
        raise exception 'unauthorized' using errcode = '42501';
      end if;
    elsif v_role <> 'int_sysadmin' then
      perform private.assert_in_scope(v_req.office_unit_id);
    end if;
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

CREATE OR REPLACE FUNCTION upload_get_for_finalize(
    p_upload_id uuid
)
RETURNS TABLE(id uuid, entity_type text, entity_id uuid, doc_type text, file_name text, quarantine_path text, upload_state text, created_by uuid)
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
  select u.id, u.entity_type, u.entity_id, u.doc_type, u.file_name,
         u.quarantine_path, u.upload_state, u.created_by
    from core.upload u
   where u.id = p_upload_id
     and (u.created_by = private.uid() or private.active_role() = 'int_sysadmin');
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
  if private.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;

  update core.upload
     set upload_state = 'uploaded',
         sha256 = p_sha256,
         byte_size = p_byte_size,
         mime_type = p_mime_type,
         updated_at = clock_timestamp(),
         updated_by = private.uid()
   where id = p_upload_id
     and upload_state = 'prepared'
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
    p_file_name, p_quarantine_path, p_expires_at, private.uid()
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
         updated_at = clock_timestamp(),
         updated_by = private.uid()
   where id = p_upload_id
     and upload_state = 'finalizing'
     and (created_by = private.uid() or private.active_role() = 'int_sysadmin');
end;
$$;

REVOKE EXECUTE ON FUNCTION upload_claim_for_finalize(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_quarantine_path text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_enqueue_scan(p_version_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_get_for_finalize(p_upload_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_mark_pending_scan(p_upload_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_release_finalize_claim(p_upload_id uuid) FROM PUBLIC;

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
  if coalesce(private.claim('role'), '') = 'int_sysadmin' then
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

  if coalesce(private.claim('role'), '') <> 'int_sysadmin' then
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
       or coalesce(private.active_role(), '') = 'int_sysadmin'
       or (
         coalesce(private.active_role(), '') = 'int_coordinator'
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
  v_role text := coalesce(private.active_role(), '');
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Updated company responsible office');
  v_org party.organization;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_sysadmin') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_not_break_glass('party.organization.responsible_office.set');
  if v_role <> 'int_sysadmin' then
    perform private.assert_authority('party.organization.responsible_office.set');
  end if;

  select * into v_org from party.organization where id = p_org_id for update;
  if not found then
    raise exception 'organization_not_found' using errcode = '22023';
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
  if coalesce(private.active_role(), '') <> 'int_hr' then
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
  v_cert_desc text;
  v_desc text;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_authority('certificate.issue');

  if not exists (select 1 from fleet.ship where id = p_ship_id) then
    raise exception 'ship_not_found' using errcode = '22023';
  end if;

  select description into v_cert_desc
    from core.certificate_type
   where code = p_cert_code;
  if not found then
    raise exception 'certificate_type_not_found' using errcode = '22023';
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
    null,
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
    raise exception 'flag_not_found' using errcode = '22023';
  end if;
  if not exists (select 1 from core.vessel_type_iacs where code = v_type_iacs) then
    raise exception 'vessel_type_iacs_not_found' using errcode = '22023';
  end if;
  if not exists (select 1 from core.vessel_type_mms where code = v_type_mms) then
    raise exception 'vessel_type_mms_not_found' using errcode = '22023';
  end if;
  if not exists (select 1 from core.ship_status where code = v_status) then
    raise exception 'ship_status_not_found' using errcode = '22023';
  end if;
  if not exists (select 1 from core.administration_type where code = v_admin_type) then
    raise exception 'administration_type_not_found' using errcode = '22023';
  end if;

  if v_classed_by is not null and not exists (select 1 from core.classification_society where code = v_classed_by) then
    raise exception 'classification_society_not_found' using errcode = '22023';
  end if;
  if v_class_status is not null and not exists (select 1 from core.class_status where code = v_class_status) then
    raise exception 'class_status_not_found' using errcode = '22023';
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
    raise exception 'org_unit_not_found' using errcode = '22023';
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
      raise exception 'organization_not_found' using errcode = '22023';
    end if;
    v_party_org_id := v_party_org_text::uuid;

    if not exists (select 1 from party.organization where id = v_party_org_id and status = 'active') then
      raise exception 'organization_not_found' using errcode = '22023';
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
    raise exception 'ship_not_found' using errcode = '22023';
  end if;

  if p_responsible_office_unit_id is not null and not exists (
    select 1 from core.org_unit u
     where u.id = p_responsible_office_unit_id
       and u.unit_type in ('station', 'regional_office')
       and u.active is true
  ) then
    raise exception 'responsible_office_must_be_station_or_regional_office' using errcode = '23514';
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
    p_responsible_office_unit_id,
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

  if not exists (select 1 from fleet.ship where id = p_ship_id) then
    raise exception 'ship_not_found' using errcode = '22023';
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
      raise exception 'certificate_not_found' using errcode = '22023';
    end if;
  end if;

  if p_survey_catalog_id is not null then
    select name into v_catalog_name
      from core.survey_audit_catalog
     where id = p_survey_catalog_id;
    if not found then
      raise exception 'survey_catalog_not_found' using errcode = '22023';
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
    null,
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

CREATE OR REPLACE FUNCTION staff_position_close(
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
  v_unit uuid;
  v_suspended_count integer := 0;
begin
  perform private.assert_authority('hr.position.set');
  perform private.assert_not_break_glass('hr.position.set');
  if p_user_id = private.uid() then
    raise exception 'cannot_close_own_position' using errcode = '42501';
  end if;
  perform private.set_change_context(p_reason);

  select unit_id into v_unit from iam.staff_position
   where user_id = p_user_id and valid @> now() for update;
  if not found then
    raise exception 'current_position_not_found';
  end if;

  -- R2.5: lock the subject before closing periods and suspending the user.
  perform 1 from iam.app_user where id = p_user_id for update;

  perform private.assert_in_scope(v_unit);

  update iam.staff_position
     set valid = tstzrange(lower(valid), now())
   where user_id = p_user_id and valid @> now();

  update iam.role_assignment
     set revoked_at = now(), revoked_by = private.uid(), revoke_reason = p_reason
   where user_id = p_user_id and source = 'position' and revoked_at is null;

  if not exists (
    select 1 from iam.role_assignment
     where user_id = p_user_id and revoked_at is null and valid @> now()
  ) then
    update iam.app_user set status = 'suspended' where id = p_user_id and status = 'active';
    get diagnostics v_suspended_count = row_count;
  end if;

  perform private.emit_event(
    'iam.position.closed', 'success', 'app_user', p_user_id, v_unit, p_reason, '{}'::jsonb);

  if v_suspended_count > 0 then
    perform private.assert_authority('hr.position.set');
    perform private.set_change_context(p_reason);
    perform private.emit_event(
      'auth.user.suspended', 'success', 'app_user', p_user_id, v_unit, p_reason,
      jsonb_build_object('via', 'staff_position_close'));
  end if;
end;
$$;

GRANT EXECUTE ON FUNCTION upload_claim_for_finalize(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_quarantine_path text) TO ext_user;

GRANT EXECUTE ON FUNCTION upload_claim_for_finalize(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_quarantine_path text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION upload_claim_for_finalize(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_quarantine_path text) TO int_manager;

GRANT EXECUTE ON FUNCTION upload_claim_for_finalize(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_quarantine_path text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION upload_claim_for_finalize(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_quarantine_path text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION upload_enqueue_scan(p_version_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION upload_enqueue_scan(p_version_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION upload_enqueue_scan(p_version_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION upload_enqueue_scan(p_version_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION upload_enqueue_scan(p_version_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION upload_get_for_finalize(p_upload_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION upload_get_for_finalize(p_upload_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION upload_get_for_finalize(p_upload_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION upload_get_for_finalize(p_upload_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION upload_get_for_finalize(p_upload_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION upload_mark_pending_scan(p_upload_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION upload_mark_pending_scan(p_upload_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION upload_mark_pending_scan(p_upload_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION upload_mark_pending_scan(p_upload_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION upload_mark_pending_scan(p_upload_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) TO ext_user;

GRANT EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) TO int_manager;

GRANT EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone) TO ext_user;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone) TO int_coordinator;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone) TO int_manager;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone) TO int_surveyor;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION upload_release_finalize_claim(p_upload_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION upload_release_finalize_claim(p_upload_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION upload_release_finalize_claim(p_upload_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION upload_release_finalize_claim(p_upload_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION upload_release_finalize_claim(p_upload_id uuid) TO int_sysadmin;
