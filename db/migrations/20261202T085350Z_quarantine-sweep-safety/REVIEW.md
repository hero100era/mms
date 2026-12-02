# Migration review: 20261202T085350Z_quarantine-sweep-safety

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed: the quarantine sweep only considers uploads that are finished with quarantine and never deletes bytes for a 'finalizing' or 'pending_scan' upload. A new compensating function returns an upload to a retryable 'error' state when the storage delete fails, so the database cannot claim a blob was swept while it still exists.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None. Functions replaced and one added; no rows removed.

## Rollback / Forward-Fix Strategy

Forward-fix migration restoring the previous function bodies.
No destructive statements: functions are replaced and one is added.
allow-destructive: REVOKE EXECUTE ON FUNCTION quarantine_sweep_restore(uuid) FROM PUBLIC — CODE-REVIEW — removes the default PUBLIC execute on a newly added compensating function; no existing role loses a capability.
