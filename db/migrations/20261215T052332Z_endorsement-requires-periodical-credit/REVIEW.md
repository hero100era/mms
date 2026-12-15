# Migration review: 20261215T052332Z_endorsement-requires-periodical-credit

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None. Replaces `private.report_completeness_issues` to add Gate 7k (`endorsement_requires_periodical_credit`), blocking active `EN` certificate endorsements that match a non-crediting (`credit_periodical = false`) periodical survey line without a corresponding crediting survey line on the same job.

## Rollback / Forward-fix

Forward-only function replacement: no table schema, data, or privilege changes. To revert, issue a forward-fix migration restoring the prior definition of `private.report_completeness_issues`.
