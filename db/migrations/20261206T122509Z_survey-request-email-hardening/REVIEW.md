# Migration review: 20261206T122509Z_survey-request-email-hardening

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (`survey_request_additional_emails_ck` added `NOT VALID` then validated).
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: `survey_request_additional_emails_ck` enforces the 20-recipient cap at the table level; `api.survey_request_create` bounds raw `p_additional_emails` before `unnest` and enforces `length >= 3`; `api.survey_request_submit` enqueues one `core.outbox` job per recipient with `is_resubmission` metadata while preserving `SECURITY DEFINER`, `SET search_path = ''`, and existing authorization/audit guarantees.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None.

## Rollback / Forward-Fix Strategy

Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). To roll back, issue a forward-fix migration dropping `survey_request_additional_emails_ck` and restoring the previous `api.survey_request_create` and `api.survey_request_submit` bodies, or rebuild disposable databases with `npm run testenv:reset`.
