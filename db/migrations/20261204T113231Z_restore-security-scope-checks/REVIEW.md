# Migration review: 20261204T113231Z_restore-security-scope-checks

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (none).
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: restores global-only token issuance scope and denies unit-scoped actors mutations on unassigned ships; no data migration or object removal.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified by the generator).

## Destructive changes

None.

## Rollback / Forward-Fix Strategy

Do not roll back to the prior vulnerable scope checks. If this migration causes an operational issue, issue a forward-fix that preserves the global-scope requirement for unassigned vessels and the unit-scope match for token issuance; rebuild scratch databases from the approved migration chain as needed.
