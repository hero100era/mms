# Migration review: 20261204T014039Z_api-surface

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none; clean initial domain layer creation).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (initial empty table creation).
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: PostgREST API views, RPC entry points, and least-privilege capability role grants.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified by `npm run db:check`).

## Destructive changes

None (initial schema layer creation for api).

allow-destructive: REVOKE EXECUTE ON FUNCTION ... FROM PUBLIC — DESIGN-BASELINE — least-privilege default PUBLIC execute revocation on newly created API functions before explicit role grants; no data or object drops.

## Rollback / Forward-Fix Strategy

Design-stage consolidated baseline layer; roll back by dropping/rebuilding the scratch database or issuing a forward-fix migration.
