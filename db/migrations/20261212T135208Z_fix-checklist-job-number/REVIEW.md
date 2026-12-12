# Migration review: 20261212T135208Z_fix-checklist-job-number

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: CREATE OR REPLACE FUNCTION — ADR-0040 — Replaces `private.report_build_snapshot` and `api.job_checklist_previous_particulars` in place to derive job identifiers from `survey.survey_request.request_no` / `left(job.id::text, 8)` instead of non-existent `survey.job.job_number`.

## Rollback / Forward-fix Strategy

Forward-fix: replace the function bodies in a follow-up migration. No table or column data is modified or dropped.
