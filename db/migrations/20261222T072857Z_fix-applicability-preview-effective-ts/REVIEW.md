# Migration review: 20261222T072857Z_fix-applicability-preview-effective-ts

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason. (None — `CREATE OR REPLACE FUNCTION` only.)
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`. (None.)
- [x] Backfills are in `post.sql` and are idempotent. (None.)
- [x] Regulated-data impact reviewed. (`api.ship_applicability_preview` now matches `effective_period` against `now()` for `current_date` and end-of-day for past/future dates, aligning with `private/48_flag_delegation.sql`.)
- [x] `nontx.sql` statements are independent of the transactional part. (No `nontx.sql`.)
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

<!-- allow-destructive: <statement> — <ticket> — <reason> -->

## Rollback / Forward-Fix Strategy

Forward-fix only: replaces `api.ship_applicability_preview` in place with no table or column changes. To revert or adjust behavior, ship a follow-up forward migration replacing the function body.
