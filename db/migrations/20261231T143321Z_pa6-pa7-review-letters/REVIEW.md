# Migration Review: 20261231T143321Z_pa6-pa7-review-letters

Status: APPROVED
allow-destructive: Pre-production prototype (FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED); retires PAC job-report workflow and coarse plan.drawing.approve action code per ADR-0046, adds PA-6 comments/consultations and PA-7 regulated plan approval letters.

## Summary
- Adds `pa.comment`, `pa.comment_response`, `pa.consultation` and `db/src/api/55_plan_approval_review.sql` views and RPCs.
- Adds `pa.letter_no_seq`, `pa.letter`, `pa.letter_item`, `pa.item_vessel`, draft/immutability guards, and `db/src/api/56_plan_approval_letters.sql` (including regulated `api.pa_letter_issue` and worker `api.pa_letter_render_complete`).
- Updates `survey.job` `job_staff_read` RLS so PAC staff in `plan_approval_centre` can read PAC jobs.
- Retires PAC job-report workflow (`core.report_workflow_type`, `47a`, `47c`, `44_survey_jobs.sql` `job_start` & `job_submit_for_review` `pac_job_incomplete` gate) and deletes `plan.drawing.approve` everywhere.
- Registers `api.pa_letter_issue` in `audit_trail.regulated_function` and updates `docs/org/default-role-rules.md`.

## Rollback / Forward-Fix Strategy
Pre-production prototype; reset and re-seed via `npm run db:reset -- --force` or forward-fix with a subsequent migration.
