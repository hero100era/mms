# Migration review: 20261206T120352Z_survey-request-additional-emails

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent (none; `DEFAULT '{}'` column addition).
- [x] Regulated-data impact reviewed: `survey.survey_request.additional_emails` stores validated notification recipient addresses with `survey_request_audit_capture` auditing; `api.survey_request_submit` enqueues `survey_request_submitted_email` into `core.outbox` only on non-idempotent transition to `submitted` when `additional_emails` is non-empty, using `SECURITY DEFINER` with `SET search_path = ''` and existing role/org/scope authorization.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP FUNCTION IF EXISTS survey_request_create — survey-request-additional-emails — Replace old 12-arg api.survey_request_create overload with 13-arg version adding p_additional_emails text[] default '{}'.

## Rollback / Forward-Fix Strategy

Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). To roll back, issue a forward-fix migration restoring the 12-arg `api.survey_request_create` signature, removing `additional_emails` from `api.survey_requests` and `survey.survey_request`, and removing the `survey_request_submitted_email` outbox enqueue from `api.survey_request_submit`, or rebuild disposable databases with `npm run testenv:reset`.
