# Migration review: 20261208T073059Z_adr-0029-survey-lifecycle

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (pre-production prototype; `survey` and `fleet` tables are small/empty in migrations).
- [x] Backfills are in `post.sql` and are idempotent (none required).
- [x] Regulated-data impact reviewed: implements ADR-0029 Phases 1–5 (`survey.survey_request` cancelled status + update/recall/cancel with `row_version` optimistic locking; `survey.job` 6-stream expansion, `handling_unit_id`, `staged_payload`, `survey.job_review`, co-participant SoD triggers, dual assignment & technical review RPCs; `manual_support` clean-document gate & atomic staged mutation with `audit_trail.controlled_column` event pairing; `survey.attendance_record`, `survey.billing_milestone`, `fleet.finding_comment` postponement/closure; `'survey_job'` upload/document support). All `SECURITY DEFINER` functions enforce `SET search_path = ''`, scope/authority/SoD/break-glass checks, `private.set_change_context()`, and `audit_trail` event emission.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified by `npm run db:check`).

## Destructive changes

allow-destructive: DROP CONSTRAINT / REVOKE EXECUTE ON FUNCTION — ADR-0029 — Replace widened CHECK constraints (`upload_entity_type_ck`, `survey_request_status_ck`, `job_type_ck`) to add `'survey_job'`, `'cancelled'`, and the 6 operational job streams, and revoke `EXECUTE` from `PUBLIC` on new `SECURITY DEFINER` private/api functions before granting explicit capability roles.

## Rollback / Forward-Fix Strategy

Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). To roll back, issue a forward-fix migration or rebuild disposable databases with `npm run testenv:reset`.
