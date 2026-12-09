# Migration review: 20261209T061756Z_qual-and-training-phase3-4

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (all new indexes are on brand-new tables created in this migration).
- [x] Backfills are in `post.sql` and are idempotent (none required).
- [x] Regulated-data impact reviewed: adds `qual.practical_training_log`, `qual.activity_monitoring_record`, and `qual.flag_authorization` with RLS, four-eyes constraints, and `audit_trail` capture triggers; enforces monitoring currency in `private.assert_job_assignee_eligible` and `api.job_assignable_staff`; adds prerequisite readiness evaluation, audited compliance override on `api.staff_qualification_grant`, competency dossier export, and expiry/monitoring reminder enqueue.
- [x] `nontx.sql` statements are independent of the transactional part (none required).
- [x] Round-trip plan is empty (verified by `npm run db:check`).

## Destructive changes

allow-destructive: DROP FUNCTION api.staff_qualification_grant / DROP FUNCTION api.job_assignable_staff / REVOKE ALL ON FUNCTION|VIEW — ADR-0030 / RO Code Phase 3-4 — Replaces `api.staff_qualification_grant` (7 args) with backward-compatible 9-arg signature (defaulted `p_enforce_prerequisites`, `p_override_reason`), recreates `api.job_assignable_staff` with added `monitoring_status`, `next_monitoring_due`, and `flag_codes` columns, and revokes `PUBLIC` access on new `api.*` views and functions before granting role-specific access.

## Rollback / Forward-Fix Strategy

Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). To roll back, issue a forward-fix migration or rebuild disposable databases with `npm run testenv:reset`.
