# Migration review: 20270101T041523Z_pa-project-oriented-disciplines

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Summary
- Switches Plan Approval (ADR-0046 D-2 / D-7) from shared `survey.job ('pac')` workflow to a pure project-oriented model (`pa.project_discipline` + `pa.project_discipline_member`).
- Retires `'pac'` from `survey.job.job_type_ck`, `survey.job` RLS, `private.40_surveys_and_documents`, `private.47a_job_reports_core`, and `api.44_survey_jobs`.
- Replaces `pa.project_job`, `api.pa_project_jobs`, and `api.pa_project_job_create` with `pa.project_discipline`, `pa.project_discipline_member`, `api.pa_project_disciplines`, `api.pa_project_discipline_members`, `api.pa_project_discipline_create`, `api.pa_project_discipline_assign`, `api.pa_project_discipline_close`, and `api.pa_assignable_staff`.
- Updates `pa.document`, `pa.comment`, `pa.consultation`, and `pa.letter` to reference `pa.project_discipline(id)` directly.
- Removes `pac.job.assign` and `pac.job.review` from `iam.authority_rule` seed.

## Destructive changes

allow-destructive: DROP TABLE pa.project_job; DROP FUNCTION pa.project_job_validate(); DROP FUNCTION private.pa_assert_job_discipline_access(uuid); ALTER TABLE pa.comment DROP COLUMN job_id; ALTER TABLE pa.consultation DROP COLUMN requesting_job_id; ALTER TABLE pa.document DROP COLUMN primary_job_id; ALTER TABLE pa.letter DROP COLUMN job_id; DROP VIEW api.pa_project_jobs, api.pa_comments, api.pa_consultations, api.pa_document_revisions, api.pa_documents, api.pa_letters; DROP FUNCTION api.pa_project_job_create(uuid, text, text, text); DROP FUNCTION api.pa_document_register(uuid, text, text, text, uuid, text, text, text, text, date, text, text); DROP FUNCTION api.pa_letter_create(uuid, uuid, text, text, text, text) — ADR-0046 D-2 / D-15 — Pre-production prototype; replaces shared `survey.job ('pac')` coupling with native `pa.project_discipline` and recreates all dependent API views and RPCs.

## Rollback / Forward-Fix Strategy
- Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`); dev/test databases reset via `npm run db:reset -- --force`.
