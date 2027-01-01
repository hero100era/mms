# Migration Review: 20270101T063924Z_merge-fleet-ship-type

allow-destructive: Intentionally drops fleet.ship.type_iacs, fleet.ship.type_mms, fleet.ship_additional_type, api.ship_additional_types, and api.ship_additional_type_add/remove after losslessly backfilling all existing primary and additional ship types into the unified fleet.ship_type table.

## Summary
- Creates unified `fleet.ship_type` table (`is_primary boolean`, unique `(ship_id, type_iacs, type_mms)`, partial unique index `ship_type_one_primary_ux` enforcing at most one primary type per ship).
- Backfills primary vessel types from `fleet.ship` (`is_primary = true`) and additional vessel types from `fleet.ship_additional_type` (`is_primary = false`) into `fleet.ship_type`.
- Drops `fleet.ship_additional_type`, `fleet.ship.type_iacs`, `fleet.ship.type_mms`, `api.ship_additional_types`, and `api.ship_additional_type_add` / `api.ship_additional_type_remove`.
- Adds `private.ship_primary_type_iacs(uuid)` and `private.ship_primary_type_mms(uuid)` helpers, updates `private.ship_all_types_iacs/mms` and all downstream private/API functions and views (`api.ships`, `api.ship_types`, `api.ship_detail`, `api.ship_create`, `api.ship_update_particulars`, `api.ship_type_add`, `api.ship_type_remove`, `api.pa_project_vessels`, etc.).

## Rollback / Forward-Fix Strategy
- **Forward-fix preferred**: Because `fleet.ship_type` is populated losslessly before the old columns and `fleet.ship_additional_type` are dropped, any downstream consumer issue should be resolved via a forward-fix migration adjusting the view or RPC definition.
- **Manual rollback if needed**: Re-add `type_iacs` and `type_mms` on `fleet.ship` and recreate `fleet.ship_additional_type`, repopulate `fleet.ship` from `fleet.ship_type WHERE is_primary = true` and `fleet.ship_additional_type` from `fleet.ship_type WHERE is_primary = false`, then drop `fleet.ship_type`.
