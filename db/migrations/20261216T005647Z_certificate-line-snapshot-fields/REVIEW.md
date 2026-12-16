# Migration review: 20261216T005647Z_certificate-line-snapshot-fields

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None. Additive JSONB fields (`internalCategory`, `postedReportId`) in `private.report_build_snapshot` for `certificateLines`.

## Rollback / Forward-Fix Strategy

Forward-fix only: revert `private.report_build_snapshot` in a subsequent migration if needed; no table schema or persisted row data is altered.
