# Migration review: 20261202T080238Z_seal-verification-ledger

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed: retention purge now refuses to delete live audit rows until every seal in the horizon has a recorded PASS verification. The verifier records each outcome. No rows are deleted by this migration.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None. Functions replaced in place; a new audit_trail.seal_verification table is added.

## Rollback / Forward-Fix Strategy

Forward-fix migration restoring the previous function bodies.
