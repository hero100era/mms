# Migration review: 20261204T061401Z_fix-token-issue-scope-column

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (none).
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: updates the `auth.token_issue` SECURITY DEFINER function; no data migration or change to stored token records.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None.

## Rollback / Forward-Fix Strategy

Roll back by issuing a forward-fix migration restoring the prior `iam.role_assignment` column reference in `auth.token_issue`, or rebuild the scratch/acceptance database from the approved baseline.
