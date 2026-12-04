# Migration review: 20261204T054417Z_sec-review-remediation

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: tightened upload path validation, upload quota serialization, document promotion EXECUTE privileges, self-coverage/self-grant & break-glass guards, and ship scope enforcement.
- [x] `nontx.sql` statements are independent of the transactional part (`CREATE INDEX CONCURRENTLY` on existing `core.upload` columns).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: REVOKE EXECUTE ON FUNCTION api.document_version_promote(uuid, text) FROM int_auditor, int_finance, int_hr — SEC-05 — align SQL EXECUTE grants with the document promotion role allowlist by revoking EXECUTE from roles already rejected inside the function body; no tables, columns, or data are dropped.

## Rollback / Forward-Fix Strategy

Pre-production security remediation migration: roll back by issuing a forward-fix migration restoring the prior function bodies/grants and dropping `core.upload_created_by_state_ix`, or by rebuilding the scratch/acceptance database from baseline.
