# Migration review: 20261209T055822Z_qual-and-training-phase1-2

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (`qualification_category_ix` and `staff_qualification_status_ix` are created `CONCURRENTLY` in `nontx.sql`).
- [x] Backfills are in `post.sql` and are idempotent (none required; new columns have safe defaults).
- [x] Regulated-data impact reviewed: extends `qual.qualification` and `qual.staff_qualification` with RO Code maritime scope taxonomy and `active`/`suspended`/`revoked` status, enforces `status = 'active'` in `private.assert_authority`, `private.explain_authority`, and `private.user_has_active_qualification`, and adds `qual.training_course`, `qual.qualification_prerequisite`, and `qual.staff_training_record` with RLS, four-eyes constraints, and `audit_trail` capture triggers.
- [x] `nontx.sql` statements are independent of the transactional part (`CREATE INDEX CONCURRENTLY IF NOT EXISTS` on new columns).
- [x] Round-trip plan is empty (verified by `npm run db:check`).

## Destructive changes

allow-destructive: DROP FUNCTION api.staff_qualification_grant / DROP VIEW api.qualifications / REVOKE ALL ON FUNCTION|VIEW — ADR-0030 / RO Code Phase 1-2 — Replaces `api.staff_qualification_grant` (5 args) with backward-compatible 7-arg signature (defaulted `p_vessel_type_codes` and `p_flag_codes`), recreates `api.qualifications` view with added taxonomy columns, and revokes `PUBLIC` access on new `api.*` views and functions before granting role-specific access.

## Rollback / Forward-Fix Strategy

Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). To roll back, issue a forward-fix migration or rebuild disposable databases with `npm run testenv:reset`.
