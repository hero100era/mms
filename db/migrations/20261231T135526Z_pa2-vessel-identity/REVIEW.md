# Migration review: 20261231T135526Z_pa2-vessel-identity

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Summary
- ADR-0046 PA-2 (D-3, D-4, D-13): Makes `fleet.ship.imo_number` and `fleet.ship.flag_code` nullable (flag nullable only while `under_construction`), drops silent `'PA'` / `'BC'` / `'OC'` column defaults, adds yard identity (`builder_org_id`, `yard_hull_no`) and IMO exemption (`imo_exemption_code`, `imo_exemption_note`) with check-digit validation (`private.is_valid_imo_number`) and `fleet.ship_identity_guard()` trigger.
- Adds `private.ship_identity_label(uuid)`, `api.ship_assign_imo`, `api.ship_set_imo_exemption`, and `flag_not_declared` guards across all three flag delegation resolvers.
- Adds `OFFSHORE` column to `qual.matrix_column` and N/A exclusions (`PA_2I`, `PA_2K`, `PA_2L` × `OFFSHORE`).

## Destructive changes

allow-destructive: DROP CONSTRAINT ship_imo_number_ck; DROP FUNCTION api.ship_create(...); DROP FUNCTION api.ship_update_particulars(...); DROP VIEW api.ships — ADR-0046 D-3/D-13/D-15 — Pre-production prototype; replaced in the same transaction with check-digit constraint, expanded view columns, and updated RPC signatures without silent defaults.

## Rollback / Forward-Fix Strategy
- Pre-production prototype (`FIRST_PRODUCTION_BASELINE = NOT_ESTABLISHED`); dev/test databases reset via `npm run db:reset -- --force`.
