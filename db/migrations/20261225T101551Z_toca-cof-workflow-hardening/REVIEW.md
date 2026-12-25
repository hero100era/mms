# Migration review: 20261225T101551Z_toca-cof-workflow-hardening

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP FUNCTION IF EXISTS class_admission_decide(uuid, text, date, text, integer, uuid) — TOCA-HARDENING — Replaced by 8-argument overload adding optional p_full_term_expiry_date and p_upgrade_interim_statutory parameters.
allow-destructive: DROP FUNCTION IF EXISTS class_admission_add_to_request(uuid, uuid, text) — TOCA-HARDENING — Replaced by single-path api.class_admission_create_survey_request workflow.
allow-destructive: DROP VIEW IF EXISTS class_admission_assessments RESTRICT — TOCA-HARDENING — Recreated in same migration to expose final_entry_job_id column.

## Rollback / Forward-Fix Strategy

- **Forward-fix preferred**: Because this migration drops legacy losing-society staging tables/functions (`survey.class_admission_losing_survey_status`, `survey.class_admission_losing_condition`, `api.class_admission_add_to_request`) and adds `survey.job_report_prior_survey` plus `survey.class_admission_assessment.final_entry_job_id`, roll forward with a corrective migration if any RPC signature or gate rule needs adjustment.
- **Database rollback (if needed before traffic writes to `job_report_prior_survey`)**: Restore from the pre-migration PostgreSQL snapshot / point-in-time recovery (PITR) taken immediately before deployment, and redeploy the previous application release (`0b4dd4a`).
