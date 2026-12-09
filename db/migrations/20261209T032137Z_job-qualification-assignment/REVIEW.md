# Migration review: 20261209T032137Z_job-qualification-assignment

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (function-only migration; no table DDL).
- [x] Backfills are in `post.sql` and are idempotent (none required).
- [x] Regulated-data impact reviewed: adds `private.assert_job_assignee_eligible`, `private.user_display_name`, and `api.job_assignable_staff`, enforces job-family and active `qual.staff_qualification` checks in `api.job_assign`, `api.job_reassign_lead`, `api.job_reassign_reviewer`, and `api.job_review_submit` (ADR-0029 §3.4 / ADR-0030), and exposes `lead_user_name`/`reviewer_user_name` in `api.survey_request_detail` (returning null for `ext_user`).
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified by `npm run db:check`).

## Destructive changes

allow-destructive: DELETE FROM survey.job_participant / REVOKE EXECUTE ON FUNCTION — ADR-0029 / ADR-0030 — Existing participant-reset logic inside `api.job_assign` and `api.job_reassign_lead` plus `REVOKE EXECUTE ... FROM PUBLIC` on new `private.assert_job_assignee_eligible`, `private.user_display_name`, and `api.job_assignable_staff` functions before granting operational roles.

## Rollback / Forward-Fix Strategy

Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). To roll back, issue a forward-fix migration restoring the prior function bodies or rebuild disposable databases with `npm run testenv:reset`.
