# Migration review: 20261209T072754Z_qual-matrix

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (all new indexes are on brand-new tables created in this migration).
- [x] Backfills are in `post.sql` and are idempotent (none required).
- [x] Regulated-data impact reviewed: adds `qual.matrix_row`, `qual.matrix_column`, `qual.matrix_cell_rule`, and `qual.staff_matrix_entry` with RLS, four-eyes constraints, IMO N/A cell applicability trigger, and `audit_trail` capture triggers; remains strictly flag-agnostic; extends `qual.practical_training_log` with optional matrix cell linkage; adds `api.staff_matrix_get`, `api.staff_matrix_save`, `api.qual_matrix_row_upsert`; updates `api.staff_competency_dossier`, `api.qual_expiry_reminder_enqueue`, and advisory matrix matching in `api.job_assignable_staff`.
- [x] `nontx.sql` statements are independent of the transactional part (none required).
- [x] Round-trip plan is empty (verified by `npm run db:check`).

## Destructive changes

allow-destructive: DROP FUNCTION api.job_assignable_staff / REVOKE ALL ON FUNCTION|VIEW — ADR-0030 / Qualification Matrix — Recreates `api.job_assignable_staff` with added advisory `matrix_match_status`, `matrix_matched_cells`, and `matrix_missing_cells` columns, and revokes `PUBLIC` access on new `qual.*` / `api.*` views and functions before granting role-specific access.

## Rollback / Forward-Fix Strategy

Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). To roll back, issue a forward-fix migration or rebuild disposable databases with `npm run testenv:reset`.
