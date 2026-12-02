# Migration review: 20261202T073524Z_lockout-buckets

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed: lockout counters are separated into an account bucket and an address bucket. The audit trail keeps every failed attempt in iam.login_attempt; only the decision to refuse further attempts changes. A successful login now ends the account lock for that account while the address lock survives.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None. Functions replaced in place, no data change.

## Rollback / Forward-Fix Strategy

Forward-fix migration restoring the previous function bodies.
