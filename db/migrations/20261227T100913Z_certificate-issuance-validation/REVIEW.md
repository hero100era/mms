# Migration review: 20261227T100913Z_certificate-issuance-validation

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP FUNCTION api.job_report_certificate_line_upsert(19 args) — certificate-issuance-validation — replaced immediately with 20-arg version adding optional p_issue_date date default null.

## Rollback / forward-fix strategy

Forward-fix preferred: restore previous function signatures and drop the nullable `survey.certificate_line.issue_date` column only if unpopulated in a follow-up migration. Leaving `issue_date` nullable is safe for older readers.
