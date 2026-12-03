# Migration review: 20261203T141215Z_upload-pending-scan-null-engine

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason (none; pure `CREATE OR REPLACE FUNCTION`).
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE` (none).
- [x] Backfills are in `post.sql` and are idempotent (none).
- [x] Regulated-data impact reviewed: sets `core.upload.scanner_engine = null` instead of `'pending'` in `api.upload_mark_pending_scan(uuid)` so awaiting-scan uploads satisfy `upload_scanner_fk` referencing `private.approved_scanner_engine`.
- [x] `nontx.sql` statements are independent of the transactional part (none).
- [x] Round-trip plan is empty (verified clean by `npm run db:plan`).

## Destructive changes

None (`CREATE OR REPLACE FUNCTION` only).

## Rollback / Forward-Fix Strategy

Forward-fix migration restoring the previous function body if needed.
