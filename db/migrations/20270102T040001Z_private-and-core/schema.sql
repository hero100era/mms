-- ===== schema: private =====

set local search_path = '';

-- ----- source: db/src/private/10_audit_and_context.sql -----

-- Private helpers. These functions are referenced by policies and triggers in
-- later schemas, so the runner and plan database create them with
-- check_function_bodies = off.

create function private.claims()
returns jsonb
language sql
stable
as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb;
$$;

create function private.claim(p_claim text)
returns text
language sql
stable
as $$
  select nullif(private.claims() ->> p_claim, '');
$$;

create function private.audit_source()
returns text
language sql
stable
security definer
set search_path = ''
as $$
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

create function private.audit_redact(p_schema text, p_table text, p_row jsonb)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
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

create function private.change_log_append_only()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.event_append_only()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.audit_no_truncate()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception '%.% cannot be truncated', tg_table_schema, tg_table_name;
end;
$$;

revoke all on function private.audit_no_truncate() from public;

create function private.seal_append_only()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'audit_trail.seal is append-only';
end;
$$;

-- The seal chain is a database invariant, not a verifier convention. Without this,
-- a second writer (a second sealer deployment, a manual insert under audit_sealer)
-- could fork the chain or repeat a horizon, and the only thing that would notice is
-- the next verification run. Values are rejected, never repaired.
create function private.seal_chain_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.reconciliation_append_only()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'audit reconciliation records are append-only';
end;
$$;

create function private.crypto_shred_key_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.retention_purge_run_append_only()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'audit_trail.retention_purge_run is append-only';
end;
$$;

create function private.audit_capture()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.set_change_context(p_reason text, p_on_behalf_of uuid default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function private.claims() from public;
revoke all on function private.audit_source() from public;
revoke all on function private.claim(text) from public;
revoke all on function private.audit_redact(text, text, jsonb) from public;
revoke all on function private.change_log_append_only() from public;
revoke all on function private.event_append_only() from public;
revoke all on function private.seal_append_only() from public;
revoke all on function private.seal_chain_guard() from public;
revoke all on function private.reconciliation_append_only() from public;
revoke all on function private.crypto_shred_key_guard() from public;
revoke all on function private.retention_purge_run_append_only() from public;
revoke all on function private.audit_capture() from public;
revoke all on function private.set_change_context(text, uuid) from public;

grant execute on function private.claims() to int_compliance, int_sysadmin, int_manager;
grant execute on function private.claim(text) to int_compliance, int_sysadmin, int_manager;
-- private.set_change_context is called only from SECURITY DEFINER api functions
-- running as mms_owner; capability roles must not execute it directly.

create function private.org_unit_tree_check()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.org_unit_path_cascade()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.path::text is distinct from new.path::text or old.level is distinct from new.level then
    update core.org_unit
       set parent_id = parent_id
     where parent_id = new.id;
  end if;
  return null;
end;
$$;

-- True when the caller's active role is the sysadmin role. This is the
-- symmetric companion to assert_sysadmin(): the org functions branch on it to
-- pick the unconditional sysadmin path or the delegated, scope-limited one
-- (ADR-0018), so a delegated caller can be told `unauthorised` rather than the
-- body running the wrong branch.
create function private.is_sysadmin()
returns boolean
language sql
stable
set search_path = ''
as $$
  select private.caller_role() = 'int_sysadmin';
$$;

revoke all on function private.is_sysadmin() from public;
grant execute on function private.is_sysadmin() to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function private.assert_sysadmin()
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if private.caller_role() <> 'int_sysadmin' then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  perform set_config('mms.authority_title', 'System Administrator', true);
  perform set_config('mms.authority_unit_id', coalesce((select id::text from core.org_unit where unit_type = 'head_office' limit 1), ''), true);
end;
$$;

create function private.emit_event(
  p_event_type text,
  p_outcome text,
  p_subject_type text,
  p_subject_id uuid,
  p_scope_unit_id uuid,
  p_reason text,
  p_detail jsonb default '{}'::jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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

  -- E-07: Clear single-event authority snapshot GUCs so they never leak across calls,
  -- while preserving mms.reason / mms.on_behalf_of for subsequent change_log triggers in the same tx.
  perform set_config('mms.authority_rule_id', '', true);
  perform set_config('mms.authority_title', '', true);
  perform set_config('mms.authority_grade', '', true);
  perform set_config('mms.authority_unit_id', '', true);
end;
$$;

revoke all on function private.org_unit_tree_check() from public;
revoke all on function private.org_unit_path_cascade() from public;
revoke all on function private.assert_sysadmin() from public;

-- R1.1: `emit_event` is called only from within other SECURITY DEFINER functions
-- and from the audit-capture trigger. No capability role may call it directly: a
-- direct caller supplies its own `request.jwt.claims`, so a granted `int_sysadmin`
-- could stamp any `db_role` (e.g. `worker`) onto the audit trail. The trigger and
-- the definer bodies run as `mms_owner`, so the owner-only grant is sufficient.
revoke all on function private.emit_event(text, text, text, uuid, uuid, text, jsonb) from public;
revoke all on function private.emit_event(text, text, text, uuid, uuid, text, jsonb) from int_compliance, int_sysadmin;


-- CE-2: Enforce write-once immutability for official e-Certificate issuance metadata.
create function private.guard_certificate_issuance_immutability()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (old.utn is not null and new.utn is distinct from old.utn)
     or (old.data_snapshot is not null and new.data_snapshot is distinct from old.data_snapshot)
     or (old.pdf_sha256 is not null and new.pdf_sha256 is distinct from old.pdf_sha256)
     or (old.signed_at is not null and new.signed_at is distinct from old.signed_at)
     or (old.signer_subject is not null and new.signer_subject is distinct from old.signer_subject)
     or (old.signature_level is not null and new.signature_level is distinct from old.signature_level)
     or (old.issued_pdf_storage_key is not null and new.issued_pdf_storage_key is distinct from old.issued_pdf_storage_key) then
    raise exception 'certificate_issuance_immutable: issued e-Certificate snapshot and signature metadata are write-once'
      using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function private.guard_certificate_issuance_immutability() from public;

-- Single source of truth for the system's own classification society code (A4).
create function private.own_society_code()
returns varchar(20)
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select cs.code from core.classification_society cs where cs.is_own_society is true limit 1),
    'RINA'::varchar(20)
  );
$$;
revoke all on function private.own_society_code() from public;

-- ----- source: db/src/private/20_caller_and_scope.sql -----

create function private.uid()
returns uuid
language sql
stable
as $$
  select nullif(private.claim('sub'), '')::uuid;
$$;

-- The role that called the current function, recovered despite SECURITY DEFINER.
--
-- Naive guards such as `if session_user <> worker then raise ...` do nothing:
-- both `session_user` and `current_user` are rewritten to the definer for the
-- duration of a SECURITY DEFINER call, so the comparison inspects mms_owner.
-- See ADR-0017 for the incident that motivated this helper and the lint rule in
-- db/scripts/lint-schema.ts that now forbids those comparisons outright.
create function private.caller_role()
returns text
language plpgsql
stable
set search_path = ''
as $$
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

-- True when the caller is the `worker` login process (outbox poller, Entra sync,
-- malware scanner). A PostgREST request can never satisfy this: PostgREST always
-- authenticates as `authenticator` and then switches to a capability role, so the
-- `role` GUC reads `authenticator` or the capability role, never `worker`. A
-- `worker`-role JWT is refused independently by private.pre_request().
create function private.is_worker()
returns boolean
language sql
stable
as $$
  select private.caller_role() = 'worker';
$$;

-- True only for the break-glass runbook login. It is a NOLOGIN role with no
-- capability-role membership (ADR-0020), so a PostgREST request can never
-- satisfy this even if a JWT claims the name. Keep the role literal in this one
-- reviewed location instead of repeating it in every runbook function (R1.1).
create function private.is_emergency()
returns boolean
language sql
stable
as $$
  select private.caller_role() = 'mms_emergency';
$$;

revoke all on function private.caller_role() from public;
revoke all on function private.is_worker() from public;
revoke all on function private.is_emergency() from public;

grant execute on function private.caller_role() to web_anon, worker, ext_user,
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.is_worker() to web_anon, worker, ext_user,
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.is_emergency() to mms_emergency, int_sysadmin;

-- Privileged maintenance RPCs are restricted to the worker login or an
-- explicitly authorised sysadmin. `private.active_role()` reads a JWT claim and
-- is NULL for a direct call made without claims; `not (x or NULL)` is NULL, so a
-- guard written inline SKIPS its deny branch and fails open. Keeping the null
-- handling in this one reviewed helper closes that path for every caller (R1.1).
-- The worker login is not a capability role and holds no EXECUTE on
-- claims()/active_role(), so the second branch must not run for it. PL/pgSQL
-- evaluates it lazily; the exception handler also denies a caller that cannot
-- execute active_role() at all (it is, by definition, not the sysadmin role).
create function private.is_worker_or_admin()
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if private.is_worker() then
    return true;
  end if;
  return private.caller_role() = 'int_sysadmin';
end;
$$;

revoke all on function private.is_worker_or_admin() from public;
grant execute on function private.is_worker_or_admin() to worker, int_hr, int_sysadmin;

create function private.active_role()
returns text
language sql
stable
as $$
  select private.claim('role');
$$;
grant execute on function private.active_role() to worker;

create function private.stamp()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.created_at := coalesce(new.created_at, now());
    if private.caller_role() like 'int_%' or private.caller_role() = 'ext_user' then
      new.created_by := coalesce(private.uid(), new.created_by);
    else
      new.created_by := coalesce(new.created_by, private.uid());
    end if;
    new.updated_at := now();
    new.updated_by := coalesce(private.uid(), new.updated_by);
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

create function private.my_scope()
returns table(is_global boolean, unit_ids uuid[])
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(bool_or(a.scope_type = 'global'), false),
         coalesce(array_agg(a.scope_unit_id) filter (where a.scope_type = 'unit'), '{}')
  from iam.role_assignment a
  where a.user_id = private.uid()
    and a.db_role = private.active_role()
    and a.revoked_at is null
    and a.valid @> now();
$$;

create function private.my_units()
returns uuid[]
language sql
stable
security definer
set search_path = ''
as $$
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

create function private.my_offices()
returns uuid[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(array_agg(u.id), '{}')
    from core.org_unit u
   where u.id = any (private.my_units())
     and u.unit_type = 'station'
     and u.active;
$$;

create function private.my_handling_offices()
returns uuid[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(array_agg(u.id), '{}')
    from core.org_unit u
   where u.id = any (private.my_units())
     and u.unit_type in ('station', 'regional_office')
     and u.active;
$$;

create function private.my_writable_org_ids()
returns uuid[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(array_agg(m.org_id), '{}')
    from iam.org_membership m
   where m.user_id = private.uid()
     and m.revoked_at is null
     and m.valid @> now()
     and m.member_role in ('org_admin', 'requester');
$$;

create function private.my_org_ids()
returns uuid[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(array_agg(m.org_id), '{}')
  from iam.org_membership m
  where m.user_id = private.uid()
    and m.revoked_at is null
    and m.valid @> now();
$$;

create function private.my_admin_org_ids()
returns uuid[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(array_agg(m.org_id), '{}')
    from iam.org_membership m
   where m.user_id = private.uid()
     and m.revoked_at is null
     and m.valid @> now()
     and m.member_role = 'org_admin';
$$;

-- R-24 / RLS-01: Client portal ship visibility governed by each organization's
-- org_admin-configured portal_visible_party_roles.
create function private.ext_can_read_ship(p_ship_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if exists (
    select 1
      from fleet.ship_party sp
      join party.organization o on o.id = sp.org_id
     where sp.ship_id = p_ship_id
       and sp.org_id = any (private.my_org_ids())
       and sp.valid @> now()
       and sp.party_role = any (o.portal_visible_party_roles)
  ) then
    return true;
  end if;

  -- ADR-0046 (PA-8): external orgs participating in a PA project covering this ship
  if exists (
    select 1
      from pa.project_vessel pv
      join pa.project_party pp on pp.project_id = pv.project_id
     where pv.ship_id = p_ship_id
       and pp.org_id = any (private.my_org_ids())
  ) then
    return true;
  end if;

  return false;
end;
$$;

create function private.shares_active_org(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from iam.org_membership m
     where m.user_id = p_user_id
       and m.revoked_at is null
       and m.valid @> now()
       and m.org_id = any (private.my_org_ids())
  );
$$;

create function private.is_valid_imo_number(p_imo text)
returns boolean
language sql
immutable
as $$
  select p_imo ~ '^[0-9]{7}$'
     and (
       (
         substring(p_imo, 1, 1)::int * 7
         + substring(p_imo, 2, 1)::int * 6
         + substring(p_imo, 3, 1)::int * 5
         + substring(p_imo, 4, 1)::int * 4
         + substring(p_imo, 5, 1)::int * 3
         + substring(p_imo, 6, 1)::int * 2
       ) % 10
     ) = substring(p_imo, 7, 1)::int;
$$;

create function private.ship_identity_label(p_ship_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select
    case
      when s.imo_number is not null then 'IMO ' || s.imo_number
      when s.yard_hull_no is not null then 'Yard ' || coalesce(b.name, 'Unknown') || '/' || s.yard_hull_no
      when s.official_number is not null then 'Official ' || s.official_number
      when s.registry_number is not null then 'Reg ' || s.registry_number
      else 'Unnumbered'
    end || ' (Class #' || s.class_number::text || ')'
  from fleet.ship s
  left join party.organization b on b.id = s.builder_org_id
  where s.id = p_ship_id;
$$;
revoke all on function private.ship_identity_label(uuid) from public;
grant execute on function private.ship_identity_label(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create function private.org_active_member_count(p_org_id uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when private.caller_role() = 'web_anon' then null::integer
    when private.caller_role() = 'ext_user'
     and not (p_org_id = any (private.my_org_ids())) then null::integer
    else (
      select count(*)::integer
        from iam.org_membership m
        join iam.app_user u on u.id = m.user_id
       where m.org_id = p_org_id
         and m.revoked_at is null
         and m.valid @> now()
         and u.status <> 'deactivated'
    )
  end;
$$;

create function private.org_admin_user_id(p_org_id uuid)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when private.caller_role() = 'web_anon' then null::uuid
    when private.caller_role() = 'ext_user'
     and not (p_org_id = any (private.my_org_ids())) then null::uuid
    else (
      select m.user_id
        from iam.org_membership m
        join iam.app_user u on u.id = m.user_id
       where m.org_id = p_org_id
         and m.member_role = 'org_admin'
         and m.revoked_at is null
         and m.valid @> now()
         and u.status <> 'deactivated'
       limit 1
    )
  end;
$$;

create function private.org_admin_name(p_org_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when private.caller_role() = 'web_anon' then null::text
    when private.caller_role() = 'ext_user'
     and not (p_org_id = any (private.my_org_ids())) then null::text
    else (
      select u.display_name
        from iam.org_membership m
        join iam.app_user u on u.id = m.user_id
       where m.org_id = p_org_id
         and m.member_role = 'org_admin'
         and m.revoked_at is null
         and m.valid @> now()
         and u.status <> 'deactivated'
       limit 1
    )
  end;
$$;

create function private.org_admin_email(p_org_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when private.caller_role() = 'web_anon' then null::text
    when private.caller_role() = 'ext_user'
     and not (p_org_id = any (private.my_org_ids())) then null::text
    else (
      select coalesce(m.work_email, u.email)
        from iam.org_membership m
        join iam.app_user u on u.id = m.user_id
       where m.org_id = p_org_id
         and m.member_role = 'org_admin'
         and m.revoked_at is null
         and m.valid @> now()
         and u.status <> 'deactivated'
       limit 1
    )
  end;
$$;

create function private.my_position()
returns table(job_title_code text, job_family text, grade int, unit_id uuid, unit_type text)
language sql
stable
security definer
set search_path = ''
as $$
  select p.job_title_code, p.job_family, t.grade, p.unit_id, u.unit_type
  from iam.staff_position p
  join iam.job_title t on t.code = p.job_title_code
  join core.org_unit u on u.id = p.unit_id
  where p.user_id = private.uid()
    and p.valid @> now();
$$;

create function private.my_reports()
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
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

revoke all on function private.uid() from public;
revoke all on function private.active_role() from public;
revoke all on function private.stamp() from public;
revoke all on function private.my_scope() from public;
revoke all on function private.my_units() from public;
revoke all on function private.my_offices() from public;
revoke all on function private.my_handling_offices() from public;
revoke all on function private.my_writable_org_ids() from public;
revoke all on function private.my_org_ids() from public;
revoke all on function private.my_admin_org_ids() from public;
revoke all on function private.ext_can_read_ship(uuid) from public;
grant execute on function private.ext_can_read_ship(uuid) to ext_user;
revoke all on function private.shares_active_org(uuid) from public;
revoke all on function private.is_valid_imo_number(text) from public;
revoke all on function private.org_active_member_count(uuid) from public;
revoke all on function private.org_admin_user_id(uuid) from public;
revoke all on function private.org_admin_name(uuid) from public;
revoke all on function private.org_admin_email(uuid) from public;
revoke all on function private.my_position() from public;
revoke all on function private.my_reports() from public;
revoke all on function private.claims() from public;
revoke all on function private.claim(text) from public;

grant execute on function private.claims() to
  web_anon, ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.claim(text) to
  web_anon, ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.uid() to
  web_anon, ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.active_role() to
  web_anon, ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.my_scope() to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.my_units() to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.my_offices() to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.my_handling_offices() to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.my_org_ids() to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.my_admin_org_ids() to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.shares_active_org(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.is_valid_imo_number(text) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.org_active_member_count(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.org_admin_user_id(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.org_admin_name(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.org_admin_email(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.my_position() to
  int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;
grant execute on function private.my_reports() to
  int_manager, int_compliance, int_hr, int_sysadmin;

create function private.app_user_revoke_sessions()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.role_assignment_sod()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function private.app_user_revoke_sessions() from public;
revoke all on function private.role_assignment_sod() from public;

-- PostgREST pre-request gate (I-03). The JWT signature/audience/expiry are
-- verified by PostgREST; this function re-validates the session and assignment
-- on every request so revocation and expiry are immediate.
create function private.pre_request()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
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

revoke all on function private.pre_request() from public;
grant execute on function private.pre_request() to web_anon, ext_user, int_viewer, int_surveyor,
  int_auditor, int_coordinator, int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- I-06: scope and authority checks. Callers are definer API functions, so
-- these helpers are not exposed to PostgREST directly.
create function private.assert_in_scope(p_unit_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_unit_id is null then
    raise exception 'unit_required' using errcode = '22023';
  end if;
  if p_unit_id = any (private.my_units())
     or p_unit_id = any (private.my_offices()) then
    return;
  end if;
  raise exception 'out_of_scope' using
    errcode = '42501',
    detail = jsonb_build_object('event', 'authz.denied.out_of_scope', 'subject_kind', 'org_unit', 'subject_id', p_unit_id, 'org_unit_id', p_unit_id, 'role', private.active_role())::text;
end;
$$;

-- R1.6 / ADR-0022: break-glass exists to restore platform administration, not
-- to exercise business authority. The matrix is data, checked here at the one
-- point every regulated operation passes through. A forged `src=break_glass`
-- claim can only cause additional denials, so the check is fail-closed.
create function private.assert_not_break_glass(p_action_code text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (private.audit_source() = 'break_glass'
      or exists (select 1 from iam.break_glass_account b where b.user_id = private.uid()))
     and exists (
       select 1 from iam.break_glass_forbidden_action f
        where f.action_code = p_action_code
     ) then
    raise exception 'break_glass_forbidden_operation' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'authz.denied.break_glass_forbidden', 'subject_kind', 'authority_rule', 'action', p_action_code, 'role', private.active_role())::text;
  end if;
end;
$$;

revoke all on function private.assert_not_break_glass(text) from public;

-- Centralized capability-role guard (DUP-01) so API RPCs do not duplicate inline
-- `if v_role not in (...)` lists.
create function private.assert_role_in(p_allowed text[])
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
begin
  if not (v_role = any (p_allowed)) then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  return v_role;
end;
$$;

revoke all on function private.assert_role_in(text[]) from public;

-- Centralized vessel target-scope guard (DUP-02 / SEC-02): enforces responsible-office
-- scope when assigned, and requires global scope when unassigned.
create function private.assert_ship_in_scope(p_responsible_office_unit_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(private.active_role(), '') = 'int_sysadmin' then
    return;
  end if;
  if p_responsible_office_unit_id is not null then
    perform private.assert_in_scope(p_responsible_office_unit_id);
  elsif not exists (select 1 from private.my_scope() where is_global) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
end;
$$;

revoke all on function private.assert_ship_in_scope(uuid) from public;

create function private.assert_authority(p_action_code text, p_amount numeric default null)
returns table(rule_id uuid, title text, grade int, unit_id uuid, unit_type text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_position record;
  v_rule record;
begin
  -- Enforce the explicit break-glass prohibition before any position lookup.
  perform private.assert_not_break_glass(p_action_code);

  select * into v_position from private.my_position();
  if not found then
    raise exception 'insufficient_authority' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'authz.denied.insufficient_authority', 'subject_kind', 'authority_rule', 'action', p_action_code, 'role', private.active_role(), 'reason', 'no_position')::text;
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
    raise exception 'insufficient_authority' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'authz.denied.insufficient_authority', 'subject_kind', 'authority_rule', 'org_unit_id', v_position.unit_id, 'action', p_action_code, 'role', private.active_role(), 'title', v_position.job_title_code, 'grade', v_position.grade, 'unit_type', v_position.unit_type, 'amount', p_amount)::text;
  end if;

  if v_rule.requires_qualification then
    if not private.user_has_active_qualification(private.uid(), p_action_code) then
      raise exception 'insufficient_authority' using
        errcode = '42501',
        detail = jsonb_build_object('event', 'authz.denied.insufficient_authority', 'subject_kind', 'authority_rule', 'subject_id', v_rule.id, 'org_unit_id', v_position.unit_id, 'action', p_action_code, 'role', private.active_role(), 'reason', 'qualification_required')::text;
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

revoke all on function private.assert_in_scope(uuid) from public;
revoke all on function private.assert_authority(text, numeric) from public;
-- assert_in_scope and assert_authority are called only from SECURITY DEFINER
-- api functions running as mms_owner; capability roles must not execute them directly.

create function private.explain_authority(
  p_action_code text,
  p_amount numeric default null,
  p_unit_id uuid default null,
  p_record_id uuid default null
)
returns table(
  allowed boolean,
  reason_code text,
  action_code text,
  rule_id uuid,
  details jsonb
)
language plpgsql
security definer
set search_path = ''
as $$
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
      select user_id into v_qual_user from qual.staff_matrix_entry where id = p_record_id;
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
    if not private.user_has_active_qualification(v_uid, p_action_code) then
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

revoke all on function private.explain_authority(text, numeric, uuid, uuid) from public;
grant execute on function private.explain_authority(text, numeric, uuid, uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function private.assert_role_eligible(p_user_id uuid, p_db_role text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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
  raise exception 'role_not_eligible' using
    errcode = '42501',
    detail = jsonb_build_object('event', 'authz.denied.insufficient_authority', 'subject_kind', 'app_user', 'subject_id', p_user_id, 'role', p_db_role, 'reason', 'role_not_eligible')::text;
end;
$$;

revoke all on function private.assert_role_eligible(uuid, text) from public;


-- E-02 / R-07: True only when the document has at least one version and its latest revision is clean-scanned.
create function private.document_latest_version_clean(p_document_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (
      select dv.scan_status = 'clean'
        from core.document_version dv
       where dv.document_id = p_document_id
       order by dv.revision_no desc
       limit 1
    ),
    false
  );
$$;
revoke all on function private.document_latest_version_clean(uuid) from public;

-- S-4: Enforce role membership against the single-source iam.capability table.
create function private.assert_capability(p_action_code text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.active_role();
begin
  if v_role is null or not exists (
    select 1
      from iam.capability c
     where c.action_code = p_action_code
       and c.role = v_role
  ) then
    raise exception 'insufficient_privilege' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'authz.denied.insufficient_authority', 'subject_kind', 'capability', 'action', p_action_code, 'role', v_role)::text;
  end if;
end;
$$;

revoke all on function private.assert_capability(text) from public;

-- ----- source: db/src/private/30_jobs_and_directory.sql -----

create function private.job_poll(p_limit int default 10)
returns table(id uuid, kind text, payload jsonb, attempts int, enqueued_by uuid)
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.job_claim(
  p_limit int default 10,
  p_lease_seconds int default 60,
  p_worker_id text default null
)
returns table(
  id uuid,
  kind text,
  payload jsonb,
  attempts int,
  max_attempts int,
  lease_expires_at timestamptz,
  leased_by text,
  enqueued_by uuid
)
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.job_begin(
  p_job_id uuid,
  p_lease_seconds int default 60,
  p_worker_id text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.job_complete(
  p_job_id uuid,
  p_status text default 'done',
  p_error text default null,
  p_error_class text default null,
  p_retry_delay_seconds int default null,
  p_worker_id text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.job_heartbeat(
  p_job_id uuid,
  p_extend_seconds int default 60,
  p_worker_id text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function private.job_poll(int) from public;
revoke all on function private.job_claim(int, int, text) from public;
revoke all on function private.job_begin(uuid, int, text) from public;
revoke all on function private.job_complete(uuid, text, text, text, int, text) from public;
create function private.job_heartbeat_batch(
  p_job_ids uuid[],
  p_extend_seconds int default 60,
  p_worker_id text default null
)
returns table(job_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function private.job_heartbeat(uuid, int, text) from public;
revoke all on function private.job_heartbeat_batch(uuid[], int, text) from public;

grant usage on schema private to worker;
grant execute on function private.job_poll(int) to worker;
grant execute on function private.job_claim(int, int, text) to worker;
grant execute on function private.job_begin(uuid, int, text) to worker;
grant execute on function private.job_complete(uuid, text, text, text, int, text) to worker;
grant execute on function private.job_heartbeat(uuid, int, text) to worker;
grant execute on function private.job_heartbeat_batch(uuid[], int, text) to worker;

-- R8.5: Transactional security alert enqueuing into core.outbox.
-- Security-critical events (break-glass, seal failure, reconciliation discrepancy,
-- malware, WORM corruption) commit transactionally with this function, delegating
-- delivery to the durable outbox lease/retry/dead-letter processor.
create function private.enqueue_security_alert(
  p_alert_type text,
  p_severity text,
  p_source text,
  p_message text,
  p_details jsonb default '{}'::jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function private.enqueue_security_alert(text, text, text, text, jsonb) from public;
grant execute on function private.enqueue_security_alert(text, text, text, text, jsonb) to audit_sealer, worker, auth_gateway;

create function private.user_directory_grade(p_user_id uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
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

create function private.is_internal_caller()
returns boolean
language sql
stable
as $$
  select coalesce(private.active_role(), '') in (
    'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
    'int_manager', 'int_compliance', 'int_hr', 'int_training', 'int_finance', 'int_sysadmin'
  );
$$;

create function private.user_directory_line_manager(p_user_id uuid)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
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

create function private.org_chart_direct_reports_count(p_user_id uuid)
returns bigint
language sql
stable
security definer
set search_path = ''
as $$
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

revoke all on function private.is_internal_caller() from public;
revoke all on function private.user_directory_grade(uuid) from public;
revoke all on function private.user_directory_line_manager(uuid) from public;
revoke all on function private.org_chart_direct_reports_count(uuid) from public;

grant execute on function private.is_internal_caller() to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant execute on function private.user_directory_grade(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant execute on function private.user_directory_line_manager(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant execute on function private.org_chart_direct_reports_count(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- ----- source: db/src/private/40_surveys_and_documents.sql -----

-- Multi-type vessel helpers backed by fleet.ship_type.
create or replace function private.ship_all_types_iacs(p_ship_id uuid)
returns text[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_codes text[];
begin
  if p_ship_id is null then
    return '{}'::text[];
  end if;
  select coalesce(array_agg(distinct upper(btrim(st.type_iacs::text)) order by upper(btrim(st.type_iacs::text))), '{}'::text[])
    into v_codes
    from fleet.ship_type st
   where st.ship_id = p_ship_id
     and st.type_iacs is not null;
  return v_codes;
end;
$$;

revoke all on function private.ship_all_types_iacs(uuid) from public;
grant execute on function private.ship_all_types_iacs(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace function private.ship_all_types_mms(p_ship_id uuid)
returns text[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_codes text[];
begin
  if p_ship_id is null then
    return '{}'::text[];
  end if;
  select coalesce(array_agg(distinct upper(btrim(st.type_mms::text)) order by upper(btrim(st.type_mms::text))), '{}'::text[])
    into v_codes
    from fleet.ship_type st
   where st.ship_id = p_ship_id
     and st.type_mms is not null;
  return v_codes;
end;
$$;

revoke all on function private.ship_all_types_mms(uuid) from public;
grant execute on function private.ship_all_types_mms(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace function private.ship_primary_type_iacs(p_ship_id uuid)
returns varchar(2)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_code varchar(2);
begin
  if p_ship_id is null then
    return null;
  end if;
  select st.type_iacs
    into v_code
    from fleet.ship_type st
   where st.ship_id = p_ship_id
   order by st.is_primary desc, st.created_at asc, st.id asc
   limit 1;
  return v_code;
end;
$$;

revoke all on function private.ship_primary_type_iacs(uuid) from public;
grant execute on function private.ship_primary_type_iacs(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace function private.ship_primary_type_mms(p_ship_id uuid)
returns varchar(2)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_code varchar(2);
begin
  if p_ship_id is null then
    return null;
  end if;
  select st.type_mms
    into v_code
    from fleet.ship_type st
   where st.ship_id = p_ship_id
   order by st.is_primary desc, st.created_at asc, st.id asc
   limit 1;
  return v_code;
end;
$$;

revoke all on function private.ship_primary_type_mms(uuid) from public;
grant execute on function private.ship_primary_type_mms(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;


create function private.survey_request_office_check()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function private.survey_request_office_check() from public;

-- ADR-0029 §1.2: Shared email-list normalizer and validator used by create & update.
create function private.normalize_additional_emails(p_emails text[])
returns text[]
language plpgsql
immutable
security definer
set search_path = ''
as $$
declare
  v_emails text[] := '{}'::text[];
begin
  if coalesce(cardinality(p_emails), 0) > 20 then
    raise exception 'too_many_additional_emails' using errcode = '22023';
  end if;

  select coalesce(array_agg(email order by first_ord), '{}'::text[])
    into v_emails
    from (
      select lower(btrim(e)) as email, min(ord) as first_ord
        from unnest(coalesce(p_emails, '{}'::text[])) with ordinality as t(e, ord)
       where nullif(btrim(e), '') is not null
       group by lower(btrim(e))
    ) s;

  if cardinality(v_emails) > 20 then
    raise exception 'too_many_additional_emails' using errcode = '22023';
  end if;

  if exists (
    select 1
      from unnest(v_emails) as e
     where length(e) < 3
        or length(e) > 254
        or e !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$'
  ) then
    raise exception 'invalid_additional_email' using errcode = '22023';
  end if;

  return v_emails;
end;
$$;

revoke all on function private.normalize_additional_emails(text[]) from public;

-- ADR-0029 §1.2: Shared station auto-routing helper used by create & update.
create function private.resolve_survey_request_office(
  p_request_kind text,
  p_ship_id uuid,
  p_org_id uuid,
  p_office_unit_id uuid,
  p_port_code text,
  p_port_name text,
  p_role text
)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_office_unit_id uuid := p_office_unit_id;
  v_port_code_upper text := nullif(upper(btrim(p_port_code)), '');
  v_port_name_lower text := nullif(lower(btrim(p_port_name)), '');
  v_station_type text;
begin
  if v_office_unit_id is null then
    -- Company-level DOC requests route directly to the company's responsible office when set.
    if p_request_kind = 'doc' then
      select o.responsible_office_unit_id
        into v_office_unit_id
        from party.organization o
        join core.org_unit u on u.id = o.responsible_office_unit_id
       where o.id = p_org_id
         and o.status = 'active'
         and u.active
         and u.unit_type in ('station', 'regional_office')
         and (
           p_role not in ('int_coordinator', 'int_manager')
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
           p_role not in ('int_coordinator', 'int_manager')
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
    if v_office_unit_id is null and p_request_kind = 'ship' then
      select u.id
        into v_office_unit_id
        from fleet.ship s
        join core.org_unit u on u.id = s.responsible_office_unit_id
       where s.id = p_ship_id
         and u.active
         and u.unit_type in ('station', 'regional_office')
         and (
           p_role not in ('int_coordinator', 'int_manager')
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
             p_role not in ('int_coordinator', 'int_manager')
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
             p_role not in ('int_coordinator', 'int_manager')
             or u.id = any (private.my_handling_offices())
           );
      end if;
    end if;

    -- 3. Final fallback when neither port nor responsible office resolves an office.
    if v_office_unit_id is null and p_role in ('int_coordinator', 'int_manager') then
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

  return v_office_unit_id;
end;
$$;

revoke all on function private.resolve_survey_request_office(text, uuid, uuid, uuid, text, text, text) from public;

-- ADR-0029 §3.3: Prevent reviewer from appearing in survey.job_participant on the same job.
create function private.job_participant_sod_check()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_lead uuid;
  v_reviewer uuid;
begin
  select j.lead_user_id, j.reviewer_user_id
    into v_lead, v_reviewer
    from survey.job j
   where j.id = new.job_id;

  if v_reviewer is not null and new.user_id = v_reviewer then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;
  if v_lead is not null and new.user_id = v_lead then
    raise exception 'lead_cannot_be_participant' using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function private.job_participant_sod_check() from public;

create function private.job_reviewer_sod_check()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.reviewer_user_id is not null and exists (
    select 1
      from survey.job_participant jp
     where jp.job_id = new.id
       and jp.user_id = new.reviewer_user_id
  ) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke all on function private.job_reviewer_sod_check() from public;

-- ADR-0029 Phase 5: Resolve handling_unit_id for routed streams (routed manual_support).
create function private.resolve_job_handling_unit(
  p_job_type text,
  p_office_unit_id uuid
)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_unit_id uuid;
begin
  if p_job_type = 'manual_support' then
    select rr.handling_unit_id
      into v_unit_id
      from core.routing_rule rr
      join core.org_unit u on u.id = rr.handling_unit_id
     where rr.work_type = 'manual_support.job'
       and rr.valid @> now()
       and u.active is true
     order by u.code asc
     limit 1;
    return v_unit_id;
  end if;

  return null;
end;
$$;

revoke all on function private.resolve_job_handling_unit(text, uuid) from public;

create function private.user_active_grade(p_user_id uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select jt.grade
    from iam.staff_position sp
    join iam.job_title jt on jt.code = sp.job_title_code
   where sp.user_id = p_user_id
     and sp.valid @> now()
   order by jt.grade desc
   limit 1;
$$;

revoke all on function private.user_active_grade(uuid) from public;

create function private.user_has_active_qualification(
  p_user_id uuid,
  p_action_code text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from qual.staff_matrix_entry sme
      join qual.matrix_row r on r.code = sme.row_code
     where sme.user_id = p_user_id
       and sme.revoked_at is null
       and sme.status = 'active'
       and sme.valid @> now()
       and (
         (p_action_code = 'survey.report.release'
           and r.section in ('class', 'class_module', 'statutory')
           and sme.level in ('Q', 'L'))
         or (p_action_code = 'survey.report.countersign'
           and r.section in ('class', 'class_module', 'statutory')
           and sme.level = 'L')
         or (p_action_code = 'audit_trail.report.release'
           and (r.section = 'auditor' or r.code in ('ISM', 'ISPS', 'MLC'))
           and sme.level in ('Q', 'L'))
         or (p_action_code in ('mts.report.technical_review', 'mts.condition_of_class.approve')
           and (
             ((r.section = 'plan_approval' or r.code like 'PA_%') and sme.level in ('Q', 'L'))
             or (r.section in ('class', 'class_module', 'statutory') and sme.level = 'L')
           ))
       )
  );
$$;

revoke all on function private.user_has_active_qualification(uuid, text) from public;

-- RO Code Phase 3/4: Returns true if the staff member has a recorded activity monitoring
-- result whose latest outcome is 'unsatisfactory' or whose next_monitoring_due has passed.
create function private.user_has_overdue_monitoring(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  with latest as (
    select outcome, next_monitoring_due
      from qual.activity_monitoring_record
     where monitored_user_id = p_user_id
     order by monitoring_date desc, created_at desc
     limit 1
  )
  select coalesce(
    (select outcome = 'unsatisfactory' or next_monitoring_due < current_date from latest),
    false
  );
$$;

revoke all on function private.user_has_overdue_monitoring(uuid) from public;

-- ADR-0030 Phase 4: Returns true if the staff member holds an active flag administration
-- delegation (either dedicated qual.flag_authorization or flag_codes on an active qualification).
create function private.user_has_flag_authorization(p_user_id uuid, p_flag_code text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from qual.flag_authorization fa
     where fa.user_id = p_user_id
       and fa.authority_kind = 'flag_state'
       and fa.flag_code = upper(trim(p_flag_code))
       and fa.status = 'active'
       and fa.revoked_at is null
       and fa.valid @> now()
  );
$$;

revoke all on function private.user_has_flag_authorization(uuid, text) from public;

-- ADR-0029 §3.4 & ADR-0030: Enforce job-family and active qualification eligibility
-- for both lead execution and independent technical review across all 6 job streams.
create function private.assert_job_assignee_eligible(
  p_job_type text,
  p_user_id uuid,
  p_role_slot text,
  p_lead_grade integer default null,
  p_job_id uuid default null
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_grade integer;
  v_family text;
  v_has_surveyor_role boolean := false;
  v_has_auditor_role boolean := false;
  v_has_ops_role boolean := false;
  v_has_release_qual boolean := false;
  v_has_countersign_qual boolean := false;
begin
  if p_role_slot not in ('lead', 'reviewer') then
    raise exception 'invalid_role_slot' using errcode = '22023';
  end if;

  if not exists (
    select 1 from iam.app_user u
     where u.id = p_user_id
       and u.kind = 'internal'
       and u.status = 'active'
  ) then
    if p_role_slot = 'lead' then
      raise exception 'invalid_lead_user' using errcode = '22023';
    else
      raise exception 'invalid_reviewer_user' using errcode = '22023';
    end if;
  end if;

  select jt.grade, sp.job_family
    into v_grade, v_family
    from iam.staff_position sp
    join iam.job_title jt on jt.code = sp.job_title_code
   where sp.user_id = p_user_id
     and sp.valid @> now()
   order by jt.grade desc
   limit 1;

  select
    coalesce(bool_or(ra.db_role = 'int_surveyor'), false),
    coalesce(bool_or(ra.db_role = 'int_auditor'), false),
    coalesce(bool_or(ra.db_role in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor')), false)
    into v_has_surveyor_role, v_has_auditor_role, v_has_ops_role
    from iam.role_assignment ra
   where ra.user_id = p_user_id
     and ra.valid @> now()
     and ra.revoked_at is null;

  if p_role_slot = 'lead'
     and p_job_type in ('survey', 'newbuilding', 'audit')
     and private.user_has_overdue_monitoring(p_user_id) then
    raise exception 'monitoring_overdue_or_unsatisfactory' using errcode = '42501';
  end if;

  if p_job_type in ('survey', 'newbuilding') then
    if coalesce(v_family, '') <> 'survey' and not v_has_surveyor_role then
      raise exception 'ineligible_job_family' using errcode = '42501';
    end if;

    v_has_release_qual := private.user_has_active_qualification(p_user_id, 'survey.report.release');
    v_has_countersign_qual := private.user_has_active_qualification(p_user_id, 'survey.report.countersign');

    if p_role_slot = 'lead' then
      -- Grade-1 junior surveyors may lead under a qualified Grade >= 3 countersigning reviewer;
      -- Grade >= 2 leads must hold active survey.report.release (or countersign) qualification.
      if coalesce(v_grade, 2) >= 2 and not (v_has_release_qual or v_has_countersign_qual) then
        raise exception 'unqualified_lead' using errcode = '42501';
      end if;
    else
      if p_lead_grade is not null and p_lead_grade <= 1 then
        if coalesce(v_grade, 0) < 3 then
          raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
        end if;
        if not v_has_countersign_qual then
          raise exception 'unqualified_reviewer' using errcode = '42501';
        end if;
      else
        if not (v_has_countersign_qual or v_has_release_qual) then
          raise exception 'unqualified_reviewer' using errcode = '42501';
        end if;
      end if;
    end if;

  elsif p_job_type = 'audit' then
    if coalesce(v_family, '') <> 'audit' and not v_has_auditor_role then
      raise exception 'ineligible_job_family' using errcode = '42501';
    end if;
    if not private.user_has_active_qualification(p_user_id, 'audit_trail.report.release') then
      if p_role_slot = 'lead' then
        raise exception 'unqualified_lead' using errcode = '42501';
      else
        raise exception 'unqualified_reviewer' using errcode = '42501';
      end if;
    end if;

  elsif p_job_type = 'mc_testing' then
    if coalesce(v_family, '') not in ('survey', 'mts', 'plan') and not v_has_surveyor_role then
      raise exception 'ineligible_job_family' using errcode = '42501';
    end if;

  elsif p_job_type = 'manual_support' then
    -- ADR-0029 §2: no technical qualification required; internal operational staff only.
    if coalesce(v_family, '') not in ('office_admin', 'survey', 'audit', 'management', 'mts', 'plan')
       and not v_has_ops_role then
      raise exception 'ineligible_job_family' using errcode = '42501';
    end if;
  end if;
end;
$$;

revoke all on function private.assert_job_assignee_eligible(text, uuid, text, integer, uuid) from public;

create function private.user_display_name(p_user_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when p_user_id is null or private.active_role() = 'ext_user' then null
    else (select u.display_name from iam.app_user u where u.id = p_user_id)
  end;
$$;

revoke all on function private.user_display_name(uuid) from public;
grant execute on function private.user_display_name(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function private.can_read_document(p_document_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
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
                    and (
                      (r.ship_id is not null and private.ext_can_read_ship(r.ship_id))
                      or (r.ship_id is null and r.org_id = any (private.my_org_ids()))
                    )
                )
              else
                exists (
                  select 1 from survey.survey_request r
                  where r.id = d.entity_id
                    and r.office_unit_id = any (private.my_handling_offices())
                )
            end
          when d.entity_type = 'survey_job' then
            case
              when private.active_role() = 'ext_user' then
                exists (
                  select 1 from survey.job j
                  where j.id = d.entity_id
                    and (
                      (j.ship_id is not null and private.ext_can_read_ship(j.ship_id))
                      or (j.ship_id is null and j.org_id = any (private.my_org_ids()))
                    )
                )
              else
                exists (
                  select 1 from survey.job j
                  where j.id = d.entity_id
                    and (
                      j.office_unit_id = any (private.my_handling_offices())
                      or (j.handling_unit_id is not null and j.handling_unit_id = any (private.my_handling_offices()))
                    )
                )
            end
          when d.entity_type = 'pa_document' then
            private.pa_can_read_pa_document(d.entity_id)
          when d.entity_type = 'pa_letter' then
            private.pa_can_read_pa_letter(d.entity_id)
          else false
        end
      )
  );
$$;

revoke all on function private.can_read_document(uuid) from public;
grant execute on function private.can_read_document(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function private.org_unit_name(p_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select name
    from core.org_unit
   where id = p_id
     and (
       coalesce(private.active_role(), '') <> 'ext_user'
       or (unit_type in ('station', 'regional_office') and active)
     );
$$;

revoke all on function private.org_unit_name(uuid) from public;
grant execute on function private.org_unit_name(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function private.mts_unit_for_office(p_office_unit_id uuid)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  with recursive ancestors(id, parent_id, depth) as (
    select u.id, u.parent_id, 0
      from core.org_unit u
     where u.id = p_office_unit_id
       and u.active is true
    union all
    select p.id, p.parent_id, a.depth + 1
      from core.org_unit p
      join ancestors a on p.id = a.parent_id
     where p.active is true
  )
  select m.id
    from ancestors a
    join core.org_unit_coverage c on c.covered_unit_id = a.id
    join core.org_unit m on m.id = c.unit_id
   where c.valid @> now()
     and m.unit_type = 'mts_centre'
     and m.active is true
   order by a.depth asc, m.code asc
   limit 1;
$$;

revoke all on function private.mts_unit_for_office(uuid) from public;
grant execute on function private.mts_unit_for_office(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function private.next_certificate_no()
returns bigint
language sql
volatile
security definer
set search_path = ''
as $$
  select nextval('fleet.certificate_no_seq');
$$;

revoke all on function private.next_certificate_no() from public;

create function private.survey_request_triage_transition(
  p_id uuid,
  p_to_status text,
  p_event_code text,
  p_reason text,
  p_notes text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function private.survey_request_triage_transition(uuid, text, text, text, text) from public;

-- J-01: Compute competence matrix cells required by a job that a staff user lacks.
create function private.job_missing_competence_cells(
  p_job_id uuid,
  p_user_id uuid
)
returns text[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_missing text[];
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found or v_job.job_type not in ('survey', 'newbuilding', 'audit') then
    return '{}'::text[];
  end if;

  with job_catalog_items as (
    select distinct
      sac.code as catalog_code,
      sac.certificate_type_code,
      sac.survey_audit_type_code
    from survey.survey_line sl
    join core.survey_audit_catalog sac on sac.id = sl.survey_catalog_id
    where sl.job_id = p_job_id
    union
    select distinct
      sac.code as catalog_code,
      sac.certificate_type_code,
      sac.survey_audit_type_code
    from survey.survey_request_item sri
    join core.survey_audit_catalog sac on sac.id = sri.survey_catalog_id
    where v_job.survey_request_id is not null
      and sri.survey_request_id = v_job.survey_request_id
  ),
  job_ship as (
    select
      private.ship_all_types_iacs(v_job.ship_id) as types_iacs,
      private.ship_all_types_mms(v_job.ship_id) as types_mms
     where v_job.ship_id is not null
  ),
  job_required_cells as (
    select distinct r.code as row_code, c.code as col_code, (r.code || ':' || c.code) as cell_key
    from job_catalog_items jci
    join qual.matrix_row r
      on r.section = 'statutory' and r.active and r.certificate_type_code = jci.certificate_type_code
    join qual.matrix_column c
      on c.section = 'statutory' and jci.survey_audit_type_code = any (c.survey_audit_type_codes)
    join qual.matrix_cell_rule cr
      on cr.row_code = r.code and cr.col_code = c.code and cr.is_applicable
    union
    select distinct r.code as row_code, 'MODULE'::text as col_code, (r.code || ':MODULE') as cell_key
    from job_catalog_items jci
    join qual.matrix_row r
      on r.section = 'class_module' and r.active
     and (
       jci.catalog_code = any (r.survey_catalog_codes)
       or (r.certificate_type_code is not null and r.certificate_type_code = jci.certificate_type_code)
     )
    union
    select distinct r.code as row_code, c.code as col_code, (r.code || ':' || c.code) as cell_key
    from job_ship js
    join qual.matrix_row r
      on r.section = 'class' and r.active
     and (js.types_mms && r.vessel_type_mms_codes or js.types_iacs && r.vessel_type_iacs_codes)
    join job_catalog_items jci
      on jci.certificate_type_code = 'CL' and jci.survey_audit_type_code in ('A', 'In', 'R')
    join qual.matrix_column c
      on c.section = 'class' and jci.survey_audit_type_code = any (c.survey_audit_type_codes)
    union
    select distinct r.code as row_code, c.code as col_code, (r.code || ':' || c.code) as cell_key
    from job_ship js
    join qual.matrix_row r
      on v_job.job_type = 'newbuilding' and r.section = 'class' and r.active
     and (js.types_mms && r.vessel_type_mms_codes or js.types_iacs && r.vessel_type_iacs_codes)
    join qual.matrix_column c
      on c.section = 'class' and c.code in ('NB_HULL', 'NB_MACHINERY')
  )
  select coalesce(array_agg(distinct jrc.cell_key order by jrc.cell_key), '{}'::text[])
    into v_missing
    from job_required_cells jrc
   where not exists (
     select 1
       from qual.staff_matrix_entry e
      where e.user_id = p_user_id
        and e.row_code = jrc.row_code
        and e.col_code = jrc.col_code
        and e.status = 'active'
        and e.revoked_at is null
        and e.valid @> now()
        and e.level in ('Q', 'L')
   );

  return coalesce(v_missing, '{}'::text[]);
end;
$$;

-- J-01: Hard DB blocker enforcing competence matrix on assignment unless an active,
-- four-eyes-approved case-by-case manual bypass covers all missing cells.
create function private.assert_job_competence(
  p_job_id uuid,
  p_user_id uuid,
  p_assignment_role text
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_missing text[];
begin
  v_missing := private.job_missing_competence_cells(p_job_id, p_user_id);
  if cardinality(v_missing) = 0 then
    return;
  end if;

  if exists (
    select 1
      from survey.job_competence_bypass b
     where b.job_id = p_job_id
       and b.user_id = p_user_id
       and b.assignment_role = p_assignment_role
       and b.revoked_at is null
       and b.valid_until > now()
       and b.missing_cells @> v_missing
  ) then
    return;
  end if;

  raise exception 'competence_matrix_mismatch: user lacks required competence cells [%] (requires approved manual bypass)',
    array_to_string(v_missing, ', ')
    using errcode = '42501';
end;
$$;

revoke all on function private.job_missing_competence_cells(uuid, uuid) from public;
revoke all on function private.assert_job_competence(uuid, uuid, text) from public;

-- F-03/F-04: Canonical validation of a supporting/concurrence document against a ship/job/org.
create function private.assert_valid_ship_document(
  p_document_id uuid,
  p_ship_id uuid,
  p_org_id uuid default null,
  p_job_id uuid default null
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_doc core.document;
  v_job survey.job;
  v_req survey.survey_request;
begin
  if p_document_id is null then
    raise exception 'document_required' using errcode = '22023';
  end if;

  select * into v_doc from core.document where id = p_document_id;
  if not found then
    raise exception 'document_not_found' using errcode = 'P0002';
  end if;
  if v_doc.status <> 'active' then
    raise exception 'document_not_active' using errcode = '22023';
  end if;
  if not private.document_latest_version_clean(v_doc.id) then
    raise exception 'document_scan_not_clean' using errcode = '22023';
  end if;

  if p_job_id is not null then
    if v_doc.entity_type <> 'survey_job' or v_doc.entity_id <> p_job_id then
      raise exception 'document_job_mismatch' using errcode = '22023';
    end if;
    return;
  end if;

  if v_doc.entity_type = 'survey_job' then
    select * into v_job from survey.job where id = v_doc.entity_id;
    if not found then
      raise exception 'document_entity_mismatch' using errcode = '22023';
    end if;
    if p_ship_id is not null and v_job.ship_id is distinct from p_ship_id then
      raise exception 'document_ship_mismatch' using errcode = '22023';
    end if;
    if p_ship_id is null and p_org_id is not null and v_job.org_id is distinct from p_org_id then
      raise exception 'document_org_mismatch' using errcode = '22023';
    end if;
  elsif v_doc.entity_type = 'survey_request' then
    select * into v_req from survey.survey_request where id = v_doc.entity_id;
    if not found then
      raise exception 'document_entity_mismatch' using errcode = '22023';
    end if;
    if p_ship_id is not null and v_req.ship_id is distinct from p_ship_id then
      raise exception 'document_ship_mismatch' using errcode = '22023';
    end if;
    if p_ship_id is null and p_org_id is not null and v_req.org_id is distinct from p_org_id then
      raise exception 'document_org_mismatch' using errcode = '22023';
    end if;
  else
    raise exception 'document_entity_mismatch' using errcode = '22023';
  end if;
  if v_doc.entity_type like 'pa_%' then
    raise exception 'document_entity_mismatch' using errcode = '22023';
  end if;
end;
$$;
revoke all on function private.assert_valid_ship_document(uuid, uuid, uuid, uuid) from public;

-- ----- source: db/src/private/41_survey_windows.sql -----

-- Survey cycle, HSSC window calculation engine, and schedule event helpers.
-- Regulatory baseline: IMO Resolution A.1207(34) (HSSC 2025), SOLAS I/14, IACS UR Z7 / Z21.

create function private.survey_schedule_event_append_only()
returns trigger
language plpgsql
as $$
begin
  raise exception 'survey_schedule_event_append_only: fleet.survey_schedule_event is append-only'
    using errcode = '42501';
end;
$$;

revoke all on function private.survey_schedule_event_append_only() from public;

-- Compute the anniversary date for a given month/day in a target year without
-- month-end or leap-year drift (e.g. 29 Feb -> 28 Feb in non-leap years, 29 Feb in leap years).
create function private.anniversary_in_year(
  p_month smallint,
  p_day smallint,
  p_year integer
)
returns date
language plpgsql
immutable
strict
as $$
declare
  v_month_end date;
  v_day integer;
begin
  if p_month < 1 or p_month > 12 or p_day < 1 or p_day > 31 then
    raise exception 'invalid_anniversary_date: month=% day=%', p_month, p_day using errcode = '22023';
  end if;
  v_month_end := (make_date(p_year, p_month, 1) + interval '1 month' - interval '1 day')::date;
  v_day := least(p_day::integer, extract(day from v_month_end)::integer);
  return make_date(p_year, p_month, v_day);
end;
$$;

revoke all on function private.anniversary_in_year(smallint, smallint, integer) from public;

create function private.infer_obligation_kind(
  p_catalog_code text,
  p_type_code text,
  p_item_kind text
)
returns text
language sql
immutable
as $$
  select case
    when p_catalog_code = 'CL-TS' or p_type_code in ('T', 'T1', 'T2', 'T3', 'T4', 'T5', 'T6') then 'tailshaft'
    when p_catalog_code = 'CL-BO' or p_type_code in ('Bo', 'Bo1', 'Bo2', 'Bo3', 'Bo4', 'Bo5', 'Bo6') then 'boiler'
    when p_catalog_code in ('CL-DS', 'CL-UWILD') or p_type_code in ('B', 'W', 'BOT') then 'bottom'
    when p_item_kind = 'audit' and p_type_code = 'I' then 'audit_initial'
    when p_item_kind = 'audit' and p_type_code in ('In', 'P') then 'audit_intermediate'
    when p_item_kind = 'audit' and p_type_code = 'R' then 'audit_renewal'
    when p_type_code = 'A' then 'annual'
    when p_type_code = 'In' then 'intermediate'
    when p_type_code = 'P' then 'periodical'
    when p_type_code = 'R' then 'renewal'
    else 'other'
  end;
$$;

revoke all on function private.infer_obligation_kind(text, text, text) from public;

-- Resolve cycle kind taking into account flag HSSC implementation (D1/V18) and
-- per-certificate audit cycles (V19: DOC, SMC, ISSC, MLC never share a cycle).
create function private.infer_cycle_kind(
  p_cert_code text,
  p_catalog_code text,
  p_item_kind text,
  p_flag_is_hssc boolean
)
returns text
language sql
immutable
as $$
  select case
    when p_cert_code in ('CL', 'CLASS') or p_catalog_code like 'CL-%' then 'class'
    when p_item_kind = 'audit' or p_cert_code in ('SMC', 'DOC', 'ISSC', 'MLC')
         or p_catalog_code like 'ISM-%' or p_catalog_code like 'ISPS-%' or p_catalog_code like 'MLC-%' then 'certificate'
    when coalesce(p_flag_is_hssc, false) is true then 'hssc'
    else 'certificate'
  end;
$$;

revoke all on function private.infer_cycle_kind(text, text, text, boolean) from public;

-- Per-certificate / per-protocol HSSC eligibility (handles split-protocol flags such as
-- San Marino, which ratified SOLAS Protocol 88 but not Load Lines Protocol 88).
-- Falls back to core.flag.is_hssc when no explicit protocol applicability row is configured.
create function private.is_cert_hssc_eligible(
  p_flag_code text,
  p_cert_code text,
  p_catalog_code text default null
)
returns boolean
language plpgsql
stable
set search_path = ''
as $$
declare
  v_flag_is_hssc boolean := false;
  v_proto_code text := null;
  v_party_status text := null;
begin
  if p_flag_code is null then
    return false;
  end if;

  select coalesce(f.is_hssc, false)
    into v_flag_is_hssc
    from core.flag f
   where f.code = p_flag_code;

  if coalesce(p_cert_code, '') in ('ILL', 'LL', 'ILLC') or coalesce(p_catalog_code, '') like 'LL-%' then
    v_proto_code := 'LL_PROT_88';
  elsif coalesce(p_cert_code, '') in ('SC', 'SE', 'SR', 'PS', 'CSSC', 'SCON', 'SEQU', 'SRAD', 'PSAF', 'SAF')
     or coalesce(p_catalog_code, '') like 'SOLAS-%' then
    v_proto_code := 'SOLAS_PROT_88';
  end if;

  if v_proto_code is not null then
    select fca.party_status
      into v_party_status
      from core.flag_convention_applicability fca
     where fca.flag_code = p_flag_code
       and fca.convention_code = v_proto_code
       and fca.status = 'active'
       and fca.effective_period @> now()
     order by fca.version_no desc
     limit 1;

    if v_party_status is not null then
      return v_party_status in ('party', 'territorial_extension');
    end if;
  end if;

  return coalesce(v_flag_is_hssc, false);
end;
$$;

revoke all on function private.is_cert_hssc_eligible(text, text, text) from public;

-- Single authoritative window calculation function.
-- Data-driven via core.survey_audit_catalog.window_rule (V10) and exposes earliest_commencement (V15).
create function private.survey_window(
  p_cycle_id uuid,
  p_obligation_kind text,
  p_anniversary_index smallint default null,
  p_last_completed_date date default null,
  p_catalog_id integer default null
)
returns table (
  due_date date,
  window_from date,
  window_to date,
  earliest_commencement date
)
language plpgsql
stable
set search_path = ''
as $$
declare
  v_cycle fleet.survey_cycle;
  v_cat core.survey_audit_catalog;
  v_kind text := nullif(btrim(p_obligation_kind), '');
  v_rule text;
  v_exp_year integer;
  v_anniv5 date;
  v_anniv_n date;
  v_anniv2 date;
  v_anniv3 date;
  v_anniv4 date;
  v_idx integer;
  v_due date;
  v_from date;
  v_to date;
  v_earliest date := null;
  v_max_36m date;
begin
  if p_catalog_id is not null then
    select * into v_cat from core.survey_audit_catalog where id = p_catalog_id;
    if found then
      if v_kind is null then
        v_kind := coalesce(
          v_cat.obligation_kind,
          private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind)
        );
      end if;
      v_rule := v_cat.window_rule;
    end if;
  end if;

  if v_rule is null then
    v_rule := case
      when v_kind = 'annual' then 'each_anniversary'
      when v_kind in ('intermediate', 'periodical') then 'second_or_third_anniversary'
      when v_kind in ('renewal', 'audit_renewal') then 'renewal_3m'
      when v_kind = 'bottom' then 'bottom_36m'
      when v_kind = 'audit_intermediate' then 'audit_2nd_3rd'
      else 'interval_from_last'
    end;
  end if;

  if p_cycle_id is not null then
    select * into v_cycle from fleet.survey_cycle where id = p_cycle_id;
  end if;

  if v_cycle.id is not null and v_rule <> 'interval_from_last' then
    v_exp_year := extract(year from v_cycle.cycle_expiry_date)::integer;
    v_anniv5 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year);
    if v_anniv5 > v_cycle.cycle_expiry_date then
      v_exp_year := v_exp_year - 1;
    end if;

    if v_rule = 'each_anniversary' then
      v_idx := least(greatest(coalesce(p_anniversary_index::integer, 1), 1), 4);
      v_anniv_n := private.anniversary_in_year(
        v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - (5 - v_idx)
      );
      v_due := v_anniv_n;
      v_from := (v_anniv_n - interval '3 months')::date;
      v_to := (v_anniv_n + interval '3 months')::date;
      return query select v_due, v_from, v_to, v_from;
      return;

    elsif v_rule = 'second_or_third_anniversary' then
      -- HSSC Res. A.1207(34): 2nd anniversary - 3 months through 3rd anniversary + 3 months (18 months)
      v_anniv2 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 3);
      v_anniv3 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 2);
      v_due := case when p_anniversary_index = 2 then v_anniv2 else v_anniv3 end;
      v_from := (v_anniv2 - interval '3 months')::date;
      v_to := (v_anniv3 + interval '3 months')::date;
      return query select v_due, v_from, v_to, v_from;
      return;

    elsif v_rule = 'renewal_3m' then
      -- SOLAS I/14(b): within 3 months before expiry.
      -- D-2: Early commencement from 4th annual window (IACS UR Z7) applies to class renewals only;
      -- statutory and audit renewals have no separate early-commencement window (early completion re-dates under I/14(b)(iii)).
      v_anniv4 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 1);
      v_due := v_cycle.cycle_expiry_date;
      v_from := (v_cycle.cycle_expiry_date - interval '3 months')::date;
      v_to := v_cycle.cycle_expiry_date;
      if v_kind = 'audit_renewal' or (v_cat.id is not null and (coalesce(v_cat.is_statutory, false) or v_cat.item_kind = 'audit')) then
        v_earliest := v_from;
      else
        v_earliest := (v_anniv4 - interval '3 months')::date;
      end if;
      return query select v_due, v_from, v_to, v_earliest;
      return;

    elsif v_rule in ('bottom_36m', 'bottom_esp') then
      -- D-1: SOLAS I/10(a)(v) / IACS UR Z3 & Z7: 2 examinations in 5 years, max 36 months interval.
      -- No 3-month lower bound: an intermediate docking may be performed any time after previous bottom (or cycle start) up to due date.
      v_anniv3 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 2);
      v_max_36m := case
        when p_last_completed_date is not null then (p_last_completed_date + interval '36 months')::date
        else v_anniv3
      end;
      v_due := least(v_cycle.cycle_expiry_date, v_max_36m);
      v_to := v_due;
      v_from := least(
        v_to,
        case
          when p_last_completed_date is not null then (p_last_completed_date + interval '1 day')::date
          else coalesce(v_cycle.cycle_start_date, (v_cycle.cycle_expiry_date - interval '5 years')::date)
        end
      );
      return query select v_due, v_from, v_to, v_from;
      return;

    elsif v_rule = 'bottom_pax_annual' then
      -- D-1: Passenger ship annual bottom examination (SOLAS I/7 / IACS UR Z3): max 12 months between inspections.
      v_anniv_n := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 4);
      v_max_36m := case
        when p_last_completed_date is not null then (p_last_completed_date + interval '12 months')::date
        else v_anniv_n
      end;
      v_due := least(v_cycle.cycle_expiry_date, v_max_36m);
      v_to := v_due;
      v_from := least(
        v_to,
        case
          when p_last_completed_date is not null then (p_last_completed_date + interval '1 day')::date
          else coalesce(v_cycle.cycle_start_date, (v_cycle.cycle_expiry_date - interval '5 years')::date)
        end
      );
      return query select v_due, v_from, v_to, v_from;
      return;

    elsif v_rule = 'audit_2nd_3rd' then
      -- ISM / ISPS / MLC: between 2nd and 3rd anniversary
      v_anniv2 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 3);
      v_anniv3 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 2);
      v_due := v_anniv3;
      v_from := v_anniv2;
      v_to := v_anniv3;
      return query select v_due, v_from, v_to, v_from;
      return;
    end if;
  end if;

  -- Fallback for non-cycle items (tailshaft, boiler, continuous items, custom catalog entries).
  -- V16: if no baseline completion date exists, return nulls instead of a moving current_date + period.
  if v_cat.id is not null and v_cat.period is not null and p_last_completed_date is not null then
    v_due := (p_last_completed_date + v_cat.period)::date;
    v_from := case
      when v_cat.window_before is not null then (v_due - v_cat.window_before)::date
      else null
    end;
    v_to := case
      when v_cat.window_after is not null then (v_due + v_cat.window_after)::date
      else v_due
    end;
    return query select v_due, v_from, v_to, v_from;
    return;
  end if;

  return query select null::date, null::date, null::date, null::date;
end;
$$;

revoke all on function private.survey_window(uuid, text, smallint, date, integer) from public;

create function private.record_survey_schedule_event(
  p_ship_id uuid,
  p_event_type text,
  p_survey_cycle_id uuid default null,
  p_survey_audit_id uuid default null,
  p_legal_basis text default null,
  p_before_values jsonb default null,
  p_after_values jsonb default null,
  p_job_id uuid default null,
  p_job_report_id uuid default null,
  p_authorisation_document_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if p_ship_id is null then
    raise exception 'schedule_event_ship_required' using errcode = '22023';
  end if;
  if nullif(btrim(coalesce(p_event_type, '')), '') is null then
    raise exception 'schedule_event_type_required' using errcode = '22023';
  end if;

  insert into fleet.survey_schedule_event (
    ship_id,
    survey_cycle_id,
    survey_audit_id,
    event_type,
    legal_basis,
    before_values,
    after_values,
    job_id,
    job_report_id,
    authorisation_document_id,
    actor_id
  ) values (
    p_ship_id,
    p_survey_cycle_id,
    p_survey_audit_id,
    p_event_type,
    p_legal_basis,
    p_before_values,
    p_after_values,
    p_job_id,
    p_job_report_id,
    p_authorisation_document_id,
    private.uid()
  ) returning id into v_id;

  return v_id;
end;
$$;

revoke all on function private.record_survey_schedule_event(uuid, text, uuid, uuid, text, jsonb, jsonb, uuid, uuid, uuid) from public;

-- Ensure an active survey_cycle exists for the ship/certificate/catalog.
-- V1: Per-certificate cycle by default when certificate expiry does not match an active HSSC cycle.
-- Marks cycles derived from last_held_date + 5y (no certificate expiry) as is_provisional = true.
create function private.ensure_ship_survey_cycle(
  p_ship_id uuid,
  p_certificate_id uuid default null,
  p_catalog_id integer default null,
  p_expiry_date date default null,
  p_last_held_date date default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ship fleet.ship;
  v_flag_is_hssc boolean := false;
  v_cert fleet.certificate;
  v_cat core.survey_audit_catalog;
  v_cycle_kind text;
  v_cycle_id uuid;
  v_hssc_cycle fleet.survey_cycle;
  v_expiry date;
  v_start date;
  v_anniv_month smallint;
  v_anniv_day smallint;
  v_cert_scope_id uuid := null;
  v_provisional boolean := false;
  v_hssc_ref text;
begin
  if p_ship_id is null then
    return null;
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    return null;
  end if;

  select coalesce(f.is_hssc, false)
    into v_flag_is_hssc
    from core.flag f
   where f.code = v_ship.flag_code;

  if p_certificate_id is not null then
    select * into v_cert from fleet.certificate where id = p_certificate_id;
  end if;
  if p_catalog_id is not null then
    select * into v_cat from core.survey_audit_catalog where id = p_catalog_id;
  end if;

  v_hssc_ref := format('HSSC Res. %s', coalesce(v_cat.hssc_resolution, 'A.1207(34)'));
  v_cycle_kind := private.infer_cycle_kind(
    coalesce(v_cert.cert_code, v_cat.certificate_type_code),
    v_cat.code,
    v_cat.item_kind,
    private.is_cert_hssc_eligible(
      v_ship.flag_code,
      coalesce(v_cert.cert_code, v_cat.certificate_type_code),
      v_cat.code
    )
  );

  v_expiry := coalesce(p_expiry_date, v_cert.expiry_date);

  -- V1: For statutory HSSC items with a linked certificate, join the shared 'hssc' cycle ONLY if
  -- an active 'hssc' cycle already exists with the exact same expiry_date; otherwise track per-certificate
  -- until harmonisation is confirmed.
  if v_cycle_kind = 'hssc' and p_certificate_id is not null then
    select * into v_hssc_cycle
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = 'hssc'
       and certificate_id is null
       and status = 'active'
     limit 1;

    if v_hssc_cycle.id is not null and v_expiry is not null and v_hssc_cycle.cycle_expiry_date = v_expiry then
      return v_hssc_cycle.id;
    elsif v_hssc_cycle.id is not null and v_expiry is not null and v_hssc_cycle.cycle_expiry_date <> v_expiry then
      v_cycle_kind := 'certificate';
      v_cert_scope_id := p_certificate_id;
    elsif v_hssc_cycle.id is null and v_expiry is not null then
      -- First certificate on an HSSC-flag vessel: create per-certificate cycle until harmonised
      v_cycle_kind := 'certificate';
      v_cert_scope_id := p_certificate_id;
    end if;
  elsif v_cycle_kind = 'certificate' then
    if p_certificate_id is not null then
      v_cert_scope_id := p_certificate_id;
    else
      -- No certificate linked yet: use provisional ship-level kind based on item
      v_cycle_kind := case
        when v_cat.code like 'ISM-%' then 'ism'
        when v_cat.code like 'ISPS-%' then 'isps'
        when v_cat.code like 'MLC-%' then 'mlc'
        else 'hssc'
      end;
    end if;
  end if;

  if v_cert_scope_id is not null then
    select id into v_cycle_id
      from fleet.survey_cycle
     where certificate_id = v_cert_scope_id
       and status = 'active'
     limit 1;
  else
    select id into v_cycle_id
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = v_cycle_kind
       and certificate_id is null
       and status = 'active'
     limit 1;
  end if;

  if v_cycle_id is not null then
    return v_cycle_id;
  end if;

  -- If creating a class cycle on an HSSC-flag vessel and an active HSSC cycle exists with matching/no expiry, link it.
  if v_cycle_kind = 'class' and v_flag_is_hssc is true then
    select * into v_hssc_cycle
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = 'hssc'
       and certificate_id is null
       and status = 'active'
     limit 1;
    if v_hssc_cycle.id is not null and (v_expiry is null or v_expiry = v_hssc_cycle.cycle_expiry_date) then
      v_expiry := v_hssc_cycle.cycle_expiry_date;
      v_start := v_hssc_cycle.cycle_start_date;
      v_anniv_month := v_hssc_cycle.anniversary_month;
      v_anniv_day := v_hssc_cycle.anniversary_day;
    else
      v_hssc_cycle := null;
    end if;
  end if;

  if v_expiry is null then
    v_provisional := true;
    v_expiry := (coalesce(p_last_held_date, current_date) + interval '5 years')::date;
  end if;

  if v_start is null then
    v_start := coalesce(v_cert.issue_date, (v_expiry - interval '5 years')::date);
    if v_start >= v_expiry then
      v_start := (v_expiry - interval '5 years')::date;
    end if;
    v_anniv_month := extract(month from v_expiry)::smallint;
    v_anniv_day := extract(day from v_expiry)::smallint;
  end if;

  insert into fleet.survey_cycle (
    ship_id,
    cycle_kind,
    certificate_id,
    anniversary_month,
    anniversary_day,
    cycle_start_date,
    cycle_expiry_date,
    harmonised_with_id,
    status,
    is_provisional,
    basis_note,
    created_by,
    updated_by
  ) values (
    p_ship_id,
    v_cycle_kind,
    v_cert_scope_id,
    v_anniv_month,
    v_anniv_day,
    v_start,
    v_expiry,
    v_hssc_cycle.id,
    'active',
    v_provisional,
    case
      when v_hssc_cycle.id is not null then 'Initialised harmonised with active HSSC cycle'
      when v_provisional then 'Provisional cycle inferred without certificate expiry'
      when v_cert_scope_id is not null then 'Initialised per-certificate cycle'
      else 'Initialised from vessel/certificate schedule'
    end,
    private.uid(),
    private.uid()
  ) returning id into v_cycle_id;

  perform private.record_survey_schedule_event(
    p_ship_id,
    'cycle_created',
    v_cycle_id,
    null,
    case when v_flag_is_hssc then v_hssc_ref else 'Flag non-HSSC' end,
    null,
    jsonb_build_object(
      'cycle_kind', v_cycle_kind,
      'certificate_id', v_cert_scope_id,
      'is_provisional', v_provisional,
      'anniversary_month', v_anniv_month,
      'anniversary_day', v_anniv_day,
      'cycle_start_date', v_start,
      'cycle_expiry_date', v_expiry,
      'harmonised_with_id', v_hssc_cycle.id
    )
  );

  return v_cycle_id;
end;
$$;

revoke all on function private.ensure_ship_survey_cycle(uuid, uuid, integer, date, date) from public;

-- Recompute due_date, window_from, window_to for all active survey_audit rows attached to a cycle.
-- V3: Propagates STRICTLY ONE-WAY from master cycle to dependent cycles (harmonised_with_id = p_cycle_id).
--     A class cycle NEVER overwrites its master HSSC cycle.
-- V20: Records a window_recomputed event for each row whose dates actually change.
create function private.recompute_cycle_survey_windows(
  p_cycle_id uuid,
  p_include_harmonised boolean default true
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cycle fleet.survey_cycle;
  v_flag_is_hssc boolean := false;
  v_sa record;
  v_win record;
  v_linked record;
  v_updated integer := 0;
begin
  select * into v_cycle from fleet.survey_cycle where id = p_cycle_id for update;
  if not found then
    return 0;
  end if;

  for v_sa in
    select sa.id, sa.ship_id, sa.obligation_kind, sa.cycle_anniversary_index, sa.last_held_date,
           sa.survey_catalog_id, sa.due_date, sa.window_from, sa.window_to
      from fleet.survey_audit sa
     where sa.survey_cycle_id = p_cycle_id
       and sa.is_active is true
     order by sa.id
       for update
  loop
    select w.due_date, w.window_from, w.window_to
      into v_win
      from private.survey_window(
        p_cycle_id,
        v_sa.obligation_kind,
        v_sa.cycle_anniversary_index,
        v_sa.last_held_date,
        v_sa.survey_catalog_id
      ) w;

    if v_win.due_date is distinct from v_sa.due_date
       or v_win.window_from is distinct from v_sa.window_from
       or v_win.window_to is distinct from v_sa.window_to then
      update fleet.survey_audit
         set due_date = v_win.due_date,
             window_from = v_win.window_from,
             window_to = v_win.window_to,
             updated_by = private.uid()
       where id = v_sa.id;

      perform private.record_survey_schedule_event(
        v_sa.ship_id,
        'window_recomputed',
        p_cycle_id,
        v_sa.id,
        'Cycle recomputation',
        jsonb_build_object('due_date', v_sa.due_date, 'window_from', v_sa.window_from, 'window_to', v_sa.window_to),
        jsonb_build_object('due_date', v_win.due_date, 'window_from', v_win.window_from, 'window_to', v_win.window_to)
      );
      v_updated := v_updated + 1;
    end if;
  end loop;

  -- V3: One-way propagation ONLY (from HSSC master to dependent harmonised cycles)
  if p_include_harmonised is true and v_cycle.cycle_kind = 'hssc' then
    select coalesce(f.is_hssc, false)
      into v_flag_is_hssc
      from fleet.ship s
      join core.flag f on f.code = s.flag_code
     where s.id = v_cycle.ship_id;

    if v_flag_is_hssc is true then
      for v_linked in
        select id
          from fleet.survey_cycle
         where status = 'active'
           and harmonised_with_id = p_cycle_id
         order by id
           for update
      loop
        update fleet.survey_cycle
           set anniversary_month = v_cycle.anniversary_month,
               anniversary_day = v_cycle.anniversary_day,
               cycle_start_date = v_cycle.cycle_start_date,
               cycle_expiry_date = v_cycle.cycle_expiry_date,
               updated_by = private.uid()
         where id = v_linked.id;

        v_updated := v_updated + private.recompute_cycle_survey_windows(v_linked.id, false);
      end loop;
    end if;
  end if;

  return v_updated;
end;
$$;

revoke all on function private.recompute_cycle_survey_windows(uuid, boolean) from public;


-- Shared certificate-to-HSSC survey cycle & obligation sync (WS3 / A3).
-- Anchors strictly to active Full-Term ('F') valid certificates issued by own society with real expiry_date.
-- Uses structured losing-society survey history when available, validates harmonized transfer expiry,
-- and deactivates superseded / old-regime un-ordered obligations for the same certificate type.
create function private.sync_certificate_survey_obligations(
  p_ship_id uuid,
  p_certificate_id uuid,
  p_assessment_id uuid default null,
  p_credited_renewal_certs text[] default '{}'::text[]
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cert fleet.certificate;
  v_own_soc varchar(20) := private.own_society_code();
  v_adm_id uuid := p_assessment_id;
  v_lss_expiry date;
  v_cat record;
  v_obligation_kind text;
  v_anniv_idx smallint;
  v_last_completed date;
  v_cycle_id uuid;
  v_cycle fleet.survey_cycle;
  v_exp_year integer;
  v_anniv_k date;
  v_anniv2 date;
  v_interm_done date;
  v_eff_last_annual date;
  v_completed_for_cycle boolean := false;
  v_max_done_k integer := 0;
  v_k integer;
  v_win record;
  v_sched_status varchar(2);
  v_existing_sa_id uuid;
  v_created integer := 0;
  v_reused integer := 0;
  v_deactivated integer := 0;
  v_has_periodical boolean := false;
begin
  select * into v_cert
    from fleet.certificate
   where id = p_certificate_id
     and ship_id = p_ship_id;

  if not found
     or v_cert.is_active is not true
     or v_cert.status <> 'V'
     or v_cert.validity_type <> 'F'
     or v_cert.expiry_date is null
     or upper(coalesce(v_cert.issuing_society_code, '')) <> upper(v_own_soc) then
    return jsonb_build_object(
      'created', 0,
      'reused', 0,
      'deactivated', 0,
      'skipped', true
    );
  end if;

  if v_adm_id is null then
    select a.id into v_adm_id
      from survey.class_admission_assessment a
     where a.ship_id = p_ship_id
       and a.status in ('scope_approved', 'interim_issued', 'final_entered')
     order by a.assessment_revision desc
     limit 1;
  end if;

  -- Close superseded / old-regime un-ordered obligations for the same certificate type
  update fleet.survey_audit sa
     set is_active = false,
         updated_by = private.uid()
    from fleet.certificate old_c
   where sa.ship_id = p_ship_id
     and sa.certificate_type_code = v_cert.cert_code
     and sa.is_active is true
     and sa.is_ordered is false
     and sa.commenced_date is null
     and sa.completed_for_cycle is false
     and sa.certificate_id = old_c.id
     and old_c.id <> v_cert.id
     and (
       old_c.is_active is not true
       or upper(coalesce(old_c.issuing_society_code, '')) <> upper(v_own_soc)
       or (
         old_c.flag_code_at_issuance is not null
         and v_cert.flag_code_at_issuance is not null
         and old_c.flag_code_at_issuance <> v_cert.flag_code_at_issuance
       )
     );
  get diagnostics v_deactivated = row_count;

  for v_cat in
    select c.id, c.code, c.name, c.description, c.survey_audit_type_code, c.item_kind,
           c.obligation_kind, c.window_rule
      from core.survey_audit_catalog c
     where c.certificate_type_code = v_cert.cert_code
       and c.is_active is true
       and c.is_periodical is true
     order by c.id
  loop
    v_has_periodical := true;

    select sa.id into v_existing_sa_id
      from fleet.survey_audit sa
     where sa.ship_id = p_ship_id
       and sa.survey_catalog_id = v_cat.id
       and sa.certificate_id = v_cert.id
       and sa.is_active is true
     limit 1;

    if v_existing_sa_id is not null then
      v_reused := v_reused + 1;
      continue;
    end if;

    v_obligation_kind := coalesce(
      v_cat.obligation_kind,
      private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind)
    );
    v_anniv_idx := case
      when v_obligation_kind = 'annual' or v_cat.window_rule = 'each_anniversary' then 1::smallint
      when v_obligation_kind in ('intermediate', 'audit_intermediate')
           or v_cat.window_rule = 'second_or_third_anniversary' then 3::smallint
      when v_obligation_kind in ('renewal', 'audit_renewal') then 5::smallint
      else null
    end;

    -- Look up Form G / Form L prior survey date captured on released (or currently posting) TOCA/COF job report
    v_last_completed := null;
    select ps.last_held_date into v_last_completed
      from survey.job_report_prior_survey ps
      join survey.job_report jr on jr.id = ps.report_id
      join survey.job j on j.id = jr.job_id
     where j.ship_id = p_ship_id
       and ps.survey_catalog_id = v_cat.id
       and (
         jr.status = 'released'
         or jr.id = nullif(current_setting('mms.posting_report_id', true), '')::uuid
       )
     order by coalesce(jr.released_at, jr.updated_at, jr.created_at) desc, ps.updated_at desc
     limit 1;
    if v_last_completed is null then
      select max(sa.last_held_date) into v_last_completed
        from fleet.survey_audit sa
       where sa.ship_id = p_ship_id
         and sa.survey_catalog_id = v_cat.id
         and sa.last_held_date is not null;
    end if;

    v_cycle_id := private.ensure_ship_survey_cycle(
      p_ship_id,
      v_cert.id,
      v_cat.id,
      v_cert.expiry_date,
      v_last_completed
    );

    if v_cycle_id is null then
      continue;
    end if;

    -- Dynamic mid-cycle HSSC/audit anniversary advancement from losing-society / prior survey history
    v_completed_for_cycle := false;
    select * into v_cycle from fleet.survey_cycle where id = v_cycle_id;
    if v_cycle.id is not null and v_cycle.cycle_expiry_date is not null then
      v_exp_year := extract(year from v_cycle.cycle_expiry_date)::integer;
      if private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year) > v_cycle.cycle_expiry_date then
        v_exp_year := v_exp_year - 1;
      end if;

      if v_obligation_kind = 'annual' or v_cat.window_rule = 'each_anniversary' then
        -- Under HSSC, an Intermediate/Periodical survey credited in Year 2 or 3 also satisfies that year's Annual
        v_interm_done := null;
        select max(ps.last_held_date) into v_interm_done
          from survey.job_report_prior_survey ps
          join survey.job_report jr on jr.id = ps.report_id
          join survey.job j on j.id = jr.job_id
          join core.survey_audit_catalog sc_i on sc_i.id = ps.survey_catalog_id
         where j.ship_id = p_ship_id
           and sc_i.certificate_type_code = v_cert.cert_code
           and (sc_i.obligation_kind in ('intermediate', 'periodical') or sc_i.window_rule = 'second_or_third_anniversary')
           and (
             jr.status = 'released'
             or jr.id = nullif(current_setting('mms.posting_report_id', true), '')::uuid
           );
        v_eff_last_annual := greatest(v_last_completed, v_interm_done);
        if v_eff_last_annual is not null then
          v_max_done_k := 0;
          for v_k in 1..4 loop
            v_anniv_k := private.anniversary_in_year(
              v_cycle.anniversary_month,
              v_cycle.anniversary_day,
              v_exp_year - (5 - v_k)
            );
            if v_eff_last_annual >= (v_anniv_k - interval '3 months')::date then
              v_max_done_k := v_k;
            end if;
          end loop;
          if v_max_done_k >= 4 then
            v_anniv_idx := 4::smallint;
            v_completed_for_cycle := true;
          elsif v_max_done_k >= 1 then
            v_anniv_idx := (v_max_done_k + 1)::smallint;
          else
            v_anniv_idx := 1::smallint;
          end if;
        end if;
      elsif v_obligation_kind in ('intermediate', 'audit_intermediate')
            or v_cat.window_rule in ('second_or_third_anniversary', 'audit_2nd_3rd') then
        v_anniv2 := private.anniversary_in_year(
          v_cycle.anniversary_month,
          v_cycle.anniversary_day,
          v_exp_year - 3
        );
        if v_last_completed is not null and (
          (v_cat.window_rule = 'audit_2nd_3rd' and v_last_completed >= v_anniv2)
          or (coalesce(v_cat.window_rule, '') <> 'audit_2nd_3rd' and v_last_completed >= (v_anniv2 - interval '3 months')::date)
        ) then
          v_completed_for_cycle := true;
        end if;
      end if;
    end if;

    select w.due_date, w.window_from, w.window_to
      into v_win
      from private.survey_window(
        v_cycle_id,
        v_obligation_kind,
        v_anniv_idx,
        v_last_completed,
        v_cat.id
      ) w;

    if v_completed_for_cycle then
      v_sched_status := 'B';
    elsif coalesce(v_win.window_to, v_win.due_date) is not null
       and current_date > coalesce(v_win.window_to, v_win.due_date) then
      v_sched_status := 'O';
    elsif (v_win.window_from is not null and current_date >= v_win.window_from)
          or (v_win.due_date is not null and current_date >= v_win.due_date) then
      v_sched_status := 'D';
    else
      v_sched_status := 'B';
    end if;

    insert into fleet.survey_audit (
      ship_id,
      certificate_type_code,
      certificate_id,
      survey_catalog_id,
      survey_cycle_id,
      obligation_kind,
      cycle_anniversary_index,
      completed_for_cycle,
      description,
      place_held,
      last_held_date,
      due_date,
      window_from,
      window_to,
      schedule_status,
      is_ordered,
      is_active,
      created_by
    ) values (
      p_ship_id,
      v_cert.cert_code,
      v_cert.id,
      v_cat.id,
      v_cycle_id,
      v_obligation_kind,
      v_anniv_idx,
      v_completed_for_cycle,
      left(coalesce(v_cat.name, v_cat.description, v_cat.code), 120),
      coalesce((select s.port_of_registry from fleet.ship s where s.id = p_ship_id), 'TBD'),
      v_last_completed,
      v_win.due_date,
      v_win.window_from,
      v_win.window_to,
      v_sched_status,
      false,
      true,
      private.uid()
    );
    v_created := v_created + 1;
  end loop;

  return jsonb_build_object(
    'created', v_created,
    'reused', v_reused,
    'deactivated', v_deactivated,
    'skipped', (not v_has_periodical)
  );
end;
$$;
revoke all on function private.sync_certificate_survey_obligations(uuid, uuid, uuid, text[]) from public;

-- ----- source: db/src/private/45_class_notations.sql -----

-- ADR-0037: Class Notation Catalogue, Lifecycle, Validation & Rendering helpers

create function private.notation_event_append_only()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'immutable_ledger_row' using errcode = '55000';
end;
$$;

revoke all on function private.notation_event_append_only() from public;

-- Renders a single notation token by substituting {param_key} placeholders in
-- parameter_template using parameter_values, falling back to notation_symbol
-- or notation_code when not parameterized or template is empty.
create function private.render_notation_token(
  p_notation_code text,
  p_notation_symbol text,
  p_is_parameterized boolean,
  p_parameter_template text,
  p_parameter_values jsonb,
  p_construction_mark text default null
)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_result text;
  v_rec record;
  v_mark text := nullif(btrim(coalesce(p_construction_mark, '')), '');
begin
  if coalesce(p_is_parameterized, false)
     and nullif(btrim(coalesce(p_parameter_template, '')), '') is not null then
    v_result := p_parameter_template;
    if p_parameter_values is not null and jsonb_typeof(p_parameter_values) = 'object' then
      for v_rec in
        select key, value
          from jsonb_each_text(p_parameter_values)
      loop
        v_result := replace(v_result, '{' || v_rec.key || '}', coalesce(v_rec.value, ''));
      end loop;
    end if;
    -- Strip any unpopulated optional {param_key} placeholders and clean empty delimiters
    v_result := regexp_replace(v_result, '\{[a-zA-Z0-9_]+\}', '', 'g');
    v_result := regexp_replace(v_result, '\(\s*,?\s*\)', '', 'g');
    v_result := regexp_replace(v_result, '\[\s*,?\s*\]', '', 'g');
    v_result := regexp_replace(v_result, ',\s*([\)\]])', '\1', 'g');
    v_result := regexp_replace(v_result, '([\(\[])\s*,\s*', '\1', 'g');
    v_result := regexp_replace(v_result, '\s{2,}', ' ', 'g');
    v_result := btrim(v_result, ' -');
  else
    v_result := coalesce(nullif(btrim(coalesce(p_notation_symbol, '')), ''), p_notation_code);
  end if;

  if v_mark is not null then
    return v_mark || v_result;
  end if;
  return v_result;
end;
$$;

grant execute on function private.render_notation_token(text, text, boolean, text, jsonb, text) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
revoke execute on function private.render_notation_token(text, text, boolean, text, jsonb, text) from public;

-- Composes the full class notation string for a vessel.
-- Uses only 'active' notations, grouped by core.notation_group and formatted
-- with rendering overrides from core.notation_group_rendering.
create function private.compose_ship_class_string(
  p_ship_id uuid
)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_out text := '';
  v_grp record;
  v_first boolean := true;
  v_chunk text;
begin
  for v_grp in
    select
      ng.id as group_id,
      coalesce(ngr.display_order, ng.display_order) as grp_order,
      coalesce(ngr.separator_before, ng.separator_before, ' ') as sep_before,
      coalesce(ngr.separator_within, ng.separator_within, ', ') as sep_within,
      coalesce(ngr.prefix, '') as grp_prefix,
      coalesce(ngr.suffix, '') as grp_suffix,
      string_agg(
        private.render_notation_token(
          cn.notation_code,
          cn.notation_symbol,
          cn.is_parameterized,
          cn.parameter_template,
          scn.parameter_values,
          scn.construction_mark
        ),
        coalesce(ngr.separator_within, ng.separator_within, ', ')
        order by scn.display_order, cn.display_order, cn.notation_code
      ) as tokens
    from fleet.ship_class_notation scn
    join core.class_notation cn on cn.id = scn.notation_id
    join core.notation_group ng on ng.id = cn.group_id
    left join core.notation_group_rendering ngr
      on ngr.group_id = ng.id
     and ngr.is_active is true
    where scn.ship_id = p_ship_id
      and scn.status = 'active'
    group by
      ng.id,
      ng.display_order,
      ng.separator_before,
      ng.separator_within,
      ngr.display_order,
      ngr.separator_before,
      ngr.separator_within,
      ngr.prefix,
      ngr.suffix
    order by coalesce(ngr.display_order, ng.display_order), ng.id
  loop
    v_chunk := v_grp.grp_prefix || v_grp.tokens || v_grp.grp_suffix;
    if v_first then
      v_out := v_chunk;
      v_first := false;
    else
      v_out := v_out || v_grp.sep_before || v_chunk;
    end if;
  end loop;

  return nullif(btrim(v_out), '');
end;
$$;

grant execute on function private.compose_ship_class_string(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
revoke execute on function private.compose_ship_class_string(uuid) from public;

-- Validates parameter_values jsonb against core.class_notation_parameter rows.
-- Returns normalized jsonb (filling defaults where omitted).
create function private.validate_notation_parameters(
  p_notation_id integer,
  p_parameter_values jsonb
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_is_param boolean;
  v_input jsonb := coalesce(p_parameter_values, '{}'::jsonb);
  v_norm jsonb := '{}'::jsonb;
  v_param record;
  v_raw text;
  v_num numeric;
  v_key text;
begin
  select cn.is_parameterized
    into v_is_param
    from core.class_notation cn
   where cn.id = p_notation_id;

  if not found then
    raise exception 'notation_not_found' using errcode = 'P0002';
  end if;

  if jsonb_typeof(v_input) <> 'object' then
    raise exception 'invalid_parameter_values' using errcode = '22023';
  end if;

  if not v_is_param then
    if v_input <> '{}'::jsonb then
      raise exception 'notation_not_parameterized' using errcode = '22023';
    end if;
    return null;
  end if;

  -- Reject unknown parameter keys
  for v_key in select jsonb_object_keys(v_input)
  loop
    if not exists (
      select 1
        from core.class_notation_parameter p
       where p.notation_id = p_notation_id
         and p.param_key = v_key
    ) then
      raise exception 'unknown_notation_parameter:%', v_key using errcode = '22023';
    end if;
  end loop;

  for v_param in
    select *
      from core.class_notation_parameter p
     where p.notation_id = p_notation_id
     order by p.display_order, p.id
  loop
    if v_input ? v_param.param_key and jsonb_typeof(v_input -> v_param.param_key) <> 'null' then
      v_raw := btrim(v_input ->> v_param.param_key);
    else
      v_raw := v_param.default_value;
    end if;

    if v_raw is null or v_raw = '' then
      if v_param.is_required then
        raise exception 'missing_required_parameter:%', v_param.param_key using errcode = '22023';
      end if;
      continue;
    end if;

    if v_param.data_type = 'integer' then
      if v_raw !~ '^-?[0-9]+$' then
        raise exception 'invalid_integer_parameter:%', v_param.param_key using errcode = '22023';
      end if;
      v_num := v_raw::numeric;
      if v_param.min_value is not null and v_num < v_param.min_value then
        raise exception 'parameter_below_min:%', v_param.param_key using errcode = '22023';
      end if;
      if v_param.max_value is not null and v_num > v_param.max_value then
        raise exception 'parameter_above_max:%', v_param.param_key using errcode = '22023';
      end if;
    elsif v_param.data_type = 'decimal' then
      if v_raw !~ '^-?[0-9]+(\.[0-9]+)?$' then
        raise exception 'invalid_decimal_parameter:%', v_param.param_key using errcode = '22023';
      end if;
      v_num := v_raw::numeric;
      if v_param.min_value is not null and v_num < v_param.min_value then
        raise exception 'parameter_below_min:%', v_param.param_key using errcode = '22023';
      end if;
      if v_param.max_value is not null and v_num > v_param.max_value then
        raise exception 'parameter_above_max:%', v_param.param_key using errcode = '22023';
      end if;
    elsif v_param.data_type = 'boolean' then
      if lower(v_raw) not in ('true', 'false') then
        raise exception 'invalid_boolean_parameter:%', v_param.param_key using errcode = '22023';
      end if;
      v_raw := lower(v_raw);
    elsif v_param.data_type = 'date' then
      begin
        perform v_raw::date;
      exception when others then
        raise exception 'invalid_date_parameter:%', v_param.param_key using errcode = '22023';
      end;
    elsif v_param.data_type = 'selection' then
      if v_param.allowed_values is not null and not (v_raw = any(v_param.allowed_values)) then
        raise exception 'invalid_selection_parameter:%', v_param.param_key using errcode = '22023';
      end if;
    end if;

    if v_param.regex_pattern is not null and v_raw !~ v_param.regex_pattern then
      raise exception 'parameter_pattern_mismatch:%', v_param.param_key using errcode = '22023';
    end if;

    v_norm := v_norm || jsonb_build_object(v_param.param_key, v_raw);
  end loop;

  return v_norm;
end;
$$;

revoke all on function private.validate_notation_parameters(integer, jsonb) from public;

-- Validates adding/activating p_notation_id on p_ship_id:
--   1. Society matches fleet.ship.classed_by or fleet.ship.dual_class (if set)
--   2. Ship type matches core.class_notation_ship_type (if any rows exist)
--   3. Group max_notations cardinality not exceeded (within same society)
--   4. No incompatible notation currently active/requested on the ship
--   5. When p_check_requires is true (on assign/reinstate), all 'requires'
--      prerequisites are currently active on the ship
create function private.validate_ship_notation_addition(
  p_ship_id uuid,
  p_notation_id integer,
  p_exclude_ship_notation_id uuid default null,
  p_check_requires boolean default false
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_ship record;
  v_not record;
  v_grp record;
  v_current_count integer;
  v_conflict_code text;
  v_missing_req text;
begin
  select s.id, s.classed_by, s.dual_class
    into v_ship
    from fleet.ship s
   where s.id = p_ship_id;

  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  select cn.id, cn.group_id, cn.notation_code, cn.is_active, cn.superseded_by
    into v_not
    from core.class_notation cn
   where cn.id = p_notation_id;

  if not found then
    raise exception 'notation_not_found' using errcode = 'P0002';
  end if;

  if not v_not.is_active then
    raise exception 'notation_inactive' using errcode = '22023';
  end if;

  if v_not.superseded_by is not null then
    raise exception 'notation_superseded' using errcode = '22023';
  end if;

  -- Ship type applicability: if rows exist in core.class_notation_ship_type,
  -- at least one of the ship's MMS types (primary or additional) must be in that set.
  if exists (
    select 1 from core.class_notation_ship_type st where st.notation_id = p_notation_id
  ) then
    if not exists (
      select 1
        from core.class_notation_ship_type st
       where st.notation_id = p_notation_id
         and st.vessel_type_code = any (private.ship_all_types_mms(p_ship_id))
    ) then
      raise exception 'notation_ship_type_not_applicable' using errcode = '22023';
    end if;
  end if;

  -- Group max_notations cardinality check
  select ng.id, ng.group_code, ng.max_notations
    into v_grp
    from core.notation_group ng
   where ng.id = v_not.group_id;

  if v_grp.max_notations is not null then
    select count(*)
      into v_current_count
      from fleet.ship_class_notation scn
      join core.class_notation cn on cn.id = scn.notation_id
     where scn.ship_id = p_ship_id
       and scn.is_current is true
       and cn.group_id = v_not.group_id
       and (p_exclude_ship_notation_id is null or scn.id <> p_exclude_ship_notation_id);

    if v_current_count >= v_grp.max_notations then
      raise exception 'notation_group_max_exceeded:%', v_grp.group_code using errcode = '22023';
    end if;
  end if;

  -- Incompatibility check (symmetric: either direction in core.notation_compatibility)
  select cn_other.notation_code
    into v_conflict_code
    from fleet.ship_class_notation scn
    join core.class_notation cn_other on cn_other.id = scn.notation_id
    join core.notation_compatibility nc
      on nc.is_active is true
     and nc.compatibility_type = 'incompatible'
     and (
       (nc.notation_id = p_notation_id and nc.related_notation_id = scn.notation_id)
       or (nc.related_notation_id = p_notation_id and nc.notation_id = scn.notation_id)
     )
   where scn.ship_id = p_ship_id
     and scn.is_current is true
     and (p_exclude_ship_notation_id is null or scn.id <> p_exclude_ship_notation_id)
   limit 1;

  if v_conflict_code is not null then
    raise exception 'notation_incompatible_with:%', v_conflict_code using errcode = '22023';
  end if;

  -- Prerequisite ('requires') check on activation
  if p_check_requires then
    select cn_req.notation_code
      into v_missing_req
      from core.notation_compatibility nc
      join core.class_notation cn_req on cn_req.id = nc.related_notation_id
     where nc.notation_id = p_notation_id
       and nc.compatibility_type = 'requires'
       and nc.is_active is true
       and not exists (
         select 1
           from fleet.ship_class_notation scn
          where scn.ship_id = p_ship_id
            and scn.notation_id = nc.related_notation_id
            and scn.status = 'active'
       )
     limit 1;

    if v_missing_req is not null then
      raise exception 'notation_missing_prerequisite:%', v_missing_req using errcode = '22023';
    end if;
  end if;
end;
$$;

revoke all on function private.validate_ship_notation_addition(uuid, integer, uuid, boolean) from public;

-- Returns non-blocking advisories for a ship's notation set (missing mandatory groups
-- where min_notations >= 1, and recommended companion notations).
create function private.ship_notation_advisories(
  p_ship_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_advisories jsonb := '[]'::jsonb;
  v_rec record;
begin
  -- Only check mandatory groups if the catalog has active notations in that group
  for v_rec in
    select ng.group_code, ng.group_name, ng.min_notations,
           (
             select count(*)
               from fleet.ship_class_notation scn
               join core.class_notation cn on cn.id = scn.notation_id
              where scn.ship_id = p_ship_id
                and scn.status = 'active'
                and cn.group_id = ng.id
           ) as active_count
      from core.notation_group ng
     where ng.is_active is true
       and ng.min_notations >= 1
       and exists (
         select 1 from core.class_notation cn2
          where cn2.group_id = ng.id
            and cn2.is_active is true
       )
     order by ng.display_order
  loop
    if v_rec.active_count < v_rec.min_notations then
      v_advisories := v_advisories || jsonb_build_array(jsonb_build_object(
        'kind', 'missing_mandatory_group',
        'groupCode', v_rec.group_code,
        'groupName', v_rec.group_name,
        'message', format('Missing required %s notation (minimum %s).', v_rec.group_name, v_rec.min_notations)
      ));
    end if;
  end loop;

  -- Recommended companion notations not yet present
  for v_rec in
    select distinct
      cn_src.notation_code as source_code,
      cn_rec.notation_code as recommended_code,
      cn_rec.notation_name as recommended_name,
      nc.description
      from fleet.ship_class_notation scn
      join core.class_notation cn_src on cn_src.id = scn.notation_id
      join core.notation_compatibility nc
        on nc.notation_id = scn.notation_id
       and nc.compatibility_type = 'recommended'
       and nc.is_active is true
      join core.class_notation cn_rec on cn_rec.id = nc.related_notation_id
     where scn.ship_id = p_ship_id
       and scn.status = 'active'
       and not exists (
         select 1
           from fleet.ship_class_notation scn2
          where scn2.ship_id = p_ship_id
            and scn2.notation_id = nc.related_notation_id
            and scn2.is_current is true
       )
  loop
    v_advisories := v_advisories || jsonb_build_array(jsonb_build_object(
      'kind', 'recommended_notation',
      'sourceCode', v_rec.source_code,
      'recommendedCode', v_rec.recommended_code,
      'message', coalesce(
        v_rec.description,
        format('%s is recommended alongside %s.', v_rec.recommended_code, v_rec.source_code)
      )
    ));
  end loop;

  return v_advisories;
end;
$$;

grant execute on function private.ship_notation_advisories(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
revoke execute on function private.ship_notation_advisories(uuid) from public;

-- Marks active Classification ('CL') certificates on a vessel as requiring
-- reissue whenever its active class notation set or parameters change.
create function private.flag_class_certificates_reissue(p_ship_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update fleet.certificate
     set notation_reissue_required = true
   where ship_id = p_ship_id
     and cert_code = 'CL'
     and is_active is true
     and status = 'V';
end;
$$;

revoke all on function private.flag_class_certificates_reissue(uuid) from public;

-- Auto-creates periodic fleet.survey_audit schedule rows linked to a newly
-- assigned ship notation for each active periodic requirement in
-- core.class_notation_survey_requirement.
create function private.sync_notation_survey_schedules(
  p_ship_class_notation_id uuid,
  p_ship_id uuid,
  p_notation_id integer,
  p_effective_date date
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_req record;
  v_due date;
  v_created integer := 0;
begin
  for v_req in
    select
      r.survey_catalog_id,
      r.period_months,
      sac.name as catalog_name,
      sac.certificate_type_code,
      sac.period,
      sac.window_before,
      sac.window_after,
      sac.is_periodical
    from core.class_notation_survey_requirement r
    join core.survey_audit_catalog sac on sac.id = r.survey_catalog_id
    where r.notation_id = p_notation_id
      and r.is_active is true
      and (r.period_months is not null or sac.is_periodical is true)
  loop
    if exists (
      select 1
        from fleet.survey_audit sa
       where sa.ship_id = p_ship_id
         and sa.ship_class_notation_id = p_ship_class_notation_id
         and sa.survey_catalog_id = v_req.survey_catalog_id
         and sa.is_active is true
    ) then
      continue;
    end if;

    if v_req.period_months is not null then
      v_due := (p_effective_date + make_interval(months => v_req.period_months))::date;
    elsif v_req.period is not null then
      v_due := (p_effective_date + v_req.period)::date;
    else
      v_due := (p_effective_date + interval '1 year')::date;
    end if;

    insert into fleet.survey_audit (
      ship_id,
      certificate_type_code,
      survey_catalog_id,
      ship_class_notation_id,
      survey_cycle_id,
      description,
      last_held_date,
      place_held,
      due_date,
      schedule_status,
      window_from,
      window_to,
      is_active
    ) values (
      p_ship_id,
      coalesce(v_req.certificate_type_code, 'CL'),
      v_req.survey_catalog_id,
      p_ship_class_notation_id,
      private.ensure_ship_survey_cycle(p_ship_id, null, v_req.survey_catalog_id, null, p_effective_date),
      left(v_req.catalog_name, 120),
      p_effective_date,
      'Notation Assignment',
      v_due,
      'B',
      case when v_req.window_before is not null then (v_due - v_req.window_before)::date else null end,
      case when v_req.window_after is not null then (v_due + v_req.window_after)::date else null end,
      true
    );

    v_created := v_created + 1;
  end loop;

  return v_created;
end;
$$;

revoke all on function private.sync_notation_survey_schedules(uuid, uuid, integer, date) from public;

-- Safe staff display name lookup for views readable by ext_user (redacts names for external users).
create or replace function private.staff_display_name(p_user_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when p_user_id is null or not private.is_internal_caller() then null
    else (select u.display_name from iam.app_user u where u.id = p_user_id)
  end;
$$;
revoke all on function private.staff_display_name(uuid) from public;
grant execute on function private.staff_display_name(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_sysadmin;

-- ----- source: db/src/private/46_ship_breakdown.sql -----

-- ADR-0038: Ship Breakdown Structure Lifecycle, Tree Integrity, Instantiation,
-- Sister-Ship Cloning, CMS/CHS Crediting & ESP Advisories

create function private.breakdown_event_append_only()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'breakdown_log_append_only' using errcode = '42501';
end;
$$;

-- Prevent mutations on published templates (only draft templates can be edited/deleted;
-- published templates may only transition status -> 'retired').
create function private.breakdown_template_immutable()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    if old.status <> 'draft' then
      raise exception 'published_template_immutable' using errcode = '22023';
    end if;
    return old;
  end if;

  if tg_op = 'UPDATE' and old.status = 'published' then
    if new.status = 'retired'
       and new.code = old.code
       and new.version = old.version
       and new.name = old.name
       and new.description is not distinct from old.description
       and new.parent_template_id is not distinct from old.parent_template_id then
      return new;
    end if;
    raise exception 'published_template_immutable' using errcode = '22023';
  end if;

  if tg_op = 'UPDATE' and old.status = 'retired' then
    raise exception 'retired_template_immutable' using errcode = '22023';
  end if;

  return new;
end;
$$;

-- Enforce cycle-free template tree and compute level automatically.
create function private.breakdown_template_node_tree_check()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_parent_id integer;
  v_depth integer := 0;
  v_guard integer := 0;
begin
  if new.parent_node_id is null then
    new.level := 0;
    return new;
  end if;

  v_parent_id := new.parent_node_id;
  while v_parent_id is not null loop
    if new.id is not null and v_parent_id = new.id then
      raise exception 'breakdown_tree_cycle' using errcode = '22023';
    end if;
    v_depth := v_depth + 1;
    v_guard := v_guard + 1;
    if v_guard > 32 then
      raise exception 'breakdown_tree_cycle' using errcode = '22023';
    end if;
    select btn.parent_node_id
      into v_parent_id
      from core.breakdown_template_node btn
     where btn.id = v_parent_id
       and btn.template_id = new.template_id;
  end loop;

  new.level := v_depth;
  return new;
end;
$$;

-- Enforce cycle-free ship breakdown tree, same-ship invariant, active-parent invariant,
-- and maintain depth automatically.
create function private.ship_breakdown_node_tree_check()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_bd_ship_id uuid;
  v_parent record;
  v_parent_id uuid;
  v_depth integer := 0;
  v_guard integer := 0;
begin
  select sb.ship_id into v_bd_ship_id
    from fleet.ship_breakdown sb
   where sb.id = new.ship_breakdown_id;

  if v_bd_ship_id is null then
    raise exception 'ship_breakdown_not_found' using errcode = 'P0002';
  end if;
  if new.ship_id <> v_bd_ship_id then
    raise exception 'breakdown_node_ship_mismatch' using errcode = '22023';
  end if;

  if new.parent_node_id is null then
    new.depth := 0;
    return new;
  end if;

  select id, ship_breakdown_id, status, parent_node_id
    into v_parent
    from fleet.ship_breakdown_node
   where id = new.parent_node_id;

  if not found or v_parent.ship_breakdown_id <> new.ship_breakdown_id then
    raise exception 'breakdown_parent_not_found' using errcode = '22023';
  end if;

  if new.status = 'active' and v_parent.status <> 'active' then
    raise exception 'breakdown_parent_not_active' using errcode = '22023';
  end if;

  v_parent_id := new.parent_node_id;
  while v_parent_id is not null loop
    if v_parent_id = new.id then
      raise exception 'breakdown_tree_cycle' using errcode = '22023';
    end if;
    v_depth := v_depth + 1;
    v_guard := v_guard + 1;
    if v_guard > 32 then
      raise exception 'breakdown_tree_cycle' using errcode = '22023';
    end if;
    select sbn.parent_node_id
      into v_parent_id
      from fleet.ship_breakdown_node sbn
     where sbn.id = v_parent_id;
  end loop;

  new.depth := v_depth;
  return new;
end;
$$;

-- Recompute depth for all descendants after a node move.
create function private.recompute_breakdown_subtree_depth(p_root_node_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  with recursive tree as (
    select id, parent_node_id, depth
      from fleet.ship_breakdown_node
     where id = p_root_node_id
    union all
    select c.id, c.parent_node_id, t.depth + 1 as depth
      from fleet.ship_breakdown_node c
      join tree t on c.parent_node_id = t.id
  )
  update fleet.ship_breakdown_node n
     set depth = tree.depth
    from tree
   where n.id = tree.id
     and n.depth <> tree.depth;
end;
$$;
revoke all on function private.recompute_breakdown_subtree_depth(uuid) from public;

-- Strict server-side validation for ship breakdown particular values.
create function private.validate_particular_value(
  p_attr_key text,
  p_data_type text,
  p_options jsonb,
  p_value text
)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_val text := nullif(btrim(coalesce(p_value, '')), '');
  v_num numeric;
  v_date date;
  v_item text;
  v_allowed text[];
begin
  if v_val is null then
    return null;
  end if;

  if p_data_type = 'integer' then
    if v_val !~ '^-?[0-9]+$' then
      raise exception 'invalid_particular_value:%', p_attr_key
        using errcode = '22023', detail = format('Expected integer for %s', p_attr_key);
    end if;
  elsif p_data_type = 'decimal' then
    begin
      v_num := v_val::numeric;
    exception when others then
      raise exception 'invalid_particular_value:%', p_attr_key
        using errcode = '22023', detail = format('Expected decimal number for %s', p_attr_key);
    end;
  elsif p_data_type = 'boolean' then
    if lower(v_val) not in ('true', 'false', 'yes', 'no', '1', '0') then
      raise exception 'invalid_particular_value:%', p_attr_key
        using errcode = '22023', detail = format('Expected boolean for %s', p_attr_key);
    end if;
    v_val := case when lower(v_val) in ('true', 'yes', '1') then 'true' else 'false' end;
  elsif p_data_type = 'date' then
    begin
      v_date := v_val::date;
      v_val := to_char(v_date, 'YYYY-MM-DD');
    exception when others then
      raise exception 'invalid_particular_value:%', p_attr_key
        using errcode = '22023', detail = format('Expected YYYY-MM-DD date for %s', p_attr_key);
    end;
  elsif p_data_type = 'selection' then
    if p_options is not null and jsonb_typeof(p_options) = 'array' and jsonb_array_length(p_options) > 0 then
      select array_agg(elem)
        into v_allowed
        from jsonb_array_elements_text(p_options) as elem;
      if not (v_val = any(v_allowed)) then
        raise exception 'invalid_particular_value:%', p_attr_key
          using errcode = '22023', detail = format('Value "%s" is not in allowed options for %s', v_val, p_attr_key);
      end if;
    end if;
  elsif p_data_type = 'multi_select' then
    if p_options is not null and jsonb_typeof(p_options) = 'array' and jsonb_array_length(p_options) > 0 then
      select array_agg(elem)
        into v_allowed
        from jsonb_array_elements_text(p_options) as elem;
      foreach v_item in array string_to_array(v_val, ',') loop
        v_item := btrim(v_item);
        if v_item <> '' and not (v_item = any(v_allowed)) then
          raise exception 'invalid_particular_value:%', p_attr_key
            using errcode = '22023', detail = format('Value "%s" is not in allowed options for %s', v_item, p_attr_key);
        end if;
      end loop;
    end if;
  end if;

  return v_val;
end;
$$;
revoke all on function private.validate_particular_value(text, text, jsonb, text) from public;

-- Seed continuous/periodic survey items for a newly created ship breakdown node.
create function private.seed_node_survey_items(
  p_ship_id uuid,
  p_node_id uuid,
  p_template_node_id integer,
  p_base_date date default current_date
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rec record;
  v_base date := coalesce(p_base_date, current_date);
begin
  if p_template_node_id is null then
    return;
  end if;

  for v_rec in
    select survey_catalog_id, scheme, interval_months
      from core.breakdown_template_node_survey_item
     where template_node_id = p_template_node_id
  loop
    insert into fleet.ship_breakdown_survey_item (
      ship_id,
      ship_breakdown_node_id,
      survey_catalog_id,
      scheme,
      interval_months,
      next_due_date,
      status
    ) values (
      p_ship_id,
      p_node_id,
      v_rec.survey_catalog_id,
      v_rec.scheme,
      v_rec.interval_months,
      case when v_rec.interval_months is not null then (v_base + make_interval(months => v_rec.interval_months))::date else null end,
      'active'
    )
    on conflict (ship_breakdown_node_id, survey_catalog_id, scheme) do nothing;
  end loop;
end;
$$;
revoke all on function private.seed_node_survey_items(uuid, uuid, integer, date) from public;

-- Instantiate a published breakdown template onto a ship (with quantity expansion).
create function private.instantiate_breakdown(
  p_ship_id uuid,
  p_template_id integer,
  p_quantities jsonb default '{}'::jsonb,
  p_excluded_template_node_ids integer[] default '{}'::integer[]
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tpl record;
  v_ship record;
  v_bd_id uuid;
  v_uid uuid := private.uid();
  v_excluded integer[] := coalesce(p_excluded_template_node_ids, '{}'::integer[]);
  v_qtys jsonb := coalesce(p_quantities, '{}'::jsonb);
  v_node record;
  v_parent_ship_ids uuid[];
  v_parent_ship_id uuid;
  v_qty integer;
  v_i integer;
  v_code text;
  v_name text;
  v_new_node_id uuid;
  v_map jsonb := '{}'::jsonb; -- template_node_id::text -> jsonb array of created ship_node_ids
  v_created_for_tpl uuid[];
  v_part record;
  v_base_date date;
begin
  select * into v_tpl from core.breakdown_template where id = p_template_id;
  if not found then
    raise exception 'breakdown_template_not_found' using errcode = 'P0002';
  end if;
  if v_tpl.status <> 'published' or not v_tpl.is_active then
    raise exception 'breakdown_template_not_published' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if exists (select 1 from fleet.ship_breakdown where ship_id = p_ship_id) then
    raise exception 'ship_breakdown_already_exists' using errcode = '23505';
  end if;

  -- Check vessel type applicability if the template restricts ship types
  if exists (select 1 from core.breakdown_template_ship_type where template_id = p_template_id) then
    if not exists (
      select 1 from core.breakdown_template_ship_type
       where template_id = p_template_id
         and vessel_type_mms = any (private.ship_all_types_mms(p_ship_id))
    ) then
      raise exception 'breakdown_template_ship_type_mismatch' using errcode = '22023';
    end if;
  end if;

  -- Refuse excluding mandatory nodes
  if exists (
    select 1 from core.breakdown_template_node
     where template_id = p_template_id
       and id = any(v_excluded)
       and is_mandatory is true
  ) then
    raise exception 'cannot_exclude_mandatory_node' using errcode = '22023';
  end if;

  v_base_date := coalesce(v_ship.build_date, current_date);

  insert into fleet.ship_breakdown (ship_id, template_id, instantiated_at, instantiated_by)
  values (p_ship_id, p_template_id, now(), v_uid)
  returning id into v_bd_id;

  -- Traverse template nodes top-down (ordered by level, sort_order, id)
  for v_node in
    select *
      from core.breakdown_template_node
     where template_id = p_template_id
       and is_active is true
     order by level asc, sort_order asc, id asc
  loop
    if v_node.id = any(v_excluded) then
      continue;
    end if;

    if v_node.parent_node_id is null then
      v_parent_ship_ids := array[null::uuid];
    else
      if not (v_map ? v_node.parent_node_id::text) then
        -- Parent was excluded; skip descendants
        continue;
      end if;
      select array_agg(elem::uuid)
        into v_parent_ship_ids
        from jsonb_array_elements_text(v_map -> v_node.parent_node_id::text) as elem;
    end if;

    v_qty := v_node.default_quantity;
    if v_node.is_instantiable and (v_qtys ? v_node.id::text) then
      v_qty := greatest(1, least(50, (v_qtys ->> v_node.id::text)::integer));
    elsif v_node.is_instantiable and (v_qtys ? v_node.code) then
      v_qty := greatest(1, least(50, (v_qtys ->> v_node.code)::integer));
    elsif not v_node.is_instantiable then
      v_qty := 1;
    end if;

    v_created_for_tpl := '{}'::uuid[];

    foreach v_parent_ship_id in array v_parent_ship_ids loop
      for v_i in 1..v_qty loop
        if v_qty = 1 and coalesce(array_length(v_parent_ship_ids, 1), 1) = 1 then
          v_code := v_node.code;
          v_name := v_node.name;
        else
          if v_node.instance_code_pattern is not null and position('{n}' in v_node.instance_code_pattern) > 0 then
            v_code := replace(v_node.instance_code_pattern, '{n}', lpad(v_i::text, 2, '0'));
          else
            v_code := v_node.code || '-' || lpad(v_i::text, 2, '0');
          end if;
          if coalesce(array_length(v_parent_ship_ids, 1), 1) > 1 then
            v_code := v_code || '-' || substr(replace(v_parent_ship_id::text, '-', ''), 29, 4);
          end if;
          v_name := format('%s #%s', v_node.name, v_i);
        end if;

        insert into fleet.ship_breakdown_node (
          ship_breakdown_id, ship_id, parent_node_id, template_node_id,
          node_kind, space_type, equipment_type, code, instance_no, name, description,
          sort_order, status, installed_date, is_from_template
        ) values (
          v_bd_id, p_ship_id, v_parent_ship_id, v_node.id,
          v_node.node_kind, v_node.space_type, v_node.equipment_type, left(v_code, 50),
          case when v_qty > 1 then v_i else null end,
          left(v_name, 200), v_node.description,
          v_node.sort_order * 100 + v_i, 'active', v_base_date, true
        )
        returning id into v_new_node_id;

        v_created_for_tpl := array_append(v_created_for_tpl, v_new_node_id);

        -- Copy template particulars
        for v_part in
          select * from core.breakdown_template_node_particular
           where template_node_id = v_node.id
           order by sort_order, id
        loop
          insert into fleet.ship_breakdown_node_particular (
            ship_breakdown_node_id, template_particular_id, attr_key, attr_title,
            attr_value, data_type, unit, selection_options, is_internal, sort_order
          ) values (
            v_new_node_id, v_part.id, v_part.attr_key, v_part.attr_title,
            v_part.default_value, v_part.data_type, v_part.unit,
            v_part.selection_options, v_part.is_internal, v_part.sort_order
          );
        end loop;

        -- Seed CMS/CHS/periodic survey items
        perform private.seed_node_survey_items(p_ship_id, v_new_node_id, v_node.id, v_base_date);
      end loop;
    end loop;

    v_map := jsonb_set(v_map, array[v_node.id::text], to_jsonb(v_created_for_tpl));
  end loop;

  return v_bd_id;
end;
$$;
revoke all on function private.instantiate_breakdown(uuid, integer, jsonb, integer[]) from public;

-- Clone active breakdown structure and non-unique particulars from a sister ship.
create function private.clone_ship_breakdown(
  p_target_ship_id uuid,
  p_source_ship_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_src_bd record;
  v_target_ship record;
  v_new_bd_id uuid;
  v_uid uuid := private.uid();
  v_node record;
  v_new_node_id uuid;
  v_map jsonb := '{}'::jsonb;
  v_part record;
  v_base_date date;
begin
  if p_target_ship_id = p_source_ship_id then
    raise exception 'cannot_clone_same_ship' using errcode = '22023';
  end if;

  select * into v_target_ship from fleet.ship where id = p_target_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if exists (select 1 from fleet.ship_breakdown where ship_id = p_target_ship_id) then
    raise exception 'ship_breakdown_already_exists' using errcode = '23505';
  end if;

  select * into v_src_bd from fleet.ship_breakdown where ship_id = p_source_ship_id;
  if not found then
    raise exception 'source_ship_breakdown_not_found' using errcode = 'P0002';
  end if;

  v_base_date := coalesce(v_target_ship.build_date, current_date);

  insert into fleet.ship_breakdown (ship_id, template_id, instantiated_at, instantiated_by)
  values (p_target_ship_id, v_src_bd.template_id, now(), v_uid)
  returning id into v_new_bd_id;

  for v_node in
    select *
      from fleet.ship_breakdown_node
     where ship_breakdown_id = v_src_bd.id
       and status = 'active'
     order by depth asc, sort_order asc, id asc
  loop
    insert into fleet.ship_breakdown_node (
      ship_breakdown_id, ship_id, parent_node_id, template_node_id,
      node_kind, space_type, equipment_type, code, instance_no, name, description,
      sort_order, status, installed_date, is_from_template
    ) values (
      v_new_bd_id, p_target_ship_id,
      case when v_node.parent_node_id is null then null else (v_map ->> v_node.parent_node_id::text)::uuid end,
      v_node.template_node_id,
      v_node.node_kind, v_node.space_type, v_node.equipment_type, v_node.code, v_node.instance_no,
      v_node.name, v_node.description, v_node.sort_order, 'active',
      v_base_date, v_node.is_from_template
    )
    returning id into v_new_node_id;

    v_map := jsonb_set(v_map, array[v_node.id::text], to_jsonb(v_new_node_id::text));

    -- Copy particulars, blanking vessel-unique unit-specific numbers
    for v_part in
      select * from fleet.ship_breakdown_node_particular
       where ship_breakdown_node_id = v_node.id
       order by sort_order, id
    loop
      insert into fleet.ship_breakdown_node_particular (
        ship_breakdown_node_id, template_particular_id, attr_key, attr_title,
        attr_value, data_type, unit, selection_options, is_internal, sort_order
      ) values (
        v_new_node_id, v_part.template_particular_id, v_part.attr_key, v_part.attr_title,
        case when position('ser' || 'ial' in lower(v_part.attr_key)) > 0 then null else v_part.attr_value end,
        v_part.data_type, v_part.unit, v_part.selection_options, v_part.is_internal, v_part.sort_order
      );
    end loop;

    perform private.seed_node_survey_items(p_target_ship_id, v_new_node_id, v_node.template_node_id, v_base_date);
  end loop;

  return v_new_bd_id;
end;
$$;
revoke all on function private.clone_ship_breakdown(uuid, uuid) from public;

-- Compute diff between a ship's current breakdown and a newer published template.
create function private.breakdown_template_diff(
  p_ship_id uuid,
  p_new_template_id integer
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_bd record;
  v_added jsonb := '[]'::jsonb;
  v_removed jsonb := '[]'::jsonb;
  v_changed jsonb := '[]'::jsonb;
begin
  select * into v_bd from fleet.ship_breakdown where ship_id = p_ship_id;
  if not found then
    raise exception 'ship_breakdown_not_found' using errcode = 'P0002';
  end if;

  if not exists (
    select 1 from core.breakdown_template
     where id = p_new_template_id and status = 'published' and is_active is true
  ) then
    raise exception 'breakdown_template_not_published' using errcode = '22023';
  end if;

  -- Template nodes present in new template but not matched by code on ship
  select coalesce(jsonb_agg(jsonb_build_object(
    'templateNodeId', tn.id,
    'code', tn.code,
    'name', tn.name,
    'nodeKind', tn.node_kind,
    'spaceType', tn.space_type,
    'equipmentType', tn.equipment_type,
    'parentCode', ptn.code,
    'isMandatory', tn.is_mandatory
  ) order by tn.level, tn.sort_order), '[]'::jsonb)
    into v_added
    from core.breakdown_template_node tn
    left join core.breakdown_template_node ptn on ptn.id = tn.parent_node_id
   where tn.template_id = p_new_template_id
     and tn.is_active is true
     and not exists (
       select 1 from fleet.ship_breakdown_node sbn
        where sbn.ship_breakdown_id = v_bd.id
          and sbn.status = 'active'
          and (sbn.code = tn.code or (sbn.template_node_id is not null and exists (
            select 1 from core.breakdown_template_node old_tn
             where old_tn.id = sbn.template_node_id and old_tn.code = tn.code
          )))
     );

  -- Active template-derived ship nodes whose template code no longer exists in new template
  select coalesce(jsonb_agg(jsonb_build_object(
    'shipNodeId', sbn.id,
    'code', sbn.code,
    'name', sbn.name
  ) order by sbn.depth, sbn.sort_order), '[]'::jsonb)
    into v_removed
    from fleet.ship_breakdown_node sbn
    join core.breakdown_template_node old_tn on old_tn.id = sbn.template_node_id
   where sbn.ship_breakdown_id = v_bd.id
     and sbn.status = 'active'
     and sbn.is_from_template is true
     and not exists (
       select 1 from core.breakdown_template_node tn
        where tn.template_id = p_new_template_id
          and tn.is_active is true
          and tn.code = old_tn.code
     );

  -- Active ship nodes whose template node name or kind changed
  select coalesce(jsonb_agg(jsonb_build_object(
    'shipNodeId', sbn.id,
    'code', sbn.code,
    'currentName', sbn.name,
    'newTemplateNodeId', tn.id,
    'newName', tn.name
  ) order by sbn.depth, sbn.sort_order), '[]'::jsonb)
    into v_changed
    from fleet.ship_breakdown_node sbn
    join core.breakdown_template_node old_tn on old_tn.id = sbn.template_node_id
    join core.breakdown_template_node tn
      on tn.template_id = p_new_template_id
     and tn.is_active is true
     and tn.code = old_tn.code
   where sbn.ship_breakdown_id = v_bd.id
     and sbn.status = 'active'
     and sbn.name <> tn.name
     and sbn.instance_no is null;

  return jsonb_build_object(
    'currentTemplateId', v_bd.template_id,
    'newTemplateId', p_new_template_id,
    'added', v_added,
    'removed', v_removed,
    'changed', v_changed
  );
end;
$$;
revoke all on function private.breakdown_template_diff(uuid, integer) from public;

-- Human-readable path for a ship breakdown node (e.g. "Machinery › Main Engine").
create function private.ship_breakdown_path(p_node_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  with recursive seed as (
    select n.id, n.parent_node_id, n.name, n.ship_id
      from fleet.ship_breakdown_node n
     where n.id = p_node_id
       and (
         (private.caller_role() like 'int_%' or private.caller_role() in ('postgres', 'mms_owner', 'worker'))
         or exists (
           select 1
             from fleet.ship_party sp
            where sp.ship_id = n.ship_id
              and sp.org_id = any (private.my_org_ids())
              and sp.valid @> now()
         )
       )
  ),
  ancestors as (
    select id, parent_node_id, name, 0 as step
      from seed
    union all
    select p.id, p.parent_node_id, p.name, a.step + 1
      from fleet.ship_breakdown_node p
      join ancestors a on p.id = a.parent_node_id
     where a.step < 32
  )
  select string_agg(name, ' › ' order by step desc)
    from ancestors;
$$;

grant execute on function private.ship_breakdown_path(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
revoke execute on function private.ship_breakdown_path(uuid) from public;

-- Phase 4 & ADR-0042: Commit staged continuous survey decisions and fallback checklist credits on report release.
create function private.credit_ship_breakdown_items_for_job(
  p_job_id uuid,
  p_job_report_id uuid default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_credit_date date;
  v_count integer := 0;
  v_rec record;
  v_new_credit_date date;
  v_new_next_due date;
begin
  -- Prefer latest attendance date on the job, falling back to current_date
  select coalesce(max(a.attended_to)::date, current_date)
    into v_credit_date
    from survey.attendance_record a
   where a.job_id = p_job_id;

  -- Step 1 (ADR-0042): Apply explicit staged continuous survey item decisions for this job
  for v_rec in
    select
      jcsi.id as line_id,
      jcsi.action,
      jcsi.credit_method,
      jcsi.examination_date,
      jcsi.ce_overhaul_date,
      jcsi.postpone_to,
      jcsi.postponement_reason,
      jcsi.linked_finding_line_id,
      jcsi.remarks,
      sbsi.id as sbsi_id,
      sbsi.ship_id,
      sbsi.ship_breakdown_node_id,
      sbsi.scheme,
      sbsi.interval_months,
      sbsi.last_credited_date,
      sbsi.next_due_date,
      sbsi.postponed_to,
      sbsi.postponement_count,
      sbn.ship_breakdown_id,
      sbn.code as node_code,
      sbn.name as node_name
      from survey.job_continuous_survey_item jcsi
      join fleet.ship_breakdown_survey_item sbsi
        on sbsi.id = jcsi.ship_breakdown_survey_item_id
       and sbsi.status = 'active'
      join fleet.ship_breakdown_node sbn
        on sbn.id = sbsi.ship_breakdown_node_id
     where jcsi.job_id = p_job_id
       and jcsi.posted_report_id is null
     order by jcsi.created_at, jcsi.id
  loop
    if v_rec.action = 'credit' then
      -- Per Class CMS rules, CE confirmatory credits anchor to the Chief Engineer overhaul date
      v_new_credit_date := case
        when v_rec.credit_method = 'ce_confirmatory'
          then coalesce(v_rec.ce_overhaul_date, v_rec.examination_date, v_credit_date)
        else coalesce(v_rec.examination_date, v_credit_date)
      end;
      v_new_credit_date := greatest(coalesce(v_rec.last_credited_date, v_new_credit_date), v_new_credit_date);
      v_new_next_due := case
        when v_rec.interval_months is not null
          then (v_new_credit_date + make_interval(months => v_rec.interval_months))::date
        else v_rec.next_due_date
      end;

      update fleet.ship_breakdown_survey_item
         set last_credited_date = v_new_credit_date,
             last_credited_job_id = p_job_id,
             last_credit_method = v_rec.credit_method,
             next_due_date = v_new_next_due,
             postponed_to = null,
             postponement_count = 0
       where id = v_rec.sbsi_id;

      insert into fleet.ship_breakdown_event (
        ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type,
        public_summary, internal_note, job_id, old_values, new_values, recorded_by
      ) values (
        v_rec.ship_id, v_rec.ship_breakdown_id, v_rec.ship_breakdown_node_id, 'survey_item_credited',
        format('%s item credited (%s) on %s; next due %s', v_rec.scheme, v_rec.credit_method, v_new_credit_date, coalesce(v_new_next_due::text, 'N/A')),
        v_rec.remarks,
        p_job_id,
        jsonb_build_object(
          'last_credited_date', v_rec.last_credited_date,
          'next_due_date', v_rec.next_due_date,
          'postponed_to', v_rec.postponed_to
        ),
        jsonb_build_object(
          'last_credited_date', v_new_credit_date,
          'next_due_date', v_new_next_due,
          'credit_method', v_rec.credit_method,
          'ce_overhaul_date', v_rec.ce_overhaul_date
        ),
        private.uid()
      );

      v_count := v_count + 1;

    elsif v_rec.action = 'postpone' then
      update fleet.ship_breakdown_survey_item
         set postponed_to = v_rec.postpone_to,
             postponement_count = postponement_count + 1
       where id = v_rec.sbsi_id;

      insert into fleet.ship_breakdown_event (
        ship_id, ship_breakdown_id, ship_breakdown_node_id, event_type,
        public_summary, internal_note, job_id, old_values, new_values, recorded_by
      ) values (
        v_rec.ship_id, v_rec.ship_breakdown_id, v_rec.ship_breakdown_node_id, 'survey_item_postponed',
        format('%s item postponed to %s (%s)', v_rec.scheme, v_rec.postpone_to, v_rec.postponement_reason),
        v_rec.remarks,
        p_job_id,
        jsonb_build_object(
          'postponed_to', v_rec.postponed_to,
          'postponement_count', v_rec.postponement_count
        ),
        jsonb_build_object(
          'postponed_to', v_rec.postpone_to,
          'postponement_count', v_rec.postponement_count + 1,
          'postponement_reason', v_rec.postponement_reason
        ),
        private.uid()
      );

      v_count := v_count + 1;
    end if;

    if p_job_report_id is not null then
      update survey.job_continuous_survey_item
         set posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_rec.line_id;
    end if;
  end loop;

  -- Step 2 (ADR-0040 fallback): Credit active unstaged items whose node has a local checklist entry with credits_breakdown_item = true
  for v_rec in
    select
      sbsi.id,
      sbsi.interval_months,
      coalesce(max(ce.completed_at)::date, v_credit_date) as item_credit_date
      from survey.checklist_entry ce
      join core.checklist_result cr
        on cr.code = ce.result
       and cr.credits_breakdown_item is true
      join fleet.ship_breakdown_survey_item sbsi
        on sbsi.ship_breakdown_node_id = ce.ship_breakdown_node_id
       and sbsi.status = 'active'
      left join survey.survey_line sl on sl.id = ce.survey_line_id
     where ce.job_id = p_job_id
       and ce.is_applicable is true
       and ce.ship_breakdown_node_id is not null
       and ce.carried_from_job_id is null
       and (sl.survey_catalog_id is null or sl.survey_catalog_id = sbsi.survey_catalog_id)
       and not exists (
         select 1 from survey.job_continuous_survey_item jcsi
          where jcsi.job_id = p_job_id
            and jcsi.ship_breakdown_survey_item_id = sbsi.id
       )
     group by sbsi.id, sbsi.interval_months
  loop
    update fleet.ship_breakdown_survey_item
       set last_credited_date = greatest(coalesce(last_credited_date, v_rec.item_credit_date), v_rec.item_credit_date),
           last_credited_job_id = p_job_id,
           last_credit_method = 'checklist_auto',
           next_due_date = case
             when v_rec.interval_months is not null
               then (greatest(coalesce(last_credited_date, v_rec.item_credit_date), v_rec.item_credit_date) + make_interval(months => v_rec.interval_months))::date
             else next_due_date
           end,
           postponed_to = null,
           postponement_count = 0
     where id = v_rec.id
       and last_credited_job_id is distinct from p_job_id
       and (last_credited_date is null or v_rec.item_credit_date >= last_credited_date);
    if found then
      v_count := v_count + 1;
    end if;
  end loop;

  return v_count;
end;
$$;
revoke all on function private.credit_ship_breakdown_items_for_job(uuid, uuid) from public;

-- Phase 5: Non-blocking ESP advisories for ballast spaces with poor/uncoated coating or substantial corrosion.
create function private.ship_esp_advisories(p_ship_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_advisories jsonb := '[]'::jsonb;
  v_rec record;
begin
  if not (
    (private.caller_role() like 'int_%' or private.caller_role() in ('postgres', 'mms_owner', 'worker'))
    or exists (
      select 1
        from fleet.ship_party sp
       where sp.ship_id = p_ship_id
         and sp.org_id = any (private.my_org_ids())
         and sp.valid @> now()
    )
  ) then
    return '[]'::jsonb;
  end if;

  for v_rec in
    with latest as (
      select distinct on (c.ship_breakdown_node_id)
        c.ship_breakdown_node_id,
        c.assessed_date,
        c.coating_condition,
        c.coating_type,
        c.corrosion_level
      from fleet.ship_breakdown_condition c
      where c.ship_id = p_ship_id
      order by c.ship_breakdown_node_id, c.assessed_date desc, c.created_at desc
    )
    select
      n.id as node_id,
      n.code,
      n.name,
      st.is_ballast,
      st.esp_relevant,
      l.assessed_date,
      l.coating_condition,
      l.coating_type,
      l.corrosion_level
    from fleet.ship_breakdown_node n
    join core.space_type st on st.code = n.space_type
    join latest l on l.ship_breakdown_node_id = n.id
    where n.ship_id = p_ship_id
      and n.status = 'active'
      and st.esp_relevant is true
      and (
        (st.is_ballast is true and (
          l.coating_condition in ('poor', 'not_coated')
          or l.coating_type in ('soft', 'semi_hard', 'none')
        ))
        or l.corrosion_level in ('substantial', 'excessive')
      )
    order by n.code
  loop
    v_advisories := v_advisories || jsonb_build_array(jsonb_build_object(
      'kind', 'esp_annual_examination_candidate',
      'nodeId', v_rec.node_id,
      'code', v_rec.code,
      'name', v_rec.name,
      'assessedDate', v_rec.assessed_date,
      'coatingCondition', v_rec.coating_condition,
      'corrosionLevel', v_rec.corrosion_level,
      'message', format(
        'ESP Advisory: %s (%s) has coating=%s, corrosion=%s (assessed %s) — consider annual internal examination.',
        v_rec.name,
        v_rec.code,
        coalesce(v_rec.coating_condition, 'n/a'),
        coalesce(v_rec.corrosion_level, 'n/a'),
        v_rec.assessed_date
      )
    ));
  end loop;

  return v_advisories;
end;
$$;

grant execute on function private.ship_esp_advisories(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;
revoke execute on function private.ship_esp_advisories(uuid) from public;

revoke all on function private.breakdown_event_append_only() from public;
revoke all on function private.breakdown_template_immutable() from public;
revoke all on function private.breakdown_template_node_tree_check() from public;
revoke all on function private.ship_breakdown_node_tree_check() from public;

-- ----- source: db/src/private/46_ship_condition_evaluator.sql -----

-- ============================================================================
-- Unified Ship Applicability Condition Engine
-- Shared by:
--   1. Certificate Applicability (ADR-0046, core.certificate_type_applicability_condition)
--   2. Retroactive Requirements  (ADR-0043, core.retroactive_requirement_condition)
--   3. Checklist Sections        (ADR-0040, core.checklist_section_condition)
--   4. Checklist Items           (ADR-0040, core.checklist_item_condition)
--   5. Class Admission Standing  (core.class_admission_standing_rule_condition)
--
-- Canonical 32-type condition catalog + Kleene 3-valued predicate evaluator
-- (state in 'TRUE', 'FALSE', 'UNKNOWN'; missing_field populated on 'UNKNOWN').
-- ============================================================================

create function private.validate_condition_definition(
  p_condition_type text,
  p_condition_operator text,
  p_condition_value text
)
returns void
language plpgsql
immutable
set search_path = ''
as $$
declare
  p_ship fleet.ship;
  v_type text := lower(btrim(coalesce(p_condition_type, '')));
  v_op text := lower(coalesce(nullif(btrim(p_condition_operator), ''), 'eq'));
  v_val text := btrim(coalesce(p_condition_value, ''));
  v_num numeric;
  v_dt date;
begin
  if v_type not in (
    -- Vessel identity & flag
    'vessel_type_iacs', 'vessel_type_mms', 'flag_code',
    -- Dimensions & tonnage
    'gt_gte', 'gt_lt', 'dwt_gte', 'dwt_lt',
    'length_gte', 'length_lt', 'length_oa_gte', 'length_oa_lt',
    -- Dates & age
    'keel_laid_on_or_after', 'keel_laid_before',
    'contract_date_on_or_after', 'contract_date_before',
    'build_date_on_or_after', 'build_date_before',
    'ship_age_gte', 'ship_age_lt',
    -- Class, certificates & breakdown
    'certificate_code', 'notation_code', 'space_type', 'equipment_type',
    -- Statutory / operational particulars
    'is_international_voyage', 'is_commercial', 'is_inland_waterway',
    'max_passengers_gt', 'max_passengers_lte', 'certified_persons_gt',
    'has_ballast_water_tanks', 'is_self_propelled', 'propulsion_power_kw_gt'
  ) then
    raise exception 'invalid_condition_type: %', v_type using errcode = '22023';
  end if;

  if v_op not in ('eq', 'neq', 'in', 'not_in') then
    raise exception 'invalid_condition_operator: %', v_op using errcode = '22023';
  end if;

  if v_val = '' then
    raise exception 'condition_value_required' using errcode = '22023';
  end if;

  if v_type in (
    'gt_gte', 'gt_lt', 'dwt_gte', 'dwt_lt',
    'length_gte', 'length_lt', 'length_oa_gte', 'length_oa_lt',
    'ship_age_gte', 'ship_age_lt',
    'max_passengers_gt', 'max_passengers_lte',
    'certified_persons_gt', 'propulsion_power_kw_gt'
  ) then
    begin
      v_num := v_val::numeric;
    exception when others then
      raise exception 'invalid_condition_numeric_value: % requires a numeric threshold', v_type using errcode = '22023';
    end;
    if v_num < 0 then
      raise exception 'invalid_condition_numeric_value: threshold must be non-negative' using errcode = '22023';
    end if;
  elsif v_type in (
    'keel_laid_on_or_after', 'keel_laid_before',
    'contract_date_on_or_after', 'contract_date_before',
    'build_date_on_or_after', 'build_date_before'
  ) then
    begin
      v_dt := v_val::date;
    exception when others then
      raise exception 'invalid_condition_date_value: % requires a YYYY-MM-DD date', v_type using errcode = '22023';
    end;
  elsif v_type in (
    'is_international_voyage', 'is_commercial', 'is_inland_waterway', 'has_ballast_water_tanks', 'is_self_propelled'
  ) then
    if lower(v_val) not in ('true', 'false') then
      raise exception 'invalid_condition_boolean_value: % requires true or false', v_type using errcode = '22023';
    end if;
  end if;
end;
$$;

revoke all on function private.validate_condition_definition(text, text, text) from public;

create function private.evaluate_ship_condition(
  p_ship_id uuid,
  p_condition_type text,
  p_condition_operator text,
  p_condition_value text,
  p_effective_date date default current_date,
  p_target_flag_code text default null
)
returns table (
  state text,
  missing_field text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  p_ship fleet.ship;
  v_type text := lower(btrim(coalesce(p_condition_type, '')));
  v_op text := lower(coalesce(nullif(btrim(p_condition_operator), ''), 'eq'));
  v_raw text := btrim(coalesce(p_condition_value, ''));
  v_vals text[];
  v_eff_flag text;
  v_eff_len numeric;
  v_eff_build_date date;
  v_ship_age numeric;
  v_bool boolean;
  v_match boolean;
begin
  select * into p_ship from fleet.ship where id = p_ship_id;
  if not found then
    return query select 'UNKNOWN'::text, 'ship'::text;
    return;
  end if;

  v_vals := array(
    select upper(btrim(x))
      from unnest(string_to_array(v_raw, ',')) as x
     where btrim(x) <> ''
  );

  v_eff_flag := upper(nullif(btrim(coalesce(p_target_flag_code, p_ship.flag_code, '')), ''));
  v_eff_len := coalesce(p_ship.length, p_ship.length_bp, p_ship.length_oa);
  v_eff_build_date := coalesce(
    p_ship.build_date,
    case when p_ship.build_year is not null then make_date(p_ship.build_year, 1, 1) end
  );
  v_ship_age := case
    when v_eff_build_date is not null
      then greatest(0, extract(year from age(coalesce(p_effective_date, current_date), v_eff_build_date))::numeric)
  end;

  case v_type
    -- 1. Vessel identity & flag (multi-type aware: primary + additional ship types)
    when 'vessel_type_iacs' then
      if coalesce(array_length(private.ship_all_types_iacs(p_ship.id), 1), 0) = 0 then
        return query select 'UNKNOWN'::text, 'type_iacs'::text;
        return;
      end if;
      v_match := private.ship_all_types_iacs(p_ship.id) && v_vals;
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'vessel_type_mms' then
      if coalesce(array_length(private.ship_all_types_mms(p_ship.id), 1), 0) = 0 then
        return query select 'UNKNOWN'::text, 'type_mms'::text;
        return;
      end if;
      v_match := private.ship_all_types_mms(p_ship.id) && v_vals;
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'flag_code' then
      if v_eff_flag is null then
        return query select 'UNKNOWN'::text, 'flag_code'::text;
        return;
      end if;
      v_match := v_eff_flag = any (v_vals);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    -- 2. Dimensions & tonnage
    when 'gt_gte' then
      if p_ship.gross_tonnage is null then
        return query select 'UNKNOWN'::text, 'gross_tonnage'::text;
        return;
      end if;
      return query select case when p_ship.gross_tonnage >= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'gt_lt' then
      if p_ship.gross_tonnage is null then
        return query select 'UNKNOWN'::text, 'gross_tonnage'::text;
        return;
      end if;
      return query select case when p_ship.gross_tonnage < v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'dwt_gte' then
      if p_ship.deadweight is null then
        return query select 'UNKNOWN'::text, 'deadweight'::text;
        return;
      end if;
      return query select case when p_ship.deadweight >= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'dwt_lt' then
      if p_ship.deadweight is null then
        return query select 'UNKNOWN'::text, 'deadweight'::text;
        return;
      end if;
      return query select case when p_ship.deadweight < v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'length_gte' then
      if v_eff_len is null then
        return query select 'UNKNOWN'::text, 'length'::text;
        return;
      end if;
      return query select case when v_eff_len >= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'length_lt' then
      if v_eff_len is null then
        return query select 'UNKNOWN'::text, 'length'::text;
        return;
      end if;
      return query select case when v_eff_len < v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'length_oa_gte' then
      if p_ship.length_oa is null then
        return query select 'UNKNOWN'::text, 'length_oa'::text;
        return;
      end if;
      return query select case when p_ship.length_oa >= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'length_oa_lt' then
      if p_ship.length_oa is null then
        return query select 'UNKNOWN'::text, 'length_oa'::text;
        return;
      end if;
      return query select case when p_ship.length_oa < v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    -- 3. Dates & age
    when 'keel_laid_on_or_after' then
      if p_ship.keel_laid_date is null then
        return query select 'UNKNOWN'::text, 'keel_laid_date'::text;
        return;
      end if;
      return query select case when p_ship.keel_laid_date >= v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'keel_laid_before' then
      if p_ship.keel_laid_date is null then
        return query select 'UNKNOWN'::text, 'keel_laid_date'::text;
        return;
      end if;
      return query select case when p_ship.keel_laid_date < v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'contract_date_on_or_after' then
      if p_ship.contract_date is null then
        return query select 'UNKNOWN'::text, 'contract_date'::text;
        return;
      end if;
      return query select case when p_ship.contract_date >= v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'contract_date_before' then
      if p_ship.contract_date is null then
        return query select 'UNKNOWN'::text, 'contract_date'::text;
        return;
      end if;
      return query select case when p_ship.contract_date < v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'build_date_on_or_after' then
      if p_ship.build_date is null then
        return query select 'UNKNOWN'::text, 'build_date'::text;
        return;
      end if;
      return query select case when p_ship.build_date >= v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'build_date_before' then
      if p_ship.build_date is null then
        return query select 'UNKNOWN'::text, 'build_date'::text;
        return;
      end if;
      return query select case when p_ship.build_date < v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'ship_age_gte' then
      if v_ship_age is null then
        return query select 'UNKNOWN'::text, 'build_date'::text;
        return;
      end if;
      return query select case when v_ship_age >= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'ship_age_lt' then
      if v_ship_age is null then
        return query select 'UNKNOWN'::text, 'build_date'::text;
        return;
      end if;
      return query select case when v_ship_age < v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    -- 4. Class, certificates & ship breakdown
    when 'certificate_code' then
      v_match := exists (
        select 1
          from fleet.certificate fc
         where fc.ship_id = p_ship.id
           and fc.is_active = true
           and fc.superseded_by_id is null
           and fc.status = 'V'
           and upper(fc.cert_code) = any (v_vals)
      );
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'notation_code' then
      v_match := exists (
        select 1
          from fleet.ship_class_notation scn
          join core.class_notation cn on cn.id = scn.notation_id
         where scn.ship_id = p_ship.id
           and scn.status = 'active'
           and scn.is_current is true
           and upper(cn.notation_code) = any (v_vals)
      );
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'space_type' then
      v_match := exists (
        select 1
          from fleet.ship_breakdown_node sbn
         where sbn.ship_id = p_ship.id
           and sbn.status = 'active'
           and upper(coalesce(sbn.space_type, '')) = any (v_vals)
      );
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'equipment_type' then
      v_match := exists (
        select 1
          from fleet.ship_breakdown_node sbn
         where sbn.ship_id = p_ship.id
           and sbn.status = 'active'
           and upper(coalesce(sbn.equipment_type, '')) = any (v_vals)
      );
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    -- 5. Statutory / operational particulars
    when 'is_international_voyage' then
      if p_ship.is_international_voyage is null then
        return query select 'UNKNOWN'::text, 'is_international_voyage'::text;
        return;
      end if;
      v_bool := v_raw::boolean;
      v_match := (p_ship.is_international_voyage = v_bool);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'is_commercial' then
      if p_ship.is_commercial is null then
        return query select 'UNKNOWN'::text, 'is_commercial'::text;
        return;
      end if;
      v_bool := v_raw::boolean;
      v_match := (p_ship.is_commercial = v_bool);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'is_inland_waterway' then
      if p_ship.is_inland_waterway is null then
        return query select 'UNKNOWN'::text, 'is_inland_waterway'::text;
        return;
      end if;
      v_bool := v_raw::boolean;
      v_match := (p_ship.is_inland_waterway = v_bool);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'max_passengers_gt' then
      if p_ship.max_passengers is null then
        return query select 'UNKNOWN'::text, 'max_passengers'::text;
        return;
      end if;
      return query select case when p_ship.max_passengers > v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'max_passengers_lte' then
      if p_ship.max_passengers is null then
        return query select 'UNKNOWN'::text, 'max_passengers'::text;
        return;
      end if;
      return query select case when p_ship.max_passengers <= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'certified_persons_gt' then
      if p_ship.certified_persons_count is null then
        return query select 'UNKNOWN'::text, 'certified_persons_count'::text;
        return;
      end if;
      return query select case when p_ship.certified_persons_count > v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'has_ballast_water_tanks' then
      if p_ship.has_ballast_water_tanks is null then
        return query select 'UNKNOWN'::text, 'has_ballast_water_tanks'::text;
        return;
      end if;
      v_bool := v_raw::boolean;
      v_match := (p_ship.has_ballast_water_tanks = v_bool);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'is_self_propelled' then
      if p_ship.is_self_propelled is null then
        return query select 'UNKNOWN'::text, 'is_self_propelled'::text;
        return;
      end if;
      v_bool := v_raw::boolean;
      v_match := (p_ship.is_self_propelled = v_bool);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'propulsion_power_kw_gt' then
      if p_ship.propulsion_power_kw is null then
        return query select 'UNKNOWN'::text, 'propulsion_power_kw'::text;
        return;
      end if;
      return query select case when p_ship.propulsion_power_kw > v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    else
      return query select 'UNKNOWN'::text, null::text;
  end case;
end;
$$;

revoke all on function private.evaluate_ship_condition(uuid, text, text, text, date, text) from public;

-- ----- source: db/src/private/47a_job_reports_core.sql -----

-- C-5 & D-3: Single source of truth for renewal expiry calculation and instrument-specific legal basis citation.
create function private.renewal_new_expiry(
  p_done_date date,
  p_cycle_expiry_date date,
  p_dispensation_i_14_g boolean default false,
  p_obligation_kind text default 'renewal',
  p_certificate_type_code text default null
)
returns table (
  new_expiry date,
  legal_basis text
)
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_code text := upper(coalesce(p_certificate_type_code, ''));
  v_is_ism boolean := p_obligation_kind = 'audit_renewal' and (v_code in ('SMC', 'DOC') or v_code like 'ISM%');
  v_is_isps boolean := p_obligation_kind = 'audit_renewal' and (v_code in ('ISSC') or v_code like 'ISPS%');
  v_is_mlc boolean := p_obligation_kind = 'audit_renewal' and (v_code in ('MLC', 'DMLC') or v_code like 'MLC%');
  v_case text;
begin
  if p_done_date < (p_cycle_expiry_date - interval '3 months')::date then
    new_expiry := (p_done_date + interval '5 years')::date;
    v_case := 'early';
  elsif p_done_date <= p_cycle_expiry_date then
    new_expiry := (p_cycle_expiry_date + interval '5 years')::date;
    v_case := 'within_window';
  elsif coalesce(p_dispensation_i_14_g, false) is true then
    new_expiry := (p_done_date + interval '5 years')::date;
    v_case := 'dispensation';
  else
    new_expiry := (p_cycle_expiry_date + interval '5 years')::date;
    v_case := 'after_expiry';
  end if;

  if v_is_ism then
    legal_basis := case v_case
      when 'early' then 'ISM Code Part B 13.11 (early renewal)'
      when 'within_window' then 'ISM Code Part B 13.10'
      when 'dispensation' then 'ISM Code Part B 13.13 (dispensation)'
      else 'ISM Code Part B 13.11'
    end;
  elsif v_is_isps then
    legal_basis := case v_case
      when 'early' then 'ISPS Code Part A/19.3.2.2'
      when 'within_window' then 'ISPS Code Part A/19.3.2.1'
      when 'dispensation' then 'ISPS Code Part A/19.3.6 (dispensation)'
      else 'ISPS Code Part A/19.3.2.2'
    end;
  elsif v_is_mlc then
    legal_basis := case v_case
      when 'early' then 'MLC, 2006 Standard A5.1.3(3)(b)'
      when 'within_window' then 'MLC, 2006 Standard A5.1.3(3)(a)'
      when 'dispensation' then 'MLC, 2006 Standard A5.1.3(4) (dispensation)'
      else 'MLC, 2006 Standard A5.1.3(3)(b)'
    end;
  else
    legal_basis := case v_case
      when 'early' then 'SOLAS I/14(b)(iii)'
      when 'within_window' then 'SOLAS I/14(b)(i)'
      when 'dispensation' then 'SOLAS I/14(g)'
      else 'SOLAS I/14(b)(ii)'
    end;
  end if;

  return next;
end;
$$;

revoke all on function private.renewal_new_expiry(date, date, boolean, text, text) from public;

-- ADR-0039: Survey Job Reporting Workflow — Private Helpers, Completeness Checks,
-- Content Hashing/Snapshotting, and Atomic Release Posting.

create function private.can_read_job(p_job_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_office uuid;
  v_handling uuid;
  v_offices uuid[];
begin
  select j.office_unit_id, j.handling_unit_id
    into v_office, v_handling
    from survey.job j
   where j.id = p_job_id;

  if not found then
    return false;
  end if;

  v_offices := private.my_handling_offices();
  return v_office = any (v_offices)
      or (v_handling is not null and v_handling = any (v_offices));
end;
$$;

create function private.job_review_append_only()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'job_review_append_only' using errcode = '42501';
end;
$$;

create function private.job_report_event_append_only()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'job_report_event_append_only' using errcode = '42501';
end;
$$;

create function private.resolve_report_workflow_type(p_job_id uuid)
returns varchar
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_has_statutory boolean := false;
  v_has_periodical boolean := false;
  v_line_count integer := 0;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.report_workflow_type_code is not null then
    return v_job.report_workflow_type_code;
  end if;

  if v_job.job_type = 'audit' then
    return 'audit';
  elsif v_job.job_type = 'newbuilding' then
    return 'newbuilding_progress';
  elsif v_job.job_type = 'mc_testing' then
    return 'mc_testing';
  elsif v_job.job_type = 'manual_support' then
    return null;
  end if;

  select
    count(*)::int,
    coalesce(bool_or(coalesce(sac.is_statutory, false)), false),
    coalesce(bool_or(coalesce(sac.is_periodical, false)), false)
  into v_line_count, v_has_statutory, v_has_periodical
  from survey.survey_line sl
  left join core.survey_audit_catalog sac on sac.id = sl.survey_catalog_id
  where sl.job_id = p_job_id;

  if v_has_statutory then
    return 'statutory';
  elsif v_has_periodical or v_line_count > 0 then
    return 'class_periodical';
  else
    return 'occasional_damage';
  end if;
end;
$$;

create function private.assert_report_editable(p_job_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_report survey.job_report;
  v_uid uuid := private.uid();
  v_role text := private.active_role();
  v_is_participant boolean := false;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.job_type = 'manual_support' then
    raise exception 'report_not_applicable_for_manual_support' using errcode = '22023';
  end if;

  select * into v_report
    from survey.job_report
   where job_id = p_job_id
     and status in ('draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved')
   limit 1;

  if not found then
    raise exception 'report_not_editable: no open draft report revision' using errcode = '22023';
  end if;

  if v_report.status <> 'draft' then
    raise exception 'report_not_editable: report is frozen in status %', v_report.status using errcode = '22023';
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = v_uid
       and jp.is_monitor is false
  ) into v_is_participant;

  if v_uid is null then
    raise exception 'insufficient_privilege: authenticated user required' using errcode = '42501';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_uid is distinct from v_job.lead_user_id
     and not v_is_participant
     and v_role not in ('int_manager') then
    raise exception 'insufficient_privilege: only lead, participant, or manager may edit draft report' using errcode = '42501';
  end if;

  return v_report.id;
end;
$$;

-- Stage-1 / Stage-2 split guard: allows editing post-onboard reporting items in 'draft' or 'onboard_approved'
-- while onboard-committed items remain locked via private.assert_report_editable (draft-only).
create function private.assert_report_reporting_editable(p_job_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_report survey.job_report;
  v_uid uuid := private.uid();
  v_role text := private.active_role();
  v_is_participant boolean := false;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.job_type = 'manual_support' then
    raise exception 'report_not_applicable_for_manual_support' using errcode = '22023';
  end if;

  select * into v_report
    from survey.job_report
   where job_id = p_job_id
     and status in ('draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved')
   limit 1;

  if not found then
    raise exception 'report_not_editable: no open report revision' using errcode = '22023';
  end if;

  if v_report.status not in ('draft', 'onboard_approved') then
    raise exception 'report_not_editable: report is frozen in status %', v_report.status using errcode = '22023';
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = v_uid
       and jp.is_monitor is false
  ) into v_is_participant;

  if v_uid is null then
    raise exception 'insufficient_privilege: authenticated user required' using errcode = '42501';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_uid is distinct from v_job.lead_user_id
     and not v_is_participant
     and v_role not in ('int_manager') then
    raise exception 'insufficient_privilege: only lead, participant, or manager may edit report' using errcode = '42501';
  end if;

  return v_report.id;
end;
$$;

-- F20: Checklist attestation guard — only lead or attending non-monitor participants may record results, measurements, or evidence.
create function private.assert_checklist_editable(
  p_job_id uuid,
  p_completion_stage text default 'before_approval'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_report survey.job_report;
  v_uid uuid := private.uid();
  v_is_participant boolean := false;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.job_type = 'manual_support' then
    raise exception 'report_not_applicable_for_manual_support' using errcode = '22023';
  end if;

  select * into v_report
    from survey.job_report
   where job_id = p_job_id
     and status in ('draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved')
   limit 1;

  if not found then
    raise exception 'report_not_editable: no open draft report revision' using errcode = '22023';
  end if;

  if coalesce(p_completion_stage, 'before_approval') = 'after_approval' then
    if v_report.status not in ('draft', 'onboard_approved') then
      raise exception 'report_not_editable: post-onboard checklist items are locked in status %', v_report.status using errcode = '22023';
    end if;
  else
    if v_report.status <> 'draft' then
      raise exception 'report_not_editable: report is frozen in status %', v_report.status using errcode = '22023';
    end if;
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = v_uid
       and jp.is_monitor is false
  ) into v_is_participant;

  if v_uid is null then
    raise exception 'insufficient_privilege: authenticated user required' using errcode = '42501';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_uid is distinct from v_job.lead_user_id
     and not v_is_participant then
    raise exception 'insufficient_privilege: only attending lead or non-monitor participant may record checklist results'
      using errcode = '42501';
  end if;

  return v_report.id;
end;
$$;

create function private.assert_job_scope_editable(p_job_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_has_any_report boolean := false;
  v_report survey.job_report;
  v_uid uuid := private.uid();
  v_role text := private.active_role();
  v_is_participant boolean := false;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.job_type = 'manual_support' then
    raise exception 'report_not_applicable_for_manual_support' using errcode = '22023';
  end if;

  if v_job.job_status in ('approved', 'completed', 'cancelled') then
    raise exception 'job_scope_locked: job is in % status', v_job.job_status using errcode = '22023';
  end if;

  select exists (
    select 1 from survey.job_report where job_id = p_job_id
  ) into v_has_any_report;

  if v_has_any_report then
    select * into v_report
      from survey.job_report
     where job_id = p_job_id
       and status in ('draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved')
     limit 1;

    if not found then
      raise exception 'report_not_editable: no open draft report revision' using errcode = '22023';
    end if;

    if v_report.status <> 'draft' then
      raise exception 'report_not_editable: report is frozen in status %', v_report.status using errcode = '22023';
    end if;
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = v_uid
       and jp.is_monitor is false
  ) into v_is_participant;

  if v_uid is null then
    raise exception 'insufficient_privilege: authenticated user required' using errcode = '42501';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_uid is distinct from v_job.lead_user_id
     and not v_is_participant
     and v_role not in ('int_manager', 'int_coordinator') then
    raise exception 'insufficient_privilege: only lead, participant, coordinator, or manager may edit job survey scope' using errcode = '42501';
  end if;

  return v_job.org_id;
end;
$$;

create function private.report_content_hash(
  p_job_id uuid,
  p_include_after_approval boolean default true
)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_canonical jsonb;
begin
  v_canonical := jsonb_build_object(
    'survey_lines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sl.id,
        'survey_audit_id', sl.survey_audit_id,
        'survey_catalog_id', sl.survey_catalog_id,
        'description', sl.description,
        'execution_status', sl.execution_status,
        'due_date', sl.due_date,
        'postponement_date', sl.postponement_date,
        'window_from', sl.window_from,
        'window_to', sl.window_to,
        'completed_date', sl.completed_date,
        'advance_mode', sl.advance_mode,
        'credit_periodical', sl.credit_periodical,
        'is_advance_survey', sl.is_advance_survey,
        'amended_anniversary_date', sl.amended_anniversary_date,
        'advance_reason', sl.advance_reason,
        'dispensation_i_14_g', sl.dispensation_i_14_g
      ) order by sl.id)
      from survey.survey_line sl
      where sl.job_id = p_job_id
    ), '[]'::jsonb),
    'checklist_entries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ce.id,
        'survey_line_id', ce.survey_line_id,
        'job_checklist_id', ce.job_checklist_id,
        'item_id', ce.item_id,
        'is_ad_hoc', ce.is_ad_hoc,
        'section_code', ce.section_code,
        'item_code', ce.item_code,
        'item_content', ce.item_content,
        'reg_reference', ce.reg_reference,
        'is_mandatory', ce.is_mandatory,
        'completion_stage', ce.completion_stage,
        'is_applicable', ce.is_applicable,
        'applicable_reason', ce.applicable_reason,
        'ship_breakdown_node_id', ce.ship_breakdown_node_id,
        'result', ce.result,
        'result_outcome', ce.result_outcome,
        'remark', ce.remark,
        'not_applicable_reason', ce.not_applicable_reason,
        'finding_line_id', ce.finding_line_id,
        'metadata', ce.metadata,
        'particulars', coalesce((
          select jsonb_agg(jsonb_build_object(
            'attr_key', cep.attr_key,
            'attr_title', cep.attr_title,
            'unit', cep.unit,
            'attr_result', cep.attr_result,
            'ship_breakdown_node_id', cep.ship_breakdown_node_id
          ) order by cep.sort_order, cep.id)
          from survey.checklist_entry_particular cep
          where cep.checklist_entry_id = ce.id
        ), '[]'::jsonb),
        'evidence_doc_ids', coalesce((
          select jsonb_agg(ev.document_id order by ev.sort_order, ev.id)
          from survey.checklist_entry_evidence ev
          where ev.checklist_entry_id = ce.id
        ), '[]'::jsonb)
      ) order by ce.id)
      from survey.checklist_entry ce
      where ce.job_id = p_job_id
        and (p_include_after_approval is true or ce.completion_stage = 'before_approval')
    ), '[]'::jsonb),
    'finding_lines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', fl.id,
        'finding_comment_id', fl.finding_comment_id,
        'finding_type', fl.finding_type,
        'is_private', fl.is_private,
        'due_date', fl.due_date,
        'status', fl.status,
        'postponed_due_date', fl.postponed_due_date,
        'subject', fl.subject,
        'body', fl.body,
        'regulatory_reference', fl.regulatory_reference,
        'severity', fl.severity,
        'ship_breakdown_node_id', fl.ship_breakdown_node_id,
        'issued_onboard_at', fl.issued_onboard_at
      ) order by fl.id)
      from survey.finding_line fl
      where fl.job_id = p_job_id
    ), '[]'::jsonb),
    'certificate_lines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', cl.id,
        'certificate_no', cl.certificate_no,
        'ref_certificate_id', cl.ref_certificate_id,
        'action_code', cl.action_code,
        'cert_code', cl.cert_code,
        'validity_type', cl.validity_type,
        'category', cl.category,
        'internal_category', cl.internal_category,
        'description', cl.description,
        'expiry_date', cl.expiry_date,
        'extended_date', cl.extended_date,
        'issued_onboard_at', cl.issued_onboard_at,
        'issuing_society_code', cl.issuing_society_code,
        'flag_code_at_issuance', cl.flag_code_at_issuance,
        'line_status', cl.line_status,
        'supersedes_line_id', cl.supersedes_line_id
      ) order by cl.id)
      from survey.certificate_line cl
      where cl.job_id = p_job_id
    ), '[]'::jsonb)
  );

  return encode(sha256(convert_to(v_canonical::text, 'UTF8')), 'hex');
end;
$$;

-- ADR-0041: Validate HSSC/Class endorsement slot against certificate profile, ledger, and sibling staged lines
create function private.certificate_endorsement_slot_error(
  p_job_id uuid,
  p_certificate_line_id uuid,
  p_ref_certificate_id uuid,
  p_action_code text,
  p_endorsement_kind text,
  p_anniversary_index smallint
)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_cert fleet.certificate;
  v_profile text;
  v_kind text := nullif(lower(btrim(p_endorsement_kind)), '');
  v_alt_kind text;
  v_exclude_id uuid := coalesce(p_certificate_line_id, '00000000-0000-0000-0000-000000000000'::uuid);
  v_slot_taken boolean := false;
  v_alt_taken boolean := false;
  v_y2_is_annual boolean := false;
  v_y3_is_annual boolean := false;
begin
  if p_action_code <> 'EN' or p_ref_certificate_id is null then
    return null;
  end if;

  select c.* into v_cert from fleet.certificate c where c.id = p_ref_certificate_id;
  if not found then
    return 'certificate_not_found';
  end if;

  select coalesce(ct.endorsement_profile, 'none')
    into v_profile
    from core.certificate_type ct
   where ct.code = v_cert.cert_code;
  v_profile := coalesce(v_profile, 'none');

  if v_kind = 'bottom' then
    if v_cert.validity_type <> 'F' then
      return 'endorsement_requires_full_term';
    end if;
    return null;
  end if;

  if v_cert.validity_type <> 'F' then
    return 'endorsement_requires_full_term';
  end if;

  if v_profile = 'none' then
    return 'certificate_type_not_endorsable';
  end if;

  if v_kind is null then
    return 'endorsement_kind_required';
  end if;

  if v_profile = 'annual_3_intermediate_1' then
    if v_kind not in ('annual', 'intermediate') then
      return 'endorsement_kind_invalid_for_profile';
    end if;
    if p_anniversary_index is null or p_anniversary_index not between 1 and 4 then
      return 'endorsement_anniversary_required';
    end if;
    if v_kind = 'intermediate' and p_anniversary_index not in (2, 3) then
      return 'endorsement_intermediate_window_invalid';
    end if;
  elsif v_profile = 'annual_3_periodical_1' then
    if v_kind not in ('annual', 'periodical') then
      return 'endorsement_kind_invalid_for_profile';
    end if;
    if p_anniversary_index is null or p_anniversary_index not between 1 and 4 then
      return 'endorsement_anniversary_required';
    end if;
    if v_kind = 'periodical' and p_anniversary_index not in (2, 3) then
      return 'endorsement_periodical_window_invalid';
    end if;
  elsif v_profile = 'annual_4' then
    if v_kind <> 'annual' then
      return 'endorsement_kind_invalid_for_profile';
    end if;
    if p_anniversary_index is null or p_anniversary_index not between 1 and 4 then
      return 'endorsement_anniversary_required';
    end if;
  elsif v_profile = 'periodical_4' then
    if v_kind <> 'periodical' then
      return 'endorsement_kind_invalid_for_profile';
    end if;
    if p_anniversary_index is null or p_anniversary_index not between 1 and 4 then
      return 'endorsement_anniversary_required';
    end if;
  elsif v_profile = 'intermediate_1' then
    if v_kind <> 'intermediate' then
      return 'endorsement_kind_invalid_for_profile';
    end if;
    if p_anniversary_index is not null then
      return 'endorsement_anniversary_not_applicable';
    end if;
  end if;

  -- Check existing ledger + other unposted active staged lines on this job
  if v_profile = 'intermediate_1' then
    select exists (
      select 1 from fleet.certificate_endorsement ce
       where ce.certificate_id = p_ref_certificate_id
         and ce.endorsement_kind = 'intermediate'
      union all
      select 1 from survey.certificate_line cl
       where cl.job_id = p_job_id
         and cl.id <> v_exclude_id
         and cl.ref_certificate_id = p_ref_certificate_id
         and cl.line_status = 'active'
         and cl.posted_report_id is null
         and cl.action_code = 'EN'
         and cl.endorsement_kind = 'intermediate'
    ) into v_slot_taken;
    if v_slot_taken then
      return 'endorsement_slot_already_filled';
    end if;
    return null;
  end if;

  select exists (
    select 1 from fleet.certificate_endorsement ce
     where ce.certificate_id = p_ref_certificate_id
       and ce.endorsement_kind in ('annual', 'intermediate', 'periodical')
       and ce.anniversary_index = p_anniversary_index
    union all
    select 1 from survey.certificate_line cl
     where cl.job_id = p_job_id
       and cl.id <> v_exclude_id
       and cl.ref_certificate_id = p_ref_certificate_id
       and cl.line_status = 'active'
       and cl.posted_report_id is null
       and cl.action_code = 'EN'
       and cl.endorsement_kind in ('annual', 'intermediate', 'periodical')
       and cl.anniversary_index = p_anniversary_index
  ) into v_slot_taken;

  if v_slot_taken then
    return 'endorsement_slot_already_filled';
  end if;

  if v_profile in ('annual_3_intermediate_1', 'annual_3_periodical_1') then
    v_alt_kind := case when v_profile = 'annual_3_intermediate_1' then 'intermediate' else 'periodical' end;

    select exists (
      select 1 from fleet.certificate_endorsement ce
       where ce.certificate_id = p_ref_certificate_id
         and ce.endorsement_kind = v_alt_kind
      union all
      select 1 from survey.certificate_line cl
       where cl.job_id = p_job_id
         and cl.id <> v_exclude_id
         and cl.ref_certificate_id = p_ref_certificate_id
         and cl.line_status = 'active'
         and cl.posted_report_id is null
         and cl.action_code = 'EN'
         and cl.endorsement_kind = v_alt_kind
    ) into v_alt_taken;

    if v_kind = v_alt_kind and v_alt_taken then
      return 'endorsement_intermediate_already_used';
    end if;

    if v_kind = 'annual' and p_anniversary_index = 3 then
      select exists (
        select 1 from fleet.certificate_endorsement ce
         where ce.certificate_id = p_ref_certificate_id
           and ce.endorsement_kind = 'annual'
           and ce.anniversary_index = 2
        union all
        select 1 from survey.certificate_line cl
         where cl.job_id = p_job_id
           and cl.id <> v_exclude_id
           and cl.ref_certificate_id = p_ref_certificate_id
           and cl.line_status = 'active'
           and cl.posted_report_id is null
           and cl.action_code = 'EN'
           and cl.endorsement_kind = 'annual'
           and cl.anniversary_index = 2
      ) into v_y2_is_annual;
      if v_y2_is_annual then
        return 'endorsement_y3_requires_intermediate_or_periodical';
      end if;
    elsif v_kind = 'annual' and p_anniversary_index = 2 then
      select exists (
        select 1 from fleet.certificate_endorsement ce
         where ce.certificate_id = p_ref_certificate_id
           and ce.endorsement_kind = 'annual'
           and ce.anniversary_index = 3
        union all
        select 1 from survey.certificate_line cl
         where cl.job_id = p_job_id
           and cl.id <> v_exclude_id
           and cl.ref_certificate_id = p_ref_certificate_id
           and cl.line_status = 'active'
           and cl.posted_report_id is null
           and cl.action_code = 'EN'
           and cl.endorsement_kind = 'annual'
           and cl.anniversary_index = 3
      ) into v_y3_is_annual;
      if v_y3_is_annual then
        return 'endorsement_y2_requires_intermediate_or_periodical';
      end if;
    end if;
  end if;

  return null;
end;
$$;

create function private.flag_ratified_convention(
  p_flag_code text,
  p_convention_code text,
  p_at timestamptz default now()
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_has_rows boolean;
  v_ratified boolean;
begin
  if p_flag_code is null or btrim(p_flag_code) = '' or p_convention_code is null or btrim(p_convention_code) = '' then
    return true;
  end if;

  select exists (
    select 1
      from core.flag_convention_applicability fca
     where fca.flag_code = p_flag_code
       and fca.convention_code = p_convention_code
       and fca.status = 'active'
  ) into v_has_rows;

  if not v_has_rows then
    return true;
  end if;

  select coalesce(bool_or(fca.party_status in ('party', 'territorial_extension')), false)
    into v_ratified
    from core.flag_convention_applicability fca
   where fca.flag_code = p_flag_code
     and fca.convention_code = p_convention_code
     and fca.status = 'active'
     and fca.effective_period @> coalesce(p_at, now());

  return coalesce(v_ratified, false);
end;
$$;

-- Single source of truth for mandatory TOCA / Change-of-Flag certificate coverage on a job.
-- Used by both report_build_snapshot (UI coverage strip) and report_completeness_issues (Onboard Statement gate).
create function private.job_admission_mandatory_certificates(p_job_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_adm survey.class_admission_assessment;
  v_result jsonb := '[]'::jsonb;
  v_rec record;
  v_cl survey.certificate_line;
  v_cov text;
  v_tm_eligible boolean;
  v_cl_name text;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found or v_job.ship_id is null then
    return '[]'::jsonb;
  end if;

  select a.*
    into v_adm
    from survey.class_admission_assessment a
   where (
       (v_job.survey_request_id is not null and a.survey_request_id = v_job.survey_request_id)
       or a.final_entry_job_id = v_job.id
       or exists (
         select 1
           from survey.class_admission_requirement r_sl
           join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
          where r_sl.assessment_id = a.id
            and sl.job_id = v_job.id
       )
     )
     and a.status in ('scope_approved', 'interim_issued')
   order by a.assessment_revision desc
   limit 1;

  if not found then
    return '[]'::jsonb;
  end if;

  -- 1. Certificate of Classification (CL) is mandatory for TOCA / admission routes (not flag_change_only)
  if v_adm.entry_route <> 'flag_change_only'
     and (
       v_adm.status = 'scope_approved'
       or not exists (
         select 1
           from fleet.certificate fc
          where fc.ship_id = v_job.ship_id
            and fc.cert_code = 'CL'
            and fc.is_active is true
            and fc.status = 'V'
       )
     ) then
    select ct.description into v_cl_name from core.certificate_type ct where ct.code = 'CL';
    select cl.*
      into v_cl
      from survey.certificate_line cl
     where cl.job_id = v_job.id
       and cl.line_status = 'active'
       and cl.cert_code = 'CL'
       and cl.action_code in ('I', 'RI')
     order by cl.created_at desc, cl.id desc
     limit 1;

    v_cov := case when v_cl.id is not null then 'issued' else 'missing' end;

    v_result := v_result || jsonb_build_array(jsonb_build_object(
      'certCode', 'CL',
      'certName', coalesce(v_cl_name, 'Certificate of Classification'),
      'requirementId', null,
      'requirementKind', 'class_survey',
      'isFlagAdminOnly', false,
      'isWaived', false,
      'tmCarryoverEligible', false,
      'coverageStatus', v_cov,
      'certificateLineId', v_cl.id,
      'actionCode', v_cl.action_code,
      'validityType', v_cl.validity_type,
      'issuingSocietyCode', v_cl.issuing_society_code,
      'expiryDate', v_cl.expiry_date,
      'previousSociety', v_adm.previous_society,
      'previousFlagCode', v_adm.previous_flag_code,
      'proposedFlagCode', v_adm.proposed_flag_code
    ));
  end if;

  -- 2. Statutory certificates required at onboard/statutory_certificate stage by PR12 / PR28
  for v_rec in
    select distinct on (r.cert_code)
           r.id as requirement_id,
           r.cert_code,
           coalesce(ct.description, r.cert_code) as cert_name,
           r.kind as requirement_kind,
           (r.kind = 'flag_notification' or r.responsible_society = 'flag') as is_flag_admin_only,
           (r.status = 'waived') as is_waived
      from survey.class_admission_requirement r
      left join core.certificate_type ct on ct.code = r.cert_code
     where r.assessment_id = v_adm.id
       and r.mandatory is true
       and r.cert_code is not null
       and r.cert_code <> 'CL'
       and r.blocks_stage = 'statutory_certificate'
       and r.status <> 'satisfied'
     order by r.cert_code, r.id
  loop
    v_cl := null;
    select cl.*
      into v_cl
      from survey.certificate_line cl
     where cl.job_id = v_job.id
       and cl.line_status = 'active'
       and cl.cert_code = v_rec.cert_code
       and (
         (cl.action_code in ('I', 'RI') and not (cl.cert_code = 'TM' and cl.validity_type = 'C'))
         or cl.action_code = 'REG'
       )
     order by
       case when cl.action_code in ('I', 'RI') then 0 else 1 end,
       cl.created_at desc,
       cl.id desc
     limit 1;

    v_tm_eligible := (
      v_rec.cert_code = 'TM'
      and v_adm.statutory_route = 'pr28'
      and not coalesce(v_adm.altered_since_withdrawal, false)
      and private.flag_ratified_convention(v_adm.previous_flag_code, 'TONNAGE_69', now())
      and private.flag_ratified_convention(v_adm.proposed_flag_code, 'TONNAGE_69', now())
    );

    if v_cl.id is not null then
      if v_cl.action_code = 'REG' then
        v_cov := 'registered';
      elsif v_cl.document_outcome_code = 'SURVEY_RECOMMENDATION' or v_rec.is_flag_admin_only then
        v_cov := 'flag_recommendation';
      else
        v_cov := 'issued';
      end if;
    elsif v_rec.is_waived then
      v_cov := 'waived';
    else
      v_cov := 'missing';
    end if;

    v_result := v_result || jsonb_build_array(jsonb_build_object(
      'certCode', v_rec.cert_code,
      'certName', v_rec.cert_name,
      'requirementId', v_rec.requirement_id,
      'requirementKind', v_rec.requirement_kind,
      'isFlagAdminOnly', v_rec.is_flag_admin_only,
      'isWaived', v_rec.is_waived,
      'tmCarryoverEligible', v_tm_eligible,
      'coverageStatus', v_cov,
      'certificateLineId', v_cl.id,
      'actionCode', v_cl.action_code,
      'validityType', v_cl.validity_type,
      'issuingSocietyCode', v_cl.issuing_society_code,
      'expiryDate', v_cl.expiry_date,
      'previousSociety', v_adm.previous_society,
      'previousFlagCode', v_adm.previous_flag_code,
      'proposedFlagCode', v_adm.proposed_flag_code
    ));
  end loop;

  return v_result;
end;
$$;

create function private.report_build_snapshot(p_job_id uuid, p_job_report_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_ship fleet.ship;
begin
  select * into v_report from survey.job_report where id = p_job_report_id;
  select * into v_job from survey.job where id = p_job_id;
  if v_job.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_job.ship_id;
  end if;

  return jsonb_build_object(
    'reportId', p_job_report_id,
    'jobId', p_job_id,
    'revisionNo', v_report.revision_no,
    'workflowTypeCode', v_report.workflow_type_code,
    'jobType', v_job.job_type,
    'shipId', v_job.ship_id,
    'shipName', v_ship.name,
    'shipImoNumber', v_ship.imo_number,
    'location', v_job.location,
    'description', v_job.description,
    'amendmentReasonCode', v_report.amendment_reason_code,
    'amendmentReasonText', v_report.amendment_reason_text,
    'lastAttendanceDate', v_report.last_attendance_date,
    'surveyLines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sl.id,
        'surveyAuditId', sl.survey_audit_id,
        'surveyCatalogId', sl.survey_catalog_id,
        'description', sl.description,
        'executionStatus', sl.execution_status,
        'dueDate', sl.due_date,
        'postponementDate', sl.postponement_date,
        'windowFrom', sl.window_from,
        'windowTo', sl.window_to,
        'completedDate', sl.completed_date,
        'advanceMode', sl.advance_mode,
        'creditPeriodical', sl.credit_periodical,
        'isAdvanceSurvey', sl.is_advance_survey,
        'amendedAnniversaryDate', sl.amended_anniversary_date,
        'advanceReason', sl.advance_reason,
        'dispensationI14g', sl.dispensation_i_14_g,
        'initialized', sl.initialized,
        'postedReportId', sl.posted_report_id,
        'onboardLockedAt', sl.onboard_locked_at,
        'rowVersion', sl.row_version
      ) order by sl.created_at, sl.id)
      from survey.survey_line sl
      where sl.job_id = p_job_id
    ), '[]'::jsonb),
    'jobChecklists', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', jc.id,
        'surveyLineId', jc.survey_line_id,
        'templateVersionId', jc.template_version_id,
        'templateCode', jc.template_code,
        'templateVersionNumber', jc.template_version_number,
        'targetFlagCode', jc.target_flag_code,
        'applicabilitySnapshot', jc.applicability_snapshot,
        'generatedAt', jc.generated_at
      ) order by jc.generated_at, jc.id)
      from survey.job_checklist jc
      where jc.job_id = p_job_id
    ), '[]'::jsonb),
    'checklistEntries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ce.id,
        'surveyLineId', ce.survey_line_id,
        'jobChecklistId', ce.job_checklist_id,
        'itemId', ce.item_id,
        'isAdHoc', ce.is_ad_hoc,
        'itemCode', coalesce(ce.item_code, ci.code),
        'itemContent', coalesce(ce.item_content, ci.content),
        'regReference', coalesce(ce.reg_reference, ci.reg_reference),
        'sectionCode', coalesce(ce.section_code, cs.code),
        'sectionNumber', coalesce(ce.section_number, cs.section_number),
        'sectionTitle', coalesce(ce.section_title, cs.title),
        'isMandatory', ce.is_mandatory,
        'completionStage', ce.completion_stage,
        'isApplicable', ce.is_applicable,
        'applicableReason', ce.applicable_reason,
        'shipBreakdownNodeId', ce.ship_breakdown_node_id,
        'breakdownNodeCode', sbn.code,
        'breakdownNodeName', sbn.name,
        'result', ce.result,
        'remark', ce.remark,
        'notApplicableReason', ce.not_applicable_reason,
        'findingLineId', ce.finding_line_id,
        'completedBy', ce.completed_by,
        'completedByName', cu.display_name,
        'completedAt', ce.completed_at,
        'carriedFromJobId', ce.carried_from_job_id,
        'carriedFromJobNumber', coalesce(csr.request_no, left(cj.id::text, 8)),
        'carriedFromLocation', cj.location,
        'carriedFromOfficeName', cou.name,
        'sourceTemplateCode', ce.source_template_code,
        'scopeOrigin', ce.scope_origin,
        'rowVersion', ce.row_version,
        'metadata', ce.metadata,
        'particulars', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', cep.id,
            'attrKey', cep.attr_key,
            'attrTitle', cep.attr_title,
            'dataType', cep.data_type,
            'unit', cep.unit,
            'selectionOptions', cep.selection_options,
            'minValue', cep.min_value,
            'maxValue', cep.max_value,
            'isRequired', cep.is_required,
            'attrResult', cep.attr_result,
            'rowVersion', cep.row_version
          ) order by cep.sort_order, cep.id)
          from survey.checklist_entry_particular cep
          where cep.checklist_entry_id = ce.id
        ), '[]'::jsonb),
        'evidence', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', ev.id,
            'documentId', ev.document_id,
            'title', d.title,
            'caption', ev.caption,
            'uploadedAt', ev.uploaded_at
          ) order by ev.sort_order, ev.uploaded_at, ev.id)
          from survey.checklist_entry_evidence ev
          join core.document d on d.id = ev.document_id
          where ev.checklist_entry_id = ce.id
        ), '[]'::jsonb),
        'evidenceCount', (
          select count(*)::int from survey.checklist_entry_evidence ev where ev.checklist_entry_id = ce.id
        )
      ) order by coalesce(ce.section_number, cs.section_number) nulls last, ce.sort_order, ce.id)
      from survey.checklist_entry ce
      left join core.checklist_item ci on ci.id = ce.item_id
      left join core.checklist_section cs on cs.id = ci.section_id
      left join fleet.ship_breakdown_node sbn on sbn.id = ce.ship_breakdown_node_id
      left join iam.app_user cu on cu.id = ce.completed_by
      left join survey.job cj on cj.id = ce.carried_from_job_id
      left join survey.survey_request csr on csr.id = cj.survey_request_id
      left join core.org_unit cou on cou.id = cj.office_unit_id
      where ce.job_id = p_job_id
    ), '[]'::jsonb),
    'findings', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', fl.id,
        'findingCommentId', fl.finding_comment_id,
        'findingType', fl.finding_type,
        'isPrivate', fl.is_private,
        'status', fl.status,
        'severity', fl.severity,
        'dueDate', fl.due_date,
        'postponedDueDate', fl.postponed_due_date,
        'subject', fl.subject,
        'body', fl.body,
        'riskMitigation', fl.risk_mitigation,
        'regulatoryReference', fl.regulatory_reference,
        'shipBreakdownNodeId', fl.ship_breakdown_node_id,
        'breakdownNodeCode', bn.code,
        'breakdownNodeName', bn.name,
        'flagConcurrenceDocId', fl.flag_concurrence_doc_id,
        'flagConcurrenceDocTitle', fdoc.title,
        'issuedOnboardAt', fl.issued_onboard_at,
        'onboardLockedAt', fl.onboard_locked_at,
        'postedReportId', fl.posted_report_id,
        'rowVersion', fl.row_version
      ) order by fl.created_at, fl.id)
      from survey.finding_line fl
      left join fleet.ship_breakdown_node bn on bn.id = fl.ship_breakdown_node_id
      left join core.document fdoc on fdoc.id = fl.flag_concurrence_doc_id
      where fl.job_id = p_job_id
    ), '[]'::jsonb),
    'publicFindings', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', fl.id,
        'findingCommentId', fl.finding_comment_id,
        'findingType', fl.finding_type,
        'status', fl.status,
        'severity', fl.severity,
        'dueDate', fl.due_date,
        'postponedDueDate', fl.postponed_due_date,
        'subject', fl.subject,
        'body', fl.body,
        'riskMitigation', fl.risk_mitigation,
        'regulatoryReference', fl.regulatory_reference,
        'shipBreakdownNodeId', fl.ship_breakdown_node_id,
        'breakdownNodeCode', bn.code,
        'breakdownNodeName', bn.name,
        'flagConcurrenceDocId', fl.flag_concurrence_doc_id,
        'flagConcurrenceDocTitle', fdoc.title,
        'issuedOnboardAt', fl.issued_onboard_at,
        'onboardLockedAt', fl.onboard_locked_at,
        'postedReportId', fl.posted_report_id,
        'rowVersion', fl.row_version
      ) order by fl.created_at, fl.id)
      from survey.finding_line fl
      left join fleet.ship_breakdown_node bn on bn.id = fl.ship_breakdown_node_id
      left join core.document fdoc on fdoc.id = fl.flag_concurrence_doc_id
      where fl.job_id = p_job_id
        and fl.is_private is false
    ), '[]'::jsonb),
    'certificateLines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', cl.id,
        'certificateNo', cl.certificate_no,
        'refCertificateId', cl.ref_certificate_id,
        'actionCode', cl.action_code,
        'certCode', cl.cert_code,
        'validityType', cl.validity_type,
        'category', cl.category,
        'internalCategory', cl.internal_category,
        'description', cl.description,
        'issueDate', cl.issue_date,
        'expiryDate', cl.expiry_date,
        'extendedDate', cl.extended_date,
        'endorsementKind', cl.endorsement_kind,
        'anniversaryIndex', cl.anniversary_index,
        'surveyAuditId', cl.survey_audit_id,
        'issuedOnboardAt', cl.issued_onboard_at,
        'onboardLockedAt', cl.onboard_locked_at,
        'postedReportId', cl.posted_report_id,
        'lineStatus', cl.line_status,
        'supersedesLineId', cl.supersedes_line_id,
        'supersededReason', cl.superseded_reason,
        'issuingSocietyCode', cl.issuing_society_code,
        'flagCodeAtIssuance', cl.flag_code_at_issuance,
        'certificateTemplateCode', cl.certificate_template_code,
        'documentOutcomeCode', cl.document_outcome_code,
        'formData', cl.form_data,
        'utn', cl.utn,
        'placeOfIssue', cl.place_of_issue,
        'pdfSha256', cl.pdf_sha256,
        'signedAt', cl.signed_at,
        'signerSubject', cl.signer_subject,
        'signatureLevel', cl.signature_level,
        'rowVersion', cl.row_version
      ) order by cl.created_at, cl.id)
      from survey.certificate_line cl
      where cl.job_id = p_job_id
    ), '[]'::jsonb),
    'attendance', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', a.id,
        'attendedFrom', a.attended_from,
        'attendedTo', a.attended_to,
        'attendanceMode', a.attendance_mode,
        'portCode', a.port_code,
        'locationDetail', a.location_detail
      ) order by a.attended_from)
      from survey.attendance_record a
      where a.job_id = p_job_id
    ), '[]'::jsonb),
    'continuousSurveyItems', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', jcsi.id,
        'shipBreakdownSurveyItemId', jcsi.ship_breakdown_survey_item_id,
        'shipBreakdownNodeId', sbsi.ship_breakdown_node_id,
        'nodeCode', sbn.code,
        'nodeName', sbn.name,
        'surveyCatalogId', sbsi.survey_catalog_id,
        'surveyCatalogCode', sac.code,
        'surveyCatalogName', sac.name,
        'scheme', sbsi.scheme,
        'intervalMonths', sbsi.interval_months,
        'ceEligible', (sbsi.ce_eligible or (sbsi.scheme = 'CMS' and coalesce(et.cms_eligible, false))),
        'lastCreditedDate', sbsi.last_credited_date,
        'nextDueDate', sbsi.next_due_date,
        'effectiveDueDate', coalesce(sbsi.postponed_to, sbsi.next_due_date),
        'postponementCount', sbsi.postponement_count,
        'action', jcsi.action,
        'creditMethod', jcsi.credit_method,
        'examinationDate', jcsi.examination_date,
        'ceOverhaulDate', jcsi.ce_overhaul_date,
        'postponeTo', jcsi.postpone_to,
        'postponementReason', jcsi.postponement_reason,
        'linkedFindingLineId', jcsi.linked_finding_line_id,
        'linkedFindingSubject', fl.subject,
        'evidenceDocumentId', jcsi.evidence_document_id,
        'evidenceDocumentTitle', doc.title,
        'remarks', jcsi.remarks,
        'postedReportId', jcsi.posted_report_id,
        'updatedByName', upd.display_name,
        'rowVersion', jcsi.row_version
      ) order by sbn.code, sac.code, jcsi.id)
      from survey.job_continuous_survey_item jcsi
      join fleet.ship_breakdown_survey_item sbsi on sbsi.id = jcsi.ship_breakdown_survey_item_id
      join fleet.ship_breakdown_node sbn on sbn.id = sbsi.ship_breakdown_node_id
      join core.survey_audit_catalog sac on sac.id = sbsi.survey_catalog_id
      left join core.equipment_type et on et.code = sbn.equipment_type
      left join survey.finding_line fl on fl.id = jcsi.linked_finding_line_id
      left join core.document doc on doc.id = jcsi.evidence_document_id
      left join iam.app_user upd on upd.id = jcsi.updated_by
      where jcsi.job_id = p_job_id
    ), '[]'::jsonb),
    'retroactiveRequirements', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', srr.id,
        'requirementCode', rr.code,
        'subject', rr.title,
        'sourceAuthority', rr.source_authority,
        'regulatoryReference', rr.regulatory_reference,
        'applicabilityStatus', srr.applicability_status,
        'computedDueDate', srr.computed_due_date,
        'closedAt', srr.closed_at,
        'closedJobId', srr.closed_job_id
      ) order by srr.computed_due_date nulls last, rr.code)
      from fleet.ship_retroactive_requirement srr
      join core.retroactive_requirement rr on rr.id = srr.retroactive_requirement_id
      where v_job.ship_id is not null
        and srr.ship_id = v_job.ship_id
        and srr.applicability_status in ('applicable', 'exempted')
    ), '[]'::jsonb),
    'mandatoryAdmissionCertificates', private.job_admission_mandatory_certificates(p_job_id)
  );
end;
$$;

create function private.report_requires_countersign(p_job_report_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_wf core.report_workflow_type;
  v_has_release boolean := false;
begin
  select * into v_report from survey.job_report where id = p_job_report_id;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;

  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;

  if v_wf.countersign_policy = 'never' then
    return false;
  elsif v_wf.countersign_policy = 'always' then
    return true;
  else
    -- 'if_lead_lacks_release'
    v_has_release := private.user_has_active_qualification(v_report.prepared_by, v_wf.release_action_code);
    return not v_has_release;
  end if;
end;
$$;


-- Single source of truth for certificate issuance & onboard-approval validation:
--   (a) Linked survey completion (only for issue/reissue actions 'I'/'RI' with survey_audit_id).
--   (b) Certificate issue date and job completion date <= reference date (UTC date of onboard approval).
--   (c) Expiry caps: Interim/Short Term <= 5 months, Conditional <= 3 months,
--       Full Term (non-renewal) <= cycle/window due date (renewal FT uses check 7i / renewal_new_expiry).
create function private.certificate_line_issuance_issues(
  p_certificate_line_id uuid,
  p_reference_date date default null
)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v_cl survey.certificate_line;
  v_job survey.job;
  v_report survey.job_report;
  v_sa fleet.survey_audit;
  v_ref_cert fleet.certificate;
  v_cycle fleet.survey_cycle;
  v_today date;
  v_issue_date date;
  v_anchor date;
  v_window_due date;
  v_issues jsonb := '[]'::jsonb;
begin
  select * into v_cl from survey.certificate_line where id = p_certificate_line_id;
  if not found or v_cl.line_status <> 'active' then
    return v_issues;
  end if;

  select * into v_job from survey.job where id = v_cl.job_id;
  select * into v_report
    from survey.job_report
   where job_id = v_cl.job_id
   order by revision_no desc, created_at desc
   limit 1;

  v_today := coalesce(p_reference_date, (coalesce(v_report.onboard_approved_at, now()) at time zone 'UTC')::date);
  v_issue_date := coalesce(v_cl.issue_date, (v_cl.issued_onboard_at at time zone 'UTC')::date);
  v_anchor := coalesce(v_issue_date, v_job.completed_date, v_today);

  if v_cl.survey_audit_id is not null then
    select * into v_sa from fleet.survey_audit where id = v_cl.survey_audit_id;
  end if;
  if v_cl.ref_certificate_id is not null then
    select * into v_ref_cert from fleet.certificate where id = v_cl.ref_certificate_id;
  end if;

  -- (a) Only when issuing/reissuing a certificate (I/RI), verify the related survey is completed:
  --   1. If a matching survey is staged in the current job (explicit survey_audit_id or matching cert_code),
  --      it MUST be staged as execution_status = 'completed' in the current job (prior cycle state never overrides).
  --   2. If no matching survey is staged in the current job, require a matching ship survey_audit completed in a
  --      prior job (last_completed_job_id is not null or completed_for_cycle is true) whenever the cert_code has a
  --      survey requirement in the catalog or ship schedule.
  if v_cl.action_code in ('I', 'RI') then
    if v_cl.survey_audit_id is not null then
      if exists (
        select 1
          from survey.survey_line sl
         where sl.job_id = v_cl.job_id
           and sl.survey_audit_id = v_cl.survey_audit_id
      ) then
        if not exists (
          select 1
            from survey.survey_line sl
           where sl.job_id = v_cl.job_id
             and sl.survey_audit_id = v_cl.survey_audit_id
             and sl.execution_status = 'completed'
        ) then
          v_issues := v_issues || jsonb_build_array(jsonb_build_object(
            'code', 'linked_survey_not_completed',
            'certificateLineId', v_cl.id,
            'field', 'survey_audit_id',
            'message', format('Certificate %s cannot be issued until the linked survey is completed.', v_cl.cert_code)
          ));
        end if;
      elsif not (v_sa.last_completed_job_id is not null or coalesce(v_sa.completed_for_cycle, false) is true) then
        v_issues := v_issues || jsonb_build_array(jsonb_build_object(
          'code', 'linked_survey_not_completed',
          'certificateLineId', v_cl.id,
          'field', 'survey_audit_id',
          'message', format('Certificate %s cannot be issued until the linked survey is completed.', v_cl.cert_code)
        ));
      end if;
    else
      if exists (
        select 1
          from survey.survey_line sl
          left join fleet.survey_audit sa_m on sa_m.id = sl.survey_audit_id
          left join core.survey_audit_catalog cat_m on cat_m.id = coalesce(sl.survey_catalog_id, sa_m.survey_catalog_id)
         where sl.job_id = v_cl.job_id
           and coalesce(sa_m.certificate_type_code, cat_m.certificate_type_code) = v_cl.cert_code
      ) then
        if not exists (
          select 1
            from survey.survey_line sl
            left join fleet.survey_audit sa_m on sa_m.id = sl.survey_audit_id
            left join core.survey_audit_catalog cat_m on cat_m.id = coalesce(sl.survey_catalog_id, sa_m.survey_catalog_id)
           where sl.job_id = v_cl.job_id
             and coalesce(sa_m.certificate_type_code, cat_m.certificate_type_code) = v_cl.cert_code
             and sl.execution_status = 'completed'
        ) then
          v_issues := v_issues || jsonb_build_array(jsonb_build_object(
            'code', 'linked_survey_not_completed',
            'certificateLineId', v_cl.id,
            'field', 'survey_audit_id',
            'message', format('Certificate %s cannot be issued until the related %s survey in this job is completed.', v_cl.cert_code, v_cl.cert_code)
          ));
        end if;
      elsif v_job.ship_id is not null and (
        exists (
          select 1
            from core.survey_audit_catalog cat_req
           where cat_req.certificate_type_code = v_cl.cert_code
        )
        or exists (
          select 1
            from fleet.survey_audit sa_req
            left join core.survey_audit_catalog cat_req on cat_req.id = sa_req.survey_catalog_id
           where sa_req.ship_id = v_job.ship_id
             and coalesce(sa_req.certificate_type_code, cat_req.certificate_type_code) = v_cl.cert_code
        )
      ) then
        if not exists (
          select 1
            from fleet.survey_audit sa_done
            left join core.survey_audit_catalog cat_done on cat_done.id = sa_done.survey_catalog_id
           where sa_done.ship_id = v_job.ship_id
             and coalesce(sa_done.certificate_type_code, cat_done.certificate_type_code) = v_cl.cert_code
             and (sa_done.last_completed_job_id is not null or coalesce(sa_done.completed_for_cycle, false) is true)
        ) then
          v_issues := v_issues || jsonb_build_array(jsonb_build_object(
            'code', 'linked_survey_not_completed',
            'certificateLineId', v_cl.id,
            'field', 'survey_audit_id',
            'message', format('Certificate %s cannot be issued until a related %s survey has been completed.', v_cl.cert_code, v_cl.cert_code)
          ));
        end if;
      end if;
    end if;
  end if;

  -- (a2) ITC 1969: Conditional (C) validity is not permitted for International Tonnage Certificate (TM).
  if v_cl.action_code in ('I', 'RI') and v_cl.cert_code = 'TM' and v_cl.validity_type = 'C' then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'tm_conditional_not_permitted',
      'certificateLineId', v_cl.id,
      'field', 'validity_type',
      'message', 'International Tonnage Certificate (TM) cannot be issued as Conditional (C) under ITC 1969. Issue Interim/Short-Term (I/S) if authorized, Full-Term (F), or Register the previous-flag TM (REG) for up to 3 months under ITC 1969 Art. 10(3).'
    ));
  end if;

  -- (a3) External certificate registration (REG): require external issuer; enforce ITC 1969 Art. 10(3) for TM carryover.
  if v_cl.action_code = 'REG' then
    if v_cl.issuing_society_code is null or btrim(v_cl.issuing_society_code) = '' or v_cl.issuing_society_code = private.own_society_code() then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'registered_certificate_requires_external_issuer',
        'certificateLineId', v_cl.id,
        'field', 'issuing_society_code',
        'message', format('Registered certificate %s (REG) must specify the external issuing society or Flag Administration (not %s).', v_cl.cert_code, private.own_society_code())
      ));
    end if;

    if v_cl.cert_code = 'TM' then
      declare
        v_adm_tm survey.class_admission_assessment;
      begin
        select a.*
          into v_adm_tm
          from survey.class_admission_assessment a
         where (
             (v_job.survey_request_id is not null and a.survey_request_id = v_job.survey_request_id)
             or a.final_entry_job_id = v_job.id
             or exists (
               select 1
                 from survey.class_admission_requirement r_sl
                 join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
                where r_sl.assessment_id = a.id
                  and sl.job_id = v_job.id
             )
           )
           and a.statutory_route = 'pr28'
           and a.status in ('scope_approved', 'interim_issued')
         order by a.assessment_revision desc
         limit 1;

        if found then
          if coalesce(v_adm_tm.altered_since_withdrawal, false) is true then
            v_issues := v_issues || jsonb_build_array(jsonb_build_object(
              'code', 'tm_carryover_not_eligible_altered',
              'certificateLineId', v_cl.id,
              'field', 'action_code',
              'message', 'Cannot register previous-flag TM under ITC 1969 Art. 10(3) because vessel has alterations affecting tonnage; issue a new TM instead.'
            ));
          end if;
          if not private.flag_ratified_convention(v_adm_tm.previous_flag_code, 'TONNAGE_69', now())
             or not private.flag_ratified_convention(v_adm_tm.proposed_flag_code, 'TONNAGE_69', now()) then
            v_issues := v_issues || jsonb_build_array(jsonb_build_object(
              'code', 'tm_carryover_flag_not_party',
              'certificateLineId', v_cl.id,
              'field', 'action_code',
              'message', format('Cannot register previous-flag TM under ITC 1969 Art. 10(3): both losing flag (%s) and gaining flag (%s) must be ITC 1969 Contracting Governments.', coalesce(v_adm_tm.previous_flag_code, '?'), coalesce(v_adm_tm.proposed_flag_code, '?'))
            ));
          end if;
        end if;

        if v_cl.expiry_date is null or v_cl.expiry_date > (v_anchor + interval '3 months')::date then
          v_issues := v_issues || jsonb_build_array(jsonb_build_object(
            'code', 'tm_carryover_exceeds_3_months',
            'certificateLineId', v_cl.id,
            'field', 'expiry_date',
            'message', format(
              'Registered previous-flag TM (ITC 1969 Art. 10(3)) must specify an expiry date not exceeding 3 months from %s (max %s).',
              v_anchor, (v_anchor + interval '3 months')::date
            )
          ));
        end if;
      end;
    end if;
  end if;

  -- (b) Issue date and job completion date must not be later than reference today (UTC).
  if v_issue_date is not null and v_issue_date > v_today then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'certificate_issue_date_in_future',
      'certificateLineId', v_cl.id,
      'field', 'issue_date',
      'message', format('Certificate %s issue date (%s) cannot be later than %s.', v_cl.cert_code, v_issue_date, v_today)
    ));
  end if;
  if v_job.completed_date is not null and v_job.completed_date > v_today then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'job_completed_date_in_future',
      'certificateLineId', v_cl.id,
      'field', 'completed_date',
      'message', format('Job completion date (%s) cannot be later than %s.', v_job.completed_date, v_today)
    ));
  end if;

  -- (c) Expiry date caps by validity type (skip withdrawals and blank expiry dates).
  if v_cl.action_code <> 'W' and v_cl.expiry_date is not null then
    if v_cl.validity_type in ('I', 'S') and v_cl.expiry_date > (v_anchor + interval '5 months')::date then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'certificate_expiry_exceeds_5_months',
        'certificateLineId', v_cl.id,
        'field', 'expiry_date',
        'message', format(
          'Interim/Short-Term certificate %s expiry (%s) cannot exceed 5 months from %s (max %s).',
          v_cl.cert_code, v_cl.expiry_date, v_anchor, (v_anchor + interval '5 months')::date
        )
      ));
    elsif v_cl.validity_type = 'C' and v_cl.expiry_date > (v_anchor + interval '3 months')::date then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'certificate_expiry_exceeds_3_months',
        'certificateLineId', v_cl.id,
        'field', 'expiry_date',
        'message', format(
          'Conditional certificate %s expiry (%s) cannot exceed 3 months from %s (max %s).',
          v_cl.cert_code, v_cl.expiry_date, v_anchor, (v_anchor + interval '3 months')::date
        )
      ));
    elsif v_cl.validity_type = 'F'
          and coalesce(v_sa.obligation_kind, '') not in ('renewal', 'audit_renewal') then
      v_window_due := null;
      if v_sa.id is not null then
        if v_sa.survey_cycle_id is not null then
          select * into v_cycle from fleet.survey_cycle where id = v_sa.survey_cycle_id;
        end if;
        v_window_due := coalesce(v_cycle.cycle_expiry_date, v_sa.window_to, v_sa.due_date);
      elsif v_ref_cert.id is not null then
        select * into v_cycle
          from fleet.survey_cycle sc
         where sc.certificate_id = v_ref_cert.id
           and sc.status = 'active'
         limit 1;
        v_window_due := v_cycle.cycle_expiry_date;
      end if;

      if v_window_due is not null and v_cl.expiry_date > v_window_due then
        v_issues := v_issues || jsonb_build_array(jsonb_build_object(
          'code', 'certificate_expiry_after_window_due',
          'certificateLineId', v_cl.id,
          'field', 'expiry_date',
          'message', format(
            'Full-Term certificate %s expiry (%s) cannot be after the window due date (%s).',
            v_cl.cert_code, v_cl.expiry_date, v_window_due
          )
        ));
      end if;
    end if;
  end if;

  return v_issues;
end;
$$;

create function private.report_completeness_issues(p_job_report_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_wf core.report_workflow_type;
  v_ship fleet.ship;
  v_issues jsonb := '[]'::jsonb;
  v_cnt integer;
  v_req record;
begin
  select * into v_report from survey.job_report where id = p_job_report_id;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  select * into v_job from survey.job where id = v_report.job_id;
  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;
  if v_job.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_job.ship_id;
  end if;

  -- 1. Attendance check
  if v_wf.requires_attendance then
    select count(*)::int into v_cnt
      from survey.attendance_record a
     where a.job_id = v_job.id;
    if v_cnt = 0 then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'attendance_required',
        'message', 'At least one attendance record is required before submission.'
      ));
    end if;
  end if;

  -- 2. Survey line execution status check
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'survey_line_status_missing',
      'count', v_cnt,
      'message', format('%s survey line(s) are missing an execution status.', v_cnt)
    ));
  end if;

  -- 2b. Survey lines must reach a final attendance outcome before Onboard Statement / submission
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status in ('scheduled', 'executing');
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'survey_line_status_not_final',
      'count', v_cnt,
      'message', format('%s survey line(s) are still Scheduled or Executing; set each to Completed, Part-Held, or Postponed (or remove from scope).', v_cnt)
    ));
  end if;

  -- 3. Statutory completed survey lines require at least one certificate action
  if v_wf.code = 'statutory' then
    select count(*)::int into v_cnt
      from survey.survey_line sl
      join core.survey_audit_catalog sac on sac.id = sl.survey_catalog_id
     where sl.job_id = v_job.id
       and sac.is_statutory is true
       and sl.execution_status = 'completed';
    if v_cnt > 0 and not exists (select 1 from survey.certificate_line cl where cl.job_id = v_job.id) then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'statutory_certificate_action_required',
        'message', 'Completed statutory survey lines require at least one certificate action.'
      ));
    end if;
  end if;

  -- 4. Finding lines completeness (type, subject, and narrative)
  select count(*)::int into v_cnt
    from survey.finding_line fl
   where fl.job_id = v_job.id
     and (
       fl.finding_type is null
       or nullif(btrim(coalesce(fl.subject, '')), '') is null
       or nullif(btrim(coalesce(fl.body, '')), '') is null
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'finding_incomplete',
      'count', v_cnt,
      'message', format('%s finding line(s) are missing required type, subject, or narrative.', v_cnt)
    ));
  end if;

  -- 5. MC testing requires a certificate line
  if v_wf.code = 'mc_testing' then
    if not exists (select 1 from survey.certificate_line cl where cl.job_id = v_job.id) then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'product_certificate_required',
        'message', 'M&C testing reports require at least one product certificate line.'
      ));
    end if;
  end if;

  -- 6. Conditional required clean documents (e.g. ESP thickness measurement report, PAC approval letter)
  for v_req in
    select r.id, r.doc_type, r.description
      from core.report_document_requirement r
     where r.workflow_type_code = v_wf.code
       and r.is_active is true
       and (r.vessel_type_mms is null or r.vessel_type_mms = any (private.ship_all_types_mms(v_job.ship_id)))
       and (
         r.survey_audit_type_code is null
         or exists (
           select 1
             from survey.survey_line sl
             join core.survey_audit_catalog sac on sac.id = sl.survey_catalog_id
            where sl.job_id = v_job.id
              and sac.survey_audit_type_code = r.survey_audit_type_code
         )
       )
  loop
    if not exists (
      select 1
        from core.document d
       where d.entity_type in ('survey_job', 'job_report')
         and d.entity_id in (v_job.id, v_report.id)
         and d.doc_type = v_req.doc_type
         and d.status = 'active'
         and private.document_latest_version_clean(d.id)
    ) then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'required_document_missing',
        'docType', v_req.doc_type,
        'message', format('Clean required document missing: %s (%s).', v_req.description, v_req.doc_type)
      ));
    end if;
  end loop;

  -- 7. ADR-0040: Checklist completeness gates (data-driven via core.checklist_result)
  -- 7a. Mandatory applicable before_approval entries still unexamined on COMPLETED survey lines (F16: postponed/partial exempt)
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    left join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and ce.is_applicable is true
     and ce.is_mandatory is true
     and ce.completion_stage = 'before_approval'
     and coalesce(sl.execution_status::text, 'completed') = 'completed'
     and (ce.result is null or cr.outcome = 'not_examined');
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_mandatory_unexamined',
      'count', v_cnt,
      'message', format('%s mandatory applicable checklist item(s) are not yet examined.', v_cnt)
    ));
  end if;

  -- 7a-partial. Partial (part-held) survey lines with an initialized checklist must examine at least 1 applicable item (F16)
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status = 'partial'
     and exists (
       select 1 from survey.checklist_entry ce
        where ce.survey_line_id = sl.id
          and ce.is_applicable is true
     )
     and not exists (
       select 1
         from survey.checklist_entry ce
         join core.checklist_result cr on cr.code = ce.result
        where ce.survey_line_id = sl.id
          and ce.is_applicable is true
          and cr.outcome <> 'not_examined'
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_partial_none_examined',
      'count', v_cnt,
      'message', format('%s partial survey line(s) have no examined checklist items.', v_cnt)
    ));
  end if;

  -- 7b. Split remark vs N/A justification gates (F17) on non-postponed lines
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and ce.completion_stage = 'before_approval'
     and cr.requires_remark is true
     and cr.outcome = 'not_applicable'
     and nullif(btrim(coalesce(ce.not_applicable_reason, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_na_reason_required',
      'count', v_cnt,
      'message', format('%s not-applicable checklist item(s) require an N/A justification.', v_cnt)
    ));
  end if;

  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and ce.completion_stage = 'before_approval'
     and cr.requires_remark is true
     and cr.outcome <> 'not_applicable'
     and nullif(btrim(coalesce(ce.remark, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_remark_required',
      'count', v_cnt,
      'message', format('%s checklist item(s) require a remark.', v_cnt)
    ));
  end if;

  -- 7c. Deficient entries requiring a linked finding/condition
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and ce.completion_stage = 'before_approval'
     and cr.requires_finding is true
     and ce.finding_line_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_finding_required',
      'count', v_cnt,
      'message', format('%s deficient checklist item(s) require a linked finding or condition.', v_cnt)
    ));
  end if;

  -- 7d. Required particulars missing on answered applicable checklist entries
  select count(*)::int into v_cnt
    from survey.checklist_entry_particular cep
    join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and ce.completion_stage = 'before_approval'
     and cr.outcome not in ('not_examined', 'not_applicable')
     and cep.is_required is true
     and nullif(btrim(coalesce(cep.attr_result, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_particular_required',
      'count', v_cnt,
      'message', format('%s required checklist measurement/particular field(s) are empty.', v_cnt)
    ));
  end if;

  -- 7d-range. Out-of-range numeric particulars require an explanatory remark or linked finding (F18)
  select count(*)::int into v_cnt
    from survey.checklist_entry_particular cep
    join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and cr.outcome not in ('not_examined', 'not_applicable')
     and cep.data_type in ('integer', 'decimal')
     and nullif(btrim(coalesce(cep.attr_result, '')), '') is not null
     and btrim(cep.attr_result) ~ '^-?[0-9]+(\.[0-9]+)?$'
     and (
       (cep.min_value is not null and btrim(cep.attr_result)::numeric < cep.min_value)
       or (cep.max_value is not null and btrim(cep.attr_result)::numeric > cep.max_value)
     )
     and nullif(btrim(coalesce(ce.remark, '')), '') is null
     and ce.finding_line_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_particular_out_of_range_remark_required',
      'count', v_cnt,
      'message', format('%s out-of-range checklist measurement(s) require a remark or linked finding.', v_cnt)
    ));
  end if;

  -- 7e. Completed periodical survey lines that have an active published checklist template but no initialized checklist entries
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.survey_catalog_id is not null
     and (
       sl.credit_periodical is true
       or exists (
         select 1 from core.survey_audit_catalog c_occ
          where c_occ.id = sl.survey_catalog_id
            and c_occ.code in ('OCC-TOCA', 'OCC-COF')
       )
     )
     and exists (
       select 1
         from core.checklist_template rt
         join core.checklist_template_version v
           on v.checklist_template_code = rt.code
          and v.status = 'published'
          and (v.effective_from is null or v.effective_from <= current_date)
        where rt.survey_catalog_id = sl.survey_catalog_id
          and rt.is_active is true
     )
     and not exists (
       select 1
         from survey.checklist_entry ce
        where ce.survey_line_id = sl.id
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_not_initialized',
      'count', v_cnt,
      'message', format('%s completed periodical survey line(s) have a published checklist template but no initialized checklist.', v_cnt)
    ));
  end if;

  -- 7f. Advance periodical survey amended anniversary date must be within [completed_date, completed_date + 3 months] (SOLAS I/14(h), V21)
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sl.amended_anniversary_date is not null
     and (
       sl.amended_anniversary_date < coalesce(sl.completed_date, v_report.last_attendance_date, current_date)
       or sl.amended_anniversary_date > (coalesce(sl.completed_date, v_report.last_attendance_date, current_date) + interval '3 months')::date
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'advance_anniversary_out_of_range',
      'count', v_cnt,
      'message', format('%s advance periodical survey line(s) have an amended anniversary date outside the SOLAS I/14(h) 3-month limit after completion.', v_cnt)
    ));
  end if;

  -- 7g. Postponed survey lines must have an approved extension granted via api.survey_extension_grant (V6)
  select count(*)::int into v_cnt
    from survey.survey_line sl
    left join fleet.survey_audit sa on sa.id = sl.survey_audit_id
   where sl.job_id = v_job.id
     and sl.execution_status = 'postponed'
     and (sa.id is null or sa.extension_until is null or sa.extension_basis is null);
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'postponement_extension_required',
      'count', v_cnt,
      'message', format('%s postponed survey line(s) lack an approved extension/postponement record.', v_cnt)
    ));
  end if;

  -- 7h. Overdue statutory completion without extension requires a certificate line on the report (SOLAS I/14(i), Option B, V12)
  select count(*)::int into v_cnt
    from survey.survey_line sl
    join fleet.survey_audit sa on sa.id = sl.survey_audit_id
    join core.survey_audit_catalog sac on sac.id = coalesce(sl.survey_catalog_id, sa.survey_catalog_id)
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sac.is_statutory is true
     and coalesce(sa.extension_until, sa.window_to, sa.due_date) is not null
     and coalesce(sl.completed_date, v_report.last_attendance_date, current_date) > coalesce(sa.extension_until, sa.window_to, sa.due_date)
     and not exists (
       select 1
         from survey.certificate_line cl
        where cl.job_id = v_job.id
          and cl.line_status = 'active'
          and cl.action_code in ('I', 'RI', 'EN')
          and (
            (sa.certificate_id is not null and cl.ref_certificate_id = sa.certificate_id)
            or (sa.certificate_type_code is not null and cl.cert_code = sa.certificate_type_code)
          )
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'overdue_statutory_certificate_action_required',
      'count', v_cnt,
      'message', format('%s overdue statutory survey line(s) require a certificate endorsement or re-issue line on the report (SOLAS I/14(i)).', v_cnt)
    ));
  end if;

  -- 7i. Renewal certificate line expiry must match calculated renewal expiry via private.renewal_new_expiry (C-5 / V14)
  select count(*)::int into v_cnt
    from survey.survey_line sl
    join fleet.survey_audit sa on sa.id = sl.survey_audit_id
    join fleet.survey_cycle sc on sc.id = sa.survey_cycle_id
    join survey.certificate_line cl
      on cl.job_id = v_job.id
     and cl.line_status = 'active'
     and cl.action_code in ('I', 'RI')
     and (
       (sa.certificate_id is not null and cl.ref_certificate_id = sa.certificate_id)
       or (sa.certificate_type_code is not null and cl.cert_code = sa.certificate_type_code)
     )
    cross join lateral private.renewal_new_expiry(
      coalesce(sl.completed_date, v_report.last_attendance_date, current_date),
      sc.cycle_expiry_date,
      coalesce(sl.dispensation_i_14_g, false),
      sa.obligation_kind,
      coalesce(sa.certificate_type_code, cl.cert_code)
    ) rne
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sa.obligation_kind in ('renewal', 'audit_renewal')
     and cl.expiry_date is not null
     and cl.expiry_date <> rne.new_expiry;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'renewal_certificate_expiry_mismatch',
      'count', v_cnt,
      'message', format('%s renewal certificate line(s) have an expiry date that disagrees with the calculated SOLAS I/14(b) expiry.', v_cnt)
    ));
  end if;

  -- 7j. Renewal survey completion must be within 15 months of commencement (IACS UR Z7, V15)
  select count(*)::int into v_cnt
    from survey.survey_line sl
    join fleet.survey_audit sa on sa.id = sl.survey_audit_id
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sa.obligation_kind in ('renewal', 'audit_renewal')
     and sa.commenced_date is not null
     and coalesce(sl.completed_date, v_report.last_attendance_date, current_date) > (sa.commenced_date + interval '15 months')::date;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'renewal_exceeds_15_month_commencement',
      'count', v_cnt,
      'message', format('%s renewal survey line(s) exceed the 15-month maximum completion period from commencement.', v_cnt)
    ));
  end if;

  -- 8. TOCA / Class Admission HO & Plan Approval prerequisite blocker (PR1A / PR1D / PR1C)
  select count(*)::int into v_cnt
    from survey.class_admission_assessment a
    join survey.class_admission_requirement r on r.assessment_id = a.id
   where (
       a.survey_request_id = v_job.survey_request_id
       or exists (
         select 1
           from survey.class_admission_requirement r_sl
           join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
          where r_sl.assessment_id = a.id
            and sl.job_id = v_job.id
       )
     )
     and a.status in ('draft', 'submitted', 'scope_approved')
     and r.blocks_stage = 'interim'
     and r.mandatory is true
     and r.owner_department_type in ('ho_toca', 'plan_approval_centre')
     and r.status not in ('satisfied', 'waived');
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'toca_ho_initiation_incomplete',
      'count', v_cnt,
      'message', format('%s mandatory HO TOCA / Plan Approval prerequisite(s) (e.g. Form L confirmation, Flag 3-day notice, or Plan Appraisal) must be confirmed before approving this TOCA job report.', v_cnt)
    ));
  end if;

  -- 8b. TOCA / Change-of-Flag mandatory certificates must all be issued, recommended to Flag, or registered (e.g. TM Art. 10(3)) before Onboard Statement
  declare
    v_missing_certs text[];
  begin
    select array_agg(elem->>'certCode' order by elem->>'certCode')
      into v_missing_certs
      from jsonb_array_elements(private.job_admission_mandatory_certificates(v_job.id)) elem
     where elem->>'coverageStatus' = 'missing';

    if coalesce(array_length(v_missing_certs, 1), 0) > 0 then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'mandatory_admission_certificates_unaddressed',
        'count', array_length(v_missing_certs, 1),
        'missingCertCodes', to_jsonb(v_missing_certs),
        'message', format(
          '%s mandatory TOCA / Change-of-Flag certificate(s) must be issued, recommended to Flag, or registered before Onboard Statement approval: %s.',
          array_length(v_missing_certs, 1),
          array_to_string(v_missing_certs, ', ')
        )
      ));
    end if;
  end;

  -- 7k. Endorsing an existing certificate (EN) requires the matching periodical survey line to credit the schedule (SOLAS I/14)
  select count(distinct cl.id)::int into v_cnt
    from survey.certificate_line cl
    join survey.survey_line sl
      on sl.job_id = v_job.id
     and sl.survey_audit_id is not null
     and sl.credit_periodical is false
    join fleet.survey_audit sa
      on sa.id = sl.survey_audit_id
   where cl.job_id = v_job.id
     and cl.line_status = 'active'
     and cl.action_code = 'EN'
     and (
       (sa.certificate_id is not null and cl.ref_certificate_id = sa.certificate_id)
       or (sa.certificate_type_code is not null and cl.cert_code = sa.certificate_type_code)
     )
     and not exists (
       select 1
         from survey.survey_line sl_ok
         join fleet.survey_audit sa_ok on sa_ok.id = sl_ok.survey_audit_id
        where sl_ok.job_id = v_job.id
          and sl_ok.credit_periodical is true
          and (
            (sa_ok.certificate_id is not null and cl.ref_certificate_id = sa_ok.certificate_id)
            or (sa_ok.certificate_type_code is not null and cl.cert_code = sa_ok.certificate_type_code)
          )
          and (
            cl.endorsement_kind is null
            or cl.endorsement_kind not in ('annual', 'intermediate', 'periodical')
            or sa_ok.obligation_kind is null
            or sa_ok.obligation_kind = cl.endorsement_kind
          )
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'endorsement_requires_periodical_credit',
      'count', v_cnt,
      'message', format('%s certificate endorsement line(s) (EN) match a non-crediting or mismatched periodical survey; set Credit Periodical = Yes with matching survey kind or remove the endorsement.', v_cnt)
    ));
  end if;

  -- 7l. ADR-0041: Full-Term certificate endorsement slot validity (HSSC 3 Annual + 1 Intermediate/Periodical, etc.)
  select count(*) into v_cnt
    from survey.certificate_line cl
   where cl.job_id = v_job.id
     and cl.line_status = 'active'
     and cl.posted_report_id is null
     and cl.action_code = 'EN'
     and cl.ref_certificate_id is not null
     and private.certificate_endorsement_slot_error(
       v_job.id, cl.id, cl.ref_certificate_id, cl.action_code, cl.endorsement_kind, cl.anniversary_index
     ) is not null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'endorsement_slot_invalid',
      'count', v_cnt,
      'message', format('%s certificate endorsement line(s) (EN) have a missing, duplicate, or out-of-rule HSSC endorsement slot.', v_cnt)
    ));
  end if;

  -- 7m. ADR-0041 / IACS PR1C: 3-month Class Renewal extension requires a completed Annual-scope survey on the job
  select count(*) into v_cnt
    from survey.certificate_line cl
    join fleet.certificate c on c.id = cl.ref_certificate_id
   where cl.job_id = v_job.id
     and cl.line_status = 'active'
     and cl.posted_report_id is null
     and cl.action_code = 'EX'
     and c.validity_type = 'F'
     and (c.cert_code = 'CL' or c.internal_category = 'CL')
     and c.expiry_date is not null
     and cl.extended_date is not null
     and cl.extended_date > c.expiry_date
     and (
       cl.extended_date > (c.expiry_date + interval '3 months')::date
       or not exists (
         select 1
           from survey.survey_line sl
           left join fleet.survey_audit sa on sa.id = sl.survey_audit_id
           left join core.survey_audit_catalog cat on cat.id = coalesce(sl.survey_catalog_id, sa.survey_catalog_id)
          where sl.job_id = v_job.id
            and sl.execution_status = 'completed'
            and (
              cat.code in ('CL-EXT-A', 'CL-A')
              or (sa.obligation_kind = 'annual' and coalesce(sa.certificate_type_code, cat.certificate_type_code) = 'CL')
            )
       )
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'renewal_extension_requires_annual_scope_survey',
      'count', v_cnt,
      'message', format('%s Class renewal extension(s) (EX) exceed 3 months or lack a completed Annual-scope survey (CL-EXT-A / CL-A) required under IACS PR1C.', v_cnt)
    ));
  end if;

  -- 7n. ADR-0042: Staged continuous survey item completeness checks
  select count(*)::int into v_cnt
    from survey.job_continuous_survey_item jcsi
   where jcsi.job_id = v_job.id
     and jcsi.action = 'defer_with_coc'
     and jcsi.linked_finding_line_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'continuous_survey_coc_required',
      'count', v_cnt,
      'message', format('%s deferred continuous survey item(s) require a linked Condition of Class / Finding.', v_cnt)
    ));
  end if;

  select count(*)::int into v_cnt
    from survey.job_continuous_survey_item jcsi
   where jcsi.job_id = v_job.id
     and jcsi.action = 'credit'
     and jcsi.credit_method = 'ce_confirmatory'
     and jcsi.evidence_document_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'continuous_survey_ce_evidence_required',
      'count', v_cnt,
      'message', format('%s Chief Engineer confirmatory credit item(s) require an attached CE overhaul report document.', v_cnt)
    ));
  end if;

  -- 7o. ADR-0043: Overdue retroactive requirements block full-term issuance/endorsement
  -- of affected certificates unless closed or validly postponed in this report.
  if v_job.ship_id is not null then
    select count(distinct srr.id)::int into v_cnt
      from fleet.ship_retroactive_requirement srr
      join fleet.finding_comment fc on fc.id = srr.finding_comment_id
      join core.retroactive_requirement_certificate rrc
        on rrc.retroactive_requirement_id = srr.retroactive_requirement_id
      join survey.certificate_line cl
        on cl.job_id = v_job.id
       and cl.line_status = 'active'
       and cl.cert_code = rrc.certificate_type_code
       and cl.validity_type = 'F'
       and cl.action_code in ('I', 'RI', 'EN')
     where srr.ship_id = v_job.ship_id
       and srr.applicability_status = 'applicable'
       and fc.finding_type = 'R'
       and fc.is_active is true
       and (
         fc.status = 'O'
         or (fc.status in ('A', 'P') and coalesce(fc.postponed_due_date, fc.due_date) < current_date)
       )
       and not exists (
         select 1
           from survey.finding_line fl
          where fl.job_id = v_job.id
            and fl.finding_comment_id = fc.id
            and (
              fl.status = 'C'
              or (fl.status = 'P' and fl.postponed_due_date >= current_date)
            )
       );
    if v_cnt > 0 then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'overdue_retroactive_requirement',
        'count', v_cnt,
        'message', format('%s overdue retroactive requirement(s) affect full-term certificate(s) in this report. Close or postpone with concurrence, or issue a short-term/conditional certificate.', v_cnt)
      ));
    end if;
  end if;

  -- 7p. Certificate issuance validation (linked survey completed for I/RI, issue/job dates <= approval UTC date, expiry caps)
  declare
    v_cert_ref_date date := (coalesce(v_report.onboard_approved_at, now()) at time zone 'UTC')::date;
    v_cert_line_id uuid;
    v_cert_line_issues jsonb;
    v_cert_issue jsonb;
  begin
    for v_cert_line_id in
      select cl.id
        from survey.certificate_line cl
       where cl.job_id = v_job.id
         and cl.line_status = 'active'
         and cl.posted_report_id is null
       order by cl.created_at, cl.id
    loop
      v_cert_line_issues := private.certificate_line_issuance_issues(v_cert_line_id, v_cert_ref_date);
      for v_cert_issue in select value from jsonb_array_elements(v_cert_line_issues)
      loop
        v_issues := v_issues || jsonb_build_array(jsonb_build_object(
          'code', v_cert_issue->>'code',
          'count', 1,
          'message', v_cert_issue->>'message'
        ));
      end loop;
    end loop;
  end;

  -- 9. TOCA / Class Admission: block submission/release if any active overdue Condition of Class remains open (IACS PR1A)
  if v_job.ship_id is not null and exists (
    select 1
      from survey.class_admission_assessment a
     where a.ship_id = v_job.ship_id
       and a.status in ('scope_approved', 'interim_issued')
       and (
         a.survey_request_id = v_job.survey_request_id
         or exists (
           select 1
             from survey.class_admission_requirement r_sl
             join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
            where r_sl.assessment_id = a.id
              and sl.job_id = v_job.id
         )
       )
  ) then
    select count(*)::int into v_cnt
      from survey.finding_line fl
     where fl.job_id = v_job.id
       and fl.finding_type = 'C'
       and fl.status = 'A'
       and coalesce(fl.postponed_due_date, fl.due_date) < current_date;
    if v_cnt > 0 then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'toca_overdue_coc_open',
        'count', v_cnt,
        'message', format('%s active overdue Condition(s) of Class remain open on this TOCA report. Rectify/close onboard or obtain valid postponement before submission.', v_cnt)
      ));
    end if;
  end if;

  return v_issues;
end;
$$;

create function private.assert_report_complete(p_job_report_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_issues jsonb;
begin
  v_issues := private.report_completeness_issues(p_job_report_id);
  if jsonb_array_length(v_issues) > 0 then
    raise exception 'report_incomplete'
      using errcode = '22023',
            detail = v_issues::text;
  end if;
end;
$$;

-- ----- source: db/src/private/47b_job_reports_posting.sql -----

create function private.finding_comment_apply_close(
  p_finding_id uuid,
  p_closing_job_id uuid,
  p_reason text,
  p_evidence_doc_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_fc fleet.finding_comment;
  v_job survey.job;
begin
  select * into v_fc from fleet.finding_comment where id = p_finding_id for update;
  if not found then
    raise exception 'finding_comment_not_found' using errcode = 'P0002';
  end if;
  if v_fc.status in ('C', 'X') then
    return p_finding_id;
  end if;

  select * into v_job from survey.job where id = p_closing_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  update fleet.finding_comment
     set status = 'C',
         closed_by = private.uid(),
         closed_at = now(),
         closing_job_id = p_closing_job_id,
         is_active = false,
         updated_by = private.uid()
   where id = p_finding_id;

  update fleet.ship_retroactive_requirement
     set closed_job_id = p_closing_job_id,
         closed_at = now(),
         updated_by = private.uid(),
         updated_at = now(),
         row_version = row_version + 1
   where finding_comment_id = p_finding_id
     and closed_at is null;

  perform private.emit_event(
    'fleet.finding.closed', 'success', 'finding_comment', p_finding_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('closing_job_id', p_closing_job_id, 'evidence_doc_id', p_evidence_doc_id)
  );
  return p_finding_id;
end;
$$;

-- Atomic release posting transaction (ADR-0039 §2.4):
-- Posts survey_line, finding_line, certificate_line, breakdown credits, snapshot, and events.
create function private.post_released_report(p_job_report_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_unit_id uuid;
  v_done_date date;
  v_place text;
  v_sl record;
  v_sa fleet.survey_audit;
  v_cat core.survey_audit_catalog;
  v_cycle fleet.survey_cycle;
  v_cycle_id uuid;
  v_new_cycle_id uuid;
  v_obligation_kind text;
  v_next_anniv_idx smallint;
  v_line_done_date date;
  v_completed_advance boolean;
  v_advance_mode text;
  v_new_anniv date;
  v_new_expiry date;
  v_legal_basis text;
  v_flag_is_hssc boolean := true;
  v_flag_amend_expiry boolean := false;
  v_win record;
  v_sibling record;
  v_before jsonb;
  v_other_certs_count int;
  v_effective_end date;
  v_overdue_days int;
  v_completed_for_cycle boolean;
  v_hssc_ref text;
  v_window_rule text;
  v_fl record;
  v_cl record;
  v_new_fc_id uuid;
  v_new_cert_id uuid;
  v_credited_breakdown int := 0;
  v_posted_surveys int := 0;
  v_posted_findings int := 0;
  v_posted_certs int := 0;
  v_snapshot jsonb;
  v_prev_report_id uuid;
  v_old_cert fleet.certificate;
  v_target_cert_id uuid;
  v_flag_eval jsonb;
  v_eval_id uuid;
  v_ext_admin_id uuid;
  v_is_statutory boolean;
begin
  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  select * into v_job from survey.job where id = v_report.job_id for update;
  perform set_config('mms.posting_report_id', p_job_report_id::text, true);
  v_unit_id := coalesce(v_job.handling_unit_id, v_job.office_unit_id);

  select coalesce(v_job.completed_date, max(a.attended_to)::date, v_report.last_attendance_date, current_date)
    into v_done_date
    from survey.attendance_record a
   where a.job_id = v_job.id;

  v_place := left(coalesce(nullif(btrim(v_job.location), ''), 'At Sea'), 50);

  if v_job.ship_id is not null then
    select coalesce(f.is_hssc, false), coalesce(f.amend_expiry_on_advance, false)
      into v_flag_is_hssc, v_flag_amend_expiry
      from fleet.ship s
      left join core.flag f on f.code = s.flag_code
     where s.id = v_job.ship_id;
  end if;

  -- 1. Survey lines -> fleet.survey_audit (HSSC Res. A.1207(34) / SOLAS I/14 / IACS UR Z7)
  -- V13: Deterministic lock ordering (cycles then survey_audit rows by id) to serialize concurrent releases
  for v_sl in
    select sl.*
      from survey.survey_line sl
     where sl.job_id = v_job.id
       and sl.survey_audit_id is not null
       and sl.posted_report_id is null
     order by sl.survey_audit_id
  loop
    select * into v_sa from fleet.survey_audit where id = v_sl.survey_audit_id for update;
    v_cat := null;
    if coalesce(v_sl.survey_catalog_id, v_sa.survey_catalog_id) is not null then
      select * into v_cat
        from core.survey_audit_catalog
       where id = coalesce(v_sl.survey_catalog_id, v_sa.survey_catalog_id);
    end if;

    v_hssc_ref := format('HSSC Res. %s', coalesce(v_cat.hssc_resolution, 'A.1207(34)'));
    v_line_done_date := coalesce(v_sl.completed_date, v_done_date);
    v_obligation_kind := coalesce(
      v_sa.obligation_kind,
      v_cat.obligation_kind,
      case when v_cat.id is not null then private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind) else 'other' end
    );
    v_window_rule := coalesce(v_cat.window_rule, case
      when v_obligation_kind = 'annual' then 'each_anniversary'
      when v_obligation_kind in ('intermediate', 'periodical') then 'second_or_third_anniversary'
      when v_obligation_kind in ('renewal', 'audit_renewal') then 'renewal_3m'
      when v_obligation_kind = 'bottom' then 'bottom_36m'
      when v_obligation_kind = 'audit_intermediate' then 'audit_2nd_3rd'
      else 'interval_from_last'
    end);
    v_cycle_id := coalesce(
      v_sa.survey_cycle_id,
      private.ensure_ship_survey_cycle(v_job.ship_id, v_sa.certificate_id, v_cat.id, null, v_sa.last_held_date)
    );
    v_cycle := null;
    if v_cycle_id is not null then
      select * into v_cycle from fleet.survey_cycle where id = v_cycle_id for update;
    end if;

    v_before := jsonb_build_object(
      'survey_cycle_id', v_sa.survey_cycle_id,
      'last_held_date', v_sa.last_held_date,
      'commenced_date', v_sa.commenced_date,
      'due_date', v_sa.due_date,
      'window_from', v_sa.window_from,
      'window_to', v_sa.window_to,
      'cycle_anniversary_index', v_sa.cycle_anniversary_index,
      'completed_for_cycle', v_sa.completed_for_cycle
    );

    if v_sl.execution_status = 'completed' and v_sl.credit_periodical is true then
      v_legal_basis := v_hssc_ref;
      v_completed_for_cycle := false;

      -- V12 (Option B): Detect and log late completion past effective window end (SOLAS I/14(i))
      v_effective_end := coalesce(v_sa.extension_until, v_sa.window_to, v_sa.due_date);
      if v_effective_end is not null and v_line_done_date > v_effective_end then
        v_overdue_days := (v_line_done_date - v_effective_end)::integer;
        perform private.record_survey_schedule_event(
          v_job.ship_id, 'completed_overdue', v_cycle_id, v_sl.survey_audit_id,
          case when coalesce(v_cat.is_statutory, false) then 'SOLAS I/14(i)' else 'MMS Rules Pt.1 Ch.3' end,
          v_before,
          jsonb_build_object('completed_date', v_line_done_date, 'effective_window_end', v_effective_end, 'overdue_days', v_overdue_days),
          v_job.id, p_job_report_id, null
        );
      end if;

      if v_obligation_kind in ('renewal', 'audit_renewal') then
        if v_cycle.id is null then
          raise exception 'renewal_cycle_required: renewal survey requires an active survey cycle'
            using errcode = '22023';
        end if;
        -- C-5 & D-3: single source of truth for renewal expiry and legal basis citation
        v_completed_advance := v_line_done_date < (v_cycle.cycle_expiry_date - interval '3 months')::date;
        select rne.new_expiry, rne.legal_basis
          into v_new_expiry, v_legal_basis
          from private.renewal_new_expiry(
            v_line_done_date,
            v_cycle.cycle_expiry_date,
            coalesce(v_sl.dispensation_i_14_g, false),
            v_obligation_kind,
            v_sa.certificate_type_code
          ) rne;

        -- V2: On a shared HSSC cycle, check if any other certificate on the cycle is NOT renewed in this report
        v_other_certs_count := 0;
        if v_cycle.cycle_kind = 'hssc' and v_sa.certificate_id is not null then
          select count(distinct sa2.certificate_id)::int into v_other_certs_count
            from fleet.survey_audit sa2
           where sa2.survey_cycle_id = v_cycle.id
             and sa2.is_active is true
             and sa2.certificate_id is not null
             and sa2.certificate_id <> v_sa.certificate_id
             and not exists (
               select 1
                 from survey.survey_line sl2
                 join fleet.survey_audit sa3 on sa3.id = sl2.survey_audit_id
                where sl2.job_id = v_job.id
                  and sl2.execution_status = 'completed'
                  and sl2.credit_periodical is true
                  and sa3.certificate_id = sa2.certificate_id
                  and sa3.obligation_kind in ('renewal', 'audit_renewal')
             );
        end if;

        if v_other_certs_count > 0 then
          -- V2: Detach this single renewed certificate into its own per-certificate cycle; leave other certs untouched
          insert into fleet.survey_cycle (
            ship_id, cycle_kind, certificate_id,
            anniversary_month, anniversary_day,
            cycle_start_date, cycle_expiry_date,
            status, is_provisional, supersedes_id, basis_note,
            created_by, updated_by
          ) values (
            v_cycle.ship_id, 'certificate', v_sa.certificate_id,
            extract(month from v_new_expiry)::smallint,
            extract(day from v_new_expiry)::smallint,
            v_line_done_date, v_new_expiry,
            'active', false, v_cycle.id,
            format('Detached from shared HSSC cycle on partial renewal (%s)', v_legal_basis),
            private.uid(), private.uid()
          ) returning id into v_new_cycle_id;

          update fleet.survey_audit
             set survey_cycle_id = v_new_cycle_id,
                 completed_for_cycle = false,
                 cycle_anniversary_index = case
                   when obligation_kind = 'annual' then 1::smallint
                   when obligation_kind in ('intermediate', 'audit_intermediate') then 3::smallint
                   when obligation_kind in ('renewal', 'audit_renewal') then 5::smallint
                   else cycle_anniversary_index
                 end,
                 satisfied_by_survey_audit_id = null,
                 updated_by = private.uid()
           where survey_cycle_id = v_cycle.id
             and certificate_id = v_sa.certificate_id
             and is_active is true;

          select * into v_old_cert from fleet.certificate where id = v_sa.certificate_id for update;
          if found then
            update fleet.certificate
               set is_active = false,
                   updated_by = private.uid()
             where id = v_old_cert.id;

            insert into fleet.certificate (
              certificate_no, version, ship_id, org_id, certificate_template_code,
              status, remarks, issuing_society_code, cert_code, validity_type,
              category, internal_category, description, issue_date, expiry_date,
              extended_date, mlc_declaration_date, mlc_declaration_place, doc_administration,
              cert_document_id, draft_document_id, class_notation_text, notation_reissue_required,
              is_active, created_by, updated_by
            ) values (
              v_old_cert.certificate_no, v_old_cert.version + 1, v_old_cert.ship_id, v_old_cert.org_id,
              v_old_cert.certificate_template_code, 'V', v_old_cert.remarks, v_old_cert.issuing_society_code,
              v_old_cert.cert_code, v_old_cert.validity_type, v_old_cert.category, v_old_cert.internal_category,
              v_old_cert.description, v_line_done_date, v_new_expiry,
              null, v_old_cert.mlc_declaration_date, v_old_cert.mlc_declaration_place, v_old_cert.doc_administration,
              null, null,
              case when v_old_cert.cert_code = 'CL' and v_old_cert.ship_id is not null then private.compose_ship_class_string(v_old_cert.ship_id) else v_old_cert.class_notation_text end,
              false, true, private.uid(), private.uid()
            ) returning id into v_new_cert_id;

            update fleet.certificate
               set superseded_by_id = v_new_cert_id,
                   updated_by = private.uid()
             where id = v_old_cert.id;

            update fleet.survey_cycle
               set certificate_id = v_new_cert_id,
                   updated_by = private.uid()
             where id = v_new_cycle_id;

            update fleet.survey_audit
               set certificate_id = v_new_cert_id,
                   updated_by = private.uid()
             where survey_cycle_id = v_new_cycle_id
               and certificate_id = v_old_cert.id
               and is_active is true;
          end if;

          perform private.record_survey_schedule_event(
            v_job.ship_id, 'harmonisation_broken', v_new_cycle_id, v_sl.survey_audit_id, v_legal_basis,
            v_before,
            jsonb_build_object('detached_certificate_id', v_sa.certificate_id, 'other_certificates_remaining', v_other_certs_count),
            v_job.id, p_job_report_id, null
          );
          v_cycle_id := v_new_cycle_id;
          perform private.recompute_cycle_survey_windows(v_new_cycle_id, false);
        else
          update fleet.survey_cycle
             set status = 'superseded',
                 updated_by = private.uid()
           where id = v_cycle.id;

          insert into fleet.survey_cycle (
            ship_id, cycle_kind, certificate_id,
            anniversary_month, anniversary_day,
            cycle_start_date, cycle_expiry_date,
            harmonised_with_id, status, is_provisional, supersedes_id, basis_note,
            created_by, updated_by
          ) values (
            v_cycle.ship_id, v_cycle.cycle_kind, v_cycle.certificate_id,
            extract(month from v_new_expiry)::smallint,
            extract(day from v_new_expiry)::smallint,
            v_line_done_date, v_new_expiry,
            v_cycle.harmonised_with_id, 'active', false, v_cycle.id,
            format('Re-based by renewal survey (%s)', v_legal_basis),
            private.uid(), private.uid()
          ) returning id into v_new_cycle_id;

          -- V3: Repoint any linked dependent cycles (e.g. class) to the new HSSC master cycle
          if v_cycle.cycle_kind = 'hssc' then
            update fleet.survey_cycle
               set harmonised_with_id = v_new_cycle_id,
                   updated_by = private.uid()
             where harmonised_with_id = v_cycle.id
               and status = 'active';
          end if;

          update fleet.survey_audit
             set survey_cycle_id = v_new_cycle_id,
                 completed_for_cycle = false,
                 cycle_anniversary_index = case
                   when obligation_kind = 'annual' then 1::smallint
                   when obligation_kind in ('intermediate', 'audit_intermediate') then 3::smallint
                   when obligation_kind in ('renewal', 'audit_renewal') then 5::smallint
                   else cycle_anniversary_index
                 end,
                 satisfied_by_survey_audit_id = null,
                 updated_by = private.uid()
           where survey_cycle_id = v_cycle.id
             and is_active is true;

          v_target_cert_id := coalesce(v_cycle.certificate_id, v_sa.certificate_id);
          if v_target_cert_id is not null then
            select * into v_old_cert from fleet.certificate where id = v_target_cert_id for update;
            if found then
              update fleet.certificate
                 set is_active = false,
                     updated_by = private.uid()
               where id = v_old_cert.id;

              insert into fleet.certificate (
                certificate_no, version, ship_id, org_id, certificate_template_code,
                status, remarks, issuing_society_code, cert_code, validity_type,
                category, internal_category, description, issue_date, expiry_date,
                extended_date, mlc_declaration_date, mlc_declaration_place, doc_administration,
                cert_document_id, draft_document_id, class_notation_text, notation_reissue_required,
                is_active, created_by, updated_by
              ) values (
                v_old_cert.certificate_no, v_old_cert.version + 1, v_old_cert.ship_id, v_old_cert.org_id,
                v_old_cert.certificate_template_code, 'V', v_old_cert.remarks, v_old_cert.issuing_society_code,
                v_old_cert.cert_code, v_old_cert.validity_type, v_old_cert.category, v_old_cert.internal_category,
                v_old_cert.description, v_line_done_date, v_new_expiry,
                null, v_old_cert.mlc_declaration_date, v_old_cert.mlc_declaration_place, v_old_cert.doc_administration,
                null, null,
                case when v_old_cert.cert_code = 'CL' and v_old_cert.ship_id is not null then private.compose_ship_class_string(v_old_cert.ship_id) else v_old_cert.class_notation_text end,
                false, true, private.uid(), private.uid()
              ) returning id into v_new_cert_id;

              update fleet.certificate
                 set superseded_by_id = v_new_cert_id,
                     updated_by = private.uid()
               where id = v_old_cert.id;

              if v_cycle.certificate_id = v_old_cert.id then
                update fleet.survey_cycle
                   set certificate_id = v_new_cert_id,
                       updated_by = private.uid()
                 where id = v_new_cycle_id;
              end if;

              update fleet.survey_audit
                 set certificate_id = v_new_cert_id,
                     updated_by = private.uid()
               where survey_cycle_id = v_new_cycle_id
                 and certificate_id = v_old_cert.id
                 and is_active is true;
            end if;
          end if;

          v_cycle_id := v_new_cycle_id;
          perform private.recompute_cycle_survey_windows(v_new_cycle_id, true);
        end if;

        select w.due_date, w.window_from, w.window_to
          into v_win
          from private.survey_window(v_new_cycle_id, v_obligation_kind, 5::smallint, v_line_done_date, v_cat.id) w;

        update fleet.survey_audit
           set survey_cycle_id = v_new_cycle_id,
               obligation_kind = v_obligation_kind,
               cycle_anniversary_index = 5::smallint,
               completed_for_cycle = false,
               last_held_date = v_line_done_date,
               last_completed_job_id = v_job.id,
               commenced_date = null,
               commenced_job_id = null,
               extension_until = null,
               extension_basis = null,
               extension_document_id = null,
               postponement_date = null,
               place_held = v_place,
               due_date = v_win.due_date,
               window_from = v_win.window_from,
               window_to = v_win.window_to,
               schedule_status = 'B',
               is_ordered = false,
               updated_by = private.uid()
         where id = v_sl.survey_audit_id;

        perform private.record_survey_schedule_event(
          v_job.ship_id, 'cycle_rebased', v_new_cycle_id, v_sl.survey_audit_id, v_legal_basis,
          v_before,
          jsonb_build_object(
            'survey_cycle_id', v_new_cycle_id,
            'cycle_expiry_date', v_new_expiry,
            'due_date', v_win.due_date,
            'window_from', v_win.window_from,
            'window_to', v_win.window_to
          ),
          v_job.id, p_job_report_id, null
        );
      else
        v_completed_advance :=
          coalesce(v_sl.is_advance_survey, false)
          or (v_sa.window_from is not null and v_line_done_date < v_sa.window_from);

        -- V11: Mark completed_for_cycle when Annual #4 or 2nd/3rd Intermediate is finished
        if v_window_rule = 'each_anniversary' then
          if coalesce(v_sa.cycle_anniversary_index, 1) >= 4 then
            v_next_anniv_idx := 4::smallint;
            v_completed_for_cycle := true;
          else
            v_next_anniv_idx := (coalesce(v_sa.cycle_anniversary_index, 1) + 1)::smallint;
          end if;
        elsif v_window_rule in ('second_or_third_anniversary', 'audit_2nd_3rd') then
          v_next_anniv_idx := v_sa.cycle_anniversary_index;
          v_completed_for_cycle := true;
        else
          v_next_anniv_idx := v_sa.cycle_anniversary_index;
        end if;

        -- V5 + Decision #1: Both statutory AND class advance surveys ALWAYS amend the anniversary date (SOLAS I/14(h)(i)+(ii))
        if v_completed_advance and v_window_rule in ('each_anniversary', 'second_or_third_anniversary') and v_cycle.id is not null then
          v_advance_mode := coalesce(
            v_sl.advance_mode,
            case when v_flag_amend_expiry is true then 'amend_expiry' else 'keep_expiry_add_surveys' end
          );
          v_new_anniv := coalesce(v_sl.amended_anniversary_date, v_line_done_date);
          v_new_expiry := v_cycle.cycle_expiry_date;

          if v_advance_mode = 'amend_expiry' or v_flag_amend_expiry is true then
            v_legal_basis := 'SOLAS I/14(h)(i)-(ii)';
            v_new_expiry := least(
              v_cycle.cycle_expiry_date,
              private.anniversary_in_year(
                extract(month from v_new_anniv)::smallint,
                extract(day from v_new_anniv)::smallint,
                extract(year from v_cycle.cycle_expiry_date)::integer
              )
            );
          else
            v_legal_basis := 'SOLAS I/14(h)(i)-(iii)';
          end if;

          update fleet.survey_cycle
             set anniversary_month = extract(month from v_new_anniv)::smallint,
                 anniversary_day = extract(day from v_new_anniv)::smallint,
                 cycle_expiry_date = v_new_expiry,
                 basis_note = format('Anniversary amended on advance survey (%s)', v_legal_basis),
                 updated_by = private.uid()
           where id = v_cycle.id;

          if (v_advance_mode = 'amend_expiry' or v_flag_amend_expiry is true) and v_new_expiry is not null then
            update fleet.certificate
               set expiry_date = v_new_expiry,
                   updated_by = private.uid()
             where is_active is true
               and validity_type = 'F'
               and (
                 (v_sa.certificate_id is not null and id = v_sa.certificate_id)
                 or (v_sa.certificate_id is null and ship_id = v_job.ship_id and cert_code = v_sa.certificate_type_code)
               )
               and (expiry_date is null or expiry_date > v_new_expiry);
          end if;

          perform private.recompute_cycle_survey_windows(v_cycle.id, true);

          perform private.record_survey_schedule_event(
            v_job.ship_id, 'anniversary_amended', v_cycle.id, v_sl.survey_audit_id, v_legal_basis,
            v_before,
            jsonb_build_object(
              'anniversary_month', extract(month from v_new_anniv)::smallint,
              'anniversary_day', extract(day from v_new_anniv)::smallint,
              'cycle_expiry_date', v_new_expiry,
              'advance_mode', v_advance_mode,
              'flag_amend_expiry_on_advance', v_flag_amend_expiry
            ),
            v_job.id, p_job_report_id, null
          );
        end if;

        select w.due_date, w.window_from, w.window_to
          into v_win
          from private.survey_window(v_cycle_id, v_obligation_kind, v_next_anniv_idx, v_line_done_date, v_cat.id) w;

        update fleet.survey_audit
           set survey_cycle_id = v_cycle_id,
               obligation_kind = v_obligation_kind,
               cycle_anniversary_index = v_next_anniv_idx,
               completed_for_cycle = v_completed_for_cycle,
               last_held_date = v_line_done_date,
               last_completed_job_id = v_job.id,
               commenced_date = null,
               commenced_job_id = null,
               extension_until = null,
               extension_basis = null,
               extension_document_id = null,
               postponement_date = null,
               place_held = v_place,
               due_date = v_win.due_date,
               window_from = v_win.window_from,
               window_to = v_win.window_to,
               schedule_status = 'B',
               is_ordered = false,
               updated_by = private.uid()
         where id = v_sl.survey_audit_id;

        -- V9: Intermediate / 2nd-3rd Periodical waives ONLY the matching certificate's Annual survey (never wildcard on null)
        if v_window_rule = 'second_or_third_anniversary' and v_cycle_id is not null
           and (v_sa.certificate_id is not null or v_sa.certificate_type_code is not null) then
          for v_sibling in
            select id
              from fleet.survey_audit
             where survey_cycle_id = v_cycle_id
               and obligation_kind = 'annual'
               and is_active is true
               and id <> v_sl.survey_audit_id
               and (
                 (v_sa.certificate_id is not null and certificate_id = v_sa.certificate_id)
                 or (v_sa.certificate_id is null and v_sa.certificate_type_code is not null and certificate_type_code = v_sa.certificate_type_code)
               )
             order by id
               for update
          loop
            update fleet.survey_audit
               set satisfied_by_survey_audit_id = v_sl.survey_audit_id,
                   cycle_anniversary_index = least(coalesce(cycle_anniversary_index, 2) + 1, 4)::smallint,
                   updated_by = private.uid()
             where id = v_sibling.id;

            perform private.record_survey_schedule_event(
              v_job.ship_id, 'obligation_waived_by_intermediate', v_cycle_id, v_sibling.id, v_hssc_ref,
              null,
              jsonb_build_object('satisfied_by_survey_audit_id', v_sl.survey_audit_id),
              v_job.id, p_job_report_id, null
            );
          end loop;
          perform private.recompute_cycle_survey_windows(v_cycle_id, false);
        end if;
      end if;

      v_posted_surveys := v_posted_surveys + 1;
      perform private.record_survey_schedule_event(
        v_job.ship_id, 'credited', v_cycle_id, v_sl.survey_audit_id, v_legal_basis,
        v_before,
        jsonb_build_object(
          'last_held_date', v_line_done_date,
          'due_date', v_win.due_date,
          'window_from', v_win.window_from,
          'window_to', v_win.window_to,
          'completed_for_cycle', v_completed_for_cycle,
          'advance_survey', v_completed_advance,
          'advance_mode', v_sl.advance_mode
        ),
        v_job.id, p_job_report_id, null
      );
      perform private.emit_event(
        'fleet.survey_audit.credited', 'success', 'survey_audit', v_sl.survey_audit_id, v_unit_id,
        format(
          '%s by released report rev %s',
          case when v_completed_advance then 'Credited in advance' else 'Credited' end,
          v_report.revision_no
        ),
        jsonb_build_object(
          'job_id', v_job.id,
          'job_report_id', p_job_report_id,
          'done_date', v_line_done_date,
          'advance_survey', v_completed_advance,
          'advance_mode', v_sl.advance_mode,
          'amended_anniversary_date', v_sl.amended_anniversary_date,
          'advance_reason', v_sl.advance_reason,
          'due_date', v_win.due_date,
          'window_from', v_win.window_from,
          'window_to', v_win.window_to
        )
      );
    elsif v_sl.execution_status = 'partial' then
      -- Split-attendance commencement: record commenced_date without overwriting last_held_date (W9)
      update fleet.survey_audit
         set commenced_date = coalesce(commenced_date, v_line_done_date),
             commenced_job_id = coalesce(commenced_job_id, v_job.id),
             place_held = v_place,
             schedule_status = 'P',
             updated_by = private.uid()
       where id = v_sl.survey_audit_id;
      v_posted_surveys := v_posted_surveys + 1;
      perform private.record_survey_schedule_event(
        v_job.ship_id,
        case when v_obligation_kind in ('renewal', 'audit_renewal') then 'renewal_commenced' else 'partial_credited' end,
        v_cycle_id, v_sl.survey_audit_id, 'IACS UR Z7',
        v_before,
        jsonb_build_object('commenced_date', coalesce(v_sa.commenced_date, v_line_done_date), 'commenced_job_id', coalesce(v_sa.commenced_job_id, v_job.id)),
        v_job.id, p_job_report_id, null
      );
      perform private.emit_event(
        'fleet.survey_audit.credited', 'success', 'survey_audit', v_sl.survey_audit_id, v_unit_id,
        format('Partially held (commenced) by released report rev %s', v_report.revision_no),
        jsonb_build_object(
          'job_id', v_job.id,
          'job_report_id', p_job_report_id,
          'done_date', v_line_done_date,
          'partial', true,
          'advance_survey', coalesce(v_sl.is_advance_survey, false),
          'advance_reason', v_sl.advance_reason
        )
      );
    elsif v_sl.execution_status = 'postponed' then
      -- V6: Extension must already be granted via api.survey_extension_grant (enforced by Gate 7g); never write unvalidated dates here.
      if v_sa.extension_until is null or v_sa.extension_basis is null then
        raise exception 'postponement_extension_required: grant extension via api.survey_extension_grant before release'
          using errcode = '22023';
      end if;
      v_posted_surveys := v_posted_surveys + 1;
      perform private.emit_event(
        'fleet.survey_audit.postponed', 'success', 'survey_audit', v_sl.survey_audit_id, v_unit_id,
        format('Postponed to %s (%s) confirmed by released report rev %s', v_sa.extension_until, v_sa.extension_basis, v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'extension_until', v_sa.extension_until, 'extension_basis', v_sa.extension_basis)
      );
    end if;

    if v_sl.execution_status in ('completed', 'partial', 'postponed') then
      update survey.survey_line
         set posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_sl.id;
    end if;
  end loop;

  -- 2. Finding lines -> fleet.finding_comment
  for v_fl in
    select fl.*
      from survey.finding_line fl
     where fl.job_id = v_job.id
       and fl.posted_report_id is null
     order by fl.created_at, fl.id
  loop
    if v_fl.finding_comment_id is null then
      insert into fleet.finding_comment (
        ship_id, org_id, finding_type, is_private, date_issued, place_issued,
        due_date, status, postponed_due_date, mms_reference, subject, body, risk_mitigation,
        regulatory_reference, severity, raised_by, flag_concurrence_doc_id,
        ship_breakdown_node_id, created_by, updated_by
      ) values (
        v_job.ship_id, v_job.org_id, coalesce(v_fl.finding_type, 'M'), v_fl.is_private,
        v_done_date, v_place,
        v_fl.due_date, coalesce(v_fl.status, 'A'), v_fl.postponed_due_date,
        v_fl.mms_reference, coalesce(v_fl.subject, 'Survey Finding'), coalesce(v_fl.body, ''), v_fl.risk_mitigation,
        v_fl.regulatory_reference, v_fl.severity, coalesce(v_fl.raised_by, v_report.prepared_by),
        v_fl.flag_concurrence_doc_id, v_fl.ship_breakdown_node_id,
        private.uid(), private.uid()
      ) returning id into v_new_fc_id;

      update survey.finding_line
         set finding_comment_id = v_new_fc_id,
             posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_fl.id;

      v_posted_findings := v_posted_findings + 1;
      perform private.emit_event(
        'fleet.finding.created', 'success', 'finding_comment', v_new_fc_id, v_unit_id,
        format('Raised by released report rev %s', v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'finding_line_id', v_fl.id)
      );
    elsif v_fl.status = 'C' then
      perform private.finding_comment_apply_close(
        v_fl.finding_comment_id, v_job.id,
        format('Closed by released report rev %s', v_report.revision_no),
        v_fl.flag_concurrence_doc_id
      );
      update fleet.ship_retroactive_requirement
         set closed_report_id = p_job_report_id
       where finding_comment_id = v_fl.finding_comment_id;
      update survey.finding_line
         set posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_fl.id;
      v_posted_findings := v_posted_findings + 1;
    else
      update fleet.finding_comment
         set due_date = coalesce(v_fl.due_date, due_date),
             postponed_due_date = coalesce(v_fl.postponed_due_date, postponed_due_date),
             status = coalesce(v_fl.status, status),
             subject = coalesce(v_fl.subject, subject),
             body = coalesce(v_fl.body, body),
             risk_mitigation = coalesce(v_fl.risk_mitigation, risk_mitigation),
             severity = coalesce(v_fl.severity, severity),
             regulatory_reference = coalesce(v_fl.regulatory_reference, regulatory_reference),
             ship_breakdown_node_id = coalesce(v_fl.ship_breakdown_node_id, ship_breakdown_node_id),
             flag_concurrence_doc_id = coalesce(v_fl.flag_concurrence_doc_id, flag_concurrence_doc_id),
             updated_by = private.uid()
       where id = v_fl.finding_comment_id;
      v_posted_findings := v_posted_findings + 1;
      perform private.emit_event(
        'fleet.finding.updated', 'success', 'finding_comment', v_fl.finding_comment_id, v_unit_id,
        format('Updated by released report rev %s', v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'finding_line_id', v_fl.id)
      );
      update survey.finding_line
         set posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_fl.id;
    end if;
  end loop;

  -- 3. Certificate lines -> fleet.certificate (with ADR-0041 fail-closed statutory delegation guard)
  for v_cl in
    select cl.*
      from survey.certificate_line cl
     where cl.job_id = v_job.id
       and cl.line_status = 'active'
       and cl.posted_report_id is null
     order by cl.created_at, cl.id
  loop
    v_flag_eval := null;
    v_eval_id := null;
    v_is_statutory := (
      v_job.ship_id is not null
      and coalesce(v_cl.internal_category, 'ST') <> 'CL'
      and v_cl.action_code not in ('W', 'REG')
      and exists (
        select 1
          from core.certificate_type ct
         where ct.code = v_cl.cert_code
           and ct.is_statutory is true
      )
    );

    if v_is_statutory then
      v_flag_eval := private.resolve_certificate_issuance_policy(
        v_job.ship_id,
        v_cl.cert_code,
        private.map_certificate_line_operation(v_cl.action_code, v_cl.validity_type, v_cl.category),
        now(),
        v_cl.issued_by_user_id,
        jsonb_build_object(
          'job_id', v_job.id,
          'job_report_id', p_job_report_id,
          'certificate_line_id', v_cl.id,
          'action_code', v_cl.action_code,
          'validity_type', v_cl.validity_type,
          'category', v_cl.category
        ),
        true
      );

      if coalesce(v_flag_eval->>'decision', 'NOT_AUTHORIZED') <> 'AUTHORIZED' then
        raise exception 'flag_delegation_denied: % (% — %)',
          coalesce(v_flag_eval->>'decision', 'NOT_AUTHORIZED'),
          coalesce(v_flag_eval->>'reason_code', 'unknown'),
          coalesce(v_flag_eval->>'reason_detail', 'Statutory certificate issuance is not authorized')
          using errcode = '42501';
      end if;

      v_eval_id := private.record_flag_authorization_evaluation(v_flag_eval, v_job.id, v_cl.id);
    end if;

    if v_cl.action_code in ('I', 'RI', 'REG') and v_cl.ref_certificate_id is null then
      if v_is_statutory and (
        v_flag_eval->>'document_outcome_code' = 'SURVEY_RECOMMENDATION'
        or v_flag_eval->>'auth_level' = 'admin_only'
      ) then
        insert into fleet.external_admin_certificate (
          ship_id, flag_code, cert_code, job_id, certificate_line_id,
          evaluation_id, status, created_by, updated_by
        ) values (
          v_job.ship_id,
          v_flag_eval->>'flag_code',
          v_cl.cert_code,
          v_job.id,
          v_cl.id,
          v_eval_id,
          'pending_submission',
          private.uid(),
          private.uid()
        ) returning id into v_ext_admin_id;

        update survey.certificate_line
           set document_outcome_code = v_flag_eval->>'document_outcome_code',
               delegation_evaluation_id = v_eval_id,
               flag_code_at_issuance = v_flag_eval->>'flag_code',
               posted_report_id = p_job_report_id,
               updated_by = private.uid()
         where id = v_cl.id;

        v_posted_certs := v_posted_certs + 1;
        perform private.emit_event(
          'fleet.external_admin_certificate.created', 'success', 'external_admin_certificate', v_ext_admin_id, v_unit_id,
          format('Survey recommendation queued for Flag Administration issuance by released report rev %s', v_report.revision_no),
          jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'certificate_line_id', v_cl.id, 'evaluation_id', v_eval_id)
        );
      else
        -- A1: Gate PR28 Full-Term statutory certificate posting until Change-of-Flag has been effected
        if v_is_statutory and v_cl.validity_type = 'F' and v_job.ship_id is not null then
          declare
            v_pr28_adm_id uuid;
          begin
            select a.id into v_pr28_adm_id
              from survey.class_admission_assessment a
             where (
                 a.survey_request_id = v_job.survey_request_id
                 or exists (
                   select 1
                     from survey.class_admission_requirement r_sl
                     join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
                    where r_sl.assessment_id = a.id
                      and sl.job_id = v_job.id
                 )
               )
               and a.statutory_route = 'pr28'
               and a.status in ('scope_approved', 'interim_issued', 'final_entered')
             order by a.assessment_revision desc
             limit 1;

            if v_pr28_adm_id is not null and not exists (
              select 1 from fleet.ship_flag_history fh where fh.assessment_id = v_pr28_adm_id
            ) then
              raise exception 'flag_change_not_yet_effected: PR28 Full-Term statutory certificate % cannot be posted before api.ship_flag_change_effect is recorded for this assessment',
                v_cl.cert_code
                using errcode = '22023';
            end if;
          end;
        end if;

        insert into fleet.certificate (
          certificate_no, version, ship_id, org_id, certificate_template_code,
          status, issuing_society_code, cert_code, validity_type, category,
          internal_category, description, issue_date, expiry_date, extended_date,
          mlc_declaration_date, mlc_declaration_place, doc_administration,
          cert_document_id, draft_document_id,
          document_outcome_code, delegation_evaluation_id, flag_code_at_issuance,
          utn, place_of_issue, form_data, data_snapshot,
          pdf_sha256, signed_at, signer_subject, signature_level, issued_pdf_storage_key,
          is_active, created_by, updated_by
        ) values (
          v_cl.certificate_no, v_cl.version, v_job.ship_id, v_job.org_id, v_cl.certificate_template_code,
          'V', coalesce(nullif(btrim(v_cl.issuing_society_code), ''), private.own_society_code()), v_cl.cert_code, v_cl.validity_type, v_cl.category,
          v_cl.internal_category, v_cl.description, coalesce(v_cl.issue_date, (v_cl.issued_onboard_at at time zone 'UTC')::date, v_done_date),
          v_cl.expiry_date, v_cl.extended_date, v_cl.mlc_declaration_date,
          v_cl.mlc_declaration_place, v_cl.doc_administration,
          v_cl.cert_document_id, v_cl.draft_document_id,
          case when v_is_statutory then v_flag_eval->>'document_outcome_code' else v_cl.document_outcome_code end,
          v_eval_id,
          case when v_is_statutory then v_flag_eval->>'flag_code' else v_cl.flag_code_at_issuance end,
          v_cl.utn, v_cl.place_of_issue, coalesce(v_cl.form_data, '{}'::jsonb), v_cl.data_snapshot,
          v_cl.pdf_sha256, v_cl.signed_at, v_cl.signer_subject, v_cl.signature_level, v_cl.issued_pdf_storage_key,
          true, private.uid(), private.uid()
        ) returning id into v_new_cert_id;

        -- WS3: Auto-sync HSSC survey cycle & periodic obligations when an own-issued Full-Term certificate is posted
        if v_job.ship_id is not null and v_cl.action_code <> 'REG' and v_cl.validity_type = 'F' and v_cl.expiry_date is not null then
          declare
            v_sync_adm_id uuid;
            v_credited_renewals text[];
          begin
            select a.id into v_sync_adm_id
              from survey.class_admission_assessment a
             where (
                 a.survey_request_id = v_job.survey_request_id
                 or exists (
                   select 1
                     from survey.class_admission_requirement r_sl
                     join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
                    where r_sl.assessment_id = a.id
                      and sl.job_id = v_job.id
                 )
               )
               and a.status in ('scope_approved', 'interim_issued', 'final_entered')
             order by a.assessment_revision desc
             limit 1;

            select coalesce(array_agg(distinct coalesce(sa.certificate_type_code, cat.certificate_type_code)), '{}'::text[])
              into v_credited_renewals
              from survey.survey_line sl
              left join fleet.survey_audit sa on sa.id = sl.survey_audit_id
              left join core.survey_audit_catalog cat on cat.id = coalesce(sl.survey_catalog_id, sa.survey_catalog_id)
             where sl.job_id = v_job.id
               and sl.execution_status = 'completed'
               and sl.credit_periodical is true
               and coalesce(sa.obligation_kind, cat.obligation_kind,
                     case when cat.id is not null then private.infer_obligation_kind(cat.code, cat.survey_audit_type_code, cat.item_kind) end
                   ) in ('renewal', 'audit_renewal');

            perform private.sync_certificate_survey_obligations(
              v_job.ship_id,
              v_new_cert_id,
              v_sync_adm_id,
              v_credited_renewals
            );
          end;
        end if;

        -- Layer 2 write-back: persist living ship certificate technical data for future renewals/reissues
        if v_job.ship_id is not null and v_cl.form_data is not null and v_cl.form_data <> '{}'::jsonb then
          insert into fleet.ship_certificate_data (
            ship_id, cert_code, form_data, last_certificate_id, last_template_code, created_by, updated_by
          ) values (
            v_job.ship_id, v_cl.cert_code, v_cl.form_data, v_new_cert_id, v_cl.certificate_template_code, private.uid(), private.uid()
          )
          on conflict (ship_id, cert_code) do update
             set form_data = fleet.ship_certificate_data.form_data || excluded.form_data,
                 last_certificate_id = excluded.last_certificate_id,
                 last_template_code = coalesce(excluded.last_template_code, fleet.ship_certificate_data.last_template_code),
                 updated_by = private.uid(),
                 updated_at = now(),
                 row_version = fleet.ship_certificate_data.row_version + 1;
        end if;

        update survey.certificate_line
           set ref_certificate_id = v_new_cert_id,
               document_outcome_code = case when v_is_statutory then v_flag_eval->>'document_outcome_code' else document_outcome_code end,
               delegation_evaluation_id = coalesce(v_eval_id, delegation_evaluation_id),
               flag_code_at_issuance = case when v_is_statutory then v_flag_eval->>'flag_code' else flag_code_at_issuance end,
               posted_report_id = p_job_report_id,
               updated_by = private.uid()
         where id = v_cl.id;

        v_posted_certs := v_posted_certs + 1;
        perform private.emit_event(
          'fleet.certificate.issued', 'success', 'certificate', v_new_cert_id, v_unit_id,
          format('Issued by released report rev %s', v_report.revision_no),
          jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'certificate_line_id', v_cl.id, 'evaluation_id', v_eval_id)
        );
      end if;
    elsif v_cl.ref_certificate_id is not null then
      if v_cl.action_code = 'W' then
        update fleet.certificate
           set status = 'W',
               is_active = false,
               updated_by = private.uid()
         where id = v_cl.ref_certificate_id;
      elsif v_cl.action_code = 'EX' then
        update fleet.certificate
           set extended_date = coalesce(v_cl.extended_date, extended_date),
               expiry_date = coalesce(v_cl.expiry_date, expiry_date),
               updated_by = private.uid()
         where id = v_cl.ref_certificate_id;

        insert into fleet.certificate_endorsement (
          certificate_id, endorsement_kind, anniversary_index, survey_audit_id,
          endorsed_date, place_endorsed, endorsed_by_user_id,
          job_id, job_report_id, certificate_line_id, remarks,
          created_by, updated_by
        ) values (
          v_cl.ref_certificate_id, 'extension', null, v_cl.survey_audit_id,
          coalesce(v_cl.issued_onboard_at::date, v_done_date), v_place,
          coalesce(v_cl.issued_by_user_id, private.uid()),
          v_job.id, p_job_report_id, v_cl.id,
          coalesce(v_cl.description, case when v_cl.extended_date is not null then format('Extended to %s', v_cl.extended_date) else null end),
          private.uid(), private.uid()
        ) on conflict (certificate_line_id) where (certificate_line_id is not null) do nothing;
      elsif v_cl.action_code in ('EN', 'S') then
        if v_cl.expiry_date is not null then
          update fleet.certificate
             set expiry_date = v_cl.expiry_date,
                 updated_by = private.uid()
           where id = v_cl.ref_certificate_id;
        end if;

        insert into fleet.certificate_endorsement (
          certificate_id, endorsement_kind, anniversary_index, survey_audit_id,
          endorsed_date, place_endorsed, endorsed_by_user_id,
          job_id, job_report_id, certificate_line_id, remarks,
          created_by, updated_by
        ) values (
          v_cl.ref_certificate_id,
          coalesce(v_cl.endorsement_kind, case when v_cl.action_code = 'S' then 'statement' else 'annual' end),
          case when coalesce(v_cl.endorsement_kind, '') in ('annual', 'intermediate', 'periodical') then v_cl.anniversary_index else null end,
          v_cl.survey_audit_id,
          coalesce(v_cl.issued_onboard_at::date, v_done_date), v_place,
          coalesce(v_cl.issued_by_user_id, private.uid()),
          v_job.id, p_job_report_id, v_cl.id, v_cl.description,
          private.uid(), private.uid()
        ) on conflict (certificate_line_id) where (certificate_line_id is not null) do nothing;
      else
        raise exception 'invalid_certificate_action: action % cannot mutate an existing certificate', v_cl.action_code
          using errcode = '22023';
      end if;

      update survey.certificate_line
         set document_outcome_code = case when v_is_statutory then v_flag_eval->>'document_outcome_code' else document_outcome_code end,
             delegation_evaluation_id = coalesce(v_eval_id, delegation_evaluation_id),
             flag_code_at_issuance = case when v_is_statutory then v_flag_eval->>'flag_code' else flag_code_at_issuance end,
             posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_cl.id;

      v_posted_certs := v_posted_certs + 1;
      perform private.emit_event(
        'fleet.certificate.updated', 'success', 'certificate', v_cl.ref_certificate_id, v_unit_id,
        format('Action %s applied by released report rev %s', v_cl.action_code, v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'action_code', v_cl.action_code)
      );
    elsif v_cl.action_code not in ('I', 'RI', 'REG') then
      raise exception 'invalid_certificate_action: action % requires ref_certificate_id', v_cl.action_code
        using errcode = '22023';
    end if;
  end loop;

  -- 4. Breakdown credits (R3: moved from approve to release, idempotent per job)
  v_credited_breakdown := private.credit_ship_breakdown_items_for_job(v_job.id, p_job_report_id);

  -- 4a. Sync PR28 Tonnage (TM) full-term due date when a previous-flag TM is registered under ITC 1969 Art. 10(3)
  update survey.class_admission_requirement r
     set due_date = coalesce(cl.expiry_date, r.due_date),
         resolution_remarks = coalesce(r.resolution_remarks, format('Previous-flag TM registered (REG) until %s under ITC 1969 Art. 10(3); HO Full-Term TM required before expiry.', cl.expiry_date)),
         updated_by = private.uid()
    from survey.certificate_line cl,
         survey.class_admission_assessment a
   where cl.job_id = v_job.id
     and cl.line_status = 'active'
     and cl.cert_code = 'TM'
     and cl.action_code = 'REG'
     and r.assessment_id = a.id
     and r.requirement_code = 'pr28_full_term_tm'
     and r.status in ('open', 'in_progress')
     and a.status in ('scope_approved', 'interim_issued')
     and (
       (v_job.survey_request_id is not null and a.survey_request_id = v_job.survey_request_id)
       or a.final_entry_job_id = v_job.id
       or exists (
         select 1
           from survey.class_admission_requirement r_sl
           join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
          where r_sl.assessment_id = a.id
            and sl.job_id = v_job.id
       )
     );

  -- 4b. Auto-satisfy completed TOCA / Change-of-Flag survey requirements and auto-issue Interim CL when all interim gates are clear
  update survey.class_admission_requirement r
     set status = 'satisfied',
         resolved_by = private.uid(),
         resolved_at = now(),
         resolution_remarks = coalesce(r.resolution_remarks, format('Completed via released job report rev %s', v_report.revision_no)),
         updated_by = private.uid()
    from survey.survey_line sl
   where r.linked_survey_line_id = sl.id
     and sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and r.status in ('open', 'in_progress');

  declare
    v_adm survey.class_admission_assessment;
    v_ship_flag varchar(3);
    v_open_interim integer;
    v_eff_date date := coalesce(v_report.last_attendance_date, current_date);
    v_dec_id uuid;
  begin
    for v_adm in
      select a.*
        from survey.class_admission_assessment a
       where (
           a.survey_request_id = v_job.survey_request_id
           or exists (
             select 1
               from survey.class_admission_requirement r_sl
               join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
              where r_sl.assessment_id = a.id
                and sl.job_id = v_job.id
           )
         )
         and a.status = 'scope_approved'
         and a.entry_route <> 'flag_change_only'
       for update
    loop
      select count(*)::int into v_open_interim
        from survey.class_admission_requirement r
       where r.assessment_id = v_adm.id
         and r.blocks_stage = 'interim'
         and r.mandatory is true
         and r.status not in ('satisfied', 'waived');

      if v_open_interim = 0
         and not exists (
           select 1
             from fleet.finding_comment fc
            where fc.ship_id = v_adm.ship_id
              and fc.finding_type = 'C'
              and fc.is_active is true
              and fc.status = 'A'
              and coalesce(fc.postponed_due_date, fc.due_date) < current_date
         )
         and (
           private.active_role() in ('int_manager', 'int_compliance')
           or private.user_in_department('ho_toca')
         ) then
        insert into survey.class_admission_decision (
          assessment_id, decision, effective_date, decision_basis, decided_by_basis, approved_by, created_by
        ) values (
          v_adm.id, 'issue_interim', v_eff_date,
          format('Auto-issued Interim Certificate of Classification on release of TOCA job report rev %s', v_report.revision_no),
          'report_release_auto',
          private.uid(), private.uid()
        ) returning id into v_dec_id;

        update survey.class_admission_assessment
           set status = 'interim_issued',
               interim_issued_at = now(),
               updated_by = private.uid()
         where id = v_adm.id;

        select flag_code into v_ship_flag from fleet.ship where id = v_adm.ship_id;

        if not exists (
          select 1 from fleet.certificate c
           where c.ship_id = v_adm.ship_id
             and c.cert_code = 'CL'
             and c.validity_type = 'I'
             and c.is_active is true
        ) then
          insert into fleet.certificate (
            ship_id, status, issuing_society_code, cert_code, validity_type,
            category, internal_category, description, issue_date, expiry_date,
            flag_code_at_issuance, is_active, created_by
          ) values (
            v_adm.ship_id, 'V', private.own_society_code(), 'CL', 'I',
            'IC', 'CL',
            left('Interim Certificate of Classification (' || upper(v_adm.entry_route) || ')', 120),
            v_eff_date,
            (v_eff_date + interval '5 months')::date,
            coalesce(v_adm.proposed_flag_code, v_ship_flag),
            true, private.uid()
          );
        end if;

        perform private.emit_event(
          'survey.class_admission.decided', 'success', 'ship', v_adm.ship_id,
          v_unit_id, format('Auto-issued Interim CL via released job report rev %s', v_report.revision_no),
          jsonb_build_object('assessment_id', v_adm.id, 'decision_id', v_dec_id, 'decision', 'issue_interim', 'job_report_id', p_job_report_id)
        );
      end if;
    end loop;
  end;

  -- 5. Supersede any previous released revision for this job
  select id into v_prev_report_id
    from survey.job_report
   where job_id = v_job.id
     and status = 'released'
     and id <> p_job_report_id
   for update;

  if v_prev_report_id is not null then
    update survey.job_report
       set status = 'superseded',
           updated_by = private.uid()
     where id = v_prev_report_id;

    insert into survey.job_report_event (
      job_report_id, event_type, from_status, to_status, reason, actor_id
    ) values (
      v_prev_report_id, 'superseded', 'released', 'superseded',
      format('Superseded by revision %s', v_report.revision_no), private.uid()
    );
  end if;

  -- 6. Build and store immutable content snapshot
  v_snapshot := private.report_build_snapshot(v_job.id, p_job_report_id);

  update survey.job_report
     set content_snapshot = v_snapshot,
         updated_by = private.uid()
   where id = p_job_report_id;

  return jsonb_build_object(
    'postedSurveys', v_posted_surveys,
    'postedFindings', v_posted_findings,
    'postedCertificates', v_posted_certs,
    'creditedBreakdownItems', v_credited_breakdown,
    'supersededReportId', v_prev_report_id
  );
end;
$$;

revoke all on function private.can_read_job(uuid) from public;
grant execute on function private.can_read_job(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

revoke all on function private.job_review_append_only() from public;
revoke all on function private.job_report_event_append_only() from public;
revoke all on function private.resolve_report_workflow_type(uuid) from public;
revoke all on function private.assert_report_editable(uuid) from public;
revoke all on function private.assert_report_reporting_editable(uuid) from public;
revoke all on function private.assert_checklist_editable(uuid, text) from public;
revoke all on function private.assert_job_scope_editable(uuid) from public;
revoke all on function private.report_content_hash(uuid, boolean) from public;
revoke all on function private.report_build_snapshot(uuid, uuid) from public;
revoke all on function private.report_requires_countersign(uuid) from public;
revoke all on function private.flag_ratified_convention(text, text, timestamptz) from public;
revoke all on function private.job_admission_mandatory_certificates(uuid) from public;
revoke all on function private.certificate_line_issuance_issues(uuid, date) from public;
revoke all on function private.report_completeness_issues(uuid) from public;
revoke all on function private.assert_report_complete(uuid) from public;
revoke all on function private.finding_comment_apply_close(uuid, uuid, text, uuid) from public;
revoke all on function private.post_released_report(uuid) from public;

-- R-16: Centralized Separation of Duties enforcement for all report release paths.

-- ----- source: db/src/private/47c_job_reports_checklists_and_sod.sql -----

create function private.assert_release_sod(
  p_job_id uuid,
  p_lead_user_id uuid,
  p_reviewer_user_id uuid,
  p_prepared_by uuid,
  p_countersigned_by uuid
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.uid();
begin
  if v_uid is null then
    raise exception 'unauthenticated_caller' using errcode = '42501';
  end if;
  if v_uid = p_lead_user_id or v_uid = p_prepared_by then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;
  if p_countersigned_by is not null and v_uid = p_countersigned_by then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;
  if exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id and jp.user_id = v_uid
  ) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;
  if p_reviewer_user_id is null or v_uid <> p_reviewer_user_id then
    raise exception 'only_designated_reviewer_may_release' using errcode = '42501';
  end if;
end;
$$;
revoke all on function private.assert_release_sod(uuid, uuid, uuid, uuid, uuid) from public;

-- R-17: Centralized after-approval checklist completeness check shared by all release paths.
create function private.after_approval_checklist_issues(p_job_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_issues jsonb := '[]'::jsonb;
  v_cnt int := 0;
begin
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    left join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = p_job_id
     and ce.is_applicable is true
     and ce.is_mandatory is true
     and ce.completion_stage = 'after_approval'
     and coalesce(sl.execution_status::text, 'completed') <> 'partial'
     and (ce.result is null or cr.outcome = 'not_examined');
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'after_approval_checklist_unexamined',
      'count', v_cnt,
      'message', format('%s mandatory after-approval checklist item(s) are not yet examined.', v_cnt)
    ));
  end if;

  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = p_job_id
     and ce.is_applicable is true
     and ce.completion_stage = 'after_approval'
     and cr.requires_remark is true
     and nullif(btrim(coalesce(ce.remark, '')), '') is null
     and nullif(btrim(coalesce(ce.not_applicable_reason, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'after_approval_checklist_remark_required',
      'count', v_cnt,
      'message', format('%s after-approval checklist item(s) require a remark or N/A justification.', v_cnt)
    ));
  end if;

  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = p_job_id
     and ce.is_applicable is true
     and ce.completion_stage = 'after_approval'
     and cr.requires_finding is true
     and ce.finding_line_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'after_approval_checklist_finding_required',
      'count', v_cnt,
      'message', format('%s deficient after-approval checklist item(s) require a linked finding.', v_cnt)
    ));
  end if;

  select count(*)::int into v_cnt
    from survey.checklist_entry_particular cep
    join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = p_job_id
     and ce.is_applicable is true
     and ce.completion_stage = 'after_approval'
     and cr.outcome not in ('not_examined', 'not_applicable')
     and cep.is_required is true
     and nullif(btrim(coalesce(cep.attr_result, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'after_approval_checklist_particular_required',
      'count', v_cnt,
      'message', format('%s required after-approval checklist measurement/particular field(s) are empty.', v_cnt)
    ));
  end if;

  return v_issues;
end;
$$;
revoke all on function private.after_approval_checklist_issues(uuid) from public;


-- ============================================================================
-- ADR-0040: Checklist Template Immutability, Applicability Engine & Particular Validation
-- ============================================================================

create function private.assert_template_version_draft()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ver_ids uuid[] := '{}'::uuid[];
  v_ver_id uuid;
  v_status text;
begin
  if tg_table_name = 'checklist_section' then
    if tg_op in ('INSERT', 'UPDATE') and new.template_version_id is not null then
      v_ver_ids := array_append(v_ver_ids, new.template_version_id);
    end if;
    if tg_op in ('UPDATE', 'DELETE') and old.template_version_id is not null then
      v_ver_ids := array_append(v_ver_ids, old.template_version_id);
    end if;
  elsif tg_table_name in ('checklist_item', 'checklist_section_condition', 'checklist_section_include') then
    if tg_op in ('INSERT', 'UPDATE') and new.section_id is not null then
      select cs.template_version_id into v_ver_id
        from core.checklist_section cs
       where cs.id = new.section_id;
      if v_ver_id is not null then
        v_ver_ids := array_append(v_ver_ids, v_ver_id);
      end if;
    end if;
    if tg_op in ('UPDATE', 'DELETE') and old.section_id is not null then
      select cs.template_version_id into v_ver_id
        from core.checklist_section cs
       where cs.id = old.section_id;
      if v_ver_id is not null then
        v_ver_ids := array_append(v_ver_ids, v_ver_id);
      end if;
    end if;
  elsif tg_table_name in ('checklist_item_particular', 'checklist_item_condition') then
    if tg_op in ('INSERT', 'UPDATE') and new.checklist_item_id is not null then
      select cs.template_version_id into v_ver_id
        from core.checklist_item ci
        join core.checklist_section cs on cs.id = ci.section_id
       where ci.id = new.checklist_item_id;
      if v_ver_id is not null then
        v_ver_ids := array_append(v_ver_ids, v_ver_id);
      end if;
    end if;
    if tg_op in ('UPDATE', 'DELETE') and old.checklist_item_id is not null then
      select cs.template_version_id into v_ver_id
        from core.checklist_item ci
        join core.checklist_section cs on cs.id = ci.section_id
       where ci.id = old.checklist_item_id;
      if v_ver_id is not null then
        v_ver_ids := array_append(v_ver_ids, v_ver_id);
      end if;
    end if;
  end if;

  foreach v_ver_id in array v_ver_ids loop
    select status into v_status
      from core.checklist_template_version
     where id = v_ver_id;
    if v_status is not null and v_status <> 'draft' then
      raise exception 'checklist_template_version_immutable: cannot modify % on % version', tg_table_name, v_status
        using errcode = '42501';
    end if;
    if v_status = 'draft' and private.uid() is not null then
      update core.checklist_template_version
         set updated_by = private.uid(),
             updated_at = now()
       where id = v_ver_id;
    end if;
  end loop;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

create function private.evaluate_item_applicability(
  p_item_id integer,
  p_ship_id uuid,
  p_target_flag_code text default null,
  p_host_section_id integer default null
)
returns table (
  is_applicable boolean,
  reason text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_ship fleet.ship;
  v_item core.checklist_item;
  v_eval_section_id integer;
  v_has_sec_conditions boolean := false;
  v_sec_passed boolean := false;
  v_has_conditions boolean := false;
  v_grp integer;
  v_cond record;
  v_eval record;
  v_group_pass boolean;
  v_cond_pass boolean;
  v_fail_reasons text[] := array[]::text[];
  v_missing_warnings text[] := array[]::text[];
begin
  select * into v_item from core.checklist_item where id = p_item_id;
  if not found then
    return query select false, 'Checklist item not found';
    return;
  end if;

  if p_ship_id is null then
    return query select true, null::text;
    return;
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    return query select true, null::text;
    return;
  end if;

  -- 1. Evaluate section-level applicability conditions first (OR across groups, AND within group).
  -- For composed/inherited items, if the host section defines its own conditions, those govern applicability.
  if p_host_section_id is not null and exists (
    select 1 from core.checklist_section_condition sc where sc.section_id = p_host_section_id
  ) then
    v_eval_section_id := p_host_section_id;
  else
    v_eval_section_id := v_item.section_id;
  end if;

  select exists (
    select 1 from core.checklist_section_condition sc where sc.section_id = v_eval_section_id
  ) into v_has_sec_conditions;

  if v_has_sec_conditions then
    for v_grp in
      select distinct sc.condition_group
        from core.checklist_section_condition sc
       where sc.section_id = v_eval_section_id
       order by sc.condition_group
    loop
      v_group_pass := true;
      for v_cond in
        select *
          from core.checklist_section_condition sc
         where sc.section_id = v_eval_section_id
           and sc.condition_group = v_grp
         order by sc.id
      loop
        select * into v_eval
          from private.evaluate_ship_condition(
            p_ship_id, v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value,
            current_date, p_target_flag_code
          );
        if v_eval.state = 'TRUE' then
          v_cond_pass := true;
        elsif v_eval.state = 'FALSE' then
          v_cond_pass := false;
        else
          -- UNKNOWN: preserve fail-closed on missing vessel_type/flag for eq/in, fail-open with missing-particular notice otherwise
          if v_cond.condition_type in ('vessel_type_iacs', 'vessel_type_mms', 'flag_code') then
            v_cond_pass := v_cond.condition_operator in ('neq', 'not_in');
          else
            v_cond_pass := true;
            if v_eval.missing_field is not null then
              v_missing_warnings := array_append(v_missing_warnings, v_eval.missing_field);
            end if;
          end if;
        end if;
        if not v_cond_pass then
          v_group_pass := false;
          v_fail_reasons := array_append(
            v_fail_reasons,
            format('%s %s %s', v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value)
          );
        end if;
      end loop;
      if v_group_pass then
        v_sec_passed := true;
        exit;
      end if;
    end loop;

    if not v_sec_passed then
      return query select false, 'Section not applicable (' || array_to_string(v_fail_reasons, '; ') || ')';
      return;
    end if;
  end if;

  -- 3. Evaluate item-level applicability conditions (OR across groups, AND within group)
  select exists (
    select 1 from core.checklist_item_condition c where c.checklist_item_id = p_item_id
  ) into v_has_conditions;

  if not v_has_conditions then
    if array_length(v_missing_warnings, 1) > 0 then
      return query select true, 'Warning: ship particular missing (' ||
        array_to_string(array(select distinct x from unnest(v_missing_warnings) x order by x), ', ') ||
        ') — verify applicability';
    else
      return query select true, null::text;
    end if;
    return;
  end if;

  v_fail_reasons := array[]::text[];
  for v_grp in
    select distinct c.condition_group
      from core.checklist_item_condition c
     where c.checklist_item_id = p_item_id
     order by c.condition_group
  loop
    v_group_pass := true;
    for v_cond in
      select *
        from core.checklist_item_condition c
       where c.checklist_item_id = p_item_id
         and c.condition_group = v_grp
       order by c.id
    loop
      select * into v_eval
        from private.evaluate_ship_condition(
          p_ship_id, v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value,
          current_date, p_target_flag_code
        );
      if v_eval.state = 'TRUE' then
        v_cond_pass := true;
      elsif v_eval.state = 'FALSE' then
        v_cond_pass := false;
      else
        if v_cond.condition_type in ('vessel_type_iacs', 'vessel_type_mms', 'flag_code') then
          v_cond_pass := v_cond.condition_operator in ('neq', 'not_in');
        else
          v_cond_pass := true;
          if v_eval.missing_field is not null then
            v_missing_warnings := array_append(v_missing_warnings, v_eval.missing_field);
          end if;
        end if;
      end if;
      if not v_cond_pass then
        v_group_pass := false;
        v_fail_reasons := array_append(
          v_fail_reasons,
          format('%s %s %s', v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value)
        );
      end if;
    end loop;

    if v_group_pass then
      if array_length(v_missing_warnings, 1) > 0 then
        return query select true, 'Warning: ship particular missing (' ||
          array_to_string(array(select distinct x from unnest(v_missing_warnings) x order by x), ', ') ||
          ') — verify applicability';
      else
        return query select true, null::text;
      end if;
      return;
    end if;
  end loop;

  return query select false, 'Not applicable (' || array_to_string(v_fail_reasons, '; ') || ')';
end;
$$;

create function private.validate_particular_value(
  p_data_type text,
  p_selection_options jsonb,
  p_value text
)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_trimmed text;
  v_num numeric;
  v_dt date;
  v_ts timestamptz;
  v_allowed boolean;
begin
  if p_value is null then
    return null;
  end if;
  v_trimmed := btrim(p_value);
  if v_trimmed = '' then
    return null;
  end if;

  if p_data_type = 'integer' then
    if v_trimmed !~ '^-?[0-9]+$' then
      raise exception 'invalid_particular_integer: expected integer value' using errcode = '22023';
    end if;
  elsif p_data_type = 'decimal' then
    begin
      v_num := v_trimmed::numeric;
    exception when others then
      raise exception 'invalid_particular_decimal: expected numeric value' using errcode = '22023';
    end;
  elsif p_data_type = 'boolean' then
    if lower(v_trimmed) in ('true', 'yes', '1') then
      v_trimmed := 'true';
    elsif lower(v_trimmed) in ('false', 'no', '0') then
      v_trimmed := 'false';
    else
      raise exception 'invalid_particular_boolean: expected true/false' using errcode = '22023';
    end if;
  elsif p_data_type = 'date' then
    begin
      v_dt := v_trimmed::date;
    exception when others then
      raise exception 'invalid_particular_date: expected YYYY-MM-DD' using errcode = '22023';
    end;
  elsif p_data_type = 'datetime' then
    begin
      v_ts := v_trimmed::timestamptz;
    exception when others then
      raise exception 'invalid_particular_datetime: expected ISO timestamp' using errcode = '22023';
    end;
  elsif p_data_type = 'selection' and p_selection_options is not null and jsonb_typeof(p_selection_options) = 'array' then
    select exists (
      select 1 from jsonb_array_elements_text(p_selection_options) opt where opt = v_trimmed
    ) into v_allowed;
    if not v_allowed then
      raise exception 'invalid_particular_option: value not in selection_options' using errcode = '22023';
    end if;
  elsif p_data_type = 'multi_select' and p_selection_options is not null and jsonb_typeof(p_selection_options) = 'array' then
    if exists (
      select 1
        from unnest(string_to_array(v_trimmed, ',')) as tok
       where btrim(tok) <> ''
         and not exists (
           select 1 from jsonb_array_elements_text(p_selection_options) opt where opt = btrim(tok)
         )
    ) then
      raise exception 'invalid_particular_option: one or more values not in selection_options' using errcode = '22023';
    end if;
  end if;

  return v_trimmed;
end;
$$;

-- ADR-0041: Recursively resolve a checklist template version's direct + included section items (DAG depth <= 5).
create function private.resolve_checklist_version_items(
  p_template_version_id uuid
)
returns table (
  item_id integer,
  host_section_id integer,
  sec_code varchar(50),
  sec_number varchar(20),
  sec_title text,
  sec_sort integer,
  item_code varchar(100),
  item_number integer,
  item_content varchar(1000),
  reg_reference text,
  target_space_type varchar(30),
  target_equipment_type varchar(30),
  is_mandatory boolean,
  completion_stage varchar(20),
  item_sort integer,
  source_template_code varchar(10),
  source_version_number integer,
  scope_origin varchar(20),
  effective_sort_order integer
)
language sql
stable
security definer
set search_path = ''
as $$
  with recursive expanded_sections as (
    select
      cs.id as root_sec_id,
      cs.code as root_sec_code,
      cs.section_number as root_sec_number,
      cs.title as root_sec_title,
      cs.sort_order as root_sec_sort,
      cs.id as cur_sec_id,
      tv.checklist_template_code as cur_tpl_code,
      tv.version_number as cur_ver_no,
      0 as depth,
      array[tv.checklist_template_code::text || ':' || cs.code::text] as visited_keys,
      '{}'::text[] as excluded_codes,
      array[cs.sort_order, 1000000] as sort_path
    from core.checklist_section cs
    join core.checklist_template_version tv on tv.id = cs.template_version_id
    where cs.template_version_id = p_template_version_id
      and cs.is_active is true

    union all

    select
      es.root_sec_id,
      es.root_sec_code,
      es.root_sec_number,
      es.root_sec_title,
      es.root_sec_sort,
      cs2.id as cur_sec_id,
      tv2.checklist_template_code as cur_tpl_code,
      tv2.version_number as cur_ver_no,
      es.depth + 1 as depth,
      es.visited_keys || (tv2.checklist_template_code::text || ':' || cs2.code::text) as visited_keys,
      es.excluded_codes || coalesce(csi.exclude_item_codes, '{}'::text[]) as excluded_codes,
      -- Place included items at csi.sort_order within the host section (before higher-sort_order delta items)
      case
        when es.depth = 0 then array[es.root_sec_sort, csi.sort_order, cs2.sort_order]
        else es.sort_path || array[csi.sort_order, cs2.sort_order]
      end as sort_path
    from expanded_sections es
    join core.checklist_section_include csi
      on csi.section_id = es.cur_sec_id
     and csi.is_active is true
    join lateral (
      select tv_cand.id, tv_cand.checklist_template_code, tv_cand.version_number
      from core.checklist_template_version tv_cand
      where tv_cand.checklist_template_code = csi.include_template_code
        and (
          (tv_cand.status = 'published' and (tv_cand.effective_from is null or tv_cand.effective_from <= current_date))
          or tv_cand.status = 'draft'
        )
      order by
        case when tv_cand.status = 'published' then 0 else 1 end,
        tv_cand.effective_from desc nulls last,
        tv_cand.version_number desc
      limit 1
    ) tv2 on true
    join core.checklist_section cs2
      on cs2.template_version_id = tv2.id
     and cs2.code = csi.include_section_code
     and cs2.is_active is true
    where es.depth < 5
      and not ((tv2.checklist_template_code::text || ':' || cs2.code::text) = any(es.visited_keys))
  ),
  raw_items as (
    select
      ci.id as item_id,
      es.root_sec_id as host_section_id,
      es.root_sec_code as sec_code,
      es.root_sec_number as sec_number,
      es.root_sec_title as sec_title,
      es.root_sec_sort as sec_sort,
      ci.code as item_code,
      ci.item_number,
      ci.content as item_content,
      ci.reg_reference,
      ci.target_space_type,
      ci.target_equipment_type,
      ci.is_mandatory,
      ci.completion_stage,
      ci.sort_order as item_sort,
      es.cur_tpl_code as source_template_code,
      es.cur_ver_no as source_version_number,
      case when es.depth = 0 then 'primary'::varchar(20) else 'inherited'::varchar(20) end as scope_origin,
      es.depth,
      case
        when es.depth = 0 then array[es.root_sec_sort, ci.sort_order, ci.item_number, ci.id]
        else es.sort_path || array[ci.sort_order, ci.item_number, ci.id]
      end as full_sort_path
    from expanded_sections es
    join core.checklist_item ci
      on ci.section_id = es.cur_sec_id
     and ci.is_active is true
    where ci.code is null
       or not (ci.code = any(es.excluded_codes))
  ),
  deduped as (
    select distinct on (ri.host_section_id, coalesce(upper(btrim(ri.item_code)), 'ID:' || ri.item_id::text))
      ri.*
    from raw_items ri
    order by
      ri.host_section_id,
      coalesce(upper(btrim(ri.item_code)), 'ID:' || ri.item_id::text),
      ri.depth asc,
      ri.full_sort_path asc
  )
  select
    d.item_id,
    d.host_section_id,
    d.sec_code,
    d.sec_number,
    d.sec_title,
    d.sec_sort,
    d.item_code,
    d.item_number,
    d.item_content,
    d.reg_reference,
    d.target_space_type,
    d.target_equipment_type,
    d.is_mandatory,
    d.completion_stage,
    d.item_sort,
    d.source_template_code,
    d.source_version_number,
    d.scope_origin,
    (row_number() over (order by d.sec_sort, d.sec_number, d.full_sort_path, d.item_id))::integer * 10 as effective_sort_order
  from deduped d
  order by d.sec_sort, d.sec_number, d.full_sort_path, d.item_id;
$$;

-- F30: Shared entry + particular insertion helper (used by job_survey_line_initialize & job_checklist_import_catalog_items)
create function private.checklist_insert_entry_with_particulars(
  p_job_id uuid,
  p_survey_line_id uuid,
  p_job_checklist_id uuid,
  p_survey_audit_id uuid,
  p_item_id integer,
  p_ship_breakdown_node_id uuid,
  p_sec_code text,
  p_sec_number text,
  p_sec_title text,
  p_item_code text,
  p_item_content text,
  p_reg_reference text,
  p_is_mandatory boolean,
  p_completion_stage text,
  p_sort_order integer,
  p_is_applicable boolean,
  p_applicable_reason text,
  p_last_cycle_close_at timestamptz default null,
  p_allow_carry_forward boolean default false,
  p_source_template_code text default null,
  p_scope_origin text default 'primary'
)
returns table (
  entry_id bigint,
  particulars_created integer
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_prior record;
  v_has_prior boolean := false;
  v_prior_entry_id bigint;
  v_prior_remark text;
  v_prior_na_reason text;
  v_prior_completed_by uuid;
  v_prior_completed_at timestamptz;
  v_prior_carried_from_job_id uuid;
  v_entry_id bigint;
  v_part_count integer := 0;
  v_result text;
  v_outcome text;
begin
  if p_allow_carry_forward is true and p_survey_audit_id is not null then
    -- F1 + F25: Carry over ONLY from same-cycle released PARTIAL attendance, matching item_code (or item_id fallback)
    select
      pce.id as prior_entry_id,
      pce.result,
      pcr.outcome as result_outcome,
      pce.remark,
      pce.not_applicable_reason,
      coalesce(pce.completed_by, pce.recorded_by) as completed_by,
      coalesce(pce.completed_at, pce.recorded_at) as completed_at,
      coalesce(pce.carried_from_job_id, pce.job_id) as carried_from_job_id
    into v_prior
    from survey.checklist_entry pce
    join survey.survey_line psl on psl.id = pce.survey_line_id
    join survey.job_report pjr on pjr.job_id = pce.job_id and pjr.status = 'released'
    join core.checklist_result pcr on pcr.code = pce.result
    where psl.survey_audit_id = p_survey_audit_id
      and pce.job_id <> p_job_id
      and psl.execution_status = 'partial'
      and pjr.released_at > coalesce(p_last_cycle_close_at, '-infinity'::timestamptz)
      and (
        (p_item_code is not null and pce.item_code = p_item_code)
        or pce.item_id = p_item_id
      )
      and pce.ship_breakdown_node_id is not distinct from p_ship_breakdown_node_id
      and pcr.outcome in ('satisfactory', 'not_applicable')
    order by pjr.released_at desc nulls last, pce.id desc
    limit 1;
    v_has_prior := found;
  end if;

  if v_has_prior then
    v_result := v_prior.result;
    v_outcome := v_prior.result_outcome;
    v_prior_entry_id := v_prior.prior_entry_id;
    v_prior_remark := v_prior.remark;
    v_prior_na_reason := v_prior.not_applicable_reason;
    v_prior_completed_by := v_prior.completed_by;
    v_prior_completed_at := v_prior.completed_at;
    v_prior_carried_from_job_id := v_prior.carried_from_job_id;
  elsif coalesce(p_is_applicable, true) then
    v_result := 'N';
    v_outcome := 'not_examined';
  else
    v_result := 'NA';
    v_outcome := 'not_applicable';
  end if;

  insert into survey.checklist_entry (
    job_id, survey_line_id, job_checklist_id, survey_audit_id, item_id, ship_breakdown_node_id,
    is_ad_hoc, section_code, section_number, section_title, item_code, item_content,
    reg_reference, is_mandatory, completion_stage, sort_order, is_applicable, applicable_reason,
    result, result_outcome, remark, not_applicable_reason, completed_by, completed_at, carried_from_job_id,
    source_template_code, scope_origin,
    recorded_by, updated_by
  ) values (
    p_job_id, p_survey_line_id, p_job_checklist_id, p_survey_audit_id, p_item_id, p_ship_breakdown_node_id,
    false, p_sec_code, p_sec_number, p_sec_title, p_item_code, p_item_content,
    p_reg_reference, p_is_mandatory, coalesce(p_completion_stage, 'after_approval'), p_sort_order,
    coalesce(p_is_applicable, true), p_applicable_reason,
    v_result, v_outcome,
    v_prior_remark,
    v_prior_na_reason,
    v_prior_completed_by,
    v_prior_completed_at,
    v_prior_carried_from_job_id,
    p_source_template_code, coalesce(nullif(btrim(p_scope_origin), ''), 'primary'),
    private.uid(), private.uid()
  )
  on conflict do nothing
  returning id into v_entry_id;

  if v_entry_id is not null then
    insert into survey.checklist_entry_particular (
      checklist_entry_id, source_particular_id, ship_breakdown_node_id,
      attr_key, attr_title, data_type, unit, selection_options,
      min_value, max_value, is_required, sort_order, attr_result, updated_by
    )
    select
      v_entry_id, p.id, p_ship_breakdown_node_id,
      p.attr_key, p.attr_title, p.data_type, p.unit, p.selection_options,
      p.min_value, p.max_value, p.is_required, p.sort_order,
      case
        when v_prior_entry_id is not null then (
          select pp.attr_result from survey.checklist_entry_particular pp
           where pp.checklist_entry_id = v_prior_entry_id
             and pp.attr_key = p.attr_key
           limit 1
        )
        when p.is_required is true then null
        else p.default_value
      end,
      private.uid()
    from core.checklist_item_particular p
    where p.checklist_item_id = p_item_id
    order by p.sort_order, p.id;
    get diagnostics v_part_count = row_count;
  end if;

  return query select v_entry_id, v_part_count;
end;
$$;

revoke all on function private.assert_template_version_draft() from public;
revoke all on function private.evaluate_item_applicability(integer, uuid, text, integer) from public;
revoke all on function private.validate_particular_value(text, jsonb, text) from public;
revoke all on function private.resolve_checklist_version_items(uuid) from public;
revoke all on function private.checklist_insert_entry_with_particulars(uuid, uuid, uuid, uuid, integer, uuid, text, text, text, text, text, text, boolean, text, integer, boolean, text, timestamptz, boolean, text, text) from public;

revoke all on function private.certificate_endorsement_slot_error(uuid, uuid, uuid, text, text, smallint) from public;

-- ----- source: db/src/private/48_flag_delegation.sql -----

-- =============================================================================
-- ADR-0041: Flag Delegation 3-Grid Authorization Matrix
-- Private resolvers (certificate, survey, plan), immutability guard,
-- clean-document guard, and immutable evaluation ledger writer.
-- =============================================================================

create function private.block_flag_evaluation_mutation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'immutable_evaluation_ledger: fleet.flag_authorization_evaluation rows cannot be updated or deleted'
    using errcode = '42501';
end;
$$;
revoke all on function private.block_flag_evaluation_mutation() from public;

create function private.assert_clean_source_document(p_document_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_doc_status text;
  v_has_clean boolean;
begin
  if p_document_id is null then
    return;
  end if;

  select d.status
    into v_doc_status
    from core.document d
   where d.id = p_document_id;

  if not found then
    raise exception 'source_document_not_found: document % does not exist', p_document_id
      using errcode = '22023';
  end if;

  if v_doc_status <> 'active' then
    raise exception 'source_document_not_active: document % has status %', p_document_id, v_doc_status
      using errcode = '22023';
  end if;

  select exists (
    select 1
      from core.document_version dv
     where dv.document_id = p_document_id
       and dv.scan_status = 'clean'
  ) into v_has_clean;

  if not v_has_clean then
    raise exception 'source_document_not_clean: document % has no malware-scanned clean version', p_document_id
      using errcode = '42501';
  end if;
end;
$$;
revoke all on function private.assert_clean_source_document(uuid) from public;

-- Map survey.certificate_line action/validity/category to a matrix operation key.
create function private.map_certificate_line_operation(
  p_action_code text,
  p_validity_type text,
  p_category text default null
)
returns text
language sql
immutable
as $$
  select case
    when p_action_code in ('EN', 'S') then 'endorse'
    when p_action_code = 'EX' then 'extend'
    when p_validity_type = 'C' then 'conditional'
    when p_validity_type in ('I', 'S') then 'short_term'
    else 'full_term'
  end;
$$;
revoke all on function private.map_certificate_line_operation(text, text, text) from public;

-- Validate canonical certificate matrix operation codes (strict; no legacy aliases).
create function private.normalize_cert_matrix_operation(p_operation_code text)
returns text
language plpgsql
immutable
as $$
begin
  if p_operation_code in ('full_term', 'short_term', 'conditional', 'endorse', 'extend', 'exemption') then
    return p_operation_code;
  end if;
  raise exception 'invalid_operation_code' using errcode = '22023';
end;
$$;
revoke all on function private.normalize_cert_matrix_operation(text) from public;

-- Check individual personnel flag authorization (qual.flag_authorization),
-- enforcing scope_codes when non-empty (empty scope_codes = all statutory scopes for the flag).
create function private.check_personnel_flag_authorization(
  p_personnel_user_id uuid,
  p_flag_code text,
  p_effective_at timestamptz,
  p_scope_code text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from qual.flag_authorization fa
     where fa.user_id = p_personnel_user_id
       and fa.authority_kind = 'flag_state'
       and fa.flag_code = upper(trim(p_flag_code))
       and fa.status = 'active'
       and fa.revoked_at is null
       and fa.valid @> p_effective_at
       and (
         cardinality(fa.scope_codes) = 0
         or nullif(upper(trim(coalesce(p_scope_code, ''))), '') is null
         or upper(trim(p_scope_code)) = any(fa.scope_codes)
         or exists (
           select 1
             from qual.matrix_row mr
            where mr.active
              and mr.code = any(fa.scope_codes)
              and (
                upper(coalesce(mr.certificate_type_code, '')) = upper(trim(p_scope_code))
                or upper(trim(p_scope_code)) = any(mr.survey_catalog_codes)
              )
         )
       )
  );
$$;
revoke all on function private.check_personnel_flag_authorization(uuid, text, timestamptz, text) from public;

-- =============================================================================
-- 1. Certificate Authorization Resolver (Grid 1: core.flag_cert_matrix)
-- =============================================================================
create function private.resolve_certificate_issuance_policy(
  p_ship_id uuid,
  p_cert_code text,
  p_operation_code text,
  p_effective_at timestamptz default now(),
  p_personnel_user_id uuid default null,
  p_context jsonb default '{}'::jsonb,
  p_lock_for_share boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_eff timestamptz := coalesce(p_effective_at, now());
  v_ctx jsonb := coalesce(p_context, '{}'::jsonb);
  v_op text := private.normalize_cert_matrix_operation(coalesce(p_operation_code, 'full_term'));
  v_ship record;
  v_input_snapshot jsonb;

  v_inst core.ro_delegation_instrument;
  v_inst_count integer := 0;

  v_row core.flag_cert_matrix;
  v_auth_level text;
  v_outcome text;
  v_conv_code text;
  v_conv core.flag_convention_applicability;
  v_conv_count integer := 0;

  v_case_auth fleet.flag_case_authorization;
  v_personnel_ok boolean := null;
  v_max_validity integer := null;
begin
  select s.id, s.flag_code, s.gross_tonnage, s.length, s.keel_laid_date, s.imo_number, s.name
    into v_ship
    from fleet.ship s
   where s.id = p_ship_id;

  if not found then
    return jsonb_build_object(
      'eval_scope', 'certificate',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'ship_not_found',
      'reason_detail', format('Ship %s was not found.', p_ship_id),
      'ship_id', p_ship_id,
      'cert_code', p_cert_code,
      'operation_code', v_op,
      'input_snapshot_json', jsonb_build_object('ship_id', p_ship_id, 'cert_code', p_cert_code, 'operation_code', v_op, 'effective_at', v_eff)
    );
  end if;

  if nullif(upper(btrim(coalesce(v_ctx->>'flag_code', ''))), '') is not null then
    v_ship.flag_code := upper(btrim(v_ctx->>'flag_code'));
  end if;

  if v_ship.flag_code is null then
    return jsonb_build_object(
      'eval_scope', 'certificate',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'flag_not_declared',
      'reason_detail', format('Ship %s has no declared flag.', v_ship.id),
      'ship_id', v_ship.id,
      'cert_code', p_cert_code,
      'operation_code', v_op
    );
  end if;

  v_input_snapshot := jsonb_build_object(
    'eval_scope', 'certificate',
    'ship_id', v_ship.id,
    'imo_number', v_ship.imo_number,
    'ship_name', v_ship.name,
    'flag_code', v_ship.flag_code,
    'type_iacs', private.ship_primary_type_iacs(v_ship.id),
    'type_mms', private.ship_primary_type_mms(v_ship.id),
    'types_iacs', to_jsonb(private.ship_all_types_iacs(v_ship.id)),
    'types_mms', to_jsonb(private.ship_all_types_mms(v_ship.id)),
    'gross_tonnage', v_ship.gross_tonnage,
    'length', v_ship.length,
    'keel_laid_date', v_ship.keel_laid_date,
    'cert_code', p_cert_code,
    'operation_code', v_op,
    'effective_at', v_eff,
    'personnel_user_id', p_personnel_user_id,
    'context', v_ctx
  );

  if p_lock_for_share then
    perform 1
      from core.ro_delegation_instrument i
     where i.flag_code = v_ship.flag_code
       and i.status = 'active'
       and i.effective_period @> v_eff
       for share;
  end if;

  select count(*)
    into v_inst_count
    from core.ro_delegation_instrument i
   where i.flag_code = v_ship.flag_code
     and i.status = 'active'
     and i.effective_period @> v_eff;

  if v_inst_count > 1 then
    return jsonb_build_object(
      'eval_scope', 'certificate',
      'decision', 'UNDETERMINED',
      'reason_code', 'overlapping_delegation_instruments',
      'reason_detail', format('Multiple active RO delegation instruments overlap for flag %s at %s.', v_ship.flag_code, v_eff),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', p_cert_code,
      'operation_code', v_op,
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  if v_inst_count = 0 then
    return jsonb_build_object(
      'eval_scope', 'certificate',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'no_active_delegation_instrument',
      'reason_detail', format('No active RO delegation agreement exists for flag %s at %s.', v_ship.flag_code, v_eff),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', p_cert_code,
      'operation_code', v_op,
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  select i.*
    into v_inst
    from core.ro_delegation_instrument i
   where i.flag_code = v_ship.flag_code
     and i.status = 'active'
     and i.effective_period @> v_eff
   limit 1;

  select m.*
    into v_row
    from core.flag_cert_matrix m
   where m.instrument_id = v_inst.id
     and m.cert_code = p_cert_code;

  if not found then
    return jsonb_build_object(
      'eval_scope', 'certificate',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'cert_not_in_matrix',
      'reason_detail', format('Certificate %s is not configured in the active authorization matrix for flag %s (%s).', p_cert_code, v_ship.flag_code, v_inst.reference_no),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', p_cert_code,
      'operation_code', v_op,
      'instrument_id', v_inst.id,
      'instrument_version', v_inst.version_no,
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  -- Optional vessel scope guardrails on the matrix row (multi-type aware)
  if (v_row.ship_type_iacs is not null and not (upper(btrim(v_row.ship_type_iacs)) = any (private.ship_all_types_iacs(v_ship.id))))
     or (v_row.min_gt is not null and (v_ship.gross_tonnage is null or v_ship.gross_tonnage < v_row.min_gt))
     or (v_row.max_gt is not null and (v_ship.gross_tonnage is null or v_ship.gross_tonnage > v_row.max_gt))
  then
    return jsonb_build_object(
      'eval_scope', 'certificate',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'vessel_outside_matrix_scope',
      'reason_detail', format('Vessel %s (GT %s, types %s) falls outside the matrix scope for %s under flag %s.', v_ship.name, coalesce(v_ship.gross_tonnage::text, 'N/A'), coalesce(array_to_string(private.ship_all_types_iacs(v_ship.id), '/'), 'N/A'), p_cert_code, v_ship.flag_code),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', p_cert_code,
      'operation_code', v_op,
      'instrument_id', v_inst.id,
      'instrument_version', v_inst.version_no,
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  v_auth_level := case v_op
    when 'full_term' then v_row.full_term_auth
    when 'short_term' then v_row.short_term_auth
    when 'conditional' then v_row.conditional_auth
    when 'endorse' then v_row.endorse_auth
    when 'extend' then v_row.extend_auth
    when 'exemption' then v_row.exemption_auth
    else 'none'
  end;

  v_outcome := case
    when v_auth_level = 'admin_only' then 'SURVEY_RECOMMENDATION'
    when v_op = 'exemption' and v_row.document_outcome_code = 'CONVENTION_CERT' then 'EXEMPTION_CERT'
    else v_row.document_outcome_code
  end;

  v_max_validity := v_row.max_validity_months;
  select coalesce(v_row.convention_code, ct.convention_code)
    into v_conv_code
    from core.certificate_type ct
   where ct.code = p_cert_code;

  if v_auth_level = 'none' then
    return jsonb_build_object(
      'eval_scope', 'certificate',
      'decision', 'NOT_AUTHORIZED',
      'auth_level', v_auth_level,
      'reason_code', 'action_not_authorized',
      'reason_detail', format('Operation %s on %s is set to None in flag %s authorization matrix (%s).', v_op, p_cert_code, v_ship.flag_code, v_inst.reference_no),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', p_cert_code,
      'convention_code', v_conv_code,
      'operation_code', v_op,
      'document_outcome_code', v_outcome,
      'instrument_id', v_inst.id,
      'instrument_version', v_inst.version_no,
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  -- Silent IMO convention applicability guardrail for CONVENTION_CERT
  if v_outcome = 'CONVENTION_CERT' and v_conv_code is not null then
    select count(*)
      into v_conv_count
      from core.flag_convention_applicability fca
     where fca.flag_code = v_ship.flag_code
       and fca.convention_code = v_conv_code
       and fca.status = 'active'
       and fca.effective_period @> v_eff;

    if v_conv_count > 1 then
      return jsonb_build_object(
        'eval_scope', 'certificate',
        'decision', 'UNDETERMINED',
        'auth_level', v_auth_level,
        'reason_code', 'overlapping_convention_applicability',
        'reason_detail', format('Multiple active %s convention records overlap for flag %s.', v_conv_code, v_ship.flag_code),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', p_cert_code,
        'convention_code', v_conv_code,
        'operation_code', v_op,
        'document_outcome_code', v_outcome,
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'input_snapshot_json', v_input_snapshot
      );
    end if;

    if v_conv_count = 0 then
      return jsonb_build_object(
        'eval_scope', 'certificate',
        'decision', 'NOT_AUTHORIZED',
        'auth_level', v_auth_level,
        'reason_code', 'convention_status_unknown',
        'reason_detail', format('No active %s ratification record exists for flag %s; cannot issue CONVENTION_CERT.', v_conv_code, v_ship.flag_code),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', p_cert_code,
        'convention_code', v_conv_code,
        'operation_code', v_op,
        'document_outcome_code', v_outcome,
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'input_snapshot_json', v_input_snapshot
      );
    end if;

    select fca.*
      into v_conv
      from core.flag_convention_applicability fca
     where fca.flag_code = v_ship.flag_code
       and fca.convention_code = v_conv_code
       and fca.status = 'active'
       and fca.effective_period @> v_eff
     limit 1;

    if v_conv.party_status not in ('party', 'territorial_extension') then
      return jsonb_build_object(
        'eval_scope', 'certificate',
        'decision', 'NOT_AUTHORIZED',
        'auth_level', v_auth_level,
        'reason_code', 'flag_not_convention_party',
        'reason_detail', format('Flag %s has party_status=%s for %s; CONVENTION_CERT is blocked (use SOC in the certificate matrix instead).', v_ship.flag_code, v_conv.party_status, v_conv_code),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', p_cert_code,
        'convention_code', v_conv_code,
        'convention_applicability_id', v_conv.id,
        'operation_code', v_op,
        'document_outcome_code', v_outcome,
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'input_snapshot_json', v_input_snapshot
      );
    end if;
  end if;

  -- Case-by-case authorization lookup
  if v_auth_level = 'case_by_case' then
    select a.*
      into v_case_auth
      from fleet.flag_case_authorization a
     where a.ship_id = v_ship.id
       and a.flag_code = v_ship.flag_code
       and a.auth_scope = 'certificate'
       and a.cert_code = p_cert_code
       and (a.operation_code is null or a.operation_code = v_op)
       and a.status = 'active'
       and a.effective_period @> v_eff
     order by a.approved_at desc nulls last, a.created_at desc
     limit 1;

    if not found then
      return jsonb_build_object(
        'eval_scope', 'certificate',
        'decision', 'APPROVAL_REQUIRED',
        'auth_level', v_auth_level,
        'reason_code', 'case_by_case_authorization_required',
        'reason_detail', format('Flag %s requires vessel-specific Flag Administration authorization for %s (%s).', v_ship.flag_code, p_cert_code, v_op),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', p_cert_code,
        'convention_code', v_conv_code,
        'convention_applicability_id', v_conv.id,
        'operation_code', v_op,
        'document_outcome_code', v_outcome,
        'template_code', v_row.template_code,
        'max_validity_months', v_max_validity,
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'input_snapshot_json', v_input_snapshot
      );
    end if;

    if v_case_auth.max_validity_months is not null then
      v_max_validity := least(coalesce(v_max_validity, v_case_auth.max_validity_months), v_case_auth.max_validity_months);
    end if;
  end if;

  -- Independent individual personnel flag authorization check (with scope enforcement)
  if p_personnel_user_id is not null then
    v_personnel_ok := private.check_personnel_flag_authorization(p_personnel_user_id, v_ship.flag_code, v_eff, p_cert_code);
    if not v_personnel_ok then
      return jsonb_build_object(
        'eval_scope', 'certificate',
        'decision', 'NOT_AUTHORIZED',
        'auth_level', v_auth_level,
        'reason_code', 'personnel_not_authorized_for_flag',
        'reason_detail', format('Personnel %s does not hold an active individual flag authorization for flag %s (scope: %s).', p_personnel_user_id, v_ship.flag_code, p_cert_code),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', p_cert_code,
        'convention_code', v_conv_code,
        'convention_applicability_id', v_conv.id,
        'operation_code', v_op,
        'document_outcome_code', v_outcome,
        'template_code', v_row.template_code,
        'max_validity_months', v_max_validity,
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'case_authorization_id', v_case_auth.id,
        'personnel_user_id', p_personnel_user_id,
        'personnel_authorized', false,
        'input_snapshot_json', v_input_snapshot
      );
    end if;
  end if;

  return jsonb_build_object(
    'eval_scope', 'certificate',
    'decision', 'AUTHORIZED',
    'auth_level', v_auth_level,
    'reason_code', case
      when v_auth_level = 'admin_only' then 'admin_only_survey_recommendation'
      when v_auth_level = 'case_by_case' then 'authorized_by_case_authorization'
      else 'authorized_by_cert_matrix'
    end,
    'reason_detail', case
      when v_auth_level = 'admin_only' then format('Flag %s retains certificate issuance (%s); RO submits survey recommendation to Administration.', v_ship.flag_code, v_inst.reference_no)
      when v_auth_level = 'case_by_case' then format('Authorized under flag %s case authorization %s (%s).', v_ship.flag_code, v_case_auth.reference_no, v_outcome)
      else format('Authorized under flag %s agreement %s to issue %s (%s).', v_ship.flag_code, v_inst.reference_no, v_outcome, v_op)
    end,
    'ship_id', v_ship.id,
    'flag_code', v_ship.flag_code,
    'cert_code', p_cert_code,
    'convention_code', v_conv_code,
    'convention_applicability_id', v_conv.id,
    'operation_code', v_op,
    'document_outcome_code', v_outcome,
    'template_code', v_row.template_code,
    'max_validity_months', v_max_validity,
    'instrument_id', v_inst.id,
    'instrument_version', v_inst.version_no,
    'case_authorization_id', v_case_auth.id,
    'personnel_user_id', p_personnel_user_id,
    'personnel_authorized', v_personnel_ok,
    'input_snapshot_json', v_input_snapshot
  );
end;
$$;
revoke all on function private.resolve_certificate_issuance_policy(uuid, text, text, timestamptz, uuid, jsonb, boolean) from public;

-- =============================================================================
-- 2. Survey & Audit Authorization Resolver (Grid 2: core.flag_survey_matrix)
-- =============================================================================
create function private.resolve_survey_authorization(
  p_ship_id uuid,
  p_survey_catalog_id integer,
  p_effective_at timestamptz default now(),
  p_personnel_user_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_eff timestamptz := coalesce(p_effective_at, now());
  v_ship record;
  v_cat core.survey_audit_catalog;
  v_inst core.ro_delegation_instrument;
  v_inst_count integer := 0;
  v_row core.flag_survey_matrix;
  v_case_auth fleet.flag_case_authorization;
  v_personnel_ok boolean := null;
  v_input_snapshot jsonb;
begin
  select s.id, s.flag_code, s.imo_number, s.name
    into v_ship
    from fleet.ship s
   where s.id = p_ship_id;

  if not found then
    return jsonb_build_object(
      'eval_scope', 'survey',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'ship_not_found',
      'reason_detail', format('Ship %s was not found.', p_ship_id),
      'ship_id', p_ship_id,
      'survey_catalog_id', p_survey_catalog_id,
      'operation_code', 'survey'
    );
  end if;

  if v_ship.flag_code is null then
    return jsonb_build_object(
      'eval_scope', 'survey',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'flag_not_declared',
      'reason_detail', format('Ship %s has no declared flag.', v_ship.id),
      'ship_id', v_ship.id,
      'survey_catalog_id', p_survey_catalog_id,
      'operation_code', 'survey'
    );
  end if;

  select * into v_cat from core.survey_audit_catalog where id = p_survey_catalog_id;
  if not found then
    return jsonb_build_object(
      'eval_scope', 'survey',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'survey_catalog_not_found',
      'reason_detail', format('Survey catalog item %s was not found.', p_survey_catalog_id),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'survey_catalog_id', p_survey_catalog_id,
      'operation_code', 'survey'
    );
  end if;

  v_input_snapshot := jsonb_build_object(
    'eval_scope', 'survey',
    'ship_id', v_ship.id,
    'flag_code', v_ship.flag_code,
    'survey_catalog_id', v_cat.id,
    'survey_catalog_code', v_cat.code,
    'cert_code', v_cat.certificate_type_code,
    'effective_at', v_eff,
    'personnel_user_id', p_personnel_user_id
  );

  select count(*)
    into v_inst_count
    from core.ro_delegation_instrument i
   where i.flag_code = v_ship.flag_code
     and i.status = 'active'
     and i.effective_period @> v_eff;

  if v_inst_count > 1 then
    return jsonb_build_object(
      'eval_scope', 'survey',
      'decision', 'UNDETERMINED',
      'reason_code', 'overlapping_delegation_instruments',
      'reason_detail', format('Multiple active RO delegation instruments overlap for flag %s.', v_ship.flag_code),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', v_cat.certificate_type_code,
      'survey_catalog_id', v_cat.id,
      'operation_code', 'survey',
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  if v_inst_count = 0 then
    return jsonb_build_object(
      'eval_scope', 'survey',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'no_active_delegation_instrument',
      'reason_detail', format('No active RO delegation agreement exists for flag %s.', v_ship.flag_code),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', v_cat.certificate_type_code,
      'survey_catalog_id', v_cat.id,
      'operation_code', 'survey',
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  select i.* into v_inst
    from core.ro_delegation_instrument i
   where i.flag_code = v_ship.flag_code
     and i.status = 'active'
     and i.effective_period @> v_eff
   limit 1;

  select m.* into v_row
    from core.flag_survey_matrix m
   where m.instrument_id = v_inst.id
     and m.survey_catalog_id = v_cat.id;

  if not found or v_row.auth_level = 'none' then
    return jsonb_build_object(
      'eval_scope', 'survey',
      'decision', 'NOT_AUTHORIZED',
      'auth_level', coalesce(v_row.auth_level, 'none'),
      'reason_code', 'survey_not_authorized',
      'reason_detail', format('Survey %s (%s) is not authorized in flag %s survey matrix (%s).', v_cat.code, v_cat.name, v_ship.flag_code, v_inst.reference_no),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', v_cat.certificate_type_code,
      'survey_catalog_id', v_cat.id,
      'operation_code', 'survey',
      'instrument_id', v_inst.id,
      'instrument_version', v_inst.version_no,
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  if v_row.auth_level = 'case_by_case' then
    select a.* into v_case_auth
      from fleet.flag_case_authorization a
     where a.ship_id = v_ship.id
       and a.flag_code = v_ship.flag_code
       and a.auth_scope = 'survey'
       and a.survey_catalog_id = v_cat.id
       and a.status = 'active'
       and a.effective_period @> v_eff
     order by a.approved_at desc nulls last, a.created_at desc
     limit 1;

    if not found then
      return jsonb_build_object(
        'eval_scope', 'survey',
        'decision', 'APPROVAL_REQUIRED',
        'auth_level', v_row.auth_level,
        'reason_code', 'case_by_case_authorization_required',
        'reason_detail', format('Flag %s requires vessel-specific authorization to perform survey %s.', v_ship.flag_code, v_cat.code),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', v_cat.certificate_type_code,
        'survey_catalog_id', v_cat.id,
        'operation_code', 'survey',
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'input_snapshot_json', v_input_snapshot
      );
    end if;
  end if;

  if p_personnel_user_id is not null then
    v_personnel_ok := private.check_personnel_flag_authorization(
      p_personnel_user_id, v_ship.flag_code, v_eff, coalesce(v_cat.certificate_type_code, v_cat.code)
    );
    if not v_personnel_ok then
      return jsonb_build_object(
        'eval_scope', 'survey',
        'decision', 'NOT_AUTHORIZED',
        'auth_level', v_row.auth_level,
        'reason_code', 'personnel_not_authorized_for_flag',
        'reason_detail', format('Personnel %s does not hold an active individual flag authorization for flag %s (scope: %s).', p_personnel_user_id, v_ship.flag_code, coalesce(v_cat.certificate_type_code, v_cat.code)),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', v_cat.certificate_type_code,
        'survey_catalog_id', v_cat.id,
        'operation_code', 'survey',
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'case_authorization_id', v_case_auth.id,
        'personnel_user_id', p_personnel_user_id,
        'personnel_authorized', false,
        'input_snapshot_json', v_input_snapshot
      );
    end if;
  end if;

  return jsonb_build_object(
    'eval_scope', 'survey',
    'decision', 'AUTHORIZED',
    'auth_level', v_row.auth_level,
    'reason_code', case when v_row.auth_level = 'case_by_case' then 'authorized_by_case_authorization' else 'authorized_by_survey_matrix' end,
    'reason_detail', format('Authorized to conduct survey %s (%s) under flag %s agreement %s.', v_cat.code, v_cat.name, v_ship.flag_code, v_inst.reference_no),
    'ship_id', v_ship.id,
    'flag_code', v_ship.flag_code,
    'cert_code', v_cat.certificate_type_code,
    'survey_catalog_id', v_cat.id,
    'operation_code', 'survey',
    'instrument_id', v_inst.id,
    'instrument_version', v_inst.version_no,
    'case_authorization_id', v_case_auth.id,
    'personnel_user_id', p_personnel_user_id,
    'personnel_authorized', v_personnel_ok,
    'input_snapshot_json', v_input_snapshot
  );
end;
$$;
revoke all on function private.resolve_survey_authorization(uuid, integer, timestamptz, uuid) from public;

-- =============================================================================
-- 3. Drawings / Plan Approval Authorization Resolver (Grid 3: core.flag_plan_matrix)
-- =============================================================================
create function private.resolve_plan_authorization(
  p_ship_id uuid,
  p_plan_type_code text,
  p_effective_at timestamptz default now(),
  p_personnel_user_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_eff timestamptz := coalesce(p_effective_at, now());
  v_ship record;
  v_plan core.plan_approval_type;
  v_inst core.ro_delegation_instrument;
  v_inst_count integer := 0;
  v_row core.flag_plan_matrix;
  v_case_auth fleet.flag_case_authorization;
  v_personnel_ok boolean := null;
  v_input_snapshot jsonb;
begin
  select s.id, s.flag_code, s.imo_number, s.name
    into v_ship
    from fleet.ship s
   where s.id = p_ship_id;

  if not found then
    return jsonb_build_object(
      'eval_scope', 'plan',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'ship_not_found',
      'reason_detail', format('Ship %s was not found.', p_ship_id),
      'ship_id', p_ship_id,
      'plan_type_code', p_plan_type_code,
      'operation_code', 'plan_approval'
    );
  end if;

  if v_ship.flag_code is null then
    return jsonb_build_object(
      'eval_scope', 'plan',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'flag_not_declared',
      'reason_detail', format('Ship %s has no declared flag.', v_ship.id),
      'ship_id', v_ship.id,
      'plan_type_code', p_plan_type_code,
      'operation_code', 'plan_approval'
    );
  end if;

  select * into v_plan from core.plan_approval_type where code = p_plan_type_code;
  if not found then
    return jsonb_build_object(
      'eval_scope', 'plan',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'plan_type_not_found',
      'reason_detail', format('Plan approval type %s was not found.', p_plan_type_code),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'plan_type_code', p_plan_type_code,
      'operation_code', 'plan_approval'
    );
  end if;

  v_input_snapshot := jsonb_build_object(
    'eval_scope', 'plan',
    'ship_id', v_ship.id,
    'flag_code', v_ship.flag_code,
    'plan_type_code', v_plan.code,
    'cert_code', v_plan.certificate_type_code,
    'effective_at', v_eff,
    'personnel_user_id', p_personnel_user_id
  );

  select count(*)
    into v_inst_count
    from core.ro_delegation_instrument i
   where i.flag_code = v_ship.flag_code
     and i.status = 'active'
     and i.effective_period @> v_eff;

  if v_inst_count > 1 then
    return jsonb_build_object(
      'eval_scope', 'plan',
      'decision', 'UNDETERMINED',
      'reason_code', 'overlapping_delegation_instruments',
      'reason_detail', format('Multiple active RO delegation instruments overlap for flag %s.', v_ship.flag_code),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', v_plan.certificate_type_code,
      'plan_type_code', v_plan.code,
      'operation_code', 'plan_approval',
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  if v_inst_count = 0 then
    return jsonb_build_object(
      'eval_scope', 'plan',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'no_active_delegation_instrument',
      'reason_detail', format('No active RO delegation agreement exists for flag %s.', v_ship.flag_code),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', v_plan.certificate_type_code,
      'plan_type_code', v_plan.code,
      'operation_code', 'plan_approval',
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  select i.* into v_inst
    from core.ro_delegation_instrument i
   where i.flag_code = v_ship.flag_code
     and i.status = 'active'
     and i.effective_period @> v_eff
   limit 1;

  select m.* into v_row
    from core.flag_plan_matrix m
   where m.instrument_id = v_inst.id
     and m.plan_type_code = v_plan.code;

  if not found or v_row.auth_level = 'none' then
    return jsonb_build_object(
      'eval_scope', 'plan',
      'decision', 'NOT_AUTHORIZED',
      'auth_level', coalesce(v_row.auth_level, 'none'),
      'reason_code', 'plan_not_authorized',
      'reason_detail', format('Plan approval for %s (%s) is not authorized in flag %s plan matrix (%s).', v_plan.code, v_plan.name, v_ship.flag_code, v_inst.reference_no),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', v_plan.certificate_type_code,
      'plan_type_code', v_plan.code,
      'operation_code', 'plan_approval',
      'instrument_id', v_inst.id,
      'instrument_version', v_inst.version_no,
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  if v_row.auth_level = 'case_by_case' then
    select a.* into v_case_auth
      from fleet.flag_case_authorization a
     where a.ship_id = v_ship.id
       and a.flag_code = v_ship.flag_code
       and a.auth_scope = 'plan'
       and a.plan_type_code = v_plan.code
       and a.status = 'active'
       and a.effective_period @> v_eff
     order by a.approved_at desc nulls last, a.created_at desc
     limit 1;

    if not found then
      return jsonb_build_object(
        'eval_scope', 'plan',
        'decision', 'APPROVAL_REQUIRED',
        'auth_level', v_row.auth_level,
        'reason_code', 'case_by_case_authorization_required',
        'reason_detail', format('Flag %s requires vessel-specific authorization for %s plan approval.', v_ship.flag_code, v_plan.name),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', v_plan.certificate_type_code,
        'plan_type_code', v_plan.code,
        'operation_code', 'plan_approval',
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'input_snapshot_json', v_input_snapshot
      );
    end if;
  end if;

  if p_personnel_user_id is not null then
    v_personnel_ok := private.check_personnel_flag_authorization(
      p_personnel_user_id,
      v_ship.flag_code,
      v_eff,
      coalesce(case when v_plan.category = 'cyber_resilience' then 'PA_CYBER' end, v_plan.certificate_type_code, v_plan.code)
    );
    if not v_personnel_ok then
      return jsonb_build_object(
        'eval_scope', 'plan',
        'decision', 'NOT_AUTHORIZED',
        'auth_level', v_row.auth_level,
        'reason_code', 'personnel_not_authorized_for_flag',
        'reason_detail', format('Personnel %s does not hold an active individual flag authorization for flag %s (scope: %s).', p_personnel_user_id, v_ship.flag_code, coalesce(case when v_plan.category = 'cyber_resilience' then 'PA_CYBER' end, v_plan.certificate_type_code, v_plan.code)),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', v_plan.certificate_type_code,
        'plan_type_code', v_plan.code,
        'operation_code', 'plan_approval',
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'case_authorization_id', v_case_auth.id,
        'personnel_user_id', p_personnel_user_id,
        'personnel_authorized', false,
        'input_snapshot_json', v_input_snapshot
      );
    end if;
  end if;

  return jsonb_build_object(
    'eval_scope', 'plan',
    'decision', 'AUTHORIZED',
    'auth_level', v_row.auth_level,
    'reason_code', case
      when v_row.auth_level = 'review_and_recommend' then 'authorized_review_and_recommend'
      when v_row.auth_level = 'case_by_case' then 'authorized_by_case_authorization'
      else 'authorized_by_plan_matrix'
    end,
    'reason_detail', case
      when v_row.auth_level = 'review_and_recommend' then format('Authorized to review %s and submit recommendation to flag %s (%s).', v_plan.name, v_ship.flag_code, v_inst.reference_no)
      else format('Authorized for full approval of %s under flag %s agreement %s.', v_plan.name, v_ship.flag_code, v_inst.reference_no)
    end,
    'ship_id', v_ship.id,
    'flag_code', v_ship.flag_code,
    'cert_code', v_plan.certificate_type_code,
    'plan_type_code', v_plan.code,
    'operation_code', 'plan_approval',
    'instrument_id', v_inst.id,
    'instrument_version', v_inst.version_no,
    'case_authorization_id', v_case_auth.id,
    'personnel_user_id', p_personnel_user_id,
    'personnel_authorized', v_personnel_ok,
    'input_snapshot_json', v_input_snapshot
  );
end;
$$;
revoke all on function private.resolve_plan_authorization(uuid, text, timestamptz, uuid) from public;

-- =============================================================================
-- 4. Immutable Evaluation Ledger Recorder
-- =============================================================================
create function private.record_flag_authorization_evaluation(
  p_eval jsonb,
  p_job_id uuid default null,
  p_certificate_line_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  insert into fleet.flag_authorization_evaluation (
    ship_id,
    flag_code,
    eval_scope,
    cert_code,
    survey_catalog_id,
    plan_type_code,
    convention_code,
    operation_code,
    decision,
    auth_level,
    document_outcome_code,
    template_code,
    max_validity_months,
    instrument_id,
    instrument_version,
    case_authorization_id,
    convention_applicability_id,
    personnel_user_id,
    personnel_authorized,
    reason_code,
    reason_detail,
    input_snapshot_json,
    evaluated_by,
    job_id,
    certificate_line_id
  ) values (
    (p_eval->>'ship_id')::uuid,
    p_eval->>'flag_code',
    coalesce(p_eval->>'eval_scope', 'certificate'),
    p_eval->>'cert_code',
    (p_eval->>'survey_catalog_id')::integer,
    p_eval->>'plan_type_code',
    p_eval->>'convention_code',
    coalesce(p_eval->>'operation_code', 'full_term'),
    p_eval->>'decision',
    p_eval->>'auth_level',
    p_eval->>'document_outcome_code',
    p_eval->>'template_code',
    (p_eval->>'max_validity_months')::integer,
    (p_eval->>'instrument_id')::uuid,
    (p_eval->>'instrument_version')::integer,
    (p_eval->>'case_authorization_id')::uuid,
    (p_eval->>'convention_applicability_id')::uuid,
    (p_eval->>'personnel_user_id')::uuid,
    (p_eval->>'personnel_authorized')::boolean,
    coalesce(p_eval->>'reason_code', 'unknown'),
    coalesce(p_eval->>'reason_detail', ''),
    coalesce(p_eval->'input_snapshot_json', '{}'::jsonb),
    private.uid(),
    p_job_id,
    p_certificate_line_id
  )
  returning id into v_id;

  return v_id;
end;
$$;
revoke all on function private.record_flag_authorization_evaluation(jsonb, uuid, uuid) from public;

-- ----- source: db/src/private/49_retroactive_requirements.sql -----

-- =============================================================================
-- ADR-0043: Retroactive Requirements Private Engine
-- Deterministic DNF applicability evaluation, dynamic due-date computation,
-- and idempotent fleet synchronization into fleet.ship_retroactive_requirement
-- and fleet.finding_comment (finding_type = 'R').
-- =============================================================================

create function private.eval_retroactive_requirement_for_ship(
  p_ship_id uuid,
  p_req_id uuid
)
returns table (
  is_applicable boolean,
  matched_group integer,
  reason text,
  snapshot jsonb
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_ship fleet.ship;
  v_req core.retroactive_requirement;
  v_notations text[];
  v_certs text[];
  v_spaces text[];
  v_equips text[];
  v_eff_build_date date;
  v_ship_age numeric;
  v_snapshot jsonb;
  v_has_conds boolean;
  v_grp integer;
  v_grp_ok boolean;
  v_cond record;
  v_eval record;
  v_cond_ok boolean;
  v_reason text;
begin
  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    return query select false, null::integer, 'Ship not found'::text, '{}'::jsonb;
    return;
  end if;

  select * into v_req from core.retroactive_requirement where id = p_req_id;
  if not found then
    return query select false, null::integer, 'Retroactive requirement not found'::text, '{}'::jsonb;
    return;
  end if;

  select coalesce(array_agg(distinct cn.notation_code), array[]::text[])
    into v_notations
    from fleet.ship_class_notation scn
    join core.class_notation cn on cn.id = scn.notation_id
   where scn.ship_id = p_ship_id
     and scn.status = 'active';

  select coalesce(array_agg(distinct sbn.space_type), array[]::text[])
    into v_spaces
    from fleet.ship_breakdown_node sbn
   where sbn.ship_id = p_ship_id
     and sbn.status = 'active'
     and sbn.space_type is not null;

  select coalesce(array_agg(distinct sbn.equipment_type), array[]::text[])
    into v_equips
    from fleet.ship_breakdown_node sbn
   where sbn.ship_id = p_ship_id
     and sbn.status = 'active'
     and sbn.equipment_type is not null;

  select coalesce(array_agg(distinct upper(fc.cert_code)), array[]::text[])
    into v_certs
    from fleet.certificate fc
   where fc.ship_id = p_ship_id
     and fc.is_active = true
     and fc.superseded_by_id is null
     and fc.status = 'V';

  v_eff_build_date := coalesce(v_ship.build_date, case when v_ship.build_year is not null then make_date(v_ship.build_year, 1, 1) end);
  v_ship_age := case when v_eff_build_date is not null then greatest(0, extract(year from age(current_date, v_eff_build_date))::numeric) end;

  v_snapshot := jsonb_build_object(
    'imo_number', v_ship.imo_number,
    'flag_code', v_ship.flag_code,
    'type_iacs', private.ship_primary_type_iacs(p_ship_id),
    'type_mms', private.ship_primary_type_mms(p_ship_id),
    'types_iacs', to_jsonb(private.ship_all_types_iacs(p_ship_id)),
    'types_mms', to_jsonb(private.ship_all_types_mms(p_ship_id)),
    'gross_tonnage', v_ship.gross_tonnage,
    'deadweight', v_ship.deadweight,
    'length', v_ship.length,
    'length_oa', v_ship.length_oa,
    'keel_laid_date', v_ship.keel_laid_date,
    'contract_date', v_ship.contract_date,
    'build_date', v_ship.build_date,
    'ship_age_years', v_ship_age,
    'is_international_voyage', v_ship.is_international_voyage,
    'is_commercial', v_ship.is_commercial,
    'is_inland_waterway', v_ship.is_inland_waterway,
    'max_passengers', v_ship.max_passengers,
    'certified_persons_count', v_ship.certified_persons_count,
    'has_ballast_water_tanks', v_ship.has_ballast_water_tanks,
    'is_self_propelled', v_ship.is_self_propelled,
    'propulsion_power_kw', v_ship.propulsion_power_kw,
    'notations', to_jsonb(v_notations),
    'active_certificate_codes', to_jsonb(v_certs),
    'space_types', to_jsonb(v_spaces),
    'equipment_types', to_jsonb(v_equips)
  );

  -- Flag-specific requirement gate
  if v_req.flag_code is not null and v_ship.flag_code is distinct from v_req.flag_code then
    return query select false, null::integer,
      format('Ship flag %s does not match requirement flag %s', coalesce(v_ship.flag_code, 'NONE'), v_req.flag_code),
      v_snapshot;
    return;
  end if;

  select exists (
    select 1 from core.retroactive_requirement_condition c
     where c.retroactive_requirement_id = p_req_id
  ) into v_has_conds;

  if not v_has_conds then
    return query select true, 0,
      case when v_req.flag_code is not null
           then format('Applies to all vessels under flag %s', v_req.flag_code)
           else 'Applies to all active vessels (no restrictive conditions)'
      end,
      v_snapshot;
    return;
  end if;

  -- DNF evaluation: OR across distinct condition_group, AND within each group
  -- Delegates to unified private.evaluate_ship_condition (fail-closed on UNKNOWN).
  for v_grp in
    select distinct c.condition_group
      from core.retroactive_requirement_condition c
     where c.retroactive_requirement_id = p_req_id
     order by c.condition_group
  loop
    v_grp_ok := true;
    for v_cond in
      select *
        from core.retroactive_requirement_condition c
       where c.retroactive_requirement_id = p_req_id
         and c.condition_group = v_grp
       order by c.id
    loop
      select * into v_eval
        from private.evaluate_ship_condition(
          p_ship_id, v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value,
          current_date, null
        );
      if v_eval.state = 'TRUE' then
        v_cond_ok := true;
      elsif v_eval.state = 'UNKNOWN'
        and v_cond.condition_type in ('vessel_type_iacs', 'vessel_type_mms', 'flag_code')
        and v_cond.condition_operator in ('neq', 'not_in') then
        v_cond_ok := true;
      else
        v_cond_ok := false;
      end if;

      if not v_cond_ok then
        v_grp_ok := false;
        exit;
      end if;
    end loop;

    if v_grp_ok then
      v_reason := format('Matched applicability condition group %s', v_grp);
      return query select true, v_grp, v_reason, v_snapshot;
      return;
    end if;
  end loop;

  return query select false, null::integer, 'Did not match any applicability condition group'::text, v_snapshot;
end;
$$;

create function private.compute_retroactive_due_date(
  p_ship_id uuid,
  p_req_id uuid
)
returns table (
  computed_due_date date,
  due_survey_audit_id uuid
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_req core.retroactive_requirement;
  v_sa_id uuid;
  v_sa_due date;
  v_due date;
  v_has_certs boolean;
begin
  select * into v_req from core.retroactive_requirement where id = p_req_id;
  if not found then
    return query select null::date, null::uuid;
    return;
  end if;

  if v_req.due_rule_type = 'fixed_date' then
    v_due := v_req.fixed_due_date;
  elsif v_req.due_rule_type = 'immediate' then
    v_due := v_req.effective_date;
  elsif v_req.due_rule_type = 'first_survey_on_or_after' then
    select sa.id, coalesce(sa.extension_until, sa.postponement_date, sa.due_date)
      into v_sa_id, v_sa_due
      from fleet.survey_audit sa
     where sa.ship_id = p_ship_id
       and sa.is_active is true
       and sa.completed_for_cycle is false
       and sa.survey_catalog_id = v_req.due_survey_catalog_id
       and coalesce(sa.extension_until, sa.postponement_date, sa.due_date) >= v_req.effective_date
     order by coalesce(sa.extension_until, sa.postponement_date, sa.due_date) asc, sa.id asc
     limit 1;
    v_due := coalesce(v_sa_due, v_req.not_later_than_date, v_req.effective_date);
  elsif v_req.due_rule_type = 'first_survey_any_on_or_after' then
    -- IMO MSC.1/Circ.1290 "First Survey": first Annual, Intermediate, Periodical, or Renewal survey
    -- of the affected certificate(s) on or after effective_date (whichever comes first).
    select exists (
      select 1 from core.retroactive_requirement_certificate rrc
       where rrc.retroactive_requirement_id = p_req_id
    ) into v_has_certs;

    select sa.id, coalesce(sa.extension_until, sa.postponement_date, sa.due_date)
      into v_sa_id, v_sa_due
      from fleet.survey_audit sa
      join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
     where sa.ship_id = p_ship_id
       and sa.is_active is true
       and sa.completed_for_cycle is false
       and (
         sac.obligation_kind in ('annual', 'intermediate', 'periodical', 'renewal')
         or sac.survey_audit_type_code in ('A', 'In', 'P', 'R')
       )
       and (
         not v_has_certs
         or exists (
           select 1 from core.retroactive_requirement_certificate rrc
            where rrc.retroactive_requirement_id = p_req_id
              and rrc.certificate_type_code = sac.certificate_type_code
         )
       )
       and coalesce(sa.extension_until, sa.postponement_date, sa.due_date) >= v_req.effective_date
     order by coalesce(sa.extension_until, sa.postponement_date, sa.due_date) asc, sa.id asc
     limit 1;
    v_due := coalesce(v_sa_due, v_req.not_later_than_date, v_req.effective_date);
  elsif v_req.due_rule_type = 'first_intermediate_or_renewal_on_or_after' then
    -- IACS / MARPOL standard: first Intermediate or Renewal survey of the affected certificate(s)
    -- on or after effective_date (whichever comes first).
    select exists (
      select 1 from core.retroactive_requirement_certificate rrc
       where rrc.retroactive_requirement_id = p_req_id
    ) into v_has_certs;

    select sa.id, coalesce(sa.extension_until, sa.postponement_date, sa.due_date)
      into v_sa_id, v_sa_due
      from fleet.survey_audit sa
      join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
     where sa.ship_id = p_ship_id
       and sa.is_active is true
       and sa.completed_for_cycle is false
       and (
         sac.obligation_kind in ('intermediate', 'renewal')
         or sac.survey_audit_type_code in ('In', 'R')
       )
       and (
         not v_has_certs
         or exists (
           select 1 from core.retroactive_requirement_certificate rrc
            where rrc.retroactive_requirement_id = p_req_id
              and rrc.certificate_type_code = sac.certificate_type_code
         )
       )
       and coalesce(sa.extension_until, sa.postponement_date, sa.due_date) >= v_req.effective_date
     order by coalesce(sa.extension_until, sa.postponement_date, sa.due_date) asc, sa.id asc
     limit 1;
    v_due := coalesce(v_sa_due, v_req.not_later_than_date, v_req.effective_date);
  elsif v_req.due_rule_type = 'next_drydock_on_or_after' then
    select sa.id, coalesce(sa.extension_until, sa.postponement_date, sa.due_date)
      into v_sa_id, v_sa_due
      from fleet.survey_audit sa
      left join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
     where sa.ship_id = p_ship_id
       and sa.is_active is true
       and sa.completed_for_cycle is false
       and (
         sac.code in ('CL-DD', 'CL-BS', 'DD', 'BS', 'CL-IS')
         or upper(sa.description) like '%DRY%DOCK%'
         or upper(sa.description) like '%BOTTOM%'
       )
       and coalesce(sa.extension_until, sa.postponement_date, sa.due_date) >= v_req.effective_date
     order by coalesce(sa.extension_until, sa.postponement_date, sa.due_date) asc, sa.id asc
     limit 1;
    v_due := coalesce(v_sa_due, v_req.not_later_than_date, v_req.effective_date);
  else
    v_due := v_req.effective_date;
  end if;

  if v_req.not_later_than_date is not null and v_due is not null and v_due > v_req.not_later_than_date then
    v_due := v_req.not_later_than_date;
  end if;

  return query select v_due, v_sa_id;
end;
$$;

create function private.sync_ship_retroactive_requirement(
  p_ship_id uuid,
  p_req_id uuid,
  p_actor_id uuid default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := coalesce(p_actor_id, private.uid());
  v_req core.retroactive_requirement;
  v_eval record;
  v_due record;
  v_existing fleet.ship_retroactive_requirement;
  v_fc fleet.finding_comment;
  v_new_fc_id uuid;
  v_fc_status varchar(1);
  v_body text;
begin
  select * into v_req from core.retroactive_requirement where id = p_req_id;
  if not found then
    raise exception 'retroactive_requirement_not_found' using errcode = 'P0002';
  end if;

  select * into v_existing
    from fleet.ship_retroactive_requirement
   where ship_id = p_ship_id
     and retroactive_requirement_id = p_req_id
   for update;

  -- Preserve manual N/A verification or Flag exemptions
  if v_existing.id is not null and v_existing.applicability_status in ('not_applicable_verified', 'exempted') then
    return 'skipped';
  end if;

  select * into v_eval from private.eval_retroactive_requirement_for_ship(p_ship_id, p_req_id);

  if v_req.status <> 'published' or not coalesce(v_eval.is_applicable, false) then
    if v_existing.id is not null and v_existing.applicability_status = 'applicable' then
      -- Only supersede if linked finding is not already closed
      if v_existing.finding_comment_id is not null then
        select * into v_fc from fleet.finding_comment where id = v_existing.finding_comment_id;
        if found and v_fc.status = 'C' then
          return 'skipped';
        end if;
        if found and v_fc.status <> 'X' then
          update fleet.finding_comment
             set status = 'X',
                 is_active = false,
                 updated_by = v_actor,
                 updated_at = now(),
                 row_version = row_version + 1
           where id = v_fc.id;
        end if;
      end if;

      update fleet.ship_retroactive_requirement
         set applicability_status = 'superseded',
             exclusion_reason = case
               when v_req.status <> 'published' then format('Requirement status changed to %s', v_req.status)
               else v_eval.reason
             end,
             applicability_snapshot = coalesce(v_eval.snapshot, '{}'::jsonb),
             evaluated_at = now(),
             evaluated_by = v_actor,
             updated_by = v_actor,
             updated_at = now(),
             row_version = row_version + 1
       where id = v_existing.id;
      return 'superseded';
    end if;
    return 'not_applicable';
  end if;

  -- Applicable: compute due date
  select * into v_due from private.compute_retroactive_due_date(p_ship_id, p_req_id);
  v_fc_status := case when v_due.computed_due_date is not null and v_due.computed_due_date < current_date then 'O' else 'A' end;
  v_body := v_req.description
    || case when nullif(trim(coalesce(v_req.verification_guidance, '')), '') is not null
            then E'\n\nVerification Guidance: ' || trim(v_req.verification_guidance)
            else '' end;

  if v_existing.id is null then
    insert into fleet.finding_comment (
      ship_id, finding_type, is_private, date_issued, due_date, status,
      mms_reference, subject, body, regulatory_reference, severity,
      raised_by, created_by, updated_by
    ) values (
      p_ship_id, 'R', false, current_date, v_due.computed_due_date, v_fc_status,
      left(v_req.code, 20), left(v_req.code || ': ' || v_req.title, 500),
      v_body, v_req.regulatory_reference, 'next_scheduled_survey',
      v_actor, v_actor, v_actor
    ) returning id into v_new_fc_id;

    insert into fleet.finding_comment_certificate (finding_comment_id, certificate_id)
    select v_new_fc_id, c.id
      from fleet.certificate c
      join core.retroactive_requirement_certificate rrc
        on rrc.certificate_type_code = c.cert_code
     where c.ship_id = p_ship_id
       and c.is_active is true
       and rrc.retroactive_requirement_id = p_req_id
    on conflict do nothing;

    if v_due.due_survey_audit_id is not null then
      insert into fleet.finding_comment_survey_audit (finding_comment_id, survey_audit_id)
      values (v_new_fc_id, v_due.due_survey_audit_id)
      on conflict do nothing;
    end if;

    insert into fleet.ship_retroactive_requirement (
      ship_id, retroactive_requirement_id, applicability_status,
      applicability_reason, applicability_snapshot,
      computed_due_date, due_survey_audit_id, finding_comment_id,
      evaluated_at, evaluated_by, created_by, updated_by
    ) values (
      p_ship_id, p_req_id, 'applicable',
      v_eval.reason, v_eval.snapshot,
      v_due.computed_due_date, v_due.due_survey_audit_id, v_new_fc_id,
      now(), v_actor, v_actor, v_actor
    );
    return 'created';
  end if;

  -- Existing row (applicable or superseded -> reactivate)
  if v_existing.finding_comment_id is not null then
    select * into v_fc from fleet.finding_comment where id = v_existing.finding_comment_id;
  end if;

  if v_existing.applicability_status = 'superseded' then
    if v_fc.id is not null and v_fc.status = 'X' then
      update fleet.finding_comment
         set status = v_fc_status,
             is_active = true,
             due_date = v_due.computed_due_date,
             updated_by = v_actor,
             updated_at = now(),
             row_version = row_version + 1
       where id = v_fc.id;
    elsif v_fc.id is null then
      insert into fleet.finding_comment (
        ship_id, finding_type, is_private, date_issued, due_date, status,
        mms_reference, subject, body, regulatory_reference, severity,
        raised_by, created_by, updated_by
      ) values (
        p_ship_id, 'R', false, current_date, v_due.computed_due_date, v_fc_status,
        left(v_req.code, 20), left(v_req.code || ': ' || v_req.title, 500),
        v_body, v_req.regulatory_reference, 'next_scheduled_survey',
        v_actor, v_actor, v_actor
      ) returning id into v_new_fc_id;
    end if;
  elsif v_fc.id is not null and v_fc.status in ('A', 'O') and v_fc.postponed_due_date is null then
    update fleet.finding_comment
       set due_date = coalesce(v_due.computed_due_date, due_date),
           status = case when coalesce(v_due.computed_due_date, due_date) < current_date then 'O' else 'A' end,
           updated_by = v_actor,
           updated_at = now(),
           row_version = row_version + 1
     where id = v_fc.id
       and (due_date is distinct from v_due.computed_due_date or status is distinct from v_fc_status);
  end if;

  update fleet.ship_retroactive_requirement
     set applicability_status = 'applicable',
         applicability_reason = v_eval.reason,
         applicability_snapshot = v_eval.snapshot,
         computed_due_date = v_due.computed_due_date,
         due_survey_audit_id = v_due.due_survey_audit_id,
         finding_comment_id = coalesce(v_new_fc_id, finding_comment_id),
         exclusion_reason = null,
         evaluated_at = now(),
         evaluated_by = v_actor,
         updated_by = v_actor,
         updated_at = now(),
         row_version = row_version + 1
   where id = v_existing.id;

  return 'updated';
end;
$$;

create function private.sync_ship_all_retroactive_requirements(
  p_ship_id uuid,
  p_actor_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_req_id uuid;
  v_res text;
  v_created int := 0;
  v_updated int := 0;
  v_superseded int := 0;
  v_skipped int := 0;
begin
  for v_req_id in
    select id
      from core.retroactive_requirement
     where status = 'published'
     order by effective_date asc, code asc
  loop
    v_res := private.sync_ship_retroactive_requirement(p_ship_id, v_req_id, p_actor_id);
    if v_res = 'created' then v_created := v_created + 1;
    elsif v_res = 'updated' then v_updated := v_updated + 1;
    elsif v_res = 'superseded' then v_superseded := v_superseded + 1;
    elsif v_res = 'skipped' then v_skipped := v_skipped + 1;
    end if;
  end loop;

  return jsonb_build_object(
    'ship_id', p_ship_id,
    'created', v_created,
    'updated', v_updated,
    'superseded', v_superseded,
    'skipped', v_skipped
  );
end;
$$;

revoke all on function private.eval_retroactive_requirement_for_ship(uuid, uuid) from public;
revoke all on function private.compute_retroactive_due_date(uuid, uuid) from public;
revoke all on function private.sync_ship_retroactive_requirement(uuid, uuid, uuid) from public;
revoke all on function private.sync_ship_all_retroactive_requirements(uuid, uuid) from public;

-- ----- source: db/src/private/50_shred_and_purge.sql -----

create function private.shred_subject_key(
  p_subject_id uuid,
  p_reason text
)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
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

revoke all on function private.shred_subject_key(uuid, text) from public;
grant execute on function private.shred_subject_key(uuid, text) to audit_sealer, worker, int_sysadmin;

create function private.purge_sealed_audit_records(
  p_retention_class text,
  p_older_than timestamptz,
  p_max_rows int default 1000,
  p_reason text default 'Lifecycle retention purge of sealed audit records'
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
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

revoke all on function private.purge_sealed_audit_records(text, timestamptz, int, text) from public;
grant execute on function private.purge_sealed_audit_records(text, timestamptz, int, text) to audit_sealer, worker, int_sysadmin;

create function private.forwarder_watermark_monotonic()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function private.forwarder_watermark_monotonic() from public;

-- ----- source: db/src/private/52_vessel_applicability_and_admission.sql -----

-- ============================================================================
-- ADR-0046: Private evaluation helpers for Vessel Regulatory Applicability
-- and Class Admission / TOCA / Change of Flag (PR1A, PR1D, PR12, PR28).
-- ============================================================================

create function private.eval_ship_cert_applicability(
  p_ship_id uuid,
  p_cert_code text,
  p_effective_date date default current_date
)
returns table (
  decision text,
  reason_code text,
  explanation text,
  clause_reference text,
  missing_inputs jsonb
)
language plpgsql
stable
set search_path = ''
as $$
declare
  p_ship fleet.ship;
  v_has_rules boolean := false;
  v_grp integer;
  v_cond record;
  v_eval record;
  v_grp_state text;
  v_overall_true boolean := false;
  v_overall_unknown boolean := false;
  v_missing jsonb := '[]'::jsonb;
  v_clause text := null;
  v_matched_clause text := null;
begin
  select * into p_ship from fleet.ship where id = p_ship_id;
  select exists (
    select 1 from core.certificate_type_applicability_condition c
     where c.certificate_type_code = p_cert_code
  ) into v_has_rules;

  if not v_has_rules then
    return query select
      'OPTIONAL'::text,
      'no_statutory_rule'::text,
      'No automated applicability rule configured for this certificate type; review manually if required.'::text,
      null::text,
      '[]'::jsonb;
    return;
  end if;

  for v_grp in
    select distinct c.condition_group
      from core.certificate_type_applicability_condition c
     where c.certificate_type_code = p_cert_code
     order by c.condition_group
  loop
    v_grp_state := 'TRUE';
    v_clause := null;

    for v_cond in
      select *
        from core.certificate_type_applicability_condition c
       where c.certificate_type_code = p_cert_code
         and c.condition_group = v_grp
       order by c.id
    loop
      if v_cond.clause_reference is not null then
        v_clause := coalesce(v_clause || '; ', '') || v_cond.clause_reference;
      end if;

      select * into v_eval
        from private.evaluate_ship_condition(
          p_ship_id, v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value,
          p_effective_date, null
        );

      if v_eval.state = 'UNKNOWN' and v_eval.missing_field is not null then
        v_missing := v_missing || to_jsonb(v_eval.missing_field);
      end if;

      -- Kleene 3-valued AND within condition_group
      if v_eval.state = 'FALSE' then
        v_grp_state := 'FALSE';
        exit;
      elsif v_eval.state = 'UNKNOWN' then
        v_grp_state := 'UNKNOWN';
      end if;
    end loop;

    if v_grp_state = 'TRUE' then
      v_overall_true := true;
      v_matched_clause := v_clause;
      exit;
    elsif v_grp_state = 'UNKNOWN' then
      v_overall_unknown := true;
      v_matched_clause := coalesce(v_matched_clause, v_clause);
    end if;
  end loop;

  -- Deduplicate missing_inputs
  select coalesce(jsonb_agg(distinct val order by val), '[]'::jsonb)
    into v_missing
    from jsonb_array_elements_text(v_missing) as t(val);

  if v_overall_true then
    return query select
      'REQUIRED'::text,
      'rule_matched'::text,
      'Vessel particulars satisfy convention applicability criteria.'::text,
      v_matched_clause,
      '[]'::jsonb;
  elsif v_overall_unknown then
    return query select
      'UNDETERMINED'::text,
      'missing_required_particulars'::text,
      'Required vessel particulars are missing; cannot conclude NOT_APPLICABLE.'::text,
      v_matched_clause,
      v_missing;
  else
    return query select
      'NOT_APPLICABLE'::text,
      'threshold_not_met'::text,
      'Vessel particulars do not trigger applicability thresholds.'::text,
      v_matched_clause,
      '[]'::jsonb;
  end if;
end;
$$;

-- Department membership helper for routed TOCA / Plan Approval / Local Office sign-offs.
create function private.user_in_department(p_dept_type text)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (
    select 1
      from iam.staff_position sp
      join core.org_unit ou on ou.id = sp.unit_id
     where sp.user_id = private.uid()
       and not isempty(sp.valid)
       and sp.valid @> now()
       and (
         (p_dept_type = 'ho_toca' and ou.unit_type in ('head_office', 'ho_department'))
         or (p_dept_type = 'plan_approval_centre' and ou.unit_type = 'plan_approval_centre')
         or (p_dept_type = 'local_office' and ou.unit_type in ('station', 'regional_office'))
       )
  );
$$;

-- Deterministic PR1A Rev.11 / PR1D Rev.3 / PR12 Rev.5 / PR28 Rev.2 scope calculator.

-- Evaluates Layer 3 standing admission rule ship conditions via the unified 31-type condition engine.
-- Semantics: OR across condition_group, AND within a group; zero conditions => applies to all ships.
-- Missing ship particulars (Kleene UNKNOWN) fail-open with a verification warning so Flag/HO blockers
-- are never silently dropped before Form L particulars are complete.
create function private.eval_class_admission_standing_rule(
  p_ship_id uuid,
  p_standing_rule_id uuid,
  p_effective_date date default current_date,
  p_target_flag_code text default null
)
returns table (
  is_applicable boolean,
  missing_warning text
)
language plpgsql
stable
set search_path = ''
as $$
declare
  v_has_conditions boolean;
  v_grp integer;
  v_cond record;
  v_eval record;
  v_group_pass boolean;
  v_cond_pass boolean;
  v_group_missing text[];
begin
  select exists (
    select 1
      from core.class_admission_standing_rule_condition c
     where c.standing_rule_id = p_standing_rule_id
  ) into v_has_conditions;

  if not v_has_conditions then
    return query select true, null::text;
    return;
  end if;

  for v_grp in
    select distinct c.condition_group
      from core.class_admission_standing_rule_condition c
     where c.standing_rule_id = p_standing_rule_id
     order by c.condition_group
  loop
    v_group_pass := true;
    v_group_missing := array[]::text[];

    for v_cond in
      select *
        from core.class_admission_standing_rule_condition c
       where c.standing_rule_id = p_standing_rule_id
         and c.condition_group = v_grp
       order by c.id
    loop
      select * into v_eval
        from private.evaluate_ship_condition(
          p_ship_id,
          v_cond.condition_type,
          v_cond.condition_operator,
          v_cond.condition_value,
          p_effective_date,
          p_target_flag_code
        );

      if v_eval.state = 'TRUE' then
        v_cond_pass := true;
      elsif v_eval.state = 'FALSE' then
        v_cond_pass := false;
      else
        if v_cond.condition_type in ('vessel_type_iacs', 'vessel_type_mms', 'flag_code') then
          v_cond_pass := v_cond.condition_operator in ('neq', 'not_in');
        else
          v_cond_pass := true;
          if v_eval.missing_field is not null then
            v_group_missing := array_append(v_group_missing, v_eval.missing_field);
          end if;
        end if;
      end if;

      if not v_cond_pass then
        v_group_pass := false;
        exit;
      end if;
    end loop;

    if v_group_pass then
      if array_length(v_group_missing, 1) > 0 then
        return query select
          true,
          'Verify applicability: ship particular missing (' ||
          array_to_string(array(select distinct x from unnest(v_group_missing) x order by x), ', ') ||
          ')';
      else
        return query select true, null::text;
      end if;
      return;
    end if;
  end loop;

  return query select false, null::text;
end;
$$;

create function private.compute_class_admission_plan(
  p_ship_id uuid,
  p_inputs jsonb
)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  p_ship fleet.ship;
  v_req_date date := coalesce(nullif(p_inputs->>'request_received_date', '')::date, current_date);
  v_delivery_date date;
  v_age numeric(6, 2) := null;
  v_prev_soc text;
  v_prev_qscs boolean := null;
  v_prev_status text := lower(btrim(coalesce(p_inputs->>'previous_class_status', 'active')));
  v_withdrawn_date date := nullif(p_inputs->>'previous_class_withdrawn_date', '')::date;
  v_compliant_report boolean := case when p_inputs ? 'losing_society_compliant_report' then (p_inputs->>'losing_society_compliant_report')::boolean else null end;
  v_prev_flag text;
  v_new_flag text;
  v_flag_change_only boolean := coalesce((p_inputs->>'flag_change_only')::boolean, false);
  v_at_delivery boolean := coalesce((p_inputs->>'transfer_at_delivery')::boolean, false);
  v_altered boolean := coalesce((p_inputs->>'altered_since_withdrawal')::boolean, false);
  v_prior_qscs_5y boolean := coalesce((p_inputs->>'prior_qscs_within_5y')::boolean, false);
  v_credit_periodical boolean := coalesce((p_inputs->>'credit_as_periodical')::boolean, false);
  v_direct_voyage boolean := coalesce((p_inputs->>'direct_voyage_only')::boolean, false);
  v_is_esp boolean;
  v_ls_due_date date := nullif(p_inputs->>'ls_due_date', '')::date;
  v_has_overdue_surveys boolean := (v_ls_due_date is not null and v_ls_due_date < v_req_date);
  v_has_overdue_cocs boolean := coalesce((p_inputs->>'has_overdue_cocs')::boolean, false);
  v_has_overdue boolean := v_has_overdue_surveys or v_has_overdue_cocs;
  v_overdue_basis text;
  v_entry_route text;
  v_stat_route text := 'none';
  v_manifest jsonb := '[]'::jsonb;
  v_reqs jsonb := '[]'::jsonb;
  v_toca_cat_id integer;
  v_cof_cat_id integer;
  v_hull_desc text;
  v_hull_clause text;
  v_resp_soc text;
  v_cert jsonb;
  v_cert_code text;
  v_cert_state text;
  v_cert_expiry date;
  v_cert_detainable boolean;
  v_old_flag_party boolean;
  v_soc_auth_old_flag boolean;
  v_in_window boolean;
  v_done_within_3m boolean;
  v_stat_scope text;
  v_stat_clause text;
  v_coc jsonb;
  v_idx integer := 0;
  v_internal_overdue_audits integer := 0;
  v_internal_open_cocs integer := 0;
  v_stat_certs jsonb := '[]'::jsonb;
  v_ct_row record;
  v_eval_row record;
  v_existing_exp date;
  v_sr record;
  v_sr_eval record;
  v_new_flag_eval jsonb;
  v_old_flag_eval jsonb;
  v_own_soc varchar(20) := private.own_society_code();
begin
  select * into p_ship from fleet.ship where id = p_ship_id;
  v_delivery_date := coalesce(nullif(p_inputs->>'delivery_date', '')::date, p_ship.delivery_date, p_ship.build_date);
  v_prev_soc := nullif(upper(btrim(coalesce(
    p_inputs->>'previous_society',
    p_ship.previous_society,
    case when p_ship.classed_by is not null and p_ship.classed_by <> v_own_soc then p_ship.classed_by end,
    ''
  ))), '');
  v_prev_flag := coalesce(nullif(upper(btrim(p_inputs->>'previous_flag_code')), ''), p_ship.flag_code);
  v_new_flag := coalesce(nullif(upper(btrim(p_inputs->>'proposed_flag_code')), ''), p_ship.flag_code);
  v_is_esp := coalesce((p_inputs->>'is_esp')::boolean, private.ship_all_types_iacs(p_ship.id) && array['BC', 'OT', 'CT']);
  if v_delivery_date is not null then
    v_age := round(((v_req_date - v_delivery_date)::numeric / 365.25), 2);
  end if;

  if v_prev_soc is not null then
    select cs.is_qscs_compliant into v_prev_qscs
      from core.classification_society cs
     where cs.code = v_prev_soc;
  end if;
  if p_inputs ? 'previous_society_qscs' then
    v_prev_qscs := (p_inputs->>'previous_society_qscs')::boolean;
  end if;

  select id into v_toca_cat_id from core.survey_audit_catalog where code = 'OCC-TOCA' limit 1;
  select id into v_cof_cat_id from core.survey_audit_catalog where code = 'OCC-COF' limit 1;

  -- 1. Route selection (Class + Statutory)
  if v_flag_change_only then
    v_entry_route := 'flag_change_only';
    v_stat_route := 'pr28';
  elsif v_at_delivery and coalesce(v_prev_qscs, false) then
    v_entry_route := 'pr1a_delivery';
    v_stat_route := case when v_new_flag <> v_prev_flag then 'pr28' else 'pr12' end;
  elsif (
    v_prev_soc = v_own_soc
    or (v_prev_soc is null and p_ship.classed_by = v_own_soc)
  ) and (v_prev_status = 'withdrawn' or p_ship.class_status = 'W') then
    v_entry_route := 'readmission';
    v_stat_route := case when v_new_flag <> v_prev_flag then 'pr28' else 'none' end;
  elsif p_ship.is_inland_waterway is true or coalesce(p_ship.gross_tonnage, 999) <= 100 then
    v_entry_route := 'ho_review';
    v_stat_route := case when v_new_flag <> v_prev_flag then 'pr28' else 'none' end;
  elsif coalesce(v_prev_qscs, false)
        and coalesce(v_compliant_report, true) is true
        and (
          v_prev_status in ('active', 'suspended')
          or (v_prev_status = 'withdrawn' and v_withdrawn_date is not null and (v_req_date - v_withdrawn_date) <= 183)
        ) then
    v_entry_route := 'pr1a';
    v_stat_route := case when v_new_flag <> v_prev_flag then 'pr28' else 'pr12' end;
  elsif v_prev_soc is null or v_prev_qscs is false or v_compliant_report is false
        or (v_prev_status = 'withdrawn' and v_withdrawn_date is not null and (v_req_date - v_withdrawn_date) > 183) then
    v_entry_route := 'pr1d';
    v_stat_route := case when v_new_flag <> v_prev_flag then 'pr28' else 'pr12' end;
  else
    v_entry_route := 'ho_review';
    v_stat_route := case when v_new_flag <> v_prev_flag then 'pr28' else 'pr12' end;
  end if;

  -- 2. Class Track Requirements
  if v_entry_route in ('pr1a', 'pr1a_delivery') then
    v_manifest := v_manifest || jsonb_build_array(jsonb_build_object('procedure', 'PR1A', 'revision', 'Rev.11'));

    v_reqs := v_reqs || jsonb_build_array(
      jsonb_build_object(
        'requirement_code', 'pr1a_owner_request_and_status',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'A.1.2 / A.1.3',
        'kind', 'document_review', 'blocks_stage', 'interim', 'owner_department_type', 'ho_toca', 'responsible_society', 'owner',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Obtain Owner written transfer request with authorization and losing-society Form L survey status (notify losing society within 2 working days; owner-supplied status permitted after 3 working days for interim only with statement).',
        'evidence_required', 'Signed Owner TOC request + Form G + Form L (Parts A/A-1)'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1a_flag_notification',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'A.1.4.3',
        'kind', 'flag_notification', 'blocks_stage', 'interim', 'owner_department_type', 'ho_toca', 'responsible_society', 'flag',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Notify Flag Administration and allow 3 working days for any additional instructions prior to issuing Interim Certificate of Class.',
        'evidence_required', 'Flag notification record and response/3-working-day elapsed confirmation'
      )
    );

    -- Age-15 overdue gate (PR1A A.1.4.1)
    v_resp_soc := case when coalesce(v_age, 15) < 15 then 'gaining' else 'losing' end;
    if v_has_overdue then
      v_overdue_basis := case
        when v_has_overdue_surveys and v_has_overdue_cocs then format('overdue LS survey (LS due date %s) and overdue CoC(s)', v_ls_due_date)
        when v_has_overdue_surveys then format('overdue LS survey (LS due date %s)', v_ls_due_date)
        else 'overdue CoC(s)'
      end;
      v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
        'requirement_code', 'pr1a_overdue_clearance',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'A.1.4.1',
        'kind', 'overdue_clearance', 'blocks_stage', 'interim', 'owner_department_type', case when v_resp_soc = 'losing' then 'ho_toca' else 'local_office' end, 'responsible_society', v_resp_soc,
        'mandatory', true, 'credit_periodical', false,
        'due_date', case when v_has_overdue_surveys then v_ls_due_date else null end,
        'description', case
          when v_resp_soc = 'gaining' then format('Vessel age %s (< 15 yrs): Gaining Society must clear %s prior to Interim Certificate of Class.', coalesce(v_age::text, 'unknown'), v_overdue_basis)
          else format('Vessel age %s (>= 15 yrs): Losing Society must clear %s (evidenced by updated Form L) prior to Interim Certificate of Class.', coalesce(v_age::text, 'unknown'), v_overdue_basis)
        end,
        'evidence_required', case when v_resp_soc = 'gaining' then 'Surveyor clearance report' else 'Updated Form L from losing society confirming zero overdue items' end
      ));
    end if;

    -- Hull survey scope by age band (PR1A B.2.1.1)
    if v_direct_voyage then
      v_hull_desc := 'PR1A Direct Voyage Exception: Maximum practicable entry survey at first port (minimum Annual Hull + Machinery scope) for single non-trading voyage to repair/drydock port.';
      v_hull_clause := 'A.1.4.2';
    elsif v_age is null then
      v_hull_desc := 'Vessel delivery date missing: HO review required to confirm PR1A B.2.1.1 hull survey age band.';
      v_hull_clause := 'B.2.1.1';
    elsif v_age < 5 then
      v_hull_desc := format('Class Entry Hull Survey (Age %s < 5 yrs): Annual Survey scope.', v_age);
      v_hull_clause := 'B.2.1.1(i)';
    elsif v_age < 10 then
      v_hull_desc := format('Class Entry Hull Survey (Age %s, 5 to <10 yrs): Annual Survey + representative ballast spaces.', v_age);
      v_hull_clause := 'B.2.1.1(ii)';
    elsif v_age >= 20 then
      v_hull_desc := format('Class Entry Hull Survey (Age %s >= 20 yrs): Full Special Survey of Hull.', v_age);
      v_hull_clause := 'B.2.1.1(v)';
    elsif v_age >= 15 and v_is_esp then
      v_hull_desc := format('Class Entry Hull Survey (Age %s, 15 to <20 yrs, UR Z10 ESP): Special or Intermediate Survey scope (whichever is due next).', v_age);
      v_hull_clause := 'B.2.1.1(iv)';
    else
      v_hull_desc := format('Class Entry Hull Survey (Age %s, 10 to <20 yrs): Annual Survey + representative ballast and cargo spaces.', v_age);
      v_hull_clause := 'B.2.1.1(iii)';
    end if;

    v_reqs := v_reqs || jsonb_build_array(
      jsonb_build_object(
        'requirement_code', 'pr1a_hull_entry_survey',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', v_hull_clause,
        'kind', 'class_survey', 'survey_catalog_id', v_toca_cat_id,
        'blocks_stage', 'interim', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', v_credit_periodical,
        'description', v_hull_desc,
        'evidence_required', 'Completed OCC-TOCA checklist & hull survey report'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1a_machinery_entry_survey',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'B.2.1.2(i-ix)',
        'kind', 'class_survey', 'survey_catalog_id', v_toca_cat_id,
        'blocks_stage', 'interim', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', v_credit_periodical,
        'description', 'Class Entry Machinery Survey (B.2.1.2 items i-ix: general examination, bilge/fire/steering, boilers, pressure vessels, electrical/insulation, automation/UMS).',
        'evidence_required', 'Completed machinery examination items in OCC-TOCA checklist'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1a_annex3_record_review',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'A.1.8',
        'kind', 'record_review', 'blocks_stage', 'full_term', 'owner_department_type', 'ho_toca', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Documented review of losing-society classification records (PR1A Annex 3) by authorized HO person prior to final entry into class.',
        'evidence_required', 'Signed Annex 3 record review + Form L Part B'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1a_section_c_plans',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'B.1.1 / Section C',
        'kind', 'plan_appraisal', 'blocks_stage', 'full_term', 'owner_department_type', 'plan_approval_centre', 'responsible_society', 'owner',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Submission of PR1A Section C plans prior to Full-Term Certificate of Class (or recorded HO internal review if not practicable to obtain).',
        'evidence_required', 'Section C plan set or recorded B.1.1 internal review'
      )
    );

  elsif v_entry_route = 'pr1d' then
    v_manifest := v_manifest || jsonb_build_array(jsonb_build_object('procedure', 'PR1D', 'revision', 'Rev.3'));

    v_reqs := v_reqs || jsonb_build_array(
      jsonb_build_object(
        'requirement_code', 'pr1d_owner_notice_and_request',
        'procedure_code', 'PR1D', 'procedure_revision', 'Rev.3', 'clause_reference', 'A.1.1 / A.1.2',
        'kind', 'document_review', 'blocks_stage', 'interim', 'owner_department_type', 'ho_toca', 'responsible_society', 'owner',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Written notice to Owner of PR1D surveys & plan appraisal prerequisites; signed Owner written request for classification.',
        'evidence_required', 'Written notice + signed Owner request'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1d_flag_notification',
        'procedure_code', 'PR1D', 'procedure_revision', 'Rev.3', 'clause_reference', 'A.1.3',
        'kind', 'flag_notification', 'blocks_stage', 'interim', 'owner_department_type', 'ho_toca', 'responsible_society', 'flag',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Provide Flag Administration 3 working days to supply any further instructions prior to Interim Certificate of Class.',
        'evidence_required', 'Flag notification log'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1d_plan_appraisal',
        'procedure_code', 'PR1D', 'procedure_revision', 'Rev.3', 'clause_reference', 'B.1.1 / B.1.3-B.1.4',
        'kind', 'plan_appraisal', 'blocks_stage', 'interim', 'owner_department_type', 'plan_approval_centre', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Complete plan appraisal verifying compliance with RINA Rules (minor outstanding items permitted only via PR35 time-limited CoC; equivalent technical data mandatory before Full Term).',
        'evidence_required', 'Plan Appraisal Approval Report'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1d_special_hull_machinery_utm',
        'procedure_code', 'PR1D', 'procedure_revision', 'Rev.3', 'clause_reference', case when v_prior_qscs_5y and not v_altered then 'B.2.3 (Special Consideration)' else 'B.2.1.1' end,
        'kind', 'class_survey', 'survey_catalog_id', v_toca_cat_id,
        'blocks_stage', 'interim', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', false,
        'description', case
          when v_prior_qscs_5y and not v_altered then 'PR1D B.2.3 Special Consideration (prior QSCS class within 5 years, unaltered): Reduced scope permitted by HO, never less than PR1A B.2.1 requirements.'
          else 'PR1D B.2.1.1: Full Special Survey of Hull & Machinery including Ultrasonic Thickness Measurements (UTM), Dry-docking, Tailshaft, and Boiler/Pressure Vessel surveys.'
        end,
        'evidence_required', 'Completed Special Survey, UTM, Drydock, Tailshaft & Boiler reports'
      )
    );

  elsif v_entry_route = 'readmission' then
    v_manifest := v_manifest || jsonb_build_array(jsonb_build_object('procedure', 'PR1C', 'revision', 'RINA Pt.A Ch.2 Sec.3'));

    select count(*)::int into v_internal_overdue_audits
      from fleet.survey_audit sa
     where sa.ship_id = p_ship_id
       and sa.is_active is true
       and sa.completed_for_cycle is false
       and coalesce(sa.extension_until, sa.postponement_date, sa.due_date) < v_req_date;

    select count(*)::int into v_internal_open_cocs
      from fleet.finding_comment fc
     where fc.ship_id = p_ship_id
       and fc.is_active is true
       and coalesce(fc.status, 'O') in ('O', 'P');

    v_reqs := v_reqs || jsonb_build_array(
      jsonb_build_object(
        'requirement_code', 'readmission_owner_request',
        'procedure_code', 'PR1C', 'procedure_revision', 'RINA Pt.A Ch.2 Sec.3', 'clause_reference', 'Pt.A Ch.2 Sec.3 [1.1]',
        'kind', 'document_review', 'blocks_stage', 'interim', 'owner_department_type', 'ho_toca', 'responsible_society', 'owner',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Written Owner request for RINA Class Readmission with declaration of any alterations, casualties, or repairs carried out since class withdrawal.',
        'evidence_required', 'Signed Owner Readmission Request & Alteration Declaration'
      ),
      jsonb_build_object(
        'requirement_code', 'readmission_flag_notification',
        'procedure_code', 'PR1C', 'procedure_revision', 'RINA Pt.A Ch.2 Sec.3', 'clause_reference', 'PR1C / Flag Instructions',
        'kind', 'flag_notification', 'blocks_stage', 'interim', 'owner_department_type', 'ho_toca', 'responsible_society', 'flag',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Notify Flag Administration of RINA Class Readmission and confirm statutory certificate reinstatement instructions.',
        'evidence_required', 'Flag Administration notification / instruction record'
      ),
      jsonb_build_object(
        'requirement_code', 'readmission_internal_history_clearance',
        'procedure_code', 'PR1C', 'procedure_revision', 'RINA Pt.A Ch.2 Sec.3', 'clause_reference', 'Pt.A Ch.2 Sec.3 [1.2]',
        'kind', 'overdue_clearance', 'blocks_stage', 'interim', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', false,
        'description', format(
          'Clear all overdue RINA surveys (%s overdue in MMS) and open Conditions of Class / recommendations (%s open in MMS) that triggered withdrawal plus any surveys fallen due during withdrawal.',
          v_internal_overdue_audits, v_internal_open_cocs
        ),
        'evidence_required', 'Internal RINA survey status clearance & CoC closure report'
      ),
      jsonb_build_object(
        'requirement_code', 'readmission_survey_scope',
        'procedure_code', 'PR1C', 'procedure_revision', 'RINA Pt.A Ch.2 Sec.3', 'clause_reference',
        case
          when v_withdrawn_date is not null and (v_req_date - v_withdrawn_date) <= 183 and not v_altered
            then 'Pt.A Ch.2 Sec.3 [1.3.1] (<= 6m)'
          else 'Pt.A Ch.2 Sec.3 [1.3.2] (> 6m / Altered)'
        end,
        'kind', 'class_survey', 'survey_catalog_id', v_toca_cat_id,
        'blocks_stage', 'interim', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', false,
        'description', case
          when v_withdrawn_date is not null and (v_req_date - v_withdrawn_date) <= 183 and not v_altered
            then 'Short-term RINA Readmission Survey (withdrawn <= 6 months, unaltered): minimum Annual / Class Entry scope plus all surveys fallen due since withdrawal; existing approved RINA plans remain valid.'
          else 'Extended RINA Readmission Special Survey (withdrawn > 6 months, unknown withdrawal date, or altered): HO-scoped Hull & Machinery Special Survey including dry-docking and UTM per vessel age and time out of class.'
        end,
        'evidence_required', 'Completed RINA Readmission Survey Report'
      ),
      jsonb_build_object(
        'requirement_code', 'readmission_ho_final_record_verification',
        'procedure_code', 'PR1C', 'procedure_revision', 'RINA Pt.A Ch.2 Sec.3', 'clause_reference', 'Pt.A Ch.2 Sec.3 [1.4]',
        'kind', 'record_review', 'blocks_stage', 'full_term', 'owner_department_type', 'ho_toca', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', false,
        'description', 'HO technical verification of completed readmission survey reports, internal RINA survey status, and statutory certificate alignment prior to Full-Term Class Certificate and restoring class_status = V.',
        'evidence_required', 'Signed HO Readmission Verification Record'
      )
    );

    if v_altered then
      v_reqs := v_reqs || jsonb_build_array(
        jsonb_build_object(
          'requirement_code', 'readmission_alteration_plan_appraisal',
          'procedure_code', 'PR1C', 'procedure_revision', 'RINA Pt.A Ch.2 Sec.3', 'clause_reference', 'Pt.A Ch.2 Sec.3 [1.3.3]',
          'kind', 'plan_appraisal', 'blocks_stage', 'interim', 'owner_department_type', 'plan_approval_centre', 'responsible_society', 'gaining',
          'mandatory', true, 'credit_periodical', false,
          'description', 'Plan appraisal strictly for alterations, conversions, or structural/machinery modifications carried out since class withdrawal (existing unchanged RINA-approved plans are not re-appraised).',
          'evidence_required', 'Alteration Plan Appraisal Approval Report'
        )
      );
    end if;
  end if;

  -- Carry-over non-overdue conditions from losing society (PR1A A.1.5)
  if jsonb_typeof(p_inputs->'carried_over_conditions') = 'array' then
    for v_coc in select * from jsonb_array_elements(p_inputs->'carried_over_conditions') loop
      v_idx := v_idx + 1;
      v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
        'requirement_code', format('carryover_coc_%s', v_idx),
        'procedure_code', upper(coalesce(v_entry_route, 'PR1A')),
        'procedure_revision', case when v_entry_route = 'pr1d' then 'Rev.3' else 'Rev.11' end,
        'clause_reference', 'A.1.5',
        'kind', 'condition_carryover',
        'blocks_stage', 'none',
        'owner_department_type', 'local_office',
        'responsible_society', 'gaining',
        'mandatory', true,
        'credit_periodical', false,
        'due_date', nullif(v_coc->>'due_date', ''),
        'description', coalesce(v_coc->>'description', 'Carried-over Condition of Class from losing society'),
        'evidence_required', 'Recorded in fleet.finding_comment preserving original due date'
      ));
    end loop;
  end if;

  -- 3. Statutory Track Requirements (PR12 Rev.5 or PR28 Rev.2)
  if v_stat_route in ('pr12', 'pr28') then
    if p_inputs ? 'statutory_certificates' then
      if jsonb_typeof(p_inputs->'statutory_certificates') = 'array' then
        v_stat_certs := p_inputs->'statutory_certificates';
      end if;
    else
      -- Auto-seed REQUIRED statutory certificates from vessel applicability rules (excluding CL & ISM/ISPS/MLC/DOC)
      for v_ct_row in
        select ct.code
          from core.certificate_type ct
         where (ct.flag_code is null or ct.flag_code = v_new_flag)
           and ct.code not in ('CL', 'SMC', 'ISPS', 'MLC', 'DOC')
         order by ct.code
      loop
        select * into v_eval_row
          from private.eval_ship_cert_applicability(p_ship_id, v_ct_row.code, v_req_date);
        if v_eval_row.decision = 'REQUIRED' then
          select c.expiry_date into v_existing_exp
            from fleet.certificate c
           where c.ship_id = p_ship_id
             and c.cert_code = v_ct_row.code
             and c.is_active is true
           order by c.expiry_date desc nulls last
           limit 1;
          v_stat_certs := v_stat_certs || jsonb_build_array(jsonb_build_object(
            'cert_code', v_ct_row.code,
            'state', 'permanent',
            'expiry_date', v_existing_exp
          ));
        end if;
      end loop;
    end if;
  end if;

  if v_stat_route = 'pr12' then
    v_manifest := v_manifest || jsonb_build_array(jsonb_build_object('procedure', 'PR12', 'revision', 'Rev.5'));
    if jsonb_array_length(v_stat_certs) > 0 then
      for v_cert in select * from jsonb_array_elements(v_stat_certs) loop
        v_cert_code := upper(btrim(coalesce(v_cert->>'cert_code', '')));
        if v_cert_code = '' or v_cert_code in ('SMC', 'ISPS', 'MLC', 'DOC') then
          continue; -- PR12 2.2 excludes ISM/ISPS (PR18) and MLC (PR36)
        end if;
        v_cert_state := lower(btrim(coalesce(v_cert->>'state', 'permanent')));
        v_cert_expiry := nullif(v_cert->>'expiry_date', '')::date;
        v_cert_detainable := coalesce((v_cert->>'has_detainable_deficiencies')::boolean, false);

        if v_entry_route = 'pr1d' then
          v_stat_scope := format('PR12 5.1 (%s): PR1D entry requires full Renewal Survey before replacing statutory certificate.', v_cert_code);
          v_stat_clause := '5.1';
        elsif v_cert_state in ('expired', 'extended') then
          v_stat_scope := format('PR12 5.2.1 (%s): Existing certificate is %s; full Renewal Survey required.', v_cert_code, v_cert_state);
          v_stat_clause := '5.2.1';
        elsif v_cert_detainable then
          v_stat_scope := format('PR12 5.2.4 (%s): Detainable/significant deficiencies present; full Renewal Survey required.', v_cert_code);
          v_stat_clause := '5.2.4';
        elsif v_cert_code = 'PSS' then
          v_stat_scope := 'PR12 5.2.2 (PSS): Passenger Ship Safety Certificate requires Renewal Survey.';
          v_stat_clause := '5.2.2';
        elsif v_cert_code = 'SR' then
          v_stat_scope := 'PR12 5.2.2 (SR): Safety Radio requires Renewal (non-HSSC) or Periodical (HSSC) Survey.';
          v_stat_clause := '5.2.2';
        else
          v_stat_scope := format('PR12 5.2.2 (%s): Mandatory Annual Survey scope%s. Validity locked not beyond replaced certificate (%s) unless credited as renewal.',
            v_cert_code,
            case when v_cert_state = 'conditional' then ' + re-examine listed deficiencies (5.2.3)' else '' end,
            coalesce(v_cert_expiry::text, 'existing expiry')
          );
          v_stat_clause := case when v_cert_state = 'conditional' then '5.2.2 / 5.2.3' else '5.2.2 / 6.1' end;
        end if;

        v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
          'requirement_code', format('pr12_stat_%s', lower(v_cert_code)),
          'procedure_code', 'PR12', 'procedure_revision', 'Rev.5', 'clause_reference', v_stat_clause,
          'kind', 'statutory_survey', 'cert_code', v_cert_code, 'survey_catalog_id', v_toca_cat_id,
          'blocks_stage', 'statutory_certificate', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
          'mandatory', true, 'credit_periodical', false,
          'existing_cert_state', v_cert_state,
          'existing_cert_expiry', v_cert_expiry,
          'description', v_stat_scope,
          'evidence_required', 'Completed statutory survey report & approved statutory manuals'
        ));
      end loop;
    end if;

  elsif v_stat_route = 'pr28' then
    v_manifest := v_manifest || jsonb_build_array(jsonb_build_object('procedure', 'PR28', 'revision', 'Rev.2'));
    v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
      'requirement_code', 'pr28_markings_and_docs',
      'procedure_code', 'PR28', 'procedure_revision', 'Rev.2', 'clause_reference', '3.1',
      'kind', 'statutory_survey', 'survey_catalog_id', v_cof_cat_id,
      'blocks_stage', 'statutory_certificate', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
      'mandatory', true, 'credit_periodical', false,
      'description', 'Verify updated Flag, Port of Registry, Vessel Name, Call Sign/MMSI/EPIRB/AIS/LRIT on statutory documents and life-saving appliances.',
      'evidence_required', 'Completed OCC-COF checklist'
    ));

    if jsonb_array_length(v_stat_certs) > 0 then
      for v_cert in select * from jsonb_array_elements(v_stat_certs) loop
        v_cert_code := upper(btrim(coalesce(v_cert->>'cert_code', '')));
        if v_cert_code = '' or v_cert_code in ('SMC', 'ISPS', 'MLC', 'DOC') then
          continue; -- PR28 2.2 excludes ISM/ISPS/MLC (PR9, PR24, PR36)
        end if;
        v_cert_expiry := nullif(v_cert->>'expiry_date', '')::date;
        v_old_flag_party := coalesce((v_cert->>'old_flag_convention_party')::boolean, true);
        v_soc_auth_old_flag := coalesce((v_cert->>'society_authorized_by_old_flag')::boolean, true);
        v_in_window := coalesce((v_cert->>'in_periodic_window')::boolean, false);
        v_done_within_3m := coalesce((v_cert->>'surveyed_within_3m')::boolean, false);

        -- A2: Check proposed (new) flag RO delegation authorization first
        if v_new_flag is not null then
          v_new_flag_eval := private.resolve_certificate_issuance_policy(
            p_ship.id, v_cert_code, 'full_term', now(), null,
            jsonb_build_object('flag_code', v_new_flag), false
          );
          if coalesce(v_new_flag_eval->>'decision', '') in ('NOT_AUTHORIZED', 'UNDETERMINED')
             or coalesce(v_new_flag_eval->>'auth_level', '') = 'admin_only' then
            v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
              'requirement_code', format('pr28_flag_admin_%s', lower(v_cert_code)),
              'procedure_code', 'PR28', 'procedure_revision', 'Rev.2', 'clause_reference', '2.1 / RO',
              'kind', 'flag_notification', 'cert_code', v_cert_code, 'survey_catalog_id', null,
              'blocks_stage', 'statutory_certificate', 'owner_department_type', 'ho_toca', 'responsible_society', 'flag',
              'mandatory', true, 'credit_periodical', false,
              'existing_cert_expiry', v_cert_expiry,
              'description', format('PR28 (%s under %s): %s', v_cert_code, v_new_flag, coalesce(v_new_flag_eval->>'reason_detail', 'Flag Administration retains issuance or RO is not authorized.')),
              'evidence_required', 'Flag Administration authorization / direct issuance confirmation'
            ));
            continue;
          end if;
        end if;

        -- A2: Derive old-flag society authorization from delegation matrix when an instrument is configured
        if v_prev_flag is not null then
          v_old_flag_eval := private.resolve_certificate_issuance_policy(
            p_ship.id, v_cert_code, 'full_term', now(), null,
            jsonb_build_object('flag_code', v_prev_flag), false
          );
          if coalesce(v_old_flag_eval->>'reason_code', '') <> 'no_active_delegation_instrument' then
            v_soc_auth_old_flag := (
              coalesce(v_old_flag_eval->>'decision', '') = 'AUTHORIZED'
              and coalesce(v_old_flag_eval->>'auth_level', '') <> 'admin_only'
            );
            if coalesce(v_old_flag_eval->>'reason_code', '') = 'flag_not_convention_party' then
              v_old_flag_party := false;
            end if;
          end if;
        end if;

        if v_cert_code = 'TM' then
          if v_old_flag_party and not v_altered then
            v_stat_scope := 'ITC 1969 Art. 10(3) / PR28 (TM): Existing International Tonnage Certificate (1969) remains valid for up to 3 months on flag transfer between Contracting Governments. Register previous-flag TM (REG, max 3 months) or issue a new TM if authorized by the gaining Flag.';
            v_stat_clause := 'ITC 69 Art. 10(3)';
          else
            v_stat_scope := 'ITC 1969 / PR28 (TM): Losing flag is not an ITC 1969 party or vessel altered — new International Tonnage Certificate (TM) required immediately upon flag transfer.';
            v_stat_clause := 'ITC 69 Art. 7 / 10';
          end if;
          v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
            'requirement_code', 'pr28_flag_tm',
            'procedure_code', 'PR28', 'procedure_revision', 'Rev.2', 'clause_reference', v_stat_clause,
            'kind', 'statutory_survey', 'cert_code', 'TM', 'survey_catalog_id', v_cof_cat_id,
            'blocks_stage', 'statutory_certificate', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
            'mandatory', true, 'credit_periodical', false,
            'existing_cert_expiry', v_cert_expiry,
            'description', v_stat_scope,
            'evidence_required', 'New TM issued or previous-flag TM registered (REG, max 3 months under ITC 1969 Art. 10(3))'
          ));
          v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
            'requirement_code', 'pr28_full_term_tm',
            'procedure_code', 'PR28', 'procedure_revision', 'Rev.2', 'clause_reference', 'ITC 69 Art. 10(3)',
            'kind', 'statutory_survey', 'cert_code', 'TM', 'survey_catalog_id', null,
            'blocks_stage', 'full_term', 'owner_department_type', 'ho_toca', 'responsible_society', 'gaining',
            'mandatory', true, 'credit_periodical', false,
            'existing_cert_expiry', v_cert_expiry,
            'description', 'ITC 1969 Art. 10(3) (TM): HO/Plan Approval to verify tonnage calculations and issue gaining-flag Full-Term International Tonnage Certificate (1969) within 3 months of flag transfer.',
            'evidence_required', 'Full-Term International Tonnage Certificate (1969) issued under gaining flag'
          ));
          continue;
        end if;

        if not v_old_flag_party or not v_soc_auth_old_flag then
          v_stat_scope := format('PR28 3.6 (%s): Old flag not party or society not authorized by old flag — Initial/Renewal Survey required.', v_cert_code);
          v_stat_clause := '3.6';
        elsif v_cert_code = 'SR' then
          v_stat_scope := 'PR28 3.2 / 3.5 (SR): Safety Radio Renewal/Periodical Survey required (prior 3-month survey cannot be credited per PR28 3.5).';
          v_stat_clause := '3.2 / 3.5';
        elsif v_done_within_3m then
          v_stat_scope := format('PR28 3.5 (%s): Survey completed within prior 3 months may be credited subject to verification.', v_cert_code);
          v_stat_clause := '3.5';
        elsif v_cert_code = 'SPP' then
          v_stat_scope := 'PR28 3.2 (SPP): MARPOL Annex IV Sewage Pollution Prevention requires Renewal Survey.';
          v_stat_clause := '3.2';
        elsif v_cert_code = 'PSS' then
          v_stat_scope := 'PR28 3.2 (PSS): Passenger Ship Safety requires Construction Annual + LSA/Fire-fighting + Safety Radio.';
          v_stat_clause := '3.2';
        elsif v_in_window then
          v_stat_scope := format('PR28 3.4 (%s): Within periodic window — carry out appropriate Periodic/Renewal Survey.', v_cert_code);
          v_stat_clause := '3.4';
        else
          v_stat_scope := format('PR28 3.2 / 1.3 (%s): Out-of-window Change of Flag Annual scope (additional survey; does not replace periodic survey credit).', v_cert_code);
          v_stat_clause := '3.2 / 1.3';
        end if;

        v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
          'requirement_code', format('pr28_flag_%s', lower(v_cert_code)),
          'procedure_code', 'PR28', 'procedure_revision', 'Rev.2', 'clause_reference', v_stat_clause,
          'kind', 'statutory_survey', 'cert_code', v_cert_code, 'survey_catalog_id', v_cof_cat_id,
          'blocks_stage', 'statutory_certificate', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
          'mandatory', true, 'credit_periodical', v_in_window,
          'existing_cert_expiry', v_cert_expiry,
          'description', v_stat_scope,
          'evidence_required', 'Completed Change-of-Flag survey & gaining-flag instructions check'
        ));
      end loop;
    end if;
  end if;

  -- 4. Additive Society / Flag Standing Overlay Rules (Layer 3)
  -- Strictly additive on top of mandatory IACS PR1A/PR1C/PR1D/PR12/PR28 baseline.
  -- Ship predicates are evaluated via the unified 31-type condition engine (fail-open on UNKNOWN).
  for v_sr in
    select *
      from core.class_admission_standing_rule sr
     where sr.is_active is true
       and sr.effective_from <= v_req_date
       and (sr.effective_to is null or sr.effective_to >= v_req_date)
       and (sr.entry_route = 'any' or sr.entry_route = v_entry_route)
       and (sr.statutory_route = 'any' or sr.statutory_route = v_stat_route)
     order by sr.rule_code
  loop
    select * into v_sr_eval
      from private.eval_class_admission_standing_rule(p_ship_id, v_sr.id, v_req_date, v_new_flag);
    if not v_sr_eval.is_applicable then
      continue;
    end if;

    v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
      'requirement_code', 'standing_' || lower(v_sr.rule_code),
      'source', 'standing_rule',
      'standing_rule_id', v_sr.id,
      'procedure_code', v_sr.procedure_code,
      'procedure_revision', v_sr.procedure_revision,
      'clause_reference', v_sr.clause_reference,
      'kind', v_sr.kind,
      'survey_catalog_id', v_sr.survey_catalog_id,
      'cert_code', v_sr.cert_code,
      'blocks_stage', v_sr.blocks_stage,
      'owner_department_type', v_sr.owner_department_type,
      'responsible_society', v_sr.responsible_society,
      'mandatory', v_sr.mandatory,
      'credit_periodical', false,
      'description', case
        when v_sr_eval.missing_warning is not null
          then v_sr.description || ' [' || v_sr_eval.missing_warning || ']'
        else v_sr.description
      end,
      'evidence_required', v_sr.evidence_required
    ));
  end loop;

  return jsonb_build_object(
    'entryRoute', v_entry_route,
    'statutoryRoute', v_stat_route,
    'vesselAgeYears', v_age,
    'procedureManifest', v_manifest,
    'scopeHash', md5(v_entry_route || '|' || v_stat_route || '|' || v_reqs::text),
    'requirements', v_reqs
  );
end;
$$;


-- Request-driven auto-scoping: whenever a survey request includes OCC-TOCA or OCC-COF,
-- create or refresh its 1:1 class_admission_assessment (in scope_approved status) and
-- auto-insert derived class/statutory survey items into survey.survey_request_item.
create function private.sync_request_class_admission(
  p_request_id uuid,
  p_inputs jsonb default '{}'::jsonb
)
returns uuid
language plpgsql
set search_path = ''
as $$
declare
  v_req survey.survey_request;
  v_ship fleet.ship;
  v_has_toca boolean := false;
  v_has_cof boolean := false;
  v_existing survey.class_admission_assessment;
  v_stale survey.class_admission_assessment;
  v_supersedes_id uuid := null;
  v_merged jsonb;
  v_plan jsonb;
  v_assess_id uuid;
  v_rev integer;
  v_own_soc varchar(20) := private.own_society_code();
  v_prev_soc text;
  v_prev_qscs boolean := null;
  v_proposed_flag varchar(3);
  v_r jsonb;
  v_codes text[] := '{}'::text[];
  v_sri_id uuid;
  v_cat_code text;
begin
  select * into v_req from survey.survey_request where id = p_request_id for update;
  if not found or v_req.ship_id is null then
    return null;
  end if;

  v_has_toca := ('OCC-TOCA' = any(coalesce(v_req.survey_types, '{}'::text[])))
    or exists (
      select 1
        from survey.survey_request_item sri
        join core.survey_audit_catalog c on c.id = sri.survey_catalog_id
       where sri.survey_request_id = p_request_id
         and c.code = 'OCC-TOCA'
    );

  v_has_cof := ('OCC-COF' = any(coalesce(v_req.survey_types, '{}'::text[])))
    or exists (
      select 1
        from survey.survey_request_item sri
        join core.survey_audit_catalog c on c.id = sri.survey_catalog_id
       where sri.survey_request_id = p_request_id
         and c.code = 'OCC-COF'
    );

  if not v_has_toca and not v_has_cof then
    return null;
  end if;

  select * into v_ship from fleet.ship where id = v_req.ship_id;
  if not found then
    return null;
  end if;

  -- G2: Serialize per-ship assessment lookup/creation to prevent revision collisions
  perform pg_advisory_xact_lock(hashtext(v_ship.id::text));

  select * into v_existing
    from survey.class_admission_assessment
   where survey_request_id = p_request_id
   for update;

  if found and v_existing.status not in ('draft', 'submitted', 'scope_approved') then
    return v_existing.id;
  end if;

  v_merged := coalesce(v_existing.input_snapshot, '{}'::jsonb) || coalesce(p_inputs, '{}'::jsonb);
  if not (v_merged ? 'flag_change_only') then
    v_merged := v_merged || jsonb_build_object('flag_change_only', (v_has_cof and not v_has_toca));
  end if;

  v_prev_soc := coalesce(
    nullif(upper(btrim(coalesce(v_merged->>'previous_society', ''))), ''),
    v_ship.previous_society,
    case when v_ship.classed_by is not null and v_ship.classed_by <> v_own_soc then v_ship.classed_by end
  );
  if v_prev_soc is not null then
    select cs.is_qscs_compliant into v_prev_qscs
      from core.classification_society cs
     where cs.code = v_prev_soc;
  end if;

  v_proposed_flag := coalesce(nullif(upper(btrim(v_merged->>'proposed_flag_code')), ''), v_ship.flag_code);
  v_plan := private.compute_class_admission_plan(v_ship.id, v_merged);

  -- G2: If no assessment is linked to this request yet, check for an open unlinked standalone assessment
  if v_existing.id is null then
    select * into v_stale
      from survey.class_admission_assessment
     where ship_id = v_ship.id
       and survey_request_id is null
       and status in ('draft', 'submitted', 'scope_approved')
     order by assessment_revision desc
     limit 1
     for update;

    if found then
      if v_stale.entry_route = (v_plan->>'entryRoute')
         and (
           not (coalesce(p_inputs, '{}'::jsonb) ? 'proposed_flag_code')
           or coalesce(v_stale.proposed_flag_code, '') = coalesce(v_proposed_flag, '')
         ) then
        -- Same transaction: attach to existing unlinked assessment and preserve its approval status & proposed flag
        v_existing := v_stale;
        v_merged := coalesce(v_existing.input_snapshot, '{}'::jsonb) || coalesce(p_inputs, '{}'::jsonb);
        if not (v_merged ? 'flag_change_only') then
          v_merged := v_merged || jsonb_build_object('flag_change_only', (v_has_cof and not v_has_toca));
        end if;
        v_proposed_flag := coalesce(nullif(upper(btrim(v_merged->>'proposed_flag_code')), ''), v_stale.proposed_flag_code, v_ship.flag_code);
        v_plan := private.compute_class_admission_plan(v_ship.id, v_merged);
      else
        -- Different transaction (route or proposed flag changed): supersede stale unlinked assessment
        v_supersedes_id := v_stale.id;
        update survey.class_admission_assessment
           set status = 'superseded',
               updated_by = private.uid()
         where id = v_stale.id;
      end if;
    end if;
  end if;

  if v_existing.id is null then
    select coalesce(max(assessment_revision), 0) + 1
      into v_rev
      from survey.class_admission_assessment
     where ship_id = v_ship.id;

    -- D1 extended: all request-driven assessments start in 'submitted' for auditable HO four-eyes approval
    insert into survey.class_admission_assessment (
      ship_id, survey_request_id, assessment_revision, entry_route, statutory_route, status,
      supersedes_id, submitted_by, submitted_at,
      request_received_date, delivery_date, vessel_age_years,
      previous_society, previous_society_qscs, previous_class_status, previous_class_withdrawn_date,
      losing_society_compliant_report, previous_flag_code, proposed_flag_code,
      altered_since_withdrawal, credit_as_periodical, direct_voyage_only,
      status_source, input_snapshot, procedure_manifest, scope_digest, created_by
    ) values (
      v_ship.id, p_request_id, v_rev,
      v_plan->>'entryRoute',
      v_plan->>'statutoryRoute',
      'submitted',
      v_supersedes_id,
      private.uid(),
      now(),
      coalesce(nullif(v_merged->>'request_received_date', '')::date, current_date),
      coalesce(nullif(v_merged->>'delivery_date', '')::date, v_ship.delivery_date, v_ship.build_date),
      nullif(v_plan->>'vesselAgeYears', '')::numeric,
      v_prev_soc,
      coalesce(case when v_merged ? 'previous_society_qscs' then (v_merged->>'previous_society_qscs')::boolean else null end, v_prev_qscs),
      nullif(v_merged->>'previous_class_status', ''),
      nullif(v_merged->>'previous_class_withdrawn_date', '')::date,
      case when v_merged ? 'losing_society_compliant_report' then (v_merged->>'losing_society_compliant_report')::boolean else null end,
      coalesce(nullif(upper(btrim(v_merged->>'previous_flag_code')), ''), v_ship.flag_code),
      v_proposed_flag,
      coalesce((v_merged->>'altered_since_withdrawal')::boolean, false),
      coalesce((v_merged->>'credit_as_periodical')::boolean, false),
      coalesce((v_merged->>'direct_voyage_only')::boolean, false),
      nullif(v_merged->>'status_source', ''),
      v_merged,
      v_plan->'procedureManifest',
      v_plan->>'scopeHash',
      private.uid()
    ) returning id into v_assess_id;
  else
    v_assess_id := v_existing.id;
    update survey.class_admission_assessment
       set survey_request_id = p_request_id,
           entry_route = v_plan->>'entryRoute',
           statutory_route = v_plan->>'statutoryRoute',
           request_received_date = coalesce(nullif(v_merged->>'request_received_date', '')::date, request_received_date),
           delivery_date = coalesce(nullif(v_merged->>'delivery_date', '')::date, v_ship.delivery_date, v_ship.build_date),
           vessel_age_years = nullif(v_plan->>'vesselAgeYears', '')::numeric,
           previous_society = v_prev_soc,
           previous_society_qscs = coalesce(case when v_merged ? 'previous_society_qscs' then (v_merged->>'previous_society_qscs')::boolean else null end, v_prev_qscs),
           previous_class_status = nullif(v_merged->>'previous_class_status', ''),
           previous_class_withdrawn_date = nullif(v_merged->>'previous_class_withdrawn_date', '')::date,
           losing_society_compliant_report = case when v_merged ? 'losing_society_compliant_report' then (v_merged->>'losing_society_compliant_report')::boolean else null end,
           previous_flag_code = coalesce(nullif(upper(btrim(v_merged->>'previous_flag_code')), ''), v_ship.flag_code),
           proposed_flag_code = coalesce(nullif(upper(btrim(v_merged->>'proposed_flag_code')), ''), v_ship.flag_code),
           altered_since_withdrawal = coalesce((v_merged->>'altered_since_withdrawal')::boolean, false),
           credit_as_periodical = coalesce((v_merged->>'credit_as_periodical')::boolean, false),
           direct_voyage_only = coalesce((v_merged->>'direct_voyage_only')::boolean, false),
           status_source = nullif(v_merged->>'status_source', ''),
           input_snapshot = v_merged,
           procedure_manifest = v_plan->'procedureManifest',
           scope_digest = v_plan->>'scopeHash',
           updated_by = private.uid()
     where id = v_assess_id;
  end if;

  for v_r in select * from jsonb_array_elements(v_plan->'requirements') loop
    v_codes := array_append(v_codes, v_r->>'requirement_code');
    insert into survey.class_admission_requirement (
      assessment_id, requirement_code, source, standing_rule_id, procedure_code, procedure_revision, clause_reference,
      kind, survey_catalog_id, cert_code, description, mandatory, status,
      blocks_stage, owner_department_type, responsible_society, credit_periodical,
      existing_cert_state, existing_cert_expiry, due_date, evidence_required, created_by
    ) values (
      v_assess_id,
      v_r->>'requirement_code',
      coalesce(nullif(v_r->>'source', ''), 'baseline'),
      nullif(v_r->>'standing_rule_id', '')::uuid,
      v_r->>'procedure_code',
      v_r->>'procedure_revision',
      v_r->>'clause_reference',
      v_r->>'kind',
      nullif(v_r->>'survey_catalog_id', '')::integer,
      nullif(v_r->>'cert_code', ''),
      v_r->>'description',
      coalesce((v_r->>'mandatory')::boolean, true),
      case when v_r->>'kind' = 'condition_carryover' then 'carried_over' else 'open' end,
      coalesce(v_r->>'blocks_stage', 'interim'),
      coalesce(v_r->>'owner_department_type', 'local_office'),
      coalesce(v_r->>'responsible_society', 'gaining'),
      coalesce((v_r->>'credit_periodical')::boolean, false),
      nullif(v_r->>'existing_cert_state', ''),
      nullif(v_r->>'existing_cert_expiry', '')::date,
      nullif(v_r->>'due_date', '')::date,
      nullif(v_r->>'evidence_required', ''),
      private.uid()
    )
    on conflict (assessment_id, requirement_code) do update
      set procedure_code = excluded.procedure_code,
          procedure_revision = excluded.procedure_revision,
          clause_reference = excluded.clause_reference,
          kind = excluded.kind,
          survey_catalog_id = excluded.survey_catalog_id,
          cert_code = excluded.cert_code,
          description = excluded.description,
          mandatory = excluded.mandatory,
          blocks_stage = excluded.blocks_stage,
          owner_department_type = excluded.owner_department_type,
          responsible_society = excluded.responsible_society,
          credit_periodical = excluded.credit_periodical,
          existing_cert_state = excluded.existing_cert_state,
          existing_cert_expiry = excluded.existing_cert_expiry,
          due_date = excluded.due_date,
          evidence_required = excluded.evidence_required,
          updated_by = private.uid();

    -- Auto-insert derived class/statutory survey scope into survey.survey_request_item (survey kinds only)
    if nullif(v_r->>'survey_catalog_id', '') is not null
       and coalesce(v_r->>'kind', '') in ('class_survey', 'statutory_survey', 'overdue_clearance') then
      select id into v_sri_id
        from survey.survey_request_item
       where survey_request_id = p_request_id
         and survey_catalog_id = (v_r->>'survey_catalog_id')::integer
       limit 1;

      if v_sri_id is null then
        insert into survey.survey_request_item (
          survey_request_id, survey_catalog_id, created_by
        ) values (
          p_request_id, (v_r->>'survey_catalog_id')::integer, private.uid()
        ) returning id into v_sri_id;
      end if;

      update survey.class_admission_requirement
         set linked_request_item_id = v_sri_id,
             updated_by = private.uid()
       where assessment_id = v_assess_id
         and requirement_code = v_r->>'requirement_code'
         and linked_request_item_id is null;

      -- Keep survey_request.survey_types synchronized with derived catalog codes
      select c.code into v_cat_code
        from core.survey_audit_catalog c
       where c.id = (v_r->>'survey_catalog_id')::integer;
      if v_cat_code is not null and not (v_cat_code = any(coalesce(v_req.survey_types, '{}'::text[]))) then
        update survey.survey_request
           set survey_types = array_append(coalesce(survey_types, '{}'::text[]), v_cat_code),
               updated_by = private.uid()
         where id = p_request_id;
        v_req.survey_types := array_append(coalesce(v_req.survey_types, '{}'::text[]), v_cat_code);
      end if;
    end if;
  end loop;

  -- Remove obsolete open requirements if re-scoped (preserve resolved/waived rows for audit)
  delete from survey.class_admission_requirement
   where assessment_id = v_assess_id
     and status = 'open'
     and source <> 'custom'
     and not (requirement_code = any(v_codes));

  return v_assess_id;
end;
$$;

revoke all on function private.user_in_department(text) from public;
revoke all on function private.sync_request_class_admission(uuid, jsonb) from public;

revoke all on function private.eval_ship_cert_applicability(uuid, text, date) from public;
revoke all on function private.eval_class_admission_standing_rule(uuid, uuid, date, text) from public;
revoke all on function private.compute_class_admission_plan(uuid, jsonb) from public;

-- ----- source: db/src/private/60_entra_and_proposals.sql -----

create function private.entra_sync_list_staff()
returns table (
  user_id uuid,
  entra_tenant_id uuid,
  entra_object_id uuid,
  display_name text,
  email text,
  status text,
  has_position boolean,
  current_job_title_code text,
  current_unit_code text,
  current_line_manager_entra_oid uuid
)
language plpgsql
security definer
stable
set search_path = ''
as $$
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

create function private.deprovision_staff_user(
  p_user_id uuid,
  p_reason text,
  p_details jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.record_entra_sync_run(
  p_status text,
  p_users_checked int,
  p_users_deprovisioned int,
  p_deprovisioned_user_ids uuid[],
  p_error_message text default null,
  p_detail jsonb default '{}'::jsonb
)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function private.entra_sync_list_staff() from public;
revoke all on function private.deprovision_staff_user(uuid, text, jsonb) from public;
revoke all on function private.record_entra_sync_run(text, int, int, uuid[], text, jsonb) from public;

grant execute on function private.entra_sync_list_staff() to worker, int_sysadmin;
grant execute on function private.deprovision_staff_user(uuid, text, jsonb) to worker, int_sysadmin;
grant execute on function private.record_entra_sync_run(text, int, int, uuid[], text, jsonb) to worker, int_sysadmin;

-- H-13: stage a position proposal from directory attributes. Called by the Entra sync
-- (worker) and available to a sysadmin for a manual stage. It writes a proposal, never a
-- position: HR confirms it through api.position_proposal_confirm, which goes through the
-- ordinary staff_position_set path so authority, scope and audit are identical.
--
-- The guesses are exact code matches only. A directory string like
-- "Senior Surveyor (Asia)" is not mapped onto a job title here, because inventing that
-- mapping inside a function would silently encode an organisational decision.
create function private.position_proposal_record(
  p_user_id uuid,
  p_entra_job_title text,
  p_entra_department text,
  p_entra_office text,
  p_payload jsonb default '{}'::jsonb,
  p_proposed_by uuid default null,
  p_entra_manager_oid uuid default null,
  p_proposal_kind text default 'initial'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
  -- Resolve org unit deterministically: explicit alias mappings first, then exact unit code
  select coalesce(
    (select a.unit_id from core.org_unit_alias a join core.org_unit u on u.id = a.unit_id and u.active
      where a.active and a.source = 'entra_extension'
        and lower(a.external_key) = lower(btrim(coalesce(p_payload->>'orgUnitCode', ''))) limit 1),
    (select a.unit_id from core.org_unit_alias a join core.org_unit u on u.id = a.unit_id and u.active
      where a.active and a.source = 'entra_office'
        and lower(a.external_key) = lower(btrim(coalesce(p_entra_office, ''))) limit 1),
    (select a.unit_id from core.org_unit_alias a join core.org_unit u on u.id = a.unit_id and u.active
      where a.active and a.source = 'entra_department'
        and lower(a.external_key) = lower(btrim(coalesce(p_entra_department, ''))) limit 1),
    (select u.id from core.org_unit u
      where u.active and lower(u.code) = lower(btrim(coalesce(p_payload->>'orgUnitCode', ''))) limit 1),
    (select u.id from core.org_unit u
      where u.active and lower(u.code) = lower(btrim(coalesce(p_entra_office, ''))) limit 1),
    (select u.id from core.org_unit u
      where u.active and lower(u.code) = lower(btrim(coalesce(p_entra_department, ''))) limit 1)
  ) into v_unit;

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

revoke all on function private.position_proposal_record(uuid, text, text, text, jsonb, uuid, uuid, text) from public;
grant execute on function private.position_proposal_record(uuid, text, text, text, jsonb, uuid, uuid, text) to worker, int_hr, int_sysadmin;


-- ============================================================================
-- Entra Graph Delta Cursor, Pre-Login Staff Seeding & Low-Risk Metadata Sync
-- ============================================================================

create function private.entra_sync_cursor_get(
  p_tenant_id uuid,
  p_sync_kind text default 'users_delta'
)
returns text
language plpgsql
security definer
stable
set search_path = ''
as $$
declare
  v_link text;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  select delta_link into v_link
    from audit_trail.entra_sync_cursor
   where tenant_id = p_tenant_id
     and sync_kind = coalesce(nullif(btrim(p_sync_kind), ''), 'users_delta');
  return v_link;
end;
$$;

create function private.entra_sync_cursor_set(
  p_tenant_id uuid,
  p_sync_kind text,
  p_delta_link text,
  p_run_id bigint default null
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

  insert into audit_trail.entra_sync_cursor (tenant_id, sync_kind, delta_link, updated_at, last_run_id)
  values (
    p_tenant_id,
    coalesce(nullif(btrim(p_sync_kind), ''), 'users_delta'),
    p_delta_link,
    clock_timestamp(),
    p_run_id
  )
  on conflict (tenant_id, sync_kind)
  do update set delta_link = excluded.delta_link,
                updated_at = excluded.updated_at,
                last_run_id = coalesce(excluded.last_run_id, audit_trail.entra_sync_cursor.last_run_id);
end;
$$;

-- Pre-login internal staff seeding: creates or refreshes iam.app_user for Entra
-- accounts holding MMS.User so managers and org-chart links resolve before day-1 login.
create function private.entra_sync_seed_staff(
  p_tenant_id uuid,
  p_object_id uuid,
  p_email text,
  p_display_name text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
  v_email text := nullif(lower(btrim(coalesce(p_email, ''))), '');
  v_name text := coalesce(nullif(btrim(coalesce(p_display_name, '')), ''), v_email, p_object_id::text);
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  select id into v_user_id
    from iam.app_user
   where kind = 'internal'
     and entra_tenant_id = p_tenant_id
     and entra_object_id = p_object_id
   limit 1;

  if v_user_id is null then
    insert into iam.app_user (
      kind, status, entra_tenant_id, entra_object_id, email, display_name
    )
    values (
      'internal', 'active', p_tenant_id, p_object_id, v_email, v_name
    )
    returning id into v_user_id;
  else
    update iam.app_user
       set display_name = coalesce(nullif(btrim(p_display_name), ''), display_name),
           email = coalesce(v_email, email)
     where id = v_user_id
       and status in ('active', 'invited')
       and (
         display_name is distinct from coalesce(nullif(btrim(p_display_name), ''), display_name)
         or email is distinct from coalesce(v_email, email)
       );
  end if;

  return v_user_id;
end;
$$;

-- Low-risk non-authority metadata sync: updates display_name/email and optionally
-- intra-unit line_manager_id without modifying unit_id or job_title_code.
create function private.entra_sync_apply_metadata(
  p_user_id uuid,
  p_display_name text default null,
  p_email text default null,
  p_entra_manager_oid uuid default null,
  p_auto_sync_intra_unit_manager boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user iam.app_user;
  v_manager_id uuid;
  v_profile_updated boolean := false;
  v_manager_updated boolean := false;
  v_email text := nullif(lower(btrim(coalesce(p_email, ''))), '');
  v_name text := nullif(btrim(coalesce(p_display_name, '')), '');
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  select * into v_user
    from iam.app_user
   where id = p_user_id
     and kind = 'internal'
     and status in ('active', 'invited');

  if not found then
    return jsonb_build_object('profile_updated', false, 'manager_updated', false);
  end if;

  if (v_name is not null and v_name is distinct from v_user.display_name)
     or (v_email is not null and v_email is distinct from v_user.email) then
    update iam.app_user
       set display_name = coalesce(v_name, display_name),
           email = coalesce(v_email, email)
     where id = p_user_id;
    v_profile_updated := true;
  end if;

  if coalesce(p_auto_sync_intra_unit_manager, false)
     and p_entra_manager_oid is not null
     and v_user.entra_tenant_id is not null then
    select m.id into v_manager_id
      from iam.app_user m
     where m.kind = 'internal'
       and m.status in ('active', 'invited')
       and m.entra_tenant_id = v_user.entra_tenant_id
       and m.entra_object_id = p_entra_manager_oid
       and m.id <> p_user_id
     limit 1;

    if v_manager_id is not null then
      update iam.staff_position
         set line_manager_id = v_manager_id
       where user_id = p_user_id
         and valid @> now()
         and line_manager_id is distinct from v_manager_id;
      if found then
        v_manager_updated := true;
        perform private.audit_event(
          'org.unit.changed', 'success', 'staff_position', p_user_id, null,
          'Entra delta sync: updated intra-unit reporting manager',
          jsonb_build_object('line_manager_id', v_manager_id, 'entra_manager_oid', p_entra_manager_oid)
        );
      end if;
    end if;
  end if;

  return jsonb_build_object(
    'profile_updated', v_profile_updated,
    'manager_updated', v_manager_updated
  );
end;
$$;

revoke all on function private.entra_sync_cursor_get(uuid, text) from public;
revoke all on function private.entra_sync_cursor_set(uuid, text, text, bigint) from public;
revoke all on function private.entra_sync_seed_staff(uuid, uuid, text, text) from public;
revoke all on function private.entra_sync_apply_metadata(uuid, text, text, uuid, boolean) from public;

grant execute on function private.entra_sync_cursor_get(uuid, text) to worker, int_sysadmin;
grant execute on function private.entra_sync_cursor_set(uuid, text, text, bigint) to worker, int_sysadmin;
grant execute on function private.entra_sync_seed_staff(uuid, uuid, text, text) to worker, int_sysadmin;
grant execute on function private.entra_sync_apply_metadata(uuid, text, text, uuid, boolean) to worker, int_sysadmin;

-- ----- source: db/src/private/70_uploads_and_quarantine.sql -----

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

-- ----- source: db/src/private/80_plan_approval.sql -----

-- Plan Approval (ADR-0046) private helpers.
-- Note: functions referencing pa.* tables use LANGUAGE plpgsql so pgschema can
-- apply schema `private` before schema `pa`.

create or replace function private.pa_ship_scope_cols(p_ship_id uuid)
returns text[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_cols text[];
begin
  if p_ship_id is null then
    return '{}'::text[];
  end if;
  select coalesce(array_agg(distinct m.col_code order by m.col_code), '{}'::text[])
    into v_cols
    from pa.ship_scope_map m
   where m.type_mms = any (private.ship_all_types_mms(p_ship_id));
  return v_cols;
end;
$$;

revoke all on function private.pa_ship_scope_cols(uuid) from public;
grant execute on function private.pa_ship_scope_cols(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

-- Returns applicable plan-approval matrix scope columns for a ship + discipline
-- (filters out columns marked is_applicable = false in qual.matrix_cell_rule, e.g. PA_2K under BULK_OIL).
create or replace function private.pa_ship_applicable_scope_cols(
  p_ship_id uuid,
  p_discipline_row_code text
)
returns text[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_cols text[];
begin
  if p_ship_id is null or p_discipline_row_code is null then
    return '{}'::text[];
  end if;
  select coalesce(array_agg(u.col_code order by u.col_code), '{}'::text[])
    into v_cols
    from unnest(private.pa_ship_scope_cols(p_ship_id)) as u(col_code)
   where not exists (
     select 1
       from qual.matrix_cell_rule cr
      where cr.row_code = p_discipline_row_code
        and cr.col_code = u.col_code
        and cr.is_applicable is false
   );
  return v_cols;
end;
$$;

revoke all on function private.pa_ship_applicable_scope_cols(uuid, text) from public;
grant execute on function private.pa_ship_applicable_scope_cols(uuid, text) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace function private.qual_has_matrix_cell(
  p_user_id uuid,
  p_row_code text,
  p_col_code text,
  p_levels text[],
  p_at timestamptz default now()
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_user_id is null or p_row_code is null or p_col_code is null or p_levels is null then
    return false;
  end if;
  return exists (
    select 1
      from qual.staff_matrix_entry e
      join qual.matrix_row r
        on r.section = 'plan_approval'
       and r.code = e.row_code
     where e.user_id = p_user_id
       and e.row_code = p_row_code
       and e.col_code = p_col_code
       and e.status = 'active'
       and e.revoked_at is null
       and e.valid @> coalesce(p_at, now())
       and e.level = any(p_levels)
       and r.active is true
  );
end;
$$;

revoke all on function private.qual_has_matrix_cell(uuid, text, text, text[], timestamptz) from public;
grant execute on function private.qual_has_matrix_cell(uuid, text, text, text[], timestamptz) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace function private.pa_can_read_project(p_project_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_role text := private.active_role();
  v_uid uuid := private.uid();
  v_proj record;
begin
  if p_project_id is null then
    return false;
  end if;
  if private.is_worker() then
    return true;
  end if;
  if v_uid is null then
    return false;
  end if;
  if v_role in ('int_compliance', 'int_sysadmin') then
    return true;
  end if;

  if v_role = 'ext_user' then
    return exists (
      select 1
        from pa.project_party pp
       where pp.project_id = p_project_id
         and pp.org_id = any(private.my_org_ids())
    );
  end if;

  select p.office_unit_id, p.handling_unit_id
    into v_proj
    from pa.project p
   where p.id = p_project_id;
  if not found then
    return false;
  end if;

  if v_proj.handling_unit_id = any(private.my_units())
     or v_proj.office_unit_id = any(private.my_handling_offices()) then
    return true;
  end if;

  if exists (
    select 1
      from pa.project_discipline pd
     where pd.project_id = p_project_id
       and (
         pd.lead_user_id = v_uid
         or pd.reviewer_user_id = v_uid
         or exists (
           select 1
             from pa.project_discipline_member pm
            where pm.discipline_id = pd.id
              and pm.user_id = v_uid
         )
       )
  ) then
    return true;
  end if;

  return false;
end;
$$;

revoke all on function private.pa_can_read_project(uuid) from public;
grant execute on function private.pa_can_read_project(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace function private.pa_assert_project_manage_access(
  p_project_id uuid,
  p_action_code text default 'pa.project.manage'
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.active_role();
  v_proj record;
begin
  if v_role = 'int_sysadmin' then
    raise exception 'sysadmin_cannot_manage_pa_project' using errcode = '42501';
  end if;
  if v_role not in ('int_coordinator', 'int_manager') then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  perform private.assert_not_break_glass(p_action_code);
  perform private.assert_authority(p_action_code);

  if not private.user_in_department('plan_approval_centre') then
    raise exception 'pac_department_required' using errcode = '42501';
  end if;

  if p_project_id is not null then
    select p.office_unit_id, p.handling_unit_id
      into v_proj
      from pa.project p
     where p.id = p_project_id;
    if not found then
      raise exception 'project_not_found' using errcode = 'P0002';
    end if;
    if not (
      v_proj.handling_unit_id = any(private.my_units())
      or v_proj.office_unit_id = any(private.my_handling_offices())
    ) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;
end;
$$;

revoke all on function private.pa_assert_project_manage_access(uuid, text) from public;
grant execute on function private.pa_assert_project_manage_access(uuid, text) to
  int_coordinator, int_manager;

-- PA-4: Check if user holds Q/L matrix cell in discipline for >= 1 active vessel of project
create or replace function private.pa_user_qualified_for_project_discipline(
  p_user_id uuid,
  p_project_id uuid,
  p_discipline_row_code text,
  p_at timestamptz default now()
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_user_id is null or p_project_id is null or p_discipline_row_code is null then
    return false;
  end if;
  if exists (
    select 1 from pa.project_vessel pv
     where pv.project_id = p_project_id
       and pv.is_active is true
  ) then
    return exists (
      select 1
        from pa.project_vessel pv
        cross join lateral (
          select private.pa_ship_applicable_scope_cols(pv.ship_id, p_discipline_row_code) as cols
        ) sc
       where pv.project_id = p_project_id
         and pv.is_active is true
         and coalesce(array_length(sc.cols, 1), 0) > 0
         and not exists (
           select 1
             from unnest(sc.cols) as col_code
            where not private.qual_has_matrix_cell(
              p_user_id,
              p_discipline_row_code,
              col_code,
              array['Q', 'L'],
              p_at
            )
         )
    );
  end if;
  -- No active vessels linked yet: require any active Q/L cell in this discipline
  return exists (
    select 1
      from qual.staff_matrix_entry e
      join qual.matrix_row r
        on r.section = 'plan_approval'
       and r.code = e.row_code
     where e.user_id = p_user_id
       and e.row_code = p_discipline_row_code
       and e.status = 'active'
       and e.revoked_at is null
       and e.valid @> coalesce(p_at, now())
       and e.level in ('Q', 'L')
       and r.active is true
  );
end;
$$;

revoke all on function private.pa_user_qualified_for_project_discipline(uuid, uuid, text, timestamptz) from public;
grant execute on function private.pa_user_qualified_for_project_discipline(uuid, uuid, text, timestamptz) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

-- PA-5: Assert caller can write/upload to a PA project (register/submission)
create or replace function private.pa_assert_project_submission_writable(
  p_project_id uuid,
  p_primary_discipline_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.active_role();
  v_uid uuid := private.uid();
  v_proj record;
begin
  select p.id, p.status, p.office_unit_id, p.handling_unit_id
    into v_proj
    from pa.project p
   where p.id = p_project_id;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.status <> 'open' then
    raise exception 'project_not_open' using errcode = '22023';
  end if;

  if v_role = 'ext_user' then
    if not exists (
      select 1
        from pa.project_party pp
       where pp.project_id = p_project_id
         and pp.party_role in ('applicant', 'designer')
         and pp.org_id = any(private.my_writable_org_ids())
    ) then
      raise exception 'unauthorized' using errcode = '42501';
    end if;
    return;
  end if;

  if v_role = 'int_sysadmin' then
    raise exception 'sysadmin_cannot_manage_pa_project' using errcode = '42501';
  end if;

  -- Lead of primary PA discipline may also manage documents/submissions
  if p_primary_discipline_id is not null and exists (
    select 1 from pa.project_discipline pd
     where pd.id = p_primary_discipline_id
       and pd.lead_user_id = v_uid
  ) then
    return;
  end if;

  if v_role in ('int_surveyor', 'int_manager') and exists (
    select 1
      from pa.project_discipline pd
     where pd.project_id = p_project_id
       and pd.lead_user_id = v_uid
  ) then
    return;
  end if;

  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');
end;
$$;

revoke all on function private.pa_assert_project_submission_writable(uuid, uuid) from public;
grant execute on function private.pa_assert_project_submission_writable(uuid, uuid) to
  ext_user, int_surveyor, int_coordinator, int_manager;

create or replace function private.pa_assert_document_writable(p_document_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_doc record;
begin
  select d.id, d.project_id, d.primary_discipline_id, d.status
    into v_doc
    from pa.document d
   where d.id = p_document_id;
  if not found then
    raise exception 'pa_document_not_found' using errcode = 'P0002';
  end if;
  if v_doc.status <> 'active' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  perform private.pa_assert_project_submission_writable(v_doc.project_id, v_doc.primary_discipline_id);
end;
$$;

revoke all on function private.pa_assert_document_writable(uuid) from public;
grant execute on function private.pa_assert_document_writable(uuid) to
  ext_user, int_surveyor, int_coordinator, int_manager;

-- PA-5/PA-7: Assert user is qualified in exact (discipline, ship_scope_col) for EVERY vessel of a revision
create or replace function private.pa_assert_qualified_for_revision(
  p_user_id uuid,
  p_revision_id uuid,
  p_at timestamptz default now()
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_doc record;
  v_v record;
  v_all_cols text[];
  v_app_cols text[];
  v_col text;
  v_count int := 0;
begin
  select d.discipline_row_code, d.project_id
    into v_doc
    from pa.document_revision r
    join pa.document d on d.id = r.document_id
   where r.id = p_revision_id;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;

  if private.user_has_overdue_monitoring(p_user_id) then
    raise exception 'monitoring_overdue_or_unsatisfactory' using errcode = '42501';
  end if;

  for v_v in
    select s.id as ship_id
      from pa.revision_vessel rv
      join pa.project_vessel pv on pv.id = rv.project_vessel_id
      join fleet.ship s on s.id = pv.ship_id
     where rv.revision_id = p_revision_id
  loop
    v_count := v_count + 1;
    v_all_cols := private.pa_ship_scope_cols(v_v.ship_id);
    if coalesce(array_length(v_all_cols, 1), 0) = 0 then
      raise exception 'ship_scope_unmapped' using errcode = '22023';
    end if;
    v_app_cols := private.pa_ship_applicable_scope_cols(v_v.ship_id, v_doc.discipline_row_code);
    if coalesce(array_length(v_app_cols, 1), 0) = 0 then
      raise exception 'unqualified_for_discipline_scope' using errcode = '42501';
    end if;
    foreach v_col in array v_app_cols loop
      if not private.qual_has_matrix_cell(p_user_id, v_doc.discipline_row_code, v_col, array['Q', 'L'], p_at) then
        raise exception 'unqualified_for_discipline_scope' using errcode = '42501';
      end if;
    end loop;
  end loop;

  if v_count = 0 then
    raise exception 'revision_has_no_vessels' using errcode = '22023';
  end if;
end;
$$;

revoke all on function private.pa_assert_qualified_for_revision(uuid, uuid, timestamptz) from public;
grant execute on function private.pa_assert_qualified_for_revision(uuid, uuid, timestamptz) to
  int_surveyor, int_coordinator, int_manager, worker;

-- PA-5/PA-7: Helpers for core.document / core.upload hooks (safe for private-before-pa apply order)
create or replace function private.pa_can_read_pa_document(p_pa_document_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_project_id uuid;
begin
  select d.project_id into v_project_id from pa.document d where d.id = p_pa_document_id;
  if not found then
    return false;
  end if;
  return private.pa_can_read_project(v_project_id);
end;
$$;

revoke all on function private.pa_can_read_pa_document(uuid) from public;
grant execute on function private.pa_can_read_pa_document(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace function private.pa_can_read_pa_letter(p_pa_letter_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_rec record;
begin
  select l.project_id, l.status into v_rec from pa.letter l where l.id = p_pa_letter_id;
  if not found then
    return false;
  end if;
  if private.active_role() = 'ext_user' and v_rec.status <> 'issued' then
    return false;
  end if;
  return private.pa_can_read_project(v_rec.project_id);
end;
$$;

revoke all on function private.pa_can_read_pa_letter(uuid) from public;
grant execute on function private.pa_can_read_pa_letter(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace function private.pa_entity_scope_unit(p_entity_type text, p_entity_id uuid)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_unit_id uuid;
begin
  if p_entity_type = 'pa_document' then
    select p.handling_unit_id into v_unit_id
      from pa.document d
      join pa.project p on p.id = d.project_id
     where d.id = p_entity_id;
  elsif p_entity_type = 'pa_letter' then
    select p.handling_unit_id into v_unit_id
      from pa.letter l
      join pa.project p on p.id = l.project_id
     where l.id = p_entity_id;
  end if;
  return v_unit_id;
end;
$$;

revoke all on function private.pa_entity_scope_unit(text, uuid) from public;
grant execute on function private.pa_entity_scope_unit(text, uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;


create or replace function private.pa_project_appraisal_complete(p_project_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_active_docs int;
  v_undisposed_docs int;
  v_open_ncs int;
begin
  select count(*)::int into v_active_docs
    from pa.document d
   where d.project_id = p_project_id
     and d.status = 'active';

  if v_active_docs = 0 then
    return false;
  end if;

  -- Every active document must have at least one issued positive determination on a non-superseded/non-withdrawn revision
  select count(*)::int into v_undisposed_docs
    from pa.document d
   where d.project_id = p_project_id
     and d.status = 'active'
     and not exists (
       select 1
         from pa.letter_item li
         join pa.letter l on l.id = li.letter_id
         join pa.document_revision r on r.id = li.revision_id
        where li.document_id = d.id
          and l.status = 'issued'
          and r.status = 'disposed'
          and li.determination in ('approved', 'approved_with_comments', 'examined_no_objection', 'noted_for_information')
     );

  if v_undisposed_docs > 0 then
    return false;
  end if;

  select count(*)::int into v_open_ncs
    from pa.comment c
   where c.project_id = p_project_id
     and c.severity = 'non_conformity'
     and c.status in ('open', 'responded');

  return v_open_ncs = 0;
end;
$$;

revoke all on function private.pa_project_appraisal_complete(uuid) from public;
grant execute on function private.pa_project_appraisal_complete(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;


create or replace function private.pa_discipline_label(p_row_code text)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select r.label
    from qual.matrix_row r
   where r.section = 'plan_approval'
     and r.code = p_row_code
   limit 1;
$$;

revoke all on function private.pa_discipline_label(text) from public;
grant execute on function private.pa_discipline_label(text) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;


create or replace function private.pa_letter_render_complete(
  p_letter_id uuid,
  p_pdf_document_id uuid default null,
  p_pdf_version_id uuid default null,
  p_error text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_letter pa.letter;
begin
  select * into v_letter from pa.letter where id = p_letter_id for update;
  if not found then
    raise exception 'letter_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context(
    case when p_error is null then 'PA letter PDF rendered' else 'PA letter PDF render failed' end
  );

  if p_error is null then
    update pa.letter
       set pdf_document_id = p_pdf_document_id,
           pdf_version_id = p_pdf_version_id,
           render_status = 'rendered',
           render_error = null
     where id = v_letter.id;
  else
    update pa.letter
       set render_status = 'failed',
           render_error = left(p_error, 2000)
     where id = v_letter.id;
  end if;
end;
$$;

revoke all on function private.pa_letter_render_complete(uuid, uuid, uuid, text) from public;
grant execute on function private.pa_letter_render_complete(uuid, uuid, uuid, text) to worker;

-- ===== schema: core =====

set local search_path = '';

-- ----- source: db/src/core/main.sql -----

-- Organisation model. See plan §12.1 and O-01.

create table core.region (
  code text,
  name text not null,
  constraint region_pk primary key (code)
);

create table core.org_unit_type (
  code text,
  scoping text not null,
  default_family text,
  constraint org_unit_type_pk primary key (code),
  constraint org_unit_type_scoping_ck check (scoping in ('location', 'routed', 'global'))
);

create table core.org_unit (
  id uuid not null default uuidv7(),
  code text not null,
  name text not null,
  unit_type text not null,
  parent_id uuid,
  region_code text,
  function_code text,
  level int not null default 0,
  path extensions.ltree,
  active boolean not null default true,
  valid tstzrange not null default tstzrange(now(), null),
  row_version int not null default 1,
  constraint org_unit_pk primary key (id),
  constraint org_unit_code_uk unique (code),
  constraint org_unit_type_fk foreign key (unit_type) references core.org_unit_type (code),
  constraint org_unit_parent_fk foreign key (parent_id) references core.org_unit (id),
  constraint org_unit_region_fk foreign key (region_code) references core.region (code),
  constraint org_unit_parent_ck check (parent_id is distinct from id),
  constraint org_unit_level_ck check (level >= 0),
  constraint org_unit_function_ck check ((unit_type = 'ho_department') = (function_code is not null)),
  constraint org_unit_valid_bounds_ck check (
    isempty(valid) or (lower_inc(valid) and not upper_inc(valid))
  )
);
create index org_unit_parent_ix on core.org_unit (parent_id);
create index org_unit_region_ix on core.org_unit (region_code);
create index org_unit_path_ix on core.org_unit using gist (path);
create index org_unit_active_parent_ix on core.org_unit (parent_id, unit_type, name) where active;
create index org_unit_search_tsv_ix on core.org_unit
  using gin (to_tsvector('simple', coalesce(code, '') || ' ' || coalesce(name, '') || ' ' || coalesce(region_code, '')))
  where active;

create table core.org_unit_alias (
  id uuid not null default uuidv7(),
  unit_id uuid not null,
  source text not null,
  external_key text not null,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint org_unit_alias_pk primary key (id),
  constraint org_unit_alias_unit_fk foreign key (unit_id) references core.org_unit (id) on delete cascade,
  constraint org_unit_alias_source_ck check (
    source in ('entra_office', 'entra_department', 'entra_extension', 'hris_code')
  ),
  constraint org_unit_alias_key_ck check (btrim(external_key) <> '')
);
create unique index org_unit_alias_source_key_uk
  on core.org_unit_alias (source, lower(external_key))
  where active;
create index org_unit_alias_unit_ix on core.org_unit_alias (unit_id);

create table core.org_unit_coverage (
  id uuid not null default uuidv7(),
  unit_id uuid not null,
  covered_unit_id uuid not null,
  valid tstzrange not null default tstzrange(now(), null),
  set_by uuid not null,
  reason text not null,
  constraint org_unit_coverage_pk primary key (id),
  constraint org_unit_coverage_unit_fk foreign key (unit_id) references core.org_unit (id),
  constraint org_unit_coverage_covered_fk foreign key (covered_unit_id) references core.org_unit (id),
  constraint org_unit_coverage_self_ck check (unit_id <> covered_unit_id),
  -- R2.5: explicit [) range convention (empty ranges allowed).
  constraint org_unit_coverage_valid_bounds_ck check (
    isempty(valid) or (lower_inc(valid) and not upper_inc(valid))
  ),
  constraint org_unit_coverage_ex exclude using gist (unit_id with =, covered_unit_id with =, valid with &&)
);
create index org_unit_coverage_covered_ix on core.org_unit_coverage (covered_unit_id);

create table core.routing_rule (
  id uuid not null default uuidv7(),
  work_type text not null,
  region_code text,
  handling_unit_id uuid not null,
  valid tstzrange not null default tstzrange(now(), null),
  constraint routing_rule_pk primary key (id),
  constraint routing_rule_region_fk foreign key (region_code) references core.region (code),
  constraint routing_rule_handling_fk foreign key (handling_unit_id) references core.org_unit (id),
  constraint routing_rule_valid_bounds_ck check (
    isempty(valid) or (lower_inc(valid) and not upper_inc(valid))
  ),
  constraint routing_rule_ex exclude using gist (work_type with =, (coalesce(region_code, '*')) with =, valid with &&)
);
create index routing_rule_handling_ix on core.routing_rule (handling_unit_id);

create function core.org_unit_descendants(p_roots uuid[])
returns table (id uuid)
language sql
stable
as $$
  with recursive d(id) as (
    select unnest(p_roots)
    union
    select u.id
      from core.org_unit u
      join d on u.parent_id = d.id
  )
  select id from d;
$$;

create trigger org_unit_tree_check
  before insert or update on core.org_unit
  for each row execute function private.org_unit_tree_check();

create trigger org_unit_path_cascade
  after update of code, parent_id on core.org_unit
  for each row execute function private.org_unit_path_cascade();

alter table core.region enable row level security;
alter table core.org_unit_type enable row level security;
alter table core.org_unit enable row level security;
alter table core.org_unit_alias enable row level security;
alter table core.org_unit_coverage enable row level security;
alter table core.routing_rule enable row level security;

create policy region_read on core.region
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy org_unit_type_read on core.org_unit_type
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy org_unit_read on core.org_unit
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy org_unit_ext_read on core.org_unit
  for select to ext_user
  using (unit_type in ('station', 'regional_office') and active);

create policy org_unit_alias_read on core.org_unit_alias
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (true);

create policy org_unit_coverage_read on core.org_unit_coverage
  for select to int_coordinator, int_manager, int_compliance, int_sysadmin
  using (true);

create policy routing_rule_read on core.routing_rule
  for select to int_coordinator, int_manager, int_compliance, int_sysadmin
  using (true);

grant select on core.region, core.org_unit_type,
  core.org_unit_coverage, core.routing_rule to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on core.org_unit_alias to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

grant select on core.org_unit to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

revoke all on function core.org_unit_descendants(uuid[]) from public;
grant execute on function core.org_unit_descendants(uuid[]) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create table core.outbox (
  id uuid primary key default uuidv7(),
  kind text not null,
  payload jsonb not null default '{}',
  status text not null default 'pending',
  attempts int not null default 0,
  max_attempts int not null default 5,
  next_at timestamptz not null default now(),
  lease_expires_at timestamptz,
  leased_by text,
  last_error_class text,
  enqueued_by uuid,
  created_at timestamptz not null default now(),
  constraint outbox_status_ck check (status in ('pending', 'processing', 'done', 'failed', 'dead_letter')),
  constraint outbox_attempts_ck check (attempts >= 0),
  constraint outbox_max_attempts_ck check (max_attempts >= 1)
);
create index outbox_pending_ix on core.outbox (next_at) where status = 'pending';
create index outbox_lease_expired_ix on core.outbox (lease_expires_at) where status = 'processing';

create trigger outbox_audit_capture
  after insert or update or delete on core.outbox
  for each row execute function private.audit_capture();

alter table core.outbox enable row level security;

create policy outbox_worker_admin_all on core.outbox
  for all to worker, int_sysadmin
  using (true)
  with check (true);

create trigger org_unit_audit_capture
  after insert or update or delete on core.org_unit
  for each row execute function private.audit_capture();

create trigger org_unit_coverage_audit_capture
  after insert or update or delete on core.org_unit_coverage
  for each row execute function private.audit_capture();

create trigger routing_rule_audit_capture
  after insert or update or delete on core.routing_rule
  for each row execute function private.audit_capture();

create table core.document (
  id uuid not null default uuidv7(),
  entity_type text not null,
  entity_id uuid not null,
  doc_type text not null,
  title text not null,
  status text not null default 'active',
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint document_pk primary key (id),
  -- R2.1: one logical document per (entity_type, entity_id, doc_type). The
  -- title belongs to the logical document; filenames/MIME data belong to
  -- versions. This constraint also gives document_create_version an atomic
  -- ON CONFLICT target instead of a race-prone select-then-insert.
  constraint document_logical_uk unique (entity_type, entity_id, doc_type),
  constraint document_status_ck check (status in ('active', 'archived', 'superseded'))
);
create index document_entity_ix on core.document (entity_type, entity_id);

create trigger document_stamp
  before insert or update on core.document
  for each row execute function private.stamp();

create trigger document_audit_capture
  after insert or update or delete on core.document
  for each row execute function private.audit_capture();

alter table core.document enable row level security;

create policy document_staff_read on core.document
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_document(id));

create policy document_ext_read on core.document
  for select to ext_user
  using (private.can_read_document(id));

grant select on core.document to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create table core.document_version (
  id uuid not null default uuidv7(),
  document_id uuid not null,
  revision_no int not null default 1,
  storage_path text not null,
  file_name text not null,
  mime_type text not null,
  byte_size bigint not null,
  sha256 bytea not null,
  scan_status text not null default 'pending',
  -- Claim/lease state for the scan worker (ADR-0023 §8). 'scanning' means a
  -- worker has taken the row; `scan_lease_expires_at` bounds how long the claim
  -- lasts so a crashed worker cannot strand the version forever.
  scan_lease_expires_at timestamptz,
  scan_attempts int not null default 0,
  scanned_at timestamptz,
  threat_name text,
  scanner_engine text,
  created_at timestamptz not null default now(),
  created_by uuid,
  constraint document_version_pk primary key (id),
  constraint document_version_document_fk foreign key (document_id) references core.document (id),
  constraint document_version_revision_uk unique (document_id, revision_no),
  constraint document_version_revision_ck check (revision_no >= 1),
  constraint document_version_byte_size_ck check (byte_size >= 0),
  constraint document_version_sha256_ck check (octet_length(sha256) = 32),
  constraint document_version_scan_status_ck check (scan_status in ('pending', 'scanning', 'clean', 'infected', 'error'))
);
create index document_version_document_ix on core.document_version (document_id);

create trigger document_version_audit_capture
  after insert or update or delete on core.document_version
  for each row execute function private.audit_capture();

alter table core.document_version enable row level security;

create policy document_version_staff_read on core.document_version
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_document(document_id));

create policy document_version_ext_read on core.document_version
  for select to ext_user
  using (private.can_read_document(document_id));

grant select on core.document_version to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- ADR-0023: the upload lifecycle is its own record. A logical document does not
-- exist until an upload reaches `clean`, so an infected or failed upload has a
-- tombstone here (and audit rows) but no core.document and no
-- core.document_version: it can never be attached, downloaded or counted.
--
-- States: prepared -> uploaded -> pending_scan -> clean | infected | error,
-- and prepared/uploaded -> abandoned when the sweep expires them.
create table core.upload (
  id uuid not null default uuidv7(),
  entity_type text not null,
  entity_id uuid not null,
  doc_type text not null,
  file_name text not null,
  mime_type text,
  byte_size bigint,
  -- Written by the server from the bytes it read; the caller never supplies it.
  sha256 bytea,
  quarantine_path text not null,
  upload_state text not null default 'prepared',
  scanner_engine text,
  threat_name text,
  scanned_at timestamptz,
  -- Set when the upload becomes a document, so finalize is replayable.
  document_version_id uuid,
  expires_at timestamptz not null,
  finalize_lease_expires_at timestamptz,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint upload_pk primary key (id),
  constraint upload_document_version_fk foreign key (document_version_id)
    references core.document_version (id),
  constraint upload_entity_type_ck check (entity_type in ('survey_request', 'survey_job', 'pa_document')),
  constraint upload_state_ck check (
    upload_state in ('prepared', 'uploaded', 'finalizing', 'pending_scan', 'clean', 'infected', 'error', 'abandoned')
  ),
  constraint upload_expiry_ck check (expires_at > created_at),
  constraint upload_byte_size_ck check (byte_size is null or byte_size >= 0),
  constraint upload_sha256_ck check (sha256 is null or octet_length(sha256) = 32),
  -- A clean upload must name the version it produced; a non-clean upload must not.
  constraint upload_clean_version_ck check (
    (upload_state = 'clean' and document_version_id is not null)
    or (upload_state <> 'clean' and document_version_id is null)
  ),
  -- Only an approved scanner may settle a verdict; production status is enforced
  -- on new verdicts by upload_approved_scanner_tr so pg_restore and scanner
  -- retirement never break historical rows.
  constraint upload_scanner_fk foreign key (scanner_engine)
    references private.approved_scanner_engine (engine),
  constraint upload_verdict_ck check (
    upload_state not in ('clean', 'infected')
    or (scanner_engine is not null and scanned_at is not null)
  )
);
create index upload_state_ix on core.upload (upload_state, expires_at);
create index upload_created_by_state_ix on core.upload (created_by, upload_state);
create unique index upload_path_uk on core.upload (quarantine_path);
create index upload_entity_ix on core.upload (entity_type, entity_id);

create trigger upload_stamp
  before insert or update on core.upload
  for each row execute function private.stamp();

create trigger upload_approved_scanner_tr
  before insert or update on core.upload
  for each row execute function private.enforce_upload_approved_scanner();

create trigger upload_audit_capture
  after insert or update or delete on core.upload
  for each row execute function private.audit_capture();

alter table core.upload enable row level security;




-- ---------------------------------------------------------------------------
-- Maritime classification and survey reference catalogue
-- ---------------------------------------------------------------------------

create type core.certificate_applicability_enum as enum (
  'Vessel',
  'Company'
);

create type core.task_status_enum as enum (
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

create type core.survey_execution_status_enum as enum (
  'partial',
  'scheduled',
  'executing',
  'completed',
  'postponed'
);

create type core.data_type_enum as enum (
  'text',
  'integer',
  'decimal',
  'boolean',
  'date',
  'datetime',
  'selection',
  'multi_select'
);

create type core.compatibility_type_enum as enum (
  'requires',
  'incompatible',
  'recommended'
);

create table core.administration_type (
  code varchar(2) primary key,
  name varchar(100) not null
);

create table core.class_status (
  code varchar(2) primary key,
  name varchar(100) not null,
  suspends_notations boolean not null default false
);

create table core.ship_status (
  code varchar(20) primary key,
  name varchar(100) not null
);

create table core.certificate_status (
  code varchar(2) primary key,
  name varchar(100) not null
);

create table core.certificate_validity_type (
  code varchar(2) primary key,
  name varchar(100) not null
);

create table core.certificate_category (
  code varchar(3) primary key,
  name varchar(100) not null
);

create table core.certificate_internal_category (
  code varchar(3) primary key,
  name varchar(100) not null,
  description text
);

create table core.certificate_action (
  code varchar(3) primary key,
  name varchar(100) not null
);

create table core.survey_audit_status (
  code varchar(2) primary key,
  name varchar(100) not null
);

create table core.finding_type (
  code varchar(2) primary key,
  name varchar(100) not null
);

create table core.finding_status (
  code varchar(1) primary key,
  name varchar(30) not null
);

create table core.classification_society (
  code varchar(20) primary key,
  name varchar(100) not null,
  is_iacs_member boolean not null default false,
  is_qscs_compliant boolean not null default false,
  is_own_society boolean not null default false
);
create unique index classification_society_own_uk
  on core.classification_society (is_own_society)
  where is_own_society is true;

create table core.vessel_type_iacs (
  code varchar(2) primary key,
  name varchar(100) not null
);

create table core.vessel_type_mms (
  code varchar(2) primary key,
  name varchar(100) not null
);

create table core.maritime_convention (
  code text primary key,
  name text not null,
  short_name text not null,
  imo_instrument text,
  is_active boolean not null default true
);

create table core.flag (
  code varchar(3) primary key,
  name varchar(20) not null,
  fullname varchar(100) not null,
  is_hssc boolean not null default false,
  amend_expiry_on_advance boolean not null default false,
  is_active boolean default true
);

create table core.certificate_type (
  code varchar(10) primary key,
  description varchar(100) not null,
  convention_code text references core.maritime_convention (code) on delete restrict,
  flag_code varchar(3) references core.flag (code) on delete restrict,
  is_statutory boolean not null default true,
  endorsement_profile text not null default 'none',
  constraint certificate_type_endorsement_profile_ck check (
    endorsement_profile in (
      'annual_3_intermediate_1',
      'annual_3_periodical_1',
      'annual_4',
      'periodical_4',
      'intermediate_1',
      'none'
    )
  )
);
create index certificate_type_convention_ix on core.certificate_type (convention_code) where convention_code is not null;
create index certificate_type_flag_ix on core.certificate_type (flag_code) where flag_code is not null;

create table core.survey_audit_type (
  code varchar(2) primary key,
  name varchar(100) not null,
  is_scheduled boolean not null
);

create table core.certificate_template (
  code varchar(32) primary key,
  name varchar(100) not null,
  version varchar(20) not null,
  cert_code varchar(10) references core.certificate_type (code),
  flag_code varchar(3) references core.flag (code),
  validity_type varchar(2) references core.certificate_validity_type (code),
  document_outcome_code text,
  category varchar(3) references core.certificate_category (code),
  internal_category varchar(3) references core.certificate_internal_category (code),
  status text not null default 'draft',
  rml_content text,
  rml_sha256 text,
  content_author_ids uuid[] not null default '{}',
  field_schema jsonb not null default '[]'::jsonb,
  parent_template_code varchar(32) references core.certificate_template (code) on delete set null,
  description text,
  applicability core.certificate_applicability_enum,
  published_at timestamptz,
  published_by uuid,
  retired_at timestamptz,
  retired_by uuid,
  created_at timestamptz default current_timestamp,
  created_by uuid,
  updated_at timestamptz default current_timestamp,
  updated_by uuid,
  row_version int not null default 1,
  is_active boolean default true,
  constraint certificate_template_status_ck check (status in ('draft', 'published', 'retired')),
  constraint certificate_template_field_schema_ck check (jsonb_typeof(field_schema) = 'array')
);
create index certificate_template_cert_status_ix
  on core.certificate_template (cert_code, status);
create index certificate_template_resolve_ix
  on core.certificate_template (cert_code, flag_code, validity_type, document_outcome_code)
  where status = 'published' and is_active = true;

create table core.survey_audit_catalog (
  id integer generated always as identity primary key,
  code varchar(20) not null unique,
  name varchar(120) not null,
  description text,
  item_kind text not null default 'survey' check (item_kind in ('survey', 'audit', 'doc')),
  certificate_type_code varchar(10) references core.certificate_type (code) on delete set null,
  survey_audit_type_code varchar(2) references core.survey_audit_type (code),
  fee decimal(9, 2),
  period interval,
  window_before interval,
  window_after interval,
  is_statutory boolean not null default false,
  is_mandatory boolean not null default false,
  is_periodical boolean not null default true,
  hssc_resolution varchar(30),
  obligation_kind text check (
    obligation_kind is null
    or obligation_kind in (
      'annual', 'intermediate', 'periodical', 'renewal', 'bottom',
      'continuous_item', 'audit_initial', 'audit_intermediate', 'audit_renewal',
      'tailshaft', 'boiler', 'other'
    )
  ),
  window_rule text check (
    window_rule is null
    or window_rule in (
      'each_anniversary', 'second_or_third_anniversary', 'renewal_3m',
      'bottom_36m', 'bottom_pax_annual', 'bottom_esp', 'audit_2nd_3rd', 'interval_from_last'
    )
  ),
  flag_code varchar(3) references core.flag (code) on delete restrict,
  created_at timestamptz default current_timestamp,
  updated_at timestamptz default current_timestamp,
  is_active boolean not null default true,
  constraint survey_audit_catalog_cert_type_kind_uk unique (certificate_type_code, survey_audit_type_code)
);
create index survey_audit_catalog_flag_ix on core.survey_audit_catalog (flag_code) where flag_code is not null;

-- ADR-0039: Data-driven survey report workflow types, document requirements, and amendment reasons.
create table core.report_workflow_type (
  code varchar(30) primary key,
  name varchar(200) not null,
  job_type text not null,
  countersign_policy text not null,
  review_policy text not null,
  release_action_code text not null,
  countersign_action_code text,
  submit_deadline_days integer,
  requires_attendance boolean not null default true,
  requires_onboard_approval boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp,
  constraint report_workflow_type_job_type_ck check (
    job_type in ('survey', 'audit', 'mc_testing', 'newbuilding')
  ),
  constraint report_workflow_type_countersign_ck check (
    countersign_policy in ('never', 'if_lead_lacks_release', 'always')
  ),
  constraint report_workflow_type_review_ck check (
    review_policy in ('mandatory', 'optional')
  ),
  constraint report_workflow_type_countersign_code_ck check (
    countersign_policy = 'never' or countersign_action_code is not null
  ),
  constraint report_workflow_type_deadline_ck check (
    submit_deadline_days is null or submit_deadline_days > 0
  )
);

create table core.report_document_requirement (
  id integer generated always as identity primary key,
  workflow_type_code varchar(30) not null references core.report_workflow_type (code) on delete cascade,
  doc_type text not null,
  vessel_type_mms varchar(2) references core.vessel_type_mms (code),
  survey_audit_type_code varchar(2) references core.survey_audit_type (code),
  description text not null,
  is_active boolean not null default true,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp
);

create table core.report_amendment_reason (
  code varchar(30) primary key,
  name varchar(200) not null,
  is_active boolean not null default true,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp
);

create table core.checklist_template (
  code varchar(10) primary key,
  survey_catalog_id integer not null references core.survey_audit_catalog (id) on delete cascade,
  workflow_type_code varchar(30) references core.report_workflow_type (code) on delete restrict,
  name varchar(100) not null,
  version varchar(20) not null,
  status varchar(20) not null default 'published',
  description text,
  created_at timestamptz default current_timestamp,
  updated_at timestamptz default current_timestamp,
  is_active boolean default true,
  row_version integer not null default 1,
  constraint checklist_template_status_ck check (status in ('draft', 'published', 'retired'))
);

create table core.checklist_result (
  code varchar(2) primary key,
  description varchar(200) not null,
  outcome varchar(20) not null default 'not_examined',
  requires_remark boolean not null default false,
  requires_finding boolean not null default false,
  credits_breakdown_item boolean not null default false,
  sort_order integer not null default 0,
  constraint checklist_result_outcome_ck check (
    outcome in ('satisfactory', 'deficient', 'not_applicable', 'not_examined')
  )
);

-- ADR-0040: Immutable versioned snapshots for checklist templates.
create table core.checklist_template_version (
  id uuid not null default uuidv7() primary key,
  checklist_template_code varchar(10) not null references core.checklist_template (code) on delete cascade,
  version_number integer not null,
  status varchar(20) not null default 'draft',
  effective_from date,
  change_summary text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  published_by uuid,
  published_at timestamptz,
  retired_by uuid,
  retired_at timestamptz,
  row_version integer not null default 1,
  constraint checklist_template_version_no_ck check (version_number >= 1),
  constraint checklist_template_version_status_ck check (status in ('draft', 'published', 'retired')),
  constraint checklist_template_version_tpl_no_uk unique (checklist_template_code, version_number)
);
create unique index checklist_template_version_one_draft_uk
  on core.checklist_template_version (checklist_template_code)
  where status = 'draft';
create unique index checklist_template_version_published_eff_uk
  on core.checklist_template_version (checklist_template_code, effective_from) nulls not distinct
  where status = 'published';
create index checklist_template_version_tpl_ix
  on core.checklist_template_version (checklist_template_code, version_number desc);

create table core.breakdown_node_kind (
  code varchar(30) primary key,
  label varchar(100) not null,
  description text,
  sort_order integer not null default 0,
  is_active boolean not null default true
);

create table core.space_type (
  code varchar(30) primary key,
  label varchar(100) not null,
  is_ballast boolean not null default false,
  esp_relevant boolean not null default false,
  sort_order integer not null default 0,
  is_active boolean not null default true
);

create table core.equipment_type (
  code varchar(30) primary key,
  label varchar(100) not null,
  category varchar(30) not null default 'machinery',
  cms_eligible boolean not null default false,
  sort_order integer not null default 0,
  is_active boolean not null default true
);

create table core.breakdown_change_reason (
  code varchar(40) primary key,
  label varchar(120) not null,
  description text,
  requires_reference boolean not null default false,
  sort_order integer not null default 0,
  is_active boolean not null default true
);

create table core.breakdown_template (
  id integer generated always as identity primary key,
  code varchar(50) not null,
  name varchar(200) not null,
  description text,
  version varchar(20) not null default '1.0',
  status varchar(20) not null default 'draft',
  is_active boolean not null default true,
  parent_template_id integer references core.breakdown_template (id) on delete set null,
  published_at timestamptz,
  published_by uuid,
  created_by uuid,
  updated_by uuid,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp,
  row_version integer not null default 1,
  constraint uq_template_code_version unique (code, version),
  constraint breakdown_template_status_ck check (status in ('draft', 'published', 'retired'))
);

create table core.breakdown_template_ship_type (
  template_id integer not null references core.breakdown_template (id) on delete cascade,
  vessel_type_mms varchar(2) not null references core.vessel_type_mms (code),
  constraint breakdown_template_ship_type_pk primary key (template_id, vessel_type_mms)
);

create table core.breakdown_template_node (
  id integer generated always as identity primary key,
  template_id integer not null references core.breakdown_template (id) on delete cascade,
  parent_node_id integer,
  code varchar(50) not null,
  name varchar(200) not null,
  description text,
  category varchar(100),
  node_kind varchar(30) not null default 'system' references core.breakdown_node_kind (code),
  space_type varchar(30) references core.space_type (code),
  equipment_type varchar(30) references core.equipment_type (code),
  instance_code_pattern varchar(50),
  class_notation_id integer,
  level integer not null default 0,
  sort_order integer not null default 0,
  is_instantiable boolean not null default false,
  default_quantity integer not null default 1,
  is_active boolean not null default true,
  metadata jsonb default '{}'::jsonb,
  is_mandatory boolean not null default true,
  is_leaf boolean not null default false,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp,
  constraint uq_template_node_code unique (template_id, code),
  constraint uq_template_node_template_id_id unique (template_id, id),
  constraint fk_template_node_parent_same_template
    foreign key (template_id, parent_node_id)
    references core.breakdown_template_node (template_id, id) on delete cascade,
  constraint chk_no_self_parent check (id != parent_node_id),
  constraint chk_template_node_default_qty check (default_quantity between 1 and 50)
);

create table core.breakdown_template_node_particular (
  id integer generated always as identity primary key,
  template_node_id integer not null references core.breakdown_template_node (id) on delete cascade,
  attr_key varchar(100) not null,
  attr_title varchar(200) not null,
  data_type core.data_type_enum not null,
  default_value text,
  selection_options jsonb,
  unit varchar(20),
  is_required boolean not null default false,
  is_internal boolean not null default false,
  sort_order integer not null default 0,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp,
  constraint uq_tnode_attr unique (template_node_id, attr_key)
);

create table core.breakdown_template_node_survey_item (
  id integer generated always as identity primary key,
  template_node_id integer not null references core.breakdown_template_node (id) on delete cascade,
  survey_catalog_id integer not null references core.survey_audit_catalog (id) on delete restrict,
  scheme varchar(20) not null default 'CMS',
  interval_months integer not null default 60,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp,
  constraint uq_tnode_survey_item unique (template_node_id, survey_catalog_id, scheme),
  constraint chk_tnode_survey_scheme check (scheme in ('CMS', 'CHS', 'PERIODIC')),
  constraint chk_tnode_survey_interval check (interval_months between 1 and 120)
);

create table core.checklist_section (
  id integer generated always as identity primary key,
  template_version_id uuid not null references core.checklist_template_version (id) on delete cascade,
  code varchar(50) not null,
  section_number varchar(20) not null,
  title text not null,
  description text,
  default_completion_stage varchar(20) not null default 'after_approval',
  sort_order integer not null default 0,
  is_active boolean not null default true,
  row_version int not null default 1,
  constraint checklist_section_ver_code_uk unique (template_version_id, code),
  constraint checklist_section_ver_num_uk unique (template_version_id, section_number),
  constraint checklist_section_default_stage_ck check (default_completion_stage in ('before_approval', 'after_approval'))
);
create index checklist_section_ver_ix on core.checklist_section (template_version_id);

-- ADR-0040: Section-level ship-particular applicability conditions (inherited by all items in section).
-- Rows sharing condition_group are ANDed; distinct groups are ORed.
create table core.checklist_section_condition (
  id integer generated always as identity primary key,
  section_id integer not null references core.checklist_section (id) on delete cascade,
  condition_type varchar(40) not null,
  condition_operator varchar(10) not null default 'eq',
  condition_value text not null,
  condition_group integer not null default 1,
  created_at timestamptz not null default current_timestamp,
  constraint checklist_section_condition_type_ck check (
    condition_type in (
      'vessel_type_iacs',
      'vessel_type_mms',
      'flag_code',
      'gt_gte',
      'gt_lt',
      'dwt_gte',
      'dwt_lt',
      'length_gte',
      'length_lt',
      'length_oa_gte',
      'length_oa_lt',
      'keel_laid_on_or_after',
      'keel_laid_before',
      'contract_date_on_or_after',
      'contract_date_before',
      'build_date_on_or_after',
      'build_date_before',
      'ship_age_gte',
      'ship_age_lt',
      'certificate_code',
      'notation_code',
      'space_type',
      'equipment_type',
      'is_international_voyage',
      'is_commercial',
      'is_inland_waterway',
      'max_passengers_gt',
      'max_passengers_lte',
      'certified_persons_gt',
      'has_ballast_water_tanks',
      'is_self_propelled',
      'propulsion_power_kw_gt'
    )
  ),
  constraint checklist_section_condition_op_ck check (
    condition_operator in ('eq', 'neq', 'in', 'not_in')
  ),
  constraint checklist_section_condition_group_ck check (condition_group >= 1)
);
create index checklist_section_condition_sec_ix on core.checklist_section_condition (section_id);

-- ADR-0041: Declarative section-level additive checklist composition (e.g. Intermediate includes Annual, Renewal includes Intermediate).
create table core.checklist_section_include (
  id integer generated always as identity primary key,
  section_id integer not null references core.checklist_section (id) on delete cascade,
  include_template_code varchar(10) not null references core.checklist_template (code) on delete restrict,
  include_section_code varchar(50) not null,
  exclude_item_codes text[] not null default '{}'::text[],
  sort_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default current_timestamp,
  constraint checklist_section_include_uk unique (section_id, include_template_code, include_section_code)
);
create index checklist_section_include_sec_ix on core.checklist_section_include (section_id);
create index checklist_section_include_tpl_ix on core.checklist_section_include (include_template_code);

create table core.checklist_item (
  id integer generated always as identity primary key,
  code varchar(100),
  item_number integer not null,
  section_id integer not null references core.checklist_section (id) on delete cascade,
  content varchar(1000) not null,
  description text,
  target_space_type varchar(30) references core.space_type (code) on delete set null,
  target_equipment_type varchar(30) references core.equipment_type (code) on delete set null,
  reg_reference text,
  referenced_item_id integer references core.checklist_item (id) on delete set null,
  is_mandatory boolean not null default true,
  completion_stage varchar(20) not null default 'after_approval',
  sort_order integer not null default 0,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp,
  is_active boolean not null default true,
  row_version int not null default 1,
  constraint checklist_item_completion_stage_ck check (completion_stage in ('before_approval', 'after_approval'))
);
create unique index checklist_item_section_code_uk
  on core.checklist_item (section_id, code)
  where code is not null;

create table core.checklist_item_particular (
  id integer generated always as identity primary key,
  checklist_item_id integer not null references core.checklist_item (id) on delete cascade,
  attr_key varchar(100) not null,
  attr_title varchar(300) not null,
  data_type core.data_type_enum not null default 'text',
  unit varchar(50),
  default_value text,
  selection_options jsonb,
  min_value numeric,
  max_value numeric,
  is_required boolean not null default true,
  sort_order integer not null default 0,
  description text,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp,
  unique (checklist_item_id, attr_key)
);

-- ADR-0040: Structured ship-particular applicability conditions per checklist item.
-- Rows sharing condition_group are ANDed; distinct groups are ORed.
create table core.checklist_item_condition (
  id integer generated always as identity primary key,
  checklist_item_id integer not null references core.checklist_item (id) on delete cascade,
  condition_type varchar(40) not null,
  condition_operator varchar(10) not null default 'eq',
  condition_value text not null,
  condition_group integer not null default 1,
  created_at timestamptz not null default current_timestamp,
  constraint checklist_item_condition_type_ck check (
    condition_type in (
      'vessel_type_iacs',
      'vessel_type_mms',
      'flag_code',
      'gt_gte',
      'gt_lt',
      'dwt_gte',
      'dwt_lt',
      'length_gte',
      'length_lt',
      'length_oa_gte',
      'length_oa_lt',
      'keel_laid_on_or_after',
      'keel_laid_before',
      'contract_date_on_or_after',
      'contract_date_before',
      'build_date_on_or_after',
      'build_date_before',
      'ship_age_gte',
      'ship_age_lt',
      'certificate_code',
      'notation_code',
      'space_type',
      'equipment_type',
      'is_international_voyage',
      'is_commercial',
      'is_inland_waterway',
      'max_passengers_gt',
      'max_passengers_lte',
      'certified_persons_gt',
      'has_ballast_water_tanks',
      'is_self_propelled',
      'propulsion_power_kw_gt'
    )
  ),
  constraint checklist_item_condition_op_ck check (
    condition_operator in ('eq', 'neq', 'in', 'not_in')
  ),
  constraint checklist_item_condition_group_ck check (condition_group >= 1)
);
create index checklist_item_condition_item_ix on core.checklist_item_condition (checklist_item_id);

create table core.survey_preparation_section (
  id integer generated always as identity primary key,
  survey_catalog_id integer not null references core.survey_audit_catalog (id) on delete cascade,
  code varchar(100),
  category varchar(20),
  content varchar(1000),
  description text,
  guidance text,
  created_at timestamptz default current_timestamp,
  updated_at timestamptz default current_timestamp,
  is_active boolean default true
);

create table core.survey_preparation (
  id integer generated always as identity primary key,
  section_id integer not null references core.survey_preparation_section (id) on delete cascade,
  code varchar(100),
  category varchar(2),
  description text,
  guidance text,
  remarks text,
  created_at timestamptz default current_timestamp,
  updated_at timestamptz default current_timestamp,
  is_active boolean default true
);

create table core.survey_documentation (
  id integer generated always as identity primary key,
  survey_catalog_id integer not null references core.survey_audit_catalog (id) on delete cascade,
  code varchar(100),
  description text,
  guidance text,
  remarks text,
  file_path varchar(255),
  is_mandatory boolean default true,
  created_at timestamptz default current_timestamp,
  updated_at timestamptz default current_timestamp,
  is_active boolean default true
);

create table core.notation_group (
  id integer generated always as identity primary key,
  group_code varchar(50) not null unique,
  group_name varchar(200) not null,
  description text,
  display_order int not null default 1,
  separator_before varchar(3) default '.',
  separator_within varchar(3) default ',',
  min_notations int not null default 0,
  max_notations int,
  is_mandatory boolean generated always as (min_notations >= 1) stored,
  allows_multiple boolean generated always as (max_notations is null or max_notations > 1) stored,
  is_prefix boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz default current_timestamp
);

create table core.notation_group_rendering (
  id integer generated always as identity primary key,
  group_id int not null references core.notation_group (id),
  separator_before varchar(20),
  separator_within varchar(10),
  prefix varchar(20),
  suffix varchar(20),
  display_order int not null,
  is_active boolean not null default true,
  constraint uq_notation_group_render unique (group_id)
);

create table core.class_notation (
  id integer generated always as identity primary key,
  group_id integer not null references core.notation_group (id),
  notation_code varchar(100) not null,
  notation_symbol varchar(200),
  notation_name varchar(300) not null,
  description text,
  is_parameterized boolean not null default false,
  parameter_template varchar(200),
  applicable_rules varchar(500),
  rule_reference varchar(200),
  rule_edition date,
  requires_design_review boolean not null default false,
  requires_assignment_survey boolean not null default true,
  supports_construction_mark boolean not null default false,
  effective_from date,
  superseded_date date,
  superseded_by integer references core.class_notation (id),
  is_active boolean not null default true,
  display_order integer not null default 0,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint uq_class_notation_code unique (notation_code)
);

create table core.class_notation_parameter (
  id integer generated always as identity primary key,
  notation_id integer not null references core.class_notation (id) on delete cascade,
  param_key varchar(60) not null,
  label varchar(120) not null,
  data_type core.data_type_enum not null default 'text',
  unit varchar(30),
  allowed_values text[],
  min_value numeric,
  max_value numeric,
  regex_pattern varchar(200),
  is_required boolean not null default true,
  default_value text,
  display_order int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint uq_class_notation_param unique (notation_id, param_key),
  constraint chk_class_notation_param_range check (min_value is null or max_value is null or max_value >= min_value)
);

create table core.class_notation_ship_type (
  notation_id integer not null references core.class_notation (id) on delete cascade,
  vessel_type_code varchar(2) not null references core.vessel_type_mms (code),
  constraint class_notation_ship_type_pk primary key (notation_id, vessel_type_code)
);

create table core.class_notation_survey_requirement (
  id integer generated always as identity primary key,
  notation_id integer not null references core.class_notation (id) on delete cascade,
  survey_catalog_id integer not null references core.survey_audit_catalog (id),
  is_prerequisite_for_assignment boolean not null default false,
  period_months int,
  remarks text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint uq_class_notation_survey_req unique (notation_id, survey_catalog_id),
  constraint chk_class_notation_survey_period check (period_months is null or period_months > 0)
);

create table core.notation_status_reason (
  code varchar(40) primary key,
  applies_to text not null,
  label varchar(160) not null,
  description text,
  is_active boolean not null default true,
  display_order int not null default 0,
  constraint chk_notation_status_reason_applies check (
    applies_to in ('suspend', 'withdraw', 'reinstate', 'cancel', 'amend', 'supersede')
  )
);

create table core.notation_compatibility (
  id integer generated always as identity primary key,
  notation_id integer not null references core.class_notation (id),
  related_notation_id integer not null references core.class_notation (id),
  compatibility_type core.compatibility_type_enum not null,
  description text,
  is_active boolean not null default true,
  created_at timestamptz default current_timestamp,
  updated_at timestamptz default current_timestamp,
  constraint uq_notation_compat unique (notation_id, related_notation_id, compatibility_type),
  constraint chk_no_self_prereq check (notation_id != related_notation_id)
);


-- Wave 2: Foreign-key B-tree indexes for core catalogue tables
create index certificate_template_cert_code_ix on core.certificate_template (cert_code);
create index certificate_template_validity_type_ix on core.certificate_template (validity_type);
create index certificate_template_category_ix on core.certificate_template (category);
create index certificate_template_internal_cat_ix on core.certificate_template (internal_category);
create index survey_audit_catalog_cert_type_ix on core.survey_audit_catalog (certificate_type_code);
create index survey_audit_catalog_type_ix on core.survey_audit_catalog (survey_audit_type_code);

create index checklist_template_catalog_id_ix on core.checklist_template (survey_catalog_id);
create index checklist_template_workflow_type_ix on core.checklist_template (workflow_type_code);
create index report_doc_req_workflow_ix on core.report_document_requirement (workflow_type_code);
create index report_doc_req_vessel_type_ix on core.report_document_requirement (vessel_type_mms);
create index report_doc_req_survey_type_ix on core.report_document_requirement (survey_audit_type_code);
alter table core.breakdown_template_node
  add constraint breakdown_template_node_notation_fk
  foreign key (class_notation_id) references core.class_notation (id) on delete set null;

create index breakdown_template_parent_ix on core.breakdown_template (parent_template_id);
create index breakdown_template_ship_type_vt_ix on core.breakdown_template_ship_type (vessel_type_mms);
create index breakdown_template_node_notation_ix on core.breakdown_template_node (class_notation_id);
create index breakdown_template_node_si_node_ix on core.breakdown_template_node_survey_item (template_node_id);
create index breakdown_template_node_si_cat_ix on core.breakdown_template_node_survey_item (survey_catalog_id);
create index breakdown_template_node_template_ix on core.breakdown_template_node (template_id);
create index breakdown_template_node_parent_ix on core.breakdown_template_node (template_id, parent_node_id);
create index breakdown_template_node_part_node_ix on core.breakdown_template_node_particular (template_node_id);
create index checklist_item_section_id_ix on core.checklist_item (section_id);
create index checklist_item_space_type_ix on core.checklist_item (target_space_type) where target_space_type is not null;
create index checklist_item_equipment_type_ix on core.checklist_item (target_equipment_type) where target_equipment_type is not null;
create index checklist_item_ref_item_id_ix on core.checklist_item (referenced_item_id);
create index checklist_item_part_item_id_ix on core.checklist_item_particular (checklist_item_id);
create index survey_prep_section_catalog_id_ix on core.survey_preparation_section (survey_catalog_id);
create index survey_prep_section_id_ix on core.survey_preparation (section_id);
create index survey_doc_catalog_id_ix on core.survey_documentation (survey_catalog_id);
create index notation_group_rendering_group_ix on core.notation_group_rendering (group_id);
create index class_notation_group_ix on core.class_notation (group_id);
create index class_notation_superseded_ix on core.class_notation (superseded_by);
create index notation_compat_notation_ix on core.notation_compatibility (notation_id);
create index notation_compat_related_ix on core.notation_compatibility (related_notation_id);
create index class_notation_param_notation_ix on core.class_notation_parameter (notation_id);
create index class_notation_ship_type_vt_ix on core.class_notation_ship_type (vessel_type_code);
create index class_notation_survey_req_notation_ix on core.class_notation_survey_requirement (notation_id);
create index class_notation_survey_req_catalog_ix on core.class_notation_survey_requirement (survey_catalog_id);

-- Wave 2 (H-13): Tier-1 audit capture on regulated core catalogue tables
create trigger flag_audit_capture
  after insert or update or delete on core.flag
  for each row execute function private.audit_capture();
create trigger survey_audit_catalog_audit_capture
  after insert or update or delete on core.survey_audit_catalog
  for each row execute function private.audit_capture();
create trigger class_notation_stamp
  before insert or update on core.class_notation
  for each row execute function private.stamp();
create trigger class_notation_audit_capture
  after insert or update or delete on core.class_notation
  for each row execute function private.audit_capture();
create trigger class_notation_param_audit_capture
  after insert or update or delete on core.class_notation_parameter
  for each row execute function private.audit_capture();
create trigger class_notation_ship_type_audit_capture
  after insert or update or delete on core.class_notation_ship_type
  for each row execute function private.audit_capture();
create trigger class_notation_survey_req_audit_capture
  after insert or update or delete on core.class_notation_survey_requirement
  for each row execute function private.audit_capture();
create trigger notation_compat_audit_capture
  after insert or update or delete on core.notation_compatibility
  for each row execute function private.audit_capture();
create trigger notation_group_rendering_audit_capture
  after insert or update or delete on core.notation_group_rendering
  for each row execute function private.audit_capture();
create trigger notation_group_audit_capture
  after insert or update or delete on core.notation_group
  for each row execute function private.audit_capture();
create trigger notation_status_reason_audit_capture
  after insert or update or delete on core.notation_status_reason
  for each row execute function private.audit_capture();
create trigger breakdown_template_stamp
  before insert or update on core.breakdown_template
  for each row execute function private.stamp();
create trigger breakdown_template_immutable
  before update or delete on core.breakdown_template
  for each row execute function private.breakdown_template_immutable();
create trigger breakdown_template_audit_capture
  after insert or update or delete on core.breakdown_template
  for each row execute function private.audit_capture();
create trigger breakdown_template_ship_type_audit_capture
  after insert or update or delete on core.breakdown_template_ship_type
  for each row execute function private.audit_capture();
create trigger breakdown_template_node_tree_check
  before insert or update on core.breakdown_template_node
  for each row execute function private.breakdown_template_node_tree_check();
create trigger breakdown_template_node_audit_capture
  after insert or update or delete on core.breakdown_template_node
  for each row execute function private.audit_capture();
create trigger breakdown_template_node_part_audit_capture
  after insert or update or delete on core.breakdown_template_node_particular
  for each row execute function private.audit_capture();
create trigger breakdown_template_node_si_audit_capture
  after insert or update or delete on core.breakdown_template_node_survey_item
  for each row execute function private.audit_capture();

-- Wave 2 (H-12): Enable RLS and read policies on all 37 core catalogue tables
alter table core.administration_type enable row level security;
alter table core.class_status enable row level security;
alter table core.ship_status enable row level security;
alter table core.certificate_status enable row level security;
alter table core.certificate_validity_type enable row level security;
alter table core.certificate_category enable row level security;
alter table core.certificate_internal_category enable row level security;
alter table core.certificate_action enable row level security;
alter table core.survey_audit_status enable row level security;
alter table core.finding_type enable row level security;
alter table core.finding_status enable row level security;
alter table core.classification_society enable row level security;
alter table core.vessel_type_iacs enable row level security;
alter table core.vessel_type_mms enable row level security;
alter table core.certificate_type enable row level security;
alter table core.survey_audit_type enable row level security;
alter table core.flag enable row level security;
alter table core.certificate_template enable row level security;
alter table core.survey_audit_catalog enable row level security;
alter table core.checklist_template enable row level security;
alter table core.checklist_result enable row level security;
alter table core.breakdown_node_kind enable row level security;
alter table core.space_type enable row level security;
alter table core.equipment_type enable row level security;
alter table core.breakdown_change_reason enable row level security;
alter table core.breakdown_template enable row level security;
alter table core.breakdown_template_ship_type enable row level security;
alter table core.breakdown_template_node_survey_item enable row level security;
alter table core.breakdown_template_node enable row level security;
alter table core.breakdown_template_node_particular enable row level security;
alter table core.checklist_section enable row level security;
alter table core.checklist_item enable row level security;
alter table core.checklist_template_version enable row level security;
alter table core.checklist_item_particular enable row level security;
alter table core.checklist_section_condition enable row level security;
alter table core.checklist_section_include enable row level security;
alter table core.checklist_item_condition enable row level security;
alter table core.survey_preparation_section enable row level security;
alter table core.survey_preparation enable row level security;
alter table core.survey_documentation enable row level security;
alter table core.notation_group enable row level security;
alter table core.notation_group_rendering enable row level security;
alter table core.class_notation enable row level security;
alter table core.notation_compatibility enable row level security;
alter table core.class_notation_parameter enable row level security;
alter table core.class_notation_ship_type enable row level security;
alter table core.class_notation_survey_requirement enable row level security;
alter table core.notation_status_reason enable row level security;
alter table core.report_workflow_type enable row level security;
alter table core.report_document_requirement enable row level security;
alter table core.report_amendment_reason enable row level security;

create policy administration_type_read on core.administration_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy class_status_read on core.class_status
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy ship_status_read on core.ship_status
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy certificate_status_read on core.certificate_status
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy certificate_validity_type_read on core.certificate_validity_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy certificate_category_read on core.certificate_category
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy certificate_internal_category_read on core.certificate_internal_category
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy certificate_action_read on core.certificate_action
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy survey_audit_status_read on core.survey_audit_status
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy finding_type_read on core.finding_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy finding_status_read on core.finding_status
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy classification_society_read on core.classification_society
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy vessel_type_iacs_read on core.vessel_type_iacs
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy vessel_type_mms_read on core.vessel_type_mms
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy certificate_type_read on core.certificate_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy survey_audit_type_read on core.survey_audit_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy flag_read on core.flag
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy certificate_template_read on core.certificate_template
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy survey_audit_catalog_read on core.survey_audit_catalog
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_template_read on core.checklist_template
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_result_read on core.checklist_result
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy breakdown_node_kind_read on core.breakdown_node_kind
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy space_type_read on core.space_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy equipment_type_read on core.equipment_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy breakdown_change_reason_read on core.breakdown_change_reason
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy breakdown_template_read on core.breakdown_template
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy breakdown_template_ship_type_read on core.breakdown_template_ship_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy breakdown_template_node_survey_item_read on core.breakdown_template_node_survey_item
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy breakdown_template_node_read on core.breakdown_template_node
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy breakdown_template_node_particular_read on core.breakdown_template_node_particular
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_section_read on core.checklist_section
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_item_read on core.checklist_item
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_item_particular_read on core.checklist_item_particular
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_template_version_read on core.checklist_template_version
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_section_condition_read on core.checklist_section_condition
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_section_include_read on core.checklist_section_include
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_item_condition_read on core.checklist_item_condition
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy survey_preparation_section_read on core.survey_preparation_section
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy survey_preparation_read on core.survey_preparation
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy survey_documentation_read on core.survey_documentation
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy notation_group_read on core.notation_group
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy notation_group_rendering_read on core.notation_group_rendering
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy class_notation_read on core.class_notation
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy notation_compatibility_read on core.notation_compatibility
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy class_notation_parameter_read on core.class_notation_parameter
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy class_notation_ship_type_read on core.class_notation_ship_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy class_notation_survey_requirement_read on core.class_notation_survey_requirement
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy notation_status_reason_read on core.notation_status_reason
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

grant select on
  core.administration_type,
  core.class_status,
  core.ship_status,
  core.certificate_status,
  core.certificate_validity_type,
  core.certificate_category,
  core.certificate_internal_category,
  core.certificate_action,
  core.survey_audit_status,
  core.finding_type,
  core.finding_status,
  core.classification_society,
  core.vessel_type_iacs,
  core.vessel_type_mms,
  core.certificate_type,
  core.survey_audit_type,
  core.flag,
  core.certificate_template,
  core.survey_audit_catalog,
  core.checklist_template,
  core.checklist_result,
  core.breakdown_node_kind,
  core.space_type,
  core.equipment_type,
  core.breakdown_change_reason,
  core.breakdown_template,
  core.breakdown_template_ship_type,
  core.breakdown_template_node_survey_item,
  core.breakdown_template_node,
  core.breakdown_template_node_particular,
  core.checklist_section,
  core.checklist_item,
  core.checklist_template_version,
  core.checklist_item_particular,
  core.checklist_section_condition,
  core.checklist_section_include,
  core.checklist_item_condition,
  core.survey_preparation_section,
  core.survey_preparation,
  core.survey_documentation,
  core.notation_group,
  core.notation_group_rendering,
  core.class_notation,
  core.class_notation_parameter,
  core.class_notation_ship_type,
  core.class_notation_survey_requirement,
  core.notation_compatibility,
  core.notation_status_reason
to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create policy report_workflow_type_read on core.report_workflow_type
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy report_document_requirement_read on core.report_document_requirement
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy report_amendment_reason_read on core.report_amendment_reason
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create trigger report_workflow_type_audit_capture
  after insert or update or delete on core.report_workflow_type
  for each row execute function private.audit_capture();

create trigger report_document_requirement_audit_capture
  after insert or update or delete on core.report_document_requirement
  for each row execute function private.audit_capture();

create trigger report_amendment_reason_audit_capture
  after insert or update or delete on core.report_amendment_reason
  for each row execute function private.audit_capture();

create trigger checklist_template_audit_capture
  after insert or update or delete on core.checklist_template
  for each row execute function private.audit_capture();

create trigger checklist_result_audit_capture
  after insert or update or delete on core.checklist_result
  for each row execute function private.audit_capture();

create trigger checklist_template_version_audit_capture
  after insert or update or delete on core.checklist_template_version
  for each row execute function private.audit_capture();

create trigger checklist_section_audit_capture
  after insert or update or delete on core.checklist_section
  for each row execute function private.audit_capture();

create trigger checklist_item_audit_capture
  after insert or update or delete on core.checklist_item
  for each row execute function private.audit_capture();

create trigger checklist_item_particular_audit_capture
  after insert or update or delete on core.checklist_item_particular
  for each row execute function private.audit_capture();

create trigger checklist_section_condition_audit_capture
  after insert or update or delete on core.checklist_section_condition
  for each row execute function private.audit_capture();

create trigger checklist_section_include_audit_capture
  after insert or update or delete on core.checklist_section_include
  for each row execute function private.audit_capture();

create trigger checklist_item_condition_audit_capture
  after insert or update or delete on core.checklist_item_condition
  for each row execute function private.audit_capture();

create trigger checklist_section_immutable_tr
  before insert or update or delete on core.checklist_section
  for each row execute function private.assert_template_version_draft();

create trigger checklist_item_immutable_tr
  before insert or update or delete on core.checklist_item
  for each row execute function private.assert_template_version_draft();

create trigger checklist_item_particular_immutable_tr
  before insert or update or delete on core.checklist_item_particular
  for each row execute function private.assert_template_version_draft();

create trigger checklist_section_condition_immutable_tr
  before insert or update or delete on core.checklist_section_condition
  for each row execute function private.assert_template_version_draft();

create trigger checklist_section_include_immutable_tr
  before insert or update or delete on core.checklist_section_include
  for each row execute function private.assert_template_version_draft();

create trigger checklist_item_condition_immutable_tr
  before insert or update or delete on core.checklist_item_condition
  for each row execute function private.assert_template_version_draft();

grant select on
  core.report_workflow_type,
  core.report_document_requirement,
  core.report_amendment_reason
to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- =============================================================================
-- ADR-0041: Flag Delegation 3-Grid Authorization Matrix
-- =============================================================================
-- Clean native schema:
--   - Reference catalogs: core.certificate_document_outcome, core.maritime_convention,
--     core.plan_approval_type (linked to core.certificate_type)
--   - Background IMO ratification guardrails: core.flag_convention_applicability
--   - Flag Agreement header (single four-eyes approval per revision):
--     core.ro_delegation_instrument
--   - 3 Authorization Matrices per Flag Agreement:
--       1. core.flag_cert_matrix   (-> core.certificate_type)
--       2. core.flag_survey_matrix (-> core.survey_audit_catalog)
--       3. core.flag_plan_matrix   (-> core.plan_approval_type)
-- Individual personnel delegation remains strictly in qual.flag_authorization.

create table core.certificate_document_outcome (
  code text primary key,
  name text not null,
  description text not null,
  is_statutory_certificate boolean not null default false,
  creates_vessel_certificate boolean not null default false,
  is_active boolean not null default true
);

create table core.plan_approval_type (
  code text primary key,
  name text not null,
  category text not null check (category in ('stability', 'fire_safety', 'lsa', 'pollution', 'security', 'cargo', 'structural', 'energy_efficiency', 'cyber_resilience', 'other')),
  certificate_type_code varchar(10) references core.certificate_type (code) on delete restrict,
  convention_code text references core.maritime_convention (code) on delete restrict,
  flag_code varchar(3) references core.flag (code) on delete restrict,
  description text,
  is_active boolean not null default true
);
create index plan_approval_type_cert_ix on core.plan_approval_type (certificate_type_code);
create index plan_approval_type_flag_ix on core.plan_approval_type (flag_code) where flag_code is not null;

create table core.flag_convention_applicability (
  id uuid not null default uuidv7() primary key,
  flag_code varchar(3) not null references core.flag (code) on delete restrict,
  convention_code text not null references core.maritime_convention (code) on delete restrict,
  party_status text not null check (party_status in ('party', 'non_party', 'territorial_extension', 'denounced', 'unknown')),
  entry_into_force_date date,
  effective_period tstzrange not null,
  domestic_legislation_ref text,
  notes text,
  source_document_id uuid references core.document (id) on delete set null,
  status text not null default 'draft' check (status in ('draft', 'pending_review', 'active', 'suspended', 'superseded')),
  version_no integer not null default 1 check (version_no >= 1),
  supersedes_id uuid references core.flag_convention_applicability (id) on delete set null,
  created_by uuid,
  created_at timestamptz not null default now(),
  submitted_by uuid,
  submitted_at timestamptz,
  approved_by uuid,
  approved_at timestamptz,
  updated_by uuid,
  updated_at timestamptz not null default now(),
  constraint flag_conv_app_period_ck check (not isempty(effective_period)),
  constraint flag_conv_app_four_eyes_ck check (
    status <> 'active'
    or (
      approved_by is not null
      and approved_at is not null
      and (submitted_by is null or approved_by <> submitted_by)
      and (created_by is null or approved_by <> created_by)
    )
  )
);
create index flag_conv_app_flag_conv_ix on core.flag_convention_applicability (flag_code, convention_code, status);
create index flag_conv_app_period_gist on core.flag_convention_applicability using gist (effective_period);

create table core.ro_delegation_instrument (
  id uuid not null default uuidv7() primary key,
  flag_code varchar(3) not null references core.flag (code) on delete restrict,
  instrument_type text not null check (instrument_type in ('ro_agreement', 'addendum', 'circular', 'authorization_letter', 'suspension_notice')),
  reference_no text not null,
  title text not null,
  signed_date date,
  effective_period tstzrange not null,
  contact_name text,
  contact_email text,
  contact_phone text,
  source_document_id uuid references core.document (id) on delete set null,
  status text not null default 'draft' check (status in ('draft', 'pending_review', 'active', 'suspended', 'superseded')),
  suspension_reason text,
  suspended_at timestamptz,
  suspended_by uuid,
  version_no integer not null default 1 check (version_no >= 1),
  supersedes_id uuid references core.ro_delegation_instrument (id) on delete set null,
  created_by uuid,
  created_at timestamptz not null default now(),
  submitted_by uuid,
  submitted_at timestamptz,
  approved_by uuid,
  approved_at timestamptz,
  updated_by uuid,
  updated_at timestamptz not null default now(),
  constraint ro_delegation_instrument_period_ck check (not isempty(effective_period)),
  constraint ro_delegation_instrument_four_eyes_ck check (
    status <> 'active'
    or (
      approved_by is not null
      and approved_at is not null
      and (submitted_by is null or approved_by <> submitted_by)
      and (created_by is null or approved_by <> created_by)
    )
  )
);
create index ro_delegation_instrument_flag_status_ix on core.ro_delegation_instrument (flag_code, status);
create index ro_delegation_instrument_period_gist on core.ro_delegation_instrument using gist (effective_period);

create table core.flag_cert_matrix (
  id uuid not null default uuidv7() primary key,
  instrument_id uuid not null references core.ro_delegation_instrument (id) on delete cascade,
  flag_code varchar(3) not null references core.flag (code) on delete restrict,
  cert_code varchar(10) not null references core.certificate_type (code) on delete restrict,
  convention_code text references core.maritime_convention (code) on delete restrict,
  document_outcome_code text not null default 'CONVENTION_CERT' references core.certificate_document_outcome (code) on delete restrict,
  full_term_auth text not null default 'none' check (full_term_auth in ('full', 'case_by_case', 'admin_only', 'none')),
  short_term_auth text not null default 'none' check (short_term_auth in ('full', 'case_by_case', 'admin_only', 'none')),
  conditional_auth text not null default 'none' check (conditional_auth in ('full', 'case_by_case', 'admin_only', 'none')),
  endorse_auth text not null default 'none' check (endorse_auth in ('full', 'case_by_case', 'admin_only', 'none')),
  extend_auth text not null default 'none' check (extend_auth in ('full', 'case_by_case', 'admin_only', 'none')),
  exemption_auth text not null default 'none' check (exemption_auth in ('full', 'case_by_case', 'admin_only', 'none')),
  template_code varchar(10) references core.certificate_template (code) on delete set null,
  max_validity_months integer check (max_validity_months is null or max_validity_months > 0),
  ship_type_iacs varchar(2) references core.vessel_type_iacs (code) on delete restrict,
  min_gt numeric(12, 2),
  max_gt numeric(12, 2),
  notes text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  constraint flag_cert_matrix_uk unique (instrument_id, cert_code),
  constraint flag_cert_matrix_gt_ck check (min_gt is null or max_gt is null or min_gt <= max_gt)
);
create index flag_cert_matrix_flag_cert_ix on core.flag_cert_matrix (flag_code, cert_code);

create table core.flag_survey_matrix (
  id uuid not null default uuidv7() primary key,
  instrument_id uuid not null references core.ro_delegation_instrument (id) on delete cascade,
  flag_code varchar(3) not null references core.flag (code) on delete restrict,
  survey_catalog_id integer not null references core.survey_audit_catalog (id) on delete restrict,
  auth_level text not null default 'none' check (auth_level in ('full', 'case_by_case', 'none')),
  notes text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  constraint flag_survey_matrix_uk unique (instrument_id, survey_catalog_id)
);
create index flag_survey_matrix_flag_cat_ix on core.flag_survey_matrix (flag_code, survey_catalog_id);

create table core.flag_plan_matrix (
  id uuid not null default uuidv7() primary key,
  instrument_id uuid not null references core.ro_delegation_instrument (id) on delete cascade,
  flag_code varchar(3) not null references core.flag (code) on delete restrict,
  plan_type_code text not null references core.plan_approval_type (code) on delete restrict,
  auth_level text not null default 'none' check (auth_level in ('full_approval', 'review_and_recommend', 'case_by_case', 'none')),
  notes text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  constraint flag_plan_matrix_uk unique (instrument_id, plan_type_code)
);
create index flag_plan_matrix_flag_plan_ix on core.flag_plan_matrix (flag_code, plan_type_code);

create trigger flag_conv_app_audit_capture
  after insert or update or delete on core.flag_convention_applicability
  for each row execute function private.audit_capture();
create trigger ro_delegation_instrument_audit_capture
  after insert or update or delete on core.ro_delegation_instrument
  for each row execute function private.audit_capture();
create trigger flag_cert_matrix_audit_capture
  after insert or update or delete on core.flag_cert_matrix
  for each row execute function private.audit_capture();
create trigger flag_survey_matrix_audit_capture
  after insert or update or delete on core.flag_survey_matrix
  for each row execute function private.audit_capture();
create trigger flag_plan_matrix_audit_capture
  after insert or update or delete on core.flag_plan_matrix
  for each row execute function private.audit_capture();

alter table core.certificate_document_outcome enable row level security;
alter table core.maritime_convention enable row level security;
alter table core.plan_approval_type enable row level security;
alter table core.flag_convention_applicability enable row level security;
alter table core.ro_delegation_instrument enable row level security;
alter table core.flag_cert_matrix enable row level security;
alter table core.flag_survey_matrix enable row level security;
alter table core.flag_plan_matrix enable row level security;

create policy certificate_document_outcome_read on core.certificate_document_outcome
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy maritime_convention_read on core.maritime_convention
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy plan_approval_type_read on core.plan_approval_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy flag_conv_app_read on core.flag_convention_applicability
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy ro_delegation_instrument_read on core.ro_delegation_instrument
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy flag_cert_matrix_read on core.flag_cert_matrix
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy flag_survey_matrix_read on core.flag_survey_matrix
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy flag_plan_matrix_read on core.flag_plan_matrix
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

grant select on
  core.certificate_document_outcome,
  core.maritime_convention,
  core.plan_approval_type
to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on
  core.flag_convention_applicability,
  core.ro_delegation_instrument,
  core.flag_cert_matrix,
  core.flag_survey_matrix,
  core.flag_plan_matrix
to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- =============================================================================
-- ADR-0043: Retroactive Requirements Catalog
-- Central rule catalog, DNF applicability conditions, and affected certificates.
-- =============================================================================

create table core.retroactive_requirement (
  id uuid not null default uuidv7(),
  code varchar(60) not null,
  title varchar(250) not null,
  description text not null,
  verification_guidance text,
  source_authority text not null,
  requirement_category text not null,
  convention_code text references core.maritime_convention (code) on delete restrict,
  flag_code varchar(3) references core.flag (code) on delete restrict,
  regulatory_reference text not null,
  effective_date date not null,
  due_rule_type text not null,
  due_survey_catalog_id integer references core.survey_audit_catalog (id) on delete restrict,
  fixed_due_date date,
  not_later_than_date date,
  requires_plan_approval boolean not null default false,
  plan_approval_type_code text references core.plan_approval_type (code) on delete restrict,
  status text not null default 'draft',
  supersedes_id uuid references core.retroactive_requirement (id) on delete set null,
  approved_by uuid,
  approved_at timestamptz,
  approval_reason text,
  published_at timestamptz,
  withdrawn_by uuid,
  withdrawn_at timestamptz,
  withdrawal_reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint retroactive_requirement_pk primary key (id),
  constraint retroactive_requirement_code_uk unique (code),
  constraint retroactive_requirement_source_ck check (
    source_authority in ('imo', 'iacs', 'flag', 'class_rule')
  ),
  constraint retroactive_requirement_category_ck check (
    requirement_category in ('statutory', 'class')
  ),
  constraint retroactive_requirement_due_rule_ck check (
    due_rule_type in (
      'fixed_date',
      'first_survey_on_or_after',
      'first_survey_any_on_or_after',
      'first_intermediate_or_renewal_on_or_after',
      'next_drydock_on_or_after',
      'immediate'
    )
  ),
  constraint retroactive_requirement_due_rule_fields_ck check (
    (due_rule_type = 'fixed_date' and fixed_due_date is not null)
    or (due_rule_type = 'first_survey_on_or_after' and due_survey_catalog_id is not null)
    or due_rule_type in (
      'first_survey_any_on_or_after',
      'first_intermediate_or_renewal_on_or_after',
      'next_drydock_on_or_after',
      'immediate'
    )
  ),
  constraint retroactive_requirement_status_ck check (
    status in ('draft', 'published', 'superseded', 'withdrawn')
  ),
  constraint retroactive_requirement_four_eyes_ck check (
    approved_by is null or created_by is null or approved_by <> created_by
  )
);
create index retroactive_requirement_status_ix on core.retroactive_requirement (status);
create index retroactive_requirement_effective_ix on core.retroactive_requirement (effective_date);
create index retroactive_requirement_flag_ix on core.retroactive_requirement (flag_code) where (flag_code is not null);

create table core.retroactive_requirement_condition (
  id integer generated always as identity primary key,
  retroactive_requirement_id uuid not null references core.retroactive_requirement (id) on delete cascade,
  condition_type varchar(40) not null,
  condition_operator varchar(10) not null default 'eq',
  condition_value text not null,
  condition_group integer not null default 1,
  created_at timestamptz not null default current_timestamp,
  constraint retroactive_req_cond_type_ck check (
    condition_type in (
      'vessel_type_iacs',
      'vessel_type_mms',
      'flag_code',
      'gt_gte',
      'gt_lt',
      'dwt_gte',
      'dwt_lt',
      'length_gte',
      'length_lt',
      'length_oa_gte',
      'length_oa_lt',
      'keel_laid_on_or_after',
      'keel_laid_before',
      'contract_date_on_or_after',
      'contract_date_before',
      'build_date_on_or_after',
      'build_date_before',
      'ship_age_gte',
      'ship_age_lt',
      'certificate_code',
      'notation_code',
      'space_type',
      'equipment_type',
      'is_international_voyage',
      'is_commercial',
      'is_inland_waterway',
      'max_passengers_gt',
      'max_passengers_lte',
      'certified_persons_gt',
      'has_ballast_water_tanks',
      'is_self_propelled',
      'propulsion_power_kw_gt'
    )
  ),
  constraint retroactive_req_cond_op_ck check (
    condition_operator in ('eq', 'neq', 'in', 'not_in')
  ),
  constraint retroactive_req_cond_group_ck check (condition_group >= 1)
);
create index retroactive_req_cond_req_ix on core.retroactive_requirement_condition (retroactive_requirement_id);

create table core.retroactive_requirement_certificate (
  retroactive_requirement_id uuid not null references core.retroactive_requirement (id) on delete cascade,
  certificate_type_code varchar(10) not null references core.certificate_type (code) on delete restrict,
  created_at timestamptz not null default now(),
  constraint retroactive_req_cert_pk primary key (retroactive_requirement_id, certificate_type_code)
);

alter table core.retroactive_requirement enable row level security;
alter table core.retroactive_requirement_condition enable row level security;
alter table core.retroactive_requirement_certificate enable row level security;

create policy retroactive_req_staff_read on core.retroactive_requirement
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy retroactive_req_ext_read on core.retroactive_requirement
  for select to ext_user
  using (status in ('published', 'superseded'));

create policy retroactive_req_cond_staff_read on core.retroactive_requirement_condition
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy retroactive_req_cert_read on core.retroactive_requirement_certificate
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

grant select on core.retroactive_requirement, core.retroactive_requirement_certificate to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on core.retroactive_requirement_condition to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

alter table core.certificate_template
  add constraint certificate_template_doc_outcome_fk
  foreign key (document_outcome_code) references core.certificate_document_outcome (code);

create trigger certificate_template_stamp
  before insert or update on core.certificate_template
  for each row execute function private.stamp();

create trigger certificate_template_audit_capture
  after insert or update or delete on core.certificate_template
  for each row execute function private.audit_capture();

alter table core.certificate_template enable row level security;

create policy certificate_template_staff_read on core.certificate_template
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

-- ---------------------------------------------------------------------------
-- ADR-0046: Declarative certificate applicability conditions (DNF groups)
-- Mirrors core.retroactive_requirement_condition (ADR-0043).
-- ---------------------------------------------------------------------------
create table core.certificate_type_applicability_condition (
  id integer generated always as identity primary key,
  certificate_type_code varchar(10) not null references core.certificate_type (code) on delete cascade,
  condition_type varchar(40) not null,
  condition_operator varchar(10) not null default 'eq',
  condition_value text not null,
  condition_group integer not null default 1,
  clause_reference varchar(120),
  created_at timestamptz not null default current_timestamp,
  constraint cert_type_app_cond_type_ck check (
    condition_type in (
      'vessel_type_iacs',
      'vessel_type_mms',
      'flag_code',
      'gt_gte',
      'gt_lt',
      'dwt_gte',
      'dwt_lt',
      'length_gte',
      'length_lt',
      'length_oa_gte',
      'length_oa_lt',
      'keel_laid_on_or_after',
      'keel_laid_before',
      'contract_date_on_or_after',
      'contract_date_before',
      'build_date_on_or_after',
      'build_date_before',
      'ship_age_gte',
      'ship_age_lt',
      'certificate_code',
      'notation_code',
      'space_type',
      'equipment_type',
      'is_international_voyage',
      'is_commercial',
      'is_inland_waterway',
      'max_passengers_gt',
      'max_passengers_lte',
      'certified_persons_gt',
      'has_ballast_water_tanks',
      'is_self_propelled',
      'propulsion_power_kw_gt'
    )
  ),
  constraint cert_type_app_cond_op_ck check (
    condition_operator in ('eq', 'neq', 'in', 'not_in')
  ),
  constraint cert_type_app_cond_group_ck check (condition_group >= 1)
);
create index cert_type_app_cond_cert_ix
  on core.certificate_type_applicability_condition (certificate_type_code, condition_group);

alter table core.certificate_type_applicability_condition enable row level security;

create policy cert_type_app_cond_read on core.certificate_type_applicability_condition
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

grant select on core.certificate_type_applicability_condition to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- =============================================================================
-- Additive Standing Rules for Class Admission, Transfer & Readmission (Layer 3)
-- Strictly additive overlay evaluated on top of mandatory IACS PR1A/PR1C/PR1D/PR12/PR28 baseline.
-- =============================================================================
create table core.class_admission_standing_rule (
  id uuid not null default uuidv7(),
  rule_code varchar(60) not null,
  entry_route text not null default 'any',
  statutory_route text not null default 'any',
  procedure_code varchar(20) not null,
  procedure_revision varchar(20) not null default 'Society Policy',
  clause_reference varchar(60) not null,
  kind text not null,
  blocks_stage text not null default 'interim',
  owner_department_type text not null default 'ho_toca',
  responsible_society text not null default 'gaining',
  mandatory boolean not null default true,
  survey_catalog_id integer references core.survey_audit_catalog (id) on delete set null,
  cert_code varchar(10) references core.certificate_type (code) on delete set null,
  description text not null,
  evidence_required text,
  effective_from date not null default current_date,
  effective_to date,
  is_active boolean not null default true,
  created_at timestamptz not null default current_timestamp,
  created_by uuid,
  updated_at timestamptz not null default current_timestamp,
  updated_by uuid,
  row_version int not null default 1,
  constraint class_adm_sr_pk primary key (id),
  constraint class_adm_sr_code_uk unique (rule_code),
  constraint class_adm_sr_entry_ck check (
    entry_route in ('any', 'pr1a', 'pr1a_delivery', 'pr1d', 'readmission', 'flag_change_only', 'ho_review')
  ),
  constraint class_adm_sr_stat_ck check (
    statutory_route in ('any', 'pr12', 'pr28', 'none')
  ),
  constraint class_adm_sr_kind_ck check (
    kind in ('class_survey', 'statutory_survey', 'plan_appraisal', 'document_review', 'overdue_clearance', 'condition_carryover', 'flag_notification', 'record_review')
  ),
  constraint class_adm_sr_blocks_ck check (
    blocks_stage in ('interim', 'full_term', 'statutory_certificate', 'none')
  ),
  constraint class_adm_sr_dept_ck check (
    owner_department_type in ('ho_toca', 'plan_approval_centre', 'local_office')
  ),
  constraint class_adm_sr_resp_ck check (
    responsible_society in ('gaining', 'losing', 'flag', 'owner')
  ),
  constraint class_adm_sr_eff_ck check (
    effective_to is null or effective_from <= effective_to
  )
);
create index class_adm_sr_active_ix
  on core.class_admission_standing_rule (is_active, entry_route, statutory_route);

alter table core.class_admission_standing_rule enable row level security;

create policy class_adm_sr_read on core.class_admission_standing_rule
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_sysadmin
  using (true);

grant select on core.class_admission_standing_rule to
  int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_sysadmin;

-- Ship-level applicability conditions for Layer 3 standing rules
-- (5th consumer of the unified 31-type condition engine: OR across condition_group, AND within group).
create table core.class_admission_standing_rule_condition (
  id integer generated always as identity primary key,
  standing_rule_id uuid not null references core.class_admission_standing_rule (id) on delete cascade,
  condition_type varchar(40) not null,
  condition_operator varchar(10) not null default 'eq',
  condition_value text not null,
  condition_group integer not null default 1,
  created_at timestamptz not null default current_timestamp,
  created_by uuid,
  constraint class_adm_sr_cond_type_ck check (
    condition_type in (
      'vessel_type_iacs',
      'vessel_type_mms',
      'flag_code',
      'gt_gte',
      'gt_lt',
      'dwt_gte',
      'dwt_lt',
      'length_gte',
      'length_lt',
      'length_oa_gte',
      'length_oa_lt',
      'keel_laid_on_or_after',
      'keel_laid_before',
      'contract_date_on_or_after',
      'contract_date_before',
      'build_date_on_or_after',
      'build_date_before',
      'ship_age_gte',
      'ship_age_lt',
      'certificate_code',
      'notation_code',
      'space_type',
      'equipment_type',
      'is_international_voyage',
      'is_commercial',
      'is_inland_waterway',
      'max_passengers_gt',
      'max_passengers_lte',
      'certified_persons_gt',
      'has_ballast_water_tanks',
      'is_self_propelled',
      'propulsion_power_kw_gt'
    )
  ),
  constraint class_adm_sr_cond_op_ck check (
    condition_operator in ('eq', 'neq', 'in', 'not_in')
  ),
  constraint class_adm_sr_cond_grp_ck check (condition_group > 0)
);
create index class_adm_sr_cond_rule_grp_ix
  on core.class_admission_standing_rule_condition (standing_rule_id, condition_group);

alter table core.class_admission_standing_rule_condition enable row level security;

create policy class_adm_sr_cond_read on core.class_admission_standing_rule_condition
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_sysadmin
  using (true);

grant select on core.class_admission_standing_rule_condition to
  int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_sysadmin;
