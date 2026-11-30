# Migration review: 20261129T135611Z_ship-create-register

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed (`SECURITY DEFINER` `api.ship_create` restricted to `int_surveyor`, `int_auditor`, `int_coordinator`, `int_manager`; enforces `private.assert_not_break_glass`, 7-digit IMO format/uniqueness, active core/org checks, and emits `fleet.ship.registered`).
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Summary

Adds read-only core lookup views (`api.flags`, `api.vessel_types_iacs`, `api.vessel_types_mms`, `api.ship_statuses`, `api.administration_types`, `api.class_statuses`) and `api.ship_create(...)` so operational staff can register new vessels in `fleet.ship` and optionally bind an organization in `fleet.ship_party`.

## Destructive changes

allow-destructive: REVOKE EXECUTE ON FUNCTION ship_create FROM PUBLIC — FLEET-REG — Standard security lockdown restricting newly added api.ship_create to authorized operational staff.

## Rollback / Forward-Fix Strategy

Forward-fix migration revoking execute grants and dropping `api.ship_create(...)` and the six `api.*` lookup views if vessel registration is withdrawn.
