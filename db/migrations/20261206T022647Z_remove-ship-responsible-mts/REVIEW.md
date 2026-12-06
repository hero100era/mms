# Migration review: 20261206T022647Z_remove-ship-responsible-mts

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed: `fleet.ship.responsible_mts_unit_id` is retired in favor of `fleet.ship.responsible_office_unit_id` with MTS centre coverage derived dynamically from `core.org_unit_coverage` via `private.mts_unit_for_office`; unit-scope checks in `ship_create`, `ship_certificate_create`, `ship_survey_audit_create`, and `ship_set_responsible_office` fail closed (`42501 out_of_scope`) for out-of-scope and non-global unassigned-vessel actors.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP VIEW IF EXISTS api.ships — pre-prod-ship-office-simplification — Drop dependent view in pre.sql before dropping fleet.ship.responsible_mts_unit_id; recreated cleanly in schema.sql with derived MTS coverage.
allow-destructive: ALTER TABLE ship DROP COLUMN responsible_mts_unit_id — pre-prod-ship-office-simplification — Remove redundant stored MTS column on fleet.ship so responsible_office_unit_id is the single operational owner and MTS responsibility is derived via core.org_unit_coverage.
allow-destructive: DROP FUNCTION IF EXISTS ship_create — pre-prod-ship-office-simplification — Replace old 19-arg ship_create overload with 18-arg version removing p_responsible_mts_unit_id and auto-resolving responsible_office_unit_id from linked company organization.

## Rollback / Forward-Fix Strategy

Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). To restore, issue a forward-fix migration re-adding `responsible_mts_unit_id` on `fleet.ship`, updating `api.ships`, and restoring the `p_responsible_mts_unit_id` parameter on `api.ship_create`, or rebuild disposable databases with `npm run testenv:reset`.
