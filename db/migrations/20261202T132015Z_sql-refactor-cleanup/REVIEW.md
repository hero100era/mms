# Migration review: 20261202T132015Z_sql-refactor-cleanup

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed: extracts shared `private.survey_request_triage_transition` helper preserving identical validation, scope, authority, SoD, and audit event emission for `api.survey_request_accept`, `api.survey_request_request_clarification`, and `api.survey_request_reject`; delegates `private.my_offices()` to `private.my_units()`; drops unused `private.upload_get_for_finalize` and `private.upload_claim_for_finalize` (production uses `api.upload_*`).
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

Removes dead `private.upload_get_for_finalize(uuid)` and `private.upload_claim_for_finalize(uuid)` helpers (zero callers; superseded by `api.upload_get_for_finalize` and `api.upload_claim_for_finalize`).

## Rollback / Forward-Fix Strategy

Forward-fix migration restoring the previous function bodies if needed.
allow-destructive: DROP FUNCTION IF EXISTS upload_get_for_finalize(uuid) — CODE-REVIEW — dead private helper with zero callers; production uses api.upload_get_for_finalize.
allow-destructive: DROP FUNCTION IF EXISTS upload_claim_for_finalize(uuid) — CODE-REVIEW — dead private helper with zero callers; production uses api.upload_claim_for_finalize.
allow-destructive: REVOKE EXECUTE ON FUNCTION survey_request_triage_transition(uuid, text, text, text, text) FROM PUBLIC — CODE-REVIEW — removes default PUBLIC execute on new private helper; invoked only by api.survey_request_* definer wrappers.
allow-destructive: REVOKE EXECUTE ON FUNCTION upload_claim_for_finalize(uuid) FROM int_sysadmin, worker — CODE-REVIEW — cleanup before dropping the unused private helper.
allow-destructive: REVOKE EXECUTE ON FUNCTION upload_get_for_finalize(uuid) FROM int_sysadmin, worker — CODE-REVIEW — cleanup before dropping the unused private helper.
