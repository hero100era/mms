# Migration review: 20261220T013233Z_survey-statement-management

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP CONSTRAINT job_report_event_type_ck — ADR-0044 — widens check constraint to add 'statement_acknowledged' and 'statement_revised' event types while preserving all existing values.
allow-destructive: DROP FUNCTION api.job_report_onboard_approve(uuid, integer, text) — ADR-0044 — replaces 3-argument function with backward-compatible 8-argument function where all 5 new statement metadata parameters default to NULL.

## Rollback / forward-fix strategy

Forward-fix preferred: `survey.survey_statement` is additive and isolated; if needed, a forward migration can revert `api.job_report_onboard_approve` to the 3-argument signature and drop `api.job_survey_statement_acknowledge`, `api.job_survey_statement_reissue`, and `survey.survey_statement` without affecting existing `survey.job_report` rows.
