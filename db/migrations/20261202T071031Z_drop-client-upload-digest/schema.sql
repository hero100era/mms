-- ===== schema: auth  (pgschema 1.14.1) =====

set local search_path = auth;

GRANT EXECUTE ON FUNCTION upload_get_state(p_upload_id uuid) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_get_state(p_upload_id uuid) FROM auth_gateway;

DROP FUNCTION IF EXISTS upload_get_state(uuid);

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
  if p_sha256 is null or octet_length(p_sha256) <> 32 then
    raise exception using errcode = '22023', message = 'invalid_digest';
  end if;
  if p_byte_size is null or p_byte_size <= 0 then
    raise exception using errcode = '22023', message = 'invalid_size';
  end if;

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
    raise exception using errcode = '42501', message = 'upload_not_found_or_invalid_state';
  end if;
end;
$$;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) FROM ext_user;

REVOKE EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) FROM int_sysadmin;

DROP FUNCTION IF EXISTS upload_mark_uploaded(uuid, bytea, bigint, text);
