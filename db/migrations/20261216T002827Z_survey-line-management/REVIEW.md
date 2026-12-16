# Migration review: 20261216T002827Z_survey-line-management

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: REVOKE EXECUTE ON FUNCTION job_report_survey_line_reset(p_survey_line_id uuid) FROM PUBLIC — survey-line-management — standard least-privilege hardening immediately paired with explicit role grants for int_surveyor, int_auditor, int_coordinator, and int_manager.

## Rollback / Forward-Fix Strategy

Forward-fix only: drop `api.job_report_survey_line_reset(uuid)` and revert the two `private` function definitions in a subsequent migration if needed; no table schema or persisted row data is altered.
