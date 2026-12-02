-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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
     and upload_state = 'abandoned';
end;
$$;

REVOKE EXECUTE ON FUNCTION quarantine_sweep_restore(p_upload_id uuid) FROM PUBLIC;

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
        -- 'finalizing' and 'pending_scan' are in flight: a slow request or a scanner
        -- outage must not have its bytes deleted underneath it. A stuck one is an
        -- alertable condition, not a silent purge.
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

GRANT EXECUTE ON FUNCTION quarantine_sweep_restore(p_upload_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION quarantine_sweep_restore(p_upload_id uuid) TO worker;

-- pgschema emits CREATE OR REPLACE without the function ACL when the return type
-- changes, so the capability grants recorded in db/src must be restated here.
GRANT EXECUTE ON FUNCTION private.quarantine_sweep_expired(interval) TO worker;
GRANT EXECUTE ON FUNCTION private.quarantine_sweep_expired(interval) TO int_sysadmin;
