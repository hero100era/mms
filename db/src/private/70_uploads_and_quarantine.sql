
create function private.document_version_record_scan(
  p_version_id uuid,
  p_status text,
  p_scanner_engine text,
  p_threat_name text default null,
  p_promoted_path text default null,
  p_detail jsonb default '{}',
  p_expected_attempts int default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_version core.document_version;
  v_doc core.document;
  v_req survey.survey_request;
  v_job survey.job;
  v_unit_id uuid;
begin
  if not private.is_worker() then
    raise exception 'worker_role_required' using errcode = '42501';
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
  if private.is_worker()
     and v_version.scan_status <> 'scanning'
     and not (
       p_status = 'error'
       and v_version.scan_status = 'pending'
       and not (v_version.storage_path like 'quarantine/%')
     ) then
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
  elsif v_doc.entity_type = 'survey_job' then
    select * into v_job from survey.job where id = v_doc.entity_id;
    v_unit_id := coalesce(v_job.handling_unit_id, v_job.office_unit_id);
  elsif v_doc.entity_type in ('pa_document', 'pa_letter') then
    v_unit_id := private.pa_entity_scope_unit(v_doc.entity_type, v_doc.entity_id);
  end if;

  if p_status = 'clean' then
    if v_version.scan_status = 'infected' then
      raise exception 'cannot_mark_infected_document_as_clean' using errcode = '42501';
    end if;
    if p_promoted_path is not null and (
      btrim(p_promoted_path) = ''
      or p_promoted_path like 'quarantine/%'
      or position('..' in p_promoted_path) > 0
      or p_promoted_path !~ '^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)+$'
      or left(p_promoted_path, length('documents/' || v_doc.entity_type || '/' || v_doc.entity_id::text || '/'))
         <> ('documents/' || v_doc.entity_type || '/' || v_doc.entity_id::text || '/')
      or length(p_promoted_path) <= length('documents/' || v_doc.entity_type || '/' || v_doc.entity_id::text || '/')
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

create function private.list_pending_quarantine_scans(p_limit int default 50)
returns table (
  version_id uuid,
  document_id uuid,
  entity_type text,
  entity_id uuid,
  file_name text,
  mime_type text,
  byte_size bigint,
  sha256 text,
  storage_path text,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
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

-- Lease length for a scan claim. Bounds both the network scan and the blob
-- promotion that follows it; a worker that exceeds it loses the row to another
-- claimant, and its late verdict is rejected by document_version_record_scan.
create function private.scan_claim_lease()
returns interval
language sql
stable
set search_path = ''
as $$
  select interval '10 minutes'
$$;

-- Claim a pending scan atomically: the row flips to 'scanning' with a lease
-- deadline in the same statement, so two workers can never hold one version.
-- Expired 'scanning' rows are reclaimable, which is what bounds a crashed
-- worker's impact to one lease period instead of stranding the version.
create function private.claim_quarantine_scan(p_version_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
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

-- Release a claim when the scan could not even start (bad job payload, storage
-- unreadable before any verdict): back to 'pending' for a later attempt unless
-- the attempt budget is spent, in which case it parks in 'error' for attention.
create function private.release_quarantine_scan_claim(
  p_version_id uuid,
  p_reason text,
  p_expected_attempts integer
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.get_quarantine_scan_target(p_version_id uuid)
returns table (
  version_id uuid,
  document_id uuid,
  entity_type text,
  entity_id uuid,
  file_name text,
  mime_type text,
  byte_size bigint,
  sha256 text,
  storage_path text,
  scan_status text,
  threat_name text,
  created_at timestamptz,
  scan_lease_expires_at timestamptz,
  scan_attempts int
)
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.record_malware_scan_run(
  p_file_name text,
  p_sha256 bytea,
  p_byte_size bigint,
  p_scanner_engine text,
  p_status text,
  p_threat_name text default null,
  p_quarantine_path text default '',
  p_promoted_path text default null,
  p_scanned_by text default null,
  p_detail jsonb default '{}'::jsonb,
  p_version_id uuid default null,
  p_document_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function private.document_version_record_scan(uuid, text, text, text, text, jsonb, int) from public;
create function private.renew_quarantine_scan_lease(
  p_version_id uuid,
  p_expected_attempts integer
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function private.claim_quarantine_scan(uuid) from public;
revoke all on function private.renew_quarantine_scan_lease(uuid, integer) from public;
revoke all on function private.release_quarantine_scan_claim(uuid, text, integer) from public;
revoke all on function private.scan_claim_lease() from public;
revoke all on function private.list_pending_quarantine_scans(int) from public;
revoke all on function private.get_quarantine_scan_target(uuid) from public;
revoke all on function private.record_malware_scan_run(text, bytea, bigint, text, text, text, text, text, text, jsonb, uuid, uuid) from public;

-- H-05 / ADR-0023 §8: only the scan worker records a verdict via `document_version_record_scan`.
-- Promoting an already-clean version out of quarantine (`api.document_version_promote`)
-- requires `scan_status = 'clean'` and `scanned_at is not null`.
grant execute on function private.document_version_record_scan(uuid, text, text, text, text, jsonb, int) to worker;
grant execute on function private.claim_quarantine_scan(uuid) to worker, int_sysadmin;
grant execute on function private.renew_quarantine_scan_lease(uuid, integer) to worker, int_sysadmin;
grant execute on function private.release_quarantine_scan_claim(uuid, text, integer) to worker, int_sysadmin;
grant execute on function private.list_pending_quarantine_scans(int) to worker, int_sysadmin;
grant execute on function private.get_quarantine_scan_target(uuid) to worker, int_sysadmin;
grant execute on function private.record_malware_scan_run(text, bytea, bigint, text, text, text, text, text, text, jsonb, uuid, uuid) to worker, int_sysadmin;

-- ADR-0023 §8 / R7.3: a scan verdict may only be recorded by a scanner this
-- deployment actually runs. `p_scanner_engine` was free text, so a caller could
-- name an engine that does not exist (or "mock") and have an unscanned file
-- marked clean. The allowlist is data so operations can retire an engine
-- without a code change, and the helper keeps the policy in one reviewed place.
create table private.approved_scanner_engine (
  engine text primary key,
  description text not null,
  -- A mock engine can never approve a production document; the flag exists so
  -- the seed can name it honestly and a test can prove the production path
  -- refuses it rather than relying on the name.
  production boolean not null default true,
  constraint approved_scanner_engine_engine_ck check (btrim(engine) <> '')
);

alter table private.approved_scanner_engine enable row level security;

create policy approved_scanner_engine_read on private.approved_scanner_engine
  for select to worker, int_sysadmin, int_compliance
  using (true);

create function private.is_approved_scanner(p_engine text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from private.approved_scanner_engine e
     where e.engine = p_engine
       and e.production = true
  );
$$;

revoke all on function private.is_approved_scanner(text) from public;
grant execute on function private.is_approved_scanner(text) to worker;

-- Enforces that newly recorded clean/infected verdicts on core.upload use an
-- approved scanner engine without breaking pg_restore or historical rows when
-- an older engine is retired (production = false).
create function private.enforce_upload_approved_scanner()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function private.enforce_upload_approved_scanner() from public;

create function private.upload_prepare(
  p_upload_id uuid,
  p_entity_type text,
  p_entity_id uuid,
  p_doc_type text,
  p_file_name text,
  p_quarantine_path text,
  p_expires_at timestamptz,
  p_created_by uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid;
  v_role text;
  v_req survey.survey_request;
  v_job survey.job;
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
      if v_req.status in ('rejected', 'cancelled') then
        raise exception 'invalid_state: cannot attach document to % request', v_req.status using errcode = '22023';
      end if;
    elsif p_entity_type = 'survey_job' then
      select * into v_job from survey.job where id = p_entity_id;
      if not found then
        raise exception 'job_not_found' using errcode = 'P0002';
      end if;
      if v_role in ('ext_user', 'int_viewer', 'int_compliance') then
        raise exception 'insufficient_privilege' using errcode = '42501';
      elsif v_role <> 'int_sysadmin' then
        if not (
          v_job.office_unit_id = any (private.my_handling_offices())
          or (v_job.handling_unit_id is not null and v_job.handling_unit_id = any (private.my_handling_offices()))
        ) then
          perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
        end if;
      end if;
      if v_job.job_status in ('completed', 'cancelled', 'rejected') then
        raise exception 'invalid_state: cannot attach document to % job', v_job.job_status using errcode = '22023';
      end if;
    elsif p_entity_type = 'pa_document' then
      perform private.pa_assert_document_writable(p_entity_id);
    else
      raise exception 'unsupported_entity_type: %', p_entity_type using errcode = '22023';
    end if;
    -- SEC-06 / F-03: serialize per-user quota reservations and count all
    -- nonterminal uploads that can occupy quarantine storage.
    perform pg_advisory_xact_lock(hashtextextended('upload_prepare:' || v_actor::text, 0));
    if (
      select count(*)
        from core.upload u
       where u.created_by = v_actor
         and (
           (u.upload_state = 'prepared' and u.expires_at > now())
           or u.upload_state in ('uploaded', 'finalizing', 'pending_scan', 'error')
         )
    ) >= 20 then
      raise exception 'too_many_pending_uploads' using errcode = '54000';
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

create function private.upload_mark_uploaded(
  p_upload_id uuid,
  p_sha256 bytea,
  p_byte_size bigint,
  p_mime_type text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.upload_mark_verdict(
  p_upload_id uuid,
  p_state text,
  p_engine text,
  p_threat text default null,
  p_doc_version_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.upload_mark_verdict_by_path(
  p_quarantine_path text,
  p_state text,
  p_engine text,
  p_threat text default null,
  p_doc_version_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.quarantine_sweep_expired(
  p_retention_interval interval default interval '24 hours'
)
returns table (
  upload_id uuid,
  quarantine_path text,
  sha256 text,
  byte_size bigint,
  upload_state text
)
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function private.upload_prepare(uuid, text, uuid, text, text, text, timestamptz, uuid) from public;
revoke all on function private.upload_mark_uploaded(uuid, bytea, bigint, text) from public;
revoke all on function private.upload_mark_verdict(uuid, text, text, text, uuid) from public;
create function private.quarantine_sweep_restore(p_upload_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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

-- F-17: Authoritative worker lookup returning the subset of candidate e-Certificate
-- PDF storage keys currently committed on fleet.certificate or
-- survey.certificate_line. Used by scheduled orphan PDF reconciliation
-- so committed official PDFs are never deleted.
create function private.ecert_committed_storage_keys(p_keys text[])
returns table(storage_key text)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;
  if p_keys is null or cardinality(p_keys) = 0 then
    return;
  end if;
  return query
  select distinct k.storage_key
    from (
      select c.issued_pdf_storage_key as storage_key
        from fleet.certificate c
       where c.issued_pdf_storage_key = any(p_keys)
      union all
      select cl.issued_pdf_storage_key as storage_key
        from survey.certificate_line cl
       where cl.issued_pdf_storage_key = any(p_keys)
    ) k
   where k.storage_key is not null;
end;
$$;

revoke all on function private.quarantine_sweep_expired(interval) from public;
revoke all on function private.quarantine_sweep_restore(uuid) from public;

grant execute on function private.upload_prepare(uuid, text, uuid, text, text, text, timestamptz, uuid) to ext_user, int_surveyor, int_auditor, int_coordinator, int_manager, int_sysadmin, worker;
-- Digest/size/mime recording for user uploads goes through auth.upload_mark_uploaded
-- (auth_gateway only); keep private.upload_mark_uploaded restricted to worker.
grant execute on function private.upload_mark_uploaded(uuid, bytea, bigint, text) to worker;
grant execute on function private.upload_mark_verdict(uuid, text, text, text, uuid) to worker, int_sysadmin;
revoke all on function private.upload_mark_verdict_by_path(text, text, text, text, uuid) from public;
grant execute on function private.upload_mark_verdict_by_path(text, text, text, text, uuid) to worker, int_sysadmin;
grant execute on function private.quarantine_sweep_expired(interval) to worker, int_sysadmin;
grant execute on function private.quarantine_sweep_restore(uuid) to worker, int_sysadmin;
revoke all on function private.ecert_committed_storage_keys(text[]) from public;
grant execute on function private.ecert_committed_storage_keys(text[]) to worker, int_sysadmin;
