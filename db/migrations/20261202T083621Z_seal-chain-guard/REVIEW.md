# Migration review: 20261202T083621Z_seal-chain-guard

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed: the seal chain is now a database invariant: a seal must continue the current head (contiguous from_xid and matching prev_seal_hash), genesis may only be the first seal, and a horizon range can appear once. Values are rejected, never repaired; no existing audit row changes.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None. Adds a unique horizon constraint and an insert trigger; no rows removed.

## Rollback / Forward-Fix Strategy

Forward-fix migration restoring the previous function bodies.
No destructive statements: the migration adds a constraint and a trigger.
