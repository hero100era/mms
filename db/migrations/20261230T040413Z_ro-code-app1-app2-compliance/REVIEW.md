# Migration review: 20261230T040413Z_ro-code-app1-app2-compliance

allow-destructive: Intentionally drops and recreates signature-expanded RPCs (`api.practical_training_log_record`, `api.activity_monitoring_record_create`, `api.staff_competency_profile_upsert`, `api.training_module_upsert`) and updated views (`api.practical_training_logs`, `api.activity_monitoring_records`, `api.qual_training_modules`) within the same transaction to add optional trailing RO Code Appendix 1 compliance parameters and columns without leaving duplicate PostgreSQL function overloads.

## Summary
- Closes RO Code (Res. MSC.349(92) / MEPC.237(65)) Part 2 §4.2 and Appendix 1 (A1.1–A1.11) compliance gaps:
  - Adds `staff_category`, `education_pathway`, and `radio_4b_verified` to `qual.staff_competency_profile`; enforces entry education/English verification before independent `Q`/`L` grants and restricts non-exclusive statutory authorizations strictly to `SR` with verified Module 4B.
  - Expands `qual.training_course` delivery modes (`self_study`, `seminar`, `individual`) and adds `learning_objectives`, `training_scope`, `max_delivery_months`, `min_classroom_pct`, and `max_exam_attempts` to `qual.training_module` to enforce A1.3.2 & A1.5.5 ISM auditor guardrails (12-month window, >=50% classroom ratio, single resit before mandatory retraining).
  - Makes `qual.practical_training_log.job_id` nullable with `activity_kind` (`field_survey`, `plan_approval`, `audit`) and `activity_ref` so plan approval drawing appraisals (A1.5.2 / A1.5.4.3.2) and supervised audits (A1.5.5.3) are logged under a qualified tutor.
  - Adds `attempt_count`, `retraining_required`, `is_plan_addition`, and `addition_reason` to `qual.staff_module_enrollment` plus `api.training_plan_add_module` (A1.4.5).
  - Adds structured A1.9.3.5 evaluation items and A1.9.4 conclusions to `qual.activity_monitoring_record`, enforces `is_authorized_monitor` and monitor scope qualification in `api.activity_monitoring_record_create`, and upgrades `api.qual_compliance_sweep` to enforce 2-year monitoring independently per discipline (`field_survey`, `audit_witness`, `plan_approval_review`) per A1.9.2.2.
  - Adds `qual.annual_performance_review`, `api.annual_performance_reviews`, and `api.annual_performance_review_record` (A1.8.3 / A1.9.5), and expands `api.staff_competency_dossier` with `moduleEnrollments`, `positionHistory`, and `annualReviews` (A1.11.5–.6).
- Seeds full Appendix 2 FS and TS coverage (`IBC`, `PA_2A`–`PA_2L`, Module 4B `TM/PM-STAT-RADIO`, `TM/PM-ISM-AUDIT`, `TM/PM-ISPS-MLC`, `TM/PM-MTS-REV`, and `TM/PM-PA-2A..2L`).

## Checklist
- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (small catalog/staff tables).
- [x] Backfills are in `post.sql` and are idempotent (not applicable; new columns have safe defaults or are nullable).
- [x] Regulated-data impact reviewed (`qual.annual_performance_review` has `stamp` + `audit_capture` triggers, RLS, and `RC-1` classification).
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified by `db:plan`).

## Destructive changes
- `DROP FUNCTION` for old parameter-list overloads of `api.practical_training_log_record`, `api.activity_monitoring_record_create`, `api.staff_competency_profile_upsert`, and `api.training_module_upsert`, immediately recreated with optional trailing parameters in the same transaction.
- `DROP VIEW` / `CREATE VIEW` for `api.practical_training_logs`, `api.activity_monitoring_records`, and `api.qual_training_modules` to add new columns.

## Rollback / Forward-Fix Strategy
Forward-fix: if rollback is required, issue a follow-up migration restoring prior function/view definitions from git commit `d492c99` and dropping the additive columns/table (`qual.annual_performance_review`).
