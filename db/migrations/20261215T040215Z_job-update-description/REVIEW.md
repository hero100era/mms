# Migration review: 20261215T040215Z_job-update-description

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`. (No table/index/constraint DDL in this migration.)
- [x] Backfills are in `post.sql` and are idempotent. (No backfill required.)
- [x] Regulated-data impact reviewed. (Adds audited `api.job_update_description` RPC with role/office-scope checks, optimistic concurrency via `row_version`, 200-char bound, and `private.set_change_context`.)
- [x] `nontx.sql` statements are independent of the transactional part. (No `nontx.sql` needed.)
- [x] Round-trip plan is empty (the generator checks this).

allow-destructive: REVOKE EXECUTE ON FUNCTION api.job_update_description FROM PUBLIC — job-update-description — Explicitly revokes default PUBLIC execute privilege on the new RPC per MMS security policy (zero PUBLIC execute); no existing role privileges or schema objects are dropped.

## Summary of Changes
- Adds `api.job_update_description(p_job_id uuid, p_expected_row_version int, p_description text, p_reason text default 'Updated job description')` allowing assigned surveyors/auditors, participants, reviewers, coordinators, and managers in office scope to update `survey.job.description` (up to 200 characters) on non-cancelled/non-rejected jobs.

## Rollback / Forward-Fix Strategy
- Forward-only additive migration: adds a single `SECURITY DEFINER` RPC with no table changes.
