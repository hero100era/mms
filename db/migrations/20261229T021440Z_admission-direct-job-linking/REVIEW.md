# Migration review: 20261229T021440Z_admission-direct-job-linking

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None.

## Rollback / forward-fix strategy

Forward-fix by restoring `api.job_report_survey_line_upsert` and `api.job_report_survey_line_remove` to their previous definitions and dropping the appended read-only columns from `api.class_admission_assessments` if needed (none of the base tables are altered destructively). Backfilled `linked_survey_line_id` pointers remain valid foreign keys to `survey.survey_line(id)` with `ON DELETE SET NULL`.
