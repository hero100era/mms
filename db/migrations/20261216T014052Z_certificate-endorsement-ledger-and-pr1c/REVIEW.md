# Migration review: 20261216T014052Z_certificate-endorsement-ledger-and-pr1c

- [x] No renames outside `pre.sql`.
- [x] Destructive statements have an `allow-destructive` line with a ticket and reason.
- [x] Large-table index/constraint changes use `CONCURRENTLY` or `NOT VALID` then `VALIDATE`.
- [x] Backfills are in `post.sql` and are idempotent.
- [x] Regulated-data impact reviewed.
- [x] `nontx.sql` statements are independent of the transactional part.
- [x] Round-trip plan is empty (the generator checks this).

## Destructive changes

allow-destructive: ADR-0041 replaces the 12-parameter `api.job_report_certificate_line_upsert` function with a backward-compatible 15-parameter overload (adding 3 defaulted optional parameters: `p_endorsement_kind`, `p_anniversary_index`, `p_survey_audit_id`) and recreates the `api.ship_certificates` view to add `endorsement_profile` and `endorsements`. All table changes (`core.certificate_type.endorsement_profile`, `fleet.certificate_endorsement`, `survey.certificate_line` nullable columns) are strictly additive.

## Rollback / Forward-Fix Strategy

Forward-fix only: revert function/view definitions in a subsequent migration if needed; `fleet.certificate_endorsement` is an append-only regulated audit ledger (RC-2/RC-4) and must not be dropped once populated.
