# Migration review: 20261217T122925Z_amend-expiry-cert-propagation

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Summary

Propagates SOLAS Reg. I/14(h) auto-calculated amended expiry date (`v_new_expiry`) to active full-term `fleet.certificate` rows inside `private.post_job_report` whenever an advance periodical survey is released with `advance_mode = 'amend_expiry'` or a flag's `amend_expiry_on_advance = true`.

## Destructive changes

None. Additive function-body update only.

## Rollback / Forward-Fix Strategy

Additive forward-fix migration; rollback in non-production environments is performed via `npm run db:reset`, or in production via a subsequent `CREATE OR REPLACE FUNCTION` forward-fix migration.
