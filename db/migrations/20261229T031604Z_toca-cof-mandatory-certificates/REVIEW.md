# Migration review: 20261229T031604Z_toca-cof-mandatory-certificates

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: DROP FUNCTION api.job_report_certificate_line_upsert(20 args) — toca-cof-mandatory-certificates — replaced immediately in schema.sql with 22-arg version adding optional p_issuing_society_code and p_flag_code_at_issuance.

## Rollback / Forward-fix

Forward-fix preferred: `survey.certificate_line.issuing_society_code` is nullable and backward-compatible, `core.certificate_action` (`REG`) and `core.classification_society` (`FLAG`) additions are purely additive, and `api.job_report_certificate_line_upsert` preserves all existing parameter defaults. Any adjustment to mandatory certificate enforcement or ITC 1969 Art. 10(3) validation can be shipped via a subsequent forward migration.
