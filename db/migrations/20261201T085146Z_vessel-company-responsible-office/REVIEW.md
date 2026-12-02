# Migration review: 20261201T085146Z_vessel-company-responsible-office

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed (`fleet.ship.responsible_office_unit_id`, `party.organization.responsible_office_unit_id`, `survey.survey_request.request_kind` and nullable `ship_id` for DOC requests, `private.my_handling_offices()` scoping active stations and regional offices without widening `private.my_offices()`, and audited RPCs `ship_set_responsible_office` / `organization_set_responsible_office`).
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: REVOKE EXECUTE / DROP FUNCTION IF EXISTS api.survey_request_create(...) & api.ship_create(...) — RESP-OFFICE — Replace superseded signatures with updated signatures accepting `p_request_kind` / `p_responsible_office_unit_id` with no backward-compatibility overload.
allow-destructive: DROP VIEW IF EXISTS api.ships / api.survey_requests — RESP-OFFICE — Recreated in the same transaction to expose `responsible_office_unit_id`, `responsible_office_unit_name`, `request_kind`, and `LEFT JOIN fleet.ship` for company-level DOC requests.

## Rollback / Forward-Fix Strategy

Forward-fix migration restoring previous view definitions, function signatures, or dropping added columns/constraints; `nontx.sql` concurrent indexes can be dropped independently with `DROP INDEX CONCURRENTLY`.
