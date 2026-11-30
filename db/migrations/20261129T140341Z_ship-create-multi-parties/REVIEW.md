# Migration review: 20261129T140341Z_ship-create-multi-parties

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed (`SECURITY DEFINER` `api.ship_create` preserves operational role gate, `private.assert_not_break_glass`, active organization validation, duplicate `(org_id, party_role)` prevention, and `fleet.ship.registered` audit event).
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Summary

Replaces single-organization parameters (`p_org_id`, `p_party_role`) on `api.ship_create(...)` with `p_parties jsonb default '[]'::jsonb` so multiple optional client organization affiliations (`fleet.ship_party`) can be attached atomically during vessel registration without keeping a backward-compatibility overload.

## Destructive changes

allow-destructive: REVOKE EXECUTE / DROP FUNCTION IF EXISTS api.ship_create(..., uuid, uuid, text) — FLEET-REG — Remove the superseded single-organization signature in favor of p_parties jsonb with no backward-compatibility overload.

## Rollback / Forward-Fix Strategy

Forward-fix migration replacing `api.ship_create(..., jsonb)` cleanly with an updated signature if another parameter shape is required.
