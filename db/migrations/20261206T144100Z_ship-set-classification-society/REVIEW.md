# Migration review: 20261206T144100Z_ship-set-classification-society

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (none).
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: `api.ship_set_classification_society` enforces operational role check (`int_surveyor`, `int_auditor`, `int_coordinator`, `int_manager`), `private.assert_authority('fleet.ship.classification_society.set')`, `private.assert_ship_in_scope(v_ship.responsible_office_unit_id)`, FK validation against `core.classification_society`, audit change context (`private.set_change_context`), and `private.emit_event('fleet.ship.classification_society_changed', ...)`.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: REVOKE EXECUTE ON FUNCTION ship_set_classification_society — pre-prod-ship-classification-society-edit — Restrict execute privilege on new SECURITY DEFINER function from PUBLIC before granting explicit operational roles.

## Rollback / Forward-Fix Strategy

Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`). To restore, issue a forward-fix migration dropping `api.ship_set_classification_society` or rebuild disposable databases with `npm run testenv:reset`.
