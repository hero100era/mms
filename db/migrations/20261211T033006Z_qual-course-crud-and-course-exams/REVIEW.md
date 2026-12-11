# Migration review: 20261211T033006Z_qual-course-crud-and-course-exams

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP FUNCTION api.training_course_upsert + DROP VIEW api.training_courses — ADR-0030 — Recreate view api.training_courses with module_codes column and recreate api.training_course_upsert with optional p_module_codes text[] parameter (no table data dropped).

## Rollback / Forward-fix strategy

Forward-fix: revert the view/function definitions to the prior migration via a new forward migration if needed; no table columns or stored rows are modified or deleted.
