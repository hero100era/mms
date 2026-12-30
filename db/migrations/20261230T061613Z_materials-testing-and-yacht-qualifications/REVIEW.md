# Migration review: 20261230T061613Z_materials-testing-and-yacht-qualifications

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: ALTER TABLE activity_monitoring_record DROP CONSTRAINT activity_monitoring_kind_ck — QUAL-ME-YACHT — Strictly widening monitoring_kind CHECK constraint to add works_inspection (re-added NOT VALID then VALIDATE).
allow-destructive: ALTER TABLE matrix_column DROP CONSTRAINT matrix_column_section_ck — QUAL-ME-YACHT — Strictly widening section CHECK constraint to add materials_testing (re-added NOT VALID then VALIDATE).
allow-destructive: ALTER TABLE matrix_row DROP CONSTRAINT matrix_row_section_ck — QUAL-ME-YACHT — Strictly widening section CHECK constraint to add materials_testing (re-added NOT VALID then VALIDATE).
allow-destructive: ALTER TABLE practical_training_log DROP CONSTRAINT practical_training_log_activity_kind_ck — QUAL-ME-YACHT — Strictly widening activity_kind CHECK constraint to add works_inspection (re-added NOT VALID then VALIDATE).
allow-destructive: ALTER TABLE practical_training_log DROP CONSTRAINT practical_training_log_activity_ref_ck — QUAL-ME-YACHT — Strictly widening activity_ref CHECK constraint to allow works_inspection with activity_ref when job_id is null (re-added NOT VALID then VALIDATE).

## Rollback / forward-fix

Forward-fix only: all 5 CHECK constraint replacements are strictly backward-compatible broadenings of allowed enum values (`materials_testing`, `works_inspection`). Any future narrowing must first migrate or archive rows using those values in a forward migration.
