-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION assignable_roles(
    p_user_id uuid DEFAULT NULL
)
RETURNS TABLE(role_name text, description text, eligible boolean)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  perform private.assert_sysadmin();
  return query
  select r.role_name,
         r.description,
         case
           when p_user_id is null then true
           when r.role_name = 'int_sysadmin' then true
           when exists (
             select 1
               from iam.staff_position p
               join iam.job_title t on t.code = p.job_title_code
               join core.org_unit u on u.id = p.unit_id
               join iam.default_role_rule dr on dr.db_role = r.role_name
              where p.user_id = p_user_id
                and p.valid @> now()
                and (dr.unit_type is null or dr.unit_type = u.unit_type)
                and (dr.unit_function is null or dr.unit_function = u.function_code)
                and (dr.job_family is null or dr.job_family = p.job_family)
                and t.grade between dr.min_grade and dr.max_grade
           ) then true
           else false
         end as eligible
    from iam.db_role r
   where r.kind = 'internal'
   order by r.role_name;
end;
$$;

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

  select * into v_user from iam.app_user where id = p_user_id for update;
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
  if exists (
    select 1 from iam.role_assignment a
     where a.user_id = p_user_id
       and a.revoked_at is null
       and a.valid @> now()
  ) then
    raise exception 'break_glass_account_holds_role' using errcode = '23514';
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

CREATE OR REPLACE FUNCTION break_glass_state()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select coalesce(
           (select jsonb_build_object(
                     'label', b.label,
                     'enabled', b.enabled,
                     'dormant', not exists (
                         select 1 from iam.role_assignment a
                          where a.user_id = b.user_id
                            and a.source = 'break_glass'
                            and a.revoked_at is null
                            and a.valid && tstzrange(now(), null, '[)')),
                     'valid_until', b.valid_until,
                     'reason', b.reason,
                     'last_drill_at', b.last_drill_at,
                     'drill_overdue', b.last_drill_at is null or b.last_drill_at <= now() - interval '92 days'
                   )
              from iam.break_glass_account b
             where b.user_id = private.uid()),
           '{}'::jsonb);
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
    if (v_upload.sha256 is not null and v_upload.sha256 <> p_sha256)
       or (v_upload.byte_size is not null and v_upload.byte_size <> p_byte_size)
       or (v_upload.mime_type is not null and v_upload.mime_type <> p_mime_type) then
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

