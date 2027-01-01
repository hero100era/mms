# Migration Review: 20261231T142117Z_pa4-pa5-jobs-documents

Status: APPROVED
allow-destructive: Pre-production prototype (FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED); extends assert_job_assignee_eligible with p_job_id and adds PA-4 project jobs and PA-5 documents, submissions, and revisions.

## Summary
- Adds `pa.project_job` linking PAC `survey.job` instances to `pa.project` and `qual.matrix_row` disciplines.
- Updates `private.assert_job_assignee_eligible` to enforce `qual.staff_matrix_entry` `plan_approval` cell qualification for PAC jobs and updates `api.job_create` to require `pa_project_job_create` for PAC jobs.
- Adds `pa.document`, `pa.submission`, `pa.document_revision`, `pa.revision_vessel` and wires upload/document hooks U1–U8 for `pa_document_revision` and `pa_letter`.
- Adds `db/src/api/54_plan_approval_jobs_and_documents.sql` views and RPCs and retention/event seeds.

## Rollback / Forward-Fix Strategy
Pre-production prototype; reset and re-seed via `npm run db:reset -- --force` or forward-fix with a subsequent migration.
