-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION seal_chain_guard()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if new.from_xid > new.to_xid then
    raise exception 'seal_from_xid_after_to_xid' using errcode = '23514';
  end if;

  if new.prev_seal_hash = repeat('0', 64) then
    if exists (select 1 from audit_trail.seal) then
      raise exception 'seal_genesis_must_be_first' using errcode = '23514';
    end if;
    return new;
  end if;

  if not exists (
    select 1 from audit_trail.seal s
     where s.seal_hash = new.prev_seal_hash
       and s.to_xid = new.from_xid
  ) then
    raise exception 'seal_prev_hash_unknown_or_horizon_not_contiguous' using errcode = '23514';
  end if;

  return new;
end;
$$;

REVOKE EXECUTE ON FUNCTION seal_chain_guard() FROM PUBLIC;

-- ===== schema: audit_trail  (pgschema 1.14.1) =====

set local search_path = audit_trail;

ALTER TABLE seal
ADD CONSTRAINT seal_horizon_uk UNIQUE (from_xid, to_xid);

CREATE OR REPLACE TRIGGER seal_chain_guard
    BEFORE INSERT ON seal
    FOR EACH ROW
    EXECUTE FUNCTION private.seal_chain_guard();
