# Migration review: 20261213T090440Z_advance-survey-scope

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP INDEX — 2stage-approval — Drops `survey.job_report_open_uk` in `pre.sql` so `nontx.sql` recreates it concurrently with `onboard_approved` included in the open-report predicate.
allow-destructive: DROP CONSTRAINT — 2stage-approval — Replaces `job_report_status_ck` and `job_report_event_type_ck` as `NOT VALID` then `VALIDATE` to add `onboard_approved` and `certificate_superseded` states/events.
allow-destructive: DROP VIEW — 2stage-approval — Drops and recreates `api.report_workflow_types` to include `requires_onboard_approval`.
allow-destructive: DROP FUNCTION / REVOKE — advance-survey-scope — Replaces the 11-argument `api.job_report_survey_line_upsert` signature with the 14-argument signature supporting advance survey / HSSC Res. A.1207(34) fields.

## Rollback / Forward-fix Strategy

Forward-fix: revert the `core.report_workflow_type` and `survey` 2-stage approval / advance-survey columns and restore the prior `api.job_report_survey_line_upsert` and `api.report_workflow_types` definitions in a follow-up migration.
