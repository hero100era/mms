# Migration review: 20261204T101954Z_allow-unassigned-ship-office-assignment

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (none).
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: adjusts authorization scope checks on ship certificate and responsible-office mutations; no data migration or object removal.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None.

## Rollback / Forward-Fix Strategy

Roll back by issuing a forward-fix migration restoring the prior scope checks for unassigned ships, or rebuild the scratch/acceptance database from the approved baseline.
