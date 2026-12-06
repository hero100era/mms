# Migration review: 20261206T142414Z_ship-previous-society-drop-main-class

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed: `fleet.ship.main_class` is removed cleanly (class notations are managed via `fleet.ship_class_notation`), `fleet.ship.previous_society` is added referencing `core.classification_society(code)`, and `api.ship_create` preserves all role, authority, and responsible-office unit-scope checks.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP VIEW IF EXISTS api.ships — pre-prod-ship-registration-update — Drop dependent view in pre.sql before dropping fleet.ship.main_class; recreated in schema.sql with previous_society and resolved lookup names.
allow-destructive: ALTER TABLE ship DROP COLUMN main_class — pre-prod-ship-registration-update — Remove legacy fleet.ship.main_class column; class notations are managed separately in fleet.ship_class_notation.
allow-destructive: DROP FUNCTION IF EXISTS ship_create — pre-prod-ship-registration-update — Replace old 18-arg api.ship_create signature with updated registration parameters aligned to fleet.ship (removing p_main_class and adding p_previous_society and extended vessel particulars).

## Rollback / Forward-Fix Strategy

Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). To restore, issue a forward-fix migration re-adding `main_class` or rebuild disposable databases with `npm run testenv:reset`.
