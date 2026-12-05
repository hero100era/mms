# Migration review: 20261205T015638Z_consolidated-refactor

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (none).
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: adds a ship detail read RPC and audited view grants, and replaces ship-office scope guards with active role-assignment scope checks.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified by the generator).

## Destructive changes

allow-destructive: REVOKE EXECUTE ON FUNCTION ship_detail(p_ship_id uuid) FROM PUBLIC — CONSOLIDATED-REFACTOR — removes accidental PUBLIC execute access to the security-invoker ship detail RPC; no data or object is dropped.

None.

## Rollback / Forward-Fix Strategy

Restore the prior API read/grant and ship-office scope behavior only through a forward-fix migration after security review.
