# Migration review: 20261227T114450Z_cert-line-document-outcome-code

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

None.

## Rollback / Forward-fix strategy

Forward-fix only: if reverting, add a new migration restoring the previous definitions of `api.job_report_certificate_line_upsert` and `private.job_report_content_json` (existing `document_outcome_code` values on `survey.certificate_line` are nullable and backward-safe).
