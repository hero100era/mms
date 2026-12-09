# Migration Review — qual-training-plans-and-compliance

allow-destructive: api.job_assignable_staff(uuid) is dropped and recreated to append has_suspended_matrix boolean to its RETURNS TABLE signature; no table data is dropped.

## Scope
Adds dedicated `int_training` role grants across schemas, RO Code Appendix 2 training modules (`T`/`P`), onboarding training plans with auto-enrollment, Trainer T-module examination & Tutor P-module confirmation, 2-year monitoring + 3-month grace compliance sweep, and HO Training/Compliance remedial suspension cases with DB-enforced reinstatement gates.

## Rollback / Forward-fix
Forward-fix only. All new tables are additive (`qual.staff_competency_profile`, `qual.training_module`, `qual.module_course_map`, `qual.matrix_row_module_map`, `qual.training_plan`, `qual.training_plan_target`, `qual.staff_module_enrollment`, `qual.staff_course_enrollment`, `qual.remedial_case`, `qual.remedial_requirement`) and nullable columns on `qual.staff_matrix_entry` and `qual.practical_training_log` can be rolled forward without data loss.
