# Migration review: 20261204T014034Z_private-and-core

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none; clean initial domain layer creation).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (initial empty table creation).
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: Internal security/audit/upload helpers, approved scanner registry, org hierarchy, documents, uploads, outbox, and maritime reference catalogs.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified by `npm run db:check`).

## Destructive changes

None (initial schema layer creation for private, core).

allow-destructive: REVOKE EXECUTE ON FUNCTION ... FROM PUBLIC — DESIGN-BASELINE — least-privilege default PUBLIC execute revocation on newly created private helper functions; no data or object drops.

## Rollback / Forward-Fix Strategy

Design-stage consolidated baseline layer; roll back by dropping/rebuilding the scratch database or issuing a forward-fix migration.