CREATE OR REPLACE FUNCTION document_version_record_scan(
    p_version_id uuid,
    p_status text,
    p_scanner_engine text,
    p_threat_name text DEFAULT NULL,
    p_promoted_path text DEFAULT NULL,
    p_detail jsonb DEFAULT '{}'
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  perform private.document_version_record_scan(
    p_version_id, p_status, p_scanner_engine, p_threat_name, p_promoted_path, p_detail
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
                  coalesce((select s.is_global from private.my_scope() s), false)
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

CREATE OR REPLACE FUNCTION my_assignments()
RETURNS TABLE(id uuid, db_role text, scope_type text, scope_unit_id uuid, source text, valid tstzrange)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select a.id, a.db_role, a.scope_type, a.scope_unit_id, a.source, a.valid
    from iam.role_assignment a
   where a.user_id = private.uid()
     and a.revoked_at is null
     and a.valid @> now()
   order by a.db_role;
$$;

CREATE OR REPLACE FUNCTION my_authorities()
RETURNS TABLE(action_code text, rule_id uuid, max_amount numeric, currency character, requires_qualification boolean)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select r.action_code, r.id, r.max_amount, r.currency, r.requires_qualification
    from iam.authority_rule r
    join private.my_position() p on true
   where r.db_role = private.active_role()
     and (r.job_family is null or r.job_family = p.job_family)
     and (r.unit_type is null or r.unit_type = p.unit_type)
     and p.grade >= r.min_grade
     and r.valid @> now()
   order by r.action_code, r.min_grade;
$$;

CREATE OR REPLACE FUNCTION my_identities()
RETURNS TABLE(id uuid, provider text, issuer text, email_at_link text, linked_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select i.id, i.provider, i.issuer, i.email_at_link, i.linked_at
    from iam.user_identity i
   where i.user_id = private.uid()
     and i.unlinked_at is null
   order by i.linked_at desc;
$$;

CREATE OR REPLACE FUNCTION my_position()
RETURNS TABLE(job_title_code text, job_family text, grade integer, unit_id uuid, unit_type text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select * from private.my_position();
$$;

CREATE OR REPLACE FUNCTION my_profile()
RETURNS TABLE(id uuid, email text, display_name text, kind text, status text, created_at timestamptz, email_verified_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select u.id, u.email, u.display_name, u.kind, u.status, u.created_at, u.email_verified_at
    from iam.app_user u
   where u.id = private.uid();
$$;

CREATE OR REPLACE FUNCTION my_qualifications()
RETURNS TABLE(qualification_code text, name text, action_codes text[], valid_from timestamptz, valid_until timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select q.code,
         q.name,
         coalesce(
           array_agg(qa.action_code order by qa.action_code) filter (where qa.action_code is not null),
           '{}'::text[]
         ),
         lower(sq.valid),
         upper(sq.valid)
    from qual.staff_qualification sq
    join qual.qualification q on q.code = sq.qualification_code
    left join qual.qualification_action qa on qa.qualification_code = q.code
   where sq.user_id = private.uid()
     and sq.valid @> now()
     and sq.revoked_at is null
   group by q.code, q.name, sq.valid
   order by q.code;
$$;

CREATE OR REPLACE FUNCTION my_reports()
RETURNS TABLE(user_id uuid, display_name text, title text, unit_id uuid)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select u.id, u.display_name, p.job_title_code, p.unit_id
    from private.my_reports() r(user_id)
    join iam.app_user u on u.id = r.user_id
    left join iam.staff_position p on p.user_id = r.user_id and p.valid @> now()
   order by u.display_name;
$$;

CREATE OR REPLACE FUNCTION my_scope_units()
RETURNS TABLE(unit_id uuid, unit_type text, name text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select u.id, u.unit_type, u.name
    from unnest(private.my_units()) as x(id)
    join core.org_unit u on u.id = x.id
   order by u.unit_type, u.name;
$$;

CREATE OR REPLACE FUNCTION my_sessions()
RETURNS TABLE(id uuid, active_role text, auth_method text, created_at timestamptz, last_seen_at timestamptz, idle_expires_at timestamptz, expires_at timestamptz, client_ip inet, user_agent text, is_current boolean)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select s.id, s.active_role, s.auth_method, s.created_at, s.last_seen_at,
         s.idle_expires_at, s.expires_at, s.client_ip, s.user_agent,
         (s.id = nullif(private.claim('sid'), '')::uuid) as is_current
    from iam.session s
   where s.user_id = private.uid()
     and s.revoked_at is null
     and s.idle_expires_at > now()
     and s.expires_at > now()
   order by s.last_seen_at desc;
$$;

CREATE OR REPLACE FUNCTION org_chart_management_chain(
    p_user_id uuid
)
RETURNS TABLE(user_id uuid, display_name text, email text, job_title_code text, job_title text, job_family text, unit_id uuid, unit_code text, unit_name text, unit_type text, line_manager_id uuid, direct_reports_count bigint, level integer)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_internal_caller() then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  return query
  with recursive chain as (
    select m.id as user_id,
           m.display_name,
           m.email,
           mp.job_title_code,
           mjt.label_en as job_title,
           mp.job_family,
           mp.unit_id,
           ou.code as unit_code,
           ou.name as unit_name,
           ou.unit_type,
           mp.line_manager_id,
           1 as level,
           array[p_user_id, m.id]::uuid[] as visited
      from iam.staff_position ep
      join iam.app_user m on m.id = ep.line_manager_id
      left join iam.staff_position mp on mp.user_id = m.id and mp.valid @> now()
      left join iam.job_title mjt on mjt.code = mp.job_title_code
      left join core.org_unit ou on ou.id = mp.unit_id
     where ep.user_id = p_user_id
       and ep.valid @> now()
       and m.kind = 'internal'
       and m.status in ('active', 'invited')
       and m.id <> p_user_id
    union all
    select m.id as user_id,
           m.display_name,
           m.email,
           mp.job_title_code,
           mjt.label_en as job_title,
           mp.job_family,
           mp.unit_id,
           ou.code as unit_code,
           ou.name as unit_name,
           ou.unit_type,
           mp.line_manager_id,
           c.level + 1,
           c.visited || m.id
      from chain c
      join iam.app_user m on m.id = c.line_manager_id
      left join iam.staff_position mp on mp.user_id = m.id and mp.valid @> now()
      left join iam.job_title mjt on mjt.code = mp.job_title_code
      left join core.org_unit ou on ou.id = mp.unit_id
     where m.kind = 'internal'
       and m.status in ('active', 'invited')
       and c.level < 50
       and not (m.id = any(c.visited))
  )
  select c.user_id,
         c.display_name,
         c.email,
         c.job_title_code,
         c.job_title,
         c.job_family,
         c.unit_id,
         c.unit_code,
         c.unit_name,
         c.unit_type,
         c.line_manager_id,
         private.org_chart_direct_reports_count(c.user_id) as direct_reports_count,
         c.level
    from chain c
   order by c.level;
end;
$$;

CREATE OR REPLACE FUNCTION org_chart_peers(
    p_user_id uuid
)
RETURNS TABLE(user_id uuid, display_name text, email text, job_title_code text, job_title text, job_family text, unit_id uuid, unit_code text, unit_name text, unit_type text, line_manager_id uuid, direct_reports_count bigint)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_manager_id uuid;
begin
  if not private.is_internal_caller() then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select p.line_manager_id into v_manager_id
    from iam.staff_position p
   where p.user_id = p_user_id
     and p.valid @> now()
   limit 1;

  if v_manager_id is null then
    return;
  end if;

  return query
  select u.id as user_id,
         u.display_name,
         u.email,
         p.job_title_code,
         jt.label_en as job_title,
         p.job_family,
         p.unit_id,
         ou.code as unit_code,
         ou.name as unit_name,
         ou.unit_type,
         p.line_manager_id,
         private.org_chart_direct_reports_count(u.id) as direct_reports_count
    from iam.staff_position p
    join iam.app_user u on u.id = p.user_id
    left join iam.job_title jt on jt.code = p.job_title_code
    left join core.org_unit ou on ou.id = p.unit_id
   where p.line_manager_id = v_manager_id
     and p.user_id <> p_user_id
     and p.valid @> now()
     and u.kind = 'internal'
     and u.status in ('active', 'invited')
   order by u.display_name;
end;
$$;

CREATE OR REPLACE FUNCTION org_chart_reports(
    p_manager_id uuid,
    p_max_depth integer DEFAULT NULL
)
RETURNS TABLE(user_id uuid, display_name text, email text, job_title_code text, job_title text, job_family text, unit_id uuid, unit_code text, unit_name text, unit_type text, line_manager_id uuid, direct_reports_count bigint, level integer)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_internal_caller() then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if p_max_depth is not null and p_max_depth < 1 then
    return;
  end if;

  return query
  with recursive reports as (
    select u.id as user_id,
           u.display_name,
           u.email,
           p.job_title_code,
           jt.label_en as job_title,
           p.job_family,
           p.unit_id,
           ou.code as unit_code,
           ou.name as unit_name,
           ou.unit_type,
           p.line_manager_id,
           1 as level,
           array[p_manager_id, u.id]::uuid[] as visited
      from iam.staff_position p
      join iam.app_user u on u.id = p.user_id
      left join iam.job_title jt on jt.code = p.job_title_code
      left join core.org_unit ou on ou.id = p.unit_id
     where p.line_manager_id = p_manager_id
       and p.valid @> now()
       and u.kind = 'internal'
       and u.status in ('active', 'invited')
       and u.id <> p_manager_id
    union all
    select u.id as user_id,
           u.display_name,
           u.email,
           p.job_title_code,
           jt.label_en as job_title,
           p.job_family,
           p.unit_id,
           ou.code as unit_code,
           ou.name as unit_name,
           ou.unit_type,
           p.line_manager_id,
           r.level + 1,
           r.visited || u.id
      from iam.staff_position p
      join reports r on p.line_manager_id = r.user_id
      join iam.app_user u on u.id = p.user_id
      left join iam.job_title jt on jt.code = p.job_title_code
      left join core.org_unit ou on ou.id = p.unit_id
     where p.valid @> now()
       and u.kind = 'internal'
       and u.status in ('active', 'invited')
       and r.level < coalesce(p_max_depth, 50)
       and not (u.id = any(r.visited))
  )
  select r.user_id,
         r.display_name,
         r.email,
         r.job_title_code,
         r.job_title,
         r.job_family,
         r.unit_id,
         r.unit_code,
         r.unit_name,
         r.unit_type,
         r.line_manager_id,
         private.org_chart_direct_reports_count(r.user_id) as direct_reports_count,
         r.level
    from reports r
   order by r.level, r.display_name;
end;
$$;

CREATE OR REPLACE FUNCTION org_chart_for_user(
    p_user_id uuid DEFAULT NULL
)
RETURNS TABLE(relation text, level integer, user_id uuid, display_name text, email text, job_title_code text, job_title text, job_family text, unit_id uuid, unit_code text, unit_name text, unit_type text, line_manager_id uuid, direct_reports_count bigint)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_target uuid := coalesce(p_user_id, private.uid());
begin
  if not private.is_internal_caller() then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if v_target is null then
    return;
  end if;

  return query
  select 'chain'::text as relation,
         -c.level as level,
         c.user_id,
         c.display_name,
         c.email,
         c.job_title_code,
         c.job_title,
         c.job_family,
         c.unit_id,
         c.unit_code,
         c.unit_name,
         c.unit_type,
         c.line_manager_id,
         c.direct_reports_count
    from api.org_chart_management_chain(v_target) c
  union all
  select 'self'::text as relation,
         0 as level,
         u.id as user_id,
         u.display_name,
         u.email,
         p.job_title_code,
         jt.label_en as job_title,
         p.job_family,
         p.unit_id,
         ou.code as unit_code,
         ou.name as unit_name,
         ou.unit_type,
         p.line_manager_id,
         private.org_chart_direct_reports_count(u.id) as direct_reports_count
    from iam.app_user u
    left join iam.staff_position p on p.user_id = u.id and p.valid @> now()
    left join iam.job_title jt on jt.code = p.job_title_code
    left join core.org_unit ou on ou.id = p.unit_id
   where u.id = v_target
     and u.kind = 'internal'
     and u.status in ('active', 'invited')
  union all
  select 'peer'::text as relation,
         0 as level,
         pr.user_id,
         pr.display_name,
         pr.email,
         pr.job_title_code,
         pr.job_title,
         pr.job_family,
         pr.unit_id,
         pr.unit_code,
         pr.unit_name,
         pr.unit_type,
         pr.line_manager_id,
         pr.direct_reports_count
    from api.org_chart_peers(v_target) pr
  union all
  select 'direct_report'::text as relation,
         1 as level,
         rp.user_id,
         rp.display_name,
         rp.email,
         rp.job_title_code,
         rp.job_title,
         rp.job_family,
         rp.unit_id,
         rp.unit_code,
         rp.unit_name,
         rp.unit_type,
         rp.line_manager_id,
         rp.direct_reports_count
    from api.org_chart_reports(v_target, 1) rp
   order by level, relation, display_name;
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

CREATE OR REPLACE FUNCTION org_unit_create(
    p_code text,
    p_name text,
    p_unit_type text,
    p_parent_id uuid,
    p_region_code text,
    p_function_code text,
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
  -- Two callers may create a unit (ADR-0018): a sysadmin anywhere in the tree, or
  -- a delegated regional administrator inside their own scope. The delegated path
  -- needs a position that carries the authority rule AND a parent the caller
  -- already administers, so it can never add a unit above itself.
  if not private.is_sysadmin() then
    perform private.assert_authority('org.unit.create');
    perform private.assert_in_scope(p_parent_id);
  end if;
  perform private.set_change_context(p_reason);

  insert into core.org_unit (code, name, unit_type, parent_id, region_code, function_code)
  values (p_code, p_name, p_unit_type, p_parent_id, p_region_code, p_function_code)
  returning id into v_id;

  perform private.emit_event(
    'org.unit.created', 'success', 'org_unit', v_id, v_id, p_reason,
    jsonb_build_object('code', p_code, 'unit_type', p_unit_type));

  return v_id;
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

CREATE OR REPLACE FUNCTION revoke_all_my_sessions(
    p_keep_current boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user_id uuid := private.uid();
  v_current_sid uuid := nullif(private.claim('sid'), '')::uuid;
begin
  if v_user_id is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;

  update iam.session
     set revoked_at = now(), revoke_reason = case when p_keep_current then 'revoke_others' else 'logout_all' end
   where user_id = v_user_id
     and revoked_at is null
     and (not p_keep_current or id <> v_current_sid);

  perform private.emit_event(
    'auth.session.revoked', 'success', 'app_user', v_user_id, null,
    case when p_keep_current then 'revoke_others' else 'logout_all' end,
    jsonb_build_object('revoked_all', true, 'kept_current', p_keep_current)
  );
end;
$$;

CREATE OR REPLACE FUNCTION revoke_my_session(
    p_session_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user_id uuid := private.uid();
begin
  if v_user_id is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;

  update iam.session
     set revoked_at = now(), revoke_reason = 'user_revoked'
   where id = p_session_id
     and user_id = v_user_id
     and revoked_at is null;

  if not found then
    raise exception 'session_not_found_or_revoked' using errcode = '42501';
  end if;

  perform private.emit_event(
    'auth.session.revoked', 'success', 'app_user', v_user_id, null, 'user_revoked',
    jsonb_build_object('session_id', p_session_id)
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

CREATE OR REPLACE FUNCTION role_assignment_revoke(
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
  v_user uuid;
  v_role text;
  v_scope_unit uuid;
begin
  perform private.assert_sysadmin();
  perform private.set_change_context(p_reason);

  update iam.role_assignment
     set revoked_at = now(), revoked_by = private.uid(), revoke_reason = p_reason
   where id = p_id and revoked_at is null
  returning user_id, db_role, scope_unit_id into v_user, v_role, v_scope_unit;

  if not found then
    raise exception 'assignment_not_found_or_revoked';
  end if;

  perform private.emit_event(
    'iam.assignment.revoked', 'success', 'app_user', v_user, v_scope_unit, p_reason,
    jsonb_build_object('db_role', v_role, 'assignment_id', p_id));
end;
$$;

CREATE OR REPLACE FUNCTION routing_rule_set(
    p_work_type text,
    p_region_code text,
    p_handling_unit_id uuid,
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
  v_now timestamptz;
begin
  perform private.assert_sysadmin();
  perform private.set_change_context(p_reason);

  if not exists (select 1 from core.org_unit where id = p_handling_unit_id and active) then
    raise exception 'handling_unit_not_found';
  end if;

  v_now := clock_timestamp();
  update core.routing_rule
     set valid = tstzrange(lower(valid), greatest(lower(valid), v_now))
   where work_type = p_work_type
     and region_code is not distinct from p_region_code
     and upper_inf(valid);

  insert into core.routing_rule (work_type, region_code, handling_unit_id, valid)
  values (p_work_type, p_region_code, p_handling_unit_id, tstzrange(v_now, null))
  returning id into v_id;

  perform private.emit_event(
    'org.routing_rule.changed', 'success', 'routing_rule', v_id, p_handling_unit_id,
    p_reason, jsonb_build_object('work_type', p_work_type, 'region_code', p_region_code));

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

CREATE OR REPLACE FUNCTION staff_assignments(
    p_user_id uuid DEFAULT NULL
)
RETURNS TABLE(id uuid, user_id uuid, display_name text, db_role text, scope_type text, scope_unit_id uuid, source text, valid tstzrange, revoked_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select a.id, a.user_id, u.display_name, a.db_role, a.scope_type, a.scope_unit_id,
         a.source, a.valid, a.revoked_at
    from iam.role_assignment a
    join iam.app_user u on u.id = a.user_id
   where p_user_id is null or a.user_id = p_user_id
   order by u.display_name, a.db_role;
$$;

CREATE OR REPLACE FUNCTION staff_directory()
RETURNS TABLE(id uuid, display_name text, kind text, status text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select u.id, u.display_name, u.kind, u.status
    from iam.app_user u
   where u.kind = 'internal'
   order by u.display_name;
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
  if v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  elsif not coalesce((select s.is_global from private.my_scope() s), false) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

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

CREATE OR REPLACE FUNCTION survey_request_create(
    p_ship_id uuid,
    p_org_id uuid,
    p_office_unit_id uuid,
    p_port_name text DEFAULT NULL,
    p_port_country text DEFAULT 'CN',
    p_port_code text DEFAULT NULL,
    p_estimated_arrival timestamptz DEFAULT (now() + '7 days'::interval),
    p_estimated_departure timestamptz DEFAULT (now() + '10 days'::interval),
    p_survey_types text[] DEFAULT '{}',
    p_scope_description text DEFAULT NULL,
    p_agent_contact jsonb DEFAULT '{}',
    p_request_kind text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_request_no text;
  v_role text := private.active_role();
  v_request_kind text := coalesce(
    nullif(lower(btrim(p_request_kind)), ''),
    case when p_ship_id is null then 'doc' else 'ship' end
  );
  v_port_name text := nullif(btrim(p_port_name), '');
  v_station_type text;
  v_office_unit_id uuid := p_office_unit_id;
  v_port_code_upper text := nullif(upper(btrim(p_port_code)), '');
  v_port_name_lower text := nullif(lower(btrim(v_port_name)), '');
begin
  if v_request_kind not in ('ship', 'doc') then
    raise exception 'invalid_request_kind' using errcode = '22023';
  end if;
  if v_request_kind = 'ship' and p_ship_id is null then
    raise exception 'ship_id_required' using errcode = '22023';
  end if;
  if v_request_kind = 'doc' and p_ship_id is not null then
    raise exception 'doc_request_cannot_target_ship' using errcode = '22023';
  end if;

  if v_port_name is null then
    if v_request_kind = 'doc' then
      v_port_name := 'Company Office (DOC)';
      v_port_name_lower := lower(v_port_name);
    else
      raise exception 'port_name_required' using errcode = '22023';
    end if;
  end if;

  if v_office_unit_id is null then
    -- Company-level DOC requests route directly to the company's responsible office when set.
    if v_request_kind = 'doc' then
      select o.responsible_office_unit_id
        into v_office_unit_id
        from party.organization o
        join core.org_unit u on u.id = o.responsible_office_unit_id
       where o.id = p_org_id
         and o.status = 'active'
         and u.active
         and u.unit_type in ('station', 'regional_office')
         and (
           v_role not in ('int_coordinator', 'int_manager')
           or u.id = any (private.my_handling_offices())
         );
    end if;

    -- 1. Try matching port information against active stations.
    if v_office_unit_id is null then
      select u.id into v_office_unit_id
        from core.org_unit u
       where u.unit_type = 'station'
         and u.active
         and (
           v_role not in ('int_coordinator', 'int_manager')
           or u.id = any (private.my_handling_offices())
         )
         and (
           (v_port_code_upper is not null and (v_port_code_upper = upper(u.code) or right(v_port_code_upper, 3) = upper(u.code)))
           or (
             v_port_name_lower is not null
             and (
               v_port_name_lower = lower(u.code)
               or (
                 length(regexp_replace(lower(u.name), '\s+station$', '')) >= 3
                 and v_port_name_lower like '%' || regexp_replace(lower(u.name), '\s+station$', '') || '%'
               )
             )
           )
         )
       order by
         case
           when v_port_code_upper is not null and (v_port_code_upper = upper(u.code) or right(v_port_code_upper, 3) = upper(u.code)) then 0
           else 1
         end,
         u.code asc
       limit 1;
    end if;

    -- 2. If port cannot be auto-assigned, route to vessel responsible office -> DOC company -> requesting org.
    if v_office_unit_id is null and v_request_kind = 'ship' then
      select u.id
        into v_office_unit_id
        from fleet.ship s
        join core.org_unit u on u.id = s.responsible_office_unit_id
       where s.id = p_ship_id
         and u.active
         and u.unit_type in ('station', 'regional_office')
         and (
           v_role not in ('int_coordinator', 'int_manager')
           or u.id = any (private.my_handling_offices())
         );

      if v_office_unit_id is null then
        select u.id
          into v_office_unit_id
          from fleet.ship_party sp
          join party.organization o on o.id = sp.org_id
          join core.org_unit u on u.id = o.responsible_office_unit_id
         where sp.ship_id = p_ship_id
           and sp.party_role = 'doc_company'
           and sp.valid @> now()
           and o.status = 'active'
           and u.active
           and u.unit_type in ('station', 'regional_office')
           and (
             v_role not in ('int_coordinator', 'int_manager')
             or u.id = any (private.my_handling_offices())
           )
         order by lower(sp.valid) desc
         limit 1;
      end if;

      if v_office_unit_id is null then
        select u.id
          into v_office_unit_id
          from party.organization o
          join core.org_unit u on u.id = o.responsible_office_unit_id
         where o.id = p_org_id
           and o.status = 'active'
           and u.active
           and u.unit_type in ('station', 'regional_office')
           and (
             v_role not in ('int_coordinator', 'int_manager')
             or u.id = any (private.my_handling_offices())
           );
      end if;
    end if;

    -- 3. Final fallback when neither port nor responsible office resolves an office.
    if v_office_unit_id is null and v_role in ('int_coordinator', 'int_manager') then
      select u.id into v_office_unit_id
        from core.org_unit u
       where u.active
         and u.unit_type in ('station', 'regional_office')
         and u.id = any (private.my_handling_offices())
       order by
         case when u.unit_type = 'station' then 0 else 1 end,
         u.code asc
       limit 1;
    end if;

    if v_office_unit_id is null then
      select u.id into v_office_unit_id
        from core.org_unit u
       where u.unit_type = 'station'
         and u.active
       order by
         case
           when exists (
             select 1 from core.routing_rule rr
              where rr.work_type = 'survey.request'
                and rr.handling_unit_id = u.id
                and rr.valid @> now()
           ) then 0
           when u.code = 'SHA' then 1
           else 2
         end,
         u.code asc
       limit 1;
    end if;
  end if;

  select unit_type into v_station_type from core.org_unit where id = v_office_unit_id and active;
  if v_station_type is null or v_station_type not in ('station', 'regional_office') then
    raise exception 'office_unit_id must reference an active station or regional office' using errcode = '23514';
  end if;

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_writable_org_ids())) then
      raise exception 'unauthorized_org' using errcode = '42501';
    end if;
    if v_request_kind = 'ship' and not exists (
      select 1 from fleet.ship_party
       where ship_id = p_ship_id
         and org_id = p_org_id
         and valid @> now()
    ) then
      raise exception 'unauthorized_ship_party' using errcode = '42501';
    end if;
    if v_request_kind = 'doc' and not exists (
      select 1 from party.organization where id = p_org_id and status = 'active'
    ) then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;
  elsif v_role in ('int_coordinator', 'int_manager', 'int_sysadmin') then
    if not exists (select 1 from party.organization where id = p_org_id and status = 'active') then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;
    if v_request_kind = 'ship' and not exists (select 1 from fleet.ship where id = p_ship_id) then
      raise exception 'ship_not_found' using errcode = 'P0002';
    end if;
    if v_role <> 'int_sysadmin' then
      perform private.assert_in_scope(v_office_unit_id);
    end if;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if p_estimated_departure < p_estimated_arrival then
    raise exception 'invalid_dates: departure must be >= arrival' using errcode = '22023';
  end if;

  v_request_no := 'SR-' || to_char(clock_timestamp(), 'YYYYMM') || '-' || lpad((nextval('survey.request_no_seq'))::text, 5, '0');

  insert into survey.survey_request (
    request_no, request_kind, ship_id, org_id, office_unit_id, status,
    survey_types, port_name, port_country, port_code,
    estimated_arrival, estimated_departure, agent_contact, scope_description,
    created_by
  ) values (
    v_request_no, v_request_kind, p_ship_id, p_org_id, v_office_unit_id, 'draft',
    p_survey_types, v_port_name, p_port_country, p_port_code,
    p_estimated_arrival, p_estimated_departure, p_agent_contact, p_scope_description,
    private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'survey.request.created', 'success', 'survey_request', v_id, v_office_unit_id, null,
    jsonb_build_object(
      'request_no', v_request_no,
      'request_kind', v_request_kind,
      'ship_id', p_ship_id,
      'org_id', p_org_id,
      'office_unit_id', v_office_unit_id
    )
  );

  return v_id;
end;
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

CREATE OR REPLACE FUNCTION survey_request_submit(
    p_id uuid,
    p_reason text DEFAULT 'Submitted for station triage'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_req survey.survey_request;
  v_role text := private.active_role();
  v_changed int;
begin
  select * into v_req from survey.survey_request where id = p_id for update;
  if not found then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;

  if v_role = 'ext_user' then
    if not (v_req.org_id = any (private.my_writable_org_ids())) then
      raise exception 'unauthorized_org' using errcode = '42501';
    end if;
  elsif v_role in ('int_coordinator', 'int_manager', 'int_sysadmin') then
    if v_role <> 'int_sysadmin' then
      perform private.assert_in_scope(v_req.office_unit_id);
    end if;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  -- Idempotent submit
  if v_req.status = 'submitted' then
    return p_id;
  end if;

  if v_req.status not in ('draft', 'clarification_requested') then
    raise exception 'invalid_state_transition: cannot submit from %', v_req.status using errcode = '22023';
  end if;

  if v_req.survey_types is null or cardinality(v_req.survey_types) = 0 then
    raise exception 'survey_types_required' using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason, v_req.org_id);

  update survey.survey_request
     set status = 'submitted',
         updated_by = private.uid()
   where id = p_id
     and status in ('draft', 'clarification_requested');
  -- R2.4: the state predicate and the row count make the transition atomic
  -- even if the row changed between the lock and the UPDATE. `id` is the PK,
  -- so anything other than exactly one row is a conflict, not a silent no-op.
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.request.submitted', 'success', 'survey_request', p_id, v_req.office_unit_id, p_reason,
    jsonb_build_object('request_no', v_req.request_no, 'status', 'submitted')
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION survey_request_transfer(
    p_id uuid,
    p_new_office_unit_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_req survey.survey_request;
  v_target_type text;
  v_previous_office uuid;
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
    raise exception 'invalid_state_transition: only submitted requests can be transferred' using errcode = '22023';
  end if;

  perform private.assert_in_scope(v_req.office_unit_id);
  perform private.assert_authority('survey.request.triage');

  select unit_type into v_target_type from core.org_unit where id = p_new_office_unit_id and active;
  if v_target_type is null or v_target_type not in ('station', 'regional_office') then
    raise exception 'target unit must be an active station or regional office' using errcode = '23514';
  end if;

  if p_new_office_unit_id = v_req.office_unit_id then
    return;
  end if;

  v_previous_office := v_req.office_unit_id;
  perform private.set_change_context(p_reason, v_req.org_id);

  update survey.survey_request
     set office_unit_id = p_new_office_unit_id,
         updated_by = private.uid()
   where id = p_id
     and status = 'submitted';
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.request.transferred', 'success', 'survey_request', p_id, p_new_office_unit_id, p_reason,
    jsonb_build_object(
      'request_no', v_req.request_no,
      'previous_office_unit_id', v_previous_office,
      'new_office_unit_id', p_new_office_unit_id
    )
  );
end;
$$;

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

CREATE OR REPLACE VIEW administration_types WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.administration_type
  ORDER BY code;

CREATE OR REPLACE VIEW audit_changes WITH (security_invoker=true) AS
 SELECT id,
    occurred_at,
    tx_id,
    schema_name,
    table_name,
    op,
    row_id,
    old_row,
    new_row,
    changed_cols,
    actor_id,
    actor_label,
    db_role,
    session_id,
    auth_method,
    on_behalf_of,
    initiated_by,
    request_id,
    trace_id,
    source,
    client_ip,
    reason
   FROM audit_trail.change_log;

CREATE OR REPLACE VIEW audit_events WITH (security_invoker=true) AS
 SELECT id,
    occurred_at,
    tx_id,
    event_type,
    outcome,
    actor_id,
    session_id,
    db_role,
    auth_method,
    on_behalf_of,
    initiated_by,
    actor_title,
    actor_grade,
    actor_unit_id,
    authority_rule_id,
    subject_type,
    subject_id,
    subject_revision,
    scope_unit_id,
    request_id,
    trace_id,
    source,
    client_ip,
    user_agent,
    reason,
    detail
   FROM audit_trail.event;

CREATE OR REPLACE VIEW break_glass_accounts WITH (security_invoker=true) AS
 SELECT b.user_id,
    u.display_name,
    b.label,
    b.enabled,
    b.activated_at,
    b.valid_until,
    b.reason,
    b.last_drill_at
   FROM iam.break_glass_account b
     JOIN iam.app_user u ON u.id = b.user_id;

CREATE OR REPLACE VIEW certificate_categories WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.certificate_category
  ORDER BY code;

CREATE OR REPLACE VIEW certificate_internal_categories WITH (security_invoker=true) AS
 SELECT code,
    name,
    description
   FROM core.certificate_internal_category
  ORDER BY code;

CREATE OR REPLACE VIEW certificate_statuses WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.certificate_status
  ORDER BY code;

CREATE OR REPLACE VIEW certificate_types WITH (security_invoker=true) AS
 SELECT code,
    description
   FROM core.certificate_type
  ORDER BY description, code;

CREATE OR REPLACE VIEW certificate_validity_types WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.certificate_validity_type
  ORDER BY code;

CREATE OR REPLACE VIEW class_statuses WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.class_status
  ORDER BY code;

CREATE OR REPLACE VIEW classification_societies WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.classification_society
  ORDER BY name, code;

CREATE OR REPLACE VIEW document_versions WITH (security_invoker=true) AS
 SELECT id,
    document_id,
    revision_no,
    file_name,
    mime_type,
    byte_size,
    encode(sha256, 'hex'::text) AS sha256,
    storage_path,
    scan_status,
    scanned_at,
    threat_name,
    scanner_engine,
    created_at,
    created_by
   FROM core.document_version v;

CREATE OR REPLACE VIEW documents WITH (security_invoker=true) AS
 SELECT id,
    entity_type,
    entity_id,
    doc_type,
    title,
    status,
    created_at,
    updated_at
   FROM core.document d;

CREATE OR REPLACE VIEW flags WITH (security_invoker=true) AS
 SELECT code,
    name,
    fullname
   FROM core.flag
  WHERE is_active IS TRUE
  ORDER BY fullname, code;

CREATE OR REPLACE VIEW my_activity WITH (security_invoker=true) AS
 SELECT id,
    occurred_at,
    event_type,
    outcome,
    subject_type,
    subject_id,
    reason,
    detail
   FROM audit_trail.event
  WHERE actor_id = private.uid();

CREATE OR REPLACE VIEW org_chart_nodes WITH (security_invoker=true) AS
 SELECT u.id AS user_id,
    u.display_name,
    u.email,
    u.status,
    p.job_title_code,
    jt.label_en AS job_title,
    jt.label_zh AS job_title_zh,
    p.job_family,
    p.unit_id,
    ou.code AS unit_code,
    ou.name AS unit_name,
    ou.unit_type,
    ou.region_code,
    ou.path::text AS unit_path,
    lm.line_manager_id,
    m.display_name AS manager_name,
    m.email AS manager_email,
    mp.job_title_code AS manager_job_title_code,
    mjt.label_en AS manager_job_title,
    private.org_chart_direct_reports_count(u.id) AS direct_reports_count
   FROM iam.app_user u
     LEFT JOIN iam.staff_position p ON p.user_id = u.id AND p.valid @> now()
     LEFT JOIN iam.job_title jt ON jt.code = p.job_title_code
     LEFT JOIN core.org_unit ou ON ou.id = p.unit_id
     CROSS JOIN LATERAL ( SELECT private.user_directory_line_manager(u.id) AS line_manager_id) lm
     LEFT JOIN iam.app_user m ON m.id = lm.line_manager_id AND m.kind = 'internal'::text AND (m.status = ANY (ARRAY['active'::text, 'invited'::text]))
     LEFT JOIN iam.staff_position mp ON mp.user_id = m.id AND mp.valid @> now()
     LEFT JOIN iam.job_title mjt ON mjt.code = mp.job_title_code
  WHERE u.kind = 'internal'::text AND (u.status = ANY (ARRAY['active'::text, 'invited'::text]));

CREATE OR REPLACE VIEW org_unit_hierarchy WITH (security_invoker=true) AS
 WITH RECURSIVE tree AS (
         SELECT u.id,
            u.code,
            u.name,
            u.unit_type,
            u.parent_id,
            u.region_code,
            u.function_code,
            u.active,
            u.level,
            u.path::text AS path,
            ARRAY[u.name] AS path_names,
            ARRAY[u.id] AS path_ids,
            ARRAY[u.code] AS path_codes
           FROM core.org_unit u
          WHERE u.parent_id IS NULL
        UNION ALL
         SELECT u.id,
            u.code,
            u.name,
            u.unit_type,
            u.parent_id,
            u.region_code,
            u.function_code,
            u.active,
            u.level,
            u.path::text AS path,
            t_1.path_names || u.name,
            t_1.path_ids || u.id,
            t_1.path_codes || u.code
           FROM core.org_unit u
             JOIN tree t_1 ON u.parent_id = t_1.id
          WHERE NOT (u.id = ANY (t_1.path_ids))
        )
 SELECT id,
    code,
    name,
    unit_type,
    parent_id,
    region_code,
    function_code,
    active,
    level,
    path,
    array_to_string(path_names, ' > '::text) AS full_path,
    path_ids,
    path_codes,
    ( SELECT count(*) AS count
           FROM iam.staff_position p
             JOIN iam.app_user au ON au.id = p.user_id
          WHERE p.unit_id = t.id AND p.valid @> now() AND au.kind = 'internal'::text AND (au.status = ANY (ARRAY['active'::text, 'invited'::text]))) AS direct_staff_count
   FROM tree t;

CREATE OR REPLACE VIEW org_units WITH (security_invoker=true) AS
 SELECT id,
    code,
    name,
    unit_type,
    parent_id,
    region_code,
    function_code,
    active,
    valid
   FROM core.org_unit u;

CREATE OR REPLACE VIEW organizations WITH (security_invoker=true) AS
 SELECT id,
    name,
    org_type,
    status,
    responsible_office_unit_id,
    private.org_unit_name(responsible_office_unit_id) AS responsible_office_unit_name
   FROM party.organization o;

CREATE OR REPLACE VIEW position_job_titles WITH (security_invoker=true) AS
 SELECT code,
    label_en,
    label_zh,
    job_family,
    grade
   FROM iam.job_title t
  WHERE active
  ORDER BY grade DESC, code;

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
    p.staff_position_id
   FROM iam.position_proposal p
     JOIN iam.app_user u ON u.id = p.user_id
     LEFT JOIN iam.job_title t ON t.code = p.job_title_code
     LEFT JOIN core.org_unit o ON o.id = p.unit_id;

CREATE OR REPLACE VIEW position_units WITH (security_invoker=true) AS
 SELECT id,
    code,
    name,
    unit_type
   FROM core.org_unit u
  WHERE active AND NOT isempty(valid) AND upper_inf(valid)
  ORDER BY code;

CREATE OR REPLACE VIEW qualifications WITH (security_invoker=true) AS
 SELECT q.code,
    q.name,
    COALESCE(array_agg(qa.action_code ORDER BY qa.action_code) FILTER (WHERE qa.action_code IS NOT NULL), '{}'::text[]) AS action_codes,
    q.job_family,
    q.description,
    q.created_at,
    q.updated_at
   FROM qual.qualification q
     LEFT JOIN qual.qualification_action qa ON qa.qualification_code = q.code
  GROUP BY q.code, q.name, q.job_family, q.description, q.created_at, q.updated_at;

CREATE OR REPLACE VIEW ship_breakdown_node_particulars WITH (security_invoker=true) AS
 SELECT sbnp.id,
    sbnp.ship_breakdown_node_id,
    sbn.ship_breakdown_id,
    sb.ship_id,
    sbnp.template_particular_id,
    sbnp.attr_key,
    sbnp.attr_title,
    sbnp.attr_value,
    sbnp.selection_options,
    sbnp.data_type,
    sbnp.unit,
    sbnp.is_modified,
    sbnp.sort_order,
    sbnp.created_at,
    sbnp.updated_at
   FROM fleet.ship_breakdown_node_particular sbnp
     JOIN fleet.ship_breakdown_node sbn ON sbn.id = sbnp.ship_breakdown_node_id
     JOIN fleet.ship_breakdown sb ON sb.id = sbn.ship_breakdown_id;

CREATE OR REPLACE VIEW ship_breakdown_nodes WITH (security_invoker=true) AS
 SELECT sbn.id,
    sbn.ship_breakdown_id,
    sb.ship_id,
    sbn.parent_node_id,
    sbn.template_node_id,
    sbn.code,
    sbn.name,
    sbn.description,
    sbn.category,
    sbn.node_type,
    sbn.level,
    sbn.sort_order,
    sbn.is_from_template,
    sbn.is_modified,
    sbn.is_active,
    sbn.metadata,
    sbn.created_at,
    sbn.updated_at
   FROM fleet.ship_breakdown_node sbn
     JOIN fleet.ship_breakdown sb ON sb.id = sbn.ship_breakdown_id;

CREATE OR REPLACE VIEW ship_breakdowns WITH (security_invoker=true) AS
 SELECT id,
    ship_id,
    template_id,
    name,
    description,
    revision,
    is_active,
    applied_at,
    applied_by,
    created_at,
    updated_at
   FROM fleet.ship_breakdown sb;

CREATE OR REPLACE VIEW ship_certificates WITH (security_invoker=true) AS
 SELECT c.id,
    c.certificate_no,
    c.version,
    c.ship_id,
    c.org_id,
    c.certificate_template_code,
    c.status,
    cs.name AS status_name,
    c.remarks,
    c.issuing_society_code,
    c.cert_code,
    c.validity_type,
    c.category,
    c.internal_category,
    c.description,
    c.issue_date,
    c.expiry_date,
    c.extended_date,
    c.doc_administration,
    c.is_active,
    c.created_at,
    c.updated_at
   FROM fleet.certificate c
     LEFT JOIN core.certificate_status cs ON cs.code::text = c.status::text;

CREATE OR REPLACE VIEW ship_class_notations WITH (security_invoker=true) AS
 SELECT scn.id,
    scn.ship_id,
    scn.notation_id,
    cn.notation_code,
    cn.notation_symbol,
    cn.notation_name,
    scn.society_code,
    scn.group_id,
    ng.group_code,
    ng.group_name,
    scn.status,
    scn.display_order,
    scn.assigned_date,
    scn.effective_date,
    scn.expiry_date,
    scn.resolved_notation,
    scn.last_survey_date,
    scn.next_survey_due,
    scn.survey_cycle_months,
    scn.remarks,
    scn.is_current,
    scn.created_at,
    scn.updated_at
   FROM fleet.ship_class_notation scn
     JOIN core.class_notation cn ON cn.id = scn.notation_id
     JOIN core.notation_group ng ON ng.id = scn.group_id;

CREATE OR REPLACE VIEW ship_finding_comments WITH (security_invoker=true) AS
 SELECT fc.id,
    fc.ship_id,
    fc.org_id,
    fc.finding_type,
    ft.name AS finding_type_name,
    fc.is_private,
    fc.date_issued,
    fc.place_issued,
    fc.due_date,
    fc.status,
    fs.name AS status_name,
    fc.postponed_due_date,
    fc.mms_reference,
    fc.subject,
    fc.body,
    fc.is_active,
    fc.created_at,
    fc.updated_at
   FROM fleet.finding_comment fc
     LEFT JOIN core.finding_type ft ON ft.code::text = fc.finding_type::text
     LEFT JOIN core.finding_status fs ON fs.code::text = fc.status::text;

CREATE OR REPLACE VIEW ship_parties WITH (security_invoker=true) AS
 SELECT sp.id,
    sp.ship_id,
    sp.org_id,
    o.name AS org_name,
    o.org_type,
    sp.party_role,
    sp.valid,
    sp.valid @> now() AS is_current,
    sp.created_at,
    sp.updated_at
   FROM fleet.ship_party sp
     JOIN party.organization o ON o.id = sp.org_id;

CREATE OR REPLACE VIEW ship_statuses WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.ship_status
  ORDER BY code;

CREATE OR REPLACE VIEW ships WITH (security_invoker=true) AS
 SELECT s.id,
    s.imo_number,
    s.name,
    s.type_iacs,
    s.type_mms,
    s.type_other,
    s.flag_code,
    s.gross_tonnage,
    s.build_year,
    s.status,
    s.responsible_mts_unit_id,
    s.responsible_office_unit_id,
    s.created_at,
    s.updated_at,
    s.class_number,
    s.previous_names,
    s.build_date,
    s.commissioning_date,
    s.keel_laid_date,
    s.contract_date,
    s.class_entry_date,
    s.administration_type,
    s.classed_by,
    s.port_of_registry,
    s.date_of_registry,
    s.registry_number,
    s.call_sign,
    s.official_number,
    s.signal_letter,
    s.mmsi_number,
    s.class_status,
    s.main_class,
    s.dual_class,
    s.net_tons,
    s.national_tons,
    s.deadweight,
    s.light_ship,
    s.ballast_capacity,
    s.equipment_number,
    s.length,
    s.length_oa,
    s.length_bp,
    s.moulded_depth,
    s.moulded_breadth,
    s.moulded_draft,
    s.design_draft,
    s.breakdown_template_id,
    s.is_active,
    private.org_unit_name(s.responsible_mts_unit_id) AS responsible_mts_unit_name,
    private.org_unit_name(s.responsible_office_unit_id) AS responsible_office_unit_name,
    f.fullname AS flag_name,
    vt.name AS type_iacs_name,
    vtm.name AS type_mms_name,
    cs.name AS class_status_name,
    ss.name AS ship_status_name
   FROM fleet.ship s
     LEFT JOIN core.flag f ON f.code::text = s.flag_code::text
     LEFT JOIN core.vessel_type_iacs vt ON vt.code::text = s.type_iacs::text
     LEFT JOIN core.vessel_type_mms vtm ON vtm.code::text = s.type_mms::text
     LEFT JOIN core.class_status cs ON cs.code::text = s.class_status::text
     LEFT JOIN core.ship_status ss ON ss.code::text = s.status::text;

CREATE OR REPLACE VIEW staff_positions WITH (security_invoker=true) AS
 SELECT p.id,
    p.user_id,
    u.display_name,
    p.job_title_code,
    p.job_family,
    p.unit_id,
    p.line_manager_id,
    p.valid,
    p.set_by,
    p.reason
   FROM iam.staff_position p
     JOIN iam.app_user u ON u.id = p.user_id;

CREATE OR REPLACE VIEW survey_audit_catalog WITH (security_invoker=true) AS
 SELECT id,
    code,
    name,
    item_kind,
    description,
    certificate_type_code,
    survey_audit_type_code,
    is_statutory,
    is_mandatory,
    is_periodical,
    window_before::text AS window_before,
    window_after::text AS window_after,
    window_before IS NOT NULL OR window_after IS NOT NULL AS has_window_period
   FROM core.survey_audit_catalog
  WHERE is_active IS TRUE
  ORDER BY item_kind, name, code;

CREATE OR REPLACE VIEW ship_survey_audits WITH (security_invoker=true) AS
 SELECT sa.id,
    sa.ship_id,
    sa.org_id,
    sa.certificate_type_code,
    sa.certificate_id,
    sa.survey_catalog_id,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    sac.item_kind,
    sa.description,
    sa.last_held_date,
    sa.place_held,
    sa.next_due_date,
    sa.postponement_date,
    sa.schedule_status,
    sas.name AS schedule_status_name,
    sa.range_from_date,
    sa.range_to_date,
    sa.fee,
    sa.is_ordered,
    sa.is_active,
    sa.created_at,
    sa.updated_at,
    sac.is_periodical AS survey_catalog_is_periodical
   FROM fleet.survey_audit sa
     LEFT JOIN core.survey_audit_catalog sac ON sac.id = sa.survey_catalog_id
     LEFT JOIN core.survey_audit_status sas ON sas.code::text = sa.schedule_status::text;

CREATE OR REPLACE VIEW survey_audit_statuses WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.survey_audit_status
  ORDER BY code;

CREATE OR REPLACE VIEW survey_requests WITH (security_invoker=true) AS
 SELECT r.id,
    r.request_no,
    r.request_kind,
    r.ship_id,
    s.name AS ship_name,
    s.imo_number AS ship_imo_number,
    r.org_id,
    o.name AS org_name,
    r.office_unit_id,
    private.org_unit_name(r.office_unit_id) AS station_name,
    r.status,
    r.survey_types,
    r.port_name,
    r.port_country,
    r.port_code,
    r.estimated_arrival,
    r.estimated_departure,
    r.agent_contact,
    r.scope_description,
    r.triage_notes,
    r.created_at,
    r.created_by,
    r.updated_at,
    r.updated_by
   FROM survey.survey_request r
     LEFT JOIN fleet.ship s ON s.id = r.ship_id
     JOIN party.organization o ON o.id = r.org_id;

CREATE OR REPLACE VIEW user_directory WITH (security_invoker=true) AS
 SELECT u.id,
    u.display_name,
    u.email,
    p.job_title_code AS title,
    p.unit_id,
    private.user_directory_grade(u.id) AS grade,
    private.user_directory_line_manager(u.id) AS line_manager_id
   FROM iam.app_user u
     LEFT JOIN iam.staff_position p ON p.user_id = u.id AND p.valid @> now()
  WHERE u.kind = 'internal'::text AND (u.status = ANY (ARRAY['active'::text, 'invited'::text]));

CREATE OR REPLACE VIEW vessel_types_iacs WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.vessel_type_iacs
  ORDER BY code;

CREATE OR REPLACE VIEW vessel_types_mms WITH (security_invoker=true) AS
 SELECT code,
    name
   FROM core.vessel_type_mms
  ORDER BY code;

REVOKE EXECUTE ON FUNCTION assignable_roles(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION break_glass_register(p_user_id uuid, p_label text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION break_glass_state() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION create_external_user(p_email text, p_display_name text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION document_version_promote(p_version_id uuid, p_storage_path text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION document_version_record_scan(p_version_id uuid, p_status text, p_scanner_engine text, p_threat_name text, p_promoted_path text, p_detail jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION emergency_reenable_break_glass(p_user_id uuid, p_operator text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION emergency_revoke_assignment(p_assignment_id uuid, p_reason text, p_operator text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION emergency_revoke_sessions(p_user_id uuid, p_reason text, p_operator text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION emergency_suspend_user(p_user_id uuid, p_reason text, p_operator text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION external_users() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION invite_external_user(p_user_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION membership_grant(p_user_id uuid, p_org_id uuid, p_member_role text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION membership_revoke(p_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_assignments() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_authorities() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_identities() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_position() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_profile() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_qualifications() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_reports() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_scope_units() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_sessions() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_chart_for_user(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_chart_management_chain(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_chart_peers(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_chart_reports(p_manager_id uuid, p_max_depth integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_coverage_end(p_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_coverage_set(p_unit_id uuid, p_covered_unit_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_unit_close(p_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_unit_create(p_code text, p_name text, p_unit_type text, p_parent_id uuid, p_region_code text, p_function_code text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_unit_update(p_id uuid, p_name text, p_parent_id uuid, p_region_code text, p_function_code text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION organization_set_responsible_office(p_org_id uuid, p_responsible_office_unit_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION position_proposal_confirm(p_id uuid, p_job_title_code text, p_unit_id uuid, p_line_manager_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION position_proposal_reject(p_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION revoke_all_my_sessions(p_keep_current boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION revoke_my_session(p_session_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION role_assignment_grant(p_user_id uuid, p_db_role text, p_scope_type text, p_scope_unit_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION role_assignment_revoke(p_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION routing_rule_set(p_work_type text, p_region_code text, p_handling_unit_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_certificate_create(p_ship_id uuid, p_cert_code text, p_issue_date date, p_issuing_society_code text, p_status text, p_validity_type text, p_category text, p_internal_category text, p_expiry_date date, p_extended_date date, p_description text, p_remarks text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_responsible_mts_unit_id uuid, p_parties jsonb, p_responsible_office_unit_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_set_responsible_office(p_ship_id uuid, p_responsible_office_unit_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_next_due_date date, p_range_from_date date, p_range_to_date date, p_postponement_date date, p_schedule_status text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_assignments(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_directory() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_position_close(p_user_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_position_set(p_user_id uuid, p_job_title_code text, p_unit_id uuid, p_family_override text, p_line_manager_id uuid, p_valid_from timestamp with time zone, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_qualification_revoke(p_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_request_accept(p_id uuid, p_reason text, p_triage_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_request_create(p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_request_kind text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_request_reject(p_id uuid, p_reason text, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_request_request_clarification(p_id uuid, p_reason text, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_request_submit(p_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_request_transfer(p_id uuid, p_new_office_unit_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_claim_for_finalize(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_quarantine_path text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_enqueue_scan(p_version_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_get_for_finalize(p_upload_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_mark_pending_scan(p_upload_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_release_finalize_claim(p_upload_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION user_reactivate(p_user_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION user_suspend(p_user_id uuid, p_reason text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION assignable_roles(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION break_glass_register(p_user_id uuid, p_label text, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION break_glass_state() TO int_auditor;

GRANT EXECUTE ON FUNCTION break_glass_state() TO int_coordinator;

GRANT EXECUTE ON FUNCTION break_glass_state() TO int_finance;

GRANT EXECUTE ON FUNCTION break_glass_state() TO int_hr;

GRANT EXECUTE ON FUNCTION break_glass_state() TO int_manager;

GRANT EXECUTE ON FUNCTION break_glass_state() TO int_surveyor;

GRANT EXECUTE ON FUNCTION break_glass_state() TO int_viewer;

GRANT EXECUTE ON FUNCTION create_external_user(p_email text, p_display_name text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION create_external_user(p_email text, p_display_name text, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION document_create_version(p_entity_type text, p_entity_id uuid, p_doc_type text, p_title text, p_file_name text, p_mime_type text, p_byte_size bigint, p_sha256 bytea, p_storage_path text, p_upload_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION document_version_promote(p_version_id uuid, p_storage_path text) TO int_auditor;

GRANT EXECUTE ON FUNCTION document_version_promote(p_version_id uuid, p_storage_path text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION document_version_promote(p_version_id uuid, p_storage_path text) TO int_finance;

GRANT EXECUTE ON FUNCTION document_version_promote(p_version_id uuid, p_storage_path text) TO int_hr;

GRANT EXECUTE ON FUNCTION document_version_promote(p_version_id uuid, p_storage_path text) TO int_manager;

GRANT EXECUTE ON FUNCTION document_version_promote(p_version_id uuid, p_storage_path text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION document_version_promote(p_version_id uuid, p_storage_path text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION document_version_promote(p_version_id uuid, p_storage_path text) TO worker;

GRANT EXECUTE ON FUNCTION document_version_record_scan(p_version_id uuid, p_status text, p_scanner_engine text, p_threat_name text, p_promoted_path text, p_detail jsonb) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION document_version_record_scan(p_version_id uuid, p_status text, p_scanner_engine text, p_threat_name text, p_promoted_path text, p_detail jsonb) TO worker;

GRANT EXECUTE ON FUNCTION emergency_reenable_break_glass(p_user_id uuid, p_operator text, p_reason text) TO mms_emergency;

GRANT EXECUTE ON FUNCTION emergency_revoke_assignment(p_assignment_id uuid, p_reason text, p_operator text) TO mms_emergency;

GRANT EXECUTE ON FUNCTION emergency_revoke_sessions(p_user_id uuid, p_reason text, p_operator text) TO mms_emergency;

GRANT EXECUTE ON FUNCTION emergency_suspend_user(p_user_id uuid, p_reason text, p_operator text) TO mms_emergency;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION external_users() TO int_coordinator;

GRANT EXECUTE ON FUNCTION external_users() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION invite_external_user(p_user_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION invite_external_user(p_user_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION membership_grant(p_user_id uuid, p_org_id uuid, p_member_role text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION membership_grant(p_user_id uuid, p_org_id uuid, p_member_role text, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION membership_revoke(p_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION membership_revoke(p_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_assignments() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_assignments() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_assignments() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_assignments() TO int_finance;

GRANT EXECUTE ON FUNCTION my_assignments() TO int_hr;

GRANT EXECUTE ON FUNCTION my_assignments() TO int_manager;

GRANT EXECUTE ON FUNCTION my_assignments() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_assignments() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_assignments() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_authorities() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_authorities() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_authorities() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_authorities() TO int_finance;

GRANT EXECUTE ON FUNCTION my_authorities() TO int_hr;

GRANT EXECUTE ON FUNCTION my_authorities() TO int_manager;

GRANT EXECUTE ON FUNCTION my_authorities() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_authorities() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_authorities() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_identities() TO ext_user;

GRANT EXECUTE ON FUNCTION my_identities() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_identities() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_identities() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_identities() TO int_finance;

GRANT EXECUTE ON FUNCTION my_identities() TO int_hr;

GRANT EXECUTE ON FUNCTION my_identities() TO int_manager;

GRANT EXECUTE ON FUNCTION my_identities() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_identities() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_identities() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_position() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_position() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_position() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_position() TO int_finance;

GRANT EXECUTE ON FUNCTION my_position() TO int_hr;

GRANT EXECUTE ON FUNCTION my_position() TO int_manager;

GRANT EXECUTE ON FUNCTION my_position() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_position() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_position() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_profile() TO ext_user;

GRANT EXECUTE ON FUNCTION my_profile() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_profile() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_profile() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_profile() TO int_finance;

GRANT EXECUTE ON FUNCTION my_profile() TO int_hr;

GRANT EXECUTE ON FUNCTION my_profile() TO int_manager;

GRANT EXECUTE ON FUNCTION my_profile() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_profile() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_profile() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_qualifications() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_qualifications() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_qualifications() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_qualifications() TO int_finance;

GRANT EXECUTE ON FUNCTION my_qualifications() TO int_hr;

GRANT EXECUTE ON FUNCTION my_qualifications() TO int_manager;

GRANT EXECUTE ON FUNCTION my_qualifications() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_qualifications() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_qualifications() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_reports() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_reports() TO int_hr;

GRANT EXECUTE ON FUNCTION my_reports() TO int_manager;

GRANT EXECUTE ON FUNCTION my_reports() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_scope_units() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_scope_units() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_scope_units() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_scope_units() TO int_finance;

GRANT EXECUTE ON FUNCTION my_scope_units() TO int_hr;

GRANT EXECUTE ON FUNCTION my_scope_units() TO int_manager;

GRANT EXECUTE ON FUNCTION my_scope_units() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_scope_units() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_scope_units() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_sessions() TO ext_user;

GRANT EXECUTE ON FUNCTION my_sessions() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_sessions() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_sessions() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_sessions() TO int_finance;

GRANT EXECUTE ON FUNCTION my_sessions() TO int_hr;

GRANT EXECUTE ON FUNCTION my_sessions() TO int_manager;

GRANT EXECUTE ON FUNCTION my_sessions() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_sessions() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_sessions() TO int_viewer;

GRANT EXECUTE ON FUNCTION org_chart_for_user(p_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_chart_for_user(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_chart_for_user(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_chart_for_user(p_user_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION org_chart_for_user(p_user_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION org_chart_for_user(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION org_chart_for_user(p_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_chart_for_user(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_chart_for_user(p_user_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION org_chart_management_chain(p_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_chart_management_chain(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_chart_management_chain(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_chart_management_chain(p_user_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION org_chart_management_chain(p_user_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION org_chart_management_chain(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION org_chart_management_chain(p_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_chart_management_chain(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_chart_management_chain(p_user_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION org_chart_peers(p_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_chart_peers(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_chart_peers(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_chart_peers(p_user_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION org_chart_peers(p_user_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION org_chart_peers(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION org_chart_peers(p_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_chart_peers(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_chart_peers(p_user_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION org_chart_reports(p_manager_id uuid, p_max_depth integer) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_chart_reports(p_manager_id uuid, p_max_depth integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_chart_reports(p_manager_id uuid, p_max_depth integer) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_chart_reports(p_manager_id uuid, p_max_depth integer) TO int_finance;

GRANT EXECUTE ON FUNCTION org_chart_reports(p_manager_id uuid, p_max_depth integer) TO int_hr;

GRANT EXECUTE ON FUNCTION org_chart_reports(p_manager_id uuid, p_max_depth integer) TO int_manager;

GRANT EXECUTE ON FUNCTION org_chart_reports(p_manager_id uuid, p_max_depth integer) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_chart_reports(p_manager_id uuid, p_max_depth integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_chart_reports(p_manager_id uuid, p_max_depth integer) TO int_viewer;

GRANT EXECUTE ON FUNCTION org_coverage_end(p_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_coverage_set(p_unit_id uuid, p_covered_unit_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_unit_close(p_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_unit_close(p_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION org_unit_close(p_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_unit_create(p_code text, p_name text, p_unit_type text, p_parent_id uuid, p_region_code text, p_function_code text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_unit_create(p_code text, p_name text, p_unit_type text, p_parent_id uuid, p_region_code text, p_function_code text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION org_unit_create(p_code text, p_name text, p_unit_type text, p_parent_id uuid, p_region_code text, p_function_code text, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_unit_update(p_id uuid, p_name text, p_parent_id uuid, p_region_code text, p_function_code text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_unit_update(p_id uuid, p_name text, p_parent_id uuid, p_region_code text, p_function_code text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION org_unit_update(p_id uuid, p_name text, p_parent_id uuid, p_region_code text, p_function_code text, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION organization_set_responsible_office(p_org_id uuid, p_responsible_office_unit_id uuid, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION organization_set_responsible_office(p_org_id uuid, p_responsible_office_unit_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION organization_set_responsible_office(p_org_id uuid, p_responsible_office_unit_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION organization_set_responsible_office(p_org_id uuid, p_responsible_office_unit_id uuid, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION organization_set_responsible_office(p_org_id uuid, p_responsible_office_unit_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION position_proposal_confirm(p_id uuid, p_job_title_code text, p_unit_id uuid, p_line_manager_id uuid, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION position_proposal_reject(p_id uuid, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION revoke_all_my_sessions(p_keep_current boolean) TO ext_user;

GRANT EXECUTE ON FUNCTION revoke_all_my_sessions(p_keep_current boolean) TO int_auditor;

GRANT EXECUTE ON FUNCTION revoke_all_my_sessions(p_keep_current boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION revoke_all_my_sessions(p_keep_current boolean) TO int_coordinator;

GRANT EXECUTE ON FUNCTION revoke_all_my_sessions(p_keep_current boolean) TO int_finance;

GRANT EXECUTE ON FUNCTION revoke_all_my_sessions(p_keep_current boolean) TO int_hr;

GRANT EXECUTE ON FUNCTION revoke_all_my_sessions(p_keep_current boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION revoke_all_my_sessions(p_keep_current boolean) TO int_surveyor;

GRANT EXECUTE ON FUNCTION revoke_all_my_sessions(p_keep_current boolean) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION revoke_all_my_sessions(p_keep_current boolean) TO int_viewer;

GRANT EXECUTE ON FUNCTION revoke_my_session(p_session_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION revoke_my_session(p_session_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION revoke_my_session(p_session_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION revoke_my_session(p_session_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION revoke_my_session(p_session_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION revoke_my_session(p_session_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION revoke_my_session(p_session_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION revoke_my_session(p_session_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION revoke_my_session(p_session_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION revoke_my_session(p_session_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION role_assignment_grant(p_user_id uuid, p_db_role text, p_scope_type text, p_scope_unit_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION role_assignment_revoke(p_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION routing_rule_set(p_work_type text, p_region_code text, p_handling_unit_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_certificate_create(p_ship_id uuid, p_cert_code text, p_issue_date date, p_issuing_society_code text, p_status text, p_validity_type text, p_category text, p_internal_category text, p_expiry_date date, p_extended_date date, p_description text, p_remarks text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_certificate_create(p_ship_id uuid, p_cert_code text, p_issue_date date, p_issuing_society_code text, p_status text, p_validity_type text, p_category text, p_internal_category text, p_expiry_date date, p_extended_date date, p_description text, p_remarks text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_certificate_create(p_ship_id uuid, p_cert_code text, p_issue_date date, p_issuing_society_code text, p_status text, p_validity_type text, p_category text, p_internal_category text, p_expiry_date date, p_extended_date date, p_description text, p_remarks text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_certificate_create(p_ship_id uuid, p_cert_code text, p_issue_date date, p_issuing_society_code text, p_status text, p_validity_type text, p_category text, p_internal_category text, p_expiry_date date, p_extended_date date, p_description text, p_remarks text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_responsible_mts_unit_id uuid, p_parties jsonb, p_responsible_office_unit_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_responsible_mts_unit_id uuid, p_parties jsonb, p_responsible_office_unit_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_responsible_mts_unit_id uuid, p_parties jsonb, p_responsible_office_unit_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_status text, p_administration_type text, p_classed_by text, p_class_status text, p_main_class text, p_gross_tonnage numeric, p_deadweight integer, p_build_year integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_responsible_mts_unit_id uuid, p_parties jsonb, p_responsible_office_unit_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_set_responsible_office(p_ship_id uuid, p_responsible_office_unit_id uuid, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_set_responsible_office(p_ship_id uuid, p_responsible_office_unit_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_set_responsible_office(p_ship_id uuid, p_responsible_office_unit_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_set_responsible_office(p_ship_id uuid, p_responsible_office_unit_id uuid, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_next_due_date date, p_range_from_date date, p_range_to_date date, p_postponement_date date, p_schedule_status text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_next_due_date date, p_range_from_date date, p_range_to_date date, p_postponement_date date, p_schedule_status text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_next_due_date date, p_range_from_date date, p_range_to_date date, p_postponement_date date, p_schedule_status text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_next_due_date date, p_range_from_date date, p_range_to_date date, p_postponement_date date, p_schedule_status text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION staff_assignments(p_user_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_assignments(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION staff_directory() TO int_hr;

GRANT EXECUTE ON FUNCTION staff_directory() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION staff_position_close(p_user_id uuid, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_position_set(p_user_id uuid, p_job_title_code text, p_unit_id uuid, p_family_override text, p_line_manager_id uuid, p_valid_from timestamp with time zone, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_qualification_revoke(p_id uuid, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_qualification_revoke(p_id uuid, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION survey_request_accept(p_id uuid, p_reason text, p_triage_notes text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_request_accept(p_id uuid, p_reason text, p_triage_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION survey_request_create(p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_request_kind text) TO ext_user;

GRANT EXECUTE ON FUNCTION survey_request_create(p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_request_kind text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_request_create(p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_request_kind text) TO int_manager;

GRANT EXECUTE ON FUNCTION survey_request_create(p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_request_kind text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION survey_request_reject(p_id uuid, p_reason text, p_notes text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_request_reject(p_id uuid, p_reason text, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION survey_request_request_clarification(p_id uuid, p_reason text, p_notes text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_request_request_clarification(p_id uuid, p_reason text, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION survey_request_submit(p_id uuid, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION survey_request_submit(p_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_request_submit(p_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION survey_request_submit(p_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION survey_request_transfer(p_id uuid, p_new_office_unit_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_request_transfer(p_id uuid, p_new_office_unit_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION upload_claim_for_finalize(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_quarantine_path text) TO ext_user;

GRANT EXECUTE ON FUNCTION upload_claim_for_finalize(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_quarantine_path text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION upload_claim_for_finalize(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_quarantine_path text) TO int_manager;

GRANT EXECUTE ON FUNCTION upload_claim_for_finalize(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_quarantine_path text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION upload_claim_for_finalize(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_quarantine_path text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION upload_enqueue_scan(p_version_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION upload_enqueue_scan(p_version_id uuid) TO int_auditor;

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

GRANT EXECUTE ON FUNCTION upload_mark_pending_scan(p_upload_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION upload_mark_pending_scan(p_upload_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION upload_mark_pending_scan(p_upload_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION upload_mark_pending_scan(p_upload_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION upload_mark_pending_scan(p_upload_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone) TO ext_user;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone) TO int_coordinator;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone) TO int_manager;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone) TO int_surveyor;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION upload_release_finalize_claim(p_upload_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION upload_release_finalize_claim(p_upload_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION upload_release_finalize_claim(p_upload_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION upload_release_finalize_claim(p_upload_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION upload_release_finalize_claim(p_upload_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION upload_release_finalize_claim(p_upload_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION user_reactivate(p_user_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION user_reactivate(p_user_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION user_suspend(p_user_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION user_suspend(p_user_id uuid, p_reason text) TO int_sysadmin;

GRANT SELECT ON TABLE administration_types TO ext_user;

GRANT SELECT ON TABLE administration_types TO int_auditor;

GRANT SELECT ON TABLE administration_types TO int_compliance;

GRANT SELECT ON TABLE administration_types TO int_coordinator;

GRANT SELECT ON TABLE administration_types TO int_finance;

GRANT SELECT ON TABLE administration_types TO int_hr;

GRANT SELECT ON TABLE administration_types TO int_manager;

GRANT SELECT ON TABLE administration_types TO int_surveyor;

GRANT SELECT ON TABLE administration_types TO int_sysadmin;

GRANT SELECT ON TABLE administration_types TO int_viewer;

GRANT SELECT ON TABLE audit_changes TO int_compliance;

GRANT SELECT ON TABLE audit_changes TO int_sysadmin;

GRANT SELECT ON TABLE audit_events TO int_compliance;

GRANT SELECT ON TABLE audit_events TO int_manager;

GRANT SELECT ON TABLE audit_events TO int_sysadmin;

GRANT SELECT ON TABLE break_glass_accounts TO int_compliance;

GRANT SELECT ON TABLE break_glass_accounts TO int_sysadmin;

GRANT SELECT ON TABLE certificate_categories TO ext_user;

GRANT SELECT ON TABLE certificate_categories TO int_auditor;

GRANT SELECT ON TABLE certificate_categories TO int_compliance;

GRANT SELECT ON TABLE certificate_categories TO int_coordinator;

GRANT SELECT ON TABLE certificate_categories TO int_finance;

GRANT SELECT ON TABLE certificate_categories TO int_hr;

GRANT SELECT ON TABLE certificate_categories TO int_manager;

GRANT SELECT ON TABLE certificate_categories TO int_surveyor;

GRANT SELECT ON TABLE certificate_categories TO int_sysadmin;

GRANT SELECT ON TABLE certificate_categories TO int_viewer;

GRANT SELECT ON TABLE certificate_internal_categories TO ext_user;

GRANT SELECT ON TABLE certificate_internal_categories TO int_auditor;

GRANT SELECT ON TABLE certificate_internal_categories TO int_compliance;

GRANT SELECT ON TABLE certificate_internal_categories TO int_coordinator;

GRANT SELECT ON TABLE certificate_internal_categories TO int_finance;

GRANT SELECT ON TABLE certificate_internal_categories TO int_hr;

GRANT SELECT ON TABLE certificate_internal_categories TO int_manager;

GRANT SELECT ON TABLE certificate_internal_categories TO int_surveyor;

GRANT SELECT ON TABLE certificate_internal_categories TO int_sysadmin;

GRANT SELECT ON TABLE certificate_internal_categories TO int_viewer;

GRANT SELECT ON TABLE certificate_statuses TO ext_user;

GRANT SELECT ON TABLE certificate_statuses TO int_auditor;

GRANT SELECT ON TABLE certificate_statuses TO int_compliance;

GRANT SELECT ON TABLE certificate_statuses TO int_coordinator;

GRANT SELECT ON TABLE certificate_statuses TO int_finance;

GRANT SELECT ON TABLE certificate_statuses TO int_hr;

GRANT SELECT ON TABLE certificate_statuses TO int_manager;

GRANT SELECT ON TABLE certificate_statuses TO int_surveyor;

GRANT SELECT ON TABLE certificate_statuses TO int_sysadmin;

GRANT SELECT ON TABLE certificate_statuses TO int_viewer;

GRANT SELECT ON TABLE certificate_types TO ext_user;

GRANT SELECT ON TABLE certificate_types TO int_auditor;

GRANT SELECT ON TABLE certificate_types TO int_compliance;

GRANT SELECT ON TABLE certificate_types TO int_coordinator;

GRANT SELECT ON TABLE certificate_types TO int_finance;

GRANT SELECT ON TABLE certificate_types TO int_hr;

GRANT SELECT ON TABLE certificate_types TO int_manager;

GRANT SELECT ON TABLE certificate_types TO int_surveyor;

GRANT SELECT ON TABLE certificate_types TO int_sysadmin;

GRANT SELECT ON TABLE certificate_types TO int_viewer;

GRANT SELECT ON TABLE certificate_validity_types TO ext_user;

GRANT SELECT ON TABLE certificate_validity_types TO int_auditor;

GRANT SELECT ON TABLE certificate_validity_types TO int_compliance;

GRANT SELECT ON TABLE certificate_validity_types TO int_coordinator;

GRANT SELECT ON TABLE certificate_validity_types TO int_finance;

GRANT SELECT ON TABLE certificate_validity_types TO int_hr;

GRANT SELECT ON TABLE certificate_validity_types TO int_manager;

GRANT SELECT ON TABLE certificate_validity_types TO int_surveyor;

GRANT SELECT ON TABLE certificate_validity_types TO int_sysadmin;

GRANT SELECT ON TABLE certificate_validity_types TO int_viewer;

GRANT SELECT ON TABLE class_statuses TO ext_user;

GRANT SELECT ON TABLE class_statuses TO int_auditor;

GRANT SELECT ON TABLE class_statuses TO int_compliance;

GRANT SELECT ON TABLE class_statuses TO int_coordinator;

GRANT SELECT ON TABLE class_statuses TO int_finance;

GRANT SELECT ON TABLE class_statuses TO int_hr;

GRANT SELECT ON TABLE class_statuses TO int_manager;

GRANT SELECT ON TABLE class_statuses TO int_surveyor;

GRANT SELECT ON TABLE class_statuses TO int_sysadmin;

GRANT SELECT ON TABLE class_statuses TO int_viewer;

GRANT SELECT ON TABLE classification_societies TO ext_user;

GRANT SELECT ON TABLE classification_societies TO int_auditor;

GRANT SELECT ON TABLE classification_societies TO int_compliance;

GRANT SELECT ON TABLE classification_societies TO int_coordinator;

GRANT SELECT ON TABLE classification_societies TO int_finance;

GRANT SELECT ON TABLE classification_societies TO int_hr;

GRANT SELECT ON TABLE classification_societies TO int_manager;

GRANT SELECT ON TABLE classification_societies TO int_surveyor;

GRANT SELECT ON TABLE classification_societies TO int_sysadmin;

GRANT SELECT ON TABLE classification_societies TO int_viewer;

GRANT SELECT ON TABLE document_versions TO ext_user;

GRANT SELECT ON TABLE document_versions TO int_auditor;

GRANT SELECT ON TABLE document_versions TO int_compliance;

GRANT SELECT ON TABLE document_versions TO int_coordinator;

GRANT SELECT ON TABLE document_versions TO int_finance;

GRANT SELECT ON TABLE document_versions TO int_hr;

GRANT SELECT ON TABLE document_versions TO int_manager;

GRANT SELECT ON TABLE document_versions TO int_surveyor;

GRANT SELECT ON TABLE document_versions TO int_sysadmin;

GRANT SELECT ON TABLE document_versions TO int_viewer;

GRANT SELECT ON TABLE documents TO ext_user;

GRANT SELECT ON TABLE documents TO int_auditor;

GRANT SELECT ON TABLE documents TO int_compliance;

GRANT SELECT ON TABLE documents TO int_coordinator;

GRANT SELECT ON TABLE documents TO int_finance;

GRANT SELECT ON TABLE documents TO int_hr;

GRANT SELECT ON TABLE documents TO int_manager;

GRANT SELECT ON TABLE documents TO int_surveyor;

GRANT SELECT ON TABLE documents TO int_sysadmin;

GRANT SELECT ON TABLE documents TO int_viewer;

GRANT SELECT ON TABLE flags TO ext_user;

GRANT SELECT ON TABLE flags TO int_auditor;

GRANT SELECT ON TABLE flags TO int_compliance;

GRANT SELECT ON TABLE flags TO int_coordinator;

GRANT SELECT ON TABLE flags TO int_finance;

GRANT SELECT ON TABLE flags TO int_hr;

GRANT SELECT ON TABLE flags TO int_manager;

GRANT SELECT ON TABLE flags TO int_surveyor;

GRANT SELECT ON TABLE flags TO int_sysadmin;

GRANT SELECT ON TABLE flags TO int_viewer;

GRANT SELECT ON TABLE my_activity TO ext_user;

GRANT SELECT ON TABLE my_activity TO int_auditor;

GRANT SELECT ON TABLE my_activity TO int_compliance;

GRANT SELECT ON TABLE my_activity TO int_coordinator;

GRANT SELECT ON TABLE my_activity TO int_finance;

GRANT SELECT ON TABLE my_activity TO int_hr;

GRANT SELECT ON TABLE my_activity TO int_manager;

GRANT SELECT ON TABLE my_activity TO int_surveyor;

GRANT SELECT ON TABLE my_activity TO int_sysadmin;

GRANT SELECT ON TABLE my_activity TO int_viewer;

GRANT SELECT ON TABLE org_chart_nodes TO int_auditor;

GRANT SELECT ON TABLE org_chart_nodes TO int_compliance;

GRANT SELECT ON TABLE org_chart_nodes TO int_coordinator;

GRANT SELECT ON TABLE org_chart_nodes TO int_finance;

GRANT SELECT ON TABLE org_chart_nodes TO int_hr;

GRANT SELECT ON TABLE org_chart_nodes TO int_manager;

GRANT SELECT ON TABLE org_chart_nodes TO int_surveyor;

GRANT SELECT ON TABLE org_chart_nodes TO int_sysadmin;

GRANT SELECT ON TABLE org_chart_nodes TO int_viewer;

GRANT SELECT ON TABLE org_unit_hierarchy TO int_auditor;

GRANT SELECT ON TABLE org_unit_hierarchy TO int_compliance;

GRANT SELECT ON TABLE org_unit_hierarchy TO int_coordinator;

GRANT SELECT ON TABLE org_unit_hierarchy TO int_finance;

GRANT SELECT ON TABLE org_unit_hierarchy TO int_hr;

GRANT SELECT ON TABLE org_unit_hierarchy TO int_manager;

GRANT SELECT ON TABLE org_unit_hierarchy TO int_surveyor;

GRANT SELECT ON TABLE org_unit_hierarchy TO int_sysadmin;

GRANT SELECT ON TABLE org_unit_hierarchy TO int_viewer;

GRANT SELECT ON TABLE org_units TO ext_user;

GRANT SELECT ON TABLE org_units TO int_auditor;

GRANT SELECT ON TABLE org_units TO int_compliance;

GRANT SELECT ON TABLE org_units TO int_coordinator;

GRANT SELECT ON TABLE org_units TO int_finance;

GRANT SELECT ON TABLE org_units TO int_hr;

GRANT SELECT ON TABLE org_units TO int_manager;

GRANT SELECT ON TABLE org_units TO int_surveyor;

GRANT SELECT ON TABLE org_units TO int_sysadmin;

GRANT SELECT ON TABLE org_units TO int_viewer;

GRANT SELECT ON TABLE organizations TO ext_user;

GRANT SELECT ON TABLE organizations TO int_auditor;

GRANT SELECT ON TABLE organizations TO int_compliance;

GRANT SELECT ON TABLE organizations TO int_coordinator;

GRANT SELECT ON TABLE organizations TO int_finance;

GRANT SELECT ON TABLE organizations TO int_hr;

GRANT SELECT ON TABLE organizations TO int_manager;

GRANT SELECT ON TABLE organizations TO int_surveyor;

GRANT SELECT ON TABLE organizations TO int_sysadmin;

GRANT SELECT ON TABLE organizations TO int_viewer;

GRANT SELECT ON TABLE position_job_titles TO int_hr;

GRANT SELECT ON TABLE position_proposals TO int_hr;

GRANT SELECT ON TABLE position_proposals TO int_sysadmin;

GRANT SELECT ON TABLE position_units TO int_hr;

GRANT SELECT ON TABLE position_units TO int_sysadmin;

GRANT SELECT ON TABLE qualifications TO int_auditor;

GRANT SELECT ON TABLE qualifications TO int_compliance;

GRANT SELECT ON TABLE qualifications TO int_coordinator;

GRANT SELECT ON TABLE qualifications TO int_finance;

GRANT SELECT ON TABLE qualifications TO int_hr;

GRANT SELECT ON TABLE qualifications TO int_manager;

GRANT SELECT ON TABLE qualifications TO int_surveyor;

GRANT SELECT ON TABLE qualifications TO int_sysadmin;

GRANT SELECT ON TABLE qualifications TO int_viewer;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_node_particulars TO int_viewer;

GRANT SELECT ON TABLE ship_breakdown_nodes TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_nodes TO int_viewer;

GRANT SELECT ON TABLE ship_breakdowns TO ext_user;

GRANT SELECT ON TABLE ship_breakdowns TO int_auditor;

GRANT SELECT ON TABLE ship_breakdowns TO int_compliance;

GRANT SELECT ON TABLE ship_breakdowns TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdowns TO int_finance;

GRANT SELECT ON TABLE ship_breakdowns TO int_hr;

GRANT SELECT ON TABLE ship_breakdowns TO int_manager;

GRANT SELECT ON TABLE ship_breakdowns TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdowns TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdowns TO int_viewer;

GRANT SELECT ON TABLE ship_certificates TO ext_user;

GRANT SELECT ON TABLE ship_certificates TO int_auditor;

GRANT SELECT ON TABLE ship_certificates TO int_compliance;

GRANT SELECT ON TABLE ship_certificates TO int_coordinator;

GRANT SELECT ON TABLE ship_certificates TO int_finance;

GRANT SELECT ON TABLE ship_certificates TO int_hr;

GRANT SELECT ON TABLE ship_certificates TO int_manager;

GRANT SELECT ON TABLE ship_certificates TO int_surveyor;

GRANT SELECT ON TABLE ship_certificates TO int_sysadmin;

GRANT SELECT ON TABLE ship_certificates TO int_viewer;

GRANT SELECT ON TABLE ship_class_notations TO ext_user;

GRANT SELECT ON TABLE ship_class_notations TO int_auditor;

GRANT SELECT ON TABLE ship_class_notations TO int_compliance;

GRANT SELECT ON TABLE ship_class_notations TO int_coordinator;

GRANT SELECT ON TABLE ship_class_notations TO int_finance;

GRANT SELECT ON TABLE ship_class_notations TO int_hr;

GRANT SELECT ON TABLE ship_class_notations TO int_manager;

GRANT SELECT ON TABLE ship_class_notations TO int_surveyor;

GRANT SELECT ON TABLE ship_class_notations TO int_sysadmin;

GRANT SELECT ON TABLE ship_class_notations TO int_viewer;

GRANT SELECT ON TABLE ship_finding_comments TO ext_user;

GRANT SELECT ON TABLE ship_finding_comments TO int_auditor;

GRANT SELECT ON TABLE ship_finding_comments TO int_compliance;

GRANT SELECT ON TABLE ship_finding_comments TO int_coordinator;

GRANT SELECT ON TABLE ship_finding_comments TO int_finance;

GRANT SELECT ON TABLE ship_finding_comments TO int_hr;

GRANT SELECT ON TABLE ship_finding_comments TO int_manager;

GRANT SELECT ON TABLE ship_finding_comments TO int_surveyor;

GRANT SELECT ON TABLE ship_finding_comments TO int_sysadmin;

GRANT SELECT ON TABLE ship_finding_comments TO int_viewer;

GRANT SELECT ON TABLE ship_parties TO ext_user;

GRANT SELECT ON TABLE ship_parties TO int_auditor;

GRANT SELECT ON TABLE ship_parties TO int_compliance;

GRANT SELECT ON TABLE ship_parties TO int_coordinator;

GRANT SELECT ON TABLE ship_parties TO int_finance;

GRANT SELECT ON TABLE ship_parties TO int_hr;

GRANT SELECT ON TABLE ship_parties TO int_manager;

GRANT SELECT ON TABLE ship_parties TO int_surveyor;

GRANT SELECT ON TABLE ship_parties TO int_sysadmin;

GRANT SELECT ON TABLE ship_parties TO int_viewer;

GRANT SELECT ON TABLE ship_statuses TO ext_user;

GRANT SELECT ON TABLE ship_statuses TO int_auditor;

GRANT SELECT ON TABLE ship_statuses TO int_compliance;

GRANT SELECT ON TABLE ship_statuses TO int_coordinator;

GRANT SELECT ON TABLE ship_statuses TO int_finance;

GRANT SELECT ON TABLE ship_statuses TO int_hr;

GRANT SELECT ON TABLE ship_statuses TO int_manager;

GRANT SELECT ON TABLE ship_statuses TO int_surveyor;

GRANT SELECT ON TABLE ship_statuses TO int_sysadmin;

GRANT SELECT ON TABLE ship_statuses TO int_viewer;

GRANT SELECT ON TABLE ship_survey_audits TO ext_user;

GRANT SELECT ON TABLE ship_survey_audits TO int_auditor;

GRANT SELECT ON TABLE ship_survey_audits TO int_compliance;

GRANT SELECT ON TABLE ship_survey_audits TO int_coordinator;

GRANT SELECT ON TABLE ship_survey_audits TO int_finance;

GRANT SELECT ON TABLE ship_survey_audits TO int_hr;

GRANT SELECT ON TABLE ship_survey_audits TO int_manager;

GRANT SELECT ON TABLE ship_survey_audits TO int_surveyor;

GRANT SELECT ON TABLE ship_survey_audits TO int_sysadmin;

GRANT SELECT ON TABLE ship_survey_audits TO int_viewer;

GRANT SELECT ON TABLE ships TO ext_user;

GRANT SELECT ON TABLE ships TO int_auditor;

GRANT SELECT ON TABLE ships TO int_compliance;

GRANT SELECT ON TABLE ships TO int_coordinator;

GRANT SELECT ON TABLE ships TO int_finance;

GRANT SELECT ON TABLE ships TO int_hr;

GRANT SELECT ON TABLE ships TO int_manager;

GRANT SELECT ON TABLE ships TO int_surveyor;

GRANT SELECT ON TABLE ships TO int_sysadmin;

GRANT SELECT ON TABLE ships TO int_viewer;

GRANT SELECT ON TABLE staff_positions TO int_hr;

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

GRANT SELECT ON TABLE survey_audit_statuses TO ext_user;

GRANT SELECT ON TABLE survey_audit_statuses TO int_auditor;

GRANT SELECT ON TABLE survey_audit_statuses TO int_compliance;

GRANT SELECT ON TABLE survey_audit_statuses TO int_coordinator;

GRANT SELECT ON TABLE survey_audit_statuses TO int_finance;

GRANT SELECT ON TABLE survey_audit_statuses TO int_hr;

GRANT SELECT ON TABLE survey_audit_statuses TO int_manager;

GRANT SELECT ON TABLE survey_audit_statuses TO int_surveyor;

GRANT SELECT ON TABLE survey_audit_statuses TO int_sysadmin;

GRANT SELECT ON TABLE survey_audit_statuses TO int_viewer;

GRANT SELECT ON TABLE survey_requests TO ext_user;

GRANT SELECT ON TABLE survey_requests TO int_auditor;

GRANT SELECT ON TABLE survey_requests TO int_compliance;

GRANT SELECT ON TABLE survey_requests TO int_coordinator;

GRANT SELECT ON TABLE survey_requests TO int_finance;

GRANT SELECT ON TABLE survey_requests TO int_hr;

GRANT SELECT ON TABLE survey_requests TO int_manager;

GRANT SELECT ON TABLE survey_requests TO int_surveyor;

GRANT SELECT ON TABLE survey_requests TO int_sysadmin;

GRANT SELECT ON TABLE survey_requests TO int_viewer;

GRANT SELECT ON TABLE user_directory TO int_auditor;

GRANT SELECT ON TABLE user_directory TO int_compliance;

GRANT SELECT ON TABLE user_directory TO int_coordinator;

GRANT SELECT ON TABLE user_directory TO int_finance;

GRANT SELECT ON TABLE user_directory TO int_hr;

GRANT SELECT ON TABLE user_directory TO int_manager;

GRANT SELECT ON TABLE user_directory TO int_surveyor;

GRANT SELECT ON TABLE user_directory TO int_sysadmin;

GRANT SELECT ON TABLE user_directory TO int_viewer;

GRANT SELECT ON TABLE vessel_types_iacs TO ext_user;

GRANT SELECT ON TABLE vessel_types_iacs TO int_auditor;

GRANT SELECT ON TABLE vessel_types_iacs TO int_compliance;

GRANT SELECT ON TABLE vessel_types_iacs TO int_coordinator;

GRANT SELECT ON TABLE vessel_types_iacs TO int_finance;

GRANT SELECT ON TABLE vessel_types_iacs TO int_hr;

GRANT SELECT ON TABLE vessel_types_iacs TO int_manager;

GRANT SELECT ON TABLE vessel_types_iacs TO int_surveyor;

GRANT SELECT ON TABLE vessel_types_iacs TO int_sysadmin;

GRANT SELECT ON TABLE vessel_types_iacs TO int_viewer;

GRANT SELECT ON TABLE vessel_types_mms TO ext_user;

GRANT SELECT ON TABLE vessel_types_mms TO int_auditor;

GRANT SELECT ON TABLE vessel_types_mms TO int_compliance;

GRANT SELECT ON TABLE vessel_types_mms TO int_coordinator;

GRANT SELECT ON TABLE vessel_types_mms TO int_finance;

GRANT SELECT ON TABLE vessel_types_mms TO int_hr;

GRANT SELECT ON TABLE vessel_types_mms TO int_manager;

GRANT SELECT ON TABLE vessel_types_mms TO int_surveyor;

GRANT SELECT ON TABLE vessel_types_mms TO int_sysadmin;

GRANT SELECT ON TABLE vessel_types_mms TO int_viewer;
