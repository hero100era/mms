# Migration review: 20261202T083915Z_forwarder-per-table-watermark

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed: the off-database forwarder watermark now records a separate (tx_id, id) cursor per audit table, because a late-committing transaction carries a low id and a high xid and a single id cursor skipped it permanently. Existing watermark rows take '0' so the next pass re-scans from the beginning of the unsealed horizon.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None. Adds two nullable-free xid8 columns with defaults; no rows removed.

## Rollback / Forward-Fix Strategy

Forward-fix migration restoring the previous function bodies.
