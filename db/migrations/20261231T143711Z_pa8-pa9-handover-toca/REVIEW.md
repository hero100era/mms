# Migration Review: 20261231T143711Z_pa8-pa9-handover-toca

Status: APPROVED
allow-destructive: Pre-production prototype (FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED); extends ext_can_read_ship to plpgsql for PA project vessels and adds PA-8 survey handover + PA-9 TOCA plan_appraisal gate.

## Summary
- Fixes `core.outbox` `enqueued_by` column in `api.pa_submission_acknowledge`.
- Adds `pa.survey_attention_verification`, auto-populated by `api.pa_letter_issue` when `requires_survey_verification = true`.
- Adds `db/src/api/57_plan_approval_integrations.sql` (`api.pa_survey_attention`, `api.pa_ship_approved_documents`, `api.pa_survey_attention_verify`).
- Extends `private.ext_can_read_ship` to grant read access to external orgs participating in a PA project covering the ship.
- Adds `private.pa_project_appraisal_complete` and enforces the TOCA `plan_appraisal` gate in `api.class_admission_update_requirement`.
- Adds `pa.survey_attention.verify` authority rule and retention/event seeds.

## Rollback / Forward-Fix Strategy
Pre-production prototype; reset and re-seed via `npm run db:reset -- --force` or forward-fix with a subsequent migration.
