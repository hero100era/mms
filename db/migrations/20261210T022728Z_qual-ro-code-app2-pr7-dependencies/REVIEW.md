# Migration Review: qual-ro-code-app2-pr7-dependencies

Purpose: Incorporate full IMO RO Code Appendix 2 & IACS PR 7 module requirements, prerequisite DAG (`qual.training_module_dependency` with cycle-prevention trigger), column-aware matrix-to-module mapping (`col_code` on `qual.matrix_row_module_map`), IACS PR 7 §3 English proficiency verification, §4.1 module evaluation criteria, §5.5 prior-experience credit (`api.training_module_credit_prior_experience`), §9.3 short-term effectiveness notes, and §10 survey-inactivity detection in `api.qual_compliance_sweep()`.

allow-destructive: Replaces primary key on qual.matrix_row_module_map from (row_code, module_code) to (row_code, col_code, module_code) with default '*' (non-lossy widening), and replaces api.staff_competency_profile_upsert, api.training_module_upsert, api.training_module_examine, and api.training_module_tutor_confirm signatures with backward-compatible trailing defaulted parameters.

Rollback / Forward-Fix Strategy: Forward-fix preferred; to roll back prior to production usage, drop qual.training_module_dependency, drop the added nullable/defaulted columns, and restore the prior function definitions from migration 27.
