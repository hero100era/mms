create view api.documents
with (security_invoker = true)
as
select
  d.id,
  d.entity_type,
  d.entity_id,
  d.doc_type,
  d.title,
  d.status,
  d.created_at,
  d.updated_at
from core.document d;

create view api.document_versions
with (security_invoker = true)
as
select
  v.id,
  v.document_id,
  v.revision_no,
  v.file_name,
  v.mime_type,
  v.byte_size,
  encode(v.sha256, 'hex') as sha256,
  v.storage_path,
  v.scan_status,
  v.scanned_at,
  v.threat_name,
  v.scanner_engine,
  v.created_at,
  v.created_by
from core.document_version v;

grant select on api.ships to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.ship_parties to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.ship_class_notations to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.ship_certificates to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.ship_survey_audits to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.survey_schedule to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.ship_survey_cycles to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.ship_survey_schedule_events to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.survey_overdue_worklist to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.ship_finding_comments to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.ship_breakdowns to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.ship_breakdown_nodes to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.ship_breakdown_node_particulars to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.survey_requests to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.documents to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on api.document_versions to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function api.document_create_version(
  p_entity_type text,
  p_entity_id uuid,
  p_doc_type text,
  p_title text,
  p_file_name text,
  p_mime_type text,
  p_byte_size bigint,
  p_sha256 bytea,
  p_storage_path text,
  p_upload_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_doc_id uuid;
  v_rev int;
  v_version_id uuid;
  v_req survey.survey_request;
  v_job survey.job;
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
    if not private.is_worker() then
      perform private.pa_assert_document_writable(p_entity_id);
    end if;
  elsif p_entity_type = 'pa_letter' then
    if not private.is_worker() then
      raise exception 'insufficient_privilege: pa_letter documents are worker-only' using errcode = '42501';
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

  if p_entity_type = 'pa_document' then
    update pa.document
       set core_document_id = coalesce(core_document_id, v_doc_id)
     where id = p_entity_id;
  end if;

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

create function api.document_version_promote(
  p_version_id uuid,
  p_storage_path text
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
  v_role text := coalesce(private.active_role(), '');
  v_expected_prefix text;
  v_quarantine_upload_id text;
begin
  if v_role not in ('int_surveyor', 'int_coordinator', 'int_manager', 'int_sysadmin')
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
  elsif v_doc.entity_type = 'survey_job' then
    select * into v_job from survey.job where id = v_doc.entity_id;
    if not found then
      raise exception 'job_not_found' using errcode = 'P0002';
    end if;
    if v_role <> 'int_sysadmin' and not private.is_worker() then
      if not (
        v_job.office_unit_id = any (private.my_handling_offices())
        or (v_job.handling_unit_id is not null and v_job.handling_unit_id = any (private.my_handling_offices()))
      ) then
        perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
      end if;
    end if;
  elsif v_doc.entity_type in ('pa_document', 'pa_letter') then
    if not private.is_worker() and v_role <> 'int_sysadmin' then
      if v_doc.entity_type = 'pa_document' then
        perform private.pa_assert_document_writable(v_doc.entity_id);
      else
        raise exception 'insufficient_privilege' using errcode = '42501';
      end if;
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

  -- Bind the promoted path to the owning document entity (and upload UUID when present in quarantine path).
  v_expected_prefix := 'documents/' || v_doc.entity_type || '/' || v_doc.entity_id::text || '/';
  v_quarantine_upload_id := substring(v_version.storage_path from '^quarantine/([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})/');
  if v_quarantine_upload_id is not null then
    v_expected_prefix := v_expected_prefix || v_quarantine_upload_id || '/';
  end if;
  if left(p_storage_path, length(v_expected_prefix)) <> v_expected_prefix
     or length(p_storage_path) <= length(v_expected_prefix) then
    raise exception 'invalid_promoted_path' using errcode = '22023';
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
    case when v_doc.entity_type = 'survey_request' then v_req.office_unit_id when v_doc.entity_type = 'survey_job' then coalesce(v_job.handling_unit_id, v_job.office_unit_id) when v_doc.entity_type in ('pa_document', 'pa_letter') then private.pa_entity_scope_unit(v_doc.entity_type, v_doc.entity_id) else null end,
    null,
    jsonb_build_object(
      'document_id', v_version.document_id,
      'storage_path', p_storage_path
    )
  );
end;
$$;

revoke all on function api.survey_request_create(uuid, uuid, uuid, text, text, text, timestamptz, timestamptz, text[], text, jsonb, text, text[]) from public;
revoke all on function api.survey_request_submit(uuid, text) from public;
revoke all on function api.survey_request_accept(uuid, text, text) from public;
revoke all on function api.survey_request_request_clarification(uuid, text, text) from public;
revoke all on function api.survey_request_reject(uuid, text, text) from public;
revoke all on function api.survey_request_transfer(uuid, uuid, text) from public;
revoke all on function api.document_create_version(text, uuid, text, text, text, text, bigint, bytea, text, uuid) from public;
revoke all on function api.document_version_promote(uuid, text) from public;

grant execute on function api.survey_request_create(uuid, uuid, uuid, text, text, text, timestamptz, timestamptz, text[], text, jsonb, text, text[]) to
  ext_user, int_coordinator, int_manager, int_sysadmin;
grant execute on function api.survey_request_submit(uuid, text) to
  ext_user, int_coordinator, int_manager, int_sysadmin;
grant execute on function api.survey_request_accept(uuid, text, text) to
  int_coordinator, int_manager;
grant execute on function api.survey_request_request_clarification(uuid, text, text) to
  int_coordinator, int_manager;
grant execute on function api.survey_request_reject(uuid, text, text) to
  int_coordinator, int_manager;
grant execute on function api.survey_request_transfer(uuid, uuid, text) to
  int_coordinator, int_manager;
-- R1.2: int_viewer and int_compliance are always rejected by
-- document_create_version's body (insufficient_privilege before any work), so
-- they must not hold EXECUTE. ext_user is granted deliberately: it passes the
-- org-membership check for its own organisation. int_auditor, int_hr and
-- int_finance have no explicit rejection, so they keep the grant and are
-- constrained by private.assert_in_scope instead.
grant execute on function api.document_create_version(text, uuid, text, text, text, text, bigint, bytea, text, uuid) to
  ext_user, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_hr, int_finance, int_sysadmin, worker;
-- R1.2 / SEC-05: align SQL EXECUTE grants with the web promotion allowlist;
-- roles rejected inside the function body must not hold EXECUTE at all.
grant execute on function api.document_version_promote(uuid, text) to
  int_surveyor, int_coordinator, int_manager, int_sysadmin, worker;
create function api.upload_prepare(
  p_upload_id uuid,
  p_entity_type text,
  p_entity_id uuid,
  p_doc_type text,
  p_file_name text,
  p_quarantine_path text,
  p_expires_at timestamptz
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.upload_prepare(
    p_upload_id, p_entity_type, p_entity_id, p_doc_type,
    p_file_name, p_quarantine_path, least(p_expires_at, now() + interval '1 hour'), private.uid()
  );
end;
$$;

create function api.upload_get_for_finalize(p_upload_id uuid)
returns table (
  id uuid,
  entity_type text,
  entity_id uuid,
  doc_type text,
  file_name text,
  quarantine_path text,
  upload_state text,
  created_by uuid
)
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.upload_claim_for_finalize(
  p_upload_id uuid,
  p_entity_type text,
  p_entity_id uuid,
  p_doc_type text,
  p_quarantine_path text
)
returns table (
  id uuid,
  entity_type text,
  entity_id uuid,
  doc_type text,
  file_name text,
  quarantine_path text,
  upload_state text,
  created_by uuid,
  sha256 text,
  byte_size bigint
)
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.upload_release_finalize_claim(p_upload_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.upload_mark_pending_scan(p_upload_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rows integer;
begin
  if private.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;

  update core.upload
     set upload_state = 'pending_scan',
         scanner_engine = null,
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

create function api.upload_enqueue_scan(p_version_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_version core.document_version;
  v_doc core.document;
  v_req survey.survey_request;
  v_job survey.job;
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
  elsif v_doc.entity_type = 'survey_job' then
    select * into v_job from survey.job where id = v_doc.entity_id;
    if not found then
      raise exception 'job_not_found' using errcode = 'P0002';
    end if;
    if v_role = 'ext_user' then
      raise exception 'unauthorized' using errcode = '42501';
    elsif v_role <> 'int_sysadmin' then
      if not (
        v_job.office_unit_id = any (private.my_handling_offices())
        or (v_job.handling_unit_id is not null and v_job.handling_unit_id = any (private.my_handling_offices()))
      ) then
        perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
      end if;
    end if;
  elsif v_doc.entity_type = 'pa_document' then
    if not private.is_worker() and v_role <> 'int_sysadmin' then
      perform private.pa_assert_document_writable(v_doc.entity_id);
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

revoke all on function api.upload_prepare(uuid, text, uuid, text, text, text, timestamptz) from public;
revoke all on function api.upload_get_for_finalize(uuid) from public;
revoke all on function api.upload_claim_for_finalize(uuid, text, uuid, text, text) from public;
revoke all on function api.upload_release_finalize_claim(uuid) from public;
revoke all on function api.upload_mark_pending_scan(uuid) from public;
revoke all on function api.upload_enqueue_scan(uuid) from public;

grant execute on function api.upload_prepare(uuid, text, uuid, text, text, text, timestamptz) to
  ext_user, int_surveyor, int_coordinator, int_manager, int_sysadmin;
grant execute on function api.upload_get_for_finalize(uuid) to
  ext_user, int_surveyor, int_coordinator, int_manager, int_sysadmin;
grant execute on function api.upload_claim_for_finalize(uuid, text, uuid, text, text) to
  ext_user, int_surveyor, int_coordinator, int_manager, int_sysadmin;
grant execute on function api.upload_release_finalize_claim(uuid) to
  ext_user, int_surveyor, int_auditor, int_coordinator, int_manager, int_sysadmin;
grant execute on function api.upload_mark_pending_scan(uuid) to
  ext_user, int_surveyor, int_auditor, int_coordinator, int_manager, int_sysadmin;
grant execute on function api.upload_enqueue_scan(uuid) to
  ext_user, int_surveyor, int_auditor, int_coordinator, int_manager, int_sysadmin;


-- ---------------------------------------------------------------------------
-- Vessel Certificates & Survey/Audit Schedule Reference Lookups and Creation
-- ---------------------------------------------------------------------------
