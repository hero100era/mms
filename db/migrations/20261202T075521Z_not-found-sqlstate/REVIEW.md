# Migration review: 20261202T075521Z_not-found-sqlstate

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed: not-found branches now raise SQLSTATE P0002 instead of 22023 so the error classifier can distinguish 'missing resource' (404) from 'invalid input' (422) using the code alone. No response body text changes.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None. Functions replaced in place, no data change.

## Rollback / Forward-Fix Strategy

Forward-fix migration restoring the previous function bodies.
allow-destructive: DROP FUNCTION / CREATE OR REPLACE FUNCTION (function rewrites) — CODE-REVIEW — pgschema drops and recreates each function whose body changed; no tables, columns, constraints or grants are removed.
