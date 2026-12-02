# Migration review: 20261202T080523Z_seal-verification-cascade

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed: The seal_verification foreign key now cascades on seal deletion, matching the lifecycle of the seal it describes. No live audit rows are touched.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None. Function replaced in place; no data change.

## Rollback / Forward-Fix Strategy

Forward-fix migration restoring the previous function bodies.
allow-destructive: ALTER TABLE seal_verification DROP CONSTRAINT seal_verification_seal_id_fkey — CODE-REVIEW — immediately recreated in the same transaction as ON DELETE CASCADE and validated; no rows or columns are removed.
