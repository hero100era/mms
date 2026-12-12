# Migration review: 20261212T114544Z_survey-job-scope-management

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: CREATE OR REPLACE FUNCTION / REVOKE — ADR-0039 — Replaces `api.job_report_survey_line_upsert` and `api.job_report_survey_line_remove` in place with `private.assert_job_scope_editable` so Survey Preparation scope management works before a report is opened while preserving draft-locking once a report exists.

## Rollback / Forward-fix Strategy

Forward-fix: revert the function definitions of `api.job_report_survey_line_upsert` and `api.job_report_survey_line_remove` to call `private.assert_report_editable`, drop `private.assert_job_scope_editable`, and revoke `int_coordinator` execute grants in a follow-up migration. No table or column data is modified or dropped.
