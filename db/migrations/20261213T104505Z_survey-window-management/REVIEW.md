# Migration review: 20261213T104505Z_survey-window-management

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP VIEW — survey-window-management — Drops `api.notation_suspension_candidates` and `api.ship_survey_audits` in `pre.sql` before replacing legacy schedule date columns, then recreates both views with grants in `schema.sql`.
allow-destructive: DROP INDEX — survey-window-management — Drops `fleet.survey_audit_due_ix` in `pre.sql` so `nontx.sql` recreates it concurrently on `(due_date) WHERE (is_active IS TRUE)`.
allow-destructive: ALTER TABLE DROP COLUMN / DROP CONSTRAINT — survey-window-management — Replaces `next_due_date`, `range_from_date`, `range_to_date` on `fleet.survey_audit` and `survey.survey_line` with `due_date`, `window_from`, `window_to`, and validates updated FKs via `NOT VALID` then `VALIDATE`.
allow-destructive: DROP FUNCTION / REVOKE — survey-window-management — Replaces `api.ship_survey_audit_create` and `api.job_report_survey_line_upsert` signatures with the window-aware signatures.

## Rollback / Forward-fix Strategy

Forward-fix: revert `fleet.survey_cycle`, `fleet.survey_schedule_event`, `fleet.survey_audit` / `survey.survey_line` window columns, and restore prior `api` / `private` functions and views in a follow-up migration.
