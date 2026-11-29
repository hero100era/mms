# Migration review: 20261129T114903Z_auto-route-survey-request-station

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed (`SECURITY DEFINER` `api.survey_request_create`; `assert_in_scope`, `my_org_ids`, and `unit_type = 'station'` invariants preserved).
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Summary

Allows `p_office_unit_id` to be `null` in `api.survey_request_create(...)` so external clients (and callers unsure of the attending station) can submit requests without specifying a station. Resolves an active `'station'` by port code / port name, active `core.routing_rule` (`work_type = 'survey.request'`), or default intake station (`'SHA'` / first active station), while preserving `assert_in_scope` checks for internal staff.

## Destructive changes

None.

## Rollback / Forward-Fix Strategy

Forward-fix migration replacing `api.survey_request_create(...)` to restore strict `p_office_unit_id` requirement if needed.
