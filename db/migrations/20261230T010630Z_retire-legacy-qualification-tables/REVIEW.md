# Migration review: 20261230T010136Z_retire-legacy-qualification-tables

allow-destructive: Intentionally retire the 4 legacy pre-matrix tables (`qual.qualification`, `qual.qualification_action`, `qual.staff_qualification`, `qual.qualification_prerequisite`) and their legacy API views/RPCs (`api.qualifications`, `api.staff_qualifications`, `api.staff_qualification_grant/suspend/reinstate/revoke`, `api.staff_qualification_readiness`) so `qual.staff_matrix_entry` is the sole source of truth for surveyor, auditor, plan-approval, and MTS qualifications.

## Summary
- Adds `'technical'` section to `qual.matrix_row` and `qual.matrix_column` (`ISM`, `ISPS`, `MLC`, `PLAN_APP`, `MTS_REV` with column `AUTHORIZED`) so auditors, plan approval engineers, and MTS specialists are tracked in `qual.staff_matrix_entry` alongside Class and Statutory survey cells.
- Rewrites `private.user_has_active_qualification`, `private.assert_authority`, `private.explain_authority`, `private.user_has_flag_authorization`, `api.job_assignable_staff`, `api.my_qualifications`, `api.training_courses`, `api.practical_training_logs`, `api.practical_training_log_record`, `api.activity_monitoring_records`, `api.staff_competency_dossier`, and `api.qualification_expiry_reminders` to read exclusively from `qual.staff_matrix_entry` and `qual.flag_authorization`.
- Drops `qual.qualification_prerequisite`, `qual.staff_qualification`, `qual.qualification_action`, and `qual.qualification`, drops legacy FKs from `qual.practical_training_log` and `qual.activity_monitoring_record`, and makes `qual.practical_training_log.qualification_code` nullable.

## Checklist
- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (small catalog/staff tables).
- [x] Backfills are in `post.sql` and are idempotent (not applicable; test fixtures updated to seed `qual.staff_matrix_entry`).
- [x] Regulated-data impact reviewed (`qual.staff_matrix_entry` remains audit-captured with full four-eyes and validity-range enforcement).
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified by `db:plan`).

## Destructive changes
- `DROP TABLE qual.qualification_prerequisite`
- `DROP TABLE qual.staff_qualification`
- `DROP TABLE qual.qualification_action`
- `DROP TABLE qual.qualification`
- `DROP VIEW api.qualifications`, `api.staff_qualifications` (and `pre.sql` drops & recreates `api.training_courses`, `api.practical_training_logs`, `api.activity_monitoring_records` within the same transaction)
- `DROP FUNCTION api.staff_qualification_grant`, `api.staff_qualification_revoke`, `api.staff_qualification_suspend`, `api.staff_qualification_reinstate`, `api.staff_qualification_readiness`

## Rollback / Forward-Fix Strategy
Forward-fix: if rollback is ever required, issue a follow-up migration recreating the 4 legacy tables and restoring prior function bodies from git commit `1c087c3`, then backfill from `qual.staff_matrix_entry`.
