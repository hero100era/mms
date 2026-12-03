# Migration review: 20261203T140840Z_wave4-sync

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed: syncs wave4 database hardening (`private.job_heartbeat_batch`, `private.renew_quarantine_scan_lease`, `core.upload` approved-scanner FK & trigger enforcement, `api.document_create_version` finalize lease & worker-only non-quarantine path checks, `auth.link_prepare` coordinator scope validation, `api.break_glass_register` active role guard, `api.staff_qualification_revoke` null-unit handling, and least-privilege `REVOKE EXECUTE` on `upload_mark_uploaded`).
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified clean by `npm run db:plan`).

## Destructive changes

Revokes redundant capability-role `EXECUTE` grants on `private.upload_mark_uploaded` (now gateway-only), revokes default `PUBLIC` execute on new private functions `job_heartbeat_batch` and `renew_quarantine_scan_lease`, and replaces `core.upload` check constraint `upload_verdict_ck` alongside FK `upload_scanner_fk`.

## Rollback / Forward-Fix Strategy

Forward-fix migration restoring previous function grants, constraint expression, or view/function bodies if needed.
allow-destructive: REVOKE EXECUTE ON FUNCTION upload_mark_uploaded(uuid, bytea, bigint, text) FROM ext_user, int_auditor, int_coordinator, int_manager, int_surveyor, int_sysadmin — WAVE4-HARDENING — transitions upload_mark_uploaded execution exclusively to trusted gateway/worker paths.
allow-destructive: REVOKE EXECUTE ON FUNCTION job_heartbeat_batch(uuid[], integer, text) FROM PUBLIC — WAVE4-HARDENING — removes default PUBLIC execute on new private worker helper; worker grant applied immediately.
allow-destructive: REVOKE EXECUTE ON FUNCTION renew_quarantine_scan_lease(uuid, integer) FROM PUBLIC — WAVE4-HARDENING — removes default PUBLIC execute on new private quarantine scan lease helper.
allow-destructive: ALTER TABLE upload DROP CONSTRAINT upload_verdict_ck — WAVE4-HARDENING — immediately re-added with approved-scanner FK (upload_scanner_fk) and verdict trigger enforcement; no data loss.
