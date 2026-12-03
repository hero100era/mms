-- Re-apply execute grants on recreated functions whose return types changed
-- while preserving parameter signatures (pgschema drop + create omits grants).
grant execute on function private.claim_quarantine_scan(uuid) to int_sysadmin, worker;

grant execute on function api.upload_claim_for_finalize(uuid, text, uuid, text, text) to
  ext_user, int_coordinator, int_manager, int_surveyor, int_sysadmin;
