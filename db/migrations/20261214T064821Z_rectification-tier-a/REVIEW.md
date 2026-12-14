# Migration review: 20261214T062405Z_rectification-tier-a

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP FUNCTION — rectification-tier-a (U-01) — Drops `api.document_version_record_scan` (PostgREST-exposed scan verdict override) and restricts `private.document_version_record_scan` execution exclusively to the `worker` role.

## Rollback / Forward-fix Strategy

Forward-fix: all new columns (`fleet.certificate.superseded_by_id`, `survey.{certificate,survey,finding}_line.posted_report_id`) are nullable additive columns; any function or policy regression can be corrected by deploying a follow-up forward migration without data loss.
