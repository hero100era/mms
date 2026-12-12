# Migration review: 20261212T122727Z_lead-surveyor-assign-participants

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: CREATE OR REPLACE FUNCTION — ADR-0029 — Replaces `api.job_participant_set` in place to allow `int_surveyor` and `int_auditor` to assign survey participants only when they are the job's assigned lead executor (`v_job.lead_user_id = private.uid()`), while preserving reviewer-overlap and self-monitoring SoD checks.

## Rollback / Forward-fix Strategy

Forward-fix: revert `api.job_participant_set` to restrict execution to `int_coordinator`, `int_manager`, and `int_compliance`, and revoke `EXECUTE` grants from `int_surveyor` and `int_auditor` in a follow-up migration. No table or column data is modified or dropped.
