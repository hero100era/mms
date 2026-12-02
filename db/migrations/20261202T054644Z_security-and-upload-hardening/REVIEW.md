# Migration review: 20261202T054644Z_security-and-upload-hardening

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed (removed UUID session-credential branch from `auth.set_password` and split out `auth.change_password`; added `auth.request_password_reset` rate limiting; excluded `throttled` probes from `auth.is_throttled` / `auth.record_attempt`; fixed `private.my_writable_org_ids()` expiry check `m.valid @> now()`; hardened `private.pre_request()` break-glass and UUID/bg validation; enforced `private.assert_authority` on fleet/org mutations and scoped `api.external_users()`; added `api.upload_*` / `auth.upload_*` / `private.upload_mark_verdict_by_path` to remove worker role from web routes; tightened `change_log_append_only` / `event_append_only` / `purge_sealed_audit_records` seal range verification and `executed_by`; capped outbox lease reclaim attempts and stripped tokens on all terminal statuses; added `[)` bounds check and `revoked_at is null` filter on `qual.staff_qualification`).
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: ALTER TABLE staff_qualification DROP CONSTRAINT staff_qualification_ex — CODE-REVIEW — Recreated immediately in the same transaction with `WHERE (revoked_at IS NULL)` exclusion predicate.

## Rollback / Forward-Fix Strategy

Forward-fix migration restoring previous function bodies, dropping newly added `api.upload_*` / `auth.upload_*` / `auth.change_password` / `private.upload_mark_verdict_by_path` functions, and reverting `staff_qualification_ex` / `staff_qualification_valid_bounds_ck` if needed.
