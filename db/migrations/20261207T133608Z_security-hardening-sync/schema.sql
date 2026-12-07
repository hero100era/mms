-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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

-- ===== schema: audit_trail  (pgschema 1.14.1) =====

set local search_path = audit_trail;

DROP POLICY IF EXISTS crypto_shred_key_update ON crypto_shred_key;

-- ===== schema: auth  (pgschema 1.14.1) =====

set local search_path = auth;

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
  -- B1-1: invite tokens may only be issued by coordinators or sysadmins (never self-issued).
  if p_purpose = 'invite' and v_actor_role not in ('int_coordinator', 'int_sysadmin') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  if v_actor <> p_target_user and v_actor_role not in ('int_coordinator', 'int_sysadmin') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  if v_actor <> p_target_user and v_actor_role = 'int_coordinator' then
    if not (
      v_target.created_by = v_actor
      or exists (
        select 1 from iam.role_assignment a
         where a.user_id = v_actor
           and a.db_role = 'int_coordinator'
           and a.scope_type = 'global'
           and a.revoked_at is null
           and a.valid @> now()
      )
      or exists (
        select 1
          from iam.org_membership m
          join party.organization o on o.id = m.org_id
          join iam.role_assignment a
            on a.user_id = v_actor
           and a.db_role = 'int_coordinator'
           and a.revoked_at is null
           and a.valid @> now()
         where m.user_id = p_target_user
           and m.revoked_at is null
           and m.valid @> now()
           and o.responsible_office_unit_id is not null
           and (
             a.scope_unit_id = o.responsible_office_unit_id
             or o.responsible_office_unit_id in (
               select d.id
                 from core.org_unit_descendants(array[a.scope_unit_id]) d
             )
             or exists (
               select 1
                 from core.org_unit_coverage c
                where c.unit_id = a.scope_unit_id
                  and c.valid @> now()
                  and o.responsible_office_unit_id in (
                    select d.id
                      from core.org_unit_descendants(array[c.covered_unit_id]) d
                  )
             )
           )
      )
    ) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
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

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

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
       and u.expires_at > clock_timestamp()
       and (u.finalize_lease_expires_at is null or u.finalize_lease_expires_at > clock_timestamp())
       and u.entity_type = p_entity_type
       and u.entity_id = p_entity_id
       and u.doc_type = p_doc_type
       and (u.created_by = private.uid() or v_role = 'int_sysadmin' or private.is_worker())
       for update;
    if not found then
      raise exception 'upload_not_found_or_invalid_state' using errcode = '42501';
    end if;
    if v_upload.sha256 is null
       or v_upload.byte_size is null
       or v_upload.mime_type is null
       or v_upload.sha256 <> p_sha256
       or v_upload.byte_size <> p_byte_size
       or v_upload.mime_type <> p_mime_type then
      raise exception 'upload_metadata_mismatch' using errcode = '22023';
    end if;
  elsif not private.is_worker() then
    -- Non-worker callers must attach documents via quarantine/ and promote only
    -- through document_version_record_scan or document_version_promote.
    raise exception 'invalid_storage_path: non-quarantine path requires worker role' using errcode = '42501';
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
