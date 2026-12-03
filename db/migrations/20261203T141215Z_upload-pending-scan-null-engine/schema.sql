-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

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
